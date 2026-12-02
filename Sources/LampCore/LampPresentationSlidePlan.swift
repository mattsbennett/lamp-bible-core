import Foundation

/// What a layout will draw from a slide's blocks, and what it will leave out.
///
/// The canvas owns appearance, but *which* blocks reach the slide is knowledge
/// a deck author needs before anything is rendered. Keeping it here means the
/// renderer and the validator cannot drift: the canvas draws this plan, and the
/// validator reports whatever the plan could not place.
public struct LampPresentationSlidePlan: Equatable, Sendable {
    /// The heading, on layouts that show one.
    public var title: LampPresentationBlock?
    /// The line under a title or closing heading.
    public var subtitle: LampPresentationBlock?
    /// Body, scripture, and quotation blocks, in the order the deck wrote them.
    public var prose: [LampPresentationBlock]
    /// Every citation the slide carries.
    public var citations: [LampPresentationBlock]
    /// Every block a two-column slide draws in its columns, in slide order.
    public var columns: [LampPresentationBlock]
    /// The picture or chart, which most layouts place beside their prose. A
    /// slide has room for one, so a chart takes the place a picture would.
    public var image: LampPresentationBlock?
    /// A picture filling the slide behind everything else. Every layout can
    /// carry one, and it is never the picture beside the prose.
    public var background: LampPresentationBlock?
    /// A caption, which belongs to the picture or chart and is only drawn with one.
    /// With no picture beside the prose, it credits the one behind the slide.
    public var caption: LampPresentationBlock?
    /// Whether the layout took `caption` but draws it nowhere: a blank
    /// slide's, with no picture or chart on the slide at all, which is then
    /// among `ignored` too. An image slide draws its caption under the
    /// placeholder for a missing picture.
    public var captionUndrawn = false
    /// A word slide's gloss, under its transliteration.
    public var detail: LampPresentationBlock?
    /// Blocks this layout will not draw. A deck that lists any of these has
    /// said something the slide cannot show.
    public var ignored: [LampPresentationBlock]

    /// One quoted passage with the citation that attributes it.
    ///
    /// Two quotations from two sources are two things said, not one thing with
    /// two sources listed beneath it, so each is drawn on its own.
    public struct QuoteGroup: Equatable, Sendable, Identifiable {
        public var quotations: [LampPresentationBlock]
        public var citation: LampPresentationBlock?

        public var id: String { quotations.first?.id ?? citation?.id ?? "" }

        /// The passage and its citation, in the order they are drawn.
        public var blocks: [LampPresentationBlock] {
            quotations + (citation.map { [$0] } ?? [])
        }

        public init(quotations: [LampPresentationBlock], citation: LampPresentationBlock?) {
            self.quotations = quotations
            self.citation = citation
        }
    }

    /// `prose` and `citations` read in document order, with each citation
    /// closing the passage it follows.
    public var quoteGroups: [QuoteGroup] = []

    /// One side of a two-column slide: what it is called, what it says, and
    /// where that comes from.
    ///
    /// A column used to be a single body block, so a heading and a reference
    /// could only be typed in as further lines of it and were drawn as body
    /// text like the rest.
    ///
    /// A headed column holds passages rather than one passage, because
    /// contrasting two attitudes often means pairing, under each heading, a
    /// writer's sentence with the verse that answers him — two credited
    /// passages about one idea. A citation used to close the column itself, so
    /// the second passage became a third column and was never drawn.
    public struct Column: Equatable, Sendable, Identifiable {
        public var heading: LampPresentationBlock?
        /// What the column says, each passage with the citation attributing it,
        /// in the order the deck wrote them.
        public var groups: [QuoteGroup]

        public var id: String { heading?.id ?? prose.first?.id ?? citation?.id ?? "" }

        /// Everything the column says, across its passages.
        public var prose: [LampPresentationBlock] { groups.flatMap(\.quotations) }

