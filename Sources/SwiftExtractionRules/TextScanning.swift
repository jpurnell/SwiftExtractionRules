import Foundation

/// The `stringAfterKey` scan: DECISION 8 of `WritingExtractionRules.md`.
///
/// A linear pass over the UTF-8 bytes. A candidate starts at each `"` that begins `"key"`; it succeeds if a colon and a
/// complete JSON string literal follow (white space is only space, tab, line feed and carriage return). The first
/// successful candidate wins; no string context is tracked. A failed candidate costs at most the string it began to
/// read, and a string that is read to its end succeeds, so the whole scan is linear in the text.
enum KeyScanner {
    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")
    private static let colon = UInt8(ascii: ":")

    /// The unescaped string literal that follows the first valid `"key":`, or `nil`.
    static func stringAfterKey(in text: String, key: [UInt8]) -> String? {
        var copy = text
        return copy.withUTF8 { bytes -> String? in
            var start = 0
            while start < bytes.count {
                if bytes[start] == quote, let found = candidate(at: start, in: bytes, key: key) { return found }
                start += 1
            }
            return nil
        }
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func candidate(at start: Int, in bytes: UnsafeBufferPointer<UInt8>, key: [UInt8]) -> String? {
        var position = start + 1
        guard position + key.count < bytes.count else { return nil }
        var index = 0
        while index < key.count {
            guard bytes[position + index] == key[index] else { return nil }
            index += 1
        }
        position += key.count
        guard bytes[position] == quote else { return nil }
        position += 1
        while position < bytes.count, isWhitespace(bytes[position]) { position += 1 }
        guard position < bytes.count, bytes[position] == colon else { return nil }
        position += 1
        while position < bytes.count, isWhitespace(bytes[position]) { position += 1 }
        guard position < bytes.count, bytes[position] == quote else { return nil }
        return literal(from: position + 1, in: bytes)
    }

    /// Reads a JSON string literal whose opening quote precedes `begin`. `nil` if it is not a complete, valid literal.
    private static func literal(from begin: Int, in bytes: UnsafeBufferPointer<UInt8>) -> String? {
        var output: [UInt8] = []
        var position = begin
        var run = begin
        while position < bytes.count {
            let byte = bytes[position]
            if byte == quote {
                output.append(contentsOf: bytes[run..<position])
                return String(decoding: output, as: UTF8.self)
            }
            if byte < 0x20 { return nil }
            if byte == backslash {
                output.append(contentsOf: bytes[run..<position])
                position += 1
                guard position < bytes.count, escape(at: &position, in: bytes, into: &output) else { return nil }
                run = position
            } else {
                position += 1
            }
        }
        return nil
    }

    /// Decodes the escape whose letter is at `position`, appends its UTF-8 and leaves `position` just past it.
    private static func escape(at position: inout Int, in bytes: UnsafeBufferPointer<UInt8>, into output: inout [UInt8]) -> Bool {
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
            guard let unit = hex4(at: &position, in: bytes) else { return false }
            var scalar = unit
            if unit >= 0xD800, unit <= 0xDBFF {
                guard position + 1 < bytes.count, bytes[position] == backslash, bytes[position + 1] == UInt8(ascii: "u") else { return false }
                position += 2
                guard let low = hex4(at: &position, in: bytes), low >= 0xDC00, low <= 0xDFFF else { return false }
                scalar = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
            } else if unit >= 0xDC00, unit <= 0xDFFF {
                return false
            }
            guard let value = Unicode.Scalar(scalar) else { return false }
            output.append(contentsOf: Array(String(Character(value)).utf8))
        default:
            return false
        }
        return true
    }

    private static func hex4(at position: inout Int, in bytes: UnsafeBufferPointer<UInt8>) -> UInt32? {
        guard position + 4 <= bytes.count else { return nil }
        var value: UInt32 = 0
        for offset in 0..<4 {
            let byte = bytes[position + offset]
            let digit: UInt32
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt32(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt32(byte - UInt8(ascii: "a")) + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt32(byte - UInt8(ascii: "A")) + 10
            default: return nil
            }
            value = value << 4 | digit
        }
        position += 4
        return value
    }
}

/// The acceptable-URL rule of `asURL`: DECISION 3 of `WritingExtractionRules.md`.
enum URLCheck {
    /// The URL if `text` is an acceptable `https` URL: 1 to `maxBytes` printable ASCII bytes, the scheme `https://` in any
    /// case, a non-empty authority that does not begin with `:` and holds no `@`, every `%` followed by two hexadecimal
    /// digits, and accepted by Foundation's `URL(string:)`.
    static func acceptable(_ text: String, maxBytes: Int) -> URL? {
        var copy = text
        let shapeOK = copy.withUTF8 { bytes -> Bool in
            guard bytes.count >= 1, bytes.count <= maxBytes else { return false }
            for byte in bytes where byte < 0x21 || byte > 0x7E { return false }
            let scheme = Array("https://".utf8)
            guard bytes.count > scheme.count else { return false }
            for index in 0..<scheme.count where lowercased(bytes[index]) != scheme[index] { return false }
            var authorityEnd = scheme.count
            while authorityEnd < bytes.count {
                let byte = bytes[authorityEnd]
                if byte == UInt8(ascii: "/") || byte == UInt8(ascii: "?") || byte == UInt8(ascii: "#") { break }
                if byte == UInt8(ascii: "@") { return false }
                authorityEnd += 1
            }
            guard authorityEnd > scheme.count, bytes[scheme.count] != UInt8(ascii: ":") else { return false }
            var index = 0
            while index < bytes.count {
                if bytes[index] == UInt8(ascii: "%") {
                    guard index + 2 < bytes.count, isHex(bytes[index + 1]), isHex(bytes[index + 2]) else { return false }
                    index += 2
                }
                index += 1
            }
            return true
        }
        guard shapeOK else { return nil }
        return URL(string: text)
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") ? byte + 32 : byte
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
            || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "f"))
            || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "F"))
    }
}
