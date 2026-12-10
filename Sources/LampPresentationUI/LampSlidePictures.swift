#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import LampCore
import SwiftUI

/// Slides drawn once as pictures and kept, for a list of a deck's slides:
/// a slide scrolled back into view shows its picture rather than being
/// laid out, judged and composited again.
///
/// Drawn live, a phone's slide list over a deck of photos spent its main
/// thread scrolling in Core Animation commits, AttributeGraph updates,
/// text layout and the offscreen passes of blurred covers, and hitched for
/// 5.6 s of 40. A picture is drawn by the same canvas the list showed
/// (`LampPresentationSlideCanvas`, small), at the list's size and scale and
/// in the reader's direction, weight and type size, so it is the slide as
/// the list drew it.
///
/// A picture is labelled, drawn and kept in one stretch of the main actor
/// (`drawNow`): each file its slide draws from
/// (`LampPresentationSlide.assetPaths`) is found and its revision's stamp
/// taken (`LampPresentationAssetRevisions`), the slide is drawn through a
/// resolver that notes any file found elsewhere, and the stamps are taken
/// again. It is kept, labelled with them, only where nothing differed; on
/// the main thread the canvas takes each revision from the same table, so
/// the label is what the drawing read. A revision that changes, even back,
/// is stamped anew, so a kept picture stands only while nothing it was
/// drawn from changed. Asked whether it is kept, a picture is checked
/// against the stamps held, and the disk is not asked, so a list scrolled
/// on the main thread reads nothing there; one found stale is let go.
/// Revisions are read off the main thread only to bring the table up to
/// date, around each draw, and their reads label nothing.
@MainActor
public enum LampSlidePictures {
    /// Everything a slide's picture is drawn from.
    public struct Request: Equatable, Sendable {
        public var slide: LampPresentationSlide {
            didSet { slideBytes = Self.bytes(of: slide) }
        }
        /// The slide as its file would hold it, keys sorted: what it is
        /// compared by, byte for byte.
        private var slideBytes: Data?
        public var style: LampPresentationSlideStyle
        /// The library the slide's files are read from.
        public var store: LampPresentationDeckStore
        /// The slide's size, in points.
        public var size: CGSize
        public var scale: CGFloat
        public var direction: LayoutDirection
        public var legibilityWeight: LegibilityWeight?
        public var dynamicTypeSize: DynamicTypeSize

        public init(
            slide: LampPresentationSlide,
            style: LampPresentationSlideStyle,
            store: LampPresentationDeckStore,
            size: CGSize,
            scale: CGFloat,
            direction: LayoutDirection = .leftToRight,
            legibilityWeight: LegibilityWeight? = nil,
            dynamicTypeSize: DynamicTypeSize = .large
        ) {
            self.slide = slide
            self.slideBytes = Self.bytes(of: slide)
            self.style = style
            self.store = store
            self.size = size
            self.scale = scale
            self.direction = direction
            self.legibilityWeight = legibilityWeight
            self.dynamicTypeSize = dynamicTypeSize
        }

        /// The library by its path's bytes, and the whole slide but its
        /// speaker notes, which are never drawn, by its encoded bytes as well
        /// as by its value: two names a `String` holds
        /// equal, as composed and decomposed accents, can be two files, or
        /// two frames' sizing groups, and draw two slides (Codex, rounds 1
        /// and 3).
        public static func == (lhs: Request, rhs: Request) -> Bool {
            lhs.size == rhs.size && lhs.scale == rhs.scale && lhs.direction == rhs.direction
                && lhs.legibilityWeight == rhs.legibilityWeight && lhs.dynamicTypeSize == rhs.dynamicTypeSize
                && Array(lhs.store.decksDirectoryURL.path.utf8) == Array(rhs.store.decksDirectoryURL.path.utf8)
                && lhs.style == rhs.style && lhs.slideBytes == rhs.slideBytes
                && SlideBytes.drawn(lhs.slide) == SlideBytes.drawn(rhs.slide)
        }

        /// How many bytes the slide is encoded in.
        var slideByteCount: Int { slideBytes?.count ?? 0 }

        private static func bytes(of slide: LampPresentationSlide) -> Data? {
            SlideBytes.bytes(of: slide)
        }

