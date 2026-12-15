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

private func withList(_ list: String) -> String {
    "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[],\"ready\":\(list)}"
}

private func pathRejection(_ prefix: String) -> ExtractionRejection? {
    pageRejection(pageRecipe(ready: pathCondition(prefix)))
}

@Suite("ReadyCondition list: the validator")
struct ReadyListValidatorTests {
    @Test("a list of one to eight conditions is accepted, nine are refused, and the empty list is refused")
    func listLength() {
        let condition = readyCondition("p")
        for count in 1...8 {
            #expect(pageRejection(pageRecipe(anyOf: Array(repeating: condition, count: count))) == nil, "\(count)")
        }
        #expect(pageRejection(pageRecipe(anyOf: Array(repeating: condition, count: 9))) == .tooManyEntries("ready"))
        #expect(pageRejection(pageRecipe(anyOf: Array(repeating: condition, count: 100))) == .tooManyEntries("ready"))
        #expect(pageRejection(pageRecipe(anyOf: [])) == .disallowedReady("ready"))
        // Control: absence is allowed.
        #expect(pageRejection(pageRecipe()) == nil)
        #expect(RecipeValidator.maximumReadyConditions == 8)
    }

    @Test("exactly one of selector and pathPrefix: neither and both are refused, each alone is accepted")
    func exactlyOne() {
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition()])) == .disallowedReady("ready[0]"))
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(contains: "x")])) == .disallowedReady("ready[0]"))
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(selector: "p", pathPrefix: "/a")])) == .disallowedReady("ready[0]"))
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(selector: "p", pathPrefix: "/a", contains: "x")])) == .disallowedReady("ready[0]"))
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(selector: "p")])) == nil)
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(pathPrefix: "/a")])) == nil)
        // The index says which condition.
        #expect(pageRejection(pageRecipe(anyOf: [readyCondition("p"), pathCondition("/a"), ReadyCondition()])) == .disallowedReady("ready[2]"))
    }

    @Test("contains is allowed only with a selector")
    func containsOnlyWithSelector() {
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(pathPrefix: "/a", contains: "x")])) == .disallowedReady("ready[0].contains"))
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(pathPrefix: "/a", contains: "")])) == .disallowedReady("ready[0].contains"))
        #expect(pageRejection(pageRecipe(anyOf: [ReadyCondition(selector: "p", contains: "x")])) == nil)
        #expect(pageRejection(pageRecipe(anyOf: [pathCondition("/a"), readyCondition("p", contains: "x")])) == nil)
    }

    @Test("each condition is checked, in order, naming its index; selector and contains rules apply to every one")
    func perCondition() {
        #expect(pageRejection(pageRecipe(anyOf: [readyCondition("p"), readyCondition("a:has(b)")])) == .disallowedSelector("ready[1].selector"))
        #expect(pageRejection(pageRecipe(anyOf: [readyCondition("p"), readyCondition("p", contains: "")])) == .disallowedReady("ready[1].contains"))
        #expect(pageRejection(pageRecipe(anyOf: [pathCondition("a"), readyCondition("a:has(b)")])) == .disallowedReady("ready[0].pathPrefix"))
        #expect(pageRejection(pageRecipe(anyOf: [pathCondition("/a"), readyCondition("p", contains: "{v}")])) == nil)
    }

    @Test("pathPrefix is 1 to 128 characters of letters, digits and _ - . ~ /, starting with a slash")
    func pathPrefixRules() {
        let bad = ExtractionRejection.disallowedReady("ready[0].pathPrefix")
        // Accepted.
        for prefix in ["/", "/a", "/accounts/login", "/a_b-c.d~e/F9", "/" + String(repeating: "a", count: 127), "//", "/../x", "/a/"] {
            #expect(pathRejection(prefix) == nil, "\(prefix.prefix(20))")
        }
        // Refused: empty, no leading slash, control characters, braces and other punctuation, non-ASCII, too long.
        for prefix in ["", "a", "accounts/login", " /a", "/a b", "/a\tb", "/a\nb", "/a\u{0}b", "/a\u{7F}b", "/{code}", "/a{", "/a}", "/a?b", "/a#b",
                       "/a%20b", "/a\\b", "/a*", "/a:b", "/a;b", "/a,b", "/caf\u{E9}", "/\u{1F600}", "/\u{2028}", "/" + String(repeating: "a", count: 128)] {
            #expect(pathRejection(prefix) == bad, "\(prefix.unicodeScalars.map(\.value).prefix(6))")
        }
        // The boundary, both sides.
        #expect(("/" + String(repeating: "a", count: 127)).count == 128)
        #expect(pathRejection(String(repeating: "/", count: 128)) == nil)
        #expect(pathRejection(String(repeating: "/", count: 129)) == bad)
    }
}

