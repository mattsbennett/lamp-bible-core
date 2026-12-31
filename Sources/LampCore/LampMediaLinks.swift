import Foundation
import LampModuleKit

/// A writing's or a note's pictures and recordings as a rescue takes them to a
/// new owner, and its words with every link saying what came with them.
struct LampMediaLinks {
    let scope: LampMediaScope
    let old: String
    let new: String
    var copied: [LampExactID: Bool] = [:]
    var missing = Set<LampExactID>()
    var dropped = false
    /// Puts a file with the new owner. Asked once for each name.
    private let place: (String) -> Bool

    init(
        scope: LampMediaScope, old: String, new: String,
        copied: [LampExactID: Bool] = [:], missing: Set<LampExactID> = [], place: @escaping (String) -> Bool
    ) {
        (self.scope, self.old, self.new) = (scope, old, new)
        (self.copied, self.missing, self.place) = (copied, missing, place)
    }

    /// The writing as its new owner has it.
    mutating func copy(
        of writing: LampDevotional, moduleID: String, moduleName: String, title: String? = nil, created: Date?
    ) throws -> LampDevotional {
        // The list first: the words are read by what it kept.
        let json = try copyMetadata(writing.mediaJSON)
        return LampDevotional(
            id: new, moduleID: moduleID, moduleName: moduleName,
            title: title ?? clean(writing.title), subtitle: writing.subtitle.map { clean($0) },
            author: writing.author, date: writing.date, tags: writing.tags, category: writing.category,
            seriesName: writing.seriesName, seriesOrder: writing.seriesOrder, keyScriptures: writing.keyScriptures,
            summary: writing.summary.map { clean($0) }, content: clean(writing.content),
            contentJSON: try cleanBlocks(writing.contentJSON),
            footnotes: writing.footnotes.map { clean($0) }, mediaJSON: json,
            created: created, isEditable: true)
    }

    // Even if the server still holds the picture, it cannot supply
    // it under the rescued item's new owner.
    mutating func copy(_ filename: String) -> Bool {
        let key = LampExactID(filename)
        if let kept = copied[key] { return kept }
        let kept = place(filename)
        copied[key] = kept
        if !kept { dropped = true }
        return kept
    }

    static func entries(_ json: String?) throws -> [[String: Any]] {
        guard let json else { return [] }
        // Written back as they are, and writing an infinity raises.
        guard let rows = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]],
              JSONSerialization.isValidJSONObject(rows) else { throw LampPortableDevotionalMedia.MetadataError.invalidJSON }
        return rows
    }

    static func encode(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
               as: UTF8.self)
    }

    // Retain unknown fields. A portable export can use a legacy URL
    // itself as the metadata ID.
    mutating func copyMetadata(_ json: String?) throws -> String? {
        guard let json else { return nil }
        guard let listed = try? Self.entries(json) else { dropped = true; return nil }
        var kept: [[String: Any]] = []
        for var entry in listed {
            guard let filename = entry["filename"] as? String, copy(filename) else {
                dropped = true
                if let id = entry["id"] as? String { missing.insert(LampExactID(id)) }
                continue
            }
            if scope == .devotional, LampExactID.same(entry["id"] as? String, "lamp-media://\(old)/\(filename)") {
                entry["id"] = "lamp-media://\(new)/\(filename)"
            }
            kept.append(entry)
        }
        return try Self.encode(kept)
    }

    static func fallback(_ caption: Substring) -> String {
        caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "[Picture unavailable]" : String(caption)
    }

    static func removing(_ missing: Set<LampExactID>, from text: String) -> String {
        guard !missing.isEmpty else { return text }
        return text.replacing(#/!?\[([^\]\n]*)\]\(media/([^)]+)\)/#) { match in
            missing.contains(LampExactID(String(match.2))) ? fallback(match.1) : String(match.0)
        }
    }

    static func mapText(_ note: LampVerseNote, json: String?, transform: (String) -> String) -> LampVerseNote {
        LampVerseNote(
            id: note.id, moduleID: note.moduleID, reference: note.reference,
            title: note.title.map(transform), content: transform(note.content), verseReferences: note.verseReferences,
            footnotes: note.footnotes.map {
                LampVerseFootnote(id: $0.id, kind: $0.kind, content: transform($0.content))
            }, mediaJSON: json, lastModified: note.lastModified)
    }

    func cleaned(_ note: LampVerseNote, json: String?) -> LampVerseNote {
        Self.mapText(note, json: json) { Self.removing(missing, from: $0) }
    }

    mutating func clean(_ text: String) -> String {
        let text = Self.removing(missing, from: text)
        guard text.contains("lamp-media://") else { return text }
        // A block's mediaId can itself be a legacy URL.
        let prefix = "lamp-media://\(old)/"
        if text.utf8.starts(with: prefix.utf8) {
            let filename = String(decoding: text.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
            if LampPortableDevotionalMedia.isSafePathComponent(filename) {
                return copy(filename) ? "lamp-media://\(new)/\(filename)" : "[Picture unavailable]"
            }
        }
        return text.replacing(#/(!?)\[([^\]]*)\]\((media/)?lamp-media://([^/)]+)/([^)]+)\)/#) { match in
            guard LampExactID.same(String(match.4), old) else { return String(match.0) }
            guard copy(String(match.5)) else { return Self.fallback(match.2) }
            return "\(match.1)[\(match.2)](\(match.3 ?? "")lamp-media://\(new)/\(match.5))"
        }
    }

    // JSON can escape the slashes in the URL. Rewrite string values
    // without flattening a rich writing into its display Markdown.
    mutating func cleanBlocks(_ json: String?) throws -> String? {
        guard let json, json.contains("lamp-media:") || !missing.isEmpty else { return json }
        guard let blocks = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return clean(json) }
        func rewrite(_ value: Any) -> Any {
            if let text = value as? String { return clean(text) }
            if let array = value as? [Any] { return array.map(rewrite) }
            if let object = value as? [String: Any] { return object.mapValues(rewrite) }
            return value
        }
        return try Self.encode(rewrite(blocks))
    }
}
