import Foundation

/// The attribute names a named-attribute read (``DOMRead/Kind/attribute``, ``DOMRead/Kind/attributeList``) may take.
///
/// The set is **closed**: a rule cannot read a name that is not a case here, the validator and the recipe decoder refuse
/// one with ``ExtractionRejection/disallowedAttribute(_:)``, and the collector script holds the same list and returns
/// nothing for any other name even if the validator was skipped. The list is short on purpose and every name has a
/// recorded need: the four attributes the older read kinds already read, so that a list read can return them, and the
/// four that a survey of a real page showed a rule needs (the address a post points at, the widths of a picture, and
/// its size attributes).
///
/// Never admitted, however useful: any name beginning `on` (an event handler), `style`, `srcdoc`, `formaction`,
/// `action`, `nonce`, `integrity`, `autocomplete`, `class`, `id`, `xmlns*`, any `data-*` wildcard, and any name that
/// holds a credential by convention. The value is read with `getAttribute` only (never the DOM property of the same
/// name, so no URL is resolved and nothing is coerced), returned as text and never inserted into the page.
///
/// This enum may gain cases in a minor release, as ``DOMRead/Kind`` and ``ExtractionRejection`` may.
public enum DOMAttribute: String, Sendable, Equatable, CaseIterable {
    /// The `src` attribute.
    case src
    /// The `href` attribute.
    case href
    /// The `content` attribute.
    case content
    /// The `value` attribute.
    case value
    /// The `content-href` attribute: the address a post element points at.
    case contentHref = "content-href"
    /// The `srcset` attribute: a picture's candidate addresses with their widths, as the page wrote them.
    case srcset
    /// The `width` **attribute** of an element (text such as `"640"` or `"100%"`), never the DOM property.
    case width
    /// The `height` **attribute** of an element, with the same rules as ``width``.
    case height
}

/// One thing a page recipe asks the collector to read from the loaded page.
///
/// A read has a short ``name`` (the member of the snapshot's `dom` object it fills), a CSS ``selector`` that finds
/// the element (the first match is used, except for ``Kind/attributeList``), a ``Kind`` that says what to read from it,
/// for the two named-attribute kinds the ``attribute`` to read, and, for text reads, a list of selectors to
/// ``excluding`` before the text is taken. The validator, ``RecipeValidator``, holds every part of it to a
/// closed grammar; the collector never interprets any of it as code.
public struct DOMRead: Sendable, Equatable {
    /// What a read takes from the element.
    ///
    /// The set is closed: ``text`` and ``textWithLineBreaks`` read the element's text, the four attributes on the
    /// original allow-list read only that attribute, ``attribute`` and ``attributeList`` read one attribute named from
    /// the closed list ``DOMAttribute``, and ``videoWidth`` and ``videoHeight`` read one DOM **property** of a video
    /// element. There is no way to ask for markup (`innerHTML`), for an event handler or for any other attribute or
    /// property, so a rule cannot read what the consumer's collector was not built to return.
    public enum Kind: String, Sendable, Equatable, CaseIterable {
        /// The element's text content.
        case text
        /// The element's text content with each `<br>` read as a line feed. The element is cloned and the exclusions are
        /// removed from the clone, never from the live page.
        case textWithLineBreaks
        /// The `src` attribute.
        case src
        /// The `href` attribute.
        case href
        /// The `content` attribute.
        case content
        /// The `value` attribute.
        case value
        /// The element's `videoWidth` **property** (the width of the loaded media, in pixels), as decimal text such as
        /// `"720"`. It is `"0"` for a `video` element whose media has not loaded, `null` when no element matches or the
        /// element is not a video. It is never the attribute of that name. A program reads the number with `parseJSON`
        /// and then `asInteger`.
        case videoWidth
        /// The element's `videoHeight` **property**, with the same rules as ``videoWidth``.
        case videoHeight
        /// The attribute named by ``DOMRead/attribute``, from the first matching element: a string, or `null` when no
        /// element matches or it lacks the attribute. Requires ``DOMRead/attribute``. Has no exclusions.
        case attribute
        /// The attribute named by ``DOMRead/attribute``, from **every** matching element, in document order: an array of
        /// strings in the snapshot's `dom` (a native JSON array, not text), at most ``RecipeValidator/maximumListItems``
        /// of them. An element without the attribute is skipped, so the array holds strings only; when nothing matches
        /// it is `[]`, never `null`. Requires ``DOMRead/attribute``. Has no exclusions.
        case attributeList

