import Foundation
import Testing
@testable import SwiftExtractionRules

/// The evaluator against the executable specification: every `value` and `failure` case of `Fixtures/Semantics`.
///
/// The expected results were written by hand from `WritingExtractionRules.md` before any evaluator existed and are the
/// reference truth. A case the evaluator fails is either an evaluator bug (fix the code) or a specification defect
/// (settle it in the article first); it is never edited to fit the code. The one list below is the only place a case may
/// be set aside, each with its reason, and the test that counts it fails if an entry is unexplained.
enum EvaluatorFixtures {
    /// Cases set aside, by name, with the reason. Empty means every case is held to its hand-computed result.
    static let quarantined: [String: String] = [:]

    /// The outcome of running one case through the real `Extractor`.
    struct Run {
        var result: Result<ExtractedValue, ExtractionFailure>
        var fuelUsed: Int
    }

    static func extractor(for testCase: SemanticCase) throws -> Extractor {
        let program = try Program(parsing: testCase.programData, limits: testCase.limits)
        return try Extractor(program, schema: testCase.schema, signals: testCase.signals, limits: testCase.limits)
    }

    static func run(_ testCase: SemanticCase, fuel: Int? = nil) throws -> Run {
        var limits = testCase.limits
        if let fuel { limits.fuel = fuel }
        let program = try Program(parsing: testCase.programData, limits: limits)
        let extractor = try Extractor(program, schema: testCase.schema, signals: testCase.signals, limits: limits)
        let outcome = extractor.execute(testCase.inputData, parameters: testCase.parameters)
        return Run(result: outcome.result, fuelUsed: outcome.fuelUsed)
    }

    /// The failure a fixture names.
    static func failure(name: String, label: String?) -> ExtractionFailure? {
        switch (name, label) {
        case ("inputTooLarge", nil): return .inputTooLarge
        case ("inputMalformed", nil): return .inputMalformed
        case ("budgetExceeded", nil): return .budgetExceeded
        case ("parameterMissing", let label?): return .parameterMissing(label)
        case ("missing", let label?): return .missing(label: label)
        case ("wrongType", let label?): return .wrongType(label: label)
        case ("signal", let label?): return .signal(label)
        default: return nil
        }
    }

    /// An output value as JSON, records with members in ascending name order, so two equal values are equal as JSON.
    static func json(_ value: ExtractedValue) -> JSONValue {
        switch value {
        case .string(let text): return .string(text)
        case .integer(let number): return .number(JSONNumber(validated: String(number)))
        case .boolean(let flag): return .bool(flag)
        case .url(let url): return .string(url.absoluteString)
        case .list(let items): return .array(items.map(json))
        case .record(let fields):
            let names = fields.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            return .object(names.compactMap { name in fields[name].map { JSONValue.Member(name: name, value: json($0)) } })
        }
    }

    /// A JSON value with object members in ascending name order, to compare with ``json(_:)``.
    static func normalized(_ value: JSONValue) -> JSONValue {
        switch value {
        case .array(let items): return .array(items.map(normalized))
        case .object(let members):
            let sorted = members.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
            return .object(sorted.map { JSONValue.Member(name: $0.name, value: normalized($0.value)) })
        default: return value
        }
    }

    static func evaluable() throws -> [SemanticCase] {
        try SemanticFixtures.load().filter {
            if case .rejection = $0.expected { return false }
            return true
        }
    }
}

@Suite("The evaluator satisfies the executable specification")
struct EvaluatorSemanticsTests {
    @Test("every value and failure case produces exactly its hand-computed result")
    func everyCase() throws {
        let cases = try EvaluatorFixtures.evaluable()
        #expect(cases.count == 299)
        var checked = 0
        for testCase in cases where EvaluatorFixtures.quarantined[testCase.name] == nil {
            let run = try EvaluatorFixtures.run(testCase)
            switch testCase.expected {
            case .value(let expected):
                switch run.result {
                case .success(let value):
                    #expect(EvaluatorFixtures.json(value) == EvaluatorFixtures.normalized(expected), "\(testCase.name)")
                case .failure(let failure):
                    Issue.record("\(testCase.name): expected a value, got \(failure)")
                }
            case .failure(let name, let label):
                guard let expected = EvaluatorFixtures.failure(name: name, label: label) else {
                    Issue.record("\(testCase.name): the fixture names an unknown failure \(name)")
                    continue
                }
                #expect(run.result == .failure(expected), "\(testCase.name)")
            case .rejection:
                break
            }
            checked += 1
        }
        #expect(checked + EvaluatorFixtures.quarantined.count == 299)
    }

    @Test("the quarantine list is empty or every entry names a real case and carries a reason")
    func quarantineIsExplained() throws {
        let names = Set(try EvaluatorFixtures.evaluable().map(\.name))
        #expect(EvaluatorFixtures.quarantined.count <= 299)
        for (name, reason) in EvaluatorFixtures.quarantined {
            #expect(names.contains(name), "\(name) is not a case")
            #expect(reason.count > 40, "\(name): an unexplained quarantine is a failure")
        }
    }

    @Test("the 32 rejection cases are still refused exactly as their cases say")
    func rejectionsStillBehave() throws {
        let cases = try SemanticFixtures.load().filter {
            if case .rejection = $0.expected { return true }
            return false
        }
        #expect(cases.count == 32)
        for testCase in cases {
            guard case .rejection(let name, let detail) = testCase.expected else { continue }
            let actual = SemanticFixtures.outcome(of: testCase)
            #expect(actual?.name == name, "\(testCase.name)")
            #expect(actual?.detail == detail, "\(testCase.name)")
        }
    }

    @Test("fuel: a case that states its cost spends exactly that, and one less is budgetExceeded")
    func exactFuel() throws {
        // Every case with a `fuel` limit and a value result, except the one whose limit is deliberately generous.
        let generous: Set<String> = ["fuel: more fuel never changes the value (monotonic): 22 and 22,000 agree"]
        var checked = 0
        for testCase in try EvaluatorFixtures.evaluable() where testCase.limits.fuel != ExtractionLimits.standard.fuel {
            guard case .value = testCase.expected, !generous.contains(testCase.name) else { continue }
            let run = try EvaluatorFixtures.run(testCase)
            #expect(run.fuelUsed == testCase.limits.fuel, "\(testCase.name): spent \(run.fuelUsed)")
            let shorter = try EvaluatorFixtures.run(testCase, fuel: testCase.limits.fuel - 1)
            #expect(shorter.result == .failure(.budgetExceeded), "\(testCase.name): one less fuel must be budgetExceeded")
            checked += 1
        }
        #expect(checked == 8, "the fixtures state eight exact fuel costs")
    }
}
