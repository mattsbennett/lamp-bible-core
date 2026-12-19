import Foundation
import GRDB
@testable import LampCore
import LampModuleKit
import Testing

@MainActor
struct LampWritingFootnoteTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let definitions = "[^é]: First\n[^b]: Second"
    private let words = "First\n\nSecond"
    private var body: String { "See here[^é] and there[^b].\n\n" + definitions }
    private let blocks = """
        [{"content":{"text":"See here[^é] and there[^b]."},"type":"heading"},\
        {"content":{"text":"[^é]: First\\n[^b]: Second"},"type":"paragraph"}]
        """
    private let second = 1_800_000_000

    private func writing(
        _ field: String? = nil, title: String = "Dawn", module: String = LampPersonalModule.writing.id,
        modified: Int? = nil, contentJSON: String? = nil
    ) -> LampDevotional {
        LampDevotional(
            id: "dawn", moduleID: module, moduleName: "My Writing", title: title,
            content: body, contentJSON: contentJSON, footnotes: field,
            created: Date(timeIntervalSince1970: Double(second)),
            lastModified: Date(timeIntervalSince1970: Double(modified ?? second)), isEditable: true
        )
    }

    @Test func onlyExactDefinitionsRepeatTheBody() throws {
        func repeats(_ field: String?, in text: String? = nil, blocks: String? = nil) -> Bool {
            LampDevotionalFootnotes.fieldRepeatsBody(
                footnotes: field, content: text ?? body, contentJSON: blocks
            )
        }
        #expect(repeats(definitions))
        let wrapper = try LampPersonalWritingFile.contentJSON(for: writing())
        #expect(repeats(definitions, blocks: wrapper))
        #expect(!repeats(definitions, in: "Edited " + body, blocks: wrapper))
        #expect(repeats(" \n" + words + "\n"))
        #expect(!repeats("[^e\u{301}]: First\n[^b]: Second"))
        #expect(!repeats("[^b]: Second\n[^é]: First"))
        #expect(!repeats("Introduction\n" + definitions))
        #expect(!repeats(definitions + " edition"))
        #expect(!repeats(definitions, blocks: "[]"))
        #expect(!repeats(definitions, in: "Only prose[^é]."))
        #expect(!repeats("Second\n\nFirst"))
        #expect(!repeats("First\n\nChanged"))
        #expect(!repeats(" \n\t"))
        #expect(!repeats(nil))
        #expect(!repeats("First\n\nSecond", in: "[^a]: First\n[^a]: Second"))
        #expect(repeats(words, in: "[^é]: First\n[^e\u{301}]: Second"))
        #expect(!repeats("e\u{301}", in: "[^a]: é"))
        #expect(!repeats("[^a]: e\u{301}", in: "[^a]: é"))
        #expect(!repeats("[^a]: First\nNext", in: "[^a]: First\n    Next"))
    }

    @Test func fileFieldFollowsTheWritingReadFromTheRow() throws {
        var row = try LampPersonalWritingFile.row(
            for: writing(definitions), normalizingMediaIn: FileManager.default.temporaryDirectory
        )
        let cases: [(String?, Bool)] = [
            (row.footnotesJSON, true),
            (#"[{"id":"1","content":"First"},{"id":"2","content":"Second"}]"#, true),
            (#"[{"id":"é","content":"Changed"},{"id":"b","content":"Second"}]"#, false),
            (nil, false)
        ]
        for (field, expected) in cases {
            row.footnotesJSON = field
            let read = LampPersonalWritingFile.writing(from: row)
            let projected = LampDevotionalFootnotes.fieldRepeatsBody(
                footnotesJSON: field, content: read.content, contentJSON: read.contentJSON
            )
            #expect(projected == expected)
            #expect(projected == LampDevotionalFootnotes.fieldRepeatsBody(
                footnotes: read.footnotes, content: read.content, contentJSON: read.contentJSON
            ))
        }
    }

    @Test func authoredFieldsCompareEachWritingWithItsOwnBody() {
        for field in [definitions, words] {
            let repeated = writing(field)
            #expect(repeated.differingAuthoredFields(from: writing()).isEmpty)
            #expect(writing().differingAuthoredFields(from: repeated).isEmpty)
            #expect(repeated.differingAuthoredFields(from: writing("Correction")) == ["footnotes"])
            #expect(repeated.differingAuthoredFields(from: writing("null")) == ["footnotes"])
            #expect(repeated.differingAuthoredFields(from: repeated.withContent("Other")) == ["text"])
            #expect(repeated.differingAuthoredFields(from: writing().withContent("Other")) == ["text"])
            #expect(writing().differingAuthoredFields(from: repeated.withContent("Other")) == ["text", "footnotes"])
        }
    }

    @Test func repeatedFieldsAgreeAcrossAllBodyFormats() throws {
        let wrapper = try LampPersonalWritingFile.contentJSON(for: writing())
        let copies = [nil, wrapper, blocks].flatMap { json in
            [writing(contentJSON: json), writing(definitions, contentJSON: json)]
        }
        for local in copies {
            for incoming in copies {
                #expect(local.differingAuthoredFields(from: incoming).isEmpty)
            }
        }
    }

    @Test func matchingFieldsStillAgreeWhenOnlyOneBodyDefinesThem() {
        let plain = writing(definitions)
        var other = plain.withContent("Other")
        other.contentJSON = #"[{"content":{"text":"Other"},"type":"heading"}]"#
        for (a, b) in [(plain, other), (other, plain)] {
            #expect(a.differingAuthoredFields(from: b) == ["text"])
            #expect(!LampSyncConflict.differences(between: a, and: b).contains(.footnotes))
        }
    }

    @Test func markdownLabelsCompareByBytes() {
        let composed = writing("[^é]: Other", contentJSON: blocks)
        let decomposed = writing("[^e\u{301}]: Other", contentJSON: blocks)
        for (a, b) in [(composed, decomposed), (decomposed, composed)] {
            #expect(a.differingAuthoredFields(from: b) == ["footnotes"])
            #expect(LampSyncConflict.differences(between: a, and: b) == [.footnotes])
        }
    }

    @Test func aPlainWritingAndItsExportAgree() throws {
        let plain = writing(definitions)
        var wrapped = plain
        wrapped.contentJSON = try LampPersonalWritingFile.contentJSON(for: plain)
        for (local, incoming) in [(plain, wrapped), (wrapped, plain)] {
            #expect(local.differingAuthoredFields(from: incoming).isEmpty)
            #expect(LampSyncConflict.differences(between: local, and: incoming).isEmpty)
        }
    }

    private func withClients(_ body: (Client, Client) async throws -> Void) async throws {
        let a = try Client()
        defer { a.remove() }
        let b = try Client(sharing: a.store)
        defer { b.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(Int64(second) * 1_000) {
            try await body(a, b)
        }
    }

    private func database(_ client: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: client.library.rootURL.appendingPathComponent("UserData.sqlite").path)
    }

    // Seed the column as an older build left it, bypassing the writer.
    private func seed(_ field: String, in client: Client) async throws {
        try await database(client).write { db in
            try db.execute(sql: "UPDATE personal_devotionals SET footnotes = ? WHERE id = 'dawn'", arguments: [field])
            try #require(db.changesCount == 1)
        }
    }

    private func checkRow(_ client: Client, at expected: Int, field: String? = nil) async throws {
        let (actual, modified): (String?, Int) = try await database(client).read { db in
            let row = try #require(try Row.fetchOne(db, sql: """
                SELECT footnotes, last_modified FROM personal_devotionals WHERE id = 'dawn'
                """))
            return (row["footnotes"], row["last_modified"])
        }
        #expect(LampExactID.same(actual, field), "Writing at second \(expected)")
        #expect(modified == expected)
    }

    private func checkCopy(_ client: Client, matches expected: LampDevotional) async throws {
        let stored = try #require(try await client.library.personalDevotional(id: expected.id))
        #expect(LampLibrary.sameWritingCopy(stored, expected))
    }

    private func merge(_ incoming: LampDevotional, into client: Client) async throws {
        let file = client.root.appendingPathComponent("incoming.lamp")
        try LampPersonalWritingFile.archive([incoming], normalizingMediaIn: client.root).write(to: file)
        try await client.library.importPersonalDevotional(from: file, forSync: true)
    }

    @Test func onlyRealBlocksKeepTheFieldOnDisk() async throws {
        let wrapper = try LampPersonalWritingFile.contentJSON(for: writing())
        try await withClients { a, _ in
            for json in [nil, wrapper, blocks] {
                let copy = writing(definitions, contentJSON: json)
                try await a.library.savePersonalDevotional(copy, preserveLastModified: true)
                try await checkRow(a, at: second, field: json == blocks ? definitions : nil)
            }
        }
    }

    @Test func extraDefinitionInBlocksIsSetAside() async throws {
        try await withClients { a, _ in
            let local = writing()
            let incoming = writing(definitions + "\n[^c]: Third", contentJSON: blocks)
            #expect(local.differingAuthoredFields(from: incoming) == ["footnotes"])
            try await a.library.savePersonalDevotional(local)
            try await merge(incoming, into: a)
            let conflict = try #require(try await a.library.pendingSyncConflicts().first)
            #expect(conflict.differences == [.footnotes, .formatting])
            try await checkCopy(a, matches: local)
        }
    }

    @Test(arguments: [false, true])
    func fillingBlocksTakesTheirFieldWithoutRedating(seeded: Bool) async throws {
        try await withClients { a, _ in
            try await a.library.savePersonalDevotional(writing())
            if seeded { try await seed(definitions, in: a) }
            let before = try #require(try await a.library.writingDeletion(id: "dawn"))
            try await watchConflicts(a)
            let incoming = writing(definitions, contentJSON: blocks)
            try await merge(incoming, into: a)
            try await requireNoConflicts(a)
            try await checkRow(a, at: second, field: definitions)
            try await checkCopy(a, matches: incoming)
            #expect(try await a.library.writingDeletion(id: "dawn") == before)
        }
    }

    @Test func meetingPlainTextLeavesBlocksAndRevisionAlone() async throws {
        try await withClients { a, _ in
            let local = writing(definitions, contentJSON: blocks)
            try await a.library.savePersonalDevotional(local)
            try await watchConflicts(a)
            let before = try await a.library.personalRevision(of: .devotional)
            try await merge(writing(), into: a)
            try await requireNoConflicts(a)
            try await checkCopy(a, matches: local)
            #expect(try await a.library.personalRevision(of: .devotional) == before)
        }
    }

    @Test func fillingOnlyMediaKeepsTheLocalField() async throws {
        try await withClients { a, _ in
            var local = writing(definitions, contentJSON: blocks)
            try await a.library.savePersonalDevotional(local)
            var incoming = writing()
            incoming.mediaJSON = "[]"
            try await merge(incoming, into: a)
            local.mediaJSON = incoming.mediaJSON
            try await checkCopy(a, matches: local)
        }
    }

    @Test func everyWriteDropsRepeatsAtTheSavesOwnSecond() async throws {
        try await withClients { a, b in
            let library = a.library
            let ordinary = try await library.savePersonalDevotional(writing(definitions))
            #expect(ordinary.footnotes == nil)
            try await checkRow(a, at: second)

            let result = try await library.savePersonalDevotional(writing(words), overCopySavedAt: ordinary.lastModified)
            guard case .saved(let held) = result else { Issue.record("Held save refused"); return }
            #expect(held.footnotes == nil)
            try await checkRow(a, at: second + 1)

            let exact = try #require(try await library.savePersonalDevotional(
                writing(definitions, modified: second + 5), preserveLastModified: true, onlyOver: held
            ))
            #expect(exact.footnotes == nil)
            try await checkRow(a, at: second + 5)

            let file = a.root.appendingPathComponent("incoming.lamp")
            let incoming = writing(words, title: "Later", modified: second + 8)
            try LampPersonalWritingFile.archive([incoming], normalizingMediaIn: a.root).write(to: file)
            let taken = try await library.importPersonalDevotional(from: file, forSync: true)
            #expect(taken.imported.map(\.title) == ["Later"])
            try await checkRow(a, at: second + 8)

            let other = writing(definitions, title: "Chosen", modified: second + 8)
            try LampPersonalWritingFile.archive([other], normalizingMediaIn: a.root).write(to: file)
            _ = try await library.importPersonalDevotional(from: file, forSync: true)
            let pair = try #require(try await library.pendingSyncConflicts().first)
            _ = try await library.resolveSyncConflict(id: pair.id, keeping: .otherDevice)
            #expect(try await library.personalDevotional(id: "dawn")?.title == "Chosen")
            try await checkRow(a, at: second + 9)

            try await seed(words, in: a)
            let backup = a.root.appendingPathComponent("Backup")
            _ = try await library.exportPortableBackup(to: backup)
            _ = try await b.library.restorePortableBackup(from: backup)
            try await checkRow(b, at: second + 9)

            // An ordinary save can inherit blocks that the caller left out.
            var rich = writing(definitions)
            rich.contentJSON = #"[{"type":"heading","text":"Dawn"}]"#
            try await library.savePersonalDevotional(rich)
            try await library.savePersonalDevotional(writing(words))
            try await checkRow(a, at: second + 11, field: words)
            let changed = "[^e\u{301}]: First\n[^b]: Second"
            let stored = try await library.personalDevotional(id: "dawn")
            _ = try await library.savePersonalDevotional(writing(changed), preserveLastModified: true, onlyOver: stored)
            try await checkRow(a, at: second, field: changed)
        }
    }

    @Test func sweepAndConflictReasonsIgnoreOnlyTheRepeat() async throws {
        try await withClients { a, _ in
            try await a.library.savePersonalDevotional(writing())
            let db = try database(a)
            for title in ["Dawn", "Evening"] {
                let payload = try LampSyncConflictPayload.encode(writing(definitions, title: title))
                try await db.write { db in
                    try db.execute(sql: """
                        INSERT INTO sync_conflicts (kind, id, detected, payload_json)
                        VALUES ('devotional', 'dawn', 1800000000, ?)
                        """, arguments: [payload])
                }
                let pairs = try await a.library.pendingSyncConflicts()
                if title == "Dawn" {
                    #expect(pairs.isEmpty)
                    #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM sync_conflicts") } == 0)
                } else {
                    #expect(pairs.map(\.differences) == [[.title]])
                }
            }
        }
    }

    @Test func importAndUndoIgnoreOnlyTheRepeatedFieldInBlocks() {
        let stored = writing(contentJSON: blocks)
        let repeated = writing(definitions, contentJSON: blocks)
        let extra = writing(definitions + "\n[^c]: Third", contentJSON: blocks)
        let markdown = writing().withContent("# " + body)
        #expect(LampWritingImport.asWritten(repeated).differingAuthoredFields(from: markdown).isEmpty)
        #expect(LampWritingImport.asWritten(extra).differingAuthoredFields(from: markdown) == ["footnotes"])
        #expect(LampWritingImport.sameStoredCopy(stored, repeated))
        #expect(!LampWritingImport.sameStoredCopy(stored, extra))
        #expect(!LampWritingImport.sameStoredCopy(stored, writing()))
    }

    @Test func undoRestoresTheEarlierWritingWithoutItsRepeat() async throws {
        try await withClients { a, _ in
            try await a.library.savePersonalDevotional(writing())
            try await seed(definitions, in: a)
            let later = second + 10
            let plan = try await a.library.planWritingImport([.init(
                path: "dawn.md", markdown: "---\nid: dawn\ntitle: Evening\n---\n\(body)",
                modified: Date(timeIntervalSince1970: Double(later))
            )])
            let item = try #require(plan.items.first)
            #expect(item.changes == ["title"])
            let result = try await a.library.applyWritingImport(plan, selecting: [item.id])
            var record = result.undo
            try #require(record.writings.count == 1)
            try await checkRow(a, at: later)
            // An undo recorded on an older build still includes the repeat
            // after a meeting has removed it from the live copy.
            record.writings[0].written = try LampSyncConflictPayload.encode(
                writing(words, title: "Evening", modified: later)
            )
            let undo = try await a.library.undoWritingImport(record)
            #expect(undo.undone == ["Evening"])
            #expect(undo.kept.isEmpty)
            let restored = try #require(try await a.library.personalDevotional(id: "dawn"))
            #expect(restored.title == "Dawn")
            #expect(LampExactID.same(restored.content, body))
            let date = try #require(restored.lastModified)
            #expect(date > Date(timeIntervalSince1970: Double(later)))
            try await checkRow(a, at: LampLibrary.wholeSecond(date))
        }
    }

    // A sweep could hide a conflict before the pass returns.
    private func watchConflicts(_ client: Client) async throws {
        try await database(client).write { db in
            try db.execute(sql: """
                CREATE TABLE seen_conflicts (id TEXT);
                CREATE TRIGGER watch_conflicts AFTER INSERT ON sync_conflicts
                BEGIN INSERT INTO seen_conflicts VALUES (NEW.id); END;
                """)
        }
    }

    private func requireNoConflicts(_ client: Client) async throws {
        let conflicts = try await database(client).read { db in
            try String.fetchAll(db, sql: "SELECT id FROM seen_conflicts UNION SELECT id FROM sync_conflicts")
        }
        try #require(conflicts.isEmpty)
    }

    private func pass(_ client: Client, quiet: Bool = false) async throws {
        let store = client.store
        // Every pass reads the settings bundle to learn the manifest.
        func downloads() -> [Int] {
            store.paths.filter { !LampExactID.same($0, LampSyncFolderLayout.bundlePath) }.map { store.downloads(of: $0) }
        }
        let before = downloads()
        let down = try await client.pass()
        let outcome = try #require(client.lastOutcome)
        try await requireNoConflicts(client)
        try #require(outcome.failures.isEmpty)
        if quiet {
            try #require(outcome.uploaded.isEmpty)
            try #require(down.isEmpty)
            try #require(downloads() == before)
        }
    }

    private func syncBlocksAndPlainText(seeded: Bool, plainFirst: Bool, plainSecond: Int) async throws {
        try await withClients { plain, rich in
            try await plain.library.savePersonalDevotional(writing(modified: plainSecond), preserveLastModified: true)
            if seeded { try await seed(definitions, in: plain) }
            try await rich.library.savePersonalDevotional(writing(definitions, contentJSON: blocks))
            let order = plainFirst ? [plain, rich] : [rich, plain]
            for client in order { try await watchConflicts(client) }
            for client in order { try await pass(client) }
            try await pass(order[0])
            for client in order {
                try await checkRow(client, at: plainSecond, field: definitions)
                try await checkCopy(client, matches: writing(definitions, modified: plainSecond, contentJSON: blocks))
            }
            for _ in 0..<3 {
                for client in order { try await pass(client, quiet: true) }
            }
        }
    }

    @Test(arguments: [false, true], [false, true])
    func blocksAndPlainTextGoQuiet(seeded: Bool, plainFirst: Bool) async throws {
        try await syncBlocksAndPlainText(seeded: seeded, plainFirst: plainFirst, plainSecond: second)
    }

    @Test(arguments: [false, true])
    func newerPlainTextKeepsTheOlderBlocksAndField(plainFirst: Bool) async throws {
        try await syncBlocksAndPlainText(seeded: false, plainFirst: plainFirst, plainSecond: second + 1)
    }

    private func olderExport(_ client: Client) async throws -> URL {
        try await client.library.savePersonalDevotional(writing())
        try await seed(definitions, in: client)
        let file = client.root.appendingPathComponent("My Writing.lamp")
        try await client.library.exportPersonalModule(.writing, format: .lamp, to: file)
        let row = try #require(try await client.library.personalDevotionalCandidates(from: file).first)
        let wrapper = try #require(row.contentJSON)
        try #require(LampExactID.same(LampPortableDevotionalMedia.plainMarkdown(from: wrapper), body))
        try #require(LampExactID.same(row.footnotes, definitions))
        try #require(row.lastModified == writing().lastModified)
        return file
    }

    @Test func handImportOfAnOlderExportAtTheSameSecondKeepsOneSetOfDefinitions() async throws {
        try await withClients { a, b in
            let file = try await olderExport(a)
            try await b.library.savePersonalDevotional(writing(definitions))
            try await checkRow(b, at: second)
            try await watchConflicts(b)
            let comparison = try await b.library.setAsideSyncConflicts(from: file)
            #expect(comparison.setAside.isEmpty)
            #expect(comparison.alreadyMatching.map { LampExactID($0) } == [LampExactID("dawn")])
            let result = try await b.library.importPersonalDevotional(from: file)
            #expect(result.skipped.isEmpty)
            try await requireNoConflicts(b)
            try await checkRow(b, at: second)
            let stored = try #require(try await b.library.personalDevotional(id: "dawn"))
            #expect(LampExactID.same(stored.content, body))
        }
    }

    @Test(arguments: [false, true])
    func handImportedExportAndPlainCopyGoQuiet(aFirst: Bool) async throws {
        try await withClients { a, b in
            let file = try await olderExport(a)
            try await a.library.deletePersonalDevotional(id: "dawn")
            try #require(try await a.library.personalDevotional(id: "dawn") == nil)
            try await b.library.savePersonalDevotional(writing())
            let other = writing().withID("other")
            for client in [a, b] {
                try await client.library.savePersonalDevotional(other)
                try await watchConflicts(client)
            }
            let result = try await a.library.importPersonalDevotional(from: file)
            try #require(result.imported.map { LampExactID($0.id) } == [LampExactID("dawn")])
            try await requireNoConflicts(a)
            try await checkRow(a, at: second)
            for client in aFirst ? [a, b] : [b, a] { try await pass(client) }

            try await b.library.savePersonalDevotional(other.withContent("Revised"))
            try await pass(b)
            try await pass(a)
            for _ in 0..<3 {
                try await pass(a, quiet: true)
                try await pass(b, quiet: true)
            }
            for client in [a, b] {
                try await checkRow(client, at: second)
                let stored = try #require(try await client.library.personalDevotional(id: "dawn"))
                #expect(LampExactID.same(stored.content, body))
                #expect(try await client.library.personalDevotional(id: "other")?.content == "Revised")
            }
        }
    }

    @Test(arguments: [false, true], [false, true])
    func equalCopiesGoQuiet(editable: Bool, aFirst: Bool) async throws {
        for field in [definitions, words] {
            try await withClients { a, b in
                let module = editable ? "study" : LampPersonalModule.writing.id
                let copy = writing(module: module)
                for client in [a, b] {
                    if editable {
                        try await client.library.createEditableModule(
                            kind: .devotional, name: "Study", id: module, renamedAt: 1_000
                        )
                    }
                    try await client.library.savePersonalDevotional(copy)
                    try await client.library.savePersonalDevotional(copy.withID("other"))
                    try await watchConflicts(client)
                }
                try await seed(field, in: a)
                try await checkRow(a, at: second, field: field)
                try await checkRow(b, at: second)
                let before = try #require(try await a.library.writingDeletion(id: "dawn"))
                for client in aFirst ? [a, b] : [b, a] { try await pass(client) }
                if !aFirst { try await checkRow(a, at: second) }

                // When A published first, B's edit is what brings A the
                // version without the field for the first time.
                try await b.library.savePersonalDevotional(copy.withID("other").withContent("Revised"))
                try await pass(b)
                try await pass(a)
                #expect(try await a.library.heldWriting(id: "other")?.content == "Revised")
                try await checkRow(a, at: second)
                #expect(try await a.library.writingDeletion(id: "dawn") == before)
                for _ in 0..<3 {
                    try await pass(a, quiet: true)
                    try await pass(b, quiet: true)
                }
            }
        }
    }

    @Test func laterFileFromAnOlderBuildNeedsNoReply() async throws {
        try await withClients { a, old in
            for client in [a, old] {
                try await client.library.savePersonalDevotional(writing())
                try await watchConflicts(client)
            }
            try await pass(a)
            try await pass(old)
            try await old.library.savePersonalDevotional(writing(title: "Evening"))
            try await seed(words, in: old)
            try await pass(old)
            let path = "Writing/writing.lamp"
            try #require(old.lastOutcome?.uploaded.contains(path) == true)
            let file = old.root.appendingPathComponent("sent.lamp")
            try #require(old.store.body(at: path)).write(to: file)
            let raw = try #require(try await old.library.personalDevotionalCandidates(from: file).first)
            try #require(LampExactID.same(raw.footnotes, words))

            // Observe the incoming write before any end-of-pass cleanup.
            let db = try database(a)
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TABLE arrivals (empty INTEGER);
                    CREATE TRIGGER watch_arrival AFTER UPDATE ON personal_devotionals
                    WHEN NEW.id = 'dawn'
                    BEGIN INSERT INTO arrivals VALUES (NEW.footnotes IS NULL); END;
                    """)
            }
            try await pass(a)
            #expect(a.lastOutcome?.uploaded == [])
            #expect(try await db.read { try Int.fetchAll($0, sql: "SELECT empty FROM arrivals") } == [1])
            #expect(try await a.library.personalDevotional(id: "dawn")?.title == "Evening")
            try await checkRow(a, at: second + 1)
            for _ in 0..<3 { try await pass(a, quiet: true) }
        }
    }
}
