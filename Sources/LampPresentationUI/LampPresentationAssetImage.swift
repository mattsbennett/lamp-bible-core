#if canImport(SwiftUI)
import Foundation
import ImageIO
import LampCore
import SwiftUI

#if canImport(UIKit)
import UIKit
typealias LampPlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias LampPlatformImage = NSImage
#endif

/// Where the picture behind a slide is read from (record 0111): a still,
/// from its file; or a file the slide plays that has no still, read as the
/// ground drawn until its first frame and the greys it may show. The second
/// names the movie only to tell one from another: nothing opens it, and it
/// can't be handed to the still's loader or the sampler, which take a still.
enum LampPresentationBackdropSource: Hashable {
    case still(URL)
    case posterless(movie: URL, ground: LampPresentationColor)

    /// The still's file, where there is one to draw.
    var still: URL? {
        if case .still(let url) = self { return url }
        return nil
    }
}

/// Loads deck images off disk, once.
///
/// A slide canvas re-evaluates its body freely — on every scroll, resize, and
/// page turn — so decoding an image inside `body` would re-read the file each
/// time. Decoded images are held here instead, keyed by file and modification
/// date so a replaced image is picked up rather than served stale.
enum LampPresentationAssetImageCache {
    private static let cache: NSCache<NSString, LampPlatformImage> = {
        let cache = NSCache<NSString, LampPlatformImage>()
        cache.countLimit = 64
        return cache
    }()

    private static let missing = NSCache<NSString, NSNull>()

    /// The file at `url` as it stands: its path, when it was last changed
    /// and its size, so a file replaced by another of a different size keeps
    /// its date and is still read again, as a sync may replace one.
    ///
    /// On the main thread, kept from the file's first look and read again
    /// off it (`LampPresentationAssetRevisions`), so a slide drawn there
    /// asks the disk nothing.
    private static func revision(of url: URL) -> String {
        if let read = readRevision { return read(url) }
        if readsFresh { return freshRevision(of: url) }
        return LampPresentationAssetRevisions.shared.revision(of: url, read: diskRevision)
    }

    /// Whether every revision is read from the disk as it is asked for,
    /// not taken as a slide last drew it: for a check that must see a file
    /// replaced a moment ago, from which picture is read to how, as a
    /// wash's confirmation must (record 0111).
    @TaskLocal static var readsFresh = false

