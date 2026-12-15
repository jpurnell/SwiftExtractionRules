import Foundation
#if os(macOS) || os(Linux)
import ProcessKernel
#endif

#if os(macOS) || os(Linux)

/// Why a probe run could not produce a figure. Every case fails the test; none is a skip.
enum ProbeError: Error, CustomStringConvertible {
    case executableNotFound(searched: [String])
    case launchFailed(String)
    case timedOut(output: String)
    case exitedNonZero(status: Int32, output: String)
    case noResultLine(output: String)
    case malformedResultLine(String)
    case missingKey(String, line: String)

    var description: String {
        switch self {
        case .executableNotFound(let searched):
            return "extraction-probe was not found; it must be built before the test runs. Searched: \(searched.joined(separator: ", "))"
        case .timedOut(let output): return "extraction-probe did not finish within its time limit and was terminated. Output so far: \(output)"
        case .launchFailed(let reason): return "extraction-probe could not be launched: \(reason)"
        case .exitedNonZero(let status, let output): return "extraction-probe exited with status \(status). Output: \(output)"
        case .noResultLine(let output): return "extraction-probe printed no result line (a line starting with \"probe=\"). Output: \(output)"
        case .malformedResultLine(let line): return "extraction-probe printed a malformed result line: \(line)"
        case .missingKey(let key, let line): return "the result line has no \"\(key)\" (or it is not a number): \(line)"
        }
    }
}

/// One parsed result line: `key=value` pairs separated by spaces.
struct ProbeResult {
    let line: String
    let fields: [String: String]

    /// Parses the single line the probe prints. A field without `=` is an error, so a format change fails loudly.
    init(line: String) throws {
        var fields: [String: String] = [:]
        for part in line.split(separator: " ") {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, !pair[0].isEmpty else { throw ProbeError.malformedResultLine(line) }
            fields[String(pair[0])] = String(pair[1])
        }
        self.line = line
        self.fields = fields
    }

    func text(_ key: String) throws -> String {
        guard let value = fields[key] else { throw ProbeError.missingKey(key, line: line) }
        return value
    }

    func number(_ key: String) throws -> UInt64 {
        guard let value = fields[key], let number = UInt64(value) else { throw ProbeError.missingKey(key, line: line) }
        return number
    }
}

/// Finds and runs the probe executable.
///
/// **Locating the executable under `swift test`.** SwiftPM builds the probe into the same products directory as the test
/// bundle (the test target depends on it, so it is always built first). The directory is found from three anchors, because
/// the test host differs: on macOS the test bundle is `<products>/<Package>PackageTests.xctest`, so the parent of
/// `Bundle(for:)` is the products directory; on Linux the test binary is `<products>/<Package>PackageTests.xctest` itself and
/// `CommandLine.arguments[0]` is its path; `Bundle.main` is a third anchor for a runner that lives beside the test bundle. Each
/// anchor is tried in turn, with and without symlink resolution. This does not depend on the source file's location, and it
/// follows the configuration (debug or release) because the products directory does. If no candidate holds an executable
/// file, the test fails with every path it looked at; it never skips.
enum ProbeLauncher {
    private final class Anchor {}

    static let executableName = "extraction-probe"

    static func candidateDirectories() -> [URL] {
        var anchors: [URL] = [
            Bundle(for: Anchor.self).bundleURL.deletingLastPathComponent(),
            Bundle.main.bundleURL.deletingLastPathComponent(),
        ]
        if let first = CommandLine.arguments.first {
            anchors.append(URL(fileURLWithPath: first).deletingLastPathComponent())
        }
        var seen = Set<String>()
        var result: [URL] = []
        for anchor in anchors {
            for url in [anchor, anchor.resolvingSymlinksInPath()] where seen.insert(url.path).inserted {
                result.append(url)
            }
        }
        return result
    }

    static func locate() throws -> URL {
        let directories = candidateDirectories()
        for directory in directories {
            let candidate = directory.appendingPathComponent(executableName)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        throw ProbeError.executableNotFound(searched: directories.map { $0.appendingPathComponent(executableName).path })
    }

    /// Runs `executable` with `arguments` as a child through `ProcessKernel` (both pipes drained concurrently, a deadline that
    /// terminates the process group) and returns the one result line. The kernel reports a timeout as exit code 124.
    static func run(_ arguments: [String], executable: URL? = nil) throws -> ProbeResult {
        let url = try executable ?? locate()
        let finished: ProcessRunner.Output
        do {
            finished = try ProcessRunner.run(url.path, arguments: arguments, mergeStderr: true, timeout: 120)
        } catch {
            throw ProbeError.launchFailed(String(describing: error))
        }
        let output = finished.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard finished.exitCode != 124 else { throw ProbeError.timedOut(output: output) }
        guard finished.exitCode == 0 else { throw ProbeError.exitedNonZero(status: finished.exitCode, output: output) }
        let lines = output.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("probe=") }
        guard lines.count == 1, let line = lines.first else { throw ProbeError.noResultLine(output: output) }
        return try ProbeResult(line: String(line))
    }

    /// The probe's `delta` for `runs` fresh processes, all of them in order.
    static func deltas(_ arguments: [String], runs: Int) throws -> [UInt64] {
        try (0..<runs).map { _ in try run(arguments).number("delta") }
    }
}

#endif
