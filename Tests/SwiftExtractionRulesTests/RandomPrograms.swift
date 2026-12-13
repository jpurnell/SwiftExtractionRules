import Foundation
@testable import SwiftExtractionRules

/// Grows random programs from the typing rules of the article: each function returns an expression of the stated static
/// type, so most results pass the validator, and the validator is the judge of the rest. No system randomness.
struct ProgramGenerator {
    var rng: SeededGenerator
    static let names = ["a", "b", "c", "id", "items", "url", "w", "h"]
    static let signalName = "stop"

    init(seed: UInt64) { rng = SeededGenerator(seed: seed) }

    // MARK: Draws

    mutating func below(_ bound: Int) -> Int { Int(rng.next() % UInt64(bound)) }
    mutating func chance(_ numerator: Int, in denominator: Int) -> Bool { below(denominator) < numerator }
    mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
    mutating func name() -> String { pick(Self.names) }

    /// What is in scope: `current`, and bound names by cardinality.
    struct Scope {
        var hasCurrent = false
        var singles: [String] = []
        var manys: [String] = []
        var counter = 0
    }

    // MARK: JSON-kind expressions

    /// A json expression with at most one item.
    mutating func one(_ depth: Int, _ scope: inout Scope) -> ExtractionExpression {
        if depth <= 0 || chance(1, in: 5) { return leaf(&scope) }
        switch below(11) {
        case 0: return .first(of: many(depth - 1, &scope))
        case 1: return .member(of: one(depth - 1, &scope), name: name())
        case 2: return .element(of: one(depth - 1, &scope), index: below(3))
        case 3: return .maxBy(of: many(depth - 1, &scope), key: number(depth - 1, &scope, bodyOf: true))
        case 4: return .coalesce([one(depth - 1, &scope), one(depth - 1, &scope)])
        case 5: return .ifExists(of: one(depth - 1, &scope), then: one(depth - 1, &scope), else: one(depth - 1, &scope))
        case 6: return .parseJSON(of: one(depth - 1, &scope))
        case 7: return .stringAfterKey(in: one(depth - 1, &scope), key: pick(["a", "url", "id"]))
        case 8: return .trimmed(of: one(depth - 1, &scope))
        case 9: return .filter(of: one(depth - 1, &scope), where: predicate(depth - 1, &scope))
        default: return .member(of: .input, name: name())
        }
    }

    mutating func leaf(_ scope: inout Scope) -> ExtractionExpression {
        var options: [ExtractionExpression] = [
            .input, .input, .param("p"), .literal(.string("a")), .literal(.integer(below(5))), .literal(.boolean(chance(1, in: 2))),
            .member(of: .input, name: name()),
        ]
        if scope.hasCurrent { options.append(contentsOf: [.current, .current, .member(of: .current, name: name())]) }
        for single in scope.singles { options.append(.ref(single)) }
        return pick(options)
    }

    /// A json expression with any number of items.
    mutating func many(_ depth: Int, _ scope: inout Scope) -> ExtractionExpression {
        if depth <= 0 { return .elements(of: leaf(&scope)) }
        switch below(10) {
        case 0, 1: return .elements(of: one(depth - 1, &scope))
        case 2: return .elements(of: many(depth - 1, &scope))
        case 3: return .find(in: one(depth - 1, &scope), where: predicate(depth - 1, &scope), maxDepth: 1 + below(8))
        case 4: return .filter(of: many(depth - 1, &scope), where: predicate(depth - 1, &scope))
        case 5: return .member(of: many(depth - 1, &scope), name: name())
        case 6: return .parseJSON(of: many(depth - 1, &scope))
        case 7: return .coalesce([many(depth - 1, &scope), one(depth - 1, &scope)])
        case 8:
            if let name = scope.manys.last { return .ref(name) }
            return .elements(of: .input)
        default:
            return bind(depth - 1, &scope) { generator, inner in generator.many(depth - 1, &inner) }
        }
    }

    /// A `let` whose value is a sequence and whose body is built by `body` with the name in scope.
    mutating func bind(
        _ depth: Int,
        _ scope: inout Scope,
        _ body: (inout ProgramGenerator, inout Scope) -> ExtractionExpression
    ) -> ExtractionExpression {
        scope.counter += 1
        let bound = "v\(scope.counter)"
        let value = many(depth, &scope)
        var inner = scope
        inner.manys.append(bound)
        let result = body(&self, &inner)
        scope.counter = inner.counter
        return .bind(name: bound, value: value, in: result)
    }

