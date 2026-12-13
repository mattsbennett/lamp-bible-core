import Foundation

/// Reads and writes the settings bundle, the one object every device
/// read-merge-writes.
///
/// `update` is the only read-merge-retry in the design. Each module file has
/// its own conditional write, and races one file at a time.
public enum LampSyncSettingsStore {
    public struct Snapshot: Equatable, Sendable {
        public let bundle: LampSyncSettingsBundle
        public let revision: String
        /// Copies another device wrote at the same time, which the store kept
        /// beside this one rather than refusing: iCloud Drive's conflict
        /// versions. Always empty on WebDAV. Ordered by revision.
        ///
        /// Whatever an app merges from them into its own state, it must do
        /// without a base: after a lost write, the base it recorded is its
        /// own write, which the current copy never saw.
        public let versions: [Version]
        /// The copy at `revision` is not `bundle` as written: still format 3,
        /// with `bundle` it moved to format 4 and its files copied, while
        /// iCloud holds versions of it that keep the move from writing; or
        /// format 4, with `bundle` recording members whose files arrived late.
        /// The next `update` writes it, whether or not it changed anything.
        public let mustBeWritten: Bool

        public init(bundle: LampSyncSettingsBundle, revision: String, versions: [Version] = []) {
            self.init(bundle: bundle, revision: revision, versions: versions, mustBeWritten: false)
        }

        init(bundle: LampSyncSettingsBundle, revision: String, versions: [Version], mustBeWritten: Bool) {
            self.bundle = bundle
            self.revision = revision
            self.versions = versions
            self.mustBeWritten = mustBeWritten
        }

        /// Read as format 3, before `read` moved it. Never seen outside.
        var isFormatThree = false
    }

    public struct Version: Equatable, Sendable {
        public let bundle: LampSyncSettingsBundle
        /// Names this version's bytes, for the store to resolve exactly it.
        public let revision: String
        /// Read as format 3, its manifest at format 3's paths. Only inside
        /// `read`, which moves it before returning it.
        let isFormatThree: Bool

        public init(bundle: LampSyncSettingsBundle, revision: String) {
            self.init(bundle: bundle, revision: revision, isFormatThree: false)
        }

        init(bundle: LampSyncSettingsBundle, revision: String, isFormatThree: Bool) {
            self.bundle = bundle
            self.revision = revision
            self.isFormatThree = isFormatThree
        }
    }

    public enum StoreError: Error, Equatable, LocalizedError {
        /// The path still holds an archive, or nothing while the library
        /// holds an earlier sync's files: the Mac has not migrated. The
        /// archive's revision is the one read, so a caller can skip the next
        /// read while the server still reports it.
        case notMigrated(revision: String?)
        /// The server sent the bundle without a strong revision, so nothing
        /// could be written over it safely.
        case unversioned
        /// Another device wrote first on every attempt.
        case tooManyAttempts
        /// A version that isn't a bundle this client reads: an archive, a
        /// newer format or damage. Merging it is impossible and dropping it
        /// loses another device's write, so the update stops.
        case unreadableVersion(String)
        /// The bundle has versions and `update` was given no way to merge
        /// them.
        case versionsNeedAMerge

        /// What happened, whether anything changed, and what to do.
        public var errorDescription: String? {
            switch self {
            case .notMigrated:
                "The server still holds the older library layout, so the new sync did not run. Nothing was changed."
            case .unversioned:
                "The server did not give the sync file a strong ETag, so it could not be written over safely. Nothing was changed."
            case .tooManyAttempts:
                "Another device wrote the sync file first on every attempt. Nothing was lost: the next sync starts again from what is there."
            case .unreadableVersion(let revision):
                "The server holds a copy of the sync file this version cannot read (\(revision)), so it was left alone rather than written over. Nothing was changed."
            case .versionsNeedAMerge:
                "iCloud holds more than one version of the sync file and this sync had no way to merge them. Nothing was changed."
            }
        }
    }

