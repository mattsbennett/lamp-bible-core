import Foundation
import Testing
@testable import LampModuleKit

/// A book's pictures are not inside its module, so these files are a
/// library's only copy. One set of rules for every app, with each app's
/// folders handed in. A commentary's are found by the same rules, in its
/// own folder and under its own names.
struct LampBookMediaFilesTests {
    #if canImport(Darwin)
    @Test func aMissingPictureUnderPrivateTmpIsInsideItsFolder() throws {
        let manager = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let picture = root.appendingPathComponent("new/picture.jpg")
        #expect(LampBookMediaFiles.isReachedWithoutLinks(picture, from: root, fileManager: manager))
        try manager.createSymbolicLink(at: root.appendingPathComponent("new"), withDestinationURL: root)
        #expect(!LampBookMediaFiles.isReachedWithoutLinks(picture, from: root, fileManager: manager))
    }
    #endif

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("book-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, at path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: url)
    }

    /// A library's folders for a module of `kind`, alone of its kind here.
    private func libraryFolders(
        _ libraryRoot: URL, _ moduleID: String, _ kind: LampBookMediaFiles.Kind
    ) -> LampBookMediaFiles.Folders {
        LampBookMediaFiles.libraryFolders(libraryRootURL: libraryRoot, moduleID: moduleID, kind: kind, otherModulesOfKind: [])
    }

    /// The phone's folders: one per module, in its module media cache, which
    /// also holds commentaries' and notes' pictures.
    private func phoneFolders(
        _ cache: URL, _ kind: LampBookMediaFiles.Kind = .book
    ) -> (String) -> LampBookMediaFiles.Folders {
        { moduleID in
            let folder = cache.appendingPathComponent(moduleID, isDirectory: true)
            return LampBookMediaFiles.Folders(read: [folder], install: folder, kind: kind)
        }
    }

    @Test(arguments: WorkspacePathExamples.names)
    func markedBooksAndNestedPicturesRoundTrip(_ name: String) throws {
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        let folders = phoneFolders(cache)
        let relative = "\(name)/\(name).jpg"
        let path = try LampSyncFolderLayout.bookMediaPath(moduleID: name, path: relative)
        let ids = LampBookMediaFiles.bookModuleIDs(inRemotePaths: [path])
        #expect(ids.map { Array($0.utf8) } == [Array(name.utf8)])
        let target = try #require(LampBookMediaFiles.installURL(forRemotePath: path, folders: folders))
        #expect(target.path.utf8.elementsEqual(cache.appendingPathComponent(name + "/" + relative).path.utf8))
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("picture".utf8).write(to: target)
        #expect(LampBookMediaFiles.url(for: relative, in: folders(name)) == target)
        let outgoing = LampBookMediaFiles.outgoing(forBookModuleIDs: [name], folders: folders)
        #expect(outgoing.files.map { Array($0.remotePath.utf8) } == [Array(path.utf8)])
    }

    @Test func aMarkCannotHideAnAbsoluteOrClimbingMediaPath() {
        for path in ["/\u{301}cover.jpg", "%2F\u{FF9E}cover.jpg", "../\u{301}cover.jpg", "a\\\u{301}cover.jpg"] {
            #expect(LampPortableBookJSON.safeRelativeMediaPath(path) == nil)
            #expect(!LampPortableBookJSON.isSafeFilename(path.removingPercentEncoding ?? path))
        }
    }

