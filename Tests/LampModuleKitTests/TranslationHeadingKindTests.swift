import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A heading's kind, as the translation compiler stores it and the
/// inspection judges it (`LampHeadingKind`).
///
/// The kind column must change nothing a module of sections writes: every
/// heading row a source compiles to is the row it compiled to before, with
/// the kind the import gives beside it, NULL for a section.
struct TranslationHeadingKindTests {
    /// Sources from `LampTranslationImportTests`, each with the heading rows
    /// it compiled to before kinds (pinned on main fd680c0 by
    /// 461e61a's `TranslationCompiledShapeTests`): book, chapter, verse
    /// before, level, text, each tagged `i:` integer or `s:` text; and the
    /// kind the import now gives each, `∅` for a section.
    static let sources: [(name: String, usfm: String, headings: [String], kinds: [String])] = [
        ("headings-paragraphs-spans", #"""
            \id GEN Test Bible
            \h Genesis
            \mt1 The First Book of Moses
            \c 1
            \s1 The Creation
            \p
            \v 1 \w In the beginning|strong="H7225"\w* \w God|strong="H430"\w* \w created|strong="H1254" x-morph="strongMorph:TH8804"\w* \w the heavens|strong="H853 H8064"\w* \w and|strong="H853"\w* the earth.
            \v 2 And the earth was without form\f + \fr 1:2 \ft Or \fq formless\f*, and void; and darkness \add was\add* upon the deep.
            \p
            \v 3 And God said, Let there be light.
            \c 2
            \v 4 In the day that the \nd LORD\nd* God made the earth,
            """#, [
            "i:1|i:1|i:1|i:1|s:The Creation",
        ], ["∅"]),
        ("psalm-title-in-first-verse", #"""
            \id PSA
            \c 3
            \s1 Deliver Me, O LORD!
            \d \v 1 \w A Psalm|strong="H4210"\w* of David.\f + \fr 3:1 \ft Or for David\f*
            \q1 \w O LORD|strong="H3068"\w*, how my foes have increased!
            \q2 How many rise up against me!
            \c 4
            \d \v 1 For the choirmaster.
            \c 5
            \q1
            \v 1 Give ear to my words.
            """#, [
            "i:19|i:3|i:1|i:1|s:Deliver Me, O LORD!",
            "i:19|i:3|i:1|i:2|s:A Psalm of David.",
        ], ["∅", "s:superscription"]),
        ("descriptive-title-between-verses", #"""
            \id PSA
            \c 119
            \d ALEPH
            \q1 \v 1 Blessed are those whose ways are blameless.
            \q1 \v 2 Blessed are those who keep his statutes.
            \d BETH
            \q1 \v 3 How can a young man keep his way pure?
            \c 120
            \d A Song of Ascents.
            \q1 \v 1 In my distress, I cried to Yahweh.
            """#, [
            "i:19|i:119|i:1|i:2|s:ALEPH",
            "i:19|i:119|i:3|i:2|s:BETH",
            "i:19|i:120|i:1|i:2|s:A Song of Ascents.",
        ], ["s:acrostic", "s:acrostic", "s:superscription"]),
        ("descriptive-line-among-parts", #"""
            \id PSA
            \c 1
            \v 1a First.
            \d Middle.
            \q1 \v 1b Rest.
            \v 2 Second.
            \d Closing.
            \s1 Section
            \q1 still verse two.
            \v 3 Third.
            \c 119
            \v 8 Eighth.
            \s1 Section
            \s2 Subsection
            \d Hebrew label
            \d BETH
            \p \v 9 Ninth.
            \v 10 Tenth.
            \p
            \d GIMEL
            \v 11 Eleventh.
            \d First label
            \s1 Section
            \d DALETH
            \q1 \v 12a First half.
            \v 12b Second half.
            """#, [
            "i:19|i:1|i:3|i:1|s:Section",
            "i:19|i:119|i:9|i:1|s:Section",
            "i:19|i:119|i:9|i:2|s:Subsection",
            "i:19|i:119|i:9|i:2|s:Hebrew label",
            "i:19|i:119|i:9|i:2|s:BETH",
            "i:19|i:119|i:11|i:2|s:GIMEL",
            "i:19|i:119|i:12|i:2|s:First label",
            "i:19|i:119|i:12|i:1|s:Section",
            "i:19|i:119|i:12|i:2|s:DALETH",
        ], [
            "∅", "∅", "∅", "s:acrostic", "s:acrostic",
            "s:acrostic", "s:acrostic", "∅", "s:acrostic",
        ]),
    ]

    /// The headings table as it is now: today's, with `kind TEXT` last.
    static let headingsDDL = """
        CREATE TABLE headings (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            book INTEGER NOT NULL,
            chapter INTEGER NOT NULL,
            before_verse INTEGER NOT NULL,
            level INTEGER NOT NULL DEFAULT 1,
            text TEXT NOT NULL,
            kind TEXT
        )
        """

    @Test(arguments: sources.map(\.name))
    func aSourceCompilesToTheHeadingRowsItAlwaysHadWithItsKind(_ name: String) throws {
        let source = try #require(Self.sources.first { $0.name == name })
        let imported = try LampTranslationImporter().read(data: Data(source.usfm.utf8), filename: "test.usfm")
        let fixture = try KindFixture()
        defer { fixture.remove() }
        let result = try imported.compile(into: fixture.url, id: "TST", name: "Test", abbreviation: "TST")
        try fixture.open(result.outputURL).read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM headings ORDER BY id")
            #expect(rows.map { row in
                ["book", "chapter", "before_verse", "level", "text"].map { Self.field(row, $0) }.joined(separator: "|")
            } == source.headings)
            #expect(rows.map { Self.field($0, "kind") } == source.kinds)
            #expect(try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE name = 'headings'") == Self.headingsDDL)
            #expect(try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE name = 'idx_headings_chapter'")
                == "CREATE INDEX idx_headings_chapter ON headings(book, chapter)")
        }
    }

    /// A section, given or not, is NULL; any other name is kept as given,
    /// one this build does not know among them.
    @Test func aKindIsStoredAsGivenAndASectionAsNull() throws {
        let fixture = try KindFixture()
        defer { fixture.remove() }
        let url = fixture.url.appendingPathComponent("KINDS.lamp")
        let result = try LampModuleCompiler().compile(
            data: Data(Self.module(headings: #"""
                {"beforeVerse": 1, "level": 1, "text": "None"},
                {"beforeVerse": 1, "level": 1, "text": "Given", "kind": "section"},
                {"beforeVerse": 1, "level": 1, "text": "Book One", "kind": "division"},
                {"beforeVerse": 1, "level": 2, "text": "Of David.", "kind": "superscription"},
                {"beforeVerse": 1, "level": 2, "text": "ALEPH", "kind": "acrostic"},
                {"beforeVerse": 1, "level": 2, "text": "She", "kind": "speaker"},
                {"beforeVerse": 1, "level": 2, "text": "Some manuscripts", "kind": "note"},
                {"beforeVerse": 1, "level": 2, "text": "Later", "kind": "psalm-book"}
                """#).utf8),
            sourceFilename: "KINDS.json",
            destinationURL: url
        )
        #expect(result.warnings.map(\.path) == ["/books/0/chapters/0/headings/7/kind"])
        try fixture.open(url).read { db in
            let kinds = try Row.fetchAll(db, sql: "SELECT kind FROM headings ORDER BY id").map { Self.field($0, "kind") }
            #expect(kinds == [
                "∅", "∅", "s:division", "s:superscription", "s:acrostic", "s:speaker", "s:note", "s:psalm-book",
            ])
        }
    }

    /// A kind that is no string is refused; one this build does not know is
    /// told, and the module still builds.
    @Test func theInspectionRefusesAKindThatIsNoStringAndTellsOfAnUnknownOne() throws {
        let inspected = try ModuleJSONInspector().inspect(Data(Self.module(headings: #"""
            {"beforeVerse": 1, "text": "Number", "kind": 3},
            {"beforeVerse": 1, "text": "Null", "kind": null},
            {"beforeVerse": 1, "text": "List", "kind": ["speaker"]},
            {"beforeVerse": 1, "text": "Unknown", "kind": "psalm-book"},
            {"beforeVerse": 1, "text": "Known", "kind": "speaker"},
            {"beforeVerse": 1, "text": "None"}
            """#).utf8))
        let base = "/books/0/chapters/0/headings"
        #expect(inspected.issues.filter { $0.severity == .error }.map(\.path)
            == ["\(base)/0/kind", "\(base)/1/kind", "\(base)/2/kind"])
        #expect(inspected.issues.filter { $0.severity == .warning }.map(\.path) == ["\(base)/3/kind"])
        #expect(inspected.issues.first { $0.severity == .warning }?.message.contains("drawn as a section") == true)

        let fixture = try KindFixture()
        defer { fixture.remove() }
        // Refused by the inspection the compile runs, at the kind.
        let refusal = #expect(throws: ModuleCompilationError.self) {
            try LampModuleCompiler().compile(
                data: Data(Self.module(headings: #"{"beforeVerse": 1, "text": "Number", "kind": 3}"#).utf8),
                sourceFilename: "KINDS.json",
                destinationURL: fixture.url.appendingPathComponent("KINDS.lamp")
            )
        }
        guard case .validationFailed(let issues)? = refusal else {
            Issue.record("expected a validation failure, got \(String(describing: refusal))")
            return
        }
        #expect(issues.filter { $0.severity == .error }.map(\.path) == ["\(base)/0/kind"])
    }

    /// A kind holding a NUL is refused, not told as unknown: SQLite's text
    /// binding stops at it, so `speaker` and what follows would be stored
    /// as `speaker` and read as one.
    @Test func aKindHoldingANulIsRefused() throws {
        let source = Self.module(headings: #"{"beforeVerse": 1, "text": "Hidden", "kind": "speaker\u0000alternate"}"#)
        let inspected = try ModuleJSONInspector().inspect(Data(source.utf8))
        let path = "/books/0/chapters/0/headings/0/kind"
        #expect(inspected.issues.filter { $0.severity == .error }.map(\.path) == [path])
        #expect(inspected.issues.filter { $0.severity == .warning }.isEmpty)

        let fixture = try KindFixture()
        defer { fixture.remove() }
        let refusal = #expect(throws: ModuleCompilationError.self) {
            try LampModuleCompiler().compile(
                data: Data(source.utf8),
                sourceFilename: "KINDS.json",
                destinationURL: fixture.url.appendingPathComponent("KINDS.lamp")
            )
        }
        guard case .validationFailed(let issues)? = refusal else {
            Issue.record("expected a validation failure, got \(String(describing: refusal))")
            return
        }
        #expect(issues.filter { $0.severity == .error }.map(\.path) == [path])
    }

    @Test func everyKindReadsFromItsNameAndAnythingElseAsASection() {
        #expect(LampHeadingKind.allCases.map(\.rawValue)
            == ["section", "division", "superscription", "acrostic", "speaker", "note"])
        for kind in LampHeadingKind.allCases {
            #expect(LampHeadingKind(stored: kind.rawValue) == kind)
        }
        #expect(LampHeadingKind(stored: nil) == .section)
        #expect(LampHeadingKind(stored: "psalm-book") == .section)
        #expect(LampHeadingKind(stored: "Speaker") == .section)
        #expect(LampHeadingKind.storedValue(nil) == nil)
        #expect(LampHeadingKind.storedValue("section") == nil)
        #expect(LampHeadingKind.storedValue("speaker") == "speaker")
        #expect(LampHeadingKind.storedValue("psalm-book") == "psalm-book")
    }

    // MARK: Helpers

    static func module(headings: String) -> String {
        #"""
        {
          "meta": {
            "schemaVersion": "1.0", "id": "KINDS", "type": "translation",
            "name": "Kinds", "abbreviation": "KND", "language": "en"
          },
          "books": [{
            "id": "Ps", "name": "Psalms", "number": 19, "testament": "OT",
            "chapters": [{
              "chapter": 1,
              "headings": [
        """# + headings + #"""
              ],
              "verses": [{"v": 1, "ref": 19001001, "content": {"text": "Blessed is the man"}}]
            }]
          }]
        }
        """#
    }

    /// A column's value as stored, tagged `s:` text, `i:` integer, `r:`
    /// real, `b:` blob, `∅` NULL.
    static func field(_ row: Row, _ column: String) -> String {
        let value: DatabaseValue = row[column]
        switch value.storage {
        case .null: return "∅"
        case .string(let text): return "s:" + text
        case .int64(let number): return "i:\(number)"
        case .double(let number): return "r:\(number)"
        case .blob(let data): return "b:\(data.count)"
        }
    }
}

private struct KindFixture {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-heading-kind-\(UUID().uuidString)", isDirectory: true)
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