    /// What `update` writes, decided once `change` has run.
    /// (`Verification/SyncMerge.lean`: `settingsWrite`.)
    enum Write: Equatable {
        /// Stop: versions are there and nothing can merge them.
        case needsMerge
        /// Write with conflicts present, resolving only fully merged versions.
        /// A plain replacement would refuse any outstanding conflict.
        case resolve
        case create
        case replace
        case nothing
    }

    static func write(current: Bool, versions: Bool, merges: Bool, resolving: Bool, changed: Bool) -> Write {
        if versions {
            guard merges else { return .needsMerge }
            return current && !resolving && !changed ? .nothing : .resolve
        }
        if !current { return .create }
        return changed ? .replace : .nothing
    }

    /// Only a bundle this client reads can be merged; anything else stops the
    /// update. A format-3 version is read moved to format 4, as the copy it
    /// stands beside was. (`Verification/SyncMerge.lean`: `versionMerges`.)
    static func versionMerges(_ contents: LampSyncSettingsBundle.Contents) -> Bool {
        contents == .bundle || contents == .formatThreeBundle
    }

    public static let path = LampSyncFolderLayout.bundlePath

    /// What the Mac's folder sync leaves at a library's root: its seal and its
    /// portable backup's manifest.
    public static let macLibraryMarkers: Set<String> = [
        LampSyncFolderPublisher.snapshotPath,
        LampPortableBackupLayout.manifestPath,
    ]

    /// What the phone's earlier sync leaves at a library's root: its settings
    /// folder.
    public static let phoneLibraryMarkers: Set<String> = [
        String(LampSyncLayout.userSettingsPath.prefix { $0 != "/" }),
    ]

    /// Everything an earlier sync leaves at a library's root.
    public static let earlierLibraryMarkers = macLibraryMarkers.union(phoneLibraryMarkers)

    /// Who kept a library nobody has migrated.
    public enum EarlierLibrary: Equatable, Sendable {
        /// The Mac's folder sync, by its seal or its portable manifest. Its
        /// files are a backup's layout, not the per-file one, so only the
        /// Mac's migration can move it.
        case mac
        /// Only the phone's own files, or modules dropped in by hand: already
        /// the per-file layout, named by their IDs. Moved by claiming the
        /// path (`migratePhoneLibrary`); the next pass adopts the files.
        case phone
    }

    /// The bundle, or nil for a library nobody has synced to yet.
    ///
    /// The body is saved to disk and only its header is unpacked until it is
    /// known to be a bundle: before the Mac migrates, it is the whole library.
    /// Pass the revision of the archive this client last read there as
    /// `knownArchiveRevision`, and while the server still reports it, this
    /// answers `notMigrated` from one HEAD instead of fetching it again.
    ///
    /// Nothing at the path is not enough to call a library new. A folder the
    /// Mac keeps holds its files loose with no archive, so with nothing there,
    /// an earlier library's marker or any file in a kind folder answers
    /// `notMigrated` with no revision. Only the migration creates a bundle
    /// over an earlier library; `update` never does.
    /// (`Verification/SyncMerge.lean`: `emptyBundlePath`.)
    ///
    /// A weak revision is waited out rather than refused. Apache, which the
    /// user's Synology runs, tags a file weak for the second after it
    /// changes, since it could change again within that second; so a read
    /// just after any device's write sees `W/"…"`, and a second later the
    /// same tag strong. Only a revision still weak after `patience` throws
    /// `unversioned`.
    ///
    /// A format-3 bundle is moved to format 4 here, before anything reads it
    /// (`LampSyncFormatFourMove`), so every caller sees format 4's paths. If
    /// another device writes the bundle while it is moved, it is read again,
    /// up to `moveAttempts` times.
    public static func read(
        from store: any LampSyncRemoteStore,
        knownArchiveRevision: String? = nil,
        patience: LampSyncConditionalWrite.Patience = .standard,
        moveAttempts: Int = 3
    ) async throws -> Snapshot? {
        if let knownArchiveRevision, LampWebDAVStorage.isStrongETag(knownArchiveRevision),
           let current = try await store.revision(path: path),
           LampSyncConditionalWrite.namesSameRevision(current, knownArchiveRevision) {
            throw StoreError.notMigrated(revision: current)
        }
        // What this read's move writes, across its attempts: the only files
        // it may write over (`LampSyncFormatFourMove.Copies`).
        let copies = LampSyncFormatFourMove.Copies()
        for attempt in 0..<max(moveAttempts, 1) {
            try? await Task.sleep(for: patience.retryWait(before: attempt))
            var snapshot: Snapshot?
            var waits = Array(patience.confirm.dropFirst())[...]
            while true {
                do {
                    snapshot = try await readBundle(from: store)
                    break
                } catch is WeakRevision {
                    guard let wait = waits.popFirst() else { throw StoreError.unversioned }
                    try? await Task.sleep(for: wait)
                }
            }
            if snapshot == nil, try await holdsEarlierLibrary(store) {
                throw StoreError.notMigrated(revision: nil)
            }
            guard let found = snapshot else { return nil }
            guard found.isFormatThree || found.versions.contains(where: \.isFormatThree) else {
                let recovered = try await LampSyncFormatFourMove.lateArrivals(
                    in: found.bundle.manifest, in: store, patience: patience
                )
                guard !recovered.isEmpty else { return found }
                var bundle = found.bundle
                bundle.manifest = bundle.manifest.recordingCopies(recovered)
                return Snapshot(bundle: bundle, revision: found.revision, versions: found.versions, mustBeWritten: true)
            }
            if let moved = try await moveToFormatFour(found, in: store, copies: copies, patience: patience) {
                return moved
            }
        }
        throw StoreError.tooManyAttempts
    }

