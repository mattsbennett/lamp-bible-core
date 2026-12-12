import Foundation
import LampModuleKit
@testable import LampCore
import Testing

/// What a sync pass reads around taking in an editable collection, so it can
/// tell whether the reader changed the collection since the pass gathered
/// it: notes' and writings' revisions, and a highlight set's document.
struct LampLibrarySyncImportTests {
    private func library() throws -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-sync-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (LampLibrary(rootURL: root), root)
    }

    @Test func theNotesRevisionIsReadEitherSideOfTheImport() async throws {
        let (theirs, theirRoot) = try library()
        let (mine, myRoot) = try library()
        defer { for root in [theirRoot, myRoot] { try? FileManager.default.removeItem(at: root) } }
        try await theirs.setPersonalVerseNote(reference: 1_001_001, content: "Theirs.")
        let file = theirRoot.appendingPathComponent("notes.lamp")
        try await theirs.exportPersonalModule(.notes, format: .lamp, to: file)
        try await mine.setPersonalVerseNote(reference: 1_001_002, content: "Mine.")
        let was = try await mine.personalRevision(of: .note)

        let span = try await mine.importNotesForSync(from: file)

        #expect(span.before == was)
        #expect(span.after.changes > span.before.changes, "the import added a note, and the count saw it")
        #expect(try await mine.personalRevision(of: .note) == span.after)
        #expect(try await mine.personalRevision(of: .devotional) != span.after, "per kind")
    }

    /// A user database put in place of another, as a restore does, is
    /// another revision even where it has counted as many changes.
    @Test func aReplacedUserDatabaseIsAnotherRevision() async throws {
        let (mine, myRoot) = try library()
        let (other, otherRoot) = try library()
        defer { for root in [myRoot, otherRoot] { try? FileManager.default.removeItem(at: root) } }
        let was = try await mine.personalRevision(of: .note)
        #expect(try await other.personalRevision(of: .note).changes == was.changes)
        let database = myRoot.appendingPathComponent("UserData.sqlite")
        _ = try FileManager.default.replaceItemAt(
            database, withItemAt: try copy(otherRoot.appendingPathComponent("UserData.sqlite"))
        )

        let now = try await mine.personalRevision(of: .note)
        #expect(now.changes == was.changes)
        #expect(now != was)
    }

    @Test func aSweepCannotUseTheDatabaseReplacedWhileItWaited() async throws {
        let (mine, myRoot) = try library()
        let (other, otherRoot) = try library()
        defer { for root in [myRoot, otherRoot] { try? FileManager.default.removeItem(at: root) } }
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "advent", at: 1)
        try await mine.mergePersonalDeletionLedger(ledger)
        // SQLite can reject a moved file itself. Leave its original
        // target in place so the old queue can still read the deletion.
        let database = myRoot.appendingPathComponent("UserData.sqlite")
        let previous = myRoot.appendingPathComponent("previous.sqlite")
        try FileManager.default.moveItem(at: database, to: previous)
        try FileManager.default.createSymbolicLink(at: database, withDestinationURL: previous)
        let check = try await mine.documentSweepCheck(for: ["advent"])
        try #require(try await check().deleted == ["advent"])

        _ = try await other.savePersonalDevotional(LampDevotional(
            id: "advent", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Advent", content: "Restored.", isEditable: true
        ))
        try FileManager.default.removeItem(at: database)
        try FileManager.default.copyItem(at: otherRoot.appendingPathComponent("UserData.sqlite"), to: database)
        let participant = RecordingParticipant(documentsRoot: myRoot.appendingPathComponent("Documents"))
        let store = LampWritingDocumentStore(rootURL: participant.documentsRoot)
        try #require(try store.write(Data("Restored".utf8), writingID: "advent", name: "outline.md", replacing: nil))

        await #expect(throws: LampLibrary.UserDatabaseReplaced.self) {
            _ = try await LampSyncLibraryPass.sweepDocuments(for: participant, members: [:], recheck: check)
        }
        #expect(try await mine.personalDevotionalIDs() == ["advent"])
        #expect(try store.documents(writingID: "advent").map(\.text) == ["Restored"])
    }

    private func copy(_ file: URL) throws -> URL {
        let copy = file.deletingLastPathComponent().appendingPathComponent("copy-\(UUID().uuidString).sqlite")
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    @Test func theWritingsRevisionIsReadEitherSideOfTheImport() async throws {
        let (theirs, theirRoot) = try library()
        let (mine, myRoot) = try library()
        defer { for root in [theirRoot, myRoot] { try? FileManager.default.removeItem(at: root) } }
        _ = try await theirs.savePersonalDevotional(LampDevotional(
            id: "advent", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Advent", content: "Theirs.", isEditable: true
        ))
        let file = theirRoot.appendingPathComponent("devotionals.lamp")
        try await theirs.exportPersonalModule(.writing, format: .lamp, to: file)
        let was = try await mine.personalRevision(of: .devotional)

        let span = try await mine.importWritingsForSync(from: file)

        #expect(span.before == was)
        #expect(span.after.changes > span.before.changes)
        #expect(try await mine.personalRevision(of: .devotional) == span.after)
    }

    /// The set's document before the import is what this device held, and
    /// after it, that and what arrived. A set not here before is nil.
    @Test func aHighlightSetsDocumentIsReadEitherSideOfTheImport() async throws {
        let (theirs, theirRoot) = try library()
        let (mine, myRoot) = try library()
        let (fresh, freshRoot) = try library()
        defer { for root in [theirRoot, myRoot, freshRoot] { try? FileManager.default.removeItem(at: root) } }
        for library in [theirs, mine] {
            _ = try await library.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
        }
        try await theirs.saveVerseHighlight(translationID: "KJVs", reference: 19_001_001, startOffset: 0, endOffset: 5, setID: "set-1")
        try await mine.saveVerseHighlight(translationID: "KJVs", reference: 19_001_002, startOffset: 0, endOffset: 5, setID: "set-1")
        let document = try await theirs.personalHighlightsDocument(
            translationID: "KJVs", moduleID: "psalms-highlights", name: "Psalms", setID: "set-1"
        )
        let file = theirRoot.appendingPathComponent(document.suggestedModuleFilename)
        _ = try LampModuleCompiler().compile(
            data: document.jsonData, sourceFilename: document.suggestedJSONFilename, destinationURL: file
        )
        let held = try await mine.personalHighlightsDocument(
            translationID: "KJVs", moduleID: "psalms-highlights", name: "Psalms", setID: "set-1"
        )

        let span = try await mine.importHighlightSetForSync(from: file, setID: "set-1", moduleID: "psalms-highlights")

        #expect(span.before?.document?.jsonData == held.jsonData)
        let after = try #require(span.after?.document)
        #expect(after.jsonData != held.jsonData)
        #expect(try await mine.verseHighlights(translationID: "KJVs", bookNumber: 19, chapterNumber: 1).count == 2)
        #expect(after.jsonData == (try await mine.personalHighlightsDocument(
            translationID: "KJVs", moduleID: "psalms-highlights", name: "Psalms", setID: "set-1"
        )).jsonData)

        let new = try await fresh.importHighlightSetForSync(from: file, setID: "set-1", moduleID: "psalms-highlights")
        #expect(new.before == nil, "not here before")
        #expect(new.after?.document != nil)

        // A set here with no highlights has no document, and is still told
        // from one that isn't here.
        let (empty, emptyRoot) = try library()
        defer { try? FileManager.default.removeItem(at: emptyRoot) }
        _ = try await empty.saveHighlightSet(LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs"))
        try await empty.saveHighlightTheme(LampHighlightTheme(setID: "set-1", color: "FFCC00", style: .highlight, name: "Promises"))
        let first = try await empty.importHighlightSetForSync(from: file, setID: "set-1", moduleID: "psalms-highlights")
        #expect(first.before?.set.name == "Psalms")
        #expect(first.before?.document == nil)
        #expect(first.before?.themes.map(\.name) == ["Promises"], "with its themes, which the set's own row doesn't carry")
    }
}
