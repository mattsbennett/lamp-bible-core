import Foundation
import LampModuleKit

/// A module deleted on another device contained local work that had not
/// synced. The app names the module and the destination when showing this.
public struct LampRescueNotice: Identifiable, Codable, Equatable, Sendable {
    /// Stable across launches. Pass this to LampLibrary.acknowledgeRescueNotice(id:).
    public let id: UUID
    public let moduleName: String
    /// Notes go to My Notes. Devotionals go to My Writing.
    public let kind: LampModuleKind
    /// Number kept in My Notes, including any appended to an existing note.
    public let noteCount: Int
    /// Titles kept in My Writing, one per rescued writing.
    public let writingTitles: [String]
    /// Tell the reader that at least one note follows an existing note under a divider.
    public let appended: Bool
    /// Tell the reader that some pictures could not be kept.
    public let droppedPictures: Bool
    /// Verse keys to open in My Notes. Older notices have no destinations.
    public var noteReferences: [Int] { destinations?.noteReferences ?? [] }
    /// New My Writing IDs, in the order of `writingTitles`. Older notices have no destinations.
    public var writingIDs: [String] { destinations?.writingIDs ?? [] }
    /// At least one original writing has sources or chats that the new one
    /// lacks, in a library that doesn't copy them.
    public var workspaceStayedUnderOldID: Bool { destinations?.workspaceStayedUnderOldID ?? false }

    struct Destinations: Codable, Equatable, Sendable {
        let noteReferences: [Int]
        let writingIDs: [String]
        let workspaceStayedUnderOldID: Bool
    }
    let destinations: Destinations?
}

/// An open editor's saved copy in My Writing. Its workspace is copied to the new ID.
public struct LampWritingRecovery: Sendable {
    public enum Destination: Sendable {
        case rescuedCopy
        case newItem
        case besideRescuedCopy
    }

    public let destination: Destination
    public internal(set) var writing: LampDevotional
    public let droppedPictures: Bool
    private let rewrite: @Sendable (String) -> String

    init(writing: LampDevotional, destination: Destination, droppedPictures: Bool,
         rewrite: @escaping @Sendable (String) -> String) {
        self.destination = destination
        self.writing = writing
        self.droppedPictures = droppedPictures
        self.rewrite = rewrite
    }

    /// Apply the same picture decisions to text edited while the save was in flight.
    /// This neither reads nor writes files.
    public func updatingLinks(in text: String) -> String { rewrite(text) }
}

/// The original module still owns its files while this prepares copies.
/// Only the database write chooses which My Notes text to append to.
struct LampModuleRescue {
    let module: LampEditableModule
    var notes: [LampVerseNote] = []
    var writings: [LampDevotional] = []
    private(set) var writingOrigins: [(id: String, second: Int)] = []
    var droppedPictures = false
    var workspaceStayedUnderOldID = false

    mutating func copyPictures(using files: LampRescueFiles) throws {
        for index in notes.indices {
            let note = notes[index]
            notes[index] = try Self.copyNote(note, from: LampLibrary.noteMediaOwnerID(of: note),
                                             using: files, dropped: &droppedPictures)
        }
        for index in writings.indices {
            let original = writings[index]
            // These are stored rows. Keep their identities before rewriting their links.
            guard let modified = original.lastModified else {
                throw LampLibraryError.invalidPersonalContent("The writing has no save time.")
            }
            writingOrigins.append((original.id, LampLibrary.wholeSecond(modified)))
            let result = try Self.copyWriting(original, using: files)
            writings[index] = result.writing
            droppedPictures = droppedPictures || result.droppedPictures
        }
    }

