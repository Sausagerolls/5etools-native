import Foundation

/// Applies 5etools `_copy` inheritance: an entity copies another and then applies `_mod` edits.
/// A port of the common modes in DataUtil.generic.copyApplier (js/utils.js). Spell-list modes and
/// external templates are not supported; those entities still show their copied base text.
enum CopyResolver {
    static let preserveKeys: Set<String> = ["page", "otherSources", "referenceSources", "srd", "srd52", "basicRules",
        "basicRules2024", "reprintedAs", "hasFluff", "hasFluffImages", "hasToken", "tokenCredit", "tokenCustom",
        "foundryTokenScale", "altArt", "_versions"]
    static let entryProps = ["action", "bonus", "reaction", "trait", "legendary", "mythic", "variant", "spellcasting",
        "actionHeader", "bonusHeader", "reactionHeader", "legendaryHeader", "mythicHeader"]

    /// Resolve every `_copy` entity in `list`, looking up parents by "name|source".
    /// `keyFields` identify an entity; subclasses and features need more than name and source.
    static func resolveAll(_ list: [JSON], keyFields: [String] = ["name", "source"]) -> [JSON] {
        func key(_ e: JSON) -> String? { CopyResolver.key(e, fields: keyFields) }
        var byKey: [String: JSON] = [:]
        for e in list { if let k = key(e) { byKey[k] = byKey[k] ?? e } }
        var done: [String: JSON] = [:]

        func resolve(_ e: JSON, depth: Int) -> JSON {
            guard let copy = e["_copy"], depth < 10 else { return e }
            let k = key(e) ?? ""
            if let d = done[k] { return d }
            guard let parentKey = key(copy), let parentRaw = byKey[parentKey] else { return e }
            let parent = resolve(parentRaw, depth: depth + 1)
            let out = apply(parent: parent, child: e)
            done[k] = out
            return out
        }
        return list.map { resolve($0, depth: 0) }
    }

    static func key(_ e: JSON) -> String? {
        guard let n = e["name"]?.string, let s = e["source"]?.string else { return nil }
        return "\(n)|\(s)".lowercased()
    }

    static func key(_ e: JSON, fields: [String]) -> String? {
        guard e["name"]?.string != nil else { return nil }
        return fields.map { e[$0]?.text ?? "" }.joined(separator: "|").lowercased()
    }

    static func apply(parent: JSON, child: JSON) -> JSON {
        guard var out = child.object, let base = parent.object else { return child }
        let meta = out["_copy"]?.object ?? [:]
        let preserve = meta["_preserve"]?.object ?? [:]
        for (k, v) in base {
            if let existing = out[k] {
                if existing == .null { out[k] = nil }
                continue
            }
            if preserveKeys.contains(k) && preserve["*"] == nil && preserve[k] == nil { continue }
            out[k] = v
        }
        out["_copy"] = nil
        out["_isCopy"] = .bool(true)

        let mods = meta["_mod"]?.object ?? [:]
        let order = mods.keys.sorted { rank($0) < rank($1) }
        for prop in order {
            let infos = mods[prop].map { $0.array ?? [$0] } ?? []
            let resolvedInfos = infos.map { resolveVariables($0, ent: .object(out)) }
            let props: [String?] = prop == "*" ? entryProps : prop == "_" ? [nil] : [prop]
            for p in props {
                for info in resolvedInfos { applyMod(&out, prop: p, info: info) }
            }
        }
        return .object(out)
    }

    private static func rank(_ k: String) -> Int { k == "_" ? 1 : k == "*" ? 2 : 0 }

    // MARK: - Mods

    private static func items(_ info: JSON) -> [JSON] {
        guard let i = info["items"] else { return [] }
        return i.array ?? [i]
    }

    private static func applyMod(_ obj: inout [String: JSON], prop: String?, info: JSON) {
        if info.string == "remove" { if let prop { obj[prop] = nil }; return }
        guard let mode = info["mode"]?.string else { return }
        let path = prop?.components(separatedBy: ".") ?? []
        var current = get(obj, path)
        switch mode {
        case "appendArr":
            set(&obj, path, .array((current?.array ?? []) + items(info)))
        case "prependArr":
            set(&obj, path, .array(items(info) + (current?.array ?? [])))
        case "appendIfNotExistsArr":
            var arr = current?.array ?? []
            arr += items(info).filter { !arr.contains($0) }
            set(&obj, path, .array(arr))
        case "replaceArr", "replaceOrAppendArr":
            var arr = current?.array ?? []
            if let ix = indexToReplace(arr, info["replace"]) {
                arr.replaceSubrange(ix...ix, with: items(info))
            } else if mode == "replaceOrAppendArr" {
                arr += items(info)
            } else { return }
            set(&obj, path, .array(arr))
        case "insertArr":
            var arr = current?.array ?? []
            let ix = info["index"]?.int ?? arr.count
            arr.insert(contentsOf: items(info), at: min(max(ix < 0 ? arr.count : ix, 0), arr.count))
            set(&obj, path, .array(arr))
        case "removeArr":
            var arr = current?.array ?? []
            if let names = info["names"] {
                for n in names.array ?? [names] {
                    if let ix = arr.firstIndex(where: { $0["name"] == n }) { arr.remove(at: ix) }
                }
            } else {
                for i in items(info) { if let ix = arr.firstIndex(of: i) { arr.remove(at: ix) } }
            }
            set(&obj, path, .array(arr))
        case "renameArr":
            guard var arr = current?.array else { return }
            let renames = info["renames"].map { $0.array ?? [$0] } ?? []
            for r in renames {
                if let ix = arr.firstIndex(where: { $0["name"] == r["rename"] }), var o = arr[ix].object {
                    o["name"] = r["with"]; arr[ix] = .object(o)
                }
            }
            set(&obj, path, .array(arr))
        case "replaceTxt", "replaceName":
            guard let pattern = info["replace"]?.string, let with = info["with"]?.string,
                  let re = try? NSRegularExpression(pattern: pattern, options: info["flags"]?.string?.contains("i") == true ? [.caseInsensitive] : []),
                  let arr = current?.array else { return }
            let tagInsensitive = info["tagInsensitive"]?.bool == true
            let props = mode == "replaceName" ? ["name"]
                : (info["props"]?.array?.map { $0.string ?? "" } ?? ["", "entries", "headerEntries", "footerEntries"])
            current = .array(arr.map { ent in
                if case .string(let s) = ent { return props.contains("") ? .string(replace(s, re, with, tagInsensitive)) : ent }
                guard var o = ent.object else { return ent }
                for p in props where !p.isEmpty {
                    if let v = o[p] { o[p] = walkStrings(v) { replace($0, re, with, tagInsensitive) } }
                }
                return .object(o)
            })
            set(&obj, path, current!)
        case "setProp":
            let extra = info["prop"]?.string?.components(separatedBy: ".") ?? []
            set(&obj, (prop == "*" ? [] : path) + extra, info["value"] ?? .null)
        case "prefixSuffixStringProp":
            let extra = info["prop"]?.string?.components(separatedBy: ".") ?? []
            let full = path + extra
            if let s = get(obj, full)?.string {
                set(&obj, full, .string((info["prefix"]?.string ?? "") + s + (info["suffix"]?.string ?? "")))
            }
        case "appendStr":
            let s = current?.string
            let add = info["str"]?.string ?? ""
            set(&obj, path, .string(s.map { $0 + (info["joiner"]?.string ?? "") + add } ?? add))
        default:
            break // spell-list, skill and scaling modes: not supported yet
        }
    }

