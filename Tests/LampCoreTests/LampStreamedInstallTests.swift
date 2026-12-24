import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// C2 of the media-carrying `.lamp` plan: a module is unpacked a chunk at a
/// time to a staging folder at the library's root, and put in place by
/// rename.
struct LampStreamedInstallTests {
    private func translation(name: String) -> String {
        #"""
        {"meta":{"schemaVersion":"1.0","id":"T","type":"translation","name":"\#(name)","abbreviation":"T","language":"en","versification":"eng"},
         "books":[{"id":"John","name":"John","number":43,"testament":"NT","chapters":[{"chapter":1,"verses":[
           {"v":1,"content":{"text":"In the beginning"}}
         ]}]}]}
        """#
    }

    private struct Fixture {
        let root: URL
        let library: LampLibrary

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-streamed-install-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        }

        /// The module compiled to `T.lamp` in `folder`, named for its ID as
        /// the compiler requires.
        func module(_ json: String, in folder: String = "") throws -> URL {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("T.lamp")
            try? FileManager.default.removeItem(at: url)
            _ = try LampModuleCompiler().compile(data: Data(json.utf8), sourceFilename: "T.json", destinationURL: url)
            return url
        }

        func installed(_ folder: String, _ suffix: String) throws -> URL {
            try #require(FileManager.default.contentsOfDirectory(
                at: library.rootURL.appendingPathComponent(folder), includingPropertiesForKeys: nil
            ).first { $0.pathExtension == suffix })
        }

        func date(of folder: String) throws -> Date? {
            try FileManager.default.attributesOfItem(
                atPath: library.rootURL.appendingPathComponent(folder).path
            )[.modificationDate] as? Date
        }

        /// Nothing an install staged is left behind.
        var nothingStaged: Bool {
            let staging = library.rootURL.appendingPathComponent(LampLibrary.importStagingFolderName)
            return ((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []).isEmpty
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func theStoredModuleIsTheSourcesBytesAndTheDatabaseItsUnpacking() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.module(translation(name: "Alpha"))

        _ = try await fixture.library.install(from: source)

        let stored = try fixture.installed("Modules", "lamp")
        #expect(try Data(contentsOf: stored) == Data(contentsOf: source))
        let expanded = try LampZlib.decompress(Data(contentsOf: source))
        #expect(try Data(contentsOf: fixture.installed("Databases", "sqlite")) == expanded)
        #expect(fixture.nothingStaged)
    }

    @Test(arguments: SyncModuleFixture.allCases, [false, true])
    func personalArchivesAndCompiledModulesInstallAndSearch(_ module: SyncModuleFixture, compiled: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source: URL
        if compiled {
            let json = switch module {
            case .study:
                #"""
                {"meta":{"schemaVersion":"1.1","id":"study","type":"notes","name":"Study Notes"},
                 "book":"Genesis","bookNumber":1,"chapters":[{"chapter":1,"verses":[
                   {"sv":1001001,"commentary":{"text":"Daybreak"}}]}]}
                """#
            case .daily:
                #"""
                {"meta":{"schemaVersion":"1.0","id":"daily","type":"devotional","title":"Daily",
                         "tags":[],"date":"2026-01-01","category":"Reflection"},
                 "content":[{"type":"paragraph","content":{"text":"Daybreak"}}]}
                """#
            }
            source = fixture.root.appendingPathComponent("\(module.rawValue).lamp")
            _ = try LampModuleCompiler().compile(
                data: Data(json.utf8), sourceFilename: "\(module.rawValue).json", destinationURL: source
            )
        } else {
            source = try module.file(in: fixture.root, content: "Daybreak")
        }

        let installed = try await fixture.library.install(from: source)
        #expect(installed.id == module.rawValue)
        #expect(installed.kind == (module == .study ? .notes : .devotional))
        let results = try await fixture.library.searchModules(query: "Daybreak", kinds: [installed.kind])
        #expect(results.map(\.moduleID) == [module.rawValue])
    }

    @Test(arguments: ["missing", "corrupt"])
    func theBookArchiveStillBlocksNotesWithoutAReadableDatabase(_ damage: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.library.install(from: SyncModuleFixture.studyBook(in: fixture.root))
        let archive = try fixture.installed("Modules", "lamp")
        let database = try fixture.installed("Databases", "sqlite")
        let bookBytes = try Data(contentsOf: archive)
        if damage == "missing" {
            try FileManager.default.removeItem(at: database)
        } else {
            try Data("damaged".utf8).write(to: database)
        }
        let notes = try SyncModuleFixture.study.file(in: fixture.root, content: "Study notes")

        await #expect(throws: LampLibraryError.moduleKindConflict(id: "study", installed: .book, incoming: .notes)) {
            try await fixture.library.install(from: notes)
        }
        #expect(try Data(contentsOf: archive) == bookBytes)
        #expect((try? Data(contentsOf: database)) == (damage == "missing" ? nil : Data("damaged".utf8)))
        #expect(fixture.nothingStaged)
    }

    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"))
    func aDeniedArchiveReadStopsReplacementWhenTheDatabaseIsMissing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.library.install(from: SyncModuleFixture.studyBook(in: fixture.root))
        let archive = try fixture.installed("Modules", "lamp")
        let database = try fixture.installed("Databases", "sqlite")
        let bookBytes = try Data(contentsOf: archive)
        try FileManager.default.removeItem(at: database)
        let notes = try SyncModuleFixture.study.file(in: fixture.root, content: "Study notes")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: archive.path)

        do {
            try await fixture.library.install(from: notes)
            Issue.record("Replaced a module whose archive could not be read")
        } catch {
            #expect((error as NSError).domain == NSPOSIXErrorDomain)
            #expect((error as NSError).code == Int(EACCES))
            let path = try #require((error as NSError).userInfo[NSFilePathErrorKey] as? String)
            #expect(URL(fileURLWithPath: path).resolvingSymlinksInPath() == archive.resolvingSymlinksInPath())
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)
        #expect(try Data(contentsOf: archive) == bookBytes)
        #expect(!FileManager.default.fileExists(atPath: database.path))
        #expect(fixture.nothingStaged)
    }

    @Test(arguments: [false, true])
    func aBookReinstallRepairsACorruptDatabase(evenIfArchiveIsCorrupt: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try SyncModuleFixture.studyBook(in: fixture.root)
        let book = try await fixture.library.install(from: source)
        let database = try fixture.installed("Databases", "sqlite")
        let archive = try fixture.installed("Modules", "lamp")
        try Data("damaged".utf8).write(to: database)
        if evenIfArchiveIsCorrupt { try Data("damaged".utf8).write(to: archive) }

        #expect(try await fixture.library.install(from: source) == book)
        #expect(try Data(contentsOf: archive) == Data(contentsOf: source))
        #expect(try Data(contentsOf: database) == LampZlib.decompress(Data(contentsOf: source)))
        #expect(fixture.nothingStaged)
    }

    @Test func aBookReinstallRepairsAMissingModuleType() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try SyncModuleFixture.studyBook(in: fixture.root)
        let book = try await fixture.library.install(from: source)
        let database = try fixture.installed("Databases", "sqlite")
        let queue = try DatabaseQueue(path: database.path)
        try await queue.write { try $0.execute(sql: "ALTER TABLE module_format DROP COLUMN module_type") }
        try queue.close()

        // The archive still protects the book from a different kind with the same ID.
        let notes = try SyncModuleFixture.study.file(in: fixture.root, content: "Study notes")
        await #expect(throws: LampLibraryError.moduleKindConflict(id: "study", installed: .book, incoming: .notes)) {
            try await fixture.library.install(from: notes)
        }
        #expect(try await fixture.library.install(from: source) == book)
        #expect(try Data(contentsOf: database) == LampZlib.decompress(Data(contentsOf: source)))
        #expect(fixture.nothingStaged)
    }

    @Test func notesCannotReplaceABookWithTheSameID() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let book = try await fixture.library.install(from: SyncModuleFixture.studyBook(in: fixture.root))
        let archive = try fixture.installed("Modules", "lamp")
        let database = try fixture.installed("Databases", "sqlite")
        let bookBytes = try Data(contentsOf: archive)
        let databaseBytes = try Data(contentsOf: database)
        let notes = try SyncModuleFixture.study.file(in: fixture.root, content: "Study notes")

        await #expect(throws: LampLibraryError.moduleKindConflict(id: "study", installed: .book, incoming: .notes)) {
            try await fixture.library.install(from: notes)
        }
        #expect(try Data(contentsOf: archive) == bookBytes)
        #expect(try Data(contentsOf: database) == databaseBytes)
        #expect(try await fixture.library.installedModules() == [book])
    }

    @Test(arguments: LampPersonalModule.allCases)
    func personalIDsAreReservedEvenForACompiledInstall(_ personal: LampPersonalModule) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = fixture.root.appendingPathComponent("notes.sqlite")
        let notes = try LampPersonalNotesFile.archive([
            LampVerseNote(id: "\(personal.id):1001001", reference: 1_001_001, content: "Outside")
        ], moduleID: personal.id)
        try LampZlib.decompress(notes).write(to: database)

        await #expect(throws: LampLibraryError.reservedModuleIdentifier(personal.id)) {
            try await fixture.library.install(compiledDatabaseAt: database)
        }
        #expect(try await fixture.library.installedModules().isEmpty)
    }

    /// A module reached through a link is stored as a file, never as the link.
    @Test func aModuleReachedThroughALinkIsStoredAsAFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.module(translation(name: "Alpha"))
        let link = fixture.root.appendingPathComponent("Link.lamp")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)

        _ = try await fixture.library.install(from: link)

        let stored = try fixture.installed("Modules", "lamp")
        let type = try FileManager.default.attributesOfItem(atPath: stored.path)[.type] as? FileAttributeType
        #expect(type == .typeRegular)
        #expect(try Data(contentsOf: stored) == Data(contentsOf: source))
    }

    /// A module that fails to install touches neither folder sync reads as
    /// work, leaves nothing staged, and leaves the module before it readable.
    @Test(arguments: ["truncated", "not zlib"])
    func aFailedInstallMovesNeitherFolderAndKeepsThePreviousModule(_ damage: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try await fixture.library.install(from: fixture.module(translation(name: "Alpha")))
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        for folder in ["Modules", "Databases"] {
            try FileManager.default.setAttributes(
                [.modificationDate: old], ofItemAtPath: fixture.library.rootURL.appendingPathComponent(folder).path
            )
        }
        let good = try Data(contentsOf: fixture.module(translation(name: "Bravo"), in: "good"))
        let bad = fixture.root.appendingPathComponent("T.lamp")
        try (damage == "truncated" ? good.prefix(good.count / 2) : Data(repeating: 0xFF, count: 64)).write(to: bad)

        await #expect(throws: LampLibraryError.decompressionFailed) {
            try await fixture.library.install(from: bad)
        }

        #expect(try fixture.date(of: "Modules") == old)
        #expect(try fixture.date(of: "Databases") == old)
        for folder in ["Modules", "Databases"] {
            let names = try FileManager.default.contentsOfDirectory(
                atPath: fixture.library.rootURL.appendingPathComponent(folder).path
            )
            #expect(names.count == 1 && !names[0].hasPrefix("."), "\(folder) holds only the module: \(names)")
        }
        #expect(fixture.nothingStaged)
        #expect(try await fixture.library.installedModules().map(\.name) == ["Alpha"])
        let chapter = try await fixture.library.chapter(moduleID: "T", bookNumber: 43, chapterNumber: 1)
        #expect(chapter.verses.first?.text == "In the beginning")
    }

    /// A library whose first install fails is given neither folder: staging
    /// is at its root, not inside either.
    @Test func aFirstInstallThatFailsMakesNeitherFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let bad = fixture.root.appendingPathComponent("T.lamp")
        try Data(repeating: 0xFF, count: 64).write(to: bad)

        await #expect(throws: LampLibraryError.decompressionFailed) {
            try await fixture.library.install(from: bad)
        }

        for folder in ["Modules", "Databases"] {
            #expect(!FileManager.default.fileExists(atPath: fixture.library.rootURL.appendingPathComponent(folder).path))
        }
        #expect(fixture.nothingStaged)
    }

    /// A folder named like a module is refused before anything is copied.
    @Test func aFolderNamedLikeAModuleIsRefusedUncopied() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let folder = fixture.root.appendingPathComponent("T.lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 1 << 20).write(to: folder.appendingPathComponent("big"))

        await #expect(throws: LampLibraryError.decompressionFailed) {
            try await fixture.library.install(from: folder)
        }
        #expect(fixture.nothingStaged)
    }

    @Test(arguments: LampMediaScope.allCases)
    func attachmentCleanupUsesTheStagingFoldersDate(_ scope: LampMediaScope) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let fm = FileManager.default
        let parent = fixture.library.rootURL.appendingPathComponent("Media/\(scope.folder)")
        let stale = parent.appendingPathComponent(".attachment+\(UUID().uuidString)")
        let live = parent.appendingPathComponent(".attachment+\(UUID().uuidString)")
        let legacy = parent.appendingPathComponent(".attachment-\(UUID().uuidString)")
        let old = Date(timeIntervalSince1970: 1)
        for folder in [stale, live] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("file")
            try Data([1]).write(to: file)
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        }
        try Data([2]).write(to: legacy)
        for item in [stale, legacy] {
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: item.path)
        }
        let backup = fixture.root.appendingPathComponent("backup")
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        _ = try await fixture.library.exportPortableBackup(to: backup)
        let files = backup.appendingPathComponent("Media/\(scope.folder)")
        #expect(try fm.contentsOfDirectory(atPath: files.path).isEmpty)
        _ = try await fixture.library.install(from: fixture.module(translation(name: "Alpha")))
        #expect(try fm.contentsOfDirectory(atPath: parent.path) == [live.lastPathComponent])
    }

    /// An install that died more than a day ago leaves a folder the next
    /// install clears; a younger one may be another process's, still going.
    @Test func aStaleStagingFolderIsClearedAndAYoungOneKept() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let staging = fixture.library.rootURL.appendingPathComponent(LampLibrary.importStagingFolderName)
        let stale = staging.appendingPathComponent("stale")
        let young = staging.appendingPathComponent("young")
        for folder in [stale, young] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-2 * 86_400)], ofItemAtPath: stale.path
        )

        _ = try await fixture.library.install(from: fixture.module(translation(name: "Alpha")))

        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == ["young"])
    }

    #if canImport(Darwin)
    /// As a copy of a file with Finder's Locked flag was once left there.
    @Test func aStaleLockedFileIsClearedFromStaging() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let staging = fixture.library.rootURL.appendingPathComponent(LampLibrary.importStagingFolderName)
        let stale = staging.appendingPathComponent("stale"), fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("picture".utf8).write(to: stale)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * 86_400)], ofItemAtPath: stale.path)
        try fm.setAttributes([.immutable: true], ofItemAtPath: stale.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: stale.path) }
        _ = try await fixture.library.install(from: fixture.module(translation(name: "Alpha")))
        #expect(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)
    }
    #endif
}
