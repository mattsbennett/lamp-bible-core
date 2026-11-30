import Foundation
import Testing
@testable import LampModuleKit

/// The import's cross-references: USFM `\x` and OSIS
/// `<note type="crossReference">` fill a verse's `crossReferences`, each with
/// its printed text, its letter, and the passages it names where they read
/// exactly (`TranslationCrossReferenceReading`). A marker goes after the last
/// character written and moves none of the verse's words: each source here
/// reads to the verses it reads to with its cross-references taken out.
struct TranslationCrossReferenceImportTests {
    // MARK: USFM

    /// An `\xt` list, read against Lamp's names and the source's own: "Jn" is
    /// John's `\toc3`, in a book read after the note. The letter is the
    /// caller; the origin is not part of the text.
    @Test func ausfmListNamesItsPassages() throws {
        let source = #"""
            \id GEN Test
            \toc1 Genesis
            \c 1
            \p
            \v 1 In the beginning\x a \xo 1:1 \xt Ps 33:6; 136:5. Jn 1:1-3; Heb 11:3, 6.\x* God created the heavens.
            \id JHN Test
            \toc1 John
            \toc3 Jn
            \c 1
            \p
            \v 1 In the beginning was the Word.
            """#
        let verse = try #require(try verses(usfm(source))[1_001_001])
        #expect(verse.text == "In the beginning God created the heavens.")
        #expect(verse.crossReferences == [ImportedCrossReference(
            label: "a", offset: 16,
            refs: [
                ImportedPassage(start: 19_033_006), ImportedPassage(start: 19_136_005),
                ImportedPassage(start: 43_001_001, end: 43_001_003),
                ImportedPassage(start: 58_011_003), ImportedPassage(start: 58_011_006),
            ],
            text: "Ps 33:6; 136:5. Jn 1:1-3; Heb 11:3, 6."
        )])
        try expectTextUnmoved(usfm: source)

        // As the module writes it: `ev` only for a range, and the inspector
        // passes it.
        let imported = try usfm(source)
        let json = try JSONSerialization.jsonObject(with: imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST"))
        let books = (json as? [String: Any])?["books"] as? [[String: Any]] ?? []
        let written = ((books.first?["chapters"] as? [[String: Any]])?.first?["verses"] as? [[String: Any]])?.first?["crossReferences"]
        let expected: [[String: Any]] = [[
            "label": "a", "offset": 16, "text": "Ps 33:6; 136:5. Jn 1:1-3; Heb 11:3, 6.",
            "refs": [
                ["sv": 19_033_006], ["sv": 19_136_005], ["sv": 43_001_001, "ev": 43_001_003],
                ["sv": 58_011_003], ["sv": 58_011_006],
            ],
        ]]
        #expect(try digest(written ?? NSNull()) == digest(expected))
        let inspection = try ModuleJSONInspector().inspect(imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST"))
        #expect(inspection.issues.filter { $0.path.contains("crossReferences") }.isEmpty, "\(inspection.issues)")
    }

    /// An `\xt`'s attribute names its passage, its default (`|JHN 1:1`) or
    /// `link-href`, whatever its words are: "Jean" is no name this source or
    /// Lamp knows. A `+` caller asks for no letter.
    @Test func ausfmTargetsAttributeNamesItsPassage() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 2 And the earth\x + \xo 1:2 \xt Jean 1:1|JHN 1:1\xt*; \xt Psalm 1:1-2:3|link-href="PSA 1:1-2:3"\xt*\x* was without form.
            """#
        let verse = try #require(try verses(usfm(source))[1_001_002])
        #expect(verse.text == "And the earth was without form.")
        #expect(verse.crossReferences == [ImportedCrossReference(
            label: nil, offset: 13,
            refs: [ImportedPassage(start: 43_001_001), ImportedPassage(start: 19_001_001, end: 19_002_003)],
            text: "Jean 1:1; Psalm 1:1-2:3"
        )])
        try expectTextUnmoved(usfm: source)
    }

    /// A list that does not read exactly names nothing, and keeps its text:
    /// a word before the reference ("See"), a verse alone ("v. 5"), and a
    /// book outside the 66 among books that read, which leaves the whole
    /// list unread rather than read in part.
    @Test func ausfmListThatDoesNotReadKeepsItsTextAlone() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 3 And God said\x - \xo 1:3 \xt See Job 9:8; v. 5\x*, Let there be light\x + \xt Job 38:7; Wisdom 7:26\x*.
            """#
        let verse = try #require(try verses(usfm(source))[1_001_003])
        #expect(verse.text == "And God said, Let there be light.")
        #expect(verse.crossReferences == [
            ImportedCrossReference(label: nil, offset: 12, refs: [], text: "See Job 9:8; v. 5"),
            ImportedCrossReference(label: nil, offset: 32, refs: [], text: "Job 38:7; Wisdom 7:26"),
        ])
        try expectTextUnmoved(usfm: source)
    }

    /// A name means a book only where the source and Lamp agree: "Jud" is
    /// Lamp's Jude, but this source gives it to Judges; and a name the source
    /// gives two books names neither.
    @Test func anameTheSourceAndLampDisagreeOnNamesNoBook() throws {
        let source = #"""
            \id JDG
            \toc3 Jud
            \c 1
            \p
            \v 1 After the death of Joshua\x + \xt Jud 1:3\x*\x + \xt Sam 1:1\x*\x + \xt Judges 2:1\x*.
            \id 1SA
            \toc3 Sam
            \c 1
            \p
            \v 1 There was a man.
            \id 2SA
            \toc3 Sam
            \c 1
            \p
            \v 1 After the death of Saul.
            """#
        let verse = try #require(try verses(usfm(source))[7_001_001])
        #expect(verse.crossReferences.map(\.refs) == [[], [], [ImportedPassage(start: 7_002_001)]])
        try expectTextUnmoved(usfm: source)
    }

    /// The marker goes after the last character written and leaves the
    /// words as they would be without the note, where a footnote's marker
    /// would set them otherwise (a word run on after punctuation, a space
    /// before a question mark); it counts code points; it goes with a
    /// psalm's title cut off as a heading, to the verse's start.
    @Test func amarkerMovesNoWords() throws {
        let source = #"""
            \id MRK
            \c 1
            \p
            \v 1 He said,\x + \xt Is 40:3\x*\wj “Prepare the way.”\wj*
            \v 2 Mahanaim \x + \xt Gen 32:2\x*? And on.
            \v 3 a line\x + \xt Gen 1:1\x*
            \q2 and the next.
            \v 4 בְּרֵאשִׁית\x + \xt Gen 1:1\x* בָּרָא
            \id PSA
            \c 3
            \d
            \v 1 A Psalm of David.\x + \xt 2 Sam 15:14\x*
            \q1 O LORD, how many are my foes!
            """#
        let all = try verses(usfm(source))
        #expect(all[41_001_001]?.text == "He said,“Prepare the way.”")
        #expect(all[41_001_001]?.crossReferences.map(\.offset) == [8])
        #expect(all[41_001_002]?.crossReferences.map(\.offset) == [8])
        #expect(all[41_001_003]?.crossReferences.map(\.offset) == [6])
        // בְּרֵאשִׁית is six Characters and eleven code points.
        #expect(all[41_001_004]?.crossReferences.map(\.offset) == [11])
        #expect(all[41_001_004]?.crossReferences.first?.refs == [ImportedPassage(start: 1_001_001)])
        #expect(all[19_003_001]?.text == "O LORD, how many are my foes!")
        #expect(all[19_003_001]?.crossReferences.map(\.offset) == [0])
        #expect(all[19_003_001]?.crossReferences.first?.refs == [ImportedPassage(start: 10_015_014)])
        try expectTextUnmoved(usfm: source)
    }

    /// A note with neither passages nor text (only its origin) is none, and
    /// one in a heading has no verse to belong to and leaves the heading as
    /// it was. One inside a footnote is dropped, and the footnote with it,
    /// as before cross-references were read.
    @Test func anoteWithNothingToShowOrNoVerseIsNone() throws {
        let source = #"""
            \id GEN
            \c 1
            \s The Creation\x + \xt Ps 33:6\x*
            \p
            \v 1 In the beginning\x + \xo 1:1\x* God created.
            """#
        let imported = try usfm(source)
        #expect(verses(imported)[1_001_001]?.crossReferences == [])
        #expect(imported.books.first?.chapters.first?.headings.map(\.text) == ["The Creation"])
        try expectTextUnmoved(usfm: source)

        let inAFootnote = try #require(try verses(usfm(#"""
            \id GEN
            \c 1
            \p
            \v 2 The earth\f + \fr 1:2 \ft Or \x + \xt Jer 4:23\x* empty\f* was formless.
            """#))[1_001_002])
        #expect(inAFootnote.crossReferences == [])
        #expect(inAFootnote.footnotes == [])
    }

    /// An attribute is read by its exact name: `x-link-href` is not
    /// `link-href`, whatever it holds. Found by Codex.
    @Test func anattributeIsReadByItsExactName() {
        #expect(TranslationCrossReferenceReading.passages(attribute: #"x-link-href="GEN 1:1""#) == nil)
        #expect(TranslationCrossReferenceReading.passages(attribute: #"x-link-href="EXO 1:1" link-href="GEN 1:1""#)
            == [ImportedPassage(start: 1_001_001)])
        #expect(TranslationCrossReferenceReading.passages(attribute: #"link-href="GEN 1:1" x-link-href="EXO 1:1""#)
            == [ImportedPassage(start: 1_001_001)])
    }

    /// A `\d` line cut off as a heading over the next verse takes its notes
    /// with it: a cross-reference or footnote written in it has no place in
    /// the verse before, which the source never gave it. One written before
    /// the line stays, and so does one in a `\d` line that stays the verse's
    /// own. Found by Codex.
    @Test func anoteInADescriptiveLineCutOffAsAHeadingGoesWithIt() throws {
        let source = #"""
            \id PSA
            \c 119
            \q1
            \v 8 I will keep your statutes.\x + \xt Ps 1:1\x*
            \d BETH\x + \xt Ps 2:1\x*\f + \ft The second letter.\f*
            \v 9 How can a young man keep his way pure?
            \id HAB
            \c 3
            \q1
            \v 19 He makes me walk upon the heights!
            \d For the choirmaster.\x + \xt Ps 4:1\x*\f + \ft Or leader.\f*
            """#
        let imported = try usfm(source)
        let all = verses(imported)
        // The line is a heading over the next verse with its kind, Ps 119's
        // letter an acrostic, and without the notes written in it.
        let psalm = imported.books.first { $0.number == 19 }?.chapters.first { $0.number == 119 }
        #expect(psalm?.headings == [ImportedHeading(beforeVerse: 9, level: 2, text: "BETH", kind: .acrostic)])
        let eighth = try #require(all[19_119_008])
        #expect(eighth.text == "I will keep your statutes.")
        #expect(eighth.crossReferences.map(\.refs) == [[ImportedPassage(start: 19_001_001)]])
        #expect(eighth.crossReferences.map(\.offset) == [26])
        #expect(eighth.footnotes == [])
        let nineteenth = try #require(all[35_003_019])
        #expect(nineteenth.text == "He makes me walk upon the heights! For the choirmaster.")
        #expect(nineteenth.crossReferences.map(\.offset) == [55])
        #expect(nineteenth.footnotes.map(\.offset) == [55])
    }

    /// A `|` inside a word's own marker in an `\xt` is that marker's
    /// attributes, not the target's: the target is read from its words.
    /// Found by Codex.
    @Test func apipeInsideAWordsMarkerIsItsOwn() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning\x + \xt \+w Gen|lemma="Genesis"\+w* 1:1\xt*\x* God created.
            """#
        let verse = try #require(try verses(usfm(source))[1_001_001])
        #expect(verse.crossReferences == [
            ImportedCrossReference(label: nil, offset: 16, refs: [ImportedPassage(start: 1_001_001)], text: "Gen 1:1"),
        ])
    }

    /// A name the source gives a book is matched whole, hyphens and spaces
    /// and all; part of it names nothing. Found by Codex.
    @Test func anameWithHyphensIsMatchedWhole() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning\x + \xt Ma-thi-ơ 1:1; Phúc-âm Giăng 3:16\x*\x + \xt Ma-thi 1:1\x* God created.
            \id MAT
            \toc1 Ma-thi-ơ
            \c 1
            \p
            \v 1 The book.
            \id JHN
            \toc1 Phúc-âm Giăng
            \c 3
            \p
            \v 16 For God so loved.
            """#
        let verse = try #require(try verses(usfm(source))[1_001_001])
        #expect(verse.crossReferences.map(\.refs) == [
            [ImportedPassage(start: 40_001_001), ImportedPassage(start: 43_003_016)], [],
        ])
    }

    /// A Septuagint's own book codes in an `\xt` attribute are read as its
    /// `\id` lines are: DAG as Daniel. Elsewhere DAG is a book left out.
    /// Found by Codex.
    @Test func aseptuagintsCodesInAnAttributeAreItsBooks() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning\x + \xt Dn 3:25|DAG 3:25\xt*\x* God created.
            """#
        let septuagint = try LampTranslationImporter(isSeptuagint: true).read(data: Data(source.utf8), filename: "test.usfm")
        #expect(verses(septuagint)[1_001_001]?.crossReferences.map(\.refs) == [[ImportedPassage(start: 27_003_025)]])
        #expect(try verses(usfm(source))[1_001_001]?.crossReferences.map(\.refs) == [[]])
    }

    /// `\xot` and `\xnt` hold targets as `\xt` does, and are read the same
    /// way, all or nothing: a note never names some of its printed targets
    /// and not others. An `\xt` inside one is read alone; words in one
    /// outside its `\xt`s are read too. Found by Codex.
    @Test func anOldOrNewTestamentPartIsATarget() throws {
        let source = #"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning\x + \xt Matt 1:1; \xot Gen 1:2\xot*\x*\x + \xt Matt 1:1; \xot Gn 1:2\xot*\x*\x + \xot \xt Gen 1:1\xt*; \xt Exod 2:3\xt*\xot*\x*\x + \xot \xt Gen 1:1\xt*; Exod 2:3\xot*\x*\x + \xnt John 1:1\xnt*\x* God created.
            """#
        let verse = try #require(try verses(usfm(source))[1_001_001])
        #expect(verse.text == "In the beginning God created.")
        #expect(verse.crossReferences.map(\.refs) == [
            [ImportedPassage(start: 40_001_001), ImportedPassage(start: 1_001_002)],
            [],
            [ImportedPassage(start: 1_001_001), ImportedPassage(start: 2_002_003)],
            [],
            [ImportedPassage(start: 43_001_001)],
        ])
        #expect(verse.crossReferences.map(\.text) == [
            "Matt 1:1; Gen 1:2", "Matt 1:1; Gn 1:2", "Gen 1:1; Exod 2:3", "Gen 1:1; Exod 2:3", "John 1:1",
        ])
        try expectTextUnmoved(usfm: source)
    }

    /// USFM 3.1's explicit target, a `\ref` inside an `\xt`, is read by its
    /// location, bare or as `loc`, where the words it shows do not read; a
    /// word's own attributes are not one. A `\ref` without a location, or
    /// words in the `\xt` outside its `\ref`s, leave the note unread.
    /// Found by Codex.
    @Test func aRefInsideATargetIsReadByItsLocation() throws {
        let source = #"""
            \id MAT
            \c 5
            \p
            \v 13 You are the salt\x + \xt \ref Mk 9.50|MRK 9:50\ref*; \ref Lk 14.34|loc="LUK 14:34"\ref*\xt*\x*\x + \xt \ref Mk 9.50|MRK 9:50\ref*; Lk 14.34\xt*\x*\x + \xt \ref Mk 9.50\ref*\xt*\x*\x + \xt \ref Mk 9.50|x-loc="MRK 9:50"\ref*\xt*\x* of the earth.
            """#
        let verse = try #require(try verses(usfm(source))[40_005_013])
        #expect(verse.text == "You are the salt of the earth.")
        #expect(verse.crossReferences.map(\.refs) == [
            [ImportedPassage(start: 41_009_050), ImportedPassage(start: 42_014_034)], [], [], [],
        ])
        #expect(verse.crossReferences.first?.text == "Mk 9.50; Lk 14.34")
        try expectTextUnmoved(usfm: source)
    }

    // MARK: OSIS

    /// A note's targets are in the work its `osisRefWork` names. Where that
    /// work's versification is not the text's, they would open the wrong
    /// verse, so the note keeps its text alone; where the two are the same
    /// work or the same versification, or no other work is named, it reads.
    /// Found by Codex.
    @Test(arguments: [
        (#"osisIDWork="TST" osisRefWork="Bible.KJV""#, "Bible.NRSV", "Bible.KJV", false),
        (#"osisIDWork="TST" osisRefWork="Bible.KJV""#, "Bible.KJV", "Bible.KJV", true),
        (#"osisIDWork="TST" osisRefWork="Bible.KJV""#, nil, "Bible.KJV", false),
        (#"osisIDWork="TST" osisRefWork="TST""#, "Bible.NRSV", nil, true),
        (#"osisIDWork="TST""#, "Bible.NRSV", nil, true),
    ] as [(String, String?, String?, Bool)])
    func anosisNoteInAnotherVersificationKeepsItsTextAlone(
        _ works: String, _ textSystem: String?, _ referenceSystem: String?, _ reads: Bool
    ) throws {
        let system = { (name: String?) in name.map { "<refSystem>\($0)</refSystem>" } ?? "" }
        let source = """
            <osis><osisText \(works)><header><work osisWork="TST">\(system(textSystem))</work><work osisWork="Bible.KJV">\(system(referenceSystem))</work></header>
            <div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.1">In the beginning<note type="crossReference"><reference osisRef="John.1.1">John 1:1</reference></note> God created.</verse>
            </chapter></div></osisText></osis>
            """
        let verse = try #require(try verses(xml(source))[1_001_001])
        #expect(verse.crossReferences.map(\.text) == ["John 1:1"])
        #expect(verse.crossReferences.map(\.refs) == [reads ? [ImportedPassage(start: 43_001_001)] : []])
    }

    /// A note's origin, `<reference type="annotateRef">` (USFM's `\xo`), is
    /// neither a target nor part of its text: no note links back to its own
    /// verse. Found by Codex.
    @Test func anosisNotesOriginIsNoTarget() throws {
        let source = """
            <osis><osisText><div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.1">In the beginning<note type="crossReference" n="a"><reference type="annotateRef" osisRef="Gen.1.1">1:1</reference> <reference osisRef="John.1.1">John 1:1</reference></note> God created.</verse>
            </chapter></div></osisText></osis>
            """
        let verse = try #require(try verses(xml(source))[1_001_001])
        #expect(verse.crossReferences == [
            ImportedCrossReference(label: "a", offset: 16, refs: [ImportedPassage(start: 43_001_001)], text: "John 1:1"),
        ])
    }

    /// An OSIS cross-reference's passages are its `<reference>`s' `osisRef`s,
    /// its letter its `n`, its text its words. A reference without an
    /// `osisRef` leaves the note with its text alone.
    @Test func anosisNoteNamesItsReferencesPassages() throws {
        let source = """
            <osis><osisText><div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.1">In the beginning<note type="crossReference" n="a" osisRef="Gen.1.1"><reference osisRef="John.1.1-John.1.3">John 1:1-3</reference>; <reference osisRef="Heb.11.3">Heb 11:3</reference></note> God created.</verse>
            <verse osisID="Gen.1.2">And the earth<note type="crossReference"><reference osisRef="Ps.104.5">Ps 104:5</reference>; <reference>Job 38:4</reference></note> was formless.</verse>
            </chapter></div></osisText></osis>
            """
        let all = try verses(xml(source))
        #expect(all[1_001_001]?.text == "In the beginning God created.")
        #expect(all[1_001_001]?.crossReferences == [ImportedCrossReference(
            label: "a", offset: 16,
            refs: [ImportedPassage(start: 43_001_001, end: 43_001_003), ImportedPassage(start: 58_011_003)],
            text: "John 1:1-3; Heb 11:3"
        )])
        #expect(all[1_001_002]?.crossReferences == [
            ImportedCrossReference(label: nil, offset: 13, refs: [], text: "Ps 104:5; Job 38:4"),
        ])
        let stripped = try verses(xml(source.replacingOccurrences(
            of: #"<note type="crossReference".*?</note>"#, with: "", options: .regularExpression
        )))
        #expect(all.mapValues(withoutCrossReferences) == stripped)
    }

    // MARK: Reading

    /// What reads exactly, and what does not.
    @Test func whatReadsAndWhatDoesNot() {
        func list(_ text: String) -> [ImportedPassage]? {
            TranslationCrossReferenceReading.passages(list: text) { LampCanonicalBooks.book(named: $0)?.number }
        }
        let p = { (start: Int, end: Int?) in ImportedPassage(start: start, end: end) }
        #expect(list("Gen 1:1") == [p(1_001_001, nil)])
        #expect(list("Gen 1:1-3.") == [p(1_001_001, 1_001_003)])
        #expect(list("Gen 1:31–2:3") == [p(1_001_031, 1_002_003)])
        #expect(list("2 Kings 6:31—7:20") == [p(12_006_031, 12_007_020)])
        #expect(list("Gen 1:1, 3; 2:4") == [p(1_001_001, nil), p(1_001_003, nil), p(1_002_004, nil)])
        #expect(list("Ezekiel 34:11-12,15,22") == [p(26_034_011, 26_034_012), p(26_034_015, nil), p(26_034_022, nil)])
        #expect(list("Job 38:4. Ps 33:6; 89:12.") == [p(18_038_004, nil), p(19_033_006, nil), p(19_089_012, nil)])
        #expect(list("1 Cor 10:26, 28; 2Kings 1:1") == [p(46_010_026, nil), p(46_010_028, nil), p(12_001_001, nil)])
        for unread in [
            "", "1:1", "See Job 9:8", "Job 15:20, 21, etc.", "v. 15.", "Ps 23", "Deuteronomy 32:43 LXX",
            "Mat. 19. 4.", "Gen 1:3-1", "Gen 1:3-3", "Wisdom 7:26", "Gen 1:1a", "Gen 0:1", "Gen 1:0", "Gen 1:1, Ex 2:3",
            "Gen 1:1 Ex 2:3", "Gen 1000:1", "Unknown 1:1",
        ] {
            #expect(list(unread) == nil, "\(unread)")
        }

        #expect(TranslationCrossReferenceReading.passages(osisRef: "Gen.1.1") == [p(1_001_001, nil)])
        #expect(TranslationCrossReferenceReading.passages(osisRef: "John.1.1-John.1.3") == [p(43_001_001, 43_001_003)])
        #expect(TranslationCrossReferenceReading.passages(osisRef: "Gen.1.1!a Gen.1.3") == [p(1_001_001, nil), p(1_001_003, nil)])
        for unread in ["", "Gen.1", "Gen.1.1-Exod.1.1", "KJV:Gen.1.1", "Tob.1.1", "Gen.1.3-Gen.1.1", "Gen.1.1-3", "Gen.x.1"] {
            #expect(TranslationCrossReferenceReading.passages(osisRef: unread) == nil, "\(unread)")
        }

        #expect(TranslationCrossReferenceReading.passages(attribute: "GEN 1:1") == [p(1_001_001, nil)])
        #expect(TranslationCrossReferenceReading.passages(attribute: #"link-href="JHN 3:16-18""#) == [p(43_003_016, 43_003_018)])
        #expect(TranslationCrossReferenceReading.passages(attribute: " PSA 1:1-2:3 ") == [p(19_001_001, 19_002_003)])
        for unread in ["", "#ref1", #"link-href="prj:RSV GEN 1:1""#, "GEN 1", "GENESIS 1:1", "GEN 1:1; EXO 2:3", #"link-title="GEN 1:1""#] {
            #expect(TranslationCrossReferenceReading.passages(attribute: unread) == nil, "\(unread)")
        }
    }

    // MARK: Helpers

    private func usfm(_ source: String) throws -> LampImportedTranslation {
        try LampTranslationImporter().read(data: Data(source.utf8), filename: "test.usfm")
    }

    private func xml(_ source: String) throws -> LampImportedTranslation {
        try LampTranslationImporter().read(data: Data(source.utf8), filename: "test.xml")
    }

    private func verses(_ imported: LampImportedTranslation) -> [Int: ImportedVerse] {
        var verses: [Int: ImportedVerse] = [:]
        for book in imported.books {
            for chapter in book.chapters {
                for verse in chapter.verses {
                    verses[book.number * 1_000_000 + chapter.number * 1_000 + verse.number] = verse
                }
            }
        }
        return verses
    }

    private func withoutCrossReferences(_ verse: ImportedVerse) -> ImportedVerse {
        var verse = verse
        verse.crossReferences = []
        return verse
    }

    /// Every verse of `usfm`, its cross-references aside, and every heading,
    /// is what the source gives with each `\x … \x*` taken out.
    private func expectTextUnmoved(usfm source: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let stripped = source.replacingOccurrences(of: #"\\x .*?\\x\*"#, with: "", options: .regularExpression)
        #expect(stripped != source, sourceLocation: sourceLocation)
        let with = try usfm(source)
        let without = try usfm(stripped)
        #expect(verses(with).mapValues(withoutCrossReferences) == verses(without), sourceLocation: sourceLocation)
        #expect(
            with.books.flatMap(\.chapters).map(\.headings) == without.books.flatMap(\.chapters).map(\.headings),
            sourceLocation: sourceLocation
        )
    }

    private func digest(_ value: Any) throws -> String {
        try TranslationCompiledShapeTests.digest(value)
    }
}
