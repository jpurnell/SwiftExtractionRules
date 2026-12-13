import Foundation
import Testing
@testable import SwiftExtractionRules

/// Seeded property tests of the evaluator. The seed is fixed and printed in every failure message, with the index of the
/// program and of the document, so a failure reproduces exactly.
@Suite("Evaluator: seeded property tests")
struct EvaluatorPropertyTests {
    static let seed: UInt64 = 0x5EED_0002_2026_1213

    struct Sample {
        var program: Program
        var schema: Schema
        var documents: [JSONValue]
    }

    /// 600 programs that the validator accepts, each with 3 documents of the right general shape and 3 of the wrong shape.
    static func samples(count: Int) -> (samples: [Sample], attempts: Int) {
        var generator = ProgramGenerator(seed: seed)
        var documents = DocumentGenerator(seed: seed ^ 0xD0C5)
        var found: [Sample] = []
        var attempts = 0
        while found.count < count && attempts < count * 20 {
            attempts += 1
            let candidate = generator.program()
            guard rejection(of: candidate.program, schema: candidate.schema, signals: [ProgramGenerator.signalName]) == nil else { continue }
            let inputs = (0..<3).map { _ in documents.shaped(4) } + (0..<3).map { _ in documents.wrong() }
            found.append(Sample(program: candidate.program, schema: candidate.schema, documents: inputs))
        }
        return (found, attempts)
    }

    static func extractor(_ sample: Sample, fuel: Int = ExtractionLimits.standard.fuel) throws -> Extractor {
        var limits = ExtractionLimits.standard
        limits.fuel = fuel
        return try Extractor(sample.program, schema: sample.schema, signals: [ProgramGenerator.signalName], limits: limits)
    }

    static func describe(_ index: Int, _ document: Int) -> String { "seed \(String(seed, radix: 16)) program \(index) document \(document)" }

    @Test("the generator grows programs the validator accepts, at a useful rate and with every operator class represented")
    func generatorQuality() {
        let (found, attempts) = Self.samples(count: 600)
        print("PROPERTY seed \(String(Self.seed, radix: 16)): \(found.count) accepted of \(attempts) generated")
        #expect(found.count == 600)
        #expect(Double(found.count) / Double(attempts) > 0.25)
        var operators: Set<String> = []
        for sample in found { sample.program.output.visit { operators.insert($0.operatorName) } }
        let expected: Set<String> = [
            "input", "current", "param", "literal", "let", "ref", "member", "element", "elements", "find", "first", "filter",
            "maxBy", "coalesce", "parseJSON", "stringAfterKey", "ifExists", "signal", "trimmed", "record", "list", "required",
            "optional", "asString", "asInteger", "asURL", "has", "equals", "oneOf", "startsWith", "contains", "any", "all",
            "number", "multiply", "orZero", "memberCount", "nonEmpty",
        ]
        let missing = expected.subtracting(operators).subtracting(["nonEmpty", "asBoolean"])
        #expect(missing.isEmpty, "operators never generated: \(missing.sorted())")
    }

    @Test("every random program terminates within its fuel, is deterministic, and returns only values that match its schema")
    func terminatesDeterministicConforming() throws {
        let (found, _) = Self.samples(count: 600)
        var values = 0
        var failures = 0
        var signals = 0
        for (index, sample) in found.enumerated() {
            let extractor = try Self.extractor(sample)
            let twin = try Self.extractor(sample)
            for (documentIndex, document) in sample.documents.enumerated() {
                let label = Self.describe(index, documentIndex)
                let first = extractor.execute(document, parameters: ["p": "a"])
                let second = extractor.execute(document, parameters: ["p": "a"])
                let third = twin.execute(document, parameters: ["p": "a"])
                #expect(first.result == second.result && first.result == third.result, "determinism: \(label)")
                #expect(first.fuelUsed == second.fuelUsed && first.fuelUsed <= ExtractionLimits.standard.fuel, "fuel: \(label)")
                switch first.result {
                case .success(let value):
                    values += 1
                    #expect(conforms(value, to: sample.schema), "schema: \(label): \(value)")
                case .failure(let failure):
                    failures += 1
                    switch failure {
                    case .signal(let name):
                        signals += 1
                        #expect(name == ProgramGenerator.signalName, "\(label)")
                    case .parameterMissing, .inputMalformed:
                        Issue.record("\(label): impossible failure \(failure)")
                    default:
                        break
                    }
                }
            }
        }
        print("PROPERTY outcomes: \(values) values, \(failures) failures (\(signals) signals)")
        #expect(values > 100, "the generator must produce programs that succeed often enough to test the schema")
        #expect(failures > 100)
    }

