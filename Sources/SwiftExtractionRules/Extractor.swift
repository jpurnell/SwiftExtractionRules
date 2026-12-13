/// A program that has been checked against a schema, a set of signals and limits, and is fit to be run.
///
/// Creating an `Extractor` is how a consumer decides whether to accept a rule set: the initializer throws the first
/// reason the program must not be used, before anything is evaluated, so a rejected update never replaces working
/// rules. An `Extractor` holds only immutable values and is `Sendable`.
///
/// Running an extractor (`run`) and running its golden cases are Phase 2b and do not exist yet.
public struct Extractor: Sendable {
    /// The validated program.
    public let program: Program
    /// The output type the program was validated against.
    public let schema: Schema
    /// The signals the consumer declared. A program may only `signal` one of these.
    public let signals: Set<String>
    /// The limits the program was validated against, and will be run under.
    public let limits: ExtractionLimits
    /// The consumer's golden cases, stored as given. **They are not run in this phase**: there is no evaluator yet.
    /// Running them at acceptance, and refusing with ``ExtractionRejection/goldenCaseFailed(name:)``, is Phase 2b.
    public let golden: [GoldenCase]

    /// Validates `program` and returns an extractor for it, or throws the first reason it must not be used.
    ///
    /// The checks, in order:
    /// 1. `languageVersion` is 1 (otherwise ``ExtractionRejection/unknownOperation(_:)`` named `languageVersion`); the
    ///    declared parameters are at most 64 distinct identifiers.
    /// 2. The sizes, in one pre-order walk: node count (``ExtractionRejection/tooLarge``), depth
    ///    (``ExtractionRejection/tooDeep``) and iteration nesting (``ExtractionRejection/tooNested``).
    /// 3. Scope and types, in pre-order: every `param`, `ref`, `current` and `signal` is in scope or declared; no
    ///    `let` shadows another; every label, field name and string is within bounds; operands have the kinds and
    ///    cardinalities the typing rules require (otherwise ``ExtractionRejection/malformedProgram``).
    /// 4. The output against the schema (``ExtractionRejection/outputDoesNotMatchSchema(path:)``).
    ///
    /// - Parameters:
    ///   - program: The program.
    ///   - schema: The output type the consumer requires. The root must be a value, not `.optional`.
    ///   - signals: The signal names the consumer handles.
    ///   - limits: The consumer's limits.
    ///   - golden: Cases to run at acceptance. Stored, not run, in this phase.
    public init(
        _ program: Program,
        schema: Schema,
        signals: Set<String> = [],
        limits: ExtractionLimits = .standard,
        golden: [GoldenCase] = []
    ) throws(ExtractionRejection) {
        try Validator.validate(program, schema: schema, signals: signals, limits: limits)
        self.program = program
        self.schema = schema
        self.signals = signals
        self.limits = limits
        self.golden = golden
    }
}
