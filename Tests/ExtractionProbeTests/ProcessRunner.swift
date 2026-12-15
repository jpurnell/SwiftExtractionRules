import Foundation

#if os(macOS) || os(Linux)

/// The one place in this test target that spawns a process, and the repository's declared bounded-I/O kernel.
///
/// What makes it a kernel rather than a convenience: the child's output goes to a temporary file, not a pipe, so a chatty child
/// can never fill a pipe buffer and block while the parent waits; the wait is a poll against a deadline, so a hung child costs
/// the test its time limit and not the whole run; and a child that outlives the deadline is terminated, then killed.
enum ProcessRunner {
    struct Finished {
        let status: Int32
        let output: String
        let timedOut: Bool
    }

    /// Runs `executable` with `arguments`, merging stderr into stdout, for at most `timeout` seconds.
    static func run(_ executable: URL, arguments: [String], timeout: TimeInterval) throws -> Finished {
        let capture = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString).out")
        guard FileManager.default.createFile(atPath: capture.path, contents: nil) else {
            throw ProbeError.launchFailed("could not create a capture file")
        }
        defer { removeCapture(capture) }
        let sink = try FileHandle(forWritingTo: capture)
        defer { closeQuietly(sink) }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = sink
        process.standardError = sink
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw ProbeError.launchFailed(String(describing: error)) }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        var timedOut = false
        if process.isRunning {
            timedOut = true
            process.terminate()
            let grace = Date().addingTimeInterval(2)
            while process.isRunning && Date() < grace { Thread.sleep(forTimeInterval: 0.01) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        let data = FileManager.default.contents(atPath: capture.path) ?? Data()
        return Finished(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self), timedOut: timedOut)
    }

    private static func removeCapture(_ url: URL) {
        let removed = Result { try FileManager.default.removeItem(at: url) }
        if case .failure(let error) = removed { FileHandle.standardError.write(Data("could not remove \(url.lastPathComponent): \(error)\n".utf8)) }
    }

    private static func closeQuietly(_ handle: FileHandle) {
        let closed = Result { try handle.close() }
        if case .failure(let error) = closed { FileHandle.standardError.write(Data("could not close the capture file: \(error)\n".utf8)) }
    }
}

#endif
