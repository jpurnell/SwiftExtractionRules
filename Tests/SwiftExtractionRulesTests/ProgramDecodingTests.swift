import Foundation
import Testing
@testable import SwiftExtractionRules

/// One operator in its JSON spelling, and the value it must decode to. Written by hand from the grammar table in
/// `WritingExtractionRules.md`; nothing here is produced by running the decoder.
struct Spelling: Sendable, CustomTestStringConvertible {
    let json: String
    let expected: ExtractionExpression
    var testDescription: String { json }
}

private let input = "{\"input\":{}}"
private let current = "{\"current\":{}}"

/// Every operator of the closed set, once per operand shape. Predicates and numbers appear inside the operators that take them.
let spellings: [Spelling] = [
    Spelling(json: input, expected: .input),
    Spelling(json: current, expected: .current),
    Spelling(json: "{\"param\":\"code\"}", expected: .param("code")),
    Spelling(json: "{\"literal\":\"x\"}", expected: .literal(.string("x"))),
    Spelling(json: "{\"literal\":5}", expected: .literal(.integer(5))),
    Spelling(json: "{\"literal\":true}", expected: .literal(.boolean(true))),
    Spelling(json: "{\"let\":{\"name\":\"m\",\"value\":\(input),\"in\":{\"ref\":\"m\"}}}",
             expected: .bind(name: "m", value: .input, in: .ref("m"))),
    Spelling(json: "{\"member\":{\"of\":\(input),\"name\":\"text\"}}", expected: .member(of: .input, name: "text")),
    Spelling(json: "{\"element\":{\"of\":\(input),\"index\":2}}", expected: .element(of: .input, index: 2)),
    Spelling(json: "{\"elements\":{\"of\":\(input)}}", expected: .elements(of: .input)),
    Spelling(json: "{\"find\":{\"in\":\(input),\"where\":{\"has\":\"id\"},\"maxDepth\":5}}",
             expected: .find(in: .input, where: .has("id"), maxDepth: 5)),
    Spelling(json: "{\"first\":{\"of\":\(input)}}", expected: .first(of: .input)),
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"has\":\"id\"}}}", expected: .filter(of: .input, where: .has("id"))),
    Spelling(json: "{\"maxBy\":{\"of\":\(input),\"key\":{\"memberCount\":{\"of\":\(current)}}}}",
             expected: .maxBy(of: .input, key: .memberCount(of: .current))),
    Spelling(json: "{\"coalesce\":[\(input),\(current)]}", expected: .coalesce([.input, .current])),
    Spelling(json: "{\"parseJSON\":{\"of\":\(input)}}", expected: .parseJSON(of: .input)),
    Spelling(json: "{\"stringAfterKey\":{\"in\":\(input),\"key\":\"payload\"}}", expected: .stringAfterKey(in: .input, key: "payload")),
    Spelling(json: "{\"ifExists\":{\"of\":\(input),\"then\":\(input),\"else\":\(current)}}",
             expected: .ifExists(of: .input, then: .input, else: .current)),
    Spelling(json: "{\"signal\":\"login\"}", expected: .signal("login")),
    Spelling(json: "{\"trimmed\":{\"of\":\(input)}}", expected: .trimmed(of: .input)),
    Spelling(json: "{\"record\":{\"b\":\(input),\"a\":\(current)}}", expected: .record(["a": .current, "b": .input])),
    Spelling(json: "{\"record\":{}}", expected: .record([:])),
    Spelling(json: "{\"list\":{\"over\":\(input),\"element\":\(current)}}", expected: .list(over: .input, element: .current)),
    Spelling(json: "{\"required\":{\"label\":\"title\",\"of\":\(input)}}", expected: .required(label: "title", of: .input)),
    Spelling(json: "{\"optional\":{\"of\":\(input)}}", expected: .optional(of: .input)),
    Spelling(json: "{\"asString\":{\"of\":\(input)}}", expected: .asString(of: .input)),
    Spelling(json: "{\"asInteger\":{\"of\":\(input)}}", expected: .asInteger(of: .input)),
    Spelling(json: "{\"asBoolean\":{\"of\":\(input)}}", expected: .asBoolean(of: .input)),
    Spelling(json: "{\"asURL\":{\"label\":\"address\",\"of\":\(input)}}", expected: .asURL(label: "address", of: .input)),
    Spelling(json: "{\"nonEmpty\":{\"of\":\(input)}}", expected: .nonEmpty(of: .input)),
    // Predicates, inside `filter`.
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"equals\":{\"member\":\"code\",\"to\":{\"param\":\"c\"}}}}}",
             expected: .filter(of: .input, where: .equals(member: "code", to: .param("c")))),
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"oneOf\":{\"member\":\"k\",\"values\":[2,\"a\",false]}}}}",
             expected: .filter(of: .input, where: .oneOf(member: "k", values: [.integer(2), .string("a"), .boolean(false)]))),
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"startsWith\":{\"member\":\"path\",\"prefix\":\"/a\"}}}}",
             expected: .filter(of: .input, where: .startsWith(member: "path", prefix: "/a"))),
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"contains\":{\"member\":\"path\",\"text\":\"b\"}}}}",
             expected: .filter(of: .input, where: .contains(member: "path", text: "b"))),
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"any\":[{\"has\":\"a\"},{\"has\":\"b\"}]}}}",
             expected: .filter(of: .input, where: .any([.has("a"), .has("b")]))),
    Spelling(json: "{\"filter\":{\"of\":\(input),\"where\":{\"all\":[{\"has\":\"a\"},{\"has\":\"b\"}]}}}",
             expected: .filter(of: .input, where: .all([.has("a"), .has("b")]))),
    // Numbers, inside `maxBy`.
    Spelling(json: "{\"maxBy\":{\"of\":\(input),\"key\":{\"multiply\":{\"a\":{\"number\":{\"of\":\(current)}},\"b\":{\"orZero\":{\"of\":{\"number\":{\"of\":\(current)}}}}}}}}",
             expected: .maxBy(of: .input, key: .multiply(.number(of: .current), .orZero(.number(of: .current))))),
]

