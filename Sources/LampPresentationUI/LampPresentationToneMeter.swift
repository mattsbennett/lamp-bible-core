#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import LampCore

/// Measures the greys a video shows, frame by frame (record 0072), as
/// bounds on what Lamp can read of it behind words, widened a grey step
/// each way.
///
/// The canvas reads a picture softened and in cells, and a slide may show a
/// small part of it, cropped to the slide's shape and closed in by a drift.
/// Softening and scaling mix neighbouring pixels in sRGB as it is written,
/// not in light, so what any crop reads is a mix of the frames' colours,
/// weighted any way. The lightest such mix is no lighter than the lightest
/// pixel. The darkest can be darker than every pixel: red and green, each a
/// mid grey, mix to a darker one. So the floor is the darkest any mix of
/// the colours seen could be, found as a bound from below.
public struct LampPresentationToneMeter: Sendable {
    private var lightest = 0.0
    /// Every 24-bit colour seen in any frame, a bit each.
    private var seen = [UInt64](repeating: 0, count: 1 << 18)
    public private(set) var frames = 0

    public init() {}

    /// The weight of each channel in a colour's luminance.
    private static let weights = [0.2126, 0.7152, 0.0722]

    /// The linear light of each 8-bit sRGB level, weighted for each channel.
    private static let weighted: [[Double]] = weights.map { weight in
        (0...255).map { weight * linear(Double($0) / 255) }
    }

    private static func linear(_ channel: Double) -> Double {
        channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    private static func slope(_ channel: Double) -> Double {
        channel <= 0.039_28 ? 1 / 12.92 : 2.4 / 1.055 * pow((channel + 0.055) / 1.055, 1.4)
    }

    private static func luminance(_ colour: SIMD3<Double>) -> Double {
        weights[0] * linear(colour.x) + weights[1] * linear(colour.y) + weights[2] * linear(colour.z)
    }

    /// Reads `frame`, every pixel of it, as it is.
    public mutating func add(_ frame: CGImage) {
        let width = frame.width, height = frame.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return }
        let red = Self.weighted[0], green = Self.weighted[1], blue = Self.weighted[2]
        var high = lightest
        var offset = 0
        while offset < pixels.count {
            let r = Int(pixels[offset]), g = Int(pixels[offset + 1]), b = Int(pixels[offset + 2])
            let luminance = red[r] + green[g] + blue[b]
            if luminance > high { high = luminance }
            let colour = r << 16 | g << 8 | b
            seen[colour >> 6] |= 1 << UInt64(colour & 63)
            offset += 4
        }
        lightest = high
        frames += 1
    }

    /// The colours seen, each once, from 0 to 1.
    private var colours: [SIMD3<Double>] {
        var found: [SIMD3<Double>] = []
        for (index, word) in seen.enumerated() where word != 0 {
            var bits = word
            while bits != 0 {
                let colour = index << 6 | bits.trailingZeroBitCount
                bits &= bits - 1
                found.append(SIMD3(Double(colour >> 16), Double(colour >> 8 & 255), Double(colour & 255)) / 255)
            }
        }
        return found
    }

    /// The darkest luminance any mix of `colours` could have, from below.
    ///
    /// Luminance is convex in sRGB as written, so over the mixes of the
    /// colours, which are their convex hull, its tangent at any mix lies
    /// below it, and the tangent's least is at one of the colours. Each
    /// step moves toward that colour (Frank and Wolfe's method) and keeps
    /// the best of those bounds; the bound holds however far it has come.
    static func darkestMix(of colours: [SIMD3<Double>]) -> Double? {
        guard var mix = colours.min(by: { luminance($0) < luminance($1) }) else { return nil }
        var floor = 0.0
        for _ in 0..<64 {
            let here = luminance(mix)
            let gradient = SIMD3(weights[0] * slope(mix.x), weights[1] * slope(mix.y), weights[2] * slope(mix.z))
            var toward = mix
            var least = Double.infinity
            for colour in colours {
                let along = (gradient * colour).sum()
                if along < least { least = along; toward = colour }
            }
            let bound = here + least - (gradient * mix).sum()
            floor = max(floor, bound)
            guard here - bound > 1e-6 else { break }
            // The best point on the way to that colour, by halving.
            var near = 0.0, far = 1.0
            for _ in 0..<30 {
                let a = near + (far - near) / 3, b = far - (far - near) / 3
                if luminance(mix + (toward - mix) * a) < luminance(mix + (toward - mix) * b) { far = b } else { near = a }
            }
            mix += (toward - mix) * ((near + far) / 2)
        }
        return min(max(floor, 0), luminance(mix))
    }

    /// The range every frame read lies in, widened a grey step, for a file
    /// of `bytes`; nil where no frame was read.
    public func range(bytes: Int64) -> LampPresentationVideoRange? {
        guard frames > 0, let darkest = Self.darkestMix(of: colours) else { return nil }
        return .measured(darkest: darkest, lightest: lightest, bytes: bytes)
    }
}

#endif
