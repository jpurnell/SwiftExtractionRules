import Foundation

/// Percent-encoding as RFC 3986 section 2.1 defines it, applied to a parameter value.
///
/// Only the *unreserved* characters (`A-Z a-z 0-9 - . _ ~`) pass through. Every other byte of the value's UTF-8, which
/// includes every reserved character (`/ ? # [ ] @ : ! $ & ' ( ) * + , ; =`), the percent sign itself, the backslash,
/// every control character and every non-ASCII byte, becomes `%` and two upper-case hexadecimal digits. A value
/// therefore cannot add a path segment, start a query or a fragment, add userinfo or change the host, and a `%` in a
/// value is data and is never a second encoding.
enum PercentEncoding {
    static func encode(_ value: String) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            if RecipeValidator.isUnreserved(byte) {
                output.append(byte)
            } else {
                output.append(UInt8(ascii: "%"))
                output.append(digits[Int(byte >> 4)])
                output.append(digits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: output, as: UTF8.self)
    }
}

extension FetchRecipe {
    /// The longest parameter value a URL will carry, in UTF-8 bytes.
    public static let maximumParameterBytes = 1_024

    /// Builds the URL this recipe describes, on the scheme and host the consumer pinned in its own code.
    ///
    /// The recipe is checked first as ``RecipeValidator/validate(_:parameters:allowedHeaders:)`` checks its path and
    /// query, with the keys of `parameters` as the declared names, so a recipe that would not be accepted never builds a
    /// URL. Each placeholder is then replaced by its value percent-encoded as RFC 3986 requires: only the unreserved
    /// characters pass, so a value is always one run of characters inside the segment or query value it was placed in.
    ///
    /// Because a path segment of exactly `.` or `..` (or an empty one) would mean something else to a client or a server
    /// even though it adds no slash, a value that makes a whole segment empty, `.` or `..` is refused. A value inside a
    /// longer segment, and any value in a query, is unaffected.
    ///
    /// Finally the built URL is **asserted**: its scheme and host must equal the pinned ones (the host without regard to
    /// ASCII case), it must carry no userinfo, port or fragment, and its path and query must be exactly the text built.
    /// A pinned host that would parse as another (`evil.test@good.test`, `good.test:8080`) is therefore refused rather
    /// than silently honoured.
    ///
    /// - Parameters:
    ///   - scheme: The scheme the consumer pinned, for example `https`.
    ///   - host: The host name the consumer pinned, with no port, userinfo or path.
    ///   - parameters: The value for each placeholder. Extra entries are ignored.
    /// - Returns: A URL on `host` with the template's number of path segments.
    /// - Throws: Any rejection of the path or query, ``ExtractionRejection/undeclaredPlaceholder(_:)`` for a
    ///   placeholder with no value, ``ExtractionRejection/unsafeParameterValue(_:)`` for a value that is too long or
    ///   fills a whole segment with nothing or a dot segment, and ``ExtractionRejection/urlNotOnPinnedHost`` if the
    ///   result is not exactly on the pinned scheme and host.
    public func url(scheme: String, host: String, parameters: [String: String]) throws(ExtractionRejection) -> URL {
        let target = try RecipeValidator.expandedTarget(of: self, parameters: Set(parameters.keys))
        let path = try Self.expandedPath(target.path, parameters: parameters)
        var query = ""
        for (index, item) in target.query.enumerated() {
            query += (index == 0 ? "" : "&") + item.name + "=" + (try Self.expand(item.value, parameters: parameters))
        }
        guard !scheme.isEmpty, !host.isEmpty else { throw .urlNotOnPinnedHost }
        let text = scheme + "://" + host + path + (target.query.isEmpty ? "" : "?" + query)
        guard let url = URL(string: text) else { throw .urlNotOnPinnedHost }
        guard url.scheme?.lowercased() == scheme.lowercased(),
              Self.isOnPinnedHost(url, host: host),
              url.user(percentEncoded: true) == nil, url.password(percentEncoded: true) == nil,
              url.port == nil, url.fragment(percentEncoded: true) == nil,
              url.path(percentEncoded: true) == path,
              url.query(percentEncoded: true) == (target.query.isEmpty ? nil : query)
        else { throw .urlNotOnPinnedHost }
        return url
    }

