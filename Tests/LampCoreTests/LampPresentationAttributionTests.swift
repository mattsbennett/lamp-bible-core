import Foundation
import Testing
@testable import LampCore

/// One attribution, the stored order's (record 0070), held over generated
/// arranged slides: the projection a remote is sent keeps the stored order
/// and pairs as `attribution` does; the composed reveal brings each citation
/// with the passages attribution gives it; and where the validator warns of
/// nothing, every frame reads as attribution pairs.
struct LampPresentationAttributionTests {
    /// A small deterministic generator, so a failure names a slide that
    /// can be generated again.
    struct Generator {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    static let kinds: [LampPresentationBlockKind] = [
        .title, .subtitle, .body, .scripture, .quotation, .citation, .citation, .scripture, .caption,
    ]
    static let layouts: [LampPresentationSlideLayout] = [.title, .titleAndBody, .scripture, .quotation, .twoColumn, .closing, .blank]

    /// The `seed`th generated arranged slide: two or three frames, up to
    /// eight blocks of every framed kind in any order, some naming no frame,
    /// some naming one the slide doesn't draw, on any layout and form.
    static func slide(_ seed: UInt64) -> LampPresentationSlide {
        var random = Generator(state: seed &+ 0x9E37_79B9_7F4A_7C15)
        let frameCount = 2 + random.next(2)
        let frames = (0..<frameCount).map { index in
            LampPresentationFrame(name: "f\(index)", x: 0.05 + 0.3 * Double(index), y: 0.1, width: 0.28, height: 0.8)
        }
        let count = 2 + random.next(7)
        let blocks = (0..<count).map { index -> LampPresentationBlock in
            let kind = kinds[random.next(kinds.count)]
            let pick = random.next(frameCount + 2)
            let frame = pick < frameCount ? "f\(pick)" : (pick == frameCount ? nil : "missing")
            return .init(id: "b\(index)", kind: kind, text: "\(kind.rawValue) \(index)", frame: frame)
        }
        let variants: [LampPresentationSlideVariant?] = [nil, nil, .word, .statement]
        return LampPresentationSlide(
            layout: layouts[random.next(layouts.count)],
            blocks: blocks,
            reveal: .stepwise,
            variant: variants[random.next(variants.count)],
            composition: .init(frames: frames)
        )
    }

    static let seeds: [UInt64] = Array(0..<400)

    /// The projection is the stored order, less what the arrangement leaves
    /// out, with nothing moved; it draws every framed word; and its plan
    /// pairs as attribution does.
    @Test func theProjectionKeepsTheStoredOrderAndPairsAsAttribution() throws {
        for seed in Self.seeds {
            let slide = Self.slide(seed)
            guard slide.composedPlan != nil else { continue }
            let projected = slide.layoutProjection
            let stored = slide.blocks.map(\.id)
            let kept = projected.blocks.map(\.id)
            #expect(kept == stored.filter { kept.contains($0) }, "seed \(seed): reordered")
            #expect(!projected.plan.ignored.contains { $0.kind.isFramed }, "seed \(seed): dropped words")
            let plan = projected.plan
            let groups = projected.layout == .twoColumn ? plan.columnGroups.flatMap(\.groups) : plan.quoteGroups
            #expect(groups == slide.attribution.groups, "seed \(seed)")
            #expect(projected.layout != .blank || slide.layout == .blank, "seed \(seed): projected blank")
        }
    }

    /// Each citation arrives with the last of the passages attribution
    /// gives it, whichever frame holds it, and one crediting no passage
    /// that arrives is there from the start.
    @Test func theComposedRevealBringsEachCitationWithItsPassages() throws {
        for seed in Self.seeds {
            let slide = Self.slide(seed)
            guard slide.composedPlan != nil else { continue }
            let units = slide.revealPlan.units
            func unit(of part: LampPresentationRevealPlan.Part) -> Int? { units.firstIndex { $0.contains(part) } }
            for group in slide.attribution.groups {
                guard let citation = group.citation else { continue }
                let arrivals = group.quotations.compactMap { passage -> Int? in
                    units.lastIndex { unit in
                        unit.contains(.block(passage.id)) || unit.contains { part in
                            if case .listItem(let block, _) = part { return block == passage.id }
                            return false
                        }
                    }
                }
                #expect(unit(of: .block(citation.id)) == arrivals.max(), "seed \(seed): \(citation.id)")
            }
        }
    }

