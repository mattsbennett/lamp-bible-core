import Foundation

/// The greys a picture's moving file shows, measured from its frames, and
/// the size of the file measured (record 0072): what Lamp may judge the
/// words over it against, in place of every grey from black to white.
///
/// `low` and `high` are grey levels from 0, black, to 1, white, as sRGB
/// writes a grey, already widened a step past what was measured. The range
/// is the whole picture's, every part of every frame, not the part under
/// the words; a video with black and white anywhere in it gains nothing.
///
/// Decoded leniently: a range Lamp can't read reads as none, and the words
/// are judged against every grey, as before (`unreadable` says which).
public struct LampPresentationVideoRange: Codable, Equatable, Sendable {
    public var low: Double?
    public var high: Double?
    /// The size of the file measured, in bytes: a range whose file has
    /// since changed is not trusted.
    public var bytes: Int64?
    /// Of `low`, `high` and `bytes`, those given as something other than a
    /// number. Never written back.
    public var unreadable: Set<String> = []

    public init(low: Double?, high: Double?, bytes: Int64?) {
        self.low = low
        self.high = high
        self.bytes = bytes
    }

    private enum CodingKeys: String, CodingKey {
        case low, high, bytes
    }

    /// Throws only where the value isn't an object, which the block reads
    /// as no range.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var unreadable = Set<String>()
        low = LampPresentationLenientField.number(container, .low, unreadable: &unreadable)
        high = LampPresentationLenientField.number(container, .high, unreadable: &unreadable)
        // Read as a whole number directly: one past what a 64-bit count
        // holds, or with a fraction, is unreadable, not rounded to fit.
        if let size = (try? container.decode(Bool.self, forKey: .bytes)) == nil
            ? try? container.decode(Int64.self, forKey: .bytes) : nil, size >= 0 {
            bytes = size
        } else {
            if LampPresentationLenientField.given(container, .bytes) { unreadable.insert("bytes") }
            bytes = nil
        }
        self.unreadable = unreadable
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(low, forKey: .low)
        try container.encodeIfPresent(high, forKey: .high)
        try container.encodeIfPresent(bytes, forKey: .bytes)
    }

    /// `low` and `high` where both are given, from 0 to 1, in order: what
    /// Lamp may judge against. Nil otherwise.
    public var greys: ClosedRange<Double>? {
        guard let low, let high, low.isFinite, high.isFinite,
              (0...1).contains(low), (0...1).contains(high), low <= high else { return nil }
        return low...high
    }

    /// One step of the greys Lamp judges a video against where it knows
    /// nothing of it, from black to white in eighteen: a measured range is
    /// widened by one each way, so a frame between those measured, or one
    /// encoded a little apart from what was drawn, still falls inside.
    public static let greyStep = 1.0 / 18

    /// The grey, from 0 to 1 as sRGB writes it, of relative `luminance`.
    public static func grey(ofLuminance luminance: Double) -> Double {
        let linear = min(max(luminance, 0), 1)
        return linear <= 0.003_039_5 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    /// A range measured from cells whose darkest luminance is `darkest` and
    /// lightest `lightest`, widened a grey step each way, of a file of
    /// `bytes`.
    public static func measured(darkest: Double, lightest: Double, bytes: Int64) -> Self {
        let low = max(0, grey(ofLuminance: darkest) - greyStep)
        let high = min(1, grey(ofLuminance: lightest) + greyStep)
        return .init(low: (low * 1_000).rounded(.down) / 1_000, high: (high * 1_000).rounded(.up) / 1_000, bytes: bytes)
    }
}

/// What a picture's moving file may show behind the words (record 0072).
public enum LampPresentationMovingTones: Equatable, Sendable {
    /// Anything at all: no range is known, or it can't be trusted.
    case any
    /// Only the greys in this range.
    case range(ClosedRange<Double>)
}

extension LampPresentationBlock {
    /// The file a picture plays while presented, a path like `assetPath`:
    /// its clip's, where that is a file, else its loop's. Nil where it plays
    /// none, isn't a picture, plays a loop Lamp won't play, or plays a clip
    /// from YouTube or Vimeo.
    public var movingFile: String? {
        guard kind == .image else { return nil }
        if let clip {
            if case .file(let path) = clip.origin { return path }
            return nil
        }
        guard let video, LampPresentationDeckValidator.isSafeAssetPath(video),
              LampPresentationVideo.isPlayable(video) else { return nil }
        return video
    }

    /// What this picture may show while it moves, as its measured range
    /// says, nil where it doesn't move. Its range counts where it is
    /// readable, with the size of the file measured, and the file it plays
    /// is a file; a streamed clip shows
    /// anything. Whether the file is still the one measured is
    /// `movingTones(fileBytes:)`.
    public var movingTones: LampPresentationMovingTones? {
        guard video != nil || clip != nil else { return nil }
        guard movingFile != nil, let greys = videoRange?.greys,
              let bytes = videoRange?.bytes, bytes >= 0 else { return .any }
        return .range(greys)
    }

    /// As `movingTones`, with the range counting only where `fileBytes`, the
    /// size of the file it plays now, is the size measured. Unknown is not
    /// the same. For a file that is here: where it may not be,
    /// `movingTones(locate:exists:size:)`.
    public func movingTones(fileBytes: Int64?) -> LampPresentationMovingTones? {
        guard let tones = movingTones else { return nil }
        guard case .range = tones, let fileBytes, let measured = videoRange?.bytes, fileBytes == measured
        else { return .any }
        return tones
    }

    /// What this picture may show behind the words where it is drawn, its
    /// files found by `locate` and `exists` as a slide's playback finds them
    /// (`LampPresentationSlide.playback`): handed this block with the file
    /// it plays as its `assetPath`. Where that file is not here, nothing
    /// plays and only the still is drawn, so nil, as for a still (record
    /// 0072, amended). Where it is, as `movingTones(fileBytes:)` with the
    /// size `size` reads: a size that can't be read, nil, is every grey. A
    /// picture that plays no file, a streamed clip among them, is
    /// `movingTones`.
    public func movingTones(
        locate: (LampPresentationBlock) -> URL?,
        exists: (URL) -> Bool,
        size: (URL) -> Int64?
    ) -> LampPresentationMovingTones? {
        guard let tones = movingTones else { return nil }
        guard let path = movingFile else { return tones }
        var asMovie = self
        asMovie.assetPath = path
        guard let url = locate(asMovie), exists(url) else { return nil }
        return movingTones(fileBytes: size(url))
    }
}
