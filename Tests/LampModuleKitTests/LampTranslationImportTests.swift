import Foundation
import Testing
@testable import LampModuleKit

struct LampTranslationImportTests {
    // MARK: - USFM

    @Test func usfmKeepsHeadingsParagraphsAndEveryKindOfSpan() throws {
        let imported = try read(#"""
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
            """#)

        #expect(imported.format == .usfm)
        #expect(imported.suggestedName == "Test Bible")
        #expect(headings(imported, book: 1, chapter: 1) == [ImportedHeading(beforeVerse: 1, level: 1, text: "The Creation")])

        let first = try #require(verse(imported, 1_001_001))
        #expect(first.text == "In the beginning God created the heavens and the earth.")
        #expect(first.paragraph)
        // H853 marks an untranslated Hebrew particle: "and" stands for
        // nothing else, so it gets no number at all.
        #expect(spans(first, "strongs") == ["In the beginning", "God", "created", "the heavens"])
        #expect(first.annotations.map(\.strongs) == ["H7225", "H430", "H1254", "H8064"])
        #expect(first.annotations[2].morphology == "TH8804")

        let second = try #require(verse(imported, 1_001_002))
        #expect(second.text == "And the earth was without form, and void; and darkness was upon the deep.")
        #expect(!second.paragraph)
        #expect(spans(second, "added") == ["was"])
        #expect(second.footnotes == [ImportedFootnote(
            id: "1", kind: "translation",
            content: ImportedNoteContent(text: "Or formless", annotations: [ImportedNoteAnnotation(type: "italic", start: 3, end: 11)]),
            offset: 30
        )])

        #expect(verse(imported, 1_001_003)?.paragraph == true)
        #expect(verse(imported, 1_002_004).map { spans($0, "divine-name") } == ["LORD"])
    }

    @Test func usfmPoetryKeepsIndentsSelahAndStanzasWithinAChapter() throws {
        let imported = try read(#"""
            \id PSA
            \c 3
            \d A Psalm of David.
            \q1
            \v 1 LORD, how are they increased that trouble me!
            \q2 many are they that rise up against me.
            \q1
            \v 2 Many there be which say of my soul,
            \q2 There is no help for him in God. \qs Selah\qs*
            \b
            \q1
            \v 3 But thou, O LORD, art a shield for me;
            \b
            \c 4
            \q1
            \v 1 Hear me when I call,
            """#)

        #expect(headings(imported, book: 19, chapter: 3) == [ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription)])
        let first = try #require(verse(imported, 19_003_001))
        #expect(first.text == "LORD, how are they increased that trouble me! many are they that rise up against me.")
        #expect(first.poetryIndent == 1)
        #expect(!first.stanzaBreak)
        #expect(verse(imported, 19_003_002).map { spans($0, "selah") } == ["Selah"])
        #expect(verse(imported, 19_003_003)?.stanzaBreak == true)
        // The break after the last verse of Psalm 3 isn't a break in Psalm 4.
        #expect(verse(imported, 19_004_001)?.stanzaBreak == false)
        #expect(verse(imported, 19_004_001)?.poetryIndent == 1)
    }

    @Test func usfmPsalmTitleWrittenInItsFirstVerseIsAHeading() throws {
        let imported = try read(#"""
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
            """#)

        #expect(headings(imported, book: 19, chapter: 3) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "Deliver Me, O LORD!"),
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription),
        ])
        let first = try #require(verse(imported, 19_003_001))
        #expect(first.text == "O LORD, how my foes have increased! How many rise up against me!")
        #expect(first.poetryIndent == 1)
        #expect(spans(first, "strongs") == ["O LORD"])
        // A note on the title stays with the verse, at its start.
        #expect(first.footnotes.map(\.offset) == [0])
        // A title that is the whole verse, as where a source numbers it so, is the verse.
        #expect(verse(imported, 19_004_001)?.text == "For the choirmaster.")
        #expect(headings(imported, book: 19, chapter: 4) == [])
    }

    @Test func usfmASuperscriptionOutsideThePsalmsAndASubscriptionStayVerseText() throws {
        let imported = try read(#"""
            \id ZEC
            \c 12
            \d \v 1 This is the burden of the word of the LORD concerning Israel.
            \p Thus declares the LORD, who stretches out the heavens.
            \id HAB
            \c 3
            \q1 \v 19 He makes me walk upon the heights!
            \d For the choirmaster. With stringed instruments.
            """#)

        #expect(verse(imported, 38_012_001)?.text
            == "This is the burden of the word of the LORD concerning Israel. Thus declares the LORD, who stretches out the heavens.")
        #expect(headings(imported, book: 38, chapter: 12) == [])
        #expect(verse(imported, 35_003_019)?.text
            == "He makes me walk upon the heights! For the choirmaster. With stringed instruments.")
        #expect(headings(imported, book: 35, chapter: 3) == [])
    }

    /// The WEB's Psalm 119 writes each letter as `\d` between two sections,
    /// after the last verse of one: a heading over the next verse, not the
    /// end of the verse before, which only a `\d` with no verse after it in
    /// its chapter is.
    @Test func usfmDescriptiveTitleBetweenVersesHeadsTheNextOne() throws {
        let imported = try read(#"""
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
            """#)

        #expect(verse(imported, 19_119_002)?.text == "Blessed are those who keep his statutes.")
        #expect(headings(imported, book: 19, chapter: 119).map { "\($0.beforeVerse) \($0.text)" } == ["1 ALEPH", "3 BETH"])
        #expect(headings(imported, book: 19, chapter: 120).map(\.text) == ["A Song of Ascents."])
        #expect(verse(imported, 19_119_003)?.text == "How can a young man keep his way pure?")
    }

    /// What else can stand between a `\d` line and the next verse number.
    @Test func usfmDescriptiveLineAmongPartsHeadingsAndParagraphs() throws {
        let imported = try read(#"""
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
            """#)

        // A part of the same verse continues it, so the line stays.
        #expect(verse(imported, 19_001_001)?.text == "First. Middle. Rest.")
        // The verse's own words after a heading keep the line in it.
        #expect(verse(imported, 19_001_002)?.text == "Second. Closing. still verse two.")
        // Every line, in order, after the headings already waiting.
        #expect(headings(imported, book: 19, chapter: 119).map { "\($0.beforeVerse) \($0.text)" }
            == ["9 Section", "9 Subsection", "9 Hebrew label", "9 BETH", "11 GIMEL",
                "12 First label", "12 Section", "12 DALETH"])
        #expect(verse(imported, 19_119_011)?.text == "Eleventh.")
        #expect(verse(imported, 19_119_008)?.text == "Eighth.")
        // A paragraph marked before a line still opens the verse after it.
        #expect(verse(imported, 19_119_011)?.paragraph == true)
    }

    /// A closing line keeps its words' tags (the BSB tags Hab 3:19's), and
    /// one with the verse's own words after it stays in the verse.
    @Test func usfmClosingLineKeepsItsTagsAndItsPlace() throws {
        let imported = try read(#"""
            \id HAB
            \c 3
            \q1 \v 18 I will rejoice.
            \q1 \v 19 He makes me walk upon the heights!
            \d \w For the choirmaster|strong="H5329"\w*.
            \id PSA
            \c 3
            \q1 \v 1 Many say of me,
            \d A line marked as a title
            \q2 and the verse goes on.
            \q1 \v 2 But you are a shield.
            """#)

        let subscription = try #require(verse(imported, 35_003_019))
        #expect(subscription.text == "He makes me walk upon the heights! For the choirmaster.")
        #expect(spans(subscription, "strongs") == ["For the choirmaster"])
        #expect(verse(imported, 19_003_001)?.text == "Many say of me, A line marked as a title and the verse goes on.")
        #expect(headings(imported, book: 19, chapter: 3) == [])
    }

    @Test func usfmNoteWordsKeepTheirSpaceAfterAVerseNumberOrPart() throws {
        let imported = try read(#"""
            \id MAT
            \c 17
            \p
            \v 20 It will move.\f + \fr 17:20 \ft BYZ and TR include \fqa \fv 21\fv*But this kind does not go out\fqa*, they say.\f*
            \v 22 He said, “He was numbered with the transgressors.”\f + \fr 17:22 \fq transgressors.”\ft See Isaiah 53:12\f*
            """#)

        #expect(verse(imported, 40_017_020)?.footnotes.map(\.content.text)
            == ["BYZ and TR include 21 But this kind does not go out, they say."])
        #expect(verse(imported, 40_017_022)?.footnotes.map(\.content.text) == ["transgressors.” See Isaiah 53:12"])
    }

    /// The WEB's Hebrew in its notes: a word's own marker inside a note is
    /// not a new part, so nothing comes between it and the quotation mark
    /// before it; a word marked inside a new part still gets its space.
    @Test func usfmNoteWordsInsideTheirOwnMarkerKeepTheSourcesSpacing() throws {
        let imported = try read(#"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning, God\f + \fr 1:1 \ft The Hebrew word rendered “God” is “\+wh אֱלֹהִ֑ים\+wh*” (Elohim).\f* created.
            \v 2 The earth was formless.\f + \fr 1:2 \fq formless.”\ft \+it See\+it* Jeremiah 4:23\f*
            \v 3 God said.\f + \ft The word “\fq God\ft ” means deity. Literally (\fqa mighty one\fqa*).\f*
            \v 4 Gott.\f + \fq „Gott“\ft bedeutet Gottheit.\f*
            """#)

        #expect(verse(imported, 1_001_001)?.footnotes.map(\.content)
            == ["The Hebrew word rendered “God” is “אֱלֹהִ֑ים” (Elohim)."])
        #expect(verse(imported, 1_001_002)?.footnotes.map(\.content.text) == ["formless.” See Jeremiah 4:23"])
        // Nor does a new part straight after an opening quotation mark or bracket.
        #expect(verse(imported, 1_001_003)?.footnotes.map(\.content.text)
            == ["The word “God” means deity. Literally (mighty one)."])
        // German closes a quotation with “, and a part after it is a new word.
        #expect(verse(imported, 1_001_004)?.footnotes.map(\.content.text) == ["„Gott“ bedeutet Gottheit."])
    }

    @Test func usfmWordsOfChristRunAcrossVersesAndAroundNotes() throws {
        let imported = try read(#"""
            \id MRK
            \c 1
            \p
            \v 14 Jesus came into Galilee, saying, \wj
            \v 15 “The time is fulfilled\wj*\f + \fr 1:15 \ft Or completed\f* \wj and the kingdom is at hand.”\wj*
            \v 16 He saw Simon and Andrew \f + \ft The brothers\f* .
            \v 17 \wj Come after me,
            \v 18 and I will make you fishers of men.\wj*
            """#)

        #expect(verse(imported, 41_001_014).map { spans($0, "red-letter") } == [])
        let fifteen = try #require(verse(imported, 41_001_015))
        #expect(fifteen.text == "“The time is fulfilled and the kingdom is at hand.”")
        #expect(spans(fifteen, "red-letter") == [fifteen.text])
        #expect(fifteen.footnotes.map(\.offset) == [22])
        #expect(verse(imported, 41_001_016)?.text == "He saw Simon and Andrew.")
        #expect(verse(imported, 41_001_017).map { spans($0, "red-letter") } == ["Come after me,"])
        #expect(verse(imported, 41_001_018).map { spans($0, "red-letter") } == ["and I will make you fishers of men."])
    }

    @Test func usfmNotesLeaveOutWhereTheirReferencesPoint() throws {
        let imported = try read(#"""
            \id GEN
            \c 1
            \p
            \v 3 And God said, “Let there be light,”\f + \fr 1:3 \ft Cited in \ref 2 Corinthians 4:6|2CO 4:6\ref*\f* and there was light.
            \v 4 God saw the light.\f + \fr 1:4 \ft See \ref Psalm 104:2|PSA 104:2\ref*, and \xt John 1:5|JHN 1:5\xt*.\f*
            """#)

        #expect(verse(imported, 1_001_003)?.footnotes.map(\.content.text) == ["Cited in 2 Corinthians 4:6"])
        #expect(verse(imported, 1_001_004)?.footnotes.map(\.content.text) == ["See Psalm 104:2, and John 1:5."])
    }

    @Test func aHeadingInsideAVerseGoesBeforeTheNextVerseOnlyIfItIsTheLast() throws {
        let imported = try read(#"""
            \id SNG
            \c 1
            \sp Beloved
            \q1
            \v 4 Take me away with you.
            \sp Friends
            \q1 We will be glad.
            \sp Beloved
            \q1 They are right to love you.
            \q1
            \v 5 I am dark, but lovely.
            """#)

        #expect(verse(imported, 22_001_004)?.text == "Take me away with you. We will be glad. They are right to love you.")
        #expect(headings(imported, book: 22, chapter: 1) == [
            ImportedHeading(beforeVerse: 4, level: 2, text: "Beloved", kind: .speaker),
            ImportedHeading(beforeVerse: 5, level: 2, text: "Beloved", kind: .speaker),
        ])
    }

    @Test func bridgesRepeatsAndOmittedVersesAreReported() throws {
        let imported = try read(#"""
            \id ROM
            \c 16
            \p
            \v 24 \f + \ft Some manuscripts add a verse.\f*
            \p
            \v 25-27 Now to him who is able to establish you.
            \c 1
            \v 1 Paul, a servant.
            \v 1 Paul again.
            """#)

        #expect(verse(imported, 45_016_024) == nil)
        #expect(verse(imported, 45_016_025)?.paragraph == true)
        #expect(verse(imported, 45_001_001)?.text == "Paul, a servant.")
        #expect(imported.report.verseBridges == [45_016_025])
        #expect(imported.report.duplicateVerses == [45_001_001])
    }

    @Test func booksOutsideTheSixtySixAreLeftOutAndNamed() throws {
        let imported = try read(#"""
            \id FRT
            \p Preface
            \id TOB
            \c 1
            \v 1 Tobit.
            \id JUD
            \c 1
            \v 1 Jude, a servant of Jesus Christ.
            """#)

        #expect(imported.report.skippedBooks == ["TOB"])
        #expect(imported.report.bookCount == 1)
        #expect(verse(imported, 65_001_001) != nil)

        #expect(throws: LampTranslationImportError.noScripture(skippedBooks: ["TOB"])) {
            try read("\\id TOB\n\\c 1\n\\v 1 Tobit.\n")
        }
    }

    /// A Septuagint numbers Greek Esther and Greek Daniel, and a Lamp
    /// translation keys both as the book they are: `LampVersification` says so
    /// for the `lxx` scheme, and an import that left them out gave a
    /// Septuagint 36 books with Esther and Daniel missing and nothing said
    /// beyond a line in the skipped list.
    @Test func aSeptuagintsGreekEstherAndDanielAreThoseBooks() throws {
        let usfm = #"""
            \id ESG Esther
            \c 1
            \v 1 In the second year of the reign of Artaxerxes the great.
            \id DAG Daniel
            \c 3
            \v 24 And they walked in the midst of the fire.
            """#

        let septuagint = try read(usfm, isSeptuagint: true)

        #expect(septuagint.report.skippedBooks.isEmpty)
        #expect(septuagint.report.bookCount == 2)
        #expect(verse(septuagint, 17_001_001)?.text
            == "In the second year of the reign of Artaxerxes the great.")
        #expect(verse(septuagint, 27_003_024)?.text == "And they walked in the midst of the fire.")
    }

    /// And anywhere else they are two of the books Lamp does not number, which
    /// is why reading them as Esther and Daniel is something an import has to
    /// be told. A Bible with the Apocrypha carries `ESG` beside its own Esther.
    @Test func greekEstherAndDanielAreLeftOutOfAnythingElse() throws {
        let imported = try read(#"""
            \id ESG
            \c 1
            \v 1 Greek Esther.
            \id JUD
            \c 1
            \v 1 Jude, a servant of Jesus Christ.
            """#)

        #expect(imported.report.skippedBooks == ["ESG"])
        #expect(verse(imported, 17_001_001) == nil)
        #expect(verse(imported, 65_001_001) != nil)
    }

    /// A source holding both is not a Septuagint, whatever it was read as, and
    /// keying its Greek Esther as Esther would merge two books into one and
    /// report nothing. Both orders, since which arrives first is the order the
    /// files happened to be read in.
    @Test(arguments: [["ESG", "EST"], ["EST", "ESG"]])
    func bothEsthersInOneSourceIsRefused(codes: [String]) throws {
        let usfm = codes
            .map { "\\id \($0)\n\\c 1\n\\v 1 Esther, as \($0).\n" }
            .joined()

        #expect(throws: LampTranslationImportError.greekAndCanonicalOfOneBook(
            greek: "ESG", canonical: "EST"
        )) {
            try read(usfm, isSeptuagint: true)
        }
        // Read as anything else, the Greek one is simply left out.
        #expect(try read(usfm).report.skippedBooks == ["ESG"])
    }

    /// The official BSB marks continuation paragraphs with `\vid|MRK 7:9\*`,
    /// inside verses as well as around headings.
    @Test func attributeMilestonesHoldNoTextAndEndNothing() throws {
        let imported = try read(#"""
            \id MRK
            \c 7
            \s1 What Defiles a Man
            \vid|MRK 7:9\*
            \r (\ref Matthew 15:10–20|MAT 15:10-20\ref*)
            \vid|MRK 7:9\*
            \p \v 14 \w Once again|strong="G3825"\w* Jesus called the crowd to Him
            \p \vid|MRK 7:14\* and said, “All of you, listen.”
            """#)
        #expect(headings(imported, book: 41, chapter: 7) == [ImportedHeading(beforeVerse: 14, level: 1, text: "What Defiles a Man")])
        #expect(verse(imported, 41_007_014)?.text == "Once again Jesus called the crowd to Him and said, “All of you, listen.”")
        #expect(imported.report.unrecognizedMarkup.isEmpty)
    }

    @Test func aWordAfterANoteAndPunctuationKeepsItsSpaceAndAcrosticLettersAreOneHeading() throws {
        let imported = try read(#"""
            \id PSA
            \c 119
            \q1
            \v 8 I will keep Your statutes;
            \q2 do not utterly forsake me.
            \qa ב
            \qa BETH
            \b
            \q1
            \v 9 How can a young man keep his way pure?\f + \ft Or \fqa clean\f*\wj “By guarding it”\wj*
            """#)
        #expect(verse(imported, 19_119_008)?.text == "I will keep Your statutes; do not utterly forsake me.")
        #expect(headings(imported, book: 19, chapter: 119) == [ImportedHeading(beforeVerse: 9, level: 2, text: "ב BETH", kind: .acrostic)])
        let nine = try #require(verse(imported, 19_119_009))
        #expect(nine.text == "How can a young man keep his way pure? “By guarding it”")
        #expect(spans(nine, "red-letter") == ["“By guarding it”"])
    }

    @Test func unknownMarkersKeepTheirTextAndAreCounted() throws {
        let imported = try read("\\id JHN\n\\c 1\n\\p\n\\v 1 In the \\zz beginning\\zz* was the Word.\n")
        #expect(verse(imported, 43_001_001)?.text == "In the beginning was the Word.")
        #expect(imported.report.unrecognizedMarkup == ["\\zz": 1])
    }

    // MARK: - Containers

    @Test func readsUSFMFromAZipWithStoredAndDeflatedEntries() throws {
        let archive = makeZip([
            ("bible/01-GEN.usfm", Data("\\id GEN\n\\c 1\n\\v 1 In the beginning.\n".utf8), false),
            ("bible/02-EXO.SFM", Data("\\id EXO\n\\c 1\n\\v 1 Now these are the names.\n".utf8), true),
            ("__MACOSX/bible/._01-GEN.usfm", Data("\\id LEV\n\\c 1\n\\v 1 Not a book.\n".utf8), false),
        ])
        let imported = try LampTranslationImporter().read(data: archive, filename: "bible.zip")
        #expect(imported.report.bookCount == 2)
        #expect(verse(imported, 2_001_001)?.text == "Now these are the names.")
    }

    @Test func readsUSFMFromAFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("\\id MAT\n\\c 1\n\\v 1 The book of the generation.\n".utf8)
            .write(to: folder.appendingPathComponent("40-MAT.usfm"))
        try Data("\\id MRK\n\\c 1\n\\v 1 The beginning of the gospel.\n".utf8)
            .write(to: folder.appendingPathComponent("41-MRK.usfm"))
        try Data("Read me".utf8).write(to: folder.appendingPathComponent("README.md"))

        let imported = try LampTranslationImporter().read(folder)
        #expect(imported.report.bookCount == 2)
    }

    @Test func readsAnXMLBibleSplitIntoABookPerFile() throws {
        let archive = makeZip([
            ("Matt.xml", Data(#"<osis><osisText><div type="book" osisID="Matt"><chapter osisID="Matt.1"><verse osisID="Matt.1.1">The book of the generation.</verse></chapter></div></osisText></osis>"#.utf8), true),
            ("Mark.xml", Data(#"<osis><osisText><div type="book" osisID="Mark"><chapter osisID="Mark.1"><verse osisID="Mark.1.1">The beginning of the gospel.</verse></chapter></div></osisText></osis>"#.utf8), true),
        ])
        let imported = try LampTranslationImporter().read(data: archive, filename: "nt.zip")
        #expect(imported.format == .osis)
        #expect(imported.report.bookCount == 2)
    }

    @Test func somethingElseIsNotABible() {
        #expect(throws: LampTranslationImportError.unrecognizedFormat("notes.txt")) {
            try LampTranslationImporter().read(data: Data("Just some notes.".utf8), filename: "notes.txt")
        }
        #expect(throws: LampTranslationImportError.self) {
            try LampTranslationImporter().read(data: Data("<html><body/></html>".utf8), filename: "page.xml")
        }
    }

    // MARK: - OSIS

    @Test func osisMilestonesHeaderAndMarkup() throws {
        let imported = try readXML("""
            <?xml version="1.0" encoding="UTF-8"?>
            <osis xmlns="http://www.bibletechnologies.net/2003/OSIS/namespace">
            <osisText osisIDWork="Bible.en.test" xml:lang="en">
            <header><work osisWork="Bible.en.test"><title>Test Version</title><rights>Copyright Test</rights></work></header>
            <div type="book" osisID="Matt">
            <chapter sID="Matt.5" osisID="Matt.5"/>
            <title>The Beatitudes</title>
            <p><verse sID="Matt.5.1" osisID="Matt.5.1"/>And seeing the multitudes, he went up into a mountain:<verse eID="Matt.5.1"/>
            <verse sID="Matt.5.2" osisID="Matt.5.2"/>And he taught them, saying,<verse eID="Matt.5.2"/></p>
            <lg><l level="1"><verse sID="Matt.5.3" osisID="Matt.5.3"/><q who="Jesus" marker="" sID="q1"/>Blessed <transChange type="added">are</transChange> the <w lemma="strong:G4434 lemma.TR:πτωχος" morph="robinson:A-NPM">poor</w> in spirit:<note type="study">Or humble.</note></l>
            <l level="2">for theirs is the kingdom of heaven.<note type="crossReference"><reference>Luke 6:20</reference></note><verse eID="Matt.5.3"/></l>
            <l level="1"><verse sID="Matt.5.4" osisID="Matt.5.4"/>Blessed are they that mourn.<q who="Jesus" marker="" eID="q1"/><verse eID="Matt.5.4"/></l></lg>
            <chapter eID="Matt.5"/>
            </div>
            <div type="book" osisID="Tob"><chapter osisID="Tob.1"><verse osisID="Tob.1.1">Tobit.</verse></chapter></div>
            <div type="book" osisID="Ps"><chapter osisID="Ps.23"><title type="psalm" canonical="true">A Psalm of David.</title><verse osisID="Ps.23.1">The <divineName>Lord</divineName> is my shepherd.</verse></chapter></div>
            </osisText>
            </osis>
            """)

        #expect(imported.format == .osis)
        #expect(imported.suggestedName == "Test Version")
        #expect(imported.suggestedAbbreviation == "TEST")
        #expect(imported.language == "en")
        #expect(imported.copyright == "Copyright Test")
        #expect(imported.report.skippedBooks == ["Tob"])
        #expect(headings(imported, book: 40, chapter: 5) == [ImportedHeading(beforeVerse: 1, level: 1, text: "The Beatitudes")])
        #expect(verse(imported, 40_005_001)?.paragraph == true)

        let blessed = try #require(verse(imported, 40_005_003))
        #expect(blessed.text == "Blessed are the poor in spirit: for theirs is the kingdom of heaven.")
        #expect(blessed.poetryIndent == 1)
        #expect(spans(blessed, "red-letter") == [blessed.text])
        #expect(spans(blessed, "added") == ["are"])
        let word = try #require(blessed.annotations.first { $0.kind == "strongs" })
        #expect([word.strongs, word.morphology, word.lemma] == ["G4434", "A-NPM", "πτωχος"])
        #expect(blessed.footnotes.map(\.content) == ["Or humble."])
        #expect(blessed.footnotes.map(\.kind) == ["explanation"])
        #expect(verse(imported, 40_005_004).map { spans($0, "red-letter") } == ["Blessed are they that mourn."])

        #expect(headings(imported, book: 19, chapter: 23) == [ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription)])
        #expect(verse(imported, 19_023_001).map { spans($0, "divine-name") } == ["Lord"])
    }

    /// The Apostolic Bible Polyglot numbers words Strong's lacks with a
    /// decimal of a nearby number ("180.2" is not G180), and the forms of
    /// εἰμί with sub-numbers of G1510 ("1510.7.3", "1510.2").
    @Test func apostolicBiblePolyglotDecimalsAreItsOwnNumbersExceptSubNumbers() throws {
        let imported = try readXML("""
            <osis><osisText><div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.2"><w lemma="strong:G01093">earth</w> <w lemma="strong:G1510.7.3">was</w> <w lemma="strong:G00517">unseen</w> and <w lemma="strong:G180.2">unready,</w> <w lemma="strong:G1510.2">is</w> <w lemma="strong:G*">Laban</w> <w lemma="strong:H1234a">x</w></verse>
            </chapter></div></osisText></osis>
            """)
        let words = try #require(verse(imported, 1_001_002)).annotations.filter { $0.kind == "strongs" }
        #expect(words.map(\.strongs) == ["G1093", "G1510", "G517", "G1510", "H1234"])
    }

    @Test func osisLineGroupsOfOneLineAreNotStanzas() throws {
        let oneLineGroups = try readXML("""
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l level="1"><verse osisID="Ps.1.1">Blessed is the man.</verse></l></lg>
            <lg><l level="1"><verse osisID="Ps.1.2">But his delight is in the law.</verse></l></lg>
            </chapter></div></osisText></osis>
            """)
        #expect(verse(oneLineGroups, 19_001_002)?.stanzaBreak == false)

        let stanzas = try readXML("""
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l><verse sID="Ps.1.1" osisID="Ps.1.1"/>Blessed is the man</l><l>who walks not astray.<verse eID="Ps.1.1"/></l></lg>
            <lg><l><verse sID="Ps.1.2" osisID="Ps.1.2"/>But his delight is in the law.<verse eID="Ps.1.2"/></l></lg>
            </chapter></div></osisText></osis>
            """)
        #expect(verse(stanzas, 19_001_001)?.text == "Blessed is the man who walks not astray.")
        #expect(verse(stanzas, 19_001_002)?.stanzaBreak == true)
    }

    // MARK: - Zefania and plain XML

    @Test func zefaniaInformationCaptionsStrongsStylesAndNotes() throws {
        let imported = try readXML("""
            <?xml version="1.0" encoding="utf-8"?>
            <XMLBIBLE biblename="Zefania Test" type="x-bible">
            <INFORMATION><identifier>ZTB</identifier><language>GER</language><rights>Public Domain</rights></INFORMATION>
            <BIBLEBOOK bnumber="1" bname="Genesis"><CHAPTER cnumber="1">
            <CAPTION vref="1">Die Schöpfung</CAPTION>
            <VERS vnumber="1"><gr str="7225">Im Anfang</gr> schuf Gott<NOTE type="x-studynote">Elohim</NOTE> Himmel und Erde.</VERS>
            <VERS vnumber="2">Und die Erde<BR art="x-nl"/>war wüst.</VERS>
            </CHAPTER></BIBLEBOOK>
            <BIBLEBOOK bnumber="43" bname="Johannes"><CHAPTER cnumber="3">
            <VERS vnumber="16"><STYLE css="color:#FF0000">Also hat Gott die Welt geliebt</STYLE>, daß er seinen <gr str="3439">eingeborenen</gr> Sohn gab.</VERS>
            </CHAPTER></BIBLEBOOK>
            <BIBLEBOOK bnumber="67" bname="Tobias"><CHAPTER cnumber="1"><VERS vnumber="1">Tobias.</VERS></CHAPTER></BIBLEBOOK>
            </XMLBIBLE>
            """)

        #expect(imported.format == .zefania)
        #expect(imported.suggestedName == "Zefania Test")
        #expect(imported.suggestedAbbreviation == "ZTB")
        #expect(imported.language == "de")
        #expect(imported.report.skippedBooks == ["Tobias"])
        #expect(headings(imported, book: 1, chapter: 1) == [ImportedHeading(beforeVerse: 1, level: 1, text: "Die Schöpfung")])

        let first = try #require(verse(imported, 1_001_001))
        #expect(first.text == "Im Anfang schuf Gott Himmel und Erde.")
        #expect(first.annotations.map(\.strongs) == ["H7225"])
        #expect(first.footnotes.map(\.content) == ["Elohim"])
        #expect(verse(imported, 1_001_002)?.text == "Und die Erde war wüst.")

        let john = try #require(verse(imported, 43_003_016))
        #expect(spans(john, "red-letter") == ["Also hat Gott die Welt geliebt"])
        #expect(john.annotations.compactMap(\.strongs) == ["G3439"])
    }

    @Test func plainBookChapterVerseXML() throws {
        let named = try readXML("""
            <bible><b n="Genesis"><c n="1"><v n="1">In the beginning.</v></c></b><b n="Bel and the Dragon"><c n="1"><v n="1">Bel.</v></c></b></bible>
            """)
        #expect(named.format == .xmlBible)
        #expect(verse(named, 1_001_001)?.text == "In the beginning.")
        #expect(named.report.skippedBooks == ["Bel and the Dragon"])

        let beblia = try readXML("""
            <bible translation="Beblia Test"><testament name="New"><book number="43"><chapter number="3">
            <verse number="16">For God so loved the world.</verse></chapter></book></testament></bible>
            """)
        #expect(beblia.suggestedName == "Beblia Test")
        #expect(verse(beblia, 43_003_016)?.text == "For God so loved the world.")
    }

    // MARK: - Module identity

    @Test func moduleIDsCannotCollideWithBundledModulesOrEachOther() {
        #expect(LampTranslationImporter.moduleID(forAbbreviation: "NASB 2020") == "imported-NASB-2020")
        #expect(LampTranslationImporter.moduleID(forAbbreviation: "NASB 2020", avoiding: ["imported-nasb-2020"]) == "imported-NASB-2020-2")
        #expect(LampTranslationImporter.moduleID(forAbbreviation: "/É/") == "imported-translation")
    }

    @Test func compilesIntoATranslationModule() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let imported = try read("\\id JHN\n\\c 3\n\\p\n\\v 16 \\wj For God so loved the world.\\wj*\n")
        let result = try imported.compile(into: directory, id: "imported-TST", name: "Test", abbreviation: "TST")
        #expect(result.kind == .translation)
        #expect(result.outputURL.lastPathComponent == "imported-TST.lamp")
        #expect(result.tableCounts["verses"] == 1)
    }

    /// An imported file rarely says how it numbers its verses, and Joel in four
    /// chapters is the Hebrew's numbering, not the English three.
    @Test func recordsTheNumberingTheChaptersFollow() throws {
        func scheme(_ usfm: String) throws -> String? {
            let root = try read(usfm).moduleRoot(id: "TST", name: "Test", abbreviation: "TST")
            return (root["meta"] as? [String: Any])?["versification"] as? String
        }
        let hebrew = "\\id JOL\n\\c 1\n\\v 20 a\n\\c 2\n\\v 27 b\n\\c 3\n\\v 5 c\n\\c 4\n\\v 21 d\n"
        let english = "\\id JOL\n\\c 1\n\\v 20 a\n\\c 2\n\\v 32 b\n\\c 3\n\\v 21 c\n"
        #expect(try scheme(hebrew) == "org")
        #expect(try scheme(english) == "eng")
    }

    // MARK: - Helpers

    private func read(_ usfm: String, isSeptuagint: Bool = false) throws -> LampImportedTranslation {
        try LampTranslationImporter(isSeptuagint: isSeptuagint)
            .read(data: Data(usfm.utf8), filename: "test.usfm")
    }

    private func readXML(_ xml: String) throws -> LampImportedTranslation {
        try LampTranslationImporter().read(data: Data(xml.utf8), filename: "test.xml")
    }

    private func verse(_ imported: LampImportedTranslation, _ reference: Int) -> ImportedVerse? {
        imported.books.first { $0.number == reference / 1_000_000 }?
            .chapters.first { $0.number == reference / 1_000 % 1_000 }?
            .verses.first { $0.number == reference % 1_000 }
    }

    private func headings(_ imported: LampImportedTranslation, book: Int, chapter: Int) -> [ImportedHeading] {
        imported.books.first { $0.number == book }?.chapters.first { $0.number == chapter }?.headings ?? []
    }

    private func spans(_ verse: ImportedVerse, _ kind: String) -> [String] {
        // A verse's offsets count code points.
        let scalars = Array(verse.text.unicodeScalars)
        return verse.annotations.filter { $0.kind == kind }
            .map { String(String.UnicodeScalarView(scalars[$0.start..<$0.end])) }
    }
}
