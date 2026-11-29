import CoreGraphics
import Foundation
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// A video's range measured (record 0072): every frame read whole, as Lamp
/// reads a picture behind words, and the range widened a grey step.
struct LampPresentationToneMeterTests {
    /// A frame with a ramp across it from grey `from` to grey `to`, and a
    /// small block of `spot` in one corner, which a crop to the slide's
    /// shape would leave out.
    private static func frame(from: Double, to: Double, spot: Double, width: Int = 400, height: Int = 300) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for x in 0..<width {
            let grey = from + (to - from) * Double(x) / Double(width - 1)
            context.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        context.setFillColor(CGColor(srgbRed: spot, green: spot, blue: spot, alpha: 1))
        context.fill(CGRect(x: 0, y: height - 30, width: 40, height: 30))
        return try #require(context.makeImage())
    }

    @Test func theRangeHoldsEveryFramesCells() throws {
        // Ramps that drift lighter frame by frame, and a dark spot in the
        // corner of the third alone.
        let frames = try [
            Self.frame(from: 0.30, to: 0.45, spot: 0.40),
            Self.frame(from: 0.35, to: 0.55, spot: 0.45),
            Self.frame(from: 0.40, to: 0.60, spot: 0.12),
            Self.frame(from: 0.45, to: 0.70, spot: 0.55),
        ]
        var meter = LampPresentationToneMeter()
        for frame in frames { meter.add(frame) }
        #expect(meter.frames == frames.count)
        let range = try #require(meter.range(bytes: 42))
        let greys = try #require(range.greys)
        #expect(range.bytes == 42)
        var darkest = 1.0, lightest = 0.0
        for frame in frames {
            let backdrop = try #require(LampPresentationBackdropSampler.backdrop(from: frame, aspectRatio: .widescreen, whole: true))
            for cell in backdrop.cells {
                let low = LampPresentationVideoRange.grey(ofLuminance: cell.darkest.luminance)
                let high = LampPresentationVideoRange.grey(ofLuminance: cell.lightest.luminance)
                #expect(greys.contains(low) && greys.contains(high))
                darkest = min(darkest, low)
                lightest = max(lightest, high)
            }
        }
        // The corner's spot, which a slide-shaped crop would cut, is held;
        // and the range is the cells' own, widened a step and no more.
        #expect(darkest < 0.2)
        // One of the eighteen steps from black to white each way.
        #expect(abs(greys.lowerBound - (darkest - 1.0 / 18)) < 0.002)
        #expect(abs(greys.upperBound - (lightest + 1.0 / 18)) < 0.002)
        #expect(LampPresentationToneMeter().range(bytes: 1) == nil)
    }
}
