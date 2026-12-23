#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Darwin)
import Darwin
#endif
import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// C4a of the media-carrying `.lamp` plan: a module that carries its own
/// pictures in a `module_media` table installs them where sync would, never
/// over anything, and is stored without the table.
struct LampModuleMediaImportTests {
    static let book = #"""
    {"meta":{"schemaVersion":"1.0","id":"B","type":"book","title":"Pictures","language":"en"},
     "sections":[{"id":"one","type":"chapter","title":"One",
       "content":[{"type":"paragraph","content":{"text":"With pictures"}}]}],
     "media":[
       {"id":"one","type":"image","filename":"figures/one.png","mimeType":"image/png"},
       {"id":"two","type":"image","filename":"two.png","mimeType":"image/png"},
       {"id":"One","type":"image","filename":"One.png","mimeType":"image/png"},
       {"id":"lower","type":"image","filename":"one.png","mimeType":"image/png"},
       {"id":"fig","type":"image","filename":"figures","mimeType":"image/png"},
       {"id":"film","type":"video","filename":"film.mp4","mimeType":"video/mp4"},
       {"id":"web","type":"image","filename":"https://example.org/map.png","mimeType":"image/png"}
     ]}
    """#

    static let translation = #"""
    {"meta":{"schemaVersion":"1.0","id":"T","type":"translation","name":"T","abbreviation":"T","language":"en","versification":"eng"},
     "books":[{"id":"John","name":"John","number":43,"testament":"NT","chapters":[{"chapter":1,"verses":[
       {"v":1,"content":{"text":"In the beginning"}}]}]}]}
    """#

    struct Fixture {
        let root: URL
        let library: LampLibrary

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-media-import-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        /// The module compiled from `json` as `<id>.lamp` in `folder`.
        func compiled(_ json: Data, id: String, in folder: String) throws -> URL {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(data: json, sourceFilename: "\(id).json", destinationURL: url)
            return url
        }

        /// `module` with a `module_media` table carrying `files`, or with
        /// whatever `table` does to its database instead.
        func carrying(
            _ module: URL, files: [(String, Data)] = [], named: String = "carrying",
            table: ((Database) throws -> Void)? = nil
        ) throws -> URL {
            let folder = root.appendingPathComponent(named, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let database = folder.appendingPathComponent("module.sqlite")
            try LampZlib.decompress(fileAt: module, to: database)
            let queue = try DatabaseQueue(path: database.path)
            try queue.write { db in
                if let table {
                    try table(db)
                } else {
                    try LampModuleMediaImportTests.createTable(in: db)
                    for (path, bytes) in files { try LampModuleMediaImportTests.insert(path, bytes, in: db) }
                }
            }
            try queue.close()
            let output = folder.appendingPathComponent(module.lastPathComponent)
            try LampZlib.compress(fileAt: database, to: output)
            try FileManager.default.removeItem(at: database)
            return output
        }

        var libraryRoot: URL { library.rootURL }

        func expectFailedReplacement(from source: URL, blocking destination: URL) async throws {
            let picture = libraryRoot.appendingPathComponent("Media/Books/B/two.png")
            let marker = destination.appendingPathComponent("kept")
            let kept = Data("kept".utf8)
            do {
                try await LampLibrary.$beforeModuleReplacements.withValue({
                    try #require(try Data(contentsOf: picture) == LampModuleMediaImportTests.two)
                    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                    try kept.write(to: marker)
                }) {
                    _ = try await library.install(from: source)
                }
                Issue.record("Replaced a directory with a file")
            } catch {
                let failure = error as NSError
                #expect(failure.domain == NSPOSIXErrorDomain)
                #expect(failure.userInfo[NSFilePathErrorKey] as? String == destination.path)
            }
            #expect(try Data(contentsOf: marker) == kept)
        }

        func stored(_ folder: String, _ suffix: String) throws -> URL {
            try #require(FileManager.default.contentsOfDirectory(
                at: libraryRoot.appendingPathComponent(folder), includingPropertiesForKeys: nil
            ).first { $0.pathExtension == suffix })
        }

        func tables(in database: URL) throws -> [String] {
            let queue = try DatabaseQueue(path: database.path)
            defer { try? queue.close() }
            return try queue.read { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name") }
        }
    }

    static func createTable(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE module_media (
                path TEXT NOT NULL PRIMARY KEY, size INTEGER NOT NULL,
                sha256 TEXT NOT NULL, bytes BLOB NOT NULL)
            """)
    }

    static func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func insert(_ path: String, _ bytes: Data, in db: Database) throws {
        try db.execute(sql: "INSERT INTO module_media VALUES (?, ?, ?, ?)", arguments: [path, bytes.count, sha(bytes), bytes])
    }

    static let one = Data("the first picture".utf8)
    static let two = Data("the second picture".utf8)

    // MARK: Round trips

    @Test func aFileCannotBeAMarkedPicturesParent() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = "figures/\u{301}one.png"
        let book = Self.book.replacingOccurrences(of: "figures/one.png", with: path)
        let plain = try fixture.compiled(Data(book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain) { db in
            try Self.createTable(in: db)
            try Self.insert("figures", Self.one, in: db)
            try Self.insert(path, Self.two, in: db)
        }
        do {
            _ = try await fixture.library.install(from: source)
            Issue.record("Installed a file as another file's parent")
        } catch LampLibraryError.invalidModuleMedia {}
    }

    @Test func aBooksPicturesGoInWhereSyncPutsThemAndTheModuleIsStoredWithout() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("figures/one.png", Self.one), ("two.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.files == [
            .init(path: "figures/one.png", outcome: .placed), .init(path: "two.png", outcome: .placed),
        ])
        let folder = fixture.libraryRoot.appendingPathComponent("Media/Books/B")
        #expect(try Data(contentsOf: folder.appendingPathComponent("figures/one.png")) == Self.one)
        #expect(try Data(contentsOf: folder.appendingPathComponent("two.png")) == Self.two)
        let database = try fixture.stored("Databases", "sqlite")
        #expect(try !fixture.tables(in: database).contains("module_media"))
        let unpacked = fixture.root.appendingPathComponent("stored.sqlite")
        try LampZlib.decompress(fileAt: fixture.stored("Modules", "lamp"), to: unpacked)
        #expect(try !fixture.tables(in: unpacked).contains("module_media"))
        #expect(installation.module.compressedByteCount
            == (try FileManager.default.attributesOfItem(atPath: fixture.stored("Modules", "lamp").path)[.size] as? Int))
        let staging = fixture.libraryRoot.appendingPathComponent(LampLibrary.importStagingFolderName)
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

    #if canImport(Darwin)
    /// A URL keeps what it has answered. The free space is read here as the
    /// library folder's creation date, which a test can move and a URL keeps
    /// just as it keeps the volume's space.
    @Test func theFreeSpaceIsAskedAfreshForEachInstall() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("figures/one.png", Self.one)])
        _ = try await fixture.library.installReporting(from: source)
        func free(_ bytes: TimeInterval) throws {
            try FileManager.default.setAttributes(
                [.creationDate: Date(timeIntervalSince1970: bytes)], ofItemAtPath: fixture.libraryRoot.path
            )
        }
        try await LampLibrary.$freeSpace.withValue({ folder in
            let date = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate
            return (nil, date.map { Int64($0.timeIntervalSince1970) })
        }) {
            try free(1_000_000_000)
            _ = try await fixture.library.installReporting(from: source)
            try free(1_000)
            await #expect(throws: LampLibraryError.insufficientSpace) {
                try await fixture.library.installReporting(from: source)
            }
            try free(1_000_000_000)
            _ = try await fixture.library.installReporting(from: source)
        }
    }
    #endif

    @Test func aCommentarysPicturesAndRecordingsGoInItsOwnFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let schemas = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Schemas/commentary_rich_example.json").standardizedFileURL
        let plain = try fixture.compiled(Data(contentsOf: schemas), id: "EXR_John", in: "plain")
        let talk = Data("a recording".utf8)
        let source = try fixture.carrying(plain, files: [("prologue-map.png", Self.one), ("talk.m4a", talk)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.files.map(\.outcome) == [.placed, .placed])
        let folder = fixture.libraryRoot.appendingPathComponent("Media/Commentaries/EXR_John")
        #expect(try Data(contentsOf: folder.appendingPathComponent("prologue-map.png")) == Self.one)
        #expect(try Data(contentsOf: folder.appendingPathComponent("talk.m4a")) == talk)
        #expect(try await fixture.library.commentaryMedia(moduleID: "EXR_John").count == 2)
    }

    /// Stripping is deterministic here, and every table but the media's is
    /// kept row for row. A second install finds the pictures already in.
    @Test func installingTwiceStoresTheSameBytesAndKeepsEveryOtherTable() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("figures/one.png", Self.one)])
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other", isDirectory: true))

        _ = try await fixture.library.install(from: source)
        let first = try Data(contentsOf: fixture.stored("Modules", "lamp"))
        _ = try await other.install(from: source)
        let again = try await fixture.library.installReporting(from: source)

        let otherModules = other.rootURL.appendingPathComponent("Modules")
        let otherFile = try #require(FileManager.default.contentsOfDirectory(at: otherModules, includingPropertiesForKeys: nil).first)
        #expect(try Data(contentsOf: otherFile) == first)
        #expect(try Data(contentsOf: fixture.stored("Modules", "lamp")) == first)
        #expect(again.media.files.map(\.outcome) == [.alreadyHere])

        let original = fixture.root.appendingPathComponent("original.sqlite")
        try LampZlib.decompress(fileAt: plain, to: original)
        let stored = try fixture.stored("Databases", "sqlite")
        let tables = try fixture.tables(in: original)
        #expect(try fixture.tables(in: stored) == tables)
        func rows(_ table: String, in url: URL) throws -> [String] {
            let queue = try DatabaseQueue(path: url.path)
            defer { try? queue.close() }
            return try queue.read { try Row.fetchAll($0, sql: "SELECT * FROM \"\(table)\"").map(\.description).sorted() }
        }
        for table in tables {
            #expect(try rows(table, in: stored) == rows(table, in: original), "\(table)")
        }
    }

    // MARK: Never over anything

    @Test func aPictureAlreadyThereIsKeptAndTheModuleStillInstalls() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mine = fixture.libraryRoot.appendingPathComponent("Media/Books/B/figures/one.png")
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mine)
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("figures/one.png", Self.one), ("two.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.files.map(\.outcome) == [.leftAlone(.otherBytes), .placed])
        #expect(try Data(contentsOf: mine) == Data("mine".utf8))
        #expect(try await fixture.library.installedModules().map(\.id).contains("B"))
    }

    /// A file an older version left where a folder of this one's goes keeps
    /// its place, and the module still installs. Found by Codex.
    @Test func aFileWhereAFolderGoesIsKeptAndTheModuleStillInstalls() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let older = fixture.libraryRoot.appendingPathComponent("Media/Books/B/figures")
        try FileManager.default.createDirectory(at: older.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("older".utf8).write(to: older)
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("figures/one.png", Self.one), ("two.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.files.map(\.outcome) == [.leftAlone(.notAFile), .placed])
        #expect(try Data(contentsOf: older) == Data("older".utf8))
        #expect(try await fixture.library.installedModules().map(\.id).contains("B"))
    }

    /// Stripping the table deletes nothing else, even rows that reference
    /// it to be deleted with it. Found by Codex.
    @Test func strippingDeletesNoRowThatReferencesTheTable() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain) { db in
            try Self.createTable(in: db)
            try Self.insert("two.png", Self.two, in: db)
            try db.execute(sql: """
                CREATE TABLE captions (path TEXT REFERENCES module_media(path) ON DELETE CASCADE, caption TEXT)
                """)
            try db.execute(sql: "INSERT INTO captions VALUES ('two.png', 'kept')")
        }

        _ = try await fixture.library.install(from: source)

        func captions(in url: URL) throws -> [String] {
            let queue = try DatabaseQueue(path: url.path)
            defer { try? queue.close() }
            return try queue.read { try String.fetchAll($0, sql: "SELECT caption FROM captions") }
        }
        #expect(try captions(in: fixture.stored("Databases", "sqlite")) == ["kept"])
    }

    /// A path longer than any path here is refused before it is read, for
    /// its length. Found by Codex.
    @Test func aPathLongerThanAnyHereIsRefusedForItsLength() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let long = String(repeating: "a", count: LampModuleMedia.longestPath) + ".png"
        let source = try fixture.carrying(plain, files: [(long, Self.one)])

        await #expect(throws: LampLibraryError.invalidModuleMedia(
            "a path is longer than \(LampModuleMedia.longestPath) bytes"
        )) {
            try await fixture.library.install(from: source)
        }
    }

    /// A path that fits a `.lamp` but not this library's folder is not
    /// placed, and the rest still goes in. Found by Codex.
    @Test func aPathTooLongForThisLibraryIsNotPlacedAndTheRestGoesIn() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = String(repeating: "a", count: 190)
        let long = Array(repeating: folder, count: 5).joined(separator: "/") + "/one.png"
        #expect(long.utf8.count <= LampModuleMedia.longestPath)
        let book = Self.book.replacingOccurrences(of: #""filename":"figures/one.png""#, with: #""filename":"\#(long)""#)
        let plain = try fixture.compiled(Data(book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [(long, Self.one), ("two.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #if canImport(Darwin)
        #expect(installation.media.files.map(\.outcome) == [.leftAlone(.noPlaceHere), .placed])
        #else
        // Linux's paths run to 4,096 bytes, where Apple's stop at 1,024: the
        // same path fits this library there.
        #expect(installation.media.files.map(\.outcome) == [.placed, .placed])
        #endif
        #expect(try await fixture.library.installedModules().map(\.id).contains("B"))
        let staging = fixture.libraryRoot.appendingPathComponent(LampLibrary.importStagingFolderName)
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

    /// A book whose ID is an installed book's in another case takes no
    /// pictures in: on a volume that ignores case the two share a folder.
    /// Found by Codex.
    @Test func aBookNamedLikeAnotherInAnotherCasePlacesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        func book(_ id: String) -> Data { Data(Self.book.replacingOccurrences(of: #""id":"B""#, with: #""id":"\#(id)""#).utf8) }
        _ = try await fixture.library.install(from: fixture.compiled(book("Study"), id: "Study", in: "upper"))
        let plain = try fixture.compiled(book("study"), id: "study", in: "lower")
        let source = try fixture.carrying(plain, files: [("two.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.files.map(\.outcome) == [.leftAlone(.noPlaceHere)])
        #expect(!FileManager.default.fileExists(atPath: fixture.libraryRoot.appendingPathComponent("Media").path))
    }

    /// An install whose module fails to go in after its database did keeps
    /// the pictures: the library reads the new text, which shows them.
    /// Found by Codex.
    @Test func aModuleThatFailsAfterItsDatabaseKeepsItsPictures() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let archive = fixture.libraryRoot.appendingPathComponent("Modules/\(Self.sha(Data("B".utf8))).lamp")
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("two.png", Self.two)])

        try await fixture.expectFailedReplacement(from: source, blocking: archive)

        let picture = fixture.libraryRoot.appendingPathComponent("Media/Books/B/two.png")
        #expect(try await fixture.library.installedModules().map(\.id) == ["B"])
        #expect(try Data(contentsOf: picture) == Self.two)
    }

    /// A module that fails before its database goes in takes back the
    /// pictures it placed, and only those: one already there stays.
    @Test func aModuleThatFailsBeforeItsDatabaseTakesBackItsPictures() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.libraryRoot.appendingPathComponent("Databases/\(Self.sha(Data("B".utf8))).sqlite")
        let mine = fixture.libraryRoot.appendingPathComponent("Media/Books/B/figures/one.png")
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.one.write(to: mine)
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("figures/one.png", Self.one), ("two.png", Self.two)])

        try await fixture.expectFailedReplacement(from: source, blocking: database)

        let folder = fixture.libraryRoot.appendingPathComponent("Media/Books/B")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("two.png").path))
        #expect(try Data(contentsOf: mine) == Self.one, "already here, so never this install's")
    }

    /// A module's folder reached through a link takes nothing in, and what
    /// the link points at is untouched.
    @Test func aFolderReachedThroughALinkPlacesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let elsewhere = fixture.root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let books = fixture.libraryRoot.appendingPathComponent("Media/Books", isDirectory: true)
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: books.appendingPathComponent("B"), withDestinationURL: elsewhere)
        let plain = try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain, files: [("two.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.files.map(\.outcome) == [.leftAlone(.noPlaceHere)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    /// A kind this version places no media for keeps its text: the table is
    /// dropped, nothing is placed, and the import says how many it skipped.
    /// An older app must still take in a kind that later gains media.
    @Test func aKindThatPlacesNoMediaInstallsItsTextAndSaysWhatItSkipped() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(Self.translation.utf8), id: "T", in: "plain")
        let source = try fixture.carrying(plain, files: [("anything.png", Self.one), ("more.png", Self.two)])

        let installation = try await fixture.library.installReporting(from: source)

        #expect(installation.media.skippedForKind == 2)
        #expect(installation.media.files.isEmpty)
        #expect(try !fixture.tables(in: fixture.stored("Databases", "sqlite")).contains("module_media"))
        #expect(!FileManager.default.fileExists(atPath: fixture.libraryRoot.appendingPathComponent("Media").path))
        let chapter = try await fixture.library.chapter(moduleID: "T", bookNumber: 43, chapterNumber: 1)
        #expect(chapter.verses.first?.text == "In the beginning")
    }

    /// A dictionary's pictures go where its reader and the passes look, and
    /// the stored module carries none.
    @Test func aDictionarysPicturesGoInItsOwnFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try DictionaryMediaFixture.lamp(id: "words", in: fixture.root)
        let source = try fixture.carrying(plain, files: [("one.png", Self.one)])
        let installation = try await fixture.library.installReporting(from: source)
        #expect(installation.media.files.map(\.outcome) == [.placed])
        #expect(installation.media.skippedForKind == 0)
        #expect(try !fixture.tables(in: fixture.stored("Databases", "sqlite")).contains("module_media"))
        let folders = LampBookMediaFiles.libraryFolders(
            libraryRootURL: fixture.libraryRoot, moduleID: "words", kind: .dictionary, otherModulesOfKind: ["words"]
        )
        let shown = try #require(LampBookMediaFiles.url(for: "one.png", in: folders))
        #expect(shown.path.hasSuffix("Media/Dictionaries/words/one.png"))
        #expect(try Data(contentsOf: shown) == Self.one)
        let again = try await fixture.library.installReporting(from: source)
        #expect(again.media.files.map(\.outcome) == [.alreadyHere])
        let article = try await fixture.library.dictionaryArticle(moduleID: "words", key: "map")
        #expect(article?.media.map(\.filename) == ["one.png"])
    }

    /// Two dictionaries whose IDs differ only in case share a folder on a
    /// volume that ignores case, so the second one's pictures have no place.
    @Test func aDictionarysPicturesNeverGoInAnothersFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for (id, outcome) in [("Words", LampModuleMediaReport.Outcome.placed), ("words", .leftAlone(.noPlaceHere))] {
            let folder = fixture.root.appendingPathComponent("from-\(outcome == .placed)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let plain = try DictionaryMediaFixture.lamp(id: id, in: folder)
            let source = try fixture.carrying(plain, files: [("one.png", id == "Words" ? Self.one : Self.two)])
            let installation = try await fixture.library.installReporting(from: source)
            #expect(installation.media.files.map(\.outcome) == [outcome])
            // Only the other dictionary's ID stands in the way, not its folder.
            try? FileManager.default.removeItem(at: fixture.libraryRoot.appendingPathComponent("Media"))
        }
    }

    /// A picture no article names refuses the file, as for a book.
    @Test func aDictionaryCarryingAPictureItNeverNamesIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try DictionaryMediaFixture.lamp(id: "words", in: fixture.root)
        let source = try fixture.carrying(plain, files: [("one.png", Self.one), ("other.png", Self.two)])
        await #expect(throws: LampLibraryError.self) { try await fixture.library.installReporting(from: source) }
    }

    // MARK: Refused whole

    /// Each malformed table refuses the file before anything is written.
    @Test(arguments: [
        "a view", "no rowid", "an extra column", "a path as a blob", "a size as text", "bytes as text",
        "a NUL in a path", "a path not named", "two names one on this device", "a file another's folder",
        "a size not its bytes", "an empty file", "a digest not its bytes", "a digest in capitals",
        "a video", "a skipped kind's view", "a web address",
    ])
    func aMalformedTableRefusesTheWholeFile(_ damage: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let skipped = damage == "a skipped kind's view"
        let plain = skipped
            ? try fixture.compiled(Data(Self.translation.utf8), id: "T", in: "plain")
            : try fixture.compiled(Data(Self.book.utf8), id: "B", in: "plain")
        let one = Self.one
        let source = try fixture.carrying(plain) { db in
            func standard(_ rows: [(String, Data)]) throws {
                try Self.createTable(in: db)
                for (path, bytes) in rows { try Self.insert(path, bytes, in: db) }
            }
            switch damage {
            case "a view", "a skipped kind's view":
                try db.execute(sql: "CREATE VIEW module_media AS SELECT 'two.png' AS path, 1 AS size, '' AS sha256, x'00' AS bytes")
            case "no rowid":
                try db.execute(sql: """
                    CREATE TABLE module_media (path TEXT PRIMARY KEY, size INTEGER, sha256 TEXT, bytes BLOB) WITHOUT ROWID
                    """)
                try Self.insert("two.png", one, in: db)
            case "an extra column":
                try db.execute(sql: "CREATE TABLE module_media (path TEXT, size INTEGER, sha256 TEXT, bytes BLOB, more TEXT)")
                try db.execute(sql: "INSERT INTO module_media VALUES ('two.png', ?, ?, ?, NULL)", arguments: [one.count, Self.sha(one), one])
            case "a path as a blob":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES (CAST('two.png' AS BLOB), ?, ?, ?)", arguments: [one.count, Self.sha(one), one])
            case "a size as text":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES ('two.png', 'many', ?, ?)", arguments: [Self.sha(one), one])
            case "bytes as text":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES ('two.png', 4, ?, 'text')", arguments: [Self.sha(Data("text".utf8))])
            case "a NUL in a path":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES (CAST(x'74776f00706e67' AS TEXT), ?, ?, ?)", arguments: [one.count, Self.sha(one), one])
            case "a path not named":
                try standard([("two.png", one), ("three.png", one)])
            case "two names one on this device":
                try standard([("One.png", one), ("one.png", one)])
            case "a file another's folder":
                try standard([("figures", one), ("figures/one.png", one)])
            case "a size not its bytes":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES ('two.png', ?, ?, ?)", arguments: [one.count + 1, Self.sha(one), one])
            case "an empty file":
                try standard([("two.png", Data())])
            case "a digest not its bytes":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES ('two.png', ?, ?, ?)", arguments: [one.count, Self.sha(Self.two), one])
            case "a digest in capitals":
                try Self.createTable(in: db)
                try db.execute(sql: "INSERT INTO module_media VALUES ('two.png', ?, ?, ?)", arguments: [one.count, Self.sha(one).uppercased(), one])
            case "a video":
                try standard([("film.mp4", one)])
            case "a web address":
                try standard([("https:/example.org/map.png", one)])
            default:
                Issue.record("no case \(damage)")
            }
        }

        do {
            _ = try await fixture.library.install(from: source)
            Issue.record("\(damage) installed")
        } catch LampLibraryError.invalidModuleMedia {
        } catch {
            Issue.record("\(damage) was refused for another reason: \(error)")
        }
        for folder in ["Modules", "Databases", "Media"] {
            #expect(!FileManager.default.fileExists(atPath: fixture.libraryRoot.appendingPathComponent(folder).path), "\(folder)")
        }
        let staging = fixture.libraryRoot.appendingPathComponent(LampLibrary.importStagingFolderName)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []).isEmpty)
    }

    // MARK: Memory

    // Apple's only: glibc's count of what malloc holds (mallinfo2) is not
    // visible to Swift, and the resident set counts the fixture's freed
    // memory. The staging under test is the same code everywhere.
    #if canImport(Darwin)
    /// Staging copies a file's bytes out a chunk at a time: 64 MiB grows what
    /// is allocated by far less than its size. The bound is half the file,
    /// as for the unpack, since the count is the whole process's.
    @Test func stagingAFileHoldsAChunkNotTheFile() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let size = 64 << 20
        let database = fixture.root.appendingPathComponent("media.sqlite")
        // Written a chunk at a time, so no buffer the size of the file is
        // freed just before the measurement for the code under test to reuse.
        var state: UInt64 = 0x6C61_6D70
        var hasher = SHA256()
        let queue = try DatabaseQueue(path: database.path)
        let rowid: Int64 = try queue.write { db in
            try Self.createTable(in: db)
            try db.execute(sql: "INSERT INTO module_media VALUES ('big.png', ?, '', zeroblob(?))", arguments: [size, size])
            let rowid = db.lastInsertedRowID
            var blob: OpaquePointer?
            guard sqlite3_blob_open(db.sqliteConnection, "main", "module_media", "bytes", rowid, 1, &blob) == SQLITE_OK
            else { throw DatabaseError(message: "no blob") }
            defer { sqlite3_blob_close(blob) }
            var chunk = [UInt64](repeating: 0, count: (1 << 20) / 8)
            for offset in stride(from: 0, to: size, by: 1 << 20) {
                for index in chunk.indices {
                    state ^= state >> 12
                    state ^= state << 25
                    state ^= state >> 27
                    chunk[index] = state &* 0x2545_F491_4F6C_DD1D
                }
                try chunk.withUnsafeBytes { bytes in
                    hasher.update(bufferPointer: bytes)
                    guard sqlite3_blob_write(blob, bytes.baseAddress, Int32(bytes.count), Int32(offset)) == SQLITE_OK
                    else { throw DatabaseError(message: "short write") }
                }
            }
            return rowid
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        try queue.write { try $0.execute(sql: "UPDATE module_media SET sha256 = ?", arguments: [digest]) }
        try queue.close()

        // Measured as the bytes malloc has handed out and not had back, not
        // as the footprint: building the fixture leaves freed memory the
        // footprint still counts, which code holding the file whole would
        // reuse unseen.
        let start = Self.allocated()
        var peak = start
        let staged = try LampModuleMedia.stage(
            [.init(rowid: rowid, path: "big.png", size: Int64(size), sha256: digest)],
            from: database, into: fixture.root
        ) { peak = max(peak, Self.allocated()) }

        #expect(try FileManager.default.attributesOfItem(atPath: staged[0].path)[.size] as? Int == size)
        #expect(peak - start < 32 << 20, "grew \((peak - start) >> 20) MiB")
    }

    /// The bytes malloc has handed out and not had back.
    static func allocated() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Int(statistics.size_in_use)
    }
    #endif
}
