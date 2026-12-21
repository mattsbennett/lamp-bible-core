import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif

/// Books may name nested or escaped paths. Commentaries and lexicons use
/// plain names in folders only their kind writes, on disk and on the server.
public enum LampBookMediaFiles {
    /// Which kind of module's pictures a set of folders holds. Each keeps
    /// its own folder in a library, and its own rule for the names it gives.
    public enum Kind: Sendable, CaseIterable {
        /// A book's names are paths, which may be percent-escaped.
        case book
        /// A commentary's names are plain (`isPlainMediaPath`), as its
        /// compiler refuses any other.
        case commentary
        case dictionary

        package var usesPlainNames: Bool { self != .book }

        package var mediaKind: LampSyncFileKind {
            switch self {
            case .book: .bookMedia
            case .commentary: .commentaryMedia
            case .dictionary: .dictionaryMedia
            }
        }

        package var mediaDirectory: String {
            switch self {
            case .book: LampSyncFolderLayout.bookMediaDirectory
            case .commentary: LampSyncFolderLayout.commentaryMediaDirectory
            case .dictionary: LampSyncFolderLayout.dictionaryMediaDirectory
            }
        }

        package var moduleKind: LampModuleKind {
            switch self {
            case .book: .book
            case .commentary: .commentary
            case .dictionary: .dictionary
            }
        }

        fileprivate func remotePath(_ moduleID: String, _ filename: String) throws -> String {
            switch self {
            case .dictionary: try LampSyncFolderLayout.dictionaryMediaPath(moduleID: moduleID, filename: filename)
            case .commentary: try LampSyncFolderLayout.commentaryMediaPath(moduleID: moduleID, filename: filename)
            case .book: try LampSyncFolderLayout.bookMediaPath(moduleID: moduleID, path: filename)
            }
        }

        /// The folder under a library's `Media` that holds this kind's
        /// pictures, one folder per module.
        public var folder: String {
            switch self {
            case .book: "Books"
            case .commentary: "Commentaries"
            case .dictionary: "Dictionaries"
            }
        }
    }

    /// One file to publish: its path on the server and where it is here.
    public struct File: Equatable, Sendable {
        public let remotePath: String
        public let url: URL

        public init(remotePath: String, url: URL) {
            self.remotePath = remotePath
            self.url = url
        }
    }

    /// A file found where a book's pictures are kept that has no place on
    /// the server, with why.
    public struct Unplaceable: Equatable, Sendable {
        public let path: String
        public let reason: String

        public init(path: String, reason: String) {
            self.path = path
            self.reason = reason
        }
    }

    /// Where a module's pictures are kept on one device.
    public struct Folders: Equatable, Sendable {
        /// Whose pictures these are, which decides the names a lookup in
        /// them accepts. Kept with the folders, so a commentary's are never
        /// searched under a book's rules: a web address, or a nested or
        /// escaped name, which a commentary never gives. Found by Codex.
        public let kind: Kind
        /// Where a reader looks, in its order of precedence. A picture found
        /// in an earlier folder wins. None for a module whose pictures have
        /// no folder here (`libraryFolders`), and then nothing is installed
        /// either.
        public let read: [URL]
        /// Where a picture that arrives is put. One of `read`, so that what
        /// arrives is what the reader finds.
        public let install: URL
        /// The device's own folder these all lie in — the library, or the
        /// phone's module media cache. Nothing from here down to a picture
        /// may be a link, so a link above a book's folder cannot send its
        /// pictures somewhere else. Nil checks from each book folder down.
        public let anchor: URL?
        /// Folders only this kind writes to. Commentaries and lexicons
        /// have one on both devices. Books share the phone's cache.
        public let kindOnly: [URL]
        /// `kindOnly`, by the name it had when only books had folders.
        public var bookOnly: [URL] { kindOnly }

        public init(read: [URL], install: URL, anchor: URL? = nil, kindOnly: [URL] = [], kind: Kind = .book) {
            self.kind = kind
            self.read = read
            self.install = install
            self.anchor = anchor
            self.kindOnly = kindOnly
        }

        /// The same, by the name `kindOnly` had when only books had
        /// folders, so a call written then still says what it did.
        public init(read: [URL], install: URL, anchor: URL? = nil, bookOnly: [URL], kind: Kind = .book) {
            self.init(read: read, install: install, anchor: anchor, kindOnly: bookOnly, kind: kind)
        }
    }

    /// A library's folders for a module, for an app that keeps its pictures
    /// in the library.
    ///
    /// A book's are `Media/Books/<book>`, which a sync writes, and the
    /// layouts older libraries have, in the order a reader looks.
    /// `Media/<book>` is left out for a book whose ID names one of the
    /// library's own media folders: a book called `Books` would otherwise
    /// read every book's pictures as its own, one called `Notes` every
    /// note's, and one called `Commentaries` every commentary's. A book of
    /// that ID whose pictures were kept there alone stops finding them.
    ///
    /// Commentaries and lexicons use only their own kind's folder.
    ///
    /// No folder at all — nothing read, nothing installed — for an ID that is
    /// not one name a folder can have: a module ID may be `..`, and
    /// `Media/Books/..` is `Media`, inside the library, so the check against
    /// links would not stop it. Found by Codex.
    ///
    /// Nor for an ID that shares its folder with another module of the same
    /// kind here, `otherModulesOfKind`, as the volume compares names: the
    /// library keeps a `Study` and a `study` apart, but the Mac's volume
    /// gives them one folder, and one's picture would replace the other's.
    /// Whose a file is cannot be told, so neither has the folder. Books
    /// called without them, as every caller was before commentaries, keep
    /// the folder they share. Found by Codex.
    public static func libraryFolders(libraryRootURL: URL, moduleID: String) -> Folders {
        libraryFolders(libraryRootURL: libraryRootURL, moduleID: moduleID, kind: .book, otherModulesOfKind: [])
    }

