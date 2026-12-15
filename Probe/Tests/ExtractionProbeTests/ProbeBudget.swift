/// Every budget constant for the memory probe, in one place.
///
/// The asserted figure is the **minimum** of ``runs`` fresh-process runs of `extraction-probe`: the growth of the process's
/// peak resident size (``metric``, in ``unit``) between a baseline taken before the reference document is built and the end of
/// one extraction. The minimum, not the median, because the noise on a peak is one-sided (a loaded machine, a larger
/// allocator arena or a page that was not returned can only raise it), so the least of five runs is the closest to the cost the
/// code itself imposes, and a regression raises every run, the minimum included.
enum ProbeBudget {
    /// The metric the ceilings are written in: `ru_maxrss` from `getrusage(RUSAGE_SELF)`, normalised to bytes by the probe
    /// (the kernel reports bytes on macOS and kilobytes on Linux). It is a high-water mark, so the delta is the growth of the
    /// high-water mark, the right figure for a peak budget.
    /// On Linux the probe uses `VmHWM` instead (the same quantity for the process's own address space; `ru_maxrss` is inherited
    /// across `exec` there), and says so in `metric=`.
    static let metric = "ru_maxrss"

    /// The unit of every number in this file and in the probe's result line.
    static let unit = "bytes"

    /// The reference document the ceilings were calibrated on; passed to the probe as `--document`.
    static let document = "realistic-8mib"

    /// How many fresh processes are run; the assertion is on the least delta, and all of them are printed.
    static let runs = 5

    /// The ceiling in a release build on `run_delta`: the extractor's own growth of the peak, with the input document already
    /// held by the caller. This is the proposal's 40 MB budget, with the meaning it has always had. Asserted only when the
    /// probe reports `config=release`.
    static let releaseRunCeiling: UInt64 = 40_000_000

    /// The ceiling in a release build on `delta`: the whole job's growth of the peak, from before the document is built, so the
    /// input's own bytes are included. Calibrated; see ``calibration``.
    static let releaseTotalCeiling: UInt64 = 50_000_000

    /// A debug build is slower and allocates more, and is not what ships; it records its figure and asserts only that the
    /// number is sane (an order of magnitude over the budget would be a different kind of bug).
    static let debugSanityCeiling: UInt64 = 120_000_000

    /// The delta the meter itself must report, within ``selftestToleranceBelow`` under and ``selftestToleranceAbove`` over, for
    /// a probe that allocates and touches a known number of MiB. Below: 3 percent, because the kernel may compress or trim
    /// resident pages on a loaded machine while the buffer is being filled. Above: 4 MiB, because the baseline is taken
    /// before the result line's own strings and the runtime's lazily initialised state are allocated.
    static let selftestToleranceBelow = 0.03
    static let selftestToleranceAbove: UInt64 = 4 << 20

    /// How the ceilings were calibrated (update with the numbers when recalibrating).
    ///
    /// Calibrated 2026-12-15: Apple silicon (arm64), macOS, Swift 6.4.3, release build, 20 fresh-process runs on a machine under
    /// heavy load (load average above 40). Release, `run_delta`: minimum 34.68 MB, median 34.89 MB, maximum 34.95 MB, so the
    /// 40 MB ceiling leaves 13 percent. Release, `delta`: minimum 43.22 MB, median 43.43 MB, maximum 43.50 MB, so the 50 MB
    /// ceiling leaves 15 percent. The spread over 20 runs is 0.26 MB (0.6 percent); the margin is for the toolchain and platform
    /// differences, not for noise. Linux, x86_64, Swift 6.4.3, release, 20 runs: `run_delta` minimum 35.10 MB, maximum 35.44 MB;
    /// `delta` minimum 44.25 MB, median 44.44 MB, maximum 44.71 MB (the same ceilings leave 12 percent on Linux, where the
    /// process's resident size is counted a little differently). Recalibrate on a toolchain or document change, and record the
    /// new runs here.
    static let calibration = "Apple silicon macOS and x86_64 Linux, Swift 6.4.3, release, 20 runs each, 2026-12-15 (see above)"
}
