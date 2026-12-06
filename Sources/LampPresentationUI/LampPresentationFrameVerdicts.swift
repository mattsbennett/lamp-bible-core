#if canImport(SwiftUI)
import Foundation
import LampCore
import SwiftUI

/// What became of a frame's asks, said once from its treatment (record
/// 0071): `render_deck`'s notes and Slide Studio's lines are both worded
/// from these, so neither judges a frame for itself.
public enum LampPresentationFrameVerdict: Equatable, Sendable {
    /// The ink the frame named didn't read here, so Lamp drew `drawn`.
    case inkReplaced(asked: String, drawn: String)
    /// The ink the frame named isn't a colour Lamp knows, so Lamp drew
    /// `drawn`, which reads: the slide theme's `foregroundColor` where
    /// `inherited` gives it, else Lamp's own. Not said to be unreadable.
    case inkUnknown(asked: String, drawn: String, inherited: String?)
    /// The slide theme's `foregroundColor`, taken where the frame names no
    /// ink Lamp can read (`unknownAsked`, the name it couldn't), didn't read
    /// here, so Lamp drew `drawn` (record 0065).
    case inheritedInkReplaced(inherited: String, drawn: String, unknownAsked: String?)
    /// The backing colour the frame named didn't let its words read, so
    /// Lamp laid what `laid` says in its place.
    case backingReplaced(asked: String, laid: Laid)
    /// The ink the frame named stands, but reaches only `contrast`: nothing
    /// in the theme reads better. `kept` says the ink named is the colour
    /// drawn; false, the name was one Lamp couldn't read, and `drawn` is
    /// Lamp's own.
    case short(asked: String, drawn: String, contrast: Double, kept: Bool)
    /// The slide theme's `foregroundColor`, taken where the frame names no
    /// ink Lamp can read (`unknownAsked`, the name it couldn't), stands but
    /// reaches only `contrast`: nothing in the theme reads better.
    case inheritedShort(inherited: String, contrast: Double, unknownAsked: String?)
    /// The ink drawn in place of the one the frame named, `drawn`, reaches
    /// only `contrast` too, at the cover the frame draws: nothing in the
    /// theme read, and it read best (Codex, round 4 on item 8).
    case replacedShort(drawn: String, contrast: Double)
    /// The frame's rule reaches only `contrast` where it stands, in every
    /// colour Lamp had.
    case ruleShort(contrast: Double)

    /// What Lamp laid behind a frame's words in place of the backing it
    /// asked for.
    public enum Laid: Equatable, Sendable {
        /// A cover or a plate in this colour.
        case colour(String)
        /// Nothing at all: the words read on what lies behind them as it is.
        case nothing
    }
}

extension LampPresentationFrameTreatment {
    /// What became of this frame's asks, in the order they are said: its
    /// ink, its backing, its rule. Empty where all stand and read.
    public var verdicts: [LampPresentationFrameVerdict] {
        var verdicts: [LampPresentationFrameVerdict] = []
        if inkOverruled {
            if let inheritedInk {
                verdicts.append(.inheritedInkReplaced(inherited: inheritedInk, drawn: text, unknownAsked: askedInk))
            } else {
                verdicts.append(.inkReplaced(asked: askedInk ?? "", drawn: text))
            }
        }
        // A colour name Lamp couldn't read is the validator's to say, as
        // such, not called one that doesn't read here (record 0094).
        if colorOverruled, !colorUnread {
            // A cover drawn at nothing lays nothing, whatever its colour.
            let laid: LampPresentationFrameVerdict.Laid = if let scrim, cover > 0 { .colour(scrim) } else { .nothing }
            verdicts.append(.backingReplaced(asked: askedColor ?? "", laid: laid))
        }
        // An ink kept, as the theme has nothing that reads better, but still
        // short of the target: said so, not called replaced, whatever became
        // of the backing.
        if !inkOverruled, contrast < LampPresentationBackdrop.targetContrast {
            if let inheritedInk {
                verdicts.append(.inheritedShort(inherited: inheritedInk, contrast: contrast, unknownAsked: askedInk))
            } else if let askedInk {
                verdicts.append(.short(asked: askedInk, drawn: text, contrast: contrast, kept: inkKept))
            }
        } else if inkOverruled, contrast < LampPresentationBackdrop.targetContrast {
            // Replaced, and what replaced it is short too: neither read.
            verdicts.append(.replacedShort(drawn: text, contrast: contrast))
        } else if !inkOverruled, inkUnread, let askedInk {
            // An ink name Lamp couldn't read, with a colour that reads drawn
            // in its place: the slide's where it gives one, else Lamp's own.
            verdicts.append(.inkUnknown(asked: askedInk, drawn: text, inherited: inheritedInk))
        }
        if ruleIsShort, let ruleContrast {
            verdicts.append(.ruleShort(contrast: ruleContrast))
        }
        return verdicts
    }
}

/// A composed slide's frame treatments as its canvas drew them, published
/// as a preference so a view around the canvas can read them once they are
/// settled, with onPreferenceChange, as `reportsFrameTreatments`, called
/// while the canvas is drawn, lets no view do. Each slide's treatments
/// are kept under its id, so a copy of a slide, drawn alike, is still news
/// to the reader, and two canvases under one reader don't mix their frames.
public struct LampFrameTreatmentsPreference: PreferenceKey {
    public struct Value: Equatable, Sendable {
        /// Each slide's frame treatments, by the slide's id.
        public var slides: [String: [LampPresentationFrameTreatment]]

        public init(slides: [String: [LampPresentationFrameTreatment]] = [:]) {
            self.slides = slides
        }

        /// One slide's treatments.
        public init(slideID: String, treatments: [LampPresentationFrameTreatment]) {
            self.slides = [slideID: treatments]
        }
    }

    public static let defaultValue = Value()

    /// Slide by slide: a slide drawn twice keeps the treatments of its first
    /// canvas, and no slide takes another's.
    public static func reduce(value: inout Value, nextValue: () -> Value) {
        value.slides.merge(nextValue().slides) { first, _ in first }
    }
}

#endif
