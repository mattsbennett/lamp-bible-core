#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// Slides drawn over pictures made for the purpose, read back pixel by pixel.
@MainActor
struct LampSlideBackdropRenderTests {
    private let width = 1_600
    private let height = 900

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        /// The pixels again as an image, for saving.
        var image: CGImage? {
            var copy = bytes
            return copy.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )?.makeImage()
            }
        }

        func color(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let offset = (y * width + x) * 4
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
        }

        /// Mean brightness, 0 to 255, of a region given in fractions.
        func meanBrightness(x: ClosedRange<Double>, y: ClosedRange<Double>) -> Double {
            var total = 0
            var count = 0
            for row in Int(y.lowerBound * Double(height))..<Int(y.upperBound * Double(height)) {
                for column in stride(
                    from: Int(x.lowerBound * Double(width)),
                    to: Int(x.upperBound * Double(width)),
                    by: 2
                ) {
                    let c = color(column, row)
                    total += (c.r + c.g + c.b) / 3
                    count += 1
                }
            }
            return count == 0 ? 0 : Double(total) / Double(count)
        }

        /// How many pixels in a region lie within `tolerance` of `hex`.
        func count(near hex: String, x: ClosedRange<Double>, y: ClosedRange<Double>, tolerance: Int = 24) -> Int {
            let target = LampPresentationColor(hex: hex)!
            let r = Int(target.red * 255)
            let g = Int(target.green * 255)
            let b = Int(target.blue * 255)
            var matches = 0
            for row in Int(y.lowerBound * Double(height))..<Int(y.upperBound * Double(height)) {
                for column in stride(
                    from: Int(x.lowerBound * Double(width)),
                    to: Int(x.upperBound * Double(width)),
                    by: 2
                ) {
                    let c = color(column, row)
                    if abs(c.r - r) + abs(c.g - g) + abs(c.b - b) <= tolerance { matches += 1 }
                }
            }
            return matches
        }
    }

    private func pixels(of image: CGImage) throws -> Pixels {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Pixels(width: image.width, height: image.height, bytes: bytes)
    }

    /// Writes a picture drawn by `paint` to a temporary PNG.
    private func picture(
        width: Int = 1_200,
        height: Int = 800,
        _ paint: (CGContext) -> Void
    ) throws -> URL {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        paint(context)
        let image = try #require(context.makeImage())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-backdrop-\(UUID().uuidString).png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func solid(_ red: Double, _ green: Double, _ blue: Double) throws -> URL {
        try picture { context in
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        }
    }

    private func titleSlide(over url: URL?) -> LampPresentationSlide {
        LampPresentationSlide(layout: .title, blocks: [
            .init(
                kind: .image,
                assetPath: url == nil ? "Assets/missing.png" : "Assets/picture.png",
                altText: "A picture",
                placement: .background
            ),
            .init(kind: .title, text: "Has Mankind Evolved and Become Smarter?"),
        ])
    }

    private func render(
        _ slide: LampPresentationSlide,
        theme: LampPresentationTheme = .lampDark,
        picture url: URL?
    ) throws -> Pixels {
        let deck = LampPresentationDeck(title: "Backdrop", theme: theme, slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide,
                style: .init(deck: deck),
                assetURL: { $0.isBackground ? url : nil }
            )
            .frame(width: Double(width), height: Double(height))
        )
        renderer.scale = 1
        return try pixels(of: try #require(renderer.cgImage))
    }

    @Test("A picture behind a slide fills it to the corners")
    func pictureFillsTheSlide() throws {
        let url = try solid(0.75, 0.2, 0.2)
        defer { try? FileManager.default.removeItem(at: url) }
        let drawn = try render(titleSlide(over: url), picture: url)
        for (x, y) in [(4, 4), (width - 5, 4), (4, height - 5), (width - 5, height - 5)] {
            let c = drawn.color(x, y)
            #expect(c.r > 170 && c.g < 80 && c.b < 80, "corner \(x),\(y) is \(c)")
        }
    }

    @Test("Words over a pale picture are drawn in the theme's dark colour, and over a dark one in its light")
    func wordsTakeTheReadableColour() throws {
        let pale = try solid(1, 1, 1)
        let dark = try solid(0, 0, 0)
        defer {
            try? FileManager.default.removeItem(at: pale)
            try? FileManager.default.removeItem(at: dark)
        }
        let band = (x: 0.1...0.9, y: 0.35...0.65)
        let overPale = try render(titleSlide(over: pale), picture: pale)
        let overDark = try render(titleSlide(over: dark), picture: dark)
        // Lamp Dark's words are #F9FAFB on #111827.
        #expect(overPale.count(near: "#111827", x: band.x, y: band.y) > 2_000)
        #expect(overDark.count(near: "#F9FAFB", x: band.x, y: band.y, tolerance: 12) > 2_000)
        #expect(overDark.count(near: "#111827", x: band.x, y: band.y, tolerance: 12) == 0)
    }

    @Test("A busy picture is covered behind the words and left alone above them")
    func scrimSitsBehindTheWords() throws {
        // Black and white squares: no colour of text reads over this as it is.
        let url = try picture { context in
            for row in 0..<(context.height / 10) {
                for column in 0..<(context.width / 10) {
                    let on = (row + column).isMultiple(of: 2)
                    context.setFillColor(CGColor(gray: on ? 1 : 0, alpha: 1))
                    context.fill(CGRect(x: column * 10, y: row * 10, width: 10, height: 10))
                }
            }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let drawn = try render(titleSlide(over: url), picture: url)
        // Beside the title, where there are no words, against the top of the
        // slide, which is well clear of them.
        let beside = drawn.meanBrightness(x: 0.0...0.05, y: 0.45...0.55)
        let above = drawn.meanBrightness(x: 0.0...0.05, y: 0.0...0.06)
        #expect(abs(above - 127) < 30, "the top of the slide is \(above)")
        #expect(abs(beside - above) > 40, "beside the words \(beside), above them \(above)")
    }

    @Test("A picture that cannot be read leaves the slide as it would be without one")
    func unreadablePictureChangesNothing() throws {
        let with = try render(titleSlide(over: nil), picture: nil)
        let without = try render(
            LampPresentationSlide(layout: .title, blocks: [
                .init(kind: .title, text: "Has Mankind Evolved and Become Smarter?"),
            ]),
            picture: nil
        )
        // Exactly, but for text edges: under load, two renders of the same
        // words in one process can round their anti-aliasing one level apart
        // (seen: 685 bytes, all by 1, all inside the title). A scrim, a colour
        // or a moved line differs by far more than that.
        #expect(largestDifference(with, without) <= 1, "\(difference(with, without))")
    }

    private func largestDifference(_ one: Pixels, _ other: Pixels) -> Int {
        guard one.bytes.count == other.bytes.count else { return .max }
        return zip(one.bytes, other.bytes).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }

    /// Where two renders differ, and both images saved for looking at: a
    /// difference that only shows under load is otherwise gone by the time
    /// anyone looks.
    private func difference(_ one: Pixels, _ other: Pixels) -> String {
        var count = 0, largest = 0
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for index in 0..<min(one.bytes.count, other.bytes.count) where one.bytes[index] != other.bytes[index] {
            count += 1
            largest = max(largest, abs(Int(one.bytes[index]) - Int(other.bytes[index])))
            let pixel = index / 4
            minX = min(minX, pixel % one.width); maxX = max(maxX, pixel % one.width)
            minY = min(minY, pixel / one.width); maxY = max(maxY, pixel / one.width)
        }
        guard count > 0 else { return "identical" }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-render-difference-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, pixels) in [("first", one), ("second", other)] {
            guard let image = pixels.image else { continue }
            let url = folder.appendingPathComponent("\(name).png")
            if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
        }
        return "\(count) bytes differ, by up to \(largest), within x \(minX)...\(maxX), y \(minY)...\(maxY) "
            + "of \(one.width)×\(one.height); both renders are in \(folder.path)"
    }

    @Test("The words are told how they were set")
    func treatmentIsReported() throws {
        let url = try solid(1, 1, 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = titleSlide(over: url)
        let deck = LampPresentationDeck(title: "Backdrop", slides: [slide])
        var reported: LampPresentationBackdrop.Treatment?
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide,
                style: .init(deck: deck),
                assetURL: { _ in url },
                reportsBackdrop: { reported = $0 }
            )
            .frame(width: Double(width), height: Double(height))
        )
        _ = renderer.cgImage
        #expect(reported?.text == LampPresentationTheme.lampDark.backgroundColor)
        #expect(reported?.scrimOpacity == 0)
    }

    @Test("Each block is covered as much as it needs, and the stronger holds where fades meet")
    func scrimFollowsEachBlock() {
        let title = CGRect(x: 0, y: 100, width: 10, height: 50)
        let credit = CGRect(x: 0, y: 800, width: 10, height: 20)
        let stops = LampPresentationSlideCanvas.profile(
            around: [title, credit],
            strengths: [0.3, 0.6],
            pad: 36,
            feather: 90,
            height: 900
        )
        func strength(at y: CGFloat) -> Double {
            stops.min { abs($0.location * 900 - y) < abs($1.location * 900 - y) }!.strength
        }
        #expect(abs(strength(at: 125) - 0.3) < 0.001)
        #expect(abs(strength(at: 810) - 0.6) < 0.001)
        // Between them the picture is left alone.
        #expect(strength(at: 450) == 0)

        // Where two fades overlap, the stronger, not the two laid together.
        let close = LampPresentationSlideCanvas.profile(
            around: [title, CGRect(x: 0, y: 200, width: 10, height: 50)],
            strengths: [0.3, 0.5],
            pad: 36,
            feather: 90,
            height: 900
        )
        #expect(close.allSatisfy { $0.strength <= 0.5 + 0.0001 })

        // A block that needs no scrim adds none.
        let none = LampPresentationSlideCanvas.profile(
            around: [title],
            strengths: [0],
            pad: 36,
            feather: 90,
            height: 900
        )
        #expect(none.allSatisfy { $0.strength == 0 })
    }

    @Test("Blocks close together are one band at the strongest, and a distant one keeps its own")
    func nearbyBlocksShareOneBand() {
        let title = CGRect(x: 0, y: 100, width: 10, height: 50)
        let quote = CGRect(x: 0, y: 200, width: 10, height: 60)
        let citation = CGRect(x: 0, y: 280, width: 10, height: 12)
        let credit = CGRect(x: 0, y: 800, width: 10, height: 20)
        let joined = LampPresentationSlideCanvas.bands(
            joining: [credit, citation, title, quote],
            strengths: [0.6, 0.1, 0.3, 0.45],
            within: 162
        )
        #expect(joined.frames == [CGRect(x: 0, y: 100, width: 10, height: 192), credit])
        #expect(joined.strengths == [0.45, 0.6])

        // Seen through the profile: no dip between the title and the citation.
        let stops = LampPresentationSlideCanvas.profile(
            around: joined.frames,
            strengths: joined.strengths,
            pad: 36,
            feather: 90,
            height: 900
        )
        let band = stops.filter { $0.location * 900 >= 100 && $0.location * 900 <= 292 }
        #expect(!band.isEmpty && band.allSatisfy { abs($0.strength - 0.45) < 0.001 })

        // A block that needs nothing is not joined in, and adds nothing.
        let none = LampPresentationSlideCanvas.bands(joining: [title], strengths: [0], within: 162)
        #expect(none.frames.isEmpty)
    }

    @Test("The scrim is drawn with a margin over the least, and none where none is needed")
    func scrimKeepsAMargin() {
        #expect(LampPresentationSlideCanvas.drawnStrength(0) == 0)
        #expect(abs(LampPresentationSlideCanvas.drawnStrength(0.3) - (0.3 + LampPresentationSlideCanvas.scrimMargin)) < 0.0001)
        #expect(LampPresentationSlideCanvas.drawnStrength(0.95) == 1)
    }

    // MARK: Emphasis

    private func emphasisSlide(_ emphasis: [LampPresentationEmphasis]?) -> LampPresentationSlide {
        LampPresentationSlide(layout: .quotation, blocks: [
            .init(
                kind: .scripture,
                text: "For by grace you have been saved through faith.",
                emphasis: emphasis
            ),
            .init(kind: .citation, text: "Ephesians 2:8"),
        ])
    }

    @Test("Emphasised words are drawn in their highlight and the accent, and nothing else is")
    func emphasisIsDrawnInItsColours() throws {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["grace": "#60A5FA"]
        let whole = (x: 0.0...1.0, y: 0.0...1.0)
        let plain = try render(emphasisSlide(nil), theme: theme, picture: nil)
        let marked = try render(
            emphasisSlide([.init(text: "grace", highlight: "grace"), .init(text: "faith")]),
            theme: theme,
            picture: nil
        )
        let blue = (
            plain: plain.count(near: "#60A5FA", x: whole.x, y: whole.y, tolerance: 30),
            marked: marked.count(near: "#60A5FA", x: whole.x, y: whole.y, tolerance: 30)
        )
        #expect(blue.plain == 0)
        #expect(blue.marked > 150, "only \(blue.marked) pixels of the highlight")
        // The accent was already on the slide in its rule and citation;
        // emphasised words add to it.
        let amber = (
            plain: plain.count(near: theme.accentColor, x: whole.x, y: whole.y, tolerance: 30),
            marked: marked.count(near: theme.accentColor, x: whole.x, y: whole.y, tolerance: 30)
        )
        #expect(amber.marked > amber.plain + 150, "amber \(amber.plain) then \(amber.marked)")
    }

    @Test("Over a picture, a highlight that would not read is drawn in the words' colour")
    func unreadableHighlightTakesTheText() throws {
        let pale = try solid(1, 1, 1)
        defer { try? FileManager.default.removeItem(at: pale) }
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["dark": "#1E3A8A", "pale": "#FDE68A"]
        var slide = emphasisSlide([.init(text: "grace", highlight: "dark"), .init(text: "faith", highlight: "pale")])
        slide.blocks.insert(
            .init(kind: .image, assetPath: "Assets/picture.png", altText: "Paper", placement: .background),
            at: 0
        )
        let drawn = try render(slide, theme: theme, picture: pale)
        let whole = (x: 0.0...1.0, y: 0.0...1.0)
        #expect(drawn.count(near: "#1E3A8A", x: whole.x, y: whole.y, tolerance: 30) > 150)
        #expect(drawn.count(near: "#FDE68A", x: whole.x, y: whole.y, tolerance: 30) == 0)
    }
}

#endif
