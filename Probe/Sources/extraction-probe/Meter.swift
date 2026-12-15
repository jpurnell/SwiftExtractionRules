import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Reads the process's peak memory, in bytes, with the same call on every platform.
///
/// **The primary metric is `ru_maxrss`**, the peak resident set size from `getrusage(RUSAGE_SELF)`. The kernel reports it in
/// **bytes on macOS** and in **kilobytes on Linux**; ``peakResidentBytes()`` normalises both to bytes, so every number the probe
/// prints is bytes.
///
/// `ru_maxrss` is monotone: it is a high-water mark, and it never falls. A *delta* of two readings is therefore the growth of
/// the high-water mark between them, which is exactly the figure a *peak* budget needs ("this operation may raise the
/// process's peak by at most so much"). It is not the live size, so it must not be used to ask whether memory is released; that
/// is a different question (leaks, soak), and a different metric. Because the probe is a fresh process that does nothing else,
/// the baseline is the process's own start-up cost and the delta is the operation's.
///
/// **On Linux the primary metric is `VmHWM`** (the same kernel quantity for the process's own address space, from
/// `/proc/self/status`), not `ru_maxrss`, because `ru_maxrss` is inherited across `exec` and can be pinned at the launcher's peak;
/// see ``Meter/baselineBytes()``. The probe labels the metric it used (`metric=`), and prints the raw `ru_maxrss` as the cross-check.
///
/// **The cross-check** is a second reading of the same quantity from a different kernel interface, so a unit or interface
/// mistake in the primary cannot go unseen. On macOS it is the Darwin physical-footprint peak, `ledger_phys_footprint_peak`
/// from `task_info(TASK_VM_INFO)`, which counts compressed and dirty pages rather than resident ones and is what Xcode and
/// Instruments show. On Linux it is `VmHWM` from `/proc/self/status`, the kernel's own peak resident size (in kilobytes).
enum Meter {
    /// The peak resident size, in bytes, or `nil` if the call fails.
    static func peakResidentBytes() -> UInt64? {
        var usage = rusage()
        #if canImport(Darwin)
        let who = RUSAGE_SELF
        #else
        // Glibc imports the constant as an enumeration case; the function takes the underlying integer.
        let who = __rusage_who_t(RUSAGE_SELF.rawValue)
        #endif
        guard getrusage(who, &usage) == 0, usage.ru_maxrss >= 0 else { return nil }
        let raw = UInt64(usage.ru_maxrss)
        #if canImport(Darwin)
        return raw
        #else
        let (bytes, overflow) = raw.multipliedReportingOverflow(by: 1024)
        return overflow ? nil : bytes
        #endif
    }

    /// The reading the baseline is taken from.
    ///
    /// On macOS this is ``peakResidentBytes()``. On Linux it is the kernel's `VmHWM`, the high-water mark of the process's own
    /// address space, because `ru_maxrss` **is inherited across `exec`**: the kernel folds the pre-exec address space's peak
    /// into it, and a child started with `posix_spawn` (which Foundation's `Process` uses) shares its parent's address space
    /// until the exec, so a probe launched by a large test runner starts with the *runner's* peak in `ru_maxrss` and a
    /// baseline read from it would be too high by that much, shrinking every delta. `VmHWM` belongs to the new address space and
    /// starts at the probe's own start-up cost. The peak is `VmHWM` too (``peakBytes()``), for the same reason: an inherited
    /// `ru_maxrss` can sit above everything a small run reaches. The probe reports `inherited`, how far the raw value started above.
    static func baselineBytes() -> UInt64? {
        #if canImport(Darwin)
        return peakResidentBytes()
        #else
        return processStatusKilobytes("VmHWM:").map { $0 * 1024 } ?? peakResidentBytes()
        #endif
    }

    /// The primary peak, in bytes: `ru_maxrss` on macOS and `VmHWM` on Linux, for the reason ``baselineBytes()`` gives: on Linux the
    /// kernel's `ru_maxrss` can sit at the launcher's peak for the whole life of the probe (a test runner whose peak exceeds what a
    /// small run reaches), so it cannot measure a run that stays below it, while `VmHWM` always can.
    static func peakBytes() -> UInt64? {
        #if canImport(Darwin)
        return peakResidentBytes()
        #else
        return processStatusKilobytes("VmHWM:").map { $0 * 1024 } ?? peakResidentBytes()
        #endif
    }

    /// The name of the primary metric on this platform.
    static var primaryMetric: String {
        #if canImport(Darwin)
        return "ru_maxrss"
        #else
        return "VmHWM"
        #endif
    }

    /// The name of the cross-check metric on this platform.
    static var crossCheckMetric: String {
        #if canImport(Darwin)
        return "phys_footprint_peak"
        #else
        return "ru_maxrss"
        #endif
    }

    /// The cross-check peak, in bytes, or `nil` where this platform has none or the read fails.
    static func crossCheckPeakBytes() -> UInt64? {
        #if canImport(Darwin)
        // The structure is packed on 4-byte boundaries, so the 64-bit field is read from the raw words at its offset rather
        // than through the imported (aligned) layout.
        guard let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \.ledger_phys_footprint_peak) else { return nil }
        let wordCount = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var words = [integer_t](repeating: 0, count: wordCount)
        var count = mach_msg_type_number_t(wordCount)
        guard task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS else { return nil }
        let index = offset / MemoryLayout<integer_t>.size
        guard index + 1 < words.count else { return nil }
        return UInt64(words[index + 1]) << 32 | UInt64(UInt32(bitPattern: words[index]))
        #else
        // The raw kernel value, which on Linux can include the launcher's peak (see ``baselineBytes()``): informational, and the
        // reason the primary metric there is VmHWM.
        return peakResidentBytes()
        #endif
    }
}

#if !canImport(Darwin)
/// One `Kb` field of `/proc/self/status` (for example `VmHWM:`), in kilobytes, or `nil`. `/proc` files report a size of zero,
/// and Foundation's whole-file readers trust the reported size, so the file is read with `fopen` and `fgets` until end of file.
func processStatusKilobytes(_ field: String) -> UInt64? {
    guard let file = fopen("/proc/self/status", "r") else { return nil }
    defer { fclose(file) }
    var buffer = [CChar](repeating: 0, count: 512)
    while fgets(&buffer, Int32(buffer.count), file) != nil {
        let line = String(cString: buffer)
        guard line.hasPrefix(field), let digits = line.dropFirst(field.count).split(whereSeparator: \.isWhitespace).first else { continue }
        return UInt64(digits)
    }
    return nil
}
#endif

/// The build configuration, operating system and architecture, as the result line labels them.
enum Platform {
    static var configuration: String {
        #if DEBUG
        return "debug"
        #else
        return "release"
        #endif
    }

    static var os: String {
        #if os(macOS)
        return "macos"
        #elseif os(Linux)
        return "linux"
        #elseif os(iOS)
        return "ios"
        #elseif os(visionOS)
        return "visionos"
        #else
        return "other"
        #endif
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "other"
        #endif
    }
}
