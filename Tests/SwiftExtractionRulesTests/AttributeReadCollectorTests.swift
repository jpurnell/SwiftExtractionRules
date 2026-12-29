#if canImport(WebKit)
import Foundation
import Testing
@testable import SwiftExtractionRules

/// The snapshot text's `dom` member named `name`, as a JSON value, or `nil` when the member is absent.
private func domValue(_ snapshot: String, _ name: String) throws -> JSONValue? {
    let value = try BoundedJSON.read(Data(snapshot.utf8), limits: .standard)
    guard case .object(let entries)? = value.member(named: "dom") else { return nil }
    return entries.first { $0.name == name }?.value
}

private func strings(_ value: JSONValue?) -> [String]? {
    guard case .array(let items)? = value else { return nil }
    var result: [String] = []
    for item in items {
        guard case .string(let text) = item else { return nil }
        result.append(text)
    }
    return result
}

private func isTruncated(_ snapshot: String) throws -> Bool {
    let value = try BoundedJSON.read(Data(snapshot.utf8), limits: .standard)
    if case .bool(true)? = value.member(named: "truncated") { return true }
    return false
}

private func images(_ count: Int, start: Int = 0) -> String {
    (start..<(start + count)).map { "<li><img src=\"https://p.example.test/\($0).jpg\" width=\"\($0)\" onerror=\"SECRET_ONERROR\"></li>" }.joined()
}

private let secrets = ["SECRET_ONCLICK", "SECRET_STYLE", "SECRET_SRCDOC", "SECRET_NONCE", "SECRET_TOKEN", "SECRET_ONERROR", "SECRET_CLASS", "SECRET_ID"]

private let attributePage = """
<!doctype html><html><head><title>t</title></head><body>
<shreddit-post id="SECRET_ID" class="SECRET_CLASS" content-href="https://i.redd.it/abc.jpg" onclick="SECRET_ONCLICK" style="SECRET_STYLE"
 srcdoc="SECRET_SRCDOC" nonce="SECRET_NONCE" data-token="SECRET_TOKEN" value="v1" is-crosspost></shreddit-post>
<shreddit-post content-href="https://i.redd.it/second.jpg"></shreddit-post>
<ul id="gallery">\(images(300))</ul>
<ul id="few"><li><img src="https://p.example.test/a.jpg" srcset="a.jpg 100w, b.jpg 200w" width="100%" height="50"></li><li><img alt="no src"></li><li><img src="https://p.example.test/c.jpg" width="640"></li></ul>
<ul id="exact">\(images(256))</ul>
</body></html>
"""

@MainActor
@Suite("Attribute reads: the collector in WebKit", .serialized)
struct AttributeReadCollectorTests {
    private func loaded(_ html: String = attributePage) async throws -> PageHarness {
        let harness = PageHarness()
        try await harness.load(html)
        return harness
    }

    private func raw(_ reads: String) -> String {
        "{\"jsonBlocks\":[],\"reads\":[\(reads)],\"scriptTexts\":[]}"
    }

    @Test("attribute returns the first match's attribute as one string, from the allow-list only")
    func attributeFirstMatch() async throws {
        let harness = try await loaded()
        let recipe = pageRecipe(reads: [
            attributeRead("first", "shreddit-post", .attribute, .contentHref),
            attributeRead("value", "shreddit-post", .attribute, .value),
            attributeRead("missing", "shreddit-post", .attribute, .srcset),
            attributeRead("nomatch", "nothing-here", .attribute, .src),
        ])
        let text = try await harness.collect(recipe)
        #expect(try domValue(text, "first") == .string("https://i.redd.it/abc.jpg"))
        #expect(try domValue(text, "value") == .string("v1"))
        #expect(try domValue(text, "missing") == .null)
        #expect(try domValue(text, "nomatch") == .null)
        #expect(try isTruncated(text) == false)
    }

    @Test("width and height are read as attribute text, never as the DOM property")
    func attributeIsNotProperty() async throws {
        let harness = try await loaded()
        let recipe = pageRecipe(reads: [
            attributeRead("w", "#few img", .attribute, .width),
            attributeRead("h", "#few img", .attribute, .height),
            attributeRead("set", "#few img", .attribute, .srcset),
        ])
        let text = try await harness.collect(recipe)
        #expect(try domValue(text, "w") == .string("100%"))
        #expect(try domValue(text, "h") == .string("50"))
        #expect(try domValue(text, "set") == .string("a.jpg 100w, b.jpg 200w"))
    }

    @Test("attributeList returns every match in document order, skipping elements without the attribute")
    func listSkipsMissing() async throws {
        let harness = try await loaded()
        let text = try await harness.collect(pageRecipe(reads: [
            attributeRead("srcs", "#few img", .attributeList, .src),
            attributeRead("widths", "#few img", .attributeList, .width),
        ]))
        #expect(strings(try domValue(text, "srcs")) == ["https://p.example.test/a.jpg", "https://p.example.test/c.jpg"])
        #expect(strings(try domValue(text, "widths")) == ["100%", "640"])
        #expect(try isTruncated(text) == false)
    }

    @Test("no match is an empty array for attributeList, and null for attribute")
    func listNoMatch() async throws {
        let harness = try await loaded()
        let text = try await harness.collect(pageRecipe(reads: [
            attributeRead("none", "nothing-here img", .attributeList, .src),
            attributeRead("noAttribute", "shreddit-post", .attributeList, .srcset),
            attributeRead("one", "nothing-here", .attribute, .src),
        ]))
        #expect(strings(try domValue(text, "none")) == [])
        #expect(strings(try domValue(text, "noAttribute")) == [])
        #expect(try domValue(text, "one") == .null)
    }

