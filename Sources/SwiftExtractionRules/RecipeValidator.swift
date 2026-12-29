import Foundation

/// The static checks on page and fetch recipes: what a consumer calls from the validation hook of its rules store.
///
/// Rules are data, and a recipe is the only part of them that reaches something with side effects (a page, a network
/// call). So the grammar is small and every part of it is bounded; anything outside it is refused before the recipe is
/// ever used, and the consumer's collector and fetcher check again on use. The bounds, in one place:
///
/// | What | Bound |
/// |---|---|
/// | Entries in `jsonBlocks`, `scriptTexts`, `reads`; excluding per read; query items | 16, 16, 16, 4, 16 |
/// | Headers | 8 |
/// | A selector | 1 to 128 characters, the permitted language below |
/// | A read name | a letter, then up to 31 letters, digits or underscores; unique within the recipe |
/// | A readiness selector; a readiness `contains` template | a selector as above; 1 to 128 characters of printable ASCII with at most 4 `{name}` placeholders |
/// | A path template | `/`, then at most 255 characters of `A-Za-z0-9-._~/` and `{name}` placeholders |
/// | A query name; a query value template | 1 to 64 characters; at most 128 characters |
/// | A header name; a header value | a token of at most 64 characters; printable ASCII, at most 256 characters |
///
/// ## The permitted selector language
///
/// A selector is a *compound-selector chain*. Outside quotes it may use only letters, digits and `_ - . # * [ ] = ^ $ |`
/// plus the structural characters below; inside a quoted attribute value only letters, digits, space and
/// `_ - . : / ? = & % + , @ ~ * ^ $ | # !`. In particular a selector contains no `\`, no `;`, no `{ }`, no `<`, no
/// control character and no non-ASCII character, so nothing in it can end a string or a statement in any host language.
///
/// - Combinators are a space, `>`, `+` and `~`, at most **8** in a selector, and never leading, trailing or doubled.
///   A comma is never allowed outside quotes: a list is a list of selectors, not one selector with commas.
/// - Brackets and quotes balance. Quotes appear only as an attribute value inside `[...]`, are never nested and never
///   contain a bracket, a parenthesis or a backslash.
/// - Pseudo-classes are an allow-list: `:first-child`, `:last-child`, `:only-child`, `:first-of-type`,
///   `:last-of-type`, `:only-of-type`, `:empty`, `:root`, `:not(...)` and `:nth-child`, `:nth-last-child`,
///   `:nth-of-type`, `:nth-last-of-type` (with an argument of digits, `n`, `+`, `-`, spaces, `even` or `odd`). So
///   `:has(`, `:is(`, `:where(`, `:matches(`, `:host`, pseudo-elements and anything a future browser adds are refused
///   by default. `:not(` holds one compound selector, without combinators or a comma.
public enum RecipeValidator {
    /// The most entries in each of the lists `jsonBlocks`, `scriptTexts` and `reads`.
    public static let maximumListEntries = 16
    /// The most items an ``DOMRead/Kind/attributeList`` read returns: the collector's own cap of 256 matches per selector.
    public static let maximumListItems = 256
    /// The most selectors in one read's `excluding`.
    public static let maximumExclusions = 4
    /// The longest selector, in characters.
    public static let maximumSelectorLength = 128
    /// The most combinators in one selector.
    public static let maximumCombinators = 8
    /// The longest path template, in characters.
    public static let maximumPathLength = 256
    /// The most query items.
    public static let maximumQueryItems = 16
    /// The most headers.
    public static let maximumHeaders = 8
    /// The longest header value, in characters.
    public static let maximumHeaderValueLength = 256
    /// The longest readiness `contains` template, in characters.
    public static let maximumReadyContainsLength = 128
    /// The most placeholders in a readiness `contains` template.
    public static let maximumReadyPlaceholders = 4
    /// The most conditions in a recipe's `ready` list.
    public static let maximumReadyConditions = 8
    /// The longest `pathPrefix` of a readiness condition, in characters.
    public static let maximumPathPrefixLength = 128

    // MARK: Page recipes

