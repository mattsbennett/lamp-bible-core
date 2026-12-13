import Foundation

/// The words a book section's readers draw, in the order they draw them.
///
/// Search is built from these, so a word is found where a reader shows it and
/// nowhere else. It was built by walking the section's raw JSON for a list of
/// keys, which made it a second reading of each block beside the readers' own:
/// a table's cells were missed altogether, then — once added — were taken in
/// the order written rather than by column, with cells the layout hides, and
/// from blocks never drawn as tables (`Documentation/RichModulesPlan.md`,
/// record 0029). So the section is decoded as the readers decode it
/// (`LampPortableBookJSON.decodeArray`, which drops a block they cannot read)
/// and each block gives what its type draws, a table's rows through
/// `LampBookTableLayout`, as both readers place them.
///
/// Media metadata is not read: the readers disagree about it — the Mac falls
/// back to a picture's alt text when it has no caption, the phone to its
/// media entry's caption — so only the caption on the block, which both show,
/// is taken.
public enum LampBookDrawnText {
    /// How a figure is read: as its stored `content`, as a reader from
    /// before figures draws it and search reads it, or as its own parts —
    /// title, second line, caption, each child, notes, legend — as both
    /// apps' book readers now draw it, and as a compiler projects it into
    /// that content. Every other block reads the same either way.
    public enum Figures: Sendable {
        case asContent, asParts
    }

    /// Between blocks, between lines of one block, and between a table
    /// row's columns, in a projection. Each begins and ends with whitespace,
    /// so a page marker at a join is spaced as it is at the end of its own
    /// text. A column's is visible: a tab is a tab stop, not a column, and
    /// a sparse row's value moved under an earlier heading. Found by Codex.
    /// A box-drawing bar, `│`, which prose does not hold, where a `|` is
    /// written in real tables' cells (found by Codex). A cell that holds a
    /// `│` reads as two: text cannot show every table unambiguously, and
    /// this one is for a reader that draws no tables, until step 6's do.
    /// Held left to right by a mark either side, or a bar between two
    /// Hebrew cells joined them in one right-to-left run, the cells swapped.
    /// Found by Codex, in a bundled book's tables.
    public static let blockSeparator = "\n\n"
    public static let lineSeparator = "\n"
    public static let cellSeparator = " \u{200E}\u{2502}\u{200E} "

    /// One text a block draws, and the table column it is in: 0 for any
    /// text not in a table.
    public struct Field: Equatable, Sendable {
        public let column: Int
        public let text: LampBookAnnotatedText
        /// A table cell's or a list item's, which a projection keeps on its
        /// line: a break in it read as the next row or the next item.
        public let isCell: Bool

        public init(column: Int = 0, text: LampBookAnnotatedText, isCell: Bool = false) {
            self.column = column
            self.text = text
            self.isCell = isCell
        }
    }

    /// A cell's text on one line: each line-breaking scalar a space, one
    /// for one, so no offset moves, and whitespace for whitespace, so a page
    /// marker beside one is spaced alike. Kept as written, a break in a cell
    /// started what read as the next row. Found by Codex. Each space is
    /// written by `inserted`, so one before a mark is a tab, never the mark's
    /// letter. Found by Codex.
    static func onOneLine(_ text: String) -> String {
        let breaks: Set<Unicode.Scalar> = ["\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"]
        guard text.unicodeScalars.contains(where: breaks.contains) else { return text }
        let given = Array(text.unicodeScalars)
        var scalars = String.UnicodeScalarView()
        for (index, scalar) in given.enumerated() {
            guard breaks.contains(scalar) else {
                scalars.append(scalar)
                continue
            }
            // The Characters either side, read from a few code points each
            // way: a fuse is told by the scalars at the edge.
            let before = String(String.UnicodeScalarView(scalars.suffix(16))).last
            let after = String(String.UnicodeScalarView(given[(index + 1)...].prefix(16))).first
            scalars.append(contentsOf: inserted(" ", after: before, before: after).unicodeScalars)
        }
        return String(scalars)
    }

