import SwiftUI

/// Vehicle sections (hull, weapons, stations, actions...) turned into ordinary entries for EntriesView.
enum VehicleFormat {
    static let types = ["SHIP": "Ship", "SPELLJAMMER": "Spelljammer Ship", "INFWAR": "Infernal War Machine",
                        "ELEMENTAL_AIRSHIP": "Elemental Airship", "OBJECT": "Object", "CREATURE": "Creature"]

    /// Key facts shown at the top, in the same style as other entity headers.
    static func lines(_ r: JSON) -> [(String, String)] {
        var out: [(String, String)] = []
        if let t = r["vehicleType"]?.string { out.append(("Type", types[t] ?? t)) }
        let size = (r["size"]?.array?.compactMap(\.string) ?? r["size"]?.string.map { [$0] } ?? [])
            .compactMap { Entity.sizes[$0] }.joined(separator: " or ")
        if !size.isEmpty { out.append(("Size", size)) }
        if let d = r["dimensions"]?.array { out.append(("Dimensions", d.map(\.text).joined(separator: " by "))) }
        if let t = r["terrain"]?.array { out.append(("Terrain", t.map(\.text).joined(separator: ", ").capitalizedFirst)) }
        var cap: [String] = []
        if let n = r["capCreature"]?.int { cap.append("\(n) creatures") }
        if let n = r["capCrew"]?.int { cap.append("\(n) crew") }
        if let n = r["capPassenger"]?.int { cap.append("\(n) passengers") }
        if let c = r["capCargo"] { cap.append("\(c.number.map { $0.formatted() } ?? c.text) \(c.number == 1 ? "ton" : "tons") cargo") }
        if !cap.isEmpty { out.append(("Capacity", cap.joined(separator: ", "))) }
        if let ac = r["ac"] ?? r["hull"]?["ac"] { out.append(("Armor Class", ac.text)) }
        if let hp = r["hp"] ?? r["hull"] {
            var s = hp["hp"]?.text ?? hp.int.map(String.init) ?? ""
            if let dt = hp["dt"]?.int { s += " (damage threshold \(dt))" }
            if let mt = hp["mt"]?.int { s += "; mishap threshold \(mt)" }
            if !s.isEmpty { out.append(("Hit Points", s)) }
        }
        if let sp = r["speed"] { out.append(("Speed", speed(sp))) }
        if let p = r["pace"] {
            out.append(("Travel Pace", p.int.map { "\($0) miles per hour (\($0 * 24) miles per day)" }
                        ?? (p.object ?? [:]).map { "\($0.key) \($0.value.text) mph" }.sorted().joined(separator: ", ")))
        }
        if let c = r["cost"]?.number { out.append(("Cost", ItemMeta.money(c))) }
        let scores = ["str", "dex", "con", "int", "wis", "cha"].compactMap { k in
            r[k]?.int.map { "\(k.uppercased()) \($0) (\(MonsterFormat.signed(($0 - 10) >= 0 ? ($0 - 10) / 2 : ($0 - 11) / 2)))" }
        }
        if !scores.isEmpty { out.append(("Abilities", scores.joined(separator: ", "))) }
        if let s = r["immune"]?.array { out.append(("Damage Immunities", s.map(\.text).joined(separator: ", "))) }
        if let s = r["conditionImmune"]?.array {
            out.append(("Condition Immunities", s.map { "{@condition \($0.text)}" }.joined(separator: ", ")))
        }
        return out
    }

    private static func speed(_ sp: JSON) -> String {
        if let n = sp.int { return "\(n) ft." }
        return (sp.object ?? [:]).compactMap { k, v -> String? in
            guard k != "canHover" else { return nil }
            let n = v.int ?? v["number"]?.int
            return n.map { "\(k) \($0) ft.\(v["condition"]?.string.map { " \($0)" } ?? "")" }
        }.sorted().joined(separator: ", ")
    }

    /// Named sections in the site's order. Each block keeps its own stats, text and actions.
    static func sections(_ r: JSON) -> [JSON] {
        let order: [(String, String)] = [("trait", "Traits"), ("action", "Actions"), ("actionStation", "Action Stations"),
                                         ("reaction", "Reactions"), ("control", "Control"), ("movement", "Movement"),
                                         ("station", "Stations"), ("weapon", "Weapons"), ("other", "Other")]
        var out: [JSON] = []
        if let thresholds = r["actionThresholds"]?.object, !thresholds.isEmpty {
            let s = thresholds.sorted { (Int($0.key) ?? 0) > (Int($1.key) ?? 0) }
                .map { "\($0.value.text) actions with \($0.key) crew" }.joined(separator: "; ")
            out.append(entries("Action Thresholds", [.string("On its turn, the ship can take " + s + ".")]))
        }
        for (key, title) in order {
            guard let list = r[key]?.array, !list.isEmpty else { continue }
            out.append(entries(title, list.map(block)))
        }
        return out
    }

    private static func block(_ b: JSON) -> JSON {
        guard let o = b.object else { return b }
        var name = o["name"]?.string ?? ""
        if let n = o["count"]?.int, n > 1 { name += " (\(n))" }
        var body: [JSON] = []
        var stats: [String] = []
        if let size = o["size"]?.array?.compactMap(\.string).compactMap({ Entity.sizes[$0] }), !size.isEmpty {
            stats.append(size.joined(separator: " or "))
        }
        if let ac = o["ac"] { stats.append("AC \(ac.text)") }
        if let hp = o["hp"] {
            var s = "HP \(hp.int.map(String.init) ?? hp["hp"]?.text ?? hp.text)"
            if let dt = o["dt"]?.int ?? hp["dt"]?.int { s += " (damage threshold \(dt))" }
            stats.append(s)
        }
        if let c = o["crew"]?.int { stats.append("\(c) crew") }
        if let costs = o["costs"]?.array {
            stats.append(costs.compactMap { c in
                c["cost"]?.number.map { ItemMeta.money($0) + (c["note"]?.string.map { " (\($0))" } ?? "") }
            }.joined(separator: ", "))
        }
        if let speed = o["speed"]?.int { stats.append("speed \(speed) ft.") }
        if !stats.isEmpty { body.append(.string("{@i \(stats.joined(separator: ", "))}")) }
        body += o["entries"]?.array ?? []
        for a in o["action"]?.array ?? [] {
            body.append(a.object == nil ? a : .object(["type": .string("entries"), "name": a["name"] ?? .string(""),
                                                     "entries": a["entries"] ?? .array([])]))
        }
        return entries(name, body)
    }

    private static func entries(_ name: String, _ body: [JSON]) -> JSON {
        .object(["type": .string("entries"), "name": .string(name), "entries": .array(body)])
    }
}
