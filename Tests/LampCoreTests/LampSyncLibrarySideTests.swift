import Foundation
import LampModuleKit
import LampTestSupport
import Testing
@testable import LampCore

/// Installing and removing one file at a time, which is what Design B asks of
/// a library. The tests here are the refusals rather than the happy paths: a
/// pass nobody is watching must not be able to delete a person's writing, and
/// a file it does not understand must be reported rather than skipped.
struct LampSyncLibrarySideTests {
    private func makeLibrary() throws -> (library: LampLibrary, root: URL, workspace: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-pass-library-\(UUID().uuidString)", isDirectory: true)
        let workspace = root.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        return (LampLibrary(rootURL: root), root, workspace)
    }

    private func passLibrary(
        _ library: LampLibrary,
        workspace: URL,
        pendingErasure: LampLibrary.PendingErasure? = nil,
        highlightSetIDsByModule: [LampExactID: String] = [:]
    ) -> LampSyncLibrarySide {
        LampSyncLibrarySide(
            library: library, workspace: workspace, pendingErasure: pendingErasure,
            highlightSetIDsByModule: highlightSetIDsByModule
        ) { _ in Data() }
    }

    @Test func installedWritingPicturesRespectMembersAndEditableOwners() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let side = passLibrary(library, workspace: workspace)
        try await library.createEditableModule(kind: .devotional, name: "Study", id: "study", renamedAt: 1000)
        let collections = try await side.editableCollections(kinds: [.writing]) { _ in nil }
        let folder = root.appendingPathComponent("Media/Devotionals/a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in ["sun.png", "other.png"] { try Data([1]).write(to: folder.appendingPathComponent(file)) }
        let installed = ["study", "held", "writing"].map { LampInstalledModule(id: $0, kind: .devotional, name: $0) }
        let path = "WritingMedia/held/a/sun.png"
        let answers = try await side.installedWritingPictures(
            claimedBy: [path, "WritingMedia/study/a/sun.png", "WritingMedia/writing/a/sun.png", "WritingMedia/gone/a/sun.png"],
            installed: installed, collections: collections
        )
        #expect(answers.map(\.path) == [path])
        let shadowed = try await side.otherNamedPictures(
            under: ["WritingMedia/study/a/sun.png", "WritingMedia/writing/a/sun.png", "WritingMedia/held/B/sun.png"],
            installed: installed, collections: collections, deletedWritingKeys: ["b"]
        )
        #expect(shadowed.isEmpty)
    }

