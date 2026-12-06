#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing

@testable import LampCore

/// A picture washed toward its theme's ground (record 0111), and the words
/// over a washed video judged by the bounds of record 0072, amended.
struct LampPresentationWashTests {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private static func grey(_ value: Double) -> LampPresentationColor { .init(red: value, green: value, blue: value) }

    private static func backdrop(_ random: inout Seeded) -> LampPresentationBackdrop {
        func color() -> LampPresentationColor {
            .init(
                red: Double.random(in: 0...1, using: &random),
                green: Double.random(in: 0...1, using: &random),
                blue: Double.random(in: 0...1, using: &random)
            )
        }
        let cells = (0..<(8 * 6)).map { _ -> LampPresentationBackdrop.Cell in
            let a = color()
            let b = color()
            return a.luminance < b.luminance ? .init(darkest: a, lightest: b) : .init(darkest: b, lightest: a)
        }
        return LampPresentationBackdrop(columns: 8, rows: 6, cells: cells)
    }

    /// Two dark grounds and two pale, Lamp's own.
    private static let themes: [LampPresentationTheme] = [.lampDark, .vespers, .parchment, .harbour]

    private static func ground(_ theme: LampPresentationTheme) -> LampPresentationColor {
        LampPresentationColor(hex: theme.backgroundColor)!
    }

    // MARK: - The wash itself

    /// Nothing washed, or an amount outside 0 to 1, is the picture itself.
    @Test func aWashOfNothingIsThePictureItself() {
        var random = Seeded(state: 0x0111)
        var picture = Self.backdrop(&random)
        picture.greyTint = .ramp(dark: Self.grey(0.1), light: Self.grey(0.9))
        let ground = Self.ground(.vespers)
        for amount in [0, -0.2, 1.01, .nan, .infinity] {
            #expect(picture.washed(toward: ground, by: amount) == picture)
        }
        #expect(picture.washed(toward: ground, by: 0).greys(in: .range(0.2...0.6)) == picture.greys(in: .range(0.2...0.6)))
    }