    /// The one way the projection writes text of its own (a join's
    /// separators, a cell's line break flattened to a space): `text`,
    /// between the Character before it (`previous`, nil at the start) and
    /// the one after (`next`, nil at the end), each edge that would fuse
    /// with its neighbour swapped (`swapped`). Every offset was placed in its
    /// own text's Characters, and the resolver places it again in the
    /// projection's, so a Character spanning what the projection wrote
    /// moved it: a carriage return and the line feed after it made one
    /// CRLF, a mark after a separator's space or a flattened break took the
    /// space as its letter, a leading separator with nothing before it too.
    /// Found by Codex, over two reviews. Where nothing is written and the
    /// two sides would fuse, a zero-width space parts them.
    static func inserted(_ text: String, after previous: Character?, before next: Character?) -> String {
        func fuse(_ first: Character?, _ second: Character?) -> Bool {
            guard let first, let second else { return false }
            return (String(first) + String(second)).count == 1
        }
        guard let first = text.first, let last = text.last else {
            return swapped(text, first: fuse(previous, next), last: false)
        }
        return swapped(text, first: fuse(previous, first), last: fuse(last, next))
    }

    /// `text` with its first Character, its last, or both swapped for a
    /// control in its place: a line separator (U+2028) for a line break, a
    /// tab for anything else. Each is whitespace, as what it replaces is,
    /// so a page marker beside it is spaced alike, and a control, which no
    /// Character spans. Nothing becomes a zero-width space. All `inserted`
    /// ever changes, so search can take out every form it writes
    /// (`separatorForms`).
    static func swapped(_ text: String, first: Bool, last: Bool) -> String {
        guard !text.isEmpty else { return first || last ? "\u{200B}" : text }
        func control(_ character: Character) -> Character { character.isNewline ? "\u{2028}" : "\t" }
        var characters = Array(text)
        if first { characters[0] = control(characters[0]) }
        if last { characters[characters.count - 1] = control(characters[characters.count - 1]) }
        return String(characters)
    }

    /// Every form `inserted` writes a cell separator in, read as a space,
    /// and the zero-width space it writes for no separator, read as
    /// nothing: from `swapped` itself, so search takes out what the
    /// projection wrote and nothing else, never a bar a cell holds.
    static let separatorForms: [(written: String, read: String)] =
        [false, true].flatMap { first in [false, true].map { last in (swapped(cellSeparator, first: first, last: last), " ") } }
            + [(swapped("", first: true, last: false), "")]

    /// The texts a block draws, in reading order, a line at a time: a line
    /// per list item, depth first, and per table row (its cells as the
    /// layout places them, `LampBookTableLayout.placements`); a picture's
    /// caption; a figure as `figures` says; and any other block's content.
    /// The one switch over a block's type that search, a figure's words and
    /// a projection all read, so none of them reads a block its own way.
    public static func lines(of block: LampBookContentBlock, figures: Figures) -> [[Field]] {
        var lines: [[Field]] = []
        forEachLine(of: block, figures: figures) { lines.append($0) }
        return lines
    }

    /// `lines(of:figures:)` a line at a time, kept by no one: search reads a
    /// long table a row at a time, as it did before this walk, rather than
    /// every row's fields at once. Found by Codex.
    public static func forEachLine(of block: LampBookContentBlock, figures: Figures, _ body: ([Field]) -> Void) {
        switch block.type {
        case "list":
            for item in block.items { forEachLine(of: item, body) }
        case "table":
            let columnCount = LampBookTableLayout.resolvedColumnCount(
                declared: block.columnCount, rows: block.rows
            )
            // Each placed cell with its column, so a projection keeps a sparse
            // row's words under their headings (kept only in turn, they moved
            // under earlier ones; found by Codex) — and only the cells there
            // are: a field per column held a value for every empty slot of a
            // long sparse table, which search throws away. Found by Codex.
            for row in block.rows {
                body(LampBookTableLayout.placements(of: row, columnCount: columnCount).compactMap { placement in
                    placement.cell.map { Field(column: placement.column, text: $0.content, isCell: true) }
                })
            }
            // Its key under its rows, either way: both apps' book readers
            // now draw a table's legend, so search finds its words.
            legendLines(of: block, body)
        case "image", "audio":
            if let caption = block.caption?.annotatedText { body([Field(text: caption)]) }
        case "figure":
            switch figures {
            case .asContent:
                // As a reader from before figures draws one: a block of a
                // type it does not know, as its `content` — the projection
                // the book compiler writes there of the figure's own words
                // (`LampBookStoredContent`), which are the words both apps
                // now draw from its parts. Indexed from its parts, a hit on
                // an older reader opened onto a figure drawn blank, and words
                // drawn were not found. Found by Codex.
                if let content = block.content { body([Field(text: content)]) }
            case .asParts:
                for head in [block.title, block.subtitle, block.caption].compactMap({ $0?.annotatedText }) {
                    body([Field(text: head)])
                }
                // Its children by their parts too: a table's legend in a
                // figure was lost. Found by Codex. (No child is a figure.)
                for child in block.children { forEachLine(of: child, figures: .asParts, body) }
                for note in block.notes { body([Field(text: note)]) }
                legendLines(of: block, body)
            }
        case "thematic-break":
            break
        default:
            // Heading, paragraph, quotation, and any type a reader does not
            // know, which both draw as its content.
            if let content = block.content { body([Field(text: content)]) }
        }
    }