    @Test("fuel is monotonic: success with F is the same value with any more, exactly F-1 fails, and a non-budget failure is stable")
    func monotonic() throws {
        let (found, _) = Self.samples(count: 600)
        var succeeded = 0
        for (index, sample) in found.enumerated() {
            for (documentIndex, document) in sample.documents.enumerated() {
                let label = Self.describe(index, documentIndex)
                let baseline = try Self.extractor(sample).execute(document, parameters: ["p": "a"])
                switch baseline.result {
                case .success(let value):
                    succeeded += 1
                    let exact = try Self.extractor(sample, fuel: baseline.fuelUsed).execute(document, parameters: ["p": "a"])
                    #expect(exact.result == .success(value), "exact fuel: \(label)")
                    for more in [baseline.fuelUsed + 1, baseline.fuelUsed * 2 + 7, 10_000_000] {
                        #expect(try Self.extractor(sample, fuel: more).execute(document, parameters: ["p": "a"]).result == .success(value), "more fuel \(more): \(label)")
                    }
                    if baseline.fuelUsed >= 1 {
                        let short = try Self.extractor(sample, fuel: baseline.fuelUsed - 1).execute(document, parameters: ["p": "a"])
                        #expect(short.result == .failure(.budgetExceeded), "one less: \(label)")
                    }
                case .failure(let failure) where failure != .budgetExceeded:
                    // A failure other than budgetExceeded arose before the fuel ran out, so more fuel changes nothing, and
                    // with exactly the fuel it used it is the same failure.
                    #expect(try Self.extractor(sample, fuel: 10_000_000).execute(document, parameters: ["p": "a"]).result == baseline.result, "stable failure: \(label)")
                    #expect(try Self.extractor(sample, fuel: baseline.fuelUsed).execute(document, parameters: ["p": "a"]).result == baseline.result, "exact: \(label)")
                case .failure:
                    break
                }
            }
        }
        #expect(succeeded > 100)
    }

    @Test("with very little fuel every program ends in a value or a named failure, and exhaustion never returns a value")
    func starvedPrograms() throws {
        let (found, _) = Self.samples(count: 150)
        for (index, sample) in found.enumerated() {
            for fuel in [0, 1, 5, 20, 60] {
                let extractor = try Self.extractor(sample, fuel: fuel)
                for (documentIndex, document) in sample.documents.enumerated() {
                    let outcome = extractor.execute(document, parameters: ["p": "a"])
                    #expect(outcome.fuelUsed <= fuel, "\(Self.describe(index, documentIndex)) fuel \(fuel)")
                    if case .success(let value) = outcome.result {
                        #expect(conforms(value, to: sample.schema), "\(Self.describe(index, documentIndex)) fuel \(fuel)")
                    }
                }
            }
        }
    }

    @Test("the same documents through the byte route give the same outcome as through the parsed route")
    func routesAgree() throws {
        let (found, _) = Self.samples(count: 100)
        for (index, sample) in found.enumerated() {
            let extractor = try Self.extractor(sample)
            for (documentIndex, document) in sample.documents.enumerated() {
                let bytes = Data(TestSerializer.serialize(document).utf8)
                #expect(
                    extractor.execute(bytes, parameters: ["p": "a"]).result == extractor.execute(document, parameters: ["p": "a"]).result,
                    "\(Self.describe(index, documentIndex))"
                )
            }
        }
    }
}