    /// Where the validator says nothing of attribution, every frame reads
    /// as attribution pairs: each passage's next citation in its frame is
    /// its own, and each citation's passages lie in one frame.
    @Test func whereNothingIsSaidEveryFrameReadsAsAttributionPairs() throws {
        var unwarned = 0
        for seed in Self.seeds {
            let slide = Self.slide(seed)
            guard let composed = slide.composedPlan else { continue }
            let reading = slide.layoutReading
            let said = LampPresentationDeckValidator.attributionIssues(
                slide, composed: composed, reading: reading, readingPlan: reading.plan, attribution: slide.attribution,
                path: "s"
            )
            guard said.isEmpty else { continue }
            unwarned += 1
            let attribution = slide.attribution
            for placed in composed.frames {
                for (position, block) in placed.blocks.enumerated() where attribution.isPassage(block.id) {
                    if let next = placed.blocks[(position + 1)...].first(where: { $0.kind == .citation }) {
                        #expect(attribution.citation(of: block.id) == next.id, "seed \(seed): \(block.id)")
                    }
                }
            }
            for group in attribution.groups where group.citation != nil {
                let frames = Set(group.quotations.compactMap { passage in
                    composed.frames.first { $0.blocks.contains { $0.id == passage.id } }?.id
                })
                #expect(frames.count <= 1, "seed \(seed)")
            }
        }
        // The corpus holds both kinds, or the test proves nothing.
        #expect(unwarned > 20 && unwarned < Self.seeds.count - 20)
    }

