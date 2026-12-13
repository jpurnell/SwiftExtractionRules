/// A coding key for any member name.
private struct DynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// The depth past which decoding a ``JSONValue`` through a `Decoder` stops: Foundation's own decoders stop at 512, and
/// this is the same ceiling, so a value of any decoder's making cannot recurse past it.
private let decodingDepthCeiling = ExtractionLimits.jsonDepthCeiling

/// Decoding any JSON value through a dynamic container, so a `JSONDecoder` can hand a program's JSON to the one strict
/// decoding function that the byte route also uses.
///
/// Through a `Decoder` the document has already been parsed by the decoder, which keeps only one of a repeated member
/// name (its choice, not ours) and does not preserve member order. Object members are therefore returned **sorted by name** (UTF-8
/// byte order) so the result is deterministic, and a repeated name can no longer be detected: use
/// ``BoundedJSON/read(_:limits:duplicates:)`` with ``DuplicatePolicy/reject`` (as `Program(parsing:limits:)` does)
/// where that matters.
extension JSONValue: Codable {
    /// Decodes any JSON value.
    ///
    /// Numbers are read as an integer if the decoder offers one, otherwise as a double and written back in shortest
    /// round-trip form; a number the decoder cannot represent is refused by the decoder before it reaches this code.
    public init(from decoder: any Decoder) throws {
        self = try Self.decode(from: decoder, depth: 0)
    }

    private static func decode(from decoder: any Decoder, depth: Int) throws -> JSONValue {
        guard depth <= decodingDepthCeiling else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "nesting is too deep"))
        }
        if let keyed = try probe({ try decoder.container(keyedBy: DynamicKey.self) }) {
            var members: [Member] = []
            for key in keyed.allKeys {
                members.append(Member(name: key.stringValue, value: try decode(from: try keyed.superDecoder(forKey: key), depth: depth + 1)))
            }
            members.sort { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
            return .object(members)
        }
        if var unkeyed = try probe({ try decoder.unkeyedContainer() }) {
            var items: [JSONValue] = []
            while !unkeyed.isAtEnd {
                items.append(try decode(from: try unkeyed.superDecoder(), depth: depth + 1))
            }
            return .array(items)
        }
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { return .null }
        if let text = try probe({ try single.decode(String.self) }) { return .string(text) }
        if let flag = try probe({ try single.decode(Bool.self) }) { return .bool(flag) }
        if let integer = try probe({ try single.decode(Int.self) }, alsoCatching: true) {
            return .number(JSONNumber(validated: String(integer)))
        }
        let double = try single.decode(Double.self)
        guard let number = JSONNumber(text: "\(double)") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "number is out of range"))
        }
        return .number(number)
    }

    /// Runs `body`; a type mismatch or a `null` where a container was asked for (the value is some other kind) is `nil`, anything else is rethrown. With
    /// `alsoCatching`, any failure is `nil` too: a number that is not an `Int` (a fraction, or too large) fails in ways a
    /// decoder is free to report as it likes, and the `Double` attempt that follows reports a real failure.
    private static func probe<T>(_ body: () throws -> T, alsoCatching: Bool = false) throws -> T? {
        do {
            return try body()
        } catch {
            if let decoding = error as? DecodingError {
                switch decoding {
                case .typeMismatch, .valueNotFound: return nil
                default: break
                }
            }
            if alsoCatching { return nil }
            throw error
        }
    }

    /// Encodes the value as the JSON it is.
    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let flag):
            var container = encoder.singleValueContainer()
            try container.encode(flag)
        case .number(let number):
            var container = encoder.singleValueContainer()
            if let integer = number.integer {
                try container.encode(integer)
            } else if let double = number.double {
                try container.encode(double)
            } else {
                throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath, debugDescription: "number out of range"))
            }
        case .string(let text):
            var container = encoder.singleValueContainer()
            try container.encode(text)
        case .array(let items):
            var container = encoder.unkeyedContainer()
            for item in items { try container.encode(item) }
        case .object(let members):
            var container = encoder.container(keyedBy: DynamicKey.self)
            for member in members { try container.encode(member.value, forKey: DynamicKey(member.name)) }
        }
    }
}
