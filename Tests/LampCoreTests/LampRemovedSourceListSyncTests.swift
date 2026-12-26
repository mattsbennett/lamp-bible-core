import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What a folder's list of removed files can and can't do in a sync. One list
/// goes to every server its device uses, so it takes a source only where that
/// server deleted it too.
extension LampDeletedWritingFilesSyncTests {
    /// Attaches a file that is itself dated at `second`, as an old download is.
    func attachOld(_ name: String, to id: String, on client: Client, from second: Int) async throws {
        let file = client.root.appendingPathComponent("old-\(UUID().uuidString)/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Another \(name)".utf8).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: TimeInterval(Self.start + second))], ofItemAtPath: file.path)
        let place = workspace(client, id), root = client.library.rootURL
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try await Task { @LampWritingWorkspaceFiles in
            _ = try LampWorkspaceContextFileStore.addContextItem(from: file, to: place, libraryRootURL: root)
        }.value
    }

    func body(_ name: String, of id: String, on client: Client) -> String? {
        try? String(contentsOf: workspace(client, id).appendingPathComponent("context/\(name)"), encoding: .utf8)
    }

    func ledger(_ client: Client, _ id: String) -> LampWorkspaceFileLedger {
        LampWorkspaceFileLedger.load(in: workspace(client, id))
    }

    /// Two sources of `n` on the first Mac, in the server's hands and those
    /// of each other client named.
    func twoSources(hasRow: Bool, on a: Client, then clients: [Client]) async throws {
        try await at(20) {
            if hasRow { try await save("Words", id: "n", at: 20, on: a) }
            for name in ["Maps.txt", "Keep.txt"] { try await attach(name, to: "n", on: a) }
            for client in [a] + clients + [a] { try await pass(client) }
            for client in clients { try #require(sources(client, "n") == ["Maps.txt", "Keep.txt"]) }
        }
    }

    /// Lets the list and the choice of skills, which go out again after an
    /// import, reach everyone.
    func settle(_ clients: Client...) async throws {
        for client in clients + clients { try await pass(client) }
    }

    /// Nothing moves for a Mac that syncs with both servers.
    func idle(_ client: Client, second: MemoryStore, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let mark = try await mark(client)
        for store in [nil, second] {
            try await pass(client, second: store, sourceLocation: sourceLocation)
            let moved = try touched(client)
            #expect(moved == [], "\(store == nil ? "own" : "second")", sourceLocation: sourceLocation)
        }
        #expect(try await self.mark(client) == mark, sourceLocation: sourceLocation)
    }

    /// A Mac that has never listed the folder attaches a source of its own,
    /// years old, under a name removed elsewhere.
    @Test(arguments: [false, true])
    func anOldFileUnderARemovedNameStays(hasRow: Bool) async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await twoSources(hasRow: hasRow, on: a, then: [])
        try await at(day) {
            try await remove("Maps.txt", of: "n", on: a)
            for _ in 1...2 { try await pass(a) }
        }
        try await at(day * 2) {
            try await attachOld("Maps.txt", to: "n", on: b, from: 5)
            for client in [b, a, b, a] { try await pass(client) }
            for client in [a, b] {
                #expect(sources(client, "n") == ["Maps.txt", "Keep.txt"])
                #expect(body("Maps.txt", of: "n", on: client) == "Another Maps.txt")
            }
            #expect(try members(store, of: "n").contains("Context/Maps.txt"))
            try await idle(a, b, a)
        }
    }

    /// One server's removal, carried to another in the folder's list, takes
    /// nothing there, and the source still goes to a Mac that hasn't got it.
    @Test(arguments: [false, true])
    func aRemovalAtOneServerTakesNothingAtAnother(hasRow: Bool) async throws {
        let one = MemoryStore(), two = MemoryStore()
        let a = try Client(sharing: one), b = try Client(sharing: one)
        let c = try Client(sharing: two), new = try Client(sharing: two)
        defer { for client in [a, b, c, new] { client.remove() } }
        try await twoSources(hasRow: hasRow, on: a, then: [b])
        try await at(30) {
            try await pass(a, second: two)
            for _ in 1...2 { try await pass(c) }
            try #require(sources(c, "n") == ["Maps.txt", "Keep.txt"])
        }
        try await at(day) {
            try await remove("Maps.txt", of: "n", on: b)
            for client in [b, a] { try await pass(client) }
            #expect(sources(a, "n") == ["Keep.txt"])
            try await pass(a, second: two)
            for _ in 1...2 { try await pass(c) }
            // The list names it here, and this server never deleted it.
            try #require(ledger(c, "n").deletedAt["Context/Maps.txt"] != nil)
            #expect(sources(c, "n") == ["Maps.txt", "Keep.txt"])
            #expect(try members(two, of: "n").contains("Context/Maps.txt"))
            for _ in 1...2 { try await pass(new) }
            #expect(sources(new, "n") == ["Maps.txt", "Keep.txt"])

            for _ in 1...3 {
                try await pass(a)
                try await pass(a, second: two)
                for client in [b, c, new] { try await pass(client) }
            }
            try await idle(a, second: two)
            try await idle(b, c, new)
            #expect(sources(a, "n") == ["Keep.txt"])
            #expect(sources(c, "n") == ["Maps.txt", "Keep.txt"])
        }
    }

    /// A removal whose only trace is the list's entry, while the server still
    /// counts the file, as one made before a source could be deleted there.
    /// Two Macs agree on the source and stop. Removed again, it goes.
    @Test(arguments: [false, true])
    func aRemovalOnlyTheListKnowsSettles(hasRow: Bool) async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await twoSources(hasRow: hasRow, on: a, then: [b])
        try await at(day) {
            let place = workspace(a, "n")
            try FileManager.default.removeItem(at: place.appendingPathComponent("context/Maps.txt"))
            var list = ledger(a, "n")
            list.recordDeletion(
                of: "Context/Maps.txt", now: Date(timeIntervalSince1970: TimeInterval(Self.start + day)))
            try await list.save(in: place)
            try await settle(a, b)
            // It isn't fetched to where it was removed.
            #expect(sources(a, "n") == ["Keep.txt"])
            #expect(sources(b, "n") == ["Maps.txt", "Keep.txt"])
            #expect(try members(store, of: "n").contains("Context/Maps.txt"))
            try await settle(a, b)
            try await idle(a, b, a, b)
        }
        try await at(day * 2) {
            try await remove("Maps.txt", of: "n", on: b)
            for client in [b, a] { try await pass(client) }
            for client in [a, b] { #expect(sources(client, "n") == ["Keep.txt"]) }
            #expect(try !members(store, of: "n").contains("Context/Maps.txt"))
            try await settle(b, a)
            try await idle(a, b, a)
        }
    }

    /// A person's removal goes at the first pass of each Mac and server that
    /// had the source, with a row for the writing or none.
    @Test(arguments: [false, true])
    func aPersonsRemovalGoesEverywhereAtTheFirstPass(hasRow: Bool) async throws {
        let one = MemoryStore(), two = MemoryStore()
        let a = try Client(sharing: one), b = try Client(sharing: one), c = try Client(sharing: two)
        defer { for client in [a, b, c] { client.remove() } }
        try await twoSources(hasRow: hasRow, on: a, then: [b])
        try await at(30) {
            try await pass(a, second: two)
            try await pass(c)
            try #require(sources(c, "n") == ["Maps.txt", "Keep.txt"])
        }
        try await at(day) {
            try await remove("Maps.txt", of: "n", on: a)
            try await pass(a)
            try await pass(a, second: two)
            for client in [b, c] {
                try await pass(client)
                #expect(sources(client, "n") == ["Keep.txt"])
            }
            for store in [one, two] { #expect(try !members(store, of: "n").contains("Context/Maps.txt")) }
            for _ in 1...2 {
                try await pass(a)
                try await pass(a, second: two)
                for client in [b, c] { try await pass(client) }
            }
            try await idle(a, second: two)
            try await idle(b, c)
        }
    }

    /// The list can arrive a pass before the server's deletion does. The
    /// sources go with the deletion, though no list comes with it, one that
    /// was never dated among them.
    @Test(arguments: [false, true])
    func aRemovalGoesWhenItsListCameFirst(hasRow: Bool) async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        // Before today: a pass takes a source with no date for one of now.
        let past = -200_000_000
        let old = workspace(a, "n").appendingPathComponent("context/Old.txt")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Old".utf8).write(to: old)
        try await at(past) {
            if hasRow { try await save("Words", id: "n", at: past, on: a) }
            for name in ["Maps.txt", "Keep.txt"] { try await attach(name, to: "n", on: a) }
            try await settle(a, b)
        }
        try #require(sources(b, "n") == ["Old.txt", "Maps.txt", "Keep.txt"])
        try #require(ledger(b, "n").presentSince["Context/Old.txt"] == nil)
        // A download is dated by the real clock as it arrives.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: TimeInterval(Self.start + past))],
            ofItemAtPath: workspace(b, "n").appendingPathComponent("context/Old.txt").path)
        try await at(past + day) {
            for name in ["Old.txt", "Maps.txt"] { try await remove(name, of: "n", on: a) }
            // The first pass stops between the two.
            let queue = LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL)
            try LampSyncRemovedModules().save(toLibraryAt: a.library.rootURL)
            try await pass(a)
            try queue.save(toLibraryAt: a.library.rootURL)
            try await settle(b)
            #expect(ledger(b, "n").deletedAt.count == 2)
            #expect(sources(b, "n") == ["Old.txt", "Maps.txt", "Keep.txt"])
            for client in [a, b] { try await pass(client) }
            #expect(sources(b, "n") == ["Keep.txt"])
            #expect(try members(store, of: "n").isDisjoint(with: ["Context/Old.txt", "Context/Maps.txt"]))
            try await settle(a, b)
            try await idle(b, a, b)
        }
    }

    /// A backup has no server to ask, so its list is enough.
    @Test func aBackupsListStillTakesASource() async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        try await twoSources(hasRow: true, on: a, then: [b])
        let staged = a.root.appendingPathComponent("staged")
        try await at(day) {
            try await remove("Maps.txt", of: "n", on: a)
            for folder in [LampWorkspaceSync.WritingFolder.backup, .perFile] {
                try await LampWorkspaceSync.exportPortableWorkspaces(
                    from: a.library.rootURL, to: staged, writingFolder: folder)
            }
            try await LampWorkspaceSync.importPortableWorkspaces(
                from: staged, into: b.library.rootURL, writingFolder: .perFile)
            #expect(sources(b, "n") == ["Maps.txt", "Keep.txt"])
            try await LampWorkspaceSync.importPortableWorkspaces(from: staged, into: b.library.rootURL)
            #expect(sources(b, "n") == ["Keep.txt"])
        }
    }

    /// A source attached again over a removal the list names, where the file
    /// is there already, is dated too.
    @Test func anAttachedSourceIsDatedPastItsRemoval() async throws {
        let store = MemoryStore()
        let a = try Client(sharing: store)
        defer { a.remove() }
        try await at(day) {
            try await attachOld("Maps.txt", to: "n", on: a, from: 5)
            let now = Int64(Self.start + day) * 1_000
            #expect(ledger(a, "n").presentSince["Context/Maps.txt"] == now)
            var list = ledger(a, "n")
            list.deletedAt["Context/Maps.txt"] = now + 10
            try await list.save(in: workspace(a, "n"))
            try await attachOld("Maps.txt", to: "n", on: a, from: 5)
            #expect(sources(a, "n") == ["Maps.txt"])
            #expect(ledger(a, "n").presentSince["Context/Maps.txt"] == now + 11)
        }
    }

    /// Clearing up at this server isn't a person's removal, though the list
    /// names an earlier one made elsewhere.
    @Test func clearingUpTakesNoSourceRemovedElsewhereBefore() async throws {
        try await returnedWriting { kept, other in
            try await at(day * 2) {
                var list = ledger(kept, "w")
                list.merge(.init(deletedAt: ["Context/Maps.txt": Int64(Self.start + day * 2) * 1_000], presentSince: [:]))
                try await list.save(in: workspace(kept))
                try await settle(kept, other)
                try #require(ledger(other, "w").deletedAt["Context/Maps.txt"] != nil)
                try #require(sources(other) == ["Notes.txt", "Maps.txt"])
            }
            try await at(day * 3) {
                try await tombstone(["Context/Maps.txt"], at: day * 3, in: kept.store)
                try await settle(kept, other)
                try await settle(kept, other)
                for client in [kept, other] { #expect(sources(client) == ["Notes.txt", "Maps.txt"]) }
                #expect(try members(kept.store).contains("Context/Maps.txt"))
                try await idle(kept, other, kept)
            }
        }
    }

    /// A copy the pass fetched is one the server still has, put back since
    /// its deletion or never deleted. Only a removal made here after the pass
    /// had planned it keeps it out.
    @Test(arguments: [false, true])
    func aFetchedSourceComesInUnlessRemovedSince(removedSince: Bool) async throws {
        let a = try Client(sharing: MemoryStore())
        defer { a.remove() }
        let staged = a.root.appendingPathComponent("staged")
        let folder = staged.appendingPathComponent(member("Context", of: "n"), isDirectory: true)
        let removal = Int64(Self.start + day) * 1_000
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Fetched".utf8).write(to: folder.appendingPathComponent("Maps.txt"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: TimeInterval(Self.start))],
            ofItemAtPath: folder.appendingPathComponent("Maps.txt").path)
        var list = LampWorkspaceFileLedger()
        list.recordDeletion(of: "Context/Maps.txt", now: Date(timeIntervalSince1970: TimeInterval(Self.start + day)))
        try await list.portable.write(
            to: folder.deletingLastPathComponent().appendingPathComponent(LampWorkspaceFileLedger.portableFilename))
        let path = member("Context/Maps.txt", of: "n")
        try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(path, at: removal) }
        try await LampWorkspaceSync.importPortableWorkspaces(
            from: staged, into: a.library.rootURL, writingFolder: .perFile,
            sources: .init(deletedAt: [path: removal], queued: removedSince ? [:] : [path: removal]))
        #expect(sources(a, "n") == (removedSince ? [] : ["Maps.txt"]))
    }
}