/// A strict-route rejection expected for a program whose output is the given text.
struct BadShape: Sendable, CustomTestStringConvertible {
    let name: String
    let output: String
    let expected: ExtractionRejection
    var testDescription: String { name }
}

let badShapes: [BadShape] = [
    BadShape(name: "an expression that is a string", output: "\"input\"", expected: .malformedProgram),
    BadShape(name: "an expression that is an array", output: "[]", expected: .malformedProgram),
    BadShape(name: "an expression that is null", output: "null", expected: .malformedProgram),
    BadShape(name: "an expression that is a number", output: "7", expected: .malformedProgram),
    BadShape(name: "an operator object with no members", output: "{}", expected: .malformedProgram),
    BadShape(name: "an operator object with two members", output: "{\"input\":{},\"current\":{}}", expected: .malformedProgram),
    BadShape(name: "two members, one unknown", output: "{\"input\":{},\"bogus\":{}}", expected: .malformedProgram),
    BadShape(name: "an unknown operator", output: "{\"bogus\":{}}", expected: .unknownOperation("bogus")),
    BadShape(name: "an unknown operator with a string operand", output: "{\"regex\":\"a+\"}", expected: .unknownOperation("regex")),
    BadShape(name: "an operator name in the wrong case", output: "{\"Input\":{}}", expected: .unknownOperation("Input")),
    BadShape(name: "a predicate where an expression belongs", output: "{\"has\":\"x\"}", expected: .malformedProgram),
    BadShape(name: "a number operator where an expression belongs", output: "{\"memberCount\":{\"of\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "an expression where a predicate belongs",
             output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "an expression where a number belongs",
             output: "{\"maxBy\":{\"of\":{\"input\":{}},\"key\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "an unknown operator where a predicate belongs",
             output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"regex\":\"x\"}}}", expected: .unknownOperation("regex")),
    BadShape(name: "input with an operand", output: "{\"input\":{\"x\":1}}", expected: .malformedProgram),
    BadShape(name: "input with a non-object operand", output: "{\"input\":1}", expected: .malformedProgram),
    BadShape(name: "param with a number", output: "{\"param\":3}", expected: .malformedProgram),
    BadShape(name: "param with an object", output: "{\"param\":{\"name\":\"a\"}}", expected: .malformedProgram),
    BadShape(name: "literal null", output: "{\"literal\":null}", expected: .malformedProgram),
    BadShape(name: "literal array", output: "{\"literal\":[1]}", expected: .malformedProgram),
    BadShape(name: "literal object", output: "{\"literal\":{}}", expected: .malformedProgram),
    BadShape(name: "member missing name", output: "{\"member\":{\"of\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "member missing of", output: "{\"member\":{\"name\":\"a\"}}", expected: .malformedProgram),
    BadShape(name: "member with an extra operand", output: "{\"member\":{\"of\":{\"input\":{}},\"name\":\"a\",\"extra\":1}}", expected: .malformedProgram),
    BadShape(name: "member name that is a number", output: "{\"member\":{\"of\":{\"input\":{}},\"name\":1}}", expected: .malformedProgram),
    BadShape(name: "member of that is a string", output: "{\"member\":{\"of\":\"x\",\"name\":\"a\"}}", expected: .malformedProgram),
    BadShape(name: "element index that is a string", output: "{\"element\":{\"of\":{\"input\":{}},\"index\":\"1\"}}", expected: .malformedProgram),
    BadShape(name: "element index with a fraction", output: "{\"element\":{\"of\":{\"input\":{}},\"index\":1.0}}", expected: .malformedProgram),
    BadShape(name: "find maxDepth with an exponent", output: "{\"find\":{\"in\":{\"input\":{}},\"where\":{\"has\":\"a\"},\"maxDepth\":1e1}}", expected: .malformedProgram),
    BadShape(name: "find missing maxDepth", output: "{\"find\":{\"in\":{\"input\":{}},\"where\":{\"has\":\"a\"}}}", expected: .malformedProgram),
    BadShape(name: "coalesce with an object", output: "{\"coalesce\":{\"a\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "coalesce with a non-expression element", output: "{\"coalesce\":[{\"input\":{}},3]}", expected: .malformedProgram),
    BadShape(name: "ifExists missing else", output: "{\"ifExists\":{\"of\":{\"input\":{}},\"then\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "let with a numeric name", output: "{\"let\":{\"name\":1,\"value\":{\"input\":{}},\"in\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "record with a non-expression field", output: "{\"record\":{\"a\":1}}", expected: .malformedProgram),
    BadShape(name: "record that is an array", output: "{\"record\":[]}", expected: .malformedProgram),
    BadShape(name: "oneOf values that is not an array", output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"oneOf\":{\"member\":\"a\",\"values\":1}}}}", expected: .malformedProgram),
    BadShape(name: "oneOf value that is null", output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"oneOf\":{\"member\":\"a\",\"values\":[null]}}}}", expected: .malformedProgram),
    BadShape(name: "oneOf value that is an array", output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"oneOf\":{\"member\":\"a\",\"values\":[[1]]}}}}", expected: .malformedProgram),
    BadShape(name: "has with an object", output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"has\":{\"name\":\"a\"}}}}", expected: .malformedProgram),
    BadShape(name: "any with a string", output: "{\"filter\":{\"of\":{\"input\":{}},\"where\":{\"any\":\"a\"}}}", expected: .malformedProgram),
    BadShape(name: "multiply missing b", output: "{\"maxBy\":{\"of\":{\"input\":{}},\"key\":{\"multiply\":{\"a\":{\"number\":{\"of\":{\"current\":{}}}}}}}}", expected: .malformedProgram),
    BadShape(name: "asURL missing label", output: "{\"asURL\":{\"of\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "required with a numeric label", output: "{\"required\":{\"label\":4,\"of\":{\"input\":{}}}}", expected: .malformedProgram),
    BadShape(name: "signal with an object", output: "{\"signal\":{}}", expected: .malformedProgram),
    BadShape(name: "a repeated member name inside an operand", output: "{\"member\":{\"of\":{\"input\":{}},\"name\":\"a\",\"name\":\"b\"}}", expected: .malformedProgram),
    BadShape(name: "a repeated member name in a record", output: "{\"record\":{\"a\":{\"input\":{}},\"a\":{\"current\":{}}}}", expected: .malformedProgram),
]

@Suite("Program decoding: the strict route")
struct ProgramDecodingTests {
    @Test("every operator decodes to the value written by hand", arguments: spellings)
    func operatorsDecode(spelling: Spelling) {
        let result = parse(programText(spelling.json))
        #expect(result == .success(Program(languageVersion: 1, parameters: [], output: spelling.expected)))
    }

    @Test("the program envelope: version, parameters, output")
    func envelope() {
        let result = parse("{\"languageVersion\":1,\"parameters\":[\"a\",\"b\"],\"output\":{\"input\":{}}}")
        #expect(result == .success(Program(languageVersion: 1, parameters: ["a", "b"], output: .input)))
    }

    @Test("every malformed shape is refused with the named rejection", arguments: badShapes)
    func malformedShapes(shape: BadShape) {
        #expect(parse(programText(shape.output)) == .failure(shape.expected))
    }

    @Test("the envelope is strict too")
    func envelopeStrictness() {
        let output = "{\"input\":{}}"
        let cases: [(String, ExtractionRejection)] = [
            ("[]", .malformedProgram),
            ("{}", .malformedProgram),
            ("{\"languageVersion\":1,\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1,\"parameters\":[]}", .malformedProgram),
            ("{\"parameters\":[],\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1,\"parameters\":[],\"output\":\(output),\"extra\":1}", .malformedProgram),
            ("{\"languageVersion\":\"1\",\"parameters\":[],\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1.5,\"parameters\":[],\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1,\"parameters\":\"a\",\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1,\"parameters\":[1],\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1,\"languageVersion\":2,\"parameters\":[],\"output\":\(output)}", .malformedProgram),
            ("{\"languageVersion\":1,\"parameters\":[],\"parameters\":[],\"output\":\(output)}", .malformedProgram),
        ]
        for (text, expected) in cases {
            #expect(parse(text) == .failure(expected), "\(text)")
        }
    }

    @Test("not JSON at all, and JSON that is over a limit, are refused without a crash")
    func notJSON() {
        #expect(parse("not json") == .failure(.malformedProgram))
        #expect(parse("") == .failure(.malformedProgram))
        #expect(parse("{\"languageVersion\":1,") == .failure(.malformedProgram))
        #expect(parse(Data([0xFF, 0xFE, 0x7B])) == .failure(.malformedProgram))
        var small = ExtractionLimits()
        small.programBytes = 10
        #expect(parse(programText("{\"input\":{}}"), limits: small) == .failure(.tooLarge))
    }

    @Test("a program of exactly programBytes is read; one byte more is tooLarge")
    func programBytesBoundary() {
        let text = programText("{\"input\":{}}")
        var limits = ExtractionLimits()
        limits.programBytes = text.utf8.count
        #expect(parse(text, limits: limits) == .success(Program(languageVersion: 1, parameters: [], output: .input)))
        limits.programBytes = text.utf8.count - 1
        #expect(parse(text, limits: limits) == .failure(.tooLarge))
    }

    @Test("an unknown operator is reported as unknownOperation, and only its name is carried")
    func unknownOperatorName() {
        #expect(parse(programText("{\"parseXML\":{\"of\":{\"input\":{}}}}")) == .failure(.unknownOperation("parseXML")))
        let long = String(repeating: "q", count: 500)
        guard case .failure(.unknownOperation(let name)) = parse(programText("{\"\(long)\":{}}")) else {
            Issue.record("expected unknownOperation")
            return
        }
        #expect(name == String(repeating: "q", count: 64))
    }

    @Test("a repeated member name is refused by the strict route")
    func duplicateMembers() {
        #expect(parse("{\"languageVersion\":1,\"parameters\":[],\"output\":{\"input\":{}},\"output\":{\"current\":{}}}") == .failure(.malformedProgram))
    }

    @Test("a literal keeps the number text it was written with")
    func literalNumberText() {
        #expect(parse(programText("{\"literal\":1.50}")) == .success(Program(
            languageVersion: 1, parameters: [], output: .literal(.number(JSONNumber(validated: "1.50"))))))
    }

    @Test("member names and strings round-trip with escapes and non-ASCII text")
    func unicodeNames() {
        let output = "{\"member\":{\"of\":{\"input\":{}},\"name\":\"a\\\"b\\\\c\\u00e9\\n\"}}"
        #expect(parse(programText(output)) == .success(Program(
            languageVersion: 1, parameters: [], output: .member(of: .input, name: "a\"b\\c\u{e9}\n"))))
    }
}