    // A draft's old ID may already belong to a different writing. In that
    // case no file in the old folder is ours to copy.
    static func copyWriting(
        _ writing: LampDevotional, using files: LampRescueFiles, claimed: Bool = false,
        rescuedID: String? = nil, follow: Bool = false,
        moduleID: String = LampPersonalModule.writing.id, title: String? = nil
    ) throws -> LampWritingRecovery {
        let target = follow ? rescuedID : nil
        let id = target ?? UUID().uuidString
        let destination: LampWritingRecovery.Destination = target != nil ? .rescuedCopy
            : rescuedID == nil ? .newItem : .besideRescuedCopy
        var media = Media(files: files, scope: .devotional, old: writing.id, new: id,
                          claimed: claimed, rescuedID: rescuedID)
        let json = try media.copyMetadata(writing.mediaJSON)
        let recovered = LampDevotional(
            id: id, moduleID: moduleID, moduleName: LampExactID.same(moduleID, writing.moduleID)
                ? writing.moduleName : LampPersonalModule.writing.name,
            title: title ?? media.clean(writing.title), subtitle: writing.subtitle.map { media.clean($0) },
            author: writing.author, date: writing.date, tags: writing.tags, category: writing.category,
            seriesName: writing.seriesName, seriesOrder: writing.seriesOrder, keyScriptures: writing.keyScriptures,
            summary: writing.summary.map { media.clean($0) }, content: media.clean(writing.content),
            contentJSON: try media.cleanBlocks(writing.contentJSON),
            footnotes: writing.footnotes.map { media.clean($0) }, mediaJSON: json,
            created: writing.created, isEditable: true)
        return LampWritingRecovery(writing: recovered, destination: destination, droppedPictures: media.dropped) {
            [old = writing.id, copied = media.copied, missing = media.missing] text in
            var replay = Media(files: nil, scope: .devotional, old: old, new: id, copied: copied, missing: missing)
            return replay.clean(text)
        }
    }

    static func copyNote(
        _ draft: LampVerseNote, from owner: String, using files: LampRescueFiles, dropped: inout Bool
    ) throws -> LampVerseNote {
        guard draft.mediaJSON != nil else { return draft }
        var media = Media(files: files, scope: .note, old: owner, new: LampLibrary.noteMediaOwnerID(draft.reference))
        let json = try media.copyMetadata(draft.mediaJSON)
        dropped = dropped || media.dropped
        return media.cleaned(draft, json: json)
    }

    /// `writtenAs` is what an earlier recovery wrote, to work out whether this
    /// would write the same: a picture given a new ID there, in the same place
    /// in the list, keeps that one.
    static func recoverNote(
        _ draft: LampVerseNote, under existing: LampVerseNote?, writtenAs written: LampVerseNote? = nil,
        dropped: inout Bool
    ) throws -> LampVerseNote {
        let id = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: draft.reference)
        guard let existing else {
            return LampVerseNote(id: id, reference: draft.reference, title: draft.title, content: draft.content,
                                 verseReferences: draft.verseReferences, footnotes: draft.footnotes,
                                 mediaJSON: draft.mediaJSON)
        }
        var note = draft
        var json = existing.mediaJSON
        if let incoming = draft.mediaJSON {
            let entries = try Media.entries(incoming)
            if var combined = try? Media.entries(existing.mediaJSON) {
                let earlier = (try? Media.entries(written?.mediaJSON)) ?? []
                var renamed: [LampExactID: String] = [:]
                for var entry in entries {
                    if let key = entry["id"] as? String,
                       let held = combined.first(where: { LampExactID.same($0["id"] as? String, key) }) {
                        if LampExactID.same(held["filename"] as? String, entry["filename"] as? String) { continue }
                        let there = combined.count < earlier.count ? earlier[combined.count] : [:]
                        let isSamePicture = LampExactID.same(there["filename"] as? String, entry["filename"] as? String)
                        // Any other ID is another writer's, not one given here.
                        let given = (there["id"] as? String).flatMap { UUID(uuidString: $0)?.uuidString == $0 ? $0 : nil }
                        let fresh = isSamePicture ? given ?? UUID().uuidString : UUID().uuidString
                        renamed[LampExactID(key)] = fresh
                        entry["id"] = fresh
                    }
                    combined.append(entry)
                }
                json = try Media.encode(combined)
                if !renamed.isEmpty {
                    note = Media.mapText(draft, json: json) { text in
                        text.replacing(#/(!?\[[^\]\n]*\]\(media/)([^)]+)\)/#) { match in
                            guard let id = renamed[LampExactID(String(match.2))] else { return String(match.0) }
                            return "\(match.1)\(id))"
                        }
                    }
                }
            } else if !entries.isEmpty {
                // Preserve the existing payload verbatim. Incoming IDs cannot
                // safely refer to entries in an unreadable table.
                dropped = true
                let ids = Set(entries.compactMap { ($0["id"] as? String).map(LampExactID.init) })
                note = Media.mapText(draft, json: json) { Media.removing(ids, from: $0) }
            }
        }