    /// Quotations after a citation standing alone share no citation, and
    /// aren't said to, arranged or not: the warning asks the quotations'
    /// own group, as the Python validator does.
    @Test func quotationsAfterALoneCitationShareNone() {
        let blocks: [LampPresentationBlock] = [
            .init(kind: .citation, text: "Source", frame: "f"),
            .init(kind: .scripture, text: "First verse", frame: "f"),
            .init(kind: .scripture, text: "Second verse", frame: "f"),
        ]
        let laidOut = LampPresentationSlide(layout: .titleAndBody, blocks: blocks)
        var arranged = laidOut
        arranged.composition = .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.6)])
        for slide in [laidOut, arranged] {
            let said = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide]))
            #expect(!said.contains { $0.message.contains("share one citation") })
        }
        // Followed by it, they do.
        var shared = laidOut
        shared.blocks = [blocks[1], blocks[2], blocks[0]]
        let said = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [shared]))
        #expect(said.contains { $0.message.contains("share one citation") })
    }

    private static func frames(_ names: String...) -> LampPresentationComposition {
        .init(frames: names.enumerated().map { index, name in
            .init(name: name, x: 0.02 + 0.24 * Double(index), y: 0.1, width: 0.22, height: 0.8)
        })
    }

    private static func said(_ slide: LampPresentationSlide) -> [LampPresentationDeckIssue] {
        LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide])).filter { $0.severity == .warning }
    }

    /// A blank slide pairs no citation, setting them all at its foot, so an
    /// arranged one with a citation is read, and projected, as a title and
    /// body slide: a heading in one frame isn't a passage of the other
    /// frame's source (Codex).
    @Test func anArrangedBlankSlideWithACitationIsReadAsTitleAndBody() throws {
        let slide = LampPresentationSlide(layout: .blank, blocks: [
            .init(id: "t", kind: .title, text: "Heading", frame: "a"),
            .init(id: "q", kind: .quotation, text: "A saying", frame: "b"),
            .init(id: "c", kind: .citation, text: "Source", frame: "b"),
        ], composition: Self.frames("a", "b"))
        #expect(slide.layoutProjection.layout == .titleAndBody)
        #expect(slide.attribution.passages(of: "c").map(\.id) == ["q"])
        #expect(!slide.attribution.isPassage("t"))
        #expect(Self.said(slide).isEmpty)
        // Without a citation it stays blank: there is nothing to pair.
        var uncited = slide
        uncited.blocks.removeLast()
        #expect(uncited.layoutProjection.layout == .blank)
    }

    /// A column runs from its heading to the next in the blocks' order, so
    /// both headings stored first put both frames' passages under the
    /// second, which is warned of; each heading before its own passages
    /// isn't (Codex).
    @Test func twoColumnHeadingsStoredFirstAreWarnedOf() throws {
        func slide(_ order: [String]) -> LampPresentationSlide {
            let blocks: [String: LampPresentationBlock] = [
                "h1": .init(id: "h1", kind: .subtitle, text: "Matthew", frame: "a"),
                "h2": .init(id: "h2", kind: .subtitle, text: "Luke", frame: "b"),
                "q1": .init(id: "q1", kind: .quotation, text: "Blessed are the poor in spirit", frame: "a"),
                "c1": .init(id: "c1", kind: .citation, text: "Matthew 5:3", frame: "a"),
                "q2": .init(id: "q2", kind: .quotation, text: "Blessed are you who are poor", frame: "b"),
                "c2": .init(id: "c2", kind: .citation, text: "Luke 6:20", frame: "b"),
            ]
            return LampPresentationSlide(layout: .twoColumn, blocks: order.map { blocks[$0]! }, composition: Self.frames("a", "b"))
        }
        let first = Self.said(slide(["h1", "h2", "q1", "c1", "q2", "c2"]))
        #expect(first.map(\.path) == ["slides[0].blocks[2]"])
        #expect(first.first?.message.contains("Put each heading directly before its own passages") == true)
        #expect(Self.said(slide(["h1", "q1", "c1", "h2", "q2", "c2"])).isEmpty)
    }

    /// The advice says what the citation closes, as the layout reads it,
    /// and, for one source meant for passages in two frames, what fixes it
    /// where no reorder can (Codex).
    @Test func theAdviceNamesWhatACitationClosesAndEveryFix() throws {
        let plain = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .quotation, text: "First", frame: "a"),
            .init(kind: .quotation, text: "Second", frame: "b"),
            .init(kind: .citation, text: "Source", frame: "b"),
        ], composition: Self.frames("a", "b"))
        let across = try #require(Self.said(plain).first { $0.path == "slides[0].blocks[2]" })
        #expect(across.message.contains("back to the previous citation."))
        #expect(across.message.contains("repeat the citation in each frame, or put the passages in one frame"))
        #expect(across.message.contains("Name the frame of any block that has none before moving it"))
        let columns = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(kind: .subtitle, text: "Heading", frame: "a"),
            .init(kind: .quotation, text: "First", frame: "a"),
            .init(kind: .quotation, text: "Second", frame: "b"),
            .init(kind: .citation, text: "Source", frame: "b"),
        ], composition: Self.frames("a", "b"))
        let column = try #require(Self.said(columns).first { $0.path == "slides[0].blocks[3]" })
        #expect(column.message.contains("back to the previous citation or the column's heading"))
    }

    /// An arranged image slide's quotations are read as its projection is,
    /// by title and body, so two sharing one citation are said to; and
    /// where each passage's citation stands in the other's frame, the
    /// advice is to move the citation, which no reorder can do (Codex).
    @Test func anArrangedImageSlideAndCrossedCitationsAreReadAsProjected() throws {
        let image = LampPresentationSlide(layout: .image, blocks: [
            .init(kind: .quotation, text: "First", frame: "a"),
            .init(kind: .quotation, text: "Second", frame: "a"),
            .init(kind: .citation, text: "Source", frame: "a"),
        ], composition: Self.frames("a"))
        #expect(image.layoutProjection.layout == .titleAndBody)
        #expect(Self.said(image).contains { $0.path == "slides[0].blocks" && $0.message.contains("share one citation") })
        let crossed = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .quotation, text: "First", frame: "a"),
            .init(kind: .citation, text: "First source", frame: "b"),
            .init(kind: .quotation, text: "Second", frame: "b"),
            .init(kind: .citation, text: "Second source", frame: "a"),
        ], composition: Self.frames("a", "b"))
        let passage = try #require(Self.said(crossed).first { $0.path == "slides[0].blocks[0]" })
        #expect(passage.message.contains("move that citation into this passage's frame"))
    }

    /// A heading's frame holding its column's passages owns them: an
    /// unheaded frame's body stored after it falls under it on a phone and
    /// is warned of; a heading alone in a frame above its passages isn't
    /// (Codex).
    @Test func anUnheadedFramesPassageUnderAnotherFramesHeadingIsWarnedOf() throws {
        let absorbed = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(kind: .subtitle, text: "Luke", frame: "b"),
            .init(kind: .quotation, text: "Blessed are you who are poor", frame: "b"),
            .init(kind: .citation, text: "Luke 6:20", frame: "b"),
            .init(kind: .body, text: "An unheaded column", frame: "a"),
        ], composition: Self.frames("a", "b"))
        #expect(Self.said(absorbed).map(\.path) == ["slides[0].blocks[3]"])
        let headerRow = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(kind: .subtitle, text: "Matthew", frame: "h1"),
            .init(kind: .quotation, text: "Blessed are the poor in spirit", frame: "p1"),
            .init(kind: .citation, text: "Matthew 5:3", frame: "p1"),
            .init(kind: .subtitle, text: "Luke", frame: "h2"),
            .init(kind: .quotation, text: "Blessed are you who are poor", frame: "p2"),
            .init(kind: .citation, text: "Luke 6:20", frame: "p2"),
        ], composition: Self.frames("h1", "p1", "h2", "p2"))
        #expect(Self.said(headerRow).isEmpty)
    }

    /// On two columns with no headings, a citation credits only the prose
    /// block just before it, and the advice says so (Codex).
    @Test func unheadedColumnsAdviceSaysACitationCreditsOneBlock() throws {
        let slide = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(kind: .body, text: "First", frame: "a"),
            .init(kind: .citation, text: "Second's source", frame: "b"),
            .init(kind: .body, text: "Second", frame: "b"),
            .init(kind: .citation, text: "First's source", frame: "a"),
        ], composition: Self.frames("a", "b"))
        let said = Self.said(slide).filter { $0.message.contains("Reorder the blocks") }
        #expect(!said.isEmpty)
        #expect(said.allSatisfy { $0.message.contains("credits only the prose block just before it") })
    }

    /// A plain blank slide pairs no citation, setting them all at its foot,
    /// so its attribution says each stands alone (Codex).
    @Test func aPlainBlankSlidePairsNothing() {
        let slide = LampPresentationSlide(layout: .blank, blocks: [
            .init(id: "q", kind: .quotation, text: "A saying"), .init(id: "c", kind: .citation, text: "Source"),
        ])
        #expect(slide.attribution.citation(of: "q") == nil)
        #expect(slide.attribution.passages(of: "c").isEmpty)
        #expect(slide.attribution.isPassage("q"))
    }

    /// A slide not arranged is read by its layout, as it always was.
    @Test func aSlideNotArrangedIsReadByItsLayout() {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "q", kind: .quotation, text: "A"), .init(id: "c", kind: .citation, text: "S"),
        ])
        #expect(slide.attribution.groups == slide.plan.quoteGroups)
        var columns = slide
        columns.layout = .twoColumn
        #expect(columns.attribution.groups == columns.plan.columnGroups.flatMap(\.groups))
    }
}
