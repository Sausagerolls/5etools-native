import Foundation

/// Port of the site's magic item variant expansion (render.js, `Renderer.item._createSpecificVariants`).
/// magicvariants.json holds generic variants such as "+1 Weapon"; each is combined with every base item
/// that meets its `requires` and not its `excludes`, giving specific items such as "+1 Longsword".
enum MagicVariants {
    /// Generic variants (with their `inherits` applied to themselves) plus every specific variant.
    static func build(variants: [JSON], baseItems: [JSON]) -> [JSON] {
        var out: [JSON] = []
        for gv in variants {
            guard var generic = gv.object, let inherits = generic["inherits"]?.object else { continue }
            var specifics: [JSON] = []
            for base in baseItems {
                guard let b = base.object, b["packContents"] == nil,
                      editionMatch(base: b["edition"]?.string, variant: generic["edition"]?.string),
                      (generic["requires"]?.array ?? []).contains(where: { matches(b, $0.object ?? [:], every: true) }),
                      !matches(b, generic["excludes"]?.object ?? [:], every: false)
                else { continue }
                specifics.append(.object(specific(base: b, generic: generic, inherits: inherits)))
            }
            selfInherit(&generic, inherits)
            generic["_category"] = .string("Generic Variant")
            generic["_variants"] = .array(specifics.compactMap { s in
                guard let n = s["name"]?.string, let src = s["source"]?.string else { return nil }
                return .string("{@item \(n)|\(src)}")
            })
            out.append(.object(generic))
            out += specifics
        }
        return out
    }

    /// Which base items a variant applies to, by edition (see the table in render.js).
    static func editionMatch(base: String?, variant: String?) -> Bool {
        if base == variant { return true }
        switch base {
        case nil: return true
        case "classic": return false
        case "one": return variant != "classic"
        default: return false
        }
    }

    /// `requires` entries must match on every key; `excludes` matches on any key.
    static func matches(_ candidate: [String: JSON], _ requirements: [String: JSON], every: Bool) -> Bool {
        guard !requirements.isEmpty else { return false }
        for (key, req) in requirements {
            let val = candidate[key]
            let ok: Bool
            if let arr = req.array {
                if let vals = val?.array { ok = vals.contains(where: arr.contains) } else { ok = val.map(arr.contains) ?? false }
            } else if let obj = req.object {
                ok = val?.object.map { matches($0, obj, every: every) } ?? false
            } else if let vals = val?.array {
                ok = vals.contains(req)
            } else {
                ok = val == req
            }
            if every && !ok { return false }
            if !every && ok { return true }
        }
        return every
    }

    private static let blocklist: Set<String> = ["entries", "propertyAdd", "namePrefix", "nameSuffix", "propertyRemove"]

    /// A generic variant shows the variant's own rarity, source, text and so on.
    private static func selfInherit(_ g: inout [String: JSON], _ inherits: [String: JSON]) {
        for (k, v) in inherits where !blocklist.contains(k) {
            if case .null = v { g[k] = nil; continue }
            if let a = g[k]?.array, let b = v.array { g[k] = .array(a + b) } else { g[k] = v }
        }
        if g["entries"] == nil, let e = inherits["entries"] {
            var props = inherits.compactMapValues { $0.string ?? $0.number.map { String($0) } }
            props["baseName"] = props["baseName"] ?? "item"
            g["entries"] = apply(e, props)
        }
        if let add = inherits["propertyAdd"]?.array { g["property"] = .array((g["property"]?.array ?? []) + add) }
    }

