import Foundation
import Testing
@testable import SwiftExtractionRules

/// The executable specification: `Fixtures/Semantics/*.json`.
///
/// Each file is `{"format": 1, "cases": [case, ...]}`. A case is
///
/// ```
/// { "name": "...", "note": "...",                 // name unique across all files; note optional
///   "schema": <schema>,                            // "string" | "integer" | "boolean" | "url"
///                                                  //   | {"optional": S} | {"list": S} | {"record": {name: S}}
///   "signals": ["login"],                          // optional: the consumer's declared signals
///   "limits": {"fuel": 50},                        // optional: any ExtractionLimits field, by name
///   "program": <program>  |  "programText": "...", // a program as JSON, or as raw text (for duplicate members)
///   "parameters": {"code": "A1"},
///   "input": <any JSON>   |  "inputText": "...",   // the input as JSON, or as raw text (for malformed input)
///   "expected": {"value": V}                       // V in the shape of the schema; a url is a string; an
///                                                  //   absent optional is an omitted member
///            |  {"failure": "missing", "label": "x"}   // an ExtractionFailure case; `label` is its associated string
///            |  {"rejection": "tooDeep"}               // an ExtractionRejection thrown by `Program(parsing:)` or `Extractor.init`
///            |  {"rejection": "unknownOperation", "name": "x"}
///            |  {"rejection": "outputDoesNotMatchSchema", "path": "items[].url"} }
/// ```
///
/// The expected results are written by hand from `WritingExtractionRules.md`. This phase checks that the file is
/// well formed and that the validator treats every program as the case says; Phase 2b adds the evaluator, which must
/// satisfy every `value` and `failure` case.
struct FixtureError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum ExpectedOutcome: Equatable {
    case value(JSONValue)
    case failure(name: String, label: String?)
    case rejection(name: String, detail: String?)
}

enum CaseInput {
    case json(JSONValue)
    case text(String)
}

enum CaseProgram {
    case json(JSONValue)
    case text(String)
}

struct SemanticCase {
    let file: String
    let name: String
    let schema: Schema
    let signals: Set<String>
    let limits: ExtractionLimits
    let program: CaseProgram
    let parameters: [String: String]
    let input: CaseInput
    let expected: ExpectedOutcome

    var programData: Data {
        switch program {
        case .json(let value): return Data(TestSerializer.serialize(value).utf8)
        case .text(let text): return Data(text.utf8)
        }
    }

    var inputData: Data {
        switch input {
        case .json(let value): return Data(TestSerializer.serialize(value).utf8)
        case .text(let text): return Data(text.utf8)
        }
    }
}

enum SemanticFixtures {
    static let directory: URL = (Bundle.module.resourceURL ?? Bundle.module.bundleURL).appendingPathComponent("Fixtures/Semantics")

    static let limitFields: Set<String> = [
        "programNodes", "programDepth", "iterationNesting", "inputBytes", "jsonDepth", "jsonNodes", "fuel",
        "outputRecords", "outputBytes", "stringBytes", "inputStringBytes", "programBytes", "parseExpansions",
    ]
    static let failureNames: Set<String> = [
        "inputTooLarge", "inputMalformed", "parameterMissing", "missing", "wrongType", "budgetExceeded", "signal",
    ]
    static let rejectionNames: Set<String> = [
        "malformedProgram", "unknownOperation", "tooLarge", "tooDeep", "tooNested", "outputDoesNotMatchSchema",
    ]

    static func load() throws -> [SemanticCase] {
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var cases: [SemanticCase] = []
        for url in urls {
            let document: JSONValue
            do {
                document = try BoundedJSON.read(try Data(contentsOf: url), limits: bigLimits, duplicates: .reject)
            } catch {
                throw FixtureError("\(url.lastPathComponent): not strict JSON (\(error))")
            }
            guard case .object = document, document.member(named: "format") == .number(JSONNumber(validated: "1")),
                  case .array(let items)? = document.member(named: "cases")
            else { throw FixtureError("\(url.lastPathComponent): needs \"format\": 1 and a \"cases\" array") }
            guard case .object(let members) = document, members.count == 2 else {
                throw FixtureError("\(url.lastPathComponent): only \"format\" and \"cases\" are allowed at the top level")
            }
            for item in items { cases.append(try parseCase(item, file: url.lastPathComponent)) }
        }
        return cases
    }

    static var bigLimits: ExtractionLimits {
        var limits = ExtractionLimits()
        limits.jsonNodes = 5_000_000
        limits.inputBytes = 64 << 20
        return limits
    }

