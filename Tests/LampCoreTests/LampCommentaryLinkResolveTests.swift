import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// Compiled volumes for following commentary links (step 6, commit 7).
private enum Volumes {
    final class Fixture {
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-commentary-links-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        /// The database `json` compiles to, opened.
        func database(_ json: Data) throws -> DatabaseQueue {
            let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            let id = try #require((object["meta"] as? [String: Any])?["id"] as? String)
            // Named for its module, as the compiler requires, in a folder of
            // its own so a test can compile one twice.
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let archive = folder.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(data: json, sourceFilename: "\(id).json", destinationURL: archive)
            let url = archive.deletingPathExtension().appendingPathExtension("sqlite")
            try ((Data(contentsOf: archive) as NSData).decompressed(using: .zlib) as Data).write(to: url)
            return try DatabaseQueue(path: url.path)
        }

        func database(_ json: String) throws -> DatabaseQueue {
            try database(Data(json.utf8))
        }
    }

    static let rich = "EXR_John"

    /// The published rich example, with three more block ids: on the
    /// figure's picture, on a block of the prologue's subsection (a row
    /// below the prologue, filed in chapter 2), and on a block of the
    /// front matter's nested outline section.
    static func richExample() throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas").appendingPathComponent("commentary_rich_example.json")
        var volume = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])

        var chapters = try #require(volume["chapters"] as? [[String: Any]])
        var verses = try #require(chapters[0]["verses"] as? [[String: Any]])
        var blocks = try #require(verses[0]["blocks"] as? [[String: Any]])
        #expect(blocks[3]["id"] as? String == "fig-prologue")
        var parts = try #require(blocks[3]["children"] as? [[String: Any]])
        parts[0]["id"] = "fig-map"
        blocks[3]["children"] = parts
        verses[0]["blocks"] = blocks
        chapters[0]["verses"] = verses
        var sections = try #require(chapters[0]["sections"] as? [[String: Any]])
        var subsections = try #require(sections[0]["subsections"] as? [[String: Any]])
        subsections[0]["blocks"] = [["type": "paragraph", "id": "first-sign", "content": ["text": "Water becomes wine."]]]
        sections[0]["subsections"] = subsections
        chapters[0]["sections"] = sections
        volume["chapters"] = chapters

        var frontMatter = try #require(volume["frontMatter"] as? [String: Any])
        var front = try #require(frontMatter["sections"] as? [[String: Any]])
        var nested = try #require(front[0]["sections"] as? [[String: Any]])
        var outlineBlocks = try #require(nested[0]["blocks"] as? [[String: Any]])
        outlineBlocks[0]["id"] = "outline-plan"
        nested[0]["blocks"] = outlineBlocks
        front[0]["sections"] = nested
        frontMatter["sections"] = front
        volume["frontMatter"] = frontMatter
        return try JSONSerialization.data(withJSONObject: volume)
    }

    /// A row as a test names it: a unit by its kind, verse and title, front
    /// matter by its section id, read in `module`. With `ids`, its stored id
    /// too, less the `<module>:` a phone-shaped database gives it.
    static func label(
        _ row: LampCommentaryReader.LinkedRow, unit: Bool, in db: Database, module: String, prefix: String? = nil
    ) throws -> String {
        let stored = prefix.map { row.id.hasPrefix($0) ? String(row.id.dropFirst($0.count)) : "unprefixed \(row.id)" }
        let id = stored.map { " [\($0)]" } ?? ""
        if unit {
            guard let found = try Row.fetchOne(db, sql: """
                SELECT unit_type, sv, title FROM commentary_units WHERE id = ? COLLATE BINARY AND module_id = ? COLLATE BINARY
                """, arguments: [row.id, module]) else { return "no such unit \(row.id)" }
            let title: String? = found["title"]
            return "\(found["unit_type"] as String) \(found["sv"] as Int) \(title ?? "∅") (\(row.bookNumber) \(row.chapterNumber.map(String.init) ?? "∅"))\(id)"
        }
        guard let section = try String.fetchOne(db, sql: """
            SELECT section_id FROM commentary_front_matter WHERE id = ? COLLATE BINARY AND module_id = ? COLLATE BINARY
            """, arguments: [row.id, module]) else { return "no such section \(row.id)" }
        return "front \(section) (\(row.bookNumber) \(row.chapterNumber.map(String.init) ?? "∅"))\(id)"
    }

    /// Where a destination opens, as a test names it.
    static func describe(
        _ destination: LampCommentaryReader.LinkDestination?, in db: Database, module: String, prefix: String? = nil
    ) throws -> String {
        func block(_ block: LampCommentaryReader.LinkedBlock?, unit: Bool) throws -> String {
            guard let block else { return "" }
            let place = "\(block.anchor.block)" + (block.anchor.child.map { ".\($0)" } ?? "")
            return " @ \(place) in " + (try label(block.row, unit: unit, in: db, module: module, prefix: prefix))
        }
        switch destination {
        case nil:
            return "nothing"
        case let .unit(row, found)?:
            return "unit " + (try label(row, unit: true, in: db, module: module, prefix: prefix)) + (try block(found, unit: true))
        case let .frontMatter(row, found)?:
            return (try label(row, unit: false, in: db, module: module, prefix: prefix)) + (try block(found, unit: false))
        case let .passage(reference, endReference)?:
            return "passage \(reference)" + (endReference.map { "-\($0)" } ?? "")
        }
    }

    /// A link's fields, given as a URL's parameters and as a target's JSON
    /// in a commentary of `module`: the two links, which must be one.
    static func links(_ fields: [String: String], module: String) throws -> (url: LampApplicationLink?, target: LampApplicationLink?) {
        let ascii = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        var components = URLComponents()
        components.scheme = "lampbible"
        components.host = "commentary"
        components.percentEncodedQuery = (["module": module].merging(fields) { a, _ in a })
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: ascii)!)" }
            .joined(separator: "&")
        let fromURL = LampApplicationLink(url: try #require(components.url))
        var json: [String: Any] = [:]
        for (name, value) in fields {
            json[name] = ["sv", "ev", "book"].contains(name) ? (Int(value).map { $0 as Any } ?? value) : value
        }
        let target = try JSONDecoder().decode(LampLinkTarget.self, from: JSONSerialization.data(withJSONObject: json))
        let fromTarget = LampApplicationLink(target: target, containingKind: "commentary", containingModuleID: module)
        return (fromURL, fromTarget)
    }

    /// The link `fields` make, read both ways and resolved both ways: the
    /// one answer, or a record of the disagreement.
    static func resolved(
        _ fields: [String: String], module: String, in db: Database, prefix: String? = nil
    ) throws -> String {
        let (fromURL, fromTarget) = try links(fields, module: module)
        let viaURL = try describe(fromURL.flatMap { try LampCommentaryReader.resolve($0, in: db) }, in: db, module: module, prefix: prefix)
        let viaTarget = try describe(fromTarget.flatMap { try LampCommentaryReader.resolve($0, in: db) }, in: db, module: module, prefix: prefix)
        guard fromURL != nil, fromURL == fromTarget, viaURL == viaTarget else {
            return "URL \(String(describing: fromURL)) → \(viaURL); target \(String(describing: fromTarget)) → \(viaTarget)"
        }
        return viaURL
    }

    static let other = "OTHER_John"

    /// The rich example as the phone holds it: one database of two
    /// modules, `rich` and `other`, each row's id and parent named
    /// `<module>:<id>` where `prefixed` and as written where not, indexed as
    /// a compiled volume is. The other module's verse note on 1:1, its
    /// subsection and its outline are gone, so a row of `rich` answering for
    /// one would show.
    static func phoneShaped(_ volume: DatabaseQueue, in fixture: Fixture, prefixed: Bool) throws -> DatabaseQueue {
        let queue = try DatabaseQueue(path: fixture.root.appendingPathComponent("shared-\(prefixed)-\(UUID().uuidString).sqlite").path)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS volume", arguments: [volume.path])
            for table in ["commentary_units", "commentary_front_matter"] {
                // No unique key on `id`: with ids as written, both modules hold one.
                try db.execute(sql: "CREATE TABLE \(table) AS SELECT * FROM volume.\(table) WHERE 0")
                try db.execute(sql: "CREATE INDEX idx_\(table)_parent ON \(table)(parent_id)")
                try db.execute(sql: "CREATE INDEX idx_\(table)_module ON \(table)(module_id)")
                try db.execute(sql: "CREATE INDEX idx_\(table)_id ON \(table)(id)")
                let columns = try LampModuleText.orderedColumnNames(in: db, table: table)
                for module in [rich, other] {
                    let source = columns.map { column -> String in
                        switch column {
                        case "module_id": return "'\(module)'"
                        case "id" where prefixed: return "'\(module):' || id"
                        case "parent_id" where prefixed: return "'\(module):' || parent_id"
                        default: return column
                        }
                    }
                    try db.execute(sql: """
                        INSERT INTO \(table) (\(columns.joined(separator: ", ")))
                        SELECT \(source.joined(separator: ", ")) FROM volume.\(table)
                        """)
                }
            }
            try db.execute(sql: "CREATE INDEX idx_units_verse ON commentary_units(sv, ev)")
            try db.execute(sql: "CREATE INDEX idx_front_section ON commentary_front_matter(module_id, book_number, section_id)")
            try db.execute(sql: """
                DELETE FROM commentary_units WHERE module_id = ? AND (sv = 43001001 AND unit_type = 'verse' OR sv = 43002001 AND unit_type = 'section')
                """, arguments: [other])
            try db.execute(sql: "DELETE FROM commentary_front_matter WHERE module_id = ? AND section_id = 'outline'", arguments: [other])
        }
        return queue
    }

    /// `volume`'s units and front matter in a database of their own, each
    /// table declared as `declared` rewrites the volume's declaration, made
    /// in `encoding` where one is given, the rows copied value for value.
    static func copied(
        _ volume: DatabaseQueue, in fixture: Fixture, encoding: String? = nil, declared: (String) -> String = { $0 }
    ) throws -> DatabaseQueue {
        let queue = try DatabaseQueue(path: fixture.root.appendingPathComponent("copy-\(UUID().uuidString).sqlite").path)
        try queue.writeWithoutTransaction { db in
            if let encoding { try db.execute(sql: "PRAGMA encoding = '\(encoding)'") }
            for table in ["commentary_units", "commentary_front_matter"] {
                let (sql, columns, rows) = try volume.read { source in
                    (
                        try #require(try String.fetchOne(source, sql: "SELECT sql FROM sqlite_master WHERE name = ?", arguments: [table])),
                        try LampModuleText.orderedColumnNames(in: source, table: table),
                        try Row.fetchAll(source, sql: "SELECT * FROM \(table)")
                    )
                }
                try db.execute(sql: declared(sql))
                let insert = "INSERT INTO \(table) (\(columns.joined(separator: ", "))) VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))"
                for row in rows {
                    try db.execute(sql: insert, arguments: StatementArguments(columns.map { row[$0] as DatabaseValue as (any DatabaseValueConvertible)? }))
                }
            }
        }
        return queue
    }

    /// The link matrix over the rich example: each link's fields, and where
    /// it opens.
    static let matrix: [(fields: [String: String], opens: String)] = [
        // With a unit: the unit at that verse declaring it.
        (["sv": "43001001", "unit": "prologue"], "unit section 43001001 Prologue (43 1)"),
        (["sv": "43001019", "ev": "43001028", "unit": "witness"], "unit pericope 43001019 John's Witness (43 1)"),
        // Without: the unit on exactly that passage.
        (["sv": "43001001"], "unit verse 43001001 ∅ (43 1)"),
        (["sv": "43001001", "ev": "43002025"], "unit section 43001001 Prologue (43 1)"),
        (["sv": "43001003", "ev": "43001005", "suffix": "a"], "unit verse 43001003 1:3-5 (43 1)"),
        // Nothing matches: the passage.
        (["sv": "43001002"], "passage 43001002"),
        (["sv": "43001003", "ev": "43001005"], "passage 43001003-43001005"),
        (["sv": "43001001", "unit": "witness"], "passage 43001001"),
        (["sv": "43001001", "unit": "prologue", "ev": "43001018"], "passage 43001001-43001018"),
        (["sv": "43001002", "anchor": "fig-prologue"], "passage 43001002"),
        // An anchor in the row found, a figure's part included.
        (["sv": "43001001", "anchor": "opening"], "unit verse 43001001 ∅ (43 1) @ 0 in verse 43001001 ∅ (43 1)"),
        (["sv": "43001001", "anchor": "fig-prologue"], "unit verse 43001001 ∅ (43 1) @ 3 in verse 43001001 ∅ (43 1)"),
        (["sv": "43001001", "anchor": "fig-map"], "unit verse 43001001 ∅ (43 1) @ 3.0 in verse 43001001 ∅ (43 1)"),
        // An anchor in a row below it, filed a chapter later.
        (["sv": "43001001", "unit": "prologue", "anchor": "first-sign"],
         "unit section 43001001 Prologue (43 1) @ 0 in section 43002001 The First Sign (43 2)"),
        // An anchor nowhere below the row: the row alone.
        (["sv": "43001001", "unit": "prologue", "anchor": "opening"], "unit section 43001001 Prologue (43 1)"),
        (["sv": "43001001", "anchor": "nowhere"], "unit verse 43001001 ∅ (43 1)"),
        // Front matter by book and section, its anchor in it or below it.
        (["book": "43", "section": "outline"], "front outline (43 ∅)"),
        (["book": "43", "section": "intro", "anchor": "outline-plan"], "front intro (43 ∅) @ 0 in front outline (43 ∅)"),
        (["book": "43", "section": "outline", "anchor": "outline-plan"], "front outline (43 ∅) @ 0 in front outline (43 ∅)"),
        (["book": "43", "section": "missing"], "nothing"),
        (["book": "1", "section": "intro"], "nothing"),
    ]
}

