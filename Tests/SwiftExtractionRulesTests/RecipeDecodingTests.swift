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

private func parseFetch(_ text: String) -> Result<FetchRecipe, ExtractionRejection> {
    do throws(ExtractionRejection) {
        return .success(try FetchRecipe(parsing: Data(text.utf8)))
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

private func decodeFetch(_ text: String) -> Result<FetchRecipe, ExtractionRejection> {
    do {
        return .success(try JSONDecoder().decode(FetchRecipe.self, from: Data(text.utf8)))
    } catch let rejection as ExtractionRejection {
        return .failure(rejection)
    } catch {
        return .failure(.malformedRecipe)
    }
}

private let goodPage = """
{"jsonBlocks":["script#a"],"scriptTexts":["script#b"],"reads":[{"name":"cap","selector":".c","read":"textWithLineBreaks","excluding":[".u"]},{"name":"v","selector":"video","read":"src","excluding":[]}]}
"""

private let goodFetch = """
{"path":"/items/{code}/","query":[{"name":"lang","value":"en"}],"headers":[{"name":"Accept","value":"application/json"}]}
"""

@Suite("Recipes: strict decoding and round trips")
struct RecipeDecodingTests {
    @Test("a well-formed page recipe decodes to exactly its parts")
    func pageDecodes() throws {
        let expected = PageRecipe(
            jsonBlocks: ["script#a"], scriptTexts: ["script#b"],
            reads: [DOMRead(name: "cap", selector: ".c", read: .textWithLineBreaks, excluding: [".u"]),
                    DOMRead(name: "v", selector: "video", read: .src, excluding: [])]
        )
        #expect(try parsePage(goodPage).get() == expected)
        #expect(try decodePage(goodPage).get() == expected)
    }

    @Test("a well-formed fetch recipe decodes to exactly its parts")
    func fetchDecodes() throws {
        let expected = FetchRecipe(
            path: "/items/{code}/",
            query: [FetchRecipe.Field(name: "lang", value: "en")],
            headers: [FetchRecipe.Field(name: "Accept", value: "application/json")]
        )
        #expect(try parseFetch(goodFetch).get() == expected)
        #expect(try decodeFetch(goodFetch).get() == expected)
    }

    @Test("every read kind is spelled as its name and nothing else is a kind")
    func readKinds() throws {
        for kind in ["text", "textWithLineBreaks", "src", "href", "content", "value"] {
            let text = "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[{\"name\":\"a\",\"selector\":\"p\",\"read\":\"\(kind)\",\"excluding\":[]}]}"
            #expect(try parsePage(text).get().reads.first?.read.rawValue == kind)
        }
        for kind in ["innerHTML", "outerHTML", "onclick", "style", "Text", "", "href ", "data-x", "action"] {
            let text = "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[{\"name\":\"a\",\"selector\":\"p\",\"read\":\"\(kind)\",\"excluding\":[]}]}"
            #expect(parsePage(text) == .failure(.disallowedRead("a")), "\(kind.debugDescription)")
            #expect(decodePage(text) == .failure(.disallowedRead("a")), "\(kind.debugDescription)")
        }
    }

    @Test("malformed page recipes are refused: an unknown member, a missing member, a wrong type, a repeated member")
    func malformedPage() {
        let malformed = [
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[],"extra":1}"#,
            #"{"jsonBlocks":[],"scriptTexts":[]}"#,
            #"{"jsonBlocks":[],"reads":[]}"#,
            #"{"jsonBlocks":"p","scriptTexts":[],"reads":[]}"#,
            #"{"jsonBlocks":[1],"scriptTexts":[],"reads":[]}"#,
            #"{"jsonBlocks":[null],"scriptTexts":[],"reads":[]}"#,
            #"{"jsonBlocks":[],"scriptTexts":{},"reads":[]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":{}}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":["p"]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[{"name":"a","selector":"p","read":"text"}]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[{"name":"a","selector":"p","read":"text","excluding":[],"x":1}]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[{"name":1,"selector":"p","read":"text","excluding":[]}]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[{"name":"a","selector":"p","read":3,"excluding":[]}]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[{"name":"a","selector":"p","read":"text","excluding":[1]}]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[]"#,
            #"[]"#, #""s""#, "null", "", "{", #"{"jsonBlocks":[],"scriptTexts":[],"reads":[]}x"#,
        ]
        for text in malformed {
            #expect(parsePage(text) == .failure(.malformedRecipe), "\(text)")
            if case .success = decodePage(text) { Issue.record("decoder accepted \(text)") }
        }
    }

    @Test("a repeated member is refused through the strict route, at any depth")
    func repeatedMember() {
        let repeated = [
            #"{"jsonBlocks":[],"jsonBlocks":[],"scriptTexts":[],"reads":[]}"#,
            #"{"jsonBlocks":[],"scriptTexts":[],"reads":[{"name":"a","name":"b","selector":"p","read":"text","excluding":[]}]}"#,
        ]
        for text in repeated { #expect(parsePage(text) == .failure(.malformedRecipe), "\(text)") }
        #expect(parseFetch(#"{"path":"/a","path":"/b","query":[],"headers":[]}"#) == .failure(.malformedRecipe))
        #expect(parseFetch(#"{"path":"/a","query":[{"name":"a","name":"b","value":"c"}],"headers":[]}"#) == .failure(.malformedRecipe))
    }

    @Test("malformed fetch recipes are refused")
    func malformedFetch() {
        let malformed = [
            #"{"path":"/a","query":[]}"#, #"{"query":[],"headers":[]}"#, #"{"path":"/a","query":[],"headers":[],"x":1}"#,
            #"{"path":1,"query":[],"headers":[]}"#, #"{"path":"/a","query":{},"headers":[]}"#, #"{"path":"/a","query":["a=b"],"headers":[]}"#,
            #"{"path":"/a","query":[{"name":"a"}],"headers":[]}"#, #"{"path":"/a","query":[{"name":"a","value":1}],"headers":[]}"#,
            #"{"path":"/a","query":[],"headers":[{"name":"A","value":"b","x":1}]}"#, #"[]"#, "null",
        ]
        for text in malformed {
            #expect(parseFetch(text) == .failure(.malformedRecipe), "\(text)")
            if case .success = decodeFetch(text) { Issue.record("decoder accepted \(text)") }
        }
    }

    @Test("the bytes a rule carries are bounded: more than 256 KiB is too large")
    func bounded() {
        let big = #"{"jsonBlocks":["# + String(repeating: "a", count: 300_000) + #""],"scriptTexts":[],"reads":[]}"#
        #expect(parsePage(big) == .failure(.tooLarge))
        let longString = #"{"jsonBlocks":["# + "\"" + String(repeating: "a", count: 20_000) + "\"" + #"],"scriptTexts":[],"reads":[]}"#
        #expect(parsePage(longString) == .failure(.tooLarge))
    }

    @Test("decoding is syntax only: an over-long selector decodes and the validator then refuses it")
    func decodingIsSyntaxOnly() throws {
        let text = #"{"jsonBlocks":[""# + String(repeating: "a", count: 129) + #""],"scriptTexts":[],"reads":[]}"#
        let recipe = try parsePage(text).get()
        #expect(pageRejection(recipe) == .disallowedSelector("jsonBlocks[0]"))
    }

    @Test("Codable round trips are exact, through JSONEncoder and through the canonical bytes")
    func roundTrips() throws {
        let page = pageRecipe(
            blocks: ["script#a", "div > p"], scripts: ["script#b"],
            reads: [domRead("cap", ".c", .textWithLineBreaks, excluding: [".u", ".f"]), domRead("v", "video", .src), domRead("t", "meta[name=\"x\"]", .content)]
        )
        let encoded = try JSONEncoder().encode(page)
        #expect(try JSONDecoder().decode(PageRecipe.self, from: encoded) == page)
        let canonical = page.encoded()
        #expect(try PageRecipe(parsing: canonical) == page)
        #expect(try PageRecipe(parsing: canonical).encoded() == canonical)
        #expect(String(decoding: PageRecipe(jsonBlocks: [], scriptTexts: [], reads: []).encoded(), as: UTF8.self)
            == #"{"jsonBlocks":[],"reads":[],"scriptTexts":[]}"#)

        let fetch = fetchRecipe(path: "/a/{code}/", query: [("q", "{code}"), ("q", "2")], headers: [("Accept", "x")])
        let fetchEncoded = try JSONEncoder().encode(fetch)
        #expect(try JSONDecoder().decode(FetchRecipe.self, from: fetchEncoded) == fetch)
        #expect(try FetchRecipe(parsing: fetch.encoded()) == fetch)
        #expect(try FetchRecipe(parsing: fetch.encoded()).encoded() == fetch.encoded())
        // A query keeps its order and its repeated names.
        #expect(try FetchRecipe(parsing: fetch.encoded()).query.map(\.name) == ["q", "q"])
    }

    @Test("a recipe survives text that needs escaping")
    func escapes() throws {
        let page = pageRecipe(blocks: ["a[title=\"x y\"]"], reads: [domRead("a", "a[href^='/p/']")])
        #expect(try PageRecipe(parsing: page.encoded()) == page)
        #expect(try JSONDecoder().decode(PageRecipe.self, from: JSONEncoder().encode(page)) == page)
    }
}
