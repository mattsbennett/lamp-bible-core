import Foundation

/// The draft-07 keywords Lamp's module schemas use, evaluated as the
/// specification says; any other keyword, or a known one in a form this
/// does not read, is refused rather than skipped, so a schema cannot pass by
/// not being read. In-document `$ref` only, and a `$ref` alone.
///
/// The inspector holds a 2.3 commentary to its schema with it (step 4,
/// commit 10): written per surface by hand, "read whole" let one more field
/// through in each of eight review rounds, and the schema is the one
/// statement of shape. `failures(_:)` says where a volume fails and why;
/// `validates(_:against:)` only whether it does.
struct DraftSevenEvaluator {
    struct Unread: Error { let keyword: String }

    /// Where an instance fails its schema, as a JSON pointer, and why.
    struct Failure: Equatable {
        let path: String
        let message: String
        /// Failed for naming another form: a `const` (or a one-value `enum`)
        /// it does not meet, such as a link's `kind`.
        var namesAnotherForm = false
    }

    let root: [String: Any]

    private static let annotations: Set<String> = ["description", "title", "$comment", "default", "examples", "format", "$schema", "$id", "definitions"]

    private static let known: Set<String> = [
        "$ref", "type", "enum", "const", "minimum", "maximum", "minLength", "maxLength", "pattern",
        "properties", "additionalProperties", "propertyNames", "required", "dependencies",
        "items", "minItems", "maxItems", "oneOf", "anyOf", "allOf", "not", "if", "then", "else",
    ]

    private static let types: Set<String> = ["integer", "number", "string", "boolean", "object", "array", "null"]

    // MARK: Audit

    /// Every keyword in `schema` and every schema it reaches is one this
    /// evaluator reads, in a form it reads, whatever an instance would take.
    func audit(_ schema: Any) throws {
        var seen: Set<String> = []
        try audit(schema, seen: &seen)
    }

    private func audit(_ schema: Any, seen: inout Set<String>) throws {
        // A boolean, not a number read as one. Found by Codex.
        if Self.isBool(schema) { return }
        guard let schema = schema as? [String: Any] else { throw Unread(keyword: "a schema that is no object") }
        for key in schema.keys where !Self.annotations.contains(key) && !Self.known.contains(key) { throw Unread(keyword: key) }
        // Each in the form read. Found by Codex.
        if let given = schema["const"], !Self.scalar(given) { throw Unread(keyword: "const that is no string, number or boolean") }
        if let given = schema["enum"], !((given as? [Any])?.allSatisfy(Self.scalar) ?? false) { throw Unread(keyword: "enum of other than scalars") }
        for key in ["minimum", "maximum"] where schema[key] != nil && Self.number(schema[key]!) == nil { throw Unread(keyword: "\(key) that is no number") }
        for key in ["minLength", "maxLength", "minItems", "maxItems"] where schema[key] != nil && !(schema[key] is Int) {
            throw Unread(keyword: "\(key) that is no integer")
        }
        if let given = schema["type"] {
            let names = (given as? String).map { [$0] } ?? (given as? [String]) ?? []
            if names.isEmpty || !names.allSatisfy(Self.types.contains) { throw Unread(keyword: "type \(given)") }
        }
        if let given = schema["pattern"] {
            guard let pattern = given as? String, (try? NSRegularExpression(pattern: pattern)) != nil else { throw Unread(keyword: "pattern") }
        }
        if let given = schema["required"], !(given is [String]) { throw Unread(keyword: "required that is no list of names") }
        if let given = schema["dependencies"] {
            guard let dependencies = given as? [String: Any], dependencies.values.allSatisfy({ $0 is [String] }) else {
                throw Unread(keyword: "dependencies with a schema")
            }
        }
        if let given = schema["items"], given is [Any] { throw Unread(keyword: "items as a list") }
        if let given = schema["$ref"] {
            guard let reference = given as? String else { throw Unread(keyword: "$ref that is no string") }
            if schema.keys.contains(where: { $0 != "$ref" && !Self.annotations.contains($0) }) { throw Unread(keyword: "an assertion beside $ref") }
            guard seen.insert(reference).inserted else { return }
            try audit(resolve(reference), seen: &seen)
        }
        // A branch in a form not read is refused, not passed over. Found by
        // Codex.
        if let given = schema["properties"] {
            guard let properties = given as? [String: Any] else { throw Unread(keyword: "properties that is no object") }
            for value in properties.values { try audit(value, seen: &seen) }
        }
        for key in ["oneOf", "anyOf", "allOf"] where schema[key] != nil {
            guard let branches = schema[key] as? [Any], !branches.isEmpty else { throw Unread(keyword: "\(key) that is no list of schemas") }
            for value in branches { try audit(value, seen: &seen) }
        }
        for key in ["not", "if", "then", "else", "items", "additionalProperties", "propertyNames"] {
            if let sub = schema[key] { try audit(sub, seen: &seen) }
        }
    }

