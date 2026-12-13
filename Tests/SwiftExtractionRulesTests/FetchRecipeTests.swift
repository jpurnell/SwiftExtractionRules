import Foundation
import Testing
@testable import SwiftExtractionRules

/// The URL a recipe builds on the pinned host, or the rejection. Never throws.
func built(
    _ recipe: FetchRecipe,
    _ parameters: [String: String] = [:],
    scheme: String = "https",
    host: String = "api.example.test"
) -> Result<URL, ExtractionRejection> {
    do throws(ExtractionRejection) {
        return .success(try recipe.url(scheme: scheme, host: host, parameters: parameters))
    } catch {
        return .failure(error)
    }
}

@Suite("Percent-encoding (RFC 3986): known answers")
struct PercentEncodingTests {
    @Test("only the unreserved characters pass; every other byte is %XX in upper case")
    func knownAnswers() {
        #expect(PercentEncoding.encode("a b/c?d#e") == "a%20b%2Fc%3Fd%23e")
        #expect(PercentEncoding.encode("%") == "%25")
        #expect(PercentEncoding.encode("\u{e9}") == "%C3%A9")
        #expect(PercentEncoding.encode("\u{1F600}") == "%F0%9F%98%80")
        #expect(PercentEncoding.encode("AZaz09-._~") == "AZaz09-._~")
        #expect(PercentEncoding.encode("") == "")
        #expect(PercentEncoding.encode("%2e%2e") == "%252e%252e")
        #expect(PercentEncoding.encode("..") == "..")
    }

    @Test("every reserved and unsafe ASCII character is encoded, one by one")
    func everyReservedCharacter() {
        let encoded: [Character: String] = [
            " ": "%20", "!": "%21", "\"": "%22", "#": "%23", "$": "%24", "%": "%25", "&": "%26", "'": "%27", "(": "%28",
            ")": "%29", "*": "%2A", "+": "%2B", ",": "%2C", "/": "%2F", ":": "%3A", ";": "%3B", "<": "%3C", "=": "%3D",
            ">": "%3E", "?": "%3F", "@": "%40", "[": "%5B", "\\": "%5C", "]": "%5D", "^": "%5E", "`": "%60", "{": "%7B",
            "|": "%7C", "}": "%7D", "\n": "%0A", "\r": "%0D", "\t": "%09", "\u{0}": "%00", "\u{7f}": "%7F",
        ]
        for (character, expected) in encoded {
            #expect(PercentEncoding.encode(String(character)) == expected, "\(expected)")
        }
        for byte in UInt8(0)...UInt8(127) {
            let scalar = Unicode.Scalar(byte)
            let character = Character(scalar)
            let unreserved = character.isASCII && (character.isLetter || character.isNumber || "-._~".contains(character))
            #expect((PercentEncoding.encode(String(character)) == String(character)) == unreserved, "byte \(byte)")
        }
    }
}

@Suite("FetchRecipe.url: building on the consumer's host")
struct FetchURLTests {
    @Test("a value is encoded into one path segment and the URL is on the pinned host")
    func knownURL() throws {
        let url = try built(fetchRecipe(path: "/items/{code}/", query: [("lang", "en"), ("n", "{code}")]), ["code": "a b/c?d#e"]).get()
        #expect(url.absoluteString == "https://api.example.test/items/a%20b%2Fc%3Fd%23e/?lang=en&n=a%20b%2Fc%3Fd%23e")
        #expect(url.host(percentEncoded: false) == "api.example.test")
        #expect(url.scheme == "https")
    }

    @Test("a plain path has no query part when the recipe has none")
    func noQuery() throws {
        let url = try built(fetchRecipe(path: "/v1/feed", query: []), [:]).get()
        #expect(url.absoluteString == "https://api.example.test/v1/feed")
    }

    @Test("a value that looks like a dot segment stays inside its segment, or is refused if it would be one")
    func dotValues() throws {
        // Joined to other characters a dot value is ordinary text.
        let joined = try built(fetchRecipe(path: "/x/a{code}b"), ["code": ".."]).get()
        #expect(joined.absoluteString == "https://api.example.test/x/a..b")
        // Percent-escapes in a value are escaped themselves: %2e%2e is text, never a dot segment.
        let escaped = try built(fetchRecipe(path: "/x/{code}/y"), ["code": "%2e%2e"]).get()
        #expect(escaped.absoluteString == "https://api.example.test/x/%252e%252e/y")
        // A value that makes a whole segment "." or ".." would be a dot segment to a client or a server: refused.
        for value in ["..", ".", ""] {
            #expect(built(fetchRecipe(path: "/x/{code}/y"), ["code": value]) == .failure(.unsafeParameterValue("code")), "\(value)")
        }
        #expect(built(fetchRecipe(path: "/x/.{code}"), ["code": "."]) == .failure(.unsafeParameterValue("code")))
        // In a query value, dots and the empty value are harmless.
        #expect(throws: Never.self) { try built(fetchRecipe(path: "/x", query: [("q", "{code}")]), ["code": ".."]).get() }
        #expect(throws: Never.self) { try built(fetchRecipe(path: "/x", query: [("q", "{code}")]), ["code": ""]).get() }
    }

