import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A verse's cross-references, as the translation compiler stores them and
/// the inspection judges them (`LampVerseCrossReferences`).
///
/// The column must change nothing a translation without cross-references
/// writes: every verse row a source compiles to is the row it compiled to
/// before, with a NULL beside it where the verse has none.
struct TranslationCrossReferenceTests {
    /// The verses table as it is now: today's, with `cross_references_json`
    /// last.
    static let versesDDL = """
        CREATE TABLE verses (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ref INTEGER NOT NULL UNIQUE,
            book INTEGER NOT NULL,
            chapter INTEGER NOT NULL,
            verse INTEGER NOT NULL,
            text TEXT NOT NULL,
            annotations_json TEXT,
            footnotes_json TEXT,
            footnote_refs_json TEXT,
            paragraph INTEGER DEFAULT 0,
            poetry_json TEXT,
            cross_references_json TEXT
        )
        """

    /// Search indexes a verse's text alone: never a cross-reference.
    static let searchDDL = [
        """
        CREATE VIRTUAL TABLE verses_fts USING fts5(
            text,
            content='verses',
            content_rowid='id',
            tokenize='unicode61 remove_diacritics 2'
        )
        """,
        """
        CREATE TRIGGER verses_fts_insert AFTER INSERT ON verses BEGIN
            INSERT INTO verses_fts(rowid, text) VALUES (new.id, new.text);
        END
        """,
    ]

