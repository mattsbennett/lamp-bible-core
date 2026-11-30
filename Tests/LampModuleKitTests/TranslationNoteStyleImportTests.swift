import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// The import reads the styles inside a footnote into its annotated text
/// (record 0090): USFM `\fq`, `\fqa` and `\fk` italic, `\+bd`, `\+it` and
/// `\+sc` nested in a part, and `\ref` a passage where it reads exactly; OSIS
/// `<hi>`, `<catchWord>`, `<rdg>` and `<reference osisRef>`. A note's words
/// are the words it always had; offsets count code points into them; a span
/// never splits a Character; and a note with no style is a string, as ever.
struct TranslationNoteStyleImportTests {
    // MARK: USFM parts

    /// A quotation of the verse (`\fq`) and an alternative translation
    /// (`\fqa`) are italic, each up to its closing marker, the next part or
    /// the note's end.
    @Test func quotationsAndAlternativesAreItalic() throws {
        let notes = try Self.notes(usfm: #"""
            \id GEN
            \c 1
            \p
            \v 1 Word.\f + \fr 1:1 \ft Or \fq formless\fq* or \fqa empty\f*
            \v 2 Word.\f + \fr 1:2 \fq formless.”\ft See Jer 4:23\f*
            """#)
        #expect(notes == [
            ["Or formless or empty", "italic 3-11 formless", "italic 15-20 empty"],
            ["formless.” See Jer 4:23", "italic 0-10 formless.”"],
        ])
    }

    /// A keyword (`\fk`) is italic, as printed: no open Bible has one, or
    /// styles one otherwise. A span ends before the space after it.
    @Test func akeywordIsItalic() throws {
        let notes = try Self.notes(usfm: #"""
            \id JHN
            \c 1
            \p
            \v 1 Word.\f + \fr 1:1 \fk Word: \ft Greek logos\f*
            """#)
        #expect(notes == [["Word: Greek logos", "italic 0-5 Word:"]])
    }

    /// The origin (`\fr`) is no part of the words, as before; a note with
    /// only it and plain words is a string.
    @Test func theOriginIsNotPartOfTheWords() throws {
        let notes = try Self.notes(usfm: #"""
            \id GEN
            \c 1
            \p
            \v 1 Word.\f + \fr 1:1 \ft Or formless\f*
            \v 2 Word.\f + \fr 1:2 \fq formless\f*
            """#)
        #expect(notes == [["plain Or formless"], ["formless", "italic 0-8 formless"]])
    }

    // MARK: USFM references

    /// A `\ref` is a passage where it reads by the rule a `\x`'s targets are
    /// read by: its location (bare, or `loc=`), or with none its words, as
    /// `C:V` under a name Lamp knows or the source gives a book, a later
    /// book's among them. One passage, in the translation's own numbering.
    @Test func arefThatReadsIsAPassage() throws {
        let notes = try Self.notes(usfm: #"""
            \id GEN
            \c 1
            \p
            \v 1 A.\f + \ft See \ref Psalm 104:2|PSA 104:2\ref*.\f*
            \v 2 B.\f + \ft See \ref Ps 104:2\ref*.\f*
            \v 3 C.\f + \ft See \ref Shemot 3:14-16\ref*.\f*
            \v 4 D.\f + \ft See \ref John 1:1|loc="JHN 1:1"\ref*.\f*
            \id EXO
            \h Shemot
            \c 3
            \p
            \v 14 I am.
            """#)
        #expect(notes == [
            ["See Psalm 104:2.", "scripture 4-15 Psalm 104:2 19104002"],
            ["See Ps 104:2.", "scripture 4-12 Ps 104:2 19104002"],
            ["See Shemot 3:14-16.", "scripture 4-18 Shemot 3:14-16 2003014-2003016"],
            ["See John 1:1.", "scripture 4-12 John 1:1 43001001"],
        ])
    }

    /// A `\ref` that does not read exactly is no span, and its words stay
    /// plain: a chapter alone, two passages (a span holds one), a compact
    /// location (a follow-up of the cross-references' reading), a location
    /// naming no book, words that are not only a passage. Where it is the
    /// note's only style, the note is a string, as it was.
    @Test func arefThatDoesNotReadStaysPlain() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 1 A.\f + \ft See \ref Psalm 104\ref*.\f*
            \v 2 B.\f + \ft See \ref Gen 1:1; 2:3\ref*.\f*
            \v 3 C.\f + \ft See \ref Psalm 104:2|PSA104:2\ref*.\f*
            \v 4 D.\f + \ft See \ref Psalm 104:2|PSA 104:2\ref* and \ref Ps 1:1|XYZ 1:1\ref*.\f*
            \v 5 E.\f + \ft See \ref Gen 1:1 etc\ref*\f*
            """#
        let notes = try Self.notes(usfm: source)
        #expect(notes == [
            ["plain See Psalm 104."],
            ["plain See Gen 1:1; 2:3."],
            ["plain See Psalm 104:2."],
            ["See Psalm 104:2 and Ps 1:1.", "scripture 4-15 Psalm 104:2 19104002"],
            ["plain See Gen 1:1 etc"],
        ])
        let unread = try Self.importedNotes(usfm: source).map(\.content.unreadReferences)
        #expect(unread == [1, 1, 1, 1, 1])
    }

    // MARK: USFM nested styles

    /// `\+bd`, `\+it` and `\+sc` inside a part are bold, italic and small
    /// capitals; a closing marker closes what opened inside it, and what
    /// is never closed ends with the note.
    @Test func nestedStylesAreTheirOwn() throws {
        let notes = try Self.notes(usfm: #"""
            \id GEN
            \c 1
            \p
            \v 1 A.\f + \ft A \+bd bold\+bd* and \+it slanted\+it* and \+sc Lord\+sc* word.\f*
            \v 2 B.\f + \fqa an \+bd old\+bd* reading\fqa* plain\f*
            \v 3 C.\f + \ft \+it open to the end\f*
            \v 4 D.\f + \ft \+bd outer \+it inner\+bd* after\f*
            """#)
        #expect(notes == [
            ["A bold and slanted and Lord word.", "bold 2-6 bold", "italic 11-18 slanted", "smallcaps 23-27 Lord"],
            ["an old reading plain", "italic 0-14 an old reading", "bold 3-6 old"],
            ["open to the end", "italic 0-15 open to the end"],
            ["outer inner after", "bold 0-11 outer inner", "italic 6-11 inner"],
        ])
    }

    /// A verse number in an alternative (`\fqa \fv 21\fv*…\fqa*`) leaves the
    /// alternative open, as the source closes it after the words.
    @Test func averseNumberInsideAnAlternativeLeavesItOpen() throws {
        let notes = try Self.notes(usfm: #"""
            \id MAT
            \c 17
            \p
            \v 20 It will move.\f + \fr 17:20 \ft BYZ and TR include \fqa \fv 21\fv*But this kind does not go out\fqa*, they say.\f*
            """#)
        #expect(notes == [[
            "BYZ and TR include 21 But this kind does not go out, they say.",
            "italic 19-51 21 But this kind does not go out",
        ]])
    }

    // MARK: Code points and Characters

    /// Offsets count code points into the note's own words, and a span
    /// never splits a Character: a decomposed é inside a span, a mark that
    /// begins the words after a span's end (the end moves on past it), one
    /// that begins a span (its start moves back to its letter), and pointed
    /// Hebrew, whose code points outnumber its Characters.
    @Test func acombiningMarkInsideAStyledSpan() throws {
        let hebrew = "\u{05D0}\u{05B1}\u{05DC}\u{05B9}\u{05D4}\u{05B4}\u{0591}\u{05D9}\u{05DD}"
        #expect(hebrew.unicodeScalars.count == 9 && hebrew.count == 5)
        let notes = try Self.notes(usfm: """
            \\id GEN
            \\c 1
            \\p
            \\v 1 A.\\f + \\ft Or \\fq cafe\u{301}\\fq* here\\f*
            \\v 2 B.\\f + \\ft Or \\fq cafe\\fq*\u{301} here\\f*
            \\v 3 C.\\f + \\ft Or cafe\\fq \u{301}x\\f*
            \\v 4 D.\\f + \\ft Heb. \\fq \(hebrew)\\fq* God\\f*
            """)
        #expect(notes == [
            ["Or cafe\u{301} here", "italic 3-8 cafe\u{301}"],
            ["Or cafe\u{301} here", "italic 3-8 cafe\u{301}"],
            ["Or cafe\u{301}x", "italic 6-9 e\u{301}x"],
            ["Heb. \(hebrew) God", "italic 5-14 \(hebrew)"],
        ])
        // Counted in Characters, the first would end at 7.
        #expect("Or cafe\u{301}".count == 7)
    }

    /// A span that wraps nothing left in the words is none: here a style
    /// around only a NUL, between an e and the acute after it, which the
    /// folding drops, so the two make one Character. Widened to it, the span
    /// styled an é the source never styled. Found by Codex. The note has no
    /// other span, so it is a string.
    @Test func aspanOverNothingLeftIsNone() throws {
        let notes = try Self.notes(usfm: """
            \\id GEN
            \\c 1
            \\p
            \\v 1 A.\\f + \\ft Or e\\+it \u{0}\\+it*\u{301} here\\f*
            \\v 2 B.\\f + \\ft Or \\+bd \u{0}\\+bd* \\fq cafe\u{301}\\f*
            """)
        #expect(notes == [
            ["plain Or e\u{301} here"],
            ["Or cafe\u{301}", "italic 3-8 cafe\u{301}"],
        ])
    }

    /// A passage's words are read as the note shows them, their whitespace
    /// folded: a no-break space after a book's number, or a line break,
    /// leaves a name a name. So in a footnote's `\ref` and a
    /// cross-reference's `\xt`, which are read by one reader. Found by Codex.
    @Test func apassagesWordsAreReadAsTheNoteShowsThem() throws {
        let source = """
            \\id GEN
            \\c 1
            \\p
            \\v 1 A.\\f + \\ft See \\ref 1\u{00A0}Corinthians 13:4\\ref*.\\f*
            \\v 2 B.\\f + \\ft See \\ref 2\nCorinthians 5:17\\ref*.\\f*
            \\v 3 C.\\x - \\xo 1:3 \\xt 1\u{00A0}Corinthians 13:4\\xt*\\x*
            """
        let notes = try Self.notes(usfm: source)
        #expect(notes == [
            ["See 1 Corinthians 13:4.", "scripture 4-22 1 Corinthians 13:4 46013004"],
            ["See 2 Corinthians 5:17.", "scripture 4-22 2 Corinthians 5:17 47005017"],
        ])
        let verses = try LampTranslationImporter().read(data: Data(source.utf8), filename: "test.usfm")
            .books.flatMap(\.chapters).flatMap(\.verses)
        #expect(verses.first { $0.number == 3 }?.crossReferences.map(\.refs) == [[ImportedPassage(start: 46_013_004)]])
    }

    // MARK: Plain notes

    /// A note with no style is written as a string, byte for byte as before.
    @Test func aplainNoteIsAString() throws {
        let imported = try LampTranslationImporter().read(data: Data(#"""
            \id GEN
            \c 1
            \p
            \v 1 Word.\f + \fr 1:1 \ft Or formless\f*
            """#.utf8), filename: "test.usfm")
        let json = String(decoding: try imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST"), as: UTF8.self)
        #expect(json.contains(#""content" : "Or formless","#), "\(json)")
    }

    // MARK: OSIS

    /// `<hi>` italic, bold and small capitals are their types; a catchword
    /// and a variant reading are italic; a `<reference>` whose `osisRef`
    /// reads as one passage is that passage. The note's origin, a second
    /// passage, and a `<hi>` type a note does not draw are no span.
    @Test func anOSISNotesStyles() throws {
        let notes = try Self.notes(osis: """
            <osis><osisText osisIDWork="T"><div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.1">In the beginning.<note><reference type="annotateRef" osisRef="Gen.1.1">1:1</reference> <catchWord>beginning</catchWord>: <hi type="italic">or</hi> <hi type="bold">first</hi>, <hi type="small-caps">Lord</hi>; <rdg>at first</rdg>; see <reference osisRef="John.1.1">John 1:1</reference> and <reference osisRef="Ps.104.1-Ps.104.4">Ps 104:1-4</reference>, <reference osisRef="Gen.2.1 Gen.2.3">2:1, 3</reference> <hi type="underline">u</hi>.</note></verse>
            <verse osisID="Gen.1.2">And the earth.<note>Or formless</note></verse>
            </chapter></div></osisText></osis>
            """)
        #expect(notes == [
            [
                "1:1 beginning: or first, Lord; at first; see John 1:1 and Ps 104:1-4, 2:1, 3 u.",
                "italic 4-13 beginning", "italic 15-17 or", "bold 18-23 first", "smallcaps 25-29 Lord",
                "italic 31-39 at first", "scripture 45-53 John 1:1 43001001",
                "scripture 58-68 Ps 104:1-4 19104001-19104004",
            ],
            ["plain Or formless"],
        ])
    }

    /// A `<reference>` in a note is a passage only where the text's
    /// `osisRef`s are in its own versification, as a cross-reference's are:
    /// with `osisRefWork` naming another work and no `refSystem` to say they
    /// agree, it is not, and the note keeps its words alone.
    @Test func anOSISReferenceInAnotherVersificationIsNoPassage() throws {
        let notes = try Self.notes(osis: """
            <osis><osisText osisIDWork="T" osisRefWork="KJV"><div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.1">In the beginning.<note>See <reference osisRef="John.1.1">John 1:1</reference>.</note></verse>
            </chapter></div></osisText></osis>
            """)
        #expect(notes == [["plain See John 1:1."]])
    }

    // MARK: Every fixture

    /// Over every source the import tests read, each note the import writes
    /// passes the inspector, and today's phone (the arbiter's model of it,
    /// `TranslationNoteTextTests`) decodes every verse's stored notes, each
    /// to its words, with every italic, bold and passage span it was given.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func everyNoteBuildsAndThePhoneReadsIt(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let imported = try fixture.read()
        let module = try imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        let inspection = try ModuleJSONInspector().inspect(module)
        #expect(inspection.issues.isEmpty, "\(name): \(inspection.issues.map { "\($0.path) \($0.message)" })")
        let given = Self.footnotes(in: try JSONSerialization.jsonObject(with: module) as? [String: Any] ?? [:])
        let stored = try Self.storedFootnotes(of: imported)
        #expect(Set(stored.keys) == Set(given.keys), "\(name)")
        for (ref, json) in stored {
            let notes = try JSONDecoder().decode([TranslationNoteTextTests.PhoneVerseFootnote].self, from: Data(json.utf8))
            let expected = given[ref] ?? []
            #expect(notes.count == expected.count, "\(name) \(ref)")
            for (note, content) in zip(notes, expected) {
                #expect(note.content.plainText == Self.words(content), "\(name) \(ref)")
                let drawnByThePhone = Self.annotations(content).filter { ["italic", "bold", "scripture"].contains($0["type"] as? String) }
                guard case .annotated(let annotated) = note.content else {
                    #expect(drawnByThePhone.isEmpty, "\(name) \(ref): decoded as plain")
                    continue
                }
                #expect(annotated.annotations?.count == drawnByThePhone.count, "\(name) \(ref)")
            }
        }
    }

    // MARK: Helpers

    /// Each note of each verse, in order, as `describe` gives it.
    static func notes(usfm source: String) throws -> [[String]] {
        try notes(of: LampTranslationImporter().read(data: Data(source.utf8), filename: "test.usfm"))
    }

    static func notes(osis source: String) throws -> [[String]] {
        try notes(of: LampTranslationImporter().read(data: Data(source.utf8), filename: "test.xml"))
    }

    static func importedNotes(usfm source: String) throws -> [ImportedFootnote] {
        try LampTranslationImporter().read(data: Data(source.utf8), filename: "test.usfm")
            .books.flatMap(\.chapters).flatMap(\.verses).flatMap(\.footnotes)
    }

    private static func notes(of imported: LampImportedTranslation) throws -> [[String]] {
        let root = try JSONSerialization.jsonObject(
            with: imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        ) as? [String: Any] ?? [:]
        return footnotes(in: root).sorted { $0.key < $1.key }.flatMap(\.value).map(describe)
    }

    /// A note's `content` as lines: `plain …` for a string; else its words,
    /// then each annotation as `type start-end words`, the words cut from
    /// the text by code point, and a passage's `sv` and `ev` after them.
    static func describe(_ content: Any) -> [String] {
        if let text = content as? String { return ["plain \(text)"] }
        let text = words(content)
        let offsets = LampVerseOffsets(text)
        return [text] + annotations(content).map { annotation in
            let start = annotation["start"] as? Int ?? -1
            let end = annotation["end"] as? Int ?? -1
            var line = "\(annotation["type"] as? String ?? "?") \(start)-\(end) \(offsets.substring(fromScalar: start, to: end) ?? "?")"
            if let data = annotation["data"] as? [String: Any], let sv = data["sv"] as? Int {
                line += " \(sv)" + ((data["ev"] as? Int).map { "-\($0)" } ?? "")
            }
            return line
        }
    }

    static func words(_ content: Any) -> String {
        content as? String ?? (content as? [String: Any])?["text"] as? String ?? ""
    }

    static func annotations(_ content: Any) -> [[String: Any]] {
        (content as? [String: Any])?["annotations"] as? [[String: Any]] ?? []
    }

    /// Each verse's notes' `content`, by its ref.
    static func footnotes(in root: [String: Any]) -> [Int: [Any]] {
        var notes: [Int: [Any]] = [:]
        for book in root["books"] as? [[String: Any]] ?? [] {
            for chapter in book["chapters"] as? [[String: Any]] ?? [] {
                for verse in chapter["verses"] as? [[String: Any]] ?? [] {
                    guard let list = verse["footnotes"] as? [[String: Any]], let ref = verse["ref"] as? Int else { continue }
                    notes[ref] = list.map { $0["content"] ?? NSNull() }
                }
            }
        }
        return notes
    }

    /// Each verse's `footnotes_json` as the compiler stores it, by its ref.
    static func storedFootnotes(of imported: LampImportedTranslation) throws -> [Int: String] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-note-styles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try imported.compile(into: directory, id: "TST", name: "Test", abbreviation: "TST")
        let database = directory.appendingPathComponent("translation.sqlite")
        try LampZlib.decompress(try Data(contentsOf: result.outputURL), to: database)
        return try DatabaseQueue(path: database.path).read { db in
            var stored: [Int: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT ref, footnotes_json FROM verses WHERE footnotes_json IS NOT NULL") {
                stored[row["ref"]] = row["footnotes_json"]
            }
            return stored
        }
    }
}
