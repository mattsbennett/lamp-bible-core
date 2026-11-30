import Foundation
import Testing
@testable import LampCore

/// A frame holds the chart its slide's layout draws beside the words
/// (record 0094), exactly as it holds a picture (record 0080): only that
/// one, only where nothing else can lie over it. Over a picture behind the
/// slide it is drawn on a solid plate filling its frame.
struct LampPresentationHeldChartTests {
    private static func frame(
        _ name: String, x: Double, y: Double, width: Double = 0.4, height: Double = 0.55,
        backing: LampPresentationFrameBacking? = nil, rule: LampPresentationFrameRule? = nil
    ) -> LampPresentationFrame {
        .init(name: name, x: x, y: y, width: width, height: height, backing: backing, rule: rule)
    }

    /// Words at the left, the chart's frame at the right, well apart.
    private static let frames = [
        frame("words", x: 0.05, y: 0.1, width: 0.35, height: 0.35),
        frame("chart", x: 0.5, y: 0.1),
    ]

    static let chart = LampPresentationBlock(
        id: "chart", kind: .chart, text: "Love by book",
        chart: .init(
            source: .init(strongs: "G26", translationID: "T"), by: .book,
            values: [.init(label: "John", value: 7), .init(label: "Romans", value: 9, standing: .more)]
        ),
        frame: "chart"
    )