    @Test("a value over 1024 bytes is refused; 1024 is accepted")
    func valueLength() {
        #expect(throws: Never.self) { try built(fetchRecipe(path: "/x/{code}"), ["code": String(repeating: "a", count: 1024)]).get() }
        #expect(built(fetchRecipe(path: "/x/{code}"), ["code": String(repeating: "a", count: 1025)]) == .failure(.unsafeParameterValue("code")))
        // Bytes, not characters: 513 two-byte characters are 1026 bytes.
        #expect(built(fetchRecipe(path: "/x/{code}"), ["code": String(repeating: "\u{e9}", count: 513)]) == .failure(.unsafeParameterValue("code")))
    }

    @Test("a placeholder with no value is refused, and an extra value is ignored")
    func missingValue() throws {
        #expect(built(fetchRecipe(path: "/x/{code}"), [:]) == .failure(.undeclaredPlaceholder("code")))
        #expect(throws: Never.self) { try built(fetchRecipe(path: "/x/{code}"), ["code": "a", "extra": "b"]).get() }
    }

    @Test("a recipe that the validator would refuse never builds a URL")
    func invalidRecipeNeverBuilds() {
        #expect(built(fetchRecipe(path: "/a/../b"), [:]) == .failure(.disallowedPath("dotSegment")))
        #expect(built(fetchRecipe(path: "//evil.test/x"), [:]) == .failure(.disallowedPath("emptySegment")))
        #expect(built(fetchRecipe(path: "/x", query: [("a b", "c")]), [:]) == .failure(.disallowedQuery("query[0].name")))
    }

    @Test("the pinned host is asserted on the result: a host that would parse as another is refused")
    func hostEqualityAsserted() {
        let recipe = fetchRecipe(path: "/x")
        #expect(built(recipe, [:], host: "api.example.test") != .failure(.urlNotOnPinnedHost))
        for host in ["evil.test@api.example.test", "api.example.test@evil.test", "api.example.test:8080", "api.example.test/x", "a.test?x", "a.test#x", "", " ", "a b.test",
                     "api%2Eexample.test", "api%65xample.test", "api.example.test%20", "api.example.test%00"] {
            #expect(built(recipe, [:], host: host) == .failure(.urlNotOnPinnedHost), "\(host.debugDescription)")
        }
        // The host comparison is exact apart from ASCII case, which a host does not distinguish.
        #expect(throws: Never.self) { try built(recipe, [:], host: "API.Example.Test").get() }
    }

    @Test("a scheme that would not survive into the URL is refused")
    func schemeAsserted() {
        let recipe = fetchRecipe(path: "/x")
        #expect(built(recipe, [:], scheme: "") == .failure(.urlNotOnPinnedHost))
        #expect(built(recipe, [:], scheme: "ht tp") == .failure(.urlNotOnPinnedHost))
        #expect(built(recipe, [:], scheme: "https://evil.test/") == .failure(.urlNotOnPinnedHost))
    }

    @Test("the result carries no userinfo, no port, no fragment, whatever a value holds")
    func noUserinfoNoFragment() throws {
        for value in ["a@b", "u:p@h", "#frag", "x#y", "?z=1", "/..", "\\evil", "a:b", "//evil.test", "evil.test:80/"] {
            let url = try built(fetchRecipe(path: "/x/{code}", query: [("q", "{code}")]), ["code": value]).get()
            #expect(url.host(percentEncoded: false) == "api.example.test", "\(value)")
            #expect(url.user(percentEncoded: true) == nil)
            #expect(url.password(percentEncoded: true) == nil)
            #expect(url.port == nil)
            #expect(url.fragment(percentEncoded: true) == nil)
        }
    }
}

