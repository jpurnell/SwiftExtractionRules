import Foundation
#if canImport(Darwin)
import os
#endif
import Testing
@testable import SwiftExtractionRules

extension HeavyTests {
/// Time and memory for an 8 MiB document of realistic shape.
///
/// How it is measured: `ContinuousClock` around one `BoundedJSON.read`, best of three; memory is the process's
/// `phys_footprint` (Mach `task_vm_info`) before the read and with the result still alive afterwards, plus the
/// ledger's peak if that rose. Bounds here are debug-build bounds. The release numbers are produced with
/// `swift test -c release` (see the project's session summary for the recorded values).
@Suite("Performance and memory, 8 MiB document", .serialized)
struct PerformanceTests {
    /// About 8 MiB: records of identifiers, captions, numbers, booleans and nested objects, like a platform response.
    static func realisticDocument() -> Data {
        var text = "{\"data\":{\"items\":["
        var index = 0
        while text.utf8.count < (8 << 20) - 1_000 {
            if index > 0 { text += "," }
            let caption = String(repeating: "caption text \u{e9} ", count: 14) + String(index)
            text += "{\"id\":\"\(index)\",\"code\":\"C\(index)x\",\"media_type\":\(index % 3),\"caption\":{\"text\":\"\(caption)\"},"
            text += "\"image_versions2\":{\"candidates\":[{\"url\":\"https://x.example/a/\(index).jpg\",\"width\":640,\"height\":640},"
            text += "{\"url\":\"https://x.example/b/\(index).jpg\",\"width\":1080,\"height\":1080}]},\"is_video\":false,\"score\":\(index).25}"
            index += 1
        }
        text += "]}}"
        return Data(text.utf8)
    }

    @Test("an 8 MiB realistic document parses within the time bound at default limits")
    func timing() throws {
        let data = Self.realisticDocument()
        #expect(data.count > 8_000_000 && data.count <= 8 << 20)
        var best = Double.infinity
        var bestWall = Double.infinity
        var failure: String?
        let bracketed = TimeReference.bracket {
            for _ in 0..<3 {
                var outcome: Result<JSONValue, ExtractionFailure>?
                let wallStart = ContinuousClock.now
                let elapsed = TimeReference.cpuSeconds { outcome = attempt(data) }
                bestWall = min(bestWall, CalibrationTests.seconds(wallStart.duration(to: .now)))
                guard case .success = outcome else { failure = String(describing: outcome); return }
                best = min(best, elapsed)
            }
        }
        if let failure { Issue.record("realistic document refused: \(failure)"); return }
        let ratio = best / bracketed.reference.seconds
        print("PERF 8MiB parse best-of-3 cpu seconds: \(best) (wall \(bestWall)); reference \(bracketed.reference.seconds) s; RATIO parse=\(ratio)")
        // Time budget, relative: the parse against a fixed workload measured in this process just before and after it
        // (the larger of the two), so the bound moves with the machine's speed and load. It stays in the suite until the
        // resource-meter tooling (the SwiftResourceMeter plan) covers time; the probe measures memory only.
        #expect(ratio < Self.parseToReferenceBound, "parse cost \(ratio) reference workloads (\(best) s against \(bracketed.reference.seconds) s)")
    }

    /// The bound on the parse's time, in multiples of the reference workload.
    ///
    /// Empirical (2026-12-16, 16 runs, load average 6 to 90): the largest ratio seen was 1.403 in release and 75.6 in
    /// debug (the parser is unoptimised there, the reference is a plain loop); the ceiling is about three times that.
    /// For scale, the old absolute bound (1.5 s) was about 32 reference workloads in release.
    #if DEBUG
    static let parseToReferenceBound = 230.0
    #else
    static let parseToReferenceBound = 4.2
    #endif

    @Test("the 8 MiB read succeeds under footprint sampling and records its in-suite footprint delta (the budget is in the probe)")
    func memory() throws {
        #if canImport(Darwin)
        let data = Self.realisticDocument()
        // The ledger's own peak is cumulative for the process and was raised by building the document, so sample the
        // footprint every millisecond on another thread while the read runs, and keep the maximum.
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
        let result = attempt(data)
        if let now = physicalFootprint()?.current { highest.withLock { $0 = max($0, now) } }
        running.withLock { $0 = false }
        guard case .success = result else { Issue.record("refused"); return }
        let peak = highest.withLock { $0 }
        let delta = peak > baseline ? peak - baseline : 0
        print("MEMORY 8MiB footprint delta MB: \(Double(delta) / 1_000_000)")
        // The absolute footprint budget lives in the probe (Probe/, run with scripts/run-probe.sh): its read-and-evaluate bound contains this read.
        withExtendedLifetime(result) {}
        #endif
    }
}
}
