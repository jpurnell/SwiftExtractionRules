#if canImport(WebKit)
import Foundation
import Testing
import WebKit
@testable import SwiftExtractionRules

private let jsonBlock = #"script[type="application/json"]"#
private let codeSubstring = #""code":"{code}""#

/// A page with a shell and nothing else.
private let shellPage = """
<!doctype html><html><head><title>t</title></head><body><p id="shell">shell</p><p id="who">Posted by Jane_01</p></body></html>
"""

/// A page whose JSON block, holding `code`, is added when the test calls `window.__hydrate()`, not by a timer.
private func hydratingPage(code: String = "abc") -> String {
    """
    <!doctype html><html><head><title>t</title></head><body><p id="shell">shell</p>
    <script>
    window.__hydrate = function () {
      var s = document.createElement('script');
      s.type = 'application/json'; s.textContent = '{"code":"\(code)","title":"Late"}';
      document.body.appendChild(s);
    };
    </script></body></html>
    """
}

private let jsonPage = """
<!doctype html><html><head><title>t</title></head><body>
<script type="application/json">{"code":"abc","title":"Here"}</script></body></html>
"""

/// The recipe of the login problem: ready on the login path, or when the JSON block carries the code.
private let loginOrJSON = pageRecipe(anyOf: [pathCondition("/accounts/login"), readyCondition(jsonBlock, contains: codeSubstring)])

/// Counts every `querySelectorAll` (on documents and elements) and every clone, in the page.
private let countQueries = """
window.__selectors = []; window.__clones = 0;
const docQuery = Document.prototype.querySelectorAll;
Document.prototype.querySelectorAll = function (selector) { window.__selectors.push(String(selector)); return docQuery.call(this, selector); };
const elementQuery = Element.prototype.querySelectorAll;
Element.prototype.querySelectorAll = function (selector) { window.__selectors.push(String(selector)); return elementQuery.call(this, selector); };
const clone = Node.prototype.cloneNode;
Node.prototype.cloneNode = function (deep) { window.__clones += 1; return clone.call(this, deep); };
"""

