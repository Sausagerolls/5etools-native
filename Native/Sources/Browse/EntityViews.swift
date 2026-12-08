import SwiftUI

struct EntityList: View {
    @EnvironmentObject private var store: EntityStore
    let category: Category
    @Binding var selection: String?
    @ObservedObject private var filters = FilterStore.shared
    @State private var query = ""

    private var all: [Entity] { store.byCategory[category.id] ?? [] }

    private var items: [Entity] {
        let f = filters.apply(all, list: "entity." + category.id, facets: category.facets)
        return query.isEmpty ? f : f.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List(items, selection: $selection) { e in
            NavigationLink(value: e.id) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(e.name)
                        if !e.subtitle.isEmpty { Text(e.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text(e.source).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
        .overlay { if store.byCategory[category.id] == nil { ProgressView() } }
        .searchable(text: $query)
        .navigationTitle("\(category.title) (\(items.count))")
        .toolbar { FilterButton(list: "entity." + category.id, items: all, facets: category.facets) }
        .task(id: category.id) {
            await store.load(category)
            if selection == nil, let name = UserDefaults.standard.string(forKey: "select") {
                selection = store.byCategory[category.id]?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id
            }
        }
    }
}

struct EntityDetail: View {
    let entity: Entity

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(entity.name).font(.largeTitle.bold())
                if !entity.subtitle.isEmpty { Text(entity.subtitle).italic().foregroundStyle(.secondary) }
                if let prereq = prerequisite { Text("**Prerequisite:** ") + Text(TagText.render(prereq)) }
                EntityHeader(entity: entity)
                Divider()
                if !mainEntries.isEmpty { EntriesView(entries: mainEntries) }
                let extra = ExtraDetail.entries(entity)
                if !extra.isEmpty { EntriesView(entries: extra) }
                if entity.kind == "item" || entity.kind == "baseitem" { ItemRulesView(entity: entity) }
                if let actions = entity.raw["actionEntries"]?.array, !actions.isEmpty {
                    EntriesView(entries: [.object(["type": .string("entries"), "name": .string("Actions"), "entries": .array(actions)])])
                }
                if let variants = entity.raw["_variants"]?.array, !variants.isEmpty {
                    EntriesView(entries: [.object(["type": .string("entries"), "name": .string("Specific Variants (\(variants.count))"),
                                                   "entries": .array([.object(["type": .string("list"), "items": .array(variants)])])])])
                }
                if entity.kind == "vehicle" { EntriesView(entries: VehicleFormat.sections(entity.raw)) }
                if let f = entity.fluff {
                    let text = f["entries"]?.array ?? []
                    if !text.isEmpty {
                        if !mainEntries.isEmpty { Divider() }
                        EntriesView(entries: text)
                    }
                    if let images = f["images"]?.array, !images.isEmpty { EntriesView(entries: Array(images.prefix(2))) }
                }
                Text("Source: \(entity.source)\(entity.raw["page"]?.int.map { ", page \($0)" } ?? "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .textSelection(.enabled)
        }
        .navigationTitle(entity.name)
        .favoriteToolbar(entity.id)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var mainEntries: [JSON] {
        entity.raw["entries"]?.array ?? (entity.raw["entry"].map { [$0] } ?? [])
    }

    /// Rough text for the common prerequisite shapes (level, ability, feat, other).
    private var prerequisite: String? {
        guard let list = entity.raw["prerequisite"]?.array, !list.isEmpty else { return nil }
        let parts = list.map { p -> String in
            var bits: [String] = []
            if let l = p["level"] { bits.append("Level \(l.int ?? l["level"]?.int ?? 0)+") }
            for a in p["ability"]?.array ?? [] {
                bits += (a.object ?? [:]).map { "\($0.key.uppercased()) \($0.value.text)+" }
            }
            for f in p["feat"]?.array ?? [] { if let s = f.string { bits.append("{@feat \(s)}") } }
            if let o = p["other"]?.string { bits.append(o) }
            if p["spellcasting"]?.bool == true || p["spellcasting2020"]?.bool == true { bits.append("Spellcasting or Pact Magic feature") }
            return bits.joined(separator: ", ")
        }
        let s = parts.filter { !$0.isEmpty }.joined(separator: " or ")
        return s.isEmpty ? nil : s
    }
}
