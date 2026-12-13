import Foundation
import Testing
@testable import SwiftExtractionRules

@Suite("Validator: sizes and limits")
struct ValidatorLimitTests {
    @Test("program nodes: exactly the limit is accepted, one more is tooLarge")
    func nodeLimit() {
        // chain(n) has n + 3 nodes (required, asString, n firsts, input).
        var limits = ExtractionLimits()
        limits.programNodes = 8
        #expect(rejection(of: chain(5), schema: .string, limits: limits) == nil)
        #expect(rejection(of: chain(6), schema: .string, limits: limits) == .tooLarge)
    }

    @Test("program nodes are counted wide as well as deep, through predicates and numbers")
    func nodeLimitWide() {
        // required, asString, first, maxBy, input, memberCount, current = 7 nodes.
        let expression = text(.maxBy(of: .input, key: .memberCount(of: .current)))
        var limits = ExtractionLimits()
        limits.programNodes = 7
        #expect(rejection(of: expression, schema: .string, limits: limits) == nil)
        limits.programNodes = 6
        #expect(rejection(of: expression, schema: .string, limits: limits) == .tooLarge)
        // required, asString, first, filter, input, has = 6 nodes.
        let filtered = text(.filter(of: .input, where: .has("a")))
        limits.programNodes = 6
        #expect(rejection(of: filtered, schema: .string, limits: limits) == nil)
        limits.programNodes = 5
        #expect(rejection(of: filtered, schema: .string, limits: limits) == .tooLarge)
    }

    @Test("program depth: exactly the limit is accepted, one more is tooDeep")
    func depthLimit() {
        var limits = ExtractionLimits()
        limits.programDepth = 8
        #expect(rejection(of: chain(5), schema: .string, limits: limits) == nil)   // depth 8
        #expect(rejection(of: chain(6), schema: .string, limits: limits) == .tooDeep)   // depth 9
    }

    @Test("a wide program is not deep: depth counts the longest path only")
    func depthIsNotWidth() {
        let wide = text(.coalesce(Array(repeating: ExtractionExpression.input, count: 50)))
        var limits = ExtractionLimits()
        limits.programDepth = 5
        #expect(rejection(of: wide, schema: .string, limits: limits) == nil)
        limits.programDepth = 4
        #expect(rejection(of: wide, schema: .string, limits: limits) == .tooDeep)
    }

    /// `list` nested `levels` deep, innermost mapping `current` to strings.
    private func nestedLists(_ levels: Int) -> (ExtractionExpression, Schema) {
        var expression = ExtractionExpression.asString(of: .current)
        var schema = Schema.string
        for level in 0..<levels {
            expression = .list(over: level == levels - 1 ? .input : .current, element: expression)
            schema = .list(schema)
        }
        return (expression, schema)
    }

    @Test("iteration nesting: exactly the limit is accepted, one more is tooNested")
    func nestingLimit() {
        var limits = ExtractionLimits()
        limits.iterationNesting = 2
        let two = nestedLists(2)
        #expect(rejection(of: two.0, schema: two.1, limits: limits) == nil)
        let three = nestedLists(3)
        #expect(rejection(of: three.0, schema: three.1, limits: limits) == .tooNested)
        limits.iterationNesting = 3
        #expect(rejection(of: three.0, schema: three.1, limits: limits) == nil)
    }

    @Test("iteration nesting is counted through where, key and element, not through the iterated operand")
    func nestingThroughBodies() {
        var limits = ExtractionLimits()
        limits.iterationNesting = 1
        // elements inside the `of` of another elements is sequential, not nested: level 1.
        let sequential = text(.elements(of: .elements(of: .input)))
        #expect(rejection(of: sequential, schema: .string, limits: limits) == nil)
        // elements inside a filter's predicate-free body is not possible; inside maxBy's key it is: level 2.
        let nestedInKey = text(.maxBy(of: .input, key: .number(of: .first(of: .elements(of: .current)))))
        #expect(rejection(of: nestedInKey, schema: .string, limits: limits) == .tooNested)
        // find inside list's element: level 2.
        let nestedInElement = ExtractionExpression.list(over: .input, element: text(.find(in: .current, where: .has("a"), maxDepth: 2)))
        #expect(rejection(of: nestedInElement, schema: .list(.string), limits: limits) == .tooNested)
        limits.iterationNesting = 2
        #expect(rejection(of: nestedInElement, schema: .list(.string), limits: limits) == nil)
        // A find inside another find's `to` expression is inside its where: nested.
        let nestedInWhere = text(.find(in: .input, where: .equals(member: "a", to: .first(of: .find(in: .current, where: .has("b"), maxDepth: 2))), maxDepth: 2))
        limits.iterationNesting = 1
        #expect(rejection(of: nestedInWhere, schema: .string, limits: limits) == .tooNested)
    }

