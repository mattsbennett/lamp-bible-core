import Foundation
import Testing
@testable import LampModuleKit

/// A book's pictures are not inside its module, so these files are a
/// library's only copy. One set of rules for every app, with each app's
/// folders handed in. A commentary's are found by the same rules, in its
/// own folder and under its own names.
struct LampBookMediaFilesTests {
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
        "Books", "books", "Modules", "Notes", "Devotionals", "Commentaries", "commentaries",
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
        let (moduleID, own, other) = kind == .book
            ? ("Study", "book.png", "commentary.png")
            : ("study", "commentary.png", "book.png")
        let folders = libraryFolders(library, moduleID, kind)
        #expect(LampBookMediaFiles.url(for: own, in: folders) != nil)
        #expect(LampBookMediaFiles.url(for: other, in: folders) == nil)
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
    @Test func aCommentaryKeepsItsPicturesInItsOwnLibraryFolder() {
        let root = URL(fileURLWithPath: "/library", isDirectory: true)
        let folders = libraryFolders(root, "nic", .commentary)
        #expect(folders.read.map(\.path) == ["/library/Media/Commentaries/nic"])
        #expect(folders.install == folders.read[0])
        #expect(folders.anchor == root)
    }

    /// A commentary's names are plain, by the one rule its compiler keeps:
    /// none a folder, an escape or a web address, so reading one fetches
    /// nothing. A book's keep the book's rules. The folders say whose they
    /// are, so a lookup in a commentary's keeps its rules unasked.
    @Test func aCommentarysNamesArePlain() throws {
        #expect(LampBookMediaFiles.relativePath(forFilename: "map-1_a.png", kind: .commentary) == "map-1_a.png")
        for name in [
            "plates/map.png", "Figure%201.png", "Figure 1.png", ".cover.png", "a\\b.png", "\u{e9}.png",
            "https://example.com/a.png", "", String(repeating: "a", count: 256),
        ] {
            #expect(LampBookMediaFiles.relativePath(forFilename: name, kind: .commentary) == nil, "\(name)")
        }
        #expect(LampBookMediaFiles.relativePath(forFilename: "plates/map.png") == "plates/map.png")
        #expect(LampBookMediaFiles.relativePath(forFilename: "Figure%201.png") == "Figure 1.png")

        let cache = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: cache) }
        try write("in a folder", at: "a/plates/map.png", in: cache)
        try write("in a folder", at: "Media/Commentaries/a/plates/map.png", in: cache)
        try write("escaped", at: "a/Figure 1.png", in: cache)
        let book = phoneFolders(cache)("a")
        for commentary in [phoneFolders(cache, .commentary)("a"), libraryFolders(cache, "a", .commentary)] {
            #expect(commentary.kind == .commentary)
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
}
