import Foundation

/// The one strict decoding function over ``JSONValue``, and its inverse.
///
/// Both routes into a program use it: `Program(parsing:limits:)` reads the bytes with the duplicate-rejecting reader and
/// hands the value here, and the `Decodable` conformances decode a ``JSONValue`` through a `Decoder` and hand it here.
/// Everything in the language's *syntax* is decided in this file; everything about its *meaning* (names in scope,
/// types, limits) is decided by the validator.
///
/// **Syntax.** An expression is an object with exactly one member, whose name is the operator. An operator whose only
/// operand is a name, a literal or a list of expressions or predicates (`param`, `ref`, `signal`, `literal`, `has`,
/// `coalesce`, `any`, `all`) writes that operand bare. Every other operator takes an object whose members are exactly
/// its named operands, and `input` and `current` take an empty object.
enum ProgramCodec {
    /// How many tree levels decoding will descend. The reader's own depth limit is what normally stops a hostile
    /// program; this bounds recursion for input that did not come through the reader (a `Decoder`'s output).
    static let maximumDepth = ExtractionLimits.jsonDepthCeiling / 2
    /// The longest array of operands decoding will build (alternatives, predicates, `oneOf` values, parameters).
    static let maximumOperands = 4_096
    /// The reader's string bound (for values and names) is at least this, whatever `stringBytes` is, so that operator names always fit.
    static let minimumReadableString = 256
    /// The longest an operator name is when echoed in ``ExtractionRejection/unknownOperation(_:)``.
    static let maximumNameLength = 64

    // MARK: Bytes to program

    static func program(parsing data: Data, limits: ExtractionLimits) throws(ExtractionRejection) -> Program {
        var reading = limits
        reading.inputBytes = limits.programBytes
        reading.jsonDepth = 2 * min(max(limits.programDepth, 0), maximumDepth) + 4
        reading.jsonNodes = 8 * min(max(limits.programNodes, 0), 1 << 24) + 64
        // Operator and field names are strings too, so the reader's bound is never below the longest of them; the
        // validator holds every string a program *contains* to `stringBytes` exactly.
        reading.stringBytes = max(limits.stringBytes, minimumReadableString)
        // A program is never allowed megabyte strings: its string values are bounded by `stringBytes` too, whatever
        // `inputStringBytes` the consumer set for reading pages.
        reading.inputStringBytes = reading.stringBytes
        let value: JSONValue
        do {
            value = try BoundedJSON.read(data, limits: reading, duplicates: .reject)
        } catch {
            switch error {
            case .inputTooLarge: throw .tooLarge
            default: throw .malformedProgram
            }
        }
        return try program(from: value)
    }

    // MARK: JSON to program

    static func program(from value: JSONValue) throws(ExtractionRejection) -> Program {
        let operands = try members(of: value, named: ["languageVersion", "parameters", "output"])
        guard let versionValue = operands["languageVersion"], let parametersValue = operands["parameters"],
              let outputValue = operands["output"]
        else { throw .malformedProgram }
        let version = try integer(versionValue)
        var parameters: [String] = []
        for item in try array(parametersValue) { parameters.append(try string(item)) }
        return Program(languageVersion: version, parameters: parameters, output: try expression(outputValue, depth: 0))
    }

