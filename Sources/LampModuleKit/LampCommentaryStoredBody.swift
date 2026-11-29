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
        var parts: [Part] = []
        for (column, json) in [(Column.introduction, introductionJSON), (.translation, translationJSON), (.commentary, commentaryJSON)] {
            if column == projected, let blocksJSON,
               case let blocks = LampPortableBookJSON.decodeArray(blocksJSON, as: LampBookContentBlock.self).items,
               blocks.contains(where: draws) {
                parts.append(.blocks(blocks))
            } else if let json {
                parts.append(.text(column, json))
            }
        }
        return parts
    }

    /// Whether a reader that draws blocks shows anything of one: a picture
    /// or a recording, or any words or marks its lines give, as the one walk
    /// over a block's type lays them out. A block of a type no reader knows
    /// is drawn by its content, so one with content counts.
    private static func draws(_ block: LampBookContentBlock) -> Bool {
        if block.type == "image" || block.type == "audio" { return true }
        return LampBookDrawnText.lines(of: block, figures: .asParts).joined().contains { field in
            !field.text.text.isEmpty || !field.text.annotations.isEmpty || !field.text.footnoteReferences.isEmpty
        }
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
