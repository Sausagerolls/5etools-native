import Foundation
import SwiftUI

/// Keeps the 5etools content up to date from GitHub, without an app rebuild.
///
/// The app bundle holds a snapshot of the repo plus `content-manifest.json` (commit + git blob hash per file).
/// An update asks GitHub for the latest commit's file tree (one API call), downloads only files whose hash
/// differs, verifies each download's hash, and stores them under Application Support. Readers call
/// `ContentUpdater.resolve(_:)`, which prefers a downloaded file over the bundled one.
@MainActor
final class ContentUpdater: ObservableObject {
    static let shared = ContentUpdater()

    static var repo: String { Sources.contentRepo }

    /// Which repo paths this app uses. Set once at launch, before any update runs.
    nonisolated(unsafe) static var include: (String) -> Bool = { _ in true }
    /// Where bundled repo paths live, e.g. Resources/ (native: "data/x.json") or Resources/site/ (web).
    nonisolated(unsafe) static var bundleRoot: URL = Bundle.main.resourceURL!

    nonisolated static let overrideRoot: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("5etools-content", isDirectory: true)
    }()
    nonisolated static var manifestURL: URL { overrideRoot.appendingPathComponent(".manifest.json") }

    /// File URL for a repo-relative path such as "data/spells/index.json".
    nonisolated static func resolve(_ path: String) -> URL {
        let downloaded = overrideRoot.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: downloaded.path) { return downloaded }
        return bundleRoot.appendingPathComponent(path)
    }

    struct Manifest: Codable {
        var commit: String
        var date: String
        var files: [String: String]
    }

    @AppStorage("contentAutoUpdate") var autoUpdate = true
    @AppStorage("contentLastCheck") private var lastCheckTime: Double = 0

    @Published private(set) var isWorking = false
    @Published private(set) var status = ""
    @Published private(set) var progress: Double?
    @Published private(set) var manifest: Manifest?
    /// Increments after new content is installed, so views can reload.
    @Published private(set) var generation = 0

    var lastCheck: Date? { lastCheckTime > 0 ? Date(timeIntervalSince1970: lastCheckTime) : nil }

    init() { manifest = Self.loadManifest() }

    var versionDescription: String {
        guard let m = manifest else { return "Unknown" }
        let date = ISO8601DateFormatter().date(from: m.date).map { $0.formatted(date: .abbreviated, time: .shortened) } ?? m.date
        return "\(date) (\(m.commit.prefix(7)))"
    }

    var isUsingDownloads: Bool { FileManager.default.fileExists(atPath: Self.manifestURL.path) }

    /// False until content exists: a code-only build (BUNDLE_DATA=NO) has none until its first download.
    var hasContent: Bool {
        if Self.bundleHasContent { return true }
        // Code-only build: content counts only once the files themselves have been downloaded.
        return !(manifest?.files.isEmpty ?? true)
            && FileManager.default.fileExists(atPath: Self.overrideRoot.appendingPathComponent("data/spells/index.json").path)
    }

    /// Whether the app was built with a copy of the content inside it.
    nonisolated static var bundleHasContent: Bool {
        guard let url = Bundle.main.url(forResource: "content-manifest", withExtension: "json"),
              let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode(Manifest.self, from: d) else { return false }
        return !m.files.isEmpty
    }

    private static func loadManifest() -> Manifest? {
        for url in [manifestURL, Bundle.main.url(forResource: "content-manifest", withExtension: "json")].compactMap({ $0 }) {
            if let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode(Manifest.self, from: d) { return m }
        }
        return nil
    }

    /// Called at launch. Checks at most once a day and stays quiet when offline.
    func autoUpdateIfDue() async {
        if !hasContent { await update(); return }
        guard autoUpdate, Date().timeIntervalSince1970 - lastCheckTime > 24 * 3600 else { return }
        await update(quiet: true)
    }

    func update(quiet: Bool = false) async {
        guard !isWorking else { return }
        isWorking = true
        progress = nil
        defer { isWorking = false; progress = nil }
        do {
            status = "Checking GitHub…"
            let repo = Self.repo
            let branch = try await Sources.branch(for: repo)
            let (commit, date) = try await GitHub.latestCommit(repo, branch)
            lastCheckTime = Date().timeIntervalSince1970
            guard var current = manifest else { throw GitHub.Failure.message("The app has no content manifest.") }
            if !Self.bundleHasContent {
                // Nothing is built in, so only files that were actually downloaded count as present.
                current.files = current.files.filter {
                    FileManager.default.fileExists(atPath: Self.overrideRoot.appendingPathComponent($0.key).path)
                }
            }
            if commit == current.commit && hasContent {
                status = "Up to date."
                return
            }
            status = "Comparing files…"
            let remote = try await GitHub.tree(repo, commit).filter { Self.include($0.key) }.mapValues(\.sha)
            let changed = remote.filter { current.files[$0.key] != $0.value }.map(\.key).sorted()
            if changed.isEmpty {
                try save(Manifest(commit: commit, date: date, files: current.files.merging(remote) { $1 }))
                status = "Up to date."
                return
            }
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("5etools-update-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staging) }
            try await download(changed, hashes: remote, repo: repo, commit: commit, into: staging)

            // Every file downloaded and verified: move them into place.
            status = "Installing…"
            for path in changed {
                let dest = Self.overrideRoot.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: staging.appendingPathComponent(path), to: dest)
            }
            var files = current.files
            for (k, v) in remote { files[k] = v }
            try save(Manifest(commit: commit, date: date, files: files))
            status = "Updated \(changed.count) file\(changed.count == 1 ? "" : "s")."
            generation += 1
        } catch {
            status = quiet && (error as? URLError) != nil ? "Offline. Will try again later." : "Update failed: \(error.localizedDescription)"
        }
    }

    /// Delete downloaded content and go back to the snapshot built into the app.
    func resetToBundled() {
        try? FileManager.default.removeItem(at: Self.overrideRoot)
        manifest = Self.loadManifest()
        status = "Using the built-in content."
        generation += 1
    }

    private func save(_ m: Manifest) throws {
        try FileManager.default.createDirectory(at: Self.overrideRoot, withIntermediateDirectories: true)
        try JSONEncoder().encode(m).write(to: Self.manifestURL, options: .atomic)
        manifest = m
    }

    private func download(_ paths: [String], hashes: [String: String], repo: String, commit: String, into staging: URL) async throws {
        var done = 0
        progress = 0
        status = "Downloading \(paths.count) file\(paths.count == 1 ? "" : "s")…"
        try await withThrowingTaskGroup(of: Void.self) { group in
            var queue = paths[...]
            func addNext() {
                guard let path = queue.popFirst() else { return }
                group.addTask {
                    let data = try await GitHub.download(repo, commit, path, sha: hashes[path] ?? "")
                    let dest = staging.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: dest)
                }
            }
            for _ in 0..<6 { addNext() }
            while try await group.next() != nil {
                done += 1
                progress = Double(done) / Double(paths.count)
                addNext()
            }
        }
    }

}

