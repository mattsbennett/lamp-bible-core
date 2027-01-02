import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampSyncEditableModulePassTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let notes = "Notes/study.lamp"
    private let writing = "Writing/study.lamp"
    private let first = 1_001_001
    private let modified = Date(timeIntervalSince1970: 1_700_000_000)
    private let media = #"[{"id":"pic","type":"image","filename":"sun.png","mimeType":"image/png"}]"#

    private func create(_ kind: LampModuleKind, in client: Client) async throws {
        try await client.library.createEditableModule(
            kind: kind, name: "Old", version: "1", id: "study", renamedAt: 1_000
        )
    }

    private func add(_ key: String, kind: LampModuleKind, in client: Client, picture: Bool = false) async throws {
        if kind == .notes {
            let verse = key == "a" ? first : first + 1
            try await client.library.saveVerseNote(LampVerseNote(
                id: "study:\(verse)", moduleID: "study", reference: verse, content: key,
                mediaJSON: picture ? media : nil, lastModified: modified
            ), preserveLastModified: true)
        } else {
            try await client.library.savePersonalDevotional(LampDevotional(
                id: key, moduleID: "study", moduleName: "Old", title: key, content: key,
                mediaJSON: picture ? media : "[]", created: modified, lastModified: modified
            ), preserveLastModified: true)
        }
    }

    private func items(_ kind: LampModuleKind, in library: LampLibrary) async throws -> [String] {
        if kind == .notes {
            return try await library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: "study").map(\.content).sorted()
        }
        return try await library.devotionals(moduleID: "study").map(\.content).sorted()
    }

    /// Establish agreement before an arrival so a download, rather than
    /// the first meeting's reconciliation, tests the install's digest.
    private func agree(_ kind: LampModuleKind, _ a: Client, _ b: Client) async throws {
        try await create(kind, in: a)
        try await create(kind, in: b)
        _ = try await a.pass()
        _ = try await b.pass()
        try #require(a.lastOutcome?.failures == [])
        try #require(b.lastOutcome?.failures == [])
    }

    typealias Collection = LampSyncLibraryPassInstallChecksTests.Collection

    private func requireAgreedExport(_ client: Client, _ path: String) async throws {
        let side = LampSyncLibrarySide(
            library: client.library, workspace: client.root.appendingPathComponent(UUID().uuidString),
            readRemote: { _ in throw CocoaError(.fileReadNoSuchFile) }
        )
        let files = try await side.editableCollections { _ in LampSyncFolderLayout.remoteModuleID(of: path) }
        let file = try #require(files.candidates.first { $0.path == path })
        let digest = try LampSyncContentRevision.digest(forFileAt: file.url)
        try #require(client.record(path)?.uploadedDigest == digest)
    }

    /// The receiving pass can still take in a repair. Neither library
    /// has anything more to publish, including in two further rounds.
    private func settle(_ a: Client, _ b: Client) async throws {
        for client in [a, b] {
            _ = try await client.pass()
            try #require(client.lastOutcome?.failures == [])
            try #require(client.lastOutcome?.uploaded == [])
        }
        for _ in 0..<2 {
            try await a.expectQuietPass()
            try await b.expectQuietPass()
        }
    }

    private func holdsItem(_ kind: Collection, in library: LampLibrary) async throws -> Bool {
        switch kind {
        case .notes: return try await !library.verseNotes(reference: first).isEmpty
        case .notesModule: return try await !library.verseNotes(reference: first, moduleID: "study").isEmpty
        case .writing: return try await library.personalDevotional(id: "advent") != nil
        case .writingModule: return try await library.storedWriting(moduleID: "study", id: "advent") != nil
        case .highlights:
            return try await !library.verseHighlights(translationID: "KJVs", reference: 19_001_001).isEmpty
        }
    }

    @Test(arguments: Collection.allCases)
    func aRestoredItemGoesBackUpOnDownload(_ kind: Collection) async throws {
        try await withClients { a, b in
            let path = try await b.holding(kind).path
            let original = b.root.appendingPathComponent("original.lamp")
            try #require(b.store.body(at: path)).write(to: original)
            if kind == .notesModule || kind == .writingModule {
                _ = try await a.library.importEditableModule(from: original)
            }
            _ = try await a.pass()
            _ = try await b.pass()
            try #require(try await holdsItem(kind, in: a.library))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                switch kind {
                case .notes, .notesModule:
                    let id = kind == .notes ? LampPersonalModule.notes.id : "study"
                    try await a.library.deleteVerseNote(id: LampLibrary.noteID(moduleID: id, reference: first))
                case .writing: try await a.library.deletePersonalDevotional(id: "advent")
                case .writingModule: try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "advent")
                case .highlights: try await a.library.deleteVerseHighlights(setID: "set-1", reference: 19_001_001)
                }
            }
            _ = try await a.pass()
            try #require(a.lastOutcome?.uploaded == [path])
            try #require(try await !holdsItem(kind, in: a.library))

            // The ledger reached B before the changed file. A hand import
            // now moves presence while restoring the exact agreed export.
            try await b.library.mergePersonalDeletionLedger(a.library.personalDeletionLedger())
            try await b.library.applyPersonalDeletionLedger()
            try #require(try await !holdsItem(kind, in: b.library))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                switch kind {
                case .notesModule, .writingModule: _ = try await b.library.importEditableModule(from: original)
                case .writing: _ = try await b.library.importPersonalDevotional(from: original)
                case .notes, .highlights: _ = try await b.library.importPersonalStudyData(from: original)
                }
            }
            try await requireAgreedExport(b, path)
            _ = try await b.pass()
            try #require(b.lastOutcome?.failures == [])
            #expect(b.lastOutcome?.reconciled == [path])
            #expect(b.lastOutcome?.installed.contains(path) == false)
            #expect(b.lastOutcome?.uploaded == [path])
            try await settle(a, b)
            #expect(try await holdsItem(kind, in: a.library))
            #expect(try await holdsItem(kind, in: b.library))
        }
    }

    private final class MissingRevision: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        @TaskLocal static var omit = false

        override func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            guard let file = try await super.read(path: path, into: url) else { return nil }
            return Self.omit && path == "Writing/writing.lamp" ? LampSyncDownloadedFile(url: file.url, revision: nil) : file
        }
    }

    @Test(arguments: [false, true])
    func anEmptiedCollectionGetsItsWritingBack(missingRevision: Bool) async throws {
        let a = try Client(sharing: MissingRevision())
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        _ = try await a.pass()
        _ = try await b.pass()
        _ = try await a.pass()
        let path = try await b.holding(.writing).path
        let empty = try await a.library.personalArchive(.writing, moduleID: "writing")
        _ = try await a.store.write(empty, to: path, condition: .unconditional)
        try await requireAgreedExport(b, path)
        _ = try await MissingRevision.$omit.withValue(missingRevision) { try await b.pass() }
        try #require(b.lastOutcome?.failures == [])
        if missingRevision {
            #expect(b.lastOutcome?.uploaded == [])
            #expect(b.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: empty))
            _ = try await b.pass()
        }
        #expect(b.lastOutcome?.uploaded == [path])
        try await settle(a, b)
        #expect(try await holdsItem(.writing, in: a.library))
    }

    @Test(arguments: [1_000_001, 67_001_001])
    func aRefusedNoteOnBothDevicesDoesNotBounce(reference: Int) async throws {
        try await withClients { a, b in
            let path = "Notes/notes.lamp"
            for client in [a, b] {
                try await client.library.setPersonalVerseNote(reference: reference, content: "Refused")
            }
            _ = try await a.pass()
            _ = try await b.pass()
            _ = try await a.pass()
            try await requireAgreedExport(b, path)
            try await a.library.setPersonalVerseNote(reference: first, content: "New")
            _ = try await a.pass()
            try #require(a.lastOutcome?.uploaded == [path])
            try await settle(b, a)
            #expect(try await b.library.verseNotes(reference: first).first?.content == "New")
            #expect(try await b.library.verseNotes(reference: reference).first?.content == "Refused")
        }
    }

    // The compiler refuses these marks today. A file that already carries
    // one still answers for the same mark in the library.
    @Test(arguments: [19_001_001, 67_001_001])
    func aRefusedHighlightStillAnswersItsKey(reference: Int) async throws {
        try await withClients { a, b in
            let path = try await a.holding(.highlights).path
            let moduleID = try #require(LampSyncFolderLayout.remoteModuleID(of: path))
            let end = reference == 19_001_001 ? 0 : 7
            try await b.library.saveVerseHighlight(
                translationID: "KJVs", reference: reference, startOffset: 0, endOffset: end, setID: "set-1"
            )
            let database = a.root.appendingPathComponent("changed.sqlite")
            try LampZlib.decompress(#require(a.store.body(at: path)), to: database)
            let queue = try DatabaseQueue(path: database.path)
            try await queue.write { db in
                try db.execute(sql: "UPDATE highlights SET ref = ?, ec = ?", arguments: [reference, end])
                try db.execute(sql: "UPDATE highlight_meta SET last_modified = 4102444800, name = 'New'")
            }
            try queue.close()
            let file = a.root.appendingPathComponent("changed.lamp")
            try LampZlib.compress(Data(contentsOf: database)).write(to: file)
            let merged = try await b.library.importHighlightSetForSyncReporting(
                from: file, setID: "set-1", moduleID: moduleID
            )
            #expect(merged.after?.set.name == "New")
            #expect(!merged.heldBeyondFile)
        }
    }

    private func passWithoutFailures(_ client: Client) async throws {
        _ = try await client.pass()
        try #require(client.lastOutcome?.failures == [])
    }

    @Test func crossedRefusedNotesSettleAfterAnEdit() async throws {
        try await withClients { a, b in
            let path = "Notes/notes.lamp"
            try await a.library.setPersonalVerseNote(reference: 1_000_001, content: "A")
            try await b.library.setPersonalVerseNote(reference: 67_001_001, content: "B")
            for client in [a, b] { try await passWithoutFailures(client) }
            try await a.library.setPersonalVerseNote(reference: first, content: "Shared")
            for client in [a, b, a] {
                try await passWithoutFailures(client)
                try #require(client.lastOutcome?.uploaded == [path])
            }
            try await settle(b, a)
            #expect(try await b.library.verseNotes(reference: first).first?.content == "Shared")
            #expect(try await a.library.verseNotes(reference: 1_000_001).first?.content == "A")
            #expect(try await b.library.verseNotes(reference: 67_001_001).first?.content == "B")
        }
    }

    private func splitWritings(_ client: Client, personal: String, module: [String]) async throws {
        try await create(.devotional, in: client)
        try await holdWriting(personal, in: client)
        for key in module { try await add(key, kind: .devotional, in: client) }
        try await passWithoutFailures(client)
    }

    @Test func crossedWritingsSettle() async throws {
        try await withClients { a, b in
            try await splitWritings(a, personal: "X", module: ["Y"])
            try await splitWritings(b, personal: "Y", module: ["X"])
            for client in [a, b] {
                try await passWithoutFailures(client)
                try #require(Set(client.lastOutcome?.uploaded ?? []) == [writing, "Writing/writing.lamp"])
            }
            try await settle(a, b)
            #expect(try await items(.devotional, in: a.library) == ["Y"])
            #expect(try await items(.devotional, in: b.library) == ["X"])
        }
    }

    @Test func crossedLegacyModuleKeysSettle() async throws {
        try await withClients { a, b in
            for (client, key, blocked) in [(a, "a", first + 1), (b, "b", first)] {
                try await create(.notes, in: client)
                try await client.library.plantVerseNote(LampVerseNote(
                    id: "study:\(blocked)", reference: blocked, content: "Legacy", lastModified: modified
                ), preserveLastModified: true)
                try await add(key, kind: .notes, in: client)
                try await passWithoutFailures(client)
            }
            for client in [a, b] {
                try await passWithoutFailures(client)
                try #require(client.lastOutcome?.uploaded.contains(notes) == true)
            }
            try await settle(a, b)
            #expect(try await items(.notes, in: a.library) == ["a"])
            #expect(try await items(.notes, in: b.library) == ["b"])
        }
    }

    @Test func aSecondRestorationOfTheSameBytesGoesBackUp() async throws {
        try await withClients { a, b in
            let path = try await b.holding(.notesModule).path
            let original = b.root.appendingPathComponent("original.lamp")
            try #require(b.store.body(at: path)).write(to: original)
            _ = try await a.library.importEditableModule(from: original)
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            for time in [deletion, deletion + 20_000] {
                try await LampLibrary.$fixedMilliseconds.withValue(time) {
                    try await a.library.deleteVerseNote(id: "study:\(first)")
                }
                try await passWithoutFailures(a)
                try #require(a.lastOutcome?.uploaded == [path])
                try await b.library.mergePersonalDeletionLedger(a.library.personalDeletionLedger())
                try await b.library.applyPersonalDeletionLedger()
                try #require(try await !holdsItem(.notesModule, in: b.library))
                _ = try await LampLibrary.$fixedMilliseconds.withValue(time + 10_000) {
                    try await b.library.importEditableModule(from: original)
                }
                try await requireAgreedExport(b, path)
                try await passWithoutFailures(b)
                try #require(b.lastOutcome?.uploaded == [path])
                try await settle(a, b)
                try #require(try await holdsItem(.notesModule, in: a.library))
            }
        }
    }

    @Test func aRefusedNoteEarnsOneMoreOfferAfterAnEdit() async throws {
        try await withClients { a, b in
            let path = "Notes/notes.lamp"
            for (index, content) in ["Original", "Edited"].enumerated() {
                try await a.library.setPersonalVerseNote(reference: 1_000_001, content: content)
                // Publish the save first so the next download alone earns the offer.
                try await passWithoutFailures(a)
                try await passWithoutFailures(b)
                try #require(try await b.library.verseNotes(reference: 1_000_001).isEmpty)
                for attempt in 0..<2 {
                    let verse = first + 2 * index + attempt
                    try await b.library.setPersonalVerseNote(reference: verse, content: "Shared")
                    try await passWithoutFailures(b)
                    try #require(b.lastOutcome?.uploaded == [path])
                    try await passWithoutFailures(a)
                    try #require(try await a.library.verseNotes(reference: verse).first?.content == "Shared")
                    #expect(a.lastOutcome?.uploaded == (attempt == 0 ? [path] : []))
                    try await passWithoutFailures(b)
                }
            }
            try await settle(a, b)
        }
    }

    @Test func aRefusedNoteIsNotOfferedOnEachPeerEdit() async throws {
        try await withClients { a, b in
            let path = "Notes/notes.lamp"
            try await a.library.setPersonalVerseNote(reference: 1_000_001, content: "Refused")
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            for index in 0..<3 {
                try await b.library.setPersonalVerseNote(reference: first + index, content: "Edit \(index)")
                try await passWithoutFailures(b)
                try #require(b.lastOutcome?.uploaded == [path])
                try await passWithoutFailures(a)
                #expect(a.lastOutcome?.uploaded == (index == 0 ? [path] : []))
                #expect(try await a.library.verseNotes(reference: first + index).first?.content == "Edit \(index)")
                try await passWithoutFailures(b)
            }
            try await settle(a, b)
        }
    }

    @Test func anInterruptedMergeOffersAgainBeforeRecordsAreSaved() async throws {
        struct Interrupted: Error {}
        let client = try Client(sharing: RefusingStore())
        defer { client.remove() }
        let path = try await client.holding(.notes).path
        let empty = try LampPersonalNotesFile.archive([], moduleID: "notes")
        _ = try await client.store.write(empty, to: path, condition: .unconditional)
        let side = LampSyncLibrarySide(
            library: client.library, workspace: client.root.appendingPathComponent("interrupted"),
            readRemote: { _ in throw CocoaError(.fileReadNoSuchFile) }
        )
        let pass = LampSyncBundlePass(store: client.store, library: side, source: client.source)
        var records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
        // The repair PUT fails and the bundle update throws. Lose the in-memory
        // records just as a crash before the caller saves them would.
        do {
            _ = try await RefusingStore.$interruption.withValue(.refuse) {
                try await pass.run(gathering: {
                    let files = try await side.editableCollections { _ in nil }
                    let file = try #require(files.candidates.first { $0.path == path })
                    var gathered = LampSyncBundlePass.Gathered()
                    gathered.local = [LampSyncLocalFile(
                        path: path, kind: file.kind, url: file.url,
                        digest: try LampSyncContentRevision.digest(forFileAt: file.url)
                    )]
                    return gathered
                }, records: &records, contributing: { _ in throw Interrupted() })
            }
            Issue.record("The bundle update should have thrown")
        } catch is Interrupted {}
        try #require(records.record(path, in: client.source)?.offered?.count == 1)
        try #require(records.record(path, in: client.source)?.uploadedDigest == LampSyncContentRevision.digest(for: empty))
        #expect(client.record(path)?.offered == nil)
        try await passWithoutFailures(client)
        #expect(client.lastOutcome?.uploaded == [path])
    }

    @Test func crossedWritingsSettleWithoutADownloadRevision() async throws {
        let a = try Client(sharing: MissingRevision())
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        let path = "Writing/writing.lamp"
        try await splitWritings(a, personal: "X", module: ["Y"])
        try await splitWritings(b, personal: "Y", module: ["X"])
        try await MissingRevision.$omit.withValue(true) {
            for client in [a, b] {
                // As if this pass were the first to finish here.
                try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: client.library.rootURL).path).write {
                    try LampSyncServersMet.forget($0)
                }
                let remote = try #require(client.store.body(at: path))
                try await passWithoutFailures(client)
                // Its own rows are still to go up.
                let taken = try await client.library.syncServersMet().server(source: client.source, account: nil)
                #expect(taken?.collections == [.init(path: path)])
                try #require(client.lastOutcome?.installed.contains(path) == true)
                try #require(client.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: remote))
                try await passWithoutFailures(client)
                try #require(client.lastOutcome?.uploaded.contains(path) == true)
                let sent = try await client.library.syncServersMet().server(source: client.source, account: nil)
                #expect(sent?.collections.map { $0.number != nil } == [true])
            }
            // The listing still has a revision, so GETs can repeat. PUTs must stop.
            for client in [a, b, a, b] {
                try await passWithoutFailures(client)
                try #require(client.lastOutcome?.uploaded == [])
            }
        }
        try await settle(a, b)
    }

    @Test func threeLibrariesRememberAlternatingOmissions() async throws {
        try await withClients { a, b in
            let c = try Client(sharing: a.store)
            defer { c.remove() }
            try await splitWritings(a, personal: "Z", module: ["X", "Y"])
            try await splitWritings(b, personal: "X", module: ["Y", "Z"])
            try await splitWritings(c, personal: "Y", module: ["Z", "X"])
            // Each peer omits a different row. Reverse direction to offer
            // the other one, then repeat the first omission.
            for client in [a, b, c, b, a, c] {
                try await passWithoutFailures(client)
                try #require(client.lastOutcome?.uploaded.contains(writing) == true)
            }
            for client in [a, b, c] {
                try await passWithoutFailures(client)
                try #require(client.lastOutcome?.uploaded == [])
            }
            for client in [a, b, c, a, b, c] { try await client.expectQuietPass() }
        }
    }

    @Test func aLargeOmissionHasOneStableOffer() async throws {
        try await withClients { a, b in
            let empty = a.root.appendingPathComponent("empty.lamp")
            try LampPersonalNotesFile.archive([], moduleID: "notes").write(to: empty)
            for index in 0..<32 {
                try await b.library.setPersonalVerseNote(reference: first + index, content: "Note")
            }
            let small = try await b.library.importNotesForSyncReporting(from: empty)
            #expect(small.offers.count == 32)
            try await b.library.setPersonalVerseNote(reference: first + 32, content: "More")
            let large = try await b.library.importNotesForSyncReporting(from: empty)
            #expect(large.offers.count == 1)
            let again = try await b.library.importNotesForSyncReporting(from: empty)
            #expect(again.offers == large.offers)
            try await b.library.setPersonalVerseNote(reference: first, content: "Changed")
            let changed = try await b.library.importNotesForSyncReporting(from: empty)
            #expect(changed.offers != large.offers)
        }
    }

    @Test func aMissingLegacyVerseInMyNotesGoesBackUp() async throws {
        try await withClients { a, b in
            let path = "Notes/notes.lamp"
            try await b.library.plantVerseNote(LampVerseNote(
                id: "legacy", reference: first, content: "Legacy", lastModified: modified
            ), preserveLastModified: true)
            _ = try await b.pass()
            try await requireAgreedExport(b, path)
            let empty = try await a.library.personalArchive(.notes, moduleID: "notes")
            _ = try await a.store.write(empty, to: path, condition: .unconditional)
            _ = try await b.pass()
            try #require(b.lastOutcome?.uploaded == [path])
            let sent = try await b.reading(path)
            #expect(try await sent.verseNotes(reference: first).first?.content == "Legacy")
            try await b.expectQuietPass()
        }
    }

    private final class RefusingStore: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        enum Interruption {
            case replace(Data)
            case refuse
        }
        @TaskLocal static var interruption: Interruption?

        override func write(fileAt url: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            if path == "Notes/notes.lamp", let interruption = Self.interruption {
                switch interruption {
                case .replace(let winner):
                    _ = try await super.write(winner, to: path, condition: .unconditional)
                case .refuse:
                    throw LampSyncConditionalWrite.WriteError.conflict
                }
            }
            return try await super.write(fileAt: url, to: path, condition: condition)
        }
    }

    @Test(arguments: [false, true])
    func aRefusedRepairKeepsTheDownloadAndRetries(serverChanged: Bool) async throws {
        let b = try Client(sharing: RefusingStore())
        defer { b.remove() }
        let path = try await b.holding(.notes).path
        let empty = try LampPersonalNotesFile.archive([], moduleID: "notes")
        let revision = try await b.store.write(empty, to: path, condition: .unconditional)
        let winner = try LampPersonalNotesFile.archive([
            LampVerseNote(id: "extra", reference: first + 1, content: "Extra", lastModified: modified)
        ], moduleID: "notes")
        try await requireAgreedExport(b, path)
        // The competing PUT lands after the GET, just before the repair's condition is tested.
        _ = try await RefusingStore.$interruption.withValue(serverChanged ? .replace(winner) : .refuse) {
            try await b.pass()
        }
        #expect(b.lastOutcome?.reconciled == [path])
        #expect(b.lastOutcome?.uploaded == [])
        #expect(b.lastOutcome?.failures == ["\(path): \(LampSyncConditionalWrite.WriteError.conflict.localizedDescription)"])
        #expect(b.store.body(at: path) == (serverChanged ? winner : empty))
        #expect(b.record(path)?.installedRevision == revision)
        #expect(b.record(path)?.uploadedDigest == LampSyncContentRevision.digest(for: empty))
        _ = try await b.pass()
        try #require(b.lastOutcome?.uploaded == [path])
        let sent = try await b.reading(path)
        #expect(try await sent.verseNotes(reference: first).first?.content == "In the beginning.")
        if serverChanged {
            #expect(try await sent.verseNotes(reference: first + 1).first?.content == "Extra")
        }
        try await b.expectQuietPass()
    }

    @Test func aLaterNoteAndAnIncomingVerseGoUpTogether() async throws {
        try await withClients { a, b in
            let path = try await b.holding(.notes).path
            _ = try await a.pass()
            _ = try await b.pass()
            let store = b.store
            let rows = [
                LampVerseNote(id: "old", reference: first, content: "Old", lastModified: modified),
                LampVerseNote(id: "extra", reference: first + 1, content: "Extra", lastModified: modified)
            ]
            let file = try LampPersonalNotesFile.archive(rows, moduleID: "notes")
            _ = try await store.write(file, to: path, condition: .unconditional)
            // A second revision between listing and GET. Only the latter
            // authorizes the repair, and it must carry both verses.
            store.beforeDownload(path) {
                _ = try await store.write(file, to: path, condition: .unconditional)
            }
            try await requireAgreedExport(b, path)
            _ = try await b.pass()
            #expect(b.lastOutcome?.uploaded == [path])
            try #require(b.lastOutcome?.failures == [])
            try await settle(a, b)
            for client in [a, b] {
                #expect(try await client.library.verseNotes(reference: first).first?.content == "In the beginning.")
                #expect(try await client.library.verseNotes(reference: first + 1).first?.content == "Extra")
            }
        }
    }

    @Test(arguments: [
        "DELETE FROM highlights",
        "DELETE FROM highlight_themes",
        "UPDATE highlight_meta SET last_modified = 1, name = 'Old'",
    ])
    func aHighlightSetOffersEachMissingMarkThemeOrNewerSetOnce(_ change: String) async throws {
        try await withClients { a, b in
            let path = try await b.holding(.highlights).path
            _ = try await a.pass()
            _ = try await b.pass()
            let database = a.root.appendingPathComponent("changed.sqlite")
            try LampZlib.decompress(#require(a.store.body(at: path)), to: database)
            let queue = try DatabaseQueue(path: database.path)
            try await queue.write { db in
                try db.execute(sql: change)
            }
            try queue.close()
            let file = try LampZlib.compress(Data(contentsOf: database))
            _ = try await a.store.write(file, to: path, condition: .unconditional)
            try await requireAgreedExport(b, path)
            _ = try await b.pass()
            #expect(b.lastOutcome?.uploaded == [path])
            try await settle(a, b)
            let sent = try await b.reading(path)
            #expect(try await holdsItem(.highlights, in: sent))
            #expect(try await sent.highlightThemes(setID: "set-1").first?.name == "Promises")
            #expect(try await sent.highlightSets().first?.name == "Psalms")

            _ = try await a.store.write(file, to: path, condition: .unconditional)
            try await passWithoutFailures(b)
            #expect(b.lastOutcome?.uploaded == [])
            #expect(b.lastOutcome?.installed.contains(path) == true)
            try await b.expectQuietPass()
        }
    }

    @Test func enrichingAWritingStillPublishesItsLaterSecond() async throws {
        try await withClients { a, b in
            let path = try await b.holding(.writing).path
            _ = try await a.pass()
            _ = try await b.pass()
            let local = try #require(try await b.library.personalDevotional(id: "advent"))
            try #require(local.mediaJSON == nil)
            let older = LampDevotional(
                id: local.id, moduleID: local.moduleID, moduleName: local.moduleName,
                title: local.title, content: local.content, mediaJSON: "[]",
                created: local.created, lastModified: modified
            )
            let file = try LampPersonalWritingFile.archive([older], moduleID: "writing")
            _ = try await a.store.write(file, to: path, condition: .unconditional)
            try await requireAgreedExport(b, path)
            _ = try await b.pass()
            #expect(b.lastOutcome?.uploaded == [path])
            try await settle(a, b)
            let sent = try await b.reading(path).personalDevotional(id: "advent")
            #expect(sent?.lastModified == local.lastModified)
            #expect(sent?.mediaJSON == "[]")
        }
    }

    @Test(arguments: [false, true])
    func enrichingAWritingRespectsDifferentBlocks(newer: Bool) async throws {
        try await withClients { a, b in
            let path = "Writing/writing.lamp"
            let local = LampDevotional(
                id: "advent", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                title: "Advent", content: "Text",
                contentJSON: #"[{"type":"paragraph","id":"local","content":{"text":"Text"}}]"#,
                created: modified, lastModified: modified
            )
            try await b.library.savePersonalDevotional(local, preserveLastModified: true)
            _ = try await b.pass()
            try await requireAgreedExport(b, path)
            let incoming = LampDevotional(
                id: local.id, moduleID: local.moduleID, moduleName: local.moduleName,
                title: local.title, content: local.content,
                contentJSON: #"[{"type":"paragraph","id":"remote","content":{"text":"Text"}}]"#,
                mediaJSON: "[]", created: modified, lastModified: newer ? modified.addingTimeInterval(1) : modified
            )
            let file = try LampPersonalWritingFile.archive([incoming], moduleID: "writing")
            _ = try await a.store.write(file, to: path, condition: .unconditional)
            _ = try await b.pass()
            #expect(b.lastOutcome?.uploaded == [])
            #expect(b.lastOutcome?.failures == [])
            let held = try #require(try await b.library.personalDevotional(id: local.id))
            #expect(held.contentJSON == (newer ? incoming.contentJSON : local.contentJSON))
            #expect(held.lastModified == incoming.lastModified)
            #expect(try await b.library.pendingSyncConflicts().count == (newer ? 0 : 1))
            try await b.expectQuietPass()
        }
    }

    @Test func aCompleteDownloadRecordsTheLocalEncoding() async throws {
        try await withClients { a, b in
            let path = try await b.holding(.notes).path
            _ = try await a.pass()
            _ = try await b.pass()
            let own = try #require(b.record(path)?.uploadedDigest)
            let other = try LampSyncEditableInstallChecks.respelled(#require(b.store.body(at: path)), at: path)
            _ = try await a.store.write(other, to: path, condition: .unconditional)
            try await requireAgreedExport(b, path)
            _ = try await b.pass()
            #expect(b.lastOutcome?.installed.contains(path) == true)
            try #require(b.lastOutcome?.uploaded == [])
            try #require(b.record(path)?.uploadedDigest == own)
            #expect(own != LampSyncContentRevision.digest(for: other))
            try await settle(a, b)
        }
    }

    @Test func aTieWaitsForBothReaders() async throws {
        try await withClients { a, b in
            let path = "Notes/notes.lamp"
            for (client, text) in [(a, "A"), (b, "B")] {
                try await client.library.saveVerseNote(LampVerseNote(
                    id: LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: first),
                    reference: first, content: text, lastModified: modified
                ), preserveLastModified: true)
            }
            _ = try await b.pass()
            _ = try await a.pass()
            try #require(try await a.library.pendingSyncConflicts().count == 1)
            try await requireAgreedExport(b, path)
            _ = try await b.pass()
            try #require(b.lastOutcome?.uploaded == [])
            #expect(try await b.library.pendingSyncConflicts().count == 1)
            try await settle(a, b)
            #expect(try await a.library.verseNotes(reference: first).first?.content == "A")
            #expect(try await b.library.verseNotes(reference: first).first?.content == "B")
        }
    }

    @Test func aWritingHeldElsewhereDoesNotSendTheEmptyModuleBack() async throws {
        try await withClients { a, b in
            try await agree(.devotional, a, b)
            try await holdWriting("a", in: b)
            _ = try await b.pass()
            try await add("a", kind: .devotional, in: a)
            _ = try await a.pass()
            try await requireAgreedExport(b, writing)
            _ = try await b.pass()
            #expect(b.lastResult?.skippedItems.map(\.path) == [writing])
            try #require(b.lastOutcome?.uploaded == [])
            try await settle(a, b)
            #expect(try await items(.devotional, in: b.library).isEmpty)
            #expect(try await items(.devotional, in: a.library) == ["a"])
            #expect(try await b.library.personalDevotional(id: "a") != nil)
        }
    }

    private func olderFile(flag: DatabaseValue = 1.databaseValue) throws -> Data {
        let note = LampVerseNote(id: "old", reference: first, content: "a", lastModified: modified)
        return try LampPersonalFile.archive(
            kind: .notes, moduleID: "study", schema: LampPersonalFile.metaSchema + LampPersonalNotesFile.schema
        ) { db in
            try db.execute(sql: "INSERT INTO module_meta(id, name, is_editable) VALUES ('study', 'Old', ?)",
                           arguments: [flag])
            try LampPersonalNotesFile.write(note, moduleID: "study", into: db)
        }
    }

    private func picture(_ kind: LampModuleKind, in client: Client) -> URL {
        let folder = kind == .notes ? "Notes/module-study" : "Devotionals/a"
        return client.library.rootURL.appendingPathComponent("Media/\(folder)/sun.png")
    }

    private func placePicture(_ kind: LampModuleKind, in client: Client) throws {
        let url = picture(kind, in: client)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([42]).write(to: url)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func anEditableModuleIsPublishedAtItsPath(kind: LampModuleKind) async throws {
        let a = try Client()
        defer { a.remove() }
        try await create(kind, in: a)
        try await add("a", kind: kind, in: a)
        _ = try await a.pass()
        let path = kind == .notes ? notes : writing
        let bytes = try await a.library.editableModuleArchive(id: "study")
        #expect(a.store.body(at: path) == bytes)
        if kind == .notes {
            let mine = try await a.reading("Notes/notes.lamp")
            #expect(try await mine.verseNotes(reference: first).isEmpty)
        } else {
            let mine = try await a.library.personalArchive(.writing, moduleID: "writing")
            #expect(a.store.body(at: "Writing/writing.lamp") == mine)
        }
        try await a.expectQuietPass()
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func anArrivingFileMergesIntoTheModuleThatHoldsItsID(kind: LampModuleKind) async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(kind, a, b)
        try await add("a", kind: kind, in: a)
        _ = try await a.pass()
        #expect(try await b.pass().contains(kind == .notes ? notes : writing))
        #expect(b.lastOutcome?.failures == [])
        #expect(try await items(kind, in: b.library) == ["a"])
        #expect(try await b.library.installedModuleFiles().isEmpty)
        try await b.expectQuietPass()
        try await a.expectQuietPass()
    }

    @Test func aFileSayingReadOnlyStillMergesIntoAHeldModule() async throws {
        let b = try Client()
        defer { b.remove() }
        try await create(.notes, in: b)
        _ = try await b.pass()
        _ = try await b.store.write(olderFile(flag: 0.databaseValue), to: notes, condition: .unconditional)
        #expect(try await b.pass().contains(notes))
        #expect(try await items(.notes, in: b.library) == ["a"])
        #expect(b.lastOutcome?.uploaded.contains(notes) == true)
        try await b.expectQuietPass()
        let database = b.root.appendingPathComponent("sent.sqlite")
        try LampZlib.decompress(#require(b.store.body(at: notes)), to: database)
        let queue = try DatabaseQueue(path: database.path)
        let flag = try await queue.read { try Int.fetchOne($0, sql: "SELECT is_editable FROM module_meta") }
        #expect(flag == 1)
    }

    @Test(arguments: [false, true])
    func aDroppedRenameTimeGoesBackUp(bFirst: Bool) async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(.notes, a, b)
        let renamed = try await a.library.renameEditableModule(id: "study", name: "New")
        _ = try await a.pass()
        try #require(a.lastOutcome?.uploaded.contains(notes) == true)
        _ = try await a.store.write(olderFile(), to: notes, condition: .unconditional)
        let order = bFirst ? [b, a] : [a, b]
        try await requireAgreedExport(order[0], notes)
        _ = try await order[0].pass()
        #expect(order[0].lastOutcome?.uploaded == [notes])
        for _ in 0..<4 {
            for client in order {
                _ = try await client.pass()
                #expect(client.lastOutcome?.failures == [])
            }
        }
        for client in order {
            let module = try #require(try await client.library.editableModule(id: "study"))
            #expect(module.name == "New")
            #expect(module.renamedAt == renamed.renamedAt)
            #expect(try await items(.notes, in: client.library) == ["a"])
            try await client.expectQuietPass()
        }
    }

    @Test func aModuleDeletedDuringThePassIsNotBroughtBack() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(.notes, a, b)
        let previous = try #require(b.record(notes))
        try await add("a", kind: .notes, in: a)
        _ = try await a.pass()
        let library = b.library
        b.store.beforeDownload(notes) { try await library.deleteEditableModule(id: "study") }
        _ = try await b.pass()
        let error = LampSyncLibrarySide.PassError.deletedHereDuringThePass(notes)
        #expect(b.lastOutcome?.failures == ["\(notes): \(error.localizedDescription)"])
        #expect(try await library.editableModule(id: "study") == nil)
        #expect(try await library.installedModuleFiles().isEmpty)
        #expect(b.record(notes) == previous)
    }

    @Test func anErasedModuleWaitsForTheNextSync() async throws {
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        try await agree(.notes, a, b)
        let previous = try #require(b.record(notes))
        try await add("a", kind: .notes, in: a)
        _ = try await a.pass()
        let library = b.library
        b.store.beforeDownload(notes) { try await library.erasePersonalData(kinds: [.notes]) }
        _ = try await b.pass(here: "this iPhone")
        let error = LampSyncLibrarySide.PassError.erasedHereDuringThePass(notes, here: "this iPhone")
        #expect(b.lastOutcome?.failures == ["\(notes): \(error.localizedDescription)"])
        #expect(b.record(notes) == previous)
        #expect(try await library.pendingErasure().paths.contains(notes))
        _ = try await b.pass()
        #expect(b.lastOutcome?.installed.contains(notes) == true)
        #expect(try await library.pendingErasure().paths.isEmpty)
    }

    @Test func aRefusedModuleFileDoesNotBlockMyNotes() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(.notes, a, b)
        try await add("a", kind: .notes, in: b)
        try await b.library.setPersonalVerseNote(reference: first, content: "Mine")
        try await a.library.setPersonalVerseNote(reference: first + 1, content: "Theirs")
        _ = try await a.pass()
        let twins = ["one", "two"].map { LampVerseNote(id: $0, reference: first, content: $0, lastModified: modified) }
        let file = try LampPersonalNotesFile.archive(twins, moduleID: "study")
        _ = try await a.store.write(file, to: notes, condition: .unconditional)
        _ = try await b.pass()
        let outcome = try #require(b.lastOutcome)
        #expect(outcome.reconciled == ["Notes/notes.lamp"])
        #expect(outcome.failures == ["\(notes): A module with two notes on one verse is read-only."])
        #expect(try await b.library.verseNotes(reference: first + 1).first?.content == "Theirs")
        #expect(LampSyncModuleRefusals.isRefusal(LampLibrary.repeatedVerse))
        #expect(b.lastResult?.refusals == [])
        _ = try await b.pass()
        #expect(b.lastOutcome?.failures == outcome.failures)
        #expect(b.lastOutcome?.withheld.contains(notes) == false)
        #expect(b.lastResult?.refusals == [])
        #expect(try await items(.notes, in: b.library) == ["a"])
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func bothSidesChangedMergesAndRepublishes(kind: LampModuleKind) async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(kind, a, b)
        try await add("a", kind: kind, in: a)
        try await add("b", kind: kind, in: b)
        _ = try await a.pass()
        let path = kind == .notes ? notes : writing
        _ = try await b.pass()
        #expect(b.lastOutcome?.reconciled == [path])
        #expect(b.lastOutcome?.uploaded.contains(path) == true)
        #expect(try await items(kind, in: b.reading(path)) == ["a", "b"])
        _ = try await a.pass()
        #expect(try await items(kind, in: a.library) == ["a", "b"])
    }

    @Test func skippedItemsReachThePassResult() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(.notes, a, b)
        try await b.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: 1_000)
        try await b.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: "daily", moduleName: "Daily", title: "Held", content: "Here",
            created: modified, lastModified: modified
        ), preserveLastModified: true)
        try await b.library.plantVerseNote(LampVerseNote(
            id: "study:1001001", reference: first, content: "Legacy", lastModified: modified
        ), preserveLastModified: true)
        try await add("a", kind: .notes, in: a)
        try await a.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
            title: "Sunrise", content: "Away", created: modified, lastModified: modified
        ), preserveLastModified: true)
        _ = try await a.pass()
        _ = try await b.pass()
        let result = try #require(b.lastResult)
        #expect(result.outcome.failures == [])
        #expect(result.skippedItems == [
            .init(path: notes, kind: .note, title: "Genesis 1:1"),
            .init(path: "Writing/writing.lamp", kind: .devotional, title: "Sunrise")
        ])
        #expect(try await b.library.personalDevotionals().isEmpty)
        #expect(try await items(.notes, in: b.library).isEmpty)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func aModulesPicturesTravelWithIt(kind: LampModuleKind) async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await agree(kind, a, b)
        try placePicture(kind, in: a)
        try await add("a", kind: kind, in: a, picture: true)
        _ = try await a.pass()
        let path = kind == .notes ? "NoteMedia/study/sun.png" : "WritingMedia/study/a/sun.png"
        #expect(a.store.body(at: path) == Data([42]))
        let destination = picture(kind, in: b)
        let before = a.store.reads(of: path)
        if kind == .devotional {
            // A writer with a different SQLite header. Without the picture
            // the install cannot answer the digest of B's own spelling.
            let file = try #require(a.store.body(at: writing))
            let respelled = try LampSyncEditableInstallChecks.respelled(file, at: writing)
            _ = try await a.store.write(respelled, to: writing, condition: .unconditional)
        }
        _ = try await b.pass()
        #expect(b.lastOutcome?.failures == [])
        #expect(try await items(kind, in: b.library) == ["a"])
        #expect(try Data(contentsOf: destination) == Data([42]))
        try await b.expectQuietPass()
        #expect(a.store.reads(of: path) - before == 1)
    }

    @Test func concurrentMediaFetchesKeepEachResponse() {
        let learned = LampSyncLibrarySide.Learned()
        let folder = URL(fileURLWithPath: "/media")
        DispatchQueue.concurrentPerform(iterations: 128) { index in
            let path = "WritingMedia/study/\(index)/sun.png"
            let url = folder.appendingPathComponent(path)
            let file = LampSyncRemoteFile(data: Data([UInt8(index)]), revision: String(index))
            learned.note(fetched: file, at: path, placedAt: url)
            let response = learned.fetchedMedia(path)
            #expect(response?.url == url)
            #expect(response?.revision == file.revision)
            #expect(response?.digest == LampSyncContentRevision.digest(for: file.data))
        }
    }

    @Test func aFailedModuleExportDoesNotRepublishMyWriting() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await create(.devotional, in: b)
        try placePicture(.devotional, in: b)
        try await add("a", kind: .devotional, in: b, picture: true)
        _ = try await b.pass()

        // The arriving module lacks a, so only the export needs its picture.
        try await create(.devotional, in: a)
        try await add("b", kind: .devotional, in: a)
        let module = try await a.library.editableModuleArchive(id: "study")
        _ = try await a.store.write(module, to: writing, condition: .unconditional)
        let collection = "Writing/writing.lamp"
        try await a.library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
            title: "Mine", content: "Draft", created: modified, lastModified: modified
        ), preserveLastModified: true)
        let mine = try await a.library.personalArchive(.writing, moduleID: "writing")
        let other = try LampSyncEditableInstallChecks.respelled(mine, at: collection)
        _ = try await a.store.write(other, to: collection, condition: .unconditional)
        let url = picture(.devotional, in: b)
        b.store.beforeDownload(writing) { try FileManager.default.removeItem(at: url) }
        _ = try await b.pass()
        let outcome = try #require(b.lastOutcome)
        #expect(outcome.failures == [])
        #expect(outcome.installed == [writing, collection])
        #expect(try await items(.devotional, in: b.library) == ["a", "b"])
        await #expect(throws: LampWebDAVCompatibilityError.self) {
            try await b.library.editableModuleArchive(id: "study")
        }
        try placePicture(.devotional, in: b)
        _ = try await b.pass()
        #expect(b.lastOutcome?.failures == [])
        #expect(b.lastOutcome?.uploaded.contains(collection) == false)
    }

    @Test func aWritingMissingItsPictureIsHeldBackNotItsModule() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await create(.devotional, in: a)
        _ = try await a.pass()
        let server = try #require(a.store.body(at: writing))
        try await create(.devotional, in: b)
        try await add("a", kind: .devotional, in: b, picture: true)
        try await b.library.setPersonalVerseNote(reference: first, content: "Mine")
        _ = try await b.pass()
        #expect(b.lastOutcome?.failures == [])
        #expect(b.lastResult?.heldWritings.map(\.id) == ["a"])
        #expect(a.store.body(at: writing) == server)
        let mine = try await a.reading("Notes/notes.lamp")
        #expect(try await mine.verseNotes(reference: first).first?.content == "Mine")
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func anUnreferencedPictureOnDiskIsClaimedNotSent(kind: LampModuleKind) async throws {
        let a = try Client()
        defer { a.remove() }
        try await create(kind, in: a)
        try placePicture(kind, in: a)
        let path = kind == .notes ? "NoteMedia/study/sun.png" : "WritingMedia/study/a/sun.png"
        _ = try await a.pass()
        #expect(a.store.body(at: path) == nil)
        // Give this device a record for the member. With no record the
        // plan must read the server's bytes once to settle an if-absent write.
        try await add("a", kind: kind, in: a, picture: true)
        _ = try await a.pass()
        let revision = try #require(try await a.store.revision(path: path))
        try await add("a", kind: kind, in: a)
        #expect(try await a.library.editableModuleMedia(id: "study").candidates.isEmpty)
        _ = try await a.pass()
        #expect(a.lastOutcome?.failures == [])
        #expect(a.store.downloads(of: path) == 0)
        #expect(try await a.store.revision(path: path) == revision)
    }

    @Test(arguments: [Int64(-1), 0, Int64.max - 1, Int64.max])
    func createStoresNoTimeOtherDevicesWouldReadAsNone(time: Int64) async throws {
        let a = try Client()
        defer { a.remove() }
        try await a.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: time)
        let module = try #require(try await a.library.editableModule(id: "study"))
        #expect(module.renamedAt == (time == -1 || time == .max ? nil : time))
    }

    @Test func aQuietPassCompilesNoModule() async throws {
        let a = try Client()
        defer { a.remove() }
        try await create(.notes, in: a)
        try await a.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: 1_000)
        _ = try await a.pass()
        let warm = await a.library.personalArchiveCompiles
        #expect(warm == 4)
        try await a.expectQuietPass()
        #expect(await a.library.personalArchiveCompiles == warm)
        try await a.library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
            title: "Mine", content: "Draft", created: modified, lastModified: modified
        ), preserveLastModified: true)
        _ = try await a.pass()
        // Only My Writing recompiled. Both editable modules stayed warm.
        #expect(await a.library.personalArchiveCompiles == warm + 1)
        #expect(a.lastOutcome?.uploaded == ["Writing/writing.lamp"])
    }

    @Test func aTextFlagReadsAsReadOnly() async throws {
        let a = try Client()
        defer { a.remove() }
        let file = a.root.appendingPathComponent("study.lamp")
        try olderFile(flag: "yes".databaseValue).write(to: file)
        await #expect(throws: LampLibraryError.invalidPersonalContent("This module is read-only.")) {
            try await a.library.importEditableModule(from: file)
        }
        #expect(try await a.library.editableModule(id: "study") == nil)
    }
}