    @Test("literal strings: exactly stringBytes is accepted, one byte more is tooLarge, measured in UTF-8 bytes")
    func literalLength() {
        var limits = ExtractionLimits()
        limits.stringBytes = 5
        #expect(rejection(of: text(.literal(.string("abcde"))), schema: .string, limits: limits) == nil)
        #expect(rejection(of: text(.literal(.string("abcdef"))), schema: .string, limits: limits) == .tooLarge)
        #expect(rejection(of: text(.literal(.string("\u{e9}\u{e9}"))), schema: .string, limits: limits) == nil)   // 4 bytes
        #expect(rejection(of: text(.literal(.string("\u{e9}\u{e9}\u{e9}"))), schema: .string, limits: limits) == .tooLarge)   // 6
    }

    @Test("every other literal string is bounded too: member names, oneOf values, prefixes, texts")
    func otherStringsBounded() {
        var limits = ExtractionLimits()
        limits.stringBytes = 3
        #expect(rejection(of: text(.member(of: .input, name: "abc")), schema: .string, limits: limits) == nil)
        #expect(rejection(of: text(.member(of: .input, name: "abcd")), schema: .string, limits: limits) == .tooLarge)
        let oneOf = text(.filter(of: .input, where: .oneOf(member: "k", values: [.string("abcd")])))
        #expect(rejection(of: oneOf, schema: .string, limits: limits) == .tooLarge)
        let prefix = text(.filter(of: .input, where: .startsWith(member: "k", prefix: "abcd")))
        #expect(rejection(of: prefix, schema: .string, limits: limits) == .tooLarge)
        let contains = text(.filter(of: .input, where: .contains(member: "k", text: "abcd")))
        #expect(rejection(of: contains, schema: .string, limits: limits) == .tooLarge)
        let has = text(.filter(of: .input, where: .has("abcd")))
        #expect(rejection(of: has, schema: .string, limits: limits) == .tooLarge)
    }

    @Test("find.maxDepth must be between 1 and the JSON depth ceiling")
    func findDepthRange() {
        func find(_ depth: Int) -> ExtractionExpression { text(.find(in: .input, where: .has("a"), maxDepth: depth)) }
        #expect(rejection(of: find(0), schema: .string) == .malformedProgram)
        #expect(rejection(of: find(-1), schema: .string) == .malformedProgram)
        #expect(rejection(of: find(1), schema: .string) == nil)
        #expect(rejection(of: find(ExtractionLimits.jsonDepthCeiling), schema: .string) == nil)
        #expect(rejection(of: find(ExtractionLimits.jsonDepthCeiling + 1), schema: .string) == .malformedProgram)
        #expect(rejection(of: find(Int.max), schema: .string) == .malformedProgram)
    }

    @Test("stringAfterKey.key must be non-empty, free of quotes, backslashes and control characters, and at most 128 bytes")
    func stringAfterKeyRules() {
        func scan(_ key: String) -> ExtractionExpression { text(.stringAfterKey(in: .input, key: key)) }
        #expect(rejection(of: scan("payload"), schema: .string) == nil)
        #expect(rejection(of: scan(""), schema: .string) == .malformedProgram)
        #expect(rejection(of: scan("a\"b"), schema: .string) == .malformedProgram)
        #expect(rejection(of: scan("a\\b"), schema: .string) == .malformedProgram)
        #expect(rejection(of: scan("a\nb"), schema: .string) == .malformedProgram)
        #expect(rejection(of: scan(repeated("k", 128)), schema: .string) == nil)
        #expect(rejection(of: scan(repeated("k", 129)), schema: .string) == .tooLarge)
    }

