import Foundation
import Testing
@testable import LampModuleKit

/// A verse's poetry lines, as the collector reads them from a source.
///
/// A `\q` inside a verse broke the line in the text, but the verse kept one
/// indent for the whole of it, and the line was lost. Each line now starts
/// where its first word lands, in code points; the verse's own `indent` and
/// `stanzaBreak` are what they were.
struct TranslationPoetryLinesTests {
    // MARK: Lines inside a verse

    @Test func apoetryLineInsideAVerseStartsWhereItsFirstWordLands() throws {
        let verse = try only(#"""
            \id PSA
            \c 3
            \q1
            \v 1 LORD, how are they increased that trouble me!
            \q2 many are they that rise up against me.
            """#)
        #expect(verse.text == "LORD, how are they increased that trouble me! many are they that rise up against me.")
        #expect(verse.poetryIndent == 1)
        #expect(verse.lines == [line(0, 1), line(46, 2)])
        #expect(drawn(verse) == ["LORD, how are they increased that trouble me!", "many are they that rise up against me."])
    }

    /// A verse of one line says nothing more than its `indent`, so it has no
    /// lines, and is written as it always was.
    @Test func averseOfOneLineHasNoLines() throws {
        let verse = try only(#"""
            \id PSA
            \c 3
            \q1
            \v 1 Hear me when I call.
            """#)
        #expect(verse.poetryIndent == 1)
        #expect(verse.lines.isEmpty)
    }

    /// Prose and then poetry in one verse: the poetry's first line is above
    /// 0, and the words before it carry on the paragraph. The verse gains a
    /// poetry object it had none of (0090's edge).
    @Test func averseWhosePoetryStartsInsideItHasAFirstLineAboveZero() throws {
        let imported = try read(#"""
            \id MAT
            \c 2
            \p
            \v 6 For it is written:
            \q1 And you, Bethlehem, are by no means least.
            """#)
        let verse = try #require(imported.books.first?.chapters.first?.verses.first)
        #expect(verse.paragraph)
        #expect(verse.poetryIndent == 0)
        #expect(!verse.stanzaBreak)
        #expect(verse.lines == [line(19, 1)])
        #expect(drawn(verse) == ["For it is written:", "And you, Bethlehem, are by no means least."])
        let poetry = try #require(writtenVerses(imported).first?["poetry"] as? [String: Any])
        #expect(poetry["indent"] == nil)
        #expect(poetry["stanzaBreak"] == nil)
        #expect((poetry["lines"] as? [[String: Any]])?.map { $0["offset"] as? Int } == [19])
        // Its lines are the translation's poetry.
        let meta = imported.moduleRoot(id: "TST", name: "Test", abbreviation: "TST")["meta"] as? [String: Any]
        #expect((meta?["features"] as? [String: Any])?["poetry"] as? Bool == true)
    }

    /// `\m` after `\q` inside a verse is a line set flush; `\p` inside a verse
    /// with no poetry line is none, and its words run on.
    @Test func aparagraphInsideAVerseIsAFlushLineOnlyAfterAPoetryLine() throws {
        let imported = try read(#"""
            \id PSA
            \c 72
            \q1
            \v 20 The prayers of David are ended.
            \m And the people said amen.
            \p
            \v 21 Prose here.
            \p And more prose.
            """#)
        let verses = try #require(imported.books.first?.chapters.first?.verses)
        #expect(verses[0].lines == [line(0, 1), line(32, 0)])
        #expect(drawn(verses[0]) == ["The prayers of David are ended.", "And the people said amen."])
        #expect(verses[1].lines.isEmpty)
        #expect(verses[1].poetryIndent == 0)
    }

    /// `\b` inside a verse starts its stanza with the next line, where it
    /// was lost before; the verse's own `stanzaBreak` stays false.
    @Test func astanzaBreakInsideAVerseMarksTheNextLine() throws {
        let verse = try only(#"""
            \id PSA
            \c 4
            \q1
            \v 4 Be angry, and do not sin;
            \b
            \q1 ponder in your own hearts.
            """#)
        #expect(!verse.stanzaBreak)
        #expect(verse.lines == [line(0, 1), line(26, 1, stanza: true)])
    }

    /// A stanza break before a verse is its first line's, as it is the verse's.
    @Test func astanzaBreakBeforeAVerseIsItsFirstLines() throws {
        let imported = try read(#"""
            \id PSA
            \c 4
            \q1
            \v 1 Answer me.
            \b
            \q1
            \v 2 How long?
            \q2 Will you love vain words?
            """#)
        let verse = try #require(imported.books.first?.chapters.first?.verses.last)
        #expect(verse.stanzaBreak)
        #expect(verse.lines == [line(0, 1, stanza: true), line(10, 2)])
    }

    /// A line marked at the end of a verse, with no words after it there,
    /// is the next verse's start, as it always was.
    @Test func alineWithNoWordsAfterItIsTheNextVersesStart() throws {
        let imported = try read(#"""
            \id PSA
            \c 3
            \q1 \v 1 First line.
            \q2
            \v 2 Second verse.
            """#)
        let verses = try #require(imported.books.first?.chapters.first?.verses)
        #expect(verses[0].lines.isEmpty)
        #expect(verses[1].poetryIndent == 2)
        #expect(verses[1].lines.isEmpty)
    }

    /// The text drops the space it held before closing punctuation after a
    /// note. Where it went is where the line would start, with no space
    /// before it: it carries on the line before, as the text reads, so no
    /// run of the verse starts inside a word. An offset taken where the text
    /// said the next character would land put the line one past it.
    @Test func alineWhoseSpaceTheTextDropsCarriesOnTheLineBefore() throws {
        let verse = try only(#"""
            \id PSA
            \c 3
            \q1
            \v 1 They said \f + \ft Or spoke\f*
            \q2 ” and went.
            """#)
        #expect(verse.text == "They said” and went.")
        #expect(verse.lines.isEmpty)
    }

    /// A line inside a pointed Hebrew verse is counted in code points.
    @Test func alineAfterPointedHebrewIsCountedInCodePoints() throws {
        let verse = try only(#"""
            \id PSA
            \c 1
            \q1
            \v 1 \w אַשְׁרֵי|strong="H835"\w* הָאִישׁ
            \q2 אֲשֶׁר לֹא
            """#)
        let text = verse.text
        let before = "אַשְׁרֵי הָאִישׁ "
        #expect(text.hasPrefix(before))
        #expect(verse.lines == [line(0, 1), line(before.unicodeScalars.count, 2)])
        #expect(before.unicodeScalars.count != before.count)
        #expect(drawn(verse) == ["אַשְׁרֵי הָאִישׁ", "אֲשֶׁר לֹא"])
    }

    // MARK: Cuts made to an open verse

    /// A psalm's title written in its first verse is cut off as a heading;
    /// the verse's lines move with its text.
    @Test func atitleCutFromAVerseMovesItsLines() throws {
        let verse = try only(#"""
            \id PSA
            \c 3
            \d \v 1 A Psalm of David.
            \q1 O LORD, how my foes have increased!
            \q2 How many rise up against me!
            """#)
        #expect(verse.text == "O LORD, how my foes have increased! How many rise up against me!")
        #expect(verse.lines == [line(0, 1), line(36, 2)])
    }

    /// A `\d` after a verse's words, with a verse after it, is a heading
    /// over that one: the lines before it stay the verse's.
    @Test func alineBeforeADescriptiveTitleCutOffStaysTheVerses() throws {
        let imported = try read(#"""
            \id PSA
            \c 119
            \q1 \v 8 I will keep your statutes;
            \q2 do not forsake me.
            \d BETH
            \q1 \v 9 How can a young man keep his way pure?
            """#)
        let chapter = try #require(imported.books.first?.chapters.first)
        #expect(chapter.headings.map(\.text) == ["BETH"])
        #expect(chapter.verses[0].text == "I will keep your statutes; do not forsake me.")
        #expect(chapter.verses[0].lines == [line(0, 1), line(27, 2)])
        #expect(chapter.verses[1].lines.isEmpty)
    }

    /// A line marked after a `\d` that stays the verse's own last line
    /// starts where the words after it land.
    @Test func alineAfterAVersesClosingLineLands() throws {
        let verse = try only(#"""
            \id PSA
            \c 3
            \q1 \v 1 Many say of me,
            \d A line marked as a title
            \q2 and the verse goes on.
            """#)
        #expect(verse.text == "Many say of me, A line marked as a title and the verse goes on.")
        #expect(verse.lines == [line(0, 1), line(41, 2)])
    }

    /// A SWORD verse whose OSIS is broken is written again as plain words:
    /// the lines its markup gave go with the markup.
    @Test func averseWrittenAgainPlainlyLosesItsLines() throws {
        let reader = OSISFragmentReader()
        reader.read(#"<l level="1">Blessed is the man</l><l level="2">who walks not"#, osisID: "Ps.1.1")
        var collector = reader.collector
        let verse = try #require(collector.finish().first?.chapters.first?.verses.first)
        #expect(verse.text.hasPrefix("Blessed is the man"))
        #expect(verse.lines.isEmpty)
    }

    /// OSIS lines inside one verse, and a stanza between verses.
    @Test func osisLinesInsideAVerse() throws {
        let imported = try LampTranslationImporter().read(data: Data("""
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l><verse sID="Ps.1.1" osisID="Ps.1.1"/>Blessed is the man</l><l level="2">who walks not astray.<verse eID="Ps.1.1"/></l></lg>
            <lg><l><verse sID="Ps.1.2" osisID="Ps.1.2"/>But his delight is in the law.<verse eID="Ps.1.2"/></l></lg>
            </chapter></div></osisText></osis>
            """.utf8), filename: "test.xml")
        let verses = try #require(imported.books.first?.chapters.first?.verses)
        #expect(verses[0].lines == [line(0, 1), line(19, 2)])
        #expect(verses[1].stanzaBreak)
        #expect(verses[1].lines.isEmpty)
    }

    /// Markup inside a note, a heading or skipped content is no part of the
    /// verse's layout: a `<p>` in a note in a line, a cross-reference's own
    /// `<l>`, or a title's, marks no line. Before, the note's `<p>` left a
    /// flush line waiting, which the words after the note took, and the rest
    /// of the line was set flush. Found by Codex.
    @Test func layoutMarkupInsideANoteOrAHeadingIsNoLine() throws {
        let imported = try LampTranslationImporter().read(data: Data("""
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l><verse sID="Ps.1.1" osisID="Ps.1.1"/>Blessed is the man<note>Or <p>happy</p> is</note> who walks not astray.<verse eID="Ps.1.1"/></l>
            <l><verse sID="Ps.1.2" osisID="Ps.1.2"/>But his delight<note type="crossReference"><l level="2">Ps 119</l></note> is in the law,<title type="sub"><l level="3">x</l></title> and on it he meditates.<verse eID="Ps.1.2"/></l></lg>
            </chapter></div></osisText></osis>
            """.utf8), filename: "test.xml")
        let verses = try #require(imported.books.first?.chapters.first?.verses)
        #expect(verses[0].text == "Blessed is the man who walks not astray.")
        #expect(verses[0].poetryIndent == 1)
        #expect(verses[0].lines.isEmpty)
        #expect(verses[1].poetryIndent == 1)
        #expect(verses[1].lines.isEmpty)
    }

    /// The same in USFM, which already passed over every marker inside a note.
    @Test func usfmMarkersInsideANoteAreNoLine() throws {
        let verse = try only(#"""
            \id PSA
            \c 1
            \q1
            \v 1 Blessed is the man\f + \ft Or \q2 happy \m is \b\f* who walks not astray.
            """#)
        #expect(verse.text == "Blessed is the man who walks not astray.")
        #expect(verse.lines.isEmpty)
    }

    /// An OSIS `<l>` that closes with no words in it leaves no line waiting:
    /// the prose after it is not a line at its indent. A milestone `<l sID/>`
    /// is still open when its element ends, and its words are its line.
    /// Found by Codex.
    @Test func anEmptyOSISLineLeavesNoLineWaiting() throws {
        let imported = try LampTranslationImporter().read(data: Data("""
            <osis><osisText><div type="book" osisID="Ps"><chapter osisID="Ps.1">
            <lg><l><verse sID="Ps.1.1" osisID="Ps.1.1"/>Blessed is the man</l><l level="2"></l>Unmarked prose.<verse eID="Ps.1.1"/>
            <verse sID="Ps.1.2" osisID="Ps.1.2"/>But his delight <l sID="x" level="2"/>is in the law.<l eID="x"/><verse eID="Ps.1.2"/></lg>
            </chapter></div></osisText></osis>
            """.utf8), filename: "test.xml")
        let verses = try #require(imported.books.first?.chapters.first?.verses)
        #expect(verses[0].text == "Blessed is the man Unmarked prose.")
        #expect(verses[0].poetryIndent == 1)
        #expect(verses[0].lines.isEmpty)
        #expect(verses[1].lines == [line(16, 2)])
    }

    /// A note straight after a clause's punctuation, then a line marker
    /// with no space between: the text builder wrote two spaces, one for the
    /// word after the note and one for the line. Cutting a psalm's title off
    /// rebuilt the text with one, but kept the offsets counted over two, so
    /// the second line drew as "e reigns." and the tag on "reigns" cut
    /// "eigns.". The builder writes one. Found by Codex.
    @Test func anoteAfterPunctuationBeforeALineLeavesOneSpace() throws {
        let imported = try read(#"""
            \id PSA
            \c 93
            \d \v 1 A Psalm.
            \q1 The Lord!\f + \ft Or Yahweh\f*\q2 He \w reigns|strong="H4427"\w*.
            \c 94
            \q1
            \v 1 The sea!\f + \ft Or deep\f*\q2 It roars.
            """#)
        let chapters = try #require(imported.books.first?.chapters)
        let titled = try #require(chapters.first?.verses.first)
        #expect(chapters.first?.headings.map(\.text) == ["A Psalm."])
        #expect(titled.text == "The Lord! He reigns.")
        #expect(titled.lines == [line(0, 1), line(10, 2)])
        #expect(drawn(titled) == ["The Lord!", "He reigns."])
        #expect(titled.annotations.map { [$0.start, $0.end] } == [[13, 19]])
        #expect(titled.footnotes.map(\.offset) == [9])
        let plain = try #require(chapters.last?.verses.first)
        #expect(plain.text == "The sea! It roars.")
        #expect(plain.lines == [line(0, 1), line(9, 2)])
    }

    // MARK: Generated verses

    /// Verses made at random: lines of words of every kind a Bible holds,
    /// some tagged, some with a note after them, each line marked `\q1`,
    /// `\q2`, `\q3` or `\m`, some after `\b`, the first marked before the
    /// verse number, after it, or not at all. Each verse's lines are worked
    /// out here, in Characters and counted again in code points, and held to
    /// what the collector writes; its runs, as `LampVerseLayout` lays it out,
    /// draw each line's words; and the runs joined with single spaces are
    /// the verse's text.
    @Test func generatedVersesKeepTheirLines() throws {
        var random = SeededRandom(seed: 0x6C69_6E65_7333)
        var usfm = "\\id PSA\n"
        var expected: [Int: GeneratedVerse] = [:]
        for chapter in 1...6 {
            usfm += "\\c \(chapter)\n"
            for number in 1...50 {
                let verse = GeneratedVerse.random(number: number, using: &random)
                usfm += verse.usfm
                expected[chapter * 1_000 + number] = verse
            }
        }
        let imported = try read(usfm)
        var checked = 0, withLines = 0, aboveZero = 0, flush = 0, stanzas = 0, marked = 0
        for chapter in try #require(imported.books.first).chapters {
            for verse in chapter.verses {
                let want = try #require(expected[chapter.number * 1_000 + verse.number])
                #expect(verse.text == want.text, "\(want.usfm)")
                // The text builder never writes two spaces together, whatever
                // the order of a note, punctuation and a line marker.
                #expect(!verse.text.contains("  "), "\(want.usfm)")
                #expect(verse.poetryIndent == want.poetryIndent, "\(want.usfm)")
                let lines = want.lines.map {
                    LampVerseLine(offset: codePoints($0.offset, want.text), indent: $0.indent, stanzaBreak: $0.stanzaBreak)
                }
                #expect(verse.lines == lines, "\(want.usfm)")
                #expect(LampVerseLines.usable(verse.lines, in: verse.text) == !lines.isEmpty, "\(want.usfm)")
                let runs = drawn(verse)
                #expect(runs == want.drawn, "\(want.usfm)")
                let offsets = LampVerseOffsets(verse.text)
                for run in LampVerseLayout.runs(
                    offsets, lines: verse.lines.isEmpty ? nil : verse.lines,
                    indent: verse.poetryIndent, stanzaBreak: verse.stanzaBreak
                ) {
                    #expect(offsets.isCharacterBoundary(scalar: run.drawnRange.lowerBound)
                        && offsets.isCharacterBoundary(scalar: run.drawnRange.upperBound), "\(want.usfm)")
                }
                #expect(runs.joined(separator: " ") == verse.text, "\(want.usfm)")
                if !lines.isEmpty { withLines += 1 }
                if (lines.first?.offset ?? 0) > 0 { aboveZero += 1 }
                if lines.contains(where: { $0.indent == 0 }) { flush += 1 }
                if lines.dropFirst().contains(where: \.stanzaBreak) { stanzas += 1 }
                if !lines.isEmpty, verse.text.unicodeScalars.count != verse.text.count { marked += 1 }
                checked += 1
            }
        }
        #expect(checked == 300)
        // Enough of each kind of line.
        #expect(withLines > 150 && aboveZero > 20 && flush > 30 && stanzas > 30 && marked > 50,
                "\(withLines) with lines, \(aboveZero) above 0, \(flush) flush, \(stanzas) stanzas, \(marked) marked")
    }

    // MARK: Helpers

    private func read(_ usfm: String) throws -> LampImportedTranslation {
        try LampTranslationImporter().read(data: Data(usfm.utf8), filename: "test.usfm")
    }

    private func only(_ usfm: String) throws -> ImportedVerse {
        let verses = try #require(read(usfm).books.first?.chapters.first?.verses)
        try #require(verses.count == 1)
        return verses[0]
    }

    private func line(_ offset: Int, _ indent: Int, stanza: Bool = false) -> LampVerseLine {
        LampVerseLine(offset: offset, indent: indent, stanzaBreak: stanza)
    }

    /// Each run of the verse as `LampVerseLayout` lays it out: the words it
    /// draws.
    private func drawn(_ verse: ImportedVerse) -> [String] {
        let offsets = LampVerseOffsets(verse.text)
        return LampVerseLayout.runs(
            offsets, lines: verse.lines.isEmpty ? nil : verse.lines,
            indent: verse.poetryIndent, stanzaBreak: verse.stanzaBreak
        ).map { offsets.substring(fromScalar: $0.drawnRange.lowerBound, to: $0.drawnRange.upperBound) ?? "?" }
    }

    private func writtenVerses(_ imported: LampImportedTranslation) -> [[String: Any]] {
        let root = imported.moduleRoot(id: "TST", name: "Test", abbreviation: "TST")
        return (root["books"] as? [[String: Any]] ?? []).flatMap { book in
            (book["chapters"] as? [[String: Any]] ?? []).flatMap { $0["verses"] as? [[String: Any]] ?? [] }
        }
    }

    /// A Character offset into `text`, counted in code points: worked out
    /// here from the text's own Characters, not by `LampVerseOffsets`.
    private func codePoints(_ characters: Int, _ text: String) -> Int {
        String(Array(text).prefix(characters)).unicodeScalars.count
    }
}

/// One generated verse: its USFM, and the lines the collector reads from
/// it, in Characters.
private struct GeneratedVerse {
    enum Marker { case none, poetry(Int), flush }

    static let words: [[String]] = [
        ["light", "God", "earth", "waters", "and", "praise"],
        ["caf\u{E9}", "na\u{EF}ve", "Sch\u{F6}pfung", "w\u{FC}st"],
        ["בְּרֵאשִׁית", "בָּרָא", "אֱלֹהִים", "הַשָּׁמַיִם", "וְאֵת"],
        ["cafe\u{301}", "nai\u{308}ve", "A\u{30A}ngstro\u{308}m", "e\u{301}lan"],
    ]

    var usfm = ""
    var text = ""
    var poetryIndent = 0
    /// The lines as written: empty where they say no more than the indent.
    var lines: [LampVerseLine] = []
    /// What each run draws.
    var drawn: [String] = []

    static func random(number: Int, using random: inout SeededRandom) -> GeneratedVerse {
        var verse = GeneratedVerse()
        var all: [LampVerseLine] = []
        var hasPoetryLine = false
        let lineCount = 1 + random.next(4)
        var notes = 0
        for index in 0..<lineCount {
            // The first line of a verse is never flush: `\m` there opens a
            // paragraph.
            let roll = random.next(index == 0 ? 4 : 5)
            let marker: Marker = roll == 0 ? .none : roll == 4 ? .flush : .poetry(roll)
            let stanzaRoll = random.next(5)
            var stanza = index > 0 && stanzaRoll == 0
            if case .none = marker { stanza = false }
            var segment = ""
            var source = ""
            for position in 0..<(1 + random.next(4)) {
                let pool = words[random.next(words.count)]
                let word = pool[random.next(pool.count)]
                if position > 0 {
                    segment += " "
                    source += " "
                }
                // Some words end a clause, so a note after one comes straight
                // after its punctuation.
                let punctuation = [",", "!", ";", "", "", "", "", ""][random.next(8)]
                segment += word + punctuation
                source += random.next(3) == 0 ? "\\w \(word)|strong=\"H\(100 + random.next(700))\"\\w*" : word
                source += punctuation
                if random.next(5) == 0 {
                    notes += 1
                    source += "\\f + \\ft Note \(notes)\\f*"
                }
            }
            let start = verse.text.isEmpty ? 0 : verse.text.count + 1
            if index == 0 {
                switch marker {
                case .none:
                    verse.usfm += "\\p\n\\v \(number) \(source)"
                case .poetry(let indent):
                    // Before the verse number, or after it.
                    verse.usfm += random.next(2) == 0
                        ? "\\q\(indent)\n\\v \(number) \(source)"
                        : "\\v \(number) \\q\(indent) \(source)"
                    verse.poetryIndent = indent
                    all.append(LampVerseLine(offset: 0, indent: indent))
                    hasPoetryLine = true
                case .flush:
                    break
                }
            } else {
                // A marker on a source line of its own, or straight after
                // the last word or note, with no space between.
                if case .none = marker {} else if random.next(2) == 0 { verse.usfm += "\n" }
                if stanza { verse.usfm += "\\b\n" }
                switch marker {
                case .none:
                    // Words on a new source line with no marker run on.
                    verse.usfm += "\n\(source)"
                case .poetry(let indent):
                    verse.usfm += "\\q\(indent) \(source)"
                    all.append(LampVerseLine(offset: start, indent: indent, stanzaBreak: stanza))
                    hasPoetryLine = true
                case .flush:
                    verse.usfm += "\\m \(source)"
                    if hasPoetryLine {
                        all.append(LampVerseLine(offset: start, indent: 0, stanzaBreak: stanza))
                    }
                }
            }
            if !verse.text.isEmpty { verse.text += " " }
            verse.text += segment
        }
        verse.usfm += "\n"
        verse.lines = all.count > 1 || (all.first?.offset ?? 0) > 0 ? all : []
        // What each run draws: the text cut at each line's offset.
        let characters = Array(verse.text)
        var cuts = verse.lines.map(\.offset)
        if cuts.first != 0 { cuts.insert(0, at: 0) }
        cuts.append(characters.count)
        verse.drawn = zip(cuts, cuts.dropFirst()).map { start, end in
            String(characters[start..<end]).trimmingCharacters(in: .whitespaces)
        }
        return verse
    }
}

/// A small seeded generator, so a failing verse is made again.
private struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }

    /// A number in 0..<bound.
    mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(bound))
    }
}