    static func expression(_ value: JSONValue, depth: Int) throws(ExtractionRejection) -> ExtractionExpression {
        guard depth < maximumDepth else { throw .tooDeep }
        let (name, operand) = try splitOperator(value)
        let next = depth + 1
        switch name {
        case "input":
            try empty(operand)
            return .input
        case "current":
            try empty(operand)
            return .current
        case "param": return .param(try string(operand))
        case "literal": return .literal(try literal(operand))
        case "let":
            let fields = try members(of: operand, named: ["name", "value", "in"])
            return .bind(
                name: try string(fields["name"]), value: try expression(fields["value"], depth: next),
                in: try expression(fields["in"], depth: next))
        case "ref": return .ref(try string(operand))
        case "member":
            let fields = try members(of: operand, named: ["of", "name"])
            return .member(of: try expression(fields["of"], depth: next), name: try string(fields["name"]))
        case "element":
            let fields = try members(of: operand, named: ["of", "index"])
            return .element(of: try expression(fields["of"], depth: next), index: try integer(fields["index"]))
        case "elements": return .elements(of: try single(operand, depth: next))
        case "find":
            let fields = try members(of: operand, named: ["in", "where", "maxDepth"])
            return .find(
                in: try expression(fields["in"], depth: next), where: try predicate(fields["where"], depth: next),
                maxDepth: try integer(fields["maxDepth"]))
        case "first": return .first(of: try single(operand, depth: next))
        case "filter":
            let fields = try members(of: operand, named: ["of", "where"])
            return .filter(of: try expression(fields["of"], depth: next), where: try predicate(fields["where"], depth: next))
        case "maxBy":
            let fields = try members(of: operand, named: ["of", "key"])
            return .maxBy(of: try expression(fields["of"], depth: next), key: try number(fields["key"], depth: next))
        case "coalesce":
            var alternatives: [ExtractionExpression] = []
            for item in try array(operand) { alternatives.append(try expression(item, depth: next)) }
            return .coalesce(alternatives)
        case "parseJSON": return .parseJSON(of: try single(operand, depth: next))
        case "stringAfterKey":
            let fields = try members(of: operand, named: ["in", "key"])
            return .stringAfterKey(in: try expression(fields["in"], depth: next), key: try string(fields["key"]))
        case "ifExists":
            let fields = try members(of: operand, named: ["of", "then", "else"])
            return .ifExists(
                of: try expression(fields["of"], depth: next), then: try expression(fields["then"], depth: next),
                else: try expression(fields["else"], depth: next))
        case "signal": return .signal(try string(operand))
        case "trimmed": return .trimmed(of: try single(operand, depth: next))
        case "record":
            guard case .object(let fields) = operand else { throw .malformedProgram }
            guard fields.count <= maximumOperands else { throw .tooLarge }
            var result: [String: ExtractionExpression] = [:]
            for field in fields {
                guard result[field.name] == nil else { throw .malformedProgram }
                result[field.name] = try expression(field.value, depth: next)
            }
            return .record(result)
        case "list":
            let fields = try members(of: operand, named: ["over", "element"])
            return .list(over: try expression(fields["over"], depth: next), element: try expression(fields["element"], depth: next))
        case "required":
            let fields = try members(of: operand, named: ["label", "of"])
            return .required(label: try string(fields["label"]), of: try expression(fields["of"], depth: next))
        case "optional": return .optional(of: try single(operand, depth: next))
        case "asString": return .asString(of: try single(operand, depth: next))
        case "asInteger": return .asInteger(of: try single(operand, depth: next))
        case "asBoolean": return .asBoolean(of: try single(operand, depth: next))
        case "asURL":
            let fields = try members(of: operand, named: ["label", "of"])
            return .asURL(label: try string(fields["label"]), of: try expression(fields["of"], depth: next))
        case "nonEmpty": return .nonEmpty(of: try single(operand, depth: next))
        default:
            // A real operator of another class in this position is a wrong operand; a name nobody knows is a newer language.
            if Node.predicateNames.contains(name) || Node.numberNames.contains(name) { throw .malformedProgram }
            throw .unknownOperation(String(name.prefix(maximumNameLength)))
        }
    }

    static func predicate(_ value: JSONValue?, depth: Int) throws(ExtractionRejection) -> ExtractionPredicate {
        guard let value else { throw .malformedProgram }
        guard depth < maximumDepth else { throw .tooDeep }
        let (name, operand) = try splitOperator(value)
        let next = depth + 1
        switch name {
        case "has": return .has(try string(operand))
        case "equals":
            let fields = try members(of: operand, named: ["member", "to"])
            return .equals(member: try string(fields["member"]), to: try expression(fields["to"], depth: next))
        case "oneOf":
            let fields = try members(of: operand, named: ["member", "values"])
            var values: [Literal] = []
            for item in try array(fields["values"]) { values.append(try literal(item)) }
            return .oneOf(member: try string(fields["member"]), values: values)
        case "startsWith":
            let fields = try members(of: operand, named: ["member", "prefix"])
            return .startsWith(member: try string(fields["member"]), prefix: try string(fields["prefix"]))
        case "contains":
            let fields = try members(of: operand, named: ["member", "text"])
            return .contains(member: try string(fields["member"]), text: try string(fields["text"]))
        case "any":
            var predicates: [ExtractionPredicate] = []
            for item in try array(operand) { predicates.append(try predicate(item, depth: next)) }
            return .any(predicates)
        case "all":
            var predicates: [ExtractionPredicate] = []
            for item in try array(operand) { predicates.append(try predicate(item, depth: next)) }
            return .all(predicates)
        default:
            if Node.expressionNames.contains(name) || Node.numberNames.contains(name) { throw .malformedProgram }
            throw .unknownOperation(String(name.prefix(maximumNameLength)))
        }
    }

