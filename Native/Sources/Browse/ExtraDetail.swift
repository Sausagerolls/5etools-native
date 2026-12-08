import Foundation

/// Text for record kinds whose content is not in `entries`: tables, cards and decks, recipes, psionic modes,
/// cults, bastion facilities. Everything is returned as ordinary entries for EntriesView.
enum ExtraDetail {
    static func lines(_ e: Entity) -> [(String, String)] {
        let r = e.raw
        var out: [(String, String)] = []
        switch e.kind {
        case "skill":
            if let a = r["ability"]?.string { out.append(("Ability", MonsterFormat.abilityNames[a] ?? a)) }
        case "facility":
            if let t = r["facilityType"]?.string { out.append(("Facility Type", t.capitalizedFirst)) }
            if let l = r["level"]?.int { out.append(("Level", "\(l)")) }
            if let sp = r["space"]?.array { out.append(("Space", sp.map(\.text).map(\.capitalizedFirst).joined(separator: " or "))) }
            if let h = r["hirelings"]?.array {
                out.append(("Hirelings", h.map { $0["exact"]?.text ?? $0["min"].map { "\($0.text)+" } ?? $0.text }.joined(separator: ", ")))
            }
            if let o = r["orders"]?.array { out.append(("Orders", o.map(\.text).map(\.capitalizedFirst).joined(separator: ", "))) }
            if let p = r["prerequisite"]?.array {
                let s = p.compactMap { pr -> String? in
                    if let m = pr["membership"]?.array { return "Membership in " + m.map(\.text).joined(separator: " or ") }
                    return pr["other"]?.string
                }.joined(separator: "; ")
                if !s.isEmpty { out.append(("Prerequisite", s)) }
            }
        case "psionic":
            let t = r["type"]?.string == "T" ? "Psionic Talent" : "Psionic Discipline"
            out.append(("Type", [r["order"]?.string.map { "\($0) " }, t].compactMap { $0 }.joined()))
        case "cult":
            if let t = r["type"]?.string { out.append(("Type", t)) }
        case "boon":
            if let t = r["type"]?.string { out.append(("Type", t)) }
        case "charoption":
            if let t = r["optionType"]?.array {
                let labels = ["CS": "Character Secret", "SG": "Supernatural Gift", "DG": "Dark Gift", "HB": "Heroic Background"]
                out.append(("Type", t.map { labels[$0.text] ?? $0.text }.joined(separator: ", ")))
            }
        case "card":
            if let s = r["set"]?.string { out.append(("Deck", "{@deck \(s)|\(e.source)}")) }
            if let suit = r["suit"]?.string { out.append(("Suit", suit)) }
            if let v = r["valueName"]?.string ?? r["value"]?.text { out.append(("Value", v)) }
        case "recipe":
            if let d = r["dishTypes"]?.array { out.append(("Dish", d.map(\.text).map(\.capitalizedFirst).joined(separator: ", "))) }
            if let m = r["makes"]?.string { out.append(("Makes", m)) }
            if let s = r["serves"] {
                let range: [String] = [s["min"]?.text, s["max"]?.text].compactMap { $0 }
                let txt: String = s["exact"]?.text ?? (s.int.map(String.init) ?? range.joined(separator: "–"))
                if !txt.isEmpty { out.append(("Serves", txt)) }
            }
        case "vehicleUpgrade":
            if let t = r["upgradeType"]?.array { out.append(("Upgrade Type", t.map(\.text).joined(separator: ", "))) }
        default: break
        }
        return out
    }