    /// `libraryFolders(libraryRootURL:moduleID:)` for a kind, given the IDs
    /// of the modules of that kind here, this one's among them or not.
    ///
    /// A list, not a `Set`: a set of strings holds `é` and `e\u{301}` as one
    /// ID, so the second spelling would never be seen.
    ///
    /// A shared folder can outlive a removal. A later commentary `study`
    /// must never take what `Study` left, so a commentary's folder is used
    /// only under its own spelling (`isNamedAsItself`).
    public static func libraryFolders(
        libraryRootURL: URL,
        moduleID: String,
        kind: Kind,
        otherModulesOfKind: [String]
    ) -> Folders {
        guard hasAFolder(moduleID, otherModulesOfKind: otherModulesOfKind) else {
            let nowhere = libraryRootURL.appendingPathComponent("Media/\(kind.folder)", isDirectory: true)
            return Folders(read: [], install: nowhere, anchor: libraryRootURL, kind: kind)
        }
        if kind.usesPlainNames {
            let folder = libraryRootURL.appendingPathComponent(
                "Media/\(kind.folder)/\(moduleID)", isDirectory: true
            )
            return Folders(read: [folder], install: folder, anchor: libraryRootURL, kindOnly: [folder], kind: kind)
        }
        var paths = ["Media/Modules/\(moduleID)", "Media/Books/\(moduleID)"]
        if !reservedMediaFolders.contains(fileSystemKey(moduleID)) {
            paths.append("Media/\(moduleID)")
        }
        paths.append("Modules/\(moduleID)/media")
        let read = paths.map { libraryRootURL.appendingPathComponent($0, isDirectory: true) }
        return Folders(read: read, install: read[1], anchor: libraryRootURL, kindOnly: [read[1]])
    }

    /// Only the dedicated install folder belongs to the module. Older book
    /// search locations can contain another kind's files or unrelated data.
    package static func removePictures(
        in folders: Folders, remainingModuleIDs: [String], fileManager: FileManager,
        agreedAt source: LampSyncFileRecords.Source?, log: (String) -> Void
    ) throws {
        let folder = folders.install
        let key = fileSystemKey(folder.lastPathComponent)
        guard folders.kindOnly.contains(folder),
              !remainingModuleIDs.contains(where: { fileSystemKey($0) == key }),
              isReachedWithoutLinks(folder, from: folder, anchor: folders.anchor, fileManager: fileManager),
              !folders.kind.usesPlainNames || isNamedAsItself(folder, fileManager: fileManager)
        else { return }
        do {
            guard try fileManager.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
            else { return }
        } catch CocoaError.fileReadNoSuchFile {
            return
        }
        guard let source else {
            try fileManager.removeItem(at: folder)
            return
        }

        // An upload may have failed or been held back even though the archive
        // deletion reached us. Check the live bytes against this server alone.
        var directories = [folder]
        var uninspected = 0
        var kept = 0
        var examples: [String] = []
        var next = 0
        while next < directories.count {
            let directory = directories[next]
            next += 1
            guard isReachedWithoutLinks(directory, from: folder, anchor: folders.anchor, fileManager: fileManager),
                  let entries = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            else {
                uninspected += 1
                continue
            }
            for url in entries {
                let type = try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
                if type == .typeDirectory {
                    directories.append(url)
                    continue
                }
                // Finder's metadata never syncs, so waiting for an agreed digest would keep the folder forever.
                if type == .typeRegular, url.lastPathComponent == ".DS_Store", unlink(url.path) == 0 {
                    continue
                }
                guard let relative = LampPath.relativePath(of: url, under: folder),
                      let path = try? folders.kind.remotePath(folder.lastPathComponent, relative),
                      let index = source.files.index(forKey: path),
                      LampExactID.same(source.files[index].key, path),
                      let digest = source.files[index].value.uploadedDigest,
                      let read = try? LampVerifiedFileRead.read(url), read.digest == digest,
                      (try? LampFileIdentity(regularFileAt: url)) == read.identity,
                      unlink(url.path) == 0 else {
                    kept += 1
                    if examples.count < 3 { examples.append(url.path) }
                    continue
                }
            }
        }
        if kept > 0 {
            let noun = kept == 1 ? "file" : "files"
            log("Kept \(kept) \(noun) during sync picture cleanup, including \(examples.joined(separator: ", ")).")
        }
        if uninspected > 0 {
            let noun = uninspected == 1 ? "folder" : "folders"
            log("Could not inspect \(uninspected) \(noun) during sync picture cleanup under \(folder.path).")
        }
        // A picture can arrive after the listing. Only rmdir leaves it alone.
        for directory in directories.reversed()
        where isReachedWithoutLinks(directory, from: folder, anchor: folders.anchor, fileManager: fileManager) {
            guard rmdir(directory.path) != 0 else { continue }
            let code = errno
            if code != ENOTEMPTY && code != ENOENT {
                log("Could not remove picture folder \(directory.path) (errno \(code)).")
            }
        }
    }

