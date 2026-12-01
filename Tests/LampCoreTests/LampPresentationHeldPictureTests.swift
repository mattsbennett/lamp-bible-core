import Foundation
import Testing
@testable import LampCore

/// A frame holds the picture its slide's layout draws beside the words
/// (record 0080), still or moving (0069, amended at the composition plan's
/// item 8, step 3): only that one, only where nothing else on the slide can
/// lie over it, and so an arranged slide draws a picture only where its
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

    /// How a held picture moves: not at all, a loop, or a clip from a file
    /// or streamed.
    enum Motion: String, CaseIterable, Sendable {
        case still, loop, clip, streamed

        func applied(to block: LampPresentationBlock) -> LampPresentationBlock {
            var block = block
            switch self {
            case .still: break
            case .loop: block.video = "Assets/p.mp4"
            case .clip: block.clip = .init(source: "Assets/p.mp4")
            case .streamed: block.clip = .init(source: "https://youtu.be/dQw4w9WgXcQ")
            }
            return block
        }
    }

    /// Over the eight layouts, still and moving: a framed picture is held
    /// exactly where the layout draws that block beside its words, with its
    /// caption under it, whether it plays or not; a layout with no such
    /// place says so.
    @Test(arguments: LampPresentationSlideLayout.allCases, Motion.allCases)
    func aFrameHoldsThePictureOnlyWhereTheLayoutDrawsItBesideTheWords(
        layout: LampPresentationSlideLayout, motion: Motion
    ) throws {
        let slide = Self.slide(layout, picture: motion.applied(to: Self.still))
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
            #expect(LampPresentationDeckValidator.validate(Self.deck(slide)).allSatisfy { !$0.path.hasPrefix("slides[0].blocks[2]") },
                    "\(layout) \(motion)")
        } else {
            #expect(composed.refusals["pic"] == .noSideSlot)
            #expect(composed.home(of: "pic") == .undrawn)
            #expect(!slide.drawsPictureBeside && slide.pictureBeside == nil)
        }
    }

    /// Generated arrangements: whatever picture or chart an arranged slide
    /// draws, its stored layout draws that same block, so a phone that draws
    /// the layout shows no picture the room doesn't see, and the room none
    /// the phone doesn't. And no words but its caption stand with it. A
    /// chart, framed or not and before the pictures or after, is held as a
    /// picture is (record 0094).
    @Test func everyPictureAnArrangementDrawsIsOneItsLayoutDraws() {
        let layouts = LampPresentationSlideLayout.allCases
        let names: [String?] = [nil, "words", "picture", "near", "nowhere"]
        var held = 0
        var heldCharts = 0
        var heldMoving = 0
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
                        // Framed where the first picture names no frame,
                        // so each is tried in the picture's frame.
                        let chart = LampPresentationBlock(
                            id: "chart", kind: .chart, video: moving ? "Assets/c.mp4" : nil,
                            frame: first == nil ? "picture" : second
                        )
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
                            #expect(picture.id == slide.plan.image?.id)
                            if picture.kind == .chart {
                                heldCharts += 1
                            } else if picture.video != nil {
                                // Held moving as still (0069, amended).
                                heldMoving += 1
                            }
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
                        // `moving` is kept only for the Mac's sake, and never
                        // produced (record 0069, amended).
                        #expect(!composed.refusals.values.contains(.moving), "\(layout)")
                        checked += 1
                    }}
                }}}
            }}}
        }
        #expect(checked > 10_000)
        #expect(held > 200)
        #expect(heldCharts > 100)
        #expect(heldMoving > 50)
    }

    // MARK: - Why a picture isn't held

    typealias Refusal = LampPresentationComposedPlan.Refusal
    struct RefusalCase: Sendable, CustomStringConvertible {
        var name: String
        var slide: LampPresentationSlide
        var id: String
        var refusal: Refusal
        var description: String { name }

        init(_ name: String, _ slide: LampPresentationSlide, _ id: String, _ refusal: Refusal) {
            self.name = name
            self.slide = slide
            self.id = id
            self.refusal = refusal
        }
    }

    private static let still = LampPresentationBlock(
        id: "pic", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "picture"
    )

    /// Refusals by where the picture's frame stands. Built apart from the
    /// test: with all thirteen slides built inline its Debug build stopped
    /// with a SIGBUS, as a test thread's stack runs out, and apart it
    /// doesn't.
    private static func placeRefusals() -> [RefusalCase] {
        var words = Self.slide()
        words.blocks[1].frame = "picture"
        return [
            // Words naming the picture's frame.
            .init("words in the frame", words, "pic", .wordsInFrame("picture")),
            // Unframed words with no other frame to join.
            .init("words with nowhere else", Self.slide(frames: [Self.frame("picture", x: 0.55, y: 0.1)]), "pic",
             .wordsInFrame("picture")),
            .init("overlapped", Self.slide(frames: Self.frames + [Self.frame("over", x: 0.6, y: 0.3)]), "pic",
             .overlaps("over")),
            // A rule's reach is twice the gap and its weight: 48 units, 0.04
            // across on the 1,200 grid. Clear by 0.03 across, the frame is in it.
            .init("inside a rule's reach",
             Self.slide(frames: [Self.frame("words", x: 0.17, y: 0.1, rule: .init(weight: 16)), Self.frames[1]]), "pic",
             .withinRuleReach("words")),
            // Its own rule, beside its caption, reaching a neighbour's frame,
            // where it would be judged off what lies there (Codex).
            .init("its rule reaching another",
             Self.slide(frames: [Self.frames[0], Self.frame("picture", x: 0.42, y: 0.1, rule: .init(weight: 16))]), "pic",
             .ruleReaches("words")),
        ]
    }

    /// Refusals by what the picture is, or what it names. A video or clip
    /// is none of them (0069, amended): a moving picture is held as a still
    /// one is.
    private static func pictureRefusals() -> [RefusalCase] {
        var second = Self.slide()
        second.blocks.insert(.init(id: "first", kind: .image, assetPath: "Assets/f.jpg", altText: "F"), at: 0)
        var undrawn = still
        undrawn.frame = "elsewhere"
        var unframed = still
        unframed.frame = nil
        return [
            .init("a second picture", second, "pic", .notBeside),
            .init("an undrawn frame", Self.slide(picture: undrawn), "pic", .undrawnFrame("elsewhere")),
            .init("no frame", Self.slide(picture: unframed), "pic", .unframed),
            .init("no place beside the words", Self.slide(.title), "pic", .noSideSlot),
        ]
    }

    /// Each refusal, with its reason, said by the validator at the block.
    @Test(arguments: placeRefusals() + pictureRefusals())
    func aPictureAFrameCannotHoldIsSaidNotToBeDrawnAndWhy(_ c: RefusalCase) throws {
        let (name, slide, id, refusal) = (c.name, c.slide, c.id, c.refusal)
        let composed = try #require(slide.composedPlan, "\(name)")
        #expect(composed.heldPicture == nil, "\(name)")
        #expect(composed.refusals[id] == refusal, "\(name): \(String(describing: composed.refusals[id]))")
        let index = try #require(slide.blocks.firstIndex { $0.id == id })
        let issues = LampPresentationDeckValidator.validate(Self.deck(slide))
        let said = issues.filter { $0.path == "slides[0].blocks[\(index)]" }
        // Said once, as a warning, with its reason.
        let undrawn = said.filter { $0.message.contains("is not drawn") }
        #expect(undrawn.count == 1 && undrawn.allSatisfy { $0.severity == .warning }, "\(name)")
        #expect(undrawn.first?.message.contains(refusal.reason) == true, "\(name): \(said.map(\.message))")
        // Its frame isn't said to be unread: why is said at the block.
        #expect(!issues.contains { $0.path == "slides[0].blocks[\(index)].frame" }, "\(name)")
    }

    /// Frames whose edges meet only touch, however the decimals add: 0.1
    /// and 0.2 make 0.30000000000000004, and a frame there beside one at
    /// 0.3 holds its picture (Codex, round 3). One a design unit over it
    /// still overlaps. The validator's warning of a frame's cover
    /// overlapping another, where its backing always lays one (record
    /// 0106), asks the same question.
    @Test func framesWhoseEdgesMeetOnlyTouch() {
        func slide(wordsWidth: Double) -> LampPresentationSlide {
            Self.slide(frames: [
                Self.frame("words", x: 0.1, y: 0.1, width: wordsWidth, height: 0.35),
                Self.frame("picture", x: 0.3, y: 0.1, width: 0.35, height: 0.35),
            ])
        }
        let touching = slide(wordsWidth: 0.2)
        #expect(0.1 + 0.2 > 0.3)
        #expect(touching.composedPlan?.heldPicture?.id == "pic", "\(String(describing: touching.composedPlan?.refusals))")
        #expect(touching.composedPlan?.blocks(in: "picture").map(\.id) == ["cap"])
        let over = slide(wordsWidth: 0.2 + 1.0 / 1_600)
        #expect(over.composedPlan?.refusals["pic"] == .overlaps("words"))

        // Two frames of words over a picture behind the slide, the first
        // with a shade.
        func covered(_ width: Double) -> [String] {
            let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
                .init(kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background),
                .init(kind: .title, text: "A", frame: "a"),
                .init(kind: .body, text: "B", frame: "b"),
            ], composition: .init(frames: [
                .init(name: "a", x: 0.1, y: 0.1, width: width, height: 0.35, backing: .init(form: "shade")),
                Self.frame("b", x: 0.3, y: 0.1, width: 0.35, height: 0.35),
            ]))
            return LampPresentationDeckValidator.validate(Self.deck(slide)).map(\.path).filter { $0.hasSuffix(".backing") }
        }
        #expect(covered(0.2).isEmpty)
        #expect(!covered(0.2 + 1.0 / 1_600).isEmpty)
    }

    /// A rule is drawn only beside words, so one whose frame draws none
    /// refuses nothing (Codex, round 2): the picture's own with no caption
    /// in its frame, or with its caption standing in another, and an empty
    /// neighbour's. The same rules beside words still refuse.
    @Test func onlyARuleBesideWordsRefusesTheHold() throws {
        let ruledPicture = Self.frame("picture", x: 0.42, y: 0.1, rule: .init(weight: 16))
        // Its own rule, no caption at all.
        let bare = Self.slide(caption: nil, frames: [Self.frames[0], ruledPicture])
        #expect(bare.composedPlan?.heldPicture?.id == "pic", "\(String(describing: bare.composedPlan?.refusals))")
        // Its own rule, its caption in the words' frame.
        let elsewhere = Self.slide(
            caption: .init(id: "cap", kind: .caption, text: "Photo: someone", frame: "words"),
            frames: [Self.frames[0], ruledPicture]
        )
        #expect(elsewhere.composedPlan?.heldPicture?.id == "pic")
        #expect(elsewhere.composedPlan?.blocks(in: "picture").isEmpty == true)
        // Its own rule beside its caption still refuses.
        #expect(Self.slide(frames: [Self.frames[0], ruledPicture]).composedPlan?.refusals["pic"] == .ruleReaches("words"))

        // A ruled neighbour within reach of the picture's frame, empty.
        let ruled = Self.frame("ruled", x: 0.2, y: 0.5, width: 0.33, height: 0.3, rule: .init(weight: 16))
        let empty = Self.slide(frames: Self.frames + [ruled])
        #expect(empty.composedPlan?.heldPicture?.id == "pic", "\(String(describing: empty.composedPlan?.refusals))")
        // With words in it, its rule refuses the hold.
        var worded = empty
        worded.blocks.append(.init(id: "more", kind: .body, text: "More words", frame: "ruled"))
        #expect(worded.composedPlan?.refusals["pic"] == .withinRuleReach("ruled"))
        #expect(worded.composedPlan?.blocks(in: "ruled").map(\.id) == ["more"])
    }

    /// Words a frame refuses go where they would have gone; clear of a
    /// rule's reach the picture is held; a picture behind naming a frame is
    /// said to fill the slide.
    @Test func aRefusedFramesWordsStayAndAClearFrameHolds() throws {
        var words = Self.slide()
        words.blocks[1].frame = "picture"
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

    /// A block naming a frame the slide doesn't draw is told the frame it
    /// is drawn in, as the plan placed it (Codex): a held picture's
    /// caption under its picture, and words, with no block before them in
    /// a frame, in the first frame that holds no picture.
    @Test func aStrayIsToldTheFrameItIsDrawnIn() throws {
        var slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "stray", kind: .body, text: "Naming no drawn frame", frame: "nowhere"),
            .init(id: "pic", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "picture"),
            .init(id: "t", kind: .title, text: "Heading", frame: "words"),
            .init(id: "cap", kind: .caption, text: "Photo: someone", frame: "missing"),
        ], composition: .init(frames: [Self.frames[1], Self.frames[0]]))
        let composed = try #require(slide.composedPlan)
        #expect(composed.heldPicture?.id == "pic")
        #expect(composed.home(of: "stray") == .frame("words") && composed.home(of: "cap") == .frame("picture"))
        let said = LampPresentationDeckValidator.validate(Self.deck(slide))
        func message(_ path: String) -> String? { said.first { $0.path == path }?.message }
        #expect(message("slides[0].blocks[0].frame") == "This slide draws no frame named 'nowhere'; the block is drawn in frame 'words'.")
        #expect(message("slides[0].blocks[3].frame")
            == "This slide draws no frame named 'missing'; the block is drawn in frame 'picture', under the picture it captions.")
        // With the picture not held, its caption is words, and joins the
        // block before it.
        slide.blocks[1].frame = nil
        #expect(LampPresentationDeckValidator.validate(Self.deck(slide)).first { $0.path == "slides[0].blocks[3].frame" }?.message
            == "This slide draws no frame named 'missing'; the block is drawn in frame 'words'.")
    }

    /// On a slide with no frame Lamp draws, a picture naming a frame is
    /// told its frame isn't read, never that its layout draws it, which a
    /// title slide doesn't (Codex): the layout's own warning says so.
    @Test func aFramedPictureOnASlideWithNoDrawnFrameIsToldItsFrameIsNotRead() {
        let slide = Self.slide(.title, frames: [Self.frame("off", x: 0.9, y: 0.1, width: 0.5)])
        #expect(slide.composedPlan == nil)
        let said = LampPresentationDeckValidator.validate(Self.deck(slide))
        #expect(said.first { $0.path == "slides[0].blocks[2].frame" }?.message
            == "This slide has no frame Lamp draws, so this block's frame is not read.")
        #expect(said.contains { $0.path == "slides[0].blocks[2]" && $0.message.contains("does not draw image content") })
        #expect(!said.contains { $0.path.hasPrefix("slides[0].blocks[2]") && $0.message.contains("drawn by its layout") })
    }

    /// Removing the composition is suggested only where the stored layout
    /// would draw the block (Codex, round 4): a title slide draws no chart.
    @Test func removingTheCompositionIsSuggestedOnlyWhereTheLayoutDrawsIt() throws {
        let chart = LampPresentationBlock(id: "pic", kind: .chart, frame: "picture")
        let onTitle = try #require(Self.slide(.title, picture: chart).composedPlan)
        let titleMessage = onTitle.undrawnMessage(for: chart)
        #expect(titleMessage.contains(LampPresentationComposedPlan.Refusal.noSideSlot.reason))
        #expect(!titleMessage.contains("remove the slide's composition"), "\(titleMessage)")
        // Beside the words, a chart naming no frame isn't held.
        var unframedChart = chart
        unframedChart.frame = nil
        let onBody = try #require(Self.slide(picture: unframedChart).composedPlan)
        #expect(onBody.undrawnMessage(for: unframedChart).contains("or remove the slide's composition, whose layout draws it"))
        // An unframed picture the layout draws beside the words, likewise.
        var unframed = Self.slide()
        unframed.blocks[2].frame = nil
        let plan = try #require(unframed.composedPlan)
        #expect(plan.undrawnMessage(for: unframed.blocks[2]).contains("or remove the slide's composition"))
        #expect(LampPresentationDeckValidator.validate(Self.deck(Self.slide(.title, picture: chart))).contains {
            $0.path == "slides[0].blocks[2]" && !$0.message.contains("remove the slide's composition")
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

    // MARK: - A held picture plays

    /// A slide whose frame holds a picture playing a clip that starts on a
    /// click, with words after the heading, stepwise or not. Built apart
    /// from the tests, as `placeRefusals` is: built inline, one test's
    /// Debug build ran out of stack (SIGBUS).
    private static func heldClip(stepwise: Bool) -> LampPresentationSlide {
        var slide = Self.slide(picture: Motion.clip.applied(to: Self.still))
        slide.blocks.append(.init(id: "more", kind: .body, text: "More words", frame: "words"))
        if stepwise { slide.reveal = .stepwise }
        return slide
    }

    /// A held picture's clip that starts on a click plays on a step of its
    /// own once the words have arrived, as a layout's picture beside the
    /// words does (0069, amended), and not before.
    @Test(arguments: [false, true])
    func aHeldClipPlaysOnItsOwnStep(stepwise: Bool) throws {
        let slide = Self.heldClip(stepwise: stepwise)
        #expect(slide.composedPlan?.heldPicture?.id == "pic")
        #expect(slide.playedClip?.id == "pic")
        let plan = slide.revealPlan
        let words: [[LampPresentationRevealPlan.Part]] = stepwise ? [[.block("b")], [.block("more")]] : [[]]
        #expect(plan.units == words + [[.play("pic")]], "\(plan.units)")
        let pic = slide.blocks[2]
        #expect(!plan.isPlaying(pic, atStep: plan.stepCount - 1))
        #expect(plan.isPlaying(pic, atStep: plan.stepCount))
    }

    /// The layout a shipped remote draws plays the held clip at the same
    /// moment as the arranged slide.
    @Test(arguments: [false, true])
    func aHeldClipPlaysOnTheRemoteWhenItDoesHere(stepwise: Bool) throws {
        let slide = Self.heldClip(stepwise: stepwise)
        let pic = slide.blocks[2]
        let plan = slide.revealPlan
        for step in 0...plan.stepCount {
            let sent = LampPresentationRemoteState.sent(slide, at: step)
            let projected = try #require(sent.slide)
            #expect(projected.playedClip?.id == "pic")
            let phone = projected.revealPlan.isPlaying(pic, atStep: sent.step)
            #expect(phone == plan.isPlaying(pic, atStep: step), "\(step)")
        }
    }

    /// A held clip that starts on arrival takes no step; and where the
    /// picture behind the slide has a clip, that one plays, on its step,
    /// and the validator says the held one is shown still.
    @Test func aHeldClipOnArrivalTakesNoStepAndOneBehindIsPlayedFirst() {
        var arrival = Self.heldClip(stepwise: true)
        arrival.blocks[2].clip?.starts = .arrival
        #expect(arrival.playedClip?.id == "pic")
        #expect(!arrival.revealPlan.units.contains { $0.contains(.play("pic")) })

        var behind = Self.heldClip(stepwise: true)
        behind.blocks.append(.init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B",
                                   placement: .background, clip: .init(source: "Assets/b.mp4")))
        #expect(behind.composedPlan?.heldPicture?.id == "pic")
        #expect(behind.playedClip?.id == "bg")
        #expect(behind.revealPlan.units.last == [.play("bg")])
        let paths = LampPresentationDeckValidator.validate(Self.deck(behind))
            .filter { $0.message.hasPrefix("A slide plays one clip") }.map(\.path)
        #expect(paths == ["slides[0].blocks[2].clip"])
    }
}
