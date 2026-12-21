import Foundation
import LampModuleKit

/// When this client last saved each thing it publishes.
///
/// The plan needs it to decide one question: a file deleted on another device
/// and edited here *since* survives and goes back up, while one last touched
/// before the deletion goes. Without a time it can only assume the second, so
/// a collection edited here after another device deleted it would be deleted
/// rather than kept — someone's writing, lost to a rule meant to protect it.
///
/// Times are milliseconds since 1970, as the manifest records them.
public enum LampSyncSavedAt {
    /// A collection's last save, from the ledger that records a presence for
    /// every item as it is written.
    public static func lastSaved(
        _ kind: LampPersonalItemKind,
        in ledger: LampPersonalDeletionLedger
    ) -> Int64? {
        (ledger.entries[kind] ?? [:]).values.compactMap(\.presentSince).max()
    }

    public static func milliseconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1_000)
    }

    /// A download dates the file on arrival. Only changed bytes or a
    /// deletion of the agreed copy tell us the writer saved it here.
    public static func documentSavedAt(
        digest: String, agreedDigest: String?, modified: Date, madeAgain: Bool
    ) -> Int64? {
        guard madeAgain || digest != agreedDigest else { return nil }
        return milliseconds(modified)
    }

    /// Marks follow a surviving document even when unchanged. A later
    /// unsent edit of the marks can also survive a deletion on its own.
    public static func documentMarksSavedAt(
        document: Int64?, digest: String, agreedDigest: String?, modified: Date?
    ) -> Int64? {
        guard digest != agreedDigest, let modified else { return document }
        return max(document ?? .min, milliseconds(modified))
    }

    /// The two sides see the same deletion and write, or later ones. A
    /// sweep can therefore never exceed this bound, even on a retry.
    static func keptSavedAt(deletion: Int64?, written: Int64?, deletedAt: Int64?, saved: Int64?) -> Int64? {
        guard let deletion, let deletedAt,
              deletedAt <= LampWritingDocumentStore.deletionStamp(written: written, deletion: deletion)
        else { return saved }
        return max(saved ?? .min, deletedAt == .max ? deletedAt : deletedAt + 1)
    }

    /// A download can arrive after its deletion elsewhere. Even picking the
    /// agreed bytes again looks like a touch. Only a new path or a known
    /// change of bytes dates a choice, on this device's clock. Pass the
    /// record for dating across sources. The epoch marks a fetch or restore.
    public static func installedModuleSavedAt(
        digest: String, record: LampSyncFileRecords.Record?, modified: Date
    ) -> Int64? {
        guard modified.timeIntervalSince1970 != 0 else { return nil }
        if let record {
            guard let agreed = record.uploadedDigest, agreed != digest else { return nil }
        }
        return milliseconds(modified)
    }

    /// A queued removal means the agreed copy is gone, even before the
    /// pass forgets its records. A fetch or restore is still undated.
    package static func installedChoice(
        path: String, digest: String, modified: Date, records: LampSyncFileRecords?,
        source: String?, removedHere: Bool
    ) -> Int64? {
        guard modified.timeIntervalSince1970 != 0 else { return nil }
        if removedHere { return milliseconds(modified) }
        guard let records else { return nil }
        let record = records.recordForDatingInstalledModule(path, in: source, digest: digest)
        return installedModuleSavedAt(digest: digest, record: record, modified: modified)
    }

    /// An undated copy alone says nothing about what a server has seen.
    package static func arrivalAgreed(
        path: String, digest: String, records: LampSyncFileRecords?, removedHere: Bool
    ) -> Bool {
        guard !removedHere, let records else { return false }
        return records.agreedAtAnySource(path, digest: digest)
    }

    /// When both copies changed, compare the choice dated by
    /// `installedChoice` with the upload, even if the other
    /// device chose its file long before uploading it.
    static func prefersLocalInstall(savedAt: Int64?, over entry: LampSyncLibraryManifest.Entry?) -> Bool {
        guard let savedAt, let entry, entry.isMember, let written = entry.presentSince else { return false }
        return savedAt > written
    }

    /// The collections, editable modules and decks, by the path each is published at.
    public static func paths(
        notesLastSaved: Int64?,
        writingsLastSaved: Date?,
        highlightSets: [(setID: String, lastModified: Date)],
        highlightModuleIDs: [String: String],
        highlightSetsPresentSince: (_ setID: String) -> Int64? = { _ in nil },
        decks: [(path: String, modifiedAt: Date)],
        editableModules: [(id: String, kind: LampModuleKind, savedAt: Int64?)] = []
    ) -> [String: Int64] {
        var savedAt: [String: Int64] = [:]
        if let notesLastSaved,
           let path = try? LampSyncFolderLayout.modulePath(
               kind: .notes, moduleID: LampSyncLocalDeletion.notesCollectionID
           ) {
            savedAt[path] = notesLastSaved
        }
        if let writingsLastSaved,
           let path = try? LampSyncFolderLayout.modulePath(
               kind: .devotionals, moduleID: LampSyncLocalDeletion.writingCollectionID
           ) {
            savedAt[path] = milliseconds(writingsLastSaved)
        }
        for set in highlightSets {
            guard let moduleID = highlightModuleIDs[set.setID],
                  let path = try? LampSyncFolderLayout.modulePath(
                      kind: .highlights, moduleID: moduleID
                  )
            else { continue }
            // The ledger's record of its last save, where there is one: a
            // time on the clock, exact, and after any deletion it undoes, so a
            // set made again in the second it was deleted reads as after that
            // deletion. The set's own second only where there is none: it can
            // be another device's, or dated past the clock so it doesn't go
            // back, and read as a save it outlived a deletion made after it.
            savedAt[path] = highlightSetsPresentSince(set.setID) ?? milliseconds(set.lastModified)
        }
        for module in editableModules {
            guard let time = module.savedAt, let path = try? LampSyncFolderLayout.modulePath(
                kind: LampSyncContentKind(module.kind), moduleID: module.id
            ) else { continue }
            savedAt[path] = time
        }
        for deck in decks {
            savedAt[deck.path] = milliseconds(deck.modifiedAt)
        }
        return savedAt
    }
}