    /// Every cell is mixed toward the ground as a cover mixes, and a tint is
    /// kept beneath.
    @Test func aWashMixesEveryCellAsACoverDoes() {
        var random = Seeded(state: 0x0112)
        var picture = Self.backdrop(&random)
        picture.greyTint = .ramp(dark: Self.grey(0.1), light: Self.grey(0.9))
        let ground = Self.ground(.parchment)
        let washed = picture.washed(toward: ground, by: 0.4)
        #expect(washed.greyTint == picture.greyTint)
        #expect(washed.wash == .init(ground: ground, amount: 0.4))
        // With no samples kept, its corners washed, which bound its two
        // washed (record 0131, amended).
        for (before, after) in zip(picture.cells, washed.cells) {
            #expect(after.darkest == before.floor.under(ground, opacity: 0.4))
            #expect(after.lightest == before.ceiling.under(ground, opacity: 0.4))
            for tone in [before.darkest, before.lightest].map({ $0.under(ground, opacity: 0.4) }) {
                #expect(after.darkest.luminance <= tone.luminance && tone.luminance <= after.lightest.luminance)
            }
        }
        // Without a range, every grey is the grey in its tint, washed.
        #expect(washed.greys(in: .any) == picture.greys(in: .any).map {
            .init(darkest: $0.darkest.under(ground, opacity: 0.4), lightest: $0.lightest.under(ground, opacity: 0.4))
        })
    }

    // MARK: - A range under a wash

    /// Channel values dense in sRGB's toe, where a channel's washed
    /// luminance is convex: 8-bit 0 to 14, and sixteenths.
    private static let lattice: [Double] = Array(Set((0...24).map { Double($0) / 255 } + (0...16).map { Double($0) / 16 })).sorted()

    /// Every colour whose luminance a range holds washes to a luminance its
    /// washed cells hold, on dark and pale grounds and a saturated one, at
    /// the toe and away from it (within a millionth, the residue of sRGB's
    /// piecewise join).
    @Test func everyColourOfARangeWashesInsideItsCells() {
        let grounds = ["#241318", "#111827", "#F4EBD8", "#E9EEF2", "#FFFFFF", "#F2F2FF", "#800000"]
            .compactMap(LampPresentationColor.init(hex:))
        let colours = Self.lattice.flatMap { red in
            Self.lattice.flatMap { green in Self.lattice.map { blue in LampPresentationColor(red: red, green: green, blue: blue) } }
        }
        let luminances = colours.map(\.luminance)
        // The first step and near it, for the top's toe (Codex, round 1).
        let ranges: [ClosedRange<Double>] = [0...0.05, 0...(1.0 / 18), 0...0.362, 0.2...0.6, 0.5...0.9, 0.7...1, 0...1]
        let plain = LampPresentationBackdrop.uniform(Self.grey(0.5))
        var checked = 0
        var outside: [String] = []
        for ground in grounds {
            for amount in [0.01, 0.02, 0.03, 0.05, 0.1, 0.3, 0.6, 0.9] {
                let washed = plain.washed(toward: ground, by: amount)
                let washedLuminances = colours.map { $0.under(ground, opacity: amount).luminance }
                for range in ranges {
                    let cells = washed.greys(in: .range(range)).flatMap { [$0.darkest.luminance, $0.lightest.luminance] }
                    let least = cells.min()!, most = cells.max()!
                    // The greys the range was snapped to, as `greys(in:)` snaps.
                    let low = Self.grey((range.lowerBound * 18 + 1e-9).rounded(.down) / 18).luminance
                    let high = Self.grey((range.upperBound * 18 - 1e-9).rounded(.up) / 18).luminance
                    for index in colours.indices where luminances[index] >= low && luminances[index] <= high {
                        checked += 1
                        if washedLuminances[index] < least - 1e-6 || washedLuminances[index] > most + 1e-6 {
                            outside.append("\(colours[index]) toward \(ground) at \(amount) in \(range)")
                        }
                    }
                }
            }
        }
        #expect(checked > 100_000)
        #expect(outside.isEmpty, "\(outside.count) outside, first \(outside.prefix(3))")
    }

    /// Codex's near-black colour, just under the first step, washes past
    /// that step's grey washed under a 3% white wash: the top is taken at
    /// the line from black, not the grey washed (round 1 on item 5).
    @Test func aNearBlackColourStaysUnderTheFirstStepsTop() {
        let colour = LampPresentationColor(hex: "#001112")!
        #expect(LampPresentationVideoRange.grey(ofLuminance: colour.luminance) < 1.0 / 18)
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        let washed = LampPresentationBackdrop.uniform(Self.grey(0.5)).washed(toward: white, by: 0.03)
        let top = washed.greys(in: .range(0...(1.0 / 18))).map(\.lightest.luminance).max()!
        #expect(colour.under(white, opacity: 0.03).luminance <= top)
        #expect(Self.grey(1.0 / 18).under(white, opacity: 0.03).luminance < colour.under(white, opacity: 0.03).luminance)
    }

    /// A cell's extremes are chosen again from its samples washed: under a
    /// 30% white wash pure blue falls below a 25% grey that was darker, and
    /// black words read 3.8:1 on it, not the 4.8:1 the grey washed gives
    /// (Codex, round 1 on item 5). Without samples, the two kept are washed.
    @Test func aWashChoosesACellsExtremesAgainFromItsSamples() {
        let grey = LampPresentationColor(red: 64.0 / 255, green: 64.0 / 255, blue: 64.0 / 255)
        let blue = LampPresentationColor(red: 0, green: 0, blue: 1)
        #expect(grey.luminance < blue.luminance)
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        // Sampled as the sampler keeps a cell: the grey darkest, white
        // lightest, the blue between them and so not kept.
        var picture = LampPresentationBackdrop(columns: 1, rows: 1, cells: [.init(darkest: grey, lightest: white)])
        let black = LampPresentationColor(red: 0, green: 0, blue: 0)
        let unsampled = picture.washed(toward: white, by: 0.3)
        #expect(unsampled.cells[0].darkest == grey.under(white, opacity: 0.3))
        picture.samples = .init(perCell: 3, rgb: [64, 64, 64, 0, 0, 255, 255, 255, 255])
        let washed = picture.washed(toward: white, by: 0.3)
        #expect(washed.cells[0].darkest == blue.under(white, opacity: 0.3))
        #expect(washed.cells[0].lightest == white)
        let read = LampPresentationBackdrop.contrast(of: black, over: washed.cells, scrim: white, opacity: 0)
        let misread = LampPresentationBackdrop.contrast(of: black, over: unsampled.cells, scrim: white, opacity: 0)
        #expect(abs(read - 3.8) < 0.1 && abs(misread - 4.83) < 0.05, "\(read) \(misread)")
        // Unwashed, the samples change nothing.
        #expect(picture.washed(toward: white, by: 0) == picture)
    }

    /// The least wash at which `theme`'s own ink reads over `tones` with no
    /// cover, in hundredths; nil where none does.
    private static func leastWash(_ theme: LampPresentationTheme, _ tones: LampPresentationMovingTones) -> Double? {
        let plain = LampPresentationBackdrop.uniform(grey(0.5))
        let ink = LampPresentationColor(hex: theme.foregroundColor)!
        return (0...100).map { Double($0) / 100 }.first { amount in
            reads(theme, plain.washed(toward: ground(theme), by: amount).greys(in: tones), ink)
        }
    }

    private static func reads(_ theme: LampPresentationTheme, _ cells: [LampPresentationBackdrop.Cell], _ ink: LampPresentationColor) -> Bool {
        LampPresentationBackdrop.contrast(of: ink, over: cells, scrim: ground(theme), opacity: 0)
            >= LampPresentationBackdrop.targetContrast
    }

    /// Every range in twentieths.
    private static let twentieths: [ClosedRange<Double>] = (0...20).flatMap { low in
        (low...20).map { high in Double(low) / 20...Double(high) / 20 }
    }

    /// A range's words, once they read under a wash, read under every
    /// greater one: no pass turns to a fail as the wash rises a hundredth
    /// at a time, on four themes, for every range in twentieths. Shown for
    /// these, not proved (record 0111).
    @Test func moreWashNeverTurnsARangesPassToAFail() {
        let plain = LampPresentationBackdrop.uniform(Self.grey(0.5))
        for theme in Self.themes {
            let ink = LampPresentationColor(hex: theme.foregroundColor)!
            for range in Self.twentieths {
                var passed = false
                for step in 0...100 {
                    let amount = Double(step) / 100
                    let reads = Self.reads(theme, plain.washed(toward: Self.ground(theme), by: amount).greys(in: .range(range)), ink)
                    #expect(!passed || reads, "\(theme.id) \(range) fails at \(amount) after passing")
                    passed = passed || reads
                }
            }
        }
    }

    /// A narrower range never asks more wash than a wider, and none asks
    /// more than no range at all (record 0072's rule, under a wash).
    @Test func aNarrowerRangeNeverAsksMoreWash() {
        for theme in Self.themes {
            let anyGrey = Self.leastWash(theme, .any)
            let least = Dictionary(uniqueKeysWithValues: Self.twentieths.map { ($0, Self.leastWash(theme, .range($0))) })
            func asks(_ wash: Double?) -> Double { wash ?? 2 }
            for (wide, wideWash) in least {
                #expect(asks(wideWash) <= asks(anyGrey), "\(theme.id) \(wide)")
                for (narrow, narrowWash) in least where wide.contains(narrow.lowerBound) && wide.contains(narrow.upperBound) {
                    #expect(asks(narrowWash) <= asks(wideWash), "\(theme.id) \(narrow) inside \(wide)")
                }
            }
        }
        // The golden deck's theme: every grey asks 0.63, and so does the
        // whole range; a top of 0.5 asks 0.20.
        #expect(Self.leastWash(.vespers, .any) == 0.63)
        #expect(Self.leastWash(.vespers, .range(0...1)) == 0.63)
        #expect(Self.leastWash(.vespers, .range(0...0.5)) == 0.2)
    }

    /// More wash never raises what the theme's own ink needs, over a
    /// still's cells or a video's greys by its range, in a dark theme or a
    /// pale one.
    @Test func moreWashNeverRaisesTheInksNeed() {
        var random = Seeded(state: 0x0113)
        for _ in 0..<120 {
            let picture = Self.backdrop(&random)
            let theme = Self.themes[Int.random(in: 0..<Self.themes.count, using: &random)]
            let ink = LampPresentationColor(hex: theme.foregroundColor)!
            let ground = Self.ground(theme)
            let region = CGRect(
                x: Double.random(in: 0...0.6, using: &random), y: Double.random(in: 0...0.6, using: &random),
                width: 0.3, height: 0.2
            )
            let ends = [Double.random(in: 0...1, using: &random), Double.random(in: 0...1, using: &random)].sorted()
            let tones: LampPresentationMovingTones = Bool.random(using: &random) ? .range(ends[0]...ends[1]) : .any
            var last = Double.infinity
            for step in 0...20 {
                let washed = picture.washed(toward: ground, by: Double(step) / 20)
                let need = max(
                    LampPresentationBackdrop.leastScrim(for: ink, over: washed.cells(under: [region]), scrim: ground),
                    washed.movingNeed(for: ink, scrim: ground, tones: tones, forced: false)
                )
                #expect(need <= last, "\(theme.id) \(tones) at \(Double(step) / 20)")
                last = need
            }
        }
    }

    /// A survey of a washed video says the greys its range washes to.
    @Test func aSurveyOfAWashedVideoSaysItsWashedRange() throws {
        let washed = LampPresentationBackdrop.uniform(Self.grey(0.1)).washed(toward: Self.ground(.parchment), by: 0.3)
        let survey = washed.survey(theme: .parchment, tones: .range(0.1...0.4))
        let moving = try #require(survey.inks.first?.moving)
        let range = try #require(moving.washedGreys)
        #expect(range == washed.washedRange(of: .range(0.1...0.4)))
        // Toward a pale ground, darker and lighter than the range's own.
        #expect(range.lowerBound > 0.1 - 1.0 / 18 && range.upperBound > 0.4)
        #expect(LampPresentationBackdrop.uniform(Self.grey(0.1)).survey(theme: .parchment, tones: .range(0.1...0.4))
            .inks.first?.moving?.washedGreys == nil)
    }
}

