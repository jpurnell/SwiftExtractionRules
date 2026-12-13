import Foundation

/// One item of a sequence during evaluation: a raw JSON value with its generation, or a value built for the output.
enum Datum {
    /// A JSON value, and how many `parseJSON` expansions produced the string it came from (0 for the input).
    case json(JSONValue, generation: Int)
    /// A value built by a coercion, `record` or `list`.
    case output(ExtractedValue)
}

/// The result of evaluating an expression: items in order, and whether an empty result carries the *unusable* mark.
struct Seq {
    var items: [Datum]
    var unusable: Bool

    static let empty = Seq(items: [], unusable: false)

    init(items: [Datum], unusable: Bool = false) {
        self.items = items
        self.unusable = unusable
    }

    init(_ item: Datum) {
        self.init(items: [item])
    }

    var isEmpty: Bool { items.isEmpty }
}

/// The interpreter. Specified in `WritingExtractionRules.md`; one value is one evaluation.
///
/// Evaluation terminates by construction: recursion is only over the program tree (at most `programDepth` deep, checked
/// by the validator), every loop is over a finite sequence or tree and pays fuel first, and `find` uses an explicit stack
/// so a document 512 levels deep cannot exhaust the call stack. Nothing here reads a clock, a random source or any
/// global state.
struct Evaluator {
    let limits: ExtractionLimits
    let root: JSONValue
    let parameters: [String: String]
    /// Fuel still available.
    private(set) var fuel: Int
    private let initialFuel: Int
    /// UTF-8 bytes of every string `parseJSON` has read in this evaluation.
    private var parsedBytes = 0
    /// Elements appended to any list in the output so far.
    private var outputRecords = 0
    /// Output bytes counted so far.
    private var outputBytes = 0
    /// `let` bindings in scope. Names are never shadowed, so a dictionary that is set and cleared is exact.
    private var bindings: [String: Seq] = [:]

    init(limits: ExtractionLimits, root: JSONValue, parameters: [String: String]) {
        self.limits = limits
        self.root = root
        self.parameters = parameters
        self.fuel = limits.fuel
        self.initialFuel = limits.fuel
    }

    /// The fuel spent so far.
    var fuelUsed: Int { initialFuel - fuel }

    // MARK: Entry

    /// Evaluates `program` and returns the output value. Fuel is charged before the work it pays for.
    mutating func evaluate(_ program: Program) throws(ExtractionFailure) -> ExtractedValue {
        let result = try eval(program.output, current: nil)
        guard let first = result.items.first, case .output(let value) = first else {
            // Unreachable for a validated program: the root has cardinality `one` and an output kind.
            throw .missing(label: "")
        }
        try countScalar(value)
        return value
    }

    // MARK: Fuel and output limits

    private mutating func charge(_ amount: Int) throws(ExtractionFailure) {
        guard amount <= fuel else { throw .budgetExceeded }
        fuel -= amount
    }

    /// Extra fuel for an operation that scans a string of `bytes`: one per 1,024 bytes, so ordinary strings cost nothing
    /// beyond the item and a long one cannot be scanned for the price of one step.
    private static func scanSurcharge(_ bytes: Int) -> Int { bytes >> 10 }

    /// Extra fuel for a substring search, or for checking and parsing a URL, of a string of `bytes`: one per 256 bytes,
    /// because either does more work per byte than a comparison.
    private static func searchSurcharge(_ bytes: Int) -> Int { bytes >> 8 }

    /// Extra fuel for a member lookup in an object of `count` members: one per 64 members.
    private static func lookupSurcharge(_ count: Int) -> Int { count >> 6 }

    private mutating func addOutputBytes(_ amount: Int) throws(ExtractionFailure) {
        guard amount <= limits.outputBytes - outputBytes else { throw .budgetExceeded }
        outputBytes += amount
    }

    private static func scalarBytes(_ value: ExtractedValue) -> Int {
        switch value {
        case .string(let text): return text.utf8.count
        case .url(let url): return url.absoluteString.utf8.count
        case .integer: return 8
        case .boolean: return 1
        case .record, .list: return 0
        }
    }

    /// Counts a scalar into the output. A string (or URL) longer than ``ExtractionLimits/stringBytes`` is refused here,
    /// the one place every output string passes, however long the intermediate string it came from was allowed to be.
    private mutating func countScalar(_ value: ExtractedValue) throws(ExtractionFailure) {
        switch value {
        case .string, .url: guard Self.scalarBytes(value) <= limits.stringBytes else { throw .budgetExceeded }
        case .integer, .boolean, .record, .list: break
        }
        try addOutputBytes(Self.scalarBytes(value))
    }

