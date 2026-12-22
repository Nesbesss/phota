import Foundation

/// Anything JSON can say. Claude Code talks in lines of it.
nonisolated enum JSON: Codable, Sendable, Equatable {
    case null, bool(Bool), number(Double), text(String), list([JSON]), object([String: JSON])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null } else if let v = try? c.decode(Bool.self) { self = .bool(v) } else if let v = try? c.decode(Double.self) { self = .number(v) } else if let v = try? c.decode(String.self) { self = .text(v) } else if let v = try? c.decode([JSON].self) { self = .list(v) } else { self = .object(try c.decode([String: JSON].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        // 3 and not 3.0: request numbers have to come back the way they were.
        case .number(let v): if v == v.rounded(), abs(v) < 1e15 { try c.encode(Int(v)) } else { try c.encode(v) }
        case .text(let v): try c.encode(v)
        case .list(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    subscript(_ key: String) -> JSON { if case .object(let o) = self { o[key] ?? .null } else { .null } }
    var text: String? { if case .text(let v) = self { v } else { nil } }
    var number: Double? { if case .number(let v) = self { v } else { nil } }
    var isTrue: Bool { self == .bool(true) }
    var list: [JSON] { if case .list(let v) = self { v } else { [] } }
    var object: [String: JSON] { if case .object(let v) = self { v } else { [:] } }

    var data: Data { (try? JSONEncoder().encode(self)) ?? Data("null".utf8) }
    var line: String { String(decoding: data, as: UTF8.self) }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    nonisolated init(stringLiteral v: String) { self = .text(v) }
    nonisolated init(booleanLiteral v: Bool) { self = .bool(v) }
    nonisolated init(integerLiteral v: Int) { self = .number(Double(v)) }
    nonisolated init(arrayLiteral v: JSON...) { self = .list(v) }
    nonisolated init(dictionaryLiteral v: (String, JSON)...) { self = .object(Dictionary(v) { $1 }) }
}
