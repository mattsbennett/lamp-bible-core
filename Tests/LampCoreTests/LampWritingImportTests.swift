import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// The writing import: a folder or a file of Markdown, planned against the
/// library, then applied. Fixtures are cut from the shapes of the owner's own
/// writing (bible-studies): files with no front matter, titled by a heading or
/// not at all, with tables, HTML collapsibles and links to sibling files.
struct LampWritingImportTests {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-writing-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    @discardableResult
    private func write(
        _ text: String, to path: String, in root: URL, modified: Date? = nil
    ) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try text.write(to: url, atomically: true, encoding: .utf8)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        return url
    }

    private func collectionLibrary(_ root: URL) async throws -> LampLibrary {
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        for id in ["study", "talks"] {
            try await library.createEditableModule(kind: .devotional, name: id.capitalized, id: id, renamedAt: 1_000)
        }
        return library
    }

    private func entry(_ id: String, in module: String = "study", second: Int = 1000) -> LampDevotional {
        let date = Date(timeIntervalSince1970: Double(second))
        return LampDevotional(id: id, moduleID: module, moduleName: module.capitalized, title: id,
                              content: "Original", created: date, lastModified: date)
    }

    private func revision(_ id: String, path: String? = nil) -> LampWritingImportFile {
        LampWritingImportFile(path: path ?? "\(id).md", markdown: "---\nid: \(id)\ntitle: \(id)\n---\nRevised",
                              modified: Date(timeIntervalSince1970: 2000))
    }

    @Test func aCollectionImportKeepsEachUpdatesOwner() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "talks")
        let workspace = LampWritingImportNoWorkspace()
        let personal = LampPersonalModule.writing.id
        for writing in [entry("mine", in: personal), entry("held")] {
            try await library.savePersonalDevotional(writing, preserveLastModified: true)
        }
        let plan = try await LampWritingImport.plan(
            [revision("new"), revision("mine"), revision("held")], in: store, workspace: workspace
        )
        let result = try await LampWritingImport.apply(
            plan, selecting: Set(plan.items.map(\.id)), to: store, workspace: workspace
        )
        #expect(result.imported.count == 3)
        let rows = try await store.importableWritings()
        for (id, module, name) in [("mine", personal, "My Writing"), ("held", "study", "Study"), ("new", "talks", "Talks")] {
            let row = try #require(rows.first { LampExactID.same($0.id, id) })
            #expect(LampExactID.same(row.moduleID, module))
            #expect(row.moduleName == name)
            #expect(row.content == "Revised")
        }
    }

    @Test func aMissingInstalledModuleIsNotTheImportDestination() async throws {
        // The inventory can list a database that disappears before the
        // import checks which writings own folders there.
        final class MissingDatabase: FileManager, @unchecked Sendable {
            let missing: String
            init(_ url: URL) { missing = url.path }
            override func fileExists(atPath path: String) -> Bool {
                path != missing && super.fileExists(atPath: path)
            }
        }
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let file = root.appendingPathComponent("booklet.lamp")
        let installed = "café"
        try LampPersonalWritingFile.archive([entry("one", in: installed)], moduleID: installed).write(to: file)
        try await library.installReporting(from: file, dating: .keepSourceDate)
        let database = try #require(library.installedDatabaseURL(moduleID: installed))
        let reader = LampLibrary(rootURL: library.rootURL, fileManager: MissingDatabase(database))
        let store = reader.writingImportStore(newWritingsInto: "cafe\u{301}")
        let held = try await library.savePersonalDevotional(entry("held"), preserveLastModified: true)
        for current in [nil, held] {
            do {
                _ = try await store.saveImportedWriting(current ?? entry("new"), expecting: current)
                Issue.record("The missing installed module went unreported")
            } catch LampLibraryError.moduleNotFound(let id) {
                #expect(LampExactID.same(id, installed))
            } catch {
                Issue.record(error)
            }
        }
    }

    @Test func aVanishedDestinationRefusesNewWritings() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "study")
        let workspace = LampWritingImportNoWorkspace()
        let plan = try await LampWritingImport.plan([revision("new")], in: store, workspace: workspace)
        let item = try #require(plan.items.first)
        let planned = try #require(plan.writings[item.id])
        try await library.deleteEditableModule(id: "study")
        await #expect(throws: LampLibraryError.invalidPersonalContent(
            "The collection chosen for new writing is no longer here. Import again and choose another."
        )) {
            _ = try await store.saveImportedWriting(planned, expecting: nil)
        }
        let result = try await LampWritingImport.apply(plan, selecting: [item.id], to: store, workspace: workspace)
        #expect(result.failed.count == 1)
        #expect(try await library.personalDevotionals().isEmpty)
    }

    @Test func aVanishedOwnerRefusesAnUpdateAsStale() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "talks")
        try await library.savePersonalDevotional(entry("held"), preserveLastModified: true)
        let current = try #require(try await store.importableWritings().first)
        try await library.deleteEditableModule(id: "study")
        #expect(try await store.saveImportedWriting(current.withContent("Edit"), expecting: current) == nil)
        #expect(try await library.heldWritingIDs().isEmpty)
    }

    @Test func collectionUndoRestoresDeletesAndKeepsALaterEdit() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "talks")
        let workspace = LampWritingImportNoWorkspace()
        for id in ["update", "edited"] {
            try await library.savePersonalDevotional(entry(id), preserveLastModified: true)
        }
        let plan = try await LampWritingImport.plan(
            [revision("new"), revision("update"), revision("edited")], in: store, workspace: workspace
        )
        let result = try await LampWritingImport.apply(
            plan, selecting: Set(plan.items.map(\.id)), to: store, workspace: workspace
        )
        try #require(result.imported.count == 3)
        try await library.savePersonalDevotional(entry("edited", second: 3000).withContent("Later"), preserveLastModified: true)
        let undo = try await LampWritingImport.undo(result.undo, in: store, workspace: workspace)
        #expect(undo.undone.sorted() == ["new", "update"])
        #expect(undo.kept == ["edited"])
        #expect(try await library.heldWriting(id: "new") == nil)
        #expect(try await library.storedWriting(moduleID: "study", id: "update")?.content == "Original")
        #expect(try await library.storedWriting(moduleID: "study", id: "edited")?.content == "Later")
    }

    @Test func aCollectionImportWritesOnlyTheExactTwin() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "talks")
        let workspace = LampWritingImportNoWorkspace()
        for id in ["é", "e\u{301}"] {
            try await library.savePersonalDevotional(entry(id), preserveLastModified: true)
        }
        let plan = try await LampWritingImport.plan(
            [revision("é", path: "one.md"), revision("e\u{301}", path: "two.md")], in: store, workspace: workspace
        )
        try #require(plan.items.map(\.action) == [.update, .update])
        let chosen = try #require(plan.items.first { LampExactID.same($0.writingID, "e\u{301}") })
        let result = try await LampWritingImport.apply(plan, selecting: [chosen.id], to: store, workspace: workspace)
        #expect(result.imported.count == 1)
        #expect(try await library.heldWriting(id: "é")?.content == "Original")
        #expect(try await library.heldWriting(id: "e\u{301}")?.content == "Revised")
        let undo = try await LampWritingImport.undo(result.undo, in: store, workspace: workspace)
        #expect(undo.undone.count == 1)
        #expect(try await library.heldWriting(id: "e\u{301}")?.content == "Original")

        let again = try await LampWritingImport.plan(
            [revision("é", path: "one.md"), revision("e\u{301}", path: "two.md")], in: store, workspace: workspace
        )
        let both = try await LampWritingImport.apply(
            again, selecting: Set(again.items.map(\.id)), to: store, workspace: workspace
        )
        try #require(both.imported.count == 2)
        let restored = try await LampWritingImport.undo(both.undo, in: store, workspace: workspace)
        let ids = restored.restored.values.compactMap { LampSyncConflictPayload.devotional(from: $0)?.id }
        #expect(Set(ids.map(LampExactID.init)) == [LampExactID("é"), LampExactID("e\u{301}")])
    }

    @Test func collectionMediaIsStoredAndRemovedUnderItsWriting() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "study")
        let source = root.appendingPathComponent("picture.png")
        try onePixelPNG.write(to: source)
        let name = try await store.storeImportedMedia(from: source, writingID: "day")
        let file = library.rootURL.appendingPathComponent("Media/Devotionals/day/\(name)")
        #expect(try Data(contentsOf: file) == onePixelPNG)
        try await store.removeImportedMedia(writingID: "day", filename: name)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: source) == onePixelPNG)
    }

    @Test func aCollectionStoreCanExcludeDecks() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let store = library.writingImportStore(newWritingsInto: "study", supportingDecks: false)
        let file = LampWritingImportFile(
            path: "day.md", markdown: "# Day\n\nLight.", deck: .init(
                path: "day.lampdeck", data: Data(try deckJSON(id: "day", title: "Day").utf8), assetsDirectory: nil
            )
        )
        let plan = try await LampWritingImport.plan([file], in: store, workspace: LampWritingImportNoWorkspace())
        #expect(plan.items.map(\.action) == [.create, .rejected])
        #expect(plan.decks.isEmpty)
        #expect(try await store.importableDecks().isEmpty)
    }

    @Test func heldTitlesAndSaveTimesKeepBothSpellings() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        let entries = [entry("é"), entry("e\u{301}", second: 2000), entry("mine", in: LampPersonalModule.writing.id)]
        for row in entries { try await library.savePersonalDevotional(row, preserveLastModified: true) }
        let titles = try await library.heldWritingTitles()
        #expect(titles.count == entries.count)
        for row in entries {
            #expect(titles.contains { LampExactID.same($0.id, row.id) && LampExactID.same($0.title, row.title) })
            #expect(try await library.heldWritingSavedAt(id: row.id) == row.lastModified)
        }
        #expect(try await library.heldWritingSavedAt(id: "absent") == nil)
    }

    @Test func onlyAStoredWritingReturnsADeletionSecond() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await collectionLibrary(root)
        #expect(try await library.deletePersonalDevotional(id: "absent") == nil)
        #expect(try await library.writingDeletion(id: "absent") == nil)
        let mine = entry("mine", in: LampPersonalModule.writing.id)
        let held = entry("held", second: 2000)
        for row in [mine, held] { try await library.savePersonalDevotional(row, preserveLastModified: true) }
        #expect(try await library.deletePersonalDevotional(id: mine.id) == mine.lastModified)
        #expect(try await library.deleteEditableModuleWriting(moduleID: "study", id: held.id) == held.lastModified)
        #expect(try await library.heldWritingIDs().isEmpty)
    }

    private let exhortation = """
        For this morning’s exhortation, I’d like to take some thoughts from Matthew chapter 24-25.

        (Matthew 24:1-3 ESV)

        Jesus left the temple and was going away.
        """

    private let handout = """
        # The Man of Sin: 2 Thessalonians 2

        ## Class Outline

        Victoria Christadelphian Ecclesia, Adult Sunday School, Feb. 2026

        | Section | Format | Time |
        |---------|--------|------|
        | I. Review | Presentation | ~10 min |
        """

    @Test func aFolderOfPlainMarkdownImportsOnceAndThenReadsUnchanged() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let studies = root.appendingPathComponent("bible-studies")
        try write(exhortation, to: "exhortations/2026JAN18.md", in: studies)
        try write(handout, to: "studies/thessalonians/ManOfSin_Handout.md", in: studies)
        try write("# Package\n\nNot writing.", to: "node_modules/pkg/README.md", in: studies)
        try write("# Hidden\n\nNot writing.", to: ".obsidian/notes.md", in: studies)
        try write("Not Markdown", to: "deck.txt", in: studies)

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let files = try LampWritingImport.files(at: studies)
        #expect(files.map(\.path) == [
            "bible-studies/exhortations/2026JAN18.md",
            "bible-studies/studies/thessalonians/ManOfSin_Handout.md",
        ])

        let plan = try await library.planWritingImport(files)
        #expect(plan.items.map(\.action) == [.create, .create])
        let bare = try #require(plan.items.first)
        #expect(bare.title == "2026JAN18")
        #expect(bare.idDerived)
        #expect(bare.warnings.contains { $0.contains("No title") })
        let titled = plan.items[1]
        #expect(titled.title == "The Man of Sin: 2 Thessalonians 2")
        #expect(titled.normalized.contains { $0.contains("heading the file opens with") })

        let result = try await library.applyWritingImport(
            plan, selecting: Set(plan.items.map(\.id))
        )
        #expect(result.imported.count == 2)
        let saved = try await library.personalDevotionals()
        let man = try #require(saved.first { $0.title == titled.title })
        #expect(man.content.hasPrefix("## Class Outline"))
        #expect(man.content.contains("| Section | Format | Time |"))

        let again = try await library.planWritingImport(LampWritingImport.files(at: studies))
        #expect(again.items.map(\.action) == [.unchanged, .unchanged])
        #expect(try await library.personalDevotionals().count == 2)
    }

    @Test func oneFileAndItsFolderGiveTheSameIDAndTwoTalksDoNot() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try write("# Talk\n\nOne.", to: "howgodspoke/talk.md", in: root)
        try write("# Talk\n\nTwo.", to: "manofsin/talk.md", in: root)

        let alone = try LampWritingImport.files(at: first)
        let inFolder = try LampWritingImport.files(at: root.appendingPathComponent("howgodspoke"))
        #expect(alone.map(\.path) == ["howgodspoke/talk.md"])
        #expect(alone.map(\.path) == inFolder.map(\.path))
        let other = try LampWritingImport.files(at: root.appendingPathComponent("manofsin"))
        #expect(LampWritingImport.derivedID(path: alone[0].path)
            != LampWritingImport.derivedID(path: other[0].path))
        #expect(LampWritingImport.derivedID(path: "HowGodSpoke/Talk.md")
            == LampWritingImport.derivedID(path: "howgodspoke/talk.md"))
        #expect(LampModuleIdentifier.isValid(LampWritingImport.derivedID(path: alone[0].path)))
    }

    @Test func aFileSavedLaterUpdatesButAnEditInLampIsAConflict() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("writing")
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        try write("# Watch\n\nFirst draft.", to: "watch.md", in: folder, modified: earlier)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        #expect(try await library.personalDevotionals().first?.lastModified == earlier)

        // Saved again outside Lamp: newer than Lamp's copy, so an update.
        let later = earlier.addingTimeInterval(3_600)
        try write("# Watch\n\nSecond draft.", to: "watch.md", in: folder, modified: later)
        let second = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(second.items.map(\.action) == [.update])
        #expect(second.items[0].changes == ["text"])
        #expect(second.items[0].importsByDefault)
        try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))
        #expect(try await library.personalDevotionals().first?.content == "Second draft.")

        // Edited in Lamp since: Lamp's copy is newer than the file.
        let local = try #require(try await library.personalDevotionals().first)
        try await library.savePersonalDevotional(LampDevotional(
            id: local.id, moduleID: local.moduleID, moduleName: local.moduleName,
            title: local.title, content: "Edited in Lamp.", created: local.created
        ))
        try write("# Watch\n\nThird draft.", to: "watch.md", in: folder, modified: later.addingTimeInterval(60))
        let third = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(third.items.map(\.action) == [.conflict])
        #expect(!third.items[0].importsByDefault)
        try await library.applyWritingImport(third, selecting: [])
        #expect(try await library.personalDevotionals().first?.content == "Edited in Lamp.")

        // Chosen, it replaces Lamp's copy and is dated after both, so sync
        // carries the choice to the other devices.
        let edited = try #require(try await library.personalDevotionals().first?.lastModified)
        try await library.applyWritingImport(third, selecting: Set(third.items.map(\.id)))
        let replaced = try #require(try await library.personalDevotionals().first)
        #expect(replaced.content == "Third draft.")
        #expect(try #require(replaced.lastModified) > edited)
        try await expectRecordedAsItself(replaced, in: library)
    }

    /// A chosen conflict between two copies saved long ago is dated now, not
    /// a second ahead: ahead, it outranked a deletion made by the clock on
    /// another device in the second after the choice.
    @Test func aChosenConflictBetweenOldCopiesIsDatedNow() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("writing")
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        try write("# Watch\n\nFirst draft.", to: "watch.md", in: folder, modified: earlier)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        let local = try #require(try await library.personalDevotionals().first)
        try await library.savePersonalDevotional(LampDevotional(
            id: local.id, moduleID: local.moduleID, moduleName: local.moduleName,
            title: local.title, content: "Edited in Lamp.", created: local.created,
            lastModified: earlier.addingTimeInterval(120)
        ), preserveLastModified: true)
        try write("# Watch\n\nSecond draft.", to: "watch.md", in: folder, modified: earlier.addingTimeInterval(60))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.action) == [.conflict])

        let before = Int(Date().timeIntervalSince1970)
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let chosen = try #require(try await library.personalDevotionals().first)
        #expect(chosen.content == "Second draft.")
        let after = Int(Date().timeIntervalSince1970)
        let second = Int(try #require(chosen.lastModified).timeIntervalSince1970)
        #expect(second >= before)
        // In the second it was made, not the one after: exactly, unless the
        // clock turned a second meanwhile.
        #expect(before == after ? second == before : second <= after, "dated now, not ahead of the clock")
        try await expectRecordedAsItself(chosen, in: library)
    }

    /// A copy the person chose, saved as an edit made here is: recorded
    /// present at or after the start of the second it is stored as, so the
    /// ledger compares it exactly, and a deletion made after it, even by the
    /// clock alone as an older app makes one, deletes it. Dated a second
    /// ahead with its presence at the clock, it outranked such a deletion.
    private func expectRecordedAsItself(_ writing: LampDevotional, in library: LampLibrary) async throws {
        let second = Int(try #require(writing.lastModified).timeIntervalSince1970)
        var ledger = try await library.personalDeletionLedger()
        let presence = try #require(ledger.entry(.devotional, writing.id)?.presentSince)
        #expect(presence >= Int64(second) * 1_000, "recorded as the second it is stored as")
        ledger.recordDeletion(.devotional, writing.id, at: max(presence, LampPersonalSaveStamp.milliseconds(Date())))
        #expect(ledger.isDeleted(.devotional, writing.id, itemModified: second))
    }

    @Test func aPlanIsRefusedWhereTheLibraryChangedAfterIt() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write("# Note\n\nFrom the file.", to: "w/note.md", in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: file))
        let id = plan.items[0].writingID
        try await library.savePersonalDevotional(LampDevotional(
            id: id, moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Note", content: "Written in Lamp meanwhile."
        ))
        let result = try await library.applyWritingImport(plan, selecting: [plan.items[0].id])
        #expect(result.imported.isEmpty)
        #expect(result.refused.map(\.id) == [plan.items[0].id])
        #expect(try await library.personalDevotionals().first?.content == "Written in Lamp meanwhile.")
    }

    @Test func frontMatterIsHonouredAndTidiedAndSaysWhatItChanged() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write("""
            ---
            id: "exhortation-2026-01-18"
            title: "The Days of Noah"
            author: Matthew Bennett
            date: 2026-01-18
            category: Sermon
            tags: [Matthew, preparedness]
            series:
              name: Parables
              order: 3
            keyScriptures:
              - ref: "Matthew 24:36-44"
              - ref: "Psalm 23"
              - ref: "Hezekiah 4:1"
            created: 2026-01-18T09:00:00Z
            lastModified: 2026-01-19T09:00:00Z
            source: exhortations/2026JAN18.md
            mood: hopeful
            ---
            # The Days of Noah

            As it was in the days of Noah.
            """, to: "bundle/noah.md", in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: file))
        let item = try #require(plan.items.first)
        #expect(item.action == .create)
        #expect(item.writingID == "exhortation-2026-01-18")
        #expect(!item.idDerived)
        #expect(item.normalized.contains { $0.contains("repeated the title") })
        #expect(item.normalized.contains { $0.contains("“Sermon” filed as “exhortation”") })
        #expect(item.warnings.contains { $0.contains("mood") })
        #expect(item.warnings.contains { $0.contains("Hezekiah 4:1") })
        #expect(!item.warnings.contains { $0.contains("source") })

        try await library.applyWritingImport(plan, selecting: [item.id])
        let writing = try #require(try await library.personalDevotionals().first)
        #expect(writing.content == "As it was in the days of Noah.")
        #expect(writing.author == "Matthew Bennett")
        #expect(writing.date == "2026-01-18")
        #expect(writing.category == "exhortation")
        #expect(writing.tags == ["Matthew", "preparedness"])
        #expect(writing.seriesName == "Parables")
        #expect(writing.seriesOrder == 3)
        #expect(writing.keyScriptures.map(\.startReference) == [40_024_036, 19_023_001])
        #expect(writing.keyScriptures.map(\.endReference) == [40_024_044, 19_023_006])
        #expect(writing.created == LampWritingImport.timestamp("2026-01-18T09:00:00Z"))
        #expect(writing.lastModified == LampWritingImport.timestamp("2026-01-19T09:00:00Z"))
    }

    @Test func problemsRejectAFileOrWarnAboutIt() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("bundle")
        try write("---\nid: \"bad/id\"\ntitle: Bad id\n---\nText.", to: "a-bad-id.md", in: folder)
        try write("# Verse\n\nSee [Matthew 99:1](lampbible://verse/40099001).", to: "b-verse.md", in: folder)
        // A note on a passage the Bible lacks, as a verse link is checked.
        // Found by Codex.
        try write("# Note\n\nSee [the note](lampbible://commentary?module=NIC&sv=43099001).", to: "b-note.md", in: folder)
        // A link after a fence, with backticks either side of the fence:
        // still a link to check. Found by Codex.
        // A link in a footnote's continuation, which the reader draws as
        // part of the note and a Markdown parser alone takes for code.
        // Found by Codex.
        try write(
            "# Noted\n\nA claim.[^1]\n\n[^1]: A note.\n\n    [bad](lampbible://verse/40099001)\n",
            to: "b-continued.md", in: folder
        )
        // Two links alike as `String`s and not as bytes, the second giving
        // its module twice in two spellings, which the route refuses: each
        // is read. Found by Codex.
        try write(
            "# Twice\n\n[a](lampbible://book?module=Caf\u{E9}&module=Caf\u{E9}) [b](lampbible://book?module=Caf\u{E9}&module=Cafe\u{301})\n",
            to: "b-twice.md", in: folder
        )
        try write("# Fence\n\nA `tick\n```\ncode\n```\n[bad](lampbible://verse/40099001)` after\n", to: "b-fence.md", in: folder)
        try write("# Picture\n\n![A map](media/map.png)", to: "c-media.md", in: folder)
        try write("---\nid: same\ntitle: One\n---\nOne.", to: "d-one.md", in: folder)
        try write("---\nid: same\ntitle: Two\n---\nTwo.", to: "e-two.md", in: folder)
        try write("# Empty\n\n", to: "f-empty.md", in: folder)
        try write("""
            # Discussion

            See [Matthew 24:36](lampbible://verse/40024036) and [the audit](../audits/2PE.md).

            <details>
            <summary>Lecturer notes</summary>

            A point.[^1] Another.[^missing]
            </details>

            Some words <u>underlined</u> and ~~struck~~, as Lamp stores them, and <em><s>both</s></em>ed.

            ```
            <div>an example, not the writing's own HTML</div>
            ```

            ---

            [^1]: Defined.
            """, to: "g-warnings.md", in: folder)

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let byFile = Dictionary(uniqueKeysWithValues: plan.items.map {
            (($0.path as NSString).lastPathComponent, $0)
        })
        #expect(byFile["a-bad-id.md"]?.action == .rejected)
        #expect(byFile["b-verse.md"]?.errors.first?.contains("not a verse") == true)
        #expect(byFile["b-note.md"]?.errors.first?.contains("not a verse") == true)
        #expect(byFile["b-fence.md"]?.errors.first?.contains("not a verse") == true)
        #expect(byFile["b-continued.md"]?.errors.first?.contains("not a verse") == true)
        #expect(byFile["b-twice.md"]?.errors.first?.contains("is not a link Lamp can open") == true, "\(byFile["b-twice.md"]?.errors ?? [])")
        #expect(byFile["c-media.md"]?.errors.first?.contains("media/map.png") == true)
        #expect(byFile["d-one.md"]?.errors.first?.contains("e-two.md") == true)
        #expect(byFile["e-two.md"]?.action == .rejected)
        #expect(byFile["f-empty.md"]?.errors == ["The writing has no text."])

        let warned = try #require(byFile["g-warnings.md"])
        #expect(warned.action == .create)
        #expect(warned.errors.isEmpty)
        #expect(warned.warnings.contains { $0.contains("../audits/2PE.md") })
        #expect(warned.warnings.contains { $0.contains("<details>, <summary>") && !$0.contains("<div>") })
        // Underline is stored as `<u>`, and the editor's fallback tags are
        // its own, so neither is a warning.
        #expect(!warned.warnings.contains { $0.contains("<u>") || $0.contains("<em>") || $0.contains("<s>") })
        #expect(warned.warnings.contains { $0.contains("[^missing]") && !$0.contains("[^1]") })

        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.imported.map(\.path) == [warned.path])
    }

    @Test func aDeletedWritingComesBackWhenImportedAgainAndSaysSo() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write("# Kept\n\nText.", to: "w/kept.md", in: root,
                             modified: Date(timeIntervalSince1970: 1_600_000_000))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: file))
        try await library.applyWritingImport(plan, selecting: [plan.items[0].id])
        try await library.deletePersonalDevotional(id: plan.items[0].writingID)

        let again = try await library.planWritingImport(LampWritingImport.files(at: file))
        #expect(again.items[0].action == .create)
        #expect(again.items[0].warnings.contains { $0.contains("deleted from Lamp") })
        try await library.applyWritingImport(again, selecting: [again.items[0].id])
        #expect(try await library.personalDevotionals().count == 1)
        #expect(try await library.writingDeletion(id: plan.items[0].writingID)?
            .isDeleted(itemModified: 1_600_000_000) == false)
    }

    @Test func aManifestNamesTheWritingAmongWorkingFiles() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("bundle")
        try write("# Kept\n\nText.", to: "out/kept.md", in: folder)
        try write("# Notes to self\n\nScratch.", to: "STATUS.md", in: folder)
        try write(#"{"formatVersion": 1, "writings": [{"file": "out/kept.md"}]}"#,
                  to: "lamp-import.json", in: folder)
        #expect(try LampWritingImport.files(at: folder).map(\.path) == ["bundle/out/kept.md"])

        try write(#"{"writings": [{"file": "../outside.md"}]}"#, to: "lamp-import.json", in: folder)
        #expect(throws: LampLibraryError.self) { try LampWritingImport.files(at: folder) }
    }

    @Test func lampsOwnMarkdownExportComesBackAsItsWritings() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let entries = ["Morning", "Evening"].map { title in
            LampPersonalMarkdownWriter.devotionalEntry(LampMarkdownDevotionalEntry(
                title: title, author: "M.", tags: ["daily"], content: "\(title) text."
            ))
        }
        let markdown = (["# My Writing"] + entries).joined(separator: "\n\n---\n\n")
        let file = try write(markdown, to: "export/My Writing.md", in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: file))
        #expect(plan.items.map(\.title) == ["Morning", "Evening"])
        #expect(plan.items.map(\.action) == [.create, .create])
        #expect(Set(plan.items.map(\.id)).count == 2)
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(try await library.personalDevotionals().first { $0.title == "Morning" }?.tags == ["daily"])
        let again = try await library.planWritingImport(LampWritingImport.files(at: file))
        #expect(again.items.map(\.action) == [.unchanged, .unchanged])
    }

    @Test func anAgentWithoutPersonalContentGetsTheFilesCheckedButNotCompared() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write("# Watch\n\nText.", to: "w/watch.md", in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: file))
        try await library.applyWritingImport(plan, selecting: [plan.items[0].id])

        let closed = LampAgentLibrary(library: library, policy: LampAgentAccessPolicy(
            isEnabled: true, includesPersonalContent: false
        ))
        let blind = try await closed.planWritingImport(LampWritingImport.files(at: file), workspace: LampWritingImportNoWorkspace())
        #expect(blind.items.map(\.action) == [.create])
        #expect(blind.items[0].warnings.contains { $0.contains("Not compared") })
        let open = LampAgentLibrary(library: library, policy: LampAgentAccessPolicy(
            isEnabled: true, includesPersonalContent: true
        ))
        let report = try await open.planWritingImport(LampWritingImport.files(at: file), workspace: LampWritingImportNoWorkspace()).report
        #expect(report.unchanged == 1)
        #expect(try JSONDecoder().decode(
            LampWritingImportReport.self, from: JSONEncoder().encode(report)
        ) == report)
    }

    @Test func aFileImportedAloneOrFromASubfolderFindsTheWritingItsParentImported() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let studies = root.appendingPathComponent("bible-studies")
        let talk = try write("# Talk\n\nOne.", to: "exhortations/talk.md", in: studies)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let whole = try await library.planWritingImport(LampWritingImport.files(at: studies))
        try await library.applyWritingImport(whole, selecting: Set(whole.items.map(\.id)))

        try write("# Talk\n\nOne, revised.", to: "exhortations/talk.md", in: studies,
                  modified: Date().addingTimeInterval(60))
        // Found by its path, so offered for review rather than ticked: a path
        // alone does not prove it is the same file.
        let alone = try await library.planWritingImport(LampWritingImport.files(at: talk))
        #expect(alone.items.map(\.action) == [.conflict])
        #expect(!alone.items[0].importsByDefault)
        #expect(alone.items[0].writingID == whole.items[0].writingID)
        #expect(alone.items[0].normalized.contains { $0.contains("bible-studies/exhortations/talk.md") })
        let sub = try await library.planWritingImport(
            LampWritingImport.files(at: studies.appendingPathComponent("exhortations"))
        )
        #expect(sub.items[0].writingID == whole.items[0].writingID)

        // The other way round: imported alone first, then with its folder.
        let other = try write("# Other\n\nTwo.", to: "studies/other.md", in: studies)
        let first = try await library.planWritingImport(LampWritingImport.files(at: other))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        let again = try await library.planWritingImport(LampWritingImport.files(at: studies))
        #expect(again.items.first { $0.path.hasSuffix("other.md") }?.writingID == first.items[0].writingID)
        #expect(try await library.personalDevotionals().count == 2)
    }

    @Test func twoDocumentsWithOnePathCannotStandInForEachOther() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport([
            LampWritingImportFile(path: "talks/a.md", markdown: "---\nid: one\ntitle: One\n---\nFirst."),
            LampWritingImportFile(path: "talks/a.md", markdown: "---\nid: two\ntitle: Two\n---\nSecond."),
        ])
        #expect(Set(plan.items.map(\.id)).count == 2)
        #expect(plan.items.map(\.action) == [.create, .rejected])
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(try await library.personalDevotionals().map(\.title) == ["One"])
    }

    @Test func aDocumentThatGivesNoTimeCannotOverwriteAnEditInLamp() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let document = LampWritingImportFile(path: "talks/watch.md", markdown: "# Watch\n\nFirst.")
        let first = try await library.planWritingImport([document])
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        #expect(try await library.personalDevotionals().first?.lastModified != nil)

        let local = try #require(try await library.personalDevotionals().first)
        try await library.savePersonalDevotional(LampDevotional(
            id: local.id, moduleID: local.moduleID, moduleName: local.moduleName,
            title: local.title, content: "Edited in Lamp.", created: local.created
        ))
        let again = try await library.planWritingImport([document])
        #expect(again.items.map(\.action) == [.conflict])
        #expect(!again.items[0].importsByDefault)
    }

    @Test func aChangeInTheSameSecondAsThePlanIsStillCaught() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        try await library.savePersonalDevotional(LampDevotional(
            id: "watch", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Watch", content: "In Lamp.", lastModified: moment
        ), preserveLastModified: true)
        let plan = try await library.planWritingImport([LampWritingImportFile(
            path: "talks/watch.md", markdown: "---\nid: watch\ntitle: Watch\n---\nFrom the file.",
            modified: moment.addingTimeInterval(60)
        )])
        #expect(plan.items.map(\.action) == [.update])
        try await library.savePersonalDevotional(LampDevotional(
            id: "watch", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Watch", content: "Changed again in Lamp.", lastModified: moment
        ), preserveLastModified: true)
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.imported.isEmpty)
        #expect(try await library.personalDevotionals().first?.content == "Changed again in Lamp.")
    }

    @Test func aWritingBroughtBackIsDatedNowSoAnOlderCopyCannotWin() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        let file = try write("# Kept\n\nText.", to: "w/kept.md", in: root, modified: old)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: file))
        try await library.applyWritingImport(plan, selecting: [plan.items[0].id])
        #expect(try await library.personalDevotionals().first?.lastModified == old)
        try await library.deletePersonalDevotional(id: plan.items[0].writingID)

        let before = Date().addingTimeInterval(-1)
        let deletedAt = try #require(try await library.writingDeletion(id: plan.items[0].writingID)?.deletedAt)
        let again = try await library.planWritingImport(LampWritingImport.files(at: file))
        try await library.applyWritingImport(again, selecting: [again.items[0].id])
        let restored = try #require(try await library.personalDevotionals().first)
        let stamp = try #require(restored.lastModified)
        #expect(stamp > before)
        #expect(Int64(stamp.timeIntervalSince1970) > deletedAt / 1_000, "dated after the deletion it undoes")
        #expect(try await library.writingDeletion(id: restored.id)?
            .isDeleted(itemModified: Int(stamp.timeIntervalSince1970)) == false)
        try await expectRecordedAsItself(restored, in: library)
    }

    @Test func aPathMatchIsNeverTakenWhenItCouldBeMoreThanOneWritingOrAnotherFilesOwn() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        // Two earlier imports, each of which a file at a/b/talk.md could be.
        let earlier = try await library.planWritingImport([
            LampWritingImportFile(path: "b/talk.md", markdown: "# Short\n\nOne."),
            LampWritingImportFile(path: "x/a/b/talk.md", markdown: "# Long\n\nTwo."),
        ])
        try await library.applyWritingImport(earlier, selecting: Set(earlier.items.map(\.id)))
        let ambiguous = try await library.planWritingImport([LampWritingImportFile(
            path: "a/b/talk.md", markdown: "# Talk\n\nThree.", ancestry: ["x"]
        )])
        #expect(ambiguous.items.map(\.action) == [.create])
        #expect(ambiguous.items[0].warnings.contains { $0.contains("More than one writing") })

        // A copy of the same path, rejected, does not stop the first finding
        // its writing.
        let twice = try await library.planWritingImport([
            LampWritingImportFile(path: "y/b/talk.md", markdown: "# Short\n\nOne, again."),
            LampWritingImportFile(path: "y/b/talk.md", markdown: "# Short\n\nOne, again."),
        ])
        #expect(twice.items.map(\.action) == [.conflict, .rejected])
        #expect(twice.items[0].writingID == earlier.items[0].writingID)
    }

    @Test func aRowKeyNeverTakesAnotherFilesPath() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport([
            LampWritingImportFile(path: "w/talk.md", markdown: "# One\n\nOne."),
            LampWritingImportFile(path: "w/talk.md", markdown: "# Two\n\nTwo."),
            LampWritingImportFile(path: "w/talk.md#copy2", markdown: "# Three\n\nThree."),
        ])
        #expect(Set(plan.items.map(\.id)).count == 3)
        #expect(plan.items.map(\.action) == [.create, .rejected, .create])
        #expect(plan.items[2].id == "w/talk.md#copy2")
    }

    @Test func aStructuredBodyChangedInTheSameSecondIsStillCaught() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        func save(_ blocks: String) async throws {
            try await library.savePersonalDevotional(LampDevotional(
                id: "watch", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "Watch", content: "In Lamp.", contentJSON: blocks, lastModified: moment
            ), preserveLastModified: true)
        }
        try await save(#"[{"type":"paragraph"}]"#)
        let plan = try await library.planWritingImport([LampWritingImportFile(
            path: "talks/watch.md", markdown: "---\nid: watch\ntitle: Watch\n---\nFrom the file.",
            modified: moment.addingTimeInterval(60)
        )])
        try await save(#"[{"type":"heading"}]"#)
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.imported.isEmpty)
        #expect(try await library.personalDevotionals().first?.content == "In Lamp.")
    }

    @Test func lampsExportDetailsInsideACodeBlockDoNotMakeAnExport() {
        #expect(!LampWritingImport.isLampMarkdownExport("""
            # Talk

            ## Introduction

            How Lamp writes its details:

            ```
            **Author:** A Reader
            ```
            """))
        #expect(!LampWritingImport.isLampMarkdownExport("""
            # Talk

            ## Introduction

            Some prose first.

            More prose.

            **Author:** much later
            """))
        #expect(LampWritingImport.isLampMarkdownExport("""
            # My Writing

            ## Morning Hope

            *Beginning well*

            **Author:** A Reader | **Date:** 2026-08-03
            """))
    }

    private let onePixelPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    @Test func picturesComeInWithTheirWritingAndASecondImportChangesNothing() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Map\n\n![The journeys](images/map%20one.png)\n\nAgain: ![](images/map%20one.png)",
                  to: "map.md", in: folder)
        let image = folder.appendingPathComponent("images/map one.png")
        try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        try onePixelPNG.write(to: image)
        try write("# Lost\n\n![Gone](images/none.png)", to: "lost.md", in: folder)

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.action) == [.rejected, .create])
        #expect(plan.items[0].errors.first?.contains("images/none.png") == true)
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))

        let writing = try #require(try await library.personalDevotionals().first)
        let reference = try #require(writing.mediaReferences.first)
        #expect(writing.mediaReferences.count == 1, "the same picture twice is one file")
        #expect(writing.content.contains("](media/\(reference.id))"))
        #expect(!writing.content.contains("images/"))
        #expect(reference.type == .image)
        #expect(reference.width == 1)
        #expect(reference.height == 1)
        #expect(reference.mimeType == "image/png")
        #expect(reference.alt == "The journeys")
        let stored = try #require(LampPortableDevotionalMedia.folderURL(
            rootURL: library.rootURL, scope: .devotional, ownerID: writing.id
        )).appendingPathComponent(reference.filename)
        #expect(try Data(contentsOf: stored) == onePixelPNG)

        let again = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(again.items.map(\.action) == [.rejected, .unchanged])
    }

    /// As written first, and else as Markdown reads it.
    @Test func aPictureIsFoundByItsAddressAsWritten() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Map\n\n![P](A&amp;B.png) ![Q](A&B.png) ![R](C&amp;D.png)", to: "map.md", in: folder)
        for name in ["A&amp;B.png", "A&B.png", "C&D.png"] {
            try Data(name.utf8).write(to: folder.appendingPathComponent(name))
        }
        let plan = try await LampLibrary(rootURL: root.appendingPathComponent("Library"))
            .planWritingImport(LampWritingImport.files(at: folder))
        let item = try #require(plan.items.first), media = try #require(plan.media[item.id])
        #expect(plan.items.count == 1 && item.errors.isEmpty)
        try #require(media.map(\.url.lastPathComponent) == ["A&amp;B.png", "A&B.png", "C&D.png"])
        #expect(plan.writings[item.id]?.content
            == "![P](media/\(media[0].id)) ![Q](media/\(media[1].id)) ![R](media/\(media[2].id))")
    }

    private func deckJSON(id: String, title: String, asset: String? = nil) throws -> String {
        var blocks: [LampPresentationBlock] = [.init(kind: .title, text: title)]
        if let asset { blocks.append(.init(kind: .image, assetPath: asset, altText: "Cover")) }
        let deck = LampPresentationDeck(id: id, title: title, slides: [
            LampPresentationSlide(layout: asset == nil ? .title : .image, blocks: blocks),
        ])
        return String(decoding: try JSONEncoder().encode(deck), as: UTF8.self)
    }

    @Test func aDeckBesideAWritingComesInAsItsDeckWithItsPictures() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Watch\n\nBe ready.", to: "watch.md", in: folder)
        try write(try deckJSON(id: "talks/deck:watch", title: "Watch", asset: "Assets/cover.png"),
                  to: "watch.lampdeck", in: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try onePixelPNG.write(to: folder.appendingPathComponent("Assets/cover.png"))

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.kind) == [.writing, .deck])
        #expect(plan.items.map(\.action) == [.create, .create])
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))

        let store = LampPresentationDeckStore(rootURL: library.rootURL)
        let deck = try #require(try store.deck(id: "talks/deck:watch"))
        #expect(deck.source == LampPresentationSource(kind: .writing, id: plan.items[0].writingID))
        // Stored under a name of the deck's own, so another deck's
        // cover.png is never overwritten.
        let asset = try #require(deck.slides.flatMap(\.blocks).compactMap(\.assetPath).first)
        #expect(asset.hasPrefix("Assets/") && asset.hasSuffix("-cover.png"))
        #expect(!asset.dropFirst("Assets/".count).contains("/"), "flat in Assets, as sync needs")
        #expect(try Data(contentsOf: store.decksDirectoryURL.appendingPathComponent(asset)) == onePixelPNG)

        let again = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(again.items.map(\.action) == [.unchanged, .unchanged])

        // Changed in Slide Studio since: the file's copy waits to be chosen.
        var edited = deck
        edited.title = "Watch, revised"
        try store.save(edited)
        let third = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(third.items.map(\.action) == [.unchanged, .conflict])
        #expect(!third.items[1].importsByDefault)
    }

    /// Slide Studio saves the deck between the import's last look and its
    /// write.
    @Test func aDeckSavedAsAnImportWritesItStays() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let store = LampPresentationDeckStore(rootURL: root)
        let current = try LampPresentationDeckStore.decode(Data(try deckJSON(id: "watch", title: "Watch").utf8))
        var incoming = current, saved = current
        (incoming.title, saved.title) = ("From a file", "Saved now")
        try store.save(current)
        let home = store.deckFileURL(for: "watch"), old = try store.encoded(current), newest = try store.encoded(saved)
        let system = LampExclusivePlacement.Moves.system
        var moves = system
        moves.swap = { one, other in
            if (try? Data(contentsOf: home)) == old { try? newest.write(to: home, options: .atomic) }
            return system.swap(one, other)
        }
        #expect(try await library.saveImportedDeck(incoming, assets: [:], expecting: current, moves: moves) == false)
        #expect(try Data(contentsOf: home) == newest)
        #expect(try await library.saveImportedDeck(incoming, assets: [:], expecting: saved))
        #expect(try store.deck(id: "watch") == incoming)
    }

    /// A deck that did not come in beside its writing, which did, comes in
    /// on its own when the folder is imported again: the writing is
    /// unchanged and left as it is, and the deck goes in beside it.
    @Test func aDeckThatFailedComesInOnItsOwnBesideItsUnchangedWriting() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Watch\n\nBe ready.", to: "watch.md", in: folder,
                  modified: Date(timeIntervalSince1970: 1_700_000_000))
        try write(try deckJSON(id: "talks/deck:watch", title: "Watch", asset: "Assets/cover.png"),
                  to: "watch.lampdeck", in: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try onePixelPNG.write(to: folder.appendingPathComponent("Assets/cover.png"))

        // The first import brings the writing; its deck fails at the save.
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let failing = DeckFailingStore(library: library)
        let failed = try await LampWritingImport.apply(first, selecting: Set(first.items.map(\.id)), to: failing, workspace: LampWritingImportNoWorkspace())
        #expect(failed.imported.map(\.kind) == [.writing])
        #expect(failed.failed.map(\.item.kind) == [.deck])
        let writing = try #require(try await library.personalDevotionals().first)
        let decks = LampPresentationDeckStore(rootURL: library.rootURL)
        #expect(try decks.deck(id: "talks/deck:watch") == nil)

        let again = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(again.items.map(\.action) == [.unchanged, .create])
        let chosen = Set(again.items.filter(\.importsByDefault).map(\.id))
        #expect(chosen == [again.items[1].id], "only the deck is ticked")
        let retried = try await library.applyWritingImport(again, selecting: chosen)
        #expect(retried.imported.map(\.kind) == [.deck])
        #expect(retried.refused.isEmpty && retried.failed.isEmpty)
        #expect(retried.undo.writings.isEmpty, "the writing is not written again")
        let deck = try #require(try decks.deck(id: "talks/deck:watch"))
        #expect(deck.source == LampPresentationSource(kind: .writing, id: writing.id))
        let asset = try #require(deck.slides.flatMap(\.blocks).compactMap(\.assetPath).first)
        #expect(try Data(contentsOf: decks.decksDirectoryURL.appendingPathComponent(asset)) == onePixelPNG)
        #expect(try await library.personalDevotionals() == [writing])

        let third = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(third.items.map(\.action) == [.unchanged, .unchanged])
    }

    /// The library, but its deck saves fail, as the Mac's did when its store
    /// reached a default that refused every deck.
    private struct DeckFailingStore: LampWritingImportStore {
        let library: LampLibrary
        func importableWritings() async throws -> [LampDevotional] { try await library.importableWritings() }
        func writingDeletion(id: String) async throws -> LampPersonalDeletionLedger.Entry? {
            try await library.writingDeletion(id: id)
        }
        func writingRefusal(id: String) async throws -> String? { try await library.writingRefusal(id: id) }
        func saveImportedWriting(_ writing: LampDevotional, expecting current: LampDevotional?) async throws -> LampDevotional? {
            try await library.saveImportedWriting(writing, expecting: current)
        }
        func recordWritingsPresent(_ ids: [String]) async throws { try await library.recordWritingsPresent(ids) }
        func deleteImportedWriting(id: String, expecting current: LampDevotional) async throws -> Bool {
            try await library.deleteImportedWriting(id: id, expecting: current)
        }
        func storeImportedMedia(from url: URL, writingID: String) async throws -> String {
            try await library.storeImportedMedia(from: url, writingID: writingID)
        }
        func removeImportedMedia(writingID: String, filename: String) async throws {
            try await library.removeImportedMedia(writingID: writingID, filename: filename)
        }
        var supportsDecks: Bool { true }
        func importableDecks() async throws -> [LampPresentationDeck] { try await library.importableDecks() }
        func saveImportedDeck(
            _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
        ) async throws -> Bool {
            throw LampLibraryError.invalidPersonalContent("The deck could not be saved.")
        }
        func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) async throws -> Bool {
            try await library.deleteImportedDeck(id: id, expecting: current)
        }
    }

    @Test func aDeckPicturesVideoComesInBesideItsStill() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Sea\n\nStill.", to: "sea.md", in: folder)
        var deck = LampPresentationDeck(id: "talks/deck:sea", title: "Sea", slides: [
            LampPresentationSlide(layout: .image, blocks: [
                .init(kind: .image, assetPath: "Assets/sea.png", altText: "Sea", video: "Assets/sea.mp4"),
            ]),
        ])
        deck.slides[0].blocks[0].motion = .drift
        try write(String(decoding: try JSONEncoder().encode(deck), as: UTF8.self), to: "sea.lampdeck", in: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try onePixelPNG.write(to: folder.appendingPathComponent("Assets/sea.png"))
        try Data("video bytes".utf8).write(to: folder.appendingPathComponent("Assets/sea.mp4"))

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let store = LampPresentationDeckStore(rootURL: library.rootURL)
        let block = try #require(try store.deck(id: "talks/deck:sea")?.slides.first?.blocks.first)
        let video = try #require(block.video)
        #expect(video.hasPrefix("Assets/") && video.hasSuffix("-sea.mp4"))
        #expect(try Data(contentsOf: store.decksDirectoryURL.appendingPathComponent(video)) == Data("video bytes".utf8))
        #expect(block.assetPath?.hasSuffix("-sea.png") == true)
    }

    @Test func aDecksClipPlaysTheFileCopiedIn() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Sea\n\nWatch.", to: "sea.md", in: folder)
        var deck = LampPresentationDeck(id: "talks/deck:clip", title: "Sea", slides: [
            LampPresentationSlide(layout: .image, blocks: [
                .init(kind: .image, assetPath: "Assets/sea.png", altText: "Sea"),
            ]),
        ])
        deck.slides[0].blocks[0].clip = .init(source: "Assets/interview.mp4")
        try write(String(decoding: try JSONEncoder().encode(deck), as: UTF8.self), to: "sea.lampdeck", in: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try onePixelPNG.write(to: folder.appendingPathComponent("Assets/sea.png"))
        try Data("clip bytes".utf8).write(to: folder.appendingPathComponent("Assets/interview.mp4"))

        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.action) == [.create, .create])
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let store = LampPresentationDeckStore(rootURL: library.rootURL)
        let clip = try #require(try store.deck(id: "talks/deck:clip")?.slides.first?.blocks.first?.clip)
        let source = try #require(clip.assetPath)
        #expect(source.hasPrefix("Assets/") && source.hasSuffix("-interview.mp4"))
        #expect(try Data(contentsOf: store.decksDirectoryURL.appendingPathComponent(source)) == Data("clip bytes".utf8))
    }

    /// Undo leaves a deck edited since the import, and the writing the
    /// import made for it: with the writing gone, sync would take the deck.
    @Test func undoKeepsTheWritingOfADeckEditedSince() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Watch\n\nBe ready.", to: "watch.md", in: folder)
        try write(try deckJSON(id: "talks/deck:watch", title: "Watch deck"), to: "watch.lampdeck", in: folder)
        try write("# Other\n\nAnother.", to: "other.md", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.imported.count == 3)

        let decks = LampPresentationDeckStore(rootURL: library.rootURL)
        var edited = try #require(try decks.deck(id: "talks/deck:watch"))
        edited.title = "Watch deck, revised"
        try decks.save(edited)
        let undone = try await library.undoWritingImport(result.undo)
        #expect(undone.undone == ["Other"])
        #expect(Set(undone.kept) == ["Watch", "Watch deck"])
        #expect(try await library.personalDevotionals().map(\.title) == ["Watch"])
        #expect(try decks.deck(id: "talks/deck:watch")?.title == "Watch deck, revised")
    }

    /// The same, where the deck came in on its own, after its writing: the
    /// undo of the writing's import keeps the writing, which another
    /// import's deck still names.
    @Test func undoKeepsAWritingThatADeckFromALaterImportNames() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Watch\n\nBe ready.", to: "watch.md", in: folder,
                  modified: Date(timeIntervalSince1970: 1_700_000_000))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let writingImport = try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))

        try write(try deckJSON(id: "talks/deck:watch", title: "Watch deck"), to: "watch.lampdeck", in: folder)
        let second = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(second.items.map(\.action) == [.unchanged, .create])
        let deckImport = try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))
        #expect(deckImport.imported.map(\.kind) == [.deck])

        let decks = LampPresentationDeckStore(rootURL: library.rootURL)
        var edited = try #require(try decks.deck(id: "talks/deck:watch"))
        edited.title = "Watch deck, revised"
        try decks.save(edited)

        let deckUndone = try await library.undoWritingImport(deckImport.undo)
        #expect(deckUndone.kept == ["Watch deck"])
        let writingUndone = try await library.undoWritingImport(writingImport.undo)
        #expect(writingUndone.undone.isEmpty)
        #expect(writingUndone.kept == ["Watch"])
        #expect(try await library.personalDevotionals().map(\.title) == ["Watch"])
        #expect(try decks.deck(id: "talks/deck:watch")?.title == "Watch deck, revised")
    }

    @Test func linksBetweenFilesOfOneImportOpenTheirWritings() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("study")
        try write("# One\n\nSee [the second](part/two.md#questions), not [this](../elsewhere.md).\n\n```\n[code](part/two.md)\n```",
                  to: "one.md", in: folder)
        try write("# Two\n\nBack to [one](../one.md).", to: "part/two.md", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let one = try #require(plan.items.first { $0.path == "study/one.md" })
        let two = try #require(plan.items.first { $0.path == "study/part/two.md" })
        #expect(one.warnings.contains { $0.contains("../elsewhere.md") })
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let writings = Dictionary(uniqueKeysWithValues: try await library.personalDevotionals().map { ($0.id, $0) })
        let first = try #require(writings[one.writingID])
        #expect(first.content.contains("[the second](lampbible://writing/\(two.writingID))"))
        #expect(first.content.contains("```\n[code](part/two.md)\n```"), "code is left as written")
        #expect(writings[two.writingID]?.content.contains("lampbible://writing/\(one.writingID)") == true)
        #expect(LampApplicationLink(url: LampApplicationLink.writingURL(id: two.writingID))
            == .writing(id: two.writingID))
    }

    @Test func undoingAnImportPutsBackWhatItChangedAndLeavesWhatChangedSince() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("w")
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        try write("# Kept\n\nFirst.", to: "kept.md", in: folder, modified: earlier)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))

        try write("# Kept\n\nSecond.", to: "kept.md", in: folder, modified: earlier.addingTimeInterval(60))
        try write("# New\n\nBrand new.", to: "new.md", in: folder, modified: earlier.addingTimeInterval(60))
        try write("# Other\n\nAnother.", to: "other.md", in: folder, modified: earlier.addingTimeInterval(60))
        let second = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let result = try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))
        #expect(result.undo.writings.count == 3)

        // Edited after the import: undo leaves it.
        let other = try #require(try await library.personalDevotionals().first { $0.title == "Other" })
        try await library.savePersonalDevotional(LampDevotional(
            id: other.id, moduleID: other.moduleID, moduleName: other.moduleName,
            title: "Other", content: "Edited after.", created: other.created
        ))
        let undone = try await library.undoWritingImport(result.undo)
        #expect(Set(undone.undone) == ["Kept", "New"])
        #expect(undone.kept == ["Other"])
        let left = Dictionary(uniqueKeysWithValues: try await library.personalDevotionals().map { ($0.title, $0) })
        #expect(left["Kept"]?.content == "First.")
        #expect(left["New"] == nil)
        #expect(left["Other"]?.content == "Edited after.")
        #expect(try #require(left["Kept"]?.lastModified) > earlier.addingTimeInterval(60),
                "the undoing is dated after the import, so sync carries it")
        try await expectRecordedAsItself(try #require(left["Kept"]), in: library)
    }

    /// An undo of an import whose file gave a time so late that no stamp
    /// comes after it leaves the writing as the import left it: put back at
    /// the same second, a device holding the import's copy would meet an
    /// equal-time disagreement rather than take the undoing.
    @Test(arguments: ["9000000000000000", "8000000000000106"])
    func undoingAnImportDatedPastAnyStampLeavesIt(lastModified: String) async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("w")
        try write("# Kept\n\nFirst.", to: "kept.md", in: folder, modified: Date(timeIntervalSince1970: 1_700_000_000))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        // The second: a time that large can't hold the next second's.
        try write("---\nlastModified: \(lastModified)\n---\n# Kept\n\nSecond.", to: "kept.md", in: folder)
        let second = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(second.items.map(\.action) == [.update])
        let result = try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))
        #expect(try await library.personalDevotionals().first?.content == "Second.")

        let undone = try await library.undoWritingImport(result.undo)
        #expect(undone.kept == ["Kept"])
        #expect(try await library.personalDevotionals().first?.content == "Second.")
    }

    /// An undo puts back the copy before the import dated after the one the
    /// import left, recorded as itself even where that one is dated ahead
    /// of the clock, as a file saved on a machine whose clock is fast is.
    @Test func undoingAnImportOfACopyDatedAheadRecordsTheUndoingAsItself() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("w")
        try write("# Kept\n\nFirst.", to: "kept.md", in: folder, modified: Date(timeIntervalSince1970: 1_700_000_000))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        let ahead = Date().addingTimeInterval(600)
        try write("# Kept\n\nSecond.", to: "kept.md", in: folder, modified: ahead)
        let second = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(second.items.map(\.action) == [.update])
        let result = try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))

        #expect(try await library.undoWritingImport(result.undo).undone == ["Kept"])
        let kept = try #require(try await library.personalDevotionals().first)
        #expect(kept.content == "First.")
        #expect(Int(try #require(kept.lastModified).timeIntervalSince1970) > Int(ahead.timeIntervalSince1970))
        try await expectRecordedAsItself(kept, in: library)
    }

    /// A store that is not a `LampLibrary`, as the phone's is, and keeps no
    /// decks.
    private actor PhoneStore: LampWritingImportStore {
        var writings: [String: LampDevotional] = [:]
        var present: [String] = []
        func importableWritings() -> [LampDevotional] { Array(writings.values) }
        /// The phone's subscription writings, held but not offered.
        let held: Set<String> = ["subscribed"]
        func writingDeletion(id: String) -> LampPersonalDeletionLedger.Entry? { nil }
        func writingRefusal(id: String) -> String? {
            held.contains(id) ? "This is a subscribed writing, which an import leaves alone." : nil
        }
        func saveImportedWriting(_ writing: LampDevotional, expecting current: LampDevotional?) -> LampDevotional? {
            guard writings[writing.id] == current else { return nil }
            writings[writing.id] = writing
            return writing
        }
        func recordWritingsPresent(_ ids: [String]) { present += ids }
        func deleteImportedWriting(id: String, expecting current: LampDevotional) -> Bool {
            guard writings[id] == current else { return false }
            writings[id] = nil
            return true
        }
        func changeBehindTheImport(_ writing: LampDevotional) { writings[writing.id] = writing }
        func storeImportedMedia(from url: URL, writingID: String) -> String { url.lastPathComponent }
        func removeImportedMedia(writingID: String, filename: String) {}
        nonisolated var supportsDecks: Bool { false }
        func importableDecks() -> [LampPresentationDeck] { [] }
        func saveImportedDeck(
            _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
        ) throws -> Bool {
            throw LampLibraryError.invalidPersonalContent("Decks are imported on the Mac.")
        }
        func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) -> Bool { false }
    }

    @Test func aStoreOtherThanTheLibraryPlansAndAppliesAlikeAndRefusesDecks() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Watch\n\nBe ready.", to: "watch.md", in: folder)
        try write(try deckJSON(id: "deck-watch", title: "Watch"), to: "watch.lampdeck", in: folder)
        let store = PhoneStore()
        let plan = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: store, workspace: LampWritingImportNoWorkspace())
        #expect(plan.items.map(\.action) == [.create, .rejected])
        #expect(plan.items[1].errors == ["Decks are imported on the Mac."])
        // Its slides counted still, for the phone's row.
        #expect(plan.items[1].deck?.slides == 1)
        let result = try await LampWritingImport.apply(plan, selecting: Set(plan.items.map(\.id)), to: store, workspace: LampWritingImportNoWorkspace())
        #expect(result.imported.map(\.kind) == [.writing])
        #expect(await store.present == [plan.items[0].writingID])
        let again = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: store, workspace: LampWritingImportNoWorkspace())
        #expect(again.items[0].action == .unchanged)

        // A writing the store holds but does not offer is refused by id.
        let held = try await LampWritingImport.plan([LampWritingImportFile(
            path: "talks/sub.md", markdown: "---\nid: subscribed\ntitle: Sub\n---\nText."
        )], in: store, workspace: LampWritingImportNoWorkspace())
        #expect(held.items.map(\.action) == [.rejected])
        #expect(held.items[0].errors == ["This is a subscribed writing, which an import leaves alone."])

        // Changed by something else between the plan and the save: refused,
        // not overwritten, though the plan's own check saw nothing.
        try write("# Watch\n\nRevised.", to: "watch.md", in: folder, modified: Date().addingTimeInterval(60))
        let revised = try await LampWritingImport.plan(LampWritingImport.files(at: folder), in: store, workspace: LampWritingImportNoWorkspace())
        #expect(revised.items[0].action == .update)
        let racing = try #require(await store.writings.values.first)
        let racedStore = RacingStore(inner: store, race: racing.withContent("Edited meanwhile."))
        let raced = try await LampWritingImport.apply(
            revised, selecting: [revised.items[0].id], to: racedStore, workspace: LampWritingImportNoWorkspace()
        )
        #expect(raced.imported.isEmpty)
        #expect(raced.refused.map(\.id) == [revised.items[0].id])
        #expect(await store.writings.values.first?.content == "Edited meanwhile.")
    }

    /// A store whose writing changes just after apply has read it, as a sync
    /// on another thread can on the phone.
    private struct RacingStore: LampWritingImportStore {
        let inner: PhoneStore
        let race: LampDevotional
        func importableWritings() async throws -> [LampDevotional] {
            let writings = await inner.importableWritings()
            await inner.changeBehindTheImport(race)
            return writings
        }
        func writingDeletion(id: String) async -> LampPersonalDeletionLedger.Entry? { nil }
        func writingRefusal(id: String) async -> String? { await inner.writingRefusal(id: id) }
        func saveImportedWriting(_ writing: LampDevotional, expecting current: LampDevotional?) async -> LampDevotional? {
            await inner.saveImportedWriting(writing, expecting: current)
        }
        func recordWritingsPresent(_ ids: [String]) async { await inner.recordWritingsPresent(ids) }
        func deleteImportedWriting(id: String, expecting current: LampDevotional) async -> Bool {
            await inner.deleteImportedWriting(id: id, expecting: current)
        }
        func storeImportedMedia(from url: URL, writingID: String) -> String { url.lastPathComponent }
        func removeImportedMedia(writingID: String, filename: String) {}
        var supportsDecks: Bool { inner.supportsDecks }
        func importableDecks() async -> [LampPresentationDeck] { await inner.importableDecks() }
        func saveImportedDeck(
            _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
        ) async throws -> Bool {
            try await inner.saveImportedDeck(deck, assets: assets, expecting: current)
        }
        func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) async -> Bool {
            await inner.deleteImportedDeck(id: id, expecting: current)
        }
    }

    @Test func aTitleAndTagsCompareAsTheLibraryStoresThem() {
        func writing(title: String, tags: [String]) -> LampDevotional {
            LampDevotional(
                id: "w-1", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: title, subtitle: nil, author: nil, date: nil, tags: tags, category: nil,
                seriesName: nil, seriesOrder: nil, keyScriptures: [], summary: nil,
                content: "Text.", created: nil, lastModified: nil, isEditable: true
            )
        }
        let stored = writing(title: "Morning", tags: ["Matthew", "readiness"])
        // A device still on the old store keeps the spacing as typed.
        let typed = writing(title: " Morning \n", tags: [" Matthew", "", "readiness ", "  "])
        #expect(typed.differingAuthoredFields(from: stored).isEmpty)
        #expect(stored.differingAuthoredFields(from: typed).isEmpty)
        // The conflict pane lists the same differences the merge saw.
        #expect(LampSyncConflict.differences(between: stored, and: typed.withContent("Other.")) == [.body])
        #expect(writing(title: "  ", tags: []).differingAuthoredFields(from: writing(title: "Untitled", tags: [])).isEmpty)
        #expect(writing(title: "Evening", tags: ["Matthew", "readiness"]).differingAuthoredFields(from: stored) == ["title"])
        #expect(writing(title: "Morning", tags: ["readiness", "Matthew"]).differingAuthoredFields(from: stored) == ["tags"])
    }

    @Test func aRowOfTheSyncFileReadsBackAsTheWritingItCameFrom() throws {
        let writing = LampDevotional(
            id: "w-1", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Watch", subtitle: "Two lessons", author: "M.", date: "2026-01-18",
            tags: ["Matthew", "readiness"], category: "exhortation",
            seriesName: "Parables", seriesOrder: 3,
            keyScriptures: [LampScriptureLink(text: "Matthew 24:36", startReference: 40_024_036, endReference: nil)],
            summary: "Be ready.", content: "As in the days of Noah.[^1]",
            footnotes: "[^1]: Genesis 6.",
            created: Date(timeIntervalSince1970: 1_700_000_000),
            lastModified: Date(timeIntervalSince1970: 1_700_000_100), isEditable: true
        )
        let read = LampPersonalWritingFile.writing(from: try LampPersonalWritingFile.row(for: writing))
        #expect(read.differingAuthoredFields(from: writing).isEmpty)
        #expect(read.created == writing.created)
        #expect(read.lastModified == writing.lastModified)
    }

    @Test func aPictureKeepsItsIdWhateverFolderIsChosenAndAReplacedOneComesIn() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let talks = root.appendingPathComponent("talks")
        try write("---\nid: map-talk\ntitle: Map\n---\n![The journeys](map.png)", to: "sub/talk.md", in: talks,
                  modified: Date(timeIntervalSince1970: 1_700_000_000))
        try onePixelPNG.write(to: talks.appendingPathComponent("sub/map.png"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let whole = try await library.planWritingImport(LampWritingImport.files(at: talks))
        try await library.applyWritingImport(whole, selecting: Set(whole.items.map(\.id)))
        let alone = try await library.planWritingImport(
            LampWritingImport.files(at: talks.appendingPathComponent("sub/talk.md"))
        )
        #expect(alone.items.map(\.action) == [.unchanged])

        // The same name, other bytes: a new picture, and the text names it.
        var other = onePixelPNG
        other.append(0)
        try other.write(to: talks.appendingPathComponent("sub/map.png"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_100)],
            ofItemAtPath: talks.appendingPathComponent("sub/talk.md").path
        )
        let replaced = try await library.planWritingImport(LampWritingImport.files(at: talks))
        #expect(replaced.items.map(\.action) == [.update])
        try await library.applyWritingImport(replaced, selecting: Set(replaced.items.map(\.id)))
        let writing = try #require(try await library.personalDevotionals().first)
        let named = writing.mediaReferences.first { writing.content.contains("media/\($0.id)") }
        let file = try #require(LampPortableDevotionalMedia.folderURL(
            rootURL: library.rootURL, scope: .devotional, ownerID: writing.id
        )).appendingPathComponent(try #require(named).filename)
        #expect(try Data(contentsOf: file) == other)
    }

    @Test func undoLeavesAWritingChangedInTheSameSecondAndUndoesImportsInTurn() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let document = LampWritingImportFile(path: "w/a.md", markdown: "# A\n\nFirst.")
        let first = try await library.planWritingImport([document])
        let created = try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))

        // Changed, keeping its very time: still a change.
        let stored = try #require(try await library.personalDevotionals().first)
        try await library.savePersonalDevotional(stored.withContent("Edited, same second."), preserveLastModified: true)
        let left = try await library.undoWritingImport(created.undo)
        #expect(left.kept == ["A"])
        #expect(try await library.personalDevotionals().first?.content == "Edited, same second.")

        // Two imports of one writing undo in turn, newest first.
        try await library.savePersonalDevotional(stored, preserveLastModified: true)
        let second = try await library.planWritingImport([LampWritingImportFile(
            path: "w/a.md", markdown: "# A\n\nSecond.", modified: Date().addingTimeInterval(120)
        )])
        let updated = try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))
        let newest = try await library.undoWritingImport(updated.undo)
        #expect(newest.undone == ["A"])
        #expect(try await library.personalDevotionals().first?.content == "First.")
        let older = created.undo.carrying(restored: newest.restored)
        let oldest = try await library.undoWritingImport(older)
        #expect(oldest.undone == ["A"])
        #expect(try await library.personalDevotionals().isEmpty)
    }

    @Test func aBrokenDeckSaysWhereItIsBroken() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Watch\n\nText.", to: "watch.md", in: folder)
        try write(#"{"schemaVersion": 1, "id": "d", "title": "Watch", "aspectRatio": "widescreen", "slides": []}"#,
                  to: "watch.lampdeck", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items[1].errors == ["The deck is not a Lamp deck: it has no theme."])
    }

    @Test func twoDecksWithOneIdAreNotBothImported() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        for name in ["one", "two"] {
            try write("# \(name)\n\nText.", to: "\(name).md", in: folder)
            try write(try deckJSON(id: "same-deck", title: name), to: "\(name).lampdeck", in: folder)
        }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.action) == [.create, .create, .create, .rejected])
        #expect(plan.items[3].errors.last?.contains("same id") == true)
    }

    @Test func aLinkToAWritingLeftOutGoesBackAsWrittenAndOneImportedBeforeIsKept() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("study")
        try write("# One\n\nSee [two](two.md) and `[code](two.md)`.", to: "one.md", in: folder)
        try write("# Two\n\nText.", to: "two.md", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let one = try #require(plan.items.first { $0.path == "study/one.md" })
        let two = try #require(plan.items.first { $0.path == "study/two.md" })
        try await library.applyWritingImport(plan, selecting: [one.id])
        #expect(try await library.personalDevotionals().first?.content
            == "See [two](two.md) and `[code](two.md)`.")

        try await library.applyWritingImport(
            try await library.planWritingImport(LampWritingImport.files(at: folder)), selecting: [two.id]
        )
        let both = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try await library.applyWritingImport(both, selecting: Set(both.items.map(\.id)))
        // Imported alone now, its link still finds the writing imported
        // before, so nothing reads as changed.
        let alone = try await library.planWritingImport(
            LampWritingImport.files(at: folder.appendingPathComponent("one.md"))
        )
        #expect(alone.items.map(\.action) == [.unchanged])
        #expect(try await library.personalDevotionals().first { $0.id == one.writingID }?.content
            == "See [two](lampbible://writing/\(two.writingID)) and `[code](two.md)`.")
    }

    @Test func aLinkGoesBackInTheSpellingItHad() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("study")
        let words = #"See [two](A&amp;B.md), [it](<A&B.md>) and [again](A\&B.md#x "T")."#
        try write("# One\n\n" + words, to: "one.md", in: folder)
        try write("# Two\n\nText.", to: "A&B.md", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let one = try #require(plan.items.first { $0.path == "study/one.md" })
        #expect(plan.writings[one.id]?.content.components(separatedBy: "](lampbible://writing/").count == 3)
        #expect(plan.writings[one.id]?.content.components(separatedBy: "lampbible://writing/").count == 4)
        try await library.applyWritingImport(plan, selecting: [one.id])
        #expect(try await library.personalDevotionals().first?.content == words)
    }

    @Test func aFileThatIsNotTextIsItsOwnRejectedRow() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Good\n\nText.", to: "good.md", in: folder)
        try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: folder.appendingPathComponent("bad.md"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        #expect(plan.items.map(\.path) == ["talks/bad.md", "talks/good.md"])
        #expect(plan.items.map(\.action) == [.rejected, .create])
        #expect(plan.items[0].errors == ["talks/bad.md is not UTF-8 text."])
    }

    @Test func aPictureInInlineCodeIsAnExampleNotAPicture() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport([LampWritingImportFile(
            path: "w/how.md", markdown: "# How\n\nWrite `![a map](missing.png)` for a picture."
        )])
        #expect(plan.items.map(\.action) == [.create])
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let writing = try #require(try await library.personalDevotionals().first)
        #expect(writing.content == "Write `![a map](missing.png)` for a picture.")
        #expect(writing.mediaReferences.isEmpty)
    }

    @Test func oneItemFailingLeavesTheRestImportedAndUndoable() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        // The failing file comes after one that succeeds.
        try write("# Map\n\n![The journeys](map.png)", to: "z-map.md", in: folder)
        try onePixelPNG.write(to: folder.appendingPathComponent("map.png"))
        try write("# Plain\n\nText.", to: "plain.md", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("map.png"))
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.failed.map(\.item.path) == ["talks/z-map.md"])
        #expect(result.imported.map(\.path) == ["talks/plain.md"])
        #expect(result.undo.writings.map(\.title) == ["Plain"])
        #expect(try await library.personalDevotionals().map(\.title) == ["Plain"])
        let undone = try await library.undoWritingImport(result.undo)
        #expect(undone.undone == ["Plain"])
        #expect(try await library.personalDevotionals().isEmpty)
    }

    @Test func aWritingThatFailsIsNoLongerLinkedToAndEachLinkKeepsItsOwnTarget() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("study")
        try write("# One\n\nSee [first](two.md#first), then [second](two.md#second).", to: "one.md", in: folder)
        try write("# Two\n\n![Map](map.png)", to: "two.md", in: folder)
        try onePixelPNG.write(to: folder.appendingPathComponent("map.png"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        // Two's picture goes after the plan, so Two fails to import.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("map.png"))
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.failed.map(\.item.path) == ["study/two.md"])
        let one = try #require(try await library.personalDevotionals().first)
        #expect(one.content == "See [first](two.md#first), then [second](two.md#second).")
        // And undo still knows it as the import left it.
        #expect(try await library.undoWritingImport(result.undo).undone == ["One"])
    }

    @Test func undoingAnImportThatAddedAPicturePutsBackAWritingWithNone() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("w")
        try write("---\nid: a\ntitle: A\n---\nFirst.", to: "a.md", in: folder,
                  modified: Date(timeIntervalSince1970: 1_700_000_000))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let created = try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))

        try write("---\nid: a\ntitle: A\n---\nFirst.\n\n![Map](map.png)", to: "a.md", in: folder,
                  modified: Date(timeIntervalSince1970: 1_700_000_100))
        try onePixelPNG.write(to: folder.appendingPathComponent("map.png"))
        let second = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let updated = try await library.applyWritingImport(second, selecting: Set(second.items.map(\.id)))
        #expect(try await library.personalDevotionals().first?.mediaReferences.count == 1)

        let newest = try await library.undoWritingImport(updated.undo)
        let back = try #require(try await library.personalDevotionals().first)
        #expect(newest.undone == ["A"])
        #expect(back.content == "First.")
        #expect(back.mediaJSON == nil, "no picture left listed with nothing to show")
        let oldest = try await library.undoWritingImport(created.undo.carrying(restored: newest.restored))
        #expect(oldest.undone == ["A"])
        #expect(try await library.personalDevotionals().isEmpty)
    }

    @Test func puttingLinksBackKeepsTheWritersOwnLinksAndTheBlocks() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("study")
        try write("# Two\n\nText.", to: "two.md", in: folder)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let twoID = try #require(try await library.planWritingImport(LampWritingImport.files(at: folder)).items.first?.writingID)
        let text = "See [mine](lampbible://writing/\(twoID)) and [the file](two.md#part)."
        let blocks = String(decoding: try JSONSerialization.data(
            withJSONObject: [["type": "paragraph", "content": text]]
        ), as: UTF8.self)
        try write("---\nid: one\ntitle: One\n---\n" + text, to: "one.md", in: folder,
                  modified: Date(timeIntervalSince1970: 1_700_000_000))
        // One is in Lamp already, with blocks from the phone.
        try await library.savePersonalDevotional(LampDevotional(
            id: "one", moduleID: "personal-devotionals", moduleName: "My Writing", title: "Two old",
            content: text, contentJSON: blocks,
            lastModified: Date(timeIntervalSince1970: 1_600_000_000)
        ), preserveLastModified: true)
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        let one = try #require(plan.items.first { $0.writingID == "one" })
        try await library.applyWritingImport(plan, selecting: [one.id])
        let stored = try #require(try await library.personalDevotional(id: "one"))
        #expect(stored.content == text, "the writer's own link is theirs, and Two's link goes back as written")
        #expect(stored.contentJSON == blocks, "the text is the same, so the blocks stay")
    }

    @Test func aWritersOwnLinkAfterAGeneratedOneIsLeftWhenAnotherWritingFails() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("study")
        try write("# Two\n\n![Map](map.png)", to: "two.md", in: folder)
        try write("# Three\n\nText.", to: "three.md", in: folder)
        try onePixelPNG.write(to: folder.appendingPathComponent("map.png"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let ids = try await library.planWritingImport(LampWritingImport.files(at: folder)).items
        let twoID = try #require(ids.first { $0.path == "study/two.md" }?.writingID)
        let threeID = try #require(ids.first { $0.path == "study/three.md" }?.writingID)
        let text = "[file](three.md) [mine](lampbible://writing/\(threeID)) [other](two.md) [again](lampbible://writing/\(twoID))"
        try write("# One\n\n" + text, to: "one.md", in: folder)
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        // Three is left unticked; Two is chosen but fails, its picture gone.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("map.png"))
        let chosen = Set(plan.items.filter { $0.path != "study/three.md" }.map(\.id))
        let result = try await library.applyWritingImport(plan, selecting: chosen)
        #expect(result.failed.map(\.item.path) == ["study/two.md"])
        let one = try #require(try await library.personalDevotionals().first { $0.title == "One" })
        #expect(one.content == text, "each generated link goes back; the writer's own stay")
    }

    @Test func aPictureChangedAfterThePlanIsRefused() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("talks")
        try write("# Map\n\n![The journeys](map.png)", to: "map.md", in: folder)
        try onePixelPNG.write(to: folder.appendingPathComponent("map.png"))
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport(LampWritingImport.files(at: folder))
        try (onePixelPNG + Data([0])).write(to: folder.appendingPathComponent("map.png"))
        let result = try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        #expect(result.failed.first?.reason.contains("changed after the plan") == true)
        #expect(try await library.personalDevotionals().isEmpty)
    }

    @Test func codeAcrossALineBreakIsStillCode() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport([LampWritingImportFile(
            path: "w/how.md", markdown: "# How\n\nWrite `a picture as\n![a map](missing.png)` in Markdown."
        )])
        #expect(plan.items.map(\.action) == [.create])
        #expect(plan.items[0].errors.isEmpty)
    }

    @Test func aPhoneWritingsOwnMarkdownComesBackUnchangedAndKeepsItsBlocks() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        // As a writing made on the phone reaches the Mac: blocks, with their
        // plain text beside them.
        let blocks = #"[{"type":"heading","level":2,"content":"Grace"},{"type":"paragraph","content":"Text."}]"#
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        try await library.savePersonalDevotional(LampDevotional(
            id: "grace", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Grace", content: "Grace\n\nText.", contentJSON: blocks, lastModified: moment
        ), preserveLastModified: true)
        let export = "---\nid: grace\ntitle: Grace\n---\n## Grace\n\nText."
        let unchanged = try await library.planWritingImport([LampWritingImportFile(
            path: "w/grace.md", markdown: export, modified: moment.addingTimeInterval(60)
        )])
        #expect(unchanged.items.map(\.action) == [.unchanged])

        // Retitled in the file only: an update that keeps the blocks.
        let retitled = try await library.planWritingImport([LampWritingImportFile(
            path: "w/grace.md", markdown: export.replacingOccurrences(of: "title: Grace", with: "title: On Grace"),
            modified: moment.addingTimeInterval(60)
        )])
        #expect(retitled.items.map(\.action) == [.update])
        #expect(retitled.items[0].changes == ["title"])
        try await library.applyWritingImport(retitled, selecting: Set(retitled.items.map(\.id)))
        let stored = try #require(try await library.personalDevotional(id: "grace"))
        #expect(stored.title == "On Grace")
        #expect(stored.contentJSON == blocks)
        #expect(stored.content == "Grace\n\nText.")

        // A file whose text is the plain text — the heading gone — changes
        // the text, and the blocks with their heading go with it.
        let flattened = try await library.planWritingImport([LampWritingImportFile(
            path: "w/grace.md", markdown: "---\nid: grace\ntitle: On Grace\n---\nGrace\n\nText.",
            modified: Date().addingTimeInterval(120)
        )])
        #expect(flattened.items[0].changes == ["text"])
        try await library.applyWritingImport(flattened, selecting: Set(flattened.items.map(\.id)))
        #expect(try await library.personalDevotional(id: "grace")?.contentJSON == nil)
    }

    @Test func theOldMarkdownImportNoLongerAddsCopies() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write(handout, to: "w/handout.md", in: root)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let first = try await library.importPersonalMarkdown(from: file, as: .devotionals)
        let second = try await library.importPersonalMarkdown(from: file, as: .devotionals)
        #expect(first.importedCount == 1)
        #expect(second.importedCount == 0)
        #expect(try await library.personalDevotionals().count == 1)
    }

    /// A file spelling a kind or a series another way than the library does
    /// is told how the library spells it, and keeps its own: both are stored
    /// as written, and nothing about what is imported changes.
    @Test func afileSpellingAkindOrSeriesAnotherWayIsToldTheLibrarysSpelling() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        func file(_ name: String, category: String, series: String) -> LampWritingImportFile {
            LampWritingImportFile(path: "talks/\(name).md", markdown: """
                ---
                title: "\(name)"
                category: "\(category)"
                series:
                  name: "\(series)"
                lastModified: "2026-01-18T11:30:00Z"
                ---

                Text.
                """)
        }
        let first = try await library.planWritingImport([
            file("one", category: "Bible class", series: "Parables"),
            file("two", category: "Bible class", series: "Parables"),
            file("three", category: "Bible Class", series: "parables"),
        ])
        #expect(first.items.allSatisfy { $0.warnings.isEmpty }, "nothing to compare with yet")
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))

        let plan = try await library.planWritingImport([
            file("four", category: "BIBLE  CLASS", series: "PARABLES"),
            file("five", category: "Bible class", series: "Parables"),
        ])
        let four = try #require(plan.items.first { $0.path == "talks/four.md" })
        #expect(four.action == .create)
        #expect(four.warnings == [
            "Your writing in Lamp spells this kind \u{201C}Bible class\u{201D}; this file\u{2019}s \u{201C}BIBLE CLASS\u{201D} is kept as written.",
            "Your writing in Lamp spells this series \u{201C}Parables\u{201D}; this file\u{2019}s \u{201C}PARABLES\u{201D} is kept as written.",
        ])
        #expect(try #require(plan.items.first { $0.path == "talks/five.md" }).warnings.isEmpty)
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        let stored = try #require(await library.personalDevotional(id: four.writingID))
        #expect(stored.category == "BIBLE CLASS")
        #expect(stored.seriesName == "PARABLES")
    }
}
