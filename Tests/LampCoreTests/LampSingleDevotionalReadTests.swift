import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// `devotional(moduleID:id:)` answers about one entry without reading the
/// collection it is in. What matters is that it answers *the same thing* the
/// whole-collection read does — the two share the row mapping so they cannot
/// drift, and these hold them to it for a writing of this device's and for an
/// installed collection alike.
struct LampSingleDevotionalReadTests {
    private func fixture() throws -> (library: LampLibrary, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-one-writing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (LampLibrary(rootURL: root.appendingPathComponent("Library")), root)
    }

    private func writing(_ index: Int) -> LampDevotional {
        LampDevotional(
            id: "writing-\(index)",
            moduleID: LampPersonalModule.writing.id,
            moduleName: LampPersonalModule.writing.name,
            title: "Writing \(index)",
            subtitle: "Number \(index)",
            author: "The Author",
            date: "2026-01-0\(index)",
            tags: ["one", "two"],
            category: "study",
            summary: "A summary.",
            content: "The body of writing \(index).",
            isEditable: true
        )
    }

    @Test func readsOneOfThisDevicesWritings() async throws {
        let (library, root) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...3 { _ = try await library.savePersonalDevotional(writing(index)) }

        let one = try await library.devotional(
            moduleID: LampPersonalModule.writing.id, id: "writing-2"
        )
        let fromTheWholeList = try await library.devotionals()
            .first { $0.id == "writing-2" }

        #expect(one == fromTheWholeList)
        #expect(one?.title == "Writing 2")
        #expect(try await library.devotional(
            moduleID: LampPersonalModule.writing.id, id: "writing-9"
        ) == nil)
    }

    @Test func readsOneEntryOfAnInstalledCollection() async throws {
        let (library, root) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = try LampPersonalWritingFile.archive(
            (1...4).map(writing), moduleID: "a-collection", name: "A Collection"
        )
        let file = root.appendingPathComponent("a-collection.lamp")
        try archive.write(to: file)
        _ = try await library.install(from: file)

        let one = try await library.devotional(moduleID: "a-collection", id: "writing-3")
        let fromTheWholeList = try await library.devotionals(moduleIDs: ["a-collection"])
            .first { $0.id == "writing-3" }

        #expect(one != nil)
        #expect(one == fromTheWholeList)
        #expect(try await library.devotional(moduleID: "a-collection", id: "writing-9") == nil)
        // A module that is not installed, and one that is not a collection of
        // writings, are both simply nothing here rather than an error.
        #expect(try await library.devotional(moduleID: "not-installed", id: "writing-3") == nil)
    }

    private func install(_ index: Int, as moduleID: String, in library: LampLibrary, _ root: URL) async throws {
        let file = root.appendingPathComponent(moduleID + ".lamp")
        try LampPersonalWritingFile.archive([writing(index)], moduleID: moduleID, name: moduleID).write(to: file)
        _ = try await library.install(from: file)
    }

    /// Not this device's own of the same ID, nor one in a file that lingers
    /// once its module can be edited.
    @Test func findsAWritingOnlyWhereItCanOnlyBeRead() async throws {
        let (library, root) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await library.savePersonalDevotional(writing(1))
        #expect(try await library.installedWriting(id: "writing-1") == nil)
        try await install(2, as: "study", in: library, root)
        #expect(try await library.installedWriting(id: "writing-2")?.moduleID == "study")
        let adopted = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
            throw CocoaError(.fileWriteUnknown)
        }) { try await library.makeInstalledModulesEditable() }
        try #require(adopted.map(\.verdict) == [.adoptedInstallPending])
        try #require(try await library.installedModules().contains { $0.id == "study" })
        #expect(try await library.installedWriting(id: "writing-2") == nil)

        try await install(1, as: "daily", in: library, root)
        #expect(try await library.installedWriting(id: "writing-1")?.moduleID == "daily")
        #expect(try await library.installedWriting(id: "WRITING-1") == nil)

        // One that would be taken for the personal collection.
        for id in ["writing", "Writing"] {
            try await install(3, as: id, in: library, root)
            try #require(try await library.installedModules().contains { $0.id == id })
            #expect(try await library.installedWriting(id: "writing-3") == nil)
            try await library.remove(moduleID: id)
        }
    }

    /// An imported file can say how its IDs compare. Another writing's is no
    /// answer, even where it comes first.
    @Test func findsAnInstalledWritingByItsExactIDWhateverTheFileSays() async throws {
        let (library, root) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try await install(1, as: "study", in: library, root)
        let files = try FileManager.default.contentsOfDirectory(
            at: await library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        )
        let file = try #require(files.first { $0.pathExtension == "sqlite" })
        try await DatabaseQueue(path: file.path).write { db in
            let columns = try db.columns(in: "devotional_entries").map(\.name)
            let listed = columns.joined(separator: ", ")
            try db.execute(sql: """
                CREATE TABLE loose (\(columns.map { $0 == "id" ? "id TEXT COLLATE NOCASE" : $0 }.joined(separator: ", ")));
                INSERT INTO loose SELECT \(listed) FROM devotional_entries;
                INSERT INTO loose SELECT \(listed) FROM devotional_entries;
                UPDATE loose SET id = 'WRITING-1' WHERE rowid = 1;
                DROP TABLE devotional_entries;
                ALTER TABLE loose RENAME TO devotional_entries;
                """)
        }
        for id in ["writing-1", "WRITING-1"] {
            #expect(try await library.installedWriting(id: id)?.id == id)
        }
        #expect(try await library.installedWriting(id: "Writing-1") == nil)
    }

    #if canImport(Darwin) // Foundation elsewhere lets no one override the listing.
    @Test func looksForAnInstalledWritingInOneListAndStopsWhenCancelled() async throws {
        final class Listings: FileManager, @unchecked Sendable {
            var count = 0, cancels = false
            override func contentsOfDirectory(
                at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: DirectoryEnumerationOptions = []
            ) throws -> [URL] {
                if url.lastPathComponent == "Databases" {
                    count += 1
                    if cancels { withUnsafeCurrentTask { $0?.cancel() } }
                }
                return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
            }
        }
        let (plain, root) = try fixture(), files = Listings()
        defer { try? FileManager.default.removeItem(at: root) }
        for (index, module) in ["a", "b", "c"].enumerated() { try await install(index + 1, as: module, in: plain, root) }
        let library = LampLibrary(rootURL: await plain.rootURL, fileManager: files)
        _ = try await library.installedModules()
        let one = files.count
        try #require(one > 0)
        #expect(try await library.installedWriting(id: "gone") == nil)
        #expect(files.count == 2 * one)

        files.cancels = true
        await #expect(throws: CancellationError.self) {
            try await Task { try await library.installedWriting(id: "writing-1") }.value
        }
    }
    #endif
}
