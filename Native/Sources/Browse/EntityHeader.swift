import SwiftUI

/// Item type and property names from items-base.json, keyed by "ABBR|SOURCE" and "ABBR".
enum ItemMeta {
    typealias Tables = (types: [String: String], typeEntries: [String: [JSON]], props: [String: (name: String, entries: [JSON])], mastery: [String: [JSON]])
    nonisolated(unsafe) private static var cache: Tables?
    static func reset() { cache = nil }
    static var tables: Tables {
        if let c = cache { return c }
        let t = load()
        cache = t
        return t
    }

    private static func load() -> Tables {
        let j = (try? DataStore.load("items-base.json")) ?? .null
        var typeEntries: [String: [JSON]] = [:]
        var types: [String: String] = [:], props: [String: (String, [JSON])] = [:], mastery: [String: [JSON]] = [:]
        for t in j["itemType"]?.array ?? [] {
            guard let a = t["abbreviation"]?.string, let n = t["name"]?.string else { continue }
            types["\(a)|\(t["source"]?.string ?? "")".lowercased()] = n
            if types[a.lowercased()] == nil { types[a.lowercased()] = n }
            if let e = t["entries"]?.array { typeEntries["\(a)|\(t["source"]?.string ?? "")".lowercased()] = e }
        }
        for p in j["itemProperty"]?.array ?? [] {
            guard let a = p["abbreviation"]?.string else { continue }
            let first = p["entries"]?.array?.first
            let name = p["name"]?.string ?? first?["name"]?.string ?? a
            let value = (name, first?["entries"]?.array ?? [])
            props["\(a)|\(p["source"]?.string ?? "")".lowercased()] = value
            if props[a.lowercased()] == nil { props[a.lowercased()] = value }
        }
        for m in j["itemMastery"]?.array ?? [] {
            guard let n = m["name"]?.string else { continue }
            mastery["\(n)|\(m["source"]?.string ?? "")".lowercased()] = m["entries"]?.array ?? []
        }
        return (types, typeEntries, props, mastery)
    }

    static let damageTypes = ["A": "Acid", "B": "Bludgeoning", "C": "Cold", "F": "Fire", "O": "Force", "L": "Lightning",
                              "N": "Necrotic", "P": "Piercing", "I": "Poison", "Y": "Psychic", "R": "Radiant",
                              "S": "Slashing", "T": "Thunder"]

    static func lookupType(_ code: String) -> String? {
        let parts = code.components(separatedBy: "|")
        return tables.types[code.lowercased()] ?? tables.types[parts[0].lowercased()]
    }

    static func lookupProperty(_ code: String) -> (name: String, entries: [JSON])? {
        let parts = code.components(separatedBy: "|")
        return tables.props[code.lowercased()] ?? tables.props[parts[0].lowercased()]
    }

    /// Value is stored in copper pieces.
    static func money(_ cp: Double) -> String {
        if cp >= 100, cp.truncatingRemainder(dividingBy: 100) == 0 { return "\(Int(cp / 100).formatted()) GP" }
        if cp >= 10, cp.truncatingRemainder(dividingBy: 10) == 0 { return "\(Int(cp / 10)) SP" }
        return "\(Int(cp)) CP"
    }
}

/// Key facts shown above an entity's text: item stats, species traits.
struct EntityHeader: View {
    let entity: Entity
    private var r: JSON { entity.raw }

