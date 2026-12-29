import Foundation

/// The one strict decoding function for recipes over ``JSONValue``, and its inverse.
///
/// Both routes use it: the bytes route reads with the duplicate-rejecting reader, and the `Decodable` conformances hand
/// the decoder's value here. Everything here decides *shape*; what a selector, name or path may contain is the
/// validator's.
enum RecipeCodec {
    /// The longest string a recipe's JSON may hold. The grammar's longest valid string is a 256-character path or
    /// header value, so anything longer is refused before the validator sees it.
    static let maximumStringBytes = 8_192
    /// The most JSON values a recipe's bytes may hold: 16 reads of 4 exclusions each, 16 query items, 8 headers and the
    /// selector lists come to under 400, so this is generous and bounded.
    static let maximumNodes = 4_096
    /// The deepest a recipe nests: object, `reads`, a read, `excluding`, a string.
    static let maximumDepth = 6
    /// The longest text echoed back in a rejection.
    static let maximumEcho = 64

    /// `text` cut to at most ``maximumEcho`` characters, for a rejection that names rule data.
    static func echo(_ text: String) -> String { String(text.prefix(maximumEcho)) }

    // MARK: Bytes to JSON

    static func read(_ data: Data, limits: ExtractionLimits) throws(ExtractionRejection) -> JSONValue {
        var reading = limits
        reading.inputBytes = limits.programBytes
        reading.jsonDepth = maximumDepth
        reading.jsonNodes = maximumNodes
        reading.stringBytes = maximumStringBytes
        reading.inputStringBytes = maximumStringBytes
        do {
            return try BoundedJSON.read(data, limits: reading, duplicates: .reject)
        } catch {
            switch error {
            case .inputTooLarge: throw .tooLarge
            default: throw .malformedRecipe
            }
        }
    }

    // MARK: JSON to recipes

    static func page(from value: JSONValue) throws(ExtractionRejection) -> PageRecipe {
        let fields = try members(of: value, named: ["jsonBlocks", "scriptTexts", "reads"], optional: ["ready"])
        var reads: [DOMRead] = []
        for item in try array(fields["reads"]) { reads.append(try read(from: item)) }
        var ready: [ReadyCondition]?
        if let item = fields["ready"] { ready = try readyList(from: item) }
        return PageRecipe(
            jsonBlocks: try strings(fields["jsonBlocks"]),
            scriptTexts: try strings(fields["scriptTexts"]),
            reads: reads,
            ready: ready
        )
    }

    /// The `ready` member: a list of conditions. The single object that this member was before it became a list is
    /// refused with its own rejection, never read as a list of one.
    static func readyList(from value: JSONValue) throws(ExtractionRejection) -> [ReadyCondition] {
        switch value {
        case .array(let items):
            var list: [ReadyCondition] = []
            for item in items { list.append(try ready(from: item)) }
            return list
        case .object:
            throw .obsoleteReadyForm
        default:
            throw .malformedRecipe
        }
    }

    /// One condition: exactly one of `selector` and `pathPrefix`, and `contains` only with `selector`.
    static func ready(from value: JSONValue) throws(ExtractionRejection) -> ReadyCondition {
        let fields = try members(of: value, named: [], optional: ["selector", "pathPrefix", "contains"])
        var selector: String?
        var pathPrefix: String?
        var contains: String?
        if let item = fields["selector"] { selector = try string(item) }
        if let item = fields["pathPrefix"] { pathPrefix = try string(item) }
        if let item = fields["contains"] { contains = try string(item) }
        guard (selector == nil) != (pathPrefix == nil), contains == nil || selector != nil else { throw .malformedRecipe }
        return ReadyCondition(selector: selector, pathPrefix: pathPrefix, contains: contains)
    }

    static func read(from value: JSONValue) throws(ExtractionRejection) -> DOMRead {
        let fields = try members(of: value, named: ["name", "selector", "read", "excluding"], optional: ["attribute"])
        let name = try string(fields["name"])
        let kindText = try string(fields["read"])
        guard let kind = DOMRead.Kind(rawValue: kindText) else { throw .disallowedRead(echo(name)) }
        var attribute: DOMAttribute?
        if let item = fields["attribute"] {
            guard kind.isNamedAttribute, let named = DOMAttribute(rawValue: try string(item)) else { throw .disallowedAttribute(echo(name)) }
            attribute = named
        } else if kind.isNamedAttribute {
            throw .disallowedAttribute(echo(name))
        }
        var result = DOMRead(name: name, selector: try string(fields["selector"]), read: kind, excluding: try strings(fields["excluding"]))
        result.attribute = attribute
        return result
    }

