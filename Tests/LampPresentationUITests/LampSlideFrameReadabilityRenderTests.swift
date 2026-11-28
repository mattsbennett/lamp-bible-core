import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// Readability frame by frame on a composed slide (record 0064), drawn and
/// read back pixel by pixel: each frame's words in their own ink, the
/// picture covered behind them and nowhere else, a plate that hugs its
/// words, and a rule in the accent.
@MainActor
struct LampSlideFrameReadabilityRenderTests {
    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func color(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let offset = (y * width + x) * 4
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
        }

        func near(_ x: Int, _ y: Int, _ hex: String, tolerance: Int) -> Bool {
            let target = LampPresentationColor(hex: hex)!
            let c = color(x, y)
            return abs(c.r - Int(target.red * 255)) + abs(c.g - Int(target.green * 255))
                + abs(c.b - Int(target.blue * 255)) <= tolerance
        }

        /// How many pixels in `rect` (fractions of the slide) lie within
        /// `tolerance` of `hex`.
        func count(near hex: String, in rect: CGRect, tolerance: Int = 24) -> Int {
            var matches = 0
            for y in Int(rect.minY * Double(height))..<Int(rect.maxY * Double(height)) {
                for x in Int(rect.minX * Double(width))..<Int(rect.maxX * Double(width))
                where near(x, y, hex, tolerance: tolerance) {
                    matches += 1
                }
            }
            return matches
        }