        /// The most pixels a side of a picture may have: past it, a size
        /// is no list's.
        static let sideAtMost = 8_192

        /// Whether the picture can be drawn: a size and scale a list could
        /// give, of at least a pixel and at most `sideAtMost` a side, both as
        /// drawn and as its photos are read, at a scale of at least 1
        /// (`pictureBox`; Codex, round 2).
        var isDrawable: Bool {
            let width = size.width * scale
            let height = size.height * scale
            let read = max(scale, 1)
            return width.isFinite && height.isFinite && scale > 0 && width >= 1 && height >= 1
                && size.width * read <= CGFloat(Self.sideAtMost) && size.height * read <= CGFloat(Self.sideAtMost)
        }

        /// The picture's size in pixels; only for one `isDrawable`.
        var pixels: (width: Int, height: Int) {
            (Int((size.width * scale).rounded()), Int((size.height * scale).rounded()))
        }
    }

    /// A file a slide draws from, where it was found and its revision then:
    /// "-" where its path leads nowhere in the library. Read off the main
    /// thread.
    struct File: Equatable, Sendable {
        var url: URL?
        var revision: String
    }

    /// A file a picture was drawn from, where it was found and the stamp of
    /// its revision as it was drawn: none where its path leads nowhere.
    struct Label: Equatable, Sendable {
        var url: URL?
        var stamp: UInt64?
    }

    final class Entry {
        let request: Request
        let image: CGImage
        /// What a reader hears for the slide: the canvas's own label.
        let label: String
        /// The slide's files as it was drawn from them.
        let labels: [Label]

        init(request: Request, image: CGImage, label: String, labels: [Label]) {
            self.request = request
            self.image = image
            self.label = label
            self.labels = labels
        }

        var picture: Picture {
            Picture(image: image, label: label, watched: labels.compactMap(\.url))
        }
    }

    /// A slide's picture as drawn, and what a reader hears for it.
    public struct Picture {
        public let image: CGImage
        public let label: String
        /// The files it was drawn from: what a row showing it watches for a
        /// replacement, kept or let go by the shelf (Codex, round 3).
        var watched: [URL] = []
    }

    /// Where pictures are kept, and how many were drawn into it. A list's is
    /// `shared`, an NSCache, which lets pictures go when the system wants
    /// memory back. A test makes its own, which keeps every one, so what it
    /// checks is the rule and not the machine's memory or another test's
    /// drawing.
    @MainActor
    public final class Shelf {
        /// About one deck of a hundred slides at a phone list's size, and
        /// about five at the Mac strip's.
        public static let shared: Shelf = {
            let cache = NSCache<NSString, Entry>()
            #if os(iOS)
            cache.totalCostLimit = 64 * 1_024 * 1_024
            #else
            cache.totalCostLimit = 160 * 1_024 * 1_024
            #endif
            cache.delegate = emptying
            return Shelf(cache: cache)
        }()

        /// Watches the shared shelf, and lets the slides' encodings go once
        /// it holds no picture.
        private static let emptying = Emptying()

        private final class Emptying: NSObject, NSCacheDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private var held: Set<ObjectIdentifier> = []

            func kept(_ entry: Entry) {
                lock.lock()
                held.insert(ObjectIdentifier(entry))
                lock.unlock()
            }

