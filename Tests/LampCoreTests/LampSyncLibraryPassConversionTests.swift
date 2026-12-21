import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

/// The client joins its old store's ledger before staging the rows. The
/// receiving library starts with that deletion too, without a save of its own.
@MainActor
struct LampSyncLibraryPassConversionTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let deletion: Int64 = 1_800_000_000_000
    private let verse = 1_001_001
    private let modified = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func storedWritingFieldsMatchASave() async throws {
        let client = try Client()
        defer { client.remove() }
        let tags = [" Grace ", "\n", "Faith\t", "Grace"]
        for title in [" \n", "\tA title \n"] {
            try await client.library.savePersonalDevotional(LampDevotional(
                id: "writing", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                title: title, tags: tags, content: "Text"
            ))
            let saved = try await client.library.personalDevotional(id: "writing")
            #expect(saved?.title == LampDevotional.storedTitle(title))
            #expect(saved?.tags == LampDevotional.storedTags(tags))
        }
    }

    @Test func creationPredicatesMatchTheLibrary() throws {
        let limit = String(repeating: "é", count: 124)
        let reserved = ["NOTES", "Writing", "devotionals", "bible-notes"] + LampPersonalModule.allCases.map(\.id)
        for id in reserved + ["study", limit, limit + "a"] {
            let nameTaken = LampLibrary.isReservedForModuleCreation(id)
            let fits = LampLibrary.fitsModuleCreationLength(id)
            #expect(nameTaken == reserved.contains(id))
            #expect(fits == (id != limit + "a"))
            do {
                try LampLibrary.checkModuleID(id, heldKeys: [], creating: .notes)
                #expect(!nameTaken && fits)
            } catch let error as LampLibraryError {
                #expect(error == (nameTaken ? .reservedModuleIdentifier(id) : .unsafeModuleIdentifier(id)))
                #expect(nameTaken || !fits)
            }
        }
    }

    @Test func permanentInstallRefusalsMatchThePass() {
        let errors: [Error] = [
            LampLibraryError.unsafeModuleIdentifier("a/b"), LampLibrary.repeatedVerse,
            LampLibraryError.decompressionFailed, LampPortableModuleInspector.InspectionError.invalidArchive,
            LampLibraryError.integrityCheckFailed("bad")
        ]
        for error in errors + [CancellationError(), CocoaError(.fileReadNoPermission)] {
            let permanent = LampSyncLibraryPass.isPermanentInstallRefusal(error)
            #expect(permanent == LampSyncModuleRefusals.isRefusal(error))
            #expect(permanent == (!(error is CancellationError) && !(error is CocoaError)))
        }
    }

    @Test func verseMergeOrderMatchesAnImport() async throws {
        let client = try Client()
        defer { client.remove() }
        let file = client.root.appendingPathComponent("notes.lamp")
        let rows: [LampPersonalNotesFile.Row] = [
            .init(id: "c", moduleID: "notes", reference: verse, content: "C", lastModified: 5),
            .init(id: "b", moduleID: "notes", reference: verse, content: "B", lastModified: 5),
            .init(id: "a", moduleID: "notes", reference: verse, content: "A", lastModified: 3),
            .init(id: "d", moduleID: "notes", reference: verse + 1, content: "D", lastModified: nil),
            .init(id: "e", moduleID: "notes", reference: verse + 1, content: "E", lastModified: 0)
        ]
        try LampPersonalNotesFile.archive(rows: rows, moduleID: "notes").write(to: file)
        let preview = try await DatabaseQueue().write { db in
            try db.execute(sql: LampPersonalNotesFile.schema)
            for row in rows { try LampPersonalNotesFile.write(row, into: db) }
            return try String.fetchAll(db, sql: """
                SELECT content FROM (
                    SELECT *, ROW_NUMBER() OVER (
                        PARTITION BY verse_id ORDER BY \(LampPersonalNotesFile.verseMergeOrder)
                    ) AS priority FROM note_entries
                ) WHERE priority = 1 ORDER BY verse_id
                """)
        }
        _ = try await client.library.importNotesForSync(from: file, firstConversion: true)
        let imported = try await client.library.verseNotes(bookNumber: 1, chapterNumber: 1).map(\.content)
        #expect(imported == ["B", "D"])
        #expect(preview == imported)
    }

    private func withClients(_ body: (Client, Client) async throws -> Void) async throws {
        let converting = try Client()
        let receiving = try Client(sharing: converting.store)
        defer { converting.remove(); receiving.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await body(converting, receiving)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional], [false, true])
    func firstConversionKeepsNotesAndWritings(kind: LampModuleKind, editable: Bool) async throws {
        try await withClients { a, b in
            let notes = kind == .notes
            let collection: LampPersonalModule = notes ? .notes : .writing
            let destination = editable ? "study" : collection.id
            let published = editable ? destination : (notes ? "notes" : "writing")
            let file = a.root.appendingPathComponent(published + ".lamp")
            let item: LampPersonalItemKind = notes ? .note : .devotional
            let key = notes ? LampLibrary.noteID(moduleID: destination, reference: verse) : "a"
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(item, key, at: deletion)
            for client in [a, b] {
                try await client.library.mergePersonalDeletionLedger(ledger)
                if editable {
                    // The phone creates the record before importing the rows.
                    try await client.library.createEditableModule(kind: kind, name: "Study", id: destination)
                }
            }
            if notes {
                let rows = [verse, verse + 1].map {
                    LampVerseNote(id: "old-\($0)", reference: $0, content: "Text", lastModified: modified)
                }
                try LampPersonalNotesFile.archive(rows, moduleID: published).write(to: file)
            } else {
                let rows = ["a", "b"].map {
                    LampDevotional(id: $0, moduleID: published, moduleName: "Study", title: $0,
                                   content: "Text", created: modified, lastModified: modified)
                }
                try LampPersonalWritingFile.archive(rows, moduleID: published).write(to: file)
            }

            func ids(_ library: LampLibrary) async throws -> [String] {
                if notes {
                    return try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: destination)
                        .map(\.id).sorted()
                }
                return try await library.devotionals(moduleID: destination).map(\.id).sorted()
            }
            if editable {
                try await b.library.importEditableModule(from: file, forSync: true)
                try await a.library.importEditableModule(from: file, forSync: true, firstConversion: true)
            } else if notes {
                _ = try await b.library.importNotesForSync(from: file)
                _ = try await a.library.importNotesForSync(from: file, firstConversion: true)
            } else {
                _ = try await b.library.importWritingsForSync(from: file)
                _ = try await a.library.importWritingsForSync(from: file, firstConversion: true)
            }
            let other = notes ? LampLibrary.noteID(moduleID: destination, reference: verse + 1) : "b"
            #expect(try await ids(b.library) == [other])
            #expect(try await b.library.personalDeletionLedger() == ledger)
            ledger.recordPresence(item, key, at: deletion + 1)
            #expect(try await a.library.personalDeletionLedger() == ledger)
            #expect(try await ids(a.library) == [key, other])
            for client in [a, a, b] {
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == [])
                #expect(try await client.library.personalDeletionLedger() == ledger)
                #expect(try await ids(client.library) == [key, other])
            }
        }
    }

    @Test(arguments: [false, true])
    func firstConversionRecordsPresenceForHeldRows(conflict: Bool) async throws {
        try await withClients { a, _ in
            let library = a.library
            let notes = a.root.appendingPathComponent("notes.lamp")
            let writings = a.root.appendingPathComponent("writing.lamp")
            let key = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: verse)
            func stage(_ content: String) throws {
                try LampPersonalNotesFile.archive([
                    LampVerseNote(id: key, reference: verse, content: content, lastModified: modified)
                ], moduleID: "notes").write(to: notes)
                try LampPersonalWritingFile.archive([
                    LampDevotional(id: "a", moduleID: "writing", moduleName: "Study", title: "A",
                                   content: content, created: modified, lastModified: modified)
                ], moduleID: "writing").write(to: writings)
            }
            try stage("Local")
            _ = try await library.importNotesForSync(from: notes)
            _ = try await library.importWritingsForSync(from: writings)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.note, key, at: deletion)
            ledger.recordDeletion(.devotional, "a", at: deletion)
            try await library.mergePersonalDeletionLedger(ledger)
            if conflict { try stage("Incoming") }
            _ = try await library.importNotesForSync(from: notes, firstConversion: true)
            _ = try await library.importWritingsForSync(from: writings, firstConversion: true)
            ledger.recordPresence(.note, key, at: deletion + 1)
            ledger.recordPresence(.devotional, "a", at: deletion + 1)
            #expect(try await library.personalDeletionLedger() == ledger)
            try await library.applyPersonalDeletionLedger()
            #expect(try await library.verseNotes(reference: verse).map(\.content) == ["Local"])
            #expect(try await library.personalDevotional(id: "a")?.content == "Local")
        }
    }

    private func highlightFile(in client: Client, empty: Bool, dated: Bool = true) throws -> URL {
        let marks = empty ? [] : [LampVerseHighlight(
            id: 1, setID: "study", translationID: "KJV", reference: verse,
            startOffset: 0, endOffset: 5, color: "#ffcc00"
        )]
        let document = try LampPersonalHighlightsFile.document(for: .init(
            id: "study", moduleID: "original", name: "Study", translationID: "KJV",
            description: "Genesis", created: 10, lastModified: dated ? 42 : nil, highlights: marks,
            themes: empty ? [] : [.init(setID: "study", color: "FFCC00", style: .highlight, name: "Promise")]
        ))
        let file = client.root.appendingPathComponent("original.lamp")
        _ = try LampModuleCompiler().compile(
            data: JSONSerialization.data(withJSONObject: document), sourceFilename: "original.json", destinationURL: file
        )
        return file
    }

    @Test func firstConversionKeepsTheSetItsHighlightsAndItsThemes() async throws {
        try await withClients { a, b in
            let file = try highlightFile(in: a, empty: false)
            let mark = LampPersonalDeletionLedger.highlightKey(
                setID: "study", reference: verse, start: 0, end: 5, style: 0, color: "FFCC00"
            )
            let theme = LampPersonalDeletionLedger.highlightThemeKey(setID: "study", color: "FFCC00", style: 0)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.highlight, mark, at: deletion)
            ledger.recordDeletion(.highlightTheme, theme, at: deletion)
            // Check both child filters without the parent masking them.
            try await b.library.mergePersonalDeletionLedger(ledger)
            let filtered = try await b.library.importHighlightSetForSync(from: file, setID: "study", moduleID: "published")
            #expect(filtered.after?.themes == [])
            #expect(try await b.library.verseHighlights(translationID: "KJV", reference: verse).isEmpty)

            ledger.recordDeletion(.highlightSet, "study", at: deletion)
            try await b.library.mergePersonalDeletionLedger(ledger)
            try await b.library.applyPersonalDeletionLedger()
            let dropped = try await b.library.importHighlightSetForSync(from: file, setID: "study", moduleID: "published")
            #expect(dropped.after == nil)
            #expect(try await b.library.personalDeletionLedger() == ledger)

            try await a.library.mergePersonalDeletionLedger(ledger)
            _ = try await a.library.importHighlightSetForSync(
                from: file, setID: "study", moduleID: "published", firstConversion: true
            )
            ledger.recordPresence(.highlightSet, "study", at: deletion + 1)
            ledger.recordPresence(.highlight, mark, at: deletion + 1)
            ledger.recordPresence(.highlightTheme, theme, at: deletion + 1)
            func check(_ library: LampLibrary) async throws {
                #expect(try await library.personalDeletionLedger() == ledger)
                #expect(try await library.highlightSets().map(\.id) == ["study"])
                #expect(try await library.verseHighlights(translationID: "KJV", reference: verse).map(\.color) == ["FFCC00"])
                #expect(try await library.highlightThemes(setID: "study").map(\.name) == ["Promise"])
            }
            try await check(a.library)
            for client in [a, a, b] {
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == [])
                try await check(client.library)
            }
        }
    }

    @Test(arguments: [true, false])
    func anEmptyHighlightSetKeepsItsPublishedIDAndSyncs(dated: Bool) async throws {
        try await withClients { a, b in
            let file = try highlightFile(in: a, empty: true, dated: dated)
            let imported = try await a.library.importHighlightSetForSync(
                from: file, setID: "study", moduleID: "published", firstConversion: true
            )
            #expect(imported.before == nil)
            let set = try #require(imported.after?.set)
            #expect(set == LampHighlightSet(
                id: "study", name: "Study", description: "Genesis", translationID: LampTranslationID.original("KJV"),
                created: Date(timeIntervalSince1970: 10),
                lastModified: Date(timeIntervalSince1970: dated ? 42 : Double(deletion - 10_000) / 1_000),
                moduleID: "published"
            ))
            let again = try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.importHighlightSetForSync(from: file, setID: "study", moduleID: "published")
            }
            #expect(again.before?.set == set)
            #expect(again.after?.set == set)
            #expect(again.after?.document == imported.after?.document)
            #expect(try await a.library.personalDeletionLedger().isEmpty)
            _ = try await a.pass()
            #expect(a.store.paths.contains("Highlights/published.lamp"))
            #expect(try await b.pass().contains("Highlights/published.lamp"))
            #expect(try await b.library.highlightSets() == [set])
            try await b.expectQuietPass()
            try await a.expectQuietPass()
        }
    }

    @Test func aHandImportKeepsEmptySetsInBothArchiveFormats() async throws {
        try await withClients { a, b in
            let file = try highlightFile(in: a, empty: true)
            _ = try await a.library.importPersonalStudyData(from: file)
            #expect(try await a.library.highlightSets().map(\.moduleID) == [nil])
            try await a.library.recordHighlightSetModuleID("published", forSet: "study")
            try await a.library.saveHighlightTheme(.init(setID: "study", color: "FFCC00", style: .highlight, name: "Promise"))
            let archive = a.root.appendingPathComponent("all.lamp")
            try await a.library.exportedPersonalArchiveForTesting(.highlights).write(to: archive)
            _ = try await b.library.importPersonalStudyData(from: archive)
            #expect(try await b.library.highlightSets().map(\.id) == ["study"])
            #expect(try await b.library.highlightThemes(setID: "study").map(\.name) == ["Promise"])
        }
    }
}
