import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Optional download of the 5etools image repository, folder group by folder group.
///
/// Images are stored under Application Support/5etools-img with the repo's own layout, so a site path
/// like `img/bestiary/tokens/MM/Aboleth.webp` maps to `<root>/bestiary/tokens/MM/Aboleth.webp`.
/// Each file is checked against its git hash. A record of finished files makes downloads resumable.
@MainActor
final class ImageLibrary: ObservableObject {
    static let shared = ImageLibrary()

    struct Group: Identifiable {
        let id: String
        let title: String
        /// Repo folders to include ("" = files at the repo root, not recursive).
        let folders: [String]
        /// Sub-paths to leave out (e.g. tokens, which are their own group).
        var excluding: [String] = []
        /// Approximate size in MB, for display before the real file list is fetched.
        let approxMB: Int
        var essential = false
    }

    static let groups: [Group] = [
        Group(id: "tokens", title: "Creature tokens", folders: ["bestiary/tokens"], approxMB: 740, essential: true),
        Group(id: "creatures", title: "Creature art", folders: ["bestiary"], excluding: ["bestiary/tokens/"], approxMB: 525),
        Group(id: "items", title: "Items", folders: ["items"], approxMB: 90, essential: true),
        Group(id: "races", title: "Species", folders: ["races"], approxMB: 42, essential: true),
        Group(id: "classes", title: "Classes", folders: ["classes"], approxMB: 51, essential: true),
        Group(id: "spells", title: "Spells", folders: ["spells"], approxMB: 16, essential: true),
        Group(id: "backgrounds", title: "Backgrounds & feats", folders: ["backgrounds", "feats"], approxMB: 21, essential: true),
        Group(id: "deities", title: "Deities", folders: ["deities"], approxMB: 15, essential: true),
        Group(id: "objects", title: "Objects & vehicles", folders: ["objects", "vehicles"], approxMB: 38, essential: true),
        Group(id: "rules", title: "Rules, conditions, traps & other small folders",
              folders: ["", "conditionsdiseases", "hazards", "traps", "variantrules", "languages", "optionalfeatures",
                        "bastions", "charcreationoptions", "dmscreen", "characters"], approxMB: 8, essential: true),
        Group(id: "covers", title: "Book covers", folders: ["covers"], approxMB: 33, essential: true),
        Group(id: "decks", title: "Card decks", folders: ["decks"], approxMB: 215),
        Group(id: "recipes", title: "Recipes & crochet patterns", folders: ["recipes", "crochetpatterns"], approxMB: 141),
        Group(id: "books", title: "Book illustrations", folders: ["book"], approxMB: 2020),
        Group(id: "adventures", title: "Adventure illustrations & maps", folders: ["adventure"], approxMB: 2720),
    ]

