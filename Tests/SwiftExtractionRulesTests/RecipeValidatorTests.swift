import Foundation
import Testing
@testable import SwiftExtractionRules

@Suite("RecipeValidator: page recipes")
struct PageRecipeValidatorTests {
    @Test("a recipe with every kind of entry, at ordinary sizes, is accepted")
    func ordinaryRecipeAccepted() {
        let recipe = pageRecipe(
            blocks: ["script[type=\"application/json\"]", "div.data > script"],
            scripts: ["script#boot"],
            reads: [
                domRead("caption", ".Caption", .textWithLineBreaks, excluding: [".User", ".Footer a"]),
                domRead("video", "video", .src),
                domRead("link", "a[href^=\"/p/\"]", .href),
            ]
        )
        #expect(pageRejection(recipe) == nil)
        #expect(pageRejection(pageRecipe()) == nil)
    }

    @Test("selectors in the permitted language are accepted")
    func selectorsAccepted() {
        let accepted = [
            "p", "*", "div.a", "#a-b_c", "[data-x]", "a[data-k='v v']", "a[href^=\"/p/\"]", "a[href$=\".json\"]",
            "ul li:nth-child(2n+1)", "div:not(.x)", "li:first-child", "a:not([href])", "div > p + span ~ em",
            "script[type=\"application/json\"]", "a[title=\"a:b?c=d&e%20f\"]",
            "a b c d e f g h i",                       // eight descendant combinators: at the limit
            "a>b>c>d>e>f>g>h>i",                       // the same, spelled without spaces
        ]
        for selector in accepted {
            #expect(pageRejection(pageRecipe(blocks: [selector])) == nil, "\(selector) should be accepted")
        }
    }

    @Test("selectors outside the permitted language are refused, naming where they are")
    func selectorsRefused() {
        let refused = [
            "", " ", "a ", " a", "> a", "a >", "a > > b", "a ~", "+ a",
            "div:has(a)", "DIV:HAS(a)", "a:is(b)", "a:where(b)", "a:matches(b)", "a:-webkit-any(b)", "a:-moz-any(b)",
            "a:not(b, c)", "a:not(b,c)", "a, b", "a,b", "a:host", "a:host-context(b)", "a::before", "a::slotted(b)",
            "a:nth-child(2 of .x)", "a:contains(x)",
            "'); alert(1);//", "a); alert(1);//", "a{}", "a;b", "a\\b", "a<b", "a/b", "a\"b", "a'b",
            "a[href", "a]", "a)", "a(", "a[b=\"c]", "a[b=c\"]", "a[b='x\"y']", "a[b=\"x(y)\"]", "a[b=\"x[y]\"]",
            "a[b=\"x\\\"y\"]", "a(b)", "a[b[c]]", "a:not(b[c)]",
            "a\tb", "a\nb", "a\rb", "a\u{0}b", "a\u{7f}b", "\u{e9}", "a\u{e9}",
            "a b c d e f g h i j",                     // nine combinators: one past the limit
            "a>b>c>d>e>f>g>h>i>j",
            String(repeating: "a", count: 129),        // one past the length limit
            String(repeating: "a", count: 1_048_576),  // a megabyte
        ]
        for selector in refused {
            let reason = pageRejection(pageRecipe(blocks: ["p", selector]))
            #expect(reason == .disallowedSelector("jsonBlocks[1]"), "\(selector.prefix(20)) should be refused")
        }
    }

    @Test("a selector of exactly 128 characters is accepted and one of 129 is refused")
    func selectorLengthBoundary() {
        #expect(pageRejection(pageRecipe(blocks: [String(repeating: "a", count: 128)])) == nil)
        #expect(pageRejection(pageRecipe(blocks: [String(repeating: "a", count: 129)])) == .disallowedSelector("jsonBlocks[0]"))
        #expect(pageRejection(pageRecipe(blocks: [""])) == .disallowedSelector("jsonBlocks[0]"))
    }

