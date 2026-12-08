import SwiftUI

/// Searches every loaded category at once. Results resolve to a LinkTarget shown in the detail column.
@MainActor
final class SearchStore: ObservableObject {
    @Published var query = ""
    @Published private(set) var loading = false
    private(set) var byID: [String: LinkTarget] = [:]

    func loadAll(spells: SpellStore, monsters: MonsterStore, entities: EntityStore, classes: ClassStore) async {
        loading = true
        await classes.load()
        async let a: Void = spells.load()
        async let b: Void = monsters.load()
        for c in Category.all where !c.sources.isEmpty { await entities.load(c) }
        await BookStore.shared.load()
        _ = await (a, b)
        loading = false
    }

    func results(spells: SpellStore, monsters: MonsterStore, entities: EntityStore, classes: ClassStore) -> [(title: String, items: [LinkTarget])] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        func match(_ name: String) -> Bool { name.localizedCaseInsensitiveContains(q) }
        // Exact and prefix matches first.
        func rank(_ name: String) -> Int {
            name.caseInsensitiveCompare(q) == .orderedSame ? 0 : name.lowercased().hasPrefix(q.lowercased()) ? 1 : 2
        }
        var groups: [(String, [LinkTarget])] = []
        let c = classes.classes.filter { match($0.name) }.map(LinkTarget.cls)
        if !c.isEmpty { groups.append(("Classes", c)) }
        let bk = BookStore.shared.books.filter { match($0.name) }.map { LinkTarget.book($0, chapter: nil, header: nil) }
        if !bk.isEmpty { groups.append(("Books", bk)) }
        let adv = BookStore.shared.adventures.filter { match($0.name) }.map { LinkTarget.book($0, chapter: nil, header: nil) }
        if !adv.isEmpty { groups.append(("Adventures", adv)) }
        let s = spells.spells.filter { match($0.name) }.sorted { rank($0.name) < rank($1.name) }.map(LinkTarget.spell)
        if !s.isEmpty { groups.append(("Spells", s)) }
        let m = monsters.monsters.filter { match($0.name) }.sorted { rank($0.name) < rank($1.name) }.map(LinkTarget.monster)
        if !m.isEmpty { groups.append(("Bestiary", m)) }
        for c in Category.all where !c.sources.isEmpty {
            let e = (entities.byCategory[c.id] ?? []).filter { match($0.name) }.sorted { rank($0.name) < rank($1.name) }.map(LinkTarget.entity)
            if !e.isEmpty { groups.append((c.title, e)) }
        }
        groups.sort { (rank(name($0.1.first)), $0.0) < (rank(name($1.1.first)), $1.0) }
        byID = [:]
        for (_, items) in groups { for t in items { byID[t.id] = t } }
        return groups.map { (title: $0.0, items: Array($0.1.prefix(50))) }
    }

    private func name(_ t: LinkTarget?) -> String { t.map(Self.title) ?? "" }

    /// Finds a record from its LinkTarget id (as saved in Favourites). Stores must already be loaded.
    func resolve(_ id: String, spells: SpellStore, monsters: MonsterStore, entities: EntityStore, classes: ClassStore) -> LinkTarget? {
        let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "spell": return spells.spells.first { $0.id == parts[1] }.map(LinkTarget.spell)
        case "monster": return monsters.monsters.first { $0.id == parts[1] }.map(LinkTarget.monster)
        case "class": return classes.classes.first { $0.id == parts[1] }.map(LinkTarget.cls)
        case "book", "adventure", "quickref":
            return BookStore.shared.find(kind: parts[0], id: parts[1]).map { .book($0, chapter: nil, header: nil) }
        default:
            guard let cat = Category.forKind(parts[0]) else { return nil }
            return entities.byCategory[cat.id]?.first { $0.id == id }.map(LinkTarget.entity)
        }
    }

    static func source(_ t: LinkTarget) -> String {
        switch t {
        case .spell(let s): return s.source
        case .monster(let m): return m.source
        case .entity(let e): return e.source
        case .cls(let c): return c.source
        case .book(let b, _, _): return b.source
        }
    }

    /// Section title for a record: "Spells", "Bestiary", "Feats"...
    static func group(_ t: LinkTarget) -> String {
        switch t {
        case .spell: return "Spells"
        case .monster: return "Bestiary"
        case .cls: return "Classes"
        case .book(let b, _, _): return b.kind == "adventure" ? "Adventures" : "Books"
        case .entity(let e): return Category.forKind(e.kind)?.title ?? e.kind.capitalized
        }
    }

    static let facets: [Facet<LinkTarget>] = [
        Facet(id: "category", title: "Category", values: { [group($0)] }),
        .source(source),
    ]

    static func title(_ t: LinkTarget) -> String {
        switch t {
        case .spell(let s): return s.name
        case .monster(let m): return m.name
        case .entity(let e): return e.name
        case .cls(let c): return c.name
        case .book(let b, _, _): return b.name
        }
    }

    static func subtitle(_ t: LinkTarget) -> String {
        switch t {
        case .spell(let s): return "\(s.levelText) · \(s.school) · \(s.source)"
        case .monster(let m): return "CR \(m.crText) · \(m.typeText.capitalizedFirst) · \(m.source)"
        case .entity(let e): return [e.subtitle, e.source].filter { !$0.isEmpty }.joined(separator: " · ")
        case .cls(let c): return "Class · \(c.source)"
        case .book(let b, _, _): return [b.kind == "adventure" ? "Adventure" : "Book", b.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

struct SearchList: View {
    @EnvironmentObject private var search: SearchStore
    @EnvironmentObject private var spells: SpellStore
    @EnvironmentObject private var monsters: MonsterStore
    @EnvironmentObject private var entities: EntityStore
    @EnvironmentObject private var classes: ClassStore
    @ObservedObject private var filters = FilterStore.shared
    @Binding var selection: String?

    var body: some View {
        let all = search.results(spells: spells, monsters: monsters, entities: entities, classes: classes)
        let groups = all.map { (title: $0.title, items: filters.apply($0.items, list: "search", facets: SearchStore.facets)) }
            .filter { !$0.items.isEmpty }
        List(selection: $selection) {
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.items) { t in
                        NavigationLink(value: t.id) {
                            VStack(alignment: .leading) {
                                Text(SearchStore.title(t))
                                Text(SearchStore.subtitle(t)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if search.loading { ProgressView("Loading everything…") }
            else if search.query.count < 2 { ContentUnavailableView("Search everything", systemImage: "magnifyingglass", description: Text("Spells, creatures, items, feats, rules and more.")) }
            else if groups.isEmpty { ContentUnavailableView.search(text: search.query) }
        }
        .searchable(text: $search.query, prompt: "Search everything")
        .navigationTitle("Search")
        .toolbar { FilterButton(list: "search", items: all.flatMap(\.items), facets: SearchStore.facets) }
        .task {
            if let q = UserDefaults.standard.string(forKey: "search"), search.query.isEmpty { search.query = q }
            await search.loadAll(spells: spells, monsters: monsters, entities: entities, classes: classes)
        }
    }
}

struct LinkTargetDetail: View {
    let target: LinkTarget
    var body: some View {
        switch target {
        case .spell(let s): SpellDetail(spell: s)
        case .monster(let m): StatBlockView(monster: m)
        case .entity(let e): EntityDetail(entity: e)
        case .cls(let c): ClassDetail(cls: c)
        case .book(let b, let ch, let h): BookReader(book: b, startChapter: ch, header: h)
        }
    }
}