    @Test("oneOf lists have 1 to 64 entries")
    func oneOfBounds() {
        func values(_ count: Int) -> ExtractionExpression {
            text(.filter(of: .input, where: .oneOf(member: "k", values: (0..<count).map { Literal.integer($0) })))
        }
        #expect(rejection(of: values(0), schema: .string) == .malformedProgram)
        #expect(rejection(of: values(1), schema: .string) == nil)
        #expect(rejection(of: values(64), schema: .string) == nil)
        #expect(rejection(of: values(65), schema: .string) == .tooLarge)
    }

    @Test("empty any/all, empty prefix and text, negative or huge element index, one-alternative coalesce are refused")
    func smallRules() {
        #expect(rejection(of: text(.filter(of: .input, where: .any([]))), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.filter(of: .input, where: .all([]))), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.filter(of: .input, where: .startsWith(member: "a", prefix: ""))), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.filter(of: .input, where: .contains(member: "a", text: ""))), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.element(of: .input, index: -1)), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.element(of: .input, index: 0)), schema: .string) == nil)
        #expect(rejection(of: text(.element(of: .input, index: ExtractionLimits.standard.jsonNodes)), schema: .string) == nil)
        #expect(rejection(of: text(.element(of: .input, index: ExtractionLimits.standard.jsonNodes + 1)), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.coalesce([.input])), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.coalesce([])), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.coalesce([.input, .input])), schema: .string) == nil)
    }

    @Test("the language version must be 1: any other is an unknown language, not a malformed program")
    func languageVersion() {
        #expect(rejection(of: chain(1), schema: .string, languageVersion: 1) == nil)
        #expect(rejection(of: chain(1), schema: .string, languageVersion: 2) == .unknownOperation("languageVersion"))
        #expect(rejection(of: chain(1), schema: .string, languageVersion: 0) == .unknownOperation("languageVersion"))
    }
}

@Suite("Validator: names, scope and signals")
struct ValidatorScopeTests {
    @Test("a param must be declared")
    func paramDeclared() {
        let usesCode = text(.member(of: .param("code"), name: "x"))
        #expect(rejection(of: usesCode, schema: .string, parameters: ["code"]) == nil)
        #expect(rejection(of: usesCode, schema: .string, parameters: []) == .malformedProgram)
        #expect(rejection(of: usesCode, schema: .string, parameters: ["other"]) == .malformedProgram)
    }

    @Test("declared parameters are unique identifiers of 1 to 64 characters, at most 64 of them")
    func parameterNames() {
        let body = chain(1)
        #expect(rejection(of: body, schema: .string, parameters: ["a", "a"]) == .malformedProgram)
        #expect(rejection(of: body, schema: .string, parameters: [""]) == .malformedProgram)
        #expect(rejection(of: body, schema: .string, parameters: ["a b"]) == .malformedProgram)
        #expect(rejection(of: body, schema: .string, parameters: ["\u{e9}"]) == .malformedProgram)
        #expect(rejection(of: body, schema: .string, parameters: [repeated("p", 64)]) == nil)
        #expect(rejection(of: body, schema: .string, parameters: [repeated("p", 65)]) == .malformedProgram)
        #expect(rejection(of: body, schema: .string, parameters: (0..<64).map { "p\($0)" }) == nil)
        #expect(rejection(of: body, schema: .string, parameters: (0..<65).map { "p\($0)" }) == .malformedProgram)
    }

    @Test("a ref must name a let that is in scope")
    func refScope() {
        let ok = text(.bind(name: "m", value: .input, in: .ref("m")))
        #expect(rejection(of: ok, schema: .string) == nil)
        #expect(rejection(of: text(.ref("m")), schema: .string) == .malformedProgram)
        // The value of a let does not see its own name.
        #expect(rejection(of: text(.bind(name: "m", value: .ref("m"), in: .ref("m"))), schema: .string) == .malformedProgram)
        // A name is not visible after its `in`.
        let leaked = text(.coalesce([.bind(name: "m", value: .input, in: .ref("m")), .ref("m")]))
        #expect(rejection(of: leaked, schema: .string) == .malformedProgram)
        // A let is visible inside nested iteration bodies.
        let nested = ExtractionExpression.bind(name: "m", value: .input, in: .list(over: .elements(of: .input), element: text(.ref("m"))))
        #expect(rejection(of: nested, schema: .list(.string)) == nil)
    }

