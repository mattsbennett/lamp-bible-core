import Foundation
import LampModuleKit

/// One writing shared as a file, which the phone writes and opens too: its
/// words as JSON, or a zip of that JSON and its pictures and recordings. Both
/// are named `.lamp`, as a module is.
///
/// Such a file never names a picture or recording it doesn't carry, and
/// opening one always adds a new writing.
public enum LampWritingShareFile {
    public enum ReadError: Error, Equatable, Sendable {
        case notAWriting, damaged, tooLarge
    }

    /// Whether a `.lamp` file is one of these and not a module, whose packed
    /// bytes begin neither way. JSON too long to read counts, so that opening
    /// it can say so.
    public static func isOne(_ url: URL) -> Bool {
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        guard (try? FileManager.default.attributesOfItem(
            atPath: url.resolvingSymlinksInPath().path
        )[.type]) as? FileAttributeType == .typeRegular,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        if LampWritingShareArchive.isZip(data) { return true }
        let text = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        guard text.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == UInt8(ascii: "{") else { return false }
        return data.count > LampWritingShareArchive.largestDocument || devotional(in: data) != nil
    }

    /// The name to offer for a writing's file.
    public static func filename(titled title: String) -> String {
        LampModuleBundle.filename(titled: title, orElse: "Writing", suffix: ".lamp")
    }

    fileprivate static func devotional(in document: Data) -> [String: Any]? {
        guard let root = try? JSONSerialization.jsonObject(with: document) as? [String: Any],
              let devotional = root["devotional"] as? [String: Any],
              // Writing an infinity back raises.
              JSONSerialization.isValidJSONObject(devotional) else { return nil }
        return devotional
    }

    fileprivate struct Contents {
        let devotional: [String: Any]
        let archive: LampWritingShareArchive?
    }

    fileprivate static func contents(of url: URL) throws -> Contents {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let archive: LampWritingShareArchive?
        do {
            archive = LampWritingShareArchive.isZip(data) ? try LampWritingShareArchive(data: data) : nil
        } catch let error as LampWritingShareArchive.ReadError {
            throw ReadError(error)
        }
        let document = archive?.document ?? data
        guard document.count <= LampWritingShareArchive.largestDocument else { throw ReadError.tooLarge }
        guard let devotional = devotional(in: document) else { throw ReadError.damaged }
        return Contents(devotional: devotional, archive: archive)
    }
}

private extension LampWritingShareFile.ReadError {
    init(_ error: LampWritingShareArchive.ReadError) {
        self = switch error {
        case .notAWriting: .notAWriting
        case .damaged: .damaged
        case .tooLarge: .tooLarge
        }
    }
}

// MARK: - Opening

extension LampLibrary {
    public struct SharedWritingAddition: Equatable, Sendable {
        public let writing: LampDevotional
        public let mediaAdded: Int
        /// Pictures and recordings the writing names and the file lacks. Each
        /// link to one shows its caption.
        public let mediaLeftOut: Int
        /// A writing with the file's own ID is in this library, as it was.
        public let alreadyHere: Bool
    }

    /// Adds the writing in a shared file to My Writing, under a new ID and
    /// dated now, so nothing already here is changed or brought back.
    public func addSharedWriting(from url: URL) throws -> SharedWritingAddition {
        try addSharedWriting(from: url, newID: { UUID().uuidString })
    }

    func addSharedWriting(from url: URL, newID: () -> String) throws -> SharedWritingAddition {
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        let file = try LampWritingShareFile.contents(of: url)
        guard var shared = try? personalDevotional(
            fromJSONData: JSONSerialization.data(withJSONObject: file.devotional)
        ) else { throw LampWritingShareFile.ReadError.damaged }
        // The phone's own text, where it kept one beside the blocks it shows.
        if let text = file.devotional["markdownContent"] as? String, !text.isEmpty {
            shared = shared.withContent(text)
        }

        var id = newID()
        while try heldWriting(id: id) != nil { id = newID() }
        // Two names a disk can take for one: the second counts as missing.
        var taken = Set<String>()
        var links = LampMediaLinks(scope: .devotional, old: shared.id, new: id, alone: true) {
            Self.isMediaFilename($0) && file.archive?.size(ofMedia: $0) != nil
                && taken.insert($0.lowercased()).inserted
        }
        let mine = LampPersonalModule.writing
        let copy = try links.copy(of: shared, moduleID: mine.id, moduleName: mine.name, created: nil)
        guard Self.hasAuthoredContent(copy) else { throw LampWritingShareFile.ReadError.notAWriting }

        let alreadyHere = try holdsWriting(id: shared.id)
        let hold = UUID()
        defer { LampWritingImportHolds.release(hold) }
        let filenames = links.copied.filter(\.value).keys.map(\.string).sorted()
        let saved = try LampWritingImportHolds.$item.withValue(hold) {
            try placingSharedMedia(filenames, from: file.archive, for: id) {
                try savePersonalDevotional(copy, preserveLastModified: false, onlyOver: nil)
            }
        }
        return SharedWritingAddition(
            writing: saved, mediaAdded: filenames.count, mediaLeftOut: links.unlinked.union(links.unlisted).count,
            alreadyHere: alreadyHere
        )
    }