    private static func indexToReplace(_ arr: [JSON], _ r: JSON?) -> Int? {
        guard let r else { return nil }
        if let s = r.string {
            return arr.firstIndex { $0["name"]?.string == s || $0.string == s }
        }
        if let ix = r["index"]?.int { return arr.indices.contains(ix) ? ix : nil }
        if let pattern = r["regex"]?.string, let re = try? NSRegularExpression(pattern: pattern) {
            return arr.firstIndex { e in
                guard let s = e["name"]?.string ?? e.string else { return false }
                return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
            }
        }
        return nil
    }

    /// Regex replace, skipping text inside {@tags} unless tagInsensitive.
    private static func replace(_ s: String, _ re: NSRegularExpression, _ with: String, _ tagInsensitive: Bool) -> String {
        func sub(_ t: String) -> String {
            re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: with)
        }
        if tagInsensitive || !s.contains("{@") { return sub(s) }
        var out = "", plain = "", depth = 0
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "{" && s[s.index(after: i)...].hasPrefix("@") {
                if depth == 0 { out += sub(plain); plain = "" }
                depth += 1; out.append(c)
            } else if c == "}" && depth > 0 {
                depth -= 1; out.append(c)
            } else if depth > 0 {
                out.append(c)
            } else {
                plain.append(c)
            }
            i = s.index(after: i)
        }
        return out + sub(plain)
    }

    static func walkStrings(_ j: JSON, _ f: (String) -> String) -> JSON {
        switch j {
        case .string(let s): return .string(f(s))
        case .array(let a): return .array(a.map { walkStrings($0, f) })
        case .object(let o): return .object(o.mapValues { walkStrings($0, f) })
        default: return j
        }
    }

    // MARK: - Variables like <$title_short_name$>

    private static func resolveVariables(_ j: JSON, ent: JSON) -> JSON {
        walkStrings(j) { s in
            guard s.contains("<$") else { return s }
            var out = s
            while let r = out.range(of: #"<\$([^$]+)\$>"#, options: .regularExpression) {
                let inner = String(out[r].dropFirst(2).dropLast(2))
                out.replaceSubrange(r, with: variable(inner, ent: ent))
            }
            return out
        }
    }

    private static func variable(_ v: String, ent: JSON) -> String {
        let parts = v.components(separatedBy: "__")
        let detail = parts.count > 1 ? parts[1] : ""
        let pb = MonsterFormat.proficiencyBonus(cr: ent["cr"])
        let mod = { (ab: String) in MonsterFormat.mod(ent[ab]?.int ?? 10) }
        switch parts[0] {
        case "name": return ent["name"]?.string ?? ""
        case "short_name": return MonsterFormat.shortName(ent, title: false)
        case "title_short_name": return MonsterFormat.shortName(ent, title: true)
        case "dc", "spell_dc": return String(8 + mod(detail) + pb)
        case "to_hit":
            let t = mod(detail) + pb
            return t >= 0 ? "+\(t)" : String(t)
        case "damage_mod":
            let m = mod(detail)
            return m == 0 ? "" : m > 0 ? " + \(m)" : " - \(abs(m))"
        default: return "(\(v))"
        }
    }

    private static func get(_ obj: [String: JSON], _ path: [String]) -> JSON? {
        guard let first = path.first else { return .object(obj) }
        var cur = obj[first]
        for p in path.dropFirst() { cur = cur?[p] }
        return cur
    }

    private static func set(_ obj: inout [String: JSON], _ path: [String], _ value: JSON) {
        guard let first = path.first else { if let o = value.object { obj = o }; return }
        if path.count == 1 { obj[first] = value; return }
        var child = obj[first]?.object ?? [:]
        set(&child, Array(path.dropFirst()), value)
        obj[first] = .object(child)
    }
}
