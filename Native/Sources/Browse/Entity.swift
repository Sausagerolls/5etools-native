import Foundation

/// A simple 5etools record (feat, background, item, condition...) shown as a name plus entries.
struct Entity: Identifiable, Hashable {
    let raw: JSON
    let name: String
    let source: String
    let kind: String
    /// Descriptive text and pictures from the matching fluff-*.json file.
    var fluff: JSON? = nil
    var id: String { "\(kind)|\(name)|\(source)".lowercased() }

    var subtitle: String {
        switch kind {
        case "item":
            let rarity = raw["rarity"]?.string.flatMap { $0 == "none" ? nil : $0.capitalized }
            let attune = raw["reqAttune"].map { $0.bool == true ? "requires attunement" : "requires attunement \($0.text)" }
            return [rarity, attune].compactMap { $0 }.joined(separator: ", ")
        case "feat":
            return raw["category"]?.string.map { Entity.featCategories[$0] ?? $0 } ?? ""
        case "race":
            let size = (raw["size"]?.array ?? []).compactMap { $0.string.flatMap { Entity.sizes[$0] } }.joined(separator: " or ")
            return size
        default:
            return ""
        }
    }

    static let featCategories = ["O": "Origin Feat", "G": "General Feat", "FS": "Fighting Style Feat",
                                 "EB": "Epic Boon Feat", "D": "Dragonmark Feat"]
    static let sizes = ["T": "Tiny", "S": "Small", "M": "Medium", "L": "Large", "H": "Huge", "G": "Gargantuan"]
}

/// A browsable category backed by one or more data files.
struct Category: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    /// (file under data/, top-level key)
    let sources: [(String, String)]

    static func == (a: Category, b: Category) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static let all: [Category] = [
        Category(id: "search", title: "Search", symbol: "magnifyingglass", sources: []),
        Category(id: "favorites", title: "Favourites", symbol: "star", sources: []),
        Category(id: "books", title: "Books", symbol: "books.vertical", sources: []),
        Category(id: "adventures", title: "Adventures", symbol: "map", sources: []),
        Category(id: "spells", title: "Spells", symbol: "sparkles", sources: []),
        Category(id: "classes", title: "Classes", symbol: "person.crop.square", sources: []),
        Category(id: "bestiary", title: "Bestiary", symbol: "pawprint", sources: []),
        Category(id: "items", title: "Items", symbol: "shield.lefthalf.filled", sources: [("items.json", "item"), ("items-base.json", "baseitem"), ("magicvariants.json", "magicvariant")]),
        Category(id: "races", title: "Species", symbol: "person.2", sources: [("races.json", "race")]),
        Category(id: "feats", title: "Feats", symbol: "rosette", sources: [("feats.json", "feat")]),
        Category(id: "backgrounds", title: "Backgrounds", symbol: "person.text.rectangle", sources: [("backgrounds.json", "background")]),
        Category(id: "optionalfeatures", title: "Options & Features", symbol: "slider.horizontal.3", sources: [("optionalfeatures.json", "optionalfeature")]),
        Category(id: "conditions", title: "Conditions & Diseases", symbol: "cross.case", sources: [("conditionsdiseases.json", "condition"), ("conditionsdiseases.json", "disease"), ("conditionsdiseases.json", "status")]),
        Category(id: "actions", title: "Actions", symbol: "figure.run", sources: [("actions.json", "action")]),
        Category(id: "variantrules", title: "Rules Glossary", symbol: "book.closed", sources: [("variantrules.json", "variantrule")]),
        Category(id: "languages", title: "Languages", symbol: "character.bubble", sources: [("languages.json", "language")]),
        Category(id: "deities", title: "Deities", symbol: "sun.max", sources: [("deities.json", "deity")]),
        Category(id: "objects", title: "Objects", symbol: "cube", sources: [("objects.json", "object")]),
        Category(id: "vehicles", title: "Vehicles", symbol: "sailboat", sources: [("vehicles.json", "vehicle"), ("vehicles.json", "vehicleUpgrade")]),
        Category(id: "traps", title: "Traps & Hazards", symbol: "exclamationmark.triangle", sources: [("trapshazards.json", "trap"), ("trapshazards.json", "hazard")]),
        Category(id: "rewards", title: "Supernatural Gifts", symbol: "gift", sources: [("rewards.json", "reward")]),
        Category(id: "skills", title: "Skills & Senses", symbol: "eye", sources: [("skills.json", "skill"), ("senses.json", "sense")]),
        Category(id: "itemprops", title: "Weapon Properties & Masteries", symbol: "hammer", sources: [("items-base.json", "itemProperty"), ("items-base.json", "itemMastery")]),
        Category(id: "bastions", title: "Bastions", symbol: "building.columns", sources: [("bastions.json", "facility")]),
        Category(id: "charoptions", title: "Character Options", symbol: "person.badge.plus", sources: [("charcreationoptions.json", "charoption")]),
        Category(id: "cultsboons", title: "Cults & Boons", symbol: "flame", sources: [("cultsboons.json", "cult"), ("cultsboons.json", "boon")]),
        Category(id: "psionics", title: "Psionics", symbol: "brain.head.profile", sources: [("psionics.json", "psionic")]),
        Category(id: "decks", title: "Decks & Cards", symbol: "rectangle.stack", sources: [("decks.json", "deck"), ("decks.json", "card")]),
        Category(id: "tables", title: "Tables", symbol: "tablecells", sources: [("tables.json", "table"), ("generated/gendata-tables.json", "table"), ("generated/gendata-tables.json", "tableGroup")]),
        Category(id: "recipes", title: "Recipes", symbol: "fork.knife", sources: [("recipes.json", "recipe")]),
    ]

    static func forKind(_ kind: String) -> Category? {
        all.first { c in c.sources.contains { $0.1 == kind } } ?? (kind == "subrace" ? all.first { $0.id == "races" } : nil)
    }
}

