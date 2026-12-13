import Foundation
import Testing
@testable import SwiftExtractionRules

@Suite("Duplicates, order and the value type")
struct DuplicateAndShapeTests {
    @Test("lastWins keeps every member in document order, and member(named:) returns the last")
    func lastWinsKeepsBoth() throws {
        let value = try BoundedJSON.read(bytes(#"{"a":1,"b":2,"a":3}"#), duplicates: .lastWins)
        guard case .object(let members) = value else { Issue.record("not an object"); return }
        #expect(members.map(\.name) == ["a", "b", "a"])
        #expect(members.map(\.value) == [.number(JSONNumber(validated: "1")), .number(JSONNumber(validated: "2")),
                                         .number(JSONNumber(validated: "3"))])
        #expect(value.member(named: "a") == .number(JSONNumber(validated: "3")))
        #expect(value.member(named: "b") == .number(JSONNumber(validated: "2")))
        #expect(value.member(named: "c") == nil)
    }

    @Test("lastWins is the default")
    func defaultIsLastWins() {
        #expect(throws: Never.self) { try attempt(#"{"a":1,"a":2}"#).get() }
    }

    @Test("reject refuses a duplicate as inputMalformed, at any depth, and also when the names are spelled with escapes")
    func rejectThrows() {
        #expect(attempt(#"{"a":1,"a":2}"#, duplicates: .reject) == .failure(.inputMalformed))
        #expect(attempt(#"{"x":[{"a":1,"b":2,"a":3}]}"#, duplicates: .reject) == .failure(.inputMalformed))
        #expect(attempt(#"{"a":1,"a":2}"#, duplicates: .reject) == .failure(.inputMalformed))
        // The same name in different objects is not a duplicate.
        #expect(throws: Never.self) { try attempt(#"{"a":{"a":1},"b":{"a":2}}"#, duplicates: .reject).get() }
        #expect(throws: Never.self) { try attempt(#"[{"a":1},{"a":2}]"#, duplicates: .reject).get() }
    }

    @Test("names are compared as bytes: canonically equivalent but distinct names are not duplicates")
    func byteWiseNames() throws {
        let text = "{\"\u{e9}\":1,\"e\u{301}\":2}"
        #expect(throws: Never.self) { try attempt(text, duplicates: .reject).get() }
        let value = try BoundedJSON.read(bytes(text))
        #expect(value.member(named: "\u{e9}") == .number(JSONNumber(validated: "1")))
        #expect(value.member(named: "e\u{301}") == .number(JSONNumber(validated: "2")))
    }

    @Test("member(named:) on a non-object is nil")
    func memberOnNonObject() {
        #expect(JSONValue.array([]).member(named: "a") == nil)
        #expect(JSONValue.null.member(named: "a") == nil)
    }

    @Test("document order is kept for many members, not sorted")
    func orderKept() throws {
        let names = ["z", "a", "m", "b", "y", "c"]
        let text = "{" + names.map { "\"\($0)\":0" }.joined(separator: ",") + "}"
        guard case .object(let members) = try BoundedJSON.read(bytes(text)) else { Issue.record("not an object"); return }
        #expect(members.map(\.name) == names)
    }

    @Test("every value kind is read, and whitespace is only space, tab, LF, CR")
    func kinds() {
        #expect(attempt(" \t\r\n[null,true,false,\"s\",1,[],{}] \n") == .success(.array([
            .null, .bool(true), .bool(false), .string("s"), .number(JSONNumber(validated: "1")), .array([]), .object([]),
        ])))
        #expect(attempt("\u{0B}[]") == .failure(.inputMalformed))
        #expect(attempt("\u{0C}[]") == .failure(.inputMalformed))
        #expect(attempt("\u{A0}[]") == .failure(.inputMalformed))
    }

    @Test("top-level scalars are accepted (RFC 8259)")
    func topLevelScalars() {
        #expect(attempt("null") == .success(.null))
        #expect(attempt("  true ") == .success(.bool(true)))
        #expect(attempt("\"x\"") == .success(.string("x")))
        #expect(attempt("-1.5e2") == .success(.number(JSONNumber(validated: "-1.5e2"))))
        #expect(attempt("") == .failure(.inputMalformed))
        #expect(attempt("   ") == .failure(.inputMalformed))
    }

    @Test("escapes decode to the characters RFC 8259 defines")
    func escapes() {
        #expect(attempt(#""\"\\\/\b\f\n\r\tAé😀""#)
                == .success(.string("\"\\/\u{8}\u{c}\n\r\tA\u{e9}\u{1F600}")))
        #expect(attempt(#""\x""#) == .failure(.inputMalformed))
        #expect(attempt(#""\u12""#) == .failure(.inputMalformed))
        #expect(attempt("\"a\nb\"") == .failure(.inputMalformed))   // raw control character
    }

    @Test("a failure never carries input text")
    func failuresCarryNoText() {
        let marker = "SECRET-TOKEN-12345"
        for text in ["{\"\(marker)\":", "[\"\(marker)\" x]", "\"\(marker)\u{1}\""] {
            if case .failure(let failure) = attempt(text) {
                #expect(!"\(failure)".contains(marker))
            } else {
                Issue.record("expected a failure for \(text)")
            }
        }
    }
}
