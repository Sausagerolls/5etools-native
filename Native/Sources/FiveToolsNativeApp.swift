import SwiftUI

@main
struct FiveToolsNativeApp: App {
    @StateObject private var spells = SpellStore()
    @StateObject private var entities = EntityStore()
    @StateObject private var monsters = MonsterStore()
    @StateObject private var search = SearchStore()
    @StateObject private var classes = ClassStore()
    @StateObject private var updater = ContentUpdater.shared
    @StateObject private var books = BookStore.shared

    init() {
        ContentUpdater.include = DataStore.isIncluded
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(spells)
                .environmentObject(entities)
                .environmentObject(monsters)
                .environmentObject(search)
                .environmentObject(classes)
                .environmentObject(books)
                .id(updater.generation) // rebuild views after new content is installed
                .task {
                    await updater.autoUpdateIfDue()
                    // Launch argument `-downloadImages YES` starts the image download (for testing).
                    if UserDefaults.standard.bool(forKey: "downloadImages") { ImageLibrary.shared.start() }
                    // Launch argument `-selfTest YES` loads every section and book, writes a report, and quits.
                    if UserDefaults.standard.bool(forKey: "selfTest") {
                        await SelfTest.run(spells: spells, monsters: monsters, entities: entities, classes: classes, books: books)
                    }
                }
                .onChange(of: updater.generation) {
                    spells.reset(); monsters.reset(); entities.reset(); classes.reset(); ItemMeta.reset(); SourceNames.reset(); books.reset()
                }
        }
        #if os(macOS)
        Settings {
            SettingsView().frame(width: 520, height: 640)
        }
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject private var spells: SpellStore
    @EnvironmentObject private var entities: EntityStore
    @EnvironmentObject private var monsters: MonsterStore
    @EnvironmentObject private var search: SearchStore
    @EnvironmentObject private var classes: ClassStore
    @State private var category: Category? = Category.all.first(where: {
        $0.id == (UserDefaults.standard.string(forKey: "category") ?? "spells")
    })
    @State private var selection: String?
    @State private var showSettings = UserDefaults.standard.bool(forKey: "showSettings")

    var body: some View {
        NavigationSplitView {
            List(Category.all, selection: $category) { c in
                NavigationLink(value: c) { Label(c.title, systemImage: c.symbol) }
            }
            .navigationTitle("5etools")
            #if os(iOS)
            .toolbar {
                ToolbarItem {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    SettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
                }
            }
            #endif
        } content: {
            if let category {
                if category.id == "search" {
                    SearchList(selection: $selection)
                } else if category.id == "books" || category.id == "adventures" {
                    BookList(kind: category.id == "books" ? "book" : "adventure", selection: $selection)
                } else if category.id == "favorites" {
                    FavoritesList(selection: $selection)
                } else if category.id == "spells" {
                    SpellList(selection: $selection)
                } else if category.id == "classes" {
                    ClassList(selection: $selection)
                } else if category.id == "bestiary" {
                    MonsterList(selection: $selection)
                } else {
                    EntityList(category: category, selection: $selection)
                }
            } else {
                Text("Choose a category").foregroundStyle(.secondary)
            }
        } detail: {
            NavigationStack {
                if let id = selection, category?.id == "search", let t = search.byID[id] {
                    LinkTargetDetail(target: t)
                } else if let id = selection, category?.id == "books" || category?.id == "adventures",
                          let b = bookFor(id) {
                    BookReader(book: b).id(b.id)
                } else if let id = selection, category?.id == "favorites",
                          let t = search.resolve(id, spells: spells, monsters: monsters, entities: entities, classes: classes) {
                    LinkTargetDetail(target: t)
                } else if let id = selection, category?.id == "spells", let spell = spells.spells.first(where: { $0.id == id }) {
                    SpellDetail(spell: spell)
                } else if let id = selection, category?.id == "classes", let c = classes.classes.first(where: { $0.id == id }) {
                    ClassDetail(cls: c)
                } else if let id = selection, category?.id == "bestiary", let m = monsters.monsters.first(where: { $0.id == id }) {
                    StatBlockView(monster: m)
                } else if let id = selection, let cat = category,
                          let e = entities.byCategory[cat.id]?.first(where: { $0.id == id }) {
                    EntityDetail(entity: e)
                } else {
                    Text("Nothing selected").foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: category) { selection = nil }
        .linkRouting()
    }
}

@MainActor private func bookFor(_ id: String) -> Book? {
    let p = id.split(separator: "|", maxSplits: 1).map(String.init)
    return p.count == 2 ? BookStore.shared.find(kind: p[0], id: p[1]) : nil
}

struct SettingsView: View {
    var body: some View {
        Form {
            ContentUpdateSettings()
            ImageSettings()
            SourceSettings()
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }
}
