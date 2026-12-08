import SwiftUI

/// Lets the user point the app at another GitHub copy of 5etools if the default one disappears.
struct SourceSettings: View {
    @State private var contentRepo = Sources.contentRepo
    @State private var imageRepo = Sources.imageRepo
    @State private var token = GitHub.token ?? ""
    @State private var contentResult = ""
    @State private var imageResult = ""
    @State private var searching: String? = nil
    @State private var results: [GitHub.RepoInfo] = []
    @State private var searchError = ""

    var body: some View {
        Section {
            repoRow("Content", text: $contentRepo, result: $contentResult, defaultValue: Sources.defaultContentRepo, searchTerm: "5etools-src") {
                Sources.contentRepo = $0
            }
            repoRow("Images", text: $imageRepo, result: $imageResult, defaultValue: Sources.defaultImageRepo, searchTerm: "5etools-img") {
                Sources.imageRepo = $0
            }
            if let term = searching {
                if results.isEmpty && searchError.isEmpty { ProgressView("Searching GitHub for \(term)…") }
                if !searchError.isEmpty { Text(searchError).font(.footnote).foregroundStyle(.red) }
                ForEach(results) { r in
                    Button {
                        if term == "5etools-src" { contentRepo = r.fullName; apply(r.fullName, isContent: true) }
                        else { imageRepo = r.fullName; apply(r.fullName, isContent: false) }
                        searching = nil
                    } label: {
                        VStack(alignment: .leading) {
                            Text(r.fullName)
                            Text("Updated \(r.pushedAt?.formatted(.relative(presentation: .named)) ?? "unknown") · \(r.stars) stars")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Close search") { searching = nil }
            }
        } header: {
            Text("Sources")
        } footer: {
            Text("Each is a GitHub repository written as owner/name. If a copy is taken down, use Find to list other copies, then check for updates. Only files that differ are downloaded. Pick a copy that was updated recently; names with 2014 hold the older rules edition.")
        }

        Section {
            SecureField("GitHub access token (optional)", text: $token)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit { GitHub.token = token }
            Button("Save token") { GitHub.token = token }
                .disabled(token == (GitHub.token ?? ""))
        } footer: {
            Text("Without a token GitHub allows 60 requests an hour, which is enough for normal use. A token with no extra permissions raises the limit. It is stored in the Keychain.")
        }
    }

    private func repoRow(_ label: String, text: Binding<String>, result: Binding<String>, defaultValue: String,
                         searchTerm: String, save: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).frame(width: 70, alignment: .leading)
                TextField("owner/name", text: text)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit { apply(text.wrappedValue, isContent: label == "Content") }
            }
            HStack(spacing: 14) {
                Button("Test & use") { apply(text.wrappedValue, isContent: label == "Content") }
                Button("Find") { search(searchTerm) }
                if text.wrappedValue != defaultValue {
                    Button("Default") { text.wrappedValue = defaultValue; apply(defaultValue, isContent: label == "Content") }
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
            if !result.wrappedValue.isEmpty { Text(result.wrappedValue).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    /// Accepts "owner/name" or a github.com URL; checks the repo exists before saving it.
    private func apply(_ raw: String, isContent: Bool) {
        var repo = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = repo.range(of: "github.com/") { repo = String(repo[r.upperBound...]) }
        repo = repo.split(separator: "/").prefix(2).joined(separator: "/")
        if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
        let set: (String) -> Void = { msg in if isContent { contentResult = msg } else { imageResult = msg } }
        guard repo.split(separator: "/").count == 2 else { set("Write it as owner/name."); return }
        if isContent { contentRepo = repo } else { imageRepo = repo }
        set("Checking…")
        Task {
            do {
                let info = try await GitHub.repoInfo(repo)
                UserDefaults.standard.set(info.defaultBranch, forKey: "branch:\(repo)")
                if isContent { Sources.contentRepo = repo } else { Sources.imageRepo = repo }
                let when = info.pushedAt?.formatted(.relative(presentation: .named)) ?? "unknown"
                set("Using \(repo) (branch \(info.defaultBranch), updated \(when)).")
            } catch {
                set("Not saved: \(error.localizedDescription)")
            }
        }
    }

    private func search(_ term: String) {
        searching = term
        results = []
        searchError = ""
        Task {
            do {
                results = try await GitHub.search(term)
                if results.isEmpty { searchError = "No copies found." }
            } catch {
                searchError = error.localizedDescription
            }
        }
    }
}
