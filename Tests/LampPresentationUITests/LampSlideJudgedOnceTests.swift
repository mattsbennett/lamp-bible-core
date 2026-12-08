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
        LampPresentationAssetImageCache.countsByFile(true)
    }

    deinit {
        LampPresentationAssetImageCache.countsByFile(false)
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
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: replacement, to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        // A list's slide reading the same file off the main thread.
        let told = LampPresentationAssetRevisions.shared.timesTold(of: url)
        _ = await Task.detached { LampPresentationAssetImageCache.revisionKey(of: url) }.value
        #expect(LampPresentationAssetRevisions.shared.timesTold(of: url) == told + 1, "the slides were not told")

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

    @Test("A laid-out place is settled outward, holding all it covered, and a rounding error apart is the same place")
    func aPlaceIsSettledOutward() {
        let places = [
            CGRect(x: 0.1, y: 10.000_01, width: 33.333_3, height: 12.7),
            CGRect(x: 15.5, y: 7.25, width: 100, height: 20.5),
            CGRect(x: 1.000_9, y: 2.999_9, width: 0.000_3, height: 4),
        ]
        for place in places {
            let settled = LampSlideLaidOut.settled(place)
            #expect(settled.insetBy(dx: -1e-9, dy: -1e-9).contains(place), "\(settled) holds \(place)")
            #expect(settled.width - place.width < 2.0 / 1_024)
            for error in [1e-13, -1e-13, 3e-12, -3e-12] {
                let moved = place.offsetBy(dx: error, dy: -error)
                #expect(LampSlideLaidOut.settled(moved) == settled, "\(place) moved by \(error)")
            }
        }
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
}
#endif