    // MARK: Evaluation

    /// A JSON value as Swift holds one, converted once: a walk over
    /// Foundation's objects casts at every keyword of every schema that
    /// reaches a value, and those casts were most of a 2 MB volume's four
    /// seconds.
    indirect enum Value {
        case object([String: Value])
        case array([Value])
        case string(String)
        case number(Double)
        /// A number Foundation kept exactly, as a decimal: as a `Double`,
        /// `1.000000000000000001` was 1, and met a maximum of 1 it does
        /// not. Found by Codex.
        case decimal(Decimal)
        case bool(Bool)
        case null
        /// A number Foundation read that no JSON can hold, such as `-1e500`
        /// on Apple.
        case unwritable
        /// Anything else, which no JSON is.
        case other

        init(_ any: Any) {
            if let string = any as? String {
                self = .string(string)
            } else if let number = any as? NSNumber {
                if DraftSevenEvaluator.isBool(number) {
                    self = .bool(number.boolValue)
                } else {
                    if !number.doubleValue.isFinite {
                        self = .unwritable
                    } else if let exact = number as? NSDecimalNumber {
                        self = .decimal(exact.decimalValue)
                    } else {
                        self = .number(number.doubleValue)
                    }
                }
            } else if let object = any as? [String: Any] {
                self = .object(object.mapValues(Value.init))
            } else if let array = any as? [Any] {
                self = .array(array.map(Value.init))
            } else if any is NSNull {
                self = .null
            } else {
                self = .other
            }
        }

        var holdsUnwritable: Bool {
            switch self {
            case .unwritable: return true
            case .object(let object): return object.values.contains { $0.holdsUnwritable }
            case .array(let array): return array.contains { $0.holdsUnwritable }
            default: return false
            }
        }

        static func == (a: Value, b: Value) -> Bool {
            switch (a, b) {
            case let (.string(x), .string(y)): return x == y
            case let (.number(x), .number(y)): return x == y
            case let (.decimal(x), .decimal(y)): return x == y
            case let (.number(x), .decimal(y)), let (.decimal(y), .number(x)): return Decimal(x) == y
            case let (.bool(x), .bool(y)): return x == y
            default: return false
            }
        }

        var described: String {
            switch self {
            case .string(let string): return string
            case .decimal(let decimal): return "\(decimal)"
            case .number(let number): return number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(number)
            case .bool(let bool): return String(bool)
            default: return "a value"
            }
        }
    }

    /// A schema read once, each keyword in the form it is evaluated in, and
    /// each `$ref` resolved to the node it names.
    final class Node {
        var allowed: Bool?
        var target: Node?
        var description: String?
        var types: [String]?
        var choices: [Value]?
        var constant: Value?
        var minimum: Double?
        var maximum: Double?
        var minLength: Int?
        var maxLength: Int?
        var pattern: NSRegularExpression?
        var patternSource = ""
        var required: [String] = []
        var dependencies: [(String, [String])] = []
        var minItems: Int?
        var maxItems: Int?
        var properties: [String: Node]?
        var additional: Node?
        var propertyNames: Node?
        var items: Node?
        var allOf: [Node] = []
        var anyOf: [Node]?
        var oneOf: [Node]?
        var not: Node?
        var ifNode: Node?
        var thenNode: Node?
        var elseNode: Node?
    }

    /// The nodes compiled so far, shared by every copy of an evaluator and
    /// read under a lock, so one evaluator can be used from any thread.
    private final class Compiled: @unchecked Sendable {
        let lock = NSLock()
        var byReference: [String: Node] = [:]
        var bySchema: [String: Node] = [:]
    }

    private let compiled = Compiled()