/// A frame judged once, in core (record 0111): its treatment, and whether
/// it is uncovered in its own ink.
struct LampPresentationFrameJudgementTests {
    private static let dark = LampPresentationBackdrop.uniform(.init(red: 0x10 / 255, green: 0x10 / 255, blue: 0x10 / 255))

    private static func ask(own: String?, asked: String?) -> LampPresentationFrameAsk {
        .init(
            name: "f", regions: [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.3)], moments: 1, tones: nil,
            asked: .init(ink: asked), own: .init(ink: own), laidOut: false
        )
    }

    /// A frame naming no ink, over a slide colour that doesn't read, is
    /// drawn in the deck's foreground: its own, though the slide's colour
    /// was turned down (Codex, round 2 on item 5).
    @Test func theDecksForegroundIsAFramesOwnWhereItNamesNone() {
        let judged = Self.dark.judge(Self.ask(own: nil, asked: "#7A7A7A"), theme: .lampDark)
        #expect(judged.treatment.text == LampPresentationTheme.lampDark.foregroundColor)
        #expect(judged.inheritedInk == "#7A7A7A" && judged.inkOverruled)
        #expect(judged.treatment.drawnOpacity == 0 && judged.uncovered)
    }

    /// An ink the frame names must be the one drawn, uncovered: black named
    /// over a dark picture is kept only under a pale cover, and the
    /// foreground drawn in its place wouldn't be its own.
    @Test func aNamedInkTurnedDownIsNotTheFramesOwn() {
        let refused = Self.dark.judge(Self.ask(own: "#000000", asked: "#000000"), theme: .lampDark)
        #expect(!refused.uncovered)
        #expect(refused.treatment.drawnOpacity > 0 || refused.treatment.text != "#000000")
        let kept = Self.dark.judge(Self.ask(own: "#F9FAFB", asked: "#F9FAFB"), theme: .lampDark)
        #expect(kept.uncovered)
    }

    /// Covered is never uncovered, whatever the ink; and a shade, a plate or
    /// a floor is no frame a wash can clear.
    @Test func aCoverIsNotUncovered() {
        let white = LampPresentationBackdrop.uniform(.init(red: 1, green: 1, blue: 1))
        var ask = Self.ask(own: "#F9FAFB", asked: "#F9FAFB")
        #expect(!white.judge(ask, theme: .lampDark).uncovered)
        #expect(ask.washable)
        ask.own?.form = .shade
        #expect(!ask.washable)
        ask.own = .init(floor: 0.3)
        #expect(!ask.washable)
    }
}