@Suite("Program decoding: the Decodable route")
struct DecodableRouteTests {
    @Test("the JSONDecoder route gives the same program as the strict route for every operator", arguments: spellings)
    func sameAsStrict(spelling: Spelling) {
        let text = programText(spelling.json)
        #expect(decodeWithDecoder(text) == parse(text))
        #expect(decodeWithDecoder(text) == .success(Program(languageVersion: 1, parameters: [], output: spelling.expected)))
    }

    @Test("the JSONDecoder route refuses every malformed shape with the same rejection", arguments: badShapes)
    func sameRejection(shape: BadShape) {
        // A repeated member is a shape the JSONDecoder route cannot see (`oneWinsOnDuplicates`), and `1.0` and `1e1` read
        // as integers through it (`integralNumbersThroughADecoder`).
        guard !shape.name.contains("repeated member"), !shape.name.contains("fraction"), !shape.name.contains("exponent") else { return }
        #expect(decodeWithDecoder(programText(shape.output)) == .failure(shape.expected))
    }

    @Test("the JSONDecoder route cannot see a repeated member: it keeps one of them, which the strict route refuses")
    func oneWinsOnDuplicates() {
        let text = "{\"languageVersion\":1,\"parameters\":[],\"output\":{\"input\":{}},\"output\":{\"current\":{}}}"
        // Which one is the decoder's choice (the Foundation decoder on this platform keeps the first); the point is that
        // it does not refuse.
        let decoded = decodeWithDecoder(text)
        let candidates: [Result<Program, ExtractionRejection>] = [
            .success(Program(languageVersion: 1, parameters: [], output: .input)),
            .success(Program(languageVersion: 1, parameters: [], output: .current)),
        ]
        #expect(candidates.contains(decoded))
        #expect(parse(text) == .failure(.malformedProgram))
    }

