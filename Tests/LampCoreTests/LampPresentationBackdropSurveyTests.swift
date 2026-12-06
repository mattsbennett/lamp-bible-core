#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import LampCore

/// A picture surveyed for words (record 0078): a bound on what any words
/// in either ink need, cell by cell, and where they need none.
struct LampPresentationBackdropSurveyTests {
    private static let theme = LampPresentationTheme.lampDark

    /// A widescreen backdrop of the sampler's own size, 160 by 90, coloured
    /// cell by cell.
    private static func backdrop(_ colour: (Int, Int) -> LampPresentationColor) -> LampPresentationBackdrop {
        var cells: [LampPresentationBackdrop.Cell] = []
        for row in 0..<90 {
            for column in 0..<160 {
                let c = colour(column, row)
                cells.append(.init(darkest: c, lightest: c))
            }
        }
        return LampPresentationBackdrop(columns: 160, rows: 90, cells: cells)
    }

    private static func grey(_ value: Double) -> LampPresentationColor { .init(red: value, green: value, blue: value) }

    /// Black on the left, white on the right, with specks: one sampler cell
    /// of white on the black and of black on the white, and a band of mid
    /// grey along the foot.
    private static let half = backdrop { column, row in
        if row >= 80 { return grey(0.5) }
        if column == 30 && row == 40 { return grey(1) }
        if column == 120 && row == 20 { return grey(0) }
        return column < 80 ? grey(0) : grey(1)
    }

    @Test func theGridIsTenSamplerCellsACell() {
        let survey = Self.half.survey(theme: Self.theme)
        #expect(survey.columns == 16 && survey.rows == 9)
        #expect(survey.inks.map(\.ink) == [Self.theme.foregroundColor, Self.theme.backgroundColor])
        #expect(survey.inks.allSatisfy { $0.cover.count == 16 * 9 })
        let standard = LampPresentationBackdrop(
            columns: 120, rows: 90, cells: Array(repeating: .init(darkest: Self.grey(0), lightest: Self.grey(0)), count: 120 * 90)
        )
        #expect(standard.survey(theme: Self.theme).columns == 12)
    }

    /// Clear is clear for any words inside, and words anywhere need no more
    /// than the cells they touch carry.
    @Test func theSurveyBoundsWhatAnyWordsNeed() throws {
        let survey = Self.half.survey(theme: Self.theme)
        let light = try #require(survey.inks.first), dark = try #require(survey.inks.last)
        // Light words are clear on the black, but for the cell with a
        // speck of white: one sampler cell, which the treatment's 95% would
        // forgive, is not forgiven here.
        #expect(!light.clear.isEmpty && !dark.clear.isEmpty)
        #expect(light.cover[4 * 16 + 3] > 0, "the speck's cell")
        #expect(dark.cover[2 * 16 + 12] > 0, "the speck's cell")
        var state: UInt64 = 7
        func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        for ink in survey.inks {
            let pair = try #require(LampPresentationBackdrop.inkPairs(in: Self.theme).first { $0.inkHex == ink.ink })
            for clear in ink.clear {
                for _ in 0..<40 {
                    let width = clear.width * (0.05 + 0.95 * next()), height = clear.height * (0.05 + 0.95 * next())
                    let rect = CGRect(x: clear.minX + (clear.width - width) * next(), y: clear.minY + (clear.height - height) * next(),
                                      width: width, height: height)
                    let need = LampPresentationBackdrop.leastScrim(for: pair.ink, over: Self.half.cells(under: [rect]), scrim: pair.scrim)
                    #expect(need == 0, "\(ink.ink) at \(rect)")
                }
            }
            for _ in 0..<200 {
                let width = 0.02 + 0.5 * next(), height = 0.02 + 0.5 * next()
                let rect = CGRect(x: (1 - width) * next(), y: (1 - height) * next(), width: width, height: height)
                let need = LampPresentationBackdrop.leastScrim(for: pair.ink, over: Self.half.cells(under: [rect]), scrim: pair.scrim)
                #expect(need <= survey.cover(of: ink, under: rect), "\(ink.ink) at \(rect)")
            }
        }
        // A frame of words inside a clear rect draws no cover at all.
        let rect = try #require(light.clear.first).insetBy(dx: 0.01, dy: 0.01)
        let treatment = Self.half.treatment(for: [rect], theme: Self.theme)
        #expect(treatment.text == Self.theme.foregroundColor && treatment.drawnOpacity == 0)
    }