    static func fetch(from value: JSONValue) throws(ExtractionRejection) -> FetchRecipe {
        let fields = try members(of: value, named: ["path", "query", "headers"])
        var query: [FetchRecipe.Field] = []
        for item in try array(fields["query"]) { query.append(try field(from: item)) }
        var headers: [FetchRecipe.Field] = []
        for item in try array(fields["headers"]) { headers.append(try field(from: item)) }
        return FetchRecipe(path: try string(fields["path"]), query: query, headers: headers)
    }

    static func field(from value: JSONValue) throws(ExtractionRejection) -> FetchRecipe.Field {
        let fields = try members(of: value, named: ["name", "value"])
        return FetchRecipe.Field(name: try string(fields["name"]), value: try string(fields["value"]))
    }

    /// The members of an object that has every one of `names`, may have any of `optional`, and nothing else; a repeated
    /// member is refused.
    private static func members(
        of value: JSONValue,
        named names: Set<String>,
        optional: Set<String> = []
    ) throws(ExtractionRejection) -> [String: JSONValue] {
        guard case .object(let members) = value, members.count >= names.count, members.count <= names.count + optional.count else {
            throw .malformedRecipe
        }
        var result: [String: JSONValue] = [:]
        for member in members {
            guard names.contains(member.name) || optional.contains(member.name), result[member.name] == nil else { throw .malformedRecipe }
            result[member.name] = member.value
        }
        guard names.allSatisfy({ result[$0] != nil }) else { throw .malformedRecipe }
        return result
    }

    private static func string(_ value: JSONValue?) throws(ExtractionRejection) -> String {
        guard case .string(let text)? = value else { throw .malformedRecipe }
        return text
    }

    private static func array(_ value: JSONValue?) throws(ExtractionRejection) -> [JSONValue] {
        guard case .array(let items)? = value else { throw .malformedRecipe }
        return items
    }

    private static func strings(_ value: JSONValue?) throws(ExtractionRejection) -> [String] {
        var result: [String] = []
        for item in try array(value) { result.append(try string(item)) }
        return result
    }

    // MARK: Recipes to JSON (members in UTF-8 byte order of their names)

    static func json(_ recipe: PageRecipe) -> JSONValue {
        var members: [JSONValue.Member] = [
            .init(name: "jsonBlocks", value: .array(recipe.jsonBlocks.map { .string($0) })),
            .init(name: "reads", value: .array(recipe.reads.map { json($0) })),
        ]
        // "ready" sorts after "reads" and before "scriptTexts" in UTF-8 byte order.
        if let ready = recipe.ready { members.append(.init(name: "ready", value: .array(ready.map { json($0) }))) }
        members.append(.init(name: "scriptTexts", value: .array(recipe.scriptTexts.map { .string($0) })))
        return .object(members)
    }

    static func json(_ ready: ReadyCondition) -> JSONValue {
        var members: [JSONValue.Member] = []
        if let contains = ready.contains { members.append(.init(name: "contains", value: .string(contains))) }
        if let pathPrefix = ready.pathPrefix { members.append(.init(name: "pathPrefix", value: .string(pathPrefix))) }
        if let selector = ready.selector { members.append(.init(name: "selector", value: .string(selector))) }
        return .object(members)
    }

    static func json(_ read: DOMRead) -> JSONValue {
        var members: [JSONValue.Member] = []
        // "attribute" sorts before "excluding" in UTF-8 byte order, and is written only when there is one, so a recipe that
        // does not use the named-attribute kinds encodes exactly as it did in 1.0.0.
        if let attribute = read.attribute { members.append(.init(name: "attribute", value: .string(attribute.rawValue))) }
        members.append(contentsOf: [
            .init(name: "excluding", value: .array(read.excluding.map { .string($0) })),
            .init(name: "name", value: .string(read.name)),
            .init(name: "read", value: .string(read.read.rawValue)),
            .init(name: "selector", value: .string(read.selector)),
        ])
        return .object(members)
    }

    static func json(_ recipe: FetchRecipe) -> JSONValue {
        .object([
            .init(name: "headers", value: .array(recipe.headers.map { json($0) })),
            .init(name: "path", value: .string(recipe.path)),
            .init(name: "query", value: .array(recipe.query.map { json($0) })),
        ])
    }

    static func json(_ field: FetchRecipe.Field) -> JSONValue {
        .object([.init(name: "name", value: .string(field.name)), .init(name: "value", value: .string(field.value))])
    }
}
