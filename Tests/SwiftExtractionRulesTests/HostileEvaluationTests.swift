import Foundation
import Testing
@testable import SwiftExtractionRules

private typealias C = Calibration

extension HeavyTests {
/// Hostile documents and programs run through the evaluator. Each test states a time bound (generous in a debug build,
/// tight in a release build) and asserts a value or a named failure: nothing here may crash, hang or recurse without end.
@Suite("Hostile evaluation", .serialized)
struct HostileEvaluationTests {
    static func timed<T>(_ body: () -> T) -> (T, Double) {
        let clock = ContinuousClock()
        let start = clock.now
        let value = body()
        return (value, CalibrationTests.seconds(start.duration(to: clock.now)))
    }

    #if DEBUG
    static let slack = 12.0
    #else
    static let slack = 1.0
    #endif

    static let stringSchema = Schema.record(["v": .string])

    /// `{"v": required("v", asString(first(member(E, name))))}`.
    static func readString(_ source: String, name: String) -> String {
        C.record([("v", C.required("v", C.asString(C.first(C.member(source, name)))))])
    }

    // MARK: find

    @Test("a find whose predicate never matches over the largest allowed tree finishes, and costs exactly what the table says")
    func findNeverMatches() throws {
        // 1 array + 166,000 objects of 2 members = 498,001 nodes, inside the default 500,000.
        let document = "[" + [String](repeating: "{\"a\":1,\"b\":2}", count: 166_000).joined(separator: ",") + "]"
        let limits = ExtractionLimits.standard
        let extractor = try C.extractor(Self.readString(C.find(C.input, C.has("zz")), name: "zz"), schema: Self.stringSchema, limits: limits)
        let (outcome, seconds) = Self.timed { extractor.execute(Data(document.utf8)) }
        #expect(outcome.result == .failure(.missing(label: "v")))
        // record, required, asString, first, member, find, input = 7 nodes; the find visits 498,001 nodes and evaluates
        // `has` for each of the 166,000 objects.
        #expect(outcome.fuelUsed == 7 + 498_001 + 166_000)
        #expect(seconds < 5 * Self.slack)
    }

    @Test("a find with a heavy predicate over the largest allowed tree ends in budgetExceeded, using all the fuel, with no value")
    func findHeavyPredicate() throws {
        let document = "[" + [String](repeating: "{\"a\":1,\"b\":2}", count: 166_000).joined(separator: ",") + "]"
        let heavy = C.any((0..<10).map { _ in C.has("zz") })
        let extractor = try C.extractor(Self.readString(C.find(C.input, heavy), name: "zz"), schema: Self.stringSchema, limits: .standard)
        let (outcome, seconds) = Self.timed { extractor.execute(Data(document.utf8)) }
        #expect(outcome.result == .failure(.budgetExceeded))
        #expect(outcome.fuelUsed > ExtractionLimits.standard.fuel - 100)
        #expect(seconds < 5 * Self.slack)
    }

    @Test("a document 512 containers deep is searched by find, without a stack overflow; maxDepth bounds the search")
    func deepDocument() throws {
        var limits = ExtractionLimits.standard
        limits.jsonDepth = 512
        let depth = 512
        let document = String(repeating: "[", count: depth - 1) + "{\"tag\":\"deep\"}" + String(repeating: "]", count: depth - 1)
        // The object is at depth 511 (the root array is depth 0).
        let found = try C.extractor(Self.readString(C.find(C.input, C.has("tag"), depth: 512), name: "tag"), schema: Self.stringSchema, limits: limits)
        let (value, seconds) = Self.timed { found.execute(Data(document.utf8)).result }
        #expect(value == .success(.record(["v": .string("deep")])))
        #expect(seconds < 2 * Self.slack)
        let shallow = try C.extractor(Self.readString(C.find(C.input, C.has("tag"), depth: 510), name: "tag"), schema: Self.stringSchema, limits: limits)
        #expect(shallow.execute(Data(document.utf8)).result == .failure(.missing(label: "v")))
        let exact = try C.extractor(Self.readString(C.find(C.input, C.has("tag"), depth: 511), name: "tag"), schema: Self.stringSchema, limits: limits)
        #expect(exact.execute(Data(document.utf8)).result == .success(.record(["v": .string("deep")])))
        // One container deeper than the limit is refused by the reader; the default depth of 64 refuses this one too.
        let tooDeep = String(repeating: "[", count: depth) + "{\"tag\":\"deep\"}" + String(repeating: "]", count: depth)
        #expect(found.execute(Data(tooDeep.utf8)).result == .failure(.inputTooLarge))
        #expect(try C.extractor(Self.readString(C.find(C.input, C.has("tag")), name: "tag"), schema: Self.stringSchema, limits: .standard)
            .execute(Data(document.utf8)).result == .failure(.inputTooLarge))
    }