    @Test func aMidGreyPictureHasNothingClear() {
        let survey = Self.backdrop { _, _ in Self.grey(0.48) }.survey(theme: Self.theme)
        for ink in survey.inks {
            #expect(ink.clear.isEmpty, "\(ink.ink)")
            #expect(ink.cover.allSatisfy { $0 > 0 }, "\(ink.ink)")
        }
    }

    /// A video with nothing known of it carries the cover every grey needs
    /// in every cell; a narrower range never raises one.
    @Test func aVideosTonesSetAFloorAndANarrowerRangeNeverRaisesIt() throws {
        let still = Self.half.survey(theme: Self.theme)
        let any = Self.half.survey(theme: Self.theme, tones: .any)
        for (index, ink) in any.inks.enumerated() {
            let pair = LampPresentationBackdrop.inkPairs(in: Self.theme)[index]
            let everyGrey = LampPresentationBackdrop.leastScrim(for: pair.ink, over: Self.half.greys(in: .any), scrim: pair.scrim)
            #expect(everyGrey > 0)
            #expect(ink.clear.isEmpty)
            for (cell, cover) in ink.cover.enumerated() {
                #expect(cover == max(everyGrey, still.inks[index].cover[cell]), "\(ink.ink) cell \(cell)")
            }
        }
        let ranges: [ClosedRange<Double>] = [0...1, 0...0.6, 0.1...0.5, 0.2...0.3, 0...0.2]
        for (wide, narrow) in zip(ranges, ranges.dropFirst()) where wide.contains(narrow.lowerBound) && wide.contains(narrow.upperBound) {
            let wider = Self.half.survey(theme: Self.theme, tones: .range(wide))
            let narrower = Self.half.survey(theme: Self.theme, tones: .range(narrow))
            for index in wider.inks.indices {
                #expect(zip(narrower.inks[index].cover, wider.inks[index].cover).allSatisfy { $0 <= $1 }, "\(narrow) in \(wide)")
            }
        }
        // A dark loop's range leaves light words clear on its dark half.
        #expect(!Self.half.survey(theme: Self.theme, tones: .range(0...0.2)).inks[0].clear.isEmpty)
    }

    /// Each cell takes the worst of the parts of the picture under it at
    /// every moment.
    @Test func eachCellTakesItsWorstMoment() {
        let still = Self.half.survey(theme: Self.theme)
        // A second moment that reads every cell where the picture is white.
        let moved = Self.half.survey(theme: Self.theme, moments: { [$0, CGRect(x: 0.6, y: 0.1, width: 0.05, height: 0.05)] })
        #expect(moved.inks[0].cover.allSatisfy { $0 > 0 })
        #expect(zip(moved.inks[1].cover, still.inks[1].cover).allSatisfy { $0 >= $1 })
    }

