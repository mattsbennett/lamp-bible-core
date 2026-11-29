import CoreGraphics
import Foundation
import LampCore

/// Measures the greys a video shows, frame by frame (record 0072): every
/// pixel of each frame, before any softening, its darkest and lightest kept,
/// and the range they span widened a grey step each way.
///
/// The canvas reads a picture softened and in cells, and a slide may show a
/// small part of it, cropped to the slide's shape and closed in by a drift;
/// the smaller the part, the less a spot in it is smoothed away. A frame's
/// own pixels bound what any such crop reads: softening and cells only
/// average them, and an average is never lighter than its lightest pixel.
/// It can be a little darker than its darkest where two hues mix, less than
/// the step the range is widened by.
public struct LampPresentationToneMeter: Sendable {
    private var darkest = 1.0
    private var lightest = 0.0
    public private(set) var frames = 0

    public init() {}

    /// The linear light of each 8-bit sRGB level, weighted for each channel.
    private static let weighted: [[Double]] = [0.2126, 0.7152, 0.0722].map { weight in
        (0...255).map { level in
            let channel = Double(level) / 255
            let linear = channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            return weight * linear
        }
    }

    /// Reads `frame`, every pixel of it.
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
        var low = darkest, high = lightest
        var offset = 0
        while offset < pixels.count {
            let luminance = red[Int(pixels[offset])] + green[Int(pixels[offset + 1])] + blue[Int(pixels[offset + 2])]
            if luminance < low { low = luminance }
            if luminance > high { high = luminance }
            offset += 4
        }
        darkest = low
        lightest = high
        frames += 1
    }

    /// The range every frame read lies in, widened a grey step, for a file
    /// of `bytes`; nil where no frame was read.
    public func range(bytes: Int64) -> LampPresentationVideoRange? {
        guard frames > 0 else { return nil }
        return .measured(darkest: darkest, lightest: lightest, bytes: bytes)
    }
}
