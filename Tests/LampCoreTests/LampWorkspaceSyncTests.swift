import Foundation
import LampCore
import LampModuleKit
import Testing

struct LampWorkspaceSyncTests {
    /// The per-file sync publishes writing workspaces under
    /// `Workspaces/Writing`, and takes them in from there; a backup keeps
    /// `Workspaces/Devotionals`, which every backup already made holds.
    @Test func aWorkspaceTravelsUnderEachLayoutsOwnFolder() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-workspace-folders-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let workspace = source.appendingPathComponent("AgentWorkspaces/Writing/talk", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("Outline".utf8).write(to: workspace.appendingPathComponent("outline.md"))

        let perFile = root.appendingPathComponent("PerFile", isDirectory: true)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: source, to: perFile, writingFolder: .perFile)
        #expect(FileManager.default.fileExists(atPath: perFile.appendingPathComponent("Workspaces/Writing/talk/Documents/outline.md").path))
        #expect(!FileManager.default.fileExists(atPath: perFile.appendingPathComponent("Workspaces/Devotionals").path))

        let backup = root.appendingPathComponent("Backup", isDirectory: true)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: source, to: backup)
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Workspaces/Devotionals/talk/Documents/outline.md").path))

        let destination = root.appendingPathComponent("Destination", isDirectory: true)
        try await LampWorkspaceSync.importPortableWorkspaces(from: perFile, into: destination, writingFolder: .perFile)
        #expect(try String(
            contentsOf: destination.appendingPathComponent("AgentWorkspaces/Writing/talk/outline.md"), encoding: .utf8
        ) == "Outline")
    }

    @Test func exportsAndImportsPortableWorkspaceContent() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-workspace-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceLibrary = root.appendingPathComponent("Source Library", isDirectory: true)
        let workspace = sourceLibrary
            .appendingPathComponent("AgentWorkspaces/Writing/talk-123", isDirectory: true)
        let context = workspace.appendingPathComponent("context/Research", isDirectory: true)
        let customSkill = workspace.appendingPathComponent(
            ".agents/skills/series-planner/references",
            isDirectory: true
        )
        let bundledSkill = workspace.appendingPathComponent(
            ".agents/skills/build-lamp-deck",
            isDirectory: true
        )
        let revisions = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        for directory in [workspace, context, customSkill, bundledSkill, revisions] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        try Data("Outline".utf8).write(to: workspace.appendingPathComponent("outline.md"))
        try Data("Series notes".utf8).write(to: workspace.appendingPathComponent("series.txt"))
        try Data("Primary prose".utf8).write(to: workspace.appendingPathComponent("draft.md"))
        try Data("Generated context".utf8).write(
            to: workspace.appendingPathComponent("DEVOTIONAL_CONTEXT.md")
        )
        try Data("Generated instructions".utf8).write(to: workspace.appendingPathComponent("AGENTS.md"))
        try Data("Generated provider config".utf8).write(to: workspace.appendingPathComponent(".mcp.json"))
        try Data("Source material".utf8).write(to: context.appendingPathComponent("source.pdf"))
        try Data("Skill".utf8).write(
            to: customSkill.deletingLastPathComponent().appendingPathComponent("SKILL.md")
        )
        try Data("Reference".utf8).write(to: customSkill.appendingPathComponent("format.md"))
        try Data("Bundled".utf8).write(to: bundledSkill.appendingPathComponent("SKILL.md"))
        try Data("Revision".utf8).write(to: revisions.appendingPathComponent("123.json"))
        try Data("Internal state".utf8).write(
            to: revisions.deletingLastPathComponent().appendingPathComponent("draft-sync.json")
        )

        let backup = root.appendingPathComponent("Backup", isDirectory: true)
        try await LampWorkspaceSync.prepareLibraryForSync(at: sourceLibrary)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: sourceLibrary, to: backup)
        let portableWorkspace = backup.appendingPathComponent(
            "Workspaces/Devotionals/talk-123",
            isDirectory: true
        )
        #expect(try String(
            contentsOf: portableWorkspace.appendingPathComponent("Documents/outline.md"),
            encoding: .utf8
        ) == "Outline")
        #expect(try String(
            contentsOf: portableWorkspace.appendingPathComponent("Context/Research/source.pdf"),
            encoding: .utf8
        ) == "Source material")
        #expect(try String(
            contentsOf: backup.appendingPathComponent("Workspaces/Skills/series-planner/SKILL.md"),
            encoding: .utf8
        ) == "Skill")
        let exportedSelection = try JSONDecoder().decode(
            LampWorkspaceSkillSelection.self,
            from: Data(contentsOf: portableWorkspace.appendingPathComponent("EnabledSkills.json"))
        )
        #expect(exportedSelection.names == ["series-planner"])
        #expect(try String(
            contentsOf: portableWorkspace.appendingPathComponent("Revisions/123.json"),
            encoding: .utf8
        ) == "Revision")
        #expect(!FileManager.default.fileExists(
            atPath: portableWorkspace.appendingPathComponent("Documents/draft.md").path
        ))
        #expect(!FileManager.default.fileExists(
            atPath: portableWorkspace.appendingPathComponent("Documents/AGENTS.md").path
        ))
        #expect(!FileManager.default.fileExists(
            atPath: backup.appendingPathComponent("Workspaces/Skills/build-lamp-deck/SKILL.md").path
        ))
        #expect(!FileManager.default.fileExists(
            atPath: portableWorkspace.appendingPathComponent("Revisions/draft-sync.json").path
        ))

        // The portable names are intentionally non-hidden so the WebDAV archive
        // includes canonical skills and revisions.
        let archivedPaths = try LampSyncArchive.create(from: backup).entries.map(\.path)
        #expect(archivedPaths.contains("Workspaces/Skills/series-planner/SKILL.md"))
        #expect(archivedPaths.contains("Workspaces/Devotionals/talk-123/EnabledSkills.json"))
        #expect(archivedPaths.contains("Workspaces/Devotionals/talk-123/Revisions/123.json"))

        let destinationLibrary = root.appendingPathComponent("Destination Library", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationLibrary, withIntermediateDirectories: true)
        try await LampWorkspaceSync.importPortableWorkspaces(from: backup, into: destinationLibrary)
        let importedWorkspace = destinationLibrary.appendingPathComponent(
            "AgentWorkspaces/Writing/talk-123",
            isDirectory: true
        )
        #expect(try String(
            contentsOf: importedWorkspace.appendingPathComponent("outline.md"),
            encoding: .utf8
        ) == "Outline")
        #expect(try String(
            contentsOf: importedWorkspace.appendingPathComponent("context/Research/source.pdf"),
            encoding: .utf8
        ) == "Source material")
        #expect(try String(
            contentsOf: importedWorkspace.appendingPathComponent(
                ".agents/skills/series-planner/references/format.md"
            ),
            encoding: .utf8
        ) == "Reference")
        #expect(try String(
            contentsOf: importedWorkspace.appendingPathComponent(".lamp/revisions/123.json"),
            encoding: .utf8
        ) == "Revision")
        #expect(!FileManager.default.fileExists(
            atPath: importedWorkspace.appendingPathComponent("draft.md").path
        ))
        #expect(try String(
            contentsOf: importedWorkspace.appendingPathComponent(
                ".claude/skills/series-planner/references/format.md"
            ),
            encoding: .utf8
        ) == "Reference")
        #expect(try String(
            contentsOf: destinationLibrary.appendingPathComponent(
                "AgentSkills/series-planner/SKILL.md"
            ),
            encoding: .utf8
        ) == "Skill")
    }

    @Test func workspaceImportUsesNewestFileAndConvergesEqualTimestamps() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-workspace-merge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let backupDocuments = root.appendingPathComponent(
            "Backup/Workspaces/Devotionals/talk-123/Documents",
            isDirectory: true
        )
        let localWorkspace = root.appendingPathComponent(
            "Library/AgentWorkspaces/Writing/talk-123",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: backupDocuments, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: localWorkspace, withIntermediateDirectories: true)

        let remoteWins = backupDocuments.appendingPathComponent("remote-wins.md")
        let localRemoteWins = localWorkspace.appendingPathComponent("remote-wins.md")
        let localWins = backupDocuments.appendingPathComponent("local-wins.md")
        let localLocalWins = localWorkspace.appendingPathComponent("local-wins.md")
        let tied = backupDocuments.appendingPathComponent("tied.md")
        let localTied = localWorkspace.appendingPathComponent("tied.md")
        try Data("remote newer".utf8).write(to: remoteWins)
        try Data("local older".utf8).write(to: localRemoteWins)
        try Data("remote older".utf8).write(to: localWins)
        try Data("local newer".utf8).write(to: localLocalWins)
        try Data("zeta".utf8).write(to: tied)
        try Data("alpha".utf8).write(to: localTied)

        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let new = old.addingTimeInterval(60)
        try FileManager.default.setAttributes([.modificationDate: new], ofItemAtPath: remoteWins.path)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: localRemoteWins.path)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: localWins.path)
        try FileManager.default.setAttributes([.modificationDate: new], ofItemAtPath: localLocalWins.path)
        try FileManager.default.setAttributes([.modificationDate: new], ofItemAtPath: tied.path)
        try FileManager.default.setAttributes([.modificationDate: new], ofItemAtPath: localTied.path)

        try await LampWorkspaceSync.importPortableWorkspaces(
            from: root.appendingPathComponent("Backup", isDirectory: true),
            into: root.appendingPathComponent("Library", isDirectory: true)
        )
        #expect(try String(contentsOf: localRemoteWins, encoding: .utf8) == "remote newer")
        #expect(try String(contentsOf: localLocalWins, encoding: .utf8) == "local newer")
        #expect(try String(contentsOf: localTied, encoding: .utf8) == "zeta")
    }

    @Test func importsLegacyPerWorkspaceSkillsIntoTheSharedCatalog() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-legacy-skills-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacySkill = root.appendingPathComponent(
            "Backup/Workspaces/Devotionals/talk-123/Skills/lesson-builder",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: legacySkill, withIntermediateDirectories: true)
        try """
        ---
        name: lesson-builder
        description: "Builds lessons"
        ---

        Build a lesson.
        """.write(
            to: legacySkill.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let library = root.appendingPathComponent("Library", isDirectory: true)
        try await LampWorkspaceSync.importPortableWorkspaces(
            from: root.appendingPathComponent("Backup", isDirectory: true),
            into: library
        )

        let workspace = library.appendingPathComponent(
            "AgentWorkspaces/Writing/talk-123",
            isDirectory: true
        )
        #expect(FileManager.default.fileExists(
            atPath: library.appendingPathComponent("AgentSkills/lesson-builder/SKILL.md").path
        ))
        #expect(FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent(
                ".agents/skills/lesson-builder/SKILL.md"
            ).path
        ))
        #expect(try await LampWorkspaceSkillStore.enabledSkillNames(
            in: workspace,
            libraryRootURL: library
        ) == Set(["lesson-builder"]))
    }

    private func library() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-retired-\(UUID().uuidString)")
    }

    private func workspaceURL(in library: URL, named name: String) throws -> URL {
        let url = LampWritingWorkspace.root(libraryRootURL: library, fileManager: .default)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The list is local state and must never be published: it lives in
    /// `.lamp`, where only `revisions/` is carried out.
    @Test func keepsTheListOutOfWhatSyncCarries() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace, createdAt: start
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A B", after: "A B C",
            in: workspace, createdAt: start.addingTimeInterval(60)
        )
        try #require(FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent(".lamp/retired-revisions.json").path
        ))

        let exported = root.appendingPathComponent("Exported", isDirectory: true)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: root, to: exported)

        let published = FileManager.default.enumerator(at: exported, includingPropertiesForKeys: nil)
        var names: [String] = []
        while case let url as URL = published?.nextObject() { names.append(url.lastPathComponent) }
        #expect(!names.contains("retired-revisions.json"))
    }
}