        /// Whether this kind reads an attribute rather than text or a property. True for the four fixed attributes and for
        /// ``attribute`` and ``attributeList``, so the rule that an attribute read has no exclusions covers all of them.
        public var isAttribute: Bool {
            switch self {
            case .text, .textWithLineBreaks, .videoWidth, .videoHeight: false
            case .src, .href, .content, .value, .attribute, .attributeList: true
            }
        }

        /// Whether this kind reads a DOM property (``videoWidth`` and ``videoHeight``) rather than text or an attribute.
        public var isProperty: Bool {
            switch self {
            case .videoWidth, .videoHeight: true
            case .text, .textWithLineBreaks, .src, .href, .content, .value, .attribute, .attributeList: false
            }
        }

        /// Whether this kind takes its attribute from ``DOMRead/attribute`` (``attribute`` and ``attributeList``).
        var isNamedAttribute: Bool { self == .attribute || self == .attributeList }

        /// Whether this kind returns every match, as an array, rather than the first match.
        var isList: Bool { self == .attributeList }
    }

    /// The identifier under which the value appears in the snapshot's `dom` object.
    public var name: String
    /// The CSS selector of the element to read. The first match is used.
    public var selector: String
    /// What to read from the element.
    public var read: Kind
    /// Selectors of descendants to remove, from a clone, before the text is read. Only text reads may have any: an
    /// attribute read or a property read must have none.
    public var excluding: [String]
    /// Which attribute ``Kind/attribute`` and ``Kind/attributeList`` read. Required for those two kinds and `nil` for
    /// every other kind: the validator refuses anything else with ``ExtractionRejection/disallowedAttribute(_:)``.
    public var attribute: DOMAttribute?

    /// Creates a read of any kind but the two named-attribute kinds. Nothing is checked here: see ``RecipeValidator``.
    public init(name: String, selector: String, read: Kind, excluding: [String] = []) {
        self.name = name
        self.selector = selector
        self.read = read
        self.excluding = excluding
        self.attribute = nil
    }

    /// Creates a read that names its attribute: normally ``Kind/attribute`` or ``Kind/attributeList``. Nothing is
    /// checked here: see ``RecipeValidator``, which refuses an ``attribute`` given to any other kind.
    public init(name: String, selector: String, read: Kind, attribute: DOMAttribute, excluding: [String] = []) {
        self.name = name
        self.selector = selector
        self.read = read
        self.excluding = excluding
        self.attribute = attribute
    }
}

/// One way a loaded page can be **ready** to be read: an element of a ``PageRecipe``'s ``PageRecipe/ready`` list.
///
/// A page that fills itself in after it has loaded (late hydration) is read too early by a collector that always answers,
/// and a page such as a login page never carries the data at all. A recipe therefore lists the ways a page may be ready,
/// **any one of which suffices**, and a reader that polls (runs ``PageCollector/script`` again until it returns something)
/// waits for one. Every condition is data, checked by ``RecipeValidator``, and has **exactly one** of ``selector`` and
/// ``pathPrefix``:
///
/// - A **selector condition** holds when at least one element matched by ``selector`` exists (at most the first 256 matches
///   are examined) and, if ``contains`` is present, the text content of at least one of those elements includes it. The
///   test is a plain, case-sensitive substring test: no regular expression, no wildcard, no normalisation. ``contains`` is
///   a template: each `{name}` is replaced, by plain string replacement and in one pass, with the value of the parameter
///   `name` that the consumer gave to ``PageCollector/arguments(for:parameters:)``. A placeholder with no value, and any
///   parameter value over 256 characters, mean the condition does not hold.
/// - A **path condition** holds when the page's `location.pathname` **begins with** ``pathPrefix``: a plain,
///   case-sensitive prefix test (so `/accounts/login` matches `/accounts/loginx` too), with no regular expression and no
///   placeholders. It reads no DOM at all. ``contains`` is not allowed with it.
public struct ReadyCondition: Sendable, Equatable {
    /// The CSS selector of the elements to look for, for a selector condition; `nil` for a path condition. It obeys the
    /// same rules as every other selector in a recipe.
    public var selector: String?
    /// The text one of the elements must contain, as a template of 1 to 128 printable ASCII characters with at most 4
    /// `{name}` placeholders; `nil` means that the existence of a matching element is enough. Only with ``selector``.
    public var contains: String?
    /// The prefix of the page's path (`location.pathname`), for a path condition; `nil` for a selector condition. 1 to
    /// 128 characters, starting with `/`, of ASCII letters, digits and `_ - . ~ /` only. The test is a plain,
    /// case-sensitive prefix test.
    public var pathPrefix: String?