    static func entries(_ e: Entity) -> [JSON] {
        let r = e.raw
        switch e.kind {
        case "table":
            var t = r.object ?? [:]
            t["type"] = .string("table")
            t["name"] = nil
            if t["caption"] == nil { t["caption"] = .string(e.name) }
            return [.object(t)]
        case "tableGroup":
            return (r["tables"]?.array ?? [])
        case "card":
            var out: [JSON] = []
            if let face = r["face"] { out.append(face) }
            return out
        case "deck":
            var out: [JSON] = []
            if let back = r["back"] { out.append(back) }
            let cards = (r["cards"]?.array ?? []).compactMap { c -> JSON? in
                let uid = c.string ?? c["uid"]?.string ?? ""
                let p = uid.components(separatedBy: "|")
                guard let name = p.first, !name.isEmpty else { return nil }
                let count = c["count"]?.int.map { $0 > 1 ? " ×\($0)" : "" } ?? ""
                let set = p.count > 1 ? p[1] : e.name
                let src = p.count > 2 ? p[2] : e.source
                return .string("{@card \(name)|\(set)|\(src)}\(count)")
            }
            if !cards.isEmpty {
                out.append(section("Cards (\(cards.count))", [.object(["type": .string("list"), "items": .array(cards)])]))
            }
            return out
        case "psionic":
            var out: [JSON] = []
            if let f = r["focus"]?.string { out.append(.string("{@b Psychic Focus.} \(f)")) }
            for m in r["modes"]?.array ?? [] {
                var name = m["name"]?.string ?? ""
                if let c = m["cost"] {
                    let lo = c["min"]?.int ?? 0, hi = c["max"]?.int ?? lo
                    name += lo == hi ? " (\(lo) psi)" : " (\(lo)–\(hi) psi)"
                }
                if let conc = m["concentration"] { name += "; conc., \(conc["duration"]?.text ?? "") \(conc["unit"]?.text ?? "")" }
                out.append(section(name, (m["entries"]?.array ?? []) + (m["submodes"]?.array ?? [])))
            }
            return out
        case "cult":
            var out: [JSON] = []
            for (k, title) in [("goal", "Goal"), ("cultists", "Typical Cultists"), ("signatureSpells", "Signature Spells")] {
                if let v = r[k]?["entry"] ?? r[k] { out.append(section(title, v.array ?? [v["entries"] ?? v])) }
            }
            return out
        case "recipe":
            return recipe(r)
        default:
            return []
        }
    }

    private static func section(_ name: String, _ body: [JSON]) -> JSON {
        .object(["type": .string("entries"), "name": .string(name), "entries": .array(body)])
    }

    private static func recipe(_ r: JSON) -> [JSON] {
        var out: [JSON] = []
        let ingredients = (r["ingredients"]?.array ?? []).map(ingredient)
        if !ingredients.isEmpty {
            out.append(section("Ingredients", [.object(["type": .string("list"), "items": .array(ingredients)])]))
        }
        if let eq = r["equipment"]?.array, !eq.isEmpty {
            out.append(section("Equipment", [.object(["type": .string("list"), "items": .array(eq.map(ingredient))])]))
        }
        if let ins = r["instructions"]?.array {
            out.append(section("Instructions", [.object(["type": .string("list"), "style": .string("list-decimal"), "items": .array(ins)])]))
        }
        if let note = r["noteCook"]?.array { out.append(section("Cook's Note", note)) }
        return out
    }

    /// Recipe ingredients carry amounts as `{=amount1/v}` placeholders (v = vulgar fraction).
    private static func ingredient(_ j: JSON) -> JSON {
        guard let o = j.object else { return j }
        if let entries = o["entries"]?.array {
            var copy = o
            copy["entries"] = .array(entries.map(ingredient))
            return .object(copy)
        }
        guard let text = o["entry"]?.string else { return j }
        var props: [String: Double] = [:]
        for (k, v) in o { if let n = v.number { props[k] = n } }
        let re = try! NSRegularExpression(pattern: #"\{=([A-Za-z0-9]+)(?:/([a-z]+))?\}"#)
        var out = text
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let key = ns.substring(with: m.range(at: 1))
            let mods = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            guard let n = props[key] else { continue }
            out = (out as NSString).replacingCharacters(in: m.range, with: format(n, mods))
        }
        return .string(out)
    }

    static func format(_ n: Double, _ mods: String) -> String {
        var v = n
        if mods.contains("c") { v = v.rounded(.up) }
        if mods.contains("f") { v = v.rounded(.down) }
        if mods.contains("r") { v = v.rounded() }
        if mods.contains("v") { return vulgar(v) }
        return v == v.rounded() ? String(Int(v)) : String(v)
    }

    /// 1.5 -> "1½", 0.33 -> "⅓".
    static func vulgar(_ n: Double) -> String {
        let whole = Int(n.rounded(.down))
        let frac = n - Double(whole)
        let table: [(Double, String)] = [(0.125, "⅛"), (0.25, "¼"), (0.33, "⅓"), (0.375, "⅜"), (0.5, "½"),
                                         (0.625, "⅝"), (0.66, "⅔"), (0.75, "¾"), (0.875, "⅞")]
        guard frac > 0.01 else { return "\(whole)" }
        let best = table.min { abs($0.0 - frac) < abs($1.0 - frac) }!
        guard abs(best.0 - frac) < 0.05 else { return String(format: "%g", n) }
        return (whole > 0 ? "\(whole)" : "") + best.1
    }
}
