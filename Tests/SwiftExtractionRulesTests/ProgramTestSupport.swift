import Foundation
@testable import SwiftExtractionRules

/// A complete program text with the given output expression text and declared parameters.
func programText(_ output: String, parameters: [String] = []) -> String {
    let declared = parameters.map { "\"\($0)\"" }.joined(separator: ",")
    return "{\"languageVersion\":1,\"parameters\":[\(declared)],\"output\":\(output)}"
}

/// Reads a program with the strict route. Never throws.
func parse(_ text: String, limits: ExtractionLimits = .standard) -> Result<Program, ExtractionRejection> {
    parse(Data(text.utf8), limits: limits)
}

/// Reads a program with the strict route. Never throws.
func parse(_ data: Data, limits: ExtractionLimits = .standard) -> Result<Program, ExtractionRejection> {
    do {
        return .success(try Program(parsing: data, limits: limits))
    } catch {
        return .failure(error)
    }
}

/// Reads a program with `JSONDecoder`. Returns the rejection it throws, or `nil` and the program.
func decodeWithDecoder(_ text: String) -> Result<Program, ExtractionRejection> {
    do {
        return .success(try JSONDecoder().decode(Program.self, from: Data(text.utf8)))
    } catch let rejection as ExtractionRejection {
        return .failure(rejection)
    } catch {
        return .failure(.malformedProgram)
    }
}

/// Validates `output` as a whole program. Returns `nil` if accepted, otherwise the rejection.
func rejection(
    of output: Expression,
    schema: Schema,
    parameters: [String] = [],
    signals: Set<String> = [],
    limits: ExtractionLimits = .standard,
    languageVersion: Int = 1
) -> ExtractionRejection? {
    do {
        _ = try Extractor(
            Program(languageVersion: languageVersion, parameters: parameters, output: output),
            schema: schema,
            signals: signals,
            limits: limits
        )
        return nil
    } catch {
        return error
    }
}

/// A required string read from the first of `of`: a one-line way to turn a navigation expression into a program
/// whose root is a single string value. It adds `required`, `asString` and `first`, three nodes and three levels.
func text(_ of: Expression) -> Expression {
    .required(label: "s", of: .asString(of: .first(of: of)))
}

/// `text` of a chain of `first(of:)` of the given length ending in `input`: `length + 3` nodes and the same depth.
func chain(_ length: Int) -> Expression {
    var expression = Expression.input
    for _ in 0..<length { expression = .first(of: expression) }
    return .required(label: "s", of: .asString(of: expression))
}

/// A record with one field `f`, so a test can put an optional or unusual expression where a record field goes.
func field(_ expression: Expression) -> Expression { .record(["f": expression]) }

/// The schema of `field(_:)` whose field has schema `schema`.
func fieldSchema(_ schema: Schema) -> Schema { .record(["f": schema]) }

/// The string of `count` copies of `unit`.
func repeated(_ unit: String, _ count: Int) -> String { String(repeating: unit, count: count) }

/// Validates a whole `program`. Returns `nil` if accepted, otherwise the rejection.
func rejection(of program: Program, schema: Schema, signals: Set<String> = [], limits: ExtractionLimits = .standard) -> ExtractionRejection? {
    do {
        _ = try Extractor(program, schema: schema, signals: signals, limits: limits)
        return nil
    } catch {
        return error
    }
}

// Foundation declares its own `Expression` and `Predicate`; naming ours at module scope makes the plain names mean
// the language's in every test file. A consumer that imports Foundation writes `SwiftExtractionRules.Expression`.
typealias Expression = SwiftExtractionRules.Expression
typealias Predicate = SwiftExtractionRules.Predicate
