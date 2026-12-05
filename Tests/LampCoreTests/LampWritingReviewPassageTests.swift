import Foundation
import Testing
@testable import LampCore

/// The count a writer is shown: passages they can see, not marks stored.
struct LampWritingReviewPassageTests {
    private let empty = LampWritingReview(writingID: "w")

    @Test func turnsOverMarkedTextAddNoPassages() {
        // A draft written from nothing is marked whole; turns that then
        // change words inside it add marks, and nothing to read.
        let first = "One two three four five six.\n\nSeven eight nine ten."
        var review = empty.markingAssistantChange(from: "", to: first)
        #expect(review.passageCount(in: first) == 2)
        let second = "One TWO three four FIVE six.\n\nSeven eight NINE ten."
        review = review.markingAssistantChange(from: first, to: second)
        let third = "One TWO three, four FIVE six.\n\nSeven EIGHT NINE ten."
        review = review.markingAssistantChange(from: second, to: third)
        #expect(review.marks.count > 2)
        #expect(review.passageCount(in: third) == 2)
    }

    @Test func unmarkedWordsPartPassagesAndPunctuationDoesNot() {
        let old = "The cat sat on the mat today."
        // Two changes with "on the" between them: two passages.
        let apart = "The dog sat on the rug today."
        #expect(empty.markingAssistantChange(from: old, to: apart).passageCount(in: apart) == 2)
        // Two drawn ranges with only ", " between them: one.
        let near = "Alpha BETA, GAMMA delta." as NSString
        let ranges = [near.range(of: "BETA"), near.range(of: "GAMMA")]
        #expect(LampWritingReview.passages(ranges, in: near).count == 1)
        // With a word between them: two.
        let words = "Alpha BETA and GAMMA delta." as NSString
        #expect(LampWritingReview.passages([words.range(of: "BETA"), words.range(of: "GAMMA")], in: words).count == 2)
    }

    @Test func aMarkAcrossParagraphsIsOnePassageInEach() {
        let text = "First paragraph here.\n\nSecond paragraph here.\n\n  \nThird."
        let ranges = [NSRange(location: 0, length: (text as NSString).length)]
        #expect(LampWritingReview.passages(ranges, in: text as NSString).count == 3)
    }

    @Test func aPlaceWordsWereTakenOutCountsOnlyApartFromAPassage() {
        let old = "Keep this. Drop this. Keep that."
        let new = "Keep this. Keep that."
        #expect(empty.markingAssistantChange(from: old, to: new).passageCount(in: new) == 1)
        let ranges = [NSRange(location: 0, length: 4), NSRange(location: 4, length: 0)]
        #expect(LampWritingReview.passages(ranges, in: "Keep this." as NSString).count == 1)
    }

    @Test func aPointDoesNotCarryAPassageOverABlankLine() {
        // From Codex's review: "A", a point on the blank line, "B".
        let ranges = [NSRange(location: 0, length: 1), NSRange(location: 2, length: 0), NSRange(location: 3, length: 1)]
        #expect(LampWritingReview.passages(ranges, in: "A\n\nB" as NSString).count == 2)
    }

    @Test func paragraphsPartWhateverTheLineEndings() {
        for text in ["First.\r\n\r\nSecond.", "First.\r\rSecond.", "First.\n\nSecond."] {
            let ranges = [NSRange(location: 0, length: (text as NSString).length)]
            #expect(LampWritingReview.passages(ranges, in: text as NSString).count == 2, "\(text.debugDescription)")
        }
        // A single line ending is not a paragraph's end.
        #expect(LampWritingReview.passages([NSRange(location: 0, length: 14)], in: "First.\r\nSecond" as NSString).count == 1)
    }