    @Test("exactly eight combinators is accepted and nine is refused; the characters inside brackets and parentheses are not combinators")
    func combinatorBoundary() {
        #expect(pageRejection(pageRecipe(blocks: ["a b c d e f g h i"])) == nil)
        #expect(pageRejection(pageRecipe(blocks: ["a b c d e f g h i j"])) == .disallowedSelector("jsonBlocks[0]"))
        #expect(pageRejection(pageRecipe(blocks: ["a > b > c > d > e > f > g > h > i"])) == nil)
        #expect(pageRejection(pageRecipe(blocks: ["a > b > c > d > e > f > g > h > i > j"])) == .disallowedSelector("jsonBlocks[0]"))
        // Eight real combinators plus spaces, plus and tilde inside brackets and parentheses: still eight.
        #expect(pageRejection(pageRecipe(blocks: ["a[x=\"1 2 3 4 5\"] b[y~=z] c:nth-child(2n + 1) d e f g h i"])) == nil)
    }

    @Test("a quote that is never closed, or a bracket that is never matched, is refused wherever it is")
    func unbalanced() {
        for selector in ["a[href=\"x]", "a[href='x]", "a[b", "a:not(b", "a[b]]", "a:not(b))", "a[(b])", "a:not([b)]"] {
            #expect(pageRejection(pageRecipe(scripts: [selector])) == .disallowedSelector("scriptTexts[0]"), "\(selector)")
        }
    }

    @Test("each list is checked and the location names the list, the index and, in a read, the member")
    func locations() {
        let bad = "a:has(b)"
        #expect(pageRejection(pageRecipe(blocks: ["p", bad])) == .disallowedSelector("jsonBlocks[1]"))
        #expect(pageRejection(pageRecipe(scripts: [bad])) == .disallowedSelector("scriptTexts[0]"))
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p"), domRead("b", bad)])) == .disallowedSelector("reads[1].selector"))
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", excluding: ["i", bad])])) == .disallowedSelector("reads[0].excluding[1]"))
    }

    @Test("the :has() family is refused in every list: this is the mutation target for allowing :has")
    func hasRefusedEverywhere() {
        #expect(pageRejection(pageRecipe(blocks: ["div:has(a)"])) == .disallowedSelector("jsonBlocks[0]"))
        #expect(pageRejection(pageRecipe(scripts: ["div:has(a)"])) == .disallowedSelector("scriptTexts[0]"))
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "div:has(a)")])) == .disallowedSelector("reads[0].selector"))
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", excluding: ["div:has(a)"])])) == .disallowedSelector("reads[0].excluding[0]"))
        #expect(pageRejection(pageRecipe(blocks: ["div:is(a)", "div:where(a)"])) == .disallowedSelector("jsonBlocks[0]"))
        #expect(pageRejection(pageRecipe(blocks: ["p", "div:where(a)"])) == .disallowedSelector("jsonBlocks[1]"))
        #expect(pageRejection(pageRecipe(blocks: ["div:not(a,b)"])) == .disallowedSelector("jsonBlocks[0]"))
        #expect(pageRejection(pageRecipe(blocks: ["div:not(a)"])) == nil)
    }

    @Test("each list is limited to 16 entries: 16 is accepted and 17 is refused")
    func listLimits() {
        let sixteen = Array(repeating: "p", count: 16)
        let seventeen = Array(repeating: "p", count: 17)
        #expect(pageRejection(pageRecipe(blocks: sixteen)) == nil)
        #expect(pageRejection(pageRecipe(blocks: seventeen)) == .tooManyEntries("jsonBlocks"))
        #expect(pageRejection(pageRecipe(scripts: sixteen)) == nil)
        #expect(pageRejection(pageRecipe(scripts: seventeen)) == .tooManyEntries("scriptTexts"))
        let reads = (0..<16).map { domRead("r\($0)") }
        #expect(pageRejection(pageRecipe(reads: reads)) == nil)
        #expect(pageRejection(pageRecipe(reads: reads + [domRead("r16")])) == .tooManyEntries("reads"))
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", excluding: Array(repeating: "i", count: 4))])) == nil)
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", excluding: Array(repeating: "i", count: 5))])) == .tooManyEntries("reads[0].excluding"))
    }

    @Test("a read name is a letter then up to 31 letters, digits or underscores")
    func nameRules() {
        let ok = ["a", "A", "caption", "a_b", "a1", "Z9_z", "a" + String(repeating: "b", count: 31)]
        for name in ok { #expect(pageRejection(pageRecipe(reads: [domRead(name)])) == nil, "\(name)") }
        let bad = ["", "1a", "_a", "a-b", "a b", "a.b", "a\u{e9}", "a" + String(repeating: "b", count: 32), "a;b", "a\"b", "__proto__"]
        for name in bad {
            #expect(pageRejection(pageRecipe(reads: [domRead(name)])) == .disallowedName("reads[0].name"), "\(name)")
        }
    }

    @Test("names must be unique, compared exactly")
    func uniqueNames() {
        #expect(pageRejection(pageRecipe(reads: [domRead("a"), domRead("b")])) == nil)
        #expect(pageRejection(pageRecipe(reads: [domRead("a"), domRead("a")])) == .duplicateName("a"))
        #expect(pageRejection(pageRecipe(reads: [domRead("a"), domRead("A")])) == nil)
    }

    @Test("exclusions apply to text reads only: an attribute read may not carry them")
    func exclusionsOnlyForText() {
        for kind in [DOMRead.Kind.src, .href, .content, .value] {
            #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", kind, excluding: ["i"])])) == .disallowedRead("a"))
            #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", kind)])) == nil)
        }
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", .text, excluding: ["i"])])) == nil)
        #expect(pageRejection(pageRecipe(reads: [domRead("a", "p", .textWithLineBreaks, excluding: ["i"])])) == nil)
    }
}