    /// The two pairs, in the order `treatment` breaks a tie by: the theme's
    /// own foreground first.
    @Test func theInkPairsAreTheThemesGroundsForegroundFirst() {
        let pairs = LampPresentationBackdrop.inkPairs(in: Self.theme)
        #expect(pairs.map(\.inkHex) == [Self.theme.foregroundColor, Self.theme.backgroundColor])
        #expect(pairs.map(\.scrimHex) == [Self.theme.backgroundColor, Self.theme.foregroundColor])
        let region = [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)]
        // Over black the theme's foreground on its ground; over white the
        // reverse, each named as the theme writes it.
        let overBlack = LampPresentationBackdrop.uniform(Self.grey(0)).treatment(for: region, theme: Self.theme)
        #expect(overBlack.text == Self.theme.foregroundColor && overBlack.scrim == Self.theme.backgroundColor)
        let overWhite = LampPresentationBackdrop.uniform(Self.grey(1)).treatment(for: region, theme: Self.theme)
        #expect(overWhite.text == Self.theme.backgroundColor && overWhite.scrim == Self.theme.foregroundColor)
        // Over a grey white and black both read on uncovered, and about
        // equally: the theme's own foreground wins the tie.
        var stark = Self.theme
        stark.foregroundColor = "#FFFFFF"
        stark.backgroundColor = "#000000"
        let even = LampPresentationBackdrop.uniform(Self.grey(0.461)).treatment(for: region, theme: stark)
        #expect(even.scrimOpacity == 0 && even.text == "#FFFFFF", "\(even)")
    }

    /// A range holds only with nothing laid over the picture: where the
    /// poster needs cover, the video under it is judged against every grey,
    /// and the survey's cover is at least what `treatment` lays.
    @Test func whereThePosterNeedsCoverTheVideoIsJudgedAgainstEveryGrey() throws {
        // A #999999 poster, and a dark loop.
        let poster = Self.backdrop { _, _ in Self.grey(0x99 / 255.0) }
        let dark = LampPresentationMovingTones.range(0...0.2)
        let survey = poster.survey(theme: Self.theme, tones: dark)
        let light = try #require(survey.inks.first)
        let pair = LampPresentationBackdrop.inkPairs(in: Self.theme)[0]
        let everyGrey = LampPresentationBackdrop.leastScrim(for: pair.ink, over: poster.greys(in: .any), scrim: pair.scrim)
        let own = LampPresentationBackdrop.leastScrim(for: pair.ink, over: [poster.cells[0]], scrim: pair.scrim)
        #expect(own > 0 && everyGrey > own)
        #expect(light.cover.allSatisfy { $0 == everyGrey })
        let rect = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.3)
        let laid = poster.treatment(for: [rect], theme: Self.theme, tones: dark, preferred: .init(ink: Self.theme.foregroundColor))
        #expect(laid.text == Self.theme.foregroundColor)
        #expect(laid.scrimOpacity > own)
        #expect(laid.scrimOpacity <= survey.cover(of: light, under: rect), "\(laid.scrimOpacity) against \(survey.cover(of: light, under: rect))")
        #expect(light.moving == .init(greys: .range(0...0.2), tinted: false, everyGreyCells: 16 * 9))
    }

    /// Each ink says how a video's greys were judged: its range, with the
    /// cells judged against every grey for their cover; every grey under a
    /// tint, or with no range; nothing for a still.
    @Test func eachInkSaysHowAVideosGreysWereJudged() throws {
        #expect(Self.half.survey(theme: Self.theme).inks.allSatisfy { $0.moving == nil })
        let ranged = Self.half.survey(theme: Self.theme, tones: .range(0...0.2))
        let light = try #require(ranged.inks.first)
        #expect(light.moving?.greys == .range(0...0.2))
        #expect(light.moving?.everyGreyCells == light.cover.filter { $0 > 0 }.count)
        #expect((light.moving?.everyGreyCells ?? 0) > 0 && (light.moving?.everyGreyCells ?? 0) < 16 * 9)
        #expect(Self.half.survey(theme: Self.theme, tones: .any).inks.allSatisfy { $0.moving?.greys == .everyGreyWithoutARange })
        var tinted = Self.half
        tinted.greyTint = .ramp(dark: Self.grey(0.1), light: Self.grey(0.9))
        let underTint = tinted.survey(theme: Self.theme, tones: .range(0...0.2))
        #expect(underTint.inks.allSatisfy { $0.moving?.greys == .everyGreyTinted })
        #expect(underTint.inks.allSatisfy { $0.clear.isEmpty && $0.moving?.tinted == true })
        // With no range, every grey either way, but drawn in the tint.
        let tintedAny = tinted.survey(theme: Self.theme, tones: .any)
        #expect(tintedAny.inks.allSatisfy { $0.moving?.greys == .everyGreyWithoutARange && $0.moving?.tinted == true })
        #expect(Self.half.survey(theme: Self.theme, tones: .any).inks.allSatisfy { $0.moving?.tinted == false })
        #expect(tintedAny.inks.map(\.cover) != Self.half.survey(theme: Self.theme, tones: .any).inks.map(\.cover))
    }
}
