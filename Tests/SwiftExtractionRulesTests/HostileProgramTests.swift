import Foundation
import Testing
@testable import SwiftExtractionRules

/// The schema of the worked example, in the platform-neutral catalogue domain.
let catalogueSchema = Schema.record([
    "title": .optional(.string),
    "items": .list(.record(["kind": .string, "url": .url, "width": .integer, "height": .integer])),
])

extension HeavyTests {
/// Hostile program bytes. Each asserts a wall-clock bound (generous for a debug build) and, by finishing, that nothing
/// crashes or recurses without bound.
@Suite("Hostile program bytes", .serialized)
struct HostileProgramTests {
    func timed<T>(_ body: () -> T) -> (T, Double) {
        let clock = ContinuousClock()
        let start = clock.now
        let value = body()
        let elapsed = start.duration(to: clock.now)
        return (value, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    /// `depth` coalesces, each wrapping the next as its first alternative.
    func deepCoalesce(_ depth: Int) -> String {
        let open = repeated("{\"coalesce\":[", depth)
        let close = repeated(",{\"input\":{}}]}", depth)
        return programText(open + "{\"input\":{}}" + close)
    }

    @Test("a 100,000-deep coalesce nest is refused within 2 s at default limits and with raised limits")
    func deepNest() {
        let text = deepCoalesce(100_000)
        var raised = ExtractionLimits()
        raised.programBytes = 64 << 20
        raised.programDepth = 1_000_000
        raised.jsonDepth = 1_000_000
        for limits in [ExtractionLimits.standard, raised] {
            let (result, seconds) = timed { parse(text, limits: limits) }
            #expect(result == .failure(.tooLarge))
            #expect(seconds < 2)
        }
    }

    @Test("a 100,000-deep nest through the JSONDecoder route is refused within 20 s and does not crash")
    func deepNestDecoder() {
        let text = deepCoalesce(100_000)
        let (result, seconds) = timed { decodeWithDecoder(text) }
        guard case .failure = result else {
            Issue.record("expected a refusal")
            return
        }
        #expect(seconds < 20)
    }

    @Test("a 1,000,000-element array operand is refused within 5 s, by bytes at default limits and by nodes when bytes are raised")
    func millionElements() {
        let element = "{\"input\":{}},"
        let text = programText("{\"coalesce\":[" + repeated(element, 1_000_000) + "{\"input\":{}}]}")
        let (byBytes, bytesSeconds) = timed { parse(text) }
        #expect(byBytes == .failure(.tooLarge))
        #expect(bytesSeconds < 5)
        var raised = ExtractionLimits()
        raised.programBytes = 64 << 20
        let (byNodes, nodeSeconds) = timed { parse(text, limits: raised) }
        #expect(byNodes == .failure(.tooLarge))
        #expect(nodeSeconds < 5)
    }

    @Test("with every size limit raised, the operand-array cap still refuses a 1,000,000-element array within 30 s")
    func millionElementsCapped() {
        let element = "{\"input\":{}},"
        let text = programText("{\"coalesce\":[" + repeated(element, 1_000_000) + "{\"input\":{}}]}")
        var raised = ExtractionLimits()
        raised.programBytes = 64 << 20
        raised.programNodes = 100_000_000
        let (result, seconds) = timed { parse(text, limits: raised) }
        #expect(result == .failure(.tooLarge))
        #expect(seconds < 30)
    }

    @Test("a 100,000-element array through the JSONDecoder route is refused by the array cap within 30 s")
    func millionElementsDecoder() {
        let text = programText("{\"coalesce\":[" + repeated("{\"input\":{}},", 100_000) + "{\"input\":{}}]}")
        let (result, seconds) = timed { decodeWithDecoder(text) }
        #expect(result == .failure(.tooLarge))
        #expect(seconds < 30)
    }

    @Test("a record with 100,000 fields is refused within 5 s")
    func manyFields() {
        var fields = ""
        for index in 0..<100_000 { fields += (index == 0 ? "" : ",") + "\"f\(index)\":{\"input\":{}}" }
        let text = programText("{\"record\":{\(fields)}}")
        let (result, seconds) = timed { parse(text) }
        #expect(result == .failure(.tooLarge))
        #expect(seconds < 5)
        var raised = ExtractionLimits()
        raised.programBytes = 64 << 20
        let (rawResult, rawSeconds) = timed { parse(text, limits: raised) }
        #expect(rawResult == .failure(.tooLarge))
        #expect(rawSeconds < 5)
    }

    @Test("a long string operand is refused by the reader, a long member name too; a shorter one is left to the validator")
    func longStrings() {
        var limits = ExtractionLimits()
        limits.stringBytes = 100
        #expect(parse(programText("{\"literal\":\"\(repeated("a", 300))\"}"), limits: limits) == .failure(.tooLarge))
        #expect(parse(programText("{\"member\":{\"of\":{\"input\":{}},\"name\":\"\(repeated("a", 300))\"}}"), limits: limits) == .failure(.tooLarge))
        #expect(parse(programText("{\"literal\":\"\(repeated("a", 101))\"}"), limits: limits)
            == .success(Program(languageVersion: 1, parameters: [], output: .literal(.string(repeated("a", 101))))))
        #expect(rejection(of: text(.literal(.string(repeated("a", 101)))), schema: .string, limits: limits) == .tooLarge)
    }

    @Test("a program built in Swift that is 300 levels deep is refused by the validator at the limit, and at the 256-level ceiling when the limit is raised")
    func deepSwiftProgram() {
        var expression = ExtractionExpression.input
        for _ in 0..<300 { expression = .first(of: expression) }
        let schema = Schema.string
        let program = Program(languageVersion: 1, parameters: [], output: .required(label: "s", of: .asString(of: expression)))
        let (result, seconds) = timed { rejection(of: program, schema: schema) }
        #expect(result == .tooDeep)
        #expect(seconds < 2)
        // Even with the depth limit raised absurdly, the walk stops at the codec's own ceiling (256 levels).
        var raised = ExtractionLimits()
        raised.programDepth = 1_000_000
        #expect(rejection(of: program, schema: schema, limits: raised) == .tooDeep)
    }
}
}

extension HeavyTests {
/// A seeded byte mutator over valid programs: whatever it produces is either refused or a program that round-trips.
@Suite("Mutated program bytes", .serialized)
struct MutatedProgramTests {
    /// Valid programs, written as expression trees and encoded, so the bytes are right by construction.
    static let bases: [String] = [
        itemsProgram.encoded(),
        findProgram.encoded(),
    ].map { String(decoding: $0, as: UTF8.self) }

