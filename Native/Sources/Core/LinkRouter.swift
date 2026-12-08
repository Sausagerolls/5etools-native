import SwiftUI

/// What a tapped `fivetools:<tag>/<name>|<source>` link points at.
enum LinkTarget: Identifiable {
    case spell(Spell), monster(Monster), entity(Entity), cls(DClass)
    /// A book or adventure, optionally opened at a chapter and heading.
    case book(Book, chapter: Int?, header: String?)
    var id: String {
        switch self {
        case .spell(let s): return "spell|" + s.id
        case .monster(let m): return "monster|" + m.id
        case .entity(let e): return e.id
        case .cls(let c): return "class|" + c.id
        case .book(let b, _, _): return "\(b.kind)|\(b.id.lowercased())"
        }
    }
}

/// Maps 5etools tag names to (category id, record kinds, default source when the tag omits one).
/// Default sources follow the site: an untagged source means the 2014 core books.
let tagRoutes: [String: (category: String, kinds: [String], defaultSource: String)] = [
    "item": ("items", ["item", "baseitem"], "DMG"),
    "race": ("races", ["race"], "PHB"),
    "feat": ("feats", ["feat"], "PHB"),
    "background": ("backgrounds", ["background"], "PHB"),
    "optfeature": ("optionalfeatures", ["optionalfeature"], "PHB"),
    "condition": ("conditions", ["condition"], "PHB"),
    "disease": ("conditions", ["disease"], "DMG"),
    "status": ("conditions", ["status"], "PHB"),
    "action": ("actions", ["action"], "PHB"),
    "variantrule": ("variantrules", ["variantrule"], "DMG"),
    "language": ("languages", ["language"], "PHB"),
    "deity": ("deities", ["deity"], "PHB"),
    "object": ("objects", ["object"], "DMG"),
    "trap": ("traps", ["trap"], "DMG"),
    "hazard": ("traps", ["hazard"], "DMG"),
    "reward": ("rewards", ["reward"], "DMG"),
    "vehicle": ("vehicles", ["vehicle"], "GoS"),
    "vehupgrade": ("vehicles", ["vehicleUpgrade"], "GoS"),
    "skill": ("skills", ["skill"], "PHB"),
    "sense": ("skills", ["sense"], "PHB"),
    "itemProperty": ("itemprops", ["itemProperty"], "PHB"),
    "itemMastery": ("itemprops", ["itemMastery"], "XPHB"),
    "facility": ("bastions", ["facility"], "XDMG"),
    "charoption": ("charoptions", ["charoption"], "MOT"),
    "cult": ("cultsboons", ["cult"], "MTF"),
    "boon": ("cultsboons", ["boon"], "MTF"),
    "psionic": ("psionics", ["psionic"], "UATheMysticClass"),
    "deck": ("decks", ["deck"], "DMG"),
    "card": ("decks", ["card"], "DMG"),
    "table": ("tables", ["table", "tableGroup"], "DMG"),
    "recipe": ("recipes", ["recipe"], "HFLotT"),
]

struct LinkRouter: ViewModifier {
    @EnvironmentObject private var spells: SpellStore
    @EnvironmentObject private var monsters: MonsterStore
    @EnvironmentObject private var entities: EntityStore
    @EnvironmentObject private var classes: ClassStore
    @State private var target: LinkTarget?
    var isRoot = false

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in handle(url) })
            .task {
                // Launch argument `-openLink "fivetools:condition/Prone|XPHB"` opens a link (for testing).
                if isRoot, let link = UserDefaults.standard.string(forKey: "openLink"), let url = URL(string: link) {
                    _ = handle(url)
                }
            }
            .sheet(item: $target) { t in
                NavigationStack {
                    LinkTargetDetail(target: t)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { target = nil } } }
                }
                // Links inside the sheet open a nested sheet.
                .modifier(LinkRouter())
                #if os(macOS)
                .frame(minWidth: 560, minHeight: 560)
                #endif
            }
    }

    private func handle(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "fivetools" else { return .systemAction }
        let path = String(url.absoluteString.dropFirst("fivetools:".count)).removingPercentEncoding ?? ""
        let comps = path.split(separator: "/", maxSplits: 1).map(String.init)
        guard comps.count == 2 else { return .discarded }
        let tag = comps[0]
        let ref = comps[1].components(separatedBy: "|")
        let name = ref[0]
        let source = ref.count > 1 && !ref[1].isEmpty ? ref[1] : nil

        Task { @MainActor in
            switch tag {
            case "book", "adventure", "quickref":
                // fivetools:book/ID|chapter|header (quickref: name|source|chapter|header)
                await BookStore.shared.load()
                let isQuick = tag == "quickref"
                let id = isQuick ? "bookref-quick" : name
                guard let b = BookStore.shared.find(kind: isQuick ? "quickref" : tag, id: id) else { return }
                // book: ID|chapter|header; quickref: name|source|chapter|header
                let chIndex = isQuick ? 2 : 1
                let ch = ref.count > chIndex ? Int(ref[chIndex]) : nil
                let header = isQuick ? name : (ref.count > 2 && !ref[2].isEmpty ? ref[2] : nil)
                target = .book(b, chapter: ch, header: header)
            case "spell":
                await spells.load()
                if let s = spells.find(name: name, source: source ?? "PHB") { target = .spell(s) }
            case "class":
                await classes.load()
                let src = (source ?? "PHB").lowercased()
                let matches = classes.classes.filter { $0.name.lowercased() == name.lowercased() }
                if let c = matches.first(where: { $0.source.lowercased() == src }) ?? matches.first { target = .cls(c) }
            case "creature":
                await monsters.load()
                if let m = monsters.find(name: name, source: source ?? "MM") { target = .monster(m) }
            default:
                guard let route = tagRoutes[tag],
                      let cat = Category.all.first(where: { $0.id == route.category }) else { return }
                await entities.load(cat)
                if tag == "card" {
                    // {@card name|deck|source}
                    let src = ref.count > 2 && !ref[2].isEmpty ? ref[2] : nil
                    let all = (entities.byCategory[cat.id] ?? []).filter { $0.kind == "card" && $0.name.lowercased() == name.lowercased() }
                    let deck = source?.lowercased()
                    if let e = all.first(where: { $0.raw["set"]?.string?.lowercased() == deck && (src == nil || $0.source.lowercased() == src!.lowercased()) })
                        ?? all.first { target = .entity(e) }
                    return
                }
                if tag == "itemProperty" {
                    // {@itemProperty T|XPHB|Thrown}: the first part is the abbreviation.
                    let all = (entities.byCategory[cat.id] ?? []).filter { $0.raw["abbreviation"]?.string?.lowercased() == name.lowercased() }
                    if let e = all.first(where: { $0.source.lowercased() == (source ?? "phb").lowercased() }) ?? all.first { target = .entity(e) }
                    return
                }
                if tag == "table" {
                    // Names like "Magic Item Values by Rarity; Magic Item Rarities and Values" list alternatives.
                    let names = name.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    let all = (entities.byCategory[cat.id] ?? []).filter { e in
                        names.contains(e.name.lowercased()) || names.contains((e.raw["caption"]?.string ?? "").lowercased())
                    }
                    if let e = all.first(where: { $0.source.lowercased() == (source ?? "").lowercased() }) ?? all.first { target = .entity(e) }
                    return
                }
                for kind in route.kinds {
                    if let e = entities.find(kind: kind, name: name, source: source ?? route.defaultSource) {
                        target = .entity(e); return
                    }
                }
            }
        }
        return .handled
    }
}

extension View {
    func linkRouting() -> some View { modifier(LinkRouter(isRoot: true)) }
}