        /// The citation attributing the column's last passage, which on a
        /// column carrying one passage is simply the column's citation.
        public var citation: LampPresentationBlock? { groups.last?.citation }

        /// Everything the column draws, top to bottom.
        public var blocks: [LampPresentationBlock] {
            (heading.map { [$0] } ?? []) + groups.flatMap(\.blocks)
        }

        public init(heading: LampPresentationBlock? = nil, groups: [QuoteGroup] = []) {
            self.heading = heading
            self.groups = groups
        }

        /// A column carrying one passage, which is most of them.
        public init(
            heading: LampPresentationBlock? = nil,
            prose: [LampPresentationBlock],
            citation: LampPresentationBlock? = nil
        ) {
            self.init(
                heading: heading,
                groups: [QuoteGroup(quotations: prose, citation: citation)]
            )
        }
    }

    /// The two sides of a two-column slide, in the order the deck wrote them.
    public var columnGroups: [Column] = []

    /// Everything that reaches the slide.
    public var drawn: [LampPresentationBlock] {
        var result: [LampPresentationBlock] = []
        if let background { result.append(background) }
        if let title { result.append(title) }
        if let subtitle { result.append(subtitle) }
        result.append(contentsOf: prose)
        result.append(contentsOf: columns)
        result.append(contentsOf: citations)
        if let image { result.append(image) }
        if let caption, !captionUndrawn { result.append(caption) }
        if let detail { result.append(detail) }
        return result
    }
}

extension LampPresentationSlide {
    /// Reads the slide in the order it was written and closes a group at each
    /// citation. Quotations after the last citation form a final, unattributed
    /// group — which is how a slide that quotes without naming a source still
    /// draws its text.
    static func quoteGroups(
        in blocks: [LampPresentationBlock],
        drawnProse: [LampPresentationBlock],
        drawnCitations: [LampPresentationBlock]
    ) -> [LampPresentationSlidePlan.QuoteGroup] {
        let prose = Set(drawnProse.map(\.id))
        let citations = Set(drawnCitations.map(\.id))
        var groups: [LampPresentationSlidePlan.QuoteGroup] = []
        var pending: [LampPresentationBlock] = []
        for block in blocks {
            if prose.contains(block.id) {
                pending.append(block)
            } else if citations.contains(block.id) {
                groups.append(.init(quotations: pending, citation: block))
                pending = []
            }
        }
        if !pending.isEmpty {
            groups.append(.init(quotations: pending, citation: nil))
        }
        return groups
    }
}

extension LampPresentationSlide {
    /// Reads a two-column slide's blocks into columns.
    ///
    /// A `subtitle` opens a column and names it; everything after it is that
    /// column's until the next subtitle opens another. Inside a headed column a
    /// citation closes the passage it follows rather than the column, so a
    /// column can credit a writer and then the verse that answers him — each
    /// passage drawn with its own citation, as a quotation slide draws its
    /// groups.
    ///
    /// A slide with no subtitles keeps the older reading, in which every prose
    /// block is a column of its own and a citation attributes the column it
    /// follows, so decks written against that still draw as they did.
    static func columnGroups(
        in blocks: [LampPresentationBlock]
    ) -> [LampPresentationSlidePlan.Column] {
        typealias Column = LampPresentationSlidePlan.Column
        typealias QuoteGroup = LampPresentationSlidePlan.QuoteGroup
        let usesHeadings = blocks.contains { $0.kind == .subtitle }
        var columns: [Column] = []
        /// Prose read since the last citation, waiting to be attributed.
        var pending: [LampPresentationBlock] = []

        /// Closes what has been read into the open column as one passage.
        func close(with citation: LampPresentationBlock?) {
            guard !pending.isEmpty, let last = columns.indices.last else { return }
            columns[last].groups.append(.init(quotations: pending, citation: citation))
            pending = []
        }

        for block in blocks {
            switch block.kind {
            case .subtitle:
                // Whatever is still open belongs to the column being left.
                close(with: nil)
                columns.append(Column(heading: block))
            case .body, .scripture, .quotation:
                if usesHeadings, !columns.isEmpty {
                    pending.append(block)
                } else {
                    columns.append(Column(groups: [
                        QuoteGroup(quotations: [block], citation: nil),
                    ]))
                }
            case .citation:
                if usesHeadings {
                    close(with: block)
                } else if let last = columns.indices.last,
                          let group = columns[last].groups.indices.last,
                          columns[last].groups[group].citation == nil,
                          !columns[last].groups[group].quotations.isEmpty {
                    columns[last].groups[group].citation = block
                }
            case .title, .image, .caption, .chart:
                break
            }
        }
        // A column may end on an unattributed passage, which still draws.
        close(with: nil)
        return columns
    }
}

