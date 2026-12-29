/// Why one evaluation of a rule set produced no value.
///
/// A failure names *what* went wrong and, where a rule is responsible, the **label** the rule's signer chose. It never
/// carries text taken from an input document: a page can contain anything, and a failure is logged, displayed and
/// stored by consumers that cannot be expected to treat it as hostile.
///
/// ## Mapping from the bounded JSON reader
///
/// ``BoundedJSON`` reports a document that exceeds the byte, depth, node, string or number-length limit as
/// ``inputTooLarge``: each is "the input is bigger than the consumer allowed", and the failure vocabulary has no
/// separate case for depth or node count. A document that is not valid RFC 8259 JSON is ``inputMalformed``.
public enum ExtractionFailure: Error, Sendable, Equatable {
    /// The input exceeded a size limit: its byte length, its nesting depth, its node count, or the length of one
    /// string or number.
    case inputTooLarge
    /// The input is not valid JSON (or contains a duplicate member name where duplicates are refused).
    case inputMalformed
    /// A program parameter the caller did not supply. The associated value is the parameter's declared name.
    case parameterMissing(String)
    /// A required value was absent. The associated value is a label chosen by the rule's signer.
    case missing(label: String)
    /// A value was present but could not be coerced to what the schema needs. The label is rule data.
    case wrongType(label: String)
    /// Evaluation used more fuel than the consumer allowed, or built more output than the consumer allowed. There is
    /// no partial output.
    case budgetExceeded
    /// The program ended the evaluation on purpose with a named outcome that is neither a value nor "missing", for
    /// example "sign in needed". The name is one the consumer declared when it built the ``Extractor``, so the
    /// consumer maps each to an error of its own; rules cannot invent a signal the consumer does not handle.
    case signal(String)
}

/// Why a rule set must not be used.
///
/// Raised while validating a program, before anything is evaluated, so a rejected update never replaces working
/// rules. Associated values are rule data (names, labels, paths), never input text.
public enum ExtractionRejection: Error, Sendable, Equatable {
    /// The program is not strictly decodable: a repeated member, or the wrong shape.
    case malformedProgram
    /// An operation this version of the language does not know, typically from a newer language version.
    case unknownOperation(String)
    /// The program has more nodes than the limits allow.
    case tooLarge
    /// The program nests deeper than the limits allow.
    case tooDeep
    /// Iterating operators are nested more deeply than the limits allow.
    case tooNested
    /// The program's output does not have the shape the consumer's schema requires, at the given path.
    case outputDoesNotMatchSchema(path: String)
    /// A URL template carries a scheme or a host, which rules may never name.
    case disallowedURL(label: String)
    /// A header name that is not a plain token, that rules may never send (`Cookie`, `Authorization`, `Host` and the
    /// others listed in ``FetchRecipe/headerFields(allowed:)``), or that the consumer did not allow-list. The associated
    /// value is the name as written, cut to 64 characters.
    case disallowedHeader(String)
    /// A selector outside the permitted language (see ``RecipeValidator``). The associated value is the selector's
    /// location (`jsonBlocks[1]`, `reads[0].excluding[2]`), never its text.
    case disallowedSelector(String)
    /// A golden case did not produce its expected result, so the rule set is refused.
    case goldenCaseFailed(name: String)
    /// A page or fetch recipe is not strictly decodable: an unknown, missing or repeated member, or a member of the
    /// wrong type.
    case malformedRecipe
    /// A DOM read the fixed collector does not perform: a read kind that is not on the allow-list (the associated value
    /// is what was written, cut to 64 characters), or, as the read's name, an attribute read that carries exclusions.
    case disallowedRead(String)
    /// A named-attribute read whose attribute is missing, is not on the closed ``DOMAttribute`` list, is of the wrong JSON
    /// type, or is given to a read kind that does not take one. From the validator the associated value is the location
    /// (`reads[2].attribute`); from decoding, which has no list index, it is the read's name cut to 64 characters. Never
    /// page text. Added in 1.1.0: a 1.0.0 library meets such a recipe as ``malformedRecipe``.
    case disallowedAttribute(String)
    /// A readiness list or condition that is not acceptable: an empty list, a condition with neither or both of `selector`
    /// and `pathPrefix`, a `contains` with a `pathPrefix`, a `pathPrefix` that is not 1 to 128 characters of letters,
    /// digits and `_ - . ~ /` starting with `/`, or a `contains` template that is empty, over 128 characters, not
    /// printable ASCII, or has a malformed or an over-numerous (more than 4) placeholder. The associated value is the
    /// location (`ready`, `ready[1]`, `ready[0].pathPrefix`, `ready[2].contains`), never the text. (A list of more than 8
    /// is ``tooManyEntries(_:)`` with `ready`, and a bad selector is ``disallowedSelector(_:)`` with `ready[0].selector`.)
    case disallowedReady(String)
    /// A page recipe whose `ready` is a single object, the form that was written before readiness became a list of
    /// conditions any of which suffices. It is refused rather than read as a one-element list, so that no recipe file
    /// is silently interpreted differently from how it was written: write `"ready": [ { ... } ]`.
    case obsoleteReadyForm
    /// A name that is not a letter followed by up to 31 letters, digits or underscores. The associated value says where
    /// (`reads[2].name`), never what the name was.
    case disallowedName(String)
    /// A name used twice where names must be unique (the second spelling, as written, cut to 64 characters).
    case duplicateName(String)
    /// A list longer than the recipe grammar allows. The associated value is the list's location (`reads`,
    /// `reads[0].excluding`).
    case tooManyEntries(String)
    /// A path template that is not within the safe set. The associated value names the reason: `empty`, `notAbsolute`,
    /// `length`, `emptySegment`, `dotSegment`, `character` or `placeholder`.
    case disallowedPath(String)
    /// A query name or value template outside the safe set. The associated value is the location
    /// (`query[1].value`).
    case disallowedQuery(String)
    /// A header value that is not printable ASCII, is too long, or contains a placeholder. The associated value is the
    /// header's name.
    case disallowedHeaderValue(String)
    /// A placeholder that the consumer did not declare as a parameter (or, when building a URL, supply). The associated
    /// value is the placeholder's name.
    case undeclaredPlaceholder(String)
    /// A parameter value that would change the shape of a URL: too long, empty or a dot segment where it fills a whole
    /// path segment. The associated value is the parameter's name.
    case unsafeParameterValue(String)
    /// The URL a recipe built does not have the scheme and host the consumer pinned, or could not be built at all.
    case urlNotOnPinnedHost
}
