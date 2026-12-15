import Foundation
import Testing
@testable import SwiftExtractionRules
import ExtractionProbeSupport

/// `Extractor.measure` runs the program and reports what it cost, so a consumer can calibrate its limits from real
/// documents without reaching into the package. The expected costs are hand-computed from the article's cost table.
@Suite("Extractor.measure: what an evaluation cost")
struct MeasurementTests {
    /// `record(v: required("v", asString(first(member(input, "a")))))`: the article's worked example.
    private func extractor(limits: ExtractionLimits = .standard) throws -> Extractor {
        let program = Program(output: .record(["v": .required(label: "v", of: .asString(of: .first(of: .member(of: .input, name: "a"))))]))
        return try Extractor(program, schema: .record(["v": .string]), limits: limits)
    }

    @Test("a success reports the value and the cost: 6 nodes and 3 items is 9")
    func success() throws {
        let measured = try extractor().measure(Data(#"{"a":"x"}"#.utf8))
        #expect(measured.result == .success(.record(["v": .string("x")])))
        #expect(measured.fuelUsed == 9)
    }

    @Test("a failure reports its cost too: a missing member costs 6 nodes and the 1 item `member` consumed (the document): 7")
    func failure() throws {
        let measured = try extractor().measure(Data(#"{"b":"x"}"#.utf8))
        #expect(measured.result == .failure(.missing(label: "v")))
        // 6 nodes (record, required, asString, first, member, input) + 1 item consumed by `member` (the document itself);
        // `member` yields nothing, so `first` and `asString` consume none.
        #expect(measured.fuelUsed == 7)
    }

    @Test("a failure before evaluation costs nothing: unreadable input, and a missing parameter")
    func nothingSpent() throws {
        #expect(try extractor().measure(Data("not json".utf8)).fuelUsed == 0)
        let withParameter = try Extractor(
            Program(parameters: ["p"], output: .record(["v": .required(label: "v", of: .asString(of: .first(of: .param("p"))))])),
            schema: .record(["v": .string]))
        let missing = withParameter.measure(Data("{}".utf8))
        #expect(missing.result == .failure(.parameterMissing("p")))
        #expect(missing.fuelUsed == 0)
    }

    @Test("running out of fuel is budgetExceeded, and the cost reported never exceeds the fuel given")
    func exhaustion() throws {
        var limits = ExtractionLimits()
        limits.fuel = 5
        let measured = try extractor(limits: limits).measure(Data(#"{"a":"x"}"#.utf8))
        #expect(measured.result == .failure(.budgetExceeded))
        #expect(measured.fuelUsed <= 5)
        // Exactly the cost succeeds, one less does not.
        limits.fuel = 9
        #expect(try extractor(limits: limits).measure(Data(#"{"a":"x"}"#.utf8)).result.isSuccessValue)
        limits.fuel = 8
        #expect(try extractor(limits: limits).measure(Data(#"{"a":"x"}"#.utf8)).result == .failure(.budgetExceeded))
    }

    @Test("a parsed value is measured the same as the bytes it came from")
    func parsedValue() throws {
        let bytes = Data(#"{"a":"x"}"#.utf8)
        let value = try BoundedJSON.read(bytes)
        let viaValue = try extractor().measure(value)
        #expect(viaValue == (try extractor().measure(bytes)))
    }

    @Test("measuring and running agree: the same result, whatever the cost")
    func agreesWithRun() throws {
        let subject = try extractor()
        let bytes = Data(#"{"a":"x"}"#.utf8)
        #expect(try subject.run(bytes) == subject.measure(bytes).result.get())
    }
}

private extension Result {
    var isSuccessValue: Bool {
        if case .success = self { return true }
        return false
    }
}

/// The memory probe measures the reference workload from `ExtractionProbeSupport`; these keep it the same workload the
/// in-suite tests build with their own builders.
@Suite("Memory probe: the reference workload is the in-suite workload")
struct ProbeWorkloadTests {
    @Test("the probe's program text is exactly the in-suite reference program")
    func programIsTheSame() {
        #expect(ReferenceDocument.programText == programText(HeavyTests.referenceProgramText, parameters: ["code"]))
    }

    @Test("the probe's schema and parameter are the in-suite ones, and the probe's extractor finds the entry")
    func schemaAndRun() throws {
        #expect(ReferenceDocument.schema == HeavyTests.evaluatorSchema)
        let extractor = try ReferenceDocument.extractor()
        let measurement = extractor.measure(ReferenceDocument.realistic(bytes: 1 << 20), parameters: ReferenceDocument.parameters)
        guard case .success(.record(let record)) = measurement.result else {
            Issue.record("expected a value, got \(measurement.result)")
            return
        }
        #expect(record["code"] == .string("C777x"))
    }

    @Test("the generator is deterministic and the named documents are the sizes they say")
    func documents() throws {
        #expect(ReferenceDocument.realistic(bytes: 1 << 20) == ReferenceDocument.realistic(bytes: 1 << 20))
        let eight = try #require(ReferenceDocument.document(named: "realistic-8mib"))
        #expect(eight.count == 8_387_917, "the reference document is pinned byte for byte by its length (and was checked equal to the original generator's output)")
        let one = try #require(ReferenceDocument.document(named: "realistic-1mib"))
        #expect(one.count > 1_000_000 && one.count <= 1 << 20)
        #expect(ReferenceDocument.document(named: "nope") == nil)
    }
}

extension HeavyTests {
    /// The in-suite reference program text (built with the test builders), for comparison with the probe's.
    static var referenceProgramText: String { EvaluatorMemoryTests.program }
    static var evaluatorSchema: Schema { EvaluatorMemoryTests.schema }
}