    // MARK: iteration

    @Test("nested iteration at the maximum nesting over wide arrays ends in budgetExceeded within the time bound")
    func nestedIteration() throws {
        let key = { (body: String) in #"{"number":{"of":"# + C.first(body) + "}}" }
        let innermost = C.maxBy(C.elements(C.input), #"{"number":{"of":"# + C.current + "}}")
        let middle = C.maxBy(C.elements(C.input), key(innermost))
        let outer = C.maxBy(C.elements(C.input), key(middle))
        let program = C.record([("v", #"{"optional":{"of":"# + C.asInteger(C.first(outer)) + "}}")])
        let extractor = try C.extractor(program, schema: .record(["v": .optional(.integer)]), limits: .standard)
        let document = "[" + (0..<500).map(String.init).joined(separator: ",") + "]"
        let (outcome, seconds) = Self.timed { extractor.execute(Data(document.utf8)) }
        #expect(outcome.result == .failure(.budgetExceeded))
        #expect(outcome.fuelUsed > ExtractionLimits.standard.fuel - 100)
        #expect(seconds < 5 * Self.slack)
        // The same program over a short array finishes with a value: 500 x 500 x 500 is what exhausts the fuel. Every
        // item of the outer array has the same key (the largest number, 9), so the tie goes to the earliest, 3.
        let small = extractor.execute(Data("[3,9,4]".utf8))
        #expect(small.result == .success(.record(["v": .integer(3)])))
    }

    // MARK: parseJSON

    @Test("parseJSON: two expansions are read, the third is inputTooLarge, and a deeper one is refused however it is nested")
    func expansion() throws {
        let level0 = "{\"n\":7}"
        let level1 = TestSerializer.serialize(.object([JSONValue.Member(name: "s", value: .string(level0))]))
        let level2 = TestSerializer.serialize(.object([JSONValue.Member(name: "s", value: .string(level1))]))
        let document = TestSerializer.serialize(.object([JSONValue.Member(name: "s", value: .string(level2))]))
        let schema = Schema.record(["v": .optional(.integer)])
        let reach = { (parses: Int) -> String in
            var source = C.member(C.input, "s")
            for index in 0..<parses {
                let last = index == parses - 1
                source = C.member(#"{"parseJSON":{"of":"# + source + "}}", last ? "n" : "s")
            }
            return C.record([("v", #"{"optional":{"of":"# + C.asInteger(C.first(source)) + "}}")])
        }
        // level2 is parsed (generation 0 to 1), then level1 (1 to 2), then level0 would be generation 2: refused.
        let allowed = try C.extractor(reach(2), schema: schema, limits: .standard)
        #expect(allowed.execute(Data(document.utf8)).result == .success(.record([:])))
        let third = try C.extractor(reach(3), schema: schema, limits: .standard)
        #expect(third.execute(Data(document.utf8)).result == .failure(.inputTooLarge))
        var generous = ExtractionLimits.standard
        generous.parseExpansions = 3
        #expect(try C.extractor(reach(3), schema: schema, limits: generous).execute(Data(document.utf8)).result == .success(.record(["v": .integer(7)])))
    }

    @Test("parseJSON: the total of bytes parsed in one evaluation is bounded by the input limit, however many times a string is read")
    func parsedBytesAreBounded() throws {
        // 100 strings of about 64 KB, each a JSON document, parsed by two fields of one record: about 12.8 MB parsed
        // from a 6.4 MB input, against the default 8 MiB.
        let filler = String(repeating: "a", count: 65_000)
        let text = "{\"p\":\"\(filler)\"}"
        let strings = (0..<100).map { _ in TestSerializer.serialize(.string(text)) }
        let document = "[" + strings.joined(separator: ",") + "]"
        #expect(document.utf8.count < ExtractionLimits.standard.inputBytes)
        let parse = C.first(C.member(#"{"parseJSON":{"of":"# + C.elements(C.input) + "}}", "p"))
        let once = C.record([("a", #"{"optional":{"of":"# + C.asString(parse) + "}}")])
        let twice = C.record([("a", #"{"optional":{"of":"# + C.asString(parse) + "}}"), ("b", #"{"optional":{"of":"# + C.asString(parse) + "}}")])
        let schema = Schema.record(["a": .optional(.string), "b": .optional(.string)])
        var limits = ExtractionLimits.standard
        limits.fuel = 50_000_000
        let single = try C.extractor(once, schema: .record(["a": .optional(.string)]), limits: limits)
        let (first, seconds) = Self.timed { single.execute(Data(document.utf8)).result }
        #expect(first == .success(.record(["a": .string(filler)])))
        #expect(seconds < 10 * Self.slack)
        let double = try C.extractor(twice, schema: schema, limits: limits)
        #expect(double.execute(Data(document.utf8)).result == .failure(.inputTooLarge))
    }

    // MARK: Programs

    @Test("a program with the maximum number of nodes runs and returns its value")
    func maximumProgram() throws {
        let limits = ExtractionLimits.standard
        func field(_ name: String) -> ExtractionExpression {
            .optional(of: .asString(of: .first(of: .member(of: .input, name: name))))
        }
        var fields: [String: ExtractionExpression] = [:]
        var schemaFields: [String: Schema] = [:]
        for index in 0..<396 {
            fields["f\(index)"] = field("a")
            schemaFields["f\(index)"] = .optional(.string)
        }
        // 1 record + 396 fields of 5 nodes = 1,981; the last field is a chain of `first` sized to land on exactly
        // programNodes.
        var padding = ExtractionExpression.member(of: .input, name: "a")
        let used = 1 + 396 * 5
        for _ in 0..<(limits.programNodes - used - 5) { padding = .first(of: padding) }
        fields["last"] = .optional(of: .asString(of: .first(of: padding)))
        schemaFields["last"] = .optional(.string)
        let program = Program(parameters: [], output: .record(fields))
        var count = 0
        program.output.visit { _ in count += 1 }
        #expect(count == limits.programNodes)
        let extractor = try Extractor(program, schema: .record(schemaFields), limits: limits)
        let (result, seconds) = Self.timed { extractor.execute(Data("{\"a\":\"x\"}".utf8)) }
        guard case .success(.record(let record)) = result.result else {
            Issue.record("expected a record, got \(result.result)")
            return
        }
        #expect(record.count == 397)
        #expect(record["f0"] == .string("x") && record["last"] == .string("x"))
        #expect(seconds < 2 * Self.slack)
        // One node more is refused by the validator, not run.
        var bigger = fields
        bigger["extra"] = .optional(of: .asString(of: .first(of: .input)))
        var biggerSchema = schemaFields
        biggerSchema["extra"] = .optional(.string)
        #expect(throws: ExtractionRejection.tooLarge) {
            try Extractor(Program(parameters: [], output: .record(bigger)), schema: .record(biggerSchema), limits: limits)
        }
    }

    // MARK: stringAfterKey

    /// Limits that admit an 8 MiB string inside a document of up to 24 MiB.
    static var scriptLimits: ExtractionLimits {
        var limits = ExtractionLimits.standard
        limits.inputBytes = 24 << 20
        limits.inputStringBytes = 8 << 20
        return limits
    }

    static func scriptOutcome(_ text: String, key: String = "k") throws -> (result: Result<ExtractedValue, ExtractionFailure>, seconds: Double, fuel: Int) {
        let program = C.record([("v", #"{"optional":{"of":"# + C.asString(C.first(#"{"stringAfterKey":{"in":"# + C.member(C.input, "s") + #","key":"\#(key)"}}"#)) + "}}")])
        let extractor = try C.extractor(program, schema: .record(["v": .optional(.string)]), limits: scriptLimits)
        let document = Data(TestSerializer.serialize(.object([JSONValue.Member(name: "s", value: .string(text))])).utf8)
        let (outcome, seconds) = timed { extractor.execute(document) }
        return (outcome.result, seconds, outcome.fuelUsed)
    }

    @Test("stringAfterKey over 8 MiB of script text: no match, and a match at the very end, are linear")
    func scanNoMatchAndEnd() throws {
        let size = 8 << 20
        let plain = String(repeating: "x", count: size)
        let none = try Self.scriptOutcome(plain)
        #expect(none.result == .success(.record([:])))
        #expect(none.seconds < 10 * Self.slack)
        // 7 nodes (record, optional, asString, first, stringAfterKey, member, input), 2 items (member, stringAfterKey),
        // and 8 MiB / 64 for the scan.
        #expect(none.fuel == 7 + 2 + size / 64)
        let tail = String(repeating: "x", count: size - 12) + "\"k\":\"end\""
        let atEnd = try Self.scriptOutcome(tail)
        #expect(atEnd.result == .success(.record(["v": .string("end")])))
        #expect(atEnd.seconds < 10 * Self.slack)
        // Linear: eight times the text takes far less than the 64 times a quadratic scan would.
        let small = try Self.scriptOutcome(String(repeating: "x", count: size / 8))
        if small.seconds > 0.005 { #expect(none.seconds / small.seconds < 30) }
    }

    @Test("stringAfterKey over 8 MiB of the key repeated, with and without a colon after it, is linear and finds nothing")
    func scanNearMatches() throws {
        let unit = "\"k\""
        let repeated = String(repeating: unit, count: (8 << 20) / unit.utf8.count)
        let nearMiss = try Self.scriptOutcome(repeated)
        #expect(nearMiss.result == .success(.record([:])))
        #expect(nearMiss.seconds < 15 * Self.slack)
        // Each candidate reads the next bytes as white space and a colon: a long run of white space after the key.
        let spaced = String(repeating: "\"k\"    ", count: (8 << 20) / 8)
        let spacedOutcome = try Self.scriptOutcome(spaced)
        #expect(spacedOutcome.result == .success(.record([:])))
        #expect(spacedOutcome.seconds < 15 * Self.slack)
        // Candidates that read a string and fail late: `"k":"` followed by a control character.
        let failing = String(repeating: "\"k\":\"\u{1}", count: (8 << 20) / 6)
        let failingOutcome = try Self.scriptOutcome(failing)
        #expect(failingOutcome.result == .success(.record([:])))
        #expect(failingOutcome.seconds < 15 * Self.slack)
    }

    // MARK: Output limits

    @Test("an output over outputRecords is budgetExceeded, not a crash, and one at the limit is returned whole")
    func outputRecordsLimit() throws {
        let program = C.record([("v", C.list(C.elements(C.input), C.asString(C.current)))])
        let schema = Schema.record(["v": .list(.string)])
        let extractor = try C.extractor(program, schema: schema, limits: .standard)
        func array(_ count: Int) -> Data { Data(("[" + [String](repeating: "\"x\"", count: count).joined(separator: ",") + "]").utf8) }
        guard case .success(.record(let atLimit)) = extractor.execute(array(1_000)).result, case .list(let items)? = atLimit["v"] else {
            Issue.record("1,000 elements are the limit and must be returned")
            return
        }
        #expect(items.count == 1_000)
        #expect(extractor.execute(array(1_001)).result == .failure(.budgetExceeded))
        #expect(extractor.execute(array(50_000)).result == .failure(.budgetExceeded))
    }

    @Test("an output over outputBytes is budgetExceeded: a megabyte of strings, and the limit exactly")
    func outputBytesLimit() throws {
        let program = C.record([("v", C.list(C.elements(C.input), C.asString(C.current)))])
        let schema = Schema.record(["v": .list(.string)])
        var limits = ExtractionLimits.standard
        limits.outputBytes = 100_000
        let extractor = try C.extractor(program, schema: schema, limits: limits)
        func document(_ strings: Int, _ size: Int) -> Data {
            Data(("[" + [String](repeating: "\"" + String(repeating: "x", count: size) + "\"", count: strings).joined(separator: ",") + "]").utf8)
        }
        // The field name `v` is 1 byte; 9 strings of 11,111 bytes are 99,999: the limit is 100,000.
        if case .failure(let failure) = extractor.execute(document(9, 11_111)).result { Issue.record("the limit exactly must be returned, got \(failure)") }
        #expect(extractor.execute(document(9, 11_112)).result == .failure(.budgetExceeded))
        // Over the default 1 MiB with the default limits: 17 strings of 64 KiB.
        let whole = try C.extractor(program, schema: schema, limits: .standard)
        #expect(whole.execute(document(17, 65_536)).result == .failure(.budgetExceeded))
        if case .failure(let failure) = whole.execute(document(15, 65_536)).result { Issue.record("15 strings fit, got \(failure)") }
    }

    @Test("a worst case at the fuel ceiling, the dearest unit run until the fuel is gone, stays within the bound")
    func worstCaseAtTheCeiling() throws {
        // 100 objects holding a 65,000-byte string; for each, `contains` runs over all 100 (nesting 2): 10,000 searches
        // of about 254 fuel each is far over the default fuel, which is used up in about a second in a release build.
        let text = String(repeating: "a", count: 65_000)
        let all = C.`let`("all", C.elements(C.input), C.maxBy(
            C.ref("all"),
            #"{"number":{"of":{"ifExists":{"of":"#
                + C.filter(C.ref("all"), "{\"contains\":{\"member\":\"s\",\"text\":\"" + String(repeating: "a", count: 40) + "b\"}}")
                + #","then":"# + C.lit(1) + #","else":"# + C.lit(0) + "}}}}"
        ))
        let program = C.record([("v", #"{"optional":{"of":"# + C.asString(C.first(C.member(all, "id"))) + "}}")])
        // The bounds below (60 s debug, 15 s release) are ten times what they were (6 s and 1.5 s), loosened on purpose: this
        // test proves that a worst case at the fuel ceiling TERMINATES with `budgetExceeded` and uses the fuel up, which a
        // hang or a runaway would break by orders of magnitude, not by a factor of ten. How fast a unit of fuel runs is a
        // speed promise, and it is asserted separately by the calibration tests (a budget). A tight absolute time here only
        // measured how loaded the machine was: it failed at load average 600 and passed when the machine was quiet.
        // A debug build runs byte loops about fifty times slower than a release build, so it is held to a tenth of the
        // fuel (measured once at the whole ceiling: 27 s); a release build is held to the whole ceiling and a second.
        var limits = ExtractionLimits.standard
        #if DEBUG
        limits.fuel /= 10
        let bound = 60.0
        #else
        let bound = 15.0
        #endif
        let extractor = try C.extractor(program, schema: .record(["v": .optional(.string)]), limits: limits)
        let document = "[" + (0..<100).map { "{\"id\":\"i\($0)\",\"s\":\"\(text)\"}" }.joined(separator: ",") + "]"
        let (outcome, seconds) = Self.timed { extractor.execute(Data(document.utf8)) }
        #expect(outcome.result == .failure(.budgetExceeded))
        #expect(outcome.fuelUsed > limits.fuel - 1_000)
        print("WORST CASE at the fuel ceiling (contains on 64 KB strings): \(seconds) s, fuel \(outcome.fuelUsed)")
        #expect(seconds < bound)
    }
}
}