    static func parseCase(_ value: JSONValue, file: String) throws -> SemanticCase {
        guard case .object(let members) = value else { throw FixtureError("\(file): a case must be an object") }
        let allowed: Set<String> = ["name", "note", "schema", "signals", "limits", "program", "programText", "parameters", "input", "inputText", "expected"]
        for member in members where !allowed.contains(member.name) {
            throw FixtureError("\(file): unknown case member \(member.name)")
        }
        guard case .string(let name)? = value.member(named: "name"), !name.isEmpty else { throw FixtureError("\(file): a case needs a name") }
        func fail(_ message: String) -> FixtureError { FixtureError("\(file): \(name): \(message)") }
        if let note = value.member(named: "note"), case .string = note {} else if value.member(named: "note") != nil {
            throw fail("note must be a string")
        }
        guard let schemaValue = value.member(named: "schema") else { throw fail("needs a schema") }
        let schema = try parseSchema(schemaValue, fail: fail)
        var signals: Set<String> = []
        if let list = value.member(named: "signals") {
            guard case .array(let names) = list else { throw fail("signals must be an array") }
            for entry in names {
                guard case .string(let text) = entry else { throw fail("a signal must be a string") }
                signals.insert(text)
            }
        }
        var limits = ExtractionLimits()
        if let limitValue = value.member(named: "limits") {
            guard case .object(let fields) = limitValue else { throw fail("limits must be an object") }
            for field in fields {
                guard limitFields.contains(field.name), case .number(let number) = field.value, let amount = number.integer else {
                    throw fail("bad limit \(field.name)")
                }
                switch field.name {
                case "programNodes": limits.programNodes = amount
                case "programDepth": limits.programDepth = amount
                case "iterationNesting": limits.iterationNesting = amount
                case "inputBytes": limits.inputBytes = amount
                case "jsonDepth": limits.jsonDepth = amount
                case "jsonNodes": limits.jsonNodes = amount
                case "fuel": limits.fuel = amount
                case "outputRecords": limits.outputRecords = amount
                case "outputBytes": limits.outputBytes = amount
                case "stringBytes": limits.stringBytes = amount
                case "inputStringBytes": limits.inputStringBytes = amount
                case "programBytes": limits.programBytes = amount
                default: limits.parseExpansions = amount
                }
            }
        }
        let program: CaseProgram
        switch (value.member(named: "program"), value.member(named: "programText")) {
        case (let json?, nil): program = .json(json)
        case (nil, .string(let text)?): program = .text(text)
        default: throw fail("needs exactly one of program and programText (a string)")
        }
        var parameters: [String: String] = [:]
        guard case .object(let parameterMembers)? = value.member(named: "parameters") else { throw fail("needs parameters (an object)") }
        for parameter in parameterMembers {
            guard case .string(let text) = parameter.value else { throw fail("a parameter value must be a string") }
            parameters[parameter.name] = text
        }
        let input: CaseInput
        switch (value.member(named: "input"), value.member(named: "inputText")) {
        case (let json?, nil): input = .json(json)
        case (nil, .string(let text)?): input = .text(text)
        default: throw fail("needs exactly one of input and inputText (a string)")
        }
        guard let expectedValue = value.member(named: "expected"), case .object(let expectedMembers) = expectedValue else {
            throw fail("needs expected (an object)")
        }
        let expected: ExpectedOutcome
        if let outcome = expectedValue.member(named: "value") {
            guard expectedMembers.count == 1 else { throw fail("expected.value stands alone") }
            guard conforms(outcome, to: schema) else { throw fail("expected.value does not conform to the schema") }
            expected = .value(outcome)
        } else if case .string(let failureName)? = expectedValue.member(named: "failure") {
            guard failureNames.contains(failureName) else { throw fail("unknown failure \(failureName)") }
            let needsLabel = ["parameterMissing", "missing", "wrongType", "signal"].contains(failureName)
            let label: String?
            if case .string(let text)? = expectedValue.member(named: "label") { label = text } else { label = nil }
            guard needsLabel == (label != nil), expectedMembers.count == (needsLabel ? 2 : 1) else {
                throw fail("failure \(failureName) \(needsLabel ? "needs" : "has no") label")
            }
            expected = .failure(name: failureName, label: label)
        } else if case .string(let rejectionName)? = expectedValue.member(named: "rejection") {
            guard rejectionNames.contains(rejectionName) else { throw fail("unknown rejection \(rejectionName)") }
            var detail: String?
            if case .string(let text)? = expectedValue.member(named: "name") { detail = text }
            if case .string(let text)? = expectedValue.member(named: "path") { detail = text }
            let needsDetail = ["unknownOperation", "outputDoesNotMatchSchema"].contains(rejectionName)
            guard needsDetail == (detail != nil), expectedMembers.count == (needsDetail ? 2 : 1) else {
                throw fail("rejection \(rejectionName) \(needsDetail ? "needs" : "has no") name or path")
            }
            expected = .rejection(name: rejectionName, detail: detail)
        } else {
            throw fail("expected must hold value, failure or rejection")
        }
        return SemanticCase(
            file: file, name: name, schema: schema, signals: signals, limits: limits, program: program,
            parameters: parameters, input: input, expected: expected
        )
    }

