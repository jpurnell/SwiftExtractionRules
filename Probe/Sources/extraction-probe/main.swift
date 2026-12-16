import ExtractionProbeSupport
import Foundation
import SwiftExtractionRules
import SwiftResourceMeter

// extraction-probe: the fresh-process probe for SwiftExtractionRules, on SwiftResourceMeter.
//
// One run measures one operation in a process that does nothing else, and prints exactly ONE result line (`meter=1 ...`, see
// `ResultLine`) on standard output: the peak resident size before the document is built (`baseline`), after it is built and
// before the extractor runs (`built`), and after the run (`peak`); the process's CPU and wall time; and, as the adopter's own
// counters, `x_fuel` (the extractor's fuel used) and the time reference measured immediately before and after the run
// (`x_ref_before_ns`, `x_ref_after_ns`), which is what a relative time ceiling is taken against. `delta` is the whole job, input
// included; `runDelta` is the extractor's own growth with the input already held by the caller, which is what the proposal's
// 40 MB budget has always meant. The budget is declared in `resource-budget.json` (id `extraction.realistic-8mib`).
//
// Options (exactly one mode):
//   --document <name>          a named reference document (default: the one the budget is calibrated on)
//   --file <path>              a real captured snapshot instead; the path is read, never printed
//   --selftest-allocate <MiB>  validate the meter: allocate and touch a known number of MiB, report the same line shape
//
// Exit status: 0 with the line on success; 2 for a usage error; 1 if the reference document does not extract or the meter fails
// (a measurement of a broken run is never printed as a result). `--file` is the exception: a snapshot that does not extract is
// printed with outcome=failure, so the caller can see what was measured and that it was a broken run.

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
            guard let mebibytes = Int(value), MeterSelfTest.mebibyteRange.contains(mebibytes) else {
                fail("--selftest-allocate needs a whole number of MiB from 1 to 4096", status: 2)
            }
            mode = .selftest(mebibytes)
        default: fail("unknown option \(option)", status: 2)
        }
    }
    return mode ?? .document(ReferenceDocument.defaultName)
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

/// Builds the input (the baseline comes first, so the input's own bytes are in `delta`), marks it built, runs the extractor once
/// and finishes the run. The time reference is measured by the caller, outside this interval, so it costs the run nothing.
func measureExtraction(name: String, outcomeOnFailure: Outcome?, input: () -> Data) throws(MeterError) -> ResourceMeasurement {
    var run = try Run.begin()
    let data = input()
    try run.markBuilt()
    let extractor = makeExtractor()
    let measured = extractor.measure(data, parameters: ReferenceDocument.parameters)
    var outcome = Outcome.ok
    if case .failure = measured.result {
        guard let outcomeOnFailure else { fail("the reference document did not extract", status: 1) }
        outcome = outcomeOnFailure
    }
    return try run.finish(name: name, outcome: outcome, extras: ["fuel": String(measured.fuelUsed)])
}

/// The same measurement with the time reference added to its extras: the line is fixed when the run finishes, and the reference
/// measured AFTER the run cannot be known until then.
func adding(_ reference: TimeReference, to measurement: ResourceMeasurement) -> ResourceMeasurement {
    var extras = measurement.extras
    extras["ref_before_ns"] = String(reference.beforeNanoseconds)
    extras["ref_after_ns"] = String(reference.afterNanoseconds)
    return ResourceMeasurement(
        name: measurement.name, configuration: measurement.configuration, os: measurement.os, architecture: measurement.architecture,
        metric: measurement.metric, baselineBytes: measurement.baselineBytes, builtBytes: measurement.builtBytes,
        peakBytes: measurement.peakBytes, inheritedBytes: measurement.inheritedBytes, crossCheck: measurement.crossCheck,
        cpuNanoseconds: measurement.cpuNanoseconds, wallNanoseconds: measurement.wallNanoseconds, outcome: measurement.outcome,
        extras: extras)
}

do {
    switch parse(Array(CommandLine.arguments.dropFirst())) {
    case .selftest(let mebibytes):
        print(try MeterSelfTest.allocate(mebibytes: mebibytes).line)
    case .document(let name):
        let bracketed = try TimeReference.bracket { () throws(MeterError) -> ResourceMeasurement in
            try measureExtraction(name: name, outcomeOnFailure: nil) {
                guard let data = ReferenceDocument.document(named: name) else { fail("unknown document", status: 2) }
                return data
            }
        }
        print(adding(bracketed.reference, to: bracketed.value).line)
    case .file(let path):
        let bracketed = try TimeReference.bracket { () throws(MeterError) -> ResourceMeasurement in
            try measureExtraction(name: "file", outcomeOnFailure: .failure) { readFile(path) }
        }
        print(adding(bracketed.reference, to: bracketed.value).line)
    }
} catch {
    fail("the meter failed: \(error)", status: 1)
}
