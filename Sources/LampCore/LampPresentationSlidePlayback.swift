import Foundation

/// What a slide plays while it is presented, with the files that are here
/// (record 0069): its clip and its loop, each from the picture whose it is.
/// Asked in one place, as what a slide draws is (record 0058), so the canvas
/// that plays a slide and Slide Studio, which judges where a new movie goes
/// by what the slide would play, never choose apart.
public struct LampPresentationSlidePlayback: Equatable, Sendable {
    public struct Clip: Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            /// A file in the deck's assets, where it is here.
            case file(URL)
            /// A YouTube or Vimeo video.
            case streamed(LampPresentationClip.Origin)
        }

        public var blockID: String
        public var source: Source
        public var start: Double?
        public var end: Double?
        public var tint: LampPresentationImageTint?

        public init(blockID: String, source: Source, start: Double?, end: Double?, tint: LampPresentationImageTint?) {
            self.blockID = blockID
            self.source = source
            self.start = start
            self.end = end
            self.tint = tint
        }
    }

    public struct Loop: Equatable, Sendable {
        public var blockID: String
        public var url: URL
        public var tint: LampPresentationImageTint?

        public init(blockID: String, url: URL, tint: LampPresentationImageTint?) {
            self.blockID = blockID
            self.url = url
            self.tint = tint
        }
    }

    /// The clip the slide plays when its step is reached; nil where it has
    /// none, or its file is not here.
    public var clip: Clip?
    /// The video the slide loops; nil where it has none, or its file is not
    /// here.
    public var loop: Loop?

    public init(clip: Clip? = nil, loop: Loop? = nil) {
        self.clip = clip
        self.loop = loop
    }

    /// Which of a slide's movies to resolve: each is a look at the files,
    /// so a caller that needs one asks for that one alone.
    public struct Kinds: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let clip = Kinds(rawValue: 1)
        public static let loop = Kinds(rawValue: 2)
        public static let all: Kinds = [.clip, .loop]
    }
}

extension LampPresentationBlock {
    /// The loop this block offers a slide that asks it for one (record
    /// 0069): a picture's `video` in a format Lamp plays, on a picture with
    /// no clip, since one with a clip, even one Lamp can't play, plays the
    /// clip and never the loop. Nil otherwise. `playback` chooses its loop
    /// by it, and the validator counts what may loop by it, so the two
    /// never pick apart.
    public var playableLoop: String? {
        guard kind == .image, clip == nil, let video, LampPresentationVideo.isPlayable(video) else { return nil }
        return video
    }
}

extension LampPresentationSlide {
    /// What this slide plays (record 0069), its files found by `locate`,
    /// which is handed a picture block with the movie's path as its
    /// `assetPath` (so a movie is resolved by the rules a picture is), and
    /// `exists`.
    ///
    /// - The clip is `playedClip`'s, which is chosen without the files so a
    ///   slide's reveal counts its steps alike wherever it is drawn: where
    ///   that clip's file is not here, nothing plays a clip, and the clip
    ///   does not pass to another picture.
    /// - The loop is the picture behind the slide's, else the one beside its
    ///   words (`pictureBeside`: on an arranged slide, the one a frame
    ///   holds, record 0069 amended). A picture with a clip, even one
    ///   Lamp can't play, plays no loop, and the next is asked; so is one
    ///   whose loop is in a format Lamp doesn't play. A loop Lamp plays
    ///   whose file is not here stops the search: nothing loops.
    ///
    /// Only the `kinds` asked for are resolved, and their files looked at;
    /// the other is nil.
    public func playback(
        locate: (LampPresentationBlock) -> URL?,
        exists: (URL) -> Bool,
        kinds: LampPresentationSlidePlayback.Kinds = .all
    ) -> LampPresentationSlidePlayback {
        func found(_ block: LampPresentationBlock, at path: String) -> URL? {
            var asMovie = block
            asMovie.assetPath = path
            guard let url = locate(asMovie), exists(url) else { return nil }
            return url
        }

        var clip: LampPresentationSlidePlayback.Clip?
        if kinds.contains(.clip), let block = playedClip, let played = block.clip {
            let source: LampPresentationSlidePlayback.Clip.Source? = switch played.origin {
            case .file(let path): found(block, at: path).map { .file($0) }
            case .youtube, .vimeo: .streamed(played.origin)
            case .unplayable: nil
            }
            clip = source.map { .init(blockID: block.id, source: $0, start: played.start, end: played.end, tint: block.tint) }
        }

        var loop: LampPresentationSlidePlayback.Loop?
        guard kinds.contains(.loop) else { return .init(clip: clip) }
        // What the slide draws behind and beside its words, so a held
        // picture loops where it is drawn (record 0069, amended).
        for block in [pictureBehind, pictureBeside].compactMap({ $0 }) {
            guard let video = block.playableLoop else { continue }
            loop = found(block, at: video).map { .init(blockID: block.id, url: $0, tint: block.tint) }
            break
        }
        return .init(clip: clip, loop: loop)
    }
}