    private static func slide(
        _ layout: LampPresentationSlideLayout = .titleAndBody,
        chart: LampPresentationBlock = Self.chart,
        behind: Bool = false,
        caption: Bool = true,
        frames: [LampPresentationFrame] = Self.frames
    ) -> LampPresentationSlide {
        var blocks: [LampPresentationBlock] = [
            .init(id: "t", kind: .title, text: "Heading", frame: "words"),
            .init(id: "b", kind: .body, text: "Words"),
            chart,
        ]
        if caption { blocks.append(.init(id: "cap", kind: .caption, text: "Counted in the BSB")) }
        if behind {
            blocks.append(.init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background))
        }
        return LampPresentationSlide(layout: layout, blocks: blocks, composition: .init(frames: frames))
    }

    private static func deck(_ slide: LampPresentationSlide) -> LampPresentationDeck {
        LampPresentationDeck(title: "D", slides: [slide])
    }

    // MARK: - Which chart is held

    /// Over the eight layouts: a framed chart is held exactly where the
    /// layout draws it beside its words, with its caption under it, as a
    /// picture is; a layout with no such place says so.
    @Test(arguments: LampPresentationSlideLayout.allCases)
    func aFrameHoldsTheChartOnlyWhereTheLayoutDrawsItBesideTheWords(layout: LampPresentationSlideLayout) throws {
        let slide = Self.slide(layout)
        let composed = try #require(slide.composedPlan)
        let beside = slide.plan.image?.id == "chart"
        #expect([.titleAndBody, .blank, .scripture, .quotation, .image].contains(layout) == beside)
        #expect((composed.heldPicture?.id == "chart") == beside, "\(composed.refusals)")
        if beside {
            #expect(composed.frames.first { $0.id == "chart" }?.picture?.id == "chart")
            #expect(composed.blocks(in: "chart").map(\.id) == ["cap"])
            #expect(composed.pictureCaption?.id == "cap" && slide.credit(of: "chart")?.id == "cap")
            #expect(slide.pictureBeside?.id == "chart" && slide.drawsPictureBeside && slide.draws(Self.chart))
            #expect(composed.ignored.isEmpty)
            #expect(!LampPresentationDeckValidator.validate(Self.deck(slide)).contains { $0.path.hasPrefix("slides[0].blocks[2]") })
        } else {
            #expect(composed.refusals["chart"] == .noSideSlot)
            #expect(!slide.draws(Self.chart))
        }
    }

    // MARK: - Why a chart isn't held

    typealias Refusal = LampPresentationComposedPlan.Refusal
    struct RefusalCase: Sendable, CustomStringConvertible {
        var name: String
        var slide: LampPresentationSlide
        var refusal: Refusal
        var description: String { name }

        init(_ name: String, _ slide: LampPresentationSlide, _ refusal: Refusal) {
            self.name = name
            self.slide = slide
            self.refusal = refusal
        }
    }

    /// Each refusal a picture has, of a chart. Built apart from the test,
    /// as the picture's are, for the Debug build's stack.
    private static func refusals() -> [RefusalCase] {
        var words = Self.slide()
        words.blocks[1].frame = "chart"
        var undrawn = chart
        undrawn.frame = "elsewhere"
        var unframed = chart
        unframed.frame = nil
        var second = Self.slide()
        second.blocks.insert(.init(id: "first", kind: .image, assetPath: "Assets/f.jpg", altText: "F"), at: 0)
        return [
            .init("words in the frame", words, .wordsInFrame("chart")),
            .init("overlapped", Self.slide(frames: Self.frames + [Self.frame("over", x: 0.6, y: 0.3)]), .overlaps("over")),
            .init("inside a rule's reach",
                  Self.slide(frames: [Self.frame("words", x: 0.05, y: 0.1, width: 0.42, height: 0.35, rule: .init(weight: 16)),
                                      Self.frames[1]]),
                  .withinRuleReach("words")),
            .init("its rule reaching another",
                  Self.slide(frames: [Self.frames[0], Self.frame("chart", x: 0.42, y: 0.1, rule: .init(weight: 16))]),
                  .ruleReaches("words")),
            .init("a picture first", second, .notBeside),
            .init("an undrawn frame", Self.slide(chart: undrawn), .undrawnFrame("elsewhere")),
            .init("no frame", Self.slide(chart: unframed), .unframed),
            .init("no place beside the words", Self.slide(.title), .noSideSlot),
        ]
    }

    /// Each refusal, with its reason, said once by the validator at the
    /// chart, in words that say chart where they mean one.
    @Test(arguments: refusals())
    func aChartAFrameCannotHoldIsSaidNotToBeDrawnAndWhy(_ c: RefusalCase) throws {
        let composed = try #require(c.slide.composedPlan, "\(c)")
        #expect(composed.heldPicture == nil, "\(c)")
        #expect(composed.refusals["chart"] == c.refusal, "\(c): \(String(describing: composed.refusals["chart"]))")
        let index = try #require(c.slide.blocks.firstIndex { $0.id == "chart" })
        let said = LampPresentationDeckValidator.validate(Self.deck(c.slide)).filter { $0.path == "slides[0].blocks[\(index)]" }
        let undrawn = said.filter { $0.message.contains("is not drawn") }
        #expect(undrawn.count == 1 && undrawn.allSatisfy { $0.severity == .warning }, "\(c)")
        #expect(undrawn.first?.message.contains(c.refusal.reason) == true, "\(c): \(said.map(\.message))")
        #expect(undrawn.first?.message.contains("This chart is not drawn") == true)
        #expect(!c.refusal.reason.contains("a still picture"))
    }

    /// A chart's stray `video` plays nothing, so it doesn't refuse the hold
    /// as moving, which only a picture does.
    @Test func aChartWithAStrayVideoIsHeld() throws {
        var moving = Self.chart
        moving.video = "Assets/loop.mp4"
        moving.clip = .init(source: "Assets/clip.mp4")
        let composed = try #require(Self.slide(chart: moving).composedPlan)
        #expect(composed.heldPicture?.id == "chart", "\(composed.refusals)")
        #expect(composed.refusals["chart"] == nil)
    }

    // MARK: - The plate it stands on

    /// Over a picture behind the slide, the drawn frame is a solid plate
    /// filling it, in its colour or the theme's background, its padding and
    /// radius kept; on the plain ground the frame is as stored, and a held
    /// picture's frame is as stored either way.
    @Test func theDrawnFrameIsAPlateOverAPictureAndAsStoredWithout() throws {
        let asked = LampPresentationFrameBacking(form: "shade", fit: "text", padding: 40, radius: 12, opacity: 0.3)
        let stored = Self.frame("chart", x: 0.5, y: 0.1, backing: asked)
        let frames = [Self.frames[0], stored]
        let over = try #require(Self.slide(behind: true, frames: frames).composedPlan?.frames.first { $0.id == "chart" })
        #expect(over.picture?.id == "chart")
        #expect(over.frame.backing == .init(form: "plate", fit: "frame", padding: 40, radius: 12, color: "background", opacity: 1))
        #expect(over.frame.backing?.drawnForm == .plate && over.frame.backing?.drawnFit == .frame)
        #expect(over.frame.wordsInset == 40)
        // Everything else of the frame is its own.
        var unbacked = over.frame
        unbacked.backing = stored.backing
        #expect(unbacked == stored)

        // A colour it names is kept.
        var coloured = stored
        coloured.backing?.color = "#203040"
        let named = try #require(Self.slide(behind: true, frames: [Self.frames[0], coloured]).composedPlan?.frames.last)
        #expect(named.frame.backing?.color == "#203040" && named.frame.backing?.drawnOpacity == 1)
        // No backing at all still stands on a plate in the background.
        let bare = try #require(Self.slide(behind: true).composedPlan?.frames.last)
        #expect(bare.frame.backing == .init(form: "plate", fit: "frame", color: "background", opacity: 1))

        // On the plain ground, as stored.
        let plain = try #require(Self.slide(frames: frames).composedPlan?.frames.last)
        #expect(plain.picture?.id == "chart" && plain.frame == stored)
        // A picture held over a picture is as stored.
        var picture = Self.slide(behind: true, frames: frames)
        picture.blocks[2] = .init(id: "chart", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "chart")
        let held = try #require(picture.composedPlan?.frames.last)
        #expect(held.picture?.kind == .image && held.frame == stored)
        // The deck keeps what was written.
        let slide = Self.slide(behind: true, frames: frames)
        let decoded = try JSONDecoder().decode(LampPresentationSlide.self, from: JSONEncoder().encode(slide))
        #expect(decoded.composition?.frames.last == stored)
    }

    /// Over a picture, a held chart's frame with a rule stands on a plate
    /// whose padding is at least the rule's reach and whose radius is no
    /// more than the padding leaves past it (after Codex's fifth to seventh
    /// rounds); the validator says where that grows the padding or cuts the
    /// radius, naming both. Without a rule, or on the plain ground, the
    /// frame is as it was; a frame of a layout's room at 24 units of
    /// padding is too small once the padding grows.
    @Test func aChartsPlateHoldsItsRule() throws {
        func drawn(_ backing: LampPresentationFrameBacking?, _ rule: LampPresentationFrameRule?) -> (Double?, Double?) {
            let frame = Self.frame("chart", x: 0.5, y: 0.1, backing: backing, rule: rule).standingAChart
            return (frame.backing?.drawnPadding, frame.backing?.drawnRadius)
        }
        #expect(drawn(nil, .init()) == (38, 0))
        #expect(drawn(.init(padding: 60, radius: 40), .init(weight: 16)) == (60, 12))
        #expect(drawn(.init(padding: 64, radius: 10), .init(weight: 1)) == (64, 10))
        #expect(drawn(.init(padding: 40, radius: 30), .init(weight: 16)) == (48, 0))
        #expect(drawn(.init(padding: 30, radius: 8), nil) == (30, 8))
        func said(
            _ backing: LampPresentationFrameBacking?, _ rule: LampPresentationFrameRule?, behind: Bool = true,
            width: Double = 0.5, height: Double = 0.8
        ) -> [String] {
            let slide = Self.slide(behind: behind, frames: [
                Self.frames[0], Self.frame("chart", x: 0.45, y: 0.1, width: width, height: height, backing: backing, rule: rule),
            ])
            return LampPresentationDeckValidator.validate(Self.deck(slide))
                .filter { $0.path == "slides[0].composition.frames[1]" && $0.message.contains("holds a chart") }
                .map(\.message)
        }
        #expect(said(nil, .init()) == [
            "This frame holds a chart over the picture behind the slide, on a solid plate that holds its rule and "
                + "the room the rule is read in, so its padding is drawn at 38 design units and its radius at 0.",
        ])
        #expect(said(.init(padding: 60, radius: 40), .init(weight: 16)).first?.hasSuffix("drawn at 60 design units and its radius at 12.") == true)
        #expect(said(.init(padding: 64, radius: 10), .init(weight: 1)).isEmpty)
        #expect(said(nil, .init(), behind: false).isEmpty)
        #expect(said(nil, nil).isEmpty)
        // 0.7 of 900 less 48 leaves 582, room enough; less 76, not.
        #expect(said(nil, nil, width: 0.41, height: 0.7).isEmpty)
        let small = said(nil, .init(), width: 0.41, height: 0.7)
        #expect(small.count == 2 && small.contains { $0.contains("0.36") }, "\(small)")
    }

    /// A blank slide's caption with no picture or chart on the slide is
    /// taken and drawn nowhere, which the plan says (Codex, round 7 on
    /// 0094), and is among what it doesn't draw, so the slide and the
    /// validator say so too (round 8); an image slide draws one under its
    /// placeholder, and a picture behind the slide takes one as its credit.
    @Test func aCaptionTheLayoutDrawsNowhereIsSaidByThePlan() throws {
        func plan(_ layout: LampPresentationSlideLayout, _ extra: [LampPresentationBlock] = []) -> LampPresentationSlidePlan {
            LampPresentationSlide(layout: layout, blocks: [
                .init(id: "w", kind: .body, text: "Words"),
                .init(id: "cap", kind: .caption, text: "Awaiting photo"),
            ] + extra).plan
        }
        let blank = plan(.blank)
        #expect(blank.caption?.id == "cap" && blank.captionUndrawn && !blank.drawn.contains { $0.id == "cap" })
        #expect(blank.ignored.map(\.id) == ["cap"])
        let caption = LampPresentationBlock(id: "cap", kind: .caption, text: "Awaiting photo")
        let slide = LampPresentationSlide(layout: .blank, blocks: [.init(id: "w", kind: .body, text: "Words"), caption])
        #expect(!slide.draws(caption))
        #expect(!LampPresentationSlide(layout: .blank, blocks: [.init(id: "w", kind: .body, text: "Words")]).wouldDraw(caption))
        #expect(LampPresentationDeckValidator.validate(Self.deck(slide)).contains {
            $0.path == "slides[0].blocks[1]"
                && $0.message == "A blank slide does not draw caption content without an image or chart to caption. "
                    + "Move it to another slide or change the layout."
        })
        for drawn in [
            plan(.image),
            plan(.blank, [.init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background)]),
            plan(.blank, [Self.chart]),
        ] {
            #expect(drawn.caption?.id == "cap" && !drawn.captionUndrawn && drawn.drawn.contains { $0.id == "cap" })
            #expect(!drawn.ignored.contains { $0.id == "cap" })
        }
    }

    // MARK: - The reveal

    /// A chart's heading is drawn without its emphasis, so it gives a
    /// slide that lights its emphasis last nothing to light, held or not.
    @Test func aChartHeadingsEmphasisMakesNoRevealStep() throws {
        var emphatic = Self.chart
        emphatic.emphasis = [.init(text: "Love")]
        var slide = Self.slide(chart: emphatic)
        slide.revealsEmphasis = true
        #expect(slide.composedPlan?.heldPicture?.id == "chart")
        #expect(!slide.revealPlan.emphasisStep)
        #expect(LampPresentationDeckValidator.validate(Self.deck(slide)).contains { $0.path == "slides[0].revealsEmphasis" })
        // Words with emphasis beside it do light.
        slide.blocks[1].emphasis = [.init(text: "Words")]
        #expect(slide.revealPlan.emphasisStep)
    }

    // MARK: - The validator

    /// Over a picture, a held chart's frame naming a form, fit or opacity
    /// is told they aren't read; on the plain ground, where they are, it
    /// isn't. A held picture's frame is never told so.
    @Test func aChartsFrameIsToldWhichOfItsBackingIsNotRead() throws {
        func said(_ backing: LampPresentationFrameBacking?, behind: Bool, picture: Bool = false) -> [String] {
            var slide = Self.slide(behind: behind, frames: [Self.frames[0], Self.frame("chart", x: 0.5, y: 0.1, backing: backing)])
            if picture {
                slide.blocks[2] = .init(id: "chart", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "chart")
            }
            return LampPresentationDeckValidator.validate(Self.deck(slide))
                .filter { $0.path == "slides[0].composition.frames[1].backing" && $0.message.contains("holds a chart") }
                .map(\.message)
        }
        let all = LampPresentationFrameBacking(form: "plate", fit: "text", padding: 30, color: "accent", opacity: 0.4)
        #expect(said(all, behind: true) == [
            "This frame holds a chart over the picture behind the slide, so it stands on a solid plate filling the "
                + "frame, and its backing's form, fit and opacity are not read; its padding, radius and color are.",
        ])
        #expect(said(.init(form: "shade"), behind: true).first?.contains("its backing's form is not read") == true)
        // A value Lamp can't read is still one given.
        var unreadable = LampPresentationFrameBacking(padding: 10)
        unreadable.unreadable = ["opacity"]
        #expect(said(unreadable, behind: true).first?.contains("its backing's opacity is not read") == true)
        #expect(said(.init(padding: 30, radius: 8, color: "accent"), behind: true).isEmpty)
        #expect(said(all, behind: false).isEmpty)
        #expect(said(all, behind: true, picture: true).isEmpty)
    }

    struct SizeCase: Sendable, CustomStringConvertible {
        var width: Double
        var height: Double
        var backing: LampPresentationFrameBacking?
        var behind: Bool
        var standard = true
        var warned: Bool
        var description: String {
            "\(width) x \(height) \(backing?.padding ?? 0) \(behind ? "behind" : "plain") \(standard ? "4:3" : "16:9")"
        }
    }

    /// A held chart's frame whose room inside its padding is smaller than
    /// the room a layout gives a chart, 0.36 of a standard slide across or
    /// 574 of its 900 rows down, title-and-body's chart slot (Codex, round 8
    /// on 0094), is warned of; at that size it isn't. Over a picture the
    /// padding is the plate's, 24 design units unless the backing gives
    /// another (Codex, round 1 on 0094).
    static let sizeCases: [SizeCase] = [
        .init(width: 0.36, height: 574.0 / 900, behind: false, warned: false),
        .init(width: 0.35, height: 0.7, behind: false, warned: true),
        // 540 rows: room enough at the old least, half the slide, not now.
        .init(width: 0.5, height: 0.6, behind: false, warned: true),
        .init(width: 0.5, height: 573.0 / 900, behind: false, warned: true),
        .init(width: 0.45, height: 0.8, behind: false, warned: false),
        // On the plate over a picture, 24 units of padding each side.
        .init(width: 0.36, height: 574.0 / 900, behind: true, warned: true),
        .init(width: 0.41, height: 0.7, behind: true, warned: false),
        .init(width: 0.41, height: 0.7, backing: .init(padding: 64), behind: true, warned: true),
        // A plate the frame asks for on the plain ground, its padding read.
        .init(width: 0.45, height: 0.8, backing: .init(form: "plate", padding: 64, color: "accent"), behind: false, warned: true),
        // A padding a shade would have, which the plain ground draws none of.
        .init(width: 0.36, height: 574.0 / 900, backing: .init(padding: 64), behind: false, warned: false),
        // Measured on the deck's own grid (Codex, round 2 on 0094): 0.395 of
        // 1,600 less 48 leaves 584, 36.5%; of 1,200 it leaves 426, 35.5%.
        .init(width: 0.395, height: 0.7, behind: true, standard: false, warned: false),
        .init(width: 0.395, height: 0.7, behind: true, standard: true, warned: true),
        .init(width: 0.38, height: 0.7, behind: true, standard: false, warned: true),
        // Exactly the room, which floating point makes 431.99999999999994 of
        // 432 across (Codex, round 2 on item 8's step 4), and a hair less.
        .init(width: 0.41, height: 0.8, backing: .init(form: "plate", padding: 30, color: "accent"), behind: false, warned: false),
        .init(width: 0.4099, height: 0.8, backing: .init(form: "plate", padding: 30, color: "accent"), behind: false, warned: true),
    ]

    @Test(arguments: sizeCases)
    func aChartsFrameSmallerThanALayoutsRoomIsWarnedOf(_ c: SizeCase) throws {
        let slide = Self.slide(behind: c.behind, frames: [
            Self.frames[0], Self.frame("chart", x: 0.5, y: 0.1, width: c.width, height: c.height, backing: c.backing),
        ])
        #expect(slide.composedPlan?.heldPicture?.id == "chart")
        var deck = Self.deck(slide)
        deck.aspectRatio = c.standard ? .standard : .widescreen
        let size = LampPresentationDeckValidator.validate(deck)
            .filter { $0.path == "slides[0].composition.frames[1]" && $0.message.contains("holds a chart") }
        #expect(size.count == (c.warned ? 1 : 0), "\(c): \(size.map(\.message))")
        #expect(size.allSatisfy {
            $0.severity == .warning && $0.message.contains("narrower than 0.36 of the slide or lower than 0.64 of it")
        }, "\(size.map(\.message))")
        // A picture held in the same frame is not.
        var picture = slide
        picture.blocks[2] = .init(id: "chart", kind: .image, assetPath: "Assets/p.jpg", altText: "P", frame: "chart")
        #expect(!LampPresentationDeckValidator.validate(Self.deck(picture)).contains { $0.message.contains("holds a chart") })
    }

    /// Over a picture a held chart's frame is told once that its form, fit
    /// and opacity aren't read, in place of the advice any frame gets of
    /// them, which would ask for a plate it already stands on (Codex, round
    /// 1 on 0094). Laid on the plain ground, or naming words, it gets that
    /// advice as any frame does.
    @Test func aChartsFrameIsNotAdvisedOnWhatItsPlateDoesNotRead() throws {
        let asked = LampPresentationFrameBacking(form: "glass", fit: "frame", opacity: 4)
        func paths(behind: Bool, chart: Bool = true) -> Set<String> {
            var slide = Self.slide(behind: behind, frames: [Self.frames[0], Self.frame("chart", x: 0.5, y: 0.1, backing: asked)])
            if !chart { slide.blocks[2].frame = nil; slide.blocks[1].frame = "chart" }
            return Set(LampPresentationDeckValidator.validate(Self.deck(slide)).map(\.path)
                .filter { $0.hasPrefix("slides[0].composition.frames[1].backing") })
        }
        let generic: Set<String> = [
            "slides[0].composition.frames[1].backing.form", "slides[0].composition.frames[1].backing.fit",
            "slides[0].composition.frames[1].backing.opacity",
        ]
        #expect(paths(behind: true) == ["slides[0].composition.frames[1].backing"])
        #expect(paths(behind: false).isSuperset(of: generic))
        #expect(paths(behind: true, chart: false).isSuperset(of: generic))
        // The shade a frame of words over a picture is told to make a plate.
        let shade = Self.slide(behind: true, frames: [
            Self.frames[0], Self.frame("chart", x: 0.5, y: 0.1, backing: .init(form: "shade", fit: "frame")),
        ])
        #expect(!LampPresentationDeckValidator.validate(Self.deck(shade)).contains { $0.message.contains("Make it a plate") })
    }

    /// A held chart's plate over a picture is its frame's plain-ground look
    /// on the plate (Codex, round 4 on 0094): the backing's colour where
    /// the frame's ink reads on it, else where Lamp's does, the slide's
    /// before the deck's, else the theme's ground Lamp's reads best on; and
    /// the validator says where the colour gives way, as the canvas decides.
    @Test func aChartsPlateIsItsFramesPlainLookOnThePlate() throws {
        let theme = LampPresentationTheme.lampDark
        func look(
            _ backing: LampPresentationFrameBacking, ink: String? = nil, slideInk: String? = nil
        ) -> LampPresentationPlainFrameLook? {
            var frame = Self.frame("chart", x: 0.5, y: 0.1, backing: backing)
            frame.ink = ink
            var slide = Self.slide(behind: true)
            if let slideInk { slide.theme = .init(foregroundColor: slideInk) }
            return slide.heldChartLook(in: frame, over: theme)
        }
        let grey = try #require(look(.init(color: "#777777")))
        #expect(grey.plate == theme.backgroundColor && grey.ink?.text == theme.foregroundColor && grey.colorOverruled)
        #expect(grey.plateOpacity == 1 && grey.reading == theme.backgroundColor)
        let navy = try #require(look(.init(color: "#203A5C")))
        #expect(navy.plate == "#203A5C" && !navy.colorOverruled)
        // A name Lamp can't read is overruled for the background; no name
        // at all is the background asked for (Codex, round 5 on 0094).
        let unread = try #require(look(.init(color: "teal")))
        #expect(unread.plate == theme.backgroundColor && unread.colorOverruled && !unread.inkOverruled)
        let unnamed = try #require(look(.init()))
        #expect(unnamed.plate == theme.backgroundColor && !unnamed.colorOverruled)
        // A colour given as a number is rejected, and stays said to be
        // through the plate's rebuilt backing (Codex, round 6 on 0094).
        let rejected = try JSONDecoder().decode(LampPresentationFrameBacking.self, from: Data(#"{"color": 42}"#.utf8))
        #expect(rejected.color == nil && rejected.unreadable.contains("color"))
        #expect(Self.frame("chart", x: 0.5, y: 0.1, backing: rejected).standingAChart.backing?.unreadable == ["color"])
        let numbered = try #require(look(rejected))
        #expect(numbered.plate == theme.backgroundColor && numbered.colorOverruled)
        let inked = try #require(look(.init(), ink: "background"))
        #expect(inked.plate == theme.backgroundColor && inked.ink?.text == theme.foregroundColor && inked.inkOverruled)
        // Black reads on the grey at 4.69:1: named by the frame, or as the
        // slide's own words' colour, the grey stands, in black.
        #expect(LampPresentationColor.contrast(.init(red: 0, green: 0, blue: 0), LampPresentationColor(hex: "#777777")!) >= 4.5)
        for found in [look(.init(color: "#777777"), ink: "#000000"), look(.init(color: "#777777"), slideInk: "#000000")] {
            let found = try #require(found)
            #expect(found.plate == "#777777" && found.ink?.text == "#000000" && !found.colorOverruled && !found.inkOverruled)
        }

        func said(_ color: String, behind: Bool, slideInk: String? = nil) -> [String] {
            var slide = Self.slide(behind: behind, frames: [Self.frames[0], Self.frame("chart", x: 0.5, y: 0.1, backing: .init(color: color))])
            if let slideInk { slide.theme = .init(foregroundColor: slideInk) }
            return LampPresentationDeckValidator.validate(Self.deck(slide))
                .filter { $0.path == "slides[0].composition.frames[1].backing.color" }.map(\.message)
        }
        #expect(said("#777777", behind: true) == [
            "Neither this frame's ink, the slide's nor the theme's reads at 4.5:1 on this frame's backing color "
                + "#777777, so the chart it holds stands on #111827 instead.",
        ])
        #expect(said("#777777", behind: true, slideInk: "#000000").isEmpty)
        #expect(said("#203A5C", behind: true).isEmpty)
        #expect(said("#777777", behind: false).isEmpty)
    }
}
