import Foundation
import Testing
@testable import SwiftExtractionRules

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

/// The memory probe (`Probe/`, a separate package) builds the same 8 MiB reference document and runs the same program, from its
/// own copy of the generator, because a sub-package cannot import this test target. Both sides pin the length and a 64-bit FNV-1a
/// digest of the bytes (the same constants live in `Probe/Tests/ExtractionProbeTests/ProbeWorkloadTests.swift`), so drift in
/// either copy fails its own package's tests.
@Suite("Memory probe: the reference workload is pinned")
struct ProbeWorkloadPinTests {
    static func fnv1a(_ bytes: some Sequence<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    @Test("the 8 MiB reference document is exactly the bytes the probe pins")
    func documentIsPinned() {
        let data = HeavyTests.PerformanceTests.realisticDocument()
        #expect(data.count == 8_387_917)
        #expect(Self.fnv1a(data) == 0x7a3a_9e11_d179_c64c)
    }

    @Test("the reference program text is exactly the program the probe pins")
    func programIsPinned() {
        let text = programText(HeavyTests.referenceProgramText, parameters: ["code"])
        #expect(text.utf8.count == 1090)
        #expect(Self.fnv1a(text.utf8) == 0x56d4_5cbf_9054_0ab3)
    }
}

extension HeavyTests {
    /// The in-suite reference program text (built with the test builders), for the pin above.
    static var referenceProgramText: String { EvaluatorMemoryTests.program }
}
