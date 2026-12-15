/// A scalar written in a program: a string, a number or a boolean. Never `null`, an array or an object.
///
/// Literals appear as the operand of `literal` (an expression that yields the value), and in the `values` of
/// `oneOf`. A number keeps the text it was written with, as ``JSONNumber`` does.
public enum Literal: Sendable, Equatable {
    /// A string.
    case string(String)
    /// A number, with the literal text it was written with.
    case number(JSONNumber)
    /// `true` or `false`.
    case boolean(Bool)

    /// An integer literal, written in decimal.
    public static func integer(_ value: Int) -> Literal {
        .number(JSONNumber(validated: String(value)))
    }
}

/// One expression of the extraction language: the closed vocabulary of 39 operators, specified in <doc:WritingExtractionRules>.
///
/// An expression evaluates to a *sequence* of values (none, one or many) in document order. The meaning of every
/// operator, with its typing rule, its behaviour on every kind of JSON, its failures and its cost, is defined in
/// <doc:WritingExtractionRules>; this type is only the syntax tree.
///
/// A program is written as JSON in which every expression is an object with exactly one member, whose name is the
/// operator. `ExtractionExpression` is `Decodable` and `Encodable`, and decoding is strict: see ``Program``.
///
/// > Note: the type is named `ExtractionExpression`, not `Expression`, because Foundation declares an `Expression` of
/// > its own; likewise ``ExtractionPredicate`` and ``ExtractionNumber``. A file that imports both needs no qualification.
public indirect enum ExtractionExpression: Sendable, Equatable {
    // MARK: Roots

    /// The input document. Empty if the document is JSON `null`.
    case input
    /// The element being processed by the nearest enclosing `where`, `key` or `list` element.
    case current
    /// The value of a declared parameter, as a string.
    case param(String)
    /// A literal string, number or boolean.
    case literal(Literal)

    // MARK: Binding

    /// Evaluates `value` once, then evaluates `in` with `name` bound to the whole result. JSON operator `let`.
    case bind(name: String, value: ExtractionExpression, in: ExtractionExpression)
    /// The value bound to `name` by an enclosing `bind`.
    case ref(String)

    // MARK: Navigation

    /// The member called `name` of each object in `of`; the last if the name is repeated; `null` is absent.
    case member(of: ExtractionExpression, name: String)
    /// The element at `index` (from 0) of each array in `of`.
    case element(of: ExtractionExpression, index: Int)
    /// Every element of each array in `of`, in order.
    case elements(of: ExtractionExpression)
    /// Every object in the subtree of each item of `in`, pre-order, that satisfies `where`, to depth `maxDepth`.
    case find(in: ExtractionExpression, where: ExtractionPredicate, maxDepth: Int)

    // MARK: Selection

    /// The first item of `of`, if any.
    case first(of: ExtractionExpression)
    /// The items of `of` that satisfy `where`.
    case filter(of: ExtractionExpression, where: ExtractionPredicate)
    /// The item of `of` with the largest `key`; ties go to the earliest; items with no key are skipped.
    case maxBy(of: ExtractionExpression, key: ExtractionNumber)

    // MARK: Fallback and conditions

    /// The first alternative that yields at least one value.
    case coalesce([ExtractionExpression])
    /// `then` if `of` yields at least one value, otherwise `else`.
    case ifExists(of: ExtractionExpression, then: ExtractionExpression, else: ExtractionExpression)

    // MARK: Strings in JSON

    /// Each string in `of` parsed as a JSON document.
    case parseJSON(of: ExtractionExpression)
    /// For each string in `in`, the JSON string literal that follows the first `"key"` and a colon, unescaped.
    case stringAfterKey(in: ExtractionExpression, key: String)

    // MARK: Outcomes and text

    /// Ends the whole evaluation with ``ExtractionFailure/signal(_:)``. The name must be one the consumer declared.
    case signal(String)
    /// Each string in `of` without leading and trailing Unicode white space.
    case trimmed(of: ExtractionExpression)

    // MARK: Output

    /// A record with one field per entry. A field whose expression is empty is omitted.
    case record([String: ExtractionExpression])
    /// A list: for each item of `over`, the value of `element` (skipped if empty).
    case list(over: ExtractionExpression, element: ExtractionExpression)
    /// `of`, or ``ExtractionFailure/missing(label:)`` or ``ExtractionFailure/wrongType(label:)`` if it is empty.
    case required(label: String, of: ExtractionExpression)
    /// `of`, declared to be allowed to be empty.
    case optional(of: ExtractionExpression)
    /// A JSON string as a string.
    case asString(of: ExtractionExpression)
    /// A JSON integer literal as an integer.
    case asInteger(of: ExtractionExpression)
    /// A JSON boolean as a boolean.
    case asBoolean(of: ExtractionExpression)
    /// A JSON string holding an `https` URL as a URL; anything else present fails with ``ExtractionFailure/wrongType(label:)``.
    case asURL(label: String, of: ExtractionExpression)
    /// `of` unless it is an empty string, array or object.
    case nonEmpty(of: ExtractionExpression)
}

/// A condition on one JSON value, used by `find`, `filter` and (as a tree of `any` and `all`) by themselves.
///
/// Every predicate tests the *current* value, the candidate the enclosing `find` or `filter` is examining. A
/// predicate that names a member is false for any value that is not an object.
public indirect enum ExtractionPredicate: Sendable, Equatable {
    /// The value is an object with a non-`null` member called `name`.
    case has(String)
    /// The value is an object whose member `member` equals the single value `to` yields (no type coercion).
    case equals(member: String, to: ExtractionExpression)
    /// The value is an object whose member `member` equals one of `values` (no type coercion).
    case oneOf(member: String, values: [Literal])
    /// The value is an object whose member `member` is a string that starts with `prefix`.
    case startsWith(member: String, prefix: String)
    /// The value is an object whose member `member` is a string that contains `text`.
    case contains(member: String, text: String)
    /// At least one of the predicates holds. Evaluated in order; stops at the first that holds.
    case any([ExtractionPredicate])
    /// Every predicate holds. Evaluated in order; stops at the first that does not.
    case all([ExtractionPredicate])
}

/// The numeric sub-language: an integer or nothing, used as the `key` of `maxBy`.
///
/// A number is either present (an `Int`) or absent. Arithmetic that cannot be represented is absent, never a trap.
public indirect enum ExtractionNumber: Sendable, Equatable {
    /// The integer value of the single JSON number `of` yields, if it is an integer literal.
    case number(of: ExtractionExpression)
    /// The product of `a` and `b`; absent if either is absent or the product overflows `Int`.
    case multiply(ExtractionNumber, ExtractionNumber)
    /// `a`, or 0 if it is absent.
    case orZero(ExtractionNumber)
    /// The number of members of the object `of` yields (including `null`-valued and repeated ones).
    case memberCount(of: ExtractionExpression)
}
