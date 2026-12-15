import Foundation
import SwiftExtractionRules

/// The reference workload the memory probe measures, and the tests that guard it share: one generator, one program, one schema.
///
/// This is an internal target, not a product, so it adds nothing to the package's public API. It lives outside the test target
/// because an executable (the probe) cannot import a test target; the in-suite tests call it, so there is one generator and
/// no copy to drift. The program text is a literal here (the test target builds the same program with its own builders, and a
/// test asserts the two are equal).
public enum ReferenceDocument {
    /// The names the probe accepts for `--document`.
    public static let names = ["realistic-8mib", "realistic-1mib"]

    /// The default document, the one the budget is calibrated on.
    public static let defaultName = "realistic-8mib"

    /// The parameter the reference program takes, and the value that finds an entry in every named document.
    public static let parameters = ["code": "C777x"]

    /// The document called `name`, or `nil` for a name that is not in ``names``.
    public static func document(named name: String) -> Data? {
        switch name {
        case "realistic-8mib": return realistic(bytes: 8 << 20)
        case "realistic-1mib": return realistic(bytes: 1 << 20)
        default: return nil
        }
    }

    /// About `bytes` of JSON: records of identifiers, captions, numbers, booleans and nested objects, like a platform
    /// response, under `data.items`. Deterministic: the same bytes every time, on every platform.
    ///
    /// Built record by record into a buffer reserved up front, so the process never holds the text twice: a generator that
    /// grew one `String` and copied it into `Data` would raise the process's peak by tens of megabytes of scaffolding that is
    /// not the document, and the memory probe's baseline is taken before the document is built.
    public static func realistic(bytes: Int = 8 << 20) -> Data {
        var data = Data()
        data.reserveCapacity(bytes)
        data.append(contentsOf: "{\"data\":{\"items\":[".utf8)
        var index = 0
        while data.count < bytes - 1_000 {
            var record = index > 0 ? "," : ""
            let caption = String(repeating: "caption text \u{e9} ", count: 14) + String(index)
            record += "{\"id\":\"\(index)\",\"code\":\"C\(index)x\",\"media_type\":\(index % 3),\"caption\":{\"text\":\"\(caption)\"},"
            record += "\"image_versions2\":{\"candidates\":[{\"url\":\"https://x.example/a/\(index).jpg\",\"width\":640,\"height\":640},"
            record += "{\"url\":\"https://x.example/b/\(index).jpg\",\"width\":1080,\"height\":1080}]},\"is_video\":false,\"score\":\(index).25}"
            data.append(contentsOf: record.utf8)
            index += 1
        }
        data.append(contentsOf: "]}}".utf8)
        return data
    }

    /// The reference program: search the whole document for the entry whose `code` is the parameter, take the fullest match
    /// and map its candidates. A search paid for by every node, and an output of a few fields.
    public static let programText = """
        {"languageVersion":1,"parameters":["code"],"output":{"let":{"name":"entry","value":{"maxBy":{"of":{"find":{"in":{"member":{"of":{"input":{}},"name":"data"}},"where":{"all":[{"equals":{"member":"code","to":{"param":"code"}}},{"has":"image_versions2"}]},"maxDepth":12}},"key":{"memberCount":{"of":{"current":{}}}}}},"in":{"record":{"code":{"required":{"label":"code","of":{"asString":{"of":{"first":{"of":{"member":{"of":{"ref":"entry"},"name":"code"}}}}}}}},"candidates":{"required":{"label":"candidates","of":{"nonEmpty":{"of":{"list":{"over":{"elements":{"of":{"member":{"of":{"member":{"of":{"ref":"entry"},"name":"image_versions2"}},"name":"candidates"}}}},"element":{"record":{"url":{"required":{"label":"url","of":{"asURL":{"label":"url","of":{"first":{"of":{"member":{"of":{"current":{}},"name":"url"}}}}}}}},"width":{"required":{"label":"width","of":{"asInteger":{"of":{"first":{"of":{"member":{"of":{"current":{}},"name":"width"}}}}}}}},"height":{"required":{"label":"height","of":{"asInteger":{"of":{"first":{"of":{"member":{"of":{"current":{}},"name":"height"}}}}}}}}}}}}}}}}}}}}}
        """

    /// The output type the reference program must produce.
    public static let schema = Schema.record([
        "code": .string,
        "candidates": .list(.record(["url": .url, "width": .integer, "height": .integer])),
    ])

    /// The extractor for the reference program at the default limits.
    public static func extractor() throws -> Extractor {
        let program = try Program(parsing: Data(programText.utf8))
        return try Extractor(program, schema: schema, limits: .standard)
    }
}
