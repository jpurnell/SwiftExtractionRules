/// A parsed JSON value that keeps the document's member order.
///
/// Objects are an array of ``Member`` values, not a dictionary: the language's semantics depend on document order
/// (for example "ties go to the earliest"), and a dictionary would discard it. Duplicate names are kept when the reader
/// is told to keep them; ``member(named:)`` then returns the last, which is what a browser's `JSON.parse` does.
public enum JSONValue: Sendable, Equatable {
    /// One member of an object.
    public struct Member: Sendable, Equatable {
        /// The member's name.
        public var name: String
        /// The member's value.
        public var value: JSONValue

        /// Creates a member.
        public init(name: String, value: JSONValue) {
            self.name = name
            self.value = value
        }
    }

    /// `null`.
    case null
    /// `true` or `false`.
    case bool(Bool)
    /// A number, kept as its literal text.
    case number(JSONNumber)
    /// A string.
    case string(String)
    /// An array, in document order.
    case array([JSONValue])
    /// An object, members in document order.
    case object([Member])

    /// The value of the last member called `name`, or `nil` if this is not an object or has no such member.
    ///
    /// Names are compared by their UTF-8 bytes, as JSON does, not by Swift's canonical equivalence: `"e\u{301}"` and
    /// `"\u{e9}"` are different names here.
    public func member(named name: String) -> JSONValue? {
        guard case .object(let members) = self else { return nil }
        return members.last { $0.name.utf8.elementsEqual(name.utf8) }?.value
    }
}

/// A JSON number, kept as the literal text of the document.
///
/// Keeping the text means no precision is lost to a premature conversion: `12345678901234567890` is still that
/// number. The text is at most ``maximumTextLength`` characters, so a number cannot be used to smuggle in a huge value.
public struct JSONNumber: Sendable, Equatable {
    /// The longest literal accepted, in characters.
    public static let maximumTextLength = 128

    /// The literal text, exactly as written.
    public let text: String

    /// Creates a number from RFC 8259 number text, or returns `nil` if the text is not a valid number literal or is
    /// longer than ``maximumTextLength``.
    public init?(text: String) {
        let bytes = Array(text.utf8)
        guard bytes.count <= Self.maximumTextLength, Self.isValid(bytes) else { return nil }
        self.text = text
    }

    /// Creates a number from text the reader has already validated.
    init(validated text: String) {
        self.text = text
    }

    /// The exact integer value, if the literal is an integer (no fraction, no exponent) within the range of `Int`.
    public var integer: Int? {
        guard !text.utf8.contains(where: { $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "e") || $0 == UInt8(ascii: "E") })
        else { return nil }
        return Int(text)
    }

    /// The nearest `Double`, or `nil` if it is not finite (an exponent too large to represent).
    public var double: Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// Whether `bytes` is exactly one RFC 8259 number: `-? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE] [+-]? [0-9]+)?`.
    static func isValid(_ bytes: [UInt8]) -> Bool {
        var index = 0
        func digits() -> Int {
            let start = index
            while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 { index += 1 }
            return index - start
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
        guard index < bytes.count else { return false }
        if bytes[index] == UInt8(ascii: "0") {
            index += 1
        } else {
            guard digits() > 0 else { return false }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            guard digits() > 0 else { return false }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            guard digits() > 0 else { return false }
        }
        return index == bytes.count
    }
}
