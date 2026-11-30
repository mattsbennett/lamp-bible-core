import Foundation
@testable import LampModuleKit

/// Every source `LampTranslationImportTests` and `SwordModuleTests` read,
/// copied here so `TranslationCompiledShapeTests` can hold what each compiles
/// to. They are copies, not shared, so a test that changes its own source
/// does not move a pin with it.
enum TranslationShapeFixtures {
    struct Fixture {
        let name: String
        let read: () throws -> LampImportedTranslation
    }

    static func usfm(_ name: String, septuagint: Bool = false, _ source: String) -> Fixture {
        Fixture(name: name) {
            try LampTranslationImporter(isSeptuagint: septuagint).read(data: Data(source.utf8), filename: "test.usfm")
        }
    }

    static func xml(_ name: String, _ source: String) -> Fixture {
        Fixture(name: name) {
            try LampTranslationImporter().read(data: Data(source.utf8), filename: "test.xml")
        }
    }

    static func sword(
        _ name: String,
        conf: String,
        verses: [(Int, Int, Int, String)] = [],
        latin1Verses: [(Int, Int, Int, String)]? = nil,
        driver: SwordFixture.Driver = .zText,
        cipherKey: String? = nil,
        unlockKey: String? = nil,
        readingConfAlone: Bool = false,
        zipped: Bool = false
    ) -> Fixture {
        Fixture(name: name) {
            let module = try latin1Verses.map {
                try SwordFixture(conf: conf, latin1Verses: $0, driver: driver, cipherKey: cipherKey)
            } ?? SwordFixture(conf: conf, verses: verses, driver: driver, cipherKey: cipherKey)
            defer { module.remove() }
            if readingConfAlone {
                return try LampTranslationImporter().read(module.root.appendingPathComponent("mods.d/test.conf"))
            }
            if zipped {
                let files = try FileManager.default.subpathsOfDirectory(atPath: module.root.path)
                    .sorted()
                    .compactMap { path -> (String, Data, Bool)? in
                        var isDirectory: ObjCBool = false
                        let url = module.root.appendingPathComponent(path)
                        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                              !isDirectory.boolValue else { return nil }
                        return ("Zipped/\(path)", try Data(contentsOf: url), true)
                    }
                return try LampTranslationImporter().read(data: makeZip(files), filename: "Zipped.zip")
            }
            return try LampTranslationImporter().read(module.root, unlockKey: unlockKey)
        }
    }

    static let all: [Fixture] = usfmFixtures + containerFixtures + xmlFixtures + swordFixtures

    // MARK: USFM

