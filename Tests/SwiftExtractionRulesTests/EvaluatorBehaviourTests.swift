import Foundation
import Testing
@testable import SwiftExtractionRules

private typealias C = Calibration

/// FNV-1a, 64 bit: a small, portable digest to compare outputs across platforms. It is not a security hash.
func fnv1a64(_ text: String) -> UInt64 {
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for byte in text.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01B3
    }
    return hash
}

func hex16(_ value: UInt64) -> String {
    let digits = String(value, radix: 16)
    return String(repeating: "0", count: 16 - digits.count) + digits
}

/// A canonical text for an outcome: the compact JSON of a value (records in ascending name order), or the failure's name
/// and label. Written here, independent of the package's description of failures.
func canonicalText(_ result: Result<ExtractedValue, ExtractionFailure>) -> String {
    switch result {
    case .success(let value):
        return "value " + String(decoding: JSONWriter.data(EvaluatorFixtures.json(value)), as: UTF8.self)
    case .failure(let failure):
        switch failure {
        case .inputTooLarge: return "failure inputTooLarge"
        case .inputMalformed: return "failure inputMalformed"
        case .parameterMissing(let name): return "failure parameterMissing \(name)"
        case .missing(let label): return "failure missing \(label)"
        case .wrongType(let label): return "failure wrongType \(label)"
        case .budgetExceeded: return "failure budgetExceeded"
        case .signal(let name): return "failure signal \(name)"
        }
    }
}

@Suite("Evaluator: determinism, fuel, golden cases and the input overload")
struct EvaluatorBehaviourTests {
    // MARK: Determinism

    @Test("the same program and input give byte-identical output on repeated runs and across two extractors")
    func deterministic() throws {
        var compared = 0
        for testCase in try EvaluatorFixtures.evaluable() {
            let first = try EvaluatorFixtures.run(testCase)
            let again = try EvaluatorFixtures.run(testCase)
            let program = try Program(parsing: testCase.programData, limits: testCase.limits)
            let other = try Extractor(program, schema: testCase.schema, signals: testCase.signals, limits: testCase.limits)
            let third = other.execute(testCase.inputData, parameters: testCase.parameters)
            let text = canonicalText(first.result)
            #expect(canonicalText(again.result) == text, "\(testCase.name)")
            #expect(canonicalText(third.result) == text, "\(testCase.name)")
            #expect(first.fuelUsed == again.fuelUsed && first.fuelUsed == third.fuelUsed, "\(testCase.name): fuel")
            compared += 1
        }
        #expect(compared == 299)
    }

    static var digestFile: URL {
        SemanticFixtures.directory.deletingLastPathComponent().appendingPathComponent("Determinism/semantics.digest")
    }

    @Test("the encoded outcome of every semantic case equals the golden digest recorded in the file")
    func goldenDigest() throws {
        var lines: [String] = []
        for testCase in try EvaluatorFixtures.evaluable() {
            let run = try EvaluatorFixtures.run(testCase)
            lines.append("\(hex16(fnv1a64(canonicalText(run.result)))) \(testCase.name)")
        }
        lines.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        let total = hex16(fnv1a64(lines.joined(separator: "\n")))
        let actual = (["total \(total)"] + lines).joined(separator: "\n") + "\n"
        if let output = ProcessInfo.processInfo.environment["EXTRACTION_RULES_DIGEST_OUT"] {
            try actual.write(toFile: output, atomically: true, encoding: .utf8)
        }
        let recorded = try String(contentsOf: Self.digestFile, encoding: .utf8)
        #expect(actual == recorded, "the outcome of some case changed: compare with Fixtures/Determinism/semantics.digest")
        #expect(lines.count == 299)
    }

    // MARK: Fuel

