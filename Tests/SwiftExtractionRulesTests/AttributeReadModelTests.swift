import Foundation
import Testing
@testable import SwiftExtractionRules

/// A named-attribute read: `attribute` or `attributeList` with its attribute name.
func attributeRead(
    _ name: String = "media",
    _ selector: String = "shreddit-post",
    _ kind: DOMRead.Kind = .attribute,
    _ attribute: DOMAttribute = .contentHref,
    excluding: [String] = []
) -> DOMRead {
    DOMRead(name: name, selector: selector, read: kind, attribute: attribute, excluding: excluding)
}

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

/// A recipe whose one read is the given JSON object text.
private func recipeText(read: String) -> String {
    "{\"jsonBlocks\":[],\"scriptTexts\":[],\"reads\":[\(read)]}"
}

/// Names that must never be readable, in the order the proposal lists them.
let forbiddenAttributeNames = [
    "onclick", "onerror", "onload", "onfocus", "onmouseover", "on", "style", "srcdoc", "formaction", "action", "nonce", "integrity",
    "autocomplete", "class", "id", "data-token", "data-", "__proto__", "constructor", "toString", "SRC", "Src", "src ", " src", "",
    String(repeating: "a", count: 33), "src\u{0}", "src\n", "xmlns", "xmlns:xlink", "password", "packaged-media-json", "poster",
    "is-crosspost", "permalink", "post-type", "post-title",
]

@Suite("Attribute reads: the model")
struct AttributeReadModelTests {
    @Test("the allow-list is exactly the eight confirmed names, in this order")
    func allowList() {
        #expect(DOMAttribute.allCases.map(\.rawValue) == ["src", "href", "content", "value", "content-href", "srcset", "width", "height"])
    }

    @Test("no name that must never be readable is a DOMAttribute, and every name has the admitted shape")
    func forbiddenNamesAreNotCases() {
        for name in forbiddenAttributeNames {
            #expect(DOMAttribute(rawValue: name) == nil, "\(name)")
        }
        for attribute in DOMAttribute.allCases {
            let name = attribute.rawValue
            #expect((1...32).contains(name.utf8.count))
            #expect(name.utf8.first.map { $0 >= 97 && $0 <= 122 } == true)
            #expect(name.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 })
            #expect(!name.hasPrefix("on") && !name.hasPrefix("style") && !name.hasPrefix("xmlns") && !name.hasPrefix("data-"))
        }
    }

    @Test("the two new kinds exist, are attribute kinds, and are not property kinds; only attributeList is a list")
    func kinds() {
        #expect(DOMRead.Kind.allCases.count == 10)
        #expect(DOMRead.Kind.allCases.suffix(2) == [.attribute, .attributeList])
        #expect(DOMRead.Kind.attribute.rawValue == "attribute")
        #expect(DOMRead.Kind.attributeList.rawValue == "attributeList")
        for kind in [DOMRead.Kind.attribute, .attributeList] {
            #expect(kind.isAttribute)
            #expect(!kind.isProperty)
        }
        #expect(DOMRead.Kind.attributeList.isList)
        #expect(DOMRead.Kind.allCases.filter(\.isList) == [.attributeList])
    }

    @Test("a 1.0.0 read has no attribute, and the old initializer still works")
    func oldInitializer() {
        let read = DOMRead(name: "a", selector: "p", read: .text)
        #expect(read.attribute == nil)
        #expect(read == DOMRead(name: "a", selector: "p", read: .text, excluding: []))
        #expect(read != DOMRead(name: "a", selector: "p", read: .attribute, attribute: .src))
    }

    @Test("the list limit is the collector's 256 matches")
    func listLimit() {
        #expect(RecipeValidator.maximumListItems == 256)
    }
}

@Suite("Attribute reads: the recipe codec")
struct AttributeReadCodecTests {
    private let single = #"{"attribute":"content-href","excluding":[],"name":"media","read":"attribute","selector":"shreddit-post"}"#
    private let list = #"{"attribute":"src","excluding":[],"name":"images","read":"attributeList","selector":"gallery-carousel img"}"#

    @Test("golden bytes: the attribute member sorts first, and both routes read the same read back")
    func goldenBytes() throws {
        let reads = [
            attributeRead("media", "shreddit-post", .attribute, .contentHref),
            attributeRead("images", "gallery-carousel img", .attributeList, .src),
        ]
        let recipe = pageRecipe(reads: reads)
        #expect(String(decoding: recipe.encoded(), as: UTF8.self) == #"{"jsonBlocks":[],"reads":[\#(single),\#(list)],"scriptTexts":[]}"#)
        for text in [single, list] {
            let expected = text == single ? reads[0] : reads[1]
            #expect(try parsePage(recipeText(read: text)).get().reads == [expected])
            #expect(try decodePage(recipeText(read: text)).get().reads == [expected])
            #expect(try JSONDecoder().decode(DOMRead.self, from: Data(text.utf8)) == expected)
            #expect(try JSONDecoder().decode(DOMRead.self, from: JSONEncoder().encode(expected)) == expected)
        }
    }

