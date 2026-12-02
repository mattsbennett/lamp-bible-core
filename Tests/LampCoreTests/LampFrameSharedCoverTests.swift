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
}
