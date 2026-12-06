#if canImport(SwiftUI)
import CoreGraphics
import CoreText
import Foundation
import LampCore
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// How large a line or a passage of text draws, measured with CoreText in the
/// deck's typeface, for a figure that must reserve room before SwiftUI lays
/// it out: a zoomed timeline's dates and events, whose frames are fixed so
/// nothing moves as the view zooms, and a map's names.
///
/// A count of characters guessed at widths that held for Latin dates and fell
/// far short for Chinese ones, and at heights that cut a long event short.
enum LampPresentationTextMeasure {
    /// The font the canvas draws `family` in at `size`: the same family, the
    /// same system design for Lamp's own styles, and the same smallest size
    /// (`floor`), or what is measured is not what is drawn.
    static func font(family: String?, size: CGFloat, bold: Bool, floor: CGFloat = 10) -> CTFont {
        font(family: family, size: size, weight: bold ? .bold : .regular, floor: floor)
    }

    /// The font the canvas draws `family` in at `size` and `weight`, in its
    /// small capitals where `smallCaps` (record 0066).
    static func font(
        family: String?, size: CGFloat, weight: LampPresentationTypeWeight, smallCaps: Bool = false, floor: CGFloat = 10
    ) -> CTFont {
        let size = max(size, floor)
        let named = family?.trimmingCharacters(in: .whitespacesAndNewlines)
        let font: CTFont
        switch named {
        case nil, "", "system-sans", "system-serif", "system-rounded":
            font = systemFont(size: size, weight: weight, design: named ?? "system-rounded")
        case .some(let name):
            let base = CTFontCreateWithName(name as CFString, size, nil)
            switch weight {
            case .regular:
                font = base
            case .bold:
                font = CTFontCreateCopyWithSymbolicTraits(base, size, nil, .traitBold, .traitBold) ?? base
            default:
                // The face of the family nearest the weight, as a custom
                // font given a weight is drawn.
                let descriptor = CTFontDescriptorCreateWithAttributes([
                    kCTFontFamilyNameAttribute: CTFontCopyFamilyName(base),
                    kCTFontTraitsAttribute: [kCTFontWeightTrait: Self.weightTrait(weight)],
                ] as CFDictionary)
                font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
            }
        }
        guard smallCaps else { return font }
        // Lowercase letters as small capitals, the face's own, as SwiftUI's
        // `lowercaseSmallCaps()` draws them.
        let descriptor = CTFontDescriptorCreateCopyWithFeature(
            CTFontCopyFontDescriptor(font), kLowerCaseType as CFNumber, kLowerCaseSmallCapsSelector as CFNumber
        )
        return CTFontCreateCopyWithAttributes(font, size, nil, descriptor)
    }

    private static func weightTrait(_ weight: LampPresentationTypeWeight) -> CGFloat {
        #if canImport(AppKit)
        typealias Weight = NSFont.Weight
        #elseif canImport(UIKit)
        typealias Weight = UIFont.Weight
        #endif
        #if canImport(AppKit) || canImport(UIKit)
        let value: Weight = switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
        return value.rawValue
        #else
        return 0
        #endif
    }

    private static func systemFont(size: CGFloat, weight: LampPresentationTypeWeight, design: String) -> CTFont {
        #if canImport(AppKit)
        let base = NSFont.systemFont(ofSize: size, weight: NSFont.Weight(rawValue: weightTrait(weight)))
        let wanted: NSFontDescriptor.SystemDesign = switch design {
        case "system-serif": .serif
        case "system-sans": .default
        default: .rounded
        }
        let descriptor = base.fontDescriptor.withDesign(wanted) ?? base.fontDescriptor
        return (NSFont(descriptor: descriptor, size: size) ?? base) as CTFont
        #elseif canImport(UIKit)
        let base = UIFont.systemFont(ofSize: size, weight: UIFont.Weight(rawValue: weightTrait(weight)))
        let wanted: UIFontDescriptor.SystemDesign = switch design {
        case "system-serif": .serif
        case "system-sans": .default
        default: .rounded
        }
        let descriptor = base.fontDescriptor.withDesign(wanted) ?? base.fontDescriptor
        return UIFont(descriptor: descriptor, size: size) as CTFont
        #else
        return CTFontCreateUIFontForLanguage(weight >= .bold ? .emphasizedSystem : .system, size, nil)!
        #endif
    }

