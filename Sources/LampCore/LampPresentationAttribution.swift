import Foundation

/// Which citation credits which passage on a slide (record 0070): its
/// layout's reading of its stored blocks, as a Lamp that draws only layouts
/// reads them. A citation closes the passages before it, back to the last
/// citation, in the order the blocks are stored; on a two-column slide, in
/// its column.
///
/// One reading, asked here by everything that pairs a citation: the
/// projection a remote is sent, the composed reveal and both validators.
/// Frames place words; they never pair them.
public struct LampPresentationAttribution: Equatable, Sendable {
    /// Each passage group and the citation that closes it, nil for passages
    /// no citation follows, in stored order. A citation with no passage
    /// before it closes an empty group.
    public var groups: [LampPresentationSlidePlan.QuoteGroup]

    public init(groups: [LampPresentationSlidePlan.QuoteGroup]) {
        self.groups = groups
    }

    /// The citation crediting the passage `blockID`; nil where none does,
    /// or the block isn't a passage the slide draws.
    public func citation(of blockID: String) -> String? {
        groups.first { $0.quotations.contains { $0.id == blockID } }?.citation?.id
    }

    /// Whether `blockID` is a passage the reading groups, credited or not.
    public func isPassage(_ blockID: String) -> Bool {
        groups.contains { $0.quotations.contains { $0.id == blockID } }
    }

    /// The passages the citation `blockID` credits, in stored order.
    public func passages(of blockID: String) -> [LampPresentationBlock] {
        groups.first { $0.citation?.id == blockID }?.quotations ?? []
    }
}

extension LampPresentationSlide {
    /// Which citation credits which passage (record 0070): the reading of
    /// this slide's layout, or of its projection where it is arranged, of
    /// its blocks in the order they are stored.
    public var attribution: LampPresentationAttribution {
        let composed = composedPlan
        let slide = composed == nil ? self : layoutReading(composed: composed)
        return slide.laidOutAttribution(plan: slide.plan)
    }

    /// `attribution`, of a slide already read as its layout reads it
    /// (`layoutReading`), `plan` being its `plan`: the composed plan isn't
    /// asked again, nor its frame paid for, by a caller that holds both
    /// (record 0145).
    @inline(never)
    func laidOutAttribution(plan: LampPresentationSlidePlan) -> LampPresentationAttribution {
        if layout == .twoColumn {
            return .init(groups: plan.columnGroups.flatMap(\.groups))
        }
        // A blank slide draws its citations together at its foot and pairs
        // none: each passage and each citation stands alone. Arranged, it is
        // read as title and body (`layoutReading`).
        if layout == .blank {
            return .init(groups: plan.quoteGroups.flatMap { group -> [LampPresentationSlidePlan.QuoteGroup] in
                (group.quotations.isEmpty ? [] : [.init(quotations: group.quotations, citation: nil)])
                    + (group.citation.map { [.init(quotations: [], citation: $0)] } ?? [])
            })
        }
        return .init(groups: plan.quoteGroups)
    }

    /// This arranged slide as its layout reads it: its blocks in the order
    /// they are stored, less what the arrangement leaves out, its frames
    /// taken away and a caption in a frame read as words (record 0070),
    /// but for the caption of a picture a frame holds, which the layout
    /// draws under that picture beside the words (record 0080). A slide
    /// not arranged is itself.
    ///
    /// Where its layout would leave out words the frames draw (a title
    /// slide draws one line under its heading), or is a blank slide with a
    /// citation, it is read as a title and body slide, which draws every passage with its citation under it,
    /// and a heading after the first, which no layout has a second place
    /// for, as a subtitle. Never as a blank slide, which draws its
    /// citations together at its foot, apart from the passages they credit.
    var layoutReading: Self { layoutReading(composed: composedPlan) }

    /// `layoutReading`, `composed` being this slide's `composedPlan`, asked
    /// by a caller that holds it (record 0145).
    @inline(never)
    func layoutReading(composed: LampPresentationComposedPlan?) -> Self {
        guard let composed else { return self }
        let drawn = Set(composed.drawn.map(\.id))
        let captions = Set([composed.credit?.id, composed.pictureCaption?.id].compactMap { $0 })
        var slide = removingArrangement()
        slide.blocks = slide.blocks.filter { drawn.contains($0.id) }.map { block in
            var block = block
            // A caption in a frame is words there; the credit of the picture
            // behind, and the caption of the picture a frame holds (record
            // 0080), are the only captions.
            if block.kind == .caption, !captions.contains(block.id) { block.kind = .body }
            return block
        }
        // A blank slide draws its citations together at its foot, pairing
        // none, so one with a citation is read the same way: arranged
        // freely is the ordinary use of a blank slide.
        let pairsNothing = slide.layout == .blank && slide.blocks.contains { $0.kind == .citation }
        if pairsNothing || slide.plan.ignored.contains(where: \.kind.isFramed) {
            slide.layout = .titleAndBody
            slide.variant = nil
            var titled = false
            for index in slide.blocks.indices where slide.blocks[index].kind == .title {
                if titled { slide.blocks[index].kind = .subtitle }
                titled = true
            }
        }
        return slide
    }
}
