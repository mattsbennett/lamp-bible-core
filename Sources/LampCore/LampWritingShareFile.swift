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

    public enum WriteError: Error, Equatable, Sendable {
        /// The writing, or what the offer said of its media, isn't as it was.
        case changed
        /// Something is where nothing was.
        case taken
    }

    /// A shared writing that has been read, for `addSharedWriting`. Its JSON is
    /// only read from, wherever it goes.
    public struct Opened: @unchecked Sendable {
        fileprivate let devotional: [String: Any]
        fileprivate let archive: LampWritingShareArchive?
    }

    /// Reads a `.lamp` file, or gives nil for a module, whose packed bytes
    /// begin neither way. A file too large to be opened is never loaded.
    public static func open(_ url: URL) throws -> Opened? {
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        guard let size = try? LampFileIdentity(regularFileAt: url.resolvingSymlinksInPath()).size,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Room for a byte order mark and spaces before the brace.
        guard var start = try? handle.read(upToCount: 64) else { return nil }
        let isZip = LampWritingShareArchive.isZip(start)
        if start.starts(with: [0xEF, 0xBB, 0xBF]) { start.removeFirst(3) }
        guard isZip || start.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == UInt8(ascii: "{") else { return nil }
        return try ReadError.of {
            try LampWritingShareArchive.checkSize(file: size, document: isZip ? 0 : size, media: [])
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard isZip else { return devotional(in: data).map { Opened(devotional: $0, archive: nil) } }
            let archive = try LampWritingShareArchive(data: data)
            guard let devotional = devotional(in: archive.document) else { throw ReadError.damaged }
            return Opened(devotional: devotional, archive: archive)
        }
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
}

private extension LampWritingShareFile.ReadError {
    /// What `read` answers, an archive's refusal thrown as one of these.
    static func of<T>(_ read: () throws -> T) throws -> T {
        do { return try read() } catch let error as LampWritingShareArchive.ReadError {
            throw switch error {
            case .notAWriting: Self.notAWriting
            case .damaged: Self.damaged
            case .tooLarge: Self.tooLarge
            }
        }
    }
}

// MARK: - Opening

extension LampLibrary {
    public struct SharedWritingAddition: Equatable, Sendable {
        public let writing: LampDevotional
        public let mediaAdded: Int
        /// Pictures and recordings the writing names that the file lacks, or
        /// that can't be used. Each link to one shows its caption.
        public let mediaLeftOut: Int
        /// A writing with the file's own ID is in this library, as it was.
        public let alreadyHere: Bool
        /// Why sync will hold the new writing back, if it will.
        public let fault: LampWritingPictureFault?
    }

    /// Adds the writing in a shared file to My Writing, under a new ID and
    /// dated now, so nothing already here is changed or brought back.
    public func addSharedWriting(_ file: LampWritingShareFile.Opened) throws -> SharedWritingAddition {
        try addSharedWriting(file, newID: { UUID().uuidString })
    }

