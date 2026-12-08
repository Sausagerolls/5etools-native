import Foundation

/// Formatting helpers that turn monster JSON into stat block text (strings may contain {@tags}).
enum MonsterFormat {
    static let xp: [String: Int] = ["0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100,
        "5": 1800, "6": 2300, "7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000,
        "14": 11500, "15": 13000, "16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000, "21": 33000,
        "22": 41000, "23": 50000, "24": 62000, "25": 75000, "26": 90000, "27": 105000, "28": 120000, "29": 135000, "30": 155000]

    static let abilities = ["str", "dex", "con", "int", "wis", "cha"]
    static let abilityNames = ["str": "Strength", "dex": "Dexterity", "con": "Constitution",
                               "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"]
    static let alignments = ["L": "lawful", "N": "neutral", "NX": "neutral", "NY": "neutral", "C": "chaotic",
                             "G": "good", "E": "evil", "U": "unaligned", "A": "any alignment"]

    static func mod(_ score: Int) -> Int { Int((Double(score - 10) / 2).rounded(.down)) }
    static func signed(_ n: Int) -> String { n >= 0 ? "+\(n)" : "\(n)" }

    static func crString(_ cr: JSON?) -> String? { cr?.string ?? cr?["cr"]?.string }

    static func crValue(_ cr: JSON?) -> Double {
        guard let s = crString(cr) else { return -1 }
        if s.contains("/") {
            let p = s.split(separator: "/").compactMap { Double($0) }
            return p.count == 2 ? p[0] / p[1] : -1
        }
        return Double(s) ?? -1
    }

    static func proficiencyBonus(cr: JSON?) -> Int {
        let v = crValue(cr)
        return v < 5 ? 2 : Int((v - 1) / 4) + 2
    }

