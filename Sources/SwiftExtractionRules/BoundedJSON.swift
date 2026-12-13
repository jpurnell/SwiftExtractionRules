import Foundation

/// What to do when an object repeats a member name.
///
/// Names are compared by their UTF-8 bytes after unescaping, as RFC 8259 compares them.
public enum DuplicatePolicy: Sendable, Equatable {
    /// Keep every member in document order; ``JSONValue/member(named:)`` returns the last. This is what a browser's
    /// `JSON.parse` does, and it is the right policy for platform data.
    case lastWins
    /// Refuse the document as ``ExtractionFailure/inputMalformed``. The right policy for rules, where a repeated name
    /// is an authoring error that must not be resolved silently.
    case reject
}

/// A strict, bounded RFC 8259 JSON reader.
///
/// Strict means the grammar of RFC 8259 and nothing more: no comments, no trailing commas, no leading zeros, no `NaN`
/// or `Infinity`, whitespace only space, tab, line feed and carriage return, strings that are valid UTF-8 (no
/// overlong forms, no encoded surrogates, nothing above U+10FFFF) with the standard escapes, `\u` surrogate escapes
/// only in valid pairs, and no byte order mark. Any JSON value is allowed at the top level.
///
/// Bounded means every limit comes from the consumer's ``ExtractionLimits``. A document over a limit is refused as
/// ``ExtractionFailure/inputTooLarge``: the byte length (checked before any byte is read), the nesting depth
/// (``ExtractionLimits/jsonDepth``, clamped to 512), the number of values (``ExtractionLimits/jsonNodes``, counting
/// every value including containers; member names are not counted), the length of one string or member name in
/// decoded UTF-8 bytes (a string value by ``ExtractionLimits/inputStringBytes``, a member name by
/// ``ExtractionLimits/stringBytes``), and the length of one number literal
/// (``JSONNumber/maximumTextLength``). The proposal's failure vocabulary has no separate depth or node case, so these
/// all map to `inputTooLarge`; a document that is not JSON at all is ``ExtractionFailure/inputMalformed``.
///
/// The reader is iterative (an explicit stack, bounded by the depth limit), runs in time linear in the input, and
/// does not crash on any byte sequence.
public enum BoundedJSON {
    /// Reads one JSON document.
    ///
    /// - Parameters:
    ///   - data: The document, in UTF-8.
    ///   - limits: The consumer's limits.
    ///   - duplicates: What to do with a repeated member name.
    /// - Returns: The parsed value, with object members in document order.
    /// - Throws: ``ExtractionFailure/inputTooLarge`` if a limit is exceeded, ``ExtractionFailure/inputMalformed`` if
    ///   the document is not strict RFC 8259 JSON (or repeats a name under ``DuplicatePolicy/reject``).
    public static func read(
        _ data: Data,
        limits: ExtractionLimits = .standard,
        duplicates: DuplicatePolicy = .lastWins
    ) throws(ExtractionFailure) -> JSONValue {
        guard data.count <= limits.inputBytes else { throw .inputTooLarge }
        var reader = Reader(
            bytes: [UInt8](data),
            maxDepth: limits.effectiveJSONDepth,
            maxNodes: limits.jsonNodes,
            maxString: limits.effectiveInputStringBytes,
            maxName: limits.stringBytes,
            duplicates: duplicates
        )
        return try reader.readDocument()
    }
}

/// The reader's state. One instance reads one document.
private struct Reader {
    /// The kind of an open container.
    enum Kind {
        case array
        case object
    }

    let bytes: [UInt8]
    let maxDepth: Int
    let maxNodes: Int
    let maxString: Int
    let maxName: Int
    let duplicates: DuplicatePolicy
    var position = 0
    var nodes = 0
    /// Open containers, outermost first. Their contents live in the parallel stacks below, which are mutated in place:
    /// an enum payload would be copied on every append, making large containers quadratic.
    var stack: [Kind] = []
    var arrays: [[JSONValue]] = []
    var objects: [[JSONValue.Member]] = []
    var pendingNames: [String] = []
    var pendingKeys: [[UInt8]] = []
    var seenKeys: [Set<[UInt8]>] = []
    /// The raw UTF-8 of the member name last read, kept only when duplicates are rejected.
    var lastNameBytes: [UInt8] = []

