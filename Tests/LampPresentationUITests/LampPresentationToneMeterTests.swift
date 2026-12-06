#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// A video's range measured (record 0072): every pixel of every frame, so
/// it holds what any crop of the picture reads, widened a grey step.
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

    @Test func theRangeHoldsEveryFramesPixels() throws {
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
        // The corner's spot, which a slide-shaped crop would cut, is held;
        // and the range is the frames' own greys, widened one of the
        // eighteen steps from black to white each way and no more.
        #expect(abs(greys.lowerBound - (0.12 - 1.0 / 18)) < 0.003)
        #expect(abs(greys.upperBound - (0.70 + 1.0 / 18)) < 0.003)
        #expect(LampPresentationToneMeter().range(bytes: 1) == nil)
    }

    /// A spot a few pixels across, smoothed away where the whole frame is
    /// read softened, is plain in a slide that shows a small part of it: the
    /// range holds what every such crop reads.
    @Test func theRangeHoldsWhatATightCropReads() throws {
        let width = 960, height = 540
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1))
        context.fill(CGRect(x: 700, y: 400, width: 5, height: 5))
        context.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.95, alpha: 1))
        context.fill(CGRect(x: 200, y: 100, width: 5, height: 5))
        let frame = try #require(context.makeImage())
        var meter = LampPresentationToneMeter()
        meter.add(frame)
        let greys = try #require(meter.range(bytes: 1)?.greys)
        // Slides of both shapes over the frame, and parts of it closed in on
        // each spot, as a picture in a narrow frame or a drift shows them.
        var shown: [LampPresentationBackdrop] = []
        for ratio in [LampPresentationAspectRatio.widescreen, .standard] {
            for focus in [LampPresentationFocus.centre, .init(x: 0.73, y: 0.25), .init(x: 0.21, y: 0.81)] {
                shown += [LampPresentationBackdropSampler.backdrop(from: frame, aspectRatio: ratio, focus: focus)].compactMap { $0 }
            }
        }
        // Image rows run from the top; the spots were drawn from the bottom.
        for part in [CGRect(x: 640, y: 100, width: 160, height: 90), CGRect(x: 140, y: 400, width: 160, height: 90)] {
            let cropped = try #require(frame.cropping(to: part))
            shown += [LampPresentationBackdropSampler.backdrop(from: cropped, aspectRatio: .widescreen)].compactMap { $0 }
        }
        #expect(shown.count == 8)
        var darkest = 1.0, lightest = 0.0
        for backdrop in shown {
            for cell in backdrop.cells {
                darkest = min(darkest, LampPresentationVideoRange.grey(ofLuminance: cell.darkest.luminance))
                lightest = max(lightest, LampPresentationVideoRange.grey(ofLuminance: cell.lightest.luminance))
            }
        }
        // The crops closed in on the spots see them nearly whole.
        #expect(darkest < 0.2 && lightest > 0.8)
        #expect(greys.contains(darkest) && greys.contains(lightest), "\(greys) against \(darkest)...\(lightest)")
    }

    /// Red and green, each about a mid grey, mix where the canvas softens
    /// them to a darker grey than either, since it mixes sRGB as written:
    /// the floor holds that mix, and what every crop reads.
    @Test func theFloorHoldsADarkerMixOfTwoHues() throws {
        let width = 960, height = 540
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        // Stripes of #FF0000 and #009400, eight pixels each.
        for stripe in 0..<(width / 8) {
            context.setFillColor(stripe % 2 == 0
                ? CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
                : CGColor(srgbRed: 0, green: 0x94 / 255.0, blue: 0, alpha: 1))
            context.fill(CGRect(x: stripe * 8, y: 0, width: 8, height: height))
        }
        let frame = try #require(context.makeImage())
        var meter = LampPresentationToneMeter()
        meter.add(frame)
        let greys = try #require(meter.range(bytes: 1)?.greys)
        func grey(_ colour: LampPresentationColor) -> Double { LampPresentationVideoRange.grey(ofLuminance: colour.luminance) }
        let red = LampPresentationColor(red: 1, green: 0, blue: 0)
        let green = LampPresentationColor(red: 0, green: 0x94 / 255.0, blue: 0)
        // Each alone a mid grey, and their halves mixed darker by far.
        #expect(abs(grey(red) - 0.5) < 0.02 && abs(grey(green) - 0.5) < 0.02)
        let darkestMix = (0...100).map { Double($0) / 100 }
            .map { grey(LampPresentationColor(red: $0, green: (1 - $0) * 0x94 / 255.0, blue: 0)) }.min()!
        #expect(darkestMix < 0.36)
        #expect(greys.lowerBound <= darkestMix - 1.0 / 18 + 0.002, "\(greys) against a mix of \(darkestMix)")
        // And no lower than it need be: the mix, a step down.
        #expect(greys.lowerBound >= darkestMix - 1.0 / 18 - 0.01)
        // Every crop the canvas reads of it lies inside.
        for ratio in [LampPresentationAspectRatio.widescreen, .standard] {
            let backdrop = try #require(LampPresentationBackdropSampler.backdrop(from: frame, aspectRatio: ratio))
            for cell in backdrop.cells {
                #expect(greys.contains(grey(cell.darkest)) && greys.contains(grey(cell.lightest)))
            }
        }
    }
}

#endif
