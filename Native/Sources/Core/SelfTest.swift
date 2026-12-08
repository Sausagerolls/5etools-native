import Foundation
#if os(macOS)
import AppKit
#endif

/// Loads everything once and writes counts to Application Support/selftest.txt. For checking data loading
/// without the UI (launch argument `-selfTest YES`).
@MainActor
enum SelfTest {
    static func run(spells: SpellStore, monsters: MonsterStore, entities: EntityStore, classes: ClassStore, books: BookStore) async {
        var lines: [String] = []
        await spells.load(); lines.append("spells \(spells.spells.count)")
        await monsters.load(); lines.append("monsters \(monsters.monsters.count)")
        await classes.load(); lines.append("classes \(classes.classes.count)")
        for c in Category.all where !c.sources.isEmpty {
            await entities.load(c)
            let list = entities.byCategory[c.id] ?? []
            let empty = list.filter { e in
                e.raw["entries"] == nil && e.raw["entry"] == nil && e.fluff == nil && ExtraDetail.entries(e).isEmpty
                    && e.raw["_variants"] == nil && e.raw["rows"] == nil
            }
            lines.append("\(c.id) \(list.count) (no text: \(empty.count))")
        }
        await books.load()
        lines.append("books \(books.books.count) adventures \(books.adventures.count)")
        var missing: [String] = []
        for b in books.books + books.adventures {
            let ch = await books.chapters(b)
            if ch.isEmpty { missing.append(b.id) }
        }
        lines.append("books without text: \(missing.joined(separator: ", "))")
        if let mv = entities.byCategory["items"]?.first(where: { $0.name == "+1 Longsword" }) {
            lines.append("+1 Longsword: \(mv.source) entries=\(mv.raw["entries"]?.array?.count ?? 0)")
        }
        let url = ImageLibrary.root.deletingLastPathComponent().appendingPathComponent("selftest.txt")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        #if os(macOS)
        NSApp.terminate(nil)
        #endif
    }
}