extension LampPresentationFrameJudgementTests {
    /// A cell read without its samples is washed by its corners, which
    /// bound its two however a wash reorders them: a pale wash puts pure
    /// blue below a 25% grey (Codex, round 3), and the corners washed lie
    /// below and above both (record 0131; Codex, round 3 on item 8).
    @Test func anUnsampledCellWashedIsBoundedByItsCorners() {
        let grey = LampPresentationColor(red: 64.0 / 255, green: 64.0 / 255, blue: 64.0 / 255)
        let blue = LampPresentationColor(red: 0, green: 0, blue: 1)
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        let washed = LampPresentationBackdrop(columns: 1, rows: 1, cells: [.init(darkest: grey, lightest: blue)])
            .washed(toward: white, by: 0.3)
        let cell = washed.cells[0]
        #expect(cell.darkest == LampPresentationColor(red: 0, green: 0, blue: 64.0 / 255).under(white, opacity: 0.3))
        #expect(cell.lightest == LampPresentationColor(red: 64.0 / 255, green: 64.0 / 255, blue: 1).under(white, opacity: 0.3))
        let blueWashed = blue.under(white, opacity: 0.3), greyWashed = grey.under(white, opacity: 0.3)
        #expect(blueWashed.luminance < greyWashed.luminance)
        for tone in [blueWashed, greyWashed] {
            #expect(cell.darkest.luminance <= tone.luminance && tone.luminance <= cell.lightest.luminance)
        }
    }

