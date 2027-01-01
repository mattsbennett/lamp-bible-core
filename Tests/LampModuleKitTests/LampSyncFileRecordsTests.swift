import Foundation
@testable import LampModuleKit
import Testing

/// The Mac's own memory of what it uploaded and installed. Design B decides
/// whether to upload by comparing a file with this client's last upload rather
/// than with another client's bytes, so these records are the only place that
/// answer lives — and getting them wrong is not visible as an error, it is
/// visible as a library that re-uploads itself or as duplicate modules.
struct LampSyncFileRecordsTests {
    private func makeLibrary() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-records-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private let webDAV = LampSyncFileRecords.webDAVSource(
        URL(string: "https://dav.example.com/sync/")!
    )

    /// Which deck the agreed copy states is known of that copy alone.
    @Test func aStatedDeckGoesWithTheCopyItIsOf() throws {
        let source = "webdav:one", path = "Workspaces/Presentations/a_b.lampdeck"
        var agreed = LampSyncFileRecords()
        agreed.noteDeck("a/b", statedAt: path, in: source, digest: "a")
        #expect(agreed.record(path, in: source) == nil)
        agreed.recordUpload(path, in: source, digest: "a", revision: "1")
        agreed.noteDeck("other", statedAt: path, in: source, digest: "b")
        #expect(agreed.record(path, in: source)?.statedDeck == nil)
        for id in ["Cafe\u{301}", "Caf\u{e9}"] {
            agreed.noteDeck(id, statedAt: path, in: source, digest: "a")
            let read = try JSONDecoder().decode(LampSyncFileRecords.self, from: JSONEncoder().encode(agreed))
            #expect(LampExactID.same(read.record(path, in: source)?.statedDeck, id))
        }
        agreed.noteDeck("a/b", statedAt: path, in: source, digest: "a")

        func after(_ change: (inout LampSyncFileRecords) -> Void) -> String? {
            var records = agreed
            change(&records)
            return records.record(path, in: source)?.statedDeck
        }
        #expect(after { $0.confirmRecorded([path: "1"], in: source) } == "a/b")
        #expect(after { $0.recordSending(path, in: source, digest: "b") } == "a/b")
        #expect(after { $0.recordUpload(path, in: source, digest: "a", revision: "1") } == "a/b")
        #expect(after { $0.recordInstall(path, in: source, revision: "1", digest: "a") } == "a/b")
        #expect(after { $0.recordUpload(path, in: source, digest: "b", revision: "1") } == nil)
        #expect(after { $0.recordUpload(path, in: source, digest: "a", revision: "2") } == nil)
        #expect(after { $0.recordInstall(path, in: source, revision: "1", digest: "b") } == nil)
        #expect(after { $0.recordInstall(path, in: source, revision: "2", digest: "a") } == nil)
        #expect(after { $0.recordInstall(path, in: source, revision: "1") } == nil)
    }

    /// Anything less than certain is no answer.
    @Test func aStatedDeckIsAnsweredOnlyOfTheServersOwnCopy() {
        let source = "webdav:one", path = "Workspaces/Presentations/Caf\u{e9}.lampdeck"
        var agreed = LampSyncFileRecords()
        agreed.recordUpload(path, in: source, digest: "a", revision: "\"1\"")
        #expect(agreed.deckStated(at: path, revision: "1", in: source) == nil)
        agreed.noteDeck("a/b", statedAt: path, in: source, digest: "a")

        func stated(at path: String = path, revision: String? = "1", _ change: (inout LampSyncFileRecords) -> Void = { _ in }) -> String? {
            var records = agreed
            change(&records)
            return records.deckStated(at: path, revision: revision, in: source)
        }
        #expect(stated() == "a/b")
        #expect(stated { $0.confirmRecorded([path: "\"1\""], in: source) } == "a/b")
        #expect(stated(at: "Workspaces/Presentations/Cafe\u{301}.lampdeck") == nil)
        #expect(stated(revision: "2") == nil)
        #expect(stated(revision: nil) == nil)
        #expect(stated(revision: nil) { $0.sources[source]?.files[path]?.pendingRevision = nil } == nil)
        #expect(stated { $0.recordSending(path, in: source, digest: "b") } == nil)
        #expect(stated { $0.sources[source]?.files[path]?.unanswered = [] } == "a/b")
        #expect(stated { $0.sources[source]?.filesOfAnother = [path] } == nil)
        #expect(stated { $0.sources[source]?.isBetweenAccounts = true } == nil)
    }

