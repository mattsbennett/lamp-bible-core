import Foundation

/// A folder as a sync store: iCloud Drive, or any folder the person picks.
///
/// It lets the folder provider run the same per-file pass as WebDAV. A
/// file's revision is the SHA-256 digest of its bytes, quoted like a strong
/// ETag so every check made of revisions elsewhere holds. It is computed
/// from a read every time, never cached and never inferred from a
/// modification date. A pass reads it rarely: `list` reports none, and
/// `LampSyncFilePlan.listing` takes members' revisions from the manifest, so a
/// pass that changes nothing reads no file and downloads nothing evicted.
///
/// Every read, write and delete is coordinated, and refuses a file iCloud
/// holds unresolved conflict versions of. A conditional write compares the
/// file's digest inside its coordinated block. That protects against writers
/// on this device only: iCloud has no server-side condition, so another
/// device's upload can still land afterwards, and iCloud then keeps both as
/// conflict versions (`Verification/SyncMerge.lean`:
/// `stableICloudReadDoesNotProtectLaterWrite`). `LampSyncVersionedStore` is
/// how a caller that can merge them reads and resolves them. Any other file
/// with versions stops its own sync until someone resolves them.
///
/// No write ever makes `root`, since it can go at any moment and one made in
/// its place would be taken for the library. `makingRoot` makes it, once, for
/// a first sync. A missing one otherwise reads as an empty library, until
/// `requiringRoot` says it must be there: then every call throws.
///
/// Every call in a cancelled task throws, as a request to a server does, so a
/// pass that is stopped touches no more files here either. One that has waited
/// for another writer looks again when its turn comes. The wait itself is the
/// file coordinator's, which nothing here can cut short.
///
/// `root` must already be accessible. On the Mac the caller holds its
/// security scope for the store's whole lifetime, which is now a whole pass.
///
/// Only Apple's platforms offer one. Off Apple there is no `NSFileCoordinator`,
/// so nothing would keep another writer on the device out between a
/// conditional write's comparison and its write, and the condition would not
/// hold. Until something serializes writers there, only tests build a store
/// off Apple, through the internal initialiser, with their own coordination.
public struct LampSyncDirectoryStore: LampSyncVersionedStore, LampSyncRootedStore, Sendable {
    public enum StoreError: Error, LocalizedError, Equatable {
        /// Not a folder, or an evicted file that never arrived.
        case unreadable(String)
        /// iCloud holds conflict versions of the file that nobody has resolved.
        case unresolvedVersions(String)
        /// An empty, relative or hidden-escaping component, or a symbolic link.
        case unsafePath(String)
        /// The folder itself is gone.
        case missingRoot

        public var errorDescription: String? {
            switch self {
            case .unreadable(let path): "Cannot read the sync folder's file: \(path)."
            case .unresolvedVersions(let path): "The sync folder has unresolved versions of \(path)."
            case .unsafePath(let path): "Unsafe path in the sync folder: \(path)."
            case .missingRoot:
                """
                The sync folder can't be found. Check that its disk is connected, or that \
                you're signed in to iCloud Drive, and sync again. If the folder is gone for \
                good, choose one again in sync's settings to send your library there.
                """
            }
        }
    }

    /// iCloud's unresolved conflict versions of a file. Tests stage their
    /// own, since a plain folder never has any.
    public struct ConflictVersions: Sendable {
        /// A readable copy of each unresolved version of the file.
        public var unresolved: @Sendable (URL) -> [URL]
        /// Marks resolved the file's versions at the URLs given.
        public var resolve: @Sendable (URL, [URL]) throws -> Void

        public init(
            unresolved: @escaping @Sendable (URL) -> [URL],
            resolve: @escaping @Sendable (URL, [URL]) throws -> Void
        ) {
            self.unresolved = unresolved
            self.resolve = resolve
        }