    /// Whether `url` is on exactly the pinned `host` (without regard to ASCII case). A pinned host that holds a percent
    /// sign is never a plain host name and is refused outright: a URL reader may decode it into the very name it was
    /// checked against, or leave it alone, and either way the consumer did not pin what the URL would reach.
    private static func isOnPinnedHost(_ url: URL, host: String) -> Bool {
        guard !host.utf8.contains(UInt8(ascii: "%")) else { return false }
        return url.host(percentEncoded: false)?.lowercased() == host.lowercased()
    }

    /// The path with every value encoded, checking each segment as it is closed.
    private static func expandedPath(_ pieces: [Template.Piece], parameters: [String: String]) throws(ExtractionRejection) -> String {
        var path = ""
        var segment = ""
        var responsible: String?
        func closes() throws(ExtractionRejection) {
            // A segment holding a value must not be empty, ".", or "..". An empty segment with no value is the template's
            // own trailing slash, which the validator allowed.
            if let name = responsible, segment.isEmpty || segment == "." || segment == ".." { throw .unsafeParameterValue(name) }
            path += segment
            segment = ""
            responsible = nil
        }
        for piece in pieces {
            switch piece {
            case .literal(let text):
                for character in text {
                    if character == "/" {
                        try closes()
                        path += "/"
                    } else {
                        segment.append(character)
                    }
                }
            case .placeholder(let name):
                segment += try encodedValue(name, parameters: parameters)
                responsible = responsible ?? name
            }
        }
        try closes()
        return path
    }

    private static func expand(_ pieces: [Template.Piece], parameters: [String: String]) throws(ExtractionRejection) -> String {
        var text = ""
        for piece in pieces {
            switch piece {
            case .literal(let literal): text += literal
            case .placeholder(let name): text += try encodedValue(name, parameters: parameters)
            }
        }
        return text
    }

    private static func encodedValue(_ name: String, parameters: [String: String]) throws(ExtractionRejection) -> String {
        guard let value = parameters[name] else { throw .undeclaredPlaceholder(name) }
        guard value.utf8.count <= maximumParameterBytes else { throw .unsafeParameterValue(name) }
        return PercentEncoding.encode(value)
    }

    /// The headers of this recipe, after checking each against the rules a rule set can never relax and against the
    /// consumer's allow-list.
    ///
    /// A name is refused if it is not a plain token (a letter, then letters, digits and hyphens, at most 64), if it is
    /// one of `Cookie`, `Authorization`, `Host`, `Proxy-Authorization`, `Set-Cookie`, `Content-Length` or
    /// `Transfer-Encoding`, if it begins with `Proxy-` or `Sec-`, or if it is not in `allowed`. The first three groups
    /// are refused **even if the consumer lists them** (rules never carry a credential or alter routing; cookies come
    /// from the session the app already holds), and names compare without regard to case. A value must be printable
    /// ASCII (no CR, LF, tab or other control character, nothing non-ASCII), at most 256 characters, and hold no brace.
    /// At most 8 headers, and no name twice.
    ///
    /// - Parameter allowed: The header names the consumer is willing to send.
    /// - Returns: The headers, in order, as written.
    /// - Throws: ``ExtractionRejection/disallowedHeader(_:)``, ``ExtractionRejection/disallowedHeaderValue(_:)``,
    ///   ``ExtractionRejection/duplicateName(_:)`` or ``ExtractionRejection/tooManyEntries(_:)``.
    public func headerFields(allowed: Set<String>) throws(ExtractionRejection) -> [FetchRecipe.Field] {
        try RecipeValidator.checkedHeaders(headers, allowed: allowed)
    }
}