    @Test func onlyPathsErasedSinceTheSnapshotAreHeldBack() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.erasePersonalData(kinds: [.writing])
        let snapshot = try await library.pendingErasure()
        let side = passLibrary(library, workspace: workspace, pendingErasure: snapshot)
        try await library.erasePersonalData(kinds: [.notes])
        let publishing: Set<String> = ["Writing/writing.lamp", "Notes/notes.lamp", "Notes/study.lamp"]
        #expect(try await side.heldBack(from: publishing) == ["Notes/notes.lamp"])
        #expect(try await side.heldBack(from: ["Writing/writing.lamp"]).isEmpty)
    }

    @Test func erasingHighlightsHoldsBackEveryPublishingSet() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = try await library.pendingErasure()
        let side = passLibrary(library, workspace: workspace, pendingErasure: snapshot)
        try await library.erasePersonalData(kinds: [.highlights])
        let sets: Set<String> = ["Highlights/one.lamp", "Highlights/two.lamp"]
        #expect(try await side.heldBack(from: sets.union(["Notes/notes.lamp"])) == sets)
    }

    @Test func noErasureSnapshotHoldsBackNothing() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let side = passLibrary(library, workspace: workspace)
        try await library.erasePersonalData(kinds: [.notes])
        #expect(try await side.heldBack(from: ["Notes/notes.lamp"]).isEmpty)
    }

    /// The one that matters most. These two files each hold *everything* —
    /// one every note, one every writing — so a tombstone naming one is a
    /// mistake somewhere else, not an instruction, and obeying it would
    /// delete everything the person has written. An item's own deletion
    /// travels in the personal ledger instead.
    @Test(arguments: ["Notes/notes.lamp", "Writing/writing.lamp"])
    func syncRefusesToDeleteACollectionThatHoldsEverything(path: String) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        await #expect(throws: LampSyncLibrarySide.PassError.refusedToDeleteACollection(path)) {
            try await passLibrary(library, workspace: workspace).deleteLocally(path)
        }
    }

    /// The plan weighed the version it gathered. One saved since waits for
    /// the next pass to weigh it.
    @Test(arguments: [false, true]) func aDeckSavedSinceItsDeletionWasWeighedStays(saved: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampPresentationDeckStore(rootURL: library.rootURL)
        var deck = LampPresentationDeck(
            id: "talk", title: "Talk", slides: [.init(layout: .title, blocks: [.init(kind: .title, text: "Talk")])]
        )
        let file = try store.save(deck), gathered = try LampSyncContentRevision.digest(forFileAt: file)
        try LampPresentationDeckSync.recordDeletion(of: "talk", in: library.rootURL)
        if saved {
            deck.title = "Edited"
            try store.save(deck)
        }
        func delete() async throws {
            try await passLibrary(library, workspace: workspace).deleteLocally(
                "Workspaces/Presentations/talk.lampdeck", agreedDigest: nil, gatheredDigest: gathered,
                attachment: nil, moduleExportAgreed: false
            )
        }
        if saved {
            await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) { try await delete() }
        } else {
            try await delete()
        }
        #expect(try store.decks().map(\.title) == (saved ? ["Edited"] : []))
    }

    /// A highlight set is *not* one of those: there is one file per set, so
    /// deleting it removes that set and nothing else, which is exactly what
    /// deleting a set on another device means. Refusing it instead left the
    /// Mac re-planning the same deletion on every pass, for ever, because the
    /// record is only forgotten once the delete succeeds.
    @Test func ahighlightSetDeletedElsewhereIsDeletedHere() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let set = try await library.saveHighlightSet(
            LampHighlightSet(name: "Study", translationID: "ESVs")
        )
        #expect(try await library.highlightSets().contains { $0.id == set.id })

        try await passLibrary(
            library, workspace: workspace,
            highlightSetIDsByModule: [LampExactID("esvs-highlights"): set.id]
        ).deleteLocally("Highlights/esvs-highlights.lamp")

        #expect(
            try await library.highlightSets().allSatisfy { $0.id != set.id },
            "the set the tombstone named has to be gone, or the next pass asks again"
        )
    }

    @Test func ahighlightModuleWithNoKnownSetIsNotGuessedAt() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(.init(id: "other", name: "Study", translationID: "ESVs"))
        try await passLibrary(library, workspace: workspace).deleteLocally("Highlights/esvs-highlights.lamp")
        #expect(try await library.highlightSets().map(\.id) == ["other"])
    }

    @Test func aHighlightTombstoneUsesTheExactInitialModuleID() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = "Caf\u{e9}", second = "Cafe\u{301}"
        try await library.saveHighlightSet(.init(id: "a", name: "First", translationID: "KJVs"))
        try await library.saveHighlightSet(.init(id: "b", name: "Second", translationID: "KJVs"))
        let owners = LampSyncHighlightModules.setIDsByModule(
            [LampExactID("a"): first, LampExactID("b"): second], existingSetIDs: ["a", "b"]
        )
        let side = passLibrary(library, workspace: workspace, highlightSetIDsByModule: owners)
        try await side.deleteLocally("Highlights/\(second).lamp")
        #expect(try await library.highlightSets().map(\.id) == ["a"])
    }

    @Test func anInitialHighlightMapCannotChooseBetweenTwinsSharingAModule() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = "Caf\u{e9}", second = "Cafe\u{301}"
        try await library.saveHighlightSet(.init(id: first, name: "First", translationID: "KJVs"))
        try await library.saveHighlightSet(.init(id: second, name: "Second", translationID: "KJVs"))
        let owners = LampSyncHighlightModules.setIDsByModule(
            [LampExactID(first): "study", LampExactID(second): "study"], existingSetIDs: [first, second]
        )
        #expect(LampExactID.same(owners[LampExactID("study")], first))
        let side = passLibrary(library, workspace: workspace, highlightSetIDsByModule: owners)
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) {
            try await side.deleteLocally("Highlights/study.lamp")
        }
        #expect(try await library.highlightSets().count == 2)
    }

    @Test func aHighlightGatherKeepsEachSpellingsExportAndAgreement() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = "Caf\u{e9}", second = "Cafe\u{301}"
        try await library.saveHighlightSet(.init(id: first, name: "First", translationID: "KJVs"))
        try await library.saveHighlightSet(.init(id: second, name: "Second", translationID: "KJVs"))
        let side = passLibrary(library, workspace: workspace)
        let files = try await side.editableCollections(kinds: [.highlights]) { $0 }
        try #require(files.candidates.count == 2)
        for (file, id) in zip(files.candidates, [first, second]) {
            #expect(LampExactID.same(side.gathered.highlightNames.owners[LampExactID(id)], id))
            let exported = try LampWebDAVPersonalArchiveAdapter.highlightSetID(in: Data(contentsOf: file.url))
            #expect(LampExactID.same(exported, id))
            let digest = try LampSyncContentRevision.digest(forFileAt: file.url)
            #expect(try await side.install(file.path, from: file.url) == digest)
        }
    }

    @Test func aGatherNamesTheHighlightSetToDeleteWithoutAnInitialMap() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(.init(id: "study", name: "Study", translationID: "KJVs"))
        let side = passLibrary(library, workspace: workspace)
        let files = try await side.editableCollections(kinds: [.highlights]) { _ in "kjv-highlights" }
        let file = try #require(files.candidates.first)

        try await side.deleteLocally(file.path)
        #expect(try await library.highlightSets().isEmpty)
    }

    @Test func theGatheredHighlightSetWinsOverTheInitialMap() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(.init(id: "a", name: "First", translationID: "KJVs"))
        try await library.saveHighlightSet(.init(id: "b", name: "Second", translationID: "KJVs"))
        let side = passLibrary(library, workspace: workspace, highlightSetIDsByModule: [LampExactID("kjv-highlights"): "a"])
        _ = try await side.editableCollections { $0 == "b" ? "kjv-highlights" : "other" }

        try await side.deleteLocally("Highlights/kjv-highlights.lamp")
        #expect(try await library.highlightSets().map(\.id) == ["a"])
    }

    @Test func aNotesOnlyGatherPreservesHighlightAgreement() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(.init(id: "study", name: "Study", translationID: "KJVs"))
        let side = passLibrary(library, workspace: workspace)
        let files = try await side.editableCollections(kinds: [.highlights]) { _ in "kjv-highlights" }
        let file = try #require(files.candidates.first)
        let digest = try LampSyncContentRevision.digest(forFileAt: file.url)
        _ = try await side.editableCollections(kinds: [.notes]) { _ in nil }

        let answer = try await side.install(file.path, from: file.url)
        #expect(answer == digest)
    }

    @Test(arguments: [
        (LampPersonalDataKind.notes, LampModuleKind.notes, "notes.lamp", "Notes/draft.lamp"),
        (.writing, .devotional, "writing.lamp", "Writing/draft.lamp")
    ])
    func aFailedPersonalExportStillProtectsAnEditedModule(
        kind: LampPersonalDataKind, moduleKind: LampModuleKind, filename: String, path: String
    ) async throws {
        try await checkFailedExport(kinds: [kind], moduleKind: moduleKind, filename: filename, path: path)
    }

    @Test(arguments: [false, true])
    func aFailedNotesExportStillProtectsLaterKinds(highlights: Bool) async throws {
        try await checkFailedExport(
            kinds: highlights ? [.notes, .writing, .highlights] : [.notes, .writing],
            moduleKind: .devotional, filename: "notes.lamp", path: "Writing/draft.lamp"
        )
    }

    @Test func aFailedNotesExportLeavesALaterWritingEditUnagreed() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let side = passLibrary(library, workspace: workspace)
        let initial = try await library.personalRevision(of: .devotional)
        try FileManager.default.createDirectory(
            at: workspace.appendingPathComponent("notes.lamp"), withIntermediateDirectories: true
        )
        await #expect(throws: CocoaError.self) {
            try await side.editableCollections(kinds: [.notes, .writing]) { _ in nil }
        }

        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Evening", content: "Unpublished", isEditable: true
        ))
        let writing = root.appendingPathComponent("writing.lamp")
        try LampPersonalWritingFile.archive([], moduleID: "writing").write(to: writing)
        let digest = try await side.install("Writing/writing.lamp", from: writing)
        #expect(try await library.personalDevotionals().map(\.content) == ["Unpublished"])
        #expect(digest == nil)
        #expect(side.gathered.revision(of: .devotional) == initial)
        #expect(try await side.keptOverInstall("Writing/writing.lamp") == nil)
    }

    private func checkFailedExport(
        kinds: Set<LampPersonalDataKind>, moduleKind: LampModuleKind, filename: String, path: String
    ) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.createEditableModule(kind: moduleKind, name: "Draft", id: "draft")
        let side = passLibrary(library, workspace: workspace)
        // A directory in the collection file's place makes its atomic write fail.
        try FileManager.default.createDirectory(
            at: workspace.appendingPathComponent(filename), withIntermediateDirectories: true
        )
        await #expect(throws: CocoaError.self) {
            try await side.editableCollections(kinds: kinds) { _ in nil }
        }
        if kinds.contains(.highlights) {
            #expect(!side.gathered.agrees(highlightSet: "unread", before: "old", after: "new"))
        }
        try await library.renameEditableModule(id: "draft", name: "Edited")
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) {
            try await side.deleteLocally(path)
        }
        #expect(try await library.editableModule(id: "draft")?.name == "Edited")
    }

    @Test(arguments: [false, true])
    func aFailedHighlightsGatherDisagreesWithAnUnreadSet(retrying: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.saveHighlightSet(.init(id: "a", name: "First", translationID: "KJVs"))
        try await library.saveHighlightSet(.init(id: "b", name: "Second", translationID: "KJVs"))
        let side = passLibrary(library, workspace: workspace, highlightSetIDsByModule: [LampExactID("study"): "a"])
        let source = retrying ? side : passLibrary(library, workspace: root.appendingPathComponent("source"))
        let files = try await source.editableCollections(kinds: [.highlights]) { $0 == "b" ? "study" : "other" }
        let file = try #require(files.candidates.first { $0.path == "Highlights/study.lamp" })

        // The first set fails during export, before the gather reaches the second.
        await #expect(throws: LampSyncFolderLayout.PathError.self) {
            try await side.editableCollections(kinds: [.highlights]) { $0 == "a" ? "bad/name" : "study" }
        }
        #expect(try await side.install(file.path, from: file.url) == nil)
        if retrying {
            try await side.deleteLocally(file.path)
            #expect(try await library.highlightSets().map(\.id) == ["a"])
        }
    }

    @Test func aHighlightsOnlyGatherPreservesTheNotesModuleRevisionForDeletion() async throws {
        try await checkModuleDeletionAfterHighlights(.notes, moduleKind: .notes, folder: "Notes")
    }

    @Test func aHighlightsOnlyGatherPreservesTheWritingModuleRevisionForDeletion() async throws {
        try await checkModuleDeletionAfterHighlights(.writing, moduleKind: .devotional, folder: "Writing")
    }

    private func checkModuleDeletionAfterHighlights(
        _ kind: LampPersonalDataKind, moduleKind: LampModuleKind, folder: String
    ) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.createEditableModule(kind: moduleKind, name: "Study", id: "study")
        try await library.createEditableModule(kind: moduleKind, name: "Draft", id: "draft")
        let side = passLibrary(library, workspace: workspace)
        _ = try await side.editableCollections(kinds: [kind]) { _ in nil }
        // Without a gathered revision even a changed module can be removed.
        try await library.renameEditableModule(id: "draft", name: "Edited")
        _ = try await side.editableCollections(kinds: [.highlights]) { _ in nil }

        try await side.deleteLocally("\(folder)/study.lamp")
        #expect(try await library.editableModule(id: "study") == nil)
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) {
            try await side.deleteLocally("\(folder)/draft.lamp")
        }
        #expect(try await library.editableModule(id: "draft")?.name == "Edited")
    }

    @Test func aNotesOnlyGatherExportsJustNotesAndTheirModules() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        try await library.createEditableModule(kind: .devotional, name: "Daily", id: "daily")
        try await library.saveHighlightSet(.init(id: "study", name: "Study", translationID: "KJVs"))
        let side = passLibrary(library, workspace: workspace)
        let files = try await side.editableCollections(kinds: [.notes]) { _ in
            Issue.record("A notes gather asked for a highlight set's name")
            return "kjv-highlights"
        }

        #expect(files.candidates.map(\.path) == ["Notes/notes.lamp", "Notes/study.lamp"])
        #expect(files.skipped.isEmpty)
        #expect(files.refused.isEmpty)
        #expect(side.gathered.revision(of: "daily", kind: .devotional) == nil)
    }

    @Test func separateGathersMatchOneGatherInEveryOrder() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
        try await library.createEditableModule(kind: .notes, name: "Study", id: "study")
        try await library.createEditableModule(kind: .devotional, name: "Daily", id: "daily")
        try await library.saveHighlightSet(.init(id: "named", name: "Study", translationID: "KJVs"))
        try await library.saveHighlightSet(.init(id: "unnamed", name: "Skipped", translationID: "KJVs"))
        // Highlights/notes.lamp and Notes/notes.lamp must keep distinct bytes in either order.
        func name(_ id: String) -> String? { id == "named" ? "notes" : nil }
        func exports(_ candidates: [LampSyncLocalFiles.Candidate]) throws -> [String] {
            try candidates.map { $0.path + ":" + (try LampSyncContentRevision.digest(forFileAt: $0.url)) }.sorted()
        }
        let whole = passLibrary(library, workspace: workspace)
        let all = try await whole.editableCollections(highlightModuleID: name)
        let expected = try exports(all.candidates)
        #expect(expected.count == 5)
        #expect(Set(all.candidates.map(\.url)).count == 5)
        #expect(all.skipped == ["Skipped"])
        #expect(all.refused.isEmpty)
        let modules = try await library.editableModuleSaveTimes()
        for state in modules {
            #expect(whole.gathered.revision(of: state.module.id, kind: state.module.kind) == state.revision)
        }
        for kind in [LampPersonalItemKind.note, .devotional] {
            let revision = try await library.personalRevision(of: kind)
            #expect(whole.gathered.revision(of: kind) == revision)
        }

        let orders: [[LampPersonalDataKind]] = [
            [.notes, .writing, .highlights], [.notes, .highlights, .writing],
            [.writing, .notes, .highlights], [.writing, .highlights, .notes],
            [.highlights, .notes, .writing], [.highlights, .writing, .notes]
        ]
        for order in orders {
            let side = passLibrary(library, workspace: root.appendingPathComponent("parts"))
            var candidates: [LampSyncLocalFiles.Candidate] = []
            var skipped: [String] = []
            for kind in order {
                let part = try await side.editableCollections(kinds: [kind], highlightModuleID: name)
                candidates += part.candidates
                skipped += part.skipped
                #expect(part.refused.isEmpty)
            }
            #expect(try exports(candidates) == expected)
            #expect(skipped == all.skipped)
            for state in modules {
                let id = state.module.id
                let kind = state.module.kind
                #expect(side.gathered.revision(of: id, kind: kind) == whole.gathered.revision(of: id, kind: kind))
                #expect(side.gathered.revision(of: id, kind: kind == .notes ? .devotional : .notes) == nil)
            }
            #expect(side.gathered.highlightNames.owners[LampExactID("notes")] == "named")
            let changed = LampLibrary.PersonalRevision(database: -1, changes: -1)
            for kind in [LampPersonalItemKind.note, .devotional] {
                #expect(side.gathered.revision(of: kind) == whole.gathered.revision(of: kind))
                #expect(!side.gathered.agrees(kind, before: changed, after: changed, trailing: changed))
            }
            #expect(!side.gathered.agrees(highlightSet: "named", before: nil, after: "new"))
        }
    }

    /// No gather observed this archive. The side must name the module
    /// from the tombstone's path when it defers deletion, before asking
    /// the library to remove anything.
    @Test func atombstonedModulePathNamesTheModuleToRemove() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        do {
            try await passLibrary(library, workspace: workspace)
                .deleteLocally("Dictionaries/wsd_greek.lamp")
            Issue.record("deletion without an observed archive must wait")
        } catch let change as LampSyncBundlePass.ChangedDuringPass {
            #expect(change.localizedDescription.contains("wsd_greek"))
        }
    }

    @Test func aDeckAndItsImageAreInstalledBesideTheOthers() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data(#"{"id":"sunday"}"#.utf8).write(to: incoming)
        let pass = passLibrary(library, workspace: workspace)
        let store = LampPresentationDeckStore(rootURL: root)

        try await pass.install("Workspaces/Presentations/sunday.lampdeck", from: incoming)
        try await pass.install("Workspaces/Presentations/Assets/a1b2.jpg", from: incoming)

        #expect(
            try Data(contentsOf: store.decksDirectoryURL.appendingPathComponent("sunday.lampdeck"))
                == Data(#"{"id":"sunday"}"#.utf8)
        )
        #expect(
            FileManager.default.fileExists(
                atPath: store.assetsDirectoryURL.appendingPathComponent("a1b2.jpg").path
            )
        )
    }

    @Test func installingADeckTwiceReplacesItRatherThanFailing() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = workspace.appendingPathComponent("first")
        let second = workspace.appendingPathComponent("second")
        try Data(#"{"id":"sunday","title":"First"}"#.utf8).write(to: first)
        try Data(#"{"id":"sunday","title":"Second"}"#.utf8).write(to: second)
        let pass = passLibrary(library, workspace: workspace)

        try await pass.install("Workspaces/Presentations/sunday.lampdeck", from: first)
        try await pass.install("Workspaces/Presentations/sunday.lampdeck", from: second)

        let installed = LampPresentationDeckStore(rootURL: root)
            .decksDirectoryURL.appendingPathComponent("sunday.lampdeck")
        #expect(try Data(contentsOf: installed) == Data(#"{"id":"sunday","title":"Second"}"#.utf8))
    }

    /// Its deletion was another server's, so this one's stays. A deletion
    /// made as it comes down is later than what the gather weighed, and the
    /// next pass carries it out.
    @Test(arguments: [false, true])
    func anArrivingDeckOutlivesOnlyADeletionThatIsNotItsServers(notItsServers: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data(#"{"id":"sunday"}"#.utf8).write(to: incoming)
        let saved = Date(timeIntervalSince1970: 1_000), deleted = Date(timeIntervalSince1970: 2_000)
        try FileManager.default.setAttributes([.modificationDate: saved], ofItemAtPath: incoming.path)
        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: root, at: deleted)
        let learned = LampSyncLibrarySide.Learned()
        if notItsServers { learned.note(deckDeletionsNotTheirs: .init(deletedAt: ["sunday": deleted])) }
        let side = LampSyncLibrarySide(library: library, workspace: workspace, learned: learned) { _ in Data() }
        try await side.install("Workspaces/Presentations/sunday.lampdeck", from: incoming)
        let home = LampPresentationDeckStore(rootURL: root).deckFileURL(for: "sunday")
        #expect(try (#require(LampFileModification.date(of: home)) > deleted) == notItsServers)
    }

    @Test func aDeckDeletedElsewhereIsRemovedAndAMissingOneIsNotAnError() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data(#"{"id":"sunday"}"#.utf8).write(to: incoming)
        let pass = passLibrary(library, workspace: workspace)
        try await pass.install("Workspaces/Presentations/sunday.lampdeck", from: incoming)

        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: root)
        try await pass.deleteLocally("Workspaces/Presentations/sunday.lampdeck")
        #expect(
            !FileManager.default.fileExists(
                atPath: LampPresentationDeckStore(rootURL: root)
                    .decksDirectoryURL.appendingPathComponent("sunday.lampdeck").path
            )
        )
        // Already gone is the outcome the deletion wanted.
        try await pass.deleteLocally("Workspaces/Presentations/sunday.lampdeck")
    }

    /// `a/b` and `a_b` are kept in one file, `a_b.lampdeck`.
    @Test func aPathDeletionTakesOnlyADeckTheLedgerNames() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampPresentationDeckStore(rootURL: root)
        var deck = LampPresentationDeck.starter(title: "Easter Talk")
        deck.id = "a/b"
        let file = try store.save(deck)
        let side = passLibrary(library, workspace: workspace), path = "Workspaces/Presentations/a_b.lampdeck"
        for named in [nil, "a_b", "caf\u{E9}"] {
            if let named { try LampPresentationDeckSync.recordDeletion(of: named, in: root) }
            await #expect(throws: LampSyncLibrarySide.PassError.anotherDeckIsHere("Easter Talk")) {
                try await side.deleteLocally(path)
            }
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
        // One ID in two Unicode forms is two decks in one file.
        deck.id = "cafe\u{301}"
        let accented = try store.save(deck)
        await #expect(throws: LampSyncLibrarySide.PassError.anotherDeckIsHere("Easter Talk")) {
            try await side.deleteLocally("Workspaces/Presentations/cafe\u{301}.lampdeck")
        }
        #expect(FileManager.default.fileExists(atPath: accented.path))
    }

    /// Another writer saves its deck in the name as this one goes in.
    @Test func aDeckSavedDuringAnInstallIsKept() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let theirs = Data(#"{"id":"a/b","title":"Easter Talk"}"#.utf8)
        let side = LampSyncLibrarySide(
            library: library, workspace: workspace,
            beforePlacingAPicture: { try? theirs.write(to: $0) }
        ) { _ in Data() }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data(#"{"id":"a_b"}"#.utf8).write(to: incoming)
        await #expect(throws: LampSyncDeckRefusal.self) {
            try await side.install("Workspaces/Presentations/a_b.lampdeck", from: incoming)
        }
        let file = LampPresentationDeckStore(rootURL: root).deckFileURL(for: "a_b")
        #expect(try Data(contentsOf: file) == theirs)
    }

    private func moves(failing rename: @escaping @Sendable (String) -> Bool) -> LampExclusivePlacement.Moves {
        let system = LampExclusivePlacement.Moves.system
        return .init(
            rename: { rename($0) ? EIO : system.rename($0, $1) }, link: system.link,
            plainRename: { rename($0) ? EIO : system.plainRename($0, $1) }
        )
    }

    /// Saved again once the version it replaces is being kept, before the
    /// server's goes in.
    @Test func aDeckSavedWhileItsOldVersionIsKeptStays() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "Workspaces/Presentations/sunday.lampdeck"
        let home = LampPresentationDeckStore(rootURL: root).deckFileURL(for: "sunday")
        let incoming = workspace.appendingPathComponent("incoming")
        try FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"id":"sunday","title":"Mine"}"#.utf8).write(to: home)
        try Data(#"{"id":"sunday","title":"Theirs"}"#.utf8).write(to: incoming)
        let learned = LampSyncLibrarySide.Learned()
        learned.note(gatheredDecks: [LampExactID(path): try LampDatabaseFileRevision(url: home)])
        let newest = Data(#"{"id":"sunday","title":"Saved now"}"#.utf8), system = LampExclusivePlacement.Moves.system
        let side = LampSyncLibrarySide(
            library: library, workspace: workspace, learned: learned,
            exclusiveMoves: .init(rename: { from, to in
                if to.hasSuffix(".kept") { try? newest.write(to: home, options: .atomic) }
                return system.rename(from, to)
            }, link: system.link, plainRename: system.plainRename)
        ) { _ in Data() }
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) { try await side.reconcile([path: incoming]) }
        #expect(try Data(contentsOf: home) == newest)
        #expect(learned.keptDecks.isEmpty)
    }

    /// Saved in the instant between the last look and the move.
    @Test func aDeckSavedAsItIsReplacedStays() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "Workspaces/Presentations/sunday.lampdeck"
        let home = LampPresentationDeckStore(rootURL: root).deckFileURL(for: "sunday")
        let incoming = workspace.appendingPathComponent("incoming")
        try FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"id":"sunday","title":"Agreed"}"#.utf8).write(to: home)
        try Data(#"{"id":"sunday","title":"Theirs"}"#.utf8).write(to: incoming)
        let learned = LampSyncLibrarySide.Learned()
        learned.note(gatheredDecks: [LampExactID(path): try LampDatabaseFileRevision(url: home)])
        let newest = Data(#"{"id":"sunday","title":"Saved now"}"#.utf8)
        let system = LampExclusivePlacement.Moves.system, saves = Counter()
        var moves = system
        moves.swap = { one, other in
            if saves.next() == 0 { try? newest.write(to: home, options: .atomic) }
            return system.swap(one, other)
        }
        let side = LampSyncLibrarySide(
            library: library, workspace: workspace, learned: learned, exclusiveMoves: moves
        ) { _ in Data() }
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) { try await side.install(path, from: incoming) }
        #expect(try Data(contentsOf: home) == newest)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.deletingLastPathComponent().path) == ["sunday.lampdeck"])

        // And one saved again before that went back: neither is lost.
        try Data(#"{"id":"sunday","title":"Agreed"}"#.utf8).write(to: home, options: .atomic)
        learned.note(gatheredDecks: [LampExactID(path): try LampDatabaseFileRevision(url: home)])
        let last = Data(#"{"id":"sunday","title":"Saved last"}"#.utf8), again = Counter()
        moves.swap = { one, other in
            try? (again.next() == 0 ? newest : last).write(to: home, options: .atomic)
            return system.swap(one, other)
        }
        let raced = LampSyncLibrarySide(
            library: library, workspace: workspace, learned: learned, exclusiveMoves: moves
        ) { _ in Data() }
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) { try await raced.install(path, from: incoming) }
        let folder = home.deletingLastPathComponent()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            == ["sunday.lampdeck", "sunday.lampdeck.kept"])
        #expect(try Data(contentsOf: home) == newest)
        #expect(try Data(contentsOf: home.appendingPathExtension("kept")) == last)
    }

    /// The one saved in that instant can't be put back: it's kept, and the
    /// pass says so, or says which hidden file it's in where it can't be.
    @Test(arguments: [true, false])
    func aDeckSavedAsItIsReplacedIsKeptWhereItCannotGoBack(hasRoom: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "Workspaces/Presentations/sunday.lampdeck"
        let home = LampPresentationDeckStore(rootURL: root).deckFileURL(for: "sunday")
        let incoming = workspace.appendingPathComponent("incoming"), theirs = Data(#"{"id":"sunday","title":"Theirs"}"#.utf8)
        try FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"id":"sunday","title":"Agreed"}"#.utf8).write(to: home)
        try theirs.write(to: incoming)
        let learned = LampSyncLibrarySide.Learned()
        let newest = Data(#"{"id":"sunday","title":"Saved now"}"#.utf8)
        let system = LampExclusivePlacement.Moves.system, saves = Counter()
        var moves = system
        moves.swap = { one, other in
            guard saves.next() == 0 else { return EIO }
            try? newest.write(to: home, options: .atomic)
            return system.swap(one, other)
        }
        if !hasRoom { moves.rename = { _, _ in EACCES } }
        let side = LampSyncLibrarySide(
            library: library, workspace: workspace, learned: learned, exclusiveMoves: moves
        ) { _ in Data() }
        guard hasRoom else {
            let error = await #expect(throws: LampPresentationDeckStoreError.self) {
                try await side.install(path, from: incoming)
            }
            let folder = home.deletingLastPathComponent()
            let hidden = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .first { $0.hasPrefix(".") })
            #expect(try Data(contentsOf: folder.appendingPathComponent(hidden)) == newest)
            #expect(error == .otherVersionHidden("Theirs", filename: hidden, folder: folder.path))
            #expect(learned.keptDecks.isEmpty)
            return
        }
        try await side.install(path, from: incoming)
        #expect(try Data(contentsOf: home) == theirs)
        #expect(try Data(contentsOf: home.appendingPathExtension("kept")) == newest)
        #expect(learned.keptDecks.map(\.keptAs) == ["sunday.lampdeck.kept"])
        #expect(learned.keptDecks.map(\.outcome) == [.takesTheirs])
    }

    /// A volume that can't swap two files still takes the server's copy.
    @Test func aDeckIsReplacedWhereFilesCannotBeSwapped() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = LampPresentationDeckStore(rootURL: root).deckFileURL(for: "sunday")
        let incoming = workspace.appendingPathComponent("incoming"), theirs = Data(#"{"id":"sunday","title":"Theirs"}"#.utf8)
        try FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"id":"sunday","title":"Agreed"}"#.utf8).write(to: home)
        try theirs.write(to: incoming)
        let side = LampSyncLibrarySide(library: library, workspace: workspace, exclusiveMoves: moves { _ in false }) { _ in Data() }
        try await side.install("Workspaces/Presentations/sunday.lampdeck", from: incoming)
        #expect(try Data(contentsOf: home) == theirs)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.deletingLastPathComponent().path) == ["sunday.lampdeck"])
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = -1
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    /// The older copy goes only as the newer one takes its place.
    @Test func aDeckThatCannotBeReplacedStaysAsItWas() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        let folder = LampPresentationDeckStore(rootURL: root).decksDirectoryURL
        let older = Data(#"{"id":"sunday","title":"First"}"#.utf8)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try older.write(to: folder.appendingPathComponent("sunday.lampdeck"))
        try Data(#"{"id":"sunday","title":"Second"}"#.utf8).write(to: incoming)
        let side = LampSyncLibrarySide(
            library: library, workspace: workspace, exclusiveMoves: moves { $0.contains("/.installing-") }
        ) { _ in Data() }
        await #expect(throws: POSIXError.self) {
            try await side.install("Workspaces/Presentations/sunday.lampdeck", from: incoming)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["sunday.lampdeck"])
        #expect(try Data(contentsOf: folder.appendingPathComponent("sunday.lampdeck")) == older)
    }

    @Test func aDamagedFileGoesBackWhereTheDeckCannotBePlaced() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        let folder = LampPresentationDeckStore(rootURL: root).decksDirectoryURL
        let torn = Data(#"{"id":"sun"#.utf8), whole = Data(#"{"id":"sunday"}"#.utf8)
        let path = "Workspaces/Presentations/sunday.lampdeck", file = folder.appendingPathComponent("sunday.lampdeck")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try torn.write(to: file)
        try whole.write(to: incoming)
        let staging = "/\(LampSyncLibrarySide.stagingFolderName)/"
        let failing = LampSyncLibrarySide(
            library: library, workspace: workspace, exclusiveMoves: moves { $0.contains(staging) }
        ) { _ in Data() }
        await #expect(throws: POSIXError.self) { try await failing.install(path, from: incoming) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["sunday.lampdeck"])
        #expect(try Data(contentsOf: file) == torn)

        // Another writer's deck, there before the server's, is kept, and so
        // is the damaged file.
        let theirs = Data(#"{"id":"a/b"}"#.utf8), other = folder.appendingPathComponent("a_b.lampdeck")
        try torn.write(to: other)
        try Data(#"{"id":"a_b"}"#.utf8).write(to: incoming)
        let raced = LampSyncLibrarySide(
            library: library, workspace: workspace, beforePlacingAPicture: { try? theirs.write(to: $0) }
        ) { _ in Data() }
        await #expect(throws: LampSyncDeckRefusal.self) {
            try await raced.install("Workspaces/Presentations/a_b.lampdeck", from: incoming)
        }
        #expect(try Data(contentsOf: other) == theirs)
        #expect(try Data(contentsOf: other.appendingPathExtension("damaged")) == torn)
    }

    /// Another writer mends the file between its being read and moved aside.
    @Test func aDeckMendedAsItsFileIsMovedAsideIsPutBack() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        let folder = LampPresentationDeckStore(rootURL: root).decksDirectoryURL
        let mended = Data(#"{"id":"sunday","title":"Mended"}"#.utf8), file = folder.appendingPathComponent("sunday.lampdeck")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"id":"sun"#.utf8).write(to: file)
        try Data(#"{"id":"sunday","title":"Server"}"#.utf8).write(to: incoming)
        let system = LampExclusivePlacement.Moves.system, learned = LampSyncLibrarySide.Learned()
        learned.note(gatheredDecks: [:])
        let side = LampSyncLibrarySide(
            library: library, workspace: workspace, learned: learned, exclusiveMoves: .init(
                rename: { from, to in
                    if to.hasSuffix(".damaged") { try? mended.write(to: file) }
                    return system.rename(from, to)
                },
                link: system.link
            )
        ) { _ in Data() }
        await #expect(throws: LampSyncBundlePass.ChangedDuringPass.self) {
            try await side.install("Workspaces/Presentations/sunday.lampdeck", from: incoming)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["sunday.lampdeck"])
        #expect(try Data(contentsOf: file) == mended)
    }

    @Test(arguments: ["a/b", "sunday"])
    func aDeletedDecksOwnFileStillGoes(id: String) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        var deck = LampPresentationDeck.starter(title: "Easter Talk")
        deck.id = id
        let file = try LampPresentationDeckStore(rootURL: root).save(deck)
        try LampPresentationDeckSync.recordDeletion(of: id, in: root)
        let side = passLibrary(library, workspace: workspace)
        let path = "Workspaces/Presentations/\(file.lastPathComponent)"
        try await side.deleteLocally(path)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // Already gone is the outcome the deletion wanted.
        try await side.deleteLocally(path)
    }

    /// Installed under the root the reader checks second, which is the only
    /// one a sync writes — so what arrives is what the reader finds.
    @Test func aBooksPictureIsInstalledWhereTheReaderLooks() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("a plate".utf8).write(to: incoming)

        try await passLibrary(library, workspace: workspace)
            .install("BookMedia/atonement/plates/one.jpg", from: incoming)

        let installed = root.appendingPathComponent("Media/Books/atonement/plates/one.jpg")
        #expect(try Data(contentsOf: installed) == Data("a plate".utf8))
        #expect(
            LampBookMediaFiles.libraryFolders(libraryRootURL: root, moduleID: "atonement").install
                == root.appendingPathComponent("Media/Books/atonement", isDirectory: true),
            "the install root is the reader's second root"
        )
    }

    private static let plainKinds: [LampBookMediaFiles.Kind] = [.commentary, .dictionary]

    /// A commentary's picture goes to `Media/Commentaries/<module>`, the
    /// folder its reader and its gather both use.
    @Test(arguments: Self.plainKinds)
    func aPictureIsInstalledWhereTheReaderLooks(_ kind: LampBookMediaFiles.Kind) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("a map".utf8).write(to: incoming)

        try await passLibrary(library, workspace: workspace)
            .install("\(kind.mediaDirectory)/esvsb/map-01.png", from: incoming)

        let folders = LampBookMediaFiles.libraryFolders(
            libraryRootURL: root, moduleID: "esvsb", kind: kind, otherModulesOfKind: []
        )
        #expect(try Data(contentsOf: root.appendingPathComponent("Media/\(kind.folder)/esvsb/map-01.png"))
            == Data("a map".utf8))
        #expect(LampBookMediaFiles.url(for: "map-01.png", in: folders) != nil, "the reader finds it")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Media/Books/esvsb").path))
    }

    // MARK: - A commentary's pictures, never over anything

    /// A folder where a picture goes keeps its files: the install is
    /// refused and says where.
    @Test(arguments: Self.plainKinds)
    func aPictureIsNotInstalledOverAFolder(_ kind: LampBookMediaFiles.Kind) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let mine = root.appendingPathComponent("Media/\(kind.folder)/R/map.png/notes.txt")
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mine)
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("a map".utf8).write(to: incoming)

        await #expect(throws: LampSyncLibrarySide.PassError.occupied("\(kind.mediaDirectory)/R/map.png")) {
            try await passLibrary(library, workspace: workspace).install("\(kind.mediaDirectory)/R/map.png", from: incoming)
        }
        #expect(try Data(contentsOf: mine) == Data("mine".utf8))
    }

    /// A picture already where one goes is never replaced: the same bytes
    /// are the install done, and other bytes are left alone and reported,
    /// whether they were there before, are another spelling the volume
    /// takes for this one, or arrived while the download ran.
    @Test(arguments: Self.plainKinds)
    func aPictureAlreadyThereIsNeverReplaced(_ kind: LampBookMediaFiles.Kind) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Media/\(kind.folder)/R", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("theirs".utf8).write(to: incoming)
        let pass = passLibrary(library, workspace: workspace)

        // A different picture there already.
        try Data("mine".utf8).write(to: folder.appendingPathComponent("one.png"))
        await #expect(throws: LampSyncLibrarySide.PassError.anotherPictureIsHere("\(kind.mediaDirectory)/R/one.png")) {
            try await pass.install("\(kind.mediaDirectory)/R/one.png", from: incoming)
        }
        #expect(try Data(contentsOf: folder.appendingPathComponent("one.png")) == Data("mine".utf8))

        // The same one.
        try Data("theirs".utf8).write(to: folder.appendingPathComponent("two.png"))
        try await pass.install("\(kind.mediaDirectory)/R/two.png", from: incoming)
        #expect(try Data(contentsOf: folder.appendingPathComponent("two.png")) == Data("theirs".utf8))

        // Another spelling, which a volume that folds case takes for it.
        try Data("mine".utf8).write(to: folder.appendingPathComponent("Map.png"))
        let folds = FileManager.default.fileExists(atPath: folder.appendingPathComponent("map.png").path)
        if folds {
            await #expect(throws: LampSyncLibrarySide.PassError.anotherPictureIsHere("\(kind.mediaDirectory)/R/map.png")) {
                try await pass.install("\(kind.mediaDirectory)/R/map.png", from: incoming)
            }
        } else {
            try await pass.install("\(kind.mediaDirectory)/R/map.png", from: incoming)
        }
        #expect(try Data(contentsOf: folder.appendingPathComponent("Map.png")) == Data("mine".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasPrefix(".") },
                "nothing hidden is left behind")
    }

    /// One put there while the download ran survives it.
    @Test(arguments: Self.plainKinds)
    func aPictureArrivingMidInstallSurvivesIt(_ kind: LampBookMediaFiles.Kind) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("theirs".utf8).write(to: incoming)
        let pass = LampSyncLibrarySide(
            library: library, workspace: workspace,
            beforePlacingAPicture: { destination in
                try? Data("mine".utf8).write(to: destination)
            }
        ) { _ in Data() }

        await #expect(throws: LampSyncLibrarySide.PassError.anotherPictureIsHere("\(kind.mediaDirectory)/R/one.png")) {
            try await pass.install("\(kind.mediaDirectory)/R/one.png", from: incoming)
        }
        let folder = root.appendingPathComponent("Media/\(kind.folder)/R", isDirectory: true)
        #expect(try Data(contentsOf: folder.appendingPathComponent("one.png")) == Data("mine".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["one.png"])
    }

    /// A study Bible's pictures install without asking the library anything:
    /// the placement the gather built answers for every one. The library
    /// makes its `Databases` folder the first time it lists its modules, so
    /// a library never asked has none.
    @Test(arguments: Self.plainKinds)
    func manyPicturesInstallWithoutListingTheModules(_ kind: LampBookMediaFiles.Kind) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("a plate".utf8).write(to: incoming)
        let databases = root.appendingPathComponent("Databases", isDirectory: true)
        try #require(!FileManager.default.fileExists(atPath: databases.path))
        let paths = (1...314).map { "\(kind.mediaDirectory)/esvsb/plate-\($0).png" }
        let placement = LampSyncLibrarySide.Placement()
        placement.set(LampPlainMediaPlacement(libraryRoot: root, kind: kind, modulesHere: ["esvsb"], remotePaths: paths))
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, placement: placement) { _ in Data() }

        for path in paths { try await pass.install(path, from: incoming) }

        #expect(try FileManager.default.contentsOfDirectory(
            atPath: root.appendingPathComponent("Media/\(kind.folder)/esvsb").path
        ).count == 314)
        #expect(!FileManager.default.fileExists(atPath: databases.path), "the library listed its modules")
    }

    /// A commentary the pass installs counts at once, however the pass found
    /// it: `r`, taken from the server's listing in the same pass as `R`'s
    /// picture, keeps that picture out of the folder both name here.
    @Test(arguments: Self.plainKinds)
    func aModuleThePassInstallsCountsBeforeAPictureIsPlaced(_ kind: LampBookMediaFiles.Kind) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let placement = LampSyncLibrarySide.Placement()
        placement.set(LampPlainMediaPlacement(
            libraryRoot: root, kind: kind, modulesHere: ["R"], remotePaths: ["\(kind.mediaDirectory)/R/one.png"]
        ))
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, placement: placement) { _ in Data() }
        // Not `incoming`: the pass keeps the modules it takes in `Incoming`,
        // which a volume that folds case takes for the same name.
        let incoming = workspace.appendingPathComponent("downloaded-picture")
        try Data("R's map".utf8).write(to: incoming)

        try await pass.install(
            "\(kind.folder)/r.lamp", from: kind == .dictionary
                ? try DictionaryMediaFixture.lamp(id: "r", in: workspace)
                : try CommentaryFixture.lamp(id: "r", pictures: ["one.png"], in: workspace)
        )
        await #expect(throws: LampSyncLibrarySide.PassError.unsupported("\(kind.mediaDirectory)/R/one.png")) {
            try await pass.install("\(kind.mediaDirectory)/R/one.png", from: incoming)
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Media/\(kind.folder)/R/one.png").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Media/\(kind.folder)/r/one.png").path))
    }

    /// On a volume without an exclusive rename, as SMB's is, a picture is
    /// put in place by a second name (`link`), and without links by a file
    /// made new (`O_EXCL`): it installs where nothing is, and never over a
    /// picture there already.
    @Test(arguments: [false, true])
    func aPictureInstallsWithoutAnExclusiveRename(withoutLinks: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let noLink: @Sendable (String, String) -> Int32 = { _, _ in ENOTSUP }
        let link = withoutLinks ? noLink : LampSyncLibrarySide.ExclusiveMoves.system.link
        let unsupported = LampSyncLibrarySide.ExclusiveMoves(rename: { _, _ in ENOTSUP }, link: link)
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, exclusiveMoves: unsupported) { _ in Data() }
        let picture = workspace.appendingPathComponent("downloaded-picture")
        try Data("theirs".utf8).write(to: picture)
        let folder = root.appendingPathComponent("Media/Commentaries/R", isDirectory: true)

        try await pass.install("CommentaryMedia/R/one.png", from: picture)
        #expect(try Data(contentsOf: folder.appendingPathComponent("one.png")) == Data("theirs".utf8))

        try Data("mine".utf8).write(to: folder.appendingPathComponent("two.png"))
        await #expect(throws: LampSyncLibrarySide.PassError.anotherPictureIsHere("CommentaryMedia/R/two.png")) {
            try await pass.install("CommentaryMedia/R/two.png", from: picture)
        }
        #expect(try Data(contentsOf: folder.appendingPathComponent("two.png")) == Data("mine".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["one.png", "two.png"])
    }

    /// With neither an exclusive rename nor links, the staged picture is
    /// renamed in once the place is seen empty; a rename that fails leaves
    /// nothing at the final path, never part of a picture.
    @Test func aPictureThatCannotGoInLeavesNothingAtItsPlace() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let moves = LampSyncLibrarySide.ExclusiveMoves(
            rename: { _, _ in ENOTSUP }, link: { _, _ in ENOTSUP }, plainRename: { _, _ in EIO }
        )
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, exclusiveMoves: moves) { _ in Data() }
        let picture = workspace.appendingPathComponent("downloaded-picture")
        try Data("theirs".utf8).write(to: picture)

        await #expect(throws: POSIXError.self) {
            try await pass.install("CommentaryMedia/R/one.png", from: picture)
        }
        let folder = root.appendingPathComponent("Media/Commentaries/R", isDirectory: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let staging = root.appendingPathComponent(LampSyncLibrarySide.stagingFolderName, isDirectory: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty, "the staged copy goes")
    }

    /// A picture that keeps failing to go in is no work of this Mac's to
    /// publish: sync's staging is not where `LampSyncLocalWork` looks, and
    /// staged beside its place, on another volume, the folder's date is put
    /// back. Otherwise every failure would start another pass.
    @Test(arguments: [false, true])
    func aPictureThatKeepsFailingToGoInIsNoLocalWork(stagedBeside: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        // A library that has been opened, as a real one has: its first
        // read makes its folders, which is not a picture's doing.
        _ = try await library.installedModules()
        let folder = root.appendingPathComponent("Media/Commentaries/R", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        for url in [folder, folder.deletingLastPathComponent()] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
        let staging = LampSyncLibrarySide.stagingFolderName
        let moves = LampSyncLibrarySide.ExclusiveMoves(
            rename: { from, _ in stagedBeside && from.contains("/\(staging)/") ? EXDEV : EIO },
            link: { _, _ in EIO }
        )
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, exclusiveMoves: moves) { _ in Data() }
        let picture = workspace.appendingPathComponent("downloaded-picture")
        try Data("theirs".utf8).write(to: picture)
        let before = LampSyncLocalWork.marks(inLibraryAt: root)

        for _ in 0..<3 {
            await #expect(throws: POSIXError.self) {
                try await pass.install("CommentaryMedia/R/one.png", from: picture)
            }
        }

        #expect(LampSyncLocalWork.marks(inLibraryAt: root) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    /// A folder swapped mid-pass for another spelling, `R` for a leftover
    /// `r`, is not written into: the folder's spelling is asked again once
    /// `Media/Commentaries` has moved.
    @Test func aFolderSwappedMidPassForAnotherSpellingIsNotWrittenInto() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let commentaries = root.appendingPathComponent("Media/Commentaries", isDirectory: true)
        try FileManager.default.createDirectory(at: commentaries.appendingPathComponent("R"), withIntermediateDirectories: true)
        // Dated apart by hand, so the swap moves the folder's date whatever
        // the volume's clock resolves.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: commentaries.path
        )
        let placement = LampSyncLibrarySide.Placement()
        placement.set(LampCommentaryMediaPlacement(
            libraryRoot: root, commentariesHere: ["R"], remotePaths: ["CommentaryMedia/R/one.png", "CommentaryMedia/R/two.png"]
        ))
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, placement: placement) { _ in Data() }
        let picture = workspace.appendingPathComponent("downloaded-picture")
        try Data("R's".utf8).write(to: picture)
        try await pass.install("CommentaryMedia/R/one.png", from: picture)

        try FileManager.default.removeItem(at: commentaries.appendingPathComponent("R"))
        let leftover = commentaries.appendingPathComponent("r", isDirectory: true)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data("r's".utf8).write(to: leftover.appendingPathComponent("old.png"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: commentaries.path
        )

        await #expect(throws: LampSyncLibrarySide.PassError.unsupported("CommentaryMedia/R/two.png")) {
            try await pass.install("CommentaryMedia/R/two.png", from: picture)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: leftover.path) == ["old.png"])
    }

    /// A removed commentary's folder is not another's of its spelling: a
    /// picture for `Study` is not put over `study`'s.
    @Test func aPictureIsNotInstalledInARemovedCommentarysFolder() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let left = root.appendingPathComponent("Media/Commentaries/study/map.png")
        try FileManager.default.createDirectory(at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("study's".utf8).write(to: left)
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("Study's".utf8).write(to: incoming)

        await #expect(throws: LampSyncLibrarySide.PassError.unsupported("CommentaryMedia/Study/map.png")) {
            try await passLibrary(library, workspace: workspace).install("CommentaryMedia/Study/map.png", from: incoming)
        }
        #expect(try Data(contentsOf: left) == Data("study's".utf8))
    }

    /// A path outside the layout, and one whose kind this does not place, are
    /// both reported. A pass that silently skipped them would publish or hold
    /// a library quietly missing a file.
    @Test(arguments: [
        "Workspaces/Presentations/deleted-decks.json",
        "lamp-bible.lampsync",
        // The copy the old sync left under notes' former ID. Installed, it
        // would arrive as a second notes module holding old notes.
        "Notes/bible-notes.lamp",
    ])
    func aFileThisDoesNotPlaceIsReported(path: String) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("x".utf8).write(to: incoming)

        await #expect(throws: LampSyncLibrarySide.PassError.unsupported(path)) {
            try await passLibrary(library, workspace: workspace).install(path, from: incoming)
        }
    }

    /// One of the reader's own attachments, arriving on its own.
    ///
    /// These were refused, on the grounds that the collection that holds
    /// them fetches its own — but that step runs only when the collection
    /// file arrives. A picture that failed to come down once, with nothing
    /// written since, was planned every pass and refused every pass: the
    /// only way out was an edit on the *other* device, which republishes the
    /// collection and sets the fetch going again. Editing it on this Mac was
    /// no help at all — this Mac has no copy to publish.
    @Test(arguments: [
        ("NoteMedia/notes/43011035/tomb.png", "Media/Notes/43011035/tomb.png"),
        ("NoteMedia/notes/43011035/\u{301}map.png", "Media/Notes/43011035/\u{301}map.png"),
        ("WritingMedia/writing/writing-1/photo.jpg",
         "Media/Devotionals/writing-1/photo.jpg"),
    ])
    func anAttachmentArrivingOnItsOwnIsPutAway(
        remote: String, local: String
    ) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("the picture".utf8).write(to: incoming)

        try await passLibrary(library, workspace: workspace).install(remote, from: incoming)

        #expect(
            try Data(contentsOf: root.appendingPathComponent(local)) == Data("the picture".utf8),
            "put away where the resolver looks"
        )
    }

    @Test func aLegacyModulePictureCannotReplaceMyNotesPicture() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let side = passLibrary(library, workspace: workspace)
        let incoming = workspace.appendingPathComponent("incoming")
        let picture = root.appendingPathComponent("Media/Notes/43011035/map.png")
        try Data([1]).write(to: incoming)
        try await side.install("NoteMedia/notes/43011035/map.png", from: incoming)
        #expect(try Data(contentsOf: picture) == Data([1]))

        try Data([2]).write(to: incoming)
        try await side.install("NoteMedia/study/43011035/map.png", from: incoming)
        #expect(try Data(contentsOf: picture) == Data([1]))
        try await side.install("NoteMedia/Notes/43011035/other.png", from: incoming)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Media/Notes/43011035/other.png").path))
    }

    @Test func aPictureNeverGoesOverOneTheModuleHolds() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let module = try await library.createEditableModule(kind: .notes, name: "Study")
        let incoming = workspace.appendingPathComponent("incoming")
        try Data([2]).write(to: incoming)
        let folder = root.appendingPathComponent("Media/Notes/module-\(module.id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = folder.appendingPathComponent("map.png")
        try Data([1]).write(to: picture)
        let side = passLibrary(library, workspace: workspace)
        let path = "NoteMedia/\(module.id)/map.png"
        await #expect(throws: LampSyncLibrarySide.PassError.anotherPictureIsHere(path)) {
            try await side.install(path, from: incoming)
        }
        try Data([1]).write(to: incoming)
        try await side.install(path, from: incoming)
        let twin = module.id.uppercased()
        await #expect(throws: LampLibraryError.reservedModuleIdentifier(twin)) {
            try await side.install("NoteMedia/\(twin)/map.png", from: incoming)
        }
        #expect(try Data(contentsOf: picture) == Data([1]))
    }

    /// A notes module's picture is keyed by the module rather than a verse,
    /// so it goes somewhere a verse can never be named — and never through
    /// the path above.
    @Test func aModulesPictureIsKeptApartFromAVersesS() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("a module's picture".utf8).write(to: incoming)

        try await passLibrary(library, workspace: workspace)
            .install("NoteMedia/43011035/tomb.png", from: incoming)

        #expect(try Data(
            contentsOf: root.appendingPathComponent("Media/Notes/module-43011035/tomb.png")
        ) == Data("a module's picture".utf8))
        #expect(
            !FileManager.default.fileExists(
                atPath: root.appendingPathComponent("Media/Notes/43011035/tomb.png").path
            ),
            "a module named like a verse never lands in that verse's folder"
        )
    }

    /// The library decides what a file is by its extension, and a pass
    /// downloads to a scratch file that has none. Handed one as it is, every
    /// module import fails with "Choose a file with the .lamp extension" —
    /// which is exactly what the first real pass reported. The name the
    /// library sees must carry the remote path's extension.
    @Test(arguments: [
        "Translations/KJVs.lamp",
        "Notes/notes.lamp",
        "Highlights/esvs-highlights.lamp",
        "Writing/writing.lamp",
    ])
    func adownloadIsNamedSoTheLibraryWillAcceptIt(path: String) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        // A scratch file exactly as the pass produces: no extension at all.
        let scratch = workspace.appendingPathComponent("lamp-sync-\(UUID().uuidString)")
        try Data("not a real module".utf8).write(to: scratch)

        // The import fails on the content, as it must — these are not real
        // modules — but never again on the file's name.
        do {
            try await passLibrary(library, workspace: workspace).install(path, from: scratch)
        } catch {
            let message = error.localizedDescription
            #expect(!message.contains(".lamp extension"), "named wrongly: \(message)")
            #expect(!message.contains(".json or .lamp file"), "named wrongly: \(message)")
        }
    }

    @Test func installingAHighlightModuleRemembersWhichSetItIsFor() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let learned = LampSyncLibrarySide.Learned()
        let scratch = workspace.appendingPathComponent("lamp-sync-\(UUID().uuidString)")
        try Data("not a real module".utf8).write(to: scratch)

        // Unreadable content, so nothing is learned — and nothing is claimed.
        _ = try? await LampSyncLibrarySide(
            library: library, workspace: workspace, learned: learned
        ) { _ in Data() }.install("Highlights/esvs-highlights.lamp", from: scratch)

        #expect(
            learned.highlightModuleIDsBySet.isEmpty,
            "a set's module ID is only ever read from a module that could be read"
        )
    }

    @Test func theCollectionsArePublishedUnderThePhonesIdentities() {
        // The Mac's own are `personal-notes` and `personal-devotionals`; the
        // adapter rewrites them, and these are what the stem must be.
        #expect(LampSyncLibrarySide.remoteNotesModuleID == "notes")
        #expect(LampSyncLibrarySide.remoteWritingModuleID == "writing")
    }
}