    @Test("a Decoder cannot tell 1.0 or 1e1 from an integer, so those read as integers through it and are refused by the strict route")
    func integralNumbersThroughADecoder() {
        let fraction = programText("{\"element\":{\"of\":{\"input\":{}},\"index\":1.0}}")
        #expect(parse(fraction) == .failure(.malformedProgram))
        #expect(decodeWithDecoder(fraction) == .success(Program(languageVersion: 1, parameters: [], output: .element(of: .input, index: 1))))
        let fractional = programText("{\"element\":{\"of\":{\"input\":{}},\"index\":1.5}}")
        #expect(decodeWithDecoder(fractional) == .failure(.malformedProgram))
    }

    @Test("a program embedded in a consumer's own Decodable body decodes, and a rejection comes through unchanged")
    func embedded() throws {
        struct Rules: Decodable {
            let version: Int
            let post: Program
        }
        let good = "{\"version\":3,\"post\":\(programText("{\"input\":{}}"))}"
        let rules = try JSONDecoder().decode(Rules.self, from: Data(good.utf8))
        #expect(rules.version == 3)
        #expect(rules.post == Program(languageVersion: 1, parameters: [], output: .input))
        let bad = "{\"version\":3,\"post\":\(programText("{\"bogus\":{}}"))}"
        #expect(throws: ExtractionRejection.unknownOperation("bogus")) {
            try JSONDecoder().decode(Rules.self, from: Data(bad.utf8))
        }
    }

    @Test("an ExtractionExpression decodes on its own")
    func expressionAlone() throws {
        let expression = try JSONDecoder().decode(ExtractionExpression.self, from: Data("{\"first\":{\"of\":{\"input\":{}}}}".utf8))
        #expect(expression == .first(of: .input))
    }

    @Test("JSONValue decodes every kind through a dynamic container, with members sorted by name")
    func jsonValueDecodes() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data("{\"b\":[1,2.5,\"s\",true,null],\"a\":{}}".utf8))
        let expected = JSONValue.object([
            .init(name: "a", value: .object([])),
            .init(name: "b", value: .array([
                .number(JSONNumber(validated: "1")), .number(JSONNumber(validated: "2.5")),
                .string("s"), .bool(true), .null,
            ])),
        ])
        #expect(value == expected)
    }
}

