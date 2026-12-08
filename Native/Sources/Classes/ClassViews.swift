import SwiftUI

struct ClassList: View {
    @EnvironmentObject private var store: ClassStore
    @ObservedObject private var filters = FilterStore.shared
    @Binding var selection: String?

    static let facets: [Facet<DClass>] = [
        .source(\.source),
        Facet(id: "caster", title: "Spellcasting", values: { c in
            switch c.raw["casterProgression"]?.string {
            case "full": return ["Full caster"]
            case "1/2", "artificer": return ["Half caster"]
            case "1/3": return ["Third caster"]
            case "pact": return ["Pact magic"]
            default: return ["None"]
            }
        }),
    ]

    var body: some View {
        List(filters.apply(store.classes, list: "classes", facets: Self.facets), selection: $selection) { c in
            NavigationLink(value: c.id) {
                HStack {
                    Text(c.name)
                    Spacer()
                    Text(c.source).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
        .overlay { if store.classes.isEmpty { ProgressView() } }
        .navigationTitle("Classes")
        .toolbar { FilterButton(list: "classes", items: store.classes, facets: Self.facets) }
        .task {
            await store.load()
            if selection == nil, let name = UserDefaults.standard.string(forKey: "select") {
                selection = (store.classes.first { $0.name == name && $0.source == "XPHB" } ?? store.classes.first { $0.name == name })?.id
            }
        }
    }
}

struct ClassDetail: View {
    @EnvironmentObject private var store: ClassStore
    let cls: DClass
    @State private var subclassIndex: Int? = nil
    private var c: JSON { cls.raw }

    private var subclass: JSON? { subclassIndex.flatMap { cls.subclasses.indices.contains($0) ? cls.subclasses[$0] : nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(cls.name).font(.largeTitle.bold())
                Text("Source: \(cls.source)\(c["page"]?.int.map { ", page \($0)" } ?? "")").font(.footnote).foregroundStyle(.secondary)
                proficiencies
                ClassTableView(cls: cls, store: store)
                subclassPicker
                features
            }
            .padding()
            .frame(maxWidth: 900, alignment: .leading)
            .textSelection(.enabled)
        }
        .navigationTitle(cls.name)
        .favoriteToolbar("class|" + cls.id)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: cls.id) { subclassIndex = nil }
        .onAppear {
            // Launch argument `-subclass "Evoker"` preselects a subclass (for testing).
            if let name = UserDefaults.standard.string(forKey: "subclass") {
                subclassIndex = cls.subclasses.firstIndex { $0["name"]?.string == name || $0["shortName"]?.string == name }
            }
        }
    }

    private var proficiencies: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let hd = c["hd"] {
                labeled("Hit Point Die", "D\(hd["faces"]?.int ?? 0) per \(cls.name) level")
            }
            if let saves = c["proficiency"]?.array {
                labeled("Saving Throws", saves.compactMap { $0.string.flatMap { MonsterFormat.abilityNames[$0] } }.joined(separator: ", "))
            }
            let sp = c["startingProficiencies"]
            if let armor = sp?["armor"]?.array { labeled("Armor", armor.map { $0.string ?? $0["full"]?.string ?? "" }.joined(separator: ", ").capitalizedFirst) }
            if let weapons = sp?["weapons"]?.array { labeled("Weapons", weapons.map { $0.string ?? $0["full"]?.string ?? "" }.joined(separator: ", ").capitalizedFirst) }
            if let tools = sp?["tools"]?.array { labeled("Tools", tools.compactMap(\.string).joined(separator: ", ")) }
            if let skills = sp?["skills"]?.array { labeled("Skills", skillText(skills)) }
            if let eq = c["startingEquipment"]?["entries"]?.array?.compactMap(\.string) {
                labeled("Starting Equipment", eq.joined(separator: " "))
            }
        }
    }

    private func skillText(_ skills: [JSON]) -> String {
        skills.map { s in
            if let ch = s["choose"] {
                let from = (ch["from"]?.array ?? []).compactMap(\.string).map { $0.split(separator: " ").map { $0.capitalized }.joined(separator: " ") }
                return "Choose \(ch["count"]?.int ?? 1): \(from.joined(separator: ", "))"
            }
            if let any = s["any"]?.int { return "Choose any \(any)" }
            return (s.object ?? [:]).keys.sorted().map(\.capitalized).joined(separator: ", ")
        }.joined(separator: "; ")
    }

    private func labeled(_ l: String, _ v: String) -> some View {
        var a = AttributedString("\(l): "); a.inlinePresentationIntent = .stronglyEmphasized
        return Text(a + TagText.render(v)).fixedSize(horizontal: false, vertical: true)
    }

    private var subclassPicker: some View {
        HStack {
            Text(c["subclassTitle"]?.string ?? "Subclass").font(.headline)
            Picker("Subclass", selection: $subclassIndex) {
                Text("None").tag(Int?.none)
                ForEach(Array(cls.subclasses.enumerated()), id: \.offset) { i, sc in
                    Text("\(sc["name"]?.string ?? "") (\(sc["source"]?.string ?? ""))").tag(Int?.some(i))
                }
            }
            .labelsHidden()
        }
    }

    /// Class features in level order; subclass features are inserted at each "gain subclass feature" level.
    private var features: some View {
        let refs = c["classFeatures"]?.array ?? []
        let subRefs = subclass?["subclassFeatures"]?.array?.compactMap(\.string) ?? []
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                let refString = ref.string ?? ref["classFeature"]?.string ?? ""
                let level = refString.components(separatedBy: "|").dropFirst(3).first ?? ""
                if let f = store.classFeature(refString) {
                    featureBlock(f, level: level, isSubclass: false)
                }
                if ref["gainSubclassFeature"]?.bool == true {
                    ForEach(subRefs.filter { $0.components(separatedBy: "|").dropFirst(5).first == level }, id: \.self) { sr in
                        if let sf = store.subclassFeature(sr) { featureBlock(sf, level: level, isSubclass: true) }
                    }
                }
            }
        }
    }

    private func featureBlock(_ f: JSON, level: String, isSubclass: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(f["name"]?.string ?? "").font(.title3.bold()).foregroundStyle(isSubclass ? Color.purple : Color.primary)
                Spacer()
                Text("Level \(level)").font(.caption).foregroundStyle(.secondary)
            }
            EntriesView(entries: store.expand(f["entries"]?.array ?? []), depth: 1)
        }
        .padding(isSubclass ? 10 : 0)
        .background(isSubclass ? Color.purple.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The level 1–20 progression table: PB, features, then the class's own columns.
struct ClassTableView: View {
    let cls: DClass
    let store: ClassStore

    private var featureNames: [Int: [String]] {
        var out: [Int: [String]] = [:]
        for ref in cls.raw["classFeatures"]?.array ?? [] {
            let s = ref.string ?? ref["classFeature"]?.string ?? ""
            let p = s.components(separatedBy: "|")
            if p.count > 3, let lvl = Int(p[3]) { out[lvl, default: []].append(p[0]) }
        }
        return out
    }

    private var groups: [(labels: [String], rows: [[JSON]])] {
        (cls.raw["classTableGroups"]?.array ?? []).map { g in
            let labels = (g["colLabels"]?.array ?? []).map { TagText.plain($0.text) }
            let rows = (g["rows"]?.array ?? g["rowsSpellProgression"]?.array ?? []).map { $0.array ?? [] }
            return (labels, rows)
        }
    }

    var body: some View {
        let groups = self.groups
        let names = featureNames
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("Level").bold(); Text("PB").bold(); Text("Features").bold()
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                        ForEach(Array(g.labels.enumerated()), id: \.offset) { _, l in Text(l).bold() }
                    }
                }
                Divider()
                ForEach(1...20, id: \.self) { lvl in
                    GridRow {
                        Text("\(lvl)")
                        Text("+\((lvl - 1) / 4 + 2)")
                        Text(names[lvl]?.joined(separator: ", ") ?? "—").frame(maxWidth: 320, alignment: .leading)
                        ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                            let row = g.rows.indices.contains(lvl - 1) ? g.rows[lvl - 1] : []
                            ForEach(Array(g.labels.indices), id: \.self) { i in
                                Text(row.indices.contains(i) ? cellText(row[i]) : "")
                            }
                        }
                    }
                    .background(lvl % 2 == 0 ? Color.secondary.opacity(0.08) : .clear)
                }
            }
            .font(.callout)
            .padding(.vertical, 4)
        }
    }

    private func cellText(_ j: JSON) -> String {
        if let n = j.number { return n == 0 ? "—" : JSON.number(n).text }
        if let s = j.string { return TagText.plain(s) }
        switch j["type"]?.string {
        case "dice":
            return (j["toRoll"]?.array ?? []).map { "\($0["number"]?.int ?? 1)d\($0["faces"]?.int ?? 0)" }.joined(separator: "+")
        case "bonus": return "+\(j["value"]?.int ?? 0)"
        case "bonusSpeed": return "+\(j["value"]?.int ?? 0) ft."
        default: return j["value"]?.text ?? ""
        }
    }
}
