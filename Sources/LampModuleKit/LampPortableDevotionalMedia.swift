import Foundation

/// Identifies Mac devotional attachments referenced by portable Markdown.
/// The URL remains the media ID so clients can preserve the authored link.
public enum LampPortableDevotionalMedia {
    public struct Reference: Equatable, Sendable {
        public enum Kind: String, Sendable { case image, audio }

        public let id: String
        public let devotionalID: String
        public let filename: String
        public let kind: Kind
        /// What this media belongs to. Devotionals had it to themselves
        /// until notes gained media, and the folder said so in a literal.
        public var scope: LampMediaScope = .devotional

        public var archivePath: String {
            "Media/\(scope.folder)/\(devotionalID)/\(filename)"
        }

        public var mimeType: String { Self.mimeType(of: filename) }

        package static func mimeType(of filename: String) -> String {
            switch filename.lowercased().split(separator: ".").last.map(String.init) {
            case "png": "image/png"
            case "jpg", "jpeg": "image/jpeg"
            case "gif": "image/gif"
            case "webp": "image/webp"
            case "heic": "image/heic"
            case "m4a": "audio/mp4"
            case "mp3": "audio/mpeg"
            case "wav": "audio/wav"
            case "aac": "audio/aac"
            case "ogg": "audio/ogg"
            default: "application/octet-stream"
            }
        }
    }

    public enum ReferenceError: Error, LocalizedError {
        case malformedReference
        case wrongDevotional(String)
        case unsafeFilename(String)

        public var errorDescription: String? {
            switch self {
            case .malformedReference: "A devotional has an invalid lamp-media link."
            case .wrongDevotional(let id): "A devotional references media owned by \(id)."
            case .unsafeFilename(let filename): "Unsafe devotional media filename: \(filename)."
            }
        }
    }

    public enum MetadataError: Error, LocalizedError {
        case invalidJSON
        case duplicateID(String)
        case unsafeFilename(String)

        public var errorDescription: String? {
            switch self {
            case .invalidJSON: "Invalid devotional media metadata."
            case .duplicateID(let id): "Duplicate devotional media ID: \(id)."
            case .unsafeFilename(let filename): "Unsafe devotional media filename: \(filename)."
            }
        }
    }

