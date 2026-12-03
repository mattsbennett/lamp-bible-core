import Foundation
import Testing
@testable import LampCore

/// The validator's whole answer for decks that trip as many of its checks as
/// practical, held line for line: every issue's severity, path and message,
/// in order. Written from the validator before it was split into a check
/// per deck, slide and block (record 0100), so the split could be shown to
/// lose, reorder and reword nothing. A change to a rule changes this file on
/// purpose; anything else that changes it is a regression.
///
/// On a mismatch the validator's answer is written to the temporary
/// directory, to diff.
struct LampPresentationDeckValidatorPinTests {
    static let expectationURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/LampPresentationDeckValidatorPin.txt")

    @Test func theValidatorsAnswerIsPinned() throws {
        let actual = try Self.decks().enumerated().map { index, deck in
            (["# deck \(index)"] + LampPresentationDeckValidator.validate(deck).map(Self.line)).joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
        let expected = (try? String(contentsOf: Self.expectationURL, encoding: .utf8)) ?? ""
        let actualURL = FileManager.default.temporaryDirectory.appendingPathComponent("LampPresentationDeckValidatorPin.actual.txt")
        if actual != expected {
            try? actual.write(to: actualURL, atomically: true, encoding: .utf8)
        }
        let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let expectedLines = expected.split(separator: "\n", omittingEmptySubsequences: false)
        let first = Array(zip(actualLines, expectedLines)).firstIndex { $0 != $1 } ?? min(actualLines.count, expectedLines.count)
        #expect(
            actual == expected,
            "the validator's answer is at \(actualURL.path); first difference at line \(first + 1): expected \(first < expectedLines.count ? String(expectedLines[first]) : "nothing"), got \(first < actualLines.count ? String(actualLines[first]) : "nothing")"
        )
    }

    /// Enough of the checks are reached for the pin to mean something.
    @Test func thePinnedDecksTripManyChecks() throws {
        let issues = try Self.decks().flatMap { LampPresentationDeckValidator.validate($0) }
        #expect(Set(issues.map(\.message)).count >= 110, "\(Set(issues.map(\.message)).count)")
        #expect(issues.contains { $0.severity == .error } && issues.contains { $0.severity == .warning })
    }

    static func line(_ issue: LampPresentationDeckIssue) -> String {
        "\(issue.severity.rawValue)\t\(issue.path)\t\(issue.message.replacingOccurrences(of: "\n", with: "\\n"))"
    }

    // MARK: - The decks

    static func decks() throws -> [LampPresentationDeck] {
        [try brokenDeck(), try fullDeck()]
    }

    /// Fields a Lamp can't read, set in the deck's JSON: the validator is
    /// asked of a deck as decoded, which is where they come from.
    static func patched(_ deck: LampPresentationDeck, _ replacements: [(String, String)]) throws -> LampPresentationDeck {
        var text = String(decoding: try JSONEncoder().encode(deck), as: UTF8.self)
        for (marker, replacement) in replacements {
            #expect(text.contains(marker), "no \(marker)")
            text = text.replacingOccurrences(of: marker, with: replacement)
        }
        return try LampPresentationDeckStore.decodeUnvalidated(Data(text.utf8))
    }

    static func block(
        _ id: String, _ kind: LampPresentationBlockKind, _ text: String = "",
        _ change: (inout LampPresentationBlock) -> Void = { _ in }
    ) -> LampPresentationBlock {
        var block = LampPresentationBlock(id: id, kind: kind, text: text)
        change(&block)
        return block
    }

    static func frame(
        _ name: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
        backing: LampPresentationFrameBacking? = nil, rule: LampPresentationFrameRule? = nil, sizeWith: String? = nil
    ) -> LampPresentationFrame {
        .init(name: name, x: x, y: y, width: width, height: height, backing: backing, rule: rule, sizeWith: sizeWith)
    }

