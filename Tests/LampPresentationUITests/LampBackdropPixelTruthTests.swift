#if canImport(SwiftUI)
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
/// the words read at a target a millionth past the truth. Its least cover
/// reads by the truth, and where it reads exactly, one colour a cell, is
/// least. A treatment's cover is taken from the drawing code, a frame's
/// `drawnOpacity` and a layout's bands as the canvas joins and fades them
/// for each subset a reveal shows; wherever it is drawn short of whole the
/// words read by their pixels. A design's still is read unsoftened and its
/// pixels drawn at a half to twice its size through a triangle filter, as a
/// resize blends them; a filter with negative lobes, which can overshoot,
/// isn't modelled, and below about a fifth of its size a resize reaches
/// past what a cell's corners take in, a known limit. The random stills
/// reach the apron's second pixel in only some seeds; Codex's stripes,
/// with green two pixels past a red cell's edge drawn at 0.55, are what
/// pin it.
@MainActor
struct LampBackdropPixelTruthTests {
    // MARK: - Randomness

    /// SplitMix64: the same pictures every run.
    struct Seeded: RandomNumberGenerator {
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

    /// A block forgives one cell in twenty that fails, not one in
    /// nineteen: black words over white cells and one of `#404040`, which
    /// reads at 2.0:1, pass with twenty cells and fail with nineteen, by
    /// the judge as by the pixels.
    @Test func oneCellInTwentyIsForgivenAndNotOneInNineteen() {
        let white = RGB(1, 1, 1), grey = RGB("#404040"), black = Truth.luminance(RGB(0, 0, 0))
        for count in [19, 20] {
            let cells = [grey] + Array(repeating: white, count: count - 1)
            let truth = Truth.block(cells.map { Truth.cell([$0], ink: black, under: []) })
            let judged = LampPresentationBackdrop.reads(
                RGB(0, 0, 0).color, over: cells.map { .init(darkest: $0.color, lightest: $0.color) }, scrim: white.color, opacity: 0
            )
            #expect((truth >= LampPresentationBackdrop.targetContrast) == (count == 20), "\(count) cells: the pixels give \(truth)")
            #expect(judged == (count == 20), "\(count) cells: the judge reads \(judged)")
        }
    }

    // MARK: - The least cover

    /// What a least-cover solve is asked: cells, an ink, a scrim, and the
    /// cover drawn for a need.
    struct LeastCase {
        var name: String
        var cells: [[UInt8]]
        var ink: RGB
        var scrim: RGB
        var form: String
        var drawn: (Double) -> Double
        /// Whether every cell is of one colour, where the judge reads it
        /// exactly and its least is the truth's own.
        var exact: Bool
        /// Whether it was built so a cover under a half reads and a half
        /// doesn't.
        var skips = false
    }

    /// The truth's figure for `cells` under `scrim` at `opacity`.
    static func truth(_ cells: [[RGB]], ink: RGB, scrim: RGB, at opacity: Double) -> Double {
        let luminance = Truth.luminance(ink)
        return Truth.block(cells.map { Truth.cell($0, ink: luminance, under: [Layer(color: scrim, opacity: opacity)]) })
    }

    /// Whether the truth reads `cells` at `need` and at the cover drawn for
    /// it, the two a solve must satisfy; `slack` signed, so a tie of float
    /// noise is never a finding either way.
    static func truthReads(
        _ cells: [[RGB]], ink: RGB, scrim: RGB, need: Double, drawn: (Double) -> Double, slack: Double
    ) -> Bool {
        [need, drawn(need)].allSatisfy { truth(cells, ink: ink, scrim: scrim, at: $0) >= LampPresentationBackdrop.targetContrast + slack }
    }

    /// A random solve. Three in five are built as a valley: black words, a
    /// hue that reads bare but not at a half of the scrim or at the cover
    /// drawn for a half, beside a darker one that needs less than a half,
    /// so the covers that read are not one run and a search that halved
    /// its way skips the least. The rest are random cells, of one colour or
    /// several, in a random ink.
    static func leastCase(_ random: inout Seeded, name: String) -> LeastCase {
        let target = LampPresentationBackdrop.targetContrast
        let valley = random.chance(0.6)
        let ink = valley || random.chance(0.5) ? RGB(0, 0, 0) : RGB(random.hue()[...])
        // A scrim the ink only just reads on, where a valley is likeliest.
        var scrim = RGB(random.hue()[...])
        for _ in 0..<40 where !(target...(valley ? 7 : 21)).contains(Truth.contrast(ink, scrim)) { scrim = RGB(random.hue()[...]) }
        let form: LampPresentationFrameBacking.Form? = random.chance(0.6) ? nil : [.auto, .shade, .plate][random.below(3)]
        let floor: Double? = form != nil && random.chance(0.4) ? Double(random.below(60)) / 100 : nil
        let drawn: (Double) -> Double = form.map { form in
            { LampPresentationBackdrop.drawnCover(need: $0, form: form, floor: floor) }
        } ?? { $0 > 0 ? min(1, $0 + LampPresentationBackdrop.coverMargin) : 0 }
        let formName = form.map { "a \($0.rawValue) frame, floor \(floor.map { "\($0)" } ?? "none")" } ?? "a layout band"
        func one(_ hue: [UInt8]) -> [UInt8] { (0..<9).flatMap { _ in hue } }
        var cells: [[UInt8]] = []
        var built = false
        if valley {
            // A single colour at a cover, at it and at the cover drawn.
            func reads(_ hue: [UInt8], _ need: Double) -> Bool {
                [need, drawn(need)].allSatisfy { Truth.contrast(ink, Truth.laid(RGB(hue[...]), under: [Layer(color: scrim, opacity: $0)])) >= target }
            }
            // The scrim darkened until it first fails bare: the needy hue
            // that needs least.
            let needy = stride(from: 0.98, to: 0.2, by: -0.02).lazy.map { shade in
                [scrim.r, scrim.g, scrim.b].map { UInt8(($0 * shade * 255).rounded()) }
            }.first { !reads($0, 0) }
            let least = needy.flatMap { hue in (1..<40).first { reads(hue, Double($0) / 100) } }.map { Double($0) / 100 }
            var low = random.hue()
            for _ in 0..<60 {
                if let least, reads(low, 0), reads(low, least), !reads(low, 0.5) {
                    built = true
                    break
                }
                low = random.hue()
            }
            if built, let needy {
                cells = Array(repeating: one(needy), count: random.within(1...3)) + Array(repeating: one(low), count: random.within(1...3))
            }
        }
        if !built, random.chance(0.5) {
            cells = (0..<random.within(1...8)).map { _ in one(random.hue()) }
        } else if !built {
            cells = (0..<random.within(1...8)).map { _ in
                let hues = (0..<random.within(1...3)).map { _ in random.hue() }
                return (0..<9).flatMap { index in hues[index < hues.count ? index : random.below(hues.count)] }
            }
        }
        let exact = cells.allSatisfy { cell in (0..<9).allSatisfy { cell[$0 * 3..<$0 * 3 + 3] == cell[0..<3] } }
        return LeastCase(name: name, cells: cells, ink: ink, scrim: scrim, form: formName, drawn: drawn, exact: exact, skips: built)
    }