    /// Whether a book reader draws a figure as its stored `content` after
    /// all: one with no parts that draw — no title, second line, caption or
    /// note that puts something on the page (words, a footnote marker, a
    /// page marker, or a picture or recording its `media` annotation
    /// places), no child (a picture counts, words or not), no legend entry
    /// with a title — and a `content` that draws something, words or a
    /// marker. A book compiled before core 8e69210 stores such a figure
    /// with only its authored `content`, which a reader from before figures
    /// drew and its parts would draw as nothing. The one statement of the
    /// rule, for both apps and the section index: the phone's rule, except
    /// an empty part draws nothing, so an empty title beside the content no
    /// longer leaves it blank. Found by Codex.
    public static func drawsContentInstead(_ figure: LampBookContentBlock) -> Bool {
        // Read by the one rule for what a block and a text draw
        // (`LampCommentaryStoredBody.draws` and `partDraws`): a figure whose
        // only child is an empty list drew blank on the Mac, while search
        // kept its stored words and the index left out their notes, since
        // any child at all counted here. Found by Codex.
        guard figure.type == "figure", let content = figure.content,
              ![figure.title, figure.subtitle, figure.caption].contains(where: { $0.map { LampCommentaryStoredBody.partDraws($0.annotatedText) } ?? false }),
              !figure.notes.contains(where: LampCommentaryStoredBody.partDraws),
              !figure.children.contains(where: LampCommentaryStoredBody.draws),
              !figure.legend.contains(where: { !$0.title.isEmpty })
        else { return false }
        return LampCommentaryStoredBody.partDraws(content)
    }

    /// Whether a reader that draws blocks shows anything of `block`, by one
    /// rule for every kind of block (`LampCommentaryStoredBody.draws`).
    public static func draws(_ block: LampBookContentBlock) -> Bool {
        LampCommentaryStoredBody.draws(block)
    }

    /// A legend's titles, a line each, as both apps' book readers show the
    /// key to a table's or figure's labels: left out, an older reader and
    /// search lost what the labels mean. Found by Codex.
    private static func legendLines(of block: LampBookContentBlock, _ body: ([Field]) -> Void) {
        for entry in block.legend where !entry.title.isEmpty {
            body([Field(text: LampBookAnnotatedText(text: entry.title))])
        }
    }

    private static func forEachLine(of item: LampBookListItem, _ body: ([Field]) -> Void) {
        body([Field(text: item.content, isCell: true)])
        for child in item.children { forEachLine(of: child, body) }
    }

    /// The section's drawn words, joined by spaces.
    ///
    /// A NUL in the words is a space here: bound as search text it ended the
    /// string there, and every word after it — a whole later paragraph — was
    /// lost from the index. Found by Codex.
    ///
    /// A row's cells in a figure's stored `content`, joined there by
    /// `cellSeparator`, are joined here by a space, as a table's are: a
    /// snippet is cut from these words, and marked a quoted phrase across
    /// cells only where nothing but space stands between them. Found by
    /// Codex.
    public static func text(of blocks: [LampBookContentBlock]) -> String {
        var words: [String] = []
        for block in blocks {
            forEachLine(of: block, figures: .asContent) { line in
                // A figure's every separator one space, so a phrase across
                // its parts or a sparse row's gap is found by a search that
                // matches words with spaces between them. Found by Codex.
                // Every form the projection writes one in (`separatorForms`),
                // so a tab-edged separator leaves no bar either. Found by
                // Codex. Matched literally: compared by composed sequences,
                // a tab with a mark after it was one, and its form unfound.
                words += line.map {
                    block.type == "figure"
                        ? separatorForms.reduce($0.text.text.replacingOccurrences(of: "\0", with: " ")) {
                            $0.replacingOccurrences(of: $1.written, with: $1.read, options: .literal)
                        }
                        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        : $0.text.text
                }.filter { !$0.isEmpty }
            }
        }
        return words.joined(separator: " ").replacingOccurrences(of: "\0", with: " ")
    }