        // A second title belongs with its own text below the divider.
        var body = note.content
        var used = Set(existing.footnotes.map(\.id))
        var reserved = used.union(note.footnotes.map(\.id))
        let recovered = note.footnotes.map { footnote -> LampVerseFootnote in
            guard !used.insert(footnote.id).inserted else { return footnote }
            var label = footnote.id
            repeat { label += "-copy" } while !reserved.insert(label).inserted
            body = body.replacingOccurrences(of: "[^\(footnote.id)]", with: "[^\(label)]")
            return LampVerseFootnote(id: label, kind: footnote.kind, content: footnote.content,
                                     annotatedContent: footnote.annotatedContent)
        }
        let addition = [note.title, body].compactMap { $0 }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
        return LampVerseNote(
            id: id, reference: note.reference, title: existing.title,
            content: existing.content + "\n\n---\n\n" + addition,
            verseReferences: Set(existing.verseReferences + note.verseReferences).sorted(),
            footnotes: existing.footnotes + recovered, mediaJSON: json)
    }

    private struct Media {
        let files: LampRescueFiles?
        let scope: LampMediaScope
        let old: String
        let new: String
        var claimed = false
        var rescuedID: String?
        var copied: [LampExactID: Bool] = [:]
        var missing = Set<LampExactID>()
        var dropped = false

        // Even if the server still holds the picture, it cannot supply
        // it under the rescued item's new owner.
        mutating func copy(_ filename: String) -> Bool {
            let key = LampExactID(filename)
            if let kept = copied[key] { return kept }
            // A rescue swept the old folder. A file already in the rescued
            // folder counts as kept there, or supplies a second copy beside it.
            func place(from owner: String) -> Bool {
                files?.place(filename, scope: scope, from: owner, to: new) == true
            }
            let kept = (!claimed && place(from: old)) || rescuedID.map(place) == true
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
}

/// Publish a complete copy only where nothing is. A volume without either
/// exclusive move reports a missing picture instead of trying a plain rename.
final class LampRescueFiles {
    let root: URL
    private let placement: LampExclusivePlacement
    private var placed: [(URL, LampExclusivePlacement.FileIdentity)] = []
    private var newFolders: [URL] = []

    init(root: URL, staging: URL, beforeMoving: (@Sendable (URL) -> Void)? = nil) {
        self.root = root.standardizedFileURL
        var moves = LampExclusivePlacement.Moves.system
        moves.plainRename = { _, _ in ENOTSUP }
        placement = LampExclusivePlacement(stagingFolder: staging, moves: moves, beforeMoving: beforeMoving)
    }

    func hasWorkspace(for ids: Set<LampExactID>) -> Bool {
        let fm = FileManager.default
        func local(_ url: URL) -> Bool {
            LampSyncLocalWork.isReachedWithoutALink(url, from: root, fileManager: fm)
        }
        func regular(_ file: URL) -> Bool {
            (try? fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType) == .typeRegular
        }
        for id in ids {
            let workspace = LampWritingWorkspace.url(libraryRootURL: root, writingID: id.string)
            guard local(workspace) else { continue }
            if let files = try? LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: fm),
               files.keys.contains(where: LampWorkspaceFileLedger.isContextKey) {
                return true
            }
            let chats = LampAgentChatTranscriptStore.directory(in: workspace)
            guard local(chats), let names = try? fm.contentsOfDirectory(atPath: chats.path) else { continue }
            for name in names where LampAgentChatTranscriptStore.isTranscriptFilename(name) {
                if regular(chats.appendingPathComponent(name)) { return true }
            }
        }
        return false
    }

    func place(_ filename: String, scope: LampMediaScope, from old: String, to new: String) -> Bool {
        let fm = FileManager.default
        guard LampPortableDevotionalMedia.isSafePathComponent(filename),
              let source = LampPortableDevotionalMedia.folderURL(rootURL: root, scope: scope, ownerID: old),
              let folder = LampPortableDevotionalMedia.folderURL(rootURL: root, scope: scope, ownerID: new),
              LampSyncLocalWork.isReachedWithoutALink(source, from: root, fileManager: fm),
              LampSyncLocalWork.isReachedWithoutALink(folder, from: root, fileManager: fm)
        else { return false }
        let file = source.appendingPathComponent(filename)
        let destination = folder.appendingPathComponent(filename)
        do {
            guard try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular else {
                return false
            }
            if LampExactID.same(old, new) { return true }
            let staged = try placement.stage(copyOf: file)
            defer { try? fm.removeItem(at: staged) }
            if !fm.fileExists(atPath: folder.path) { newFolders.append(folder) }
            let result = try placement.placeIdentifying(staged: staged, at: destination)
            if let identity = result.moved { placed.append((destination, identity)) }
            return result.outcome == .placed || result.outcome == .alreadyHere
        } catch { return false }
    }

    enum Copied {
        case placed
        /// The same bytes are there.
        case same
        /// A file of the same size and date is there, and neither was read.
        case alike
        /// Something else is there.
        case taken
        /// The original isn't a file, or can't be copied now.
        case notAFile, failed
    }

    private func mediaFile(_ id: String, _ name: String) -> URL? {
        guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: root, scope: .devotional, ownerID: id),
              LampSyncLocalWork.isReachedWithoutALink(folder, from: root, fileManager: .default) else { return nil }
        return folder.appendingPathComponent(name)
    }

    /// Whether anything stands under a name in a writing's media folder.
    func holds(_ name: String, of id: String) -> Bool {
        guard let file = mediaFile(id, name) else { return false }
        return LampExclusivePlacement.FileIdentity(of: file) != nil
    }

    /// Copies one of a writing's files to `name` in another's folder. Nothing
    /// is read to learn that an earlier copy stands: its size and date say so,
    /// which is not yet proof (`isCopied`).
    func copy(_ filename: String, from old: String, to new: String, as name: String) -> Copied {
        guard let file = mediaFile(old, filename), let target = mediaFile(new, name),
              let type = try? FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
        else { return .failed }
        guard type == .typeRegular else { return .notAFile }
        do {
            if LampExclusivePlacement.FileIdentity(of: target) != nil {
                guard let there = try? LampFileIdentity(regularFileAt: target) else { return .taken }
                let here = try LampFileIdentity(regularFileAt: file)
                guard there.size == here.size else { return .taken }
                if there.modifiedSeconds == here.modifiedSeconds, there.modifiedNanoseconds == here.modifiedNanoseconds {
                    return .alike
                }
                return try LampExclusivePlacement.sameBytes(file, target) ? .same : .taken
            }
            return switch try placement.place(copyOf: file, at: target) {
            case .placed: .placed
            case .alreadyHere: .same
            case .leftAlone: .taken
            }
        } catch { return .failed }
    }

    /// Whether the file under `name` holds the original's bytes. Nil when
    /// either can't be read.
    func isCopied(_ filename: String, from old: String, to new: String, as name: String) -> Bool? {
        guard let file = mediaFile(old, filename), let target = mediaFile(new, name) else { return nil }
        return try? LampExclusivePlacement.sameBytes(file, target)
    }

    func commit() {
        placed.removeAll()
        newFolders.removeAll()
    }

    func discardUncommittedCopies() {
        defer { commit() }
        for (url, identity) in placed where LampExclusivePlacement.FileIdentity(of: url) == identity {
            try? FileManager.default.removeItem(at: url)
        }
        // Only remove empty folders, since another writer may have placed a file.
        for folder in newFolders { _ = rmdir(folder.path) }
    }
}
