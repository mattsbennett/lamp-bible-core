#if canImport(SwiftUI)
import Foundation
import LampCore
import SwiftUI

/// A composed slide: each frame where its author put it, holding the blocks
/// that name it (`LampPresentationComposition`, record 0058).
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
        // Frames sized together (record 0142): each member's sizes are laid
        // out unseen, the other frames' probes beside them where a report is
        // asked, and every frame drawn over them, in the composition's order,
        // the members at the one step their group takes. A slide with no
        // group draws as it always has.
        let groups = composed.sizeGroups
        let grouped = Set(groups.joined())
        return AnyView(
            ZStack(alignment: .topLeading) {
                ForEach(composed.frames) { placed in
                    if grouped.isEmpty {
                        placedFrame(placed, unit: unit, width: width, height: height, probes: reportsFrames != nil ? .report : nil) { across in
                            // In the frame's own colours (record 0071).
                            inked(frame: placed.id).holding(placed, unit: unit, across: across)
                        }
                    } else if grouped.contains(placed.id) || reportsFrames != nil {
                        placedFrame(
                            placed, unit: unit, width: width, height: height,
                            probes: grouped.contains(placed.id) ? .group : .report
                        ) { _ in
                            Color.clear
                        }
                    }
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .overlayPreferenceValue(LampGroupFitProbes.self) { probes in
                if !grouped.isEmpty {
                    let sizes = Self.groupSizes(from: probes, in: composed, across: width / unit, theme: style.theme, unit: unit)
                    // One stack, so a frame lying over another is drawn
                    // over it as it is without the group (Codex, round 1).
                    ZStack(alignment: .topLeading) {
                        ForEach(composed.frames) { placed in
                            placedFrame(placed, unit: unit, width: width, height: height, probes: nil) { across in
                                if grouped.contains(placed.id) {
                                    inked(frame: placed.id).member(placed, at: sizes[placed.id]?.size, unit: unit, across: across)
                                } else {
                                    inked(frame: placed.id).holding(placed, unit: unit, across: across)
                                }
                            }
                        }
                    }
                    .frame(width: width, height: height, alignment: .topLeading)
                }
            }
            // A frame's x is from the slide's left, whatever the reading
            // direction around it, so it stays over the picture it was
            // placed against; within it, the words keep that direction.
            .environment(\.layoutDirection, .leftToRight)
            .overlayPreferenceValue(LampFrameFitProbes.self) { probes in
                let _ = reportsFrames?(Self.fits(from: probes, in: composed, across: width / unit, theme: style.theme, unit: unit))
                Color.clear
            }
            .overlay(alignment: .bottomTrailing) {
                if let credit = composed.credit {
                    inked(frame: nil).slideBlockText(credit, size: 18 * unit, weight: .regular, alignment: .trailing)
                        .frame(maxWidth: 1_000 * unit, alignment: .trailing)
                        .padding(.trailing, 40 * unit)
                        .padding(.bottom, 26 * unit)
                        .modifier(LampHiddenWhenProbing(hidden: hidesWords))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
    }

    /// Which probes a frame lays of its sizes: for the fit's report, or for
    /// its size group, which reports with them where a report is asked.
    private enum FrameProbes {
        case report
        case group
    }

    /// One frame where its author placed it, holding `content`, which is
    /// given the room across inside its padding, in design units.
    @ViewBuilder
    private func placedFrame<Content: View>(
        _ placed: LampPresentationComposedPlan.Placed, unit: CGFloat, width: CGFloat, height: CGFloat,
        probes: FrameProbes?, @ViewBuilder content: (CGFloat) -> Content
    ) -> some View {
        if let x = placed.frame.x, let y = placed.frame.y,
           let frameWidth = placed.frame.width, let frameHeight = placed.frame.height {
            // A shade's or a plate's padding lies inside the
            // frame, so the backing stays within it (record 0071).
            let inset = CGFloat(placed.frame.wordsInset(onGrid: Double(width / unit))) * unit
            let inner = (
                width: max(frameWidth * width - 2 * inset, unit),
                height: max(frameHeight * height - 2 * inset, unit)
            )
            content(inner.width / unit)
                .frame(
                    width: inner.width,
                    height: inner.height,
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
                        bounds[index].frame = placed.id
                    }
                }
                .background(alignment: .topLeading) {
                    if let probes {
                        fit(of: placed, unit: unit, width: inner.width, height: inner.height, grouped: probes == .group)
                    }
                }
                .padding(inset)
                // Placed by padding, not an offset, so the words'
                // bounds, which the picture is read under, are
                // where they are drawn.
                .padding(.leading, x * width)
                .padding(.top, y * height)
        }
    }

    /// A frame sized with others (record 0142): its words at the size its
    /// group's step gives it, or, where it doesn't speak for the group
    /// (even its smallest runs past it), alone, as any frame is.
    private func member(
        _ placed: LampPresentationComposedPlan.Placed, at size: Double?, unit: CGFloat, across: CGFloat
    ) -> some View {
        Group {
            if let size {
                framedBlocks(placed, size: CGFloat(size), unit: unit)
            } else {
                framed(placed, unit: unit, across: across)
            }
        }
        .modifier(LampHiddenWhenProbing(hidden: hidesWords))
    }

    /// One frame's words, and the picture it holds above them where it
    /// holds one (record 0080): the picture shown whole in the room its
    /// caption leaves, the caption directly under it, the two placed
    /// together by the frame's align and anchor. The caption is fitted
    /// first, as a frame's words are, at the height the probe measures it
    /// at, so what is said of its fit is what is drawn; the picture then
    /// takes its own fitted size, not the rest of the frame. Probing, only
    /// the words are hidden, so the picture's pixels are read back.
    ///
    /// A chart is ink, not surface (record 0094): it says where it stands
    /// as words do, one bound its whole rect, so its frame's look judges
    /// its colours over what lies under it, and it is hidden with the
    /// words when probing, so the agreement test reads that surface back.
    /// Its room comes first (`LampHeldChartLayout`): its caption is offered
    /// what a layout's room for a chart leaves, and the chart takes the
    /// rest, cut there, its bound that room.
    @ViewBuilder
    private func holding(_ placed: LampPresentationComposedPlan.Placed, unit: CGFloat, across: CGFloat) -> some View {
        if let picture = placed.picture, picture.kind == .chart {
            LampHeldChartLayout(unit: unit) {
                heldPicture(unit: unit)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    .transformAnchorPreference(key: LampSlideTextBounds.self, value: .bounds) { bounds, anchor in
                        bounds.append(LampSlideTextBound(anchor: anchor, isShown: true, blockID: picture.id))
                    }
                    // The room it is drawn in, read back for the fit's report.
                    .background {
                        if reportsFrames != nil {
                            GeometryReader { proxy in
                                Color.clear.preference(key: LampFrameFitProbes.self, value: [.init(
                                    name: placed.id, size: 0, fits: true,
                                    height: Double(proxy.size.height / max(unit, 0.000_1)), chartRoom: true
                                )])
                            }
                        }
                    }
                    .modifier(LampHiddenWhenProbing(hidden: hidesWords))
                if !placed.blocks.isEmpty {
                    framed(placed, unit: unit, across: across)
                        .modifier(LampHiddenWhenProbing(hidden: hidesWords))
                }
            }
        } else if placed.picture != nil {
            VStack(alignment: Self.horizontal(of: placed.frame.drawnAlign), spacing: 0) {
                heldPicture(unit: unit)
                if !placed.blocks.isEmpty {
                    framed(placed, unit: unit, across: across)
                        .modifier(LampHiddenWhenProbing(hidden: hidesWords))
                        .layoutPriority(1)
                }
            }
        } else {
            framed(placed, unit: unit, across: across)
                .modifier(LampHiddenWhenProbing(hidden: hidesWords))
        }
    }

    /// The room between a held picture and its caption, in design units:
    /// a layout's, or, where the frame has a rule, the rule's reach, so the
    /// rule and the ring it is judged over, beside or above the caption,
    /// never lie over the picture (record 0080).
    static func pictureGap(of frame: LampPresentationFrame) -> CGFloat {
        CGFloat(frame.rule?.reach ?? 16)
    }

    /// One frame's blocks at the largest of its sizes that fits it, every
    /// block at that one step so the frame reads as one passage. Where none
    /// fits, the smallest is drawn and cut at the frame (`fit(of:)`).
    private func framed(_ placed: LampPresentationComposedPlan.Placed, unit: CGFloat, across: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(Self.sizes(for: placed, across: across, theme: style.theme, unit: unit), id: \.self) { size in
                framedBlocks(placed, size: CGFloat(size), unit: unit)
            }
        }
    }

    /// The frame's blocks at one size, at their natural height.
    private func framedBlocks(_ placed: LampPresentationComposedPlan.Placed, size: CGFloat, unit: CGFloat) -> some View {
        let align = placed.frame.drawnAlign
        let type = Self.type(of: placed, theme: style.theme)
        return VStack(alignment: Self.horizontal(of: align), spacing: 0) {
            ForEach(Array(placed.blocks.enumerated()), id: \.element.id) { index, block in
                framedBlock(block, size: size, unit: unit, align: align, type: type, isWord: placed.isWord(block))
                    .padding(
                        .top,
                        index == 0 ? 0 : Self.gap(before: block, after: placed.blocks[index - 1], size: size) * unit
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: Self.horizontal(of: align), vertical: .center))
        // Under a picture the frame holds, the caption stands off it; the
        // room is part of what is fitted, here and in the probe alike.
        .padding(.top, placed.picture == nil ? 0 : Self.pictureGap(of: placed.frame) * unit)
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
        height: CGFloat,
        grouped: Bool = false
    ) -> some View {
        // Beside a held chart, the caption is offered what the chart's room
        // leaves, as `LampHeldChartLayout` offers it.
        let room = placed.picture?.kind == .chart ? LampHeldChartLayout.captionBudget(inner: height, unit: unit) : height
        return ZStack(alignment: .topLeading) {
            ForEach(Self.sizes(for: placed, across: width / unit, theme: style.theme, unit: unit), id: \.self) { size in
                framedBlocks(placed, size: CGFloat(size), unit: unit)
                    .frame(width: width, alignment: .topLeading)
                    .background {
                        GeometryReader { proxy in
                            // Judged as `ViewThatFits` judges it, with no
                            // slack, so what is said is what is drawn.
                            let probe = LampFrameFitProbes.Probe(
                                name: placed.id, size: size, fits: proxy.size.height <= room,
                                height: Double(proxy.size.height / max(unit, 0.000_1)),
                                pastFrame: proxy.size.height > height
                            )
                            // A group's member's probes choose its group's
                            // step, and are its report too (record 0142).
                            Color.clear
                                .preference(key: LampFrameFitProbes.self, value: reportsFrames != nil ? [probe] : [])
                                .preference(key: LampGroupFitProbes.self, value: grouped ? [probe] : [])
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
        for placed: LampPresentationComposedPlan.Placed, across: CGFloat, theme: LampPresentationTheme,
        unit: CGFloat = 1
    ) -> [Double] {
        let all = placed.frame.steppedSizes
        let words = FrameWords(placed, theme: theme)
        // Words narrow as their size does, so the sizes that fit are those
        // from the first that does down: measured until it is found, which
        // is most often the first, rather than every size each time.
        guard let first = all.firstIndex(where: { words.widest(at: $0, unit: unit) <= Double(across) }) else {
            return Array(all.suffix(1))
        }
        return Array(all[first...])
    }

    /// How wide, in design units, the frame's widest unbroken run of
    /// letters is drawn with its prose at `size` on a slide drawn `unit`
    /// points a design unit, a list's marker before it.
    static func widestWord(
        of placed: LampPresentationComposedPlan.Placed, at size: Double, theme: LampPresentationTheme,
        unit: CGFloat = 1
    ) -> Double {
        FrameWords(placed, theme: theme).widest(at: size, unit: unit)
    }

    /// The type a frame sets its words in: the theme's, the slide's own
    /// laid over it there, then the frame's (record 0066).
    static func type(of placed: LampPresentationComposedPlan.Placed, theme: LampPresentationTheme) -> LampPresentationResolvedType {
        LampPresentationResolvedType(theme.type, placed.frame.type)
    }

    /// A frame's words made ready once for the width check, which asks of
    /// every size it might set them at: each block's runs as the frame draws
    /// them, with the quotation marks and ellipses Lamp adds, in the weight,
    /// case and spacing of its role's type and emphasis where it is, a
    /// list's rows each with its own marker, and the face.
    struct FrameWords {
        struct Row {
            var marker: (text: String, least: Double)?
            var runs: [LampPresentationTextRun]
        }

        struct Block {
            var kind: LampPresentationBlockKind
            var face: String?
            var setting: LampTypeSetting
            var rows: [Row]
        }

        var blocks: [Block]
        /// The frame's title size over its prose.
        var scale: Double

        init(_ placed: LampPresentationComposedPlan.Placed, theme: LampPresentationTheme) {
            let type = LampPresentationSlideCanvas.type(of: placed, theme: theme)
            scale = type.scale
            blocks = placed.blocks.map { block in
                let setting = LampTypeSetting(
                    block, weight: LampPresentationSlideCanvas.framedWeight(of: block.kind),
                    as: placed.isWord(block) ? .exempt : .kind, in: type
                )
                let heading = block.kind == .title || block.kind == .subtitle
                let face = heading && theme.headingTypeface?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? theme.headingTypeface : theme.typeface
                if block.kind == .body, let style = block.listStyle {
                    let items = block.listItemRuns
                    if !items.isEmpty {
                        return Block(kind: block.kind, face: face, setting: setting, rows: items.enumerated().map { index, row in
                            // At least the room the canvas keeps for a marker
                            // (`listRows`), and as wide as its own number.
                            Row(
                                marker: (style == .ordered ? "\(index + 1)." : "•", style == .ordered ? 1.05 : 0.55),
                                runs: row
                            )
                        })
                    }
                }
                // Each in its own weight, a citation's medium included, and in
                // the case it is shown in.
                let runs = block.drawnRuns(on: placed.layout).map {
                    LampPresentationTextRun(text: setting.textCase.shown($0.text), mark: $0.mark)
                }
                return Block(kind: block.kind, face: face, setting: setting, rows: [Row(marker: nil, runs: runs)])
            }
        }

        /// The widest, in design units, at prose `size`, measured at the
        /// points it is drawn at, since a face's widths don't scale evenly
        /// with its size.
        func widest(at size: Double, unit: CGFloat) -> Double {
            let unit = max(unit, 0.000_1)
            return blocks.map { block in
                let points = LampPresentationSlideCanvas.roleSize(of: block.kind, at: CGFloat(size), scale: scale) * unit
                return block.rows.map { row in
                    var marker: CGFloat = 0
                    if let (text, least) = row.marker {
                        // The marker in the list's weight, as it is drawn.
                        var plain = block.setting
                        plain.tracking = 0
                        plain.textCase = .none
                        let measured = LampFrameWordWidths.widest(
                            of: [.init(text: text, mark: nil)], family: block.face, setting: plain, size: points
                        )
                        marker = max(points * least, measured) + points * 0.28
                    }
                    let words = LampFrameWordWidths.widest(of: row.runs, family: block.face, setting: block.setting, size: points)
                    return Double((marker + words) / unit)
                }.max() ?? 0
            }.max() ?? 0
        }
    }

    /// A block's type size at the frame's prose `size`: a title larger, a
    /// citation following it as everywhere else, a caption smaller.
    static func roleSize(
        of kind: LampPresentationBlockKind, at size: CGFloat, scale: Double = LampPresentationComposition.headingScale
    ) -> CGFloat {
        switch kind {
        case .title: size * CGFloat(scale)
        case .citation: citationSize(beside: size)
        case .caption: max(size * 0.6, 14)
        default: size
        }
    }

    /// Each drawn frame's fit, from what was measured of its sizes: the
    /// largest that fits, or the smallest, which then overflows, as it does
    /// where a word is wider than the frame even at the smallest. Beside a
    /// held chart, the largest that fits the room the chart leaves its
    /// caption, overflowing only where it runs past the frame.
    static func fits(
        from probes: [LampFrameFitProbes.Probe], in composed: LampPresentationComposedPlan, across slideWidth: CGFloat,
        theme: LampPresentationTheme, unit: CGFloat = 1
    ) -> [LampPresentationFrameFit] {
        // A frame sized with others is said at its group's size, as it is
        // drawn (record 0142); one that doesn't speak for its group is said
        // alone.
        let grouped = groupSizes(from: probes, in: composed, across: slideWidth, theme: theme, unit: unit)
        return composed.frames.compactMap { placed in
            if let group = grouped[placed.id] {
                var fit = LampPresentationFrameFit(name: placed.id, size: group.size, overflows: !group.fits)
                fit.sizedBy = group.sizedBy
                return fit
            }
            let holdsChart = placed.picture?.kind == .chart
            // A frame with no words has nothing to fit, unless it holds a
            // chart, whose room is said.
            guard !placed.blocks.isEmpty || holdsChart else { return nil }
            let measured = probes.filter { $0.name == placed.id && !$0.chartRoom }
            let inset = placed.frame.wordsInset(onGrid: Double(slideWidth))
            let across = Double(slideWidth) * (placed.frame.width ?? 0) - 2 * inset
            guard holdsChart else {
                guard !measured.isEmpty else { return nil }
                if let fitting = measured.filter(\.fits).map(\.size).max(),
                   widestWord(of: placed, at: fitting, theme: theme, unit: unit) <= across {
                    return .init(name: placed.id, size: fitting, overflows: false)
                }
                return .init(name: placed.id, size: measured.map(\.size).min() ?? 0, overflows: true)
            }
            // A held chart's room, on the slide's grid as the validator
            // measures it (record 0094): the frame's own, whatever its
            // caption, then what the chart is drawn in.
            let least = LampPresentationFrame.leastChartSize
            let down = (placed.frame.height ?? 0) * 900 - 2 * inset
            let slack = LampPresentationFrame.chartRoomSlack
            let small = across + slack < least.width * Double(slideWidth) || down + slack < least.height * 900
            let read = probes.first { $0.name == placed.id && $0.chartRoom }?.height
            guard !placed.blocks.isEmpty else {
                var fit = LampPresentationFrameFit(
                    name: placed.id, size: placed.frame.drawnSize, overflows: false,
                    chartRoom: small ? .frameTooSmall : .enough
                )
                fit.chartHeight = read
                return fit
            }
            guard !measured.isEmpty else { return nil }
            let chosen: LampFrameFitProbes.Probe
            var wide = false
            if let fitting = measured.filter(\.fits).max(by: { $0.size < $1.size }),
               widestWord(of: placed, at: fitting.size, theme: theme, unit: unit) <= across {
                chosen = fitting
            } else {
                chosen = measured.min(by: { $0.size < $1.size }) ?? measured[0]
                wide = widestWord(of: placed, at: chosen.size, theme: theme, unit: unit) > across
            }
            // Read back from the room the chart is drawn in, else from the
            // caption's measured height.
            let drawn = read ?? max(down - chosen.height, 0)
            let room: LampPresentationFrameFit.ChartRoom = small
                ? .frameTooSmall : drawn + 0.5 < least.height * 900 ? .captionTakesIt : .enough
            var fit = LampPresentationFrameFit(
                name: placed.id, size: chosen.size, overflows: wide || chosen.pastFrame, chartRoom: room
            )
            fit.captionHeight = chosen.height
            fit.chartHeight = read
            return fit
        }
    }

    /// What a frame sized with others is drawn at (record 0142): its size,
    /// whether it fits there, and the frame whose words set the step.
    struct GroupSize: Equatable {
        var size: Double
        var fits: Bool
        var sizedBy: String
    }

    /// Each size group's frames at one step (record 0142), from what was
    /// measured of their sizes, by frame. Each frame needs the step of the
    /// largest of its sizes that fits it, height and widest word, as it
    /// would alone; the group takes the deepest any needs, each frame on
    /// its own ladder (`steppedSizes`), so frames of one size are set at
    /// one size and frames of different sizes keep their ratio, until one
    /// reaches the smallest. A frame whose words run past it even at its
    /// smallest doesn't speak: it is drawn and said alone, cut, and so
    /// can't drag the group to the floor. A group none speaks for is drawn
    /// alone, frame by frame, as it would be without the key.
    static func groupSizes(
        from probes: [LampFrameFitProbes.Probe], in composed: LampPresentationComposedPlan, across slideWidth: CGFloat,
        theme: LampPresentationTheme, unit: CGFloat = 1
    ) -> [String: GroupSize] {
        let groups = composed.sizeGroups
        guard !groups.isEmpty else { return [:] }
        let placedByID = Dictionary(composed.frames.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var sizes: [String: GroupSize] = [:]
        for group in groups {
            var needs: [(placed: LampPresentationComposedPlan.Placed, ladder: [Double], step: Int, fitting: Set<Double>)] = []
            for id in group {
                guard let placed = placedByID[id] else { continue }
                let inset = placed.frame.wordsInset(onGrid: Double(slideWidth))
                let across = Double(slideWidth) * (placed.frame.width ?? 0) - 2 * inset
                let ladder = placed.frame.steppedSizes
                // The sizes whose words fit its height; each probed was
                // first found to fit its widest word across (`sizes(for:)`),
                // but for the smallest, probed whether it does or not. So
                // the largest that fits is asked of its width alone, as
                // `fits(from:)` asks it of a frame alone, and the smaller,
                // whose words are narrower, aren't measured again (Codex,
                // round 2).
                let fitting = Set(probes.filter { $0.name == id && !$0.chartRoom && $0.fits }.map(\.size))
                guard let step = ladder.firstIndex(where: fitting.contains),
                      widestWord(of: placed, at: ladder[step], theme: theme, unit: unit) <= across else { continue }
                needs.append((placed, ladder, step, fitting))
            }
            guard let deepest = needs.map(\.step).max(),
                  let decider = needs.first(where: { $0.step == deepest })?.placed.id else { continue }
            for need in needs {
                let size = need.ladder[min(deepest, need.ladder.count - 1)]
                sizes[need.placed.id] = GroupSize(size: size, fits: need.fitting.contains(size), sizedBy: decider)
            }
        }
        return sizes
    }

    /// One block at its role's size beside the frame's prose `size`: a title
    /// larger, a citation following it as everywhere else, a caption
    /// smaller; a subtitle and a citation in the accent.
    private func framedBlock(
        _ block: LampPresentationBlock,
        size: CGFloat,
        unit: CGFloat,
        align: LampPresentationFrame.Align,
        type: LampPresentationResolvedType,
        isWord: Bool
    ) -> some View {
        let accented = block.kind == .subtitle || block.kind == .citation
        return slideBlockText(
            block,
            size: Self.roleSize(of: block.kind, at: size, scale: type.scale) * unit,
            weight: Self.framedWeight(of: block.kind),
            alignment: Self.text(of: align),
            color: accented ? accent : nil,
            stepsDown: false,
            // A word slide's word keeps its spelling and spacing (record
            // 0066), as `FrameWords` measures it.
            setAs: isWord ? .exempt : .kind,
            type: type
        )
    }

    /// The weight a frame sets a block in where its type gives none: a
    /// title bold, a citation medium, the rest regular.
    static func framedWeight(of kind: LampPresentationBlockKind) -> Font.Weight {
        switch kind {
        case .title: .bold
        case .citation: .medium
        default: .regular
        }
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

/// A frame holding a chart (record 0094): the chart above its caption, the
/// chart's room first. The caption is offered what the room a layout gives
/// a chart leaves of the frame (`captionBudget(inner:unit:)`), and takes the
/// largest of its sizes that fits that, else its smallest at its natural
/// height, cut only at the frame; the chart takes exactly what is left.
/// So a long caption shrinks before the chart does, where a picture's
/// caption, fitted first, leaves the picture what remains (record 0080):
/// a picture scales whole into any room, while a chart's type, set for a
/// layout's room, crowds and is cut in less.
struct LampHeldChartLayout: Layout {
    var unit: CGFloat

    /// The height a held chart's caption is offered in a frame `inner`
    /// points high inside its padding: what is left past the room a layout
    /// gives a chart (`LampPresentationFrame.leastChartSize`, 574 of the
    /// slide's 900 rows), or none.
    static func captionBudget(
        inner: CGFloat, unit: CGFloat, least: Double = LampPresentationFrame.leastChartSize.height * 900
    ) -> CGFloat {
        max(inner - CGFloat(least) * unit, 0)
    }

    /// The same, in design units, with the caption's height at each of its
    /// sizes, largest first: the room offered, the size taken, its height,
    /// and the chart's room, as the layout and the fit's report divide it.
    static func divided(
        inner: Double, least: Double = LampPresentationFrame.leastChartSize.height * 900,
        captions: [(size: Double, height: Double)]
    ) -> (budget: Double, size: Double?, caption: Double, chart: Double) {
        let budget = Double(captionBudget(inner: CGFloat(inner), unit: 1, least: least))
        let taken = captions.first { $0.height <= budget } ?? captions.last
        let caption = taken?.height ?? 0
        return (budget, taken?.size, caption, max(inner - caption, 0))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (caption, width, height, _) = measured(proposal, subviews)
        guard let height else {
            let chart = subviews.first?.sizeThatFits(.unspecified).height ?? 0
            return CGSize(width: width, height: chart + caption.height)
        }
        // Past the frame where even its caption is; cut there.
        return CGSize(width: width, height: max(height, caption.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (caption, width, height, budget) = measured(proposal, subviews)
        let chart = max((height ?? bounds.height) - caption.height, 0)
        subviews.first?.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading,
            proposal: ProposedViewSize(width: width, height: chart)
        )
        // Offered the budget again, so it takes the size it was measured at.
        if subviews.count > 1 {
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + chart), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: budget)
            )
        }
    }

    /// The caption as it is offered the budget, and the width and height
    /// the frame gives.
    private func measured(
        _ proposal: ProposedViewSize, _ subviews: Subviews
    ) -> (caption: CGSize, width: CGFloat, height: CGFloat?, budget: CGFloat?) {
        let width = proposal.width ?? subviews.first?.sizeThatFits(.unspecified).width ?? 0
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil }
        let budget = height.map { Self.captionBudget(inner: $0, unit: unit) }
        guard subviews.count > 1 else { return (.zero, width, height, budget) }
        return (subviews[1].sizeThatFits(ProposedViewSize(width: width, height: budget)), width, height, budget)
    }
}

/// The least room a held chart's caption takes in its frame (record 0094):
/// the room above it, the canvas's own `pictureGap`, and one line at the
/// smallest size a frame draws a caption at, measured as the canvas
/// measures words. So a frame that leaves the chart a layout's room past
/// that is one whose caption, at its shortest, doesn't crowd it; a longer
/// caption is caught by the fit report (`captionTakesIt`). Studio asks it
/// before offering a chart a frame, since it can't lay the slide out
/// (Codex, round 3 on the composition plan's item 8, step 4).
///
/// Asked on the main actor, where the canvas measures and draws: a first
/// `NSFont` set up off it while SwiftUI renders on it deadlocks, since
/// `+[NSFont initialize]` posts a defaults change SwiftUI's observer takes
/// its update lock for, and the render holding that lock waits on the font
/// class (a test run hung so, Studio's choices on the cooperative pool
/// beside an `ImageRenderer` test on the main thread).
@MainActor
public enum LampHeldChartCaption {
    /// The size, in design units, a frame's caption is drawn at with the
    /// frame's prose at its smallest: the caption's role size there.
    public static var smallestSize: Double {
        Double(LampPresentationSlideCanvas.roleSize(of: .caption, at: CGFloat(LampPresentationFrame.sizes.lowerBound)))
    }

    /// The least height, in design units, `caption` takes under the chart
    /// `placed` holds, drawn in `theme` (the slide's drawn theme): the room
    /// above it, and one line at `smallestSize` in the face, weight,
    /// emphasis, case and spacing the frame draws it in, measured with
    /// CoreText as the canvas measures a frame's words, and rounded up to a
    /// whole unit, so what SwiftUI adds to a line is inside it. One line
    /// whatever its breaks: they are measured as spaces (the caption is
    /// drawn with them), so a caption written over two lines asks the least
    /// a caption takes, as any other does (Codex, round 4 on item 8's step
    /// 4); more is the fit report's to say.
    public static func leastHeight(
        of caption: LampPresentationBlock, in placed: LampPresentationComposedPlan.Placed, theme: LampPresentationTheme
    ) -> Double {
        let type = LampPresentationSlideCanvas.type(of: placed, theme: theme)
        let setting = LampTypeSetting(
            caption, weight: LampPresentationSlideCanvas.framedWeight(of: caption.kind),
            as: placed.isWord(caption) ? .exempt : .kind, in: type
        )
        let runs = caption.drawnRuns(on: placed.layout).map {
            LampPresentationTextRun(
                text: setting.textCase.shown($0.text).components(separatedBy: .newlines).joined(separator: " "),
                mark: $0.mark
            )
        }
        let size = CGFloat(smallestSize)
        let line = LampPresentationTextMeasure.size(
            runs, family: theme.typeface, size: size, weight: setting.measuredWeight,
            emphasis: setting.measuredEmphasis, tracking: setting.tracking * size,
            smallCaps: setting.textCase == .smallCaps, floor: 0, rounded: true
        ).height
        return Double(LampPresentationSlideCanvas.pictureGap(of: placed.frame) + line)
    }

    /// Whether the frame `placed`, holding a chart with `caption` under it,
    /// leaves the chart the room a layout gives one (`leastChartSize`)
    /// down, inside its padding as drawn and past `leastHeight`, on the grid
    /// of a deck of `aspectRatio`. The frame's own size is
    /// `LampPresentationFrame.givesAChartItsRoom`'s question, asked first.
    public static func leavesTheChartItsRoom(
        _ placed: LampPresentationComposedPlan.Placed, caption: LampPresentationBlock,
        theme: LampPresentationTheme, aspectRatio: LampPresentationAspectRatio
    ) -> Bool {
        let inset = placed.frame.wordsInset(onGrid: LampPresentationFrame.gridWidth(of: aspectRatio))
        let inner = (placed.frame.height ?? 0) * 900 - 2 * inset
        return inner - leastHeight(of: caption, in: placed, theme: theme) + LampPresentationFrame.chartRoomSlack
            >= LampPresentationFrame.leastChartSize.height * 900
    }
}

/// How a composed slide's frame fitted its words: the size, in design
/// units, its prose was set at, and whether even the smallest ran past it
/// and was cut (record 0058).
public struct LampPresentationFrameFit: Equatable, Sendable {
    public var name: String
    public var size: Double
    public var overflows: Bool
    /// Where the frame holds a chart, whether it has the room a layout
    /// gives one (`LampPresentationFrame.leastChartSize`, on the slide's
    /// own grid), and if not, why (record 0094).
    public var chartRoom: ChartRoom

    /// A held chart's room in its frame.
    public enum ChartRoom: Equatable, Sendable {
        /// Enough, or no chart is held.
        case enough
        /// The frame, inside its padding, is narrower or lower than a
        /// layout's room, whatever its caption.
        case frameTooSmall
        /// The frame has the room, but its caption, even at its smallest,
        /// leaves the chart less.
        case captionTakesIt
    }

    /// Beside a held chart, the caption's height at `size`, the room above
    /// it included, as measured; and the room the chart is drawn in, in
    /// design units, read back. What is said is what is drawn.
    var captionHeight: Double?
    var chartHeight: Double?

    /// Where the frame is sized with others (record 0142), the frame whose
    /// words set their step: the one that needed it deepest, the first
    /// listed of those that did. Every frame its group set is said with
    /// the same name, which is its own where it set the step. Nil for a
    /// frame sized alone, or one that runs past its frame even at its
    /// smallest and so doesn't speak for its group.
    public var sizedBy: String?

    public init(name: String, size: Double, overflows: Bool, chartRoom: ChartRoom = .enough, sizedBy: String? = nil) {
        self.name = name
        self.size = size
        self.overflows = overflows
        self.chartRoom = chartRoom
        self.sizedBy = sizedBy
    }
}

/// Each size of each frame laid out unseen, and whether it fitted.
struct LampFrameFitProbes: PreferenceKey {
    struct Probe: Equatable {
        var name: String
        var size: Double
        var fits: Bool
        /// The words' height at this size, the room above them under a
        /// held picture included, in design units.
        var height: Double = 0
        /// Whether they run past the frame, which beside a held chart they
        /// may fit while not fitting the room the chart leaves them.
        var pastFrame = false
        /// Not a size's probe but the room a held chart is drawn in, its
        /// `height`.
        var chartRoom = false
    }

    static var defaultValue: [Probe] { [] }

    static func reduce(value: inout [Probe], nextValue: () -> [Probe]) {
        value.append(contentsOf: nextValue())
    }
}

/// The sizes of the frames sized together (record 0142), laid out unseen
/// and read back to choose their group's step: always, where a slide has a
/// group, not only where a fit's report is asked.
struct LampGroupFitProbes: PreferenceKey {
    static var defaultValue: [LampFrameFitProbes.Probe] { [] }

    static func reduce(value: inout [LampFrameFitProbes.Probe], nextValue: () -> [LampFrameFitProbes.Probe]) {
        value.append(contentsOf: nextValue())
    }
}

/// The width, in points at `size`, of a passage's widest run of letters a
/// line can't break inside, measured with CoreText
/// (`LampPresentationTextMeasure`) and kept, since a frame asks of every size
/// it might set its words at. Where a line may break is the system's own
/// line-break rule (`kCFStringTokenizerUnitLineBreak`): at spaces and after
/// hyphens, around Chinese and Japanese characters, at a zero-width space.
/// A letter is bold where its run is marked or `bold` says.
enum LampFrameWordWidths {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var widths: [String: CGFloat] = [:]

    static func widest(of runs: [LampPresentationTextRun], family: String?, bold: Bool, size: CGFloat) -> CGFloat {
        widest(of: runs, family: family, setting: LampTypeSetting(weight: bold ? .bold : .regular), size: size)
    }

    /// As `widest(of:family:bold:size:)`, in a role's weight, emphasis,
    /// small capitals and letter spacing, as the frame draws it (record
    /// 0066). Case is the caller's: `runs` are measured as they are shown.
    static func widest(
        of runs: [LampPresentationTextRun], family: String?, setting: LampTypeSetting, size: CGFloat
    ) -> CGFloat {
        guard size > 0 else { return 0 }
        let smallCaps = setting.textCase == .smallCaps
        let key = "\(family ?? "")\u{1}\(setting.measuredWeight.rawValue)\u{1}\(setting.measuredEmphasis.rawValue)"
            + "\u{1}\(smallCaps)\u{1}\(setting.tracking.bitPattern)\u{1}\(size.bitPattern)\u{1}"
            + runs.map { "\($0.mark == nil ? 0 : 1)\($0.text)" }.joined(separator: "\u{2}")
        lock.lock()
        if let known = widths[key] {
            lock.unlock()
            return known
        }
        lock.unlock()
        let widest = pieces(of: runs)
            .map {
                LampPresentationTextMeasure.size(
                    $0, family: family, size: size, weight: setting.measuredWeight, emphasis: setting.measuredEmphasis,
                    tracking: setting.tracking * size, smallCaps: smallCaps, floor: 0, rounded: false
                ).width
            }
            .max() ?? 0
        lock.lock()
        if widths.count > 8_192 { widths.removeAll() }
        widths[key] = widest
        lock.unlock()
        return widest
    }

    /// `runs` cut where a line may break, each piece's spaces trimmed and
    /// its letters keeping their marks.
    static func pieces(of runs: [LampPresentationTextRun]) -> [[LampPresentationTextRun]] {
        let text = runs.map(\.text).joined() as NSString
        guard text.length > 0 else { return [] }
        var spans: [(start: Int, end: Int, run: LampPresentationTextRun)] = []
        var offset = 0
        for run in runs {
            let length = (run.text as NSString).length
            spans.append((offset, offset + length, run))
            offset += length
        }
        let tokenizer = CFStringTokenizerCreate(
            nil, text, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitLineBreak, nil
        )
        var pieces: [[LampPresentationTextRun]] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let low = range.location, high = range.location + range.length
            var piece: [LampPresentationTextRun] = []
            for span in spans where span.end > low && span.start < high {
                let from = max(low, span.start) - span.start
                let to = min(high, span.end) - span.start
                let part = (span.run.text as NSString).substring(with: NSRange(location: from, length: to - from))
                piece.append(.init(text: part, mark: span.run.mark))
            }
            // A piece ends with the spaces after its word; they hang past
            // the line, so they take no room in it.
            while let last = piece.last {
                let trimmed = String(last.text.reversed().drop(while: { $0.isWhitespace || $0.isNewline }).reversed())
                if trimmed.isEmpty { piece.removeLast() } else { piece[piece.count - 1].text = trimmed; break }
            }
            if !piece.isEmpty { pieces.append(piece) }
        }
        return pieces
    }
}

#endif
