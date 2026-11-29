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
        AnyView(
            ZStack(alignment: .topLeading) {
                ForEach(composed.frames) { placed in
                    if let x = placed.frame.x, let y = placed.frame.y,
                       let frameWidth = placed.frame.width, let frameHeight = placed.frame.height {
                        // A shade's or a plate's padding lies inside the
                        // frame, so the backing stays within it (record 0071).
                        let inset = CGFloat(placed.frame.wordsInset(onGrid: Double(width / unit))) * unit
                        let inner = (
                            width: max(frameWidth * width - 2 * inset, unit),
                            height: max(frameHeight * height - 2 * inset, unit)
                        )
                        // In the frame's own colours (record 0071).
                        inked(frame: placed.id).holding(placed, unit: unit, across: inner.width / unit)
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
                                if reportsFrames != nil {
                                    fit(of: placed, unit: unit, width: inner.width, height: inner.height)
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
            }
            .frame(width: width, height: height, alignment: .topLeading)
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

    /// One frame's words, and the picture it holds above them where it
    /// holds one (record 0080): the picture shown whole in the room its
    /// caption leaves, the caption directly under it, the two placed
    /// together by the frame's align and anchor. The caption is fitted
    /// first, as a frame's words are, at the height the probe measures it
    /// at, so what is said of its fit is what is drawn; the picture then
    /// takes its own fitted size, not the rest of the frame. Probing, only
    /// the words are hidden, so the picture's pixels are read back.
    @ViewBuilder
    private func holding(_ placed: LampPresentationComposedPlan.Placed, unit: CGFloat, across: CGFloat) -> some View {
        if placed.picture != nil {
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
        height: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.sizes(for: placed, across: width / unit, theme: style.theme, unit: unit), id: \.self) { size in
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
    /// where a word is wider than the frame even at the smallest.
    static func fits(
        from probes: [LampFrameFitProbes.Probe], in composed: LampPresentationComposedPlan, across slideWidth: CGFloat,
        theme: LampPresentationTheme, unit: CGFloat = 1
    ) -> [LampPresentationFrameFit] {
        composed.frames.compactMap { placed in
            // A frame with no words has nothing to fit.
            guard !placed.blocks.isEmpty else { return nil }
            let measured = probes.filter { $0.name == placed.id }
            guard !measured.isEmpty else { return nil }
            let across = Double(slideWidth) * (placed.frame.width ?? 0) - 2 * placed.frame.wordsInset(onGrid: Double(slideWidth))
            if let fitting = measured.filter(\.fits).map(\.size).max(),
               widestWord(of: placed, at: fitting, theme: theme, unit: unit) <= across {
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

/// How a composed slide's frame fitted its words: the size, in design
/// units, its prose was set at, and whether even the smallest ran past it
/// and was cut (record 0058).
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