    init(bytes: [UInt8], maxDepth: Int, maxNodes: Int, maxString: Int, maxName: Int, duplicates: DuplicatePolicy) {
        self.bytes = bytes
        self.maxDepth = maxDepth
        self.maxNodes = maxNodes
        self.maxString = maxString
        self.maxName = maxName
        self.duplicates = duplicates
    }

    // MARK: Driver

    mutating func readDocument() throws(ExtractionFailure) -> JSONValue {
        skipWhitespace()
        var completed = try beginValue()
        var document: JSONValue?
        while document == nil {
            // `completed` is nil when a container was opened and a value is now expected; otherwise a value finished
            // and must be attached to the innermost open container, closing containers as they fill.
            guard var value = completed else {
                completed = try beginValue()
                continue
            }
            var attaching = true
            while attaching {
                guard let kind = stack.last else {
                    skipWhitespace()
                    guard position == bytes.count else { throw .inputMalformed }
                    document = value
                    break
                }
                switch kind {
                case .array:
                    arrays[arrays.count - 1].append(value)
                case .object:
                    if duplicates == .reject {
                        guard seenKeys[seenKeys.count - 1].insert(pendingKeys[pendingKeys.count - 1]).inserted
                        else { throw .inputMalformed }
                    }
                    objects[objects.count - 1].append(
                        JSONValue.Member(name: pendingNames[pendingNames.count - 1], value: value))
                }
                skipWhitespace()
                guard position < bytes.count else { throw .inputMalformed }
                let byte = bytes[position]
                position += 1
                switch (kind, byte) {
                case (.array, Self.comma):
                    skipWhitespace()
                    completed = nil
                    attaching = false
                case (.object, Self.comma):
                    skipWhitespace()
                    let next = try readMemberName()
                    pendingNames[pendingNames.count - 1] = next.name
                    pendingKeys[pendingKeys.count - 1] = next.key
                    completed = nil
                    attaching = false
                case (.array, Self.closeBracket):
                    stack.removeLast()
                    value = .array(arrays.removeLast())
                case (.object, Self.closeBrace):
                    stack.removeLast()
                    pendingNames.removeLast()
                    pendingKeys.removeLast()
                    seenKeys.removeLast()
                    value = .object(objects.removeLast())
                default:
                    throw .inputMalformed
                }
            }
        }
        return document ?? .null
    }

    /// Starts reading a value at `position`. Returns the finished value for a scalar or an empty container, or `nil`
    /// after opening a non-empty container (its first member or element is then due).
    mutating func beginValue() throws(ExtractionFailure) -> JSONValue? {
        guard position < bytes.count else { throw .inputMalformed }
        nodes += 1
        guard nodes <= maxNodes else { throw .inputTooLarge }
        let byte = bytes[position]
        switch byte {
        case Self.openBracket:
            guard stack.count < maxDepth else { throw .inputTooLarge }
            position += 1
            skipWhitespace()
            if position < bytes.count, bytes[position] == Self.closeBracket {
                position += 1
                return .array([])
            }
            stack.append(.array)
            arrays.append([])
            return nil
        case Self.openBrace:
            guard stack.count < maxDepth else { throw .inputTooLarge }
            position += 1
            skipWhitespace()
            if position < bytes.count, bytes[position] == Self.closeBrace {
                position += 1
                return .object([])
            }
            let next = try readMemberName()
            stack.append(.object)
            objects.append([])
            pendingNames.append(next.name)
            pendingKeys.append(next.key)
            seenKeys.append([])
            return nil
        case Self.quote:
            return .string(try readString(limit: maxString))
        case UInt8(ascii: "t"):
            try expectLiteral("true")
            return .bool(true)
        case UInt8(ascii: "f"):
            try expectLiteral("false")
            return .bool(false)
        case UInt8(ascii: "n"):
            try expectLiteral("null")
            return .null
        case Self.minus, Self.zero...Self.nine:
            return .number(try readNumber())
        default:
            throw .inputMalformed
        }
    }

