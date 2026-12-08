import SwiftUI

struct MonsterList: View {
    @EnvironmentObject private var store: MonsterStore
    @ObservedObject private var filters = FilterStore.shared
    @Binding var selection: String?
    @State private var query = ""

    private static let crs = ["0", "1/8", "1/4", "1/2"] + (1...30).map(String.init)

    static let facets: [Facet<Monster>] = [
        .source(\.source),
        Facet(id: "cr", title: "Challenge Rating", values: { [$0.crText] }, label: { "CR \($0)" }, order: crs),
        Facet(id: "type", title: "Type", values: { [$0.typeText] }, label: \.capitalizedFirst),
        Facet(id: "size", title: "Size", values: { m in (m.raw["size"]?.array ?? []).compactMap(\.string) },
              label: { Entity.sizes[$0] ?? $0 }, order: ["T", "S", "M", "L", "H", "G"]),
        Facet(id: "alignment", title: "Alignment", values: { m in
            let a = MonsterFormat.alignment(m.raw)
            return a.isEmpty ? [] : [a.capitalizedFirst]
        }),
        Facet(id: "environment", title: "Environment", values: { m in (m.raw["environment"]?.array ?? []).compactMap(\.string) },
              label: \.capitalizedFirst),
        Facet(id: "legendary", title: "Other", values: { m in
            var out: [String] = []
            if m.raw["legendary"] != nil { out.append("Legendary") }
            if m.raw["mythic"] != nil { out.append("Mythic") }
            if m.raw["spellcasting"] != nil { out.append("Spellcaster") }
            if m.raw["isNpc"]?.bool == true { out.append("NPC") }
            return out
        }),
    ]

    private var filtered: [Monster] {
        filters.apply(store.monsters, list: "bestiary", facets: Self.facets)
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List(filtered, selection: $selection) { m in
            NavigationLink(value: m.id) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(m.name)
                        Text("CR \(m.crText) · \(m.typeText.capitalizedFirst)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(m.source).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
        .overlay { if store.monsters.isEmpty { ProgressView("Loading bestiary…") } }
        .searchable(text: $query)
        .navigationTitle("Bestiary (\(filtered.count))")
        .toolbar { FilterButton(list: "bestiary", items: store.monsters, facets: Self.facets) }
        .task {
            await store.load()
            if selection == nil, let name = UserDefaults.standard.string(forKey: "select") {
                selection = store.find(name: name, source: nil)?.id
            }
        }
    }
}

struct StatBlockView: View {
    @EnvironmentObject private var store: MonsterStore
    let monster: Monster
    @State private var fluff: JSON?
    private var m: JSON { monster.raw }

    /// The creature's artwork and lore, below the stat block.
    @ViewBuilder
    private func lore(_ f: JSON) -> some View {
        let images = f["images"]?.array ?? []
        let text = f["entries"]?.array ?? []
        if !images.isEmpty || !text.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("About").font(.title2.bold()).foregroundStyle(Color.statRed)
                if !images.isEmpty { EntriesView(entries: Array(images.prefix(1))) }
                if !text.isEmpty { EntriesView(entries: text) }
            }
            .padding(.top, 8)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(monster.name).font(.largeTitle.bold()).foregroundStyle(Color.statRed)
                        Text(monster.subtitle).italic()
                    }
                    Spacer()
                    if let token = LocalImage.tokenPath(m) { LocalImage(path: token, maxHeight: 110) }
                }
                rule
                VStack(alignment: .leading, spacing: 3) {
                    line("AC", MonsterFormat.ac(m))
                    if let ini = MonsterFormat.initiative(m) { line("Initiative", ini) }
                    line("HP", MonsterFormat.hp(m))
                    line("Speed", MonsterFormat.speed(m))
                }
                rule
                abilityGrid
                rule
                VStack(alignment: .leading, spacing: 3) {
                    if let s = MonsterFormat.bonuses(m["save"], keyMap: MonsterFormat.abilityNames.mapValues { String($0.prefix(3)) }) { line("Saving Throws", s) }
                    if let s = MonsterFormat.bonuses(m["skill"]) { line("Skills", s) }
                    if let s = MonsterFormat.damageList(m["vulnerable"], key: "vulnerable") { line("Vulnerabilities", s) }
                    if let s = MonsterFormat.damageList(m["resist"], key: "resist") { line("Resistances", s) }
                    if let s = MonsterFormat.damageList(m["immune"], key: "immune") { line("Damage Immunities", s) }
                    if let s = MonsterFormat.damageList(m["conditionImmune"], key: "conditionImmune") { line("Condition Immunities", s) }
                    line("Senses", MonsterFormat.senses(m))
                    line("Languages", (m["languages"]?.array ?? []).compactMap(\.string).joined(separator: ", ").ifEmpty("—"))
                    if let cr = MonsterFormat.cr(m) { line("CR", cr) }
                }
                rule
                section(nil, prop: "trait", spellcasting: "trait")
                section("Actions", prop: "action", spellcasting: "action")
                section("Bonus Actions", prop: "bonus", spellcasting: "bonus")
                section("Reactions", prop: "reaction", spellcasting: "reaction")
                legendary
                section("Mythic Actions", prop: "mythic", spellcasting: "mythic")
                lair
                if let fluff { lore(fluff) }
                Text("Source: \(monster.source)\(m["page"]?.int.map { ", page \($0)" } ?? "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .textSelection(.enabled)
        }
        .navigationTitle(monster.name)
        .favoriteToolbar("monster|" + monster.id)
        .task(id: monster.id) { fluff = await store.fluff(for: monster) }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var rule: some View { Rectangle().fill(Color.statRed.opacity(0.7)).frame(height: 2) }

