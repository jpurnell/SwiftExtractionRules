import Foundation
import Testing
@testable import SwiftExtractionRules

/// Programs and documents for calibrating the default fuel, and for the hostile tests that follow.
///
/// A program is written here as JSON text through small builders, so a test reads like the grammar table of the article.
enum Calibration {
    // MARK: Program text builders

    static let input = #"{"input":{}}"#
    static let current = #"{"current":{}}"#
    static func lit(_ text: String) -> String { #"{"literal":"\#(text)"}"# }
    static func lit(_ number: Int) -> String { #"{"literal":\#(number)}"# }
    static func param(_ name: String) -> String { #"{"param":"\#(name)"}"# }
    static func ref(_ name: String) -> String { #"{"ref":"\#(name)"}"# }
    static func member(_ of: String, _ name: String) -> String { #"{"member":{"of":\#(of),"name":"\#(name)"}}"# }
    static func elements(_ of: String) -> String { #"{"elements":{"of":\#(of)}}"# }
    static func first(_ of: String) -> String { #"{"first":{"of":\#(of)}}"# }
    static func find(_ source: String, _ predicate: String, depth: Int = 12) -> String {
        #"{"find":{"in":\#(source),"where":\#(predicate),"maxDepth":\#(depth)}}"#
    }
    static func filter(_ of: String, _ predicate: String) -> String { #"{"filter":{"of":\#(of),"where":\#(predicate)}}"# }
    static func maxBy(_ of: String, _ key: String) -> String { #"{"maxBy":{"of":\#(of),"key":\#(key)}}"# }
    static func memberCount(_ of: String) -> String { #"{"memberCount":{"of":\#(of)}}"# }
    static func `let`(_ name: String, _ value: String, _ body: String) -> String {
        #"{"let":{"name":"\#(name)","value":\#(value),"in":\#(body)}}"#
    }
    static func required(_ label: String, _ of: String) -> String { #"{"required":{"label":"\#(label)","of":\#(of)}}"# }
    static func asString(_ of: String) -> String { #"{"asString":{"of":\#(of)}}"# }
    static func asInteger(_ of: String) -> String { #"{"asInteger":{"of":\#(of)}}"# }
    static func asURL(_ label: String, _ of: String) -> String { #"{"asURL":{"label":"\#(label)","of":\#(of)}}"# }
    static func nonEmpty(_ of: String) -> String { #"{"nonEmpty":{"of":\#(of)}}"# }
    static func list(_ over: String, _ element: String) -> String { #"{"list":{"over":\#(over),"element":\#(element)}}"# }
    static func record(_ fields: [(String, String)]) -> String {
        "{\"record\":{" + fields.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}}"
    }
    static func has(_ name: String) -> String { #"{"has":"\#(name)"}"# }
    static func equals(_ name: String, _ to: String) -> String { #"{"equals":{"member":"\#(name)","to":\#(to)}}"# }
    static func all(_ predicates: [String]) -> String { "{\"all\":[" + predicates.joined(separator: ",") + "]}" }
    static func any(_ predicates: [String]) -> String { "{\"any\":[" + predicates.joined(separator: ",") + "]}" }

    static func program(_ output: String, parameters: [String] = []) throws -> Program {
        try Program(parsing: Data(programText(output, parameters: parameters).utf8), limits: bigProgramLimits)
    }

    /// Limits that let a large test program through the decoder; the extractor under test sets its own.
    static var bigProgramLimits: ExtractionLimits {
        var limits = ExtractionLimits()
        limits.programBytes = 8 << 20
        limits.programNodes = 100_000
        limits.programDepth = 256
        return limits
    }

    static func extractor(
        _ output: String,
        schema: Schema,
        parameters: [String] = [],
        signals: Set<String> = [],
        limits: ExtractionLimits
    ) throws -> Extractor {
        try Extractor(program(output, parameters: parameters), schema: schema, signals: signals, limits: limits)
    }

    // MARK: Documents

    /// A document of about `nodes` JSON values: `items` of 18 nodes each, and a `featured` array of 3,000 entries (1,000 of
    /// them kept) whose titles are 600 bytes, so the reference output is near the allowed size.
    static func catalogue(nodes: Int, featured: Int = 3_000) -> Data {
        var text = "{\"featured\":["
        let title = String(repeating: "t", count: 600)
        for index in 0..<featured {
            if index > 0 { text += "," }
            text += "{\"id\":\"f\(index)\",\"kind\":\"\(index % 3 == 0 ? "keep" : "skip")\",\"title\":\"\(title)\",\"url\":\"https://h.example/f/\(index).jpg\"}"
        }
        text += "],\"items\":["
        let perItem = 18
        let count = max(1, (nodes - featured * 5 - 4) / perItem)
        for index in 0..<count {
            if index > 0 { text += "," }
            text += "{\"id\":\"i\(index)\",\"kind\":\"k\",\"title\":{\"text\":\"t\(index)\"},\"variants\":["
            for variant in 0..<3 {
                if variant > 0 { text += "," }
                text += "{\"url\":\"https://h.example/\(index)/\(variant).jpg\",\"w\":\(640 * (variant + 1)),\"h\":\(480 * (variant + 1))}"
            }
            text += "]}"
        }
        text += "]}"
        return Data(text.utf8)
    }

    /// The reference workload: search the whole document once for an entry by property, pick the fullest, map the
    /// featured entries that are kept, and build an output near the allowed size.
    static var referenceProgram: String {
        let search = find(
            member(input, "items"),
            all([equals("id", param("code")), any([has("variants"), has("renditions"), has("slides")])])
        )
        let entry = maxBy(search, memberCount(current))
        let featuredRecord = record([
            ("id", required("id", asString(first(member(current, "id"))))),
            ("title", required("title", asString(first(member(current, "title"))))),
            ("url", required("url", asURL("url", first(member(current, "url"))))),
        ])
        return `let`("entry", entry, record([
            ("entry", required("entry", asString(first(member(ref("entry"), "id"))))),
            ("featured", required("featured", nonEmpty(list(
                filter(elements(member(input, "featured")), equals("kind", lit("keep"))),
                featuredRecord
            )))),
        ]))
    }

    static let referenceSchema = Schema.record([
        "entry": .string,
        "featured": .list(.record(["id": .string, "title": .string, "url": .url])),
    ])

    static let referenceParameters = ["code"]
}

extension HeavyTests {
/// Measures, for the calibration of the default fuel. Every number printed here is recorded in the CHANGELOG and the
/// phase summary; the assertions are the bounds the defaults promise.
@Suite("Calibration of the default fuel", .serialized)
struct CalibrationTests {
    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    struct Measurement {
        var fuel: Int
        var seconds: Double
        /// The reference workload's cost, measured before and after the runs (`TimeReference`).
        var reference: TimeReference.Bracket
        var result: Result<ExtractedValue, ExtractionFailure>
    }

    /// Best of three runs of the evaluator over an already parsed document, with the fuel limit raised so it finishes.
    /// Timed in CPU seconds, between two measurements of the reference workload.
    static func measure(_ extractor: Extractor, over document: JSONValue, parameters: [String: String]) -> Measurement {
        var best = Double.infinity
        var fuel = 0
        var result: Result<ExtractedValue, ExtractionFailure> = .failure(.inputMalformed)
        let bracketed = TimeReference.bracket {
            for _ in 0..<3 {
                var outcome: (result: Result<ExtractedValue, ExtractionFailure>, fuelUsed: Int)?
                let elapsed = TimeReference.cpuSeconds { outcome = extractor.execute(document, parameters: parameters) }
                best = min(best, elapsed)
                if let outcome {
                    fuel = outcome.fuelUsed
                    result = outcome.result
                }
            }
        }
        return Measurement(fuel: fuel, seconds: best, reference: bracketed.reference, result: result)
    }

    @Test("the reference workload over documents of 1,000, 50,000 and 500,000 nodes: fuel, time, and time per fuel unit")
    func referenceWorkload() throws {
        var limits = ExtractionLimits()
        limits.fuel = 100_000_000
        limits.programNodes = 2_000
        let extractor = try Calibration.extractor(
            Calibration.referenceProgram, schema: Calibration.referenceSchema,
            parameters: Calibration.referenceParameters, limits: limits
        )
        for nodes in [1_000, 50_000, 500_000] {
            // The featured array alone is 15,000 nodes, so the smallest document is only the featured part.
            let data = Calibration.catalogue(nodes: nodes, featured: min(3_000, nodes / 20))
            var readLimits = ExtractionLimits()
            readLimits.jsonNodes = 600_000
            let document = try BoundedJSON.read(data, limits: readLimits)
            let measured = Self.measure(extractor, over: document, parameters: ["code": "i7"])
            print("CALIBRATION reference nodes=\(nodes) bytes=\(data.count) fuel=\(measured.fuel) seconds=\(measured.seconds) nsPerFuel=\(measured.seconds / Double(measured.fuel) * 1e9)")
            guard case .success = measured.result else {
                Issue.record("the reference workload must succeed at \(nodes) nodes, got \(measured.result)")
                continue
            }
            // Headroom: the workload at the largest document costs well under the default fuel (it is 55% of it).
            #expect(measured.fuel * 100 < ExtractionLimits.standard.fuel * 60, "\(nodes) nodes: \(measured.fuel) of \(ExtractionLimits.standard.fuel)")
            // Time budget, relative: one unit of fuel against one step of the reference workload, in this process.
            let ratio = measured.seconds / Double(measured.fuel) * 1e9 / measured.reference.nanosecondsPerStep
            print("RATIO reference-workload nodes=\(nodes) fuelPerRefStep=\(ratio) (reference \(measured.reference.seconds) s)")
            #expect(ratio < Self.fuelToReferenceStepBound, "\(nodes) nodes: a fuel unit costs \(ratio) reference steps")
        }
    }

    /// The bound on the time of one unit of fuel for ordinary work, in reference steps (`TimeReference`).
    ///
    /// Empirical, not guessed (2026-12-16, 16 runs each, load average 6 to 90): the largest ratio seen was 22.97 in
    /// release (18.5 with the final clock) and 59.3 in debug; the ceiling is about three times that. For scale, the old
    /// absolute bound (500 ns) was about 215 reference steps in release.
    #if DEBUG
    static let fuelToReferenceStepBound = 180.0
    #else
    static let fuelToReferenceStepBound = 70.0
    #endif
}
}

extension HeavyTests {
/// What costs the most time per unit of fuel. The default fuel is chosen so that the dearest of these, run until the
/// fuel is gone, takes about a second in a release build.
@Suite("Calibration: the dearest fuel unit", .serialized)
struct DearestUnitTests {
    struct Probe {
        var name: String
        var program: String
        var document: String
        var parameters: [String: String] = [:]
        var parameterNames: [String] = []
        var schema: Schema = .record(["v": .optional(.string)])
    }

    /// The bound on the time of one unit of fuel for the dearest operation, in reference steps (`TimeReference`).
    ///
    /// Empirical (2026-12-16, 16 runs of each of the eleven probes, load average 6 to 90): the largest ratio seen was
    /// 364.1 in release (one outlier run of `contains` on 64 KiB strings; the next largest was 268.9) and 572.7 in
    /// debug (the same probe); the ceiling is about three times that. For scale, the old absolute bound (1,000 ns) was
    /// about 430 reference steps in release.
    #if DEBUG
    static let fuelToReferenceStepBound = 1_720.0
    #else
    static let fuelToReferenceStepBound = 1_100.0
    #endif

    static func strings(_ count: Int, _ make: (Int) -> String) -> String {
        "[" + (0..<count).map { "\"\(make($0))\"" }.joined(separator: ",") + "]"
    }

    static var probes: [Probe] {
        typealias C = Calibration
        let wrap: (String) -> String = { C.record([("v", C.`required`("v", C.asString(C.first($0))))]) }
        let optionalWrap: (String) -> String = { C.record([("v", #"{"optional":{"of":"# + C.asString(C.first($0)) + "}}")]) }
        _ = wrap
        var probes: [Probe] = []
        // 1. find, trivial predicate, over 400,000 scalars in an array.
        probes.append(Probe(
            name: "find trivial predicate over 400k nodes",
            program: optionalWrap(C.member(C.find(C.input, C.has("zz")), "zz")),
            document: "[" + String(repeating: "1,", count: 399_999) + "1]"
        ))
        // 2. find, a heavy predicate (100 has) over 100,000 empty objects.
        probes.append(Probe(
            name: "find 100-node predicate over 100k objects",
            program: optionalWrap(C.member(C.find(C.input, C.any((0..<100).map { _ in C.has("zz") })), "zz")),
            document: "[" + String(repeating: "{},", count: 99_999) + "{}]"
        ))
        // 3. asURL over 30,000 URL strings, through a key that discards them.
        probes.append(Probe(
            name: "asURL over 30k strings",
            program: optionalWrap(C.maxBy(C.elements(C.input), #"{"number":{"of":{"ifExists":{"of":"# + C.asURL("u", C.current) + #","then":"# + C.lit(1) + #","else":"# + C.lit(0) + "}}}}")),
            document: strings(30_000) { "https://h.example/some/long/path/\($0)/image.jpg?x=1&y=2" }
        ))
        // 4. contains over 64 KiB near-miss strings.
        let hay = String(repeating: "a", count: 65_000)
        probes.append(Probe(
            name: "contains on 64 KiB strings",
            program: optionalWrap(C.member(C.filter(C.elements(C.input), "{\"contains\":{\"member\":\"s\",\"text\":\"" + String(repeating: "a", count: 40) + "b\"}}"), "s")),
            document: "[" + (0..<100).map { _ in "{\"s\":\"\(hay)\"}" }.joined(separator: ",") + "]"
        ))
        // 5. trimmed on 64 KiB strings with a trailing space.
        let padded = String(repeating: "a", count: 65_000) + " "
        probes.append(Probe(
            name: "trimmed on 64 KiB strings",
            program: optionalWrap(C.maxBy(C.elements(C.input), #"{"number":{"of":{"trimmed":{"of":"# + C.current + "}}}}")),
            document: strings(100) { _ in padded }
        ))
        // 6. stringAfterKey over 64 KiB strings with no match.
        probes.append(Probe(
            name: "stringAfterKey on 64 KiB strings, no match",
            program: optionalWrap(#"{"stringAfterKey":{"in":"# + C.elements(C.input) + #","key":"k"}}"#),
            document: strings(100) { _ in hay }
        ))
        // 7. parseJSON of many tiny strings.
        probes.append(Probe(
            name: "parseJSON of 200k tiny strings",
            program: optionalWrap(#"{"parseJSON":{"of":"# + C.elements(C.input) + "}}"),
            document: strings(200_000) { _ in "[1,2]" }
        ))
        // 8. maxBy over 100,000 sized objects.
        probes.append(Probe(
            name: "maxBy number(multiply) over 100k objects",
            program: optionalWrap(C.member(C.maxBy(C.elements(C.input), #"{"multiply":{"a":{"number":{"of":"# + C.member(C.current, "w") + #"}},"b":{"number":{"of":"# + C.member(C.current, "h") + "}}}}"), "id")),
            document: "[" + (0..<100_000).map { "{\"id\":\"a\($0)\",\"w\":\($0),\"h\":3}" }.joined(separator: ",") + "]"
        ))
        // 9. member on one object of 100,000 members, 2,000 times.
        let wide = "{" + (0..<100_000).map { "\"k\($0)\":1" }.joined(separator: ",") + "}"
        probes.append(Probe(
            name: "member on a 100k-member object, repeated",
            program: optionalWrap(C.`let`("o", C.input, C.maxBy(C.elements(C.member(C.input, "list")), C.memberCount(C.member(C.ref("o"), "k99999"))))),
            document: "{\"list\":[" + String(repeating: "1,", count: 1_999) + "1]," + String(wide.dropFirst())
        ))
        // 10. equals on 64 KiB equal strings.
        probes.append(Probe(
            name: "equals on 64 KiB equal strings",
            program: optionalWrap(C.member(C.filter(C.elements(C.input), #"{"equals":{"member":"s","to":"# + C.param("p") + "}}"), "s")),
            document: "[" + (0..<100).map { _ in "{\"s\":\"\(hay)\"}" }.joined(separator: ",") + "]",
            parameters: ["p": hay], parameterNames: ["p"]
        ))
        // 11. asURL on 64 KiB URLs.
        let longURL = "https://h.example/" + String(repeating: "p", count: 64_000)
        probes.append(Probe(
            name: "asURL on 64 KB URLs",
            program: optionalWrap(C.maxBy(C.elements(C.input), #"{"number":{"of":{"ifExists":{"of":"# + C.asURL("u", C.current) + #","then":"# + C.lit(1) + #","else":"# + C.lit(0) + "}}}}")),
            document: strings(100) { _ in longURL }
        ))
        return probes
    }

    @Test("time per unit of fuel for the dearest operations")
    func dearest() throws {
        for probe in Self.probes {
            var limits = ExtractionLimits()
            limits.fuel = 1_000_000_000
            limits.jsonNodes = 600_000
            limits.inputBytes = 64 << 20
            limits.stringBytes = 128 << 10
            let extractor = try Calibration.extractor(
                probe.program, schema: probe.schema, parameters: probe.parameterNames, limits: limits
            )
            let document = try BoundedJSON.read(Data(probe.document.utf8), limits: limits)
            let measured = CalibrationTests.measure(extractor, over: document, parameters: probe.parameters)
            let note: String
            switch measured.result {
            case .success: note = "ok"
            case .failure(let failure): note = "\(failure)"
            }
            let nanoseconds = measured.seconds / Double(max(measured.fuel, 1)) * 1e9
            print("DEAREST \(probe.name): fuel=\(measured.fuel) seconds=\(measured.seconds) nsPerFuel=\(nanoseconds) [\(note)]")
            #expect(measured.fuel > 0, "\(probe.name)")
            // Time budget, relative: the default fuel is meant to last about a second in release; that is a statement about
            // the dearest unit relative to the machine, so it is compared with the reference workload, not with a clock.
            let ratio = nanoseconds / measured.reference.nanosecondsPerStep
            print("RATIO dearest \(probe.name): fuelPerRefStep=\(ratio) (reference \(measured.reference.seconds) s)")
            #expect(ratio < Self.fuelToReferenceStepBound, "\(probe.name): a fuel unit costs \(ratio) reference steps (\(nanoseconds) ns)")
        }
    }
}
}
