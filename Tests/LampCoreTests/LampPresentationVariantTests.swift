import Foundation
import Testing
@testable import LampCore

/// A layout's forms: a word slide's plan, columns to four, and a comparison
/// that marks only the words the columns do not share.
struct LampPresentationVariantTests {
    @Test func aWordSlideDrawsItsTransliterationAndItsGloss() {
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(id: "w", kind: .title, text: "ἀγάπη"),
            .init(id: "t", kind: .subtitle, text: "agapē"),
            .init(id: "g", kind: .body, text: "love"),
            .init(id: "v", kind: .scripture, text: "God is love."),
            .init(id: "c", kind: .citation, text: "1 John 4:8"),
        ], variant: .word)
        let plan = slide.plan
        #expect(plan.title?.id == "w")
        #expect(plan.subtitle?.id == "t")
        #expect(plan.detail?.id == "g")
        #expect(plan.ignored.isEmpty)
        // A plain title slide has room for one line under its heading.
        var plain = slide
        plain.variant = nil
        #expect(plain.plan.ignored.map(\.id) == ["g"])
    }

    @Test func aVariantOnTheWrongLayoutIsDrawnPlainAndSaidToBe() {
        let slide = LampPresentationSlide(
            layout: .scripture, blocks: [.init(kind: .scripture, text: "Words.")], variant: .statement
        )
        #expect(slide.drawnVariant == .none)
        let issues = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide]))
        #expect(issues.contains { $0.path == "slides[0].variant" && $0.severity == .warning })
        let unknown = #"{"id":"s","layout":"title","blocks":[],"speakerNotes":"","isHidden":false,"variant":"banner"}"#
        let decoded = try? JSONDecoder().decode(LampPresentationSlide.self, from: Data(unknown.utf8))
        #expect(decoded?.variant == LampPresentationSlideVariant.none)
    }

    @Test func columnsDrawUpToFour() {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: (1...5).map {
            .init(id: "c\($0)", kind: .body, text: "Column \($0)")
        })
        #expect(slide.plan.columnGroups.count == 4)
        #expect(slide.plan.ignored.map(\.id) == ["c5"])
    }

    @Test func aComparisonMarksOnlyTheWordsTheColumnsDoNotShare() throws {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "h1", kind: .subtitle, text: "KJV"),
            .init(id: "k", kind: .scripture, text: "For God so loved the world, that he gave his only begotten Son"),
            .init(id: "h2", kind: .subtitle, text: "ESV"),
            .init(id: "e", kind: .scripture, text: "For God so loved the world, that he gave his only Son"),
        ], variant: .comparison)
        let marked = slide.markingComparison()
        let kjv = try #require(marked.blocks.first { $0.id == "k" })
        #expect(kjv.emphasis?.map(\.text) == ["begotten"])
        let kjvRuns = kjv.drawnRuns(on: .twoColumn).filter { $0.mark != nil }.map(\.text)
        #expect(kjvRuns == ["begotten"])
        // Nothing in the ESV lacks a match in the KJV.
        #expect(marked.blocks.first { $0.id == "e" }?.emphasis == nil)
        // The headings are never compared.
        #expect(marked.blocks.first { $0.id == "h1" }?.emphasis == nil)
    }

    @Test func aRepeatedWordIsMarkedOnlyWhereItDiffers() throws {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "the Word was with God and the Word was God"),
            .init(id: "b", kind: .body, text: "the Word was with God and the Word was divine"),
        ], variant: .comparison)
        let marked = slide.markingComparison()
        let a = try #require(marked.blocks.first { $0.id == "a" })
        #expect(a.emphasis?.map(\.text) == ["God"])
        #expect(a.emphasis?.first?.occurrence == 2)
        let runs = a.drawnRuns(on: .twoColumn)
        // Only the second "God" is marked.
        #expect(runs.filter { $0.mark != nil }.count == 1)
        #expect(runs.last?.mark != nil)
        // Its emphasis lights on a step of its own when asked.
        var lit = slide
        lit.revealsEmphasis = true
        #expect(lit.revealPlan.emphasisStep)
    }

    @Test func withThreeColumnsTheFirstIsAPlainReference() throws {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "his only begotten Son"),
            .init(id: "b", kind: .body, text: "his only Son"),
            .init(id: "c", kind: .body, text: "his one and only Son"),
        ], variant: .comparison)
        let marked = slide.markingComparison()
        #expect(marked.blocks.first { $0.id == "a" }?.emphasis == nil)
        #expect(marked.blocks.first { $0.id == "b" }?.emphasis == nil)
        #expect(marked.blocks.first { $0.id == "c" }?.emphasis?.map(\.text) == ["one", "and"])
    }

    /// The marks of each column of `texts`, compared by `mode`.
    private static func marks(_ texts: [String], _ mode: LampPresentationComparisonMode?) -> [[String]] {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: texts.enumerated().map {
            .init(id: "c\($0.offset)", kind: .body, text: $0.element)
        }, variant: .comparison, compare: mode)
        let marked = slide.markingComparison()
        return texts.indices.map { index in
            marked.blocks.first { $0.id == "c\(index)" }?.emphasis?.map(\.text) ?? []
        }
    }

    /// `majority` marks the first column where more than half of the others
    /// depart from it, and the others as `first` does (record 0105).
    @Test func majorityMarksTheFirstColumnWhereMostOthersDepartFromIt() {
        // Both others of three lack "begotten".
        #expect(Self.marks(["his only begotten Son", "his only Son", "his one and only Son"], .majority)
            == [["begotten"], [], ["one", "and"]])
        // One of two is not more than half.
        #expect(Self.marks(["his only begotten Son", "his only begotten Son", "his one and only Son"], .majority)
            == [[], [], ["one", "and"]])
        // Two of three others is; one of three isn't.
        #expect(Self.marks(
            ["his only begotten Son", "his only Son", "his one and only Son", "his only begotten Son"], .majority
        ) == [["begotten"], [], ["one", "and"], []])
        #expect(Self.marks(
            ["his only begotten Son", "his only Son", "his only begotten Son", "his only begotten Son"], .majority
        ) == [[], [], [], []])
    }

    /// `each` sets every column against every other: a word is marked where
    /// any other column departs from it.
    @Test func eachMarksEveryColumnWhereAnyOtherDepartsFromIt() {
        #expect(Self.marks(["his only begotten Son", "his only begotten Son", "his one and only Son"], .each)
            == [["begotten"], ["begotten"], ["one", "and"]])
        // The second and third are set against each other too, which
        // `first` never does: the second's "only", which the first shares,
        // is marked against the third.
        let texts = ["his only Son", "his only Son forever", "his one Son"]
        #expect(Self.marks(texts, .each) == [["only"], ["only", "forever"], ["one"]])
        #expect(Self.marks(texts, .first) == [[], ["forever"], ["one"]])
    }

    /// With two columns every mode marks alike, and a slide that names
    /// none, or names `first`, keeps the first of three plain.
    @Test func everyModeMarksTwoColumnsAlikeAndFirstIsTheDefault() {
        let two = ["For God so loved the world, that he gave his only begotten Son", "For God so loved the world, that he gave his only Son"]
        for mode in LampPresentationComparisonMode.allCases {
            #expect(Self.marks(two, mode) == Self.marks(two, nil), "\(mode)")
        }
        let three = ["his only begotten Son", "his only Son", "his one and only Son"]
        #expect(Self.marks(three, nil) == [[], [], ["one", "and"]])
        #expect(Self.marks(three, .first) == Self.marks(three, nil))
    }

    /// A column reading more than 500 words marks nothing, in every mode,
    /// two columns included, and the validator says so: both the table that
    /// aligns columns and the marks, an emphasis entry a word, grow with a
    /// column's length, and are made while a deck is validated (record
    /// 0105). A long first column against two one-word ones passes a bound
    /// on the table, and still makes a mark a word: Codex's case was 20,000
    /// words; 2,000 shows it without a test that, should the bound go,
    /// spends minutes making marks.
    @Test func aColumnTooLongToCompareMarksNothingAndIsSaidToBe() {
        func words(_ count: Int) -> String { (0..<count).map { "word\($0)" }.joined(separator: " ") }
        func warned(_ texts: [String], _ mode: LampPresentationComparisonMode? = nil) -> Bool {
            let slide = LampPresentationSlide(
                layout: .twoColumn, blocks: texts.map { .init(kind: .body, text: $0) }, variant: .comparison, compare: mode
            )
            return LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide])).contains {
                $0.path == "slides[0].variant" && $0.message.contains("too long to compare")
            }
        }
        // At 500 words a column is compared: all but its shared first word
        // marked, and the short column's own word.
        let atBound = Self.marks([words(500), "word0 other"], nil)
        #expect(atBound[0].count == 499 && atBound[1] == ["other"])
        #expect(!warned([words(500), "word0 other"]))
        // At 501, nothing, whatever the mode.
        for mode in [nil] + LampPresentationComparisonMode.allCases.map(Optional.some) {
            #expect(Self.marks([words(501), "word0 other"], mode) == [[], []], "\(String(describing: mode))")
            #expect(warned([words(501), "word0 other"], mode))
        }
        // The case a table bound let through: a long first column against
        // two one-word ones.
        let huge = words(2_000)
        for mode in LampPresentationComparisonMode.allCases {
            #expect(Self.marks([huge, "word1", "word2"], mode) == [[], [], []], "\(mode)")
        }
        #expect(warned([huge, "word1", "word2"], .majority))
        #expect(!warned(["his only Son", "his one Son"]))
    }

    /// A comparison's projection, what a presentation remote is sent, draws
    /// and reveals as the slide does, in every mode, past the bound too, over
    /// the author's own emphasis and a named occurrence, and carries nothing
    /// a remote could mark again (record 0105). Its blocks are the very blocks
    /// the canvas draws the slide with (`markingComparison`), so where the
    /// author emphasised a word the comparison also marks, the two entries
    /// draw it once.
    @Test func aComparisonsProjectionDrawsAndRevealsAsTheSlideDoes() {
        var state: UInt64 = 0xC0FFEE
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        let pool = [
            "his only begotten Son", "his only Son", "his one and only Son", "the Word was God",
            "the Word was with God, and the Word was God", "very very good", "God's own Son, his Son",
            (0...500).map { "word\($0)" }.joined(separator: " "),
        ]
        let modes: [LampPresentationComparisonMode?] = [nil] + LampPresentationComparisonMode.allCases.map(Optional.some)
        var marked = 0
        for index in 0..<400 {
            let blocks: [LampPresentationBlock] = (0..<(2 + next(3))).map { column in
                let text = pool[next(pool.count)]
                var block = LampPresentationBlock(id: "s\(index)c\(column)", kind: .scripture, text: text)
                if next(3) == 0 {
                    let words = text.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                    block.emphasis = [.init(text: words[next(words.count)], occurrence: next(2) == 0 ? nil : 1 + next(2))]
                }
                return block
            }
            let slide = LampPresentationSlide(
                id: "s\(index)", layout: .twoColumn, blocks: blocks, reveal: next(2) == 0 ? .stepwise : nil,
                revealsEmphasis: next(2) == 0, variant: .comparison, compare: modes[next(modes.count)]
            )
            let projection = slide.comparisonProjection
            #expect(projection.variant == nil && projection.compare == nil)
            #expect(projection.revealPlan == slide.revealPlan, "\(slide.id)")
            #expect(projection.markingComparison() == projection)
            let drawn = slide.markingComparison()
            for (sent, shown) in zip(projection.blocks, drawn.blocks) {
                #expect(sent.drawnRuns(on: projection.layout) == shown.drawnRuns(on: slide.layout), "\(slide.id)")
            }
            #expect(LampPresentationRemoteState.sent(slide, at: 0).slide == projection)
            if drawn != slide { marked += 1 }
        }
        // The corpus marks, or the test proves little.
        #expect(marked > 100)
        // Any other slide is sent as it is.
        let plain = LampPresentationSlide(layout: .twoColumn, blocks: [.init(kind: .body, text: "a")], variant: .comparison)
        #expect(LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: "A")], variant: .statement)
            .comparisonProjection.variant == .statement)
        #expect(plain.comparisonProjection.variant == nil)
    }

    /// A remote built before `compare` reads a `majority` slide as it is
    /// sent: with the first column's marks written in, it reveals them on
    /// the step the room does, so it offers a clip that waits for them no
    /// click early. An arranged comparison goes the same way to a remote
    /// that draws composition (record 0105).
    @Test func aRemoteBeforeCompareRevealsTheMarksOnTheRoomsStep() throws {
        let columns: [LampPresentationBlock] = [
            .init(id: "a", kind: .scripture, text: "his only begotten Son", frame: "a"),
            .init(id: "b", kind: .scripture, text: "his only Son", frame: "b"),
            .init(id: "c", kind: .scripture, text: "his only Son", frame: "c"),
        ]
        let slide = LampPresentationSlide(
            layout: .twoColumn, blocks: columns, revealsEmphasis: true, variant: .comparison, compare: .majority
        )
        // Only `majority` marks here: the others lack a word, and add none.
        #expect(slide.revealPlan.emphasisStep)
        var first = slide
        first.compare = nil
        #expect(!first.revealPlan.emphasisStep)
        let sent = try #require(LampPresentationRemoteState.sent(slide, at: 0).slide)
        var older = sent
        older.compare = nil
        #expect(older.revealPlan == slide.revealPlan)
        // Arranged, the slide sent beside its projection is projected too.
        var arranged = slide
        arranged.composition = .init(frames: ["a", "b", "c"].enumerated().map { index, name in
            .init(name: name, x: 0.05 + 0.32 * Double(index), y: 0.1, width: 0.3, height: 0.8)
        })
        let composed = try #require(LampPresentationRemoteState.sent(arranged, at: 0).composed)
        #expect(composed.variant == nil && composed.compare == nil)
        #expect(composed.revealPlan == arranged.revealPlan)
    }

    /// A comparison is worked out once for an unchanged slide and
    /// remembered: a presenter sending a remote the current and next slides
    /// every second, the canvas at every step and a reveal plan asking twice
    /// are given it again, not made to work it out again; a changed slide
    /// is worked out anew, and only the most recent are kept (Codex, round 3
    /// on item 3).
    @Test func aComparisonIsWorkedOutOnceForAnUnchangedSlide() {
        let words = UUID().uuidString.replacingOccurrences(of: "-", with: " ")
        func slide(_ text: String) -> LampPresentationSlide {
            .init(id: "memo", layout: .twoColumn, blocks: [
                .init(id: "a", kind: .scripture, text: "his only begotten Son \(text)"),
                .init(id: "b", kind: .scripture, text: "his only Son"),
                .init(id: "c", kind: .scripture, text: "his one and only Son"),
            ], revealsEmphasis: true, variant: .comparison, compare: .each)
        }
        let memo = LampPresentationComparisonMemo(capacity: 2)
        var worked = 0
        let work: (LampPresentationSlide) -> LampPresentationSlide = { worked += 1; return $0.workingOutComparison() }
        let first = memo.marked(slide(words), work)
        #expect(memo.marked(slide(words), work) == first)
        #expect(worked == 1 && memo.computations == 1)
        #expect(first == slide(words).workingOutComparison())
        // A changed slide is worked out anew.
        _ = memo.marked(slide("edited"), work)
        #expect(worked == 2)
        // Past its capacity the least recent goes.
        _ = memo.marked(slide("third"), work)
        _ = memo.marked(slide(words), work)
        #expect(worked == 4)

        // The shared memo serves the marks, the reveal plan, the projection
        // and what a remote is sent, each tick of it.
        let unique = slide(words)
        _ = unique.markingComparison()
        let serial = LampPresentationComparisonMemo.shared.serial(of: unique)
        #expect(serial != nil)
        _ = unique.revealPlan
        _ = unique.comparisonProjection
        _ = LampPresentationRemoteState.sent(unique, at: 0)
        _ = LampPresentationRemoteState.sent(unique, at: 1)
        #expect(LampPresentationComparisonMemo.shared.serial(of: unique) == serial)
        // A slide drawing no comparison isn't remembered.
        var plain = unique
        plain.variant = nil
        _ = plain.markingComparison()
        #expect(LampPresentationComparisonMemo.shared.serial(of: plain) == nil)
    }

    /// `compare` is read leniently: a mode this build doesn't know, or a
    /// value of the wrong shape, reads as `first` and is remembered for the
    /// validator to say so; a phone built before it never reads the key.
    @Test func compareIsReadLenientlyAndAPhoneBeforeItIgnoresIt() throws {
        func slide(_ compare: String) throws -> LampPresentationSlide {
            let json = #"{"id":"s","layout":"two-column","speakerNotes":"","isHidden":false,"variant":"comparison","blocks":[{"id":"a","kind":"body","text":"his only begotten Son"},{"id":"b","kind":"body","text":"his only Son"},{"id":"c","kind":"body","text":"his one and only Son"}],"compare":"#
                + compare + "}"
            return try JSONDecoder().decode(LampPresentationSlide.self, from: Data(json.utf8))
        }
        let majority = try slide(#""majority""#)
        #expect(majority.compare == .majority && !majority.$compare.isUnreadable)
        #expect(majority.markingComparison().blocks[0].emphasis?.map(\.text) == ["begotten"])
        // Written back, and read back the same.
        let written = try JSONEncoder().encode(majority)
        #expect(String(decoding: written, as: UTF8.self).contains(#""compare":"majority""#))
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: written) == majority)
        for unknown in [#""weighted""#, "5", #"{"mode":"each"}"#] {
            let read = try slide(unknown)
            #expect(read.compare == nil && read.$compare.isUnreadable, "\(unknown)")
            #expect(read.drawnComparisonMode == .first)
            #expect(read.markingComparison().blocks[0].emphasis == nil)
        }
        let null = try slide("null")
        #expect(null.compare == nil && !null.$compare.isUnreadable)
        // No mode is written as no key.
        #expect(!String(decoding: try JSONEncoder().encode(null), as: UTF8.self).contains("compare"))
        // A phone that knows no `compare` reads the slide, and marks it as
        // `first` does.
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: written)
        #expect(shipped.variant == .comparison && shipped.blocks.count == 3)
    }

    /// Today's shipped phone's slide, frozen: no `compare`.
    private struct ShippedSlide: Decodable {
        var id: String
        var layout: LampPresentationSlideLayout
        var blocks: [LampPresentationBlock]
        var speakerNotes: String
        var isHidden: Bool
        var variant: LampPresentationSlideVariant?
    }

    /// The validator says where `compare` isn't read: on a slide that isn't
    /// a comparison, or as a mode Lamp doesn't know. Warnings only.
    @Test func theValidatorSaysWhereCompareIsNotRead() throws {
        func issues(_ slide: LampPresentationSlide) -> [LampPresentationDeckIssue] {
            LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide]))
                .filter { $0.path == "slides[0].compare" }
        }
        let blocks: [LampPresentationBlock] = [.init(kind: .body, text: "his only Son"), .init(kind: .body, text: "his Son")]
        #expect(issues(.init(layout: .twoColumn, blocks: blocks, variant: .comparison, compare: .each)).isEmpty)
        let plain = issues(.init(layout: .twoColumn, blocks: blocks, compare: .majority))
        #expect(plain.map(\.severity) == [.warning] && plain.first?.message.contains("Only a comparison") == true)
        // On a layout that has no comparison, its variant is drawn plain too.
        #expect(issues(.init(layout: .titleAndBody, blocks: blocks, variant: .comparison, compare: .first)).count == 1)
        var unknown = LampPresentationSlide(layout: .twoColumn, blocks: blocks, variant: .comparison)
        unknown = try JSONDecoder().decode(
            LampPresentationSlide.self,
            from: Data(String(decoding: try JSONEncoder().encode(unknown), as: UTF8.self)
                .replacingOccurrences(of: #""variant":"comparison""#, with: #""variant":"comparison","compare":"most""#).utf8)
        )
        #expect(unknown.$compare.isUnreadable)
        let said = issues(unknown)
        #expect(said.map(\.severity) == [.warning] && said.first?.message.contains("read as first") == true)
    }

    @Test func neighbouringDifferencesAreOnePhraseAndPunctuationIsNotAWord() throws {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "Blessed are the poor in spirit,"),
            .init(id: "b", kind: .body, text: "Blessed are the poor."),
        ], variant: .comparison)
        let a = try #require(slide.markingComparison().blocks.first { $0.id == "a" })
        #expect(a.emphasis?.map(\.text) == ["in", "spirit"])
    }

    @Test func bothSidesOfAPairReadOneAlignment() throws {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "Christ Jesus"),
            .init(id: "b", kind: .body, text: "Jesus Christ"),
        ], variant: .comparison).markingComparison()
        let a = try #require(slide.blocks.first { $0.id == "a" }?.emphasis?.map(\.text))
        let b = try #require(slide.blocks.first { $0.id == "b" }?.emphasis?.map(\.text))
        // The word left plain is the same word on both sides.
        #expect(Set(["Christ", "Jesus"]).subtracting(a) == Set(["Christ", "Jesus"]).subtracting(b))
    }

    @Test func repeatsAuthorsEmphasisAndDashesAreHandled() throws {
        let repeated = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "very very very good"),
            .init(id: "b", kind: .body, text: "very good"),
        ], variant: .comparison).markingComparison()
        let runs = try #require(repeated.blocks.first { $0.id == "a" }).drawnRuns(on: .twoColumn)
        #expect(runs.filter { $0.mark != nil }.map(\.text).joined(separator: "|") == "very|very")

        let authored = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "his only begotten Son", emphasis: [.init(text: "begotten")]),
            .init(id: "b", kind: .body, text: "his Son"),
        ], variant: .comparison).markingComparison()
        let marks = try #require(authored.blocks.first { $0.id == "a" }).drawnRuns(on: .twoColumn)
            .filter { $0.mark != nil }.map(\.text)
        #expect(marks.contains("only"))
        #expect(marks.contains("begotten"))

        let dashes = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "a", kind: .body, text: "God\u{2014}who is love"),
            .init(id: "b", kind: .body, text: "God \u{2014} who is love"),
        ], variant: .comparison).markingComparison()
        #expect(dashes.blocks.allSatisfy { $0.emphasis == nil })
    }
}
