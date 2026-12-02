import Foundation
import Testing
@testable import LampCore

/// A slide's design drawn (record 0127): its still is the picture behind,
/// a block Lamp makes with the path alone; written with a background block
/// for an old phone only where the page drew no frames; and sent to a
/// shipped remote with no picture where it did.
struct LampPresentationDesignStillTests {
    static let still = "Assets/steps-3f9a.png"

    static func design(framed: Bool) -> LampPresentationSlideDesign {
        .init(
            page: "Assets/steps.html", still: still,
            drawn: .init(with: "w", frames: framed ? [.init(name: "f", x: 0.1, y: 0.1, width: 0.5, height: 0.3)] : [])
        )
    }

    /// The fallback block an old phone draws, with everything a picture
    /// behind may ask: none of it is read for the design.
    static var fallback: LampPresentationBlock {
        var block = LampPresentationBlock(
            id: "old", kind: .image, assetPath: still, altText: "Steps", placement: .background,
            focus: .init(x: 0.2, y: 0.8), tint: .duotone, motion: .drift, video: "Assets/loop.mp4", wash: 0.7
        )
        block.clip = .init(source: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        return block
    }

    static func slide(design: LampPresentationSlideDesign?, blocks: [LampPresentationBlock] = []) -> LampPresentationSlide {
        LampPresentationSlide(
            id: "s", layout: .titleAndBody,
            blocks: blocks + [.init(id: "t", kind: .title, text: "Steps", frame: "f")],
            composition: .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.5, height: 0.3)]),
            design: design
        )
    }

    @Test func theStillIsThePictureBehindItsPathAlone() throws {
        let slide = Self.slide(design: Self.design(framed: true), blocks: [Self.fallback])
        for background in [slide.plan.background, slide.composedPlan?.background, slide.pictureBehind] {
            let block = try #require(background)
            // The fallback block's id, so its credit and home are its own.
            #expect(block.id == "old" && block.isBackground && block.assetPath == Self.still)
            // Its description, for VoiceOver, and nothing it draws.
            #expect(block.altText == "Steps")
            #expect(block.focus == nil && block.tint == nil && block.motion == nil && block.video == nil)
            #expect(block.clip == nil && block.wash == nil && block.drawnWash == nil)
        }
        #expect(slide.playedClip == nil)
        #expect(slide.composedPlan?.home(of: "old") == .behind)
        #expect(!(slide.composedPlan?.ignored.map(\.id).contains("old") ?? true))
    }

    @Test func withoutABlockNamingItTheStillTakesAnIdOfItsOwn() throws {
        let other = LampPresentationBlock(id: "photo", kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background)
        let slide = Self.slide(design: Self.design(framed: true), blocks: [other])
        let behind = try #require(slide.plan.background)
        #expect(behind.assetPath == Self.still && behind.id == "s#design")
        // A picture behind that isn't the still has nowhere to go.
        #expect(slide.plan.ignored.map(\.id).contains("photo"))
    }

    /// The still's own id is one no block of the slide has: a stored block
    /// already called so is never mistaken for it (Codex, round 1 on item 8).
    @Test func theStillsOwnIdIsNoBlocksId() throws {
        let squatters = ["s#design", "s#design#2"].map {
            LampPresentationBlock(id: $0, kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background)
        }
        let slide = Self.slide(design: Self.design(framed: true), blocks: squatters)
        let behind = try #require(slide.composedPlan?.background)
        #expect(behind.id == "s#design#3" && behind.assetPath == Self.still)
        let ignored: Set<String> = Set((slide.composedPlan?.ignored ?? []).map(\.id))
        #expect(ignored.isSuperset(of: ["s#design", "s#design#2"]))
        #expect(slide.layoutProjection.designStillForOlderLamps.blocks.contains { $0.id == "s#design" } == false)
    }

    @Test func aDesignWithNoStillDrawnLeavesThePictureBehindAsItWas() throws {
        var design = Self.design(framed: true)
        design.still = "../outside.png"
        let photo = LampPresentationBlock(id: "photo", kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background)
        for slide in [Self.slide(design: design, blocks: [photo]), Self.slide(design: nil, blocks: [photo])] {
            #expect(slide.plan.background == photo)
        }
    }

    /// Every writer writes a design one way: a background block for an old
    /// phone only where the page drew no frames, first; the old still's
    /// blocks taken away; other blocks left.
    @Test func aDesignIsWrittenWithABackgroundOnlyWhereItDrewNoFrames() throws {
        let photo = LampPresentationBlock(id: "photo", kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background)
        var slide = Self.slide(design: nil, blocks: [photo])
        slide.write(design: Self.design(framed: false), altText: "Steps")
        #expect(slide.blocks.first?.assetPath == Self.still && slide.blocks.first?.altText == "Steps")
        #expect(slide.blocks.first?.isBackground == true)
        #expect(slide.blocks.contains(photo))
        #expect(slide.design == Self.design(framed: false))

        // Drawn again with frames, under a new still: no block names either.
        var framed = Self.design(framed: true)
        framed.still = "Assets/steps-77aa.png"
        slide.write(design: framed, altText: "Steps")
        #expect(!slide.blocks.contains { [Self.still, "Assets/steps-77aa.png"].contains($0.assetPath ?? "") })
        #expect(slide.blocks.contains(photo) && slide.design == framed)

        // And taken away.
        slide.write(design: nil, altText: "")
        #expect(slide.design == nil && slide.blocks.contains(photo))
        #expect(LampPresentationSlideDesign(still: "../x.png").oldPhoneBackground(altText: "") == nil)
    }

    /// The remote's state for a framed design: a shipped remote draws its
    /// layout with no picture; a frameless one keeps its block.
    @Test func aShippedRemoteDrawsAFramedDesignWithNoPicture() throws {
        let framed = Self.slide(design: Self.design(framed: true), blocks: [Self.fallback])
        let sent = LampPresentationRemoteState.sent(framed, at: 0)
        #expect(sent.slide?.blocks.contains { $0.isBackground } == false)
        #expect(sent.composed?.blocks.contains { $0.id == "old" } == true)
        #expect(sent.composed?.plan.background?.assetPath == Self.still)

        // Laid out, not composed, the same.
        var laidOut = framed
        laidOut.composition = nil
        #expect(LampPresentationRemoteState.sent(laidOut, at: 0).slide?.blocks.contains { $0.isBackground } == false)

        var frameless = Self.slide(design: Self.design(framed: false), blocks: [Self.fallback])
        frameless.composition = nil
        #expect(LampPresentationRemoteState.sent(frameless, at: 0).slide?.blocks.first?.id == "old")

        // Up Next is sent the same, current and next can't differ (Codex,
        // round 1 on item 8).
        let next = LampPresentationRemoteState.sentNext(framed)
        #expect(next.slide == sent.slide)
        #expect(next.composed?.blocks.contains { $0.id == "old" } == true)
        #expect(LampPresentationRemoteState.sentNext(laidOut).slide?.blocks.contains { $0.isBackground } == false)
        #expect(LampPresentationRemoteState.sentNext(frameless).slide?.blocks.first?.id == "old")
        #expect(LampPresentationRemoteState.sentNext(nil).slide == nil)
    }

    /// A clip on the background block naming a design's still plays
    /// nothing, the still playing nothing, so a clip a frame's picture
    /// holds is the one played, and not warned of as shown still (Codex,
    /// round 1 on item 8).
    @Test func aFallbackBlocksClipIsntCountedAsPlayed() throws {
        var held = LampPresentationBlock(id: "held", kind: .image, assetPath: "Assets/held.jpg", altText: "H", frame: "p")
        held.clip = .init(source: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        var slide = Self.slide(design: Self.design(framed: true), blocks: [Self.fallback, held])
        slide.composition?.frames.append(.init(name: "p", x: 0.6, y: 0.1, width: 0.35, height: 0.6))
        #expect(slide.composedPlan?.heldPicture?.id == "held")
        #expect(slide.playedClip?.id == "held")
        let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [slide])
        let issues = LampPresentationDeckValidator.validate(deck)
        // The held picture, blocks[1], is the one played; the fallback,
        // blocks[0], is warned of only for what it carries itself.
        #expect(!issues.contains { $0.path.hasPrefix("slides[0].blocks[1]") }, "\(issues.map(\.path))")
    }

    /// A page or still set in code, never read from a file, is still checked
    /// as a path (Codex, round 1 on item 8).
    @Test func anUnsafePathSetInCodeIsWarnedOf() {
        let design = LampPresentationSlideDesign(page: "/Users/x/page.html", still: "../still.png", drawn: .init(with: "w"))
        let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [Self.slide(design: design)])
        let paths = LampPresentationDeckValidator.validate(deck).filter { $0.path.hasPrefix("slides[0].design") }.map(\.path)
        #expect(paths == ["slides[0].design.page", "slides[0].design.still"], "\(paths)")
    }

    /// A design's still that isn't here is said where the design names it;
    /// one that is, isn't.
    @Test func aMissingStillIsSaidWhereTheDesignNamesIt() {
        let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [Self.slide(design: Self.design(framed: true))])
        let missing = LampPresentationDeckValidator.validate(deck, assetExists: { $0 != Self.still })
            .filter { $0.path == "slides[0].design.still" }
        #expect(missing.map(\.severity) == [.warning])
        #expect(missing.first?.message.contains("No file at 'Assets/steps-3f9a.png'") == true)
        #expect(!LampPresentationDeckValidator.validate(deck, assetExists: { _ in true }).contains { $0.path.hasPrefix("slides[0].design") })
    }

    /// A design that drew no frames goes to an older remote with its still
    /// alone, the fallback's id and description and nothing it plays or
    /// tints, current and next alike; and the reveal is worked out from
    /// that projection, so a step passes through as the room sees it
    /// (Codex, round 2 on item 8).
    @Test func anOlderRemoteGetsAFramelessDesignsStillAlone() throws {
        var slide = Self.slide(design: Self.design(framed: false), blocks: [Self.fallback])
        slide.reveal = .stepwise
        slide.blocks.append(.init(id: "b", kind: .body, text: "Then this", frame: "f"))
        for sent in [LampPresentationRemoteState.sent(slide, at: 1).slide, LampPresentationRemoteState.sentNext(slide).slide] {
            let block = try #require(sent?.blocks.first { $0.id == "old" })
            #expect(block.assetPath == Self.still && block.altText == "Steps" && block.isBackground)
            #expect(block.clip == nil && block.video == nil && block.wash == nil && block.tint == nil)
            #expect(block.focus == nil && block.motion == nil)
        }
        let sent = LampPresentationRemoteState.sent(slide, at: 1)
        #expect(sent.slide?.revealPlan == slide.revealPlan, "the projection reveals as the room does")
        #expect(sent.step == 1 && sent.composedStep == 1)
        // The arranged slide, for a remote that draws designs, is as stored.
        #expect(sent.composed?.blocks.first { $0.id == "old" } == Self.fallback)
    }

    /// On a slide that draws a design and no composition, a picture behind
    /// the still displaced is drawn nowhere, so its clip isn't the one the
    /// slide plays, and the picture beside the words, whose clip plays, is
    /// not warned of as shown still (Codex, round 2 on item 8).
    @Test func aDisplacedPictureBehindPlaysNothing() {
        let clip = LampPresentationClip(source: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        var behind = LampPresentationBlock(id: "behind", kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background)
        behind.clip = clip
        var beside = LampPresentationBlock(id: "beside", kind: .image, assetPath: "Assets/side.jpg", altText: "S")
        beside.clip = clip
        let slide = LampPresentationSlide(
            id: "s", layout: .titleAndBody,
            blocks: [behind, .init(id: "t", kind: .title, text: "Steps"), beside],
            design: Self.design(framed: false)
        )
        #expect(slide.playedClip?.id == "beside")
        let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [slide])
        let paths = LampPresentationDeckValidator.validate(deck).map(\.path)
        #expect(!paths.contains("slides[0].blocks[2].clip"), "\(paths)")
    }

    /// On a slide that draws a design and no composition, a picture behind
    /// that the still displaced isn't sent to a remote that doesn't know
    /// designs, which would take it as its picture behind and play its
    /// clip; and the step it is sent is worked out from what that remote
    /// reads, the slide with no design (Codex, round 3 on item 8). Framed
    /// and frameless, with the fallback block and without, the displaced
    /// picture first, with a caption crediting the picture behind.
    @Test(arguments: [(false, true), (false, false), (true, false)])
    func anOlderRemoteIsSentNoDisplacedPictureBehind(framed: Bool, fallback: Bool) throws {
        var behind = LampPresentationBlock(
            id: "behind", kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background
        )
        behind.clip = .init(source: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        var slide = Self.slide(design: Self.design(framed: framed), blocks: [behind] + (fallback ? [Self.fallback] : []))
        slide.composition = nil
        slide.reveal = .stepwise
        slide.blocks += [
            .init(id: "b", kind: .body, text: "First"), .init(id: "c", kind: .caption, text: "Photo: someone"),
            .init(id: "d", kind: .body, text: "Then this"),
        ]
        #expect(slide.composedPlan == nil && slide.plan.background?.assetPath == Self.still)
        for step in 0..<slide.revealPlan.stepCount {
            let sent = LampPresentationRemoteState.sent(slide, at: step)
            for projected in [sent.slide, LampPresentationRemoteState.sentNext(slide).slide] {
                let read = LampPresentationRemoteState.designFree(try #require(projected))
                #expect(!read.blocks.contains { $0.id == "behind" })
                #expect(read.plan.background?.assetPath == (framed || !fallback ? nil : Self.still))
                #expect(read.playedClip == nil)
            }
            // Sent at the room's step where an older remote reveals alike,
            // else whole, at nothing played.
            let read = LampPresentationRemoteState.designFree(try #require(sent.slide))
            if read.revealPlan == slide.revealPlan {
                #expect(sent.step == step)
            } else {
                #expect(read.reveal == nil && sent.step == 0, "step \(step) sent as \(sent.step)")
            }
            // A remote that draws designs is sent the slide itself, at the
            // room's step, its projection differing (Codex, round 4).
            #expect(sent.composed == slide && sent.composedStep == step)
        }
        // The step is worked out from what that remote reads, with no
        // design: a projection still holding the displaced picture reveals
        // otherwise there, its clip playing last, so it goes whole, though
        // read with the design it would reveal as the room does.
        var unfiltered = slide
        let read = LampPresentationRemoteState.designFree(unfiltered)
        #expect(read.playedClip?.id == "behind" && read.revealPlan != slide.revealPlan)
        #expect(unfiltered.revealPlan == slide.revealPlan)
        #expect(LampPresentationRemoteState.olderRemotesStep(&unfiltered, showing: slide, at: 1) == 0)
        #expect(unfiltered.reveal == nil)
    }

    /// A design's slide with no composition is sent as it is, at the
    /// room's step, beside its projection, wherever the projection differs
    /// (record 0127; Codex, round 4 on item 8): stepwise, two passages and
    /// an emphasised credit for the picture behind, a design with no block
    /// for an older Lamp. The room draws the credit, crediting the still,
    /// and lights its emphasis; the projection has no picture behind, so
    /// reveals otherwise and is sent whole. A remote that draws designs
    /// reads the slide itself, and reveals as the room does.
    @Test func aRemoteThatDrawsDesignsIsSentTheSlideAtTheRoomsStep() throws {
        var slide = Self.slide(design: Self.design(framed: false))
        slide.composition = nil
        slide.reveal = .stepwise
        slide.revealsEmphasis = true
        var credit = LampPresentationBlock(id: "c", kind: .caption, text: "Photo: someone")
        credit.emphasis = [.init(text: "someone")]
        slide.blocks += [.init(id: "b", kind: .body, text: "First"), .init(id: "d", kind: .body, text: "Then"), credit]
        let projected = LampPresentationRemoteState.designFree(try #require(LampPresentationRemoteState.sent(slide, at: 0).slide))
        #expect(slide.revealPlan.emphasisStep && projected.revealPlan != slide.revealPlan)
        for step in 0..<slide.revealPlan.stepCount {
            let sent = LampPresentationRemoteState.sent(slide, at: step)
            #expect(sent.slide?.reveal == nil)
            #expect(sent.composed == slide && sent.composedStep == step)
            let state = LampPresentationRemoteState(
                deckID: "d", deckTitle: "D", aspectRatio: .widescreen, theme: .lampDark, currentSlideIndex: 0, slideCount: 1,
                slideReferences: [], currentSlide: sent.slide, nextSlide: nil, elapsedSeconds: 0, isBlackout: false,
                canGoPrevious: false, canGoNext: false, currentRevealStep: sent.step, composedSlide: sent.composed,
                composedRevealStep: sent.composedStep
            )
            #expect(state.shownSlide == slide && state.shownRevealStep == step)
        }
        // Up Next is sent whole, with no step to rewrite: its projection
        // is the slide itself here, so nothing goes beside it; with the
        // displaced picture of a slide that has one, it does.
        let next = LampPresentationRemoteState.sentNext(slide)
        #expect(next.slide == slide && next.composed == nil)
        var displacing = slide
        displacing.blocks.insert(.init(id: "behind", kind: .image, assetPath: "Assets/photo.jpg", altText: "P", placement: .background), at: 0)
        #expect(LampPresentationRemoteState.sentNext(displacing).composed == displacing)
        // A slide no projection changes goes alone.
        let plain = LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .title, text: "Grace")])
        #expect(LampPresentationRemoteState.sent(plain, at: 0).composed == nil)
        #expect(LampPresentationRemoteState.sentNext(plain).composed == nil)
    }
}