@Suite("RecipeValidator: fetch recipes")
struct FetchRecipeValidatorTests {
    @Test("an ordinary recipe is accepted")
    func ordinaryAccepted() {
        let recipe = fetchRecipe(
            path: "/api/v1/items/{code}/related/",
            query: [("fields", "id,name"), ("lang", "{code}"), ("limit", "20")],
            headers: [("Accept", "application/json"), ("X-Requested-With", "fetch")]
        )
        #expect(fetchRejection(recipe) == nil)
        #expect(fetchRejection(fetchRecipe(path: "/")) == nil)
    }

    @Test("paths in the permitted set are accepted")
    func pathsAccepted() {
        for path in ["/", "/a", "/a/b/", "/p/{code}/", "/{code}", "/{code}/{code}", "/a.b/c-d_e~f", "/v1.2/x", "/a{code}b", "/..a", "/a../b", "/.hidden"] {
            #expect(fetchRejection(fetchRecipe(path: path)) == nil, "\(path)")
        }
    }

    @Test("paths outside the permitted set are refused")
    func pathsRefused() {
        let refused = [
            "", "a", "a/b", "//", "//host/x", "/a//b", "/a//", "/a/..", "/../a", "/./a", "/a/.", "/a/../b", "/.", "/..", "/a/./b",
            "/a\\b", "/a@b", "/user@host/x", "https://host/x", "/https://host", "/a:b", "/a?b", "/a#b", "/a%2e%2e/b", "/a%", "/a b",
            "/a\u{0}", "/a\n", "/a\r", "/a\t", "/\u{e9}", "/a;b", "/a=b", "/a&b", "/a'b", "/a\"b", "/a<b", "/a|b", "/a^b", "/a`b",
            "/{", "/}", "/{}", "/{a", "/a}", "/{a{b}}", "/{{a}}", "/{1a}", "/{a b}", "/{a-b}", "/{a.b}", "/{" + String(repeating: "a", count: 33) + "}",
        ]
        for path in refused {
            let reason = fetchRejection(fetchRecipe(path: path), parameters: ["code", "a", "a1"])
            var isPathRejection = false
            if case .disallowedPath? = reason { isPathRejection = true }
            #expect(isPathRejection, "\(path.debugDescription) gave \(String(describing: reason))")
        }
    }

    @Test("a path of exactly 256 characters is accepted and 257 is refused")
    func pathLengthBoundary() {
        #expect(fetchRejection(fetchRecipe(path: "/" + String(repeating: "a", count: 255))) == nil)
        #expect(fetchRejection(fetchRecipe(path: "/" + String(repeating: "a", count: 256))) == .disallowedPath("length"))
    }

