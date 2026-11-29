import Foundation

/// A book's pictures, as files, and a commentary's.
///
/// They are not inside the module: its `media_json` holds only each
/// picture's metadata. So the files are a library's only copy, and a device
/// that drops them shows the book with its pictures missing. This holds the
/// rules every app follows for them:
///
/// - which files are a book's,
/// - where each goes on the server (`BookMedia/<book>/<path>`),
/// - where one that arrives is put,
/// - where a picture a book or a commentary names is found (`Kind`).
///
/// Where an app keeps them is its own, and is handed in as folders, one list
/// per module. The Mac keeps them in its library (`libraryFolders`). The
/// phone keeps them in its module media cache, `ModuleMediaCache/<module>`.
///
/// A commentary's pictures are only found and installed here so far: none
/// goes to the server, or comes from it, until sync has a kind for them.
public enum LampBookMediaFiles {
    /// Which kind of module's pictures a set of folders holds. Each keeps
    /// its own folder in a library, and its own rule for the names it gives.
    public enum Kind: Sendable, CaseIterable {
        /// A book's names are paths, which may be percent-escaped.
        case book
        /// A commentary's names are plain (`isPlainMediaPath`), as its
        /// compiler refuses any other.
        case commentary

        /// The folder under a library's `Media` that holds this kind's
        /// pictures, one folder per module.
        public var folder: String {
            switch self {
            case .book: "Books"
            case .commentary: "Commentaries"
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
        /// The folders among `read` that hold books' pictures alone, which
        /// no other kind of module writes to: the Mac's `Media/Books/<book>`.
        /// Where two kinds of module claim one ID, these are still a book's.
        /// None on a phone, whose cache holds every module's pictures.
        public let bookOnly: [URL]

        public init(read: [URL], install: URL, anchor: URL? = nil, bookOnly: [URL] = [], kind: Kind = .book) {
            self.kind = kind
            self.read = read
            self.install = install
            self.anchor = anchor
            self.bookOnly = bookOnly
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
    /// A commentary's are `Media/Commentaries/<commentary>` alone: it has no
    /// older layout, and none it shares with a book of its ID.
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
    public static func libraryFolders(
        libraryRootURL: URL,
        moduleID: String,
        kind: Kind,
        otherModulesOfKind: [String]
    ) -> Folders {
        let key = fileSystemKey(moduleID)
        guard isFolderName(moduleID), !otherModulesOfKind.contains(where: {
            // As bytes, so a spelling only normalization tells apart is
            // another module here, as it is to the library.
            !$0.utf8.elementsEqual(moduleID.utf8) && fileSystemKey($0) == key
        }) else {
            let nowhere = libraryRootURL.appendingPathComponent("Media/\(kind.folder)", isDirectory: true)
            return Folders(read: [], install: nowhere, anchor: libraryRootURL, kind: kind)
        }
        if kind == .commentary {
            let folder = libraryRootURL.appendingPathComponent(
                "Media/\(kind.folder)/\(moduleID)", isDirectory: true
            )
            return Folders(read: [folder], install: folder, anchor: libraryRootURL, kind: kind)
        }
        var paths = ["Media/Modules/\(moduleID)", "Media/Books/\(moduleID)"]
        if !reservedMediaFolders.contains(fileSystemKey(moduleID)) {
            paths.append("Media/\(moduleID)")
        }
        paths.append("Modules/\(moduleID)/media")
        let read = paths.map { libraryRootURL.appendingPathComponent($0, isDirectory: true) }
        return Folders(read: read, install: read[1], anchor: libraryRootURL, bookOnly: [read[1]])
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
    static func fileSystemKey(_ name: String) -> String {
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
    /// A commentary's name is plain (`isPlainMediaPath`), and kept as it is:
    /// there is nothing in it to decode. Its compiler asks this too, so a
    /// name it lets into a module is one every device finds.
    public static func relativePath(forFilename filename: String, kind: Kind = .book) -> String? {
        switch kind {
        case .book:
            guard let relative = LampPortableBookJSON.safeRelativeMediaPath(filename),
                  isPublishable(relative) else { return nil }
            return relative
        case .commentary:
            return isPlainMediaPath(filename) && isPublishable(filename) ? filename : nil
        }
    }

    /// A commentary's media name: one name of ASCII letters, digits, `.`,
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
        let bytes = Array(filename.utf8)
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
        // Folders that read nowhere install nowhere.
        guard !folders.read.isEmpty,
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
        if folders.kind == .book, let remote = URL(string: filename),
           let scheme = remote.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            return remote
        }
        guard let decoded = relativePath(forFilename: filename, kind: folders.kind) else { return nil }
        var names = [decoded]
        if let literal = literalRelativePath(filename), literal != decoded { names.append(literal) }
        for name in names {
            for root in folders.read {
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
        var files: [File] = []
        var unplaceable: [Unplaceable] = []
        for moduleID in moduleIDs.sorted() {
            var taken = Set<String>()
            let bookFolders = folders(moduleID)
            for root in bookFolders.read
            where isReachedWithoutLinks(root, from: root, anchor: bookFolders.anchor, fileManager: fileManager) {
                for (relative, url) in regularFiles(under: root, fileManager: fileManager) {
                    guard taken.insert(relative).inserted else { continue }
                    do {
                        files.append(File(
                            remotePath: try LampSyncFolderLayout.bookMediaPath(
                                moduleID: moduleID, path: relative
                            ),
                            url: url
                        ))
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
    /// the volume compares folder names, only its `bookOnly` folders are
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
                read: bookFolders.read.filter(bookFolders.bookOnly.contains),
                install: bookFolders.install,
                anchor: bookFolders.anchor,
                bookOnly: bookFolders.bookOnly,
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
            return path.split(separator: "/").dropFirst().first.map(String.init)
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
        let components = remotePath.split(separator: "/").map(String.init)
        guard components.count >= 3,
              !Set(otherModules.map(fileSystemKey)).contains(fileSystemKey(components[1]))
        else { return nil }
        let bookFolders = folders(components[1])
        guard !bookFolders.read.isEmpty else { return nil }
        let url = bookFolders.install.appendingPathComponent(components.dropFirst(2).joined(separator: "/"))
        return isReachedWithoutLinks(url, from: bookFolders.install, anchor: bookFolders.anchor, fileManager: fileManager)
            ? url : nil
    }

    /// A name as written, if it is a safe, publishable path without decoding.
    private static func literalRelativePath(_ filename: String) -> String? {
        let components = filename.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !filename.hasPrefix("/"), !components.isEmpty,
              !components.contains(".."), !components.contains(".") else { return nil }
        let relative = components.joined(separator: "/")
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
        url.standardizedFileURL.path.unicodeScalars.split(separator: "/").map { String(Substring($0)) }
    }

    /// Every regular file under a directory, by its path relative to it.
    private static func regularFiles(under root: URL, fileManager: FileManager) -> [(String, URL)] {
        guard let walker = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let prefix = root.standardizedFileURL.path + "/"
        var found: [(String, URL)] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ), values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            found.append((String(path.dropFirst(prefix.count)), url))
        }
        return found.sorted { $0.0 < $1.0 }
    }
}
