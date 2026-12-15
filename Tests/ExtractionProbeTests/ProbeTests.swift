import Foundation
import Testing

#if os(macOS) || os(Linux)

private func mib(_ count: UInt64) -> UInt64 { count << 20 }

/// The memory budget, measured in a fresh process (see ``ProbeBudget`` and ``ProbeLauncher``).
@Suite("Memory probe: budget in a fresh process", .serialized)
struct ProbeBudgetTests {
    @Test("the probe locates, launches and prints one parseable result line in the documented format")
    func resultLineFormat() throws {
        let result = try ProbeLauncher.run(["--document", ProbeBudget.document])
        #expect(try result.text("probe") == "1")
        #expect(try result.text("document") == ProbeBudget.document)
        #expect(try result.text("metric") == ProbeBudget.metric)
        #expect(try result.text("unit") == ProbeBudget.unit)
        #expect(["debug", "release"].contains(try result.text("config")))
        #expect(!(try result.text("os")).isEmpty)
        #expect(!(try result.text("arch")).isEmpty)
        let baseline = try result.number("baseline")
        let peak = try result.number("peak")
        #expect(peak >= baseline)
        #expect(try result.number("delta") == peak - baseline)
        let built = try result.number("built")
        #expect(built >= baseline && peak >= built)
        #expect(try result.number("run_delta") == peak - built)
        #expect(try result.number("fuel") > 0)
        #expect(try result.text("outcome") == "ok")
        #expect(try result.text("contaminated") == "0", "the peak never rose above the one inherited from the launcher: the delta is meaningless. \(result.line)")
    }

    @Test("the least of five fresh-process peak-memory deltas stays under the ceilings for the build configuration")
    func budget() throws {
        var runs = [try ProbeLauncher.run(["--document", ProbeBudget.document])]
        for _ in 1..<ProbeBudget.runs { runs.append(try ProbeLauncher.run(["--document", ProbeBudget.document])) }
        let config = try runs[0].text("config")
        let run = try runs.map { try $0.number("run_delta") }
        let total = try runs.map { try $0.number("delta") }
        let leastRun = try #require(run.min())
        let leastTotal = try #require(total.min())
        print("PROBE \(config) \(ProbeBudget.metric) \(ProbeBudget.unit): run_delta \(run) minimum \(leastRun); delta \(total) minimum \(leastTotal)")
        if config == "release" {
            #expect(leastRun < ProbeBudget.releaseRunCeiling,
                    "the least of \(run.count) release runs' run_delta, \(leastRun) \(ProbeBudget.unit), must stay under \(ProbeBudget.releaseRunCeiling); all runs: \(run)")
            #expect(leastTotal < ProbeBudget.releaseTotalCeiling,
                    "the least of \(total.count) release runs' delta, \(leastTotal) \(ProbeBudget.unit), must stay under \(ProbeBudget.releaseTotalCeiling); all runs: \(total)")
        } else {
            // Debug: the figure is recorded above and only a generous sanity bound is asserted. The budget is a release budget.
            #expect(leastTotal < ProbeBudget.debugSanityCeiling,
                    "debug build: only the sanity bound \(ProbeBudget.debugSanityCeiling) is asserted (the budget is asserted in release); runs: \(total)")
        }
    }

    @Test("the meter reports the growth of a known allocation: independent of the extractor")
    func selftestKnownAllocation() throws {
        for size: UInt64 in [16, 64] {
            let result = try ProbeLauncher.run(["--selftest-allocate", String(size)])
            let delta = try result.number("delta")
            #expect(try result.text("contaminated") == "0", "\(result.line)")
            let known = mib(size)
            let lower = UInt64(Double(known) * (1 - ProbeBudget.selftestToleranceBelow))
            let upper = known + ProbeBudget.selftestToleranceAbove
            #expect(delta >= lower && delta <= upper,
                    "allocated and touched \(known) bytes; the meter reported \(delta); expected within [\(lower), \(upper)]. \(result.line)")
        }
    }

    @Test("the meter's slope is right: 48 MiB more allocated reads as 48 MiB more growth")
    func selftestSlope() throws {
        let small = try ProbeLauncher.run(["--selftest-allocate", "16"]).number("delta")
        let large = try ProbeLauncher.run(["--selftest-allocate", "64"]).number("delta")
        let expected = mib(48)
        let slack = mib(3)
        #expect(large > small && large - small + slack >= expected && large - small <= expected + slack,
                "16 MiB read \(small), 64 MiB read \(large); the difference should be about \(expected)")
    }

    @Test("on macOS the Darwin physical footprint peak agrees with the resident-size peak for a known allocation")
    func footprintCrossCheck() throws {
        #if os(macOS)
        let result = try ProbeLauncher.run(["--selftest-allocate", "64"])
        #expect(try result.text("xcheck_metric") == "phys_footprint_peak")
        let delta = try result.number("xcheck_delta")
        #expect(delta >= UInt64(Double(mib(64)) * 0.97) && delta <= mib(64) + ProbeBudget.selftestToleranceAbove,
                "footprint delta \(delta) for a 64 MiB allocation. \(result.line)")
        #endif
    }

    @Test("the probe fails loudly: a child that exits non-zero, prints nothing, or prints garbage is an error, never a pass")
    func harnessFailsLoudly() {
        let shell = URL(fileURLWithPath: "/bin/sh")
        #expect(throws: ProbeError.self) { try ProbeLauncher.run(["-c", "echo boom >&2; exit 3"], executable: shell) }
        #expect(throws: ProbeError.self) { try ProbeLauncher.run(["-c", "echo nothing useful"], executable: shell) }
        #expect(throws: ProbeError.self) { try ProbeLauncher.run(["-c", "echo probe=1 junk"], executable: shell) }
        #expect(throws: ProbeError.self) {
            try ProbeLauncher.run([], executable: URL(fileURLWithPath: "/nonexistent/extraction-probe"))
        }
    }

    @Test("an unknown document or option is refused with a non-zero exit")
    func refusesUnknownArguments() {
        #expect(throws: ProbeError.self) { try ProbeLauncher.run(["--document", "no-such-document"]) }
        #expect(throws: ProbeError.self) { try ProbeLauncher.run(["--bogus"]) }
    }
}

#else

/// iOS and visionOS cannot spawn processes, so the probe test cannot run there. It is recorded as disabled, with the reason, so
/// the run reports a skip rather than a silent pass.
@Suite("Memory probe: budget in a fresh process")
struct ProbeBudgetTests {
    @Test("the fresh-process memory budget (needs Foundation Process)",
          .disabled("this platform cannot spawn child processes; the budget is asserted on macOS and Linux"))
    func budget() {
        #expect(Bool(false), "this test is disabled on this platform; if it ever runs here it must fail, not pass")
    }
}

#endif