    @Test("the reason a path is refused is named")
    func pathReasons() {
        #expect(fetchRejection(fetchRecipe(path: "")) == .disallowedPath("empty"))
        #expect(fetchRejection(fetchRecipe(path: "a/b")) == .disallowedPath("notAbsolute"))
        #expect(fetchRejection(fetchRecipe(path: "/a//b")) == .disallowedPath("emptySegment"))
        #expect(fetchRejection(fetchRecipe(path: "/a/../b")) == .disallowedPath("dotSegment"))
        #expect(fetchRejection(fetchRecipe(path: "/a/./b")) == .disallowedPath("dotSegment"))
        #expect(fetchRejection(fetchRecipe(path: "/a\\b")) == .disallowedPath("character"))
        #expect(fetchRejection(fetchRecipe(path: "/a@b")) == .disallowedPath("character"))
        #expect(fetchRejection(fetchRecipe(path: "/{a")) == .disallowedPath("placeholder"))
    }

    @Test("every placeholder must be declared by the consumer")
    func placeholdersDeclared() {
        #expect(fetchRejection(fetchRecipe(path: "/{other}/"), parameters: ["code"]) == .undeclaredPlaceholder("other"))
        #expect(fetchRejection(fetchRecipe(path: "/{code}/"), parameters: []) == .undeclaredPlaceholder("code"))
        #expect(fetchRejection(fetchRecipe(path: "/x/", query: [("q", "{other}")]), parameters: ["code"]) == .undeclaredPlaceholder("other"))
        #expect(fetchRejection(fetchRecipe(path: "/x/", query: [("q", "{code}")]), parameters: ["code"]) == nil)
        // A declared parameter that no placeholder uses is not an error: the program may use it.
        #expect(fetchRejection(fetchRecipe(path: "/x/"), parameters: ["code", "unused"]) == nil)
    }

    @Test("a query has at most 16 items: 16 is accepted and 17 is refused")
    func queryCountBoundary() {
        let sixteen = (0..<16).map { ("p\($0)", "v") }
        #expect(fetchRejection(fetchRecipe(path: "/x", query: sixteen)) == nil)
        #expect(fetchRejection(fetchRecipe(path: "/x", query: sixteen + [("p16", "v")])) == .tooManyEntries("query"))
    }

    @Test("a query name is plain and a query value is a template of safe characters")
    func queryRules() {
        #expect(fetchRejection(fetchRecipe(path: "/x", query: [("a", ""), ("b.c-d_e", "x,y:z/w"), ("a", "again")])) == nil)
        for name in ["", "1a", "a b", "a&b", "a=b", "a#b", "a%20", "{code}", "a{code}", "a\u{e9}", "a;b", "a[0]", String(repeating: "a", count: 65)] {
            #expect(fetchRejection(fetchRecipe(path: "/x", query: [(name, "v")])) == .disallowedQuery("query[0].name"), "\(name)")
        }
        for value in ["a b", "a&b", "a=b", "a#b", "a%20b", "a?b", "a\\b", "a@b", "a\u{e9}", "a\nb", "{", "}", "{}", "{a", "{{code}}", "a;b", String(repeating: "a", count: 129)] {
            #expect(fetchRejection(fetchRecipe(path: "/x", query: [("q", value)])) == .disallowedQuery("query[0].value"), "\(value.debugDescription)")
        }
        #expect(fetchRejection(fetchRecipe(path: "/x", query: [("q", String(repeating: "a", count: 128))])) == nil)
    }

    @Test("header count is limited to 8: eight accepted, nine refused")
    func headerCountBoundary() {
        let names = (0..<9).map { "X-Header-\($0)" }
        let allowed = Set(names)
        let eight = names.prefix(8).map { ($0, "v") }
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: eight), allowed: allowed) == nil)
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: names.map { ($0, "v") }), allowed: allowed) == .tooManyEntries("headers"))
    }

    @Test("a header whose name the consumer did not allow is refused")
    func notAllowed() {
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: [("X-Other", "v")])) == .disallowedHeader("X-Other"))
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: [("accept", "v")])) == nil)
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: [("ACCEPT", "v")])) == nil)
    }

    @Test("a repeated header name is refused, whatever the case")
    func duplicateHeaders() {
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: [("Accept", "a"), ("accept", "b")])) == .duplicateName("accept"))
    }
}