@MainActor
final class EntityStore: ObservableObject {
    @Published private(set) var byCategory: [String: [Entity]] = [:]

    func reset() { byCategory = [:] }

    func load(_ c: Category) async {
        guard byCategory[c.id] == nil, !c.sources.isEmpty else { return }
        let list = await Task.detached(priority: .userInitiated) { () -> [Entity] in
            var out: [Entity] = []
            var cache: [String: JSON] = [:]
            func file(_ f: String) -> JSON {
                if let j = cache[f] { return j }
                let j = (try? DataStore.load(f)) ?? .null
                cache[f] = j
                return j
            }
            for (f, key) in c.sources {
                let json = file(f)
                var records = CopyResolver.resolveAll(json[key]?.array ?? [])
                if key == "magicvariant" {
                    // Generic variants ("+1 Weapon") and the specific items made from them ("+1 Longsword").
                    let bases = CopyResolver.resolveAll(file("items-base.json")["baseitem"]?.array ?? [])
                    records = MagicVariants.build(variants: records, baseItems: bases)
                    let itemFluff = EntityStore.fluffIndex(file: "fluff-items.json", key: "itemFluff")
                    var seen = Set(out.map { "\($0.name)|\($0.source)".lowercased() })
                    out += records.compactMap { j in
                        guard let n = j["name"]?.string, let s = j["source"]?.string,
                              seen.insert("\(n)|\(s)".lowercased()).inserted else { return nil }
                        var e = Entity(raw: j, name: n, source: s, kind: "item")
                        let gv = j["genericVariant"]
                        e.fluff = itemFluff["\(n)|\(s)".lowercased()]
                            ?? gv.flatMap { g in itemFluff["\(g["name"]?.string ?? "")|\(g["source"]?.string ?? "")".lowercased()] }
                        return e
                    }
                    continue
                }
                if key == "race" {
                    // An unnamed subrace (e.g. the base Half-Elf traits) has the species' own name and replaces it.
                    let subs = EntityStore.subraces(races: records, subraces: json["subrace"]?.array ?? [])
                    var seen = Set<String>()
                    records = (subs.reversed() + records.reversed()).filter { seen.insert(CopyResolver.key($0) ?? "").inserted }.reversed()
                }
                let fluff = EntityStore.fluffIndex(file: "fluff-" + f, key: key + "Fluff")
                out += records.compactMap { j in
                    // Weapon properties keep their name inside their first entry.
                    guard let n = j["name"]?.string ?? j["entries"]?.array?.first?["name"]?.string,
                          let s = j["source"]?.string else { return nil }
                    var e = Entity(raw: j, name: n, source: s, kind: key)
                    e.fluff = fluff["\(n)|\(s)".lowercased()]
                    return e
                }
            }
            var ids = Set<String>()
            return out.filter { ids.insert($0.id).inserted }.sorted { ($0.name, $0.source) < ($1.name, $1.source) }
        }.value
        byCategory[c.id] = list
    }