    /// Found in step at another account with no revision, the file is whose
    /// it was, whether or not its deck was known.
    @Test(arguments: [false, true]) func forgettingADeckExchangesNothing(known: Bool) {
        let source = "webdav:one", path = "Workspaces/Presentations/a_b.lampdeck"
        var records = LampSyncFileRecords()
        _ = records.beginPass(in: source, as: "user:x")
        records.recordInstall(path, in: source, revision: "1", digest: "a")
        records.recordSending(path, in: source, digest: "b")
        if known { records.noteDeck("a/b", statedAt: path, in: source, digest: "a") }
        let start = records
        _ = records.beginPass(in: source, as: "user:y")
        records.recordUpload(path, in: source, digest: "a", revision: nil)
        records.endPass(in: source, as: "user:y", since: start, manifest: .init(), listing: [path: "2"])
        #expect(records.servers(holding: path).isEmpty)
    }

    /// Unanswered uploads are told from what the server is known to have.
    @Test func anUnansweredUploadIsKeptUntilOneIsAnswered() throws {
        let source = "webdav:one", path = "Workspaces/Presentations/sunday.lampdeck"
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: source, revision: "1", digest: "a")
        for digest in ["b", "c", "b"] { records.recordSending(path, in: source, digest: digest) }
        #expect(records.record(path, in: source)?.unanswered == ["c", "b"])
        #expect(records.record(path, in: source)?.uploadedDigest == "a")
        #expect(records.record(path, in: source)?.effectiveRevision == "1")
        #expect(records.changedSinceUpload(path, in: source, digest: "a"))
        #expect(records.changedSinceUpload(path, in: source, digest: "b"))

        // An older Lamp reads the rest, and what one wrote is still read.
        struct Older: Decodable {
            struct Record: Decodable { let uploadedDigest: String?, installedRevision: String? }
            struct Source: Decodable { let files: [String: Record] }
            let formatVersion: Int, sources: [String: Source]
        }
        let older = try JSONDecoder().decode(Older.self, from: JSONEncoder().encode(records))
        #expect(older.formatVersion == 1)
        #expect(older.sources[source]?.files[path]?.uploadedDigest == "a")
        #expect(older.sources[source]?.files[path]?.installedRevision == "1")
        let written = Data(#"{"formatVersion":1,"sources":{"webdav:one":{"files":{"x":{"uploadedDigest":"a"}},"highlightModuleIDsBySet":{}}}}"#.utf8)
        let read = try JSONDecoder().decode(LampSyncFileRecords.self, from: written)
        #expect(read.record("x", in: source)?.unanswered == nil)
        #expect(!read.changedSinceUpload("x", in: source, digest: "a"))

        var taken = records
        taken.recordUpload(path, in: source, digest: "b", revision: "2")
        #expect(taken.record(path, in: source)?.unanswered == nil)
        records.recordInstall(path, in: source, revision: "2", digest: "d")
        #expect(records.record(path, in: source)?.unanswered == nil)

        for number in 0...LampSyncFileRecords.mostUnanswered { records.recordSending(path, in: source, digest: "\(number)") }
        #expect(records.record(path, in: source)?.unanswered?.count == LampSyncFileRecords.mostUnanswered)
        #expect(records.record(path, in: source)?.unanswered?.last == "\(LampSyncFileRecords.mostUnanswered)")
    }

    @Test func datingWithoutAnActiveSourceRecognisesAgreedAndUnknownBytes() {
        let path = "Notes/study.lamp"
        var records = LampSyncFileRecords()
        let unknown = LampSyncFileRecords.Record(installedRevision: "old")
        records.sources["first", default: .init()].files[path] = unknown
        let match = LampSyncFileRecords.Record(uploadedDigest: "agreed")
        records.sources["second", default: .init()].files[path] = match
        #expect(records.recordForDatingInstalledModule(path, in: nil, digest: "agreed") == match)
        #expect(records.recordForDatingInstalledModule(path, in: nil, digest: "other") == unknown)
    }

    @Test func recoveryDistinguishesMissingEmptyAndUnreadableRecords() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = LampSyncFileRecords.url(inLibraryAt: root)
        #expect(try LampSyncFileRecords.readIfPresent(fromLibraryAt: root) == nil)
        let empty = LampSyncFileRecords()
        try empty.save(toLibraryAt: root)
        #expect(try LampSyncFileRecords.readIfPresent(fromLibraryAt: root) == empty)

        try Data("broken".utf8).write(to: url)
        #expect(throws: (any Error).self) { try LampSyncFileRecords.readIfPresent(fromLibraryAt: root) }
        var newer = empty
        newer.formatVersion += 1
        try newer.save(toLibraryAt: root)
        #expect(throws: (any Error).self) { try LampSyncFileRecords.readIfPresent(fromLibraryAt: root) }

