#if canImport(WebKit)
import Foundation
import Testing
import WebKit
@testable import SwiftExtractionRules

extension PageHarness {
    /// Runs the collector once with the arguments the package builds, returning the snapshot text, or `nil` when the page
    /// is not ready (the script returned JavaScript `null`).
    func collectOnce(_ recipe: PageRecipe, parameters: [String: String] = [:]) async throws -> String? {
        try await run(try PageCollector.arguments(for: recipe, parameters: parameters))
    }

    /// Runs the collector with raw argument texts, as a hostile consumer that skipped the validator would.
    func collectRaw(recipe: String, parameters: String? = nil) async throws -> String? {
        var arguments = [PageCollector.argumentName: recipe]
        if let parameters { arguments[PageCollector.parametersArgumentName] = parameters }
        return try await run(arguments)
    }

    private func run(_ arguments: [String: String]) async throws -> String? {
        let result = try await evaluate(PageCollector.script, arguments: arguments)
        guard let result, !(result is NSNull) else { return nil }
        guard let text = result as? String else { throw HarnessError.notAString }
        return text
    }

    /// Runs the page's own `window.__hydrate()`, the on-demand stand-in for the late arrival of the page's data. A test
    /// that asserts "not ready yet" does so before calling it, so the assertion never depends on how fast a machine is.
    func hydrate() async throws {
        _ = try await evaluate("window.__hydrate(); return null;")
    }

    /// What a polling reader does: run the collector again until it returns a snapshot, the time is up, or `maxCalls`
    /// calls have been made. Returns the snapshot and how many calls it took.
    ///
    /// - Parameters:
    ///   - hydrateAfterCalls: when given, the page is hydrated (see ``hydrate()``) once the poll has made that many calls
    ///     without a snapshot, so a snapshot cannot come before call `hydrateAfterCalls + 1`, and does on it.
    ///   - maxCalls: a bound on the number of calls, for a poll that is meant never to succeed: it ends on a count, not on
    ///     elapsed time, so how many calls it made does not depend on the machine.
    ///   - timeout: only a safety net for the eventual-success case, generous because a loaded machine is slow.
    func poll(
        _ recipe: PageRecipe,
        parameters: [String: String] = [:],
        hydrateAfterCalls: Int? = nil,
        maxCalls: Int? = nil,
        timeout: Duration = .seconds(60)
    ) async throws -> (snapshot: String?, calls: Int) {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var calls = 0
        repeat {
            calls += 1
            if let text = try await collectOnce(recipe, parameters: parameters) { return (text, calls) }
            if calls == hydrateAfterCalls { try await hydrate() }
            if let maxCalls, calls >= maxCalls { break }
            try await Task.sleep(for: .milliseconds(20))
        } while clock.now < deadline
        return (nil, calls)
    }
}

/// A page whose JSON block is added when the test calls `window.__hydrate()`, not by a timer.
private func lateBlockPage(text: String = #"{"id":"late1","title":"Late"}"#) -> String {
    """
    <!doctype html><html><head><title>t</title></head><body><p id="shell">shell</p>
    <script>
    window.__hit = 0;
    window.__hydrate = function () {
      var s = document.createElement('script');
      s.type = 'application/json'; s.id = 'late'; s.textContent = '\(text)';
      document.body.appendChild(s);
    };
    </script></body></html>
    """
}

private let textPage = """
<!doctype html><html><head><title>t</title></head><body>
<p id="who">Posted by Jane_01 on a day. Cost $& and {user} and a.*b and (x+)+ and [z]</p>
<p id="long">\(String(repeating: "a", count: 300))</p>
<script type="application/json" id="data">{"id":"d1"}</script>
<script>window.__hit = 0; window.alert = function () { window.__alerted = true; };</script>
</body></html>
"""

/// What every snapshot of ``textPage`` with the one data block starts with, and the whole of it.
private let snapshotPrefix = #"{"path":"/p/abc/","blocks":["#
private let dataSnapshot = #"{"path":"/p/abc/","blocks":["{\"id\":\"d1\"}"],"scripts":[],"dom":{}}"#