    nonisolated static let root: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("5etools-img", isDirectory: true)
    }()
    private static var recordURL: URL { root.appendingPathComponent(".downloaded.json") }

    /// Local file for an image path relative to the image repo, if it has been downloaded.
    nonisolated static func localURL(_ path: String) -> URL? {
        let clean = path.hasPrefix("img/") ? String(path.dropFirst(4)) : path
        guard !clean.split(separator: "/").contains("..") else { return nil }
        let url = root.appendingPathComponent(clean)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @AppStorage("imageGroups") private var selectedRaw = ""
    @Published private(set) var isWorking = false
    @Published private(set) var status = ""
    @Published private(set) var bytesDone: Int64 = 0
    @Published private(set) var bytesTotal: Int64 = 0
    @Published private(set) var downloadedBytes: Int64 = 0
    private var task: Task<Void, Never>?

    /// path -> (sha, size) for every finished file.
    private var record: [String: [String: String]] = [:]

    init() {
        if let d = try? Data(contentsOf: Self.recordURL),
           let r = try? JSONSerialization.jsonObject(with: d) as? [String: [String: String]] { record = r }
        recount()
    }

    var selected: Set<String> {
        get { Set(selectedRaw.split(separator: ",").map(String.init)) }
        set { selectedRaw = newValue.sorted().joined(separator: ","); objectWillChange.send() }
    }

    func binding(for id: String) -> Binding<Bool> {
        Binding(get: { self.selected.contains(id) },
                set: { on in var s = self.selected; if on { s.insert(id) } else { s.remove(id) }; self.selected = s })
    }

    func downloadedBytes(for g: Group) -> Int64 {
        record.filter { Self.belongs($0.key, to: g) }.reduce(0) { $0 + (Int64($1.value["size"] ?? "") ?? 0) }
    }

    private func recount() {
        downloadedBytes = record.values.reduce(0) { $0 + (Int64($1["size"] ?? "") ?? 0) }
    }

    private static let imageExtensions: Set<String> = ["webp", "png", "jpg", "jpeg", "gif", "svg", "avif"]

    private static func belongs(_ path: String, to g: Group) -> Bool {
        if g.excluding.contains(where: { path.hasPrefix($0) }) { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        guard imageExtensions.contains(ext) else { return false }
        return g.folders.contains { f in f.isEmpty ? !path.contains("/") : path.hasPrefix(f + "/") }
    }

    // MARK: Download

    func start() {
        guard !isWorking else { return }
        task = Task { await run() }
    }

    func cancel() {
        task?.cancel()
    }

    private func run() async {
        isWorking = true
        bytesDone = 0; bytesTotal = 0
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        let bg = UIApplication.shared.beginBackgroundTask(withName: "5etools images")
        #endif
        defer {
            isWorking = false
            saveRecord()
            recount()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(bg)
            #endif
        }
        do {
            let repo = Sources.imageRepo
            status = "Checking GitHub…"
            let branch = try await Sources.branch(for: repo)
            let (commit, _) = try await GitHub.latestCommit(repo, branch)
            let chosen = Self.groups.filter { selected.contains($0.id) }

            // File lists, one API call per folder.
            var wanted: [String: GitHub.Entry] = [:]
            for g in chosen {
                for f in g.folders {
                    status = "Listing \(f.isEmpty ? "top-level files" : f)…"
                    let files = try await GitHub.tree(repo, commit, path: f.isEmpty ? nil : f, recursive: !f.isEmpty)
                    for (p, e) in files where Self.belongs(p, to: g) { wanted[p] = e }
                }
            }
            let todo = wanted.filter { record[$0.key]?["sha"] != $0.value.sha }.sorted { $0.key < $1.key }
            bytesTotal = todo.reduce(0) { $0 + Int64($1.value.size) }
            if todo.isEmpty {
                status = chosen.isEmpty ? "Choose some image folders first." : "All chosen images are downloaded and up to date."
                return
            }
            if let free = freeSpace(), free < bytesTotal + 500_000_000 {
                status = "Not enough free space: need \(fmt(bytesTotal)), \(fmt(free)) free."
                return
            }

            status = "Downloading \(todo.count.formatted()) images (\(fmt(bytesTotal)))…"
            var sinceSave = 0
            try await withThrowingTaskGroup(of: (String, GitHub.Entry).self) { group in
                var queue = todo[...]
                func addNext() {
                    guard let (path, entry) = queue.popFirst() else { return }
                    group.addTask {
                        let data = try await GitHub.download(repo, commit, path, sha: entry.sha)
                        let dest = Self.root.appendingPathComponent(path)
                        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: dest, options: .atomic)
                        return (path, entry)
                    }
                }
                for _ in 0..<8 { addNext() }
                while let (path, entry) = try await group.next() {
                    record[path] = ["sha": entry.sha, "size": String(entry.size)]
                    bytesDone += Int64(entry.size)
                    sinceSave += 1
                    if sinceSave >= 100 { saveRecord(); sinceSave = 0 }
                    if Task.isCancelled { group.cancelAll(); break }
                    addNext()
                }
            }
            status = Task.isCancelled ? "Paused. Tap Download to continue where it stopped." : "Images downloaded."
        } catch is CancellationError {
            status = "Paused. Tap Download to continue where it stopped."
        } catch {
            status = (error as? URLError)?.code == .cancelled
                ? "Paused. Tap Download to continue where it stopped."
                : "Stopped: \(error.localizedDescription) Tap Download to continue."
        }
    }

    /// Delete images for groups that are no longer chosen.
    func removeUnselected() {
        let keep = Self.groups.filter { selected.contains($0.id) }
        for path in Array(record.keys) where !keep.contains(where: { Self.belongs(path, to: $0) }) {
            try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(path))
            record[path] = nil
        }
        saveRecord(); recount()
        status = "Removed images that are not chosen."
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: Self.root)
        record = [:]
        recount()
        status = "All images deleted."
    }

    private func saveRecord() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: record) { try? d.write(to: Self.recordURL, options: .atomic) }
    }

    private func freeSpace() -> Int64? {
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func fmt(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

struct ImageSettings: View {
    @ObservedObject var library = ImageLibrary.shared

    var body: some View {
        Section {
            ForEach(ImageLibrary.groups) { g in
                Toggle(isOn: library.binding(for: g.id)) {
                    VStack(alignment: .leading) {
                        Text(g.title)
                        let have = library.downloadedBytes(for: g)
                        Text(have > 0 ? "about \(g.approxMB.formatted()) MB · \(library.fmt(have)) downloaded" : "about \(g.approxMB.formatted()) MB")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(library.isWorking)
            }
            HStack {
                Button("Choose essentials") {
                    library.selected = Set(ImageLibrary.groups.filter(\.essential).map(\.id))
                }
                Spacer()
                Button("Choose all") { library.selected = Set(ImageLibrary.groups.map(\.id)) }
            }
            .buttonStyle(.borderless)
            .disabled(library.isWorking)
            let chosenMB = ImageLibrary.groups.filter { library.selected.contains($0.id) }.reduce(0) { $0 + $1.approxMB }
            LabeledContent("Chosen", value: "about \(ByteCountFormatter.string(fromByteCount: Int64(chosenMB) * 1_000_000, countStyle: .file))")
            LabeledContent("On this device", value: library.fmt(library.downloadedBytes))
            if library.isWorking {
                ProgressView(value: library.bytesTotal > 0 ? Double(library.bytesDone) / Double(library.bytesTotal) : 0) {
                    Text(library.status).font(.footnote)
                } currentValueLabel: {
                    Text("\(library.fmt(library.bytesDone)) of \(library.fmt(library.bytesTotal))").font(.caption)
                }
                Button("Pause download", role: .cancel) { library.cancel() }
            } else {
                Button("Download chosen images") { library.start() }
                    .disabled(library.selected.isEmpty)
                if !library.status.isEmpty { Text(library.status).font(.footnote).foregroundStyle(.secondary) }
                if library.downloadedBytes > 0 {
                    Button("Remove images not chosen") { library.removeUnselected() }
                    Button("Delete all images", role: .destructive) { library.removeAll() }
                }
            }
        } header: {
            Text("Images")
        } footer: {
            Text("Images come from github.com/\(Sources.imageRepo). Use Wi-Fi: the full set is about 7 GB. Keep the app open while downloading; if it stops, tap Download again to carry on. Run it again later to fetch new or changed images.")
        }
    }
}