    /// Creates a condition. Nothing is checked here: see ``RecipeValidator``. Give exactly one of `selector` and
    /// `pathPrefix`, and `contains` only with `selector`.
    public init(selector: String? = nil, pathPrefix: String? = nil, contains: String? = nil) {
        self.selector = selector
        self.pathPrefix = pathPrefix
        self.contains = contains
    }
}

/// What the fixed collector should read from a loaded page.
///
/// A page recipe is **data**: three lists of CSS selectors and read instructions that the consumer's own collector
/// (see ``PageCollector``) carries out, in a closed grammar the validator checks. The recipe is never run as code, and
/// its text never reaches a script as source: the collector receives it as one string argument and parses it.
///
/// The result of carrying a recipe out is one JSON value, the **snapshot**, which a program then reads with the
/// ordinary operators: see <doc:WritingExtractionRules>, "Reading a page and calling an endpoint".
///
/// ## Decoding
///
/// ``init(parsing:limits:)`` reads the bytes strictly (a repeated member is refused) and ``init(from:)`` decodes through a
/// `Decoder` (which cannot see a repeated member: see ``Program`` for the same caveat). Both refuse an unknown, missing
/// or mistyped member with ``ExtractionRejection/malformedRecipe``. Decoding checks the shape only; whether the
/// selectors, names and counts are acceptable is ``RecipeValidator/validate(_:)``, which a consumer calls from the
/// validation hook of its rules store, and which ``PageCollector/arguments(for:parameters:)`` calls again before a recipe is used.
public struct PageRecipe: Sendable, Equatable {
    /// Selectors of elements whose text content is JSON text. Each matched element contributes one string to the
    /// snapshot's `blocks`, selector by selector, in document order within a selector.
    public var jsonBlocks: [String]
    /// Selectors of elements (normally `script`) whose text content is returned raw, for the language's
    /// `stringAfterKey`. Each matched element contributes one string to the snapshot's `scripts`.
    public var scriptTexts: [String]
    /// The named reads, whose values fill the snapshot's `dom` object.
    public var reads: [DOMRead]
    /// When the page is ready to be read, or `nil` to always answer: a list of 1 to 8 conditions, **any one of which**
    /// makes the page ready, evaluated in list order and stopping at the first that holds. While none holds the collector
    /// returns `null`. See ``ReadyCondition``.
    ///
    /// In the pre-release versions this was a single condition; the single-object form is refused by decoding with
    /// ``ExtractionRejection/obsoleteReadyForm``.
    public var ready: [ReadyCondition]?

    /// Creates a recipe. Nothing is checked here: see ``RecipeValidator``.
    public init(jsonBlocks: [String] = [], scriptTexts: [String] = [], reads: [DOMRead] = [], ready: [ReadyCondition]? = nil) {
        self.jsonBlocks = jsonBlocks
        self.scriptTexts = scriptTexts
        self.reads = reads
        self.ready = ready
    }

    /// Reads a recipe from its JSON bytes, strictly.
    ///
    /// At most ``ExtractionLimits/programBytes`` bytes are read, and no string may be longer than 8,192 bytes (no valid
    /// recipe has one). A repeated member name anywhere is refused.
    ///
    /// - Throws: ``ExtractionRejection/tooLarge`` for bytes or a string over those limits,
    ///   ``ExtractionRejection/malformedRecipe`` for anything that is not exactly the recipe shape,
    ///   ``ExtractionRejection/disallowedRead(_:)`` for a read kind that is not one of ``DOMRead/Kind``.
    public init(parsing data: Data, limits: ExtractionLimits = .standard) throws(ExtractionRejection) {
        self = try RecipeCodec.page(from: try RecipeCodec.read(data, limits: limits))
    }

    /// The canonical encoding: compact JSON, every object's members in UTF-8 byte order of their names. Decoding the
    /// result gives an equal recipe, and encoding that gives the same bytes.
    public func encoded() -> Data {
        JSONWriter.data(RecipeCodec.json(self))
    }
}