    /// Checks a page recipe, throwing the first reason it must not be used.
    ///
    /// The order is: the three list lengths, then `jsonBlocks`, `scriptTexts` and each read in order (its name, its
    /// selector, that exactly the two named-attribute kinds have an attribute, its exclusions, and that only text reads
    /// have exclusions), then that names are unique, then the readiness
    /// list (not empty, at most ``maximumReadyConditions``, then each condition in order: exactly one of selector and
    /// path prefix, then the path prefix or the selector and its `contains` template).
    ///
    /// - Throws: ``ExtractionRejection/tooManyEntries(_:)``, ``ExtractionRejection/disallowedSelector(_:)``,
    ///   ``ExtractionRejection/disallowedName(_:)``, ``ExtractionRejection/duplicateName(_:)`` or
    ///   ``ExtractionRejection/disallowedRead(_:)``, ``ExtractionRejection/disallowedAttribute(_:)`` or
    ///   ``ExtractionRejection/disallowedReady(_:)``.
    public static func validate(_ recipe: PageRecipe) throws(ExtractionRejection) {
        guard recipe.jsonBlocks.count <= maximumListEntries else { throw .tooManyEntries("jsonBlocks") }
        guard recipe.scriptTexts.count <= maximumListEntries else { throw .tooManyEntries("scriptTexts") }
        guard recipe.reads.count <= maximumListEntries else { throw .tooManyEntries("reads") }
        for (index, selector) in recipe.jsonBlocks.enumerated() {
            guard SelectorCheck.isAcceptable(selector) else { throw .disallowedSelector("jsonBlocks[\(index)]") }
        }
        for (index, selector) in recipe.scriptTexts.enumerated() {
            guard SelectorCheck.isAcceptable(selector) else { throw .disallowedSelector("scriptTexts[\(index)]") }
        }
        var seen = Set<String>()
        for (index, read) in recipe.reads.enumerated() {
            guard isIdentifier(read.name, maximumLength: 32) else { throw .disallowedName("reads[\(index)].name") }
            guard seen.insert(read.name).inserted else { throw .duplicateName(RecipeCodec.echo(read.name)) }
            guard SelectorCheck.isAcceptable(read.selector) else { throw .disallowedSelector("reads[\(index)].selector") }
            guard (read.attribute != nil) == read.read.isNamedAttribute else { throw .disallowedAttribute("reads[\(index)].attribute") }
            guard read.excluding.count <= maximumExclusions else { throw .tooManyEntries("reads[\(index)].excluding") }
            guard read.excluding.isEmpty || !(read.read.isAttribute || read.read.isProperty) else { throw .disallowedRead(read.name) }
            for (position, selector) in read.excluding.enumerated() {
                guard SelectorCheck.isAcceptable(selector) else {
                    throw .disallowedSelector("reads[\(index)].excluding[\(position)]")
                }
            }
        }
        if let ready = recipe.ready { try validate(ready) }
    }

    /// The readiness list: one to ``maximumReadyConditions`` conditions, each checked in order.
    private static func validate(_ ready: [ReadyCondition]) throws(ExtractionRejection) {
        guard !ready.isEmpty else { throw .disallowedReady("ready") }
        guard ready.count <= maximumReadyConditions else { throw .tooManyEntries("ready") }
        for (index, condition) in ready.enumerated() { try validate(condition, at: "ready[\(index)]") }
    }

    /// One condition: exactly one of a selector and a path prefix, `contains` only with a selector.
    private static func validate(_ ready: ReadyCondition, at location: String) throws(ExtractionRejection) {
        guard (ready.selector == nil) != (ready.pathPrefix == nil) else { throw .disallowedReady(location) }
        if let prefix = ready.pathPrefix {
            guard ready.contains == nil else { throw .disallowedReady(location + ".contains") }
            guard isPathPrefix(prefix) else { throw .disallowedReady(location + ".pathPrefix") }
            return
        }
        guard let selector = ready.selector, SelectorCheck.isAcceptable(selector) else { throw .disallowedSelector(location + ".selector") }
        guard let template = ready.contains else { return }
        guard !template.isEmpty, template.utf8.count <= maximumReadyContainsLength,
              let pieces = Template.parse(template, literal: { $0 >= 0x20 && $0 <= 0x7E })
        else { throw .disallowedReady(location + ".contains") }
        var placeholders = 0
        for case .placeholder in pieces { placeholders += 1 }
        guard placeholders <= maximumReadyPlaceholders else { throw .disallowedReady(location + ".contains") }
    }

