import ExtractionProbeSupport
import Foundation
import SwiftExtractionRules

// extraction-probe: the fresh-process memory probe.
//
// One run measures one operation in a process that has done nothing else, and prints exactly ONE result line of `key=value`
// pairs on standard output (format version `probe=1`; every number is bytes except `seconds` and `fuel`):
//
//   probe=1 mode=extract document=<name> config=<debug|release> os=<os> arch=<arch> metric=ru_maxrss unit=bytes
//   baseline=<n> inherited=<n> contaminated=<0|1> built=<n> peak=<n> delta=<n> run_delta=<n> xcheck_metric=<name> xcheck_baseline=<n> xcheck_peak=<n> xcheck_delta=<n>
//   fuel=<n> seconds=<x> outcome=<ok|failure>
//
// (one line; wrapped above). `baseline` is the peak resident size BEFORE the document is built or read; `built` is the same
// high-water mark after it is built, before the extractor runs; `peak` is after the run; `delta = peak - baseline` (the whole
// job, input included) and `run_delta = peak - built` (the extractor's own cost, with the input already held by the caller,
// which is what the proposal's 40 MB budget has always meant).
//
// Options (exactly one mode):
//   --document <name>          a named reference document (default: the one the budget is calibrated on)
//   --file <path>              a real captured snapshot instead; the path is read, never printed
//   --selftest-allocate <MiB>  validate the meter: allocate and touch a known number of MiB, report the same line shape
//
// Exit status: 0 with the line on success; 2 for a usage error; 1 if the reference document does not extract (a measurement
// of a broken run is never printed as a result).

enum Mode {
    case document(String)
    case file(String)
    case selftest(Int)
}

func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("extraction-probe: \(message)\n".utf8))
    exit(status)
}

func parse(_ arguments: [String]) -> Mode {
    var rest = arguments[...]
    var mode: Mode?
    while let option = rest.popFirst() {
        guard mode == nil else { fail("only one of --document, --file and --selftest-allocate may be given", status: 2) }
        guard let value = rest.popFirst() else { fail("\(option) needs a value", status: 2) }
        switch option {
        case "--document":
            guard ReferenceDocument.names.contains(value) else {
                fail("unknown document; known: \(ReferenceDocument.names.joined(separator: ", "))", status: 2)
            }
            mode = .document(value)
        case "--file": mode = .file(value)
        case "--selftest-allocate":
            guard let mebibytes = Int(value), mebibytes > 0, mebibytes <= 4096 else {
                fail("--selftest-allocate needs a whole number of MiB from 1 to 4096", status: 2)
            }
            mode = .selftest(mebibytes)
        default: fail("unknown option \(option)", status: 2)
        }
    }
    return mode ?? .document(ReferenceDocument.defaultName)
}

/// Allocates `mebibytes` MiB, writes every byte (so every page is resident) and returns a checksum read back from the buffer,
/// then releases it. The buffer is heap memory from the allocator, written with a non-zero value and read back into a value
/// that is printed, so the compiler can neither elide the allocation nor leave the pages untouched. The caller reads the peak
/// BEFORE this returns' deallocation matters: the peak is a high-water mark, so freeing afterwards does not lower it.
func allocateAndTouch(mebibytes: Int) -> UInt64 {
    let count = mebibytes << 20
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
    buffer.initialize(repeating: 0xA5, count: count)
    var checksum: UInt64 = 0
    var offset = 0
    while offset < count {
        checksum &+= UInt64(buffer[offset])
        offset += 4096
    }
    buffer.deallocate()
    return checksum
}

func makeExtractor() -> Extractor {
    let made = Result { try ReferenceDocument.extractor() }
    switch made {
    case .success(let extractor): return extractor
    case .failure(let error): fail("the reference program was refused (\(error))", status: 1)
    }
}

/// Reads the file at `path`. The path itself is never printed, only the fact of failure.
func readFile(_ path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: path) else { fail("the file could not be read", status: 2) }
    return data
}

