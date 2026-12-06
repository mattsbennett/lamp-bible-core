#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing

@testable import LampCore

/// The words over a video judged against the greys its measured range holds
/// (record 0072), and against every grey where none is known.
struct LampPresentationMovingTonesTests {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private static func color(_ random: inout Seeded) -> LampPresentationColor {
        .init(
            red: Double.random(in: 0...1, using: &random),
            green: Double.random(in: 0...1, using: &random),
            blue: Double.random(in: 0...1, using: &random)
        )
    }

    private static func backdrop(_ random: inout Seeded) -> LampPresentationBackdrop {
        let cells = (0..<(8 * 6)).map { _ -> LampPresentationBackdrop.Cell in
            let a = color(&random)
            let b = color(&random)
            return a.luminance < b.luminance ? .init(darkest: a, lightest: b) : .init(darkest: b, lightest: a)
        }
        return LampPresentationBackdrop(columns: 8, rows: 6, cells: cells)
    }

    private static func regions(_ random: inout Seeded) -> [CGRect] {
        (0..<Int.random(in: 1...3, using: &random)).map { _ in
            CGRect(
                x: Double.random(in: 0...0.6, using: &random), y: Double.random(in: 0...0.6, using: &random),
                width: 0.3, height: 0.15
            )
        }
    }

    /// The nineteen greys a video was judged against before it had a range.
    private static let everyGrey: [LampPresentationBackdrop.Cell] = (0...18).map { step in
        let grey = Double(step) / 18
        let color = LampPresentationColor(red: grey, green: grey, blue: grey)
        return .init(darkest: color, lightest: color)
    }

    /// A range of all the greys, or none, is judged exactly as a video was
    /// before ranges were read.
    @Test func aFullRangeOrNoneIsJudgedAsBefore() {
        let untinted = LampPresentationBackdrop.uniform(.init(red: 0.3, green: 0.3, blue: 0.3))
        #expect(untinted.greys(in: .any) == Self.everyGrey)
        #expect(untinted.greys(in: .range(0...1)) == Self.everyGrey)
        var picture = LampPresentationBlock(kind: .image, assetPath: "Assets/p.jpg", altText: "P", placement: .background)
        picture.video = "Assets/loop.mp4"
        #expect(picture.movingTones == .any)
        var random = Seeded(state: 0x0072)
        for _ in 0..<60 {
            let backdrop = Self.backdrop(&random)
            let regions = Self.regions(&random)
            let theme: LampPresentationTheme = Bool.random(using: &random) ? .lampDark : .parchment
            let before = backdrop.treatment(for: regions, theme: theme, tones: .any)
            #expect(backdrop.treatment(for: regions, theme: theme, tones: .range(0...1)) == before)
        }
    }

    /// Narrowing a range never asks more cover, and never lowers the
    /// contrast an ink keeps at a given cover: a narrower range only drops
    /// greys judged.
    @Test func narrowingARangeNeverAsksMore() {
        var random = Seeded(state: 0x6a72)
        for _ in 0..<300 {
            let backdrop = Self.backdrop(&random)
            let regions = Self.regions(&random)
            let theme: LampPresentationTheme = Bool.random(using: &random) ? .lampDark : .parchment
            let ends = [Double.random(in: 0...1, using: &random), Double.random(in: 0...1, using: &random)].sorted()
            let wide = ends[0]...ends[1]
            let low = Double.random(in: wide, using: &random)
            let narrow = low...Double.random(in: low...wide.upperBound, using: &random)
            let wider = backdrop.treatment(for: regions, theme: theme, tones: .range(wide))
            let narrower = backdrop.treatment(for: regions, theme: theme, tones: .range(narrow))
            #expect(narrower.drawnOpacity <= wider.drawnOpacity, "\(wide) then \(narrow)")
            // Block by block only in the same colours: a narrower range may
            // let the other ink win, with its own spread of covers.
            if narrower.text == wider.text, narrower.scrim == wider.scrim {
                for (a, b) in zip(narrower.scrimOpacities, wider.scrimOpacities) { #expect(a <= b, "\(wide) then \(narrow)") }
            }
            let ink = "#" + Self.color(&random).hex
            let scrim = "#" + Self.color(&random).hex
            let opacity = Double.random(in: 0...1, using: &random)
            #expect(
                backdrop.contrast(of: ink, in: regions, scrim: scrim, opacity: opacity, tones: .range(narrow))
                    >= backdrop.contrast(of: ink, in: regions, scrim: scrim, opacity: opacity, tones: .range(wide)),
                "\(ink) on \(scrim) at \(opacity): \(wide) then \(narrow)"
            )
        }
    }

    /// A range past 0 to 1, as a library caller may pass, is every grey,
    /// not a trap.
    @Test func aRangePastOneIsEveryGrey() {
        let backdrop = LampPresentationBackdrop.uniform(.init(red: 0.3, green: 0.3, blue: 0.3))
        #expect(backdrop.greys(in: .range(0...Double.infinity)) == Self.everyGrey)
        #expect(backdrop.greys(in: .range(-2...0.5)) == Self.everyGrey)
    }