    /// Where `kase`'s least cover passes what the pixels fail at it or at
    /// the cover drawn for it, or, where the judge reads exactly, where a
    /// lesser hundredth reads by the truth.
    static func leastFailures(_ kase: LeastCase) -> [String] {
        let made = CellCase(
            name: kase.name, cells: kase.cells, ink: kase.ink, cover: kase.scrim, opacity: 0,
            directWash: Layer(color: kase.scrim, opacity: 0.01)
        )
        let cells = judged(made, .sampled).cells
        let ink = kase.ink.color, scrim = kase.scrim.color
        let least = LampPresentationBackdrop.leastScrim(for: ink, over: cells, scrim: scrim, drawn: kase.drawn)
        let said = "\(kase.name): ink \(kase.ink.hex), scrim \(kase.scrim.hex), \(kase.form), cells "
            + kase.cells.prefix(3).map(hues).joined(separator: "; ")
        var failures: [String] = []
        // At 1 the solve may mean only that nothing reads.
        let claims = least < 1 || [1, kase.drawn(1)].allSatisfy {
            LampPresentationBackdrop.reads(ink, over: cells, scrim: scrim, opacity: $0)
        }
        if claims, !truthReads(made.distinct, ink: kase.ink, scrim: kase.scrim, need: least, drawn: kase.drawn, slack: -1e-9) {
            failures.append("\(said): least \(least), where the pixels give "
                + "\(truth(made.distinct, ink: kase.ink, scrim: kase.scrim, at: least)) and "
                + "\(truth(made.distinct, ink: kase.ink, scrim: kase.scrim, at: kase.drawn(least))) drawn")
        }
        if kase.exact, let lesser = (0..<Int((least * 100).rounded())).first(where: {
            truthReads(made.distinct, ink: kase.ink, scrim: kase.scrim, need: Double($0) / 100, drawn: kase.drawn, slack: 1e-9)
        }) {
            failures.append("\(said): least \(least), where the pixels read at \(Double(lesser) / 100)")
        }
        return failures
    }

    static let leastCases = 60

    /// Random solves, many built so a cover reads below one that doesn't:
    /// the least found reads by the pixels, at itself and at the cover
    /// drawn, and where the judge reads exactly no lesser hundredth does.
    @Test(arguments: seeds)
    func theLeastCoverReadsAndIsLeast(seed: UInt64) {
        var failures: [String] = []
        var skipping = 0, exact = 0
        for index in 0..<Self.leastCases {
            var random = Seeded(seed: seed, case: index)
            let kase = Self.leastCase(&random, name: "seed \(seed) solve \(index)")
            failures += Self.leastFailures(kase)
            if kase.exact { exact += 1 }
            if kase.skips { skipping += 1 }
        }
        for failure in failures.prefix(3) { Issue.record(Comment(rawValue: failure)) }
        #expect(failures.isEmpty, "\(failures.count) of \(Self.leastCases) solves failed")
        #expect(exact >= Self.leastCases / 2 && skipping >= Self.leastCases / 3, "\(exact) exact, \(skipping) skipping")
    }

    /// Codex's solve: black over a `#F00000` shade on `#E01070` and
    /// `#A0A000`, drawn 0.14 above the need. 40% reads, at itself and at
    /// 54%; a search that halved tried 64% drawn first and ended opaque
    /// (round 6 on item 8).
    @Test func codexsSolveFindsTheLeastCover() {
        let kase = LeastCase(
            name: "Codex's solve", cells: ["#E01070", "#A0A000"].map { hex in
                let color = LampPresentationColor(hex: hex)!
                return (0..<9).flatMap { _ in [color.red, color.green, color.blue].map { UInt8(($0 * 255).rounded()) } }
            },
            ink: RGB("#000000"), scrim: RGB("#F00000"), form: "a layout band",
            drawn: { $0 > 0 ? min(1, $0 + LampPresentationBackdrop.coverMargin) : 0 }, exact: true
        )
        let failures = Self.leastFailures(kase)
        #expect(failures.isEmpty, "\(failures)")
    }