    /// The owner's screenshot (2026-12-04): a turn that wrote a tight list
    /// of four paragraph-long bullets, marked whole, with a ✓ beside every
    /// bullet on the page and "1 to Review" in the toolbar.
    @Test func aChangedListIsOnePassageInEachItem() {
        let old = "Let us pray.\n\nAmen."
        let bullets = [
            "- For those who mourn today, that they may know comfort and the nearness of the Lord who wept.",
            "- For the family gathered here, that grief may not cut them off from one another or from hope.",
            "- For all of us, that we may number our days and gain a heart of wisdom while we have them.",
            "- For the church, that she may hold the living and the dead in one communion of love.",
        ]
        let added = "Let us pray.\n\n" + bullets.joined(separator: "\n") + "\n\nAmen."
        #expect(empty.markingAssistantChange(from: old, to: added).passageCount(in: added) == 4)
        // The list there already, every bullet rewritten.
        let before = "Let us pray.\n\n" + [
            "- For the bereaved.", "- For the family.", "- For ourselves.", "- For the church.",
        ].joined(separator: "\n") + "\n\nAmen."
        let review = empty.markingAssistantChange(from: before, to: added)
        #expect(review.passageCount(in: added) == 4)
        #expect(review.drawing(in: added).passageCount == 4)
        // The same with `*` and `+` markers, and a numbered list.
        for marker in ["* ", "+ ", "1. "] {
            let other = added.replacingOccurrences(of: "\n- ", with: "\n" + marker)
            #expect(empty.markingAssistantChange(from: old, to: other).passageCount(in: other) == 4, "\(marker)")
        }
        // One range over the whole list, as a draw of marks joined would
        // hand it over.
        let whole = (added as NSString).range(of: bullets.joined(separator: "\n"))
        #expect(LampWritingReview.passages([whole], inMarkdown: added).count == 4)
    }

    @Test func aHeadingAndTheParagraphUnderItAreTwoPassages() {
        let text = "## A new heading\nAnd a new paragraph under it.\n\nKept."
        let review = empty.markingAssistantChange(from: "Kept.", to: text)
        #expect(review.passageCount(in: text) == 2)
    }

    @Test func aChangedTableIsOnePassageInEachCell() {
        let text = "Before.\n\n| Name | Role |\n|---|---|\n| Ruth | Gleaner |\n| Boaz | Kinsman |\n\nAfter."
        let table = (text as NSString).range(of: "| Name | Role |\n|---|---|\n| Ruth | Gleaner |\n| Boaz | Kinsman |")
        #expect(LampWritingReview.passages([table], inMarkdown: text).count == 6)
        // One row's two cells.
        let row = (text as NSString).range(of: "| Ruth | Gleaner |")
        #expect(LampWritingReview.passages([row], inMarkdown: text).count == 2)
        // A cell's words alone.
        let cell = (text as NSString).range(of: "Gleaner")
        #expect(LampWritingReview.passages([cell], inMarkdown: text).count == 1)
    }

    @Test func blocksPartPassagesButAnItemStillJoinsAcrossPunctuation() {
        let text = "- One TWO, THREE four.\n- Five SIX seven EIGHT."
        let source = text as NSString
        let ranges = ["TWO", "THREE", "SIX", "EIGHT"].map { source.range(of: $0) }
        // "TWO, THREE" is one; "SIX seven EIGHT" is two, with a word between.
        #expect(LampWritingReview.passages(ranges, inMarkdown: text).count == 3)
        // Paragraphs a blank line parts are still two.
        let paragraphs = "First paragraph here.\n\nSecond paragraph here."
        let all = NSRange(location: 0, length: (paragraphs as NSString).length)
        #expect(LampWritingReview.passages([all], inMarkdown: paragraphs).count == 2)
        // A soft line break inside one paragraph is not a block's end.
        let soft = "One line\nand the next."
        #expect(LampWritingReview.passages([NSRange(location: 0, length: (soft as NSString).length)], inMarkdown: soft).count == 1)
    }

