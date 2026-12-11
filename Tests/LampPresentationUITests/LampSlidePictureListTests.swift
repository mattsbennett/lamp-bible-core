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

    private func request(
        _ slide: LampPresentationSlide, scale: CGFloat = 2, size: CGSize = CGSize(width: 320, height: 180)
    ) -> LampSlidePictures.Request {
        .init(slide: slide, style: style, store: store, size: size, scale: scale)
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
        // Let go at the end: held, the closure holds the suite, which
        // then never lets its pictures go.
        defer { shelf.betweenDrawAndCheck = nil }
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

    // MARK: - What the Mac strip checked

    /// A flat colour, as a PNG of `side` points.
    private func png(_ colour: NSColor, side: Int = 32) throws -> Data {
        let image = NSImage(size: NSSize(width: side, height: side * 9 / 16), flipped: false) { rect in
            colour.setFill()
            rect.fill()
            return true
        }
        return try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
            .representation(using: .png, properties: [:]))
    }

    /// The colour at the middle of a picture, as 8-bit red and blue.
    private func centre(_ image: CGImage) throws -> (r: Int, b: Int) {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = ((image.height / 2) * image.width + image.width / 2) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 2]))
    }

    @Test("A design's still is among the files a slide's picture is drawn from, its page not")
    // Async, as every test here is: the suite lets its hooks go on the
    // main actor as it ends.
    func aDesignsStillIsDrawnFrom() async {
        let slide = LampPresentationSlide(
            layout: .title, blocks: [.init(kind: .title, text: "Designed")],
            design: .init(page: "Assets/page.html", still: "Assets/still.png", drawn: .init(with: "w"))
        )
        #expect(LampSlidePictures.drawnPaths(of: slide) == ["Assets/still.png"])
    }

    @Test("A picture arriving under a slide on show is seen at the next sweep")
    func aPictureArrivingIsSeenAtASweep() async throws {
        try await withRevisionsHeld {
            let request = request(slide(over: "arriving.png"))
            // Held: a row let go is no row on show.
            let row = try await showing(request)
            defer { withExtendedLifetime(row) {} }
            #expect(LampSlidePictures.kept(request, on: shelf) != nil, "kept drawn without its picture")
            try png(.systemTeal).write(to: root.appendingPathComponent("Presentations/Assets/arriving.png"))
            await shelf.sweep()
            #expect(LampSlidePictures.kept(request, on: shelf) == nil, "the arrived picture wasn't seen")
        }
    }

    @Test("A slide with one picture still missing is drawn again when another is replaced")
    func aChangeIsSeenWhileAnotherFileIsMissing() async throws {
        try await withRevisionsHeld {
            let side = root.appendingPathComponent("Presentations/Assets/side.png")
            try png(.systemTeal).write(to: side)
            let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
                .init(kind: .image, assetPath: "Assets/behind.png", altText: "B", placement: .background),
                .init(kind: .title, text: "Words"),
                .init(kind: .image, assetPath: "Assets/side.png", altText: "S"),
            ])
            let request = request(slide)
            _ = try #require(await ask(request).value)
            #expect(LampSlidePictures.kept(request, on: shelf) != nil)
            try png(.systemOrange).write(to: side)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(90)], ofItemAtPath: side.path)
            _ = await LampSlidePictures.files(of: request)
            #expect(LampSlidePictures.kept(request, on: shelf) == nil, "the side picture was replaced")
        }
    }

    @Test("The video a slide's picture plays is watched by whether it is there and its size")
    func thePictureBehindsVideoIsWatched() async throws {
        try await withRevisionsHeld {
            try png(.systemTeal).write(to: root.appendingPathComponent("Presentations/Assets/still.png"))
            let slide = LampPresentationSlide(layout: .title, blocks: [
                .init(kind: .image, assetPath: "Assets/still.png", altText: "S", placement: .background, video: "Assets/loop.mp4"),
                .init(kind: .title, text: "Over a loop"),
            ])
            let request = request(slide)
            _ = try #require(await ask(request).value)
            #expect(LampSlidePictures.kept(request, on: shelf) != nil)
            let video = root.appendingPathComponent("Presentations/Assets/loop.mp4")
            let date = Date().addingTimeInterval(-600)
            try Data(repeating: 1, count: 100).write(to: video)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: video.path)
            _ = await LampSlidePictures.files(of: request)
            #expect(LampSlidePictures.kept(request, on: shelf) == nil, "the video arrived")
            _ = try #require(await ask(request).value)
            #expect(LampSlidePictures.kept(request, on: shelf) != nil)
            // Another size, the same date.
            try Data(repeating: 1, count: 200).write(to: video)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: video.path)
            _ = await LampSlidePictures.files(of: request)
            #expect(LampSlidePictures.kept(request, on: shelf) == nil, "the video's size changed")
        }
    }

    @Test("A picture replaced by one of another size that kept its date is drawn as the new picture")
    func aReplacementKeepingItsDateIsDrawnAgain() async throws {
        try await withRevisionsHeld {
            let file = root.appendingPathComponent("Presentations/Assets/kept-date.png")
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let slide = LampPresentationSlide(layout: .blank, blocks: [
                .init(kind: .image, assetPath: "Assets/kept-date.png", altText: "K", placement: .background),
            ])
            let red = try png(.systemRed, side: 24)
            let blue = try png(.systemBlue, side: 48)
            #expect(red.count != blue.count)
            try red.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            let request = request(slide)
            let before = try centre(try #require(await ask(request).value).image)
            #expect(before.r > 180 && before.b < 120, "drawn red: \(before)")
            try blue.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            _ = await LampSlidePictures.files(of: request)
            #expect(LampSlidePictures.kept(request, on: shelf) == nil)
            let after = try centre(try #require(await ask(request).value).image)
            #expect(after.b > 180 && after.r < 120, "drawn blue: \(after)")
        }
    }

    // MARK: - The Mac's picture shapes

    @Test("A slide whose whole picture a cache let go is drawn without reading it on the main thread")
    func aWholePictureLetGoIsNotReadOnTheMainThread() async throws {
        let url = try photo("whole.png", width: 1_600)
        let request = request(slide(over: "whole.png"))
        turns.held = true
        let asked = ask(request)
        await until({ self.turns.waitingCount == 1 }, "lined up")
        // Let go after it was read and before its turn, as a cache short
        // of memory lets it go, its reduced copy and reading kept.
        LampPresentationAssetImageCache.forgetWholePicture(of: url)
        turns.held = false
        _ = try #require(await asked.value)
        #expect(shelf.drawn == 1)
        #expect(LampPresentationAssetImageCache.wholeReadsOnMain(of: url) == 0, "read whole on the main thread for its shape")
    }

    #if !canImport(UIKit)
    @Test("A slide whose picture's shape a cache let go too has it read off the main thread before it is drawn")
    func aShapeLetGoIsReadOffTheMainThread() async throws {
        let url = try photo("shape.png", width: 1_600)
        let request = request(slide(over: "shape.png"))
        turns.held = true
        let asked = ask(request)
        await until({ self.turns.waitingCount == 1 }, "lined up")
        LampPresentationAssetImageCache.forgetWholePicture(of: url)
        LampPresentationAssetImageCache.forgetAppKitSize(of: url)
        turns.held = false
        _ = try #require(await asked.value)
        #expect(shelf.drawn == 1)
        #expect(LampPresentationAssetImageCache.wholeReadsOnMain(of: url) == 0, "read whole on the main thread for its shape")
    }
    #endif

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

    @Test("A changed slide on show waits out the pause it is given before it is drawn again", .timeLimit(.minutes(1)))
    func aChangedSlideWaitsOutItsPause() async throws {
        try photo("typed.png", red: 0.9)
        let first = slide(over: "typed.png", title: "Typed")
        var typed = first
        typed.blocks[1].text = "Typed on"
        let pace = Pace()
        let drawn = recordDrawn()
        func row(_ slide: LampPresentationSlide) -> some View {
            LampSlidePicture(slide: slide, style: style, store: store)
                .environment(\.lampSlidePictureChangePause, { await pace.wait() })
        }
        let view = host(row(first))
        await until({ self.lastKept(drawn) }, "kept the first picture")
        #expect(!pace.waiting, "paused before its first picture")
        view.rootView = AnyView(
            row(typed).environment(\.lampSlidePictureShelf, shelf).frame(width: 320).fixedSize(horizontal: false, vertical: true)
        )
        await until({ pace.waiting || self.shelf.drawn == 2 }, "paused or drawn")
        #expect(pace.waiting && turns.waitingCount == 0 && shelf.drawn == 1, "drawn again without waiting out its pause")
        pace.go()
        await until({ drawn().count == 2 && self.lastKept(drawn) }, "drawn again after the pause")
        #expect(drawn().last?.slide == typed)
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

    // MARK: - The shelf's sweep

    /// A row's waiter showing `request`'s picture, drawn and kept, as a
    /// row's is once its picture arrives.
    private func showing(_ request: LampSlidePictures.Request) async throws -> LampSlidePictures.Waiter {
        let picture = try #require(await ask(request).value)
        let waiter = LampSlidePictures.Waiter()
        waiter.showing = .init(request: request, files: picture.drawnFrom)
        shelf.mount(waiter)
        return waiter
    }

    /// Runs `body` with every revision read on the main thread taken as
    /// read for an hour, so no reading again a second later sees a file
    /// replaced before the sweep under test does.
    private func withRevisionsHeld(_ body: () async throws -> Void) async rethrows {
        try await LampPresentationAssetRevisions.$lifetimeForTests.withValue(3_600) { try await body() }
    }

    @Test("A sweep sees a file replaced under a picture on show, and reads nothing on the main thread")
    func aSweepSeesAFileReplaced() async throws {
        try await withRevisionsHeld {
            let url = try photo("swept.png", red: 0.9)
            let request = request(slide(over: "swept.png"))
            let waiter = try await showing(request)
            let told = LampPresentationAssetChanges.shared.change(of: url).generation
            try photo("swept.png", red: 0.2, width: 480)
            #expect(LampSlidePictures.kept(request, on: shelf) != nil, "seen before any sweep")
            await shelf.sweep()
            #expect(LampSlidePictures.kept(request, on: shelf) == nil, "the sweep missed the replaced file")
            #expect(LampPresentationAssetChanges.shared.change(of: url).generation != told, "the rows watching it weren't told")
            #expect(LampPresentationAssetImageCache.revisionsReadOnMain(of: url) == 0)
            #expect(waiter.moved == 0, "told to ask again though its file is where it was")
        }
    }

    @Test("A sweep tells a row whose file is found elsewhere now to ask again")
    func aSweepSeesAFileFoundElsewhere() async throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-outside-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: outside) }
        let inside = try photo("inside.png")
        try FileManager.default.copyItem(at: inside, to: outside)
        let link = root.appendingPathComponent("Presentations/Assets/swept-link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inside)
        let request = request(slide(over: "swept-link.png"))
        let waiter = try await showing(request)
        #expect(waiter.showing?.files.first?.url != nil)

        // The link led out of the library now: its path leads nowhere.
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        await shelf.sweep()
        #expect(waiter.moved == 1, "the row wasn't told its file is found elsewhere")
        #expect(LampSlidePictures.kept(request, on: shelf) == nil)
        // Swept again while it draws: nothing moved since.
        await shelf.sweep()
        #expect(waiter.moved == 1, "told again though nothing moved since, cutting its draw short")
    }

    @Test("A row held still is drawn again for its file replaced at the shelf's next sweep", .timeLimit(.minutes(1)))
    func aStillRowIsDrawnAgainAtASweep() async throws {
        try await withRevisionsHeld {
            try photo("still.png", red: 0.9)
            let drawn = recordDrawn()
            let view = host(LampSlidePicture(slide: slide(over: "still.png"), style: style, store: store))
            await until({ self.lastKept(drawn) }, "kept the picture")
            _ = try settled(view)
            try photo("still.png", red: 0.2, width: 480)
            // Held, so the row can't draw again before the look below.
            turns.held = true
            await shelf.sweep()
            let request = try #require(drawn().last)
            #expect(LampSlidePictures.kept(request, on: shelf) == nil, "the sweep didn't look at the row's picture")
            turns.held = false
            await until({ self.shelf.drawn == 2 && self.lastKept(drawn) }, "drawn again for its replaced file")
        }
    }

    /// A sweep's pace, set by the test: each wait lasts until `go()`.
    @MainActor
    private final class Pace {
        private var next: CheckedContinuation<Void, Never>?
        var waiting: Bool { next != nil }

        func wait() async -> Bool {
            await withCheckedContinuation { next = $0; LampSlidePictures.changed?() }
            return true
        }

        func go() {
            let next = next
            self.next = nil
            next?.resume()
        }
    }

    @Test("A shelf sweeps at its pace while a row is on show, and stops once none is", .timeLimit(.minutes(1)))
    func aShelfSweepsWhileARowIsOnShow() async throws {
        let pace = Pace()
        let paced = LampSlidePictures.Shelf(pace: { await pace.wait() })
        let row = LampSlidePictures.Waiter()
        #expect(!paced.isSweeping)
        paced.mount(row)
        #expect(paced.isSweeping, "a row on show isn't swept")
        await until({ pace.waiting }, "paced")
        #expect(paced.sweeps == 0)
        pace.go()
        await until({ paced.sweeps == 1 && pace.waiting }, "swept once and paced again")
        paced.unmount(row)
        pace.go()
        await until({ !paced.isSweeping }, "stopped")
        #expect(paced.sweeps == 1, "swept with no row on show")
        paced.mount(row)
        #expect(paced.isSweeping, "a row mounted after the sweeps stopped isn't swept")
        await until({ pace.waiting }, "paced again")
        paced.unmount(row)
        pace.go()
        await until({ !paced.isSweeping }, "stopped again")
    }

    // MARK: - Drawn ahead

    /// Draws `slides` ahead until the pass is done, then ends it.
    private func drawAhead(_ ahead: LampSlidePictures.Ahead, _ slides: [LampPresentationSlide]) async {
        let shelf = shelf
        let run = Task { await ahead.run(slides, on: shelf) }
        await until({ ahead.passDone }, "drawn ahead")
        run.cancel()
        await run.value
    }

    /// Room for `count` pictures drawn ahead at the tests' size, and less
    /// than another's.
    private func roomFor(_ count: Int, _ slide: LampPresentationSlide) -> Int {
        (count * 2 + 1) * LampSlidePictures.Ahead.entryBytes(for: request(slide)) / 2
    }

    private func deck(_ count: Int) throws -> [LampPresentationSlide] {
        try (0..<count).map { place in
            try photo("deck-\(place).png", red: 0.1 * Double(place % 8))
            return slide(over: "deck-\(place).png", title: "Slide \(place)")
        }
    }

    @Test("A list's other slides are drawn ahead at the size its rows ask with, after the last on show first")
    func theRestOfTheDeckIsDrawnAhead() async throws {
        let slides = try deck(4)
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        var order: [String] = []
        turns.drawnInTurn = { order.append($0.slide.blocks[1].text) }
        ahead.asked(request(slides[1]), by: row)
        await drawAhead(ahead, slides)
        #expect(order == ["Slide 2", "Slide 3", "Slide 0"])
        for place in [0, 2, 3] {
            #expect(LampSlidePictures.kept(request(slides[place]), on: shelf) != nil, "slide \(place) wasn't drawn ahead")
        }
        #expect(LampSlidePictures.kept(request(slides[1]), on: shelf) == nil, "drawn ahead though its row asked for it")
        withExtendedLifetime(row) {}
    }

    @Test("Nothing is drawn ahead while the list scrolls")
    func nothingIsDrawnAheadWhileTheListScrolls() async throws {
        let slides = try deck(3)
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        ahead.scrolling = true
        turns.held = true
        let shelf = shelf
        let run = Task { await ahead.run(slides, on: shelf) }
        await until({ ahead.waitingForIdle || self.turns.waitingCount > 0 }, "waited")
        #expect(ahead.waitingForIdle && turns.waitingCount == 0, "lined up to be drawn ahead as the list scrolled")
        turns.held = false
        ahead.scrolling = false
        await until({ ahead.passDone }, "drawn ahead")
        run.cancel()
        await run.value
        #expect(shelf.drawn == 2)
        withExtendedLifetime(row) {}
    }

    @Test("A slide waiting its turn to be drawn ahead as a scroll begins waits for the scroll to end")
    func aScrollHoldsASlideWaitingToBeDrawnAhead() async throws {
        let slides = try deck(2)
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        turns.held = true
        let shelf = shelf
        let run = Task { await ahead.run(slides, on: shelf) }
        await until({ self.turns.waitingCount == 1 }, "lined up")
        ahead.scrolling = true
        turns.held = false
        await until({ ahead.waitingForIdle || self.shelf.drawn > 0 }, "held for the scroll")
        #expect(shelf.drawn == 0, "drawn ahead as the list scrolled")
        ahead.scrolling = false
        await until({ ahead.passDone }, "drawn ahead")
        run.cancel()
        await run.value
        #expect(shelf.drawn == 1)
        #expect(LampSlidePictures.kept(request(slides[1]), on: shelf) != nil, "never drawn once the scroll ended")
        withExtendedLifetime(row) {}
    }

    @Test("Slides drawn ahead stop at the shelf's bound for them")
    func slidesDrawnAheadStopAtTheirBound() async throws {
        let slides = try deck(5)
        shelf.aheadBytesAtMost = roomFor(2, slides[0])
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        await drawAhead(ahead, slides)
        #expect(shelf.drawn == 2, "drew \(shelf.drawn) ahead")
        withExtendedLifetime(row) {}
    }

    @Test("A slide whose file is replaced as it is drawn ahead isn't left kept as it was")
    func aFileReplacedAsASlideIsDrawnAheadLeavesNothingStale() async throws {
        try await withRevisionsHeld {
            let slides = try deck(2)
            let ahead = LampSlidePictures.Ahead()
            let row = LampSlidePictures.Waiter()
            ahead.asked(request(slides[0]), by: row)
            var replaced = false
            // Let go at the end: held, the closure holds the suite, which
            // then never lets its pictures go.
            defer { shelf.betweenDrawAndCheck = nil }
            shelf.betweenDrawAndCheck = { [self] in
                guard !replaced else { return }
                replaced = true
                // Replaced on the disk, its revision not read yet.
                _ = try? photo("deck-1.png", red: 0.8, width: 480)
            }
            await drawAhead(ahead, slides)
            #expect(replaced)
            #expect(LampSlidePictures.kept(request(slides[1]), on: shelf) == nil, "kept as it was before the file was replaced")
            withExtendedLifetime(row) {}
        }
    }

    @Test("A row given another slide shows its ground until that slide is drawn, not the last slide's picture")
    func aRowGivenAnotherSlideShowsItsGround() async throws {
        try photo("first.png", red: 0.9)
        try photo("second.png", red: 0.9)
        let drawn = recordDrawn()
        let ground = try ground()
        let view = host(LampSlidePicture(slide: slide(over: "first.png"), style: style, store: store))
        await until({ self.lastKept(drawn) }, "kept the first slide's picture")
        #expect(try groundShare(try settled(view), ground) < 0.5, "the first picture never arrived")

        turns.held = true
        view.rootView = AnyView(
            LampSlidePicture(slide: slide(over: "second.png", title: "Another"), style: style, store: store)
                .environment(\.lampSlidePictureShelf, shelf).frame(width: 320).fixedSize(horizontal: false, vertical: true)
        )
        await until({ self.turns.waitingCount == 1 }, "asked for the other slide's picture")
        let meanwhile = try groundShare(try settled(view), ground)
        #expect(meanwhile > 0.99, "the last slide's picture stayed on show: \(meanwhile * 100)% ground")
        turns.held = false
        await until({ drawn().count == 2 && self.lastKept(drawn) }, "kept the other slide's picture")
    }

    @Test("A pass over a deck larger than its count draws only up to it, counting pictures kept before")
    func aPassCountsKeptPicturesTowardItsCount() async throws {
        let slides = try deck(6)
        // Slide 2 kept before, as a row scrolled past keeps it.
        _ = try #require(await ask(request(slides[2])).value)
        #expect(shelf.drawn == 1)
        shelf.aheadBytesAtMost = roomFor(3, slides[0])
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        await drawAhead(ahead, slides)
        // Slides 1 and 3 drawn, slide 2 counted: three, and no more.
        #expect(shelf.drawn == 3, "drew \(shelf.drawn - 1) ahead")
        #expect(LampSlidePictures.kept(request(slides[3]), on: shelf) != nil)
        #expect(LampSlidePictures.kept(request(slides[4]), on: shelf) == nil, "drawn past the count")
        withExtendedLifetime(row) {}
    }

    @Test("A list opened again with its pictures kept draws none past its count")
    func aReopenedListDrawsNonePastItsCount() async throws {
        let slides = try deck(5)
        shelf.aheadBytesAtMost = roomFor(2, slides[0])
        let row = LampSlidePictures.Waiter()
        let first = LampSlidePictures.Ahead()
        first.asked(request(slides[0]), by: row)
        await drawAhead(first, slides)
        #expect(shelf.drawn == 2)
        // The list opened again: its pictures are still kept.
        let again = LampSlidePictures.Ahead()
        again.asked(request(slides[0]), by: row)
        await drawAhead(again, slides)
        #expect(shelf.drawn == 2, "drew \(shelf.drawn - 2) more ahead past the count")
        withExtendedLifetime(row) {}
    }

    @Test("Slides drawn ahead with notes as long as a slide drawn ahead may hold stay within the room by what the shelf counts")
    func slidesWithLongNotesStayWithinTheRoom() async throws {
        let slides = try deck(6).map { slide in
            var slide = slide
            // Notes that bring what its entry holds beside its picture to
            // the allowance, and no further.
            let held = LampSlidePictures.Shelf.slideCost(of: request(slide))
            slide.speakerNotes = String(repeating: "n", count: LampSlidePictures.Shelf.slideCostAllowance - held)
            return slide
        }
        #expect(LampSlidePictures.Shelf.slideCost(of: request(slides[1])) == LampSlidePictures.Shelf.slideCostAllowance)
        // Room for less than three such entries, though for three pictures.
        let room = 3 * LampSlidePictures.Ahead.entryBytes(for: request(slides[0])) - 1
        #expect(room >= 3 * LampSlidePictures.pictureBytes(of: request(slides[0])))
        shelf.aheadBytesAtMost = room
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        await drawAhead(ahead, slides)
        let held = slides.dropFirst().compactMap { shelf.entry(LampSlidePictures.key(request($0))) }
            .reduce(0) { $0 + LampSlidePictures.Shelf.cost(of: $1) }
        #expect(held <= room, "slides drawn ahead hold \(held) bytes in a room of \(room)")
        #expect(shelf.drawn == 2)
        withExtendedLifetime(row) {}
    }

    @Test("A slide queued to be drawn ahead as the rows are laid out again is skipped, and the pass begun again at their layout", .timeLimit(.minutes(1)))
    func aDrawQueuedBeforeAResizeIsSkipped() async throws {
        let slides = try deck(3)
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        turns.held = true
        let shelf = shelf
        let run = Task { await ahead.run(slides, on: shelf) }
        await until({ self.turns.waitingCount == 1 }, "queued")
        let resized = CGSize(width: 320.2, height: 180.1)
        ahead.asked(request(slides[0], size: resized), by: row)
        turns.held = false
        await until({ ahead.passDone }, "drawn ahead at the new layout")
        #expect(shelf.drawn == 2, "drawn at the old layout as well: \(shelf.drawn)")
        #expect(LampSlidePictures.kept(request(slides[1], size: resized), on: shelf) != nil)
        #expect(LampSlidePictures.kept(request(slides[2], size: resized), on: shelf) != nil)
        run.cancel()
        await run.value
        withExtendedLifetime(row) {}
    }

    @Test("A list resized by less than a pixel draws its slides ahead again at its new size", .timeLimit(.minutes(1)))
    func aListResizedByAFractionDrawsAheadAgain() async throws {
        let slides = try deck(3)
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        let shelf = shelf
        let run = Task { await ahead.run(slides, on: shelf) }
        await until({ ahead.passDone }, "drawn ahead")
        #expect(shelf.drawn == 2)
        let resized = CGSize(width: 320.2, height: 180.1)
        #expect(request(slides[0], size: resized).pixels == request(slides[0]).pixels)
        ahead.asked(request(slides[0], size: resized), by: row)
        await until({ ahead.passDone && shelf.drawn == 4 }, "drawn ahead again at the new size")
        #expect(LampSlidePictures.kept(request(slides[1], size: resized), on: shelf) != nil)
        run.cancel()
        await run.value
        withExtendedLifetime(row) {}
    }

    @Test("A list whose rows change size draws its slides ahead again at the new size", .timeLimit(.minutes(1)))
    func aResizedListDrawsAheadAgain() async throws {
        let slides = try deck(3)
        let ahead = LampSlidePictures.Ahead()
        let row = LampSlidePictures.Waiter()
        ahead.asked(request(slides[0]), by: row)
        let shelf = shelf
        let run = Task { await ahead.run(slides, on: shelf) }
        await until({ ahead.passDone }, "drawn ahead")
        #expect(shelf.drawn == 2)
        // Laid out again at another scale, as a list resized is.
        ahead.asked(request(slides[0], scale: 1), by: row)
        await until({ ahead.passDone && shelf.drawn == 4 }, "drawn ahead again at the new size")
        #expect(LampSlidePictures.kept(request(slides[1], scale: 1), on: shelf) != nil)
        run.cancel()
        await run.value
        withExtendedLifetime(row) {}
    }
}
}
#endif
