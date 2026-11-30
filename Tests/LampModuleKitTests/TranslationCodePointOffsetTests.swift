import Foundation
import Testing
@testable import LampModuleKit

/// A verse leaves the translation collector with its offsets in code points,
/// which is what every reader of a translation counts.
///
/// The collector counted Characters and wrote them out as they were, so in a
/// verse with a combining mark — pointed Hebrew, a decomposed accent — a
/// tag's offsets and a note's marker fell short of the word they belong to
/// for any reader counting code points, and the import cut each tag's own
/// `text` by Characters, which the stored offsets no longer are.
struct TranslationCodePointOffsetTests {
    /// `\w` on a pointed Hebrew word, with a note after it. בְּרֵאשִׁית is
    /// eleven code points and six Characters, בָּרָא six and three.
    ///
    /// Before, the tags left the collector as 0..<6 and 7..<10 and the note
    /// at 6, and a reader counting code points cut the first tag to בְּרֵא.
    /// With the offsets converted but the tag's text still cut from
    /// `Array(text)`, the import traps: the second tag ends at 18, past the
    /// verse's 17 Characters.
    @Test func apointedHebrewWordWithANoteAfterItIsCountedInCodePoints() throws {
        let imported = try read(#"""
            \id GEN
            \c 1
            \p
            \v 1 \w בְּרֵאשִׁית|strong="H7225"\w*\f + \ft Or In a beginning\f* \w בָּרָא|strong="H1254"\w* אֱלֹהִים.
            """#)
        let verse = try #require(imported.books.first?.chapters.first?.verses.first)
        #expect(verse.text == "בְּרֵאשִׁית בָּרָא אֱלֹהִים.")
        #expect(verse.annotations.map { [$0.start, $0.end] } == [[0, 11], [12, 18]])
        #expect(verse.footnotes.map(\.offset) == [11])
        #expect(storedAnnotationTexts(imported).first == ["בְּרֵאשִׁית", "בָּרָא"])
    }

    /// Verses made at random from words of every kind a Bible holds — ASCII,
    /// precomposed letters, pointed Hebrew, decomposed accents and joined
    /// emoji — each word wrapped in `\w`, `\add` or `\nd` or not, and with a
    /// note after it or not. Each verse's text, tags and notes are worked
    /// out here in Characters, as the collector always counted them, and
    /// held to what it now writes: each offset is that Character offset in
    /// code points, each tag's `text` is the code points it spans and the
    /// words the source wrapped, and where the verse's two counts agree the
    /// offsets are the Characters' own.
    @Test func generatedVersesLeaveTheCollectorInCodePoints() throws {
        var random = SeededRandom(seed: 0x7472_616E_736C_6174)
        var usfm = "\\id GEN\n"
        var expected: [Int: ExpectedVerse] = [:]
        for chapter in 1...8 {
            usfm += "\\c \(chapter)\n\\p\n"
            for number in 1...60 {
                let verse = ExpectedVerse.random(using: &random)
                usfm += "\\v \(number) \(verse.usfm)\n"
                expected[chapter * 1_000 + number] = verse
            }
        }
        let imported = try read(usfm)
        let stored = storedAnnotationTexts(imported)

        var checked = 0, marked = 0, tagsInMarkedVerses = 0, notesInMarkedVerses = 0
        var index = 0
        for chapter in try #require(imported.books.first).chapters {
            for verse in chapter.verses {
                defer { index += 1 }
                let want = try #require(expected[chapter.number * 1_000 + verse.number])
                let text = want.text
                #expect(verse.text == text)
                let scalars = Array(text.unicodeScalars)
                let countsAgree = scalars.count == text.count
                if !countsAgree {
                    marked += 1
                    tagsInMarkedVerses += verse.annotations.count
                    notesInMarkedVerses += verse.footnotes.count
                }

                let tags = want.annotations
                #expect(verse.annotations.map(\.kind) == tags.map(\.kind), "\(want.usfm)")
                #expect(verse.annotations.map(\.strongs) == tags.map(\.strongs), "\(want.usfm)")
                #expect(verse.annotations.map { [$0.start, $0.end] }
                    == tags.map { [codePoints($0.start, text), codePoints($0.end, text)] }, "\(want.usfm)")
                #expect(stored[index] == tags.map(\.words), "\(want.usfm)")
                for (annotation, cut) in zip(verse.annotations, stored[index])
                where annotation.start <= annotation.end && annotation.end <= scalars.count {
                    #expect(String(String.UnicodeScalarView(scalars[annotation.start..<annotation.end])) == cut)
                }
                #expect(verse.footnotes.map(\.offset) == want.noteOffsets.map { codePoints($0, text) }, "\(want.usfm)")
                if countsAgree {
                    #expect(verse.annotations.map { [$0.start, $0.end] } == tags.map { [$0.start, $0.end] })
                    #expect(verse.footnotes.map(\.offset) == want.noteOffsets)
                }
                checked += 1
            }
        }
        #expect(checked == 480)
        // Enough of the verses the change is for, with tags and notes in them.
        #expect(marked > 200 && tagsInMarkedVerses > 300 && notesInMarkedVerses > 100,
                "\(marked) marked verses, \(tagsInMarkedVerses) tags and \(notesInMarkedVerses) notes in them")
    }

    /// A NUL in a source is dropped as its text enters the collector, before
    /// any offset counts it: the verse imports and compiles, its text, its
    /// note and its heading hold none, and a `\w` around the word it was in
    /// still cuts that word. Kept, it reached the module, which the
    /// inspector refuses, so the import failed.
    @Test func aNulInASourceIsDroppedBeforeItsOffsetsAreCounted() throws {
        let imported = try read(
            "\\id GEN\n\\c 1\n\\s1 The Cre\u{0}ation\n\\p\n"
                + "\\v 1 In the \\w begin\u{0}ning|strong=\"H7225\"\\w*\\f + \\ft Or a begin\u{0}ning\\f* God \u{0}created.\n"
        )
        let chapter = try #require(imported.books.first?.chapters.first)
        let verse = try #require(chapter.verses.first)
        #expect(verse.text == "In the beginning God created.")
        #expect(verse.annotations.map { [$0.start, $0.end] } == [[7, 16]])
        #expect(storedAnnotationTexts(imported).first == ["beginning"])
        #expect(verse.footnotes.map(\.content) == ["Or a beginning"])
        #expect(verse.footnotes.map(\.offset) == [16])
        #expect(chapter.headings.map(\.text) == ["The Creation"])

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-nul-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try imported.compile(into: directory, id: "TST", name: "Test", abbreviation: "TST")
    }

    // MARK: Helpers

    private func read(_ usfm: String) throws -> LampImportedTranslation {
        try LampTranslationImporter().read(data: Data(usfm.utf8), filename: "test.usfm")
    }

    /// Each verse's stored tags' `text`, in order, from the module JSON.
    private func storedAnnotationTexts(_ imported: LampImportedTranslation) -> [[String]] {
        let root = imported.moduleRoot(id: "TST", name: "Test", abbreviation: "TST")
        return (root["books"] as? [[String: Any]] ?? []).flatMap { book in
            (book["chapters"] as? [[String: Any]] ?? []).flatMap { chapter in
                (chapter["verses"] as? [[String: Any]] ?? []).map { verse in
                    ((verse["content"] as? [String: Any])?["annotations"] as? [[String: Any]] ?? [])
                        .map { $0["text"] as? String ?? "" }
                }
            }
        }
    }

    /// A Character offset into `text`, counted in code points: worked out
    /// here from the text's own Characters, not by `LampVerseOffsets`.
    private func codePoints(_ characters: Int, _ text: String) -> Int {
        String(Array(text).prefix(characters)).unicodeScalars.count
    }
}

/// One generated verse: its USFM, and what the collector reads from it, in
/// Characters.
private struct ExpectedVerse {
    struct Tag {
        let kind: String
        let strongs: String?
        let start: Int
        let end: Int
        let words: String
    }

    enum Wrapper: CaseIterable { case none, strongs, added, divineName }

    static let words: [[String]] = [
        ["light", "God", "earth", "waters", "and"],
        ["caf\u{E9}", "na\u{EF}ve", "Sch\u{F6}pfung", "w\u{FC}st"],
        ["בְּרֵאשִׁית", "בָּרָא", "אֱלֹהִים", "הַשָּׁמַיִם", "וְאֵת"],
        ["cafe\u{301}", "nai\u{308}ve", "A\u{30A}ngstro\u{308}m", "e\u{301}lan"],
        ["\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308}", "\u{1F44D}\u{1F3FD}"],
    ]

    var usfm = ""
    var text = ""
    var annotations: [Tag] = []
    var noteOffsets: [Int] = []

    static func random(using random: inout SeededRandom) -> ExpectedVerse {
        var verse = ExpectedVerse()
        var previous: Wrapper = .none
        var notes = 0
        for position in 0..<(1 + random.next(8)) {
            let pool = words[random.next(words.count)]
            let word = pool[random.next(pool.count)]
            let wrapper = Wrapper.allCases[random.next(Wrapper.allCases.count)]
            if position > 0 {
                verse.usfm += " "
                verse.text += " "
            }
            let start = verse.text.count
            verse.text += word
            let end = verse.text.count
            // Never H853, which the collector leaves off.
            let strongs = "H\(100 + random.next(700))"
            switch wrapper {
            case .none:
                verse.usfm += word
            case .strongs:
                verse.usfm += "\\w \(word)|strong=\"\(strongs)\"\\w*"
                verse.annotations.append(Tag(kind: "strongs", strongs: strongs, start: start, end: end, words: word))
            case .added, .divineName:
                verse.usfm += wrapper == .added ? "\\add \(word)\\add*" : "\\nd \(word)\\nd*"
                let kind = wrapper == .added ? "added" : "divine-name"
                // A run of one kind with only a space between is one run.
                if previous == wrapper, let last = verse.annotations.last, last.kind == kind {
                    verse.annotations[verse.annotations.count - 1] = Tag(
                        kind: kind, strongs: nil, start: last.start, end: end, words: last.words + " " + word
                    )
                } else {
                    verse.annotations.append(Tag(kind: kind, strongs: nil, start: start, end: end, words: word))
                }
            }
            previous = wrapper
            if random.next(4) == 0 {
                notes += 1
                verse.usfm += "\\f + \\ft Note \(notes)\\f*"
                verse.noteOffsets.append(end)
            }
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