    // MARK: - Treatments

    /// The treatment's grid: 90 rows, as the sampler reads, so every cell
    /// under a block lies within the 36 units the canvas pads a band by,
    /// at its full strength; fewer rows put judged cells in the band's
    /// fade. Columns don't touch the fade, and fewer are quicker.
    nonisolated static let gridColumns = 32, gridRows = 90
    /// The slide in design units, as the canvas lays a band.
    nonisolated static let slide = CGSize(width: 1_600, height: 900)

    /// A picture, the blocks of words over it, and how they are laid.
    struct Scene {
        var name: String
        var theme: LampPresentationTheme
        /// Fractions of the slide, one a block.
        var regions: [CGRect]
        var laidOut: Bool
        /// Each block cell's nine pixels, row by row of a three by three;
        /// every other cell is `ground` throughout.
        var pixels: [Int: [RGB]]
        var ground: RGB
        /// What it was built to reach, if anything: a frame or a band whose
        /// cover lands in a neighbour's valley, or a partial band that does.
        var built: String?

        /// As the judge reads it: a cell of one colour exactly, a cell of
        /// several between its corners.
        var picture: LampPresentationBackdrop {
            typealias Cell = LampPresentationBackdrop.Cell
            var cells = Array(repeating: Cell(darkest: ground.color, lightest: ground.color), count: gridColumns * gridRows)
            for (index, pixels) in pixels {
                let colors = pixels.map(\.color)
                let darkest = colors.min { $0.luminance < $1.luminance }!, lightest = colors.max { $0.luminance < $1.luminance }!
                cells[index] = Cell(
                    darkest: darkest, lightest: lightest,
                    floor: .init(red: colors.map(\.red).min()!, green: colors.map(\.green).min()!, blue: colors.map(\.blue).min()!),
                    ceiling: .init(red: colors.map(\.red).max()!, green: colors.map(\.green).max()!, blue: colors.map(\.blue).max()!)
                )
            }
            return LampPresentationBackdrop(columns: gridColumns, rows: gridRows, cells: cells)
        }

        /// The truth's figure for `ink` over the cells `region` touches,
        /// found by intersecting it with every cell, with `scrim` laid at
        /// the strength `cover` gives each pixel's height in design units.
        func truth(_ region: CGRect, ink: RGB, scrim: RGB, cover: (Double) -> Double) -> Double {
            let luminance = Truth.luminance(ink)
            var figures: [Double] = []
            // Every cell `touched(by:)` finds, row by row.
            for row in 0..<gridRows {
                guard region.minY * Double(gridRows) < Double(row + 1), region.maxY * Double(gridRows) > Double(row) else { continue }
                for column in 0..<gridColumns {
                    guard region.minX * Double(gridColumns) < Double(column + 1), region.maxX * Double(gridColumns) > Double(column)
                    else { continue }
                    let cell = pixels[row * gridColumns + column] ?? Array(repeating: ground, count: 9)
                    var least = Double.infinity
                    for line in 0..<3 {
                        let y = (Double(row) + (Double(line) + 0.5) / 3) * slide.height / Double(gridRows)
                        let layers = [Layer(color: scrim, opacity: cover(y))]
                        for (offset, pixel) in cell[(line * 3)..<(line * 3 + 3)].enumerated()
                        where offset == 0 || pixel != cell[line * 3 + offset - 1] {
                            least = min(least, Truth.contrast(luminance, Truth.luminance(Truth.laid(pixel, under: layers))))
                        }
                    }
                    figures.append(least)
                }
            }
            return Truth.block(figures)
        }
    }

    /// The cells of the treatment's grid `region` overlaps, found by
    /// intersecting it with each, not by the judge's rounding.
    static func touched(by region: CGRect) -> [Int] {
        (0..<(gridColumns * gridRows)).filter { index in
            let column = Double(index % gridColumns), row = Double(index / gridColumns)
            return region.minX * Double(gridColumns) < column + 1 && region.maxX * Double(gridColumns) > column
                && region.minY * Double(gridRows) < row + 1 && region.maxY * Double(gridRows) > row
        }
    }

    /// The canvas's cover at each height down the slide, in design units,
    /// for `shown` of `regions` with the needs `strengths`: its bands and
    /// their fades, as it draws them, the gradient followed between stops.
    static func layoutCover(_ regions: [CGRect], strengths: [Double], shown: [Int]) -> (Double) -> Double {
        let frames = shown.map {
            CGRect(x: regions[$0].minX * slide.width, y: regions[$0].minY * slide.height,
                   width: regions[$0].width * slide.width, height: regions[$0].height * slide.height)
        }
        let joined = LampPresentationSlideCanvas.bands(joining: frames, strengths: shown.map { strengths[$0] }, within: 2 * 36 + 90)
        let stops = LampPresentationSlideCanvas.profile(
            around: joined.frames, strengths: joined.strengths.map(LampPresentationSlideCanvas.drawnStrength),
            pad: 36, feather: 90, height: slide.height
        )
        return { y in
            let at = y / slide.height
            guard let last = stops.last, at < last.location else { return stops.last?.strength ?? 0 }
            guard at > stops[0].location else { return stops[0].strength }
            // The first stop at or past `at`, by halving.
            var (lower, after) = (0, stops.count - 1)
            while lower < after {
                let middle = (lower + after) / 2
                if stops[middle].location >= at { after = middle } else { lower = middle + 1 }
            }
            let (low, high) = (stops[after - 1], stops[after])
            let span = high.location - low.location
            return span > 0 ? low.strength + (high.strength - low.strength) * (at - low.location) / span : high.strength
        }
    }

