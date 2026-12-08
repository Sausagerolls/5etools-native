import Foundation

struct DClass: Identifiable, Hashable {
    let raw: JSON
    let name: String
    let source: String
    let subclasses: [JSON]
    var id: String { "\(name)|\(source)".lowercased() }
}

@MainActor
final class ClassStore: ObservableObject {
    @Published private(set) var classes: [DClass] = []
    private(set) var classFeatures: [String: JSON] = [:]
    private(set) var subclassFeatures: [String: JSON] = [:]
    private var loaded = false

    static let classFeatureKey = ["name", "className", "classSource", "level", "source"]
    static let subclassFeatureKey = ["name", "className", "classSource", "subclassShortName", "subclassSource", "level", "source"]

    func reset() { classes = []; classFeatures = [:]; subclassFeatures = [:]; loaded = false }

    func load() async {
        guard !loaded else { return }
        loaded = true
        let (cls, cf, sf) = await Task.detached(priority: .userInitiated) { () -> ([DClass], [String: JSON], [String: JSON]) in
            var classes: [JSON] = [], subclasses: [JSON] = [], cFeat: [JSON] = [], sFeat: [JSON] = []
            for (_, file) in (try? DataStore.load("class/index.json"))?.object ?? [:] {
                guard let f = file.string, let j = try? DataStore.load("class/\(f)") else { continue }
                classes += j["class"]?.array ?? []
                subclasses += j["subclass"]?.array ?? []
                cFeat += j["classFeature"]?.array ?? []
                sFeat += j["subclassFeature"]?.array ?? []
            }
            subclasses = CopyResolver.resolveAll(subclasses, keyFields: ["name", "source", "className", "classSource"])
            cFeat = CopyResolver.resolveAll(cFeat, keyFields: ClassStore.classFeatureKey)
            sFeat = CopyResolver.resolveAll(sFeat, keyFields: ClassStore.subclassFeatureKey)
            var cf: [String: JSON] = [:], sf: [String: JSON] = [:]
            for f in cFeat { if let k = CopyResolver.key(f, fields: ClassStore.classFeatureKey) { cf[k] = f } }
            for f in sFeat { if let k = CopyResolver.key(f, fields: ClassStore.subclassFeatureKey) { sf[k] = f } }
            let out = classes.compactMap { c -> DClass? in
                guard let n = c["name"]?.string, let s = c["source"]?.string else { return nil }
                let subs = subclasses
                    .filter { $0["className"]?.string == n && $0["classSource"]?.string == s }
                    .sorted { ($0["name"]?.string ?? "") < ($1["name"]?.string ?? "") }
                return DClass(raw: c, name: n, source: s, subclasses: subs)
            }.sorted { ($0.name, $0.source) < ($1.name, $1.source) }
            return (out, cf, sf)
        }.value
        classFeatures = cf
        subclassFeatures = sf
        classes = cls
    }

    /// "Name|Class|ClassSource|Level|Source" (empty sources default to PHB / the class source).
    func classFeature(_ ref: String) -> JSON? {
        let p = ref.components(separatedBy: "|") + Array(repeating: "", count: 5)
        let classSource = p[2].isEmpty ? "PHB" : p[2]
        let source = p[4].isEmpty ? classSource : p[4]
        return classFeatures[[p[0], p[1], classSource, p[3], source].joined(separator: "|").lowercased()]
    }

    /// "Name|Class|ClassSource|SubclassShort|SubclassSource|Level|Source".
    func subclassFeature(_ ref: String) -> JSON? {
        let p = ref.components(separatedBy: "|") + Array(repeating: "", count: 7)
        let classSource = p[2].isEmpty ? "PHB" : p[2]
        let subSource = p[4].isEmpty ? "PHB" : p[4]
        let source = p[6].isEmpty ? subSource : p[6]
        return subclassFeatures[[p[0], p[1], classSource, p[3], subSource, p[5], source].joined(separator: "|").lowercased()]
    }

    /// Replace refClassFeature / refSubclassFeature entries with the features they point to.
    func expand(_ entries: [JSON], depth: Int = 0) -> [JSON] {
        guard depth < 6 else { return entries }
        return entries.map { e in
            guard var o = e.object else { return e }
            switch o["type"]?.string {
            case "refClassFeature":
                if let ref = o["classFeature"]?.string, let f = classFeature(ref) { return inline(f, depth) }
            case "refSubclassFeature":
                if let ref = o["subclassFeature"]?.string, let f = subclassFeature(ref) { return inline(f, depth) }
            case "refOptionalfeature":
                if let ref = o["optionalfeature"]?.string {
                    return .string("{@optfeature \(ref)}")
                }
            default: break
            }
            if let children = o["entries"]?.array { o["entries"] = .array(expand(children, depth: depth + 1)) }
            if let items = o["items"]?.array { o["items"] = .array(expand(items, depth: depth + 1)) }
            return .object(o)
        }
    }

    private func inline(_ f: JSON, _ depth: Int) -> JSON {
        .object(["type": .string("entries"), "name": f["name"] ?? .null,
                 "entries": .array(expand(f["entries"]?.array ?? [], depth: depth + 1))])
    }
}