@Suite("FetchRecipe.headerFields: what a rule may send")
struct HeaderFieldTests {
    static let forbidden = [
        "Cookie", "Authorization", "Host", "Proxy-Authorization", "Set-Cookie", "Content-Length", "Transfer-Encoding",
        "Proxy-Connection", "Proxy-Foo", "Sec-Fetch-Mode", "Sec-WebSocket-Key", "Sec-Ch-Ua", "Sec-",
        // Hop-by-hop and expectation headers: they steer the connection or the framing, like Transfer-Encoding.
        "Connection", "Keep-Alive", "TE", "Trailer", "Upgrade", "Expect", "connection", "UPGRADE",
    ]

    private func fields(_ headers: [(String, String)], allowed: Set<String>) -> Result<[FetchRecipe.Field], ExtractionRejection> {
        do throws(ExtractionRejection) {
            return .success(try fetchRecipe(path: "/x", headers: headers).headerFields(allowed: allowed))
        } catch {
            return .failure(error)
        }
    }

    @Test("allowed headers are returned in order, with the values as written")
    func allowedReturned() throws {
        let result = try fields([("Accept", "application/json"), ("x-requested-with", "fetch")], allowed: ["accept", "X-Requested-With"]).get()
        #expect(result == [FetchRecipe.Field(name: "Accept", value: "application/json"), FetchRecipe.Field(name: "x-requested-with", value: "fetch")])
        #expect(try fields([], allowed: []).get() == [])
    }

    @Test("a name not on the consumer's list is refused")
    func notListed() {
        #expect(fields([("Accept", "x")], allowed: []) == .failure(.disallowedHeader("Accept")))
        #expect(fields([("Accept", "x"), ("X-Other", "y")], allowed: ["Accept"]) == .failure(.disallowedHeader("X-Other")))
    }

    @Test("a forbidden name is refused even when the consumer lists it, in any case")
    func forbiddenEvenIfListed() {
        for name in Self.forbidden {
            for variant in [name, name.lowercased(), name.uppercased()] {
                let result = fields([(variant, "v")], allowed: Set([name, name.lowercased(), name.uppercased(), variant]))
                #expect(result == .failure(.disallowedHeader(variant)), "\(variant)")
            }
        }
    }

    @Test("names that merely resemble a forbidden one are judged on their own")
    func resemblance() {
        for name in ["Hosting", "X-Cookie", "Cookies", "Authorization2", "Secure", "Proxy", "Sec", "Content-Type", "Accept"] {
            #expect(fields([(name, "v")], allowed: [name]) == .success([FetchRecipe.Field(name: name, value: "v")]), "\(name)")
        }
    }

    @Test("a value is printable ASCII, bounded, and holds no CR or LF")
    func valueRules() {
        for value in ["a\r\nX-Injected: 1", "a\nb", "a\rb", "a\u{0}b", "a\tb", "a\u{7f}", "caf\u{e9}", "\u{1F600}", "{code}", "a{b", String(repeating: "a", count: 257)] {
            #expect(fields([("Accept", value)], allowed: ["Accept"]) == .failure(.disallowedHeaderValue("Accept")), "\(value.debugDescription)")
        }
        for value in ["", " ", "a b", "text/html, application/json;q=0.9", "~!@#$%^&*()_+-=[]\\|;':\",./<>?", String(repeating: "a", count: 256)] {
            #expect(fields([("Accept", value)], allowed: ["Accept"]) == .success([FetchRecipe.Field(name: "Accept", value: value)]), "\(value.debugDescription)")
        }
    }

    @Test("a name must be a token: letters, digits and hyphens, starting with a letter, at most 64")
    func nameShape() {
        for name in ["", "1a", "a b", "a:b", "a_b", "a\r\n", "Acc\u{e9}pt", "A" + String(repeating: "b", count: 64)] {
            #expect(fields([(name, "v")], allowed: [name]) == .failure(.disallowedHeader(String(name.prefix(64)))), "\(name.debugDescription)")
        }
        let longest = "A" + String(repeating: "b", count: 63)
        #expect(fields([(longest, "v")], allowed: [longest]) == .success([FetchRecipe.Field(name: longest, value: "v")]))
    }

    @Test("the validator applies the same rules")
    func validatorAppliesThem() {
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: [("Cookie", "a=b")]), allowed: ["Cookie"]) == .disallowedHeader("Cookie"))
        #expect(fetchRejection(fetchRecipe(path: "/x", headers: [("Accept", "a\nb")])) == .disallowedHeaderValue("Accept"))
    }
}

@Suite("FetchRecipe.url: seeded property test")
struct FetchURLPropertyTests {
    /// The seed is printed so that a failure reproduces.
    static let seed: UInt64 = 0x5EED_F00D_2026_1213

