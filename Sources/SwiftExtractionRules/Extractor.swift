import Foundation

/// A program that has been checked against a schema, a set of signals and limits, and is fit to be run.
///
/// Creating an `Extractor` is how a consumer decides whether to accept a rule set: the initializer throws the first
/// reason the program must not be used, before anything is evaluated, so a rejected update never replaces working
/// rules. An `Extractor` holds only immutable values and is `Sendable`.
///
/// ``run(_:parameters:)-(Data,_)`` evaluates a document. Creating an extractor also runs the consumer's golden cases.
public struct Extractor: Sendable {
    /// The validated program.
    public let program: Program
    /// The output type the program was validated against.
    public let schema: Schema
    /// The signals the consumer declared. A program may only `signal` one of these.
    public let signals: Set<String>
    /// The limits the program was validated against, and will be run under.
    public let limits: ExtractionLimits
    /// The consumer's golden cases. They were run when this extractor was created and all passed.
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
    ///   - golden: The consumer's cases, run at acceptance in the order given. A case whose actual result (a value or a
    ///     failure) differs from its expected one is refused with ``ExtractionRejection/goldenCaseFailed(name:)``, so a
    ///     rule set that no longer reads the consumer's own examples never replaces the one that does.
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
        for testCase in golden {
            let actual = execute(testCase.input, parameters: testCase.parameters).result
            guard actual == testCase.expected else { throw .goldenCaseFailed(name: testCase.name) }
        }
    }
}

extension Extractor {
    /// Reads `input` as JSON and evaluates the program over it.
    ///
    /// The steps, in this order, each ending the call with the failure it names:
    /// 1. every declared parameter must be in `parameters` (the first missing one in declaration order is
    ///    ``ExtractionFailure/parameterMissing(_:)``), before the input is read;
    /// 2. the input is read with the bounded reader, a repeated member resolving to the last
    ///    (``ExtractionFailure/inputTooLarge`` or ``ExtractionFailure/inputMalformed``);
    /// 3. the program is evaluated under ``limits``: failures arise in evaluation order, fuel is charged before the work
    ///    it pays for, and nothing partial is ever returned. See <doc:WritingExtractionRules>.
    ///
    /// The call is pure and deterministic: the same extractor, input and parameters give the same result, and nothing is
    /// retained between calls. It never crashes on any input: the worst a hostile input or program can do is
    /// ``ExtractionFailure/budgetExceeded`` or ``ExtractionFailure/inputTooLarge``.
    ///
    /// - Parameters:
    ///   - input: The document, as JSON text in UTF-8.
    ///   - parameters: A value for every parameter the program declares. Extra entries are ignored. Values are supplied by the consumer and are not size-checked on entry: an operator that consumes one pays fuel in proportion to its size, and a string produced from one that is longer than ``ExtractionLimits/inputStringBytes`` is ``ExtractionFailure/inputTooLarge``. Keep them short in the consumer.
    /// - Returns: A value that matches the extractor's ``schema``.
    /// - Throws: An ``ExtractionFailure``. A failure carries a rule's label or a signal name, never text from the input.
    public func run(_ input: Data, parameters: [String: String] = [:]) throws(ExtractionFailure) -> ExtractedValue {
        try execute(input, parameters: parameters).result.get()
    }

    /// Evaluates the program over a document that is already parsed.
    ///
    /// The value is checked first against the extractor's limits (nesting of ``ExtractionLimits/jsonDepth``, at most
    /// ``ExtractionLimits/jsonNodes`` values, no string value over ``ExtractionLimits/inputStringBytes`` bytes and no member name over ``ExtractionLimits/stringBytes``): a value over one is
    /// ``ExtractionFailure/inputTooLarge``, exactly as the same document given as bytes would be. Everything else is as
    /// in ``run(_:parameters:)-(Data,_)``.
    ///
    /// - Parameters:
    ///   - input: The document.
    ///   - parameters: A value for every parameter the program declares. Extra entries are ignored. Values are supplied by the consumer and are not size-checked on entry: an operator that consumes one pays fuel in proportion to its size, and a string produced from one that is longer than ``ExtractionLimits/inputStringBytes`` is ``ExtractionFailure/inputTooLarge``. Keep them short in the consumer.
    /// - Returns: A value that matches the extractor's ``schema``.
    /// - Throws: An ``ExtractionFailure``.
    public func run(_ input: JSONValue, parameters: [String: String] = [:]) throws(ExtractionFailure) -> ExtractedValue {
        try execute(input, parameters: parameters).result.get()
    }

    /// The parameters are checked first, in declaration order.
    private func firstMissingParameter(_ parameters: [String: String]) -> String? {
        program.parameters.first { parameters[$0] == nil }
    }

    /// Evaluates over bytes and reports the fuel spent, which is what a test needs to pin the cost model.
    func execute(
        _ input: Data,
        parameters: [String: String] = [:]
    ) -> (result: Result<ExtractedValue, ExtractionFailure>, fuelUsed: Int) {
        if let missing = firstMissingParameter(parameters) { return (.failure(.parameterMissing(missing)), 0) }
        let document: JSONValue
        do throws(ExtractionFailure) {
            document = try BoundedJSON.read(input, limits: limits)
        } catch {
            return (.failure(error), 0)
        }
        return evaluate(document, parameters: parameters)
    }