/// Both phone writers mark their modules editable. A note outside My Notes
/// keeps the phone's module ID as the prefix of its own ID.
enum SyncModuleFixture: String, CaseIterable {
    case study, daily

    static func studyBook(in folder: URL, id: String = "study", title: String = "Study") throws -> URL {
        let books = folder.appendingPathComponent("Books")
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        let file = books.appendingPathComponent("\(id).lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {"meta":{"schemaVersion":"1.0","id":"\#(id)","type":"book","title":"\#(title)","language":"en"},
             "sections":[{"id":"one","type":"chapter","title":"One",
               "content":[{"type":"paragraph","content":{"text":"A lamp to the feet."}}]}]}
            """#.utf8),
            sourceFilename: "\(id).json", destinationURL: file
        )
        return file
    }

    var path: String { self == .study ? "Notes/study.lamp" : "Writing/daily.lamp" }

    func file(in folder: URL, content: String, modified: Int = 1_700_000_000) throws -> URL {
        let url = folder.appendingPathComponent("\(rawValue).lamp")
        switch self {
        case .study:
            try LampPersonalNotesFile.archive(rows: [
                .init(id: "study:1001001", moduleID: "study", reference: 1_001_001, content: content,
                      verseReferencesJSON: "[]", footnotesJSON: "[]", lastModified: modified)
            ], moduleID: "study", name: "Study Notes").write(to: url)
        case .daily:
            let stamp = Date(timeIntervalSince1970: TimeInterval(modified))
            try LampPersonalWritingFile.archive([
                LampDevotional(
                    id: "morning", moduleID: "daily", moduleName: "Daily", title: "Morning",
                    content: content, created: stamp, lastModified: stamp, isEditable: true
                )
            ], moduleID: "daily", name: "Daily").write(to: url)
        }
        return url
    }
}

extension LampSyncLibrarySideTests {
    @Test func aNewerStudyNoteLeavesMyNoteAndConflictsAlone() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.setPersonalVerseNote(reference: 1_001_001, content: "Mine")
        let mine = try await library.verseNotes(reference: 1_001_001)
        let revision = try await library.personalRevision(of: .note)
        let conflicts = try await library.pendingSyncConflicts()
        let newer = Int(try #require(mine.first).lastModified.timeIntervalSince1970) + 1
        let file = try SyncModuleFixture.study.file(in: root, content: "Theirs", modified: newer)

        let digest = try await passLibrary(library, workspace: workspace).install("Notes/study.lamp", from: file)

        #expect(digest == nil)
        #expect(try await library.verseNotes(reference: 1_001_001) == mine)
        #expect(try await library.personalRevision(of: .note) == revision)
        #expect(try await library.pendingSyncConflicts() == conflicts)
        let installed = try #require(try await library.installedModuleFiles().first)
        #expect(installed.module.id == "study")
        #expect(installed.module.name == "Study Notes")
        #expect(try Data(contentsOf: installed.fileURL) == Data(contentsOf: file))
        let notes = try await library.moduleVerseNotes(moduleID: "study", reference: 1_001_001)
        #expect(notes.map(\.id) == ["study:1001001"])
        #expect(notes.map(\.content) == ["Theirs"])
    }

    @Test func dailyIsReadableOutsideMyWriting() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Evening", content: "Mine", isEditable: true
        ))
        let mine = try await library.personalDevotionals()
        let revision = try await library.personalRevision(of: .devotional)
        let file = try SyncModuleFixture.daily.file(in: root, content: "Daybreak")

        let digest = try await passLibrary(library, workspace: workspace).install("Writing/daily.lamp", from: file)

        #expect(digest == nil)
        #expect(try await library.personalDevotionals() == mine)
        #expect(try await library.personalRevision(of: .devotional) == revision)
        #expect(try await library.devotionals(moduleIDs: ["daily"]).map(\.id) == ["morning"])
        let entry = try #require(try await library.devotional(moduleID: "daily", id: "morning"))
        #expect(entry.moduleName == "Daily")
        #expect(entry.content == "Daybreak")
        #expect(!entry.isEditable)
    }

    @Test func onlyTheTwoCollectionPathsMergeAndAgreeOnTheirExports() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let side = passLibrary(library, workspace: workspace)
        _ = try await side.editableCollections { _ in nil }
        let notes = root.appendingPathComponent("notes.lamp")
        let writing = root.appendingPathComponent("writing.lamp")
        try LampPersonalNotesFile.archive([
            LampVerseNote(id: "personal-notes:1001002", reference: 1_001_002, content: "My verse")
        ], moduleID: "notes").write(to: notes)
        try LampPersonalWritingFile.archive([
            LampDevotional(id: "mine", moduleID: "writing", moduleName: "My Writing",
                           title: "Evening", content: "My prose", isEditable: true)
        ], moduleID: "writing").write(to: writing)

        let notesDigest = try await side.install("Notes/notes.lamp", from: notes)
        let writingDigest = try await side.install("Writing/writing.lamp", from: writing)
        for extra in SyncModuleFixture.allCases {
            try await side.install(extra.path, from: extra.file(in: root, content: "Separate"))
        }

        #expect(try await library.verseNotes(bookNumber: 1, chapterNumber: 1).map(\.content) == ["My verse"])
        #expect(try await library.personalDevotionals().map(\.content) == ["My prose"])
        #expect(try await library.installedModules().map(\.id).sorted() == ["daily", "study"])
        let myNotes = try await library.personalArchive(.notes, moduleID: "notes")
        let myWriting = try await library.personalArchive(.writing, moduleID: "writing")
        #expect(notesDigest == LampSyncContentRevision.digest(for: myNotes))
        #expect(writingDigest == LampSyncContentRevision.digest(for: myWriting))
    }
}

extension LampSyncLibrarySideTests {
    @Test(arguments: [
        ("Notes/notes.lamp", true),
        ("Writing/writing.lamp", true),
        ("Notes/study.lamp", false),
        ("Writing/daily.lamp", false),
        ("Notes/writing.lamp", false),
        ("Writing/notes.lamp", false),
        ("Highlights/study.lamp", true),
        ("Translations/kjv.lamp", false),
        ("Dictionaries/notes.lamp", false),
        ("Books/writing.lamp", false),
        ("NoteMedia/study/map.png", false),
        ("DictionaryMedia/strongs/map.png", false),
        ("Workspaces/Presentations/sunday.lampdeck", false),
    ])
    func onlyMergedPathsCanBeHeldWithoutAModuleFile(path: String, merged: Bool) {
        #expect(LampSyncLibrarySide.mergedIntoTheLibrary(path) == merged)
    }

    // MARK: - A writing's review marks

    private func reviewFile(_ review: LampWritingReview, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("\(UUID().uuidString).json")
        try review.encoded().write(to: url)
        return url
    }

    /// A downloaded copy is merged into the one here, so a clear made here
    /// survives it; and what the merge holds that the download lacked goes
    /// back up, which is nothing when this Mac had nothing new.
    @Test func aDownloadedReviewIsMergedAndOnlyNewsGoesBackUp() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let pass = passLibrary(library, workspace: workspace)
        let store = LampWritingReviewStore(rootURL: root)
        let text = "Alpha BETA gamma.\n\nDelta EPSILON zeta."
        let marked = LampWritingReview(writingID: "w").markingAssistantChange(
            from: "Alpha beta gamma.\n\nDelta epsilon zeta.", to: text,
            at: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let path = try LampSyncFolderLayout.writingReviewPath(writingID: "w")

        // Nothing here yet: the copy is taken as it is, and nothing goes back.
        let first = try reviewFile(marked, in: workspace)
        #expect(try await pass.reconcile([path: first]).isEmpty)
        #expect(try store.review(writingID: "w").encoded() == marked.encoded())

        // Cleared here, cleared there, differently: both clears hold, and
        // the merge goes back up.
        try store.save(marked.clearing((text as NSString).range(of: "BETA"), in: text,
                                       at: Date(timeIntervalSince1970: 1_700_000_100)))
        let there = try reviewFile(
            marked.clearing((text as NSString).range(of: "EPSILON"), in: text,
                            at: Date(timeIntervalSince1970: 1_700_000_200)),
            in: workspace
        )
        let republished = try await pass.reconcile([path: there])
        let sent = try #require(republished[path])
        #expect(sent != (try store.url(writingID: "w")))
        #expect(try Data(contentsOf: sent) == Data(contentsOf: store.url(writingID: "w")))
        #expect(try store.review(writingID: "w").isEmpty)
        // Both clears are years past the 90 days a retirement is kept, and
        // both are kept and sent: the copy downloaded still showed the
        // mark this Mac cleared, and only that clear can take it away
        // there (core 0041).
        #expect(try store.review(writingID: "w").retired.count == 2)
    }

    // MARK: - Workspace files

    // Keep the existing test identifiers for the Linux test inventory.
    @Test("Documents-only passes decline other workspace files", arguments: [
        try! LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "isaiah.md"),
        try! LampWritingWorkspaceLayout.skillPath(name: "word-study", relativePath: "SKILL.md"),
    ])
    func withoutAParticipantAWorkspacesFilesAreDeclined(path: String) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let pass = passLibrary(library, workspace: workspace)
        let arrived = workspace.appendingPathComponent("arrived")
        try Data("theirs".utf8).write(to: arrived)

        await #expect(throws: LampSyncLibrarySide.PassError.unsupported(path)) {
            _ = try await pass.install(path, from: arrived, agreedDigest: nil)
        }
        await #expect(throws: LampSyncLibrarySide.PassError.unsupported(path)) {
            try await pass.deleteLocally(path, agreedDigest: nil)
        }
        try await pass.finishInstalling()
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["workspace"])
    }

    @Test("A documents-only pass cannot remove an absent source")
    func aDocumentsOnlyParticipantCannotRemoveAnAbsentSource() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let pass = passLibrary(library, workspace: workspace)
        let folder = LampWritingWorkspace.root(libraryRootURL: root).appendingPathComponent("w")
        let path = try LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "map.pdf")
        let key = LampWorkspaceFileLedger.contextKey("map.pdf")
        var ledger = LampWorkspaceFileLedger()
        ledger.noteOffloaded(key)
        try await ledger.save(in: folder)

        await #expect(throws: LampSyncLibrarySide.PassError.unsupported(path)) {
            try await pass.deleteLocally(path, agreedDigest: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("context").path))
        #expect(LampWorkspaceFileLedger.load(in: folder).acts[key] == .offloaded)
    }

    @Test(arguments: [false, true])
    func aSkillFileIsDeletedOnlyWhenTheClientSyncsWorkspaceFiles(syncsWorkspaceFiles: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let temporary = TemporaryDefaults("LampSyncLibrarySideTests.")
        let defaults = temporary.defaults
        defer { temporary.remove() }
        let pass = LampSyncLibrarySide(
            library: library, workspace: workspace, defaults: defaults, syncsWorkspaceFiles: syncsWorkspaceFiles
        ) { _ in Data() }
        let path = try LampWritingWorkspaceLayout.skillPath(name: "word-study", relativePath: "SKILL.md")
        let skill = LampWorkspaceSkillStore.catalogDirectory(in: root).appendingPathComponent("word-study")
        let file = skill.appendingPathComponent("SKILL.md")
        let agreed = Data("agreed".utf8)
        let digest = LampSyncContentRevision.digest(for: agreed)
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try agreed.write(to: file)

        if syncsWorkspaceFiles {
            try await pass.deleteLocally(path, agreedDigest: digest)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        } else {
            await #expect(throws: LampSyncLibrarySide.PassError.unsupported(path)) {
                try await pass.deleteLocally(path, agreedDigest: digest)
            }
            #expect(try Data(contentsOf: file) == agreed)
        }
    }

    @Test func moduleCleanupWaitsForTheFirstDocumentBaseline() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        try await library.createEditableModule(kind: .devotional, name: "Study", id: "study")
        try await library.savePersonalDevotional(.init(
            id: "w", moduleID: "study", moduleName: "Study", title: "Dawn", content: "Words"
        ))
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let folder = LampWritingWorkspace.url(libraryRootURL: root, writingID: "w")
        let incoming = workspace.appendingPathComponent("incoming")
        let body = Data("First download".utf8)
        try body.write(to: incoming)
        let pass = passLibrary(library, workspace: workspace)
        let (requests, queue) = AsyncStream<Task<Void, Error>>.makeStream()
        _ = try await LampSyncLibrarySide.$afterDocumentIntake.withValue({ _ in
            // The document lock has been released. Wait for cleanup to
            // meet the inventory lock or finish if the lock is missing.
            let attempted = DispatchSemaphore(value: 0)
            queue.yield(Task.detached(executorPreference: OwnThread()) {
                defer { attempted.signal() }
                try await FileLocks.$onContention.withValue({ _ in attempted.signal() }) {
                    _ = try await library.deleteEditableModuleWriting(moduleID: "study", id: "w")
                }
            })
            #expect(attempted.wait(timeout: .now() + 5) == .success)
        }) {
            try await pass.install(path, from: incoming, agreedDigest: nil)
        }
        queue.finish()
        for await request in requests { try await request.value }
        try #require(try await library.heldWriting(id: "w") == nil)
        #expect(await LampWorkspaceFileLedger.lastSyncHeld(document: "outline.md", in: folder))
        #expect(try Data(contentsOf: folder.appendingPathComponent("outline.md")) == body)
    }

    @Test func aTrashQueuedDuringIntakeSeesTheLandedBody() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let agreed = Data("agreed".utf8)
        try store.write(agreed, writingID: "w", name: "outline.md", replacing: nil)
        await LampWorkspaceFileLedger.didSync(
            document: "outline.md", in: folder, modified: Date(timeIntervalSince1970: 123), fileManager: .default
        )
        let incoming = workspace.appendingPathComponent("incoming")
        let body = Data("incoming".utf8)
        try body.write(to: incoming)
        let (requests, queue) = AsyncStream<Task<Void, Error>>.makeStream()
        let pass = passLibrary(library, workspace: workspace)
        _ = try await LampWritingDocumentStore.$beforeInstall.withValue({ _ in
            queue.yield(Task { @LampWritingWorkspaceFiles in
                try LampWorkspaceTextFileStore.moveToTrash(file, in: folder, expectingBytes: body) {
                    try FileManager.default.removeItem(at: $0)
                }
            })
        }) {
            try await pass.install(path, from: incoming, agreedDigest: LampSyncContentRevision.digest(for: agreed))
        }
        queue.finish()
        var count = 0
        for await request in requests {
            try await request.value
            count += 1
        }
        #expect(count == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(await LampWorkspaceFileLedger.lastSyncHeld(document: "outline.md", in: folder))
    }

    @Test(arguments: [Data(), Data([0xff]), Data([0])])
    func aSignedDownloadKeepsItsBytesAndCarriesReviewOnlyOntoEditableText(suffix: Data) async throws {
        try await checkReviewCarry(heldPrefix: "", suffix: suffix)
    }

    @Test func aSignedCompanionWithNullStillCarriesReviewOntoADownload() async throws {
        try await checkReviewCarry(heldPrefix: "\0", suffix: Data())
    }

    @Test func aDownloadCarriesReviewInAModuleWritingsWorkspace() async throws {
        try await checkReviewCarry(heldPrefix: "", suffix: Data(), inModule: true)
    }

    private func checkReviewCarry(
        heldPrefix: String, suffix: Data, inModule: Bool = false
    ) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let moduleID = inModule
            ? try await library.createEditableModule(kind: .devotional, name: "Study").id
            : LampPersonalModule.writing.id
        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: moduleID, moduleName: "Writing",
            title: "Writing", content: "A draft."
        ))
        let pass = passLibrary(library, workspace: workspace)
        let store = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let name = "outline.md"
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: name)
        let held = heldPrefix + "The first paragraph.\n\nAlpha BETA gamma."
        let signature = heldPrefix.isEmpty ? "" : "\u{FEFF}"
        try store.write(Data((signature + held).utf8), writingID: "w", name: name, replacing: nil)
        let reviews = LampWritingReviewStore(rootURL: root)
        try reviews.save(LampWritingReview(writingID: "w", document: name).markingAssistantChange(
            from: heldPrefix + "The first paragraph.\n\nAlpha beta gamma.", to: held
        ))

        let edited = "A new first paragraph.\n\nAlpha BETA gamma."
        let bytes = Data(("\u{FEFF}" + edited).utf8) + suffix
        let arriving = workspace.appendingPathComponent(name)
        try bytes.write(to: arriving)
        _ = try await pass.install(path, from: arriving, agreedDigest: LampSyncContentRevision.digest(for: Data()))
        let document = try #require(try store.documents(writingID: "w").first { $0.name == name })
        #expect(document.data == bytes)
        let anchors = try reviews.review(writingID: "w", document: name).anchors
        let file = try store.url(writingID: "w", name: name)
        let folder = store.folderURL(writingID: "w")
        if suffix.isEmpty {
            let text = try #require(document.text)
            #expect(text.utf8.elementsEqual(edited.utf8))
            let opened = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: folder)
            #expect(opened.contents.utf8.elementsEqual(edited.utf8))
            #expect(anchors == [LampWritingReview.digest(of: text)])
        } else {
            #expect(document.text == nil)
            #expect(throws: CocoaError.self) {
                try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: folder)
            }
            #expect(anchors == [LampWritingReview.digest(of: held)])
        }
    }

    @Test(arguments: [false, true], [false, true])
    func readsWaitOnBothSidesOfPublication(afterWrite: Bool, byHand: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let receiver = PublicationRecorder()
        let pass = LampSyncLibrarySide(
            library: library, workspace: workspace, deviceName: "Test device", receiver: receiver
        ) { _ in Data() }
        let store = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let old = Data("old".utf8)
        let new = Data("new".utf8)
        try old.write(to: file)
        let incoming = workspace.appendingPathComponent("download")
        try new.write(to: incoming)

        let attempted = DispatchSemaphore(value: 0)
        let contention = Outcome()
        let done = DispatchGroup()
        let probe: @Sendable (URL) -> Void = { url in
            #expect(url == file)
            #expect(receiver.changes.isEmpty)
            #expect((try? Data(contentsOf: url)) == (afterWrite ? new : old))
            DispatchQueue.global().async(group: done) {
                defer { attempted.signal() }
                do {
                    try FileLocks.$onContention.withValue({ contended in
                        contention.set(contended.standardizedFileURL.path)
                        attempted.signal()
                    }) {
                        let snapshot = try byHand
                            ? LampWorkspaceTextFileStore.openableSnapshot(at: file, in: folder)
                            : #require(try LampWorkspaceTextFileStore.snapshots(in: folder).first)
                        #expect(snapshot.contents == "new" && snapshot.generation == 1)
                        #expect(receiver.changes.first?.generation == snapshot.generation)
                    }
                } catch { Issue.record(error) }
            }
            // An unlocked reader can also finish, so a broken lock fails without hanging.
            attempted.wait()
            #expect(contention.value == file.standardizedFileURL.path)
        }
        _ = try await LampWritingDocumentStore.$beforeInstall.withValue(afterWrite ? nil : probe) {
            try await LampWritingDocumentStore.$afterInstall.withValue(afterWrite ? probe : nil) {
                try await pass.install(path, from: incoming, agreedDigest: LampSyncContentRevision.digest(for: old))
            }
        }
        await withCheckedContinuation { continuation in
            done.notify(queue: .global()) { continuation.resume() }
        }
        #expect(receiver.changes.count == 1)
    }

    @Test(arguments: [false, true])
    func aFailedReplacementPublishesOnlyASuccessfulCopy(keepCopy: Bool) async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let receiver = PublicationRecorder()
        let pass = LampSyncLibrarySide(
            library: library, workspace: workspace, deviceName: "Test device", receiver: receiver
        ) { _ in Data() }
        let store = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root))
        let folder = store.folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let old = Data("local".utf8)
        try old.write(to: file)
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("new".utf8).write(to: incoming)
        let digest = keepCopy ? nil : LampSyncContentRevision.digest(for: old)
        await #expect(throws: POSIXError.self) {
            try await LampWritingDocumentStore.$beforeInstall.withValue({ _ in throw POSIXError(.ENOSPC) }) {
                _ = try await pass.install(path, from: incoming, agreedDigest: digest)
            }
        }
        let read = try LampWorkspaceTextFileStore.openableSnapshot(at: file, in: folder)
        #expect(read.generation == 0 && read.contents == "local")
        #expect(receiver.changes.count == (keepCopy ? 1 : 0))
        if keepCopy {
            let copy = try #require(receiver.changes.first)
            #expect(copy.url != file && copy.source == .keptCopy)
            #expect(copy.installed == old && copy.before.data == nil)
            let kept = try LampWorkspaceTextFileStore.openableSnapshot(at: copy.url, in: folder)
            #expect(kept.generation == 1 && kept.contents == "local")
        }
    }

    @Test func theFirstSaveSeesTheDownloadAndTheLedgerKeepsItsDate() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let receiver = PublicationRecorder()
        let pass = LampSyncLibrarySide(
            library: library, workspace: workspace, deviceName: "Test device", receiver: receiver
        ) { _ in Data() }
        let folder = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: root)).folderURL(writingID: "w")
        let file = folder.appendingPathComponent("outline.md")
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let incoming = workspace.appendingPathComponent("incoming")
        try Data("download".utf8).write(to: incoming)
        let localDate = Date(timeIntervalSince1970: 123)
        _ = try await LampSyncLibrarySide.$afterDocumentIntake.withValue({ intake in
            let landed = try #require(intake.publication)
            let refused = try LampWorkspaceTextFileStore.writeOpened("mine", to: file, in: folder, expecting: .absent)
            #expect(refused.result == .changed("download") && refused.publication == nil)
            #expect(refused.observed.data == landed.installed && refused.observed.generation == landed.generation)
            let save = try LampWorkspaceTextFileStore.writeOpened("mine", to: file, in: folder, expecting: .text("download"))
            #expect(save.observed == refused.observed)
            let edit = try #require(save.publication)
            #expect(edit.source == .localSave && edit.before == save.observed)
            #expect(edit.installed == Data("mine".utf8) && edit.generation == 2)
            try FileManager.default.setAttributes([.modificationDate: localDate], ofItemAtPath: file.path)
        }) {
            try await pass.install(path, from: incoming, agreedDigest: nil)
        }
        let date = try #require(receiver.changes.first?.modified)
        let key = LampWorkspaceFileLedger.documentKey("outline.md")
        #expect(LampFileModification.date(of: file) == localDate)
        #expect(LampWorkspaceFileLedger.load(in: folder).synced?[key] == LampWorkspaceFileLedger.milliseconds(date))
    }

    // Keep the Linux ratchet's identifier for the publication contract.
    @Test("A receiver gets completed changes and the ledger dates the installation")
    func aParticipantIsToldOfEachDocumentBeforeItLands() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let receiver = PublicationRecorder()
        let fileManager = RestoringDocumentFileManager()
        let pass = LampSyncLibrarySide(
            library: library, workspace: workspace, fileManager: fileManager, deviceName: "Test device",
            here: "this iPhone", receiver: receiver
        ) { _ in Data() }
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let named = try #require(LampWritingWorkspaceLayout.document(ofPath: path))
        let documentWorkspace = LampWritingWorkspace.root(libraryRootURL: root).appendingPathComponent(named.folder, isDirectory: true)
        let outline = documentWorkspace.appendingPathComponent(named.name)
        let key = LampWorkspaceFileLedger.documentKey(named.name)
        func synced() -> [String: Int64]? {
            LampWorkspaceFileLedger.load(in: documentWorkspace).synced
        }
        func expectSyncedDate() throws {
            let landed = try #require(LampFileModification.date(of: outline))
            #expect(synced()?[key] == LampWorkspaceFileLedger.milliseconds(landed))
        }
        func arriving(_ text: String) throws -> URL {
            let url = workspace.appendingPathComponent(UUID().uuidString)
            try Data(text.utf8).write(to: url)
            return url
        }

        _ = try await pass.install(path, from: try arriving("first"), agreedDigest: nil)
        let first = try #require(receiver.changes.last)
        #expect(first.before.data == nil && first.before.generation == 0)
        #expect(first.installed == Data("first".utf8) && first.generation == 1)
        #expect(first.source == .download && first.url == outline)
        try expectSyncedDate()
        _ = try await pass.install(path, from: try arriving("first"), agreedDigest: nil)
        #expect(receiver.changes == [first])
        try expectSyncedDate()

        try Data("mine".utf8).write(to: outline)
        _ = try await pass.install(
            path, from: try arriving("theirs"), agreedDigest: LampSyncContentRevision.digest(for: Data("first".utf8))
        )
        try #require(receiver.changes.count == 3)
        let copy = receiver.changes[1]
        #expect(copy.source == .keptCopy && copy.before.data == nil && copy.url != outline)
        #expect(copy.installed == Data("mine".utf8) && copy.generation == 1)
        let replacement = receiver.changes[2]
        #expect(replacement.before.data == Data("mine".utf8))
        #expect(replacement.installed == Data("theirs".utf8) && replacement.generation == 2)
        try expectSyncedDate()

        try Data("edited again".utf8).write(to: outline)
        try await pass.deleteLocally(path, agreedDigest: LampSyncContentRevision.digest(for: Data("theirs".utf8)))
        try #require(receiver.changes.count == 5)
        #expect(receiver.changes[3].source == .keptCopy)
        #expect(receiver.changes[3].installed == Data("edited again".utf8))
        let removal = receiver.changes[4]
        #expect(removal.source == .remoteRemoval && removal.installed == nil && removal.generation == 3)
        #expect(removal.before.data == Data("edited again".utf8))
        let absent = try LampWorkspaceTextFileStore.observeOpened(at: outline, in: documentWorkspace)
        #expect(absent.text == nil && absent.generation == removal.generation)
        let afterDeletion = try #require(synced())
        #expect(afterDeletion[key] == nil, "nothing left at the name")
        _ = try await pass.install(path, from: try arriving("theirs"), agreedDigest: nil)

        // Gone now, and held at the last sync: deleted here, left deleted.
        let changes = receiver.changes
        let lastSynced = try #require(synced()?[key])
        try FileManager.default.removeItem(at: outline)
        await #expect(throws: LampSyncLibrarySide.PassError.deletedHereDuringThePass(path, here: "this iPhone")) {
            _ = try await pass.install(path, from: try arriving("again"), agreedDigest: nil)
        }
        #expect(receiver.changes == changes)
        #expect(!FileManager.default.fileExists(atPath: outline.path))
        #expect(synced()?[key] == lastSynced)

        // Put back after the first existence check: the check after the
        // ledger read sees the file again, so this intake can go ahead.
        fileManager.restoreAfterChecking(outline)
        _ = try await pass.install(path, from: try arriving("again"), agreedDigest: nil)
        #expect(receiver.changes.last?.before.data == Data("put back".utf8))
        #expect(try String(contentsOf: outline, encoding: .utf8) == "again")
        try expectSyncedDate()
    }

    /// Without a gather, the pictures' placement still counts the
    /// commentaries installed here: `R`, with no pictures yet, owns the
    /// folder `r` would share on a volume that folds case, so `r`'s picture
    /// has nowhere to go.
    @Test func withoutAGatherAnInstalledCommentaryStillOwnsItsFolder() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await library.install(from: try CommentaryFixture.lamp(id: "R", pictures: ["one.png"], in: workspace))
        let pass = passLibrary(library, workspace: workspace)
        try await pass.install(
            "Commentaries/r.lamp", from: try CommentaryFixture.lamp(id: "r", pictures: ["one.png"], in: workspace)
        )
        let picture = workspace.appendingPathComponent("downloaded-picture")
        try Data("r's".utf8).write(to: picture)

        await #expect(throws: LampSyncLibrarySide.PassError.unsupported("CommentaryMedia/r/one.png")) {
            try await pass.install("CommentaryMedia/r/one.png", from: picture)
        }
    }

    /// A workspace's files are staged as they arrive, at their published
    /// paths, and imported together once installing ends.
    @Test func aWorkspacesFilesAreHandedOverTogether() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let pass = LampSyncLibrarySide(library: library, workspace: workspace, syncsWorkspaceFiles: true) { _ in Data() }
        let folder = LampWritingWorkspace.root(libraryRootURL: root).appendingPathComponent("w")
        let paths = [
            try LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "isaiah.md"),
            try LampWritingWorkspaceLayout.contextPath(folder: "w", relativePath: "notes/john.md"),
        ]
        for path in paths {
            let url = workspace.appendingPathComponent(UUID().uuidString)
            try Data(path.utf8).write(to: url)
            #expect(try await pass.install(path, from: url) == nil)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        try await pass.finishInstalling()

        for path in paths {
            let (_, relative) = try #require(LampWritingWorkspaceLayout.contextFile(ofPath: path))
            let file = folder.appendingPathComponent("context").appendingPathComponent(relative)
            #expect(try String(contentsOf: file, encoding: .utf8) == path)
        }
    }

    // MARK: - What an install is agreed as

    /// A highlight set is compared by everything its module would carry,
    /// so a rename or a theme change counts even without a document.
    @Test func aHighlightSetIsComparedByAllItsModuleCarries() {
        let set = LampHighlightSet(id: "set-1", name: "Psalms", translationID: "KJVs", lastModified: Date(timeIntervalSince1970: 1))
        let renamed = LampHighlightSet(id: "set-1", name: "Songs", translationID: "KJVs", lastModified: Date(timeIntervalSince1970: 2))
        let theme = LampHighlightTheme(setID: "set-1", color: "FFCC00", style: .highlight, name: "Promises")
        let state = LampSyncLibrarySide.highlightState as (LampHighlightSet, [LampHighlightTheme], Data?) -> String
        #expect(state(set, [], nil) == state(set, [], nil))
        #expect(state(set, [], nil) != state(renamed, [], nil), "a rename")
        #expect(state(set, [], nil) != state(set, [theme], nil), "a theme")
        #expect(state(set, [], Data("a".utf8)) != state(set, [], Data("b".utf8)), "a highlight")
        #expect(state(set, [], Data("a".utf8)) != state(set, [], nil))
    }

    /// The export after an install is agreed only where the collection is as
    /// the gather left it when the import begins, and nothing moved it
    /// between the import and the export.
    @Test func anInstallsExportIsAgreedOnlyWhereNothingChangedAroundIt() {
        let agreed = LampSyncLibrarySide.agreed as (Int?, Int, Int, Int) -> Bool
        #expect(agreed(4, 4, 6, 6))
        #expect(agreed(nil, 4, 6, 6), "nothing gathered: as before there was a gather")
        #expect(!agreed(3, 4, 6, 6), "changed between the gather and the import")
        #expect(!agreed(4, 4, 6, 7), "changed between the import and the export")
        #expect(!agreed(nil, 4, 6, 7))
    }

    @Test func aReviewDeletedElsewhereIsRemovedHere() async throws {
        let (library, root, workspace) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        try store.save(LampWritingReview(writingID: "w").markingAssistantChange(from: "a", to: "b"))
        try await passLibrary(library, workspace: workspace)
            .deleteLocally(try LampSyncFolderLayout.writingReviewPath(writingID: "w"))
        #expect(try store.writingIDs().isEmpty)
    }
}

/// A commentary module, compiled as a publisher's would be, whose one volume
/// names `pictures` in its `media_json`.
enum CommentaryFixture {
    static func lamp(id: String, pictures: [String], in directory: URL) throws -> URL {
        let media = pictures.enumerated().map { index, name in
            ["id": "m\(index)", "type": "image", "filename": name, "mimeType": "image/png"]
        }
        let volume: [String: Any] = [
            "meta": [
                "schemaVersion": "2.3", "id": id, "type": "commentary",
                "seriesAbbrev": id, "seriesFull": "A study of John", "title": "John",
            ],
            "book": "John", "bookNumber": 43,
            "media": media,
            "chapters": [[
                "chapter": 1,
                "sections": [[
                    "id": "prologue", "title": "Prologue", "sv": 43_001_001,
                    "blocks": [
                        ["type": "image", "mediaId": "m0"],
                        ["type": "paragraph", "content": ["text": "In the beginning."]],
                    ] as [[String: Any]],
                ]],
            ]],
        ]
        // Named by its ID, as the compiler requires, in a folder of its own.
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("\(id).lamp")
        _ = try LampModuleCompiler().compile(
            data: try JSONSerialization.data(withJSONObject: volume),
            sourceFilename: "\(id).json",
            destinationURL: destination
        )
        return destination
    }
}

/// What a test learns from inside a pass, read after it.
final class Outcome: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: String?
    var value: String? { lock.withLock { _value } }
    func set(_ value: String) { lock.withLock { _value = value } }
}

private final class RestoringDocumentFileManager: FileManager, @unchecked Sendable {
    private let lock = NSLock()
    private var documentToRestore: URL?

    func restoreAfterChecking(_ url: URL) {
        lock.withLock { documentToRestore = url }
    }

    override func fileExists(atPath path: String) -> Bool {
        let existed = super.fileExists(atPath: path)
        lock.withLock {
            guard let url = documentToRestore, url.path == path else { return }
            documentToRestore = nil
            try? Data("put back".utf8).write(to: url)
        }
        return existed
    }
}

/// Records the completed changes reported under the document lock.
final class PublicationRecorder: LampDocumentPublicationReceiver, @unchecked Sendable {
    private let lock = NSLock()
    private var received: [LampDocumentPublication] = []
    var changes: [LampDocumentPublication] { lock.withLock { received } }

    func didPublish(_ change: LampDocumentPublication) {
        lock.withLock { received.append(change) }
    }
}

enum DictionaryMediaFixture {
    static func lamp(id: String, in directory: URL) throws -> URL {
        let json = #"""
        {"meta":{"schemaVersion":"3.1","id":"\#(id)","name":"Words","type":"dictionary","keyType":"headword","language":"english"},
         "entries":[{"key":"map","lemma":"Map","blocks":[{"type":"image","mediaId":"one"}]}],
         "media":[{"id":"one","type":"image","filename":"one.png","mimeType":"image/png"}]}
        """#
        return try LampModuleCompiler().compile(
            data: Data(json.utf8), sourceFilename: "\(id).json", destinationURL: directory.appendingPathComponent("\(id).lamp")
        ).outputURL
    }
}