    private func node(for schema: Any?) throws -> Node {
        compiled.lock.lock()
        defer { compiled.lock.unlock() }
        let key: String
        if let schema {
            guard JSONSerialization.isValidJSONObject(["s": schema]),
                  let data = try? JSONSerialization.data(withJSONObject: ["s": schema], options: [.sortedKeys])
            else { throw Unread(keyword: "a schema that is no JSON") }
            key = String(decoding: data, as: UTF8.self)
        } else {
            key = "#"
        }
        if let known = compiled.bySchema[key] { return known }
        let made = Node()
        // A reference half read by a compile that failed is not kept: the
        // next would have used it without the rules it failed on. Found by
        // Codex.
        let before = compiled.byReference
        do {
            try fill(made, from: schema ?? root)
        } catch {
            compiled.byReference = before
            throw error
        }
        compiled.bySchema[key] = made
        return made
    }

    private func referenced(_ reference: String) throws -> Node {
        if let known = compiled.byReference[reference] { return known }
        let made = Node()
        // Recorded before it is filled, so a schema that refers to itself
        // (a block holds blocks) is read once.
        compiled.byReference[reference] = made
        try fill(made, from: resolve(reference))
        return made
    }

    private func resolve(_ reference: String) throws -> Any {
        guard reference.hasPrefix("#/") else { throw Unread(keyword: "$ref \(reference)") }
        var target: Any = root
        // Each part as written, an empty one too. Found by Codex.
        for part in reference.dropFirst(2).split(separator: "/", omittingEmptySubsequences: false) {
            guard let next = (target as? [String: Any])?[String(part)] else { throw Unread(keyword: "$ref \(reference)") }
            target = next
        }
        return target
    }

    private func sub(_ schema: Any) throws -> Node {
        let made = Node()
        try fill(made, from: schema)
        return made
    }

    private func fill(_ node: Node, from schema: Any) throws {
        if Self.isBool(schema) {
            node.allowed = (schema as! NSNumber).boolValue
            return
        }
        guard let schema = schema as? [String: Any] else { throw Unread(keyword: "a schema that is no object") }
        // A `$ref` stands alone in draft-07: an assertion beside it is
        // ignored by a validator, so is refused here rather than applied.
        if let reference = schema["$ref"] {
            if schema.keys.contains(where: { $0 != "$ref" && !Self.annotations.contains($0) }) { throw Unread(keyword: "an assertion beside $ref") }
            guard let reference = reference as? String else { throw Unread(keyword: "$ref") }
            node.target = try referenced(reference)
            return
        }
        node.description = schema["description"] as? String
        func integer(_ key: String) throws -> Int? {
            guard let given = schema[key] else { return nil }
            guard let number = Self.number(given), number == number.rounded(), number >= 0 else { throw Unread(keyword: "\(key) that is no integer") }
            return Int(number)
        }
        func number(_ key: String) throws -> Double? {
            guard let given = schema[key] else { return nil }
            guard let number = Self.number(given) else { throw Unread(keyword: "\(key) that is no number") }
            return number
        }
        func list(_ key: String) throws -> [Node]? {
            guard let given = schema[key] else { return nil }
            guard let branches = given as? [Any], !branches.isEmpty else { throw Unread(keyword: "\(key) that is no list of schemas") }
            return try branches.map(sub)
        }
        func scalar(_ given: Any) throws -> Value {
            guard Self.scalar(given) else { throw Unread(keyword: "a value that is no string, number or boolean") }
            return Value(given)
        }
        for key in schema.keys where !Self.annotations.contains(key) && !Self.known.contains(key) { throw Unread(keyword: key) }
        if let given = schema["type"] {
            let names = (given as? String).map { [$0] } ?? (given as? [String]) ?? []
            if names.isEmpty || !names.allSatisfy(Self.types.contains) { throw Unread(keyword: "type \(given)") }
            node.types = names
        }
        if let given = schema["enum"] {
            guard let choices = given as? [Any] else { throw Unread(keyword: "enum of other than scalars") }
            node.choices = try choices.map(scalar)
        }
        if let given = schema["const"] { node.constant = try scalar(given) }
        node.minimum = try number("minimum")
        node.maximum = try number("maximum")
        node.minLength = try integer("minLength")
        node.maxLength = try integer("maxLength")
        node.minItems = try integer("minItems")
        node.maxItems = try integer("maxItems")
        if let given = schema["pattern"] {
            guard let source = given as? String, let expression = try? NSRegularExpression(pattern: source) else { throw Unread(keyword: "pattern") }
            node.pattern = expression
            node.patternSource = source
        }
        if let given = schema["required"] {
            guard let names = given as? [String] else { throw Unread(keyword: "required that is no list of names") }
            node.required = names
        }
        if let given = schema["dependencies"] {
            guard let dependencies = given as? [String: Any] else { throw Unread(keyword: "dependencies with a schema") }
            node.dependencies = try dependencies.keys.sorted().map { key in
                guard let needed = dependencies[key] as? [String] else { throw Unread(keyword: "dependencies with a schema") }
                return (key, needed)
            }
        }
        if let given = schema["properties"] {
            guard let properties = given as? [String: Any] else { throw Unread(keyword: "properties that is no object") }
            node.properties = try properties.mapValues(sub)
        }
        if let given = schema["items"] {
            if given is [Any] { throw Unread(keyword: "items as a list") }
            node.items = try sub(given)
        }
        if let given = schema["additionalProperties"] { node.additional = try sub(given) }
        if let given = schema["propertyNames"] { node.propertyNames = try sub(given) }
        node.allOf = try list("allOf") ?? []
        node.anyOf = try list("anyOf")
        node.oneOf = try list("oneOf")
        if let given = schema["not"] { node.not = try sub(given) }
        if let given = schema["if"] { node.ifNode = try sub(given) }
        if let given = schema["then"] { node.thenNode = try sub(given) }
        if let given = schema["else"] { node.elseNode = try sub(given) }
    }

