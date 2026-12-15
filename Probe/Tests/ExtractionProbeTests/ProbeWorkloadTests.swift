import ExtractionProbeSupport
import Foundation
import Testing

/// The probe measures its own copy of the reference workload (a sub-package cannot import the root's test target). These pin the
/// length and a 64-bit FNV-1a digest of the document and of the program text; the root package's `ProbeWorkloadPinTests` pins the
/// same constants against the generator and builders it uses, so drift in either copy fails its own package's tests.
@Suite("Probe: the reference workload is the pinned one")
struct ProbeWorkloadTests {
    static func fnv1a(_ bytes: some Sequence<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    @Test("the 8 MiB reference document is exactly the pinned bytes")
    func documentIsPinned() throws {
        let data = try #require(ReferenceDocument.document(named: "realistic-8mib"))
        #expect(data.count == 8_387_917)
        #expect(Self.fnv1a(data) == 0x7a3a_9e11_d179_c64c)
    }

    @Test("the reference program text is exactly the pinned text")
    func programIsPinned() {
        #expect(ReferenceDocument.programText.utf8.count == 1090)
        #expect(Self.fnv1a(ReferenceDocument.programText.utf8) == 0x56d4_5cbf_9054_0ab3)
    }

    @Test("the probe's extractor finds the entry in the small named document, and the names are known")
    func extractorRuns() throws {
        let extractor = try ReferenceDocument.extractor()
        let data = try #require(ReferenceDocument.document(named: "realistic-1mib"))
        let measurement = extractor.measure(data, parameters: ReferenceDocument.parameters)
        guard case .success = measurement.result else {
            Issue.record("expected a value, got \(measurement.result)")
            return
        }
        #expect(ReferenceDocument.document(named: "no-such-document") == nil)
    }
}