@Suite("ReadyCondition list: strict decoding and encoding")
struct ReadyListDecodingTests {
    @Test("a list decodes to its conditions in the given order, through both routes")
    func listDecodes() throws {
        let text = withList(#"[{"pathPrefix":"/accounts/login"},{"selector":"script#a","contains":"x {y}"},{"selector":"video"}]"#)
        let expected = pageRecipe(anyOf: [pathCondition("/accounts/login"), readyCondition("script#a", contains: "x {y}"), readyCondition("video")])
        #expect(try parsePage(text).get() == expected)
        #expect(try decodePage(text).get() == expected)
        // Order is part of the value.
        let reversed = pageRecipe(anyOf: [readyCondition("video"), readyCondition("script#a", contains: "x {y}"), pathCondition("/accounts/login")])
        #expect(expected != reversed)
        #expect(try parsePage(withList(#"[{"selector":"video"},{"selector":"script#a","contains":"x {y}"},{"pathPrefix":"/accounts/login"}]"#)).get() == reversed)
    }

    @Test("the old single-object form is refused with its own rejection, by both routes, and the list form of the same condition is accepted")
    func oldObjectFormRefused() throws {
        for object in [#"{"selector":"p"}"#, #"{"selector":"p","contains":"x"}"#, #"{"pathPrefix":"/a"}"#, "{}"] {
            let text = withList(object)
            #expect(parsePage(text) == .failure(.obsoleteReadyForm), "\(object)")
            #expect(decodePage(text) == .failure(.obsoleteReadyForm), "\(object)")
        }
        #expect(try parsePage(withList(#"[{"selector":"p"}]"#)).get() == pageRecipe(ready: readyCondition("p")))
        // Other wrong types stay the ordinary malformed refusal.
        for other in ["null", "5", #""p""#, "true"] {
            #expect(parsePage(withList(other)) == .failure(.malformedRecipe), "\(other)")
        }
    }

    @Test("exactly one of selector and pathPrefix, and contains only with a selector, are enforced by decoding")
    func shapeRules() throws {
        let refused = [
            "{}", #"{"contains":"x"}"#, #"{"selector":"p","pathPrefix":"/a"}"#, #"{"selector":"p","pathPrefix":"/a","contains":"x"}"#,
            #"{"pathPrefix":"/a","contains":"x"}"#, #"{"pathPrefix":5}"#, #"{"pathPrefix":null}"#, #"{"pathPrefix":["/a"]}"#,
            #"{"selector":"p","extra":1}"#, #"{"pathPrefix":"/a","extra":1}"#,
        ]
        for condition in refused {
            let text = withList("[\(condition)]")
            #expect(parsePage(text) == .failure(.malformedRecipe), "\(condition)")
            if case .success = decodePage(text) { Issue.record("decoder accepted \(condition)") }
        }
        // A good one in the same list does not rescue a bad one, and the controls decode.
        #expect(parsePage(withList(#"[{"selector":"p"},{"pathPrefix":"/a","contains":"x"}]"#)) == .failure(.malformedRecipe))
        for condition in [#"{"selector":"p"}"#, #"{"pathPrefix":"/a"}"#, #"{"selector":"p","contains":"x"}"#, #"{"contains":"x","selector":"q"}"#] {
            #expect(throws: Never.self) { _ = try parsePage(withList("[\(condition)]")).get() }
        }
    }

    @Test("an empty list and nine conditions decode (decoding is syntax) and the validator then refuses them")
    func decodingIsSyntaxOnly() throws {
        let empty = try parsePage(withList("[]")).get()
        #expect(empty.ready == [])
        #expect(pageRejection(empty) == .disallowedReady("ready"))
        let nine = try parsePage(withList("[" + Array(repeating: #"{"selector":"p"}"#, count: 9).joined(separator: ",") + "]")).get()
        #expect(nine.ready?.count == 9)
        #expect(pageRejection(nine) == .tooManyEntries("ready"))
        let eight = try parsePage(withList("[" + Array(repeating: #"{"selector":"p"}"#, count: 8).joined(separator: ",") + "]")).get()
        #expect(pageRejection(eight) == nil)
        #expect(pageRejection(try parsePage(withList(#"[{"pathPrefix":"a"}]"#)).get()) == .disallowedReady("ready[0].pathPrefix"))
    }

    @Test("repeated and unknown members are refused through the strict route")
    func repeatedAndUnknown() {
        let refused = [
            withList(#"[{"pathPrefix":"/a","pathPrefix":"/b"}]"#),
            withList(#"[{"selector":"p","selector":"q"}]"#),
            withList(#"[{"selector":"p","contains":"a","contains":"b"}]"#),
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[],"ready":[{"selector":"p"}],"ready":[{"selector":"q"}]}"#,
            withList(#"[{"selector":"p","Selector":"q"}]"#),
            withList(#"[{"path":"/a"}]"#),
        ]
        for text in refused { #expect(parsePage(text) == .failure(.malformedRecipe), "\(text)") }
        #expect(parsePage(withList(#"[{"pathPrefix":"/a"}]"#)) == .success(pageRecipe(ready: pathCondition("/a"))))
    }

    @Test("the canonical encoding writes ready as an array in the given order, members in byte order, and round trips")
    func canonical() throws {
        let recipe = pageRecipe(anyOf: [pathCondition("/accounts/login"), readyCondition("script#a", contains: "x"), readyCondition("video")])
        #expect(String(decoding: recipe.encoded(), as: UTF8.self)
            == #"{"jsonBlocks":[],"reads":[],"ready":[{"pathPrefix":"/accounts/login"},{"contains":"x","selector":"script#a"},{"selector":"video"}],"scriptTexts":[]}"#)
        let empty = pageRecipe(anyOf: [])
        #expect(String(decoding: empty.encoded(), as: UTF8.self) == #"{"jsonBlocks":[],"reads":[],"ready":[],"scriptTexts":[]}"#)
        for item in [recipe, empty, pageRecipe(), pageRecipe(ready: pathCondition("/"))] {
            let bytes = item.encoded()
            #expect(try PageRecipe(parsing: bytes) == item)
            #expect(try PageRecipe(parsing: bytes).encoded() == bytes)
            #expect(try JSONDecoder().decode(PageRecipe.self, from: JSONEncoder().encode(item)) == item)
            #expect(try JSONDecoder().decode(PageRecipe.self, from: bytes) == item)
        }
        // A recipe without ready encodes byte for byte as before.
        #expect(String(decoding: pageRecipe(blocks: ["a"]).encoded(), as: UTF8.self) == #"{"jsonBlocks":["a"],"reads":[],"scriptTexts":[]}"#)
    }

    @Test("a condition round trips through Codable on its own, with only the members it has")
    func conditionCodable() throws {
        for condition in [pathCondition("/a"), readyCondition("p"), readyCondition("p", contains: "x")] {
            let data = try JSONEncoder().encode(condition)
            #expect(try JSONDecoder().decode(ReadyCondition.self, from: data) == condition)
        }
        // A path condition has the one member; the encoder may escape the slash, so compare the parsed members.
        let members = try JSONSerialization.jsonObject(with: JSONEncoder().encode(pathCondition("/a")))
        #expect(members as? [String: String] == ["pathPrefix": "/a"])
    }

    @Test("arguments(for:) refuses a list the validator refuses, with or without parameters, and accepts a good one")
    func argumentsValidate() throws {
        let bad = pageRecipe(anyOf: [pathCondition("/a"), ReadyCondition(selector: "p", pathPrefix: "/a")])
        #expect(rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: bad) } == .disallowedReady("ready[1]"))
        #expect(rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: bad, parameters: ["a": "b"]) } == .disallowedReady("ready[1]"))
        let good = pageRecipe(anyOf: [pathCondition("/a"), readyCondition("p", contains: "{a}")])
        let arguments = try PageCollector.arguments(for: good, parameters: ["a": "b"])
        #expect(arguments["recipe"] == String(decoding: good.encoded(), as: UTF8.self))
        #expect(Set(arguments.keys) == ["recipe", "parameters"])
    }
}
