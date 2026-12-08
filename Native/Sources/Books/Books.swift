import SwiftUI

/// A book, adventure, or the Quick Reference, from books.json / adventures.json / generated/bookref-quick.json.
struct Book: Identifiable, Hashable {
    let raw: JSON
    let id: String        // "PHB", "CoS", "bookref-quick"
    let name: String
    let source: String
    let kind: String      // "book", "adventure" or "quickref"

    static func == (a: Book, b: Book) -> Bool { a.id == b.id && a.kind == b.kind }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(kind) }

    var contents: [JSON] { raw["contents"]?.array ?? [] }
    var group: String { raw["group"]?.string ?? "other" }
    var year: String { String((raw["published"]?.string ?? "").prefix(4)) }

    var file: String {
        switch kind {
        case "adventure": return "adventure/adventure-\(id.lowercased()).json"
        case "quickref": return "generated/bookref-quick.json"
        default: return "book/book-\(id.lowercased()).json"
        }
    }

    /// "Chapter 2: Races", "Appendix A: Conditions" or just the name.
    func chapterTitle(_ i: Int) -> String {
        guard contents.indices.contains(i) else { return "Section \(i + 1)" }
        let c = contents[i]
        let name = c["name"]?.string ?? "Section \(i + 1)"
        guard let o = c["ordinal"], let t = o["type"]?.string else { return name }
        let ident = o["identifier"]?.text ?? ""
        return "\(t.capitalizedFirst) \(ident): \(name)"
    }

    var subtitle: String {
        var bits: [String] = []
        if let s = raw["storyline"]?.string { bits.append(s) }
        if let l = raw["level"], let a = l["start"]?.int, let b = l["end"]?.int { bits.append("Levels \(a)–\(b)") }
        if !year.isEmpty { bits.append(year) }
        return bits.joined(separator: " · ")
    }

    static let groups = ["core": "Core Rules", "supplement": "Supplements", "supplement-alt": "Extras",
                         "setting": "Settings", "setting-alt": "Setting Extras", "screen": "DM Screens",
                         "recipe": "Recipes", "homecraft": "Homecraft", "organized-play": "Organized Play",
                         "other": "Other", "reference": "Reference"]
}

@MainActor
final class BookStore: ObservableObject {
    static let shared = BookStore()
    @Published private(set) var books: [Book] = []
    @Published private(set) var adventures: [Book] = []
    private var cache: [String: [JSON]] = [:]

    func reset() { books = []; adventures = []; cache = [:] }

    func load() async {
        guard books.isEmpty else { return }
        let (b, a) = await Task.detached(priority: .userInitiated) { () -> ([Book], [Book]) in
            func list(_ file: String, _ key: String, _ kind: String) -> [Book] {
                ((try? DataStore.load(file))?[key]?.array ?? []).compactMap { j in
                    guard let id = j["id"]?.string, let n = j["name"]?.string else { return nil }
                    return Book(raw: j, id: id, name: n, source: j["source"]?.string ?? id, kind: kind)
                }
            }
            var books = list("books.json", "book", "book")
            // The Quick Reference is shown as one more book.
            if let q = (try? DataStore.load("generated/bookref-quick.json"))?["reference"]?["bookref-quick"],
               var o = q.object {
                o["group"] = .string("reference")
                books.append(Book(raw: .object(o), id: "bookref-quick", name: q["name"]?.string ?? "Quick Reference",
                                  source: "PHB", kind: "quickref"))
            }
            return (books, list("adventures.json", "adventure", "adventure"))
        }.value
        books = b
        adventures = a
    }

    func find(kind: String, id: String) -> Book? {
        let pool = kind == "adventure" ? adventures : books
        return pool.first { $0.id.lowercased() == id.lowercased() }
            ?? (books + adventures).first { $0.id.lowercased() == id.lowercased() }
    }

    /// The book's chapters (top-level sections), loaded on first use.
    func chapters(_ book: Book) async -> [JSON] {
        let key = "\(book.kind)|\(book.id)"
        if let c = cache[key] { return c }
        let file = book.file, kind = book.kind
        let data = await Task.detached(priority: .userInitiated) { () -> [JSON] in
            guard let j = try? DataStore.load(file) else { return [] }
            switch kind {
            case "quickref": return j["data"]?["bookref-quick"]?.array ?? []
            case "adventure": return j["adventureData"]?.array?.first?["data"]?.array ?? []
            default: return j["bookData"]?.array?.first?["data"]?.array ?? []
            }
        }.value
        cache[key] = data
        return data
    }
}

struct BookList: View {
    @EnvironmentObject private var store: BookStore
    @ObservedObject private var filters = FilterStore.shared
    let kind: String
    @Binding var selection: String?
    @State private var query = ""