extension LampSyncEditableModulePassTests {
    private var deletion: Int64 { LampPinnedClock.afterAnyRealDate }

    private func withClients(_ body: (Client, Client) async throws -> Void) async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(deletion - 10_000) {
            try await body(a, b)
        }
    }

    private func threeQuietRounds(_ a: Client, _ b: Client) async throws {
        for _ in 0..<3 {
            for client in [a, b] {
                func downloads() -> [Int] {
                    client.store.paths.filter { !LampExactID.same($0, LampSyncFolderLayout.bundlePath) }
                        .map { client.store.downloads(of: $0) }
                }
                let before = downloads()
                try await client.expectQuietPass()
                #expect(downloads() == before)
                #expect(try await client.library.pendingSyncConflictPairs().isEmpty)
            }
        }
    }

    @Test(arguments: [false, true])
    func writingChoicesReachBothDevicesAndGoQuiet(keepBoth: Bool) async throws {
        try await withClients { a, b in
            for (client, body) in [(a, "Here"), (b, "There")] {
                try await client.library.savePersonalDevotional(LampDevotional(
                    id: "a", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                    title: "Dawn", content: body, mediaJSON: client === b && keepBoth ? media : "[]",
                    created: modified, lastModified: modified
                ), preserveLastModified: true)
            }
            if keepBoth { try placePicture(.devotional, in: b) }
            for client in [b, a, b] { _ = try await client.pass() }
            let first = try #require(try await a.library.pendingSyncConflictPairs().first)
            let second = try #require(try await b.library.pendingSyncConflictPairs().first)
            var newID: String?
            if keepBoth {
                let result = try #require(try await a.library.resolveWritingConflictKeepingBoth(
                    id: first.conflict.id, matching: first.copies, otherTitled: "Second"
                ))
                newID = result.copy.id
            } else {
                _ = try #require(try await a.library.resolveWritingConflict(
                    id: first.conflict.id, matching: first.copies, keeping: .thisDevice
                ))
                _ = try #require(try await b.library.resolveWritingConflict(
                    id: second.conflict.id, matching: second.copies, keeping: .otherDevice
                ))
            }
            for client in [a, b, a, b] { _ = try await client.pass() }
            for client in [a, b] {
                #expect(try await client.library.pendingSyncConflicts(kind: .devotional).isEmpty)
                #expect(try await client.library.heldWriting(id: "a")?.content == "Here")
                if let newID {
                    let copy = try #require(try await client.library.heldWriting(id: newID))
                    #expect(copy.content == "There")
                    #expect(copy.title == "Second")
                    let file = client.library.rootURL.appendingPathComponent("Media/Devotionals/\(newID)/sun.png")
                    #expect(try Data(contentsOf: file) == Data([42]))
                }
            }
            try await threeQuietRounds(a, b)
        }
    }

    private nonisolated func importDay(in library: LampLibrary) async throws -> LampWritingImportUndo {
        let store = library.writingImportStore(newWritingsInto: "study")
        let workspace = LampWritingImportNoWorkspace()
        let plan = try await LampWritingImport.plan([.init(
            path: "day.md", markdown: "---\nid: day\ntitle: Day\n---\nLight.", modified: Date(timeIntervalSince1970: 1_700_000_000)
        )], in: store, workspace: workspace)
        let result = try await LampWritingImport.apply(
            plan, selecting: Set(plan.items.map(\.id)), to: store, workspace: workspace
        )
        try #require(result.imported.count == 1)
        return result.undo
    }

    private nonisolated func undoDay(_ record: LampWritingImportUndo, in library: LampLibrary) async throws {
        let store = library.writingImportStore(newWritingsInto: "study")
        let undo = try await LampWritingImport.undo(record, in: store, workspace: LampWritingImportNoWorkspace())
        #expect(undo.undone == ["Day"])
    }

    @Test func aModuleImportAndUndoReachTheOtherDeviceAndGoQuiet() async throws {
        try await withClients { a, b in
            try await agree(.devotional, a, b)
            let record = try await importDay(in: a.library)
            for client in [a, b, a] { _ = try await client.pass() }
            try #require(try await b.library.storedWriting(moduleID: "study", id: "day")?.content == "Light.")
            try await undoDay(record, in: a.library)
            for client in [a, b, a, b] { _ = try await client.pass() }
            for client in [a, b] { #expect(try await client.library.heldWriting(id: "day") == nil) }
            try await threeQuietRounds(a, b)
        }
    }

    @Test func deletingAnAbsentWritingLeavesTheOtherDevicesCopy() async throws {
        try await withClients { a, b in
            try await b.library.savePersonalDevotional(LampDevotional(
                id: "only", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                title: "Once", content: "Still here", created: modified, lastModified: modified
            ), preserveLastModified: true)
            try await a.library.deletePersonalDevotional(id: "only")
            for client in [a, b, a, b] { _ = try await client.pass() }
            for client in [a, b] { #expect(try await client.library.heldWriting(id: "only")?.content == "Still here") }
            try await threeQuietRounds(a, b)
        }
    }

    @Test func importsRefuseInstalledWritingsAndFolderAliasesButAllowHeldOnes() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try await add("a", kind: .devotional, in: a)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try await checkRefusals(editable: a.library, installed: b.library)
        }
    }

    private nonisolated func checkRefusals(editable first: LampLibrary, installed second: LampLibrary) async throws {
        let editable = first.writingImportStore(newWritingsInto: "study")
        let installed = second.writingImportStore(newWritingsInto: LampPersonalModule.writing.id)
        #expect(try await editable.writingRefusal(id: "a") == nil)
        #expect(try await editable.writingRefusal(id: "A") != nil)
        #expect(try await installed.writingRefusal(id: "a") != nil)
        #expect(try await installed.writingRefusal(id: "A") != nil)
        #expect(try await installed.writingRefusal(id: "free") == nil)
    }

    private func deleteAndPublish(_ a: Client) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
            try await a.library.deleteEditableModule(id: "study")
        }
        _ = try await a.pass()
        try #require(a.lastOutcome?.failures == [])
    }

    private func lateEdit(in client: Client) async throws {
        try await client.library.saveVerseNote(LampVerseNote(
            id: "study:\(first)", moduleID: "study", reference: first, content: "Later",
            lastModified: Date(timeIntervalSince1970: 4_102_444_800)
        ), preserveLastModified: true)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func deletingHereDeletesItEverywhere(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            try await agree(kind, a, b)
            try placePicture(kind, in: a)
            try await add("a", kind: kind, in: a, picture: true)
            try await add("b", kind: kind, in: a)
            try await a.library.setPersonalVerseNote(reference: first, content: "Mine")
            _ = try await a.pass()
            _ = try await b.pass()
            try #require(try await items(kind, in: b.library) == ["a", "b"])
            try #require(FileManager.default.fileExists(atPath: picture(kind, in: b).path))

            try await deleteAndPublish(a)
            let path = kind == .notes ? notes : writing
            #expect(a.lastOutcome?.tombstoned == [path])
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == deletion)
            #expect(a.store.body(at: path) == nil)
            let ledger = try await a.library.personalDeletionLedger()
            for key in kind == .notes ? ["study:\(first)", "study:\(first + 1)"] : ["a", "b"] {
                #expect(ledger.entry(kind == .notes ? .note : .devotional, key)?.deletedAt == deletion)
            }
            _ = try await b.pass()
            #expect(b.lastOutcome?.failures == [])
            #expect(b.lastOutcome?.deletedLocally == [path])
            for client in [a, b] {
                #expect(try await client.library.editableModule(id: "study") == nil)
                #expect(!FileManager.default.fileExists(atPath: picture(kind, in: client).path))
                #expect(try await client.library.verseNotes(reference: first).first?.content == "Mine")
            }
        }
    }

    @Test func aDeletionHereAfterGatherDefersTheRemoteRemoval() async throws {
        try await withClients { a, b in
            try await agree(.notes, a, b)
            try await a.library.setPersonalVerseNote(reference: first, content: "From A")
            try await deleteAndPublish(a)

            // B gathered an editable export. By step 5 only an installed
            // archive could remain, and the gather saw no such archive.
            let library = b.library
            b.store.beforeDownload("Notes/notes.lamp") {
                try await library.deleteEditableModule(id: "study")
            }
            let log = Log()
            let diagnostic = "Sync did not see the installed archive for “study”. Lamp will check it again."
            _ = try await b.pass(log: { level, message, detail in
                if level == .warning, !message.contains("study"), detail == diagnostic {
                    log.increment()
                }
            })
            let outcome = try #require(b.lastOutcome)
            #expect(try await library.editableModule(id: "study") == nil)
            #expect(outcome.failures.isEmpty)
            #expect(outcome.deletedLocally.isEmpty)
            #expect(outcome.changedDuringPass == [notes])
            #expect(outcome.unobservedArchiveMessages == [diagnostic])
            #expect(log.lines == 1)
            let records = LampSyncFileRecords.load(fromLibraryAt: library.rootURL)
            #expect(records.record(notes, in: b.source) != nil)
        }
    }

    /// A client that owns its records, removal queue and gather.
    private func foreignPass(
        _ client: Client, kinds: Set<LampPersonalDataKind> = [.notes],
        highlightModuleID: (String) -> String? = { _ in "kjv-highlights" },
        additionalArchives: [LampSyncLocalFiles.Candidate] = [],
        removals: [String: Int64] = [:],
        plannedKinds: (LampSyncFileKind) -> Bool = { _ in true },
        receiving: (LampSyncLibrarySide) async throws -> Void = { _ in },
        check: (LampSyncLibrarySide.EditableCollections, LampSyncBundlePass.Gathered) throws -> Void = { _, _ in }
    ) async throws -> LampSyncBundlePass.Outcome {
        let library = client.library
        let pending = try await library.pendingErasure()
        var records = LampSyncFileRecords.load(fromLibraryAt: library.rootURL)
        let agreed = records
        try #require(pending.paths.isEmpty)
        let side = LampSyncLibrarySide(
            library: library, workspace: client.root.appendingPathComponent("foreign"), pendingErasure: pending
        ) { path in
            try #require(try await client.store.read(path: path)).data
        }
        let pass = LampSyncBundlePass(store: client.store, library: side, source: client.source, now: { self.deletion })
        var manifest = LampSyncLibraryManifest()
        return try await pass.run(gathering: {
            let installed = LampSyncLocalFiles.installedModules(try await library.installedModuleFiles())
            let collections = try await side.editableCollections(
                kinds: kinds, installed: installed.candidates + additionalArchives, manifest: manifest,
                highlightModuleID: highlightModuleID
            )
            var gathered = LampSyncBundlePass.Gathered()
            gathered.savedAt = collections.savedAt
            let archives = LampSyncLocalFiles.describe(collections.keptInstalled, digests: nil) { file, identity in
                gathered.savedAt[file.path] = side.noteInstalledArchive(
                    file, identity: identity, records: agreed, source: client.source, removedHere: removals[file.path] != nil
                )
            }
            gathered.local = archives.files + LampSyncLocalFiles.describe(collections.candidates).files
            gathered.refused = collections.refused
            gathered.heldWithoutAFile = collections.heldWithoutAFile
            gathered.withheld = collections.withheld
            gathered.withheld.formUnion(try await side.withheldPictures(
                memberPaths: Set(manifest.members.map(\.path)), queuedRemovals: removals
            ))
            gathered.deletedLocally = removals
            try check(collections, gathered)
            return gathered
        }, records: &records, plannedKinds: plannedKinds, receiving: { snapshot in
            manifest = snapshot.bundle.manifest
            if let ledger = LampSyncBundleLedgers.personalDeletions(in: snapshot.bundle) {
                try await side.applyPersonalDeletionLedger(ledger, from: .init(source: client.source))
            }
            try await receiving(side)
        })
    }

    private func foreignArchive(
        in client: Client
    ) async throws -> (LampSyncLibrarySide, LampSyncLocalFile, LampFileIdentity) {
        let side = LampSyncLibrarySide(library: client.library, workspace: client.root) { _ in
            throw CocoaError(.fileNoSuchFile)
        }
        let installed = LampSyncLocalFiles.installedModules(try await client.library.installedModuleFiles())
        var observed: (LampSyncLocalFile, LampFileIdentity)?
        _ = LampSyncLocalFiles.describe(installed.candidates, digests: nil) { observed = ($0, $1) }
        let (file, identity) = try #require(observed)
        return (side, file, identity)
    }

    @Test(arguments: [false, true])
    func aForeignRemovalDatesOnlyAHandPick(picked: Bool) async throws {
        try await withClients { a, b in
            let note = LampVerseNote(id: "study:\(first)", reference: first, content: "a", lastModified: modified)
            let url = b.root.appendingPathComponent("study.lamp")
            try LampPersonalNotesFile.archive([note], moduleID: "study").write(to: url)
            let pick = deletion + 1_000
            let date = Date(timeIntervalSince1970: picked ? Double(pick) / 1_000 : 0)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            try await b.library.installReporting(from: url, dating: .keepSourceDate)
            let (side, file, identity) = try await foreignArchive(in: b)
            var records = LampSyncFileRecords()
            records.recordInstall(notes, in: b.source, revision: "old", digest: file.digest)
            try await publishDeletion(.notes, from: a)
            let bundle = try #require(a.lastOutcome?.written?.bundle)
            let incoming = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
            try await side.applyPersonalDeletionLedger(incoming, from: .init(source: b.source))
            #expect(side.noteInstalledArchive(
                file, identity: identity, records: records, source: b.source, removedHere: true
            ) == (picked ? pick : nil))
            let result = try await b.library.makeInstalledModulesEditable(
                kinds: [.notes], records: records, source: b.source, removedHere: [notes: deletion]
            )
            #expect(result.map(\.verdict) == [.adopted])
            #expect(try await items(.notes, in: b.library) == (picked ? ["a"] : []))
            let ledger = try await b.library.personalDeletionLedger()
            #expect(ledger.entry(.note, note.id)?.presentSince == (picked ? pick : nil))
        }
    }

    @Test func aForeignRemovalAtTheOldWritingPathDatesARepick() async throws {
        try await withClients { a, _ in
            try await install(writingFile("b"), in: a)
            let (side, file, identity) = try await foreignArchive(in: a)
            var records = LampSyncFileRecords()
            records.recordInstall(writing, in: a.source, revision: "old", digest: file.digest)
            let pick = try #require(side.noteInstalledArchive(
                file, identity: identity, records: records, source: a.source, removedHere: true
            ))
            let result = try await a.library.makeInstalledModulesEditable(
                kinds: [.devotional], records: records, source: a.source, removedHere: ["Devotionals/study.lamp": 0]
            )
            #expect(result.map(\.verdict) == [.adopted])
            let ledger = try await a.library.personalDeletionLedger()
            #expect(ledger.entry(.devotional, "b")?.presentSince == pick)
        }
    }

    @Test func aForeignGatherRecognisesAgreementAtAnotherSource() async throws {
        try await withClients { a, _ in
            try await install(writingFile("b"), in: a)
            let (side, file, identity) = try await foreignArchive(in: a)
            var records = LampSyncFileRecords()
            records.recordInstall(writing, in: "other", revision: "old", digest: file.digest)
            records.recordInstall(writing, in: a.source, revision: "new", digest: "different")
            #expect(side.noteInstalledArchive(
                file, identity: identity, records: records, source: a.source, removedHere: false
            ) == nil)
            let result = try await a.library.makeInstalledModulesEditable(
                records: records, source: a.source, removedHere: [notes: deletion]
            )
            #expect(result.map(\.verdict) == [.adopted])
            #expect(try await a.library.personalDeletionLedger().entry(.devotional, "b") == nil)
        }
    }

    @Test func aForeignGatherDatesTheIdentityBeforeALaterTouch() async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            let (side, file, identity) = try await foreignArchive(in: a)
            let later = Date(timeIntervalSince1970: Double(deletion) / 1_000)
            try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.url.path)
            #expect(side.noteInstalledArchive(
                file, identity: identity, records: LampSyncFileRecords(), source: a.source, removedHere: false
            ) == deletion - 10_000)
        }
    }

    @Test func aForeignGatherRemovesAnArchiveDeletedElsewhere() async throws {
        try await withClients { a, _ in
            let bytes = try olderFile()
            try await install(bytes, in: a)
            var records = LampSyncFileRecords()
            records.recordInstall(notes, in: a.source, revision: "r", digest: LampSyncContentRevision.digest(for: bytes))
            try records.save(toLibraryAt: a.library.rootURL)
            let manifest = try LampSyncLibraryManifest().removing(notes, at: deletion, revision: "r")
            try await a.store.seed(.init(manifest: manifest))
            let outcome = try await foreignPass(a)
            #expect(outcome.deletedLocally == [notes])
            #expect(try await a.library.installedModuleFiles().isEmpty)
        }
    }

    @Test func aForeignNotesAdoptionLeavesWritingInstalled() async throws {
        try await withClients { a, _ in
            try await install(writingFile("b"), in: a)
            let writing = try #require(try await a.library.installedModuleFiles().first)
            let bytes = try Data(contentsOf: writing.fileURL)
            try await install(LampPersonalNotesFile.archive([], moduleID: "other"), id: "other", in: a)
            let result = try await a.library.makeInstalledModulesEditable(
                kinds: [.notes], records: LampSyncFileRecords(), source: a.source, removedHere: [:]
            )
            #expect(result.map(\.module.id) == ["other"])
            #expect(result.map(\.verdict) == [.adopted])
            #expect(try await a.library.editableModule(id: "study") == nil)
            #expect(try await a.library.installedModuleFiles().map(\.module.id) == ["study"])
            #expect(try Data(contentsOf: writing.fileURL) == bytes)
        }
    }

    @Test func aForeignGatherKeepsAnEditAfterATombstone() async throws {
        try await withClients { a, b in
            try await agree(.notes, a, b)
            try await deleteAndPublish(a)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1) {
                try await b.library.setPersonalVerseNote(reference: first, moduleID: "study", content: "Later")
            }
            let outcome = try await foreignPass(b)
            #expect(outcome.failures.isEmpty)
            #expect(outcome.uploaded.contains(notes))
            #expect(try await items(.notes, in: b.library) == ["Later"])
            #expect(try await items(.notes, in: b.reading(notes)) == ["Later"])
        }
    }

    @Test func aForeignGatherFiltersInterruptedAdoptionAndRefusesAnAlias() async throws {
        try await withClients { a, b in
            try await install(olderFile(), in: a)
            // A client can find a second spelling even on a volume where
            // both spellings would name the same local file.
            let alias = "Notes/Study.lamp"
            try await install(LampPersonalNotesFile.archive([], moduleID: "Study"), id: "Study", in: b)
            try await install(LampPersonalNotesFile.archive([], moduleID: "other"), id: "other", in: b)
            let extra = LampSyncLocalFiles.installedModules(try await b.library.installedModuleFiles())
            let outcome = try await foreignPass(a, additionalArchives: extra.candidates, receiving: { _ in
                let adopted = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
                    throw CocoaError(.fileWriteNoPermission)
                }) {
                    try await a.library.makeInstalledModulesEditable()
                }
                try #require(adopted.map(\.verdict) == [.adoptedInstallPending])
                try #require(try await a.library.installedModuleFiles().count == 1)
            }, check: { collections, gathered in
                #expect(collections.keptInstalled.map(\.path) == ["Notes/other.lamp"])
                #expect(gathered.local.filter { $0.path == notes }.count == 1)
                #expect(Set(gathered.refused.keys) == [alias])
            })
            #expect(outcome.failures.count == 1)
            #expect(outcome.failures.first?.hasPrefix(alias) == true)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func aForeignGatherWithholdsOnlyPicturesOfAbsentModules(kind: LampModuleKind) async throws {
        try await withClients { a, _ in
            try await create(kind, in: a)
            let archive = kind == .notes
                ? try LampPersonalNotesFile.archive([], moduleID: "installed")
                : try LampPersonalWritingFile.archive([], moduleID: "installed")
            try await install(archive, id: "installed", in: a)
            func picture(_ id: String) -> String {
                kind == .notes ? "NoteMedia/\(id)/sun.png" : "WritingMedia/\(id)/a/sun.png"
            }
            let personal = kind == .notes ? "NoteMedia/notes/verse/sun.png" : "WritingMedia/writing/a/sun.png"
            let queued = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(kind), moduleID: "queued")
            let arriving = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(kind), moduleID: "arriving")
            var manifest = LampSyncLibraryManifest()
            let pictures = ["gone", "queued", "arriving", "study", "installed"].map(picture)
            for path in pictures + [personal, queued, arriving] {
                let revision = try await a.store.write(Data([42]), to: path, condition: .ifAbsent)
                manifest = try manifest.recordingWrite(path, revision: revision, replacing: nil, at: deletion - 1)
            }
            try await a.store.seed(.init(manifest: manifest))
            let outcome = try await foreignPass(
                a, kinds: [kind == .notes ? .notes : .writing], removals: [queued: deletion],
                plannedKinds: { $0.isMedia }, check: { _, gathered in
                    #expect(gathered.withheld == [picture("gone"), picture("queued")])
                }
            )
            #expect(outcome.failures.isEmpty)
            #expect(a.store.downloads(of: picture("gone")) == 0)
            #expect(a.store.downloads(of: picture("queued")) == 0)
            #expect(a.store.downloads(of: picture("arriving")) == 1)
            #expect(a.store.downloads(of: picture("study")) == 1)
            #expect(a.store.downloads(of: picture("installed")) == 1)
            #expect(a.store.downloads(of: personal) == 1)
        }
    }

    @Test func theLibraryPassSkipsLegacyNotePicturesBeforeDownload() async throws {
        try await withClients { a, _ in
            try await create(.notes, in: a)
            let personal = "NoteMedia/notes/1001001/sun.png"
            let legacy = "NoteMedia/study/1001001/sun.png"
            var manifest = LampSyncLibraryManifest()
            for (path, bytes) in [(personal, Data([1])), (legacy, Data([2]))] {
                let revision = try await a.store.write(bytes, to: path, condition: .ifAbsent)
                manifest = try manifest.recordingWrite(path, revision: revision, replacing: nil, at: deletion - 1)
            }
            try await a.store.seed(.init(manifest: manifest))
            let picture = a.library.rootURL.appendingPathComponent("Media/Notes/1001001/sun.png")
            for _ in 0..<2 {
                _ = try await a.pass()
                #expect(a.lastOutcome?.failures == [])
                #expect(a.store.downloads(of: legacy) == 0)
                #expect(a.store.body(at: legacy) == Data([2]))
                #expect(a.store.downloads(of: personal) == 1)
                #expect(try Data(contentsOf: picture) == Data([1]))
            }
        }
    }

    private func highlightModules(in client: Client) async throws -> (first: String, second: String) {
        try await client.library.saveHighlightSet(.init(id: "a", name: "First", translationID: "KJVs"))
        try await client.library.saveHighlightSet(.init(id: "b", name: "Second", translationID: "KJVs"))
        return ("Caf\u{e9}", "Cafe\u{301}")
    }

    @Test func aForeignGatherDeletesOnlyTheExactHighlightSpelling() async throws {
        try await withClients { a, _ in
            let (first, second) = try await highlightModules(in: a)
            let path = "Highlights/\(second).lamp"
            try await a.store.seed(.init(manifest: try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
            let outcome = try await foreignPass(a, kinds: [.highlights], highlightModuleID: { $0 == "a" ? first : second })
            #expect(outcome.failures.isEmpty)
            #expect(outcome.deletedLocally.map(LampExactID.init) == [LampExactID(path)])
            #expect(try await a.library.highlightSets().map(\.id) == ["a"])
        }
    }

    /// The server keeps one entry for both spellings, and so do the records,
    /// so neither says whose it was.
    @Test func theLibraryPassDeletesNeitherOfTwoHighlightSpellings() async throws {
        try await withClients { a, _ in
            let (first, second) = try await highlightModules(in: a)
            var records = LampSyncFileRecords()
            records.setHighlightModuleID(first, forSet: "a", in: a.source)
            records.setHighlightModuleID(second, forSet: "b", in: a.source)
            let path = "Highlights/\(second).lamp"
            records.recordInstall(path, in: a.source, revision: "r", digest: nil)
            try records.save(toLibraryAt: a.library.rootURL)
            try await a.store.seed(.init(manifest: try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
            _ = try await a.pass()
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.failures.count == 1 && outcome.failures[0].contains("two things here go by this name"))
            #expect(outcome.deletedLocally.isEmpty)
            #expect(try await a.library.highlightSets().map(\.id).sorted() == ["a", "b"])
        }
    }

    @Test func theLibraryPassDiscoversBothHighlightSetSpellings() async throws {
        try await withClients { a, b in
            let first = "Caf\u{e9}", second = "Cafe\u{301}"
            try await a.library.saveHighlightSet(.init(id: first, name: "First", translationID: "KJVs"))
            try await a.library.saveHighlightSet(.init(id: second, name: "Second", translationID: "KJVs"))
            try await a.library.recordHighlightSetModuleID("one", forSet: first)
            try await a.library.recordHighlightSetModuleID("two", forSet: second)
            _ = try await a.pass()
            #expect(a.lastOutcome?.failures == [])
            let discovered = try await LampSyncHighlightModules.discover(in: b.store)
            #expect(discovered == [LampExactID(first): "one", LampExactID(second): "two"])
            let records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
            #expect(records.highlightModuleIDs(in: a.source).isEmpty)
        }
    }

    @Test func aStaleHighlightSpellingCannotCostTheLiveSetALaterSave() async throws {
        try await withClients { a, b in
            let first = "Caf\u{e9}", second = "Cafe\u{301}"
            var records = LampSyncFileRecords()
            records.setHighlightModuleID("old", forSet: first, in: a.source)
            records.recordInstall("Highlights/new.lamp", in: a.source, revision: "r", digest: nil)
            try records.save(toLibraryAt: a.library.rootURL)

            // Discovery can still read the tombstoned file before it is reaped.
            try await b.library.saveHighlightSet(.init(id: second, name: "Old", translationID: "KJVs"))
            let side = LampSyncLibrarySide(library: b.library, workspace: b.root) { _ in Data() }
            let files = try await side.editableCollections(kinds: [.highlights]) { _ in "new" }
            let file = try #require(files.candidates.first)
            _ = try await a.store.write(fileAt: file.url, to: file.path, condition: .ifAbsent)
            let manifest = try LampSyncLibraryManifest().removing(file.path, at: deletion, revision: nil)
            try await a.store.seed(.init(manifest: manifest))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1) {
                _ = try await a.library.saveHighlightSet(.init(id: second, name: "Edited", translationID: "KJVs"))
            }
            _ = try await a.pass()
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.failures.isEmpty)
            #expect(outcome.changedDuringPass == [file.path])
            #expect(outcome.deletedLocally.isEmpty)
            #expect(try await a.library.highlightSets().map(\.name) == ["Edited"])
        }
    }

    @Test func aPathDeletionAfterAFoldRemovesTheOneSetUnlessSavedLater() async throws {
        for savedLater in [false, true] {
            try await withClients { a, _ in
                var records = LampSyncFileRecords()
                let path = "Highlights/study.lamp"
                for id in ["a", "b"] {
                    let time = savedLater && id == "b" ? deletion + 1 : deletion - 1
                    try await LampLibrary.$fixedMilliseconds.withValue(time) {
                        _ = try await a.library.saveHighlightSet(.init(id: id, name: id, translationID: "KJVs"))
                    }
                    records.setHighlightModuleID("study", forSet: id, in: a.source)
                }
                records.recordInstall(path, in: a.source, revision: "r", digest: nil)
                try records.save(toLibraryAt: a.library.rootURL)
                try await a.store.seed(.init(manifest: try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
                _ = try await a.pass()
                #expect(a.lastResult?.foldedHighlightSets.map(\.into) == ["a"])
                #expect(a.lastOutcome?.failures == [])
                #expect(a.lastOutcome?.deletedLocally == (savedLater ? [] : [path]))
                #expect(try await a.library.highlightSets().map(\.id) == (savedLater ? ["a"] : []))
            }
        }
    }

    @Test func spellingTwinsUnderOneNameDeferWithAWarning() async throws {
        try await withClients { a, b in
            let first = "Caf\u{e9}", second = "Cafe\u{301}"
            for (client, id) in [(a, first), (b, second)] {
                try await client.library.saveHighlightSet(.init(id: id, name: "Study", translationID: "KJVs"))
                try await client.library.recordHighlightSetModuleID("study", forSet: id)
            }
            _ = try await a.pass()
            let path = "Highlights/study.lamp"
            let log = Log()
            _ = try await b.pass(log: { level, message, detail in
                if level == .warning, message.contains("ambiguous"), detail == path { log.increment() }
            })
            #expect(log.lines == 1)
            #expect(b.lastResult?.foldedHighlightSets.isEmpty == true)
            #expect(b.lastOutcome?.changedDuringPass == [path])
            #expect(b.lastOutcome?.uploaded.contains(path) == false)
            #expect(b.record(path) == nil)
            #expect(try await b.library.highlightSets().map { LampExactID($0.id) } == [LampExactID(second)])
        }
    }

    @Test func aDeletionTakesNeitherOfTwoPlainClaimsOnOneModule() async throws {
        try await withClients { a, _ in
            var records = LampSyncFileRecords()
            for (id, name) in [("a", "Second"), ("b", "First")] {
                try await a.library.saveHighlightSet(.init(id: id, name: name, translationID: id == "a" ? "KJVs" : "ESVs"))
                records.setHighlightModuleID("study", forSet: id, in: a.source)
            }
            let path = "Highlights/study.lamp"
            records.recordInstall(path, in: a.source, revision: "r", digest: nil)
            try records.save(toLibraryAt: a.library.rootURL)
            try await a.store.seed(.init(manifest: try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
            _ = try await a.pass()
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.changedDuringPass.isEmpty)
            #expect(outcome.failures.count == 1 && outcome.failures[0].contains("two things here go by this name"))
            #expect(outcome.deletedLocally.isEmpty)
            #expect(try await a.library.highlightSets().map(\.id).sorted() == ["a", "b"])
        }
    }

    @Test func aTwinsLaterSaveDoesNotSettleWhoseADeletionWas() async throws {
        try await withClients { a, _ in
            let (first, second) = try await highlightModules(in: a)
            var records = LampSyncFileRecords()
            records.setHighlightModuleID(first, forSet: "a", in: a.source)
            records.setHighlightModuleID(second, forSet: "b", in: a.source)
            let path = "Highlights/\(first).lamp"
            records.recordInstall(path, in: a.source, revision: "r", digest: nil)
            try records.save(toLibraryAt: a.library.rootURL)
            try await a.store.seed(.init(manifest: try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 1) {
                _ = try await a.library.saveHighlightSet(.init(id: "b", name: "Second edited", translationID: "KJVs"))
            }
            _ = try await a.pass()
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.failures.count == 1 && outcome.failures[0].contains("two things here go by this name"))
            #expect(outcome.deletedLocally.isEmpty)
            #expect(try await a.library.highlightSets().map(\.id).sorted() == ["a", "b"])
        }
    }

    enum HighlightCollision: CaseIterable {
        case records, staleModule
    }

    @Test(arguments: HighlightCollision.allCases)
    func anAmbiguousHighlightDeletionIsDeferredWithAWarning(collision: HighlightCollision) async throws {
        try await withClients { a, _ in
            let first = "Caf\u{e9}", second = "Cafe\u{301}"
            let ids = collision == .records ? [first, second] : ["a", "b"]
            let names = collision == .staleModule ? [first, second] : ["study", "study"]
            let live = collision == .staleModule ? ["a"] : ids
            var records = LampSyncFileRecords()
            var manifest = LampSyncLibraryManifest()
            for (index, id) in live.enumerated() {
                try await a.library.saveHighlightSet(.init(id: id, name: "Set \(index)", translationID: "KJVs"))
            }
            for (id, module) in zip(ids, names) {
                records.setHighlightModuleID(module, forSet: id, in: a.source)
            }
            records.recordInstall("Highlights/\(names[0]).lamp", in: a.source, revision: "r", digest: nil)
            try records.save(toLibraryAt: a.library.rootURL)
            if collision == .staleModule {
                manifest = try manifest.recordingWrite("Highlights/\(first).lamp", revision: nil, replacing: nil, at: deletion - 1)
            }
            let path = "Highlights/\(names[1]).lamp"
            manifest = try manifest.removing(path, at: deletion, revision: nil)
            try await a.store.seed(.init(manifest: manifest))
            let log = Log()
            _ = try await a.pass(log: { level, message, detail in
                if level == .warning, message.contains("ambiguous"), detail == path { log.increment() }
            })
            let outcome = try #require(a.lastOutcome)
            #expect(outcome.failures.isEmpty)
            #expect(outcome.deletedLocally.isEmpty)
            #expect(outcome.changedDuringPass == [path])
            #expect(log.lines == 1)
            #expect(try await a.library.highlightSets().map { LampExactID($0.id) } == live.map(LampExactID.init))
        }
    }

    @Test func aForeignGatherHoldsASetDroppedByTheLedger() async throws {
        try await withClients { a, b in
            let path = try await a.holding(.highlights).path
            _ = try await b.pass()
            try #require(try await b.library.highlightSets().map(\.id) == ["set-1"])
            let before = a.store.downloads(of: path)
            let outcome = try await foreignPass(b, kinds: [.highlights], receiving: { side in
                var ledger = LampPersonalDeletionLedger()
                ledger.recordDeletion(.highlightSet, "set-1", at: deletion)
                try await side.applyPersonalDeletionLedger(ledger, from: .init(source: b.source))
                try #require(try await b.library.highlightSets().isEmpty)
            }, check: { collections, gathered in
                #expect(collections.candidates.isEmpty)
                #expect(gathered.heldWithoutAFile == [path])
            })
            #expect(outcome.failures.isEmpty)
            #expect(a.store.downloads(of: path) == before)
        }
    }

    @Test func aForeignGatherWithholdsExportsAfterAnErase() async throws {
        try await withClients { a, _ in
            let path = try await a.holding(.notes).path
            let original = try #require(a.store.body(at: path))
            let outcome = try await foreignPass(a, receiving: { _ in
                try await a.library.erasePersonalData(kinds: [.notes], keepingModules: true)
            }, check: { collections, gathered in
                #expect(collections.candidates.map(\.path) == [path])
                #expect(gathered.withheld == [path])
            })
            #expect(outcome.failures.isEmpty)
            #expect(outcome.uploaded.isEmpty)
            #expect(a.store.body(at: path) == original)
        }
    }

    @Test func aForeignGatherGuardsInstallsAndSweepsDeletedWritings() async throws {
        let client = try Client()
        defer { client.remove() }
        let library = client.library
        let side = LampSyncLibrarySide(library: library, workspace: client.root, openWritings: { [] }) { _ in
            throw CocoaError(.fileReadNoSuchFile)
        }
        try await create(.devotional, in: client)
        try placePicture(.devotional, in: client)
        try await add("a", kind: .devotional, in: client, picture: true)
        try await add("b", kind: .devotional, in: client)
        try await holdWriting("unrelated", in: client)
        try #require(try await items(.devotional, in: library) == ["a", "b"])
        let mediaRoot = library.rootURL.appendingPathComponent("Media/Devotionals")
        for id in ["unrelated", "b"] {
            let folder = mediaRoot.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([42]).write(to: folder.appendingPathComponent("sun.png"))
        }
        let folder = mediaRoot.appendingPathComponent("b")
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "a", at: deletion)
        ledger.recordDeletion(.devotional, "b", at: deletion)

        let noted = "Dictionaries/noted.lamp"
        let unseen = "Dictionaries/unseen.lamp"
        let repicked = "Dictionaries/repicked.lamp"
        var records = LampSyncFileRecords()
        var manifest = try LampSyncLibraryManifest().removing(writing, at: deletion, revision: nil)
        for path in [noted, unseen, repicked] {
            let id = try #require(LampSyncFolderLayout.remoteModuleID(of: path))
            let file = try DictionaryMediaFixture.lamp(id: id, in: client.root)
            try await library.install(from: file)
            let digest = try LampSyncContentRevision.digest(forFileAt: file)
            records.recordInstall(path, in: client.source, revision: "r", digest: digest)
            manifest = try manifest.removing(path, at: deletion, revision: "r")
        }

        // A download runs after the gather and before local deletions.
        // Re-pick identical bytes so the engine's digest check still passes.
        let other = SyncModuleFixture.daily
        let revision = try await client.store.write(
            fileAt: other.file(in: client.root, content: "Morning"), to: other.path, condition: .ifAbsent
        )
        manifest = try manifest.recordingWrite(other.path, revision: revision, replacing: nil, at: deletion)
        try await client.store.seed(.init(personalDeletions: ledger.encoded(), manifest: manifest))
        let sameFile = client.root.appendingPathComponent("repicked.lamp")
        client.store.beforeDownload(other.path) { try await library.install(from: sameFile) }

        let pass = LampSyncBundlePass(store: client.store, library: side, source: client.source, now: { self.deletion })
        let outcome = try await pass.run(gathering: {
            try #require(try await items(.devotional, in: library).isEmpty)
            try #require(FileManager.default.fileExists(atPath: folder.path))
            // Only after the ledger frees “a” can My Writing claim its
            // folder as “A”. Exercise both spellings on case-sensitive volumes.
            try await holdWriting("A", in: client)
            let claimed = mediaRoot.appendingPathComponent("A")
            try FileManager.default.createDirectory(at: claimed, withIntermediateDirectories: true)
            try Data([42]).write(to: claimed.appendingPathComponent("sun.png"))
            let installed = LampSyncLocalFiles.installedModules(try await library.installedModuleFiles())
            let archives = LampSyncLocalFiles.describe(installed.candidates, digests: nil) { file, identity in
                if file.path != unseen { side.noteInstalledArchive(file, identity: identity) }
            }
            let exports = try await side.editableCollections { _ in nil }
            let module = try #require(exports.candidates.first { $0.path == writing })
            var gathered = LampSyncBundlePass.Gathered()
            gathered.local = archives.files + LampSyncLocalFiles.describe([module]).files
            return gathered
        }, records: &records, receiving: { snapshot in
            let incoming = try #require(LampSyncBundleLedgers.personalDeletions(in: snapshot.bundle))
            try await side.applyPersonalDeletionLedger(incoming, from: .init(source: client.source))
            // Applying the same ledger again removes no rows. The side
            // still needs the IDs from the first application.
            try await side.applyPersonalDeletionLedger(incoming, from: .init(source: client.source))
        })

        #expect(outcome.failures.isEmpty)
        #expect(outcome.installed == [other.path])
        #expect(outcome.deletedLocally == [noted, writing])
        #expect(outcome.changedDuringPass == [repicked, unseen])
        #expect(outcome.unobservedArchiveMessages == [
            "Sync did not see the installed archive for “unseen”. Lamp will check it again."
        ])
        #expect(records.record(noted, in: client.source) == nil)
        let held = try await library.installedModuleFiles().map { try $0.syncPath() }
        #expect(!held.contains(noted))
        for path in [unseen, repicked] {
            #expect(held.contains(path))
            #expect(records.record(path, in: client.source)?.installedRevision == "r")
        }
        #expect(try await library.editableModule(id: "study") == nil)
        for id in ["a", "A", "unrelated"] {
            let picture = mediaRoot.appendingPathComponent(id).appendingPathComponent("sun.png")
            #expect(FileManager.default.fileExists(atPath: picture.path))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func deletingDuringTheFirstGatherDiscardsTheUnpublishedExport() async throws {
        try await withClients { a, _ in
            try await create(.notes, in: a)
            try await add("a", kind: .notes, in: a)
            _ = try await a.pass(whileGathering: {
                do { try await a.library.deleteEditableModule(id: "study") }
                catch { Issue.record(error) }
            })
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notes) == nil)
            #expect(a.store.body(at: notes) == nil)
            try await a.expectQuietPass()
            #expect(try await a.library.installedModuleFiles().isEmpty)
        }
    }

    @Test func aDeletionDuringGatherCarriesItsItemLedger() async throws {
        try await withClients { a, _ in
            try await create(.notes, in: a)
            try await add("a", kind: .notes, in: a)
            _ = try await a.pass()
            _ = try await a.pass(whileGathering: {
                do { try await a.library.deleteEditableModule(id: "study") }
                catch { Issue.record(error) }
            })
            let bundle = try #require(a.lastOutcome?.written?.bundle)
            #expect(bundle.manifest.entry(at: notes)?.isMember == false)
            let ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
            #expect(ledger.entry(.note, "study:\(first)")?.deletedAt != nil)
        }
    }

    @Test func aDeletedModuleDoesNotComeBackReadOnly() async throws {
        try await withClients { a, b in
            try await agree(.notes, a, b)
            try await add("a", kind: .notes, in: a)
            let library = b.library
            _ = try await a.pass()
            b.store.beforeDownload(notes) {
                try await LampLibrary.$fixedMilliseconds.withValue(LampPinnedClock.afterAnyRealDate) {
                    try await library.deleteEditableModule(id: "study")
                }
            }
            _ = try await b.pass()
            try #require(try await library.editableModule(id: "study") == nil)
            _ = try await b.pass()
            #expect(b.lastOutcome?.failures == [])
            #expect(try await library.installedModuleFiles().isEmpty)
            #expect(b.store.body(at: notes) == nil)
        }
    }

    @Test func anEditAfterTheDeletionSurvivesAlone() async throws {
        try await withClients { a, b in
            try await agree(.notes, a, b)
            try await add("a", kind: .notes, in: a)
            try await add("b", kind: .notes, in: a)
            _ = try await a.pass()
            _ = try await b.pass()
            try await deleteAndPublish(a)
            try await lateEdit(in: b)
            _ = try await b.pass()
            #expect(b.lastOutcome?.uploaded.contains(notes) == true)
            #expect(try await items(.notes, in: b.reading(notes)) == ["Later"])
            #expect(try await items(.notes, in: b.library) == ["Later"])
        }
    }

    @Test func anEditDuringThePassKeepsTheModule() async throws {
        try await withClients { a, b in
            try await agree(.notes, a, b)
            let before = try #require(b.record(notes))
            try await deleteAndPublish(a)
            _ = try await b.pass(whileGathering: {
                do { try await lateEdit(in: b) } catch { Issue.record(error) }
            })
            #expect(b.lastOutcome?.changedDuringPass == [notes])
            #expect(b.lastOutcome?.unobservedArchiveMessages == [])
            #expect(b.lastOutcome?.failures == [])
            #expect(b.record(notes) == before)
            #expect(try await items(.notes, in: b.library) == ["Later"])
            _ = try await b.pass()
            #expect(b.lastOutcome?.uploaded.contains(notes) == true)
            #expect(try await items(.notes, in: b.reading(notes)) == ["Later"])
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func whatRemainsLeavesNoLedgerEntry(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            try await agree(kind, a, b)
            // Only B has this item. An edit in another module of the same
            // kind during the gather cannot keep study alive.
            try await add("a", kind: kind, in: b)
            try await b.library.createEditableModule(kind: kind, name: "Other", id: "other", renamedAt: 2)
            let before = try await b.library.personalDeletionLedger()
            try await deleteAndPublish(a)
            _ = try await b.pass(whileGathering: {
                do { try await b.library.renameEditableModule(id: "other", name: "New") }
                catch { Issue.record(error) }
            })
            #expect(b.lastOutcome?.deletedLocally == [kind == .notes ? notes : writing])
            #expect(try await b.library.editableModule(id: "study") == nil)
            let key: String
            if kind == .notes {
                key = LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: first)
                #expect(try await b.library.verseNotes(reference: first).map(\.id) == [key])
            } else {
                let saved = try await b.library.personalDevotionals()
                try #require(saved.count == 1)
                key = saved[0].id
                #expect(key != "a")
            }
            var expected = before
            expected.recordPresence(kind == .notes ? .note : .devotional, key, at: deletion - 10_000)
            #expect(try await b.library.personalDeletionLedger() == expected)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: b.library.rootURL).removedAt.isEmpty)
            _ = try await b.pass()
            #expect(try await b.library.editableModule(id: "study") == nil)
            #expect(b.store.body(at: kind == .notes ? notes : writing) == nil)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func deletingDuringUploadOutlivesTheGatheredExport(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            let path = kind == .notes ? notes : writing
            try await agree(kind, a, b)
            try await add("a", kind: kind, in: a)
            // Force a download between A's queue read and its module upload.
            try await b.library.setPersonalVerseNote(reference: first, content: "From B")
            _ = try await b.pass()
            let library = a.library
            let time = deletion
            a.store.beforeDownload("Notes/notes.lamp") {
                try await LampLibrary.$fixedMilliseconds.withValue(time) {
                    try await library.deleteEditableModule(id: "study")
                }
            }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(time + 1) { try await a.pass() }
            try #require(a.lastOutcome?.uploaded.contains(path) == true)
            try #require(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.presentSince == time + 1)
            try #require(LampSyncRemovedModules.load(fromLibraryAt: library.rootURL).removedAt[path] == time)
            for _ in 0..<2 {
                _ = try await a.pass()
                #expect(a.lastOutcome?.failures == [])
                #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.deletedAt == time + 2)
                #expect(a.store.body(at: path) == nil)
                #expect(try await library.editableModule(id: "study") == nil)
                #expect(try await library.installedModuleFiles().isEmpty)
            }
            try await library.createEditableModule(kind: kind, name: "New", id: "study", renamedAt: time + 3)
            _ = try await a.pass()
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
            try await a.expectQuietPass()
            #expect(try await library.editableModule(id: "study")?.name == "New")
        }
    }

    @Test(arguments: [false, true])
    func deletingAnIDNeverSyncedHereSparesTheServerCopy(otherSource: Bool) async throws {
        try await withClients { a, b in
            let path = "Notes/sermon-notes.lamp"
            let theirs = try await b.library.createEditableModule(kind: .notes, name: "Sermon Notes", renamedAt: 1)
            try await b.library.setPersonalVerseNote(reference: first, moduleID: theirs.id, content: "B's note")
            _ = try await b.pass()
            let bytes = try #require(b.store.body(at: path))
            let mine = try await a.library.createEditableModule(kind: .notes, name: "Sermon Notes", renamedAt: 2)
            try #require(mine.id == theirs.id)
            if otherSource { _ = try await a.pass(secondStore: .init()) }
            try #require(a.record(path) == nil)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: mine.id)
            }

            _ = try await a.pass()
            #expect(a.lastOutcome?.installed.contains(path) == true)
            #expect(try await a.library.editableModule(id: mine.id) == nil)
            #expect(try await a.library.installedModules().map(\.id) == [theirs.id])
            // It goes from the server it was sent to, if there is one.
            #expect((LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[path] != nil) == otherSource)
            try await a.expectQuietPass()
            _ = try await b.pass()
            #expect(b.lastResult?.manifest.entry(at: path)?.isMember == true)
            #expect(b.store.body(at: path) == bytes)
            #expect(try await b.library.editableModule(id: theirs.id) != nil)
            #expect(try await b.library.verseNotes(bookNumber: 1, chapterNumber: 1, moduleID: theirs.id)
                .map(\.content) == ["B's note"])
        }
    }

    @Test func deletingWithASlowClockOutlivesTheModulesRecord() async throws {
        try await withClients { a, b in
            let future = deletion + 1_000
            for client in [a, b] {
                try await client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: future)
                _ = try await client.pass()
            }
            try await deleteAndPublish(a)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notes)?.deletedAt == future + 1)
            _ = try await b.pass()
            #expect(b.lastOutcome?.deletedLocally == [notes])
            #expect(try await b.library.editableModule(id: "study") == nil)
            #expect(b.store.body(at: notes) == nil)
        }
    }

    @Test(arguments: [nil, -1, 0, 1] as [Int64?])
    func aModuleMadeAgainUnderItsIDOutlivesTheQueuedDeletion(offset: Int64?) async throws {
        try await withClients { a, _ in
            try await create(.notes, in: a)
            _ = try await a.pass()
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
                try await a.library.createEditableModule(
                    kind: .notes, name: "New", id: "study", renamedAt: offset.map { deletion + $0 }
                )
            }
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[notes] == nil)
            _ = try await a.pass()
            #expect(a.lastOutcome?.tombstoned.isEmpty == true)
            #expect(a.lastOutcome?.uploaded.contains(notes) == true)
            try await a.expectQuietPass()
            #expect(try await a.reading(notes).editableModule(id: "study")?.name == "New")
        }
    }

    @Test func importingADeletedModuleCancelsItsRemoval() async throws {
        try await withClients { a, _ in
            try await create(.devotional, in: a)
            _ = try await a.pass()
            let file = a.root.appendingPathComponent("study.lamp")
            try #require(a.store.body(at: writing)).write(to: file)
            try await a.library.deleteEditableModule(id: "study")
            try await a.library.importEditableModule(from: file)
            #expect(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[writing] == nil)
            try await a.expectQuietPass()
            #expect(a.store.body(at: writing) != nil)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func aDeletedModulesPicturesAreNotFetchedAgain(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            try await create(kind, in: a)
            try placePicture(kind, in: a)
            try await add("a", kind: kind, in: a, picture: true)
            _ = try await a.pass()
            try await deleteAndPublish(a)
            let path = kind == .notes ? "NoteMedia/study/sun.png" : "WritingMedia/study/a/sun.png"
            for _ in 0..<2 {
                _ = try await b.pass()
                #expect(b.lastOutcome?.failures == [])
                #expect(b.lastResult?.manifest.entry(at: path)?.isMember == true)
            }
            #expect(a.store.downloads(of: path) == 0)
            #expect(a.store.body(at: path) == Data([42]))
        }
    }

    @Test func anInstalledWritingModulesPicturesAreClaimed() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try placePicture(.devotional, in: a)
            try await add("a", kind: .devotional, in: a, picture: true)
            _ = try await a.pass()
            _ = try await b.pass()
            let path = "WritingMedia/study/a/sun.png"
            try #require(try await b.library.installedModuleFiles().map(\.module.id) == ["study"])
            #expect(try Data(contentsOf: picture(.devotional, in: b)) == Data([42]))
            let before = a.store.downloads(of: path)
            #expect(before == 1)
            try await b.expectQuietPass()
            #expect(a.store.downloads(of: path) == before)
        }
    }

    private func install(_ bytes: Data, id: String = "study", in client: Client) async throws {
        let file = client.root.appendingPathComponent("\(id).lamp")
        try bytes.write(to: file)
        try await client.library.install(from: file)
    }

    private func expectQuietAdoptingPass(_ client: Client) async throws {
        let taken = try await client.pass(adoptsEditableModules: true)
        #expect(taken.isEmpty)
        let result = try #require(client.lastResult)
        #expect(result.outcome.uploaded.isEmpty)
        #expect(result.outcome.failures.isEmpty)
        #expect(result.adoption.isEmpty)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func twoAdoptingLibrariesEndEditableAndQuiet(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            let maker = try Client()
            defer { maker.remove() }
            try await create(kind, in: maker)
            try await add("a", kind: kind, in: maker)
            try await install(maker.library.editableModuleArchive(id: "study"), in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            _ = try await b.pass(adoptsEditableModules: true)
            try #require(try await b.library.installedModuleFiles().count == 1)
            _ = try await b.pass(adoptsEditableModules: true)
            for client in [a, b] {
                let result = try #require(client.lastResult)
                #expect(result.adoption.map(\.id) == ["study"])
                #expect(result.adoption.map(\.kind) == [kind])
                #expect(result.adoption.map(\.verdict) == [.adopted])
                #expect(try await client.library.installedModuleFiles().isEmpty)
                #expect(try await client.library.editableModule(id: "study")?.renamedAt == 1_000)
                #expect(try await items(kind, in: client.library) == ["a"])
                try await expectQuietAdoptingPass(client)
            }
        }
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var lines: Int { lock.withLock { count } }
        func note(_ detail: String?) {
            if detail == "study" { increment() }
        }
        func increment() {
            lock.withLock { count += 1 }
        }
    }

    @Test func aQueuedRemovalDatesAReadOnlyRepickOfAgreedBytes() async throws {
        try await withClients { a, b in
            let bytes = try olderFile(flag: 0.databaseValue)
            try await install(bytes, in: a)
            _ = try await a.pass()
            _ = try await b.pass()
            for client in [a, b] {
                try await client.library.remove(moduleID: "study")
                try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) {
                    $0.record(notes, at: deletion)
                }
            }
            // Only B publishes the deletion. A still remembers the original bytes.
            _ = try await b.pass()
            try #require(b.lastOutcome?.tombstoned == [notes])
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                try await install(bytes, in: a)
            }
            try #require(a.record(notes)?.uploadedDigest == LampSyncContentRevision.digest(for: bytes))
            try #require(LampSyncRemovedModules.load(fromLibraryAt: a.library.rootURL).removedAt[notes] == deletion)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastResult?.adoption.map(\.verdict) == [.leftInstalled(.readOnly)])
            #expect(a.lastOutcome?.failures == [])
            #expect(a.lastOutcome?.uploaded == [notes])
            #expect(a.lastOutcome?.deletedLocally == [])
            #expect(a.store.body(at: notes) == bytes)
        }
    }

    /// Nothing says it was ever shared, so it stays, once.
    @Test(arguments: [false, true], ["Books/study.lamp", "Notes/study.lamp"])
    func unreadableRecordsRecoverOnTheNextPass(removedHere: Bool, path: String) async throws {
        try await withClients { a, _ in
            let file: URL
            if path == notes {
                file = a.root.appendingPathComponent("study.lamp")
                try olderFile(flag: 0.databaseValue).write(to: file)
            } else {
                file = try SyncModuleFixture.studyBook(in: a.root)
            }
            let manifest = try LampSyncLibraryManifest().removing(path, at: deletion, revision: nil)
            try await a.store.seed(.init(manifest: manifest))
            let root = a.library.rootURL
            if removedHere {
                try await a.library.install(from: file)
                try await a.library.remove(moduleID: "study")
                try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(path, at: deletion) }
            }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
                try await a.library.install(from: file)
            }
            try Data("broken".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: root))

            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.failures == [])
            #expect(a.lastOutcome?.uploaded.contains(path) == true)
            #expect(a.lastOutcome?.deletedLocally == [])
            #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt[path] == nil)
            #expect(try await a.library.installedModuleFiles().count == 1)
            #expect(LampSyncFileRecords.readIfAvailable(fromLibraryAt: root, fileManager: .default) != nil)
            #expect(a.record(path) != nil)

            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.failures == [])
            #expect(a.lastOutcome?.uploaded == [])
            #expect(a.lastOutcome?.deletedLocally == [])
            #expect(a.record(path) != nil)
        }
    }

    @Test func aReadOnlyFileIsNeverAdopted() async throws {
        try await withClients { a, _ in
            try await install(olderFile(flag: 0.databaseValue), in: a)
            let log = Log()
            for _ in 0..<2 {
                _ = try await a.pass(adoptsEditableModules: true, log: { _, _, detail in log.note(detail) })
                #expect(a.lastResult?.adoption.map(\.verdict) == [.leftInstalled(.readOnly)])
                #expect(try await a.library.editableModules().isEmpty)
                #expect(try await a.library.installedModuleFiles().count == 1)
            }
            #expect(log.lines == 1)
        }
    }

    @Test func twoNotesOnAVerseStaysInstalled() async throws {
        try await withClients { a, _ in
            let twins = ["one", "two"].map { LampVerseNote(id: $0, reference: first, content: $0, lastModified: modified) }
            try await install(LampPersonalNotesFile.archive(twins, moduleID: "study"), in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastResult?.adoption.map(\.verdict) == [.leftInstalled(.repeatedVerse)])
            #expect(try await a.library.editableModules().isEmpty)
            #expect(try await a.library.moduleVerseNotes(moduleID: "study", reference: first).count == 2)
        }
    }

    @Test func aSkippedSpellingTwinNamesTheHoldersExactKey() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try await add("b", kind: .devotional, in: a)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try await holdWriting("B", in: b)
            let adoption = try await b.library.makeInstalledModulesEditable()
            #expect(adoption.map(\.verdict) == [.adopted])
            let skipped = adoption.flatMap(\.skipped)
            #expect(skipped.map(\.key) == ["b"])
            #expect(skipped.map(\.holder.key) == ["B"])
            let listed = try await b.library.itemsHeldElsewhere()
            #expect(listed.map(\.key) == ["b"])
            #expect(listed == skipped)
            #expect(try await items(.devotional, in: b.library).isEmpty)
            #expect(try await b.library.personalDeletionLedger().entry(.devotional, "b") == nil)
        }
    }

    @Test func erasingWritingClearsSkippedItemsEvenWhenBothModulesReturn() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try await add("b", kind: .devotional, in: a)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try await holdWriting("b", in: b)
            let adoption = try await b.library.makeInstalledModulesEditable()
            try #require(adoption.map(\.verdict) == [.adopted])
            try #require(adoption.flatMap(\.skipped).map(\.key) == ["b"])
            try await b.library.erasePersonalData(kinds: [.writing])
            try await create(.devotional, in: b)
            try await holdWriting("b", in: b)
            #expect(try await b.library.itemsHeldElsewhere().isEmpty)
        }
    }

    @Test func aWritingHeldElsewhereIsSkippedOnAdoption() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            for key in ["a", "b"] { try await add(key, kind: .devotional, in: a) }
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try await holdWriting("b", in: b, preserveLastModified: true)
            let before = try await b.library.writingDeletion(id: "b")
            let preview = try await b.library.editableModuleAdoptionCandidates()
            _ = try await b.pass(adoptsEditableModules: true)
            let actual = try #require(b.lastResult?.adoption)
            #expect(actual.map(\.verdict) == [.adopted])
            #expect(preview.map { LampExactID($0.module.id) } == actual.map { LampExactID($0.id) })
            #expect(preview.map(\.module.kind) == actual.map(\.kind))
            #expect(preview.map(\.verdict) == actual.map(\.verdict))
            #expect(preview.map(\.skipped) == actual.map(\.skipped))
            let skipped = actual.flatMap(\.skipped)
            #expect(skipped == [LampItemHeldElsewhere(
                moduleID: "study", kind: .devotional, key: "b", title: "b",
                holder: .init(moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", key: "b", title: "Folded")
            )])
            #expect(try await b.library.installedModuleFiles().isEmpty)
            #expect(try await items(.devotional, in: b.library) == ["a"])
            #expect(try await b.library.personalDevotionals().map(\.content) == ["Mine"])
            #expect(try await b.library.writingDeletion(id: "b") == before)
            let reopened = LampLibrary(rootURL: b.library.rootURL)
            #expect(try await reopened.itemsHeldElsewhere(moduleID: "study") == skipped)
            #expect(try await reopened.itemsHeldElsewhere(moduleID: "other").isEmpty)
        }
    }

    @Test func aSkippedWritingSurvivesOnTheOtherHolder() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            for key in ["a", "b"] { try await add(key, kind: .devotional, in: a) }
            try await holdWriting("b", in: b, preserveLastModified: true)
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            try #require(try await b.library.installedModuleFiles().map(\.module.id) == ["study"])
            _ = try await b.pass(adoptsEditableModules: true)
            try #require(b.lastOutcome?.failures == [])
            try #require(b.lastResult?.adoption.first?.skipped.map(\.key) == ["b"])
            // A can offer its fuller export back once. B still owns b in My Writing.
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            try await settle(a, b)
            #expect(try await items(.devotional, in: a.library) == ["a", "b"])
            #expect(try await items(.devotional, in: b.library) == ["a"])
            #expect(try await b.library.personalDevotional(id: "b")?.content == "Mine")
            for client in [a, b] {
                #expect(try await client.library.writingDeletion(id: "b") == nil)
            }
        }
    }

    private func writingFile(_ key: String) throws -> Data {
        let item = LampDevotional(id: key, moduleID: "study", moduleName: "Study", title: key,
                                  content: key, created: modified, lastModified: modified)
        return try LampPersonalWritingFile.archive([item], moduleID: "study")
    }

    private func adoptSkippingWriting(in client: Client) async throws {
        try await install(writingFile("b"), in: client)
        try await holdWriting("b", in: client, preserveLastModified: true)
        try await checkAdoption(client.library, imports: 1, skipped: ["b"])
    }

    private func holdWriting(_ key: String, in client: Client, preserveLastModified: Bool = false) async throws {
        try await client.library.savePersonalDevotional(LampDevotional(
            id: key, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
            title: "Folded", content: "Mine", created: modified, lastModified: modified
        ), preserveLastModified: preserveLastModified)
    }

    private func checkAdoption(_ library: LampLibrary, imports: Int, skipped: [String]) async throws {
        let preview = try await library.editableModuleAdoptionCandidates()
        let attempts = Log()
        let actual = try await LampLibrary.$beforeReadingInstalledArchive.withValue({
            attempts.increment()
        }) {
            try await library.makeInstalledModulesEditable()
        }
        #expect(attempts.lines == imports)
        #expect(actual.map(\.verdict) == Array(repeating: .adopted, count: imports))
        #expect(actual.flatMap(\.skipped).map(\.key) == skipped)
        #expect(actual == preview)
        #expect(try await library.itemsHeldElsewhere() == actual.flatMap(\.skipped))
    }

    @Test(arguments: [Int64(1_800_000_000_125), 7_258_118_400_000])
    func aPickDatedFromClientRecordsStillAllowsDeletion(pick: Int64) async throws {
        try await withClients { a, _ in
            try await LampLibrary.$fixedMilliseconds.withValue(pick) {
                try await install(writingFile("b"), in: a)
            }
            let result = try await a.library.makeInstalledModulesEditable(
                records: LampSyncFileRecords(), source: a.source, removedHere: [:]
            )
            try #require(result.map(\.verdict) == [.adopted])
            try #require(try await items(.devotional, in: a.library) == ["b"])
            #expect(try await a.library.personalDeletionLedger().entry(.devotional, "b")?.presentSince == pick)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, "b", at: LampPersonalSaveStamp.latest)
            try await a.library.mergePersonalDeletionLedger(ledger)
            try await a.library.applyPersonalDeletionLedger()
            #expect(try await items(.devotional, in: a.library).isEmpty)
        }
    }

    private func installDeletedWritingHeldElsewhere(in client: Client) async throws {
        try await install(writingFile("b"), in: client)
        try await holdWriting("b", in: client)
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.devotional, "b", at: deletion)
        try await client.library.mergePersonalDeletionLedger(ledger)
        try #require(try await client.library.personalDevotional(id: "b") != nil)
    }

    @Test(arguments: [false, true])
    func previewAppliesTheInstalledDateToADeletedWriting(picked: Bool) async throws {
        try await withClients { a, _ in
            if picked { try LampSyncFileRecords().save(toLibraryAt: a.library.rootURL) }
            try await installDeletedWritingHeldElsewhere(in: a)
            try await checkAdoption(a.library, imports: 1, skipped: picked ? ["b"] : [])
        }
    }

    @Test func aWritingRecordsItsStoredSecondAndUsesTheLibraryClockWhenUndated() async throws {
        try await withClients { a, _ in
            let clock = deletion - 10_000
            let later = Date(timeIntervalSince1970: Double(deletion) / 1_000 + 0.875)
            for (id, date) in [("dated", later), ("undated", nil)] {
                _ = try await a.library.savePersonalDevotional(LampDevotional(
                    id: id, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                    title: id, content: id, lastModified: date
                ), preserveLastModified: true, onlyOver: nil)
            }
            let ledger = try await a.library.personalDeletionLedger()
            #expect(ledger.entry(.devotional, "dated")?.presentSince == deletion)
            #expect(ledger.entry(.devotional, "undated")?.presentSince == clock)
            let stored = try await a.library.personalDevotional(id: "undated")
            #expect(stored?.lastModified == Date(timeIntervalSince1970: Double(clock) / 1_000))
        }
    }

    @Test(arguments: [false, true])
    func deletingTheHolderDoesNotRetryAdoption(picked: Bool) async throws {
        try await withClients { a, _ in
            if picked { try LampSyncFileRecords().save(toLibraryAt: a.library.rootURL) }
            try await adoptSkippingWriting(in: a)
            let other = LampLibrary(rootURL: a.library.rootURL)
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await other.deletePersonalDevotional(id: "b")
            }
            try await checkAdoption(a.library, imports: 0, skipped: [])
            #expect(try await a.library.editableModule(id: "study") != nil)
            #expect(try await items(.devotional, in: a.library).isEmpty)
            #expect(try await a.library.writingDeletion(id: "b") == .init(deletedAt: deletion))
            #expect(try await a.library.itemsHeldElsewhere().isEmpty)
        }
    }

    @Test func aSkipRecordGoesWithItsModule() async throws {
        try await withClients { a, _ in
            try await adoptSkippingWriting(in: a)
            try await a.library.deleteEditableModule(id: "study")
            try await create(.devotional, in: a)
            #expect(try await a.library.itemsHeldElsewhere().isEmpty)
            #expect(try await a.library.personalDevotional(id: "b")?.content == "Mine")
            #expect(try await a.library.writingDeletion(id: "b") == nil)
        }
    }

    @Test func aPendingInstallRetriesAfterLedgerDeletion() async throws {
        try await withClients { a, _ in
            try await install(writingFile("b"), in: a)
            let result = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
                throw CocoaError(.fileWriteNoPermission)
            }) {
                try await a.library.makeInstalledModulesEditable()
            }
            try #require(result.map(\.verdict) == [.adoptedInstallPending])
            try await a.library.deleteEditableModuleWriting(moduleID: "study", id: "b")
            try await holdWriting("b", in: a)
            try await checkAdoption(a.library, imports: 1, skipped: ["b"])
            #expect(try await a.library.installedModuleFiles().isEmpty)
            #expect(try await items(.devotional, in: a.library).isEmpty)
        }
    }

    // Ten seconds ahead of the clock in withClients.
    private var heldNoteDate: Date { Date(timeIntervalSince1970: TimeInterval(LampPinnedClock.secondsAfterAnyRealDate)) }

    private func plantHeldNote(in client: Client) async throws {
        try await client.library.plantVerseNote(LampVerseNote(
            id: "study:1001001", moduleID: LampPersonalModule.notes.id, reference: first,
            title: "Genesis", content: "In the beginning", lastModified: heldNoteDate
        ), preserveLastModified: true)
    }

    private func adoptSkippingNote(in client: Client) async throws {
        try await install(olderFile(), in: client)
        try await plantHeldNote(in: client)
        let result = try await client.library.makeInstalledModulesEditable()
        try #require(result.map(\.verdict) == [.adopted])
        try #require(result.flatMap(\.skipped).map(\.key) == ["study:1001001"])
        try #require(try await items(.notes, in: client.library).isEmpty)
    }

    @Test func renamingAHeldNoteAfterAdoptionReleasesTheModulesKey() async throws {
        try await withClients { a, _ in
            try await adoptSkippingNote(in: a)
            let held = try await a.library.itemsHeldElsewhere()
            #expect(held.map(\.key) == ["study:1001001"])
            #expect(held.first?.holder.key == held.first?.key)

            try await a.library.setPersonalVerseNote(reference: first, title: "Creation", content: "In the beginning")
            let rows = try await a.library.verseNotes(reference: first)
            #expect(rows.map(\.id) == ["personal-notes:1001001"])
            #expect(rows.map(\.title) == ["Creation"])
            #expect(try await a.library.itemsHeldElsewhere().isEmpty)

            try await a.library.setPersonalVerseNote(reference: first, content: "")
            #expect(try await a.library.verseNotes(reference: first).isEmpty)
        }
    }

    private func publishHeldNote(from a: Client, to b: Client) async throws {
        try await plantHeldNote(in: a)
        try await passWithoutFailures(a)
        try await passWithoutFailures(b)
        let rows = try await b.library.verseNotes(reference: first)
        try #require(rows.map(\.id) == ["personal-notes:1001001"])
        try #require(rows.first?.lastModified == heldNoteDate)
    }

    @Test func anEditOfAHeldNoteOutrunsThePeersCopy() async throws {
        try await withClients { a, b in
            try await publishHeldNote(from: a, to: b)
            try await a.library.setPersonalVerseNote(reference: first, title: "Creation", content: "In the beginning")
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            try #require(try await b.library.verseNotes(reference: first).map(\.title) == ["Creation"])
            try await settle(a, b)
            for client in [a, b] {
                #expect(try await client.library.verseNotes(reference: first).map(\.title) == ["Creation"])
            }
        }
    }

    @Test func emptyingAHeldNoteDeletesThePeersCopy() async throws {
        try await withClients { a, b in
            try await publishHeldNote(from: a, to: b)
            try await a.library.setPersonalVerseNote(reference: first, content: " ")
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            try #require(try await b.library.verseNotes(reference: first).isEmpty)
            try await settle(a, b)
            for client in [a, b] {
                #expect(try await client.library.verseNotes(reference: first).isEmpty)
            }
        }
    }

    @Test(arguments: [false, true])
    func editingAHeldNoteLetsTheModuleNoteArrive(deleting: Bool) async throws {
        try await withClients { a, b in
            try await adoptSkippingNote(in: a)
            try await create(.notes, in: b)
            try await add("a", kind: .notes, in: b)
            try await passWithoutFailures(b)
            try await a.library.setPersonalVerseNote(reference: first, content: deleting ? "" : "Creation")
            try await passWithoutFailures(a)
            try await passWithoutFailures(b)
            try #require(try await items(.notes, in: b.library) == ["a"])
            try #require(try await items(.notes, in: a.library) == ["a"])
            try await settle(a, b)
            for client in [a, b] {
                #expect(try await items(.notes, in: client.library) == ["a"])
                let mine = try await client.library.verseNotes(reference: first)
                #expect(mine.map(\.content) == (deleting ? [] : ["Creation"]))
            }
        }
    }

    @Test func aLegacyNoteKeyIsSkippedOnAdoption() async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            // A legacy row predates the ledger. A save through today's API records presence.
            _ = try await a.library.personalChangeStamp()
            let database = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            try await database.write { db in
                try db.execute(sql: """
                    INSERT INTO personal_notes (id, module_id, verse_id, book, chapter, verse, content, last_modified)
                    VALUES ('study:1001001', 'personal-notes', 1001001, 1, 1, 1, 'Legacy', 1)
                    """)
            }
            let result = try await a.library.makeInstalledModulesEditable()
            #expect(result.map(\.verdict) == [.adopted])
            let skipped = result.flatMap(\.skipped)
            #expect(skipped.map(\.key) == ["study:1001001"])
            #expect(skipped.first?.kind == .note)
            #expect(skipped.first?.holder.moduleID == LampPersonalModule.notes.id)
            #expect(skipped.first?.holder.moduleName == "My Notes")
            #expect(skipped.first?.holder.title == "Genesis 1:1")
            #expect(try await a.library.itemsHeldElsewhere() == skipped)
            #expect(try await a.library.verseNotes(reference: first).map(\.content) == ["Legacy"])
            #expect(try await a.library.personalDeletionLedger().entry(.note, "study:1001001") == nil)
        }
    }

    @Test func anIDCreateWouldRefuseStaysInstalled() async throws {
        try await withClients { a, _ in
            for id in ["notes", "Study", "study"] {
                try await install(LampPersonalNotesFile.archive([], moduleID: id), id: id, in: a)
            }
            let result = try await a.library.makeInstalledModulesEditable()
            #expect(result.map(\.verdict) == Array(repeating: .leftInstalled(.idRefused), count: 3))
            #expect(try await a.library.installedModuleFiles().count == 3)
            #expect(try await a.library.editableModules().isEmpty)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func adoptionKeepsTheModulesPictures(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            try await create(kind, in: a)
            try placePicture(kind, in: a)
            try await add("a", kind: kind, in: a, picture: true)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try placePicture(kind, in: b)
            let url = picture(kind, in: b)
            let inode = try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber
            let modulePath = kind == .notes ? notes : writing
            let root = b.library.rootURL
            try LampSyncRemovedModules.update(inLibraryAt: root) { $0.record(modulePath, at: deletion) }
            try #require(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt[modulePath] == deletion)
            #expect(try await b.library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
            // Check before the gather can discard an unrecorded removal itself.
            #expect(LampSyncRemovedModules.load(fromLibraryAt: root).removedAt[modulePath] == nil)
            _ = try await b.pass(adoptsEditableModules: true)
            #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber == inode)
            let path = kind == .notes ? "NoteMedia/study/sun.png" : "WritingMedia/study/a/sun.png"
            #expect(b.store.body(at: path) == Data([42]))
        }
    }

    @Test func anInterruptedAdoptionFinishes() async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            let log = Log()
            _ = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
                throw CocoaError(.fileWriteNoPermission)
            }) {
                try await a.pass(adoptsEditableModules: true, log: { level, message, detail in
                    if level == .notice, message.contains("editable"), message.contains("pending") {
                        log.note(detail)
                    }
                })
            }
            #expect(a.lastResult?.adoption.map(\.verdict) == [.adoptedInstallPending])
            #expect(log.lines == 1)
            try #require(try await a.library.installedModuleFiles().count == 1)
            try #require(try await items(.notes, in: a.library) == ["a"])
            let record = try #require(try await a.library.editableModule(id: "study"))
            #expect(record.renamedAt == nil)
            #expect(try await a.library.personalDeletionLedger().entry(.note, "study:1001001") == nil)
            try await a.library.deleteVerseNote(id: "study:1001001")
            try await add("b", kind: .notes, in: a)
            _ = try await a.pass()
            #expect(try await items(.notes, in: a.reading(notes)) == ["b"])
            let resumed = LampLibrary(rootURL: a.library.rootURL)
            #expect(try await resumed.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
            #expect(try await resumed.installedModuleFiles().isEmpty)
            #expect(try await items(.notes, in: resumed) == ["b"])
        }
    }

    @Test func oneAdoptingOneNotIsStable() async throws {
        try await withClients { a, b in
            try await install(olderFile(), in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            _ = try await b.pass()
            try await add("b", kind: .notes, in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(try await b.pass().contains(notes))
            #expect(b.lastOutcome?.uploaded.isEmpty == true)
            let file = try #require(try await b.library.installedModuleFiles().first)
            #expect(try Data(contentsOf: file.fileURL) == a.store.body(at: notes))
            #expect(try await b.library.editableModules().isEmpty)
            try await b.expectQuietPass()
            try await expectQuietAdoptingPass(a)
        }
    }

    @Test func aNoteFoldedBeforeIsNotDoubledAgain() async throws {
        try await withClients { a, b in
            try await install(olderFile(), in: a)
            try await a.library.setPersonalVerseNote(reference: first, content: "Folded")
            _ = try await a.pass(adoptsEditableModules: true)
            _ = try await b.pass(adoptsEditableModules: true)
            _ = try await b.pass(adoptsEditableModules: true)
            for client in [a, b] {
                let own = try await client.library.verseNotes(reference: first)
                #expect(own.map(\.id) == ["personal-notes:1001001"])
                #expect(own.map(\.content) == ["Folded"])
                let study = try await client.library.verseNotes(reference: first, moduleID: "study")
                #expect(study.map(\.id) == ["study:1001001"])
                #expect(study.map(\.content) == ["a"])
            }
            // B reconciled My Notes on first contact. Let A take that revision.
            _ = try await a.pass(adoptsEditableModules: true)
            let database = a.root.appendingPathComponent("collection.sqlite")
            try LampZlib.decompress(#require(a.store.body(at: "Notes/notes.lamp")), to: database)
            let queue = try DatabaseQueue(path: database.path)
            let ids = try await queue.read { try String.fetchAll($0, sql: "SELECT id FROM note_entries") }
            #expect(ids == ["personal-notes:1001001"])
            try await expectQuietAdoptingPass(a)
            try await expectQuietAdoptingPass(b)
        }
    }

    @Test func withoutTheInputNothingIsAdopted() async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            let result = try await LampSyncLibraryPass(
                library: a.library, store: a.store, source: a.source, preferenceSource: a.source,
                workspace: a.root.appendingPathComponent("pass"), defaults: a.defaults,
                defaultsDomain: a.suiteName, deviceName: "Test device", syncsWorkspaceFiles: false, openWritings: { [] }
            ).run()
            #expect(result.adoption.isEmpty)
            #expect(try await a.library.editableModules().isEmpty)
            #expect(try await a.library.installedModuleFiles().count == 1)
        }
    }

    @Test func candidatesSayWhatAdoptionDoes() async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            for id in ["daily", "weekly"] {
                let item = LampDevotional(id: "x", moduleID: id, moduleName: id, title: "Entry", content: "Text",
                                          created: modified, lastModified: modified)
                try await install(LampPersonalWritingFile.archive([item], moduleID: id), id: id, in: a)
            }
            let before = try await a.library.installedModuleFiles()
            let stamp = try await a.library.personalChangeStamp()
            // A second connection must be able to take a write lock even
            // while the preview reads an archive. Fail immediately on busy.
            let writer = try DatabaseQueue(path: a.library.rootURL.appendingPathComponent("UserData.sqlite").path)
            let preview = try await LampLibrary.$beforeReadingInstalledArchive.withValue({
                try writer.writeWithoutTransaction { db in
                    try db.inTransaction(.immediate) { .rollback }
                }
            }) {
                try await a.library.editableModuleAdoptionCandidates()
            }
            #expect(try await a.library.personalChangeStamp() == stamp)
            #expect(try await a.library.installedModuleFiles() == before)
            #expect(try await a.library.editableModules().isEmpty)
            #expect(try await a.library.itemsHeldElsewhere().isEmpty)
            #expect(preview.map(\.verdict) == [.adopted, .adopted, .adopted])
            let skipped = preview.flatMap(\.skipped)
            #expect(skipped.map(\.key) == ["x"])
            let item = try #require(skipped.first)
            #expect(Set([item.moduleID, item.holder.moduleID]) == ["daily", "weekly"])
            #expect(preview.first { $0.module.id == item.moduleID }?.skipped == [item])
            let actual = try await a.library.makeInstalledModulesEditable()
            #expect(preview == actual)
            #expect(try await a.library.itemsHeldElsewhere() == skipped)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional], [-10_000, 10_000] as [Int64])
    func aPickRecordsEveryItemAtTheLaterOfThePickAndItsOwnSecond(kind: LampModuleKind, offset: Int64) async throws {
        try await withClients { a, b in
            try await create(kind, in: a)
            try await add("a", kind: kind, in: a)
            try await add("b", kind: kind, in: a)
            let bytes = try await a.library.editableModuleArchive(id: "study")
            let own = LampSyncSavedAt.milliseconds(modified)
            let pick = own + offset
            try LampSyncFileRecords().save(toLibraryAt: b.library.rootURL)
            try await LampLibrary.$fixedMilliseconds.withValue(pick) {
                try await install(bytes, in: b)
            }
            // Conversion runs on the later clock supplied by withClients.
            try await checkAdoption(b.library, imports: 1, skipped: [])
            let ledger = try await b.library.personalDeletionLedger()
            let keys = kind == .notes ? ["study:\(first)", "study:\(first + 1)"] : ["a", "b"]
            for key in keys {
                let entry = ledger.entry(kind == .notes ? .note : .devotional, key)
                #expect(entry?.presentSince == max(pick, own))
            }
        }
    }

    private func publishDeletion(_ kind: LampModuleKind, from client: Client) async throws {
        var ledger = LampPersonalDeletionLedger()
        if kind == .notes { ledger.recordDeletion(.note, "study:1001001", at: deletion) }
        else { ledger.recordDeletion(.devotional, "a", at: deletion) }
        try await client.hasSyncedBefore()
        try await client.library.mergePersonalDeletionLedger(ledger)
        _ = try await client.pass()
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func firstConversionKeepsItemsDespiteTheIncomingLedger(kind: LampModuleKind) async throws {
        try await convertUnderIncomingLedger(kind, picked: true)
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func anUndatedConversionAppliesTheIncomingLedger(kind: LampModuleKind) async throws {
        try await convertUnderIncomingLedger(kind, picked: false)
    }

    private func convertUnderIncomingLedger(_ kind: LampModuleKind, picked: Bool) async throws {
        try await withClients { a, b in
            // The device that deleted "a" must receive its presence through
            // sync. Making the file there would record a save of its own.
            let maker = try Client()
            defer { maker.remove() }
            try await create(kind, in: maker)
            try placePicture(kind, in: maker)
            try await add("a", kind: kind, in: maker, picture: true)
            try await add("b", kind: kind, in: maker)
            try await publishDeletion(kind, from: a)
            try await create(kind, in: a)
            if picked { try LampSyncFileRecords().save(toLibraryAt: b.library.rootURL) }
            try await b.hasSyncedBefore()
            try await install(maker.library.editableModuleArchive(id: "study"), in: b)
            try placePicture(kind, in: b)
            let expected = picked ? ["a", "b"] : ["b"]
            let presence = picked ? deletion + 1 : nil
            _ = try await b.pass(adoptsEditableModules: true)
            #expect(b.lastResult?.adoption.first?.verdict == .adopted)
            #expect(try await items(kind, in: b.library) == expected)
            #expect(try await items(kind, in: b.reading(kind == .notes ? notes : writing)) == expected)
            let item: LampPersonalItemKind = kind == .notes ? .note : .devotional
            let key = kind == .notes ? "study:\(first)" : "a"
            let local = try await b.library.personalDeletionLedger()
            #expect(local.entry(item, key)?.deletedAt == deletion)
            #expect(local.entry(item, key)?.presentSince == presence)
            let other = local.entry(item, kind == .notes ? "study:\(first + 1)" : "b")
            if picked {
                #expect(other?.presentSince == deletion - 10_000)
            } else {
                #expect(other == nil)
            }
            let bundle = try #require(b.lastOutcome?.written?.bundle)
            let ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
            #expect(ledger.entry(item, key)?.deletedAt == deletion)
            #expect(ledger.entry(item, key)?.presentSince == presence)

            for _ in 0..<2 {
                _ = try await b.pass(adoptsEditableModules: true)
                #expect(b.lastOutcome?.failures == [])
                #expect(try await items(kind, in: b.library) == expected)
                // The pictures of a writing that went go too.
                let kept = picked || kind == .notes
                #expect((try? Data(contentsOf: picture(kind, in: b))) == (kept ? Data([42]) : nil))
            }
            _ = try await a.pass()
            #expect(a.lastOutcome?.failures == [])
            #expect(try await a.library.personalDeletionLedger().entry(item, key)?.presentSince == presence)
            #expect(try await items(kind, in: a.library) == expected)
            if picked { #expect(try Data(contentsOf: picture(kind, in: a)) == Data([42])) }
        }
    }

    @Test func deletingAFoldedWritingDoesNotHideTheInstalledCopy() async throws {
        try await convertAfterDeletingFoldedWriting(picked: true)
    }

    @Test func deletingAFoldedWritingAlsoDeletesTheUndatedCopy() async throws {
        try await convertAfterDeletingFoldedWriting(picked: false)
    }

    private func convertAfterDeletingFoldedWriting(picked: Bool) async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try placePicture(.devotional, in: a)
            try await add("a", kind: .devotional, in: a, picture: true)
            if picked { try LampSyncFileRecords().save(toLibraryAt: b.library.rootURL) }
            try await b.hasSyncedBefore()
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try placePicture(.devotional, in: b)
            try await b.library.savePersonalDevotional(LampDevotional(
                id: "a", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing",
                title: "Folded", content: "Folded", created: modified, lastModified: modified
            ), preserveLastModified: true)
            try await b.library.deletePersonalDevotional(id: "a")
            let before = try #require(try await b.library.writingDeletion(id: "a"))
            let deletedAt = try #require(before.deletedAt)
            let expected = picked ? ["a"] : []
            #expect(try await b.library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
            #expect(try await items(.devotional, in: b.library) == expected)
            let after = try await b.library.personalDeletionLedger().entry(.devotional, "a")
            if picked {
                #expect(after?.presentSince == deletedAt + 1)
            } else {
                #expect(after == before)
            }
            for _ in 0..<2 {
                _ = try await b.pass(adoptsEditableModules: true)
                #expect(b.lastOutcome?.failures == [])
                #expect(try await items(.devotional, in: b.library) == expected)
                #expect(try await b.library.personalDevotionals().isEmpty)
                #expect((try? Data(contentsOf: picture(.devotional, in: b))) == (picked ? Data([42]) : nil))
            }
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func resumedConversionRespectsDeletions(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            try await create(kind, in: a)
            try await add("a", kind: kind, in: a)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            _ = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
                throw CocoaError(.fileWriteNoPermission)
            }) {
                try await b.library.makeInstalledModulesEditable()
            }
            try #require(try await items(kind, in: b.library) == ["a"])
            if kind == .notes { try await b.library.deleteVerseNote(id: "study:1001001") }
            else { try await b.library.deleteEditableModuleWriting(moduleID: "study", id: "a") }
            #expect(try await b.library.makeInstalledModulesEditable().map(\.verdict) == [.adopted])
            #expect(try await items(kind, in: b.library).isEmpty)
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func aLaterSyncDeletesAnItemAfterConversion(kind: LampModuleKind) async throws {
        try await withClients { a, b in
            try await create(kind, in: a)
            try await add("a", kind: kind, in: a)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            _ = try await b.pass(adoptsEditableModules: true)
            try #require(try await items(kind, in: b.library) == ["a"])
            try await publishDeletion(kind, from: a)
            _ = try await b.pass(adoptsEditableModules: true)
            #expect(try await b.library.editableModule(id: "study") != nil)
            #expect(try await items(kind, in: b.library).isEmpty)
        }
    }

    @Test(arguments: ["verse_id = 0", "verse_id = 'bad'", "id = NULL", "content = NULL"])
    func aBadNoteDoesNotBlockSyncOfOtherNotes(_ change: String) async throws {
        try await withClients { a, _ in
            try await create(.notes, in: a)
            let file = a.root.appendingPathComponent("study.lamp")
            let entries = [first, first + 1].map {
                LampVerseNote(id: "study:\($0)", reference: $0, content: "Entry", lastModified: modified)
            }
            let schema = LampPersonalNotesFile.schema.replacingOccurrences(of: "content TEXT NOT NULL", with: "content TEXT")
            try LampPersonalFile.archive(
                kind: .notes, moduleID: "study", schema: LampPersonalFile.metaSchema + schema
            ) { db in
                try LampPersonalNotesFile.write(entries, moduleID: "study", into: db)
                try db.execute(sql: "UPDATE note_entries SET \(change) WHERE verse_id = ?", arguments: [first + 1])
            }.write(to: file)
            let span = try await a.library.mergeEditableModuleForSync(
                from: file, expectedID: "study", expectedKind: .notes
            )
            #expect(span.result.importedCount == 1)
            #expect(span.result.skippedCount == 1)
            #expect(try await items(.notes, in: a.library) == ["Entry"])
            try await add("b", kind: .notes, in: a)
            let again = try await a.library.mergeEditableModuleForSync(
                from: file, expectedID: "study", expectedKind: .notes
            )
            // Only a row that lost its verse key leaves the second note unanswered.
            #expect(again.result.heldBeyondFile == change.hasPrefix("verse_id"))
        }
    }

    @Test func aNewNoteGoesUpDespiteAMalformedRowAtItsVerse() async throws {
        try await withClients { a, b in
            try await agree(.notes, a, b)
            let module = try #require(try await a.library.editableModule(id: "study"))
            let schema = LampPersonalNotesFile.schema.replacingOccurrences(of: "content TEXT NOT NULL", with: "content TEXT")
            let row = LampVerseNote(id: "study:\(first)", reference: first, content: "Remote", lastModified: modified)
            let file = try LampPersonalFile.archive(module, entrySchema: schema) { db in
                try LampPersonalNotesFile.write(row, moduleID: "study", into: db)
                try db.execute(sql: "UPDATE note_entries SET content = NULL WHERE verse_id = ?", arguments: [row.reference])
            }
            _ = try await a.store.write(file, to: notes, condition: .unconditional)
            let saved = try #require(try await a.library.setPersonalVerseNote(
                reference: first, moduleID: "study", content: "Local"))
            let before = try #require(try await a.library.agreedItems(moduleID: "study"))
            try #require(before.seconds[LampExactID(saved.id)] == nil)

            try await passWithoutFailures(a)
            #expect(a.lastOutcome?.reconciled == [notes])
            #expect(a.lastOutcome?.uploaded.contains(notes) == true)
            #expect(try await items(.notes, in: a.reading(notes)) == ["Local"])
            let after = try #require(try await a.library.agreedItems(moduleID: "study"))
            #expect(after.seconds[LampExactID(saved.id)] == LampLibrary.wholeSecond(saved.lastModified))
        }
    }

    @Test func aMalformedWritingStillAnswersItsID() async throws {
        try await withClients { a, _ in
            try await create(.devotional, in: a)
            try await add("a", kind: .devotional, in: a)
            let file = a.root.appendingPathComponent("study.lamp")
            let schema = LampPersonalWritingFile.schema.replacingOccurrences(of: "title TEXT NOT NULL", with: "title TEXT")
            try LampPersonalFile.archive(
                kind: .devotional, moduleID: "study", schema: LampPersonalFile.metaSchema + schema
            ) { db in
                try LampPersonalWritingFile.write([], moduleID: "study", into: db)
                try db.execute(sql: """
                    INSERT INTO devotional_entries (id, module_id, content_json, created)
                    VALUES ('a', 'study', 'Text', 1)
                    """)
            }.write(to: file)
            let span = try await a.library.mergeEditableModuleForSync(
                from: file, expectedID: "study", expectedKind: .devotional
            )
            #expect(span.result.skippedCount == 1)
            #expect(!span.result.heldBeyondFile)
            #expect(try await items(.devotional, in: a.library) == ["a"])
        }
    }

    @Test(arguments: [LampModuleKind.notes, .devotional])
    func unpublishedPicturesStayOffTheServer(kind: LampModuleKind) async throws {
        try await withClients { a, _ in
            try await create(kind, in: a)
            try placePicture(kind, in: a)
            try await add("a", kind: kind, in: a, picture: true)
            _ = try await a.pass(whileGathering: {
                do {
                    try await a.library.deleteEditableModule(id: "study")
                    // The best-effort sweep can leave the gathered file readable.
                    try placePicture(kind, in: a)
                } catch { Issue.record(error) }
            })
            let path = kind == .notes ? "NoteMedia/study/sun.png" : "WritingMedia/study/a/sun.png"
            #expect(a.store.body(at: path) == nil)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: path) == nil)
        }
    }

    @Test(arguments: [false, true])
    func recreationDuringAPassCancelsTheTombstone(handImport: Bool) async throws {
        try await withClients { a, b in
            try await create(.notes, in: a)
            _ = try await a.pass()
            try await b.library.setPersonalVerseNote(reference: first, content: "Download")
            _ = try await b.pass()
            let library = a.library
            let file = a.root.appendingPathComponent("study.lamp")
            try olderFile().write(to: file)
            try await library.deleteEditableModule(id: "study")
            let path = "Notes/notes.lamp"
            a.store.beforeDownload(path) {
                if handImport { try await library.importEditableModule(from: file) }
                else { try await library.createEditableModule(kind: .notes, name: "New", id: "study", renamedAt: nil) }
            }
            _ = try await a.pass()
            #expect(!a.store.isArmed(path))
            #expect(a.lastOutcome?.tombstoned.contains(notes) == false)
            #expect(a.lastOutcome?.reaped.contains(notes) == false)
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notes)?.isMember == true)
            #expect(a.store.body(at: notes) != nil)
            _ = try await a.pass()
            #expect(try await library.editableModule(id: "study") != nil)
        }
    }

    @Test func aMissingSharedWritingPictureReturnsOnTheNextPass() async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try placePicture(.devotional, in: a)
            try await add("a", kind: .devotional, in: a, picture: true)
            _ = try await a.pass()
            _ = try await b.pass()
            let path = "WritingMedia/study/a/sun.png"
            let url = picture(.devotional, in: b)
            try #require(try Data(contentsOf: url) == Data([42]))
            let before = a.store.downloads(of: path)
            try FileManager.default.removeItem(at: url.deletingLastPathComponent())
            _ = try await b.pass()
            #expect(try Data(contentsOf: url) == Data([42]))
            #expect(a.store.downloads(of: path) == before + 1)
            try await b.expectQuietPass()
        }
    }

    enum Leftover: CaseIterable { case intact, unreadable, archiveOnly }

    @Test(arguments: [false, true], Leftover.allCases)
    func deletingBeforeRetryLeavesNothingToConvert(remote: Bool, leftover: Leftover) async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            _ = try await LampLibrary.$beforeRemovingAdoptedInstall.withValue({ _ in
                throw CocoaError(.fileWriteNoPermission)
            }) {
                try await a.library.makeInstalledModulesEditable()
            }
            let file = try #require(try await a.library.installedModuleFiles().first)
            let database = try #require(a.library.installedDatabaseURL(moduleID: "study"))
            switch leftover {
            case .intact: break
            case .unreadable: try Data("broken".utf8).write(to: database, options: .atomic)
            case .archiveOnly: try FileManager.default.removeItem(at: database)
            }
            if remote {
                try #require(try await a.library.removeEditableModuleDeletedElsewhere(
                    id: "study", kind: .notes, ifUnchangedSince: nil
                ))
            } else {
                try await a.library.deleteEditableModule(id: "study")
            }
            #expect(!FileManager.default.fileExists(atPath: database.path))
            #expect(!FileManager.default.fileExists(atPath: file.fileURL.path))
            #expect(try await a.library.makeInstalledModulesEditable().isEmpty)
            #expect(try await a.library.editableModules().isEmpty)
            try await create(.notes, in: a)
        }
    }

    @Test(arguments: [false, true], ["a", "A"])
    func anInstalledWritingKeepsItsOnlyPicture(erase: Bool, id: String) async throws {
        try await withClients { a, b in
            try await create(.devotional, in: a)
            try placePicture(.devotional, in: a)
            try await add("a", kind: .devotional, in: a, picture: true)
            try await install(a.library.editableModuleArchive(id: "study"), in: b)
            try placePicture(.devotional, in: b)
            try await b.library.createEditableModule(kind: .devotional, name: "Other", id: "other", renamedAt: nil)
            try await b.library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: "other", moduleName: "Other", title: "Other", content: "Here",
                created: modified, lastModified: modified
            ), preserveLastModified: true)
            if erase {
                try await b.library.erasePersonalData(kinds: [.writing])
            } else {
                try await b.library.deleteEditableModule(id: "other")
            }
            #expect(try Data(contentsOf: picture(.devotional, in: b)) == Data([42]))
        }
    }
}

