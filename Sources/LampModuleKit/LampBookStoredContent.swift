import Foundation

/// A book section's content as the compiler stores it: each block as
/// written, but a figure's `content`, which is the compiler's.
///
/// Today's book readers know no figures, and draw a block of a type they do
/// not know as its `content` (iOS `BookModuleView`, Mac `BookModulesView`);
/// search reads a section as they draw it (`LampBookDrawnText`, with
/// `.asContent`). So a figure is stored with its own words projected there —
/// its title, subtitle and caption, each child, its notes and legend, as a
/// reader that knows figures draws them (`.asParts`) — and a reader of
/// either kind, and search, read one figure (decision 0068). The parts are
/// the one source: a `content` the author gave beside them is replaced, as
/// two truths would draw one figure two ways.
///
/// The inspector calls this too, and tells an author what it finds, so a
/// build and an inspection judge one stored figure.
enum LampBookStoredContent {
    /// What storing a block finds, at its index in the content.
    struct Finding: Equatable {
        let index: Int
        let message: String
    }

    static let replacedContent = "A figure's content is written from its parts when the book is built, so the content given here is not kept."
    static let unreadable = "Readers cannot read this figure, and leave it out: it is stored as written."

    /// The content, its figures' words projected into their `content`, and
    /// what storing it found. Every other block, and every other key of a
    /// figure, is kept as written; a figure with no words to show stores no
    /// `content`. Storing what this stored changes nothing.
    static func blocks(_ content: [Any]) -> (stored: [Any], findings: [Finding]) {
        var stored = content
        var findings: [Finding] = []
        for (index, raw) in content.enumerated() {
            guard var figure = raw as? [String: Any], figure["type"] as? String == "figure" else { continue }
            let given = figure.removeValue(forKey: "content")
            // The model reads each field on its own, a malformed one absent,
            // so a figure with a type decodes; were one not to, readers
            // could not draw it either, and it is kept as written.
            guard let data = try? JSONSerialization.data(withJSONObject: figure),
                  let decoded = try? JSONDecoder().decode(LampBookContentBlock.self, from: data)
            else {
                findings.append(Finding(index: index, message: unreadable))
                continue
            }
            let projected = LampBookDrawnText.projection(of: [decoded], figures: .asParts, mediaPoints: true)
            // Empty only with nothing a reader draws: a page or footnote
            // marker in empty text is drawn, and its note opened. Found by
            // Codex.
            let words = projected == LampBookAnnotatedText(text: "") ? nil : projected
            // Told whenever what was given is not what is stored, one that
            // cannot be read as a text too. Found by Codex.
            // Compared as stored, encoded: a string equals another in a
            // different normal form, whose offsets cover other letters, and
            // a malformed field read is no field written. Found by Codex.
            let encoded = words.flatMap { try? Self.encoder.encode($0) }
            if let given, !(given is NSNull) {
                let read = Self.annotatedText(given).flatMap { try? Self.encoder.encode($0) }
                // And one holding a key no text reads, which is lost with it
                // though its words match. Found by Codex.
                let unread = !LampBookUnread.paths(in: given, as: LampBookAnnotatedText.self).isEmpty
                if read == nil || read != encoded || unread {
                    findings.append(Finding(index: index, message: replacedContent))
                }
            }
            if let encoded, let object = try? JSONSerialization.jsonObject(with: encoded) {
                figure["content"] = object
            }
            stored[index] = figure
        }
        return (stored, findings)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static func annotatedText(_ value: Any) -> LampBookAnnotatedText? {
        guard JSONSerialization.isValidJSONObject(["v": value]),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        else { return nil }
        return try? JSONDecoder().decode(LampBookAnnotatedText.self, from: data)
    }
}
