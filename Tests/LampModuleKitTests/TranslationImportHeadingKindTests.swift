import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// The kind the import gives each heading, from the markup that made it
/// (`LampHeadingKind`). Everything else about a heading — where it goes,
/// its level, its text — is as it was before kinds.
struct TranslationImportHeadingKindTests {
    // MARK: USFM

    @Test func usfmSectionHeadingsAreSections() throws {
        let imported = try usfm(#"""
            \id GEN
            \c 1
            \s1 The Creation
            \s2 The First Day
            \p
            \v 1 In the beginning.
            """#)
        #expect(headings(imported, 1, 1) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "The Creation", kind: .section),
            ImportedHeading(beforeVerse: 1, level: 2, text: "The First Day", kind: .section),
        ])
    }

    /// `\ms` and a `\mt` inside a chapter divide the book; a `\mt` before
    /// the first chapter is the book's own title and is dropped, as before.
    @Test func usfmMajorSectionsAndTitlesInsideAChapterAreDivisions() throws {
        let imported = try usfm(#"""
            \id PSA
            \mt1 Psalms
            \c 1
            \ms1 BOOK I
            \ms2 Psalms 1–41
            \s1 The Two Ways
            \q1 \v 1 Blessed is the man.
            \c 42
            \mt2 BOOK II
            \q1 \v 1 As the deer pants.
            """#)
        #expect(headings(imported, 19, 1) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK I", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 2, text: "Psalms 1–41", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 1, text: "The Two Ways", kind: .section),
        ])
        #expect(headings(imported, 19, 42) == [ImportedHeading(beforeVerse: 1, level: 2, text: "BOOK II", kind: .division)])
    }

    /// `\d` set as a heading is a superscription: over its verse, split off
    /// the verse it opens, or cut off the verse before when a verse follows.
    /// A `\d` kept as verse text — the title that is all its verse holds, or
    /// a subscription — stays verse text, with no heading.
    @Test func usfmDescriptiveTitlesSetAsHeadingsAreSuperscriptions() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 3
            \d A Psalm of David.
            \q1 \v 1 LORD, how many are my foes!
            \c 4
            \d \v 1 For the choirmaster.
            \q1 Answer me when I call.
            \c 5
            \d \v 1 To the choirmaster.
            \c 18
            \q1 \v 1 I love you, LORD.
            \d A song of deliverance.
            \q1 \v 2 The LORD is my rock.
            \id HAB
            \c 3
            \q1 \v 19 He makes me walk on the heights.
            \d For the choirmaster.
            """#)
        #expect(headings(imported, 19, 3) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription),
        ])
        #expect(headings(imported, 19, 4) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "For the choirmaster.", kind: .superscription),
        ])
        #expect(verse(imported, 19_004_001)?.text == "Answer me when I call.")
        #expect(headings(imported, 19, 5).isEmpty)
        #expect(verse(imported, 19_005_001)?.text == "To the choirmaster.")
        #expect(headings(imported, 19, 18) == [
            ImportedHeading(beforeVerse: 2, level: 2, text: "A song of deliverance.", kind: .superscription),
        ])
        #expect(verse(imported, 19_018_001)?.text == "I love you, LORD.")
        #expect(headings(imported, 35, 3).isEmpty)
        #expect(verse(imported, 35_003_019)?.text == "He makes me walk on the heights. For the choirmaster.")
    }

    /// A verse the source numbers 0 is verse text, as the source gives it,
    /// and stays verse 0: in the Psalms a title given as text, elsewhere
    /// whatever the source put there. It compiles and passes inspection.
    @Test func usfmAnExplicitVerseZeroStaysAVerse() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 3
            \s1 Deliver Me
            \v 0 A Psalm of David.
            \q1 \v 1 LORD, how many are my foes!
            \id GEN
            \c 1
            \v 0 The Creation
            \p \v 1 In the beginning.
            """#)
        #expect(verse(imported, 19_003_000)?.text == "A Psalm of David.")
        #expect(verse(imported, 1_001_000)?.text == "The Creation")
        #expect(verse(imported, 19_003_001)?.text == "LORD, how many are my foes!")
        // What comes before verse 0 still belongs to verse 1.
        #expect(headings(imported, 19, 3) == [ImportedHeading(beforeVerse: 1, level: 1, text: "Deliver Me", kind: .section)])
        #expect(headings(imported, 1, 1).isEmpty)
        let data = try imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        #expect(try ModuleJSONInspector().inspect(data).issues.isEmpty)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-verse-zero-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try imported.compile(into: folder, id: "TST", name: "Test", abbreviation: "TST")
        let database = folder.appendingPathComponent("translation.sqlite")
        try LampZlib.decompress(try Data(contentsOf: result.outputURL), to: database)
        let refs = try DatabaseQueue(path: database.path).read { db in
            try Int.fetchAll(db, sql: "SELECT ref FROM verses ORDER BY ref")
        }
        #expect(refs == [1_001_000, 1_001_001, 19_003_000, 19_003_001])
    }

    /// A verse 0 opened by `\d`, its title running on over several lines,
    /// keeps all of them: no title is split off a verse the source numbers.
    @Test func usfmAnExplicitVerseZeroKeepsAllItsText() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 3
            \d \v 0 A Psalm of David,
            \q1 when he fled from Absalom.
            \q1 \v 1 LORD, how many are my foes!
            """#)
        #expect(verse(imported, 19_003_000)?.text == "A Psalm of David, when he fled from Absalom.")
        #expect(headings(imported, 19, 3).isEmpty)
    }

    /// A stanza's letter written into the acrostic psalm's first verse
    /// (`\d \v 1 ALEPH`) is split off it as a heading and is an acrostic:
    /// one word with no small letter. A title split off there, as a
    /// Septuagint's "Alleluia.", stays a superscription.
    @Test func usfmASplitStanzaLetterInTheAcrosticPsalmIsAnAcrostic() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 119
            \d \v 1 ALEPH
            \q1 Blessed are those whose ways are blameless.
            \c 120
            \d \v 1 A Song of Ascents.
            \q1 In my distress.
            """#)
        #expect(headings(imported, 19, 119) == [ImportedHeading(beforeVerse: 1, level: 2, text: "ALEPH", kind: .acrostic)])
        #expect(verse(imported, 19_119_001)?.text == "Blessed are those whose ways are blameless.")
        #expect(headings(imported, 19, 120) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Song of Ascents.", kind: .superscription),
        ])
        let letter = try usfm(#"""
            \id PSA
            \c 118
            \d \v 1 א
            \q1 Blessed are the blameless in the way.
            """#, septuagint: true)
        #expect(headings(letter, 19, 118).map(\.kind) == [.acrostic])
    }

    /// In Psalm 119 every `\d` heading is a stanza's letter, as in the World
    /// English Bible, the first over verse 1 among them: the psalm has no
    /// title. A `\d` in the next psalm is a title.
    @Test func usfmPsalm119StanzaLettersAreAcrostics() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 119
            \d ALEPH
            \q1 \v 1 Blessed are those whose ways are blameless.
            \q1 \v 8 I will observe your statutes.
            \d BETH
            \q1 \v 9 How can a young man keep his way pure?
            \v 17
            \d GIMEL
            \q1 Do good to your servant.
            \c 120
            \q1 \v 1 In my distress.
            \v 2 Deliver my soul.
            \d Not a stanza
            \q1 \v 3 What will be given to you?
            """#)
        #expect(headings(imported, 19, 119) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "ALEPH", kind: .acrostic),
            ImportedHeading(beforeVerse: 9, level: 2, text: "BETH", kind: .acrostic),
            ImportedHeading(beforeVerse: 17, level: 2, text: "GIMEL", kind: .acrostic),
        ])
        #expect(headings(imported, 19, 120) == [
            ImportedHeading(beforeVerse: 3, level: 2, text: "Not a stanza", kind: .superscription),
        ])
    }

    /// A `\d` straight after a major section's heading, ended by a section
    /// heading, is that division's label, as the Berean Standard Bible's
    /// "Psalms 1–41" under "BOOK I": a division, in a row of its own. A `\d`
    /// after the division that runs on into its psalm, as the World English
    /// Bible's titles of Psalms 42, 73 and 90 do, is the psalm's title; so is
    /// one after a section heading.
    @Test func usfmADivisionsLabelIsADivision() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 1
            \ms BOOK I
            \d Psalms 1–41
            \s1 The Two Paths
            \q1 \v 1 Blessed is the man.
            \c 42
            \ms BOOK II
            \d Psalms 42–72
            \s1 As the Deer Pants
            \d For the choirmaster.
            \q1 \v 1 As the deer pants.
            \c 73
            \ms1 BOOK 3
            \d A Psalm by Asaph.
            \q1 \v 1 Surely God is good.
            \c 90
            \ms BOOK IV
            \q1 \v 1 Lord, you have been our dwelling place.
            \v 2
            \d After a verse began
            \s1 A Section
            \q1 Before the mountains were born.
            """#)
        #expect(headings(imported, 19, 1) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK I", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 2, text: "Psalms 1–41", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 1, text: "The Two Paths", kind: .section),
        ])
        #expect(headings(imported, 19, 42) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK II", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 2, text: "Psalms 42–72", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 1, text: "As the Deer Pants", kind: .section),
            ImportedHeading(beforeVerse: 1, level: 2, text: "For the choirmaster.", kind: .superscription),
        ])
        #expect(headings(imported, 19, 73) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK 3", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm by Asaph.", kind: .superscription),
        ])
        // A verse between the division and the line: no label.
        #expect(headings(imported, 19, 90) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK IV", kind: .division),
            ImportedHeading(beforeVerse: 2, level: 2, text: "After a verse began", kind: .superscription),
            ImportedHeading(beforeVerse: 2, level: 1, text: "A Section", kind: .section),
        ])
    }

    /// In a Septuagint's numbering the acrostic psalm is 118, and its 119
    /// is the Song of Ascents, whose `\d` is a title. A title written in the
    /// acrostic psalm's first verse, as Brenton's "Alleluia", is split off
    /// it and stays a superscription; its stanza letters are acrostics. Read
    /// without that numbering, 118 is any psalm.
    @Test func usfmSeptuagintPsalm118StanzaLettersAreAcrostics() throws {
        let source = #"""
            \id PSA
            \c 118
            \d \v 1 Alleluia.
            \q1 Blessed are the blameless in the way.
            \q1 \v 8 I will keep thine ordinances.
            \d BETH
            \q1 \v 9 Wherewith shall a young man direct his way?
            \c 119
            \d A Song of Degrees.
            \q1 \v 1 In mine affliction I cried to the Lord.
            """#
        let septuagint = try usfm(source, septuagint: true)
        #expect(headings(septuagint, 19, 118) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "Alleluia.", kind: .superscription),
            ImportedHeading(beforeVerse: 9, level: 2, text: "BETH", kind: .acrostic),
        ])
        #expect(headings(septuagint, 19, 119) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Song of Degrees.", kind: .superscription),
        ])
        let standard = try usfm(source)
        #expect(headings(standard, 19, 118).map(\.kind) == [.superscription, .superscription])
        #expect(headings(standard, 19, 119).map(\.kind) == [.acrostic])
    }

    /// `\d` outside the Psalms is no psalm's title: set as a heading, over
    /// its verse or cut off the verse before, it is a section.
    @Test func usfmDescriptiveTitlesOutsideThePsalmsAreSections() throws {
        let imported = try usfm(#"""
            \id ISA
            \c 38
            \v 8 The sun turned back.
            \d A writing of Hezekiah king of Judah.
            \q1 \v 9 when he had been sick.
            \id HAB
            \c 3
            \d A prayer of Habakkuk the prophet.
            \q1 \v 1 O LORD, I have heard.
            \id ZEC
            \c 12
            \d An Oracle
            \p \v 1 The burden of the word of the LORD.
            """#)
        #expect(headings(imported, 23, 38) == [
            ImportedHeading(beforeVerse: 9, level: 2, text: "A writing of Hezekiah king of Judah.", kind: .section),
        ])
        #expect(headings(imported, 35, 3) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A prayer of Habakkuk the prophet.", kind: .section),
        ])
        #expect(headings(imported, 38, 12) == [ImportedHeading(beforeVerse: 1, level: 2, text: "An Oracle", kind: .section)])
    }

    /// A speaker, over a verse or marked inside one.
    @Test func usfmSpeakersAreSpeakers() throws {
        let imported = try usfm(#"""
            \id SNG
            \c 1
            \sp She
            \q1 \v 2 Let him kiss me.
            \v 3 Your oils are fragrant.
            \sp Friends
            \q1 We will rejoice in you.
            \q1 \v 4 Draw me after you.
            """#)
        #expect(headings(imported, 22, 1) == [
            ImportedHeading(beforeVerse: 2, level: 2, text: "She", kind: .speaker),
            ImportedHeading(beforeVerse: 4, level: 2, text: "Friends", kind: .speaker),
        ])
    }

    /// An acrostic letter given in two lines is one heading, an acrostic.
    @Test func usfmAcrosticLettersAreAcrostics() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 119
            \qa א
            \qa ALEPH
            \q1 \v 1 Blessed are those whose way is blameless.
            """#)
        #expect(headings(imported, 19, 119) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "א ALEPH", kind: .acrostic),
        ])
    }

    /// Reference lines under a heading (`\mr`, `\r`, `\sr`) are dropped, as
    /// before, and leave the heading above them its kind.
    @Test func usfmReferenceLinesStayDropped() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 1
            \ms1 BOOK I
            \mr (Psalms 1–41)
            \s1 The Two Ways
            \r (Jeremiah 17:5–8)
            \sr 1–6
            \q1 \v 1 Blessed is the man.
            """#)
        #expect(headings(imported, 19, 1) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK I", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 1, text: "The Two Ways", kind: .section),
        ])
        #expect(verse(imported, 19_001_001)?.text == "Blessed is the man.")
    }

    // MARK: OSIS

    /// A psalm title, by its type or, in the Psalms, given as part of the
    /// text, `canonical="true"`. A canonical title outside the Psalms is a section.
    @Test func osisPsalmTitlesAreSuperscriptions() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.3"><title type="psalm" canonical="true">A Psalm of David.</title><verse osisID="Ps.3.1">LORD, how many.</verse></chapter>
            <chapter osisID="Ps.4"><title canonical="true">To the choirmaster.</title><verse osisID="Ps.4.1">Answer me.</verse></chapter>
            </div>
            <div type="book" osisID="Hab">
            <chapter osisID="Hab.3"><title canonical="true">A prayer of Habakkuk.</title><verse osisID="Hab.3.1">O LORD.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 19, 3) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription),
        ])
        #expect(headings(imported, 19, 4) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "To the choirmaster.", kind: .superscription),
        ])
        #expect(headings(imported, 35, 3) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "A prayer of Habakkuk.", kind: .section),
        ])
    }

    /// A verse the source numbers 0 is verse text and stays verse 0.
    @Test func osisAnExplicitVerseZeroStaysAVerse() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.3"><verse osisID="Ps.3.0">A Psalm of David.</verse><verse osisID="Ps.3.1">LORD, how many.</verse></chapter>
            </div>
            <div type="book" osisID="Gen">
            <chapter osisID="Gen.1"><verse osisID="Gen.1.0">The Creation</verse><verse osisID="Gen.1.1">In the beginning.</verse></chapter>
            </div>
            """#)
        #expect(verse(imported, 19_003_000)?.text == "A Psalm of David.")
        #expect(verse(imported, 1_001_000)?.text == "The Creation")
        #expect(headings(imported, 19, 3).isEmpty)
        #expect(headings(imported, 1, 1).isEmpty)
    }

    /// A verse 0 of several lines keeps all of them.
    @Test func osisAnExplicitVerseZeroKeepsAllItsText() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.3"><verse osisID="Ps.3.0"><lg><l>A Psalm of David,</l><l>when he fled from Absalom.</l></lg></verse><verse osisID="Ps.3.1">LORD, how many.</verse></chapter>
            </div>
            """#)
        #expect(verse(imported, 19_003_000)?.text == "A Psalm of David, when he fled from Absalom.")
        #expect(headings(imported, 19, 3).isEmpty)
    }

    /// A running head is no title shown: skipped, it leaves the major
    /// section's own title still to come.
    @Test func osisARunningHeadLeavesTheDivisionsTitleToCome() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter sID="Ps.42" osisID="Ps.42"/>
            <div type="majorSection" sID="m2"/><title type="runningHead">Psalms</title><title>BOOK II</title>
            <verse sID="Ps.42.1" osisID="Ps.42.1"/>As the deer pants.<verse eID="Ps.42.1"/>
            <div type="majorSection" eID="m2"/>
            <chapter eID="Ps.42"/>
            </div>
            """#)
        #expect(headings(imported, 19, 42) == [ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK II", kind: .division)])
    }

    /// An empty title, or one of spaces alone, shows nothing: it leaves the
    /// major section's own title still to come.
    @Test func osisAnEmptyTitleLeavesTheDivisionsTitleToCome() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter sID="Ps.42" osisID="Ps.42"/>
            <div type="majorSection" sID="m2"/><title/><title> </title><title>BOOK II</title>
            <verse sID="Ps.42.1" osisID="Ps.42.1"/>As the deer pants.<verse eID="Ps.42.1"/>
            <div type="majorSection" eID="m2"/>
            <chapter eID="Ps.42"/>
            </div>
            """#)
        #expect(headings(imported, 19, 42) == [ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK II", kind: .division)])
    }

    /// Which kind an OSIS title is, highest first: `type="acrostic"`; a
    /// psalm title, by `type="psalm"` or by `canonical`; the first title in
    /// a major section; and else a section. A subtitle's type is no tier.
    @Test func osisTitleKindsTakeTheirPrecedence() throws {
        func kind(_ type: String?, _ canonical: String?, division: Bool) -> LampHeadingKind {
            XMLTranslationReader.osisTitleKind(type: type, canonical: canonical, opensDivision: division)
        }
        #expect(kind("acrostic", "true", division: true) == .acrostic)
        #expect(kind("psalm", nil, division: true) == .superscription)
        #expect(kind(nil, "1", division: true) == .superscription)
        #expect(kind("sub", "true", division: false) == .superscription)
        #expect(kind("sub", nil, division: true) == .division)
        #expect(kind(nil, "false", division: true) == .division)
        #expect(kind("sub", nil, division: false) == .section)
        #expect(kind(nil, nil, division: false) == .section)

        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.2"><div type="majorSection"><title canonical="true">A Psalm of David.</title><verse osisID="Ps.2.1">Why do the nations rage?</verse></div></chapter>
            <chapter osisID="Ps.3"><title type="sub" canonical="true">Of David.</title><verse osisID="Ps.3.1">LORD.</verse></chapter>
            <chapter osisID="Ps.5"><div type="majorSection"><title type="acrostic" canonical="true">ALEPH</title><verse osisID="Ps.5.1">Give ear.</verse></div></chapter>
            <chapter osisID="Ps.6"><div type="majorSection"><title type="sub">BOOK</title><verse osisID="Ps.6.1">O LORD.</verse></div></chapter>
            </div>
            """#)
        #expect(headings(imported, 19, 2).map(\.kind) == [.superscription])
        #expect(headings(imported, 19, 3).map(\.kind) == [.superscription])
        #expect(headings(imported, 19, 5).map(\.kind) == [.acrostic])
        #expect(headings(imported, 19, 6).map(\.kind) == [.division])
    }

    /// A psalm title outside the Psalms, as Habakkuk's prayer may be
    /// marked, is a section.
    @Test func osisPsalmTitlesOutsideThePsalmsAreSections() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Hab">
            <chapter osisID="Hab.3"><title type="psalm" canonical="true">A prayer of Habakkuk.</title><verse osisID="Hab.3.1">O LORD.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 35, 3) == [ImportedHeading(beforeVerse: 1, level: 2, text: "A prayer of Habakkuk.", kind: .section)])
    }

    /// OSIS's `canonical` is an XML Schema boolean: `true` or `1` says the
    /// title is the text's own, `false` or `0` that it is not.
    @Test func osisCanonicalIsABoolean() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.3"><title canonical="1">A Psalm of David.</title><verse osisID="Ps.3.1">LORD.</verse></chapter>
            <chapter osisID="Ps.4"><title canonical="true">To the choirmaster.</title><verse osisID="Ps.4.1">Answer me.</verse></chapter>
            <chapter osisID="Ps.5"><title canonical="0">Editors' heading</title><verse osisID="Ps.5.1">Give ear.</verse></chapter>
            <chapter osisID="Ps.6"><title canonical="false">Another heading</title><verse osisID="Ps.6.1">O LORD.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 19, 3).map(\.kind) == [.superscription])
        #expect(headings(imported, 19, 4).map(\.kind) == [.superscription])
        #expect(headings(imported, 19, 5).map(\.kind) == [.section])
        #expect(headings(imported, 19, 6).map(\.kind) == [.section])
    }

    /// A major section with no title of its own, ended as a container or by
    /// its milestone's end, leaves the next title a section's.
    @Test func osisAMajorSectionsTitleIsAwaitedOnlyUntilItEnds() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.1"><div type="majorSection"></div><title>After a container</title><verse osisID="Ps.1.1">Blessed.</verse></chapter>
            <chapter osisID="Ps.2"><div type="majorSection" sID="m2"/><div type="majorSection" eID="m2"/><title>After a milestone</title><verse osisID="Ps.2.1">Why.</verse></chapter>
            <chapter osisID="Ps.3"><div type="majorSection" sID="m3"/><div type="majorSection" eID="other"/><title>BOOK III</title><verse osisID="Ps.3.1">LORD.</verse><div type="majorSection" eID="m3"/></chapter>
            <chapter osisID="Ps.4"><div type="majorSection"><div type="x-empty"></div></div><title>After nested</title><verse osisID="Ps.4.1">Answer me.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 19, 1) == [ImportedHeading(beforeVerse: 1, level: 1, text: "After a container", kind: .section)])
        #expect(headings(imported, 19, 2) == [ImportedHeading(beforeVerse: 1, level: 1, text: "After a milestone", kind: .section)])
        // Another division's end leaves the open one's title still to come.
        #expect(headings(imported, 19, 3) == [ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK III", kind: .division)])
        #expect(headings(imported, 19, 4) == [ImportedHeading(beforeVerse: 1, level: 1, text: "After nested", kind: .section)])
    }

    @Test func osisAcrosticTitlesAreAcrostics() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.119"><title type="acrostic">ALEPH</title><verse osisID="Ps.119.1">Blessed.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 19, 119) == [ImportedHeading(beforeVerse: 1, level: 2, text: "ALEPH", kind: .acrostic)])
    }

    @Test func osisSpeakersAreSpeakers() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Song">
            <chapter osisID="Song.1"><speaker>She</speaker><verse osisID="Song.1.2">Let him kiss me.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 22, 1) == [ImportedHeading(beforeVerse: 2, level: 2, text: "She", kind: .speaker)])
    }

    /// A major section's own title, as a container or a milestone, is a
    /// division's; a title after it, in a section within it, or after a
    /// verse or a chapter's start, is a section's, as is a section's title
    /// in a major section that has none.
    @Test func osisMajorSectionTitlesAreDivisions() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Ps">
            <chapter osisID="Ps.1">
            <div type="majorSection"><title>BOOK I</title>
            <div type="section"><title>The Two Ways</title>
            <verse osisID="Ps.1.1">Blessed is the man.</verse>
            <title>Later</title>
            <verse osisID="Ps.1.2">But his delight.</verse>
            </div></div>
            </chapter>
            <chapter sID="Ps.42" osisID="Ps.42"/>
            <div type="majorSection" sID="ms2"/><title>BOOK II</title><title>As the Deer</title>
            <verse sID="Ps.42.1" osisID="Ps.42.1"/>As the deer pants.<verse eID="Ps.42.1"/>
            <chapter eID="Ps.42"/>
            <chapter sID="Ps.43" osisID="Ps.43"/>
            <div type="majorSection" sID="ms3"/><verse sID="Ps.43.1" osisID="Ps.43.1"/>Vindicate me.<verse eID="Ps.43.1"/>
            <title>After a verse</title>
            <verse sID="Ps.43.2" osisID="Ps.43.2"/>For you are God.<verse eID="Ps.43.2"/>
            <chapter eID="Ps.43"/>
            <div type="majorSection" sID="ms4"/>
            <chapter sID="Ps.44" osisID="Ps.44"/><title>After a chapter</title>
            <verse sID="Ps.44.1" osisID="Ps.44.1"/>O God, we have heard.<verse eID="Ps.44.1"/>
            <chapter eID="Ps.44"/>
            <chapter sID="Ps.45" osisID="Ps.45"/>
            <div type="majorSection" sID="ms5"/><div type="section" sID="s5"/><title>A section's own</title>
            <verse sID="Ps.45.1" osisID="Ps.45.1"/>My heart overflows.<verse eID="Ps.45.1"/>
            <div type="section" eID="s5"/>
            <chapter eID="Ps.45"/>
            <div type="majorSection" eID="ms2"/><div type="majorSection" eID="ms3"/><div type="majorSection" eID="ms4"/>
            <div type="majorSection" eID="ms5"/>
            </div>
            """#)
        #expect(headings(imported, 19, 1) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK I", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 1, text: "The Two Ways", kind: .section),
            ImportedHeading(beforeVerse: 2, level: 1, text: "Later", kind: .section),
        ])
        #expect(headings(imported, 19, 42) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "BOOK II", kind: .division),
            ImportedHeading(beforeVerse: 1, level: 1, text: "As the Deer", kind: .section),
        ])
        #expect(headings(imported, 19, 43) == [
            ImportedHeading(beforeVerse: 2, level: 1, text: "After a verse", kind: .section),
        ])
        #expect(headings(imported, 19, 44) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "After a chapter", kind: .section),
        ])
        #expect(headings(imported, 19, 45) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "A section's own", kind: .section),
        ])
    }

    /// Titles of no type, at any level, and subtitles are sections.
    @Test func osisOtherTitlesAreSections() throws {
        let imported = try osis(#"""
            <div type="book" osisID="Matt">
            <chapter osisID="Matt.5"><title>The Sermon on the Mount</title><title level="2">The Beatitudes</title><title type="sub">Blessings</title><verse osisID="Matt.5.1">And seeing the multitudes.</verse></chapter>
            </div>
            """#)
        #expect(headings(imported, 40, 5) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "The Sermon on the Mount", kind: .section),
            ImportedHeading(beforeVerse: 1, level: 2, text: "The Beatitudes", kind: .section),
            ImportedHeading(beforeVerse: 1, level: 2, text: "Blessings", kind: .section),
        ])
    }

    // MARK: SWORD

    @Test func swordGBFTitlesAreSections() throws {
        let module = try SwordFixture(conf: """
            [TestGBFTitles]
            DataPath=./modules/texts/rawtext/testgbftitles/
            ModDrv=RawText
            SourceType=GBF
            Encoding=UTF-8
            """, verses: [
                (40, 5, 1, "<TS>The Beatitudes<Ts>And seeing the multitudes."),
            ], driver: .rawText)
        defer { module.remove() }
        let imported = try LampTranslationImporter().read(module.root)
        #expect(headings(imported, 40, 5) == [ImportedHeading(beforeVerse: 1, level: 1, text: "The Beatitudes", kind: .section)])
    }

    /// SWORD keeps every chapter's heading in its verse 0. Outside the Psalms
    /// that text is a section; in the Psalms, words the slot holds as text
    /// are the psalm's title, and a title the markup tags keeps its tag's
    /// kind, as GBF's `TS` a section.
    @Test func swordVerseZeroHeadingsAreSuperscriptionsOnlyInThePsalms() throws {
        let module = try SwordFixture(conf: """
            [TestGBFSlots]
            DataPath=./modules/texts/rawtext/testgbfslots/
            ModDrv=RawText
            SourceType=GBF
            Encoding=UTF-8
            """, verses: [
                (1, 1, 0, "The Creation"),
                (1, 1, 1, "In the beginning."),
                (19, 3, 0, "A Psalm of David."),
                (19, 3, 1, "LORD, how many."),
                (19, 4, 0, "<TS>Answer When I Call<Ts>"),
                (19, 4, 1, "Answer me."),
            ], driver: .rawText)
        defer { module.remove() }
        let imported = try LampTranslationImporter().read(module.root)
        #expect(headings(imported, 1, 1) == [ImportedHeading(beforeVerse: 1, level: 2, text: "The Creation", kind: .section)])
        #expect(headings(imported, 19, 3) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription),
        ])
        #expect(headings(imported, 19, 4) == [
            ImportedHeading(beforeVerse: 1, level: 1, text: "Answer When I Call", kind: .section),
        ])
        #expect(verse(imported, 1_001_000) == nil)
        #expect(verse(imported, 19_003_000) == nil)
    }

    /// An OSIS module's verse-0 slots are its chapters' heading entries too,
    /// though each reaches the reader as a verse numbered 0: never a verse.
    @Test func swordOSISVerseZeroSlotsAreHeadings() throws {
        let module = try SwordFixture(conf: """
            [TestOSISSlots]
            DataPath=./modules/texts/ztext/testosisslots/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            """, verses: [
                (1, 1, 0, "The Creation"),
                (1, 1, 1, "In the beginning."),
                (19, 3, 0, "A Psalm of David."),
                (19, 3, 1, "LORD, how many."),
            ])
        defer { module.remove() }
        let imported = try LampTranslationImporter().read(module.root)
        #expect(headings(imported, 1, 1) == [ImportedHeading(beforeVerse: 1, level: 2, text: "The Creation", kind: .section)])
        #expect(headings(imported, 19, 3) == [
            ImportedHeading(beforeVerse: 1, level: 2, text: "A Psalm of David.", kind: .superscription),
        ])
        #expect(verse(imported, 1_001_000) == nil)
        #expect(verse(imported, 19_003_000) == nil)
    }

    // MARK: What the import writes

    /// The module JSON names a kind only beside a heading that is no
    /// section, the compiler stores it, and the inspection passes it.
    @Test func theImportWritesAKindOnlyForAHeadingThatIsNoSection() throws {
        let imported = try usfm(#"""
            \id PSA
            \c 107
            \ms1 BOOK V
            \s1 The Law of the LORD
            \d A song.
            \qa א ALEPH
            \sp The Psalmist
            \q1 \v 1 Blessed are those whose way is blameless.
            """#)
        let json = try JSONSerialization.jsonObject(
            with: imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        ) as? [String: Any]
        let books = try #require(json?["books"] as? [[String: Any]])
        let chapters = try #require(books.first?["chapters"] as? [[String: Any]])
        let written = try #require(chapters.first?["headings"] as? [[String: Any]])
        #expect(written.map { $0["kind"] as? String ?? "-" } == ["division", "-", "superscription", "acrostic", "speaker"])
        #expect(written[1].keys.sorted() == ["beforeVerse", "level", "text"])
        #expect(try ModuleJSONInspector()
            .inspect(imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")).issues.isEmpty)

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-import-kinds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try imported.compile(into: folder, id: "TST", name: "Test", abbreviation: "TST")
        let database = folder.appendingPathComponent("translation.sqlite")
        try LampZlib.decompress(try Data(contentsOf: result.outputURL), to: database)
        let kinds = try DatabaseQueue(path: database.path).read { db in
            try Row.fetchAll(db, sql: "SELECT kind FROM headings ORDER BY id").map { row -> String in
                let kind: String? = row["kind"]
                return kind ?? "∅"
            }
        }
        #expect(kinds == ["division", "∅", "superscription", "acrostic", "speaker"])
    }

    // MARK: Helpers

    private func usfm(_ text: String, septuagint: Bool = false) throws -> LampImportedTranslation {
        try LampTranslationImporter(isSeptuagint: septuagint).read(data: Data(text.utf8), filename: "test.usfm")
    }

    private func osis(_ body: String) throws -> LampImportedTranslation {
        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <osis xmlns="http://www.bibletechnologies.net/2003/OSIS/namespace">
            <osisText osisIDWork="Test" xml:lang="en">
            """ + body + """
            </osisText>
            </osis>
            """
        return try LampTranslationImporter().read(data: Data(xml.utf8), filename: "test.xml")
    }

    private func headings(_ imported: LampImportedTranslation, _ book: Int, _ chapter: Int) -> [ImportedHeading] {
        imported.books.first { $0.number == book }?.chapters.first { $0.number == chapter }?.headings ?? []
    }

    private func verse(_ imported: LampImportedTranslation, _ reference: Int) -> ImportedVerse? {
        imported.books.first { $0.number == reference / 1_000_000 }?
            .chapters.first { $0.number == reference / 1_000 % 1_000 }?
            .verses.first { $0.number == reference % 1_000 }
    }
}