    /// What one scene's treatment says and what its pixels give: where the
    /// cover it draws short of whole doesn't read, at every reveal subset
    /// on a laid-out slide; where its numbers, at its own opacities and at
    /// the cover drawn for each subset shown, pass the truth; and where an
    /// accent it kept doesn't read at what is drawn.
    static func treatmentFailures(_ scene: Scene, census: inout TreatmentCensus) -> [String] {
        let treatment = scene.picture.treatment(for: scene.regions, theme: scene.theme, laidOut: scene.laidOut)
        guard let ink = LampPresentationColor(hex: treatment.text).map({ RGB($0.red, $0.green, $0.blue) }),
              let scrim = LampPresentationColor(hex: treatment.scrim).map({ RGB($0.red, $0.green, $0.blue) })
        else { return ["\(scene.name): no colours in \(treatment)"] }
        let accent = LampPresentationColor(hex: treatment.accent).map { RGB($0.red, $0.green, $0.blue) }
        let keptAccent = accent != nil && treatment.accent == scene.theme.accentColor && treatment.accent != treatment.text
        let target = LampPresentationBackdrop.targetContrast
        let said = "\(scene.name): ink \(treatment.text) on \(treatment.scrim), "
            + "\(scene.laidOut ? "laid out" : "a frame") over " + scene.regions.map { region in
                Set(touched(by: region).compactMap { scene.pixels[$0]?.first?.hex }).sorted().prefix(3).joined(separator: " ")
            }.joined(separator: "; ")
        var failures: [String] = []
        func uniform(_ opacity: Double) -> (Double) -> Double { { _ in opacity } }
        // A block's figure depends only on the cover at its own pixel rows,
        // which reveal subsets that split a band elsewhere leave alone.
        var known: [[Double]: Double] = [:]
        func figure(_ block: Int, _ cover: (Double) -> Double, in color: RGB? = nil) -> Double {
            let region = scene.regions[block]
            let rows = (0..<gridRows).filter {
                region.minY * Double(gridRows) < Double($0 + 1) && region.maxY * Double(gridRows) > Double($0)
            }
            var key: [Double] = [Double(block), color == nil ? 0 : 1]
            for row in rows {
                for line in 0..<3 { key.append(cover((Double(row) + (Double(line) + 0.5) / 3) * slide.height / Double(gridRows))) }
            }
            if let figure = known[key] { return figure }
            let figure = scene.truth(region, ink: color ?? ink, scrim: scrim, cover: cover)
            known[key] = figure
            return figure
        }
        let blocks = scene.regions.indices
        // Its numbers: at the needs, and at the covers drawn.
        let atNeeds = blocks.map { figure($0, uniform(treatment.scrimOpacities[$0])) }.min() ?? .infinity
        if treatment.contrast > atNeeds * (1 + 1e-9) {
            failures.append("\(said): contrast \(treatment.contrast) at the needs \(treatment.scrimOpacities), where the pixels give \(atNeeds)")
        }
        let atDrawn = blocks.map { block in
            min(figure(block, uniform(treatment.judgedOpacities[block])), figure(block, uniform(treatment.judgedLeastOpacities[block])))
        }.min() ?? .infinity
        if treatment.drawnContrast > atDrawn * (1 + 1e-9) {
            failures.append("\(said): drawn contrast \(treatment.drawnContrast) at \(treatment.judgedOpacities), where the pixels give \(atDrawn)")
        }
        // The cover promise, at each subset a reveal may show.
        let subsets = scene.laidOut ? (1..<(1 << blocks.count)).map { mask in blocks.filter { mask & (1 << $0) != 0 } } : [Array(blocks)]
        for shown in subsets {
            let cover = scene.laidOut
                ? layoutCover(scene.regions, strengths: treatment.scrimOpacities, shown: shown)
                : uniform(treatment.drawnOpacity)
            // What the shown blocks read at under the cover drawn for
            // them, by their pixels, is no less than what the treatment
            // says is drawn: each member of a band is judged at the band's
            // whole strength, so hiding blocks only splits it.
            let figures = shown.map { figure($0, cover) }
            if let least = figures.min(), treatment.drawnContrast > least * (1 + 1e-9) {
                failures.append("\(said): drawn contrast \(treatment.drawnContrast), where the cover drawn for \(shown) gives \(least)")
            }
            for (position, block) in shown.enumerated() {
                let region = scene.regions[block]
                let strongest = stride(from: region.minY * slide.height - 10, through: region.maxY * slide.height + 10, by: 1).map(cover).max() ?? 0
                if strongest < 1 - 1e-9 {
                    census.promised += 1
                    if shown.count > 1, shown.count < blocks.count { census.partial += 1 }
                    let found = figures[position]
                    if found < target - 1e-9 {
                        failures.append("\(said): block \(block) of \(shown) drawn at \(strongest) reads \(found) by its pixels")
                    }
                }
                if keptAccent, let accent {
                    let found = figure(block, cover, in: accent)
                    if found < LampPresentationBackdrop.accentContrast - 1e-9 {
                        failures.append("\(said): accent \(treatment.accent) kept, block \(block) of \(shown) at \(strongest) reads \(found)")
                    }
                }
            }
        }
        if let built = scene.built { census.reached[built, default: 0] += 1 }
        return failures
    }

