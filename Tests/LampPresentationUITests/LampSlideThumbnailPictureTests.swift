#if canImport(AppKit) && canImport(SwiftUI)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// A small slide over a tall photo, as a slide list draws one: the photo is
/// read no larger than the slide needs, not decoded whole to draw a
/// thumbnail.
@MainActor
@Suite(.serialized)
struct LampSlideThumbnailPictureTests {
    /// A JPEG photo's shape: 1600 by 2400, a pattern so it compresses as
    /// one does.
    private func photo(at url: URL) throws {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 2_400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for band in 0..<24 {
            context.setFillColor(CGColor(srgbRed: 0.3 + Double(band % 5) * 0.1, green: 0.5, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: 0, y: band * 100, width: 1_600, height: 100))
        }
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// How many reduced pictures drawing `canvas` at `size` read.
    private func reducedReads(drawing canvas: LampPresentationSlideCanvas, at size: CGSize) -> Int {
        let before = LampPresentationAssetImageCache.reducedReads
        // At a scale of one, as the list's reading ahead is asked for here.
        let view = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height).environment(\.displayScale, 1))
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        view.layoutSubtreeIfNeeded()
        return LampPresentationAssetImageCache.reducedReads - before
    }

    private func slide(over assetPath: String) -> LampPresentationSlide {
        LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: assetPath, altText: "A photo", placement: .background),
            .init(kind: .title, text: "Why so many?"),
            .init(kind: .subtitle, text: "Versions of the Bible"),
        ])
    }

    @Test("A thumbnail over a tall photo reads it no larger than it needs; a full slide reads it whole")
    func thumbnailReadsAReducedPhoto() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-thumb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.jpg")
        try photo(at: url)

        let slide = slide(over: "Assets/photo.jpg")
        let deck = LampPresentationDeck(title: "Thumbnails", slides: [slide])
        let thumbnail = LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url }
        )
        #expect(reducedReads(drawing: thumbnail, at: CGSize(width: 192, height: 108)) == 1)
        // Drawn again, it is the one already read.
        #expect(reducedReads(drawing: thumbnail, at: CGSize(width: 192, height: 108)) == 0)

        let full = LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck), compact: false, assetURL: { _ in url }
        )
        #expect(reducedReads(drawing: full, at: CGSize(width: 1_600, height: 900)) == 0)
    }

    /// The colour at the middle of `view` as drawn.
    private func middle(of view: NSView) throws -> NSColor {
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    @Test("A slide in a list reads its photo off the main thread, then draws it")
    func listSlideReadsOffMain() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-offmain-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.jpg")
        try photo(at: url)
        // No words, so the middle shows the photo once it is drawn.
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: "Assets/photo.jpg", altText: "A photo", placement: .background),
        ])
        let deck = LampPresentationDeck(title: "Off main", slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })

        let before = LampPresentationAssetImageCache.reducedReads
        let size = CGSize(width: 192, height: 108)
        let view = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height)
            .environment(\.displayScale, 1)
            .environment(\.lampSlidePicturesOffMain, true))
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        // Drawn without its photo: nothing was read as it was drawn.
        #expect(LampPresentationAssetImageCache.reducedReads - before == 0)
        let ground = try middle(of: view)

        // Read off the main thread, and once read, drawn with its photo.
        // Awaited, not run in place: the slide's task goes on on the main
        // actor, which a loop run inside this test would hold.
        let deadline = Date().addingTimeInterval(10)
        while LampPresentationAssetImageCache.reducedReads - before == 0, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(LampPresentationAssetImageCache.reducedReads - before == 1)
        try await Task.sleep(for: .milliseconds(300))
        let drawn = try middle(of: view)
        // As the same slide drawn the usual way draws it, from the photo
        // already read.
        let reference = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height).environment(\.displayScale, 1))
        reference.frame = NSRect(origin: .zero, size: size)
        reference.layoutSubtreeIfNeeded()
        let photo = try middle(of: reference)
        func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
            abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
        }
        #expect(distance(photo, ground) > 0.1)
        #expect(distance(drawn, photo) <= 0.02)
        #expect(LampPresentationAssetImageCache.reducedReads - before == 1)
    }

    @Test("A map's relief is held decoded, so drawing a map decodes nothing")
    func reliefIsDecoded() throws {
        let relief = try #require(LampMapShapes.relief)
        #expect(relief.width == 6_150)
        #expect(relief.utType == nil)
    }

    /// The grey of `image` at pixel `x`, `y` from its top left.
    private func grey(_ image: CGImage, _ x: Int, _ y: Int) throws -> Int {
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        return Int(try #require(context.data).load(as: UInt8.self))
    }

    @Test("A map draws only the relief it shows, at the pixels it covers, made once")
    func mapDrawsTheShownRelief() throws {
        let whole = try #require(LampMapShapes.relief)
        // The relief a point to its pixel, with a map 400 by 200 points over
        // part of it, drawn at twice that.
        let over = CGRect(x: -2_000, y: -500, width: 6_150, height: 1_950)
        let shown = try #require(LampMapShapes.relief(over: over, in: CGSize(width: 400, height: 200), scale: 2))
        #expect(shown.rect == CGRect(x: 0, y: 0, width: 400, height: 200))
        #expect(shown.image.width == 800 && shown.image.height == 400)
        // What it shows is the relief there.
        for (x, y) in [(50, 40), (200, 100), (350, 160)] {
            let made = try grey(shown.image, x * 2, y * 2)
            let there = try grey(whole, 2_000 + x, 500 + y)
            #expect(abs(made - there) <= 12, "at \(x), \(y): \(made) against \(there)")
        }
        // Drawn again, the one made.
        let again = try #require(LampMapShapes.relief(over: over, in: CGSize(width: 400, height: 200), scale: 2))
        #expect(again.image === shown.image)
    }

    @Test("A reduced photo covers the slide it is read for, and stays whole where the slide needs it all")
    func reducedSideCoversTheBox() throws {
        let photo = CGSize(width: 1_600, height: 2_400)
        // A slide 600 by 338 pixels: the photo's width must reach 600, so
        // its height 900, read at the next step of 256.
        #expect(LampPresentationAssetImageCache.reducedSide(of: photo, covering: CGSize(width: 600, height: 338)) == 1_024)
        // A slide as wide as the photo needs all of it.
        #expect(LampPresentationAssetImageCache.reducedSide(of: photo, covering: CGSize(width: 1_600, height: 900)) == nil)
        // Nearly as wide: 2,340 pixels, stepped past the photo's 2,400.
        #expect(LampPresentationAssetImageCache.reducedSide(of: photo, covering: CGSize(width: 1_560, height: 878)) == nil)
        // A little narrower is read a step short of whole.
        #expect(LampPresentationAssetImageCache.reducedSide(of: photo, covering: CGSize(width: 1_500, height: 844)) == 2_304)
        #expect(LampPresentationAssetImageCache.reducedSide(of: .zero, covering: CGSize(width: 600, height: 338)) == nil)
    }
}
#endif
