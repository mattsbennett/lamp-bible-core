import Foundation
import Testing
@testable import LampCore

/// A frame holds the still picture its slide's layout draws beside the
/// words (record 0080): only that one, only where nothing else on the slide
/// can lie over it, and so an arranged slide draws a picture only where its
/// stored layout draws the same block.
struct LampPresentationHeldPictureTests {
    private static func frame(
        _ name: String, x: Double, y: Double, width: Double = 0.35, height: Double = 0.35,
        rule: LampPresentationFrameRule? = nil
    ) -> LampPresentationFrame {
        .init(name: name, x: x, y: y, width: width, height: height, rule: rule)
    }

    /// Words at the left, a picture's frame at the right, well apart.
    private static let frames = [
        frame("words", x: 0.05, y: 0.1),
        frame("picture", x: 0.55, y: 0.1),
    ]

    private static func slide(
        _ layout: LampPresentationSlideLayout = .titleAndBody,
        picture: LampPresentationBlock = .init(id: "pic", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "picture"),
        caption: LampPresentationBlock? = .init(id: "cap", kind: .caption, text: "Photo: someone"),
        frames: [LampPresentationFrame] = Self.frames
    ) -> LampPresentationSlide {
        var blocks: [LampPresentationBlock] = [
            .init(id: "t", kind: .title, text: "Heading", frame: "words"),
            .init(id: "b", kind: .body, text: "Words"),
            picture,
        ]
        if let caption { blocks.append(caption) }
        return LampPresentationSlide(layout: layout, blocks: blocks, composition: .init(frames: frames))
    }

    private static func deck(_ slide: LampPresentationSlide) -> LampPresentationDeck {
        LampPresentationDeck(title: "D", slides: [slide])
    }

    // MARK: - Which picture is held

    /// Over the eight layouts: a framed picture is held exactly where the
    /// layout draws that block beside its words, with its caption under it;
    /// a layout with no such place says so.
    @Test(arguments: LampPresentationSlideLayout.allCases)
    func aFrameHoldsThePictureOnlyWhereTheLayoutDrawsItBesideTheWords(layout: LampPresentationSlideLayout) throws {
        let slide = Self.slide(layout)
        let composed = try #require(slide.composedPlan)
        let beside = slide.plan.image?.id == "pic"
        #expect([.titleAndBody, .blank, .scripture, .quotation, .image].contains(layout) == beside)
        #expect((composed.heldPicture?.id == "pic") == beside)
        if beside {
            #expect(composed.frames.first { $0.id == "picture" }?.picture?.id == "pic")
            #expect(composed.blocks(in: "picture").map(\.id) == ["cap"])
            #expect(composed.pictureCaption?.id == "cap")
            #expect(composed.home(of: "pic") == .frame("picture"))
            #expect(slide.pictureBeside?.id == "pic" && slide.drawsPictureBeside && slide.draws(slide.blocks[2]))
            #expect(slide.credit(of: "pic")?.id == "cap")
            #expect(composed.ignored.isEmpty)
        } else {
            #expect(composed.refusals["pic"] == .noSideSlot)
            #expect(composed.home(of: "pic") == .undrawn)
            #expect(!slide.drawsPictureBeside && slide.pictureBeside == nil)
        }
    }

