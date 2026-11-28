import Foundation
import Testing
@testable import LampCore

/// A slide arranged by its author (record 0054): which frame each block is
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
        #expect(plan.ignored.map(\.id) == ["bg2", "side", "chart"])
        // A caption that names no frame stays the picture's credit.
        #expect(plan.credit?.id == "credit")
        #expect(plan.blocks(in: "only").map(\.id) == ["b"])
        // Nor does a composed slide play a picture beside its words.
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

    /// A remote that draws only a slide's layout is handed a composed
    /// slide's step only where the layout reveals as the composition does;
    /// elsewhere none, which shows it whole, and the composed step apart.
    @Test func aRemoteDrawingTheLayoutIsHandedAStepOnlyWhereTheyAgree() {
        var differ = Self.composed([
            .init(id: "a", kind: .body, text: "One", frame: "f"),
            .init(id: "b", kind: .body, text: "Two", frame: "g"),
        ], frames: [Self.frame("g"), Self.frame("f", y: 0.6)])
        differ.reveal = .stepwise
        // Apart, the layout's remote is shown its last step: all of it.
        let apart = LampPresentationRemoteState.revealSteps(for: differ, at: 0)
        #expect(apart.current == 1 && apart.composed == 0)
        var agree = differ
        agree.composition = .init(frames: [Self.frame("f"), Self.frame("g", y: 0.6)])
        #expect(LampPresentationRemoteState.revealSteps(for: agree, at: 1) == (1, 1))
        let plain = LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .body, text: "One")])
        #expect(LampPresentationRemoteState.revealSteps(for: plain, at: 2) == (2, nil))
        let state = LampPresentationRemoteState(
            deckID: "d", deckTitle: "D", aspectRatio: .widescreen, theme: .lampDark, currentSlideIndex: 0,
            slideCount: 1, slideReferences: [], currentSlide: differ, nextSlide: nil, elapsedSeconds: 0,
            isBlackout: false, canGoPrevious: false, canGoNext: false,
            currentRevealStep: apart.current, composedRevealStep: apart.composed
        )
        #expect(state.shownRevealStep == 0)
    }

    /// A remote is told a composed slide's clip is paused or playing only
    /// once the clip plays, so it offers no Pause before the presenter takes
    /// one.
    @Test func aRemoteIsToldOfAComposedClipOnlyOnceItPlays() {
        var slide = Self.composed([
            .init(id: "bg", kind: .image, assetPath: "Assets/a.jpg", placement: .background,
                  clip: .init(source: "Assets/a.mp4", starts: .click)),
            .init(id: "p", kind: .body, text: "Words", frame: "f"),
        ], frames: [Self.frame("f")])
        slide.reveal = .stepwise
        let plays = slide.revealPlan.stepCount
        #expect(LampPresentationRemoteState.clipPaused(for: slide, at: 0, paused: false) == nil)
        #expect(LampPresentationRemoteState.clipPaused(for: slide, at: plays, paused: true) == true)
        let plain = LampPresentationSlide(layout: .image, blocks: [slide.blocks[0]])
        #expect(LampPresentationRemoteState.clipPaused(for: plain, at: 0, paused: false) == false)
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

    @Test func aPhoneThatKnowsNoCompositionStillOpensAComposedSlide() throws {
        let slide = Self.composed([
            .init(kind: .title, text: "Grace", frame: "top"),
            .init(kind: .body, text: "Body", frame: "low"),
        ], frames: [
            .init(name: "top", x: 0.1, y: 0.1, width: 0.5, height: 0.2, align: "center", anchor: "bottom", size: 72),
            Self.frame("low", y: 0.6),
        ])
        let data = try JSONEncoder().encode(slide)
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.text) == ["Grace", "Body"])
        // And this build reads back what it wrote.
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: data) == slide)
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
        #expect(has(.warning, "slides[0].blocks[2].frame"))
        // The chart isn't drawn, and is said not to be once.
        #expect(has(.warning, "slides[0].blocks[2]"))
    }

    /// A composed slide plays only the picture behind it, so a side
    /// picture's video or clip is said not to be drawn, never to be "shown
    /// still" as though another were played in its place.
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