extension LampSyncEditableModulePassTests {
    private func removeInstall(_ client: Client) async throws {
        try await client.library.remove(moduleID: "study")
        try LampSyncRemovedModules.update(inLibraryAt: client.library.rootURL) { $0.record(notes, at: deletion) }
    }

    private func repick(_ bytes: Data, in client: Client) async throws {
        try await removeInstall(client)
        try await LampLibrary.$fixedMilliseconds.withValue(deletion + 10_000) {
            try await install(bytes, in: client)
        }
    }

    private func queued(_ client: Client) -> Int64? {
        LampSyncRemovedModules.load(fromLibraryAt: client.library.rootURL).removedAt[notes]
    }

    @Test func aRepickWithoutARecordBeatsAnEarlierServerCopy() async throws {
        try await withClients { a, b in
            let pick = try olderFile(flag: 0.databaseValue)
            try await install(olderFile(), in: b)
            _ = try await b.pass()
            try #require(a.store.body(at: notes) != pick)
            try await install(pick, in: a)
            try await repick(pick, in: a)
            try #require(a.record(notes) == nil)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.failures == [])
            #expect(a.lastOutcome?.keptLocal == [notes])
            #expect(a.lastOutcome?.uploaded.contains(notes) == true)
            #expect(a.store.body(at: notes) == pick)
            #expect(queued(a) == nil)
        }
    }

