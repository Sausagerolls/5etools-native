import SwiftUI

struct SpellList: View {
    @EnvironmentObject private var store: SpellStore
    @ObservedObject private var filters = FilterStore.shared
    @Binding var selection: String?
    @State private var query = ""

    static let facets: [Facet<Spell>] = [
        .source(\.source),
        Facet(id: "level", title: "Level", values: { [String($0.level)] }, label: { Spell.levelName(Int($0) ?? 0) },
              order: (0...9).map(String.init)),
        Facet(id: "school", title: "School", values: { [$0.schoolCode] }, label: { Spell.schools[$0] ?? $0 }),
        Facet(id: "class", title: "Class", values: \.classes),
        Facet(id: "components", title: "Components", values: { s in
            let c = s.raw["components"]
            var out: [String] = []
            if c?["v"]?.bool == true { out.append("Verbal") }
            if c?["s"]?.bool == true { out.append("Somatic") }
            if c?["m"] != nil { out.append("Material") }
            if c?["m"]?["cost"] != nil { out.append("Material with cost") }
            return out
        }),
        Facet(id: "other", title: "Other", values: { s in
            var out: [String] = []
            if s.isRitual { out.append("Ritual") }
            if s.isConcentration { out.append("Concentration") }
            return out
        }),
    ]

    private var filtered: [Spell] {
        filters.apply(store.spells, list: "spells", facets: Self.facets).filter { s in
            query.isEmpty || s.name.localizedCaseInsensitiveContains(query)
                || s.classes.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        List(filtered, selection: $selection) { spell in
            NavigationLink(value: spell.id) { SpellRow(spell: spell) }
        }
        .overlay {
            if store.spells.isEmpty {
                if let e = store.error { Text(e).foregroundStyle(.red).padding() } else { ProgressView("Loading spells…") }
            }
        }
        .searchable(text: $query, prompt: "Name or class")
        .navigationTitle("Spells (\(filtered.count))")
        .toolbar { FilterButton(list: "spells", items: store.spells, facets: Self.facets) }
        .task {
            await store.load()
            // Launch argument `-select "Fireball"` preselects a spell (for testing).
            if selection == nil, let name = UserDefaults.standard.string(forKey: "select") {
                selection = store.find(name: name, source: nil)?.id
            }
        }
    }
}

struct SpellRow: View {
    let spell: Spell
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(spell.name)
                Text("\(spell.levelText) · \(spell.school)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if spell.isConcentration { Text("C").font(.caption2.bold()).foregroundStyle(.orange) }
            Text(spell.source).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
    }
}

struct SpellDetail: View {
    let spell: Spell

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spell.name).font(.largeTitle.bold())
                    Text(spell.subtitle).italic().foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    field("Casting Time", spell.castingTime)
                    field("Range", spell.range)
                    field("Components", spell.components)
                    field("Duration", spell.duration)
                }
                Divider()
                EntriesView(entries: spell.raw["entries"]?.array ?? [])
                if let higher = spell.raw["entriesHigherLevel"]?.array {
                    EntriesView(entries: higher, depth: 1)
                }
                if !spell.classes.isEmpty {
                    Divider()
                    field("Classes", spell.classes.joined(separator: ", "))
                }
                Text("Source: \(spell.source)\(spell.raw["page"]?.int.map { ", page \($0)" } ?? "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .textSelection(.enabled)
        }
        .navigationTitle(spell.name)
        .favoriteToolbar("spell|" + spell.id)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func field(_ label: String, _ value: String) -> some View {
        Text("**\(label):** ") + Text(value)
    }

}
