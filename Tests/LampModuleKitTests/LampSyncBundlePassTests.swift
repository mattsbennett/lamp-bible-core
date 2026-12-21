import Foundation
@testable import LampModuleKit
import Testing

/// The pass is responsible for the *order* of a sync and for what it records.
/// What each file deserves is core's plan, and what each file contains is the
/// library's; both are stubbed here so the ordering rules can be asserted on
/// their own. Each one, got wrong, loses data somewhere other than where the
/// mistake is.
struct LampSyncBundlePassTests {
    private let source = LampSyncFileRecords.webDAVSource(
        URL(string: "https://dav.example.com/sync/")!
    )
    private let bundlePath = LampSyncFolderLayout.bundlePath

    // MARK: - Fixtures

    private func makeFile(_ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-pass-\(UUID().uuidString).lamp")
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func local(_ path: String, _ url: URL, _ contents: String) -> LampSyncLocalFile {
        LampSyncLocalFile(
            path: path,
            kind: LampSyncFolderLayout.kind(of: path) ?? .module(.translations),
            url: url,
            digest: LampSyncContentRevision.digest(for: Data(contents.utf8))
        )
    }

    private func gathered(
        _ local: [LampSyncLocalFile],
        deletedLocally: [String: Int64] = [:],
        withheld: Set<String> = [],
        extraListing: [String: String] = [:]
    ) -> LampSyncBundlePass.Gathered {
        var gathered = LampSyncBundlePass.Gathered()
        gathered.local = local
        gathered.deletedLocally = deletedLocally
        gathered.withheld = withheld
        gathered.extraListing = extraListing
        return gathered
    }

    /// A library already on Design B, holding one module at `revision`.
    private func seeded(
        path: String,
        revision: String,
        deletedAt: Int64? = nil
    ) throws -> FakeStore {
        var manifest = LampSyncLibraryManifest()
        manifest = try manifest.recordingWrite(path, revision: revision, replacing: nil, at: 1_000)
        if let deletedAt {
            manifest = try manifest.removing(path, at: deletedAt, revision: revision)
        }
        var bundle = LampSyncSettingsBundle()
        bundle.manifest = manifest
        let store = FakeStore()
        store.bodies[bundlePath] = try bundle.encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        store.bodies[path] = Data("remote".utf8)
        store.revisions[path] = revision
        store.operations.removeAll()
        return store
    }

    /// A library holding one media file. Deliberately with no revision for
    /// it anywhere: media is unlisted, and a caller that passes none in
    /// `extraListing` — which the phone never does — leaves the pass with
    /// nothing the server said about it.
    private func seededMedia(at path: String) throws -> FakeStore {
        var bundle = LampSyncSettingsBundle()
        bundle.manifest = try LampSyncLibraryManifest()
            .recordingWrite(path, revision: "\"pic-1\"", replacing: nil, at: 1_000)
        let store = FakeStore()
        store.bodies[bundlePath] = try bundle.encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        store.bodies[path] = Data("a picture".utf8)
        store.operations.removeAll()
        return store
    }

    // MARK: - Tests

    // MARK: A module gone from the server

    /// The owner's server, after ESVs.lamp was deleted by hand and ESV.lamp
    /// uploaded in its place, while this client holds ESVs as the server last
    /// had it: ESVs is reported missing, and nothing deletes it.
    @Test func aModuleGoneFromTheServerIsReportedNotDeleted() async throws {
        let store = try seeded(path: "Translations/ESVs.lamp", revision: "\"esvs-1\"")
        store.bodies["Translations/ESVs.lamp"] = nil
        store.revisions["Translations/ESVs.lamp"] = nil
        store.bodies["Translations/ESV.lamp"] = Data("the new ESV".utf8)
        store.revisions["Translations/ESV.lamp"] = "\"esv-1\""
        var records = LampSyncFileRecords()
        records.recordInstall("Translations/ESVs.lamp", in: source, revision: "\"esvs-1\"")
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: {
            var held = LampSyncBundlePass.Gathered()
            held.heldWithoutAFile = ["Translations/ESVs.lamp"]
            return held
        }, records: &records)

        #expect(outcome.missing == ["Translations/ESVs.lamp": .notOnServer])
        #expect(library.installed == ["Translations/ESV.lamp"])
        #expect(library.deleted.isEmpty)
        #expect(outcome.tombstoned.isEmpty)
        let manifest = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest
        #expect(manifest.entry(at: "Translations/ESVs.lamp")?.isMember == true)
    }

    /// Deleted on another device between this pass's read and its update:
    /// the update takes the deletion, and the module is gone, not missing.
    @Test func aModuleDeletedElsewhereDuringThePassIsNotReportedMissing() async throws {
        let store = try seeded(path: "Translations/ESVs.lamp", revision: "\"esvs-1\"")
        store.bodies["Translations/ESVs.lamp"] = nil
        store.revisions["Translations/ESVs.lamp"] = nil
        store.bodies["Translations/ESV.lamp"] = Data("the new ESV".utf8)
        store.revisions["Translations/ESV.lamp"] = "\"esv-1\""
        var records = LampSyncFileRecords()
        records.recordInstall("Translations/ESVs.lamp", in: source, revision: "\"esvs-1\"")
        // The other device's update lands after this pass's first read.
        store.beforeRead = { path, count in
            guard path == bundlePath, count == 1,
                  var bundle = try? LampSyncSettingsBundle.decode(store.bodies[bundlePath]!),
                  let manifest = try? bundle.manifest.removing("Translations/ESVs.lamp", at: 1_500, revision: "\"esvs-1\"")
            else { return }
            bundle.manifest = manifest
            store.bodies[bundlePath] = try? bundle.encoded()
            store.revisions[bundlePath] = "\"bundle-elsewhere\""
        }

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: {
            var held = LampSyncBundlePass.Gathered()
            held.heldWithoutAFile = ["Translations/ESVs.lamp"]
            return held
        }, records: &records)