    /// Under a cover, a video's saturated frame mixes away from the grey of
    /// its own luminance, so a range is set aside wherever one is laid
    /// (Codex): Parchment's ink on a green backing over a loop of `#919191`
    /// and magenta, and black words on a white veil over blue, whose still
    /// is the grey blue measures. Each frame reads at the cover drawn.
    @Test func aCoveredSaturatedFrameReads() throws {
        let cases: [(theme: LampPresentationTheme, ink: String, scrim: String, still: String, frame: String)] = [
            (.parchment, "#29221B", "#00C000", "#919191", "#FF00FF"),
            (LampPresentationTheme(id: "veil", backgroundColor: "#FFFFFF", foregroundColor: "#000000", accentColor: "#000000"),
             "#000000", "#FFFFFF", "#4C4C4C", "#0000FF"),
        ]
        for c in cases {
            let still = try #require(LampPresentationColor(hex: c.still))
            let frame = try #require(LampPresentationColor(hex: c.frame))
            let range = try #require(LampPresentationVideoRange.measured(
                darkest: min(still.luminance, frame.luminance), lightest: max(still.luminance, frame.luminance), bytes: 1
            ).greys)
            let treatment = LampPresentationBackdrop.uniform(still).treatment(
                for: [CGRect(x: 0, y: 0, width: 1, height: 1)], theme: c.theme, tones: .range(range),
                preferred: .init(ink: c.ink, scrim: c.scrim, form: .auto, floor: nil)
            )
            #expect(treatment.usedPreferred && treatment.drawnOpacity > 0, "\(c.frame): \(treatment.drawnOpacity)")
            let ink = try #require(LampPresentationColor(hex: treatment.text))
            let scrim = try #require(LampPresentationColor(hex: treatment.scrim))
            let drawn = LampPresentationColor.contrast(ink, frame.under(scrim, opacity: treatment.drawnOpacity))
            #expect(drawn >= LampPresentationBackdrop.targetContrast - 0.01, "\(c.frame) at \(treatment.drawnOpacity): \(drawn)")
        }
    }

    /// The survey sets a range aside under a cover too: black words on a
    /// white veil over a still of the grey blue measures need the cover
    /// the blue frame does.
    @Test func aSurveysCoverReadsOverASaturatedFrame() throws {
        let theme = LampPresentationTheme(id: "veil", backgroundColor: "#FFFFFF", foregroundColor: "#000000", accentColor: "#000000")
        let still = try #require(LampPresentationColor(hex: "#4C4C4C"))
        let blue = LampPresentationColor(red: 0, green: 0, blue: 1)
        let range = try #require(LampPresentationVideoRange.measured(
            darkest: min(still.luminance, blue.luminance), lightest: max(still.luminance, blue.luminance), bytes: 1
        ).greys)
        let survey = LampPresentationBackdrop.uniform(still).survey(theme: theme, tones: .range(range))
        let black = try #require(survey.inks.first { $0.ink == "#000000" })
        let scrim = try #require(LampPresentationColor(hex: black.scrim))
        let cover = try #require(black.cover.max())
        #expect(LampPresentationColor.contrast(.init(red: 0, green: 0, blue: 0), blue.under(scrim, opacity: cover))
            >= LampPresentationBackdrop.targetContrast - 0.01, "\(cover)")
    }

    /// A backing whose form or floor lays a cover the words don't need is
    /// solved over every grey, since a cover is laid (Codex): black words
    /// over a magenta poster and loop read uncovered, the green asked for
    /// can't read at 35%, and Lamp's own in its place must hold where it is
    /// laid, not stay at the floor.
    @Test func aForcedCoverIsSolvedOverEveryGrey() throws {
        let theme = LampPresentationTheme(id: "veil", backgroundColor: "#FFFFFF", foregroundColor: "#000000", accentColor: "#000000")
        let magenta = LampPresentationColor(red: 1, green: 0, blue: 1)
        let range = try #require(LampPresentationVideoRange.measured(
            darkest: magenta.luminance, lightest: magenta.luminance, bytes: 1
        ).greys)
        for form in [LampPresentationFrameBacking.Form.auto, .shade] {
            let treatment = LampPresentationBackdrop.uniform(magenta).treatment(
                for: [CGRect(x: 0, y: 0, width: 1, height: 1)], theme: theme, tones: .range(range),
                preferred: .init(ink: "#000000", scrim: "#008A00", form: form, floor: 0.35)
            )
            let ink = try #require(LampPresentationColor(hex: treatment.text))
            let scrim = try #require(LampPresentationColor(hex: treatment.scrim))
            // Under the cover laid, every grey, as a range doesn't hold there:
            // the backing asked for, or Lamp's own in its place.
            let worst = (0...18).map { step -> Double in
                let grey = Double(step) / 18
                let frame = LampPresentationColor(red: grey, green: grey, blue: grey)
                return LampPresentationColor.contrast(ink, frame.under(scrim, opacity: treatment.drawnOpacity))
            }.min() ?? 0
            #expect(treatment.drawnOpacity > 0 && worst >= LampPresentationBackdrop.targetContrast - 0.01,
                    "\(form) \(treatment.scrim) at \(treatment.drawnOpacity): \(worst)")
        }
    }
}