    @Test("a let may not shadow another let that is in scope; siblings may reuse a name")
    func shadowing() {
        let shadow = text(.bind(name: "m", value: .input, in: .bind(name: "m", value: .input, in: .ref("m"))))
        #expect(rejection(of: shadow, schema: .string) == .malformedProgram)
        let shadowInValue = text(.bind(name: "m", value: .bind(name: "m", value: .input, in: .ref("m")), in: .ref("m")))
        #expect(rejection(of: shadowInValue, schema: .string) == nil)   // the value does not see the outer name
        let siblings = text(.coalesce([
            .bind(name: "m", value: .input, in: .ref("m")),
            .bind(name: "m", value: .input, in: .ref("m")),
        ]))
        #expect(rejection(of: siblings, schema: .string) == nil)
        let different = text(.bind(name: "a", value: .input, in: .bind(name: "b", value: .ref("a"), in: .ref("b"))))
        #expect(rejection(of: different, schema: .string) == nil)
    }

    @Test("let names are identifiers of 1 to 64 characters")
    func letNames() {
        func bound(_ name: String) -> ExtractionExpression { text(.bind(name: name, value: .input, in: .ref(name))) }
        #expect(rejection(of: bound("media_2"), schema: .string) == nil)
        #expect(rejection(of: bound(""), schema: .string) == .malformedProgram)
        #expect(rejection(of: bound("a-b"), schema: .string) == .malformedProgram)
        #expect(rejection(of: bound(repeated("n", 64)), schema: .string) == nil)
        #expect(rejection(of: bound(repeated("n", 65)), schema: .string) == .malformedProgram)
    }

    @Test("current is only in scope in a where, a key, or a list element")
    func currentScope() {
        #expect(rejection(of: text(.current), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.member(of: .current, name: "a")), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.filter(of: .current, where: .has("a"))), schema: .string) == .malformedProgram)
        #expect(rejection(of: text(.filter(of: .input, where: .equals(member: "a", to: .current))), schema: .string) == nil)
        #expect(rejection(of: text(.maxBy(of: .input, key: .number(of: .current))), schema: .string) == nil)
        #expect(rejection(of: text(.find(in: .input, where: .equals(member: "a", to: .current), maxDepth: 3)), schema: .string) == nil)
        #expect(rejection(of: .list(over: .input, element: .asString(of: .current)), schema: .list(.string)) == nil)
        // The `over` of a list is outside its body.
        #expect(rejection(of: .list(over: .current, element: .asString(of: .current)), schema: .list(.string)) == .malformedProgram)
        // A let value is evaluated where it stands, outside the body that follows it.
        #expect(rejection(of: .list(over: .input, element: .bind(name: "x", value: .current, in: .asString(of: .ref("x")))), schema: .list(.string)) == nil)
    }

    @Test("a signal must be in the consumer's declared set")
    func signalSet() {
        let program = ExtractionExpression.ifExists(of: .input, then: .record([:]), else: .signal("login"))
        #expect(rejection(of: program, schema: .record([:]), signals: ["login"]) == nil)
        #expect(rejection(of: program, schema: .record([:]), signals: []) == .malformedProgram)
        #expect(rejection(of: program, schema: .record([:]), signals: ["gone"]) == .malformedProgram)
        #expect(rejection(of: program, schema: .record([:]), signals: ["login", "gone"]) == nil)
    }