        #expect(outcome.written?.bundle.manifest.entry(at: "Translations/ESVs.lamp")?.isMember == false)
        #expect(outcome.missing.isEmpty)
    }

    @Test func aListedFolderIsRecognizedBeforeAMarkedFilename() throws {
        for name in WorkspacePathExamples.names {
            let path = try LampSyncFolderLayout.modulePath(kind: .translations, moduleID: name)
            let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: "r", replacing: nil, at: 1)
            let missing = LampSyncFilePlan.missing(
                manifest: manifest,
                local: [.init(path: path, changedSinceUpload: false, lastRevision: "r", savedAt: nil)],
                deletedLocally: [:], found: [], listedFolders: ["Translations"]
            )
            #expect(missing[path] == .notOnServer)
        }
    }

    /// Who is missing, and why, path by path.
    @Test func whatTheListingDidNotFind() {
        var manifest = LampSyncLibraryManifest()
        for path in ["Translations/a.lamp", "Translations/gone.lamp", "Translations/Study.lamp",
                     "Translations/study.lamp", "Translations/changed.lamp", "Translations/unrecorded.lamp",
                     "Translations/listed.lamp", "Translations/deleted.lamp", "Dictionaries/d.lamp",
                     "Workspaces/Presentations/talk.lampdeck"] {
            manifest = (try? manifest.recordingWrite(path, revision: "\"r\"", replacing: nil, at: 1_000)) ?? manifest
        }
        func held(_ path: String, changed: Bool = false, revision: String? = "\"r\"") -> LampSyncFilePlan.Local {
            .init(path: path, changedSinceUpload: changed, lastRevision: revision, savedAt: nil)
        }
        let missing = LampSyncFilePlan.missing(
            manifest: manifest,
            local: [
                held("Translations/a.lamp"),
                held("Translations/gone.lamp"),
                // Two modules, on a server that tells case apart: one went.
                held("Translations/Study.lamp"),
                held("Translations/study.lamp"),
                // Going back up in this pass, so not missing for long.
                held("Translations/changed.lamp", changed: true),
                held("Translations/unrecorded.lamp", revision: nil),
                held("Translations/listed.lamp"),
                held("Translations/deleted.lamp"),
                held("Translations/unknown.lamp"),
                held("Dictionaries/d.lamp"),
                held("Workspaces/Presentations/talk.lampdeck"),
            ],
            deletedLocally: ["Translations/deleted.lamp": 1_500],
            // One found with no revision, and one renamed only in case.
            found: ["Translations/listed.lamp", "Translations/changed.lamp", "Translations/A.LAMP",
                    "Translations/study.lamp"],
            listedFolders: ["Translations", LampSyncFolderLayout.decksDirectory]
        )
        #expect(missing == [
            "Translations/gone.lamp": .notOnServer,
            "Translations/Study.lamp": .notOnServer,
            "Dictionaries/d.lamp": .folderNotListed,
            "Workspaces/Presentations/talk.lampdeck": .notOnServer,
        ])
    }

    /// A pass on an untouched library must write the bundle before any file.
    /// Its own files are what make the next read call the library an earlier
    /// one, so a pass that uploaded first would be told `notMigrated` by its
    /// own closing update, for ever.
    @Test func afreshLibraryIsClaimedBeforeAnyFileIsWritten() async throws {
        let store = FakeStore()
        let url = try makeFile("a translation")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Translations/KJVs.lamp", url, "a translation")]) },
            records: &records
        )

        #expect(outcome.uploaded == ["Translations/KJVs.lamp"])
        let writes = store.operations.filter { $0.hasPrefix("write ") }
        #expect(writes.first == "write \(bundlePath)", "the bundle is claimed first")
        #expect(writes.contains("write Translations/KJVs.lamp"))
        #expect(
            writes.firstIndex(of: "write \(bundlePath)")! < writes.firstIndex(of: "write Translations/KJVs.lamp")!
        )
    }

    /// Every write, tombstone and adoption goes into one update. The bundle is
    /// one small object every device contends for, and `update`'s retry is
    /// bounded, so a pass that updated per file would spend that budget on
    /// itself.
    @Test func onePassMakesOneBundleUpdate() async throws {
        let store = try seeded(path: "Notes/notes.lamp", revision: "\"notes-1\"")
        let url = try makeFile("my notes")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordInstall("Notes/notes.lamp", in: source, revision: "\"notes-1\"")

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Notes/notes.lamp", url, "my notes")]) },
            records: &records
        )

        #expect(store.operations.filter { $0 == "write \(bundlePath)" }.count == 1)
    }

    /// Bytes may only go after the bundle says they were deleted. Reaped
    /// first, a missing file reads to every other device as a member nobody
    /// has uploaded yet — so another device would publish it again.
    ///
    /// A file deleted here is tombstoned and reaped in the same pass, so the
    /// order inside one pass is what matters.
    @Test func aFileIsReapedOnlyAfterTheBundleRecordsItsDeletion() async throws {
        let store = try seeded(path: "Translations/old.lamp", revision: "\"old-1\"")
        var records = LampSyncFileRecords()
        records.recordInstall("Translations/old.lamp", in: source, revision: "\"old-1\"")

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], deletedLocally: ["Translations/old.lamp": 1_900]) },
            records: &records
        )

        #expect(outcome.tombstoned == ["Translations/old.lamp"])
        #expect(outcome.reaped == ["Translations/old.lamp"])
        let bundleWrite = try #require(store.operations.lastIndex(of: "write \(bundlePath)"))
        let delete = try #require(store.operations.firstIndex(of: "delete Translations/old.lamp"))
        #expect(bundleWrite < delete, "the deletion is recorded before the bytes go")
        #expect(records.record("Translations/old.lamp", in: source) == nil)
    }

    /// A written revision is this client's newest knowledge even before any
    /// manifest names it, so a pass that dies in between can be recovered by
    /// the next one rather than re-uploading.
    @Test func anUploadIsPendingUntilTheBundleConfirmsIt() async throws {
        let store = FakeStore()
        store.revisionAfterWrite = "\"written-1\""
        let url = try makeFile("fresh")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Translations/new.lamp", url, "fresh")]) },
            records: &records
        )

        let record = try #require(records.record("Translations/new.lamp", in: source))
        #expect(record.installedRevision == "\"written-1\"", "confirmed by this pass's own bundle")
        #expect(record.pendingRevision == nil)
        #expect(record.uploadedDigest == LampSyncContentRevision.digest(for: Data("fresh".utf8)))
    }

    /// One file the server refuses must not cost the rest of the pass. A
    /// refusal is usually another device having written first, which the next
    /// pass plans again from whatever won.
    @Test func aRefusedUploadIsReportedAndTheRestOfThePassContinues() async throws {
        let store = FakeStore()
        store.refusedWrites = ["Translations/refused.lamp"]
        let refused = try makeFile("refused")
        let accepted = try makeFile("accepted")
        defer {
            try? FileManager.default.removeItem(at: refused)
            try? FileManager.default.removeItem(at: accepted)
        }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: {
                gathered([
                    local("Translations/refused.lamp", refused, "refused"),
                    local("Translations/accepted.lamp", accepted, "accepted"),
                ])
            },
            records: &records
        )

        #expect(outcome.uploaded == ["Translations/accepted.lamp"])
        #expect(outcome.failures.count == 1)
        #expect(outcome.failures.first?.hasPrefix("Translations/refused.lamp") == true)
        #expect(records.record("Translations/refused.lamp", in: source) == nil)
    }

    /// A merge that fails changes no record: the copy here never took the
    /// server's, so the next pass must merge again rather than send this
    /// copy over the other device's edit as a change of its own.
    @Test func aFailedMergeLeavesTheRecordsAsTheyWere() async throws {
        let store = try seeded(path: "Notes/notes.lamp", revision: "\"notes-2\"")
        let mine = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: mine) }
        let library = StubLibrary()
        library.reconcileFails = true
        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: source, digest: "an older digest", revision: "\"notes-1\"")
        records.confirmRecorded(["Notes/notes.lamp": "\"notes-1\""], in: source)
        let before = records

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Notes/notes.lamp", mine, "mine")]) },
            records: &records
        )

        #expect(library.reconcileCalls == 1)
        #expect(outcome.failures.contains { $0.hasPrefix("merging") })
        #expect(records.record("Notes/notes.lamp", in: source) == before.record("Notes/notes.lamp", in: source))
        #expect(store.bodies["Notes/notes.lamp"] != Data("mine".utf8))
    }

    /// A merged file of a tree taken in together is recorded with the tree:
    /// a tree whose import then fails leaves its record as it was.
    @Test func aMergedTreeFileIsRecordedOnlyOnceTheTreeIsIn() async throws {
        let path = "Workspaces/Writing/w/Context/a.md"
        let store = try seeded(path: path, revision: "\"a-2\"")
        let mine = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: mine) }
        let library = StubLibrary()
        library.finishFails = true
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "an older digest", revision: "\"a-1\"")
        records.confirmRecorded([path: "\"a-1\""], in: source)
        let before = records

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: {
                var held = gathered([local(path, mine, "mine")])
                held.extraListing = [path: "\"a-2\""]
                return held
            },
            records: &records
        )

        #expect(library.reconcileCalls == 1)
        #expect(outcome.failures.contains { $0.hasPrefix("installing") })
        #expect(records.record(path, in: source) == before.record(path, in: source))

        // Once the tree goes in, it is recorded, and reported once, as merged.
        library.finishFails = false
        let again = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: {
                var held = gathered([local(path, mine, "mine")])
                held.extraListing = [path: "\"a-2\""]
                return held
            },
            records: &records
        )
        #expect(again.reconciled == [path] && !again.installed.contains(path))
        #expect(records.record(path, in: source)?.installedRevision == "\"a-2\"")
    }

    /// The Mac merges personal content in one staged transaction, not file by
    /// file, and the transaction rewrites local content — so what gets
    /// published is what it produced, never what was digested before it ran.
    @Test func aMergeIsOneCallAndItsResultIsWhatGetsPublished() async throws {
        let store = try seeded(path: "Notes/notes.lamp", revision: "\"notes-2\"")
        let stale = try makeFile("mine, before merging")
        let merged = try makeFile("mine and theirs")
        defer {
            try? FileManager.default.removeItem(at: stale)
            try? FileManager.default.removeItem(at: merged)
        }
        let library = StubLibrary()
        library.reconciled = { _ in ["Notes/notes.lamp": merged] }
        var records = LampSyncFileRecords()
        // Changed here since this client's upload, and moved on the server too.
        records.recordUpload(
            "Notes/notes.lamp", in: source, digest: "an older digest", revision: "\"notes-1\""
        )

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Notes/notes.lamp", stale, "mine, before merging")]) },
            records: &records
        )

        #expect(outcome.reconciled == ["Notes/notes.lamp"])
        #expect(library.reconcileCalls == 1, "one transaction for the whole group")
        #expect(outcome.uploaded == ["Notes/notes.lamp"])
        #expect(store.bodies["Notes/notes.lamp"] == Data("mine and theirs".utf8))
        #expect(
            records.record("Notes/notes.lamp", in: source)?.uploadedDigest
                == LampSyncContentRevision.digest(for: Data("mine and theirs".utf8))
        )
    }

    @Test func oneQuestionCanHoldBackOneOfTwoUploads() async throws {
        let notes = "Notes/notes.lamp", picture = "WritingMedia/w/d/a.png"
        let store = try seeded(path: notes, revision: "\"old\"")
        let url = try makeFile("edited")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        library.holdBack = { _ in [notes] }
        var records = LampSyncFileRecords()
        records.recordInstall(notes, in: source, revision: "\"old\"", digest: "before")
        let before = records.record(notes, in: source)
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local(notes, url, "edited"), local(picture, url, "edited")]) },
            records: &records
        )
        #expect(library.asked == [[notes, picture]])
        #expect(outcome.changedDuringPass == [notes])
        #expect(outcome.uploaded == [picture])
        #expect(Set(store.sentFrom.keys) == [picture])
        #expect(records.record(notes, in: source) == before)
        #expect(outcome.failures.isEmpty)
    }

    @Test func aHeldLocalPickIsLeftOutOfKeptLocal() async throws {
        let path = "Notes/notes.lamp", revision = "\"new\""
        let store = try seeded(path: path, revision: revision)
        let url = try makeFile("ours")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        library.holdBack = { $0 }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "before", revision: "\"old\"")
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: {
                var held = gathered([local(path, url, "ours")])
                held.preferredOver[LampExactID(path)] = revision
                return held
            },
            records: &records
        )
        #expect(library.reconcileCalls == 0)
        #expect(library.asked == [[path]])
        #expect(outcome.changedDuringPass == [path])
        #expect(outcome.keptLocal.isEmpty)
        #expect(outcome.installed.isEmpty)
        #expect(outcome.reconciled.isEmpty)
        #expect(outcome.uploaded.isEmpty)
        #expect(outcome.failures.isEmpty)
    }

    @Test func aHeldMergeRecordsNeitherTheDownloadNorAnAdoption() async throws {
        let path = "Notes/notes.lamp"
        let store = FakeStore()
        store.bodies[bundlePath] = try LampSyncSettingsBundle().encoded()
        store.revisions[bundlePath] = "\"bundle\""
        store.bodies[path] = Data("theirs".utf8)
        store.revisions[path] = "\"new\""
        let url = try makeFile("ours")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        library.reconciled = { _ in [path: url] }
        library.holdBack = { $0 }
        var records = LampSyncFileRecords()
        let before = records
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(path, url, "ours")]) }, records: &records)
        #expect(library.reconcileCalls == 1)
        #expect(library.asked == [[path]])
        #expect(outcome.reconciled.isEmpty)
        #expect(outcome.changedDuringPass == [path])
        #expect(store.sentFrom.isEmpty)
        #expect(records == before)
        #expect(outcome.written?.bundle.manifest.entry(at: path) == nil)
        #expect(outcome.failures.isEmpty)
    }

    @Test func aHeldExportRemembersNoNewOffer() async throws {
        let path = "Notes/notes.lamp"
        let store = try seeded(path: path, revision: "\"new\"")
        let url = try makeFile("kept")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        library.kept = LampSyncKeptExport(file: url, offers: ["row": "new"], alwaysNew: false)
        library.holdBack = { $0 }
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"old\"", digest: "before")
        records.rememberOffers(["row": "old"], at: path, in: source)
        let before = records
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)
        #expect(library.installed == [path])
        #expect(library.asked == [[path]])
        #expect(outcome.reconciled.isEmpty)
        #expect(outcome.changedDuringPass == [path])
        #expect(store.sentFrom.isEmpty)
        #expect(records == before)
        #expect(outcome.failures.isEmpty)
    }

    @Test func aNewRevisionOfOurLastUploadStillPassesTheGate() async throws {
        let path = "Notes/notes.lamp"
        let store = try seeded(path: path, revision: "\"new\"")
        let url = try makeFile("edited")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        library.holdBack = { $0 }
        var records = LampSyncFileRecords()
        let digest = LampSyncContentRevision.digest(for: Data("remote".utf8))
        records.recordInstall(path, in: source, revision: "\"old\"", digest: digest)
        let before = records
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(path, url, "edited")]) }, records: &records)
        #expect(library.reconcileCalls == 0)
        #expect(library.asked == [[path]])
        #expect(outcome.changedDuringPass == [path])
        #expect(store.sentFrom.isEmpty)
        #expect(records == before)
        #expect(outcome.failures.isEmpty)
    }

    @Test func aThrowBeforePublishingStopsEveryUpload() async throws {
        struct Stopped: Error {}
        let path = "Notes/notes.lamp", picture = "WritingMedia/w/d/a.png"
        let store = try seeded(path: path, revision: "\"old\"")
        let url = try makeFile("edited")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        library.holdBack = { _ in throw Stopped() }
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"old\"", digest: "before")
        let before = records
        await #expect(throws: Stopped.self) {
            _ = try await LampSyncBundlePass(
                store: store, library: library, source: source, now: { 2_000 }
            ).run(
                gathering: { gathered([local(path, url, "edited"), local(picture, url, "edited")]) },
                records: &records
            )
        }
        #expect(library.asked == [[path, picture]])
        #expect(!store.operations.contains { $0.hasPrefix("write ") })
        #expect(records == before)
    }

    @Test func anUnchangedLibraryWritesNothingAtAll() async throws {
        let store = try seeded(path: "Translations/KJVs.lamp", revision: "\"kjv-1\"")
        let url = try makeFile("a translation")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            "Translations/KJVs.lamp", in: source,
            digest: LampSyncContentRevision.digest(for: Data("a translation".utf8)),
            revision: "\"kjv-1\""
        )
        records.confirmRecorded(["Translations/KJVs.lamp": "\"kjv-1\""], in: source)

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Translations/KJVs.lamp", url, "a translation")]) },
            records: &records
        )

        #expect(outcome.uploaded.isEmpty)
        #expect(outcome.installed.isEmpty)
        #expect(outcome.failures.isEmpty)
        #expect(
            store.operations.filter { $0.hasPrefix("write ") || $0.hasPrefix("delete ") }.isEmpty,
            "a quiet pass costs reads only, not a rewritten bundle"
        )
    }

    /// Settings and deletion records are taken from the bundle before
    /// anything goes up, so what this client publishes already holds what
    /// came down — the same order the archive pass published in.
    @Test func whatCameDownIsTakenBeforeAnythingGoesUp() async throws {
        let store = FakeStore()
        let url = try makeFile("a translation")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        var receivedAfter: [String] = []

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Translations/KJVs.lamp", url, "a translation")]) },
            records: &records,
            receiving: { _ in receivedAfter = store.operations }
        )

        #expect(
            !receivedAfter.contains("write Translations/KJVs.lamp"),
            "the bundle is read and taken from before a file is published"
        )
    }

    /// This client's own half of the bundle is written inside the pass's
    /// single update, beside the manifest changes, rather than in a write of
    /// its own.
    @Test func whatThisClientContributesTravelsInTheOneUpdate() async throws {
        let store = FakeStore()
        let url = try makeFile("a translation")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Translations/KJVs.lamp", url, "a translation")]) },
            records: &records,
            contributing: { bundle in
                bundle.macSettings = Data("this Mac's settings".utf8)
            }
        )

        let written = try #require(store.bodies[bundlePath])
        let bundle = try LampSyncSettingsBundle.decode(written)
        #expect(bundle.macSettings == Data("this Mac's settings".utf8))
        #expect(bundle.manifest.members.map(\.path) == ["Translations/KJVs.lamp"])
        // The claim plus one update, and no third write of the bundle.
        #expect(store.operations.filter { $0 == "write \(bundlePath)" }.count == 2)
    }

    /// What this client holds is read *after* the bundle's deletion records
    /// have been applied to it. Read before, a pass would publish the very
    /// notes and writings it had just been told were deleted, and the other
    /// device would take them back as new.
    @Test func whatThisClientHoldsIsReadAfterTheDeletionsAreApplied() async throws {
        let store = FakeStore()
        var records = LampSyncFileRecords()
        var order: [String] = []

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: {
                order.append("gathered")
                return gathered([])
            },
            records: &records,
            receiving: { _ in order.append("received") }
        )

        #expect(order == ["received", "gathered"])
    }

    /// A tombstone old enough to forget is dropped — but only once its file
    /// has gone from the server. Pruned while the file still waited for its
    /// reap, the next pass would find a file no manifest knows, adopt it, and
    /// take the deletion back.
    @Test func atombstoneIsKeptWhileItsFileIsStillOnTheServer() async throws {
        let ancient = Int64(1_000)
        let now = ancient + LampSyncLibraryManifest.tombstoneLifetime + 1
        let store = try seeded(
            path: "Translations/old.lamp", revision: "\"old-1\"", deletedAt: ancient
        )
        store.refusedWrites = ["Translations/old.lamp"]  // the reap cannot land
        var records = LampSyncFileRecords()

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { now }
        ).run(gathering: { gathered([]) }, records: &records)

        let bundle = try LampSyncSettingsBundle.decode(try #require(store.bodies[bundlePath]))
        #expect(
            bundle.manifest.tombstones.map(\.path) == ["Translations/old.lamp"],
            "its file is still listed, so forgetting the deletion would resurrect it"
        )
    }

    /// A file changed here whose record lost its revision, as a rename of its
    /// path loses it: the server's copy is fetched to compare, and found to be
    /// what this client last uploaded, so nothing changed there and the copy
    /// here goes up as it is, never merged with its own past. A workspace
    /// document kept by its date would otherwise lose the edit.
    @Test func aChangeHereOverWhatThisClientLastUploadedIsNotMerged() async throws {
        let store = try seeded(path: "Workspaces/Writing/talk/Documents/outline.md", revision: "\"moved\"")
        store.bodies["Workspaces/Writing/talk/Documents/outline.md"] = Data("outline".utf8)
        let url = try makeFile("outline, edited offline")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        var records = LampSyncFileRecords()
        // What this client uploaded before the rename, its revision left at the old path.
        records.sources[source, default: .init()].files["Workspaces/Writing/talk/Documents/outline.md"] =
            .init(uploadedDigest: LampSyncContentRevision.digest(for: Data("outline".utf8)))

        // The Mac asks for an unlisted member's revision itself.
        var held = gathered([local("Workspaces/Writing/talk/Documents/outline.md", url, "outline, edited offline")])
        held.extraListing = ["Workspaces/Writing/talk/Documents/outline.md": "\"moved\""]

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { held }, records: &records)

        #expect(library.reconcileCalls == 0)
        #expect(outcome.uploaded == ["Workspaces/Writing/talk/Documents/outline.md"])
        #expect(store.bodies["Workspaces/Writing/talk/Documents/outline.md"] == Data("outline, edited offline".utf8))
    }

    /// What goes up after a fetch for a merge is conditioned on the copy that
    /// was fetched, not on the listing before it: the server may have moved
    /// on since the listing, and a folder, whose revisions are its bytes', can
    /// even move back to the listed revision with another device's copy.
    @Test func whatGoesUpAfterAFetchIsConditionedOnWhatWasFetched() async throws {
        let path = "Workspaces/Writing/talk/Documents/outline.md"
        let store = try seeded(path: path, revision: "\"listed\"")
        store.bodies[path] = Data("outline".utf8)
        store.revisions[path] = "\"fetched\""
        let url = try makeFile("outline, edited offline")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.sources[source, default: .init()].files[path] =
            .init(uploadedDigest: LampSyncContentRevision.digest(for: Data("outline".utf8)))
        var held = gathered([local(path, url, "outline, edited offline")])
        held.extraListing = [path: "\"listed\""]

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { held }, records: &records)

        // Under the listed revision the server, now at the fetched one, would
        // refuse it.
        #expect(outcome.failures.isEmpty)
        #expect(store.bodies[path] == Data("outline, edited offline".utf8))
    }

    /// The first pass after a move has no records, so the plan calls every
    /// file changed on both sides. Each one is fetched — but a file whose
    /// bytes turn out to be the ones this client already holds is recorded
    /// and left alone, not reinstalled. Without this a library's worth of
    /// modules is rebuilt having just been proved identical, and nothing is
    /// recorded, so the next pass does it again.
    @Test func afileWhoseBytesAlreadyMatchIsRecordedRatherThanReinstalled() async throws {
        let store = try seeded(path: "Translations/KJVs.lamp", revision: "\"kjv-1\"")
        // The server's copy is the same bytes this Mac holds.
        store.bodies["Translations/KJVs.lamp"] = Data("a translation".utf8)
        let url = try makeFile("a translation")
        defer { try? FileManager.default.removeItem(at: url) }
        let library = StubLibrary()
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Translations/KJVs.lamp", url, "a translation")]) },
            records: &records
        )

        #expect(outcome.alreadyInStep == ["Translations/KJVs.lamp"])
        #expect(outcome.reconciled.isEmpty)
        #expect(library.installed.isEmpty, "nothing to install: it is already these bytes")
        #expect(library.reconcileCalls == 0)
        #expect(outcome.uploaded.isEmpty, "and nothing to send back")

        // Recorded as what it is — these bytes, that revision — so the next
        // pass has nothing to do rather than proving it all again.
        let record = try #require(records.record("Translations/KJVs.lamp", in: source))
        #expect(record.uploadedDigest == LampSyncContentRevision.digest(for: Data("a translation".utf8)))
        #expect(record.installedRevision == "\"kjv-1\"")
        #expect(record.pendingRevision == nil)
    }

    /// A server that answers a PUT without an ETag used to leave this client
    /// with no revision for a file it had just written. The next pass found
    /// one in the listing where it had recorded none, read that as the other
    /// side having changed the file, and downloaded its own upload back —
    /// 601 of them on the real library, the pass after the workspaces went
    /// up. The same nil made media offer `.ifAbsent` for ever against a file
    /// that was plainly there.
    @Test func afileUploadedToASilentServerIsStillRecordedWithARevision() async throws {
        let store = FakeStore()
        store.namesRevisionOnWrite = false
        let url = try makeFile("a workspace document")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        let path = "Workspaces/Devotionals/talk/Documents/outline.md"

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local(path, url, "a workspace document")]) },
            records: &records
        )

        let record = try #require(records.record(path, in: source))
        #expect(
            record.effectiveRevision != nil,
            "without a revision the next pass takes this file's own upload back down"
        )

        // And the next pass, finding the listing agrees with what it
        // recorded, has nothing to do at all.
        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(
            gathering: { gathered([local(path, url, "a workspace document")]) },
            records: &records
        )
        #expect(second.installed.isEmpty, "it must not download what it just sent")
        #expect(second.uploaded.isEmpty)
        #expect(second.reconciled.isEmpty)
    }

    /// A module taken from the server is not sent straight back.
    ///
    /// Installing used to clear this client's record of what it had in common
    /// with the server, so the next pass found no record of having sent the
    /// file, called it changed, and published a commentary it had just
    /// downloaded — which every other device then reinstalled.
    @Test func amoduleJustInstalledIsNotPublishedAgain() async throws {
        let store = try seeded(path: "Commentaries/NIC.lamp", revision: "\"nic-2\"")
        store.bodies["Commentaries/NIC.lamp"] = Data("the newer commentary".utf8)
        let url = try makeFile("the older commentary")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            "Commentaries/NIC.lamp", in: source,
            digest: LampSyncContentRevision.digest(for: Data("the older commentary".utf8)),
            revision: "\"nic-1\""
        )
        records.confirmRecorded(["Commentaries/NIC.lamp": "\"nic-1\""], in: source)

        let first = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Commentaries/NIC.lamp", url, "the older commentary")]) },
            records: &records
        )
        #expect(first.installed == ["Commentaries/NIC.lamp"], "the server's copy had moved on")

        // The library now holds what came down. Nothing to send.
        let installed = try makeFile("the newer commentary")
        defer { try? FileManager.default.removeItem(at: installed) }
        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(
            gathering: {
                gathered([local("Commentaries/NIC.lamp", installed, "the newer commentary")])
            },
            records: &records
        )
        #expect(second.uploaded.isEmpty, "it must not publish what it just installed")
        #expect(second.installed.isEmpty)
    }

    /// Content a client holds but not as a file at that path.
    ///
    /// An editable collection is merged *into* the library, so a highlight
    /// set with nothing in it exports to nothing and leaves no file at its
    /// path. The plan downloads any member with no local copy, so the Mac
    /// fetched and installed the same highlights module on every pass — the
    /// last thing left stuck on the real library.
    @Test func amemberHeldWithoutAFileIsNotFetchedAgain() async throws {
        let store = try seeded(path: "Highlights/esvs-highlights.lamp", revision: "\"hl-1\"")
        var records = LampSyncFileRecords()
        var passLibrary = StubLibrary()

        // First pass: nothing local, nothing recorded, so it comes down.
        let first = try await LampSyncBundlePass(
            store: store, library: passLibrary, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)
        #expect(first.installed == ["Highlights/esvs-highlights.lamp"])

        // Second pass: still no file to export, but the library holds it.
        passLibrary = StubLibrary()
        var held = LampSyncBundlePass.Gathered()
        held.heldWithoutAFile = ["Highlights/esvs-highlights.lamp"]
        let second = try await LampSyncBundlePass(
            store: store, library: passLibrary, source: source, now: { 3_000 }
        ).run(gathering: { held }, records: &records)

        #expect(second.installed.isEmpty, "it was taken once; taking it again changes nothing")
        #expect(second.uploaded.isEmpty)
        #expect(passLibrary.installed.isEmpty)
    }

    /// And a claim with nothing behind it is ignored: only a path this client
    /// has actually taken counts as held.
    @Test func claimingToHoldSomethingNeverTakenIsIgnored() async throws {
        let store = try seeded(path: "Highlights/esvs-highlights.lamp", revision: "\"hl-1\"")
        var records = LampSyncFileRecords()
        var held = LampSyncBundlePass.Gathered()
        held.heldWithoutAFile = ["Highlights/esvs-highlights.lamp"]

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { held }, records: &records)

        #expect(
            outcome.installed == ["Highlights/esvs-highlights.lamp"],
            "nothing recorded means nothing held, whatever the caller says"
        )
    }

    /// Two clients encode identically-valued content differently, so after
    /// taking an editable collection from the other device this client's own
    /// export is *different bytes*. Recording the downloaded digest therefore
    /// makes the next pass call the file changed and publish — and the other
    /// device does the same with what it receives, so the two trade
    /// encodings for ever while the content never moves.
    @Test func takingAnEditableCollectionDoesNotStartAnExchangeOfEncodings() async throws {
        let store = try seeded(path: "Notes/notes.lamp", revision: "\"notes-2\"")
        store.bodies["Notes/notes.lamp"] = Data("the other device's encoding".utf8)
        let mine = try makeFile("my own encoding")
        defer { try? FileManager.default.removeItem(at: mine) }
        let library = StubLibrary()
        // What this client holds once it has merged and re-exported: its own
        // spelling of the same content, not the bytes that arrived.
        library.heldAfterInstall = LampSyncContentRevision.digest(
            for: Data("my own encoding".utf8)
        )
        // Unchanged here since this client last published, so the other
        // device's write is simply taken rather than merged.
        var records = LampSyncFileRecords()
        records.recordUpload(
            "Notes/notes.lamp", in: source,
            digest: LampSyncContentRevision.digest(for: Data("my own encoding".utf8)),
            revision: "\"notes-1\""
        )
        records.confirmRecorded(["Notes/notes.lamp": "\"notes-1\""], in: source)

        let first = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Notes/notes.lamp", mine, "my own encoding")]) },
            records: &records
        )
        #expect(first.installed == ["Notes/notes.lamp"])

        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(
            gathering: { gathered([local("Notes/notes.lamp", mine, "my own encoding")]) },
            records: &records
        )
        #expect(
            second.uploaded.isEmpty,
            "its own encoding of what it just took is not a change worth publishing"
        )
        #expect(second.installed.isEmpty)
    }

    /// A picture goes up before the writing that names it, so the writing
    /// never lands on another device pointing at something not yet there.
    /// True today only because `DevotionalMedia` sorts before `Devotionals`.
    @Test func mediaIsPublishedBeforeTheModulesThatNameIt() async throws {
        let store = FakeStore()
        let url = try makeFile("bytes")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: {
                gathered([
                    local("Writing/writing.lamp", url, "bytes"),
                    local("WritingMedia/writing/w1/a.jpg", url, "bytes"),
                    local("Translations/KJVs.lamp", url, "bytes"),
                ])
            },
            records: &records
        )

        let writes = store.operations.filter { $0.hasPrefix("write ") }
        let picture = try #require(writes.firstIndex(of: "write WritingMedia/writing/w1/a.jpg"))
        let writing = try #require(writes.firstIndex(of: "write Writing/writing.lamp"))
        #expect(picture < writing)
    }

    // MARK: - What the phone needed of a shared engine

    private var immediate: LampSyncConditionalWrite.Patience { .immediate }
    private var slow: LampSyncConditionalWrite.Patience {
        .init(confirm: Array(repeating: .zero, count: 5), retry: [.zero])
    }

    @Test func aCanonicalTwinAtAnotherSourceDoesNotAgreeToDeletion() async throws {
        let path = "Notes/caf\u{e9}.lamp"
        let twin = "Notes/cafe\u{301}.lamp"
        let store = try seeded(path: path, revision: "r1", deletedAt: 5_000)
        let url = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = local(path, url, "mine")
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "r1", digest: "old")
        records.recordInstall(twin, in: "other", revision: "r2", digest: file.digest)
        let library = StubLibrary()
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 6_000 }
        ).run(gathering: { gathered([file]) }, records: &records, patience: immediate)

        #expect(outcome.deletedLocally == [path])
        #expect(library.moduleExportAgreed == false)
    }

    @Test func aGatheredCanonicalTwinDoesNotAgreeToDeletion() async throws {
        let path = "Notes/caf\u{e9}.lamp"
        let twin = "Notes/cafe\u{301}.lamp"
        let store = try seeded(path: path, revision: "r1", deletedAt: 5_000)
        let url = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = local(twin, url, "mine")
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "r1", digest: file.digest)
        let library = StubLibrary()
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 6_000 }
        ).run(gathering: { gathered([file]) }, records: &records, patience: immediate)

        #expect(outcome.deletedLocally.map { LampExactID($0) } == [LampExactID(path)])
        #expect(library.moduleExportAgreed == false)
    }

    /// R9. A highlight set saved here after another device deleted it
    /// survives the deletion and goes back up; saved before it, it goes.
    /// Without the save time the plan cannot tell, and deleted the later edit.
    @Test func aCollectionSavedHereAfterItsDeletionSurvivesIt() async throws {
        for (savedAt, survives) in [(Int64(5_001), true), (Int64(4_999), false)] {
            let path = "Highlights/set-1.lamp"
            let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 5_000)
            store.bodies[path] = nil
            store.revisions[path] = nil
            let url = try makeFile("mine")
            defer { try? FileManager.default.removeItem(at: url) }
            var records = LampSyncFileRecords()
            records.recordUpload(path, in: source, digest: "old", revision: "\"n1\"")
            records.confirmRecorded([path: "\"n1\""], in: source)
            let library = StubLibrary()
            var held = gathered([local(path, url, "mine")])
            held.savedAt = [path: savedAt]

            let outcome = try await LampSyncBundlePass(
                store: store, library: library, source: source, now: { 6_000 }
            ).run(gathering: { held }, records: &records, patience: immediate)

            #expect(library.deleted.isEmpty == survives, "saved at \(savedAt)")
            #expect(outcome.uploaded.contains(path) == survives, "saved at \(savedAt)")
        }
    }

    /// The notes collection is one file holding every note, which no library
    /// deletes. A tombstone some older client recorded for it — as the phone's
    /// old Delete button did for the writing collection — even one later than
    /// the last save here, is neither carried out nor reaped, and reports no
    /// failure: the copy goes back up, which supersedes it. Such a tombstone
    /// heals on the next pass, without anyone being told.
    @Test func theNotesCollectionSurvivesEveryTombstone() async throws {
        let path = "Notes/notes.lamp"
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 5_000)
        let url = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "old", revision: "\"n1\"")
        records.confirmRecorded([path: "\"n1\""], in: source)
        let library = StubLibrary()
        var held = gathered([local(path, url, "mine")])
        held.savedAt = [path: 4_999]

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 6_000 }
        ).run(gathering: { held }, records: &records, patience: immediate)

        #expect(library.deleted.isEmpty)
        #expect(outcome.reaped.isEmpty)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.uploaded.contains(path))
    }

    /// A tombstone dated by a clock running far ahead. A write that survives
    /// it is recorded after it, so the path is a member again and the next
    /// pass is quiet. Recorded at this pass's own time, the write would land
    /// under the tombstone, and the copy would go up again on every pass until
    /// the clocks met.
    @Test func aWriteSupersedesATombstoneFromAFastClock() async throws {
        // A collection no library deletes, and a highlight set whose save
        // time came from the faster clock that deleted it.
        let cases: [(path: String, savedAt: Int64?)] = [
            ("Notes/notes.lamp", nil),
            (try LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: "set-1"), 9_500_000),
        ]
        for (path, savedAt) in cases {
            let store = try seeded(path: path, revision: "\"r1\"", deletedAt: 9_000_000)
            let url = try makeFile("mine")
            defer { try? FileManager.default.removeItem(at: url) }
            var records = LampSyncFileRecords()
            records.recordUpload(path, in: source, digest: "old", revision: "\"r1\"")
            records.confirmRecorded([path: "\"r1\""], in: source)
            var held = gathered([local(path, url, "mine")])
            if let savedAt { held.savedAt = [path: savedAt] }
            let pass = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 6_000 })

            let first = try await pass.run(gathering: { held }, records: &records, patience: immediate)
            let written = try #require(store.bodies[bundlePath])
            let entry = try #require(LampSyncSettingsBundle.decode(written).manifest.entry(at: path))
            #expect(first.uploaded == [path], "\(path)")
            #expect(entry.isMember, "\(path): the write is recorded after the tombstone")

            let second = try await pass.run(gathering: { held }, records: &records, patience: immediate)
            #expect(second.uploaded.isEmpty, "\(path): and nothing goes up again")
        }
    }

    /// A workspace file is staged by `install` and taken in by
    /// `finishInstalling`, which can stop partway. Recorded only once that
    /// succeeds, a failed import leaves the old record over the old copy, so
    /// the next pass takes the file again. Recorded when staged, the record
    /// would name the new revision over the old copy, and the next pass would
    /// send that copy back over the other device's.
    @Test func aWorkspaceFileIsRecordedOnlyOnceTakenIn() async throws {
        let path = "Workspaces/Sermons/Documents/easter.md"
        let store = try seeded(path: path, revision: "\"w2\"")
        let url = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: LampSyncContentRevision.digest(for: Data("mine".utf8)),
                             revision: "\"w1\"")
        records.confirmRecorded([path: "\"w1\""], in: source)
        var held = gathered([local(path, url, "mine")])
        held.extraListing = [path: "\"w2\""]
        let library = StubLibrary()
        library.finishFails = true

        let failed = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { held }, records: &records, patience: immediate)
        #expect(library.installed == [path])
        #expect(failed.installed.isEmpty)
        #expect(failed.failures.count == 1)

        library.finishFails = false
        let next = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { held }, records: &records, patience: immediate)
        #expect(next.uploaded.isEmpty, "the old copy never goes back up")
        #expect(next.installed == [path])
    }

    /// A file the person edits while the pass is taking the other device's
    /// copy is not installed over: the pass left it, and the next one, seeing
    /// both sides changed, merges rather than losing the edit.
    @Test func anEditMadeDuringThePassIsNotInstalledOver() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r2\"")
        let url = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: LampSyncContentRevision.digest(for: Data("mine".utf8)),
                             revision: "\"r1\"")
        records.confirmRecorded([path: "\"r1\""], in: source)
        store.beforeRead = { read, _ in
            if read == path { try? Data("edited during the pass".utf8).write(to: url) }
        }
        let library = StubLibrary()

        let first = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { gathered([local(path, url, "mine")]) }, records: &records, patience: immediate)

        #expect(library.installed.isEmpty)
        #expect(first.changedDuringPass == [path])
        #expect(first.failures.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8) == "edited during the pass")

        store.beforeRead = nil
        _ = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { gathered([local(path, url, "edited during the pass")]) },
                 records: &records, patience: immediate)
        #expect(library.reconcileCalls == 1)
        #expect(library.installed.isEmpty)
    }

    /// A local file rewritten after the pass gathered it is published as it
    /// now stands, and recorded under *that* digest.
    ///
    /// The pass used to reuse the digest from the gather for any path whose
    /// URL it had been handed, while sending whatever the file held by then.
    /// That records one thing and sends another, and a later revert to the
    /// recorded bytes then reads as already synced and is never published.
    /// `Documentation/decisions/0009`.
    @Test func aFileRewrittenBeforeTheUploadIsRecordedAsItWasSent() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("as gathered")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let library = StubLibrary()
        // Where the Mac compacts: after the plan, before the publish.
        library.onFinish = { try? Data("as sent".utf8).write(to: url) }

        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { gathered([local(path, url, "as gathered")]) },
                 records: &records, patience: immediate)

        #expect(outcome.uploaded == [path])
        #expect(outcome.failures.isEmpty)
        #expect(store.bodies[path] == Data("as sent".utf8), "the bytes that went up")
        #expect(
            records.record(path, in: source)?.uploadedDigest
                == LampSyncContentRevision.digest(for: Data("as sent".utf8)),
            "recorded as what was sent, not as what was gathered"
        )
    }

    /// An upload is sent from a copy of the file, not from the file.
    ///
    /// Hashing the live path and then letting the store open it again leaves
    /// the two reads free to see different bytes: a file that went A, B, A
    /// across the hash, the PUT and the read-back confirmation would send A
    /// and record B. One copy, hashed and sent and confirmed, is the only
    /// way the recorded digest is a statement about what went up.
    /// `Documentation/decisions/0009`.
    @Test func anUploadIsSentFromACopyOfTheFile() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("the local copy")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)

        let outcome = try await LampSyncBundlePass(store: store, library: StubLibrary(), source: source)
            .run(gathering: { gathered([local(path, url, "the local copy")]) },
                 records: &records, patience: immediate)

        #expect(outcome.uploaded == [path])
        let sentFrom = try #require(store.sentFrom[path])
        #expect(sentFrom != url, "sent from a copy, not from the candidate's own path")
        #expect(
            LaunchSweep.entry(holding: sentFrom).lastPathComponent.hasPrefix(LampSyncScratchFile.prefix),
            "and the copy is a scratch file"
        )
        #expect(store.bodies[path] == Data("the local copy".utf8))
        // The copy does not outlive the upload, nor does its folder.
        #expect(!FileManager.default.fileExists(atPath: LaunchSweep.entry(holding: sentFrom).path))
    }

    // MARK: The phone's launch sweep

    /// A file being sent is not swept from under the upload, even when it is
    /// dated before this launch (`LampSyncScratchFile`).
    ///
    /// The copy an upload is sent from is a clone where the volume can make
    /// one, which keeps the file's date, and a byte copy where it cannot,
    /// which is dated now (`0012`). So the hook dates the copy before the
    /// launch itself and then sweeps, and the race is the same on either
    /// path. That a clone keeps the date is checked apart, and only where
    /// the volume clones.
    @Test func anOldFileGoesUpWhileTheLaunchSweepRuns() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("the local copy")
        defer { try? FileManager.default.removeItem(at: url) }
        try LaunchSweep.backdate(url)
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let launch = LaunchSweep.launch()
        #if canImport(Darwin)
        let clones = try FileManager.default.temporaryDirectory
            .resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning == true
        #else
        // Linux's Foundation has no clones to ask about, and copies bytes.
        let clones = false
        #endif
        var sentAnOldFile = false
        var swept = false
        store.beforeSend = { sent in
            sentAnOldFile = LaunchSweep.isDated(sent, before: launch)
            do {
                try LaunchSweep.backdate(sent)
                swept = try LaunchSweep.takes(entryHolding: sent, launchedAt: launch)
            } catch {
                Issue.record("could not sweep the file sent: \(error)")
            }
        }

        let outcome = try await LampSyncBundlePass(store: store, library: StubLibrary(), source: source)
            .run(gathering: { gathered([local(path, url, "the local copy")]) },
                 records: &records, patience: immediate)

        if clones {
            #expect(sentAnOldFile, "a clone keeps the date of the file it copies")
        }
        #expect(!swept)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.uploaded == [path])
        #expect(store.bodies[path] == Data("the local copy".utf8))
    }

    /// A download from a store that keeps the date of what it read is
    /// installed while the phone's launch sweep runs.
    @Test func anOldDownloadIsInstalledWhileTheLaunchSweepRuns() async throws {
        let path = "Translations/ESV.lamp"
        let store = try seeded(path: path, revision: "\"esv-1\"")
        store.datesReads = LaunchSweep.oldDate
        let library = StubLibrary()
        let launch = LaunchSweep.launch()
        var installedAnOldFile = false
        var swept = false
        var arrived: Data?
        library.onInstall = { _, url in
            installedAnOldFile = LaunchSweep.isDated(url, before: launch)
            swept = (try? LaunchSweep.takes(entryHolding: url, launchedAt: launch)) ?? true
            arrived = try? Data(contentsOf: url)
        }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(installedAnOldFile, "the file installed from keeps the date the store gave it")
        #expect(!swept)
        #expect(arrived == Data("remote".utf8))
        #expect(outcome.failures.isEmpty)
        #expect(library.installed == [path])
    }

    /// The copies fetched for a merge are all held until the library has
    /// merged them, and the phone's launch sweep takes none of them.
    @Test func oldCopiesFetchedForAMergeAreNotSweptBeforeItRuns() async throws {
        let store = try seeded(path: "Notes/notes.lamp", revision: "\"notes-2\"")
        store.datesReads = LaunchSweep.oldDate
        let stale = try makeFile("mine, before merging")
        let merged = try makeFile("mine and theirs")
        defer {
            try? FileManager.default.removeItem(at: stale)
            try? FileManager.default.removeItem(at: merged)
        }
        let library = StubLibrary()
        let launch = LaunchSweep.launch()
        var fetchedOldFiles = false
        var swept = false
        var arrived: [String: Data] = [:]
        library.reconciled = { downloaded in
            for (path, url) in downloaded {
                fetchedOldFiles = LaunchSweep.isDated(url, before: launch)
                swept = swept || ((try? LaunchSweep.takes(entryHolding: url, launchedAt: launch)) ?? true)
                arrived[path] = try? Data(contentsOf: url)
            }
            return ["Notes/notes.lamp": merged]
        }
        var records = LampSyncFileRecords()
        records.recordUpload(
            "Notes/notes.lamp", in: source, digest: "an older digest", revision: "\"notes-1\""
        )

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local("Notes/notes.lamp", stale, "mine, before merging")]) },
            records: &records
        )

        #expect(fetchedOldFiles, "the copies fetched keep the date the store gave them")
        #expect(!swept)
        #expect(arrived == ["Notes/notes.lamp": Data("remote".utf8)])
        #expect(outcome.reconciled == ["Notes/notes.lamp"])
        #expect(outcome.failures.isEmpty)
    }

    /// A local file the gather could not read is **not** downloaded over.
    ///
    /// Leaving it out of the plan's locals is what "this client does not hold
    /// it" looks like, so the plan fetched the server's copy and the install
    /// wrote it over the file — a module whose permissions were wrong, or one
    /// symlinked to a disk that was not mounted, replaced by whatever the
    /// server had, with nothing said. No hostile process and no race.
    /// `Documentation/decisions/0013`.
    @Test func aFileTheGatherCouldNotReadIsNotDownloadedOver() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        // A directory where the file should be, rather than a file with its
        // permissions taken away: mode 000 does not stop root opening it, and
        // the suite is run as root often enough that the test would then
        // describe a readable candidate and never reach the pass.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-pass-\(UUID().uuidString).lamp")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("the local copy".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let described = LampSyncLocalFiles.describe([
            LampSyncLocalFiles.Candidate(path: path, kind: .deck, url: url),
        ])
        #expect(described.files.isEmpty)
        let refused = try #require(described.unreadable.first)

        let library = StubLibrary()
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: {
                var result = LampSyncBundlePass.Gathered()
                result.local = described.files
                // What an app hands over for what it could not read.
                result.refused = [refused.path: refused.reason]
                return result
            }, records: &records, patience: immediate)

        #expect(library.installed.isEmpty, "the file is left alone")
        #expect(outcome.installed.isEmpty)
        #expect(outcome.failures == ["\(path): \(refused.reason)"], "and the person is told")
        // Nothing is lost on the server, and the record is untouched, so the
        // next pass takes it once the file can be read again.
        #expect(store.bodies[path] == Data("remote".utf8))
        #expect(records.record(path, in: source)?.effectiveRevision == "\"r1\"")
    }

    /// Two server files differing only in case are both left, and both named.
    ///
    /// Taking both writes one over the other on a receiver whose volume folds
    /// case, and recording both acknowledges a file this device threw away —
    /// after which the next pass finds the discarded one missing, takes it
    /// over the other, and acknowledges that one instead. The two spellings
    /// trade places for ever, each pass claiming a file it has just lost.
    /// `Documentation/decisions/0013`.
    @Test func twoServerFilesDifferingOnlyInCaseAreBothLeftAlone() async throws {
        let lower = try LampSyncFolderLayout.deckPath(deckID: "guide")
        let upper = try LampSyncFolderLayout.deckPath(deckID: "Guide")
        #expect(lower != upper)
        var manifest = LampSyncLibraryManifest()
        manifest = try manifest.recordingWrite(lower, revision: "\"r1\"", replacing: nil, at: 1_000)
        manifest = try manifest.recordingWrite(upper, revision: "\"r2\"", replacing: nil, at: 1_000)
        var bundle = LampSyncSettingsBundle()
        bundle.manifest = manifest
        let store = FakeStore()
        store.bodies[bundlePath] = try bundle.encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        for (path, revision) in [(lower, "\"r1\""), (upper, "\"r2\"")] {
            store.bodies[path] = Data("remote".utf8)
            store.revisions[path] = revision
        }
        store.operations.removeAll()
        var records = LampSyncFileRecords()

        let library = StubLibrary()
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { LampSyncBundlePass.Gathered() }, records: &records, patience: immediate)

        #expect(library.installed.isEmpty, "neither is taken")
        #expect(outcome.installed.isEmpty)
        #expect(outcome.failures.count == 2, "and both are named: \(outcome.failures)")
        #expect(outcome.failures.allSatisfy { $0.contains("differs from it only in case") })
        // Nothing recorded for either, so nothing to unwind once the person
        // renames one of them.
        #expect(records.record(lower, in: source) == nil)
        #expect(records.record(upper, in: source) == nil)
    }

    @Test(arguments: [true, false])
    func aFailedInstallOverAnotherSpellingCannotBecomeARefusal(hasFile: Bool) async throws {
        let path = "Books/study.lamp"
        let other = "Books/Study.lamp"
        let store = try seeded(path: path, revision: "remote")
        let library = StubLibrary()
        library.onInstall = { _, _ in throw CocoaError(.fileReadCorruptFile) }
        let url = try makeFile("local")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source).run(
            gathering: {
                var files = gathered(hasFile ? [local(other, url, "local")] : [])
                if !hasFile { files.heldWithoutAFile = [other] }
                return files
            }, records: &records
        )
        #expect(outcome.failures.first?.hasPrefix(path) == true)
        #expect(outcome.failedInstalls.isEmpty)
    }

    /// Refusing a file also refuses the other spellings of its name.
    ///
    /// A library on a case-insensitive volume has one file for
    /// `easter.lampdeck` and `Easter.lampdeck`. Refusing only the spelling the
    /// gather saw left the pass free to download the other one — and the
    /// install removes the destination before it copies, so the very file
    /// that was refused is replaced. `Documentation/decisions/0013`.
    @Test func refusingAFileRefusesItsOtherSpellings() async throws {
        let refused = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let variant = try LampSyncFolderLayout.deckPath(deckID: "Easter")
        #expect(refused != variant)
        let store = try seeded(path: variant, revision: "\"r1\"")
        var records = LampSyncFileRecords()

        let library = StubLibrary()
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: {
                var result = LampSyncBundlePass.Gathered()
                result.refused = [refused: "its file could not be read"]
                return result
            }, records: &records, patience: immediate)

        #expect(library.installed.isEmpty, "the other spelling is not fetched over it")
        #expect(outcome.installed.isEmpty)
        #expect(outcome.failures == ["\(refused): its file could not be read"])
    }

    /// A candidate that has become a symbolic link is not published, and
    /// nothing it points at goes up.
    ///
    /// A candidate may name a live file in the library rather than a copy, so
    /// a path can be a regular file when it is offered and a link by the time
    /// it is sent. `copyItem` copies the link, not the bytes, so the copy has
    /// to be checked — and checking the copy rather than the source is what
    /// makes it unraceable. `Documentation/decisions/0011`.
    @Test func aCandidateThatBecameASymlinkIsNotPublished() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("the local copy")
        defer { try? FileManager.default.removeItem(at: url) }
        let outside = try makeFile("not for the server")
        defer { try? FileManager.default.removeItem(at: outside) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let library = StubLibrary()
        // After the plan, before the publish.
        library.onFinish = {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: outside)
        }

        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { gathered([local(path, url, "the local copy")]) },
                 records: &records, patience: immediate)

        #expect(outcome.uploaded.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(store.bodies[path] == Data("remote".utf8), "the server is untouched")
        for (_, sent) in store.sentFrom {
            #expect((try? Data(contentsOf: sent)) != Data("not for the server".utf8))
        }
    }

    /// A revision compaction removes mid-pass is reported as changed, not as
    /// a failure, even though it said it was fixed at its path.
    ///
    /// Compaction writes a merged revision and deletes the ones it replaces,
    /// and it runs inside the pass. The first version of the identity check
    /// ran before the copy and read a failed `stat` as "a different file",
    /// so ordinary compaction turned into a sync error the writer would see.
    /// `Documentation/decisions/0011`.
    @Test func aFixedFileCompactionRemovedIsChangedAndNotAFailure() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("the gathered revision")
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let library = StubLibrary()
        library.onFinish = { try? FileManager.default.removeItem(at: url) }

        let gathered = LampSyncLocalFiles.describe([
            LampSyncLocalFiles.Candidate(
                path: path, kind: .workspaceFile, url: url, isFixedAtItsPath: true
            ),
        ])
        #expect(gathered.files.first?.isFixedAtItsPath == true)
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: {
                var result = LampSyncBundlePass.Gathered()
                result.local = gathered.files
                return result
            }, records: &records, patience: immediate)

        #expect(outcome.changedDuringPass == [path])
        #expect(outcome.failures.isEmpty)
        #expect(outcome.uploaded.isEmpty)
    }

    /// A fixed file relinked to a new inode with the same bytes is still
    /// published.
    ///
    /// This is what a pass does to its own context files: consolidating the
    /// shared object store links the object over the workspace path, so the
    /// inode moves and the bytes do not. Comparing the file's identity
    /// refused those uploads and reported a failure the pass had caused
    /// itself; comparing the bytes is the question actually being asked.
    @Test func aFixedFileRelinkedWithTheSameBytesIsStillPublished() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("as gathered")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let library = StubLibrary()
        // Relinked: a new inode at the same path, holding the same bytes, as
        // consolidation does.
        library.onFinish = {
            let shared = url.deletingLastPathComponent()
                .appendingPathComponent("object-\(UUID().uuidString)")
            try? Data("as gathered".utf8).write(to: shared)
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.linkItem(at: shared, to: url)
        }

        let gathered = LampSyncLocalFiles.describe([
            LampSyncLocalFiles.Candidate(
                path: path, kind: .workspaceFile, url: url, isFixedAtItsPath: true
            ),
        ])
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: {
                var result = LampSyncBundlePass.Gathered()
                result.local = gathered.files
                return result
            }, records: &records, patience: immediate)

        #expect(outcome.failures.isEmpty)
        #expect(outcome.uploaded == [path])
        #expect(store.bodies[path] == Data("as gathered".utf8))
    }

    /// A file whose *directory* was replaced by a link after the gather is
    /// not published, where the app said that file was fixed at its path.
    ///
    /// The leaf check cannot see this: `copyItem` resolves the directories on
    /// the way, so the copy is an ordinary file holding bytes from outside
    /// the library. What catches it is that the identity moved — a different
    /// inode on the way to a different file — which a pass may only insist
    /// on for a file the app said nothing rewrites where it sits.
    /// `Documentation/decisions/0011`.
    @Test func aPathWhoseDirectoryBecameALinkIsNotPublished() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-pass-\(UUID().uuidString)")
        let inside = root.appendingPathComponent("context", isDirectory: true)
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        for directory in [inside, elsewhere] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let url = inside.appendingPathComponent("passage.md")
        try Data("the gathered bytes".utf8).write(to: url)
        try Data("not for the server".utf8)
            .write(to: elsewhere.appendingPathComponent("passage.md"))

        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let library = StubLibrary()
        // After the plan, before the publish: the directory, not the file.
        library.onFinish = {
            try? FileManager.default.removeItem(at: inside)
            try? FileManager.default.createSymbolicLink(at: inside, withDestinationURL: elsewhere)
        }

        let gathered = LampSyncLocalFiles.describe([
            LampSyncLocalFiles.Candidate(
                path: path, kind: .workspaceFile, url: url, isFixedAtItsPath: true
            ),
        ])
        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: {
                var result = LampSyncBundlePass.Gathered()
                result.local = gathered.files
                return result
            }, records: &records, patience: immediate)

        #expect(outcome.uploaded.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(store.bodies[path] == Data("remote".utf8), "the server is untouched")
        for (_, sent) in store.sentFrom {
            #expect((try? Data(contentsOf: sent)) != Data("not for the server".utf8))
        }
    }

    /// A local file gone by the time the pass would publish it is not a
    /// failure: nothing is sent and nothing recorded, and the next pass
    /// publishes whatever replaced it.
    ///
    /// Compaction does exactly this — it writes a merged revision and
    /// deletes the two it replaces — so a pass that reported a failure here
    /// would report one on any pass that imported a workspace.
    @Test func aFileDeletedBeforeTheUploadIsNotAFailure() async throws {
        let path = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let store = try seeded(path: path, revision: "\"r1\"")
        let url = try makeFile("as gathered")
        var records = LampSyncFileRecords()
        records.recordUpload(
            path, in: source,
            digest: LampSyncContentRevision.digest(for: Data("remote".utf8)),
            revision: "\"r1\""
        )
        records.confirmRecorded([path: "\"r1\""], in: source)
        let library = StubLibrary()
        library.onFinish = { try? FileManager.default.removeItem(at: url) }

        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { gathered([local(path, url, "as gathered")]) },
                 records: &records, patience: immediate)

        #expect(outcome.changedDuringPass == [path])
        #expect(outcome.failures.isEmpty)
        #expect(outcome.uploaded.isEmpty)
        #expect(store.bodies[path] == Data("remote".utf8), "the server is untouched")
        #expect(
            records.record(path, in: source)?.uploadedDigest
                == LampSyncContentRevision.digest(for: Data("remote".utf8)),
            "and nothing new is recorded against it"
        )
    }

    /// A copy the person edits after the pass planned to delete it is not
    /// deleted: the edit came after the deletion, which the next pass, given
    /// its save time, keeps.
    @Test func aCopyEditedDuringThePassIsNotDeleted() async throws {
        let deck = try LampSyncFolderLayout.deckPath(deckID: "easter")
        let other = try LampSyncFolderLayout.modulePath(kind: .translations, moduleID: "kjv")
        var manifest = LampSyncLibraryManifest()
        manifest = try manifest.recordingWrite(deck, revision: "\"d1\"", replacing: nil, at: 1_000)
        manifest = try manifest.removing(deck, at: 5_000, revision: "\"d1\"")
        manifest = try manifest.recordingWrite(other, revision: "\"k2\"", replacing: nil, at: 1_000)
        var bundle = LampSyncSettingsBundle()
        bundle.manifest = manifest
        let store = FakeStore()
        store.bodies[bundlePath] = try bundle.encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        store.bodies[deck] = Data("theirs".utf8)
        store.revisions[deck] = "\"d1\""
        store.bodies[other] = Data("remote".utf8)
        store.revisions[other] = "\"k2\""
        let url = try makeFile("mine")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(deck, in: source, digest: LampSyncContentRevision.digest(for: Data("mine".utf8)),
                             revision: "\"d1\"")
        records.confirmRecorded([deck: "\"d1\""], in: source)
        let agreed = try #require(records.record(deck, in: source))
        // Taking the other module comes first; the person saves the deck then.
        store.beforeRead = { read, _ in
            if read == other { try? Data("edited during the pass".utf8).write(to: url) }
        }
        let library = StubLibrary()
        var held = gathered([local(deck, url, "mine")])
        held.savedAt = [deck: 4_000]

        let outcome = try await LampSyncBundlePass(store: store, library: library, source: source)
            .run(gathering: { held }, records: &records, patience: immediate)

        #expect(library.installed == [other])
        #expect(library.deleted.isEmpty)
        #expect(outcome.changedDuringPass == [deck])
        #expect(outcome.reaped == [deck])
        #expect(records.record(deck, in: source) == agreed)
        #expect(outcome.failures.isEmpty)
    }

    /// R2 (a). A client that plans only modules and media leaves a deck it
    /// does not hold alone: not fetched, not recorded.
    @Test func whatAClientDoesNotPlanIsLeftAlone() async throws {
        let deck = "Workspaces/Presentations/easter.lampdeck"
        let store = FakeStore()
        store.bodies[deck] = Data("deck".utf8)
        store.revisions[deck] = "\"d1\""
        var records = LampSyncFileRecords()
        let library = StubLibrary()
        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([]) }, records: &records,
            plannedKinds: { kind in
                switch kind {
                case .module, .devotionalMedia, .noteMedia, .bookMedia, .commentaryMedia, .dictionaryMedia: true
                case .deck, .deckAsset, .writingDocument, .workspaceFile, .writingReview: false
                }
            },
            patience: immediate
        )
        #expect(library.installed.isEmpty)
        #expect(outcome.written?.bundle.manifest.paths.isEmpty == true)

        // The same server, planning everything, takes the deck.
        var all = LampSyncFileRecords()
        let everything = StubLibrary()
        _ = try await LampSyncBundlePass(
            store: store, library: everything, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &all, patience: immediate)
        #expect(everything.installed == [deck])
    }

    /// R2 (b). A deck tombstone past its lifetime, whose file still waits to
    /// be reaped, survives a pass by a client that plans no decks: pruning
    /// sees the whole listing, never the planned part of it.
    @Test func pruningSeesTheWholeListingWhateverIsPlanned() async throws {
        let deck = "Workspaces/Presentations/easter.lampdeck"
        let store = try seeded(path: deck, revision: "\"d1\"", deletedAt: 1_000)
        let now = 1_000 + LampSyncLibraryManifest.tombstoneLifetime + 10
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { now }
        ).run(
            gathering: { gathered([]) }, records: &records,
            plannedKinds: { if case .module = $0 { true } else { false } },
            patience: immediate
        )
        let kept = try #require(outcome.written?.bundle.manifest.entry(at: deck))
        #expect(!kept.isMember)
    }

    /// R3. Another device writes between this pass's read and its update.
    /// The contribution prepared against the old bundle is prepared again
    /// against the new one, and the new one's other changes are kept.
    @Test func aContributionPreparedAgainstAMovedBundleIsPreparedAgain() async throws {
        let store = FakeStore()
        let path = bundlePath
        store.bodies[path] = try LampSyncSettingsBundle(userSettings: Data("one".utf8)).encoded()
        store.revisions[path] = "\"b1\""
        let b2 = try LampSyncSettingsBundle(
            userSettings: Data("two".utf8), macSettings: Data("theirs".utf8)
        ).encoded()
        store.beforeRead = { read, earlier in
            // The second read of the bundle is the update's: by then the other
            // device has written.
            if read == path, earlier == 1 {
                store.bodies[path] = b2
                store.revisions[path] = "\"b2\""
            }
        }
        var prepared: [Data?] = []
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([]) }, records: &records, patience: immediate,
            receiving: { prepared.append($0.bundle.userSettings) },
            contributing: { bundle in
                guard bundle.userSettings == prepared.last ?? nil else {
                    throw LampSyncBundlePass.PrepareAgain()
                }
                bundle.userSettings = (bundle.userSettings ?? Data()) + Data("+mine".utf8)
            }
        )
        #expect(prepared == [Data("one".utf8), Data("two".utf8)])
        #expect(outcome.written?.bundle.userSettings == Data("two+mine".utf8))
        #expect(outcome.written?.bundle.macSettings == Data("theirs".utf8))
    }

    /// R3, bounded: a bundle that moves on every attempt stops the pass, and
    /// `receiving` is asked no more times than the attempts allowed.
    @Test func aBundleThatAlwaysMovesStopsThePass() async throws {
        let store = FakeStore()
        var receivingCalls = 0
        var records = LampSyncFileRecords()
        await #expect(throws: LampSyncSettingsStore.StoreError.tooManyAttempts) {
            _ = try await LampSyncBundlePass(
                store: store, library: StubLibrary(), source: source, now: { 2_000 }
            ).run(
                gathering: { gathered([]) }, records: &records, patience: immediate, attempts: 3,
                receiving: { _ in receivingCalls += 1 },
                contributing: { _ in throw LampSyncBundlePass.PrepareAgain() }
            )
        }
        #expect(receivingCalls == 3)
    }

    /// R4. The outcome carries the bundle as written, which is what is on
    /// the server afterwards.
    @Test func theOutcomeCarriesTheBundleAsWritten() async throws {
        let store = FakeStore()
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([]) }, records: &records, patience: immediate,
            contributing: { $0.personalDeletions = Data("ledger".utf8) }
        )
        let written = try #require(outcome.written)
        #expect(written.revision == store.revisions[bundlePath])
        let stored = try LampSyncSettingsBundle.decode(try #require(store.bodies[bundlePath]))
        #expect(written.bundle == stored)
        #expect(stored.personalDeletions == Data("ledger".utf8))
    }

    /// R11. A server that names no revision on PUT, and keeps naming the old
    /// one for a moment: the upload is recorded under the new revision once
    /// the server shows it, never under the stale one.
    @Test func anUploadIsRecordedUnderTheRevisionTheServerShowsOnceItCatchesUp() async throws {
        let path = "Translations/kjv.lamp"
        let store = try seeded(path: path, revision: "\"v1\"")
        store.namesRevisionOnWrite = false
        store.revisionLag = 2
        let url = try makeFile("edited")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "old", revision: "\"v1\"")
        records.confirmRecorded([path: "\"v1\""], in: source)
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(path, url, "edited")]) }, records: &records, patience: slow)
        #expect(outcome.uploaded == [path])
        let recorded = records.record(path, in: source)?.effectiveRevision
        #expect(recorded == store.revisions[path] && recorded != "\"v1\"")
        // Confirmed by revision alone: a translation is not fetched back.
        #expect(!store.operations.contains("read \(path)"))
    }

    /// R11. One the server never shows back is reported, not recorded under
    /// a guess; the next pass compares it.
    @Test func anUploadNeverShownBackIsReportedNotGuessed() async throws {
        let path = "Translations/kjv.lamp"
        let store = try seeded(path: path, revision: "\"v1\"")
        store.namesRevisionOnWrite = false
        store.revisionLag = 100
        let url = try makeFile("edited")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "old", revision: "\"v1\"")
        records.confirmRecorded([path: "\"v1\""], in: source)
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(path, url, "edited")]) }, records: &records, patience: immediate)
        #expect(outcome.uploaded.isEmpty)
        #expect(outcome.failures.contains { $0.hasPrefix(path) && $0.contains("not shown it back") })
        #expect(outcome.written?.bundle.manifest.entry(at: path)?.revision == "\"v1\"")
    }

    /// R11. A new file no listing reaches, a writing's document, uploaded to
    /// a server that has not shown it back: not in the manifest, so nothing
    /// asked for its revision, and every pass after sent it "if absent" and
    /// was refused, for good. The pass asks for the revision of a held,
    /// unlisted path the manifest does not name, and the next pass settles.
    @Test func anUnlistedUploadTheServerHasNotShownBackIsSettledNextPass() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let store = FakeStore()
        store.namesRevisionOnWrite = false
        store.revisionLag = 100
        let url = try makeFile("outline")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        let first = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(path, url, "outline")]) }, records: &records, patience: immediate)
        #expect(first.uploaded.isEmpty)
        #expect(first.written?.bundle.manifest.entry(at: path) == nil)

        // The server catches up, and stops lagging.
        for _ in 0..<100 {
            _ = try await store.revision(path: path)
            _ = try await store.revision(path: bundlePath)
        }
        store.revisionLag = 0
        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(gathering: { gathered([local(path, url, "outline")]) }, records: &records, patience: immediate)
        #expect(second.failures.isEmpty, "\(second.failures)")
        #expect(second.written?.bundle.manifest.entry(at: path)?.revision == store.revisions[path])

        let third = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 4_000 }
        ).run(gathering: { gathered([local(path, url, "outline")]) }, records: &records, patience: immediate)
        #expect(third.failures.isEmpty && third.uploaded.isEmpty && third.installed.isEmpty)
    }

    /// A writing's document deleted here, its file's removal failing once:
    /// the bundle names the deletion and the copy here is gone, so only this
    /// client's record of the path is left, and the next pass asks for its
    /// revision on that account and reaps it.
    @Test func aFailedReapOfAnUnlistedFileIsTriedAgain() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let store = try seeded(path: path, revision: "\"o1\"")
        store.failingDeletes[path] = 1
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"o1\"")
        records.confirmRecorded([path: "\"o1\""], in: source)
        let first = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: {
            var held = gathered([], deletedLocally: [path: 1_500])
            held.extraListing = [path: "\"o1\""]
            return held
        }, records: &records, patience: immediate)
        #expect(first.reaped.isEmpty && first.failures.contains { $0.hasPrefix(path) })
        #expect(store.bodies[path] != nil)

        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(gathering: { gathered([]) }, records: &records, patience: immediate)
        #expect(second.reaped == [path])
        #expect(store.bodies[path] == nil)
        #expect(records.record(path, in: source) == nil)
    }

    /// A deletion made by a client that keeps no record of the path once it
    /// is queued, as the phone does, its reap failing: another pass, by any
    /// client, still asks about the file while the deletion is young, and
    /// reaps it.
    @Test func aFailedReapIsTriedAgainWithoutARecord() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records, patience: immediate)
        #expect(outcome.reaped == [path])
        #expect(store.bodies[path] == nil)
    }

    /// The same young deletion, to a client that does not sync its kind: the
    /// file is never asked after, so nothing is opened or downloaded for a
    /// kind this client neither plans nor reaps.
    @Test func aYoungDeletionOfAKindNotSyncedHereIsNotAskedAfter() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([]) }, records: &records,
            plannedKinds: { $0 != .writingDocument }, patience: immediate
        )
        #expect(!store.operations.contains("revision \(path)"), "\(store.operations)")
        #expect(outcome.reaped.isEmpty)
        #expect(store.bodies[path] != nil)
    }

    /// A deletion still queued here, already tombstoned at n1 by a pass that
    /// stopped before the queue was cleared, while another client wrote the
    /// path again as n2 and has not recorded it: n2 is put back, never
    /// reaped, whether a listing found it (a review file) or the pass asked
    /// (a document).
    @Test(arguments: [false, true])
    func aQueuedDeletionPutsBackACopyWrittenSince(listed: Bool) async throws {
        let path = listed
            ? try LampSyncFolderLayout.writingReviewPath(writingID: "w")
            : try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 1_500)
        store.bodies[path] = Data("written again".utf8)
        store.revisions[path] = "\"n2\""
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 1_500]) }, records: &records, patience: immediate)
        #expect(outcome.reaped.isEmpty)
        #expect(store.bodies[path] == Data("written again".utf8))
        let entry = try #require(outcome.written?.bundle.manifest.entry(at: path))
        #expect(entry.isMember)
        #expect(entry.revision == "\"n2\"")
        #expect(entry.deletedRevision == "\"n1\"")
        #expect(outcome.settled == [path])
    }

    /// A document deleted here while a pass sent it: that pass recorded its
    /// write at 1000, after the deletion at 900. The write is the copy this
    /// client last had, so the deletion saw it, and is dated past it; without
    /// a record of it, it is a save made elsewhere, and the document comes back.
    @Test(arguments: [true, false])
    func aDocumentDeletedWhileItsUploadWasSentStaysDeleted(recorded: Bool) async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"d1\"")
        var records = LampSyncFileRecords()
        if recorded {
            records.recordUpload(path, in: source, digest: "d", revision: "\"d1\"")
            records.confirmRecorded([path: "\"d1\""], in: source)
        }
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 900]) }, records: &records, patience: immediate)
        let entry = try #require(outcome.written?.bundle.manifest.entry(at: path))
        #expect(entry.isMember == !recorded)
        #expect(entry.deletedAt == (recorded ? 1_001 : 900))
        #expect(outcome.reaped == (recorded ? [path] : []))
    }

    /// The same, with the server holding a copy uploaded elsewhere since,
    /// not yet recorded: the deletion never saw it, so it is not dated past
    /// the write, and the copy is not reaped.
    @Test func aDeletionIsNotDatedPastACopyUploadedElsewhereSince() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"d1\"")
        store.revisions[path] = "\"d2\""
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"d1\"")
        records.confirmRecorded([path: "\"d1\""], in: source)
        var held = gathered([], deletedLocally: [path: 900])
        held.extraListing = [path: "\"d2\""]
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { held }, records: &records, patience: immediate)
        let entry = try #require(outcome.written?.bundle.manifest.entry(at: path))
        #expect(entry.isMember)
        #expect(entry.deletedAt == 900)
        #expect(outcome.reaped.isEmpty)
        #expect(store.bodies[path] != nil)
    }

    /// A tombstone of n1 at 1500, n2 on the server, not recorded, and a
    /// deletion queued here at 2500. Had this client n1, n2 was put back by
    /// someone else, unseen, and stays; had it n2, it uploaded n2 itself and
    /// stopped before recording it, then deleted it, and n2 goes. Which copy
    /// the deletion saw is the record's to say, not its time's.
    @Test(arguments: [false, true])
    func aLaterDeletionTakesOnlyTheCopyThisClientHad(hadIt: Bool) async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 1_500)
        store.bodies[path] = Data("put back".utf8)
        store.revisions[path] = "\"n2\""
        var records = LampSyncFileRecords()
        let had = hadIt ? "\"n2\"" : "\"n1\""
        records.recordUpload(path, in: source, digest: "d", revision: had)
        records.confirmRecorded([path: had], in: source)
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 2_500]) }, records: &records, patience: immediate)
        let entry = try #require(outcome.written?.bundle.manifest.entry(at: path))
        #expect(entry.isMember == !hadIt)
        #expect(outcome.reaped == (hadIt ? [path] : []))
        #expect((store.bodies[path] != nil) == !hadIt)
    }

    /// A copy this client had and deleted at 2500, under a tombstone of n1
    /// at 3000 that does not cover it: reaped on the strength of the queue
    /// alone, so a failed reap leaves the deletion queued, not settled, and
    /// the next pass reaps it.
    @Test func aFailedReapOfACopyTheTombstoneDoesNotCoverIsNotSettled() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 3_000)
        store.revisions[path] = "\"n2\""
        store.failingDeletes[path] = 1
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"n2\"")
        records.confirmRecorded([path: "\"n2\""], in: source)
        let first = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 4_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 2_500]) }, records: &records, patience: immediate)
        #expect(first.reaped.isEmpty)
        #expect(first.settled.isEmpty && first.tombstoned.isEmpty)
        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 5_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 2_500]) }, records: &records, patience: immediate)
        #expect(second.reaped == [path])
        #expect(second.settled == [path])
        #expect(store.bodies[path] == nil)
    }

    /// The same, with the server not answering the pass's ask for the
    /// document's revision: the deletion is left out of that pass, queued,
    /// and the next pass, answered, reaps the copy this client deleted.
    @Test func anUnansweredAskLeavesTheDeletionForTheNextPass() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 3_000)
        store.revisions[path] = "\"n2\""
        store.failingRevisions[path] = 1
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"n2\"")
        records.confirmRecorded([path: "\"n2\""], in: source)
        let first = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 4_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 2_500]) }, records: &records, patience: immediate)
        #expect(store.operations.contains("revision \(path)"))
        #expect(first.reaped.isEmpty && first.settled.isEmpty && first.tombstoned.isEmpty)
        #expect(first.deferred == [path])
        #expect(store.bodies[path] != nil)
        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 5_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 2_500]) }, records: &records, patience: immediate)
        #expect(second.reaped == [path])
        #expect(store.bodies[path] == nil)
    }

    /// A deletion queued here long ago, of n1, under another device's later
    /// tombstone of n2 whose reap failed, older than the probe's window: no
    /// ask is made, the copy this client deleted is reaped (and refused), and
    /// the deletion is settled on the manifest's word, not queued for good.
    @Test func anUnaskedOldDeletionIsSettled() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n2\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"n1\"")
        records.confirmRecorded([path: "\"n1\""], in: source)
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source,
            now: { 1_500 + LampSyncBundlePass.reapRetryWindow + 1 }
        ).run(gathering: { gathered([], deletedLocally: [path: 1_400]) }, records: &records, patience: immediate)
        #expect(!store.operations.contains("revision \(path)"))
        #expect(outcome.settled == [path])
    }

    /// The server answering with no revision for a file it holds, the copy
    /// this client deleted being one the tombstone does not cover: no answer
    /// either, and the deletion is left for the next pass, not settled.
    @Test func aBlankAnswerForAnUncoveredCopyLeavesTheDeletionQueued() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 3_000)
        store.revisions[path] = nil
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"n2\"")
        records.confirmRecorded([path: "\"n2\""], in: source)
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 4_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 2_500]) }, records: &records, patience: immediate)
        #expect(store.operations.contains("revision \(path)"))
        #expect(outcome.deferred == [path])
        #expect(outcome.settled.isEmpty && outcome.tombstoned.isEmpty && outcome.reaped.isEmpty)
    }

    /// The copy the queued deletion was of is still reaped.
    @Test func aQueuedDeletionStillReapsTheCopyItDeleted() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "notes.md")
        let store = try seeded(path: path, revision: "\"n1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([], deletedLocally: [path: 1_500]) }, records: &records, patience: immediate)
        #expect(outcome.reaped == [path])
        #expect(store.bodies[path] == nil)
    }

    /// A deletion this client will never carry out is reported **once**: the
    /// record behind it is forgotten, so the next pass has nothing to report.
    ///
    /// Three stale translation records were repeating that report on every
    /// pass for ever on the owner's library, which drowns the next real one
    /// (`Documentation/ScalabilityPlan.md`). Under a tombstone the record
    /// cannot be acted on — no pass fetches a path the manifest says is
    /// deleted — so dropping it carries nothing out and deletes nothing.
    @Test func adeletionThisClientWillNotCarryOutIsReportedOnce() async throws {
        let path = "Translations/ESVs.lamp"
        let store = try seeded(path: path, revision: "\"e1\"", deletedAt: 1_000)
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"e1\"")
        records.confirmRecorded([path: "\"e1\""], in: source)
        // Well past the reap's retry window, so no retry wants this record.
        let now = 1_000 + LampSyncBundlePass.reapRetryWindow + 1

        let first = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { now }
        ).run(gathering: { gathered([]) }, records: &records, patience: immediate)

        #expect(first.deletionsNotCarriedOut == [path])
        #expect(records.record(path, in: source) == nil, "the record it could not act on is gone")

        let second = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { now + 1_000 }
        ).run(gathering: { gathered([]) }, records: &records, patience: immediate)

        #expect(second.deletionsNotCarriedOut.isEmpty, "said once, not for ever")
    }

    // MARK: - A picture sent before its bundle write failed

    /// A pass sends a picture and then fails to write its bundle, so the
    /// picture is on the server and named nowhere. The next pass's upload
    /// is refused, the copy there is the same, and the pass names it in
    /// the bundle as a write of its own: a second device then fetches it,
    /// and the pass after does not read it back again. Recorded and not
    /// named, it was never a member, since media is never listed, and the
    /// publisher read it back in full on every pass.
    func aPictureSentBeforeItsBundleFailedIsNamedTheNextPass(_ path: String) async throws {
        let store = FakeStore()
        store.bodies[bundlePath] = try LampSyncSettingsBundle().encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        let url = try makeFile("a picture")
        defer { try? FileManager.default.removeItem(at: url) }
        let picture = local(path, url, "a picture")
        var records = LampSyncFileRecords()
        let pass = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 2_000 })

        store.refusedWrites = [bundlePath]
        _ = try? await pass.run(gathering: { gathered([picture]) }, records: &records, patience: immediate)
        try #require(store.bodies[path] != nil, "the picture went up")
        try #require(try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest.entry(at: path) == nil,
                     "and its bundle did not")

        store.refusedWrites = []
        let next = try await pass.run(gathering: { gathered([picture]) }, records: &records, patience: immediate)
        #expect(next.alreadyInStep == [path])
        #expect(try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest.entry(at: path)?.isMember == true)

        var theirs = LampSyncFileRecords()
        let other = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 3_000 }
        ).run(gathering: { gathered([]) }, records: &theirs, patience: immediate)
        #expect(other.installed == [path], "a second device fetches it")

        store.operations.removeAll()
        _ = try await pass.run(gathering: { gathered([picture]) }, records: &records, patience: immediate)
        #expect(!store.operations.contains("read \(path)"), "and nothing reads it back again")
        #expect(!store.operations.contains("write \(path)"))
    }

    @Test func aBookPictureSentBeforeItsBundleFailedIsNamedTheNextPass() async throws {
        try await aPictureSentBeforeItsBundleFailedIsNamedTheNextPass("BookMedia/atonement/plate.jpg")
    }

    @Test func aCommentaryPictureSentBeforeItsBundleFailedIsNamedTheNextPass() async throws {
        try await aPictureSentBeforeItsBundleFailedIsNamedTheNextPass("CommentaryMedia/study/plate.jpg")
    }

    @Test func aDictionaryPictureSentBeforeItsBundleFailedIsNamedTheNextPass() async throws {
        try await aPictureSentBeforeItsBundleFailedIsNamedTheNextPass("DictionaryMedia/d/a.png")
    }

    @Test func dictionaryPicturesGoUpFirstAndInstallAfterTheirModule() async throws {
        let module = "Dictionaries/x.lamp", image = "DictionaryMedia/x/a.png"
        let store = FakeStore()
        store.bodies[bundlePath] = try LampSyncSettingsBundle().encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        let file = try makeFile("words"), picture = try makeFile("picture")
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: picture)
        }
        var records = LampSyncFileRecords()
        let files = [local(module, file, "words"), local(image, picture, "picture")]
        _ = try await LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 2_000 })
            .run(gathering: { gathered(files) }, records: &records, patience: immediate)
        #expect(store.operations.filter { $0.hasPrefix("write ") } == [image, module, bundlePath].map { "write " + $0 })
        var other = LampSyncFileRecords()
        let receiver = StubLibrary()
        _ = try await LampSyncBundlePass(store: store, library: receiver, source: source, now: { 3_000 })
            .run(gathering: { gathered([]) }, records: &other, patience: immediate)
        #expect(receiver.installed == [module, image])
    }

    /// A picture the bundle already names keeps its stamp when it is
    /// settled again. A server whose reads of media name no revision leaves
    /// the client none to record, so the same upload is offered and settled
    /// on every pass: naming it each time would write the bundle for
    /// nothing, pass after pass.
    @Test func aSettledPictureTheBundleNamesIsNotStampedAgain() async throws {
        let path = "BookMedia/atonement/plate.jpg"
        let store = FakeStore()
        store.namesNoRevision = { $0.hasPrefix("BookMedia/") }
        store.bodies[bundlePath] = try LampSyncSettingsBundle().encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        let url = try makeFile("a picture")
        defer { try? FileManager.default.removeItem(at: url) }
        let picture = local(path, url, "a picture")
        var records = LampSyncFileRecords()
        let pass = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 2_000 })
        store.refusedWrites = [bundlePath]
        _ = try? await pass.run(gathering: { gathered([picture]) }, records: &records, patience: immediate)
        store.refusedWrites = []
        _ = try await pass.run(gathering: { gathered([picture]) }, records: &records, patience: immediate)
        let named = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest.entry(at: path)
        try #require(named?.isMember == true, "recovered")

        for later in [3_000, 4_000] as [Int64] {
            store.operations.removeAll()
            let quiet = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { later })
            let outcome = try await quiet.run(gathering: { gathered([picture]) }, records: &records, patience: immediate)
            #expect(outcome.alreadyInStep == [path], "settled again, with no revision to record")
            #expect(!store.operations.contains("write \(bundlePath)"), "no bundle written at \(later)")
            #expect(try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest.entry(at: path) == named)
        }
    }

    /// A picture the bundle names as `Plate.jpg`, offered again as
    /// `plate.jpg` with the same bytes to a server that ignores case: the
    /// refused write and the read both meet `Plate.jpg`, and the pass names
    /// no second spelling, which no fresh client could take.
    @Test func aPictureSettledUnderAnotherSpellingIsNotNamedAgain() async throws {
        let named = "BookMedia/atonement/Plate.jpg"
        let offered = "BookMedia/atonement/plate.jpg"
        let store = try seededMedia(at: named)
        store.sameFileAs[offered] = named
        let url = try makeFile("a picture")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(offered, url, "a picture")]) }, records: &records, patience: immediate)

        #expect(outcome.alreadyInStep == [offered])
        let manifest = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest
        #expect(manifest.entry(at: offered) == nil)
        #expect(manifest.members.map(\.path) == [named])
        #expect(LampSyncBundlePass.recoversMembership(of: offered, manifest: manifest, written: []) == false)
        #expect(LampSyncBundlePass.recoversMembership(of: offered, manifest: .init(), written: [named]) == false)
        #expect(LampSyncBundlePass.recoversMembership(of: offered, manifest: .init(), written: []) == true)
    }

    /// One picture sent and named nowhere, on a server that ignores case,
    /// settled at once by two devices under two spellings: the one whose
    /// bundle lands second finds the other's spelling named by then, and
    /// names nothing. One entry for one file.
    @Test func twoPassesRecoveringOnePictureUnderTwoSpellingsNameItOnce() async throws {
        let first = "BookMedia/atonement/Plate.jpg"
        let second = "BookMedia/atonement/plate.jpg"
        let store = FakeStore()
        store.bodies[bundlePath] = try LampSyncSettingsBundle().encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        store.bodies[first] = Data("a picture".utf8)
        store.revisions[first] = "\"pic-1\""
        store.sameFileAs[second] = first
        let urlA = try makeFile("a picture")
        let urlB = try makeFile("a picture")
        defer {
            try? FileManager.default.removeItem(at: urlA)
            try? FileManager.default.removeItem(at: urlB)
        }
        var recordsA = LampSyncFileRecords()
        var recordsB = LampSyncFileRecords()
        let passA = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 2_000 })
        let passB = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 2_100 })

        // B reads the bundle, and A's whole pass lands before B's update.
        var aRan = false
        let outcomeB = try await passB.run(
            gathering: { gathered([local(second, urlB, "a picture")]) }, records: &recordsB, patience: immediate,
            receiving: { _ in
                guard !aRan else { return }
                aRan = true
                let outcomeA = try await passA.run(
                    gathering: { gathered([local(first, urlA, "a picture")]) }, records: &recordsA, patience: immediate
                )
                #expect(outcomeA.alreadyInStep == [first])
            }
        )

        #expect(aRan)
        #expect(outcomeB.alreadyInStep == [second])
        let manifest = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest
        #expect(manifest.members.map(\.path) == [first])
        #expect(manifest.entry(at: second) == nil)
    }

    /// A deck image deleted whose reap failed, offered again by another
    /// client under another spelling to a server that ignores case: the
    /// bytes it settles are the deleted ones, and they do not come back as
    /// a member. A deletion of the very spelling offered does not stop it.
    @Test func aPictureDeletedUnderAnotherSpellingIsNotNamedAgain() async throws {
        let deleted = "Workspaces/Presentations/Assets/A1.jpg"
        let offered = "Workspaces/Presentations/Assets/a1.jpg"
        let store = try seeded(path: deleted, revision: "\"asset-1\"", deletedAt: 1_500)
        store.bodies[deleted] = Data("a picture".utf8)
        store.sameFileAs[offered] = deleted
        let url = try makeFile("a picture")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(offered, url, "a picture")]) }, records: &records, patience: immediate)

        #expect(outcome.alreadyInStep == [offered])
        let manifest = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest
        #expect(manifest.entry(at: offered) == nil)
        #expect(manifest.entry(at: deleted)?.isMember == false)
        #expect(LampSyncBundlePass.recoversMembership(of: offered, manifest: manifest, written: []) == false)
        let ownDeletion = try LampSyncLibraryManifest()
            .recordingWrite(offered, revision: "\"x\"", replacing: nil, at: 1_000)
            .removing(offered, at: 1_500, revision: "\"x\"")
        #expect(LampSyncBundlePass.recoversMembership(of: offered, manifest: ownDeletion, written: []))
    }

    /// Settling one picture leaves a withheld member as it was: still a
    /// member, never fetched, sent or recorded.
    @Test func awithheldMemberSurvivesAPassThatSettlesAnotherPicture() async throws {
        let withheld = "BookMedia/creeds/cover.jpg"
        let path = "BookMedia/atonement/plate.jpg"
        let store = try seededMedia(at: withheld)
        store.bodies[path] = Data("a picture".utf8)
        store.revisions[path] = "\"pic-2\""
        let url = try makeFile("a picture")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local(path, url, "a picture")], withheld: [withheld]) },
            records: &records, patience: immediate
        )

        #expect(outcome.alreadyInStep == [path])
        let manifest = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest
        #expect(manifest.entry(at: path)?.isMember == true)
        #expect(manifest.entry(at: withheld)?.isMember == true)
        #expect(manifest.entry(at: withheld)?.revision == "\"pic-1\"")
        #expect(outcome.installed.isEmpty && records.record(withheld, in: source) == nil)
        #expect(!store.operations.contains { $0.hasSuffix(withheld) })
    }

    // MARK: - A path the client withholds

    @Test func onlyDraftsSkipRevisionChecksAmongWithheldPaths() async throws {
        let document = try LampWritingWorkspaceLayout.documentPath(writingID: "held", name: "A.md")
        let draftDocument = try LampWritingWorkspaceLayout.documentPath(writingID: "draft", name: "A.md")
        let review = try LampSyncFolderLayout.writingReviewPath(writingID: "held")
        let draftReview = try LampSyncFolderLayout.writingReviewPath(writingID: "draft")
        let store = FakeStore()
        store.bodies[bundlePath] = try LampSyncSettingsBundle().encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        // A folder listing gives no revisions, so the pass asks for each review separately.
        store.bodies[review] = Data()
        store.bodies[draftReview] = Data()
        var records = LampSyncFileRecords()
        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: {
                var files = gathered([], withheld: [document, draftDocument, review])
                files.heldWithoutAFile = [document, draftDocument]
                files.isDraftPath = { $0 == draftDocument || $0 == draftReview }
                return files
            },
            records: &records, patience: immediate
        )
        #expect(store.operations.contains("revision \(review)"))
        #expect(store.operations.contains("revision \(document)"))
        #expect(!store.operations.contains("revision \(draftReview)"))
        #expect(!store.operations.contains("revision \(draftDocument)"))
    }

    /// A withheld member is left out of the plan entirely: not fetched, not
    /// recorded, not reported, and not a failure.
    ///
    /// This is the shape a writing's sources need — hundreds of megabytes a
    /// second device should be able to see without pulling. It is
    /// deliberately *not* a claim: `0016` and `0017` are what happens when a
    /// client asserts a fact about *why* a file is absent, and this asserts
    /// nothing. The phone has treated every workspace file this way from the
    /// beginning, by kind rather than by path.
    @Test func awithheldMemberIsNeitherFetchedNorRecordedNorReported() async throws {
        let path = "Workspaces/Writing/w/Context/big.pdf"
        let store = try seeded(path: path, revision: "\"c1\"")
        var records = LampSyncFileRecords()
        // Nothing lists a workspace file, so the Mac hands the pass its
        // revision itself. Without that the plan would do nothing here
        // whether it was withheld or not, and this would prove nothing.
        let seen = [path: "\"c1\""]

        let withoutWithholding = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], extraListing: seen) },
            records: &records, patience: immediate
        )
        try #require(
            withoutWithholding.installed == [path],
            "the control: this member is fetchable, so withholding has work to do"
        )

        records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], withheld: [path], extraListing: seen) },
            records: &records, patience: immediate
        )

        #expect(outcome.installed.isEmpty, "nothing fetched")
        #expect(records.record(path, in: source) == nil, "nothing recorded")
        #expect(outcome.failures.isEmpty, "withholding is not a failure")
        #expect(outcome.fetchedAgain.isEmpty)
        #expect(outcome.deletionsNotCarriedOut.isEmpty)
    }

    /// Withheld and tombstoned: not a deletion this pass failed to carry
    /// out, because the pass is not taking part in the path at all.
    ///
    /// Stated on a *module*, not on a context file. `LampSyncLocalDeletion`
    /// answers `.unsupported` for a workspace file, so a context path is
    /// already left out of that report — this would pass whatever the code
    /// did. The property being pinned is about withholding, so it is pinned
    /// on a kind where the report is live.
    @Test func awithheldMembersDeletionIsNotReportedAsUncarried() async throws {
        let path = "Translations/withheld.lamp"
        let store = try seeded(path: path, revision: "\"c1\"", deletedAt: 1_000)
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"c1\"")
        records.confirmRecorded([path: "\"c1\""], in: source)

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], withheld: [path]) },
            records: &records, patience: immediate
        )

        #expect(outcome.deletionsNotCarriedOut.isEmpty)
        #expect(outcome.reaped.isEmpty, "and nothing is deleted on its behalf")
    }

    /// A deletion's file the server no longer has is asked about only while
    /// the deletion is young, and its record is kept: a stale answer is only a
    /// retry, and nothing the record serves is lost.
    @Test func anOldDeletionIsNotAskedAboutAndNothingIsForgotten() async throws {
        let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let store = try seeded(path: path, revision: "\"o1\"", deletedAt: 1_500)
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: "d", revision: "\"o1\"")
        records.confirmRecorded([path: "\"o1\""], in: source)
        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records, patience: immediate)
        #expect(store.operations.contains("revision \(path)"))
        #expect(records.record(path, in: source) != nil)
        store.operations.removeAll()
        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source,
            now: { 1_500 + LampSyncBundlePass.reapRetryWindow }
        ).run(gathering: { gathered([]) }, records: &records, patience: immediate)
        #expect(!store.operations.contains("revision \(path)"))
    }

    /// A deletion's file is not asked about while another spelling of it is
    /// held or named: a server folding case would answer for that one, and
    /// the pass would reap a live document.
    @Test func aDeletionWithALiveCaseAliasIsNotAskedAbout() async throws {
        let deleted = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "Outline.md")
        let live = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let store = try seeded(path: deleted, revision: "\"o1\"", deletedAt: 1_500)
        let url = try makeFile("outline")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(deleted, in: source, digest: "d", revision: "\"o1\"")
        records.confirmRecorded([deleted: "\"o1\""], in: source)
        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(live, url, "outline")]) }, records: &records, patience: immediate)
        #expect(!store.operations.contains("revision \(deleted)"))
    }

    /// A held file the manifest names under another spelling is never asked
    /// about: a server folding case would answer with that file's revision.
    @Test func aPathTheManifestNamesUnderAnotherSpellingIsNotAskedAbout() async throws {
        let named = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "Outline.md")
        let held = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
        let store = try seeded(path: named, revision: "\"o1\"")
        let url = try makeFile("outline")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        _ = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(held, url, "outline")]) }, records: &records, patience: immediate)
        #expect(!store.operations.contains("revision \(held)"))
    }

    /// R11. Kinds the caller asks to confirm by reading are read back.
    @Test func kindsConfirmedByReadingAreReadBack() async throws {
        let path = "Notes/notes.lamp"
        let store = FakeStore()
        store.namesRevisionOnWrite = false
        let url = try makeFile("notes")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local(path, url, "notes")]) }, records: &records,
            confirmByReading: { $0 == .module(.notes) }, patience: immediate
        )
        #expect(outcome.uploaded == [path])
        #expect(store.operations.contains("read \(path)"))
    }

    // MARK: - A deletion arriving for a file held here

    /// A module deleted on another device, its file already reaped there:
    /// this client removes its copy, neither fetches nor sends the path, and
    /// the tombstone stays.
    @Test func aDeletionFromElsewhereRemovesTheCopyHereWithoutFetchingOrSendingIt() async throws {
        let path = "Dictionaries/x.lamp"
        let store = try seeded(path: path, revision: "\"x1\"", deletedAt: 5_000)
        store.bodies[path] = nil
        store.revisions[path] = nil
        let url = try makeFile("x")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordUpload(path, in: source, digest: LampSyncContentRevision.digest(for: Data("x".utf8)), revision: "\"x1\"")
        records.confirmRecorded([path: "\"x1\""], in: source)
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 6_000 }
        ).run(gathering: { gathered([local(path, url, "x")]) }, records: &records, patience: immediate)

        #expect(library.deleted == [path])
        #expect(!store.operations.contains("read \(path)") && !store.operations.contains("write \(path)"))
        let kept = try #require(outcome.written?.bundle.manifest.entry(at: path))
        #expect(!kept.isMember)
    }

    @Test func aFailedModuleDeletionKeepsAgreementsEvenAfterReaping() async throws {
        let path = "Dictionaries/x.lamp"
        let store = try seeded(path: path, revision: "\"x1\"", deletedAt: 5_000)
        let url = try makeFile("x")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = local(path, url, "x")
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"x1\"", digest: file.digest)
        records.recordInstall(path, in: "other", revision: "old", digest: file.digest)
        let before = records
        let library = StubLibrary()
        library.deleteFails = true

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 6_000 }
        ).run(gathering: { gathered([file]) }, records: &records, patience: immediate)

        #expect(outcome.failures.contains { $0.hasPrefix(path) })
        #expect(outcome.deletedLocally.isEmpty)
        #expect(outcome.reaped == [path])
        #expect(records == before)
    }

    /// The same deletion with the file still on the server: removed here,
    /// and reaped there only at the revision the tombstone names. A copy
    /// another device wrote since is not the one deleted, so it comes back
    /// instead.
    @Test func aDeletionFromElsewhereIsReapedOnlyAtTheRevisionItDeleted() async throws {
        for (onServer, reaped) in [("\"x1\"", true), ("\"x2\"", false)] {
            let path = "Dictionaries/x.lamp"
            let store = try seeded(path: path, revision: "\"x1\"", deletedAt: 5_000)
            store.revisions[path] = onServer
            let url = try makeFile("x")
            defer { try? FileManager.default.removeItem(at: url) }
            var records = LampSyncFileRecords()
            records.recordUpload(path, in: source, digest: LampSyncContentRevision.digest(for: Data("x".utf8)), revision: "\"x1\"")
            records.confirmRecorded([path: "\"x1\""], in: source)
            let library = StubLibrary()

            _ = try await LampSyncBundlePass(
                store: store, library: library, source: source, now: { 6_000 }
            ).run(gathering: { gathered([local(path, url, "x")]) }, records: &records, patience: immediate)

            #expect(store.operations.contains("delete \(path)") == reaped, "server at \(onServer)")
            #expect(library.deleted == (reaped ? [path] : []), "server at \(onServer)")
            #expect(library.installed == (reaped ? [] : [path]), "server at \(onServer)")
        }
    }

    // MARK: - A client that does not say what it holds

    /// The fingerprint of the bug that kept a reading plan on the owner's
    /// phone after they deleted it on their Mac: the phone held the plan and
    /// never said so, so every pass fetched it again and the deletion was
    /// asked of a client that, as far as the plan could tell, had nothing to
    /// delete. Core cannot look inside another app's database, so it says
    /// what it can see — this download has happened before.
    @Test func afetchOfBytesThisClientHasHadBeforeIsReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"")
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(library.installed == [path], "the plan is fetched and installed again")
        #expect(outcome.fetchedAgain == [path])
    }

    /// A first install is the ordinary case and says nothing: no record means
    /// this client has never had the file.
    @Test func afirstFetchIsNotReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"")
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(outcome.installed == [path])
        #expect(outcome.fetchedAgain.isEmpty)
    }

    /// Nor does fetching a copy that has moved on since: that is another
    /// device's edit arriving, which is sync working.
    @Test func afetchOfAnewerCopyIsNotReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-2\"")
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(outcome.installed == [path])
        #expect(outcome.fetchedAgain.isEmpty)
    }

    /// A client that does say what it holds fetches nothing, so there is
    /// nothing to report. The same library, the same records: the only
    /// difference is the claim.
    @Test func aclaimedFileIsNeitherFetchedNorReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"")
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")
        let library = StubLibrary()

        var gathering = LampSyncBundlePass.Gathered()
        gathering.heldWithoutAFile = [path]

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathering }, records: &records)

        #expect(library.installed.isEmpty)
        #expect(outcome.fetchedAgain.isEmpty)
    }

    /// A picture, where no listing can help. Nothing lists media — the
    /// manifest names each file and a caller asks the server for its
    /// revision one path at a time, or doesn't — so a client that asks for
    /// none, as the phone does, has no revision to compare and the rule
    /// could never report anything at all. A picture never changes at its
    /// path, so the record is the whole answer: having one means this client
    /// installed those very bytes, whatever the server says now.
    @Test func apictureThisClientHasHadBeforeIsReportedThoughNothingListsIt() async throws {
        let path = "WritingMedia/devotionals/w1/a.jpg"
        let store = try seededMedia(at: path)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"pic-1\"")

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(outcome.installed == [path], "fetched, since a copy it does not hold comes down")
        #expect(outcome.fetchedAgain == [path])
    }

    /// And a picture this client has no record of is a first fetch, as any
    /// other first fetch is. A record with no revision in it is no record of
    /// a revision: the folder provider had not answered with one.
    @Test func apictureWithNoRecordedRevisionIsAfirstFetch() async throws {
        let path = "WritingMedia/devotionals/w1/a.jpg"
        for keepsARecord in [false, true] {
            let store = try seededMedia(at: path)
            var records = LampSyncFileRecords()
            if keepsARecord { records.recordInstall(path, in: source, revision: nil) }

            let outcome = try await LampSyncBundlePass(
                store: store, library: StubLibrary(), source: source, now: { 2_000 }
            ).run(gathering: { gathered([]) }, records: &records)

            #expect(outcome.installed == [path], "record: \(keepsARecord)")
            #expect(outcome.fetchedAgain.isEmpty, "record: \(keepsARecord)")
        }
    }

    /// A build from before `CommentaryMedia` has no kind for a path under
    /// it, so its plan skips the path, and the manifest it writes back keeps
    /// the entry as it found it: a commentary's picture a newer device
    /// published stays a member through an older device's pass. Shown with a
    /// folder this build has no kind for, which is what `CommentaryMedia`
    /// is to the older one, beside this build's own `CommentaryMedia` path,
    /// which it fetches.
    @Test func aPathOfAKindThisBuildDoesNotKnowIsSkippedAndKept() async throws {
        let unknown = "LaterMedia/study/plate.jpg"
        let known = "CommentaryMedia/study/plate.jpg"
        #expect(LampSyncFolderLayout.kind(of: unknown) == nil)
        #expect(LampSyncFolderLayout.kind(of: known) == .commentaryMedia)
        var entry = LampSyncLibraryManifest.Entry(path: unknown)
        (entry.presentSince, entry.revision) = (1_000, "\"pic-1\"")
        let laterEntries = try JSONDecoder().decode(
            LampSyncLibraryManifest.self, from: JSONEncoder().encode(["entries": [entry]])
        )
        var bundle = LampSyncSettingsBundle()
        bundle.manifest = try LampSyncLibraryManifest()
            .recordingWrite(known, revision: "\"pic-2\"", replacing: nil, at: 1_000)
            .merged(with: laterEntries)
        let store = FakeStore()
        store.bodies[bundlePath] = try bundle.encoded()
        store.revisions[bundlePath] = "\"bundle-1\""
        for path in [unknown, known] {
            store.bodies[path] = Data("a picture".utf8)
        }
        store.operations.removeAll()
        // A module of this device's own, so the pass writes the bundle back.
        let module = "Translations/kjv.lamp"
        let url = try makeFile("kjv")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(module, url, "kjv")]) }, records: &records)

        #expect(outcome.installed == [known])
        #expect(!store.operations.contains { $0.hasSuffix(unknown) }, "\(store.operations)")
        let written = try LampSyncSettingsBundle.decode(store.bodies[bundlePath]!).manifest
        #expect(written.entry(at: module)?.isMember == true, "the bundle was written")
        #expect(written.entry(at: unknown) == entry)
    }

    /// And a deletion carried out leaves no record behind, which is why
    /// having one is a claim worth making something of: a file this client
    /// deleted on purpose can never be reported this way.
    @Test func adeletionCarriedOutLeavesNoRecordToReport() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"", deletedAt: 1_500)
        let url = try makeFile("a plan")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([local(path, url, "a plan")]) },
            records: &records
        )

        #expect(outcome.deletedLocally == [path])
        #expect(records.record(path, in: source) == nil)
        #expect(outcome.fetchedAgain.isEmpty)
    }

    // MARK: - What the manifest took, not what the plan asked for

    /// A deletion the manifest already holds is not reported again, however
    /// often the client asks for it.
    ///
    /// The Mac asks on every pass and cannot help it: its deletions come from
    /// the deck ledger and the personal ledger, which keep their records for
    /// ever, not from a queue it clears. A caller that forgets a local
    /// record, writes a file or tells somebody on the strength of the ask
    /// does it on every pass — which is what had the Mac rewriting the record
    /// of its removed modules every pass, and so syncing every six seconds
    /// for as long as it was open.
    @Test func adeletionTheManifestAlreadyHoldsIsNotReportedAgain() async throws {
        let path = "Workspaces/Presentations/sunday.lampdeck"
        let store = try seeded(path: path, revision: "\"deck-1\"", deletedAt: 1_500)
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            // As the deck ledger hands it over, every pass, for ever.
            gathering: { gathered([], deletedLocally: [path: 1_500]) },
            records: &records
        )

        #expect(outcome.tombstoned.isEmpty)
        // And the manifest still holds it, which is the point: nothing was
        // undone, there was simply nothing new to tell anybody.
        #expect(outcome.written?.bundle.manifest.entry(at: path)?.deletedAt == 1_500)
    }

    /// A deletion asked for so long ago that this very update prunes it is
    /// not reported either: added and dropped inside one change, leaving
    /// nothing for a caller to act on.
    @Test func adeletionPrunedByTheSameUpdateIsNotReported() async throws {
        let path = "Dictionaries/old.lamp"
        let store = try seeded(path: path, revision: "\"old-1\"")
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()
        let longAgo: Int64 = 1_000
        let now = longAgo + LampSyncLibraryManifest.tombstoneLifetime + 1

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { now }
        ).run(
            gathering: { gathered([], deletedLocally: [path: longAgo]) },
            records: &records
        )

        #expect(outcome.tombstoned.isEmpty)
        #expect(
            outcome.written?.bundle.manifest.entry(at: path) == nil,
            "the tombstone was asked for and pruned in the same update"
        )
    }

    /// A deletion older than the tombstone lifetime, of a file still on the
    /// server: the tombstone is kept, not pruned, and the file is reaped.
    ///
    /// Raised by the phone's session against the report change: a device
    /// offline for months, carrying a deletion older than the lifetime, and
    /// whether that deletion is simply lost. For a listed kind it is not —
    /// `prunes` will not drop a tombstone while its file is still listed,
    /// whatever its age, because until the file is gone the tombstone is what
    /// tells the other devices to reap it. So the pass tombstones, reports,
    /// and reaps; the next pass finds nothing listed and may then prune.
    @Test func alateDeletionOfAfileStillOnTheServerIsNotPrunedAway() async throws {
        let path = "Dictionaries/old.lamp"
        // Written long ago, deleted on a device that has been away since.
        let store = try seeded(path: path, revision: "\"old-1\"")
        var records = LampSyncFileRecords()
        let longAgo: Int64 = 1_000
        let now = longAgo + LampSyncLibraryManifest.tombstoneLifetime + 1

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { now }
        ).run(
            gathering: { gathered([], deletedLocally: [path: longAgo]) },
            records: &records
        )

        let entry = outcome.written?.bundle.manifest.entry(at: path)
        #expect(entry?.deletedAt == longAgo, "the tombstone survived its own lifetime")
        #expect(entry?.isMember == false)
        #expect(outcome.tombstoned == [path], "and a caller is told, so it can forget its record")
        #expect(outcome.reaped == [path])
    }

    /// And a deletion made since the last pass is reported, which is what a
    /// caller clearing its own record of the removal depends on.
    @Test func adeletionTheManifestTakesIsReported() async throws {
        let path = "Dictionaries/old.lamp"
        let store = try seeded(path: path, revision: "\"old-1\"")
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], deletedLocally: [path: 1_900]) },
            records: &records
        )

        #expect(outcome.tombstoned == [path])
        #expect(outcome.reaped == [path])
    }

    /// A deletion the manifest holds, moved on by a later one: news again,
    /// since the tombstone that is there now is not the one that was.
    @Test func alaterDeletionOfTheSamePathIsReported() async throws {
        let path = "Dictionaries/old.lamp"
        let store = try seeded(path: path, revision: "\"old-1\"", deletedAt: 1_500)
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], deletedLocally: [path: 1_800]) },
            records: &records
        )

        #expect(outcome.tombstoned == [path])
    }

    @Test func aCancelledPictureCheckWaitsForTheNextPass() async throws {
        let path = "NoteMedia/notes/1001001/a.jpg"
        let store = try seeded(path: path, revision: "old", deletedAt: 1_500)
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "old", digest: "picture")
        let pass = LampSyncBundlePass(store: store, library: StubLibrary(), source: source, now: { 2_000 })
        var files = gathered([])
        files.sweptPictures = { throw CancellationError() }
        let ledger = Data("ledger".utf8)
        let committed = try await pass.run(
            gathering: { files }, records: &records, contributing: { $0.personalDeletions = ledger }
        )
        #expect(committed.written?.bundle.personalDeletions == ledger)
        #expect(records.record(path, in: source) != nil)
        files.sweptPictures = { [path] }
        let retry = try await pass.run(gathering: { files }, records: &records)
        #expect(records.record(path, in: source) == nil)
        #expect(retry.deletionsNotCarriedOut.isEmpty)
    }

    /// Unlisted picture tombstones can expire in the update that
    /// publishes them. Writing and verse folders follow the ledger even
    /// when the manifest no longer records a deletion.
    @Test func everyDeletablePathIsOneAlistingReaches() throws {
        let paths = [
            "Translations/kjv.lamp", "Plans/mcheyne.lamp", "Notes/notes.lamp",
            "Notes/imported.lamp", "Highlights/set-1.lamp", "Quizzes/q1.lamp",
            "WritingMedia/devotionals/w1/a.jpg", "NoteMedia/notes/1001001/a.jpg",
            "NoteMedia/study/a.jpg", "BookMedia/atonement/plate.jpg",
            "CommentaryMedia/study/plate.jpg",
            "Workspaces/Presentations/sunday.lampdeck",
            "Workspaces/Presentations/Assets/a1b2c3.jpg",
            "Workspaces/Devotionals/advent/Documents/notes.md",
        ]
        var sawUnlistedAndDeletable: [String] = []
        for path in paths {
            let kind = try #require(LampSyncFolderLayout.kind(of: path), "\(path)")
            if LampSyncLocalDeletion.target(of: path).isAllowed, !kind.isListed {
                sawUnlistedAndDeletable.append(path)
            }
        }
        #expect(
            sawUnlistedAndDeletable == [
                "WritingMedia/devotionals/w1/a.jpg", "NoteMedia/notes/1001001/a.jpg",
                "Workspaces/Presentations/Assets/a1b2c3.jpg",
            ],
            "an unlisted kind a library deletes can lose a late deletion to the prune"
        )
        #expect(sawUnlistedAndDeletable.allSatisfy { LampSyncFolderLayout.kind(of: $0)?.isMedia == true })
    }

    @Test func anOlderBuildsTombstoneActionIsUnchanged() throws {
        // Books still use the deletion policy older clients applied to
        // every writing picture. Exercise that decision on the writing path.
        let allowed = LampSyncLocalDeletion.target(of: "BookMedia/book/plate.png").isAllowed
        let path = "WritingMedia/writing/w/a.png"
        let manifest = try LampSyncLibraryManifest().removing(path, at: 100, revision: nil)
        let entry = try #require(manifest.entry(at: path))
        let absent = LampSyncFilePlan.action(
            kind: .devotionalMedia, entry: entry, local: nil, deletedHere: nil, listed: nil, deletable: allowed
        )
        #expect(absent == .download)
        let held = LampSyncFilePlan.action(
            kind: .devotionalMedia, entry: entry,
            local: .init(path: path, changedSinceUpload: false, lastRevision: "old", savedAt: nil),
            deletedHere: nil, listed: nil, deletable: allowed
        )
        #expect(held == .init(upload: .ifAbsent, supersede: 100))
    }

    @Test func anOlderBuildsNotePictureTombstoneIsUnchanged() throws {
        // A module picture still follows the rule older builds used for all notes.
        let allowed = LampSyncLocalDeletion.target(of: "NoteMedia/study/a.png").isAllowed
        let path = "NoteMedia/notes/1001001/a.png"
        let manifest = try LampSyncLibraryManifest().removing(path, at: 100, revision: nil)
        let entry = try #require(manifest.entry(at: path))
        let absent = LampSyncFilePlan.action(
            kind: .noteMedia, entry: entry, local: nil, deletedHere: nil, listed: nil, deletable: allowed
        )
        #expect(absent == .download)
        let held = LampSyncFilePlan.action(
            kind: .noteMedia, entry: entry,
            local: .init(path: path, changedSinceUpload: false, lastRevision: "old", savedAt: nil),
            deletedHere: nil, listed: nil, deletable: allowed
        )
        #expect(held == .init(upload: .ifAbsent, supersede: 100))
    }

    // MARK: - The deletion nobody here will carry out

    /// The shape the reading plan was actually in by the time anyone looked.
    /// The Mac had already reaped the file, so the server listed nothing,
    /// nothing was fetched and nothing was reaped: the pass did no work at
    /// this path at all and said nothing about it, pass after pass, while
    /// the plan sat on the phone. The record is what tells the two cases
    /// apart — a client that never had the file has none.
    @Test func adeletionNobodyHereWillCarryOutIsReportedWhenTheFileIsAlreadyGone() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"", deletedAt: 1_500)
        store.bodies[path] = nil
        store.revisions[path] = nil
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(library.installed.isEmpty)
        #expect(library.deleted.isEmpty, "nothing is deleted: the plan claims nothing here")
        #expect(outcome.reaped.isEmpty)
        #expect(outcome.fetchedAgain.isEmpty, "there is nothing to fetch")
        #expect(outcome.deletionsNotCarriedOut == [path])
    }

    /// With the file still on the server it is reaped, and the same silence
    /// followed: a reap deletes the server's copy and leaves this client's
    /// alone. Reported there too, and read before the reap, which is what
    /// forgets the record.
    @Test func adeletionNobodyHereWillCarryOutIsReportedWhenTheFileIsReaped() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(outcome.reaped == [path])
        #expect(library.deleted.isEmpty)
        #expect(outcome.deletionsNotCarriedOut == [path])
    }

    /// A client that says what it holds carries the deletion out, and is not
    /// reported. The same records and the same bundle: the claim is the only
    /// difference, which is the point of saying it.
    @Test func adeletionTheClientClaimsIsCarriedOutAndNotReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"", deletedAt: 1_500)
        let url = try makeFile("a plan")
        defer { try? FileManager.default.removeItem(at: url) }
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")
        let library = StubLibrary()

        let outcome = try await LampSyncBundlePass(
            store: store, library: library, source: source, now: { 2_000 }
        ).run(gathering: { gathered([local(path, url, "a plan")]) }, records: &records)

        #expect(library.deleted == [path])
        #expect(outcome.deletionsNotCarriedOut.isEmpty)
    }

    /// A deletion made here is why the tombstone is there. Claiming nothing
    /// at the path is right, and the record goes with the reap. Under a
    /// tombstone another device already wrote, which is where this and the
    /// case above look alike from the outside: the same bundle, the same
    /// records, the same empty claim. What this client deleted itself is the
    /// only thing that distinguishes them.
    @Test func adeletionMadeHereIsNotReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"plan-1\"")

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([], deletedLocally: [path: 1_600]) },
            records: &records
        )

        #expect(outcome.tombstoned == [path])
        #expect(outcome.deletionsNotCarriedOut.isEmpty)
    }

    /// The notes collection is the path no library deletes as a file: every
    /// note lives in it, and a tombstone an older client recorded is
    /// superseded rather than carried out. Nothing is waiting to happen, so
    /// there is nothing to report.
    @Test func atombstoneNoLibraryCarriesOutIsNotReported() async throws {
        let path = "Notes/notes.lamp"
        let store = try seeded(path: path, revision: "\"notes-1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"notes-1\"")

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(outcome.deletionsNotCarriedOut.isEmpty)
    }

    /// A deletion of something this client never installed: the ordinary
    /// case, and the one the record tells apart.
    @Test func adeletionOfApathThisClientNeverHadIsNotReported() async throws {
        let path = "Plans/plan-abc.lamp"
        let store = try seeded(path: path, revision: "\"plan-1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(gathering: { gathered([]) }, records: &records)

        #expect(outcome.deletionsNotCarriedOut.isEmpty)
    }

    /// And nothing is said about a kind this client does not sync. The phone
    /// takes no decks, so a deck deleted on the Mac is not a deletion the
    /// phone is failing to carry out.
    @Test func adeletionOfAkindThisClientDoesNotSyncIsNotReported() async throws {
        let path = "Workspaces/Presentations/d1.lampdeck"
        let store = try seeded(path: path, revision: "\"deck-1\"", deletedAt: 1_500)
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "\"deck-1\"")

        let outcome = try await LampSyncBundlePass(
            store: store, library: StubLibrary(), source: source, now: { 2_000 }
        ).run(
            gathering: { gathered([]) },
            records: &records,
            plannedKinds: { if case .module = $0 { true } else { false } }
        )

        #expect(outcome.deletionsNotCarriedOut.isEmpty)
    }

}