    /// A path prefix: 1 to ``maximumPathPrefixLength`` characters, starting with `/`, of ASCII letters, digits and
    /// `_ - . ~ /` only.
    private static func isPathPrefix(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty, bytes.count <= maximumPathPrefixLength, bytes[0] == 0x2F else { return false }
        return bytes.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x5F || byte == 0x2D || byte == 0x2E || byte == 0x7E || byte == 0x2F
        }
    }

    // MARK: Fetch recipes

    /// Checks a fetch recipe, throwing the first reason it must not be used.
    ///
    /// The order is: the path, then the query (count, then each name and value), then the headers
    /// (``FetchRecipe/headerFields(allowed:)``).
    ///
    /// - Parameters:
    ///   - recipe: The recipe.
    ///   - parameters: The names of the parameters the consumer will supply. Every placeholder must be one of them; a
    ///     parameter that no placeholder uses is not an error.
    ///   - allowedHeaders: The header names the consumer allows (compared without regard to case). Names that rules
    ///     may never send are refused whether or not they are listed.
    /// - Throws: ``ExtractionRejection/disallowedPath(_:)``, ``ExtractionRejection/disallowedQuery(_:)``,
    ///   ``ExtractionRejection/undeclaredPlaceholder(_:)``, ``ExtractionRejection/tooManyEntries(_:)``,
    ///   ``ExtractionRejection/disallowedHeader(_:)``, ``ExtractionRejection/disallowedHeaderValue(_:)`` or
    ///   ``ExtractionRejection/duplicateName(_:)``.
    public static func validate(
        _ recipe: FetchRecipe,
        parameters: Set<String>,
        allowedHeaders: Set<String>
    ) throws(ExtractionRejection) {
        _ = try expandedTarget(of: recipe, parameters: parameters)
        _ = try checkedHeaders(recipe.headers, allowed: allowedHeaders)
    }

    /// The parsed path and query of `recipe`, after the checks of ``validate(_:parameters:allowedHeaders:)`` that concern
    /// them (everything except the headers).
    static func expandedTarget(
        of recipe: FetchRecipe,
        parameters: Set<String>
    ) throws(ExtractionRejection) -> (path: [Template.Piece], query: [(name: String, value: [Template.Piece])]) {
        let path = try pathPieces(recipe.path)
        try requireDeclared(path, in: parameters)
        guard recipe.query.count <= maximumQueryItems else { throw .tooManyEntries("query") }
        var query: [(name: String, value: [Template.Piece])] = []
        for (index, item) in recipe.query.enumerated() {
            guard isQueryName(item.name) else { throw .disallowedQuery("query[\(index)].name") }
            guard item.value.utf8.count <= maximumQueryValueLength,
                  let pieces = Template.parse(item.value, literal: isQueryValueCharacter)
            else { throw .disallowedQuery("query[\(index)].value") }
            try requireDeclared(pieces, in: parameters)
            query.append((item.name, pieces))
        }
        return (path, query)
    }

    private static func requireDeclared(_ pieces: [Template.Piece], in parameters: Set<String>) throws(ExtractionRejection) {
        for case .placeholder(let name) in pieces where !parameters.contains(name) {
            throw .undeclaredPlaceholder(name)
        }
    }

    /// The longest query value template, in characters.
    static let maximumQueryValueLength = 128
    /// The longest query name, in characters.
    static let maximumQueryNameLength = 64
    /// The longest header name, in characters.
    static let maximumHeaderNameLength = 64

    // MARK: Paths

    private static func pathPieces(_ path: String) throws(ExtractionRejection) -> [Template.Piece] {
        guard !path.isEmpty else { throw .disallowedPath("empty") }
        guard path.utf8.count <= maximumPathLength else { throw .disallowedPath("length") }
        guard path.utf8.first == UInt8(ascii: "/") else { throw .disallowedPath("notAbsolute") }
        guard let pieces = Template.parse(path, literal: isPathCharacter) else {
            // Say whether the template or a character is at fault.
            throw .disallowedPath(Template.parse(path, literal: { _ in true }) == nil ? "placeholder" : "character")
        }
        var segments: [String] = [""]
        for piece in pieces {
            switch piece {
            case .literal(let text):
                for byte in text.utf8 {
                    if byte == UInt8(ascii: "/") { segments.append("") } else { segments[segments.count - 1].unicodeScalars.append(Unicode.Scalar(byte)) }
                }
            case .placeholder:
                segments[segments.count - 1].unicodeScalars.append("*")
            }
        }
        // segments[0] is the empty text before the leading slash; the last may be empty (a trailing slash).
        for segment in segments.dropFirst().dropLast() where segment.isEmpty { throw .disallowedPath("emptySegment") }
        for segment in segments where segment == "." || segment == ".." { throw .disallowedPath("dotSegment") }
        return pieces
    }

    static func isPathCharacter(_ byte: UInt8) -> Bool {
        isUnreserved(byte) || byte == UInt8(ascii: "/")
    }

    static func isQueryValueCharacter(_ byte: UInt8) -> Bool {
        isUnreserved(byte) || byte == UInt8(ascii: ",") || byte == UInt8(ascii: ":") || byte == UInt8(ascii: "/")
    }

    static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
            true
        default:
            false
        }
    }

    private static func isQueryName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maximumQueryNameLength, isLetter(first) else { return false }
        return bytes.allSatisfy { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "~") }
    }

    // MARK: Headers

    /// Names a rule may never set, whatever the consumer allows: a credential, routing, or the framing of the message.
    static let forbiddenHeaders: Set<String> = [
        "cookie", "authorization", "host", "proxy-authorization", "set-cookie", "content-length", "transfer-encoding",
        // Hop-by-hop and expectation headers steer the connection or the framing of the message, like the ones above.
        "connection", "keep-alive", "te", "trailer", "upgrade", "expect",
    ]
    /// Prefixes of names a rule may never set.
    static let forbiddenHeaderPrefixes = ["proxy-", "sec-"]

    static func isForbiddenHeader(lowercased name: String) -> Bool {
        forbiddenHeaders.contains(name) || forbiddenHeaderPrefixes.contains { name.hasPrefix($0) }
    }

    /// The headers of `fields`, each checked, in order.
    static func checkedHeaders(
        _ fields: [FetchRecipe.Field],
        allowed: Set<String>
    ) throws(ExtractionRejection) -> [FetchRecipe.Field] {
        guard fields.count <= maximumHeaders else { throw .tooManyEntries("headers") }
        let allowedLowercased = Set(allowed.map { $0.lowercased() })
        var seen = Set<String>()
        for field in fields {
            let shown = RecipeCodec.echo(field.name)
            guard isHeaderToken(field.name) else { throw .disallowedHeader(shown) }
            let lowercased = field.name.lowercased()
            guard !isForbiddenHeader(lowercased: lowercased) else { throw .disallowedHeader(shown) }
            guard allowedLowercased.contains(lowercased) else { throw .disallowedHeader(shown) }
            guard isHeaderValue(field.value) else { throw .disallowedHeaderValue(shown) }
            guard seen.insert(lowercased).inserted else { throw .duplicateName(shown) }
        }
        return fields
    }

    private static func isHeaderToken(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maximumHeaderNameLength, isLetter(first) else { return false }
        return bytes.allSatisfy { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "-") }
    }

    /// Printable ASCII only (so no CR, LF, tab or other control character and nothing non-ASCII), bounded, and no brace:
    /// a header is never a template, so a brace would only mislead.
    private static func isHeaderValue(_ value: String) -> Bool {
        guard value.utf8.count <= maximumHeaderValueLength else { return false }
        return value.utf8.allSatisfy { $0 >= 0x20 && $0 <= 0x7E && $0 != UInt8(ascii: "{") && $0 != UInt8(ascii: "}") }
    }

    // MARK: Names

    /// A letter, then letters, digits or underscores, at most `maximumLength` characters in all.
    static func isIdentifier(_ name: String, maximumLength: Int) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maximumLength, isLetter(first) else { return false }
        return bytes.allSatisfy { isLetter($0) || isDigit($0) || $0 == UInt8(ascii: "_") }
    }

    static func isLetter(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z")) || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
    }

    static func isDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }
}

