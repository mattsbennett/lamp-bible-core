#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import Testing
@testable import LampModuleKit

/// The book resolver never splits a Character (record 0090's grapheme
/// rule): a span's start inside one moves back and its end forward, and a
/// footnote or page marker inside one is drawn at its end, alike in
/// `resolve`, the citations it is read for (`placedCitations`,
/// `drawnCitations`) and the projection. Drawn by raw code points, a span
/// ending between an e and its acute styled half a letter and a marker
/// there parted the two.
struct LampBookTextGraphemeTests {
    /// "café au lait", its é decomposed: e (3), acute (4), space (5).
    private static let cafe = "cafe\u{301} au lait"
    /// "בְּרֵאשִׁית בָּרָא", pointed: בְּ 0..<3, רֵ 3..<5, א 5..<6, שִׁ 6..<9,
    /// י 9..<10, ת 10..<11, space 11..<12, בָּ 12..<15, רָ 15..<17, א 17..<18.
    private static let hebrew = "\u{5D1}\u{5B0}\u{5BC}\u{5E8}\u{5B5}\u{5D0}\u{5E9}\u{5C1}\u{5B4}\u{5D9}\u{5EA} \u{5D1}\u{5B8}\u{5BC}\u{5E8}\u{5B8}\u{5D0}"

    private func annotation(_ type: String, _ start: Int, _ end: Int, _ data: LampBookAnnotationData? = nil) -> LampBookAnnotation {
        LampBookAnnotation(type: type, start: start, end: end, data: data)
    }

    private func resolve(_ text: String, _ annotations: [LampBookAnnotation] = [], _ references: [LampBookFootnoteReference] = []) -> AttributedString {
        LampBookTextResolver.resolve(
            LampBookAnnotatedText(text: text, annotations: annotations, footnoteReferences: references),
            footnoteNumbers: ["n": 1]
        )
    }

    /// The code points of each run `key` marks, in order: read as code
    /// points, since a run's Characters round a start inside one back.
    private func marked<K: AttributedStringKey>(_ key: K.Type, in value: AttributedString) -> [[Unicode.Scalar]] {
        value.runs[key].compactMap { attribute, range in
            attribute == nil ? nil : Array(value[range].unicodeScalars)
        }
    }

    private func scalars(_ value: AttributedString) -> [Unicode.Scalar] {
        Array(value.unicodeScalars)
    }

    private func scalars(_ text: String, _ range: Range<Int>) -> [Unicode.Scalar] {
        Array(Array(text.unicodeScalars)[range])
    }

    @Test func aRangeCoversEveryCharacterItTouches() {
        let offsets = LampVerseOffsets(Self.cafe)
        #expect(offsets.characterRange(around: 0..<4) == 0..<5)
        #expect(offsets.characterRange(around: 4..<8) == 3..<8)
        #expect(offsets.characterRange(around: 4..<4) == 3..<5)
        #expect(offsets.characterRange(around: 3..<5) == 3..<5)
        #expect(offsets.characterRange(around: 0..<99) == nil)
    }

    // MARK: A decomposed é

