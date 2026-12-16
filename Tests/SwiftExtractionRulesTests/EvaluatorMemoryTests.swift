import Foundation
#if canImport(Darwin)
import os
#endif
import Testing
@testable import SwiftExtractionRules

private typealias C = Calibration

extension HeavyTests {
/// Time and memory for a realistic program over an 8 MiB document at the default limits.
///
/// The document is the one `PerformanceTests` builds (records with captions, numbers and nested candidates, 8 MiB). The
/// program searches the whole of it with `find`, takes the fullest match and maps its candidates: a search paid for by
/// every node, and an output of a few fields. Memory is the process's `phys_footprint` sampled every millisecond on
/// another thread while `run` executes, as `PerformanceTests` does for the reader alone; the Data buffer the caller
/// already holds is not part of the delta.
@Suite("Evaluator: time and memory at 8 MiB", .serialized)
struct EvaluatorMemoryTests {
    static var program: String {
        let search = C.find(
            C.member(C.input, "data"),
            C.all([C.equals("code", C.param("code")), C.has("image_versions2")])
        )
        let entry = C.maxBy(search, C.memberCount(C.current))
        let candidate = C.record([
            ("url", C.required("url", C.asURL("url", C.first(C.member(C.current, "url"))))),
            ("width", C.required("width", C.asInteger(C.first(C.member(C.current, "width"))))),
            ("height", C.required("height", C.asInteger(C.first(C.member(C.current, "height"))))),
        ])
        return C.`let`("entry", entry, C.record([
            ("code", C.required("code", C.asString(C.first(C.member(C.ref("entry"), "code"))))),
            ("candidates", C.required("candidates", C.nonEmpty(C.list(
                C.elements(C.member(C.member(C.ref("entry"), "image_versions2"), "candidates")), candidate
            )))),
        ]))
    }

    static let schema = Schema.record([
        "code": .string,
        "candidates": .list(.record(["url": .url, "width": .integer, "height": .integer])),
    ])

    /// The bound on the read and evaluation's time, in multiples of the reference workload.
    ///
    /// Empirical (2026-12-16, 16 runs, load average 6 to 90): the largest ratio seen was 1.671 in release and 89.7 in
    /// debug; the ceiling is about three times that. For scale, the old absolute bound (1.5 s) was about 32 reference
    /// workloads in release.
    #if DEBUG
    static let evaluateToReferenceBound = 270.0
    #else
    static let evaluateToReferenceBound = 5.0
    #endif

    @Test("an 8 MiB document at the default limits is evaluated within the time bound, and finds the entry")
    func timing() throws {
        let data = PerformanceTests.realisticDocument()
        let extractor = try C.extractor(Self.program, schema: Self.schema, parameters: ["code"], limits: .standard)
        var best = Double.infinity
        var outcome: (result: Result<ExtractedValue, ExtractionFailure>, fuelUsed: Int)?
        var bestWall = Double.infinity
        let bracketed = TimeReference.bracket {
            for _ in 0..<3 {
                let wallStart = ContinuousClock.now
                let elapsed = TimeReference.cpuSeconds { outcome = extractor.execute(data, parameters: ["code": "C777x"]) }
                bestWall = min(bestWall, CalibrationTests.seconds(wallStart.duration(to: .now)))
                best = min(best, elapsed)
            }
        }
        let ratio = best / bracketed.reference.seconds
        guard case .success(.record(let record))? = outcome?.result else {
            Issue.record("expected a value, got \(String(describing: outcome?.result))")
            return
        }
        #expect(record["code"] == .string("C777x"))
        guard case .list(let candidates)? = record["candidates"] else {
            Issue.record("no candidates")
            return
        }
        #expect(candidates.count == 2)
        print("EVALUATOR 8MiB read + evaluate best-of-3 cpu seconds: \(best) (wall \(bestWall)), fuel \(outcome?.fuelUsed ?? -1) of \(ExtractionLimits.standard.fuel); reference \(bracketed.reference.seconds) s; RATIO evaluate=\(ratio)")
        // Time budget, relative: the read and evaluation against a fixed workload measured in this process just before and
        // after it (the larger of the two), so the bound moves with the machine's speed and load. It stays in the suite
        // until the resource-meter tooling (the SwiftResourceMeter plan) covers time; the probe measures memory only.
        #expect(ratio < Self.evaluateToReferenceBound, "evaluation cost \(ratio) reference workloads (\(best) s against \(bracketed.reference.seconds) s)")
        #expect((outcome?.fuelUsed ?? Int.max) < ExtractionLimits.standard.fuel)
    }

