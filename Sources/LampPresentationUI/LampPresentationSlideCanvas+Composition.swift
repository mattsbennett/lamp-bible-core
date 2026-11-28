import Foundation
import LampCore
import SwiftUI

/// A composed slide: each frame where its author put it, holding the blocks
/// that name it (`LampPresentationComposition`, record 0057).
///
/// Kept apart from the layouts and type-erased, as they are: one more nest
/// of views in the layouts' switch took the compiler past its limit on
/// opaque types.
extension LampPresentationSlideCanvas {
    /// Every frame on the slide's design grid, and the credit of a picture
    /// behind the slide at its foot, as a layout sets it.
    func composedPage(_ composed: LampPresentationComposedPlan, unit: CGFloat) -> AnyView {
        let width = (style.aspectRatio == .widescreen ? 1_600 : 1_200) * unit
        let height = 900 * unit
        var canvas = self
        canvas.exactType = true
        return canvas.composedFrames(composed, unit: unit, width: width, height: height)
    }

    private func composedFrames(
        _ composed: LampPresentationComposedPlan, unit: CGFloat, width: CGFloat, height: CGFloat
    ) -> AnyView {
        AnyView(
            ZStack(alignment: .topLeading) {
                ForEach(composed.frames) { placed in
                    if let x = placed.frame.x, let y = placed.frame.y,
                       let frameWidth = placed.frame.width, let frameHeight = placed.frame.height {
                        framed(placed, unit: unit, across: frameWidth * width / unit)
                            .frame(
                                width: frameWidth * width,
                                height: frameHeight * height,
                                alignment: Self.alignment(of: placed.frame)
                            )
                            // Words that don't fit even at the smallest
                            // size are cut at the frame's edge rather than
                            // run into the next frame; `reportsFrames` says
                            // so.
                            .clipped()
                            // Inside the frame, the reading direction around
                            // the slide: leading is its leading, and a
                            // list's markers stand on that side.
                            .environment(\.layoutDirection, layoutDirection)
                            .transformAnchorPreference(key: LampSlideTextBounds.self, value: .bounds) { bounds, frame in
                                for index in bounds.indices where bounds[index].clip == nil {
                                    bounds[index].clip = frame
                                }
                            }
                            .background(alignment: .topLeading) {
                                if reportsFrames != nil {
                                    fit(of: placed, unit: unit, width: frameWidth * width, height: frameHeight * height)
                                }
                            }
                            // Placed by padding, not an offset, so the words'
                            // bounds, which the picture is read under, are
                            // where they are drawn.
                            .padding(.leading, x * width)
                            .padding(.top, y * height)
                    }
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            // A frame's x is from the slide's left, whatever the reading
            // direction around it, so it stays over the picture it was
            // placed against; within it, the words keep that direction.
            .environment(\.layoutDirection, .leftToRight)
            .overlayPreferenceValue(LampFrameFitProbes.self) { probes in
                let _ = reportsFrames?(Self.fits(from: probes, in: composed, across: width / unit, theme: style.theme))
                Color.clear
            }
            .overlay(alignment: .bottomTrailing) {
                if let credit = composed.credit {
                    slideBlockText(credit, size: 18 * unit, weight: .regular, alignment: .trailing)
                        .frame(maxWidth: 1_000 * unit, alignment: .trailing)
                        .padding(.trailing, 40 * unit)
                        .padding(.bottom, 26 * unit)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
    }

    /// One frame's blocks at the largest of its sizes that fits it, every
    /// block at that one step so the frame reads as one passage. Where none
    /// fits, the smallest is drawn and cut at the frame (`fit(of:)`).
    private func framed(_ placed: LampPresentationComposedPlan.Placed, unit: CGFloat, across: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(Self.sizes(for: placed, across: across, theme: style.theme), id: \.self) { size in
                framedBlocks(placed, size: CGFloat(size), unit: unit)
            }
        }
    }

    /// The frame's blocks at one size, at their natural height.
    private func framedBlocks(_ placed: LampPresentationComposedPlan.Placed, size: CGFloat, unit: CGFloat) -> some View {
        let align = placed.frame.drawnAlign
        return VStack(alignment: Self.horizontal(of: align), spacing: 0) {
            ForEach(Array(placed.blocks.enumerated()), id: \.element.id) { index, block in
                framedBlock(block, size: size, unit: unit, align: align)
                    .padding(
                        .top,
                        index == 0 ? 0 : Self.gap(before: block, after: placed.blocks[index - 1], size: size) * unit
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: Self.horizontal(of: align), vertical: .center))
        // Measured at its natural height, so `ViewThatFits` can tell which
        // size fits instead of being handed a crushed one.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The frame's words at each of its sizes, laid out unseen, to tell
    /// which the frame draws and whether even the smallest runs past it, as
    /// `ViewThatFits` chooses. Their places are kept out of what the picture
    /// is read under, since nothing is drawn there.
    private func fit(
        of placed: LampPresentationComposedPlan.Placed,
        unit: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.sizes(for: placed, across: width / unit, theme: style.theme), id: \.self) { size in
                framedBlocks(placed, size: CGFloat(size), unit: unit)
                    .frame(width: width, alignment: .topLeading)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: LampFrameFitProbes.self,
                                // Judged as `ViewThatFits` judges it, with no
                                // slack, so what is said is what is drawn.
                                value: [.init(name: placed.id, size: size, fits: proxy.size.height <= height)]
                            )
                        }
                    }
            }
        }
        .hidden()
        .transformPreference(LampSlideTextBounds.self) { $0.removeAll() }
    }

    /// The sizes a frame may set its words at, largest first: those at
    /// which its widest word, and a list's marker, fit across it, which
    /// `ViewThatFits` judging height alone can't see; and the smallest
    /// always, so the frame draws something.
    static func sizes(
        for placed: LampPresentationComposedPlan.Placed, across: CGFloat, theme: LampPresentationTheme
    ) -> [Double] {
        let all = placed.frame.steppedSizes
        let fitting = all.filter { widestWord(of: placed, at: $0, theme: theme) <= Double(across) }
        return fitting.isEmpty ? Array(all.suffix(1)) : fitting
    }

    /// How wide, in design units, the frame's widest unbroken word is drawn
    /// with its prose at `size`, a list's marker before it: each word
    /// measured in the face it is set in, bold where a title is or emphasis
    /// may make it (`LampFrameWordWidths`).
    static func widestWord(
        of placed: LampPresentationComposedPlan.Placed, at size: Double, theme: LampPresentationTheme
    ) -> Double {
        placed.blocks.map { block in
            let role = Double(roleSize(of: block.kind, at: CGFloat(size)))
            let heading = block.kind == .title || block.kind == .subtitle
            let face = heading && theme.headingTypeface?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? theme.headingTypeface : theme.typeface
            let items = block.listItemRuns
            // A list: each row's marker before that row's words, the marker
            // at least the room the canvas keeps for it (`listRows`) and as
            // wide as its own number.
            if block.kind == .body, let style = block.listStyle, !items.isEmpty {
                return items.enumerated().map { index, row in
                    let number = style == .ordered ? "\(index + 1)." : "•"
                    let measured = LampFrameWordWidths.widest(of: [.init(text: number, mark: nil)], family: face, bold: false)
                    let marker = max(style == .ordered ? 1.05 : 0.55, measured) + 0.28
                    return role * (marker + LampFrameWordWidths.widest(of: row, family: face, bold: false))
                }.max() ?? 0
            }
            // The runs the frame draws: with the quotation marks and
            // ellipses Lamp adds, and bold only where they are.
            let runs = block.drawnRuns(on: placed.layout)
            return role * LampFrameWordWidths.widest(of: runs, family: face, bold: block.kind == .title)
        }.max() ?? 0
    }

    /// A block's type size at the frame's prose `size`: a title larger, a
    /// citation following it as everywhere else, a caption smaller.
    static func roleSize(of kind: LampPresentationBlockKind, at size: CGFloat) -> CGFloat {
        switch kind {
        case .title: size * LampPresentationComposition.headingScale
        case .citation: citationSize(beside: size)
        case .caption: max(size * 0.6, 14)
        default: size
        }
    }

    /// Each drawn frame's fit, from what was measured of its sizes: the
    /// largest that fits, or the smallest, which then overflows, as it does
    /// where a word is wider than the frame even at the smallest.
    static func fits(
        from probes: [LampFrameFitProbes.Probe], in composed: LampPresentationComposedPlan, across slideWidth: CGFloat,
        theme: LampPresentationTheme
    ) -> [LampPresentationFrameFit] {
        composed.frames.compactMap { placed in
            // A frame with no words has nothing to fit.
            guard !placed.blocks.isEmpty else { return nil }
            let measured = probes.filter { $0.name == placed.id }
            guard !measured.isEmpty else { return nil }
            let across = Double(slideWidth) * (placed.frame.width ?? 0)
            if let fitting = measured.filter(\.fits).map(\.size).max(),
               widestWord(of: placed, at: fitting, theme: theme) <= across {
                return .init(name: placed.id, size: fitting, overflows: false)
            }
            return .init(name: placed.id, size: measured.map(\.size).min() ?? 0, overflows: true)
        }
    }

    /// One block at its role's size beside the frame's prose `size`: a title
    /// larger, a citation following it as everywhere else, a caption
    /// smaller; a subtitle and a citation in the accent.
    private func framedBlock(
        _ block: LampPresentationBlock,
        size: CGFloat,
        unit: CGFloat,
        align: LampPresentationFrame.Align
    ) -> some View {
        let role: (weight: Font.Weight, accented: Bool) = switch block.kind {
        case .title: (.bold, false)
        case .subtitle: (.regular, true)
        case .citation: (.medium, true)
        default: (.regular, false)
        }
        return slideBlockText(
            block,
            size: Self.roleSize(of: block.kind, at: size) * unit,
            weight: role.weight,
            alignment: Self.text(of: align),
            color: role.accented ? accent : nil,
            stepsDown: false
        )
    }

    /// The room above `block`, under `previous`, in design units at `size`:
    /// a citation held close to its passage, more under a heading, and a
    /// clear gap between passages.
    static func gap(
        before block: LampPresentationBlock,
        after previous: LampPresentationBlock,
        size: CGFloat
    ) -> CGFloat {
        if block.kind == .citation { return 0.3 * size }
        if previous.kind == .title || previous.kind == .subtitle { return 0.45 * size }
        return 0.6 * size
    }

    static func alignment(of frame: LampPresentationFrame) -> Alignment {
        let vertical: VerticalAlignment = switch frame.drawnAnchor {
        case .top: .top
        case .middle: .center
        case .bottom: .bottom
        }
        return Alignment(horizontal: horizontal(of: frame.drawnAlign), vertical: vertical)
    }

    static func horizontal(of align: LampPresentationFrame.Align) -> HorizontalAlignment {
        switch align {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    static func text(of align: LampPresentationFrame.Align) -> TextAlignment {
        switch align {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

/// How a composed slide's frame fitted its words: the size, in design
/// units, its prose was set at, and whether even the smallest ran past it
/// and was cut (record 0057).
public struct LampPresentationFrameFit: Equatable, Sendable {
    public var name: String
    public var size: Double
    public var overflows: Bool

    public init(name: String, size: Double, overflows: Bool) {
        self.name = name
        self.size = size
        self.overflows = overflows
    }
}

/// Each size of each frame laid out unseen, and whether it fitted.
struct LampFrameFitProbes: PreferenceKey {
    struct Probe: Equatable {
        var name: String
        var size: Double
        var fits: Bool
    }

    static var defaultValue: [Probe] { [] }

    static func reduce(value: inout [Probe], nextValue: () -> [Probe]) {
        value.append(contentsOf: nextValue())
    }
}

/// The width of a passage's widest unbroken run of letters, per point of
/// type, in a face: measured once with CoreText
/// (`LampPresentationTextMeasure`) and kept, since a frame asks of every size
/// it might set its words at. A run breaks at a space and around each
/// Chinese or Japanese character, where a line may break, and a letter is
/// bold where its run is marked or `bold` says.
enum LampFrameWordWidths {
    /// Where a line may break after the letter: a hyphen, a dash, a slash.
    static let breaksAfter: Set<Character> = ["-", "\u{2010}", "\u{2013}", "\u{2014}", "/"]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var widths: [String: Double] = [:]

    static func widest(of runs: [LampPresentationTextRun], family: String?, bold: Bool) -> Double {
        let key = "\(family ?? "")\u{1}\(bold)\u{1}"
            + runs.map { "\($0.mark == nil ? 0 : 1)\($0.text)" }.joined(separator: "\u{2}")
        lock.lock()
        if let known = widths[key] {
            lock.unlock()
            return known
        }
        lock.unlock()
        // Each word as the letters it is drawn in, each with its weight.
        var words: [[LampPresentationTextRun]] = []
        var current: [LampPresentationTextRun] = []
        func end() {
            if !current.isEmpty { words.append(current) }
            current = []
        }
        for run in runs {
            for character in run.text {
                if character.isWhitespace || character.isNewline {
                    end()
                } else if Self.breaksAfter.contains(character) {
                    // A line may break after a hyphen or a dash, so the
                    // word ends with it.
                    if let last = current.last, last.mark == run.mark {
                        current[current.count - 1].text.append(character)
                    } else {
                        current.append(.init(text: String(character), mark: run.mark))
                    }
                    end()
                } else if character.unicodeScalars.contains(where: LampPresentationTextMeasure.breaksAround) {
                    end()
                    words.append([.init(text: String(character), mark: run.mark)])
                } else if let last = current.last, last.mark == run.mark {
                    current[current.count - 1].text.append(character)
                } else {
                    current.append(.init(text: String(character), mark: run.mark))
                }
            }
        }
        end()
        let reference: CGFloat = 100
        let widest = words
            .map { word in
                Double(LampPresentationTextMeasure.size(word, family: family, size: reference, bold: bold, floor: 0).width)
                    / Double(reference)
            }
            .max() ?? 0
        lock.lock()
        if widths.count > 4_096 { widths.removeAll() }
        widths[key] = widest
        lock.unlock()
        return widest
    }
}