extension LampApplicationLinkTests {
    // MARK: Following a commentary link

    /// Each link of the matrix, given as a URL and as a target, opens the
    /// same row of the compiled rich example, and the block its anchor
    /// names.
    @Test func aCommentaryLinkOpensOneRowWhetherAURLOrATarget() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.read { (db: Database) throws in
            for (fields, opens) in Volumes.matrix {
                #expect(try Volumes.resolved(fields, module: Volumes.rich, in: db) == opens, "\(fields)")
            }
            // Another module's link opens nothing of this one's.
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue"], module: "OTHER", in: db) == "passage 43001001")
            #expect(try Volumes.resolved(["book": "43", "section": "outline"], module: "OTHER", in: db) == "nothing")
            // Only a commentary place resolves.
            #expect(try LampCommentaryReader.resolve(.book(moduleID: "B", sectionID: "s", anchor: "a"), in: db) == nil)
        }
    }

    /// Each row a link of the matrix opens, and each row holding its
    /// anchor, carries its unit's passage as stored, so a reader opens it
    /// without reading a page; a front-matter row carries none.
    @Test func aLinkedRowCarriesItsUnitsPassage() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.read { (db: Database) throws in
            func stored(_ row: LampCommentaryReader.LinkedRow) throws -> [Int?] {
                let found = try #require(try Row.fetchOne(db, sql: "SELECT sv, ev FROM commentary_units WHERE id = ? COLLATE BINARY", arguments: [row.id]))
                return [found["sv"], found["ev"]]
            }
            var units = 0, below = 0, front = 0
            for (fields, _) in Volumes.matrix {
                let link = try #require(try Volumes.links(fields, module: Volumes.rich).url)
                switch try LampCommentaryReader.resolve(link, in: db) {
                case let .unit(row, block)?:
                    #expect([row.startReference, row.endReference] == (try stored(row)), "\(fields)")
                    units += 1
                    if let block, LampExactID(block.row.id) != LampExactID(row.id) {
                        #expect([block.row.startReference, block.row.endReference] == (try stored(block.row)), "\(fields)")
                        below += 1
                    }
                case let .frontMatter(row, block)?:
                    #expect(row.startReference == nil && row.endReference == nil, "\(fields)")
                    #expect(block.map { $0.row.startReference == nil && $0.row.endReference == nil } ?? true, "\(fields)")
                    front += 1
                default:
                    continue
                }
            }
            #expect(units > 5 && below > 0 && front > 2, "\(units) \(below) \(front)")
            // As stored: the prologue on 1:1–2:25, the first sign below it on
            // 2:1–11, the verse note on 1:1 with no end.
            guard case let .unit(prologue, sign?)? = try LampCommentaryReader.resolve(
                .commentaryPassage(moduleID: Volumes.rich, reference: 43_001_001, endReference: nil, suffix: nil, unit: "prologue", anchor: "first-sign"), in: db
            ) else {
                Issue.record("no prologue")
                return
            }
            #expect(prologue.startReference == 43_001_001 && prologue.endReference == 43_002_025)
            #expect(sign.row.startReference == 43_002_001 && sign.row.endReference == 43_002_011)
            guard case let .unit(verse, nil)? = try LampCommentaryReader.resolve(
                .commentaryPassage(moduleID: Volumes.rich, reference: 43_001_001, endReference: nil, suffix: nil, unit: nil, anchor: nil), in: db
            ) else {
                Issue.record("no verse")
                return
            }
            #expect(verse.startReference == 43_001_001 && verse.endReference == nil)
        }
    }

    /// A passage that is not a whole verse is none: a REAL `ev` is not
    /// truncated to the verse before it, and a whole REAL is that verse.
    @Test func aFractionalPassageIsNone() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            try db.execute(sql: "UPDATE commentary_units SET ev = 43002025.5 WHERE sv = 43001001 AND ev = 43002025")
            try db.execute(sql: "UPDATE commentary_units SET sv = CAST(43002001 AS REAL), ev = 43002011.5 WHERE sv = 43002001 AND ev = 43002011")
        }
        try queue.read { (db: Database) throws in
            guard case let .unit(prologue, sign?)? = try LampCommentaryReader.resolve(
                .commentaryPassage(moduleID: Volumes.rich, reference: 43_001_001, endReference: nil, suffix: nil, unit: "prologue", anchor: "first-sign"), in: db
            ) else {
                Issue.record("no prologue")
                return
            }
            #expect(prologue.startReference == 43_001_001 && prologue.endReference == nil, "\(prologue)")
            #expect(sign.row.startReference == 43_002_001 && sign.row.endReference == nil, "\(sign.row)")
        }
    }

    /// A verse note before a pericope before a section on one passage, and
    /// a chapter's introduction after them all; a unit named opens itself
    /// whatever else is there.
    @Test func aPassageOpensItsVerseNoteThenPericopeThenSection() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(#"""
        {"meta":{"schemaVersion":"2.3","id":"SAME_John","type":"commentary","seriesAbbrev":"SAME","seriesFull":"Same Notes","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[{"chapter":3,"introduction":{"text":"Chapter three."},
           "sections":[{"id":"s","title":"Section","sv":43003001,"ev":43003005,"blocks":[{"type":"paragraph","content":{"text":"s"}}]},
                       {"id":"s1","title":"One verse","sv":43003001,"blocks":[{"type":"paragraph","content":{"text":"s1"}}]}],
           "pericopae":[{"id":"p","title":"Pericope","sv":43003001,"ev":43003005,"blocks":[{"type":"paragraph","content":{"text":"p"}}]}],
           "verses":[{"sv":43003001,"ev":43003005,"title":"Verse","commentary":{"text":"v"}}]}]}
        """#)
        let module = "SAME_John"
        let passage = ["sv": "43003001", "ev": "43003005"]
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(passage, module: module, in: db) == "unit verse 43003001 Verse (43 3)")
            #expect(try Volumes.resolved(passage.merging(["unit": "s"]) { a, _ in a }, module: module, in: db) == "unit section 43003001 Section (43 3)")
            #expect(try Volumes.resolved(passage.merging(["unit": "p"]) { a, _ in a }, module: module, in: db) == "unit pericope 43003001 Pericope (43 3)")
            // The one-verse section before the chapter's introduction, both
            // sections on 3:1 alone.
            #expect(try Volumes.resolved(["sv": "43003001"], module: module, in: db) == "unit section 43003001 One verse (43 3)")
        }
        try queue.write { db in try db.execute(sql: "DELETE FROM commentary_units WHERE unit_type = 'verse'") }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(passage, module: module, in: db) == "unit pericope 43003001 Pericope (43 3)")
        }
        try queue.write { db in try db.execute(sql: "DELETE FROM commentary_units WHERE unit_type = 'pericope'") }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(passage, module: module, in: db) == "unit section 43003001 Section (43 3)")
        }
        try queue.write { db in try db.execute(sql: "DELETE FROM commentary_units WHERE title = 'One verse'") }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(["sv": "43003001"], module: module, in: db) == "unit section 43003001 Chapter 3 Introduction (43 3)")
        }
    }

    /// Two sections at one verse declaring `café`, one composed and one
    /// decomposed, are two units: each link opens its own, and an anchor in
    /// one form finds no block in the other.
    @Test func idsInTwoUnicodeFormsOpenTwoUnits() throws {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database("""
        {"meta":{"schemaVersion":"2.3","id":"FORM_John","type":"commentary","seriesAbbrev":"FORM","seriesFull":"Form Notes","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[{"chapter":1,
           "sections":[{"id":"\(composed)","title":"Composed","sv":43001001,"blocks":[{"type":"paragraph","id":"\(composed)","content":{"text":"one"}}]},
                       {"id":"\(decomposed)","title":"Decomposed","sv":43001001,"blocks":[{"type":"paragraph","content":{"text":"two"}}]}]}]}
        """)
        let module = "FORM_John"
        try queue.read { (db: Database) throws in
            // Stored as written, each in its own form.
            #expect(Set(try Data.fetchAll(db, sql: "SELECT CAST(declared_id AS BLOB) FROM commentary_units WHERE declared_id IS NOT NULL"))
                == [Data(composed.utf8), Data(decomposed.utf8)])
            #expect(try Volumes.resolved(["sv": "43001001", "unit": composed], module: module, in: db) == "unit section 43001001 Composed (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": decomposed], module: module, in: db) == "unit section 43001001 Decomposed (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": composed, "anchor": composed], module: module, in: db)
                == "unit section 43001001 Composed (43 1) @ 0 in section 43001001 Composed (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": composed, "anchor": decomposed], module: module, in: db)
                == "unit section 43001001 Composed (43 1)")
        }
    }

    /// Two front-matter sections whose ids are `café` composed and
    /// decomposed are two rows, and so two destinations, though `String`
    /// takes their ids for one.
    @Test func twoSectionsInTwoUnicodeFormsAreTwoDestinations() throws {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database("""
        {"meta":{"schemaVersion":"2.3","id":"FRONT_John","type":"commentary","seriesAbbrev":"FRONT","seriesFull":"Front Notes","title":"John"},
         "book":"John","bookNumber":43,
         "frontMatter":{"sections":[
           {"id":"\(composed)","title":"Composed","blocks":[{"type":"paragraph","content":{"text":"one"}}]},
           {"id":"\(decomposed)","title":"Decomposed","blocks":[{"type":"paragraph","content":{"text":"two"}}]}]},
         "chapters":[{"chapter":1,"verses":[{"sv":43001001,"commentary":{"text":"v"}}]}]}
        """)
        try queue.read { (db: Database) throws in
            let first = try LampCommentaryReader.resolve(
                .commentaryFrontMatter(moduleID: "FRONT_John", book: 43, sectionID: composed, anchor: nil), in: db
            )
            let second = try LampCommentaryReader.resolve(
                .commentaryFrontMatter(moduleID: "FRONT_John", book: 43, sectionID: decomposed, anchor: nil), in: db
            )
            guard case let .frontMatter(firstRow, nil)? = first, case let .frontMatter(secondRow, nil)? = second else {
                Issue.record("\(String(describing: first)) \(String(describing: second))")
                return
            }
            #expect(!LampExactID.same(firstRow.id, secondRow.id))
            #expect(first != second)
            #expect(firstRow != secondRow)
            #expect(Set([firstRow, secondRow]).count == 2)
            #expect(Set([first, second]).count == 2)
            let blocks = [firstRow, secondRow].map { LampCommentaryReader.LinkedBlock(row: $0, anchor: LampBlockAnchor(block: 0)) }
            #expect(blocks[0] != blocks[1])
        }
    }

    /// A NUL ends an id where SQLite binds it, so a link holding one in its
    /// module, unit, section or suffix would open another place:
    /// `prologue\0other` the unit `prologue`. It is no link, as a URL
    /// (`%00`) or as a target, of either kind; the same links without it
    /// still read.
    @Test func aLinkHoldingANULInAKeyIsNoLink() throws {
        let commentary: [[String: String]] = [
            ["module": "EXR", "sv": "43001001", "unit": "prologue%00other"],
            ["module": "EXR", "sv": "43001001", "suffix": "a%00"],
            ["module": "EXR%00x", "sv": "43001001"],
            ["module": "EXR", "book": "43", "section": "intro%00x"],
        ]
        let book: [[String: String]] = [
            ["module": "LIB", "section": "weights%00x"],
            ["module": "LIB", "section": "weights%00x", "anchor": "t"],
            ["module": "LIB%00x", "section": "weights"],
            ["module": "%00"],
        ]
        for (kind, cases) in [("commentary", commentary), ("book", book)] {
            for fields in cases {
                let query = fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
                let withNUL = try #require(URL(string: "lampbible://\(kind)?\(query)"))
                #expect(LampApplicationLink(url: withNUL) == nil, "\(withNUL)")
                let without = try #require(URL(string: "lampbible://\(kind)?\(query.replacingOccurrences(of: "%00", with: ""))"))
                #expect(LampApplicationLink(url: without) != nil, "\(without)")
                let target = try Self.target(fields, kind: kind)
                #expect(LampApplicationLink(target: target, containingKind: kind, containingModuleID: "HERE") == nil, "\(fields)")
            }
        }
        // The module a target leaves out, when the reader's own holds one.
        let passage = LampLinkTarget(startReference: 43_001_001, unit: "prologue")
        #expect(LampApplicationLink(target: passage, containingKind: "commentary", containingModuleID: "EXR\u{0}x") == nil)
        #expect(LampApplicationLink(target: passage, containingKind: "commentary", containingModuleID: "EXR") != nil)
    }

    /// An anchor is found among blocks by its bytes and never bound, and a
    /// book's block id may hold a NUL, so an anchor holding one is a link,
    /// as a URL and as a target, of either kind. Resolved, it names no block
    /// whose id is only the part before the NUL.
    @Test func anAnchorMayHoldANUL() throws {
        let anchored: [(kind: String, fields: [String: String], link: LampApplicationLink)] = [
            ("commentary", ["module": Volumes.rich, "sv": "43001001", "anchor": "fig-prologue%00x"],
             .commentaryPassage(moduleID: Volumes.rich, reference: 43_001_001, endReference: nil, suffix: nil, unit: nil, anchor: "fig-prologue\u{0}x")),
            ("commentary", ["module": Volumes.rich, "book": "43", "section": "outline", "anchor": "outline-plan%00"],
             .commentaryFrontMatter(moduleID: Volumes.rich, book: 43, sectionID: "outline", anchor: "outline-plan\u{0}")),
            ("book", ["module": "LIB", "section": "weights", "anchor": "t%00x"],
             .book(moduleID: "LIB", sectionID: "weights", anchor: "t\u{0}x")),
        ]
        for (kind, fields, link) in anchored {
            let query = fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
            #expect(LampApplicationLink(url: try #require(URL(string: "lampbible://\(kind)?\(query)"))) == link, "\(query)")
            #expect(LampApplicationLink(target: try Self.target(fields, kind: kind), containingKind: kind, containingModuleID: "HERE") == link, "\(fields)")
        }
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(["sv": "43001001", "anchor": "fig-prologue\u{0}x"], module: Volumes.rich, in: db)
                == "unit verse 43001001 ∅ (43 1)")
            #expect(try Volumes.resolved(["book": "43", "section": "outline", "anchor": "outline-plan\u{0}"], module: Volumes.rich, in: db)
                == "front outline (43 ∅)")
        }
        // The walk tells the two apart by their bytes.
        let blocks = [LampBookContentBlock(type: "paragraph", id: "t"), LampBookContentBlock(type: "paragraph", id: "t\u{0}x")]
        #expect(LampBlockAnchor.find("t\u{0}x", in: blocks) == LampBlockAnchor(block: 1))
        #expect(LampBlockAnchor.find("t", in: blocks) == LampBlockAnchor(block: 0))
    }

    /// A link built in code passes no reading of a URL or target, so the
    /// resolver refuses a NUL in a key itself: built so, `prologue\0other`
    /// opened the unit `prologue`.
    @Test func aLinkBuiltInCodeWithANULInAKeyOpensNothing() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.read { (db: Database) throws in
            func passage(module: String = Volumes.rich, suffix: String? = nil, unit: String? = nil) throws -> LampCommentaryReader.LinkDestination? {
                try LampCommentaryReader.resolve(.commentaryPassage(
                    moduleID: module, reference: 43_001_001, endReference: nil, suffix: suffix, unit: unit, anchor: nil
                ), in: db)
            }
            func front(module: String = Volumes.rich, section: String) throws -> LampCommentaryReader.LinkDestination? {
                try LampCommentaryReader.resolve(.commentaryFrontMatter(moduleID: module, book: 43, sectionID: section, anchor: nil), in: db)
            }
            #expect(try passage(unit: "prologue\u{0}other") == nil)
            #expect(try passage(module: "\(Volumes.rich)\u{0}x") == nil)
            #expect(try passage(suffix: "\u{0}") == nil)
            #expect(try front(section: "outline\u{0}x") == nil)
            #expect(try front(module: "\(Volumes.rich)\u{0}x", section: "outline") == nil)
            // Without the NUL, each opens a row.
            #expect(try Volumes.describe(passage(unit: "prologue"), in: db, module: Volumes.rich) == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.describe(front(section: "outline"), in: db, module: Volumes.rich) == "front outline (43 ∅)")
        }
    }

    /// A target of `fields` as JSON, a `%00` in a value a NUL.
    private static func target(_ fields: [String: String], kind: String) throws -> LampLinkTarget {
        var json: [String: Any] = ["kind": kind]
        for (name, value) in fields {
            json[name] = ["sv", "book"].contains(name) ? Int(value)! as Any : value.replacingOccurrences(of: "%00", with: "\u{0}")
        }
        return try JSONDecoder().decode(LampLinkTarget.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// An anchor is found only in a block a reader draws: a row whose one
    /// block draws nothing is drawn from its text, so its block's id is
    /// found nowhere, and the row opens at its top. Its block id read from
    /// `blocks_json` alone, the link named a block no panel shows.
    @Test func anAnchorIsFoundOnlyInABlockAReaderDraws() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            try db.execute(sql: """
                UPDATE commentary_units SET blocks_json = ? WHERE unit_type = 'verse' AND sv = 43001001
                """, arguments: [#"[{"type": "paragraph", "id": "silent", "content": {"text": ""}}]"#])
            try db.execute(sql: """
                UPDATE commentary_units SET blocks_json = ? WHERE unit_type = 'section' AND sv = 43002001
                """, arguments: [#"[{"type": "paragraph", "id": "silent-below", "content": {"text": ""}}, {"type": "paragraph", "id": "first-sign", "content": {"text": ""}}]"#])
        }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(["sv": "43001001", "anchor": "silent"], module: Volumes.rich, in: db) == "unit verse 43001001 ∅ (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "first-sign"], module: Volumes.rich, in: db)
                == "unit section 43001001 Prologue (43 1)")
            // A drawn block is found as before, front matter's too.
            #expect(try Volumes.resolved(["book": "43", "section": "intro", "anchor": "outline-plan"], module: Volumes.rich, in: db)
                == "front intro (43 ∅) @ 0 in front outline (43 ∅)")
        }
    }

    /// An untitled figure holding only an uncaptioned picture draws, so a
    /// reader draws a row whose body it is as its blocks, and an anchor on
    /// the figure, or on its picture, is found there.
    @Test func anAnchorOnAPictureOnlyFigureIsFound() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            try db.execute(sql: """
                UPDATE commentary_units SET blocks_json = ? WHERE unit_type = 'verse' AND sv = 43001003
                """, arguments: [#"[{"type": "figure", "id": "fig-only", "children": [{"type": "image", "id": "pic", "mediaId": "prologue-map"}]}]"#])
        }
        try queue.read { (db: Database) throws in
            let passage = ["sv": "43001003", "ev": "43001005", "suffix": "a"]
            #expect(try Volumes.resolved(passage.merging(["anchor": "fig-only"]) { a, _ in a }, module: Volumes.rich, in: db)
                == "unit verse 43001003 1:3-5 (43 1) @ 0 in verse 43001003 1:3-5 (43 1)")
            #expect(try Volumes.resolved(passage.merging(["anchor": "pic"]) { a, _ in a }, module: Volumes.rich, in: db)
                == "unit verse 43001003 1:3-5 (43 1) @ 0.0 in verse 43001003 1:3-5 (43 1)")
        }
    }

    /// A body column holding a BLOB that is not text in UTF-8, as an
    /// imported archive may, is read as none, as the page reads it: the
    /// link opens its row, and an anchor in that body is not found. Read
    /// as `String`, it stopped the app, a link with no anchor too.
    @Test func aBodyThatIsNotTextIsReadAsNone() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            try db.execute(sql: """
                UPDATE commentary_units SET commentary_json = x'FFFE', blocks_json = x'FF80'
                WHERE unit_type = 'verse' AND sv = 43001001
                """)
            try db.execute(sql: "UPDATE commentary_units SET blocks_json = x'C0' WHERE unit_type = 'section' AND sv = 43002001")
            try db.execute(sql: "UPDATE commentary_front_matter SET blocks_json = x'FF' WHERE section_id = 'outline'")
        }
        try queue.read { (db: Database) throws in
            let module = Volumes.rich
            #expect(try Volumes.resolved(["sv": "43001001"], module: module, in: db) == "unit verse 43001001 ∅ (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "anchor": "opening"], module: module, in: db) == "unit verse 43001001 ∅ (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "first-sign"], module: module, in: db)
                == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.resolved(["book": "43", "section": "intro", "anchor": "outline-plan"], module: module, in: db) == "front intro (43 ∅)")
        }
    }

    /// The front-matter reader reads a body column as the page does: a
    /// section whose `blocks_json` is a BLOB that is not text opens with no
    /// blocks, where read as `String?` it stopped the app. A volume whose
    /// `media_json` is one lists no media.
    @Test func aFrontMatterBodyThatIsNotTextIsReadAsNone() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        let module = LampCommentaryReader.Module(id: Volumes.rich, name: "Example Rich Notes")
        try queue.write { db in
            try db.execute(sql: "UPDATE commentary_front_matter SET blocks_json = x'FF' WHERE section_id = 'outline'")
            try db.execute(sql: "UPDATE commentary_books SET media_json = x'FE'")
        }
        try queue.read { (db: Database) throws in
            let page = try #require(try LampCommentaryReader.frontMatterSection(in: db, module: module, bookNumber: 43, sectionID: "outline"))
            #expect(page.section.sectionID == "outline")
            #expect(page.blocks.isEmpty)
            #expect(try LampCommentaryReader.media(in: db, module: module, bookNumber: 43).isEmpty)
            #expect(try LampCommentaryReader.media(in: db, module: module).isEmpty)
        }
    }

    /// An anchor in a nested front-matter section names that section by
    /// the id its author gave it, by which the front-matter reader opens it,
    /// the block where the anchor says; a unit's row names none.
    @Test func anAnchorInANestedSectionNamesThatSection() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.read { (db: Database) throws in
            let module = LampCommentaryReader.Module(id: Volumes.rich, name: "Example Rich Notes")
            let destination = try LampCommentaryReader.resolve(
                .commentaryFrontMatter(moduleID: Volumes.rich, book: 43, sectionID: "intro", anchor: "outline-plan"), in: db
            )
            guard case let .frontMatter(row, block?)? = destination else {
                Issue.record("\(String(describing: destination))")
                return
            }
            #expect(row.sectionID == "intro")
            #expect(block.row.sectionID == "outline")
            let sectionID = try #require(block.row.sectionID)
            let page = try #require(try LampCommentaryReader.frontMatterSection(
                in: db, module: module, bookNumber: block.row.bookNumber, sectionID: sectionID
            ))
            #expect(page.section.sectionID == "outline")
            #expect(LampBlockAnchor.find("outline-plan", in: page.blocks) == block.anchor)
            // A unit's row, and the block in a row below it, name no section.
            guard case let .unit(unit, below?)? = try LampCommentaryReader.resolve(
                .commentaryPassage(moduleID: Volumes.rich, reference: 43_001_001, endReference: nil, suffix: nil, unit: "prologue", anchor: "first-sign"), in: db
            ) else {
                Issue.record("no unit")
                return
            }
            #expect(unit.sectionID == nil && below.row.sectionID == nil)
        }
    }

    /// A front-matter table without a column the front-matter reader names,
    /// which the import checks pass, holds no front matter a link opens: the
    /// resolver reads under the reader's guard, and the link opens nothing
    /// rather than stopping on the missing column.
    @Test func aFrontMatterTableWithoutItsColumnsOpensNothing() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            try db.execute(sql: "DROP INDEX idx_comm_front_section")
            try db.execute(sql: "ALTER TABLE commentary_front_matter DROP COLUMN section_id")
        }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(["book": "43", "section": "outline"], module: Volumes.rich, in: db) == "nothing")
            #expect(try LampCommentaryReader.frontMatterSection(
                in: db, module: .init(id: Volumes.rich, name: "Example"), bookNumber: 43, sectionID: "outline"
            ) == nil)
            // Units are read as before.
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue"], module: Volumes.rich, in: db) == "unit section 43001001 Prologue (43 1)")
        }
    }

    /// A stored row whose id holds a NUL, which GRDB reads only up to the
    /// NUL and no link can name, is passed over: as the row a link finds,
    /// and below one, where cut at its NUL its id was the verse note's on
    /// 1:1, and the note's anchor was found below the prologue. A row under
    /// it is still read.
    @Test func aRowWhoseIDHoldsANULIsPassedOver() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            let prologue = try #require(try String.fetchOne(db, sql: "SELECT id FROM commentary_units WHERE declared_id = 'prologue'"))
            let verse = try #require(try String.fetchOne(db, sql: "SELECT id FROM commentary_units WHERE unit_type = 'verse' AND sv = 43001001"))
            // Each id or parent written `?` followed by a NUL and `z`.
            func insert(id: String, nul: Bool, parent: String?, parentNUL: Bool, title: String, order: Int, anchor: String, declared: String?) throws {
                try db.execute(sql: """
                    INSERT INTO commentary_units (id, module_id, book, chapter, sv, unit_type, level, parent_id, title, order_index, blocks_json, declared_id)
                    VALUES (\(nul ? "? || char(0) || 'z'" : "?"), ?, 43, 1, 43001002, 'section', 2, \(parentNUL ? "? || char(0) || 'z'" : "?"), ?, ?, ?, ?)
                    """, arguments: [
                        id, Volumes.rich, parent, title, order,
                        #"[{"type": "paragraph", "id": "\#(anchor)", "content": {"text": "Words."}}]"#, declared,
                    ])
            }
            // Found by a link: only its id holds the NUL.
            try insert(id: prologue, nul: true, parent: nil, parentNUL: false, title: "Cut", order: -3, anchor: "cut", declared: "nul-found")
            // Below the prologue, first in order: the verse note's id and a NUL.
            try insert(id: verse, nul: true, parent: prologue, parentNUL: false, title: "Alias", order: -2, anchor: "alias", declared: nil)
            // Under that row.
            try insert(id: "under", nul: false, parent: verse, parentNUL: true, title: "Under", order: -1, anchor: "under-anchor", declared: nil)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE instr(CAST(id AS BLOB), x'00') > 0") == 2)
            try db.execute(sql: """
                INSERT INTO commentary_front_matter (id, module_id, book_number, section_id, parent_id, title, depth, order_index, blocks_json)
                VALUES ('front' || char(0), ?, 43, 'nul-section', NULL, 'Cut', 0, -1, '[]')
                """, arguments: [Volumes.rich])
        }
        try queue.read { (db: Database) throws in
            let module = Volumes.rich
            #expect(try Volumes.resolved(["sv": "43001002", "unit": "nul-found"], module: module, in: db) == "passage 43001002")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "opening"], module: module, in: db)
                == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "alias"], module: module, in: db)
                == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "under-anchor"], module: module, in: db)
                == "unit section 43001001 Prologue (43 1) @ 0 in section 43001002 Under (43 1)")
            #expect(try Volumes.resolved(["book": "43", "section": "nul-section"], module: module, in: db) == "nothing")
        }
    }

    /// A database whose text is UTF-16, which SQLite allows: every link of
    /// the matrix opens what it opens in the UTF-8 volume. A NUL looked for
    /// as a byte found one in every id, and no link opened anything; looked
    /// for as a character, a row whose id holds one is still passed over.
    @Test func aUTF16DatabaseOpensTheSameRows() throws {
        let fixture = try Volumes.Fixture()
        let volume = try fixture.database(try Volumes.richExample())
        let queue = try Volumes.copied(volume, in: fixture, encoding: "UTF-16le")
        try queue.write { db in
            #expect(try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-16le")
            let prologue = try #require(try String.fetchOne(db, sql: "SELECT id FROM commentary_units WHERE declared_id = 'prologue'"))
            try db.execute(sql: """
                INSERT INTO commentary_units (id, module_id, book, chapter, sv, unit_type, level, title, order_index, declared_id)
                VALUES (? || char(0) || 'z', ?, 43, 1, 43001002, 'section', 2, 'Cut', -3, 'nul-found')
                """, arguments: [prologue, Volumes.rich])
        }
        try queue.read { (db: Database) throws in
            for (fields, opens) in Volumes.matrix {
                #expect(try Volumes.resolved(fields, module: Volumes.rich, in: db) == opens, "\(fields)")
            }
            #expect(try Volumes.resolved(["sv": "43001002", "unit": "nul-found"], module: Volumes.rich, in: db) == "passage 43001002")
        }
    }

    /// A row with no book, which an imported archive may hold and the
    /// import checks pass, names no page, so it is passed over, as the row
    /// a link finds and below one. Read as a whole number, its book stopped
    /// the app.
    @Test func aRowWithNoBookIsPassedOver() throws {
        let fixture = try Volumes.Fixture()
        let volume = try fixture.database(try Volumes.richExample())
        let queue = try Volumes.copied(volume, in: fixture) {
            $0.replacingOccurrences(of: " book INTEGER NOT NULL", with: " book INTEGER")
        }
        try queue.write { db in
            try db.execute(sql: """
                UPDATE commentary_units SET book = NULL
                WHERE (sv = 43001001 AND unit_type = 'verse') OR (sv = 43002001 AND unit_type = 'section')
                """)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE book IS NULL") == 2)
        }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(["sv": "43001001"], module: Volumes.rich, in: db) == "passage 43001001")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "first-sign"], module: Volumes.rich, in: db)
                == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue"], module: Volumes.rich, in: db)
                == "unit section 43001001 Prologue (43 1)")
        }
    }

    /// A section id declared `NOCASE`, `Intro` and `intro` both stored: the
    /// link and the front-matter reader find a section by one lookup, by
    /// bytes, so each opens the section it names. Found by the column's
    /// collation, the reader opened `Intro`, first in order, for `intro`.
    @Test func theResolverAndTheFrontMatterReaderOpenOneSection() throws {
        let fixture = try Volumes.Fixture()
        let volume = try fixture.database(try Volumes.richExample())
        let queue = try Volumes.copied(volume, in: fixture) {
            $0.replacingOccurrences(of: "section_id TEXT NOT NULL", with: "section_id TEXT COLLATE NOCASE NOT NULL")
        }
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO commentary_front_matter (id, module_id, book_number, section_id, parent_id, title, depth, order_index, blocks_json)
                VALUES ('capital-intro', ?, 43, 'Intro', NULL, 'Capital Intro', 0, -1, ?)
                """, arguments: [Volumes.rich, #"[{"type": "paragraph", "id": "cap", "content": {"text": "Capital."}}]"#])
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_front_matter WHERE section_id = 'intro'") == 2)
        }
        try queue.read { (db: Database) throws in
            let module = LampCommentaryReader.Module(id: Volumes.rich, name: "Example Rich Notes")
            for (section, title) in [("intro", "Introduction to John"), ("Intro", "Capital Intro")] {
                #expect(try Volumes.resolved(["book": "43", "section": section], module: Volumes.rich, in: db) == "front \(section) (43 ∅)")
                let page = try LampCommentaryReader.frontMatterSection(in: db, module: module, bookNumber: 43, sectionID: section)
                #expect(page?.section.title == title, "\(section)")
            }
        }
    }

    /// A front-matter section has no text to stand in for its blocks, so
    /// every block that decodes is one a reader gives it, a blank paragraph
    /// too: an anchor on one is found, where the front-matter reader's
    /// blocks put it. Chosen as a unit's are, it was lost.
    @Test func aFrontMatterAnchorIsFoundAmongTheBlocksTheReaderGives() throws {
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(try Volumes.richExample())
        try queue.write { db in
            try db.execute(sql: "UPDATE commentary_front_matter SET blocks_json = ? WHERE section_id = 'outline'",
                           arguments: [#"[{"type": "paragraph", "content": {"text": ""}}, {"type": "paragraph", "id": "blank", "content": {"text": ""}}]"#])
        }
        try queue.read { (db: Database) throws in
            #expect(try Volumes.resolved(["book": "43", "section": "outline", "anchor": "blank"], module: Volumes.rich, in: db)
                == "front outline (43 ∅) @ 1 in front outline (43 ∅)")
            #expect(try Volumes.resolved(["book": "43", "section": "intro", "anchor": "blank"], module: Volumes.rich, in: db)
                == "front intro (43 ∅) @ 1 in front outline (43 ∅)")
            let page = try #require(try LampCommentaryReader.frontMatterSection(
                in: db, module: .init(id: Volumes.rich, name: "Example"), bookNumber: 43, sectionID: "outline"
            ))
            #expect(LampBlockAnchor.find("blank", in: page.blocks) == LampBlockAnchor(block: 1))
        }
    }

    /// The target validator every reader and the dead-link check share
    /// refuses a NUL in a field looked up in SQL, and keeps one in an
    /// anchor, which is found among blocks by its bytes.
    @Test func theSharedValidatorRefusesANULInAKey() throws {
        func usable(_ target: String) throws -> Bool {
            let annotation = try JSONDecoder().decode(
                LampBookAnnotation.self,
                from: Data(#"{"type": "link", "start": 0, "end": 1, "data": {"target": \#(target)}}"#.utf8)
            )
            return LampBookTextResolver.usableTarget(for: annotation, containingKind: "commentary") != nil
        }
        #expect(try usable(#"{"sv": 43001001, "unit": "prologue"}"#))
        #expect(try !usable(#"{"sv": 43001001, "unit": "prologue\u0000other"}"#))
        #expect(try !usable(#"{"sv": 43001001, "suffix": "a\u0000"}"#))
        #expect(try !usable(#"{"kind": "commentary", "module": "EXR\u0000x", "sv": 43001001}"#))
        #expect(try !usable(#"{"book": 43, "section": "intro\u0000x"}"#))
        #expect(try !usable(#"{"kind": "book", "module": "LIB", "section": "weights\u0000x"}"#))
        #expect(try usable(#"{"sv": 43001001, "anchor": "fig\u0000x"}"#))
        #expect(try usable(#"{"kind": "book", "module": "LIB", "section": "weights", "anchor": "t\u0000x"}"#))
    }

    /// Rows below are read one at a time, in order, until one holds the
    /// block: a section with forty subsections, the block in the first,
    /// reads two bodies, its own and the first's, not all forty-one. Read
    /// through a view whose `blocks_json` counts each body it gives.
    @Test func theRowsBelowAreReadOnlyUntilOneHoldsTheBlock() throws {
        let subsections = (1...40).map { index in
            #"{"title": "Part \#(index)", "sv": \#(43_001_001 + index), "blocks": [{"type": "paragraph", "id": "part-\#(index)", "content": {"text": "Part \#(index)."}}]}"#
        }.joined(separator: ",")
        let fixture = try Volumes.Fixture()
        let queue = try fixture.database(#"""
        {"meta":{"schemaVersion":"2.3","id":"MANY_John","type":"commentary","seriesAbbrev":"MANY","seriesFull":"Many Notes","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[{"chapter":1,"sections":[{"id":"whole","title":"Whole","sv":43001001,
           "blocks":[{"type":"paragraph","content":{"text":"The whole."}}],"subsections":[\#(subsections)]}]}]}
        """#)
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func add() { lock.lock(); value += 1; lock.unlock() }
            var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let counter = Counter()
        try queue.writeWithoutTransaction { db in
            db.add(function: DatabaseFunction("counted", argumentCount: 1, pure: true) { values in
                counter.add()
                return values[0]
            })
            let columns = try LampModuleText.orderedColumnNames(in: db, table: "commentary_units")
            try db.execute(sql: "ALTER TABLE commentary_units RENAME TO stored_units")
            try db.execute(sql: """
                CREATE VIEW commentary_units AS SELECT \(columns.map { $0 == "blocks_json" ? "counted(blocks_json) AS blocks_json" : $0 }.joined(separator: ", "))
                FROM stored_units
                """)
            func reads(_ anchor: String) throws -> (String, Int) {
                let before = counter.count
                let opens = try Volumes.describe(LampCommentaryReader.resolve(.commentaryPassage(
                    moduleID: "MANY_John", reference: 43_001_001, endReference: nil, suffix: nil, unit: "whole", anchor: anchor
                ), in: db), in: db, module: "MANY_John")
                return (opens, counter.count - before)
            }
            let first = try reads("part-1")
            #expect(first.0 == "unit section 43001001 Whole (43 1) @ 0 in section 43001002 Part 1 (43 1)")
            #expect(first.1 == 2, "bodies read: \(first.1)")
            let last = try reads("part-40")
            #expect(last.0 == "unit section 43001001 Whole (43 1) @ 0 in section 43001041 Part 40 (43 1)")
            #expect(last.1 == 41, "bodies read: \(last.1)")
        }
    }

    /// A file may declare `NOCASE` on an id column, and its import checks
    /// pass it; ids are still matched by their bytes. The rich example with
    /// its module, declared, section and parent ids `NOCASE`, and a row
    /// whose parent is the prologue's id in capitals: no link written in
    /// other capitals opens anything, and the row is not below the
    /// prologue. With its row ids `NOCASE` too, two siblings below the
    /// prologue at one place in its order, ids `sib` and `SIB`, are two
    /// rows, each holding its own anchor.
    @Test func idsMatchByTheirBytesWhateverCollationAFileDeclares() throws {
        let fixture = try Volumes.Fixture()
        let volume = try fixture.database(try Volumes.richExample())
        let path = fixture.root.appendingPathComponent("nocase-\(UUID().uuidString).sqlite").path
        let queue = try DatabaseQueue(path: path)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS volume", arguments: [volume.path])
            for table in ["commentary_units", "commentary_front_matter"] {
                var sql = try #require(try String.fetchOne(db, sql: "SELECT sql FROM volume.sqlite_master WHERE name = ?", arguments: [table]))
                for column in ["module_id", "declared_id", "parent_id", "section_id"] {
                    sql = sql.replacingOccurrences(of: "\(column) TEXT", with: "\(column) TEXT COLLATE NOCASE")
                }
                // Without its key, as the phone's tables hold ids alike.
                sql = sql.replacingOccurrences(of: "id TEXT PRIMARY KEY", with: "id TEXT COLLATE NOCASE")
                #expect(sql.contains("COLLATE NOCASE"), "\(sql)")
                try db.execute(sql: sql)
                try db.execute(sql: "INSERT INTO \(table) SELECT * FROM volume.\(table)")
            }
            let prologue = try #require(try String.fetchOne(db, sql: "SELECT id FROM commentary_units WHERE declared_id = 'prologue' COLLATE BINARY"))
            try db.execute(sql: """
                INSERT INTO commentary_units (id, module_id, book, chapter, sv, unit_type, level, parent_id, title, order_index, blocks_json)
                VALUES ('capital-child', ?, 43, 1, 43001002, 'section', 2, ?, 'Capital child', 999, ?)
                """, arguments: [Volumes.rich, prologue.uppercased(), #"[{"type": "paragraph", "id": "capital", "content": {"text": "Capital."}}]"#])
            for (id, anchor) in [("sib", "sib-lower"), ("SIB", "sib-upper")] {
                try db.execute(sql: """
                    INSERT INTO commentary_units (id, module_id, book, chapter, sv, unit_type, level, parent_id, title, order_index, blocks_json)
                    VALUES (?, ?, 43, 1, 43001003, 'section', 2, ?, ?, 998, ?)
                    """, arguments: [id, Volumes.rich, prologue, "Sibling \(id)", #"[{"type": "paragraph", "id": "\#(anchor)", "content": {"text": "Sibling."}}]"#])
            }
            // Each id in other capitals is one the column itself matches.
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE declared_id = 'PROLOGUE'") == 1)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM commentary_units WHERE id = 'sib'") == 2)
        }
        try queue.read { (db: Database) throws in
            let module = Volumes.rich
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "PROLOGUE"], module: module, in: db) == "passage 43001001")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue"], module: module, in: db) == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001"], module: module.lowercased(), in: db) == "passage 43001001")
            #expect(try Volumes.resolved(["book": "43", "section": "OUTLINE"], module: module, in: db) == "nothing")
            #expect(try Volumes.resolved(["book": "43", "section": "outline"], module: module.uppercased(), in: db) == "nothing")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "capital"], module: module, in: db)
                == "unit section 43001001 Prologue (43 1)")
            #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": "first-sign"], module: module, in: db)
                == "unit section 43001001 Prologue (43 1) @ 0 in section 43002001 The First Sign (43 2)")
            for (id, anchor) in [("sib", "sib-lower"), ("SIB", "sib-upper")] {
                #expect(try Volumes.resolved(["sv": "43001001", "unit": "prologue", "anchor": anchor], module: module, in: db)
                    == "unit section 43001001 Prologue (43 1) @ 0 in section 43001003 Sibling \(id) (43 1)", "\(id)")
            }
        }
    }

    /// Every statement a link's resolving runs, on the compiled volume and
    /// on the phone-shaped database, reads a table by an index: none scans
    /// one, the explicit collation notwithstanding.
    @Test func resolvingALinkReadsByIndexes() throws {
        let fixture = try Volumes.Fixture()
        let volume = try fixture.database(try Volumes.richExample())
        let phone = try Volumes.phoneShaped(volume, in: fixture, prefixed: true)
        for (name, queue) in [("volume", volume), ("phone", phone)] {
            try queue.writeWithoutTransaction { db in
                // The compiler's statistics say a fixture's few rows are
                // cheaper scanned than searched, which a volume of thousands
                // is not: cleared, the plan is the one such a volume, or the
                // phone's database with none, is read by.
                for stats in ["sqlite_stat1", "sqlite_stat4"] where try LampModuleText.tableNames(in: db).contains(stats) {
                    try db.execute(sql: "DELETE FROM \(stats)")
                }
                try db.execute(sql: "ANALYZE sqlite_master")
                final class Statements: @unchecked Sendable { var sql: [String] = [] }
                let statements = Statements()
                db.trace { event in
                    if case let .statement(statement) = event { statements.sql.append(statement.expandedSQL) }
                }
                for (fields, _) in Volumes.matrix {
                    _ = try Volumes.links(fields, module: Volumes.rich).url.map { try LampCommentaryReader.resolve($0, in: db) }
                }
                db.trace(nil)
                let reads = statements.sql.filter { $0.contains("FROM commentary_") }
                #expect(reads.count > 20, "\(name): \(reads.count)")
                for sql in Set(reads) {
                    let details = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] as String }
                    let scans = details.filter { $0.hasPrefix("SCAN ") && $0 != "SCAN below" }
                    #expect(scans.isEmpty, "\(name): \(details) for \(sql)")
                }
            }
        }
    }

    /// The rich example as the phone holds it: one database of two
    /// modules, each row's id and parent named `<module>:<id>` (and, as
    /// written, the two modules' ids alike). Every link opens what it opens
    /// in the volume's own file, and nothing of the other module: the other
    /// module's verse note, subsection and outline are gone, so a row of
    /// this module answering for one would show.
    @Test func aPhoneShapedDatabaseOpensTheSameRows() throws {
        let fixture = try Volumes.Fixture()
        let volume = try fixture.database(try Volumes.richExample())
        let other = Volumes.other
        for prefixed in [true, false] {
            let phone = try Volumes.phoneShaped(volume, in: fixture, prefixed: prefixed)
            for (fields, _) in Volumes.matrix {
                let expected = try volume.read { (db: Database) throws in
                    try Volumes.resolved(fields, module: Volumes.rich, in: db, prefix: "")
                }
                let found = try phone.read { (db: Database) throws in
                    try Volumes.resolved(fields, module: Volumes.rich, in: db, prefix: prefixed ? "\(Volumes.rich):" : "")
                }
                #expect(found == expected, "prefixed \(prefixed): \(fields)")
            }
            // The other module's links find its own rows or none: never
            // this module's verse note, subsection or outline.
            try phone.read { (db: Database) throws in
                func opens(_ fields: [String: String]) throws -> String {
                    try Volumes.resolved(fields, module: other, in: db)
                }
                #expect(try opens(["sv": "43001001"]) == "passage 43001001", "prefixed \(prefixed)")
                #expect(try opens(["sv": "43001001", "anchor": "fig-prologue"]) == "passage 43001001", "prefixed \(prefixed)")
                #expect(try opens(["sv": "43001001", "unit": "prologue", "anchor": "first-sign"]) == "unit section 43001001 Prologue (43 1)", "prefixed \(prefixed)")
                #expect(try opens(["book": "43", "section": "outline"]) == "nothing", "prefixed \(prefixed)")
                #expect(try opens(["book": "43", "section": "intro", "anchor": "outline-plan"]) == "front intro (43 ∅)", "prefixed \(prefixed)")
            }
        }
    }
}

extension LampCommentaryReaderTests {
    // MARK: Ids in two Unicode forms

    private static func unit(
        _ id: String, parent: String? = nil, title: String?, commentary: String? = nil, order: Int
    ) -> LampCommentaryUnit {
        LampCommentaryUnit(
            unitID: id, moduleID: "M", moduleName: "M", seriesAbbreviation: nil, bookNumber: 43,
            chapterNumber: 1, startReference: 43_001_001, endReference: nil, unitType: "section", level: 1,
            parentID: parent, title: title, introduction: nil, translation: nil, commentary: commentary,
            footnotes: nil, scriptureLinks: [], orderIndex: order
        )
    }

    /// A unit `café` composed on the page, and a parent `café` decomposed
    /// above it: two units, in the outline's keys. Keyed by `String`, the
    /// parent was taken for the unit, its title named above its child as the
    /// other's, the two title-only units folded into one trail, and the
    /// unit read as holding the parent's child.
    @Test func theOutlineKeepsTwoUnicodeFormsOfAnIDApart() {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        let heading = Self.unit(composed, title: "Heading", order: 1)
        let child = Self.unit("child", parent: decomposed, title: "Child", order: 2)
        let page = LampCommentaryPage(
            units: [heading, child],
            ancestors: [LampCommentaryAncestor(unitID: decomposed, moduleID: "M", bookNumber: 43, parentID: nil, title: "Section", level: 1, orderIndex: 0)]
        )
        let outline = LampCommentaryOutline(page)
        #expect(outline.sections(above: child) == ["Section"])
        #expect(outline.sections(above: heading) == [])
        #expect(outline.rows(of: page.units).map(\.titles) == [[], []])
        // The child names the decomposed parent, so the composed unit,
        // titled with nothing under it, is still a heading.
        #expect(outline.isHeading(heading))
    }

    /// The same in a stored volume: a section whose id is decomposed `café`
    /// sits in chapter 1 above a subsection in chapter 2, whose page holds a
    /// note whose id is composed `café`. The page still lists the section
    /// above it, and the outline names it; and on a page holding both
    /// forms, only the section has children.
    @Test func aPageKeepsTwoUnicodeFormsOfAnIDApart() throws {
        let composed = "LATE_John:caf\u{E9}", decomposed = "LATE_John:cafe\u{301}"
        let module = LampCommentaryReader.Module(id: "LATE_John", name: "Late Notes", abbreviation: "LATE_John")
        let fixture = try Volumes.Fixture()
        let volume = #"""
        {"meta":{"schemaVersion":"2.3","id":"LATE_John","type":"commentary","seriesAbbrev":"LATE_John","seriesFull":"Late Notes","title":"John"},
         "book":"John","bookNumber":43,
         "chapters":[{"chapter":1,
           "sections":[{"title":"The Word made flesh","sv":43001001,
             "subsections":[{"title":"The wedding at Cana","sv":43002001,
               "pericopae":[{"title":"Water into wine","sv":43002001,
                 "verses":[{"sv":43002003,"commentary":{"text":"They have no wine."}}]}]}]}],
           "verses":[{"sv":43001022,"commentary":{"text":"A note after the section."}},
                     {"sv":43002010,"commentary":{"text":"Filed a chapter later."}}]}]}
        """#
        func renamed(note: String) throws -> DatabaseQueue {
            let queue = try fixture.database(volume)
            try queue.write { db in
                let section = try #require(try String.fetchOne(db, sql: "SELECT id FROM commentary_units WHERE title = 'The Word made flesh'"))
                try db.execute(sql: "UPDATE commentary_units SET parent_id = ? WHERE parent_id = ?", arguments: [decomposed, section])
                try db.execute(sql: "UPDATE commentary_units SET id = ? WHERE id = ?", arguments: [decomposed, section])
                try db.execute(sql: "UPDATE commentary_units SET id = ? WHERE commentary_json LIKE ?", arguments: [composed, "%\(note)%"])
            }
            return queue
        }

        let later = try renamed(note: "Filed a chapter later.")
        try later.read { (db: Database) throws in
            let page = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 2)
            #expect(page.units.contains { LampExactID.same($0.unitID, composed) })
            #expect(page.ancestors.map(\.title) == ["The Word made flesh"], "\(page.ancestors)")
            let wine = try #require(page.units.first { $0.commentary == "They have no wine." })
            #expect(LampCommentaryOutline(page).sections(above: wine) == ["The Word made flesh", "The wedding at Cana", "Water into wine"])
        }

        let beside = try renamed(note: "A note after the section.")
        try beside.read { (db: Database) throws in
            let page = try LampCommentaryReader.page(in: db, module: module, bookNumber: 43, chapterNumber: 1)
            let section = try #require(page.units.first { $0.title == "The Word made flesh" })
            let note = try #require(page.units.first { LampExactID.same($0.unitID, composed) })
            #expect(section.hasChildren)
            #expect(!note.hasChildren)
            #expect(LampCommentaryOutline(page).sections(above: note) == [])
        }
    }
}
