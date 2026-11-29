import Foundation

/// What a book section holds that a reader finds their way by: its headings,
/// the passages it cites and the footnotes it cites, each in reading order.
public struct LampBookSectionIndex: Equatable, Sendable {
    public struct Heading: Equatable, Sendable {
        /// The heading's block, among the section's blocks.
        public let blockIndex: Int
        /// As the book gives it, or 2 where it gives none.
        public let level: Int
        public let title: String

        public init(blockIndex: Int, level: Int, title: String) {
            self.blockIndex = blockIndex
            self.level = level
            self.title = title
        }
    }

    /// Every heading, at every level: a dictionary-like book may head its
    /// entries at level 4, so which levels to show is the app's choice.
    public let headings: [Heading]
    /// Each passage cited, once, in the order first cited, every range of an
    /// annotation that cites several.
    public let passages: [LampBookPassage]
    /// Each footnote cited, once, in the order first cited. Their numbers come
    /// from the book (`LampBookFootnoteNumbering`), not from this order.
    public let footnoteIDs: [String]
    /// Every annotated text in the section's blocks, in reading order, for an
    /// app that sets them ahead of time: a figure's are its parts'.
    public let annotatedTexts: [LampBookAnnotatedText]

    /// The section's blocks as both apps' book readers draw them, a figure
    /// by its parts: give it the blocks as decoded, figures and all.
    public init(blocks: [LampBookContentBlock]) {
        var collector = Collector()
        for (index, block) in blocks.enumerated() {
            if block.type == "heading", let content = block.content {
                let title = content.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    collector.headings.append(
                        Heading(blockIndex: index, level: block.level ?? 2, title: title)
                    )
                }
            }
            collector.collect(block)
        }
        headings = collector.headings
        passages = collector.passages
        footnoteIDs = collector.footnoteIDs
        annotatedTexts = collector.texts
    }

    private struct Collector {
        var headings: [Heading] = []
        var passages: [LampBookPassage] = []
        var footnoteIDs: [String] = []
        var texts: [LampBookAnnotatedText] = []
        private var citedPassages: Set<LampBookPassage> = []
        private var citedFootnotes: Set<String> = []

        mutating func collect(_ block: LampBookContentBlock) {
            // A figure as the readers draw one: by its parts, through the
            // walk that projects them, and not by a `content` beside them,
            // which may be stale; read as its content, a book built before
            // core 8e69210 listed nothing its parts cite. By its `content`
            // only where that is what is drawn, a figure with no parts
            // (`LampBookDrawnText.drawsContentInstead`). Found by Codex.
            if block.type == "figure" {
                if LampBookDrawnText.drawsContentInstead(block), let content = block.content {
                    collect(content)
                } else {
                    LampBookDrawnText.forEachLine(of: block, figures: .asParts) { line in
                        for field in line { collect(field.text) }
                    }
                }
                return
            }
            if let content = block.content { collect(content) }
            if let caption = block.caption?.annotatedText { collect(caption) }
            for item in block.items { collect(item) }
            // A table's cells as the readers place them, and only a table's:
            // a cell they leave out — past the bound, at a negative column, a
            // second at one column — listed a footnote and a verse preview
            // for a marker no one could see. Found by Codex.
            guard block.type == "table" else { return }
            let columnCount = LampBookTableLayout.resolvedColumnCount(
                declared: block.columnCount, rows: block.rows
            )
            for row in block.rows {
                for placement in LampBookTableLayout.placements(of: row, columnCount: columnCount) {
                    if let cell = placement.cell { collect(cell.content) }
                }
            }
        }

        private mutating func collect(_ item: LampBookListItem) {
            collect(item.content)
            for child in item.children { collect(child) }
        }

        private mutating func collect(_ content: LampBookAnnotatedText) {
            texts.append(content)
            // What the resolver draws, in the order it draws it, from its own
            // output (`LampBookTextResolver.drawnCitations`): placed here a
            // second time, a span past its text or one another covers listed
            // a note no one could open, and markers and spans were listed in
            // an order no reader shows. Found by Codex.
            for citation in LampBookTextResolver.drawnCitations(in: content) {
                switch citation {
                case .footnote(let id):
                    if citedFootnotes.insert(id).inserted { footnoteIDs.append(id) }
                case .passages(let cited):
                    for passage in cited where citedPassages.insert(passage).inserted {
                        passages.append(passage)
                    }
                }
            }
        }
    }
}