    @Test("asURL and required labels are 1 to 64 printable ASCII characters")
    func labels() {
        func url(_ label: String) -> ExtractionExpression { .required(label: "u", of: .asURL(label: label, of: .first(of: .input))) }
        func required(_ label: String) -> ExtractionExpression { .required(label: label, of: .asString(of: .first(of: .input))) }
        let makers: [(String) -> ExtractionExpression] = [url, required]
        let schemas: [Schema] = [.url, .string]
        for (make, schema) in zip(makers, schemas) {
            #expect(rejection(of: make("image address"), schema: schema) == nil)
            #expect(rejection(of: make("a"), schema: schema) == nil)
            #expect(rejection(of: make(repeated("L", 64)), schema: schema) == nil)
            #expect(rejection(of: make(""), schema: schema) == .malformedProgram)
            #expect(rejection(of: make(repeated("L", 65)), schema: schema) == .malformedProgram)
            #expect(rejection(of: make("caf\u{e9}"), schema: schema) == .malformedProgram)
            #expect(rejection(of: make("tab\there"), schema: schema) == .malformedProgram)
            #expect(rejection(of: make("new\nline"), schema: schema) == .malformedProgram)
            #expect(rejection(of: make("\u{7F}"), schema: schema) == .malformedProgram)
        }
    }

    @Test("record field names are 1 to 64 printable ASCII characters")
    func fieldNames() {
        func record(_ name: String) -> ExtractionExpression { .record([name: .required(label: "x", of: .asString(of: .first(of: .input)))]) }
        func schema(_ name: String) -> Schema { .record([name: .string]) }
        #expect(rejection(of: record("title"), schema: schema("title")) == nil)
        #expect(rejection(of: record(""), schema: schema("")) == .malformedProgram)
        #expect(rejection(of: record(repeated("f", 65)), schema: schema(repeated("f", 65))) == .malformedProgram)
        #expect(rejection(of: record("caf\u{e9}"), schema: schema("caf\u{e9}")) == .malformedProgram)
    }
}

@Suite("Validator: static types and the output schema")
struct ValidatorTypeTests {
    private let item = Schema.record(["kind": .string, "url": .url, "width": .integer, "height": .integer])

    @Test("a record with required and optional fields matches its schema")
    func matches() {
        let program = ExtractionExpression.record([
            "title": .optional(of: .asString(of: .first(of: .member(of: .input, name: "title")))),
            "id": .required(label: "id", of: .asString(of: .first(of: .member(of: .input, name: "id")))),
        ])
        let schema = Schema.record(["title": .optional(.string), "id": .string])
        #expect(rejection(of: program, schema: schema) == nil)
    }

    @Test("a required field that is not wrapped in required fails, with its path")
    func requiredFieldNeedsRequired() {
        let program = ExtractionExpression.record(["id": .asString(of: .first(of: .member(of: .input, name: "id")))])
        #expect(rejection(of: program, schema: .record(["id": .string])) == .outputDoesNotMatchSchema(path: "id"))
    }

    @Test("an optional schema accepts an optional or a required expression; a required schema accepts only required")
    func cardinalityAgainstSchema() {
        let optionalExpression = ExtractionExpression.asInteger(of: .first(of: .input))
        let requiredExpression = ExtractionExpression.required(label: "n", of: optionalExpression)
        #expect(rejection(of: field(optionalExpression), schema: fieldSchema(.optional(.integer))) == nil)
        #expect(rejection(of: field(requiredExpression), schema: fieldSchema(.optional(.integer))) == nil)
        #expect(rejection(of: field(requiredExpression), schema: fieldSchema(.integer)) == nil)
        #expect(rejection(of: field(optionalExpression), schema: fieldSchema(.integer)) == .outputDoesNotMatchSchema(path: "f"))
    }

    @Test("the root must always produce a value: an optional root schema, or an optional root expression, is refused")
    func rootIsNotOptional() {
        #expect(rejection(of: chain(1), schema: .optional(.string)) == .outputDoesNotMatchSchema(path: ""))
        #expect(rejection(of: .asString(of: .first(of: .input)), schema: .string) == .outputDoesNotMatchSchema(path: ""))
    }