    private static let alphabet: [String] = [
        "a", "Z", "7", "-", "_", ".", "~", " ", "/", "?", "#", "%", "\\", "@", ":", "&", "=", ";", "+", ",", "'", "\"", "<", ">",
        "{", "}", "[", "]", "|", "^", "`", "\u{e9}", "\u{4E2D}", "\u{1F600}", "\n", "\r", "\t", "\u{0}", "%2e", "%2F", "..", "../", "//",
    ]

    private static func randomValue(_ generator: inout SeededGenerator) -> String {
        let length = Int.random(in: 0...12, using: &generator)
        return (0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] }.joined()
    }

    private static func randomRecipe(_ generator: inout SeededGenerator, names: [String]) -> (FetchRecipe, segments: Int) {
        let segmentPool = ["a", "items", "v1", "x-y", "a.b", "k_1", "~t"]
        let segmentCount = Int.random(in: 0...5, using: &generator)
        var path = ""
        for _ in 0..<segmentCount {
            var segment = ""
            let pieces = Int.random(in: 1...3, using: &generator)
            for _ in 0..<pieces {
                if Bool.random(using: &generator) {
                    segment += segmentPool[Int.random(in: 0..<segmentPool.count, using: &generator)]
                } else {
                    segment += "{" + names[Int.random(in: 0..<names.count, using: &generator)] + "}"
                }
            }
            path += "/" + segment
        }
        let trailing = segmentCount == 0 || Bool.random(using: &generator)
        if trailing { path += "/" }
        let queryCount = Int.random(in: 0...4, using: &generator)
        var query: [FetchRecipe.Field] = []
        for index in 0..<queryCount {
            let value = Bool.random(using: &generator) ? "{" + names[Int.random(in: 0..<names.count, using: &generator)] + "}" : "lit,\(index)"
            query.append(FetchRecipe.Field(name: "q\(index)", value: value))
        }
        let slashes = path.filter { $0 == "/" }.count
        return (FetchRecipe(path: path, query: query, headers: []), slashes)
    }

    @Test("for random recipes and hostile values, the URL stays on the pinned host and scheme with the template's segments")
    func invariants() throws {
        print("FetchURLPropertyTests seed: \(Self.seed)")
        var generator = SeededGenerator(seed: Self.seed)
        let names = ["p", "q", "r", "code"]
        var built = 0
        var refused = 0
        for iteration in 0..<3_000 {
            let (recipe, slashes) = Self.randomRecipe(&generator, names: names)
            var parameters: [String: String] = [:]
            for name in names { parameters[name] = Self.randomValue(&generator) }
            let context = "seed \(Self.seed) iteration \(iteration) path \(recipe.path) parameters \(parameters)"
            let url: URL
            do throws(ExtractionRejection) {
                url = try recipe.url(scheme: "https", host: "api.example.test", parameters: parameters)
            } catch {
                // The only reason a valid template with these values may be refused is a value that makes a segment
                // empty or a dot segment, or a value too long (none is here).
                #expect(error == .unsafeParameterValue("p") || error == .unsafeParameterValue("q")
                    || error == .unsafeParameterValue("r") || error == .unsafeParameterValue("code"), "\(context): \(error)")
                refused += 1
                continue
            }
            built += 1
            #expect(url.host(percentEncoded: false) == "api.example.test", "\(context)")
            #expect(url.scheme == "https", "\(context)")
            #expect(url.user(percentEncoded: true) == nil, "\(context)")
            #expect(url.password(percentEncoded: true) == nil, "\(context)")
            #expect(url.port == nil, "\(context)")
            #expect(url.fragment(percentEncoded: true) == nil, "\(context)")
            let path = url.path(percentEncoded: true)
            #expect(path.filter { $0 == "/" }.count == slashes, "\(context): \(path)")
            #expect(!path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().dropLast().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) || path == "/", "\(context): \(path)")
            let text = url.absoluteString
            #expect(text.hasPrefix("https://api.example.test/"), "\(context)")
            #expect(!text.contains("#"), "\(context)")
            #expect(!text.contains("\\") && !text.contains(" ") && !text.contains("@"), "\(context)")
            if let query = url.query(percentEncoded: true) {
                #expect(query.split(separator: "&", omittingEmptySubsequences: false).count == recipe.query.count, "\(context)")
                #expect(!query.contains("?"), "\(context)")
            } else {
                #expect(recipe.query.isEmpty, "\(context)")
            }
        }
        #expect(built > 1_000, "most random cases build: \(built) built, \(refused) refused")
        #expect(refused > 0, "the dot-segment and empty-value guards are exercised")
    }
}
