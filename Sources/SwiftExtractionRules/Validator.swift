import Foundation

/// How many values an expression can yield, as far as the types can tell.
///
/// `one` means exactly one, always. `optional` means none or one. `many` means any number. Ordered by how much it
/// promises: `one` promises the most.
enum Cardinality: Int, Comparable {
    case one = 0
    case optional = 1
    case many = 2

    static func < (lhs: Cardinality, rhs: Cardinality) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The cardinality of a per-item operator (`member`, `element`, `parseJSON`, ...) applied to a sequence of this
    /// cardinality: at most as many items, and possibly none, so never `one`.
    var mapped: Cardinality { self == .many ? .many : .optional }
}

/// What kind of value an expression yields.
indirect enum Kind: Equatable {
    /// A raw JSON value of any kind.
    case json
    /// A string produced by `asString`.
    case string
    /// An integer produced by `asInteger`.
    case integer
    /// A boolean produced by `asBoolean`.
    case boolean
    /// A URL produced by `asURL`.
    case url
    /// A record with these fields.
    case record([String: StaticType])
    /// A list of this kind.
    case list(Kind)
    /// The kind of an expression that never yields (`signal`): compatible with every kind.
    case bottom
}

/// An expression's static type: a kind and a cardinality.
struct StaticType: Equatable {
    var kind: Kind
    var cardinality: Cardinality
}

/// The static checks of a program against a schema and the consumer's limits. See `WritingExtractionRules.md` for the
/// rule of every operator.
struct Validator {
    /// What the checker knows at a point in the tree.
    struct Scope {
        /// Names bound by an enclosing `let`, with the type of the bound value.
        var bindings: [String: StaticType] = [:]
        /// Whether `current` is bound here (inside a `where`, a `key` or a list `element`).
        var hasCurrent = false
    }

    let limits: ExtractionLimits
    let signals: Set<String>
    let parameters: Set<String>

    /// The largest `find.maxDepth`: the JSON depth ceiling.
    static let maximumFindDepth = ExtractionLimits.jsonDepthCeiling
    /// The longest label or field name, in characters (ASCII, so bytes).
    static let maximumLabelLength = 64
    /// The longest `stringAfterKey` key, in bytes.
    static let maximumKeyBytes = 128
    /// The most `oneOf` values.
    static let maximumOneOfValues = 64
    /// The most declared parameters.
    static let maximumParameters = 64

    // MARK: Entry

    static func validate(_ program: Program, schema: Schema, signals: Set<String>, limits: ExtractionLimits) throws(ExtractionRejection) {
        guard program.languageVersion == 1 else { throw .unknownOperation("languageVersion") }
        guard program.parameters.count <= maximumParameters, Set(program.parameters).count == program.parameters.count else {
            throw .malformedProgram
        }
        for name in program.parameters { try checkIdentifier(name) }
        let validator = Validator(limits: limits, signals: signals, parameters: Set(program.parameters))
        var nodes = 0
        try validator.measure(.expression(program.output), depth: 1, loops: 0, nodes: &nodes)
        let type = try validator.check(program.output, in: Scope())
        try match(type, to: schema, path: "", isRoot: true)
    }

    // MARK: Sizes

    /// Counts nodes, depth and iteration nesting in one pre-order walk, refusing as soon as a limit is passed, so the
    /// walk never goes deeper than the (clamped) depth limit and never visits more than `programNodes + 1` nodes.
    func measure(_ node: Node, depth: Int, loops: Int, nodes: inout Int) throws(ExtractionRejection) {
        nodes += 1
        guard nodes <= limits.programNodes else { throw .tooLarge }
        guard depth <= min(max(limits.programDepth, 0), ProgramCodec.maximumDepth) else { throw .tooDeep }
        guard loops + (node.iterates ? 1 : 0) <= limits.iterationNesting else { throw .tooNested }
        for child in node.children {
            try measure(child.node, depth: depth + 1, loops: loops + (child.inBody ? 1 : 0), nodes: &nodes)
        }
    }

    // MARK: Names and strings

    static func checkIdentifier(_ name: String) throws(ExtractionRejection) {
        let bytes = Array(name.utf8)
        guard (1...maximumLabelLength).contains(bytes.count), bytes.allSatisfy({ isIdentifierByte($0) }) else { throw .malformedProgram }
    }

