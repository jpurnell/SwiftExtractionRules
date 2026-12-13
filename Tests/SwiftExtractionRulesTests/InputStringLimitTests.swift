import Foundation
import Testing
@testable import SwiftExtractionRules

/// `stringBytes` and `inputStringBytes` are two limits (DECISION 17): the first bounds program literals, member names
/// and every string assembled into the output; the second bounds the string VALUES of an input document and the strings
/// an operator produces on the way. Each test here pins one side of that line.
@Suite("Input and output string limits (DECISION 17)")
struct InputStringLimitTests {
    // MARK: The reader

    @Test("the defaults: 64 KiB for literals and output strings, 4 MiB for input strings")
    func defaults() {
        #expect(ExtractionLimits.standard.stringBytes == 64 << 10)
        #expect(ExtractionLimits.standard.inputStringBytes == 4 << 20)
    }

    @Test("the reader accepts a 1 MiB string under the default limits, with no tuning")
    func oneMebibyteByDefault() {
        let text = "\"" + String(repeating: "a", count: 1 << 20) + "\""
        guard case .success(.string(let string)) = attempt(text) else { Issue.record("a 1 MiB string must be read"); return }
        #expect(string.utf8.count == 1 << 20)
    }

    @Test("the reader's boundary is exactly 4 MiB by default: 4 MiB is read, one byte more is inputTooLarge")
    func defaultBoundary() {
        let at = "\"" + String(repeating: "a", count: 4 << 20) + "\""
        let over = "\"" + String(repeating: "a", count: (4 << 20) + 1) + "\""
        guard case .success(.string(let string)) = attempt(at) else { Issue.record("4 MiB must be read"); return }
        #expect(string.utf8.count == 4 << 20)
        #expect(attempt(over) == .failure(.inputTooLarge))
    }

    @Test("the reader's boundary is inputStringBytes, whatever stringBytes is: at the limit passes, one more is refused")
    func readerBoundary() {
        var limits = ExtractionLimits()
        limits.stringBytes = 2
        limits.inputStringBytes = 6
        #expect(attempt(#""abcdef""#, limits: limits) == .success(.string("abcdef")))
        #expect(attempt(#""abcdefg""#, limits: limits) == .failure(.inputTooLarge))
        // Counted after unescaping, in UTF-8 bytes.
        #expect(attempt(#""\n\n\n\n\n\n""#, limits: limits) == .success(.string("\n\n\n\n\n\n")))
        #expect(attempt(#""\n\n\n\n\n\n\n""#, limits: limits) == .failure(.inputTooLarge))
        #expect(attempt("\"\u{20AC}\u{20AC}\"", limits: limits) == .success(.string("\u{20AC}\u{20AC}")))
        #expect(attempt("\"\u{20AC}\u{20AC}\u{20AC}\"", limits: limits) == .failure(.inputTooLarge))
        // A string value deep inside a document is bounded the same way.
        #expect(attempt(#"{"k":["abcdefg"]}"#, limits: limits) == .failure(.inputTooLarge))
        #expect(attempt(#"{"k":["abcdef"]}"#, limits: limits).isSuccess)
    }

    @Test("a member name of an input document is bounded by stringBytes, not inputStringBytes")
    func namesUseStringBytes() {
        var limits = ExtractionLimits()
        limits.stringBytes = 4
        limits.inputStringBytes = 1 << 20
        #expect(attempt(#"{"abcd":1}"#, limits: limits).isSuccess)
        #expect(attempt(#"{"abcde":1}"#, limits: limits) == .failure(.inputTooLarge))
        // The same length as a value is fine: the two limits are independent.
        #expect(attempt(#"{"a":"abcde"}"#, limits: limits).isSuccess)
        // And a raised name limit does not raise the value limit.
        limits.stringBytes = 1 << 20
        limits.inputStringBytes = 4
        #expect(attempt(#"{"abcde":"abcd"}"#, limits: limits).isSuccess)
        #expect(attempt(#"{"a":"abcde"}"#, limits: limits) == .failure(.inputTooLarge))
    }

    @Test("inputStringBytes never exceeds inputBytes: it is clamped, so a larger value changes nothing")
    func clampedToInputBytes() {
        var limits = ExtractionLimits()
        limits.inputBytes = 10
        limits.inputStringBytes = 1 << 30
        #expect(limits.effectiveInputStringBytes == 10)
        limits.inputStringBytes = 4
        #expect(limits.effectiveInputStringBytes == 4)
        limits.inputStringBytes = -1
        #expect(limits.effectiveInputStringBytes == 0)
        // Over bytes, the document itself is refused first.
        limits.inputStringBytes = 1 << 30
        #expect(attempt(#""abcdefghij""#, limits: limits) == .failure(.inputTooLarge))
        #expect(attempt(#""abcdefgh""#, limits: limits) == .success(.string("abcdefgh")))
    }