    static let facets: [Facet<Book>] = [
        Facet(id: "group", title: "Category", values: { [$0.group] }, label: { Book.groups[$0] ?? $0.capitalizedFirst }),
        Facet(id: "year", title: "Published", values: { [$0.year] }),
        Facet(id: "storyline", title: "Storyline", values: { $0.raw["storyline"]?.string.map { [$0] } ?? [] }),
    ]

    private var all: [Book] { kind == "adventure" ? store.adventures : store.books }
    private var list: String { kind == "adventure" ? "adventures" : "books" }
    private var items: [Book] {
        filters.apply(all, list: list, facets: Self.facets)
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List(items, selection: $selection) { b in
            NavigationLink(value: "\(b.kind)|\(b.id)") {
                HStack(spacing: 10) {
                    if let cover = b.raw["cover"]?["path"]?.string { LocalImage(path: cover, maxHeight: 44, tappable: false) }
                    VStack(alignment: .leading) {
                        Text(b.name)
                        if !b.subtitle.isEmpty { Text(b.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text(b.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
        .overlay { if all.isEmpty { ProgressView() } }
        .searchable(text: $query)
        .navigationTitle("\(kind == "adventure" ? "Adventures" : "Books") (\(items.count))")
        .toolbar { FilterButton(list: list, items: all, facets: Self.facets) }
        .task {
            await store.load()
            if selection == nil, let id = UserDefaults.standard.string(forKey: "select") {
                selection = all.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }.map { "\($0.kind)|\($0.id)" }
            }
        }
    }
}

/// Reads one chapter at a time. Remembers the last chapter read in each book.
struct BookReader: View {
    @EnvironmentObject private var store: BookStore
    let book: Book
    var startChapter: Int? = nil
    var header: String? = nil
    @State private var chapters: [JSON] = []
    @State private var chapter = 0
    @State private var loaded = false
    @State private var jumping = false

    private var key: String { "bookChapter.\(book.kind).\(book.id)" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(book.chapterTitle(chapter)).font(.largeTitle.bold()).id("top")
                    if chapters.indices.contains(chapter) {
                        let body = chapterEntries
                        ForEach(body.indices, id: \.self) { i in
                            EntryView(entry: body[i], depth: 1).id(i)
                        }
                    } else if loaded {
                        Text("This book's text isn't available.").foregroundStyle(.secondary)
                    }
                    pager(proxy)
                }
                .padding()
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
            .task(id: book.id) {
                chapters = await store.chapters(book)
                loaded = true
                let saved = UserDefaults.standard.object(forKey: key) as? Int
                jumping = true
                chapter = min(max(startChapter ?? saved ?? 0, 0), max(chapters.count - 1, 0))
                if let header, let i = index(of: header) {
                    try? await Task.sleep(for: .milliseconds(300))
                    proxy.scrollTo(i, anchor: .top)
                }
            }
            .onChange(of: chapter) {
                UserDefaults.standard.set(chapter, forKey: key)
                if jumping { jumping = false; return }
                proxy.scrollTo("top", anchor: .top)
            }
        }
        .navigationTitle(book.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Chapter", selection: $chapter) {
                        ForEach(chapters.indices, id: \.self) { i in Text(book.chapterTitle(i)).tag(i) }
                    }
                    .pickerStyle(.inline)
                } label: { Label("Contents", systemImage: "list.bullet") }
            }
        }
        .favoriteToolbar("\(book.kind)|\(book.id.lowercased())")
    }

    /// The chapter's own text, without repeating its name (shown as the page title).
    private var chapterEntries: [JSON] {
        let c = chapters[chapter]
        if let e = c["entries"]?.array, c["name"] != nil { return e }
        return [c]
    }

    @ViewBuilder
    private func pager(_ proxy: ScrollViewProxy) -> some View {
        HStack {
            if chapter > 0 {
                Button { chapter -= 1 } label: { Label(book.chapterTitle(chapter - 1), systemImage: "chevron.left") }
            }
            Spacer()
            if chapter + 1 < chapters.count {
                Button { chapter += 1 } label: {
                    Label(book.chapterTitle(chapter + 1), systemImage: "chevron.right").labelStyle(TrailingIcon())
                }
            }
        }
        .buttonStyle(.bordered)
        .padding(.top, 20)
    }

    /// Index of the top-level entry that contains a heading with this name.
    private func index(of header: String) -> Int? {
        let h = header.lowercased()
        func has(_ j: JSON) -> Bool {
            if j["name"]?.string?.lowercased() == h { return true }
            return (j["entries"]?.array ?? []).contains(where: has)
        }
        return chapterEntries.firstIndex(where: has)
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}
