import Foundation
import Testing
@testable import SwiftExtractionRules

/// JSONTestSuite's `i_` files are ones RFC 8259 leaves to the implementation. These pin OUR policy for the ones that
/// matter, each with the reason.
@Suite("Implementation-defined JSON, our policy")
struct ImplementationDefinedTests {
    struct Policy: Sendable, CustomTestStringConvertible {
        let name: String
        let input: [UInt8]
        let accepted: Bool
        let reason: String
        var testDescription: String { name }
    }

    static let table: [Policy] = [
        Policy(name: "lone high surrogate escape", input: Array(#"["\uD800"]"#.utf8), accepted: false,
               reason: "A Swift String cannot hold a lone surrogate, so it cannot be represented faithfully."),
        Policy(name: "lone low surrogate escape", input: Array(#"["\uDC00"]"#.utf8), accepted: false,
               reason: "Same: no faithful String exists."),
        Policy(name: "high surrogate followed by non-surrogate escape", input: Array(#"["\uD800A"]"#.utf8), accepted: false,
               reason: "An unpaired high surrogate."),
        Policy(name: "reversed surrogate pair", input: Array(#"["\uDC00\uD800"]"#.utf8), accepted: false,
               reason: "Low before high is not a pair."),
        Policy(name: "valid surrogate pair", input: Array(#"["😀"]"#.utf8), accepted: true,
               reason: "A pair encodes U+1F600; RFC 8259 section 7."),
        Policy(name: "UTF-8 byte order mark", input: [0xEF, 0xBB, 0xBF] + Array("[]".utf8), accepted: false,
               reason: "RFC 8259 section 8.1: implementations MUST NOT add a BOM and MAY ignore one; we refuse so the signed bytes have one reading."),
        Policy(name: "UTF-16 byte order mark", input: [0xFF, 0xFE, 0x5B, 0x00, 0x5D, 0x00], accepted: false,
               reason: "Only UTF-8 is accepted."),
        Policy(name: "huge integer", input: Array("[123456789012345678901234567890]".utf8), accepted: true,
               reason: "Numbers are kept as text; no precision is lost, and `integer` is nil rather than wrong."),
        Policy(name: "huge exponent", input: Array("[1E400]".utf8), accepted: true,
               reason: "Valid grammar; the text is kept and `double` is nil because it is not finite."),
        Policy(name: "tiny exponent", input: Array("[1E-400]".utf8), accepted: true,
               reason: "Valid grammar; underflows toward zero, which is a finite double."),
        Policy(name: "negative zero", input: Array("[-0]".utf8), accepted: true, reason: "Valid grammar."),
        Policy(name: "invalid UTF-8 in a string", input: [0x5B, 0x22, 0xFF, 0x22, 0x5D], accepted: false,
               reason: "RFC 8259 requires UTF-8; a String cannot be built from invalid bytes without replacing them."),
        Policy(name: "overlong UTF-8 in a string", input: [0x5B, 0x22, 0xC0, 0xAF, 0x22, 0x5D], accepted: false,
               reason: "Overlong forms are invalid UTF-8."),
        Policy(name: "UTF-8 encoded surrogate in a string", input: [0x5B, 0x22, 0xED, 0xA0, 0x80, 0x22, 0x5D], accepted: false,
               reason: "Encoded surrogates are invalid UTF-8."),
        Policy(name: "non-character U+FFFF", input: Array("[\"".utf8) + [0xEF, 0xBF, 0xBF] + Array("\"]".utf8), accepted: true,
               reason: "A valid scalar value; RFC 8259 does not forbid noncharacters."),
        Policy(name: "escaped NUL", input: Array(#"["\u0000"]"#.utf8), accepted: true,
               reason: "Valid escape; a Swift String can hold U+0000."),
    ]

    @Test("Policy table", arguments: table)
    func policy(_ entry: Policy) {
        let result = attempt(Data(entry.input))
        var didAccept = false
        var failure: ExtractionFailure?
        switch result {
        case .success: didAccept = true
        case .failure(let reason): failure = reason
        }
        #expect(didAccept == entry.accepted, "\(entry.name): \(entry.reason)")
        if !entry.accepted { #expect(failure == .inputMalformed, "\(entry.name)") }
    }

    @Test("Number text keeps precision and reports what cannot be exact")
    func numberAccessors() throws {
        let value = try BoundedJSON.read(Data("[123456789012345678901234567890, 1E400, 9223372036854775807, 9223372036854775808, 1.0, -0, 42]".utf8))
        guard case .array(let items) = value else { Issue.record("not an array"); return }
        let numbers = items.compactMap { item -> JSONNumber? in
            if case .number(let number) = item { return number } else { return nil }
        }
        #expect(numbers.map(\.text) == ["123456789012345678901234567890", "1E400", "9223372036854775807",
                                        "9223372036854775808", "1.0", "-0", "42"])
        #expect(numbers.map(\.integer) == [nil, nil, Int.max, nil, nil, 0, 42])
        #expect(numbers[1].double == nil)
        #expect(numbers[4].double?.isEqual(to: 1.0) == true)
        #expect(numbers[0].double?.isEqual(to: 123456789012345678901234567890.0) == true)
    }
}