    // MARK: Tokens

    mutating func skipWhitespace() {
        while position < bytes.count {
            let byte = bytes[position]
            guard byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D else { return }
            position += 1
        }
    }

    mutating func expectLiteral(_ word: StaticString) throws(ExtractionFailure) {
        let count = word.utf8CodeUnitCount
        guard position + count <= bytes.count else { throw .inputMalformed }
        var index = 0
        while index < count {
            guard bytes[position + index] == word.utf8Start[index] else { throw .inputMalformed }
            index += 1
        }
        position += count
    }

    /// Reads `"name"` then `:`, leaving `position` at the member's value.
    mutating func readMemberName() throws(ExtractionFailure) -> (name: String, key: [UInt8]) {
        guard position < bytes.count, bytes[position] == Self.quote else { throw .inputMalformed }
        let name = try readString(limit: maxName)
        let key = lastNameBytes
        skipWhitespace()
        guard position < bytes.count, bytes[position] == Self.colon else { throw .inputMalformed }
        position += 1
        skipWhitespace()
        return (name, key)
    }

    mutating func readNumber() throws(ExtractionFailure) -> JSONNumber {
        let start = position
        func isDigit(_ index: Int) -> Bool {
            index < bytes.count && bytes[index] >= Self.zero && bytes[index] <= Self.nine
        }
        var index = position
        if bytes[index] == Self.minus { index += 1 }
        guard index < bytes.count else { throw .inputMalformed }
        if bytes[index] == Self.zero {
            index += 1
        } else {
            guard isDigit(index) else { throw .inputMalformed }
            while isDigit(index) {
                index += 1
                guard index - start <= JSONNumber.maximumTextLength else { throw .inputTooLarge }
            }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            guard isDigit(index) else { throw .inputMalformed }
            while isDigit(index) {
                index += 1
                guard index - start <= JSONNumber.maximumTextLength else { throw .inputTooLarge }
            }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            index += 1
            if index < bytes.count, bytes[index] == Self.plus || bytes[index] == Self.minus { index += 1 }
            guard isDigit(index) else { throw .inputMalformed }
            while isDigit(index) {
                index += 1
                guard index - start <= JSONNumber.maximumTextLength else { throw .inputTooLarge }
            }
        }
        guard index - start <= JSONNumber.maximumTextLength else { throw .inputTooLarge }
        position = index
        return JSONNumber(validated: String(decoding: bytes[start..<index], as: UTF8.self))
    }

    // MARK: Strings

    /// Reads a string starting at the opening quote. Validates UTF-8 and escapes; output is bounded by `limit`.
    mutating func readString(limit: Int) throws(ExtractionFailure) -> String {
        position += 1   // opening quote
        var output: [UInt8] = []
        var runStart = position
        var closed = false
        while !closed {
            guard position < bytes.count else { throw .inputMalformed }
            let byte = bytes[position]
            if byte == Self.quote {
                output.append(contentsOf: bytes[runStart..<position])
                position += 1
                closed = true
                continue
            }
            if byte < 0x20 { throw .inputMalformed }
            if byte == Self.backslash {
                output.append(contentsOf: bytes[runStart..<position])
                position += 1
                try readEscape(into: &output)
                runStart = position
            } else if byte < 0x80 {
                position += 1
            } else {
                try validateMultibyte()
            }
            guard output.count + (position - runStart) <= limit else { throw .inputTooLarge }
        }
        guard output.count <= limit else { throw .inputTooLarge }
        if duplicates == .reject { lastNameBytes = output }
        return String(decoding: output, as: UTF8.self)
    }

