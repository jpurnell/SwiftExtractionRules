import Testing
@testable import SwiftExtractionRules

@Suite("Scaffold")
struct PlaceholderTests {
    @Test("The package builds")
    func builds() { #expect(Bool(true)) }
}