    /// A phone's folders for a module, by the rules `libraryFolders` keeps
    /// for a library. `cacheRootURL` is the phone's module media cache,
    /// `ModuleMediaCache`.
    ///
    /// A book uses the shared cache. A commentary or lexicon uses
    /// `CommentaryMediaCache` or `DictionaryMediaCache` beside it. A folder
    /// inside the cache could belong to a book with that name.
    ///
    /// No folder — nothing read, nothing installed — for an ID that is no
    /// folder name, or that shares its folder with another module of the
    /// same kind as the volume compares names, as in a library.
    public static func cacheFolders(
        cacheRootURL: URL,
        moduleID: String,
        kind: Kind,
        otherModulesOfKind: [String]
    ) -> Folders {
        // Check links from the parent down, including the cache folder itself.
        let anchor = kind.usesPlainNames ? cacheRootURL.deletingLastPathComponent() : cacheRootURL
        let root = kind.usesPlainNames
            ? anchor.appendingPathComponent("\(kind.mediaDirectory)Cache", isDirectory: true) : cacheRootURL
        guard hasAFolder(moduleID, otherModulesOfKind: otherModulesOfKind) else {
            return Folders(read: [], install: root, anchor: anchor, kind: kind)
        }
        let folder = root.appendingPathComponent(moduleID, isDirectory: true)
        return Folders(
            read: [folder], install: folder, anchor: anchor,
            kindOnly: kind.usesPlainNames ? [folder] : [], kind: kind
        )
    }

    /// Whether a module may have a folder of its own here: its ID one name a
    /// folder can have, and no other module of its kind, `otherModulesOfKind`,
    /// spelled apart from it only as the volume does not tell names apart.
    private static func hasAFolder(_ moduleID: String, otherModulesOfKind: [String]) -> Bool {
        let key = fileSystemKey(moduleID)
        return isFolderName(moduleID) && !otherModulesOfKind.contains(where: {
            // As bytes, so a spelling only normalization tells apart is
            // another module here, as it is to the library.
            !$0.utf8.elementsEqual(moduleID.utf8) && fileSystemKey($0) == key
        })
    }