@MainActor
@Suite("PageCollector readiness in WebKit", .serialized)
struct PageCollectorReadinessWebKitTests {
    private func loaded(_ html: String) async throws -> PageHarness {
        let harness = PageHarness()
        try await harness.load(html)
        return harness
    }

    private func recipe(ready: ReadyCondition?) -> PageRecipe {
        pageRecipe(blocks: ["script#data"], ready: ready)
    }

    // MARK: (a) late hydration

    @Test("late hydration: not ready on the first call, the snapshot on a later one, and the page is never changed")
    func lateHydration() async throws {
        let harness = try await loaded(lateBlockPage())
        let recipe = pageRecipe(blocks: ["script#late"], ready: readyCondition("script#late", contains: "late1"))
        #expect(try await harness.collectOnce(recipe) == nil)
        // Not ready for as many calls as we like, until the page hydrates; ready on the call after.
        let polled = try await harness.poll(recipe, hydrateAfterCalls: 3)
        let text = try #require(polled.snapshot)
        #expect(polled.calls == 4)
        let result = try readSnapshot(text)
        #expect(result.blocks == [#"{"id":"late1","title":"Late"}"#])
        #expect(result.keys == ["path", "blocks", "scripts", "dom"])
        // The same recipe on the loaded page keeps giving the snapshot.
        #expect(try await harness.collectOnce(recipe) == text)
    }

    @Test("late hydration: the element exists at once but its text arrives later")
    func lateText() async throws {
        let html = """
        <!doctype html><html><body><p id="s">loading</p><script>
        window.__hydrate = function () { document.getElementById('s').textContent = 'hydrated: abc123'; };
        </script></body></html>
        """
        let harness = try await loaded(html)
        let recipe = pageRecipe(reads: [domRead("s", "#s", .text)], ready: readyCondition("#s", contains: "hydrated"))
        #expect(try await harness.collectOnce(recipe) == nil)
        let polled = try await harness.poll(recipe, hydrateAfterCalls: 2)
        #expect(polled.calls == 3)
        #expect(try readSnapshot(try #require(polled.snapshot)).dom == ["s": .some("hydrated: abc123")])
    }