    // MARK: Expressions

    private mutating func eval(_ expression: ExtractionExpression, current: Datum?) throws(ExtractionFailure) -> Seq {
        try charge(1)
        switch expression {
        case .input:
            if case .null = root { return .empty }
            return Seq(.json(root, generation: 0))
        case .current:
            guard let current else { return .empty }
            return Seq(current)
        case .param(let name):
            guard let text = parameters[name] else { return .empty }
            return Seq(.json(.string(text), generation: 0))
        case .literal(let literal):
            return Seq(.json(Self.value(of: literal), generation: 0))
        case .bind(let name, let value, let body):
            let bound = try eval(value, current: current)
            bindings[name] = bound
            defer { bindings[name] = nil }
            return try eval(body, current: current)
        case .ref(let name):
            return bindings[name] ?? .empty
        case .member(let of, let name):
            return try member(of: try eval(of, current: current), name: name)
        case .element(let of, let index):
            return try element(of: try eval(of, current: current), index: index)
        case .elements(let of):
            return try elements(of: try eval(of, current: current))
        case .find(let source, let predicate, let maxDepth):
            return try find(in: try eval(source, current: current), where: predicate, maxDepth: maxDepth)
        case .first(let of):
            let source = try eval(of, current: current)
            guard let first = source.items.first else { return .empty }
            try charge(1)
            return Seq(first)
        case .filter(let of, let predicate):
            return try filter(try eval(of, current: current), where: predicate)
        case .maxBy(let of, let key):
            return try maxBy(try eval(of, current: current), key: key)
        case .coalesce(let alternatives):
            var unusable = false
            for alternative in alternatives {
                let result = try eval(alternative, current: current)
                if !result.isEmpty { return result }
                unusable = unusable || result.unusable
            }
            return Seq(items: [], unusable: unusable)
        case .ifExists(let of, let then, let otherwise):
            let condition = try eval(of, current: current)
            return try eval(condition.isEmpty ? otherwise : then, current: current)
        case .parseJSON(let of):
            return try parseJSON(try eval(of, current: current))
        case .stringAfterKey(let source, let key):
            return try stringAfterKey(try eval(source, current: current), key: key)
        case .signal(let name):
            throw .signal(name)
        case .trimmed(let of):
            return try trimmed(try eval(of, current: current))
        case .record(let fields):
            return try record(fields, current: current)
        case .list(let over, let element):
            return try list(over: try eval(over, current: current), element: element, current: current)
        case .required(let label, let of):
            let result = try eval(of, current: current)
            guard !result.isEmpty else { throw result.unusable ? .wrongType(label: label) : .missing(label: label) }
            return Seq(items: result.items)
        case .optional(let of):
            return Seq(items: try eval(of, current: current).items)
        case .asString(let of):
            return try coerce(try eval(of, current: current)) { value in
                guard case .string(let text) = value else { return nil }
                return .string(text)
            }
        case .asInteger(let of):
            return try coerce(try eval(of, current: current)) { value in
                guard case .number(let number) = value, let integer = number.integer else { return nil }
                return .integer(integer)
            }
        case .asBoolean(let of):
            return try coerce(try eval(of, current: current)) { value in
                guard case .bool(let flag) = value else { return nil }
                return .boolean(flag)
            }
        case .asURL(let label, let of):
            return try asURL(try eval(of, current: current), label: label)
        case .nonEmpty(let of):
            return try nonEmpty(try eval(of, current: current))
        }
    }

    private static func value(of literal: Literal) -> JSONValue {
        switch literal {
        case .string(let text): return .string(text)
        case .number(let number): return .number(number)
        case .boolean(let flag): return .bool(flag)
        }
    }

    // MARK: Navigation