    static func number(_ value: JSONValue?, depth: Int) throws(ExtractionRejection) -> ExtractionNumber {
        guard let value else { throw .malformedProgram }
        guard depth < maximumDepth else { throw .tooDeep }
        let (name, operand) = try splitOperator(value)
        let next = depth + 1
        switch name {
        case "number": return .number(of: try single(operand, depth: next))
        case "multiply":
            let fields = try members(of: operand, named: ["a", "b"])
            return .multiply(try number(fields["a"], depth: next), try number(fields["b"], depth: next))
        case "orZero":
            let fields = try members(of: operand, named: ["of"])
            return .orZero(try number(fields["of"], depth: next))
        case "memberCount": return .memberCount(of: try single(operand, depth: next))
        default:
            if Node.expressionNames.contains(name) || Node.predicateNames.contains(name) { throw .malformedProgram }
            throw .unknownOperation(String(name.prefix(maximumNameLength)))
        }
    }

    // MARK: Operand shapes

    /// An operator object: one member; its name and operand.
    private static func splitOperator(_ value: JSONValue) throws(ExtractionRejection) -> (String, JSONValue) {
        guard case .object(let members) = value, members.count == 1, let only = members.first else { throw .malformedProgram }
        return (only.name, only.value)
    }

    /// The operand of an operator that has one named operand, `of`, which is an expression.
    private static func single(_ operand: JSONValue, depth: Int) throws(ExtractionRejection) -> ExtractionExpression {
        let fields = try members(of: operand, named: ["of"])
        return try expression(fields["of"], depth: depth)
    }

    private static func expression(_ value: JSONValue?, depth: Int) throws(ExtractionRejection) -> ExtractionExpression {
        guard let value else { throw .malformedProgram }
        return try expression(value, depth: depth)
    }

    /// An object whose member names are exactly `names`, each once.
    private static func members(of value: JSONValue, named names: Set<String>) throws(ExtractionRejection) -> [String: JSONValue] {
        guard case .object(let members) = value, members.count == names.count else { throw .malformedProgram }
        var result: [String: JSONValue] = [:]
        for member in members {
            guard names.contains(member.name), result[member.name] == nil else { throw .malformedProgram }
            result[member.name] = member.value
        }
        return result
    }

    private static func empty(_ value: JSONValue) throws(ExtractionRejection) {
        guard case .object(let members) = value, members.isEmpty else { throw .malformedProgram }
    }

    private static func string(_ value: JSONValue?) throws(ExtractionRejection) -> String {
        guard case .string(let text)? = value else { throw .malformedProgram }
        return text
    }

    private static func integer(_ value: JSONValue?) throws(ExtractionRejection) -> Int {
        guard case .number(let number)? = value, let integer = number.integer else { throw .malformedProgram }
        return integer
    }

    private static func array(_ value: JSONValue?) throws(ExtractionRejection) -> [JSONValue] {
        guard case .array(let items)? = value else { throw .malformedProgram }
        guard items.count <= maximumOperands else { throw .tooLarge }
        return items
    }

    private static func literal(_ value: JSONValue?) throws(ExtractionRejection) -> Literal {
        switch value {
        case .string(let text)?: return .string(text)
        case .number(let number)?: return .number(number)
        case .bool(let flag)?: return .boolean(flag)
        default: throw .malformedProgram
        }
    }

    // MARK: Program to JSON

    static func json(_ program: Program) -> JSONValue {
        object([
            ("languageVersion", number(program.languageVersion)),
            ("parameters", .array(program.parameters.map { .string($0) })),
            ("output", json(program.output)),
        ])
    }

