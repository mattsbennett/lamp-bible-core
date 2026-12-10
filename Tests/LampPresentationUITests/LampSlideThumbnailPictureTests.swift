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

extension LampSlidePictureReadSuites {

/// A small slide over a tall photo, as a slide list draws one: the photo is
/// read no larger than the slide needs, not decoded whole to draw a
/// thumbnail.
@MainActor
@Suite(.serialized)
final class LampSlideThumbnailPictureTests {
    /// Counting reads, each test holds what is read: a cache lets pictures
    /// go when the machine is short of memory, as it is when every suite
    /// runs at once. Let go when the test ends.
    init() {
        LampPresentationAssetImageCache.holdsPictures = true
    }

    deinit {
        LampPresentationAssetImageCache.holdsPictures = false
    }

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

    /// How many reduced pictures of the file at `url` drawing `canvas` at
    /// `size` read: counted for that file alone, as other suites draw
    /// slides at the same time.
    private func reducedReads(of url: URL, drawing canvas: LampPresentationSlideCanvas, at size: CGSize) -> Int {
        let before = LampPresentationAssetImageCache.reducedReads(of: url).all
        // At a scale of one.
        let view = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height).environment(\.displayScale, 1))
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        view.layoutSubtreeIfNeeded()
        return LampPresentationAssetImageCache.reducedReads(of: url).all - before
    }

    private func slide(over assetPath: String) -> LampPresentationSlide {
        LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: assetPath, altText: "A photo", placement: .background),
            .init(kind: .title, text: "A slide over a photo"),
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
        #expect(reducedReads(of: url, drawing: thumbnail, at: CGSize(width: 192, height: 108)) == 1)
        // Drawn again, it is the one already read.
        #expect(reducedReads(of: url, drawing: thumbnail, at: CGSize(width: 192, height: 108)) == 0)

        let full = LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck), compact: false, assetURL: { _ in url }
        )
        #expect(reducedReads(of: url, drawing: full, at: CGSize(width: 800, height: 450)) == 0)
    }

    /// The colour at the middle of `view` as drawn.
    private func middle(of view: NSView) throws -> NSColor {
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    /// Draws a slide over a photo of its own `size` large in a list, and
    /// checks it reads the photo off the main thread, then draws it, and
    /// reads it no more.
    private func readsOffMainThenDraws(size: CGSize) async throws {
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
        let reads = { LampPresentationAssetImageCache.reducedReads(of: url).all }

        let view = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height)
            .environment(\.displayScale, 1)
            .environment(\.lampSlidePicturesOffMain, true))
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        // Drawn without its photo: nothing was read as it was drawn.
        #expect(reads() == 0)
        let ground = try middle(of: view)

        // Read off the main thread, then drawn with its photo. Awaited, not
        // run in place: the slide's task goes on on the main actor, which a
        // loop run inside this test would hold. Bounded, so a slide that
        // never draws fails rather than hangs.
        func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
            abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
        }
        var drawn = ground
        for _ in 0..<500 where distance(drawn, ground) <= 0.1 {
            try await Task.sleep(for: .milliseconds(20))
            drawn = try middle(of: view)
        }
        // Read once, off the main thread, and not again as it drew.
        #expect(reads() == 1)
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).onMain == 0)
        // As the same slide drawn the usual way draws it.
        let reference = NSHostingView(rootView: canvas.frame(width: size.width, height: size.height).environment(\.displayScale, 1))
        reference.frame = NSRect(origin: .zero, size: size)
        reference.layoutSubtreeIfNeeded()
        let photo = try middle(of: reference)
        #expect(distance(photo, ground) > 0.1)
        #expect(distance(drawn, photo) <= 0.02)
    }

    @Test("A slide in a list reads its photo off the main thread, then draws it")
    func listSlideReadsOffMain() async throws {
        try await readsOffMainThenDraws(size: CGSize(width: 192, height: 108))
    }

    @Test("A slide in a list held short of its width reads off the main thread at the size it draws")
    func shortListSlideReadsAtItsSize() async throws {
        // Drawn 108 points high, the slide is 192 wide within 400: read
        // for 400 across, the photo was read again at 192 as it drew.
        try await readsOffMainThenDraws(size: CGSize(width: 400, height: 108))
    }

    @Test("A slide in a list whose photo a cache let go reads it again off the main thread")
    func listSlideRereadsOffMain() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-reread-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.jpg")
        try photo(at: url)
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: "Assets/photo.jpg", altText: "A photo", placement: .background),
        ])
        let deck = LampPresentationDeck(title: "Reread", slides: [slide])
        let size = CGSize(width: 192, height: 108)
        // Notes changed, so the slide is drawn again, for the same pictures.
        func listed(notes: String = "") -> AnyView {
            var slide = slide
            slide.speakerNotes = notes
            return AnyView(LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
                .frame(width: size.width, height: size.height)
                .environment(\.displayScale, 1)
                .environment(\.lampSlidePicturesOffMain, true))
        }
        let reads = { LampPresentationAssetImageCache.reducedReads(of: url) }
        let view = NSHostingView(rootView: listed())
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        for _ in 0..<500 where reads().all == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reads().all == 1)

        // Let go, as a cache short of memory lets it go, and drawn again.
        LampPresentationAssetImageCache.forgetReducedPictures(of: url)
        view.rootView = listed(notes: "Again")
        view.layoutSubtreeIfNeeded()
        for _ in 0..<500 where reads().all < 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        // Read again, off the main thread.
        #expect(reads().all == 2)
        #expect(reads().onMain == 0)
    }

    @Test("A slide in a list whose photo isn't there yet is drawn once a read finds it missing")
    func missingPhotoIsReadOnce() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Named by the deck, not synced yet.
        let url = folder.appendingPathComponent("absent.jpg")
        let slide = slide(over: "Assets/absent.jpg")
        let deck = LampPresentationDeck(title: "Missing", slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
        let size = CGSize(width: 192, height: 108)
        #expect(!canvas.picturesRead(unit: size.width / 1_600))
        let pictures = canvas.picturesToRead(size: size, scale: 1)
        await LampSlidePictureReads.read { cancelled in LampPresentationSlideCanvas.read(pictures, cancelled: cancelled) }
        // Drawn now, as missing, with its words, not asked for again.
        #expect(canvas.picturesRead(unit: size.width / 1_600))
    }

    @Test("A list slide over a photo a full slide found missing is drawn without asking")
    func photoMissingFromAFullSlideNeedsNoAsk() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-missing-full-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("absent.jpg")
        let slide = slide(over: "Assets/absent.jpg")
        let deck = LampPresentationDeck(title: "Missing", slides: [slide])
        // A full slide, opened first, reads the file whole and finds it
        // missing; it reads no header.
        #expect(LampPresentationAssetImageCache.image(at: url) == nil)
        let small = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
        #expect(small.picturesRead(unit: 192.0 / 1_600))
    }

    @Test("Slides sharing a photo, read at once, read it once between them")
    func sharedPhotoIsReadOnce() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-shared-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.jpg")
        try photo(at: url)
        let slide = slide(over: "Assets/photo.jpg")
        let deck = LampPresentationDeck(title: "Shared", slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
        let pictures = canvas.picturesToRead(size: CGSize(width: 192, height: 108), scale: 1)
        // Three slides over it come on screen together, one for each worker.
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    await LampSlidePictureReads.read { cancelled in LampPresentationSlideCanvas.read(pictures, cancelled: cancelled) }
                }
            }
        }
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).all == 1)
    }

    @Test("A slide asks for its pictures again when a file is replaced at its place")
    func replacedFileIsAskedAgain() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-replaced-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.jpg")
        try photo(at: url)
        let slide = slide(over: "Assets/photo.jpg")
        let deck = LampPresentationDeck(title: "Replaced", slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), compact: true, assetURL: { _ in url })
        let size = CGSize(width: 192, height: 108)
        let before = canvas.picturesToRead(size: size, scale: 1).key
        #expect(canvas.picturesToRead(size: size, scale: 1).key == before)
        // Synced over it: another file at the same place, seen once the
        // main thread's kept revision is read again.
        try Data(repeating: 0, count: 10).write(to: url)
        await LampPresentationAssetImageCache.rereadRevisions(of: [url])
        #expect(canvas.picturesToRead(size: size, scale: 1).key != before)
    }

    @Test("A tinted photo is drawn from its tinted copy, not read again for its base")
    func tintedCopyNeedsNoBase() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-tinted-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.jpg")
        try photo(at: url)
        let theme = LampPresentationDeck(title: "Tinted", slides: []).theme
        let box = CGSize(width: 384, height: 216)
        let tinted = LampPresentationAssetImageCache.image(at: url, tint: .duotone, theme: theme, covering: box)
        #expect(tinted != nil)
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).all == 1)
        // The base let go, as a cache short of memory lets it go.
        LampPresentationAssetImageCache.forgetReducedPictures(of: url)
        let again = LampPresentationAssetImageCache.image(at: url, tint: .duotone, theme: theme, covering: box)
        #expect(again === tinted)
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).all == 1)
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
}
#endif
