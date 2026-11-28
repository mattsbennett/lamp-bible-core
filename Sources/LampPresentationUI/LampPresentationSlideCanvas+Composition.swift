import LampCore
import SwiftUI

/// A composed slide: each frame where its author put it, holding the blocks
/// that name it (`LampPresentationComposition`, record 0054).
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
                        framed(placed, unit: unit)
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
                let _ = reportsFrames?(Self.fits(from: probes, in: composed))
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
    private func framed(_ placed: LampPresentationComposedPlan.Placed, unit: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(placed.frame.steppedSizes, id: \.self) { size in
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
            ForEach(placed.frame.steppedSizes, id: \.self) { size in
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

    /// Each drawn frame's fit, from what was measured of its sizes: the
    /// largest that fits, or the smallest, which then overflows.
    static func fits(
        from probes: [LampFrameFitProbes.Probe], in composed: LampPresentationComposedPlan
    ) -> [LampPresentationFrameFit] {
        composed.frames.compactMap { placed in
            // A frame with no words has nothing to fit.
            guard !placed.blocks.isEmpty else { return nil }
            let measured = probes.filter { $0.name == placed.id }
            guard !measured.isEmpty else { return nil }
            if let fitting = measured.filter(\.fits).map(\.size).max() {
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
        let role: (size: CGFloat, weight: Font.Weight, accented: Bool) = switch block.kind {
        case .title: (size * LampPresentationComposition.headingScale, .bold, false)
        case .subtitle: (size, .regular, true)
        case .citation: (Self.citationSize(beside: size), .medium, true)
        case .caption: (max(size * 0.6, 14), .regular, false)
        default: (size, .regular, false)
        }
        return slideBlockText(
            block,
            size: role.size * unit,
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
/// and was cut (record 0054).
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