    /// Generated arrangements: whatever picture or chart an arranged slide
    /// draws, its stored layout draws that same block, so a phone that draws
    /// the layout shows no picture the room doesn't see, and the room none
    /// the phone doesn't. And no words but its caption stand with it.
    @Test func everyPictureAnArrangementDrawsIsOneItsLayoutDraws() {
        let layouts = LampPresentationSlideLayout.allCases
        let names: [String?] = [nil, "words", "picture", "near", "nowhere"]
        var held = 0
        var checked = 0
        for layout in layouts {
            for first in names { for second in names { for chartFirst in [false, true] {
                for moving in [false, true] { for near in 0..<3 { for captionFrame in [nil, "picture", "words"] {
                    for wordsFrame in [nil, "picture", "words"] { for behind in [false, true] {
                        var blocks: [LampPresentationBlock] = [
                            .init(id: "t", kind: .title, text: "Heading", frame: "words"),
                            .init(id: "b", kind: .body, text: "Words", frame: wordsFrame),
                        ]
                        if behind {
                            blocks.append(.init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B",
                                                placement: .background, frame: "picture"))
                        }
                        let chart = LampPresentationBlock(id: "chart", kind: .chart, frame: "picture")
                        if chartFirst { blocks.append(chart) }
                        blocks.append(.init(id: "p1", kind: .image, assetPath: "Assets/1.jpg", altText: "1",
                                            video: moving ? "Assets/1.mp4" : nil, frame: first))
                        blocks.append(.init(id: "p2", kind: .image, assetPath: "Assets/2.jpg", altText: "2", frame: second))
                        if !chartFirst { blocks.append(chart) }
                        blocks.append(.init(id: "cap", kind: .caption, text: "Photo", frame: captionFrame))
                        blocks.append(.init(id: "after", kind: .body, text: "More words"))
                        // A third frame overlapping the picture's, ruled
                        // near it, or far away.
                        let third = switch near {
                        case 0: Self.frame("near", x: 0.6, y: 0.3)
                        case 1: Self.frame("near", x: 0.55, y: 0.48, height: 0.2, rule: .init(edge: "top", weight: 8))
                        default: Self.frame("near", x: 0.05, y: 0.6, height: 0.3)
                        }
                        let slide = LampPresentationSlide(
                            layout: layout, blocks: blocks, composition: .init(frames: Self.frames + [third])
                        )
                        guard let composed = slide.composedPlan else { continue }
                        let layoutDraws = Set(slide.plan.drawn.map(\.id))
                        let pictures = composed.drawn.filter { !$0.kind.isFramed }
                        #expect(pictures.allSatisfy { layoutDraws.contains($0.id) }, "\(layout) \(first ?? "-") \(second ?? "-")")
                        if let picture = composed.heldPicture {
                            held += 1
                            #expect(picture.id == slide.plan.image?.id && picture.kind == .image)
                            #expect(picture.video == nil && picture.clip == nil)
                            // Its frame holds no words but the caption.
                            let frame = composed.frames.first { $0.picture != nil }
                            #expect(frame?.blocks.allSatisfy { $0.id == composed.pictureCaption?.id } == true)
                            #expect(composed.pictureCaption?.id == slide.plan.caption?.id)
                        }
                        // Nothing not drawn goes unexplained but a second
                        // picture behind, and a caption that goes with its
                        // picture.
                        for block in composed.ignored where !block.kind.isFramed && !block.isBackground {
                            #expect(composed.refusals[block.id] != nil, "\(layout) \(block.id)")
                        }
                        checked += 1
                    }}
                }}}
            }}}
        }
        #expect(checked > 10_000)
        #expect(held > 200)
    }

    // MARK: - Why a picture isn't held

    /// Each refusal, with its reason, said by the validator at the block.
    @Test func aPictureAFrameCannotHoldIsSaidNotToBeDrawnAndWhy() throws {
        typealias Refusal = LampPresentationComposedPlan.Refusal
        let still = LampPresentationBlock(id: "pic", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "picture")
        var cases: [(String, LampPresentationSlide, String, Refusal)] = []
        // Words naming the picture's frame.
        var words = Self.slide()
        words.blocks[1].frame = "picture"
        cases.append(("words in the frame", words, "pic", .wordsInFrame("picture")))
        // Unframed words with no other frame to join.
        cases.append((
            "words with nowhere else", Self.slide(frames: [Self.frame("picture", x: 0.55, y: 0.1)]), "pic",
            .wordsInFrame("picture")
        ))
        cases.append((
            "overlapped", Self.slide(frames: Self.frames + [Self.frame("over", x: 0.6, y: 0.3)]), "pic",
            .overlaps("over")
        ))
        // A rule's reach is twice the gap and its weight: 48 units, 0.04
        // across on the 1,200 grid. Clear by 0.03 across, the frame is in it.
        cases.append((
            "inside a rule's reach",
            Self.slide(frames: [Self.frame("words", x: 0.17, y: 0.1, rule: .init(weight: 16)), Self.frames[1]]), "pic",
            .withinRuleReach("words")
        ))
        var video = still
        video.video = "Assets/p.mp4"
        cases.append(("moving: a loop", Self.slide(picture: video), "pic", .moving))
        var clip = still
        clip.clip = .init(source: "Assets/p.mp4")
        cases.append(("moving: a clip", Self.slide(picture: clip), "pic", .moving))
        cases.append((
            "a chart", Self.slide(picture: .init(id: "pic", kind: .chart, frame: "picture")), "pic", .chart
        ))
        var second = Self.slide()
        second.blocks.insert(.init(id: "first", kind: .image, assetPath: "Assets/f.jpg", altText: "F"), at: 0)
        cases.append(("a second picture", second, "pic", .notBeside))
        var undrawn = still
        undrawn.frame = "elsewhere"
        cases.append(("an undrawn frame", Self.slide(picture: undrawn), "pic", .undrawnFrame("elsewhere")))
        var unframed = still
        unframed.frame = nil
        cases.append(("no frame", Self.slide(picture: unframed), "pic", .unframed))
        cases.append(("no place beside the words", Self.slide(.title), "pic", .noSideSlot))

        for (name, slide, id, refusal) in cases {
            let composed = try #require(slide.composedPlan, "\(name)")
            #expect(composed.heldPicture == nil, "\(name)")
            #expect(composed.refusals[id] == refusal, "\(name): \(String(describing: composed.refusals[id]))")
            let index = try #require(slide.blocks.firstIndex { $0.id == id })
            let said = LampPresentationDeckValidator.validate(Self.deck(slide)).filter { $0.path == "slides[0].blocks[\(index)]" }
            // Said once, as a warning, with its reason.
            let undrawn = said.filter { $0.message.contains("is not drawn") }
            #expect(undrawn.count == 1 && undrawn.allSatisfy { $0.severity == .warning }, "\(name)")
            #expect(undrawn.first?.message.contains(refusal.reason) == true, "\(name): \(said.map(\.message))")
            // Its frame isn't said to be unread: why is said at the block.
            #expect(!LampPresentationDeckValidator.validate(Self.deck(slide)).contains {
                $0.path == "slides[0].blocks[\(index)].frame"
            }, "\(name)")
        }
        // Words refused the frame go where they would have gone: drawn
        // there, in a frame that holds nothing else.
        let refused = try #require(words.composedPlan)
        #expect(refused.blocks(in: "picture").map(\.id) == ["b"])

        // Clear of the reach, it is held.
        let clear = Self.slide(frames: [Self.frame("words", x: 0.15, y: 0.1, rule: .init(weight: 16)), Self.frames[1]])
        #expect(clear.composedPlan?.heldPicture?.id == "pic")
        #expect(!LampPresentationDeckValidator.validate(Self.deck(clear)).contains { $0.path.hasPrefix("slides[0].blocks[2]") })
        // A picture behind the slide naming a frame is said to fill it.
        var behind = Self.slide()
        behind.blocks[2].placement = .background
        #expect(LampPresentationDeckValidator.validate(Self.deck(behind)).contains {
            $0.path == "slides[0].blocks[2].frame" && $0.message.contains("fills it")
        })
    }

    /// A frame holding only a picture isn't said to be empty.
    @Test func aFrameHoldingOnlyAPictureIsNotEmpty() {
        let slide = Self.slide(caption: nil)
        #expect(slide.composedPlan?.heldPicture != nil)
        #expect(!LampPresentationDeckValidator.validate(Self.deck(slide)).contains { $0.message == "No block is drawn in this frame." })
        var unframed = slide
        unframed.blocks[2].frame = nil
        #expect(LampPresentationDeckValidator.validate(Self.deck(unframed)).contains {
            $0.path == "slides[0].composition.frames[1]" && $0.message == "No block is drawn in this frame."
        })
    }

    // MARK: - Words beside a held picture

    /// Words that name no frame, or one the slide doesn't draw, never fall
    /// back into the picture's frame: they join the frame before them
    /// among the others, else the first of those. A duplicate with every
    /// id renewed holds the same.
    @Test func unframedWordsNeverJoinThePicturesFrame() throws {
        // The picture's frame listed first, so "the first" is not the
        // words'.
        let frames = [Self.frames[1], Self.frames[0]]
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "lead", kind: .body, text: "Before any frame is named"),
            .init(id: "pic", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "picture"),
            .init(id: "cap", kind: .caption, text: "Photo: someone"),
            .init(id: "after", kind: .body, text: "After the caption"),
            .init(id: "stray", kind: .body, text: "Naming no drawn frame", frame: "nowhere"),
        ], composition: .init(frames: frames))
        let composed = try #require(slide.composedPlan)
        #expect(composed.heldPicture?.id == "pic")
        #expect(composed.blocks(in: "picture").map(\.id) == ["cap"])
        #expect(composed.blocks(in: "words").map(\.id) == ["lead", "after", "stray"])
        #expect(composed.strays.map(\.id) == ["stray"])

        var copy = slide
        copy.id = UUID().uuidString
        copy.blocks = copy.blocks.map { var block = $0; block.id = UUID().uuidString; return block }
        let copied = try #require(copy.composedPlan)
        #expect(copied.heldPicture?.assetPath == "Assets/p.jpg")
        #expect(copied.frames.map { $0.drawn.map(\.text) } == composed.frames.map { $0.drawn.map(\.text) })
    }

    /// The caption goes with its picture: under it where it names no frame
    /// or the picture's, in another frame it names, and either way it is
    /// the picture's caption, read so by the layout and no step of a
    /// reveal. Laid out, the layout draws the same two.
    @Test func theHeldPicturesCaptionStaysItsCaption() throws {
        var slide = Self.slide()
        slide.reveal = .stepwise
        slide.blocks.append(.init(id: "more", kind: .body, text: "More words", frame: "words"))
        #expect(slide.revealPlan.units == [[.block("b")], [.block("more")]])
        let projected = slide.layoutProjection
        #expect(projected.plan.image?.id == "pic" && projected.plan.caption?.id == "cap")
        #expect(projected.blocks.first { $0.id == "cap" }?.kind == .caption)

        var elsewhere = slide
        elsewhere.blocks[3].frame = "words"
        let composed = try #require(elsewhere.composedPlan)
        #expect(composed.heldPicture?.id == "pic")
        #expect(composed.blocks(in: "words").map(\.id) == ["t", "b", "cap", "more"])
        #expect(composed.pictureCaption?.id == "cap")
        #expect(elsewhere.revealPlan.units == [[.block("b")], [.block("more")]])
        #expect(elsewhere.layoutProjection.blocks.first { $0.id == "cap" }?.kind == .caption)
    }
}