    /// Whether `value` meets the root schema, compiled once.
    func validates(_ value: Any) throws -> Bool {
        try validates(value, node: node(for: nil))
    }

    func validates(_ value: Any, against schema: Any) throws -> Bool {
        try validates(value, node: node(for: schema))
    }

    private func validates(_ value: Any, node: Node) throws -> Bool {
        let native = Value(value)
        if native.holdsUnwritable { return false }
        var none: [Failure]? = nil
        return check(native, node, at: "", &none)
    }

    /// Where `value` fails `schema` (the root by default), each at the JSON
    /// pointer of the part that fails, with what it fails for.
    func failures(_ value: Any, against schema: Any? = nil) throws -> [Failure] {
        let node = try node(for: schema)
        let native = Value(value)
        var found: [Failure]? = native.holdsUnwritable ? Self.unwritableNumbers(in: value) : []
        _ = check(native, node, at: "", &found)
        return found ?? []
    }

    private static func escaped(_ key: String) -> String {
        // By bytes: compared as Characters, a `/` joined to a combining mark
        // was not found. Found by Codex.
        guard key.utf8.contains(UInt8(ascii: "~")) || key.utf8.contains(UInt8(ascii: "/")) else { return key }
        return key.replacingOccurrences(of: "~", with: "~0", options: .literal).replacingOccurrences(of: "/", with: "~1", options: .literal)
    }

    /// Whether `value` meets `node`; where it does not and `report` is
    /// given, why, at `path`. A probe — an `if`, a `not`, a branch of a
    /// choice — reports nothing, stops at its first failure, and makes no
    /// path. Each keyword that walks further in is its own function, so
    /// each level of the walk is a small frame: the whole switch on one
    /// frame overran a test thread's stack in a debug build.
    private func check(_ value: Value, _ node: Node, at path: String, _ report: inout [Failure]?) -> Bool {
        if let target = node.target { return check(value, target, at: path, &report) }
        if let allowed = node.allowed {
            if !allowed { report?.append(Failure(path: path, message: "Nothing is read here.")) }
            return allowed
        }
        var valid = leaves(value, node, at: path, &report)
        if !valid && report == nil { return false }
        if case .object(let object) = value {
            if !members(object, node, at: path, &report) {
                valid = false
                if report == nil { return false }
            }
        }
        if case .array(let array) = value, let items = node.items {
            for (index, item) in array.enumerated() where !check(item, items, at: report == nil ? "" : path + "/" + String(index), &report) {
                valid = false
                if report == nil { return false }
            }
        }
        if !combinations(value, node, at: path, &report) { valid = false }
        return valid
    }