// MARK: - Doubles

final class StubLibrary: LampSyncPassLibrary, @unchecked Sendable {
    var asked: [Set<String>] = []
    var holdBack: (Set<String>) throws -> Set<String> = { _ in [] }
    var kept: LampSyncKeptExport?

    func heldBack(from publishing: Set<String>) async throws -> Set<String> {
        asked.append(publishing)
        return try holdBack(publishing)
    }

    func keptOverInstall(_ path: String) async throws -> LampSyncKeptExport? { kept }

    var installed: [String] = []
    var deleted: [String] = []
    var reconcileCalls = 0
    var reconciled: (([String: URL]) -> [String: URL]) = { _ in [:] }

    /// What this client holds afterwards, when it is not simply what
    /// arrived — an editable collection's own re-export.
    var heldAfterInstall: String?

    /// Called with each file installed from, before it is read: a test
    /// stands in for the phone's launch sweep here.
    var onInstall: ((String, URL) throws -> Void)?

    func install(_ path: String, from url: URL) async throws -> String? {
        try onInstall?(path, url)
        installed.append(path)
        return heldAfterInstall
    }

    /// Makes a merge fail, as writing a kept copy can.
    var reconcileFails = false
    struct ReconcileFailed: Error {}

    func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
        reconcileCalls += 1
        if reconcileFails { throw ReconcileFailed() }
        return reconciled(downloaded)
    }

    var moduleExportAgreed: Bool?
    func deleteLocally(_ path: String, agreedDigest: String?, moduleExportAgreed: Bool) async throws {
        self.moduleExportAgreed = moduleExportAgreed
        try await deleteLocally(path)
    }

    var deleteFails = false
    func deleteLocally(_ path: String) async throws {
        if deleteFails { throw CocoaError(.fileWriteNoPermission) }
        deleted.append(path)
    }

    /// Makes taking in a staged tree fail, as a workspace import can partway.
    var finishFails = false
    struct FinishFailed: Error {}

    /// Called where the Mac takes in a workspace tree — which is also where
    /// it compacts revision history, rewriting and deleting local files
    /// after the pass planned and before it publishes. A test stands in for
    /// that here.
    var onFinish: (() -> Void)?

    func finishInstalling() async throws {
        onFinish?()
        if finishFails { throw FinishFailed() }
    }
}

