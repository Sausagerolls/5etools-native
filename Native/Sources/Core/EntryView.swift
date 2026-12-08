import SwiftUI

/// Recursive renderer for 5etools "entries" (strings, entries, lists, tables, insets, quotes...).
struct EntriesView: View {
    let entries: [JSON]
    var depth = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                EntryView(entry: entry, depth: depth)
            }
        }
    }
}

struct EntryView: View {
    let entry: JSON
    var depth = 0

    var body: some View {
        switch entry {
        case .string(let s):
            Text(TagText.render(s)).fixedSize(horizontal: false, vertical: true)
        case .object(let o):
            objectView(o, type: o["type"]?.string ?? "entries")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func objectView(_ o: [String: JSON], type: String) -> some View {
        let name = o["name"]?.string
        let children = o["entries"]?.array ?? []
        switch type {
        case "list":
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array((o["items"]?.array ?? []).enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        let style = o["style"]?.string ?? ""
                        if style.contains("decimal") { Text("\(i + 1).").monospacedDigit() }
                        else if !style.hasPrefix("list-no-bullets") && !style.hasPrefix("list-hang") { Text("•") }
                        listItem(item)
                    }
                }
            }
            .padding(.leading, 8)
        case "table":
            TableEntryView(table: o)
        case "inset", "insetReadaloud", "variant", "variantInner", "variantSub":
            VStack(alignment: .leading, spacing: 6) {
                if let name { Text(TagText.render(type.hasPrefix("variant") && type == "variant" ? "Variant: \(name)" : name)).font(.headline) }
                EntriesView(entries: children, depth: depth + 1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        case "quote":
            VStack(alignment: .leading, spacing: 4) {
                EntriesView(entries: children, depth: depth + 1).italic()
                if let by = o["by"]?.string { Text("— \(by)").font(.footnote) }
            }
            .padding(.leading, 12)
        case "item", "itemSub", "itemSpell":
            listItem(entry)
        case "abilityDc":
            Text("**\(o["name"]?.string ?? "Spell") save DC** = 8 + your proficiency bonus + your \(abilities(o["attributes"])) modifier")
        case "abilityAttackMod":
            Text("**\(o["name"]?.string ?? "Spell") attack modifier** = your proficiency bonus + your \(abilities(o["attributes"])) modifier")
        case "image":
            imageView(o)
        case "gallery":
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array((o["images"]?.array ?? []).enumerated()), id: \.offset) { _, img in
                    if let io = img.object { imageView(io) }
                }
            }
        case "hr":
            Divider()
        case "attack":
            Text(TagText.render(Self.attackText(o))).fixedSize(horizontal: false, vertical: true)
        case "statblock", "statblockInline":
            // Embedded stat blocks show as a link to the full record.
            let d = type == "statblockInline" ? (o["data"]?.object ?? [:]) : o
            let tag = (o["tag"]?.string ?? o["dataType"]?.string ?? "creature")
            if let n = d["name"]?.string {
                Text(TagText.render("See: {@\(tag) \(n)|\(d["source"]?.string ?? "")}")).italic()
            }
        default:
            // entries, section, options, inline, inlineBlock, homebrew, etc.
            if type == "inline" || type == "inlineBlock" {
                Text(children.compactMap(\.string).map(TagText.render).reduce(AttributedString(), +))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let name {
                        Text(TagText.render(name)).font(depth == 0 ? .title3.bold() : .headline)
                    }
                    EntriesView(entries: children, depth: depth + 1)
                    if let items = o["items"]?.array { EntriesView(entries: items, depth: depth + 1) }
                }
            }
        }
    }

    /// `{"type": "attack"}` blocks used by objects and vehicles.
    static func attackText(_ o: [String: JSON]) -> String {
        let kinds = ["MW": "Melee Weapon Attack", "RW": "Ranged Weapon Attack", "MS": "Melee Spell Attack",
                     "RS": "Ranged Spell Attack", "MW,RW": "Melee or Ranged Weapon Attack"]
        let kind = o["attackType"]?.string.map { kinds[$0] ?? $0 } ?? "Attack"
        let atk = (o["attackEntries"]?.array ?? []).map(\.text).joined(separator: " ")
        let hit = (o["hitEntries"]?.array ?? []).map(\.text).joined(separator: " ")
        return "{@i \(kind):} \(atk) {@i Hit:} \(hit)"
    }

    @ViewBuilder
    private func imageView(_ o: [String: JSON]) -> some View {
        if o["href"]?["type"]?.string == "internal", let path = o["href"]?["path"]?.string {
            VStack(alignment: .leading, spacing: 2) {
                LocalImage(path: path)
                if let title = o["title"]?.string, ImageLibrary.localURL(path) != nil {
                    Text(TagText.render(title)).font(.caption).italic().foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func listItem(_ item: JSON) -> some View {
        if let o = item.object, let name = o["name"]?.string {
            let body = o["entry"].map { [$0] } ?? o["entries"]?.array ?? []
            VStack(alignment: .leading, spacing: 2) {
                let lead = TagText.render(name.hasSuffix(".") || name.hasSuffix(":") ? name : name + ".")
                if body.count == 1, let first = body.first?.string {
                    Text(bold(lead) + AttributedString(" ") + TagText.render(first))
                } else {
                    Text(bold(lead))
                    EntriesView(entries: body, depth: depth + 1)
                }
            }
        } else {
            EntryView(entry: item, depth: depth + 1)
        }
    }

    private func bold(_ s: AttributedString) -> AttributedString {
        var s = s; s.inlinePresentationIntent = .stronglyEmphasized; return s
    }

    private func abilities(_ j: JSON?) -> String {
        let names = ["str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"]
        return (j?.array ?? []).compactMap { $0.string.flatMap { names[$0] ?? $0 } }.joined(separator: " or ")
    }
}

struct TableEntryView: View {
    let table: [String: JSON]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption = table["caption"]?.string { Text(TagText.render(caption)).font(.headline) }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                if let labels = table["colLabels"]?.array {
                    GridRow {
                        ForEach(Array(labels.enumerated()), id: \.offset) { _, l in
                            Text(TagText.render(l.text)).bold()
                        }
                    }
                    Divider()
                }
                ForEach(Array((table["rows"]?.array ?? []).enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(cells(row).enumerated()), id: \.offset) { _, cell in
                            cellView(cell)
                        }
                    }
                }
            }
            .font(.callout)
        }
        .padding(.vertical, 4)
    }

    private func cells(_ row: JSON) -> [JSON] {
        row.array ?? row["row"]?.array ?? []
    }

    @ViewBuilder
    private func cellView(_ cell: JSON) -> some View {
        if let s = cell.string ?? (cell.number != nil ? cell.text : nil) {
            Text(TagText.render(s))
        } else if let o = cell.object, o["type"]?.string == "cell" {
            Text(rollText(o["roll"]))
        } else {
            EntryView(entry: cell)
        }
    }

    private func rollText(_ roll: JSON?) -> String {
        guard let roll else { return "" }
        if let exact = roll["exact"]?.int { return String(exact) }
        let min = roll["min"]?.int ?? 0, max = roll["max"]?.int ?? 0
        return "\(min)–\(max)"
    }
}