    /// `formatThree` moved: its files copied, and the bundle written as
    /// format 4 under the revision it was read at. Nil when another device
    /// wrote the bundle first, to be read again. Where iCloud holds versions
    /// of it, no write can land until they are merged, so it returns the
    /// moved bundle unwritten for `update` to write.
    /// (`Verification/SyncMerge.lean`: `formatFourMoveStep`.)
    private static func moveToFormatFour(
        _ formatThree: Snapshot,
        in store: any LampSyncRemoteStore,
        copies: LampSyncFormatFourMove.Copies,
        patience: LampSyncConditionalWrite.Patience
    ) async throws -> Snapshot? {
        // The current copy and any iCloud version still at format 3, every
        // one of whose files is copied: a version's files are as much the
        // library's as the current copy's, and are merged in with it.
        let threes = (formatThree.isFormatThree ? [formatThree.bundle] : [])
            + formatThree.versions.filter(\.isFormatThree).map(\.bundle)
        let manifest = threes.map(\.manifest).reduce(LampSyncLibraryManifest()) { $0.merged(with: $1) }
        // Only a server with one view of all its files can tell, from the
        // bundle standing as read, that nothing was published to format 4's
        // paths. A folder that iCloud fills file by file can hold another
        // device's newer copy before the bundle that moved the library.
        copies.asRead = formatThree.isFormatThree && formatThree.versions.isEmpty
            && !(store is any LampSyncVersionedStore) ? formatThree.revision : nil
        let carried = try await LampSyncFormatFourMove.copy(manifest, in: store, copies: copies, patience: patience)
        let moved = formatThree.isFormatThree
            ? LampSyncFormatFourMove.bundle(formatThree.bundle, carried: carried)
            : formatThree.bundle
        let versions = formatThree.versions.map { version in
            version.isFormatThree
                ? Version(bundle: LampSyncFormatFourMove.bundle(version.bundle, carried: carried), revision: version.revision)
                : version
        }
        let outcome: LampSyncConditionalWrite.Outcome? = versions.isEmpty
            ? try await LampSyncConditionalWrite.write(
                moved.encoded(), to: path, in: store,
                condition: .ifRevision(formatThree.revision), patience: patience
            )
            : nil
        switch formatFourMoveStep(versions: !versions.isEmpty, outcome: outcome) {
        case .moved(let revision): return Snapshot(bundle: moved, revision: revision)
        case .leftForTheUpdate:
            return Snapshot(
                bundle: moved, revision: formatThree.revision,
                versions: versions, mustBeWritten: formatThree.isFormatThree
            )
        case .readAgain: return nil
        case .unconfirmed: throw LampSyncConditionalWrite.Unconfirmed(path: path)
        }
    }

