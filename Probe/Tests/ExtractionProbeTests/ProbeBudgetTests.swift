import Foundation
import SwiftResourceMeter
import SwiftResourceMeterRunner
import Testing

#if os(macOS) || os(Linux)

private final class Anchor {}

private let mebibyte: UInt64 = 1 << 20
private let budgetID = "extraction.realistic-8mib"
private let document = "realistic-8mib"

private func runner() throws -> ProbeRunner {
    ProbeRunner(executable: try ProbeRunner.locate("extraction-probe", anchors: ProbeLocator.anchors(for: Anchor.self)))
}

/// `resource-budget.json` at the repository root: the declaration this test reads as data, and the one a checker reads.
private func declaredBudget() throws -> BudgetInventory.Entry {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let inventory = try BudgetInventory.load(root.appendingPathComponent("resource-budget.json"))
    return try #require(inventory.budgets.first { $0.id == budgetID }, "resource-budget.json declares no budget \(budgetID)")
}

/// The time reference one run measured around itself, which the probe carries in the line as `x_ref_before_ns` and `x_ref_after_ns`.
private func reference(of run: ResourceMeasurement) throws -> TimeReference {
    let before = try #require(run.extras["ref_before_ns"].flatMap { UInt64($0) }, "no ref_before_ns in \(run.line)")
    let after = try #require(run.extras["ref_after_ns"].flatMap { UInt64($0) }, "no ref_after_ns in \(run.line)")
    return TimeReference(beforeNanoseconds: before, afterNanoseconds: after)
}

/// The extraction budget, measured in a fresh process by the meter (see `resource-budget.json`).
@Suite("Extraction probe: the declared budget in a fresh process", .serialized)
struct ProbeBudgetTests {
    @Test("the probe prints one meter line: named for the document, with a built mark, the fuel and the time reference")
    func resultLineFormat() throws {
        let run = try runner().run(["--document", document])
        #expect(run.name == document)
        #expect(run.outcome == .ok)
        #expect(run.metric == (run.os == "linux" ? "VmHWM" : "ru_maxrss"))
        #expect(!run.os.isEmpty && !run.architecture.isEmpty)
        let delta = try run.delta()
        let runDelta = try #require(try run.runDelta(), "the probe must mark `built`: runDelta needs it")
        #expect(runDelta <= delta)
        #expect(try #require(run.extras["fuel"].flatMap { UInt64($0) }) > 0)
        #expect(run.cpuNanoseconds > 0 && run.wallNanoseconds > 0)
        #expect(try reference(of: run).nanoseconds > 0)
        #expect(try ResultLine.parse(run.line) == run)
    }

    @Test("the declaration carries over the memory ceilings the probe has always asserted")
    func declarationCarriesTheMemoryCeilings() throws {
        let entry = try declaredBudget()
        #expect(entry.marks == ["built"])
        func limit(_ quantity: Quantity, _ configuration: BuildConfiguration) -> UInt64? {
            entry.ceilings.first { $0.quantity == quantity && $0.configuration == configuration }?.limit
        }
        #expect(limit(.runDelta, .release) == 40_000_000)
        #expect(limit(.delta, .release) == 50_000_000)
        #expect(limit(.delta, .debug) == 120_000_000)
        #expect(entry.ceilings.contains { $0.quantity == .cpuTime && $0.ratio != nil && $0.configuration == .release },
                "the time ceilings are relative to a reference, so no absolute time is asserted")
        #expect(entry.ceilings.contains { $0.quantity == .cpuTime && $0.ratio != nil && $0.configuration == .debug })
    }

    @Test("the least of five fresh-process runs stays within every ceiling declared for the build configuration")
    func declaredBudgetEndToEnd() throws {
        let entry = try declaredBudget()
        let runs = try runner().runSet(["--document", document], runs: 5)
        let configuration = try #require(runs.first).configuration
        // One reference per run, but a verdict takes one: the quietest run's own, so the minimum time is compared with
        // the reference that was measured around that very run.
        let quietest = try #require(runs.min { $0.cpuNanoseconds < $1.cpuNanoseconds })
        let verdict = entry.budget.evaluate(runs, reference: try reference(of: quietest))
        print("PROBE \(configuration.rawValue) \(verdict)")
        #expect(verdict.passed, "\(verdict)")
        let declared = entry.ceilings.filter { $0.configuration == configuration }.count
        #expect(verdict.findings.count == declared, "every declared ceiling for \(configuration.rawValue) must be asserted, none skipped: \(verdict)")
        #expect(verdict.notMeasured.isEmpty, "\(verdict)")
    }

    @Test("the meter reads a known allocation in this probe, independent of the extractor")
    func selftestKnownAllocation() throws {
        try runner().verifyMeter(mebibytes: 64, tolerance: 0.05)
        try runner().verifyMeter(mebibytes: 16, tolerance: 0.1)
    }

    @Test("the meter's slope is right: 48 MiB more allocated reads as 48 MiB more growth")
    func selftestSlope() throws {
        let small = try runner().run(["--selftest-allocate", "16"]).delta()
        let large = try runner().run(["--selftest-allocate", "64"]).delta()
        let slack = 3 * mebibyte
        #expect(large > small && large - small + slack >= 48 * mebibyte && large - small <= 48 * mebibyte + slack,
                "16 MiB read \(small), 64 MiB read \(large); the difference should be about \(48 * mebibyte)")
    }

    @Test("on macOS the Darwin physical footprint peak agrees with the resident-size peak for a known allocation")
    func footprintCrossCheck() throws {
        #if os(macOS)
        let run = try runner().run(["--selftest-allocate", "64"])
        let cross = try #require(run.crossCheck, "macOS has a cross-check")
        #expect(cross.metric == "phys_footprint_peak")
        let delta = cross.peakBytes - cross.baselineBytes
        #expect(delta >= UInt64(Double(64 * mebibyte) * 0.97) && delta <= 64 * mebibyte + 4 * mebibyte,
                "footprint delta \(delta) for a 64 MiB allocation. \(run.line)")
        #endif
    }

    @Test("a document that does not extract is outcome=failure and fails the budget: never a data point")
    func failedExtractionFailsTheBudget() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("extraction-probe-\(UUID().uuidString).json")
        try Data("{\"data\": [1, 2".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let run = try runner().run(["--file", file.path])
        #expect(run.outcome == .failure)
        let verdict = try declaredBudget().budget.evaluate([run], reference: try reference(of: run))
        #expect(!verdict.passed, "\(verdict)")
        #expect(!verdict.problems.isEmpty)
    }

    @Test("an unknown document or option is refused with exit status 2 and no measurement")
    func refusesUnknownArguments() throws {
        for arguments in [["--document", "no-such-document"], ["--bogus"], ["--document"], ["--file", "/nonexistent/snapshot.json"]] {
            do {
                _ = try runner().run(arguments)
                Issue.record("arguments \(arguments) were accepted")
            } catch let error as ProbeError {
                guard case .exitedNonZero(let status, _) = error else {
                    Issue.record("arguments \(arguments): expected exitedNonZero, got \(error)")
                    continue
                }
                #expect(status == 2, "arguments \(arguments): status \(status)")
            }
        }
    }
}

#endif
