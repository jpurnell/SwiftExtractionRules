import Foundation
import Testing
@testable import SwiftExtractionRules

/// `Program(decoding:)` builds a program from a JSON value a consumer already holds, so that a rules body can carry the
/// program as `JSONValue` and build it inside its own validation step, with a typed reason when it is refused.
@Suite("Program(decoding: JSONValue)")
struct ProgramFromValueTests {
    private func fromValue(_ text: String) -> Result<Program, ExtractionRejection> {
        let value: JSONValue
        do throws(ExtractionFailure) {
            value = try BoundedJSON.read(Data(text.utf8))
        } catch {
            return .failure(.malformedProgram)
        }
        do throws(ExtractionRejection) {
            return .success(try Program(decoding: value))
        } catch {
            return .failure(error)
        }
    }

    static let texts: [String] = [
        programText(#"{"input":{}}"#),
        programText(#"{"param":"code"}"#, parameters: ["code"]),
        programText(#"{"coalesce":[{"input":{}},{"literal":"x"}]}"#),
        programText(#"{"frobnicate":{}}"#),
        programText(#"{"input":{},"current":{}}"#),
        programText(#"{"member":{"of":{"input":{}}}}"#),
        #"{"languageVersion":2,"parameters":[],"output":{"input":{}}}"#,
        #"{"parameters":[],"output":{"input":{}}}"#,
        #"[1,2,3]"#,
        #"{"languageVersion":1,"parameters":[1],"output":{"input":{}}}"#,
    ]

    @Test("a value gives the same program, or the same rejection, as the strict route over the same bytes", arguments: texts)
    func sameAsTheStrictRoute(text: String) {
        #expect(fromValue(text) == parse(text))
    }

    @Test("an unknown operator is a typed rejection naming it, which is what a validate step can report")
    func unknownOperationIsTyped() {
        #expect(fromValue(programText(#"{"frobnicate":{}}"#)) == .failure(.unknownOperation("frobnicate")))
        #expect(fromValue(programText(#"{"input":{}}"#)) == .success(Program(output: .input)))
    }

    @Test("a program built from a value encodes to the canonical bytes of the strict route")
    func encodesTheSame() throws {
        let text = programText(#"{"coalesce":[{"input":{}},{"literal":"x"}]}"#)
        let viaValue = try fromValue(text).get()
        let viaBytes = try parse(text).get()
        #expect(viaValue.encoded() == viaBytes.encoded())
    }
}
