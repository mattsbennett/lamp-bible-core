import Foundation

/// Where a block id lands among a book section's or a commentary row's
/// blocks: the block, and for one of a figure's children, which child.
///
/// The one walk over the ids a reader finds blocks by, for books and
/// commentaries alike: a link's anchor is looked up by it, and the compiler
/// refuses an id given twice in a volume by it. A block's own id comes
/// first, then its figure's children's, in printed order; no other part of
/// a block holds an id, and a child is never a figure. Ids compare by their
/// bytes (`LampExactID`).
///
/// A reader keeps its place by `block`, the figure being one of the
/// section's blocks, and scrolls on to `child`, so a link to a tall
/// figure's last part does not leave it off screen.
public struct LampBlockAnchor: Hashable, Sendable {
    /// The block's index among the blocks given.
    public let block: Int
    /// Which of the block's children, for a figure's child; nil for the
    /// block itself.
    public let child: Int?

    public init(block: Int, child: Int? = nil) {
        self.block = block
        self.child = child
    }

    /// Every block id among `blocks`, with where it lands, in reading
    /// order. An id given twice is listed twice.
    public static func ids(in blocks: [LampBookContentBlock]) -> [(id: String, anchor: LampBlockAnchor)] {
        var found: [(id: String, anchor: LampBlockAnchor)] = []
        for (index, block) in blocks.enumerated() {
            if let id = block.id { found.append((id, LampBlockAnchor(block: index))) }
            for (child, inner) in block.children.enumerated() {
                if let id = inner.id { found.append((id, LampBlockAnchor(block: index, child: child))) }
            }
        }
        return found
    }

    /// Where `id` lands among `blocks`: the first block, in reading order,
    /// whose id is the same bytes. Nil where none is.
    public static func find(_ id: String, in blocks: [LampBookContentBlock]) -> LampBlockAnchor? {
        let wanted = LampExactID(id)
        return ids(in: blocks).first { LampExactID($0.id) == wanted }?.anchor
    }
}