    /// The scan washes only the cells under the words, and finds what
    /// washing every cell finds; with nothing a wash could clear, every
    /// hundredth, unjudged.
    @Test func theScanWashesOnlyWhereTheWordsFall() {
        var state: UInt64 = 0x0111
        func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 40) / Double(1 << 24)
        }
        for theme in [LampPresentationTheme.lampDark, .parchment, .vespers] {
            for _ in 0..<6 {
                let cells = (0..<(16 * 9)).map { _ -> LampPresentationBackdrop.Cell in
                    let grey = next()
                    let colour = LampPresentationColor(red: grey, green: next() * grey, blue: grey)
                    return .init(darkest: colour, lightest: colour)
                }
                let reading = LampPresentationWashReading(
                    picture: .init(columns: 16, rows: 9, cells: cells), ground: LampPresentationColor(hex: theme.backgroundColor)!,
                    washesCells: true, washesGreys: true
                )
                let asks = (0..<2).map { index in
                    LampPresentationFrameAsk(
                        name: "\(index)", regions: [CGRect(x: next() * 0.6, y: next() * 0.6, width: 0.3, height: 0.2)], moments: 1,
                        tones: nil, asked: .init(), own: .init(), laidOut: false
                    )
                }
                let everyCell = (0...100).filter { hundredths in
                    let washed = reading.backdrop(washed: Double(hundredths) / 100)
                    return asks.allSatisfy { washed.judge($0, theme: theme).uncovered }
                }
                #expect(reading.passingWashes(asks, theme: theme) == everyCell)
            }
        }
        let none = LampPresentationWashReading(picture: .uniform(.init(red: 1, green: 1, blue: 1)), ground: .init(red: 0, green: 0, blue: 0),
                                               washesCells: true, washesGreys: true)
        #expect(none.passingWashes([], theme: .lampDark) == Array(0...100))
    }
}

