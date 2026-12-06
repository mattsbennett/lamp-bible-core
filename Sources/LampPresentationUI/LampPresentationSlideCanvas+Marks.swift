#if canImport(SwiftUI)
import Foundation
import LampCore
import SwiftUI

/// What lies under a mark, as a check judges it: the picture's softened
/// cells under `regions` (a fraction of the slide at each moment of a
/// picture that moves) with `scrim` laid at `opacity`; or, with no picture,
/// one plain colour, `ground`.
struct LampSlideSurface: Equatable {
    struct Layer: Equatable {
        var color: String
        var opacity: Double
    }

    var regions: [CGRect] = []
    var scrim: String?
    var opacity: Double = 0
    var ground: String?
    /// Covers laid over the picture under `scrim`, in order: the credit's
    /// own cover over a frame's plate.
    var below: [Layer] = []
}

/// One mark on a slide, judged (record 0071): where it is drawn, the
/// surfaces it was judged on, the ink chosen for it and the contrast that
/// ink keeps there. Every contrast judgement of a mark's colour goes
/// through `judge`, which makes one of these; the readability agreement
/// test reads them (`reportsMarks`) and compares them with what is drawn.
struct LampSlideMark: CustomStringConvertible {
    enum Kind: String {
        case words, accent, highlight, rule, credit
        /// A chart's secondary text, at a share of its ink where that reads
        /// (record 0094).
        case quiet
    }

    var kind: Kind
    /// The frame it is in; nil on a slide its layout draws, and for the
    /// credit of the picture behind.
    var frame: String?
    var blockID: String?
    /// On the page, in points from its top left: where its ground is read.
    var rect: CGRect
    /// Every surface it is judged on; it must read on all of them.
    var surfaces: [LampSlideSurface]
    /// Judged over the greys a moving picture may show, as well as the
    /// still drawn (record 0072).
    var moving: Bool
    var isShown: Bool
    var ink: String
    /// The contrast `ink` keeps on each of `surfaces`, in their order.
    var contrasts: [Double]
    /// The least of them.
    var contrast: Double
    var target: Double

    /// Short of its target even in the best colour there was.
    var isShort: Bool { contrast < target }

    var key: String { "\(kind.rawValue) \(frame ?? "-")/\(blockID ?? "-")" }
    var description: String { key }
}

extension LampPresentationSlideCanvas {
    /// The one judgement of a mark's colour (record 0071): of `candidates`,
    /// the first that reaches `target` on every one of `surfaces`, else the
    /// one that comes nearest; and the contrast it keeps there. What it was
    /// judged on is kept with it, so what is drawn can be checked against
    /// it.
    func judge(
        _ kind: LampSlideMark.Kind,
        frame: String?,
        blockID: String?,
        rect: CGRect,
        on surfaces: [LampSlideSurface],
        candidates: [String],
        target: Double,
        isShown: Bool,
        picture: LampPresentationBackdrop?
    ) -> LampSlideMark {
        let tones = movingTones
        func contrasts(_ hex: String) -> [Double] {
            surfaces.map { surface -> Double in
                if let ground = surface.ground {
                    guard let ink = LampPresentationColor(hex: hex), let under = LampPresentationColor(hex: ground) else {
                        return 0
                    }
                    return LampPresentationColor.contrast(ink, under)
                }
                guard let picture, let scrim = surface.scrim else { return 0 }
                return picture.contrast(
                    of: hex, in: surface.regions, scrim: scrim, opacity: surface.opacity,
                    below: surface.below.map { ($0.color, $0.opacity) }, tones: tones
                )
            }
        }
        var seen = Set<String>()
        let judged = candidates.filter { seen.insert($0.uppercased()).inserted }.map { hex -> (String, [Double]) in
            (hex, contrasts(hex))
        }
        func least(_ each: [Double]) -> Double { each.min() ?? .infinity }
        let chosen = judged.first { least($0.1) >= target } ?? judged.max { least($0.1) < least($1.1) }
            ?? (candidates.first ?? "#000000", [0])
        return LampSlideMark(
            kind: kind, frame: frame, blockID: blockID, rect: rect, surfaces: surfaces, moving: tones != nil,
            isShown: isShown, ink: chosen.0, contrasts: chosen.1, contrast: least(chosen.1), target: target
        )
    }

    /// Each block's words, and the accent and highlights on them, judged
    /// over `surfaces(i)` in the colours `treatment` chose: the words as its
    /// checks assumed them, a block at a time (`judgedOpacities`), in the
    /// accent where the slide drew them so (`accented`). A chart a frame
    /// holds, `chart`, is its ink and its accent, its heading drawn without
    /// emphasis (record 0094).
    func wordMarks(
        _ treatment: LampPresentationBackdrop.Treatment,
        parts: [(rect: CGRect, isShown: Bool, blockID: String?)],
        frame: String?,
        accented: (String?) -> Bool,
        credit: (String?) -> Bool,
        chart: String? = nil,
        surfaces: (Int) -> [LampSlideSurface],
        picture: LampPresentationBackdrop?
    ) -> [LampSlideMark] {
        parts.enumerated().flatMap { index, part -> [LampSlideMark] in
            let block = slide.blocks.first { $0.id == part.blockID }
            let accented = accented(part.blockID)
            let kind: LampSlideMark.Kind = credit(part.blockID) ? .credit : accented ? .accent : .words
            func mark(_ kind: LampSlideMark.Kind, _ ink: String) -> LampSlideMark {
                judge(
                    kind, frame: frame, blockID: part.blockID, rect: part.rect, on: surfaces(index), candidates: [ink],
                    target: kind == .words || kind == .credit
                        ? LampPresentationBackdrop.targetContrast : LampPresentationBackdrop.accentContrast,
                    isShown: part.isShown, picture: picture
                )
            }
            if let chart, part.blockID == chart {
                return [mark(.words, treatment.text), mark(.accent, treatment.accent)]
            }
            var marks = [mark(kind, accented ? treatment.accent : treatment.text)]
            var seen = Set<String>()
            for run in block?.drawnRuns(on: slide.layout).compactMap(\.mark) ?? [] {
                let (kind, ink): (LampSlideMark.Kind, String) = switch run {
                case .accent: (.accent, treatment.accent)
                case .highlight(let name): (.highlight, treatment.highlights[name] ?? treatment.accent)
                }
                if seen.insert("\(kind.rawValue)\(ink)").inserted { marks.append(mark(kind, ink)) }
            }
            return marks
        }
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

#endif