        let target = root.appendingPathComponent("target")
        try empty.save(toLibraryAt: target)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: LampSyncFileRecords.url(inLibraryAt: target))
        #expect(throws: (any Error).self) { try LampSyncFileRecords.readIfPresent(fromLibraryAt: root) }
        #expect(LampSyncFileRecords.load(fromLibraryAt: root) == empty)
    }

    @Test func recordsWithoutOffersKeepTheirFields() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }
        let url = LampSyncFileRecords.url(inLibraryAt: library)
        let old = Data("""
        {"formatVersion":1,"sources":{"source":{
          "files":{"Notes/notes.lamp":{"uploadedDigest":"sha","installedRevision":"r1","pendingRevision":"r2"}},
          "highlightModuleIDsBySet":{"set-1":"psalms"}
        }}}
        """.utf8)
        try old.write(to: url)
        let records = try #require(try LampSyncFileRecords.readIfPresent(fromLibraryAt: library))
        let record = try #require(records.record("Notes/notes.lamp", in: "source"))
        #expect(record.offered == nil)
        #expect(record.uploadedDigest == "sha")
        #expect(record.installedRevision == "r1")
        #expect(record.pendingRevision == "r2")
        try records.save(toLibraryAt: library)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary
        let original = try JSONSerialization.jsonObject(with: old) as? NSDictionary
        #expect(saved == original)
    }

    @Test func recordsSurviveARoundTripThroughTheLibrary() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }

        var records = LampSyncFileRecords()
        records.recordUpload(
            "Notes/notes.lamp", in: webDAV,
            digest: "sha-notes", revision: "\"notes-v2\""
        )
        records.setHighlightModuleID("psalms-set", forSet: "set-1", in: webDAV)
        try records.save(toLibraryAt: library)

        let reloaded = LampSyncFileRecords.load(fromLibraryAt: library)
        #expect(reloaded == records)
        #expect(reloaded.record("Notes/notes.lamp", in: webDAV)?.uploadedDigest == "sha-notes")
        #expect(reloaded.highlightModuleID(forSet: "set-1", in: webDAV) == "psalms-set")
    }

    /// Local state must never reach the server. It is kept in a dot-prefixed
    /// file for that reason, and archive creation skips dot-prefixed
    /// components — proved here against the real archive builder rather than
    /// by trusting the filename.
    @Test func theRecordsFileCannotTravelInAnArchive() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }

        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "d", revision: "r")
        try records.save(toLibraryAt: library)
        try Data("a real payload".utf8).write(
            to: library.appendingPathComponent("manifest.json")
        )

        let archive = try LampSyncArchive.create(from: library)
        #expect(archive.entries.map(\.path) == ["manifest.json"])
    }

    @Test func eachSourceKeepsItsOwnRecordsAndCanBeDiscardedAlone() throws {
        let folder = LampSyncFileRecords.folderSource(URL(fileURLWithPath: "/Users/x/Lamp"))
        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "web", revision: "\"w1\"")
        records.recordUpload("Notes/notes.lamp", in: folder, digest: "fold", revision: "sha256:ff")

        // A revision from one provider means nothing in the other's namespace.
        #expect(records.record("Notes/notes.lamp", in: webDAV)?.uploadedDigest == "web")
        #expect(records.record("Notes/notes.lamp", in: folder)?.uploadedDigest == "fold")

        records.removeSource(folder)
        #expect(records.record("Notes/notes.lamp", in: folder) == nil)
        #expect(records.record("Notes/notes.lamp", in: webDAV)?.uploadedDigest == "web")
    }

    @Test func forgettingAFileForgetsItsOffersAtThatSource() {
        let folder = LampSyncFileRecords.folderSource(URL(fileURLWithPath: "/Users/x/Lamp"))
        let path = "Notes/notes.lamp"
        var records = LampSyncFileRecords()
        for source in [webDAV, folder] {
            records.recordInstall(path, in: source, revision: "r1")
            records.rememberOffers(["x": "1"], at: path, in: source)
        }
        records.forget(path, in: webDAV)
        records.recordInstall(path, in: webDAV, revision: "r2")
        #expect(records.record(path, in: webDAV)?.offered == nil)
        #expect(records.record(path, in: folder)?.offered == ["x": "1"])
    }

    @Test func aFileThisClientHasNeverUploadedCountsAsChanged() {
        var records = LampSyncFileRecords()
        // No record at all: the plan must not read this as "already uploaded"
        // and skip it, nor as grounds to write over a server copy never seen.
        #expect(records.changedSinceUpload("Translations/kjv.lamp", in: webDAV, digest: "a"))

        records.recordUpload("Translations/kjv.lamp", in: webDAV, digest: "a", revision: "\"v1\"")
        #expect(!records.changedSinceUpload("Translations/kjv.lamp", in: webDAV, digest: "a"))
        #expect(records.changedSinceUpload("Translations/kjv.lamp", in: webDAV, digest: "b"))
    }

    @Test func aWrittenRevisionStaysPendingUntilABundleNamesIt() {
        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "d1", revision: "\"v1\"")

        // A pass writes its files, then makes one bundle update. Until that
        // update lands, the write is real but unrecorded — and it is still the
        // newest thing this client knows, so it is what to plan against.
        let pending = records.record("Notes/notes.lamp", in: webDAV)
        #expect(pending?.pendingRevision == "\"v1\"")
        #expect(pending?.installedRevision == nil)
        #expect(pending?.effectiveRevision == "\"v1\"")

        records.confirmRecorded(["Notes/notes.lamp": "\"v1\""], in: webDAV)
        let confirmed = records.record("Notes/notes.lamp", in: webDAV)
        #expect(confirmed?.pendingRevision == nil)
        #expect(confirmed?.installedRevision == "\"v1\"")
    }

    @Test func aBundleDoesNotConfirmAWriteMadeAfterItWasBuilt() {
        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "d1", revision: "\"v1\"")
        // The file was written again before the bundle naming v1 was applied.
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "d2", revision: "\"v2\"")

        records.confirmRecorded(["Notes/notes.lamp": "\"v1\""], in: webDAV)
        let record = records.record("Notes/notes.lamp", in: webDAV)
        #expect(record?.pendingRevision == "\"v2\"", "v2 is still unrecorded and must stay pending")
        #expect(record?.installedRevision == nil)
    }

    @Test func installingAFileClearsWhatThisClientHadUploaded() {
        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "mine", revision: "\"v1\"")
        records.recordInstall("Notes/notes.lamp", in: webDAV, revision: "\"v2\"")

        let record = records.record("Notes/notes.lamp", in: webDAV)
        #expect(record?.installedRevision == "\"v2\"")
        #expect(record?.uploadedDigest == nil, "an imported file has no last upload from here")
        // So the next pass compares by value and republishes this client's own
        // encoding, rather than believing the imported bytes were its own.
        #expect(records.changedSinceUpload("Notes/notes.lamp", in: webDAV, digest: "mine"))
    }

    @Test func seedingFillsOnlyWhatIsMissing() {
        var records = LampSyncFileRecords()
        records.setHighlightModuleID("learned-from-server", forSet: "set-1", in: webDAV)
        records.seedHighlightModuleIDs(
            ["set-1": "stale-default", "set-2": "from-defaults"], in: webDAV
        )

        #expect(records.highlightModuleID(forSet: "set-1", in: webDAV) == "learned-from-server")
        #expect(records.highlightModuleID(forSet: "set-2", in: webDAV) == "from-defaults")
    }

    @Test func damagedOrNewerRecordsStartFreshRatherThanFailing() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }
        let url = LampSyncFileRecords.url(inLibraryAt: library)

        try Data("{ not json".utf8).write(to: url)
        #expect(LampSyncFileRecords.load(fromLibraryAt: library).sources.isEmpty)

        // Every record here can be rebuilt by comparing with the server, so a
        // newer format costs one re-comparison rather than a refusal to sync.
        try Data(#"{"formatVersion":99,"sources":{}}"#.utf8).write(to: url)
        #expect(LampSyncFileRecords.load(fromLibraryAt: library).sources.isEmpty)
    }

    @Test func aLocalIsBuiltInTheFormThePlanReads() {
        var records = LampSyncFileRecords()
        records.recordUpload("Notes/notes.lamp", in: webDAV, digest: "d1", revision: "\"v1\"")

        let unchanged = records.local("Notes/notes.lamp", in: webDAV, digest: "d1", savedAt: 42)
        #expect(unchanged.path == "Notes/notes.lamp")
        #expect(!unchanged.changedSinceUpload)
        #expect(unchanged.lastRevision == "\"v1\"")
        #expect(unchanged.savedAt == 42)

        let edited = records.local("Notes/notes.lamp", in: webDAV, digest: "d2", savedAt: 43)
        #expect(edited.changedSinceUpload)
    }
}
