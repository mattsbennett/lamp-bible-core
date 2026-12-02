import Foundation
import Testing
@testable import LampCore

/// A frame's words are solved at the cover its form draws, not at what they
/// need, and Lamp's own ink is held to that as the author's is (record
/// 0071; Codex, round 4 on item 8): a cell of `#EE0000` and `#008800`, read
/// without its tones, so judged between its corners under any cover, in a
/// black-on-green theme.
struct LampPresentationDrawnCoverTests {
    static let red = LampPresentationColor(hex: "#EE0000")!
    static let green = LampPresentationColor(hex: "#008800")!
    static let picture = LampPresentationBackdrop(columns: 1, rows: 1, cells: [.init(darkest: green, lightest: red)])
    static let whole = [CGRect(x: 0, y: 0, width: 1, height: 1)]

    static func theme(_ ground: String) -> LampPresentationTheme {
        LampPresentationTheme(id: "g", backgroundColor: ground, foregroundColor: "#000000", accentColor: "#000000")
    }

    /// What the words reach over each of the cell's two colours, with the
    /// scrim laid as drawn: the picture itself, not the judge's bound.
    static func reached(_ treatment: LampPresentationBackdrop.Treatment) -> Double {
        let ink = LampPresentationColor(hex: treatment.text)!, scrim = LampPresentationColor(hex: treatment.scrim)!
        return [red, green].map { LampPresentationColor.contrast(ink, $0.under(scrim, opacity: treatment.drawnOpacity)) }.min()!
    }

    /// White asked on a black shade: it reads with nothing laid, but a
    /// shade is drawn at 14% at the least, where it didn't. Solved at what
    /// the shade draws, it is kept, under more of the shade, and reads
    /// there.
    @Test func anAskedInkIsSolvedAtTheCoverItsShadeDraws() {
        let treatment = Self.picture.treatment(
            for: Self.whole, theme: Self.theme("#008800"),
            preferred: .init(ink: "#FFFFFF", scrim: "#000000", form: .shade, floor: nil)
        )
        #expect(treatment.text == "#FFFFFF" && treatment.usedPreferred)
        #expect(treatment.drawnOpacity > LampPresentationBackdrop.coverMargin)
        #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast)
        #expect(Self.reached(treatment) >= LampPresentationBackdrop.targetContrast, "\(Self.reached(treatment))")
    }

    /// Lamp's own ink, with none asked, is held to the cover drawn too: it
    /// was solved with nothing laid and drawn under the shade's 14%, black
    /// at 3.84:1 over the red.
    @Test func lampsOwnInkIsSolvedAtTheCoverDrawn() {
        let treatment = Self.picture.treatment(
            for: Self.whole, theme: Self.theme("#008800"), preferred: .init(ink: nil, scrim: nil, form: .shade, floor: nil)
        )
        #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast)
        #expect(Self.reached(treatment) >= LampPresentationBackdrop.targetContrast, "\(treatment.text) at \(treatment.drawnOpacity)")
    }

    /// Where neither ink reads, a green whose two inks reach 3.64:1 even
    /// solid and an asked grey that doesn't read on its own black, the one
    /// that reads best at the cover drawn is kept, and is short.
    @Test func whereNeitherInkReadsTheBestIsKeptShort() {
        let treatment = Self.picture.treatment(
            for: Self.whole, theme: Self.theme("#007700"),
            preferred: .init(ink: "#555555", scrim: "#000000", form: .shade, floor: nil)
        )
        #expect(!treatment.usedPreferred && treatment.inkOverruled)
        #expect(treatment.drawnContrast < LampPresentationBackdrop.targetContrast)
        #expect(abs(treatment.drawnContrast - 3.64) < 0.01, "\(treatment.drawnContrast)")
    }

    /// An asked ink is kept only short of hiding the picture as drawn:
    /// grey on black over white reads only once the black covers nearly
    /// all of it, and the margin draws that whole, so Lamp's own is used.
    @Test func anAskedInkWhoseShadeIsDrawnWholeIsReplaced() {
        let white = LampPresentationBackdrop.uniform(.init(red: 1, green: 1, blue: 1))
        let treatment = white.treatment(
            for: Self.whole, theme: .lampDark, preferred: .init(ink: "#777777", scrim: "#000000", form: .shade, floor: nil)
        )
        #expect(!treatment.usedPreferred && treatment.inkOverruled, "\(treatment.text) at \(treatment.drawnOpacity)")
        #expect(treatment.drawnOpacity < 1)
    }

    /// A plate laid under the words at nothing lays nothing: the cell is
    /// read as it is, not between its corners.
    @Test func aLayerOfNothingIsNoLayer() {
        for ink in ["#000000", "#FFFFFF"] {
            let bare = Self.picture.contrast(of: ink, in: Self.whole, scrim: "#000000", opacity: 0, below: [])
            let nothing = Self.picture.contrast(
                of: ink, in: Self.whole, scrim: "#000000", opacity: 0, below: [(color: "#00FF00", opacity: 0)]
            )
            #expect(nothing == bare, "\(ink): \(nothing) against \(bare)")
        }
    }
}