    /// Evaluates over a parsed value after checking its size, and reports the fuel spent.
    func execute(
        _ input: JSONValue,
        parameters: [String: String] = [:]
    ) -> (result: Result<ExtractedValue, ExtractionFailure>, fuelUsed: Int) {
        if let missing = firstMissingParameter(parameters) { return (.failure(.parameterMissing(missing)), 0) }
        guard JSONSize.fits(input, limits: limits) else { return (.failure(.inputTooLarge), 0) }
        return evaluate(input, parameters: parameters)
    }

    private func evaluate(
        _ document: JSONValue,
        parameters: [String: String]
    ) -> (result: Result<ExtractedValue, ExtractionFailure>, fuelUsed: Int) {
        var evaluator = Evaluator(limits: limits, root: document, parameters: parameters)
        do throws(ExtractionFailure) {
            let value = try evaluator.evaluate(program)
            return (.success(value), evaluator.fuelUsed)
        } catch {
            return (.failure(error), evaluator.fuelUsed)
        }
    }
}

/// Whether a parsed value is within the reader's limits, found without recursion.
enum JSONSize {
    /// `true` if `value` nests at most `jsonDepth` containers deep, holds at most `jsonNodes` values, and has no string
    /// value over `inputStringBytes` bytes (clamped to `inputBytes`) and no member name over `stringBytes` bytes. Counts exactly as `BoundedJSON` does.
    static func fits(_ value: JSONValue, limits: ExtractionLimits) -> Bool {
        let maxDepth = limits.effectiveJSONDepth
        let maxString = limits.effectiveInputStringBytes
        var nodes = 0
        var stack: [(value: JSONValue, depth: Int)] = [(value, 0)]
        while let (current, depth) = stack.popLast() {
            nodes += 1
            guard nodes <= limits.jsonNodes else { return false }
            switch current {
            case .string(let text):
                guard text.utf8.count <= maxString else { return false }
            case .array(let elements):
                guard depth < maxDepth else { return false }
                for element in elements { stack.append((element, depth + 1)) }
            case .object(let members):
                guard depth < maxDepth else { return false }
                for member in members {
                    guard member.name.utf8.count <= limits.stringBytes else { return false }
                    stack.append((member.value, depth + 1))
                }
            case .null, .bool, .number:
                break
            }
        }
        return true
    }
}

/// The outcome of one evaluation together with what it cost.
///
/// Returned by ``Extractor/measure(_:parameters:)-(Data,_)`` so that a consumer can calibrate its
/// ``ExtractionLimits/fuel`` and its other limits from real documents, with no need to run twice. The cost is
/// ``fuelUsed``: the same unit the limit is stated in (see the cost table in <doc:WritingExtractionRules>). It carries no
/// text from the input.
public struct ExtractionMeasurement: Sendable, Equatable {
    /// What ``Extractor/run(_:parameters:)-(Data,_)`` would have returned or thrown.
    public let result: Result<ExtractedValue, ExtractionFailure>
    /// The fuel the evaluation spent. Zero when it failed before evaluating (unreadable input, a missing parameter);
    /// never more than ``ExtractionLimits/fuel``, which is what an exhausted evaluation reports.
    public let fuelUsed: Int

    /// Creates a measurement.
    ///
    /// - Parameters:
    ///   - result: The result of the evaluation.
    ///   - fuelUsed: The fuel it spent.
    public init(result: Result<ExtractedValue, ExtractionFailure>, fuelUsed: Int) {
        self.result = result
        self.fuelUsed = fuelUsed
    }
}

extension Extractor {
    /// Evaluates exactly as ``run(_:parameters:)-(Data,_)`` does and reports what it cost.
    ///
    /// Use it to find out how much fuel real documents need before choosing ``ExtractionLimits/fuel``: run it over a
    /// representative sample and keep a margin over the largest ``ExtractionMeasurement/fuelUsed``. Never throws: a failure
    /// is in ``ExtractionMeasurement/result``.
    ///
    /// - Parameters:
    ///   - input: The document, as JSON text in UTF-8.
    ///   - parameters: A value for every parameter the program declares.
    /// - Returns: The result and the fuel spent.
    public func measure(_ input: Data, parameters: [String: String] = [:]) -> ExtractionMeasurement {
        let outcome = execute(input, parameters: parameters)
        return ExtractionMeasurement(result: outcome.result, fuelUsed: outcome.fuelUsed)
    }

    /// Evaluates exactly as ``run(_:parameters:)-(JSONValue,_)`` does and reports what it cost.
    ///
    /// - Parameters:
    ///   - input: The document, already parsed.
    ///   - parameters: A value for every parameter the program declares.
    /// - Returns: The result and the fuel spent.
    public func measure(_ input: JSONValue, parameters: [String: String] = [:]) -> ExtractionMeasurement {
        let outcome = execute(input, parameters: parameters)
        return ExtractionMeasurement(result: outcome.result, fuelUsed: outcome.fuelUsed)
    }
}
