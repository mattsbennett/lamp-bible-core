import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampEditableModuleCompilerTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client

    private func source(_ kind: LampModuleKind, editable: String?) -> Data {
        let flag = editable.map { ",\"isEditable\":\($0)" } ?? ""
        let source = kind == .notes ? """
            {"meta":{"schemaVersion":"1.1","id":"study","type":"notes","name":"Study"\(flag)},
             "book":"Gen","bookNumber":1,"chapters":[{"chapter":1,"verses":[
               {"sv":1001001,"commentary":{"text":"Beginning"}}]}]}
            """ : """
            {"meta":{"schemaVersion":"1.1","id":"study","type":"devotional","title":"Study"\(flag)},
             "content":[{"type":"paragraph","content":{"text":"Beginning"}}]}
            """
        return Data(source.utf8)
    }

    private func compile(_ kind: LampModuleKind, editable: String?, in root: URL) throws -> URL {
        let file = root.appendingPathComponent("study.lamp")
        _ = try LampModuleCompiler().compile(
            data: source(kind, editable: editable), sourceFilename: "study.json", destinationURL: file
        )
        return file
    }

    private func flag(in bytes: Data, at root: URL) async throws -> Int? {
        let database = root.appendingPathComponent("module.sqlite")
        try LampZlib.decompress(bytes, to: database)
        let queue = try DatabaseQueue(path: database.path)
        return try await queue.read { try Int.fetchOne($0, sql: "SELECT is_editable FROM module_meta") }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional], ["false", nil, "null", "true"] as [String?])
    func compiledEditability(kind: LampModuleKind, editable: String?) async throws {
        let client = try Client()
        defer { client.remove() }
        let file = try compile(kind, editable: editable, in: client.root)
        let stored = try await flag(in: Data(contentsOf: file), at: client.root)
        #expect(stored == (editable == "false" ? 0 : 1))
    }

    @Test(arguments: [LampModuleKind.notes, .devotional], ["\"false\"", "0", "1"])
    func inspectorRejectsNonBooleanEditability(kind: LampModuleKind, editable: String) throws {
        let inspection = try ModuleJSONInspector().inspect(source(kind, editable: editable))
        #expect(inspection.issues.contains { $0.severity == .error && $0.path == "/meta/isEditable" })
    }

    @Test(arguments: [LampModuleKind.notes, .devotional], ["\"false\"", "0", "1"])
    func compilerRejectsNonBooleanEditability(kind: LampModuleKind, editable: String) throws {
        let client = try Client()
        defer { client.remove() }
        let json = try JSONSerialization.jsonObject(with: source(kind, editable: editable))
        let root = try #require(json as? [String: Any])
        let database = client.root.appendingPathComponent("study.sqlite")
        // Bypass inspection so its error cannot mask a missing compiler check.
        let compiler = LampModuleCompiler()
        do {
            if kind == .notes {
                _ = try compiler.compileNotes(root: root, databaseURL: database, moduleID: "study")
            } else {
                _ = try compiler.compileDevotional(root: root, databaseURL: database, moduleID: "study")
            }
            Issue.record("Compiled a non-boolean isEditable")
        } catch ModuleCompilationError.invalidValue(path: "/meta/isEditable", expected: "a boolean") {
            return
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func readOnlySurvivesHandReinstallAndPass(kind: LampModuleKind) async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let file = try compile(kind, editable: "false", in: client.root)
        await #expect(throws: LampLibraryError.invalidPersonalContent("This module is read-only.")) {
            try await library.importEditableModule(from: file)
        }
        let path = kind == .notes ? "Notes/study.lamp" : "Writing/study.lamp"
        let original = try Data(contentsOf: file)
        func installAndSync() async throws -> LampInstalledModule {
            let module = try await library.installReporting(from: file).module
            let candidates = try await library.makeInstalledModulesEditable()
            #expect(candidates.map(\.verdict) == [.leftInstalled(.readOnly)])
            _ = try await client.pass(adoptsEditableModules: true)
            #expect(client.lastResult?.adoption.map(\.verdict) == [.leftInstalled(.readOnly)])
            #expect(client.lastOutcome?.failures == [])
            #expect(try await library.editableModules().isEmpty)
            #expect(try await library.installedModuleFiles().map(\.module.id) == ["study"])
            #expect(client.store.body(at: path) == original)
            return module
        }

        let installed = try await installAndSync()
        try LampSyncRemovedModules.record(installed, inLibraryAt: library.rootURL)
        try await library.remove(moduleID: installed.id)
        #expect(try await library.installedModuleFiles().isEmpty)
        _ = try await client.pass(adoptsEditableModules: true)
        #expect(client.lastOutcome?.tombstoned == [path])
        _ = try await installAndSync()
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func heldEditableIDMergesAndRepublishesEditable(kind: LampModuleKind) async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        try await library.createEditableModule(kind: kind, name: "Study", id: "study", renamedAt: 1_000)
        _ = try await client.pass()
        let path = kind == .notes ? "Notes/study.lamp" : "Writing/study.lamp"
        let file = try compile(kind, editable: "false", in: client.root)
        _ = try await client.store.write(Data(contentsOf: file), to: path, condition: .unconditional)
        #expect(try await client.pass(adoptsEditableModules: true).contains(path))
        if kind == .notes {
            #expect(try await library.verseNotes(reference: 1_001_001, moduleID: "study").map(\.content) == ["Beginning"])
        } else {
            #expect(try await library.devotionals(moduleID: "study").map(\.content) == ["Beginning"])
        }
        #expect(client.lastOutcome?.uploaded.contains(path) == true)
        let sent = try #require(client.store.body(at: path))
        #expect(try await flag(in: sent, at: client.root) == 1)
    }
}
