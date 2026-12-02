import CoreGraphics
import Testing
@testable import LampCore

/// A frame lays one cover for all its words, its most, so each block must
/// read under that cover, not only under the one it needed alone: words on
/// a pale scrim can read against a picture at 15% and not at 25% (Codex,
/// round 5 on item 8). Over random two-block frames in every built-in
/// theme, seeded: wherever the cover drawn stops short of whole, the words
/// read at it.
struct LampFrameSharedCoverTests {
    struct Seeded {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func color() -> LampPresentationColor { .init(red: unit(), green: unit(), blue: unit()) }
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8])
    func everyBlockReadsUnderTheCoverTheFrameDraws(seed: UInt64) {
        var random = Seeded(state: seed)
        let columns = 16, rows = 9
        var checked = 0, covered = 0
        for _ in 0..<60 {
            // Each half of the picture its own pair of colours, so the two
            // blocks need different covers.
            let left = (random.color(), random.color()), right = (random.color(), random.color())
            let cells = (0..<(columns * rows)).map { index -> LampPresentationBackdrop.Cell in
                let pair = index % columns < columns / 2 ? left : right
                return .init(darkest: pair.0.luminance < pair.1.luminance ? pair.0 : pair.1,
                             lightest: pair.0.luminance < pair.1.luminance ? pair.1 : pair.0)
            }
            let picture = LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
            let regions = [CGRect(x: 0.05, y: 0.2, width: 0.35, height: 0.3), CGRect(x: 0.6, y: 0.5, width: 0.35, height: 0.3)]
            for theme in LampPresentationTheme.builtIn {
                let treatment = picture.treatment(for: regions, theme: theme)
                checked += 1
                guard treatment.drawnOpacity < 1 else { continue }
                if treatment.drawnOpacity > 0 { covered += 1 }
                #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast - 1e-9,
                        "\(theme.id): drawn at \(treatment.drawnOpacity), reads \(treatment.drawnContrast)")
            }
        }
        #expect(covered > checked / 10, "\(covered) of \(checked) covered")
    }

    /// A laid-out slide's blocks close together share one band, drawn at
    /// the most any needs: each reads under it (Codex, round 7 on item 8).
    @Test(arguments: [11, 12, 13, 14, 15, 16, 17, 18])
    func everyBlockReadsUnderItsLayoutBand(seed: UInt64) {
        var random = Seeded(state: seed)
        let columns = 16, rows = 9
        var checked = 0, covered = 0
        for _ in 0..<60 {
            let top = (random.color(), random.color()), bottom = (random.color(), random.color())
            let cells = (0..<(columns * rows)).map { index -> LampPresentationBackdrop.Cell in
                let pair = index / columns < rows / 2 ? top : bottom
                return .init(darkest: pair.0.luminance < pair.1.luminance ? pair.0 : pair.1,
                             lightest: pair.0.luminance < pair.1.luminance ? pair.1 : pair.0)
            }
            let picture = LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
            // Close enough to be one band, over different parts of the picture.
            let regions = [CGRect(x: 0.1, y: 0.25, width: 0.8, height: 0.15), CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.2)]
            // The built-in themes' grounds are near black or white, whose
            // covers read better the more is laid; a chromatic one needn't.
            let chromatic = LampPresentationTheme(
                id: "chromatic", backgroundColor: random.color().hex, foregroundColor: random.color().hex,
                accentColor: "#E39B5C"
            )
            for theme in LampPresentationTheme.builtIn + [chromatic] {
                let treatment = picture.treatment(for: regions, theme: theme, laidOut: true)
                checked += 1
                guard treatment.drawnOpacity < 1 else { continue }
                if treatment.drawnOpacity > 0 { covered += 1 }
                #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast - 1e-9,
                        "\(theme.id): band drawn at \(treatment.drawnOpacity), reads \(treatment.drawnContrast)")
            }
        }
        #expect(covered > checked / 10, "\(covered) of \(checked) covered")
    }

    /// Codex's case: black over a red ground, one block over `#1674F9`,
    /// which reads 4.90:1 uncovered, beside one over `#E3054C` and
    /// `#80A51B`, which needs a band. Under that band the first fell to
    /// 3.25:1.
    @Test func aBlockBesideOneNeedingABandReadsUnderIt() {
        let columns = 16, rows = 9
        func color(_ hex: String) -> LampPresentationColor { LampPresentationColor(hex: hex)! }
        let cells = (0..<(columns * rows)).map { index -> LampPresentationBackdrop.Cell in
            index / columns < rows / 2
                ? .init(darkest: color("#1674F9"), lightest: color("#1674F9"))
                : .init(darkest: color("#E3054C"), lightest: color("#80A51B"))
        }
        let picture = LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
        let theme = LampPresentationTheme(id: "red", backgroundColor: "#FF0000", foregroundColor: "#000000", accentColor: "#000000")
        let regions = [CGRect(x: 0.1, y: 0.25, width: 0.8, height: 0.15), CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.2)]
        let treatment = picture.treatment(for: regions, theme: theme, laidOut: true)
        if treatment.drawnOpacity < 1 {
            #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast - 1e-9,
                    "\(treatment.text) band \(treatment.drawnOpacity), reads \(treatment.drawnContrast)")
        }
    }
}
