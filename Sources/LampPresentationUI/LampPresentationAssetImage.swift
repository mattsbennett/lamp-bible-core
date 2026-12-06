#if canImport(SwiftUI)
import Foundation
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
    /// Read through a URL made afresh: one kept and passed again holds the
    /// values it first read, and would give the old file's.
    private static func revision(of url: URL) -> String {
        if let read = readRevision { return read(url) }
        let values = try? URL(fileURLWithPath: url.path)
            .resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)@\(modified)/\(values?.fileSize ?? -1)"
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

        if let cached = cache.object(forKey: key) { return cached }
        // A deck can outlive its images — a sync that has not yet carried them,
        // or a file the author moved. Remember the miss so a slide showing a
        // placeholder does not retry the disk on every redraw.
        if missing.object(forKey: key) != nil { return nil }

        guard let data = try? Data(contentsOf: url),
              let image = LampPlatformImage(data: data) else {
            missing.setObject(NSNull(), forKey: key)
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }

    /// The picture at `url` in `tint` for `theme`, made once and kept.
    static func image(
        at url: URL,
        tint: LampPresentationImageTint?,
        theme: LampPresentationTheme
    ) -> LampPlatformImage? {
        // One revision for the picture and its tinted copy: read twice, a
        // file replaced between the reads would keep the old picture's tint
        // under the new file's revision (Codex, round 1 on 74bf387).
        let read = revision(of: url)
        guard let base = image(at: url, revision: read) else { return nil }
        guard let tint, tint != .none else { return base }
        let key = "\(read)#\(LampPresentationTint.key(tint, theme: theme))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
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
        cache.setObject(image, forKey: key)
        return image
    }

    /// The picture's shape, width over height, as drawn.
    static func size(at url: URL) -> CGSize? {
        image(at: url)?.size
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
        _ look: BackdropLook
    ) -> String {
        // Only a focus the crop would use: an out-of-range one is drawn as
        // the centre, and the preview reads decks it has not validated, so a
        // huge value must not reach the conversion to an integer.
        let focus = look.focus.flatMap { $0.isValid ? $0 : nil }
            .map { "\(Int(($0.x * 1_000).rounded())),\(Int(($0.y * 1_000).rounded()))" } ?? "-"
        let picture = switch source {
        case .still(let url): revision(of: url)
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

    private final class JudgementBox {
        let judgement: LampPresentationFrameJudgement
        init(_ judgement: LampPresentationFrameJudgement) { self.judgement = judgement }
    }

    private static let judgements: NSCache<NSString, JudgementBox> = {
        let cache = NSCache<NSString, JudgementBox>()
        cache.countLimit = 256
        return cache
    }()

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
        ].joined(separator: "|") as NSString
        if let cached = judgements.object(forKey: key) { return cached.judgement }
        guard let backdrop = backdrop(at: source, aspectRatio: aspectRatio, look: look) else { return nil }
        let judgement = backdrop.judge(ask, theme: theme)
        judgements.setObject(JudgementBox(judgement), forKey: key)
        return judgement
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
        // One revision for the reading and its washed copy: read twice, a
        // file replaced between the reads would keep the old pixels under
        // the new revision (Codex, round 2 on item 5).
        let key = backdropKey(source, aspectRatio, look)
        guard let wash = look.wash else {
            return reading(at: source, key: key, aspectRatio: aspectRatio, look: look, ground: nil)?.picture
        }
        // Washed once a wash: the extremes are chosen again from every
        // cell's samples (record 0111).
        let washedKey = "\(key)|\(look.washKey)" as NSString
        if let cached = washedBackdrops.object(forKey: washedKey) { return cached.backdrop }
        guard let read = reading(at: source, key: key, aspectRatio: aspectRatio, look: look, ground: wash.ground) else { return nil }
        let washed = read.backdrop(washed: wash.amount)
        washedBackdrops.setObject(BackdropBox(washed), forKey: washedKey, cost: cost(of: washed))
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
        return reading(at: source, key: backdropKey(source, aspectRatio, look), aspectRatio: aspectRatio, look: look, ground: ground)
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
        if let cached = backdrops.object(forKey: key) { return cached.backdrop }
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
        backdrops.setObject(BackdropBox(backdrop), forKey: key, cost: cost(of: backdrop))
        return backdrop
    }

    static func swiftUIImage(
        at url: URL,
        tint: LampPresentationImageTint? = nil,
        theme: LampPresentationTheme? = nil
    ) -> Image? {
        let platformImage = theme.map { image(at: url, tint: tint, theme: $0) } ?? image(at: url)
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