    /// The words of a section's stored content, decoded block by block.
    public static func text(ofContentJSON json: String?) -> String {
        text(of: LampPortableBookJSON.decodeArray(json, as: LampBookContentBlock.self).items)
    }

    /// One drawn line as plain text. A field with no words contributes
    /// nothing, even if the annotated projection would keep a marker.
    package static func projectedLine(_ line: [Field]) -> String {
        var text = ""
        appendLine(line.filter { !$0.text.text.isEmpty }, to: &text)
        return text
    }

    private static func appendLine(
        _ line: [Field], to text: inout String, separator: String = "",
        place: (String, LampBookAnnotatedText) -> Void = { _, _ in }
    ) {
        var pending = separator
        var column = 0
        for field in line {
            // A separator for each column step keeps words under their headings.
            for _ in 0..<max(field.column - column, 0) { pending += cellSeparator }
            column = field.column
            let words = field.isCell ? onOneLine(field.text.text) : field.text.text
            let join = inserted(pending, after: text.last, before: words.first)
            text += join
            place(join, field.text)
            text += words
            pending = ""
        }
    }

    /// The blocks as one annotated text, for a reader that knows only one:
    /// their lines joined — blocks by `blockSeparator`, lines by
    /// `lineSeparator`, a row's cells by a `cellSeparator` for each column
    /// from one to the next — with each text's
    /// annotations and footnote references moved to where its words now
    /// start, and an annotation kept only where `keeping` says.
    ///
    /// Each annotation is clipped first, by the resolver's own bounds
    /// (`LampBookTextResolver.coveredScalars`, `markerOffset`,
    /// `pageMarker`), and only then moved: so resolving the projection
    /// draws what resolving each text and joining them would, and no offset
    /// from a file, however large, is added to anything. One that `resolve`
    /// leaves out is left out. Offsets count Unicode scalars, as the
    /// resolver's do. A NUL is kept: made a space here, the resolver spaced a
    /// page marker beside it otherwise than beside the NUL (found by Codex);
    /// search text, which a NUL would end, replaces it there. A text left with nothing in it once filtered and clipped — the
    /// empty default — adds nothing, not even a separator.
    public static func projection(
        of blocks: [LampBookContentBlock],
        figures: Figures,
        keeping: (LampBookAnnotation) -> Bool = { _ in true },
        mediaPoints: Bool = false
    ) -> LampBookAnnotatedText {
        // Appended to a `String`, the scalars counted beside it: appended to
        // a `UnicodeScalarView`, a long projection took time growing as its
        // square. Found by Codex.
        var projected = ""
        var length = 0
        var annotations: [LampBookAnnotation] = []
        var references: [LampBookFootnoteReference] = []
        // Each text as the resolver would draw it — annotations it keeps and
        // `resolve` applies, clipped; markers clamped — offsets still its
        // own. Judged empty only then, against the empty default: judged
        // before, an empty paragraph whose one page marker `keeping` refused
        // still added a paragraph break. Found by Codex. Placed in the words
        // as drawn, Characters and all: a cell's on one line, where a CRLF is
        // two spaces, not one Character a page marker moves past.
        func kept(_ piece: LampBookAnnotatedText, isCell: Bool) -> LampBookAnnotatedText {
            let pieceOffsets = LampVerseOffsets(isCell ? onOneLine(piece.text) : piece.text)
            let pieceLength = pieceOffsets.scalarCount
            let annotations = piece.annotations.filter(keeping).compactMap { annotation -> LampBookAnnotation? in
                let covered: Range<Int>?
                if annotation.type == "page" {
                    // As its span where it covers words — an older
                    // commentary reader styles the printed label it covers,
                    // and `resolve` places the marker by its start alone,
                    // which the span's start is (`pageSpan`). A span is kept
                    // whether or not it names a page; a point only if it
                    // draws a marker. Found by Codex.
                    covered = LampBookTextResolver.pageSpan(annotation, in: pieceOffsets)
                } else if mediaPoints, annotation.type == "media", annotation.start == annotation.end, (0...pieceLength).contains(annotation.start) {
                    // A picture or sound at a point, as the media schema
                    // allows and a book reader draws by its id: dropped, a
                    // rebuilt figure lost it. A book's only: a commentary's
                    // older-reader text leaves pictures out. Found by Codex.
                    covered = annotation.start..<annotation.start
                } else {
                    covered = LampBookTextResolver.coveredScalars(annotation.start, annotation.end, in: pieceOffsets)
                }
                return covered.map {
                    LampBookAnnotation(
                        type: annotation.type, start: $0.lowerBound, end: $0.upperBound,
                        text: annotation.text, data: annotation.data
                    )
                }
            }
            let references = piece.footnoteReferences.map {
                LampBookFootnoteReference(
                    id: $0.id, offset: LampBookTextResolver.markerOffset($0.offset, in: pieceOffsets)
                )
            }
            return LampBookAnnotatedText(text: piece.text, annotations: annotations, footnoteReferences: references)
        }
        let empty = LampBookAnnotatedText(text: "")
        var firstBlock = true
        for block in blocks {
            let blockLines = lines(of: block, figures: figures)
                .map { $0.map { Field(column: $0.column, text: kept($0.text, isCell: $0.isCell), isCell: $0.isCell) }.filter { $0.text != empty } }
                .filter { !$0.isEmpty }
            guard !blockLines.isEmpty else { continue }
            var separator = firstBlock ? "" : blockSeparator
            firstBlock = false
            for line in blockLines {
                appendLine(line, to: &projected, separator: separator) { join, piece in
                    length += join.unicodeScalars.count
                    // Clipped already, so only now moved: nothing from a
                    // file is added to.
                    let base = length
                    for annotation in piece.annotations {
                        annotations.append(LampBookAnnotation(
                            type: annotation.type, start: base + annotation.start, end: base + annotation.end,
                            text: annotation.text, data: annotation.data
                        ))
                    }
                    for reference in piece.footnoteReferences {
                        references.append(LampBookFootnoteReference(id: reference.id, offset: base + reference.offset))
                    }
                    length += piece.text.unicodeScalars.count
                }
                separator = lineSeparator
            }
        }
        return LampBookAnnotatedText(
            text: projected, annotations: annotations, footnoteReferences: references
        )
    }

