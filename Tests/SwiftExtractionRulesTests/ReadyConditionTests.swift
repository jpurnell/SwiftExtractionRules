import Foundation
import Testing
@testable import SwiftExtractionRules

private func parsePage(_ text: String) -> Result<PageRecipe, ExtractionRejection> {
    do throws(ExtractionRejection) {
        return .success(try PageRecipe(parsing: Data(text.utf8)))
    } catch {
        return .failure(error)
    }
}

private func decodePage(_ text: String) -> Result<PageRecipe, ExtractionRejection> {
    do {
        return .success(try JSONDecoder().decode(PageRecipe.self, from: Data(text.utf8)))
    } catch let rejection as ExtractionRejection {
        return .failure(rejection)
    } catch {
        return .failure(.malformedRecipe)
    }
}

/// A recipe whose `ready` is a list holding the one condition `condition`.
private func withReady(_ condition: String) -> String {
    withRawReady("[\(condition)]")
}

/// A recipe whose `ready` member is exactly `ready`, whatever its shape.
private func withRawReady(_ ready: String) -> String {
    "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[],\"ready\":\(ready)}"
}

private func containsRejection(_ template: String) -> ExtractionRejection? {
    pageRejection(pageRecipe(ready: readyCondition("p", contains: template)))
}

@Suite("ReadyCondition: the validator")
struct ReadyConditionValidatorTests {
    @Test("a recipe without a readiness condition, and one with, are accepted")
    func accepted() {
        #expect(pageRejection(pageRecipe()) == nil)
        #expect(pageRejection(pageRecipe(ready: readyCondition("script#late"))) == nil)
        #expect(pageRejection(pageRecipe(ready: readyCondition("div.post > p", contains: "Posted by {user}"))) == nil)
    }

    @Test("the readiness selector obeys the selector rules, naming where it is")
    func selectorRules() {
        for selector in ["", "a:has(b)", "a[href", "a\\b", "a; b", "'); alert(1);//", "a, b", "<script>", String(repeating: "a", count: 129)] {
            #expect(pageRejection(pageRecipe(ready: readyCondition(selector))) == .disallowedSelector("ready[0].selector"), "\(selector.prefix(20))")
        }
        // Controls: the same rule accepts the boundary and ordinary selectors.
        #expect(pageRejection(pageRecipe(ready: readyCondition(String(repeating: "a", count: 128)))) == nil)
        #expect(pageRejection(pageRecipe(ready: readyCondition("script[type=\"application/json\"]"))) == nil)
        // Another list's problem is reported before the readiness condition's.
        #expect(pageRejection(pageRecipe(blocks: ["a:has(b)"], ready: readyCondition("a:has(b)"))) == .disallowedSelector("jsonBlocks[0]"))
    }

    @Test("contains is 1 to 128 characters: 128 is accepted, 129 and the empty string are refused")
    func containsLength() {
        #expect(containsRejection(String(repeating: "a", count: 128)) == nil)
        #expect(containsRejection("a") == nil)
        #expect(containsRejection(String(repeating: "a", count: 129)) == .disallowedReady("ready[0].contains"))
        #expect(containsRejection("") == .disallowedReady("ready[0].contains"))
        // The length is of the template as written, placeholders included.
        let padded = "{abc}" + String(repeating: "a", count: 123)
        #expect(containsRejection(padded) == nil)
        #expect(containsRejection(padded + "a") == .disallowedReady("ready[0].contains"))
    }

    @Test("contains is printable ASCII: the space and the tilde are accepted, controls, DEL and non-ASCII are refused")
    func containsCharacters() {
        #expect(containsRejection(" ~!\"#$%&'()*+,-./:;<=>?@[\\]^_`|0Zz") == nil)
        for bad in ["a\tb", "a\nb", "a\rb", "a\u{7F}b", "caf\u{E9}", "\u{1F600}", "a\u{0}b", "a\u{85}b", "\u{2028}"] {
            #expect(containsRejection(bad) == .disallowedReady("ready[0].contains"), "\(bad.unicodeScalars.map(\.value))")
        }
    }