    /// The one way a server counts as having this device's copy where its own
    /// was never taken in: a read-only file picked after it was removed goes
    /// up over the server's unmerged. The server's words on a verse go with
    /// its file then. If the module is made editable here before the other
    /// device's copy comes back, a note deleted from it is deleted there too,
    /// though nobody here has seen that one.
    @Test func aLaterPickSentOverTheServersCopyCountsAsAgreed() async throws {
        try await withClients { a, b in
            try await install(olderFile(), in: b)
            _ = try await b.pass(adoptsEditableModules: true)
            try await b.library.setPersonalVerseNote(reference: first, moduleID: "study", content: "Theirs")
            _ = try await b.pass()
            let pick = try olderFile(flag: 0.databaseValue)
            try await install(pick, in: a)
            try await repick(pick, in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            try #require(a.lastOutcome?.keptLocal == [notes])
            let server = try #require(try await a.library.syncServersMet().server(source: a.source, account: nil))
            #expect(server.number(ofCollection: notes) == server.number)

            try await repick(olderFile(), in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            let note = LampLibrary.noteID(moduleID: "study", reference: first)
            try #require(try await a.library.verseNotes(reference: first, moduleID: "study").map(\.content) == ["a"])
            try await LampLibrary.$fixedMilliseconds.withValue(deletion + 20_000) {
                try await a.library.deleteVerseNote(id: note)
            }
            _ = try await a.pass()
            let bundle = try #require(a.lastOutcome?.written?.bundle)
            #expect(LampSyncBundleLedgers.personalDeletions(in: bundle)?.isDeleted(.note, note, itemModified: nil) == true)
            _ = try await b.pass()
            #expect(try await b.library.verseNotes(reference: first, moduleID: "study").isEmpty)
        }
    }

    @Test func aReadOnlyRepickLeavesAnUnchangedMemberAlone() async throws {
        try await withClients { a, _ in
            let bytes = try olderFile(flag: 0.databaseValue)
            try await install(bytes, in: a)
            _ = try await a.pass()
            let before = try #require(a.record(notes))
            try await repick(bytes, in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.tombstoned == [])
            #expect(a.lastOutcome?.uploaded == [])
            #expect(a.store.body(at: notes) == bytes)
            #expect(a.record(notes) == before)
            #expect(queued(a) == nil)
        }
    }

    @Test func aRepickOfDifferentBytesGoesUpAgainstTheRecord() async throws {
        try await withClients { a, _ in
            try await install(olderFile(), in: a)
            _ = try await a.pass()
            let pick = try olderFile(flag: 0.databaseValue)
            let downloads = a.store.downloads(of: notes)
            try await repick(pick, in: a)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.uploaded == [notes])
            #expect(a.store.downloads(of: notes) == downloads)
            #expect(a.store.body(at: notes) == pick)
            #expect(queued(a) == nil)
        }
    }

    @Test func anEpochRestoreLeavesTheRemovalStanding() async throws {
        try await withClients { a, _ in
            let bytes = try olderFile(flag: 0.databaseValue)
            try await install(bytes, in: a)
            _ = try await a.pass()
            try await removeInstall(a)
            let file = a.root.appendingPathComponent("study.lamp")
            _ = try await a.library.installReporting(from: file, dating: .fetched)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.tombstoned == [notes])
            #expect(a.store.body(at: notes) == nil)
            #expect(queued(a) == nil)
        }
    }