/// Settings section for content updates; used by both apps.
struct ContentUpdateSettings: View {
    @ObservedObject var updater = ContentUpdater.shared

    var body: some View {
        Section {
            LabeledContent("Content version", value: updater.versionDescription)
            if let last = updater.lastCheck {
                LabeledContent("Last checked", value: last.formatted(.relative(presentation: .named)))
            }
            Toggle("Check for updates automatically", isOn: $updater.autoUpdate)
            Button {
                Task { await updater.update() }
            } label: {
                HStack {
                    Text("Check for updates now")
                    if updater.isWorking { Spacer(); ProgressView().controlSize(.small) }
                }
            }
            .disabled(updater.isWorking)
            if let p = updater.progress { ProgressView(value: p) }
            if !updater.status.isEmpty { Text(updater.status).font(.footnote).foregroundStyle(.secondary) }
            if updater.isUsingDownloads && ContentUpdater.bundleHasContent {
                Button("Reset to built-in content", role: .destructive) { updater.resetToBundled() }
                    .disabled(updater.isWorking)
            }
        } header: {
            Text("5etools content")
        } footer: {
            Text("Downloads only changed files from github.com/\(ContentUpdater.repo) when you are online. To use a different copy, see Sources. Automatic checks happen at most once a day, when the app opens. Everything keeps working offline.")
        }
    }
}