    /// The text fields of a block, as written, that its lines do not draw:
    /// each taken away in turn, and the block laid out again by the walk.
    /// A figure's children are checked as the walk reads them, by their parts.
    /// One copy for a commentary, which refuses such a field, and a book,
    /// whose figures are warned of (decision 0068).
    static func undrawnFields(
        of object: [String: Any], figures: LampBookDrawnText.Figures, at path: String
    ) -> [(String, String)] {
        func lines(_ value: [String: Any]) -> [[LampBookDrawnText.Field]]? {
            guard let data = try? JSONSerialization.data(withJSONObject: value),
                  let block = try? JSONDecoder().decode(LampBookContentBlock.self, from: data)
            else { return nil }
            return LampBookDrawnText.lines(of: block, figures: figures)
        }
        guard let drawn = lines(object) else { return [] }
        var undrawn: [(String, String)] = []
        for key in ["content", "caption", "title", "subtitle", "notes", "items", "rows", "children", "legend"] {
            guard let value = object[key], holdsSomething(value) else { continue }
            var without = object
            without.removeValue(forKey: key)
            // A figure's children are blocks of their own, each checked; the
            // figure draws them, so they are drawn.
            if key == "children", JSONSupport.string(object["type"]) == "figure" { continue }
            if lines(without) == drawn { undrawn.append(("\(path)/\(key)", key)) }
        }
        return undrawn
    }

    private static func holdsSomething(_ value: Any) -> Bool {
        !(value is NSNull)
            && (value as? String)?.isEmpty != true
            && (value as? [Any])?.isEmpty != true
            && (value as? [String: Any])?.isEmpty != true
    }
}