/// A template with `{name}` placeholders, parsed into literal text and placeholders.
enum Template {
    /// One part of a template.
    enum Piece: Equatable {
        /// Text copied as written. Every byte passed the caller's character test.
        case literal(String)
        /// A parameter to substitute. The name is a valid identifier of at most 32 characters.
        case placeholder(String)
    }

    /// The most placeholders in one template.
    static let maximumPlaceholders = 16

    /// Parses `text`, or returns `nil` if a brace is unmatched, nested or empty, a placeholder name is not an identifier of
    /// at most 32 characters, there are more than ``maximumPlaceholders``, or a literal byte fails `literal`.
    static func parse(_ text: String, literal isAllowed: (UInt8) -> Bool) -> [Piece]? {
        var pieces: [Piece] = []
        var current: [UInt8] = []
        var inPlaceholder = false
        var name: [UInt8] = []
        var placeholders = 0
        func flush() {
            if !current.isEmpty {
                pieces.append(.literal(String(decoding: current, as: UTF8.self)))
                current.removeAll(keepingCapacity: true)
            }
        }
        for byte in text.utf8 {
            if inPlaceholder {
                switch byte {
                case UInt8(ascii: "}"):
                    let identifier = String(decoding: name, as: UTF8.self)
                    guard RecipeValidator.isIdentifier(identifier, maximumLength: 32) else { return nil }
                    flush()
                    pieces.append(.placeholder(identifier))
                    inPlaceholder = false
                case UInt8(ascii: "{"):
                    return nil
                default:
                    name.append(byte)
                    guard name.count <= 32 else { return nil }
                }
            } else if byte == UInt8(ascii: "{") {
                placeholders += 1
                guard placeholders <= maximumPlaceholders else { return nil }
                inPlaceholder = true
                name.removeAll(keepingCapacity: true)
            } else {
                guard byte != UInt8(ascii: "}"), isAllowed(byte) else { return nil }
                current.append(byte)
            }
        }
        guard !inPlaceholder else { return nil }
        flush()
        return pieces
    }
}
