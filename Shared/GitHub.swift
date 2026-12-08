import Foundation
import Security
import CryptoKit

/// Minimal GitHub client used by the content updater and the image library.
/// Works without a token (60 API calls an hour); an optional personal access token raises that to 5,000.
enum GitHub {
    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    struct Entry { let sha: String; let size: Int }
    struct RepoInfo: Identifiable, Hashable {
        let fullName: String
        let defaultBranch: String
        let pushedAt: Date?
        let stars: Int
        let archived: Bool
        var id: String { fullName }
    }

    // MARK: Token (Keychain)

    private static let keychainService = "fivetools.github"

    static var token: String? {
        get {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService]
            SecItemDelete(base as CFDictionary)
            guard let v = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(v.utf8)
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: Requests

    static func json(_ path: String) async throws -> Any {
        var req = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let t = token { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return try JSONSerialization.jsonObject(with: data)
        case 401: throw Failure.message("GitHub rejected the access token.")
        case 403, 429:
            let body = String(data: data, encoding: .utf8) ?? ""
            if body.contains("rate limit") {
                throw Failure.message("GitHub's hourly limit was reached. Try again later, or add an access token under Sources.")
            }
            throw Failure.message("GitHub refused access (HTTP \(code)). The repository may have been blocked.")
        case 404: throw Failure.message("Repository or branch not found. It may have been removed; try another under Sources.")
        case 451: throw Failure.message("This repository is unavailable for legal reasons. Choose another under Sources.")
        default: throw Failure.message("GitHub returned HTTP \(code).")
        }
    }

    static func repoInfo(_ repo: String) async throws -> RepoInfo {
        let j = try await json("repos/\(repo)") as? [String: Any] ?? [:]
        return info(j)
    }

    private static func info(_ j: [String: Any]) -> RepoInfo {
        RepoInfo(fullName: j["full_name"] as? String ?? "",
                 defaultBranch: j["default_branch"] as? String ?? "main",
                 pushedAt: (j["pushed_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) },
                 stars: j["stargazers_count"] as? Int ?? 0,
                 archived: j["archived"] as? Bool ?? false)
    }

    /// Repositories whose name contains `term`, most starred first (real mirrors tend to rank above personal forks).
    static func search(_ term: String) async throws -> [RepoInfo] {
        let q = "\(term) in:name fork:true".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? term
        let j = try await json("search/repositories?q=\(q)&sort=stars&order=desc&per_page=20") as? [String: Any]
        return (j?["items"] as? [[String: Any]] ?? []).map(info).filter { !$0.archived }
    }

    static func latestCommit(_ repo: String, _ ref: String) async throws -> (sha: String, date: String) {
        let j = try await json("repos/\(repo)/commits/\(ref)") as? [String: Any]
        guard let sha = j?["sha"] as? String else { throw Failure.message("Unexpected reply from GitHub.") }
        let date = ((j?["commit"] as? [String: Any])?["committer"] as? [String: Any])?["date"] as? String ?? ""
        return (sha, date)
    }

    /// All files under `path` (or the whole repo) at `ref`, as repo-relative paths.
    static func tree(_ repo: String, _ ref: String, path: String? = nil, recursive: Bool = true) async throws -> [String: Entry] {
        let spec = path.map { "\(ref):\($0)" } ?? ref
        let encoded = spec.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? spec
        let j = try await json("repos/\(repo)/git/trees/\(encoded)\(recursive ? "?recursive=1" : "")") as? [String: Any]
        if j?["truncated"] as? Bool == true { throw Failure.message("GitHub's file list for \(path ?? repo) was too long.") }
        var out: [String: Entry] = [:]
        let prefix = path.map { $0 + "/" } ?? ""
        for e in j?["tree"] as? [[String: Any]] ?? [] where e["type"] as? String == "blob" {
            if let p = e["path"] as? String, let s = e["sha"] as? String {
                out[prefix + p] = Entry(sha: s, size: e["size"] as? Int ?? 0)
            }
        }
        return out
    }

    static func rawURL(_ repo: String, _ ref: String, _ path: String) -> URL {
        let encoded = path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        return URL(string: "https://raw.githubusercontent.com/\(repo)/\(ref)/\(encoded)")!
    }

    /// Download one file and check it against its git blob hash.
    static func download(_ repo: String, _ ref: String, _ path: String, sha: String) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: rawURL(repo, ref, path))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.message("Could not download \(path).") }
        guard blobHash(data) == sha else { throw Failure.message("Download of \(path) was corrupted.") }
        return data
    }

    static func blobHash(_ data: Data) -> String {
        var h = Insecure.SHA1()
        h.update(data: Data("blob \(data.count)\0".utf8))
        h.update(data: data)
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Which GitHub repositories to use. Stored in UserDefaults so the user can switch mirrors.
enum Sources {
    static let defaultContentRepo = "5etools-mirror-3/5etools-src"
    static let defaultImageRepo = "5etools-mirror-3/5etools-img"

    static var contentRepo: String {
        get { UserDefaults.standard.string(forKey: "contentRepo").flatMap { $0.isEmpty ? nil : $0 } ?? defaultContentRepo }
        set { UserDefaults.standard.set(newValue, forKey: "contentRepo") }
    }
    static var imageRepo: String {
        get { UserDefaults.standard.string(forKey: "imageRepo").flatMap { $0.isEmpty ? nil : $0 } ?? defaultImageRepo }
        set { UserDefaults.standard.set(newValue, forKey: "imageRepo") }
    }

    /// Default branch of a repo, cached so routine checks cost one API call less.
    static func branch(for repo: String) async throws -> String {
        let key = "branch:\(repo)"
        if let b = UserDefaults.standard.string(forKey: key) { return b }
        let b = try await GitHub.repoInfo(repo).defaultBranch
        UserDefaults.standard.set(b, forKey: key)
        return b
    }
}