    private static func isIdentifierByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F
    }

    /// A label or a record field name: 1 to 64 printable ASCII characters (space included).
    static func checkLabel(_ label: String) throws(ExtractionRejection) {
        let bytes = Array(label.utf8)
        guard (1...maximumLabelLength).contains(bytes.count), bytes.allSatisfy({ $0 >= 0x20 && $0 <= 0x7E }) else { throw .malformedProgram }
    }

    /// A string written in the program: at most `stringBytes` bytes of UTF-8.
    func checkString(_ text: String) throws(ExtractionRejection) {
        guard text.utf8.count <= limits.stringBytes else { throw .tooLarge }
    }

    func checkLiteral(_ literal: Literal) throws(ExtractionRejection) {
        if case .string(let text) = literal { try checkString(text) }
    }

    // MARK: Types

    func requireJSON(_ type: StaticType) throws(ExtractionRejection) {
        guard type.kind == .json || type.kind == .bottom else { throw .malformedProgram }
    }

    func requireAtMostOne(_ type: StaticType) throws(ExtractionRejection) {
        guard type.cardinality != .many else { throw .malformedProgram }
    }

    /// The common kind of alternatives that must agree; `bottom` agrees with everything.
    func unify(_ kinds: [Kind]) throws(ExtractionRejection) -> Kind {
        var result: Kind?
        for kind in kinds where kind != .bottom {
            if let existing = result {
                guard existing == kind else { throw .malformedProgram }
            } else {
                result = kind
            }
        }
        return result ?? .bottom
    }

    /// The type of a navigation operator over `of`: json in, json out, never more items than went in.
    func navigate(_ of: ExtractionExpression, in scope: Scope) throws(ExtractionRejection) -> StaticType {
        let source = try check(of, in: scope)
        try requireJSON(source)
        return StaticType(kind: .json, cardinality: source.cardinality.mapped)
    }

    /// A coercion: at most one json value in, an optional output value out.
    func coerce(_ of: ExtractionExpression, to kind: Kind, in scope: Scope) throws(ExtractionRejection) -> StaticType {
        let source = try check(of, in: scope)
        try requireJSON(source)
        try requireAtMostOne(source)
        return StaticType(kind: kind, cardinality: .optional)
    }

    func check(_ expression: ExtractionExpression, in scope: Scope) throws(ExtractionRejection) -> StaticType {
        switch expression {
        case .input:
            return StaticType(kind: .json, cardinality: .optional)
        case .current:
            guard scope.hasCurrent else { throw .malformedProgram }
            return StaticType(kind: .json, cardinality: .one)
        case .param(let name):
            guard parameters.contains(name) else { throw .malformedProgram }
            return StaticType(kind: .json, cardinality: .one)
        case .literal(let literal):
            try checkLiteral(literal)
            return StaticType(kind: .json, cardinality: .one)
        case .bind(let name, let value, let body):
            try Self.checkIdentifier(name)
            guard scope.bindings[name] == nil else { throw .malformedProgram }
            let bound = try check(value, in: scope)
            var inner = scope
            inner.bindings[name] = bound
            return try check(body, in: inner)
        case .ref(let name):
            guard let bound = scope.bindings[name] else { throw .malformedProgram }
            return bound
        case .member(let of, let name):
            try checkString(name)
            return try navigate(of, in: scope)
        case .element(let of, let index):
            guard index >= 0 else { throw .malformedProgram }
            guard index <= limits.jsonNodes else { throw .malformedProgram }
            return try navigate(of, in: scope)
        case .elements(let of):
            let source = try check(of, in: scope)
            try requireJSON(source)
            return StaticType(kind: .json, cardinality: .many)
        case .find(let source, let predicate, let maxDepth):
            guard (1...Self.maximumFindDepth).contains(maxDepth) else { throw .malformedProgram }
            try requireJSON(try check(source, in: scope))
            try checkPredicate(predicate, in: scope)
            return StaticType(kind: .json, cardinality: .many)
        case .first(let of):
            try requireJSON(try check(of, in: scope))
            return StaticType(kind: .json, cardinality: .optional)
        case .filter(let of, let predicate):
            let source = try check(of, in: scope)
            try requireJSON(source)
            try checkPredicate(predicate, in: scope)
            return StaticType(kind: .json, cardinality: source.cardinality.mapped)
        case .maxBy(let of, let key):
            try requireJSON(try check(of, in: scope))
            try checkNumber(key, in: scope)
            return StaticType(kind: .json, cardinality: .optional)
        case .coalesce(let alternatives):
            guard alternatives.count >= 2 else { throw .malformedProgram }
            var types: [StaticType] = []
            for alternative in alternatives { types.append(try check(alternative, in: scope)) }
            let kind = try unify(types.map(\.kind))
            let cardinality: Cardinality
            if types.contains(where: { $0.cardinality == .many }) {
                cardinality = .many
            } else if types.contains(where: { $0.cardinality == .one }) {
                cardinality = .one
            } else {
                cardinality = .optional
            }
            return StaticType(kind: kind, cardinality: cardinality)
        case .ifExists(let of, let then, let otherwise):
            _ = try check(of, in: scope)
            let thenType = try check(then, in: scope)
            let elseType = try check(otherwise, in: scope)
            let kind = try unify([thenType.kind, elseType.kind])
            return StaticType(kind: kind, cardinality: max(thenType.cardinality, elseType.cardinality))
        case .parseJSON(let of):
            return try navigate(of, in: scope)
        case .stringAfterKey(let source, let key):
            let bytes = Array(key.utf8)
            guard !bytes.isEmpty, !bytes.contains(where: { $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "\\") || $0 < 0x20 }) else {
                throw .malformedProgram
            }
            guard bytes.count <= Self.maximumKeyBytes else { throw .tooLarge }
            return try navigate(source, in: scope)
        case .signal(let name):
            guard signals.contains(name) else { throw .malformedProgram }
            return StaticType(kind: .bottom, cardinality: .one)
        case .trimmed(let of):
            return try navigate(of, in: scope)
        case .record(let fields):
            var types: [String: StaticType] = [:]
            for name in fields.keys.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
                try Self.checkLabel(name)
                guard let field = fields[name] else { throw .malformedProgram }
                types[name] = try check(field, in: scope)
            }
            return StaticType(kind: .record(types), cardinality: .one)
        case .list(let over, let element):
            try requireJSON(try check(over, in: scope))
            var inner = scope
            inner.hasCurrent = true
            let elementType = try check(element, in: inner)
            try requireAtMostOne(elementType)
            return StaticType(kind: .list(elementType.kind), cardinality: .one)
        case .required(let label, let of):
            try Self.checkLabel(label)
            let inner = try check(of, in: scope)
            try requireAtMostOne(inner)
            return StaticType(kind: inner.kind, cardinality: .one)
        case .optional(let of):
            let inner = try check(of, in: scope)
            try requireAtMostOne(inner)
            return StaticType(kind: inner.kind, cardinality: .optional)
        case .asString(let of): return try coerce(of, to: .string, in: scope)
        case .asInteger(let of): return try coerce(of, to: .integer, in: scope)
        case .asBoolean(let of): return try coerce(of, to: .boolean, in: scope)
        case .asURL(let label, let of):
            try Self.checkLabel(label)
            return try coerce(of, to: .url, in: scope)
        case .nonEmpty(let of):
            let inner = try check(of, in: scope)
            try requireAtMostOne(inner)
            switch inner.kind {
            case .json, .string, .list, .bottom: return StaticType(kind: inner.kind, cardinality: .optional)
            default: throw .malformedProgram
            }
        }
    }

    func checkPredicate(_ predicate: ExtractionPredicate, in scope: Scope) throws(ExtractionRejection) {
        var inner = scope
        inner.hasCurrent = true
        switch predicate {
        case .has(let name):
            try checkString(name)
        case .equals(let member, let to):
            try checkString(member)
            let value = try check(to, in: inner)
            try requireJSON(value)
            try requireAtMostOne(value)
        case .oneOf(let member, let values):
            try checkString(member)
            guard !values.isEmpty else { throw .malformedProgram }
            guard values.count <= Self.maximumOneOfValues else { throw .tooLarge }
            for value in values { try checkLiteral(value) }
        case .startsWith(let member, let prefix):
            try checkString(member)
            try checkString(prefix)
            guard !prefix.isEmpty else { throw .malformedProgram }
        case .contains(let member, let text):
            try checkString(member)
            try checkString(text)
            guard !text.isEmpty else { throw .malformedProgram }
        case .any(let predicates), .all(let predicates):
            guard !predicates.isEmpty else { throw .malformedProgram }
            for item in predicates { try checkPredicate(item, in: scope) }
        }
    }

    func checkNumber(_ number: ExtractionNumber, in scope: Scope) throws(ExtractionRejection) {
        var inner = scope
        inner.hasCurrent = true
        switch number {
        case .number(let of), .memberCount(let of):
            let value = try check(of, in: inner)
            try requireJSON(value)
            try requireAtMostOne(value)
        case .multiply(let a, let b):
            try checkNumber(a, in: scope)
            try checkNumber(b, in: scope)
        case .orZero(let a):
            try checkNumber(a, in: scope)
        }
    }

    // MARK: Output against schema

    static func match(_ type: StaticType, to schema: Schema, path: String, isRoot: Bool = false) throws(ExtractionRejection) {
        if isRoot {
            // `run` returns a value: the root cannot be optional, in the schema or in the program.
            if case .optional = schema { throw .outputDoesNotMatchSchema(path: path) }
            guard type.cardinality == .one else { throw .outputDoesNotMatchSchema(path: path) }
        }
        if case .optional(let inner) = schema {
            guard type.cardinality != .many else { throw .outputDoesNotMatchSchema(path: path) }
            try matchKind(type.kind, to: inner, path: path)
        } else {
            guard type.cardinality == .one else { throw .outputDoesNotMatchSchema(path: path) }
            try matchKind(type.kind, to: schema, path: path)
        }
    }

    private static func matchKind(_ kind: Kind, to schema: Schema, path: String) throws(ExtractionRejection) {
        switch (kind, schema) {
        case (.bottom, _): return
        case (_, .optional(let inner)): try matchKind(kind, to: inner, path: path)
        case (.string, .string), (.integer, .integer), (.boolean, .boolean), (.url, .url): return
        case (.record(let fields), .record(let wanted)):
            let names = Set(fields.keys).union(wanted.keys).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            for name in names {
                let fieldPath = path.isEmpty ? name : path + "." + name
                guard let field = fields[name], let fieldSchema = wanted[name] else { throw .outputDoesNotMatchSchema(path: fieldPath) }
                try match(field, to: fieldSchema, path: fieldPath)
            }
        case (.list(let elementKind), .list(let elementSchema)):
            try match(StaticType(kind: elementKind, cardinality: .one), to: elementSchema, path: path + "[]")
        default:
            throw .outputDoesNotMatchSchema(path: path)
        }
    }
}
