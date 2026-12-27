import Foundation
import LampModuleKit

/// The Mac's one-time move of a library it kept into the per-file layout.
///
/// It moves only what lives nowhere else under that layout: the Mac's
/// settings, the phone's settings, the shared preferences and both deletion
/// ledgers, which become the first bundle. The library's content it does not
/// copy. The Mac publishes that from its library on its next pass, as every
/// pass does: installed modules by `syncPath()`, personal modules in the
/// phone's format, media, decks and workspace files. Files already on the
/// server in the per-file layout, the phone's and the copies the Mac's
/// compatibility publisher wrote, are adopted by that pass, never written
/// over.
///
/// So what only the archive held is not brought across: the Mac imports no
/// archive, and publishes its own library. On WebDAV the Mac keeps the
/// archive on the server, at a path of its own, before calling this; on a
/// folder the old tree stays where it is. `archive` is what the Mac read when
/// the move was pressed — on WebDAV the archive at `revision`, on a folder
/// the tree it captured. The bundle is written over the archive only while it
/// is still at that revision, and on a folder only where nothing is yet. Run
/// again, it finds the bundle and writes nothing; a second Mac migrating at
/// the same time has its write refused and returns the first Mac's bundle.
///
/// Nothing old is deleted: the archive is replaced at its path once the Mac
/// has kept it, and a folder's old tree stays where it is. Ask the person to
/// update their other devices first. A device still on format 1 or 2 stops
/// receiving deletions once the bundle is written, and the Mac's folder sync
/// before it, which never reads the bundle, stops at the files it does not
/// recognise.
public enum LampSyncLibraryMigration {
    public enum MigrationError: Error, Equatable, LocalizedError {
        /// An entry the migration cannot place: not a setting or ledger it
        /// carries, not content the Mac publishes from its library, not the
        /// old layout's bookkeeping. It stops rather than lose it.
        case unknownEntry(String)
        /// The library is empty, or only the phone kept it.
        case notTheMacsLibrary
        /// The archive moved since the Mac imported it, or the library is not
        /// the kind it imported: import again, then migrate.
        case importAgain

        public var errorDescription: String? {
            switch self {
            case .unknownEntry(let path): "The library holds a file the move does not know: \(path)."
            case .notTheMacsLibrary: "This library was not kept by the Mac, so the Mac does not move it."
            case .importAgain: "The library changed since it was last synced. Sync, then move it."
            }
        }
    }

    /// What becomes of one entry of the archive or folder tree.
    /// (`Verification/SyncMerge.lean`: `entryFate`.)
    public enum Fate: Equatable, Sendable {
        /// Moved into the first bundle.
        case carried
        /// Content the Mac publishes from its library on its next pass.
        case republished
        /// Already a per-file layout file where it stands; the next pass
        /// adopts it.
        case inPlace
        /// The old layout's bookkeeping, or a retired alias's copy, with
        /// nothing to carry.
        case dropped
        /// Stops the migration.
        case unknown
    }

    private static let carriedPaths: Set<String> = [
        LampPortableBackupLayout.settingsPath,
        LampSyncSettingsArchive.path,
        LampPortableBackupLayout.sharedPreferencesPath,
        LampPortableBackupLayout.deletionLedgerPath,
        LampPresentationDeckPortableLayout.deletionsPath,
    ]

    private static let droppedPaths: Set<String> = [
        LampSyncSettingsArchive.legacyManifestPath,
        LampPortableBackupLayout.compatibilityManifestPath,
        LampPortableBackupLayout.manifestPath,
        LampSyncFolderPublisher.snapshotPath,
        LampSyncLayout.archiveIndexPath,
    ]

    /// The old layout's content folders, which the Mac's library holds.
    private static let republishedDirectories: Set<String> = [
        LampPortableBackupLayout.modulesDirectory,
        LampPortableBackupLayout.studyDirectory,
        LampPortableBackupLayout.mediaDirectory,
        LampPortableBackupLayout.compatibleDirectory,
        LampPortableBackupLayout.workspacesDirectory,
    ]

    public static func fate(of path: String) -> Fate {
        let components = LampPath.components(path)
        if components.contains(where: { $0.unicodeScalars.first == "." }) { return .dropped }
        if carriedPaths.contains(path) { return .carried }
        if droppedPaths.contains(path) || LampSyncFolderLayout.isRetiredAlias(path) { return .dropped }
        guard components.count >= 2, components.allSatisfy(LampPath.isComponent) else { return .unknown }
        let head = components[0]
        // The portable tree's writings are JSON documents; a writing in the
        // per-file layout is a `.lamp` module in the same folder.
        if head == LampPortableBackupLayout.devotionalsDirectory, components.count == 2,
           LampPath.hasSuffix(".json", in: components[1].lowercased()) {
            return .republished
        }
        if republishedDirectories.contains(head) { return .republished }
        // A per-file file at format 3's writing paths is in place too: the
        // move carries it to format 4's (`inPlaceFormatThreeFiles`).
        if LampSyncFolderLayout.kind(of: path) != nil
            || LampSyncFolderLayout.formatFourPath(ofFormatThree: path) != nil {
            return .inPlace
        }
        return .unknown
    }

    /// The files in place at format 3's writing paths, which the move copies
    /// to format 4's before it writes the first bundle, so the pass after
    /// finds them where it lists.
    public static func inPlaceFormatThreeFiles(in archive: LampSyncArchive) -> [String] {
        archive.entries.map(\.path).filter { path in
            guard fate(of: path) == .inPlace,
                  let target = LampSyncFolderLayout.formatFourPath(ofFormatThree: path) else { return false }
            return target != path
        }.sorted()
    }

