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
            Group {
                if updater.hasContent { RootView() } else { FirstRunView() }
            }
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

/// Shown by a code-only build until the 5etools data has been downloaded.
struct FirstRunView: View {
    @ObservedObject private var updater = ContentUpdater.shared
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "books.vertical").font(.system(size: 56)).foregroundStyle(.tint)
            Text("Download the 5etools data").font(.title.bold())
            Text("This copy of the app has no game content built in. It downloads the 5etools data (about 120 MB) from github.com/\(ContentUpdater.repo) once; after that everything works offline.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            if updater.isWorking {
                if let p = updater.progress { ProgressView(value: p).frame(maxWidth: 320) } else { ProgressView() }
            } else {
                Button("Download") { Task { await updater.update() } }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            if !updater.status.isEmpty { Text(updater.status).font(.footnote).foregroundStyle(.secondary) }
            Button("Use a different mirror…") { showSettings = true }.buttonStyle(.borderless).font(.footnote)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form { SourceSettings() }.formStyle(.grouped).navigationTitle("Sources")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
            }
            #if os(macOS)
            .frame(width: 520, height: 520)
            #endif
        }
    }
}