    @Test("a page that never gets the substring stays not ready for as long as it is polled, and one that has it is ready at once")
    func neverReady() async throws {
        let harness = try await loaded(lateBlockPage(text: #"{"id":"other"}"#))
        let never = pageRecipe(blocks: ["script#late"], ready: readyCondition("script#late", contains: "late1"))
        // Before it hydrates there is no block at all; after, the block holds another id. Neither is ever ready.
        let before = try await harness.poll(never, maxCalls: 4)
        #expect(before.snapshot == nil && before.calls == 4)
        try await harness.hydrate()
        let polled = try await harness.poll(never, maxCalls: 6)
        #expect(polled.snapshot == nil && polled.calls == 6)
        // Control: the substring the page does get makes the same selector ready.
        let control = pageRecipe(blocks: ["script#late"], ready: readyCondition("script#late", contains: "other"))
        #expect(try await harness.poll(control).snapshot?.contains("other") == true)
        // A selector that never matches is never ready, with or without a substring.
        #expect(try await harness.collectOnce(pageRecipe(ready: readyCondition("section.nothing"))) == nil)
        #expect(try await harness.collectOnce(pageRecipe(ready: readyCondition("section.nothing", contains: "x"))) == nil)
    }

    // MARK: (b) ready absent

    @Test("without ready the collector always returns a snapshot, as before, even when the data is not there yet")
    func readyAbsent() async throws {
        let harness = try await loaded(lateBlockPage())
        let result = try readSnapshot(try #require(try await harness.collectOnce(pageRecipe(blocks: ["script#late"]))))
        #expect(result.blocks == [] && result.path == "/p/abc/")
        // The old call and the old harness route give the same text.
        let old = try await harness.collect(pageRecipe(blocks: ["script#late"]))
        #expect(try readSnapshot(old) == result)
        // ready with only a selector, matching: ready at once, and it is the snapshot of the whole recipe.
        let matched = try readSnapshot(try #require(try await harness.collectOnce(pageRecipe(blocks: ["p#shell"], ready: readyCondition("p#shell")))))
        #expect(matched.blocks == ["shell"])
    }

    // MARK: (c) the substring and its parameters

    @Test("a placeholder is replaced from the parameters, and the substring is found")
    func placeholderReplaced() async throws {
        let harness = try await loaded(textPage)
        let ready = readyCondition("#who", contains: "by {user} on")
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["user": "Jane_01"]) == dataSnapshot)
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["user": "Jane_02"]) == nil)
        // Two placeholders, one used twice, and extra parameters that nothing uses.
        let two = readyCondition("#who", contains: "{a} {b} on")
        #expect(try await harness.collectOnce(recipe(ready: two), parameters: ["a": "by", "b": "Jane_01", "unused": "z"]) == dataSnapshot)
        #expect(try await harness.collectOnce(recipe(ready: two), parameters: ["a": "by", "b": "Jane_01x"]) == nil)
        // No placeholder: no parameters needed.
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("#who", contains: "Posted by"))) == dataSnapshot)
    }

    @Test("a placeholder with no value is not ready, and so is a name that only looks like it")
    func missingParameter() async throws {
        let harness = try await loaded(textPage)
        let ready = readyCondition("#who", contains: "by {user} on")
        #expect(try await harness.collectOnce(recipe(ready: ready)) == nil)
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["User": "Jane_01"]) == nil)
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["usr": "Jane_01"]) == nil)
        // A parameter that is present but empty is a value: the empty string is found anywhere.
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("#who", contains: "Posted{e} by")), parameters: ["e": ""]) == dataSnapshot)
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("#who", contains: "Posted{e} by")), parameters: ["e": "x"]) == nil)
        // Not-ready on a name Object would answer for.
        for name in ["toString", "constructor", "__proto__", "hasOwnProperty"] {
            #expect(try await harness.collectRaw(recipe: "{\"ready\":[{\"selector\":\"#who\",\"contains\":\"{\(name)}\"}]}") == nil, "\(name)")
        }
    }

    @Test("a parameter value of 256 characters is used and one of 257 makes the page not ready, even where the page holds it")
    func parameterLengthCap() async throws {
        let harness = try await loaded(textPage)   // #long holds 300 'a'
        let ready = readyCondition("#long", contains: "{v}")
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["v": String(repeating: "a", count: 255)]) == dataSnapshot)
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["v": String(repeating: "a", count: 256)]) == dataSnapshot)
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["v": String(repeating: "a", count: 257)]) == nil)
        #expect(try await harness.collectOnce(recipe(ready: ready), parameters: ["v": String(repeating: "a", count: 300)]) == nil)
        // The cap is on any value supplied: an unused one over it also means not ready.
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("#long", contains: "aaa")), parameters: ["x": String(repeating: "a", count: 257)]) == nil)
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("#long", contains: "aaa")), parameters: ["x": String(repeating: "a", count: 256)]) == dataSnapshot)
    }

    @Test("the substring test is plain and case-sensitive: a pattern-looking substring matches only itself")
    func plainAndCaseSensitive() async throws {
        let harness = try await loaded(textPage)
        func ready(_ contains: String, parameters: [String: String] = [:]) async throws -> Bool {
            try await harness.collectOnce(recipe(ready: readyCondition("#who", contains: contains)), parameters: parameters) == dataSnapshot
        }
        #expect(try await ready("Posted by"))
        #expect(try await ready("posted by") == false)
        #expect(try await ready("POSTED BY") == false)
        #expect(try await ready("jane") == false)
        #expect(try await ready("{v}", parameters: ["v": "Jane_01"]))
        #expect(try await ready("{v}", parameters: ["v": "jane_01"]) == false)
        // Regular-expression syntax is literal text: the page holds "a.*b" and "(x+)+" and "[z]" and not "axxb".
        #expect(try await ready("a.*b"))
        #expect(try await ready("(x+)+"))
        #expect(try await ready("[z]"))
        #expect(try await ready("a.+n") == false)
        #expect(try await ready("^Posted") == false)
        #expect(try await ready("day.$") == false)
        #expect(try await ready("Po.ted") == false)
        #expect(try await ready("Jane_0[0-9]") == false)
        // A replacement pattern in a value is literal, and a value is not expanded again.
        #expect(try await ready("Cost {v} and", parameters: ["v": "$&"]))
        #expect(try await ready("Cost {v} and", parameters: ["v": "$$"]) == false)
        #expect(try await ready("and {v} and", parameters: ["v": "{user}"]))
        #expect(try await ready("and {v} and", parameters: ["v": "{w}", "w": "{user}"]) == false)
    }

    @Test("at most the first 256 matches are examined")
    func firstMatchesOnly() async throws {
        let harness = try await loaded(textPage)
        _ = try await harness.evaluate("for (let i = 0; i < 300; i++) { const e = document.createElement('i'); e.className = 'many'; e.textContent = (i === 255 ? 'needle255' : (i === 256 ? 'needle256' : 'n' + i)); document.body.appendChild(e); }")
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("i.many", contains: "needle255"))) == dataSnapshot)
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("i.many", contains: "needle256"))) == nil)
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("i.many", contains: "n299"))) == nil)
        #expect(try await harness.collectOnce(recipe(ready: readyCondition("i.many", contains: "n0"))) == dataSnapshot)
    }

    // MARK: (d) hostile selectors and garbage

    @Test("a hostile readiness selector is refused by the validator, and in the script is not ready: never an exception, never code")
    func hostileSelectors() async throws {
        let harness = try await loaded(textPage)
        let hostile = ["'); alert(1);//", "a)", "(", "\"; window.__hit = 2; \"", "}); window.__hit = 3; ({", "a\\", "<script>", "]]]]", ":::", "\\0", "a:has(b)", ""]
        for selector in hostile {
            #expect(pageRejection(pageRecipe(ready: readyCondition(selector))) == .disallowedSelector("ready[0].selector"), "\(selector)")
            let raw = try JSONSerialization.data(withJSONObject: ["ready": [["selector": selector]]])
            #expect(try await harness.collectRaw(recipe: String(decoding: raw, as: UTF8.self)) == nil, "\(selector)")
        }
        let huge = String(repeating: "a", count: 1_048_576)
        let rawHuge = try JSONSerialization.data(withJSONObject: ["ready": [["selector": huge]]])
        #expect(try await harness.collectRaw(recipe: String(decoding: rawHuge, as: UTF8.self)) == nil)
        #expect(try await harness.evaluate("return window.__hit") as? Int == 0)
        #expect(try await harness.evaluate("return window.__alerted === undefined") as? Bool == true)
        // Control: a good selector in the same shape is ready.
        let good = try JSONSerialization.data(withJSONObject: ["ready": [["selector": "#who"]]])
        #expect(try await harness.collectRaw(recipe: String(decoding: good, as: UTF8.self))?.hasPrefix(snapshotPrefix) == true)
    }

    @Test("a readiness condition of the wrong shape is not ready, never trusted and never an exception")
    func garbageReady() async throws {
        let harness = try await loaded(textPage)
        let garbage = [
            ##"{"ready":null}"##, ##"{"ready":5}"##, ##"{"ready":"#who"}"##, ##"{"ready":[]}"##, ##"{"ready":{}}"##, ##"{"ready":true}"##,
            #"{"ready":[{"selector":5}]}"#, #"{"ready":[{"selector":null}]}"#, #"{"ready":[{"contains":"x"}]}"#,
            ##"{"ready":[{"selector":"#who","contains":5}]}"##, ##"{"ready":[{"selector":"#who","contains":null}]}"##,
            ##"{"ready":[{"selector":"#who","contains":["Posted"]}]}"##, ##"{"ready":[{"selector":["#who"]}]}"##,
            // 129 characters is over what the validator allows, so the script does not use it either.
            "{\"ready\":[{\"selector\":\"#long\",\"contains\":\"" + String(repeating: "a", count: 129) + "\"}]}",
        ]
        for text in garbage {
            #expect(try await harness.collectRaw(recipe: text) == nil, "\(text.prefix(60))")
        }
        // Controls: 128 characters is used, and the shapes without ready are the ordinary snapshot.
        #expect(try await harness.collectRaw(recipe: "{\"ready\":[{\"selector\":\"#long\",\"contains\":\"" + String(repeating: "a", count: 128) + "\"}]}")?.hasPrefix(snapshotPrefix) == true)
        #expect(try await harness.collectRaw(recipe: #"{"jsonBlocks":["script#data"]}"#)?.hasPrefix(snapshotPrefix) == true)
        // A parameters argument that is not a JSON object is no parameters, and a non-string value is not a value.
        let template = "{\"ready\":[{\"selector\":\"#who\",\"contains\":\"{v}\"}]}"
        for parameters in ["", "null", "[]", "5", "\"s\"", "{", #"{"v":5}"#, #"{"v":null}"#, #"{"v":["Posted"]}"#, #"{"v":{}}"#] {
            #expect(try await harness.collectRaw(recipe: template, parameters: parameters) == nil, "\(parameters)")
        }
        #expect(try await harness.collectRaw(recipe: template, parameters: #"{"v":"Posted"}"#)?.hasPrefix(snapshotPrefix) == true)
        // The script run without any parameters argument at all (the old call) treats them as none.
        #expect(try await harness.collectRaw(recipe: template) == nil)
        #expect(try await harness.collectRaw(recipe: ##"{"ready":[{"selector":"#who","contains":"Posted"}]}"##)?.hasPrefix(snapshotPrefix) == true)
    }

    // MARK: (e) readiness comes before any other work

    @Test("a page that is not ready returns null before any cap, clone or read: nothing else is queried")
    func notReadyCostsAlmost() async throws {
        let harness = try await loaded(textPage)
        _ = try await harness.evaluate("""
        for (let i = 0; i < 3000; i++) { const e = document.createElement('i'); e.className = 'many'; e.textContent = 'row' + i; document.body.appendChild(e); }
        window.__selectors = []; window.__clones = 0; window.__texts = 0;
        const original = Document.prototype.querySelectorAll;
        Document.prototype.querySelectorAll = function (selector) { window.__selectors.push(selector); return original.call(this, selector); };
        const clone = Node.prototype.cloneNode;
        Node.prototype.cloneNode = function (deep) { window.__clones += 1; return clone.call(this, deep); };
        """)
        // Many elements would be cut at 256 and need a clone for the caption read; none of that happens when not ready.
        let wanted = pageRecipe(
            blocks: ["i.many"], scripts: ["i.many"],
            reads: [domRead("caption", "#who", .textWithLineBreaks, excluding: ["b"]), domRead("n", "i.many", .text)],
            ready: readyCondition("i.many", contains: "absent-text")
        )
        #expect(try await harness.collectOnce(wanted) == nil)
        #expect(try await harness.evaluate("return JSON.stringify(window.__selectors)") as? String == "[\"i.many\"]")
        #expect(try await harness.evaluate("return window.__clones") as? Int == 0)
        // Control: the same recipe, ready, queries everything, clones, and reports the cut.
        let ready = pageRecipe(
            blocks: wanted.jsonBlocks, scripts: wanted.scriptTexts, reads: wanted.reads,
            ready: readyCondition("i.many", contains: "row5")
        )
        let result = try readSnapshot(try #require(try await harness.collectOnce(ready)))
        #expect(result.truncated == true && result.blocks.count == 256)
        #expect(try await harness.evaluate("return window.__clones") as? Int == 1)
        #expect(try await harness.evaluate("return window.__selectors.length > 4") as? Bool == true)
    }

    // MARK: (f) property reads

    private func videoPage(override: Bool) -> String {
        """
        <!doctype html><html><body>
        <video id="v1"></video>
        <video id="v2" videoWidth="999" videoHeight="888"></video>
        <div id="d" videoWidth="5" videoHeight="6"></div>
        <script>
        window.__hit = 0;
        if (\(override)) {
          Object.defineProperty(HTMLVideoElement.prototype, 'videoWidth', { get: function () { return 720; }, configurable: true });
          Object.defineProperty(HTMLVideoElement.prototype, 'videoHeight', { get: function () { return 1280; }, configurable: true });
        }
        </script></body></html>
        """
    }

    @Test("the property is read, as decimal text: 720 and 1280 from the element's getters")
    func propertyRead() async throws {
        let harness = try await loaded(videoPage(override: true))
        let recipe = pageRecipe(reads: [domRead("w", "#v1", .videoWidth), domRead("h", "#v1", .videoHeight)])
        let result = try readSnapshot(try await harness.collect(recipe))
        #expect(result.dom == ["w": .some("720"), "h": .some("1280")])
        #expect(result.keys == ["path", "blocks", "scripts", "dom"])
    }

    @Test("the property and not an attribute is what is read: an attribute of that name is ignored")
    func propertyNotAttribute() async throws {
        let recipe = pageRecipe(reads: [domRead("w", "#v2", .videoWidth), domRead("h", "#v2", .videoHeight), domRead("attr", "#v2", .value)])
        let overridden = try await loaded(videoPage(override: true))
        #expect(try readSnapshot(try await overridden.collect(recipe)).dom == ["w": .some("720"), "h": .some("1280"), "attr": nil])
        // With nothing overridden the element has no media, so its properties are 0, though the attributes say 999 and 888.
        let plain = try await loaded(videoPage(override: false))
        #expect(try readSnapshot(try await plain.collect(recipe)).dom == ["w": .some("0"), "h": .some("0"), "attr": nil])
        #expect(try await plain.evaluate("return document.getElementById('v2').getAttribute('videoWidth')") as? String == "999")
    }

    @Test("a video with no loaded media gives 0, no element gives null, and an element that is not a video gives null")
    func zeroNullAndNotAVideo() async throws {
        let harness = try await loaded(videoPage(override: false))
        let recipe = pageRecipe(reads: [
            domRead("unloaded", "#v1", .videoWidth), domRead("unloadedHeight", "#v1", .videoHeight),
            domRead("none", "audio.nothing", .videoWidth), domRead("noneHeight", "audio.nothing", .videoHeight),
            domRead("div", "#d", .videoWidth), domRead("divHeight", "#d", .videoHeight),
        ])
        #expect(try readSnapshot(try await harness.collect(recipe)).dom == [
            "unloaded": .some("0"), "unloadedHeight": .some("0"), "none": nil, "noneHeight": nil, "div": nil, "divHeight": nil,
        ])
    }

    @Test("the first matched element is the one read, and a property that is not a whole number is not trusted")
    func firstElementAndOddValues() async throws {
        let harness = try await loaded(videoPage(override: false))
        _ = try await harness.evaluate("""
        Object.defineProperty(HTMLVideoElement.prototype, 'videoWidth', { get: function () { return this.id === 'v1' ? 640 : 1; }, configurable: true });
        Object.defineProperty(HTMLVideoElement.prototype, 'videoHeight', { get: function () { return this.id === 'v1' ? NaN : -4; }, configurable: true });
        """)
        let result = try readSnapshot(try await harness.collect(pageRecipe(reads: [
            domRead("w", "video", .videoWidth), domRead("h", "video", .videoHeight), domRead("second", "#v2", .videoWidth), domRead("neg", "#v2", .videoHeight),
        ])))
        #expect(result.dom == ["w": .some("640"), "h": nil, "second": .some("1"), "neg": nil])
    }

    @Test("an argument that skipped the validator and gives a property read exclusions reads the property and removes nothing")
    func propertyReadIgnoresExclusions() async throws {
        let harness = try await loaded(videoPage(override: true))
        let before = try await harness.evaluate("return document.documentElement.outerHTML") as? String
        let raw = ##"{"reads":[{"name":"w","selector":"#v1","read":"videoWidth","excluding":["video","div"]}]}"##
        #expect(try readSnapshot(try #require(try await harness.collectRaw(recipe: raw))).dom == ["w": .some("720")])
        #expect(try await harness.evaluate("return document.documentElement.outerHTML") as? String == before)
    }

    // MARK: (h) end to end

    /// The one test that uses a real `setTimeout`, as a realism check of the whole path. Because a timer is machine
    /// speed, it asserts only **eventual** success, within a generous timeout: nothing about the first call and nothing
    /// about how many calls it took (on a loaded machine the timer can fire before the first call). Every other late
    /// hydration test drives the page with `window.__hydrate()` and so is deterministic.
    @Test("end to end, with a real timer: a late-hydration page, the polled collector, the snapshot, a program that uses the video sizes, a record")
    func endToEnd() async throws {
        let html = """
        <!doctype html><html><body><p id="shell">loading</p>
        <script>
        setTimeout(function () {
          Object.defineProperty(HTMLVideoElement.prototype, 'videoWidth', { get: function () { return 720; }, configurable: true });
          Object.defineProperty(HTMLVideoElement.prototype, 'videoHeight', { get: function () { return 1280; }, configurable: true });
          var s = document.createElement('script');
          s.type = 'application/json'; s.id = 'post';
          s.textContent = '{"id":"x1","title":"One","url":"https://cdn.example.test/1.jpg"}';
          document.body.appendChild(s);
          var v = document.createElement('video'); v.id = 'clip'; document.body.appendChild(v);
        }, 400);
        </script></body></html>
        """
        let harness = try await loaded(html)
        let recipe = pageRecipe(
            blocks: ["script#post"],
            reads: [domRead("width", "video#clip", .videoWidth), domRead("height", "video#clip", .videoHeight)],
            ready: readyCondition("script#post", contains: "\"id\":\"{code}\"")
        )
        try RecipeValidator.validate(recipe)
        // Not ready for the wrong code however long we wait, ready for the right one.
        #expect(try await harness.poll(recipe, parameters: ["code": "zz"], maxCalls: 5).snapshot == nil)
        let polled = try await harness.poll(recipe, parameters: ["code": "x1"])
        let snapshotText = try #require(polled.snapshot)

        func member(_ of: String, _ name: String) -> String { "{\"member\":{\"of\":\(of),\"name\":\"\(name)\"}}" }
        func wrap(_ operatorName: String, _ of: String) -> String { "{\"\(operatorName)\":{\"of\":\(of)}}" }
        let input = "{\"input\":{}}"
        let blocks = wrap("parseJSON", wrap("elements", member(input, "blocks")))
        let entry = "{\"ref\":\"entry\"}"
        let dom = { (name: String) in member(member(input, "dom"), name) }
        let fields = [
            "\"title\":" + wrap("optional", wrap("asString", member(entry, "title"))),
            "\"width\":" + wrap("optional", wrap("asInteger", wrap("parseJSON", dom("width")))),
            "\"height\":" + wrap("optional", wrap("asInteger", wrap("parseJSON", dom("height")))),
        ].joined(separator: ",")
        let output = "{\"let\":{\"name\":\"entry\",\"value\":\(wrap("first", blocks)),\"in\":{\"record\":{\(fields)}}}}"
        let schema = Schema.record(["title": .optional(.string), "width": .optional(.integer), "height": .optional(.integer)])
        let extractor = try Extractor(try Program(parsing: Data(programText(output).utf8)), schema: schema)
        let record = try extractor.run(Data(snapshotText.utf8), parameters: [:])
        #expect(record == .record(["title": .string("One"), "width": .integer(720), "height": .integer(1280)]))
    }
}
#endif
