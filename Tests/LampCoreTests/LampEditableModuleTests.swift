import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

struct LampEditableModuleTests {
    private let verse = 1_001_001
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var library: LampLibrary { LampLibrary(rootURL: root) }

    private func database() throws -> DatabaseQueue {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return try DatabaseQueue(path: root.appendingPathComponent("UserData.sqlite").path)
    }

    private func translation() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("text.lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"text","type":"translation","name":"Text",
                     "abbreviation":"T","language":"en"},
             "books":[{"id":"Gen","name":"Genesis","number":1,"testament":"OT","chapters":[
               {"chapter":1,"verses":[{"v":1,"ref":1001001,"content":{"text":"In the beginning"}}]}]}]}
            """#.utf8), sourceFilename: "text.json", destinationURL: url)
        return url
    }

    @Test func oldDatabaseKeepsItsNotes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try database()
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE personal_notes (
                    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, verse_id INTEGER NOT NULL,
                    book INTEGER NOT NULL, chapter INTEGER NOT NULL, verse INTEGER NOT NULL,
                    title TEXT, content TEXT NOT NULL, verse_refs_json TEXT, last_modified INTEGER NOT NULL
                );
                INSERT INTO personal_notes VALUES ('legacy','personal-notes',1001001,1,1,1,NULL,'Kept',NULL,42);
                """)
        }
        let library = self.library
        #expect(try await library.editableModules().isEmpty)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Kept"])
        #expect(try await queue.read { try $0.indexes(on: "personal_notes").contains { $0.columns == ["module_id"] } })
    }

    @Test func mintedIDsAreSharedAcrossKinds() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let first = try await library.createEditableModule(
            kind: .notes, name: "My Study!", description: "Read", author: "A", version: "1", renamedAt: nil
        )
        #expect(first.id == "my-study")
        #expect(first.renamedAt == nil)
        #expect(try await library.createEditableModule(kind: .devotional, name: "My Study").id == "my-study-2")
        #expect(try await library.createEditableModule(kind: .notes, name: "My Study").id == "my-study-3")
        #expect(try await library.createEditableModule(kind: .notes, name: "書").id == "notes-module")
        #expect(try await library.createEditableModule(kind: .devotional, name: "書").id == "writing-module")
        #expect(try await library.editableModule(id: first.id) == first)
        #expect(try await library.editableModules(kind: .devotional).map(\.id) == ["my-study-2", "writing-module"])
    }

    @Test func reservedUnsafeAndTakenIDsThrow() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        _ = try await library.install(from: translation())
        try await library.createEditableModule(kind: .devotional, name: "Taken")
        for id in LampPersonalModule.allCases.map(\.id) + [
            "notes", "writing", "devotionals", "bible-notes", "a+b", ".hidden", "", "text", "taken"
        ] {
            await #expect(throws: (any Error).self, "ID \(id)") {
                try await library.createEditableModule(kind: .notes, name: "Rejected", id: id)
            }
        }
        // Swift equates the Kelvin sign with K. SQLite must find the saved key byte for byte.
        try await library.createEditableModule(kind: .notes, name: "Study", id: "K")
        await #expect(throws: LampLibraryError.self) {
            try await library.saveVerseNote(LampVerseNote(
                id: "\u{212A}:1001001", moduleID: "K", reference: verse, content: "Invisible"
            ))
        }
        for id in ["missing", "taken"] {
            await #expect(throws: LampLibraryError.self) {
                try await library.saveVerseNote(LampVerseNote(
                    id: "\(id):1001001", moduleID: id, reference: verse, content: "Rejected"
                ))
            }
        }
    }

    @Test func installingAnEditableIDLeavesTheLibraryAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let url = try translation()
        let module = try await library.createEditableModule(kind: .notes, name: "Text")
        let note = try await library.setPersonalVerseNote(reference: verse, moduleID: "text", content: "Held")
        let before = try await library.installedModules()
        await #expect(throws: LampLibraryError.self) { try await library.installReporting(from: url) }
        #expect(try await library.installedModules() == before)
        #expect(try await library.editableModules() == [module])
        #expect(try await library.verseNotes(reference: verse, moduleID: "text").first == note)
    }

    private func studyAndMine(_ library: LampLibrary) async throws {
        try await library.createEditableModule(kind: .notes, name: "Study")
        try await library.setPersonalVerseNote(reference: verse, content: "Mine", mediaJSON: #"[{"id":"mine"}]"#)
        try await library.setPersonalVerseNote(
            reference: verse, moduleID: "study", content: "Study", mediaJSON: #"[{"id":"study"}]"#
        )
    }

    @Test func aModuleNeverFoldsBackIntoMyNotes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        let control = LampLibrary(rootURL: root.appendingPathComponent("control"))
        let mine = try #require(try await library.verseNotes(reference: verse).first { $0.id == "personal-notes:1001001" })
        try await control.saveVerseNote(mine, preserveLastModified: true)
        try await database().write { db in
            try db.execute(sql: """
                INSERT INTO personal_notes (id,module_id,verse_id,book,chapter,verse,content,last_modified)
                VALUES ('orphan','study',1001001,1,1,1,'Old',1)
                """)
        }
        for (id, content) in [("personal-notes", "Mine"), ("study", "Study")] {
            let rows = try await library.verseNotes(reference: verse, moduleID: id)
            #expect(rows.map(\.content) == [content])
            #expect(rows.map(\.id) == ["\(id):1001001"])
            #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: id) == rows)
        }
        #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1) == [mine])
        let bytes = try await control.personalArchive(.notes, moduleID: "notes")
        let document = try await control.personalNotesDocument(bookNumber: 1)
        let media = try await control.personalNotesWithMedia()
        #expect(media == [mine])
        #expect(try await library.personalArchive(.notes, moduleID: "notes") == bytes)
        #expect(try await library.personalNotesDocument(bookNumber: 1) == document)
        #expect(try await library.personalNotesWithMedia() == media)
    }

    @Test func savingReplacesOnlyThatModulesNote() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "Edited")
        let rows = try await library.verseNotes(reference: verse, moduleID: "study")
        #expect(rows.map(\.content) == ["Edited"])
        #expect(rows.first?.mediaJSON == #"[{"id":"study"}]"#)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Mine"])
    }

    @Test func deletingOneNoteRecordsItsOwnKey() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        let folder = root.appendingPathComponent("Media/Notes/module-study")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await library.setPersonalVerseNote(reference: verse, moduleID: "study", content: "")
        let ledger = try await library.personalDeletionLedger()
        #expect(ledger.entry(.note, "study:1001001")?.deletedAt != nil)
        #expect(ledger.entry(.note, "personal-notes:1001001")?.deletedAt == nil)
        #expect(try await library.verseNotes(reference: verse, moduleID: "study").isEmpty)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Mine"])
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        // A legacy My Notes ID can look like an editable note's key.
        let legacy = LampVerseNote(id: "study:1001002", reference: verse + 1, content: "Legacy")
        try await library.saveVerseNote(legacy)
        await #expect(throws: LampLibraryError.self) {
            try await library.setPersonalVerseNote(reference: verse + 1, moduleID: "study", content: "")
        }
        #expect(try await library.verseNotes(reference: verse + 1).map(\.content) == ["Legacy"])
    }

    @Test func anEarlyClockStillAdvancesTheRename() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        let ahead: Int64 = 4_000_000_000_000
        try await library.createEditableModule(kind: .notes, name: "Study", renamedAt: ahead)
        try await library.renameEditableModule(id: "study", name: "Renamed")
        let stored = try #require(try await library.editableModule(id: "study"))
        #expect(stored.name == "Renamed")
        #expect(stored.renamedAt == ahead + 1)
    }

    @Test func createAndRenameAdvanceTheChangeStamp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        for (kind, item) in [(LampModuleKind.notes, LampPersonalItemKind.note), (.devotional, .devotional)] {
            let before = try await library.personalChangeStamp()
            let revision = try await library.personalTableRevision(item)
            let module = try await library.createEditableModule(kind: kind, name: "Study")
            let created = try await library.personalChangeStamp()
            #expect(created > before)
            #expect(try await library.personalTableRevision(item) == revision + 1)
            try await library.renameEditableModule(id: module.id, name: "Reading")
            #expect(try await library.personalChangeStamp() > created)
            #expect(try await library.personalTableRevision(item) == revision + 2)
            try await library.deleteEditableModule(id: module.id)
            #expect(try await library.personalTableRevision(item) == revision + 3)
        }
    }

    @Test func deletingAModuleRecordsEveryNote() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        try await library.setPersonalVerseNote(reference: verse + 1, moduleID: "study", content: "Second")
        try await library.deleteEditableModule(id: "study")
        let ledger = try await library.personalDeletionLedger()
        for id in ["study:1001001", "study:1001002"] {
            #expect(ledger.entry(.note, id)?.deletedAt != nil)
        }
        #expect(try await library.editableModule(id: "study") == nil)
        #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study").isEmpty)
        #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Mine"])
    }

    @Test func theAgentSeesOnlyMyNotes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = self.library
        try await studyAndMine(library)
        _ = try await library.install(from: translation())
        let agent = LampAgentLibrary(library: library, policy: .init(includesPersonalContent: true))
        let result = try await agent.readStudyMaterial(reference: "Genesis 1:1", translationID: "text")
        #expect(result.notes.map(\.content) == ["Mine"])
    }

    @Test func noteSQLNamesItsModuleOrWorksByID() throws {
        // The search index fetches a batch of keys. The ledger checks each key across all modules.
        let byID: Set<String> = [
            "select * from personal_notes where id = ?",
            "select last_modified from personal_notes where id = ?",
            "delete from personal_notes where id = ?",
            "select title, content, verse_refs_json, footnotes_json, media_json, last_modified from personal_notes where id = ?",
            "select id, verse_id, title, content, footnotes_json from personal_notes where id in (\\(chunk.map { _ in \"?\" }.joined(separator: \", \")))",
            "select id, last_modified from personal_notes"
        ]
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let literals = try NSRegularExpression(pattern: #"\"\"\"([\s\S]*?)\"\"\"|\"([^\"\n]*)\""#)
        var checked = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.lowercased().contains("personal_notes") else { continue }
            let text = source as NSString
            for match in literals.matches(in: source, range: NSRange(location: 0, length: text.length)) {
                let literal = text.substring(with: match.range).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                for part in literal.lowercased().split(separator: ";") {
                    let sql = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    guard sql.range(of: #"\bpersonal_notes\b"#, options: .regularExpression) != nil,
                          sql.range(of: #"\b(select|insert|update|delete|replace)\b"#, options: .regularExpression) != nil,
                          !sql.hasPrefix("create trigger") else { continue }
                    checked += 1
                    #expect(sql.range(of: #"\bmodule_id\b"#, options: .regularExpression) != nil || byID.contains(sql),
                            "\(file.lastPathComponent) \(sql)")
                }
            }
        }
        #expect(checked >= 15)
    }
}