    @Test func aSpanEndingInsideADecomposedLetterStylesTheWholeLetter() {
        let value = resolve(Self.cafe, [annotation("bold", 0, 4)])
        #expect(marked(AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self, in: value)
            == [scalars(Self.cafe, 0..<5)])
    }

    @Test func aSpanStartingInsideADecomposedLetterStylesTheWholeLetter() {
        let value = resolve(Self.cafe, [annotation("footnote", 4, 8, LampBookAnnotationData(footnoteID: "n"))])
        #expect(marked(LampBookTextAttributes.Footnote.self, in: value) == [scalars(Self.cafe, 3..<8)])
    }

    @Test func aMarkerInsideADecomposedLetterIsDrawnAfterIt() {
        let footnote = resolve(Self.cafe, [], [LampBookFootnoteReference(id: "n", offset: 4)])
        #expect(scalars(footnote) == Array("cafe\u{301}[1] au lait".unicodeScalars))
        let page = resolve(Self.cafe, [annotation("page", 4, 4, LampBookAnnotationData(pageNumber: "2"))])
        #expect(scalars(page) == Array("cafe\u{301} [p. 2] au lait".unicodeScalars))
    }

    // MARK: Pointed Hebrew

    @Test func aSpanEndingInsidePointedHebrewCoversTheWholeLetter() {
        let value = resolve(Self.hebrew, [annotation("footnote", 0, 7, LampBookAnnotationData(footnoteID: "n"))])
        #expect(marked(LampBookTextAttributes.Footnote.self, in: value) == [scalars(Self.hebrew, 0..<9)])
    }

    @Test func aSpanStartingInsidePointedHebrewCoversTheWholeLetter() {
        let value = resolve(Self.hebrew, [annotation("scripture", 13, 18, LampBookAnnotationData(startReference: 1_001_001))])
        #expect(marked(LampBookTextAttributes.Scripture.self, in: value) == [scalars(Self.hebrew, 12..<18)])
    }

    @Test func aMarkerInsidePointedHebrewIsDrawnAfterTheLetter() {
        let value = resolve(Self.hebrew, [], [LampBookFootnoteReference(id: "n", offset: 1)])
        #expect(scalars(value) == scalars(Self.hebrew, 0..<3) + Array("[1]".unicodeScalars) + scalars(Self.hebrew, 3..<18))
    }

    // MARK: The mirrors agree

    /// A marker inside בָּ (13, drawn at 15) and a passage starting inside it
    /// (14, drawn from 12): placed by raw offsets the marker came first;
    /// drawn, the passage does. The citations follow the drawing.
    @Test func citationsArePlacedWhereTheyAreDrawn() {
        let content = LampBookAnnotatedText(
            text: Self.hebrew,
            annotations: [annotation("scripture", 14, 18, LampBookAnnotationData(startReference: 1_001_001))],
            footnoteReferences: [LampBookFootnoteReference(id: "n", offset: 13)]
        )
        let expected: [LampBookTextResolver.DrawnCitation] = [.passages([LampBookPassage(start: 1_001_001)]), .footnote("n")]
        #expect(LampBookTextResolver.resolvedCitations(in: content) == expected)
        #expect(LampBookTextResolver.placedCitations(in: content) == expected)
        #expect(LampBookTextResolver.drawnCitations(in: content) == expected)
    }

    /// Two footnote spans that touch only inside a Character overlap once
    /// widened, so the citations are read from what is drawn.
    @Test func spansMeetingInsideALetterOverlapAsDrawn() {
        let content = LampBookAnnotatedText(text: Self.cafe, annotations: [
            annotation("footnote", 0, 4, LampBookAnnotationData(footnoteID: "a")),
            annotation("footnote", 4, 8, LampBookAnnotationData(footnoteID: "b")),
        ])
        #expect(LampBookTextResolver.placedCitations(in: content) == nil)
    }

    /// Placed by the bounds, the citations are what `resolve` draws, over
    /// generated texts of letters with marks, spans and markers anywhere in
    /// them: declined, so resolved, exactly where two widened spans of one
    /// kind overlap.
    @Test func placingByTheBoundsIsWhatTheResolverDrawsWithMarks() {
        var state: UInt64 = 0x5eed_0090
        func next(_ range: ClosedRange<Int>) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int((state >> 33) % UInt64(range.count))
        }
        let pieces = ["a", " ", "e\u{301}", "\u{5D1}\u{5B8}\u{5BC}", "\u{5E9}\u{5C1}\u{5B4}"]
        var accepted = 0, declined = 0
        for _ in 0..<4_000 {
            let text = (0..<next(0...6)).map { _ in pieces[next(0...4)] }.joined()
            let offsets = LampVerseOffsets(text)
            let length = offsets.scalarCount
            let annotations = (0..<next(0...5)).map { _ -> LampBookAnnotation in
                let start = next(0...max(length, 0))
                let end = start + next(0...4)
                return next(0...1) == 0
                    ? annotation("footnote", start, end, LampBookAnnotationData(footnoteID: ["a", "b", "c"][next(0...2)]))
                    : annotation("scripture", start, end, LampBookAnnotationData(startReference: [1_001_001, 43_003_016][next(0...1)]))
            }
            let references = (0..<next(0...3)).map { _ in LampBookFootnoteReference(id: ["a", "b", "c"][next(0...2)], offset: next(0...length)) }
            let content = LampBookAnnotatedText(text: text, annotations: annotations, footnoteReferences: references)
            func overlap(_ type: String) -> Bool {
                let spans = annotations.filter { $0.type == type }
                    .compactMap { LampBookTextResolver.coveredScalars($0.start, $0.end, in: offsets) }
                return spans.indices.contains { i in spans.indices.contains { j in i < j && spans[i].overlaps(spans[j]) } }
            }
            let placed = LampBookTextResolver.placedCitations(in: content)
            #expect((placed == nil) == (overlap("footnote") || overlap("scripture")), "\(content)")
            if let placed {
                accepted += 1
                #expect(placed == LampBookTextResolver.resolvedCitations(in: content), "\(content)")
            } else {
                declined += 1
            }
        }
        #expect(accepted > 1_000 && declined > 200, "\(accepted) accepted, \(declined) declined")
    }

    /// The projection keeps each span and marker where `resolve` draws it.
    @Test func theProjectionWidensAsTheResolverDoes() throws {
        let json = #"""
        [{"type": "paragraph", "content": {"text": "café au lait",
          "annotations": [{"type": "bold", "start": 0, "end": 4}, {"type": "page", "start": 4, "end": 4, "data": {"pageNum": "2"}}],
          "footnote_refs": [{"id": "n", "offset": 4}]}}]
        """#
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: Data(json.utf8))
        let projection = LampBookDrawnText.projection(of: blocks, figures: .asParts)
        #expect(projection.annotations.map { [$0.start, $0.end] } == [[0, 5], [5, 5]])
        #expect(projection.footnoteReferences.map(\.offset) == [5])
    }

    /// A named page whose span starts inside é: `resolve` draws its marker
    /// after the é, and so does the projection, whose span keeps the printed
    /// label from there. Widened back, the projection drew it before the é.
    /// Found by Codex.
    @Test func aPageSpanStartingInsideALetterIsMarkedAsTheTextAloneMarksIt() throws {
        let json = #"[{"type": "paragraph", "content": {"text": "éx", "annotations": [{"type": "page", "start": 1, "end": 3, "data": {"pageNum": "7"}}]}}]"#
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: Data(json.utf8))
        let alone = LampBookTextResolver.resolve(try #require(blocks[0].content), footnoteNumbers: [:])
        #expect(scalars(alone) == Array("e\u{301} [p. 7] x".unicodeScalars))
        let projection = LampBookDrawnText.projection(of: blocks, figures: .asParts)
        #expect(projection.annotations.map { [$0.start, $0.end] } == [[2, 3]])
        #expect(LampBookTextResolver.resolve(projection, footnoteNumbers: [:]) == alone)
    }

    /// A paragraph ending in a carriage return, joined to the next by line
    /// feeds, made one CRLF Character across the join, so the marker at the
    /// paragraph's end moved past the first line feed. A join never fuses
    /// with the words either side of it. Found by Codex.
    @Test func aJoinNeverFusesWithTheWordsBesideIt() throws {
        let json = #"""
        [{"type": "paragraph", "content": {"text": "a\r", "footnote_refs": [{"id": "n", "offset": 2}]}},
         {"type": "paragraph", "content": {"text": "b"}}]
        """#
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: Data(json.utf8))
        let projection = LampBookDrawnText.projection(of: blocks, figures: .asParts)
        let drawn = LampBookTextResolver.resolve(projection, footnoteNumbers: ["n": 1])
        #expect(scalars(drawn) == Array("a\r[1]\u{2028}\nb".unicodeScalars))
    }

    /// A row whose first cell is in column 1 opens on a cell separator with
    /// nothing to its left; a cell starting with a mark took the separator's
    /// last space as its letter. The separator's last edge is a tab there.
    /// Found by Codex.
    @Test func aLeadingCellSeparatorNeverFusesWithTheCellAfterIt() throws {
        let json = #"[{"type": "table", "columnCount": 2, "rows": [{"cells": [{"column": 1, "content": {"text": "́b", "annotations": [{"type": "bold", "start": 0, "end": 2}]}}]}]}]"#
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: Data(json.utf8))
        let projection = LampBookDrawnText.projection(of: blocks, figures: .asParts)
        #expect(Array(projection.text.unicodeScalars) == Array(" \u{200E}\u{2502}\u{200E}\t\u{301}b".unicodeScalars))
        #expect(projection.annotations.map { [$0.start, $0.end] } == [[5, 7]])
    }

    /// A cell's line break, flattened to a space before a mark, made the
    /// space the mark's letter, so a span starting at the mark widened back
    /// over it. Flattened to a tab there, it stays its own Character. Found
    /// by Codex.
    @Test func aCellsFlattenedBreakNeverFusesWithAMark() throws {
        #expect(Array(LampBookDrawnText.onOneLine("a\n\u{301}b").unicodeScalars) == Array("a\t\u{301}b".unicodeScalars))
        #expect(LampBookDrawnText.onOneLine("a\nb") == "a b")
        let json = #"[{"type": "table", "columnCount": 1, "rows": [{"cells": [{"column": 0, "content": {"text": "a\ńb", "annotations": [{"type": "bold", "start": 2, "end": 4}]}}]}]}]"#
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: Data(json.utf8))
        #expect(LampBookDrawnText.projection(of: blocks, figures: .asParts).annotations.map { [$0.start, $0.end] } == [[2, 4]])
    }

    /// A figure's stored words hold its table's separators in whatever form
    /// the projection wrote them; search takes every form out, a tab-edged
    /// one too, so no bar reaches the index. Found by Codex.
    @Test func searchTakesOutEveryFormOfACellSeparator() throws {
        let figure: [String: Any] = ["type": "figure", "title": "T", "children": [
            ["type": "table", "columnCount": 3, "rows": [["cells": [
                ["column": 0, "content": ["text": "a"]], ["column": 1, "content": ["text": "\u{301}b"]], ["column": 2, "content": ["text": "c"]],
            ]]]],
        ]]
        let stored = LampBookStoredContent.blocks([figure]).stored
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: stored))
        let content = try #require(blocks.first?.content?.text)
        #expect(content.unicodeScalars.contains("\u{2502}"))
        let words = LampBookDrawnText.text(of: blocks)
        #expect(!words.unicodeScalars.contains("\u{2502}") && !words.unicodeScalars.contains("\u{200E}"), "\(words.debugDescription)")
    }

    /// Resolving the projection draws what resolving each text and joining
    /// them does, over generated paragraphs and table rows of letters with
    /// marks, carriage returns and bare marks, with page spans and points,
    /// bold spans and footnote markers anywhere in them: the page spans
    /// starting inside a Character and the joins that would fuse included,
    /// rows whose first cell is in a later column, cells opening on a mark
    /// or a zero-width joiner, and cells broken over lines with a mark after
    /// the break. A figure holding each table is stored as the compiler
    /// stores it, and its search words hold no separator's bar.
    @Test func resolvingTheProjectionDrawsWhatResolvingEachTextDoesWithMarks() throws {
        var state: UInt64 = 0x0090_0b0c
        func next(_ range: ClosedRange<Int>) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int((state >> 33) % UInt64(range.count))
        }
        let pieces = ["a", " ", "e\u{301}", "\u{301}", "\u{5D1}\u{5B8}\u{5BC}", "\r", "x", "\u{200D}", "\n\u{301}", "\n"]
        func content() -> [String: Any] {
            let text = (0..<next(1...5)).map { _ in pieces[next(0...9)] }.joined()
            let length = text.unicodeScalars.count
            var annotations: [[String: Any]] = []
            for _ in 0..<next(0...3) {
                let start = next(0...length)
                switch next(0...3) {
                case 0: annotations.append(["type": "page", "start": start, "end": min(start + next(1...3), length + 1), "data": ["pageNum": "7"]])
                case 1: annotations.append(["type": "page", "start": start, "end": start, "data": ["pageNum": "8"]])
                case 2: annotations.append(["type": "page", "start": start, "end": start + next(1...2)])
                default: annotations.append(["type": "bold", "start": start, "end": start + next(1...3)])
                }
            }
            let references = (0..<next(0...2)).map { _ in ["id": "n", "offset": next(0...length)] as [String: Any] }
            return ["text": text, "annotations": annotations, "footnote_refs": references]
        }
        func row() -> [String: Any] {
            // One to three cells in columns 0 to 2, so a row may open in a
            // later column, on a leading separator.
            let columns = (0...2).filter { _ in next(0...1) == 0 }
            return ["cells": (columns.isEmpty ? [next(1...2)] : columns).map { ["column": $0, "content": content()] as [String: Any] }]
        }
        var altered = 0, pagesInside = 0, laterFirstCells = 0, figures = 0
        for _ in 0..<1_500 {
            let objects: [[String: Any]] = (0..<next(1...3)).map { _ in
                next(0...2) == 0
                    ? ["type": "table", "columnCount": 3, "rows": (0..<next(1...2)).map { _ in row() }]
                    : ["type": "paragraph", "content": content()]
            }
            let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: objects))
            let numbers = ["n": 1]
            let empty = LampBookAnnotatedText(text: "")
            var expected = AttributedString()
            var raw = ""
            var pending = ""
            let drawn = blocks
                .map { LampBookDrawnText.lines(of: $0, figures: .asParts).map { $0.filter { $0.text != empty } }.filter { !$0.isEmpty } }
                .filter { !$0.isEmpty }
            for (blockIndex, lines) in drawn.enumerated() {
                if blockIndex > 0 { pending += LampBookDrawnText.blockSeparator }
                for (lineIndex, line) in lines.enumerated() {
                    if lineIndex > 0 { pending += LampBookDrawnText.lineSeparator }
                    var column = 0
                    for field in line {
                        for _ in 0..<max(field.column - column, 0) { pending += LampBookDrawnText.cellSeparator }
                        column = field.column
                        let words = field.isCell ? LampBookDrawnText.onOneLine(field.text.text) : field.text.text
                        if field == line.first, field.column > 0 { laterFirstCells += 1 }
                        // Flattened on one line, a cell keeps every Character
                        // boundary it had: a space written for a break never
                        // becomes a mark's letter.
                        #expect(LampVerseCrossReferences.characterBoundaries(in: field.text.text)
                            .isSubset(of: LampVerseCrossReferences.characterBoundaries(in: words)), "\(field.text.text.debugDescription)")
                        let join = LampBookDrawnText.inserted(pending, after: raw.last, before: words.first)
                        if join != pending { altered += 1 }
                        pending = ""
                        expected += AttributedString(join)
                        raw += join
                        let offsets = LampVerseOffsets(words)
                        pagesInside += field.text.annotations.filter {
                            $0.type == "page" && $0.end > $0.start && $0.start < offsets.scalarCount && !offsets.isCharacterBoundary(scalar: $0.start)
                        }.count
                        expected += LampBookTextResolver.resolve(
                            LampBookAnnotatedText(text: words, annotations: field.text.annotations, footnoteReferences: field.text.footnoteReferences),
                            footnoteNumbers: numbers
                        )
                        raw += words
                    }
                }
            }
            let projection = LampBookDrawnText.projection(of: blocks, figures: .asParts)
            #expect(projection.text == raw)
            let resolved = LampBookTextResolver.resolve(projection, footnoteNumbers: numbers)
            #expect(Self.drawn(resolved) == Self.drawn(expected), "\(objects)")
            #if canImport(Darwin)
            #expect(resolved == expected, "\(objects)")
            #endif
            for table in objects where table["type"] as? String == "table" {
                let stored = LampBookStoredContent.blocks([["type": "figure", "title": "T", "children": [table]] as [String: Any]]).stored
                let figure = try JSONDecoder().decode([LampBookContentBlock].self, from: JSONSerialization.data(withJSONObject: stored))
                let words = LampBookDrawnText.text(of: figure)
                #expect(!words.unicodeScalars.contains("\u{2502}"), "\(words.debugDescription)")
                figures += 1
            }
        }
        #expect(altered > 50 && pagesInside > 50 && laterFirstCells > 50 && figures > 200,
                "\(altered) joins altered, \(pagesInside) pages inside a letter, \(laterFirstCells) rows opening late, \(figures) figures")
    }

    /// A translation's note is widened before it reaches the resolver, which
    /// now widens too: the two draw alike.
    @Test func aWidenedNoteDrawsAsTheResolverWidensIt() {
        let content = LampBookAnnotatedText(text: Self.hebrew, annotations: [
            annotation("italic", 1, 7), annotation("scripture", 13, 14, LampBookAnnotationData(startReference: 1_001_001)),
        ])
        let widened = LampTranslationNoteText.widened(content)
        #expect(widened.annotations.map { [$0.start, $0.end] } == [[0, 9], [12, 15]])
        #expect(LampBookTextResolver.resolve(content, footnoteNumbers: [:]) == LampBookTextResolver.resolve(widened, footnoteNumbers: [:]))
    }

    // MARK: Fixtures on boundaries draw as before

    /// Every annotated text of the commentary examples, resolved, digested:
    /// pinned from the resolver before the rule, so a text whose offsets all
    /// fall between Characters draws exactly as it did. Every one does.
    @Test func fixturesOnBoundariesDrawAsBefore() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var drawn = ""
        var texts = 0
        for name in ["commentary_rich_example", "commentary_example", "commentary_simple_example"] {
            let data = try Data(contentsOf: root.appendingPathComponent("Schemas/\(name).json"))
            for content in Self.annotatedTexts(in: try JSONSerialization.jsonObject(with: data)) {
                let boundaries = LampVerseCrossReferences.characterBoundaries(in: content.text)
                let length = content.text.unicodeScalars.count
                let offsets = content.annotations.flatMap { [$0.start, $0.end] } + content.footnoteReferences.map(\.offset)
                #expect(offsets.allSatisfy { $0 < 0 || $0 > length || boundaries.contains($0) }, "\(content)")
                drawn += Self.canonical(LampBookTextResolver.resolve(content, footnoteNumbers: [:], containingKind: "commentary"))
                drawn += "\n\n"
                texts += 1
            }
        }
        let digest = SHA256.hash(data: Data(drawn.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(texts == 10)
        // Re-pinned when a link target gained `entry` (lexicon 3.1, C1): its
        // description gained ", entry: nil", and with that taken out the
        // drawing is the old pin's byte for byte.
        #expect(digest == "cc71a30d2f68c77d0488d7bdd80b623447d1bc3bed1eaf21f337d127cce226c0", "digest \(digest)")
    }

    private static func annotatedTexts(in value: Any) -> [LampBookAnnotatedText] {
        if let object = value as? [String: Any] {
            var found: [LampBookAnnotatedText] = []
            if object["text"] is String, object["annotations"] != nil || object["footnote_refs"] != nil,
               let encoded = try? JSONSerialization.data(withJSONObject: object),
               let text = try? JSONDecoder().decode(LampBookAnnotatedText.self, from: encoded) {
                found.append(text)
            }
            for key in object.keys.sorted() { found += annotatedTexts(in: object[key]!) }
            return found
        }
        if let array = value as? [Any] { return array.flatMap(annotatedTexts(in:)) }
        return []
    }

    /// A run as it is drawn: its code points and its attributes.
    private struct DrawnRun: Equatable {
        let scalars: [Unicode.Scalar]
        let attributes: AttributeContainer
    }

    /// What a text draws, run by run. Compared rather than the texts
    /// themselves because Linux's Foundation (Swift 6.4.3) finds two
    /// texts unequal whose every run has the same code points and
    /// attributes: a resolved text is unequal there even to its own runs put
    /// back together. Apple's agrees with this comparison.
    private static func drawn(_ value: AttributedString) -> [DrawnRun] {
        value.runs.map { DrawnRun(scalars: Array(value[$0.range].unicodeScalars), attributes: $0.attributes) }
    }

    /// Each run's code points and every attribute the resolver sets.
    private static func canonical(_ value: AttributedString) -> String {
        value.runs.map { run in
            let words = value[run.range].unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            let attributes: [String] = [
                run.inlinePresentationIntent.map { "intent \($0.rawValue)" },
                run.link.map { "link \($0.absoluteString)" },
                run.bookFootnote.map { "footnote \($0.id) \($0.number.map(String.init) ?? "-") \($0.isMarker)" },
                run.bookScripture.map { "scripture \($0.start) \($0.end.map(String.init) ?? "-")" },
                run.bookScriptureTarget.map { "scripture target \($0)" },
                run.bookLinkTarget.map { "link target \($0)" },
                run.bookOriginalLanguage.map { "original \($0)" },
                run.bookUnderline.map { "underline \($0)" },
                run.bookSmallCaps.map { "smallcaps \($0)" },
                run.bookPage.map { "page \($0)" },
            ].compactMap { $0 }
            return ([words] + attributes).joined(separator: " | ")
        }.joined(separator: "\n")
    }
}
