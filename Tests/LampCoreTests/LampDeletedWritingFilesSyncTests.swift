import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What sync does with the workspace of a writing that was deleted on one of
/// two Macs. Nothing in Lamp puts such a folder's files under tombstones yet,
/// so these tests stand in for the Mac that would.
@MainActor
struct LampDeletedWritingFilesSyncTests {
    typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore

    /// Later than any file or source here is dated.
    nonisolated static let start = 1_900_000_000
    nonisolated static let badLink = "Words ![Sun](lamp-media://other/sun.png) after"
    let day = 100_000

    func at<T>(_ second: Int, _ work: () async throws -> T) async throws -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(Int64(Self.start + second) * 1_000, operation: work)
    }

    func save(_ text: String, id: String = "w", at second: Int, on client: Client) async throws {
        try await client.library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: LampPersonalModule.writing.id, moduleName: "", title: id, content: text,
            created: Date(timeIntervalSince1970: TimeInterval(Self.start)),
            lastModified: Date(timeIntervalSince1970: TimeInterval(Self.start + second))
        ), preserveLastModified: true)
    }

    func words(_ client: Client, _ id: String = "w") async throws -> String? {
        try await client.library.storedWriting(moduleID: LampPersonalModule.writing.id, id: id)?.content
    }

    func workspace(_ client: Client, _ id: String = "w") -> URL {
        LampWritingWorkspace.url(libraryRootURL: client.library.rootURL, writingID: id)
    }

    nonisolated func member(_ rest: String, of id: String = "w") -> String {
        "\(LampSyncFolderLayout.writingWorkspacesDirectory)/\(LampWritingWorkspaceLayout.directoryName(for: id))/\(rest)"
    }

    func attach(_ name: String, _ text: String? = nil, to id: String = "w", on client: Client) async throws {
        try await LampRescuedWorkspaceTests.attach(
            text ?? "The words of \(name)", as: name, to: workspace(client, id),
            library: client.library.rootURL, scratch: client.root.appendingPathComponent("scratch"))
    }

    func sources(_ client: Client, _ id: String = "w") -> Set<String> {
        let context = workspace(client, id).appendingPathComponent("context")
        return Set(((try? FileManager.default.contentsOfDirectory(atPath: context.path)) ?? []).filter { !$0.hasPrefix(".") })
    }

    func manifest(_ store: MemoryStore) throws -> LampSyncLibraryManifest {
        try LampSyncSettingsBundle.decode(#require(store.body(at: LampSyncSettingsStore.path))).manifest
    }

    /// The writing's files the server counts, by their place in its folder.
    func members(_ store: MemoryStore, of id: String = "w") throws -> Set<String> {
        let prefix = member("", of: id)
        return Set(try manifest(store).members.map(\.path).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    /// Every path a pass did something about.
    func touched(_ client: Client) throws -> Set<String> {
        let outcome = try #require(client.lastOutcome)
        return Set(outcome.installed + outcome.reconciled + outcome.uploaded + outcome.deletedLocally + outcome.tombstoned
            + outcome.reaped + outcome.deferred + outcome.fetchedAgain + outcome.changedDuringPass)
    }

    func ours(_ client: Client, _ id: String = "w") throws -> Set<String> {
        let prefix = member("", of: id)
        return Set(try touched(client).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    func pass(
        _ client: Client, open: Set<String>? = [], second: MemoryStore? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        _ = try await client.pass(syncsWorkspaceFiles: true, secondStore: second, openWritings: { open })
        #expect(client.lastOutcome?.failures == [], sourceLocation: sourceLocation)
    }

    /// Nothing moves, on the server or here, and nothing is written down
    /// that would start another pass.
    func idle(_ clients: Client..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for client in clients {
            let mark = try await mark(client)
            try await pass(client, sourceLocation: sourceLocation)
            let moved = try touched(client)
            #expect(moved == [], sourceLocation: sourceLocation)
            #expect(try await self.mark(client) == mark, sourceLocation: sourceLocation)
        }
    }

    func mark(_ client: Client) async throws -> Int64? {
        let db = try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path)
        return try await db.read { try LampLocalChanges.mark($0) }
    }

    /// Takes the writing's files off the server as a Mac clearing up after
    /// the writing will: tombstones for them, with no word of it in the
    /// folder's list of removed sources, and its own folder gone. The files
    /// stay on the server where it `reaps` none.
    func clearUp(
        _ rests: [String], of id: String = "w", at second: Int, on client: Client, reaps: Bool = true
    ) async throws {
        try? FileManager.default.removeItem(at: workspace(client, id))
        try await tombstone(rests, of: id, at: second, in: client.store, reaps: reaps)
    }

    func tombstone(
        _ rests: [String], of id: String = "w", at second: Int, in store: MemoryStore, reaps: Bool = true
    ) async throws {
        let paths = rests.map { member($0, of: id) }
        _ = try await LampSyncSettingsStore.update(in: store) { bundle in
            for path in paths {
                bundle.manifest = try bundle.manifest.removing(
                    path, at: Int64(Self.start + second) * 1_000, revision: bundle.manifest.entry(at: path)?.revision)
            }
        }
        for path in paths where reaps { try await store.delete(path: path, condition: .unconditional) }
    }

    /// A person removes a source in the app.
    func remove(_ name: String, of id: String = "w", on client: Client) async throws {
        let place = workspace(client, id), root = client.library.rootURL
        try await Task { @LampWritingWorkspaceFiles in
            try LampWorkspaceContextFileStore.removeContextItem(
                at: place.appendingPathComponent("context").appendingPathComponent(name), from: place, libraryRootURL: root)
        }.value
    }

    /// A server that takes no list of removed files while told not to.
    final class ListRefusingStore: MemoryStore, @unchecked Sendable {
        private let refusal = NSLock()
        nonisolated(unsafe) private var isRefusing = false
        func refuseLists(_ refuse: Bool) { refusal.withLock { isRefusing = refuse } }

        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path.hasSuffix(LampWorkspaceFileLedger.portableFilename), refusal.withLock({ isRefusing }) {
                throw URLError(.networkConnectionLost)
            }
            return try await super.write(data, to: path, condition: condition)
        }
    }

    /// Two Macs on one server that agree on a writing with two sources.
    func twoMacs(
        store: MemoryStore = MemoryStore(), _ work: (_ kept: Client, _ other: Client) async throws -> Void
    ) async throws {
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await at(10) {
            try await save("First", at: 10, on: a)
            for client in [a, b, a] { try await pass(client) }
            // Attached once the folder has been listed, so each has a date.
            try await attach("Notes.txt", on: a)
            try await attach("Maps.txt", on: a)
            for client in [a, b, a] { try await pass(client) }
        }
        #expect(sources(b) == ["Notes.txt", "Maps.txt"])
        #expect(try members(store).isSuperset(of: ["Context/Notes.txt", "Context/Maps.txt"]))
        try await work(a, b)
    }

    /// The writing keeps words on the first Mac that the second never saw
    /// before deleting it, and the second clears up after it.
    func keptWriting(
        store: MemoryStore = MemoryStore(), _ work: (_ kept: Client, _ other: Client) async throws -> Void
    ) async throws {
        try await twoMacs(store: store) { kept, other in
            try await at(20) {
                try await save(Self.badLink, at: 20, on: kept)
                try await pass(kept)
                #expect(kept.lastResult?.heldWritings.map(\.title) == ["w"])
            }
            try await at(day) {
                try await other.library.deletePersonalDevotional(id: "w")
                try await pass(other)
                try await clearUp(["Context/Notes.txt", "Context/Maps.txt"], at: day, on: other)
                try await pass(other)
                #expect(try manifest(kept.store).entry(at: member("Context/Notes.txt"))?.isMember == false)
            }
            try await work(kept, other)
        }
    }

    // MARK: - A writing kept here and deleted elsewhere

    @Test func aKeptWritingLosesNoSourceToADeletionMadeWithoutItsWords() async throws {
        try await keptWriting { kept, _ in
            try await at(day + 10) {
                for _ in 1...2 {
                    try await pass(kept)
                    #expect(kept.lastResult?.heldWritings.map(\.onServer) == [LampWritingPictureFault.ServerCopy.none])
                    #expect(sources(kept) == ["Notes.txt", "Maps.txt"])
                    #expect(try ours(kept) == [])
                }
                try await idle(kept)
            }
        }
    }

    /// Saved again it is an ordinary writing, and its sources go with it.
    @Test func aKeptWritingsSourcesGoOutWithItsNextSave() async throws {
        try await keptWriting { kept, other in
            try await at(day + 10) { try await pass(kept) }
            try await at(day + 20) {
                try await save("Mended", at: day + 20, on: kept)
                for _ in 1...2 { try await pass(kept) }
                #expect(sources(kept) == ["Notes.txt", "Maps.txt"])
                #expect(try members(kept.store).isSuperset(of: ["Context/Notes.txt", "Context/Maps.txt"]))
                for _ in 1...2 { try await pass(other) }
                #expect(try await words(other) == "Mended")
                #expect(sources(other) == ["Notes.txt", "Maps.txt"])
                try await pass(kept)
                try await idle(kept, other, kept)
            }
        }
    }

    /// The writing back on both Macs, its sources with it.
    func returnedWriting(
        store: MemoryStore = MemoryStore(), _ work: (_ kept: Client, _ other: Client) async throws -> Void
    ) async throws {
        try await keptWriting(store: store) { kept, other in
            try await at(day + 20) {
                try await save("Mended", at: day + 20, on: kept)
                for client in [kept, kept, other, other, kept] { try await pass(client) }
                try #require(sources(other) == ["Notes.txt", "Maps.txt"])
            }
            try await work(kept, other)
        }
    }

    /// A source a person removes goes from the other Mac as well, though
    /// this writing was deleted once, and no later pass plans it again.
    @Test func aSourceRemovedByHandGoesFromAWritingThatCameBack() async throws {
        try await returnedWriting { kept, other in
            try await at(day * 2) {
                try await remove("Maps.txt", on: other)
                try await pass(other)
                #expect(try members(kept.store).contains("Context/Maps.txt") == false)
                for _ in 1...2 { try await pass(kept) }
                #expect(sources(kept) == ["Notes.txt"])
                #expect(try members(kept.store).contains("Context/Maps.txt") == false)
                try await pass(other)
                try await idle(kept, other, kept)
                #expect(sources(other) == ["Notes.txt"])
            }
        }
    }

    /// The import takes no file dated after its removal, as one brought from
    /// a Mac with a fast clock is. The tombstone does, since the list names it.
    @Test func aRemovedSourceWithALaterDateGoesToo() async throws {
        try await twoMacs { kept, other in
            try await at(20) {
                try await attach("Late.txt", on: kept)
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: TimeInterval(Self.start + day * 9))],
                    ofItemAtPath: workspace(kept).appendingPathComponent("context/Late.txt").path)
                for client in [kept, other] { try await pass(client) }
                try #require(sources(other).contains("Late.txt"))
            }
            try await at(day) {
                try await other.library.deletePersonalDevotional(id: "w")
                try await save("Back", at: day + 10, on: other)
                for client in [other, kept] { try await pass(client) }
            }
            try await at(day * 2) {
                try await remove("Late.txt", on: other)
                for client in [other, kept] { try await pass(client) }
                #expect(sources(kept).contains("Late.txt"))
                for client in [kept, other] { try await pass(client) }
                for client in [kept, other] { #expect(sources(client) == ["Notes.txt", "Maps.txt"]) }
                try await idle(kept, other, kept)
            }
        }
    }

    /// The removal reached the server, and the list that names it didn't.
    @Test func aRemovalWhoseListWasRefusedSettles() async throws {
        let store = ListRefusingStore()
        try await returnedWriting(store: store) { kept, other in
            try await at(day * 2) {
                try await remove("Maps.txt", on: other)
                store.refuseLists(true)
                _ = try? await other.pass(syncsWorkspaceFiles: true)
                store.refuseLists(false)
                try #require(try manifest(store).entry(at: member("Context/Maps.txt"))?.isMember == false)
                for client in [kept, other, kept, other, kept, other] { try await pass(client) }
                #expect(sources(kept) == sources(other))
                try await idle(kept, other, kept, other)
            }
        }
    }

    /// While the server's list names more than the one here, a source is
    /// neither taken nor sent. The next pass has the list.
    @Test func aSourceWaitsUntilTheListHereIsTheLatest() async throws {
        try await returnedWriting { kept, other in
            try await at(day * 2) {
                // One removed by hand, and one put under a tombstone by a
                // Mac that never had what is kept here.
                try await remove("Maps.txt", on: other)
                try await pass(other)
                try await tombstone(["Context/Notes.txt"], at: day * 2, in: kept.store)
                try #require(try members(kept.store).isDisjoint(with: ["Context/Notes.txt", "Context/Maps.txt"]))

                try await pass(kept)
                #expect(try !ours(kept).contains("Context/Notes.txt"))
                #expect(sources(kept) == ["Notes.txt"])
                try await pass(kept)
                #expect(try members(kept.store).contains("Context/Notes.txt"))
                #expect(try !members(kept.store).contains("Context/Maps.txt"))
                for client in [other, kept] { try await pass(client) }
                #expect(sources(other) == ["Notes.txt"])
                try await idle(kept, other, kept)
            }
        }
    }

    /// A tombstone dated by a clock ahead of these two leaves no date a
    /// person's removal can't get past.
    @Test func aSourceSentAgainCanStillBeRemoved() async throws {
        try await twoMacs { kept, other in
            try await at(20) {
                try await save(Self.badLink, at: 20, on: kept)
                try await pass(kept)
            }
            try await at(day) {
                try await other.library.deletePersonalDevotional(id: "w")
                try await pass(other)
                try await clearUp(["Context/Notes.txt", "Context/Maps.txt"], at: day * 9, on: other)
                try await pass(other)
                try await save("Mended", at: day + 10, on: kept)
                for client in [kept, kept, other, other, kept] { try await pass(client) }
                try #require(sources(other) == ["Notes.txt", "Maps.txt"])
            }
            try await at(day * 2) {
                try await remove("Maps.txt", on: other)
                for client in [other, kept, other, kept, other] { try await pass(client) }
                for client in [kept, other] { #expect(sources(client) == ["Notes.txt"]) }
                #expect(try !members(kept.store).contains("Context/Maps.txt"))
                try await idle(kept, other, kept)
            }
        }
    }

    /// Nothing says a person removed it, so it is kept and not sent.
    @Test func aSourceIsLeftAloneWhileItsListCannotBeRead() async throws {
        try await keptWriting { kept, _ in
            try await at(day + 20) {
                try await save("Mended", at: day + 20, on: kept)
                let ledger = workspace(kept).appendingPathComponent(".lamp/sync-files.json"), whole = try Data(contentsOf: ledger)
                try Data("{".utf8).write(to: ledger)
                for _ in 1...2 {
                    try await pass(kept)
                    #expect(sources(kept) == ["Notes.txt", "Maps.txt"])
                    #expect(try members(kept.store).isDisjoint(with: ["Context/Notes.txt", "Context/Maps.txt"]))
                }
                #expect(try Data(contentsOf: ledger) == Data("{".utf8))
                try whole.write(to: ledger)
                try await pass(kept)
                #expect(try members(kept.store).isSuperset(of: ["Context/Notes.txt", "Context/Maps.txt"]))
            }
        }
    }

    /// With the deletions unread, whether this writing was ever deleted is
    /// not known either.
    @Test func aSourceIsLeftAloneWhileTheDeletionsCannotBeRead() async throws {
        try await twoMacs { kept, other in
            try await at(day) {
                try await tombstone(["Context/Notes.txt"], at: day, in: kept.store)
                _ = try await LampSyncSettingsStore.update(in: kept.store) { $0.personalDeletions = Data([0xff]) }
                _ = try await kept.pass(syncsWorkspaceFiles: true)
                #expect(sources(kept) == ["Notes.txt", "Maps.txt"])
            }
        }
    }

    /// A tombstone alone is still a removal where the writing was never
    /// deleted: an earlier Lamp's list may not say so.
    @Test func aWritingNeverDeletedLosesASourceToItsTombstone() async throws {
        try await twoMacs { kept, other in
            try await at(day) {
                try await tombstone(["Context/Notes.txt"], at: day, in: kept.store)
                for client in [other, kept] { try await pass(client) }
                #expect(sources(kept) == ["Maps.txt"])
                try await idle(kept, other)
            }
        }
    }
}