    struct TreatmentCensus {
        var promised = 0, partial = 0
        var reached: [String: Int] = [:]
    }

    /// A random scene. Most are built as a valley: dark words on a
    /// saturated scrim they only just read on; blocks over the scrim
    /// darkened until it fails bare, which need some of it; and a block over
    /// a hue that reads bare and falls short at the cover a neighbour's need
    /// draws. That one construction serves a frame's one cover, a band's,
    /// and, with two needy blocks, a band shown in part. The rest are
    /// random blocks in a random theme, laid out or not.
    static func scene(_ random: inout Seeded, name: String) -> Scene {
        let target = LampPresentationBackdrop.targetContrast
        let kinds = ["a frame's cover", "a band", "a partial band", "random"]
        let kind = kinds[random.below(kinds.count)]
        let laidOut = kind == "a band" || kind == "a partial band" || (kind == "random" && random.chance(0.5))
        // Blocks two to eight cells wide and one to three tall, their edges
        // off the cell grid so the judge's rounding and the truth's
        // intersection agree; on a laid-out slide close enough to share a
        // band, on a frame anywhere below one another.
        let count = kind == "a partial band" ? 3 : kind == "random" ? random.within(1...3) : random.within(2...3)
        var regions: [CGRect] = []
        var row = random.within(4...20)
        for _ in 0..<count {
            let width = random.within(2...8), height = random.within(1...3), column = random.within(0...(gridColumns - width))
            regions.append(CGRect(
                x: (Double(column) + 0.3) / Double(gridColumns), y: (Double(row) + 0.3) / Double(gridRows),
                width: (Double(width) - 0.6) / Double(gridColumns), height: (Double(height) - 0.6) / Double(gridRows)
            ))
            // Within a band any two blocks are close enough to join with
            // the third hidden: their gaps and the middle block together
            // stay under the canvas's 162 units.
            row += height + (laidOut && kind != "random" ? random.within(1...5) : random.within(1...24))
        }
        regions = regions.filter { $0.maxY < 1 }
        if kind == "random" {
            let themes = LampPresentationTheme.builtIn + [LampPresentationTheme(
                id: "chromatic", backgroundColor: RGB(random.hue()[...]).hex, foregroundColor: RGB(random.hue()[...]).hex,
                accentColor: RGB(random.hue()[...]).hex
            )]
            var pixels: [Int: [RGB]] = [:]
            for region in regions {
                let hues = (0..<random.within(1...3)).map { _ in RGB(random.hue()[...]) }
                for index in touched(by: region) {
                    pixels[index] = random.chance(0.5) ? Array(repeating: hues[random.below(hues.count)], count: 9)
                        : (0..<9).map { _ in hues[random.below(hues.count)] }
                }
            }
            return Scene(
                name: name, theme: themes[random.below(themes.count)], regions: regions, laidOut: laidOut,
                pixels: pixels, ground: RGB(random.hue()[...]), built: nil
            )
        }
        let ink = random.chance(0.5) ? RGB(0, 0, 0) : RGB(Double(random.below(40)) / 255, Double(random.below(40)) / 255, Double(random.below(40)) / 255)
        var scrim = RGB(random.hue()[...])
        for _ in 0..<60 where !(target...6).contains(Truth.contrast(ink, scrim)) { scrim = RGB(random.hue()[...]) }
        func reads(_ hue: RGB, _ opacity: Double) -> Bool {
            Truth.contrast(ink, Truth.laid(hue, under: [Layer(color: scrim, opacity: opacity)])) >= target
        }
        let drawn = { (need: Double) in need > 0 ? min(1, need + LampPresentationBackdrop.coverMargin) : 0 }
        func need(_ hue: RGB) -> Double {
            (0...100).map { Double($0) / 100 }.first { reads(hue, $0) && reads(hue, drawn($0)) } ?? 1
        }
        // The scrim darkened by steps: the first that fails bare needs
        // least, and each further step more.
        let darker = stride(from: 0.98, to: 0.2, by: -0.02).map { RGB(scrim.r * $0, scrim.g * $0, scrim.b * $0) }
        let first = darker.firstIndex { !reads($0, 0) } ?? 0
        let needy = darker[first..<min(first + 8, darker.count)].map { (hue: $0, need: need($0)) }.filter { $0.need < 1 }
        // A hue reading bare that falls short where a needy block's cover
        // lands: for a partial band at a shallow block's, and not at a
        // deeper one's own need or cover, so only a band shown in part
        // draws it.
        var hues: [RGB] = []
        for _ in 0..<200 where hues.isEmpty {
            let valley = RGB(random.hue()[...])
            guard reads(valley, 0) else { continue }
            let order = needy.shuffled(using: &random)
            if kind == "a partial band" {
                for shallow in order where !reads(valley, drawn(shallow.need)) {
                    if let deep = order.first(where: { $0.need > shallow.need && reads(valley, $0.need) && reads(valley, drawn($0.need)) }) {
                        hues = [deep.hue, shallow.hue, valley]
                        break
                    }
                }
            } else if let deep = order.first(where: { !reads(valley, drawn($0.need)) }) {
                hues = [deep.hue, valley] + (order.first.map { [$0.hue] } ?? [])
            }
        }
        let fits = !hues.isEmpty
        if !fits { hues = needy.prefix(regions.count).map(\.hue) }
        let order = regions.indices.shuffled(using: &random)
        var pixels: [Int: [RGB]] = [:]
        for (position, block) in order.enumerated() where position < hues.count {
            for index in touched(by: regions[block]) { pixels[index] = Array(repeating: hues[position], count: 9) }
        }
        let theme = LampPresentationTheme(
            id: "valley", backgroundColor: scrim.hex, foregroundColor: ink.hex, accentColor: RGB(random.hue()[...]).hex
        )
        return Scene(
            name: name, theme: theme, regions: regions, laidOut: laidOut, pixels: pixels, ground: scrim,
            built: fits && regions.count >= (kind == "a partial band" ? 3 : 2) ? kind : nil
        )
    }

