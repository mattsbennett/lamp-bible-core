import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// A verse's cross-references as `LampLibrary` reads them: flagged on the
/// verse, read for one verse by `verseStudyData` and for a chapter, with its
/// footnotes, by `chapterApparatus`; each passage carrying the translation's
/// id; none where the file has no column, and none from a value it cannot
/// read.
struct LampCrossReferenceReaderTests {
    private static let source = #"""
        {
          "meta": {
            "schemaVersion": "1.0", "id": "XREF", "type": "translation",
            "name": "Cross-references", "abbreviation": "XRF", "language": "en"
          },
          "books": [{
            "id": "John", "name": "John", "number": 43, "testament": "NT",
            "chapters": [{
              "chapter": 1,
              "verses": [
                {"v": 1, "ref": 43001001,
                 "content": {"text": "In the beginning was the Word", "footnote_refs": [{"id": "f1", "offset": 29}]},
                 "footnotes": [{"id": "f1", "content": "Or the Logos"}],
                 "crossReferences": [
                   {"label": "a", "offset": 16, "refs": [{"sv": 1001001}], "text": "Gen. 1:1", "later": {"kept": true}},
                   {"label": "b", "offset": 29, "refs": [{"sv": 62001001, "ev": 62001002}]}
                 ]},
                {"v": 2, "ref": 43001002, "content": {"text": "He was in the beginning with God"},
                 "crossReferences": [
                   {"label": "c", "offset": 32, "refs": [{"sv": 1001001, "ev": 1001001}, {"sv": 20008022, "ev": 20008031}]},
                   {"offset": 6, "refs": [], "text": "Compare Proverbs 8"}
                 ]},
                {"v": 3, "ref": 43001003,
                 "content": {"text": "All things were made through him", "footnote_refs": [{"id": "f2", "offset": 32}]},
                 "footnotes": [{"id": "f2", "content": "Or by him"}]},
                {"v": 4, "ref": 43001004, "content": {"text": "In him was life"}},
                {"v": 5, "ref": 43001005, "content": {"text": "Café light"},
                 "crossReferences": [{"label": "d", "offset": 4, "refs": [{"sv": 43001005}]}]}
              ]
            }]
          }]
        }
        """#

    /// What the source's cross-references read as, by verse, in `id`.
    private static func expected(_ id: String) -> [Int: [LampVerseCrossReference]] {
        [
            43_001_001: [
                LampVerseCrossReference(
                    label: "a", offset: 16,
                    references: [LampTranslationPassage(translationID: id, startReference: 1_001_001)],
                    text: "Gen. 1:1"
                ),
                LampVerseCrossReference(
                    label: "b", offset: 29,
                    references: [LampTranslationPassage(translationID: id, startReference: 62_001_001, endReference: 62_001_002)]
                ),
            ],
            43_001_002: [
                LampVerseCrossReference(
                    label: "c", offset: 32,
                    references: [
                        LampTranslationPassage(translationID: id, startReference: 1_001_001),
                        LampTranslationPassage(translationID: id, startReference: 20_008_022, endReference: 20_008_031),
                    ]
                ),
                LampVerseCrossReference(offset: 6, references: [], text: "Compare Proverbs 8"),
            ],
            // Inside the accented e, kept as stored: the reader draws it at
            // the e's end.
            43_001_005: [
                LampVerseCrossReference(
                    label: "d", offset: 4,
                    references: [LampTranslationPassage(translationID: id, startReference: 43_001_005)]
                ),
            ],
        ]
    }

    @Test func aTranslationWithCrossReferencesReadsEachBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let moduleURL = try fixture.compile()
        _ = try LampPortableModuleInspector.inspect(
            compressedData: try Data(contentsOf: moduleURL), requireImportSchema: true
        )
        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)

        let verses = try await library.chapter(moduleID: "XREF", bookNumber: 43, chapterNumber: 1).verses
        #expect(verses.map(\.hasCrossReferences) == [true, true, false, false, true])
        #expect(verses.map(\.hasFootnotes) == [true, false, true, false, false])

        let expected = Self.expected("XREF")
        for verse in verses {
            let study = try #require(try await library.verseStudyData(moduleID: "XREF", reference: verse.id))
            #expect(study.crossReferences == expected[verse.id] ?? [], "\(verse.id)")
        }
        let apparatus = try await library.chapterApparatus(moduleID: "XREF", bookNumber: 43, chapterNumber: 1)
        #expect(apparatus.map(\.reference) == [43_001_001, 43_001_002, 43_001_003, 43_001_005])
        #expect(apparatus.map(\.crossReferences) == [
            expected[43_001_001]!, expected[43_001_002]!, [], expected[43_001_005]!,
        ])
        #expect(apparatus.map { $0.footnotes.map(\.content) } == [["Or the Logos"], [], ["Or by him"], []])
        #expect(apparatus.map { $0.footnoteReferences.map(\.offset) } == [[29], [], [32], []])

        // Each passage opens in this translation, unmapped.
        let passage = try #require(apparatus.first?.crossReferences.last?.references.first)
        #expect(passage.link == .verse(reference: 62_001_001, endReference: 62_001_002, translationID: "XREF"))
        #expect(passage.displayDescription == LampBibleReferenceFormatter.describeRange(from: 62_001_001, to: 62_001_002))
        // An `ev` the same as its `sv` is one verse.
        #expect(apparatus.first { $0.reference == 43_001_002 }?.crossReferences.first?.references.first
            .map { $0.startReference == 1_001_001 && $0.endReference == nil } == true)

        // Search reads the verse's text, never a cross-reference's.
        #expect(try await library.searchTranslations(query: "beginning").map(\.displayReference)
            == ["John 1:1", "John 1:2"])
        #expect(try await library.searchTranslations(query: "Proverbs").isEmpty)
        #expect(try await library.searchTranslations(query: "Logos").isEmpty)
    }

    /// A translation compiled before cross-references has no
    /// `verses.cross_references_json`. It reads, with none and its
    /// footnotes, searches, and passes the import check.
    @Test func aTranslationWrittenBeforeCrossReferencesReadsSearchesAndImports() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let moduleURL = try fixture.rewritten { db in
            try db.execute(sql: "ALTER TABLE verses DROP COLUMN cross_references_json")
            let columns = try Row.fetchAll(db, sql: "PRAGMA table_info(verses)").map { $0["name"] as String }
            #expect(!columns.contains("cross_references_json"))
        }
        _ = try LampPortableModuleInspector.inspect(
            compressedData: try Data(contentsOf: moduleURL), requireImportSchema: true
        )

        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let verses = try await library.chapter(moduleID: "XREF", bookNumber: 43, chapterNumber: 1).verses
        #expect(verses.count == 5)
        #expect(verses.allSatisfy { !$0.hasCrossReferences })
        #expect(verses.map(\.hasFootnotes) == [true, false, true, false, false])
        let apparatus = try await library.chapterApparatus(moduleID: "XREF", bookNumber: 43, chapterNumber: 1)
        #expect(apparatus.map(\.reference) == [43_001_001, 43_001_003])
        #expect(apparatus.allSatisfy { $0.crossReferences.isEmpty })
        #expect(apparatus.map { $0.footnotes.map(\.content) } == [["Or the Logos"], ["Or by him"]])
        #expect(try await library.verseStudyData(moduleID: "XREF", reference: 43_001_002)?.crossReferences == [])
        #expect(try await library.searchTranslations(query: "beginning").count == 2)
    }

    /// The phone's combined layout, with `translation_verses.cross_references_json`
    /// from its v47 migration and without.
    @Test(arguments: [true, false])
    func aCombinedTranslationReadsCrossReferencesWhereItHasThem(_ withColumn: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let moduleURL = try fixture.combined(withColumn: withColumn)

        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let verses = try await library.chapter(moduleID: "FULL", bookNumber: 43, chapterNumber: 1).verses
        #expect(verses.map(\.hasCrossReferences) == (withColumn ? [true, true, false, false, true] : [false, false, false, false, false]))
        let expected = withColumn ? Self.expected("FULL") : [:]
        for verse in verses {
            let study = try #require(try await library.verseStudyData(moduleID: "FULL", reference: verse.id))
            #expect(study.crossReferences == expected[verse.id] ?? [], "\(verse.id)")
        }
        let apparatus = try await library.chapterApparatus(moduleID: "FULL", bookNumber: 43, chapterNumber: 1)
        #expect(apparatus.map(\.reference) == (withColumn
            ? [43_001_001, 43_001_002, 43_001_003, 43_001_005] : [43_001_001, 43_001_003]))
        #expect(apparatus.allSatisfy { $0.translationID == "FULL" })
        #expect(apparatus.flatMap(\.crossReferences).flatMap(\.references).allSatisfy { $0.translationID == "FULL" })
        #expect(apparatus.map { $0.footnotes.map(\.content) }.filter { !$0.isEmpty } == [["Or the Logos"], ["Or by him"]])
        #expect(try await library.searchTranslations(query: "beginning").count == 2)
        #expect(try await library.searchTranslations(query: "Proverbs").isEmpty)
    }

    /// A value the reader cannot read is no cross-references, never a trap:
    /// what is not a JSON list, an entry whose offset is not a whole number
    /// in the text, a passage that is not a verse or ends before it starts,
    /// and an entry left with nothing to show. A whole number is one
    /// exactly: 1.000000000000000001, which Foundation keeps as a decimal,
    /// is not 1. Found by Codex.
    @Test func aMalformedValueIsNoCrossReferences() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let moduleURL = try fixture.rewritten { db in
            try Self.writeMalformed(db, table: "verses")
        }
        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)

        let verses = try await library.chapter(moduleID: "XREF", bookNumber: 43, chapterNumber: 1).verses
        #expect(verses.map(\.hasCrossReferences) == [false, false, false, true, false])
        let apparatus = try await library.chapterApparatus(moduleID: "XREF", bookNumber: 43, chapterNumber: 1)
        #expect(apparatus.first { $0.reference == 43_001_004 }?.crossReferences == Self.survivor("XREF"))
        #expect(apparatus.filter { $0.reference != 43_001_004 }.allSatisfy { $0.crossReferences.isEmpty })
        #expect(try await library.verseStudyData(moduleID: "XREF", reference: 43_001_004)?.crossReferences
            == Self.survivor("XREF"))
    }

    /// The chapter read is the per-verse reads, verse for verse, in both
    /// layouts, the malformed values among them.
    @Test(arguments: ["compact", "combined", "compact-malformed", "combined-malformed"])
    func theChapterReadIsThePerVerseReads(_ layout: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let moduleID = layout.hasPrefix("compact") ? "XREF" : "FULL"
        let malformed = layout.hasSuffix("malformed")
        let moduleURL = layout.hasPrefix("compact")
            ? try fixture.rewritten { db in if malformed { try Self.writeMalformed(db, table: "verses") } }
            : try fixture.combined(withColumn: true) { db in
                if malformed { try Self.writeMalformed(db, table: "translation_verses") }
            }
        let library = LampLibrary(rootURL: fixture.url.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)

        let verses = try await library.chapter(moduleID: moduleID, bookNumber: 43, chapterNumber: 1).verses
        var perVerse: [LampVerseApparatus] = []
        for verse in verses {
            let study = try #require(try await library.verseStudyData(moduleID: moduleID, reference: verse.id))
            #expect(verse.hasCrossReferences == !study.crossReferences.isEmpty, "\(verse.id)")
            if !study.apparatus.isEmpty { perVerse.append(study.apparatus) }
        }
        #expect(!perVerse.isEmpty)
        #expect(try await library.chapterApparatus(moduleID: moduleID, bookNumber: 43, chapterNumber: 1) == perVerse)
    }

    /// A cross-reference made in code: an `ev` the same as its `sv` is one
    /// verse, and its link names its translation.
    @Test func aPassageNamesItsTranslation() {
        let one = LampTranslationPassage(translationID: "BRENTON", startReference: 19_050_003, endReference: 19_050_003)
        #expect(one.endReference == nil)
        #expect(one.link == .verse(reference: 19_050_003, endReference: nil, translationID: "BRENTON"))
        #expect(one.id == "BRENTON:19050003:19050003")
        let verse = LampVerse(id: 1, number: 1, text: "x", beginsParagraph: false)
        #expect(!verse.hasCrossReferences)
        let study = LampVerseStudyData(translationID: "T", reference: 1, annotations: [], footnotes: [], footnoteReferences: [])
        #expect(study.crossReferences.isEmpty && study.apparatus.isEmpty)
    }

    // MARK: Fixtures

    /// The one entry of verse 4's malformed list that reads.
    private static func survivor(_ id: String) -> [LampVerseCrossReference] {
        [LampVerseCrossReference(
            label: "z", offset: 15,
            references: [LampTranslationPassage(translationID: id, startReference: 43_001_004)]
        )]
    }

    /// Values no compile writes, over the source's: verses 1, 2, 3 and 5
    /// hold what is no list as text, and verse 4 ("In him was life", 15 code points) a
    /// list of which one entry, and one of its passages, reads.
    private static func writeMalformed(_ db: Database, table: String) throws {
        let values: [(Int, any DatabaseValueConvertible)] = [
            (43_001_001, "not json"),
            (43_001_002, #"{"offset": 0, "refs": [{"sv": 1001001}]}"#),
            (43_001_003, 42),
            // A list that would read, stored as a BLOB: only text is read.
            (43_001_005, Data(#"[{"offset": 0, "refs": [{"sv": 1001001}]}]"#.utf8)),
            (43_001_004, #"""
                [
                  {"offset": -1, "refs": [{"sv": 1001001}]},
                  {"offset": 16, "refs": [{"sv": 1001001}]},
                  {"offset": 1.5, "refs": [{"sv": 1001001}]},
                  {"offset": 1.000000000000000001, "label": "w", "refs": [{"sv": 43001004}]},
                  {"offset": 15, "label": "v", "refs": [{"sv": 43001004.000000000000000001}]},
                  {"offset": true, "refs": [{"sv": 1001001}]},
                  {"offset": "3", "refs": [{"sv": 1001001}]},
                  {"refs": [{"sv": 1001001}]},
                  "Gen 1:1",
                  null,
                  {"offset": 0, "refs": [{"sv": 1001002, "ev": 1001001}, {"sv": 67001001}, {"sv": 1000001}, {"sv": "1001001"}], "label": "y"},
                  {"offset": 0, "label": "x"},
                  {"offset": 0, "refs": {"sv": 1001001}},
                  {"offset": 0, "refs": [], "text": ""},
                  {"offset": 15, "label": "z", "refs": [{"sv": 43001004}, {"sv": 43001004, "ev": 0}, {"ev": 43001004}], "text": 7}
                ]
                """#),
        ]
        for (reference, value) in values {
            try db.execute(
                sql: "UPDATE \(table) SET cross_references_json = ? WHERE ref = ?",
                arguments: [value, reference]
            )
        }
        #expect(db.changesCount == 1)
    }

    private struct Fixture {
        let url: URL

        init() throws {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-cross-reference-reader-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }

        func compile() throws -> URL {
            let moduleURL = url.appendingPathComponent("XREF.lamp")
            _ = try LampModuleCompiler().compile(
                data: Data(LampCrossReferenceReaderTests.source.utf8),
                sourceFilename: "XREF.json",
                destinationURL: moduleURL
            )
            return moduleURL
        }

        /// The compiled source, changed by `change` and packed again.
        func rewritten(_ change: (Database) throws -> Void) throws -> URL {
            let database = url.appendingPathComponent("rewritten.sqlite")
            try LampZlib.decompress(try Data(contentsOf: try compile()), to: database)
            try DatabaseQueue(path: database.path).write(change)
            let moduleURL = url.appendingPathComponent("rewritten").appendingPathComponent("XREF.lamp")
            try FileManager.default.createDirectory(at: moduleURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LampZlib.compress(fileAt: database, to: moduleURL)
            return moduleURL
        }

        /// The source's verses in the phone's combined layout, as `FULL`,
        /// with v47's column or without, and changed by `change`.
        func combined(withColumn: Bool, _ change: (Database) throws -> Void = { _ in }) throws -> URL {
            let compiled = url.appendingPathComponent("compiled.sqlite")
            try LampZlib.decompress(try Data(contentsOf: try compile()), to: compiled)
            let database = url.appendingPathComponent("FULL.sqlite")
            let queue = try DatabaseQueue(path: database.path)
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: """
                    CREATE TABLE translations (
                        id TEXT PRIMARY KEY, name TEXT NOT NULL, abbreviation TEXT, language TEXT
                    );
                    CREATE TABLE translation_books (
                        id TEXT PRIMARY KEY, translation_id TEXT NOT NULL,
                        book_number INTEGER NOT NULL, book_id TEXT NOT NULL,
                        name TEXT NOT NULL, testament TEXT NOT NULL, chapter_count INTEGER NOT NULL
                    );
                    CREATE TABLE translation_verses (
                        id INTEGER PRIMARY KEY, translation_id TEXT NOT NULL,
                        ref INTEGER NOT NULL, book INTEGER NOT NULL,
                        chapter INTEGER NOT NULL, verse INTEGER NOT NULL,
                        text TEXT NOT NULL, annotations_json TEXT, footnotes_json TEXT,
                        footnote_refs_json TEXT, paragraph INTEGER DEFAULT 0, poetry_json TEXT
                        \(withColumn ? ", cross_references_json TEXT" : "")
                    );
                    CREATE VIRTUAL TABLE translation_verses_fts USING fts5(
                        text, content='translation_verses', content_rowid='id'
                    );
                    INSERT INTO translations VALUES ('FULL', 'Full', 'FUL', 'en');
                    INSERT INTO translation_books VALUES ('FULL:43', 'FULL', 43, 'John', 'John', 'NT', 21);
                    """)
                try db.execute(sql: "ATTACH DATABASE ? AS source", arguments: [compiled.path])
                let columns = "ref, book, chapter, verse, text, annotations_json, footnotes_json, footnote_refs_json, paragraph, poetry_json"
                    + (withColumn ? ", cross_references_json" : "")
                try db.execute(sql: """
                    INSERT INTO translation_verses (translation_id, \(columns))
                    SELECT 'FULL', \(columns) FROM source.verses ORDER BY id
                    """)
                try db.execute(sql: "DETACH DATABASE source")
                try db.execute(sql: "INSERT INTO translation_verses_fts(translation_verses_fts) VALUES('rebuild')")
                try change(db)
            }
            let moduleURL = url.appendingPathComponent("FULL.lamp")
            try LampZlib.compress(fileAt: database, to: moduleURL)
            return moduleURL
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