/// Two libraries standing in for two Macs, exchanging workspaces through a
/// portable backup the way a sync folder does.
struct LampWorkspaceConversationAndHistorySyncTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-conversation-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func workspace(in library: URL) throws -> URL {
        let workspace = library.appendingPathComponent(
            "AgentWorkspaces/Writing/talk-123",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        return workspace
    }

    @Test func conversationsTravelAndTheirSessionsStayWithTheirMac() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = root.appendingPathComponent("Mac A", isDirectory: true)
        let macB = root.appendingPathComponent("Mac B", isDirectory: true)
        let backup = root.appendingPathComponent("Backup", isDirectory: true)

        // Written before ownership was recorded, so it carries no install.
        let transcript = LampAgentChatTranscript(
            sessionID: "claude-session",
            messages: [LampAgentChatTranscript.Message(role: .user, text: "Tighten the opening", date: base)]
        )
        try LampAgentChatTranscriptStore.save(transcript, providerID: "claude", in: try workspace(in: macA))

        try await LampWorkspaceSync.exportPortableWorkspaces(from: macA, to: backup, installID: "mac-a")
        // The sync archive leaves out hidden paths; the transcript has to be
        // under a visible name to reach the other Mac at all.
        let archived = try LampSyncArchive.create(from: backup).entries.map(\.path)
        #expect(archived.contains("Workspaces/Devotionals/talk-123/Conversations/native-chat-claude.json"))