    /// The file at `url` as the disk has it now. Read through a URL made
    /// afresh: one kept and passed again holds the values it first read,
    /// and would give the old file's.
    static let diskRevision: @Sendable (URL) -> String = { url in
        if Thread.isMainThread {
            countsLock.lock()
            if countingByFile > 0 { revisionsReadOnMain[url.path, default: 0] += 1 }
            countsLock.unlock()
        }
        let values = try? URL(fileURLWithPath: url.path)
            .resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)@\(modified)/\(values?.fileSize ?? -1)"
    }

    /// The revision a failed read of the file at `url` is remembered
    /// under: the file as the disk has it now, not as a slide last drew it.
    /// Kept under the drawn one, a file gone a moment and put back as it
    /// was, its size and date the same, would be drawn as missing for good
    /// (Codex, round 3). Asked only as a read fails.
    private static func missedRevision(of url: URL, kept: String) -> NSString {
        (readRevision == nil ? freshRevision(of: url) : kept) as NSString
    }

    /// The file at `url` as the disk has it now, whatever thread asks.
    static func freshRevision(of url: URL) -> String {
        if let read = readRevision { return read(url) }
        return LampPresentationAssetRevisions.shared.freshRevision(of: url, read: diskRevision)
    }

    /// Reads every file's kept revision again now, as a second's wait
    /// would, and tells the slides of any that changed: for tests.
    static func rereadRevisions(of urls: [URL]) async {
        await LampPresentationAssetRevisions.shared.reread(urls, read: diskRevision)
    }

    /// Reads a file's revision in place of the disk, where a test sets it,
    /// to stand for a file replaced between two reads.
    @TaskLocal static var readRevision: (@Sendable (URL) -> String)?

    static func image(at url: URL) -> LampPlatformImage? {
        image(at: url, revision: revision(of: url))
    }

    /// The picture at `url` as it stood at `revision`, read before the
    /// file is: a file replaced in between is read as the new one under the
    /// old revision, and read again at the next look, never the reverse.
    private static func image(at url: URL, revision: String) -> LampPlatformImage? {
        let key = revision as NSString

        if let cached = picture(cache, key) { return cached }
        // A deck can outlive its images — a sync that has not yet carried them,
        // or a file the author moved. Remember the miss so a slide showing a
        // placeholder does not retry the disk on every redraw.
        if isMarked(missing, key) { return nil }

        if Thread.isMainThread {
            countsLock.lock()
            if countingByFile > 0 { wholeReadsOnMain[url.path, default: 0] += 1 }
            countsLock.unlock()
        }
        guard LampPresentationAssetOpening.mayOpen(url),
              let data = try? Data(contentsOf: url),
              let image = LampPlatformImage(data: data) else {
            mark(missing, missedRevision(of: url, kept: revision))
            return nil
        }
        keep(image, in: cache, key)
        #if !canImport(UIKit)
        keepAppKitSize(image.size, revision)
        #endif
        return image
    }

    /// Pictures read no larger than a small slide needs, decoded as they
    /// are read and kept by the bytes they take.
    ///
    /// A slide list drew each thumbnail from the whole picture, decoded on
    /// the main thread as it first drew: a photo of 1600 by 2400 pixels,
    /// to draw it about 180 points wide.
    private static let reduced: NSCache<NSString, LampPlatformImage> = {
        let cache = NSCache<NSString, LampPlatformImage>()
        cache.totalCostLimit = 96 * 1_024 * 1_024
        return cache
    }()

    /// Pictures' sizes as drawn, read from their headers.
    private static let sizes: NSCache<NSString, NSValue> = {
        let cache = NSCache<NSString, NSValue>()
        cache.countLimit = 1_024
        return cache
    }()

    #if !canImport(UIKit)
    /// Pictures' sizes as AppKit gives them, kept apart from the pictures:
    /// the cache of whole pictures can let one go while its reduced copy and
    /// reading stay, and a slide drawn then read the whole file on the main
    /// thread for its shape alone. Filled whenever a whole picture is read.
    private static let appKitSizes: NSCache<NSString, NSValue> = {
        let cache = NSCache<NSString, NSValue>()
        cache.countLimit = 4_096
        return cache
    }()

    /// Sizes held for a test, as pictures are.
    nonisolated(unsafe) private static var heldAppKitSizes: [String: CGSize] = [:]

    /// The size AppKit gave the picture read at `revision`, kept or held.
    private static func appKitSize(_ revision: String) -> CGSize? {
        if let kept = appKitSizes.object(forKey: revision as NSString) { return kept.sizeValue }
        readsLock.lock()
        defer { readsLock.unlock() }
        return holding ? heldAppKitSizes[revision] : nil
    }

    private static func keepAppKitSize(_ size: CGSize, _ revision: String) {
        appKitSizes.setObject(NSValue(size: size), forKey: revision as NSString)
        readsLock.lock()
        if holding { heldAppKitSizes[revision] = size }
        readsLock.unlock()
    }

    /// Lets the size AppKit gave the picture at `url` go, as a cache short
    /// of memory may: for tests.
    static func forgetAppKitSize(of url: URL) {
        let read = revision(of: url)
        appKitSizes.removeObject(forKey: read as NSString)
        readsLock.lock()
        heldAppKitSizes[read] = nil
        readsLock.unlock()
    }
    #endif

    /// Lets the whole picture at `url` go, as a cache short of memory may:
    /// for tests.
    static func forgetWholePicture(of url: URL) {
        let read = revision(of: url)
        cache.removeObject(forKey: read as NSString)
        readsLock.lock()
        held[ObjectIdentifier(cache)]?[read] = nil
        readsLock.unlock()
    }

    /// Whether the picture's size as drawn (`size(at:)`) is known without
    /// reading the file: on the Mac, the size AppKit gave it, its whole
    /// picture, or the file known unreadable. A phone takes it from the
    /// header, which the picture's own readiness covers.
    static func isSizeRead(at url: URL) -> Bool {
        #if canImport(UIKit)
        return true
        #else
        let read = revision(of: url)
        return appKitSize(read) != nil || picture(cache, read as NSString) != nil || isKnownUnreadable(revision: read)
        #endif
    }

    /// How many reduced pictures have been read from the file at `url`
    /// while `holdsPictures`, for tests, and how many of those on the main
    /// thread: counted under a lock, as a list's slides read them off it.
    static func reducedReads(of url: URL) -> (all: Int, onMain: Int) {
        readsLock.lock()
        defer { readsLock.unlock() }
        return readsCounted[url.path] ?? (0, 0)
    }

    /// The file at `url` as it stands, as the caches key what they keep
    /// of it: a slide asks for its pictures again when it changes.
    static func revisionKey(of url: URL) -> String {
        revision(of: url)
    }

    /// Lets the reduced pictures of the file at `url` go, for a test, as a
    /// cache short of memory may let them go: that file's alone, so suites
    /// running beside it keep theirs and count their own reads (Codex,
    /// rounds 1 and 2). Found by the pictures held while `holdsPictures`,
    /// as every test counting reads holds them.
    static func forgetReducedPictures(of url: URL) {
        let prefix = "\(revision(of: url))~"
        readsLock.lock()
        let keys = held[ObjectIdentifier(reduced)]?.keys.filter { $0.hasPrefix(prefix) } ?? []
        for key in keys { held[ObjectIdentifier(reduced)]?[key] = nil }
        readsLock.unlock()
        for key in keys { reduced.removeObject(forKey: key as NSString) }
    }

    /// Whether reduced pictures read are counted, and every picture and
    /// reading of one read is held, for tests that count reads: a cache lets pictures go when
    /// the machine is short of memory, and a test run beside many others
    /// found its own picture read three times. Counted: each suite that
    /// sets it unsets it, and pictures are held until every one has, as
    /// suites run side by side (Codex, round 1). Never set by an app.
    static var holdsPictures: Bool {
        get { readsLock.lock(); defer { readsLock.unlock() }; return holding }
        set {
            readsLock.lock()
            holders = max(holders + (newValue ? 1 : -1), 0)
            if holders == 0 {
                held = [:]
                heldMarks = [:]
                heldBackdrops = [:]
                #if !canImport(UIKit)
                heldAppKitSizes = [:]
                #endif
            }
            readsLock.unlock()
        }
    }

    nonisolated(unsafe) private static var holders = 0
    private static var holding: Bool { holders > 0 }
    /// Pictures held for a test, by the cache they were kept in.
    nonisolated(unsafe) private static var held: [ObjectIdentifier: [String: LampPlatformImage]] = [:]

    /// The picture `cache` keeps by `key`, or holds for a test.
    private static func picture(_ cache: NSCache<NSString, LampPlatformImage>, _ key: NSString) -> LampPlatformImage? {
        if let kept = cache.object(forKey: key) { return kept }
        readsLock.lock()
        defer { readsLock.unlock() }
        return holding ? held[ObjectIdentifier(cache)]?[key as String] : nil
    }

    /// Files marked in `cache` by `key`, as missing or headerless, held for
    /// a test as pictures are.
    nonisolated(unsafe) private static var heldMarks: [ObjectIdentifier: Set<String>] = [:]

    /// Whether `cache` marks the file at `key`, or holds its mark for a test.
    private static func isMarked(_ cache: NSCache<NSString, NSNull>, _ key: NSString) -> Bool {
        if cache.object(forKey: key) != nil { return true }
        readsLock.lock()
        defer { readsLock.unlock() }
        return holding && heldMarks[ObjectIdentifier(cache)]?.contains(key as String) == true
    }

    /// Marks the file at `key` in `cache`, and holds the mark for a test.
    private static func mark(_ cache: NSCache<NSString, NSNull>, _ key: NSString) {
        cache.setObject(NSNull(), forKey: key)
        readsLock.lock()
        if holding { heldMarks[ObjectIdentifier(cache), default: []].insert(key as String) }
        readsLock.unlock()
    }

    /// Keeps `image` in `cache` by `key`, and holds it for a test.
    private static func keep(_ image: LampPlatformImage, in cache: NSCache<NSString, LampPlatformImage>, _ key: NSString, cost: Int = 0) {
        cache.setObject(image, forKey: key, cost: cost)
        readsLock.lock()
        if holding { held[ObjectIdentifier(cache), default: [:]][key as String] = image }
        readsLock.unlock()
    }

    /// Readings held for a test, by the cache they were kept in, as
    /// pictures are: a cache of readings can let one go as it is kept, and
    /// a slide whose reading went before its turn isn't drawn ahead.
    nonisolated(unsafe) private static var heldBackdrops: [ObjectIdentifier: [String: BackdropBox]] = [:]

    /// The reading `cache` keeps by `key`, or holds for a test.
    private static func reading(_ cache: NSCache<NSString, BackdropBox>, _ key: NSString) -> BackdropBox? {
        if let kept = cache.object(forKey: key) { return kept }
        readsLock.lock()
        defer { readsLock.unlock() }
        return holding ? heldBackdrops[ObjectIdentifier(cache)]?[key as String] : nil
    }

    /// Keeps `box` in `cache` by `key`, and holds it for a test.
    private static func keep(_ box: BackdropBox, in cache: NSCache<NSString, BackdropBox>, _ key: NSString, cost: Int) {
        cache.setObject(box, forKey: key, cost: cost)
        readsLock.lock()
        if holding { heldBackdrops[ObjectIdentifier(cache), default: [:]][key as String] = box }
        readsLock.unlock()
    }

    private static let readsLock = NSLock()
    nonisolated(unsafe) private static var readsCounted: [String: (all: Int, onMain: Int)] = [:]

    /// Revisions whose headers couldn't be read, so a file not there yet
    /// isn't opened again at every draw; one that arrives has another
    /// revision, and is read.
    private static let headerless: NSCache<NSString, NSNull> = {
        let cache = NSCache<NSString, NSNull>()
        cache.countLimit = 1_024
        return cache
    }()

    /// The picture's size as drawn, its orientation applied, from the file's
    /// header alone: no pixels are read.
    private static func pictureSize(at url: URL, revision: String) -> CGSize? {
        let key = revision as NSString
        if let known = sizes.object(forKey: key) {
            #if canImport(UIKit)
            return known.cgSizeValue
            #else
            return known.sizeValue
            #endif
        }
        if isMarked(headerless, key) || isMarked(missing, key) { return nil }
        guard LampPresentationAssetOpening.mayOpen(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else {
            mark(headerless, missedRevision(of: url, kept: revision))
            return nil
        }
        // Orientations 5 to 8 turn the picture on its side.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let size = orientation >= 5 && orientation <= 8 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        #if canImport(UIKit)
        sizes.setObject(NSValue(cgSize: size), forKey: key)
        #else
        sizes.setObject(NSValue(size: size), forKey: key)
        #endif
        return size
    }

    /// The longest side, in pixels, a picture of `size` needs to cover
    /// `box` pixels: nil where that is the whole picture. Rounded up to a
    /// step of 256, so a slide resized by a point or two reads it once.
    static func reducedSide(of size: CGSize, covering box: CGSize) -> Int? {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return nil }
        let scale = max(box.width / size.width, box.height / size.height)
        let side = max(size.width, size.height) * scale
        let stepped = Int((side / 256).rounded(.up)) * 256
        return Double(stepped) < Double(max(size.width, size.height)) ? stepped : nil
    }

    /// The picture at `url` as it stood at `revision`, read no larger than
    /// covering `box` pixels needs, or whole where it needs the whole.
    private static func image(at url: URL, revision: String, covering box: CGSize?) -> LampPlatformImage? {
        guard let box, let size = pictureSize(at: url, revision: revision),
              let side = reducedSide(of: size, covering: box) else {
            return image(at: url, revision: revision)
        }
        let key = "\(revision)~\(side)" as NSString
        if let cached = picture(reduced, key) { return cached }
        guard LampPresentationAssetOpening.mayOpen(url) else {
            mark(missing, missedRevision(of: url, kept: revision))
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let read = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary) else {
            return image(at: url, revision: revision)
        }
        #if canImport(UIKit)
        let image = UIImage(cgImage: read)
        #else
        let image = NSImage(cgImage: read, size: CGSize(width: read.width, height: read.height))
        #endif
        keep(image, in: reduced, key, cost: read.bytesPerRow * read.height)
        readsLock.lock()
        if holding {
            readsCounted[url.path, default: (0, 0)].all += 1
            if Thread.isMainThread { readsCounted[url.path, default: (0, 0)].onMain += 1 }
        }
        readsLock.unlock()
        return image
    }

    /// The picture at `url` in `tint` for `theme`, made once and kept: no
    /// larger than covering `box` pixels needs, where a box is given.
    static func image(
        at url: URL,
        tint: LampPresentationImageTint?,
        theme: LampPresentationTheme,
        covering box: CGSize? = nil
    ) -> LampPlatformImage? {
        // One revision for the picture and its tinted copy: read twice, a
        // file replaced between the reads would keep the old picture's tint
        // under the new file's revision (Codex, round 1 on 74bf387).
        let read = revision(of: url)
        guard let tint, tint != .none else { return image(at: url, revision: read, covering: box) }
        // The tinted copy before its base: kept apart, the base may have
        // gone while the copy stayed, and is not read again to find it.
        let side = box.flatMap { box in pictureSize(at: url, revision: read).flatMap { reducedSide(of: $0, covering: box) } }
        let key = "\(read)#\(LampPresentationTint.key(tint, theme: theme))\(side.map { "~\($0)" } ?? "")" as NSString
        if let cached = picture(cache, key) { return cached }
        guard let base = image(at: url, revision: read, covering: box) else { return nil }
        #if canImport(UIKit)
        guard let cgImage = base.cgImage,
              let tinted = LampPresentationTint.tinted(cgImage, tint, theme: theme) else { return base }
        // The orientation the file asked for, which a CGImage does not carry.
        let image = UIImage(cgImage: tinted, scale: base.scale, orientation: base.imageOrientation)
        #elseif canImport(AppKit)
        guard let cgImage = base.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let tinted = LampPresentationTint.tinted(cgImage, tint, theme: theme) else { return base }
        let image = NSImage(cgImage: tinted, size: base.size)
        #endif
        keep(image, in: cache, key)
        return image
    }

    /// Whether the picture at `url` can be drawn: its header read, where
    /// it can be, else the file itself. Asked as a slide is drawn, so a
    /// deck of more pictures than `cache` holds doesn't read each file
    /// again whenever it is asked.
    static func isReadable(at url: URL) -> Bool {
        let read = revision(of: url)
        return pictureSize(at: url, revision: read) != nil || image(at: url, revision: read) != nil
    }

    /// Whether `image(at:tint:theme:covering:)` would answer from what is
    /// already read, its header included: nothing is read to answer, so a
    /// slide may ask it on the main thread before it draws.
    static func isRead(
        at url: URL,
        tint: LampPresentationImageTint?,
        theme: LampPresentationTheme,
        covering box: CGSize?
    ) -> Bool {
        let read = revision(of: url)
        let key = read as NSString
        // With no header read, as far as the drawing can go: a picture
        // AppKit read whole where ImageIO reads no size, as a PDF, or a
        // file known missing (Codex, round 4).
        guard let size = sizes.object(forKey: key) else {
            return picture(cache, key) != nil || isKnownUnreadable(revision: read)
        }
        #if canImport(UIKit)
        let side = box.flatMap { reducedSide(of: size.cgSizeValue, covering: $0) }
        #else
        let side = box.flatMap { reducedSide(of: size.sizeValue, covering: $0) }
        #endif
        if let tint, tint != .none {
            let tinted = "\(read)#\(LampPresentationTint.key(tint, theme: theme))\(side.map { "~\($0)" } ?? "")" as NSString
            return picture(cache, tinted) != nil
        }
        guard let side else { return picture(cache, key) != nil }
        return picture(reduced, "\(read)~\(side)" as NSString) != nil
    }

    /// The picture's size as drawn: on a phone from its header where that
    /// can be read, so asking a picture's shape doesn't hold the picture.
    /// The Mac draws a picture at the size AppKit gives it, which a file's
    /// resolution can make another shape than its pixels (Codex, round 2 on
    /// c7793059), so it asks AppKit, as it did.
    static func size(at url: URL) -> CGSize? {
        size(at: url, read: revision(of: url))
    }

    /// The picture's size as `size(at:)` gives it, at `read`, a revision
    /// of its file.
    private static func size(at url: URL, read: String) -> CGSize? {
        #if canImport(UIKit)
        return pictureSize(at: url, revision: read) ?? image(at: url, revision: read)?.size
        #else
        return appKitSize(read) ?? image(at: url, revision: read)?.size ?? pictureSize(at: url, revision: read)
        #endif
    }

    private final class BackdropBox {
        let backdrop: LampPresentationBackdrop
        init(_ backdrop: LampPresentationBackdrop) { self.backdrop = backdrop }
    }

    private static let backdrops: NSCache<NSString, BackdropBox> = {
        let cache = NSCache<NSString, BackdropBox>()
        cache.countLimit = 64
        cache.totalCostLimit = backdropBytes
        return cache
    }()

    /// The bytes the readings kept may hold, each cache: a reading of a
    /// widescreen slide is 14,400 cells, each now holding its corners, nine
    /// tones and two layers in place, so 64 by count alone could hold well
    /// over a hundred megabytes (Codex, round 5 on item 8).
    static let backdropBytes = 96 << 20

    /// What a reading costs a cache: its cells as laid out in memory, and
    /// the samples it keeps.
    static func cost(of backdrop: LampPresentationBackdrop) -> Int {
        backdrop.cells.count * MemoryLayout<LampPresentationBackdrop.Cell>.stride
            + (backdrop.samples?.rgb.count ?? 0)
    }

    private final class TreatmentBox {
        let treatment: LampPresentationBackdrop.Treatment
        init(_ treatment: LampPresentationBackdrop.Treatment) { self.treatment = treatment }
    }

    private static let treatments: NSCache<NSString, TreatmentBox> = {
        let cache = NSCache<NSString, TreatmentBox>()
        cache.countLimit = 256
        return cache
    }()

    /// The picture as it stands, and as the slide shows it: a still's file
    /// as it is, so a replaced file is read again, its crop, its tint and
    /// whether it is softened, so a picture moved, recoloured or drawn
    /// sharp is read again; a played file with no still by its name and
    /// ground alone, since it is never read.
    private static func backdropKey(
        _ source: LampPresentationBackdropSource,
        _ aspectRatio: LampPresentationAspectRatio,
        _ look: BackdropLook,
        fresh: Bool = false,
        read: String? = nil
    ) -> String {
        // Only a focus the crop would use: an out-of-range one is drawn as
        // the centre, and the preview reads decks it has not validated, so a
        // huge value must not reach the conversion to an integer.
        let focus = look.focus.flatMap { $0.isValid ? $0 : nil }
            .map { "\(Int(($0.x * 1_000).rounded())),\(Int(($0.y * 1_000).rounded()))" } ?? "-"
        let picture = switch source {
        case .still(let url): read ?? (fresh ? freshRevision(of: url) : revision(of: url))
        case let .posterless(movie, ground): "posterless:\(movie.path)#\(ground.hex)"
        }
        return "\(picture)#\(aspectRatio.rawValue)#\(focus)#\(LampPresentationTint.key(look.tint, theme: look.theme))"
            + (look.movesTinted ? "" : "#moves-untinted")
            + (look.softened ? "" : "#unsoftened")
            + (look.ground.map { "#ground:\($0.hex)" } ?? "")
    }

    /// How a picture behind a slide is shown: where its crop sits, how it
    /// is tinted in which theme's colours, how it is washed, and whether it
    /// is softened under the words.
    struct BackdropLook {
        var focus: LampPresentationFocus?
        var tint: LampPresentationImageTint?
        var theme: LampPresentationTheme
        /// Whether what it shows while it moves is drawn in the tint and
        /// the wash too: a streamed clip is not (records 0072, 0111).
        var movesTinted = true
        /// How the picture lies under the words: softened, and washed or
        /// not; or as it is, never washed.
        var under: Under
        /// The slide's ground, which shows through a transparent picture,
        /// as the canvas draws it there; nil reads it over black.
        var ground: LampPresentationColor?

        /// How a picture lies under the words.
        enum Under: Equatable {
            /// Blurred by `LampPresentationBackdrop.softening` under the
            /// words, and read so (record 0071), with the ground laid over
            /// the whole picture, after its tint and under any cover
            /// (record 0111), or nil for none.
            case softened(wash: LampPresentationBackdrop.Wash?)
            /// As it is, read at its own pixels
            /// (`LampPresentationBackdropSampler.unsoftened(_:shown:columns:)`).
            /// Never washed: its reading keeps no samples for a wash to
            /// choose each cell's extremes from again, and washing a cell's
            /// own two can reorder what its samples would not (record 0111).
            case unsoftened
        }

        /// The wash over the picture; nil for none, and always where it is
        /// unsoftened.
        var wash: LampPresentationBackdrop.Wash? {
            if case .softened(let wash) = under { return wash }
            return nil
        }

        var softened: Bool { under != .unsoftened }

        /// A picture softened under the words, washed by `wash`.
        init(
            focus: LampPresentationFocus? = nil, tint: LampPresentationImageTint? = nil, theme: LampPresentationTheme,
            movesTinted: Bool = true, wash: LampPresentationBackdrop.Wash? = nil, ground: LampPresentationColor? = nil
        ) {
            self.init(focus: focus, tint: tint, theme: theme, movesTinted: movesTinted, under: .softened(wash: wash), ground: ground)
        }

        init(
            focus: LampPresentationFocus? = nil, tint: LampPresentationImageTint? = nil, theme: LampPresentationTheme,
            movesTinted: Bool = true, under: Under, ground: LampPresentationColor? = nil
        ) {
            self.focus = focus
            self.tint = tint
            self.theme = theme
            self.movesTinted = movesTinted
            self.under = under
            self.ground = ground
        }

        /// What a cache tells one wash from another by.
        var washKey: String {
            guard let wash else { return "unwashed" }
            return "wash:#\(wash.ground.hex):\(wash.amount.bitPattern)"
        }
    }

    /// How words in `regions` are set over the picture at `url`, remembered.
    ///
    /// Choosing reads every cell under the words a dozen times over, and a
    /// slide is drawn again whenever anything around it changes — as a
    /// thumbnail and on the stage alike. Regions are fractions of the slide,
    /// so a slide drawn at any size asks the same question and gets the same
    /// answer.
    static func treatment(
        for regions: [CGRect],
        over source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        theme: LampPresentationTheme,
        look: BackdropLook,
        moments: Int = 1,
        tones: LampPresentationMovingTones? = nil,
        preferred: LampPresentationBackdrop.Preference? = nil,
        laidOut: Bool = false
    ) -> LampPresentationBackdrop.Treatment? {
        let places = regions.map { region -> String in
            guard !region.isNull, !region.isEmpty, !region.isInfinite else { return "-" }
            return [region.minX, region.minY, region.width, region.height]
                .map { String(Int(($0 * 1_000).rounded())) }
                .joined(separator: ",")
        }
        let key = [
            backdropKey(source, aspectRatio, look),
            theme.foregroundColor,
            theme.backgroundColor,
            theme.accentColor,
            (theme.highlights ?? [:]).sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ","),
            places.joined(separator: ";"),
            "\(moments)",
            // What a moving picture may show, its range included (record 0072).
            tones.map { "\($0)" } ?? "still",
            // The whole request: its form and floor set the cover the words
            // are checked at, so two frames that differ only in them differ.
            preferred.map {
                "\($0.ink ?? "-"),\($0.scrim ?? "-"),\($0.form.rawValue),\($0.floor.map { String($0.bitPattern) } ?? "-")"
            } ?? "-",
            "\(laidOut)",
            // The wash is laid over the cached reading, not kept in it
            // (record 0111).
            look.washKey,
        ].joined(separator: "|") as NSString
        if let cached = treatments.object(forKey: key) { return cached.treatment }
        guard let backdrop = backdrop(at: source, aspectRatio: aspectRatio, look: look) else { return nil }
        let treatment = backdrop.treatment(
            for: regions, theme: theme, moments: moments, tones: tones, preferred: preferred,
            laidOut: laidOut
        )
        treatments.setObject(TreatmentBox(treatment), forKey: key)
        return treatment
    }

    /// How many judgements this session has asked for, and how many of
    /// them were judged afresh rather than found kept: each set of words
    /// over a picture is judged once, so the second stays near the number
    /// of frames seen however long a list is scrolled.
    static var judgementCounts: (asked: Int, judged: Int) {
        countsLock.lock()
        defer { countsLock.unlock() }
        return judgementsCounted
    }

    /// The same, over the picture at `url` alone, while `countsByFile`:
    /// for tests, as other suites judge words at the same time.
    static func judgementCounts(of url: URL) -> (asked: Int, judged: Int) {
        countsLock.lock()
        defer { countsLock.unlock() }
        return judgementsCountedByPicture[url.path] ?? (0, 0)
    }

    /// How many times the main thread has read the whole picture at `url`
    /// from the disk while `countsByFile`: for tests.
    static func wholeReadsOnMain(of url: URL) -> Int {
        countsLock.lock()
        defer { countsLock.unlock() }
        return wholeReadsOnMain[url.path] ?? 0
    }

    /// How many times the main thread has read the revision of the file at
    /// `url` from the disk while `countsByFile`: for tests.
    static func revisionsReadOnMain(of url: URL) -> Int {
        countsLock.lock()
        defer { countsLock.unlock() }
        return revisionsReadOnMain[url.path] ?? 0
    }

    /// Whether judgements and revisions read are counted by file: for
    /// tests, each suite that counts asking while it runs, so a session
    /// keeps no count for every file it has seen.
    static func countsByFile(_ counts: Bool) {
        countsLock.lock()
        countingByFile += counts ? 1 : -1
        if countingByFile == 0 {
            judgementsCountedByPicture = [:]
            revisionsReadOnMain = [:]
            wholeReadsOnMain = [:]
        }
        countsLock.unlock()
    }

    nonisolated(unsafe) private static var countingByFile = 0
    private static let countsLock = NSLock()
    nonisolated(unsafe) private static var judgementsCounted = (asked: 0, judged: 0)
    nonisolated(unsafe) private static var judgementsCountedByPicture: [String: (asked: Int, judged: Int)] = [:]
    nonisolated(unsafe) private static var revisionsReadOnMain: [String: Int] = [:]
    nonisolated(unsafe) private static var wholeReadsOnMain: [String: Int] = [:]

    private static func countJudgement(over source: LampPresentationBackdropSource, judged: Bool) {
        let path = switch source {
        case .still(let url): url.path
        case .posterless(let movie, _): movie.path
        }
        countsLock.lock()
        if judged { judgementsCounted.judged += 1 } else { judgementsCounted.asked += 1 }
        if countingByFile > 0 {
            var counts = judgementsCountedByPicture[path] ?? (0, 0)
            if judged { counts.judged += 1 } else { counts.asked += 1 }
            judgementsCountedByPicture[path] = counts
        }
        countsLock.unlock()
    }

    /// Judgements kept for the session, the oldest let go past
    /// `judgementsKeptAtMost`.
    ///
    /// An `NSCache` of 256 let them go: a deck of 89 slides laid out as
    /// columns asks for 560 judgements, and a phone empties an `NSCache` as
    /// the pictures it decodes press on memory. Scrolled down a slide list
    /// and back, a third of its judgements were judged again, each a
    /// reading of its picture's cells costing milliseconds on the main
    /// thread. A judgement is a few hundred bytes, so a session's are kept.
    ///
    /// Kept by the key's bytes, as an `NSString` compared them: two paths a
    /// `String` holds equal, composed and decomposed accents, can be two
    /// pictures.
    private static let judgementsLock = NSLock()
    nonisolated(unsafe) private static var judgementsKept: [[UInt8]: LampPresentationFrameJudgement] = [:]
    nonisolated(unsafe) private static var judgementsOrder: [[UInt8]] = []
    static let judgementsKeptAtMost = 4_096

    private static func keptJudgement(_ key: [UInt8]) -> LampPresentationFrameJudgement? {
        judgementsLock.lock()
        defer { judgementsLock.unlock() }
        return judgementsKept[key]
    }

    private static func keep(_ judgement: LampPresentationFrameJudgement, for key: [UInt8]) {
        judgementsLock.lock()
        defer { judgementsLock.unlock() }
        if judgementsKept.updateValue(judgement, forKey: key) == nil {
            judgementsOrder.append(key)
        }
        if judgementsOrder.count > judgementsKeptAtMost {
            let gone = judgementsOrder.prefix(judgementsKeptAtMost / 4)
            for key in gone { judgementsKept[key] = nil }
            judgementsOrder.removeFirst(gone.count)
        }
    }

    /// Lets every judgement go, for tests.
    static func forgetJudgements() {
        judgementsLock.lock()
        judgementsKept = [:]
        judgementsOrder = []
        judgementsLock.unlock()
    }

    /// How `ask`'s words are set over the picture at `url`, judged by core
    /// (`LampPresentationBackdrop.judge(_:theme:)`, record 0111) and
    /// remembered as `treatment(for:…)` remembers a treatment; nil where the
    /// picture can't be read.
    static func judgement(
        of ask: LampPresentationFrameAsk,
        over source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        theme: LampPresentationTheme,
        look: BackdropLook
    ) -> LampPresentationFrameJudgement? {
        func preference(_ preferred: LampPresentationBackdrop.Preference?) -> String {
            preferred.map {
                "\($0.ink ?? "-"),\($0.scrim ?? "-"),\($0.form.rawValue),\($0.floor.map { String($0.bitPattern) } ?? "-")"
            } ?? "-"
        }
        // The bounds exactly: rounded, two sets of words either side of a
        // sampler cell's edge read different cells under one key, and a
        // confirmation could take another's verdict (Codex, round 4 on
        // item 5).
        let places = ask.regions.map { region -> String in
            guard !region.isNull, !region.isEmpty, !region.isInfinite else { return "-" }
            return [region.minX, region.minY, region.width, region.height]
                .map { String($0.bitPattern, radix: 16) }
                .joined(separator: ",")
        }
        let key = [
            backdropKey(source, aspectRatio, look),
            theme.foregroundColor, theme.backgroundColor, theme.accentColor,
            (theme.highlights ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","),
            places.joined(separator: ";"),
            "\(ask.moments)",
            ask.tones.map { "\($0)" } ?? "still",
            preference(ask.asked),
            preference(ask.own),
            "\(ask.laidOut)",
            look.washKey,
        ].joined(separator: "|").utf8.map { $0 }
        countJudgement(over: source, judged: false)
        if let kept = keptJudgement(key) { return kept }
        guard let backdrop = backdrop(at: source, aspectRatio: aspectRatio, look: look) else { return nil }
        countJudgement(over: source, judged: true)
        let judgement = backdrop.judge(ask, theme: theme)
        keep(judgement, for: key)
        return judgement
    }

    /// Whether the file at a revision is known not to be there, or not to
    /// be a picture: read as far as it can be. Drawn as missing, it reads
    /// nothing, and one that arrives has another revision. Marked missing
    /// by any draw, a full slide's included (Codex, round 4).
    private static func isKnownUnreadable(revision: String) -> Bool {
        isMarked(missing, revision as NSString)
    }

    /// Whether `backdrop(at:aspectRatio:look:)` would answer from what is
    /// already read, washed as `look` washes it: nothing is read to answer.
    static func isRead(
        backdrop source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook
    ) -> Bool {
        guard case .still(let url) = source else { return true }
        if isKnownUnreadable(revision: revision(of: url)) { return true }
        let key = backdropKey(source, aspectRatio, look)
        guard look.wash != nil else { return reading(backdrops, key as NSString) != nil }
        return reading(washedBackdrops, "\(key)|\(look.washKey)" as NSString) != nil
    }

    /// The picture at `url` read for the words to be laid over it, kept with
    /// the same key as the image so a replaced file is read again, and
    /// washed as `look` washes it (record 0111). The reading is kept
    /// unwashed, so a wash changed in Studio reads no file again; a video
    /// streamed over the picture plays unwashed, so only its poster is.
    static func backdrop(
        at source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook
    ) -> LampPresentationBackdrop? {
        backdrop(at: source, aspectRatio: aspectRatio, look: look, read: nil)
    }

    /// The picture behind as `backdrop(at:aspectRatio:look:)` reads it,
    /// and, where `sized`, its still's size as `size(at:)` gives it, both
    /// at one revision of its file. Asked apart, a file replaced between
    /// the two would pair one picture's pixels with another's shape, as a
    /// drift's survey did, asking the shape a cell at a time.
    ///
    /// One revision, but where neither is kept yet, two reads of the file:
    /// one replaced between the sampler's read and the size's, a moment
    /// apart, still pairs them, each kept under the old revision as the
    /// cache keeps any file replaced as it is read, until the next look
    /// reads it again (Codex, round 3). Taking both from one read would
    /// mean the sampler giving the size AppKit draws at, which it does not
    /// read.
    static func backdrop(
        at source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook,
        sized: Bool
    ) -> (backdrop: LampPresentationBackdrop, size: CGSize?)? {
        let read = source.still.map { revision(of: $0) }
        guard let backdrop = backdrop(at: source, aspectRatio: aspectRatio, look: look, read: read) else { return nil }
        guard sized, let url = source.still, let read else { return (backdrop, nil) }
        return (backdrop, size(at: url, read: read))
    }

    /// The picture behind, its still at `read` where one is given.
    private static func backdrop(
        at source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook,
        read: String?
    ) -> LampPresentationBackdrop? {
        // One revision for the reading and its washed copy: read twice, a
        // file replaced between the reads would keep the old pixels under
        // the new revision (Codex, round 2 on item 5).
        let key = backdropKey(source, aspectRatio, look, read: read)
        guard let wash = look.wash else {
            return reading(at: source, key: key, aspectRatio: aspectRatio, look: look, ground: nil)?.picture
        }
        // Washed once a wash: the extremes are chosen again from every
        // cell's samples (record 0111).
        let washedKey = "\(key)|\(look.washKey)" as NSString
        if let cached = reading(washedBackdrops, washedKey) { return cached.backdrop }
        guard let read = reading(at: source, key: key, aspectRatio: aspectRatio, look: look, ground: wash.ground) else { return nil }
        let washed = read.backdrop(washed: wash.amount)
        keep(BackdropBox(washed), in: washedBackdrops, washedKey, cost: cost(of: washed))
        return washed
    }

    /// The picture behind as read, unwashed, and how a wash toward `ground`
    /// lays over it (record 0111): a still, read from its file; a played
    /// file with no still, its ground and the greys the file may show,
    /// never read. What the canvas judges at its own wash, and a tool at
    /// any other. Nil for a picture unsoftened, which is never washed
    /// (`BackdropLook.Under.unsoftened`).
    static func reading(
        at source: LampPresentationBackdropSource,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook,
        ground: LampPresentationColor?
    ) -> LampPresentationWashReading? {
        guard look.softened else { return nil }
        // The file as it is now, not as a slide last drew it: a check that
        // reads the picture twice to see it was not replaced in between
        // must see a replacement made a moment ago (record 0111).
        let key = backdropKey(source, aspectRatio, look, fresh: true)
        return reading(at: source, key: key, aspectRatio: aspectRatio, look: look, ground: ground)
    }

    private static func reading(
        at source: LampPresentationBackdropSource,
        key: String,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook,
        ground: LampPresentationColor?
    ) -> LampPresentationWashReading? {
        let ground = ground ?? .init(red: 0, green: 0, blue: 0)
        switch source {
        case .still(let url):
            return sampledBackdrop(at: url, key: key, aspectRatio: aspectRatio, look: look).map {
                .init(picture: $0, ground: ground, washesCells: true, washesGreys: look.movesTinted, identity: key)
            }
        case .posterless(_, let drawn):
            return .init(
                picture: posterless(on: drawn, look: look), ground: ground, washesCells: false, washesGreys: look.movesTinted,
                identity: key
            )
        }
    }

    /// A few readings washed, for a slide drawn again and again at one
    /// wash; the readings themselves stay unwashed in `backdrops`.
    private static let washedBackdrops: NSCache<NSString, BackdropBox> = {
        let cache = NSCache<NSString, BackdropBox>()
        cache.countLimit = 16
        cache.totalCostLimit = backdropBytes / 4
        return cache
    }()

    /// What a picture that plays a file but has no still shows behind the
    /// words, unwashed: `ground`, as it is drawn until the first frame, and
    /// the greys the file may show, in its tint (record 0111); a wash lays
    /// over the greys alone (`LampPresentationWashReading`).
    private static func posterless(on ground: LampPresentationColor, look: BackdropLook) -> LampPresentationBackdrop {
        var backdrop = LampPresentationBackdrop.uniform(ground)
        backdrop.greyTint = look.movesTinted ? LampPresentationBackdrop.GreyTint(look.tint, theme: look.theme) : nil
        return backdrop
    }

    private static func sampledBackdrop(
        at url: URL,
        key: String,
        aspectRatio: LampPresentationAspectRatio,
        look: BackdropLook
    ) -> LampPresentationBackdrop? {
        let key = key as NSString
        if let cached = reading(backdrops, key) { return cached.backdrop }
        guard let backdrop = LampPresentationBackdropSampler.backdrop(
            at: url,
            aspectRatio: aspectRatio,
            focus: look.focus,
            tint: look.tint,
            theme: look.theme,
            movesTinted: look.movesTinted,
            softened: look.softened,
            ground: look.ground
        ) else { return nil }
        keep(BackdropBox(backdrop), in: backdrops, key, cost: cost(of: backdrop))
        return backdrop
    }

    /// The picture to draw: no larger than covering `box` pixels needs,
    /// where a box is given.
    static func swiftUIImage(
        at url: URL,
        tint: LampPresentationImageTint? = nil,
        theme: LampPresentationTheme? = nil,
        covering box: CGSize? = nil
    ) -> Image? {
        let platformImage = theme.map { image(at: url, tint: tint, theme: $0, covering: box) }
            ?? image(at: url, revision: revision(of: url), covering: box)
        guard let platformImage else { return nil }
        #if canImport(UIKit)
        return Image(uiImage: platformImage)
        #elseif canImport(AppKit)
        return Image(nsImage: platformImage)
        #else
        return nil
        #endif
    }
}

#endif