    static let itemsProgram: Program = {
        func member(_ name: String) -> ExtractionExpression { .first(of: .member(of: .current, name: name)) }
        let element = ExtractionExpression.record([
            "kind": .required(label: "kind", of: .asString(of: .first(of: .literal(.string("image"))))),
            "url": .required(label: "url", of: .asURL(label: "url", of: member("url"))),
            "width": .required(label: "w", of: .asInteger(of: member("w"))),
            "height": .required(label: "h", of: .asInteger(of: member("h"))),
        ])
        return Program(languageVersion: 1, parameters: ["code"], output: .record([
            "title": .optional(of: .asString(of: .first(of: .member(of: .input, name: "title")))),
            "items": .required(label: "items", of: .nonEmpty(of: .list(
                over: .elements(of: .member(of: .input, name: "v")), element: element))),
        ]))
    }()

    static let findProgram: Program = {
        let candidate = ExtractionExpression.find(
            in: .input,
            where: .all([.equals(member: "id", to: .param("code")), .oneOf(member: "k", values: [.integer(1), .string("a"), .boolean(true)])]),
            maxDepth: 6)
        let key = ExtractionNumber.multiply(
            .orZero(.number(of: .first(of: .member(of: .current, name: "w")))),
            .memberCount(of: .current))
        return Program(languageVersion: 1, parameters: ["code"], output: .required(
            label: "s", of: .asString(of: .first(of: .maxBy(of: candidate, key: key)))))
    }()

    @Test("2,000 seeded mutations of each base program: every one is refused or round-trips; the validator never crashes")
    func mutations() {
        var generator = SeededGenerator(seed: 0x00C0_FFEE)
        var refused = 0
        var accepted = 0
        var validated = 0
        let iterations = 2_000
        for base in Self.bases {
            let original = Array(base.utf8)
            for _ in 0..<iterations {
                var bytes = original
                let edits = Int(generator.next() % 4) + 1
                for _ in 0..<edits {
                    guard !bytes.isEmpty else { break }
                    let position = Int(generator.next() % UInt64(bytes.count))
                    switch generator.next() % 5 {
                    case 0: bytes[position] = UInt8(truncatingIfNeeded: generator.next())
                    case 1: bytes.remove(at: position)
                    case 2: bytes.insert(UInt8(truncatingIfNeeded: generator.next()), at: position)
                    case 3:
                        let end = min(bytes.count, position + Int(generator.next() % 12) + 1)
                        bytes.insert(contentsOf: bytes[position..<end], at: position)
                    default: bytes.removeSubrange(position..<min(bytes.count, position + Int(generator.next() % 20) + 1))
                    }
                }
                switch parse(Data(bytes)) {
                case .failure:
                    refused += 1
                case .success(let program):
                    accepted += 1
                    #expect(parse(program.encoded()) == .success(program))
                    do {
                        _ = try Extractor(program, schema: catalogueSchema, signals: ["login"])
                        validated += 1
                    } catch {
                        _ = error   // refused by the validator: also fine
                    }
                }
            }
        }
        #expect(refused + accepted == iterations * Self.bases.count)
        #expect(refused > 0)
        #expect(accepted > 0)
        #expect(validated > 0)
    }

    @Test("the base programs are themselves valid for the schemas they are mutated against")
    func basesAreValid() {
        guard case .success(let first) = parse(Self.bases[0]), case .success(let second) = parse(Self.bases[1]) else {
            Issue.record("a base program did not parse")
            return
        }
        #expect(rejection(of: first, schema: catalogueSchema) == nil)
        #expect(rejection(of: second, schema: .string) == nil)
    }

    @Test("every prefix of a valid program is refused: truncation is never accepted as a program")
    func truncations() {
        let base = Array(Self.bases[0].utf8)
        var accepted = 0
        for length in 0..<base.count {
            if case .success = parse(Data(base[0..<length])) { accepted += 1 }
        }
        #expect(accepted == 0)
        guard case .success = parse(Data(base)) else {
            Issue.record("the untruncated base program must be accepted")
            return
        }
    }
}
}