    static func json(_ expression: ExtractionExpression) -> JSONValue {
        switch expression {
        case .input: return object([("input", object([]))])
        case .current: return object([("current", object([]))])
        case .param(let name): return object([("param", .string(name))])
        case .literal(let value): return object([("literal", json(value))])
        case .bind(let name, let value, let body):
            return object([("let", object([("name", .string(name)), ("value", json(value)), ("in", json(body))]))])
        case .ref(let name): return object([("ref", .string(name))])
        case .member(let of, let name): return object([("member", object([("of", json(of)), ("name", .string(name))]))])
        case .element(let of, let index): return object([("element", object([("of", json(of)), ("index", number(index))]))])
        case .elements(let of): return withOf("elements", of)
        case .find(let source, let predicate, let maxDepth):
            return object([("find", object([("in", json(source)), ("where", json(predicate)), ("maxDepth", number(maxDepth))]))])
        case .first(let of): return withOf("first", of)
        case .filter(let of, let predicate): return object([("filter", object([("of", json(of)), ("where", json(predicate))]))])
        case .maxBy(let of, let key): return object([("maxBy", object([("of", json(of)), ("key", json(key))]))])
        case .coalesce(let alternatives): return object([("coalesce", .array(alternatives.map { json($0) }))])
        case .parseJSON(let of): return withOf("parseJSON", of)
        case .stringAfterKey(let source, let key):
            return object([("stringAfterKey", object([("in", json(source)), ("key", .string(key))]))])
        case .ifExists(let of, let then, let otherwise):
            return object([("ifExists", object([("of", json(of)), ("then", json(then)), ("else", json(otherwise))]))])
        case .signal(let name): return object([("signal", .string(name))])
        case .trimmed(let of): return withOf("trimmed", of)
        case .record(let fields): return object([("record", object(fields.map { ($0.key, json($0.value)) }))])
        case .list(let over, let element): return object([("list", object([("over", json(over)), ("element", json(element))]))])
        case .required(let label, let of): return object([("required", object([("label", .string(label)), ("of", json(of))]))])
        case .optional(let of): return withOf("optional", of)
        case .asString(let of): return withOf("asString", of)
        case .asInteger(let of): return withOf("asInteger", of)
        case .asBoolean(let of): return withOf("asBoolean", of)
        case .asURL(let label, let of): return object([("asURL", object([("label", .string(label)), ("of", json(of))]))])
        case .nonEmpty(let of): return withOf("nonEmpty", of)
        }
    }

    static func json(_ predicate: ExtractionPredicate) -> JSONValue {
        switch predicate {
        case .has(let name): return object([("has", .string(name))])
        case .equals(let member, let to): return object([("equals", object([("member", .string(member)), ("to", json(to))]))])
        case .oneOf(let member, let values):
            return object([("oneOf", object([("member", .string(member)), ("values", .array(values.map { json($0) }))]))])
        case .startsWith(let member, let prefix):
            return object([("startsWith", object([("member", .string(member)), ("prefix", .string(prefix))]))])
        case .contains(let member, let text):
            return object([("contains", object([("member", .string(member)), ("text", .string(text))]))])
        case .any(let predicates): return object([("any", .array(predicates.map { json($0) }))])
        case .all(let predicates): return object([("all", .array(predicates.map { json($0) }))])
        }
    }

    static func json(_ number: ExtractionNumber) -> JSONValue {
        switch number {
        case .number(let of): return withOf("number", of)
        case .multiply(let a, let b): return object([("multiply", object([("a", json(a)), ("b", json(b))]))])
        case .orZero(let a): return object([("orZero", object([("of", json(a))]))])
        case .memberCount(let of): return withOf("memberCount", of)
        }
    }

    private static func json(_ literal: Literal) -> JSONValue {
        switch literal {
        case .string(let text): return .string(text)
        case .number(let number): return .number(number)
        case .boolean(let flag): return .bool(flag)
        }
    }

    private static func withOf(_ name: String, _ of: ExtractionExpression) -> JSONValue {
        object([(name, object([("of", json(of))]))])
    }

    private static func number(_ value: Int) -> JSONValue { .number(JSONNumber(validated: String(value))) }

    /// An object with its members sorted by name (UTF-8 byte order), which is the canonical order.
    private static func object(_ pairs: [(String, JSONValue)]) -> JSONValue {
        let sorted = pairs.sorted { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
        return .object(sorted.map { JSONValue.Member(name: $0.0, value: $0.1) })
    }
}
