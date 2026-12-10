#if canImport(Darwin)
import Darwin
#endif
import Foundation
import GRDB
@testable import LampModuleKit
import Testing
@testable import LampCore

/// `LampModuleMedia.prepare` and `place`, the steps a caller with its own
/// library takes (the phone): the same checks as `LampLibrary`'s install,
/// with where each file goes left to the caller.
struct LampModuleMediaPreparationTests {
    typealias Imports = LampModuleMediaImportTests

    struct Scratch {
        let fixture: Imports.Fixture
        let staging: URL
        let destination: URL

        init() throws {
            fixture = try Imports.Fixture()
            staging = fixture.root.appendingPathComponent("staging", isDirectory: true)
            destination = fixture.root.appendingPathComponent("placed", isDirectory: true)
        }

        func remove() { fixture.remove() }

        /// `json`'s module carrying `files` (no table when nil), unpacked to
        /// a scratch database of its own.
        func database(_ json: String, id: String, files: [(String, Data)]? = nil) throws -> URL {
            var module = try fixture.compiled(Data(json.utf8), id: id, in: "plain-\(UUID().uuidString)")
            if let files { module = try fixture.carrying(module, files: files, named: "carrying-\(UUID().uuidString)") }
            let url = fixture.root.appendingPathComponent("\(UUID().uuidString).sqlite")
            try LampZlib.decompress(fileAt: module, to: url)
            return url
        }

        var placement: LampExclusivePlacement {
            LampExclusivePlacement(stagingFolder: fixture.root.appendingPathComponent("placing", isDirectory: true))
        }

        func at(_ path: String) -> URL { destination.appendingPathComponent(path) }
    }

