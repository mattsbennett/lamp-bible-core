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

/// The suites that count reads of pictures, through the one line slides
/// read in and the one cache they keep them in: run one after another and
/// never beside each other. Beside each other they shared that line and that
/// cache, and a test that gives a read ten seconds found it not made, twice
/// in the first four runs of the four suites on a loaded build machine
/// (record 0150).
@Suite(.serialized)
enum LampSlidePictureReadSuites {}

extension LampSlidePictureReadSuites {

/// A slide list shows each slide as a picture its canvas drew once and
/// kept (`LampSlidePictures`), drawn again only where the slide, how it is
/// shown or one of its files changed.
///
/// Each test keeps its pictures on a shelf of its own, which lets none go.
@MainActor
@Suite(.serialized)
final class LampSlidePicturesTests {
    private let shelf = LampSlidePictures.Shelf()
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("lamp-slide-pictures-\(UUID().uuidString)", isDirectory: true)
    private var store: LampPresentationDeckStore { LampPresentationDeckStore(rootURL: root) }
    private let style = LampPresentationSlideStyle(theme: LampPresentationTheme.builtIn[0], aspectRatio: .widescreen)

    /// Counting reads, each test holds what is read, which a cache short of
    /// memory would let go.
    init() throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Presentations/Assets"), withIntermediateDirectories: true
        )
        LampPresentationAssetImageCache.holdsPictures = true
        LampPresentationAssetImageCache.countsByFile(true)
    }

    deinit {
        LampPresentationAssetImageCache.countsByFile(false)
        LampPresentationAssetImageCache.holdsPictures = false
        try? FileManager.default.removeItem(at: root)
    }

    /// A photo of bands, `width` by `width * 9 / 16`, at `Assets/<name>`.
    @discardableResult
    private func photo(_ name: String, red: Double = 0.3, width: Int = 320) throws -> URL {
        let url = root.appendingPathComponent("Presentations/Assets/\(name)")
        let height = width * 9 / 16
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let band = max(height / 18, 1)
        for index in 0..<(height / band + 1) {
            context.setFillColor(CGColor(srgbRed: red + Double(index % 5) * 0.1, green: 0.5, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: 0, y: index * band, width: width, height: band))
        }
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func slide(over name: String, title: String = "A slide over a photo") -> LampPresentationSlide {
        LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: "Assets/\(name)", altText: "A photo", placement: .background),
            .init(kind: .title, text: title),
            .init(kind: .subtitle, text: "Versions of the Bible"),
        ])
    }

    private func request(
        _ slide: LampPresentationSlide, width: CGFloat = 320, scale: CGFloat = 2
    ) -> LampSlidePictures.Request {
        .init(slide: slide, style: style, store: store, size: CGSize(width: width, height: width * 9 / 16), scale: scale)
    }

    /// `image`'s pixels, as 8-bit sRGB.
    private func pixels(of image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    /// The share of `a`'s channels more than a shade off `b`'s. Rasterised
    /// twice, the edges of words may differ by a shade: `ImageRenderer`'s
    /// text drew differently between a full run's early and late renders of
    /// one slide on the second build machine (2026-11-28).
    private func differing(_ a: CGImage, _ b: CGImage) throws -> Double {
        let left = try pixels(of: a)
        let right = try pixels(of: b)
        guard a.width == b.width, a.height == b.height, left.count == right.count else { return 1 }
        var off = 0
        for index in left.indices where abs(Int(left[index]) - Int(right[index])) > 24 { off += 1 }
        return Double(off) / Double(max(left.count, 1))
    }

    @Test("A slide's picture is its canvas's own drawing, small, over its picture")
    func thePictureIsTheCanvasOwnDrawing() async throws {
        try photo("behind.png")
        let slide = slide(over: "behind.png")
        let picture = try #require(await LampSlidePictures.draw(request(slide), on: shelf))
        #expect(picture.image.width == 640 && picture.image.height == 360)

        // The canvas a list drew live, drawn by hand.
        let canvas = LampPresentationSlideCanvas(
            slide: slide, deck: LampPresentationDeck(title: "Pictures", slides: [slide]), store: store, compact: true
        )
        .frame(width: 320, height: 180)
        .environment(\.displayScale, 2)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        let byHand = try #require(renderer.cgImage)
        #expect(try differing(picture.image, byHand) < 0.005)
        #expect(picture.label.contains("A slide over a photo"))
    }

    /// `view` drawn once two looks running agree: a slide's words are
    /// judged as it first lays out, and coloured a turn of the run loop
    /// after. Each turn runs what is waiting and doesn't wait.
    private func settled(_ view: NSView) throws -> NSBitmapImageRep {
        func look() throws -> NSBitmapImageRep {
            view.layoutSubtreeIfNeeded()
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep
        }
        var live = try look()
        for _ in 0..<50 {
            RunLoop.main.run(mode: .default, before: .distantPast)
            let next = try look()
            if next.tiffRepresentation == live.tiffRepresentation { break }
            live = next
        }
        return live
    }

    @Test("A slide's picture agrees with the slide drawn live in a window")
    func itAgreesWithTheHostedLiveCanvas() async throws {
        try photo("live.png")
        let slide = slide(over: "live.png", title: "Drawn live")
        let size = CGSize(width: 320, height: 180)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false
        )
        let view = NSHostingView(rootView: LampPresentationSlideCanvas(
            slide: slide, deck: LampPresentationDeck(title: "Live", slides: [slide]), store: store, compact: true
        ).frame(width: size.width, height: size.height))
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        let liveImage = try #require(try settled(view).cgImage)
        let scale = CGFloat(liveImage.width) / size.width
        let picture = try #require(await LampSlidePictures.draw(
            .init(slide: slide, style: style, store: store, size: size, scale: scale), on: shelf
        ))
        #expect(picture.image.width == liveImage.width && picture.image.height == liveImage.height)
        let off = try differing(picture.image, liveImage)
        #expect(off < 0.005, "\(off * 100)% of channels differ")
    }

    @Test("A change to anything a slide's picture is drawn from draws it again")
    func anyRequestFieldChangeRedraws() async throws {
        try photo("fields.png")
        let slide = slide(over: "fields.png")
        let base = request(slide)
        let first = try #require(await LampSlidePictures.draw(base, on: shelf))
        #expect(shelf.drawn == 1)
        // Asked again, as a row scrolled back into view asks: kept.
        #expect(LampSlidePictures.kept(base, on: shelf)?.image === first.image)
        #expect(await LampSlidePictures.draw(base, on: shelf)?.image === first.image)
        #expect(shelf.drawn == 1)

        var changed = slide
        changed.blocks[1].text = "Changed"
        let otherRoot = root.appendingPathComponent("Other", isDirectory: true)
        var theme = style.theme
        theme.backgroundColor = "#204060"
        let variants: [(String, LampSlidePictures.Request)] = [
            ("slide", { var r = base; r.slide = changed; return r }()),
            ("style", { var r = base; r.style.theme = theme; return r }()),
            ("library", { var r = base; r.store = LampPresentationDeckStore(rootURL: otherRoot); return r }()),
            ("size", { var r = base; r.size = CGSize(width: 288, height: 162); return r }()),
            ("scale", { var r = base; r.scale = 3; return r }()),
            ("direction", { var r = base; r.direction = .rightToLeft; return r }()),
            ("weight", { var r = base; r.legibilityWeight = .bold; return r }()),
            ("type size", { var r = base; r.dynamicTypeSize = .xxxLarge; return r }()),
        ]
        // Each against the slide as first drawn, on a shelf of its own: on
        // one, each variant drawn would take the place of the one before.
        for (name, variant) in variants {
            let shelf = LampSlidePictures.Shelf()
            _ = await LampSlidePictures.draw(base, on: shelf)
            #expect(LampSlidePictures.kept(variant, on: shelf) == nil, "\(name) changed, still kept")
            _ = await LampSlidePictures.draw(variant, on: shelf)
            #expect(shelf.drawn == 2, "\(name) changed, not drawn again")
        }
    }

    @Test("A replaced file drops the picture of the slide drawn from it, and only that one")
    func aReplacedFileDropsOnlyItsSlidesPicture() async throws {
        let replaced = try photo("replaced.png")
        try photo("left.png")
        let first = request(slide(over: "replaced.png"))
        let second = request(slide(over: "left.png", title: "Another slide"))
        let drawnFirst = try #require(await LampSlidePictures.draw(first, on: shelf))
        let drawnSecond = try #require(await LampSlidePictures.draw(second, on: shelf))
        #expect(LampSlidePictures.kept(first, on: shelf)?.image === drawnFirst.image)

        try photo("replaced.png", red: 0.6, width: 400)
        await LampPresentationAssetImageCache.rereadRevisions(of: [replaced])
        #expect(LampSlidePictures.kept(first, on: shelf) == nil, "the file it was drawn from was replaced")
        #expect(LampSlidePictures.kept(second, on: shelf)?.image === drawnSecond.image)
        let redrawn = try #require(await LampSlidePictures.draw(first, on: shelf))
        #expect(redrawn.image !== drawnFirst.image)
        #expect(shelf.drawn == 3)
    }

    @Test("Asking whether a picture is kept reads no revision from the disk on the main thread")
    func keptReadsNoRevisionOnMain() async throws {
        let url = try photo("asked.png")
        let request = request(slide(over: "asked.png"))
        let drawn = try #require(await LampSlidePictures.draw(request, on: shelf))
        let before = LampPresentationAssetImageCache.revisionsReadOnMain(of: url)
        for _ in 0..<20 {
            #expect(LampSlidePictures.kept(request, on: shelf)?.image === drawn.image)
        }
        // Its revision let go, as one is past the most kept: not kept, as
        // it can't be vouched for, and still not read here.
        LampPresentationAssetRevisions.shared.forget([url])
        #expect(LampSlidePictures.kept(request, on: shelf) == nil)
        #expect(LampPresentationAssetImageCache.revisionsReadOnMain(of: url) == before)
        // Drawn for again, the files are read off the main thread and
        // stamped anew, as after any letting go: drawn again, and nothing
        // read here.
        #expect(await LampSlidePictures.draw(request, on: shelf) != nil)
        #expect(shelf.drawn == 2)
        #expect(LampPresentationAssetImageCache.revisionsReadOnMain(of: url) == before)
    }

    @Test("A file replaced while its slide is drawn leaves only a picture of the file as it is now kept")
    func aFileReplacedMidDrawKeepsNothing() async throws {
        try photo("midway.png")
        let request = request(slide(over: "midway.png"))
        let old = try #require(await LampSlidePictures.draw(request, on: LampSlidePictures.Shelf()))
        var replacedOnce = false
        // Let go at the end: held, the closure holds the suite, which
        // then never lets its pictures go.
        defer { shelf.betweenDrawAndCheck = nil }
        shelf.betweenDrawAndCheck = { [self] in
            guard !replacedOnce else { return }
            replacedOnce = true
            _ = try? photo("midway.png", red: 0.7, width: 480)
        }
        let shown = try #require(await LampSlidePictures.draw(request, on: shelf))
        #expect(replacedOnce)
        #expect(shelf.drawn == 2, "drawn \(shelf.drawn) times")
        #expect(LampSlidePictures.kept(request, on: shelf)?.image === shown.image)
        #expect(Self.difference(shown.image, old.image) > 0.05, "kept a picture of the file replaced")
    }

    @Test("A file changed and changed back as its slide is drawn leaves nothing kept")
    func aTableChangeDuringTheDrawKeepsNothing() async throws {
        let url = try photo("flicker.png")
        let request = request(slide(over: "flicker.png"))
        _ = try #require(await LampSlidePictures.files(of: request))
        let revision = LampPresentationAssetImageCache.freshRevision(of: url)
        shelf.betweenDrawAndCheck = {
            // Read as another revision, then as the one it had.
            _ = LampPresentationAssetRevisions.shared.freshRevision(of: url, read: { _ in "\(revision)-other" })
            _ = LampPresentationAssetRevisions.shared.freshRevision(of: url, read: { _ in revision })
        }
        _ = try #require(LampSlidePictures.drawNow(request, on: shelf))
        #expect(shelf.entry(LampSlidePictures.key(request)) == nil, "kept though its file changed as it was drawn")
    }

    @Test("A slide whose file is found elsewhere as it is drawn keeps nothing")
    func aFileFoundElsewhereKeepsNothing() async throws {
        try photo("here.png")
        let elsewhere = try photo("elsewhere.png", red: 0.7)
        let request = request(slide(over: "here.png"))
        _ = try #require(await LampSlidePictures.files(of: request))
        shelf.resolving = { block, found in block.assetPath == "Assets/here.png" ? elsewhere : found }
        _ = try #require(LampSlidePictures.drawNow(request, on: shelf))
        #expect(shelf.entry(LampSlidePictures.key(request)) == nil, "kept though drawn from a file it wasn't labelled with")
        shelf.resolving = nil
        _ = try #require(LampSlidePictures.drawNow(request, on: shelf))
        #expect(shelf.entry(LampSlidePictures.key(request)) != nil)
    }

    @Test("A slide drawn without a file it couldn't find is drawn again once the file is there")
    func aFileFoundAfterItsSlideWasDrawnIsDrawn() async throws {
        // Not there yet, as a photo still to sync.
        let missing = request(slide(over: "later.png"))
        let without = try #require(await LampSlidePictures.draw(missing, on: shelf))
        let url = try photo("later.png", red: 0.8)
        await LampPresentationAssetImageCache.rereadRevisions(of: [url])
        let with = try #require(await LampSlidePictures.draw(missing, on: shelf))
        #expect(shelf.drawn == 2)
        #expect(Self.difference(with.image, without.image) > 0.05, "still shown without its photo")

        // A path that led out of the library, so to no file, replaced by the
        // photo itself.
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-outside-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: outside) }
        let placed = try photo("placed.png", red: 0.8)
        try FileManager.default.moveItem(at: placed, to: outside)
        let link = root.appendingPathComponent("Presentations/Assets/linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let linked = request(slide(over: "linked.png"))
        let nowhere = try #require(await LampSlidePictures.draw(linked, on: shelf))
        try FileManager.default.removeItem(at: link)
        try FileManager.default.copyItem(at: outside, to: link)
        await LampPresentationAssetImageCache.rereadRevisions(of: [link])
        let found = try #require(await LampSlidePictures.draw(linked, on: shelf))
        #expect(shelf.drawn == 4, "kept the picture drawn while its path led nowhere")
        #expect(Self.difference(found.image, nowhere.image) > 0.05, "still shown without its photo")
    }

    @Test("A watcher made after the table of them was let go begins where none began before")
    func aNewWatcherBeginsAtANewEpoch() {
        let changes = LampPresentationAssetChanges()
        let folder = URL(fileURLWithPath: "/lamp-epochs-\(UUID().uuidString)")
        let url = folder.appendingPathComponent("watched.png")
        let first = changes.change(of: url)
        let began = first.generation
        for index in 0..<LampPresentationAssetRevisions.keptAtMost {
            _ = changes.change(of: folder.appendingPathComponent("\(index).png"))
        }
        let second = changes.change(of: url)
        #expect(second !== first)
        #expect(second.generation != began, "a row taking the new watcher would keep its task and its stale picture")
    }

    @Test("A slide whose speaker notes alone changed keeps its picture")
    func aNotesEditKeepsThePicture() async throws {
        try photo("notes.png")
        var slide = slide(over: "notes.png")
        let drawn = try #require(await LampSlidePictures.draw(request(slide), on: shelf))
        slide.speakerNotes = "Say this slowly."
        #expect(LampSlidePictures.kept(request(slide), on: shelf)?.image === drawn.image, "drawn again for its notes")
        #expect(shelf.drawn == 1)
    }

    @Test("The slides' encodings held stay within their bound in bytes")
    func encodingsHeldAreBounded() {
        let text = String(repeating: "A long title. ", count: 50_000)
        for index in 0..<20 {
            _ = request(LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: text + "\(index)")]))
        }
        #expect(LampSlidePictures.SlideBytes.heldBytes <= LampSlidePictures.SlideBytes.bytesAtMost)
    }

    @Test("A revision that changes, even back, is stamped anew, and a clear never stamps a file as before")
    func stampsAreNeverReused() throws {
        let table = LampPresentationAssetRevisions()
        let url = URL(fileURLWithPath: "/lamp-stamps-\(UUID().uuidString)/one.png")
        func stamp(reading revision: String, at url: URL) -> UInt64? {
            _ = table.freshRevision(of: url, read: { _ in revision })
            return table.stamp(of: url)
        }
        let first = try #require(stamp(reading: "a", at: url))
        #expect(stamp(reading: "a", at: url) == first, "read again as it was, stamped anew")
        let changed = try #require(stamp(reading: "b", at: url))
        let back = try #require(stamp(reading: "a", at: url))
        #expect(changed != first)
        #expect(back != first && back != changed, "changed back, stamped as before")
        var given: Set<UInt64> = [first, changed, back]
        for index in 0..<LampPresentationAssetRevisions.keptAtMost {
            let other = url.deletingLastPathComponent().appendingPathComponent("\(index).png")
            if let stamped = stamp(reading: "a", at: other) { given.insert(stamped) }
        }
        #expect(table.stamp(of: url) == nil, "not let go past the most kept")
        let afterClear = try #require(stamp(reading: "a", at: url))
        #expect(!given.contains(afterClear), "a clear stamped a file as before")
    }

    @Test("Letting the revisions go tells every slide watching one")
    func aClearTellsEveryWatcher() async {
        let table = LampPresentationAssetRevisions()
        let folder = URL(fileURLWithPath: "/lamp-clear-\(UUID().uuidString)")
        let url = folder.appendingPathComponent("watched.png")
        _ = table.freshRevision(of: url, read: { _ in "a" })
        let change = LampPresentationAssetChanges.shared.change(of: url)
        let generation = change.generation
        for index in 0..<LampPresentationAssetRevisions.keptAtMost {
            _ = table.freshRevision(of: folder.appendingPathComponent("\(index).png"), read: { _ in "a" })
        }
        await Self.mainQueueTurn()
        #expect(change.generation > generation, "a row showing a picture of a file let go wasn't told")
    }

    @Test("Watchers let go past the most kept are told")
    func droppedWatchersAreTold() async {
        let changes = LampPresentationAssetChanges()
        let folder = URL(fileURLWithPath: "/lamp-watchers-\(UUID().uuidString)")
        let watched = changes.change(of: folder.appendingPathComponent("watched.png"))
        let generation = watched.generation
        for index in 0..<LampPresentationAssetRevisions.keptAtMost {
            _ = changes.change(of: folder.appendingPathComponent("\(index).png"))
        }
        await Self.mainQueueTurn()
        #expect(watched.generation > generation, "a row holding a watcher let go is never told again")
        #expect(changes.change(of: folder.appendingPathComponent("watched.png")) !== watched)
    }

    /// Returns once the main queue has run what was put on it before.
    private static func mainQueueTurn() async {
        await withCheckedContinuation { (turned: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { turned.resume() }
        }
    }

    /// The share of channels in which two pictures differ by more than a
    /// tenth, drawn at the first's size.
    static func difference(_ one: CGImage, _ other: CGImage) -> Double {
        func bytes(_ image: CGImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: one.width * one.height * 4)
            data.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: one.width, height: one.height, bitsPerComponent: 8,
                    bytesPerRow: one.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
                context?.draw(image, in: CGRect(x: 0, y: 0, width: one.width, height: one.height))
            }
            return data
        }
        let a = bytes(one), b = bytes(other)
        let differing = zip(a, b).filter { abs(Int($0) - Int($1)) > 25 }.count
        return Double(differing) / Double(max(a.count, 1))
    }

    @Test("Slides naming files whose names differ only in their bytes are different slides")
    func filesAreNamedByTheirBytes() throws {
        let composed = "Assets/caf\u{E9}.png"
        let decomposed = "Assets/cafe\u{301}.png"
        #expect(composed == decomposed, "Swift takes the two as one")
        func slide(_ path: String) -> LampPresentationSlide {
            LampPresentationSlide(id: "same", layout: .title, blocks: [
                .init(id: "picture", kind: .image, assetPath: path, altText: "A", placement: .background),
            ])
        }
        #expect(request(slide(composed)) != request(slide(decomposed)))
        var both = slide(composed)
        both.blocks.append(.init(id: "other", kind: .image, assetPath: decomposed, altText: "B"))
        #expect(LampSlidePictures.readFiles(of: both, in: store)?.count == 2)
    }

    @Test("A size no list could give is neither kept nor drawn")
    func undrawableSizesAreRefused() async throws {
        let slide = LampPresentationSlide(layout: .title, blocks: [.init(kind: .title, text: "Sized")])
        let sized: [(CGSize, CGFloat)] = [
            (CGSize(width: CGFloat.infinity, height: 180), 2), (CGSize(width: CGFloat.nan, height: 180), 2),
            (CGSize(width: 0, height: 0), 2), (CGSize(width: 100_000, height: 56_250), 2),
            // Small as drawn, but its photos are read at a scale of 1.
            (CGSize(width: 100_000, height: 56_250), 0.01),
        ]
        for (size, scale) in sized {
            let request = LampSlidePictures.Request(slide: slide, style: style, store: store, size: size, scale: scale)
            #expect(LampSlidePictures.kept(request, on: shelf) == nil)
            #expect(await LampSlidePictures.draw(request, on: shelf) == nil, "drawn at \(size)")
        }
        #expect(shelf.drawn == 0)
    }

    @Test("Slides whose frames size with names that differ only in their bytes don't share a picture")
    func sizingNamesAreComparedByTheirBytes() async throws {
        func slide(sizingWith name: String) -> LampPresentationSlide {
            LampPresentationSlide(
                id: "sized", layout: .title, blocks: [.init(id: "title", kind: .title, text: "Sized", frame: "a")],
                composition: .init(frames: [
                    .init(name: "a", x: 0.1, y: 0.1, width: 0.5, height: 0.5, size: 44, sizeWith: name),
                ])
            )
        }
        let composed = request(slide(sizingWith: "caf\u{E9}"))
        let decomposed = request(slide(sizingWith: "cafe\u{301}"))
        #expect(composed.slide == decomposed.slide, "Swift takes the two as one")
        #expect(composed != decomposed)
        _ = try #require(await LampSlidePictures.draw(composed, on: shelf))
        #expect(LampSlidePictures.kept(decomposed, on: shelf) == nil, "the other sizing group's picture shown")
    }

    @Test("An older draw whose file changed as it drew leaves a newer draw's picture kept")
    func anOlderDrawLeavesANewerPictureKept() async throws {
        let url = try photo("overlap.png")
        let request = request(slide(over: "overlap.png"))
        let key = LampSlidePictures.key(request)
        var newer: LampSlidePictures.Entry?
        // Let go at the end: held, the closure holds the suite, which
        // then never lets its pictures go.
        defer { shelf.betweenDrawAndCheck = nil }
        shelf.betweenDrawAndCheck = { [self] in
            guard newer == nil else { return }
            _ = try? photo("overlap.png", red: 0.7, width: 480)
            _ = LampPresentationAssetImageCache.freshRevision(of: url)
            // A draw begun after the file was replaced keeps its picture.
            guard let labels = LampSlidePictures.labels(of: request),
                  let picture = LampSlidePictures.render(request) else { return }
            newer = .init(request: request, image: picture.image, label: picture.label, labels: labels)
            shelf.keep(newer!, key)
        }
        let shown = await LampSlidePictures.draw(request, on: shelf)
        #expect(newer != nil)
        #expect(shelf.entry(key) === newer, "an older draw took a newer picture's place")
        #expect(shown?.image === newer?.image)
        #expect(shelf.drawn == 1)
    }

    @Test("A draw cancelled as its files are checked after it hands back nothing")
    func aDrawCancelledAtItsCheckGivesNothing() async throws {
        try photo("cancelled.png")
        let request = request(slide(over: "cancelled.png"))
        shelf.betweenDrawAndCheck = { withUnsafeCurrentTask { $0?.cancel() } }
        let drawn = await Task { @MainActor [shelf] in await LampSlidePictures.draw(request, on: shelf) }.value
        #expect(drawn == nil, "a picture handed back to an asking that had gone")
        // Drawn with nothing changed as it was, it is kept for the next asking.
        #expect(LampSlidePictures.kept(request, on: shelf) != nil)
    }

    @Test("A read not yet begun moves up the line as its row comes on screen, and down as it goes", .timeLimit(.minutes(1)))
    func aWaitingReadFollowsItsRow() async throws {
        let begun = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        // Every reader busy, so the row's read waits in the line; let go
        // however the test ends, so the line goes on for the next.
        let busy = (0..<3).map { _ in
            Task.detached { await LampSlidePictureReads.read { _ in begun.signal(); gate.wait() } }
        }
        var released = false
        defer { if !released { for _ in 0..<3 { gate.signal() } } }
        Self.wait(for: begun, times: 3)
        let waiter = LampSlidePictures.Waiter()
        // Told as the read joins the line; ends, failing, if the test is
        // cancelled first, as its time limit cancels it.
        let (joined, joining) = AsyncStream<Void>.makeStream()
        waiter.reads.added = { joining.yield() }
        let read = Task { await LampSlidePictureReads.read(following: waiter.reads) { _ in } }
        var iterator = joined.makeAsyncIterator()
        try #require(await iterator.next() != nil, "never joined the line")
        #expect(waiter.reads.queued == [.normal])
        waiter.visible = true
        #expect(waiter.reads.queued == [.high], "left behind slides laid out ahead")
        waiter.visible = false
        #expect(waiter.reads.queued == [.normal])
        for _ in 0..<3 { gate.signal() }
        released = true
        for task in busy { await task.value }
        await read.value
        #expect(waiter.reads.queued.isEmpty)
    }

    @Test("A slide is encoded once, however many copies of it ask for its picture")
    func aSlideIsEncodedOnce() {
        let slide = slide(over: "once.png")
        let before = LampSlidePictures.SlideBytes.encodings
        let first = request(slide)
        let copy = slide
        let again = request(copy)
        #expect(LampSlidePictures.SlideBytes.encodings - before == 1, "encoded for each copy")
        #expect(first == again)

        var reformed = slide
        reformed.blocks[1].text = "A slide over a phot\u{F6}"
        let composed = request(reformed)
        reformed.blocks[1].text = "A slide over a photo\u{308}"
        let decomposed = request(reformed)
        #expect(LampSlidePictures.SlideBytes.encodings - before == 3)
        #expect(composed != decomposed)
    }

    private nonisolated static func wait(for semaphore: DispatchSemaphore, times: Int) {
        for _ in 0..<times { semaphore.wait() }
    }

    @Test("A kept picture counts its slide toward the shelf's bound")
    func aKeptPictureCountsItsSlide() async throws {
        var slide = slide(over: "none.png")
        slide.speakerNotes = String(repeating: "A long note. ", count: 80_000)
        let request = request(slide)
        let picture = try #require(LampSlidePictures.render(request))
        let entry = LampSlidePictures.Entry(request: request, image: picture.image, label: picture.label, labels: [])
        let pixels = picture.image.bytesPerRow * picture.image.height
        #expect(LampSlidePictures.Shelf.cost(of: entry) >= pixels + 80_000 * 13, "a slide's notes held uncounted")
    }

    @Test("A check whose row has gone reads nothing and lets nothing go")
    func aCancelledCheckLetsNothingGo() async throws {
        try photo("gone.png")
        let request = request(slide(over: "gone.png"))
        _ = try #require(await LampSlidePictures.draw(request, on: shelf))
        try photo("gone.png", red: 0.7, width: 480)
        let check = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await LampSlidePictures.isStillKept(request, on: shelf)
        }
        #expect(await check.value, "taken as changed by a row that had gone")
        #expect(shelf.entry(LampSlidePictures.key(request)) != nil, "let go by a check whose row had gone")
        #expect(await !LampSlidePictures.isStillKept(request, on: shelf))
    }

    @Test("A read of a slide's files stops between one file and the next once cancelled")
    func aReadOfFilesStopsBetweenFiles() throws {
        try photo("one.png")
        try photo("two.png")
        try photo("three.png")
        var slide = slide(over: "one.png")
        slide.blocks.append(.init(kind: .image, assetPath: "Assets/two.png", altText: "B"))
        slide.blocks.append(.init(kind: .image, assetPath: "Assets/three.png", altText: "C"))
        var asked = 0
        let read = LampSlidePictures.readFiles(of: slide, in: store, cancelled: { asked += 1; return asked > 1 })
        #expect(read == nil)
        #expect(asked == 2, "asked \(asked) times")
    }

    @Test("Letting one file's pictures go keeps another's")
    func forgettingOneFileKeepsAnother() throws {
        let one = try photo("kept-one.png", width: 1_600)
        let two = try photo("kept-two.png", width: 1_600)
        let theme = LampPresentationDeck(title: "Two", slides: []).theme
        let box = CGSize(width: 320, height: 180)
        for url in [one, two] {
            #expect(LampPresentationAssetImageCache.image(at: url, tint: nil, theme: theme, covering: box) != nil)
        }
        LampPresentationAssetImageCache.forgetReducedPictures(of: one)
        for url in [one, two] {
            _ = LampPresentationAssetImageCache.image(at: url, tint: nil, theme: theme, covering: box)
        }
        #expect(LampPresentationAssetImageCache.reducedReads(of: one).all == 2)
        #expect(LampPresentationAssetImageCache.reducedReads(of: two).all == 1, "another file's picture let go")
    }

    @Test("Pictures stay held while any suite holds them")
    func holdsAreCounted() {
        // This suite holds them from its start.
        LampPresentationAssetImageCache.holdsPictures = true
        LampPresentationAssetImageCache.holdsPictures = false
        #expect(LampPresentationAssetImageCache.holdsPictures, "another suite's letting go let this one's go")
    }

    @Test("A slide drawn at twice the scale reads its picture at twice the size")
    func scaleDoublesTheReadSize() async throws {
        let url = try photo("scaled.png", width: 1_600)
        let slide = slide(over: "scaled.png")
        let box = { (scale: CGFloat) in CGSize(width: 320 * scale, height: 180 * scale) }
        func isRead(_ scale: CGFloat) -> Bool {
            LampPresentationAssetImageCache.isRead(at: url, tint: nil, theme: style.theme, covering: box(scale))
        }
        #expect(!isRead(1) && !isRead(2))
        let twice = try #require(await LampSlidePictures.draw(request(slide, scale: 2), on: shelf))
        #expect(twice.image.width == 640)
        #expect(isRead(2) && !isRead(1), "read for another scale than it was drawn at")
        let once = try #require(await LampSlidePictures.draw(request(slide, scale: 1), on: shelf))
        #expect(once.image.width == 320)
        #expect(isRead(1))
    }
}
}
#endif
