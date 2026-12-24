import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// What a writing that a deleted module left under a new ID is given of its
/// old workspace, here and on the devices that share its server.
@MainActor
struct LampRescuedWorkspaceTests {
    typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    nonisolated static let nobody: @MainActor @Sendable () -> Set<String> = { [] }
    nonisolated static let module = "Writing/study.lamp"
    nonisolated static let old = "original"
    /// After every save a test makes.
    nonisolated static let later: Int64 = 4_000_000_000_000

    // MARK: A Mac with a whole workspace

    func workspace(_ client: Client, _ id: String) -> URL {
        LampWritingWorkspace.url(libraryRootURL: client.library.rootURL, writingID: id)
    }

    func folder(_ id: String) -> String { LampWritingWorkspaceLayout.directoryName(for: id) }

    func member(_ id: String, _ rest: String) -> String {
        "\(LampSyncFolderLayout.writingWorkspacesDirectory)/\(folder(id))/\(rest)"
    }

    /// The paths the server's manifest counts under this writing's folder.
    func members(_ client: Client, _ id: String) throws -> Set<String> {
        let prefix = member(id, "")
        return Set(try manifest(client).members.map(\.path).filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) })
    }

    func manifest(_ client: Client) throws -> LampSyncLibraryManifest {
        let body = try #require(client.store.body(at: LampSyncSettingsStore.path))
        return try LampSyncSettingsBundle.decode(body).manifest
    }

    func sources(_ client: Client, _ id: String) -> [String: String] {
        let context = workspace(client, id).appendingPathComponent("context")
        let names = (FileManager.default.enumerator(atPath: context.path)?.allObjects as? [String]) ?? []
        var found: [String: String] = [:]
        for name in names where !name.hasPrefix(".") {
            if let data = try? Data(contentsOf: context.appendingPathComponent(name)) {
                found[name] = String(decoding: data, as: UTF8.self)
            }
        }
        return found
    }

    func chat(_ client: Client, _ id: String) -> LampAgentChatTranscript? {
        guard case .transcript(let chat) = LampAgentChatTranscriptStore.read(
            providerID: "claude", in: workspace(client, id)) else { return nil }
        return chat
    }

    func versions(_ client: Client, _ id: String) throws -> [String] {
        try LampDevotionalAgentRevisionStore.revisions(in: workspace(client, id)).map(\.afterMarkdown).sorted()
    }

    func decks(_ client: Client) throws -> [LampPresentationDeck] {
        try LampPresentationDeckStore(rootURL: client.library.rootURL).decks()
    }

    @LampWritingWorkspaceFiles
    static func off(_ workspace: URL) throws -> Set<String> {
        try LampWorkspaceSkillStore.builtInSkillsOff(in: workspace)
    }

    nonisolated static let skill = LampBundledSkills.table.first { $0.installsInWorkspace && $0.canBeTurnedOff }!.name

    @LampWritingWorkspaceFiles
    static func attach(_ text: String, as name: String, to workspace: URL, library: URL, scratch: URL) throws {
        let file = scratch.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        _ = try LampWorkspaceContextFileStore.addContextItem(from: file, to: workspace, libraryRootURL: library)
    }

    @LampWritingWorkspaceFiles
    static func turnSkill(on: Bool = false, _ workspace: URL, library: URL) throws {
        try LampWorkspaceSkillStore.setBuiltInSkill(skill, on: on, in: workspace, libraryRootURL: library)
    }

    func message(_ text: String, at second: TimeInterval) -> LampAgentChatTranscript.Message {
        .init(role: .user, text: text, date: Date(timeIntervalSince1970: second))
    }

    func attach(_ client: Client, _ text: String, as name: String, to id: String) async throws {
        try await Self.attach(text, as: name, to: workspace(client, id), library: client.library.rootURL,
                              scratch: client.root.appendingPathComponent("scratch"))
    }

    func deck(_ client: Client, _ title: String = "Dawn slides") throws -> LampPresentationDeck {
        let deck = LampPresentationDeck(title: title, source: .init(kind: .writing, id: Self.old), slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")])
        ])
        try LampPresentationDeckStore(rootURL: client.library.rootURL).save(deck)
        return deck
    }

    /// Everything a writing's workspace can hold.
    func furnish(_ client: Client) async throws -> (chat: LampAgentChatTranscript, deck: LampPresentationDeck) {
        let place = workspace(client, Self.old)
        try await attach(client, "Notes on dawn", as: "Notes.txt", to: Self.old)
        let transcript = LampAgentChatTranscript(
            conversationID: UUID(), startedAt: Date(timeIntervalSince1970: 1_000), sessionID: "ran in the old folder",
            messages: [message("What is dawn?", at: 1_001)])
        try LampAgentChatTranscriptStore.save(transcript, providerID: "claude", in: place)
        try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: UUID(), before: "One", after: "Two", in: place,
            createdAt: Date(timeIntervalSince1970: 2_000))
        try await Self.turnSkill(place, library: client.library.rootURL)
        return (transcript, try deck(client))
    }

    func save(_ client: Client, _ text: String) async throws {
        try await client.library.savePersonalDevotional(LampDevotional(
            id: Self.old, moduleID: "study", moduleName: "Study", title: "Dawn", content: text))
    }

    func draft(_ text: String = "After") -> LampDevotional {
        LampDevotional(id: Self.old, moduleID: "study", moduleName: "Study", title: "Dawn", content: text)
    }

    @discardableResult
    func pass(
        _ client: Client, open: (@MainActor @Sendable () -> Set<String>)? = nobody,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> LampSyncBundlePass.Outcome {
        _ = try await client.pass(syncsWorkspaceFiles: true, openWritings: open)
        let outcome = try #require(client.lastOutcome)
        #expect(outcome.failures == [], sourceLocation: sourceLocation)
        return outcome
    }

    /// Two Macs that agree on a writing in a module, and its workspace.
    func withMacs(
        moving: Bool = true, furnished: Bool = true, store: LampSyncLibraryPassInstallChecksTests.MemoryStore = .init(),
        _ body: (Client, Client, LampAgentChatTranscript?, LampPresentationDeck?) async throws -> Void
    ) async throws {
        let a = try Client(sharing: store, movesWritingFiles: moving)
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        try await a.library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1_000)
        try await save(a, "Before")
        let made = furnished ? try await furnish(a) : nil
        try await pass(a)
        try await pass(b)
        try await pass(a)
        try await body(a, b, made?.chat, made?.deck)
    }

    /// The other Mac deletes the module. This one had an edit it never sent.
    func deleteModule(_ remote: Client) async throws {
        try await remote.library.remove(moduleID: "study")
        try LampSyncRemovedModules.update(inLibraryAt: remote.library.rootURL) { $0.record(Self.module, at: Self.later) }
        try await pass(remote)
        try #require(remote.lastOutcome?.tombstoned.contains(Self.module) == true)
    }

    /// Rescues the writing in a pass, and answers its new ID.
    func rescue(_ a: Client, _ b: Client, open: (@MainActor @Sendable () -> Set<String>)? = nobody) async throws -> String {
        try await save(a, "Unsent")
        try await deleteModule(b)
        try await pass(a, open: open)
        return try #require(a.lastResult?.rescued.first?.writingIDs.first)
    }

    func settle(_ clients: Client..., rounds: Int = 4, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<rounds { for client in clients { try await pass(client, sourceLocation: sourceLocation) } }
    }

    // MARK: The copy

    /// Everything in a folder, by its path there.
    func contents(_ folder: URL) -> [String: Data] {
        var found: [String: Data] = [:]
        for name in (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [] {
            let file = folder.appendingPathComponent(name)
            if (try? FileManager.default.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType == .typeRegular {
                found[name] = try? Data(contentsOf: file)
            }
        }
        return found
    }

    /// Every path a pass did something about.
    func touched(_ outcome: LampSyncBundlePass.Outcome) -> Set<String> {
        Set(outcome.installed + outcome.reconciled + outcome.uploaded + outcome.deletedLocally + outcome.tombstoned
            + outcome.reaped + outcome.deferred + outcome.fetchedAgain + outcome.changedDuringPass + outcome.withheld)
    }

    /// The manifest's word on every path of a workspace that no released
    /// step moves, with the bytes the server has there.
    func server(_ client: Client, _ paths: Set<String>) throws -> [String: String] {
        let manifest = try manifest(client)
        return Dictionary(uniqueKeysWithValues: paths.map { path in
            let entry = manifest.entry(at: path)
            return (path, "\(entry?.isMember == true) \(entry?.revision ?? "") \(client.store.body(at: path)?.count ?? -1)")
        })
    }

    @Test func aRescuedWritingGetsACopyAndTheThirdPassIsIdle() async throws {
        try await withMacs { a, b, talk, original in
            _ = try agentDeck(a, try #require(original))
            try Data("one,two".utf8).write(to: workspace(a, Self.old).appendingPathComponent("Table.csv"))
            let prefix = member(Self.old, ""), deck = try LampSyncFolderLayout.deckPath(deckID: #require(original?.id))
            let paths = Set(try manifest(a).members.map(\.path).filter {
                $0.hasPrefix(prefix) && !$0.hasPrefix(prefix + "Documents/")
            }).union([deck])
            try #require(paths.count >= 5)
            let folder = contents(workspace(a, Self.old)), sent = try server(a, paths)
            let new = try await rescue(a, b)
            var outcomes: [LampSyncBundlePass.Outcome] = []
            for _ in 0..<3 { for client in [a, b] { outcomes.append(try await pass(client)) } }
            for client in [a, b] {
                #expect(sources(client, new) == ["Notes.txt": "Notes on dawn"])
                #expect(chat(client, new)?.messages == talk?.messages)
                #expect(try versions(client, new) == ["Two"])
                #expect(try await Self.off(workspace(client, new)) == [Self.skill])
                #expect(try decks(client).contains { $0.writingID == new && $0.slides == original?.slides })
            }
            #expect(try Data(contentsOf: workspace(a, new).appendingPathComponent("Table.csv")) == Data("one,two".utf8))
            // The copy of a deck keeps its place in a list by date.
            let dates = try LampPresentationDeckSync.deckFiles(
                in: LampPresentationDeckStore(rootURL: a.library.rootURL).decksDirectoryURL, fileManager: .default)
            #expect(dates.count == 2 && abs(dates[0].modified.timeIntervalSince(dates[1].modified)) < 0.001)
            // Nothing under the old ID has changed, here or on the server.
            #expect(contents(workspace(a, Self.old)) == folder)
            #expect(try server(a, paths) == sent)
            for outcome in outcomes { #expect(touched(outcome).intersection(paths) == []) }
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt.isEmpty)
            #expect(try await links(a).allSatisfy(\.complete))
            for outcome in outcomes.suffix(2) { #expect(touched(outcome) == []) }
            for client in [a, b] {
                let before = contents(client.library.rootURL.appendingPathComponent("Workspaces"))
                try await pass(client)
                #expect(contents(client.library.rootURL.appendingPathComponent("Workspaces")) == before)
            }
        }
    }

    func links(_ client: Client) async throws -> [LampWorkspaceCopies.Link] {
        let db = try DatabaseQueue(path: client.library.rootURL.appendingPathComponent("UserData.sqlite").path)
        return try await db.read(LampWorkspaceCopies.links)
    }

    func agentDeck(_ client: Client, _ deck: LampPresentationDeck, imported: Bool = true) throws -> URL {
        let place = workspace(client, Self.old)
        var object = try #require(try JSONSerialization.jsonObject(
            with: LampPresentationDeckStore.encodedUnvalidated(deck)) as? [String: Any])
        object["later"] = ["kept": 0.35]
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: place.appendingPathComponent(LampAgentDeckFiles.deck))
        try Data(imported ? data : Data("{}".utf8)).write(to: place.appendingPathComponent(LampAgentDeckFiles.imported))
        try LampPresentationDeckStore.encodedUnvalidated(deck).write(to: place.appendingPathComponent(LampAgentDeckFiles.inLibrary))
        try Data("""
            {"deckID":"\(deck.id)","later":1,"lastImport":{"deckID":"\(deck.id)","at":"2026-12-23T00:00:00Z"},
            "message":"Imported Dawn into Slide Studio (\(deck.id).lampdeck)."}
            """.utf8).write(to: place.appendingPathComponent(LampAgentDeckFiles.status))
        return place
    }
}