    static let usfmFixtures: [Fixture] = [
        usfm("usfm-headings-paragraphs-spans", #"""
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
            """#),
        usfm("usfm-poetry", #"""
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
            """#),
        usfm("usfm-psalm-title-in-first-verse", #"""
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
            """#),
        usfm("usfm-superscription-and-subscription", #"""
            \id ZEC
            \c 12
            \d \v 1 This is the burden of the word of the LORD concerning Israel.
            \p Thus declares the LORD, who stretches out the heavens.
            \id HAB
            \c 3
            \q1 \v 19 He makes me walk upon the heights!
            \d For the choirmaster. With stringed instruments.
            """#),
        usfm("usfm-descriptive-title-between-verses", #"""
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
            """#),
        usfm("usfm-descriptive-line-among-parts", #"""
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
            """#),
        usfm("usfm-closing-line", #"""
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
            """#),
        usfm("usfm-note-words-after-a-verse-number", #"""
            \id MAT
            \c 17
            \p
            \v 20 It will move.\f + \fr 17:20 \ft BYZ and TR include \fqa \fv 21\fv*But this kind does not go out\fqa*, they say.\f*
            \v 22 He said, “He was numbered with the transgressors.”\f + \fr 17:22 \fq transgressors.”\ft See Isaiah 53:12\f*
            """#),
        usfm("usfm-note-words-inside-their-marker", #"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning, God\f + \fr 1:1 \ft The Hebrew word rendered “God” is “\+wh אֱלֹהִ֑ים\+wh*” (Elohim).\f* created.
            \v 2 The earth was formless.\f + \fr 1:2 \fq formless.”\ft \+it See\+it* Jeremiah 4:23\f*
            \v 3 God said.\f + \ft The word “\fq God\ft ” means deity. Literally (\fqa mighty one\fqa*).\f*
            \v 4 Gott.\f + \fq „Gott“\ft bedeutet Gottheit.\f*
            """#),
        usfm("usfm-words-of-christ", #"""
            \id MRK
            \c 1
            \p
            \v 14 Jesus came into Galilee, saying, \wj
            \v 15 “The time is fulfilled\wj*\f + \fr 1:15 \ft Or completed\f* \wj and the kingdom is at hand.”\wj*
            \v 16 He saw Simon and Andrew \f + \ft The brothers\f* .
            \v 17 \wj Come after me,
            \v 18 and I will make you fishers of men.\wj*
            """#),
        usfm("usfm-note-references", #"""
            \id GEN
            \c 1
            \p
            \v 3 And God said, “Let there be light,”\f + \fr 1:3 \ft Cited in \ref 2 Corinthians 4:6|2CO 4:6\ref*\f* and there was light.
            \v 4 God saw the light.\f + \fr 1:4 \ft See \ref Psalm 104:2|PSA 104:2\ref*, and \xt John 1:5|JHN 1:5\xt*.\f*
            """#),
        usfm("usfm-heading-inside-a-verse", #"""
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
            """#),
        usfm("usfm-bridges-repeats-omissions", #"""
            \id ROM
            \c 16
            \p
            \v 24 \f + \ft Some manuscripts add a verse.\f*
            \p
            \v 25-27 Now to him who is able to establish you.
            \c 1
            \v 1 Paul, a servant.
            \v 1 Paul again.
            """#),
        usfm("usfm-books-outside-the-sixty-six", #"""
            \id FRT
            \p Preface
            \id TOB
            \c 1
            \v 1 Tobit.
            \id JUD
            \c 1
            \v 1 Jude, a servant of Jesus Christ.
            """#),
        usfm("usfm-septuagint-esther-daniel", septuagint: true, #"""
            \id ESG Esther
            \c 1
            \v 1 In the second year of the reign of Artaxerxes the great.
            \id DAG Daniel
            \c 3
            \v 24 And they walked in the midst of the fire.
            """#),
        usfm("usfm-greek-esther-elsewhere", #"""
            \id ESG
            \c 1
            \v 1 Greek Esther.
            \id JUD
            \c 1
            \v 1 Jude, a servant of Jesus Christ.
            """#),
        usfm("usfm-both-esthers-greek-first", "\\id ESG\n\\c 1\n\\v 1 Esther, as ESG.\n\\id EST\n\\c 1\n\\v 1 Esther, as EST.\n"),
        usfm("usfm-both-esthers-greek-second", "\\id EST\n\\c 1\n\\v 1 Esther, as EST.\n\\id ESG\n\\c 1\n\\v 1 Esther, as ESG.\n"),
        usfm("usfm-attribute-milestones", #"""
            \id MRK
            \c 7
            \s1 What Defiles a Man
            \vid|MRK 7:9\*
            \r (\ref Matthew 15:10–20|MAT 15:10-20\ref*)
            \vid|MRK 7:9\*
            \p \v 14 \w Once again|strong="G3825"\w* Jesus called the crowd to Him
            \p \vid|MRK 7:14\* and said, “All of you, listen.”
            """#),
        usfm("usfm-word-after-note-and-acrostic", #"""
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
            """#),
        usfm("usfm-unknown-markers", "\\id JHN\n\\c 1\n\\p\n\\v 1 In the \\zz beginning\\zz* was the Word.\n"),
        usfm("usfm-compiles", "\\id JHN\n\\c 3\n\\p\n\\v 16 \\wj For God so loved the world.\\wj*\n"),
        usfm("usfm-joel-hebrew", "\\id JOL\n\\c 1\n\\v 20 a\n\\c 2\n\\v 27 b\n\\c 3\n\\v 5 c\n\\c 4\n\\v 21 d\n"),
        usfm("usfm-joel-english", "\\id JOL\n\\c 1\n\\v 20 a\n\\c 2\n\\v 32 b\n\\c 3\n\\v 21 c\n"),
    ]

    // MARK: Zips and folders

    static let containerFixtures: [Fixture] = [
        Fixture(name: "usfm-zip") {
            let archive = makeZip([
                ("bible/01-GEN.usfm", Data("\\id GEN\n\\c 1\n\\v 1 In the beginning.\n".utf8), false),
                ("bible/02-EXO.SFM", Data("\\id EXO\n\\c 1\n\\v 1 Now these are the names.\n".utf8), true),
                ("__MACOSX/bible/._01-GEN.usfm", Data("\\id LEV\n\\c 1\n\\v 1 Not a book.\n".utf8), false),
            ])
            return try LampTranslationImporter().read(data: archive, filename: "bible.zip")
        },
        Fixture(name: "usfm-folder") {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-shape-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            try Data("\\id MAT\n\\c 1\n\\v 1 The book of the generation.\n".utf8)
                .write(to: folder.appendingPathComponent("40-MAT.usfm"))
            try Data("\\id MRK\n\\c 1\n\\v 1 The beginning of the gospel.\n".utf8)
                .write(to: folder.appendingPathComponent("41-MRK.usfm"))
            try Data("Read me".utf8).write(to: folder.appendingPathComponent("README.md"))
            return try LampTranslationImporter().read(folder)
        },
        Fixture(name: "osis-zip-a-book-per-file") {
            let archive = makeZip([
                ("Matt.xml", Data(#"<osis><osisText><div type="book" osisID="Matt"><chapter osisID="Matt.1"><verse osisID="Matt.1.1">The book of the generation.</verse></chapter></div></osisText></osis>"#.utf8), true),
                ("Mark.xml", Data(#"<osis><osisText><div type="book" osisID="Mark"><chapter osisID="Mark.1"><verse osisID="Mark.1.1">The beginning of the gospel.</verse></chapter></div></osisText></osis>"#.utf8), true),
            ])
            return try LampTranslationImporter().read(data: archive, filename: "nt.zip")
        },
    ]

    // MARK: OSIS, Zefania and plain XML

    static let xmlFixtures: [Fixture] = [
        xml("osis-milestones-header-markup", """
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
            """),
        xml("osis-apostolic-bible-polyglot", """
            <osis><osisText><div type="book" osisID="Gen"><chapter osisID="Gen.1">
            <verse osisID="Gen.1.2"><w lemma="strong:G01093">earth</w> <w lemma="strong:G1510.7.3">was</w> <w lemma="strong:G00517">unseen</w> and <w lemma="strong:G180.2">unready,</w> <w lemma="strong:G1510.2">is</w> <w lemma="strong:G*">Laban</w> <w lemma="strong:H1234a">x</w></verse>
            </chapter></div></osisText></osis>
            """),
        xml("osis-one-line-groups", """
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l level="1"><verse osisID="Ps.1.1">Blessed is the man.</verse></l></lg>
            <lg><l level="1"><verse osisID="Ps.1.2">But his delight is in the law.</verse></l></lg>
            </chapter></div></osisText></osis>
            """),
        xml("osis-stanzas", """
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l><verse sID="Ps.1.1" osisID="Ps.1.1"/>Blessed is the man</l><l>who walks not astray.<verse eID="Ps.1.1"/></l></lg>
            <lg><l><verse sID="Ps.1.2" osisID="Ps.1.2"/>But his delight is in the law.<verse eID="Ps.1.2"/></l></lg>
            </chapter></div></osisText></osis>
            """),
        xml("zefania", """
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
            """),
        xml("xml-bible-named", """
            <bible><b n="Genesis"><c n="1"><v n="1">In the beginning.</v></c></b><b n="Bel and the Dragon"><c n="1"><v n="1">Bel.</v></c></b></bible>
            """),
        xml("xml-bible-beblia", """
            <bible translation="Beblia Test"><testament name="New"><book number="43"><chapter number="3">
            <verse number="16">For God so loved the world.</verse></chapter></book></testament></bible>
            """),
    ]

    // MARK: SWORD

    static let swordFixtures: [Fixture] = [
        sword("sword-ztext-osis", conf: """
            [TestOSIS]
            DataPath=./modules/texts/ztext/testosis/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Lang=en
            Description=Test OSIS Bible
            DistributionLicense=Public Domain
            """, verses: [
                (1, 1, 1, #"<div type="x-p" sID="p1"/><w lemma="strong:H07225">In the beginning</w> <w lemma="strong:H0430">God</w> created."#),
                (1, 1, 2, #"<transChange type="added">he made</transChange><w lemma="strong:H853">the</w> stars also."#),
                (19, 3, 0, #"<title type="psalm" canonical="true">A Psalm of David.</title>"#),
                (19, 3, 1, "LORD, how are they increased that trouble me!"),
                (40, 5, 3, #"<q who="Jesus" marker="" sID="q1"/>Blessed are the poor in spirit:"#),
                (40, 5, 4, #"Blessed are they that mourn.<q who="Jesus" marker="" eID="q1"/>"#),
            ]),
        sword("sword-locked", conf: """
            [Locked]
            DataPath=./modules/texts/ztext/locked/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            CipherKey=
            UnlockURL=https://example.org/unlock
            Description=Locked Bible
            """, verses: [(43, 3, 16, "For God so loved the world.")], cipherKey: "Open-Sesame", unlockKey: " Open-Sesame "),
        sword("sword-locked-latin1", conf: """
            [LockedPlain]
            DataPath=./modules/texts/rawtext/lockedplain/
            ModDrv=RawText
            CipherKey=
            Description=Locked Plain
            """, latin1Verses: [
                (43, 1, 1, "Au commencement \u{E9}tait la Parole, et la Parole \u{E9}tait avec Dieu, et la Parole \u{E9}tait Dieu."),
                (43, 1, 2, "Elle \u{E9}tait au commencement avec Dieu."),
                (43, 1, 3, "Toutes choses ont \u{E9}t\u{E9} faites par elle, et rien de ce qui a \u{E9}t\u{E9} fait n'a \u{E9}t\u{E9} fait sans elle."),
            ], driver: .rawText, cipherKey: "Open-Sesame", unlockKey: "Open-Sesame"),
        sword("sword-rawtext-gbf", conf: """
            [TestGBF]
            DataPath=./modules/texts/rawtext/testgbf/
            ModDrv=RawText
            SourceType=GBF
            Encoding=UTF-8
            """, verses: [
                (1, 1, 1, "In the beginning<WH7225> God<WH430> created<WH1254><WTH8804> the heaven.<CM>"),
                (1, 1, 2, "And the earth was without form."),
                (40, 5, 3, "<FR>Blessed <FI>are<Fi> the poor in spirit<Fr><RF>Or humble<Rf>:"),
            ], driver: .rawText),
        sword("sword-ztext4-thml", conf: """
            [TestThML]
            DataPath=./modules/texts/ztext/testthml/
            ModDrv=zText4
            SourceType=ThML
            Encoding=UTF-8
            """, verses: [
                (40, 11, 28, #"<font color="red">Come unto me</font><note>Or to me</note>, <i>all</i> ye<sync type="Strongs" value="G3956"/> that labour &amp; are heavy laden.<br/>"#),
            ], driver: .zText4),
        sword("sword-rawtext4-latin1", conf: """
            [TestPlain]
            DataPath=./modules/texts/rawtext/testplain/
            ModDrv=RawText4
            """, latin1Verses: [(43, 1, 1, "Au commencement \u{E9}tait la Parole.")], driver: .rawText4),
        sword("sword-conf-alone", conf: "[First]\nDataPath=./modules/texts/ztext/first/\nModDrv=zText",
              verses: [(1, 1, 1, "In the beginning.")], readingConfAlone: true),
        sword("sword-zipped", conf: "[Zipped]\nDataPath=./modules/texts/ztext/zipped/\nModDrv=zText",
              verses: [(66, 22, 21, "The grace of our Lord be with you all.")], zipped: true),
    ]
}