    @Test("a kind mismatch is reported with the path of the field, through lists")
    func kindMismatchPath() {
        func itemProgram(url: ExtractionExpression) -> ExtractionExpression {
            .record(["items": .list(over: .elements(of: .member(of: .input, name: "variants")), element: .record([
                "kind": .required(label: "kind", of: .asString(of: .first(of: .member(of: .current, name: "kind")))),
                "url": url,
                "width": .required(label: "width", of: .asInteger(of: .first(of: .member(of: .current, name: "w")))),
                "height": .required(label: "height", of: .asInteger(of: .first(of: .member(of: .current, name: "h")))),
            ]))])
        }
        let schema = Schema.record(["items": .list(item)])
        let good = ExtractionExpression.required(label: "url", of: .asURL(label: "url", of: .first(of: .member(of: .current, name: "url"))))
        #expect(rejection(of: itemProgram(url: good), schema: schema) == nil)
        let wrongKind = ExtractionExpression.required(label: "url", of: .asString(of: .first(of: .member(of: .current, name: "url"))))
        #expect(rejection(of: itemProgram(url: wrongKind), schema: schema) == .outputDoesNotMatchSchema(path: "items[].url"))
        let notRequired = ExtractionExpression.asURL(label: "url", of: .first(of: .member(of: .current, name: "url")))
        #expect(rejection(of: itemProgram(url: notRequired), schema: schema) == .outputDoesNotMatchSchema(path: "items[].url"))
    }

    @Test("a record with a field the schema lacks, or lacking one it has, fails at that field")
    func fieldSets() {
        let field = ExtractionExpression.required(label: "a", of: .asString(of: .first(of: .input)))
        #expect(rejection(of: .record(["a": field, "b": field]), schema: .record(["a": .string])) == .outputDoesNotMatchSchema(path: "b"))
        #expect(rejection(of: .record(["a": field]), schema: .record(["a": .string, "b": .string])) == .outputDoesNotMatchSchema(path: "b"))
        #expect(rejection(of: .record(["a": field]), schema: .record(["a": .string, "b": .optional(.string)])) == .outputDoesNotMatchSchema(path: "b"))
        #expect(rejection(of: .record(["a": .record(["x": field])]), schema: .record(["a": .record(["x": .integer])])) == .outputDoesNotMatchSchema(path: "a.x"))
    }

    @Test("the root kind must match: a list is not a record, a string is not a url")
    func rootKind() {
        #expect(rejection(of: .record([:]), schema: .list(.string)) == .outputDoesNotMatchSchema(path: ""))
        #expect(rejection(of: .list(over: .input, element: .asString(of: .current)), schema: .string) == .outputDoesNotMatchSchema(path: ""))
        #expect(rejection(of: .list(over: .input, element: .asString(of: .current)), schema: .list(.url)) == .outputDoesNotMatchSchema(path: "[]"))
        #expect(rejection(of: .input, schema: .string) == .outputDoesNotMatchSchema(path: ""))
        #expect(rejection(of: field(.asBoolean(of: .first(of: .input))), schema: fieldSchema(.optional(.boolean))) == nil)
        #expect(rejection(of: field(.asBoolean(of: .first(of: .input))), schema: fieldSchema(.optional(.integer))) == .outputDoesNotMatchSchema(path: "f"))
    }

    @Test("list elements are single values: an optional element expression is allowed, and a list of lists is checked")
    func listElements() {
        #expect(rejection(of: .list(over: .input, element: .asInteger(of: .first(of: .current))), schema: .list(.integer)) == nil)
        let nested = ExtractionExpression.list(over: .input, element: .list(over: .current, element: .asString(of: .current)))
        #expect(rejection(of: nested, schema: .list(.list(.string))) == nil)
        #expect(rejection(of: nested, schema: .list(.list(.integer))) == .outputDoesNotMatchSchema(path: "[][]"))
    }

    @Test("a program that always signals matches any schema, and a branch that signals takes the type of the other branch")
    func signalIsBottom() {
        #expect(rejection(of: .signal("gone"), schema: .string, signals: ["gone"]) == nil)
        let branch = ExtractionExpression.ifExists(of: .input, then: .required(label: "a", of: .asInteger(of: .first(of: .input))), else: .signal("gone"))
        #expect(rejection(of: branch, schema: .integer, signals: ["gone"]) == nil)
        #expect(rejection(of: branch, schema: .string, signals: ["gone"]) == .outputDoesNotMatchSchema(path: ""))
        let coalesced = ExtractionExpression.coalesce([.asInteger(of: .first(of: .input)), .signal("gone")])
        #expect(rejection(of: coalesced, schema: .integer, signals: ["gone"]) == nil)   // never empty: the signal ends it
    }