    static func parseSchema(_ value: JSONValue, fail: (String) -> FixtureError) throws -> Schema {
        switch value {
        case .string("string"): return .string
        case .string("integer"): return .integer
        case .string("boolean"): return .boolean
        case .string("url"): return .url
        case .object(let members) where members.count == 1:
            let member = members[0]
            switch member.name {
            case "optional": return .optional(try parseSchema(member.value, fail: fail))
            case "list": return .list(try parseSchema(member.value, fail: fail))
            case "record":
                guard case .object(let fields) = member.value else { throw fail("record needs an object") }
                var result: [String: Schema] = [:]
                for field in fields { result[field.name] = try parseSchema(field.value, fail: fail) }
                return .record(result)
            default: throw fail("unknown schema form \(member.name)")
            }
        default: throw fail("bad schema")
        }
    }

    /// Whether `value` is a value the schema describes: records may omit optional fields, nothing else is omitted.
    static func conforms(_ value: JSONValue, to schema: Schema) -> Bool {
        switch (schema, value) {
        case (.string, .string), (.boolean, .bool): return true
        case (.integer, .number(let number)): return number.integer != nil
        case (.url, .string(let text)): return text.lowercased().hasPrefix("https://")
        case (.optional(let inner), _): return conforms(value, to: inner)
        case (.list(let element), .array(let items)): return items.allSatisfy { conforms($0, to: element) }
        case (.record(let fields), .object(let members)):
            let names = Set(members.map(\.name))
            guard names.count == members.count, names.isSubset(of: Set(fields.keys)) else { return false }
            for (key, fieldSchema) in fields {
                if let member = value.member(named: key) {
                    guard conforms(member, to: fieldSchema) else { return false }
                } else if case .optional = fieldSchema {
                    continue
                } else {
                    return false
                }
            }
            return true
        default: return false
        }
    }

    /// What `Program(parsing:)` and `Extractor.init` do with this case's program, as the rejection name and detail.
    static func outcome(of testCase: SemanticCase) -> (name: String, detail: String?)? {
        do {
            let program = try Program(parsing: testCase.programData, limits: testCase.limits)
            _ = try Extractor(program, schema: testCase.schema, signals: testCase.signals, limits: testCase.limits)
            return nil
        } catch {
            switch error {
            case .malformedProgram: return ("malformedProgram", nil)
            case .unknownOperation(let name): return ("unknownOperation", name)
            case .tooLarge: return ("tooLarge", nil)
            case .tooDeep: return ("tooDeep", nil)
            case .tooNested: return ("tooNested", nil)
            case .outputDoesNotMatchSchema(let path): return ("outputDoesNotMatchSchema", path)
            default: return ("other", nil)
            }
        }
    }
}

@Suite("Executable specification: the semantics fixtures")
struct SemanticsFixtureTests {
    @Test("the files load, hold at least 80 cases, and every case is well formed")
    func wellFormed() throws {
        let cases = try SemanticFixtures.load()
        #expect(cases.count >= 80)
        #expect(Set(cases.map(\.name)).count == cases.count)
        #expect(!cases.contains { $0.name.isEmpty })
    }

    @Test("every program is accepted by the validator, or rejected exactly as its case says")
    func validatorAgrees() throws {
        let cases = try SemanticFixtures.load()
        var checked = 0
        for testCase in cases {
            let actual = SemanticFixtures.outcome(of: testCase)
            switch testCase.expected {
            case .rejection(let name, let detail):
                #expect(actual?.name == name, "\(testCase.name): expected rejection \(name), got \(String(describing: actual))")
                #expect(actual?.detail == detail, "\(testCase.name): detail")
            case .value, .failure:
                #expect(actual == nil, "\(testCase.name): the program must be accepted, got \(String(describing: actual))")
            }
            checked += 1
        }
        #expect(checked == cases.count)
    }

    @Test("parameters: every declared parameter is supplied, except in the parameterMissing cases, which omit exactly the one named")
    func parametersConsistent() throws {
        for testCase in try SemanticFixtures.load() {
            guard case .success(let program) = parse(testCase.programData, limits: testCase.limits) else { continue }
            let declared = Set(program.parameters)
            switch testCase.expected {
            case .failure(name: "parameterMissing", label: let label?):
                #expect(declared.contains(label) && testCase.parameters[label] == nil, "\(testCase.name)")
            case .rejection:
                break
            default:
                #expect(declared.isSubset(of: Set(testCase.parameters.keys)), "\(testCase.name): missing parameter")
            }
        }
    }

