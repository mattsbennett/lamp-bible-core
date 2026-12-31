import Foundation
import LampModuleKit

/// A writing as it comes or goes without its library: listing the pictures and
/// recordings of its own that its words and blocks lead to, and no others. A
/// link or block that leads to none it can have becomes its caption.
struct LampPortableWriting {
    private(set) var writing: LampDevotional
    /// The files it leads to, by name, in reading order.
    private(set) var files: [String] = []
    private var went = Set<LampExactID>()
    /// The files it names and can't have, or their IDs or links.
    private(set) var missing = Set<LampExactID>()

    private let old: String
    /// The ID to list a file under, where it isn't to be a plain one.
    private let naming: ((String) -> String)?
    /// Whether it can have a file, asked once for each name.
    private let has: (String) -> Bool
    private var had: [LampExactID: Bool] = [:]
    /// Each entry of the list it came with by its ID, and nil for one that
    /// can't be read. The first with an ID is the one that is shown.
    private var entries: [LampExactID: [String: Any]?] = [:]
    /// Those by their files, for a link to a file by its name.
    private var byName: [LampExactID: [String: Any]] = [:]
    private var list: [[String: Any]] = []
    /// The ID each entry has in the new list, by the one it came with.
    private var listed: [LampExactID: String] = [:]
    private var made = 0

    /// `id` is the writing's own from here on, and `writing.id` the one its
    /// links were made with.
    init(
        _ writing: LampDevotional, id: String, moduleID: String, moduleName: String, created: Date?,
        naming: ((String) -> String)? = nil, has: @escaping (String) -> Bool
    ) throws {
        (self.writing, old, self.naming, self.has) = (writing, writing.id, naming, has)
        for entry in (try? LampMediaLinks.entries(writing.mediaJSON)) ?? [] {
            guard let key = (entry["id"] as? String).map(LampExactID.init) else { continue }
            // A phone refuses a whole writing for one entry it can't read.
            guard let name = entry["filename"] as? String,
                  try !LampMediaReference.list(fromJSON: LampMediaLinks.encode([entry])).isEmpty else {
                if entries[key] == nil { entries[key] = .some(nil) }
                continue
            }
            guard entries[key] ?? nil == nil else { continue }
            entries[key] = entry
            if byName[LampExactID(name)] == nil { byName[LampExactID(name)] = entry }
        }
        var (content, blocks) = (writing.content, try clean(blocks: writing.contentJSON))
        if let cleaned = blocks {
            // As sync reads the two back.
            content = LampPortableDevotionalContent.plainText(from: cleaned) ?? ""
            if cleaned == "[]" || !LampPortableDevotionalContent.isStructured(cleaned) { blocks = nil }
        } else {
            content = clean(content)
        }
        let (title, subtitle) = (clean(writing.title), writing.subtitle.map { clean($0) })
        let (summary, footnotes) = (writing.summary.map { clean($0) }, writing.footnotes.map { clean($0) })
        self.writing = LampDevotional(
            id: id, moduleID: moduleID, moduleName: moduleName, title: title, subtitle: subtitle,
            author: writing.author, date: writing.date, tags: writing.tags, category: writing.category,
            seriesName: writing.seriesName, seriesOrder: writing.seriesOrder, keyScriptures: writing.keyScriptures,
            summary: summary, content: content, contentJSON: blocks, footnotes: footnotes,
            mediaJSON: list.isEmpty ? nil : try LampMediaLinks.encode(list),
            created: created, lastModified: writing.lastModified, isEditable: true)
    }

    private mutating func clean(_ text: String) -> String {
        LampMarkdownLinks.replacing(in: text) { isImage, _, target, _ in
            guard Self.isMedia(target) else { return nil }
            return follow(target, isImage: isImage).map(LampMarkdownLinks.Replacement.address)
                ?? .words(ifBlank: LampMediaLinks.fallback(""))
        }
    }

    private static func isMedia(_ address: String) -> Bool {
        ["media/", "lamp-media://"].contains { LampPath.removingPrefix($0, from: address) != nil }
    }

