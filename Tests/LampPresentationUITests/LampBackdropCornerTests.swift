#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// A cover mixes each channel toward its colour, which can reorder a cell's
/// tones by luminance (record 0131; Codex, rounds 3 and 4 on item 8). Over
/// random pictures and covers, seeded, read both ways the sampler reads: a
/// softened reading keeps each cell's nine tones and is judged over them
/// covered, exactly; an unsoftened one keeps none and is judged between its
/// corners, the least and most of each channel, covered, which bound every
/// tone. Either way the judge never reads a cell better than its worst tone.
struct LampBackdropCornerTests {
    /// SplitMix64: the same pictures and covers every run.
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

    /// 480 by 270, a widescreen cell three pixels square, each pixel one of
    /// three colours chosen for its cell: tones a cover may reorder.
    static func picture(_ random: inout Seeded) throws -> (image: CGImage, bytes: [UInt8]) {
        let width = 480, height = 270
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<90 {
            for column in 0..<160 {
                let palette = (0..<3).map { _ in (random.byte(), random.byte(), random.byte()) }
                for y in (row * 3)..<(row * 3 + 3) {
                    for x in (column * 3)..<(column * 3 + 3) {
                        let tone = palette[Int(random.next() % 3)]
                        let offset = (y * width + x) * 4
                        (bytes[offset], bytes[offset + 1], bytes[offset + 2]) = tone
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
        return (image, bytes)
    }

    /// Checks `cell`'s corners against `tones` under eight random covers:
    /// each tone covered lies between the corners covered, and the judge
    /// reads the cell no better than its worst tone covered, for a random
    /// ink. Returns the first failure.
    static func check(
        _ cell: LampPresentationBackdrop.Cell, holding tones: [LampPresentationColor], _ random: inout Seeded
    ) -> String? {
        let slack = 1e-9
        for _ in 0..<8 {
            let cover = random.color(), opacity = max(random.unit(), 0.01), ink = random.color()
            let floor = cell.floor.under(cover, opacity: opacity).luminance
            let ceiling = cell.ceiling.under(cover, opacity: opacity).luminance
            let covered = tones.map { $0.under(cover, opacity: opacity) }
            if let outside = covered.first(where: { $0.luminance < floor - slack || $0.luminance > ceiling + slack }) {
                return "#\(outside.hex) outside #\(cell.floor.hex)...#\(cell.ceiling.hex) under #\(cover.hex) at \(opacity)"
            }
            // Kept, its tones are its range under the cover, exactly.
            if cell.tones != nil {
                let range = cell.range(under: cover, opacity: opacity)
                let luminances = covered.map(\.luminance)
                if abs(range.dark - luminances.min()!) > slack || abs(range.light - luminances.max()!) > slack {
                    return "range \(range) over tones \(luminances.min()!)...\(luminances.max()!) under #\(cover.hex) at \(opacity)"
                }
            }
            let judged = LampPresentationBackdrop.contrast(of: ink, over: [cell], scrim: cover, opacity: opacity)
            let worst = covered.map { LampPresentationColor.contrast(ink, $0) }.min()!
            if judged > worst + slack {
                return "#\(ink.hex) judged \(judged) over a cell whose worst gives \(worst), under #\(cover.hex) at \(opacity)"
            }
        }
        return nil
    }

    static func color(_ bytes: ArraySlice<UInt8>) -> LampPresentationColor {
        let start = bytes.startIndex
        return .init(red: Double(bytes[start]) / 255, green: Double(bytes[start + 1]) / 255, blue: Double(bytes[start + 2]) / 255)
    }

    /// Read unsoftened, at its own pixels: each cell's nine.
    @Test(arguments: [1, 2, 3])
    func anUnsoftenedCellsCornersBoundItsPixelsCovered(seed: UInt64) throws {
        var random = Seeded(state: seed)
        let (image, bytes) = try Self.picture(&random)
        let read = try #require(LampPresentationBackdropSampler.unsoftened(
            image, shown: CGRect(x: 0, y: 0, width: 480, height: 270), columns: 160
        ))
        #expect(read.samples == nil && read.cells.allSatisfy { $0.tones == nil })
        for row in 0..<90 {
            for column in 0..<160 {
                let cell = read.cells[row * 160 + column]
                var tones: [LampPresentationColor] = []
                for y in (row * 3)..<(row * 3 + 3) {
                    for x in (column * 3)..<(column * 3 + 3) {
                        let offset = (y * 480 + x) * 4
                        tones.append(Self.color(bytes[offset..<(offset + 3)]))
                    }
                }
                // Uncovered too, it is read as its corners, which bound its
                // pixels and every blend of them a resize draws (Codex, round
                // 8 on item 8).
                #expect(cell.darkest == cell.floor && cell.lightest == cell.ceiling)
                #expect(cell.darkest.luminance <= tones.map(\.luminance).min()!)
                #expect(cell.lightest.luminance >= tones.map(\.luminance).max()!)
                if let failure = Self.check(cell, holding: tones, &random) {
                    Issue.record("cell \(column), \(row): \(failure)")
                    return
                }
            }
        }
    }

    /// Read softened, from its samples; and washed, from its samples
    /// washed, and with none kept, from its corners washed.
    @Test(arguments: [1, 2, 3])
    func aSoftenedCellsCornersBoundItsSamplesCoveredAndWashed(seed: UInt64) throws {
        var random = Seeded(state: seed)
        let (image, _) = try Self.picture(&random)
        let read = try #require(LampPresentationBackdropSampler.backdrop(from: image, aspectRatio: .widescreen))
        let samples = try #require(read.samples)
        let wash = LampPresentationBackdrop.Wash(ground: random.color(), amount: max(random.unit(), 0.01))
        var bare = read
        bare.samples = nil
        #expect(samples.perCell == LampPresentationBackdrop.Cell.toneCount && read.cells.allSatisfy { $0.tones != nil })
        let readings = [
            ("softened", read, { (color: LampPresentationColor) in color }),
            ("washed", read.washed(toward: wash.ground, by: wash.amount), wash.washed),
            ("washed with no samples", bare.washed(toward: wash.ground, by: wash.amount), wash.washed),
        ]
        for (name, reading, washed) in readings {
            #expect(reading.cells.allSatisfy { ($0.tones == nil) == (name == "washed with no samples") }, "\(name)")
            for index in reading.cells.indices {
                let start = index * samples.perCell * 3
                let tones = (0..<samples.perCell).map { sample in
                    washed(Self.color(samples.rgb[(start + sample * 3)..<(start + sample * 3 + 3)]))
                }
                if let failure = Self.check(reading.cells[index], holding: tones, &random) {
                    Issue.record("\(name), cell \(index): \(failure)")
                    break
                }
            }
        }
    }
}

#endif