    @Test("every attribute name round-trips through both kinds, and encoding twice gives the same bytes")
    func roundTrip() throws {
        for kind in [DOMRead.Kind.attribute, .attributeList] {
            for attribute in DOMAttribute.allCases {
                let recipe = pageRecipe(reads: [attributeRead("r", "img", kind, attribute)])
                let bytes = recipe.encoded()
                let again = try PageRecipe(parsing: bytes)
                #expect(again == recipe)
                #expect(again.encoded() == bytes)
                #expect(try JSONDecoder().decode(PageRecipe.self, from: bytes) == recipe)
            }
        }
    }

    @Test("a recipe written for 1.0.0 (every old read kind, readiness included) encodes byte for byte as it did, with no attribute member")
    func oldRecipesEncodeIdentically() throws {
        let reads = DOMRead.Kind.allCases.filter { $0 != .attribute && $0 != .attributeList }.enumerated().map { index, kind in
            domRead("r\(index)", "p.c\(index)", kind, excluding: kind == .text || kind == .textWithLineBreaks ? [".x"] : [])
        }
        let recipe = pageRecipe(blocks: ["script#a"], scripts: ["script#b"], reads: reads, ready: readyCondition("p", contains: "x"))
        var expected = #"{"jsonBlocks":["script#a"],"reads":["#
        let pieces = reads.map { read in
            let excluding = read.excluding.isEmpty ? "[]" : #"[".x"]"#
            return #"{"excluding":\#(excluding),"name":"\#(read.name)","read":"\#(read.read.rawValue)","selector":"\#(read.selector)"}"#
        }
        expected += pieces.joined(separator: ",") + #"],"ready":[{"contains":"x","selector":"p"}],"scriptTexts":["script#b"]}"#
        let text = String(decoding: recipe.encoded(), as: UTF8.self)
        #expect(text == expected)
        #expect(!text.contains("attribute"))
        #expect(try PageRecipe(parsing: Data(expected.utf8)) == recipe)
    }

    @Test("a 1.0.0 read decodes with no attribute")
    func oldReadDecodes() throws {
        let text = #"{"excluding":[],"name":"v","read":"src","selector":"video"}"#
        #expect(try parsePage(recipeText(read: text)).get().reads == [DOMRead(name: "v", selector: "video", read: .src)])
    }

    @Test("decode refuses an attribute read without a name, a name on any other kind, and any name off the list, on both routes")
    func decodeRefusals() {
        func read(_ kind: String, attribute: String?) -> String {
            let member = attribute.map { "\"attribute\":\($0)," } ?? ""
            return "{\(member)\"excluding\":[],\"name\":\"a\",\"read\":\"\(kind)\",\"selector\":\"p\"}"
        }
        var cases: [(String, ExtractionRejection)] = []
        for kind in ["attribute", "attributeList"] {
            cases.append((read(kind, attribute: nil), .disallowedAttribute("a")))
            for name in forbiddenAttributeNames {
                let literal = String(decoding: (try? JSONEncoder().encode(name)) ?? Data(), as: UTF8.self)
                cases.append((read(kind, attribute: literal), .disallowedAttribute("a")))
            }
        }
        for kind in DOMRead.Kind.allCases where !kind.rawValue.hasPrefix("attribute") {
            cases.append((read(kind.rawValue, attribute: "\"src\""), .disallowedAttribute("a")))
        }
        for (text, rejection) in cases {
            #expect(parsePage(recipeText(read: text)) == .failure(rejection), "\(text.prefix(120))")
            #expect(decodePage(recipeText(read: text)) == .failure(rejection), "\(text.prefix(120))")
        }
    }

    @Test("decode refuses an attribute member of the wrong JSON type, a repeated member, and near-miss kinds")
    func decodeShapes() {
        for value in ["1", "null", "true", "[\"src\"]", "{}"] {
            let text = "{\"attribute\":\(value),\"excluding\":[],\"name\":\"a\",\"read\":\"attribute\",\"selector\":\"p\"}"
            #expect(parsePage(recipeText(read: text)) == .failure(.malformedRecipe), "\(value)")
        }
        let repeated = #"{"attribute":"src","attribute":"href","excluding":[],"name":"a","read":"attribute","selector":"p"}"#
        #expect(parsePage(recipeText(read: repeated)) == .failure(.malformedRecipe))
        for kind in ["Attribute", "attributelist", "attribute ", "attributes", "attributeList2"] {
            let text = "{\"attribute\":\"src\",\"excluding\":[],\"name\":\"a\",\"read\":\"\(kind)\",\"selector\":\"p\"}"
            #expect(parsePage(recipeText(read: text)) == .failure(.disallowedRead("a")), "\(kind)")
        }
        let extra = #"{"attribute":"src","excluding":[],"extra":1,"name":"a","read":"attribute","selector":"p"}"#
        #expect(parsePage(recipeText(read: extra)) == .failure(.malformedRecipe))
    }
}