    /// Validates one multi-byte UTF-8 scalar at `position` (Unicode Table 3-7) and advances past it.
    mutating func validateMultibyte() throws(ExtractionFailure) {
        let lead = bytes[position]
        let length: Int
        var low: UInt8 = 0x80
        var high: UInt8 = 0xBF
        switch lead {
        case 0xC2...0xDF: length = 2
        case 0xE0: length = 3; low = 0xA0
        case 0xE1...0xEC, 0xEE...0xEF: length = 3
        case 0xED: length = 3; high = 0x9F
        case 0xF0: length = 4; low = 0x90
        case 0xF1...0xF3: length = 4
        case 0xF4: length = 4; high = 0x8F
        default: throw .inputMalformed
        }
        guard position + length <= bytes.count else { throw .inputMalformed }
        let second = bytes[position + 1]
        guard second >= low, second <= high else { throw .inputMalformed }
        var index = 2
        while index < length {
            let continuation = bytes[position + index]
            guard continuation >= 0x80, continuation <= 0xBF else { throw .inputMalformed }
            index += 1
        }
        position += length
    }

    /// Reads the escape after a backslash (`position` is on the escape letter) and appends its UTF-8.
    mutating func readEscape(into output: inout [UInt8]) throws(ExtractionFailure) {
        guard position < bytes.count else { throw .inputMalformed }
        let letter = bytes[position]
        position += 1
        switch letter {
        case UInt8(ascii: "\""): output.append(0x22)
        case UInt8(ascii: "\\"): output.append(0x5C)
        case UInt8(ascii: "/"): output.append(0x2F)
        case UInt8(ascii: "b"): output.append(0x08)
        case UInt8(ascii: "f"): output.append(0x0C)
        case UInt8(ascii: "n"): output.append(0x0A)
        case UInt8(ascii: "r"): output.append(0x0D)
        case UInt8(ascii: "t"): output.append(0x09)
        case UInt8(ascii: "u"):
            let unit = try readHex4()
            var scalarValue = unit
            if unit >= 0xD800, unit <= 0xDBFF {
                guard position + 1 < bytes.count, bytes[position] == Self.backslash, bytes[position + 1] == UInt8(ascii: "u")
                else { throw .inputMalformed }
                position += 2
                let low = try readHex4()
                guard low >= 0xDC00, low <= 0xDFFF else { throw .inputMalformed }
                scalarValue = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
            } else if unit >= 0xDC00, unit <= 0xDFFF {
                throw .inputMalformed   // a lone low surrogate: a Swift String cannot hold one
            }
            appendUTF8(scalarValue, to: &output)
        default:
            throw .inputMalformed
        }
    }

    mutating func readHex4() throws(ExtractionFailure) -> UInt32 {
        guard position + 4 <= bytes.count else { throw .inputMalformed }
        var value: UInt32 = 0
        for offset in 0..<4 {
            let byte = bytes[position + offset]
            let digit: UInt32
            switch byte {
            case Self.zero...Self.nine: digit = UInt32(byte - Self.zero)
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt32(byte - UInt8(ascii: "a")) + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt32(byte - UInt8(ascii: "A")) + 10
            default: throw .inputMalformed
            }
            value = value << 4 | digit
        }
        position += 4
        return value
    }

    func appendUTF8(_ scalar: UInt32, to output: inout [UInt8]) {
        switch scalar {
        case 0..<0x80:
            output.append(UInt8(scalar))
        case 0x80..<0x800:
            output.append(UInt8(0xC0 | (scalar >> 6)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
        case 0x800..<0x10000:
            output.append(UInt8(0xE0 | (scalar >> 12)))
            output.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
        default:
            output.append(UInt8(0xF0 | (scalar >> 18)))
            output.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
            output.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
        }
    }

    // MARK: Byte constants

    static let quote = UInt8(ascii: "\"")
    static let backslash = UInt8(ascii: "\\")
    static let comma = UInt8(ascii: ",")
    static let colon = UInt8(ascii: ":")
    static let openBracket = UInt8(ascii: "[")
    static let closeBracket = UInt8(ascii: "]")
    static let openBrace = UInt8(ascii: "{")
    static let closeBrace = UInt8(ascii: "}")
    static let minus = UInt8(ascii: "-")
    static let plus = UInt8(ascii: "+")
    static let zero = UInt8(ascii: "0")
    static let nine = UInt8(ascii: "9")
}
