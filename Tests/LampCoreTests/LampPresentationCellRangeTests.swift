import Foundation
import Testing
@testable import LampCore

/// A cell is read as every tone between its darkest and its lightest
/// (record 0131): one whose range holds the ink's own luminance can't be
/// read on, however far each extreme lies from the ink (Codex, round 2 on
/// item 8).
struct LampPresentationCellRangeTests {
    static let black = LampPresentationColor(red: 0, green: 0, blue: 0)
    static let white = LampPresentationColor(red: 1, green: 1, blue: 1)
    static let grey = LampPresentationColor(hex: "#767676")!

    /// Codex's example: `#767676` words over a `#767676` ground ruled with
    /// thin black and white lines. Each extreme alone reads at 4.5:1 or
    /// more; the ground between them is the ink itself.
    @Test func aGreyInkOverBlackAndWhiteLinesOnItsOwnGreyFails() {
        let cell = LampPresentationBackdrop.Cell(darkest: Self.black, lightest: Self.white)
        #expect(LampPresentationColor.contrast(Self.grey, Self.black) >= LampPresentationBackdrop.targetContrast)
        #expect(LampPresentationColor.contrast(Self.grey, Self.white) >= LampPresentationBackdrop.targetContrast)
        let uncovered = LampPresentationBackdrop.contrast(of: Self.grey, over: [cell], scrim: Self.black, opacity: 0)
        #expect(uncovered == 1, "\(uncovered)")
        // A cover is found that moves the range off the ink.
        let least = LampPresentationBackdrop.leastScrim(for: Self.grey, over: [cell], scrim: Self.black)
        #expect(least > 0 && least <= 1, "\(least)")
        #expect(LampPresentationBackdrop.contrast(of: Self.grey, over: [cell], scrim: Self.black, opacity: least)
            >= LampPresentationBackdrop.targetContrast)
        // A cell wholly on one side of the ink is judged by its nearer
        // extreme, as before.
        let dark = LampPresentationBackdrop.Cell(darkest: Self.black, lightest: LampPresentationColor(hex: "#202020")!)
        #expect(LampPresentationBackdrop.contrast(of: Self.white, over: [dark], scrim: Self.black, opacity: 0)
            == LampPresentationColor.contrast(Self.white, LampPresentationColor(hex: "#202020")!))
    }

    /// A ranged video under a wash is judged as cells from the least to the
    /// most each grey washes to, through the same function: an ink whose
    /// luminance lies inside such a cell can't be read on it.
    @Test func aVideosWashedRangeSpanningTheInkFails() throws {
        var picture = LampPresentationBackdrop.uniform(LampPresentationColor(hex: "#402060")!)
        picture = picture.washed(toward: LampPresentationColor(hex: "#F4E4C8")!, by: 0.5)
        let cells = picture.greys(in: .range(0.2...0.8))
        let spanning = try #require(cells.first { $0.lightest.luminance - $0.darkest.luminance > 0.02 })
        let middle = (spanning.darkest.luminance + spanning.lightest.luminance) / 2
        let ink = LampPresentationColor(
            red: LampPresentationVideoRange.grey(ofLuminance: middle), green: LampPresentationVideoRange.grey(ofLuminance: middle),
            blue: LampPresentationVideoRange.grey(ofLuminance: middle)
        )
        #expect(ink.luminance > spanning.darkest.luminance && ink.luminance < spanning.lightest.luminance)
        #expect(LampPresentationBackdrop.contrast(of: ink, over: [spanning], scrim: Self.black, opacity: 0) == 1)
    }

    /// Codex's cell: `#606060`, `#8000FF` and `#60C040`, under a third of
    /// pure green (Codex, round 3 on item 8). Uncovered, the grey is the
    /// darkest; under the green, the purple falls below it, since green
    /// lifts the grey's strongest channel and not the purple's. Judged by
    /// its two extremes covered, black read 5.65:1 where the purple gives
    /// 3.30:1; judged by its corners covered, it reads no better than the
    /// purple, and the cover found holds over all three.
    @Test func aCoverThatReordersACellsTonesIsJudgedByItsCorners() throws {
        let grey = try #require(LampPresentationColor(hex: "#606060"))
        let purple = try #require(LampPresentationColor(hex: "#8000FF"))
        let leaf = try #require(LampPresentationColor(hex: "#60C040"))
        let green = try #require(LampPresentationColor(hex: "#00FF00"))
        let tones = [grey, purple, leaf]
        func corner(_ pick: ([Double]) -> Double) -> LampPresentationColor {
            .init(red: pick(tones.map(\.red)), green: pick(tones.map(\.green)), blue: pick(tones.map(\.blue)))
        }
        #expect(grey.luminance < purple.luminance && purple.luminance < leaf.luminance)
        let cell = LampPresentationBackdrop.Cell(
            darkest: grey, lightest: leaf, floor: corner { $0.min()! }, ceiling: corner { $0.max()! }
        )
        func truly(_ opacity: Double) -> Double {
            tones.map { LampPresentationColor.contrast(Self.black, $0.under(green, opacity: opacity)) }.min()!
        }
        // The purple, covered, is the worst of the three.
        #expect(abs(truly(0.34) - 3.30) < 0.01, "\(truly(0.34))")
        let judged = LampPresentationBackdrop.contrast(of: Self.black, over: [cell], scrim: green, opacity: 0.34)
        #expect(judged <= truly(0.34), "\(judged)")
        // Uncovered, its two extremes decide exactly.
        #expect(LampPresentationBackdrop.contrast(of: Self.black, over: [cell], scrim: green, opacity: 0) == truly(0))
        let least = LampPresentationBackdrop.leastScrim(for: Self.black, over: [cell], scrim: green)
        #expect(truly(least) >= LampPresentationBackdrop.targetContrast, "\(least) gives \(truly(least))")
        // Laid under a plate of the green, as a credit's words over a
        // frame's plate, then read with no cover of their own: the same.
        let picture = LampPresentationBackdrop(columns: 1, rows: 1, cells: [cell])
        let plated = picture.contrast(
            of: "#000000", in: [CGRect(x: 0, y: 0, width: 1, height: 1)], scrim: "#000000", opacity: 0,
            below: [(color: "#00FF00", opacity: 0.34)]
        )
        #expect(plated <= truly(0.34), "\(plated)")
        // Two tones' corners are theirs.
        let two = LampPresentationBackdrop.Cell(darkest: grey, lightest: leaf)
        #expect(two.floor == LampPresentationColor(hex: "#606040") && two.ceiling == LampPresentationColor(hex: "#60C060"))
    }
}