    /// The size `runs` draw at, each in bold where it is marked or where
    /// `bold`, wrapped to `width` where one is given, with `lineSpacing`
    /// between lines as the slide sets it.
    static func size(
        _ runs: [LampPresentationTextRun],
        family: String?,
        size: CGFloat,
        bold: Bool,
        width: CGFloat? = nil,
        lineSpacing: CGFloat = 0,
        floor: CGFloat = 10,
        rounded: Bool = true
    ) -> CGSize {
        Self.size(
            runs, family: family, size: size, weight: bold ? .bold : .regular, emphasis: .bold,
            width: width, lineSpacing: lineSpacing, floor: floor, rounded: rounded
        )
    }

    /// The size `runs` draw at in `weight`, each marked run in `emphasis`,
    /// with `tracking` points after each letter and in small capitals where
    /// `smallCaps`, as the slide sets type by its role (record 0066); wrapped
    /// to `width` where one is given, with `lineSpacing` between lines.
    static func size(
        _ runs: [LampPresentationTextRun],
        family: String?,
        size: CGFloat,
        weight: LampPresentationTypeWeight,
        emphasis: LampPresentationTypeWeight,
        tracking: CGFloat = 0,
        smallCaps: Bool = false,
        width: CGFloat? = nil,
        lineSpacing: CGFloat = 0,
        floor: CGFloat = 10,
        rounded: Bool = true
    ) -> CGSize {
        guard runs.contains(where: { !$0.text.isEmpty }), size > 0 else { return .zero }
        var spacing = lineSpacing
        let paragraph = withUnsafeBytes(of: &spacing) { pointer in
            let settings = [CTParagraphStyleSetting(
                spec: .lineSpacingAdjustment,
                valueSize: MemoryLayout<CGFloat>.size,
                value: pointer.baseAddress!
            )]
            return CTParagraphStyleCreate(settings, settings.count)
        }
        let string = CFAttributedStringCreateMutable(nil, 0)!
        for run in runs where !run.text.isEmpty {
            let start = CFAttributedStringGetLength(string)
            CFAttributedStringReplaceString(string, CFRange(location: start, length: 0), run.text as CFString)
            let range = CFRange(location: start, length: CFAttributedStringGetLength(string) - start)
            let font = font(
                family: family, size: size, weight: run.mark != nil ? emphasis : weight, smallCaps: smallCaps, floor: floor
            )
            CFAttributedStringSetAttribute(string, range, kCTFontAttributeName, font)
            CFAttributedStringSetAttribute(string, range, kCTParagraphStyleAttributeName, paragraph)
            if tracking != 0 {
                CFAttributedStringSetAttribute(string, range, kCTTrackingAttributeName, tracking as CFNumber)
            }
        }
        let setter = CTFramesetterCreateWithAttributedString(string)
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(
            setter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: width ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            nil
        )
        // Up to a whole point for a frame reserved in whole points; as it is
        // for a check against a frame that may be a fraction of one.
        return rounded ? CGSize(width: ceil(fitted.width), height: ceil(fitted.height)) : fitted
    }

    /// The size plain `text` draws at.
    static func size(
        _ text: String,
        family: String?,
        size: CGFloat,
        bold: Bool,
        width: CGFloat? = nil,
        lineSpacing: CGFloat = 0,
        floor: CGFloat = 10,
        rounded: Bool = true
    ) -> CGSize {
        Self.size(
            [LampPresentationTextRun(text: text, mark: nil)], family: family, size: size, bold: bold,
            width: width, lineSpacing: lineSpacing, floor: floor, rounded: rounded
        )
    }

    /// The most characters a line of `text` must keep together: the longest
    /// run between spaces, where each Chinese or Japanese character, which a
    /// line may break after, counts alone.
    static func longestUnbreakable(_ text: String) -> Int {
        var longest = 0
        var current = 0
        for character in text {
            if character.isWhitespace {
                current = 0
            } else if character.unicodeScalars.contains(where: breaksAround) {
                current = 0
                longest = max(longest, 1)
            } else {
                current += 1
                longest = max(longest, current)
            }
        }
        return longest
    }

    private static func breaksAround(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isIdeographic
            || (0x3040...0x30FF).contains(scalar.value)  // Hiragana and Katakana
            || (0x3000...0x303F).contains(scalar.value)  // CJK punctuation
            || (0xFF00...0xFFEF).contains(scalar.value)  // Full-width forms
    }
}

#endif