    mutating func predicate(_ depth: Int, _ scope: inout Scope) -> ExtractionPredicate {
        var inner = scope
        inner.hasCurrent = true
        if depth <= 0 || chance(3, in: 5) {
            switch below(5) {
            case 0: return .has(name())
            case 1: return .equals(member: name(), to: one(max(depth - 1, 0), &inner))
            case 2: return .oneOf(member: name(), values: [.string("a"), .integer(1), .boolean(true)])
            case 3: return .startsWith(member: name(), prefix: pick(["h", "a", "https"]))
            default: return .contains(member: name(), text: pick(["a", "ex", "/"]))
            }
        }
        let parts = (0..<(1 + below(3))).map { _ in predicate(depth - 1, &scope) }
        return chance(1, in: 2) ? .any(parts) : .all(parts)
    }

    mutating func number(_ depth: Int, _ scope: inout Scope, bodyOf: Bool) -> ExtractionNumber {
        var inner = scope
        inner.hasCurrent = true
        switch below(5) {
        case 0: return .number(of: .member(of: .current, name: name()))
        case 1: return .multiply(.number(of: .member(of: .current, name: name())), .number(of: .member(of: .current, name: name())))
        case 2: return .orZero(.number(of: one(max(depth - 1, 0), &inner)))
        case 3: return .memberCount(of: .current)
        default: return .number(of: one(max(depth - 1, 0), &inner))
        }
    }

    // MARK: Output expressions

    /// A random schema of bounded size.
    mutating func schema(_ depth: Int) -> Schema {
        if depth <= 0 || chance(1, in: 3) { return pick([Schema.string, .integer, .boolean, .url]) }
        if chance(1, in: 3) { return .list(schema(depth - 1)) }
        var fields: [String: Schema] = [:]
        for _ in 0..<(1 + below(3)) {
            let field = chance(1, in: 4) ? Schema.optional(pick([Schema.string, .integer, .boolean, .url])) : schema(depth - 1)
            fields["f\(below(5))"] = field
        }
        return .record(fields)
    }

    /// An expression of the output type `schema`, with cardinality `one` unless the schema is `.optional`.
    mutating func output(_ schema: Schema, _ depth: Int, _ scope: inout Scope, label: String) -> ExtractionExpression {
        switch schema {
        case .string: return .required(label: label, of: .asString(of: one(depth, &scope)))
        case .integer:
            if chance(1, in: 3) {
                return .required(label: label, of: .coalesce([.asInteger(of: one(depth, &scope)), .asInteger(of: .literal(.integer(0)))]))
            }
            return .required(label: label, of: .asInteger(of: one(depth, &scope)))
        case .boolean: return .required(label: label, of: .asBoolean(of: one(depth, &scope)))
        case .url: return .required(label: label, of: .asURL(label: label, of: one(depth, &scope)))
        case .optional(let inner):
            return .optional(of: scalar(inner, depth, &scope, label: label))
        case .record(let fields):
            var built: [String: ExtractionExpression] = [:]
            // Dictionary order differs between processes; the draws must not.
            for name in fields.keys.sorted() {
                guard let field = fields[name] else { continue }
                built[name] = output(field, depth, &scope, label: "\(label).\(name)")
            }
            return .record(built)
        case .list(let element):
            var inner = scope
            inner.hasCurrent = true
            let body: ExtractionExpression
            switch element {
            case .record(let fields):
                var built: [String: ExtractionExpression] = [:]
                for name in fields.keys.sorted() {
                    guard let field = fields[name] else { continue }
                    built[name] = output(field, max(depth - 1, 0), &inner, label: "\(label).\(name)")
                }
                body = .record(built)
            case .list, .optional:
                body = scalar(.string, depth, &inner, label: label)
            default:
                body = scalar(element, depth, &inner, label: label)
            }
            // A list of lists is not generated: the element of a list schema here is a scalar or a record.
            return .list(over: many(depth, &scope), element: body)
        }
    }