extension LampPresentationSlide {
    /// The picture behind a slide that draws a design (record 0127): a
    /// block Lamp makes, carrying the still's path, so no tint, wash, focus,
    /// motion or video is read for it; a page draws its own. It takes the
    /// id and the description (`altText`, for VoiceOver) of the first
    /// background block naming the same file, which is then taken from
    /// `remaining` as the design's; with none, an id of its own that no
    /// block of the slide has (`designStillID`). Nil, and `remaining`
    /// untouched, where no design is drawn.
    ///
    /// Out of line: `plan` is on the validator's path, held to a stack
    /// budget (record 0100), and its Debug frame is its locals'.
    @inline(never)
    func designStill(taking remaining: inout [LampPresentationBlock]) -> LampPresentationBlock? {
        guard let still = design?.drawnStill else { return nil }
        guard let named = remaining.firstIndex(where: { $0.isBackground && $0.assetPath == still }) else {
            return LampPresentationBlock(id: designStillID, kind: .image, assetPath: still, placement: .background)
        }
        let block = remaining.remove(at: named)
        return LampPresentationBlock(id: block.id, kind: .image, assetPath: still, altText: block.altText, placement: .background)
    }

    /// The id of a design's still where no block names it: the slide's id
    /// and `#design`, with `#` and a number after it where a block already
    /// has that, so it is never mistaken for one (Codex, round 1 on item 8).
    var designStillID: String {
        let ids = Set(blocks.map(\.id))
        let base = "\(id)#design"
        var candidate = base
        var number = 2
        while ids.contains(candidate) {
            candidate = "\(base)#\(number)"
            number += 1
        }
        return candidate
    }
}

public extension LampPresentationSlide {
    /// The most columns a column slide draws: four, which still leaves each
    /// a readable measure across a widescreen slide.
    static let mostColumns = 4