    /// fluff-<file>.json records keyed by "name|source", with `_copy` resolved. Empty if the file does not exist.
    nonisolated static func fluffIndex(file: String, key: String) -> [String: JSON] {
        guard let j = try? DataStore.load(file), let list = j[key]?.array else { return [:] }
        var out: [String: JSON] = [:]
        for f in CopyResolver.resolveAll(list) { if let k = CopyResolver.key(f) { out[k] = f } }
        return out
    }

    /// Builds "Species (Subrace)" records the way the site does: the base species with the subrace's
    /// traits added, or replacing the trait named in `data.overwrite`.
    nonisolated static func subraces(races: [JSON], subraces: [JSON]) -> [JSON] {
        var byKey: [String: JSON] = [:]
        for r in races { if let k = CopyResolver.key(r) { byKey[k] = r } }
        return subraces.compactMap { sub -> JSON? in
            guard let sub = sub.object, let rn = sub["raceName"]?.string, let rs = sub["raceSource"]?.string,
                  var obj = byKey["\(rn)|\(rs)".lowercased()]?.object else { return nil }
            let subName = sub["name"]?.string
            var entries = obj["entries"]?.array ?? []
            for e in sub["entries"]?.array ?? [] {
                if let target = e["data"]?["overwrite"]?.string,
                   let i = entries.firstIndex(where: { $0["name"]?.string == target }) {
                    entries[i] = e
                } else {
                    entries.append(e)
                }
            }
            for (k, v) in sub where !["name", "source", "page", "entries", "raceName", "raceSource", "overwrite", "_copy"].contains(k) {
                obj[k] = v
            }
            obj["entries"] = .array(entries)
            obj["name"] = .string(subName.map { "\(rn) (\($0))" } ?? rn)
            obj["source"] = sub["source"] ?? obj["source"]
            obj["page"] = sub["page"] ?? obj["page"]
            obj["_baseName"] = .string(rn)
            return .object(obj)
        }
    }

    func find(kind: String, name: String, source: String?) -> Entity? {
        let n = name.lowercased()
        let all = byCategory.values.joined().filter { $0.kind == kind && $0.name.lowercased() == n }
        if let source, !source.isEmpty, let m = all.first(where: { $0.source.lowercased() == source.lowercased() }) { return m }
        return all.first { $0.source == "XPHB" } ?? all.first
    }
}

