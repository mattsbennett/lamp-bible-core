import Foundation

/// A stored commentary unit's body, read from its row: the one statement of
/// which column a 2.3 unit's blocks stand in for, and what a reader draws of
/// the row, in order.
///
/// A unit whose body is blocks stores them in `blocks_json`, and an older
/// reader's copy of them (`LampCommentaryBlocks.Body.legacy`) in the column
/// that reader shows that kind of unit by: a section's introduction, any
/// other unit's commentary. The compiler writes the copy there by this
/// statement, and a reader that draws blocks leaves that column out by it,
/// so the two cannot come to disagree. Left to each reader, each app would
/// choose the column, and one that chose another would draw the note's
/// words twice, and leave out a column the row holds.
public enum LampCommentaryStoredBody {
    /// A unit's text columns, in the order a reader draws them.
    public enum Column: String, CaseIterable, Sendable {
        case introduction = "introduction_json"
        case translation = "translation_json"
        case commentary = "commentary_json"
    }

    /// One thing a reader draws of a unit: a column's annotated text as
    /// stored, or the unit's blocks.
    public enum Part: Equatable, Sendable {
        case text(Column, String)
        case blocks([LampBookContentBlock])
    }

    /// The column a unit's blocks are projected into, and stand where: an
    /// older reader shows a section by its introduction, and any other unit
    /// by its commentary.
    public static func projectionColumn(unitType: String) -> Column {
        unitType == "section" ? .introduction : .commentary
    }

    /// What a reader draws of a stored row, in order. Where the row has
    /// blocks they take the place of the column they are projected into,
    /// which holds only their copy for an older reader: drawn as well, the
    /// note would be read twice. Every other column given is a part as
    /// stored. The blocks are read as a book section's are, one at a time,
    /// so one a reader cannot decode is left out, not the body. Where none
    /// that is left draws anything — `blocks_json` malformed, every block
    /// one this reader cannot decode, or only blocks of a type it does not
    /// know and no content — the column's copy is drawn instead: the
    /// import check reads a file's columns, not its blocks, so such a row
    /// can reach a device, and drawn as its blocks it showed nothing.
    /// Found by Codex, twice.
    public static func parts(
        unitType: String,
        blocksJSON: String?,
        introductionJSON: String?,
        translationJSON: String?,
        commentaryJSON: String?
    ) -> [Part] {
        let projected = blocksJSON.map { _ in projectionColumn(unitType: unitType) }
        let blocks = drawnBlocks(blocksJSON: blocksJSON)
        var parts: [Part] = []
        for (column, json) in [(Column.introduction, introductionJSON), (.translation, translationJSON), (.commentary, commentaryJSON)] {
            if column == projected, let blocks {
                parts.append(.blocks(blocks))
            } else if let json {
                parts.append(.text(column, json))
            }
        }
        return parts
    }

    /// The blocks `parts` draws of a row's `blocks_json`, each one that
    /// decodes, or nil where none of them draws anything and the row's text
    /// is drawn instead. A body that is one empty paragraph is nil, and one
    /// that is an uncaptioned picture is not.
    public static func drawnBlocks(blocksJSON: String?) -> [LampBookContentBlock]? {
        guard let blocksJSON else { return nil }
        let blocks = LampPortableBookJSON.decodeArray(blocksJSON, as: LampBookContentBlock.self).items
        return blocks.contains(where: draws) ? blocks : nil
    }

    /// The kinds of block a reader draws, as the schemas list them
    /// (`LampCommentaryBlocks.blockTypes`). Each is decided in `draws`, with
    /// no default, so a kind added here does not build until it is.
    enum BlockKind: String, CaseIterable, Sendable {
        case paragraph, heading, blockquote, list, table, image, audio, figure
        case thematicBreak = "thematic-break"
    }

