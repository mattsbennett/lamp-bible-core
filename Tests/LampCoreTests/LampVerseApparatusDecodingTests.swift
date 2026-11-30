import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// `LampVerseApparatus.decode`, the reading of a verse's stored footnote and
/// cross-reference columns for an app without a `LampLibrary`: over the raw
/// rows of a compiled translation it gives what `chapterApparatus` and
/// `verseStudyData` give, and over values that do not read it gives none.
struct LampVerseApparatusDecodingTests {
    /// A translation given as module JSON, with notes, cross-references in
    /// each shape and a marker inside a decomposed é.
    private static let json = #"""
        {
          "meta": {"schemaVersion": "1.0", "id": "XREF", "type": "translation", "name": "Cross-references", "abbreviation": "XRF", "language": "en"},
          "books": [{"id": "John", "name": "John", "number": 43, "testament": "NT", "chapters": [{"chapter": 1, "verses": [
            {"v": 1, "ref": 43001001, "content": {"text": "In the beginning was the Word", "footnote_refs": [{"id": "f1", "offset": 29}]},
             "footnotes": [{"id": "f1", "content": "Or the Logos"}],
             "crossReferences": [{"label": "a", "offset": 16, "refs": [{"sv": 1001001}], "text": "Gen. 1:1"}, {"offset": 29, "refs": [{"sv": 62001001, "ev": 62001002}]}]},
            {"v": 2, "ref": 43001002, "content": {"text": "He was in the beginning with God"},
             "crossReferences": [{"offset": 6, "refs": [], "text": "Compare Proverbs 8"}, {"offset": 32, "refs": [], "later": {"kept": true}}]},
            {"v": 3, "ref": 43001003, "content": {"text": "Café light"}, "crossReferences": [{"label": "d", "offset": 4, "refs": [{"sv": 43001005}]}]},
            {"v": 4, "ref": 43001004, "content": {"text": "In him was life"},
             "footnotes": [{"id": "f3", "content": "Or in it"}, {"id": "f4", "content": "Or was the life"}]}
          ]}]}]
        }
        """#

    /// A translation imported from USFM: notes and cross-references over
    /// several chapters and books, pointed Hebrew among them.
    private static let usfm = #"""
        \id GEN
        \toc1 Genesis
        \c 1
        \p
        \v 1 In the beginning\x a \xo 1:1 \xt Ps 33:6; John 1:1-3\x* God created\f + \fr 1:1 \ft Or made\f* the heavens.
        \v 2 בְּרֵאשִׁית\x + \xt Gen 1:1\x* בָּרָא\f + \ft Hebrew\f*
        \v 3 And God said.
        \c 2
        \p
        \v 1 Thus the heavens\x + \xt See Exod 20:11\x* were finished.
        \id JHN
        \c 1
        \p
        \v 1 In the beginning was the Word.\f + \ft Or Logos\f*
        \v 2 He was with God.
        """#

    @Test func decodingTheStoredColumnsGivesWhatTheLibraryReads() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-apparatus-decoding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let fromJSON = folder.appendingPathComponent("XREF.lamp")
        _ = try LampModuleCompiler().compile(data: Data(Self.json.utf8), sourceFilename: "XREF.json", destinationURL: fromJSON)
        let imported = try LampTranslationImporter().read(data: Data(Self.usfm.utf8), filename: "test.usfm")
        let fromUSFM = try imported.compile(into: folder, id: "IMP", name: "Imported", abbreviation: "IMP").outputURL

        let library = LampLibrary(rootURL: folder.appendingPathComponent("Library"))
        var compared = 0, withCrossReferences = 0
        for (id, url, chapters) in [("XREF", fromJSON, [(43, 1)]), ("IMP", fromUSFM, [(1, 1), (1, 2), (43, 1)])] {
            _ = try await library.install(from: url)
            let database = folder.appendingPathComponent("\(id).sqlite")
            try LampZlib.decompress(try Data(contentsOf: url), to: database)
            let queue = try DatabaseQueue(path: database.path)
            for (book, chapter) in chapters {
                let decoded = try await queue.read { db in
                    try Row.fetchAll(db, sql: """
                        SELECT ref, text, footnotes_json, footnote_refs_json, cross_references_json
                        FROM verses WHERE book = ? AND chapter = ? ORDER BY verse, ref
                        """, arguments: [book, chapter]).map { row in
                        LampVerseApparatus.decode(
                            footnotesJSON: row["footnotes_json"],
                            footnoteRefsJSON: row["footnote_refs_json"],
                            crossReferencesJSON: Self.text(row["cross_references_json"]),
                            verseText: row["text"],
                            translationID: id,
                            reference: row["ref"]
                        )
                    }
                }
                if id == "XREF" {
                    // "Cafe\u{301}" is five code points and four Characters:
                    // offset 4 falls between the e and its accent. Kept as
                    // stored; drawing it at the Character's end is the
                    // layout's work (`LampVerseOffsets.characterEnd`). Found
                    // by Codex: a precomposed é put it after the Character.
                    let cafe = try #require(decoded.first { $0.reference == 43_001_003 })
                    let text = "Cafe\u{301} light"
                    #expect(Array(text).count == 10 && text.unicodeScalars.count == 11)
                    #expect(!LampVerseOffsets(text).isCharacterBoundary(scalar: 4))
                    #expect(cafe.crossReferences.map(\.offset) == [4])
                    // Notes with no marks, marked at the verse's end, in order.
                    let life = try #require(decoded.first { $0.reference == 43_001_004 })
                    #expect(life.footnoteReferences == [
                        LampVerseFootnoteReference(footnoteID: "f3", offset: 15),
                        LampVerseFootnoteReference(footnoteID: "f4", offset: 15),
                    ])
                }
                let read = try await library.chapterApparatus(moduleID: id, bookNumber: book, chapterNumber: chapter)
                #expect(decoded.filter { !$0.isEmpty } == read, "\(id) \(book):\(chapter)")
                for apparatus in decoded {
                    let study = try #require(try await library.verseStudyData(moduleID: id, reference: apparatus.reference))
                    #expect(study.apparatus == apparatus, "\(id) \(apparatus.reference)")
                    compared += 1
                    if !apparatus.crossReferences.isEmpty { withCrossReferences += 1 }
                }
            }
        }
        #expect(compared == 10 && withCrossReferences == 6, "\(compared) verses, \(withCrossReferences) with cross-references")
    }

    /// A note no mark names is marked at the verse's end, its text's length
    /// in code points (13 here, in 12 Characters), after the marks stored,
    /// in the notes' order. A stored mark is kept, one naming no note too.
    @Test func anoteWithNoMarkIsMarkedAtTheVersesEnd() {
        let text = "Cafe\u{301} au lait"
        let notes = #"[{"id": "a", "content": "One"}, {"id": "b", "content": "Two"}]"#
        func decode(_ marks: String?) -> [LampVerseFootnoteReference] {
            LampVerseApparatus.decode(
                footnotesJSON: notes, footnoteRefsJSON: marks, crossReferencesJSON: nil,
                verseText: text, translationID: "TST", reference: 1_001_001
            ).footnoteReferences
        }
        let mark = { (id: String, offset: Int) in LampVerseFootnoteReference(footnoteID: id, offset: offset) }
        #expect(decode(nil) == [mark("a", 13), mark("b", 13)])
        #expect(decode(#"[{"id": "b", "offset": 2}, {"id": "z", "offset": 1}]"#) == [mark("b", 2), mark("z", 1), mark("a", 13)])
        #expect(decode(#"[{"id": "a", "offset": 3}, {"id": "b", "offset": 9}]"#) == [mark("a", 3), mark("b", 9)])
    }

    /// Laid out, the marks given at the end are drawn on the last line,
    /// footnotes before a cross-reference at the same place.
    @Test func endMarksAreDrawnOnTheLastLineFootnotesFirst() {
        let text = "Cafe\u{301} au lait"
        let apparatus = LampVerseApparatus.decode(
            footnotesJSON: #"[{"id": "a", "content": "One"}, {"id": "b", "content": "Two"}]"#,
            footnoteRefsJSON: nil,
            crossReferencesJSON: #"[{"label": "x", "offset": 13, "refs": [{"sv": 1001001}]}]"#,
            verseText: text, translationID: "TST", reference: 1_001_001
        )
        let runs = LampVerseLayout.runs(
            LampVerseOffsets(text), lines: [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 6, indent: 2)],
            indent: 1, stanzaBreak: false, apparatus: apparatus
        )
        #expect(runs.map(\.marks) == [[], [
            .init(kind: .footnote, index: 0, offset: 13), .init(kind: .footnote, index: 1, offset: 13),
            .init(kind: .crossReference, index: 0, offset: 13),
        ]])
    }

    /// Values that do not read are none, never a trap: not JSON, not an
    /// array, entries of the wrong shape, an offset outside the text,
    /// passages that are not verses.
    @Test(arguments: [
        (nil, nil, nil),
        ("", "", ""),
        ("not json", "{", "[{"),
        (#"{"id": "1", "content": "An object, not a list"}"#, #"{"id": "1", "offset": 2}"#, #"{"offset": 2, "refs": [], "text": "x"}"#),
        ("null", "7", #""text""#),
        (#"[1, "two", null, []]"#, #"[1, "two", null, []]"#, #"[1, "two", null, []]"#),
        (#"[{"content": "No id"}, {"id": "2"}]"#, #"[{"id": "1"}, {"offset": 3}, {"id": "2", "offset": "three"}]"#,
         #"[{"offset": -1, "refs": [], "text": "x"}, {"offset": 99, "refs": [], "text": "x"}, {"offset": 2.5, "text": "x"}, {"offset": true, "text": "x"}]"#),
        (#"[]"#, #"[]"#, #"[{"offset": 2, "refs": [{"sv": 0}, {"sv": 99001001}, {"sv": 1001002, "ev": 1001001}, {"ev": 1001001}]}, {"offset": 2, "refs": "Gen 1:1"}, {"offset": 2, "text": ""}]"#),
    ] as [(String?, String?, String?)])
    func valuesThatDoNotReadAreNone(_ footnotes: String?, _ references: String?, _ crossReferences: String?) {
        let apparatus = LampVerseApparatus.decode(
            footnotesJSON: footnotes, footnoteRefsJSON: references, crossReferencesJSON: crossReferences,
            verseText: "short", translationID: "TST", reference: 1_001_001
        )
        #expect(apparatus.isEmpty, "\(apparatus)")
        #expect(apparatus.translationID == "TST" && apparatus.reference == 1_001_001)
    }

    /// A column's value only where it is stored as text, as the library
    /// reads `cross_references_json`.
    private static func text(_ value: DatabaseValue) -> String? {
        if case .string(let text) = value.storage { return text }
        return nil
    }
}
