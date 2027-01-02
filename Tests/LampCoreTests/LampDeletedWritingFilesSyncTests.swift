import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What sync does with the workspace of a writing that was deleted on one of
/// two Macs. Lamp moves such a folder to the Trash and leaves the server's
/// copies. Nothing in it puts those under tombstones, so these tests stand in
/// for the Mac that would.
@MainActor
struct LampDeletedWritingFilesSyncTests {
    typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore

    /// Later than any file or source here is dated.
    nonisolated static let start = LampPinnedClock.secondsAfterAnyRealDate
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
            #expect(client.lastResult?.needsAnotherPass == false, sourceLocation: sourceLocation)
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

    /// The removals this Mac has still to tell its server.
    func removalsWaiting(_ client: Client) async throws -> Set<String> {
        Set(try await client.library.removalsWaiting(at: client.source).keys)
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

    /// The list that names the removal didn't reach the server, so the
    /// removal waits and goes with it.
    @Test func aRemovalWhoseListWasRefusedSettles() async throws {
        let store = ListRefusingStore()
        try await returnedWriting(store: store) { kept, other in
            try await at(day * 2) {
                try await remove("Maps.txt", on: other)
                store.refuseLists(true)
                _ = try? await other.pass(syncsWorkspaceFiles: true)
                store.refuseLists(false)
                #expect(try manifest(store).entry(at: member("Context/Maps.txt"))?.isMember == true)
                for client in [kept, other, kept, other, kept, other] { try await pass(client) }
                for client in [kept, other] { #expect(sources(client) == ["Notes.txt"]) }
                #expect(try !members(store).contains("Context/Maps.txt"))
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

    // MARK: - A deleted writing's folder

    func talk(_ text: String, on client: Client, id: String = "w") throws {
        try LampAgentChatTranscriptStore.save(LampAgentChatTranscript(
            conversationID: UUID(), startedAt: Date(timeIntervalSince1970: 1_000), sessionID: "here",
            messages: [.init(role: .user, text: text, date: Date(timeIntervalSince1970: 1_001))]
        ), providerID: "claude", in: workspace(client, id))
    }

    /// Everything in the folder but Lamp's own record of it.
    func contents(_ client: Client, _ id: String = "w") -> [String: Data] {
        let folder = workspace(client, id)
        var found: [String: Data] = [:]
        for name in (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [] where !name.hasSuffix("sync-files.json") {
            found[name] = FileManager.default.contents(atPath: folder.appendingPathComponent(name).path)
        }
        return found
    }

    /// Two Macs that agree on a writing with two sources and a chat, which
    /// the first has now deleted. The second has more it never sent.
    func deletedWriting(
        store: MemoryStore = MemoryStore(), _ work: (_ deleter: Client, _ other: Client) async throws -> Void
    ) async throws {
        try await twoMacs(store: store) { deleter, other in
            try await at(20) {
                try talk("What is dawn?", on: deleter)
                for client in [deleter, other, deleter] { try await pass(client) }
                #expect(try members(store).contains("Conversations/native-chat-claude.json"))
            }
            try await at(day) {
                try await deleter.library.deletePersonalDevotional(id: "w")
                try await pass(deleter)
                try await attach("Unsent.txt", on: other)
                try talk("Is it morning?", on: other)
            }
            try await work(deleter, other)
        }
    }

    /// The other Mac clears up first. Nothing here goes, and nothing here
    /// goes out again.
    @Test func aDeletedWritingsFolderIsLeftAlone() async throws {
        try await deletedWriting { deleter, other in
            try await at(day + 10) {
                let before = contents(other), counted = try members(other.store)
                for _ in 1...2 { try await pass(other) }
                #expect(try await words(other) == nil)
                #expect(contents(other) == before)
                #expect(try members(other.store) == counted)
                try await clearUp(["Context/Notes.txt", "Context/Maps.txt"], at: day + 10, on: deleter)
                try await pass(deleter)
                #expect(try members(other.store).isDisjoint(with: ["Context/Notes.txt", "Context/Maps.txt"]))
                for _ in 1...2 {
                    try await pass(other)
                    #expect(contents(other) == before)
                    #expect(try ours(other) == [])
                }
                // Trashed there, nothing comes back down either.
                try await pass(deleter)
                #expect(contents(deleter) == [:])
                try await idle(deleter, other)
            }
        }
    }

    /// A Mac that joins later has no folder and is given none.
    @Test func aDeletedWritingsFilesAreNotFetched() async throws {
        try await deletedWriting { deleter, _ in
            try await at(day + 10) {
                let output = member("Context/node_modules/a.js")
                let revision = try await deleter.store.write(Data("a".utf8), to: output, condition: .ifAbsent)
                _ = try await LampSyncSettingsStore.update(in: deleter.store) {
                    $0.manifest = try $0.manifest.recordingWrite(output, revision: revision, replacing: nil, at: 1)
                }
                let new = try Client(sharing: deleter.store)
                defer { new.remove() }
                deleter.store.forgetAsked()
                for _ in 1...2 { try await pass(new) }
                #expect(deleter.store.asked.filter { $0.hasPrefix(member("")) } == [])
                #expect(!FileManager.default.fileExists(atPath: workspace(new).path))
                #expect(try members(deleter.store).isSuperset(of: ["Context/Notes.txt", "Context/node_modules/a.js"]))
                #expect(try LampSyncRemovedModules.read(fromLibraryAt: new.library.rootURL).removedAt == [:])
                // What is there is still told.
                let folder = try #require(new.lastResult?.workspaceInventory?.folders.first)
                #expect(folder.kind == .leftover && !folder.isHere && folder.serverOnly.count == 2)
                try await idle(new)
            }
        }
    }

    /// The folder has gone from here, and nobody can say what is in use. The
    /// writing could be, but that is no reason to fetch the folder again.
    @Test func aFolderThatWentIsNotFetchedWhileUseIsUnknown() async throws {
        try await deletedWriting { deleter, _ in
            try await at(day + 10) {
                try FileManager.default.removeItem(at: workspace(deleter))
                let counted = try members(deleter.store)
                for _ in 1...2 {
                    try await pass(deleter, open: nil)
                    #expect(try ours(deleter) == [])
                    #expect(!FileManager.default.fileExists(atPath: workspace(deleter).path))
                    #expect(try members(deleter.store) == counted)
                }
            }
        }
    }

    /// A server first met after the deletion is not to hear of it, and is
    /// not sent what the writing left here either.
    @Test func aLeftoverFolderIsNotSentToAServerMetLater() async throws {
        try await deletedWriting { deleter, _ in
            let second = MemoryStore()
            try await at(day + 10) {
                for _ in 1...2 { try await pass(deleter, second: second) }
                #expect(sources(deleter) == ["Notes.txt", "Maps.txt"])
                #expect(second.paths.filter { $0.hasPrefix(member("")) } == [])
                try await pass(deleter)
                #expect(sources(deleter) == ["Notes.txt", "Maps.txt"])
            }
        }
    }

    /// Someone still has it open, and has no row to say it is kept.
    @Test func anOpenWritingsSourcesOutliveATombstone() async throws {
        try await deletedWriting { deleter, other in
            try await at(day + 10) {
                try await pass(other, open: ["w"])
                // In use, its folder syncs as ever.
                #expect(try members(other.store).contains("Context/Unsent.txt"))
                try await clearUp(["Context/Notes.txt", "Context/Maps.txt"], at: day + 10, on: deleter)
                try await pass(deleter)
                for open in [["w"], nil, []] as [Set<String>?] {
                    try await pass(other, open: open)
                    #expect(sources(other) == ["Notes.txt", "Maps.txt", "Unsent.txt"])
                    #expect(try members(other.store).isDisjoint(with: ["Context/Notes.txt", "Context/Maps.txt"]))
                }
            }
            // One attached again since is this Mac's own.
            try await at(day + 20) {
                try await remove("Maps.txt", on: other)
                try await attach("Maps.txt", on: other)
                for _ in 1...2 { try await pass(other, open: ["w"]) }
                #expect(sources(other) == ["Notes.txt", "Maps.txt", "Unsent.txt"])
                #expect(try members(other.store).contains("Context/Maps.txt"))
                #expect(try !members(other.store).contains("Context/Notes.txt"))
            }
        }
    }

    /// A deletion the server refused is tried again by whoever syncs next,
    /// but another copy put at the path is no one's to fetch.
    @Test func aRefusedDeletionInADeletedWritingsFolderIsTriedAgain() async throws {
        let store = MemoryStore()
        try await deletedWriting(store: store) { deleter, _ in
            try await at(day + 10) {
                try await clearUp(["Context/Notes.txt", "Context/Maps.txt"], at: day + 10, on: deleter, reaps: false)
                let notes = member("Context/Notes.txt"), maps = member("Context/Maps.txt")
                #expect(try manifest(store).entry(at: notes)?.isMember == false)
                #expect(store.body(at: notes) != nil && store.body(at: maps) != nil)
                _ = try await store.write(Data("Another's".utf8), to: maps, condition: .unconditional)

                let new = try Client(sharing: store)
                defer { new.remove() }
                try await pass(new)
                #expect(store.body(at: notes) == nil)
                #expect(store.body(at: maps) == Data("Another's".utf8))
                #expect(!FileManager.default.fileExists(atPath: workspace(new).path))
                try await idle(new)
            }
        }
    }

    /// Lamp won't change servers while a source is only on this one, so a
    /// person who asks for them all has to get this one too.
    @Test func aSourceAskedBackComesDownThoughItsWritingIsDeleted() async throws {
        try await deletedWriting { deleter, _ in
            try await at(day + 10) {
                let place = workspace(deleter), root = deleter.library.rootURL
                try await Task { @LampWritingWorkspaceFiles in
                    var ledger = LampWorkspaceFileLedger.load(in: place)
                    _ = ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey("Maps.txt"))
                    try ledger.save(in: place)
                    try FileManager.default.removeItem(at: place.appendingPathComponent("context/Maps.txt"))
                }.value
                for _ in 1...2 { try await pass(deleter) }
                #expect(sources(deleter) == ["Notes.txt"])

                #expect(await LampWorkspaceSources.askForEverySourceOnTheServer(inLibraryAt: root) == 1)
                try await pass(deleter)
                #expect(sources(deleter) == ["Notes.txt", "Maps.txt"])
                #expect(await LampWorkspaceSources.sourcesOnlyOnTheServer(inLibraryAt: root).isConfirmedEmpty)
                try await idle(deleter)
            }
        }
    }

    /// A person removes a source and then deletes the writing before the next
    /// pass. The removal reaches the server, or Lamp wouldn't let them change
    /// servers while the folder is here. The other Mac's copy stays.
    @Test func aSourceRemovedByHandGoesThoughItsWritingIsDeleted() async throws {
        let store = MemoryStore()
        try await twoMacs(store: store) { deleter, other in
            try await at(day) {
                try await remove("Maps.txt", on: deleter)
                try await deleter.library.deletePersonalDevotional(id: "w")
                #expect(try await removalsWaiting(deleter) == [member("Context/Maps.txt")])
                try await pass(deleter)
                #expect(try await removalsWaiting(deleter) == [])
                #expect(try manifest(store).entry(at: member("Context/Maps.txt"))?.isMember == false)
                #expect(store.body(at: member("Context/Maps.txt")) == nil)
                #expect(try members(store).contains("Context/Notes.txt"))
                #expect(sources(deleter) == ["Notes.txt"])
                for _ in 1...2 { try await pass(other) }
                #expect(try await words(other) == nil)
                #expect(sources(other) == ["Notes.txt", "Maps.txt"])
                try await idle(deleter, other, deleter)
            }
            // One already in such a folder, too. Only this Mac's own removal
            // goes: what the other one took off the server stays here.
            try await at(day + 10) {
                try await remove("Notes.txt", on: other)
                try await pass(other)
                #expect(try await removalsWaiting(other) == [])
                #expect(try members(store).isDisjoint(with: ["Context/Notes.txt", "Context/Maps.txt"]))
                for _ in 1...2 { try await pass(deleter) }
                #expect(sources(deleter) == ["Notes.txt"])
                #expect(sources(other) == ["Maps.txt"])
                try await idle(deleter, other, deleter)
            }
        }
    }

    /// Another copy put at the path since is somebody else's. The removal has
    /// nothing left to do, and nothing comes down.
    @Test(arguments: [false, true])
    func aRemovalInADeletedWritingsFolderFetchesNoOtherCopy(underATombstone: Bool) async throws {
        let store = MemoryStore(), maps = member("Context/Maps.txt"), others = Data("Another's".utf8)
        try await twoMacs(store: store) { deleter, _ in
            try await at(day) {
                try await remove("Maps.txt", on: deleter)
                try await deleter.library.deletePersonalDevotional(id: "w")
            }
            try await at(day + 10) {
                if underATombstone { try await tombstone(["Context/Maps.txt"], at: day + 10, in: store) }
                let revision = try await store.write(others, to: maps, condition: .unconditional)
                if !underATombstone {
                    _ = try await LampSyncSettingsStore.update(in: store) {
                        $0.manifest = try $0.manifest.recordingWrite(
                            maps, revision: revision, replacing: nil, at: Int64(Self.start + day + 10) * 1_000)
                    }
                }
                let entry = try #require(try manifest(store).entry(at: maps))
                for _ in 1...2 {
                    try await pass(deleter)
                    #expect(sources(deleter) == ["Notes.txt"])
                    #expect(store.body(at: maps) == others)
                    let now = try manifest(store).entry(at: maps)
                    #expect(now?.isMember == !underATombstone && now?.revision == entry.revision)
                }
                #expect(try await removalsWaiting(deleter) == [])
                try await idle(deleter)
            }
        }
    }

    /// A backup from before the deletion leaves it standing, and the folder
    /// alone. One with words saved since brings the writing back, and its
    /// folder syncs again.
    @Test func aRestoredBackupLetsTheFolderSyncOnlyWithTheWriting() async throws {
        try await twoMacs { deleter, other in
            let before = other.root.appendingPathComponent("before"), since = other.root.appendingPathComponent("since")
            _ = try await other.library.exportPortableBackup(to: before)
            try await at(day) {
                try await deleter.library.deletePersonalDevotional(id: "w")
                try await pass(deleter)
                try await attach("Unsent.txt", on: other)
                try await pass(other)
                try #require(try await words(other) == nil)
            }
            try await at(day + 10) {
                let counted = try members(other.store), folder = contents(other)
                try await other.library.restorePortableBackup(from: before)
                for _ in 1...2 { try await pass(other) }
                #expect(try await words(other) == nil)
                #expect(try members(other.store) == counted && !counted.contains("Context/Unsent.txt"))
                #expect(contents(other) == folder)
                try await idle(other)
            }
            try await at(day + 20) {
                let away = LampLibrary(rootURL: other.root.appendingPathComponent("Away"))
                try await away.savePersonalDevotional(LampDevotional(
                    id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "", title: "w", content: "Back",
                    created: Date(timeIntervalSince1970: TimeInterval(Self.start)),
                    lastModified: Date(timeIntervalSince1970: TimeInterval(Self.start + day + 20))
                ), preserveLastModified: true)
                _ = try await away.exportPortableBackup(to: since)
                try await other.library.restorePortableBackup(from: since)
                for client in [other, other, deleter, deleter, other, deleter, other] { try await pass(client) }
                #expect(try members(other.store).contains("Context/Unsent.txt"))
                for client in [deleter, other] {
                    #expect(try await words(client) == "Back")
                    #expect(sources(client) == ["Notes.txt", "Maps.txt", "Unsent.txt"])
                }
                try await idle(deleter, other)
            }
        }
    }

    /// A backup holds no writing's workspace, so none of this folder either.
    /// It says the writing was deleted.
    @Test func aBackupHoldsNothingOfADeletedWritingsFolder() async throws {
        try await deletedWriting { _, other in
            try await at(day + 10) {
                try await pass(other)
                try await save("Another", id: "x", at: day + 10, on: other)
                let backup = other.root.appendingPathComponent("backup")
                #expect(try await other.library.exportPortableBackup(to: backup).devotionalDocumentCount == 1)
                let files = try FileManager.default.subpathsOfDirectory(atPath: backup.path)
                #expect(!files.contains { $0.contains(LampWritingWorkspaceLayout.directoryName(for: "w")) })
                #expect(!files.contains { $0.contains("Workspaces") || $0.hasSuffix(".txt") })

                let restored = LampLibrary(rootURL: other.root.appendingPathComponent("Restored"))
                try await restored.restorePortableBackup(from: backup)
                let writing = LampPersonalModule.writing.id
                #expect(try await restored.storedWriting(moduleID: writing, id: "x")?.content == "Another")
                #expect(try await restored.storedWriting(moduleID: writing, id: "w") == nil)
                #expect(try await restored.personalDeletionLedger().entry(.devotional, "w")?.deletedAt != nil)
                #expect(!FileManager.default.fileExists(atPath: LampWritingWorkspace.url(
                    libraryRootURL: restored.rootURL, writingID: "w").path))
            }
        }
    }

    /// Deleted and saved again the same day, it syncs from the next pass on,
    /// with what was added while it was gone.
    @Test func aWritingThatReturnsSyncsItsFolderAgain() async throws {
        try await deletedWriting { deleter, other in
            try await at(day + 10) { try await pass(other) }
            try await at(day + 20) {
                try await remove("Maps.txt", on: other)
                try await pass(other)
                try await save("Back", at: day + 20, on: deleter)
                for client in [deleter, other, other, deleter] { try await pass(client) }
                #expect(try members(other.store).isSuperset(of: ["Context/Notes.txt", "Context/Unsent.txt"]))
                // One removed meanwhile can come back once, and then it can
                // be removed for good.
                for client in [deleter, other, deleter, other] { try await pass(client) }
                #expect(sources(deleter) == sources(other))
                #expect(sources(other) == ["Notes.txt", "Maps.txt", "Unsent.txt"])
                try await idle(deleter, other, deleter)
            }
            try await at(day * 2) {
                try await remove("Maps.txt", on: other)
                for client in [other, deleter, other, deleter, other] { try await pass(client) }
                for client in [deleter, other] { #expect(sources(client) == ["Notes.txt", "Unsent.txt"]) }
                #expect(try !members(other.store).contains("Context/Maps.txt"))
                try await idle(deleter, other, deleter)
            }
        }
    }

    // MARK: - A writing with no row that nobody deleted

    /// Files can come before the row they belong to. They stay and sync, and
    /// a tombstone made meanwhile takes none of them.
    @Test func aNewWritingsFilesMayComeBeforeItsRow() async throws {
        let store = MemoryStore()
        try await twoMacs(store: store) { first, other in
            try await at(20) {
                try await save("New", id: "n", at: 20, on: first)
                try await attach("Early.txt", to: "n", on: first)
                try await attach("Extra.txt", to: "n", on: first)
                for _ in 1...2 { try await pass(first) }
                // The file that holds the row can't be read this time.
                store.beforeRead("Writing/writing.lamp") { throw URLError(.networkConnectionLost) }
                _ = try? await other.pass(syncsWorkspaceFiles: true)
            }
            try await at(30) {
                #expect(try await words(other, "n") == nil)
                #expect(sources(other, "n") == ["Early.txt", "Extra.txt"])
                for client in [other, first, other, first, other] { try await pass(client) }
                #expect(try await words(other, "n") == "New")
                #expect(sources(other, "n") == ["Early.txt", "Extra.txt"])
                try await idle(first, other)
            }
        }
    }

    @Test func aTombstoneTakesNothingWhereThereIsNoRow() async throws {
        try await twoMacs { first, other in
            try await at(20) {
                // A folder of an ID that is neither here nor deleted.
                try await attach("Early.txt", to: "n", on: first)
                try await attach("Extra.txt", to: "n", on: first)
                for client in [first, other, other] { try await pass(client) }
                #expect(sources(other, "n") == ["Early.txt", "Extra.txt"])
            }
            try await at(day) {
                try await clearUp(["Context/Early.txt"], of: "n", at: day, on: first)
                for client in [first, other, other] { try await pass(client) }
                #expect(sources(other, "n") == ["Early.txt", "Extra.txt"])
                #expect(try members(first.store, of: "n").contains("Context/Extra.txt"))
                #expect(try !members(first.store, of: "n").contains("Context/Early.txt"))
                try await idle(other, first, other)
            }
        }
    }

    // MARK: - Lamp's own files beside a writing

    static let chat = "Conversations/native-chat-claude.json", list = "DeletedFiles.json", skills = "EnabledSkills.json"

    func chatWords(_ client: Client, _ id: String = "w") -> [String] {
        LampAgentChatTranscriptStore.load(providerID: "claude", in: workspace(client, id)).messages.map(\.text)
    }

    /// Both Macs hold a chat, a version and the rest in a folder that nothing
    /// has a row or a deletion for, and the first clears up. Its deletions
    /// take the server's copies and never the other Mac's.
    @Test func aDeletedChatGoesFromTheServerAlone() async throws {
        try await twoMacs { first, other in
            try await at(20) {
                try await attach("Early.txt", to: "n", on: first)
                try talk("What is dawn?", on: first, id: "n")
                let place = workspace(first, "n")
                try await Task { @LampWritingWorkspaceFiles in
                    try LampDevotionalAgentRevisionStore.record(
                        kind: .agentEdit, turnID: UUID(), before: "One", after: "Two", in: place,
                        createdAt: Date(timeIntervalSince1970: 2_000))
                }.value
                for client in [first, other, first, other] { try await pass(client) }
            }
            let records = try members(first.store, of: "n").filter { !$0.hasPrefix("Context/") }
            #expect(records.contains(Self.chat) && records.contains { $0.hasPrefix("Revisions/") })
            try await at(day) {
                let before = contents(other, "n")
                try FileManager.default.removeItem(at: workspace(first, "n"))
                try LampSyncRemovedModules.update(inLibraryAt: first.library.rootURL) { queue in
                    for name in records { queue.record(member(name, of: "n"), at: Int64(Self.start + day) * 1_000) }
                }
                try await pass(first)
                #expect(try members(first.store, of: "n") == ["Context/Early.txt"])
                for name in records { #expect(first.store.body(at: member(name, of: "n")) == nil) }
                for _ in 1...2 {
                    try await pass(other)
                    #expect(contents(other, "n") == before)
                    #expect(other.lastOutcome?.deletedLocally == [])
                    #expect(other.lastOutcome?.deletionsNotCarriedOut == [])
                    #expect(try members(first.store, of: "n") == ["Context/Early.txt"])
                }
                try await idle(other)
            }
        }
    }

    /// With the writing here, or someone using it, they go to the server
    /// again, whoever deleted the server's.
    @Test(arguments: [true, false]) func aHeldWritingsChatGoesOutAgain(_ onceDeleted: Bool) async throws {
        try await twoMacs { first, other in
            try await at(20) {
                try talk("What is dawn?", on: first)
                for client in [first, other, first] { try await pass(client) }
            }
            if onceDeleted {
                try await at(30) {
                    try await first.library.deletePersonalDevotional(id: "w")
                    try await pass(first)
                    try await save("Back", at: 40, on: first)
                    for client in [first, other, first, other] { try await pass(client) }
                }
            }
            try await at(day) {
                // Past this Mac's clock, as a faster one would date it.
                try await tombstone([Self.chat, Self.skills], at: day * 2, in: first.store)
                try await pass(other)
                #expect(try members(first.store).isSuperset(of: [Self.chat, Self.skills]))
                for client in [first, other] { try await pass(client) }
                for client in [first, other] { #expect(chatWords(client) == ["What is dawn?"]) }
                try await idle(first, other)
            }
        }
    }

    @Test func anOpenWritingsChatGoesOutAgain() async throws {
        try await deletedWriting { _, other in
            try await at(day + 10) {
                try await tombstone([Self.chat], at: day + 10, in: other.store)
                for open in [[], nil] as [Set<String>?] {
                    try await pass(other, open: open)
                    #expect(try !members(other.store).contains(Self.chat))
                }
                try await pass(other, open: ["w"])
                #expect(try members(other.store).contains(Self.chat))
            }
        }
    }

    /// The server's copy can outlast its deletion, with words in it that this
    /// Mac never had. They are taken in before its own go out.
    @Test func aChatSentAgainKeepsWhatTheServerHad() async throws {
        try await twoMacs { first, other in
            @MainActor func say(_ text: String, at second: TimeInterval) throws {
                var chat = LampAgentChatTranscriptStore.load(providerID: "claude", in: workspace(first))
                chat.messages.append(.init(role: .user, text: text, date: Date(timeIntervalSince1970: second)))
                try LampAgentChatTranscriptStore.save(chat, providerID: "claude", in: workspace(first))
            }
            try await at(20) {
                try say("One", at: 1_001)
                for client in [first, other, first] { try await pass(client) }
                try say("Two", at: 1_002)
                try await pass(first)
                try await tombstone([Self.chat], at: 21, in: first.store, reaps: false)
            }
            try await at(30) {
                for _ in 1...3 { try await pass(other) }
                #expect(chatWords(other) == ["One", "Two"])
                #expect(try members(first.store).contains(Self.chat))
                for client in [first, other] { try await pass(client) }
                for client in [first, other] { #expect(chatWords(client) == ["One", "Two"]) }
                try await idle(first, other)
            }
        }
    }

    /// One made again before its removal went out is the new one.
    @Test func aChatMadeAgainIsNotRemoved() async throws {
        try await twoMacs { first, _ in
            try await at(20) {
                try talk("What is dawn?", on: first)
                try await pass(first)
                try LampSyncRemovedModules.update(inLibraryAt: first.library.rootURL) {
                    $0.record(member(Self.chat), at: Int64(Self.start + 21) * 1_000)
                }
                for _ in 1...2 {
                    try await pass(first)
                    #expect(try members(first.store).contains(Self.chat))
                }
                try await idle(first)
            }
        }
    }

    /// A build that never deletes a chat sends its own again. A Mac where the
    /// writing's folder is frozen takes no notice.
    @Test func aChatAnOlderBuildSendsAgainIsNotFetched() async throws {
        try await deletedWriting { deleter, _ in
            try await at(day + 10) {
                let names = try members(deleter.store).filter { !$0.hasPrefix("Context/") }
                #expect(names.contains(Self.chat))
                let bodies = names.map { ($0, deleter.store.body(at: member($0))) }
                try await clearUp(Array(names), at: day + 10, on: deleter)
                try await pass(deleter)
                #expect(try members(deleter.store).isDisjoint(with: names))
                for (name, body) in bodies {
                    let path = member(name)
                    let revision = try await deleter.store.write(#require(body), to: path, condition: .ifAbsent)
                    _ = try await LampSyncSettingsStore.update(in: deleter.store) {
                        $0.manifest = try $0.manifest.recordingWrite(
                            path, revision: revision, replacing: nil, at: Int64(Self.start + day + 11) * 1_000)
                    }
                }
                for _ in 1...2 { try await pass(deleter) }
                #expect(!FileManager.default.fileExists(atPath: workspace(deleter).path))
                #expect(try members(deleter.store).isSuperset(of: names))
                try await idle(deleter)
            }
        }
    }
}
