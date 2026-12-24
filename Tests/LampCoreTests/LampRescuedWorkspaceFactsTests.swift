import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What the copy of a rescued writing's workspace does when something is in
/// the way, changes, or stops it.
extension LampRescuedWorkspaceTests {
    // MARK: Steps

    /// The copy alone, as a pass makes it.
    func copy(_ client: Client) async throws {
        try await client.library.copyWorkspaces(manifest: manifest(client), log: { _, _, _ in })
    }

    func source(_ client: Client, _ id: String, _ name: String = "Notes.txt") -> URL {
        workspace(client, id).appendingPathComponent("context").appendingPathComponent(name)
    }

    func put(_ text: String, at file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try Data(text.utf8).write(to: file)
    }

    func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: client.library.rootURL.appendingPathComponent("UserData.sqlite").path)
    }

    nonisolated func deletion() -> LampPersonalDeletionLedger {
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, Self.old, at: Self.later)
        return ledger
    }

    func reply(to id: String, _ text: String, _ client: Client) throws {
        var talk = try #require(chat(client, id))
        talk.messages.append(message(text, at: 5_000))
        try LampAgentChatTranscriptStore.save(talk, providerID: "claude", in: workspace(client, id))
    }

    func clearChat(_ client: Client, _ id: String) throws {
        let fresh = LampAgentChatTranscript(conversationID: UUID(), startedAt: Date(timeIntervalSince1970: 10_000))
        let file = LampAgentChatTranscriptStore.url(providerID: "claude", in: workspace(client, id))
        try LampAgentChatTranscriptStore.encode(fresh).write(to: file)
    }

    @LampWritingWorkspaceFiles
    static func detach(_ name: String, from workspace: URL, library: URL) throws {
        try LampWorkspaceContextFileStore.removeContextItem(
            at: workspace.appendingPathComponent("context").appendingPathComponent(name),
            from: workspace, libraryRootURL: library)
    }

    @LampWritingWorkspaceFiles
    static func offload(_ name: String, in workspace: URL) throws {
        let file = workspace.appendingPathComponent("context").appendingPathComponent(name)
        var ledger = LampWorkspaceFileLedger.load(in: workspace)
        let key = LampWorkspaceFileLedger.contextKey(name)
        ledger.noteOffloaded(key)
        ledger.offloadedDigest[key] = try LampSyncContentRevision.digest(forFileAt: file)
        try ledger.save(in: workspace)
        try FileManager.default.removeItem(at: file)
    }

    @LampWritingWorkspaceFiles
    static func forget(_ name: String, in workspace: URL) throws {
        var ledger = LampWorkspaceFileLedger.load(in: workspace)
        ledger.noteOffloaded(LampWorkspaceFileLedger.contextKey(name))
        try ledger.save(in: workspace)
    }

    // MARK: Once

    @Test func whatWasRemovedFromTheNewWritingStaysGone() async throws {
        try await withMacs { a, b, _, _ in
            let table = workspace(a, Self.old).appendingPathComponent("Table.csv")
            try put("one,two", at: table)
            let new = try await rescue(a, b)
            try await settle(a, b, rounds: 1)
            try await Self.detach("Notes.txt", from: workspace(a, new), library: a.library.rootURL)
            try clearChat(a, new)
            try FileManager.default.removeItem(at: workspace(a, new).appendingPathComponent("Table.csv"))
            try await Self.turnSkill(on: true, workspace(a, new), library: a.library.rootURL)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: Double(Self.later) / 1_000)],
                ofItemAtPath: LampWorkspaceSkillStore.selectionURL(in: workspace(a, new)).path)
            let store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            let deck = try #require(try decks(a).first { $0.writingID == new })
            try LampPresentationDeckSync.recordDeletion(
                of: deck.id, in: a.library.rootURL, at: Date(timeIntervalSince1970: Double(Self.later) / 1_000))
            try FileManager.default.removeItem(at: store.deckFileURL(for: deck.id))
            // Still talking in the old folder.
            try reply(to: Self.old, "And dusk?", a)
            try await settle(a, b)
            for client in [a, b] {
                #expect(sources(client, new).isEmpty)
                #expect(chat(client, new)?.messages.isEmpty == true)
                #expect(try decks(client).map(\.writingID) == [Self.old])
            }
            #expect(!FileManager.default.fileExists(atPath: workspace(a, new).appendingPathComponent("Table.csv").path))
            #expect(try await Self.off(workspace(a, new)).isEmpty)
            #expect(sources(a, Self.old) == ["Notes.txt": "Notes on dawn"])
        }
    }

    /// A quit at any point leaves one thing placed that nothing has recorded.
    @Test func aQuitBeforeACopyIsRecordedMakesNoSecondOne() async throws {
        try await withMacs { a, b, talk, original in
            _ = try agentDeck(a, try #require(original))
            try put("one,two", at: workspace(a, Self.old).appendingPathComponent("Tables/One.csv"))
            let new = try await rescue(a, b)
            try put("Notes on dusk", at: source(a, new))
            let stopped = LockedValue(Set<String>())
            let quit: @Sendable (String) throws -> Void = { path in
                if stopped.withLock({ $0.insert(path).inserted }) { throw CancellationError() }
            }
            var quits = 0
            await LampWorkspaceCopies.$afterPlacing.withValue(quit) {
                while quits < 50 {
                    do { try await self.copy(a); break } catch { quits += 1 }
                }
            }
            let kinds = Set(stopped.withLock { $0 }.map { String($0.prefix(10)) })
            #expect(kinds.isSuperset(of: ["context/No", ".lamp/nati", ".lamp/revi", "skill choi", "Tables/One", "presentati"]), "\(kinds)")
            #expect(quits == stopped.withLock { $0.count } && quits == 7)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dusk", "Notes 2.txt": "Notes on dawn"])
            #expect(chat(a, new)?.messages == talk?.messages)
            #expect(try versions(a, new) == ["Two"])
            #expect(try decks(a).filter { $0.writingID == new }.count == 1)
            try await settle(a, b)
            #expect(sources(b, new) == ["Notes.txt": "Notes on dusk", "Notes 2.txt": "Notes on dawn"])
            #expect(try decks(b).filter { $0.writingID == new }.count == 1)
        }
    }

    /// Old copies made by hand state the deck's ID too, and the new writing
    /// can hold one deck of it.
    @Test func aRescuedWritingTakesItsDeckAndNotACopyMadeByHand() async throws {
        try await withMacs { a, b, _, original in
            var old = try #require(original)
            old.title = "Old copy"
            let folder = LampPresentationDeckStore(rootURL: a.library.rootURL).decksDirectoryURL
            let new = try await rescue(a, b)
            for name in ["0 copy.lampdeck", "zz copy.lampdeck"] {
                try LampPresentationDeckStore.encodedUnvalidated(old).write(to: folder.appendingPathComponent(name))
            }
            try await copy(a)
            #expect(try decks(a).filter { $0.writingID == new }.map(\.title) == [original?.title])
        }
    }

    @Test func whatIsRemovedAfterAQuitStaysGone() async throws {
        try await withMacs { a, b, _, _ in
            let new = try await rescue(a, b), root = a.library.rootURL
            for kind in ["decks/", "context/"] {
                await #expect(throws: CancellationError.self) {
                    try await LampWorkspaceCopies.$afterPlacing.withValue({
                        if $0.hasPrefix(kind) { throw CancellationError() }
                    }) { try await self.copy(a) }
                }
                guard kind == "decks/" else { continue }
                let deck = try #require(try decks(a).first { $0.writingID == new })
                try LampPresentationDeckSync.recordDeletion(
                    of: deck.id, in: root, at: Date(timeIntervalSince1970: Double(Self.later) / 1_000))
                try FileManager.default.removeItem(at: LampPresentationDeckStore(rootURL: root).deckFileURL(for: deck.id))
            }
            #expect(try decks(a).map(\.writingID) == [Self.old])
            try #require(sources(a, new).count == 1)
            try await Self.detach("Notes.txt", from: workspace(a, new), library: root)
            try await settle(a, b)
            for client in [a, b] {
                #expect(sources(client, new).isEmpty)
                #expect(try decks(client).map(\.writingID) == [Self.old])
            }
        }
    }

    // MARK: Names

    /// `theirs` is as another device spells it, in a file this one has yet
    /// to see, or as it is on this disk.
    @Test(arguments: ["Notes.txt", "notes.txt"], [true, false])
    func aTakenNameIsNumberedOnce(theirs: String, unseen: Bool) async throws {
        try await withMacs { a, b, _, _ in
            let new = try await rescue(a, b)
            let owner = unseen ? b : a
            try await attach(owner, "Theirs", as: theirs, to: new)
            if unseen { try await pass(b) }
            try await settle(a, b)
            for client in [a, b] {
                #expect(sources(client, new) == [theirs: "Theirs", "Notes 2.txt": "Notes on dawn"])
            }
            #expect(sources(a, Self.old) == ["Notes.txt": "Notes on dawn"])
        }
    }

    @Test func theSameSourceKeepsTheSpellingItHas() async throws {
        try await withMacs { a, b, _, _ in
            let new = try await rescue(a, b)
            try await attach(a, "Notes on dawn", as: "notes.txt", to: new)
            try await settle(a, b)
            for client in [a, b] { #expect(sources(client, new) == ["notes.txt": "Notes on dawn"]) }
        }
    }

    /// `there` is on the disk under the new writing, or away from it.
    @Test(arguments: [
        ("sub", "sub/Notes.txt", "sub 2/Notes.txt"), ("sub/a.txt", "sub", "sub 2"), ("Sub/a.txt", "sub/b.txt", "Sub/b.txt"),
    ], [false, true])
    func aPathThatIsBlockedTakesAnotherName(names: (there: String, coming: String, to: String), away: Bool) async throws {
        try await withMacs { a, b, _, _ in
            try put("Coming", at: source(a, Self.old, names.coming))
            let new = try await rescue(a, b)
            if away {
                try FileManager.default.createDirectory(at: workspace(a, new), withIntermediateDirectories: true)
                try await Self.forget(names.there, in: workspace(a, new))
            } else {
                try put("There", at: source(a, new, names.there))
            }
            try await copy(a)
            var expected = ["Notes.txt": "Notes on dawn", names.to: "Coming"]
            if !away { expected[names.there] = "There" }
            #expect(sources(a, new) == expected)
            #expect(try await links(a).allSatisfy(\.complete))
        }
    }

    // MARK: Waiting

    @Test func aSourceHeldOnlyOnTheServerIsFetchedAndCopied() async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original), prefix = member(Self.old, "Context/Notes.txt")
            let path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            let sent = try server(a, [prefix, path])
            try await Self.offload("Notes.txt", in: workspace(a, Self.old))
            let new = try await rescue(a, b)
            try await b.library.mergePersonalDeletionLedger(deletion())
            try await pass(b)
            try await copy(a)
            #expect(try await links(a).map(\.complete) == [false])
            let ledger = LampWorkspaceFileLedger.load(in: workspace(a, Self.old))
            #expect(ledger.acts[LampWorkspaceFileLedger.contextKey("Notes.txt")] == .wanted)
            #expect(sources(a, new).isEmpty)
            // The rest doesn't wait for it, and the old deck isn't swept yet.
            #expect(chat(a, new) != nil)
            let swept = try LampPresentationDeckSync.removeDecksOfDeletedWritings(
                heldWritingIDs: [], deletedWritings: deletion(), in: a.library.rootURL, afterRemovingDecks: {})
            #expect(swept.isEmpty)
            let owners = try await a.library.workspaceOwners()
            #expect(owners.moving.isSuperset(of: [LampExactID(Self.old), LampExactID(new)]))
            try await pass(a)
            #expect(try decks(a).count == 2)
            try await pass(a)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"])
            #expect(try await links(a).map(\.complete) == [true])
            #expect(try await a.library.workspaceOwners().moving.isDisjoint(with: [LampExactID(new)]))
            #expect(sources(a, Self.old) == ["Notes.txt": "Notes on dawn"])
            #expect(try server(a, [prefix]) == sent.filter { $0.key == prefix })
            // Offloaded again, it was copied already.
            try await Self.offload("Notes.txt", in: workspace(a, Self.old))
            try await settle(a, b)
            #expect(sources(a, Self.old).isEmpty)
            #expect(try await links(a).map(\.complete) == [true])
            for client in [a, b] {
                #expect(sources(client, new) == ["Notes.txt": "Notes on dawn"])
                #expect(try decks(client).map(\.writingID) == [new])
            }
        }
    }

    /// Another device deletes the old deck itself while its copy waits.
    @Test func anOldDeckOutlivesADeletionElsewhereUntilItIsCopied() async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original), root = b.library.rootURL
            let new = try await rescue(a, b)
            try FileManager.default.removeItem(at: LampPresentationDeckStore(rootURL: root).deckFileURL(for: deck.id))
            try LampPresentationDeckSync.recordDeletion(of: deck.id, in: root, at: Date(timeIntervalSince1970: 3_900_000_000))
            try await pass(b)
            // The rescuing pass has made the link, and nothing is copied yet.
            // Decks can't be, with their sync off.
            _ = try await a.library.copyWorkspaces(manifest: manifest(a), syncsDecks: false, log: { _, _, _ in })
            try #require(try await links(a).map(\.complete) == [false])
            let ledgers = try await LampSyncBundleLedgers.apply(
                LampSyncSettingsBundle.decode(#require(a.store.body(at: LampSyncSettingsStore.path))),
                to: a.library, afterRemovingDecks: {})
            #expect(ledgers.decksRemoved == [])
            #expect(try decks(a).map(\.writingID) == [Self.old])
            try await settle(a, b)
            for client in [a, b] { #expect(try decks(client).map(\.writingID) == [new]) }
        }
    }

    @Test func filesAndRepliesAddedLaterAreCopiedToo() async throws {
        try await withMacs { a, b, talk, _ in
            let new = try await rescue(a, b)
            try await settle(a, b)
            try #require(try await links(a).map(\.complete) == [true])
            try put("Later", at: source(a, Self.old, "Later.txt"))
            try put("two", at: workspace(a, Self.old).appendingPathComponent("Two.csv"))
            try reply(to: Self.old, "And dusk?", a)
            try reply(to: new, "And noon?", a)
            _ = try deck(a, "Dusk slides")
            try await settle(a, b)
            for client in [a, b] {
                #expect(sources(client, new) == ["Notes.txt": "Notes on dawn", "Later.txt": "Later"])
                let copy = try #require(chat(client, new))
                #expect(Set(copy.messages.map(\.text)) == ["What is dawn?", "And dusk?", "And noon?"])
                #expect(copy.sessionID == nil && copy.sessionInstallID == nil)
                #expect(try decks(client).filter { $0.writingID == new }.map(\.title).sorted() == ["Dawn slides", "Dusk slides"])
            }
            #expect(chat(a, Self.old)?.sessionID == talk?.sessionID)
            #expect(FileManager.default.fileExists(atPath: workspace(a, new).appendingPathComponent("Two.csv").path))
        }
    }

    /// An editor or a chat still in the old folder holds nothing up.
    @Test func theCopyAsksNobody() async throws {
        try await withMacs { a, b, talk, _ in
            let inUse: @MainActor @Sendable () -> Set<String> = { [Self.old] }
            let new = try await rescue(a, b, open: inUse)
            try await pass(a, open: inUse)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"])
            #expect(chat(a, new)?.messages == talk?.messages)
            #expect(try decks(a).compactMap(\.writingID).sorted() == [Self.old, new].sorted())
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    // MARK: Links

    @Test(arguments: [true, false])
    func aLinkEndsWithItsWritings(newGoes: Bool) async throws {
        try await withMacs { a, b, _, _ in
            let new = try await rescue(a, b)
            try await settle(a, b, rounds: 1)
            if newGoes {
                try await a.library.deletePersonalDevotional(id: new)
            } else {
                try await a.library.savePersonalDevotional(LampDevotional(
                    id: Self.old, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Mine"))
            }
            try put("Later", at: source(a, Self.old, "Later.txt"))
            try await copy(a)
            #expect(try await links(a).isEmpty == !newGoes)
            #expect(sources(a, new)["Later.txt"] == nil)
            let rows = try await database(a).read {
                try Int.fetchOne($0, sql: "SELECT count(*) FROM copied_workspace_files")
            }
            #expect(rows != 0)
        }
    }

    /// The decks are read once for both, so one that comes meanwhile waits.
    @Test func eachRecoveryOfAWritingGetsItsWorkspace() async throws {
        try await withMacs { a, b, talk, _ in
            try await deleteModule(b)
            try await pass(a, open: { [Self.old] })
            var new: [String] = []
            for text in ["After", "Again"] {
                new.append(try #require(try await a.library.recoverWriting(draft(text), savedAt: nil)?.writing.id))
            }
            try #require(new[0] != new[1])
            let another = LampPresentationDeck(title: "Dusk slides", source: .init(kind: .writing, id: Self.old), slides: [
                .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dusk")])
            ])
            let store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            let data = try store.encoded(another), file = store.deckFileURL(for: another.id)
            try await LampWorkspaceCopies.$afterPlacing.withValue({
                if $0.hasPrefix("decks/") { try data.write(to: file) }
            }) { try await self.copy(a) }
            #expect(try await links(a).map(\.complete) == [true, true])
            for id in new {
                #expect(sources(a, id) == ["Notes.txt": "Notes on dawn"] && chat(a, id)?.messages == talk?.messages)
                #expect(try decks(a).filter { $0.writingID == id }.map(\.title) == ["Dawn slides"])
            }
            try await copy(a)
            for id in new { #expect(try decks(a).filter { $0.writingID == id }.count == 2) }
        }
    }

    /// Each exact ID has its own workspace, while decks go by the folded one.
    @Test func aWritingHeldUnderAnotherCaseKeepsOnlyTheDecks() async throws {
        try await withMacs { a, b, talk, _ in
            try await deleteModule(b)
            try await pass(a, open: { [Self.old] })
            try await a.library.savePersonalDevotional(LampDevotional(
                id: Self.old.uppercased(), moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                title: "Dusk", content: "Mine"))
            let new = try #require(try await a.library.recoverWriting(draft(), savedAt: nil)?.writing.id)
            try await copy(a)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"] && chat(a, new)?.messages == talk?.messages)
            #expect(try decks(a).map(\.writingID) == [Self.old])
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    @Test func aRescueOfARescueTakesOverWhatItWasStillToBeGiven() async throws {
        try await withMacs { a, b, talk, _ in
            try await attach(a, "First", as: "First.txt", to: Self.old)
            try await pass(a)
            try await Self.offload("Notes.txt", in: workspace(a, Self.old))
            let first = try await rescue(a, b)
            try await copy(a)
            try #require(sources(a, first) == ["First.txt": "First"])
            try await Self.detach("First.txt", from: workspace(a, first), library: a.library.rootURL)
            // On another device. One deleted here is not recovered.
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, first, at: Self.later)
            try await a.library.mergePersonalDeletionLedger(ledger)
            try await a.library.applyPersonalDeletionLedger()
            try #require(try await a.library.heldWriting(id: first) == nil)
            try put("theirs", at: workspace(a, Self.old).appendingPathComponent("Table.csv"))
            try put("mine", at: workspace(a, first).appendingPathComponent("Table.csv"))
            try await copy(a)
            // Nothing waits for a writing that has gone.
            #expect(try a.library.sweepRows().moving.contains(Self.old) == false)
            let second = try #require(try await a.library.recoverWriting(LampDevotional(
                id: first, moduleID: "gone", moduleName: "Gone", title: "Dawn", content: "After"), savedAt: nil)?.writing.id)
            #expect(try a.library.sweepRows().moving.contains(Self.old))
            try await settle(a, b)
            #expect(sources(a, second) == ["Notes.txt": "Notes on dawn"])
            #expect(chat(a, second)?.messages == talk?.messages)
            #expect(try decks(a).filter { $0.writingID == second }.count == 1)
            #expect(contents(workspace(a, second))["Table.csv"] == Data("mine".utf8))
            #expect(try await links(a).filter { $0.new == second }.map(\.complete) == [true, true])
        }
    }

    // MARK: Documents saved beside the old ID

    /// The person's own save, as from a window still open on the old writing.
    func write(_ text: String, as name: String = "later.md", at time: Int64, _ client: Client) throws -> LampDocumentSaveFate? {
        let store = LampWritingDocumentStore(rootURL: client.documentsRoot)
        let outcome = try LampLibrary.$fixedMilliseconds.withValue(time) {
            try store.write(Data(text.utf8), writingID: Self.old, name: name, replacing: nil,
                            savedBy: .person(writingID: Self.old, inLibraryAt: client.library.rootURL))
        }
        guard case .recorded(let fate) = outcome else { return nil }
        return fate
    }

    func documents(_ client: Client, _ id: String) throws -> [String: String] {
        let found = try LampWritingDocumentStore(rootURL: client.documentsRoot).documents(writingID: id)
        return Dictionary(uniqueKeysWithValues: found.map { ($0.name, String(decoding: $0.data, as: UTF8.self)) })
    }

    /// The writing it belongs to has another ID now, and its move has ended.
    /// It goes there however far the copy of the rest has got, once no window
    /// is open on the old one, and reaches the other Mac.
    @Test(arguments: [true, false])
    func aDocumentSavedAfterTheCopyFollowsIt(complete: Bool) async throws {
        try await withMacs { a, b, _, _ in
            if !complete { try await Self.offload("Notes.txt", in: workspace(a, Self.old)) }
            let new = try await rescue(a, b)
            if complete { try await settle(a, b, rounds: 1) } else { try await copy(a) }
            try #require(try await links(a).map(\.complete) == [complete])
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
            #expect(try write("Late", at: Self.later, a) == .awaitsItsWriting)
            try await copy(a)
            #expect(try documents(a, Self.old) == ["later.md": "Late"] && documents(a, new).isEmpty)
            try await pass(a, open: { [Self.old] })
            #expect(try documents(a, Self.old) == ["later.md": "Late"])
            #expect(try a.library.sweepRows().awaiting == [Self.old])
            try await pass(a)
            #expect(try documents(a, Self.old).isEmpty && documents(a, new) == ["later.md": "Late"])
            #expect(try a.library.sweepRows().awaiting.isEmpty)
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
            try await settle(a, b)
            #expect(try documents(b, new) == ["later.md": "Late"] && documents(b, Self.old).isEmpty)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"])
            #expect(try await links(a).map(\.complete) == [true])
            for client in [a, b] { #expect(touched(try await pass(client)) == []) }
        }
    }

    enum Destination: CaseIterable { case theLast, theOneLeft, none, anotherCaseHeld, itself }

    /// Recovered twice, it is the last copy an open editor went on with.
    @Test(arguments: Destination.allCases)
    func aLateDocumentGoesToTheLastWritingKept(_ destination: Destination) async throws {
        try await withMacs { a, b, _, _ in
            try await deleteModule(b)
            try await pass(a, open: { [Self.old] })
            var new: [String] = []
            for text in ["After", "Again"] {
                new.append(try #require(try await a.library.recoverWriting(draft(text), savedAt: nil)?.writing.id))
            }
            try await copy(a)
            #expect(try write("Late", at: Self.later, a) == .awaitsItsWriting)
            switch destination {
            case .theLast: break
            case .theOneLeft: try await a.library.deletePersonalDevotional(id: new[1])
            case .none: for id in new { try await a.library.deletePersonalDevotional(id: id) }
            case .anotherCaseHeld, .itself:
                try await a.library.savePersonalDevotional(LampDevotional(
                    id: destination == .itself ? Self.old : Self.old.uppercased(), moduleID: LampPersonalModule.writing.id,
                    moduleName: "My Writing", title: "Dusk", content: "Mine"))
            }
            for _ in 0..<2 { try await pass(a) }
            let owner = switch destination {
            case .theLast: new[1]
            case .theOneLeft: new[0]
            case .none, .anotherCaseHeld, .itself: Self.old
            }
            for id in new + [Self.old] { #expect(try documents(a, id) == (id == owner ? ["later.md": "Late"] : [:])) }
            let stays = destination == .none || destination == .anotherCaseHeld
            #expect(try a.library.sweepRows().awaiting == (stays ? [Self.old] : []))
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
            // One that can't go anywhere isn't tried again at every pass.
            #expect(try await database(a).read(LampWorkspaceCopies.lateSaves).isEmpty)
        }
    }

    enum Needed: CaseIterable { case byTheCopy, byASave, byBoth, byNothing }

    /// The old writing's deletion has arrived, dated after its decks. They
    /// stay while a first copy or a document's save still needs the old ID.
    @Test(arguments: Needed.allCases)
    func aSweepWaitsForTheCopyAndForASave(_ needed: Needed) async throws {
        try await withMacs { a, b, _, original in
            let copying = needed == .byTheCopy || needed == .byBoth, saved = needed == .byASave || needed == .byBoth
            if copying { try await Self.offload("Notes.txt", in: workspace(a, Self.old)) }
            _ = try await rescue(a, b)
            if copying { try await copy(a) } else { try await settle(a, b, rounds: 1) }
            try await a.library.mergePersonalDeletionLedger(deletion())
            if saved { #expect(try write("Late", at: Self.later + 1, a) == .awaitsItsWriting) }
            let rows = try a.library.sweepRows()
            #expect(rows.moving == (copying ? [Self.old] : []) && rows.awaiting == (saved ? [Self.old] : []))
            let removed = try LampPresentationDeckSync.removeDecksOfDeletedWritings(
                heldWritingIDs: [], deletedWritings: deletion(), in: a.library.rootURL, afterRemovingDecks: {})
            #expect(removed == (needed == .byNothing ? [try #require(original).id] : []))
        }
    }

    enum Deleted: CaseIterable { case itself, itsModule, onceGone }

    /// Whatever is added to a writing that came back, or that the person then
    /// deletes on this Mac, isn't given to the copy, even with no pass between.
    @Test(arguments: Deleted.allCases)
    func aWritingDeletedHereIsNeitherRescuedNorCopied(_ how: Deleted) async throws {
        try await withMacs { a, b, _, _ in
            if how == .onceGone {
                try await deleteModule(b)
                try await pass(a, open: { [Self.old] })
                try #require(try await a.library.heldWriting(id: Self.old) == nil)
                await #expect(throws: LampLibraryError.self) {
                    try await a.library.deleteEditableModuleWriting(moduleID: "study", id: Self.old)
                }
            } else {
                let new = try await rescue(a, b)
                try await settle(a, b, rounds: 1)
                if how == .itsModule {
                    try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
                }
                try await a.library.savePersonalDevotional(LampDevotional(
                    id: Self.old, moduleID: how == .itsModule ? "study" : LampPersonalModule.writing.id,
                    moduleName: "Study", title: "Dawn", content: "Back"))
                #expect(try await links(a).isEmpty)
                try put("Later", at: source(a, Self.old, "Later.txt"))
                try put("one", at: workspace(a, Self.old).appendingPathComponent("Later.csv"))
                if how == .itsModule { _ = try await a.library.deleteEditableModule(id: "study") }
                else { _ = try await a.library.deletePersonalDevotional(id: Self.old) }
                try await copy(a)
                #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"])
                #expect(contents(workspace(a, new))["Later.csv"] == nil)
            }
            let before = try await a.library.personalDevotionals().map(\.id)
            #expect(try await a.library.recoverWriting(draft(), savedAt: nil) == nil)
            await a.library.copyRecoveredWorkspace(of: Self.old)
            #expect(try await a.library.personalDevotionals().map(\.id) == before)
            #expect(try await links(a).isEmpty)
        }
    }

    /// A library from before the links still names what it rescued.
    @Test func anEarlierRescuesWorkspaceIsCopied() async throws {
        try await withMacs { a, b, _, _ in
            let new = try await rescue(a, b)
            // One rescued earlier has been put back since, and keeps its files.
            try await a.library.savePersonalDevotional(LampDevotional(
                id: "back", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dusk", content: "Mine"))
            try await database(a).write {
                try $0.execute(sql: """
                    DROP TABLE writing_workspace_copies; DROP TABLE copied_workspace_files;
                    INSERT INTO rescued_items (kind, item_key, module_id, old_second, new_key, new_second)
                        VALUES ('devotional', 'back', 'gone', 1, ?, 2)
                    """, arguments: [new])
            }
            // One that copies nothing doesn't use up the one chance to.
            try #require(try await LampLibrary(rootURL: a.library.rootURL).heldWriting(id: new) != nil)
            #expect(try await links(a).isEmpty)
            let library = LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: true)
            try await library.copyWorkspaces(manifest: manifest(a), log: { _, _, _ in })
            #expect(sources(a, new).count == 1)
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    /// A library that copies nothing still says so.
    @Test func aLibraryThatCopiesNothingSaysTheWorkspaceStayed() async throws {
        let a = try Client(movesWritingFiles: false)
        defer { a.remove() }
        try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
        try await save(a, "Text")
        try await attach(a, "Notes on dawn", as: "Notes.txt", to: Self.old)
        try #require(try await a.library.removeEditableModuleDeletedElsewhere(
            id: "study", kind: .devotional, ifUnchangedSince: nil))
        #expect(try await a.library.pendingRescueNotices().first?.workspaceStayedUnderOldID == true)
    }

    // MARK: Recovery

    @Test func aRecoveredWritingHasItsChatsAtOnce() async throws {
        try await withMacs { a, b, talk, _ in
            try await deleteModule(b)
            try await pass(a, open: { [Self.old] })
            try #require(try await a.library.heldWriting(id: Self.old) == nil)
            let new = try #require(try await a.library.recoverWriting(draft(), savedAt: nil)?.writing.id)
            await a.library.copyRecoveredWorkspace(of: Self.old)
            #expect(chat(a, new)?.messages == talk?.messages && chat(a, new)?.sessionID == nil)
            #expect(try versions(a, new) == ["Two"])
            #expect(try await Self.off(workspace(a, new)) == [Self.skill])
            // These need the server's names.
            #expect(sources(a, new).isEmpty)
            #expect(try decks(a).map(\.writingID) == [Self.old])
            #expect(try await links(a).map(\.complete) == [false])
            try await settle(a, b)
            for client in [a, b] {
                #expect(sources(client, new) == ["Notes.txt": "Notes on dawn"])
                #expect(chat(client, new)?.messages == talk?.messages)
                #expect(try decks(client).contains { $0.writingID == new })
            }
        }
    }

    // MARK: What can't be read

    @Test func aLinkedSourcesFolderStopsOnlyTheSources() async throws {
        try await withMacs { a, b, talk, _ in
            let new = try await rescue(a, b)
            let context = workspace(a, new).appendingPathComponent("context")
            try FileManager.default.createDirectory(at: workspace(a, new), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: context, withDestinationURL: a.root)
            try await copy(a)
            #expect(!FileManager.default.fileExists(atPath: a.root.appendingPathComponent("Notes.txt").path))
            #expect(chat(a, new)?.messages == talk?.messages)
            #expect(try decks(a).count == 2)
            #expect(try await links(a).map(\.complete) == [false])
            try FileManager.default.removeItem(at: context)
            try await settle(a, b)
            for client in [a, b] { #expect(sources(client, new) == ["Notes.txt": "Notes on dawn"]) }
        }
    }

    @Test(arguments: ["{", #"{"formatVersion":9,"names":[]}"#, nil])
    func aSkillChoiceThatCannotBeReadStopsNothing(choice: String?) async throws {
        try await withMacs { a, b, _, _ in
            let file = LampWorkspaceSkillStore.selectionURL(in: workspace(a, Self.old))
            let new = try await rescue(a, b)
            try FileManager.default.removeItem(at: file)
            if let choice { try Data(choice.utf8).write(to: file) } else {
                try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            }
            try await copy(a)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"])
            #expect(!FileManager.default.fileExists(
                atPath: LampWorkspaceSkillStore.selectionURL(in: workspace(a, new)).path))
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    @Test(.enabled(if: getuid() != 0)) func aFileThatCannotBeReadStopsNoOther() async throws {
        try await withMacs { a, b, talk, _ in
            let blocked = source(a, Self.old, "A.txt")
            try put("Blocked", at: blocked)
            let talking = LampAgentChatTranscriptStore.url(providerID: "claude", in: workspace(a, Self.old))
            let new = try await rescue(a, b)
            for file in [blocked, talking] { chmod(file.path, 0) }
            try await copy(a)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn"])
            #expect(try versions(a, new) == ["Two"])
            #expect(try decks(a).count == 2)
            #expect(chat(a, new) == nil)
            #expect(try await links(a).map(\.complete) == [false])
            for file in [blocked, talking] { chmod(file.path, 0o644) }
            try await copy(a)
            #expect(sources(a, new) == ["Notes.txt": "Notes on dawn", "A.txt": "Blocked"])
            #expect(chat(a, new)?.messages == talk?.messages)
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    // MARK: Chats

    @Test(.enabled(if: getuid() != 0)) func aChatThatCannotBeOpenedIsCopiedLater() async throws {
        try await withMacs { a, b, talk, _ in
            let new = try await rescue(a, b)
            let file = LampAgentChatTranscriptStore.url(providerID: "claude", in: workspace(a, Self.old))
            chmod(file.path, 0)
            try await copy(a)
            #expect(chat(a, new) == nil)
            #expect(try await links(a).map(\.complete) == [false])
            chmod(file.path, 0o644)
            try await copy(a)
            #expect(chat(a, new)?.messages == talk?.messages)
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    @Test func aChatReplacedAtTheSameSizeAndDateIsCopied() async throws {
        try await withMacs { a, b, talk, _ in
            // Whole seconds, which every file system can give back.
            let date = Date(timeIntervalSince1970: 1_000_000)
            let file = LampAgentChatTranscriptStore.url(providerID: "claude", in: workspace(a, Self.old))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            let new = try await rescue(a, b)
            try await copy(a)
            let message = try #require(talk?.messages.first)
            try Data(String(decoding: Data(contentsOf: file), as: UTF8.self)
                .replacingOccurrences(of: message.id.uuidString, with: UUID().uuidString).utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            try await copy(a)
            #expect(chat(a, new)?.messages.count == 2)
        }
    }

    @Test(.enabled(if: getuid() != 0)) func aNewConversationCarriesOnAfterTheOldOne() async throws {
        try await withMacs { a, b, talk, _ in
            let new = try await rescue(a, b)
            let fresh = LampAgentChatTranscript(
                conversationID: UUID(), startedAt: Date(timeIntervalSince1970: 9_000), sessionID: "runs in the new folder",
                messages: [message("And dusk?", at: 9_001)])
            try LampAgentChatTranscriptStore.save(fresh, providerID: "claude", in: workspace(a, new))
            // One that can't be read now is tried again.
            let file = LampAgentChatTranscriptStore.url(providerID: "claude", in: workspace(a, new))
            chmod(file.path, 0)
            try await copy(a)
            #expect(try await links(a).map(\.complete) == [false])
            chmod(file.path, 0o644)
            try await settle(a, b)
            for client in [a, b] {
                let joined = try #require(chat(client, new))
                #expect(joined.messages == (try #require(talk)).messages + fresh.messages)
                #expect(joined.conversationID == fresh.conversationID && joined.sessionID == fresh.sessionID)
            }
            // The old one goes on, and then is put away for another there.
            try reply(to: Self.old, "And noon?", a)
            try await copy(a)
            #expect(chat(a, new)?.messages.map(\.text) == ["What is dawn?", "And noon?", "And dusk?"])
            try clearChat(a, Self.old)
            try reply(to: Self.old, "Something else", a)
            try await copy(a)
            #expect(chat(a, new)?.messages.map(\.text).contains("Something else") == true)
        }
    }

    @Test func joinedChatsKeepWhatWasUndone() {
        let first = message("One", at: 1), second = message("Two", at: 2), third = message("Three", at: 3)
        let earlier = LampAgentChatTranscript(
            conversationID: UUID(), messages: [first, second], removedTurns: [UUID()], removedAt: Date(timeIntervalSince1970: 5))
        let later = LampAgentChatTranscript(conversationID: UUID(), sessionID: "s", messages: [third])
        let joined = LampAgentChatTranscriptMerge.joining(earlier, before: later)
        #expect(joined.messages == [first, second, third])
        #expect(joined.removedTurns == earlier.removedTurns && joined.removedAt == earlier.removedAt)
        #expect(joined.sessionID == "s")
        // Undone in the joined chat before the copy was repeated.
        let undone = joined.removing(turns: [first.id], at: Date(timeIntervalSince1970: 6))
        #expect(LampAgentChatTranscriptMerge.joining(earlier, before: undone).messages.map(\.text) == ["Two", "Three"])
    }

    // MARK: Loose files

    @Test func looseFilesAreCopiedAndAToolsAreNot() async throws {
        try await withMacs { a, b, _, _ in
            let old = workspace(a, Self.old), queued = ".lamp/native-chat-queue-claude.json"
            for path in ["Table.csv", "Tables/Deep/One.csv", queued, "node_modules/x.js", "Tables/venv/y.py", ".cache/z", "AGENTS.md"] {
                try put("old", at: old.appendingPathComponent(path))
            }
            let new = workspace(a, try await rescue(a, b))
            try put("mine", at: new.appendingPathComponent("Table.csv"))
            try await copy(a)
            func text(_ path: String) -> String? {
                (try? Data(contentsOf: new.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
            }
            #expect(text("Table.csv") == "mine")
            #expect(text("Tables/Deep/One.csv") == "old" && text(queued) == "old")
            #expect(["node_modules/x.js", "Tables/venv/y.py", ".cache/z", "AGENTS.md"].allSatisfy { text($0) == nil })
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    // MARK: The agent's deck

    @Test(arguments: [true, false])
    func anAgentsDeckNamesTheCopy(imported: Bool) async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original)
            let old = try agentDeck(a, deck, imported: imported), before = contents(old)
            let new = try await rescue(a, b)
            // Not before the library has the copy it names.
            _ = try await a.library.copyWorkspaces(manifest: manifest(a), syncsDecks: false, log: { _, _, _ in })
            let place = workspace(a, new), id = LampWorkspaceCopies.copiedDeckID(deck.id, to: new)
            #expect(!FileManager.default.fileExists(atPath: place.appendingPathComponent(LampAgentDeckFiles.deck).path))
            try await copy(a)
            func read(_ name: String) throws -> Data { try Data(contentsOf: place.appendingPathComponent(name)) }
            let artifact = try read(LampAgentDeckFiles.deck)
            let copied = try LampPresentationDeckStore.decode(artifact)
            #expect(copied.id == id && copied.writingID == new && copied.slides == deck.slides)
            #expect(((try JSONSerialization.jsonObject(with: artifact) as? [String: Any])?["later"] as? [String: Double]) == ["kept": 0.35])
            #expect(try (read(LampAgentDeckFiles.imported) == artifact) == imported)
            let library = try #require(try LampPresentationDeckStore(rootURL: a.library.rootURL).deck(id: id))
            #expect(try LampPresentationDeckStore.decode(read(LampAgentDeckFiles.inLibrary)) == library)
            let status = try #require(try JSONSerialization.jsonObject(with: read(LampAgentDeckFiles.status)) as? [String: Any])
            #expect(status["deckID"] as? String == id && status["later"] as? Int == 1)
            #expect((status["lastImport"] as? [String: Any])?["deckID"] as? String == id)
            #expect(status["message"] as? String == "Imported Dawn into Slide Studio (\(id).lampdeck).")
            #expect(contents(old).filter { !$0.key.hasSuffix("sync-files.json") } == before.filter { !$0.key.hasSuffix("sync-files.json") })
        }
    }

    @Test func theNewWritingsOwnAgentDeckStays() async throws {
        try await withMacs { a, b, _, original in
            _ = try agentDeck(a, try #require(original))
            let new = try await rescue(a, b)
            let own = workspace(a, new).appendingPathComponent(LampAgentDeckFiles.deck)
            try put("Own", at: own)
            try await copy(a)
            #expect(try Data(contentsOf: own) == Data("Own".utf8))
            #expect(!FileManager.default.fileExists(atPath: workspace(a, new).appendingPathComponent(LampAgentDeckFiles.imported).path))
        }
    }

    // MARK: Decks

    /// The deck's deletion reaches this Mac in the ledger of deleted decks
    /// too, or only as the path's tombstone.
    @Test(arguments: [true, false])
    func aLaterVersionsDeckKeepsItsPlaceUntilItCanBeCopied(inLedger: Bool) async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original), path = try LampSyncFolderLayout.deckPath(deckID: deck.id)
            func file(_ client: Client, _ id: String) -> URL {
                LampPresentationDeckStore(rootURL: client.library.rootURL).deckFileURL(for: id)
            }
            let readable = try Data(contentsOf: file(a, deck.id))
            func later(_ id: String) throws -> Data {
                var object = try #require(try JSONSerialization.jsonObject(with: readable) as? [String: Any])
                object["id"] = id
                object["slides"] = "in a later form"
                return try JSONSerialization.data(withJSONObject: object)
            }
            let unread = try later(deck.id)
            try unread.write(to: file(a, deck.id))
            try await pass(a)
            try await pass(b)
            try #require(try Data(contentsOf: file(b, deck.id)) == unread)
            let new = try await rescue(a, b)
            if inLedger {
                try FileManager.default.removeItem(at: file(b, deck.id))
                try LampPresentationDeckSync.recordDeletion(
                    of: deck.id, in: b.library.rootURL, at: Date(timeIntervalSince1970: 3_900_000_000))
                try await pass(b)
            } else {
                var bundle = try LampSyncSettingsBundle.decode(try #require(a.store.body(at: LampSyncSettingsStore.path)))
                bundle.manifest = try bundle.manifest.removing(path, at: Self.later, revision: bundle.manifest.entry(at: path)?.revision)
                _ = try await a.store.write(bundle.encoded(), to: LampSyncSettingsStore.path, condition: .unconditional)
            }
            try #require(try manifest(a).entry(at: path)?.isMember == false)
            for _ in 0..<2 {
                try await pass(a)
                #expect((try? Data(contentsOf: file(a, deck.id))) == unread)
                #expect(try await links(a).map(\.complete) == [false])
            }
            // Lamp is updated, and reads it.
            try readable.write(to: file(a, deck.id))
            try await copy(a)
            #expect(try decks(a).contains { $0.writingID == new })
            #expect(try await links(a).map(\.complete) == [true])
            // The first complete copy counts, whatever comes later.
            try later("another").write(to: file(a, "another"))
            try await copy(a)
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    @Test(.enabled(if: getuid() != 0)) func aDeckThatCannotBeOpenedIsCopiedLater() async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original), other = try self.deck(a, "Dusk slides")
            _ = try agentDeck(a, deck)
            let new = try await rescue(a, b), store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            let agents = workspace(a, new).appendingPathComponent(LampAgentDeckFiles.deck)
            // The agent's deck waits for the library's own copy of it, not
            // for a deck that has nothing to do with it.
            for (blocked, copied) in [(deck, other), (other, deck)] {
                let file = store.deckFileURL(for: blocked.id), path = try LampSyncFolderLayout.deckPath(deckID: blocked.id)
                chmod(file.path, 0)
                _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: Self.nobody)
                #expect(a.lastOutcome?.failures == ["\(path): its file could not be read"])
                chmod(file.path, 0o644)
                #expect(try store.deck(id: LampWorkspaceCopies.copiedDeckID(copied.id, to: new))?.title == copied.title)
                #expect(FileManager.default.fileExists(atPath: agents.path) == (blocked.id == other.id))
                #expect(try await links(a).map(\.complete) == [false])
                if blocked.id == deck.id {
                    #expect(try store.deck(id: LampWorkspaceCopies.copiedDeckID(deck.id, to: new)) == nil)
                }
            }
            try await copy(a)
            #expect(try decks(a).filter { $0.writingID == new }.count == 2)
            #expect(try await links(a).map(\.complete) == [true])
        }
    }

    /// The number is one that only the reader of a deck's known fields passes.
    @Test func aDeckWhoseIDCannotBeRewrittenIsNotCopied() async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original), store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            let file = store.deckFileURL(for: deck.id), agents = try agentDeck(a, deck).appendingPathComponent(LampAgentDeckFiles.deck)
            let readable = try Data(contentsOf: file)
            let odd = Data(#"{"later":1e999,"#.utf8) + readable.drop { $0 != UInt8(ascii: "{") }.dropFirst()
            try #require(LampPresentationDeckStore.decode(odd).id == deck.id)
            try #require((try? JSONSerialization.jsonObject(with: odd)) == nil)
            let new = try await rescue(a, b)
            for file in [file, agents] { try odd.write(to: file) }
            try await copy(a)
            #expect(try decks(a).map(\.id) == [deck.id])
            #expect(!FileManager.default.fileExists(atPath: store.deckFileURL(for: LampWorkspaceCopies.copiedDeckID(deck.id, to: new)).path))
            #expect(!FileManager.default.fileExists(atPath: workspace(a, new).appendingPathComponent(LampAgentDeckFiles.deck).path))
            #expect(try await links(a).map(\.complete) == [false])
            // With the library's copy made, the agent's own still waits.
            try readable.write(to: file)
            try await copy(a)
            #expect(try decks(a).count == 2)
            #expect(!FileManager.default.fileExists(atPath: workspace(a, new).appendingPathComponent(LampAgentDeckFiles.deck).path))
            #expect(try await links(a).map(\.complete) == [false])
        }
    }

    @Test func aCopiedDeckKeepsWhatThisLampDoesNotKnow() async throws {
        try await withMacs { a, b, _, original in
            let deck = try #require(original), store = LampPresentationDeckStore(rootURL: a.library.rootURL)
            var object = try #require(try JSONSerialization.jsonObject(
                with: Data(contentsOf: store.deckFileURL(for: deck.id))) as? [String: Any])
            object["later"] = ["ratio": 0.35, "whole": 1.0, "count": 9_007_199_254_740_993, "shown": true] as [String: Any]
            try JSONSerialization.data(withJSONObject: object).write(to: store.deckFileURL(for: deck.id))
            let new = try await rescue(a, b), id = LampWorkspaceCopies.copiedDeckID(deck.id, to: new)
            var copies: [Data] = []
            // The second is made after a quit before the first was recorded.
            for quits in [true, false] {
                try? await LampWorkspaceCopies.$afterPlacing.withValue({
                    if quits, $0.hasPrefix("decks/") { throw CancellationError() }
                }) { try await self.copy(a) }
                copies.append(try Data(contentsOf: store.deckFileURL(for: id)))
                if quits { try FileManager.default.removeItem(at: store.deckFileURL(for: id)) }
            }
            #expect(copies[0] == copies[1])
            object["id"] = id
            object["source"] = ["kind": "writing", "id": new]
            #expect(try JSONSerialization.jsonObject(with: copies[0]) as? NSDictionary == object as NSDictionary)
        }
    }

    @Test func theCopyOfADeckOutlivesTheSweepOfTheOldOne() async throws {
        try await withMacs { a, b, _, original in
            let new = try await rescue(a, b)
            // The other Mac says the writing itself went, not only its module.
            try await b.library.mergePersonalDeletionLedger(deletion())
            try await settle(b, a)
            let c = try Client(sharing: a.store)
            defer { c.remove() }
            try await settle(c, a, b, rounds: 2)
            for client in [a, b, c] {
                #expect(try decks(client).map(\.writingID) == [new])
                #expect(try decks(client).map(\.slides) == [original?.slides])
            }
        }
    }

    // MARK: Marks

    /// The move queues the removal of the old marks, and only then does the
    /// pass that rescued the writing send them. The date says so.
    @Test func proseMarksSentInTheRescuingPassDoNotStayUnderTheOldID() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let reviews = LampWritingReviewStore(rootURL: a.library.rootURL)
            try reviews.save(LampWritingReview(writingID: Self.old).markingAssistantChange(
                from: "The fox.", to: "The red fox.", at: Date(timeIntervalSince1970: 1_000)))
            let path = try LampSyncFolderLayout.writingReviewPath(writingID: Self.old)
            try await save(a, "Unsent")
            try await deleteModule(b)
            try await pass(a)
            let new = try #require(a.lastResult?.rescued.first?.writingIDs.first)
            let sent = try #require(try manifest(a).entry(at: path)?.presentSince)
            try #require(try manifest(a).entry(at: path)?.isMember == true)
            try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { removals in
                try #require(removals.removedAt[path] != nil)
                removals.forget([path])
                removals.record(path, at: sent - 8)
            }
            let moved = try await pass(a)
            #expect(moved.tombstoned.contains(path))
            #expect(try manifest(a).entry(at: path)?.isMember == false)
            let after = try await pass(a)
            #expect(!after.installed.contains(path) && after.uploaded.isEmpty)
            #expect(try reviews.reviewed().map(\.writingID) == [new])
            try await settle(a, b)
            for client in [a, b] {
                let marked = try LampWritingReviewStore(rootURL: client.library.rootURL).reviewed()
                #expect(marked.map(\.writingID) == [new])
            }
        }
    }
}