    /// A place words were taken out is where the page shows it: before the
    /// next words, so at the end of an item's words it is the next item's.
    /// From Codex's review: counted with the item it was taken from, it
    /// was a second passage beside the one ✓ the page drew.
    @Test func aPlaceWordsWereTakenOutIsCountedWhereThePageShowsIt() {
        let old = "- First item. DeleteMe\n- Original item."
        let new = "- First item.\n- Replaced item."
        #expect(empty.markingAssistantChange(from: old, to: new).passageCount(in: new) == 1)
        let source = new as NSString
        let point = NSRange(location: NSMaxRange(source.range(of: "First item.")), length: 0)
        #expect(LampWritingReview.passages([point, source.range(of: "Replaced")], inMarkdown: new).count == 1)
        // Beside a change in its own item's words: two, one each.
        #expect(LampWritingReview.passages([source.range(of: "item."), point], inMarkdown: new).count == 2)
        // Before a blank line it stays after the words it follows.
        let paragraphs = "One two.\n\nThree." as NSString
        let end = NSRange(location: NSMaxRange(paragraphs.range(of: "two.")), length: 0)
        #expect(LampWritingReview.passages([paragraphs.range(of: "two"), end], inMarkdown: paragraphs as String).count == 1)
        // And at the end of the writing.
        let last = "- One.\n- Two." as NSString
        let tail = NSRange(location: last.length, length: 0)
        #expect(LampWritingReview.passages([last.range(of: "Two"), tail], inMarkdown: last as String).count == 1)
    }

    /// From Codex's review: a table straight under a paragraph line, whose
    /// head cells cmark places on that line, and a table that is only a
    /// head row.
    @Test func aTableHeadIsOnePassageInEachCellWhereverTheTableStands() {
        let old = "Introduction.\n| OldA | OldB |\n|---|---|\n| C | D |"
        let new = "Introduction.\n| NewA | NewB |\n|---|---|\n| C | D |"
        #expect(empty.markingAssistantChange(from: old, to: new).passageCount(in: new) == 2)
        let head = "| A | B |\n| --- | --- |"
        #expect(empty.markingAssistantChange(from: "", to: head).passageCount(in: head) == 2)
        #expect(LampWritingReview.passages([NSRange(location: 0, length: (head as NSString).length)], inMarkdown: head).count == 2)
        // A change to a row's closing bar alone is shown before the next
        // words, as a place: with the next row's change, one passage.
        let table = "| A | B |\n| --- | --- |\n| C | D |" as NSString
        let bar = NSRange(location: 8, length: 1)
        #expect(table.substring(with: bar) == "|")
        #expect(LampWritingReview.passages([bar, table.range(of: "C")], inMarkdown: table as String).count == 1)
    }

    @Test func nothingMarkedIsNothingToRead() {
        #expect(empty.passageCount(in: "Anything at all.") == 0)
    }
}

/// Anchoring every piece in the text being drawn changes nothing drawn.
struct LampWritingReviewAnchoredTests {
    @Test func anchoredDrawsWhatTheRecordDraws() {
        let empty = LampWritingReview(writingID: "w")
        // A draft written whole, then turns over it, then the writer's own
        // edit and a clear, so the pieces are anchored in several texts.
        let first = "One two three four.\n\nFive six seven eight.\n\nNine ten eleven."
        var review = empty.markingAssistantChange(from: "", to: first)
        let second = "One TWO three four.\n\nFive six SEVEN eight.\n\nNine ten eleven."
        review = review.markingAssistantChange(from: first, to: second)
        let third = "One TWO three, four.\n\nFive six SEVEN eight, nine.\n\nNine ten ELEVEN."
        review = review.markingAssistantChange(from: second, to: third)
        let typed = "One TWO three, four and more.\n\nFive six SEVEN eight, nine.\n\nNine ten ELEVEN."
        review = review.carryingWriterEdit(from: third, to: typed)
        let five = (typed as NSString).range(of: "Five")
        review = review.clearing(five, in: typed)
        let anchored = review.anchored(in: typed)
        #expect(anchored.located(in: typed) == review.located(in: typed))
        #expect(anchored.highlightedRanges(in: typed) == review.highlightedRanges(in: typed))
        #expect(anchored.passageCount(in: typed) == review.passageCount(in: typed))
        #expect(anchored.markedMarkdown(in: typed) == review.markedMarkdown(in: typed))
        #expect(anchored.restorable(in: typed) == review.restorable(in: typed))
        let ranges = review.highlightedRanges(in: typed)
        #expect(anchored.changes(in: typed, ranges: ranges) == anchored.changes(in: typed, ranges: ranges))
        #expect(anchored.changes(in: typed, ranges: ranges) == review.changes(in: typed, ranges: ranges))
        // Every piece found is anchored in this text now.
        let here = LampWritingReview.digest(of: typed)
        #expect(anchored.marks.flatMap(\.pieces).contains { $0.anchoredIn == here })
    }
}

