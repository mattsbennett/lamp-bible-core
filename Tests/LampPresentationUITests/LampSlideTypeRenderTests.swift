#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// A slide's own theme (record 0065) and type tokens (record 0066) drawn:
/// the defaults draw exactly what Lamp drew before them, a passage is never
/// set in capitals, a word slide's word is set as spelled, and a frame
/// measures its words as it draws them.
@MainActor
struct LampSlideTypeRenderTests {
    private func pixels(
        _ slide: LampPresentationSlide, theme: LampPresentationTheme = .lampDark,
        reportsFrames: (([LampPresentationFrameFit]) -> Void)? = nil
    ) throws -> [UInt8] {
        let deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), reportsFrames: reportsFrames)
                .frame(width: 1_600, height: 900)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bytesPerRow = image.width * 4
        var pixels = [UInt8](repeating: 0, count: image.height * bytesPerRow)
        let context = try #require(CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    private static func typed(_ type: LampPresentationTypeTokens?) -> LampPresentationTheme {
        var theme = LampPresentationTheme.lampDark
        theme.type = type
        return theme
    }

    /// Every layer of type Lamp has, as plain layouts and frames set it.
    static let layoutSlides: [LampPresentationSlide] = [
        .init(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Saved by Grace"),
            .init(kind: .body, text: "For by grace you have been saved through faith.", emphasis: [.init(text: "grace")]),
            .init(kind: .citation, text: "Ephesians 2:8"),
        ]),
        .init(layout: .scripture, blocks: [
            .init(kind: .scripture, text: "The LORD is my shepherd; I shall not want.", emphasis: [.init(text: "shepherd")]),
            .init(kind: .citation, text: "Psalm 23:1 (ESV)"),
        ]),
        .init(layout: .twoColumn, blocks: [
            .init(kind: .title, text: "Two Accounts"),
            .init(kind: .subtitle, text: "Matthew"),
            .init(kind: .body, text: "Blessed are the poor in spirit"),
            .init(kind: .citation, text: "Matthew 5:3"),
            .init(kind: .subtitle, text: "Luke"),
            .init(kind: .body, text: "Blessed are you who are poor"),
            .init(kind: .citation, text: "Luke 6:20"),
        ]),
        .init(layout: .title, blocks: [
            .init(kind: .title, text: "It is finished", emphasis: [.init(text: "finished")]),
            .init(kind: .subtitle, text: "John 19"),
        ], variant: .statement),
        .init(layout: .title, blocks: [
            .init(kind: .title, text: "ἀγάπη"),
            .init(kind: .subtitle, text: "agapē"),
            .init(kind: .body, text: "love"),
        ], variant: .word),
        .init(layout: .title, blocks: [
            .init(kind: .title, text: "Wisdom"),
            .init(kind: .subtitle, text: "A talk"),
            .init(kind: .scripture, text: "But where shall wisdom be found?"),
            .init(kind: .citation, text: "Job 28:12 (ESV)"),
        ]),
        .init(layout: .blank, blocks: [
            .init(kind: .body, text: "Faith\nHope\nLove", listStyle: .ordered, emphasis: [.init(text: "Love")]),
            .init(kind: .citation, text: "1 Corinthians 13:13"),
        ]),
        .init(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace", frame: "top"),
            .init(kind: .subtitle, text: "Undeserved"),
            .init(kind: .body, text: "By grace you have been saved.", emphasis: [.init(text: "saved")], frame: "low"),
            .init(kind: .citation, text: "Ephesians 2:8"),
            .init(kind: .caption, text: "A note"),
        ], composition: .init(frames: [
            .init(name: "top", x: 0.06, y: 0.08, width: 0.5, height: 0.3),
            .init(name: "low", x: 0.4, y: 0.5, width: 0.5, height: 0.4, align: "trailing"),
        ])),
    ]

    /// No type, an empty one, a slide theme that gives nothing, and the
    /// defaults written out all set every block as today: the same type
    /// for every role, the same setting for every block at every weight and
    /// in every place, the same frame scale, sizes and widest word, and on
    /// a slide's own theme that gives nothing, the deck's own colours.
    ///
    /// Checked as values, not pixels: `ImageRenderer`'s text, on the second
    /// build machine under the full parallel suite, drew differently
    /// between a run's early and late renders of identical input, so a
    /// pixel comparison failed on a different slide each run (2026-11-28).
    /// Once, against c6d9a7b's own drawing, nine slides with no type were
    /// pixel-identical to it here.
    @Test(arguments: layoutSlides.indices)
    func theDefaultsSetEveryBlockAsBefore(index: Int) throws {
        let slide = Self.layoutSlides[index]
        let written = LampPresentationTypeTokens(
            heading: .init(textCase: "none", tracking: 0),
            body: .init(weight: "regular", leading: 0.12),
            citation: .init(weight: "medium", textCase: "none", tracking: 0)
        )
        var framed = written
        framed.heading?.weight = "bold"
        framed.scale = 1.6
        func themed(_ theme: LampPresentationSlideTheme) -> LampPresentationSlide {
            var copy = slide
            copy.theme = theme
            return copy
        }
        let variants: [(String, LampPresentationSlide, LampPresentationTheme)] = [
            ("an empty type", slide, Self.typed(.init())),
            ("empty roles", slide, Self.typed(.init(heading: .init(), body: .init(), citation: .init()))),
            ("an empty slide theme", themed(.init()), .lampDark),
            ("a slide theme of empty type", themed(.init(type: .init())), .lampDark),
            ("the defaults written", slide, Self.typed(written)),
        ] + (slide.composition == nil ? [] : [("a frame's defaults written", {
            // On each frame: a theme's bold heading would also set a
            // statement's heavy one bold.
            var copy = slide
            for index in copy.composition?.frames.indices ?? 0..<0 { copy.composition?.frames[index].type = framed }
            return copy
        }(), Self.typed(written))])

        /// Everything that sets the slide's words, as values: each block at
        /// each weight and place the canvas sets it in, and each framed
        /// block as its frame sets it.
        struct Setting: Equatable {
            var blocks: [LampTypeSetting]
            var framed: [LampTypeSetting]
            var scales: [Double]
            var sizes: [[Double]]
            var widest: [Double]
        }
        func setting(_ slide: LampPresentationSlide, _ theme: LampPresentationTheme) -> Setting {
            let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(theme: theme, aspectRatio: .widescreen))
            // The places the layouts set a block in, and at what weight: a
            // title bold, or heavy as a statement; a word medium; a column's
            // heading bold; a citation medium; any other passage regular.
            let places: [(LampTypeSetting.Role, Font.Weight)] = [
                (.kind, .regular), (.kind, .medium), (.kind, .bold), (.kind, .heavy),
                (.exempt, .medium), (.role(.heading), .bold),
            ]
            let blocks = slide.blocks.flatMap { block -> [LampTypeSetting] in
                places.compactMap { place, weight in
                    let role = LampPresentationTypeRole(block.kind)
                    // A passage or a label is set regular, a citation
                    // medium, a heading at its place's weight.
                    if case .kind = place, role == .body || role == .label, weight != .regular { return nil }
                    if case .kind = place, role == .citation, weight != .medium { return nil }
                    return LampTypeSetting(block, weight: weight, as: place, in: canvas.type)
                }
            }
            let placed = slide.composedPlan?.frames ?? []
            return Setting(
                blocks: blocks,
                framed: placed.flatMap { frame in
                    frame.blocks.map { block in
                        LampTypeSetting(
                            block, weight: LampPresentationSlideCanvas.framedWeight(of: block.kind),
                            as: frame.isWord(block) ? .exempt : .kind,
                            in: LampPresentationSlideCanvas.type(of: frame, theme: canvas.style.theme)
                        )
                    }
                },
                scales: placed.map { LampPresentationSlideCanvas.type(of: $0, theme: canvas.style.theme).scale },
                sizes: placed.map { LampPresentationSlideCanvas.sizes(for: $0, across: 800, theme: canvas.style.theme) },
                widest: placed.map { LampPresentationSlideCanvas.widestWord(of: $0, at: 48, theme: canvas.style.theme) }
            )
        }
        let today = setting(slide, .lampDark)
        for (name, variant, theme) in variants {
            #expect(setting(variant, theme) == today, "\(name)")
        }
        // Nothing given is Lamp's own type, exactly.
        for (variant, theme) in [(slide, Self.typed(.init())), (themed(.init()), LampPresentationTheme.lampDark)] {
            #expect(LampPresentationSlideCanvas(slide: variant, style: .init(theme: theme, aspectRatio: .widescreen)).type == .standard)
        }
        // A slide theme that gives nothing is drawn as none: the deck's own
        // colours, by the same path (`givesNothing`).
        let deck = LampPresentationTheme.lampDark
        #expect(themed(.init()).groundInk(over: deck) == slide.groundInk(over: deck))
        #expect(themed(.init()).readingTheme(over: deck) == deck)
        #expect(themed(.init()).readingPreference == nil)
    }

    /// With no type, every block is set as Lamp set it before type could
    /// be chosen, whatever weight its place gives it: that weight, emphasis
    /// bold, lines 0.12 of the size apart, no case and no spacing. (Checked
    /// once against c6d9a7b's own drawing too, pixel for pixel.)
    @Test func withNoTypeEveryBlockIsSetAsBefore() {
        for kind in LampPresentationBlockKind.allCases {
            for weight in [Font.Weight.regular, .medium, .semibold, .bold, .heavy] {
                for role in [LampTypeSetting.Role.kind, .role(.heading), .exempt] {
                    let setting = LampTypeSetting(.init(kind: kind), weight: weight, as: role, in: .standard)
                    #expect(setting.weight == weight)
                    #expect(setting.emphasis == .bold)
                    #expect(setting.leading == 0.12)
                    #expect(setting.tracking == 0)
                    #expect(setting.textCase == .none)
                }
            }
        }
    }

    /// The settings a block is drawn with under `theme`, on `slide`, in
    /// its place: laid out by its kind, or in its frame.
    private func setting(
        _ block: LampPresentationBlock, on slide: LampPresentationSlide, theme: LampPresentationTheme = .lampDark,
        weight: Font.Weight = .regular, as place: LampTypeSetting.Role = .kind
    ) -> LampTypeSetting {
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(theme: theme, aspectRatio: .widescreen))
        if let frame = slide.composedPlan?.frames.first(where: { $0.blocks.contains { $0.id == block.id } }) {
            return LampTypeSetting(
                block, weight: LampPresentationSlideCanvas.framedWeight(of: block.kind),
                as: frame.isWord(block) ? .exempt : .kind,
                in: LampPresentationSlideCanvas.type(of: frame, theme: canvas.style.theme)
            )
        }
        return LampTypeSetting(block, weight: weight, as: place, in: canvas.type)
    }

    /// How wide the slide's ink runs, in pixels: from the leftmost to the
    /// rightmost pixel unlike Lamp Dark's ground. A heading's case and
    /// spacing widen it by tens of pixels; anti-aliasing that drifts under
    /// load moves it by one at most.
    private func inkWidth(_ pixels: [UInt8], width: Int = 1_600) -> Int {
        var low = Int.max, high = -1
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let distance = abs(Int(pixels[index]) - 0x11) + abs(Int(pixels[index + 1]) - 0x18) + abs(Int(pixels[index + 2]) - 0x27)
            guard distance > 90 else { continue }
            let x = (index / 4) % width
            low = min(low, x)
            high = max(high, x)
        }
        return high < 0 ? 0 : high - low
    }

    /// Every case, on every role, and the passage is set as it was:
    /// uppercase would erase the difference between LORD and Lord. Laid out
    /// and in a frame, by the theme, the slide's theme or the frame; and its
    /// width measured as before.
    @Test func scriptureIsNeverSetInCapitals() throws {
        let everything = LampPresentationTypeTokens(
            heading: .init(textCase: "uppercase", tracking: 0.2),
            body: .init(textCase: "uppercase", tracking: 0.2),
            label: .init(textCase: "uppercase", tracking: 0.2, leading: 0.4),
            citation: .init(textCase: "small-caps", tracking: 0.2)
        )
        for kind in [LampPresentationBlockKind.scripture, .quotation, .body] {
            let passage = LampPresentationBlock(kind: kind, text: "The LORD is my shepherd; I shall not want.", frame: "f")
            var laidOut = LampPresentationSlide(layout: .scripture, blocks: [passage])
            #expect(setting(passage, on: laidOut, theme: Self.typed(everything)) == setting(passage, on: laidOut), "\(kind)")
            laidOut.theme = .init(type: everything)
            #expect(setting(passage, on: laidOut) == setting(passage, on: LampPresentationSlide(layout: .scripture, blocks: [passage])))
            let frame = LampPresentationFrame(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.5, type: everything)
            let framed = LampPresentationSlide(layout: .scripture, blocks: [passage], composition: .init(frames: [frame]))
            var plainFrame = framed
            plainFrame.composition?.frames[0].type = nil
            #expect(setting(passage, on: framed, theme: Self.typed(everything)) == setting(passage, on: plainFrame))
            #expect(setting(passage, on: framed).textCase == .none && setting(passage, on: framed).tracking == 0)
            let placed = try #require(framed.composedPlan?.frames.first)
            let unplaced = try #require(plainFrame.composedPlan?.frames.first)
            #expect(LampPresentationSlideCanvas.widestWord(of: placed, at: 48, theme: Self.typed(everything))
                == LampPresentationSlideCanvas.widestWord(of: unplaced, at: 48, theme: .lampDark))
        }
        // And a heading is: the tokens are drawn where they may be.
        let title = LampPresentationBlock(kind: .title, text: "The Lord")
        let titled = LampPresentationSlide(layout: .titleAndBody, blocks: [title])
        let set = setting(title, on: titled, theme: Self.typed(everything), weight: .bold)
        #expect(set.textCase == .uppercase && set.tracking == 0.2)
    }

    /// A word slide's word is Hebrew or Greek, set as it is spelled: no
    /// heading's case or spacing reaches it. Its place is exempt, which a
    /// value shows; that the layout draws it there, only a drawing can,
    /// so its width is held to a pixel either way.
    @Test func aWordSlidesWordIsSetAsSpelled() throws {
        let word = LampPresentationBlock(kind: .title, text: "ἀγάπη")
        let slide = LampPresentationSlide(layout: .title, blocks: [
            word, .init(kind: .subtitle, text: "agapē"), .init(kind: .body, text: "love"),
        ], variant: .word)
        let heading = LampPresentationTypeTokens(heading: .init(weight: "heavy", textCase: "uppercase", tracking: 0.2))
        #expect(LampPresentationSlideCanvas.wordPlace == .exempt)
        #expect(setting(word, on: slide, theme: Self.typed(heading), weight: .medium, as: LampPresentationSlideCanvas.wordPlace)
            == setting(word, on: slide, weight: .medium, as: LampPresentationSlideCanvas.wordPlace))
        #expect(abs(inkWidth(try pixels(slide, theme: Self.typed(heading))) - inkWidth(try pixels(slide))) <= 1)
        // The same words as a statement are a heading.
        var statement = slide
        statement.variant = .statement
        #expect(setting(word, on: statement, theme: Self.typed(heading), weight: .heavy).textCase == .uppercase)
        #expect(inkWidth(try pixels(statement, theme: Self.typed(heading))) > inkWidth(try pixels(statement)) + 20)
    }

    /// A frame's tracked, uppercase heading is measured as it is drawn: in
    /// a frame as wide as the measure says its word is, it fits at the
    /// frame's own size on one line; a little narrower, and the measure
    /// steps it down before the drawing would break it.
    @Test(arguments: ["uppercase", "small-caps"])
    func aTrackedHeadingIsMeasuredAsItIsDrawn(textCase: String) throws {
        let type = LampPresentationTypeTokens(heading: .init(weight: "semibold", textCase: textCase, tracking: 0.2))
        let block = LampPresentationBlock(kind: .title, text: "Wilderness", frame: "f")
        func frame(width: Double) -> LampPresentationFrame {
            // Room for one line of the title at the frame's size, not two.
            .init(name: "f", x: 0.05, y: 0.1, width: width, height: 0.14, size: 48, type: type)
        }
        let placed = LampPresentationComposedPlan.Placed(frame: frame(width: 0.5), blocks: [block])
        let measured = LampPresentationSlideCanvas.widestWord(of: placed, at: 48, theme: .lampDark)
        // Wider than the untracked word in the deck's own case, or the test
        // would hold of a measure that ignored both.
        let plain = LampPresentationSlideCanvas.widestWord(
            of: .init(frame: .init(name: "f", x: 0, y: 0, width: 0.5, height: 0.14), blocks: [block]), at: 48, theme: .lampDark
        )
        #expect(measured > plain * 1.1)

        func fit(width: Double) throws -> LampPresentationFrameFit? {
            var fits: [LampPresentationFrameFit] = []
            let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [block], composition: .init(frames: [frame(width: width)]))
            _ = try pixels(slide, reportsFrames: { fits = $0 })
            return fits.first
        }
        let exact = try #require(try fit(width: (measured + 1) / 1_600))
        #expect(exact.size == 48 && !exact.overflows)
        let narrow = try #require(try fit(width: (measured - 2) / 1_600))
        #expect(narrow.size < 48 && !narrow.overflows)
    }

    @Test func aFramesTypeOverridesTheThemesAndAnySlides() throws {
        let uppercase = LampPresentationTypeTokens(heading: .init(textCase: "uppercase", tracking: 0.1))
        let title = LampPresentationBlock(kind: .title, text: "Grace", frame: "f")
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [title], composition: .init(frames: [
            .init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.4, type: .init(heading: .init(textCase: "none", tracking: 0))),
        ]))
        var unframed = slide
        unframed.composition?.frames[0].type = nil
        let plain = setting(title, on: unframed)
        // The frame's none and no spacing stand over the theme's and the
        // slide's uppercase.
        #expect(setting(title, on: slide, theme: Self.typed(uppercase)) == plain)
        var themed = slide
        themed.theme = .init(type: uppercase)
        #expect(setting(title, on: themed) == plain)
        let placed = try #require(themed.composedPlan?.frames.first)
        let drawn = LampPresentationSlideCanvas.type(of: placed, theme: themed.drawnTheme(over: .lampDark))
        #expect(drawn.heading.textCase == .none && drawn.heading.tracking == 0)
        #expect(LampPresentationSlideCanvas.widestWord(of: placed, at: 48, theme: themed.drawnTheme(over: .lampDark))
            == LampPresentationSlideCanvas.widestWord(of: try #require(unframed.composedPlan?.frames.first), at: 48, theme: .lampDark))
        // Without the frame's, the theme's is drawn.
        let theirs = setting(title, on: unframed, theme: Self.typed(uppercase))
        #expect(theirs.textCase == .uppercase && theirs.tracking == 0.1)
    }

    /// A subtitle and a caption are labels (record 0104): set in the label's
    /// case and spacing, laid out and in a frame, by the theme, a slide's
    /// theme or the frame; drawn wider for it; and in a frame measured as
    /// drawn, so a frame as wide as the measure says holds a tracked label
    /// on one line at its own size, and a little narrower steps it down.
    @Test(arguments: ["uppercase", "small-caps"])
    func aLabelTakesTheLabelsCaseAndSpacingAndIsMeasuredAsDrawn(textCase: String) throws {
        let label = LampPresentationTypeTokens(label: .init(textCase: textCase, tracking: 0.2))
        for kind in [LampPresentationBlockKind.subtitle, .caption] {
            let block = LampPresentationBlock(kind: kind, text: "Wilderness", frame: "f")
            let laidOut = LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: "Heading"), block])
            let set = setting(block, on: laidOut, theme: Self.typed(label))
            #expect(set.textCase.rawValue == textCase && set.tracking == 0.2, "\(kind)")
            var themed = laidOut
            themed.theme = .init(type: label)
            #expect(setting(block, on: themed) == set, "\(kind)")
            let framed = LampPresentationSlide(layout: .title, blocks: [block], composition: .init(frames: [
                .init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.5, type: label),
            ]))
            #expect(setting(block, on: framed).textCase.rawValue == textCase, "\(kind)")
            #expect(setting(block, on: framed).tracking == 0.2, "\(kind)")
        }
        // Drawn so: a title slide's subtitle runs wider in the label's case
        // and spacing.
        let subtitled = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .title, text: "Hi"), .init(kind: .subtitle, text: "Wilderness wanderings"),
        ])
        #expect(inkWidth(try pixels(subtitled, theme: Self.typed(label))) > inkWidth(try pixels(subtitled)) + 20)

        let block = LampPresentationBlock(kind: .subtitle, text: "Wilderness", frame: "f")
        func frame(width: Double) -> LampPresentationFrame {
            // Room for one line of the label at the frame's size, not two.
            .init(name: "f", x: 0.05, y: 0.1, width: width, height: 0.09, size: 48, type: label)
        }
        let placed = LampPresentationComposedPlan.Placed(frame: frame(width: 0.5), blocks: [block])
        let measured = LampPresentationSlideCanvas.widestWord(of: placed, at: 48, theme: .lampDark)
        let plain = LampPresentationSlideCanvas.widestWord(
            of: .init(frame: .init(name: "f", x: 0, y: 0, width: 0.5, height: 0.09), blocks: [block]), at: 48, theme: .lampDark
        )
        #expect(measured > plain * 1.1)
        func fit(width: Double) throws -> LampPresentationFrameFit? {
            var fits: [LampPresentationFrameFit] = []
            let slide = LampPresentationSlide(layout: .title, blocks: [block], composition: .init(frames: [frame(width: width)]))
            _ = try pixels(slide, reportsFrames: { fits = $0 })
            return fits.first
        }
        let exact = try #require(try fit(width: (measured + 1) / 1_600))
        #expect(exact.size == 48 && !exact.overflows)
        let narrow = try #require(try fit(width: (measured - 2) / 1_600))
        #expect(narrow.size < 48 && !narrow.overflows)
    }

    /// The heading scale sets a frame's title, and no layout's: no block a
    /// layout sets changes, and a frame's title is set and measured larger,
    /// up to 3.5 times its prose (record 0104), which its fit reports and
    /// its drawing shows.
    @Test func theScaleSetsAFramesTitleAndNoLayouts() throws {
        let scaled = Self.typed(.init(scale: 3.5))
        for slide in Self.layoutSlides where slide.composition == nil {
            for block in slide.blocks {
                for weight in [Font.Weight.regular, .medium, .bold, .heavy] {
                    #expect(setting(block, on: slide, theme: scaled, weight: weight) == setting(block, on: slide, weight: weight))
                }
            }
        }
        let block = LampPresentationBlock(kind: .title, text: "Grace", frame: "f")
        let frame = LampPresentationFrame(name: "f", x: 0.1, y: 0.1, width: 0.8, height: 0.8, size: 40)
        let placed = LampPresentationComposedPlan.Placed(frame: frame, blocks: [block])
        #expect(LampPresentationSlideCanvas.type(of: placed, theme: scaled).scale == 3.5)
        #expect(LampPresentationSlideCanvas.type(of: placed, theme: Self.typed(.init(scale: 9))).scale == 3.5)
        #expect(LampPresentationSlideCanvas.roleSize(of: .title, at: 40, scale: 3.5) == 140)
        let wide = LampPresentationSlideCanvas.widestWord(of: placed, at: 40, theme: scaled)
        let standard = LampPresentationSlideCanvas.widestWord(of: placed, at: 40, theme: .lampDark)
        #expect(wide > standard * 1.9)
        // A frame just wide enough for the title at 1.6 times fits it at its
        // own size; at 3.5 times, the same frame steps it down.
        func fit(_ theme: LampPresentationTheme, width: Double) throws -> LampPresentationFrameFit? {
            let snug = LampPresentationFrame(name: "f", x: 0.05, y: 0.1, width: width / 1_600, height: 0.5, size: 40)
            var fits: [LampPresentationFrameFit] = []
            let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [block], composition: .init(frames: [snug]))
            _ = try pixels(slide, theme: theme, reportsFrames: { fits = $0 })
            return fits.first
        }
        #expect(try fit(.lampDark, width: standard + 2)?.size == 40)
        #expect(try #require(try fit(scaled, width: standard + 2)).size < 40)
        // Past the old cap of 2.5: a frame just wide enough for the title at
        // 2.5 times fits it there and steps it down at 3, which is measured
        // as 3, not as 2.5.
        let atOldCap = LampPresentationSlideCanvas.widestWord(of: placed, at: 40, theme: Self.typed(.init(scale: 2.5)))
        #expect(try fit(Self.typed(.init(scale: 2.5)), width: atOldCap + 2)?.size == 40)
        #expect(try #require(try fit(Self.typed(.init(scale: 3)), width: atOldCap + 2)).size < 40)
        // And drawn as 3: in a roomy frame, the title's ink runs wider than
        // at 2.5 by about the ratio of the two.
        let roomy = LampPresentationSlide(layout: .titleAndBody, blocks: [block], composition: .init(frames: [frame]))
        let atThree = inkWidth(try pixels(roomy, theme: Self.typed(.init(scale: 3))))
        let atTwoAndAHalf = inkWidth(try pixels(roomy, theme: Self.typed(.init(scale: 2.5))))
        #expect(Double(atThree) > Double(atTwoAndAHalf) * 1.12, "\(atThree) against \(atTwoAndAHalf)")
    }

    /// How a slide is drawn: what was said of the picture behind it and of
    /// each frame, and the drawing.
    private func drawn(
        _ slide: LampPresentationSlide, picture: URL? = nil
    ) throws -> (pixels: [UInt8], backdrop: LampPresentationBackdrop.Treatment?, frames: [LampPresentationFrameTreatment]) {
        var backdrop: LampPresentationBackdrop.Treatment?
        var frames: [LampPresentationFrameTreatment] = []
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide, style: .init(deck: deck), assetURL: { $0.isBackground ? picture : nil },
                reportsBackdrop: { backdrop = $0 }, reportsFrameTreatments: { frames = $0 }
            )
            .frame(width: 1_600, height: 900)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.height * image.width * 4)
        let context = try #require(CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (pixels, backdrop, frames)
    }

    /// A one-colour picture in a temporary PNG.
    private func solid(_ hex: String) throws -> URL {
        let color = try #require(LampPresentationColor(hex: hex))
        let context = try #require(CGContext(
            data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-type-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// Pixels near white, the words of a dark slide.
    private func light(_ pixels: [UInt8]) -> Int {
        stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 200 && pixels[$0 + 1] > 200 && pixels[$0 + 2] > 200 }.count
    }

    /// A slide whose own words' colour doesn't read, on its own ground, on
    /// the deck's, or over a picture, is drawn in the deck's (record 0065;
    /// Codex, round 1): its words never vanish into its ground.
    @Test func aFaintOverrideNeverHidesTheWords() throws {
        let words: [LampPresentationBlock] = [.init(kind: .title, text: "Grace"), .init(kind: .body, text: "Saved through faith.")]
        let faint = LampPresentationSlideTheme(foregroundColor: "#111827")
        for ground in ["#111827", nil] {
            let slide = LampPresentationSlide(layout: .titleAndBody, blocks: words, backgroundColor: ground, theme: faint)
            #expect(light(try drawn(slide).pixels) > 500, "on \(ground ?? "the deck's ground")")
        }
        let picture = try solid("#141A2A")
        let behind = LampPresentationBlock(kind: .image, assetPath: "Assets/p.png", altText: "Dark", placement: .background)
        var over = LampPresentationSlide(layout: .titleAndBody, blocks: [behind] + words, theme: faint)
        // Over a picture, it is checked as a frame's ink is: the words read,
        // in the deck's colours or the slide's under enough cover.
        let faded = try #require(try drawn(over, picture: picture).backdrop)
        #expect(faded.contrast >= LampPresentationBackdrop.targetContrast)
        // One that reads over the picture is drawn.
        over.theme = .init(foregroundColor: "#FDE68A")
        #expect(try drawn(over, picture: picture).backdrop?.text == "#FDE68A")
    }

    /// The case Codex raised (round 2): Lamp Dark, a white ground of the
    /// slide's own, its words in the deck's ground colour, over a black
    /// photo. Merged, the backdrop chose between two identical colours and
    /// could set dark words on a scrim of that same dark; read from the
    /// deck's palette, the words and their scrim always part.
    @Test func overABlackPhotoAFaintOverrideIsNeverSetOnItsOwnColour() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .image, assetPath: "Assets/p.png", altText: "Night", placement: .background),
            .init(kind: .title, text: "Grace"),
            .init(kind: .body, text: "Saved through faith."),
        ], backgroundColor: "#FFFFFF", theme: .init(foregroundColor: "#111827"))
        let treatment = try #require(try drawn(slide, picture: try solid("#000000")).backdrop)
        #expect(treatment.text != treatment.scrim)
        #expect(treatment.contrast >= LampPresentationBackdrop.targetContrast)
        let ink = try #require(LampPresentationColor(hex: treatment.text))
        let scrim = try #require(LampPresentationColor(hex: treatment.scrim))
        #expect(LampPresentationColor.contrast(ink, scrim) >= LampPresentationBackdrop.targetContrast)
    }

    /// Over a picture, a frame that names no ink takes the slide's own
    /// words' colour where it reads, as on a plain ground; one that names
    /// an ink keeps it; and neither is said to be overruled (Codex, round 3).
    @Test func overAPictureAFrameWithNoInkTakesTheSlidesColour() throws {
        func slide(ink: String?) -> LampPresentationSlide {
            .init(layout: .titleAndBody, blocks: [
                .init(kind: .image, assetPath: "Assets/p.png", altText: "Night", placement: .background),
                .init(kind: .title, text: "Grace", frame: "f"),
            ], composition: .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.4, ink: ink)]),
            theme: .init(foregroundColor: "#FDE68A"))
        }
        let picture = try solid("#101010")
        let plain = try #require(try drawn(slide(ink: nil), picture: picture).frames.first)
        #expect(plain.text == "#FDE68A")
        #expect(!plain.wasOverruled)
        let named = try #require(try drawn(slide(ink: "#FFFFFF"), picture: picture).frames.first)
        #expect(named.text == "#FFFFFF" && !named.wasOverruled)
    }

    /// A backing the frame names is not turned down along with the slide's
    /// colour it only inherited (Codex, round 4): Lamp Dark, a dark-red
    /// slide colour, and a frame asking for a black plate over a white
    /// photo keeps its plate, in the deck's light words, and says the
    /// slide's colour was the one that didn't read.
    @Test func aNamedBackingStandsWhereTheInheritedInkFails() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .image, assetPath: "Assets/p.png", altText: "Snow", placement: .background),
            .init(kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.4, backing: .init(form: "plate", color: "#000000")),
        ]), theme: .init(foregroundColor: "#8B1A1A"))
        let report = try #require(try drawn(slide, picture: try solid("#FFFFFF")).frames.first)
        #expect(report.scrim == "#000000")
        #expect(report.text == LampPresentationTheme.lampDark.foregroundColor)
        #expect(!report.colorOverruled)
        #expect(report.inkOverruled && report.askedInk == nil && report.inheritedInk == "#8B1A1A")
    }

    /// A frame with no ink of its own, or one Lamp turns down, is drawn in
    /// the slide's colour where it reads, and said to be: the drawing and
    /// the report make one choice.
    @Test func aPlainFrameIsDrawnAndReportedInTheSlidesColour() throws {
        func slide(ink: String?) -> LampPresentationSlide {
            .init(
                layout: .titleAndBody, blocks: [.init(kind: .title, text: "Grace", frame: "f")],
                backgroundColor: "#FFFFFF",
                composition: .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.4, ink: ink)]),
                theme: .init(foregroundColor: "#8B1A1A")
            )
        }
        func red(_ pixels: [UInt8]) -> Int {
            stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 110 && pixels[$0 + 1] < 60 && pixels[$0 + 2] < 60 }.count
        }
        // No ink of its own, and one that can't be read on white.
        for ink in [nil, "#FAFAFA"] {
            let drawing = try drawn(slide(ink: ink))
            #expect(drawing.frames.first?.text == "#8B1A1A", "ink \(ink ?? "none")")
            #expect(red(drawing.pixels) > 300, "ink \(ink ?? "none")")
        }
    }

    /// A composed word slide's word is set as it is spelled too, drawn and
    /// measured alike: no heading's case or spacing reaches it. Its setting
    /// and its measure are values; the frame's drawing of it is held to a
    /// pixel of its width.
    @Test func aFramedWordSlidesWordIsSetAsSpelled() throws {
        let word = LampPresentationBlock(kind: .title, text: "ἀγάπη", frame: "f")
        let slide = LampPresentationSlide(layout: .title, blocks: [
            word, .init(kind: .subtitle, text: "agapē"),
        ], variant: .word, composition: .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.5)]))
        let heading = LampPresentationTypeTokens(heading: .init(textCase: "uppercase", tracking: 0.2))
        let placed = try #require(slide.composedPlan?.frames.first)
        #expect(placed.isWord(placed.blocks[0]))
        #expect(setting(word, on: slide, theme: Self.typed(heading)) == setting(word, on: slide))
        #expect(LampPresentationSlideCanvas.widestWord(of: placed, at: 48, theme: Self.typed(heading))
            == LampPresentationSlideCanvas.widestWord(of: placed, at: 48, theme: .lampDark))
        #expect(abs(inkWidth(try pixels(slide, theme: Self.typed(heading))) - inkWidth(try pixels(slide))) <= 1)
        // The same frame on a plain title slide is a heading.
        var titled = slide
        titled.variant = nil
        #expect(setting(word, on: titled, theme: Self.typed(heading)).textCase == .uppercase)
        #expect(inkWidth(try pixels(titled, theme: Self.typed(heading))) > inkWidth(try pixels(titled)) + 20)
    }

    /// The canvas lays the slide's own theme over the deck's once, and
    /// everything it draws sees it: the words in the slide's colour.
    @Test func theCanvasDrawsTheSlidesOwnColours() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace"),
            .init(kind: .body, text: "By grace you have been saved."),
        ])
        func red(_ pixels: [UInt8]) -> Int {
            stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 200 && pixels[$0 + 1] < 60 && pixels[$0 + 2] < 60 }.count
        }
        #expect(red(try pixels(slide)) == 0)
        var themed = slide
        themed.theme = .init(foregroundColor: "#FF2020")
        #expect(red(try pixels(themed)) > 500)
        // On the slide's own ground too, where its colour reads better.
        themed.backgroundColor = "#FFFFFF"
        themed.theme = .init(foregroundColor: "#D00000")
        let onGround = try pixels(themed)
        #expect(stride(from: 0, to: onGround.count, by: 4).filter {
            onGround[$0] > 180 && onGround[$0 + 1] < 40 && onGround[$0 + 2] < 40
        }.count > 500)
    }
}

#endif
