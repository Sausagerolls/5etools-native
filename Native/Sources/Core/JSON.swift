import Foundation

/// Loosely-typed JSON value. 5etools data is deeply polymorphic, so models read from this
/// instead of strict Codable structs.
enum JSON: Decodable, Hashable {
    case string(String), number(Double), bool(Bool), array([JSON]), object([String: JSON]), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }

    init(any: Any) {
        switch any {
        case let s as String: self = .string(s)
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let a as [Any]: self = .array(a.map(JSON.init(any:)))
        case let o as [String: Any]: self = .object(o.mapValues(JSON.init(any:)))
        default: self = .null
        }
    }

    subscript(key: String) -> JSON? { if case .object(let o) = self { return o[key] }; return nil }
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var number: Double? { if case .number(let n) = self { return n }; return nil }
    var int: Int? { number.map { Int($0) } }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    var array: [JSON]? { if case .array(let a) = self { return a }; return nil }
    var object: [String: JSON]? { if case .object(let o) = self { return o }; return nil }

    /// Human-readable fallback for any scalar.
    var text: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "Yes" : "No"
        default: return ""
        }
    }
}

enum DataStore {
    /// Repo paths this app bundles and keeps updated (must match the build script's rsync excludes).
    static func isIncluded(_ repoPath: String) -> Bool {
        repoPath.hasPrefix("data/") && !(repoPath.split(separator: "/").last ?? "").hasPrefix("foundry")
    }

    /// Loads `data/<relativePath>`, preferring a file downloaded by ContentUpdater over the bundled one.
    static func load(_ relativePath: String) throws -> JSON {
        let url = ContentUpdater.resolve("data/" + relativePath)
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        // JSONSerialization is several times faster than Decodable for large, untyped files.
        return JSON(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }
}