/// The block's `wash` key (record 0111): read leniently, only on the
/// picture behind the slide, warned of where Lamp can't use it, written
/// only where given, and sent to a remote with the slide.
struct LampPresentationWashKeyTests {
    private static func behind(wash: Double?) -> LampPresentationBlock {
        .init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background, wash: wash)
    }

    @Test func aWashIsDrawnOnlyOnThePictureBehindAndOnlyFromZeroToOne() {
        #expect(Self.behind(wash: 0.4).drawnWash == 0.4)
        #expect(Self.behind(wash: 1).drawnWash == 1)
        for unused in [0, -0.1, 1.5, .nan, .infinity] { #expect(Self.behind(wash: unused).drawnWash == nil) }
        #expect(Self.behind(wash: nil).drawnWash == nil)
        var beside = Self.behind(wash: 0.4)
        beside.placement = nil
        #expect(beside.drawnWash == nil)
        #expect(LampPresentationBlock(kind: .title, text: "T", placement: .background, wash: 0.4).drawnWash == nil)
    }

    /// A true or a word is no wash, remembered as unreadable; a number
    /// reads.
    @Test func aWashThatIsNotANumberIsNone() throws {
        func read(_ value: String) throws -> LampPresentationBlock {
            try JSONDecoder().decode(
                LampPresentationBlock.self,
                from: Data(#"{"id":"bg","kind":"image","text":"","placement":"background","wash":\#(value)}"#.utf8)
            )
        }
        for value in ["true", "false", #""dark""#, "[0.4]"] {
            let block = try read(value)
            #expect(block.wash == nil && block.$wash.isUnreadable, "\(value)")
        }
        #expect(try read("0.3").wash == 0.3)
        #expect(try read("1").wash == 1)
        #expect(try read("null").$wash.isUnreadable == false)
    }

    /// A block without a wash is written byte for byte as before the key.
    @Test func aBlockWithoutAWashIsWrittenAsBefore() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let before = #"{"altText":"B","assetPath":"Assets/b.jpg","id":"bg","kind":"image","placement":"background","text":""}"#
        #expect(String(decoding: try encoder.encode(Self.behind(wash: nil)), as: UTF8.self) == before)
        let read = try JSONDecoder().decode(LampPresentationBlock.self, from: Data(before.utf8))
        #expect(String(decoding: try encoder.encode(read), as: UTF8.self) == before)
        #expect(String(decoding: try encoder.encode(Self.behind(wash: 0.25)), as: UTF8.self)
            == #"{"altText":"B","assetPath":"Assets/b.jpg","id":"bg","kind":"image","placement":"background","text":"","wash":0.25}"#)
    }

    @Test func theValidatorWarnsOfAWashLampCantUse() throws {
        func said(_ block: LampPresentationBlock) -> [LampPresentationDeckIssue] {
            LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [
                .init(layout: .title, blocks: [.init(kind: .title, text: "T"), block]),
            ])).filter { $0.path == "slides[0].blocks[1].wash" }
        }
        #expect(said(Self.behind(wash: 0.4)).isEmpty)
        #expect(said(Self.behind(wash: 0)).isEmpty)
        #expect(said(Self.behind(wash: 1)).isEmpty)
        let far = said(Self.behind(wash: 1.5))
        #expect(far.map(\.message) == [
            "A wash runs from 0, none, to 1, the theme's ground alone; this one doesn't, so the picture is drawn unwashed.",
        ])
        #expect(said(Self.behind(wash: -0.2)).map(\.message) == far.map(\.message))
        var beside = Self.behind(wash: 0.4)
        beside.placement = nil
        #expect(said(beside).map(\.message) == [
            "Only the picture behind the slide is washed, and this block isn't one, so its wash is unused. Remove it.",
        ])
        let unreadable = try JSONDecoder().decode(
            LampPresentationBlock.self,
            from: Data(#"{"id":"bg","kind":"image","text":"","assetPath":"Assets/b.jpg","altText":"B","placement":"background","wash":true}"#.utf8)
        )
        #expect(said(unreadable).map(\.message) == ["A wash is a number from 0 to 1; this one isn't, so the picture is drawn unwashed."])
        #expect([far, said(beside), said(unreadable)].joined().allSatisfy { $0.severity == .warning })
    }

    /// A remote is sent the wash with the picture, through an arranged
    /// slide's layout projection and a comparison's.
    @Test func aRemoteIsSentTheWash() throws {
        let composed = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .title, text: "Grace", frame: "top"),
            Self.behind(wash: 0.4),
        ], composition: .init(frames: [.init(name: "top", x: 0.1, y: 0.1, width: 0.6, height: 0.3)]))
        let sent = LampPresentationRemoteState.sent(composed, at: 0)
        #expect(sent.composed?.blocks.first { $0.id == "bg" }?.wash == 0.4)
        #expect(sent.slide?.composition == nil)
        #expect(sent.slide?.blocks.first { $0.id == "bg" }?.wash == 0.4)
        let comparison = LampPresentationSlide(layout: .twoColumn, blocks: [
            .init(id: "k", kind: .scripture, text: "For God so loved the world, that he gave his only begotten Son"),
            .init(id: "e", kind: .scripture, text: "For God so loved the world, that he gave his only Son"),
            Self.behind(wash: 0.4),
        ], variant: .comparison)
        let compared = try #require(LampPresentationRemoteState.sent(comparison, at: 0).slide)
        #expect(compared.blocks.first { $0.id == "k" }?.emphasis != nil)
        #expect(compared.blocks.first { $0.id == "bg" }?.wash == 0.4)
    }
}