@Suite("Attribute reads: the validator")
struct AttributeReadValidatorTests {
    @Test("a well-formed attribute read and list read are accepted, for every name")
    func accepted() {
        for kind in [DOMRead.Kind.attribute, .attributeList] {
            for attribute in DOMAttribute.allCases {
                #expect(pageRejection(pageRecipe(reads: [attributeRead("r", "img", kind, attribute)])) == nil)
            }
        }
    }

    @Test("an attribute kind without a name is refused, with the location")
    func missingName() {
        for kind in [DOMRead.Kind.attribute, .attributeList] {
            let recipe = pageRecipe(reads: [domRead("ok"), DOMRead(name: "r", selector: "img", read: kind)])
            #expect(pageRejection(recipe) == .disallowedAttribute("reads[1].attribute"))
        }
    }

    @Test("a name given to any other kind is refused, with the location")
    func nameOnOtherKind() {
        for kind in DOMRead.Kind.allCases where !kind.rawValue.hasPrefix("attribute") {
            var read = domRead("r", "img", kind)
            read.attribute = .src
            #expect(pageRejection(pageRecipe(reads: [read])) == .disallowedAttribute("reads[0].attribute"), "\(kind)")
        }
    }

    @Test("an attribute read carries no exclusions, as every attribute read does not")
    func exclusionsRefused() {
        for kind in [DOMRead.Kind.attribute, .attributeList] {
            #expect(pageRejection(pageRecipe(reads: [attributeRead("r", "img", kind, .src, excluding: [".x"])])) == .disallowedRead("r"))
        }
    }

    @Test("the existing limits still hold: 17 reads, duplicate names, a bad selector, a bad name")
    func existingLimits() {
        let many = (0..<17).map { attributeRead("r\($0)", "img", .attributeList, .src) }
        #expect(pageRejection(pageRecipe(reads: many)) == .tooManyEntries("reads"))
        #expect(pageRejection(pageRecipe(reads: [attributeRead("r"), attributeRead("r")])) == .duplicateName("r"))
        #expect(pageRejection(pageRecipe(reads: [attributeRead("r", "a[href")])) == .disallowedSelector("reads[0].selector"))
        #expect(pageRejection(pageRecipe(reads: [attributeRead("1r")])) == .disallowedName("reads[0].name"))
    }

    @Test("the argument for the collector carries the attribute, and a recipe with a missing name never gets one")
    func argument() throws {
        let recipe = pageRecipe(reads: [attributeRead("images", "gallery-carousel img", .attributeList, .srcset)])
        let text = try #require(try PageCollector.arguments(for: recipe)["recipe"])
        #expect(text.contains(#""attribute":"srcset""#))
        let refused = rejected { () throws(ExtractionRejection) in
            _ = try PageCollector.arguments(for: pageRecipe(reads: [DOMRead(name: "r", selector: "img", read: .attribute)]))
        }
        #expect(refused == .disallowedAttribute("reads[0].attribute"))
    }
}

@Suite("Attribute reads: the Swift and JavaScript allow-lists agree")
struct AttributeAllowListParityTests {
    /// The strings inside the `NAMED_ATTRIBUTES = [...]` line of the script.
    private func scriptNames() throws -> [String] {
        let line = try #require(PageCollector.script.split(whereSeparator: \.isNewline).first { $0.contains("const NAMED_ATTRIBUTES") })
        let open = try #require(line.firstIndex(of: "["))
        let close = try #require(line.lastIndex(of: "]"))
        return line[line.index(after: open)..<close].split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
    }

    @Test("NAMED_ATTRIBUTES is exactly DOMAttribute.allCases, in order")
    func parity() throws {
        #expect(try scriptNames() == DOMAttribute.allCases.map(\.rawValue))
    }

    @Test("the script names no forbidden attribute anywhere")
    func scriptNamesNoForbidden() {
        for name in ["onclick", "style", "srcdoc", "formaction", "nonce", "integrity", "autocomplete", "xmlns", "packaged-media-json"] {
            #expect(!PageCollector.script.contains("\"\(name)\""), "\(name)")
        }
    }

    @Test("the script reads a named attribute only with getAttribute, and only after the list check")
    func scriptShape() {
        let script = PageCollector.script
        #expect(script.contains("NAMED_ATTRIBUTES.indexOf(item.attribute)"))
        #expect(script.contains("MAX_MATCHES"))
        #expect(!script.contains("element[spec.attribute]"))
        #expect(!script.contains(".attributes"))
    }
}