    /// How this slide's layout will use its blocks.
    var plan: LampPresentationSlidePlan {
        var remaining = blocks.filter { block in
            block.kind == .image || block.kind == .chart || !block.text.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty
        }

        /// Takes the first block of any of `kinds`, in slide order.
        func take(_ kinds: LampPresentationBlockKind...) -> LampPresentationBlock? {
            guard let index = remaining.firstIndex(where: { kinds.contains($0.kind) }) else {
                return nil
            }
            return remaining.remove(at: index)
        }

        /// Takes every block of any of `kinds`, in slide order.
        func takeAll(_ kinds: LampPresentationBlockKind...) -> [LampPresentationBlock] {
            let matching = remaining.filter { kinds.contains($0.kind) }
            remaining.removeAll { kinds.contains($0.kind) }
            return matching
        }

        var plan = LampPresentationSlidePlan(
            title: nil,
            subtitle: nil,
            prose: [],
            citations: [],
            columns: [],
            image: nil,
            caption: nil,
            ignored: []
        )

        // A picture behind the slide is taken before the layout reads the
        // rest, so no layout mistakes it for the picture beside its prose. A
        // second one has nowhere to go and is reported. A design's still,
        // where one is drawn, is the picture behind (record 0127).
        var spareBackgrounds: [LampPresentationBlock] = []
        if let still = designStill(taking: &remaining) {
            plan.background = still
            spareBackgrounds = remaining.filter(\.isBackground)
            remaining.removeAll(where: \.isBackground)
        } else if let first = remaining.firstIndex(where: \.isBackground) {
            plan.background = remaining.remove(at: first)
            spareBackgrounds = remaining.filter(\.isBackground)
            remaining.removeAll(where: \.isBackground)
        }

        switch layout {
        // A `where` binds only the pattern it follows, so each layout
        // carries its own.
        case .title where drawnVariant == .word, .closing where drawnVariant == .word:
            // A word, its transliteration, and its gloss, then any passages.
            plan.title = take(.title)
            plan.subtitle = take(.subtitle)
            plan.detail = take(.body)
            plan.prose = takeAll(.scripture, .quotation)
            plan.citations = takeAll(.citation)

        case .title, .closing:
            // A heading and one line beneath it, and under those any passages
            // the slide quotes — an epigraph to sit on screen before a talk
            // begins, or a verse to close on. The passages are set well below
            // the heading, so the slide still reads as a title.
            plan.title = take(.title)
            plan.subtitle = take(.subtitle, .body)
            plan.prose = takeAll(.scripture, .quotation)
            plan.citations = takeAll(.citation)

        case .titleAndBody:
            plan.title = take(.title)
            plan.prose = takeAll(.subtitle, .body, .scripture, .quotation)
            plan.citations = takeAll(.citation)
            plan.image = take(.image, .chart)
            if plan.image != nil { plan.caption = take(.caption) }

        case .blank:
            // Free ordering of supported blocks: everything is drawn, with a
            // heading set like the prose around it.
            plan.prose = takeAll(.title, .subtitle, .body, .scripture, .quotation)
            plan.citations = takeAll(.citation)
            plan.image = take(.image, .chart)
            plan.caption = take(.caption)
            plan.captionUndrawn = plan.caption != nil && plan.image == nil && plan.background == nil

        case .scripture, .quotation:
            // Scripture and quotation are the same role, so a slide labelled
            // one still draws the other rather than dropping it.
            plan.prose = takeAll(.scripture, .quotation, .body)
            plan.citations = takeAll(.citation)
            plan.image = take(.image, .chart)
            if plan.image != nil { plan.caption = take(.caption) }

        case .twoColumn:
            plan.title = take(.title)
            plan.columnGroups = Array(Self.columnGroups(in: remaining).prefix(Self.mostColumns))
            // Anything the columns did not take — a fifth column, a
            // citation with nothing to attribute — stays behind to be reported
            // rather than quietly discarded.
            let placed = Set(plan.columnGroups.flatMap(\.blocks).map(\.id))
            plan.columns = remaining.filter { placed.contains($0.id) }
            remaining.removeAll { placed.contains($0.id) }

        case .image:
            plan.title = take(.title)
            plan.image = take(.image, .chart)
            plan.caption = take(.caption)
            plan.citations = takeAll(.citation)
        }

        // A picture behind the slide is credited in small type at its foot,
        // whatever the layout, unless a picture beside the prose has already
        // claimed the caption.
        if plan.background != nil, plan.image == nil, plan.caption == nil {
            plan.caption = take(.caption)
        }

        // Everything placed above was removed as it was taken, so what is left
        // is what the layout will not draw.
        let order = Dictionary(
            blocks.enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // A caption taken and drawn nowhere is not drawn, said as any block
        // left out is, so the slide gives one answer (record 0058; Codex,
        // round 8 on 0094).
        let undrawnCaption = plan.captionUndrawn ? plan.caption.map { [$0] } ?? [] : []
        plan.ignored = (remaining + spareBackgrounds + undrawnCaption).sorted {
            order[$0.id, default: 0] < order[$1.id, default: 0]
        }
        plan.quoteGroups = Self.quoteGroups(
            in: blocks,
            drawnProse: plan.prose,
            drawnCitations: plan.citations
        )
        return plan
    }
}