/// A request a rule asks the consumer's fixed code to make: a path template, a query and some headers.
///
/// A fetch recipe never names a host or a scheme. The consumer pins both in its own code and calls
/// ``url(scheme:host:parameters:)``, which builds the URL on that host, percent-encodes every parameter value so that
/// it cannot add a path segment, a query, a fragment or userinfo, and asserts that the result is on the pinned host
/// before returning it. Headers pass through ``headerFields(allowed:)``, which refuses what a rule must never carry (a
/// credential, routing) even if the consumer lists it.
///
/// **Placeholders** are `{name}` where `name` is an identifier (a letter, then up to 31 letters, digits or
/// underscores). They are allowed in the path and in query *values*, never in query names or headers.
public struct FetchRecipe: Sendable, Equatable {
    /// A name and a value: one query item or one header.
    public struct Field: Sendable, Equatable {
        /// The name, as written.
        public var name: String
        /// The value (a template, for a query item; literal text, for a header).
        public var value: String

        /// Creates a field.
        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// The path template: starts with `/`, at most 256 characters, with `{param}` placeholders.
    public var path: String
    /// The query, in order. Names may repeat. Each value is a template with `{param}` placeholders.
    public var query: [Field]
    /// The headers, as name and literal value.
    public var headers: [Field]

    /// Creates a recipe. Nothing is checked here: see ``RecipeValidator``.
    public init(path: String, query: [Field] = [], headers: [Field] = []) {
        self.path = path
        self.query = query
        self.headers = headers
    }

    /// Reads a recipe from its JSON bytes, strictly, as ``PageRecipe/init(parsing:limits:)`` does.
    public init(parsing data: Data, limits: ExtractionLimits = .standard) throws(ExtractionRejection) {
        self = try RecipeCodec.fetch(from: try RecipeCodec.read(data, limits: limits))
    }

    /// The canonical encoding, as ``PageRecipe/encoded()``.
    public func encoded() -> Data {
        JSONWriter.data(RecipeCodec.json(self))
    }
}

extension DOMRead: Codable {
    /// Decodes a read through a `Decoder`, strictly. Throws an ``ExtractionRejection`` for an invalid one.
    public init(from decoder: any Decoder) throws {
        self = try RecipeCodec.read(from: try JSONValue(from: decoder))
    }

    /// Encodes the read as the JSON ``PageRecipe/encoded()`` writes (member order is the encoder's).
    public func encode(to encoder: any Encoder) throws {
        try RecipeCodec.json(self).encode(to: encoder)
    }
}

extension ReadyCondition: Codable {
    /// Decodes a condition through a `Decoder`, strictly. Throws an ``ExtractionRejection`` for an invalid one.
    public init(from decoder: any Decoder) throws {
        self = try RecipeCodec.ready(from: try JSONValue(from: decoder))
    }

    /// Encodes the condition as the JSON ``PageRecipe/encoded()`` writes (member order is the encoder's).
    public func encode(to encoder: any Encoder) throws {
        try RecipeCodec.json(self).encode(to: encoder)
    }
}

extension PageRecipe: Codable {
    /// Decodes a recipe through a `Decoder`, strictly. Throws an ``ExtractionRejection`` (not a `DecodingError`) for
    /// an invalid one. This route cannot detect a repeated member name: see ``Program``.
    public init(from decoder: any Decoder) throws {
        self = try RecipeCodec.page(from: try JSONValue(from: decoder))
    }

    /// Encodes the recipe as the JSON ``encoded()`` writes (member order is the encoder's).
    public func encode(to encoder: any Encoder) throws {
        try RecipeCodec.json(self).encode(to: encoder)
    }
}

extension FetchRecipe.Field: Codable {
    /// Decodes a field through a `Decoder`, strictly. Throws an ``ExtractionRejection`` for an invalid one.
    public init(from decoder: any Decoder) throws {
        self = try RecipeCodec.field(from: try JSONValue(from: decoder))
    }

    /// Encodes the field as `{"name": ..., "value": ...}`.
    public func encode(to encoder: any Encoder) throws {
        try RecipeCodec.json(self).encode(to: encoder)
    }
}

extension FetchRecipe: Codable {
    /// Decodes a recipe through a `Decoder`, strictly. Throws an ``ExtractionRejection`` for an invalid one.
    public init(from decoder: any Decoder) throws {
        self = try RecipeCodec.fetch(from: try JSONValue(from: decoder))
    }

    /// Encodes the recipe as the JSON ``encoded()`` writes (member order is the encoder's).
    public func encode(to encoder: any Encoder) throws {
        try RecipeCodec.json(self).encode(to: encoder)
    }
}