    @Test("contains has placeholders with the ordinary name pattern, at most 4, and no stray brace")
    func containsPlaceholders() {
        #expect(containsRejection("{a}") == nil)
        #expect(containsRejection("x{a}{b}{c}{d}") == nil)
        #expect(containsRejection("{a}{a}{a}{a}") == nil)
        #expect(containsRejection("{a}{b}{c}{d}{e}") == .disallowedReady("ready[0].contains"))
        #expect(containsRejection("{a}{a}{a}{a}{a}") == .disallowedReady("ready[0].contains"))
        #expect(containsRejection("{" + String(repeating: "a", count: 32) + "}") == nil)
        #expect(containsRejection("{" + String(repeating: "a", count: 33) + "}") == .disallowedReady("ready[0].contains"))
        for bad in ["{", "}", "{}", "{1a}", "{a b}", "{a-b}", "{{a}}", "{a", "a}", "{a{b}}", "{_a}", "{a.b}"] {
            #expect(containsRejection(bad) == .disallowedReady("ready[0].contains"), "\(bad)")
        }
    }

    @Test("a regular-expression-looking substring is plain text to the validator")
    func regexLooksPlain() {
        for text in [".*", "^a$", "a|b", "(a+)+", "[a-z]{2}".replacingOccurrences(of: "{2}", with: ""), "\\d"] {
            #expect(containsRejection(text) == nil, "\(text)")
        }
    }

    @Test("property reads may not carry exclusions: the same rule as an attribute read, with an accepted control")
    func propertyReadsHaveNoExclusions() {
        for kind in [DOMRead.Kind.videoWidth, .videoHeight] {
            #expect(pageRejection(pageRecipe(reads: [domRead("w", "video", kind, excluding: ["i"])])) == .disallowedRead("w"))
            #expect(pageRejection(pageRecipe(reads: [domRead("w", "video", kind)])) == nil)
            #expect(kind.isProperty && !kind.isAttribute)
        }
        #expect(DOMRead.Kind.text.isProperty == false && DOMRead.Kind.src.isProperty == false)
        #expect(pageRejection(pageRecipe(reads: [domRead("t", "p", .text, excluding: ["i"])])) == nil)
    }
}

@Suite("ReadyCondition: strict decoding and encoding")
struct ReadyConditionDecodingTests {
    private let old = #"{"jsonBlocks":["script#a"],"scriptTexts":[],"reads":[{"name":"v","selector":"video","read":"src","excluding":[]}]}"#

    @Test("a recipe written without ready still decodes, through both routes, with no condition")
    func oldRecipeDecodes() throws {
        #expect(try parsePage(old).get().ready == nil)
        #expect(try decodePage(old).get().ready == nil)
        #expect(try parsePage(old).get() == pageRecipe(blocks: ["script#a"], reads: [domRead("v", "video", .src)]))
    }