    enum FormatFourMoveStep: Equatable {
        case moved(String)
        case leftForTheUpdate
        case readAgain
        case unconfirmed
    }

    /// What the move does once its files are copied, from whether iCloud
    /// holds versions of the bundle and what became of its write: none is
    /// tried beside versions. (`Verification/SyncMerge.lean`:
    /// `formatFourMoveStep`.)
    static func formatFourMoveStep(
        versions: Bool, outcome: LampSyncConditionalWrite.Outcome?
    ) -> FormatFourMoveStep {
        if versions { return .leftForTheUpdate }
        switch outcome {
        case .written(let revision): return .moved(revision)
        case .writtenUnconfirmed: return .unconfirmed
        case .refused, nil: return .readAgain
        }
    }

    /// The bundle, or, in a library nobody has synced to yet, an empty one
    /// written there first. Start a pass with this rather than `read`.
    ///
    /// A pass that found nothing and wrote its files before the bundle would
    /// lock itself out: its own files are what make the next read call the
    /// library an earlier one, so its closing `update` would throw
    /// `notMigrated` on every pass. Claiming the path first means every read
    /// after finds a bundle. The empty bundle is written only where still
    /// absent; a device that loses that race reads the winner's.
    /// (`Verification/SyncMerge.lean`: `bundleRead`,
    /// `uploadingFirstLocksAFreshLibraryOut`.)
    public static func readOrClaim(
        from store: any LampSyncRemoteStore,
        knownArchiveRevision: String? = nil,
        attempts: Int = 3,
        patience: LampSyncConditionalWrite.Patience = .standard
    ) async throws -> Snapshot {
        try await claim(
            in: store, knownArchiveRevision: knownArchiveRevision, attempts: attempts,
            patience: patience, migratingPhone: false
        )
    }

    /// Moves a library only the phone kept to the per-file layout, by
    /// writing the first bundle. The pass that follows adopts its files:
    /// they are already in the per-file layout, named by their IDs. Returns
    /// the bundle there if another device got there first, and the bundle
    /// already there if the library is migrated.
    ///
    /// On a folder, nothing is at the bundle path, and the first bundle is
    /// empty, written where still absent. On WebDAV, the phone left a
    /// settings-only archive there. The bundle replaces it, written only
    /// while it is still the archive judged, and carries its settings and
    /// shared preferences, so nothing set on another phone is lost.
    ///
    /// A library the Mac kept still throws `notMigrated`, whether a folder or
    /// an archive. Call this only once the person has agreed,
    /// having been asked to update their other devices first: the phone's
    /// iCloud sync before 1.2.0 never reads the bundle, so an un-updated
    /// device keeps writing files and settings the new sync ignores.
    /// (`Verification/SyncMerge.lean`: `mayClaim`,
    /// `thePhoneNeverClaimsAMacLibrary`.)
    public static func migratePhoneLibrary(
        in store: any LampSyncRemoteStore,
        attempts: Int = 3,
        patience: LampSyncConditionalWrite.Patience = .standard
    ) async throws -> Snapshot {
        try await claim(
            in: store, knownArchiveRevision: nil, attempts: attempts, patience: patience, migratingPhone: true
        )
    }

