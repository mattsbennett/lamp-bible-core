import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A translation's verses as the phone copies and decodes them, before its
/// v47 migration adds `translation_verses.cross_references_json` and after:
/// a model of iOS `ModuleSyncManager.copyRows` (the columns the file and the
/// phone's table share, the phone numbering its own rows) and of the
/// `TranslationVerse` record in `ModuleModels.swift`, which reads its
/// columns as optionals and passes over any it does not name.
struct TranslationVerseOlderPhoneTests {
    /// iOS `TranslationVerse` as it is today: `init(row:)`, column for
    /// column.
    private struct TodaysTranslationVerse: Equatable {
        var id: Int64?
        var translationId: String
        var ref: Int
        var book: Int
        var chapter: Int
        var verse: Int
        var text: String
        var annotationsJson: String?
        var footnotesJson: String?
        var footnoteRefsJson: String?
        var paragraph: Bool
        var poetryJson: String?

        init(row: Row) {
            id = row["id"]
            translationId = row["translation_id"]
            ref = row["ref"]
            book = row["book"]
            chapter = row["chapter"]
            verse = row["verse"]
            text = row["text"]
            annotationsJson = row["annotations_json"]
            footnotesJson = row["footnotes_json"]
            footnoteRefsJson = row["footnote_refs_json"]
            paragraph = row["paragraph"] == 1
            poetryJson = row["poetry_json"]
        }
    }

    /// The record with v47's column, read as its others are.
    private struct V47TranslationVerse {
        var verse: TodaysTranslationVerse
        var crossReferencesJson: String?

        init(row: Row) {
            verse = TodaysTranslationVerse(row: row)
            crossReferencesJson = row["cross_references_json"]
        }
    }

    /// The phone's `translation_verses`, from `ModuleDatabase.swift`, and
    /// with v47's column where asked.
    private static func phoneDatabase(at url: URL, migrated: Bool) throws -> DatabaseQueue {
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE translation_verses (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    translation_id TEXT NOT NULL,
                    ref INTEGER NOT NULL,
                    book INTEGER NOT NULL,
                    chapter INTEGER NOT NULL,
                    verse INTEGER NOT NULL,
                    text TEXT NOT NULL,
                    annotations_json TEXT,
                    footnotes_json TEXT,
                    footnote_refs_json TEXT,
                    paragraph INTEGER DEFAULT 0,
                    poetry_json TEXT,
                    UNIQUE (translation_id, ref)
                )
                """)
            if migrated {
                try db.execute(sql: "ALTER TABLE translation_verses ADD COLUMN cross_references_json TEXT")
            }
        }
        return queue
    }

    /// `copyRows` for a translation's `verses`: the columns both tables
    /// have, less the file's own row numbers, with the translation's id.
    private static func copyVerses(from file: URL, into phone: DatabaseQueue) throws {
        try phone.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS source", arguments: [file.path])
            defer { try? db.execute(sql: "DETACH DATABASE source") }
            func columns(_ schema: String, _ table: String) throws -> [String] {
                try Row.fetchAll(db, sql: "PRAGMA \(schema).table_info(\(table))").map { $0["name"] as String }
            }
            let held = Set(try columns("main", "translation_verses"))
            let shared = try columns("source", "verses").filter { held.contains($0) && $0 != "id" }
            try db.execute(sql: """
                INSERT INTO translation_verses (\((shared + ["translation_id"]).joined(separator: ", ")))
                SELECT \((shared + ["'XREF'"]).joined(separator: ", ")) FROM source.verses ORDER BY id
                """)
        }
    }

    @Test func todaysPhoneReadsAVerseTheSameWithOrWithoutCrossReferencesAndV47ReadsThem() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-older-phone-verses-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let compiled = folder.appendingPathComponent("XREF.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(TranslationCrossReferenceTests.module(verses: #"""
                {"v": 1, "ref": 43001001, "content": {"text": "In the beginning was the Word"},
                 "footnotes": [{"id": "f1", "content": "Or the Logos"}],
                 "crossReferences": [{"label": "a", "offset": 16, "refs": [{"sv": 1001001}], "text": "Gen. 1:1"}]},
                {"v": 2, "ref": 43001002, "content": {"text": "He was in the beginning with God"}, "paragraph": true}
                """#).utf8),
            sourceFilename: "XREF.json",
            destinationURL: compiled
        )
        let newFile = folder.appendingPathComponent("new.sqlite")
        try LampZlib.decompress(try Data(contentsOf: compiled), to: newFile)
        // The same translation written before cross-references.
        let oldFile = folder.appendingPathComponent("old.sqlite")
        try LampZlib.decompress(try Data(contentsOf: compiled), to: oldFile)
        try DatabaseQueue(path: oldFile.path).write { db in
            try db.execute(sql: "ALTER TABLE verses DROP COLUMN cross_references_json")
        }

        // The declaration lets the phone take the old file: every column it
        // does not call absent-before is there.
        let declared = try #require(LampModuleCompiledSchema.tables(for: .translation).first { $0.table == "verses" })
        let oldColumns = try DatabaseQueue(path: oldFile.path).read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(verses)").map { $0["name"] as String }
        }
        #expect(Set(declared.columns).subtracting(declared.mayBeAbsent).isSubset(of: Set(oldColumns)))
        #expect(declared.mayBeNull.contains("cross_references_json"))

        var read: [String: [TodaysTranslationVerse]] = [:]
        var readByV47: [String: [String?]] = [:]
        for (name, file) in [("new", newFile), ("old", oldFile)] {
            for migrated in [false, true] {
                let key = "\(name) file, phone \(migrated ? "after" : "before") v47"
                let phone = try Self.phoneDatabase(
                    at: folder.appendingPathComponent("\(name)-\(migrated).sqlite"), migrated: migrated
                )
                try Self.copyVerses(from: file, into: phone)
                try phone.read { db in
                    let rows = try Row.fetchAll(db, sql: "SELECT * FROM translation_verses ORDER BY ref")
                    read[key] = rows.map(TodaysTranslationVerse.init(row:))
                    // Read by v47's record, whether or not the row has the
                    // column: one without it is none.
                    readByV47[key] = rows.map { V47TranslationVerse(row: $0).crossReferencesJson }
                }
            }
        }

        let expected = try #require(read["old file, phone before v47"])
        #expect(expected.map(\.text) == ["In the beginning was the Word", "He was in the beginning with God"])
        #expect(expected.map(\.footnotesJson) == [#"[{"content":"Or the Logos","id":"f1"}]"#, nil])
        #expect(expected.map(\.paragraph) == [false, true])
        for (key, verses) in read {
            #expect(verses == expected, "\(key)")
        }
        #expect(readByV47 == [
            "new file, phone before v47": [nil, nil],
            "new file, phone after v47": [#"[{"label":"a","offset":16,"refs":[{"sv":1001001}],"text":"Gen. 1:1"}]"#, nil],
            "old file, phone before v47": [nil, nil],
            "old file, phone after v47": [nil, nil],
        ])
    }
}