    private func line(_ label: String, _ value: String) -> some View {
        var a = AttributedString("\(label) ")
        a.inlinePresentationIntent = .stronglyEmphasized
        return Text(a + TagText.render(value)).fixedSize(horizontal: false, vertical: true)
    }

    private var abilityGrid: some View {
        let saves = m["save"]?.object ?? [:]
        return Grid(horizontalSpacing: 8, verticalSpacing: 2) {
            GridRow {
                ForEach(MonsterFormat.abilities, id: \.self) { ab in Text(ab.uppercased()).font(.caption.bold()) }
            }
            GridRow {
                ForEach(MonsterFormat.abilities, id: \.self) { ab in
                    let score = m[ab]?.int ?? 10
                    Text("\(score)").font(.headline)
                }
            }
            GridRow {
                ForEach(MonsterFormat.abilities, id: \.self) { ab in
                    let mod = MonsterFormat.mod(m[ab]?.int ?? 10)
                    let save = saves[ab]?.string
                    Text(save.map { "\(MonsterFormat.signed(mod)) / \($0)" } ?? MonsterFormat.signed(mod))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Spellcasting blocks go in the section named by their `displayAs` (default: traits).
    private func spellcasting(for placement: String) -> [JSON] {
        (m["spellcasting"]?.array ?? [])
            .filter { ($0["displayAs"]?.string ?? "trait") == placement }
            .map(MonsterFormat.spellcastingEntry)
    }

    @ViewBuilder
    private func section(_ title: String?, prop: String, spellcasting placement: String) -> some View {
        let entries = (placement == "trait" ? spellcasting(for: placement) : []) + (m[prop]?.array ?? [])
            + (placement == "trait" ? [] : spellcasting(for: placement))
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let title { header(title) }
                if let intro = m["\(prop)Header"]?.array { EntriesView(entries: intro, depth: 2) }
                ForEach(Array(entries.enumerated()), id: \.offset) { _, e in namedBlock(e) }
            }
        }
    }

    private func header(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.bold()).foregroundStyle(Color.statRed)
            Rectangle().fill(Color.statRed.opacity(0.4)).frame(height: 1)
        }
    }

    /// A trait or action: bold-italic name run into its first paragraph.
    @ViewBuilder
    private func namedBlock(_ e: JSON) -> some View {
        let children = e["entries"]?.array ?? []
        if let name = e["name"]?.string {
            var lead = TagText.render(name + ".")
            let _ = { lead.inlinePresentationIntent = [.stronglyEmphasized, .emphasized] }()
            if let first = children.first?.string {
                VStack(alignment: .leading, spacing: 6) {
                    Text(lead + AttributedString(" ") + TagText.render(first)).fixedSize(horizontal: false, vertical: true)
                    EntriesView(entries: Array(children.dropFirst()), depth: 2)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(lead)
                    EntriesView(entries: children, depth: 2)
                }
            }
        } else {
            EntryView(entry: e, depth: 2)
        }
    }

    @ViewBuilder
    private var legendary: some View {
        if let actions = m["legendary"]?.array, !actions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                header("Legendary Actions")
                if let h = m["legendaryHeader"]?.array {
                    EntriesView(entries: h, depth: 2)
                } else {
                    let uses = m["legendaryActions"]?.int ?? 3
                    let lair = m["legendaryActionsLair"]?.int
                    let other = MonsterFormat.shortName(m, title: false)
                    let title = MonsterFormat.shortName(m, title: true)
                    Text("Legendary Action Uses: \(uses)\(lair.map { " (\($0) in Lair)" } ?? ""). Immediately after another creature's turn, \(other) can expend a use to take one of the following actions. \(title) regains all expended uses at the start of each of its turns.")
                        .italic()
                }
                ForEach(Array(actions.enumerated()), id: \.offset) { _, e in namedBlock(e) }
            }
        }
    }

    @ViewBuilder
    private var lair: some View {
        if let ref = m["legendaryGroup"], let key = CopyResolver.key(ref), let g = store.legendaryGroups[key] {
            let parts: [(String, String)] = [("lairActions", "Lair Actions"), ("regionalEffects", "Regional Effects"), ("mythicEncounter", "Mythic Encounter")]
            ForEach(parts, id: \.0) { prop, title in
                if let entries = g[prop]?.array, !entries.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        header(title)
                        EntriesView(entries: entries, depth: 2)
                    }
                }
            }
        }
    }
}

extension Color {
    static let statRed = Color(red: 0.55, green: 0.1, blue: 0.08)
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
