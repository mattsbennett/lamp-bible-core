import Foundation
import LampCore
import LampModuleKit
import Testing

/// A media file whose owner the library no longer has is still a file the
/// library holds, and the gather has to say so.
///
/// `../../lamp-bible-core/Documentation/ScalabilityPlan.md`, the faults the
/// unclaimed-install reports turned up once they were audible. Nothing lists
/// media, so `LampSyncFilePlan.change`'s media branch downloads any media
/// member with no local copy **unconditionally** — then `install` writes it
/// where it already was, and the next pass does it again. Five pictures on
/// the owner's library were doing that, for a writing the deletion ledger
/// records neither as present nor as deleted.
struct OrphanedMediaIsHeldTests {
    private func library() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-orphan-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func writeMedia(
        in library: URL, scope: LampMediaScope, owner: String, named name: String
    ) throws -> URL {
        let directory = library
            .appendingPathComponent("Media", isDirectory: true)
            .appendingPathComponent(scope.folder, isDirectory: true)
            .appendingPathComponent(owner, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data("a picture".utf8).write(to: url)
        return url
    }

    /// The shape measured on the real library: no writings at all, and five
    /// pictures left behind under one writing's id.
    @Test func claimsApictureWhoseWritingTheLibraryNoLongerHas() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let orphan = "DAE17410-9918-4F80-8143-94211250BEE9"
        for name in ["one.jpg", "two.jpg"] {
            _ = try writeMedia(in: root, scope: .devotional, owner: orphan, named: name)
        }

        let gathered = LampSyncLocalFiles.devotionalMedia(
            for: [], remoteModuleID: "writing", inLibraryAt: root,
            members: [
                "WritingMedia/writing/\(orphan)/one.jpg",
                "WritingMedia/writing/\(orphan)/two.jpg",
            ]
        )

        #expect(gathered.candidates.map(\.path).sorted() == [
            "WritingMedia/writing/\(orphan)/one.jpg",
            "WritingMedia/writing/\(orphan)/two.jpg",
        ])
        #expect(gathered.candidates.allSatisfy { $0.kind == .devotionalMedia })
        #expect(gathered.missing.isEmpty)
    }

    @MainActor @Test func picturesTheLedgerDoesNotRecordAreStillClaimed() async throws {
        let client = try LampSyncLibraryPassInstallChecksTests.Client()
        defer { client.remove() }
        let owner = "DAE17410-9918-4F80-8143-94211250BEE9"
        let path = "WritingMedia/writing/\(owner)/one.jpg"
        let url = try writeMedia(in: client.library.rootURL, scope: .devotional, owner: owner, named: "one.jpg")
        let revision = try await client.store.write(fileAt: url, to: path, condition: .ifAbsent)
        let livePath = "WritingMedia/writing/live/two.jpg"
        let live = try writeMedia(in: client.library.rootURL, scope: .devotional, owner: "live", named: "two.jpg")
        let liveRevision = try await client.store.write(fileAt: live, to: livePath, condition: .ifAbsent)
        let manifest = try LampSyncLibraryManifest().recordingWrite(path, revision: revision, replacing: nil, at: 1)
            .recordingWrite(livePath, revision: liveRevision, replacing: nil, at: 1)
        try await client.store.seed(.init(manifest: manifest))
        var records = LampSyncFileRecords()
        records.recordInstall(path, in: client.source, revision: revision, digest: try LampSyncContentRevision.digest(forFileAt: url))
        try records.save(toLibraryAt: client.library.rootURL)
        // Run the sweep for a real deletion alongside the unrecorded folder.
        try await client.library.savePersonalDevotional(.init(
            id: "gone", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Gone", content: "Text"
        ))
        try await client.library.deletePersonalDevotional(id: "gone")
        try await client.library.savePersonalDevotional(.init(
            id: "live", moduleID: LampPersonalModule.writing.id, moduleName: "Writing", title: "Live", content: "Text",
            mediaJSON: #"[{"id":"pic","type":"image","filename":"two.jpg"}]"#
        ), preserveLastModified: true)
        try #require(try await client.library.personalDeletionLedger().entry(.devotional, "live") == nil)
        try await confirmation { logged in
            _ = try await client.pass(log: { _, message, _ in
                if message.hasSuffix("unrecorded but still claimed 1") { logged() }
            }, openWritings: { [] })
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(client.store.downloads(of: path) == 0)
        #expect(client.lastOutcome?.written?.bundle.manifest.entry(at: path)?.isMember == true)
        // A presence can arrive before the row that would own the folder.
        var ledger = LampPersonalDeletionLedger()
        ledger.recordPresence(.devotional, owner, at: 1)
        try await client.library.mergePersonalDeletionLedger(ledger)
        try await confirmation { logged in
            _ = try await client.pass(log: { _, message, _ in
                if message.hasSuffix("unrecorded but still claimed 1") { logged() }
            }, openWritings: { [] })
        }
        try await confirmation { logged in
            _ = try await client.pass(log: { _, message, _ in
                if message.hasSuffix("unrecorded but still claimed 0") { logged() }
            }, openWritings: { [owner.lowercased()] })
        }
    }

    /// A note's picture whose note is gone, the same way: one hole, both
    /// scopes.
    @Test func claimsAnotePictureWhoseNoteTheLibraryNoLongerHas() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeMedia(in: root, scope: .note, owner: "14007001", named: "tomb.png")

        let gathered = LampSyncLocalFiles.noteMedia(
            for: [], remoteModuleID: "personal-notes", inLibraryAt: root,
            members: ["NoteMedia/personal-notes/14007001/tomb.png"]
        )

        #expect(gathered.candidates.map(\.path) == ["NoteMedia/personal-notes/14007001/tomb.png"])
        #expect(gathered.candidates.allSatisfy { $0.kind == .noteMedia })
    }

    /// A file an owner refers to keeps the candidate the owner produced, so
    /// nothing is claimed twice and the owner's own error reporting is
    /// unchanged.
    @Test func doesNotClaimApictureTwice() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let reference = LampDevotionalMediaReference(
            id: "ref-held", type: .image, filename: "held.jpg", mimeType: "image/jpeg"
        )
        let writing = LampDevotional(
            id: "W1",
            moduleID: "personal-devotionals",
            moduleName: "Writing",
            title: "A lamp",
            content: "Light on the water.",
            mediaJSON: String(decoding: try JSONEncoder().encode([reference]), as: UTF8.self)
        )
        _ = try writeMedia(in: root, scope: .devotional, owner: "W1", named: "held.jpg")

        let gathered = LampSyncLocalFiles.devotionalMedia(
            for: [writing], remoteModuleID: "writing", inLibraryAt: root,
            members: ["WritingMedia/writing/W1/held.jpg"]
        )

        #expect(gathered.candidates.map(\.path) == ["WritingMedia/writing/W1/held.jpg"])
    }

    /// A link is not published, as `decisions/0010` has it: a pass publishes
    /// only an ordinary file.
    @Test func doesNotClaimAlink() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let real = try writeMedia(in: root, scope: .devotional, owner: "W1", named: "real.jpg")
        let link = real.deletingLastPathComponent().appendingPathComponent("link.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let gathered = LampSyncLocalFiles.devotionalMedia(
            for: [], remoteModuleID: "writing", inLibraryAt: root,
            members: [
                "WritingMedia/writing/W1/real.jpg", "WritingMedia/writing/W1/link.jpg",
            ]
        )

        #expect(gathered.candidates.map(\.path) == ["WritingMedia/writing/W1/real.jpg"])
    }

    /// A picture the manifest does not name is **not** claimed, because a
    /// candidate at an unnamed path is *uploaded*.
    ///
    /// Deleting a writing leaves its attachments on disk. If it was deleted
    /// before its first sync, nothing on the server names them — and
    /// volunteering them here would publish pictures the reader deleted. A
    /// reviewer caught this: disk discovery may only answer "that member is
    /// here".
    @Test func doesNotVolunteerApictureNobodyNames() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeMedia(in: root, scope: .devotional, owner: "W-never-synced", named: "gone.jpg")

        let gathered = LampSyncLocalFiles.devotionalMedia(
            for: [], remoteModuleID: "writing", inLibraryAt: root,
            members: ["WritingMedia/writing/W-other/kept.jpg"]
        )

        #expect(gathered.candidates.isEmpty)
    }

    /// A notes *module*'s pictures live under `Media/Notes/module-<id>/` and
    /// are gathered elsewhere under their own member paths, so the scan must
    /// not invent a verse-owner path for them. The member list is what keeps
    /// them out.
    @Test func doesNotClaimAnotesModulesPicturesAsAverseOwners() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeMedia(in: root, scope: .note, owner: "module-nic", named: "plate.png")

        let gathered = LampSyncLocalFiles.noteMedia(
            for: [], remoteModuleID: "personal-notes", inLibraryAt: root,
            members: ["NoteMedia/personal-notes/14007001/tomb.png"]
        )

        #expect(gathered.candidates.isEmpty)
    }

    /// A library with no `Media` folder at all answers nothing, rather than
    /// failing.
    @Test func answersNothingWithNoMediaFolder() throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }

        let gathered = LampSyncLocalFiles.devotionalMedia(
            for: [], remoteModuleID: "writing", inLibraryAt: root,
            members: ["WritingMedia/writing/W1/anything.jpg"]
        )

        #expect(gathered.candidates.isEmpty)
    }
}
