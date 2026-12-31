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
    /// With `alone`, each entry of the list by its ID as it came: its ID in
    /// the new list, and its file where that can be read.
    private var entries: [LampExactID: (id: String, filename: String?)] = [:]
    /// With `alone`, the new list, and an ID in it for each of its files.
    private var kept: [[String: Any]] = []
    private var ids: [LampExactID: String] = [:]
    private var made = 0
    /// With `alone`, the IDs the words link to, as they are in the new list,
    /// and the files or IDs whose links lead nowhere.
    private(set) var linked = Set<LampExactID>()
    private(set) var unlinked = Set<LampExactID>()
    /// The files, or IDs without one, whose entries left the list.
    private(set) var unlisted = Set<LampExactID>()
    /// With `alone`, the ID to list each file under, where not a plain one.
    private let naming: ((String) -> String)?
    /// Puts a file with the new owner. Asked once for each name.
    private let place: (String) -> Bool

    init(
        scope: LampMediaScope, old: String, new: String, alone: Bool = false,
        copied: [LampExactID: Bool] = [:], missing: Set<LampExactID> = [],
        naming: ((String) -> String)? = nil, place: @escaping (String) -> Bool
    ) {
        (self.scope, self.old, self.new, self.alone) = (scope, old, new, alone)
        (self.copied, self.missing, self.naming, self.place) = (copied, missing, naming, place)
    }

    /// The writing as its new owner has it.
    mutating func copy(
        of writing: LampDevotional, moduleID: String, moduleName: String, title: String? = nil, created: Date?
    ) throws -> LampDevotional {
        // The list first: the words are read by what it kept.
        let json = try copyMetadata(writing.mediaJSON)
        var (content, blocks) = (writing.content, try cleanBlocks(writing.contentJSON))
        if alone, let cleaned = blocks {
            // As sync reads the two back.
            content = LampPortableDevotionalContent.plainText(from: cleaned) ?? ""
            if !LampPortableDevotionalContent.isStructured(cleaned) { blocks = nil }
        } else {
            content = clean(content)
        }
        return LampDevotional(
            id: new, moduleID: moduleID, moduleName: moduleName,
            title: title ?? clean(writing.title), subtitle: writing.subtitle.map { clean($0) },
            author: writing.author, date: writing.date, tags: writing.tags, category: writing.category,
            seriesName: writing.seriesName, seriesOrder: writing.seriesOrder, keyScriptures: writing.keyScriptures,
            summary: writing.summary.map { clean($0) }, content: content, contentJSON: blocks,
            // The list last: with `alone`, reading the words can add to it.
            footnotes: writing.footnotes.map { clean($0) }, mediaJSON: try alone && !kept.isEmpty ? Self.encode(kept) : json,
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
        // Before any is made, so none is made twice.
        if alone { for id in listed.compactMap({ $0["id"] as? String }) { entries[LampExactID(id)] = (id, nil) } }
        var kept: [[String: Any]] = []
        for var entry in listed {
            let id = entry["id"] as? String
            // A phone refuses a whole writing for one entry it can't read.
            let isRead = try !alone || !LampMediaReference.list(fromJSON: Self.encode([entry])).isEmpty
            guard isRead, let filename = entry["filename"] as? String, copy(filename) else {
                dropped = true
                if let id { missing.insert(LampExactID(id)) }
                let filename = isRead ? entry["filename"] as? String : nil
                if let id { entries[LampExactID(id)] = (id, filename) }
                unlisted.insert(LampExactID(filename ?? id ?? ""))
                continue
            }
            if alone, let id {
                let listedAs = naming?(filename)
                    ?? (LampPath.removingPrefix("lamp-media://", from: id) == nil ? id : newID())
                entry["id"] = listedAs
                entries[LampExactID(id)] = (listedAs, filename)
                if ids[LampExactID(filename)] == nil { ids[LampExactID(filename)] = listedAs }
            } else if scope == .devotional, LampExactID.same(id, "lamp-media://\(old)/\(filename)") {
                entry["id"] = "lamp-media://\(new)/\(filename)"
            }
            kept.append(entry)
        }
        if alone { self.kept = kept }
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
        guard text.contains("](") else { return text }
        var unread: [String] = []
        let cleaned = LampWritingImport.replacing(LampWritingImport.mediaLink, in: text, between: { unread.append($0) }) {
            isImage, label, target in
            guard let address = follow(target, isImage: isImage) else { return .whole(Self.fallback(label[...])) }
            return address == target ? nil : .target(address)
        }
        // A link left unfinished keeps its words. Its file goes with them, or
        // counts as missing.
        for words in unread {
            for rest in words.components(separatedBy: "](").dropFirst() {
                let address = rest.drop { $0.isWhitespace || $0 == "<" }.prefix { !$0.isWhitespace && !")>\"".contains($0) }
                if ["media/", "lamp-media://"].contains(where: { LampPath.removingPrefix($0, from: String(address)) != nil }) {
                    _ = follow(String(address), isImage: true)
                }
            }
        }
        return cleaned
    }

    /// Where a link leads once its file is with the new owner, or nil where
    /// the file isn't. Always by an ID in the list: a phone up to 2.0.0 gives
    /// a writing it opens a new ID, and mends the addresses that hold the old
    /// one in its Markdown alone.
    private mutating func follow(_ link: String, isImage: Bool) -> String? {
        let written = LampPath.removingPrefix("media/", from: link) ?? link
        let untitled = LampPortableDevotionalMedia.withoutTitle(written)
        let readings = [written, untitled, untitled.removingPercentEncoding ?? untitled]
        for reading in readings {
            guard let entry = entries[LampExactID(reading)] else { continue }
            guard let filename = entry.filename, copy(filename) else {
                unlinked.insert(LampExactID(entry.filename ?? reading))
                return nil
            }
            linked.insert(LampExactID(entry.id))
            // As written, where that is how the ID is spelled.
            return LampExactID.same(entry.id, written) ? link : "media/" + entry.id
        }
        let names = readings.compactMap { reading -> String? in
            let parts = LampPath.removingPrefix("lamp-media://", from: reading).map(LampPath.components) ?? []
            return parts.count == 2 && LampExactID.same(parts[0], old) ? parts[1] : nil
        }
        for name in names where copy(name) {
            let id = ids[LampExactID(name)] ?? list(name, isImage: isImage)
            linked.insert(LampExactID(id))
            return "media/" + id
        }
        unlinked.insert(LampExactID(names.last ?? untitled))
        return nil
    }

    /// Lists a file the words name by its address alone.
    private mutating func list(_ filename: String, isImage: Bool) -> String {
        let id = naming?(filename) ?? newID()
        let mimeType = LampPortableDevotionalMedia.Reference.mimeType(of: filename)
        let isImage = mimeType.hasPrefix("image/") || isImage && !mimeType.hasPrefix("audio/")
        ids[LampExactID(filename)] = id
        kept.append(["id": id, "type": isImage ? "image" : "audio", "filename": filename, "mimeType": mimeType])
        return id
    }

    private mutating func newID() -> String {
        repeat { made += 1 } while entries[LampExactID("media-\(made)")] != nil
        return "media-\(made)"
    }

    /// A picture's or recording's block, or its caption as a paragraph where
    /// the file isn't kept. A link among a text's annotations that leads
    /// nowhere goes, and leaves its words. Nil takes the object out.
    private mutating func cleanAlone(_ object: [String: Any]) -> [String: Any]? {
        var object = object
        if let id = object["mediaId"] as? String {
            guard let link = follow("media/" + id, isImage: object["type"] as? String != "audio") else {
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
            guard let link = follow(url, isImage: false) else { return nil }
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
