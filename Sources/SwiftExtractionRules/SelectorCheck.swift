/// The check on one CSS selector: whether it is in the small language ``RecipeValidator`` documents.
///
/// A single left-to-right pass over the bytes with a bounded stack. It never builds a parse tree and never recurses.
enum SelectorCheck {
    /// An open bracket or parenthesis.
    private enum Frame {
        case attribute
        case negation
        case position
    }

    /// Pseudo-classes without an argument.
    private static let plainPseudoClasses: Set<String> = [
        "first-child", "last-child", "only-child", "first-of-type", "last-of-type", "only-of-type", "empty", "root",
    ]
    /// Pseudo-classes whose argument is a position: digits, `n`, signs, spaces, `even`, `odd`.
    private static let positionPseudoClasses: Set<String> = [
        "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type",
    ]
    /// The deepest brackets and parentheses may nest.
    private static let maximumNesting = 4

    static func isAcceptable(_ selector: String) -> Bool {
        guard selector.utf8.count >= 1, selector.utf8.count <= RecipeValidator.maximumSelectorLength else { return false }
        let bytes = Array(selector.utf8)
        var stack: [Frame] = []
        var quote: UInt8?
        var combinators = 0
        var sawCompound = false
        var pendingSpace = false
        var afterCombinator = false
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if let open = quote {
                if byte == open {
                    quote = nil
                } else if !isQuotedCharacter(byte) {
                    return false
                }
                continue
            }
            switch stack.last {
            case nil:
                // Top level: combinators are counted here.
                switch byte {
                case UInt8(ascii: " "):
                    guard sawCompound else { return false }
                    if !afterCombinator { pendingSpace = true }
                    continue
                case UInt8(ascii: ">"), UInt8(ascii: "+"), UInt8(ascii: "~"):
                    guard sawCompound, !afterCombinator else { return false }
                    combinators += 1
                    afterCombinator = true
                    pendingSpace = false
                    continue
                default:
                    if pendingSpace { combinators += 1; pendingSpace = false }
                    afterCombinator = false
                    sawCompound = true
                }
            case .position?:
                guard byte == UInt8(ascii: ")") || isPositionCharacter(byte) else { return false }
            case .negation?:
                guard byte != UInt8(ascii: " "), byte != UInt8(ascii: ">"), byte != UInt8(ascii: "+"), byte != UInt8(ascii: "~") else { return false }
            case .attribute?:
                guard byte != UInt8(ascii: " ") else { return false }
            }
            guard combinators <= RecipeValidator.maximumCombinators else { return false }
            if stack.last == .position {
                if byte == UInt8(ascii: ")") { stack.removeLast() }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                guard stack.last == .attribute else { return false }
                quote = byte
            case UInt8(ascii: "["):
                guard stack.last != .attribute, stack.count < maximumNesting else { return false }
                stack.append(.attribute)
            case UInt8(ascii: "]"):
                guard stack.last == .attribute else { return false }
                stack.removeLast()
            case UInt8(ascii: ")"):
                guard stack.last == .negation else { return false }
                stack.removeLast()
            case UInt8(ascii: ":"):
                guard stack.last != .attribute else { return false }
                var end = index
                while end < bytes.count, RecipeValidator.isLetter(bytes[end]) || bytes[end] == UInt8(ascii: "-") { end += 1 }
                let name = String(decoding: bytes[index..<end], as: UTF8.self).lowercased()
                let hasArgument = end < bytes.count && bytes[end] == UInt8(ascii: "(")
                if hasArgument {
                    if name == "not" {
                        guard stack.count < maximumNesting else { return false }
                        stack.append(.negation)
                    } else if positionPseudoClasses.contains(name) {
                        stack.append(.position)
                    } else {
                        return false
                    }
                    index = end + 1
                } else {
                    guard plainPseudoClasses.contains(name) else { return false }
                    index = end
                }
            case UInt8(ascii: "="), UInt8(ascii: "^"), UInt8(ascii: "$"), UInt8(ascii: "|"), UInt8(ascii: "~"), UInt8(ascii: "*"):
                // Attribute operators belong inside brackets; `*` is also the universal selector.
                guard stack.last == .attribute || byte == UInt8(ascii: "*") else { return false }
            case UInt8(ascii: "_"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "#"):
                break
            default:
                guard RecipeValidator.isLetter(byte) || RecipeValidator.isDigit(byte) else { return false }
            }
        }
        guard quote == nil, stack.isEmpty, sawCompound, !afterCombinator, !pendingSpace else { return false }
        return combinators <= RecipeValidator.maximumCombinators
    }

    /// Inside a quoted attribute value: letters, digits, space and a few punctuation marks. No quote of either kind, no
    /// bracket or parenthesis, no backslash, no semicolon, no angle bracket, no brace, no control character.
    private static func isQuotedCharacter(_ byte: UInt8) -> Bool {
        if RecipeValidator.isLetter(byte) || RecipeValidator.isDigit(byte) { return true }
        switch byte {
        case UInt8(ascii: " "), UInt8(ascii: "_"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: ":"), UInt8(ascii: "/"),
             UInt8(ascii: "?"), UInt8(ascii: "="), UInt8(ascii: "&"), UInt8(ascii: "%"), UInt8(ascii: "+"), UInt8(ascii: ","),
             UInt8(ascii: "@"), UInt8(ascii: "~"), UInt8(ascii: "*"), UInt8(ascii: "^"), UInt8(ascii: "$"), UInt8(ascii: "|"),
             UInt8(ascii: "#"), UInt8(ascii: "!"):
            return true
        default:
            return false
        }
    }

    /// Inside `:nth-child(...)` and its relatives: digits, `n`, `+`, `-`, space, and the letters of `even` and `odd`.
    private static func isPositionCharacter(_ byte: UInt8) -> Bool {
        if RecipeValidator.isDigit(byte) { return true }
        switch byte {
        case UInt8(ascii: "n"), UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: " "),
             UInt8(ascii: "e"), UInt8(ascii: "v"), UInt8(ascii: "d"), UInt8(ascii: "o"):
            return true
        default:
            return false
        }
    }
}
