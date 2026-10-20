import Foundation

/// A loosely-typed JSON value. Nightscout-style APIs return documents whose
/// fields vary by uploader (Trio, Loop, AAPS...), so we decode everything
/// tolerantly and pick out the fields we need.
enum JSONValue: Decodable, Sendable {
    case number(Double)
    case string(String)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return String(n)
        default: return nil
        }
    }

    var array: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// If this is an array, its first element; otherwise self.
    var firstOrSelf: JSONValue {
        if case .array(let a) = self, let first = a.first { return first }
        return self
    }
}

enum DateParsing {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Accepts epoch milliseconds (number or numeric string) or an ISO 8601 string.
    static func date(from value: JSONValue?) -> Date? {
        guard let value else { return nil }
        if case .number(let ms) = value { return Date(timeIntervalSince1970: ms / 1000) }
        guard let s = value.string else { return nil }
        if let ms = Double(s), ms > 1_000_000_000_000 { return Date(timeIntervalSince1970: ms / 1000) }
        return isoFractional.date(from: s) ?? iso.date(from: s)
    }
}