    static let treatmentCases = 20

    /// Random scenes, most built so a neighbour's cover lands in a block's
    /// valley: wherever the cover drawn stops short of whole, at every
    /// subset a reveal shows, the words read by their pixels; the
    /// treatment's numbers are no better than the pixels'; and an accent
    /// kept reads at what is drawn.
    @Test(arguments: seeds)
    func everyCoverDrawnShortOfWholeReadsByThePixels(seed: UInt64) {
        var census = TreatmentCensus()
        var failures: [String] = []
        for index in 0..<Self.treatmentCases {
            var random = Seeded(seed: seed, case: index)
            let scene = Self.scene(&random, name: "seed \(seed) scene \(index)")
            failures += Self.treatmentFailures(scene, census: &census)
        }
        for failure in failures.prefix(3) { Issue.record(Comment(rawValue: failure)) }
        #expect(failures.isEmpty, "\(failures.count) failures over \(Self.treatmentCases) scenes")
        #expect(["a frame's cover", "a band", "a partial band"].allSatisfy { census.reached[$0, default: 0] > 0 } && census.partial > 0,
                "\(census)")
    }

    /// Codex's picture on the treatment's grid: black words on red, the top
    /// half `#1674F9`, which reads 4.90:1 bare and 3.25:1 under 30% red,
    /// the bottom half `#E3054C`, which needs a little red. Laid out, the
    /// top block shared the bottom's band (round 7 on item 8); as a frame,
    /// its one cover (round 5). Codex's bottom cells also held `#80A51B`,
    /// whose corners with the red now ask nearly a whole cover, which the
    /// blue reads under.
    @Test(arguments: [true, false])
    func codexsPictureReadsUnderTheCoverDrawn(laidOut: Bool) {
        let blue = RGB("#1674F9"), red = RGB("#E3054C")
        var pixels: [Int: [RGB]] = [:]
        for index in 0..<(Self.gridColumns * Self.gridRows) {
            pixels[index] = index / Self.gridColumns < Self.gridRows / 2
                ? Array(repeating: blue, count: 9) : Array(repeating: red, count: 9)
        }
        let scene = Scene(
            name: "Codex's picture", theme: LampPresentationTheme(
                id: "red", backgroundColor: "#FF0000", foregroundColor: "#000000", accentColor: "#000000"
            ),
            regions: [CGRect(x: 0.11, y: 0.405, width: 0.07, height: 0.06), CGRect(x: 0.11, y: 0.505, width: 0.07, height: 0.08)],
            laidOut: laidOut, pixels: pixels, ground: blue, built: nil
        )
        var census = TreatmentCensus()
        let failures = Self.treatmentFailures(scene, census: &census)
        #expect(failures.isEmpty, "\(failures)")
    }

    // MARK: - Pixel grain

    /// A design's still, read unsoftened at its own pixels and drawn at
    /// another size.
    struct Still {
        var name: String
        var width: Int, height: Int
        /// Cells across, 90 down: fewer than a slide's 160, since the
        /// judge's Debug reading costs some 0.13 s at 160, and a cell's
        /// corners are read the same however many there are.
        var columns: Int
        /// Row by row from the top left.
        var pixels: [RGB]
        var image: CGImage
        /// The two hues that each read on the ink and blend to one that
        /// doesn't, and a third.
        var palette: [RGB]
    }

