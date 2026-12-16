import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// A reference for time assertions: how long a fixed, deterministic piece of CPU work takes in this process, now.
///
/// An absolute time bound ("under 1.5 s") says nothing true about a machine that is busy, slower, or a different
/// architecture; it has failed when the host's load average was in the hundreds. A bound relative to a reference
/// measured in the same process, immediately before and after the operation, moves with the machine: if the
/// machine is twice as slow, so is the reference, and the ratio holds. The absolute figures are still printed,
/// as information.
///
/// Both the operation and the reference are timed in CPU time of the calling thread (`CLOCK_THREAD_CPUTIME_ID`:
/// user plus system), not wall time, so time spent waiting for a core is not counted against either. It is the
/// thread's, not the process's: the test runner runs other suites on other threads at the same time, and their
/// CPU time would otherwise be counted into the operation (it was, in the first version of this file, and a
/// full debug run failed on it). Every caller times a synchronous call, so the thread does not change.
enum TimeReference {
    /// Steps of the reference loop. About 25 ms in a release build; a debug build is much slower per step, so it
    /// runs fewer (the ratio is taken per step where the operation is per unit of work).
    #if DEBUG
    static let steps = 1_000_000
    #else
    static let steps = 20_000_000
    #endif

    /// The calling thread's CPU time (user plus system) in seconds.
    static func cpuSeconds() -> Double {
        var spec = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spec) == 0 else { return 0 }
        return Double(spec.tv_sec) + Double(spec.tv_nsec) / 1e9
    }

    /// CPU seconds one run of `body` takes.
    static func cpuSeconds(of body: () -> Void) -> Double {
        let start = cpuSeconds()
        body()
        return cpuSeconds() - start
    }

    /// The table the reference loop reads: 4 KiB, filled from a fixed seed, so every run does the same work.
    private static let table: [UInt8] = {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        return (0..<4096).map { _ in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }()

    /// The fixed workload: an xorshift generator whose every step also folds in a data-dependent table lookup.
    /// The result depends on every step, and the caller must use it, so the loop cannot be removed.
    @inline(never)
    static func work(steps: Int, seed: UInt64) -> UInt64 {
        var state = seed
        var sum: UInt64 = 0
        table.withUnsafeBufferPointer { table in
            for _ in 0..<steps {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                sum = sum &+ UInt64(table[Int(truncatingIfNeeded: state ^ sum) & 4095])
            }
        }
        return sum &+ state
    }

    /// The reference's CPU seconds: best of five runs of `steps` steps.
    static func referenceSeconds() -> Double {
        var best = Double.infinity
        var sink: UInt64 = 0
        for run in 0..<5 {
            let seed = UInt64(run &+ 1) &* 0x2545_F491_4F6C_DD1D
            best = min(best, cpuSeconds { sink = sink &+ work(steps: steps, seed: seed) })
        }
        // The sink is read so that the work is observable; a result of zero would mean the loop did nothing.
        return sink == 0 ? .infinity : best
    }

    /// The reference measured before and after an operation.
    struct Bracket {
        var before: Double
        var after: Double

        /// The larger of the two: a load spike during the operation shows in at least one of them.
        var seconds: Double { max(before, after) }

        /// Nanoseconds one reference step takes.
        var nanosecondsPerStep: Double { seconds / Double(TimeReference.steps) * 1e9 }
    }

    /// Runs `operation` between two measurements of the reference.
    static func bracket<T>(_ operation: () -> T) -> (value: T, reference: Bracket) {
        let before = referenceSeconds()
        let value = operation()
        let after = referenceSeconds()
        return (value, Bracket(before: before, after: after))
    }
}