    @Test("inputs: a case expecting inputMalformed or inputTooLarge has input the reader really refuses so; every other input is readable")
    func inputsConsistent() throws {
        for testCase in try SemanticFixtures.load() {
            let result = attempt(testCase.inputData, limits: testCase.limits)
            switch testCase.expected {
            case .failure(name: "inputMalformed", label: nil):
                #expect(result == .failure(.inputMalformed), "\(testCase.name)")
            case .failure(name: "inputTooLarge", label: nil):
                // Either the reader refuses the input, or the program parses a string out of it and that is too large.
                if case .failure(let failure) = result {
                    #expect(failure == .inputTooLarge, "\(testCase.name)")
                } else if case .success(let program) = parse(testCase.programData, limits: testCase.limits) {
                    var parses = false
                    program.output.visit { if $0.operatorName == "parseJSON" { parses = true } }
                    #expect(parses, "\(testCase.name): the input is readable, so the program must parse something")
                }
            case .rejection, .failure(name: "parameterMissing", label: _):
                break
            default:
                if case .failure = result { Issue.record("\(testCase.name): the input must be readable") }
            }
        }
    }

    @Test("coverage: every operator, every failure and every rejection is exercised by some case")
    func coverage() throws {
        let cases = try SemanticFixtures.load()
        var operators: Set<String> = []
        var failures: Set<String> = []
        var rejections: Set<String> = []
        for testCase in cases {
            if case .success(let program) = parse(testCase.programData, limits: testCase.limits) {
                program.output.visit { operators.insert($0.operatorName) }
            }
            switch testCase.expected {
            case .failure(let name, _): failures.insert(name)
            case .rejection(let name, _): rejections.insert(name)
            case .value: break
            }
        }
        let missingOperators = Node.allOperatorNames.subtracting(operators)
        #expect(missingOperators.isEmpty, "operators with no case: \(missingOperators.sorted())")
        #expect(failures == SemanticFixtures.failureNames, "failures with no case: \(SemanticFixtures.failureNames.subtracting(failures).sorted())")
        #expect(rejections == SemanticFixtures.rejectionNames, "rejections with no case: \(SemanticFixtures.rejectionNames.subtracting(rejections).sorted())")
    }

    @Test("the vocabulary is exactly the closed set of the proposal and its section 21")
    func vocabularyIsClosed() {
        let expected: Set<String> = [
            "input", "current", "param", "literal", "let", "ref", "member", "element", "elements", "find", "first", "filter",
            "maxBy", "coalesce", "parseJSON", "stringAfterKey", "ifExists", "signal", "trimmed", "has", "equals", "oneOf",
            "startsWith", "contains", "any", "all", "number", "multiply", "orZero", "memberCount", "record", "list",
            "required", "optional", "asString", "asInteger", "asBoolean", "asURL", "nonEmpty",
        ]
        #expect(Node.allOperatorNames == expected)
        #expect(expected.count == 39)
    }

    @Test("the worked program in the article is the program in the fixtures, byte for byte after decoding")
    func articleMatchesFixture() throws {
        let here = URL(fileURLWithPath: #filePath)
        let article = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SwiftExtractionRules/SwiftExtractionRules.docc/WritingExtractionRules.md")
        let text = try String(contentsOf: article, encoding: .utf8)
        guard let marker = text.range(of: "<!-- worked-program -->") else {
            Issue.record("the article has no worked-program marker")
            return
        }
        let afterMarker = text[marker.upperBound...]
        guard let open = afterMarker.range(of: "```json\n"), let close = afterMarker.range(of: "\n```", range: open.upperBound..<afterMarker.endIndex) else {
            Issue.record("the article's worked program is not in a json block")
            return
        }
        let block = String(afterMarker[open.upperBound..<close.lowerBound])
        let fixture = try Data(contentsOf: SemanticFixtures.directory.appendingPathComponent("catalogue.program"))
        guard case .success(let fromArticle) = parse(block), case .success(let fromFixture) = parse(fixture) else {
            Issue.record("the worked program does not parse")
            return
        }
        #expect(fromArticle == fromFixture)
        #expect(rejection(of: fromFixture, schema: catalogueSchema, signals: ["login", "gone"]) == nil)
        // The cases named for the worked program all use that program.
        let workedCases = try SemanticFixtures.load().filter { $0.name.hasPrefix("worked:") }
        #expect(workedCases.count >= 4)
        for testCase in workedCases {
            #expect(parse(testCase.programData) == .success(fromFixture), "\(testCase.name)")
        }
    }
}