    private static func specific(base: [String: JSON], generic: [String: JSON], inherits: [String: JSON]) -> [String: JSON] {
        var s = base
        let baseName = base["name"]?.string ?? ""
        let baseSource = base["source"]?.string ?? ""
        for k in ["value", "srd", "srd52", "basicRules", "basicRules2024", "page", "reprintedAs", "referenceSources",
                  "hasFluff", "hasFluffImages"] { s[k] = nil }
        s["_category"] = .string("Specific Variant")
        s["_baseName"] = .string(baseName)
        s["baseItem"] = .string("\(baseName)|\(baseSource)")
        s["genericVariant"] = .object(["name": generic["name"] ?? .null, "source": inherits["source"] ?? .null])

        var props: [String: String] = ["baseName": baseName]
        if let d = base["dmgType"]?.string { props["dmgType"] = ItemMeta.damageTypes[d] ?? d }
        for k in ["bonusAc", "bonusWeapon", "bonusWeaponAttack", "bonusWeaponDamage", "bonusWeaponCritDamage",
                  "bonusSpellAttack", "bonusSpellSaveDc", "bonusSavingThrow"] {
            if let v = inherits[k]?.string { props[k] = v }
        }

        var name = baseName
        // Removals first, as the site does ("Very Rare Reagent" -> "Very Rare Poisonous Reagent").
        if let r = inherits["nameRemove"]?.string { name = name.replacingOccurrences(of: r, with: "") }
        for (k, v) in inherits.sorted(by: { $0.key < $1.key }) {
            switch k {
            case "nameRemove", "vulnerable", "resist", "immune", "weightExpression", "valueExpression": break
            case "namePrefix": name = (v.string ?? "") + name
            case "nameSuffix": name += v.string ?? ""
            case "entries":
                let applied = apply(v, props).array ?? []
                s["entries"] = .array(applied + (base["entries"]?.array ?? []))
            case "conditionImmune":
                var seen = Set<JSON>()
                s[k] = .array(((s[k]?.array ?? []) + (v.array ?? [])).filter { seen.insert($0).inserted })
            case "barding": s["bardingType"] = base["type"]
            case "propertyAdd":
                let have = Set((s["property"]?.array ?? []).map { $0["uid"]?.string ?? $0.string ?? "" })
                s["property"] = .array((s["property"]?.array ?? []) + (v.array ?? []).filter { !have.contains($0["uid"]?.string ?? $0.string ?? "") })
            case "propertyRemove":
                let drop = Set((v.array ?? []).compactMap(\.string))
                let kept = (s["property"]?.array ?? []).filter { !drop.contains($0["uid"]?.string ?? $0.string ?? "") }
                s["property"] = kept.isEmpty ? nil : .array(kept)
            default: s[k] = v
            }
        }
        // Damage vulnerabilities/resistances/immunities from the variant replace the base item's.
        for k in ["vulnerable", "resist", "immune"] where inherits.keys.contains(k) {
            if case .null = inherits[k]! { s[k] = nil } else { s[k] = inherits[k] }
        }
        s["name"] = .string(name)

        if !["PHB", "XPHB", "DMG", "XDMG"].contains(baseSource) {
            let note = JSON.string("{@i The {@item \(baseName)|\(baseSource)|base item} can be found in \(SourceNames.label(baseSource))\(base["page"]?.int.map { ", page \($0)" } ?? "").}")
            s["entries"] = .array([note] + (s["entries"]?.array ?? []))
        }
        return s
    }

    private static let injector = try! NSRegularExpression(pattern: #"\{=([A-Za-z]+)(?:/([a-z]+))?\}"#)

    /// Fills `{=prop}` and `{=prop/modifiers}` placeholders (a = "a"/"an", l = lower, t = title, u = upper).
    static func apply(_ j: JSON, _ props: [String: String]) -> JSON {
        CopyResolver.walkStrings(j) { str in
            guard str.contains("{=") else { return str }
            var out = str
            let ns = str as NSString
            for m in injector.matches(in: str, range: NSRange(location: 0, length: ns.length)).reversed() {
                let key = ns.substring(with: m.range(at: 1))
                var val = props[key] ?? ""
                if m.range(at: 2).location != NSNotFound {
                    for mod in ns.substring(with: m.range(at: 2)) { // in written order, as the site does
                        switch mod {
                        case "l": val = val.lowercased()
                        case "u": val = val.uppercased()
                        case "t": val = val.capitalized
                        case "a": val = "aeiou".contains(val.lowercased().first ?? "x") ? "an" : "a"
                        default: break
                        }
                    }
                }
                out = (out as NSString).replacingCharacters(in: m.range, with: val)
            }
            return out
        }
    }
}
