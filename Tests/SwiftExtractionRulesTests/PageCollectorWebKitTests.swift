#if canImport(WebKit)
import Foundation
import Testing
import WebKit
@testable import SwiftExtractionRules

/// A web view that loads a platform-neutral page and runs the collector in it. Tests only: the library imports no WebKit.
@MainActor
final class PageHarness: NSObject, WKNavigationDelegate {
    enum HarnessError: Error { case notAString, navigation }

    let webView: WKWebView
    private var continuation: CheckedContinuation<Void, any Error>?

    override init() {
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: WKWebViewConfiguration())
        super.init()
        webView.navigationDelegate = self
    }

    /// Loads `html` as if it were served from `https://example.test` plus `path` (by default `/p/abc/`) and waits until it has finished loading.
    func load(_ html: String, path: String = "/p/abc/") async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: URL(string: "https://example.test" + path))
        }
    }

    /// Runs `body` as the body of an async function in the page's own world and returns its result.
    func evaluate(_ body: String, arguments: [String: Any] = [:]) async throws -> Any? {
        try await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page)
    }

    /// Runs the fixed collector with `recipe` as its one argument and returns the snapshot text.
    func collect(_ recipe: PageRecipe) async throws -> String {
        try await collect(argument: String(decoding: recipe.encoded(), as: UTF8.self))
    }

    /// Runs the fixed collector with `argument` as the recipe text, which need not be valid: this is how a hostile
    /// argument that skipped the validator is tested.
    func collect(argument: String) async throws -> String {
        let result = try await evaluate(PageCollector.script, arguments: [PageCollector.argumentName: argument])
        guard let text = result as? String else { throw HarnessError.notAString }
        return text
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { finish(nil) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        MainActor.assumeIsolated { finish(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        MainActor.assumeIsolated { finish(error) }
    }

    private func finish(_ error: (any Error)?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }
}

/// A snapshot read back into plain values.
struct Snapshot: Equatable {
    var path: String
    var blocks: [String]
    var scripts: [String]
    var dom: [String: String?]
    var truncated: Bool?
    var keys: [String]
}

/// Reads snapshot text with the package's own bounded reader (so every test also proves the snapshot is strict JSON that
/// the reader accepts), under the default limits: the collector's own bounds fit them, with no consumer tuning.
func readSnapshot(_ text: String) throws -> Snapshot {
    let value = try BoundedJSON.read(Data(text.utf8), limits: .standard)
    guard case .object(let members) = value else { throw PageHarness.HarnessError.notAString }
    func strings(_ name: String) -> [String] {
        guard case .array(let items)? = value.member(named: name) else { return [] }
        return items.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    var dom: [String: String?] = [:]
    if case .object(let entries)? = value.member(named: "dom") {
        for entry in entries {
            switch entry.value {
            case .string(let text): dom[entry.name] = .some(text)
            case .null: dom[entry.name] = .some(nil)
            default: break
            }
        }
    }
    var path = ""
    if case .string(let text)? = value.member(named: "path") { path = text }
    var truncated: Bool?
    if case .bool(let flag)? = value.member(named: "truncated") { truncated = flag }
    return Snapshot(path: path, blocks: strings("blocks"), scripts: strings("scripts"), dom: dom, truncated: truncated, keys: members.map(\.name))
}

private let catalogueScript = #"window.__ran = (window.__ran || 0) + 1; var catalogue = "{\"id\":\"x3\",\"url\":\"https://cdn.example.test/3.jpg\"}";"#

private let page = """
<!doctype html><html><head><title>t</title>
<script>window.alert = function () { window.__alerted = true; }; window.__hit = 0;</script>
<script type="application/json" id="a">{"id":"x1","title":"One","url":"https://cdn.example.test/1.jpg"}</script>
<script type="application/json" id="b">{"items":[{"id":"x2","url":"https://cdn.example.test/2.jpg"}]}</script>
<script id="boot">\(catalogueScript)</script>
</head><body>
<div class="Caption"><a class="User" href="/u/jane">jane</a> First line<br>Second line<br><a class="Comments" href="/c">View comments</a></div>
<video src="https://cdn.example.test/v.mp4" poster="https://cdn.example.test/p.jpg" data-secret="s3"></video>
<meta name="description" content="A description">
<input id="field" value="typed">
<p class="m">one</p><p class="m">two</p>
<script type="text/plain" id="hostile">window.__hit = 1; alert(1);</script>
</body></html>
"""

@MainActor
@Suite("PageCollector in WebKit", .serialized)
struct PageCollectorWebKitTests {
    private func loaded(_ html: String = page) async throws -> PageHarness {
        let harness = PageHarness()
        try await harness.load(html)
        return harness
    }

    private func snapshot(_ recipe: PageRecipe, in harness: PageHarness) async throws -> Snapshot {
        try readSnapshot(try await harness.collect(recipe))
    }

    @Test("several JSON blocks come back in document order, grouped by selector order, with the page's path")
    func blocksInOrder() async throws {
        let harness = try await loaded()
        let result = try await snapshot(pageRecipe(blocks: ["script#b", "script[type=\"application/json\"]"]), in: harness)
        let a = #"{"id":"x1","title":"One","url":"https://cdn.example.test/1.jpg"}"#
        let b = #"{"items":[{"id":"x2","url":"https://cdn.example.test/2.jpg"}]}"#
        #expect(result.blocks == [b, a, b])
        #expect(result.scripts == [])
        #expect(result.dom == [:])
        #expect(result.path == "/p/abc/")
        #expect(result.truncated == nil)
        #expect(result.keys == ["path", "blocks", "scripts", "dom"])
    }

    @Test("a script's text is returned raw and is not run by being read")
    func scriptTextRaw() async throws {
        let harness = try await loaded()
        let result = try await snapshot(pageRecipe(scripts: ["script#boot", "script#hostile"]), in: harness)
        #expect(result.scripts == [catalogueScript, "window.__hit = 1; alert(1);"])
        #expect(try await harness.evaluate("return window.__ran") as? Int == 1)   // the page ran its own script once, on load
        #expect(try await harness.evaluate("return window.__hit") as? Int == 0)
        #expect(try await harness.evaluate("return window.__alerted === undefined") as? Bool == true)
    }

    @Test("textWithLineBreaks turns each br into a newline and removes the exclusions from a clone")
    func captionRead() async throws {
        let harness = try await loaded()
        let recipe = pageRecipe(reads: [
            domRead("caption", ".Caption", .textWithLineBreaks, excluding: [".User", ".Comments"]),
            domRead("plain", ".Caption", .text, excluding: [".User", ".Comments"]),
            domRead("everything", ".Caption", .text),
            domRead("breaks", ".Caption", .textWithLineBreaks),
        ])
        let result = try await snapshot(recipe, in: harness)
        #expect(result.dom["caption"] == .some(" First line\nSecond line\n"))
        #expect(result.dom["plain"] == .some(" First lineSecond line"))
        #expect(result.dom["everything"] == .some("jane First lineSecond lineView comments"))
        #expect(result.dom["breaks"] == .some("jane First line\nSecond line\nView comments"))
    }

    @Test("the exclusions act on a clone: the live page is unchanged and a second collection gives the same answer")
    func exclusionsLeaveThePageAlone() async throws {
        let harness = try await loaded()
        let before = try await harness.evaluate("return document.documentElement.outerHTML") as? String
        let recipe = pageRecipe(reads: [domRead("caption", ".Caption", .textWithLineBreaks, excluding: [".User", ".Comments"])])
        let first = try await harness.collect(recipe)
        #expect(try await harness.evaluate("return document.querySelectorAll('.Caption .User, .Caption .Comments, .Caption br').length") as? Int == 4)
        #expect(try await harness.evaluate("return document.documentElement.outerHTML") as? String == before)
        let second = try await harness.collect(recipe)
        #expect(first == second)
    }

    @Test("collecting changes nothing in the page: no write, no navigation")
    func readOnly() async throws {
        let harness = try await loaded()
        let before = try await harness.evaluate("return document.documentElement.outerHTML + location.href") as? String
        _ = try await snapshot(pageRecipe(
            blocks: ["script"], scripts: ["script"],
            reads: [domRead("a", ".Caption", .textWithLineBreaks, excluding: ["a"]), domRead("b", "video", .src)]
        ), in: harness)
        #expect(try await harness.evaluate("return document.documentElement.outerHTML + location.href") as? String == before)
    }

    @Test("attributes on the allow-list are read; a missing element or attribute is null, and the name is still present")
    func attributesAndMissing() async throws {
        let harness = try await loaded()
        let recipe = pageRecipe(reads: [
            domRead("video", "video", .src),
            domRead("meta", "meta[name=\"description\"]", .content),
            domRead("field", "#field", .value),
            domRead("link", "a.User", .href),
            domRead("noElement", "section.nothing", .text),
            domRead("noAttribute", "video", .href),
            domRead("noElementAttribute", "section.nothing", .src),
        ])
        let result = try await snapshot(recipe, in: harness)
        #expect(result.dom == [
            "video": .some("https://cdn.example.test/v.mp4"), "meta": .some("A description"), "field": .some("typed"),
            "link": .some("/u/jane"), "noElement": nil, "noAttribute": nil, "noElementAttribute": nil,
        ])
    }

    @Test("the first match is the one read")
    func firstMatch() async throws {
        let harness = try await loaded()
        let result = try await snapshot(pageRecipe(reads: [domRead("m", "p.m", .text)]), in: harness)
        #expect(result.dom == ["m": .some("one")])
    }

    @Test("an argument that skipped the validator is harmless: a hostile selector yields an empty result, never code")
    func hostileSelectorsAreHarmless() async throws {
        let harness = try await loaded()
        let hostile = ["'); alert(1);//", "a)", "(", "\"; window.__hit = 2; \"", "}); window.__hit = 3; ({", "a\\", "<script>", "]]]]", ":::", "\\0"]
        for selector in hostile {
            let recipe = pageRecipe(blocks: [selector], scripts: [selector], reads: [domRead("r", selector, .text, excluding: [selector])])
            let result = try await snapshot(recipe, in: harness)
            #expect(result.blocks == [] && result.scripts == [], "\(selector)")
            #expect(result.dom == ["r": nil], "\(selector)")
        }
        // The browser's grammar repairs a selector that is cut off (an unclosed bracket or parenthesis is closed at the end), so
        // such a selector is not an error to it; it is still only a selector. The validator refuses them, and nothing runs.
        for selector in ["a[href", "[", "p:nth-child(", "a:has("] {
            _ = try await snapshot(pageRecipe(blocks: [selector], reads: [domRead("r", selector, .text, excluding: [selector])]), in: harness)
        }
        // A megabyte selector is refused by the script itself, without being handed to the selector engine.
        let huge = String(repeating: "a", count: 1_048_576)
        let result = try await snapshot(pageRecipe(blocks: [huge], reads: [domRead("r", huge, .text)]), in: harness)
        #expect(result.blocks == [] && result.dom == ["r": nil])
        #expect(try await harness.evaluate("return window.__hit") as? Int == 0)
        #expect(try await harness.evaluate("return window.__alerted === undefined") as? Bool == true)
    }

    @Test("an argument that is not a recipe, or has the wrong types, gives an empty snapshot and never throws")
    func garbageArguments() async throws {
        let harness = try await loaded()
        for argument in ["", "null", "[]", "42", "\"s\"", "{", "{\"jsonBlocks\":5}", "{\"jsonBlocks\":[1,null,{}],\"scriptTexts\":\"x\",\"reads\":[null,1,\"a\",{}]}"] {
            let result = try readSnapshot(try await harness.collect(argument: argument))
            #expect(result.blocks == [] && result.scripts == [] && result.dom == [:] && result.path == "/p/abc/", "\(argument)")
        }
    }

    @Test("a read with the wrong types is performed as null, not trusted")
    func wrongTypedRead() async throws {
        let harness = try await loaded()
        let result = try readSnapshot(try await harness.collect(argument: "{\"reads\":[{\"name\":\"a\",\"selector\":5,\"read\":\"text\",\"excluding\":7}]}"))
        #expect(result.dom == ["a": nil])
    }

    @Test("only the four allow-listed attributes and the two text reads are performed, whatever the argument asks for")
    func readKindsAreClosed() async throws {
        let harness = try await loaded()
        func raw(_ kind: String, name: String = "r") -> String {
            "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[{\"name\":\"\(name)\",\"selector\":\"video\",\"read\":\"\(kind)\",\"excluding\":[]}]}"
        }
        for kind in ["data-secret", "poster", "innerHTML", "outerHTML", "onclick", "id", "class", "style", "textContent", "constructor", "__proto__", ""] {
            let result = try readSnapshot(try await harness.collect(argument: raw(kind)))
            #expect(result.dom == ["r": nil], "\(kind)")
        }
        // A read whose name is not an identifier is not performed.
        for name in ["__proto__", "a b", "1a", "", "a-b", String(repeating: "a", count: 33)] {
            let result = try readSnapshot(try await harness.collect(argument: raw("src", name: name)))
            #expect(result.dom == [:], "\(name)")
        }
    }

    @Test("lists longer than 16, or exclusions longer than 4, are cut, not trusted")
    func listsAreCut() async throws {
        let harness = try await loaded()
        let selectors = Array(repeating: "script#a", count: 20).map { "\"\($0)\"" }.joined(separator: ",")
        let result = try readSnapshot(try await harness.collect(argument: "{\"jsonBlocks\":[\(selectors)],\"scriptTexts\":[],\"reads\":[]}"))
        #expect(result.blocks.count == 16)
        let reads = (0..<20).map { "{\"name\":\"r\($0)\",\"selector\":\"video\",\"read\":\"src\",\"excluding\":[]}" }.joined(separator: ",")
        let many = try readSnapshot(try await harness.collect(argument: "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[\(reads)]}"))
        #expect(many.dom.count == 16)
    }

    @Test("at most 256 matches are returned for a selector, and the snapshot says it was cut")
    func matchCap() async throws {
        let harness = try await loaded()
        _ = try await harness.evaluate("for (let i = 0; i < 300; i++) { const e = document.createElement('i'); e.className = 'many'; e.textContent = 'n' + i; document.body.appendChild(e); }")
        let result = try await snapshot(pageRecipe(blocks: ["i.many"]), in: harness)
        #expect(result.blocks.count == 256)
        #expect(result.blocks.first == "n0" && result.blocks.last == "n255")
        #expect(result.truncated == true)
        // Exactly 256 is not truncated.
        _ = try await harness.evaluate("document.querySelectorAll('i.many').forEach((e, i) => { if (i >= 256) e.remove(); })")
        let exact = try await snapshot(pageRecipe(blocks: ["i.many"]), in: harness)
        #expect(exact.blocks.count == 256 && exact.truncated == nil)
    }

    @Test("a string of 4 MiB, counted as the JSON text that carries it, is the most one item may be")
    func stringCap() async throws {
        let harness = try await loaded()
        let cap = 4 * 1_048_576
        // 'x' repeated n times serialises to n + 2 bytes: n = cap - 2 fits, n = cap - 1 does not.
        _ = try await harness.evaluate("const a = document.createElement('i'); a.id = 'fits'; a.textContent = 'x'.repeat(n); document.body.appendChild(a);", arguments: ["n": cap - 2])
        _ = try await harness.evaluate("const a = document.createElement('i'); a.id = 'over'; a.textContent = 'x'.repeat(n); document.body.appendChild(a);", arguments: ["n": cap - 1])
        let fits = try await snapshot(pageRecipe(blocks: ["i#fits"]), in: harness)
        #expect(fits.blocks.map(\.utf8.count) == [cap - 2] && fits.truncated == nil)
        let over = try await snapshot(pageRecipe(blocks: ["i#over", "p.m"], reads: [domRead("big", "i#over", .text), domRead("small", "p.m", .text)]), in: harness)
        #expect(over.blocks == ["one", "two"])   // the oversized item is dropped whole, the rest are kept
        #expect(over.dom == ["big": nil, "small": .some("one")])
        #expect(over.truncated == true)
    }

    @Test("the total is capped at 8 MiB of snapshot text: an item that would pass it is dropped whole, and so is everything after")
    func totalCap() async throws {
        let harness = try await loaded()
        let three = 3 * 1_048_576
        _ = try await harness.evaluate("for (let i = 0; i < 4; i++) { const e = document.createElement('i'); e.className = 'chunk'; e.textContent = String(i).repeat(n); document.body.appendChild(e); }", arguments: ["n": three])
        let text = try await harness.collect(pageRecipe(blocks: ["i.chunk"], scripts: ["script#boot"], reads: [domRead("v", "video", .src)]))
        #expect(text.utf8.count <= 8 * 1_048_576)
        let result = try readSnapshot(text)
        #expect(result.blocks.count == 2)
        #expect(result.blocks.map(\.utf8.count) == [three, three])
        #expect(result.blocks[0].hasPrefix("0") && result.blocks[1].hasPrefix("1"))
        #expect(result.scripts == [] && result.dom == ["v": nil])
        #expect(result.truncated == true)
    }

    @Test("text that is not well formed (a lone surrogate) is repaired, so the snapshot is always valid for the strict reader")
    func loneSurrogate() async throws {
        let harness = try await loaded()
        _ = try await harness.evaluate("const e = document.createElement('i'); e.id = 'bad'; e.appendChild(document.createTextNode('a' + String.fromCharCode(0xD800) + 'b' + String.fromCharCode(0xDC00) + 'c' + String.fromCodePoint(0x1F600))); document.body.appendChild(e);")
        let result = try await snapshot(pageRecipe(blocks: ["i#bad"]), in: harness)
        #expect(result.blocks == ["a\u{FFFD}b\u{FFFD}c\u{1F600}"])
    }

    @Test("end to end: a page, the collector, the snapshot, a program, a record")
    func endToEnd() async throws {
        let harness = try await loaded()
        let recipe = pageRecipe(
            blocks: ["script[type=\"application/json\"]"],
            scripts: ["script#boot"],
            reads: [domRead("caption", ".Caption", .textWithLineBreaks, excluding: [".User", ".Comments"]), domRead("video", "video", .src)]
        )
        try RecipeValidator.validate(recipe)
        let snapshotText = try await harness.collect(recipe)

        func member(_ of: String, _ name: String) -> String { "{\"member\":{\"of\":\(of),\"name\":\"\(name)\"}}" }
        func wrap(_ operatorName: String, _ of: String) -> String { "{\"\(operatorName)\":{\"of\":\(of)}}" }
        let input = "{\"input\":{}}"
        let entry = "{\"ref\":\"entry\"}"
        let blocks = wrap("parseJSON", wrap("elements", member(input, "blocks")))
        let search = "{\"find\":{\"in\":\(blocks),\"where\":{\"equals\":{\"member\":\"id\",\"to\":{\"param\":\"code\"}}},\"maxDepth\":12}}"
        let dom = { (name: String) in member(member(input, "dom"), name) }
        let fields = [
            "\"title\":" + wrap("optional", wrap("asString", member(entry, "title"))),
            "\"url\":{\"required\":{\"label\":\"address\",\"of\":{\"asURL\":{\"label\":\"address\",\"of\":\(member(entry, "url"))}}}}",
            "\"caption\":" + wrap("optional", wrap("asString", wrap("trimmed", dom("caption")))),
            "\"video\":" + wrap("optional", wrap("asString", dom("video"))),
        ].joined(separator: ",")
        let output = "{\"let\":{\"name\":\"entry\",\"value\":\(wrap("first", search)),\"in\":{\"record\":{\(fields)}}}}"
        let programText = programText(output, parameters: ["code"])
        let schema = Schema.record(["title": .optional(.string), "url": .url, "caption": .optional(.string), "video": .optional(.string)])
        let extractor = try Extractor(try Program(parsing: Data(programText.utf8)), schema: schema)
        let record = try extractor.run(Data(snapshotText.utf8), parameters: ["code": "x1"])
        #expect(record == .record([
            "title": .string("One"),
            "url": .url(try #require(URL(string: "https://cdn.example.test/1.jpg"))),
            "caption": .string("First line\nSecond line"),
            "video": .string("https://cdn.example.test/v.mp4"),
        ]))
        // The same page and program for another entry: the one in the second block.
        let other = try extractor.run(Data(snapshotText.utf8), parameters: ["code": "x2"])
        guard case .record(let fields) = other else { Issue.record("not a record"); return }
        #expect(fields["url"] == .url(try #require(URL(string: "https://cdn.example.test/2.jpg"))))
        #expect(fields["title"] == nil)
        // An entry the page does not carry is a named failure, not a crash.
        #expect(throws: ExtractionFailure.missing(label: "address")) { try extractor.run(Data(snapshotText.utf8), parameters: ["code": "none"]) }
    }
}
#endif