    /// Every deck-wide check that a deck with no slides can trip.
    static func brokenDeck() throws -> LampPresentationDeck {
        let deck = LampPresentationDeck(
            schemaVersion: 7,
            id: "  ",
            title: "",
            source: .init(kind: .scripture, id: " "),
            theme: .init(
                id: "",
                backgroundColor: "black",
                foregroundColor: "#FFF",
                accentColor: "#12345G",
                typeface: " ",
                headingTypeface: "\n",
                highlights: ["": "#FFFFFF", "sky": "blue", "#FF0000": "#FF0000"]
            ),
            slides: [],
            speakerNotesSource: .manuscript
        )
        // Its type, unreadable: not an object.
        return try patched(deck, [(#""typeface":" ""#, #""typeface":" ","type":"bold""#)])
    }

    /// A readable deck whose slides and blocks trip the per-slide and
    /// per-block checks, each slide set for a few.
    static func fullDeck() throws -> LampPresentationDeck {
        var theme = LampPresentationTheme(
            id: "dim",
            backgroundColor: "#202020",
            foregroundColor: "#505050",
            accentColor: "#303030",
            highlights: ["dim": "#282828", "gold": "#F59E0B", "#00FF00": "#00FF00"]
        )
        theme.type = .init(
            heading: .init(weight: "thin", textCase: "shouting", tracking: 0.9),
            body: .init(textCase: "uppercase", tracking: 0.1, leading: 0.9),
            citation: .init(weight: "black", leading: 0.2),
            scale: 9
        )
        let chart = LampPresentationChart(source: .init(strongs: "G26", translationID: "BSB"), by: .book)
        let picture = { (id: String) in
            block(id, .image) { $0.assetPath = "Assets/\(id).jpg"; $0.altText = id }
        }
        let behind = { (id: String) in
            block(id, .image) { $0.assetPath = "Assets/\(id).jpg"; $0.altText = id; $0.placement = .background }
        }
        // Frame b's sizeWith, unreadable, patched in below (record 0142).
        let two = LampPresentationComposition(frames: [
            frame("a", 0.05, 0.1, 0.4, 0.8), frame("b", 0.5, 0.1, 0.4, 0.8, sizeWith: "@unreadable-size-with"),
        ])
        let held = LampPresentationComposition(frames: [
            frame("words", 0.05, 0.1, 0.35, 0.35),
            frame("chart", 0.5, 0.1, 0.42, 0.75, backing: .init(form: "glass", fit: "frame", opacity: 4), rule: .init(weight: 16)),
            frame("over", 0.6, 0.3, 0.3, 0.3),
        ])
        let longBody = (1...40).map { "A line of body text that goes on, number \($0)" }.joined(separator: "\n")

        var slides: [LampPresentationSlide] = []
        func add(_ id: String, _ layout: LampPresentationSlideLayout, _ blocks: [LampPresentationBlock],
                 _ change: (inout LampPresentationSlide) -> Void = { _ in }) {
            var slide = LampPresentationSlide(id: id, layout: layout, blocks: blocks)
            change(&slide)
            slides.append(slide)
        }

        // 0: no ID, no blocks, notes too long.
        add(" ", .titleAndBody, []) { $0.speakerNotes = String(repeating: "n", count: 5_001) }
        // 1, 2: one ID twice.
        add("dup", .title, [block("t1", .title, "One")])
        add("dup", .title, [block("t2", .title, "Two")])
        // 3: an arranged slide whose frames contradict its attribution,
        // with a block in a frame it doesn't draw.
        add("attributed", .twoColumn, [
            block("m", .subtitle, "Matthew") { $0.frame = "a" },
            block("l", .subtitle, "Luke") { $0.frame = "b" },
            block("mq", .quotation, "Blessed are the poor in spirit") { $0.frame = "a" },
            block("mc", .citation, "Matthew 5:3") { $0.frame = "b" },
            block("lq", .quotation, "Blessed are you who are poor") { $0.frame = "b" },
            block("lc", .citation, "Luke 6:20") { $0.frame = "a" },
            block("stray", .body, "Strayed") { $0.frame = "nowhere" },
        ]) { $0.composition = two; $0.variant = .comparison }
        // 4: a held chart on a glass it can't read, a rule, an overlapping
        // frame, a picture behind, a caption, and a picture a frame can't hold.
        add("held", .titleAndBody, [
            block("ht", .title, "Heading") { $0.frame = "words" },
            block("hb", .body, "Words.") { $0.figure = .timeline; $0.frame = "words" },
            block("hc", .chart, "Love by book") { $0.chart = chart; $0.frame = "chart"; $0.emphasis = [.init(text: "Love")] },
            block("hcap", .caption, "Counted in the BSB") { $0.frame = "elsewhere" },
            behind("hbg"),
            block("hpic", .image) { $0.assetPath = "Assets/q.jpg"; $0.altText = "Q"; $0.frame = "over" },
            block("hover", .body, "Over the chart") { $0.frame = "over" },
        ]) { $0.composition = held; $0.revealsEmphasis = true }
        // 5: a layout that draws no picture; a picture behind with a frame.
        add("undrawn", .title, [block("ut", .title, "Title"), picture("upic"), behind("ubg")]) {
            $0.blocks[2].frame = "a"
        }
        // 6: two passages sharing one citation; typed quotation marks.
        add("shared", .scripture, [
            block("s1", .scripture, "\u{201C}In the beginning\u{201D}"),
            block("s2", .scripture, "And the earth was without form"),
            block("sc", .citation, "Genesis 1:1-2"),
        ])
        // 7: an over-full slide, a long title and a dense body, a variant
        // its layout has no form of.
        add("crowded", .titleAndBody, [
            block("ct", .title, String(repeating: "A title that runs long ", count: 5)),
            block("cb", .body, longBody),
        ]) { $0.variant = .word }
        // 8: a comparison of one column; a ground no ink reads on.
        add("compared", .twoColumn, [
            block("ch", .subtitle, "Only"),
            block("cbody", .body, "One column"),
        ]) { $0.variant = .comparison; $0.backgroundColor = "#777777" }
        // 9: a ground that isn't a colour; a slide theme with faults.
        add("themed", .title, [block("th", .title, "Themed")]) {
            $0.backgroundColor = "grey"
            $0.theme = .init(
                foregroundColor: "#222222", accentColor: "orange", typeface: " ",
                highlights: ["": "#FFFFFF", "faint": "#E0E0E0", "#0000FF": "#0000FF"],
                type: .init(scale: 0.2)
            )
        }
        // 10: a slide theme Lamp can't read; a reveal with nothing to bring
        // in a part at a time; emphasis that lights nothing.
        add("unthemed", .image, [behind("ibg")]) {
            $0.reveal = .stepwise
            $0.revealsEmphasis = true
            $0.notesAnchor = "Unthemed"
        }
        // 11: two videos and two clips; the second of each shown still.
        add("moving", .titleAndBody, [
            block("mt", .title, "Moving"),
            block("v1", .image) { $0.assetPath = "Assets/v1.jpg"; $0.altText = "V1"; $0.video = "Assets/v1.mp4" },
            block("v2", .image) { $0.assetPath = "Assets/v2.jpg"; $0.altText = "V2"; $0.video = "Assets/v2.mp4"; $0.placement = .background; $0.wash = 1.5 },
            block("c1", .image) { $0.assetPath = "Assets/c1.jpg"; $0.altText = "C1"; $0.clip = .init(source: "Assets/c1.mp4") },
            block("c2", .image) { $0.assetPath = "Assets/c2.jpg"; $0.altText = "C2"; $0.clip = .init(source: "Assets/c2.mov", start: 5, end: 2) },
        ]) { $0.reveal = .stepwise }
        // 12: blocks that each trip several block checks; one ID twice.
        add("blocks", .blank, [
            block(" ", .body, "No ID") { $0.listStyle = .ordered; $0.focus = .init(x: 2, y: 0.5) },
            block("b-focus", .title, "A focus on a title") { $0.focus = .init(x: 0.5, y: 0.5); $0.tint = .duotone; $0.motion = .drift },
            block("b-beside", .image) { $0.assetPath = "../outside.jpg"; $0.focus = .init(x: 0.2, y: 0.2) },
            block("b-nopath", .image) { $0.assetPath = "  "; $0.altText = "Nothing"; $0.video = "/abs/clip.mp4" },
            block("b-avi", .image) { $0.assetPath = "Assets/a.jpg"; $0.altText = "A"; $0.video = "Assets/a.avi"; $0.videoRange = .init(low: 0.8, high: 0.2, bytes: 10) },
            block("b-video", .caption, "A caption") { $0.video = "Assets/c.mp4"; $0.clip = .init(source: "", start: -1, end: 0) },
            block("b-chartless", .chart),
            block("b-chart", .chart) { $0.chart = .init(source: .init(strongs: "26", translationID: " "), by: .book) },
            block("b-empty", .quotation, "  ") { $0.manuscriptCheck = .skip },
            block("b-carried", .body, "Carries a chart") { $0.chart = chart; $0.manuscriptCheck = .skip; $0.placement = .background },
            block("b-quoted", .quotation, "\"Quoted twice\"") { $0.emphasis = [.init(text: "absent")] },
            block("b-ref", .body, "A reference on a body") {
                $0.scriptureReference = .init(translationID: " ", bookNumber: 0, chapterNumber: 0, startVerse: 3, endVerse: 1)
            },
            block("b-map", .body, "Jerusalem\nBethlehem") { $0.map = .init(route: true); $0.zoom = .init(span: 3) },
            block("b-zoom", .body, "1 AD Birth\n30 AD Death") { $0.figure = .timeline; $0.zoom = .init(span: 9, from: 5, through: 1) },
            block("b-range", .body, "A range on words") { $0.videoRange = .init(low: 0.1, high: 0.2, bytes: 5) },
            block("b-wash", .body, "A wash on words") { $0.wash = 0.4 },
            block("b-clipurl", .image) { $0.assetPath = "Assets/u.jpg"; $0.altText = "U"; $0.clip = .init(source: "https://example.com/v.webm") },
            block("b-frame", .body, "A frame on an unarranged slide") { $0.frame = "a" },
            block("b-picframe", .image) { $0.assetPath = "Assets/p.jpg"; $0.altText = "P"; $0.frame = "a" },
            block("dup-block", .body, "One"),
            block("dup-block", .body, "Two"),
        ])
        // 13: a figure on a layout that draws one as a list.
        add("figured", .closing, [
            block("ft", .title, "Closing"),
            block("fb", .body, "Jerusalem\nBethlehem") { $0.figure = .chiasm },
        ])
        // 14: unreadable values, patched in below.
        add("unreadable", .titleAndBody, [
            block("ur", .title, "Unreadable") { $0.frame = "@unreadable-frame" },
            picture("urpic"),
        ]) { $0.notesAnchor = "Unreadable" }
        // 15: a design that drew frames, its still also a background block,
        // on a slide with no composition (record 0127).
        add("designed", .titleAndBody, [
            block("dt", .title, "Designed"),
            behind("designed"),
        ]) {
            $0.design = .init(
                page: "Assets/designed.html", settings: ["columns": .number(3)], still: "Assets/designed.jpg",
                drawn: .init(with: "w", frames: [frame("a", 0.1, 0.1, 0.5, 0.3)])
            )
        }
        // 16: a design with no still, and every field of another unreadable,
        // patched in below.
        add("stillless", .titleAndBody, [block("st", .title, "Stillless")]) {
            $0.design = .init(page: "Assets/stillless.html")
        }
        add("undesigned", .titleAndBody, [block("ud", .title, "Undesigned")]) { $0.notesAnchor = "Undesigned" }
        // 18: a design that isn't an object.
        add("nodesign", .titleAndBody, [block("nd", .title, "No design")]) { $0.notesAnchor = "No design" }

        // 19: a frame holding a picture, sized with a frame of words: it
        // sizes alone (record 0142).
        add("sized", .titleAndBody, [
            block("sw", .body, "Words") { $0.frame = "words" },
            block("sp", .image) { $0.assetPath = "Assets/sp.jpg"; $0.altText = "SP"; $0.frame = "pic" },
        ]) {
            $0.composition = .init(frames: [
                frame("words", 0.05, 0.1, 0.4, 0.4, sizeWith: "cells"), frame("pic", 0.55, 0.1, 0.4, 0.6, sizeWith: "cells"),
            ])
        }

        let deck = LampPresentationDeck(
            id: "full", title: "Full", aspectRatio: .standard, theme: theme, slides: slides,
            speakerNotesSource: .manuscript
        )
        return try patched(deck, [
            (#""frame":"@unreadable-frame""#, #""frame":7"#),
            (#""sizeWith":"@unreadable-size-with""#, #""sizeWith":4"#),
            (#""notesAnchor":"Unthemed""#, #""notesAnchor":"Unthemed","theme":"dark""#),
            (#""notesAnchor":"Unreadable""#, #""notesAnchor":"Unreadable","theme":{"foregroundColor":5}"#),
            (#""altText":"urpic""#, #""altText":"urpic","videoRange":"bright","wash":true"#),
            (
                #""notesAnchor":"Undesigned""#,
                #""notesAnchor":"Undesigned","design":{"page":3,"still":"../x.png","settings":{"a":[1],"b":true},"drawn":{"with":2,"frames":{}}}"#
            ),
            (#""notesAnchor":"No design""#, #""notesAnchor":"No design","design":"steps""#),
        ])
    }
}