    static func shortName(_ m: JSON, title: Bool) -> String {
        let named = m["isNamedCreature"]?.bool == true
        let prefix = named ? "" : title ? "The " : "the "
        let name = m["name"]?.string ?? ""
        if m["shortName"]?.bool == true { return prefix + name }
        if let s = m["shortName"]?.string { return prefix + (named ? s : s.lowercased()) }
        var base = String(name.split(separator: ",").first ?? "")
        base = base.replacingOccurrences(of: #"(?i)(?:adult|ancient|young) \w+ (dragon|dracolich)"#, with: "$1", options: .regularExpression)
        return prefix + (named ? String(base.split(separator: " ").first ?? "") : base.lowercased())
    }

    static func size(_ m: JSON) -> String {
        (m["size"]?.array ?? []).compactMap { $0.string.flatMap { Entity.sizes[$0] } }.joined(separator: " or ")
    }

    static func type(_ m: JSON) -> String {
        guard let t = m["type"] else { return "" }
        if let s = t.string { return s }
        var base = t["type"]?.string ?? (t["type"]?["choose"]?.array ?? []).compactMap(\.string).joined(separator: " or ")
        if let swarm = t["swarmSize"]?.string {
            base = "swarm of \(Entity.sizes[swarm] ?? swarm) \(base)s"
        }
        let tags: [String] = (t["tags"]?.array ?? []).compactMap { x in
            if let s = x.string { return s }
            guard let tag = x["tag"]?.string else { return nil }
            return [x["prefix"]?.string, tag].compactMap { $0 }.joined(separator: " ")
        }
        return tags.isEmpty ? base : "\(base) (\(tags.joined(separator: ", ")))"
    }

    static func alignment(_ m: JSON) -> String {
        guard let a = m["alignment"]?.array else { return "" }
        if let special = a.first?["special"]?.string { return special }
        if a.first?.object != nil {
            return a.compactMap { $0["alignment"]?.array.map { alignmentCodes($0) } }.joined(separator: " or ")
        }
        return (m["alignmentPrefix"]?.string ?? "") + alignmentCodes(a)
    }

    private static func alignmentCodes(_ a: [JSON]) -> String {
        let codes = a.compactMap(\.string)
        let set = Set(codes)
        if set == ["L", "NX", "C", "G", "NY", "E"] || set == ["A"] { return "any alignment" }
        if set == ["L", "NX", "C", "NY", "E"] { return "any non-good alignment" }
        if set == ["L", "NX", "C", "G", "NY"] { return "any non-evil alignment" }
        if set == ["NX", "C", "G", "NY", "E"] { return "any non-lawful alignment" }
        if set == ["L", "NX", "G", "NY", "E"] { return "any non-chaotic alignment" }
        if set == ["N"] { return "neutral" }
        if codes.count == 4 && set == ["L", "NX", "C", "E"] { return "any evil alignment" }
        if codes.count == 4 && set == ["L", "NX", "C", "G"] { return "any good alignment" }
        if set == ["C", "G", "NY", "E"] { return "any chaotic alignment" }
        if set == ["L", "G", "NY", "E"] { return "any lawful alignment" }
        return codes.map { alignments[$0] ?? $0 }.joined(separator: " ")
    }

    static func ac(_ m: JSON) -> String {
        (m["ac"]?.array ?? []).map { a in
            if let n = a.int { return String(n) }
            if let special = a["special"]?.string { return special }
            var s = a["ac"]?.text ?? ""
            if let from = a["from"]?.array { s += " (\(from.compactMap(\.string).joined(separator: ", ")))" }
            if let c = a["condition"]?.string { s += " \(c)" }
            return s
        }.joined(separator: ", ")
    }

    static func hp(_ m: JSON) -> String {
        guard let hp = m["hp"] else { return "" }
        if let s = hp["special"]?.string { return s }
        let avg = hp["average"]?.text ?? ""
        return hp["formula"]?.string.map { "\(avg) ({@dice \($0)})" } ?? avg
    }

    static func speed(_ m: JSON) -> String {
        guard let sp = m["speed"]?.object else { return "" }
        let order = ["walk", "burrow", "climb", "fly", "swim"]
        var parts: [String] = []
        for k in order {
            guard let v = sp[k] else { continue }
            let amount = v.int.map { "\($0) ft." } ?? v["number"]?.int.map { "\($0) ft." } ?? ""
            var s = (k == "walk" ? "" : "\(k.capitalized) ") + amount
            if let c = v["condition"]?.string { s += " \(c)" }
            if k == "fly" && sp["canHover"]?.bool == true { s += " (hover)" }
            if !amount.isEmpty || v.bool == true { parts.append(s) }
        }
        if let alt = sp["alternate"]?.object {
            for (k, list) in alt { for v in list.array ?? [] {
                if let n = v["number"]?.int { parts.append("\(k.capitalized) \(n) ft. \(v["condition"]?.string ?? "")") }
            } }
        }
        if let choose = sp["choose"], let from = choose["from"]?.array, let amt = choose["amount"]?.int {
            parts.append("\(from.compactMap(\.string).joined(separator: " or ")) \(amt) ft.")
        }
        return parts.joined(separator: ", ")
    }

    static func bonuses(_ obj: JSON?, keyMap: [String: String]? = nil) -> String? {
        guard let o = obj?.object, !o.isEmpty else { return nil }
        let ordered = o.keys.sorted { (abilities.firstIndex(of: $0) ?? 99, $0) < (abilities.firstIndex(of: $1) ?? 99, $1) }
        return ordered.compactMap { k in
            guard let v = o[k]?.string else { return nil }
            let label = keyMap?[k] ?? k.split(separator: " ").map { $0.capitalized }.joined(separator: " ")
            return "\(label) \(v)"
        }.joined(separator: ", ")
    }

    /// resist / immune / vulnerable / conditionImmune lists, which nest with notes.
    static func damageList(_ j: JSON?, key: String) -> String? {
        guard let arr = j?.array, !arr.isEmpty else { return nil }
        func render(_ arr: [JSON]) -> String {
            var simple: [String] = [], complex: [String] = []
            for x in arr {
                if let s = x.string { simple.append(s.capitalized) }
                else if let sp = x["special"]?.string { complex.append(sp) }
                else if let inner = x[key]?.array {
                    let txt = [x["preNote"]?.string, render(inner), x["note"]?.string].compactMap { $0 }.joined(separator: " ")
                    complex.append(txt)
                }
            }
            return ([simple.joined(separator: ", ")].filter { !$0.isEmpty } + complex).joined(separator: "; ")
        }
        return render(arr)
    }

    static func senses(_ m: JSON) -> String {
        var parts = (m["senses"]?.array ?? []).compactMap(\.string)
        if let p = m["passive"] { parts.append("Passive Perception \(p.text)") }
        return parts.joined(separator: ", ")
    }

    static func cr(_ m: JSON) -> String? {
        guard let cr = m["cr"], let s = crString(cr) else { return nil }
        let pb = proficiencyBonus(cr: cr)
        var xpText = (cr["xp"]?.int ?? xp[s]).map { "XP \($0.formatted())" } ?? ""
        if let lair = cr["xpLair"]?.int ?? cr["lair"]?.string.flatMap({ xp[$0] }) { xpText += ", or \(lair.formatted()) in lair" }
        return "\(s) (\(xpText); PB +\(pb))"
    }

    static func initiative(_ m: JSON) -> String? {
        let dexMod = mod(m["dex"]?.int ?? 10)
        guard let ini = m["initiative"] else { return nil }
        if let n = ini.int { return "\(signed(n)) (\(10 + n))" }
        let prof = ini["proficiency"]?.int ?? 0
        let total = dexMod + prof * proficiencyBonus(cr: m["cr"])
        return "\(signed(total)) (\(10 + total))"
    }

    /// Converts a `spellcasting` block into an entries-style object the generic renderer can show.
    static func spellcastingEntry(_ sc: JSON) -> JSON {
        var lines: [JSON] = sc["headerEntries"]?.array ?? []
        var items: [JSON] = []
        func item(_ label: String, _ spells: [JSON]) {
            let text = spells.compactMap(\.string).joined(separator: ", ")
            items.append(.object(["type": .string("itemSpell"), "name": .string(label), "entry": .string(text)]))
        }
        if let atWill = sc["will"]?.array { item("At will:", atWill) }
        for (period, label) in [("daily", "day"), ("rest", "rest"), ("weekly", "week"), ("monthly", "month"), ("yearly", "year")] {
            guard let o = sc[period]?.object else { continue }
            for k in o.keys.sorted(by: >) {
                let n = k.replacingOccurrences(of: "e", with: "")
                item("\(n)/\(label)\(k.hasSuffix("e") ? " each" : ""):", o[k]?.array ?? [])
            }
        }
        if let spells = sc["spells"]?.object {
            for k in spells.keys.sorted(by: { (Int($0) ?? 0) < (Int($1) ?? 0) }) {
                let lvl = spells[k]!
                let label: String
                if k == "0" { label = "Cantrips (at will):" }
                else if let slots = lvl["slots"]?.int {
                    label = "\(Spell.levelName(Int(k) ?? 0)) level (\(slots) slot\(slots == 1 ? "" : "s")):"
                } else if let lower = lvl["lower"]?.int {
                    label = "\(Spell.levelName(lower))–\(Spell.levelName(Int(k) ?? 0)) level:"
                } else { label = "\(Spell.levelName(Int(k) ?? 0)) level:" }
                item(label, lvl["spells"]?.array ?? [])
            }
        }
        if !items.isEmpty { lines.append(.object(["type": .string("list"), "style": .string("list-hang-notitle"), "items": .array(items)])) }
        lines += sc["footerEntries"]?.array ?? []
        return .object(["name": sc["name"] ?? .string("Spellcasting"), "entries": .array(lines)])
    }
}

struct Monster: Identifiable, Hashable {
    let raw: JSON
    let name: String
    let source: String
    let crValue: Double
    let crText: String
    let typeText: String
    var id: String { "\(name)|\(source)".lowercased() }

