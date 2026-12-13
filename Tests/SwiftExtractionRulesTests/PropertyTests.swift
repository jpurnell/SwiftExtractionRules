import Foundation
import Testing
@testable import SwiftExtractionRules

/// Seeded property tests. The seed is fixed; every failure message includes it and the case index so it reproduces.
@Suite("Seeded property tests")
struct PropertyTests {
    static let seed: UInt64 = 0x5EED_0001_2026_1213

    static func randomString(_ rng: inout SeededGenerator) -> String {
        let pool: [Unicode.Scalar] = ["a", "Z", "0", " ", "\"", "\\", "/", "\n", "\t", "\u{1}", "\u{1F}", "\u{7F}", "\u{e9}",
                                      "\u{20AC}", "\u{FFFF}", "\u{10000}", "\u{1F600}", "\u{10FFFF}", "\u{0}"]
        let count = Int(rng.next() % 8)
        var scalars = String.UnicodeScalarView()
        for _ in 0..<count { scalars.append(pool[Int(rng.next() % UInt64(pool.count))]) }
        return String(scalars)
    }

    static func randomNumber(_ rng: inout SeededGenerator) -> JSONNumber {
        var text = rng.next() % 4 == 0 ? "-" : ""
        text += rng.next() % 5 == 0 ? "0" : String(1 + rng.next() % 9) + String(rng.next() % 100000)
        if rng.next() % 3 == 0 { text += "." + String(rng.next() % 1000) }
        if rng.next() % 4 == 0 { text += (rng.next() % 2 == 0 ? "e" : "E") + ["", "+", "-"][Int(rng.next() % 3)] + String(rng.next() % 40) }
        return JSONNumber(text: text) ?? JSONNumber(validated: "0")
    }

    static func randomValue(_ rng: inout SeededGenerator, depth: Int) -> JSONValue {
        let kinds = depth >= 5 ? 4 : 6
        switch rng.next() % UInt64(kinds) {
        case 0: return .null
        case 1: return .bool(rng.next() % 2 == 0)
        case 2: return .number(randomNumber(&rng))
        case 3: return .string(randomString(&rng))
        case 4: return .array((0..<Int(rng.next() % 5)).map { _ in randomValue(&rng, depth: depth + 1) })
        default:
            return .object((0..<Int(rng.next() % 5)).map { _ in
                // Names drawn from a tiny pool so duplicates occur and must be kept.
                JSONValue.Member(name: rng.next() % 3 == 0 ? "dup" : randomString(&rng), value: randomValue(&rng, depth: depth + 1))
            })
        }
    }

    @Test("serialize then read gives back an equal value, for raw and escaped non-BMP spellings")
    func roundTrip() throws {
        var rng = SeededGenerator(seed: Self.seed)
        for index in 0..<2_000 {
            let value = Self.randomValue(&rng, depth: 0)
            for raw in [true, false] {
                let text = TestSerializer.serialize(value, rawNonBMP: raw)
                let result = attempt(text)
                #expect(result == .success(value), "seed \(Self.seed) case \(index) raw=\(raw): \(text)")
            }
        }
    }

    @Test("flipping random bytes never crashes; a value that comes back re-serializes to a document that reads back equal")
    func byteFlips() {
        var rng = SeededGenerator(seed: Self.seed &+ 1)
        var accepted = 0
        var refused = 0
        for index in 0..<3_000 {
            let value = Self.randomValue(&rng, depth: 0)
            var data = Array(TestSerializer.serialize(value, rawNonBMP: rng.next() % 2 == 0).utf8)
            let flips = 1 + Int(rng.next() % 3)
            for _ in 0..<flips where !data.isEmpty {
                let position = Int(rng.next() % UInt64(data.count))
                data[position] = UInt8(truncatingIfNeeded: rng.next())
            }
            switch attempt(Data(data)) {
            case .success(let read):
                accepted += 1
                let again = attempt(TestSerializer.serialize(read))
                #expect(again == .success(read), "seed \(Self.seed &+ 1) case \(index)")
            case .failure:
                refused += 1
            }
        }
        // Both outcomes must occur, or the flipper is not exercising the reader.
        #expect(accepted > 0)
        #expect(refused > 0)
    }

    @Test("random byte soup of every length up to 64 never crashes")
    func byteSoup() {
        var rng = SeededGenerator(seed: Self.seed &+ 2)
        let alphabet: [UInt8] = Array("[]{}:,\"\\ntrufals0123456789.eE+- u".utf8) + [0xC3, 0xA9, 0xFF, 0x00, 0xED]
        var total = 0
        var accepted = 0
        for length in 0...64 {
            for _ in 0..<200 {
                let data = Data((0..<length).map { _ in alphabet[Int(rng.next() % UInt64(alphabet.count))] })
                total += 1
                if case .success(let read) = attempt(data) {
                    accepted += 1
                    #expect(attempt(TestSerializer.serialize(read)) == .success(read), "length \(length)")
                }
            }
        }
        #expect(total == 65 * 200)
        #expect(accepted < total)   // most soup is not JSON
    }
}
