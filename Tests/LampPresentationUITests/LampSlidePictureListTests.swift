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

/// A slide list asks for its slides' pictures as rows come on screen
/// (`LampSlidePicture`): each slide's files and pictures are read off the
/// main thread, then slides are drawn one a turn of the run loop, those
/// on screen first.
///
/// Turns are held while a test lines slides up, and every wait is on the
/// pipeline's own news (`LampSlidePictures.changed`), never a clock.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(10)))
final class LampSlidePictureListTests {
    private let shelf = LampSlidePictures.Shelf()
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("lamp-slide-picture-list-\(UUID().uuidString)", isDirectory: true)
    private var store: LampPresentationDeckStore { LampPresentationDeckStore(rootURL: root) }
    private let style = LampPresentationSlideStyle(theme: LampPresentationTheme.builtIn[0], aspectRatio: .widescreen)
    private var turns: LampSlidePictures.Turns { LampSlidePictures.turns }
    /// The windows rows are shown in, held for the test: let go, a window
    /// takes its row with it, which cancels the row's asking.
    private var windows: [NSWindow] = []

    init() throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Presentations/Assets"), withIntermediateDirectories: true
        )
        LampPresentationAssetImageCache.holdsPictures = true
        LampPresentationAssetImageCache.countsByFile(true)
    }

    deinit {
        MainActor.assumeIsolated {
            LampSlidePictures.turns.held = false
            LampSlidePictures.turns.drawnInTurn = nil
            LampSlidePictures.changed = nil
        }
        LampPresentationAssetImageCache.countsByFile(false)
        LampPresentationAssetImageCache.holdsPictures = false
        try? FileManager.default.removeItem(at: root)
    }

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
        ])
    }

    private func request(_ slide: LampPresentationSlide, scale: CGFloat = 2) -> LampSlidePictures.Request {
        .init(slide: slide, style: style, store: store, size: CGSize(width: 320, height: 180), scale: scale)
    }

    /// Returns once `done`, looked at each time the pipeline has news, or
    /// once the test is cancelled, as its time limit cancels it.
    private func until(_ done: @escaping @MainActor () -> Bool, _ what: String = "") async {
        if done() { return }
        let waiting = Waiting()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
                waiting.finished = finished
                LampSlidePictures.changed = {
                    guard done() else { return }
                    waiting.finish()
                }
            }
        } onCancel: {
            Task { @MainActor in waiting.finish() }
        }
        LampSlidePictures.changed = nil
        #expect(done(), "never \(what)")
    }

    @MainActor
    private final class Waiting {
        var finished: CheckedContinuation<Void, Never>?
        func finish() {
            finished?.resume()
            finished = nil
        }
    }

    /// A slide asked for by a row: a task, as a row's is.
    private func ask(
        _ request: LampSlidePictures.Request, visible: Bool = false
    ) -> Task<LampSlidePictures.Picture?, Never> {
        let waiter = LampSlidePictures.Waiter()
        waiter.visible = visible
        let shelf = shelf
        return Task { await LampSlidePictures.picture(request, on: shelf, for: waiter) }
    }

    @Test("A list's slide is drawn from pictures read off the main thread, at its scale")
    func aListsSlideReadsNothingOnTheMainThread() async throws {
        let url = try photo("read.png", width: 1_600)
        let request = request(slide(over: "read.png"), scale: 2)
        let picture = try #require(await ask(request).value)
        #expect(picture.image.width == 640)
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).onMain == 0)
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).all == 1)
        #expect(LampPresentationAssetImageCache.revisionsReadOnMain(of: url) == 0)
        #expect(LampSlidePictures.kept(request, on: shelf)?.image === picture.image)
    }

    @Test("Slides on screen are drawn before slides laid out ahead")
    func slidesOnScreenAreDrawnFirst() async throws {
        for name in ["a.png", "b.png", "c.png"] { try photo(name) }
        var order: [String] = []
        turns.drawnInTurn = { order.append($0.slide.blocks[1].text) }
        turns.held = true
        let ahead = ask(request(slide(over: "a.png", title: "ahead")))
        await until { self.turns.waitingCount == 1 }
        let onScreen = ask(request(slide(over: "b.png", title: "on screen")), visible: true)
        let further = ask(request(slide(over: "c.png", title: "further")))
        await until { self.turns.waitingCount == 3 }
        turns.held = false
        _ = await (ahead.value, onScreen.value, further.value)
        #expect(order == ["on screen", "ahead", "further"])
    }

    @Test("Slides are drawn one a turn of the run loop")
    func oneSlideIsDrawnATurn() async throws {
        for name in ["a.png", "b.png", "c.png"] { try photo(name) }
        // Each draw leaves a mark on the main queue: one a turn, each mark
        // runs before the next draw.
        var marks: [Int] = []
        turns.drawnInTurn = { [shelf] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { marks.append(shelf.drawn) } }
        }
        turns.held = true
        let asked = ["a.png", "b.png", "c.png"].map { ask(request(slide(over: $0, title: $0))) }
        await until { self.turns.waitingCount == 3 }
        turns.held = false
        for task in asked { _ = await task.value }
        // Behind every mark on the main queue.
        await withCheckedContinuation { (behind: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { behind.resume() }
        }
        #expect(marks == [1, 2, 3])
    }

    @Test("A slide scrolled past before its turn leaves the line and isn't drawn")
    func aSlideScrolledPastIsNotDrawn() async throws {
        try photo("gone.png")
        try photo("kept.png")
        var drawn: [String] = []
        turns.drawnInTurn = { drawn.append($0.slide.blocks[1].text) }
        turns.held = true
        let gone = ask(request(slide(over: "gone.png", title: "gone")))
        let stays = ask(request(slide(over: "kept.png", title: "stays")))
        await until { self.turns.waitingCount == 2 }
        gone.cancel()
        await until { self.turns.waitingCount == 1 }
        turns.held = false
        #expect(await gone.value == nil)
        #expect(await stays.value != nil)
        #expect(drawn == ["stays"])
    }

    @Test("A slide whose pictures a cache let go before its turn has them read again off the main thread")
    func picturesLetGoBeforeTheTurnAreReadAgainOffTheMainThread() async throws {
        let url = try photo("let-go.png", width: 1_600)
        let request = request(slide(over: "let-go.png"), scale: 2)
        turns.held = true
        let asked = ask(request)
        await until({ self.turns.waitingCount == 1 }, "lined up")
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).all == 1)
        LampPresentationAssetImageCache.forgetReducedPictures(of: url)
        turns.held = false
        #expect(await asked.value != nil)
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).onMain == 0, "read on the main thread as it was drawn")
        #expect(LampPresentationAssetImageCache.reducedReads(of: url).all == 2)
        #expect(shelf.drawn == 1)
    }

    @Test("A slide whose file is replaced as it is drawn is drawn again and kept")
    func aFileReplacedAsItIsDrawnIsDrawnAgain() async throws {
        try photo("midway.png")
        let request = request(slide(over: "midway.png"))
        var replaced = false
        shelf.betweenDrawAndCheck = { [self] in
            guard !replaced else { return }
            replaced = true
            _ = try? photo("midway.png", red: 0.7, width: 480)
        }
        let drawn = try #require(await ask(request).value)
        #expect(replaced && shelf.drawn == 2, "drawn \(shelf.drawn) times")
        #expect(LampSlidePictures.kept(request, on: shelf)?.image === drawn.image, "the row would show a picture of the file replaced")
    }

    @Test("A kept slide whose path led nowhere is drawn again once it leads to a file")
    func aPathThatLedNowhereIsFoundAgain() async throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-outside-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: outside) }
        try photo("placed.png")
        try FileManager.default.moveItem(at: root.appendingPathComponent("Presentations/Assets/placed.png"), to: outside)
        let link = root.appendingPathComponent("Presentations/Assets/linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let request = request(slide(over: "linked.png"))
        _ = try #require(await ask(request).value)
        #expect(LampSlidePictures.kept(request, on: shelf) != nil)
        #expect(await LampSlidePictures.isStillKept(request, on: shelf))

        // The link out of the library replaced by the picture itself.
        try FileManager.default.removeItem(at: link)
        try FileManager.default.copyItem(at: outside, to: link)
        #expect(await !LampSlidePictures.isStillKept(request, on: shelf), "kept though its path now leads to a file")
        #expect(LampSlidePictures.kept(request, on: shelf) == nil)
        _ = try #require(await ask(request).value)
        #expect(shelf.drawn == 2)
    }

    // MARK: - The row

    private func host(_ view: some View, width: CGFloat = 320) -> NSHostingView<AnyView> {
        // The slide's own size, so its middle is the window's.
        let frame = NSRect(x: 0, y: 0, width: width, height: width * 9 / 16)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: AnyView(
            view.environment(\.lampSlidePictureShelf, shelf).frame(width: width).fixedSize(horizontal: false, vertical: true)
        ))
        window.contentView = hosting
        windows.append(window)
        hosting.frame = frame
        hosting.layoutSubtreeIfNeeded()
        return hosting
    }

    /// The view drawn once two looks running agree. Each turn runs what is
    /// waiting and doesn't wait.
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

    /// The colour at the middle of the slide, as 8-bit sRGB.
    private func middle(_ rep: NSBitmapImageRep) throws -> (r: Int, g: Int, b: Int) {
        let colour = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsWide * 9 / 32)?.usingColorSpace(.sRGB))
        return (Int(colour.redComponent * 255), Int(colour.greenComponent * 255), Int(colour.blueComponent * 255))
    }

    /// The slide's ground as a window draws it: a view of that colour alone.
    private func ground() throws -> (r: Int, g: Int, b: Int) {
        let colour = try #require(Color(lampDeckHex: style.theme.backgroundColor))
        return try middle(try settled(host(colour.aspectRatio(16 / 9, contentMode: .fit))))
    }

    private func near(_ a: (r: Int, g: Int, b: Int), _ b: (r: Int, g: Int, b: Int)) -> Bool {
        abs(a.r - b.r) <= 3 && abs(a.g - b.g) <= 3 && abs(a.b - b.b) <= 3
    }

    /// The share of `rep`'s pixels that are `ground`: a slide's words are
    /// set over a wash toward its ground, so one point can be either.
    private func groundShare(_ rep: NSBitmapImageRep, _ ground: (r: Int, g: Int, b: Int)) throws -> Double {
        var on = 0
        var all = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 4) {
                let colour = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let pixel = (Int(colour.redComponent * 255), Int(colour.greenComponent * 255), Int(colour.blueComponent * 255))
                if near(pixel, ground) { on += 1 }
                all += 1
            }
        }
        return Double(on) / Double(max(all, 1))
    }

    /// The slides drawn in turn, as the rows asked for them.
    private func recordDrawn() -> () -> [LampSlidePictures.Request] {
        var drawn: [LampSlidePictures.Request] = []
        turns.drawnInTurn = { drawn.append($0) }
        return { drawn }
    }

    /// Whether the last slide drawn is kept.
    private func lastKept(_ drawn: () -> [LampSlidePictures.Request]) -> Bool {
        drawn().last.map { LampSlidePictures.kept($0, on: shelf) != nil } ?? false
    }

    @Test("A row whose picture the shelf let go still sees its file replaced", .timeLimit(.minutes(1)))
    func aRowWatchesItsFilesAfterItsPictureIsLetGo() async throws {
        try photo("watched.png", red: 0.9)
        let drawn = recordDrawn()
        let view = host(LampSlidePicture(slide: slide(over: "watched.png"), style: style, store: store))
        await until({ self.lastKept(drawn) }, "kept the picture")
        let request = try #require(drawn().last)
        // Let go, as a shelf short of memory lets it go, while the row shows it.
        shelf.drop(LampSlidePictures.key(request))
        _ = try settled(view)
        #expect(shelf.drawn == 1)

        try photo("watched.png", red: 0.2, width: 480)
        // Its revision read again, as a sweep or another slide reads it.
        _ = await LampSlidePictures.files(of: request)
        await until({ self.shelf.drawn == 2 && self.lastKept(drawn) }, "drawn again for its replaced file")
    }

    @Test("A row laid out again with its slide encodes nothing", .timeLimit(.minutes(1)))
    func aRowLaidOutAgainEncodesNothing() async throws {
        try photo("again.png", red: 0.9)
        let slide = slide(over: "again.png")
        let drawn = recordDrawn()
        let view = host(LampSlidePicture(slide: slide, style: style, store: store))
        await until({ self.lastKept(drawn) }, "kept the picture")
        _ = try settled(view)
        let encodings = LampSlidePictures.SlideBytes.encodings
        // Laid out again at another width each time, so the row asks for
        // its picture afresh, with the slide it was given.
        for width in [300, 310, 320] {
            view.rootView = AnyView(
                LampSlidePicture(slide: slide, style: style, store: store)
                    .environment(\.lampSlidePictureShelf, shelf)
                    .frame(width: CGFloat(width)).fixedSize(horizontal: false, vertical: true)
            )
            _ = try settled(view)
        }
        await until({ self.lastKept(drawn) }, "kept at its width again")
        #expect(LampSlidePictures.SlideBytes.encodings == encodings, "encoded as the row was laid out again")
    }

    @Test("An older draw whose file changed as it drew hands back the newer draw's picture")
    func anOlderDrawHandsBackANewerPicture() async throws {
        let url = try photo("overlap.png")
        let request = request(slide(over: "overlap.png"))
        let key = LampSlidePictures.key(request)
        var newer: LampSlidePictures.Entry?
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
        let picture = try #require(await ask(request).value)
        #expect(newer != nil)
        #expect(shelf.entry(key) === newer, "an older draw took a newer picture's place")
        #expect(picture.image === newer?.image)
        #expect(shelf.drawn == 1, "drawn again though a newer picture was kept")
    }

    @Test("Two rows asking for one picture before it is kept draw it once")
    func twoRowsDrawOnce() async throws {
        try photo("twice.png")
        let request = request(slide(over: "twice.png"))
        turns.held = true
        let first = ask(request)
        let second = ask(request)
        await until({ self.turns.waitingCount == 2 }, "both lined up")
        turns.held = false
        let one = try #require(await first.value)
        let other = try #require(await second.value)
        #expect(shelf.drawn == 1, "drawn \(shelf.drawn) times")
        #expect(one.image === other.image)
    }

    @Test("A slide's picture is kept in the same turn it is drawn")
    func aPictureIsKeptInItsTurn() async throws {
        try photo("turn.png")
        let request = request(slide(over: "turn.png"))
        var keptInTurn: [Bool] = []
        turns.drawnInTurn = { [shelf] in keptInTurn.append(LampSlidePictures.kept($0, on: shelf) != nil) }
        _ = try #require(await ask(request).value)
        #expect(keptInTurn == [true], "kept after its turn, or not at all: \(keptInTurn)")
    }

    @Test("A file replaced and put back as it was while its slide waits is shown as it was put back")
    func aFileReplacedAndPutBackIsShownAsPutBack() async throws {
        let url = try photo("back.png", red: 0.3)
        let original = try Data(contentsOf: url)
        let date = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        let request = request(slide(over: "back.png"))
        let truth = try #require(LampSlidePictures.render(request))
        turns.held = true
        let asked = ask(request)
        await until({ self.turns.waitingCount == 1 }, "lined up")
        // Replaced while it waits, and read as a list reads it.
        try photo("back.png", red: 0.9)
        _ = try #require(await LampSlidePictures.files(of: request))
        let replacement = try #require(LampSlidePictures.render(request))
        #expect(LampSlidePicturesTests.difference(replacement.image, truth.image) > 0.05)
        // Put back as it was, its date too, as soon as it has been drawn.
        var putBack = false
        shelf.betweenDrawAndCheck = {
            guard !putBack else { return }
            putBack = true
            try? original.write(to: url)
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        turns.held = false
        let shown = try #require(await asked.value)
        #expect(putBack)
        let kept = try #require(LampSlidePictures.kept(request, on: shelf))
        #expect(LampSlidePicturesTests.difference(shown.image, truth.image) < 0.01, "shown as it was replaced")
        #expect(LampSlidePicturesTests.difference(kept.image, truth.image) < 0.01, "kept as it was replaced")
    }

    @Test("A row is its slide's shape and ground until its picture arrives, drawn on the shelf it is given")
    func aRowShowsItsGroundUntilItsPictureArrives() async throws {
        try photo("row.png", red: 0.9)
        let slide = slide(over: "row.png", title: "A row")
        let drawn = recordDrawn()
        let ground = try ground()
        turns.held = true
        let view = host(LampSlidePicture(slide: slide, style: style, store: store))
        await until({ self.turns.waitingCount == 1 }, "asked for its picture")
        #expect(view.fittingSize.height == 180)
        let waiting = try groundShare(try settled(view), ground)
        #expect(waiting > 0.99, "\(waiting * 100)% of the row is the slide's ground while its picture is drawn")

        turns.held = false
        await until({ self.lastKept(drawn) }, "kept its picture")
        #expect(shelf.drawn == 1, "drawn \(shelf.drawn) times on the shelf it was given")
        let shown = try groundShare(try settled(view), ground)
        #expect(view.fittingSize.height == 180, "the row changed its height as its picture arrived")
        #expect(shown < 0.5, "the picture never arrived: \(shown * 100)% of the row is its ground")
    }

    @Test("A changed slide keeps its last picture on show while the new one is drawn")
    func aChangedSlideKeepsItsLastPicture() async throws {
        try photo("changing.png", red: 0.9)
        let first = slide(over: "changing.png", title: "Before")
        var changed = first
        changed.blocks[1].text = "After"
        let drawn = recordDrawn()
        let ground = try ground()
        let view = host(LampSlidePicture(slide: first, style: style, store: store))
        await until({ self.lastKept(drawn) }, "kept the first picture")
        let drawnFirst = try settled(view)
        let before = try middle(drawnFirst)
        #expect(try groundShare(drawnFirst, ground) < 0.5, "the first picture never arrived")

        turns.held = true
        view.rootView = AnyView(
            LampSlidePicture(slide: changed, style: style, store: store)
                .environment(\.lampSlidePictureShelf, shelf).frame(width: 320).fixedSize(horizontal: false, vertical: true)
        )
        await until({ self.turns.waitingCount == 1 }, "asked for the changed slide's picture")
        let meanwhile = try middle(try settled(view))
        #expect(near(meanwhile, before), "the last picture went while the new one was drawn: \(meanwhile) for \(before)")
        turns.held = false
        await until({ drawn().count == 2 && self.lastKept(drawn) }, "kept the changed slide's picture")
        #expect(drawn().last?.slide == changed)
    }
}
}
#endif
