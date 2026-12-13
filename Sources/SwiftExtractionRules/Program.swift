import Foundation

/// A program: the unit of rules a consumer ships, and the thing a signing tool signs.
///
/// A program is `languageVersion`, the `parameters` it may read, and one `output` expression. In JSON:
///
/// ```json
/// { "languageVersion": 1, "parameters": ["code"], "output": { ... } }
/// ```
///
/// Every expression is an object with **exactly one member, whose name is the operator**; see
/// <doc:WritingExtractionRules> for the grammar and the meaning of every operator.
///
/// ## Two routes in, one decoder
///
/// - ``init(parsing:limits:)`` reads the bytes with ``BoundedJSON`` and ``DuplicatePolicy/reject``, so **a repeated
///   member name anywhere in the program is refused**, then decodes strictly. Use this route for rules: it is the one
///   a signing tool and a delivery layer should use.
/// - ``init(from:)`` decodes through a `Decoder`, so a consumer can embed a `Program` in its own `Decodable` rules
///   body and let `JSONDecoder` do the reading. A `JSONDecoder` keeps only one of a repeated member name (which one
///   is its own choice: the Foundation decoder keeps the first, where a browser's `JSON.parse` keeps the last), and has
///   no byte or depth bound beyond Foundation's own, so **this route cannot detect duplicate members** and bounds only
///   what the decoder itself bounds. For the same reason it cannot tell `1.0` or `1e1` from an integer, so it reads
///   them as integers where the strict route refuses them. The delivery layer should bound the payload before
///   decoding, and a signing tool should check programs with the strict route.
///
/// Both routes run the same decoding function over ``JSONValue``, so a program that decodes through one decodes to the
/// same value through the other, and every malformed shape is refused with the same ``ExtractionRejection``.
///
/// Decoding checks *syntax* only. Whether names are in scope, the types agree and the limits hold is decided by
/// ``Extractor/init(_:schema:signals:limits:golden:)``.
public struct Program: Sendable, Equatable {
    /// The language version. Only 1 exists; any other is refused by the validator as an unknown language.
    public let languageVersion: Int
    /// The parameter names the program may read with `param`. The caller supplies a string for each.
    public let parameters: [String]
    /// The expression the program evaluates.
    public let output: ExtractionExpression

    /// Creates a program.
    public init(languageVersion: Int = 1, parameters: [String] = [], output: ExtractionExpression) {
        self.languageVersion = languageVersion
        self.parameters = parameters
        self.output = output
    }

    /// Reads a program from its JSON bytes, strictly.
    ///
    /// The bytes are read with ``DuplicatePolicy/reject`` and the limits derived from `limits`: at most
    /// ``ExtractionLimits/programBytes`` bytes, a depth of `2 * programDepth + 4`, `8 * programNodes + 64` JSON values, and strings (values and member names alike) of at most the larger of
    /// ``ExtractionLimits/stringBytes`` and 256 bytes, whatever ``ExtractionLimits/inputStringBytes`` is (the validator then
    /// holds every string the program contains to `stringBytes` exactly).
    ///
    /// - Throws: ``ExtractionRejection/tooLarge`` if the bytes exceed those limits (a document too deep for the reader
    ///   is reported here too; the validator reports ``ExtractionRejection/tooDeep`` for a program the reader accepted);
    ///   ``ExtractionRejection/malformedProgram`` if the bytes are not strict JSON, repeat a member name, or have a
    ///   shape the grammar does not allow; ``ExtractionRejection/unknownOperation(_:)`` for an operator name the
    ///   language does not have.
    public init(parsing data: Data, limits: ExtractionLimits = .standard) throws(ExtractionRejection) {
        self = try ProgramCodec.program(parsing: data, limits: limits)
    }

    /// Builds a program from a JSON value the caller already holds, strictly, with a typed reason when it is refused.
    ///
    /// For a rules body that carries its program as ``JSONValue`` (which is `Decodable`) and builds it inside its own
    /// validation step: an unknown operator is then ``ExtractionRejection/unknownOperation(_:)`` and a malformed shape is
    /// ``ExtractionRejection/malformedProgram``, reported to the caller as a reason. Decoding a `Program` field directly
    /// through a `Decoder` also works, but a failure there surfaces as a decoding error with no reason. The same grammar
    /// and the same checks as ``init(parsing:limits:)``, with one difference: a repeated member name has already been
    /// resolved by whoever produced the value, so this route cannot detect it (see ``Program``).
    ///
    /// - Parameter value: The program as parsed JSON.
    /// - Throws: ``ExtractionRejection/malformedProgram`` or ``ExtractionRejection/unknownOperation(_:)``.
    public init(decoding value: JSONValue) throws(ExtractionRejection) {
        self = try ProgramCodec.program(from: value)
    }

    /// The canonical encoding: compact JSON, every object's members in UTF-8 byte order of their names.
    ///
    /// Decoding the result gives a program equal to this one, and encoding that gives the same bytes, so the form is
    /// stable enough to sign.
    public func encoded() -> Data {
        JSONWriter.data(ProgramCodec.json(self))
    }
}

extension Program: Codable {
    /// Decodes a program through a `Decoder`.
    ///
    /// Throws an ``ExtractionRejection`` (not a `DecodingError`) for a program that is not valid. This route cannot
    /// detect a repeated member name: see ``Program``.
    public init(from decoder: any Decoder) throws {
        let value = try JSONValue(from: decoder)
        self = try ProgramCodec.program(from: value)
    }

    /// Encodes the program as the same JSON ``encoded()`` writes (member order is the encoder's).
    public func encode(to encoder: any Encoder) throws {
        try ProgramCodec.json(self).encode(to: encoder)
    }
}

extension ExtractionExpression: Codable {
    /// Decodes an expression through a `Decoder`, strictly. Throws an ``ExtractionRejection`` for an invalid one.
    public init(from decoder: any Decoder) throws {
        let value = try JSONValue(from: decoder)
        self = try ProgramCodec.expression(value, depth: 0)
    }

    /// Encodes the expression as JSON.
    public func encode(to encoder: any Encoder) throws {
        try ProgramCodec.json(self).encode(to: encoder)
    }
}