    @inline(never)
    private func members(_ object: [String: Value], _ node: Node, at path: String, _ report: inout [Failure]?) -> Bool {
        var valid = true
        let reporting = report != nil
        if let properties = node.properties {
            for (key, given) in object {
                guard let schema = properties[key] else { continue }
                if !check(given, schema, at: reporting ? path + "/" + Self.escaped(key) : "", &report) {
                    valid = false
                    if !reporting { return false }
                }
            }
        }
        if let additional = node.additional {
            let declared = node.properties ?? [:]
            let keys = reporting ? object.keys.sorted() : Array(object.keys)
            for key in keys where declared[key] == nil {
                if additional.allowed == false {
                    valid = false
                    if !reporting { return false }
                    report?.append(Failure(path: path + "/" + Self.escaped(key), message: "Nothing reads `\(key)` here, so it would be left out."))
                } else if !check(object[key]!, additional, at: reporting ? path + "/" + Self.escaped(key) : "", &report) {
                    valid = false
                    if !reporting { return false }
                }
            }
        }
        if let names = node.propertyNames {
            let keys = reporting ? object.keys.sorted() : Array(object.keys)
            for key in keys {
                var none: [Failure]? = nil
                if !check(.string(key), names, at: path, &none) {
                    valid = false
                    if !reporting { return false }
                    report?.append(Failure(path: path + "/" + Self.escaped(key), message: "Nothing reads `\(key)` here, so it would be left out."))
                }
            }
        }
        return valid
    }

    @inline(never)
    private func combinations(_ value: Value, _ node: Node, at path: String, _ report: inout [Failure]?) -> Bool {
        var valid = true
        for sub in node.allOf where !check(value, sub, at: path, &report) {
            valid = false
            if report == nil { return false }
        }
        if let branches = node.anyOf, !choice(false, branches, value, node, at: path, &report) {
            valid = false
            if report == nil { return false }
        }
        if let branches = node.oneOf, !choice(true, branches, value, node, at: path, &report) {
            valid = false
            if report == nil { return false }
        }
        if let refused = node.not, probe(value, refused) {
            valid = false
            if report == nil { return false }
            report?.append(Failure(path: path, message: refused.description ?? node.description ?? "A form this place refuses."))
        }
        if let condition = node.ifNode, let branch = probe(value, condition) ? node.thenNode : node.elseNode {
            if !check(value, branch, at: path, &report) { valid = false }
        }
        return valid
    }

    private func probe(_ value: Value, _ node: Node) -> Bool {
        var none: [Failure]? = nil
        return check(value, node, at: "", &none)
    }

    @inline(never)
    private func choice(_ one: Bool, _ branches: [Node], _ value: Value, _ node: Node, at path: String, _ report: inout [Failure]?) -> Bool {
        var passing = 0
        for branch in branches where probe(value, branch) {
            passing += 1
            if !one { return true }
        }
        if one, passing > 1 {
            report?.append(Failure(path: path, message: node.description ?? "Matches more than one of its forms."))
            return false
        }
        guard passing == 0 else { return true }
        guard report != nil else { return false }
        // Told by the branch that failed deepest: the form the value came
        // nearest to.
        var best: [Failure] = []
        var bestDepth = -1
        var bestNamed = false
        for branch in branches {
            var found: [Failure]? = []
            _ = check(value, branch, at: path, &found)
            let faults = found ?? []
            let depth = faults.map { $0.path.split(separator: "/").count }.max() ?? 0
            // A form the value itself names first (one whose `kind` it gives,
            // say): a link that says its kind is told what that kind needs,
            // not what another form does. Then the deepest, then the one
            // with the fewest faults. Found by Codex.
            let named = !faults.contains { $0.namesAnotherForm }
            if bestDepth < 0 || (named ? 1 : 0, depth, -faults.count) > (bestNamed ? 1 : 0, bestDepth, -best.count) {
                best = faults
                bestDepth = depth
                bestNamed = named
            }
        }
        if let described = node.description { report?.append(Failure(path: path, message: described)) }
        report? += best
        return false
    }

