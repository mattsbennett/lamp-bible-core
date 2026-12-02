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
}