    /// A still `perCell` pixels a cell across `columns` cells and 90 down, of
    /// runs of its palette's hues across and down, a pixel to three cells
    /// long, the two that blend short taking turns, so a cell holds a run's
    /// edge or lies wholly in one with another two pixels past it. Without
    /// runs every cell's corners, and the apron's, are black and white, and
    /// the judge reads every cell 1:1.
    static func still(_ random: inout Seeded, name: String, ink: RGB, perCell: Double, columns: Int) throws -> Still {
        let width = Int(Double(columns) * perCell), height = Int(90 * perCell)
        let target = LampPresentationBackdrop.targetContrast
        var pair = (RGB(random.hue()[...]), RGB(random.hue()[...]))
        for _ in 0..<400 {
            let blend = RGB((pair.0.r + pair.1.r) / 2, (pair.0.g + pair.1.g) / 2, (pair.0.b + pair.1.b) / 2)
            if Truth.contrast(ink, pair.0) >= target, Truth.contrast(ink, pair.1) >= target, Truth.contrast(ink, blend) < target { break }
            pair = (RGB(random.hue()[...]), RGB(random.hue()[...]))
        }
        let palette = [pair.0, pair.1, RGB(random.hue()[...])]
        func runs(_ length: Int) -> [Int] {
            var edges: [Int] = [0]
            while edges.last! < length {
                let run = random.chance(0.3) ? 1 : random.within(1...Int(3 * perCell * 3))
                edges.append(min(edges.last! + run, length))
            }
            return edges
        }
        let across = runs(width), down = runs(height)
        var hues: [[Int]] = []
        for row in 0..<(down.count - 1) {
            hues.append((0..<(across.count - 1)).map { column in random.chance(0.1) ? 2 : (row + column) % 2 })
        }
        var pixels = [RGB](repeating: palette[0], count: width * height)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<(down.count - 1) {
            for column in 0..<(across.count - 1) {
                let hue = palette[hues[row][column]]
                for y in down[row]..<down[row + 1] {
                    for x in across[column]..<across[column + 1] {
                        pixels[y * width + x] = hue
                        let offset = (y * width + x) * 4
                        (bytes[offset], bytes[offset + 1], bytes[offset + 2]) = (
                            UInt8((hue.r * 255).rounded()), UInt8((hue.g * 255).rounded()), UInt8((hue.b * 255).rounded())
                        )
                    }
                }
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        return Still(name: name, width: width, height: height, columns: columns, pixels: pixels, image: image, palette: palette)
    }

    /// `still` drawn `scale` times its size through a triangle filter, as
    /// a resize blends neighbouring pixels in sRGB: each drawn pixel whose
    /// centre lies in `columns` and `rows` of its cells, by cell.
    /// The filter reaches a pixel each way, or 1/`scale` shrinking. A
    /// filter with negative lobes, which can overshoot, isn't modelled.
    static func drawn(_ still: Still, scale: Double, columns: Range<Int>, rows: Range<Int>) -> [Int: [RGB]] {
        let drawnWidth = max(Int((Double(still.width) * scale).rounded()), 1)
        let drawnHeight = max(Int((Double(still.height) * scale).rounded()), 1)
        let (sx, sy) = (Double(drawnWidth) / Double(still.width), Double(drawnHeight) / Double(still.height))
        func taps(_ at: Int, _ factor: Double, _ count: Int) -> [(index: Int, weight: Double)] {
            let centre = (Double(at) + 0.5) / factor, reach = max(1, 1 / factor)
            var taps: [(Int, Double)] = []
            for index in Int((centre - reach - 1).rounded(.down))...Int((centre + reach).rounded(.up)) where (0..<count).contains(index) {
                let weight = 1 - abs(Double(index) + 0.5 - centre) / reach
                if weight > 0 { taps.append((index, weight)) }
            }
            let total = taps.reduce(0) { $0 + $1.1 }
            return taps.map { ($0.0, $0.1 / total) }
        }
        let xs = (0..<drawnWidth).filter { columns.contains(Int((Double($0) + 0.5) / Double(drawnWidth) * Double(still.columns))) }
        let ys = (0..<drawnHeight).filter { rows.contains(Int((Double($0) + 0.5) / Double(drawnHeight) * 90)) }
        let across = Dictionary(uniqueKeysWithValues: xs.map { ($0, taps($0, sx, still.width)) })
        var cells: [Int: [RGB]] = [:]
        for y in ys {
            let down = taps(y, sy, still.height)
            let row = Int((Double(y) + 0.5) / Double(drawnHeight) * 90)
            for x in xs {
                var (r, g, b) = (0.0, 0.0, 0.0)
                for (j, wy) in down {
                    for (i, wx) in across[x]! {
                        let p = still.pixels[j * still.width + i]
                        r += p.r * wx * wy
                        g += p.g * wx * wy
                        b += p.b * wx * wy
                    }
                }
                cells[row * still.columns + Int((Double(x) + 0.5) / Double(drawnWidth) * Double(still.columns)), default: []]
                    .append(RGB(r, g, b))
            }
        }
        return cells
    }

    /// A cell's own pixels, those whose area its span of the still covers,
    /// no apron: what a resize could blend only within.
    static func own(_ still: Still, column: Int, row: Int) -> [RGB] {
        let (perX, perY) = (Double(still.width) / Double(still.columns), Double(still.height) / 90)
        var pixels: [RGB] = []
        for y in Int((Double(row) * perY).rounded(.down))..<Int((Double(row + 1) * perY).rounded(.up)) {
            for x in Int((Double(column) * perX).rounded(.down))..<Int((Double(column + 1) * perX).rounded(.up)) {
                pixels.append(still.pixels[y * still.width + x])
            }
        }
        return pixels
    }

    struct GrainCensus {
        /// Cells a resize read worse than any pixel of their own, by a
        /// blend within them; and by one reaching in across their edge, the
        /// cell's own pixels one hue.
        var within = 0, across = 0
    }

    /// Where `read`, the unsoftened reading of `still`, under `cover`,
    /// passes a cell of `window` whose drawn pixels at `scale` fail.
    static func grainFailures(
        _ still: Still, read: LampPresentationBackdrop, ink: RGB, scale: Double, cover: Layer?,
        window: (columns: Range<Int>, rows: Range<Int>), census: inout GrainCensus
    ) -> [String] {
        let laid = cover.map { [$0] } ?? []
        let luminance = Truth.luminance(ink)
        let scrim = cover?.color ?? RGB(0, 0, 0)
        var failures: [String] = []
        for (index, pixels) in drawn(still, scale: scale, columns: window.columns, rows: window.rows).sorted(by: { $0.key < $1.key }) {
            let truth = Truth.cell(pixels, ink: luminance, under: laid)
            let own = own(still, column: index % still.columns, row: index / still.columns)
            if truth < Truth.cell(own, ink: luminance, under: laid) - 1e-9 {
                if Set(own.map(\.hex)).count > 1 { census.within += 1 } else { census.across += 1 }
            }
            let cell = [read.cells[index]]
            let contrast = LampPresentationBackdrop.contrast(of: ink.color, over: cell, scrim: scrim.color, opacity: cover?.opacity ?? 0)
            let reads = LampPresentationBackdrop.reads(
                ink.color, over: cell, scrim: scrim.color, opacity: cover?.opacity ?? 0, target: truth + 1e-6
            )
            guard contrast > truth * (1 + 1e-9) || reads else { continue }
            failures.append(
                "\(still.name) drawn at \(scale), cell \(index % still.columns), \(index / still.columns): "
                    + (reads ? "reads at \(truth + 1e-6)" : "judged \(contrast)") + " where its drawn pixels give \(truth). "
                    + "Ink \(ink.hex), cover \(describe(cover)), hues \(still.palette.map(\.hex).joined(separator: " "))"
            )
        }
        return failures
    }

    /// `still` read unsoftened, at its own pixels, as a design's still is.
    static func unsoftened(_ still: Still) throws -> LampPresentationBackdrop {
        try #require(LampPresentationBackdropSampler.unsoftened(
            still.image, shown: CGRect(x: 0, y: 0, width: still.width, height: still.height), columns: still.columns
        ))
    }

