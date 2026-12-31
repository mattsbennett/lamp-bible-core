import Foundation
import LampModuleKit

/// A writing's or a note's pictures and recordings as they go to a new owner,
/// and its words with every link saying what came with them.
struct LampMediaLinks {
    let scope: LampMediaScope
    let old: String
    let new: String
    /// For a writing that comes or goes without its library: a link to
    /// another writing's file, or to an ID the list lacks, leads nowhere too.
    /// Otherwise those stay as written.
    let alone: Bool
    var copied: [LampExactID: Bool] = [:]
    var missing = Set<LampExactID>()
    var dropped = false
    /// With `alone`, the file each entry of the list names, by the entry's ID.
    private var filenames: [LampExactID: String] = [:]
    /// With `alone`, the IDs the words link to, as they are in the new list,
    /// and the files or IDs whose links became their captions.
    private(set) var linked = Set<LampExactID>()
    private(set) var unlinked = Set<LampExactID>()
    /// The files, or IDs without one, whose entries left the list.
    private(set) var unlisted = Set<LampExactID>()
    /// Puts a file with the new owner. Asked once for each name.
    private let place: (String) -> Bool

    init(
        scope: LampMediaScope, old: String, new: String, alone: Bool = false,
        copied: [LampExactID: Bool] = [:], missing: Set<LampExactID> = [], place: @escaping (String) -> Bool
    ) {
        (self.scope, self.old, self.new, self.alone) = (scope, old, new, alone)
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
        guard let entries = try? Self.entries(json) else { dropped = true; return nil }
        var kept: [[String: Any]] = []
        for var entry in entries {
            let id = entry["id"] as? String
            // A phone refuses a whole writing for one entry it can't read.
            let isRead = try !alone || !LampMediaReference.list(fromJSON: Self.encode([entry])).isEmpty
            guard isRead, let filename = entry["filename"] as? String, copy(filename) else {
                dropped = true
                if let id { missing.insert(LampExactID(id)) }
                let filename = isRead ? entry["filename"] as? String : nil
                if let id { filenames[LampExactID(id)] = filename }
                unlisted.insert(LampExactID(filename ?? id ?? ""))
                continue
            }
            if let id { filenames[LampExactID(id)] = filename }
            if scope == .devotional, LampExactID.same(id, "lamp-media://\(old)/\(filename)") {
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
        guard !alone else { return cleanAlone(text) }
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

    // MARK: A writing on its own

    private mutating func cleanAlone(_ text: String) -> String {
        // By scalar: a filename can begin with a mark that joins the slash.
        let link = #/(!?)\[([^\]]*)\]\(((?:media/|lamp-media://)[^)]*)\)/#.matchingSemantics(.unicodeScalar)
        return text.replacing(link) { match in
            follow(String(match.3)).map { "\(match.1)[\(match.2)](\($0))" } ?? Self.fallback(match.2)
        }
    }

    /// Where a link leads once its file is with the new owner, or nil where
    /// the file isn't.
    private mutating func follow(_ link: String) -> String? {
        let address = LampPortableDevotionalMedia.withoutTitle(link)
        let id = LampPath.removingPrefix("media/", from: address)
        guard let file = LampPath.removingPrefix("lamp-media://", from: id ?? address) else {
            let key = LampExactID(id ?? address)
            guard let filename = filenames[key], copy(filename) else {
                unlinked.insert(filenames[key].map(LampExactID.init) ?? key)
                return nil
            }
            linked.insert(key)
            return link
        }
        let parts = LampPath.components(file)
        guard parts.count == 2, LampExactID.same(parts[0], old) else {
            unlinked.insert(LampExactID(address))
            return nil
        }
        // Sync and the phone take a name as it is written, so that is tried
        // first and that is how it is left. A title would hold the writing
        // back from sync.
        for name in [parts[1], parts[1].removingPercentEncoding ?? parts[1]] where copy(name) {
            let address = "lamp-media://\(new)/\(name)"
            linked.insert(LampExactID(address))
            return (id == nil ? "" : "media/") + address
        }
        unlinked.insert(LampExactID(parts[1]))
        return nil
    }

    /// A picture's or recording's block, or its caption as a paragraph where
    /// the file isn't kept. A link among a text's annotations that leads
    /// nowhere goes, and leaves its words. Nil takes the object out.
    private mutating func cleanAlone(_ object: [String: Any]) -> [String: Any]? {
        var object = object
        if let id = object["mediaId"] as? String {
            guard let link = follow("media/" + id) else {
                let caption = object["caption"]
                let words = (caption as? [String: Any])?["text"] as? String ?? caption as? String ?? ""
                let shown: [String: Any] = ["text": Self.fallback(words[...])]
                let isBlank = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return ["type": "paragraph", "content": isBlank ? shown : caption as? [String: Any] ?? shown]
            }
            object["mediaId"] = LampPath.removingPrefix("media/", from: link)
        }
        if var data = object["data"] as? [String: Any], let url = data["url"] as? String,
           ["media/", "lamp-media://"].contains(where: { LampPath.removingPrefix($0, from: url) != nil }) {
            guard let link = follow(url) else { return nil }
            data["url"] = link
            object["data"] = data
        }
        return object
    }

    // JSON can escape the slashes in the URL. Rewrite string values
    // without flattening a rich writing into its display Markdown.
    mutating func cleanBlocks(_ json: String?) throws -> String? {
        guard let json, alone || json.contains("lamp-media:") || !missing.isEmpty else { return json }
        guard let blocks = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return clean(json) }
        func rewrite(_ value: Any) -> Any? {
            if let text = value as? String { return clean(text) }
            if let array = value as? [Any] { return array.compactMap(rewrite) }
            if let object = value as? [String: Any] {
                return (alone ? cleanAlone(object) : object)?.compactMapValues(rewrite)
            }
            return value
        }
        return try rewrite(blocks).map(Self.encode)
    }
}