/// The marks a range touches, found by position, are those trying each
/// mark finds, in the same order.
struct LampWritingReviewTouchIndexTests {
    @Test func theIndexFindsWhatTryingEveryMarkFinds() {
        var seed: UInt64 = 17
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        for _ in 0..<2000 {
            let located: [LampWritingReview.Located] = (0..<random(12)).map { _ in
                let ranges = (0..<(1 + random(3))).map { _ in NSRange(location: random(60), length: random(4) == 0 ? 0 : random(15)) }
                return LampWritingReview.Located(id: UUID(), ranges: ranges)
            }
            let index = LampWritingReview.TouchIndex(located)
            for _ in 0..<8 {
                let range = NSRange(location: random(70), length: random(3) == 0 ? 0 : random(20))
                let expected = located.filter { $0.ranges.contains { LampWritingReview.touches($0, range) } }
                #expect(index.touching(range).map(\.id) == expected.map(\.id))
            }
        }
    }
}

/// A drawing is what each call gives on its own.
struct LampWritingReviewDrawingTests {
    @Test func aDrawingIsEachCallsAnswer() {
        let empty = LampWritingReview(writingID: "w")
        let first = "One two three four.\n\nFive six seven eight.\n\nNine ten eleven."
        var review = empty.markingAssistantChange(from: "", to: first)
        let second = "One TWO three four.\n\nFive six SEVEN eight.\n\nNine ten eleven."
        review = review.markingAssistantChange(from: first, to: second)
        let typed = "One TWO three four, more.\n\nFive six SEVEN eight.\n\nNine ten eleven."
        review = review.carryingWriterEdit(from: second, to: typed)
        let drawing = review.drawing(in: typed)
        let ranges = review.highlightedRanges(in: typed)
        #expect(drawing.ranges == ranges)
        #expect(drawing.passageCount == review.passageCount(in: typed))
        #expect(drawing.markedMarkdown == review.markedMarkdown(in: typed))
        #expect(drawing.restorable == review.restorable(in: typed))
        #expect(drawing.changes == review.changes(in: typed, ranges: ranges))
        let bare = review.drawing(in: typed, forPlacing: false)
        #expect(bare.ranges == ranges && bare.markedMarkdown == nil && bare.changes.isEmpty)
    }
}