    /// Puts the files in a new writing's folder and then saves it, or leaves
    /// neither.
    private func placingSharedMedia(
        _ filenames: [String], from archive: LampWritingShareArchive?, for id: String,
        save: () throws -> LampDevotional?
    ) throws -> LampDevotional {
        guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: id)
        else { throw LampLibraryError.unsafeModuleIdentifier(id) }
        try requireSpace(filenames.reduce(0) { $0 + Int64(archive?.size(ofMedia: $1) ?? 0) })
        var placed: [URL] = []
        do {
            for filename in filenames {
                let file = folder.appendingPathComponent(filename)
                LampWritingImportHolds.hold(id, file: filename, in: rootURL)
                try Self.placePersonalMedia(at: file, in: rootURL, replacing: false) { staged in
                    guard let archive else { throw LampWritingShareFile.ReadError.damaged }
                    do {
                        try archive.contents(ofMedia: filename).write(to: staged)
                    } catch let error as LampWritingShareArchive.ReadError {
                        throw LampWritingShareFile.ReadError(error)
                    }
                }
                placed.append(file)
            }
            guard let saved = try save() else {
                throw LampLibraryError.invalidPersonalContent("The writing couldn’t be added. Try again.")
            }
            return saved
        } catch {
            for file in placed { try? FileManager.default.removeItem(at: file) }
            // Goes only if nothing else is in it.
            rmdir(folder.path)
            throw error
        }
    }

    /// Whether a name from a file can be a picture's or recording's here.
    private static func isMediaFilename(_ filename: String) -> Bool {
        LampPortableDevotionalMedia.isSafePathComponent(filename) && filename.utf8.first != UInt8(ascii: ".")
            && filename.utf8.count <= 255
    }

    private func holdsWriting(id: String) throws -> Bool {
        if try heldWriting(id: id) != nil { return true }
        // A module that can't be read has no say in what was added.
        return try installedModules().contains {
            $0.kind == .devotional && (try? installedWriting(module: $0, id: id)) != nil
        }
    }

    // MARK: - Exporting

    /// What a writing's shared file will carry, for saying so first.
    public struct SharedWritingOffer: Equatable, Sendable {
        public let mediaCount: Int
        public let mediaBytes: Int64
        /// Pictures and recordings its words link to that aren't here. Each
        /// link to one becomes its caption in the file.
        public let missing: Int
        public let suggestedFilename: String
    }

    public func sharedWritingOffer(id: String) throws -> SharedWritingOffer {
        try sharedWriting(id: id).offer
    }

    /// Writes one of My Writing as a file the phone opens too, in place of
    /// any file at `url`.
    @discardableResult
    public func exportSharedWriting(id: String, to url: URL, now: Date = Date()) throws -> SharedWritingOffer {
        let (writing, media, offer) = try sharedWriting(id: id)
        // On one line. A brace, a newline and a space are a whole DEFLATE
        // stream, so a phone up to 2.0.0 takes indented JSON for a module it
        // can't read, and never for a writing.
        let document = try JSONSerialization.data(withJSONObject: [
            "version": media.isEmpty ? 1 : 2,
            "exportDate": now.timeIntervalSinceReferenceDate,
            "devotional": Self.portableDevotional(writing, leavingOutUnreadableMedia: false),
        ] as [String: Any], options: [.sortedKeys])
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        guard !media.isEmpty else {
            try document.write(to: url, options: .atomic)
            return offer
        }
        // Beside the destination, so a finished file takes its place in one
        // step and one cut short leaves what was there.
        let staging = url.deletingLastPathComponent()
            .appendingPathComponent(".lamp-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        let zip = staging.appendingPathComponent("file")
        try LampWritingShareArchive.write(document: document, media: media, to: zip, stagingIn: staging)
        try Self.replace(url, withFileAt: zip)
        return offer
    }

    /// The writing as its file holds it: listing what its words link to and
    /// nothing else, since a picture taken out of the words stays listed.
    private func sharedWriting(
        id: String
    ) throws -> (writing: LampDevotional, media: [(file: URL, filename: String)], offer: SharedWritingOffer) {
        guard let stored = try personalDevotional(id: id) else { throw LampLibraryError.moduleNotFound(id) }
        let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: id)
        let isLocal = folder.map {
            LampSyncLocalWork.isReachedWithoutALink($0, from: rootURL.standardizedFileURL, fileManager: .default)
        } ?? false
        func size(_ filename: String) -> Int64? {
            guard isLocal, let folder, Self.isMediaFilename(filename) else { return nil }
            return try? LampFileIdentity(regularFileAt: folder.appendingPathComponent(filename)).size
        }
        var links = LampMediaLinks(scope: .devotional, old: id, new: id, alone: true) { size($0) != nil }
        var writing = try links.copy(of: stored, moduleID: stored.moduleID, moduleName: stored.moduleName, created: stored.created)
            .withLastModified(stored.lastModified ?? Date())
        let listed = try LampPersonalWritingFile.entries(in: writing.mediaJSON).filter {
            ($0["id"] as? String).map { links.linked.contains(LampExactID($0)) } == true
        }
        let words = [writing.displayMarkdown, writing.title, writing.subtitle, writing.summary, writing.footnotes]
            .compactMap { $0 }.joined(separator: "\n")
            .replacingOccurrences(of: "](media/lamp-media://", with: "](lamp-media://")
        let list = try LampPersonalWritingFile.listing(
            LampPortableDevotionalMedia.ownReferences(in: words, devotionalID: id), beside: listed,
            in: listed.isEmpty ? nil : LampMediaLinks.encode(listed)
        )
        writing.mediaJSON = list

        var seen = Set<LampExactID>()
        let filenames = try LampPortableDevotionalMedia.filenames(in: list).filter { seen.insert(LampExactID($0)).inserted }
        let sizes = filenames.compactMap(size)
        guard LampWritingShareArchive.holds(mediaByteCounts: sizes) else { throw LampWritingShareFile.ReadError.tooLarge }
        return (writing, folder.map { folder in filenames.map { (folder.appendingPathComponent($0), $0) } } ?? [], .init(
            mediaCount: filenames.count, mediaBytes: sizes.reduce(0, +), missing: links.unlinked.count,
            suggestedFilename: LampWritingShareFile.filename(titled: writing.title)
        ))
    }
}
