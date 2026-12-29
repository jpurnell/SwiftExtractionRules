import Foundation
import Testing
@testable import SwiftExtractionRules

@Suite("Attribute reads: a program reads the snapshot's array and string")
struct AttributeReadProgramTests {
    /// Every picture address in `dom.images`, as URLs, and the post's own address from `dom.full`.
    private func extractor() throws -> Extractor {
        let dom = ExtractionExpression.member(of: .input, name: "dom")
        let pictures = ExtractionExpression.list(
            over: .elements(of: .member(of: dom, name: "images")),
            element: .required(label: "picture", of: .asURL(label: "picture", of: .current))
        )
        let full = ExtractionExpression.required(label: "full", of: .asURL(label: "full", of: .member(of: dom, name: "full")))
        return try Extractor(
            Program(output: .record(["pictures": pictures, "full": full])),
            schema: .record(["pictures": .list(.url), "full": .url])
        )
    }

    private func snapshot(images: String, full: String = "\"https://i.redd.it/full.jpg\"") -> Data {
        Data("{\"path\":\"/p\",\"blocks\":[],\"scripts\":[],\"dom\":{\"images\":\(images),\"full\":\(full)}}".utf8)
    }

    @Test("a native array of strings is read with the ordinary operators, and the attribute string beside it too")
    func arrayAndString() throws {
        let result = try extractor().run(snapshot(images: "[\"https://p.example.test/1.jpg\",\"https://p.example.test/2.jpg\"]"))
        let expected = ExtractedValue.record([
            "pictures": .list([.url(try #require(URL(string: "https://p.example.test/1.jpg"))), .url(try #require(URL(string: "https://p.example.test/2.jpg")))]),
            "full": .url(try #require(URL(string: "https://i.redd.it/full.jpg"))),
        ])
        #expect(result == expected)
    }

    @Test("an empty array is an empty list")
    func emptyArray() throws {
        let result = try extractor().run(snapshot(images: "[]"))
        guard case .record(let fields) = result else { Issue.record("not a record"); return }
        #expect(fields["pictures"] == .list([]))
    }

    @Test("a null where the list should be, or a lone string, reads as no elements, as for any value that is not an array; required makes a rule insist")
    func absentOrWrongShape() throws {
        let extractor = try extractor()
        for images in ["null", "\"https://p.example.test/1.jpg\""] {
            let result = extractor.measure(snapshot(images: images)).result
            guard case .success(.record(let fields)) = result else { Issue.record("\(result)"); continue }
            #expect(fields["pictures"] == .list([]), "\(images)")
        }
        let dom = ExtractionExpression.member(of: .input, name: "dom")
        let insisting = try Extractor(
            Program(output: text(.elements(of: .member(of: dom, name: "images")))),
            schema: .string
        )
        #expect(insisting.measure(snapshot(images: "[]")).result == .failure(.missing(label: "s")))
        #expect(insisting.measure(snapshot(images: "null")).result == .failure(.missing(label: "s")))
    }

    @Test("a full 256-item list is read, within the default fuel")
    func fullList() throws {
        let items = (0..<256).map { "\"https://p.example.test/\($0).jpg\"" }.joined(separator: ",")
        let measured = try extractor().measure(snapshot(images: "[\(items)]"))
        guard case .success(.record(let fields)) = measured.result, case .list(let pictures)? = fields["pictures"] else {
            Issue.record("\(measured.result)"); return
        }
        #expect(pictures.count == 256)
        #expect(measured.fuelUsed < ExtractionLimits.standard.fuel)
    }
}