    /// Whether a reader that draws blocks shows anything of one, decided for
    /// each kind by what both apps' block views draw for it, not by whether
    /// it has text: read by its text, a divider, which both draw as a rule,
    /// drew nothing, as a picture in a figure had before it (found by
    /// Codex).
    ///
    /// - A divider, a picture and a recording draw on their own: the apps
    ///   draw a rule, or the media, or a placeholder where the media is
    ///   missing.
    /// - A paragraph, a heading and a quotation draw their content, as does
    ///   a block of a kind no reader knows, which both draw as a paragraph.
    /// - A list draws if it has an item: each draws its marker, words or
    ///   none.
    /// - A table draws if it has a cell, which both draw as a ruled box,
    ///   words or none, or a legend entry with a title, which is its key.
    /// - A figure draws if a part draws: its title, second line, caption, a
    ///   note, a legend entry with a title, or a child, read as its kind. A
    ///   figure with none of those parts draws its stored content, as the
    ///   phone draws one; the Mac draws nothing there.
    static func draws(_ block: LampBookContentBlock) -> Bool {
        guard let kind = BlockKind(rawValue: block.type) else { return block.content.map(partDraws) ?? false }
        switch kind {
        case .thematicBreak, .image, .audio:
            return true
        case .paragraph, .heading, .blockquote:
            return block.content.map(partDraws) ?? false
        case .list:
            return !block.items.isEmpty
        case .table:
            return block.rows.contains { !$0.cells.isEmpty } || block.legend.contains { !$0.title.isEmpty }
        case .figure:
            let heads = [block.title, block.subtitle, block.caption].compactMap { $0?.annotatedText }
            let keyed = block.legend.contains { !$0.title.isEmpty }
            if heads.isEmpty, block.notes.isEmpty, block.children.isEmpty, !keyed {
                return block.content.map(partDraws) ?? false
            }
            return keyed || heads.contains(where: partDraws) || block.notes.contains(where: partDraws)
                || block.children.contains(where: draws)
        }
    }

    /// Whether one text a block draws shows anything: words, a footnote
    /// marker, a marker the resolver draws on no words (a page named), or a
    /// media span naming its media. The Mac's figure parts read a part by
    /// this rule, the page marker asked of the same resolver. A book commit
    /// in review states it for a part as `LampBookDrawnText.drawsContentInstead`;
    /// once both are on main, this can be that.
    static func partDraws(_ text: LampBookAnnotatedText) -> Bool {
        if text.text.contains(where: { !$0.isWhitespace }) || !text.footnoteReferences.isEmpty { return true }
        guard !text.annotations.isEmpty else { return false }
        if text.annotations.contains(where: { $0.type == "media" && !($0.data?.mediaID?.isEmpty ?? true) }) { return true }
        return String(LampBookTextResolver.resolve(text, footnoteNumbers: [:]).characters).contains { !$0.isWhitespace }
    }

    /// The notes a row carries, read as a book section's are: one at a
    /// time, so a note a reader cannot decode is left out, not the rest.
    /// Each note's words set in a legacy font encoding are read as their
    /// Unicode first (`LampEncodedSpans`): the book model keeps neither
    /// field, so an NIC note showed its Accordance spelling. Found by Codex.
    public static func notes(footnotesJSON: String?) -> [LampBookFootnote] {
        guard let json = footnotesJSON,
              let values = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any] else {
            return LampPortableBookJSON.decodeArray(footnotesJSON, as: LampBookFootnote.self).items
        }
        let read = values.map { value -> Any in
            guard var note = value as? [String: Any], let content = note["content"] as? [String: Any] else { return value }
            note["content"] = LampEncodedSpans.decoded(content)
            return note
        }
        guard let data = try? JSONSerialization.data(withJSONObject: read) else {
            return LampPortableBookJSON.decodeArray(footnotesJSON, as: LampBookFootnote.self).items
        }
        return LampPortableBookJSON.decodeArray(String(decoding: data, as: UTF8.self), as: LampBookFootnote.self).items
    }
}