/// A WebDAV server with strong revisions, which records the order it was
/// asked to do things in — the order being what these tests are about.
private final class FakeStore: LampSyncRemoteStore, @unchecked Sendable {
    var bodies: [String: Data] = [:]
    var revisions: [String: String] = [:]
    var operations: [String] = []
    var refusedWrites: Set<String> = []
    var revisionAfterWrite: String?
    /// Some servers answer a PUT with no ETag at all.
    var namesRevisionOnWrite = true
    /// After a write, this many revision asks still answer with what was
    /// there before, as the user's Synology does for a moment after a PUT.
    var revisionLag = 0
    /// Called before each read of a path, with how many reads of it came
    /// before: a test stands in for another device writing in between.
    var beforeRead: ((String, Int) -> Void)?
    private var reads: [String: Int] = [:]
    private var lagging: [String: (left: Int, revision: String?)] = [:]
    private var counter = 0
    /// Paths whose reads and revision asks name no revision, as a WebDAV
    /// server that gives the bundle an ETag and its media none.
    var namesNoRevision: (String) -> Bool = { _ in false }
    /// A path a server that ignores case takes for another spelling's file.
    var sameFileAs: [String: String] = [:]

    func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
        operations.append("list \(directory)")
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        let entries = bodies.keys.filter { $0.hasPrefix(prefix) }.sorted().map { path in
            LampSyncRemoteEntry(
                path: path,
                name: String(path.dropFirst(prefix.count)),
                isDirectory: false,
                revision: revisions[path],
                modifiedAt: nil,
                size: Int64(bodies[path]?.count ?? 0)
            )
        }
        return entries.isEmpty ? nil : entries
    }

    func read(path: String) async throws -> LampSyncRemoteFile? {
        operations.append("read \(path)")
        beforeRead?(path, reads[path, default: 0])
        reads[path, default: 0] += 1
        let file = sameFileAs[path] ?? path
        guard let data = bodies[file] else { return nil }
        return LampSyncRemoteFile(data: data, revision: namesNoRevision(file) ? nil : revisions[file])
    }

    /// Dates each file read out to this, as a folder store's read keeps the
    /// date of the file it copies.
    var datesReads: Date?

    func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
        guard let file = try await read(path: path) else { return nil }
        try file.data.write(to: url, options: .atomic)
        if let datesReads {
            try FileManager.default.setAttributes([.modificationDate: datesReads], ofItemAtPath: url.path)
        }
        return LampSyncDownloadedFile(url: url, revision: file.revision)
    }

    func revision(path: String) async throws -> String? {
        operations.append("revision \(path)")
        if let left = failingRevisions[path], left > 0 {
            failingRevisions[path] = left - 1
            throw URLError(.timedOut)
        }
        if let lag = lagging[path], lag.left > 0 {
            lagging[path] = (lag.left - 1, lag.revision)
            return lag.revision
        }
        let file = sameFileAs[path] ?? path
        return namesNoRevision(file) ? nil : revisions[file]
    }

    /// The file each upload was sent from, so a test can show that it was
    /// not the candidate's own path.
    var sentFrom: [String: URL] = [:]
    /// Called with the file each upload is sent from, before it is read: a
    /// test stands in for the phone's launch sweep here.
    var beforeSend: ((URL) -> Void)?

    func write(
        fileAt url: URL,
        to path: String,
        condition: LampSyncWriteCondition
    ) async throws -> String? {
        sentFrom[path] = url
        beforeSend?(url)
        return try await write(
            Data(contentsOf: url, options: .alwaysMapped), to: path, condition: condition
        )
    }

    func write(
        _ data: Data,
        to path: String,
        condition: LampSyncWriteCondition
    ) async throws -> String? {
        operations.append("write \(path)")
        if refusedWrites.contains(path) {
            throw LampSyncConditionalWrite.WriteError.conflict
        }
        switch condition {
        case .ifAbsent where bodies[sameFileAs[path] ?? path] != nil:
            throw LampSyncConditionalWrite.WriteError.conflict
        case .ifRevision(let expected) where revisions[path] != expected:
            throw LampSyncConditionalWrite.WriteError.conflict
        default: break
        }
        counter += 1
        let revision = revisionAfterWrite ?? "\"\(path)-\(counter)\""
        if revisionLag > 0 { lagging[path] = (revisionLag, revisions[path]) }
        bodies[path] = data
        revisions[path] = revision
        return namesRevisionOnWrite ? revision : nil
    }

    /// Deletes of these paths fail this many more times, as on a dropped
    /// connection.
    var failingDeletes: [String: Int] = [:]
    /// Revision asks to fail, per path: a probe the server did not answer.
    var failingRevisions: [String: Int] = [:]
    struct DeleteFailed: Error {}

    func delete(path: String, condition: LampSyncWriteCondition) async throws {
        operations.append("delete \(path)")
        if let left = failingDeletes[path], left > 0 {
            failingDeletes[path] = left - 1
            throw DeleteFailed()
        }
        if case .ifRevision(let expected) = condition, revisions[path] != expected {
            throw LampSyncConditionalWrite.WriteError.conflict
        }
        bodies[path] = nil
        revisions[path] = nil
    }
}
