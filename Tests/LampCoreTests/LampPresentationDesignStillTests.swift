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
}
