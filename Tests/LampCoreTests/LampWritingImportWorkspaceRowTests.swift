#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// A writing's documents and sources as a row of the import: planned
/// against a workspace, added only where nothing holds a name, reported
/// file by file, and undone only where the bytes are still those added.
/// The workspace is a stand-in here; the Mac's own is tested in the Mac's
/// suite. Every fixture is made up.
struct LampWritingImportWorkspaceRowTests {
    /// A workspace held in memory, by writing and folded name.
    actor Workspace: LampWritingImportWorkspace {
        struct Held: Equatable {
            let name: String
            var data: Data
        }

        nonisolated let refusal: String?
        nonisolated var workspaceRefusal: String? { refusal }
        var held: [String: [String: Held]] = [:]
        /// Names a source let go to the server holds, by writing.
        var offloaded: [String: Set<String>] = [:]
        var states = 0
        var calls: [String] = []

        init(refusal: String? = nil) { self.refusal = refusal }

        static func key(_ file: LampWritingImportWorkspaceFile.Kind, _ name: String) -> String {
            "\(file.rawValue)\u{0}" + name.precomposedStringWithCanonicalMapping.lowercased()
        }

        func put(_ text: String, kind: LampWritingImportWorkspaceFile.Kind, name: String, writingID: String) {
            held[writingID, default: [:]][Self.key(kind, name)] = Held(name: name, data: Data(text.utf8))
        }

        var removalsFail = false
        func failRemovals() { removalsFail = true }

        func letGoDocument(_ name: String, writingID: String) {
            held[writingID]?[Self.key(.document, name)] = nil
        }

        func letGo(_ name: String, writingID: String) {
            held[writingID]?[Self.key(.source, name)] = nil
            offloaded[writingID, default: []].insert(Self.key(.source, name))
        }

        func data(_ kind: LampWritingImportWorkspaceFile.Kind, _ name: String, writingID: String) -> Data? {
            held[writingID]?[Self.key(kind, name)]?.data
        }

        func workspaceState(of file: LampWritingImportWorkspaceFile, writingID: String) throws -> LampWritingImportWorkspaceState {
            states += 1
            let key = Self.key(file.kind, file.name)
            if offloaded[writingID]?.contains(key) == true { return .taken("Held by a source on the server.") }
            guard let there = held[writingID]?[key] else { return .free }
            return LampWritingImport.fingerprint(there.data) == file.digest ? .sameBytes : .taken("A different file is there.")
        }

        func addImportedWorkspaceFile(_ file: LampWritingImportWorkspaceFile, writingID: String) throws -> LampWritingImportWorkspaceAddition {
            calls.append("add \(file.name)")
            let key = Self.key(file.kind, file.name)
            if let there = held[writingID]?[key] {
                return LampWritingImport.fingerprint(there.data) == file.digest ? .alreadyThere : .nameTaken("A different file is there.")
            }
            let data: Data
            do {
                data = try file.readContents()
            } catch LampWritingImportWorkspaceFiles.ReadError.tooLarge {
                return .tooLarge("It grew past its limit.")
            }
            guard LampWritingImport.fingerprint(data) == file.digest else {
                throw LampLibraryError.invalidPersonalContent("\(file.name) changed after the plan.")
            }
            held[writingID, default: [:]][key] = Held(name: file.name, data: data)
            return .added(placedAs: file.name)
        }

        func removeImportedWorkspaceFile(_ file: LampWritingImportUndo.WorkspaceFile) throws -> LampWritingImportWorkspaceRemoval {
            calls.append("remove \(file.name)")
            if removalsFail { throw LampLibraryError.invalidPersonalContent("The disk is full.") }
            let key = Self.key(file.kind, file.name)
            if offloaded[file.writingID]?.contains(key) == true { return .notHere }
            guard let there = held[file.writingID]?[key] else { return .gone }
            guard LampWritingImport.fingerprint(there.data) == file.digest else { return .changed }
            held[file.writingID]?[key] = nil
            return .removed
        }

        func workspaceHoldsFiles(writingID: String) throws -> Bool {
            calls.append("holds \(writingID)")
            return !(held[writingID] ?? [:]).isEmpty || !(offloaded[writingID] ?? []).isEmpty
        }
    }

    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-import-workspace-rows-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root.resolvingSymlinksInPath()
    }

    private func write(_ text: String, to path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private let talk = "---\nid: days-of-noah\ntitle: The Days of Noah\nlastModified: 2026-01-02T10:00:00Z\n---\n\nAs it was in the days of Noah.\n"

    /// A folder with one talk, its outline and two sources, named by a
    /// manifest.
    private func bundle(in root: URL, extraSources: String = "") throws -> URL {
        let folder = root.appendingPathComponent("talks", isDirectory: true)
        try write(talk, to: "noah.md", in: folder)
        try write("# Outline\n\n1. The ark", to: "noah/outline.md", in: folder)
        try write("Flood narratives compared.", to: "noah/research/flood.txt", in: folder)
        try write("%PDF made up", to: "noah/research/ararat.pdf", in: folder)
        try write("""
            {"writings": [{"file": "noah.md",
              "documents": [{"file": "noah/outline.md"}],
              "sources": [{"folder": "noah/research"}\(extraSources)]}]}
            """, to: "lamp-import.json", in: folder)
        return folder
    }

    private func everything(_ plan: LampWritingImportPlan) -> Set<String> {
        Set(plan.items.map(\.id))
    }

    private struct ImportAheadOfSweep: LampWritingImportWorkspace {
        let store: LampWritingDocumentStore
        let resumeSweep: AsyncStream<Void>.Continuation
        var workspaceRefusal: String? { nil }

        func workspaceState(
            of file: LampWritingImportWorkspaceFile, writingID: String
        ) -> LampWritingImportWorkspaceState { .free }

        @LampWritingWorkspaceFiles
        func addImportedWorkspaceFile(
            _ file: LampWritingImportWorkspaceFile, writingID: String
        ) throws -> LampWritingImportWorkspaceAddition {
            // Release the sweep's hop while placement owns the actor.
            // It cannot enter until the file is in place.
            resumeSweep.finish()
            let bytes = try file.readContents()
            try #require(try store.write(bytes, writingID: writingID, name: file.name, replacing: nil))
            return .added(placedAs: file.name)
        }

        func removeImportedWorkspaceFile(
            _ file: LampWritingImportUndo.WorkspaceFile
        ) -> LampWritingImportWorkspaceRemoval { .gone }
        func workspaceHoldsFiles(writingID: String) -> Bool { false }
    }

    @Test func anImportAheadOfTheSweepKeepsItsDocuments() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let store = LampWritingDocumentStore(rootURL: root.appendingPathComponent("Documents"))
        let participant = RecordingParticipant(documentsRoot: store.rootURL)
        let folder = root.appendingPathComponent("talks")
        try write(talk, to: "noah.md", in: folder)
        try write("The ark", to: "outline.md", in: folder)
        try write("""
            {"writings":[{"file":"noah.md","documents":[{"file":"outline.md"}]}]}
            """, to: "lamp-import.json", in: folder)

        // The restored writing also protects the folded spelling. A newer
        // save elsewhere protects a writing whose body hasn't arrived here.
        let id = "days-of-noah"
        let ids = [id, id.uppercased(), "away", "gone"]
        var ledger = LampPersonalDeletionLedger()
        for key in ids { ledger.recordDeletion(.devotional, key, at: 2_000_000_000_000) }
        try await library.mergePersonalDeletionLedger(ledger)
        let prepared = try await LampSyncBundleLedgers.prepareContribution(from: library)
        let deleted = LampWritingReviewStore.deletedWritings(in: prepared.personal)
        try #require(deleted == Set(ids))
        let check = try await library.documentSweepCheck(for: deleted)
        let paths = try ids.map { try LampWritingWorkspaceLayout.documentPath(writingID: $0, name: "remote.md") }
        let members = Dictionary(uniqueKeysWithValues: paths.map { ($0, Int64(1)) })
        let (placement, resumeSweep) = AsyncStream<Void>.makeStream()
        defer { resumeSweep.finish() }
        let sweep = Task {
            for await _ in placement {}
            return try await LampSyncLibraryPass.sweepDocuments(for: participant, members: members, recheck: check)
        }

        ledger.recordPresence(.devotional, "away", at: 2_000_000_000_001)
        try await library.mergePersonalDeletionLedger(ledger)
        let workspace = ImportAheadOfSweep(store: store, resumeSweep: resumeSweep)
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        try #require(result.undo.workspaceFiles?.map(\.name) == ["outline.md"])
        let (_, deletions) = try await sweep.value
        #expect(try await library.personalDevotionalIDs() == [id])
        #expect(try store.documents(writingID: id).map(\.text) == ["The ark"])
        let gone = try LampWritingWorkspaceLayout.documentPath(writingID: "gone", name: "remote.md")
        #expect(Set(deletions.keys) == [gone])

        // The sweep spared the import, but a peer receiving its document
        // alongside the prepared deletion would sweep it all over again.
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: id, name: "outline.md")
        participant.candidates = try store.held().map { .init(path: $0.key, kind: .writingDocument, url: $0.value) }
        let remote = LampSyncLibraryPassInstallChecksTests.MemoryStore()
        let side = LampSyncLibrarySide(library: library, workspace: root, participant: participant) { _ in Data() }
        let pass = LampSyncBundlePass(store: remote, library: side, source: "test")
        var records = LampSyncFileRecords()
        func publish(_ contribution: LampSyncBundleLedgers.Contribution) async throws -> LampSyncSettingsBundle {
            let outcome = try await pass.run(gathering: {
                let candidates = try await participant.workspaceCandidates(stagingIn: root)
                var gathered = LampSyncBundlePass.Gathered()
                gathered.local = LampSyncLocalFiles.describe(candidates).files
                try #require(gathered.local.map(\.path) == [path])
                gathered.withholdDocuments(ofWritingsDeletedIn: contribution.personal)
                return gathered
            }, records: &records, contributing: { try contribution.apply(to: &$0) })
            try #require(outcome.failures.isEmpty)
            return try #require(outcome.written?.bundle)
        }

        let first = try await publish(prepared)
        let stale = try #require(LampSyncBundleLedgers.personalDeletions(in: first))
        #expect(LampWritingReviewStore.deletedWritings(in: stale).contains(id))
        #expect(first.manifest.entry(at: path) == nil)
        #expect(remote.body(at: path) == nil)
        #expect(records.record(path, in: "test") == nil)

        let next = try await publish(LampSyncBundleLedgers.prepareContribution(from: library))
        let current = try #require(LampSyncBundleLedgers.personalDeletions(in: next))
        #expect(!LampWritingReviewStore.deletedWritings(in: current).contains(id))
        #expect(next.manifest.entry(at: path)?.isMember == true)
        #expect(remote.body(at: path) == Data("The ark".utf8))
    }

    @Test func aWritingsFilesAreOneRowBesideItAndArriveWithIt() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()

        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(plan.items.map(\.kind) == [.writing, .workspace])
        let row = plan.items[1]
        #expect(row.id == plan.items[0].id + "#workspace")
        #expect(row.writingID == "days-of-noah")
        #expect(row.action == .create)
        #expect(row.importsByDefault)
        let summary = try #require(row.workspace)
        #expect(summary.files.map(\.plan) == [.add, .add, .add])
        #expect(summary.files.map(\.name) == ["outline.md", "research/ararat.pdf", "research/flood.txt"])
        #expect(summary.line.hasPrefix("1 document, 2 sources ("))
        #expect(summary.line.hasSuffix(") to add"))
        // Counted apart: the writing is the one new thing.
        #expect(plan.reviewSummary == "1 new \u{00B7} 1 with documents or sources to add")

        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        #expect(await workspace.data(.document, "outline.md", writingID: "days-of-noah") == Data("# Outline\n\n1. The ark".utf8))
        #expect(await workspace.data(.source, "research/flood.txt", writingID: "days-of-noah") == Data("Flood narratives compared.".utf8))
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.state == .imported)
        #expect(outcome.writingItemID == plan.items[0].id)
        #expect(outcome.reason == "Added 1 document and 2 sources to the writing\u{2019}s workspace.")
        #expect(outcome.workspace?.map(\.state) == [.added, .added, .added])
        // Out of the older lists of paths, which name writings and decks.
        #expect(result.imported.map(\.kind) == [.writing])
        #expect(result.undo.workspaceFiles?.map(\.name) == ["outline.md", "research/ararat.pdf", "research/flood.txt"])
        #expect(result.undo.workspaceFiles?.first?.digest == LampWritingImport.fingerprint(Data("# Outline\n\n1. The ark".utf8)))

        // Again: everything there, so nothing to tick and nothing written.
        let again = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(again.items.map(\.action) == [.unchanged, .unchanged])
        #expect(again.items[1].workspace?.files.map(\.plan) == [.alreadyThere, .alreadyThere, .alreadyThere])
        #expect(again.reviewSummary == "1 unchanged")
    }

    @Test func aNameAlreadyHeldIsLeftAloneEvenWhenItArrivesAfterThePlan() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        // The writer's own outline, of the same name in another case.
        await workspace.put("My own outline.", kind: .document, name: "Outline.md", writingID: "days-of-noah")

        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.action == .create)
        #expect(row.workspace?.files.first?.plan == .nameTaken)
        #expect(row.workspace?.line.contains("1 not added") == true)
        // A source made after the plan, under a name the plan saw free.
        await workspace.put("The writer's own notes.", kind: .source, name: "research/flood.txt", writingID: "days-of-noah")

        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        #expect(await workspace.data(.document, "outline.md", writingID: "days-of-noah") == Data("My own outline.".utf8))
        #expect(await workspace.data(.source, "research/flood.txt", writingID: "days-of-noah") == Data("The writer's own notes.".utf8))
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.workspace?.map(\.state) == [.nameTaken, .added, .nameTaken])
        #expect(outcome.reason.hasSuffix("Some files were not added; each says why."))
        #expect(result.undo.workspaceFiles?.map(\.name) == ["research/ararat.pdf"])
    }

    @Test func aRowWithNothingToAddButANameTakenIsRejectedAndTwoFilesLandingOnOneNameKeepTheFirst() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        // Both land as `flood.txt`.
        try write("Another flood.", to: "other/flood.txt", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        try write("""
            {"writings": [{"file": "noah.md",
              "sources": [{"file": "noah/research/flood.txt"}, {"file": "other/flood.txt"}]}]}
            """, to: "lamp-import.json", in: folder)
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.workspace?.files.map(\.plan) == [.add, .nameTaken])
        #expect(row.workspace?.files[1].reason?.contains("Another file of this import") == true)

        await workspace.put("Different.", kind: .source, name: "flood.txt", writingID: "days-of-noah")
        let taken = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let rejected = try #require(taken.items.first { $0.kind == .workspace })
        #expect(rejected.action == .rejected)
        #expect(!rejected.canImport)
    }

    @Test func thePhoneRefusesTheRowAndTheWritingStillComes() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await LampWritingImport.plan(
            LampWritingImport.files(at: folder), in: library, workspace: LampWritingImportNoWorkspace()
        )
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.action == .rejected)
        #expect(row.errors == ["Documents and sources are imported on the Mac."])
        #expect(row.workspace?.files.allSatisfy { $0.plan == .skipped } == true)
        let result = try await LampWritingImport.apply(
            plan, selecting: everything(plan), to: library, workspace: LampWritingImportNoWorkspace()
        )
        #expect(result.imported.map(\.kind) == [.writing])
        #expect(result.outcomes.first { $0.item.kind == .workspace }?.state == .rejected)
        #expect(plan.reviewSummary == "1 new \u{00B7} 1 with documents or sources that can\u{2019}t be added")
    }

    @Test func theRowGoesInOnlyBesideAWritingInTheLibraryChosenOrNot() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let row = try #require(plan.items.first { $0.kind == .workspace })

        // Its new writing left unticked: refused, and nothing placed.
        let alone = try await LampWritingImport.apply(plan, selecting: [row.id], to: library, workspace: workspace)
        let refused = try #require(alone.outcomes.first { $0.item.kind == .workspace })
        #expect(refused.state == .refused)
        #expect(refused.reason.hasPrefix("Its writing was left unticked and is not in Lamp"))
        #expect(refused.workspace?.map(\.state) == [.notAdded, .notAdded, .notAdded])
        #expect(await workspace.calls.isEmpty)
        #expect(alone.refused.isEmpty)

        // Once the writing is in the library, the row goes in on its own.
        try await library.applyWritingImport(plan, selecting: [plan.items[0].id])
        let later = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(later.items.map(\.action) == [.unchanged, .create])
        let result = try await LampWritingImport.apply(later, selecting: [later.items[1].id], to: library, workspace: workspace)
        #expect(result.outcomes.first { $0.item.kind == .workspace }?.state == .imported)
    }

    @Test func aRejectedWritingAnExportOfSeveralOrTooManyFilesRefuseTheRowWhole() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()

        let folder = try bundle(in: root)
        try write("---\ntitle: Empty\n---\n", to: "noah.md", in: folder)
        let empty = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(empty.items.map(\.action) == [.rejected, .rejected])
        #expect(empty.items[1].errors == ["Its writing cannot be imported, so neither can its documents and sources."])

        try write("# My Writing\n\n---\n\n## One\n\nFirst.\n\n---\n\n## Two\n\nSecond.\n", to: "noah.md", in: folder)
        let export = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(export.items.map(\.kind) == [.writing, .workspace, .writing])
        #expect(export.items[1].action == .rejected)
        #expect(export.items[1].errors.first?.hasPrefix("This file holds several writings") == true)

        try write(talk, to: "noah.md", in: folder)
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.sources = 1
        let over = try await LampWritingImport.plan(LampWritingImport.files(at: folder, limits: limits), in: library, workspace: workspace)
        #expect(over.items[1].action == .rejected)
        #expect(over.items[1].errors.first?.hasPrefix("More than 1 source files") == true)
        #expect(await workspace.states == 0)
    }

    @Test func aFileTooLargeIsLeftOutAndOneThatGrowsOrChangesAfterThePlanIsNotPlaced() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        try write(String(repeating: "x", count: 40), to: "noah/research/big.bin", in: folder)
        // Known too large by its size, so never read: it could not be.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.appendingPathComponent("noah/research/big.bin").path)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.sourceBytes = 30
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder, limits: limits), in: library, workspace: workspace)
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.workspace?.files.map(\.plan) == [.add, .add, .tooLarge, .add])
        #expect(row.workspace?.files[2].reason == "Larger than 30 bytes, so it is not added.")

        // After the plan: one grows past its limit, one changes in place.
        try write(String(repeating: "y", count: 31), to: "noah/research/ararat.pdf", in: folder)
        try write("Flood narratives revised.", to: "noah/research/flood.txt", in: folder)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.workspace?.map(\.state) == [.added, .tooLarge, .tooLarge, .failed])
        #expect(outcome.reason == "Added 1 document to the writing\u{2019}s workspace. Some files were not added; each says why.")
        #expect(outcome.workspace?[3].reason?.contains("changed after the plan") == true)
        #expect(await workspace.data(.source, "research/flood.txt", writingID: "days-of-noah") == nil)
        #expect(result.undo.workspaceFiles?.map(\.name) == ["outline.md"])
    }

    @Test func sourcesGrownAfterTheyWereFoundAreTotalledAsRead() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.totalSourceBytes = 50
        let files = try LampWritingImport.files(at: folder, limits: limits)
        #expect(files.first?.workspace?.overLimit == nil)
        // Grown within its own limit, past the total, before the plan reads it.
        try write(String(repeating: "x", count: 40), to: "noah/research/flood.txt", in: folder)
        let plan = try await LampWritingImport.plan(files, in: library, workspace: Workspace())
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.action == .rejected)
        #expect(row.errors.first?.contains("in all") == true)
        #expect(row.workspace?.files.first { $0.name == "research/flood.txt" }?.bytes == 40)
    }

    @Test func oneFileNamedBothADocumentAndASourceHasTwoOutcomes() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        try write("""
            {"writings": [{"file": "noah.md",
              "documents": [{"file": "noah/outline.md"}],
              "sources": [{"file": "noah/outline.md"}]}]}
            """, to: "lamp-import.json", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.workspace?.map(\.kind) == [.document, .source])
        #expect(outcome.workspace?.map(\.state) == [.added, .added])
    }

    @Test func oneSourceReachedThroughTwoDestinationsHasTwoOutcomes() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        try write("""
            {"writings": [{"file": "noah.md",
              "sources": [{"file": "noah/research/flood.txt"}, {"folder": "noah/research"}]}]}
            """, to: "lamp-import.json", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        // Its first landing taken after the plan; the second still free.
        await workspace.put("Mine.", kind: .source, name: "flood.txt", writingID: "days-of-noah")
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.workspace?.map(\.name) == ["flood.txt", "research/ararat.pdf", "research/flood.txt"])
        #expect(outcome.workspace?.map(\.state) == [.nameTaken, .added, .added])
    }

    @Test func aFileAlreadyThereWhenPlannedIsAskedAgainAtImport() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        await workspace.put("# Outline\n\n1. The ark", kind: .document, name: "outline.md", writingID: "days-of-noah")
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(plan.items[1].workspace?.files.first?.plan == .alreadyThere)
        // Gone before Import: added again, as a chosen row adds.
        await workspace.letGoDocument("outline.md", writingID: "days-of-noah")
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        #expect(result.outcomes.first { $0.item.kind == .workspace }?.workspace?.first?.state == .added)

        // A row that was all there, then lost a file before Import: not
        // there, and said, with nothing written for it.
        let again = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        #expect(again.items.map(\.action) == [.unchanged, .unchanged])
        await workspace.letGoDocument("outline.md", writingID: "days-of-noah")
        let after = try await LampWritingImport.apply(again, selecting: [], to: library, workspace: workspace)
        let row = try #require(after.outcomes.first { $0.item.kind == .workspace })
        #expect(row.state == .refused)
        #expect(row.workspace?.first?.state == .notAdded)
        #expect(await workspace.data(.document, "outline.md", writingID: "days-of-noah") == nil)
    }

    @Test func aNameTakenSourceCountsTowardTheTotalAsRead() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        await workspace.put("Held.", kind: .source, name: "research/flood.txt", writingID: "days-of-noah")
        var limits = LampWritingImportWorkspaceLimits.standard
        limits.totalSourceBytes = 40
        let files = try LampWritingImport.files(at: folder, limits: limits)
        #expect(files.first?.workspace?.overLimit == nil)
        try write(String(repeating: "x", count: 30), to: "noah/research/flood.txt", in: folder)
        let plan = try await LampWritingImport.plan(files, in: library, workspace: workspace)
        #expect(plan.items[1].action == .rejected)
    }

    @Test func aDocumentThatCannotBeAddedKeepsNoNameFromOneThatCan() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("a"), withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: folder.appendingPathComponent("a/outline.md"))
        try write("# Outline", to: "b/outline.md", in: folder)
        try write("""
            {"writings": [{"file": "noah.md", "documents": [{"file": "a/outline.md"}, {"file": "b/outline.md"}]}]}
            """, to: "lamp-import.json", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: Workspace())
        #expect(plan.items[1].workspace?.files.map(\.plan) == [.unreadable, .add])
    }

    @Test func aFailedTakingBackIsSaidApartFromAFileKept() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        await workspace.failRemovals()
        let undone = try await LampWritingImport.undo(result.undo, in: library, workspace: workspace)
        #expect(undone.failedFiles.count == 3)
        #expect(undone.keptFiles.isEmpty)
        #expect(undone.failedFiles.first?.hasPrefix("research/flood.txt could not be taken back") == true)
    }

    @Test func anUnreadableFolderInsideASourceFolderKeepsTheWritingFromArrivingWhole() async throws {
        let root = try scratch()
        let locked = root.appendingPathComponent("talks/noah/research/locked", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let folder = try bundle(in: root)
        try write("Hidden away.", to: "noah/research/locked/note.txt", in: folder)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.action == .create)
        #expect(row.workspace?.files.last?.plan == .unreadable)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.workspace?.last?.state == .failed)
        #expect(outcome.workspace?.last?.countsAgainstComplete == true)
    }

    @Test func aDocumentThatIsNotTextCannotBeAdded() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: folder.appendingPathComponent("noah/outline.md"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: Workspace())
        let file = try #require(plan.items.first { $0.kind == .workspace }?.workspace?.files.first)
        #expect(file.plan == .unreadable)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: Workspace())
        let outcome = try #require(result.outcomes.first { $0.item.kind == .workspace })
        #expect(outcome.workspace?.first?.state == .failed)
        // Left out at the plan, and said in the row's reason.
        #expect(outcome.reason == "Added 2 sources to the writing\u{2019}s workspace. Some files were not added; each says why.")
    }

    @Test func anAgentShutOutOfPersonalContentHasNoWorkspaceAsked() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        await workspace.put("Mine.", kind: .document, name: "outline.md", writingID: "days-of-noah")
        let plan = try await LampWritingImport.plan(
            LampWritingImport.files(at: folder), in: library, workspace: workspace, comparingWithLibrary: false
        )
        let row = try #require(plan.items.first { $0.kind == .workspace })
        #expect(row.workspace?.files.map(\.plan) == [.add, .add, .add])
        #expect(row.warnings.first?.hasPrefix("Not compared with the writing\u{2019}s workspace") == true)
        #expect(await workspace.states == 0)
    }

    @Test func undoTakesBackOnlyTheBytesAddedFirstAndKeepsAWritingItsWorkspaceHolds() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)

        // The outline edited since, and a source let go to the server.
        await workspace.put("# Outline\n\n1. The ark, revised", kind: .document, name: "outline.md", writingID: "days-of-noah")
        await workspace.letGo("research/ararat.pdf", writingID: "days-of-noah")
        let undone = try await LampWritingImport.undo(result.undo, in: library, workspace: workspace)
        #expect(undone.removedFiles == ["research/flood.txt"])
        #expect(undone.keptFiles == [
            "research/ararat.pdf was let go to the server since the import, so it was left there.",
            "outline.md changed since the import, so it was left as it is.",
        ])
        // The writing it made stays while its workspace holds anything.
        #expect(undone.kept == ["The Days of Noah"])
        #expect(try await library.importableWritings().map(\.id) == ["days-of-noah"])
        #expect(await workspace.data(.document, "outline.md", writingID: "days-of-noah") != nil)
    }

    @Test func undoOfFilesStillAsAddedTakesThemThenTheWritingTheImportMade() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try bundle(in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let workspace = Workspace()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: library, workspace: workspace)
        let result = try await LampWritingImport.apply(plan, selecting: everything(plan), to: library, workspace: workspace)
        let before = await workspace.calls.count
        let undone = try await LampWritingImport.undo(result.undo, in: library, workspace: workspace)
        #expect(undone.removedFiles.count == 3)
        #expect(undone.undone == ["The Days of Noah"])
        #expect(try await library.importableWritings().isEmpty)
        // The files first, then the hold asked, then the writing taken.
        #expect(Array(await workspace.calls.dropFirst(before)) == [
            "remove research/flood.txt", "remove research/ararat.pdf", "remove outline.md", "holds days-of-noah",
        ])
    }

    @Test func aRecordKeptBeforeWorkspaceFilesStillReads() throws {
        let json = """
            {"id": "6F1C2D3E-0000-4000-8000-000000000001", "importedAt": 786000000,
             "writings": [], "decks": []}
            """
        let record = try JSONDecoder().decode(LampWritingImportUndo.self, from: Data(json.utf8))
        #expect(record.workspaceFiles == nil)
        #expect(record.isEmpty)
        var withFiles = record
        withFiles.workspaceFiles = [.init(writingID: "w", kind: .source, name: "a.pdf", digest: "00", bytes: 1)]
        #expect(!withFiles.isEmpty)
        let back = try JSONDecoder().decode(LampWritingImportUndo.self, from: JSONEncoder().encode(withFiles))
        #expect(back == withFiles)
    }
}
