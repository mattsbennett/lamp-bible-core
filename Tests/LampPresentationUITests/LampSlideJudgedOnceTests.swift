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

/// A slide list scrolled down and back on a phone judged a third of its
/// slides' words again, and asked the disk for each picture's revision at
/// every look. Each set of words over a picture is judged once a session,
/// and a slide drawn again asks the disk nothing on the main thread.
@MainActor
@Suite(.serialized)
final class LampSlideJudgedOnceTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("lamp-judged-once-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A photo of bands, so where words lie changes what is under them.
    private func photo(named name: String, red: Double = 0.3) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let context = try #require(CGContext(
            data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for band in 0..<18 {
            context.setFillColor(CGColor(srgbRed: red + Double(band % 5) * 0.1, green: 0.5, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: 0, y: band * 10, width: 320, height: 10))
        }
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func slide(over url: URL) -> LampPresentationSlide {
        LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: url.lastPathComponent, altText: "A photo", placement: .background),
            .init(kind: .title, text: "A slide over a photo"),
            .init(kind: .subtitle, text: "Versions of the Bible"),
        ])
    }

    private func draw(_ canvas: LampPresentationSlideCanvas, at origin: CGPoint) {
        let size = CGSize(width: 192, height: 108)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        window.contentView = root
        let view = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height))
        view.frame = NSRect(origin: origin, size: size)
        root.addSubview(view)
        for _ in 0..<3 {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    @Test("A slide drawn anew wherever it lies, as a list's slide scrolled away and back is, is judged once")
    func aSlideDrawnAnewIsJudgedOnce() throws {
        let url = try photo(named: "anew.png")
        let slide = slide(over: url)
        let deck = LampPresentationDeck(title: "Anew", slides: [slide])
        func canvas() -> LampPresentationSlideCanvas {
            LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
        }
        draw(canvas(), at: CGPoint(x: 0, y: 0))
        let first = LampPresentationAssetImageCache.judgementCounts(of: url)
        #expect(first.judged > 0, "never judged")
        for offset in [17.37, 123.71, 301.13, 0.1, 411.9] {
            draw(canvas(), at: CGPoint(x: offset / 3, y: offset))
        }
        let after = LampPresentationAssetImageCache.judgementCounts(of: url)
        #expect(after.asked > first.asked, "never asked again")
        #expect(after.judged == first.judged, "judged again \(after.judged - first.judged) times")
    }

    @Test("Words over a picture are judged once a session, however many a deck's slides ask for")
    func judgementsOutlastADeck() throws {
        let url = try photo(named: "many.png")
        let theme = LampPresentationTheme.builtIn[0]
        let look = LampPresentationAssetImageCache.BackdropLook(theme: theme)
        func ask(_ index: Int) -> LampPresentationFrameAsk {
            LampPresentationFrameAsk(
                name: "", regions: [CGRect(x: Double(index) / 1_000, y: 0.2, width: 0.3, height: 0.1)],
                moments: 1, tones: nil, asked: nil, own: nil, laidOut: false
            )
        }
        let asks = 600
        for index in 0..<asks {
            _ = LampPresentationAssetImageCache.judgement(
                of: ask(index), over: .still(url), aspectRatio: .widescreen, theme: theme, look: look
            )
        }
        #expect(LampPresentationAssetImageCache.judgementCounts(of: url).judged == asks)
        for index in 0..<asks {
            _ = LampPresentationAssetImageCache.judgement(
                of: ask(index), over: .still(url), aspectRatio: .widescreen, theme: theme, look: look
            )
        }
        #expect(LampPresentationAssetImageCache.judgementCounts(of: url) == (asked: 2 * asks, judged: asks))
    }

    @Test("A slide drawn again asks the disk nothing on the main thread")
    func aSlideDrawnAgainAsksTheDiskNothing() throws {
        let url = try photo(named: "again.png")
        let slide = slide(over: url)
        let deck = LampPresentationDeck(title: "Again", slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
        draw(canvas, at: .zero)
        let before = LampPresentationAssetImageCache.revisionsReadOnMain(of: url)
        #expect(before > 0, "the first look reads it")
        draw(canvas, at: CGPoint(x: 0, y: 40))
        draw(canvas, at: CGPoint(x: 0, y: 80))
        #expect(LampPresentationAssetImageCache.revisionsReadOnMain(of: url) == before)
    }

    /// The colour at the middle of a slide over the picture at `url`, its
    /// picture alone.
    private func middle(over url: URL) throws -> NSColor {
        let slide = LampPresentationSlide(layout: .blank, blocks: [
            .init(kind: .image, assetPath: url.lastPathComponent, altText: "P", placement: .background),
        ])
        let deck = LampPresentationDeck(title: "Middle", slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: { _ in url })
        let view = NSHostingView(rootView: canvas.frame(width: 160, height: 90))
        view.frame = NSRect(x: 0, y: 0, width: 160, height: 90)
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    @Test("A picture replaced in place is drawn as the new one a moment after a look at it")
    func aReplacedPictureIsSeenAMomentLater() async throws {
        let url = try photo(named: "replaced.png", red: 0.0)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let before = try middle(over: url)
        #expect(before.redComponent < 0.5, "drawn as the first: \(before)")

        // Another picture, a different size, its date kept.
        let replacement = try photo(named: "replacement.png", red: 0.9)
        let sizes = try [url, replacement].map { try #require($0.resourceValues(forKeys: [.fileSizeKey]).fileSize) }
        try #require(sizes[0] != sizes[1], "the two pictures are told apart by their size")
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: replacement, to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)

        let generation = LampPresentationAssetChanges.shared.generation
        try await Task.sleep(for: .seconds(LampPresentationAssetRevisions.lifetime + 0.2))
        _ = try middle(over: url)
        for _ in 0..<40 where LampPresentationAssetChanges.shared.generation == generation {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(LampPresentationAssetChanges.shared.generation != generation, "the slides were never told")
        let after = try middle(over: url)
        #expect(after.redComponent > 0.8, "drawn as the new one: \(after)")
    }
}
#endif