        _ = try workspace(in: macB)
        try await LampWorkspaceSync.importPortableWorkspaces(from: backup, into: macB)

        let arrived = LampAgentChatTranscriptStore.load(providerID: "claude", in: try workspace(in: macB))
        #expect(arrived.messages.map(\.text) == ["Tighten the opening"])
        #expect(arrived.sessionInstallID == "mac-a")
        #expect(arrived.resumableSessionID(forInstall: "mac-b") == nil)
        #expect(arrived.resumableSessionID(forInstall: "mac-a") == "claude-session")
    }

    @Test func conversationsContinuedOnBothMacsAreReconciledNotOverwritten() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = root.appendingPathComponent("Mac A", isDirectory: true)
        let macB = root.appendingPathComponent("Mac B", isDirectory: true)
        let backup = root.appendingPathComponent("Backup", isDirectory: true)
        let conversation = UUID()
        let shared = LampAgentChatTranscript.Message(role: .user, text: "shared", date: base)

        try LampAgentChatTranscriptStore.save(
            LampAgentChatTranscript(
                conversationID: conversation, sessionID: "a", sessionInstallID: "mac-a",
                messages: [shared, .init(role: .user, text: "from a", date: base.addingTimeInterval(20))]
            ),
            providerID: "codex",
            in: try workspace(in: macA)
        )
        try LampAgentChatTranscriptStore.save(
            LampAgentChatTranscript(
                conversationID: conversation, sessionID: "b", sessionInstallID: "mac-b",
                messages: [shared, .init(role: .user, text: "from b", date: base.addingTimeInterval(10))]
            ),
            providerID: "codex",
            in: try workspace(in: macB)
        )

        try await LampWorkspaceSync.exportPortableWorkspaces(from: macA, to: backup, installID: "mac-a")
        try await LampWorkspaceSync.importPortableWorkspaces(from: backup, into: macB)

        let merged = LampAgentChatTranscriptStore.load(providerID: "codex", in: try workspace(in: macB))
        #expect(merged.messages.map(\.text) == ["shared", "from b", "from a"])
        #expect(merged.sessionID == nil)
    }

    // The old raw-value decoder rejects an entire file for a new kind.
    // These are the fields that reader used for the single edits below.
    private struct LegacyEdit: Decodable {
        enum Kind: String, Decodable { case agentEdit, userEdit, restoration }
        let id: UUID
        let kind: Kind
        let createdAt: Date
        let documentPath: String?
        let beforeMarkdown: String
        let afterMarkdown: String

        var revision: LampDevotionalAgentRevision {
            LampDevotionalAgentRevision(
                id: id, createdAt: createdAt, kind: LampDevotionalAgentRevisionKind(rawValue: kind.rawValue)!,
                documentPath: documentPath, beforeMarkdown: beforeMarkdown, afterMarkdown: afterMarkdown
            )
        }
    }

    @Test func protectedHistorySurvivesAnOlderCompactorAndWorkspaceSync() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Source")
        let older = root.appendingPathComponent("Older")
        let destination = root.appendingPathComponent("Destination")
        let folder = try workspace(in: source)
        let event = UUID()
        try LampDevotionalAgentRevisionStore.record(
            kind: .incomingChange, before: "A", after: "B", eventID: event, in: folder, createdAt: base
        )
        let name = "\(Int64(base.timeIntervalSince1970 * 1000))-\(event.uuidString).json"
        let path = ".lamp/revisions/" + name
        let original = try Data(contentsOf: folder.appendingPathComponent(path))

        func transfer(_ from: URL, to target: URL) async throws {
            let backup = root.appendingPathComponent(UUID().uuidString)
            try await LampWorkspaceSync.exportPortableWorkspaces(from: from, to: backup, installID: "mac")
            try await LampWorkspaceSync.importPortableWorkspaces(from: backup, into: target)
        }
        try await transfer(source, to: older)
        let other = try workspace(in: older)
        let directory = other.appendingPathComponent(".lamp/revisions")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        for index in 0..<2 {
            let edit = LampDevotionalAgentRevision(
                createdAt: base.addingTimeInterval(Double(index + 1)), kind: .userEdit,
                beforeMarkdown: "typing \(index)", afterMarkdown: "typing \(index + 1)"
            )
            try encoder.encode(edit).write(to: directory.appendingPathComponent(edit.id.uuidString + ".json"))
        }
        // As in the old store, compact and retire only the decoded files.
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let readable = try files.compactMap { url -> (URL, LampDevotionalAgentRevision)? in
            let bytes = try Data(contentsOf: url)
            guard let edit = try? decoder.decode(LegacyEdit.self, from: bytes) else { return nil }
            return (url, edit.revision)
        }
        #expect(files.count == 3 && readable.count == 2)
        let kept = LampDevotionalAgentRevisionCompactor.compact(readable.map { $0.1 }, now: base.addingTimeInterval(3))
        #expect(kept.count == 1)
        for edit in kept {
            try encoder.encode(edit).write(to: directory.appendingPathComponent(edit.id.uuidString + ".json"))
        }
        for (url, edit) in readable where !kept.contains(where: { $0.id == edit.id }) {
            try FileManager.default.removeItem(at: url)
        }
        #expect(try Data(contentsOf: other.appendingPathComponent(path)) == original)
        try await transfer(older, to: destination)
        let reloaded = try workspace(in: destination)
        #expect(try Data(contentsOf: reloaded.appendingPathComponent(path)) == original)
        let history = try LampDevotionalAgentRevisionStore.revisions(in: reloaded)
        #expect(history.first { $0.id == event }?.afterMarkdown == "B")
        #expect(history.first { $0.kind == .userEdit }?.beforeMarkdown == "typing 0")
        #expect(history.first { $0.kind == .userEdit }?.afterMarkdown == "typing 2")
    }

    @Test func compactedHistoryStaysCompactedOnBothMacs() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let macA = root.appendingPathComponent("Mac A", isDirectory: true)
        let macB = root.appendingPathComponent("Mac B", isDirectory: true)
        let backup = root.appendingPathComponent("Backup", isDirectory: true)

        // Both Macs hold the same keystroke-level history from before
        // compaction existed — the case that grew one workspace to 32 MB.
        let originals = (0..<30).map { index in
            LampDevotionalAgentRevision(
                createdAt: base.addingTimeInterval(Double(index) * 5),
                kind: .userEdit,
                documentPath: "draft.md",
                beforeMarkdown: "draft \(index)",
                afterMarkdown: "draft \(index + 1)"
            )
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        for library in [macA, macB] {
            let directory = try workspace(in: library)
                .appendingPathComponent(".lamp/revisions", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for revision in originals {
                try encoder.encode(revision).write(
                    to: directory.appendingPathComponent("\(revision.id.uuidString).json")
                )
            }
        }

        // Mac A compacts and publishes; Mac B pulls. The union merge hands Mac B
        // the merged revision on top of its own thirty originals.
        try await LampWorkspaceSync.prepareLibraryForSync(at: macA)
        try await LampWorkspaceSync.exportPortableWorkspaces(from: macA, to: backup, installID: "mac-a")
        try await LampWorkspaceSync.importPortableWorkspaces(from: backup, into: macB)

        func revisionFiles(_ library: URL) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(
                at: try workspace(in: library).appendingPathComponent(".lamp/revisions", isDirectory: true),
                includingPropertiesForKeys: nil
            )
        }
        #expect(try revisionFiles(macA).count == 1)
        #expect(try revisionFiles(macB).count == 1)
        #expect(try revisionFiles(macA).map(\.lastPathComponent) == revisionFiles(macB).map(\.lastPathComponent))

        let history = try LampDevotionalAgentRevisionStore.revisions(in: try workspace(in: macB))
        #expect(history.count == 1)
        #expect(history.first?.beforeMarkdown == "draft 0")
        #expect(history.first?.afterMarkdown == "draft 30")
    }
}
