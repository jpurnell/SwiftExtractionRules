import Foundation
import Testing
@testable import SwiftExtractionRules

/// Reference truth: Nicolas Seriot's JSONTestSuite, whose expectations come from RFC 8259 and not from this package.
/// `y_` files must parse; `n_` files must be refused.
@Suite("JSONTestSuite (vendored y_ and n_ files)")
struct JSONTestSuiteTests {
    static func names(prefix: String) -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: jsonTestSuiteDirectory.path)) ?? []
        return all.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted()
    }

    static let accepted = names(prefix: "y_")
    static let refused = names(prefix: "n_")

    @Test("The vendored corpus is present and complete")
    func corpusIsComplete() {
        // The upstream corpus at the pinned commit has 95 y_ files and 188 n_ files.
        #expect(Self.accepted.count == 95)
        #expect(Self.refused.count == 188)
    }

    @Test("Every y_ file is accepted")
    func yFilesParse() throws {
        for name in Self.accepted {
            let data = try Data(contentsOf: jsonTestSuiteDirectory.appendingPathComponent(name))
            var failedWith: ExtractionFailure?
            if case .failure(let failure) = attempt(data) { failedWith = failure }
            #expect(failedWith == nil, "\(name) must be accepted")
        }
    }

    @Test("Every n_ file is refused", arguments: refused)
    func nFilesAreRefused(name: String) throws {
        let data = try Data(contentsOf: jsonTestSuiteDirectory.appendingPathComponent(name))
        let result = attempt(data)
        var refusedWith: ExtractionFailure?
        if case .failure(let failure) = result { refusedWith = failure }
        #expect(refusedWith == .inputMalformed || refusedWith == .inputTooLarge, "\(name) must be refused")
    }
}
