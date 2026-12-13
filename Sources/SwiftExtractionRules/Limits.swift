/// The ceilings on one evaluation, and on reading one input.
///
/// **Every limit, and fuel above all, is set by the consumer and never by rules.** A rule set is data supplied by a
/// remote publisher; if it could raise its own budget, a stolen signing key would also be a denial-of-service key, and a
/// buggy rule could ask for unbounded work. So there is deliberately no way to express a limit inside a program: the
/// consumer constructs an ``ExtractionLimits`` in its own code and passes it to the reader and the extractor.
///
/// The defaults are provisional. They are ceilings chosen to be safe, not estimates of real page sizes, and a consumer
/// that has measured its inputs should set its own.
public struct ExtractionLimits: Sendable, Equatable {
    /// The most bytes of program text `Program(parsing:limits:)` reads. The delivery layer bounds the payload first
    /// (typically 256 KiB); this is the same bound applied again at the point a program is read.
    public var programBytes = 256 << 10
    /// The most times one document may be parsed out of a string inside a document that was itself parsed out of a
    /// string, by `parseJSON`. The input is generation 0; each `parseJSON` makes generation one more.
    public var parseExpansions = 2
    /// The most nodes a program may contain.
    public var programNodes = 2_000
    /// The deepest a program may nest, counting every expression, predicate and number node on the path from the root
    /// (the root is depth 1). Values above 256 are treated as 256, so validating a program cannot recurse without bound.
    public var programDepth = 24
    /// How deeply iterating operators may nest.
    public var iterationNesting = 3
    /// The most bytes of input accepted. Checked before anything is read.
    public var inputBytes = 8 << 20
    /// The deepest JSON nesting accepted. Values above 512 are clamped to 512 (the internal `jsonDepthCeiling`).
    public var jsonDepth = 64
    /// The most JSON values (of any kind, containers included) accepted in one document.
    public var jsonNodes = 500_000
    /// Evaluation steps allowed per evaluation: 1,500,000 by default.
    ///
    /// Calibrated by measurement (see <doc:WritingExtractionRules>, "Calibrating the fuel"): a program that searches a
    /// document of the largest size the other defaults admit (500,000 nodes, nearly 8 MiB) once with `find`, maps
    /// 3,000 more items and builds a 1,000-record output costs about 820,000, so the default leaves that workload
    /// nearly twice its cost; and running the dearest fuel unit until the fuel is gone takes about a second in a
    /// release build, which is the bound the default exists to keep. Fuel is the consumer's to set and never the rules'.
    public var fuel = 1_500_000
    /// The most output records.
    public var outputRecords = 1_000
    /// The most bytes of output.
    public var outputBytes = 1 << 20
    /// The most bytes in any one string (decoded, in UTF-8), including member names.
    public var stringBytes = 64 << 10

    /// The defaults.
    public static let standard = ExtractionLimits()

    /// Creates the default limits.
    public init() {}

    /// The hard ceiling on JSON depth. The reader is iterative, but the value type it builds is recursive, and
    /// comparing or releasing it recurses, so a consumer's mistake (a huge `jsonDepth`) must not be able to cause stack
    /// exhaustion. Any configured depth above this is clamped to it.
    static let jsonDepthCeiling = 512

    /// ``jsonDepth`` after clamping to `0...jsonDepthCeiling`.
    var effectiveJSONDepth: Int {
        min(max(jsonDepth, 0), Self.jsonDepthCeiling)
    }
}