    private static func claim(
        in store: any LampSyncRemoteStore,
        knownArchiveRevision: String?,
        attempts: Int,
        patience: LampSyncConditionalWrite.Patience,
        migratingPhone: Bool
    ) async throws -> Snapshot {
        var knownArchiveRevision = knownArchiveRevision
        for attempt in 0..<max(attempts, 1) {
            try? await Task.sleep(for: patience.retryWait(before: attempt))
            // The bundle to write first, and the condition it is written
            // under: where nothing is, or over the phone's archive as read.
            var first = LampSyncSettingsBundle()
            var condition = LampSyncWriteCondition.ifAbsent
            do {
                if let snapshot = try await read(
                    from: store, knownArchiveRevision: knownArchiveRevision, patience: patience
                ) {
                    return snapshot
                }
            } catch StoreError.notMigrated(revision: nil) where migratingPhone {
                guard mayClaim(try await earlierLibrary(in: store), migratingPhone: true) else {
                    throw StoreError.notMigrated(revision: nil)
                }
            } catch StoreError.notMigrated(let revision?) where migratingPhone {
                guard let archive = try await phoneArchive(in: store) else {
                    throw StoreError.notMigrated(revision: revision)
                }
                first = try bundle(fromPhoneArchive: archive.archive)
                condition = .ifRevision(archive.revision)
            }
            knownArchiveRevision = nil
            if migratingPhone {
                // The phone's modules are loose files the next pass adopts
                // from a listing, which is of format 4's folders: its
                // writing, at format 3's, is copied there first.
                _ = try await LampSyncFormatFourMove.copy(members: [], in: store, patience: patience)
            }
            switch try await LampSyncConditionalWrite.write(
                first.encoded(), to: path, in: store, condition: condition, patience: patience
            ) {
            case .written(let revision): return Snapshot(bundle: first, revision: revision)
            case .writtenUnconfirmed: throw LampSyncConditionalWrite.Unconfirmed(path: path)
            case .refused: continue
            }
        }
        throw StoreError.tooManyAttempts
    }

    /// Whether a pass may write the first bundle: in a new library, or in one
    /// only the phone kept when migrating it. Never in one the Mac kept.
    /// (`Verification/SyncMerge.lean`: `mayClaim`.)
    static func mayClaim(_ earlier: EarlierLibrary?, migratingPhone: Bool) -> Bool {
        switch earlier {
        case nil: true
        case .phone: migratingPhone
        case .mac: false
        }
    }

    /// Who kept the library, or nil for an empty one or one already
    /// migrated. An archive at the bundle path is judged by its entries
    /// (`earlierLibrary(ofArchive:)`); it is downloaded to judge it, so a
    /// caller that already read the archive should judge that instead, and
    /// one that polls should remember the answer by the archive's revision.
    /// Otherwise one root listing, then one listing per kind folder present.
    public static func earlierLibrary(in store: any LampSyncRemoteStore) async throws -> EarlierLibrary? {
        if try await store.revision(path: path) != nil {
            // The start settles a Mac's archive, and a bundle, without the
            // library-sized body: any entry the phone never writes is enough.
            if let start = try await store.readPrefix(path: path, count: startLength) {
                switch verdict(fromStart: start.data) {
                case .bundle: return nil
                case .mac: return .mac
                case .undecided: break
                }
            }
            return try await LampSyncScratchFile.with { scratch -> EarlierLibrary? in
                guard let body = try await store.read(path: path, into: scratch) else { return nil }
                return try archiveKeeper(at: body.url)?.keeper
            }
        }
        let root = try await store.list(directory: "") ?? []
        let names = Set(root.map(\.name))
        var contentFound = false
        // A kind folder by either name: the earlier sync's, which is the
        // raw value, or the per-file layout's, for modules dropped in by hand.
        let kindFolders = Set(LampSyncContentKind.allCases.flatMap { [$0.rawValue, $0.folder] })
        for folder in kindFolders.sorted() where names.contains(folder) {
            let entries = try await store.list(directory: folder + "/") ?? []
            if entries.contains(where: { !$0.isDirectory && $0.name.unicodeScalars.first != "." }) {
                contentFound = true
                break
            }
        }
        return earlierLibrary(
            mac: !names.isDisjoint(with: macLibraryMarkers),
            phone: !names.isDisjoint(with: phoneLibraryMarkers),
            content: contentFound
        )
    }

    /// What a phone's settings-only archive holds: its settings, the legacy
    /// manifest beside them, the shared preferences, and the empty portable
    /// manifest core writes into any new archive.
    public static let phoneArchivePaths: Set<String> = [
        LampSyncSettingsArchive.path,
        LampSyncSettingsArchive.legacyManifestPath,
        LampPortableBackupLayout.sharedPreferencesPath,
        LampPortableBackupLayout.manifestPath,
    ]

