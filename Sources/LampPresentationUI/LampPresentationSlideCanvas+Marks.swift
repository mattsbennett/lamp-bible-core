import Foundation
import LampCore
import SwiftUI

/// One mark on a slide over a picture, as the readability agreement test
/// sees it (record 0071): where it is drawn, the ink chosen for it, and the
/// surface the check that chose that ink assumed lay under it, so the test
/// can read back what is really drawn there and compare. Internal: a test
/// hook, reported only through `reportsMarks`.
struct LampSlideMark: CustomStringConvertible {
    enum Kind: String {
        case words, accent, highlight, rule, credit
    }

    var kind: Kind
    /// The frame it is in; nil on a slide its layout draws, and for the
    /// credit of the picture behind.
    var frame: String?
    var blockID: String?
    /// On the page, in points from its top left.
    var rect: CGRect
    var ink: String
    /// Where the check read the picture for it: fractions of the slide, one
    /// at each moment of a picture that drifts.
    var regions: [CGRect]
    /// What the check assumed covered the picture there, and how strongly.
    var scrim: String
    var opacity: Double
    var overAnything: Bool
    var isShown: Bool

    var key: String { "\(kind.rawValue) \(frame ?? "-")/\(blockID ?? "-")" }
    var description: String { key }
}

extension LampPresentationSlideCanvas {
    /// The words drawn in an accent or highlight on `block`, with the ink
    /// each takes in `treatment`.
    private func emphasisInks(of block: LampPresentationBlock, in treatment: LampPresentationBackdrop.Treatment)
        -> [(kind: LampSlideMark.Kind, ink: String)] {
        var seen = Set<String>()
        return block.drawnRuns(on: slide.layout).compactMap(\.mark).compactMap { mark in
            let (kind, ink): (LampSlideMark.Kind, String) = switch mark {
            case .accent: (.accent, treatment.accent)
            case .highlight(let name): (.highlight, treatment.highlights[name] ?? treatment.accent)
            }
            return seen.insert("\(kind.rawValue)\(ink)").inserted ? (kind, ink) : nil
        }
    }

    /// The ink a block's words take: the accent for a subtitle or citation,
    /// as the slide draws them, else the words' colour.
    private func wordsInk(of block: LampPresentationBlock?, in treatment: LampPresentationBackdrop.Treatment) -> (LampSlideMark.Kind, String) {
        switch block?.kind {
        case .subtitle?, .citation?: (.accent, treatment.accent)
        default: (.words, treatment.text)
        }
    }

    /// A layout's marks: each block over its band, checked at its own
    /// least cover (or, with a slide theme's ink to check, at the cover
    /// drawn), as `treatment` chose.
    func layoutMarks(
        _ treatment: LampPresentationBackdrop.Treatment,
        kept: [(frame: CGRect, isShown: Bool, blockID: String?)],
        sampled: [CGRect],
        in size: CGSize,
        backdrop: URL
    ) -> [LampSlideMark] {
        guard !kept.isEmpty else { return [] }
        let moments = max(sampled.count / kept.count, 1)
        let overAnything = plan.background?.video != nil || plan.background?.clip != nil
        let checkedAtDrawn = slide.readingPreference != nil
        return kept.enumerated().flatMap { index, part -> [LampSlideMark] in
            let regions = (0..<moments).compactMap { moment in
                sampled.indices.contains(moment * kept.count + index) ? sampled[moment * kept.count + index] : nil
            }
            let opacity = checkedAtDrawn || !treatment.scrimOpacities.indices.contains(index)
                ? treatment.drawnOpacity : treatment.scrimOpacities[index]
            let block = slide.blocks.first { $0.id == part.blockID }
            let isCredit = block?.kind == .caption && plan.background != nil && plan.image == nil
            let (kind, ink) = isCredit ? (.credit, treatment.text) : wordsInk(of: block, in: treatment)
            func mark(_ kind: LampSlideMark.Kind, _ ink: String) -> LampSlideMark {
                LampSlideMark(
                    kind: kind, frame: nil, blockID: part.blockID, rect: part.frame, ink: ink, regions: regions,
                    scrim: treatment.scrim, opacity: opacity, overAnything: overAnything, isShown: part.isShown
                )
            }
            return [mark(kind, ink)] + (block.map { emphasisInks(of: $0, in: treatment) } ?? []).map { mark($0.kind, $0.ink) }
        }
    }

    /// A composed slide's marks: each frame's words checked at its cover as
    /// drawn, the credit at its own, and each rule where it stands, at the
    /// cover it was taken to stand on.
    func composedMarks(
        _ looks: [FrameLook], bounds: [LampSlideTextBound], proxy: GeometryProxy, backdrop: URL?
    ) -> [LampSlideMark] {
        guard let backdrop else { return [] }
        let overAnything = plan.background?.video != nil || plan.background?.clip != nil
        var marks: [LampSlideMark] = []
        for bound in bounds {
            var rect = proxy[bound.anchor]
            if let clip = bound.clip { rect = rect.intersection(proxy[clip]) }
            guard !rect.isNull, !rect.isEmpty,
                  let look = looks.first(where: { $0.name == bound.frame }), let treatment = look.treatment else { continue }
            let block = slide.blocks.first { $0.id == bound.blockID }
            let regions = sampled([Self.fraction(rect, of: proxy.size)], over: backdrop, in: proxy.size)
            let (kind, ink) = bound.frame == nil ? (.credit, treatment.text) : wordsInk(of: block, in: treatment)
            func mark(_ kind: LampSlideMark.Kind, _ ink: String) -> LampSlideMark {
                LampSlideMark(
                    kind: kind, frame: bound.frame, blockID: bound.blockID, rect: rect, ink: ink, regions: regions,
                    scrim: treatment.scrim, opacity: treatment.drawnOpacity, overAnything: overAnything,
                    isShown: bound.isShown
                )
            }
            marks.append(mark(kind, ink))
            marks += (block.map { emphasisInks(of: $0, in: treatment) } ?? []).map { mark($0.kind, $0.ink) }
        }
        for look in looks {
            guard let rule = look.rule, let treatment = look.treatment else { continue }
            let covered = look.cover.map { $0.covered.insetBy(dx: -0.5, dy: -0.5).contains(rule.rect) } ?? false
            marks.append(LampSlideMark(
                kind: .rule, frame: look.name, blockID: nil, rect: rule.rect, ink: rule.colorHex,
                regions: sampled([Self.fraction(rule.rect, of: proxy.size)], over: backdrop, in: proxy.size),
                scrim: treatment.scrim, opacity: covered ? treatment.drawnOpacity : 0,
                overAnything: overAnything, isShown: rule.isShown
            ))
        }
        return marks
    }
}

/// Lays its content out and, for the agreement test's probe only, draws
/// nothing of it (`hidesWords`). A modifier, so the branch is not one more
/// nest of opaque types in the canvas's body, which takes the compiler past
/// its limit.
struct LampHiddenWhenProbing: ViewModifier {
    var hidden: Bool

    func body(content: Content) -> some View {
        if hidden { content.hidden() } else { content }
    }
}