    /// The keywords that judge `value` itself, walking no further in.
    @inline(never)
    private func leaves(_ value: Value, _ node: Node, at path: String, _ report: inout [Failure]?) -> Bool {
        var valid = true
        // A message is made only where it is read.
        let reporting = report != nil
        func fail(at: String? = nil, _ message: @autoclosure () -> String) -> Bool {
            valid = false
            if reporting { report?.append(Failure(path: at ?? path, message: message())) }
            return !reporting
        }
        if let types = node.types, !types.contains(where: { Self.isOfType(value, $0) }) {
            if fail("Expected \(types.joined(separator: " or ")).") { return false }
        }
        if let choices = node.choices, !choices.contains(where: { $0 == value }) {
            if fail("Expected one of \(choices.map(\.described).joined(separator: ", ")).") { return false }
            if choices.count == 1, reporting { report![report!.count - 1].namesAnotherForm = true }
        }
        if let constant = node.constant, !(constant == value) {
            if fail("Expected \(constant.described).") { return false }
            if reporting { report![report!.count - 1].namesAnotherForm = true }
        }
        switch value {
        case .number(let number):
            if let minimum = node.minimum, number < minimum, fail("Expected at least \(Value.number(minimum).described).") { return false }
            if let maximum = node.maximum, number > maximum, fail("Expected at most \(Value.number(maximum).described).") { return false }
        case .decimal(let number):
            if let minimum = node.minimum, number < Decimal(minimum), fail("Expected at least \(Value.number(minimum).described).") { return false }
            if let maximum = node.maximum, number > Decimal(maximum), fail("Expected at most \(Value.number(maximum).described).") { return false }
        case .string(let string):
            if node.minLength != nil || node.maxLength != nil {
                let count = string.unicodeScalars.count
                if let least = node.minLength, count < least, fail(least == 1 ? "Expected words, not an empty string." : "Expected at least \(least) characters.") { return false }
                if let most = node.maxLength, count > most, fail("Expected at most \(most) characters.") { return false }
            }
            if let pattern = node.pattern, pattern.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) == nil {
                if fail(node.description ?? "Expected words matching \(node.patternSource).") { return false }
            }
        case .object(let object):
            // Told where the key belongs, as a field given wrong is.
            for key in node.required where object[key] == nil {
                if fail(at: reporting ? path + "/" + Self.escaped(key) : "", "Needs `\(key)`.") { return false }
            }
            for (key, needed) in node.dependencies where object[key] != nil {
                for other in needed where object[other] == nil {
                    if fail("`\(key)` needs `\(other)` beside it.") { return false }
                }
            }
        case .array(let array):
            if let least = node.minItems, array.count < least, fail("Expected at least \(least) items.") { return false }
            if let most = node.maxItems, array.count > most, fail(most == 0 ? "Expected none here." : "Expected at most \(most) items.") { return false }
        default:
            break
        }
        return valid
    }

    private static func isOfType(_ value: Value, _ type: String) -> Bool {
        switch (type, value) {
        case ("integer", .number(let number)): return number == number.rounded()
        case ("number", .number), ("number", .decimal): return true
        case ("integer", .decimal(let decimal)):
            var given = decimal, whole = Decimal()
            NSDecimalRound(&whole, &given, 0, .plain)
            return whole == decimal
        case ("string", .string): return true
        case ("boolean", .bool): return true
        case ("object", .object): return true
        case ("array", .array): return true
        case ("null", .null): return true
        default: return false
        }
    }

    /// Where `value` holds a number no JSON can: Apple's Foundation reads
    /// `-1e500` as infinity, which no draft-07 keyword refuses and no writer
    /// can write back. Found by Codex.
    static func unwritableNumbers(in value: Any, at path: String = "") -> [Failure] {
        if let object = value as? [String: Any] {
            return object.keys.sorted().flatMap { unwritableNumbers(in: object[$0]!, at: path + "/" + escaped($0)) }
        }
        if let array = value as? [Any] {
            return array.indices.flatMap { unwritableNumbers(in: array[$0], at: path + "/" + String($0)) }
        }
        if let number = value as? NSNumber, !isBool(value), !number.doubleValue.isFinite {
            return [Failure(path: path, message: "A number too large for JSON to hold.")]
        }
        return []
    }

    private static func scalar(_ value: Any) -> Bool { value is String || number(value) != nil || isBool(value) }

    static func isBool(_ value: Any) -> Bool {
        LampJSONNumber.isBoolean(value)
    }

    /// A number JSON can hold: a non-finite one, which Apple's Foundation
    /// reads `-1e500` as (Linux's refuses the text), is of no JSON type at
    /// all. Found by Codex.
    static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, !isBool(value) else { return nil }
        let double = LampJSONNumber.double(number)
        return double.isFinite ? double : nil
    }
}