    /// An optional-cardinality expression of a scalar kind.
    mutating func scalar(_ schema: Schema, _ depth: Int, _ scope: inout Scope, label: String) -> ExtractionExpression {
        switch schema {
        case .integer: return .asInteger(of: one(depth, &scope))
        case .boolean: return .asBoolean(of: one(depth, &scope))
        case .url: return .asURL(label: label, of: one(depth, &scope))
        default: return .asString(of: one(depth, &scope))
        }
    }

    /// A whole program with its schema: the root is a record (or a list or scalar), sometimes behind a `signal` test and
    /// sometimes inside a `let`.
    mutating func program() -> (program: Program, schema: Schema) {
        var chosen = schema(2)
        if case .list(.list) = chosen { chosen = .list(.string) }
        var scope = Scope()
        var root = output(chosen, 3, &scope, label: "r")
        if chance(1, in: 4) {
            root = .ifExists(of: one(2, &scope), then: .signal(Self.signalName), else: root)
        }
        if chance(1, in: 4) {
            scope.counter += 1
            root = .bind(name: "root\(scope.counter)", value: many(2, &scope), in: root)
        }
        return (Program(parameters: ["p"], output: root), chosen)
    }
}

/// Random JSON documents over the generator's vocabulary, so that navigation sometimes lands.
struct DocumentGenerator {
    var rng: SeededGenerator

    init(seed: UInt64) { rng = SeededGenerator(seed: seed) }

    mutating func below(_ bound: Int) -> Int { Int(rng.next() % UInt64(bound)) }

    static let strings = [
        "a", "", "  padded \u{a0}", "https://h.example/a.png", "ftp://h.example/a.png", "https://h.example/b?x=%41",
        "{\"a\":\"https://h.example/c.png\",\"id\":\"a\"}", "x \"url\": \"https://h.example/d.png\" y", "[1,2,{\"a\":1}]",
        "{\"a\":", "null", "\u{e9}", "long " + String(repeating: "z", count: 300),
    ]

    mutating func scalar() -> JSONValue {
        switch below(6) {
        case 0: return .null
        case 1: return .bool(below(2) == 0)
        case 2: return .number(JSONNumber(validated: ["0", "1", "2", "-3", "640", "1.5", "1e2", "9223372036854775807", "99999999999999999999"][below(9)]))
        default: return .string(Self.strings[below(Self.strings.count)])
        }
    }

    /// A document of the shape the programs expect: nested objects and arrays using the vocabulary's member names.
    mutating func shaped(_ depth: Int) -> JSONValue {
        if depth <= 0 || below(4) == 0 { return scalar() }
        if below(3) == 0 {
            return .array((0..<below(5)).map { _ in shaped(depth - 1) })
        }
        let count = below(5)
        return .object((0..<count).map { _ in
            JSONValue.Member(name: ProgramGenerator.names[below(ProgramGenerator.names.count)], value: shaped(depth - 1))
        })
    }

    /// A document of the wrong shape: scalars, arrays of arrays, objects with other names, deeply nested single chains.
    mutating func wrong() -> JSONValue {
        switch below(5) {
        case 0: return scalar()
        case 1: return .array([.array([.array([scalar()])]), .array([])])
        case 2: return .object([JSONValue.Member(name: "zz", value: shaped(2)), JSONValue.Member(name: "zz", value: .null)])
        case 3:
            var value = scalar()
            for _ in 0..<(5 + below(20)) { value = below(2) == 0 ? .array([value]) : .object([JSONValue.Member(name: "a", value: value)]) }
            return value
        default: return .array([])
        }
    }
}

/// Whether `value` is a value the schema describes: the exact fields, optional ones possibly absent, `https` URLs.
func conforms(_ value: ExtractedValue, to schema: Schema) -> Bool {
    switch (schema, value) {
    case (.string, .string), (.integer, .integer), (.boolean, .boolean): return true
    case (.url, .url(let url)): return url.scheme?.lowercased() == "https"
    case (.optional(let inner), _): return conforms(value, to: inner)
    case (.list(let element), .list(let items)): return items.allSatisfy { conforms($0, to: element) }
    case (.record(let fields), .record(let present)):
        guard Set(present.keys).isSubset(of: Set(fields.keys)) else { return false }
        for (name, fieldSchema) in fields {
            if let item = present[name] {
                guard conforms(item, to: fieldSchema) else { return false }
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
