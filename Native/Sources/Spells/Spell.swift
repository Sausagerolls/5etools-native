import Foundation

struct Spell: Identifiable, Hashable {
    let raw: JSON
    let name: String
    let source: String
    let level: Int
    let schoolCode: String
    let classes: [String]

    var id: String { "\(name)|\(source)".lowercased() }

    init?(_ j: JSON, classIndex: JSON?) {
        guard let name = j["name"]?.string, let source = j["source"]?.string else { return nil }
        raw = j
        self.name = name
        self.source = source
        level = j["level"]?.int ?? 0
        schoolCode = j["school"]?.string ?? ""
        let cls = classIndex?[source]?[name]?["class"]?.array ?? []
        var seen = Set<String>()
        classes = cls.compactMap { $0["name"]?.string }.filter { seen.insert($0).inserted }.sorted()
    }

    static let schools = ["A": "Abjuration", "C": "Conjuration", "D": "Divination", "E": "Enchantment",
                          "V": "Evocation", "I": "Illusion", "N": "Necromancy", "T": "Transmutation",
                          "P": "Psionic"]
    var school: String { Self.schools[schoolCode] ?? schoolCode }

    var isRitual: Bool { raw["meta"]?["ritual"]?.bool == true }
    var isConcentration: Bool { (raw["duration"]?.array ?? []).contains { $0["concentration"]?.bool == true } }

    var levelText: String { Self.levelName(level) }
    static func levelName(_ l: Int) -> String {
        switch l {
        case 0: return "Cantrip"
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "\(l)th"
        }
    }

    var subtitle: String {
        let base = level == 0 ? "\(school) Cantrip" : "Level \(level) \(school)"
        return isRitual ? "\(base) (Ritual)" : base
    }

    var castingTime: String {
        (raw["time"]?.array ?? []).map { t in
            let n = t["number"]?.int ?? 1
            let unit = t["unit"]?.string ?? ""
            let label: String = switch unit {
            case "action": n == 1 ? "Action" : "\(n) Actions"
            case "bonus": "Bonus Action"
            case "reaction": "Reaction"
            default: "\(n) \(unit)\(n == 1 ? "" : "s")"
            }
            if let cond = t["condition"]?.string { return "\(label), \(cond)" }
            return label
        }.joined(separator: " or ") + (isRitual ? " or Ritual" : "")
    }

    var range: String {
        guard let r = raw["range"] else { return "" }
        let type = r["type"]?.string ?? ""
        let dist = r["distance"]
        let dType = dist?["type"]?.string ?? ""
        let amount = dist?["amount"]?.int
        switch type {
        case "special": return "Special"
        case "point":
            switch dType {
            case "self": return "Self"
            case "touch": return "Touch"
            case "sight": return "Sight"
            case "unlimited": return "Unlimited"
            default: return amount.map { "\($0) \(Self.unit(dType, $0))" } ?? dType.capitalized
            }
        default:
            // radius, cone, line, cube, sphere, emanation, hemisphere...
            let size = amount.map { "\($0)-\(Self.unit(dType, 1).lowercased())" } ?? ""
            return "Self (\(size) \(type))"
        }
    }

    private static func unit(_ t: String, _ n: Int) -> String {
        switch t {
        case "feet": return n == 1 ? "foot" : "feet"
        case "miles": return n == 1 ? "mile" : "miles"
        default: return t
        }
    }

    var components: String {
        guard let c = raw["components"] else { return "" }
        var parts: [String] = []
        if c["v"]?.bool == true { parts.append("V") }
        if c["s"]?.bool == true { parts.append("S") }
        if let m = c["m"] {
            let text = m.string ?? m["text"]?.string
            parts.append(text.map { "M (\($0))" } ?? "M")
        }
        if c["r"]?.bool == true { parts.append("R") }
        return parts.joined(separator: ", ")
    }

    var duration: String {
        (raw["duration"]?.array ?? []).map { d in
            switch d["type"]?.string {
            case "instant": return "Instantaneous"
            case "permanent":
                let ends = (d["ends"]?.array ?? []).compactMap(\.string)
                return ends.isEmpty ? "Permanent" : "Until " + ends.map { $0 == "dispel" ? "dispelled" : $0 == "trigger" ? "triggered" : $0 }.joined(separator: " or ")
            case "special": return "Special"
            case "timed":
                let a = d["duration"]?["amount"]?.int ?? 1
                let u = d["duration"]?["type"]?.string ?? ""
                let t = "\(a) \(u)\(a == 1 ? "" : "s")"
                return d["concentration"]?.bool == true ? "Concentration, up to \(t)" : t
            default: return ""
            }
        }.joined(separator: " or ")
    }
}

@MainActor
final class SpellStore: ObservableObject {
    @Published private(set) var spells: [Spell] = []
    @Published private(set) var error: String?
    private var loaded = false

    func reset() { spells = []; error = nil; loaded = false }

    func load() async {
        guard !loaded else { return }
        loaded = true
        do {
            let result = try await Task.detached(priority: .userInitiated) { () -> [Spell] in
                let index = try DataStore.load("spells/index.json")
                let classes = try? DataStore.load("spells/sources.json")
                var all: [Spell] = []
                for (_, file) in index.object ?? [:] {
                    guard let f = file.string else { continue }
                    let json = try DataStore.load("spells/\(f)")
                    all += (json["spell"]?.array ?? []).compactMap { Spell($0, classIndex: classes) }
                }
                return all.sorted { ($0.name, $0.source) < ($1.name, $1.source) }
            }.value
            spells = result
        } catch {
            self.error = error.localizedDescription
        }
    }

    func find(name: String, source: String?) -> Spell? {
        let n = name.lowercased()
        let matches = spells.filter { $0.name.lowercased() == n }
        if let source, !source.isEmpty, let m = matches.first(where: { $0.source.lowercased() == source.lowercased() }) { return m }
        // 5etools defaults untagged spell references to the 2014 PHB; prefer the 2024 book where present.
        return matches.first { $0.source == "XPHB" } ?? matches.first { $0.source == "PHB" } ?? matches.first
    }
}