extension PageHarness {
    /// Whether the collector gave a snapshot (it begins with the `path` member) rather than `null`.
    func isReady(_ recipe: PageRecipe, parameters: [String: String] = [:]) async throws -> Bool {
        try await collectOnce(recipe, parameters: parameters)?.hasPrefix(#"{"path":"#) == true
    }

    /// As ``isReady(_:parameters:)``, for raw argument text.
    func isReadyRaw(recipe: String, parameters: String? = nil) async throws -> Bool {
        try await collectRaw(recipe: recipe, parameters: parameters)?.hasPrefix(#"{"path":"#) == true
    }
}

@MainActor
@Suite("PageCollector any-of readiness in WebKit", .serialized)
struct PageCollectorAnyOfWebKitTests {
    private func loaded(_ html: String, path: String = "/p/abc/") async throws -> PageHarness {
        let harness = PageHarness()
        try await harness.load(html, path: path)
        return harness
    }

    private func queries(_ harness: PageHarness) async throws -> [String] {
        let text = try #require(try await harness.evaluate("return JSON.stringify(window.__selectors)") as? String)
        let value = try BoundedJSON.read(Data(text.utf8), limits: .standard)
        guard case .array(let items) = value else { return [] }
        return items.compactMap { if case .string(let selector) = $0 { selector } else { nil } }
    }

    // MARK: (a) the path

    @Test("a login-like path is ready at once, with no JSON block, and the snapshot's path is that path")
    func loginPathReady() async throws {
        let harness = try await loaded(shellPage, path: "/accounts/login/")
        let text = try #require(try await harness.collectOnce(loginOrJSON, parameters: ["code": "abc"]))
        #expect(try readSnapshot(text).path == "/accounts/login/")
        // The same recipe with no parameters is just as ready: a path condition needs none.
        #expect(try await harness.collectOnce(loginOrJSON) == text)
    }

    @Test("the same recipe on another path with no JSON block is not ready, and with the JSON block it is")
    func otherPathNotReady() async throws {
        let bare = try await loaded(shellPage, path: "/p/abc/")
        #expect(try await bare.collectOnce(loginOrJSON, parameters: ["code": "abc"]) == nil)
        // Controls: the JSON block with the right code is ready there, with the wrong code it is not.
        let withJSON = try await loaded(jsonPage, path: "/p/abc/")
        #expect(try readSnapshot(try #require(try await withJSON.collectOnce(loginOrJSON, parameters: ["code": "abc"]))).path == "/p/abc/")
        #expect(try await withJSON.collectOnce(loginOrJSON, parameters: ["code": "zzz"]) == nil)
    }

    @Test("the path match is a case-sensitive prefix: a longer path matches, a shorter one, another case and an inner match do not")
    func pathIsAPrefix() async throws {
        let recipe = pageRecipe(ready: pathCondition("/accounts/login"))
        for (path, expected) in [
            ("/accounts/login", true), ("/accounts/login/", true), ("/accounts/loginx", true), ("/accounts/login/next/", true),
            ("/account", false), ("/accounts/logi", false), ("/accounts/", false), ("/Accounts/login/", false), ("/accounts/LOGIN/", false),
            ("/x/accounts/login", false), ("/p/abc/", false),
        ] {
            let harness = try await loaded(shellPage, path: path)
            let text = try await harness.collectOnce(recipe)
            #expect((text?.hasPrefix(#"{"path":"#) == true) == expected, "\(path)")
            if expected { #expect(try readSnapshot(try #require(text)).path == path) }
        }
        // The prefix "/" is every path.
        #expect(try await loaded(shellPage, path: "/anything").isReady(pageRecipe(ready: pathCondition("/"))))
    }

    @Test("a path condition reads no DOM: zero querySelectorAll calls, ready or not")
    func pathReadsNoDOM() async throws {
        let harness = try await loaded(shellPage, path: "/accounts/login/")
        _ = try await harness.evaluate(countQueries)
        #expect(try await harness.isReady(pageRecipe(ready: pathCondition("/accounts/login"))))
        #expect(try await harness.collectOnce(pageRecipe(ready: pathCondition("/elsewhere"))) == nil)
        #expect(try await harness.isReady(pageRecipe(anyOf: [pathCondition("/elsewhere"), pathCondition("/nowhere"), pathCondition("/accounts")])))
        #expect(try await queries(harness) == [])
        // Control: a selector condition does query.
        #expect(try await harness.isReady(pageRecipe(ready: readyCondition("#shell"))))
        #expect(try await queries(harness) == ["#shell"])
    }

    @Test("a path condition that holds ends the evaluation: no selector after it is queried")
    func pathShortCircuits() async throws {
        let harness = try await loaded(shellPage, path: "/accounts/login/")
        _ = try await harness.evaluate(countQueries)
        #expect(try await harness.isReady(pageRecipe(anyOf: [pathCondition("/accounts/login"), readyCondition("#shell")])))
        #expect(try await queries(harness) == [])
        // Control: in the other order the selector runs first, and is enough on its own.
        #expect(try await harness.isReady(pageRecipe(anyOf: [readyCondition("#shell"), pathCondition("/accounts/login")])))
        #expect(try await queries(harness) == ["#shell"])
    }

    @Test("hostile or odd values of pathPrefix, from an argument that skipped the validator, never hold")
    func hostilePathPrefix() async throws {
        let harness = try await loaded(shellPage, path: "/accounts/login/")
        let bad = [
            #"{"pathPrefix":""}"#, #"{"pathPrefix":"accounts"}"#, #"{"pathPrefix":5}"#, #"{"pathPrefix":null}"#, #"{"pathPrefix":["/accounts"]}"#,
            ##"{"pathPrefix":"/accounts{x}"}"##, ##"{"pathPrefix":"/acc ounts"}"##, ##"{"pathPrefix":"/accounts\n"}"##, ##"{"pathPrefix":"/accounts","selector":"#shell"}"##,
            #"{"pathPrefix":"/accounts","contains":"x"}"#, #"{"pathPrefix":"/accounts","contains":null}"#, #"{"pathPrefix":"/accounts","selector":5}"#,
            "{\"pathPrefix\":\"/" + String(repeating: "a", count: 128) + "\"}",
        ]
        for condition in bad {
            #expect(try await harness.collectRaw(recipe: "{\"ready\":[\(condition)]}") == nil, "\(condition.prefix(50))")
        }
        // Controls: the shapes the validator accepts hold, at 128 characters too.
        #expect(try await harness.isReadyRaw(recipe: #"{"ready":[{"pathPrefix":"/accounts"}]}"#))
        #expect(try await harness.collectRaw(recipe: #"{"ready":[{"pathPrefix":"/a_b-c.d~e/accounts"}]}"#) == nil)
        #expect(try await loaded(shellPage, path: "/" + String(repeating: "a", count: 140)).isReadyRaw(
            recipe: "{\"ready\":[{\"pathPrefix\":\"/" + String(repeating: "a", count: 127) + "\"}]}"))
    }

    // MARK: (b) the video-only page

    @Test("a video element makes the page ready as soon as it exists, with no JSON block, and not before")
    func videoOnly() async throws {
        let recipe = pageRecipe(anyOf: [readyCondition(jsonBlock, contains: codeSubstring), readyCondition("video")])
        let harness = try await loaded(shellPage)
        #expect(try await harness.collectOnce(recipe, parameters: ["code": "abc"]) == nil)
        _ = try await harness.evaluate("document.body.appendChild(document.createElement('video'));")
        let text = try #require(try await harness.collectOnce(recipe, parameters: ["code": "abc"]))
        #expect(try readSnapshot(text).path == "/p/abc/")
        // Control: the JSON condition alone never holds on this page, however many times it is asked.
        let jsonOnly = pageRecipe(ready: readyCondition(jsonBlock, contains: codeSubstring))
        #expect(try await harness.collectOnce(jsonOnly, parameters: ["code": "abc"]) == nil)
        #expect(try await harness.poll(jsonOnly, parameters: ["code": "abc"], maxCalls: 4).snapshot == nil)
    }

    // MARK: (c) late hydration through the list

    @Test("late hydration through the list: null on the first call, the snapshot on a later one")
    func lateHydration() async throws {
        let recipe = pageRecipe(blocks: [jsonBlock], anyOf: [pathCondition("/accounts/login"), readyCondition(jsonBlock, contains: codeSubstring)])
        let harness = try await loaded(hydratingPage())
        #expect(try await harness.collectOnce(recipe, parameters: ["code": "abc"]) == nil)
        let polled = try await harness.poll(recipe, parameters: ["code": "abc"], hydrateAfterCalls: 3)
        #expect(polled.calls == 4)
        let result = try readSnapshot(try #require(polled.snapshot))
        #expect(result.blocks == [#"{"code":"abc","title":"Late"}"#])
        #expect(result.path == "/p/abc/")
        // Control: a page that never gets that code is never ready.
        let other = try await loaded(hydratingPage(code: "other"))
        try await other.hydrate()
        #expect(try await other.poll(recipe, parameters: ["code": "abc"], maxCalls: 5).snapshot == nil)
    }

    // MARK: (d) any-of semantics

    @Test("any one true condition makes the page ready wherever it is in the list, and all false is not ready")
    func anyOfSemantics() async throws {
        let harness = try await loaded(shellPage)
        let never = readyCondition("section.nothing")
        let alsoNever = readyCondition("#shell", contains: "absent")
        let pathNever = pathCondition("/elsewhere")
        let yes = readyCondition("#who", contains: "Jane")
        let falses = [never, alsoNever, pathNever]
        #expect(try await harness.collectOnce(pageRecipe(anyOf: falses)) == nil)
        for position in 0...falses.count {
            var list = falses
            list.insert(yes, at: position)
            #expect(try await harness.isReady(pageRecipe(anyOf: list)), "position \(position)")
        }
        // A true path condition anywhere is enough as well.
        for position in 0...falses.count {
            var list = falses
            list.insert(pathCondition("/p/"), at: position)
            #expect(try await harness.isReady(pageRecipe(anyOf: list)), "path at \(position)")
        }
        // The one condition alone, as ever.
        #expect(try await harness.isReady(pageRecipe(anyOf: [yes])))
        #expect(try await harness.collectOnce(pageRecipe(anyOf: [never])) == nil)
    }

    @Test("order changes the work done and not the outcome: the evaluation stops at the first condition that holds")
    func shortCircuit() async throws {
        let harness = try await loaded(shellPage)
        _ = try await harness.evaluate(countQueries)
        let first = readyCondition("#shell"), second = readyCondition("#who"), third = readyCondition("p")
        let nothing = readyCondition("section.nothing"), absent = readyCondition("#shell", contains: "absent")
        func run(_ list: [ReadyCondition]) async throws -> (ready: Bool, queries: [String]) {
            _ = try await harness.evaluate("window.__selectors = [];")
            let text = try await harness.collectOnce(pageRecipe(anyOf: list))
            return (text?.hasPrefix(#"{"path":"#) == true, try await queries(harness))
        }
        var result = try await run([first, second, third])
        #expect(result.ready && result.queries == ["#shell"])
        result = try await run([nothing, second, third])
        #expect(result.ready && result.queries == ["section.nothing", "#who"])
        result = try await run([nothing, absent, third])
        #expect(result.ready && result.queries == ["section.nothing", "#shell", "p"])
        result = try await run([nothing, absent, readyCondition("section.also")])
        #expect(!result.ready && result.queries == ["section.nothing", "#shell", "section.also"])
        // The same set in the reverse order: the same outcome, a different amount of work.
        result = try await run([third, absent, nothing])
        #expect(result.ready && result.queries == ["p"])
    }

    @Test("a condition that cannot be evaluated does not hold, never throws, and does not stop a later one")
    func unevaluableConditions() async throws {
        let harness = try await loaded(shellPage)
        let good = ##"{"selector":"#who","contains":"Jane"}"##
        let unevaluable = [
            #"{"selector":"a)"}"#, #"{"selector":"("}"#, #"{"selector":"'); window.__hit = 1; //"}"#, #"{"selector":""}"#,
            "{\"selector\":\"" + String(repeating: "a", count: 4_096) + "\"}", #"{"selector":5}"#, #"{"selector":null}"#, #"{"selector":["p"]}"#,
            #"{"selector":"p","contains":5}"#, #"{"selector":"p","contains":""}"#, #"{"selector":"p","contains":"{missing}"}"#,
            "{\"selector\":\"p\",\"contains\":\"" + String(repeating: "a", count: 129) + "\"}",
            #"{"selector":"p","pathPrefix":"/p/"}"#, #"{"pathPrefix":"x"}"#, #"{"contains":"x"}"#, "{}", "[]", "null", "5", #""p""#, "true",
        ]
        for condition in unevaluable {
            // On its own it does not hold: the page is not ready.
            #expect(try await harness.collectRaw(recipe: "{\"ready\":[\(condition)]}") == nil, "alone: \(condition.prefix(40))")
            // Before a good one, and after one, the good one decides.
            #expect(try await harness.isReadyRaw(recipe: "{\"ready\":[\(condition),\(good)]}"), "before: \(condition.prefix(40))")
            #expect(try await harness.isReadyRaw(recipe: "{\"ready\":[\(good),\(condition)]}"), "after: \(condition.prefix(40))")
            // Several of them together are still not ready.
            #expect(try await harness.collectRaw(recipe: "{\"ready\":[\(condition),\(condition)]}") == nil, "twice: \(condition.prefix(40))")
        }
        #expect(try await harness.evaluate("return window.__hit === undefined") as? Bool == true)
    }

    @Test("a condition that needs a parameter is not ready without it, and a path or another condition still decides")
    func parametersAndOtherConditions() async throws {
        let harness = try await loaded(shellPage, path: "/accounts/login/")
        let needs = readyCondition("#who", contains: "by {user}")
        #expect(try await harness.collectOnce(pageRecipe(anyOf: [needs])) == nil)
        #expect(try await harness.isReady(pageRecipe(anyOf: [needs]), parameters: ["user": "Jane_01"]))
        #expect(try await harness.isReady(pageRecipe(anyOf: [needs, pathCondition("/accounts/login")])))
        #expect(try await harness.isReady(pageRecipe(anyOf: [needs, readyCondition("#shell")])))
        // A parameter over 256 characters stops the selector conditions, which read it, and not the path condition, which does not.
        let long = ["v": String(repeating: "a", count: 257)]
        #expect(try await harness.collectOnce(pageRecipe(anyOf: [readyCondition("#shell")]), parameters: long) == nil)
        #expect(try await harness.isReady(pageRecipe(anyOf: [readyCondition("#shell"), pathCondition("/accounts")]), parameters: long))
        #expect(try await harness.isReady(pageRecipe(anyOf: [readyCondition("#shell")]), parameters: ["v": String(repeating: "a", count: 256)]))
    }

    @Test("the script looks at no more than the first eight conditions, as the validator allows no more")
    func eightConditions() async throws {
        let harness = try await loaded(shellPage)
        let never = ##"{"selector":"section.nothing"}"##, yes = ##"{"selector":"#shell"}"##
        #expect(try await harness.isReadyRaw(recipe: "{\"ready\":[" + Array(repeating: never, count: 7).joined(separator: ",") + ",\(yes)]}"))
        #expect(try await harness.collectRaw(recipe: "{\"ready\":[" + Array(repeating: never, count: 8).joined(separator: ",") + ",\(yes)]}") == nil)
    }

    @Test("an empty list, and a ready that is not a list, are not ready; the old object form is not read as one condition")
    func notAList() async throws {
        let harness = try await loaded(shellPage)
        for ready in ["[]", ##"{"selector":"#shell"}"##, ##"{"pathPrefix":"/p/"}"##, "null", "5", ##""#shell""##, "true"] {
            #expect(try await harness.collectRaw(recipe: "{\"ready\":\(ready)}") == nil, "\(ready)")
        }
        // Control: the list form of the same, and no ready at all.
        #expect(try await harness.isReadyRaw(recipe: ##"{"ready":[{"selector":"#shell"}]}"##))
        #expect(try await harness.isReadyRaw(recipe: "{}"))
    }

    // MARK: (e) cost of not being ready

    @Test("a page with 3,000 matching elements that is not ready queries only the readiness selectors and clones nothing")
    func notReadyCost() async throws {
        let harness = try await loaded(shellPage)
        _ = try await harness.evaluate("for (let i = 0; i < 3000; i++) { const e = document.createElement('i'); e.className = 'many'; e.textContent = 'row' + i; document.body.appendChild(e); }")
        _ = try await harness.evaluate(countQueries)
        let wanted = pageRecipe(
            blocks: ["i.many"], scripts: ["i.many"],
            reads: [domRead("caption", "#who", .textWithLineBreaks, excluding: ["b"]), domRead("n", "i.many", .text)],
            anyOf: [pathCondition("/elsewhere"), readyCondition("i.many", contains: "absent-text"), readyCondition("section.nothing")]
        )
        #expect(try await harness.collectOnce(wanted) == nil)
        #expect(try await queries(harness) == ["i.many", "section.nothing"])
        #expect(try await harness.evaluate("return window.__clones") as? Int == 0)
        // Control: the same recipe made ready by its third condition queries everything, clones, and reports the cut.
        _ = try await harness.evaluate("window.__selectors = [];")
        let ready = pageRecipe(
            blocks: wanted.jsonBlocks, scripts: wanted.scriptTexts, reads: wanted.reads,
            anyOf: [pathCondition("/elsewhere"), readyCondition("i.many", contains: "absent-text"), readyCondition("i.many", contains: "row5")]
        )
        let result = try readSnapshot(try #require(try await harness.collectOnce(ready)))
        #expect(result.truncated == true && result.blocks.count == 256)
        #expect(try await harness.evaluate("return window.__clones") as? Int == 1)
        #expect(try await queries(harness).count > 4)
    }

    // MARK: (h) end to end

    @Test("end to end: a login-path page, a late-hydration page and a video-only page, through collector, snapshot, program and record")
    func endToEnd() async throws {
        let recipe = pageRecipe(
            blocks: [jsonBlock],
            anyOf: [pathCondition("/accounts/login"), readyCondition(jsonBlock, contains: codeSubstring), readyCondition("video")]
        )
        try RecipeValidator.validate(recipe)
        let parameters = ["code": "abc"]

        func member(_ of: String, _ name: String) -> String { "{\"member\":{\"of\":\(of),\"name\":\"\(name)\"}}" }
        func wrap(_ operatorName: String, _ of: String) -> String { "{\"\(operatorName)\":{\"of\":\(of)}}" }
        let input = "{\"input\":{}}"
        let blocks = wrap("parseJSON", wrap("elements", member(input, "blocks")))
        let fields = [
            "\"path\":" + wrap("optional", wrap("asString", member(input, "path"))),
            "\"title\":" + wrap("optional", wrap("asString", member(wrap("first", blocks), "title"))),
        ].joined(separator: ",")
        let schema = Schema.record(["path": .optional(.string), "title": .optional(.string)])
        let extractor = try Extractor(try Program(parsing: Data(programText("{\"record\":{\(fields)}}").utf8)), schema: schema)
        func record(_ polled: String?) throws -> ExtractedValue {
            try extractor.run(Data(try #require(polled).utf8), parameters: [:])
        }

        // 1. A login page: ready at once from its path, with no JSON block on it.
        let login = try await loaded(shellPage, path: "/accounts/login/")
        let loginPoll = try await login.poll(recipe, parameters: parameters)
        #expect(loginPoll.calls == 1)
        #expect(try record(loginPoll.snapshot) == .record(["path": .string("/accounts/login/")]))

        // 2. A page that fills itself in: not ready first, then ready with the block.
        let late = try await loaded(hydratingPage())
        #expect(try await late.collectOnce(recipe, parameters: parameters) == nil)
        let latePoll = try await late.poll(recipe, parameters: parameters, hydrateAfterCalls: 2)
        #expect(latePoll.calls == 3)
        #expect(try record(latePoll.snapshot) == .record(["path": .string("/p/abc/"), "title": .string("Late")]))

        // 3. A page that offers only a video: ready as soon as it is there, with no block to read.
        let video = try await loaded("<!doctype html><html><body><video id=\"clip\"></video></body></html>", path: "/embed/abc/")
        let videoPoll = try await video.poll(recipe, parameters: parameters)
        #expect(videoPoll.calls == 1)
        #expect(try record(videoPoll.snapshot) == .record(["path": .string("/embed/abc/")]))

        // Control: a page with none of the three is not ready.
        let none = try await loaded(shellPage, path: "/embed/abc/")
        #expect(try await none.poll(recipe, parameters: parameters, maxCalls: 3).snapshot == nil)
    }
}
#endif