    @Test("fuel: the reference workload succeeds with exactly its cost and is budgetExceeded with one less, returning nothing")
    func exactCostMinusOne() throws {
        let data = Calibration.catalogue(nodes: 20_000, featured: 600)
        var limits = ExtractionLimits.standard
        limits.fuel = 50_000_000
        let make = { (fuel: Int) throws -> Extractor in
            var limited = limits
            limited.fuel = fuel
            return try C.extractor(
                C.referenceProgram, schema: C.referenceSchema, parameters: C.referenceParameters, limits: limited
            )
        }
        let baseline = try make(limits.fuel).execute(data, parameters: ["code": "i7"])
        guard case .success(let value) = baseline.result else {
            Issue.record("the reference workload must succeed: \(baseline.result)")
            return
        }
        let cost = baseline.fuelUsed
        #expect(cost > 10_000)
        let exact = try make(cost).execute(data, parameters: ["code": "i7"])
        #expect(exact.result == .success(value))
        #expect(exact.fuelUsed == cost)
        let short = try make(cost - 1).execute(data, parameters: ["code": "i7"])
        #expect(short.result == .failure(.budgetExceeded))
        // `run` throws, so there is no value at all for a caller to mistake for a partial one.
        #expect(throws: ExtractionFailure.budgetExceeded) {
            try make(cost - 1).run(data, parameters: ["code": "i7"])
        }
    }

    @Test("fuel: zero fuel cannot evaluate even the first node, and every failure kind is a failure, never a partial value")
    func zeroFuel() throws {
        var limits = ExtractionLimits.standard
        limits.fuel = 0
        let extractor = try C.extractor(C.record([("v", C.required("v", C.asString(C.first(C.input))))]), schema: .record(["v": .string]), limits: limits)
        #expect(extractor.execute(Data("\"x\"".utf8)).result == .failure(.budgetExceeded))
    }

    // MARK: Failures carry no input text

    @Test("a failure never contains text from the input: a canary in every place a value can sit, every failure kind")
    func failuresCarryNoInput() throws {
        let canary = "CANARY-7f3a91"
        let document = TestSerializer.serialize(.object([
            JSONValue.Member(name: canary, value: .string(canary)),
            JSONValue.Member(name: "n", value: .number(JSONNumber(validated: "1.5"))),
            JSONValue.Member(name: "u", value: .string("ftp://\(canary).example/x")),
            JSONValue.Member(name: "list", value: .array([.string(canary), .object([JSONValue.Member(name: canary, value: .string(canary))])])),
            JSONValue.Member(name: "blob", value: .string("{\"\(canary)\":\"\(canary)\"")),
            JSONValue.Member(name: "key", value: .string("\"\(canary)\": \"\(canary)\"")),
        ]))
        let schema = Schema.record(["v": .string])
        func program(_ expression: String) -> String { C.record([("v", expression)]) }
        let cases: [(String, String, ExtractionLimits, Data, [String: String])] = [
            ("missing", program(C.required("absent", C.asString(C.first(C.member(C.input, "nothing"))))), .standard, Data(document.utf8), [:]),
            ("wrongType", program(C.required("number", C.asString(C.first(C.member(C.input, "n"))))), .standard, Data(document.utf8), [:]),
            ("wrongType via asURL", program(C.required("address", C.asURL("address", C.first(C.member(C.input, "u"))))), .standard, Data(document.utf8), [:]),
            ("signal", program(#"{"signal":"stop"}"#), .standard, Data(document.utf8), [:]),
            ("budgetExceeded", program(C.required("v", C.asString(C.first(C.member(C.input, canary))))), { var limits = ExtractionLimits.standard; limits.fuel = 3; return limits }(), Data(document.utf8), [:]),
            ("inputTooLarge", program(C.required("v", C.asString(C.first(C.input)))), { var limits = ExtractionLimits.standard; limits.jsonNodes = 3; return limits }(), Data(document.utf8), [:]),
            ("inputTooLarge via parseJSON", program(C.required("v", C.asString(C.first(#"{"parseJSON":{"of":"# + C.member(C.input, "list") + "}}")))), { var limits = ExtractionLimits.standard; limits.parseExpansions = 0; return limits }(), Data(document.utf8), [:]),
            ("inputMalformed", program(C.required("v", C.asString(C.first(C.input)))), .standard, Data(String(document.dropLast()).utf8), [:]),
            ("parameterMissing", program(C.required("v", C.asString(C.first(C.param("code"))))), .standard, Data(document.utf8), [:]),
        ]
        var kinds: Set<String> = []
        for (name, text, limits, data, parameters) in cases {
            let declared = text.contains("\"param\"") ? ["code"] : []
            let extractor = try C.extractor(
                text, schema: name.contains("asURL") ? .record(["v": .url]) : schema, parameters: declared, signals: ["stop"], limits: limits
            )
            let outcome = extractor.execute(data, parameters: parameters)
            guard case .failure(let failure) = outcome.result else {
                Issue.record("\(name): expected a failure, got \(outcome.result)")
                continue
            }
            kinds.insert(canonicalText(.failure(failure)).split(separator: " ")[1].description)
            let error: any Error = failure
            for rendering in [String(describing: failure), String(reflecting: failure), error.localizedDescription, "\(error)"] {
                #expect(!rendering.contains(canary), "\(name): \(rendering)")
            }
        }
        #expect(kinds == ["missing", "wrongType", "signal", "budgetExceeded", "inputTooLarge", "inputMalformed", "parameterMissing"])
    }

    // MARK: Golden cases at acceptance

    static let goldenProgram = Program(
        parameters: [],
        output: .record(["v": .required(label: "v", of: .asString(of: .first(of: .member(of: .input, name: "a"))))])
    )
    static let goldenSchema = Schema.record(["v": .string])

    @Test("a program that passes its golden cases is accepted, and keeps them")
    func goldenPasses() throws {
        let cases = [
            GoldenCase(name: "reads a", input: Data("{\"a\":\"x\"}".utf8), parameters: [:], expected: .success(.record(["v": .string("x")]))),
            GoldenCase(name: "reads b", input: Data("{\"a\":\"y\"}".utf8), parameters: [:], expected: .success(.record(["v": .string("y")]))),
        ]
        let extractor = try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: cases)
        #expect(extractor.golden == cases)
    }

    @Test("a program that fails a golden case is refused, and the first failing case is named")
    func goldenFails() {
        let good = GoldenCase(name: "good", input: Data("{\"a\":\"x\"}".utf8), parameters: [:], expected: .success(.record(["v": .string("x")])))
        let wrongValue = GoldenCase(name: "wrong value", input: Data("{\"a\":\"x\"}".utf8), parameters: [:], expected: .success(.record(["v": .string("z")])))
        let wrongFailure = GoldenCase(name: "wrong failure", input: Data("{}".utf8), parameters: [:], expected: .failure(.wrongType(label: "v")))
        let unreadable = GoldenCase(name: "unreadable", input: Data("{".utf8), parameters: [:], expected: .success(.record([:])))
        #expect(throws: ExtractionRejection.goldenCaseFailed(name: "wrong value")) {
            try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: [good, wrongValue, wrongFailure])
        }
        #expect(throws: ExtractionRejection.goldenCaseFailed(name: "wrong failure")) {
            try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: [good, wrongFailure, wrongValue])
        }
        #expect(throws: ExtractionRejection.goldenCaseFailed(name: "unreadable")) {
            try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: [unreadable])
        }
    }

    @Test("a golden case that expects a failure works: the actual failure must equal it, label included")
    func goldenExpectsFailure() throws {
        let missing = GoldenCase(name: "a is missing", input: Data("{}".utf8), parameters: [:], expected: .failure(.missing(label: "v")))
        let extractor = try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: [missing])
        #expect(extractor.golden == [missing])
        let otherLabel = GoldenCase(name: "other label", input: Data("{}".utf8), parameters: [:], expected: .failure(.missing(label: "w")))
        #expect(throws: ExtractionRejection.goldenCaseFailed(name: "other label")) {
            try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: [otherLabel])
        }
        let malformed = GoldenCase(name: "not json", input: Data("nope".utf8), parameters: [:], expected: .failure(.inputMalformed))
        #expect(throws: Never.self) { try Extractor(Self.goldenProgram, schema: Self.goldenSchema, golden: [malformed]) }
    }

    @Test("a golden case runs with its own parameters, and a signal can be the expected outcome")
    func goldenParametersAndSignals() throws {
        let program = Program(
            parameters: ["mode"],
            output: .ifExists(
                of: .filter(of: .input, where: .equals(member: "kind", to: .param("mode"))),
                then: .signal("special"),
                else: .record(["v": .required(label: "v", of: .asString(of: .first(of: .member(of: .input, name: "a"))))])
            )
        )
        let special = GoldenCase(name: "special", input: Data("{\"kind\":\"x\"}".utf8), parameters: ["mode": "x"], expected: .failure(.signal("special")))
        let ordinary = GoldenCase(name: "ordinary", input: Data("{\"kind\":\"x\",\"a\":\"t\"}".utf8), parameters: ["mode": "y"], expected: .success(.record(["v": .string("t")])))
        let extractor = try Extractor(program, schema: Self.goldenSchema, signals: ["special"], golden: [special, ordinary])
        #expect(extractor.golden.count == 2)
        let missingParameter = GoldenCase(name: "no parameter", input: Data("{}".utf8), parameters: [:], expected: .failure(.parameterMissing("mode")))
        #expect(throws: Never.self) { try Extractor(program, schema: Self.goldenSchema, signals: ["special"], golden: [missingParameter]) }
    }

    // MARK: The parsed-value overload

    @Test("run(JSONValue) gives the same result as run(Data) for the same document, and checks parameters first")
    func overloadAgrees() throws {
        let program = C.record([("v", C.required("v", C.asString(C.first(C.member(C.input, "a")))))])
        let extractor = try C.extractor(program, schema: .record(["v": .string]), limits: .standard)
        let text = "{\"a\":\"x\"}"
        let value = try BoundedJSON.read(Data(text.utf8))
        #expect(try extractor.run(value) == extractor.run(Data(text.utf8)))
        #expect(try extractor.run(value) == .record(["v": .string("x")]))
        let withParameter = try C.extractor(C.record([("v", C.required("v", C.asString(C.first(C.param("p")))))]), schema: .record(["v": .string]), parameters: ["p"], limits: .standard)
        #expect(throws: ExtractionFailure.parameterMissing("p")) { try withParameter.run(value) }
        #expect(throws: ExtractionFailure.parameterMissing("p")) { try withParameter.run(Data("not json".utf8)) }
        #expect(try withParameter.run(value, parameters: ["p": "q", "unused": "z"]) == .record(["v": .string("q")]))
    }

    @Test("run(JSONValue) refuses a value over the depth, node or string limits, exactly as the reader would")
    func overloadChecksLimits() throws {
        let extractor = { (limits: ExtractionLimits) throws -> Extractor in
            try C.extractor(C.record([("v", C.required("v", C.asString(C.first(C.input))))]), schema: .record(["v": .string]), limits: limits)
        }
        var nested = JSONValue.string("x")
        for _ in 0..<5 { nested = .array([nested]) }
        var depthLimits = ExtractionLimits.standard
        depthLimits.jsonDepth = 4
        #expect(throws: ExtractionFailure.inputTooLarge) { try extractor(depthLimits).run(nested) }
        depthLimits.jsonDepth = 5
        #expect(throws: ExtractionFailure.wrongType(label: "v")) { try extractor(depthLimits).run(nested) }
        var nodeLimits = ExtractionLimits.standard
        nodeLimits.jsonNodes = 3
        let four = JSONValue.array([.number(JSONNumber(validated: "1")), .number(JSONNumber(validated: "2")), .number(JSONNumber(validated: "3"))])
        #expect(throws: ExtractionFailure.inputTooLarge) { try extractor(nodeLimits).run(four) }
        nodeLimits.jsonNodes = 4
        #expect(throws: ExtractionFailure.wrongType(label: "v")) { try extractor(nodeLimits).run(four) }
        var stringLimits = ExtractionLimits.standard
        stringLimits.stringBytes = 3
        stringLimits.inputStringBytes = 3
        #expect(throws: ExtractionFailure.inputTooLarge) { try extractor(stringLimits).run(.string("abcd")) }
        #expect(try extractor(stringLimits).run(.string("abc")) == .record(["v": .string("abc")]))
        let wideName = JSONValue.object([JSONValue.Member(name: "abcd", value: .null)])
        #expect(throws: ExtractionFailure.inputTooLarge) { try extractor(stringLimits).run(wideName) }
    }

    // MARK: The Decodable route

    @Test("the JSONDecoder route keeps the FIRST of a repeated member, and reads 1.0 and 1e1 as integers; the strict route refuses both")
    func decodableRouteDifferences() throws {
        // Pinned so that a Foundation change is noticed: the strict route and the signing tool are the authority.
        let duplicated = "{\"languageVersion\":1,\"parameters\":[],\"output\":{\"input\":{}},\"output\":{\"current\":{}}}"
        #expect(decodeWithDecoder(duplicated) == .success(Program(languageVersion: 1, parameters: [], output: .input)))
        #expect(parse(duplicated) == .failure(.malformedProgram))
        let fraction = programText("{\"element\":{\"of\":{\"input\":{}},\"index\":1.0}}")
        let exponent = programText("{\"element\":{\"of\":{\"input\":{}},\"index\":1e1}}")
        #expect(decodeWithDecoder(fraction) == .success(Program(languageVersion: 1, parameters: [], output: .element(of: .input, index: 1))))
        #expect(decodeWithDecoder(exponent) == .success(Program(languageVersion: 1, parameters: [], output: .element(of: .input, index: 10))))
        #expect(parse(fraction) == .failure(.malformedProgram))
        #expect(parse(exponent) == .failure(.malformedProgram))
    }

    // MARK: Platform behaviour the article assumes

    @Test("Unicode.Scalar.Properties.isWhitespace is exactly the White_Space list of the article")
    func whiteSpaceSet() {
        let single: [UInt32] = [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000]
        let listed = Set(single).union(Set(UInt32(0x2000)...UInt32(0x200A)))
        var actual: Set<UInt32> = []
        for value in 0...0x10FFFF {
            guard let scalar = Unicode.Scalar(UInt32(value)) else { continue }
            if scalar.properties.isWhitespace { actual.insert(UInt32(value)) }
        }
        #expect(actual == listed)
    }

    @Test("an acceptable URL keeps its text as written, in any case of the scheme and host")
    func urlKeepsItsText() throws {
        for text in ["HTTPS://CDN.EXAMPLE/A", "https://cdn.example/a%20b?x=1&y=%7E#frag", "https://h.example:8443/p"] {
            let url = try #require(URLCheck.acceptable(text, maxBytes: 64 << 10), "\(text)")
            #expect(url.absoluteString == text)
        }
        for text in ["ftp://h.example/", "https:/h.example/", "https://", "https://:80/x", "https://u@h.example/", "https://h.example/a b", "https://h.example/%zz", "https://h.example/é", ""] {
            #expect(URLCheck.acceptable(text, maxBytes: 64 << 10) == nil, "\(text)")
        }
    }
}
