import Foundation
import Testing
@testable import SwiftExtractionRules

/// Shorthand: the UTF-8 bytes of a string literal.
func bytes(_ text: String) -> Data { Data(text.utf8) }

/// Reads `text` with the given limits and policy, returning the value or the failure. Never throws.
func attempt(
    _ text: String,
    limits: ExtractionLimits = .standard,
    duplicates: DuplicatePolicy = .lastWins
) -> Result<JSONValue, ExtractionFailure> {
    attempt(bytes(text), limits: limits, duplicates: duplicates)
}

/// Reads `data` with the given limits and policy, returning the value or the failure. Never throws.
func attempt(
    _ data: Data,
    limits: ExtractionLimits = .standard,
    duplicates: DuplicatePolicy = .lastWins
) -> Result<JSONValue, ExtractionFailure> {
    do {
        return .success(try BoundedJSON.read(data, limits: limits, duplicates: duplicates))
    } catch {
        return .failure(error)
    }
}

/// A small, fixed-algorithm generator (SplitMix64), so a failing seed reproduces exactly. No system randomness.
struct SeededGenerator: RandomNumberGenerator {
    private(set) var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A test-only JSON serializer, written independently of the reader.
enum TestSerializer {
    static func serialize(_ value: JSONValue, rawNonBMP: Bool = true) -> String {
        var out = ""
        write(value, into: &out, rawNonBMP: rawNonBMP)
        return out
    }

    private static func write(_ value: JSONValue, into out: inout String, rawNonBMP: Bool) {
        switch value {
        case .null: out += "null"
        case .bool(let flag): out += flag ? "true" : "false"
        case .number(let number): out += number.text
        case .string(let text): writeString(text, into: &out, rawNonBMP: rawNonBMP)
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += "," }
                write(item, into: &out, rawNonBMP: rawNonBMP)
            }
            out += "]"
        case .object(let members):
            out += "{"
            for (index, member) in members.enumerated() {
                if index > 0 { out += "," }
                writeString(member.name, into: &out, rawNonBMP: rawNonBMP)
                out += ":"
                write(member.value, into: &out, rawNonBMP: rawNonBMP)
            }
            out += "}"
        }
    }

    private static func writeString(_ text: String, into out: inout String, rawNonBMP: Bool) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case _ where scalar.value < 0x20:
                out += "\\u" + hex4(scalar.value)
            case _ where scalar.value > 0xFFFF && !rawNonBMP:
                let offset = scalar.value - 0x10000
                out += "\\u" + hex4(0xD800 + (offset >> 10)) + "\\u" + hex4(0xDC00 + (offset & 0x3FF))
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }

    private static func hex4(_ value: UInt32) -> String {
        let digits = String(value, radix: 16, uppercase: false)
        return String(repeating: "0", count: 4 - digits.count) + digits
    }
}

/// The directory holding the vendored JSONTestSuite files.
let jsonTestSuiteDirectory: URL = (Bundle.module.resourceURL ?? Bundle.module.bundleURL).appendingPathComponent("Fixtures/JSONTestSuite")

/// Current `phys_footprint` of this process in bytes, and its peak, where the platform reports them.
///
/// The Mach call fills a buffer of 32-bit words; the two 64-bit fields are reassembled from their word offsets in
/// `task_vm_info_data_t`, so no pointer is ever held outside the call.
func physicalFootprint() -> (current: UInt64, peak: UInt64)? {
    #if canImport(Darwin)
    guard let currentOffset = MemoryLayout<task_vm_info_data_t>.offset(of: \.phys_footprint),
          let peakOffset = MemoryLayout<task_vm_info_data_t>.offset(of: \.ledger_phys_footprint_peak)
    else { return nil }
    let wordCount = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
    var words = [integer_t](repeating: 0, count: wordCount)
    var count = mach_msg_type_number_t(wordCount)
    guard task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS else { return nil }
    func read64(_ byteOffset: Int) -> UInt64 {
        let index = byteOffset / MemoryLayout<integer_t>.size
        let low = UInt64(UInt32(bitPattern: words[index]))
        let high = UInt64(UInt32(bitPattern: words[index + 1]))
        return high << 32 | low
    }
    return (read64(currentOffset), read64(peakOffset))
    #else
    return nil
    #endif
}

/// The parent of every suite that measures time or memory or allocates tens of megabytes.
///
/// Swift Testing runs suites in parallel, and `phys_footprint` is the whole process's, so a memory measurement taken
/// while another suite builds an 8 MiB document is wrong. A serialized parent runs everything nested in it one test at a
/// time.
@Suite("Heavy: time and memory measurements", .serialized)
enum HeavyTests {}
