/// Why one evaluation of a rule set produced no value.
///
/// A failure names *what* went wrong and, where a rule is responsible, the **label** the rule's signer chose. It never
/// carries text taken from an input document: a page can contain anything, and a failure is logged, displayed and
/// stored by consumers that cannot be expected to treat it as hostile.
///
/// ## Mapping from the bounded JSON reader
///
/// ``BoundedJSON`` reports a document that exceeds the byte, depth, node, string or number-length limit as
/// ``inputTooLarge``: each is "the input is bigger than the consumer allowed", and the proposal's vocabulary has no
/// separate case for depth or node count. A document that is not valid RFC 8259 JSON is ``inputMalformed``.
public enum ExtractionFailure: Error, Sendable, Equatable {
    /// The input exceeded a size limit: its byte length, its nesting depth, its node count, or the length of one
    /// string or number.
    case inputTooLarge
    /// The input is not valid JSON (or contains a duplicate member name where duplicates are refused).
    case inputMalformed
    /// A program parameter the caller did not supply. The associated value is the parameter's declared name.
    case parameterMissing(String)
    /// A required value was absent. The associated value is a label chosen by the rule's signer.
    case missing(label: String)
    /// A value was present but could not be coerced to what the schema needs. The label is rule data.
    case wrongType(label: String)
    /// Evaluation used more fuel than the consumer allowed, or built more output than the consumer allowed. There is
    /// no partial output.
    case budgetExceeded
    /// The program ended the evaluation on purpose with a named outcome that is neither a value nor "missing", for
    /// example "sign in needed". The name is one the consumer declared when it built the ``Extractor``, so the
    /// consumer maps each to an error of its own; rules cannot invent a signal the consumer does not handle.
    case signal(String)
}

/// Why a rule set must not be used.
///
/// Raised while validating a program, before anything is evaluated, so a rejected update never replaces working
/// rules. Associated values are rule data (names, labels, paths), never input text.
public enum ExtractionRejection: Error, Sendable, Equatable {
    /// The program is not strictly decodable: a repeated member, or the wrong shape.
    case malformedProgram
    /// An operation this version of the language does not know, typically from a newer language version.
    case unknownOperation(String)
    /// The program has more nodes than the limits allow.
    case tooLarge
    /// The program nests deeper than the limits allow.
    case tooDeep
    /// Iterating operators are nested more deeply than the limits allow.
    case tooNested
    /// The program's output does not have the shape the consumer's schema requires, at the given path.
    case outputDoesNotMatchSchema(path: String)
    /// A URL template carries a scheme or a host, which rules may never name.
    case disallowedURL(label: String)
    /// A header outside the consumer's allow-list.
    case disallowedHeader(String)
    /// A selector that is too long or uses characters outside the permitted set.
    case disallowedSelector(String)
    /// A golden case did not produce its expected result, so the rule set is refused.
    case goldenCaseFailed(name: String)
}
