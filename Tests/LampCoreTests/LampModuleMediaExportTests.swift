import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// C4b of the media-carrying `.lamp` plan: a module exported with the
/// pictures it names that are here imports into another library with every
/// byte, and the exporter never writes what the importer refuses.
struct LampModuleMediaExportTests {
    typealias Fixture = LampModuleMediaImportTests.Fixture
    static let one = LampModuleMediaImportTests.one
    static let two = LampModuleMediaImportTests.two

    static func put(_ data: Data, at path: String, in library: LampLibrary) throws {
        let url = library.rootURL.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Every row of every table, by table, each table's rows sorted.
    static func contents(ofDatabaseIn library: LampLibrary) throws -> [String: [String]] {
        let folder = library.rootURL.appendingPathComponent("Databases")
        let url = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "sqlite" })
        let queue = try DatabaseQueue(path: url.path)
        defer { try? queue.close() }
        return try queue.read { db in
            var contents: [String: [String]] = [:]
            for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") {
                contents[table] = try Row.fetchAll(db, sql: "SELECT * FROM \"\(table)\"").map(\.description).sorted()
            }
            return contents
        }
    }

    static var commentary: Data {
        get throws {
            try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../Schemas/commentary_rich_example.json").standardizedFileURL)
        }
    }

    // MARK: Round trips

    /// A book's pictures here go out with it and come in where sync puts
    /// them; what is not here, and its web address, are counted.
    @Test func aBookExportedWithItsPicturesImportsWithEveryByte() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"))
        try Self.put(Self.one, at: "Media/Books/B/figures/one.png", in: library)
        try Self.put(Self.two, at: "Media/Books/B/two.png", in: library)
        let destination = fixture.root.appendingPathComponent("B.lamp")

        let dryRun = try await library.mediaToCarry(moduleID: "B")
        let count = try await library.exportModuleCarryingMedia(moduleID: "B", to: destination)

        var expected = LampModuleMediaExport()
        expected.files = 2
        expected.bytes = Int64(Self.one.count + Self.two.count)
        expected.missing = 3 // One.png, one.png, and figures, which is a folder
        expected.webAddresses = 1
        #expect(count == expected)
        #expect(dryRun == expected)

        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other", isDirectory: true))
        let installation = try await other.installReporting(from: destination)
        #expect(installation.media.files == [
            .init(path: "figures/one.png", outcome: .placed), .init(path: "two.png", outcome: .placed),
        ])
        let folder = other.rootURL.appendingPathComponent("Media/Books/B")
        #expect(try Data(contentsOf: folder.appendingPathComponent("figures/one.png")) == Self.one)
        #expect(try Data(contentsOf: folder.appendingPathComponent("two.png")) == Self.two)
        #expect(try Self.contents(ofDatabaseIn: other) == Self.contents(ofDatabaseIn: library))
    }

    @Test func aCommentaryExportedWithItsMediaImportsWithEveryByte() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Self.commentary, id: "EXR_John", in: "plain"))
        let talk = Data("a recording".utf8)
        try Self.put(Self.one, at: "Media/Commentaries/EXR_John/prologue-map.png", in: library)
        try Self.put(talk, at: "Media/Commentaries/EXR_John/talk.m4a", in: library)
        let destination = fixture.root.appendingPathComponent("EXR_John.lamp")

        let count = try await library.exportModuleCarryingMedia(moduleID: "EXR_John", to: destination)

        #expect(count.files == 2 && count.missing == 0)
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other", isDirectory: true))
        let installation = try await other.installReporting(from: destination)
        #expect(installation.media.files.map(\.outcome) == [.placed, .placed])
        let folder = other.rootURL.appendingPathComponent("Media/Commentaries/EXR_John")
        #expect(try Data(contentsOf: folder.appendingPathComponent("prologue-map.png")) == Self.one)
        #expect(try Data(contentsOf: folder.appendingPathComponent("talk.m4a")) == talk)
        #expect(try Self.contents(ofDatabaseIn: other) == Self.contents(ofDatabaseIn: library))
    }

    /// The files an export looks for are named for a caller that fetches
    /// them first, as the export looks: each image or recording once, a
    /// name decoded and then as written, never a video or a web address,
    /// and nothing for a kind that carries no media.
    @Test func theFilesAnExportLooksForAreNamedForAFetch() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let book = fixture.root.appendingPathComponent("book.sqlite")
        try LampZlib.decompress(
            fileAt: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"), to: book
        )
        let commentary = fixture.root.appendingPathComponent("commentary.sqlite")
        try LampZlib.decompress(fileAt: fixture.compiled(Self.commentary, id: "EXR_John", in: "plain"), to: commentary)

        #expect(try LampModuleMedia.carriablePaths(databaseAt: book, moduleID: "B", kind: .book)
            == ["figures/one.png", "two.png", "One.png", "one.png", "figures"])
        let escaped = LampModuleMediaImportTests.book.replacingOccurrences(
            of: #"{"id":"one","type":"image""#,
            with: #"{"id":"escaped","type":"image","filename":"Figure%20A.png","mimeType":"image/png"},"#
                + #"{"id":"one","type":"image""#
        )
        let literal = fixture.root.appendingPathComponent("literal.sqlite")
        try LampZlib.decompress(fileAt: fixture.compiled(Data(escaped.utf8), id: "B", in: "literal"), to: literal)
        #expect(try LampModuleMedia.carriablePaths(databaseAt: literal, moduleID: "B", kind: .book)
            == ["Figure A.png", "Figure%20A.png", "figures/one.png", "two.png", "One.png", "one.png", "figures"])
        // A name opening with a combining mark keeps it.
        let marked = LampModuleMediaImportTests.book.replacingOccurrences(
            of: #"{"id":"one","type":"image""#,
            with: #"{"id":"marked","type":"image","filename":"%CC%81plates/map.png","mimeType":"image/png"},"#
                + #"{"id":"one","type":"image""#
        )
        let combining = fixture.root.appendingPathComponent("combining.sqlite")
        try LampZlib.decompress(fileAt: fixture.compiled(Data(marked.utf8), id: "B", in: "marked"), to: combining)
        #expect(try LampModuleMedia.carriablePaths(databaseAt: combining, moduleID: "B", kind: .book).prefix(2)
            .map { Array($0.utf8) } == [Array("\u{301}plates/map.png".utf8), Array("%CC%81plates/map.png".utf8)])
        // Nothing is named for a module the export refuses.
        let utf16 = fixture.root.appendingPathComponent("utf16.sqlite")
        try Self.copy(book, to: utf16, encoding: "UTF-16le")
        #expect(throws: LampModuleMedia.ExportError.notUTF8) {
            try LampModuleMedia.carriablePaths(databaseAt: utf16, moduleID: "B", kind: .book)
        }
        let named = try LampModuleMedia.carriablePaths(databaseAt: commentary, moduleID: "EXR_John", kind: .commentary)
        #expect(named.contains("prologue-map.png") && named.contains("talk.m4a"), "\(named)")
        #expect(Set(named).count == named.count)
        #expect(try LampModuleMedia.carriablePaths(databaseAt: book, moduleID: "B", kind: .translation) == [])
    }

    // MARK: Never what the importer refuses

    /// What a reader shows but an import would refuse is left out: an empty
    /// file, a second name for one file, and a file where another's folder
    /// goes, found in a second of the book's folders. The rest imports.
    @Test func whatTheExporterLeavesOutIsWhatTheImporterWouldRefuse() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"))
        try Self.put(Self.one, at: "Media/Modules/B/figures/one.png", in: library)
        try Self.put(Data("a file where a folder goes".utf8), at: "Media/Books/B/figures", in: library)
        try Self.put(Data(), at: "Media/Books/B/two.png", in: library)
        try Self.put(Self.two, at: "Media/Books/B/One.png", in: library)
        let destination = fixture.root.appendingPathComponent("B.lamp")

        let count = try await library.exportModuleCarryingMedia(moduleID: "B", to: destination)

        #expect(count.files == 2, "figures/one.png and One.png")
        #expect(count.webAddresses == 1)
        // `one.png` is One.png's second name on a volume that ignores case,
        // and missing on one that does not.
        #expect(count.notCarried >= 2 && count.notCarried + count.missing == 3, "\(count)")
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other", isDirectory: true))
        let installation = try await other.installReporting(from: destination)
        #expect(installation.media.files.map(\.path) == ["figures/one.png", "One.png"])
        #expect(installation.media.files.allSatisfy { $0.outcome == .placed })
    }

    @Test func exportOmitsAFileAtAMarkedPicturesParent() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let path = "figures/\u{301}one.png"
        let book = LampModuleMediaImportTests.book.replacingOccurrences(of: "figures/one.png", with: path)
        _ = try await library.install(from: fixture.compiled(Data(book.utf8), id: "B", in: "plain"))
        try Self.put(Self.one, at: "Media/Modules/B/" + path, in: library)
        try Self.put(Self.two, at: "Media/Books/B/figures", in: library)
        let destination = fixture.root.appendingPathComponent("B.lamp")
        let count = try await library.exportModuleCarryingMedia(moduleID: "B", to: destination)
        #expect(count.files == 1)
        #expect(count.notCarried == 1)
    }

    /// A file larger than an import takes is left out, unread.
    @Test func aFileLargerThanAnImportTakesIsLeftOut() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"))
        try Self.sparse(LampModuleMedia.largestFile + 1, at: "Media/Books/B/two.png", in: library)

        let count = try await library.mediaToCarry(moduleID: "B")

        #expect(count.files == 0 && count.notCarried == 1)
    }

    /// More bytes than an import takes refuse the export before a file is
    /// read, and nothing is written.
    @Test func moreMediaThanAnImportTakesRefusesTheExport() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let entries = (0..<9).map {
            #"{"id":"p\#($0)","type":"image","filename":"p\#($0).png","mimeType":"image/png"}"#
        }.joined(separator: ",")
        let book = LampModuleMediaImportTests.book.replacingOccurrences(
            of: #"{"id":"one","type":"image""#, with: entries + #",{"id":"one","type":"image""#
        )
        _ = try await library.install(from: fixture.compiled(Data(book.utf8), id: "B", in: "plain"))
        for index in 0..<9 {
            try Self.sparse(500 << 20, at: "Media/Books/B/p\(index).png", in: library)
        }
        let destination = fixture.root.appendingPathComponent("B.lamp")

        // Required, so that limits not applied never read 4.5 GB.
        try #require(try await !library.mediaToCarry(moduleID: "B").isWithinLimits)
        await #expect {
            try await library.exportModuleCarryingMedia(moduleID: "B", to: destination)
        } throws: { error in
            guard case LampModuleMedia.ExportError.moreThanLampTakes(let count) = error else { return false }
            return count.files == 9
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    static func sparse(_ size: Int64, at path: String, in library: LampLibrary) throws {
        try put(Data(), at: path, in: library)
        let handle = try FileHandle(forWritingTo: library.rootURL.appendingPathComponent(path))
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(size))
    }

    /// A file's bytes and digest go in by blob I/O, in place: no statement
    /// rewrites its row, which would read the whole of its bytes into
    /// memory, as an `UPDATE` of the digest did. Found by Codex. (The
    /// system SQLite keeps no statistics of its allocations to bound.)
    @Test func embeddingAFileNeverRewritesItsRow() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.root.appendingPathComponent("module.sqlite")
        try DatabaseQueue(path: database.path).close()
        let picture = fixture.root.appendingPathComponent("big.png")
        let size = 3 << 20
        try Data(repeating: 7, count: size).write(to: picture)
        final class Statements: @unchecked Sendable {
            let lock = NSLock()
            var all: [String] = []
            func add(_ sql: String) { lock.withLock { all.append(sql) } }
        }
        let statements = Statements()

        try LampModuleMedia.embed(
            [LampModuleMedia.Embeddable(path: "big.png", url: picture, size: Int64(size))], into: database,
            prepare: { db in db.trace { statements.add($0.expandedDescription) } }
        )

        #expect(statements.all.contains { $0.hasPrefix("INSERT") })
        #expect(!statements.all.contains { $0.uppercased().hasPrefix("UPDATE") }, "\(statements.all)")
        let queue = try DatabaseQueue(path: database.path)
        defer { try? queue.close() }
        let row = try #require(try queue.read {
            try Row.fetchOne($0, sql: "SELECT sha256, length(bytes) AS length FROM module_media")
        })
        #expect((row["sha256"] as String) == LampModuleMediaImportTests.sha(Data(repeating: 7, count: size)))
        #expect((row["length"] as Int) == size)
    }

    /// A module whose text is not UTF-8 is refused before a table is added:
    /// an import would refuse it whole. Found by Codex.
    @Test func aModuleNotInUTF8IsRefused() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.root.appendingPathComponent("module.sqlite")
        let queue = try DatabaseQueue(path: database.path)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA encoding = 'UTF-16'")
            try db.execute(sql: "CREATE TABLE t (x)")
        }
        try queue.close()

        #expect(throws: LampModuleMedia.ExportError.notUTF8) {
            try LampModuleMedia.embed([], into: database)
        }
    }

    /// A book whose ID is another installed book's in another case carries
    /// nothing, as it would take nothing in: the two share one folder on a
    /// volume that ignores case. Found by Codex.
    @Test func aBookNamedLikeAnotherInAnotherCaseCarriesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        func book(_ id: String) -> Data {
            Data(LampModuleMediaImportTests.book.replacingOccurrences(of: #""id":"B""#, with: #""id":"\#(id)""#).utf8)
        }
        _ = try await library.install(from: fixture.compiled(book("Study"), id: "Study", in: "upper"))
        _ = try await library.install(from: fixture.compiled(book("study"), id: "study", in: "lower"))
        try Self.put(Self.two, at: "Media/Books/Study/two.png", in: library)

        let count = try await library.mediaToCarry(moduleID: "study")

        #expect(count.files == 0, "\(count)")
    }

    /// A commentary whose ID is not a plain name has no place for its
    /// pictures in any library, so none are carried. Found by Codex.
    @Test func aCommentaryWithNoPlaceForItsPicturesCarriesNone() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let json = try String(decoding: Self.commentary, as: UTF8.self).replacingOccurrences(of: "EXR_John", with: "EXR John")
        _ = try await library.install(from: fixture.compiled(Data(json.utf8), id: "EXR John", in: "plain"))
        try Self.put(Self.one, at: "Media/Commentaries/EXR John/prologue-map.png", in: library)
        try Self.put(Self.two, at: "Media/Commentaries/EXR John/talk.m4a", in: library)

        let count = try await library.mediaToCarry(moduleID: "EXR John")

        #expect(count.files == 0 && count.notCarried == 2, "\(count)")
    }

    /// A commentary's name is taken by its first spelling, however often
    /// another spelling is named after it: on a volume that ignores case
    /// both would be found as one file, which an import refuses twice.
    /// The compiler refuses such a module, so this one is edited after.
    /// Found by Codex.
    @Test func aCommentarysNameKeepsItsFirstSpellingHoweverOftenAnotherIsNamed() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let json = try String(decoding: Self.commentary, as: UTF8.self).replacingOccurrences(
            of: #""media": ["#,
            with: #""media": [{"id":"upper","type":"image","filename":"Map.png","mimeType":"image/png"},"#
                + #"{"id":"lower","type":"image","filename":"mapB.png","mimeType":"image/png"},"#
                + #"{"id":"again","type":"image","filename":"mapC.png","mimeType":"image/png"},"#
        )
        let plain = try fixture.compiled(Data(json.utf8), id: "EXR_John", in: "plain")
        _ = try await library.install(from: fixture.carrying(plain) { db in
            try db.execute(sql: """
                UPDATE commentary_books
                SET media_json = replace(replace(media_json, 'mapB.png', 'map.png'), 'mapC.png', 'map.png')
                """)
        })
        try Self.put(Self.one, at: "Media/Commentaries/EXR_John/Map.png", in: library)
        let destination = fixture.root.appendingPathComponent("EXR_John.lamp")

        let count = try await library.exportModuleCarryingMedia(moduleID: "EXR_John", to: destination)

        #expect(count.files == 1 && count.notCarried == 1, "\(count)")
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other", isDirectory: true))
        #expect(try await other.installReporting(from: destination).media.files == [.init(path: "Map.png", outcome: .placed)])
    }

    /// An entry the reader finds only under its literal name is carried,
    /// even after an earlier entry of the same path found nothing. Found by
    /// Codex.
    @Test func aFileFoundUnderItsLiteralNameIsCarried() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let book = LampModuleMediaImportTests.book.replacingOccurrences(
            of: #"{"id":"one","type":"image""#,
            with: #"{"id":"spaced","type":"image","filename":"Figure A.png","mimeType":"image/png"},"#
                + #"{"id":"escaped","type":"image","filename":"Figure%20A.png","mimeType":"image/png"},"#
                + #"{"id":"one","type":"image""#
        )
        _ = try await library.install(from: fixture.compiled(Data(book.utf8), id: "B", in: "plain"))
        try Self.put(Self.one, at: "Media/Books/B/Figure%20A.png", in: library)

        let count = try await library.mediaToCarry(moduleID: "B")

        #expect(count.files == 1 && count.bytes == Int64(Self.one.count), "\(count)")
    }

    /// An export into the library itself is refused, and the stored module
    /// is untouched: one carrying its table must never take a stored
    /// module's place. Found by Codex.
    @Test func anExportIntoTheLibraryIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"))
        try Self.put(Self.two, at: "Media/Books/B/two.png", in: library)
        let stored = try fixture.stored("Modules", "lamp")
        let before = try Data(contentsOf: stored)

        await #expect(throws: LampLibraryError.self) {
            try await library.exportModuleCarryingMedia(moduleID: "B", to: stored)
        }
        #expect(try Data(contentsOf: stored) == before)
        let marked = library.rootURL.appendingPathComponent("\u{301}inside", isDirectory: true)
        try FileManager.default.createDirectory(at: marked, withIntermediateDirectories: true)
        await #expect(throws: LampLibraryError.self) {
            try await library.exportModuleCarryingMedia(moduleID: "B", to: marked.appendingPathComponent("B.lamp"))
        }
    }

    /// An export is named as an import takes it, and its count fails as
    /// the export would without the stored module. Found by Codex.
    @Test func anExportNotNamedLampOrWithoutItsStoredModuleIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"))
        try Self.put(Self.two, at: "Media/Books/B/two.png", in: library)
        let unnamed = fixture.root.appendingPathComponent("B")

        await #expect(throws: LampLibraryError.invalidFileExtension) {
            try await library.exportModuleCarryingMedia(moduleID: "B", to: unnamed)
        }
        #expect(!FileManager.default.fileExists(atPath: unnamed.path))

        try FileManager.default.removeItem(at: fixture.stored("Modules", "lamp"))
        await #expect(throws: LampLibraryError.self) {
            try await library.mediaToCarry(moduleID: "B")
        }
    }

    /// Nor into `Modules` reached through a link, wherever it points. Found
    /// by Codex.
    @Test func anExportIntoALinkedModulesFolderIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let elsewhere = fixture.root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: library.rootURL, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: library.rootURL.appendingPathComponent("Modules"), withDestinationURL: elsewhere
        )
        _ = try await library.install(from: fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain"))
        let stored = try #require(try FileManager.default.contentsOfDirectory(at: elsewhere, includingPropertiesForKeys: nil).first)
        let before = try Data(contentsOf: stored)

        await #expect(throws: LampLibraryError.self) {
            try await library.exportModuleCarryingMedia(moduleID: "B", to: stored)
        }
        #expect(try Data(contentsOf: stored) == before)
    }

    /// Two files the reader shows under two names of one carried path: one
    /// is carried, and the other counted as not. Found by Codex.
    @Test func aSecondFileForOneCarriedPathIsCountedNotCarried() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let book = LampModuleMediaImportTests.book.replacingOccurrences(
            of: #"{"id":"one","type":"image""#,
            with: #"{"id":"escaped","type":"image","filename":"Figure%20A.png","mimeType":"image/png"},"#
                + #"{"id":"twice","type":"image","filename":"Figure%20%41.png","mimeType":"image/png"},"#
                + #"{"id":"one","type":"image""#
        )
        _ = try await library.install(from: fixture.compiled(Data(book.utf8), id: "B", in: "plain"))
        try Self.put(Self.one, at: "Media/Books/B/Figure%20A.png", in: library)
        try Self.put(Self.two, at: "Media/Books/B/Figure%20%41.png", in: library)

        let count = try await library.mediaToCarry(moduleID: "B")

        #expect(count.files == 1 && count.notCarried == 1, "\(count)")
    }

    /// A commentary's folder is asked its spelling once for a scan, not once
    /// for each picture, which cost the Mac 2.7 s over a thousand (0075).
    /// Found by Codex.
    @Test func aCommentarysFolderIsListedOncePerScan() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        _ = try await library.install(from: fixture.compiled(Self.commentary, id: "EXR_John", in: "plain"))
        try Self.put(Self.one, at: "Media/Commentaries/EXR_John/prologue-map.png", in: library)
        try Self.put(Self.two, at: "Media/Commentaries/EXR_John/talk.m4a", in: library)
        final class Listings: FileManager, @unchecked Sendable {
            let lock = NSLock()
            var paths: [String] = []
            override func contentsOfDirectory(atPath path: String) throws -> [String] {
                lock.withLock { paths.append(path) }
                return try super.contentsOfDirectory(atPath: path)
            }
        }
        let listings = Listings()
        let database = try fixture.stored("Databases", "sqlite")
        let folder = library.rootURL.appendingPathComponent("Media/Commentaries/EXR_John", isDirectory: true)
        let folders = LampBookMediaFiles.Folders(
            read: [folder], install: folder, anchor: library.rootURL, kindOnly: [folder], kind: .commentary
        )

        let count = try LampModuleMedia.countCarried(
            databaseAt: database, moduleID: "EXR_John", kind: .commentary, folders: folders, fileManager: listings
        )

        #expect(count.files == 2)
        #expect(listings.paths.count == 1, "\(listings.paths)")
    }

    /// A module whose ID the library refuses to install is refused, not
    /// written into a file no library takes. Found by Codex.
    @Test func aModuleWithAnIDNoLibraryInstallsIsRefused() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain) { db in
            // Every reference to the book moves with it.
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            try db.execute(sql: "UPDATE book_modules SET id = 'study+one'")
            try db.execute(sql: "UPDATE module_format SET module_id = 'study+one'")
            for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") {
                for reference in try Row.fetchAll(db, sql: "SELECT * FROM pragma_foreign_key_list(?)", arguments: [table])
                where (reference["table"] as String) == "book_modules" {
                    try db.execute(sql: "UPDATE \"\(table)\" SET \"\(reference["from"] as String)\" = 'study+one'")
                }
            }
        }
        let destination = fixture.root.appendingPathComponent("out.lamp")

        #expect(throws: LampLibraryError.unsafeModuleIdentifier("study+one")) {
            try LampModuleMedia.writeCarryingMedia(moduleAt: source, to: destination) { _, _ in
                LampBookMediaFiles.Folders(read: [], install: fixture.root)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test(arguments: [LampPersonalModule.notes.id, LampPersonalModule.writing.id])
    func aModuleWithAPersonalCollectionIDCannotBeExported(_ id: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let book = LampModuleMediaImportTests.book.replacingOccurrences(of: #""id":"B""#, with: #""id":"\#(id)""#)
        let source = try fixture.compiled(Data(book.utf8), id: id, in: "plain")
        let destination = fixture.root.appendingPathComponent("out.lamp")

        #expect(throws: LampLibraryError.reservedModuleIdentifier(id)) {
            try LampModuleMedia.writeCarryingMedia(moduleAt: source, to: destination) { _, _ in
                LampBookMediaFiles.Folders(read: [], install: fixture.root)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    /// An empty file found for a path does not keep a later entry of that
    /// path from its own file. Found by Codex.
    @Test func anEmptyFileDoesNotHideALaterEntrysFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let book = LampModuleMediaImportTests.book.replacingOccurrences(
            of: #"{"id":"one","type":"image""#,
            with: #"{"id":"escaped","type":"image","filename":"Figure%20A.png","mimeType":"image/png"},"#
                + #"{"id":"twice","type":"image","filename":"Figure%20%41.png","mimeType":"image/png"},"#
                + #"{"id":"one","type":"image""#
        )
        _ = try await library.install(from: fixture.compiled(Data(book.utf8), id: "B", in: "plain"))
        try Self.put(Data(), at: "Media/Books/B/Figure%20A.png", in: library)
        try Self.put(Self.one, at: "Media/Books/B/Figure%20%41.png", in: library)

        let count = try await library.mediaToCarry(moduleID: "B")

        #expect(count.files == 1 && count.bytes == Int64(Self.one.count), "\(count)")
    }

    /// A module no library installs is refused by the export and its count
    /// alike, though the portable inspector takes it: one declaring itself a
    /// commentary that holds no commentary's tables. The export asks the
    /// import's own checks (`LampLibrary.importable`). Found by Codex.
    @Test func aModuleNoLibraryInstallsIsRefusedByExportAndCount() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain")
        let source = try fixture.carrying(plain) { db in
            try db.execute(sql: "UPDATE module_format SET module_type = 'commentary'")
            for table in try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'table' AND name LIKE 'book%'
                  AND name NOT LIKE '%fts_%' ORDER BY rowid DESC
                """) {
                try db.execute(sql: "DROP TABLE IF EXISTS \"\(table)\"")
            }
        }
        _ = try LampPortableModuleInspector.inspect(compressedData: Data(contentsOf: source))
        let destination = fixture.root.appendingPathComponent("out.lamp")
        let folders = LampBookMediaFiles.Folders(read: [], install: fixture.root, kind: .commentary)

        #expect(throws: LampLibraryError.self) {
            try LampModuleMedia.writeCarryingMedia(moduleAt: source, to: destination) { _, _ in folders }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        let database = fixture.root.appendingPathComponent("module.sqlite")
        try LampZlib.decompress(fileAt: source, to: database)
        #expect(throws: LampLibraryError.self) {
            try LampModuleMedia.countCarried(databaseAt: database, moduleID: "B", kind: .commentary, folders: folders)
        }
    }

    /// A module whose text is UTF-16 installs, but cannot carry a table: its
    /// count says so before an export is asked for. Found by Codex.
    @Test func aModuleInUTF16IsRefusedByItsCount() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let plain = try fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain")
        let utf8 = fixture.root.appendingPathComponent("utf8.sqlite")
        try LampZlib.decompress(fileAt: plain, to: utf8)
        let utf16 = fixture.root.appendingPathComponent("utf16.sqlite")
        try Self.copy(utf8, to: utf16, encoding: "UTF-16le")
        let source = fixture.root.appendingPathComponent("B.lamp")
        try LampZlib.compress(fileAt: utf16, to: source)
        _ = try await fixture.library.install(from: source)

        await #expect(throws: LampModuleMedia.ExportError.notUTF8) {
            try await fixture.library.mediaToCarry(moduleID: "B")
        }
    }

    /// `source`'s schema and rows in a new database of `encoding`, read
    /// over one connection and written over another (SQLite attaches only
    /// databases of one encoding): every table, a full-text index's own
    /// tables made by its index, then the rest of the schema.
    static func copy(_ source: URL, to destination: URL, encoding: String) throws {
        var readOnly = Configuration()
        readOnly.readonly = true
        let from = try DatabaseQueue(path: source.path, configuration: readOnly)
        defer { try? from.close() }
        var configuration = Configuration()
        configuration.foreignKeysEnabled = false
        let to = try DatabaseQueue(path: destination.path, configuration: configuration)
        defer { try? to.close() }
        let objects = try from.read { db in
            try Row.fetchAll(db, sql: """
                SELECT type, name, sql FROM sqlite_master
                WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY rowid
                """)
        }
        let tables = objects.filter { ($0["type"] as String) == "table" }
        let virtual = tables.filter { ($0["sql"] as String).uppercased().hasPrefix("CREATE VIRTUAL") }
            .map { $0["name"] as String }
        try to.writeWithoutTransaction { db in try db.execute(sql: "PRAGMA encoding = '\(encoding)'") }
        try to.write { db in
            for table in tables {
                let name: String = table["name"]
                guard !virtual.contains(where: { name.hasPrefix($0 + "_") }) else { continue }
                try db.execute(sql: table["sql"])
            }
            // An index's own tables are its business: its rows go in
            // through it, with their rowids, and it fills them.
            for table in tables {
                let name: String = table["name"]
                guard !virtual.contains(where: { name.hasPrefix($0 + "_") }) else { continue }
                let select = virtual.contains(name) ? "SELECT rowid, *" : "SELECT *"
                let rows = try from.read { try Row.fetchAll($0, sql: "\(select) FROM \"\(name)\"") }
                for row in rows {
                    let columns = row.columnNames.map { "\"\($0)\"" }.joined(separator: ", ")
                    let marks = Array(repeating: "?", count: row.count).joined(separator: ", ")
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO \"\(name)\" (\(columns)) VALUES (\(marks))",
                        arguments: StatementArguments(row.databaseValues)
                    )
                }
            }
            for object in objects where (object["type"] as String) != "table" {
                try db.execute(sql: object["sql"])
            }
        }
    }

    /// A dictionary's or commentary's pictures need an ID that is a plain
    /// name, as an import does; a book's don't.
    @Test func aPictureIsPlaceableOnlyWhereAnImportWouldPlaceIt() {
        for (kind, plainOnly) in [(LampModuleKind.dictionary, true), (.commentary, true), (.book, false)] {
            #expect(LampModuleMedia.isPlaceable("map.png", moduleID: "study-words", kind: kind))
            #expect(LampModuleMedia.isPlaceable("map.png", moduleID: "Study Words", kind: kind) == !plainOnly)
        }
        #expect(!LampModuleMedia.isPlaceable("maps/map.png", moduleID: "study-words", kind: .dictionary))
    }

    /// A file that grows while it is read refuses the export: one being
    /// replaced in place would otherwise go in short or mixed.
    @Test func aFileThatChangesWhileItIsReadRefusesTheExport() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.root.appendingPathComponent("module.sqlite")
        try DatabaseQueue(path: database.path).close()
        let picture = fixture.root.appendingPathComponent("two.png")
        let size = 3 << 20
        try Data(count: size).write(to: picture)
        let file = LampModuleMedia.Embeddable(path: "two.png", url: picture, size: Int64(size))
        var grown = false

        #expect(throws: LampModuleMedia.ExportError.changedWhileRead("two.png")) {
            try LampModuleMedia.embed([file], into: database, afterEachChunk: { _ in
                guard !grown, let handle = try? FileHandle(forWritingTo: picture) else { return }
                grown = true
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data([1]))
                try? handle.close()
            })
        }
    }

    /// A file rewritten in place at its own size, after its first bytes were
    /// read, refuses the export too: only its modification date says so.
    @Test func aFileRewrittenAtItsSizeWhileItIsReadRefusesTheExport() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.root.appendingPathComponent("module.sqlite")
        try DatabaseQueue(path: database.path).close()
        let picture = fixture.root.appendingPathComponent("two.png")
        let size = 3 << 20
        try Data(count: size).write(to: picture)
        // Dated long ago, so the rewrite moves its date wherever the
        // filesystem's clock is coarse.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: picture.path)
        let file = LampModuleMedia.Embeddable(path: "two.png", url: picture, size: Int64(size))
        var rewritten = false

        #expect(throws: LampModuleMedia.ExportError.changedWhileRead("two.png")) {
            try LampModuleMedia.embed([file], into: database, afterEachChunk: { _ in
                guard !rewritten, let handle = try? FileHandle(forWritingTo: picture) else { return }
                rewritten = true
                try? handle.write(contentsOf: Data([1]))
                try? handle.close()
            })
        }
        #expect(try FileManager.default.attributesOfItem(atPath: picture.path)[.size] as? Int == size)
    }
}