extension Category {
    /// Filters offered for this category's list. Source comes first everywhere.
    var facets: [Facet<Entity>] {
        var out: [Facet<Entity>] = [.source(\.source)]
        func field(_ id: String, _ title: String, _ key: String, labels: [String: String] = [:]) -> Facet<Entity> {
            Facet(id: id, title: title, values: { e in
                let v = e.raw[key]
                return v?.array?.compactMap(\.string) ?? v?.string.map { [$0] } ?? []
            }, label: { labels[$0] ?? $0.capitalizedFirst })
        }
        switch id {
        case "items":
            out.append(Facet(id: "rarity", title: "Rarity", values: { e in
                [e.raw["rarity"]?.string.map { $0 == "none" ? "mundane" : $0 } ?? "mundane"]
            }, label: \.capitalizedFirst, order: ["mundane", "common", "uncommon", "rare", "very rare", "legendary", "artifact", "varies", "unknown", "unknown (magic)"]))
            out.append(Facet(id: "type", title: "Type", values: { e in
                var t = e.raw["type"]?.string.flatMap(ItemMeta.lookupType).map { [$0] } ?? []
                if e.raw["wondrous"]?.bool == true { t.append("Wondrous Item") }
                if e.raw["poison"]?.bool == true { t.append("Poison") }
                return t.isEmpty ? ["Other"] : t
            }))
            out.append(Facet(id: "category", title: "Category", values: { e in
                [e.raw["_category"]?.string ?? (e.kind == "baseitem" ? "Basic" : "Other")]
            }, order: ["Basic", "Generic Variant", "Specific Variant", "Other"]))
            out.append(Facet(id: "attune", title: "Attunement", values: { e in
                [e.raw["reqAttune"] == nil ? "No attunement" : "Requires attunement"]
            }))
            out.append(Facet(id: "property", title: "Property", values: { e in
                (e.raw["property"]?.array ?? []).compactMap { ItemMeta.lookupProperty($0.string ?? $0["uid"]?.string ?? "")?.name }
            }))
        case "races":
            out.append(field("size", "Size", "size", labels: Entity.sizes))
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.raw["_baseName"] == nil ? "Species" : "Subspecies"] }))
        case "feats":
            out.append(field("category", "Category", "category", labels: Entity.featCategories))
        case "optionalfeatures":
            out.append(field("type", "Feature Type", "featureType", labels: Entity.optionalFeatureTypes))
        case "conditions":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind.capitalized] }))
        case "variantrules":
            out.append(field("type", "Rule Type", "ruleType", labels: ["C": "Core", "O": "Optional", "V": "Variant", "VO": "Variant Optional"]))
        case "languages":
            out.append(Facet(id: "type", title: "Type", values: { [$0.raw["type"]?.string ?? "other"] }, label: \.capitalizedFirst))
            out.append(field("script", "Script", "script"))
        case "deities":
            out.append(field("pantheon", "Pantheon", "pantheon"))
            out.append(field("domain", "Domain", "domains"))
            out.append(Facet(id: "alignment", title: "Alignment", values: { e in
                let a = MonsterFormat.alignment(e.raw)
                return a.isEmpty ? [] : [a.capitalizedFirst]
            }))
        case "objects":
            out.append(field("size", "Size", "size", labels: Entity.sizes))
        case "traps":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind.capitalized] }))
            out.append(field("type", "Type", "trapHazType", labels: Entity.trapTypes))
        case "rewards":
            out.append(field("type", "Type", "type"))
        case "skills":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind.capitalized] }))
            out.append(field("ability", "Ability", "ability", labels: MonsterFormat.abilityNames))
        case "itemprops":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind == "itemMastery" ? "Mastery" : "Property"] }))
        case "bastions":
            out.append(field("type", "Facility Type", "facilityType"))
            out.append(Facet(id: "level", title: "Level", values: { e in e.raw["level"]?.int.map { ["\($0)"] } ?? ["—"] },
                             label: { $0 == "—" ? "Basic" : "Level \($0)" }, order: ["—", "5", "9", "13", "17"]))
        case "charoptions":
            out.append(field("type", "Option Type", "optionType", labels: ["CS": "Character Secret", "RF:B": "Rune Knight", "SG": "Supernatural Gift", "DG": "Dark Gift", "HB": "Heroic Background"]))
        case "cultsboons":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind.capitalized] }))
            out.append(field("type", "Type", "type"))
        case "psionics":
            out.append(field("type", "Type", "type", labels: ["D": "Discipline", "T": "Talent"]))
            out.append(field("order", "Order", "order"))
        case "decks":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind.capitalized] }))
            out.append(field("set", "Deck", "set"))
        case "recipes":
            out.append(field("type", "Type", "type"))
            out.append(field("dish", "Dish Type", "dishTypes"))
            out.append(field("diet", "Diet", "diet", labels: ["V": "Vegetarian", "C": "Omnivore", "X": "Vegan", "P": "Pescatarian"]))
        case "vehicles":
            out.append(Facet(id: "kind", title: "Kind", values: { [$0.kind == "vehicleUpgrade" ? "Upgrade" : "Vehicle"] }))
            out.append(field("type", "Type", "vehicleType", labels: VehicleFormat.types))
            out.append(field("terrain", "Terrain", "terrain"))
        default: break
        }
        return out
    }
}

extension Entity {
    static let optionalFeatureTypes = [
        "EI": "Eldritch Invocation", "MV:B": "Maneuver, Battle Master", "MM": "Metamagic", "ED": "Elemental Discipline",
        "AI": "Artificer Infusion", "AS": "Arcane Shot", "FS:F": "Fighting Style, Fighter", "FS:R": "Fighting Style, Ranger",
        "FS:P": "Fighting Style, Paladin", "FS:B": "Fighting Style, Bard", "RN": "Rune Knight Rune", "RP": "Rune",
        "PB": "Pact Boon", "AF": "Alchemical Formula", "OTH": "Other", "TT": "Traveler's Trick", "OR": "Onomancy Resonant",
        "MV": "Maneuver", "MV:C2-UA": "Maneuver, Cavalier V2 (UA)", "AS:V1-UA": "Arcane Shot, V1 (UA)",
        "AS:V2-UA": "Arcane Shot, V2 (UA)", "ED:UA": "Elemental Discipline (UA)",
    ]
    static let trapTypes = [
        "MECH": "Mechanical Trap", "MAG": "Magical Trap", "SMPL": "Simple Trap", "CMPX": "Complex Trap",
        "HAZ": "Hazard", "WTH": "Weather", "ENV": "Environmental Hazard", "WLD": "Wilderness Hazard",
        "GEN": "Generic", "EST": "Eldritch Storm", "HAUNT": "Haunted Trap", "TRP": "Trap",
    ]
}