    @Test("a parsed value is clamped the same way: inputStringBytes above inputBytes is read as inputBytes")
    func clampedForParsedValues() throws {
        var limits = ExtractionLimits()
        limits.inputBytes = 5
        limits.inputStringBytes = 1 << 30
        let extractor = try Extractor(
            Program(parameters: [], output: .record(["v": .required(label: "v", of: .asString(of: .first(of: .input)))])),
            schema: .record(["v": .string]), limits: limits
        )
        #expect(try extractor.run(.string("abcde")) == .record(["v": .string("abcde")]))
        #expect(throws: ExtractionFailure.inputTooLarge) { try extractor.run(.string("abcdef")) }
    }

    // MARK: Program literals and the strict program reader

    @Test("a program literal of stringBytes + 1 is refused by the validator, while an input string that long is accepted")
    func literalVersusInput() throws {
        var limits = ExtractionLimits()
        limits.stringBytes = 8
        limits.inputStringBytes = 1 << 20
        let literal = ExtractionExpression.literal(.string("abcdefghi"))
        #expect(rejection(of: .record(["v": .optional(of: .asString(of: .first(of: literal)))]),
                          schema: .record(["v": .optional(.string)]), limits: limits) == .tooLarge)
        let ok = ExtractionExpression.literal(.string("abcdefgh"))
        #expect(rejection(of: .record(["v": .optional(of: .asString(of: .first(of: ok)))]),
                          schema: .record(["v": .optional(.string)]), limits: limits) == nil)
        // The same nine bytes as an input string are read and may be tested for.
        let exists = ExtractionExpression.ifExists(
            of: .member(of: .input, name: "x"), then: .literal(.string("yes")), else: .literal(.string("no")))
        let extractor = try Extractor(
            Program(parameters: [], output: .record(["v": .optional(of: .asString(of: .first(of: exists)))])),
            schema: .record(["v": .optional(.string)]), limits: limits
        )
        #expect(try extractor.run(Data(#"{"x":"abcdefghi"}"#.utf8)) == .record(["v": .string("yes")]))
    }

    @Test("the strict program reader keeps bounding strings by stringBytes even when inputStringBytes is large")
    func programReaderUsesStringBytes() {
        var limits = ExtractionLimits()
        limits.programBytes = 8 << 20
        limits.inputBytes = 8 << 20
        limits.inputStringBytes = 4 << 20
        // A megabyte literal is refused by default (stringBytes 64 KiB), though the reader would take it as input.
        let megabyte = programText("{\"literal\":\"\(repeated("a", 1 << 20))\"}")
        #expect(parse(megabyte, limits: limits) == .failure(.tooLarge))
        #expect(attempt("\"" + repeated("a", 1 << 20) + "\"", limits: limits).isSuccess)
        // Just over a small stringBytes, past the 256-byte floor the reader keeps for operator names.
        limits.stringBytes = 300
        #expect(parse(programText("{\"literal\":\"\(repeated("a", 300))\"}"), limits: limits).isSuccess)
        #expect(parse(programText("{\"literal\":\"\(repeated("a", 301))\"}"), limits: limits) == .failure(.tooLarge))
        // A member name in a program is a string too.
        #expect(parse(programText("{\"member\":{\"of\":{\"input\":{}},\"name\":\"\(repeated("a", 301))\"}}"), limits: limits) == .failure(.tooLarge))
    }

    @Test("a program literal between stringBytes and the 256-byte floor reaches the validator, whatever inputStringBytes is")
    func programReaderDoesNotLoosenTheValidator() {
        var limits = ExtractionLimits()
        limits.stringBytes = 100
        limits.inputStringBytes = 4 << 20
        let text = programText("{\"literal\":\"\(repeated("a", 101))\"}")
        #expect(parse(text, limits: limits) == .success(Program(languageVersion: 1, parameters: [], output: .literal(.string(repeated("a", 101))))))
        #expect(rejection(of: .literal(.string(repeated("a", 101))), schema: .string, limits: limits) == .tooLarge)
    }

    // MARK: Intermediate values and the output

    private func outputProgram(_ expression: ExtractionExpression, parameters: [String] = []) -> Program {
        Program(parameters: parameters, output: .record(["v": .optional(of: .asString(of: .first(of: expression)))]))
    }

    private let outputSchema = Schema.record(["v": .optional(.string)])

    private func run(
        _ expression: ExtractionExpression,
        input: String,
        parameters: [String: String] = [:],
        limits: ExtractionLimits
    ) throws -> Result<ExtractedValue, ExtractionFailure> {
        let extractor = try Extractor(
            outputProgram(expression, parameters: parameters.keys.sorted()), schema: outputSchema, limits: limits)
        return extractor.execute(Data(input.utf8), parameters: parameters).result
    }

    @Test("an output string over stringBytes is budgetExceeded although the intermediate was accepted; exactly stringBytes is emitted")
    func outputStringCap() throws {
        var limits = ExtractionLimits()
        limits.stringBytes = 5
        let expression = ExtractionExpression.member(of: .input, name: "x")
        #expect(try run(expression, input: #"{"x":"abcde"}"#, limits: limits) == .success(.record(["v": .string("abcde")])))
        #expect(try run(expression, input: #"{"x":"abcdef"}"#, limits: limits) == .failure(.budgetExceeded))
        // Counted in UTF-8 bytes: two 3-byte scalars are 6.
        #expect(try run(expression, input: "{\"x\":\"\u{20AC}\u{20AC}\"}", limits: limits) == .failure(.budgetExceeded))
    }

    @Test("every place an output string is assembled is bounded: a record field, a list element and the root")
    func outputStringCapEverywhere() throws {
        var limits = ExtractionLimits()
        limits.stringBytes = 3
        let name = ExtractionExpression.required(label: "s", of: .asString(of: .first(of: .member(of: .input, name: "x"))))
        let root = try Extractor(Program(parameters: [], output: name), schema: .string, limits: limits)
        #expect(root.execute(Data(#"{"x":"abc"}"#.utf8)).result == .success(.string("abc")))
        #expect(root.execute(Data(#"{"x":"abcd"}"#.utf8)).result == .failure(.budgetExceeded))
        let list = ExtractionExpression.list(
            over: .elements(of: .member(of: .input, name: "xs")), element: .required(label: "e", of: .asString(of: .first(of: .current))))
        let listed = try Extractor(Program(parameters: [], output: .record(["l": list])), schema: .record(["l": .list(.string)]), limits: limits)
        #expect(listed.execute(Data(#"{"xs":["abc","a"]}"#.utf8)).result == .success(.record(["l": .list([.string("abc"), .string("a")])])))
        #expect(listed.execute(Data(#"{"xs":["abc","abcd"]}"#.utf8)).result == .failure(.budgetExceeded))
    }

    @Test("a result of stringAfterKey or trimmed is an intermediate value: it may exceed stringBytes, and emitting it may not")
    func intermediateResults() throws {
        var limits = ExtractionLimits()
        limits.stringBytes = 5
        let scanned = ExtractionExpression.stringAfterKey(in: .member(of: .input, name: "t"), key: "k")
        // 8 bytes after the key: found, but emitting it is over the output cap.
        #expect(try run(scanned, input: #"{"t":"{\"k\":\"abcdefgh\"}"}"#, limits: limits) == .failure(.budgetExceeded))
        // A short result out of a long input string is fine.
        #expect(try run(scanned, input: #"{"t":"{\"k\":\"abc\"}"}"#, limits: limits) == .success(.record(["v": .string("abc")])))
        let trimmed = ExtractionExpression.trimmed(of: .member(of: .input, name: "s"))
        #expect(try run(trimmed, input: #"{"s":"abcdefgh "}"#, limits: limits) == .failure(.budgetExceeded))
        #expect(try run(trimmed, input: #"{"s":"   abc      "}"#, limits: limits) == .success(.record(["v": .string("abc")])))
    }

    @Test("a real-sized input string is searched and parsed under default limits, and a short result is emitted")
    func megabyteSearch() throws {
        let filler = repeated("x", 1 << 20)
        let text = filler + #"{"k":"found"}"# + filler
        let document = TestSerializer.serialize(.object([JSONValue.Member(name: "t", value: .string(text))]))
        var limits = ExtractionLimits.standard
        limits.fuel = 10_000_000
        let scanned = ExtractionExpression.stringAfterKey(in: .member(of: .input, name: "t"), key: "k")
        #expect(try run(scanned, input: document, limits: limits) == .success(.record(["v": .string("found")])))
        // But the whole string cannot be emitted, even with the output byte limit raised out of the way.
        limits.outputBytes = 8 << 20
        let whole = ExtractionExpression.member(of: .input, name: "t")
        #expect(try run(whole, input: document, limits: limits) == .failure(.budgetExceeded))
    }

    @Test("a string an operator produces from a string over inputStringBytes is inputTooLarge; at the limit it is accepted")
    func intermediateCap() throws {
        var limits = ExtractionLimits()
        limits.inputStringBytes = 6
        limits.stringBytes = 64
        // A parameter is not read by the reader, so it is the way a long string reaches an operator.
        let trimmed = ExtractionExpression.trimmed(of: .param("p"))
        #expect(try run(trimmed, input: "{}", parameters: ["p": "  abcd"], limits: limits) == .success(.record(["v": .string("abcd")])))
        #expect(try run(trimmed, input: "{}", parameters: ["p": "  abcdefgh"], limits: limits) == .failure(.inputTooLarge))
        let scanned = ExtractionExpression.stringAfterKey(in: .param("p"), key: "k")
        #expect(try run(scanned, input: "{}", parameters: ["p": #""k":"abcdefg""#], limits: limits) == .failure(.inputTooLarge))
        #expect(try run(scanned, input: "{}", parameters: ["p": #""k":"abcdef""#], limits: limits) == .success(.record(["v": .string("abcdef")])))
    }

    @Test("a document produced by parseJSON has the same string limits: values by inputStringBytes, names by stringBytes")
    func parseJSONResults() throws {
        var limits = ExtractionLimits()
        limits.inputStringBytes = 5
        limits.stringBytes = 5
        let parsed = ExtractionExpression.member(of: .parseJSON(of: .param("p")), name: "a")
        #expect(try run(parsed, input: "{}", parameters: ["p": #"{"a":"abcde"}"#], limits: limits) == .success(.record(["v": .string("abcde")])))
        #expect(try run(parsed, input: "{}", parameters: ["p": #"{"a":"abcdef"}"#], limits: limits) == .failure(.inputTooLarge))
        #expect(try run(parsed, input: "{}", parameters: ["p": #"{"abcdef":"x"}"#], limits: limits) == .failure(.inputTooLarge))
        // With the two limits apart: a value longer than stringBytes is read, and emitting it is the output cap.
        limits.inputStringBytes = 20
        #expect(try run(parsed, input: "{}", parameters: ["p": #"{"a":"abcdefgh"}"#], limits: limits) == .failure(.budgetExceeded))
    }

    @Test("a parsed JSONValue is checked the same way as the bytes: string values by inputStringBytes, names by stringBytes")
    func parsedValueCheck() throws {
        var limits = ExtractionLimits()
        limits.stringBytes = 3
        limits.inputStringBytes = 6
        let extractor = try Extractor(
            outputProgram(.ifExists(of: .member(of: .input, name: "x"), then: .literal(.string("y")), else: .literal(.string("n")))),
            schema: outputSchema, limits: limits)
        #expect(try extractor.run(.object([JSONValue.Member(name: "x", value: .string("abcdef"))])) == .record(["v": .string("y")]))
        #expect(throws: ExtractionFailure.inputTooLarge) {
            try extractor.run(.object([JSONValue.Member(name: "x", value: .string("abcdefg"))]))
        }
        #expect(throws: ExtractionFailure.inputTooLarge) {
            try extractor.run(.object([JSONValue.Member(name: "abcd", value: .null)]))
        }
    }

    // MARK: The page collector's largest snapshot

    @Test("a snapshot of the collector's maximum shape reads with the default limits and no consumer tuning")
    func collectorSnapshot() throws {
        // The collector keeps each item under 4 MiB and the whole snapshot under 8 MiB (see PageCollector), so two
        // strings just under 4 MiB, plus the framing, are the largest it can emit.
        let big = repeated("a", (4 << 20) - 1_200)
        let text = "{\"path\":\"/p\",\"blocks\":[\"\(big)\"],\"scripts\":[\"\(big)\"],\"dom\":{\"caption\":\"c\"},\"truncated\":true}"
        #expect(text.utf8.count <= 8 << 20)
        let value = try BoundedJSON.read(Data(text.utf8), limits: .standard)
        guard case .array(let blocks)? = value.member(named: "blocks"), case .string(let first)? = blocks.first else {
            Issue.record("the snapshot must read")
            return
        }
        #expect(first.utf8.count == (4 << 20) - 1_200)
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