    @Test("a list stops at 256 matches, in document order, and says so")
    func listCap() async throws {
        let harness = try await loaded()
        let text = try await harness.collect(pageRecipe(reads: [attributeRead("all", "#gallery img", .attributeList, .src)]))
        let list = try #require(strings(try domValue(text, "all")))
        #expect(list.count == 256)
        #expect(list.first == "https://p.example.test/0.jpg")
        #expect(list.last == "https://p.example.test/255.jpg")
        #expect(list == (0..<256).map { "https://p.example.test/\($0).jpg" })
        #expect(try isTruncated(text) == true)
    }

    @Test("exactly 256 matches is not truncated")
    func listAtCap() async throws {
        let harness = try await loaded()
        let text = try await harness.collect(pageRecipe(reads: [attributeRead("all", "#exact img", .attributeList, .src)]))
        #expect(strings(try domValue(text, "all"))?.count == 256)
        #expect(try isTruncated(text) == false)
    }

    @Test("a hand-written recipe that skips the validator and names a forbidden attribute reads nothing, and no secret escapes")
    func forbiddenNamesReadNothing() async throws {
        let harness = try await loaded()
        for name in forbiddenAttributeNames {
            let literal = String(decoding: try JSONEncoder().encode(name), as: UTF8.self)
            for kind in ["attribute", "attributeList"] {
                let argument = raw("{\"attribute\":\(literal),\"excluding\":[],\"name\":\"r\",\"read\":\"\(kind)\",\"selector\":\"shreddit-post, #gallery img\"}")
                let text = try await harness.collect(argument: argument)
                #expect(try domValue(text, "r") == .null, "\(kind) \(name.debugDescription)")
                for secret in secrets { #expect(!text.contains(secret), "\(secret) via \(name.debugDescription)") }
            }
        }
    }

    @Test("a missing, null or mistyped attribute member reads nothing")
    func badMembersReadNothing() async throws {
        let harness = try await loaded()
        for member in ["", "\"attribute\":null,", "\"attribute\":1,", "\"attribute\":[\"src\"],", "\"attribute\":{\"0\":\"src\"},", "\"attribute\":true,"] {
            for kind in ["attribute", "attributeList"] {
                let argument = raw("{\(member)\"excluding\":[],\"name\":\"r\",\"read\":\"\(kind)\",\"selector\":\"#gallery img\"}")
                let text = try await harness.collect(argument: argument)
                #expect(try domValue(text, "r") == .null, "\(kind) \(member)")
            }
        }
    }

    @Test("an old kind ignores an attribute member: the four old reads behave as they always did")
    func oldKindsIgnoreAttribute() async throws {
        let harness = try await loaded()
        let argument = raw("{\"attribute\":\"onclick\",\"excluding\":[],\"name\":\"r\",\"read\":\"value\",\"selector\":\"shreddit-post\"}")
        let text = try await harness.collect(argument: argument)
        #expect(try domValue(text, "r") == .string("v1"))
        #expect(!text.contains("SECRET_ONCLICK"))
    }

    @Test("a value over the per-item cap is dropped whole and the other items are still read")
    func bigItemDropped() async throws {
        let big = String(repeating: "a", count: 4_200_000)
        let html = "<html><body><i data-x></i><a href=\"https://x.test/1\"></a><a href=\"\(big)\"></a><a href=\"https://x.test/3\"></a></body></html>"
        let harness = try await loaded(html)
        let text = try await harness.collect(pageRecipe(reads: [
            attributeRead("links", "a", .attributeList, .href),
            attributeRead("bigOne", "a:nth-of-type(2)", .attribute, .href),
        ]))
        #expect(strings(try domValue(text, "links")) == ["https://x.test/1", "https://x.test/3"])
        #expect(try domValue(text, "bigOne") == .null)
        #expect(try isTruncated(text) == true)
    }

    @Test("the whole-snapshot cap holds with a big list: the item that would pass it is dropped and nothing after it is read")
    func snapshotCapHolds() async throws {
        let chunk = String(repeating: "b", count: 3_000_000)
        let html = "<html><body><a href=\"\(chunk)\"></a><a href=\"\(chunk)\"></a><a href=\"\(chunk)\"></a><a href=\"https://x.test/4\"></a></body></html>"
        let harness = try await loaded(html)
        let text = try await harness.collect(pageRecipe(reads: [
            attributeRead("links", "a", .attributeList, .href),
            attributeRead("after", "a:nth-of-type(4)", .attribute, .href),
        ]))
        #expect(text.utf8.count <= 8_388_608)
        #expect(strings(try domValue(text, "links"))?.count == 2)
        #expect(try domValue(text, "after") == .null)
        #expect(try isTruncated(text) == true)
    }

    @Test("collecting attributes changes nothing in the page")
    func readOnly() async throws {
        let harness = try await loaded()
        let before = try await harness.evaluate("return document.documentElement.outerHTML + location.href") as? String
        _ = try await harness.collect(pageRecipe(reads: [
            attributeRead("a", "#gallery img", .attributeList, .src), attributeRead("b", "shreddit-post", .attribute, .contentHref),
        ]))
        #expect(try await harness.evaluate("return document.documentElement.outerHTML + location.href") as? String == before)
    }
}
#endif