    /// Every source `TranslationCompiledShapeTests` pins: its rows are still
    /// the pinned ones, poetry lines, heading kinds and notes' styles aside,
    /// which `asourceGainsOnlyItsLines`, `asourceGainsOnlyItsKinds` and
    /// `asourceGainsOnlyItsNoteStyles` hold;
    /// every column they were pinned by among them; and beside them the new
    /// column is NULL in every verse with no cross-references, which
    /// `asourceGainsOnlyItsCrossReferences` holds.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func aSourceCompilesToTheVerseRowsItAlwaysHadWithNoCrossReferences(_ name: String) throws {
        let source = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let imported = try source.read()
        #expect(try TranslationCompiledShapeTests.rows(
            of: TranslationCompiledShapeTests.flatteningNotes(imported), droppingLines: true, droppingKinds: true
        ) == TranslationCompiledShapeTests.pinned[name])
        let fixture = try CrossReferenceFixture()
        defer { fixture.remove() }
        let result = try imported.compile(into: fixture.url, id: "TST", name: "Test", abbreviation: "TST")
        try fixture.open(result.outputURL).read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM verses ORDER BY id")
            #expect(!rows.isEmpty)
            let gaining = Set((TranslationCompiledShapeTests.crossReferencePins[name] ?? []).compactMap { Int($0.prefix { $0 != "|" }) })
            #expect(rows.filter { !gaining.contains($0["ref"] as Int) }.map { Self.field($0, "cross_references_json") }
                == Array(repeating: "∅", count: rows.count - gaining.count))
            #expect(try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE name = 'verses'") == Self.versesDDL)
            #expect(try String.fetchAll(
                db, sql: "SELECT sql FROM sqlite_master WHERE name IN ('verses_fts', 'verses_fts_insert') ORDER BY type"
            ) == Self.searchDDL)
        }
    }

    /// Stored as given, an unknown key with it, and NULL for a verse with
    /// none or an empty list. Search finds a verse by its text, not by a
    /// cross-reference's.
    @Test func crossReferencesAreStoredAsGivenAndNoneAsNull() throws {
        let fixture = try CrossReferenceFixture()
        defer { fixture.remove() }
        let url = fixture.url.appendingPathComponent("XREF.lamp")
        let result = try LampModuleCompiler().compile(
            data: Data(Self.module(verses: #"""
                {"v": 1, "ref": 43001001, "content": {"text": "In the beginning was the Word"},
                 "crossReferences": [
                   {"label": "a", "offset": 16, "refs": [{"sv": 1001001}], "text": "Gen. 1:1", "later": {"kept": true}},
                   {"offset": 29, "refs": [{"sv": 62001001, "ev": 62001002}]},
                   {"offset": 29, "refs": [], "text": "Compare Proverbs"}
                 ]},
                {"v": 2, "ref": 43001002, "content": {"text": "He was in the beginning with God"}},
                {"v": 3, "ref": 43001003, "content": "All things were made through him", "crossReferences": []}
                """#).utf8),
            sourceFilename: "XREF.json",
            destinationURL: url
        )
        #expect(result.warnings.isEmpty)
        try fixture.open(url).read { db in
            let stored = try Row.fetchAll(db, sql: "SELECT cross_references_json FROM verses ORDER BY ref")
                .map { Self.field($0, "cross_references_json") }
            #expect(stored == [
                #"s:[{"label":"a","later":{"kept":true},"offset":16,"refs":[{"sv":1001001}],"text":"Gen. 1:1"},"#
                    + #"{"offset":29,"refs":[{"ev":62001002,"sv":62001001}]},"#
                    + #"{"offset":29,"refs":[],"text":"Compare Proverbs"}]"#,
                "∅",
                "∅",
            ])
            let found = { (word: String) in
                try Int.fetchAll(db, sql: """
                    SELECT verses.verse FROM verses_fts JOIN verses ON verses.id = verses_fts.rowid
                    WHERE verses_fts MATCH ? ORDER BY verses.verse
                    """, arguments: [word])
            }
            #expect(try found("beginning") == [1, 2])
            #expect(try found("Proverbs").isEmpty)
            #expect(try found("Gen").isEmpty)
        }
    }

    /// A NUL in a label or an entry is written escaped in the stored JSON,
    /// so SQLite's text binding, which stops at a NUL, keeps it whole.
    @Test func aNulInACrossReferenceIsStoredEscapedAndWhole() throws {
        let fixture = try CrossReferenceFixture()
        defer { fixture.remove() }
        let url = fixture.url.appendingPathComponent("XREF.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(Self.module(verses: #"""
                {"v": 1, "ref": 43001001, "content": {"text": "Word"},
                 "crossReferences": [{"label": "a\u0000b", "offset": 4, "refs": [], "text": "x\u0000y"}]}
                """#).utf8),
            sourceFilename: "NUL.json",
            destinationURL: url
        )
        try fixture.open(url).read { db in
            let row = try #require(try Row.fetchOne(db, sql: """
                SELECT cross_references_json AS stored, length(cross_references_json) AS length,
                       instr(cross_references_json, char(0)) AS nul
                FROM verses
                """))
            let stored = try #require(row["stored"] as String?)
            #expect(stored == #"[{"label":"a\u0000b","offset":4,"refs":[],"text":"x\u0000y"}]"#)
            #expect(row["length"] == stored.count)
            #expect(row["nul"] == 0)
        }
    }

    /// What the compiled-schema declaration says of the column: written
    /// today, absent from a module written before, and NULL where a verse
    /// has none. The phone copies it only where a file carries it.
    @Test func theDeclarationNamesTheColumnAsOneAnOlderModuleLacks() throws {
        let verses = try #require(LampModuleCompiledSchema.tables(for: .translation).first { $0.table == "verses" })
        #expect(verses.columns.last == "cross_references_json")
        #expect(verses.mayBeAbsent.contains("cross_references_json"))
        #expect(verses.mayBeNull.contains("cross_references_json"))
    }

    /// Refused: what is not a list of entries, an offset that is not a
    /// whole number in the text, refs that are not verse references in
    /// order, a label or text that is not a string. Told: an entry with
    /// nothing to show, and an offset inside a Character.
    @Test func theInspectionRefusesMalformedCrossReferencesAndTellsOfDoubtfulOnes() throws {
        // "e" then a combining acute: one Character of two code points.
        let decomposed = "Caf\u{65}\u{301} au lait"
        let inspected = try ModuleJSONInspector().inspect(Data(Self.module(verses: """
            {"v": 1, "ref": 43001001, "content": {"text": "\(decomposed)"},
             "crossReferences": [
               {"offset": 0, "refs": [{"sv": 1001001}]},
               {"offset": 11, "refs": [{"sv": 1001001, "ev": 1001001}], "label": "b"},
               {"offset": 4, "refs": [{"sv": 1001001}]},
               {"offset": 5, "refs": [], "text": "Only the words"},
               {"offset": 13, "refs": [{"sv": 1001001}], "text": "At the very end"},
               {"offset": 14, "refs": [{"sv": 1001001}]},
               {"offset": -1, "refs": [{"sv": 1001001}]},
               {"offset": 1.5, "refs": [{"sv": 1001001}]},
               {"offset": true, "refs": [{"sv": 1001001}]},
               {"refs": [{"sv": 1001001}]}
             ]},
            {"v": 2, "ref": 43001002, "content": "He was in the beginning",
             "crossReferences": [
               {"offset": 0, "refs": [{"sv": 1001002, "ev": 1001001}]},
               {"offset": 0, "refs": [{"sv": 67001001}]},
               {"offset": 0, "refs": [{"sv": 1000001}]},
               {"offset": 0, "refs": [{"sv": "1001001"}]},
               {"offset": 0, "refs": [{"sv": 1001001, "ev": 0}]},
               {"offset": 0, "refs": [{"ev": 1001001}]},
               {"offset": 0, "refs": ["Gen 1:1"]},
               {"offset": 0, "refs": {"sv": 1001001}},
               {"offset": 0}
             ]},
            {"v": 3, "ref": 43001003, "content": {"text": "All things"},
             "crossReferences": [
               {"offset": 0, "refs": [], "label": 1},
               {"offset": 0, "refs": [{"sv": 19003000}], "text": ["no"]},
               {"offset": 0, "refs": []},
               {"offset": 0, "refs": [], "text": ""},
               "Gen 1:1"
             ]},
            {"v": 4, "ref": 43001004, "content": {"text": "In him was life"}, "crossReferences": {"offset": 0}}
            """).utf8))
        let base = "/books/0/chapters/0/verses"
        #expect(inspected.issues.filter { $0.severity == .error }.map(\.path).sorted() == [
            "\(base)/0/crossReferences/5/offset",
            "\(base)/0/crossReferences/6/offset",
            "\(base)/0/crossReferences/7/offset",
            "\(base)/0/crossReferences/8/offset",
            "\(base)/0/crossReferences/9/offset",
            "\(base)/1/crossReferences/0/refs/0/ev",
            "\(base)/1/crossReferences/1/refs/0/sv",
            "\(base)/1/crossReferences/2/refs/0/sv",
            "\(base)/1/crossReferences/3/refs/0/sv",
            "\(base)/1/crossReferences/4/refs/0/ev",
            "\(base)/1/crossReferences/5/refs/0/sv",
            "\(base)/1/crossReferences/6/refs/0",
            "\(base)/1/crossReferences/7/refs",
            "\(base)/1/crossReferences/8/refs",
            "\(base)/2/crossReferences/0/label",
            "\(base)/2/crossReferences/1/text",
            "\(base)/2/crossReferences/4",
            "\(base)/3/crossReferences",
        ].sorted())
        #expect(inspected.issues.filter { $0.severity == .warning }.map(\.path).sorted() == [
            // Inside the accented e, between its two code points.
            "\(base)/0/crossReferences/2/offset",
            // refs that are not a list, and none at all, show nothing either.
            "\(base)/1/crossReferences/7",
            "\(base)/1/crossReferences/8",
            "\(base)/2/crossReferences/0",
            "\(base)/2/crossReferences/2",
            "\(base)/2/crossReferences/3",
        ].sorted())
        #expect(inspected.issues.first { $0.path == "\(base)/0/crossReferences/2/offset" }?.message
            .contains("drawn at that character's end") == true)
        #expect(inspected.issues.first { $0.path == "\(base)/0/crossReferences/5/offset" }?.message
            .contains("past the end") == true)

        let fixture = try CrossReferenceFixture()
        defer { fixture.remove() }
        // Refused by the inspection the compile runs, at the offset.
        let refusal = #expect(throws: ModuleCompilationError.self) {
            try LampModuleCompiler().compile(
                data: Data(Self.module(verses: #"""
                    {"v": 1, "ref": 43001001, "content": {"text": "Word"},
                     "crossReferences": [{"offset": 5, "refs": [{"sv": 1001001}]}]}
                    """#).utf8),
                sourceFilename: "XREF.json",
                destinationURL: fixture.url.appendingPathComponent("XREF.lamp")
            )
        }
        guard case .validationFailed(let issues)? = refusal else {
            Issue.record("expected a validation failure, got \(String(describing: refusal))")
            return
        }
        #expect(issues.filter { $0.severity == .error }.map(\.path) == ["\(base)/0/crossReferences/0/offset"])
        // Told, and built.
        let built = try LampModuleCompiler().compile(
            data: Data(Self.module(verses: #"""
                {"v": 1, "ref": 43001001, "content": {"text": "Word"},
                 "crossReferences": [{"offset": 4, "refs": []}]}
                """#).utf8),
            sourceFilename: "XREF.json",
            destinationURL: fixture.url.appendingPathComponent("XREF.lamp")
        )
        #expect(built.warnings.map(\.path) == ["\(base)/0/crossReferences/0"])
    }

    @Test func aVerseReferenceIsInABookFromOneToSixtySixWithAChapter() {
        #expect(LampVerseCrossReferences.isVerseReference(1_001_001))
        #expect(LampVerseCrossReferences.isVerseReference(19_003_000))
        #expect(LampVerseCrossReferences.isVerseReference(66_022_021))
        #expect(!LampVerseCrossReferences.isVerseReference(67_001_001))
        #expect(!LampVerseCrossReferences.isVerseReference(1_000_001))
        #expect(!LampVerseCrossReferences.isVerseReference(1_001))
        #expect(!LampVerseCrossReferences.isVerseReference(0))
        #expect(!LampVerseCrossReferences.isVerseReference(-1_001_001))
        #expect(LampVerseCrossReferences.wholeNumber(NSNumber(value: 2.0)) == 2)
        #expect(LampVerseCrossReferences.wholeNumber(NSNumber(value: 2.5)) == nil)
        #expect(LampVerseCrossReferences.wholeNumber(NSNumber(value: true)) == nil)
        #expect(LampVerseCrossReferences.wholeNumber("2") == nil)
        #expect(LampVerseCrossReferences.characterBoundaries(in: "a\u{65}\u{301}b") == [0, 1, 3, 4])
        #expect(LampVerseCrossReferences.characterBoundaries(in: "") == [0])
    }

    // MARK: Helpers

    static func module(verses: String) -> String {
        #"""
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
        """# + verses + #"""
              ]
            }]
          }]
        }
        """#
    }

    /// `TranslationHeadingKindTests.field`, and `absent` for a column the
    /// row lacks, so a missing column fails a test rather than trapping.
    static func field(_ row: Row, _ column: String) -> String {
        guard row.hasColumn(column) else { return "absent" }
        return TranslationHeadingKindTests.field(row, column)
    }
}

private struct CrossReferenceFixture {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-cross-references-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }

    func open(_ lampURL: URL) throws -> DatabaseQueue {
        let compressed = try Data(contentsOf: lampURL)
        let databaseURL = url.appendingPathComponent("\(UUID().uuidString).sqlite")
        try LampZlib.decompress(compressed, to: databaseURL)
        var configuration = Configuration()
        configuration.readonly = true
        return try DatabaseQueue(path: databaseURL.path, configuration: configuration)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