    @Test func aLibraryInstallsWhereItsReaderLooksSecond() {
        let root = URL(fileURLWithPath: "/library", isDirectory: true)
        let folders = LampBookMediaFiles.libraryFolders(libraryRootURL: root, moduleID: "atonement")
        #expect(folders.read.map(\.path) == [
            "/library/Media/Modules/atonement",
            "/library/Media/Books/atonement",
            "/library/Media/atonement",
            "/library/Modules/atonement/media",
        ])
        #expect(folders.install == folders.read[1], "what arrives is what the reader finds")
    }

    @Test func aPictureIsFoundInTheFirstFolderThatHasIt() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("old layout", at: "Media/Modules/a-book/images/cover.jpg", in: library)
        try write("synced", at: "Media/Books/a-book/images/cover.jpg", in: library)
        try write("synced", at: "Media/Books/a-book/plate.jpg", in: library)
        let folders = LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: "a-book")

        #expect(LampBookMediaFiles.url(for: "images/cover.jpg", in: folders)
            == library.appendingPathComponent("Media/Modules/a-book/images/cover.jpg"))
        #expect(LampBookMediaFiles.url(for: "plate.jpg", in: folders)
            == library.appendingPathComponent("Media/Books/a-book/plate.jpg"))
        #expect(LampBookMediaFiles.url(for: "missing.jpg", in: folders) == nil)
        #expect(LampBookMediaFiles.url(for: "../../secrets.txt", in: folders) == nil)
        #expect(LampBookMediaFiles.url(for: "https://example.com/image.jpg", in: folders)
            == URL(string: "https://example.com/image.jpg"))
    }

    /// Gathered from every folder the reader looks in, in its order, so what
    /// is published is what the reader would show.
    @Test func aBooksPicturesAreGatheredInTheReadersOrder() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("preferred", at: "Media/Modules/atonement/plates/one.jpg", in: library)
        try write("shadowed", at: "Media/Books/atonement/plates/one.jpg", in: library)
        try write("only here", at: "Media/Books/atonement/two.jpg", in: library)
        try write("legacy", at: "Modules/atonement/media/three.jpg", in: library)
        try write("another book", at: "Media/Books/ignored/four.jpg", in: library)

        let found = LampBookMediaFiles.outgoing(forBookModuleIDs: ["atonement"]) {
            LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: $0)
        }

        #expect(found.unplaceable.isEmpty)
        #expect(found.files.map(\.remotePath) == [
            "BookMedia/atonement/plates/one.jpg",
            "BookMedia/atonement/two.jpg",
            "BookMedia/atonement/three.jpg",
        ])
        #expect(try Data(contentsOf: #require(found.files.first).url) == Data("preferred".utf8))
    }

    /// The phone keeps every module's pictures in one cache. Only the books'
    /// go up as books': a commentary's picture published under `BookMedia`
    /// would be a picture no book has, on every device.
    @Test func anotherModulesPicturesInTheSameFolderAreNotABooks() throws {
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("a plate", at: "atonement/plate.jpg", in: cache)
        try write("a commentary's map", at: "nic-commentary/map.jpg", in: cache)

        let found = LampBookMediaFiles.outgoing(
            forBookModuleIDs: ["atonement"], folders: phoneFolders(cache)
        )

        #expect(found.files.map(\.remotePath) == ["BookMedia/atonement/plate.jpg"])
    }

    @Test func linksAndHiddenFilesAreNotPublished() throws {
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("a plate", at: "atonement/plate.jpg", in: cache)
        try write("finder", at: "atonement/.DS_Store", in: cache)
        try write("elsewhere", at: "outside/secret.jpg", in: cache)
        try FileManager.default.createSymbolicLink(
            at: cache.appendingPathComponent("atonement/link.jpg"),
            withDestinationURL: cache.appendingPathComponent("outside/secret.jpg")
        )

        let found = LampBookMediaFiles.outgoing(
            forBookModuleIDs: ["atonement"], folders: phoneFolders(cache)
        )

        #expect(found.files.map(\.remotePath) == ["BookMedia/atonement/plate.jpg"])
    }

    @Test func aPictureThatArrivesGoesToTheInstallFolder() {
        let library = URL(fileURLWithPath: "/library", isDirectory: true)
        let folders: (String) -> LampBookMediaFiles.Folders = {
            LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: $0)
        }
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/atonement/plates/one.jpg", folders: folders)?.path
            == "/library/Media/Books/atonement/plates/one.jpg")
        #expect(LampBookMediaFiles.installURL(forRemotePath: "NoteMedia/notes/1001001/a.jpg", folders: folders) == nil)
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/atonement/../x.jpg", folders: folders) == nil)
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/atonement", folders: folders) == nil)
    }

    /// A server path is the name the file had where it was gathered. Two
    /// files whose names differ by an escape are two files, and installing
    /// one must not replace the other.
    @Test func aServerPathIsInstalledAsItIsNotDecoded() {
        let library = URL(fileURLWithPath: "/library", isDirectory: true)
        let folders: (String) -> LampBookMediaFiles.Folders = {
            LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: $0)
        }
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/a/Figure%20A.png", folders: folders)?.path
            == "/library/Media/Books/a/Figure%20A.png")
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/a/Figure A.png", folders: folders)?.path
            == "/library/Media/Books/a/Figure A.png")
    }

    /// The phone kept a picture under the metadata's own spelling before the
    /// name was decoded. That file is its only copy, so it is still found.
    @Test func aPictureKeptUnderItsEscapedNameIsStillFound() throws {
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("old", at: "a/plates/Figure%201.png", in: cache)
        let folders = phoneFolders(cache)("a")
        #expect(LampBookMediaFiles.url(for: "plates/Figure%201.png", in: folders)
            == cache.appendingPathComponent("a/plates/Figure%201.png"))
        // The decoded name wins where both are kept.
        try write("new", at: "a/plates/Figure 1.png", in: cache)
        #expect(LampBookMediaFiles.url(for: "plates/Figure%201.png", in: folders)
            == cache.appendingPathComponent("a/plates/Figure 1.png"))
    }

    /// A module whose ID names one of the library's own media folders must
    /// not read that folder, every book's, note's or commentary's pictures,
    /// as its own.
    @Test(arguments: LampBookMediaFiles.Kind.allCases, [
        "Books", "books", "Modules", "Notes", "Devotionals", "Commentaries", "commentaries", "Dictionaries", "dictionaries",
    ])
    func aModuleNamedAfterAMediaFolderDoesNotTakeItOver(_ kind: LampBookMediaFiles.Kind, _ moduleID: String) {
        let root = URL(fileURLWithPath: "/library", isDirectory: true)
        let folders = libraryFolders(root, moduleID, kind)
        #expect(!folders.read.map(\.path).contains("/library/Media/\(moduleID)"))
        #expect(folders.install.path == "/library/Media/\(kind.folder)/\(moduleID)")
    }

    /// Recorded edge, kept as it is rather than fixed: a book whose ID is
    /// `Commentaries` no longer reads `Media/Commentaries`, which holds every
    /// commentary's pictures. A picture such a book kept there under an older
    /// layout, at the top or nested (`nic/map.jpg`, which is also where a
    /// commentary `nic` keeps its own), is no longer found; its own folder
    /// still is. It stays so: a nested file there cannot be told from a
    /// commentary's, and reading the folder would show, and publish, every
    /// commentary's pictures as the book's.
    @Test func aBookCalledCommentariesDoesNotReadTheCommentariesFolder() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("kept beside the commentaries", at: "Media/Commentaries/plate.jpg", in: library)
        try write("a commentary's", at: "Media/Commentaries/nic/map.jpg", in: library)
        try write("the book's own", at: "Media/Books/Commentaries/cover.jpg", in: library)
        let folders = LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: "Commentaries")
        #expect(LampBookMediaFiles.url(for: "plate.jpg", in: folders) == nil)
        #expect(LampBookMediaFiles.url(for: "nic/map.jpg", in: folders) == nil)
        #expect(LampBookMediaFiles.url(for: "cover.jpg", in: folders)
            == library.appendingPathComponent("Media/Books/Commentaries/cover.jpg"))
    }

    /// A book `Study` beside a commentary `study`: on the Mac each kind's
    /// pictures are in its own folder, and neither reads the other's.
    @Test(arguments: LampBookMediaFiles.Kind.allCases)
    func aModuleDoesNotReadAnotherKindsPicturesUnderItsID(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("the book's", at: "Media/Books/Study/book.png", in: library)
        try write("the commentary's", at: "Media/Commentaries/study/commentary.png", in: library)
        try write("the lexicon's", at: "Media/Dictionaries/study/dictionary.png", in: library)
        let folders = libraryFolders(library, kind == .book ? "Study" : "study", kind)
        for candidate in LampBookMediaFiles.Kind.allCases {
            let name = "\(candidate).png"
            #expect((LampBookMediaFiles.url(for: name, in: folders) != nil) == (kind == candidate))
        }
    }

    @Test(arguments: [LampBookMediaFiles.Kind.commentary, .dictionary])
    func publishedFilesBelongOnlyToTheirKind(_ kind: LampBookMediaFiles.Kind) throws {
        let (root, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = kind == .dictionary ? "DictionaryMedia" : "CommentaryMedia"
        let other: LampBookMediaFiles.Kind = kind == .dictionary ? .commentary : .dictionary
        for phone in [true, false] {
            func folders(_ kind: LampBookMediaFiles.Kind) -> LampBookMediaFiles.PlainFolders {
                { id, others in
                    phone ? LampBookMediaFiles.cacheFolders(cacheRootURL: cache, moduleID: id, kind: kind, otherModulesOfKind: others)
                          : LampBookMediaFiles.libraryFolders(libraryRootURL: root, moduleID: id, kind: kind, otherModulesOfKind: others)
                }
            }
            for owner in [kind, other] {
                let path = phone ? "\(owner.mediaDirectory)Cache" : "Media/\(owner.folder)"
                try write("own", at: "\(path)/study/\(owner).png", in: root)
            }
            let ids = LampBookMediaFiles.PlainIDs(kind: kind, modules: ["study"], remotePaths: ["\(other.mediaDirectory)/Study/x.png"])
            let own = folders(kind)
            let found = LampBookMediaFiles.outgoing(ids: ids, folders: own)
            #expect(found.files.map(\.remotePath) == ["\(directory)/study/\(kind).png"])
            #expect(LampBookMediaFiles.outgoing(ids: ids, folders: folders(other)).files.isEmpty)
            #expect(LampBookMediaFiles.url(for: "\(other).png", in: own("study", [])) == nil)
        }
    }

    @Test func dictionaryDownloadsUseTheirOwnCacheAndTheServersSpelling() throws {
        let (root, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: root) }
        let folders: LampBookMediaFiles.DictionaryFolders = { id, others in
            LampBookMediaFiles.cacheFolders(cacheRootURL: cache, moduleID: id, kind: .dictionary, otherModulesOfKind: others)
        }
        let ids = LampBookMediaFiles.DictionaryIDs(dictionaries: ["d"], remotePaths: ["DictionaryMedia/d/Old.png"])
        let path = "DictionaryMedia/d/map.png"
        let local = root.appendingPathComponent("DictionaryMediaCache/d/map.png")
        #expect(LampBookMediaFiles.installURL(forDictionaryRemotePath: path, ids: ids, folders: folders) == local)
        #expect(LampBookMediaFiles.installURL(forDictionaryRemotePath: path, ids: ids, folders: phoneCommentaries(cache)) == nil)
        #expect(LampBookMediaFiles.installURL(forDictionaryRemotePath: "CommentaryMedia/d/map.png", ids: ids, folders: folders) == nil)
        let media = ["map.png", "map.png", "old.png", "maps/nested.png"].map {
            LampBookMedia(id: $0, type: "image", filename: $0, mimeType: "image/png")
        }
        let items = LampBookMediaFiles.referencedMedia(ofDictionary: "d", media: media, ids: ids, folders: folders)
        #expect(items.map(\.remotePath) == [path])
        #expect(items.map(\.localURL) == [local])
        let shared = LampBookMediaFiles.DictionaryIDs(dictionaries: ["d"], remotePaths: ["DictionaryMedia/D/x.png"])
        #expect(LampBookMediaFiles.referencedMedia(ofDictionary: "d", media: media, ids: shared, folders: folders).isEmpty)
        #expect(LampBookMediaFiles.unsynced(dictionaryID: "two words")?.localizedDescription.contains("dictionary") == true)
    }

    /// An ID that is not one name a folder can have has no folder at all:
    /// `Media/Books/..` is `Media`, inside the library, so the check against
    /// links alone would read and install there. A `/` a combining mark
    /// follows is one `Character` with it, and still a separator to the file
    /// system: `a/\u{301}b` would be a folder inside module `a`'s.
    @Test(arguments: LampBookMediaFiles.Kind.allCases, [".", "..", "a/\u{301}b"])
    func anIDThatIsNoFolderNameHasNoFolder(_ kind: LampBookMediaFiles.Kind, _ moduleID: String) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("the library's", at: "map.jpg", in: library)
        try write("the media folder's", at: "Media/map.jpg", in: library)
        try write("every module's", at: "Media/\(kind.folder)/map.jpg", in: library)
        for folders in [
            libraryFolders(library, moduleID, kind),
            kind == .book ? LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: moduleID) : nil,
        ].compactMap({ $0 }) {
            #expect(folders.read.isEmpty)
            #expect(LampBookMediaFiles.url(for: "map.jpg", in: folders) == nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "new.jpg", in: folders) == nil)
        }
        guard kind == .book else { return }
        let found = LampBookMediaFiles.outgoing(forBookModuleIDs: [moduleID]) {
            LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: $0)
        }
        #expect(found.files.isEmpty && found.unplaceable.isEmpty)
    }

    /// Two modules of one kind whose IDs the library keeps apart but the
    /// Mac's volume does not — `Study` and `study`, or `é` written two ways
    /// — would share one folder, and one's picture replace the other's.
    /// Neither has it; a module alone of its spelling keeps its own.
    @Test(arguments: LampBookMediaFiles.Kind.allCases, [["Study", "study"], ["\u{e9}tude", "e\u{301}tude"]])
    func modulesOfOneKindSharingAFolderHaveNone(_ kind: LampBookMediaFiles.Kind, _ ids: [String]) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("one of theirs", at: "Media/\(kind.folder)/\(ids[0])/map.jpg", in: library)
        let installed = ids + ["other"]
        for moduleID in ids {
            let folders = LampBookMediaFiles.libraryFolders(
                libraryRootURL: library, moduleID: moduleID, kind: kind, otherModulesOfKind: installed
            )
            #expect(folders.read.isEmpty)
            #expect(LampBookMediaFiles.url(for: "map.jpg", in: folders) == nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "map.jpg", in: folders) == nil)
        }
        let alone = LampBookMediaFiles.libraryFolders(
            libraryRootURL: library, moduleID: ids[0], kind: kind, otherModulesOfKind: [ids[0], "other"]
        )
        #expect(LampBookMediaFiles.url(for: "map.jpg", in: alone) != nil)
        guard kind == .book else { return }
        let folders: (String) -> LampBookMediaFiles.Folders = {
            LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: $0, kind: .book, otherModulesOfKind: installed)
        }
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/\(ids[1])/map.jpg", folders: folders) == nil)
        #expect(LampBookMediaFiles.outgoing(forBookModuleIDs: Set(ids), folders: folders).files.isEmpty)
    }

    /// A commentary's pictures are kept in the library's
    /// `Media/Commentaries/<commentary>`, which is where they are read and
    /// where one that arrives is put.
    @Test(arguments: [LampBookMediaFiles.Kind.commentary, .dictionary])
    func mediaUsesItsOwnLibraryFolder(_ kind: LampBookMediaFiles.Kind) {
        let root = URL(fileURLWithPath: "/library", isDirectory: true)
        let folders = libraryFolders(root, "nic", kind)
        #expect(folders.read.map(\.path) == ["/library/Media/\(kind.folder)/nic"])
        #expect(folders.install == folders.read[0])
        #expect(folders.anchor == root)
    }

    /// A commentary's names are plain, by the one rule its compiler keeps:
    /// none a folder, an escape or a web address, so reading one fetches
    /// nothing. A book's keep the book's rules. The folders say whose they
    /// are, so a lookup in a commentary's keeps its rules unasked.
    @Test(arguments: [LampBookMediaFiles.Kind.commentary, .dictionary])
    func mediaNamesArePlain(_ kind: LampBookMediaFiles.Kind) throws {
        #expect(LampBookMediaFiles.relativePath(forFilename: "map-1_a.png", kind: kind) == "map-1_a.png")
        for name in [
            "plates/map.png", "Figure%201.png", "Figure 1.png", ".cover.png", "a\\b.png", "\u{e9}.png",
            "https://example.com/a.png", "", String(repeating: "a", count: 256),
        ] {
            #expect(LampBookMediaFiles.relativePath(forFilename: name, kind: kind) == nil, "\(name)")
        }
        #expect(LampBookMediaFiles.relativePath(forFilename: "plates/map.png") == "plates/map.png")
        #expect(LampBookMediaFiles.relativePath(forFilename: "Figure%201.png") == "Figure 1.png")

        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("in a folder", at: "a/plates/map.png", in: cache)
        try write("in a folder", at: "Media/\(kind.folder)/a/plates/map.png", in: cache)
        try write("escaped", at: "a/Figure 1.png", in: cache)
        let book = phoneFolders(cache)("a")
        for commentary in [phoneFolders(cache, kind)("a"), libraryFolders(cache, "a", kind)] {
            #expect(commentary.kind == kind)
            #expect(LampBookMediaFiles.url(for: "plates/map.png", in: commentary) == nil)
            #expect(LampBookMediaFiles.url(for: "Figure%201.png", in: commentary) == nil)
            #expect(LampBookMediaFiles.url(for: "https://example.com/a.png", in: commentary) == nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "plates/map.png", in: commentary) == nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "Figure%201.png", in: commentary) == nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "map.png", in: commentary) != nil)
        }
        #expect(LampBookMediaFiles.url(for: "plates/map.png", in: book) != nil)
        #expect(LampBookMediaFiles.url(for: "Figure%201.png", in: book) != nil)
        #expect(LampBookMediaFiles.url(for: "https://example.com/a.png", in: book)
            == URL(string: "https://example.com/a.png"))
    }

    /// A book deleted elsewhere can leave its pictures on the server. A
    /// commentary here under the same ID does not publish its own as that
    /// book's.
    @Test func anotherKindOfModuleIsNotTakenForABookTheServerNames() {
        let ids = LampBookMediaFiles.publishedBookModuleIDs(
            books: ["atonement"],
            otherModules: ["study"],
            remotePaths: ["BookMedia/study/map.png", "BookMedia/creeds/cover.png"]
        )
        #expect(ids == ["atonement", "creeds"])
    }

    /// A name sync cannot carry is refused when the book is brought in, not
    /// kept as a picture that never reaches another device.
    @Test func aNameSyncCannotCarryIsRefusedOnTheWayIn() {
        let folders = LampBookMediaFiles.Folders(
            read: [URL(fileURLWithPath: "/cache/a", isDirectory: true)],
            install: URL(fileURLWithPath: "/cache/a", isDirectory: true)
        )
        #expect(LampBookMediaFiles.installURL(forFilename: "plates/Figure%201.png", in: folders)?.path
            == "/cache/a/plates/Figure 1.png")
        #expect(LampBookMediaFiles.installURL(forFilename: "%2Ecover.png", in: folders) == nil)
        #expect(LampBookMediaFiles.installURL(forFilename: ".cover.png", in: folders) == nil)
        #expect(LampBookMediaFiles.installURL(forFilename: "../x.png", in: folders) == nil)
        #expect(LampBookMediaFiles.relativePath(forFilename: "plates/a\\b.png") == nil)
    }

    /// Gathering skips links, so the reader and an install do not go through
    /// one either: a link could have one module's folder show, or receive,
    /// another's pictures. A book's link is a folder its path names; a
    /// commentary names no folder, so its link is the picture itself.
    @Test(arguments: LampBookMediaFiles.Kind.allCases)
    func neitherTheReaderNorAnInstallGoesThroughALink(_ kind: LampBookMediaFiles.Kind) throws {
        let (name, linked) = kind == .book ? ("plates/map.jpg", "plates") : ("map.jpg", "map.jpg")
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("other module", at: "other/\(name)", in: cache)
        try FileManager.default.createDirectory(
            at: cache.appendingPathComponent("a"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: cache.appendingPathComponent("a/\(linked)"),
            withDestinationURL: cache.appendingPathComponent("other/\(linked)")
        )
        let folders = phoneFolders(cache, kind)
        #expect(LampBookMediaFiles.url(for: name, in: folders("a")) == nil)
        #expect(LampBookMediaFiles.installURL(forFilename: name, in: folders("a")) == nil)
        #expect(LampBookMediaFiles.url(for: name, in: folders("other")) != nil,
                "the picture is there, and only the link keeps it from module a")
        guard kind == .book else { return }
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/a/plates/map.jpg", folders: folders) == nil)
        #expect(LampBookMediaFiles.outgoing(forBookModuleIDs: ["a"], folders: folders).files.isEmpty)
    }

    /// A link above a module's folder — `Media/Books` itself linked to
    /// another library's — must not send a download there, even for a
    /// module whose folder does not exist yet. Nor for an ID that begins
    /// with a combining mark, which as `Character`s joins the `/` before it
    /// and hid the link above.
    @Test(arguments: LampBookMediaFiles.Kind.allCases, ["a", "\u{301}a"])
    func aLinkAboveAModulesFolderIsRefused(_ kind: LampBookMediaFiles.Kind, _ moduleID: String) throws {
        let library = try makeDirectory()
        let other = try makeDirectory()
        defer {
            try? FileManager.default.removeItem(at: library)
            try? FileManager.default.removeItem(at: other)
        }
        try write("theirs", at: "Media/\(kind.folder)/\(moduleID)/map.jpg", in: other)
        try FileManager.default.createDirectory(
            at: library.appendingPathComponent("Media"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: library.appendingPathComponent("Media/\(kind.folder)"),
            withDestinationURL: other.appendingPathComponent("Media/\(kind.folder)")
        )
        let folders: (String) -> LampBookMediaFiles.Folders = {
            libraryFolders(library, $0, kind)
        }
        let new = moduleID + "-new"
        #expect(LampBookMediaFiles.url(for: "map.jpg", in: folders(moduleID)) == nil)
        #expect(LampBookMediaFiles.installURL(forFilename: "map.jpg", in: folders(moduleID)) == nil)
        #expect(LampBookMediaFiles.installURL(forFilename: "map.jpg", in: folders(new)) == nil)
        guard kind == .book else { return }
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/\(moduleID)/map.jpg", folders: folders) == nil)
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/\(new)/map.jpg", folders: folders) == nil)
        #expect(LampBookMediaFiles.outgoing(forBookModuleIDs: [moduleID], folders: folders).files.isEmpty)
    }

    /// The library folder itself may be reached through a link — a library
    /// moved to another disk and linked back — and its pictures still work.
    @Test(arguments: LampBookMediaFiles.Kind.allCases)
    func aLibraryReachedThroughALinkStillWorks(_ kind: LampBookMediaFiles.Kind) throws {
        let real = try makeDirectory()
        let link = FileManager.default.temporaryDirectory
            .appendingPathComponent("book-media-link-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: real)
            try? FileManager.default.removeItem(at: link)
        }
        try write("plate", at: "Media/\(kind.folder)/a/plate.jpg", in: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let folders = libraryFolders(link, "a", kind)
        #expect(LampBookMediaFiles.url(for: "plate.jpg", in: folders) != nil)
        #expect(LampBookMediaFiles.installURL(forFilename: "new.jpg", in: folders) != nil)
    }

    /// An old copy under the metadata's escaped spelling, in a folder the
    /// reader checks first, does not hide the current file under the decoded
    /// name in a later one.
    @Test func theDecodedNameWinsInEveryFolderBeforeTheEscapedOne() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("old", at: "Media/Modules/a/Figure%201.png", in: library)
        try write("current", at: "Media/Books/a/Figure 1.png", in: library)
        let folders = LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: "a")
        #expect(LampBookMediaFiles.url(for: "Figure%201.png", in: folders)
            == library.appendingPathComponent("Media/Books/a/Figure 1.png"))
    }

    /// A name an import refuses is not shown either, under any spelling.
    @Test func aNameAnImportRefusesIsNotShown() throws {
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("hidden", at: "a/%2Ecover.png", in: cache)
        #expect(LampBookMediaFiles.url(for: "%2Ecover.png", in: phoneFolders(cache)("a")) == nil)
    }

    /// Folder names as the volume compares them: `Bookſ` is `Books`, and a
    /// commentary `study` shares a book `Study`'s folder.
    @Test func idsAreComparedAsTheVolumeComparesFolders() {
        let root = URL(fileURLWithPath: "/library", isDirectory: true)
        #expect(!LampBookMediaFiles.libraryFolders(libraryRootURL: root, moduleID: "Bookſ").read
            .map(\.path).contains("/library/Media/Bookſ"))
        #expect(!LampBookMediaFiles.libraryFolders(libraryRootURL: root, moduleID: "Commentarieſ").read
            .map(\.path).contains("/library/Media/Commentarieſ"))
        #expect(LampBookMediaFiles.publishedBookModuleIDs(
            books: [], otherModules: ["study"], remotePaths: ["BookMedia/Study/map.png"]
        ).isEmpty)
    }

    /// On the phone a deleted book `Study`'s picture would land in the
    /// commentary `study`'s folder, over its own picture of that name.
    @Test func aPictureForAnotherModulesFolderIsNotInstalled() {
        let cache = URL(fileURLWithPath: "/cache", isDirectory: true)
        let folders: (String) -> LampBookMediaFiles.Folders = {
            let folder = cache.appendingPathComponent($0, isDirectory: true)
            return LampBookMediaFiles.Folders(read: [folder], install: folder, anchor: cache)
        }
        #expect(LampBookMediaFiles.installURL(
            forRemotePath: "BookMedia/Study/map.png", folders: folders, otherModules: ["study"]
        ) == nil)
        #expect(LampBookMediaFiles.installURL(
            forRemotePath: "BookMedia/creeds/map.png", folders: folders, otherModules: ["study"]
        )?.path == "/cache/creeds/map.png")
    }

    /// A book here and a commentary here whose IDs name one folder: whose a
    /// file is cannot be told, so none of it is published as the book's.
    @Test func aBookSharingAFolderWithAnotherModuleIsNotPublished() {
        #expect(LampBookMediaFiles.publishedBookModuleIDs(
            books: ["Study", "creeds"], otherModules: ["study"], remotePaths: []
        ) == ["creeds"])
    }

    /// A folder with a picture's name is not that picture: the reader moves
    /// on to the next folder, or to the name as written.
    @Test func aFolderNamedLikeAPictureIsNotThePicture() throws {
        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try FileManager.default.createDirectory(
            at: cache.appendingPathComponent("a/Figure 1.png/inside"), withIntermediateDirectories: true
        )
        try write("the picture", at: "a/Figure%201.png", in: cache)
        #expect(LampBookMediaFiles.url(for: "Figure%201.png", in: phoneFolders(cache)("a"))
            == cache.appendingPathComponent("a/Figure%201.png"))
    }

    /// A book `Study` beside a commentary `study`: in a folder both claim,
    /// nothing goes up as the book's, but the Mac's `Media/Books/Study` holds
    /// books' pictures alone, so those still do. On a phone, whose cache is
    /// shared by every module, nothing does.
    @Test func aContestedIDStillPublishesFromFoldersOnlyBooksUse() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("the book's", at: "Media/Books/Study/map.png", in: library)
        try write("the commentary's", at: "Media/Modules/study/notes.png", in: library)
        let mac = LampBookMediaFiles.outgoing(
            books: ["Study"], otherModules: ["study"], remotePaths: [],
            folders: { LampBookMediaFiles.libraryFolders(libraryRootURL: library, moduleID: $0) }
        )
        #expect(mac.files.map(\.remotePath) == ["BookMedia/Study/map.png"])

        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("the commentary's", at: "study/map.png", in: cache)
        let phone = LampBookMediaFiles.outgoing(
            books: [], otherModules: ["study"], remotePaths: ["BookMedia/Study/map.png"],
            folders: phoneFolders(cache)
        )
        #expect(phone.files.isEmpty)
    }

    @Test func theServerSaysWhichBooksItHoldsPicturesFor() {
        #expect(LampBookMediaFiles.bookModuleIDs(inRemotePaths: [
            "BookMedia/atonement/plates/one.jpg",
            "BookMedia/atonement/two.jpg",
            "BookMedia/creeds/cover.png",
            "NoteMedia/notes/1001001/a.jpg",
            "Books/atonement.lamp",
        ]) == ["atonement", "creeds"])
    }

    // MARK: - A commentary's pictures

    typealias CommentaryFolders = LampBookMediaFiles.CommentaryFolders

    /// The Mac's folders for a commentary: `Media/Commentaries/<commentary>`,
    /// which only commentaries write to.
    private func macCommentaries(_ library: URL) -> CommentaryFolders {
        { moduleID, others in
            LampBookMediaFiles.libraryFolders(
                libraryRootURL: library, moduleID: moduleID, kind: .commentary, otherModulesOfKind: others
            )
        }
    }

    /// The phone's, given its module media cache:
    /// `CommentaryMediaCache/<commentary>`, beside it.
    private func phoneCommentaries(_ cache: URL) -> CommentaryFolders {
        { moduleID, others in
            LampBookMediaFiles.cacheFolders(
                cacheRootURL: cache, moduleID: moduleID, kind: .commentary, otherModulesOfKind: others
            )
        }
    }

    /// A phone's documents folder, and its module media cache inside it.
    private func makePhone() throws -> (documents: URL, cache: URL) {
        let documents = try makeDirectory()
        return (documents, documents.appendingPathComponent("ModuleMediaCache", isDirectory: true))
    }

    /// Folders a caller built by hand, whatever IDs core hands it.
    private func given(_ folders: @escaping (String) -> LampBookMediaFiles.Folders) -> CommentaryFolders {
        { moduleID, _ in folders(moduleID) }
    }

    /// The phone's folders for a kind, given every module of that kind
    /// there.
    private func cacheFolders(
        _ cache: URL, _ kind: LampBookMediaFiles.Kind, modules: [String] = []
    ) -> (String) -> LampBookMediaFiles.Folders {
        { moduleID in
            LampBookMediaFiles.cacheFolders(
                cacheRootURL: cache, moduleID: moduleID, kind: kind, otherModulesOfKind: modules
            )
        }
    }

    private func install(
        _ path: String, _ folders: CommentaryFolders, installed: [String] = [], named: [String] = []
    ) -> URL? {
        LampBookMediaFiles.installURL(
            forCommentaryRemotePath: path, commentaries: installed, remotePaths: named, folders: folders
        )
    }

    private func fetches(
        _ id: String, _ media: [String?], _ folders: CommentaryFolders, named: [String] = []
    ) -> [LampSyncReferencedMedia.Item] {
        LampBookMediaFiles.referencedMedia(
            ofCommentary: id, mediaJSON: media, commentaries: [id], remotePaths: named, folders: folders
        )
    }

    /// The phone keeps a book's pictures where it always has, in the
    /// folder its cache's other kinds share, and a commentary's beside the
    /// cache, in one only commentaries use and no module's ID can name.
    @Test func aPhoneKeepsACommentarysPicturesApartFromEveryOtherKinds() throws {
        let cache = URL(fileURLWithPath: "/docs/ModuleMediaCache", isDirectory: true)
        let book = cacheFolders(cache, .book)("atonement")
        #expect(book.read.map(\.path) == ["/docs/ModuleMediaCache/atonement"] && book.install == book.read[0])
        #expect(book.kind == .book && book.kindOnly.isEmpty && book.anchor == cache)
        let commentary = cacheFolders(cache, .commentary)("study")
        #expect(commentary.read.map(\.path) == ["/docs/CommentaryMediaCache/study"])
        #expect(commentary.install == commentary.read[0] && commentary.kindOnly == commentary.read)
        #expect(commentary.kind == .commentary && commentary.anchor?.path == "/docs")
        #expect(cacheFolders(cache, .book)("Commentaries").read.map(\.path) == ["/docs/ModuleMediaCache/Commentaries"])
        let both = ["study", "Study"]
        #expect(cacheFolders(cache, .commentary, modules: both)("study").read.isEmpty)
        #expect(cacheFolders(cache, .book, modules: both)("Study").read.isEmpty)
        for kind in LampBookMediaFiles.Kind.allCases {
            #expect(cacheFolders(cache, kind)("..").read.isEmpty, "\(kind)")
        }
    }

    /// A book called `Commentaries` is a book like any other on a phone:
    /// its pictures are gathered, installed and found in its own folder.
    /// What an older phone kept for it never reaches a commentary, even one
    /// `study` whose name a folder of the book's has.
    @Test func aBookCalledCommentariesIsABookLikeAnyOtherOnAPhone() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("the book's", at: "ModuleMediaCache/Commentaries/study/plate.jpg", in: documents)
        let remote = "BookMedia/Commentaries/study/plate.jpg"
        let books = cacheFolders(cache, .book)
        #expect(LampBookMediaFiles.bookModuleIDs(inRemotePaths: [remote]) == ["Commentaries"])
        #expect(LampBookMediaFiles.outgoing(books: [], otherModules: [], remotePaths: [remote], folders: books)
            .files.map(\.remotePath) == [remote])
        #expect(LampBookMediaFiles.installURL(forRemotePath: "BookMedia/Commentaries/x/y.jpg", folders: books)
            == cache.appendingPathComponent("Commentaries/x/y.jpg"))
        #expect(LampBookMediaFiles.url(for: "study/plate.jpg", in: books("Commentaries"))
            == cache.appendingPathComponent("Commentaries/study/plate.jpg"))

        let commentaries = phoneCommentaries(cache)
        let found = LampBookMediaFiles.outgoing(
            commentaries: ["study"], remotePaths: ["CommentaryMedia/study/plate.jpg"], folders: commentaries
        )
        #expect(found.files.isEmpty && found.unplaceable.isEmpty)
        #expect(install("CommentaryMedia/study/plate.jpg", commentaries)
            == documents.appendingPathComponent("CommentaryMediaCache/study/plate.jpg"))
    }

    /// What a commentary names is fetched by its plain name into its
    /// folder, once however many of a series' volumes name it. A name its
    /// compiler would refuse is left out, as is one whose place here is
    /// reached through a link, and everything for folders that are not a
    /// commentary's own.
    @Test func aCommentaryFetchesWhatItsMediaNames() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        let items = fetches("study", Self.volumesMedia, phoneCommentaries(cache))
        let second = Self.volumesMedia[3]

        let home = documents.appendingPathComponent("CommentaryMediaCache/study", isDirectory: true)
        #expect(items == [
            .init(remotePath: "CommentaryMedia/study/plate-1.jpg", localURL: home.appendingPathComponent("plate-1.jpg")),
            .init(remotePath: "CommentaryMedia/study/reading.m4a", localURL: home.appendingPathComponent("reading.m4a")),
        ])
        #expect(fetches("study", [second], given(phoneFolders(cache))).isEmpty, "a book's folders")
        #expect(fetches("study", [second], given(phoneFolders(cache, .commentary))).isEmpty, "a folder every kind shares")

        try FileManager.default.createDirectory(at: documents.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: documents.appendingPathComponent("CommentaryMediaCache"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: documents.appendingPathComponent("CommentaryMediaCache/study"),
            withDestinationURL: documents.appendingPathComponent("elsewhere")
        )
        #expect(fetches("study", [second], phoneCommentaries(cache)).isEmpty)
    }

    /// A series' volumes' `media_json`: names sync carries and names it
    /// refuses, an entry a reader cannot read, a volume with none, one
    /// that is not a list, and a file a second volume names again.
    static let volumesMedia: [String?] = [
        #"""
        [{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "plate-1.jpg"},
         {"id": "m2", "type": "image", "mimeType": "image/jpeg", "filename": "../../escape.jpg"},
         {"id": "m3", "type": "image", "mimeType": "image/jpeg", "filename": "maps/plate-2.jpg"},
         {"id": "m4", "type": "image", "mimeType": "image/jpeg", "filename": "Plate%203.jpg"},
         {"id": "m5", "type": "image", "mimeType": "image/jpeg", "filename": "https://example.com/a.jpg"},
         {"id": "m6", "type": "image", "mimeType": "image/jpeg"},
         {"id": "m8", "type": "image", "filename": "no-type.jpg"},
         {"id": "m7", "type": "audio", "mimeType": "audio/mp4", "filename": "reading.m4a"}]
        """#,
        nil,
        "not a list",
        #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "plate-1.jpg"}]"#,
    ]

    /// The media a reader decodes from those volumes gives the same files
    /// to fetch as their `media_json` does: one rule, whichever a caller
    /// holds, on either device.
    @Test func aCommentarysDecodedMediaFetchesWhatItsMediaJSONDoes() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let image = { (id: String, filename: String) in
            LampBookMedia(id: id, type: "image", filename: filename, mimeType: "image/jpeg")
        }
        let media = [
            image("m1", "plate-1.jpg"), image("m2", "../../escape.jpg"), image("m3", "maps/plate-2.jpg"),
            image("m4", "Plate%203.jpg"), image("m5", "https://example.com/a.jpg"),
            LampBookMedia(id: "m7", type: "audio", filename: "reading.m4a", mimeType: "audio/mp4"),
            image("m1", "plate-1.jpg"),
        ]
        for folders in [phoneCommentaries(cache), macCommentaries(library)] {
            let fromJSON = fetches("study", Self.volumesMedia, folders)
            let decoded = LampBookMediaFiles.referencedMedia(
                ofCommentary: "study", media: media, commentaries: ["study"], remotePaths: [], folders: folders
            )
            #expect(decoded == fromJSON)
            #expect(decoded.map(\.remotePath) == ["CommentaryMedia/study/plate-1.jpg", "CommentaryMedia/study/reading.m4a"])
            #expect(LampBookMediaFiles.referencedMedia(
                ofCommentary: "study", media: media, commentaries: ["study"],
                remotePaths: ["CommentaryMedia/Study/a.jpg"], folders: folders
            ).isEmpty, "a folder it shares with another")
        }
    }

    /// Gathered as a book's are, each file at its one plain name. A file in
    /// a folder of its own, or under a name a commentary never gives, has
    /// no place on the server, and is reported. Folders that are not a
    /// commentary's own give nothing.
    @Test func aCommentarysPicturesAreGatheredByTheirPlainNames() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("a plate", at: "CommentaryMediaCache/study/plate-1.jpg", in: documents)
        try write("nested", at: "CommentaryMediaCache/study/maps/plate-2.jpg", in: documents)
        try write("spaced", at: "CommentaryMediaCache/study/Plate 3.jpg", in: documents)
        try write("finder", at: "CommentaryMediaCache/study/.DS_Store", in: documents)
        try write("shared", at: "ModuleMediaCache/study/plate-1.jpg", in: documents)

        let found = LampBookMediaFiles.outgoing(commentaries: ["study"], remotePaths: [], folders: phoneCommentaries(cache))

        #expect(found.files.map(\.remotePath) == ["CommentaryMedia/study/plate-1.jpg"])
        #expect(found.files.map { $0.url.resolvingSymlinksInPath() }
            == [documents.appendingPathComponent("CommentaryMediaCache/study/plate-1.jpg").resolvingSymlinksInPath()])
        #expect(found.unplaceable.map(\.path) == ["study/Plate 3.jpg", "study/maps/plate-2.jpg"])
        for folders in [phoneFolders(cache), phoneFolders(cache, .commentary)] {
            let elsewhere = LampBookMediaFiles.outgoing(commentaries: ["study"], remotePaths: [], folders: given(folders))
            #expect(elsewhere.files.isEmpty && elsewhere.unplaceable.isEmpty)
        }
        #expect(LampBookMediaFiles.outgoing(
            forBookModuleIDs: ["study"], folders: cacheFolders(cache, .commentary)
        ).files.isEmpty, "a commentary's folders give no book's pictures")
    }

    /// A book `study` removed from a phone leaves its pictures in the
    /// cache's shared `study` folder. A commentary `study` installed after
    /// it, and the server naming its pictures, publishes only what is in
    /// its own folder, never the book's left behind.
    @Test func aBookRemovedLeavesNothingACommentaryOfItsIDPublishes() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("the removed book's", at: "ModuleMediaCache/study/cover.jpg", in: documents)
        try write("the removed book's", at: "ModuleMediaCache/study/plate.jpg", in: documents)
        try write("the commentary's", at: "CommentaryMediaCache/study/plate.jpg", in: documents)

        let phone = LampBookMediaFiles.outgoing(
            commentaries: ["study"], remotePaths: ["CommentaryMedia/study/cover.jpg"],
            folders: phoneCommentaries(cache)
        )

        #expect(phone.files.map(\.remotePath) == ["CommentaryMedia/study/plate.jpg"])
        #expect(phone.files.map { $0.url.resolvingSymlinksInPath() }
            == [documents.appendingPathComponent("CommentaryMediaCache/study/plate.jpg").resolvingSymlinksInPath()])
    }

    /// A commentary the server names that this device does not hold still
    /// publishes what its own folder holds, on the phone as on the Mac:
    /// only commentaries write there.
    @Test func aCommentaryTheServerNamesPublishesFromItsOwnFolder() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("the commentary's", at: "CommentaryMediaCache/removed/plate.jpg", in: documents)
        try write("a book's", at: "ModuleMediaCache/removed/cover.jpg", in: documents)
        let phone = LampBookMediaFiles.outgoing(
            commentaries: [], remotePaths: ["CommentaryMedia/removed/plate.jpg", "BookMedia/removed/cover.jpg"],
            folders: phoneCommentaries(cache)
        )
        #expect(phone.files.map(\.remotePath) == ["CommentaryMedia/removed/plate.jpg"])

        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("the commentary's", at: "Media/Commentaries/removed/plate.jpg", in: library)
        try write("a book's", at: "Media/Books/removed/cover.jpg", in: library)
        let mac = LampBookMediaFiles.outgoing(
            commentaries: [], remotePaths: ["CommentaryMedia/removed/plate.jpg"], folders: macCommentaries(library)
        )
        #expect(mac.files.map(\.remotePath) == ["CommentaryMedia/removed/plate.jpg"])
    }

    /// `Study` and `study`, both named by the server and neither installed,
    /// or one installed and one named, share one folder on a volume that
    /// ignores case: whose a file is cannot be told, so neither publishes,
    /// installs or fetches, on either device. Another commentary still
    /// does.
    @Test func commentariesWhoseIDsShareAFolderSyncNothing() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("one of them", at: "CommentaryMediaCache/Study/a.jpg", in: documents)
        try write("the other's", at: "CommentaryMediaCache/creeds/c.jpg", in: documents)
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("one of them", at: "Media/Commentaries/Study/a.jpg", in: library)
        try write("the other's", at: "Media/Commentaries/creeds/c.jpg", in: library)
        let named = ["CommentaryMedia/Study/a.jpg", "CommentaryMedia/study/b.jpg", "CommentaryMedia/creeds/c.jpg"]
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "a.jpg"}]"#

        for folders in [phoneCommentaries(cache), macCommentaries(library)] {
            for installed: [String] in [[], ["study"]] {
                let found = LampBookMediaFiles.outgoing(commentaries: installed, remotePaths: named, folders: folders)
                #expect(found.files.map(\.remotePath) == ["CommentaryMedia/creeds/c.jpg"], "\(installed)")
                for path in named.prefix(2) {
                    #expect(install(path, folders, installed: installed, named: named) == nil, "\(path)")
                }
                #expect(install("CommentaryMedia/creeds/d.jpg", folders, installed: installed, named: named) != nil)
            }
            #expect(fetches("study", [media], folders, named: ["CommentaryMedia/Study/a.jpg"]).isEmpty)
            #expect(fetches("Study", [media], folders).count == 1, "alone, under its own spelling")
            #expect(fetches("study", [media], folders).isEmpty, "not under another's")
        }
    }

    /// A commentary whose ID is not one plain ASCII name syncs no pictures:
    /// its path has no kind, nothing installs or is fetched for it, and each
    /// file it holds is reported with why. Two whose IDs differ only in
    /// Unicode form, which a `Set` holds as one, are still told apart by
    /// bytes where folders are built: neither has one.
    @Test func aCommentaryWhoseIDIsNotPlainSyncsNoPicturesAndSaysWhy() throws {
        let composed = "Caf\u{e9}", decomposed = "Cafe\u{301}"
        let installed = [composed, decomposed]
        #expect(Set(installed).count == 1, "a Set would hold them as one")
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("its own", at: "CommentaryMediaCache/\(composed)/a.jpg", in: documents)
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "a.jpg"}]"#
        let folders = phoneCommentaries(cache)
        #expect(folders(composed, installed).read.isEmpty && folders(decomposed, installed).read.isEmpty)

        let alone = LampBookMediaFiles.outgoing(commentaries: [composed], remotePaths: [], folders: folders)
        #expect(alone.files.isEmpty)
        #expect(alone.unplaceable == [.init(
            path: "\(composed)/a.jpg",
            reason: LampBookMediaFiles.UnsyncedCommentaryID(moduleID: composed).localizedDescription
        )])
        #expect(alone.unplaceable.first?.reason.contains("isn't a plain name") == true)
        for id in installed {
            #expect(LampSyncFolderLayout.kind(of: "CommentaryMedia/\(id)/a.jpg") == nil, "\(id.unicodeScalars.count)")
            #expect(install("CommentaryMedia/\(id)/a.jpg", folders, installed: [id]) == nil, "\(id.unicodeScalars.count)")
            #expect(fetches(id, [media], folders).isEmpty, "\(id.unicodeScalars.count)")
        }
    }

    /// A commentary `study` beside a book `Study` keeps its pictures in a
    /// folder of its own, on either device, so they go up though another
    /// kind holds the ID.
    @Test func aContestedCommentaryStillPublishesFromItsOwnFolder() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("the commentary's", at: "Media/Commentaries/Study/plate.jpg", in: library)
        try write("the book's", at: "Media/Books/study/map.png", in: library)
        #expect(libraryFolders(library, "Study", .commentary).kindOnly.map(\.lastPathComponent) == ["Study"])
        let mac = LampBookMediaFiles.outgoing(commentaries: ["Study"], remotePaths: [], folders: macCommentaries(library))
        #expect(mac.files.map(\.remotePath) == ["CommentaryMedia/Study/plate.jpg"])

        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("the commentary's", at: "CommentaryMediaCache/Study/plate.jpg", in: documents)
        try write("the book's", at: "ModuleMediaCache/Study/map.png", in: documents)
        let phone = LampBookMediaFiles.outgoing(commentaries: ["Study"], remotePaths: [], folders: phoneCommentaries(cache))
        #expect(phone.files.map(\.remotePath) == ["CommentaryMedia/Study/plate.jpg"])
    }

    /// A link at the phone's `CommentaryMediaCache`, to its book cache say,
    /// or at one commentary's folder inside it, is no commentary's folder:
    /// nothing is gathered through it, installed through it or fetched
    /// into it.
    @Test func aLinkedCommentaryCacheIsNoCommentarysFolder() throws {
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "plate.jpg"}]"#
        for linked in ["CommentaryMediaCache", "CommentaryMediaCache/study"] {
            let (documents, cache) = try makePhone()
            defer { try? FileManager.default.removeItem(at: documents) }
            try write("the book's", at: "ModuleMediaCache/study/plate.jpg", in: documents)
            try FileManager.default.createDirectory(
                at: documents.appendingPathComponent(linked).deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let target = linked == "CommentaryMediaCache" ? "ModuleMediaCache" : "ModuleMediaCache/study"
            try FileManager.default.createSymbolicLink(
                at: documents.appendingPathComponent(linked), withDestinationURL: documents.appendingPathComponent(target)
            )
            let folders = phoneCommentaries(cache)
            let found = LampBookMediaFiles.outgoing(commentaries: ["study"], remotePaths: [], folders: folders)
            #expect(found.files.isEmpty && found.unplaceable.isEmpty, "\(linked)")
            #expect(install("CommentaryMedia/study/new.jpg", folders) == nil, "\(linked)")
            #expect(fetches("study", [media], folders).isEmpty, "\(linked)")
        }
    }

    /// The IDs built once for a pass answer as the IDs built for each call
    /// do, clashing ones and all.
    @Test func commentaryIDsBuiltOnceAnswerAsEachCallDoes() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("one of them", at: "CommentaryMediaCache/Study/a.jpg", in: documents)
        try write("the other's", at: "CommentaryMediaCache/creeds/c.jpg", in: documents)
        let installed = ["creeds", "Caf\u{e9}", "Cafe\u{301}"]
        let named = ["CommentaryMedia/Study/a.jpg", "CommentaryMedia/study/b.jpg", "CommentaryMedia/creeds/c.jpg",
                     "BookMedia/creeds/x.png"]
        let ids = LampBookMediaFiles.CommentaryIDs(commentaries: installed, remotePaths: named)
        #expect(ids.ids.map { Array($0.utf8) } == ["creeds", "Caf\u{e9}", "Cafe\u{301}", "Study", "study"].map { Array($0.utf8) })
        let folders = phoneCommentaries(cache)
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "a.jpg"}]"#

        #expect(LampBookMediaFiles.outgoing(ids: ids, folders: folders).files
            == LampBookMediaFiles.outgoing(commentaries: installed, remotePaths: named, folders: folders).files)
        for path in named + ["CommentaryMedia/creeds/d.jpg", "CommentaryMedia/Caf\u{e9}/d.jpg", "CommentaryMedia/new/d.jpg"] {
            #expect(LampBookMediaFiles.installURL(forCommentaryRemotePath: path, ids: ids, folders: folders)
                == install(path, folders, installed: installed, named: named), "\(path)")
        }
        for id in ["creeds", "study", "Caf\u{e9}", "new"] {
            let once = LampBookMediaFiles.referencedMedia(ofCommentary: id, mediaJSON: [media], ids: ids, folders: folders)
            #expect(once == LampBookMediaFiles.referencedMedia(
                ofCommentary: id, mediaJSON: [media], commentaries: installed, remotePaths: named, folders: folders
            ), "\(id)")
            #expect(once.isEmpty == (id != "creeds" && id != "new"), "\(id)")
        }
        #expect(LampBookMediaFiles.installURL(forCommentaryRemotePath: "CommentaryMedia/new/d.jpg", ids: ids, folders: folders)
            == documents.appendingPathComponent("CommentaryMediaCache/new/d.jpg"))
    }

    /// A removed `Study`'s folder is not a later `study`'s, though a volume
    /// that ignores case opens it for that name: a commentary's folder is
    /// used only under its own spelling, on the Mac and the phone. What its
    /// parent lists is the test, so a volume that tells case apart is held
    /// to it through the listing alone.
    @Test func aFolderUnderAnotherSpellingIsNoCommentarysOwn() throws {
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["Study"]) == false)
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["STUDY", "creeds"]) == false)
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["study"]))
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["Study", "study"]))
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["creeds"]))
        #expect(LampBookMediaFiles.names("study", itselfAmong: []))

        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("a removed commentary's", at: "Media/Commentaries/Study/plate.jpg", in: library)
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        try write("a removed commentary's", at: "CommentaryMediaCache/Study/plate.jpg", in: documents)
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "new.jpg"}]"#
        let ignoresCase = FileManager.default.fileExists(atPath: library.appendingPathComponent("Media/Commentaries/study").path)

        for (folders, root) in [(macCommentaries(library), library), (phoneCommentaries(cache), documents)] {
            let own = LampBookMediaFiles.outgoing(commentaries: ["Study"], remotePaths: [], folders: folders)
            #expect(own.files.map(\.remotePath) == ["CommentaryMedia/Study/plate.jpg"], "its own spelling: \(root.lastPathComponent)")
            guard ignoresCase else { continue }
            let other = LampBookMediaFiles.outgoing(commentaries: ["study"], remotePaths: [], folders: folders)
            #expect(other.files.isEmpty && other.unplaceable.isEmpty)
            #expect(install("CommentaryMedia/study/new.jpg", folders, installed: ["study"]) == nil)
            #expect(fetches("study", [media], folders).isEmpty)
            #expect(install("CommentaryMedia/Study/new.jpg", folders, installed: ["Study"]) != nil)
            #expect(install("CommentaryMedia/creeds/new.jpg", folders, installed: ["creeds"]) != nil, "a folder not there yet")
            // Nor is it shown, or imported into, under the other spelling.
            #expect(LampBookMediaFiles.url(for: "plate.jpg", in: folders("study", [])) == nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "new.jpg", in: folders("study", [])) == nil)
            #expect(LampBookMediaFiles.url(for: "plate.jpg", in: folders("Study", []))?.lastPathComponent == "plate.jpg")
            #expect(LampBookMediaFiles.installURL(forFilename: "new.jpg", in: folders("Study", [])) != nil)
            #expect(LampBookMediaFiles.installURL(forFilename: "new.jpg", in: folders("creeds", [])) != nil)
        }
    }

    /// A commentary's folder whose parent cannot be listed, for want of
    /// permission say, cannot be shown to be under its own spelling, so it
    /// reads nothing and takes nothing in. A parent that is not there yet
    /// is the new folder's case, and is no bar.
    @Test func aFolderWhoseParentCannotBeListedIsNoCommentarysOwn() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("its own", at: "Media/Commentaries/study/plate.jpg", in: library)
        let failing = ListingFails()
        let folder = library.appendingPathComponent("Media/Commentaries/study", isDirectory: true)
        #expect(LampBookMediaFiles.isNamedAsItself(folder, fileManager: .default))
        #expect(!LampBookMediaFiles.isNamedAsItself(folder, fileManager: failing))

        let folders = macCommentaries(library)
        #expect(LampBookMediaFiles.outgoing(commentaries: ["study"], remotePaths: [], folders: folders)
            .files.map(\.remotePath) == ["CommentaryMedia/study/plate.jpg"])
        #expect(LampBookMediaFiles.outgoing(
            commentaries: ["study"], remotePaths: [], folders: folders, fileManager: failing
        ).files.isEmpty)
        #expect(LampBookMediaFiles.installURL(
            forCommentaryRemotePath: "CommentaryMedia/study/new.jpg", commentaries: ["study"], remotePaths: [String](),
            folders: folders, fileManager: failing
        ) == nil)
        #expect(LampBookMediaFiles.url(for: "plate.jpg", in: folders("study", []), fileManager: failing) == nil)

        let fresh = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: fresh) }
        #expect(LampBookMediaFiles.installURL(
            forCommentaryRemotePath: "CommentaryMedia/creeds/new.jpg", commentaries: ["creeds"], remotePaths: [String](),
            folders: macCommentaries(fresh), fileManager: failing
        ) == fresh.appendingPathComponent("Media/Commentaries/creeds/new.jpg"), "a parent not made yet")
    }

    /// A pass taking in many pictures for one commentary lists its folder's
    /// parent once, not once a picture: the IDs built for the pass keep the
    /// answer for each folder.
    @Test func aPassListsACommentaryFoldersParentOnce() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("its own", at: "Media/Commentaries/study/plate.jpg", in: library)
        let counting = CountsListings()
        let ids = LampBookMediaFiles.CommentaryIDs(commentaries: ["study", "creeds"], remotePaths: [])
        let folders = macCommentaries(library)
        for name in ["a", "b", "c"] {
            #expect(LampBookMediaFiles.installURL(
                forCommentaryRemotePath: "CommentaryMedia/study/\(name).jpg", ids: ids, folders: folders, fileManager: counting
            ) != nil)
        }
        #expect(counting.listings == 1)
        #expect(LampBookMediaFiles.installURL(
            forCommentaryRemotePath: "CommentaryMedia/creeds/a.jpg", ids: ids, folders: folders, fileManager: counting
        ) != nil)
        #expect(counting.listings == 2, "one more folder, one more listing")
    }

    /// A commentary folder not there yet is asked about again, not taken
    /// as the commentary's for the rest of the pass: `Study` put back while
    /// the pass runs makes `study`'s place another's, and `study` then
    /// takes nothing in.
    @Test func aFolderNotThereYetIsAskedAboutAgain() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try FileManager.default.createDirectory(
            at: library.appendingPathComponent("Media/Commentaries"), withIntermediateDirectories: true
        )
        let ids = LampBookMediaFiles.CommentaryIDs(commentaries: ["study"], remotePaths: [])
        let folders = macCommentaries(library)
        #expect(LampBookMediaFiles.installURL(
            forCommentaryRemotePath: "CommentaryMedia/study/a.jpg", ids: ids, folders: folders
        ) != nil, "not there yet")

        try FileManager.default.createDirectory(
            at: library.appendingPathComponent("Media/Commentaries/Study"), withIntermediateDirectories: false
        )
        #expect(LampBookMediaFiles.installURL(
            forCommentaryRemotePath: "CommentaryMedia/study/b.jpg", ids: ids, folders: folders
        ) == nil, "another's now")
    }

    /// A commentary naming `plate.jpg` where the server holds only
    /// `Plate.jpg` does not fetch it by name: a server that ignores case
    /// would answer with `Plate.jpg`'s bytes, an older picture.
    @Test func aNameTheServerHoldsOnlyUnderAnotherSpellingIsNotFetched() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "plate.jpg"}, {"id": "m2", "type": "image", "mimeType": "image/jpeg", "filename": "map.jpg"}]"#
        let folders = phoneCommentaries(cache)
        func fetched(_ named: [String]) -> [String] {
            LampBookMediaFiles.referencedMedia(
                ofCommentary: "study", mediaJSON: [media], commentaries: ["study"], remotePaths: named, folders: folders
            ).map(\.remotePath)
        }
        #expect(fetched(["CommentaryMedia/study/Plate.jpg"]) == ["CommentaryMedia/study/map.jpg"])
        #expect(fetched(["CommentaryMedia/study/Plate.jpg", "CommentaryMedia/study/plate.jpg"])
            == ["CommentaryMedia/study/plate.jpg", "CommentaryMedia/study/map.jpg"], "both spellings there")
        #expect(fetched([]) == ["CommentaryMedia/study/plate.jpg", "CommentaryMedia/study/map.jpg"], "none named: asked by name")
        #expect(fetched(["CommentaryMedia/other/Plate.jpg"]).count == 2, "another commentary's")
    }

    /// A call written with the old label still names the same folders.
    @Test func theOldLabelStillNamesTheFoldersOnlyItsKindUses() {
        let folder = URL(fileURLWithPath: "/library/Media/Books/a", isDirectory: true)
        let folders = LampBookMediaFiles.Folders(read: [folder], install: folder, bookOnly: [folder])
        #expect(folders.kindOnly == [folder] && folders.bookOnly == [folder] && folders.kind == .book)
    }

    /// An ID that is no folder name, or two commentaries installed here
    /// whose IDs the volume does not tell apart, read nowhere: nothing is
    /// gathered from them, installed into them or fetched for them.
    @Test func aCommentaryWithNoFolderHereSyncsNothing() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("one of the two", at: "Media/Commentaries/study/plate.jpg", in: library)
        let folders = macCommentaries(library)
        let installed = ["study", "Study"]
        let media = #"[{"id": "m1", "type": "image", "mimeType": "image/jpeg", "filename": "plate.jpg"}]"#

        #expect(LampBookMediaFiles.outgoing(commentaries: installed, remotePaths: [], folders: folders).files.isEmpty)
        for id in ["study", "Study", ".."] {
            #expect(folders(id, installed).read.isEmpty, "\(id)")
            #expect(install("CommentaryMedia/\(id)/plate.jpg", folders, installed: installed) == nil, "\(id)")
            #expect(LampBookMediaFiles.referencedMedia(
                ofCommentary: id, mediaJSON: [media], commentaries: installed, remotePaths: [], folders: folders
            ).isEmpty, "\(id)")
        }
        // A `/` a combining mark follows is one `Character`, which `split`
        // does not part at, but the file system does: no commentary's path.
        #expect(LampSyncFolderLayout.kind(of: "CommentaryMedia/a/\u{301}b/plate.jpg") == nil)
        #expect(install("CommentaryMedia/a/\u{301}b/plate.jpg", phoneCommentaries(library)) == nil)
    }

    /// A picture that arrives goes to its commentary's own folder: never
    /// into folders other kinds share or that are not a commentary's, and
    /// never through a link.
    @Test func aCommentarysPictureThatArrivesGoesToItsFolder() throws {
        let (documents, cache) = try makePhone()
        defer { try? FileManager.default.removeItem(at: documents) }
        let folders = phoneCommentaries(cache)
        #expect(install("CommentaryMedia/study/plate.jpg", folders)
            == documents.appendingPathComponent("CommentaryMediaCache/study/plate.jpg"))
        for other in ["BookMedia/study/plate.jpg", "CommentaryMedia/study/maps/plate.jpg", "CommentaryMedia/study"] {
            #expect(install(other, folders) == nil, "\(other)")
        }
        #expect(LampBookMediaFiles.installURL(
            forRemotePath: "CommentaryMedia/study/plate.jpg", folders: cacheFolders(cache, .commentary)
        ) == nil)
        #expect(install("CommentaryMedia/study/plate.jpg", given(phoneFolders(cache))) == nil, "a book's folders")
        #expect(install("CommentaryMedia/study/plate.jpg", given(phoneFolders(cache, .commentary))) == nil,
                "a folder every kind shares")
        #expect(LampBookMediaFiles.installURL(
            forRemotePath: "BookMedia/study/plate.jpg", folders: cacheFolders(cache, .commentary)
        ) == nil, "a commentary's folders take no book's picture")
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        #expect(install("CommentaryMedia/study/cover.jpg", macCommentaries(library))
            == library.appendingPathComponent("Media/Commentaries/study/cover.jpg"))

        try FileManager.default.createDirectory(at: documents.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: documents.appendingPathComponent("CommentaryMediaCache"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: documents.appendingPathComponent("CommentaryMediaCache/linked"),
            withDestinationURL: documents.appendingPathComponent("elsewhere")
        )
        #expect(install("CommentaryMedia/linked/plate.jpg", folders) == nil)
    }

    @Test func theServerSaysWhichCommentariesItHoldsPicturesFor() {
        #expect(LampBookMediaFiles.commentaryModuleIDs(inRemotePaths: [
            "CommentaryMedia/study/one.jpg",
            "CommentaryMedia/study/two.jpg",
            "CommentaryMedia/creeds/cover.png",
            "CommentaryMedia/nested/maps/a.png",
            "BookMedia/atonement/a.jpg",
            "Commentaries/study.lamp",
        ]) == ["study", "creeds"])
    }
}

/// A file manager whose folder listings fail, as one without permission
/// to read a folder's names does.
private final class ListingFails: FileManager, @unchecked Sendable {
    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        throw CocoaError(.fileReadNoPermission)
    }
}

/// A file manager that counts the folder listings asked of it.
private final class CountsListings: FileManager, @unchecked Sendable {
    private(set) var listings = 0

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        listings += 1
        return try super.contentsOfDirectory(atPath: path)
    }
}