    func addSharedWriting(_ file: LampWritingShareFile.Opened, newID: () -> String) throws -> SharedWritingAddition {
        guard var shared = try? personalDevotional(
            fromJSONData: JSONSerialization.data(withJSONObject: file.devotional)
        ) else { throw LampWritingShareFile.ReadError.damaged }
        // The phone's own text, where it kept one beside the blocks it shows.
        let text = (file.devotional["markdownContent"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let text { shared = shared.withContent(text) }
        if let notes = file.devotional["footnotes"] as? [[String: Any]] {
            shared = shared.withBody(
                content: shared.content, contentJSON: shared.contentJSON, footnotes: Self.footnotes(fromPhone: notes, beyond: text))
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
            alreadyHere: alreadyHere, fault: (try? pictureFault(ofWriting: saved.id, inModule: mine.id)) ?? nil
        )
    }

    /// The phone's list of footnotes as the Mac's one text, each under the
    /// label its marker has, without those `text` defines itself.
    private static func footnotes(fromPhone list: [[String: Any]], beyond text: String?) -> String? {
        let defined = Set(LampDevotionalFootnotes.numbered(content: text ?? "", footnotes: nil).footnotes.map { LampExactID($0.label) })
        let notes = list.compactMap { note -> (id: String, content: String)? in
            guard let id = LampModuleText.stringValue(note["id"]), !defined.contains(LampExactID(id)),
                  let content = note["content"] else { return nil }
            let field = content is String ? ["text": content] : content
            let words = (try? LampMediaLinks.encode([["type": "paragraph", "content": field]]))
                .flatMap(LampPortableDevotionalContent.markdown(from:))
            return (id, words ?? LampModuleText.plainText(from: content) ?? "")
        }
        return notes.isEmpty ? nil : LampPersonalMarkdownWriter.footnoteDefinitions(notes)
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
                    try LampWritingShareFile.ReadError.of { try archive.contents(ofMedia: filename) }.write(to: staged)
                }
                placed.append(file)
            }
            try Task.checkCancellation()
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

    public func sharedWritingOffer(_ writing: LampDevotional) throws -> SharedWritingOffer {
        try sharedWriting(writing, now: Date()).offer
    }

    /// Writes one of My Writing as a file the phone opens too. Refused where
    /// it isn't stored as `writing`, or no longer has what `offer` said.
    /// `replacing` is whether the person agreed to replace a file at `url`;
    /// otherwise nothing there is ever replaced.
    public func exportSharedWriting(
        _ writing: LampDevotional, as offer: SharedWritingOffer, to url: URL, replacing: Bool, now: Date = Date()
    ) throws {
        guard let stored = try personalDevotional(id: writing.id), stored == writing else {
            throw LampWritingShareFile.WriteError.changed
        }
        let (document, media, current) = try sharedWriting(stored, now: now)
        guard current == offer else { throw LampWritingShareFile.WriteError.changed }
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        // Beside the destination, so a finished file takes its place in one
        // step and one cut short leaves what was there.
        let staging = url.deletingLastPathComponent()
            .appendingPathComponent(".lamp-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        let file = staging.appendingPathComponent("file")
        if media.isEmpty {
            try document.write(to: file)
        } else {
            try LampWritingShareFile.ReadError.of {
                try LampWritingShareArchive.write(document: document, media: media, to: file, stagingIn: staging)
            }
        }
        try Task.checkCancellation()
        if replacing {
            try Self.replace(url, withFileAt: file)
        } else if case .leftAlone = try LampExclusivePlacement(stagingFolder: staging).place(staged: file, at: url) {
            throw LampWritingShareFile.WriteError.taken
        }
    }

    /// Each picture or recording in the writing's own folder, by its name.
    func mediaHeld(forWriting id: String) -> (String) -> (file: URL, size: Int64)? {
        guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: id),
              LampSyncLocalWork.isReachedWithoutALink(folder, from: rootURL.standardizedFileURL, fileManager: .default)
        else { return { _ in nil } }
        return { filename in
            guard Self.isMediaFilename(filename) else { return nil }
            let file = folder.appendingPathComponent(filename)
            return (try? LampFileIdentity(regularFileAt: file).size).map { (file, $0) }
        }
    }

    /// The writing as its file holds it: listing what its words link to and
    /// nothing else, since a picture taken out of the words stays listed.
    /// Refused where Lamp wouldn't open the file.
    private func sharedWriting(
        _ stored: LampDevotional, now: Date
    ) throws -> (document: Data, media: [(file: URL, filename: String)], offer: SharedWritingOffer) {
        let id = stored.id
        // Another module's pictures aren't in the folder read here.
        guard LampExactID.same(stored.moduleID, LampPersonalModule.writing.id) else { throw LampLibraryError.moduleNotFound(id) }
        let held = mediaHeld(forWriting: id)
        var links = LampMediaLinks(scope: .devotional, old: id, new: id, alone: true) { held($0) != nil }
        var writing = try links.copy(of: stored, moduleID: stored.moduleID, moduleName: stored.moduleName, created: stored.created)
            .withLastModified(stored.lastModified ?? Date())
        let listed = try LampPersonalWritingFile.entries(in: writing.mediaJSON).filter {
            ($0["id"] as? String).map { links.linked.contains(LampExactID($0)) } == true
        }
        writing.mediaJSON = listed.isEmpty ? nil : try LampMediaLinks.encode(listed)

        var seen = Set<LampExactID>()
        let media = try LampPortableDevotionalMedia.filenames(in: writing.mediaJSON)
            .filter { seen.insert(LampExactID($0)).inserted }
            .compactMap { name in held(name).map { (filename: name, file: $0.file, size: $0.size) } }
        // On one line. A brace, a newline and a space are a whole DEFLATE
        // stream, so a phone up to 2.0.0 takes indented JSON for a module it
        // can't read, and never for a writing.
        let document = try JSONSerialization.data(withJSONObject: [
            "version": media.isEmpty ? 1 : 2,
            "exportDate": now.timeIntervalSinceReferenceDate,
            "devotional": Self.portableDevotional(writing, leavingOutUnreadableMedia: false),
        ] as [String: Any], options: [.sortedKeys])
        try LampWritingShareFile.ReadError.of {
            try LampWritingShareArchive.checkSize(document: Int64(document.count), media: media.map { ($0.filename, $0.size) })
        }
        return (document, media.map { ($0.file, $0.filename) }, .init(
            mediaCount: media.count, mediaBytes: media.reduce(0) { $0 + $1.size }, missing: links.unlinked.count,
            suggestedFilename: LampWritingShareFile.filename(titled: writing.title)
        ))
    }
}

extension LampDevotional {
    /// Whether its words show pictures or recordings of its own, which
    /// Markdown leaves behind. Its list alone doesn't say: a picture taken
    /// out of the words stays listed.
    public var showsMedia: Bool {
        var links = LampMediaLinks(scope: .devotional, old: id, new: id, alone: true) { _ in true }
        _ = try? links.copy(of: self, moduleID: moduleID, moduleName: moduleName, created: created)
        return !links.linked.isEmpty
    }
}