    @Test("the 8 MiB evaluation succeeds under footprint sampling and records its in-suite footprint delta (the budget is in the probe)")
    func memory() throws {
        #if canImport(Darwin)
        let data = PerformanceTests.realisticDocument()
        let extractor = try C.extractor(Self.program, schema: Self.schema, parameters: ["code"], limits: .standard)
        // Run alone (`swift test --filter EvaluatorMemoryTests/memory`) this reads about 25 MB. Inside the whole suite the
        // allocator already holds pages freed by earlier tests, so the delta reads near zero and the bound is weaker; the
        // alone figure is the one recorded in the phase summary.
        let baseline = try #require(physicalFootprint()).current
        let highest = OSAllocatedUnfairLock(initialState: baseline)
        let running = OSAllocatedUnfairLock(initialState: true)
        let sampler = Thread {
            while running.withLock({ $0 }) {
                if let now = physicalFootprint()?.current {
                    highest.withLock { $0 = max($0, now) }
                }
                Thread.sleep(forTimeInterval: 0.001)
            }
        }
        sampler.start()
        let result = extractor.execute(data, parameters: ["code": "C777x"]).result
        if let now = physicalFootprint()?.current { highest.withLock { $0 = max($0, now) } }
        running.withLock { $0 = false }
        guard case .success = result else {
            Issue.record("the evaluation must succeed: \(result)")
            return
        }
        let peak = highest.withLock { $0 }
        let delta = peak > baseline ? peak - baseline : 0
        print("EVALUATOR MEMORY 8MiB read + evaluate: footprint delta MB \(Double(delta) / 1_000_000)")
        // The absolute footprint budget lives in the probe (Probe/, run with scripts/run-probe.sh): a fresh process, release.
        #endif
    }

    @Test("repeated evaluations do not grow the footprint: nothing is retained between calls")
    func repeated() throws {
        #if canImport(Darwin)
        let data = PerformanceTests.realisticDocument()
        let extractor = try C.extractor(Self.program, schema: Self.schema, parameters: ["code"], limits: .standard)
        // The allocator keeps freed pages, so the footprint after one call is not the starting size; what must hold is
        // that further calls add nothing.
        for _ in 0..<2 { _ = extractor.execute(data, parameters: ["code": "C777x"]) }
        // The footprint is the whole process's, so other work in the process (a parallel suite, a loaded machine) adds noise
        // that is not a leak. A leak shows in EVERY round of eight calls and noise does not, so the assertion is on the
        // smallest growth of three rounds: the bound is unchanged (16 MB), and a real per-call leak still fails it.
        var smallest = UInt64.max
        for _ in 0..<3 {
            let settled = try #require(physicalFootprint()).current
            for _ in 0..<8 { _ = extractor.execute(data, parameters: ["code": "C777x"]) }
            let after = try #require(physicalFootprint()).current
            smallest = min(smallest, after > settled ? after - settled : 0)
        }
        print("EVALUATOR MEMORY repeated: smallest footprint growth over 8 more calls MB \(Double(smallest) / 1_000_000)")
        #expect(smallest < 16_000_000, "eight more evaluations must not add to the footprint")
        #endif
    }
}
}
