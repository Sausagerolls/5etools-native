import SwiftUI

/// Starred records, saved in UserDefaults as LinkTarget ids ("spell|fireball|xphb", "feat|alert|xphb", ...).
@MainActor
final class Favorites: ObservableObject {
    static let shared = Favorites()
    private static let key = "favorites.v1"
    @Published private(set) var ids: [String] = UserDefaults.standard.stringArray(forKey: key) ?? []

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func toggle(_ id: String) {
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
        UserDefaults.standard.set(ids, forKey: Self.key)
    }

    func remove(_ offsets: IndexSet, from shown: [String]) {
        let gone = Set(offsets.map { shown[$0] })
        ids.removeAll { gone.contains($0) }
        UserDefaults.standard.set(ids, forKey: Self.key)
    }
}

/// Star toolbar button for a detail view.
struct FavoriteButton: ToolbarContent {
    @ObservedObject var favorites = Favorites.shared
    let id: String

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { favorites.toggle(id) } label: {
                Label(favorites.contains(id) ? "Remove Favourite" : "Add Favourite",
                      systemImage: favorites.contains(id) ? "star.fill" : "star")
            }
            .tint(.yellow)
        }
    }
}

extension View {
    func favoriteToolbar(_ id: String) -> some View { toolbar { FavoriteButton(id: id) } }
}

/// The Favourites section: every starred record, grouped by kind.
struct FavoritesList: View {
    @ObservedObject private var favorites = Favorites.shared
    @EnvironmentObject private var spells: SpellStore
    @EnvironmentObject private var monsters: MonsterStore
    @EnvironmentObject private var entities: EntityStore
    @EnvironmentObject private var classes: ClassStore
    @EnvironmentObject private var search: SearchStore
    @Binding var selection: String?
    @State private var query = ""

    private var resolved: [LinkTarget] {
        favorites.ids.compactMap { search.resolve($0, spells: spells, monsters: monsters, entities: entities, classes: classes) }
            .filter { query.isEmpty || SearchStore.title($0).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let items = resolved
        let groups = Dictionary(grouping: items, by: SearchStore.group).sorted { $0.key < $1.key }
        List(selection: $selection) {
            ForEach(groups, id: \.key) { group in
                Section(group.key) {
                    ForEach(group.value.sorted { SearchStore.title($0) < SearchStore.title($1) }) { t in
                        NavigationLink(value: t.id) {
                            VStack(alignment: .leading) {
                                Text(SearchStore.title(t))
                                Text(SearchStore.subtitle(t)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contextMenu { Button("Remove Favourite", systemImage: "star.slash") { favorites.toggle(t.id) } }
                    }
                    .onDelete { offsets in
                        let shown = group.value.sorted { SearchStore.title($0) < SearchStore.title($1) }.map(\.id)
                        favorites.remove(offsets, from: shown)
                    }
                }
            }
        }
        .overlay {
            if search.loading && items.isEmpty { ProgressView("Loading…") }
            else if favorites.ids.isEmpty {
                ContentUnavailableView("No favourites", systemImage: "star",
                                       description: Text("Tap the star on any spell, creature, item or rule to keep it here."))
            }
        }
        .searchable(text: $query)
        .navigationTitle("Favourites (\(items.count))")
        .task { await search.loadAll(spells: spells, monsters: monsters, entities: entities, classes: classes) }
    }
}
