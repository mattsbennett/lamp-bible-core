import Foundation
import Testing
@testable import LampCore

/// A slide arranged by its author (record 0058): which frame each block is
/// drawn in, what a composed slide leaves out, how it is revealed, what the
/// validator says of it, and that a phone which knows none of it still
/// opens the deck.
struct LampPresentationCompositionTests {
    private static func frame(
        _ name: String, x: Double = 0.1, y: Double = 0.1, width: Double = 0.4, height: Double = 0.3
    ) -> LampPresentationFrame {
        .init(name: name, x: x, y: y, width: width, height: height)
    }

    private static func composed(_ blocks: [LampPresentationBlock], frames: [LampPresentationFrame]) -> LampPresentationSlide {
        .init(layout: .titleAndBody, blocks: blocks, composition: .init(frames: frames))
    }

    @Test func aBlockIsDrawnInTheFrameItNamesAndAnUnnamedOneJoinsTheFrameBeforeIt() throws {
        let slide = Self.composed([
            .init(id: "t", kind: .title, text: "Grace", frame: "top"),
            .init(id: "s", kind: .subtitle, text: "Undeserved"),
            .init(id: "b", kind: .body, text: "Body", frame: "low"),
            .init(id: "c", kind: .citation, text: "Eph 2:8"),
        ], frames: [Self.frame("top"), Self.frame("low", y: 0.6)])
        let plan = try #require(slide.composedPlan)
        #expect(plan.blocks(in: "top").map(\.id) == ["t", "s"])
        #expect(plan.blocks(in: "low").map(\.id) == ["b", "c"])
        #expect(plan.strays.isEmpty)
    }

    @Test func aBlockNamingNoDrawnFrameJoinsTheOneBeforeItOrTheFirst() throws {
        let slide = Self.composed([
            .init(id: "a", kind: .body, text: "A", frame: "missing"),
            .init(id: "b", kind: .body, text: "B", frame: "second"),
            .init(id: "c", kind: .body, text: "C", frame: "also missing"),
        ], frames: [Self.frame("first"), Self.frame("second", y: 0.6)])
        let plan = try #require(slide.composedPlan)
        #expect(plan.blocks(in: "first").map(\.id) == ["a"])
        #expect(plan.blocks(in: "second").map(\.id) == ["b", "c"])
        #expect(plan.strays.map(\.id) == ["a", "c"])
    }

    @Test func aComposedSlideDrawsWordsAndOnePictureBehindThem() throws {
        let slide = Self.composed([
            .init(id: "bg", kind: .image, assetPath: "Assets/a.jpg", placement: .background),
            .init(id: "bg2", kind: .image, assetPath: "Assets/b.jpg", placement: .background),
            .init(id: "side", kind: .image, assetPath: "Assets/c.jpg"),
            .init(id: "chart", kind: .chart),
            .init(id: "b", kind: .body, text: "Words"),
            .init(id: "credit", kind: .caption, text: "Photo: someone"),
        ], frames: [Self.frame("only")])
        let plan = try #require(slide.composedPlan)
        #expect(plan.background?.id == "bg")
        // The caption is the side picture's, by the layout, and goes with it.
        #expect(plan.ignored.map(\.id) == ["bg2", "side", "chart", "credit"])
        #expect(plan.credit == nil)
        #expect(plan.blocks(in: "only").map(\.id) == ["b"])
        // With no picture beside the words, an unframed caption is the
        // credit of the one behind them.
        var credited = slide
        credited.blocks.removeAll { $0.id == "side" || $0.id == "chart" }
        #expect(credited.composedPlan?.credit?.id == "credit")
        // Nor does a composed slide play a picture beside its words that
        // no frame holds.
        var clipped = slide
        clipped.blocks[2].clip = LampPresentationClip(source: "Assets/c.mov")
        #expect(clipped.playedClip == nil)
    }

    @Test func withNoFrameLampDrawsTheSlideIsLeftToItsLayout() {
        let unnamed = Self.composed([.init(kind: .body, text: "B")], frames: [.init(x: 0, y: 0, width: 1, height: 1)])
        #expect(unnamed.composedPlan == nil)
        let offSlide = Self.composed([.init(kind: .body, text: "B")], frames: [Self.frame("f", x: 0.8, width: 0.4)])
        #expect(offSlide.composedPlan == nil)
        // The first of a name is the one drawn, so a second can't stand in
        // for a first that can't be.
        let twice = Self.composed(
            [.init(kind: .body, text: "B")],
            frames: [Self.frame("f", width: 2), Self.frame("f")]
        )
        #expect(twice.composedPlan == nil)
    }

    @Test func duplicatingASlideRenewsItsBlocksIDsAndKeepsItsArrangement() throws {
        let slide = Self.composed([
            .init(kind: .title, text: "Grace", frame: "top"),
            .init(kind: .body, text: "Body", frame: "low"),
        ], frames: [Self.frame("top"), Self.frame("low", y: 0.6)])
        var copy = slide
        copy.id = UUID().uuidString
        copy.blocks = copy.blocks.map { var block = $0; block.id = UUID().uuidString; return block }
        let original = try #require(slide.composedPlan)
        let copied = try #require(copy.composedPlan)
        #expect(original.frames.map { $0.blocks.map(\.text) } == copied.frames.map { $0.blocks.map(\.text) })
    }

