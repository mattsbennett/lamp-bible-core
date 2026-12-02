import Testing
@testable import LampCore

/// The least cover is the first hundredth that reads, at itself and at the
/// cover drawn for it, though the covers that read needn't be one run: a
/// chromatic shade can carry a picture through the ink's luminance on its
/// way (Codex, round 6 on item 8).
struct LampLeastScrimTests {
    static func color(_ hex: String) -> LampPresentationColor { LampPresentationColor(hex: hex)! }

    /// Codex's case: black over a `#F00000` shade, on cells of `#E01070`
    /// and `#A0A000`, drawn 0.14 above the need. 40% reads at itself and at
    /// 54%; halving tried 64% drawn first, which doesn't, and ended opaque.
    @Test func theFirstCoverThatReadsIsFoundPastOneThatDoesnt() {
        let cells = [Self.color("#E01070"), Self.color("#A0A000")].map {
            LampPresentationBackdrop.Cell(darkest: $0, lightest: $0)
        }
        let ink = Self.color("#000000"), shade = Self.color("#F00000")
        let drawn = { (need: Double) in min(1, need + 0.14) }
        let least = LampPresentationBackdrop.leastScrim(for: ink, over: cells, scrim: shade, drawn: drawn)
        #expect(least <= 0.40, "least \(least)")
        #expect(LampPresentationBackdrop.reads(ink, over: cells, scrim: shade, opacity: least))
        #expect(LampPresentationBackdrop.reads(ink, over: cells, scrim: shade, opacity: drawn(least)))
    }

    /// Over random cells and chromatic shades, seeded: what is found reads,
    /// and no hundredth below it does.
    @Test func noLesserHundredthReads() {
        var state: UInt64 = 7
        func unit() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        func color() -> LampPresentationColor { .init(red: unit(), green: unit(), blue: unit()) }
        for _ in 0..<300 {
            let cells = (0..<4).map { _ -> LampPresentationBackdrop.Cell in
                let one = color(), two = color()
                return one.luminance < two.luminance ? .init(darkest: one, lightest: two) : .init(darkest: two, lightest: one)
            }
            let ink = unit() < 0.5 ? Self.color("#000000") : Self.color("#FFFFFF")
            let shade = color(), margin = unit() * 0.2
            let drawn = { (need: Double) in need > 0 ? min(1, need + margin) : 0 }
            func reads(_ need: Double) -> Bool {
                LampPresentationBackdrop.reads(ink, over: cells, scrim: shade, opacity: need)
                    && LampPresentationBackdrop.reads(ink, over: cells, scrim: shade, opacity: drawn(need))
            }
            let least = LampPresentationBackdrop.leastScrim(for: ink, over: cells, scrim: shade, drawn: drawn)
            let below = (0..<Int((least * 100).rounded())).map { Double($0) / 100 }
            #expect(!below.contains(where: reads), "a lesser cover reads than \(least)")
            #expect(least == 1 || reads(least))
        }
    }
}