            func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject object: Any) {
                guard let entry = object as? Entry else { return }
                lock.lock()
                let removed = held.remove(ObjectIdentifier(entry)) != nil
                let empty = held.isEmpty
                lock.unlock()
                if removed, empty { SlideBytes.empty() }
            }
        }

        private let cache: NSCache<NSString, Entry>?
        private var all: [NSString: Entry] = [:]
        /// How many slides have been drawn here, for a test to tell a kept
        /// picture from one drawn again.
        public internal(set) var drawn = 0
        /// Run between a draw and the second look at its stamps: for a test
        /// to replace a file while a slide is drawn.
        var betweenDrawAndCheck: (() -> Void)?
        /// Gives the canvas another answer for a block's file than the
        /// library's: for a test of a file found elsewhere as it is drawn.
        var resolving: ((LampPresentationBlock, URL?) -> URL?)?

        /// A shelf that keeps every picture, for a test.
        public init() { cache = nil }

        private init(cache: NSCache<NSString, Entry>) { self.cache = cache }

        func entry(_ key: NSString) -> Entry? {
            if let cache { return cache.object(forKey: key) }
            return all[key]
        }

        /// What an entry holds: its picture's pixels, and its slide twice,
        /// as a value, notes and all, and as the bytes it is compared by, so
        /// a slide with long notes counts toward the bound (Codex, round 4).
        static func cost(of entry: Entry) -> Int {
            entry.image.bytesPerRow * entry.image.height + 2 * entry.request.slideByteCount
                + entry.request.slide.speakerNotes.utf8.count
        }

        func keep(_ entry: Entry, _ key: NSString) {
            let cost = Self.cost(of: entry)
            if let cache {
                cache.setObject(entry, forKey: key, cost: cost)
                if self === Shelf.shared { Self.emptying.kept(entry) }
            } else {
                all[key] = entry
            }
            LampSlidePictures.changed?()
        }

        func drop(_ key: NSString) {
            if let cache { cache.removeObject(forKey: key) } else { all[key] = nil }
            LampSlidePictures.changed?()
        }
    }

    /// A slide's encoded bytes, keys sorted, made once for each slide value
    /// and found again for its copies: a row laid out again, or scrolled
    /// back, asks for its slide's picture with a copy of the slide it had,
    /// and encoding the whole slide, notes and all, on the main thread at
    /// each layout cost what the picture saved (Codex, round 5).
    ///
    /// A copy is told by its memory, not its value: a copy holds the very
    /// storage its original does, and storage held here is never reused or
    /// changed in place while it is, so the same memory is the same bytes.
    /// A slide `==` to the one held but stored apart, as one decoded or
    /// edited afresh, is encoded again, so two forms of an accent are never
    /// taken as one.
    ///
    /// Speaker notes are left out: they are never drawn, and a deck's can
    /// be long. What is held is bounded by bytes, and let go whenever the
    /// shared shelf has no picture left (Codex, round 6).
    enum SlideBytes {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var made: [String: Made] = [:]
        nonisolated(unsafe) private static var encoded = 0
        nonisolated(unsafe) private static var held = 0
        /// The most slides held: past it, all are let go and made again.
        static let heldAtMost = 1_024
        /// The most bytes held, encodings and the notes of the slides they
        /// were made from: past it, all are let go; a slide past it alone
        /// is encoded at each asking and never held.
        static let bytesAtMost = 8 * 1_024 * 1_024

        /// `slide` as it is drawn: without its speaker notes.
        static func drawn(_ slide: LampPresentationSlide) -> LampPresentationSlide {
            guard !slide.speakerNotes.isEmpty else { return slide }
            var drawn = slide
            drawn.speakerNotes = ""
            return drawn
        }

        /// How many bytes are held: for tests.
        static var heldBytes: Int {
            lock.lock(); defer { lock.unlock() }
            return held
        }

        /// Lets every slide held go, as the shelf has let every picture go.
        static func empty() {
            lock.lock()
            made.removeAll()
            held = 0
            lock.unlock()
        }

        private struct Made {
            let slide: LampPresentationSlide
            let memory: [UInt8]
            let bytes: Data?
            let size: Int
        }

        /// How many slides have been encoded: for tests.
        static var encodings: Int {
            lock.lock(); defer { lock.unlock() }
            return encoded
        }

        static func bytes(of slide: LampPresentationSlide) -> Data? {
            let memory = withUnsafeBytes(of: slide) { Array($0) }
            lock.lock()
            if let held = made[slide.id], held.memory == memory {
                lock.unlock()
                return held.bytes
            }
            lock.unlock()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let bytes = try? encoder.encode(drawn(slide))
            let size = (bytes?.count ?? 0) + slide.speakerNotes.utf8.count
            lock.lock()
            encoded += 1
            if let replaced = made.removeValue(forKey: slide.id) { held -= replaced.size }
            if size <= bytesAtMost {
                if made.count >= heldAtMost || held + size > bytesAtMost {
                    made.removeAll()
                    held = 0
                }
                made[slide.id] = Made(slide: slide, memory: memory, bytes: bytes, size: size)
                held += size
            }
            lock.unlock()
            return bytes
        }
    }

    /// Where a slide's picture is kept: by slide, pixels and direction. The
    /// entry holds the whole request, which must match too.
    static func key(_ request: Request) -> NSString {
        let pixels = request.pixels
        return "\(request.slide.id)|\(pixels.width)x\(pixels.height)|\(request.direction)" as NSString
    }

    /// The picture kept for `request`, where it is kept and every file it
    /// was drawn from is found where it was and still has the stamp it was
    /// labelled with. Nothing is
    /// read from the disk: a file whose revision isn't held counts as
    /// changed, and is read off the main thread as the slide is drawn. A
    /// picture found stale is let go.
    public static func kept(_ request: Request, on shelf: Shelf) -> Picture? {
        guard request.isDrawable else { return nil }
        let key = key(request)
        guard let entry = shelf.entry(key), entry.request == request else { return nil }
        let paths = drawnPaths(of: request.slide)
        guard paths.count == entry.labels.count else {
            shelf.drop(key)
            return nil
        }
        for (path, label) in zip(paths, entry.labels) {
            // Found where it was drawn from, nowhere included: a path that
            // led nowhere as the slide was drawn and leads to a file now is
            // drawn again (Codex, round 6).
            let url = request.store.drawnAssetURL(forAssetPath: path)
            guard samePlace(url, label.url),
                  url.map({ LampPresentationAssetRevisions.shared.stamp(of: $0) == label.stamp }) ?? true else {
                shelf.drop(key)
                return nil
            }
        }
        return entry.picture
    }

    /// The picture for `request`: the one kept, else drawn now and kept
    /// where nothing it was drawn from changed as it was drawn (`drawNow`).
    /// Its files are read off the main thread around the draw, to bring
    /// their revisions up to date; drawn again, up to `drawsAtMost` times,
    /// where one changed, and the last drawn handed back unkept. Cancelled
    /// as its files are read, it hands back nothing (Codex, round 3).
    public static func draw(_ request: Request, on shelf: Shelf) async -> Picture? {
        guard request.isDrawable else { return nil }
        var unkept: Picture?
        for _ in 0..<drawsAtMost {
            guard await files(of: request) != nil else { return nil }
            if let kept = kept(request, on: shelf) { return kept }
            if let drawn = drawNow(request, on: shelf) { unkept = drawn }
            guard await files(of: request) != nil else { return nil }
            if let kept = kept(request, on: shelf) { return kept }
        }
        return unkept
    }

    /// `request`'s files as the main thread holds them now: each found, and
    /// the stamp of its revision. Nil where a file found has no revision
    /// held, as one never read or let go: it is read off the main thread
    /// first, and the slide drawn in another turn.
    static func labels(of request: Request) -> [Label]? {
        var labels: [Label] = []
        for path in drawnPaths(of: request.slide) {
            let url = request.store.drawnAssetURL(forAssetPath: path)
            let stamp = url.flatMap { LampPresentationAssetRevisions.shared.stamp(of: $0) }
            if url != nil, stamp == nil { return nil }
            labels.append(Label(url: url, stamp: stamp))
        }
        return labels
    }

    /// Draws `request`'s slide, and keeps it where nothing it was drawn
    /// from changed as it was drawn, in one stretch of the main actor: its
    /// files' stamps are taken, it is drawn through a resolver that notes
    /// any file found other than where they were, and the stamps are taken
    /// again. On the main thread the canvas takes every revision from the
    /// table the stamps are from, without the disk, so a picture is labelled
    /// with what it read. Nil where its files aren't all read yet, or it
    /// can't be drawn.
    static func drawNow(_ request: Request, on shelf: Shelf) -> Picture? {
        // Drawn and kept for another row asking for the same picture while
        // this one waited its turn (Codex, round 6).
        if let kept = kept(request, on: shelf) { return kept }
        guard request.isDrawable, let labels = labels(of: request) else { return nil }
        let store = request.store
        var places: [[UInt8]: URL?] = [:]
        for (path, label) in zip(drawnPaths(of: request.slide), labels) {
            places.updateValue(label.url, forKey: Array(path.utf8))
        }
        let noted = Noted()
        let resolving = shelf.resolving
        let resolve: (LampPresentationBlock) -> URL? = { block in
            var answer = store.drawnAssetURL(for: block)
            if let resolving { answer = resolving(block, answer) }
            guard let path = block.assetPath else { return answer }
            guard let place = places[Array(path.utf8)], samePlace(place, answer) else {
                noted.elsewhere = true
                return answer
            }
            return answer
        }
        guard var drawn = render(request, assetURL: resolve) else { return nil }
        drawn.watched = labels.compactMap(\.url)
        shelf.drawn += 1
        shelf.betweenDrawAndCheck?()
        let after = labels.map { Label(url: $0.url, stamp: $0.url.flatMap { LampPresentationAssetRevisions.shared.stamp(of: $0) }) }
        if !noted.elsewhere, after == labels {
            shelf.keep(Entry(request: request, image: drawn.image, label: drawn.label, labels: labels), key(request))
        }
        return drawn
    }

    /// Whether a draw's resolver gave a file other than the one labelled.
    private final class Noted {
        var elsewhere = false
    }

    /// Whether two files found are one, by their paths' bytes.
    nonisolated static func samePlace(_ one: URL?, _ other: URL?) -> Bool {
        switch (one, other) {
        case (nil, nil): true
        case let (one?, other?): Array(one.path.utf8) == Array(other.path.utf8)
        default: false
        }
    }

    /// The paths `slide` draws from, each once, by its bytes.
    nonisolated static func drawnPaths(of slide: LampPresentationSlide) -> [String] {
        var seen = Set<[UInt8]>()
        return slide.assetPaths.filter { seen.insert(Array($0.utf8)).inserted }
    }

    /// The files `request`'s slide draws from, as they are now: found and
    /// read off the main thread, which keeps each revision for the main
    /// thread's next look. Read in the slides' line for reading, a few at a
    /// time, rows on screen first (`priority`; without one, as a row on
    /// screen); nil where the asking task is
    /// cancelled first, as a row scrolled past cancels its own, and it
    /// stops between one file and the next (Codex, round 2).
    static func files(of request: Request, following priority: LampSlidePictureReads.Priority? = nil) async -> [File]? {
        let slide = request.slide
        let store = request.store
        let box = FilesRead()
        await LampSlidePictureReads.read(following: priority) { cancelled in
            box.files = readFiles(of: slide, in: store, cancelled: cancelled)
        }
        guard !Task.isCancelled else { return nil }
        return box.files
    }

    private final class FilesRead: @unchecked Sendable {
        var files: [File]?
    }

    /// The files `slide` draws from, found in `store` and their revisions
    /// read; nil where `cancelled` says so before the last is read.
    nonisolated static func readFiles(
        of slide: LampPresentationSlide,
        in store: LampPresentationDeckStore,
        cancelled: () -> Bool = { false }
    ) -> [File]? {
        var files: [File] = []
        for path in drawnPaths(of: slide) {
            guard !cancelled() else { return nil }
            let url = store.drawnAssetURL(forAssetPath: path)
            files.append(File(url: url, revision: url.map(LampPresentationAssetImageCache.freshRevision) ?? "-"))
        }
        return cancelled() ? nil : files
    }

    /// The canvas drawing `request`'s slide, as a list draws it, in the
    /// request's environment rather than whatever the renderer's would be.
    static func canvas(
        _ request: Request, assetURL: ((LampPresentationBlock) -> URL?)? = nil
    ) -> LampPresentationSlideCanvas {
        let store = request.store
        return LampPresentationSlideCanvas(
            slide: request.slide,
            style: request.style,
            compact: true,
            assetURL: assetURL ?? { store.drawnAssetURL(for: $0) }
        )
    }

    /// `request`'s slide drawn by its canvas, its files found by `assetURL`
    /// where one is given.
    static func render(_ request: Request, assetURL: ((LampPresentationBlock) -> URL?)? = nil) -> Picture? {
        let canvas = canvas(request, assetURL: assetURL)
        let content = canvas
            .frame(width: request.size.width, height: request.size.height)
            .environment(\.displayScale, request.scale)
            .environment(\.layoutDirection, request.direction)
            .environment(\.legibilityWeight, request.legibilityWeight)
            .environment(\.dynamicTypeSize, request.dynamicTypeSize)
        let renderer = ImageRenderer(content: content)
        renderer.scale = request.scale
        guard let image = renderer.cgImage else { return nil }
        return Picture(image: image, label: canvas.accessibilityDescription)
    }
}
#endif
