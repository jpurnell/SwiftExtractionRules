import Foundation
import Testing
@testable import SwiftExtractionRules

@Suite("PageCollector: the script as text, and its argument")
struct PageCollectorScriptTests {
    @Test("the script uses no dynamic code, no markup assignment, no navigation, no network and no storage")
    func noDangerousConstructs() {
        let forbidden = [
            "eval", "Function", "innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "document.open", "fetch",
            "XMLHttpRequest", "WebSocket", "sendBeacon", "importScripts", "import(", "setTimeout", "setInterval",
            "location.href", "location.assign", "location.replace", "location =", "window.open", "history.", "postMessage",
            "localStorage", "sessionStorage", "document.cookie", "indexedDB", "navigator", ".click(", ".submit(", ".focus(",
            "dispatchEvent", "addEventListener", "setAttribute", "appendChild", "insertBefore", ".src =", ".href =", "srcdoc",
            "createElement", "execCommand", "constructor",
        ]
        for token in forbidden {
            #expect(!PageCollector.script.contains(token), "the script mentions \(token)")
        }
    }

    @Test("the script is bounded text and names its caps")
    func shape() {
        #expect(PageCollector.script.utf8.count < 16 * 1024)
        for needle in ["querySelectorAll", "cloneNode", "JSON.parse", "JSON.stringify", "try", "catch", "truncated", "textContent",
                       "256", "4194304", "8388608", "location.pathname"] {
            #expect(PageCollector.script.contains(needle), "\(needle)")
        }
    }

    @Test("the argument is one JSON string holding the recipe, and nothing else")
    func argumentIsJSON() throws {
        let recipe = pageRecipe(blocks: ["script#a"], scripts: ["script#b"], reads: [domRead("cap", ".c", .textWithLineBreaks, excluding: [".u"])])
        let arguments = try PageCollector.arguments(for: recipe)
        #expect(Array(arguments.keys) == [PageCollector.argumentName])
        #expect(PageCollector.argumentName == "recipe")
        let text = try #require(arguments["recipe"])
        #expect(try PageRecipe(parsing: Data(text.utf8)) == recipe)
        #expect(Data(text.utf8) == recipe.encoded())
        // The recipe's text is data in the argument; it is never part of the script.
        #expect(!PageCollector.script.contains("script#a"))
    }

    @Test("a recipe the validator refuses gets no argument")
    func invalidRecipeRefused() {
        let hostile = ["'); alert(1);//", String(repeating: "a", count: 1_048_576), "a[href", "a:has(b)", "a\\b", "a; b", ""]
        for selector in hostile {
            let result = rejected { () throws(ExtractionRejection) in _ = try PageCollector.arguments(for: pageRecipe(blocks: [selector])) }
            #expect(result == .disallowedSelector("jsonBlocks[0]"), "\(selector.prefix(20))")
        }
        let tooMany = rejected { () throws(ExtractionRejection) in
            _ = try PageCollector.arguments(for: pageRecipe(blocks: Array(repeating: "p", count: 17)))
        }
        #expect(tooMany == .tooManyEntries("jsonBlocks"))
    }

    @Test("a hostile selector that is refused never reaches the argument text, and an accepted one is only data in it")
    func argumentCarriesDataOnly() throws {
        let text = try #require(try PageCollector.arguments(for: pageRecipe(blocks: ["a[title=\"x y\"]"]))["recipe"])
        #expect(text == #"{"jsonBlocks":["a[title=\"x y\"]"],"reads":[],"scriptTexts":[]}"#)
    }
}