    @Test("coalesce and ifExists need alternatives of the same kind")
    func sameKind() {
        let integer = ExtractionExpression.asInteger(of: .first(of: .input))
        let string = ExtractionExpression.asString(of: .first(of: .input))
        let schema = fieldSchema(.optional(.integer))
        #expect(rejection(of: field(.coalesce([integer, string])), schema: schema) == .malformedProgram)
        #expect(rejection(of: field(.ifExists(of: .input, then: integer, else: string)), schema: schema) == .malformedProgram)
        #expect(rejection(of: field(.coalesce([integer, integer])), schema: schema) == nil)
        #expect(rejection(of: field(.ifExists(of: .input, then: integer, else: integer)), schema: schema) == nil)
    }

    @Test("coalesce cardinality: a one anywhere makes it one; ifExists takes the wider of its branches")
    func cardinalityRules() {
        let optionalInt = ExtractionExpression.asInteger(of: .first(of: .input))
        let requiredInt = ExtractionExpression.required(label: "n", of: optionalInt)
        let schema = fieldSchema(.integer)
        #expect(rejection(of: field(.coalesce([optionalInt, requiredInt])), schema: schema) == nil)
        #expect(rejection(of: field(.coalesce([requiredInt, optionalInt])), schema: schema) == nil)
        #expect(rejection(of: field(.coalesce([optionalInt, optionalInt])), schema: schema) == .outputDoesNotMatchSchema(path: "f"))
        #expect(rejection(of: field(.ifExists(of: .input, then: requiredInt, else: requiredInt)), schema: schema) == nil)
        #expect(rejection(of: field(.ifExists(of: .input, then: requiredInt, else: optionalInt)), schema: schema) == .outputDoesNotMatchSchema(path: "f"))
    }

    @Test("operand types: coercions need at most one json value; navigation needs json; required needs at most one value")
    func operandTypes() {
        let optionalString = fieldSchema(.optional(.string))
        // many into a coercion: use first.
        #expect(rejection(of: field(.asString(of: .elements(of: .input))), schema: optionalString) == .malformedProgram)
        #expect(rejection(of: field(.asString(of: .first(of: .elements(of: .input)))), schema: optionalString) == nil)
        // navigation of an output value.
        #expect(rejection(of: field(.member(of: .asString(of: .first(of: .input)), name: "a")), schema: optionalString) == .malformedProgram)
        // raw json that reaches the output is a schema mismatch at its path, not a type error in the operand.
        #expect(rejection(of: .required(label: "x", of: .first(of: .input)), schema: .string) == .outputDoesNotMatchSchema(path: ""))
        // required of many.
        #expect(rejection(of: .required(label: "x", of: .elements(of: .input)), schema: .string) == .malformedProgram)
        // record fields and list elements that are raw json are schema mismatches at their path.
        #expect(rejection(of: .record(["a": .input]), schema: .record(["a": .optional(.string)])) == .outputDoesNotMatchSchema(path: "a"))
        #expect(rejection(of: .list(over: .input, element: .current), schema: .list(.string)) == .outputDoesNotMatchSchema(path: "[]"))
        // a list element is at most one value.
        #expect(rejection(of: .list(over: .input, element: .elements(of: .current)), schema: .list(.string)) == .malformedProgram)
        // a coercion of an output value is a type error.
        #expect(rejection(of: field(.asString(of: .asString(of: .first(of: .input)))), schema: optionalString) == .malformedProgram)
        // a predicate comparison value must be at most one.
        #expect(rejection(of: text(.filter(of: .input, where: .equals(member: "a", to: .elements(of: .input)))), schema: .string) == .malformedProgram)
        // number of many.
        #expect(rejection(of: text(.maxBy(of: .input, key: .number(of: .elements(of: .current)))), schema: .string) == .malformedProgram)
        // nonEmpty takes json, a string or a list, at most one.
        #expect(rejection(of: field(.nonEmpty(of: .first(of: .input))), schema: optionalString) == .outputDoesNotMatchSchema(path: "f"))   // still json
        #expect(rejection(of: field(.asString(of: .nonEmpty(of: .first(of: .input)))), schema: optionalString) == nil)
        #expect(rejection(of: field(.nonEmpty(of: .asString(of: .first(of: .input)))), schema: optionalString) == nil)
        #expect(rejection(of: field(.nonEmpty(of: .list(over: .input, element: .asString(of: .current)))), schema: fieldSchema(.optional(.list(.string)))) == nil)
        #expect(rejection(of: field(.nonEmpty(of: .asInteger(of: .first(of: .input)))), schema: fieldSchema(.optional(.integer))) == .malformedProgram)
        #expect(rejection(of: field(.nonEmpty(of: .elements(of: .input))), schema: optionalString) == .malformedProgram)
    }