    /// Where a link leads now, or nil where it has no file. Always by an ID in
    /// the list: a phone up to 2.0.0 gives a writing it opens a new ID, and
    /// mends the addresses that hold the old one in its Markdown alone.
    private mutating func follow(_ link: String, isImage: Bool) -> String? {
        let written = LampPath.removingPrefix("media/", from: link) ?? link
        let readings = [written, written.removingPercentEncoding ?? written]
        for reading in readings {
            if let entry = entries[LampExactID(reading)] { return carry(entry, orElse: reading) }
        }
        let names = readings.compactMap { reading -> String? in
            let parts = LampPath.removingPrefix("lamp-media://", from: reading).map(LampPath.components) ?? []
            return parts.count == 2 && LampExactID.same(parts[0], old) ? parts[1] : nil
        }
        guard let name = names.first(where: { has(file: $0) }) else { return carry(nil, orElse: names.last ?? written) }
        if let entry = byName[LampExactID(name)] { return carry(entry, orElse: name) }
        // Named by its address alone, and so not listed.
        let mimeType = LampPortableDevotionalMedia.Reference.mimeType(of: name)
        let isPicture = mimeType.hasPrefix("image/") || isImage && !mimeType.hasPrefix("audio/")
        let entry = ["id": written, "type": isPicture ? "image" : "audio", "filename": name, "mimeType": mimeType]
        byName[LampExactID(name)] = entry
        return carry(entry, orElse: name)
    }

    /// Lists an entry whose file it can have, and gives the link to it.
    private mutating func carry(_ entry: [String: Any]?, orElse reading: String) -> String? {
        guard var entry, let id = entry["id"] as? String, let name = entry["filename"] as? String, has(file: name) else {
            missing.insert(LampExactID(entry?["filename"] as? String ?? reading))
            return nil
        }
        if let id = listed[LampExactID(id)] { return "media/" + id }
        let isPlain = id.utf8.count <= 128 && id.wholeMatch(of: #/[A-Za-z0-9._\-]+/#) != nil
        let new = naming?(name) ?? (isPlain ? id : newID())
        entry["id"] = new
        listed[LampExactID(id)] = new
        list.append(entry)
        if went.insert(LampExactID(name)).inserted { files.append(name) }
        return "media/" + new
    }

    private mutating func has(file name: String) -> Bool {
        if let known = had[LampExactID(name)] { return known }
        let has = has(name)
        had[LampExactID(name)] = has
        return has
    }

    private mutating func newID() -> String {
        repeat { made += 1 } while entries[LampExactID("media-\(made)")] != nil
        return "media-\(made)"
    }

    // MARK: Blocks

    private mutating func clean(blocks json: String?) throws -> String? {
        guard let json else { return nil }
        guard let blocks = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return clean(json) }
        func rewrite(_ value: Any) -> Any? {
            if let text = value as? String { return clean(text) }
            if let array = value as? [Any] { return array.compactMap(rewrite) }
            if let object = value as? [String: Any] { return clean(object: object)?.compactMapValues(rewrite) }
            return value
        }
        return try rewrite(blocks).map(LampMediaLinks.encode)
    }

    /// A picture's or recording's block, or its caption as a paragraph where
    /// the file isn't had. A link among a text's annotations that leads
    /// nowhere goes, and leaves its words. Nil takes the object out.
    private mutating func clean(object: [String: Any]) -> [String: Any]? {
        var object = object
        // The phone reads no text but one in an object.
        for key in ["content", "caption"] { if let text = object[key] as? String { object[key] = ["text": text] } }
        if let id = object["mediaId"] as? String {
            guard let link = follow("media/" + id, isImage: object["type"] as? String != "audio") else {
                let caption = object["caption"] as? [String: Any]
                let words = caption?["text"] as? String ?? ""
                let isBlank = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let unavailable: [String: Any] = ["text": LampMediaLinks.fallback("")]
                return ["type": "paragraph", "content": isBlank ? unavailable : caption ?? unavailable]
            }
            object["mediaId"] = LampPath.removingPrefix("media/", from: link)
        }
        if var data = object["data"] as? [String: Any], let url = data["url"] as? String, Self.isMedia(url) {
            guard let link = follow(url, isImage: false) else { return nil }
            data["url"] = link
            object["data"] = data
        }
        return object
    }
}

extension LampDevotional {
    /// Whether its words show pictures or recordings of its own, which
    /// Markdown leaves behind. Its list alone doesn't say: a picture taken
    /// out of the words stays listed.
    public var showsMedia: Bool {
        (try? LampPortableWriting(self, id: id, moduleID: moduleID, moduleName: moduleName, created: created) { _ in true })?
            .files.isEmpty == false
    }
}
