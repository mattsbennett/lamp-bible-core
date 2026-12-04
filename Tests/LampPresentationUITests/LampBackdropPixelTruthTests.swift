import CoreGraphics
import Foundation
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// The readability judge held to the pixels it judges, over seeded random
/// pictures, so the next case it gets wrong is found by a test rather than
/// by a reviewer.
///
/// The truth is a few lines and shares none of the judge's reckoning: no
/// `Cell`, no corners, tones or ranges, no rounding of a region to cells.
/// Each pixel is laid under what the canvas draws over it, in drawing order
/// (picture, wash, plate, cover), each layer mixed source-over in sRGB
/// channel by channel; its WCAG contrast with the ink is taken; a cell gives
/// its least, and a block its cells' least but the one in twenty it
/// forgives. Every pixel is blended before anything is compared: each
/// mistake found in the judge so far chose a cell's extremes before
/// blending.
///
/// Three things are shared with the judge on purpose, since a screen and
/// the standard fix them, not the judge: the sRGB blend, WCAG's luminance
/// with Lamp's 0.03928 knee, and the share of a block forgiven
/// (`LampPresentationBackdrop.coverage`).
///
/// The checks are one-sided. The judge is cautious by design, a cell read
/// as every tone between its extremes, so it is checked never to pass what
/// the pixels fail: its contrast is at most the truth's, and it doesn't say
/// the words read at a target a millionth past the truth.
@MainActor
struct LampBackdropPixelTruthTests {
    // MARK: - Randomness

    /// SplitMix64: the same pictures every run.
    struct Seeded {
        var state: UInt64

        init(state: UInt64) { self.state = state }

        /// Case `index` of the run seeded `seed`, a stream of its own, so a
        /// failing case is made again from those two numbers alone.
        init(seed: UInt64, case index: Int) {
            var root = Seeded(state: seed &* 0xD1B5_4A32_D192_ED03 &+ UInt64(index))
            state = root.next()
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next() >> 56) }
        mutating func below(_ count: Int) -> Int { Int(next() % UInt64(count)) }
        mutating func within(_ range: ClosedRange<Int>) -> Int { range.lowerBound + below(range.count) }
        mutating func chance(_ probability: Double) -> Bool { unit() < probability }