    private struct Interrupted: Error {}
    private struct StopAfterGather: LampSyncLibraryPass.SettingsPart {
        func receive(_ snapshot: LampSyncSettingsStore.Snapshot) {}
        func contribute(_ bundle: inout LampSyncSettingsBundle) throws { throw Interrupted() }
        func committed(_ written: LampSyncSettingsStore.Snapshot) {}
    }

    @Test func aThrownPassKeepsTheRepickDatedAgainstATombstone() async throws {
        try await withClients { a, b in
            let bytes = try olderFile(flag: 0.databaseValue)
            try await install(bytes, in: a)
            _ = try await a.pass()
            _ = try await b.pass()
            try await removeInstall(b)
            try await repick(bytes, in: a)
            await #expect(throws: Interrupted.self) {
                _ = try await a.pass(adoptsEditableModules: true, settings: .client(StopAfterGather()))
            }
            #expect(queued(a) == deletion)
            _ = try await b.pass()
            try #require(b.lastOutcome?.tombstoned == [notes])
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.uploaded == [notes])
            #expect(a.store.body(at: notes) == bytes)
            #expect(queued(a) == nil)
        }
    }

    @Test func lostRecordsReturnAnEmptyModuleAndTheNextRemovalCarries() async throws {
        try await withClients { a, _ in
            try await create(.notes, in: a)
            try await add("a", kind: .notes, in: a)
            _ = try await a.pass()
            try Data("broken".utf8).write(to: LampSyncFileRecords.url(inLibraryAt: a.library.rootURL))
            try await LampLibrary.$fixedMilliseconds.withValue(deletion) {
                try await a.library.deleteEditableModule(id: "study")
            }
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastOutcome?.installed.contains(notes) == true)
            #expect(a.lastOutcome?.tombstoned == [])
            #expect(queued(a) == nil)
            _ = try await a.pass(adoptsEditableModules: true)
            #expect(a.lastResult?.adoption.map(\.verdict) == [.adopted])
            #expect(try await items(.notes, in: a.library).isEmpty)
            #expect(try await items(.notes, in: a.reading(notes)).isEmpty)
            try await deleteAndPublish(a)
            #expect(a.lastOutcome?.tombstoned == [notes])
            #expect(a.store.body(at: notes) == nil)
        }
    }

    @Test(arguments: [false, true])
    func aFailedOrChangedRepickStaysQueued(changed: Bool) async throws {
        try await withClients { a, b in
            try await install(olderFile(), in: b)
            _ = try await b.pass()
            let bytes = try olderFile(flag: 0.databaseValue)
            try await install(bytes, in: a)
            try await repick(bytes, in: a)
            let library = a.library, source = a.source
            try LampSyncRemovedModules.update(inLibraryAt: library.rootURL) { $0.record(notes, at: deletion, for: source) }
            a.store.beforeDownload(notes) {
                if changed { try await library.remove(moduleID: "study") }
                else { throw Interrupted() }
            }
            _ = try await a.pass(adoptsEditableModules: true)
            if changed {
                #expect(a.lastOutcome?.changedDuringPass == [notes])
            } else {
                #expect(a.lastOutcome?.failures.first?.hasPrefix(notes + ": ") == true)
            }
            #expect(queued(a) == deletion)
        }
    }

    @Test func aLaterQueuedRemovalOutlivesAnInspectedPick() async throws {
        try await withClients { a, _ in
            let bytes = try olderFile(flag: 0.databaseValue)
            try await install(bytes, in: a)
            _ = try await a.pass()
            try await repick(bytes, in: a)
            let later = deletion + 20_000
            _ = try await a.pass(whileGathering: {
                do {
                    try LampSyncRemovedModules.update(inLibraryAt: a.library.rootURL) { $0.record(notes, at: later) }
                } catch { Issue.record(error) }
            })
            #expect(a.lastOutcome?.tombstoned == [notes])
            #expect(a.lastOutcome?.written?.bundle.manifest.entry(at: notes)?.deletedAt == later)
            #expect(queued(a) == nil)
        }
    }
}