    /// Every entry the move cannot place, so the Mac can name them all
    /// before it asks the person, rather than stop at the first.
    public static func unplaceableEntries(in archive: LampSyncArchive) -> [String] {
        archive.entries.map(\.path).filter { fate(of: $0) == .unknown }.sorted()
    }

    /// The first bundle: every setting and ledger the archive holds. Throws
    /// for an entry it cannot place, before anything is written.
    public static func firstBundle(from archive: LampSyncArchive) throws -> LampSyncSettingsBundle {
        var bundle = LampSyncSettingsBundle()
        for entry in archive.entries {
            switch fate(of: entry.path) {
            case .unknown:
                throw MigrationError.unknownEntry(entry.path)
            case .carried:
                switch entry.path {
                case LampPortableBackupLayout.settingsPath:
                    bundle.macSettings = entry.data
                case LampSyncSettingsArchive.path:
                    bundle.userSettings = entry.data
                case LampPortableBackupLayout.sharedPreferencesPath:
                    bundle.preferences = try LampSyncPreferenceState.decode(entry.data)
                case LampPortableBackupLayout.deletionLedgerPath:
                    // Carried as it is: a pass that can't read it skips it,
                    // and a device's own records take its place.
                    bundle.personalDeletions = entry.data
                default:
                    bundle.deckDeletions = entry.data
                }
            case .republished, .inPlace, .dropped:
                continue
            }
        }
        return bundle
    }

    /// One step, decided from whether a bundle is there, the archive revision
    /// the Mac imported (nil for a folder tree), the one there now, and who
    /// kept the library. (`Verification/SyncMerge.lean`: `macMigrationStep`.)
    enum Step: Equatable {
        case alreadyMigrated
        case write(LampSyncWriteCondition)
        case importAgain
        case notTheMacs
    }

    static func step(
        bundlePresent: Bool,
        imported: String?,
        current: String?,
        keeper: LampSyncSettingsStore.EarlierLibrary?
    ) -> Step {
        if bundlePresent { return .alreadyMigrated }
        switch (imported, current) {
        case let (imported?, current?):
            guard LampSyncConditionalWrite.namesSameRevision(imported, current) else { return .importAgain }
            return keeper == .mac ? .write(.ifRevision(current)) : .notTheMacs
        case (nil, nil):
            return keeper == .mac ? .write(.ifAbsent) : .notTheMacs
        default:
            return .importAgain
        }
    }

    /// A write the server took is never retried as a refusal: thrown
    /// `LampSyncConditionalWrite.Unconfirmed` means the library moved and
    /// the server has not shown it back yet.
    ///
    /// Moves the library. `archive` is what the Mac just imported: the
    /// archive downloaded at `revision` on WebDAV, or on a folder the tree
    /// it captured, with `revision` nil. Returns the bundle there afterwards,
    /// the Mac's or one another Mac wrote first; run the next pass with it.
    ///
    /// Called off, it asks nothing more of the store, unless the bundle is on
    /// its way: that is finished, and returned as any move is.
    public static func migrate(
        in store: any LampSyncRemoteStore,
        imported archive: LampSyncArchive,
        revision: String?,
        attempts: Int = 3,
        patience: LampSyncConditionalWrite.Patience = .standard
    ) async throws -> LampSyncSettingsStore.Snapshot {
        for attempt in 0..<max(attempts, 1) {
            try? await Task.sleep(for: patience.retryWait(before: attempt))
            var snapshot: LampSyncSettingsStore.Snapshot?
            var current: String?
            do {
                // While the server still reports the imported revision, one
                // HEAD answers, and the library is not downloaded again.
                snapshot = try await LampSyncSettingsStore.read(
                    from: store, knownArchiveRevision: revision, patience: patience
                )
            } catch LampSyncSettingsStore.StoreError.notMigrated(let found) {
                current = found
            }
            let keeper: LampSyncSettingsStore.EarlierLibrary? = switch (snapshot, current) {
            case (.some, _): nil
            case (nil, nil): try await LampSyncSettingsStore.earlierLibrary(in: store)
            case (nil, .some): LampSyncSettingsStore.earlierLibrary(ofArchive: archive)
            }
            switch step(bundlePresent: snapshot != nil, imported: revision, current: current, keeper: keeper) {
            case .alreadyMigrated:
                if let snapshot { return snapshot }
            case .importAgain:
                throw MigrationError.importAgain
            case .notTheMacs:
                throw MigrationError.notTheMacsLibrary
            case .write(let condition):
                let bundle = try firstBundle(from: archive)
                // The first bundle is format 4, so per-file files left at
                // format 3's writing paths are copied to format 4's first.
                // Written only where absent, so a retry, or another Mac
                // moving too, leaves the first copies.
                _ = try await LampSyncFormatFourMove.copy(
                    members: inPlaceFormatThreeFiles(in: archive), in: store, patience: patience
                )
                switch try await LampSyncConditionalWrite.writeToTheEnd(
                    bundle.encoded(), to: LampSyncSettingsStore.path, in: store,
                    condition: condition, patience: patience
                ) {
                case .written(let written):
                    return LampSyncSettingsStore.Snapshot(bundle: bundle, revision: written)
                case .writtenUnconfirmed:
                    // Moved: the bundle is on the server, which has not
                    // shown it back yet. The next pass finds it.
                    throw LampSyncConditionalWrite.Unconfirmed(path: LampSyncSettingsStore.path)
                case .refused:
                    continue
                }
            }
        }
        throw LampSyncSettingsStore.StoreError.tooManyAttempts
    }
}
