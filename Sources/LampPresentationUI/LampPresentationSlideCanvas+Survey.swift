import CoreGraphics
import Foundation
import LampCore

/// The picture behind a slide, surveyed for words (record 0078).
public struct LampPresentationBackdropSurvey: Equatable, Sendable {
    /// The picture's path in the deck: its still.
    public var picture: String
    /// Whether the picture drifts, read at each step of the drift.
    public var drifts: Bool
    /// What a video it plays may show: nil where it plays none.
    public var tones: LampPresentationMovingTones?
    public var survey: LampPresentationBackdrop.Survey
}

/// Why a slide could not be surveyed.
public enum LampPresentationBackdropSurveyError: Error, Equatable, LocalizedError {
    /// The slide has no picture behind it.
    case noPictureBehind
    /// The picture behind it names a file that isn't there, or can't be read.
    case noFile(String)

    public var errorDescription: String? {
        switch self {
        case .noPictureBehind:
            "This slide has no picture behind it to survey. Put an image block with placement \"background\" on it first."
        case .noFile(let path):
            "The picture behind this slide, \(path), isn't in the deck's folder or can't be read."
        }
    }
}

extension LampPresentationSlideCanvas {
    /// The picture behind this slide surveyed as this canvas reads it, not
    /// drawn: its own look (focus, tint and theme), its drift and the tones
    /// it judges a video by, through the same backdrop cache, so a survey
    /// can't differ from what a render judges.
    public func survey() throws -> LampPresentationBackdropSurvey {
        guard let background = plan.background else { throw LampPresentationBackdropSurveyError.noPictureBehind }
        let path = background.assetPath ?? ""
        guard let url = assetURL(background),
              let backdrop = LampPresentationAssetImageCache.backdrop(at: url, aspectRatio: style.aspectRatio, look: backdropLook)
        else { throw LampPresentationBackdropSurveyError.noFile(path) }
        // The slide at its design size: only the shape counts.
        let size = CGSize(width: style.aspectRatio == .widescreen ? 1_600 : 1_200, height: 900)
        let tones = movingTones
        return LampPresentationBackdropSurvey(
            picture: path,
            drifts: background.motion == .drift,
            tones: tones,
            survey: backdrop.survey(
                theme: readingTheme,
                moments: { sampled([$0], over: url, in: size) },
                tones: tones
            )
        )
    }
}
