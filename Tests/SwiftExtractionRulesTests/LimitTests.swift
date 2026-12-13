import Foundation
import Testing
@testable import SwiftExtractionRules

/// Each limit is tested at exactly the limit (passes) and one past it (refused as `inputTooLarge`).
@Suite("Limits at the boundary")
struct LimitTests {
    @Test("byte limit: exactly at the limit passes, one over is refused")
    func byteLimit() {
        var limits = ExtractionLimits()
        limits.inputBytes = 7
        #expect(throws: Never.self) { try attempt("[1,2,3]", limits: limits).get() }     // 7 bytes
        #expect(attempt("[1,2,3 ]", limits: limits) == .failure(.inputTooLarge))          // 8 bytes
    }

    @Test("byte limit is checked before reading: an oversized invalid document is tooLarge, not malformed")
    func byteLimitComesFirst() {
        var limits = ExtractionLimits()
        limits.inputBytes = 4
        #expect(attempt("not json at all", limits: limits) == .failure(.inputTooLarge))
    }

    @Test("depth limit: nesting equal to the limit passes, one deeper is refused")
    func depthLimit() {
        var limits = ExtractionLimits()
        limits.jsonDepth = 5
        #expect(throws: Never.self) { try attempt(String(repeating: "[", count: 5) + String(repeating: "]", count: 5), limits: limits).get() }
        #expect(attempt(String(repeating: "[", count: 6) + String(repeating: "]", count: 6), limits: limits) == .failure(.inputTooLarge))
        // Objects count the same way.
        let objects = String(repeating: #"{"a":"#, count: 5) + "1" + String(repeating: "}", count: 5)
        #expect(throws: Never.self) { try attempt(objects, limits: limits).get() }
        let tooMany = String(repeating: #"{"a":"#, count: 6) + "1" + String(repeating: "}", count: 6)
        #expect(attempt(tooMany, limits: limits) == .failure(.inputTooLarge))
    }

    @Test("an unterminated over-deep document is refused for depth without reading to the end")
    func depthIsCheckedWhileDescending() {
        var limits = ExtractionLimits()
        limits.jsonDepth = 3
        #expect(attempt("[[[[", limits: limits) == .failure(.inputTooLarge))
    }

    @Test("the default depth limit is 64")
    func defaultDepth() {
        #expect(throws: Never.self) { try attempt(String(repeating: "[", count: 64) + String(repeating: "]", count: 64)).get() }
        #expect(attempt(String(repeating: "[", count: 65) + String(repeating: "]", count: 65)) == .failure(.inputTooLarge))
    }

    @Test("a configured depth above the ceiling is clamped to 512")
    func depthCeiling() {
        var limits = ExtractionLimits()
        limits.jsonDepth = 1_000_000
        limits.inputBytes = 4 << 20
        #expect(ExtractionLimits.jsonDepthCeiling == 512)
        #expect(throws: Never.self) { try attempt(String(repeating: "[", count: 512) + String(repeating: "]", count: 512), limits: limits).get() }
        #expect(attempt(String(repeating: "[", count: 513) + String(repeating: "]", count: 513), limits: limits) == .failure(.inputTooLarge))
        limits.jsonDepth = -3
        #expect(attempt("[]", limits: limits) == .failure(.inputTooLarge))   // negative clamps to 0: no container fits
        #expect(throws: Never.self) { try attempt("1", limits: limits).get() }
    }

    @Test("node limit: every value counts, containers included; at the limit passes, one over is refused")
    func nodeLimit() {
        var limits = ExtractionLimits()
        limits.jsonNodes = 4
        #expect(throws: Never.self) { try attempt("[1,2,3]", limits: limits).get() }       // array + 3 = 4
        #expect(attempt("[1,2,3,4]", limits: limits) == .failure(.inputTooLarge))          // 5
        // object + 1 + array + 2 + 3 = 5 values: one over.
        #expect(attempt(#"{"a":1,"b":[2,3]}"#, limits: limits) == .failure(.inputTooLarge))
        limits.jsonNodes = 5
        #expect(throws: Never.self) { try attempt(#"{"a":1,"b":[2,3]}"#, limits: limits).get() }
        #expect(throws: Never.self) { try attempt("7", limits: ExtractionLimits.withNodes(1)).get() }
        #expect(attempt("[7]", limits: ExtractionLimits.withNodes(1)) == .failure(.inputTooLarge))
    }

    @Test("string limit: a string value of exactly inputStringBytes bytes passes, one more is refused, counted after unescaping; names use stringBytes")
    func stringLimit() {
        var limits = ExtractionLimits()
        limits.stringBytes = 6
        limits.inputStringBytes = 6
        #expect(throws: Never.self) { try attempt(#""abcdef""#, limits: limits).get() }
        #expect(attempt(#""abcdefg""#, limits: limits) == .failure(.inputTooLarge))
        // Decoded length, not source length: 6 escapes of one byte each.
        #expect(throws: Never.self) { try attempt(#""\n\n\n\n\n\n""#, limits: limits).get() }
        // A 3-byte scalar written raw twice is exactly 6 bytes; a third is not.
        #expect(throws: Never.self) { try attempt("\"\u{20AC}\u{20AC}\"", limits: limits).get() }
        #expect(attempt("\"\u{20AC}\u{20AC}\u{20AC}\"", limits: limits) == .failure(.inputTooLarge))
        // Member names are strings too.
        #expect(attempt(#"{"abcdefg":1}"#, limits: limits) == .failure(.inputTooLarge))
        #expect(throws: Never.self) { try attempt(#"{"abcdef":1}"#, limits: limits).get() }
    }

    @Test("number text cap: 128 characters pass, 129 are refused")
    func numberTextCap() {
        let at = String(repeating: "1", count: 128)
        let over = String(repeating: "1", count: 129)
        #expect(attempt(at) == .success(.number(JSONNumber(validated: at))))
        #expect(attempt(over) == .failure(.inputTooLarge))
        #expect(attempt("[" + over + "]") == .failure(.inputTooLarge))
        #expect(JSONNumber(text: at)?.text == at)
        #expect(JSONNumber(text: over) == nil)
        // The cap counts the sign, fraction and exponent too.
        let mixed = "-" + String(repeating: "1", count: 60) + "." + String(repeating: "2", count: 63) + "e+" + "10"
        #expect(mixed.count == 129)
        #expect(attempt(mixed) == .failure(.inputTooLarge))
        #expect(throws: Never.self) { try attempt(String(mixed.dropFirst())).get() }
    }

    @Test("JSONNumber(text:) accepts only RFC 8259 number literals")
    func numberValidation() {
        for good in ["0", "-0", "1", "-12", "1.5", "0.0", "1e5", "1E+5", "1e-5", "10.25e3"] {
            #expect(JSONNumber(text: good)?.text == good, "\(good)")
        }
        for bad in ["", "-", "01", "1.", ".5", "+1", "1e", "1e+", "0x10", "NaN", "Infinity", "1 ", " 1", "--1", "1.2.3"] {
            #expect(JSONNumber(text: bad) == nil, "\(bad)")
        }
    }
}

extension ExtractionLimits {
    static func withNodes(_ count: Int) -> ExtractionLimits {
        var limits = ExtractionLimits()
        limits.jsonNodes = count
        return limits
    }
}