/// Passages are found in time that grows with the writing, and are the
/// passages a search of each whole join would find.
struct LampWritingReviewPassageCostTests {
    /// `passages` as it was, searching every join whole for a blank line.
    private static func searchingWhole(_ ranges: [NSRange], in text: NSString) -> [NSRange] {
        let blankLine = try! NSRegularExpression(pattern: "(?:\\r\\n|\\n|\\r(?!\\n))[ \\t]*(?:\\r\\n|\\n|\\r)")
        var parted: [NSRange] = []
        for range in ranges.sorted(by: { ($0.location, $0.length) < ($1.location, $1.length) }) {
            guard range.length > 0 else {
                parted.append(range)
                continue
            }
            var start = range.location
            let breaks = blankLine.matches(in: text as String, range: range).map(\.range)
            for gap in breaks + [NSRange(location: NSMaxRange(range), length: 0)] {
                let piece = NSRange(location: start, length: gap.location - start)
                if piece.length > 0, text.substring(with: piece).contains(where: { !$0.isWhitespace }) {
                    parted.append(piece)
                }
                start = NSMaxRange(gap)
            }
        }
        var joined: [NSRange] = []
        for range in parted {
            if let last = joined.last {
                let gapStart = NSMaxRange(last)
                let gap = range.location > gapStart
                    ? text.substring(with: NSRange(location: gapStart, length: range.location - gapStart)) : ""
                let end = max(gapStart, NSMaxRange(range))
                let span = NSRange(location: last.location, length: end - last.location)
                if !gap.contains(where: { $0.isLetter || $0.isNumber }),
                   blankLine.firstMatch(in: text as String, range: span) == nil {
                    joined[joined.count - 1] = span
                    continue
                }
            }
            joined.append(range)
        }
        return joined
    }

    @Test func passagesAreWhatSearchingEachJoinWholeFinds() {
        var seed: UInt64 = 29
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        // A letter outside the BMP too, two UTF-16 units a range can part.
        let pieces = ["a", "b", ",", ".", " ", "\t", "\n", "\r", "\r\n", "\n\n", " \n", "\n \n", "𝓐"]
        var joins = 0
        for _ in 0..<20000 {
            let text = (0..<(1 + random(30))).map { _ in pieces[random(pieces.count)] }.joined() as NSString
            let ranges = (0..<random(8)).map { _ -> NSRange in
                let location = random(text.length + 1)
                let length = random(4) == 0 ? 0 : random(text.length - location + 1)
                return NSRange(location: location, length: length)
            }
            let expected = Self.searchingWhole(ranges, in: text)
            #expect(LampWritingReview.passages(ranges, in: text) == expected, "\((text as String).debugDescription) \(ranges)")
            if expected.count < ranges.filter({ $0.length == 0 || text.substring(with: $0).contains(where: { !$0.isWhitespace }) }).count { joins += 1 }
        }
        // The cases join, not only part.
        #expect(joins > 2000, "joins: \(joins)")
    }

    /// A long list whose every item was changed is found by reading the
    /// text a bounded number of times over: searched whole at every join,
    /// the reading grew with the square of the list (2,500 items, 1.1 s).
    /// Counted, not timed: a clock read in a full run measured the run's
    /// load as well (it failed once so, 2026-12-03). Without blocks it is
    /// one long run of joins; with them, a passage in each item.
    @Test func aLongChangedListIsFoundReadingItAFewTimesOver() {
        func list(_ items: Int) -> (NSString, [NSRange]) {
            var text = ""
            var ranges: [NSRange] = []
            for item in 0..<items {
                text += "- "
                let word = "changed\(item)"
                ranges.append(NSRange(location: (text as NSString).length, length: (word as NSString).length))
                text += word + "\n"
            }
            return (text as NSString, ranges)
        }
        for items in [1_000, 8_000] {
            let (text, ranges) = list(items)
            var read = 0
            let found = LampWritingReview.passages(ranges, in: text, reading: { read += $0 })
            #expect(found.count == 1)
            // Each item is read as a range, as a piece of it, and with the
            // gap before it where it joins: under three times the text, held
            // to four, where searched whole it would be hundreds of times.
            #expect(read <= 4 * text.length, "\(items) items: \(read) units read of \(text.length)")
            read = 0
            let blocks = LampWritingReview.passageBlocks(of: text as String)
            let perItem = LampWritingReview.passages(ranges, in: text, blocks: blocks, reading: { read += $0 })
            #expect(perItem.count == ranges.count)
            #expect(read <= 4 * text.length, "\(items) items in blocks: \(read) units read of \(text.length)")
        }
    }
}