        /// The bounds, in pixels, of every pixel within `tolerance` of `hex`.
        func bounds(of hex: String, tolerance: Int = 12) -> CGRect? {
            var low = (x: Int.max, y: Int.max)
            var high = (x: Int.min, y: Int.min)
            for y in 0..<height {
                for x in 0..<width where near(x, y, hex, tolerance: tolerance) {
                    low = (min(low.x, x), min(low.y, y))
                    high = (max(high.x, x), max(high.y, y))
                }
            }
            guard low.x <= high.x else { return nil }
            return CGRect(x: low.x, y: low.y, width: high.x - low.x + 1, height: high.y - low.y + 1)
        }
    }

    /// A 1,600 by 900 picture, black on the left half and white on the right.
    private func halves() throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 900))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 800, y: 0, width: 800, height: 900))
        return try write(context)
    }

    private func grey() throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        return try write(context)
    }

    private func write(_ context: CGContext) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-readability-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func render(
        _ slide: LampPresentationSlide,
        picture: URL?,
        step: Int? = nil,
        direction: LayoutDirection = .leftToRight,
        frames: ((([LampPresentationFrameTreatment]) -> Void))? = nil
    ) throws -> Pixels {
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide,
                style: .init(deck: deck),
                assetURL: { $0.isBackground ? picture : nil },
                reportsFrameTreatments: frames
            )
            .revealed(atStep: step)
            .frame(width: 1_600, height: 900)
            .environment(\.layoutDirection, direction)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Pixels(width: image.width, height: image.height, bytes: bytes)
    }

    private static let picture = LampPresentationBlock(
        kind: .image, assetPath: "Assets/picture.png", altText: "Black and white", placement: .background
    )

    /// The cover lies behind the frame's words and no further: the white
    /// half of the picture, across from a frame on the black half, is
    /// untouched, where a band across the slide would darken it.
    @Test func aFramesCoverLeavesTheRestOfThePictureUntouched() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Grace", frame: "left"),
            .init(kind: .body, text: "Saved through faith.", frame: "left"),
        ], composition: .init(frames: [
            .init(name: "left", x: 0.06, y: 0.3, width: 0.3, height: 0.4, size: 40,
                  backing: .init(form: "shade", opacity: 0.9)),
        ]))
        let drawn = try render(slide, picture: url)
        var touched = 0
        for y in 0..<drawn.height {
            for x in Int(0.55 * Double(drawn.width))..<drawn.width {
                let c = drawn.color(x, y)
                if c.r < 250 || c.g < 250 || c.b < 250 { touched += 1 }
            }
        }
        #expect(touched == 0)
        // And the frame's words were covered: #111827 at 0.9 over black.
        let shade = LampPresentationColor(red: 0, green: 0, blue: 0)
            .under(LampPresentationColor(hex: "#111827")!, opacity: 0.9).hex
        let shadeHex = "#" + shade
        #expect(drawn.count(near: shadeHex, in: CGRect(x: 0.04, y: 0.28, width: 0.3, height: 0.44), tolerance: 6) > 5_000)
    }

    /// Two frames over opposite halves take opposite inks, each chosen for
    /// what lies under its own words.
    @Test func twoFramesOnOppositeHalvesTakeOppositeInks() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Darkness", frame: "left"),
            .init(kind: .title, text: "Light", frame: "right"),
        ], composition: .init(frames: [
            .init(name: "left", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 48),
            .init(name: "right", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 48),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        let drawn = try render(slide, picture: url) { reports = $0 }
        #expect(reports.first { $0.name == "left" }?.text == "#F9FAFB")
        #expect(reports.first { $0.name == "right" }?.text == "#111827")
        // Neither needed covering, so both were left as the picture is.
        #expect(reports.allSatisfy { $0.cover == 0 })
        let left = CGRect(x: 0.06, y: 0.3, width: 0.35, height: 0.3)
        let right = CGRect(x: 0.59, y: 0.3, width: 0.35, height: 0.3)
        #expect(drawn.count(near: "#F9FAFB", in: left, tolerance: 12) > 1_000)
        #expect(drawn.count(near: "#111827", in: right, tolerance: 12) > 1_000)
    }

    /// A plate fitted to its text hugs the words: it grows when they do,
    /// and is the same at a reveal's first step as at its last.
    @Test func aPlateHugsItsWordsThroughARevealAndAsTheyLengthen() throws {
        let url = try grey()
        defer { try? FileManager.default.removeItem(at: url) }
        let plate = "#3355AA"
        func slide(_ body: String) -> LampPresentationSlide {
            LampPresentationSlide(layout: .titleAndBody, blocks: [
                Self.picture,
                .init(kind: .title, text: "Grace", frame: "f"),
                .init(kind: .body, text: body, frame: "f"),
                .init(kind: .body, text: "Not of works.", frame: "f"),
            ], reveal: .stepwise, composition: .init(frames: [
                .init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.8, size: 40,
                      backing: .init(form: "plate", radius: 16, color: plate)),
            ]))
        }
        let short = slide("By grace you have been saved.")
        let steps = short.revealPlan.stepCount
        // The second passage arrives on a step of its own.
        #expect(steps >= 1)
        let first = try #require(try render(short, picture: url, step: 0).bounds(of: plate))
        let last = try #require(try render(short, picture: url, step: steps).bounds(of: plate))
        #expect(abs(first.minX - last.minX) <= 1 && abs(first.maxX - last.maxX) <= 1)
        #expect(abs(first.minY - last.minY) <= 1 && abs(first.maxY - last.maxY) <= 1)
        var reports: [LampPresentationFrameTreatment] = []
        let long = slide("By grace you have been saved through faith, and that not of yourselves: it is the gift of God.")
        let longer = try #require(try render(long, picture: url, frames: { reports = $0 }).bounds(of: plate))
        #expect(longer.maxY > last.maxY + 20)
        #expect(reports.first?.usedPreferred == true && reports.first?.cover == 1)
    }

    /// A rule stands on the edge its frame names, in the accent: beside the
    /// words on the reading direction's leading side, which right to left
    /// is the right, or above or below them.
    @Test(arguments: ["leading", "leading-rtl", "top", "bottom"])
    func aRuleDrawsOnItsEdgeInTheAccent(edge: String) throws {
        let frame = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace", frame: "f"),
            .init(kind: .body, text: "Saved through faith.", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 40,
                  rule: .init(edge: edge == "leading-rtl" ? "leading" : edge, weight: 8)),
        ]))
        let drawn = try render(slide, picture: nil, direction: edge == "leading-rtl" ? .rightToLeft : .leftToRight)
        let rule = try #require(drawn.bounds(of: "#F59E0B"))
        let words = try #require(drawn.bounds(of: "#F9FAFB", tolerance: 30))
        let wide = Double(drawn.width)
        switch edge {
        case "leading":
            #expect(rule.maxX < words.minX && rule.maxX < frame.minX * wide && rule.width <= 9)
            #expect(rule.height > 60)
        case "leading-rtl":
            #expect(rule.minX > words.maxX && rule.minX > frame.maxX * wide - 1 && rule.width <= 9)
        case "top":
            #expect(rule.maxY < words.minY && rule.height <= 9 && rule.width > 60)
        default:
            #expect(rule.minY > words.maxY && rule.height <= 9 && rule.width > 60)
        }
    }

    /// A named ink that doesn't read where it is asked is overruled, and
    /// the drawing says so; one that does is used.
    @Test func aNamedInkIsUsedOnlyWhereItReads() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Darkness", frame: "left"),
            .init(kind: .title, text: "Light", frame: "right"),
        ], composition: .init(frames: [
            // Gold reads on black as it is. A mid-grey reaches 4.5:1 on
            // neither of the theme's grounds, so no cover makes it read.
            .init(name: "left", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 48, ink: "#E8C547"),
            .init(name: "right", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 48, ink: "#7A7A7A"),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        _ = try render(slide, picture: url) { reports = $0 }
        let left = try #require(reports.first { $0.name == "left" })
        let right = try #require(reports.first { $0.name == "right" })
        #expect(left.usedPreferred && left.text == "#E8C547" && !left.wasOverruled)
        // Lamp's own ink over the white half stands in its place.
        #expect(!right.usedPreferred && right.wasOverruled && right.text == "#111827")
    }
}