    /// Who wrote an archive. The phone's holds nothing but settings; one with
    /// anything else, a module or the Mac's own `settings.plist`, is the
    /// Mac's. (`Verification/SyncMerge.lean`: `archiveKeeper`.)
    public static func earlierLibrary(ofArchive archive: LampSyncArchive) -> EarlierLibrary {
        archiveKeeper(paths: archive.entries.map(\.path))
    }

    static func archiveKeeper(paths: [String]) -> EarlierLibrary {
        paths.allSatisfy(phoneArchivePaths.contains) ? .phone : .mac
    }

    /// How much of an archive is read to judge it by its start.
    static let startLength = 256 * 1024

    enum StartVerdict: Equatable { case bundle, mac, undecided }

    /// What the start of a body settles: a bundle; a Mac's archive, because
    /// an entry the phone never writes is among those it reaches; or nothing
    /// yet. An entry's fields come in no fixed order, so the paths are found
    /// wherever they stand, and a body is base64, with no quotes in it, so
    /// every `"path":"…"` is an entry's.
    /// (`Verification/SyncMerge.lean`: `anEntryThePhoneNeverWritesSettlesIt`.)
    static func verdict(fromStart data: Data) -> StartVerdict {
        switch LampSyncSettingsBundle.contents(ofHeader: (try? LampSyncSettingsBundle.header(of: data)) ?? Data()) {
        case .bundle, .formatThreeBundle, .newerBundle: .bundle
        case .damaged: .undecided
        case .archive: entryPaths(inStart: data).contains { !phoneArchivePaths.contains($0) } ? .mac : .undecided
        }
    }

    /// The entry paths the unpacked start of an archive reaches. A path is a
    /// JSON string, and the encoder writes `/` as `\/`, so each is decoded
    /// as one.
    static func entryPaths(inStart data: Data) -> [String] {
        let text = String(decoding: LampZlib.decompressedStart(of: data, upTo: 4 * startLength), as: UTF8.self)
        return text.matches(of: #/"path"\s*:\s*("(?:[^"\\]|\\.)*")/#).compactMap {
            try? JSONDecoder().decode(String.self, from: Data(String($0.1).utf8))
        }
    }

    /// Judges the body at `url`: nil for a bundle, otherwise who wrote the
    /// archive, and the archive when it was unpacked to tell.
    private static func archiveKeeper(at url: URL) throws -> (keeper: EarlierLibrary, archive: LampSyncArchive?)? {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard LampSyncSettingsBundle.contents(ofHeader: try LampSyncSettingsBundle.header(of: data)) == .archive
        else { return nil }
        if verdict(fromStart: data) == .mac {
            return (.mac, nil)
        }
        let archive = try LampSyncArchive.decode(compressedFileAt: url)
        return (earlierLibrary(ofArchive: archive), archive)
    }

    /// The archive at the bundle path and its revision, if the phone wrote it.
    private static func phoneArchive(
        in store: any LampSyncRemoteStore
    ) async throws -> (archive: LampSyncArchive, revision: String)? {
        try await LampSyncScratchFile.with { scratch in
            guard let body = try await store.read(path: path, into: scratch),
                  let revision = body.revision, LampWebDAVStorage.isStrongETag(revision),
                  let judged = try archiveKeeper(at: body.url), judged.keeper == .phone,
                  let archive = judged.archive
            else { return nil }
            return (archive, revision)
        }
    }

    /// The first bundle over a phone's archive: its settings and its shared
    /// preferences. The phone's modules were never in it; they are loose
    /// files, which the next pass adopts.
    static func bundle(fromPhoneArchive archive: LampSyncArchive) throws -> LampSyncSettingsBundle {
        LampSyncSettingsBundle(
            userSettings: archive.entries.first { $0.path == LampSyncSettingsArchive.path }?.data,
            preferences: try LampSyncPreferenceState.ledger(in: archive) ?? .init()
        )
    }

    /// The Mac's marks win: only its migration can move its layout.
    /// (`Verification/SyncMerge.lean`: `earlierLibrary`.)
    static func earlierLibrary(mac: Bool, phone: Bool, content: Bool) -> EarlierLibrary? {
        if mac { return .mac }
        return phone || content ? .phone : nil
    }