    @Test func aBooksFilesAreStagedCheckedAndTheModuleStrippedOfTheTableOnly() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(
            Imports.book, id: "B", files: [("figures/one.png", Imports.one), ("two.png", Imports.two)]
        )
        let rowsBefore = try scratch.fixture.tables(in: database).filter { $0 != LampModuleMedia.tableName }

        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )

        #expect(prepared.files.map(\.path) == ["figures/one.png", "two.png"])
        #expect(try prepared.files.map { try Data(contentsOf: $0.staged) } == [Imports.one, Imports.two])
        #expect(prepared.files.allSatisfy { $0.staged.deletingLastPathComponent().deletingLastPathComponent() == scratch.staging })
        #expect(prepared.skippedForKind == 0)
        #expect(prepared.media.contains { $0.filename == "two.png" })
        let stripped = try #require(prepared.strippedDatabaseURL)
        #expect(try scratch.fixture.tables(in: stripped) == rowsBefore)
        #expect(try LampPortableModuleInspector.inspect(databaseAt: stripped) == .init(id: "B", kind: .book))
    }

    @Test func aModuleWithoutTheTableIsLeftAsItIsAndAsksForNoSpace() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B")
        let before = try Data(contentsOf: database)
        var asked = false

        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging,
            beforeStaging: { _ in asked = true }
        )

        #expect(prepared.files.isEmpty && prepared.strippedDatabaseURL == nil && prepared.skippedForKind == 0)
        #expect(!asked)
        #expect(try Data(contentsOf: database) == before)
        #expect(!FileManager.default.fileExists(atPath: scratch.staging.path))
    }

    /// A kind that places no media is stripped as one that does, so neither
    /// app stores or publishes the table, and nothing is staged.
    @Test func aKindThatPlacesNoMediaIsStrippedWithNothingStaged() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(
            Imports.translation, id: "T", files: [("a.png", Imports.one), ("b.png", Imports.two)]
        )

        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "T", kind: .translation, stagingFolder: scratch.staging
        )

        #expect(prepared.skippedForKind == 2)
        #expect(prepared.files.isEmpty)
        let stripped = try #require(prepared.strippedDatabaseURL)
        #expect(try !scratch.fixture.tables(in: stripped).contains(LampModuleMedia.tableName))
        #expect(stripped.deletingLastPathComponent().deletingLastPathComponent() == scratch.staging)
    }

    /// The space asked for is the library's: the files carried and the
    /// rest of the module twice, once stripped and once packed. A refusal
    /// stops it before anything is staged or stripped.
    @Test func theSpaceAskedForIsTheLibrarysAndARefusalStopsBeforeStaging() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(
            Imports.book, id: "B", files: [("figures/one.png", Imports.one), ("two.png", Imports.two)]
        )
        let size = Int64(try FileManager.default.attributesOfItem(atPath: database.path)[.size] as! Int)
        let carried = Int64(Imports.one.count + Imports.two.count)
        struct NoRoom: Error {}
        var asked: Int64?

        #expect(throws: NoRoom.self) {
            try LampModuleMedia.prepare(
                databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging,
                beforeStaging: { asked = $0; throw NoRoom() }
            )
        }

        #expect(asked == carried + 2 * (size - carried))
        #expect(!FileManager.default.fileExists(atPath: scratch.staging.path))
        #expect(try scratch.fixture.tables(in: database).contains(LampModuleMedia.tableName))
    }

    /// The checks are the library's: a malformed table is refused before
    /// anything is staged.
    @Test func aTableNamingAFileTheModuleDoesntIsRefusedBeforeStaging() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [("elsewhere.png", Imports.one)])

        #expect(throws: LampLibraryError.self) {
            try LampModuleMedia.prepare(databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging)
        }
        #expect(!FileManager.default.fileExists(atPath: scratch.staging.path))
    }

    /// A strip that would leave a module the caller didn't name is refused.
    @Test func aModuleThatReadsAsAnotherWithoutItsTableIsRefused() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two)])

        #expect(throws: LampLibraryError.invalidModuleMedia("the module reads differently without its media")) {
            try LampModuleMedia.prepare(databaseAt: database, moduleID: "B", kind: .translation, stagingFolder: scratch.staging)
        }
    }

    /// Placed, a file where a folder goes, and no place, as the library
    /// reports each.
    @Test func eachFileIsPlacedWhereTheCallerSaysAndReported() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [
            ("figures/one.png", Imports.one), ("two.png", Imports.two), ("One.png", Imports.one),
        ])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        try FileManager.default.createDirectory(at: scratch.destination, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: scratch.at("figures"))
        var placed: [LampModuleMedia.Placed] = []

        let report = try LampModuleMedia.place(
            prepared,
            destination: { $0 == "One.png" ? nil : scratch.at($0 == "two.png" ? "deep/Two.png" : $0) },
            placement: scratch.placement, placed: &placed
        )

        #expect(report.files == [
            .init(path: "figures/one.png", outcome: .leftAlone(.notAFile)),
            .init(path: "two.png", outcome: .placed),
            .init(path: "One.png", outcome: .leftAlone(.noPlaceHere)),
        ])
        #expect(placed.map(\.url) == [scratch.at("deep/Two.png")])
        #expect(try Data(contentsOf: scratch.at("deep/Two.png")) == Imports.two)
        #expect(try Data(contentsOf: scratch.at("figures")) == Data("kept".utf8))
    }

    /// Never over anything: other bytes are kept, the same bytes count as
    /// here, and neither is a file this placed.
    @Test func otherBytesAreLeftAloneTheSameCountAsHereAndTheSkippedCountIsCarried() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(
            Imports.book, id: "B", files: [("two.png", Imports.two), ("One.png", Imports.one)]
        )
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        try FileManager.default.createDirectory(at: scratch.destination, withIntermediateDirectories: true)
        try Imports.one.write(to: scratch.at("two.png"))
        try Imports.one.write(to: scratch.at("One.png"))
        var placed: [LampModuleMedia.Placed] = []

        let report = try LampModuleMedia.place(
            prepared, destination: scratch.at, placement: scratch.placement, placed: &placed
        )

        #expect(report.files == [
            .init(path: "two.png", outcome: .leftAlone(.otherBytes)), .init(path: "One.png", outcome: .alreadyHere),
        ])
        #expect(placed.isEmpty)
        #expect(try Data(contentsOf: scratch.at("two.png")) == Imports.one)

        let skipped = LampModuleMedia.Prepared(files: [], media: [], skippedForKind: 3, strippedDatabaseURL: nil)
        #expect(try LampModuleMedia.place(
            skipped, destination: scratch.at, placement: scratch.placement, placed: &placed
        ).skippedForKind == 3)
    }

    /// What was placed before a failure partway is in `placed`, and undoing
    /// removes a placed file only while it is still the one placed.
    @Test func aFailurePartwayKeepsWhatWasPlacedAndUndoingSparesAReplacement() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [
            ("two.png", Imports.two), ("One.png", Imports.one), ("figures/one.png", Imports.one),
        ])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        try FileManager.default.removeItem(at: prepared.files[2].staged)
        var placed: [LampModuleMedia.Placed] = []

        #expect(throws: (any Error).self) {
            try LampModuleMedia.place(prepared, destination: scratch.at, placement: scratch.placement, placed: &placed)
        }

        try #require(placed.map(\.url) == [scratch.at("two.png"), scratch.at("One.png")])
        #expect(placed.allSatisfy { $0.isStillHere })
        // Another process replaces one since: undoing keeps it.
        try FileManager.default.removeItem(at: scratch.at("One.png"))
        try Data("theirs".utf8).write(to: scratch.at("One.png"))
        #expect(!placed[1].isStillHere)
        placed.forEach { $0.removeIfStillHere() }
        #expect(!FileManager.default.fileExists(atPath: scratch.at("two.png").path))
        #expect(try Data(contentsOf: scratch.at("One.png")) == Data("theirs".utf8))
    }

    /// The file placed is known by the staged file's identity: one put in
    /// its place in the instant after the move is never taken for it.
    @Test func aFileReplacingThePlacedOneInTheInstantAfterIsNeverTakenForIt() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two)])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        let target = scratch.at("two.png")
        // A volume's move that puts the file in, after which another writer
        // replaces it before the import records what it placed: after the
        // exclusive move, or after the link a volume without one falls
        // back to.
        @Sendable func replacedAfter(_ placed: Int32, at to: String) -> Int32 {
            guard placed == 0 else { return placed }
            unlink(to)
            FileManager.default.createFile(atPath: to, contents: Data("theirs".utf8))
            return 0
        }
        let moves = LampExclusivePlacement.Moves(
            rename: { replacedAfter(LampPlatformFile.renameExclusive($0, $1), at: $1) },
            link: { replacedAfter(LampPlatformFile.link($0, $1), at: $1) }
        )
        var placed: [LampModuleMedia.Placed] = []

        _ = try LampModuleMedia.place(
            prepared, destination: { _ in target },
            placement: LampExclusivePlacement(stagingFolder: scratch.staging, moves: moves), placed: &placed
        )

        let file = try #require(placed.first)
        #expect(!file.isStillHere)
        file.removeIfStillHere()
        #expect(try Data(contentsOf: target) == Data("theirs".utf8))
    }

    /// Undoing an import removes a file only while its bytes are still the
    /// ones placed, as well as its identity: a volume that reuses inodes can
    /// give a file another process writes there the same one. Found by
    /// Codex.
    @Test func undoingAnImportRemovesAFileOnlyWhileItHoldsTheBytesPlaced() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two)])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        var placed: [LampModuleMedia.Placed] = []
        _ = try LampModuleMedia.place(prepared, destination: scratch.at, placement: scratch.placement, placed: &placed)
        let file = try #require(placed.first)
        #expect(file.digest == LampSyncContentRevision.digest(for: Imports.two))

        // The same file by its identity, as a volume that reuses inodes could
        // have it: kept unless its bytes are the ones placed.
        let mine = LampModuleMedia.Placed(file.url, identity: file.identity, digest: LampSyncContentRevision.digest(for: Imports.two))
        let theirs = LampModuleMedia.Placed(file.url, identity: file.identity, digest: LampSyncContentRevision.digest(for: Data("theirs".utf8)))
        #expect(mine.isStillHere)
        #expect(!theirs.isStillHere)
        theirs.removeIfStillHere()
        #expect(FileManager.default.fileExists(atPath: file.url.path))
        mine.removeIfStillHere()
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }

    /// A kind that drops its table is asked only the space the rest of the
    /// module takes, twice: the dropped rows are never written.
    @Test func aSkippedKindAsksNoSpaceForTheRowsItDrops() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let big = Data(repeating: 7, count: 4 << 20)
        let database = try scratch.database(Imports.translation, id: "T", files: [("a.png", big)])
        let size = Int64(try FileManager.default.attributesOfItem(atPath: database.path)[.size] as! Int)
        var asked: Int64?

        _ = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "T", kind: .translation, stagingFolder: scratch.staging,
            beforeStaging: { asked = $0 }
        )

        #expect(asked == 2 * (size - Int64(big.count)))
    }

    /// A file whose bytes fail their digest refuses the import and leaves
    /// nothing it staged behind; a second call in the same folder works.
    @Test func aFailedPreparationLeavesNothingStagedAndASecondCallWorks() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let damaged = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two), ("One.png", Imports.one)])
        let queue = try DatabaseQueue(path: damaged.path)
        try queue.write { try $0.execute(sql: "UPDATE module_media SET sha256 = ? WHERE path = 'One.png'", arguments: [Imports.sha(Imports.two)]) }
        try queue.close()

        #expect(throws: LampLibraryError.self) {
            try LampModuleMedia.prepare(databaseAt: damaged, moduleID: "B", kind: .book, stagingFolder: scratch.staging)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.staging.path).isEmpty)

        let good = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two)])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: good, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        #expect(try Data(contentsOf: try #require(prepared.files.first).staged) == Imports.two)
    }

    /// The notes collection may declare its retired alias, which sync
    /// takes for it; a table it carries, dropped, doesn't change that.
    @Test func theNotesCollectionDeclaringItsRetiredAliasIsStrippedAsItself() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let notes = #"""
            {"meta":{"schemaVersion":"1.1","id":"bible-notes","type":"notes","name":"Study Notes"},
             "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,"verses":[
               {"sv":1001004,"title":"Hope","commentary":{"text":"Waiting with patience."}}]}]}
            """#
        let database = try scratch.database(notes, id: "bible-notes", files: [("a.png", Imports.one)])

        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "notes", kind: .notes, stagingFolder: scratch.staging
        )

        #expect(prepared.skippedForKind == 1)
        #expect(prepared.strippedDatabaseURL != nil)
    }

    /// A name the caller's rules say is taken is left alone as other bytes,
    /// with nothing written, even where the same bytes sit under it.
    @Test func aNameTheCallerSaysIsTakenIsLeftAloneWithNothingWritten() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two), ("One.png", Imports.one)])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        var placed: [LampModuleMedia.Placed] = []

        let report = try LampModuleMedia.place(
            prepared, destination: scratch.at, isNameTaken: { $0.lastPathComponent == "two.png" },
            placement: scratch.placement, placed: &placed
        )

        #expect(report.files.map(\.outcome) == [.leftAlone(.otherBytes), .placed])
        #expect(!FileManager.default.fileExists(atPath: scratch.at("two.png").path))
        #expect(placed.map(\.url) == [scratch.at("One.png")])
    }

    /// A file whose path is too long for the system where it goes is left
    /// with no place here, and the rest still go in: never the whole
    /// import failing on it.
    @Test func aFileTooLongForWhereItGoesHasNoPlaceAndTheRestGoIn() throws {
        let scratch = try Scratch()
        defer { scratch.remove() }
        let database = try scratch.database(Imports.book, id: "B", files: [("two.png", Imports.two), ("One.png", Imports.one)])
        let prepared = try LampModuleMedia.prepare(
            databaseAt: database, moduleID: "B", kind: .book, stagingFolder: scratch.staging
        )
        // Each folder name within NAME_MAX, the whole over PATH_MAX.
        let deep = (0..<Int(PATH_MAX) / 200 + 1).reduce(scratch.destination) {
            $0.appendingPathComponent(String(repeating: "d", count: 200) + "\($1)", isDirectory: true)
        }
        #expect(deep.path.utf8.count > Int(PATH_MAX))
        var placed: [LampModuleMedia.Placed] = []

        let report = try LampModuleMedia.place(
            prepared, destination: { $0 == "two.png" ? deep.appendingPathComponent($0) : scratch.at($0) },
            placement: scratch.placement, placed: &placed
        )

        #expect(report.files.map(\.outcome) == [.leftAlone(.noPlaceHere), .placed])
        #expect(placed.map(\.url) == [scratch.at("One.png")])
    }
}
