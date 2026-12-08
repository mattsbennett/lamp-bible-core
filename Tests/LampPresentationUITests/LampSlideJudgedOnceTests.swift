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
/// every look. Judgements are kept for the session, and a slide drawn
/// again asks the disk nothing on the main thread.
@MainActor
@Suite(.serialized)
final class LampSlideJudgedOnceTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("lamp-judged-once-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LampPresentationAssetImageCache.countsByFile(true)
    }

    deinit {
        LampPresentationAssetImageCache.countsByFile(false)
        try? FileManager.default.removeItem(at: folder)
    }

    /// A photo of bands, so where words lie changes what is under them.
    private func photo(named name: String, red: Double = 0.3) throws -> URL {
        try photo(at: folder.appendingPathComponent(name), red: red)
    }

    @discardableResult
    private func photo(at url: URL, red: Double = 0.3) throws -> URL {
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

    /// A slide over the picture at `url` alone, its notes `notes`: a
    /// slide given other notes is the same slide drawn again.
    private func pictureSlide(over url: URL, notes: String) -> LampPresentationSlideCanvas {
        var slide = LampPresentationSlide(layout: .blank, blocks: [
            .init(kind: .image, assetPath: url.lastPathComponent, altText: "P", placement: .background),
        ])
        slide.speakerNotes = notes
        let deck = LampPresentationDeck(title: "Middle", slides: [slide])
        return LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: { _ in url })
    }

    /// The colour at the middle of `view` as it draws now.
    private func middle(of view: NSView) throws -> NSColor {
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    @Test("A slide whose picture is replaced in place draws the new one a moment after a look at it")
    func aReplacedPictureIsSeenAMomentLater() async throws {
        let url = try photo(named: "replaced.png", red: 0.0)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let view = NSHostingView(rootView: pictureSlide(over: url, notes: "1").frame(width: 160, height: 90))
        view.frame = NSRect(x: 0, y: 0, width: 160, height: 90)
        let before = try middle(of: view)
        #expect(before.redComponent < 0.5, "drawn as the first: \(before)")

        // Another picture, a different size, its date kept.
        let replacement = try photo(named: "replacement.png", red: 0.9)
        let sizes = try [url, replacement].map { try #require($0.resourceValues(forKeys: [.fileSizeKey]).fileSize) }
        try #require(sizes[0] != sizes[1], "the two pictures are told apart by their size")
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: replacement, to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)

        // Looked at again, by the same slide where it stands; then left
        // alone, it draws the new picture by itself once the file is read
        // again.
        view.rootView = pictureSlide(over: url, notes: "2").frame(width: 160, height: 90)
        var after = try middle(of: view)
        for _ in 0..<60 where after.redComponent <= 0.8 {
            try await Task.sleep(for: .milliseconds(50))
            after = try middle(of: view)
        }
        #expect(after.redComponent > 0.8, "drawn as the new one: \(after)")
    }

    @Test("A slide drawing a picture another read finds replaced draws the new one, though no one looks at it again")
    func aReplacementFoundOffTheMainThreadIsTold() async throws {
        let url = try photo(named: "found.png", red: 0.0)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let view = NSHostingView(rootView: pictureSlide(over: url, notes: "1").frame(width: 160, height: 90))
        view.frame = NSRect(x: 0, y: 0, width: 160, height: 90)
        #expect(try middle(of: view).redComponent < 0.5)

        let replacement = try photo(named: "found-replacement.png", red: 0.9)
        // Counted before the replacement: a read the first look scheduled
        // may find it first, and tells once, as the read below would.
        let told = LampPresentationAssetRevisions.shared.timesTold(of: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: replacement, to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        // A list's slide reading the same file off the main thread.
        _ = await Task.detached { LampPresentationAssetImageCache.revisionKey(of: url) }.value
        #expect(LampPresentationAssetRevisions.shared.timesTold(of: url) == told + 1, "the slides were not told once")

        var after = try middle(of: view)
        for _ in 0..<40 where after.redComponent <= 0.8 {
            try await Task.sleep(for: .milliseconds(50))
            after = try middle(of: view)
        }
        #expect(after.redComponent > 0.8, "drawn as the new one: \(after)")
    }

    @Test("A wash's reading names the picture as the disk has it, though a slide drew it a moment ago")
    func aWashReadingSeesAReplacementAtOnce() throws {
        let url = try photo(named: "washed.png", red: 0.0)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let canvas = pictureSlide(over: url, notes: "1")
        let view = NSHostingView(rootView: canvas.frame(width: 160, height: 90))
        view.frame = NSRect(x: 0, y: 0, width: 160, height: 90)
        _ = try middle(of: view)
        let before = try #require(canvas.washReading()?.identity)

        let replacement = try photo(named: "washed-replacement.png", red: 0.9)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: replacement, to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        _ = try middle(of: view)
        #expect(try #require(canvas.washReading()?.identity) != before)
    }

    @Test("A file found replaced draws again only the slides that draw it")
    func aReplacementRedrawsOnlyItsSlides() throws {
        let url = try photo(named: "watched.png")
        let other = folder.appendingPathComponent("other.png")
        let slide = slide(over: url)
        let deck = LampPresentationDeck(title: "Watched", slides: [slide])
        var reported = 0
        let canvas = LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url },
            reportsBackdrop: { _ in reported += 1 }
        )
        let view = NSHostingView(rootView: canvas.frame(width: 192, height: 108))
        view.frame = NSRect(x: 0, y: 0, width: 192, height: 108)
        func settle() {
            for _ in 0..<10 {
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        settle()
        let first = reported
        #expect(first > 0, "never judged")

        _ = LampPresentationAssetChanges.shared.change(of: other)
        LampPresentationAssetChanges.shared.tell(Array(other.path.utf8))
        settle()
        #expect(reported == first, "drawn again for another slide's file")

        LampPresentationAssetChanges.shared.tell(Array(url.path.utf8))
        settle()
        #expect(reported > first, "not drawn again for its own")
    }

    @Test("A picture found by a kept path is refused as it is opened, once a link leads that path out of the library")
    func aLinkInAKeptPathsWayIsRefusedAtOpening() throws {
        let store = LampPresentationDeckStore(rootURL: folder.appendingPathComponent("library"))
        try FileManager.default.createDirectory(at: store.assetsDirectoryURL, withIntermediateDirectories: true)
        try photo(at: store.assetsDirectoryURL.appendingPathComponent("photo.png"))
        let block = LampPresentationBlock(kind: .image, assetPath: "Assets/photo.png", altText: "P", placement: .background)
        let kept = try #require(store.drawnAssetURL(for: block))
        #expect(LampPresentationAssetOpening.mayOpen(kept))

        // The folder made a link to one outside the library, with a
        // picture of the same name there.
        let outside = folder.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try photo(at: outside.appendingPathComponent("photo.png"), red: 0.9)
        try FileManager.default.removeItem(at: store.assetsDirectoryURL)
        try FileManager.default.createSymbolicLink(at: store.assetsDirectoryURL, withDestinationURL: outside)

        // Still the kept path, a moment on; but nothing reads through it.
        #expect(store.drawnAssetURL(for: block) == kept)
        #expect(!LampPresentationAssetOpening.mayOpen(kept))
        #expect(LampPresentationAssetImageCache.image(at: kept) == nil)
        #expect(LampPresentationAssetImageCache.size(at: kept) == nil)
        #expect(LampPresentationBackdropSampler.backdrop(at: kept, aspectRatio: .widescreen) == nil)
        #expect(LampPresentationVideoFacts.read(at: kept) == nil)
    }

    @Test("A picture gone at a read and put back as it was is drawn again, though the slide's revision was kept")
    func aPictureGoneAMomentIsReadAgain() async throws {
        let url = try photo(named: "gone.png")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let bytes = try Data(contentsOf: url)
        // A slide's first look keeps its revision; its picture is not read.
        let kept = LampPresentationAssetImageCache.revisionKey(of: url)

        try FileManager.default.removeItem(at: url)
        #expect(LampPresentationAssetImageCache.image(at: url) == nil, "read while gone")

        try bytes.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        await LampPresentationAssetImageCache.rereadRevisions(of: [url])
        #expect(LampPresentationAssetImageCache.revisionKey(of: url) == kept, "put back as it was")
        #expect(LampPresentationAssetImageCache.image(at: url) != nil, "still drawn as missing")
    }
}
#endif
