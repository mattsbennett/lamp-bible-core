#if canImport(SwiftUI)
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
    /// can't differ from what a render judges. A picture that plays a file
    /// but has no still is surveyed over its ground and what the file may
    /// show, as it is judged.
    public func survey() throws -> LampPresentationBackdropSurvey {
        guard let background = plan.background else { throw LampPresentationBackdropSurveyError.noPictureBehind }
        let path = background.assetPath ?? ""
        // Read as the canvas reads it, a file played with no still among
        // them (Codex, round 2 on item 5). A drift's shape is taken once,
        // with the pixels, from the same revision of the file: asked a cell
        // at a time, a file replaced midway gave the later cells another
        // picture's drift over these pixels (Codex, round 2).
        let drifts = background.motion == .drift
        guard let source = backdropSource,
              let read = LampPresentationAssetImageCache.backdrop(
                  at: source, aspectRatio: style.aspectRatio, look: backdropLook, sized: drifts
              )
        else { throw LampPresentationBackdropSurveyError.noFile(path) }
        // The slide at its design size: only the shape counts.
        let size = CGSize(width: style.aspectRatio == .widescreen ? 1_600 : 1_200, height: 900)
        let anchor = driftAnchor(in: read.size, on: size)
        let tones = movingTones
        return LampPresentationBackdropSurvey(
            picture: path,
            drifts: drifts,
            tones: tones,
            survey: read.backdrop.survey(
                theme: readingTheme,
                moments: { Self.sampled([$0], anchor: anchor) },
                tones: tones
            )
        )
    }
}

#endif