    var body: some View {
        let rows = lines
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    var label = AttributedString("\(row.0): ")
                    let _ = { label.inlinePresentationIntent = .stronglyEmphasized }()
                    Text(label + TagText.render(row.1)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var lines: [(String, String)] {
        switch entity.kind {
        case "item", "baseitem": return itemLines
        case "race": return raceLines
        case "language": return languageLines
        case "deity": return deityLines
        case "object": return objectLines
        case "vehicle": return VehicleFormat.lines(r)
        default: return ExtraDetail.lines(entity)
        }
    }

    private var itemLines: [(String, String)] {
        var out: [(String, String)] = []
        var typeParts: [String] = []
        if r["wondrous"]?.bool == true { typeParts.append("Wondrous item") }
        if let t = r["type"]?.string, let n = ItemMeta.lookupType(t) {
            // "Melee Weapon" + martial category reads as "Martial Melee Weapon".
            if let cat = r["weaponCategory"]?.string, n.contains("Weapon") { typeParts.append("\(cat.capitalized) \(n)") }
            else { typeParts.append(n) }
        }
        if !typeParts.isEmpty { out.append(("Type", typeParts.joined(separator: ", "))) }
        if let b = r["baseItem"]?.string { out.append(("Base Item", "{@item \(b)}")) }
        if let g = r["genericVariant"], let n = g["name"]?.string {
            out.append(("Variant Of", "{@item \(n)|\(g["source"]?.string ?? "")}"))
        }
        if let v = r["value"]?.number { out.append(("Cost", ItemMeta.money(v))) }
        if let w = r["weight"] { out.append(("Weight", "\(w.text) lb.")) }
        if let d1 = r["dmg1"]?.string {
            let type = r["dmgType"]?.string.flatMap { ItemMeta.damageTypes[$0] } ?? ""
            var s = "{@damage \(d1)} \(type)"
            if let d2 = r["dmg2"]?.string { s += " (versatile {@damage \(d2)})" }
            out.append(("Damage", s))
        }
        if let ac = r["ac"]?.int { out.append(("Armor Class", "\(ac)")) }
        if let range = r["range"]?.string { out.append(("Range", "\(range) ft.")) }
        if let str = r["strength"]?.string { out.append(("Strength", str)) }
        if r["stealth"]?.bool == true { out.append(("Stealth", "Disadvantage")) }
        let props = (r["property"]?.array ?? []).compactMap { p -> String? in
            let code = p.string ?? p["uid"]?.string ?? ""
            return ItemMeta.lookupProperty(code)?.name
        }
        if !props.isEmpty { out.append(("Properties", props.joined(separator: ", "))) }
        let mastery = (r["mastery"]?.array ?? []).compactMap { $0.string ?? $0["uid"]?.string }
        if !mastery.isEmpty {
            out.append(("Mastery", mastery.map { m in
                let p = m.components(separatedBy: "|")
                return "{@itemMastery \(p[0])|\(p.count > 1 ? p[1] : "XPHB")}"
            }.joined(separator: ", ")))
        }
        if let a = r["reqAttune"] {
            out.append(("Attunement", a.bool == true ? "Required" : "Required \(a.text)"))
        }
        return out
    }

    private func list(_ key: String) -> String? {
        if let a = r[key]?.array {
            let s = a.map { $0.string ?? $0.text }.joined(separator: ", ")
            return s.isEmpty ? nil : s
        }
        return r[key]?.string
    }

    private var languageLines: [(String, String)] {
        var out: [(String, String)] = []
        if let t = r["type"]?.string { out.append(("Type", t.capitalizedFirst)) }
        if let s = list("typicalSpeakers") { out.append(("Typical Speakers", s)) }
        if let s = list("script") { out.append(("Script", s)) }
        if let s = list("dialects") { out.append(("Dialects", s)) }
        return out
    }

    private var deityLines: [(String, String)] {
        var out: [(String, String)] = []
        if let t = r["title"]?.string { out.append(("Title", t.capitalizedFirst)) }
        if let p = r["pantheon"]?.string { out.append(("Pantheon", p)) }
        if let c = r["category"]?.string { out.append(("Category", c)) }
        let a = MonsterFormat.alignment(r)
        if !a.isEmpty { out.append(("Alignment", a.capitalizedFirst)) }
        if let d = list("domains") { out.append(("Domains", d)) }
        if let p = r["province"]?.string { out.append(("Province", p)) }
        if let s = list("symbol") { out.append(("Symbol", s)) }
        if let s = list("altNames") { out.append(("Alternate Names", s)) }
        return out
    }

    private var objectLines: [(String, String)] {
        var out: [(String, String)] = []
        let size = (r["size"]?.array ?? []).compactMap { $0.string.flatMap { Entity.sizes[$0] } }.joined(separator: " or ")
        if !size.isEmpty { out.append(("Size", size)) }
        if let ac = r["ac"] { out.append(("Armor Class", ac.int.map(String.init) ?? ac["ac"]?.text ?? ac.text)) }
        if let hp = r["hp"] { out.append(("Hit Points", hp.int.map(String.init) ?? hp["average"]?.text ?? hp.text)) }
        if let sp = r["speed"]?.int { out.append(("Speed", "\(sp) ft.")) }
        let scores = ["str", "dex", "con", "int", "wis", "cha"].compactMap { k in r[k]?.int.map { "\(k.uppercased()) \($0)" } }
        if !scores.isEmpty { out.append(("Abilities", scores.joined(separator: ", "))) }
        if let s = list("senses") { out.append(("Senses", s)) }
        if let s = list("immune") { out.append(("Damage Immunities", s)) }
        if let s = list("resist") { out.append(("Damage Resistances", s)) }
        if let s = list("conditionImmune") { out.append(("Condition Immunities", s)) }
        return out
    }

    private var raceLines: [(String, String)] {
        var out: [(String, String)] = []
        if let types = r["creatureTypes"]?.array {
            out.append(("Creature Type", types.compactMap(\.string).map(\.capitalized).joined(separator: ", ")))
        }
        let size = (r["size"]?.array ?? []).compactMap { $0.string.flatMap { Entity.sizes[$0] } }.joined(separator: " or ")
        if !size.isEmpty { out.append(("Size", size)) }
        if let sp = r["speed"] {
            if let n = sp.int { out.append(("Speed", "\(n) feet")) }
            else if let o = sp.object {
                let parts = ["walk", "fly", "swim", "climb", "burrow"].compactMap { k -> String? in
                    guard let v = o[k] else { return nil }
                    let amount = v.int.map(String.init) ?? (v.bool == true ? "equal to walking speed" : v.text)
                    return k == "walk" ? "\(amount) feet" : "\(k.capitalized) \(amount)\(v.int != nil ? " feet" : "")"
                }
                out.append(("Speed", parts.joined(separator: ", ")))
            }
        }
        if let abilities = r["ability"]?.array, !abilities.isEmpty {
            let text = abilities.map { a -> String in
                var bits = (a.object ?? [:]).compactMap { k, v -> String? in
                    guard let n = v.int else { return nil }
                    return "\(k.uppercased()) \(MonsterFormat.signed(n))"
                }.sorted()
                if let ch = a["choose"] {
                    let from = (ch["from"]?.array ?? []).compactMap(\.string).map { $0.uppercased() }
                    bits.append("choose \(ch["count"]?.int ?? 1) of \(from.joined(separator: ", ")) \(MonsterFormat.signed(ch["amount"]?.int ?? 1))")
                }
                return bits.joined(separator: ", ")
            }.filter { !$0.isEmpty }.joined(separator: "; or ")
            if !text.isEmpty { out.append(("Ability Scores", text)) }
        }
        if let dv = r["darkvision"]?.int { out.append(("Darkvision", "\(dv) feet")) }
        return out
    }
}

/// Base items (e.g. Longsword) have no text of their own; show their property and mastery rules instead.
struct ItemRulesView: View {
    let entity: Entity

    /// Items with no text of their own (art objects, gear) get their item type's description.
    private var typeText: [(String, [JSON])] {
        guard entity.raw["entries"] == nil, let t = entity.raw["type"]?.string else { return [] }
        let p = t.components(separatedBy: "|")
        let src = p.count > 1 ? p[1] : entity.source
        let e = ItemMeta.tables.typeEntries["\(p[0])|\(src)".lowercased()]
        return e.map { [("", $0)] } ?? []
    }

    var body: some View {
        let props = (entity.raw["property"]?.array ?? []).compactMap { p -> (String, [JSON])? in
            ItemMeta.lookupProperty(p.string ?? p["uid"]?.string ?? "").map { ($0.name, $0.entries) }
        }
        let masteries = (entity.raw["mastery"]?.array ?? []).compactMap { m -> (String, [JSON])? in
            let code = m.string ?? m["uid"]?.string ?? ""
            let p = code.components(separatedBy: "|")
            let key = "\(p[0])|\(p.count > 1 ? p[1] : "XPHB")".lowercased()
            return ItemMeta.tables.mastery[key].map { ("Mastery: \(p[0])", $0) }
        }
        let all = typeText + props + masteries
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(all.enumerated()), id: \.offset) { _, pair in
                    if pair.0.isEmpty { EntriesView(entries: pair.1) } else {
                        EntryView(entry: .object(["type": .string("entries"), "name": .string(pair.0), "entries": .array(pair.1)]), depth: 1)
                    }
                }
            }
        }
    }
}