    /// Whether a module ID is one name a folder can have: not empty, not
    /// `.` or `..`, and with no separator in it.
    ///
    /// Read as bytes: a `/` with a combining mark after it is one
    /// `Character`, which `String.contains` does not take for a `/`, but
    /// the file system still reads as a separator. Found by Codex.
    static func isFolderName(_ moduleID: String) -> Bool {
        let bytes = Array(moduleID.utf8)
        return !bytes.isEmpty && bytes != Array(".".utf8) && bytes != Array("..".utf8)
            && !bytes.contains { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "\\") || $0 == 0 }
    }

    /// The folders under a library's `Media` that are not one book's.
    private static let reservedMediaFolders: Set<String> = Set(
        (Kind.allCases.map(\.folder) + ["Modules"] + LampMediaScope.allCases.map(\.folder)).map(fileSystemKey)
    )

    /// A name as a case-insensitive, normalization-insensitive volume — the
    /// Mac's and the phone's — tells names apart: `Bookſ` is `Books` there,
    /// and `Study` is `study`.
    public static func fileSystemKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
    }

    /// Where, inside a module's folder, the picture it names is kept, or nil
    /// for a name no device can keep and publish.
    ///
    /// A book names its pictures as written in its metadata, which may be
    /// percent-escaped: the file is kept under the name decoded. A name that
    /// climbs out of the folder, or that decodes to one sync cannot carry — a
    /// hidden file, say — is refused here, so that an import refuses it too
    /// rather than keep a picture that never reaches another device.
    ///
    /// A commentary or lexicon name is plain (`isPlainMediaPath`), and kept as it is:
    /// there is nothing in it to decode. Its compiler asks this too, so a
    /// name it lets into a module is one every device finds.
    public static func relativePath(forFilename filename: String, kind: Kind = .book) -> String? {
        switch kind {
        case .book:
            guard let relative = LampPortableBookJSON.safeRelativeMediaPath(filename),
                  isPublishable(relative) else { return nil }
            return relative
        case .commentary, .dictionary:
            return isPlainMediaPath(filename) && isPublishable(filename) ? filename : nil
        }
    }

    /// A commentary or lexicon media name: one name of ASCII letters, digits, `.`,
    /// `_` and `-`, not starting with `.`, 255 bytes at most — no folders, as
    /// none of the study Bible's has.
    /// Each looser rule review found one more name that escaped it — a
    /// scheme kept as a folder, a percent escape, a part too long, a `/`
    /// before a combining mark read as no boundary, a path past `PATH_MAX`
    /// once a library's folder is before it — three rounds running. Found
    /// by Codex. The study Bible's 314 names, the longest 61 bytes, all
    /// keep to it.
    static func isPlainMediaPath(_ filename: String) -> Bool {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-".utf8)
        let bytes = filename.utf8
        guard (1...255).contains(bytes.count) else { return false }
        return bytes.first != UInt8(ascii: ".") && bytes.allSatisfy(allowed.contains)
    }

    /// Where a picture a module names is put when it is brought in with the
    /// module — an import, or a download by name — or nil for a name
    /// `relativePath(forFilename:kind:)` refuses for the folders' kind.
    public static func installURL(
        forFilename filename: String,
        in folders: Folders,
        fileManager: FileManager = .default
    ) -> URL? {
        // Folders that read nowhere install nowhere, and a commentary's
        // only under its own spelling (`isNamedAsItself`).
        guard !folders.read.isEmpty,
              !folders.kind.usesPlainNames || isNamedAsItself(folders.install, fileManager: fileManager),
              let relative = relativePath(forFilename: filename, kind: folders.kind) else { return nil }
        let url = folders.install.appendingPathComponent(relative)
        return isReachedWithoutLinks(url, from: folders.install, anchor: folders.anchor, fileManager: fileManager)
            ? url : nil
    }

    /// Where a picture a module names is, or nil when it is nowhere here.
    ///
    /// The folders' kind decides the names taken. A web address is a book's
    /// own answer. A commentary names none, so that reading one fetches
    /// nothing: its name is plain or no picture. A relative path that climbs
    /// out of the folders, or names nothing, is no picture, and neither is
    /// one reached through a link: gathering skips links, and the reader must
    /// not show what a sync would not publish.
    ///
    /// The name decoded is looked for first, as `relativePath(forFilename:)`
    /// keeps it, in every folder before the name as written in any: a phone
    /// kept its pictures under the metadata's own spelling, escapes and all,
    /// before the name was decoded, and those files are its only copy, but an
    /// old copy under that spelling must not hide the current one. A name
    /// `relativePath(forFilename:kind:)` refuses is no picture under either
    /// spelling, so that what is shown is what an import accepts.
    public static func url(
        for filename: String,
        in folders: Folders,
        fileManager: FileManager = .default
    ) -> URL? {
        url(for: filename, in: folders, roots: spelledRoots(folders, fileManager: fileManager), fileManager: fileManager)
    }

    /// `url(for:in:)` for many names in one module's folders: a
    /// commentary's are asked their spelling once (`isNamedAsItself`), not
    /// once for each name, which cost the Mac 2.7 s over a thousand
    /// pictures. For one scan; a folder renamed after it is not seen.
    public static func lookUp(in folders: Folders, fileManager: FileManager = .default) -> (String) -> URL? {
        let roots = spelledRoots(folders, fileManager: fileManager)
        return { url(for: $0, in: folders, roots: roots, fileManager: fileManager) }
    }

    /// The folders a lookup reads: a commentary's only under its own
    /// spelling, so a removed `Study`'s is never shown as a later `study`'s
    /// (`isNamedAsItself`). Found by Codex.
    private static func spelledRoots(_ folders: Folders, fileManager: FileManager) -> [URL] {
        folders.kind.usesPlainNames
            ? folders.read.filter { isNamedAsItself($0, fileManager: fileManager) } : folders.read
    }

    private static func url(
        for filename: String, in folders: Folders, roots: [URL], fileManager: FileManager
    ) -> URL? {
        if folders.kind == .book, let remote = URL(string: filename),
           let scheme = remote.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            return remote
        }
        guard let decoded = relativePath(forFilename: filename, kind: folders.kind) else { return nil }
        var names = [decoded]
        if let literal = literalRelativePath(filename), literal != decoded { names.append(literal) }
        for name in names {
            for root in roots {
                let url = root.appendingPathComponent(name)
                // A file, not a folder of that name: a folder would be shown
                // as nothing, and copied whole by an import.
                guard isRegularFile(url, fileManager: fileManager),
                      isReachedWithoutLinks(url, from: root, anchor: folders.anchor, fileManager: fileManager)
                else { continue }
                return url
            }
        }
        return nil
    }

    /// The pictures to publish for `moduleIDs`, gathered from each book's
    /// folders in the reader's order. A path found in an earlier folder wins,
    /// as it does for the reader, so what is published is what is shown.
    ///
    /// Only for the books named: the books in the library, and any the server
    /// already names. That is what keeps a picture belonging to something
    /// else — a commentary's, a note's — from going up as a book's when it
    /// shares a folder with them. Links are skipped: what one points at is
    /// not this library's to publish.
    public static func outgoing(
        forBookModuleIDs moduleIDs: Set<String>,
        folders: (String) -> Folders,
        fileManager: FileManager = .default
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        gathered(moduleIDs, as: .book, fileManager: fileManager, folders: folders) {
            try LampSyncFolderLayout.bookMediaPath(moduleID: $0, path: $1)
        }
    }

    /// Each module's files in the reader's order, at the server path
    /// `remotePath` gives for a module ID and a file's path in its folder.
    /// Only from folders of `kind`: another kind's are not this kind's to
    /// publish, whatever the caller handed in.
    private static func gathered(
        _ moduleIDs: some Sequence<String>,
        as kind: Kind,
        fileManager: FileManager,
        folders: (String) -> Folders,
        remotePath: (String, String) throws -> String
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        var files: [File] = []
        var unplaceable: [Unplaceable] = []
        for moduleID in moduleIDs.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
            var taken = Set<String>()
            let bookFolders = folders(moduleID)
            guard bookFolders.kind == kind else { continue }
            for root in bookFolders.read
            where isReachedWithoutLinks(root, from: root, anchor: bookFolders.anchor, fileManager: fileManager) {
                // Published under the file's own spelling, which on a volume
                // that ignores case can differ from what its module names:
                // only a file renamed by hand does, as the converter writes
                // both from one name, and a server that tells case apart
                // then holds it where a fetch by the declared name misses it.
                for (relative, url) in regularFiles(under: root, fileManager: fileManager) {
                    guard taken.insert(relative).inserted else { continue }
                    do {
                        files.append(File(remotePath: try remotePath(moduleID, relative), url: url))
                    } catch {
                        unplaceable.append(Unplaceable(
                            path: "\(moduleID)/\(relative)",
                            reason: error.localizedDescription
                        ))
                    }
                }
            }
        }
        return (files, unplaceable)
    }

    /// The pictures a pass publishes: those of the device's own books and of
    /// any book the server already holds pictures for.
    ///
    /// Where an ID is also held here as another kind of module, compared as
    /// the volume compares folder names, only its `kindOnly` folders are
    /// gathered: in a folder both claim, whose a file is cannot be told, but
    /// in one only books write to it is the book's.
    public static func outgoing(
        books: Set<String>,
        otherModules: Set<String>,
        remotePaths: some Sequence<String>,
        folders: (String) -> Folders,
        fileManager: FileManager = .default
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        let others = Set(otherModules.map(fileSystemKey))
        let ids = books.union(bookModuleIDs(inRemotePaths: remotePaths))
        return outgoing(forBookModuleIDs: ids, fileManager: fileManager) { moduleID in
            let bookFolders = folders(moduleID)
            guard others.contains(fileSystemKey(moduleID)) else { return bookFolders }
            return Folders(
                read: bookFolders.read.filter(bookFolders.kindOnly.contains),
                install: bookFolders.install,
                anchor: bookFolders.anchor,
                kindOnly: bookFolders.kindOnly,
                kind: bookFolders.kind
            )
        }
    }

    /// The books whose pictures a pass publishes: the device's own books, and
    /// those the server already holds pictures for, so a picture already
    /// there keeps its book.
    ///
    /// Less any ID this device holds as another kind of module, compared as
    /// the volume compares folder names — the device's own books included. A
    /// book deleted elsewhere can leave its pictures on the server, and a book
    /// `Study` here beside a commentary `study` shares its folder: either way
    /// the commentary's own pictures would be published as the book's. Where
    /// two kinds of module claim one folder, whose a file is cannot be told,
    /// so none of it goes up as a book's.
    public static func publishedBookModuleIDs(
        books: Set<String>,
        otherModules: Set<String>,
        remotePaths: some Sequence<String>
    ) -> Set<String> {
        let others = Set(otherModules.map(fileSystemKey))
        return books.union(bookModuleIDs(inRemotePaths: remotePaths)).filter {
            !others.contains(fileSystemKey($0))
        }
    }

    /// The books a set of server paths holds pictures for.
    public static func bookModuleIDs(inRemotePaths paths: some Sequence<String>) -> Set<String> {
        Set(paths.compactMap { path in
            guard LampSyncFolderLayout.kind(of: path) == .bookMedia else { return nil }
            return LampPath.components(path).dropFirst().first
        })
    }

    /// Where a picture that arrives at `remotePath` is put, or nil for a path
    /// that is not a book's picture, or one that would be written through a
    /// link into somewhere else.
    ///
    /// The path is taken as it is, not decoded: it is the name the file had
    /// where it was gathered, and two files whose names differ only by an
    /// escape (`Figure%20A.png` and `Figure A.png`) are two files.
    ///
    /// `otherModules`: the IDs this device holds as other kinds of module,
    /// for a device that keeps every module's pictures in one folder per ID,
    /// as the phone does. A picture for a book whose folder is one of theirs
    /// — a deleted book `Study`'s, beside a commentary `study` — is refused
    /// rather than written over the commentary's own.
    public static func installURL(
        forRemotePath remotePath: String,
        folders: (String) -> Folders,
        otherModules: Set<String> = [],
        fileManager: FileManager = .default
    ) -> URL? {
        // `kind(of:)` has checked every component already: none empty, none
        // hidden or climbing (`..` is hidden), none with a backslash.
        guard LampSyncFolderLayout.kind(of: remotePath) == .bookMedia else { return nil }
        let components = LampPath.components(remotePath)
        guard components.count >= 3,
              !Set(otherModules.map(fileSystemKey)).contains(fileSystemKey(components[1]))
        else { return nil }
        let bookFolders = folders(components[1])
        guard bookFolders.kind == .book, !bookFolders.read.isEmpty else { return nil }
        let url = bookFolders.install.appendingPathComponent(components.dropFirst(2).joined(separator: "/"))
        return isReachedWithoutLinks(url, from: bookFolders.install, anchor: bookFolders.anchor, fileManager: fileManager)
            ? url : nil
    }

    // MARK: - Plain names

    /// Build a module's folders against every spelling known to this pass.
    public typealias PlainFolders = (_ moduleID: String, _ otherModulesOfKind: [String]) -> Folders
    public typealias CommentaryFolders = PlainFolders
    public typealias DictionaryFolders = PlainFolders

    /// Only publish files from this kind's own folders.
    private static func outgoing(
        modules moduleIDs: [String], kind: Kind,
        folders: (String) -> Folders,
        fileManager: FileManager
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        gathered(moduleIDs, as: kind, fileManager: fileManager, folders: { moduleID in
            let given = folders(moduleID)
            return Folders(
                read: given.read.filter { given.kindOnly.contains($0) && isNamedAsItself($0, fileManager: fileManager) },
                install: given.install,
                anchor: given.anchor, kindOnly: given.kindOnly, kind: given.kind
            )
        }) { moduleID, filename in
            if let reason = unsynced(moduleID, kind: kind) { throw reason }
            return try kind.remotePath(moduleID, filename)
        }
    }

    public struct UnsyncedID: LocalizedError, Equatable, Sendable {
        public let moduleID: String
        private let kind: Kind

        public init(moduleID: String, kind: Kind = .commentary) {
            self.moduleID = moduleID
            self.kind = kind
        }

        public var errorDescription: String? {
            "This \(kind.moduleKind.rawValue)'s pictures don't sync: its ID, \(moduleID), isn't a plain name of ASCII letters, digits, '.', '_' and '-'."
        }
    }

    public typealias UnsyncedCommentaryID = UnsyncedID

    package static func unsynced(_ moduleID: String, kind: Kind) -> UnsyncedID? {
        isPlainMediaPath(moduleID) ? nil : UnsyncedID(moduleID: moduleID, kind: kind)
    }

    public static func unsynced(commentaryID moduleID: String) -> UnsyncedCommentaryID? {
        unsynced(moduleID, kind: .commentary)
    }

    public static func unsynced(dictionaryID moduleID: String) -> UnsyncedID? {
        unsynced(moduleID, kind: .dictionary)
    }

    public typealias CommentaryIDs = PlainIDs
    public typealias DictionaryIDs = PlainIDs

    /// Installed modules and those named by the server, for one kind.
    /// Two spellings that share a folder on disk get no folder at all.
    /// Keep byte-distinct IDs, even when Swift considers their strings equal.
    public struct PlainIDs: Equatable, Sendable {
        package let kind: Kind
        public let ids: [String]
        let spellings = SpellingChecks()

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.kind == rhs.kind && lhs.ids.elementsEqual(rhs.ids, by: { $0.utf8.elementsEqual($1.utf8) })
        }

        /// The server's pictures of this kind, by their path as a pass folds
        /// paths (`LampSyncBundlePass.folded`), each spelling the server has.
        let named: [String: [String]]

        public init(commentaries: [String], remotePaths: some Sequence<String>) {
            self.init(kind: .commentary, modules: commentaries, remotePaths: remotePaths)
        }

        public init(dictionaries: [String], remotePaths: some Sequence<String>) {
            self.init(kind: .dictionary, modules: dictionaries, remotePaths: remotePaths)
        }

        package init(kind: Kind, modules: [String], remotePaths: some Sequence<String>) {
            self.kind = kind
            var ids: [String] = []
            var seen = Set<LampExactID>()
            func add(_ id: String) {
                if seen.insert(LampExactID(id)).inserted { ids.append(id) }
            }
            modules.forEach(add)
            var named: [String: [String]] = [:]
            for path in remotePaths where LampSyncFolderLayout.kind(of: path) == kind.mediaKind {
                if let id = LampPath.components(path).dropFirst().first { add(id) }
                named[LampSyncBundlePass.folded(path), default: []].append(path)
            }
            self.ids = ids
            self.named = named
        }

        /// Whether the server holds `path` only under another spelling: a
        /// fetch of it by name from a server that ignores case returns that
        /// other file.
        func namesOnlyAnotherSpelling(of path: String) -> Bool {
            guard let spellings = named[LampSyncBundlePass.folded(path)] else { return false }
            return !spellings.contains(path)
        }

        /// These with `moduleID`, which a path or a caller names, among them.
        func including(_ moduleID: String) -> [String] {
            ids.contains(where: { $0.utf8.elementsEqual(moduleID.utf8) }) ? ids : ids + [moduleID]
        }
    }

    /// Publish only this kind's pictures, even when another kind shares an ID.
    public static func outgoing(
        ids: PlainIDs,
        folders: PlainFolders,
        fileManager: FileManager = .default
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        outgoing(modules: ids.ids, kind: ids.kind, folders: { folders($0, ids.ids) }, fileManager: fileManager)
    }

    /// `outgoing(ids:folders:)`, for the commentaries installed here and
    /// those the server names in `remotePaths`.
    public static func outgoing(
        commentaries: [String],
        remotePaths: some Sequence<String>,
        folders: CommentaryFolders,
        fileManager: FileManager = .default
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        outgoing(
            ids: CommentaryIDs(commentaries: commentaries, remotePaths: remotePaths),
            folders: folders, fileManager: fileManager
        )
    }

    public static func outgoing(
        dictionaries: [String], remotePaths: some Sequence<String>,
        folders: DictionaryFolders, fileManager: FileManager = .default
    ) -> (files: [File], unplaceable: [Unplaceable]) {
        outgoing(ids: DictionaryIDs(dictionaries: dictionaries, remotePaths: remotePaths),
                 folders: folders, fileManager: fileManager)
    }

    /// The commentaries a set of server paths holds pictures for.
    public static func commentaryModuleIDs(inRemotePaths paths: some Sequence<String>) -> Set<String> {
        Set(paths.compactMap { path in
            guard LampSyncFolderLayout.kind(of: path) == .commentaryMedia else { return nil }
            return LampPath.components(path).dropFirst().first
        })
    }

    public static func installURL(
        forCommentaryRemotePath remotePath: String, ids: CommentaryIDs,
        folders: CommentaryFolders, fileManager: FileManager = .default
    ) -> URL? {
        guard ids.kind == .commentary else { return nil }
        return installURL(forPlainRemotePath: remotePath, ids: ids, folders: folders, fileManager: fileManager)
    }

    /// Install only into this dictionary's own folder under its spelling.
    public static func installURL(
        forDictionaryRemotePath remotePath: String, ids: DictionaryIDs,
        folders: DictionaryFolders, fileManager: FileManager = .default
    ) -> URL? {
        guard ids.kind == .dictionary else { return nil }
        return installURL(forPlainRemotePath: remotePath, ids: ids, folders: folders, fileManager: fileManager)
    }

    package static func installURL(
        forPlainRemotePath remotePath: String, ids: PlainIDs,
        folders: PlainFolders, fileManager: FileManager
    ) -> URL? {
        guard LampSyncFolderLayout.kind(of: remotePath) == ids.kind.mediaKind else { return nil }
        let components = LampPath.components(remotePath)
        let here = folders(components[1], ids.including(components[1]))
        guard installsInto(here, fileManager: fileManager, ids: ids) else { return nil }
        let url = here.install.appendingPathComponent(components[2])
        return isReachedWithoutLinks(url, from: here.install, anchor: here.anchor, fileManager: fileManager) ? url : nil
    }

    /// `installURL(forCommentaryRemotePath:ids:folders:)`, for the
    /// commentaries installed here and those the server names in
    /// `remotePaths`. A pass taking in many pictures builds the IDs once.
    public static func installURL(
        forCommentaryRemotePath remotePath: String,
        commentaries: [String],
        remotePaths: some Sequence<String>,
        folders: CommentaryFolders,
        fileManager: FileManager = .default
    ) -> URL? {
        installURL(
            forCommentaryRemotePath: remotePath,
            ids: CommentaryIDs(commentaries: commentaries, remotePaths: remotePaths),
            folders: folders, fileManager: fileManager
        )
    }

    /// The files a commentary names in its `media_json`, one per volume, to
    /// fetch when it is installed: `referencedMedia(ofCommentary:media:…)`
    /// for each volume's entries, decoded as a reader decodes them. A
    /// volume whose `media_json` is not a list names nothing, and nor does
    /// an entry a reader cannot read.
    public static func referencedMedia(
        ofCommentary moduleID: String,
        mediaJSON: [String?],
        ids: CommentaryIDs,
        folders: CommentaryFolders,
        fileManager: FileManager = .default
    ) -> [LampSyncReferencedMedia.Item] {
        let media = mediaJSON.flatMap { json -> [LampBookMedia] in
            guard let json,
                  let entries = try? JSONDecoder().decode([ReadableMedia].self, from: Data(json.utf8))
            else { return [] }
            return entries.compactMap(\.media)
        }
        return referencedMedia(ofCommentary: moduleID, media: media, ids: ids, folders: folders, fileManager: fileManager)
    }

    /// `referencedMedia(ofCommentary:mediaJSON:ids:folders:)`, for the
    /// commentaries installed here and those the server names in
    /// `remotePaths`.
    public static func referencedMedia(
        ofCommentary moduleID: String,
        mediaJSON: [String?],
        commentaries: [String],
        remotePaths: some Sequence<String>,
        folders: CommentaryFolders,
        fileManager: FileManager = .default
    ) -> [LampSyncReferencedMedia.Item] {
        referencedMedia(
            ofCommentary: moduleID, mediaJSON: mediaJSON,
            ids: CommentaryIDs(commentaries: commentaries, remotePaths: remotePaths),
            folders: folders, fileManager: fileManager
        )
    }

    /// One media entry, or nil for one a reader cannot read, so that one
    /// such entry does not cost the volume the rest.
    private struct ReadableMedia: Decodable {
        let media: LampBookMedia?

        init(from decoder: any Decoder) throws {
            media = try? LampBookMedia(from: decoder)
        }
    }

    /// The files a commentary's media names, every volume's together, to
    /// fetch when it is installed: each one's server path and where it is
    /// put here, for `LampSyncReferencedMedia.downloadMissing`, which
    /// fetches only what is not here already. Its folders are built against
    /// `ids` (`CommentaryIDs`).
    ///
    /// A name that is not one plain name, or whose place here is reached
    /// through a link, is left out: its compiler refuses such a name, so no
    /// device could have published it. A series' volumes share one folder,
    /// so a file several entries name is fetched once. Nothing is, where the
    /// folder is not this commentary's to write (`installsInto`).
    public static func referencedMedia(
        ofCommentary moduleID: String,
        media: [LampBookMedia],
        ids: CommentaryIDs,
        folders: CommentaryFolders,
        fileManager: FileManager = .default
    ) -> [LampSyncReferencedMedia.Item] {
        guard ids.kind == .commentary else { return [] }
        return referencedMedia(moduleID, media: media, ids: ids, folders: folders, fileManager: fileManager)
    }

    /// The files to fetch by name from all articles of one dictionary.
    public static func referencedMedia(
        ofDictionary moduleID: String, media: [LampBookMedia], ids: DictionaryIDs,
        folders: DictionaryFolders, fileManager: FileManager = .default
    ) -> [LampSyncReferencedMedia.Item] {
        guard ids.kind == .dictionary else { return [] }
        return referencedMedia(moduleID, media: media, ids: ids, folders: folders, fileManager: fileManager)
    }

    private static func referencedMedia(
        _ moduleID: String, media: [LampBookMedia], ids: PlainIDs,
        folders: PlainFolders, fileManager: FileManager
    ) -> [LampSyncReferencedMedia.Item] {
        let here = folders(moduleID, ids.including(moduleID))
        guard installsInto(here, fileManager: fileManager, ids: ids) else { return [] }
        var items: [LampSyncReferencedMedia.Item] = []
        var taken = Set<String>()
        for entry in media {
            let filename = entry.filename
            // Not a name the server holds only under another spelling: from a
            // server that ignores case, `plate.jpg` asked for is `Plate.jpg`'s
            // bytes, an older picture, taken for this one. Found by Codex.
            guard relativePath(forFilename: filename, kind: ids.kind) == filename,
                  let remotePath = try? ids.kind.remotePath(moduleID, filename),
                  !ids.namesOnlyAnotherSpelling(of: remotePath),
                  taken.insert(fileSystemKey(filename)).inserted
            else { continue }
            let url = here.install.appendingPathComponent(filename)
            guard isReachedWithoutLinks(
                url, from: here.install, anchor: here.anchor, fileManager: fileManager
            ) else { continue }
            items.append(.init(remotePath: remotePath, localURL: url))
        }
        return items
    }

    /// `referencedMedia(ofCommentary:media:ids:folders:)`, for the
    /// commentaries installed here and those the server names in
    /// `remotePaths`.
    public static func referencedMedia(
        ofCommentary moduleID: String,
        media: [LampBookMedia],
        commentaries: [String],
        remotePaths: some Sequence<String>,
        folders: CommentaryFolders,
        fileManager: FileManager = .default
    ) -> [LampSyncReferencedMedia.Item] {
        referencedMedia(
            ofCommentary: moduleID, media: media,
            ids: CommentaryIDs(commentaries: commentaries, remotePaths: remotePaths),
            folders: folders, fileManager: fileManager
        )
    }

    /// Never write into a shared folder or one belonging to a different kind.
    private static func installsInto(
        _ folders: Folders, fileManager: FileManager, ids: PlainIDs
    ) -> Bool {
        folders.kind == ids.kind && !folders.read.isEmpty && folders.kindOnly.contains(folders.install)
            && ids.spellings.isNamedAsItself(folders.install, fileManager: fileManager)
    }

    /// `isNamedAsItself`'s answers for one pass, one for each folder: a
    /// thousand pictures arriving for one commentary list its parent once.
    ///
    /// Only a folder there under its own spelling is kept, which nothing in
    /// a pass undoes. A folder not there yet, and one there under another
    /// spelling, is asked again each time: `Study` put back in Finder or
    /// Files while the pass runs turns the first into the second, and
    /// `study` must then take nothing in. Found by Codex.
    final class SpellingChecks: @unchecked Sendable {
        private let lock = NSLock()
        private var present: Set<String> = []

        func isNamedAsItself(_ folder: URL, fileManager: FileManager) -> Bool {
            let key = folder.standardizedFileURL.path
            if lock.withLock({ present.contains(key) }) { return true }
            let answer = LampBookMediaFiles.isNamedAsItself(folder, fileManager: fileManager)
            // Named as itself and there: its parent lists its own spelling.
            if answer, fileManager.fileExists(atPath: folder.path) {
                lock.withLock { _ = present.insert(key) }
            }
            return answer
        }
    }

    /// Whether a commentary's folder is there, if at all, under its own
    /// spelling: its parent's listing holds no name the volume takes for it
    /// unless one is its name byte for byte. On a volume that ignores case,
    /// `Media/Commentaries/study` opens a removed `Study`'s folder, whose
    /// pictures are not this commentary's; it reads nothing and takes
    /// nothing in. Found by Codex, as the Mac already checks for itself.
    ///
    /// A parent that is not there holds nothing of another's: the folder is
    /// made under this name. One there that cannot be listed, for want of
    /// permission or a failed read, says nothing of whose its folder is, so
    /// it is no commentary's. Found by Codex.
    static func isNamedAsItself(_ folder: URL, fileManager: FileManager) -> Bool {
        let parent = folder.deletingLastPathComponent().path
        let entries: [String]
        do {
            entries = try fileManager.contentsOfDirectory(atPath: parent)
        } catch {
            return !fileManager.fileExists(atPath: parent)
        }
        return names(folder.lastPathComponent, itselfAmong: entries)
    }

    /// Whether `name`, in a folder listing `entries`, is there as itself or
    /// not at all, rather than only under a spelling the volume takes for it.
    ///
    /// The rule `isNamedAsItself` applies to one listing of a commentary
    /// folder's parent, for a caller that lists that parent once and asks of
    /// each folder in it: a listing for each picture cost the Mac 2.7 s over
    /// a thousand of them.
    public static func names(_ name: String, itselfAmong entries: [String]) -> Bool {
        let key = fileSystemKey(name)
        let alike = entries.filter { fileSystemKey($0) == key }
        return alike.isEmpty || alike.contains { $0.utf8.elementsEqual(name.utf8) }
    }

    /// A name as written, if it is a safe, publishable path without decoding.
    private static func literalRelativePath(_ filename: String) -> String? {
        guard let relative = LampPortableBookJSON.safeLiteralMediaPath(filename) else { return nil }
        return isPublishable(relative) ? relative : nil
    }

    /// Whether `url` is a file of its own, not a folder or a link.
    private static func isRegularFile(_ url: URL, fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }

    /// Whether sync can carry a file at this path inside a book's folder.
    private static func isPublishable(_ relative: String) -> Bool {
        (try? LampSyncFolderLayout.bookMediaPath(moduleID: "book", path: relative)) != nil
    }

    /// Whether `url` lies under `root` through real folders alone: nothing
    /// below `anchor` (or from `root`, without one) down to `url`, `url`
    /// included, a link. A link could have a picture shown from, or written into, a
    /// folder that is not this book's. A part that does not exist yet is no
    /// link, and is made under the real folders checked above it.
    ///
    /// Paths are taken apart as the file system does, at every `/`
    /// (`fileSystemComponents`): split as `Character`s, a module ID that
    /// begins with a combining mark joined the `/` before it, and a linked
    /// `Media/Commentaries` above it went unchecked. Found by Codex.
    static func isReachedWithoutLinks(
        _ url: URL, from root: URL, anchor: URL? = nil, fileManager: FileManager
    ) -> Bool {
        let sameBytes = { (one: String, other: String) in one.utf8.elementsEqual(other.utf8) }
        let rootParts = fileSystemComponents(root)
        let parts = fileSystemComponents(url)
        guard parts.starts(with: rootParts, by: sameBytes) else { return false }
        var start = rootParts.count
        if let anchor {
            let anchorParts = fileSystemComponents(anchor)
            guard rootParts.starts(with: anchorParts, by: sameBytes) else { return false }
            start = anchorParts.count
        }
        // Standardizing has taken out every `.` and `..` it saw; one left
        // would climb when the file system reads it.
        guard !parts.dropFirst(start).contains(where: { $0 == "." || $0 == ".." }) else { return false }
        func isLink(_ count: Int) -> Bool {
            let path = "/" + parts.prefix(count).joined(separator: "/")
            return (try? fileManager.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeSymbolicLink
        }
        // The anchor is the device's own folder, and may itself be reached
        // through a link — a library moved to another disk and linked back.
        // Below it, nothing may be.
        if anchor == nil, isLink(start) { return false }
        return !(start..<parts.count).contains { isLink($0 + 1) }
    }

    /// A file URL's path in the parts the file system reads, split at every
    /// `/` scalar.
    static func fileSystemComponents(_ url: URL) -> [String] {
        // Standardization can shorten an existing parent but leave /private on a missing child.
        let path = LampPath.foldingPrivate(url.standardizedFileURL.path)
        return LampPath.components(path, omittingEmptySubsequences: true)
    }

    /// Every regular file under a directory, by its path relative to it.
    private static func regularFiles(under root: URL, fileManager: FileManager) -> [(String, URL)] {
        guard let walker = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var found: [(String, URL)] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ), values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            guard let relative = LampPath.relativePath(of: url, under: root) else { continue }
            found.append((relative, url))
        }
        return found.sorted { $0.0 < $1.0 }
    }
}