        /// A colour as three bytes: half the time any, half the time each
        /// channel at an end or anywhere, so saturated hues, which a cover
        /// reorders, are common.
        mutating func hue() -> [UInt8] {
            if chance(0.5) { return [byte(), byte(), byte()] }
            return (0..<3).map { _ in [0, 255, byte()][below(3)] }
        }
    }

    // MARK: - The truth

    /// An sRGB colour, each channel from 0 to 1 as written.
    struct RGB: Equatable {
        var r: Double, g: Double, b: Double

        init(_ r: Double, _ g: Double, _ b: Double) {
            (self.r, self.g, self.b) = (r, g, b)
        }

        init(_ bytes: ArraySlice<UInt8>) {
            let start = bytes.startIndex
            self.init(Double(bytes[start]) / 255, Double(bytes[start + 1]) / 255, Double(bytes[start + 2]) / 255)
        }

        init(_ hex: String) {
            let color = LampPresentationColor(hex: hex)!
            self.init(color.red, color.green, color.blue)
        }

        var color: LampPresentationColor { .init(red: r, green: g, blue: b) }
        var hex: String { "#" + color.hex }
    }

    /// A colour laid over the picture at an opacity.
    struct Layer {
        var color: RGB
        var opacity: Double
    }

    enum Truth {
        /// `pixel` with `layers` laid over it in order, each source-over in
        /// sRGB, channel by channel.
        static func laid(_ pixel: RGB, under layers: [Layer]) -> RGB {
            var p = pixel
            for layer in layers {
                let c = layer.color, a = layer.opacity
                p = RGB(p.r + (c.r - p.r) * a, p.g + (c.g - p.g) * a, p.b + (c.b - p.b) * a)
            }
            return p
        }

        /// WCAG relative luminance, with the 0.03928 knee Lamp uses.
        static func luminance(_ p: RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.039_28 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(p.r) + 0.7152 * linear(p.g) + 0.0722 * linear(p.b)
        }

        static func contrast(_ a: Double, _ b: Double) -> Double {
            (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        static func contrast(_ a: RGB, _ b: RGB) -> Double { contrast(luminance(a), luminance(b)) }

        /// The least contrast an ink of luminance `ink` keeps over `pixels`
        /// with `layers` laid.
        static func cell(_ pixels: [RGB], ink: Double, under layers: [Layer]) -> Double {
            var least = Double.infinity
            for pixel in pixels { least = min(least, contrast(ink, luminance(laid(pixel, under: layers)))) }
            return least
        }

        /// A block's figure from its cells': the least once one cell in
        /// twenty is forgiven.
        static func block(_ figures: [Double]) -> Double {
            guard !figures.isEmpty else { return .infinity }
            let sorted = figures.sorted()
            return sorted[min(sorted.count / 20, sorted.count - 1)]
        }

        /// Pixels of three bytes each, as `RGB`.
        static func pixels(_ bytes: [UInt8]) -> [RGB] {
            stride(from: 0, to: bytes.count, by: 3).map { RGB(bytes[$0..<($0 + 3)]) }
        }

        /// Which of `figures` decides `block(figures)`.
        static func deciding(_ figures: [Double]) -> Int {
            let figure = block(figures)
            return figures.firstIndex(of: figure) ?? 0
        }
    }

    /// Up to three of a cell's colours, for a failure's message.
    static func hues(_ bytes: [UInt8]) -> String {
        var seen: [String] = []
        for pixel in Truth.pixels(bytes) where !seen.contains(pixel.hex) { seen.append(pixel.hex) }
        return seen.prefix(3).joined(separator: " ") + (seen.count > 3 ? " …" : "")
    }

    static func describe(_ layer: Layer?) -> String {
        layer.map { "\($0.color.hex) at \($0.opacity)" } ?? "none"
    }

    /// The figures the truth was checked against, before any judge.
    @Test func theTruthGivesCodexsOwnFigures() {
        let black = RGB("#000000")
        func figure(_ hex: String, _ layers: [Layer]) -> Double {
            Truth.cell([RGB(hex)], ink: Truth.luminance(black), under: layers)
        }
        let green = RGB("#00FF00"), red = RGB("#FF0000")
        let cases: [(String, Double, Double)] = [
            ("#8000FF under 34% green", figure("#8000FF", [.init(color: green, opacity: 0.34)]), 3.30),
            ("the same after a 2% green wash",
             figure("#8000FF", [.init(color: green, opacity: 0.02), .init(color: green, opacity: 0.34)]), 3.37),
            ("#1674F9 under 30% red", figure("#1674F9", [.init(color: red, opacity: 0.30)]), 3.25),
            ("#A0A000 under 64% #F00000", figure("#A0A000", [.init(color: RGB("#F00000"), opacity: 0.64)]), 4.37),
            ("a half blend of #FF0000 and #009500",
             Truth.cell([RGB(0.5, Double(0x95) / 510, 0)], ink: Truth.luminance(black), under: []), 2.90),
        ]
        for (name, found, expected) in cases {
            #expect(abs(found - expected) < 0.005, "\(name): \(found), not \(expected)")
        }
        #expect(LampPresentationBackdrop.coverage == 0.95, "the truth forgives one cell in twenty")
    }

    // MARK: - Cell verdicts

    /// A block of pixel cells, an ink, and what lies over them.
    struct CellCase {
        var name: String
        /// Nine pixels a cell, three bytes a pixel.
        var cells: [[UInt8]]
        var ink: RGB
        var cover: RGB
        var opacity: Double
        var wash: Layer?
        var plate: Layer?
        /// The wash laid on a reading whose samples are set directly,
        /// which is only ever washed: samples are read by nothing else.
        var directWash: Layer
        /// Each cell's colours, each once, in the order its pixels first
        /// show them: a cell's least is the least of these, and reading each
        /// colour once rather than all nine pixels keeps the truth quick.
        var distinct: [[RGB]]
        /// Whether it was built so a cell's worst pixel hides from its bare
        /// extremes' corners (`hides`).
        var hidden = false

        init(
            name: String, cells: [[UInt8]], ink: RGB, cover: RGB, opacity: Double, wash: Layer? = nil,
            plate: Layer? = nil, directWash: Layer
        ) {
            (self.name, self.cells, self.ink, self.cover, self.opacity) = (name, cells, ink, cover, opacity)
            (self.wash, self.plate, self.directWash) = (wash, plate, directWash)
            distinct = cells.map { bytes in
                var seen: [RGB] = []
                for pixel in Truth.pixels(bytes) where !seen.contains(pixel) { seen.append(pixel) }
                return seen
            }
        }
    }

    /// The four ways a reading reaches the judge: as the softened sampler
    /// makes its cells, corners and all, then keeps their tones; from each
    /// cell's two extremes alone, then keeping its tones; as the unsoftened
    /// sampler makes them, its corners and no tones; and from two extremes
    /// with `samples` set directly, then washed.
    enum Way: String, CaseIterable {
        case sampled, fromExtremes, unsoftened, samplesSetDirectly
    }

    /// A random case. Two in five are uniform: blocks of three to six
    /// cells, one in five of twenty or more so the forgiven cell is
    /// exercised, each cell of one to three hues. The rest are built to
    /// bite: no wash on the kept readings, a cover, one to four cells, each
    /// drawn until what is laid hides its worst pixel from the corners of
    /// its two bare extremes, which is where a judge that chose extremes
    /// before blending went wrong. Uniform cases rarely reach that, and
    /// each case costs the judge's Debug build about half a millisecond,
    /// most of it washing and keeping.
    static func cellCase(_ random: inout Seeded, name: String) -> CellCase {
        let uniform = random.chance(0.4)
        let ink: RGB = switch random.below(uniform ? 3 : 5) {
        case 0, 3: RGB(0, 0, 0)
        case 1, 4: RGB(1, 1, 1)
        default: RGB(random.hue()[...])
        }
        let cover = RGB(random.hue()[...])
        let opacity = uniform && random.chance(0.2) ? 0 : random.chance(0.06) ? 1 : max(random.unit(), 0.05)
        func layer(_ most: Double) -> Layer { Layer(color: RGB(random.hue()[...]), opacity: max(random.unit() * most, 0.01)) }
        let plate = random.chance(0.3) ? layer(1) : nil
        let directWash = layer(0.3)
        func hues() -> [[UInt8]] { (0..<random.within(1...3)).map { _ in random.hue() } }
        // Every hue it is given shows in a cell, the first pixels in turn.
        func cell(_ hues: [[UInt8]]) -> [UInt8] {
            (0..<9).flatMap { index in hues[index < hues.count ? index : random.below(hues.count)] }
        }
        var kase: CellCase
        if uniform {
            let wash = random.chance(0.4) ? layer(0.5) : nil
            let cells = (0..<(random.chance(0.2) ? random.within(20...21) : random.within(3...6))).map { _ in cell(hues()) }
            kase = CellCase(
                name: name, cells: cells, ink: ink, cover: cover, opacity: opacity, wash: wash, plate: plate, directWash: directWash
            )
        } else {
            // Laid on the kept readings, bare of any wash; a reading whose
            // samples are set directly lays a light wash under them too,
            // which seldom changes which pixel hides.
            let laid = [plate, Layer(color: cover, opacity: opacity)].compactMap { $0 }
            var hidden = false
            let cells = (0..<random.within(1...4)).map { _ in
                for _ in 0..<24 {
                    let made = hues()
                    if hides(made.map { RGB($0[...]) }, ink: ink, under: laid) {
                        hidden = true
                        return cell(made)
                    }
                }
                return cell(hues())
            }
            kase = CellCase(
                name: name, cells: cells, ink: ink, cover: cover, opacity: opacity, plate: plate, directWash: directWash
            )
            kase.hidden = hidden
        }
        return kase
    }

    /// Whether `layers` hide a cell's worst pixel from the corners of its
    /// two bare extremes: whether those corners, laid, would read the cell
    /// better than its pixels do. Only for choosing cases; the truth never
    /// asks it.
    static func hides(_ pixels: [RGB], ink: RGB, under layers: [Layer]) -> Bool {
        let bare = pixels.map(Truth.luminance)
        let ends = [pixels[bare.firstIndex(of: bare.min()!)!], pixels[bare.firstIndex(of: bare.max()!)!]]
        let low = Truth.laid(RGB(min(ends[0].r, ends[1].r), min(ends[0].g, ends[1].g), min(ends[0].b, ends[1].b)), under: layers)
        let high = Truth.laid(RGB(max(ends[0].r, ends[1].r), max(ends[0].g, ends[1].g), max(ends[0].b, ends[1].b)), under: layers)
        let inkLuminance = Truth.luminance(ink)
        let (dark, light) = (Truth.luminance(low), Truth.luminance(high))
        let corners = dark <= inkLuminance && inkLuminance <= light
            ? 1 : min(Truth.contrast(inkLuminance, dark), Truth.contrast(inkLuminance, light))
        return corners > Truth.cell(pixels, ink: inkLuminance, under: layers) * (1 + 1e-9)
    }

    /// `kase`'s cells as `way` hands them to the judge, and the layers the
    /// truth lays under its cover.
    static func judged(_ kase: CellCase, _ way: Way) -> (cells: [LampPresentationBackdrop.Cell], layers: [Layer]) {
        typealias Cell = LampPresentationBackdrop.Cell
        let cells = kase.distinct.map { pixels -> Cell in
            // By the judge's luminance, the first of a tie, as the sampler
            // chooses.
            var darkest = (color: pixels[0].color, luminance: pixels[0].color.luminance), lightest = darkest
            var floor = pixels[0].color, ceiling = floor
            for pixel in pixels.dropFirst() {
                let color = pixel.color, luminance = color.luminance
                if luminance < darkest.luminance { darkest = (color, luminance) }
                if luminance > lightest.luminance { lightest = (color, luminance) }
                floor = .init(red: min(floor.red, color.red), green: min(floor.green, color.green), blue: min(floor.blue, color.blue))
                ceiling = .init(red: max(ceiling.red, color.red), green: max(ceiling.green, color.green), blue: max(ceiling.blue, color.blue))
            }
            let (dark, light) = (darkest.color, lightest.color)
            switch way {
            case .sampled: return Cell(darkest: dark, lightest: light, floor: floor, ceiling: ceiling)
            case .fromExtremes, .samplesSetDirectly: return Cell(darkest: dark, lightest: light)
            case .unsoftened: return Cell(darkest: floor, lightest: ceiling, floor: floor, ceiling: ceiling)
            }
        }
        let samples = LampPresentationBackdrop.Samples(perCell: 9, rgb: kase.cells.flatMap { $0 })
        var reading = LampPresentationBackdrop(columns: cells.count, rows: 1, cells: cells)
        var wash = kase.wash
        switch way {
        case .sampled, .fromExtremes: reading = reading.keeping(samples)
        case .unsoftened: break
        case .samplesSetDirectly:
            reading.samples = samples
            wash = kase.directWash
        }
        if let wash { reading = reading.washed(toward: wash.color.color, by: wash.opacity) }
        var judged = reading.cells
        if let plate = kase.plate { judged = judged.map { $0.covered(by: plate.color.color, opacity: plate.opacity) } }
        return (judged, [wash, kase.plate].compactMap { $0 })
    }

    /// Each way `kase` is judged where the judge passes what its pixels
    /// fail, said so a reviewer could check it by hand.
    static func verdictFailures(_ kase: CellCase) -> [String] {
        var failures: [String] = []
        let ink = Truth.luminance(kase.ink)
        // The truth depends only on what is laid, which only a reading
        // with its samples set directly lays differently.
        var truths: [Bool: (figures: [Double], block: Double)] = [:]
        for way in Way.allCases {
            let (cells, layers) = judged(kase, way)
            let direct = way == .samplesSetDirectly
            if truths[direct] == nil {
                let laid = layers + [Layer(color: kase.cover, opacity: kase.opacity)]
                let figures = kase.distinct.map { Truth.cell($0, ink: ink, under: laid) }
                truths[direct] = (figures, Truth.block(figures))
            }
            let (figures, truth) = truths[direct]!
            let contrast = LampPresentationBackdrop.contrast(
                of: kase.ink.color, over: cells, scrim: kase.cover.color, opacity: kase.opacity
            )
            let reads = LampPresentationBackdrop.reads(
                kase.ink.color, over: cells, scrim: kase.cover.color, opacity: kase.opacity, target: truth + 1e-6
            )
            guard contrast > truth * (1 + 1e-9) || reads else { continue }
            let verdict = reads ? "reads at \(truth + 1e-6)" : "judged \(contrast)"
            failures.append(
                "\(kase.name), \(way.rawValue): \(verdict) where the pixels give \(truth). Ink \(kase.ink.hex), "
                    + "cover \(kase.cover.hex) at \(kase.opacity), wash \(describe(way == .samplesSetDirectly ? kase.directWash : kase.wash)), "
                    + "plate \(describe(kase.plate)); the deciding cell holds \(hues(kase.cells[Truth.deciding(figures)]))"
            )
        }
        return failures
    }

    /// How many of each kind of case a seed reached, so a later change to
    /// the generator can't quietly stop making one.
    struct CellCensus {
        var large = 0, washed = 0, plated = 0, uncovered = 0, hidden = 0

        /// Counts `kase`.
        mutating func count(_ kase: CellCase) {
            if kase.cells.count >= 20 { large += 1 }
            if kase.wash != nil { washed += 1 }
            if kase.plate != nil { plated += 1 }
            if kase.opacity == 0 { uncovered += 1 }
            if kase.hidden { hidden += 1 }
        }
    }

    nonisolated static let seeds: [UInt64] = [1, 2, 3, 4]
    static let cellCases = 60

    /// Random blocks of pixel cells, each handed to the judge every way a
    /// reading reaches it, under a random wash, plate and cover.
    @Test(arguments: seeds)
    func noCellVerdictPassesWhatItsPixelsFail(seed: UInt64) {
        var census = CellCensus()
        var failures: [String] = []
        for index in 0..<Self.cellCases {
            var random = Seeded(seed: seed, case: index)
            let kase = Self.cellCase(&random, name: "seed \(seed) case \(index)")
            census.count(kase)
            failures += Self.verdictFailures(kase)
        }
        for failure in failures.prefix(3) { Issue.record(Comment(rawValue: failure)) }
        #expect(failures.isEmpty, "\(failures.count) of \(Self.cellCases * Way.allCases.count) asks failed")
        let least = Self.cellCases / 30
        #expect(census.large >= least && census.washed >= least && census.plated >= least
                && census.uncovered >= least && census.hidden >= Self.cellCases / 6, "\(census)")
    }

    /// Codex's cell, `#606060`, `#8000FF` and `#60C040`, under 34% green
    /// with black words: made from its two extremes it hid the purple from
    /// the judge's fast verdict, kept or washed (rounds 5 and 6 on item 8).
    @Test func codexsCellIsJudgedNoBetterThanItsPixels() {
        let tones: [[UInt8]] = [[0x60, 0x60, 0x60], [0x80, 0x00, 0xFF], [0x60, 0xC0, 0x40]]
        let green = RGB("#00FF00")
        let kase = CellCase(
            name: "Codex's cell", cells: [(0..<9).flatMap { tones[$0 % 3] }], ink: RGB("#000000"), cover: green,
            opacity: 0.34, directWash: Layer(color: green, opacity: 0.02)
        )
        let failures = Self.verdictFailures(kase)
        #expect(failures.isEmpty, "\(failures)")
    }
}
