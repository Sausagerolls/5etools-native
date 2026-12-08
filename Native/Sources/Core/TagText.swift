import SwiftUI

/// Converts 5etools inline markup (e.g. `{@spell fireball|XPHB}`, `{@damage 8d6}`, `{@b bold}`)
/// into an AttributedString. Links use the `fivetools:` scheme: fivetools:spell/<name>|<source>.
enum TagText {
    private static let innermost = /\{@(\w+)(?:\s([^{}]*))?\}/

    static func render(_ raw: String) -> AttributedString {
        // Tags nest ({@b {@spell x}}), so resolve innermost tags first into placeholder runs.
        var pieces: [AttributedString] = []
        var s = raw
        while let m = s.firstMatch(of: innermost) {
            let tag = String(m.output.1)
            let body = m.output.2.map(String.init) ?? ""
            let attributed = renderTag(tag, body, pieces: pieces)
            pieces.append(attributed)
            s.replaceSubrange(m.range, with: "\u{E000}\(pieces.count - 1)\u{E001}")
        }
        return expand(s, pieces: pieces)
    }

    /// Replace placeholder markers with their attributed pieces.
    private static func expand(_ s: String, pieces: [AttributedString]) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(s)
        while let start = rest.firstIndex(of: "\u{E000}"), let end = rest[start...].firstIndex(of: "\u{E001}") {
            out += AttributedString(String(rest[..<start]))
            let idx = Int(rest[rest.index(after: start)..<end]) ?? 0
            if pieces.indices.contains(idx) { out += pieces[idx] }
            rest = rest[rest.index(after: end)...]
        }
        out += AttributedString(String(rest))
        return out
    }

    private static func renderTag(_ tag: String, _ body: String, pieces: [AttributedString]) -> AttributedString {
        let parts = body.components(separatedBy: "|")
        let first = parts.first ?? ""
        func display(_ fallbackIndex: Int = 2) -> String {
            parts.count > fallbackIndex && !parts[fallbackIndex].isEmpty ? parts[fallbackIndex] : first
        }
        var a: AttributedString
        switch tag {
        case "b", "bold":
            a = expand(body, pieces: pieces); a.inlinePresentationIntent = .stronglyEmphasized
        case "i", "italic":
            a = expand(body, pieces: pieces); a.inlinePresentationIntent = .emphasized
        case "u", "s", "strike", "underline", "color", "highlight", "font", "sup", "sub", "code", "style", "note":
            a = expand(first, pieces: pieces)
        case "dc":
            a = AttributedString("DC \(first)")
        case "hit":
            a = AttributedString(first.hasPrefix("-") || first.hasPrefix("+") ? first : "+\(first)")
        case "h":
            a = AttributedString("Hit: "); a.inlinePresentationIntent = .emphasized
        case "m":
            a = AttributedString("Miss: "); a.inlinePresentationIntent = .emphasized
        case "atk":
            a = AttributedString(attackLabel(first)); a.inlinePresentationIntent = .emphasized
        case "atkr":
            let kinds = first.components(separatedBy: ",").compactMap { ["m": "Melee", "r": "Ranged"][$0] }
            a = AttributedString((kinds.isEmpty ? "Attack" : kinds.joined(separator: " or ")) + " Attack Roll:")
            a.inlinePresentationIntent = .emphasized
        case "hom":
            a = AttributedString("Hit or Miss: "); a.inlinePresentationIntent = .emphasized
        case "actSave":
            let names = ["str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"]
            a = AttributedString("\(names[first] ?? first.capitalized) Saving Throw:"); a.inlinePresentationIntent = .emphasized
        case "actSaveFail":
            let n = Int(first).map { ["", "First", "Second", "Third"][min($0, 3)] + " " } ?? ""
            a = AttributedString("\(n)Failure:"); a.inlinePresentationIntent = .emphasized
        case "actSaveSuccess":
            a = AttributedString("Success:"); a.inlinePresentationIntent = .emphasized
        case "actSaveSuccessOrFail":
            a = AttributedString("Failure or Success:"); a.inlinePresentationIntent = .emphasized
        case "actTrigger":
            a = AttributedString("Trigger:"); a.inlinePresentationIntent = .emphasized
        case "actResponse":
            a = AttributedString(first == "d" ? "Response—" : "Response:"); a.inlinePresentationIntent = .emphasized
        case "spellcastingAbility", "hitYourself", "damageYourself":
            a = AttributedString(first)
        case "recharge":
            a = AttributedString(first.isEmpty ? "(Recharge 6)" : "(Recharge \(first)–6)")
        case "dice", "damage", "d20", "chance", "scaledice", "scaledamage", "autodice":
            let shown = tag.hasPrefix("scale") ? (parts.last ?? first) : (parts.count > 1 && !parts[1].isEmpty ? parts[1] : first)
            a = AttributedString(tag == "d20" && !shown.hasPrefix("-") && !shown.hasPrefix("+") && Int(shown) != nil ? "+\(shown)" : shown)
            a.inlinePresentationIntent = .stronglyEmphasized
        case "unit":
            // {@unit amount|singular|plural}: just the noun, plural unless the amount is one.
            let amount = first.trimmingCharacters(in: .whitespaces)
            a = AttributedString(amount == "1" || parts.count < 3 ? (parts.count > 1 ? parts[1] : first) : parts[2])
        case "ability":
            // {@ability str 20} -> "20 (+5)"
            let bits = first.split(separator: " ")
            let score = bits.count > 1 ? Int(bits[1]) ?? 10 : 10
            a = AttributedString("\(score) (\(MonsterFormat.signed(Int((Double(score - 10) / 2).rounded(.down)))))")
        case "comic", "comicH1", "comicH2", "comicH3", "comicH4", "comicNote":
            a = expand(body, pieces: pieces); a.inlinePresentationIntent = .emphasized
        case "kbd", "tip", "coinflip", "hitYourSpellAttack", "dcYourSpellSave", "5etoolsImg", "5etoolsAudio", "legroup",
             "crochet", "u2", "s2", "underlineDouble", "strikeDouble", "actSaveFailBy", "creatureFluff", "spellFluff",
             "classFluff", "subclassFluff", "raceFluff", "itemFluff", "backgroundFluff", "recipeFluff", "crochetFluff":
            a = expand(first, pieces: pieces)
        case "card":
            // {@card name|deck|source|display}
            a = AttributedString(parts.count > 3 && !parts[3].isEmpty ? parts[3] : first)
            let ref = body.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? first
            a.link = URL(string: "fivetools:card/\(ref)")
        case "book", "adventure":
            // {@book display|ID|chapter|header}
            a = expand(first, pieces: pieces)
            if parts.count > 1 {
                let ref = parts.dropFirst().joined(separator: "|").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                a.link = URL(string: "fivetools:\(tag)/\(ref)")
            }
        case "filter", "5etools", "footnote", "homebrew", "area", "skillCheck", "savingThrow", "loader", "cite":
            // First part is the display text for these tags.
            a = expand(first, pieces: pieces)
        case "link":
            a = AttributedString(first)
            if parts.count > 1, let url = URL(string: parts[1]) { a.link = url }
        case "quickref":
            // {@quickref name|source|chapter|header|display}
            a = AttributedString(parts.count > 4 && !parts[4].isEmpty ? parts[4] : first)
            let ref = body.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? first
            a.link = URL(string: "fivetools:quickref/\(ref)")
        case "class", "subclass", "classFeature", "subclassFeature":
            // class: name|source|display; others show the first part. Only classes link.
            a = AttributedString(tag == "class" ? display() : first)
            if tag == "class" {
                let ref = "\(first)|\(parts.count > 1 ? parts[1] : "")".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? first
                a.link = URL(string: "fivetools:class/\(ref)")
            }
        default:
            // Reference tags: spell, creature, item, condition, variantrule, etc.
            a = AttributedString(display())
            // Only tags the app can open become links; the rest stay plain text.
            guard ["spell", "creature", "class"].contains(tag) || tagRoutes[tag] != nil else { break }
            let source = parts.count > 1 ? parts[1] : ""
            let ref = "\(first)|\(source)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? first
            a.link = URL(string: "fivetools:\(tag)/\(ref)")
        }
        return a
    }

    /// Tag-stripped plain text, for places that can't show attributed strings.
    static func plain(_ raw: String) -> String { String(render(raw).characters) }

    private static func attackLabel(_ code: String) -> String {
        let map = ["mw": "Melee Weapon", "rw": "Ranged Weapon", "ms": "Melee Spell", "rs": "Ranged Spell",
                   "m": "Melee", "r": "Ranged"]
        let kinds = code.components(separatedBy: ",").compactMap { map[$0] }
        return kinds.isEmpty ? "Attack:" : kinds.joined(separator: " or ") + " Attack:"
    }
}