        #if canImport(Darwin)
        public static let iCloud = ConflictVersions(
            unresolved: { NSFileVersion.unresolvedConflictVersionsOfItem(at: $0)?.map(\.url) ?? [] },
            resolve: { file, urls in
                let named = Set(urls.map(\.standardizedFileURL))
                for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: file) ?? []
                where named.contains(version.url.standardizedFileURL) {
                    version.isResolved = true
                    // Resolved is what matters; removing the copy only frees
                    // its space, and a failure there leaves nothing unmerged.
                    try? version.remove()
                }
            }
        )
        #endif
    }

    /// What keeps other writers out of a file while the store reads, replaces
    /// or deletes it: `coordinate` runs the body with the URL to use, once,
    /// or throws without running it.
    struct Coordination: Sendable {
        enum Access: Sendable { case reading, replacing, deleting }

        let coordinate: @Sendable (URL, Access, (URL) throws -> Void) throws -> Void

        #if canImport(Darwin)
        /// `NSFileCoordinator`, which iCloud and every other coordinating
        /// writer on the device wait for.
        static let fileCoordinator = Coordination { url, access, body in
            var coordinationError: NSError?
            var failure: Error?
            var ran = false
            let coordinator = NSFileCoordinator()
            switch access {
            case .reading:
                coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
                    ran = true
                    do { try body(coordinated) } catch { failure = error }
                }
            case .replacing, .deleting:
                coordinator.coordinate(
                    writingItemAt: url, options: access == .deleting ? .forDeleting : .forReplacing,
                    error: &coordinationError
                ) { coordinated in
                    ran = true
                    do { try body(coordinated) } catch { failure = error }
                }
            }
            if let failure { throw failure }
            guard ran else { throw (coordinationError as Error?) ?? StoreError.unreadable(url.path) }
        }
        #endif
    }

    public let root: URL
    private var requiresRoot = false
    private let downloadTimeout: Duration
    private let conflictVersions: ConflictVersions
    private let coordination: Coordination
    private let startDownloading: @Sendable (URL) throws -> Void

    #if canImport(Darwin)
    /// `startDownloading` asks iCloud for an evicted file. It must come before
    /// the wait: on iOS a coordinated read of an evicted file doesn't
    /// reliably start the download. Tests pass their own to make a file
    /// arrive without iCloud.
    public init(
        root: URL,
        downloadTimeout: Duration = .seconds(30),
        conflictVersions: ConflictVersions = .iCloud,
        startDownloading: @escaping @Sendable (URL) throws -> Void = {
            try FileManager.default.startDownloadingUbiquitousItem(at: $0)
        }
    ) {
        self.init(
            root: root, downloadTimeout: downloadTimeout, conflictVersions: conflictVersions,
            coordination: .fileCoordinator, startDownloading: startDownloading
        )
    }
    #endif

    init(
        root: URL,
        downloadTimeout: Duration,
        conflictVersions: ConflictVersions,
        coordination: Coordination,
        startDownloading: @escaping @Sendable (URL) throws -> Void
    ) {
        self.root = root
        self.downloadTimeout = downloadTimeout
        self.conflictVersions = conflictVersions
        self.coordination = coordination
        self.startDownloading = startDownloading
    }

    public func requiringRoot() -> Self {
        var store = self
        store.requiresRoot = true
        return store
    }

    public func makingRoot() throws -> Self {
        if !requiresRoot, !rootIsThere {
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            } catch where !rootIsThere {
                // Its parent is gone too, as with a disk that isn't mounted.
                throw FileManager.default.fileExists(atPath: root.deletingLastPathComponent().path)
                    ? error : StoreError.missingRoot
            } catch {}
        }
        return requiringRoot()
    }

    private var rootIsThere: Bool { Self.isFolder(root) }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Throws where the folder is required and missing. Asked after nothing
    /// was found, so a folder that went meanwhile isn't an answer of "absent".
    private func checkRoot() throws {
        if requiresRoot, !rootIsThere { throw StoreError.missingRoot }
    }

    /// Makes the folders a file goes in, below `root` and one at a time, so
    /// each is made only where its parent still is.
    func makeFolders(for path: String) throws {
        var folder = root
        for component in LampPath.components(path).dropLast() {
            folder.appendPathComponent(component)
            if Self.isFolder(folder) { continue }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch where Self.isFolder(folder) {
                // Another writer made it first.
            } catch where !rootIsThere {
                throw StoreError.missingRoot
            }
        }
    }

    /// A file's revision, from the digest of its bytes.
    public static func revision(forDigest digest: String) -> String { "\"\(digest)\"" }

    /// Whether a folder could ever show this revision. Devices can reach one
    /// library as a folder and through a server, and a manifest then names
    /// the server's own revisions too.
    static func isRevision(_ revision: String) -> Bool {
        let token = LampSyncConditionalWrite.token(for: revision).utf8
        return token.count == 64 && token.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    // MARK: - Decisions

    /// What a coordinated write or delete does, decided inside the
    /// coordinated block from what it finds there.
    enum Outcome: Equatable {
        case proceed
        /// The condition no longer holds: a refusal, as a server's 412 is.
        case refuse
        case unresolved
        /// A delete found nothing to delete.
        case nothingThere
    }

    /// Unresolved versions stop it. A placeholder that appeared means iCloud
    /// is replacing the file under us, and a version the bytes were merged
    /// from that has gone means they may say what was discarded with it
    /// (`withdrawn`). Otherwise the condition decides.
    /// (`Verification/SyncMerge.lean`: `directoryWrite`.)
    static func writeOutcome(
        condition: LampSyncWriteCondition,
        exists: Bool,
        currentRevision: () throws -> String,
        placeholderVisible: Bool,
        unresolved: Bool,
        withdrawn: Bool
    ) rethrows -> Outcome {
        if unresolved { return .unresolved }
        if placeholderVisible || withdrawn { return .refuse }
        switch condition {
        case .unconditional: return .proceed
        case .ifAbsent: return exists ? .refuse : .proceed
        case .ifRevision(let expected):
            guard exists else { return .refuse }
            return LampSyncConditionalWrite.namesSameRevision(try currentRevision(), expected) ? .proceed : .refuse
        }
    }

    /// Whether versions may be resolved with nothing written: as a write over
    /// the copy `kept`, since each resolved is a copy thrown away.
    /// (`directoryResolve`.)
    static func resolveOutcome(
        kept: String,
        exists: Bool,
        currentRevision: () throws -> String,
        placeholderVisible: Bool,
        withdrawn: Bool
    ) rethrows -> Outcome {
        try writeOutcome(
            condition: .ifRevision(kept), exists: exists, currentRevision: currentRevision,
            placeholderVisible: placeholderVisible, unresolved: false, withdrawn: withdrawn
        )
    }

    /// As a write, except that a file already gone is done, and a delete
    /// "only where absent" can only refuse. (`directoryDelete`.)
    static func deleteOutcome(
        condition: LampSyncWriteCondition,
        exists: Bool,
        currentRevision: () throws -> String,
        placeholderVisible: Bool,
        unresolved: Bool
    ) rethrows -> Outcome {
        if unresolved { return .unresolved }
        if placeholderVisible { return .refuse }
        guard exists else { return .nothingThere }
        switch condition {
        case .unconditional: return .proceed
        case .ifAbsent: return .refuse
        case .ifRevision(let expected):
            return LampSyncConditionalWrite.namesSameRevision(try currentRevision(), expected) ? .proceed : .refuse
        }
    }

    // MARK: - LampSyncRemoteStore

    /// The folder's entries, without revisions. An evicted file's placeholder
    /// is reported under the file's own name: the file is there, only not
    /// downloaded. Each file is asked once for versions, which reads none.
    public func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
        try Task.checkCancellation()
        // A directory request may end in one slash. Preserve any other
        // empty part for the same validation as a read or write.
        let path = directory.unicodeScalars.last == "/"
            ? String(decoding: directory.utf8.dropLast(), as: UTF8.self) : directory
        let folder = directory.isEmpty ? root : try url(for: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else {
            try checkRoot()
            return nil
        }
        guard isDirectory.boolValue else { throw StoreError.unreadable(path) }
        var found: [String: Bool] = [:]
        for item in try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey]
        ) {
            if let name = Self.evictedName(item.lastPathComponent) {
                found[name] = found[name] ?? false
            } else {
                let isFolder = try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory ?? false
                found[item.lastPathComponent] = isFolder
            }
        }
        return found.keys.sorted().map { name in
            LampSyncRemoteEntry(
                path: path.isEmpty ? name : "\(path)/\(name)", name: name,
                isDirectory: found[name] ?? false, revision: nil, modifiedAt: nil, size: nil,
                hasVersions: found[name] == false && hasUnresolvedVersions(folder.appendingPathComponent(name))
            )
        }
    }

    public func read(path: String) async throws -> LampSyncRemoteFile? {
        try await LampSyncScratchFile.with { scratch in
            guard let file = try await read(path: path, into: scratch) else { return nil }
            return LampSyncRemoteFile(data: try Data(contentsOf: file.url), revision: file.revision)
        }
    }

    /// Copies the file out under coordination, and names the revision of the
    /// bytes copied. The copy keeps the file's modification date, so a caller
    /// may read it off `destination` as the date of those bytes: `list`
    /// carries none. It dates them and no more; what the bytes are is the
    /// revision, their digest.
    public func read(path: String, into destination: URL) async throws -> LampSyncDownloadedFile? {
        guard try await materialize(path) else { return nil }
        let source = try url(for: path)
        let digest: String? = try coordinate(.reading, source) { coordinated in
            try rejectSymbolicLinks(path)
            if hasUnresolvedVersions(coordinated) { throw StoreError.unresolvedVersions(path) }
            guard FileManager.default.fileExists(atPath: coordinated.path) else { return nil }
            try? FileManager.default.removeItem(at: destination)
            try Self.copy(coordinated, to: destination)
            return try LampSyncContentRevision.digest(forFileAt: destination)
        }
        guard let digest else {
            try checkRoot()
            return nil
        }
        return LampSyncDownloadedFile(url: destination, revision: Self.revision(forDigest: digest))
    }

    /// Reads and digests the file: only for a file the manifest doesn't
    /// record, since it downloads an evicted one.
    public func revision(path: String) async throws -> String? {
        guard try await materialize(path) else { return nil }
        let source = try url(for: path)
        return try coordinate(.reading, source) { coordinated in
            try rejectSymbolicLinks(path)
            if hasUnresolvedVersions(coordinated) { throw StoreError.unresolvedVersions(path) }
            guard FileManager.default.fileExists(atPath: coordinated.path) else {
                try checkRoot()
                return nil
            }
            return Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: coordinated))
        }
    }

    public func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
        try await replace(path, condition: condition, digest: LampSyncContentRevision.digest(for: data)) {
            try data.write(to: $0, options: .atomic)
        }
    }

    public func write(fileAt source: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
        try await replace(path, condition: condition, digest: LampSyncContentRevision.digest(forFileAt: source)) {
            try Data(contentsOf: source, options: .alwaysMapped).write(to: $0, options: .atomic)
        }
    }

    public func delete(path: String, condition: LampSyncWriteCondition) async throws {
        // An evicted file is fetched first, so its revision can be compared
        // and the file itself, not its placeholder, is what goes.
        guard try await materialize(path) else { return }
        let target = try url(for: path)
        try coordinate(.deleting, target) { coordinated in
            try rejectSymbolicLinks(path)
            let outcome = try Self.deleteOutcome(
                condition: condition,
                exists: FileManager.default.fileExists(atPath: coordinated.path),
                currentRevision: { Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: coordinated)) },
                placeholderVisible: FileManager.default.fileExists(atPath: Self.placeholder(for: coordinated).path),
                unresolved: hasUnresolvedVersions(coordinated)
            )
            switch outcome {
            case .proceed: try FileManager.default.removeItem(at: coordinated)
            case .nothingThere: try checkRoot()
            case .refuse: throw LampSyncConditionalWrite.WriteError.conflict
            case .unresolved: throw StoreError.unresolvedVersions(path)
            }
        }
    }

    // MARK: - LampSyncVersionedStore

    public func readWithVersions(
        path: String, into destination: URL
    ) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile]) {
        guard try await materialize(path) else { return (nil, []) }
        let source = try url(for: path)
        return try coordinate(.reading, source) { coordinated in
            try rejectSymbolicLinks(path)
            guard FileManager.default.fileExists(atPath: coordinated.path) else {
                try checkRoot()
                return (nil, [])
            }
            try? FileManager.default.removeItem(at: destination)
            try Self.copy(coordinated, to: destination)
            let current = LampSyncDownloadedFile(
                url: destination,
                revision: Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: destination))
            )
            var versions: [LampSyncDownloadedFile] = []
            do {
                for version in conflictVersions.unresolved(coordinated) {
                    let copy = try Self.copyOut(version, of: path)
                    versions.append(LampSyncDownloadedFile(
                        url: copy,
                        revision: Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: copy))
                    ))
                }
            } catch {
                for version in versions { try? FileManager.default.removeItem(at: version.url) }
                throw error
            }
            return (current, versions)
        }
    }

    /// A copy of the current file, dated as the file is: a caller reads the
    /// date of the bytes off the copy. Apple's copy keeps the date itself;
    /// Linux's Foundation dates a copy when it was made.
    private static func copy(_ file: URL, to destination: URL) throws {
        try FileManager.default.copyItem(at: file, to: destination)
        #if !canImport(Darwin)
        let failure = LampPlatformFile.copyModificationTime(from: file.path, to: destination.path)
        guard failure == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure)) }
        #endif
    }

    /// A copy of a conflict version as a scratch file of its own, directly in
    /// the temporary directory, which the caller removes.
    ///
    /// Not through `LampSyncScratchFile.with`, because the copy outlives this
    /// read. A copy keeps the version's date, which is the other device's
    /// save and usually from before this launch: made at a scratch name, it
    /// is what the phone's launch sweep removes, while the caller still
    /// means to read it. So it is made in a folder of its own, dated now
    /// there, and only then moved out to its name, which carries the date
    /// with it. The caller still gets one file to remove and nothing beside
    /// it, and at no moment is there an old-dated file at a scratch name.
    /// Nothing reads a version's date: the settings store reads its bytes.
    ///
    /// Only an ordinary file is copied out, as only one is published
    /// (`Documentation/decisions/0010`). A version the provider names may be
    /// a symbolic link, which `copyItem` copies as a link: re-dating that
    /// would re-date whatever file it points to, wherever it is, and reading
    /// it would read that file. So the copy is judged as it stands, not
    /// followed, before anything about it is changed.
    private static func copyOut(_ version: URL, of path: String) throws -> URL {
        let folder = try LampSyncScratchFile.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let staged = folder.appendingPathComponent("version")
        try FileManager.default.copyItem(at: version, to: staged)
        // `attributesOfItem` does not follow a link at the path it is given.
        guard try FileManager.default.attributesOfItem(atPath: staged.path)[.type] as? FileAttributeType
            == .typeRegular
        else { throw StoreError.unsafePath(path) }
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: staged.path)
        let copy = LampSyncScratchFile.url()
        try FileManager.default.moveItem(at: staged, to: copy)
        return copy
    }

    public func resolveVersions(
        of path: String, writing data: Data, ifRevision revision: String, resolving versions: Set<String>
    ) async throws -> String {
        try await replace(
            path, condition: .ifRevision(revision), digest: LampSyncContentRevision.digest(for: data),
            resolving: versions
        ) {
            try data.write(to: $0, options: .atomic)
        }
    }

    public func resolveVersions(
        of path: String, keeping revision: String, resolving versions: Set<String>
    ) async throws {
        guard try await materialize(path) else { throw LampSyncConditionalWrite.WriteError.conflict }
        let file = try url(for: path)
        try coordinate(.replacing, file) { coordinated in
            try rejectSymbolicLinks(path)
            let named = try named(versions, of: coordinated)
            let outcome = try Self.resolveOutcome(
                kept: revision,
                exists: FileManager.default.fileExists(atPath: coordinated.path),
                currentRevision: { Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: coordinated)) },
                placeholderVisible: FileManager.default.fileExists(atPath: Self.placeholder(for: coordinated).path),
                withdrawn: !versions.isSubset(of: named.map(\.revision))
            )
            guard outcome == .proceed else { throw LampSyncConditionalWrite.WriteError.conflict }
            if !named.isEmpty { try conflictVersions.resolve(coordinated, named.map(\.url)) }
        }
    }

    /// The file's unresolved versions of these revisions.
    private func named(_ revisions: Set<String>, of file: URL) throws -> [(url: URL, revision: String)] {
        try conflictVersions.unresolved(file).map {
            ($0, Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: $0)))
        }.filter { revisions.contains($0.1) }
    }

    public func hasVersions(path: String) async throws -> Bool {
        if hasUnresolvedVersions(try url(for: path)) { return true }
        try checkRoot()
        return false
    }

    // MARK: - Files

    /// Writes the file where `condition` holds. With `resolving`, versions
    /// don't stop the write, but every one whose revision is named must still
    /// be there. Once it's made, those are resolved, in the same coordinated
    /// block.
    private func replace(
        _ path: String,
        condition: LampSyncWriteCondition,
        digest: String,
        resolving: Set<String>? = nil,
        writing: (URL) throws -> Void
    ) async throws -> String {
        try Task.checkCancellation()
        // A revision can only be compared once an evicted file has arrived.
        if case .ifRevision = condition { _ = try await materialize(path) }
        let destination = try url(for: path)
        try makeFolders(for: path)
        try rejectSymbolicLinks(path)
        try coordinate(.replacing, destination) { coordinated in
            try rejectSymbolicLinks(path)
            let outcome = try Self.writeOutcome(
                condition: condition,
                exists: FileManager.default.fileExists(atPath: coordinated.path),
                currentRevision: { Self.revision(forDigest: try LampSyncContentRevision.digest(forFileAt: coordinated)) },
                placeholderVisible: FileManager.default.fileExists(atPath: Self.placeholder(for: coordinated).path),
                unresolved: resolving == nil && hasUnresolvedVersions(coordinated),
                withdrawn: try resolving.map { try !$0.isSubset(of: named($0, of: coordinated).map(\.revision)) } ?? false
            )
            switch outcome {
            case .proceed, .nothingThere:
                try writing(coordinated)
                let merged = try resolving.map { try named($0, of: coordinated) } ?? []
                if !merged.isEmpty { try conflictVersions.resolve(coordinated, merged.map(\.url)) }
            case .refuse: throw LampSyncConditionalWrite.WriteError.conflict
            case .unresolved: throw StoreError.unresolvedVersions(path)
            }
        }
        return Self.revision(forDigest: digest)
    }

    /// Whether the file is there, downloading it first if it's evicted.
    /// A file that never arrives is an error, never "absent", and so is one
    /// in a required folder that is missing itself.
    private func materialize(_ path: String) async throws -> Bool {
        try Task.checkCancellation()
        let file = try url(for: path)
        let placeholder = Self.placeholder(for: file)
        let hasFile = FileManager.default.fileExists(atPath: file.path)
        let hasPlaceholder = FileManager.default.fileExists(atPath: placeholder.path)
        if hasFile && hasPlaceholder { throw StoreError.unresolvedVersions(path) }
        if hasFile { return true }
        guard hasPlaceholder else {
            try checkRoot()
            return false
        }
        try startDownloading(file)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: downloadTimeout)
        while !FileManager.default.fileExists(atPath: file.path) {
            guard clock.now < deadline else { throw StoreError.unreadable(path) }
            try await Task.sleep(for: .milliseconds(500))
        }
        return true
    }

    private func url(for path: String) throws -> URL {
        guard LampPath.components(path).allSatisfy(LampPath.isComponent) else {
            throw StoreError.unsafePath(path)
        }
        try rejectSymbolicLinks(path)
        return root.appendingPathComponent(path)
    }

    /// No component of the path may be a link, which could lead a write out
    /// of the folder. Checked before and again inside coordination.
    private func rejectSymbolicLinks(_ path: String) throws {
        var url = root
        for component in LampPath.components(path) {
            url.appendPathComponent(component)
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw StoreError.unsafePath(path)
            }
        }
    }

    static func placeholder(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
    }

    /// The file an iCloud placeholder name stands for.
    static func evictedName(_ name: String) -> String? {
        guard let file = LampPath.removingPrefix(".", from: name),
              LampPath.hasSuffix(".icloud", in: file), file.utf8.count > ".icloud".utf8.count else { return nil }
        return String(decoding: file.utf8.dropLast(".icloud".utf8.count), as: UTF8.self)
    }

    private func hasUnresolvedVersions(_ url: URL) -> Bool {
        !conflictVersions.unresolved(url).isEmpty
    }

    /// The body's result, run under the store's coordination. Another writer
    /// can hold its turn back a long time, so a task cancelled meanwhile does
    /// nothing with it.
    private func coordinate<T>(_ access: Coordination.Access, _ url: URL, _ body: (URL) throws -> T) throws -> T {
        var result: T?
        do {
            try coordination.coordinate(url, access) {
                try Task.checkCancellation()
                result = try body($0)
            }
        } catch where access == .replacing && !(error is CancellationError) && !rootIsThere {
            // Gone before the write or during it: no refusal, and nothing
            // that trying again at once would mend.
            throw StoreError.missingRoot
        }
        guard let result else { throw StoreError.unreadable(url.path) }
        return result
    }
}