    init?(_ j: JSON) {
        guard let n = j["name"]?.string, let s = j["source"]?.string else { return nil }
        raw = j; name = n; source = s
        crValue = MonsterFormat.crValue(j["cr"])
        crText = MonsterFormat.crString(j["cr"]) ?? "—"
        let t = j["type"]?.string ?? j["type"]?["type"]?.string ?? "other"
        typeText = t
    }

    var subtitle: String {
        [MonsterFormat.size(raw), MonsterFormat.type(raw)].filter { !$0.isEmpty }.joined(separator: " ").capitalizedFirst
            + (MonsterFormat.alignment(raw).isEmpty ? "" : ", \(MonsterFormat.alignment(raw))")
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

@MainActor
final class MonsterStore: ObservableObject {
    @Published private(set) var monsters: [Monster] = []
    @Published private(set) var legendaryGroups: [String: JSON] = [:]
    private var loaded = false

    private var fluffBySource: [String: [String: JSON]] = [:]

    func reset() { monsters = []; legendaryGroups = [:]; fluffBySource = [:]; loaded = false }

    /// Lore text and artwork for a creature, from bestiary/fluff-bestiary-<source>.json (loaded per source on demand).
    func fluff(for m: Monster) async -> JSON? {
        let key = "\(m.name)|\(m.source)".lowercased()
        let src = m.source
        if let cached = fluffBySource[src] { return cached[key] }
        let table = await Task.detached(priority: .utility) { () -> [String: JSON] in
            let index = (try? DataStore.load("bestiary/fluff-index.json"))?.object ?? [:]
            let file = index[src]?.string ?? index.first { $0.key.lowercased() == src.lowercased() }?.value.string
            guard let file else { return [:] }
            return EntityStore.fluffIndex(file: "bestiary/" + file, key: "monsterFluff")
        }.value
        fluffBySource[src] = table
        return table[key]
    }

    func load() async {
        guard !loaded else { return }
        loaded = true
        let (list, groups) = await Task.detached(priority: .userInitiated) { () -> ([Monster], [String: JSON]) in
            let index = (try? DataStore.load("bestiary/index.json"))?.object ?? [:]
            var raw: [JSON] = []
            for (_, file) in index {
                guard let f = file.string, let json = try? DataStore.load("bestiary/\(f)") else { continue }
                raw += json["monster"]?.array ?? []
            }
            let resolved = CopyResolver.resolveAll(raw)
            var groups: [String: JSON] = [:]
            let lg = (try? DataStore.load("bestiary/legendarygroups.json"))?["legendaryGroup"]?.array ?? []
            for g in CopyResolver.resolveAll(lg) { if let k = CopyResolver.key(g) { groups[k] = g } }
            let monsters = resolved.compactMap(Monster.init).sorted { ($0.name, $0.source) < ($1.name, $1.source) }
            return (monsters, groups)
        }.value
        monsters = list
        legendaryGroups = groups
    }

    func find(name: String, source: String?) -> Monster? {
        let n = name.lowercased()
        let matches = monsters.filter { $0.name.lowercased() == n }
        if let source, !source.isEmpty, let m = matches.first(where: { $0.source.lowercased() == source.lowercased() }) { return m }
        return matches.first { $0.source == "XMM" } ?? matches.first { $0.source == "MM" } ?? matches.first
    }
}