/// A duration in seconds as a fixed four-place decimal, in integer arithmetic (no locale, no C format string, no float).
func fixed4(_ duration: Duration) -> String {
    let components = duration.components
    let tenThousandths = max(components.seconds, 0) * 10_000 + max(components.attoseconds, 0) / 100_000_000_000_000
    let fraction = String(tenThousandths % 10_000)
    return "\(tenThousandths / 10_000)." + String(repeating: "0", count: 4 - fraction.count) + fraction
}

func line(_ pairs: [(String, String)]) -> String {
    pairs.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
}

let mode = parse(Array(CommandLine.arguments.dropFirst()))

// The baseline comes first: before any document is built or file read.
guard let baseline = Meter.baselineBytes(), let startingPeak = Meter.peakResidentBytes() else { fail("getrusage failed", status: 1) }
let crossBaseline = Meter.crossCheckPeakBytes()

var label = ""
var built = baseline
var fuel = 0
var seconds = "0.0000"
var outcome = "ok"
var extra: [(String, String)] = []
var modeName = "extract"

switch mode {
case .selftest(let mebibytes):
    modeName = "selftest"
    label = "allocate-\(mebibytes)mib"
    let checksum = allocateAndTouch(mebibytes: mebibytes)
    extra = [("checksum", String(checksum))]
case .document(let name):
    label = name
    guard let data = ReferenceDocument.document(named: name) else { fail("unknown document", status: 2) }
    built = max(Meter.peakResidentBytes() ?? baseline, baseline)
    let extractor = makeExtractor()
    let clock = ContinuousClock()
    var measurement: ExtractionMeasurement?
    let elapsed = clock.measure { measurement = extractor.measure(data, parameters: ReferenceDocument.parameters) }
    seconds = fixed4(elapsed)
    guard let measurement, case .success = measurement.result else { fail("the reference document did not extract", status: 1) }
    fuel = measurement.fuelUsed
case .file(let path):
    label = "file"
    let data = readFile(path)
    built = max(Meter.peakResidentBytes() ?? baseline, baseline)
    let extractor = makeExtractor()
    let clock = ContinuousClock()
    var measurement: ExtractionMeasurement?
    let elapsed = clock.measure { measurement = extractor.measure(data, parameters: ReferenceDocument.parameters) }
    seconds = fixed4(elapsed)
    if let measurement {
        fuel = measurement.fuelUsed
        if case .failure = measurement.result { outcome = "failure" }
    }
}

guard let peak = Meter.peakResidentBytes() else { fail("getrusage failed", status: 1) }
let crossPeak = Meter.crossCheckPeakBytes()
let delta = peak > baseline ? peak - baseline : 0
// `inherited` is how much higher the kernel's peak was at start than the process's own baseline (Linux: the parent's peak,
// carried across exec). `contaminated=1` means the run never rose above it, so the delta says nothing about the run.
let inherited = startingPeak > baseline ? startingPeak - baseline : 0
let contaminated = inherited > 0 && peak <= startingPeak
let runDelta = peak > built ? peak - built : 0
func text(_ value: UInt64?) -> String { value.map(String.init) ?? "na" }
let crossDelta: UInt64? = {
    guard let crossBaseline, let crossPeak else { return nil }
    return crossPeak > crossBaseline ? crossPeak - crossBaseline : 0
}()

let result = line([
    ("probe", "1"), ("mode", modeName), ("document", label), ("config", Platform.configuration), ("os", Platform.os),
    ("arch", Platform.architecture), ("metric", "ru_maxrss"), ("unit", "bytes"),
    ("baseline", String(baseline)), ("inherited", String(inherited)), ("contaminated", contaminated ? "1" : "0"), ("built", String(built)), ("peak", String(peak)), ("delta", String(delta)), ("run_delta", String(runDelta)),
    ("xcheck_metric", Meter.crossCheckMetric), ("xcheck_baseline", text(crossBaseline)), ("xcheck_peak", text(crossPeak)),
    ("xcheck_delta", text(crossDelta)),
    ("fuel", String(fuel)), ("seconds", seconds), ("outcome", outcome),
] + extra)
FileHandle.standardOutput.write(Data((result + "\n").utf8))