    static func holdsEarlierLibrary(_ store: any LampSyncRemoteStore) async throws -> Bool {
        try await earlierLibrary(in: store) != nil
    }

    /// (`Verification/SyncMerge.lean`: `emptyBundlePath`.)
    static func emptyPathMeansEarlierLibrary(marker: Bool, content: Bool) -> Bool {
        marker || content
    }

    /// A weak revision, which a server may give for a moment after a write.
    private struct WeakRevision: Error {}

    private static func readBundle(from store: any LampSyncRemoteStore) async throws -> Snapshot? {
        try await LampSyncScratchFile.with { scratch in
            var body: LampSyncDownloadedFile?
            var versionFiles: [LampSyncDownloadedFile] = []
            defer { for file in versionFiles { try? FileManager.default.removeItem(at: file.url) } }
            if let versioned = store as? any LampSyncVersionedStore {
                (body, versionFiles) = try await versioned.readWithVersions(path: path, into: scratch)
            } else {
                body = try await store.read(path: path, into: scratch)
            }
            guard let body else { return nil }
            let data = try Data(contentsOf: body.url, options: .alwaysMapped)
            let contents = LampSyncSettingsBundle.contents(ofHeader: try LampSyncSettingsBundle.header(of: data))
            if contents == .archive {
                throw StoreError.notMigrated(revision: body.revision)
            }
            // Read as it stands, format 3's paths and all: `read` moves it
            // before anything else sees it.
            let isFormatThree = contents == .formatThreeBundle
            let bundle = isFormatThree
                ? try LampSyncSettingsBundle.decodeFormatThree(data)
                : try LampSyncSettingsBundle.decode(data)
            guard let revision = body.revision, LampWebDAVStorage.isStrongETag(revision) else {
                if body.revision?.hasPrefix("W/") == true { throw WeakRevision() }
                throw StoreError.unversioned
            }
            var versions: [String: Version] = [:]
            for file in versionFiles {
                guard let revision = file.revision else { throw StoreError.unreadableVersion("") }
                versions[revision] = try version(at: file.url, revision: revision)
            }
            var snapshot = Snapshot(
                bundle: bundle, revision: revision,
                versions: versions.keys.sorted().compactMap { versions[$0] }
            )
            snapshot.isFormatThree = isFormatThree
            return snapshot
        }
    }

    private static func version(at url: URL, revision: String) throws -> Version {
        do {
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            let contents = LampSyncSettingsBundle.contents(ofHeader: try LampSyncSettingsBundle.header(of: data))
            guard versionMerges(contents) else { throw StoreError.unreadableVersion(revision) }
            guard contents == .formatThreeBundle else {
                return Version(bundle: try LampSyncSettingsBundle.decode(data), revision: revision)
            }
            // As it stands: `read` copies its files and moves it.
            return Version(
                bundle: try LampSyncSettingsBundle.decodeFormatThree(data), revision: revision, isFormatThree: true
            )
        } catch {
            throw StoreError.unreadableVersion(revision)
        }
    }

    /// Whether the bundle moved since `revision`, or has versions waiting to
    /// be merged. One HEAD, no body.
    public static func hasChanged(
        since revision: String?,
        in store: any LampSyncRemoteStore
    ) async throws -> Bool {
        guard let revision else { return true }
        if let versioned = store as? any LampSyncVersionedStore, try await versioned.hasVersions(path: path) {
            return true
        }
        return !LampSyncConditionalWrite.namesSameRevision(try await store.revision(path: path), revision)
    }

