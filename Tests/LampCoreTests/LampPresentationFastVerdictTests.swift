import Foundation
import Testing
@testable import LampCore

/// The search's pass or fail (`LampPresentationBackdrop.reads`) reads a
/// covered cell's tones only where its covered corners fall short, and is
/// the judge's own verdict, `contrast(of:over:scrim:opacity:) >= target`,
/// by construction (Codex, round 4 on item 8). Over random cells with their
/// tones kept, as read, washed and laid under a plate, random covers, inks
/// and targets, seeded: the two agree every time.
struct LampPresentationFastVerdictTests {
    /// SplitMix64: the same cases every run.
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
        mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next() >> 56) }
        mutating func color() -> LampPresentationColor { .init(red: unit(), green: unit(), blue: unit()) }
    }

    /// `count` cells of nine tones each, each tone one of three colours
    /// chosen for its cell, kept as a reading keeps them.
    static func reading(_ count: Int, _ random: inout Seeded) -> LampPresentationBackdrop {
        var rgb: [UInt8] = []
        var cells: [LampPresentationBackdrop.Cell] = []
        for _ in 0..<count {
            let palette = (0..<3).map { _ in [random.byte(), random.byte(), random.byte()] }
            let tones = (0..<9).map { _ in palette[Int(random.next() % 3)] }
            rgb += tones.flatMap { $0 }
            let colors = tones.map { LampPresentationColor(red: Double($0[0]) / 255, green: Double($0[1]) / 255, blue: Double($0[2]) / 255) }
            let byLuminance = colors.sorted { $0.luminance < $1.luminance }
            func corner(_ pick: ([UInt8]) -> UInt8) -> LampPresentationColor {
                .init(red: Double(pick(tones.map { $0[0] })) / 255, green: Double(pick(tones.map { $0[1] })) / 255,
                      blue: Double(pick(tones.map { $0[2] })) / 255)
            }
            // Half made as a sampler makes them, corners and all; half from
            // their two extremes alone, whose corners bound only those two
            // until the tones are kept (Codex, round 5 on item 8).
            if random.next() % 2 == 0 {
                cells.append(.init(
                    darkest: byLuminance.first!, lightest: byLuminance.last!,
                    floor: corner { $0.min()! }, ceiling: corner { $0.max()! }
                ))
            } else {
                cells.append(.init(darkest: byLuminance.first!, lightest: byLuminance.last!))
            }
        }
        return LampPresentationBackdrop(columns: count, rows: 1, cells: cells).keeping(.init(perCell: 9, rgb: rgb))
    }

    @Test(arguments: [1, 2, 3, 4])
    func theFastVerdictIsTheJudges(seed: UInt64) {
        var random = Seeded(state: seed)
        var checked = 0, passed = 0, shortcut = 0
        for _ in 0..<400 {
            let count = 1 + Int(random.next() % 40)
            var picture = Self.reading(count, &random)
            switch random.next() % 3 {
            case 0: break
            case 1: picture = picture.washed(toward: random.color(), by: max(random.unit(), 0.01))
            default:
                let plate = random.color(), opacity = random.unit()
                picture = LampPresentationBackdrop(
                    columns: count, rows: 1, cells: picture.cells.map { $0.covered(by: plate, opacity: opacity) }
                )
            }
            #expect(picture.cells.allSatisfy { $0.tones != nil })
            for _ in 0..<12 {
                // A scrim chosen against the ink, as the search's is: near
                // whichever of black and white it reads on more.
                let ink = random.color()
                let far = LampPresentationColor(red: 0, green: 0, blue: 0)
                let pole = LampPresentationColor.contrast(ink, far) > LampPresentationColor.contrast(ink, .init(red: 1, green: 1, blue: 1))
                    ? far : LampPresentationColor(red: 1, green: 1, blue: 1)
                let scrim = pole.under(random.color(), opacity: 0.25 * random.unit())
                let opacity = random.next() % 5 == 0 ? 0 : random.unit()
                let target = random.next() % 2 == 0 ? LampPresentationBackdrop.targetContrast : 1 + 6 * random.unit()
                let full = LampPresentationBackdrop.contrast(of: ink, over: picture.cells, scrim: scrim, opacity: opacity) >= target
                let fast = LampPresentationBackdrop.reads(ink, over: picture.cells, scrim: scrim, opacity: opacity, target: target)
                #expect(fast == full, "ink #\(ink.hex) under #\(scrim.hex) at \(opacity), target \(target), \(count) cells")
                checked += 1
                if full { passed += 1 }
                // How often the corners alone decide a cell, so the check
                // isn't all of one side.
                let inkLuminance = ink.luminance
                if opacity > 0 {
                    shortcut += picture.cells.filter { cell in
                        LampPresentationBackdrop.cellRatio(
                            dark: cell.floor.under(scrim, opacity: opacity).luminance,
                            light: cell.ceiling.under(scrim, opacity: opacity).luminance, ink: inkLuminance
                        ) >= target
                    }.count
                }
            }
        }
        // Both verdicts, and cells the corners pass, are among the cases.
        #expect(passed > checked / 10 && passed < checked * 9 / 10, "\(passed) of \(checked) passed")
        #expect(shortcut > 1_000, "\(shortcut) cells passed on their corners")
    }

    /// Codex's cell: made from its two extremes, `#606060` and `#60C040`,
    /// with `#8000FF` among its tones. Under a 34% green cover the purple
    /// gives black 3.30:1; the corners of the two extremes alone gave 5.61.
    @Test func aCellsCornersBoundTheTonesItIsGiven() {
        let grey = LampPresentationColor(red: 0x60 / 255, green: 0x60 / 255, blue: 0x60 / 255)
        let green = LampPresentationColor(red: 0x60 / 255, green: 0xC0 / 255, blue: 0x40 / 255)
        let tones: [[UInt8]] = [[0x60, 0x60, 0x60], [0x80, 0x00, 0xFF], [0x60, 0xC0, 0x40]]
        let rgb = (0..<9).flatMap { tones[$0 % 3] }
        let picture = LampPresentationBackdrop(
            columns: 1, rows: 1, cells: [.init(darkest: grey, lightest: green)]
        ).keeping(.init(perCell: 9, rgb: rgb))
        let ink = LampPresentationColor(red: 0, green: 0, blue: 0)
        let scrim = LampPresentationColor(red: 0, green: 1, blue: 0)
        let judged = LampPresentationBackdrop.contrast(of: ink, over: picture.cells, scrim: scrim, opacity: 0.34)
        #expect(judged < 4.5, "judged \(judged)")
        #expect(!LampPresentationBackdrop.reads(ink, over: picture.cells, scrim: scrim, opacity: 0.34, target: 4.5))
    }

    /// Samples set on a reading directly, past `keeping(_:)`, then washed:
    /// the washed corners bound every sample, so the corner shortcut can't
    /// pass what a sample fails. Codex's cell under a 2% green wash and a
    /// 34% green cover reads black at about 3.37:1 (round 6 on item 8).
    @Test func washedCornersBoundSamplesSetDirectly() {
        let grey = LampPresentationColor(red: 0x60 / 255, green: 0x60 / 255, blue: 0x60 / 255)
        let green = LampPresentationColor(red: 0x60 / 255, green: 0xC0 / 255, blue: 0x40 / 255)
        let tones: [[UInt8]] = [[0x60, 0x60, 0x60], [0x80, 0x00, 0xFF], [0x60, 0xC0, 0x40]]
        var picture = LampPresentationBackdrop(columns: 1, rows: 1, cells: [.init(darkest: grey, lightest: green)])
        picture.samples = .init(perCell: 9, rgb: (0..<9).flatMap { tones[$0 % 3] })
        let washed = picture.washed(toward: LampPresentationColor(red: 0, green: 1, blue: 0), by: 0.02)
        let ink = LampPresentationColor(red: 0, green: 0, blue: 0)
        let scrim = LampPresentationColor(red: 0, green: 1, blue: 0)
        let full = LampPresentationBackdrop.contrast(of: ink, over: washed.cells, scrim: scrim, opacity: 0.34)
        #expect(full < 4.5, "judged \(full)")
        #expect(!LampPresentationBackdrop.reads(ink, over: washed.cells, scrim: scrim, opacity: 0.34, target: 4.5))
    }
}