    /// Append a rich reference without decoding and re-encoding older entries.
    /// Dictionaries for media authored by a newer client keep their unknown fields.
    public static func appending(
        _ reference: LampDevotionalMediaReference,
        to mediaJSON: String?
    ) throws -> String {
        guard isSafePathComponent(reference.filename) else {
            throw MetadataError.unsafeFilename(reference.filename)
        }
        let existing: [[String: Any]]
        if let mediaJSON {
            guard let decoded = try? JSONSerialization.jsonObject(
                with: Data(mediaJSON.utf8)
            ) as? [[String: Any]] else { throw MetadataError.invalidJSON }
            existing = decoded
        } else {
            existing = []
        }
        guard !existing.contains(where: { $0["id"] as? String == reference.id }) else {
            throw MetadataError.duplicateID(reference.id)
        }
        guard let encoded = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(reference)
        ) as? [String: Any] else { throw MetadataError.invalidJSON }
        let combined = existing + [encoded]
        // Writing an infinity raises, which no `try` catches.
        guard JSONSerialization.isValidJSONObject(combined) else { throw MetadataError.invalidJSON }
        let data = try JSONSerialization.data(withJSONObject: combined, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// Read filenames without requiring an older client to understand every
    /// media type or future metadata field. All referenced files still transfer.
    public static func filenames(in mediaJSON: String?) throws -> [String] {
        guard let mediaJSON else { return [] }
        guard let entries = try? JSONSerialization.jsonObject(
            with: Data(mediaJSON.utf8)
        ) as? [[String: Any]] else { throw MetadataError.invalidJSON }
        return try entries.map { entry in
            guard let filename = entry["filename"] as? String else {
                throw MetadataError.invalidJSON
            }
            guard isSafePathComponent(filename) else {
                throw MetadataError.unsafeFilename(filename)
            }
            return filename
        }
    }

    /// The names in a list that can each be a file, for a caller that must
    /// not stop at an entry that names none, or at a list it can't read.
    public static func usableFilenames(in mediaJSON: String?) -> [String] {
        guard let mediaJSON, let entries = try? JSONSerialization.jsonObject(
            with: Data(mediaJSON.utf8)
        ) as? [Any] else { return [] }
        return entries.compactMap { ($0 as? [String: Any])?["filename"] as? String }.filter(isSafePathComponent)
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"(!?)\[[^\]]*\]\((lamp-media://([^)]*))\)"#
    )

    /// The folder one owner's media is kept in, inside a library.
    public static func folderURL(
        rootURL: URL, scope: LampMediaScope, ownerID: String
    ) -> URL? {
        guard isSafePathComponent(ownerID) else { return nil }
        return rootURL
            .appendingPathComponent("Media", isDirectory: true)
            .appendingPathComponent(scope.folder, isDirectory: true)
            .appendingPathComponent(ownerID, isDirectory: true)
    }

    public static func isSafePathComponent(_ value: String) -> Bool {
        LampPath.isComponent(value) && (value as NSString).lastPathComponent == value
    }

    public static func iOSRemotePath(
        moduleID: String, devotionalID: String, filename: String
    ) throws -> String {
        try remotePath(
            scope: .devotional, moduleID: moduleID, ownerID: devotionalID, filename: filename
        )
    }

    /// Where a client publishes one piece of media. The same shape for every
    /// scope, so a note's media syncs the way a devotional's does.
    public static func remotePath(
        scope: LampMediaScope, moduleID: String, ownerID: String, filename: String
    ) throws -> String {
        guard isSafePathComponent(moduleID),
              isSafePathComponent(ownerID),
              isSafePathComponent(filename) else {
            throw ReferenceError.unsafeFilename(filename)
        }
        return "\(scope.remoteDirectory)/\(moduleID)/\(ownerID)/\(filename)"
    }

    /// Resolve both the legacy Mac URL and iOS's metadata-backed media ID in
    /// a portable library. Unknown or unsafe links stay unchanged.
    public static func libraryURL(
        for link: URL,
        rootURL: URL,
        devotionalID: String?,
        references: [LampMediaReference],
        scope: LampMediaScope = .devotional
    ) -> URL {
        let owner: String
        let filename: String
        if link.scheme == "lamp-media" {
            owner = link.host ?? ""
            filename = link.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else if link.scheme == nil, let id = LampPath.removingPrefix("media/", from: link.path),
                  let devotionalID, let reference = references.first(where: { $0.id == id }) {
            owner = devotionalID
            filename = reference.filename
        } else {
            return link
        }
        guard isSafePathComponent(owner), isSafePathComponent(filename) else { return link }
        return rootURL
            .appendingPathComponent("Media", isDirectory: true)
            .appendingPathComponent(scope.folder, isDirectory: true)
            .appendingPathComponent(owner, isDirectory: true)
            .appendingPathComponent(filename)
    }

    /// TipTap uses `media/id` internally. Keep rich iOS IDs unchanged when
    /// saving, and restore legacy Mac URLs only for filename-based links.
    public static func editorMarkdown(from portableMarkdown: String) -> String {
        portableMarkdown.replacingOccurrences(
            of: #"lamp-media://[^/)\s]+/"#,
            with: "media/",
            options: .regularExpression
        )
    }

    public static func portableMarkdown(
        from editorMarkdown: String,
        devotionalID: String,
        richMediaIDs: Set<String>
    ) -> String {
        let pattern = try! NSRegularExpression(pattern: #"\]\(media/([^)]+)\)"#)
        var portable = editorMarkdown
        let matches = pattern.matches(
            in: editorMarkdown,
            range: NSRange(editorMarkdown.startIndex..<editorMarkdown.endIndex, in: editorMarkdown)
        )
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: portable) else { continue }
            // The capture can begin inside the slash's grapheme.
            let id = (editorMarkdown as NSString).substring(with: match.range(at: 1))
            guard !richMediaIDs.contains(id) else { continue }
            portable.replaceSubrange(
                fullRange, with: "](lamp-media://\(devotionalID)/\(id))"
            )
        }
        return portable
    }

    /// Mac's personal export wraps authored Markdown in one unannotated
    /// paragraph. Rich blocks keep their structured representation.
    public static func plainMarkdown(from contentJSON: String) -> String? {
        guard let data = contentJSON.data(using: .utf8),
              let blocks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              blocks.count == 1,
              blocks[0].count == 2,
              blocks[0]["type"] as? String == "paragraph",
              let content = blocks[0]["content"] as? [String: Any],
              content.count == 1 else { return nil }
        return content["text"] as? String
    }

    public static func references(in markdown: String, devotionalID: String) throws -> [Reference] {
        let range = NSRange(markdown.startIndex..<markdown.endIndex, in: markdown)
        let matches = pattern.matches(in: markdown, range: range)
        var references: [Reference] = []
        for match in matches { try read(match, of: markdown, devotionalID: devotionalID, into: &references) }
        return references
    }

    /// The link `references` stops at, as written.
    public static func firstUnreadableLink(in markdown: String, devotionalID: String) -> String? {
        var references: [Reference] = []
        for match in pattern.matches(in: markdown, range: NSRange(markdown.startIndex..<markdown.endIndex, in: markdown)) {
            do {
                try read(match, of: markdown, devotionalID: devotionalID, into: &references)
            } catch {
                return (markdown as NSString).substring(with: match.range(at: 2))
            }
        }
        return nil
    }

    /// The filename at the end of a link, without the link's title.
    public static func filename(inLink link: String) -> String? {
        guard let rest = LampPath.removingPrefix("lamp-media://", from: withoutTitle(link)) else { return nil }
        let parts = LampPath.components(rest)
        guard parts.count > 1, let name = parts.last, !name.isEmpty else { return nil }
        return name.removingPercentEncoding ?? name
    }

    /// The first link to one of this writing's own files that has a title,
    /// as written. `references` takes the title for part of the filename.
    public static func firstTitledLink(in markdown: String, devotionalID: String) -> String? {
        let text = markdown as NSString
        return pattern.matches(in: markdown, range: NSRange(location: 0, length: text.length)).lazy
            .map { text.substring(with: $0.range(at: 2)) }
            .first { withoutTitle($0) != $0 && !ownReferences(in: "[](\($0))", devotionalID: devotionalID).isEmpty }
    }

    private static func read(
        _ match: NSTextCheckingResult, of markdown: String, devotionalID: String, into references: inout [Reference]
    ) throws {
        guard let urlRange = Range(match.range(at: 2), in: markdown) else {
            throw ReferenceError.malformedReference
        }
        let parts = LampPath.components((markdown as NSString).substring(with: match.range(at: 3)))
        guard let id = parts.first, parts.count > 1 else { throw ReferenceError.malformedReference }
        let filename = parts.dropFirst().joined(separator: "/")
        guard id == devotionalID else { throw ReferenceError.wrongDevotional(id) }
        guard isSafePathComponent(filename) else {
            throw ReferenceError.unsafeFilename(filename)
        }
        let reference = Reference(
            id: String(markdown[urlRange]),
            devotionalID: id,
            filename: filename,
            kind: match.range(at: 1).length == 1 ? .image : .audio
        )
        if let prior = references.first(where: { $0.id == reference.id }) {
            guard prior.kind == reference.kind else { throw ReferenceError.malformedReference }
        } else {
            references.append(reference)
        }
    }

    package static func withoutTitle(_ link: String) -> String {
        linkTitle.stringByReplacingMatches(
            in: link, range: NSRange(location: 0, length: (link as NSString).length), withTemplate: ""
        )
    }

    private static let linkTitle = try! NSRegularExpression(pattern: #"\s+("[^"]*"|'[^']*')\s*$"#)

    /// The links that name this writing's own files. Any other is left out,
    /// not refused: `references(in:devotionalID:)` is the check. A title
    /// after the address is no part of the filename.
    public static func ownReferences(in markdown: String, devotionalID: String) -> [Reference] {
        guard isSafePathComponent(devotionalID) else { return [] }
        let text = markdown as NSString
        var references: [Reference] = []
        for match in pattern.matches(in: markdown, range: NSRange(location: 0, length: text.length)) {
            let link = withoutTitle(text.substring(with: match.range(at: 2)))
            let parts = LampPath.components(String(link.dropFirst("lamp-media://".count)))
            guard parts.count == 2, parts[0] == devotionalID, isSafePathComponent(parts[1]),
                  !references.contains(where: { $0.id == link }) else { continue }
            references.append(Reference(
                id: link, devotionalID: devotionalID, filename: parts[1],
                kind: match.range(at: 1).length == 1 ? .image : .audio
            ))
        }
        return references
    }
}
