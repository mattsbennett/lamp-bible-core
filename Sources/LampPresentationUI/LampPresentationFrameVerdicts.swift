import Foundation
import LampCore
import SwiftUI

/// What became of a frame's asks, said once from its treatment (record
/// 0071): `render_deck`'s notes and Slide Studio's lines are both worded
/// from these, so neither judges a frame for itself.
public enum LampPresentationFrameVerdict: Equatable, Sendable {
    /// The ink the frame named didn't read here, so Lamp drew `drawn`.
    case inkReplaced(asked: String, drawn: String)
    /// The slide theme's `foregroundColor`, taken where the frame names no
    /// ink Lamp can read (`unknownAsked`, the name it couldn't), didn't read
    /// here, so Lamp drew `drawn` (record 0065).
    case inheritedInkReplaced(inherited: String, drawn: String, unknownAsked: String?)
    /// The backing colour the frame named didn't let its words read, so
    /// Lamp laid `drawn`, or its own cover where nil.
    case backingReplaced(asked: String, drawn: String?)
    /// The ink the frame named stands, but reaches only `contrast`: nothing
    /// in the theme reads better. `kept` says the ink named is the colour
    /// drawn; false, the name was one Lamp couldn't read, and `drawn` is
    /// Lamp's own.
    case short(asked: String, drawn: String, contrast: Double, kept: Bool)
    /// The frame's rule reaches only `contrast` where it stands, in every
    /// colour Lamp had.
    case ruleShort(contrast: Double)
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
        if colorOverruled {
            verdicts.append(.backingReplaced(asked: askedColor ?? "", drawn: scrim))
        }
        // Kept, as the theme has nothing that reads better, but still short
        // of the target: said so, not called replaced.
        if !inkOverruled, !colorOverruled, let askedInk, contrast < LampPresentationBackdrop.targetContrast {
            verdicts.append(.short(asked: askedInk, drawn: text, contrast: contrast, kept: inkKept))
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
/// while the canvas is drawn, lets no view do.
public struct LampFrameTreatmentsPreference: PreferenceKey {
    public static let defaultValue: [LampPresentationFrameTreatment] = []

    public static func reduce(value: inout [LampPresentationFrameTreatment], nextValue: () -> [LampPresentationFrameTreatment]) {
        value += nextValue()
    }
}
