import Foundation
import Testing
@testable import LampModuleKit

/// The 2.3 schema against the builder that reads what it describes (step 4,
/// commit 10). What the schema admits, the builder accepts; what only the
/// builder can judge is named, each case the schema admitting and the
/// builder refusing; and what both refuse, both do.
struct CommentarySchemaDifferentialTests {
    private enum Step: CustomStringConvertible {
        case key(String), index(Int)
        var description: String {
            switch self {
            case .key(let key): "/\(key)"
            case .index(let index): "/\(index)"
            }
        }
    }

    static func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent(name)
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// Every node of a JSON value, with its path.
    private static func nodes(_ value: Any, at path: [Step] = []) -> [([Step], Any)] {
        var found: [([Step], Any)] = [(path, value)]
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() { found += nodes(object[key]!, at: path + [.key(key)]) }
        } else if let list = value as? [Any] {
            for (index, item) in list.enumerated() { found += nodes(item, at: path + [.index(index)]) }
        }
        return found
    }

    /// `root` with the node at `path` replaced, or removed for nil.
    private static func setting(_ root: Any, at path: [Step], to value: Any?) -> Any? {
        guard let step = path.first else { return value }
        let rest = Array(path.dropFirst())
        switch step {
        case .key(let key):
            guard var object = root as? [String: Any] else { return root }
            object[key] = rest.isEmpty ? value : setting(object[key] as Any, at: rest, to: value)
            return object
        case .index(let index):
            guard var list = root as? [Any], index <= list.count else { return root }
            if rest.isEmpty {
                // One past the end appends.
                if index == list.count { if let value { list.append(value) } } else if let value { list[index] = value } else { list.remove(at: index) }
            } else if let next = setting(list[index], at: rest, to: value) {
                list[index] = next
            }
            return list
        }
    }

    /// The builder's refusals the schema cannot state, by what each says:
    /// one value against another, or the volume as a whole. A mutant
    /// refused for one of these alone is no gap in the schema.
    private static let onlyTheBuilders = [
        "No unit cites note", "which the volume's footnotes do not define",
        "covers no words", "falls outside its text", "in its own book", "chapters;", "names none",
        "starts no earlier", "Another unit at this verse declares", "A verse note on this passage is given already",
        "No reader draws", "ends no earlier", "Another media entry",
        "Another block of this volume has the id", "Another front-matter section", "within the label", "No media entry has",
        "names two notes", "characters within its text", "lies outside its text", "names its page in",
    ]

    private struct Judges {
        let evaluator: DraftSevenEvaluator
        let schema: [String: Any]

        func schemaAdmits(_ volume: Any) throws -> Bool { try evaluator.validates(volume) }

        func builderRefuses(_ volume: Any) -> Bool {
            guard let root = volume as? [String: Any] else { return true }
            return ModuleJSONInspector().inspect(root: root, sourceFilename: "volume.json").issues.contains { $0.severity == .error }
        }
    }

    private static func judges() throws -> Judges {
        let schema = try load("commentary_schema.json")
        return Judges(evaluator: DraftSevenEvaluator(root: schema), schema: schema)
    }

    /// A source-tracked twin of the example: one passage built from its
    /// entries, one entry given as blocks.
    static func sourceTracked(_ example: [String: Any]) -> [String: Any] {
        var volume = example
        volume["extraction"] = ["sourceTracked": true]
        volume.removeValue(forKey: "frontMatter")
        volume["chapters"] = [[
            "chapter": 1,
            "pericopae": [[
                "id": "p", "title": "The Word", "sv": 43_001_001, "ev": 43_001_005, "sourceOrder": 1,
                "content": [
                    ["type": "heading", "content": ["text": "The Word"]],
                    ["type": "commentary", "sv": 43_001_001, "content": ["text": "1 In the beginning.", "footnote_refs": [["id": "n1", "offset": 3]]],
                     "displayPrefixLength": 2, "source": ["volumeId": "V", "sourceFile": "f", "lineStart": 1, "lineEnd": 1]],
                    ["type": "paragraph", "sv": 43_001_003, "blocks": [["type": "paragraph", "content": ["text": "Through him.", "footnote_refs": [["id": "n2", "offset": 3]]]]]],
                ],
            ]],
        ]]
        return volume
    }

    /// Both volumes the schema and the builder are held on: valid, and
    /// valid to both.
    @Test func theVolumesHeldToAreValidToBoth() throws {
        let judges = try Self.judges()
        let example = try Self.load("commentary_rich_example.json")
        for volume in [example, Self.sourceTracked(example)] {
            #expect(try judges.schemaAdmits(volume))
            #expect(!judges.builderRefuses(volume), "\(ModuleJSONInspector().inspect(root: volume, sourceFilename: "v").issues)")
        }
    }

    /// The mutants of `volume`: an unknown key at every object, every value
    /// as each other kind of JSON value and at its kind's edges, each key
    /// left out, and every key a 2.3 unit may give added at every unit.
    /// Made in one order every time, which the pieces each take every
    /// fourth of.
    static func mutants(of volume: Any) -> [(String, Any)] {
        let all = nodes(volume)
        // Every key the volume gives anywhere, with a value it gives it.
        var keys: [String: Any] = [:]
        for (path, value) in all { if case .key(let key)? = path.last, keys[key] == nil { keys[key] = value } }
        let units = all.filter { path, value in
            guard value is [String: Any], case .index? = path.last else { return false }
            return path.contains { if case .key(let key) = $0 { return ["chapters", "sections", "subsections", "pericopae", "verses", "content", "footnotes", "media"].contains(key) }; return false }
        }
        var mutants: [(String, Any)] = []
        for (path, value) in all {
            let at = path.map(\.description).joined()
            if value is [String: Any] {
                mutants.append(("unknown key at \(at)", setting(volume, at: path + [.key("unreadByAnyone")], to: 1) as Any))
            }
            for other: Any in ["x", 7, 7.5, true, NSNull(), [Any](), [String: Any]()] where type(of: other) != type(of: value) {
                mutants.append(("\(at) as \(other)", setting(volume, at: path, to: other) as Any))
            }
            // And values of its own kind at their edges, and each key
            // left out: a kind's edges and a missing field were where
            // the schema and the builder parted. Found by Codex.
            if value is String {
                for other in ["", "   ", "a\u{0}b", "unlikely-value"] {
                    mutants.append(("\(at) as \(other.debugDescription)", setting(volume, at: path, to: other) as Any))
                }
            } else if let number = DraftSevenEvaluator.number(value) {
                for other: Any in [0, -1, 2_147_483_648, Int(number) + 1] {
                    mutants.append(("\(at) as \(other)", setting(volume, at: path, to: other) as Any))
                }
            }
            if case .key? = path.last {
                mutants.append(("\(at) left out", setting(volume, at: path, to: nil) as Any))
            }
        }
        for (path, unit) in units {
            let at = path.map(\.description).joined()
            // In the keys' order, not the dictionary's, which differs
            // from one dictionary to the next: each piece makes the
            // mutants afresh and takes every fourth (Codex, round 1).
            for key in keys.keys.sorted() where (unit as? [String: Any])?[key] == nil {
                mutants.append(("\(key) added at \(at)", setting(volume, at: path + [.key(key)], to: keys[key]!) as Any))
            }
        }
        return mutants
    }

    /// Made twice, the mutants come in the same order: a piece that made
    /// them in another would run some twice and others never.
    @Test func theMutantsAreMadeInOneOrder() throws {
        let example = try Self.load("commentary_rich_example.json")
        for volume in [example, Self.sourceTracked(example)] {
            let names = Self.mutants(of: volume).map(\.0)
            #expect(names.count > 100)
            #expect(Self.mutants(of: volume).map(\.0) == names)
        }
    }

    /// How many pieces the mutants are cut into, a piece a test case, so
    /// they spread over the cores: a piece takes every `pieces`th mutant of
    /// each volume, from its own.
    static let pieces = 4

    /// What the schema admits, the builder accepts, over generated volumes:
    /// an unknown key at every object, every value as each other kind of
    /// JSON value, every key a 2.3 unit may give added at every unit. The
    /// whole asked for more than 50 admitted; each piece asks for a quarter.
    @Test(arguments: 0..<pieces)
    func whatTheSchemaAdmitsTheBuilderAccepts(piece: Int) throws {
        let judges = try Self.judges()
        let example = try Self.load("commentary_rich_example.json")
        var failures: [String] = []
        var admitted = 0
        var tried = 0
        for volume in [example, Self.sourceTracked(example)] {
            let mutants = Self.mutants(of: volume)
            for (index, (name, mutant)) in mutants.enumerated() where index % Self.pieces == piece {
                tried += 1
                // And the other way, which the inspector's schema pass makes
                // so: what the schema refuses is refused, told at a place in
                // the volume (or, for a field left out, beside it).
                guard try judges.schemaAdmits(mutant) else {
                    // A root of no object is refused before it is inspected.
                    guard let root = mutant as? [String: Any] else { continue }
                    let errors = ModuleJSONInspector().inspect(root: root, sourceFilename: "v").issues.filter { $0.severity == .error }
                    // Where it no longer says it is 2.3 the schema pass is not
                    // reached, and the checks every version has refuse it.
                    let rich = (root["meta"] as? [String: Any])?["schemaVersion"] as? String == "2.3"
                    if errors.isEmpty || (rich && !errors.allSatisfy({ Self.placeIsIn(mutant, $0.path) })) {
                        failures.append("\(name): refused by the schema, but \(errors.isEmpty ? "not by the inspector" : "told at \(errors.map(\.path))")")
                    }
                    continue
                }
                admitted += 1
                let errors = ModuleJSONInspector().inspect(root: mutant as! [String: Any], sourceFilename: "v").issues.filter { $0.severity == .error }
                let unexplained = errors.filter { issue in !Self.onlyTheBuilders.contains { issue.message.contains($0) } }
                if !unexplained.isEmpty {
                    failures.append("\(name): \(unexplained.prefix(2).map { "\($0.path) \($0.message)" })")
                }
            }
        }
        #expect(admitted > 50 / Self.pieces, "too few mutants admitted to say anything: \(admitted) of \(tried)")
        #expect(failures.isEmpty, "\(failures.count) of \(admitted) admitted:\n\(failures.prefix(25).joined(separator: "\n"))")
    }

    /// Whether a JSON pointer names a place in `volume`, or a field left
    /// out of a place in it.
    static func placeIsIn(_ volume: Any, _ pointer: String) -> Bool {
        var here: Any = volume
        let parts = pointer == "/" ? [] : pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map {
            $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        }
        for (index, part) in parts.enumerated() {
            let next: Any?
            if let object = here as? [String: Any] {
                next = object[part]
            } else if let array = here as? [Any], let at = Int(part), array.indices.contains(at) {
                next = array[at]
            } else {
                next = nil
            }
            guard let next else { return index == parts.count - 1 && here is [String: Any] }
            here = next
        }
        return true
    }

    /// What only the builder judges: one value against another, or the
    /// volume as a whole. The schema admits each, and the builder refuses
    /// it. This is the README's list.
    @Test func whatOnlyTheBuilderJudges() throws {
        let judges = try Self.judges()
        let example = try Self.load("commentary_rich_example.json")
        let verse: [Step] = [.key("chapters"), .index(0), .key("verses"), .index(1)]
        let section: [Step] = [.key("chapters"), .index(0), .key("sections"), .index(0)]
        let cases: [(String, Any?)] = [
            ("an end before its start", Self.setting(example, at: verse + [.key("ev")], to: 43_001_002)),
            // Each range kept in order, so it is its book or chapter refused.
            // Found by Codex.
            ("a verse in a chapter its book has not", Self.setting(example, at: verse + [.key("sv")], to: 43_022_001).flatMap {
                Self.setting($0, at: verse + [.key("ev")], to: 43_022_002) }),
            ("a verse in another book", Self.setting(example, at: verse + [.key("sv")], to: 44_001_003).flatMap {
                Self.setting($0, at: verse + [.key("ev")], to: 44_001_005) }),
            ("a unit before the one it is in", Self.setting(example, at: section + [.key("subsections"), .index(0), .key("sv")], to: 43_001_000)),
            ("a marker past its text", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("footnote_refs"), .index(0), .key("offset")], to: 999)),
            ("a note cited and not defined", Self.setting(example, at: [.key("footnotes"), .index(1)], to: nil)),
            ("a note defined and not cited", Self.setting(example, at: [.key("footnotes"), .index(2)], to: ["id": "n3", "content": ["text": "Unused."]])),
            ("one block id twice", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(5), .key("id")], to: "opening")),
            ("one front-matter id twice", Self.setting(example, at: [.key("frontMatter"), .key("sections"), .index(0), .key("sections"), .index(0), .key("id")], to: "intro")),
            ("one declared id twice at a verse", Self.setting(example, at: [.key("chapters"), .index(0), .key("pericopae"), .index(0)], to: [
                "id": "prologue", "title": "Again", "sv": 43_001_001, "verses": [[String: Any]](),
            ])),
            ("two notes on one passage", Self.setting(example, at: verse + [.key("suffix")], to: nil).flatMap {
                Self.setting($0, at: [.key("chapters"), .index(0), .key("verses"), .index(2)], to: ["sv": 43_001_003, "ev": 43_001_005, "commentary": ["text": "Again."]])
            }),
            ("one file named twice, as a Mac tells names apart", Self.setting(example, at: [.key("media"), .index(1), .key("filename")], to: "Prologue-Map.png")),
            ("a span past its text", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: ["type": "bold", "start": 100, "end": 105])),
            // A block's text clips a span that runs past it, but refuses one
            // that covers none of it. Found by Codex.
            ("a block span past its text", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(4)], to: ["type": "bold", "start": 100, "end": 105])),
            // A span of no width styles nothing: only a page or media marker
            // is a point. An id too long to name its file. Found by Codex.
            ("a span of no width", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: ["type": "bold", "start": 2, "end": 2])),
            ("a block span of no width", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(4)], to: ["type": "bold", "start": 3, "end": 3])),
            ("a page marker naming no page", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(3)], to: ["type": "page", "start": 18, "end": 18])),
            ("an id too long for its file", Self.setting(example, at: [.key("meta"), .key("id")], to: String(repeating: "a", count: 251))),
            // And in front matter, which no older reader shows. Found by Codex.
            ("a front-matter span past its text", Self.setting(example, at: [.key("frontMatter"), .key("sections"), .index(0), .key("blocks"), .index(1), .key("content"), .key("annotations")], to: [["type": "bold", "start": 100, "end": 105]])),
            // Letters of any script, which draft-07 cannot name portably.
            ("an id no file can be named by", Self.setting(example, at: [.key("meta"), .key("id")], to: "EXR/John")),
        ]
        // The refusal each case is for, by what it says.
        let said = [
            "an end before its start": "ends no earlier", "a verse in a chapter its book has not": "chapters;",
            "a verse in another book": "in its own book", "a unit before the one it is in": "starts no earlier",
            "a marker past its text": "outside its text", "a note cited and not defined": "do not define",
            "a note defined and not cited": "No unit cites", "one block id twice": "Another block of this volume",
            "one front-matter id twice": "Another front-matter section", "one declared id twice at a verse": "Another unit at this verse",
            "two notes on one passage": "given already", "one file named twice, as a Mac tells names apart": "Another media entry",
            "an id no file can be named by": "safe as a .lamp filename", "a span past its text": "outside its text", "a block span past its text": "outside its text", "a span of no width": "covers no words", "a block span of no width": "covers no words", "an id too long for its file": "at most 250 bytes", "a page marker naming no page": "names its page", "a front-matter span past its text": "outside its text",
        ]
        for (name, volume) in cases {
            let volume = try #require(volume, "\(name)")
            #expect(try judges.schemaAdmits(volume), "the schema refuses \(name), which only the builder can judge")
            let errors = ModuleJSONInspector().inspect(root: volume as! [String: Any], sourceFilename: "v").issues.filter { $0.severity == .error }
            let expected = try #require(said[name], "\(name)")
            #expect(errors.contains { $0.message.contains(expected) }, "the builder does not refuse \(name) for it: \(errors.map(\.message))")
        }
    }

    /// A scripture link with no passage of its own, which an older reader
    /// opens: the schema refuses it, and so the inspector does, holding a
    /// 2.3 volume to its schema; the builder, which never refuses a dead
    /// link, would only have warned. Found by Codex.
    @Test func aLinkWithNoPassageOfItsOwnIsRefused() throws {
        let judges = try Self.judges()
        let example = try Self.load("commentary_rich_example.json")
        let volume = try #require(Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(1), .key("commentary"), .key("annotations"), .index(1)], to: [
            "type": "scripture", "start": 0, "end": 4, "data": ["target": ["sv": 43_003_016]],
        ]) as? [String: Any])
        #expect(try !judges.schemaAdmits(volume))
        let issues = ModuleJSONInspector().inspect(root: volume, sourceFilename: "v").issues
        #expect(issues.contains { $0.severity == .error && $0.path.hasPrefix("/chapters/0/verses/1/commentary/annotations/1") }, "\(issues)")
        // And one whose target names front matter, which that form cannot
        // open. Found by Codex.
        let frontTarget = try #require(Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(1), .key("commentary"), .key("annotations"), .index(1)], to: [
            "type": "scripture", "start": 0, "end": 4, "data": ["sv": 43_003_016, "target": ["book": 43, "section": "intro"]],
        ]) as? [String: Any])
        #expect(try !judges.schemaAdmits(frontTarget))
    }

    /// What both refuse: the schema states it, and the builder does it.
    @Test func whatBothRefuse() throws {
        let judges = try Self.judges()
        let example = try Self.load("commentary_rich_example.json")
        let verse: [Step] = [.key("chapters"), .index(0), .key("verses"), .index(1)]
        let cases: [(String, Any?)] = [
            ("a body given twice", Self.setting(example, at: verse + [.key("blocks")], to: [["type": "paragraph", "content": ["text": "x"]]])),
            ("a note under /chapters", Self.setting(example, at: verse + [.key("footnotes")], to: [["id": "n9", "content": ["text": "x"]]])),
            ("a 2.2 front-matter field", Self.setting(example, at: [.key("frontMatter"), .key("dedication")], to: "To readers")),
            ("a section with no verse", Self.setting(example, at: [.key("chapters"), .index(0), .key("sections"), .index(0), .key("sv")], to: nil)),
            ("entries outside a source-tracked volume", Self.setting(example, at: [.key("chapters"), .index(0), .key("pericopae"), .index(0), .key("content")], to: [["type": "commentary", "content": ["text": "x"]]])),
            ("a field no unit reads", Self.setting(example, at: verse + [.key("notes")], to: "x")),
            ("a field no block reads", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("colour")], to: "red")),
            ("a media file in a folder", Self.setting(example, at: [.key("media"), .index(0), .key("filename")], to: "maps/prologue-map.png")),
            ("a top-level note list", Self.setting(example, at: [.key("footnoteIds")], to: ["n1"])),
            ("a book no reader names", Self.setting(example, at: [.key("bookNumber")], to: 67)),
            ("an offset past any text", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(0), .key("end")], to: 3_000_000_000)),
            // Found by Codex: a body at the top; a dictionary's or no title in
            // a commentary's meta; a style that is no string; a NUL in a
            // suffix or a declared id; a picture naming no media; a block's
            // note span naming no note.
            ("a body at the top", Self.setting(example, at: [.key("blocks")], to: [["type": "paragraph", "content": ["text": "x"]]])),
            ("a dictionary's meta", Self.setting(example, at: [.key("meta"), .key("type")], to: "dictionary")),
            ("an empty title", Self.setting(example, at: [.key("meta"), .key("title")], to: "")),
            ("a style that is no string", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(0), .key("data"), .key("style")], to: true)),
            ("a NUL in a suffix", Self.setting(example, at: verse + [.key("suffix")], to: "a\u{0}b")),
            ("a NUL in a declared id", Self.setting(example, at: [.key("chapters"), .index(0), .key("sections"), .index(0), .key("id")], to: "pro\u{0}logue")),
            ("an image naming no media", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(3), .key("children"), .index(0), .key("mediaId")], to: "")),
            ("a source-tracking that is words", Self.setting(example, at: [.key("extraction")], to: ["sourceTracked": "true"])),
            ("an empty id", Self.setting(example, at: [.key("meta"), .key("id")], to: "")),
            ("a picture of no kind", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: [
                "type": "media", "start": 0, "end": 0, "data": ["mediaId": "talk", "mediaType": "picture"],
            ])),
            // Found by Codex: a field of meta nothing reads; a body inside a
            // text; an entry of no role; a scalar where a list is stored; a
            // figure's own picture; a link with no passage of its own.
            ("a field of meta nothing reads", Self.setting(example, at: [.key("meta"), .key("autor")], to: "A")),
            ("a body inside a text", Self.setting(example, at: verse + [.key("commentary"), .key("blocks")], to: [[String: Any]]())),
            ("a scalar abbreviations", Self.setting(example, at: [.key("abbreviations")], to: "MT")),
            ("a figure's own picture", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(3), .key("mediaId")], to: "prologue-map")),
            // Found by Codex: a meta value of another kind; an id no file
            // can be named by; a data field nothing reads; a blank title
            // with a NUL; a passage link naming front matter.
            ("an author that is a list", Self.setting(example, at: [.key("meta"), .key("author")], to: ["A", "B"])),
            ("a year that is words", Self.setting(example, at: [.key("meta"), .key("year")], to: "2024")),
            ("a NUL in a title", Self.setting(example, at: [.key("meta"), .key("title")], to: "Notes\u{0} on John")),
            ("an abbreviation that is a number", Self.setting(example, at: [.key("abbreviations")], to: [42])),
            ("a target on an emphasis", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: [
                "type": "emphasis", "start": 0, "end": 4, "data": ["target": ["sv": 43_003_016]],
            ])),
            ("a data field nothing reads", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(0), .key("data"), .key("lexiconID")], to: "x")),
            ("a blank title with a NUL", Self.setting(example, at: [.key("frontMatter"), .key("sections"), .index(0), .key("title")], to: " \u{0} ")),
            // Found by Codex: a span past its text; an annotation of no
            // type a reader draws, or no object.
            ("an annotation of no type a reader draws", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: ["type": "emphais", "start": 0, "end": 1])),
            ("an annotation that is no object", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: 7)),
            // Round 8, found by Codex, each now refused by the schema pass:
            // a note's prose beside its content, a style of no string, a
            // paragraph of no content, a number no JSON holds.
            ("a note's prose beside its content", Self.setting(example, at: [.key("footnotes"), .index(0), .key("text")], to: "prose")),
            ("a style of no string", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(4), .key("data")], to: ["style": true])),
            ("a paragraph of no content", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content")], to: nil)),
            ("a number no JSON holds", Self.setting(example, at: [.key("indices")], to: ["a": -Double.infinity])),
            // Round 13: no `sourceVolumes`, whose entries nothing reads.
            ("source volumes nothing reads", Self.setting(example, at: [.key("sourceVolumes")], to: [["volumeId": "v"]])),
            // Round 11: a style a reader draws, in plain text as in a block.
            ("a style no reader draws", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(1), .key("commentary"), .key("annotations"), .index(1)], to: [
                "type": "emphasis", "start": 0, "end": 4, "data": ["style": "blod"],
            ])),
            // Round 10: a range in a list closed, `end` for `ev` refused.
            ("a range's field no reader reads", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(1), .key("commentary"), .key("annotations"), .index(1)], to: [
                "type": "scripture", "start": 0, "end": 4, "data": ["refs": [["sv": 43_003_016, "end": 43_003_018]]],
            ])),
            // Found by Codex: a block of no kind; a figure's child of none; a
            // block span of no type a reader draws, in front matter too; an
            // offset left out; a title of a nonbreaking space.
            ("a block of no kind", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("type")], to: "heding")),
            ("a figure's child of no kind", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(3), .key("children"), .index(1), .key("type")], to: "chart")),
            ("a block span of no type", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(4), .key("type")], to: "emphais")),
            ("a front-matter span of no type", Self.setting(example, at: [.key("frontMatter"), .key("sections"), .index(0), .key("blocks"), .index(1), .key("content"), .key("annotations")], to: [["type": "emphais", "start": 0, "end": 3]])),
            ("an offset left out", Self.setting(example, at: verse + [.key("commentary"), .key("annotations"), .index(1)], to: ["type": "bold", "end": 3])),
            ("a title of a nonbreaking space", Self.setting(example, at: [.key("frontMatter"), .key("sections"), .index(0), .key("title")], to: "\u{A0}")),
            ("a block's note span naming no note", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(5)], to: ["type": "footnote", "start": 0, "end": 2])),
            // Records that a block span's `id` stays refused now that the
            // model reads a footnote span's as its note: the builder's schema
            // pass refuses it, whether or not the model reads it.
            ("a block's note span naming its note by id", Self.setting(example, at: [.key("chapters"), .index(0), .key("verses"), .index(0), .key("blocks"), .index(0), .key("content"), .key("annotations"), .index(5)], to: ["type": "footnote", "start": 0, "end": 2, "id": "n1"])),
        ]
        for (name, volume) in cases {
            let volume = try #require(volume, "\(name)")
            #expect(try !judges.schemaAdmits(volume), "the schema admits \(name)")
            #expect(judges.builderRefuses(volume), "the builder accepts \(name)")
        }
    }
}