    @Test("a recipe with ready decodes to exactly its parts, with and without contains")
    func readyDecodes() throws {
        let both = withReady(#"{"selector":"script#late","contains":"hello {name}"}"#)
        let expected = pageRecipe(ready: readyCondition("script#late", contains: "hello {name}"))
        #expect(try parsePage(both).get() == expected)
        #expect(try decodePage(both).get() == expected)
        let only = withReady(#"{"selector":"p"}"#)
        #expect(try parsePage(only).get() == pageRecipe(ready: readyCondition("p")))
        #expect(try decodePage(only).get() == pageRecipe(ready: readyCondition("p")))
        // Member order does not matter to the reader.
        #expect(try parsePage(withReady(#"{"contains":"x","selector":"p"}"#)).get() == pageRecipe(ready: readyCondition("p", contains: "x")))
    }

    @Test("every other member stays required, and an unknown member is still refused")
    func otherMembersStillRequired() {
        let malformed = [
            #"{"jsonBlocks":[],"scriptTexts":[],"ready":[{"selector":"p"}]}"#,
            #"{"jsonBlocks":[],"reads":[],"ready":[{"selector":"p"}]}"#,
            #"{"scriptTexts":[],"reads":[],"ready":[{"selector":"p"}]}"#,
            withReady(#"{"selector":"p","extra":1}"#),
            withReady(#"{"selector":"p","contains":"x","extra":1}"#),
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[],"ready":[{"selector":"p"}],"extra":1}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[],"Ready":[{"selector":"p"}]}"#,
        ]
        for text in malformed {
            #expect(parsePage(text) == .failure(.malformedRecipe), "\(text)")
            if case .success = decodePage(text) { Issue.record("decoder accepted \(text)") }
        }
    }

    @Test("a ready of the wrong shape or type is refused")
    func malformedReady() {
        let malformed = [
            withRawReady("null"), withRawReady("5"), withRawReady(#""p""#), withReady("{}"), withReady("[]"),
            withReady(#"{"contains":"x"}"#), withReady(#"{"selector":5}"#), withReady(#"{"selector":null}"#), withReady(#"{"selector":["p"]}"#),
            withReady(#"{"selector":"p","contains":5}"#), withReady(#"{"selector":"p","contains":null}"#), withReady(#"{"selector":"p","contains":["x"]}"#),
            withReady(#"{"selector":"p","contains":{}}"#), withReady(#"{"selector":"p""#),
        ]
        for text in malformed {
            #expect(parsePage(text) == .failure(.malformedRecipe), "\(text)")
            if case .success = decodePage(text) { Issue.record("decoder accepted \(text)") }
        }
    }

    @Test("a repeated member is refused through the strict route, in the recipe and inside ready")
    func repeatedMember() {
        let repeated = [
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[],"ready":[{"selector":"p"}],"ready":[{"selector":"q"}]}"#,
            withReady(#"{"selector":"p","selector":"q"}"#),
            withReady(#"{"selector":"p","contains":"a","contains":"b"}"#),
        ]
        for text in repeated { #expect(parsePage(text) == .failure(.malformedRecipe), "\(text)") }
        // Control: the same text without the repeat decodes.
        #expect(parsePage(withReady(#"{"selector":"p","contains":"a"}"#)) == .success(pageRecipe(ready: readyCondition("p", contains: "a"))))
    }

    @Test("decoding is syntax only: an over-long contains decodes and the validator then refuses it")
    func decodingIsSyntaxOnly() throws {
        let text = withReady(#"{"selector":"p","contains":""# + String(repeating: "a", count: 129) + #""}"#)
        #expect(pageRejection(try parsePage(text).get()) == .disallowedReady("ready[0].contains"))
        let hostile = withReady(#"{"selector":"a:has(b)"}"#)
        #expect(pageRejection(try parsePage(hostile).get()) == .disallowedSelector("ready[0].selector"))
    }

    @Test("the canonical encoding places ready between reads and scriptTexts, omits contains when absent, and round trips")
    func canonical() throws {
        let plain = pageRecipe(ready: readyCondition("p"))
        #expect(String(decoding: plain.encoded(), as: UTF8.self) == #"{"jsonBlocks":[],"reads":[],"ready":[{"selector":"p"}],"scriptTexts":[]}"#)
        let full = pageRecipe(blocks: ["script#a"], reads: [domRead("v", "video", .videoWidth)], ready: readyCondition("script#late", contains: "a\"b {x}"))
        #expect(String(decoding: full.encoded(), as: UTF8.self)
            == #"{"jsonBlocks":["script#a"],"reads":[{"excluding":[],"name":"v","read":"videoWidth","selector":"video"}],"ready":[{"contains":"a\"b {x}","selector":"script#late"}],"scriptTexts":[]}"#)
        for recipe in [plain, full, pageRecipe()] {
            let canonical = recipe.encoded()
            #expect(try PageRecipe(parsing: canonical) == recipe)
            #expect(try PageRecipe(parsing: canonical).encoded() == canonical)
            #expect(try JSONDecoder().decode(PageRecipe.self, from: JSONEncoder().encode(recipe)) == recipe)
        }
        // An old recipe encodes exactly as it did before the member existed.
        #expect(String(decoding: pageRecipe().encoded(), as: UTF8.self) == #"{"jsonBlocks":[],"reads":[],"scriptTexts":[]}"#)
    }

    @Test("the two property read kinds are spelled as their names; near misses are refused")
    func propertyKindsSpelling() throws {
        for kind in ["videoWidth", "videoHeight"] {
            let text = "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[{\"name\":\"a\",\"selector\":\"video\",\"read\":\"\(kind)\",\"excluding\":[]}]}"
            #expect(try parsePage(text).get().reads.first?.read.rawValue == kind)
            #expect(try decodePage(text).get().reads.first?.read.rawValue == kind)
        }
        for kind in ["videowidth", "VideoWidth", "naturalWidth", "width", "videoWidth ", "offsetWidth", "clientHeight"] {
            let text = "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[{\"name\":\"a\",\"selector\":\"video\",\"read\":\"\(kind)\",\"excluding\":[]}]}"
            #expect(parsePage(text) == .failure(.disallowedRead("a")), "\(kind)")
        }
        #expect(DOMRead.Kind.allCases.count == 10)
    }
}

@Suite("PageCollector: the arguments with parameters")
struct PageCollectorParametersTests {
    private func parameters(_ text: String) throws -> [String: String] {
        let value = try BoundedJSON.read(Data(text.utf8), limits: .standard)
        guard case .object(let members) = value else { throw ExtractionRejection.malformedRecipe }
        var result: [String: String] = [:]
        for member in members {
            guard case .string(let text) = member.value else { throw ExtractionRejection.malformedRecipe }
            result[member.name] = text
        }
        return result
    }

    @Test("without parameters the arguments are exactly what they were: the recipe alone")
    func previousCallUnchanged() throws {
        let recipe = pageRecipe(blocks: ["script#a"], ready: readyCondition("p", contains: "x"))
        let arguments = try PageCollector.arguments(for: recipe)
        #expect(Array(arguments.keys) == ["recipe"])
        #expect(arguments["recipe"] == String(decoding: recipe.encoded(), as: UTF8.self))
        #expect(try PageCollector.arguments(for: recipe, parameters: [:]) == arguments)
    }

    @Test("with parameters, one more argument is a JSON string of the parameters, and the recipe is the same text")
    func parametersArgument() throws {
        let recipe = pageRecipe(ready: readyCondition("p", contains: "by {user}"))
        let arguments = try PageCollector.arguments(for: recipe, parameters: ["user": "jane", "other": "x y"])
        #expect(Set(arguments.keys) == ["recipe", "parameters"])
        #expect(PageCollector.parametersArgumentName == "parameters")
        #expect(arguments["recipe"] == String(decoding: recipe.encoded(), as: UTF8.self))
        let text = try #require(arguments["parameters"])
        #expect(text == #"{"other":"x y","user":"jane"}"#)
        #expect(try parameters(text) == ["user": "jane", "other": "x y"])
    }

    @Test("a hostile parameter value is data in the argument and never part of the script")
    func hostileValueIsData() throws {
        let value = "\"}); alert(1); (function(){ \\ \u{0} \u{2028} </script>"
        let arguments = try PageCollector.arguments(for: pageRecipe(), parameters: ["u": value])
        let text = try #require(arguments["parameters"])
        #expect(try parameters(text) == ["u": value])
        #expect(!PageCollector.script.contains("alert(1)"))
        #expect(!text.contains("\u{0}") && !text.contains("\n"))
    }

    @Test("a parameter value longer than the collector accepts is not an error here: the page is simply not ready")
    func longValueIsNotThrown() throws {
        let arguments = try PageCollector.arguments(for: pageRecipe(ready: readyCondition("p", contains: "{v}")), parameters: ["v": String(repeating: "a", count: 257)])
        #expect(try parameters(try #require(arguments["parameters"])).values.first?.count == 257)
    }

    @Test("a recipe whose readiness condition the validator refuses gets no arguments, with or without parameters")
    func invalidReadyRefused() {
        let bad = pageRecipe(ready: readyCondition("a:has(b)"))
        #expect(rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: bad) } == .disallowedSelector("ready[0].selector"))
        #expect(rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: bad, parameters: ["a": "b"]) } == .disallowedSelector("ready[0].selector"))
        let template = pageRecipe(ready: readyCondition("p", contains: "{a}{b}{c}{d}{e}"))
        #expect(rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: template, parameters: [:]) } == .disallowedReady("ready[0].contains"))
        let fine = pageRecipe(ready: readyCondition("p", contains: "{a}"))
        #expect(rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: fine, parameters: ["a": "b"]) } == nil)
    }

    @Test("the script reads readiness and parameters as data and says so")
    func scriptShape() {
        for needle in ["ready", "parameters", "JSON.parse", "contains", "256", "128", "includes"] {
            #expect(PageCollector.script.contains(needle), "\(needle)")
        }
        #expect(PageCollector.script.utf8.count < 16 * 1024)
    }
}
