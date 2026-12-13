import Foundation

/// A value an extraction produces: the closed output vocabulary.
///
/// Records are unordered (a dictionary); lists keep the order the program produced.
public indirect enum ExtractedValue: Sendable, Equatable {
    /// A string.
    case string(String)
    /// An integer.
    case integer(Int)
    /// A boolean.
    case boolean(Bool)
    /// A URL that passed the `https` check of `asURL`.
    case url(URL)
    /// A record of named values. A field that is absent is not in the dictionary.
    case record([String: ExtractedValue])
    /// A list of values.
    case list([ExtractedValue])
}

/// The output type a consumer requires of a program: what the validator checks the program's output against.
///
/// A required value is a plain case (`.string`); a value that may be absent is `.optional`. A record's field set is
/// exact: the program must produce every field the schema names, and no other.
public indirect enum Schema: Sendable, Equatable {
    /// A string.
    case string
    /// An integer.
    case integer
    /// A boolean.
    case boolean
    /// An `https` URL.
    case url
    /// A value that may be absent. Only meaningful as a record field or a list element, never as the root.
    case optional(Schema)
    /// A record with exactly these fields.
    case record([String: Schema])
    /// A list whose elements all have this schema.
    case list(Schema)
}

/// A known-good input and what a rule set must produce from it, kept by the consumer and run at acceptance.
///
/// ``Extractor/init(_:schema:signals:limits:golden:)`` runs every golden case before it accepts a program; a case whose
/// actual result differs from ``expected`` refuses the program with ``ExtractionRejection/goldenCaseFailed(name:)``. The
/// expected result may itself be a failure (a case that pins "this page is the login page"), and then the actual failure
/// must be equal to it.
public struct GoldenCase: Sendable, Equatable {
    /// A name for the case, used when it fails.
    public let name: String
    /// The input document, as the bytes the consumer's collector would produce.
    public let input: Data
    /// The parameter values to supply.
    public let parameters: [String: String]
    /// The value or failure the program must produce.
    public let expected: Result<ExtractedValue, ExtractionFailure>

    /// Creates a golden case.
    public init(name: String, input: Data, parameters: [String: String], expected: Result<ExtractedValue, ExtractionFailure>) {
        self.name = name
        self.input = input
        self.parameters = parameters
        self.expected = expected
    }
}