    /// A random still a seed, read unsoftened and drawn once bare at a half
    /// to three quarters of its size and once under a cover at a half to
    /// twice: no cell reads better
    /// than the pixels a resize draws in it, blended within it or across
    /// its edge.
    @Test(arguments: seeds)
    func anUnsoftenedCellReadsNoBetterThanItsStillDrawnAtAnotherSize(seed: UInt64) throws {
        var census = GrainCensus()
        var failures: [String] = []
        var random = Seeded(seed: seed, case: 0)
        let ink = random.chance(0.8) ? RGB(0, 0, 0) : RGB(random.hue()[...])
        let perCell = [2, 2.5, 3, 3.5, 4][random.below(5)]
        let still = try Self.still(&random, name: "seed \(seed)'s still, \(perCell) a cell", ink: ink, perCell: perCell, columns: 40)
        let read = try Self.unsoftened(still)
        for covered in [false, true] {
            // Bare, shrunk to between a half and three quarters, where a
            // resize reaches into the apron's second pixel; covered, at
            // anything from a half to twice.
            var scale = covered ? 0.5 + random.unit() * 1.5 : 0.5 + random.unit() * 0.25
            if abs(scale - 1) < 0.05 { scale += 0.1 }
            let cover = covered ? Layer(color: RGB(random.hue()[...]), opacity: 0.1 + random.unit() * 0.8) : nil
            let row = random.below(90 - 6)
            failures += Self.grainFailures(
                still, read: read, ink: ink, scale: scale, cover: cover, window: (0..<still.columns, row..<(row + 6)), census: &census
            )
        }
        for failure in failures.prefix(3) { Issue.record(Comment(rawValue: failure)) }
        #expect(failures.isEmpty, "\(failures.count) cells failed")
        #expect(census.within > 0 && census.across > 0, "\(census)")
    }

    /// Codex's stills, two pixels a cell, black words: `#FF0000` and
    /// `#009500`, each 5.25:1, in columns a pixel wide, whose half blend
    /// reads 2.90:1 (round 8 on item 8); in stripes a cell wide, which a
    /// resize blends at their edges (round 9); and in stripes five cells
    /// wide, for the apron's limit; and red with a green column every six
    /// pixels, so some red cells have green two pixels past their edge.
    /// Drawn at three quarters, and the last at 0.55, which reaches it,
    /// bare and under a tenth of red, no cell reads better than its pixels. Drawn at a quarter or a fifth, as a
    /// thumbnail draws a slide, a resize reaches past the two pixels each
    /// cell's corners take in, and a cell in a stripe reads better than
    /// what is blended into it: a known limit, kept since no one reads a
    /// slide's words at that size.
    @Test func codexsStripesReadNoBetterThanTheirPixelsAtTheSizesASlideIsShown() throws {
        let red = RGB("#FF0000"), green = RGB("#009500"), black = RGB(0, 0, 0)
        let width = 156, height = 180
        var pixels = [RGB](repeating: red, count: width * height)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let stripe = x < 40 ? x : x < 80 ? x / 2 : x / 10
                let hue = x < 120 ? (stripe % 2 == 0 ? red : green) : (x % 6 == 0 ? green : red)
                pixels[y * width + x] = hue
                let offset = (y * width + x) * 4
                (bytes[offset], bytes[offset + 1], bytes[offset + 2]) = (hue == red ? 255 : 0, hue == red ? 0 : 0x95, 0)
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let still = Still(
            name: "Codex's stripes", width: width, height: height, columns: 78, pixels: pixels, image: image, palette: [red, green]
        )
        let read = try Self.unsoftened(still)
        var census = GrainCensus()
        let shown = Self.grainFailures(
            still, read: read, ink: black, scale: 0.75, cover: nil, window: (0..<40, 40..<46), census: &census
        )
        #expect(shown.isEmpty, "\(shown.prefix(3))")
        #expect(census.within > 0 && census.across > 0, "\(census)")
        for cover in [nil, Layer(color: red, opacity: 0.1)] {
            let halved = Self.grainFailures(
                still, read: read, ink: black, scale: 0.55, cover: cover, window: (60..<78, 40..<46), census: &census
            )
            #expect(halved.isEmpty, "\(halved.prefix(3))")
        }
        withKnownIssue("Below about a fifth of its size a resize reaches past a cell's apron of two pixels") {
            for scale in [0.25, 0.2] {
                let small = Self.grainFailures(
                    still, read: read, ink: black, scale: scale, cover: nil, window: (40..<60, 40..<46), census: &census
                )
                #expect(small.isEmpty, "at \(scale): \(small.count) cells, \(small.prefix(1))")
            }
        }
    }
}

#endif