    private mutating func member(of source: Seq, name: String) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.object(let members), let generation) = item else { continue }
            if let found = try lookup(members, name) { items.append(.json(found, generation: generation)) }
        }
        return Seq(items: items)
    }

    private mutating func element(of source: Seq, index: Int) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.array(let elements), let generation) = item, index >= 0, index < elements.count else { continue }
            if case .null = elements[index] { continue }
            items.append(.json(elements[index], generation: generation))
        }
        return Seq(items: items)
    }

    private mutating func elements(of source: Seq) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.array(let elements), let generation) = item else { continue }
            try charge(elements.count)
            for element in elements {
                if case .null = element { continue }
                items.append(.json(element, generation: generation))
            }
        }
        return Seq(items: items)
    }

    /// The last member named `name`, unless it is `null`. Costs one fuel per 64 members beyond the first 63.
    private mutating func lookup(_ members: [JSONValue.Member], _ name: String) throws(ExtractionFailure) -> JSONValue? {
        try charge(Self.lookupSurcharge(members.count))
        var index = members.count - 1
        while index >= 0 {
            if Self.sameScalars(members[index].name, name) {
                if case .null = members[index].value { return nil }
                return members[index].value
            }
            index -= 1
        }
        return nil
    }

    /// Whether two strings have the same Unicode scalars, which is the same UTF-8 bytes: no normalisation, no folding.
    static func sameScalars(_ lhs: String, _ rhs: String) -> Bool {
        let count = lhs.utf8.count
        guard count == rhs.utf8.count else { return false }
        guard count > 0 else { return true }
        var left = lhs
        var right = rhs
        return left.withUTF8 { a in
            right.withUTF8 { b in
                guard let first = a.baseAddress, let second = b.baseAddress else { return false }
                return memcmp(first, second, count) == 0
            }
        }
    }

    // MARK: Search

    private enum Children {
        case array([JSONValue])
        case object([JSONValue.Member])
    }

    private struct Frame {
        let children: Children
        let depth: Int
        var next = 0
    }

    private mutating func find(
        in source: Seq,
        where predicate: ExtractionPredicate,
        maxDepth: Int
    ) throws(ExtractionFailure) -> Seq {
        var matches: [Datum] = []
        for item in source.items {
            guard case .json(let start, let generation) = item else { continue }
            var stack: [Frame] = []
            var visiting: JSONValue? = start
            var depth = 0
            while visiting != nil || !stack.isEmpty {
                if let node = visiting {
                    visiting = nil
                    try charge(1)
                    switch node {
                    case .object(let members):
                        let datum = Datum.json(node, generation: generation)
                        if try holds(predicate, datum) { matches.append(datum) }
                        if depth < maxDepth, !members.isEmpty { stack.append(Frame(children: .object(members), depth: depth + 1)) }
                    case .array(let elements):
                        if depth < maxDepth, !elements.isEmpty { stack.append(Frame(children: .array(elements), depth: depth + 1)) }
                    default:
                        break
                    }
                }
                guard let top = stack.last else { continue }
                let index = top.next
                switch top.children {
                case .array(let elements):
                    if index < elements.count {
                        visiting = elements[index]
                        depth = top.depth
                        stack[stack.count - 1].next = index + 1
                    } else {
                        stack.removeLast()
                    }
                case .object(let members):
                    if index < members.count {
                        visiting = members[index].value
                        depth = top.depth
                        stack[stack.count - 1].next = index + 1
                    } else {
                        stack.removeLast()
                    }
                }
            }
        }
        return Seq(items: matches)
    }

    // MARK: Selection

    private mutating func filter(_ source: Seq, where predicate: ExtractionPredicate) throws(ExtractionFailure) -> Seq {
        var kept: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.object, _) = item else { continue }
            if try holds(predicate, item) { kept.append(item) }
        }
        return Seq(items: kept)
    }

    private mutating func maxBy(_ source: Seq, key: ExtractionNumber) throws(ExtractionFailure) -> Seq {
        var best: Datum?
        var bestKey = 0
        for item in source.items {
            try charge(1)
            guard let candidate = try number(key, current: item) else { continue }
            if best == nil || candidate > bestKey {
                best = item
                bestKey = candidate
            }
        }
        guard let best else { return .empty }
        return Seq(best)
    }

    // MARK: Predicates

    private mutating func holds(_ predicate: ExtractionPredicate, _ candidate: Datum) throws(ExtractionFailure) -> Bool {
        try charge(1)
        guard case .json(.object(let members), _) = candidate else { return false }
        switch predicate {
        case .has(let name):
            return try lookup(members, name) != nil
        case .equals(let name, let to):
            guard let value = try lookup(members, name) else { return false }
            let target = try eval(to, current: candidate)
            guard let first = target.items.first, case .json(let other, _) = first else { return false }
            return try equal(value, other)
        case .oneOf(let name, let values):
            guard let value = try lookup(members, name) else { return false }
            for literal in values {
                if try equal(value, Self.value(of: literal)) { return true }
            }
            return false
        case .startsWith(let name, let prefix):
            guard case .string(let text)? = try lookup(members, name) else { return false }
            try charge(Self.scanSurcharge(min(text.utf8.count, prefix.utf8.count)))
            return text.utf8.starts(with: prefix.utf8)
        case .contains(let name, let needle):
            guard case .string(let text)? = try lookup(members, name) else { return false }
            try charge(Self.searchSurcharge(text.utf8.count))
            return Self.containsBytes(text, needle)
        case .any(let predicates):
            for inner in predicates {
                if try holds(inner, candidate) { return true }
            }
            return false
        case .all(let predicates):
            for inner in predicates {
                if try !holds(inner, candidate) { return false }
            }
            return true
        }
    }

    /// Equality without coercion: same scalars, same boolean, or the same number (integers as `Int`, otherwise as finite
    /// `Double`s). Arrays and objects equal nothing.
    private mutating func equal(_ lhs: JSONValue, _ rhs: JSONValue) throws(ExtractionFailure) -> Bool {
        switch (lhs, rhs) {
        case (.string(let a), .string(let b)):
            try charge(Self.scanSurcharge(min(a.utf8.count, b.utf8.count)))
            return Self.sameScalars(a, b)
        case (.bool(let a), .bool(let b)):
            return a == b
        case (.number(let a), .number(let b)):
            if let x = a.integer, let y = b.integer { return x == y }
            guard let x = a.double, let y = b.double else { return false }
            return x == y
        default:
            return false
        }
    }

    /// Whether the UTF-8 bytes of `needle` occur in those of `text`: Knuth-Morris-Pratt, linear in both, and no longer
    /// than the text because a needle longer than the text is refused before any table is built.
    private static func containsBytes(_ text: String, _ needle: String) -> Bool {
        guard needle.utf8.count <= text.utf8.count, !needle.isEmpty else { return false }
        var hay = text
        var pattern = needle
        return hay.withUTF8 { haystack in
            pattern.withUTF8 { target in
                var failure = [Int](repeating: 0, count: target.count)
                var matched = 0
                var index = 1
                while index < target.count {
                    while matched > 0, target[index] != target[matched] { matched = failure[matched - 1] }
                    if target[index] == target[matched] { matched += 1 }
                    failure[index] = matched
                    index += 1
                }
                matched = 0
                for byte in haystack {
                    while matched > 0, byte != target[matched] { matched = failure[matched - 1] }
                    if byte == target[matched] { matched += 1 }
                    if matched == target.count { return true }
                }
                return false
            }
        }
    }

    // MARK: Numbers

    private mutating func number(_ number: ExtractionNumber, current: Datum) throws(ExtractionFailure) -> Int? {
        try charge(1)
        switch number {
        case .number(let of):
            let result = try eval(of, current: current)
            guard let first = result.items.first else { return nil }
            try charge(1)
            guard case .json(.number(let literal), _) = first else { return nil }
            return literal.integer
        case .multiply(let a, let b):
            let left = try self.number(a, current: current)
            let right = try self.number(b, current: current)
            guard let left, let right else { return nil }
            let (product, overflow) = left.multipliedReportingOverflow(by: right)
            return overflow ? nil : product
        case .orZero(let inner):
            return try self.number(inner, current: current) ?? 0
        case .memberCount(let of):
            let result = try eval(of, current: current)
            guard let first = result.items.first else { return nil }
            try charge(1)
            guard case .json(.object(let members), _) = first else { return nil }
            return members.count
        }
    }

    // MARK: Strings in JSON

    private mutating func parseJSON(_ source: Seq) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.string(let text), let generation) = item else { continue }
            guard generation < limits.parseExpansions else { throw .inputTooLarge }
            let count = text.utf8.count
            guard count <= limits.inputBytes - parsedBytes else { throw .inputTooLarge }
            parsedBytes += count
            try charge((count + 15) / 16)
            let parsed: JSONValue
            do throws(ExtractionFailure) {
                parsed = try BoundedJSON.read(Data(text.utf8), limits: limits)
            } catch {
                switch error {
                case .inputTooLarge: throw .inputTooLarge
                default: continue   // text that is not JSON is absent, so a fallback can run
                }
            }
            if case .null = parsed { continue }
            items.append(.json(parsed, generation: generation + 1))
        }
        return Seq(items: items)
    }

    /// A string an operator produced on the way to the output may be as long as an input string may be
    /// (``ExtractionLimits/inputStringBytes``), and no longer: it is `inputTooLarge`, as the same string in an input would be.
    private func checkIntermediate(_ text: String) throws(ExtractionFailure) {
        guard text.utf8.count <= limits.effectiveInputStringBytes else { throw .inputTooLarge }
    }

    private mutating func stringAfterKey(_ source: Seq, key: String) throws(ExtractionFailure) -> Seq {
        let keyBytes = Array(key.utf8)
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.string(let text), let generation) = item else { continue }
            try charge((text.utf8.count + 63) / 64)
            if let found = KeyScanner.stringAfterKey(in: text, key: keyBytes) {
                try checkIntermediate(found)
                items.append(.json(.string(found), generation: generation))
            }
        }
        return Seq(items: items)
    }

    private mutating func trimmed(_ source: Seq) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(.string(let text), let generation) = item else { continue }
            try charge(Self.scanSurcharge(text.utf8.count))
            let result = Self.trim(text)
            try checkIntermediate(result)
            items.append(.json(.string(result), generation: generation))
        }
        return Seq(items: items)
    }

    /// `text` without leading and trailing Unicode `White_Space` scalars; the same string if there are none.
    private static func trim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, scalars[start].properties.isWhitespace { start = scalars.index(after: start) }
        while start < end {
            let before = scalars.index(before: end)
            guard scalars[before].properties.isWhitespace else { break }
            end = before
        }
        guard start != scalars.startIndex || end != scalars.endIndex else { return text }
        return String(scalars[start..<end])
    }

    // MARK: Output

    private mutating func record(_ fields: [String: ExtractionExpression], current: Datum?) throws(ExtractionFailure) -> Seq {
        var built: [String: ExtractedValue] = [:]
        let names = fields.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        for name in names {
            guard let expression = fields[name] else { continue }
            let result = try eval(expression, current: current)
            guard let first = result.items.first else { continue }
            let value = try output(first)
            try addOutputBytes(name.utf8.count)
            try countScalar(value)
            built[name] = value
        }
        return Seq(.output(.record(built)))
    }

    private mutating func list(over: Seq, element: ExtractionExpression, current: Datum?) throws(ExtractionFailure) -> Seq {
        var built: [ExtractedValue] = []
        for item in over.items {
            try charge(1)
            let result = try eval(element, current: item)
            guard let first = result.items.first else { continue }
            let value = try output(first)
            guard outputRecords < limits.outputRecords else { throw .budgetExceeded }
            outputRecords += 1
            try countScalar(value)
            built.append(value)
        }
        return Seq(.output(.list(built)))
    }

    /// The output value of an item. A raw JSON item cannot reach here in a validated program: the types forbid it.
    private func output(_ datum: Datum) throws(ExtractionFailure) -> ExtractedValue {
        guard case .output(let value) = datum else { throw .wrongType(label: "") }
        return value
    }

    private mutating func coerce(_ source: Seq, _ convert: (JSONValue) -> ExtractedValue?) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        var unusable = false
        for item in source.items {
            try charge(1)
            guard case .json(let value, _) = item else { continue }
            if let converted = convert(value) {
                items.append(.output(converted))
            } else {
                unusable = true
            }
        }
        return Seq(items: items, unusable: items.isEmpty && unusable)
    }

    private mutating func asURL(_ source: Seq, label: String) throws(ExtractionFailure) -> Seq {
        var items: [Datum] = []
        for item in source.items {
            try charge(1)
            guard case .json(let value, _) = item else { continue }
            guard case .string(let text) = value else { throw .wrongType(label: label) }
            try charge(Self.searchSurcharge(text.utf8.count))
            guard let url = URLCheck.acceptable(text, maxBytes: limits.stringBytes) else { throw .wrongType(label: label) }
            items.append(.output(.url(url)))
        }
        return Seq(items: items)
    }

    private mutating func nonEmpty(_ source: Seq) throws(ExtractionFailure) -> Seq {
        guard let first = source.items.first else { return Seq(items: [], unusable: source.unusable) }
        try charge(1)
        switch first {
        case .json(.string(let text), _) where text.isEmpty: return .empty
        case .json(.array(let elements), _) where elements.isEmpty: return .empty
        case .json(.object(let members), _) where members.isEmpty: return .empty
        case .output(.string(let text)) where text.isEmpty: return .empty
        case .output(.list(let elements)) where elements.isEmpty: return .empty
        default: return Seq(first)
        }
    }
}