    @Test func aComposedSlideRevealsFrameByFrameInTheOrderTheyAreListed() throws {
        var slide = Self.composed([
            .init(id: "t", kind: .title, text: "Heading", frame: "second"),
            .init(id: "a", kind: .scripture, text: "First passage", frame: "second"),
            .init(id: "ac", kind: .citation, text: "Rom 1:1"),
            .init(id: "l", kind: .body, text: "one\ntwo", listStyle: .unordered, frame: "first"),
        ], frames: [Self.frame("first"), Self.frame("second", y: 0.6)])
        slide.reveal = .stepwise
        let plan = slide.revealPlan
        #expect(plan.units == [
            [.block("l"), .listItem(block: "l", index: 0)],
            [.listItem(block: "l", index: 1)],
            [.block("a"), .block("ac")],
        ])
        // A heading is there from the start, as on a layout.
        #expect(plan.isShown(.block("t"), atStep: 0))
    }

    @Test func aCaptionInAFrameArrivesWithItAndTheCreditIsThereThroughout() {
        var slide = Self.composed([
            .init(id: "bg", kind: .image, assetPath: "Assets/a.jpg", placement: .background),
            .init(id: "credit", kind: .caption, text: "Photo: someone"),
            .init(id: "p", kind: .body, text: "First", frame: "first"),
            .init(id: "note", kind: .caption, text: "A note", frame: "second"),
        ], frames: [Self.frame("first"), Self.frame("second", y: 0.6)])
        slide.reveal = .stepwise
        let plan = slide.revealPlan
        #expect(plan.units == [[.block("p")], [.block("note")]])
        #expect(plan.isShown(.block("credit"), atStep: 0))
        #expect(!plan.isShown(.block("note"), atStep: 0))
    }

    // MARK: - What a slide draws, asked in one place

    @Test func anArrangedSlideDrawsNothingBesideItsWords() {
        let side = LampPresentationBlock(id: "side", kind: .image, assetPath: "Assets/s.jpg", altText: "S")
        let laidOut = LampPresentationSlide(layout: .titleAndBody, blocks: [side, .init(kind: .body, text: "Words")])
        #expect(laidOut.drawsPictureBeside && laidOut.pictureBeside?.id == "side" && laidOut.draws(side))
        var arranged = laidOut
        arranged.composition = .init(frames: [Self.frame("f")])
        #expect(!arranged.drawsPictureBeside && arranged.pictureBeside == nil && !arranged.draws(side))
        var behind = LampPresentationBlock(kind: .image, assetPath: "Assets/b.jpg", altText: "B")
        behind.placement = .background
        #expect(arranged.wouldDraw(behind))
        // Taken away, the arrangement leaves the layout drawing the picture
        // again, and no block names a frame.
        var framed = arranged
        framed.blocks[1].frame = "f"
        let removed = framed.removingArrangement()
        #expect(removed.composition == nil && removed.blocks.allSatisfy { $0.frame == nil } && removed.draws(side))
    }

    /// Adding the first picture behind an arranged slide that carries a
    /// side photo and its caption doesn't make that caption the new
    /// picture's credit.
    @Test func aFirstPictureBehindAnArrangedSlideTakesNoOtherPicturesCredit() {
        var slide = Self.composed([
            .init(id: "side", kind: .image, assetPath: "Assets/s.jpg", altText: "S"),
            .init(id: "caption", kind: .caption, text: "Photo: the side photo's"),
            .init(kind: .body, text: "Words"),
        ], frames: [Self.frame("f")])
        slide.blocks.append(.init(id: "new", kind: .image, assetPath: "Assets/n.jpg", altText: "N", placement: .background))
        #expect(slide.credit(of: "new") == nil)
        #expect(slide.composedPlan?.ignored.map(\.id).contains("caption") == true)
        // Laid out, the caption is still the side photo's.
        #expect(slide.removingArrangement().credit(of: "side")?.id == "caption")
    }

    // MARK: - A remote

    /// How many pieces the combinations below are cut into, a piece a test
    /// case, so they spread over the cores: a piece takes every fifth
    /// combination. Five, prime to every count the loops step through, so
    /// each piece holds about a fifth of every kind of slide. A piece by
    /// layout does not: the title and two-column pieces held fewer than a
    /// sixth of the held pictures, charts and clips counted below.
    static let remotePieces = 5

    /// Every combination of what an arranged slide carries, at every step:
    /// a remote that draws only layouts is sent a slide with no arrangement
    /// and nothing it leaves out, whose clip is the Mac's and plays when the
    /// Mac's does by the phone's own reckoning, and which draws nothing the
    /// arranged slide doesn't. A held picture's clip, played where it is
    /// drawn (0069, amended), is the projection's too.
    ///
    /// The whole matrix asked for more than 1,000 slides checked, 100 held
    /// pictures, 50 held charts and 50 held clips; each piece asks for a
    /// fifth of each, which together ask as much.
    @Test(arguments: 0..<remotePieces)
    func aLayoutsRemoteIsSentWhatTheArrangedSlideDraws(piece: Int) throws {
        let layouts: [LampPresentationSlideLayout] = [.titleAndBody, .title, .image, .scripture, .blank, .twoColumn]
        var checked = 0
        var held = 0
        var heldClips = 0
        var heldCharts = 0
        var combination = -1
        for layout in layouts {
            for caption in 0..<3 { for side in 0..<6 { for behind in 0..<4 { for extras in 0..<4 {
                for stepwise in [false, true] { for reversed in [false, true] {
                    combination += 1
                    guard combination % Self.remotePieces == piece else { continue }
                    var blocks: [LampPresentationBlock] = [
                        .init(id: "t", kind: .title, text: "Heading", frame: "a"),
                        .init(id: "p1", kind: .scripture, text: "First passage", frame: "a"),
                        .init(id: "c1", kind: .citation, text: "Rom 1:1"),
                        .init(id: "p2", kind: .body, text: "one\ntwo", listStyle: .unordered, frame: "b"),
                    ]
                    if side == 4 {
                        // A chart in a frame of its own, held as the still
                        // is (record 0094).
                        blocks.append(.init(id: "side", kind: .chart, frame: "p"))
                    } else if side > 0 {
                        // The third a still in a frame of its own, held
                        // where the layout draws a picture beside the
                        // words (record 0080); the fifth one playing a clip
                        // there.
                        blocks.append(.init(id: "side", kind: .image, assetPath: "Assets/s.jpg", altText: "S",
                                            clip: side == 2 || side == 5 ? .init(source: "Assets/s.mp4", starts: .click) : nil,
                                            frame: side == 3 || side == 5 ? "p" : nil))
                    }
                    if behind > 0 {
                        let clip: LampPresentationClip? = switch behind {
                        case 2: .init(source: "Assets/b.mp4", starts: .click)
                        case 3: .init(source: "Assets/b.mp4", starts: .arrival)
                        default: nil
                        }
                        blocks.append(.init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B",
                                            placement: .background, clip: clip))
                    }
                    if extras & 1 != 0 { blocks.append(.init(id: "chart", kind: .chart)) }
                    if extras & 2 != 0 {
                        blocks.append(.init(id: "bg2", kind: .image, assetPath: "Assets/c.jpg", altText: "C",
                                            placement: .background, clip: .init(source: "Assets/c.mp4")))
                    }
                    if caption == 1 { blocks.append(.init(id: "cap", kind: .caption, text: "Photo: someone")) }
                    if caption == 2 { blocks.append(.init(id: "cap", kind: .caption, text: "A note", frame: "b")) }
                    let frames = [Self.frame("a"), Self.frame("b", y: 0.6), Self.frame("p", x: 0.55, y: 0.1, width: 0.4, height: 0.5)]
                    var slide = LampPresentationSlide(
                        layout: layout, blocks: blocks,
                        composition: .init(frames: reversed ? frames.reversed() : frames)
                    )
                    if stepwise { slide.reveal = .stepwise }
                    let composed = try #require(slide.composedPlan)
                    let drawn = Set(composed.drawn.map(\.id))
                    for step in 0...slide.revealPlan.stepCount {
                        let sent = LampPresentationRemoteState.sent(slide, at: step)
                        let projected = try #require(sent.slide)
                        #expect(projected.composition == nil && projected.blocks.allSatisfy { $0.frame == nil })
                        #expect(!projected.blocks.contains { block in composed.ignored.contains { $0.id == block.id } })
                        #expect(projected.playedClip?.id == slide.playedClip?.id)
                        let macPlays = slide.playedClip.map { slide.revealPlan.isPlaying($0, atStep: step) } ?? false
                        let phonePlays = projected.playedClip.map {
                            projected.revealPlan.isPlaying($0, atStep: sent.step)
                        } ?? false
                        #expect(phonePlays == macPlays, "\(layout) caption \(caption) side \(side) behind \(behind) step \(step)")
                        #expect(projected.plan.drawn.allSatisfy { drawn.contains($0.id) })
                        // And all of it: everything the arranged slide
                        // draws, words and a held picture, is drawn by the
                        // projection.
                        let projectedDrawn = Set(projected.plan.drawn.map(\.id))
                        #expect(composed.drawn.allSatisfy { projectedDrawn.contains($0.id) },
                                "\(layout) caption \(caption) side \(side)")
                        if side >= 3, composed.heldPicture != nil {
                            #expect(projected.plan.image?.id == "side")
                            #expect(projected.plan.caption?.id == composed.pictureCaption?.id)
                            held += 1
                            if side == 4 { heldCharts += 1 }
                            if side == 5, slide.playedClip?.id == "side" { heldClips += 1 }
                        }
                        #expect((0...projected.revealPlan.stepCount).contains(sent.step))
                        #expect(sent.composed == slide && sent.composedStep == step)
                        checked += 1
                    }
                }}
            }}}}
        }
        #expect(checked > 1_000 / Self.remotePieces, "piece \(piece)")
        #expect(held > 100 / Self.remotePieces, "piece \(piece)")
        #expect(heldCharts > 50 / Self.remotePieces, "piece \(piece)")
        #expect(heldClips > 50 / Self.remotePieces, "piece \(piece)")
    }

    /// The projection is the same slide to a phone: its id, so the phone's
    /// pane is kept or rebuilt as for any slide, and its speaker notes; and
    /// the arranged slide's credit, not a note framed before it.
    @Test func theProjectionKeepsTheSlideAndItsCredit() throws {
        var slide = Self.composed([
            .init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background),
            .init(id: "note", kind: .caption, text: "A note", frame: "f"),
            .init(id: "credit", kind: .caption, text: "Photo: someone"),
            .init(kind: .body, text: "Words", frame: "f"),
        ], frames: [Self.frame("f")])
        slide.speakerNotes = "Say this."
        let projected = slide.layoutProjection
        #expect(projected.id == slide.id && projected.speakerNotes == "Say this.")
        // A figure in a frame is drawn as its lines, and goes to the layout so.
        var figured = slide
        figured.blocks.append(.init(id: "tl", kind: .body, text: "1000 BC: David\n960 BC: Temple",
                                    figure: .timeline, zoom: .init(span: 2), frame: "f"))
        let lines = try #require(figured.layoutProjection.blocks.first { $0.id == "tl" })
        #expect(lines.figure == nil && lines.zoom == nil)
        #expect(slide.composedPlan?.credit?.id == "credit")
        #expect(projected.plan.caption?.id == "credit")
        // The note framed as words goes as words, and is drawn.
        #expect(projected.blocks.first { $0.id == "note" }?.kind == .body)
        #expect(projected.plan.drawn.contains { $0.id == "note" })
    }

    /// Flattened, an arranged slide keeps the order its blocks are stored
    /// in, and nothing is moved (record 0070): its passages pair with
    /// citations by that order, on the projection as in `attribution`, and
    /// where its frames set a passage beside a citation the order doesn't
    /// give it, the validator says so and says to reorder.
    @Test func theProjectionKeepsTheStoredOrderAndFramesThatContradictItAreWarnedOf() throws {
        let slide = Self.composed([
            .init(id: "a", kind: .quotation, text: "First passage", frame: "left"),
            .init(id: "b", kind: .quotation, text: "Second passage", frame: "right"),
            .init(id: "ca", kind: .citation, text: "Source A", frame: "left"),
            .init(id: "cb", kind: .citation, text: "Source B", frame: "right"),
        ], frames: [Self.frame("left"), Self.frame("right", x: 0.55)])
        let projected = slide.layoutProjection
        #expect(projected.blocks.map(\.id) == ["a", "b", "ca", "cb"])
        #expect(projected.plan.quoteGroups == slide.attribution.groups)
        // The stored order credits both passages to Source A, and Source B
        // to nothing.
        #expect(slide.attribution.passages(of: "ca").map(\.id) == ["a", "b"])
        #expect(slide.attribution.citation(of: "b") == "ca")
        #expect(slide.attribution.passages(of: "cb").isEmpty)
        let said = LampPresentationDeckValidator.validate(Self.deck(slide)).filter { $0.severity == .warning }
        // Source A credits passages in two frames; the right frame's passage
        // is followed there by a citation that isn't its own.
        let paths = Set(said.map(\.path))
        #expect(paths.isSuperset(of: ["slides[0].blocks[2]", "slides[0].blocks[1]"]))
        #expect(!paths.contains("slides[0].blocks[0]"))
        #expect(said.filter { $0.path == "slides[0].blocks[2]" || $0.path == "slides[0].blocks[1]" }
            .allSatisfy { $0.message.contains("Reorder the blocks") })
        // And two quotations share one citation, arranged or not.
        #expect(paths.contains("slides[0].blocks"))

        // Reordered, each passage is credited by its own frame's citation,
        // and nothing is said.
        var reordered = slide
        reordered.blocks = [slide.blocks[0], slide.blocks[2], slide.blocks[1], slide.blocks[3]]
        #expect(reordered.attribution.citation(of: "a") == "ca" && reordered.attribution.citation(of: "b") == "cb")
        #expect(LampPresentationDeckValidator.validate(Self.deck(reordered)).filter { $0.severity == .warning }.isEmpty)

        // A passage after its frame's last citation is credited by none.
        let uncited = Self.composed([
            .init(id: "q", kind: .quotation, text: "Cited passage", frame: "second"),
            .init(id: "c", kind: .citation, text: "Source", frame: "second"),
            .init(id: "u", kind: .quotation, text: "Uncited passage", frame: "first"),
        ], frames: [Self.frame("first"), Self.frame("second", x: 0.55)])
        #expect(uncited.layoutProjection.blocks.map(\.id) == ["q", "c", "u"])
        #expect(uncited.attribution.citation(of: "q") == "c" && uncited.attribution.citation(of: "u") == nil)
        #expect(LampPresentationDeckValidator.validate(Self.deck(uncited)).filter { $0.severity == .warning }.isEmpty)
    }

    /// Where its layout would drop framed words, an arranged slide is read,
    /// and projected, as a title and body slide, which keeps each citation
    /// under its passage; never as a blank slide, which sets every citation
    /// at its foot. A second heading goes as a subtitle.
    @Test func anArrangementItsLayoutCantHoldIsReadAsTitleAndBody() throws {
        var slide = Self.composed([
            .init(id: "t", kind: .title, text: "Heading", frame: "f"),
            .init(id: "b1", kind: .body, text: "One line", frame: "f"),
            .init(id: "b2", kind: .body, text: "Another line", frame: "f"),
            .init(id: "t2", kind: .title, text: "Second heading", frame: "g"),
            .init(id: "q", kind: .scripture, text: "A verse", frame: "g"),
            .init(id: "c", kind: .citation, text: "Source", frame: "g"),
        ], frames: [Self.frame("f"), Self.frame("g", x: 0.55)])
        slide.layout = .title
        let projected = slide.layoutProjection
        #expect(projected.layout == .titleAndBody)
        #expect(projected.blocks.map(\.id) == ["t", "b1", "b2", "t2", "q", "c"])
        #expect(projected.blocks.first { $0.id == "t2" }?.kind == .subtitle)
        #expect(projected.plan.ignored.isEmpty)
        #expect(slide.attribution == LampPresentationAttribution(groups: projected.plan.quoteGroups))
        #expect(slide.attribution.citation(of: "q") == "c")
    }

    @Test func removingAnArrangementForgetsAFrameItCouldNotRead() throws {
        let json = #"{"id":"s","layout":"title","speakerNotes":"","isHidden":false,"blocks":[{"id":"b","kind":"body","text":"Hi","frame":5}],"composition":{"frames":[]}}"#
        let slide = try JSONDecoder().decode(LampPresentationSlide.self, from: Data(json.utf8))
        #expect(slide.blocks[0].$frame.isUnreadable)
        #expect(!slide.removingArrangement().blocks[0].$frame.isUnreadable)
        // Named afresh, it is read as named.
        var repaired = slide
        repaired.blocks[0].frame = "main"
        #expect(!repaired.blocks[0].$frame.isUnreadable)
    }

    /// Round 8's: a clip only on a side picture, which the arranged slide
    /// doesn't draw, is not offered to a layout's remote.
    @Test func aSideOnlyClipIsNotSentToALayoutsRemote() {
        let slide = Self.composed([
            .init(id: "side", kind: .image, assetPath: "Assets/s.jpg", altText: "S", clip: .init(source: "Assets/s.mp4")),
            .init(kind: .body, text: "Words"),
        ], frames: [Self.frame("f")])
        let sent = LampPresentationRemoteState.sent(slide, at: 0)
        #expect(sent.slide?.playedClip == nil)
        #expect(slide.playedClip == nil)
    }

    /// The remote's state, as a phone shipped before composition reads it.
    private struct ShippedRemoteState: Decodable {
        var deckID: String
        var currentSlideIndex: Int
        var currentSlide: LampPresentationSlide?
        var nextSlide: LampPresentationSlide?
        var currentRevealStep: Int?
        var isClipPaused: Bool?
    }

    @Test func aShippedRemoteReadsTheStateWithItsArrangedSlideBeside() throws {
        let slide = Self.composed([.init(kind: .body, text: "Words", frame: "f")], frames: [Self.frame("f")])
        let sent = LampPresentationRemoteState.sent(slide, at: 0)
        let state = LampPresentationRemoteState(
            deckID: "d", deckTitle: "D", aspectRatio: .widescreen, theme: .lampDark, currentSlideIndex: 0,
            slideCount: 1, slideReferences: [], currentSlide: sent.slide, nextSlide: nil, elapsedSeconds: 0,
            isBlackout: false, canGoPrevious: false, canGoNext: false,
            currentRevealStep: sent.step, composedSlide: sent.composed, composedRevealStep: sent.composedStep,
            isClipPaused: false
        )
        let shipped = try JSONDecoder().decode(ShippedRemoteState.self, from: JSONEncoder().encode(state))
        #expect(shipped.currentSlide?.composition == nil)
        #expect(shipped.currentSlide?.blocks.map(\.text) == ["Words"])
        #expect(state.shownSlide == slide && state.shownRevealStep == 0)
    }

    /// A shipped remote reads the state of a slide that draws a design
    /// (the slide design layer plan's item 8), the design's key unknown to it.
    @Test func aShippedRemoteReadsTheStateOfASlideWithADesign() throws {
        var slide = Self.composed([.init(kind: .body, text: "Words", frame: "f")], frames: [Self.frame("f")])
        slide.design = LampPresentationSlideDesignTests.design
        let sent = LampPresentationRemoteState.sent(slide, at: 0)
        let state = LampPresentationRemoteState(
            deckID: "d", deckTitle: "D", aspectRatio: .widescreen, theme: .lampDark, currentSlideIndex: 0,
            slideCount: 1, slideReferences: [], currentSlide: sent.slide, nextSlide: sent.slide, elapsedSeconds: 0,
            isBlackout: false, canGoPrevious: false, canGoNext: false,
            currentRevealStep: sent.step, composedSlide: sent.composed, composedRevealStep: sent.composedStep,
            isClipPaused: false
        )
        let shipped = try JSONDecoder().decode(ShippedRemoteState.self, from: JSONEncoder().encode(state))
        #expect(shipped.currentSlide?.blocks.map(\.text) == ["Words"])
        #expect(shipped.nextSlide != nil)
    }

    /// A design (the slide design layer plan's item 8) is a key a shipped
    /// phone doesn't know: it still opens the slide.
    @Test func aPhoneThatKnowsNoDesignStillOpensTheSlide() throws {
        var slide = Self.composed([
            .init(kind: .title, text: "Grace", frame: "top"),
            .init(kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background),
        ], frames: [Self.frame("top")])
        slide.design = LampPresentationSlideDesignTests.design
        let data = try JSONEncoder().encode(slide)
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.kind) == [.title, .image])
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: data) == slide)
    }

    /// Frames sized together (record 0142): a table's cells naming one
    /// `sizeWith`. A shipped phone, which knows no such key, still opens the
    /// slide, and this build reads back what it wrote.
    @Test func aPhoneThatKnowsNoSizeWithStillOpensAGroupedSlide() throws {
        let slide = Self.composed([
            .init(kind: .body, text: "Grace", frame: "a"),
            .init(kind: .body, text: "Peace", frame: "b"),
        ], frames: [
            .init(name: "a", x: 0.1, y: 0.1, width: 0.3, height: 0.2, sizeWith: "cells"),
            .init(name: "b", x: 0.5, y: 0.1, width: 0.3, height: 0.2, sizeWith: "cells"),
        ])
        let data = try JSONEncoder().encode(slide)
        #expect(String(decoding: data, as: UTF8.self).contains(#""sizeWith":"cells""#))
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.text) == ["Grace", "Peace"])
        let read = try JSONDecoder().decode(LampPresentationSlide.self, from: data)
        #expect(read == slide)
        #expect(read.composedPlan?.sizeGroups == [["a", "b"]])
        // A frame with none writes no key.
        let plain = try JSONEncoder().encode(LampPresentationFrame(name: "a"))
        #expect(!String(decoding: plain, as: UTF8.self).contains("sizeWith"))
    }

    /// A `sizeWith` that isn't text reads as none, and is kept as
    /// unreadable for the validator; an empty one is none; names match
    /// exactly, with nothing trimmed.
    @Test func aSizeWithIsReadLenientlyAndMatchedExactly() throws {
        let json = #"""
        {"frames":[
          {"name":"a","x":0,"y":0,"width":0.2,"height":0.2,"sizeWith":7},
          {"name":"b","x":0.3,"y":0,"width":0.2,"height":0.2,"sizeWith":""},
          {"name":"c","x":0.6,"y":0,"width":0.2,"height":0.2,"sizeWith":"row"},
          {"name":"d","x":0,"y":0.5,"width":0.2,"height":0.2,"sizeWith":"row "},
          {"name":"e","x":0.3,"y":0.5,"width":0.2,"height":0.2,"sizeWith":null}]}
        """#
        let composition = try JSONDecoder().decode(LampPresentationComposition.self, from: Data(json.utf8))
        let frames = composition.frames
        #expect(frames[0].sizeWith == nil && frames[0].unreadable == ["sizeWith"])
        #expect(frames[1].sizeWith == "" && frames[1].drawnSizeWith == nil && frames[1].unreadable.isEmpty)
        #expect(frames[2].drawnSizeWith == "row" && frames[3].drawnSizeWith == "row ")
        #expect(frames[4].sizeWith == nil && frames[4].unreadable.isEmpty)
        // Written back, the unreadable one is gone, as any unreadable key is.
        let written = String(decoding: try JSONEncoder().encode(composition), as: UTF8.self)
        #expect(!written.contains(#""sizeWith":7"#))
        // Each names a group of its own, so none is sized with another.
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: ["a", "b", "c", "d", "e"].map {
            .init(kind: .body, text: "Words", frame: $0)
        }, composition: composition)
        #expect(slide.composedPlan?.sizeGroups == [])
        // Two spellings of one word, `é` composed and decomposed, are two
        // names; the same spelling twice is one (Codex, round 2).
        var accents = slide
        accents.composition?.frames[0].sizeWith = "caf\u{E9}"
        accents.composition?.frames[1].sizeWith = "cafe\u{301}"
        #expect(accents.composedPlan?.sizeGroups == [])
        accents.composition?.frames[1].sizeWith = "caf\u{E9}"
        #expect(accents.composedPlan?.sizeGroups == [["a", "b"]])
    }

    /// Only drawn frames with words and no picture or chart are sized
    /// together, two or more to a group, in the composition's order.
    @Test func aSizeGroupHoldsDrawnFramesWithWordsAndNoPicture() throws {
        let slide = Self.composed([
            .init(kind: .body, text: "One", frame: "a"),
            .init(kind: .body, text: "Two", frame: "b"),
            .init(kind: .body, text: "Three", frame: "c"),
            .init(kind: .image, assetPath: "Assets/side.jpg", altText: "Side", frame: "held"),
            // The held picture's caption: words in its frame, still sized alone.
            .init(kind: .caption, text: "A caption", frame: "held"),
            .init(kind: .body, text: "Alone", frame: "lone"),
        ], frames: [
            .init(name: "c", x: 0.0, y: 0.0, width: 0.1, height: 0.1, sizeWith: "heads"),
            .init(name: "a", x: 0.2, y: 0.0, width: 0.1, height: 0.1, sizeWith: "cells"),
            .init(name: "b", x: 0.4, y: 0.0, width: 0.1, height: 0.1, sizeWith: "cells"),
            // No words: nothing to size.
            .init(name: "empty", x: 0.6, y: 0.0, width: 0.1, height: 0.1, sizeWith: "heads"),
            // Holding a picture: sized alone.
            .init(name: "held", x: 0.55, y: 0.5, width: 0.4, height: 0.4, sizeWith: "cells"),
            // Off the slide: not drawn.
            .init(name: "off", x: 0.95, y: 0.0, width: 0.2, height: 0.1, sizeWith: "heads"),
            .init(name: "lone", x: 0.0, y: 0.5, width: 0.1, height: 0.1, sizeWith: "lone"),
        ])
        let plan = try #require(slide.composedPlan)
        #expect(plan.heldPicture != nil && plan.blocks(in: "held").map(\.kind) == [.caption])
        #expect(plan.sizeGroups == [["a", "b"]])
        // A third cell joins its group; a second head makes one.
        var more = slide
        more.blocks.append(.init(kind: .body, text: "Four", frame: "empty"))
        #expect(more.composedPlan?.sizeGroups == [["c", "empty"], ["a", "b"]])
    }

    /// The validator says a `sizeWith` it can't read, and one on a frame
    /// holding a picture or chart, which sizes alone (record 0142); a group
    /// of frames of words, or a name no other frame gives, is said nothing.
    @Test func theValidatorSaysASizeWithThatSizesAlone() throws {
        let json = #"""
        {"id":"s","layout":"title-and-body","speakerNotes":"","isHidden":false,
         "blocks":[{"id":"a","kind":"body","text":"One","frame":"a"},{"id":"b","kind":"body","text":"Two","frame":"b"},
                   {"id":"c","kind":"body","text":"Three","frame":"c"},
                   {"id":"p","kind":"image","text":"","assetPath":"Assets/p.jpg","altText":"P","frame":"held"}],
         "composition":{"frames":[
           {"name":"a","x":0,"y":0,"width":0.2,"height":0.2,"sizeWith":"cells"},
           {"name":"b","x":0.3,"y":0,"width":0.2,"height":0.2,"sizeWith":"cells"},
           {"name":"c","x":0,"y":0.3,"width":0.2,"height":0.2,"sizeWith":["cells"]},
           {"name":"held","x":0.55,"y":0.5,"width":0.4,"height":0.4,"sizeWith":"cells"}]}}
        """#
        let slide = try JSONDecoder().decode(LampPresentationSlide.self, from: Data(json.utf8))
        #expect(slide.composedPlan?.heldPicture?.id == "p")
        let said = LampPresentationDeckValidator.validate(Self.deck(slide), assetExists: { _ in true })
            .filter { $0.path.hasSuffix(".sizeWith") }
        try #require(said.map(\.path) == ["slides[0].composition.frames[2].sizeWith", "slides[0].composition.frames[3].sizeWith"])
        #expect(said.allSatisfy { $0.severity == .warning })
        #expect(said[0].message.contains("isn't text Lamp can read"))
        #expect(said[1].message.contains("holds a picture, so it is sized alone"))
    }

    @Test func aMissingPictureTheCompositionLeavesOutIsSaidToBeLeftOut() {
        let slide = Self.composed([
            .init(kind: .image, assetPath: "Assets/side.jpg", altText: "Side"),
            .init(kind: .body, text: "Words"),
        ], frames: [Self.frame("f")])
        let issue = LampPresentationDeckValidator.validate(Self.deck(slide), assetExists: { _ in false })
            .first { $0.path == "slides[0].blocks[0].assetPath" }
        #expect(issue?.message.contains("shows a placeholder for it") == true)
        // A title layout draws no picture beside its words either.
        var title = slide
        title.layout = .title
        let neither = LampPresentationDeckValidator.validate(Self.deck(title), assetExists: { _ in false })
            .first { $0.path == "slides[0].blocks[0].assetPath" }
        #expect(neither?.message.contains("Neither the composed slide nor its layout") == true)
    }

    @Test func decodingIsLenientSoALaterShapeStillOpens() throws {
        let json = #"""
        {"id":"s","layout":"title","speakerNotes":"","isHidden":false,
         "blocks":[{"id":"b","kind":"body","text":"Hi","frame":"f","newKey":{"a":1}}],
         "composition":{"frames":[
           {"name":"f","x":0.1,"y":true,"width":0.5,"height":0.5,"align":"justified","anchor":"baseline","later":[1,2]},
           "not a frame",
           {"name":"g","x":0,"y":0,"width":1,"height":1,"size":"big"}],
          "somethingNew":true}}
        """#
        let slide = try JSONDecoder().decode(LampPresentationSlide.self, from: Data(json.utf8))
        let frames = try #require(slide.composition?.frames)
        #expect(frames.count == 3)
        #expect(frames[0].y == nil)
        #expect(frames[0].drawnAlign == .leading)
        #expect(frames[0].drawnAnchor == .top)
        #expect(frames[1] == LampPresentationFrame())
        #expect(frames[2].size == nil)
        #expect(slide.composition?.drawnFrames.map(\.name) == ["g"])

        // A frame that isn't a name reads as none, said by the validator.
        let unreadableName = #"{"id":"s","layout":"title","speakerNotes":"","isHidden":false,"blocks":[{"id":"b","kind":"body","text":"Hi","frame":5}],"composition":{"frames":[{"name":"f","x":0,"y":0,"width":1,"height":1,"align":3,"size":"big"}]}}"#
        let named = try JSONDecoder().decode(LampPresentationSlide.self, from: Data(unreadableName.utf8))
        #expect(named.blocks[0].frame == nil)
        #expect(named.blocks[0].$frame.isUnreadable)
        #expect(named.composition?.frames[0].unreadable == ["align", "size"])
        let said = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [named])).map(\.path)
        #expect(Set(said).isSuperset(of: [
            "slides[0].blocks[0].frame", "slides[0].composition.frames[0].align", "slides[0].composition.frames[0].size",
        ]))
        // Written back, an absent frame is no key, and a present one a name.
        let written = String(decoding: try JSONEncoder().encode(named), as: UTF8.self)
        #expect(!written.contains("\"frame\""))

        let wrongShape = #"{"id":"s","layout":"title","speakerNotes":"","isHidden":false,"blocks":[],"composition":"grid"}"#
        let decoded = try JSONDecoder().decode(LampPresentationSlide.self, from: Data(wrongShape.utf8))
        #expect(decoded.composition?.frames == [])
        #expect(decoded.composedPlan == nil)
    }

    /// Today's shipped phone reads a slide and a block with these shapes and
    /// nothing more; frozen here so a new required field or enum value can't
    /// slip in.
    private struct ShippedSlide: Decodable {
        var id: String
        var layout: LampPresentationSlideLayout
        var blocks: [ShippedBlock]
        var speakerNotes: String
        var isHidden: Bool
        var variant: LampPresentationSlideVariant?
    }

    private struct ShippedBlock: Decodable {
        var id: String
        var kind: LampPresentationBlockKind
        var text: String
        var placement: LampPresentationImagePlacement?
    }

    /// A wash (record 0111) is a key a shipped phone doesn't know: it still
    /// opens the slide, and draws the picture unwashed.
    @Test func aPhoneThatKnowsNoWashStillOpensAWashedSlide() throws {
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .title, text: "Grace"),
            .init(kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background, wash: 0.4),
        ])
        let data = try JSONEncoder().encode(slide)
        #expect(String(decoding: data, as: UTF8.self).contains("\"wash\":0.4"))
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.kind) == [.title, .image])
        #expect(shipped.blocks[1].placement == .background)
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: data) == slide)
    }

    @Test func aPhoneThatKnowsNoCompositionStillOpensAComposedSlide() throws {
        let slide = Self.composed([
            .init(kind: .title, text: "Grace", frame: "top"),
            .init(kind: .body, text: "Body", frame: "low"),
            // A picture a frame holds names it as words do (record 0080).
            .init(kind: .image, assetPath: "Assets/side.jpg", altText: "Side", frame: "side"),
        ], frames: [
            .init(name: "top", x: 0.1, y: 0.1, width: 0.5, height: 0.2, align: "center", anchor: "bottom", size: 72),
            Self.frame("low", y: 0.6),
            Self.frame("side", x: 0.55, y: 0.5),
        ])
        #expect(slide.composedPlan?.heldPicture?.assetPath == "Assets/side.jpg")
        let data = try JSONEncoder().encode(slide)
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.text) == ["Grace", "Body", ""])
        #expect(shipped.blocks.map(\.kind) == [.title, .body, .image])
        // And this build reads back what it wrote.
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: data) == slide)

        // A chart a frame holds over a picture (record 0094): the plate it
        // stands on is drawn, never written, so the phone reads the frame
        // the author wrote.
        var charted = slide
        charted.blocks[2] = .init(
            kind: .chart, text: "Love by book",
            chart: .init(source: .init(strongs: "G26", translationID: "T"), by: .book, values: [.init(label: "John", value: 3)]),
            frame: "side"
        )
        charted.blocks.append(.init(kind: .image, assetPath: "Assets/behind.jpg", altText: "Behind", placement: .background))
        #expect(charted.composedPlan?.heldPicture?.kind == .chart)
        #expect(charted.composedPlan?.frames.last?.frame.backing?.drawnForm == .plate)
        let chartData = try JSONEncoder().encode(charted)
        let shippedChart = try JSONDecoder().decode(ShippedSlide.self, from: chartData)
        #expect(shippedChart.blocks.map(\.kind) == [.title, .body, .chart, .image])
        #expect(!String(decoding: chartData, as: UTF8.self).contains("backing"))
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: chartData) == charted)
    }

    /// A composition Lamp can't draw opens: the store refuses a deck with
    /// errors, so no fault in a composition is one.
    @Test func aDeckWithAMalformedCompositionStillOpens() throws {
        let slide = Self.composed([
            .init(kind: .title, text: "Heading", frame: "a"),
        ], frames: [
            .init(),
            Self.frame("a"),
            .init(name: "a", x: 0, y: 0, width: 0.1, height: 0.1),
            .init(name: "edge", x: 0.7, y: 0.1, width: 0.5, height: 0.2),
        ])
        let data = try JSONEncoder().encode(Self.deck(slide))
        let opened = try LampPresentationDeckStore.decode(data)
        #expect(opened.slides[0].composedPlan?.frames.map(\.id) == ["a"])
        // A size no file can hold, but a caller can: warned of, not trapped on.
        let nan = Self.composed([.init(kind: .title, text: "Heading")], frames: [
            .init(name: "nan", x: 0.1, y: 0.1, width: 0.2, height: 0.2, size: .nan),
        ])
        #expect(LampPresentationFrame(size: .nan).drawnSize == LampPresentationFrame.defaultSize)
        #expect(LampPresentationDeckValidator.validate(Self.deck(nan)).contains {
            $0.path == "slides[0].composition.frames[0].size"
        })
    }

    // MARK: - The validator

    private static func deck(_ slide: LampPresentationSlide) -> LampPresentationDeck {
        LampPresentationDeck(title: "D", slides: [slide])
    }

    @Test func theValidatorNamesEveryFaultInAComposition() {
        let slide = Self.composed([
            .init(kind: .body, text: "B", frame: "a"),
            .init(kind: .body, text: "C", frame: "nowhere"),
            .init(kind: .chart, frame: "a"),
        ], frames: [
            Self.frame("a"),
            .init(name: "a", x: 0, y: 0, width: 0.1, height: 0.1),
            .init(x: -0.1, y: 0, width: 0, height: 0.5),
            .init(name: "edge", x: 0.7, y: 0.1, width: 0.5, height: 0.2),
            .init(name: "empty", x: 0.5, y: 0.5, width: 0.2, height: 0.2, align: "justified", anchor: "baseline", size: 200),
        ])
        let issues = LampPresentationDeckValidator.validate(Self.deck(slide))
        func has(_ severity: LampPresentationDeckIssue.Severity, _ path: String) -> Bool {
            issues.contains { $0.severity == severity && $0.path == path }
        }
        #expect(has(.warning, "slides[0].composition.frames[1].name"))
        #expect(has(.warning, "slides[0].composition.frames[2].name"))
        #expect(has(.warning, "slides[0].composition.frames[2].x"))
        #expect(has(.warning, "slides[0].composition.frames[2].width"))
        #expect(!has(.warning, "slides[0].composition.frames[2].y"))
        #expect(has(.warning, "slides[0].composition.frames[3]"))
        #expect(has(.warning, "slides[0].composition.frames[4].size"))
        #expect(has(.warning, "slides[0].composition.frames[4].align"))
        #expect(has(.warning, "slides[0].composition.frames[4].anchor"))
        #expect(has(.warning, "slides[0].composition.frames[4]"))
        #expect(!has(.warning, "slides[0].composition.frames[0]"))
        #expect(has(.warning, "slides[0].blocks[1].frame"))
        // The chart isn't drawn, and is said not to be once, with why: its
        // frame holds words (records 0080 and 0094).
        #expect(!has(.warning, "slides[0].blocks[2].frame"))
        #expect(has(.warning, "slides[0].blocks[2]"))
        #expect(issues.first { $0.path == "slides[0].blocks[2]" }?.message
            .contains(LampPresentationComposedPlan.Refusal.wordsInFrame("a").reason) == true)
    }

    /// A composed slide plays only what it draws, so the video or clip of
    /// a side picture no frame holds is said not to be drawn, never to be
    /// "shown still" as though another were played in its place.
    @Test func aComposedSlidesMediaWarningsAreForWhatItDraws() {
        let slide = Self.composed([
            .init(kind: .image, assetPath: "Assets/a.jpg", altText: "A", placement: .background,
                  clip: .init(source: "Assets/a.mp4")),
            .init(kind: .image, assetPath: "Assets/b.jpg", altText: "B", clip: .init(source: "Assets/b.mp4")),
            .init(kind: .image, assetPath: "Assets/c.jpg", altText: "C", video: "Assets/c.mp4"),
            .init(kind: .body, text: "Words"),
        ], frames: [Self.frame("f")])
        let paths = LampPresentationDeckValidator.validate(Self.deck(slide)).map(\.path)
        #expect(!paths.contains("slides[0].blocks[1].clip"))
        #expect(!paths.contains("slides[0].blocks[2].video"))
        #expect(paths.contains("slides[0].blocks[1]") && paths.contains("slides[0].blocks[2]"))
    }

    @Test func aFrameOnASlideWithNoCompositionIsSaidToBeDrawnByItsLayout() {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .body, text: "B", frame: "a")])
        let issues = LampPresentationDeckValidator.validate(Self.deck(slide))
        #expect(issues.contains { $0.path == "slides[0].blocks[0].frame" && $0.severity == .warning })
        var empty = slide
        empty.composition = .init()
        #expect(LampPresentationDeckValidator.validate(Self.deck(empty)).contains {
            $0.path == "slides[0].composition" && $0.severity == .warning
        })
    }

    /// The base layout is what a phone that knows no composition draws: the
    /// one an author chose reads well plain, and the validator holds a
    /// composed slide's layout to no rule its frames don't keep.
    @Test func aComposedSlideIsNotWarnedOfWhatOnlyItsLayoutWouldLeaveOut() {
        // A title slide draws a heading and one line; composed, every block
        // has a frame.
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .title, text: "Grace"),
            .init(kind: .body, text: "First"),
            .init(kind: .body, text: "Second"),
        ], composition: .init(frames: [Self.frame("all")]))
        let issues = LampPresentationDeckValidator.validate(Self.deck(slide))
        #expect(!issues.contains { $0.message.contains("does not draw") })
        var plain = slide
        plain.composition = nil
        #expect(LampPresentationDeckValidator.validate(Self.deck(plain)).contains { $0.message.contains("does not draw") })
    }
}