    @Test("optional keeps the kind and makes it optional; required of a record or list is accepted")
    func optionalAndRequired() {
        #expect(rejection(of: field(.optional(of: .record([:]))), schema: fieldSchema(.optional(.record([:])))) == nil)
        #expect(rejection(of: field(.optional(of: .record([:]))), schema: fieldSchema(.record([:]))) == .outputDoesNotMatchSchema(path: "f"))
        #expect(rejection(of: .required(label: "r", of: .record([:])), schema: .record([:])) == nil)
        #expect(rejection(of: .required(label: "l", of: .nonEmpty(of: .list(over: .input, element: .asString(of: .current)))), schema: .list(.string)) == nil)
    }

    @Test("the golden cases are kept as given once they have passed")
    func goldenStored() throws {
        // `chain(1)` reads a string from the first of the input: `{}` is present but not a string, so it is a wrong-typed "s".
        let golden = GoldenCase(name: "g", input: Data("{}".utf8), parameters: ["a": "b"], expected: .failure(.wrongType(label: "s")))
        let extractor = try Extractor(Program(languageVersion: 1, parameters: [], output: chain(1)), schema: .string, golden: [golden, golden])
        #expect(extractor.golden == [golden, golden])
        #expect(extractor.schema == .string)
        #expect(extractor.signals.isEmpty)
        #expect(extractor.limits == .standard)
        #expect(extractor.program.output == chain(1))
    }

    @Test("a program with the same shape as the schema but a different order of record fields is accepted: order does not matter")
    func recordOrder() {
        let field = ExtractionExpression.required(label: "a", of: .asString(of: .first(of: .input)))
        #expect(rejection(of: .record(["z": field, "a": field]), schema: .record(["a": .string, "z": .string])) == nil)
    }
}

@Suite("Vocabulary and failures")
struct VocabularyTests {
    @Test("ExtractionFailure carries a signal name, and a signal is not any other failure")
    func signalCase() {
        #expect(ExtractionFailure.signal("login") == .signal("login"))
        #expect(ExtractionFailure.signal("login") != .signal("gone"))
        #expect(ExtractionFailure.signal("login") != .missing(label: "login"))
    }

    @Test("limits gain a program byte bound and a parse expansion bound, with the proposal's defaults")
    func newLimits() {
        #expect(ExtractionLimits.standard.programBytes == 256 << 10)
        #expect(ExtractionLimits.standard.parseExpansions == 2)
    }

    @Test("literals compare by kind and value")
    func literals() {
        #expect(Literal.integer(5) == .integer(5))
        #expect(Literal.integer(5) != .string("5"))
        #expect(Literal.boolean(true) != .integer(1))
        #expect(Literal.integer(-12) == .number(JSONNumber(validated: "-12")))
    }

    @Test("extracted values and schemas are comparable values")
    func values() {
        #expect(ExtractedValue.record(["a": .list([.integer(1)])]) == .record(["a": .list([.integer(1)])]))
        #expect(ExtractedValue.string("1") != .integer(1))
        #expect(Schema.optional(.list(.url)) == .optional(.list(.url)))
        #expect(Schema.list(.url) != .list(.string))
    }
}
