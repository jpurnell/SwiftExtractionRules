/// One node of a program's tree, of any of the three syntactic classes. Used by the validator and by tooling that
/// walks a program; not part of the public API.
enum Node {
    case expression(ExtractionExpression)
    case predicate(ExtractionPredicate)
    case number(ExtractionNumber)

    /// The JSON operator name of every operator in the language, by class.
    static let expressionNames: Set<String> = [
        "input", "current", "param", "literal", "let", "ref", "member", "element", "elements", "find", "first", "filter",
        "maxBy", "coalesce", "parseJSON", "stringAfterKey", "ifExists", "signal", "trimmed", "record", "list", "required",
        "optional", "asString", "asInteger", "asBoolean", "asURL", "nonEmpty",
    ]
    static let predicateNames: Set<String> = ["has", "equals", "oneOf", "startsWith", "contains", "any", "all"]
    static let numberNames: Set<String> = ["number", "multiply", "orZero", "memberCount"]
    static let allOperatorNames: Set<String> = expressionNames.union(predicateNames).union(numberNames)

    /// The operator's JSON name.
    var operatorName: String {
        switch self {
        case .expression(let expression):
            switch expression {
            case .input: return "input"
            case .current: return "current"
            case .param: return "param"
            case .literal: return "literal"
            case .bind: return "let"
            case .ref: return "ref"
            case .member: return "member"
            case .element: return "element"
            case .elements: return "elements"
            case .find: return "find"
            case .first: return "first"
            case .filter: return "filter"
            case .maxBy: return "maxBy"
            case .coalesce: return "coalesce"
            case .ifExists: return "ifExists"
            case .parseJSON: return "parseJSON"
            case .stringAfterKey: return "stringAfterKey"
            case .signal: return "signal"
            case .trimmed: return "trimmed"
            case .record: return "record"
            case .list: return "list"
            case .required: return "required"
            case .optional: return "optional"
            case .asString: return "asString"
            case .asInteger: return "asInteger"
            case .asBoolean: return "asBoolean"
            case .asURL: return "asURL"
            case .nonEmpty: return "nonEmpty"
            }
        case .predicate(let predicate):
            switch predicate {
            case .has: return "has"
            case .equals: return "equals"
            case .oneOf: return "oneOf"
            case .startsWith: return "startsWith"
            case .contains: return "contains"
            case .any: return "any"
            case .all: return "all"
            }
        case .number(let number):
            switch number {
            case .number: return "number"
            case .multiply: return "multiply"
            case .orZero: return "orZero"
            case .memberCount: return "memberCount"
            }
        }
    }

    /// Whether this operator loops over a sequence, so that its body costs a multiple of the input.
    var iterates: Bool {
        guard case .expression(let expression) = self else { return false }
        switch expression {
        case .elements, .find, .filter, .maxBy, .list: return true
        default: return false
        }
    }

    /// The child nodes, each with whether it is evaluated once per item (a loop body: `where`, `key`, `element`).
    var children: [(node: Node, inBody: Bool)] {
        switch self {
        case .expression(let expression):
            switch expression {
            case .input, .current, .param, .literal, .ref, .signal: return []
            case .bind(_, let value, let body): return [(.expression(value), false), (.expression(body), false)]
            case .member(let of, _), .element(let of, _), .elements(let of), .first(let of), .parseJSON(let of),
                 .trimmed(let of), .required(_, let of), .optional(let of), .asString(let of), .asInteger(let of),
                 .asBoolean(let of), .asURL(_, let of), .nonEmpty(let of):
                return [(.expression(of), false)]
            case .stringAfterKey(let source, _): return [(.expression(source), false)]
            case .find(let source, let predicate, _): return [(.expression(source), false), (.predicate(predicate), true)]
            case .filter(let of, let predicate): return [(.expression(of), false), (.predicate(predicate), true)]
            case .maxBy(let of, let key): return [(.expression(of), false), (.number(key), true)]
            case .coalesce(let alternatives): return alternatives.map { (.expression($0), false) }
            case .ifExists(let of, let then, let otherwise):
                return [(.expression(of), false), (.expression(then), false), (.expression(otherwise), false)]
            case .record(let fields): return fields.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.compactMap { key in
                fields[key].map { (Node.expression($0), false) }
            }
            case .list(let over, let element): return [(.expression(over), false), (.expression(element), true)]
            }
        case .predicate(let predicate):
            switch predicate {
            case .has, .oneOf, .startsWith, .contains: return []
            case .equals(_, let to): return [(.expression(to), false)]
            case .any(let predicates), .all(let predicates): return predicates.map { (.predicate($0), false) }
            }
        case .number(let number):
            switch number {
            case .number(let of), .memberCount(let of): return [(.expression(of), false)]
            case .multiply(let a, let b): return [(.number(a), false), (.number(b), false)]
            case .orZero(let a): return [(.number(a), false)]
            }
        }
    }
}

extension ExtractionExpression {
    /// Calls `body` for every node of the tree rooted here, pre-order. For trees already validated to be shallow.
    func visit(_ body: (Node) -> Void) {
        func walk(_ node: Node) {
            body(node)
            for child in node.children { walk(child.node) }
        }
        walk(.expression(self))
    }
}