    /// Reads the bundle, applies `change` to the server's copy, and writes it
    /// back under the revision it read. If another device wrote first, it
    /// reads again and re-applies, up to `attempts` times. With nothing at
    /// the path, `change` starts from an empty bundle, written only where
    /// still absent.
    ///
    /// `change` may run more than once, each time against a newer bundle, so
    /// it must be a merge that only computes. Apply the result to local
    /// state after `update` returns the written snapshot, or a retry applies
    /// it twice. An unchanged current copy needs a write only to land a
    /// migration or resolve at least one version.
    ///
    /// Where the store kept versions, each is folded in by `mergingVersion`
    /// before `change` runs. The write resolves all of them by default.
    /// For a partial merge, `shouldResolve` compares this attempt's current
    /// copy with each version. A version it declines stays on the server
    /// and in the returned snapshot.
    /// Pass `LampSyncSettingsBundle.merge(version:)` from LampCore, which
    /// joins everything but the apps' own settings, plus whatever merge the
    /// app makes of those. It may check a version against the ones its
    /// participants were prepared with and throw, as a moved bundle does.
    /// Without it, versions stop the update rather than being dropped.
    ///
    /// A write the server took is never retried as a refusal. If the server
    /// has not shown it back within `patience`, this throws
    /// `LampSyncConditionalWrite.Unconfirmed`: the bundle is there, and the
    /// next pass reads it. A refused write is retried after a wait, so a
    /// server still answering with what it held before can catch up.
    ///
    /// Use the returned revision for the rest of the pass. Never re-probe
    /// with `hasChanged` straight after your own write: a NAS may answer with
    /// the revision from before the PUT for a while, which reads as a phantom
    /// change. (`Verification/SyncMerge.lean`: `settingsUpdate`,
    /// `settingsWrite`.)
    @discardableResult
    public static func update(
        in store: any LampSyncRemoteStore,
        attempts: Int = 3,
        patience: LampSyncConditionalWrite.Patience = .standard,
        mergingVersion: ((inout LampSyncSettingsBundle, Version) throws -> Void)? = nil,
        shouldResolve: (LampSyncSettingsBundle, Version) -> Bool = { _, _ in true },
        _ change: (inout LampSyncSettingsBundle) throws -> Void
    ) async throws -> Snapshot {
        for attempt in 0..<max(attempts, 1) {
            try? await Task.sleep(for: patience.retryWait(before: attempt))
            let current = try await read(from: store, patience: patience)
            let versions = current?.versions ?? []
            var bundle = current?.bundle ?? LampSyncSettingsBundle()
            if let mergingVersion {
                for version in versions { try mergingVersion(&bundle, version) }
            }
            try change(&bundle)
            var resolving: Set<String> = []
            var unresolved: [Version] = []
            if let current, mergingVersion != nil {
                for version in versions {
                    if shouldResolve(current.bundle, version) {
                        resolving.insert(version.revision)
                    } else {
                        unresolved.append(version)
                    }
                }
            }
            let decision = write(
                current: current != nil, versions: !versions.isEmpty,
                merges: mergingVersion != nil, resolving: !resolving.isEmpty,
                // A copy not as read is written whatever the change did, so
                // a moved bundle lands (`aFormatThreeCopyIsAlwaysWritten`).
                changed: bundle != current?.bundle || current?.mustBeWritten == true
            )
            let revision: String
            do {
                switch decision {
                case .needsMerge:
                    throw StoreError.versionsNeedAMerge
                case .nothing:
                    // Only with a copy there: an absent bundle is created.
                    if let current { return current }
                    preconditionFailure("an absent bundle is created, never left")
                case .resolve:
                    guard let current, let versioned = store as? any LampSyncVersionedStore else {
                        throw StoreError.versionsNeedAMerge
                    }
                    revision = try await versioned.resolveVersions(
                        of: path, writing: bundle.encoded(), ifRevision: current.revision,
                        resolving: resolving
                    )
                case .create, .replace:
                    switch try await LampSyncConditionalWrite.write(
                        bundle.encoded(), to: path, in: store,
                        condition: current.map { .ifRevision($0.revision) } ?? .ifAbsent,
                        patience: patience
                    ) {
                    case .written(let written): revision = written
                    case .writtenUnconfirmed: throw LampSyncConditionalWrite.Unconfirmed(path: path)
                    case .refused: continue
                    }
                }
            } catch where LampSyncConditionalWrite.isRefusal(error) {
                continue
            }
            return Snapshot(bundle: bundle, revision: revision, versions: unresolved)
        }
        throw StoreError.tooManyAttempts
    }
}