@Suite("Program encoding")
struct ProgramEncodingTests {
    @Test("the canonical encoding is compact, with members sorted by name, written by hand")
    func canonicalBytes() {
        let program = Program(
            languageVersion: 1,
            parameters: ["code"],
            output: .record([
                "title": .optional(of: .asString(of: .first(of: .member(of: .input, name: "t")))),
                "n": .required(label: "n", of: .asInteger(of: .first(of: .literal(.integer(1))))),
            ])
        )
        let expected = "{\"languageVersion\":1,\"output\":{\"record\":{\"n\":{\"required\":{\"label\":\"n\",\"of\":"
            + "{\"asInteger\":{\"of\":{\"first\":{\"of\":{\"literal\":1}}}}}}},\"title\":{\"optional\":{\"of\":"
            + "{\"asString\":{\"of\":{\"first\":{\"of\":{\"member\":{\"name\":\"t\",\"of\":{\"input\":{}}}}}}}}}}}},"
            + "\"parameters\":[\"code\"]}"
        #expect(String(decoding: program.encoded(), as: UTF8.self) == expected)
    }

    @Test("decode, encode, decode is the identity, for every operator", arguments: spellings)
    func roundTrip(spelling: Spelling) {
        guard case .success(let program) = parse(programText(spelling.json)) else {
            Issue.record("did not decode")
            return
        }
        #expect(parse(program.encoded()) == .success(program))
        // Encoding the decoded encoding gives the same bytes: the form is canonical.
        guard case .success(let again) = parse(program.encoded()) else { return }
        #expect(again.encoded() == program.encoded())
    }

    @Test("the Codable route encodes to a program the strict route reads back equal")
    func codableEncode() throws {
        let program = Program(languageVersion: 1, parameters: ["a"], output: .coalesce([.input, .param("a")]))
        let data = try JSONEncoder().encode(program)
        #expect(parse(data) == .success(program))
    }

    @Test("strings with quotes, backslashes, control characters and non-ASCII survive the canonical form")
    func stringEscapes() {
        let name = "q\"b\\n\n\t\u{1}\u{e9}\u{1F600}"
        let program = Program(languageVersion: 1, parameters: [], output: .member(of: .input, name: name))
        let bytes = program.encoded()
        #expect(parse(bytes) == .success(program))
        #expect(String(decoding: bytes, as: UTF8.self).contains("\\u0001"))
        #expect(String(decoding: bytes, as: UTF8.self).contains("\u{e9}\u{1F600}"))
    }
}
