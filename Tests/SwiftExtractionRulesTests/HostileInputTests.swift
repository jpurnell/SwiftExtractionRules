import Foundation
import Testing
@testable import SwiftExtractionRules

extension HeavyTests {
/// Hostile inputs. Each asserts a wall-clock bound (generous for a debug build, stated per test) and, by finishing at
/// all, that nothing crashes or recurses without bound.
@Suite("Hostile inputs", .serialized)
struct HostileInputTests {
    /// Runs `body`, returning its value and the seconds it took.
    func timed<T>(_ body: () -> T) -> (T, Double) {
        let clock = ContinuousClock()
        let start = clock.now
        let value = body()
        let elapsed = start.duration(to: clock.now)
        return (value, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    @Test("100,000-deep nesting is refused as too large within 2 s, even with a raised depth limit")
    func deepNesting() {
        let text = String(repeating: "[", count: 100_000)
        var raised = ExtractionLimits()
        raised.jsonDepth = 1_000_000
        for limits in [ExtractionLimits.standard, raised] {
            let (result, seconds) = timed { attempt(text, limits: limits) }
            #expect(result == .failure(.inputTooLarge))
            #expect(seconds < 2)
        }
        let closed = text + String(repeating: "]", count: 100_000)
        let (result, seconds) = timed { attempt(closed, limits: raised) }
        #expect(result == .failure(.inputTooLarge))
        #expect(seconds < 2)
    }

    @Test("an array of 1,000,000 small integers: parsed with raised limits in under 20 s, refused at default limits")
    func millionIntegers() throws {
        var text = "["
        text.reserveCapacity(2_000_000)
        for index in 0..<1_000_000 { text += index == 0 ? "1" : ",1" }
        text += "]"
        var raised = ExtractionLimits()
        raised.jsonNodes = 2_000_000
        let (result, seconds) = timed { attempt(text, limits: raised) }
        guard case .success(.array(let items)) = result else { Issue.record("expected an array, got \(result)"); return }
        #expect(items.count == 1_000_000)
        #expect(seconds < 20)
        let (refused, refusedSeconds) = timed { attempt(text) }
        #expect(refused == .failure(.inputTooLarge))   // 1,000,001 nodes > 500,000
        #expect(refusedSeconds < 5)
    }

    @Test("an object with 100,000 members is parsed in under 10 s, and `reject` finds a duplicate in it")
    func manyMembers() throws {
        var text = "{"
        for index in 0..<100_000 { text += (index == 0 ? "" : ",") + "\"k\(index)\":\(index)" }
        let unique = text + "}"
        let (result, seconds) = timed { attempt(unique, duplicates: .reject) }
        guard case .success(.object(let members)) = result else { Issue.record("expected an object, got \(result)"); return }
        #expect(members.count == 100_000)
        #expect(seconds < 10)
        let duplicate = text + ",\"k99999\":0}"
        let (rejected, rejectedSeconds) = timed { attempt(duplicate, duplicates: .reject) }
        #expect(rejected == .failure(.inputMalformed))
        #expect(rejectedSeconds < 10)
        // And with last-wins the last of the duplicates is the one found.
        guard case .success(let kept) = attempt(duplicate) else { Issue.record("lastWins refused"); return }
        #expect(kept.member(named: "k99999") == .number(JSONNumber(validated: "0")))
    }

    @Test("an 8 MiB string is read in under 5 s with a raised string limit, and refused by default")
    func hugeString() {
        let text = "\"" + String(repeating: "a", count: (8 << 20) - 2) + "\""
        var raised = ExtractionLimits()
        raised.inputStringBytes = 8 << 20
        let (result, seconds) = timed { attempt(text, limits: raised) }
        guard case .success(.string(let string)) = result else { Issue.record("expected a string"); return }
        #expect(string.utf8.count == (8 << 20) - 2)
        #expect(seconds < 5)
        let (refused, refusedSeconds) = timed { attempt(text) }
        #expect(refused == .failure(.inputTooLarge))
        #expect(refusedSeconds < 5)
    }

    @Test("a long run of escapes is linear: 1 MiB of \\n escapes in under 5 s")
    func manyEscapes() {
        let text = "\"" + String(repeating: "\\n", count: 512 << 10) + "\""
        var raised = ExtractionLimits()
        raised.inputStringBytes = 1 << 20
        let (result, seconds) = timed { attempt(text, limits: raised) }
        guard case .success(.string(let string)) = result else { Issue.record("expected a string"); return }
        #expect(string.utf8.count == 512 << 10)
        #expect(seconds < 5)
    }

    @Test("invalid UTF-8 in every position of a string is refused, never a crash")
    func invalidUTF8() {
        let invalid: [[UInt8]] = [
            [0x80], [0xBF], [0xC0, 0x80], [0xC1, 0xBF], [0xC2], [0xE0, 0x80, 0x80], [0xE0, 0x9F, 0xBF],
            [0xED, 0xA0, 0x80], [0xED, 0xBF, 0xBF], [0xF0, 0x80, 0x80, 0x80], [0xF0, 0x8F, 0xBF, 0xBF],
            [0xF4, 0x90, 0x80, 0x80], [0xF5, 0x80, 0x80, 0x80], [0xF8, 0x88, 0x80, 0x80, 0x80], [0xFE], [0xFF],
            [0xE2, 0x82], [0xF0, 0x9F, 0x98],
        ]
        for sequence in invalid {
            let document = Data([0x22] + sequence + [0x22])
            #expect(attempt(document) == .failure(.inputMalformed), "\(sequence)")
            let truncated = Data([0x22] + sequence)
            #expect(attempt(truncated) == .failure(.inputMalformed), "\(sequence) unterminated")
        }
        // And the valid forms around those boundaries are accepted.
        for valid in ["\u{7F}", "\u{80}", "\u{7FF}", "\u{800}", "\u{D7FF}", "\u{E000}", "\u{FFFF}", "\u{10000}", "\u{10FFFF}"] {
            #expect(attempt("\"\(valid)\"") == .success(.string(valid)))
        }
    }

    @Test("every proper prefix of a valid object document is refused, at every byte offset")
    func truncationAtEveryOffset() throws {
        let document = Array(#"{"a":[1,2.5e3,-0,true,false,null,"sé\n😀"],"b":{"c":{}},"d":"x"}"#.utf8)
        #expect(throws: Never.self) { try attempt(Data(document)).get() }
        // A document that starts with `{` and ends with its matching `}` has no valid proper prefix.
        for length in 0..<document.count {
            let prefix = Data(document[0..<length])
            if case .success = attempt(prefix) { Issue.record("prefix of length \(length) was accepted") }
        }
        // The same for an array document, and when the cut falls inside a multi-byte scalar.
        let array = Array("[\"\u{20AC}\u{1F600}\",[1,[2]],{\"k\":\"v\"}]".utf8)
        for length in 0..<array.count {
            if case .success = attempt(Data(array[0..<length])) { Issue.record("array prefix \(length) was accepted") }
        }
    }

    @Test("deeply nested closers and mismatched brackets are refused")
    func mismatched() {
        for text in ["[}", "{]", "[[]", "[]]", "{\"a\"}", "{\"a\":}", "{,}", "[,]", "[1,,2]", "{\"a\":1,}", "[1,]", "}", "]", ":"] {
            #expect(attempt(text) == .failure(.inputMalformed), "\(text)")
        }
    }
}
}
