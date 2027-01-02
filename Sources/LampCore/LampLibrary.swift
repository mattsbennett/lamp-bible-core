#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Darwin)
import Darwin
#endif
import Foundation
import GRDB
import LampModuleKit

/// An item omitted from an installed module when it became editable.
public struct LampItemHeldElsewhere: Identifiable, Equatable, Hashable, Sendable {
    public struct Holder: Equatable, Hashable, Sendable {
        public let moduleID: String
        public let moduleName: String
        public let key: String
        public let title: String

        public static func == (lhs: Self, rhs: Self) -> Bool {
            LampExactID.same(lhs.moduleID, rhs.moduleID) && LampExactID.same(lhs.key, rhs.key)
                && lhs.moduleName == rhs.moduleName && lhs.title == rhs.title
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(LampExactID(moduleID))
            hasher.combine(LampExactID(key))
            hasher.combine(moduleName)
            hasher.combine(title)
        }
    }

    public let moduleID: String
    public let kind: LampPersonalItemKind
    public let key: String
    public let title: String
    public let holder: Holder

    /// Keep byte-distinct IDs distinct even when Swift compares the original strings as equal.
    public var id: String {
        "\(kind.rawValue):\(Data(moduleID.utf8).base64EncodedString()):\(Data(key.utf8).base64EncodedString())"
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && LampExactID.same(lhs.moduleID, rhs.moduleID) && LampExactID.same(lhs.key, rhs.key)
            && lhs.title == rhs.title && lhs.holder == rhs.holder
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(LampExactID(moduleID))
        hasher.combine(LampExactID(key))
        hasher.combine(title)
        hasher.combine(holder)
    }
}

/// What an edit of a writing the caller holds came to
/// (`LampLibrary.savePersonalDevotional(_:overCopySavedAt:)`).
public enum LampHeldWritingSave: Equatable, Sendable {
    /// Written, as stored.
    case saved(LampDevotional)
    /// A newer copy is stored, and was left as it is.
    case newer
    /// No copy is stored: the writing was deleted while it was held.
    case notStored
}

/// What an edit of a verse's note the caller holds came to
/// (`LampLibrary.savePersonalVerseNote(_:reference:moduleID:over:)`).
public enum LampHeldNoteSave: Equatable, Sendable {
    /// Stored, and read back as the next load gives it. A stored note that
    /// already said what the edit says is this too, and keeps its own time.
    case saved(LampVerseNote)
    /// The stored note isn't the one the caller held, and was left as it is.
    /// Nil when there is none: it was deleted while it was held.
    case changed(LampVerseNote?)
    /// The edit has no words (`LampLibrary.VerseNoteEdit.isEmpty`). Whatever
    /// is stored was left as it is.
    case blank
}

/// How putting back a writing deleted while it was held came out.
public enum LampWritingPutBack: Equatable, Sendable {
    /// Written, as stored, and dated after the deletion.
    case saved(LampDevotional)
    /// A newer copy is stored, and was left as it is.
    case newer
    /// It was deleted on this device, so it stays deleted.
    case deletedHere
}

/// How to date the installed archive. Sync uses `LampSyncSavedAt.installedChoice`
/// for both cases. A queued local removal lets a non-epoch date count again.
/// Otherwise sync needs readable records showing a new path or changed bytes.
public enum LampInstallDating: Sendable {
    /// Stamp the reader's choice with the current time. When sync recognises
    /// the choice, first adoption keeps every available item and the pick time must
    /// be strictly later than a module tombstone to supersede it.
    case pickedNow

    /// Keep the source file's modification date. Only a date recognised
    /// as a choice counts for adoption or against a tombstone. The epoch
    /// always means an undated copy.
    case keepSourceDate
}

/// A persistent, module-native Lamp Bible library.
///
/// Installable `.lamp` files remain the portable source of truth. A verified,
/// decompressed SQLite copy is stored beside them so readers can open chapters
/// immediately without recomputing a database on every launch.
public actor LampLibrary {
    public nonisolated let rootURL: URL
    nonisolated let workspaceInventory = LampSyncWorkspaceInventory.Walk()

    let fileManager: FileManager
    private let movesWritingFiles: Bool
    private let bundledModulesArchiveURL: URL?
    private var cachedBundledDatabaseURL: URL?
    private var cachedBundledModules: [LampInstalledModule]?
    private var cachedBundledModulesRevision: LampDatabaseFileRevision?
    /// Each read-only connection by path, with the revision of its file and
    /// which file of word lists, if any, it has attached.
    private var openDatabases: [String: (
        revision: LampDatabaseFileRevision, words: LampDatabaseFileIdentity?, queue: DatabaseQueue
    )] = [:]
    /// The open connections, least recently used first, and how many are
    /// kept. See `Documentation/decisions/0006`: each one holds a file
    /// descriptor, and an app launched from the Finder gets 256 of those in
    /// all — measured — so a library of a few hundred modules could exhaust
    /// them and then fail to open anything at all, a module or a socket
    /// alike. Forty-eight is well above what any one screen reads from (a
    /// chapter with its notes and highlights modules, a search across a
    /// kind) and well below the budget.
    private var openDatabaseOrder: [String] = []
    private let openDatabaseLimit = 48
    /// Whether this process has looked at the index on disk yet.
    private var readInstalledModuleIndex = false
    /// How many module databases this library has opened and inspected, so a
    /// test can prove an inspection did not happen.
    var installedModuleInspections = 0
    private var installedMetadata: [String: (
        revision: LampDatabaseFileRevision, byteCount: Int, module: LampInstalledModule
    )] = [:]
    /// Each translation's verse numbering, read once: comparing translations
    /// asks for it on every chapter.
    ///
    /// Keyed by the file read as well as the ID: another library installing
    /// a translation over a bundled one of the same ID moves the ID to a
    /// file this one has never opened, so no revision is seen to move, and
    /// an ID-only key kept the bundle's numbering. Found by Codex.
    private var versifications: [CachedModuleKey: LampVersification] = [:]
    /// Each translation's verse-0 refs (`titleVerses(moduleID:)`), read
    /// once, keyed and forgotten as `versifications` is.
    private var titleVerseSets: [CachedModuleKey: Set<Int>] = [:]

    /// A module ID and the database file it was read from.
    private struct CachedModuleKey: Hashable {
        let moduleID: String
        let path: String
    }
    /// The translations installed as files, as `heldTranslationID` last
    /// read them, and the names of the files in the folder they were read
    /// from: a module installed or removed, by this library or another
    /// open on the same folder, changes them.
    private var installedTranslationIDs: (files: Set<String>, ids: Set<String>)?
    private var strongsIndexQueue: DatabaseQueue?
    /// The personal indexes opened, by path.
    private(set) var personalIndexQueues: [String: DatabaseQueue] = [:]
    /// The module databases whose words are being listed, by path, and the
    /// revision each was last looked at in, so it is looked at again only
    /// once it changes.
    private var wordListTasks: [String: Task<Void, Never>] = [:]
    private var wordListsChecked: [String: LampDatabaseFileRevision] = [:]
    /// The UserData file this library last made its tables in, by device
    /// and inode, and its schema as that left it: until either changes, as
    /// when another process or an older version alters it, it isn't done
    /// again on every call.
    private var preparedUserDatabase: (file: LampDatabaseFileIdentity, schema: Int)?
    /// Each translation's fingerprint as last read, until a module is written.
    private var strongsFingerprints: [String: (revision: LampDatabaseFileRevision, value: String)] = [:]
    private var strongsIndexesBuilding: Set<String> = []
    /// Each published collection's compiled archive, against what it was
    /// built from. See `Documentation/decisions/0002`.
    private var personalArchives: [String: PersonalArchive] = [:]
    /// The server's rows for writings held back here, by source and path, so
    /// a waiting writing doesn't download the whole file on every pass.
    private var serverWritingRows: [String: ServerWritingRows] = [:]
    /// Tests check eviction directly. A revision miss alone would also recompile.
    var cachedPersonalArchiveKeys: Set<String> { Set(personalArchives.keys) }
    /// Only replacing the database changes the identity in every kind's revision.
    private var personalDatabaseGeneration = 0
    /// A reader can still have a mark open under the ID a fold retired.
    /// It holds only where the fold does.
    private var highlightRedirects: [LampExactID: (into: LampExactID, fold: HighlightHistory)] = [:]
    /// A pass can throw after a local fold commits, before returning its report.
    public private(set) var highlightSetFoldCount: UInt64 = 0
    /// Replacing the database or erasing a collection invalidates compiles
    /// already running off the actor. They must not refill the cache.
    private var personalArchiveGeneration = 0
    /// How many archives this library has actually compiled, for a test that
    /// means to prove one was not compiled again.
    var personalArchiveCompiles = 0

    public init(
        rootURL: URL? = nil,
        bundledModulesArchiveURL: URL? = nil,
        fileManager: FileManager = .default,
        movesWritingFiles: Bool = false
    ) {
        self.movesWritingFiles = movesWritingFiles
        self.fileManager = fileManager
        self.bundledModulesArchiveURL = bundledModulesArchiveURL
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let applicationSupport = fileManager.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? fileManager.temporaryDirectory
            self.rootURL = applicationSupport
                .appendingPathComponent("Lamp Bible", isDirectory: true)
                .appendingPathComponent("Library", isDirectory: true)
        }
    }

    public func installedModules() throws -> [LampInstalledModule] {
        try installedModules(onUnreadable: { _ in })
    }

    private func installedModules(onUnreadable: (String) -> Void) throws -> [LampInstalledModule] {
        let localModules = try installedDatabases(onUnreadable: onUnreadable).map(\.module)
        // Keep the first module in our bundle for each kind and ID. Local copies still override it.
        var modulesByKey = Dictionary(
            try bundledModules().map { ("\($0.kind.rawValue):\($0.id)", $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for module in localModules {
            modulesByKey["\(module.kind.rawValue):\(module.id)"] = module
        }
        return modulesByKey.values.sorted {
                if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    /// The ID of the held translation a reference to `id` reads as: `id`
    /// itself when it is held, so two translations held side by side are
    /// never confused, and otherwise the one its name now belongs to
    /// (`LampTranslationID.held`), as a bundle built before or after the
    /// rename, or an import made before it, may hold. An ID never renamed is
    /// itself, at no cost, and one nothing holds is returned as it is, for
    /// the lookup to report.
    ///
    /// Asked on every read of a renamed translation, so it reads the
    /// installed translations once and again only when the files in the
    /// folder holding them change, and the bundle's list, which is cached. Translations
    /// only: a dictionary that happens to share the other spelling is not
    /// the translation asked for.
    func heldTranslationID(_ id: String) -> String {
        let ids = LampTranslationID.equivalents(of: id)
        guard ids.count > 1 else { return id }
        let bundled = ((try? bundledModules()) ?? []).filter { $0.kind == .translation }.map(\.id)
        return LampTranslationID.held(id, among: installedTranslationFileIDs().union(bundled)) ?? id
    }

    private func installedTranslationFileIDs() -> Set<String> {
        let files = (try? fileManager.contentsOfDirectory(atPath: databasesURL.path)).map(Set.init)
        if let files, let known = installedTranslationIDs, known.files == files {
            return known.ids
        }
        let ids = Set(((try? installedDatabases()) ?? []).map(\.module).filter { $0.kind == .translation }.map(\.id))
        if let files { installedTranslationIDs = (files, ids) }
        return ids
    }

    /// `heldTranslationID` of each, for a lookup that filters by ID.
    func heldTranslationIDs(_ ids: Set<String>?) -> Set<String>? {
        ids.map { Set($0.map(heldTranslationID)) }
    }

    /// Each installed module with the `.lamp` file that holds it, for a sync
    /// that publishes modules as files. Modules shipped inside the app are
    /// not here: they have no file of their own, and are never published.
    public func installedModuleFiles() throws -> [LampInstalledModuleFile] {
        try installedDatabases()
            .compactMap { installed -> LampInstalledModuleFile? in
                guard installed.hasModuleFile else { return nil }
                return LampInstalledModuleFile(module: installed.module, fileURL: installed.moduleFileURL)
            }
            .sorted {
                $0.module.kind != $1.module.kind
                    ? $0.module.kind.rawValue < $1.module.kind.rawValue
                    : $0.module.id < $1.module.id
            }
    }

    typealias InstalledDatabase = (module: LampInstalledModule, moduleFileURL: URL, hasModuleFile: Bool)

    /// The installed databases the library reads, each with its module.
    ///
    /// A module is read from the file its storage key names and from no
    /// other, so a database under any other name is not part of the library
    /// even when it holds a module. Listing one anyway gave a module two
    /// files: five old copies of NIC lay beside the one this Mac read, and
    /// sync, which publishes one file per module ID and keeps the first it is
    /// handed, was handed an old one. The newer NIC never left this Mac, and
    /// removing NIC would have left it listed, from a copy nothing opens.
    func installedDatabases(
        visitDictionary: ((LampInstalledModule, DatabaseQueue) throws -> Void)? = nil
    ) throws -> [InstalledDatabase] {
        try installedDatabases(onUnreadable: { _ in }, visitDictionary: visitDictionary)
    }

    /// `onUnreadable` is given the file name of each database left out
    /// because it can't be read.
    private func installedDatabases(
        onUnreadable: (String) -> Void,
        visitDictionary: ((LampInstalledModule, DatabaseQueue) throws -> Void)? = nil
    ) throws -> [InstalledDatabase] {
        try prepareDirectories()
        let databaseURLs = try fileManager.contentsOfDirectory(
            at: databasesURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let livePaths = Set(databaseURLs.map(\.path))
        // What a previous run inspected, read once per process. Inspecting a
        // module means opening its database and reading its metadata, and a
        // library of several hundred paid that on every launch for modules
        // that had not changed since the last one
        // (`Documentation/decisions/0005`).
        if !readInstalledModuleIndex {
            readInstalledModuleIndex = true
            for (path, entry) in InstalledModuleIndex.read(at: installedModuleIndexURL).entries
            where livePaths.contains(path) && installedMetadata[path] == nil {
                guard let module = entry.module.module else { continue }
                installedMetadata[path] = (entry.revision, entry.byteCount, module)
            }
        }
        installedMetadata = installedMetadata.filter { livePaths.contains($0.key) }
        let inspectedBefore = installedMetadata
        defer {
            // Written only when something was inspected, so a listing that
            // answered from what it already had writes nothing. The byte count
            // counts as a change: a `.lamp` file removed or replaced beside an
            // untouched database re-inspects the module, and an index that did
            // not record the new count would have every launch re-inspect it
            // again. Found by a Codex review.
            let moved = installedMetadata.contains { path, entry in
                guard let before = inspectedBefore[path] else { return true }
                return before.revision != entry.revision || before.byteCount != entry.byteCount
            }
            if moved || installedMetadata.count != inspectedBefore.count {
                InstalledModuleIndex(installedMetadata).write(to: installedModuleIndexURL)
            }
        }
        return try databaseURLs
            // Installs and reads use lowercase .sqlite. Accepting other spellings
            // could list a database the single-path probe misses on a case-sensitive volume.
            .filter { $0.pathExtension == "sqlite" }
            .compactMap { databaseURL in
                let name = databaseURL.deletingPathExtension().lastPathComponent
                let moduleFileURL = modulesURL
                    .appendingPathComponent(name)
                    .appendingPathExtension("lamp")
                let byteCount = try? moduleFileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
                guard let revision = try? LampDatabaseFileRevision(url: databaseURL) else {
                    onUnreadable(databaseURL.lastPathComponent)
                    return nil
                }
                var inspection: DatabaseQueue?
                let module: LampInstalledModule
                if let cached = installedMetadata[databaseURL.path],
                   cached.revision == revision, cached.byteCount == (byteCount ?? 0) {
                    module = cached.module
                } else {
                    installedModuleInspections += 1
                    guard let queue = try? Self.inspectionQueue(at: databaseURL),
                          let inspected = try? Self.inspectDatabase(
                        queue: queue, fallbackID: nil,
                        compressedByteCount: byteCount ?? 0, verifyIntegrity: false
                    ) else {
                        onUnreadable(databaseURL.lastPathComponent)
                        return nil
                    }
                    inspection = queue
                    module = inspected
                    installedMetadata[databaseURL.path] = (revision, byteCount ?? 0, module)
                }
                guard name == storageKey(for: module.id) else { return nil }
                if let visitDictionary, module.kind == .dictionary {
                    do {
                        try visitDictionary(module, inspection ?? Self.inspectionQueue(at: databaseURL))
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try Task.checkCancellation()
                        return nil
                    }
                }
                return (module, moduleFileURL, byteCount != nil)
            }
    }

    enum InstallDating {
        case choice, fetched, keep

        // The phone dates its private copy before handing it to the library.
        static func forImport(onPhone: Bool) -> Self {
            onPhone ? .keep : .choice
        }

        #if os(iOS)
        static let localImport = forImport(onPhone: true)
        #else
        static let localImport = forImport(onPhone: false)
        #endif
    }

    @discardableResult
    public func install(from sourceURL: URL) throws -> LampInstalledModule {
        try installReporting(from: sourceURL).module
    }

    /// Installs the module at `sourceURL`, and says what was done with any
    /// pictures and recordings it carried (`LampModuleMedia`). Those are
    /// placed where sync would place them, never over anything, before the
    /// module goes in, and the module is stored without them.
    ///
    /// iOS keeps the source date. Other platforms stamp the choice now.
    /// Keep this platform default until the phone moves to explicit dating
    /// in stage 6.
    ///
    /// A caller that worked out the kind itself, as with
    /// `LampPortableModuleInspector`, passes it as `expectedKind`. The two
    /// can read a file with no `module_format` differently, so one read as
    /// another kind here is refused (`InspectionError.wrongKind`) before
    /// anything is stored.
    @discardableResult
    public func installReporting(
        from sourceURL: URL, expectedKind: LampModuleKind? = nil
    ) throws -> LampModuleInstallation {
        try installReporting(from: sourceURL, dating: .localImport, expectedKind: expectedKind)
    }

    /// Installs and reports media as `installReporting(from:expectedKind:)` does, with
    /// the caller's dating for the stored archive on every platform.
    @discardableResult
    public func installReporting(
        from sourceURL: URL, dating: LampInstallDating, expectedKind: LampModuleKind? = nil
    ) throws -> LampModuleInstallation {
        let archiveDating: InstallDating = switch dating {
        case .pickedNow: .choice
        case .keepSourceDate: .keep
        }
        return try installReporting(from: sourceURL, dating: archiveDating, expectedKind: expectedKind)
    }

    /// Sync supplies the ID from the filename and the kind from the
    /// folder. Inspect the staged copy that would replace the installed files.
    /// `replacing` says what a module installed under the ID already does to
    /// it, whichever library or process put it there.
    func installReporting(
        from sourceURL: URL, dating: InstallDating, expectedID: String? = nil, expectedKind: LampModuleKind? = nil,
        replacing: Replacing = .always
    ) throws -> LampModuleInstallation {
        // Installing replaces a database file that a cached connection may be
        // holding open, so no connection outlives this call.
        defer { forgetOpenDatabases() }
        guard sourceURL.pathExtension.lowercased() == "lamp" else {
            throw LampLibraryError.invalidFileExtension
        }

        let scope = LampSecurityScope(sourceURL)
        defer { scope.end() }

        // Staged at the library's root, never in `Databases` or `Modules`,
        // whose dates sync reads as work here: a module that keeps failing
        // to install would otherwise start a pass for ever. The stored
        // module is the source's bytes, copied, and what is checked is that
        // copy, so a source changed mid-install cannot pass unchecked.
        let staging = try makeImportStaging()
        defer { try? fileManager.removeItem(at: staging) }
        let stagedModuleURL = staging.appendingPathComponent("module.lamp")
        let stagedDatabaseURL = staging.appendingPathComponent("module.sqlite")
        // A link is followed, so what is stored is a file, never a link. A
        // folder named like a module is refused before anything is copied;
        // the staged copy is checked again, for a source changed meanwhile.
        let resolvedSourceURL = sourceURL.resolvingSymlinksInPath()
        let sourceAttributes = try fileManager.attributesOfItem(atPath: resolvedSourceURL.path)
        guard sourceAttributes[.type] as? FileAttributeType == .typeRegular else {
            throw LampLibraryError.decompressionFailed
        }
        let sourceDate = sourceAttributes[.modificationDate] as? Date
        try fileManager.copyItem(at: resolvedSourceURL, to: stagedModuleURL)
        guard (try fileManager.attributesOfItem(atPath: stagedModuleURL.path))[.type] as? FileAttributeType
            == .typeRegular else { throw LampLibraryError.decompressionFailed }
        try makeStagedCopyVisible(stagedModuleURL)
        try Self.unpack(stagedModuleURL, to: stagedDatabaseURL)

        let fallbackID = sourceURL.deletingPathExtension().lastPathComponent
        try Self.beforeInstallLock?()
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        // Only damage to the incoming database says anything about the
        // download. Read the library's own IDs outside that check.
        let editable = try editableModuleIDs()
        let verified = try Self.readingIncomingModule(expectedID: expectedID) {
            try Self.importable(databaseAt: stagedDatabaseURL, fallbackID: fallbackID, editableIDs: editable)
        }
        if let expectedKind, verified.module.kind != expectedKind {
            throw LampPortableModuleInspector.InspectionError.wrongKind(expected: expectedKind, actual: verified.module.kind)
        }
        // The storage key hashes the ID's UTF-8, including its normalization.
        if let expectedID, !LampExactID.same(expectedID, verified.module.id) {
            throw LampLibraryError.moduleIdentifierMismatch(expected: expectedID, actual: verified.module.id)
        }
        return try installStaged(
            moduleURL: stagedModuleURL, databaseURL: stagedDatabaseURL, fallbackID: fallbackID,
            staging: staging, verified: verified, dating: dating, sourceDate: sourceDate, replacing: replacing
        )
    }

    /// Only the read of the downloaded database can establish a refusal.
    /// The same errors from a local database must leave the path retryable.
    private nonisolated static func readingIncomingModule<T>(expectedID: String?, _ read: () throws -> T) throws -> T {
        guard expectedID != nil else { return try read() }
        do {
            return try read()
        } catch ResultCode.SQLITE_CORRUPT, ResultCode.SQLITE_NOTADB, ResultCode.SQLITE_FORMAT {
            throw LampPortableModuleInspector.InspectionError.invalidArchive
        } catch let error as DatabaseError where error.resultCode == .SQLITE_ERROR
            && (error.message?.hasPrefix("no such column:") == true || error.message?.hasPrefix("no such table:") == true) {
            throw LampLibraryError.unsupportedModuleSchema
        }
    }

    @discardableResult
    public func install(compiledDatabaseAt sourceURL: URL) throws -> LampInstalledModule {
        try installReporting(compiledDatabaseAt: sourceURL).module
    }

    /// Installs a closed, standalone compiled database. It must name its
    /// own module and stay closed for the duration of the copy. The packer
    /// stamps the staged copy, leaving the caller's database untouched.
    /// The source must be outside the library's import staging folder
    /// and cannot be either installation destination.
    @discardableResult
    public func installReporting(compiledDatabaseAt sourceURL: URL) throws -> LampModuleInstallation {
        defer { forgetOpenDatabases() }
        let scope = LampSecurityScope(sourceURL)
        defer { scope.end() }

        func checkedFile(_ url: URL) throws -> LampFileIdentity {
            guard url.isFileURL, let file = try? LampFileIdentity(regularFileAt: url) else {
                throw LampLibraryError.databaseNotFinished
            }
            guard file.size <= LampZlib.largestModule else { throw LampLibraryError.moduleTooLarge }
            return file
        }

        // Making a staging folder clears old imports before we copy the source.
        if sourceURL.isFileURL, LampPath.relativePath(
            of: sourceURL.resolvingSymlinksInPath(), under: importStagingURL.resolvingSymlinksInPath()
        ) != nil {
            throw LampLibraryError.databaseInImportStaging
        }
        let source = try checkedFile(sourceURL)
        guard !fileManager.fileExists(atPath: sourceURL.path + "-wal"),
              !fileManager.fileExists(atPath: sourceURL.path + "-journal") else {
            throw LampLibraryError.databaseNotFinished
        }
        let staging = try makeImportStaging()
        defer { try? fileManager.removeItem(at: staging) }
        let database = staging.appendingPathComponent("module.sqlite")
        let module = staging.appendingPathComponent("module.lamp")
        try fileManager.copyItem(at: sourceURL, to: database)
        _ = try checkedFile(database)
        try makeStagedCopyVisible(database)
        // A checkpointed WAL database can have no sidecars. Check both
        // file format versions before SQLite opens the copy.
        do {
            let file = try FileHandle(forReadingFrom: database)
            defer { try? file.close() }
            try file.seek(toOffset: 18)
            guard try file.read(upToCount: 2) == Data([1, 1]) else { throw LampLibraryError.databaseNotFinished }
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: database.path)
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let verified = try Self.importable(
            databaseAt: database, fallbackID: nil, editableIDs: editableModuleIDs()
        )
        return try installStaged(
            moduleURL: module, databaseURL: database, fallbackID: nil, staging: staging,
            verified: verified, dating: .localImport,
            sourceDate: LampFileModification.date(of: source), sourceDatabase: source
        )
    }

    // A copy can inherit the source's hidden flag. The library and sync
    // both skip hidden databases when listing installed modules.
    private func makeStagedCopyVisible(_ url: URL) throws {
        #if canImport(Darwin)
        var copy = url
        var values = URLResourceValues()
        values.isHidden = false
        try copy.setResourceValues(values)
        #endif
    }

    /// Counts packs so a test can catch packing a module before its media is stripped.
    private(set) var stagedModulePacks = 0

    struct AlreadyInstalled: Error {}

    /// Lets a test install from another library before this one has the lock.
    @TaskLocal static var beforeInstallLock: (@Sendable () throws -> Void)?

    /// Lets tests obstruct a rename after preflight and picture placement.
    @TaskLocal static var beforeModuleReplacements: (@Sendable () throws -> Void)?

    private func packStaged(_ database: URL, to module: URL) throws {
        stagedModulePacks += 1
        do {
            try LampPublishedSQLite.pack(fileAt: database, to: module)
        } catch LampPublishedSQLite.Failure.notVerified {
            // Failing to verify a locally repacked copy says nothing
            // about the original download, which must remain retryable.
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: module])
        }
    }

    private func installStaged(
        moduleURL stagedModuleURL: URL, databaseURL stagedDatabaseURL: URL,
        fallbackID: String?, staging: URL, verified importable: Importable, dating: InstallDating,
        sourceDate: Date?, sourceDatabase: LampFileIdentity? = nil, replacing: Replacing = .always
    ) throws -> LampModuleInstallation {
        let module = importable.module

        // Stage and check the media before packing. An archive of the whole
        // database would take up space during the strip's free-space check.
        var installed = module
        var databaseToStore = stagedDatabaseURL
        var moduleToStore = stagedModuleURL
        let prepared = try LampModuleMedia.prepare(
            importable.media, databaseAt: stagedDatabaseURL, moduleID: module.id, kind: module.kind,
            stagingFolder: staging, beforeStaging: requireSpace
        )
        if let strippedDatabaseURL = prepared.strippedDatabaseURL {
            let strippedModuleURL = staging.appendingPathComponent("stripped.lamp")
            // Checked before either file is installed: a pack that does not
            // unpack to the stripped file would be stored, and synced, as is.
            try packStaged(strippedDatabaseURL, to: strippedModuleURL)
            // `prepare` has just run `quick_check` on this same file. Found
            // by Codex.
            installed = try Self.inspectDatabase(
                at: strippedDatabaseURL,
                fallbackID: fallbackID,
                compressedByteCount: try Self.byteCount(of: strippedModuleURL, fileManager),
                verifyIntegrity: false
            )
            guard installed.id == module.id, installed.kind == module.kind else {
                throw LampLibraryError.invalidModuleMedia("the module reads differently without its media")
            }
            databaseToStore = strippedDatabaseURL
            moduleToStore = strippedModuleURL
        } else {
            // With no media table to strip, keep an existing archive byte for byte.
            if sourceDatabase != nil {
                try packStaged(stagedDatabaseURL, to: stagedModuleURL)
            }
            installed.compressedByteCount = try Self.byteCount(of: stagedModuleURL, fileManager)
        }
        try prepareDirectories()

        let (installedDatabaseURL, installedModuleURL) = installedFileURLs(for: module.id)
        if let sourceDatabase {
            for destination in [installedDatabaseURL, installedModuleURL] {
                if let existing = try? LampFileIdentity(url: destination), existing.place == sourceDatabase.place {
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
                }
            }
        }

        // Only local modules share these filenames, keyed by ID alone.
        // Bundled modules live in a separate database. Sync may already
        // have gathered this archive for upload under the existing kind.
        // The database is derived. If it is lost, the portable file can
        // still tell us the kind. Losing both must not prevent recovery.
        // A failed read or staging write says nothing about the stored
        // bytes. Only absence or damaged content allows recovery here.
        func inspectExisting(_ file: URL, unpackTo unpacked: URL? = nil) throws -> LampInstalledModule? {
            do {
                _ = try LampFileIdentity(regularFileAt: file)
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                return nil
            }
            do {
                if let unpacked { try Self.unpack(file, to: unpacked) }
                return try Self.inspectDatabase(
                    at: unpacked ?? file, fallbackID: module.id, compressedByteCount: 0, verifyIntegrity: false
                )
            } catch ResultCode.SQLITE_ERROR where unpacked == nil {
                // A missing metadata table or column in the derived database
                // leaves the portable archive to tell us the installed kind.
                return nil
            } catch LampLibraryError.decompressionFailed, LampLibraryError.unsupportedModuleSchema,
                    LampLibraryError.missingModuleMetadata, ResultCode.SQLITE_CORRUPT,
                    ResultCode.SQLITE_NOTADB, ResultCode.SQLITE_FORMAT {
                return nil
            }
        }
        let unpackedURL = staging.appendingPathComponent("existing.sqlite")
        let existing = try inspectExisting(installedDatabaseURL)
            ?? inspectExisting(installedModuleURL, unpackTo: unpackedURL)
        if let existing, existing.kind != module.kind {
            throw LampLibraryError.moduleKindConflict(id: module.id, installed: existing.kind, incoming: module.kind)
        }
        switch replacing {
        case .always: break
        case .never: if existing != nil { throw AlreadyInstalled() }
        case .asking(_, let agreed?) where LampModuleRevision(fileAt: installedModuleURL) == agreed: break
        case .asking(let answer, _):
            if let question = try Self.replacementQuestion(
                for: installed, database: databaseToStore, picked: stagedModuleURL, stored: moduleToStore,
                over: existing, installed: (installedDatabaseURL, installedModuleURL), unpacked: unpackedURL
            ), answer?.answers(question) != true { throw question }
        }

        // Both files are on their destinations' volumes before either goes
        // in, so a folder mounted elsewhere fails the install before the
        // database moves ahead of the module. The database goes in first.
        // If the module then fails to, an existing portable module remains
        // intact and the derived database is recoverable. Each is one
        // rename(2): a reader meets the old file or the new one, never part
        // of either.
        let databaseSource = try onVolume(of: installedDatabaseURL, databaseToStore)
        defer { if databaseSource != databaseToStore { try? fileManager.removeItem(at: databaseSource) } }
        let moduleSource = try onVolume(of: installedModuleURL, moduleToStore)
        defer { if moduleSource != moduleToStore { try? fileManager.removeItem(at: moduleSource) } }

        // A copy can inherit a date years before the reader chose it. Stamp
        // the final archive before either rename, including after repacking.
        // A download is no choice, even if stripping media changed its digest
        // or the pass stops before saving the record.
        switch dating {
        case .choice:
            let chosen = Date(timeIntervalSince1970: Double(Self.nowMilliseconds()) / 1_000)
            try fileManager.setAttributes([.modificationDate: chosen], ofItemAtPath: moduleSource.path)
        case .fetched:
            try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: moduleSource.path)
        case .keep:
            // Copying or repacking can lose the date the phone supplied.
            guard let sourceDate else { throw CocoaError(.fileReadUnknown) }
            try fileManager.setAttributes([.modificationDate: sourceDate], ofItemAtPath: moduleSource.path)
        }

        // The pictures go in before the module: a book's have no folder date
        // of their own for sync to see, so a module there first could start a
        // pass that gathers only some of them. A failure on the way removes
        // only what this install placed, and the install fails whole: each
        // file only while it is still the one placed, so what another
        // process put there meanwhile stays. Once the database is in, its
        // pictures stay with it: the library reads the new text, and only
        // the portable file lags, as it would without media. Found by Codex.
        //
        // A commentary's picture whose name its folder holds in another
        // spelling is not refused as the phone's own import refuses it
        // (`isNameTaken`): core's pass, through `LampSyncReferencedMedia`,
        // takes such a file as here, and the Mac's reader shows it. So it
        // reads as the same bytes or as other bytes.
        var placedHere: [LampModuleMedia.Placed] = []
        var report = LampModuleMediaReport()
        var databaseIsIn = false
        do {
            report = try LampModuleMedia.place(
                prepared,
                destination: prepared.files.isEmpty
                    ? { _ in nil } : try mediaDestination(of: installed, media: prepared.media),
                placement: LampExclusivePlacement(stagingFolder: importStagingURL),
                placed: &placedHere
            )
            try Self.beforeModuleReplacements?()
            try Self.replace(installedDatabaseURL, withFileAt: databaseSource)
            databaseIsIn = true
            try Self.replace(installedModuleURL, withFileAt: moduleSource)
        } catch {
            if !databaseIsIn {
                for file in placedHere { file.removeIfStillHere() }
            }
            throw error
        }
        return LampModuleInstallation(module: installed, media: report)
    }

    /// Where each carried file of `module` goes: where sync would place the
    /// same file, by the functions the passes ask, or nil where it has no
    /// place here.
    private func mediaDestination(
        of module: LampInstalledModule, media: [LampBookMedia]
    ) throws -> (String) -> URL? {
        let root = rootURL
        let destination: (String) -> URL?
        if module.kind == .commentary {
            let commentaries = try installedDatabases().map(\.module).filter { $0.kind == .commentary }.map(\.id)
            let items = LampBookMediaFiles.referencedMedia(
                ofCommentary: module.id, media: media,
                commentaries: commentaries.contains(module.id) ? commentaries : commentaries + [module.id],
                remotePaths: [],
                folders: { id, others in
                    LampBookMediaFiles.libraryFolders(
                        libraryRootURL: root, moduleID: id, kind: .commentary, otherModulesOfKind: others
                    )
                },
                fileManager: fileManager
            )
            let byPath = Dictionary(items.map { ($0.remotePath, $0.localURL) }, uniquingKeysWith: { first, _ in first })
            destination = { path in
                (try? LampSyncFolderLayout.commentaryMediaPath(moduleID: module.id, filename: path)).flatMap { byPath[$0] }
            }
        } else if module.kind == .dictionary {
            let dictionaries = try installedDatabases().map(\.module).filter { $0.kind == .dictionary }.map(\.id)
            let ids = LampBookMediaFiles.DictionaryIDs(
                dictionaries: dictionaries.contains { $0.utf8.elementsEqual(module.id.utf8) }
                    ? dictionaries : dictionaries + [module.id],
                remotePaths: [String]()
            )
            destination = { [fileManager] path in
                guard let remotePath = try? LampSyncFolderLayout.dictionaryMediaPath(moduleID: module.id, filename: path)
                else { return nil }
                return LampBookMediaFiles.installURL(
                    forDictionaryRemotePath: remotePath, ids: ids,
                    folders: { id, others in
                        LampBookMediaFiles.libraryFolders(
                            libraryRootURL: root, moduleID: id, kind: .dictionary, otherModulesOfKind: others
                        )
                    },
                    fileManager: fileManager
                )
            }
        } else {
            // A book whose ID is another installed book's in another case
            // has no folder of its own on a volume that ignores case, and
            // takes nothing: a file from anywhere would be shown, and
            // published, as the other's. Found by Codex.
            let books = try installedDatabases().map(\.module).filter { $0.kind == .book }.map(\.id)
            destination = { [fileManager] path in
                guard let remotePath = try? LampSyncFolderLayout.bookMediaPath(moduleID: module.id, path: path)
                else { return nil }
                return LampBookMediaFiles.installURL(
                    forRemotePath: remotePath,
                    folders: {
                        LampBookMediaFiles.libraryFolders(
                            libraryRootURL: root, moduleID: $0, kind: .book, otherModulesOfKind: books
                        )
                    },
                    fileManager: fileManager
                )
            }
        }
        return destination
    }

    /// Refuses an install this device has not `bytes` free for, where the
    /// volume says how much it has. The larger of what it has for important
    /// use and what it has at all: a volume that answers the first with 0,
    /// as some runners' do, is not full. Asked by the Mac's M1.
    ///
    /// Asked of a URL made for the question. A URL keeps the answers it has
    /// given, so `rootURL`, held as long as the library is, can go on saying
    /// how much was free some time ago.
    func requireSpace(_ bytes: Int64) throws {
        let free = Self.freeSpace(URL(fileURLWithPath: rootURL.path, isDirectory: true))
        guard free.important != nil || free.plain != nil else { return }
        if max(free.important ?? 0, free.plain ?? 0) < bytes + (64 << 20) {
            throw LampLibraryError.insufficientSpace
        }
    }

    /// What the volume a folder is on has free, for important use and at
    /// all. A test puts its own reading here.
    @TaskLocal static var freeSpace: @Sendable (URL) -> (important: Int64?, plain: Int64?) = { folder in
        #if canImport(Darwin)
        let values = try? folder.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        )
        let important = values?.volumeAvailableCapacityForImportantUsage
        #else
        // Only Apple's platforms say what a volume has for important use.
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        let important: Int64? = nil
        #endif
        return (important, values?.volumeAvailableCapacity.map(Int64.init))
    }

    private static func byteCount(of url: URL, _ fileManager: FileManager) throws -> Int {
        try fileManager.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
    }

    /// Hidden at the library's root, and nothing sync reads: where a module
    /// being installed is unpacked and checked before it goes in. It is
    /// made once and kept, so installing never moves the root's date again.
    static let importStagingFolderName = ".lamp-import-staging"

    private var importStagingURL: URL {
        rootURL.appendingPathComponent(Self.importStagingFolderName, isDirectory: true)
    }

    /// A folder of its own for one install, in `importStagingFolderName`.
    /// Any left by an install that died more than a day ago go first; a
    /// younger one may be another process's, still installing.
    private func makeImportStaging() throws -> URL {
        let parent = importStagingURL
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let dayAgo = Date().addingTimeInterval(-86_400)
        for name in (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? [] {
            let leftover = parent.appendingPathComponent(name)
            if let date = (try? fileManager.attributesOfItem(atPath: leftover.path))?[.modificationDate] as? Date,
               date < dayAgo {
                LampExclusivePlacement.unlock(leftover)
                try? fileManager.removeItem(at: leftover)
            }
        }
        clearStaleAttachments(before: dayAgo)
        let folder = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    /// `staged`, or, where `destination`'s folder is on another volume than
    /// the staging folder, a copy of it beside `destination`, so that it can
    /// go in by rename. That copy moves the folder's date, which only a
    /// library split across volumes ever pays. The folder's volume is the
    /// one it is on once a link to it is followed. Found by Codex.
    private func onVolume(of destination: URL, _ staged: URL) throws -> URL {
        let folder = destination.deletingLastPathComponent()
        func device(_ url: URL) throws -> dev_t {
            var info = stat()
            guard fstatat(AT_FDCWD, url.path, &info, 0) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return info.st_dev
        }
        guard try device(staged) != device(folder) else { return staged }
        let beside = folder.appendingPathComponent("\(Self.importStagingFolderName)-\(UUID().uuidString)")
        try fileManager.copyItem(at: staged, to: beside)
        return beside
    }

    /// Unpacks a module file to a file, a chunk at a time, refusing one
    /// that unpacks to more than `LampZlib.largestModule`.
    nonisolated static func unpack(_ source: URL, to destination: URL) throws {
        do {
            try LampZlib.decompress(fileAt: source, to: destination, maximumBytes: LampZlib.largestModule)
        } catch LampZlib.DecompressionError.tooLarge {
            throw LampLibraryError.moduleTooLarge
        } catch LampZlib.DecompressionError.invalidData {
            throw LampLibraryError.decompressionFailed
        }
    }

    /// Puts the file at `source` at `destination` with rename(2), replacing
    /// whatever is there in one step.
    nonisolated static func replace(_ destination: URL, withFileAt source: URL) throws {
        let failure = source.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to -> Int32 in
                guard let from, let to else { return EINVAL }
                return systemRename(from, to)
            }
        }
        guard failure == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure), userInfo: [NSFilePathErrorKey: destination.path])
        }
    }

    /// Installed and editable modules can be exported as Lamp archives.
    /// Document-oriented modules also have a readable Markdown form.
    public func supportedExportFormats(moduleID: String) throws -> [LampModuleExportFormat] {
        if try editableModule(id: moduleID) != nil { return [.lamp, .markdown] }
        let module = try installedModuleForExport(moduleID: moduleID)
        var formats: [LampModuleExportFormat] = [.lamp]
        if Self.supportsMarkdownExport(for: module.kind) {
            formats.append(.markdown)
        }
        return formats
    }

    public nonisolated static func supportsMarkdownExport(for kind: LampModuleKind) -> Bool {
        switch kind {
        case .book, .devotional, .notes:
            true
        case .translation, .dictionary, .commentary, .plan, .highlights, .quiz:
            false
        }
    }

    public nonisolated static func supportedExportFormats(
        for personalModule: LampPersonalModule
    ) -> [LampModuleExportFormat] {
        switch personalModule {
        case .writing, .notes:
            [.lamp, .markdown]
        case .highlights:
            [.lamp]
        }
    }

    /// What `exportModuleCarryingMedia` would carry for `moduleID`, writing
    /// nothing: for an export to say how many pictures, and how large,
    /// before it is asked for. Read from the installed database, which is
    /// the module's portable file unpacked.
    public func mediaToCarry(moduleID: String) throws -> LampModuleMediaExport {
        let module = try installedModuleForExport(moduleID: moduleID)
        // What the export would fail on first, it fails on here. Found by
        // Codex.
        _ = try portableFile(of: module)
        let databaseURL = databasesURL
            .appendingPathComponent(storageKey(for: module.id))
            .appendingPathExtension("sqlite")
        return try LampModuleMedia.countCarried(
            databaseAt: databaseURL, moduleID: module.id, kind: module.kind,
            folders: try mediaFolders(for: module), fileManager: fileManager
        )
    }

    /// Exports `moduleID`, of a kind that places media, as a `.lamp` carrying the
    /// pictures and recordings it names that are here, for another library
    /// or a phone to import with them (`installReporting`). Those not here
    /// and a book's web addresses are left out and counted. A new method
    /// rather than an export format: the formats are offered for every
    /// kind.
    ///
    /// Only the module's file and folders are asked of the library; the
    /// unpacking, filling and packing run off it, so reads go on meanwhile.
    /// An install replacing the module meanwhile is read as it was when
    /// opened. Found by Codex.
    public nonisolated func exportModuleCarryingMedia(
        moduleID: String, to destinationURL: URL
    ) async throws -> LampModuleMediaExport {
        let (module, sourceURL, folders) = try await mediaExportSource(
            moduleID: moduleID, destinationURL: destinationURL
        )
        let scope = LampSecurityScope(destinationURL)
        defer { scope.end() }
        // The file is opened after the library let go: an install of
        // another kind under the ID meanwhile would be read with this one's
        // folders, so it must be the module the folders are for. Found by
        // Codex.
        return try LampModuleMedia.writeCarryingMedia(moduleAt: sourceURL, to: destinationURL) { id, kind in
            guard id == module.id, kind == module.kind else {
                throw LampLibraryError.invalidPersonalContent(
                    "\(module.name) changed while it was being exported. Try the export again."
                )
            }
            return folders
        }
    }

    /// The portable file and media folders an export with media reads.
    /// Refuses a destination inside the library, or inside its `Modules`
    /// or `Databases` wherever a link puts them, where an export with its
    /// table would take the place of a stored module, which never holds one
    /// (decisions/0149). Found by Codex.
    private func mediaExportSource(
        moduleID: String, destinationURL: URL
    ) throws -> (LampInstalledModule, URL, LampBookMediaFiles.Folders) {
        let module = try installedModuleForExport(moduleID: moduleID)
        let destination = destinationURL.deletingLastPathComponent()
            .resolvingSymlinksInPath().standardizedFileURL
        for folder in [rootURL, modulesURL, databasesURL] {
            let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
            guard destination.path != resolved.path, LampPath.relativePath(of: destination, under: resolved) == nil else {
                throw LampLibraryError.invalidPersonalContent(
                    "Choose a place outside Lamp's library for the exported module."
                )
            }
        }
        return (module, try portableFile(of: module), try mediaFolders(for: module))
    }

    /// The module's stored `.lamp`, which an export with media is read
    /// from.
    private func portableFile(of module: LampInstalledModule) throws -> URL {
        let sourceURL = modulesURL
            .appendingPathComponent(storageKey(for: module.id))
            .appendingPathExtension("lamp")
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw LampLibraryError.invalidPersonalContent(
                "The portable copy of \(module.name) is unavailable. Reinstall the module and try again."
            )
        }
        return sourceURL
    }

    /// The folders a module's pictures are read from here, told apart from
    /// every other module of its kind installed: a book whose ID is
    /// another's in another case has none, as for an import, since on a
    /// volume that ignores case the two share one. Found by Codex.
    private func mediaFolders(for module: LampInstalledModule) throws -> LampBookMediaFiles.Folders {
        let kind = LampModuleMedia.folderKind(module.kind)
        let others = try installedDatabases().map(\.module).filter { $0.kind == module.kind }.map(\.id)
        return LampBookMediaFiles.libraryFolders(
            libraryRootURL: rootURL, moduleID: module.id, kind: kind, otherModulesOfKind: others
        )
    }

    /// `exportModule` for a person asking for the file: every writing goes in
    /// with its words as written. Returns those with a picture the file's
    /// reader won't find.
    @discardableResult
    public func exportModuleAsWritten(
        moduleID: String, format: LampModuleExportFormat, to destinationURL: URL
    ) throws -> [LampWritingPictureFault] {
        guard format == .lamp, try editableModule(id: moduleID)?.kind == .devotional else {
            try exportModule(moduleID: moduleID, format: format, to: destinationURL)
            return []
        }
        let scope = LampSecurityScope(destinationURL)
        defer { scope.end() }
        let (module, items) = try editableContents(id: moduleID)
        let (bytes, faults) = try Self.exportedArchive(module, items: items, root: rootURL)
        try bytes.write(to: destinationURL, options: .atomic)
        return faults
    }

    /// What a file of this one writing would be missing, by the check the
    /// module's export makes. Nil where its pictures are all where they
    /// point, and where this module has no writing with exactly this ID.
    public func pictureFault(ofWriting id: String, inModule moduleID: String) throws -> LampWritingPictureFault? {
        try storedWriting(moduleID: moduleID, id: id).flatMap {
            try LampPersonalWritingFile.exportedRow(for: $0, moduleID: moduleID, mediaRootURL: rootURL).fault
        }
    }

    private static func exportedArchive(
        _ module: LampEditableModule, items: EditableItems, root: URL, forBackup: Bool = false
    ) throws -> (Data, [LampWritingPictureFault]) {
        guard case .writings(let writings) = items else {
            return (try editableArchive(module, items: items, root: root, forBackup: forBackup), [])
        }
        let entries = try writings.map {
            try LampPersonalWritingFile.exportedRow(for: $0, moduleID: module.id, mediaRootURL: root)
        }
        let bytes = try LampPersonalFile.archive(
            module, entrySchema: LampPersonalWritingFile.schema, forBackup: forBackup
        ) { db in
            for entry in entries { try LampPersonalWritingFile.write(entry.row, into: db) }
        }
        return (bytes, entries.compactMap(\.fault))
    }

    /// An installed module keeps its original archive. An editable one
    /// exports the record and rows together under the current name. A
    /// writing whose picture isn't here refuses the module.
    public func exportModule(
        moduleID: String,
        format: LampModuleExportFormat,
        to destinationURL: URL
    ) throws {
        let scope = LampSecurityScope(destinationURL)
        defer { scope.end() }
        if try editableModule(id: moduleID) != nil {
            let (module, items) = try editableContents(id: moduleID)
            switch format {
            case .lamp:
                try Self.editableArchive(module, items: items, root: rootURL).write(to: destinationURL, options: .atomic)
            case .markdown:
                let markdown = switch items {
                case .notes(let notes, _): notesMarkdown(title: module.name, notes: notes)
                case .writings(let writings): devotionalMarkdown(title: module.name, entries: writings)
                }
                try (markdown.trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
                    .write(to: destinationURL, atomically: true, encoding: .utf8)
            }
            return
        }

        let module = try installedModuleForExport(moduleID: moduleID)
        switch format {
        case .lamp:
            let sourceURL = modulesURL
                .appendingPathComponent(storageKey(for: module.id))
                .appendingPathExtension("lamp")
            guard fileManager.fileExists(atPath: sourceURL.path) else {
                throw LampLibraryError.invalidPersonalContent(
                    "The portable copy of \(module.name) is unavailable. Reinstall the module and try again."
                )
            }
            try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
                .write(to: destinationURL, options: [.atomic])

        case .markdown:
            guard Self.supportsMarkdownExport(for: module.kind) else {
                throw LampLibraryError.invalidPersonalContent(
                    "\(module.name) cannot be represented as Markdown. Export it as a Lamp module instead."
                )
            }
            try markdownExport(for: module)
                .write(to: destinationURL, atomically: true, encoding: .utf8)
        }
    }

    /// Exports one of the default editable collections as a portable module.
    /// Unlike installed-module exports, this archive is assembled from the
    /// current contents of the user's library at export time.
    @discardableResult
    public func exportPersonalModule(
        _ personalModule: LampPersonalModule,
        format: LampModuleExportFormat,
        to destinationURL: URL
    ) throws -> [LampWritingPictureFault] {
        guard Self.supportedExportFormats(for: personalModule).contains(format) else {
            throw LampLibraryError.invalidPersonalContent(
                "\(personalModule.name) cannot be represented as Markdown. Export it as a Lamp module instead."
            )
        }
        let scope = LampSecurityScope(destinationURL)
        defer { scope.end() }

        switch format {
        case .lamp:
            try personalModuleArchive(for: personalModule)
                .write(to: destinationURL, options: [.atomic])
            return personalModule == .writing ? try personalDevotionals().compactMap { writing in
                try LampPersonalWritingFile.exportedRow(for: writing, moduleID: writing.moduleID, mediaRootURL: rootURL).fault
            } : []
        case .markdown:
            let markdown: String
            switch personalModule {
            case .writing:
                markdown = devotionalMarkdown(
                    title: personalModule.name,
                    entries: try personalDevotionals()
                )
            case .notes:
                markdown = notesMarkdown(
                    title: personalModule.name,
                    notes: try allPersonalNotes()
                )
            case .highlights:
                throw LampLibraryError.invalidPersonalContent(
                    "My Highlights cannot be represented as Markdown."
                )
            }
            try (markdown.trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
                .write(to: destinationURL, atomically: true, encoding: .utf8)
            return []
        }
    }

    private nonisolated func installedDatabasePath(forKey key: String) -> URL {
        databasesURL.appendingPathComponent(key + ".sqlite", isDirectory: false)
    }

    private func installedFileURLs(for moduleID: String) -> (database: URL, archive: URL) {
        let key = storageKey(for: moduleID)
        return (
            installedDatabasePath(forKey: key),
            modulesURL.appendingPathComponent(key).appendingPathExtension("lamp")
        )
    }

    /// The catalog skips unreadable databases and archive-only installs.
    /// Only a missing file lets us rule out a claim on the pictures.
    private func hasInstalledFile(for moduleID: String) throws -> Bool {
        let files = installedFileURLs(for: moduleID)
        for file in [files.database, files.archive] {
            do {
                _ = try fileManager.attributesOfItem(atPath: file.path)
                return true
            } catch CocoaError.fileReadNoSuchFile {
                continue
            }
        }
        return false
    }

    /// A storage key alone cannot tell us which spelling of an ID owns
    /// a folder. If the catalog missed an install, keep the pictures.
    private func remainingPictureOwners() throws -> [String]? {
        let local = try installedDatabases()
        let known = Set(local.map { $0.moduleFileURL.deletingPathExtension().lastPathComponent })
        for (directory, suffix) in [(databasesURL, ".sqlite"), (modulesURL, ".lamp")] {
            for name in try fileManager.contentsOfDirectory(atPath: directory.path) where name.hasSuffix(suffix) {
                let key = name.dropLast(suffix.count)
                guard Self.isStorageKey(key) else { continue }
                if !known.contains(String(key)) { return nil }
            }
        }
        return try local.map(\.module.id) + bundledModules().map(\.id)
    }

    static func isStorageKey(_ name: Substring) -> Bool {
        name.utf8.count == 64 && name.allSatisfy(\.isHexDigit)
    }

    /// The file names of installed archives with no database to read them
    /// from. An install puts the database in before the archive, and nothing
    /// takes a database out alone, so this is a removal that stopped halfway
    /// or a database lost since. A file under any other name isn't an install.
    private func archivesWithoutDatabases() throws -> [String] {
        // The archives come first, so an install that another process
        // finishes between the two listings doesn't look like a broken one.
        let archives = try fileManager.contentsOfDirectory(atPath: modulesURL.path)
        let databases = Set(try fileManager.contentsOfDirectory(
            at: databasesURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ).map(\.lastPathComponent))
        return archives.filter { name in
            guard name.hasSuffix(".lamp") else { return false }
            let key = name.dropLast(".lamp".count)
            return Self.isStorageKey(key) && !databases.contains(key + ".sqlite")
        }
    }

    /// A removal during a download must not leave a new folder behind.
    /// Reuse the catalog's inspection while the same database is in place.
    func withInstalledPictureOwner(
        id: String, kind: LampModuleKind, place: @Sendable () throws -> Void
    ) throws {
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        if let database = installedDatabaseURL(moduleID: id),
           let cached = installedMetadata[database.path],
           cached.module.kind == kind, LampExactID.same(cached.module.id, id),
           cached.revision == (try? LampDatabaseFileRevision(url: database)) {
            try place()
            return
        }
        guard try installedModules().contains(where: { $0.kind == kind && LampExactID.same($0.id, id) })
        else { throw LampSyncBundlePass.ChangedDuringPass() }
        try place()
    }

    @TaskLocal static var logPictureCleanup: @Sendable (String) -> Void = { NSLog("%@", $0) }

    /// Removes an installed module at the reader's request. For a book,
    /// commentary or dictionary, also deletes its own picture folder
    /// when no other installed module shares it. For an identifiable
    /// plan with no bundled plan of the same ID, stops following it, unticks
    /// its readings and records both changes in the plan-progress ledger.
    /// Does not queue a sync removal or write to the personal deletion ledger.
    public func remove(moduleID: String) throws {
        // An install must not claim the folder between checking its owners and removing it.
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        try removeInstalledFiles(moduleID: moduleID, reason: .reader)
    }

    /// As `remove(moduleID:)`, having first queued the removal for sync:
    /// afterwards there is nothing left to say the module was ever here, and
    /// sync would fetch it back. One whose removal can't be queued stays.
    ///
    /// If the module can't be removed either, the queue goes back to what it
    /// held. Left there, the next pass would delete from every other device
    /// a module this one still has.
    public func removeQueuingForSync(_ module: LampInstalledModule, at date: Date = Date()) throws {
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        // Made editable since it was listed, it has the same path on the
        // server, and only `deleteEditableModule` may give that up.
        // Only notes and writings are ever made editable.
        guard try ![.notes, .devotional].contains(module.kind) || !editableModuleIDs().contains(where: { LampExactID.same($0, module.id) }) else {
            throw LampLibraryError.moduleNotFound(module.id)
        }
        let withdraw = try LampSyncRemovedModules.recordForRemoval(
            of: module, inLibraryAt: rootURL, at: date, fileManager: fileManager
        )
        Self.whileRemovalIsQueued?()
        var hasGone = false
        do {
            try removeInstalledFiles(moduleID: module.id, reason: .reader) { hasGone = true }
        } catch {
            // The database goes first, so nothing has gone unless it has, now
            // or before. One that can't be asked about hasn't.
            if !hasGone, !Self.saysNoSuchFile(installedFileURLs(for: module.id).database, fileManager) {
                do { try withdraw() } catch {
                    NSLog("Lamp couldn't take back the removal of a module that is still installed: %@", String(describing: error))
                }
            }
            throw error
        }
    }

    private static func saysNoSuchFile(_ url: URL, _ fileManager: FileManager) -> Bool {
        do {
            _ = try fileManager.attributesOfItem(atPath: url.path)
            return false
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return true
        } catch {
            return false
        }
    }

    /// The removals waiting to sync, none of them for a module whose removal
    /// is still under way and may yet be taken back: `all` of them, and those
    /// the server at `source` is to hear of (`LampSyncRemovedModules.judge`).
    /// `files` are the pass's records from before it sent or fetched anything.
    func settledRemovals(
        by files: LampSyncFileRecords, at source: String, account: String?,
        kept: (String) -> Bool, fileManager: FileManager
    ) throws -> (all: [String: Int64], here: [String: Int64]) {
        Self.beforeSettledRemovals?()
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let here = LampSyncRemovedModules.Here(
            source, account: account, accounts: try syncServersMet().accounts(at: source)
        )
        return try LampSyncRemovedModules.updateNamingNone(
            inLibraryAt: rootURL, fileManager: fileManager, isTheirPass: true
        ) { queue in
            (queue.removedAt, queue.judge(by: files, at: here, kept: kept))
        }
    }

    /// The removals the server at `source` is still to hear of, as `account`
    /// there, and when each was made. One that no pass has asked the file
    /// records about yet may be for any server, so it is among them, and so is
    /// any for that address where the caller has no account to give. Those
    /// that can only act at another server, or at none, aren't.
    public func removalsWaiting(
        at source: String, account: String? = nil, fileManager: FileManager = .default
    ) throws -> [String: Int64] {
        let queue = try LampSyncRemovedModules.read(fromLibraryAt: rootURL, fileManager: fileManager)
        return queue.waiting(at: .init(source, account: account, accounts: try syncServersMet().accounts(at: source)))
    }

    @TaskLocal static var whileRemovalIsQueued: (@Sendable () -> Void)?
    @TaskLocal static var beforeSettledRemovals: (@Sendable () -> Void)?

    // The gather already hashed this archive. Do not stamp a pick that
    // landed since, and give the deletion check the identity after stamping.
    func clearInstalledArrivalDate(
        at archive: URL, ifUnchangedSince observed: LampFileIdentity
    ) throws -> LampFileIdentity? {
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        guard try LampFileIdentity(regularFileAt: archive) == observed else { return nil }
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: archive.path)
        return try LampFileIdentity(regularFileAt: archive)
    }

    func removeInstalledModuleDeletedElsewhere(
        id: String, ifUnchangedSince observed: LampFileIdentity, pictureRecords: LampSyncFileRecords.Source
    ) throws -> Bool {
        try removeInstalledFiles(moduleID: id, ifUnchangedSince: observed, reason: .sync(pictureRecords))
    }

    /// Discards a staged or duplicate copy the reader didn't choose to remove.
    /// Leaves plan selection, completed readings, sync ledgers and the removal
    /// queue untouched. Returns false if the archive changed or disappeared.
    public func discardInstalledCopy(moduleID: String, ifUnchangedSince observed: LampFileIdentity) throws -> Bool {
        try removeInstalledFiles(moduleID: moduleID, ifUnchangedSince: observed, reason: .discard)
    }

    private enum Removal {
        case reader, sync(LampSyncFileRecords.Source), discard

        var recordingChoice: Bool {
            if case .discard = self { return false }
            return true
        }
    }

    // A fresh choice can have the same bytes and a later date. Recheck
    // the gathered archive under the installer's lock.
    private func removeInstalledFiles(
        moduleID: String, ifUnchangedSince observed: LampFileIdentity, reason: Removal
    ) throws -> Bool {
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let archive = installedFileURLs(for: moduleID).archive
        guard (try? LampFileIdentity(regularFileAt: archive)) == observed else { return false }
        try removeInstalledFiles(moduleID: moduleID, reason: reason)
        return true
    }

    private func removeInstalledFiles(
        moduleID: String, reason: Removal, databaseGone: () -> Void = {}
    ) throws {
        defer { forgetOpenDatabases() }
        let (databaseURL, moduleURL) = installedFileURLs(for: moduleID)

        guard fileManager.fileExists(atPath: databaseURL.path)
                || fileManager.fileExists(atPath: moduleURL.path) else {
            throw LampLibraryError.moduleNotFound(moduleID)
        }
        // Read before the files go: a notes or writing module can share its
        // ID with a plan (they're installed files too), and removing one is
        // no reason to untick the plan's readings on every device. An
        // unreadable module leaves the progress alone: stray rows are
        // harmless, a recorded deselection travels.
        let removed = reason.recordingChoice && fileManager.fileExists(atPath: databaseURL.path)
            ? (try? Self.inspectDatabase(
                at: databaseURL, fallbackID: nil, compressedByteCount: 0, verifyIntegrity: false
            ))
            : nil
        if fileManager.fileExists(atPath: databaseURL.path) {
            try fileManager.removeItem(at: databaseURL)
            databaseGone()
        }
        if fileManager.fileExists(atPath: moduleURL.path) {
            try fileManager.removeItem(at: moduleURL)
        }
        try? fileManager.removeItem(at: derivedWordListsURL(for: databaseURL))
        guard reason.recordingChoice else { return }

        // Count owners after removal so the removed install cannot count itself.
        if let removed, LampExactID.same(removed.id, moduleID),
           let kind = LampBookMediaFiles.Kind.allCases.first(where: { $0.moduleKind == removed.kind }) {
            let folders = LampBookMediaFiles.libraryFolders(
                libraryRootURL: rootURL, moduleID: moduleID, kind: kind, otherModulesOfKind: []
            )
            do {
                guard let owners = try remainingPictureOwners() else {
                    Self.logPictureCleanup("Kept pictures for \(moduleID) because their owners could not be determined.")
                    return
                }
                let source: LampSyncFileRecords.Source?
                switch reason {
                case .sync(let records): source = records
                case .reader: source = nil
                case .discard: return
                }
                try LampBookMediaFiles.removePictures(
                    in: folders, remainingModuleIDs: owners, fileManager: fileManager,
                    agreedAt: source, log: Self.logPictureCleanup
                )
            } catch {
                // The archive and database are gone, so the caller must still refresh its catalog.
                Self.logPictureCleanup("Could not finish picture cleanup for \(moduleID). \(error.localizedDescription)")
            }
            return
        }

        // An installed plan can shadow a bundled one of the same ID, and
        // removing it uncovers the bundled plan rather than taking the plan
        // away: it is still there to be read tomorrow, so following it and
        // the days already ticked still mean something. A tick's ID names a
        // day of whichever plan answers to that ID, so it goes on meaning the
        // same day. Rare — someone has to install a plan file under a bundled
        // plan's ID — but wiping their progress would be a deletion nobody
        // asked for, and one that travels to their other devices.
        if try bundledModules().contains(where: { $0.kind == .plan && $0.id == moduleID }) {
            return
        }
        guard removed?.kind == .plan else { return }

        let userQueue = try openUserDatabase()
        try userQueue.write { db in
            let completed = try String.fetchAll(
                db,
                sql: "SELECT id FROM completed_readings WHERE plan_id = ?",
                arguments: [moduleID]
            )
            try db.execute(sql: "DELETE FROM selected_plans WHERE plan_id = ?", arguments: [moduleID])
            let wasFollowed = db.changesCount > 0
            try db.execute(sql: "DELETE FROM completed_readings WHERE plan_id = ?", arguments: [moduleID])
            // Removed on another device, whose record of it a pass takes in
            // first. Dating it again here would be news to every device, and
            // could outrank following the plan again since.
            if case .sync = reason, !wasFollowed, completed.isEmpty { return }
            // The same reason unticking one reading records the time it
            // happened: a row deleted with nothing said about when says
            // nothing at all, so another device's older tick wins and brings
            // it back. Removing a plan unticks every one of its readings and
            // stops following it, and both have to be recorded here, in the
            // transaction that does them, or the plan goes and its progress
            // comes back.
            try Self.updatePlanProgressLedger(db) { ledger in
                let now = Self.nowMilliseconds()
                ledger.recordDeselection(moduleID, at: now)
                for id in completed { ledger.recordUncompletion(id, at: now) }
            }
        }
    }

    /// The verse numbering a translation follows, with any departures from it
    /// the translation declares; the English scheme where it declares none,
    /// which is what every translation was read as before it could say.
    ///
    /// An imported translation names its scheme in `translation_meta`, and a
    /// bundled one in the bundle's `translations` table, which may also list
    /// its departures as a JSON array of mapping lines in
    /// `versification_mappings`.
    public func versification(moduleID requested: String) throws -> LampVersification {
        let moduleID = heldTranslationID(requested)
        let (queue, key) = try openDatabaseKeyed(moduleID: moduleID)
        if let known = versifications[key] { return known }
        let versification = try queue.read { db in
            try LampVersification.declared(in: db, translationID: moduleID)
        }
        versifications[key] = versification
        return versification
    }

    /// The psalm titles a translation keeps as verses: the refs of its
    /// verse-0 rows, as `LampVersification.readerOpens` and `readerVerse`
    /// ask through `holds`. A title the translation keeps no row for is a
    /// heading over verse 1, and a ref that isn't here is one of those.
    ///
    /// Read once, as `versification(moduleID:)` is, and forgotten with it
    /// when the file changes.
    public func titleVerses(moduleID requested: String) throws -> Set<Int> {
        let moduleID = heldTranslationID(requested)
        let (queue, key) = try openDatabaseKeyed(moduleID: moduleID)
        if let known = titleVerseSets[key] { return known }
        let titles = try queue.read { db in
            let tables = try tableNames(in: db)
            // By `ref`, which an index covers in both layouts: on `verse`
            // alone the read would visit every row of the translation. And
            // `verse` too, as a row's ref can read as a title its verse
            // isn't: Psalm 2:1000 is stored as 19003000 (Codex).
            let refs: [Int]
            if tables.contains("translation_meta") && tables.contains("verses") {
                refs = try Int.fetchAll(db, sql: "SELECT ref FROM verses WHERE ref % 1000 = 0 AND verse = 0")
            } else if tables.contains("translation_verses") {
                // A bundle holds every kind in one file: an ID its list of
                // translations lacks is a dictionary or a commentary, refused
                // as one in a file of its own is, not a translation without
                // titles. Found by Codex.
                if tables.contains("translations"),
                   try Bool.fetchOne(db, sql: "SELECT 1 FROM translations WHERE id = ?", arguments: [moduleID]) == nil {
                    throw LampLibraryError.notATranslation(moduleID)
                }
                refs = try Int.fetchAll(db, sql: """
                    SELECT ref FROM translation_verses WHERE translation_id = ? AND ref % 1000 = 0 AND verse = 0
                    """, arguments: [moduleID])
            } else {
                throw LampLibraryError.notATranslation(moduleID)
            }
            return Set(refs)
        }
        titleVerseSets[key] = titles
        return titles
    }

    /// The sources a translation declares for its tagging
    /// (`LampTranslationSource`); empty where it declares none, which is to
    /// say its source printed what it carries.
    public func translationSources(moduleID requested: String) throws -> [LampTranslationSource] {
        let moduleID = heldTranslationID(requested)
        return try openDatabase(moduleID: moduleID).read { db in
            try LampTranslationSource.declared(in: db, translationID: moduleID)
        }
    }

    /// Everything the library holds about one module (`LampModuleRecord`):
    /// for an info window that tells apart two modules listed under one
    /// name. An installed module is read from its own database, and one
    /// shipped inside the app from the bundle's; installed wins, as in
    /// `installedModules`. Nil for a module the library doesn't hold.
    ///
    /// Read on request, not with the list: it hashes the module's file, and
    /// does so off the library, so a large file keeps no read waiting.
    ///
    /// A module installed again while its file is hashed is read again, so
    /// the hash is never one revision's and the rest another's.
    public nonisolated func moduleRecord(kind: LampModuleKind, id: String) async throws -> LampModuleRecord? {
        func stamp(_ url: URL) -> (Int?, Date?) {
            // A URL keeps the values it was first asked for, so a fresh one.
            let values = try? URL(fileURLWithPath: url.path)
                .resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (values?.fileSize, values?.contentModificationDate)
        }
        var record: LampModuleRecord?
        for _ in 0..<3 {
            record = try await unhashedModuleRecord(kind: kind, id: id)
            guard let read = record, case .installed(let moduleFile?, let database) = read.storage else { return record }
            let sha256 = try? LampSyncContentRevision.digest(forFileAt: moduleFile.url)
            guard stamp(moduleFile.url) == (moduleFile.byteCount, moduleFile.modifiedAt) else { continue }
            let hashed = LampModuleRecord.File(
                url: moduleFile.url, byteCount: moduleFile.byteCount, modifiedAt: moduleFile.modifiedAt, sha256: sha256
            )
            return LampModuleRecord(
                module: read.module, storage: .installed(moduleFile: hashed, database: database), tables: read.tables
            )
        }
        // Replaced on every try: the record as last read, without a hash
        // that might not be its own.
        return record
    }

    private func unhashedModuleRecord(kind: LampModuleKind, id: String) throws -> LampModuleRecord? {
        func file(_ url: URL, hashed: Bool) -> LampModuleRecord.File? {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            else { return nil }
            return .init(url: url, byteCount: values.fileSize, modifiedAt: values.contentModificationDate, sha256: nil)
        }
        if let installed = try installedDatabases().first(where: { $0.module.kind == kind && $0.module.id == id }) {
            let databaseURL = databasesURL.appendingPathComponent(storageKey(for: id)).appendingPathExtension("sqlite")
            guard let database = file(databaseURL, hashed: false) else { return nil }
            let tables = try openReadOnlyDatabase(at: databaseURL).read { db in
                try LampModuleRecord.tables(moduleDatabase: db)
            }
            return LampModuleRecord(
                module: installed.module,
                storage: .installed(
                    moduleFile: installed.hasModuleFile ? file(installed.moduleFileURL, hashed: true) : nil,
                    database: database
                ),
                tables: tables
            )
        }
        guard let module = try bundledModules().first(where: { $0.kind == kind && $0.id == id }),
              let databaseURL = try preparedBundledDatabaseURL(),
              let database = file(databaseURL, hashed: false) else { return nil }
        let tables = try openReadOnlyDatabase(at: databaseURL).read { db in
            try LampModuleRecord.tables(sharedLayoutIn: db, kind: kind, id: id)
        }
        return LampModuleRecord(module: module, storage: .bundled(database: database), tables: tables)
    }

    /// The genres books are grouped by, from the bundle, in catalog order;
    /// empty for a bundle built before books had genres.
    public func bookGenres() throws -> [LampBookGenre] {
        guard let databaseURL = try preparedBundledDatabaseURL() else { return [] }
        return try openReadOnlyDatabase(at: databaseURL).read { db in
            try LampBookGenre.catalog(in: db)
        }
    }

    public func translationBooks(moduleID requested: String) throws -> [LampTranslationBook] {
        let moduleID = heldTranslationID(requested)
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            if tables.contains("books") && tables.contains("translation_meta") {
                return try Row.fetchAll(db, sql: """
                    SELECT id, book_id, name, testament, chapter_count
                    FROM books
                    ORDER BY id
                    """).map(makeBook)
            }
            if tables.contains("translation_books") {
                return try Row.fetchAll(db, sql: """
                    SELECT book_number AS id, book_id, name, testament, chapter_count
                    FROM translation_books
                    WHERE translation_id = ?
                    ORDER BY book_number
                    """, arguments: [moduleID]).map(makeBook)
            }
            throw LampLibraryError.notATranslation(moduleID)
        }
    }

    public func chapter(
        moduleID requested: String,
        bookNumber: Int,
        chapterNumber: Int
    ) throws -> LampChapter {
        let moduleID = heldTranslationID(requested)
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            let compact = tables.contains("translation_meta") && tables.contains("verses")
            let book: LampTranslationBook
            let verses: [LampVerse]
            let headings: [LampHeading]

            if compact {
                guard let row = try Row.fetchOne(db, sql: """
                    SELECT id, book_id, name, testament, chapter_count
                    FROM books WHERE id = ?
                    """, arguments: [bookNumber]) else {
                    throw LampLibraryError.moduleNotFound(moduleID)
                }
                book = makeBook(row)
                let verseColumns = try columnNames(in: db, table: "verses")
                let annotations = verseColumns.contains("annotations_json")
                    ? "annotations_json" : "NULL AS annotations_json"
                let footnotes = verseColumns.contains("footnotes_json")
                    ? "footnotes_json" : "NULL AS footnotes_json"
                let footnoteReferences = verseColumns.contains("footnote_refs_json")
                    ? "footnote_refs_json" : "NULL AS footnote_refs_json"
                let poetry = verseColumns.contains("poetry_json")
                    ? "poetry_json" : "NULL AS poetry_json"
                // A verse's cross-references from the translation track's
                // step 4; a translation written before it has none.
                let crossReferences = verseColumns.contains("cross_references_json")
                    ? "cross_references_json" : "NULL AS cross_references_json"
                verses = try Row.fetchAll(db, sql: """
                    SELECT ref AS id, verse AS number, text, paragraph,
                           \(annotations), \(footnotes), \(footnoteReferences), \(poetry),
                           \(crossReferences)
                    FROM verses
                    WHERE book = ? AND chapter = ?
                    ORDER BY verse
                    """, arguments: [bookNumber, chapterNumber]).map(makeVerse)
                if tables.contains("headings") {
                    // A heading's kind from the translation track's step 4;
                    // a translation written before it has none.
                    let kind = try columnNames(in: db, table: "headings").contains("kind")
                        ? "kind" : "NULL AS kind"
                    headings = try Row.fetchAll(db, sql: """
                        SELECT id, before_verse, level, text, \(kind)
                        FROM headings
                        WHERE book = ? AND chapter = ?
                        ORDER BY before_verse, level, id
                        """, arguments: [bookNumber, chapterNumber]).map(makeHeading)
                } else {
                    headings = []
                }
            } else if tables.contains("translation_verses") {
                guard let row = try Row.fetchOne(db, sql: """
                    SELECT book_number AS id, book_id, name, testament, chapter_count
                    FROM translation_books
                    WHERE translation_id = ? AND book_number = ?
                    """, arguments: [moduleID, bookNumber]) else {
                    throw LampLibraryError.moduleNotFound(moduleID)
                }
                book = makeBook(row)
                let verseColumns = try columnNames(in: db, table: "translation_verses")
                let annotations = verseColumns.contains("annotations_json")
                    ? "annotations_json" : "NULL AS annotations_json"
                let footnotes = verseColumns.contains("footnotes_json")
                    ? "footnotes_json" : "NULL AS footnotes_json"
                let footnoteReferences = verseColumns.contains("footnote_refs_json")
                    ? "footnote_refs_json" : "NULL AS footnote_refs_json"
                let poetry = verseColumns.contains("poetry_json")
                    ? "poetry_json" : "NULL AS poetry_json"
                // Added by the phone's v47 migration.
                let crossReferences = verseColumns.contains("cross_references_json")
                    ? "cross_references_json" : "NULL AS cross_references_json"
                verses = try Row.fetchAll(db, sql: """
                    SELECT ref AS id, verse AS number, text, paragraph,
                           \(annotations), \(footnotes), \(footnoteReferences), \(poetry),
                           \(crossReferences)
                    FROM translation_verses
                    WHERE translation_id = ? AND book = ? AND chapter = ?
                    ORDER BY verse
                    """, arguments: [moduleID, bookNumber, chapterNumber]).map(makeVerse)
                if tables.contains("translation_headings") {
                    let kind = try columnNames(in: db, table: "translation_headings").contains("kind")
                        ? "kind" : "NULL AS kind"
                    headings = try Row.fetchAll(db, sql: """
                        SELECT id, before_verse, level, text, \(kind)
                        FROM translation_headings
                        WHERE translation_id = ? AND book = ? AND chapter = ?
                        ORDER BY before_verse, level, id
                        """, arguments: [moduleID, bookNumber, chapterNumber]).map(makeHeading)
                } else {
                    headings = []
                }
            } else {
                throw LampLibraryError.notATranslation(moduleID)
            }

            guard !verses.isEmpty else {
                throw LampLibraryError.emptyChapter(book: bookNumber, chapter: chapterNumber)
            }
            return LampChapter(
                translationID: requested,
                book: book,
                number: chapterNumber,
                verses: verses,
                headings: headings
            )
        }
    }

    public func verseStudyData(
        moduleID requested: String,
        reference: Int
    ) throws -> LampVerseStudyData? {
        let moduleID = heldTranslationID(requested)
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            let table: String
            let condition: String
            let arguments: StatementArguments

            if tables.contains("translation_meta") && tables.contains("verses") {
                table = "verses"
                condition = "ref = ?"
                arguments = [reference]
            } else if tables.contains("translation_verses") {
                table = "translation_verses"
                condition = "translation_id = ? AND ref = ?"
                arguments = [moduleID, reference]
            } else {
                throw LampLibraryError.notATranslation(moduleID)
            }

            let columns = try columnNames(in: db, table: table)
            let projection: (String) -> String = { column in
                columns.contains(column) ? column : "NULL AS \(column)"
            }
            guard let row = try Row.fetchOne(db, sql: """
                SELECT text,
                       \(projection("annotations_json")),
                       \(projection("footnotes_json")),
                       \(projection("footnote_refs_json")),
                       \(projection("cross_references_json"))
                FROM \(table)
                WHERE \(condition)
                LIMIT 1
                """, arguments: arguments) else {
                return nil
            }

            let annotationsJSON: String? = row["annotations_json"]
            let verseText: String = row["text"]
            let apparatus = makeVerseApparatus(row, reference: reference, translationID: requested)
            return LampVerseStudyData(
                translationID: requested,
                reference: reference,
                annotations: Self.verseAnnotations(from: annotationsJSON, verseText: verseText),
                footnotes: apparatus.footnotes,
                footnoteReferences: apparatus.footnoteReferences,
                crossReferences: apparatus.crossReferences
            )
        }
    }

    /// Each verse of a chapter that has footnotes or cross-references, with
    /// them, in verse order, in one query: what `verseStudyData` reads of
    /// each (`LampVerseStudyData.apparatus`), without a read per verse.
    /// A verse with none is left out.
    ///
    /// Each cross-reference's passages carry `requested`, the translation
    /// whose numbering they are in, for a reader to open them in it
    /// unmapped. A file lacking a column reads as having none of it, so a
    /// translation written before cross-references reads its footnotes.
    public func chapterApparatus(
        moduleID requested: String,
        bookNumber: Int,
        chapterNumber: Int
    ) throws -> [LampVerseApparatus] {
        let moduleID = heldTranslationID(requested)
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            let table: String
            var condition: String
            let arguments: StatementArguments

            if tables.contains("translation_meta") && tables.contains("verses") {
                table = "verses"
                condition = "book = ? AND chapter = ?"
                arguments = [bookNumber, chapterNumber]
            } else if tables.contains("translation_verses") {
                table = "translation_verses"
                condition = "translation_id = ? AND book = ? AND chapter = ?"
                arguments = [moduleID, bookNumber, chapterNumber]
            } else {
                throw LampLibraryError.notATranslation(moduleID)
            }

            let columns = try columnNames(in: db, table: table)
            let apparatusColumns = ["footnotes_json", "footnote_refs_json", "cross_references_json"]
            let present = apparatusColumns.filter(columns.contains)
            guard !present.isEmpty else { return [] }
            // Only the rows that hold any, which in most chapters is few.
            condition += " AND (" + present.map { "\($0) IS NOT NULL" }.joined(separator: " OR ") + ")"
            let projection = apparatusColumns
                .map { columns.contains($0) ? $0 : "NULL AS \($0)" }
                .joined(separator: ", ")
            return try Row.fetchAll(db, sql: """
                SELECT ref, text, \(projection)
                FROM \(table)
                WHERE \(condition)
                ORDER BY verse, ref
                """, arguments: arguments)
                .map { makeVerseApparatus($0, reference: $0["ref"], translationID: requested) }
                .filter { !$0.isEmpty }
        }
    }

    public func translationWordCount(
        moduleID requested: String,
        startReference: Int,
        endReference: Int
    ) throws -> Int {
        let moduleID = heldTranslationID(requested)
        let lowerBound = min(startReference, endReference)
        let upperBound = max(startReference, endReference)
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            let table: String
            let condition: String
            let arguments: StatementArguments
            if tables.contains("translation_meta") && tables.contains("verses") {
                table = "verses"
                condition = "ref BETWEEN ? AND ?"
                arguments = [lowerBound, upperBound]
            } else if tables.contains("translation_verses") {
                table = "translation_verses"
                condition = "translation_id = ? AND ref BETWEEN ? AND ?"
                arguments = [moduleID, lowerBound, upperBound]
            } else {
                throw LampLibraryError.notATranslation(moduleID)
            }
            let texts = try String.fetchAll(
                db,
                sql: "SELECT text FROM \(table) WHERE \(condition) ORDER BY ref",
                arguments: arguments
            )
            return texts.reduce(into: 0) { count, text in
                count += LampReadingTimeEstimator.wordCount(in: text)
            }
        }
    }

    public func searchTranslations(
        query: String,
        moduleIDs: Set<String>? = nil,
        bookRange: ClosedRange<Int>? = nil,
        limit: Int = 100
    ) throws -> [LampTranslationSearchResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }

        let resultLimit = min(max(limit, 1), 500)
        let parsedQuery = LampSearchQuery(query)
        guard !parsedQuery.isEmpty, !parsedQuery.plainText.isEmpty else { return [] }
        let moduleIDs = heldTranslationIDs(moduleIDs)
        let translations = try installedModules().filter {
            $0.kind == .translation && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        // Searched as the phone searches its own, by core: each database once,
        // its translations together, as the bundled ones share one.
        var databases: [(url: URL, translations: [LampInstalledModule])] = []
        for translation in translations {
            let url = try databaseURL(moduleID: translation.id)
            if let index = databases.firstIndex(where: { $0.url == url }) {
                databases[index].translations.append(translation)
            } else {
                databases.append((url, [translation]))
            }
        }
        var byTranslation: [String: [LampVerseSearchHit]] = [:]
        for database in databases {
            try Task.checkCancellation()
            let hits = try openReadOnlyDatabase(at: database.url).read { db in
                try LampModuleSearch.verses(
                    in: db, translations: database.translations.map(\.id), query: parsedQuery,
                    bookRange: bookRange, limit: resultLimit
                )
            }
            for hit in hits { byTranslation[hit.translationID, default: []].append(hit) }
        }
        if parsedQuery.hasWithinWordTerms { listWordsInBackground(of: databases.map(\.url)) }
        // In the order the library lists them, by name, whatever database
        // each is in: the room left over goes by that order, and the phone
        // gives it out by the same.
        let found = translations.map { translation in
            (byTranslation[translation.id] ?? []).map { hit in
                LampTranslationSearchResult(
                    translationID: translation.id,
                    translationName: translation.name,
                    translationAbbreviation: translation.abbreviation,
                    reference: hit.reference,
                    bookNumber: hit.book,
                    bookName: hit.bookName,
                    chapterNumber: hit.chapter,
                    verseNumber: hit.verse,
                    text: hit.text
                )
            }
        }
        return LampModuleSearch.sharedEvenly(found, limit: resultLimit)
    }

    public func searchTranslationsByStrongs(
        key: String,
        moduleIDs: Set<String>? = nil,
        bookRange: ClosedRange<Int>? = nil,
        limit: Int = 100
    ) throws -> [LampTranslationSearchResult] {
        try strongsVerses(key: key, moduleIDs: moduleIDs, bookRange: bookRange, limit: limit).map(\.result)
    }

    /// Verses whose tags hold `key`, each with its text marked where the key
    /// is tagged.
    ///
    /// A translation with a current Strong's index is answered from it. One
    /// without is searched: a key can be written padded or in either case, or
    /// listed with others under one word, as the KJV tags "God" with
    /// "G3588,G2316", so the query finds every verse that might hold it and
    /// each is confirmed by reading its tags. Either way the verses are those
    /// the reader and the analysis see.
    private func strongsVerses(
        key: String,
        moduleIDs: Set<String>?,
        bookRange: ClosedRange<Int>?,
        limit: Int
    ) throws -> [(result: LampTranslationSearchResult, marked: String)] {
        let normalized = LampStrongsKey.normalized(key)
        guard !normalized.isEmpty else { return [] }
        let resultLimit = min(max(limit, 1), 500)
        let firstBook = bookRange?.lowerBound ?? Int.min
        let lastBook = bookRange?.upperBound ?? Int.max
        let prefilter = LampStrongsSearch.sqlPrefilter(for: normalized, column: "v.annotations_json")
        let moduleIDs = heldTranslationIDs(moduleIDs)
        let modules = try installedModules().filter {
            $0.kind == .translation && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        var found: [[(result: LampTranslationSearchResult, marked: String)]] = []
        for module in modules {
            try Task.checkCancellation()
            let indexed = try indexedReferences(
                moduleID: module.id, key: normalized, bookRange: bookRange, limit: resultLimit
            )
            if indexed?.isEmpty == true {
                found.append([])
                continue
            }
            let queue = try openDatabase(moduleID: module.id)
            let matches = try queue.read { db -> [(result: LampTranslationSearchResult, marked: String)] in
                let tables = try tableNames(in: db)
                let table: String
                let books: String
                var condition: String
                var arguments: StatementArguments
                if let indexed {
                    condition = "v.ref IN (\(Array(repeating: "?", count: indexed.count).joined(separator: ", ")))"
                    arguments = StatementArguments(indexed)
                } else {
                    condition = "\(prefilter.condition) AND v.book BETWEEN ? AND ?"
                    arguments = StatementArguments(prefilter.arguments)
                    arguments += [firstBook, lastBook]
                }
                if tables.contains("verses"), tables.contains("books") {
                    table = "verses"
                    books = "JOIN books b ON b.id = v.book"
                } else if tables.contains("translation_verses"), tables.contains("translation_books") {
                    table = "translation_verses"
                    books = "JOIN translation_books b ON b.translation_id = v.translation_id AND b.book_number = v.book"
                    condition = "v.translation_id = ? AND " + condition
                    var scoped: StatementArguments = [module.id]
                    scoped += arguments
                    arguments = scoped
                } else {
                    return []
                }
                guard try columnNames(in: db, table: table).contains("annotations_json") else {
                    return []
                }
                let rows = try Row.fetchCursor(db, sql: """
                    SELECT v.ref, v.book, b.name AS book_name,
                           v.chapter, v.verse, v.text, v.annotations_json
                    FROM \(table) v
                    \(books)
                    WHERE \(condition)
                    ORDER BY v.ref
                    """, arguments: arguments)
                var matches: [(result: LampTranslationSearchResult, marked: String)] = []
                while matches.count < resultLimit, let row = try rows.next() {
                    let annotations: String? = row["annotations_json"]
                    guard indexed != nil || LampStrongsSearch.holdsKey(annotations, key: normalized) else { continue }
                    let text: String = row["text"]
                    matches.append((
                        LampTranslationSearchResult(
                            translationID: module.id,
                            translationName: module.name,
                            translationAbbreviation: module.abbreviation,
                            reference: row["ref"],
                            bookNumber: row["book"],
                            bookName: row["book_name"],
                            chapterNumber: row["chapter"],
                            verseNumber: row["verse"],
                            text: text
                        ),
                        LampStrongsSearch.markedText(text, annotationsJSON: annotations, key: normalized)
                    ))
                }
                return matches
            }
            found.append(matches)
        }
        return LampModuleSearch.sharedEvenly(found, limit: resultLimit)
    }

    private var strongsIndexURL: URL {
        rootURL.appendingPathComponent("Indexes", isDirectory: true)
            .appendingPathComponent("StrongsIndex.sqlite")
    }

    private func openStrongsIndex() throws -> DatabaseQueue {
        if let strongsIndexQueue { return strongsIndexQueue }
        try fileManager.createDirectory(
            at: strongsIndexURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let queue = try DatabaseQueue(path: strongsIndexURL.path, configuration: Self.sharedFileConfiguration)
        try queue.write(LampStrongsIndex.createTables)
        strongsIndexQueue = queue
        return queue
    }

    /// A search index derived from rows of UserData and shaped as the phone
    /// keeps the same rows, so that the shared search searches the Mac's as
    /// it searches the phone's.
    ///
    /// Derived, and kept apart in Indexes/, which sync and the library's own
    /// work leave alone: it can be deleted at any time and is built again,
    /// and so can never become what a row says. Brought up to date before
    /// each search by collection row times and module revisions, catching what sync,
    /// another window or lamp-mcp wrote. A file of another
    /// version, or one that can't be opened or read, is built again.
    private struct PersonalIndex {
        /// Its file in Indexes/.
        let file: String
        /// Its shape: a file stamped with another is made again.
        let version: Int
        let collection: LampPersonalModule
        /// Set from an erase of its kind until it has been cleared.
        let mark: ErasedText
        /// IDs and change times in one module or the default collection.
        let changeQuery: String
        /// Its rows, by `id` and stamped with the `last_modified` they were
        /// read at and when, `indexed_at`, and their full-text index, which
        /// shares their rowids, so that a row's entry is found to be
        /// replaced without a scan.
        let entries: String
        let fts: String
        let schema: String
    }

    /// My Writing and editable writings, as the phone keeps them. A writing's subtitle,
    /// author and tags are in its search text too, as the in-memory search
    /// matched them; accents fold as that search folded them.
    private static let writingIndex = PersonalIndex(
        file: "PersonalDevotionals.sqlite", version: 3, collection: .writing, mark: .writingIndex,
        changeQuery: "SELECT id, last_modified FROM personal_devotionals WHERE module_id = ?",
        entries: "devotional_entries", fts: "devotional_entries_fts", schema: """
            CREATE TABLE devotional_entries (
                id TEXT PRIMARY KEY, module_id TEXT NOT NULL, title TEXT NOT NULL,
                subtitle TEXT, author TEXT, date TEXT, tags TEXT, category TEXT,
                series_name TEXT, series_order INTEGER, key_scriptures_json TEXT,
                summary_json TEXT, content_json TEXT NOT NULL, search_text TEXT,
                last_modified INTEGER NOT NULL, indexed_at INTEGER NOT NULL DEFAULT 0);
            CREATE VIRTUAL TABLE devotional_entries_fts USING fts5(
                id UNINDEXED, title, search_text, tokenize='unicode61 remove_diacritics 2');
            """
    )

    /// My Notes and editable notes, as the phone keeps them: searched by title and by
    /// search text, which holds a note's text and footnotes.
    private static let noteIndex = PersonalIndex(
        file: "PersonalNotes.sqlite", version: 2, collection: .notes, mark: .noteIndex,
        changeQuery: """
            SELECT id, last_modified FROM personal_notes WHERE module_id = ?
              AND (module_id = 'personal-notes' OR id = module_id || ':' || verse_id)
            """,
        entries: "note_entries", fts: "note_fts", schema: """
            CREATE TABLE note_entries (
                id TEXT PRIMARY KEY, module_id TEXT NOT NULL, verse_id INTEGER NOT NULL,
                title TEXT, content TEXT NOT NULL, search_text TEXT,
                last_modified INTEGER NOT NULL, indexed_at INTEGER NOT NULL DEFAULT 0);
            CREATE VIRTUAL TABLE note_fts USING fts5(
                title, search_text, tokenize='unicode61 remove_diacritics 2');
            """
    )

    private func personalIndexURL(_ index: PersonalIndex) -> URL {
        rootURL.appendingPathComponent("Indexes", isDirectory: true).appendingPathComponent(index.file)
    }

    /// The writing index, up to date.
    private func personalDevotionalIndex() throws -> DatabaseQueue {
        // Each as JSON its readers parse back to exactly its text: a summary
        // or a text that is itself JSON, "[1]" or "{}", stays as written.
        func json(_ value: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]), as: UTF8.self)
        }
        return try personalIndex(
            Self.writingIndex,
            reading: { db, moduleID, ids in
                try Row.fetchAll(db, sql: """
                    SELECT * FROM personal_devotionals
                    WHERE module_id = ? AND id IN (\(ids.map { _ in "?" }.joined(separator: ", ")))
                    """, arguments: StatementArguments([moduleID] + ids))
                    .map { ($0["id"] as String, self.makePersonalDevotional($0)) }
            },
            inserting: { db, writing, lastModified in
                let scriptures = try json(writing.keyScriptures.map { link -> [String: Any] in
                    var value: [String: Any] = ["sv": link.startReference]
                    if let end = link.endReference { value["ev"] = end }
                    if let label = link.text { value["label"] = label }
                    return value
                })
                let searchText = [
                    writing.title, writing.subtitle, writing.author, writing.summary, writing.content,
                    writing.footnotes, writing.tags.joined(separator: " "),
                ].compactMap { $0 }.joined(separator: " ")
                try db.execute(sql: """
                    INSERT INTO devotional_entries
                    (id, module_id, title, subtitle, author, date, tags, category, series_name, series_order,
                     key_scriptures_json, summary_json, content_json, search_text, last_modified)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        writing.id, writing.moduleID, writing.title, writing.subtitle, writing.author, writing.date,
                        writing.tags.joined(separator: ","), writing.category, writing.seriesName,
                        writing.seriesOrder, scriptures, try writing.summary.map { try json([$0]) },
                        try json([writing.content]), searchText, lastModified,
                    ])
                try db.execute(sql: """
                    INSERT INTO devotional_entries_fts (rowid, id, title, search_text) VALUES (?, ?, ?, ?)
                    """, arguments: [db.lastInsertedRowID, writing.id, writing.title, searchText])
            }
        )
    }

    /// The note index, up to date.
    private func personalNoteIndex() throws -> DatabaseQueue {
        try personalIndex(
            Self.noteIndex,
            reading: { db, moduleID, ids in
                try Row.fetchAll(db, sql: """
                    SELECT id, module_id, verse_id, title, content, footnotes_json FROM personal_notes
                    WHERE module_id = ? AND id IN (\(ids.map { _ in "?" }.joined(separator: ", ")))
                    """, arguments: StatementArguments([moduleID] + ids)).map { ($0["id"] as String, $0) }
            },
            inserting: { db, row, lastModified in
                // Its text and footnotes, as the phone searches a note.
                let content: String = row["content"]
                let searchText = ([content] + Self.verseFootnotes(from: row["footnotes_json"]).map(\.content))
                    .joined(separator: " ")
                try db.execute(sql: """
                    INSERT INTO note_entries (id, module_id, verse_id, title, content, search_text, last_modified)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [row["id"] as String, row["module_id"] as String, row["verse_id"] as Int,
                                     row["title"] as String?, content, searchText, lastModified])
                try db.execute(sql: "INSERT INTO note_fts (rowid, title, search_text) VALUES (?, ?, ?)",
                               arguments: [db.lastInsertedRowID, row["title"] as String?, searchText])
            }
        )
    }

    /// `index`, opened, made in the shape it should have, and brought up to
    /// date: the rows of its source whose change times moved are `read` and
    /// written by `inserting`, which adds a row's entry and its index row.
    private func personalIndex<Item>(
        _ index: PersonalIndex,
        reading read: (Database, String, [String]) throws -> [(id: String, item: Item)],
        inserting insert: (Database, Item, Int64) throws -> Void
    ) throws -> DatabaseQueue {
        do {
            return try updatedPersonalIndex(index, reading: read, inserting: insert)
        } catch let error as DatabaseError
            where error.resultCode != .SQLITE_BUSY && error.resultCode != .SQLITE_LOCKED
        {
            // Damaged or unreadable: it's built again from nothing, once. A
            // file another process is still writing is waited for, not this.
            try? discardPersonalIndex(index)
            return try updatedPersonalIndex(index, reading: read, inserting: insert)
        }
    }

    /// For an index too damaged to use. The file itself goes last, so what
    /// another library builds in its place never loses a journal to this.
    private func discardPersonalIndex(_ index: PersonalIndex) throws {
        let url = personalIndexURL(index)
        personalIndexQueues[url.path] = nil
        for suffix in ["-journal", "-wal", "-shm", ""] {
            do {
                try fileManager.removeItem(atPath: url.path + suffix)
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                // Most of these exist only while the index is being written.
            }
        }
    }

    /// Empties the index where it is, under SQLite's own lock, and leaves no
    /// erased word in its file. A library with it open, even one between
    /// refreshing it and searching it, finds an index with nothing in it.
    private func clearPersonalIndex(_ index: PersonalIndex, configuration: Configuration) throws {
        let url = personalIndexURL(index)
        do {
            // An index that can't be looked for isn't known to be gone.
            _ = try fileManager.attributesOfItem(atPath: url.path)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return }
        do {
            try DatabaseQueue(path: url.path, configuration: configuration).writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA secure_delete = ON")
                try db.inTransaction(.immediate) {
                    try Self.makeTables(of: index, in: db)
                    return .commit
                }
                try Self.compact(db)
            }
        } catch let error as DatabaseError
            where [.SQLITE_CORRUPT, .SQLITE_NOTADB, .SQLITE_ERROR].contains(error.resultCode)
        {
            try discardPersonalIndex(index)
        }
    }

    /// Makes the index's tables, empty, in place of any it has.
    private static func makeTables(of index: PersonalIndex, in db: Database) throws {
        try db.execute(sql: """
            DROP TABLE IF EXISTS \(index.entries);
            DROP TABLE IF EXISTS \(index.fts);
            DROP TABLE IF EXISTS indexed_modules;
            DROP TABLE IF EXISTS search_words;
            DROP TABLE IF EXISTS search_word_lists;
            \(index.schema)
            CREATE INDEX by_module ON \(index.entries)(module_id);
            CREATE TABLE indexed_modules (id TEXT PRIMARY KEY, stamp TEXT NOT NULL);
            PRAGMA user_version = \(index.version);
            """)
    }

    private struct PersonalIndexChanges {
        var changed: [(id: String, modified: Int64)]
        var gone: [String]
        var drop: [String]
        var refresh: [(id: String, stamp: String)]
    }

    private func updatedPersonalIndex<Item>(
        _ index: PersonalIndex,
        reading read: (Database, String, [String]) throws -> [(id: String, item: Item)],
        inserting insert: (Database, Item, Int64) throws -> Void
    ) throws -> DatabaseQueue {
        // Opening the library can clear an index that an erase left behind.
        let source = try openUserDatabase()
        let url = personalIndexURL(index)
        if personalIndexQueues[url.path] != nil, !fileManager.fileExists(atPath: url.path) {
            personalIndexQueues[url.path] = nil
        }
        let queue: DatabaseQueue
        if let cached = personalIndexQueues[url.path] {
            queue = cached
        } else {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            queue = try DatabaseQueue(path: url.path, configuration: Self.sharedFileConfiguration)
            personalIndexQueues[url.path] = queue
        }
        // Asked at each use: another library, or another version of it, can
        // change an index that is open here.
        func isMade(_ db: Database) throws -> Bool {
            try Int.fetchOne(db, sql: "PRAGMA user_version") == index.version
        }
        // A writing can come back under its ID and second after an erase, so
        // nothing in an index still waiting to be cleared is known to be current.
        func isErased(_ user: Database) throws -> Bool {
            try Self.uncleared(user).contains { $0.place == index.mark }
        }

        let file = try LampDatabaseFileRevision.identity(of: userDatabaseURL)
        let collection = index.collection.id
        func dates(_ user: Database, in moduleID: String) throws -> [(id: String, modified: Int64)] {
            try Row.fetchAll(user, sql: index.changeQuery, arguments: [moduleID]).map {
                ($0["id"] as String, $0["last_modified"] as Int64)
            }
        }
        func changes(_ db: Database, _ user: Database) throws -> PersonalIndexChanges? {
            var indexed = Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: """
                SELECT id, last_modified, indexed_at FROM \(index.entries) WHERE module_id = ?
                """, arguments: [collection]).map {
                    (LampExactID($0["id"]), (modified: $0["last_modified"] as Int64, indexed: $0["indexed_at"] as Int64))
                })
            let changed = try dates(user, in: collection).filter { id, modified in
                guard let old = indexed.removeValue(forKey: LampExactID(id)) else { return true }
                // A collection row can change twice in its saved second.
                return old.modified != modified || old.indexed <= modified
            }
            var stamps = Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: "SELECT id, stamp FROM indexed_modules")
                .map { (LampExactID($0["id"]), $0["stamp"] as String) })
            var refresh: [(id: String, stamp: String)] = []
            for id in try String.fetchAll(user, sql: "SELECT id FROM editable_modules WHERE kind = ? ORDER BY id",
                                          arguments: [index.collection.kind.rawValue]) {
                let revision = try editableRevision(user, id: id, kind: index.collection.kind)
                // A replacement database or a recreated module can have
                // the same count. Include both identities in the stamp.
                let stamp = "\(file.device):\(file.inode):\(revision.moduleRowID ?? 0):\(revision.changes)"
                if stamps[LampExactID(id)] == stamp {
                    stamps.removeValue(forKey: LampExactID(id))
                } else {
                    refresh.append((id, stamp))
                }
            }
            if changed.isEmpty, indexed.isEmpty, stamps.isEmpty, refresh.isEmpty,
               try LampSearchWords.isCurrent(index: index.fts, in: db) { return nil }
            return PersonalIndexChanges(changed: changed, gone: indexed.keys.map(\.string),
                                        drop: stamps.keys.map(\.string), refresh: refresh)
        }

        // An unchanged search can read alongside another process's writer.
        // Recheck after taking the write lock so an older snapshot cannot
        // replace a newer one published between the two transactions.
        let stale = try queue.read { db in
            guard try isMade(db) else { return true }
            return try source.read { try isErased($0) || changes(db, $0) != nil }
        }
        guard stale else { return queue }
        try queue.inTransaction(.immediate) { db in
            try source.read { user in
                if try !isMade(db) || isErased(user) { try Self.makeTables(of: index, in: db) }
                guard let pending = try changes(db, user) else { return }
                let now = Int64(Date().timeIntervalSince1970)
                func add(_ rows: [(id: String, modified: Int64)], to moduleID: String) throws {
                    for start in stride(from: 0, to: rows.count, by: 500) {
                        try Task.checkCancellation()
                        let chunk = rows[start..<min(start + 500, rows.count)]
                        let dates = Dictionary(uniqueKeysWithValues: chunk.map { (LampExactID($0.id), $0.modified) })
                        for (id, item) in try read(user, moduleID, chunk.map(\.id)) {
                            try insert(db, item, dates[LampExactID(id)] ?? 0)
                            try db.execute(sql: "UPDATE \(index.entries) SET indexed_at = ? WHERE id = ?", arguments: [now, id])
                        }
                    }
                }

                // Remove old owners first. A writing ID may have been reused
                // in another module since the previous search.
                for id in pending.drop { try Self.dropIndexedModule(id, from: index, in: db) }
                for id in pending.gone + pending.changed.map(\.id) {
                    try db.execute(sql: """
                        DELETE FROM \(index.fts) WHERE rowid = (SELECT rowid FROM \(index.entries) WHERE id = ?)
                        """, arguments: [id])
                    try db.execute(sql: "DELETE FROM \(index.entries) WHERE id = ?", arguments: [id])
                }
                try add(pending.changed, to: collection)
                for (id, stamp) in pending.refresh {
                    try add(dates(user, in: id), to: id)
                    try db.execute(sql: "INSERT INTO indexed_modules VALUES (?, ?)", arguments: [id, stamp])
                }
                try LampSearchWords.rebuild(index: index.fts, in: db)
            }
            return .commit
        }
        return queue
    }

    private static func dropIndexedModule(_ id: String, from index: PersonalIndex, in db: Database) throws {
        try db.execute(sql: """
            DELETE FROM \(index.fts) WHERE rowid IN (SELECT rowid FROM \(index.entries) WHERE module_id = ?)
            """, arguments: [id])
        try db.execute(sql: "DELETE FROM \(index.entries) WHERE module_id = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM indexed_modules WHERE id = ?", arguments: [id])
    }

    // Best effort after commit. A missing stamp or a leftover module is
    // reconciled against UserData again before the next search.
    private func removeFromIndex(_ id: String, index: PersonalIndex) throws {
        let url = personalIndexURL(index)
        guard fileManager.fileExists(atPath: url.path) else { return }
        let queue = try personalIndexQueues[url.path] ?? DatabaseQueue(path: url.path, configuration: Self.sharedFileConfiguration)
        try queue.write { db in
            guard try Int.fetchOne(db, sql: "PRAGMA user_version") == index.version else { return }
            try Self.dropIndexedModule(id, from: index, in: db)
            try LampSearchWords.rebuild(index: index.fts, in: db)
        }
    }

    /// The table holding a translation's verses and, where several share it,
    /// the rows that are its own; nil for one without Strong's tags to read.
    private func verseSource(in db: Database, moduleID: String) throws -> (table: String, translationID: String?)? {
        try LampStrongsAnalysisReader.VerseSource.find(in: db, translationID: moduleID)
            .map { ($0.table, $0.translationID) }
    }

    private func strongsFingerprint(moduleID: String) throws -> String? {
        let url = try databaseURL(moduleID: moduleID).resolvingSymlinksInPath()
        let revision = try LampDatabaseFileRevision(url: url)
        if let known = strongsFingerprints[moduleID], known.revision == revision { return known.value }
        let fileRevision = try revision.serialized()
        let index = try openStrongsIndex()
        if let known = try index.read({
            try LampStrongsIndex.cachedFingerprint(
                translationID: moduleID, databasePath: url.path, fileRevision: fileRevision, in: $0
            )
        }) {
            strongsFingerprints[moduleID] = (revision, known)
            return known
        }
        let fingerprint = try openDatabase(moduleID: moduleID).read { db -> String? in
            guard let source = try verseSource(in: db, moduleID: moduleID) else { return nil }
            return try LampStrongsIndex.fingerprint(table: source.table, translationID: source.translationID, in: db)
        }
        // A concurrent replacement must not associate an old digest with a
        // newer file's revision. Let this call use the uncached fallback.
        guard let fingerprint, try LampDatabaseFileRevision(url: url) == revision else { return nil }
        try index.write {
            try LampStrongsIndex.cacheFingerprint(
                fingerprint, translationID: moduleID, databasePath: url.path, fileRevision: fileRevision, in: $0
            )
        }
        strongsFingerprints[moduleID] = (revision, fingerprint)
        return fingerprint
    }

    /// The verses the Strong's index says tag `key`, or nil when it holds no
    /// current index of the translation and its verses must be read.
    private func indexedReferences(
        moduleID: String,
        key: String,
        bookRange: ClosedRange<Int>?,
        limit: Int
    ) throws -> [Int]? {
        guard fileManager.fileExists(atPath: strongsIndexURL.path),
              let fingerprint = try strongsFingerprint(moduleID: moduleID) else { return nil }
        return try openStrongsIndex().read { db in
            guard try LampStrongsIndex.isCurrent(translationID: moduleID, fingerprint: fingerprint, in: db) else {
                return nil
            }
            return try LampStrongsIndex.references(
                of: key, translationID: moduleID, bookRange: bookRange, limit: limit, in: db
            )
        }
    }

    /// `key` analysed with the Strong's index: the totals it is measured
    /// against from the index, and only the verses holding it read. Nil when
    /// the index holds no current index of the translation.
    private func indexedAnalysis(
        module: LampInstalledModule,
        key: String,
        bookRange: ClosedRange<Int>?,
        includingVerseText: Bool,
        keeping: (@Sendable (LampStrongsAnalysis.Occurrence) -> Bool)?
    ) throws -> LampStrongsAnalysis? {
        guard fileManager.fileExists(atPath: strongsIndexURL.path),
              let fingerprint = try strongsFingerprint(moduleID: module.id) else { return nil }
        let index = try openStrongsIndex()
        guard let indexed = try index.read({
            try LampStrongsAnalysisReader.indexed(
                key: key, translationID: module.id, fingerprint: fingerprint, bookRange: bookRange, in: $0
            )
        }) else { return nil }
        var analyzer = strongsAnalyzer(
            module: module, key: key, includingVerseText: includingVerseText,
            corpus: indexed.corpus, keeping: keeping
        )
        try openDatabase(moduleID: module.id).read { db in
            guard let source = try LampStrongsAnalysisReader.VerseSource.find(in: db, translationID: module.id)
            else { return }
            try LampStrongsAnalysisReader.addVerses(indexed.references, to: &analyzer, from: source, in: db)
        }
        return try analyzer.analysis { keys in
            try index.read {
                try LampStrongsIndex.verseCounts(of: keys, translationID: module.id, bookRange: bookRange, in: $0)
            }
        }
    }

    private func strongsAnalyzer(
        module: LampInstalledModule,
        key: String,
        includingVerseText: Bool,
        corpus: LampStrongsCorpus? = nil,
        keeping: (@Sendable (LampStrongsAnalysis.Occurrence) -> Bool)? = nil
    ) -> LampStrongsAnalyzer {
        LampStrongsAnalyzer(
            key: key,
            translationID: module.id,
            translationName: module.name,
            translationAbbreviation: module.abbreviation,
            language: module.language,
            includingVerseText: includingVerseText,
            corpus: corpus,
            keeping: keeping
        )
    }

    /// Builds the Strong's index of each tagged translation in `moduleIDs`,
    /// or of every one, that has none current, a book at a time. Between
    /// books it gives way to the library's other work, so a search runs while
    /// it builds, and finds its verses by reading them until the index is
    /// whole. A translation no longer installed leaves the index.
    public func buildStrongsIndexes(moduleIDs: Set<String>? = nil) async throws {
        let moduleIDs = heldTranslationIDs(moduleIDs)
        for module in try prunedStrongsIndex() where (moduleIDs == nil || moduleIDs?.contains(module.id) == true)
            && !strongsIndexesBuilding.contains(module.id) {
            try Task.checkCancellation()
            guard let fingerprint = try strongsIndexToBuild(moduleID: module.id) else { continue }
            strongsIndexesBuilding.insert(module.id)
            defer { strongsIndexesBuilding.remove(module.id) }
            for book in try startedStrongsIndex(moduleID: module.id) {
                try Task.checkCancellation()
                try indexStrongsBook(book, moduleID: module.id)
                await Task.yield()
            }
            // A module written while its index was built reads differently
            // now, and stays unindexed until it is built again.
            guard strongsFingerprints[module.id]?.value == fingerprint else { continue }
            try finishStrongsIndex(moduleID: module.id, fingerprint: fingerprint)
        }
    }

    private func finishStrongsIndex(moduleID: String, fingerprint: String) throws {
        try openStrongsIndex().write {
            try LampStrongsIndex.finish(translationID: moduleID, fingerprint: fingerprint, in: $0)
        }
    }

    /// The installed translations, with every other one removed from the index.
    private func prunedStrongsIndex() throws -> [LampInstalledModule] {
        let translations = try installedModules().filter { $0.kind == .translation }
        let installedIDs = Set(translations.map(\.id))
        try openStrongsIndex().write { db in
            for gone in try String.fetchAll(db, sql: "SELECT translation_id FROM strongs_index_translations")
            where !installedIDs.contains(gone) {
                try LampStrongsIndex.remove(translationID: gone, in: db)
            }
        }
        return translations
    }

    /// The fingerprint to build a translation's index to, or nil when it has
    /// no tags to index or its index is current.
    private func strongsIndexToBuild(moduleID: String) throws -> String? {
        guard let fingerprint = try strongsFingerprint(moduleID: moduleID) else { return nil }
        let current = try openStrongsIndex().read {
            try LampStrongsIndex.isCurrent(translationID: moduleID, fingerprint: fingerprint, in: $0)
        }
        return current ? nil : fingerprint
    }

    /// Clears a translation from the index and returns its books to index.
    private func startedStrongsIndex(moduleID: String) throws -> [Int] {
        try openStrongsIndex().write { try LampStrongsIndex.remove(translationID: moduleID, in: $0) }
        return try openDatabase(moduleID: moduleID).read { db in
            guard let source = try verseSource(in: db, moduleID: moduleID) else { return [] }
            return try Int.fetchAll(db, sql: """
                SELECT DISTINCT book FROM \(source.table) \(source.translationID == nil ? "" : "WHERE translation_id = ?")
                ORDER BY book
                """, arguments: source.translationID.map { [$0] } ?? [])
        }
    }

    private func indexStrongsBook(_ book: Int, moduleID: String) throws {
        let rows = try openDatabase(moduleID: moduleID).read { db -> [(Int, String?)] in
            guard let source = try verseSource(in: db, moduleID: moduleID) else { return [] }
            var arguments: StatementArguments = source.translationID.map { [$0] } ?? []
            arguments += [book]
            return try Row.fetchAll(db, sql: """
                SELECT ref, annotations_json FROM \(source.table)
                WHERE \(source.translationID == nil ? "" : "translation_id = ? AND ")book = ?
                  AND annotations_json IS NOT NULL
                """, arguments: arguments).map { ($0["ref"], $0["annotations_json"]) }
        }
        try openStrongsIndex().write { db in
            for (reference, annotations) in rows {
                try LampStrongsIndex.add(reference: reference, annotationsJSON: annotations, translationID: moduleID, in: db)
            }
        }
    }

    /// `key` analysed in each translation in range that tags its language
    /// there, in installed order. Unlike a search this reads the whole range
    /// rather than a page of hits, because every count is measured against
    /// all of the range's tags. `includingVerseText` keeps each verse holding
    /// the key, for showing occurrences in context. `keeping` narrows each
    /// analysis to the occurrences it accepts (`LampStrongsAnalyzer`).
    public func strongsAnalyses(
        key: String,
        moduleIDs: Set<String>? = nil,
        bookRange: ClosedRange<Int>? = nil,
        includingVerseText: Bool = false,
        keeping: (@Sendable (LampStrongsAnalysis.Occurrence) -> Bool)? = nil
    ) throws -> [LampStrongsAnalysis] {
        guard !LampStrongsKey.normalized(key).isEmpty else { return [] }
        let moduleIDs = heldTranslationIDs(moduleIDs)
        let modules = try installedModules().filter {
            $0.kind == .translation && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        return try modules.compactMap { module in
            try Task.checkCancellation()
            if let analysis = try indexedAnalysis(
                module: module, key: key, bookRange: bookRange,
                includingVerseText: includingVerseText, keeping: keeping
            ) {
                return analysis.wordCount > 0 ? analysis : nil
            }
            let analysis = try openDatabase(moduleID: module.id).read { db -> LampStrongsAnalysis? in
                guard let source = try LampStrongsAnalysisReader.VerseSource.find(in: db, translationID: module.id)
                else { return nil }
                var analyzer = strongsAnalyzer(
                    module: module, key: key, includingVerseText: includingVerseText, keeping: keeping
                )
                try LampStrongsAnalysisReader.addEveryVerse(to: &analyzer, bookRange: bookRange, from: source, in: db)
                return analyzer.analysis()
            }
            return analysis.flatMap { $0.wordCount > 0 ? $0 : nil }
        }
    }

    public func searchDictionaries(
        query: String,
        moduleIDs: Set<String>? = nil,
        limit: Int = 100
    ) throws -> [LampDictionaryResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }

        let resultLimit = min(max(limit, 1), 500)
        let dictionaries = try installedModules().filter {
            $0.kind == .dictionary && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        let parsedQuery = LampSearchQuery(trimmedQuery)
        // Searched as the phone searches its own, by core: each database once,
        // its dictionaries together, as the bundled ones share one.
        var databases: [(url: URL, dictionaries: [LampInstalledModule])] = []
        for dictionary in dictionaries {
            let url = try databaseURL(moduleID: dictionary.id)
            if let index = databases.firstIndex(where: { $0.url == url }) {
                databases[index].dictionaries.append(dictionary)
            } else {
                databases.append((url, [dictionary]))
            }
        }
        var byDictionary: [String: [LampDictionarySearchHit]] = [:]
        for database in databases {
            try Task.checkCancellation()
            let ids = database.dictionaries.map(\.id)
            let hits = try openReadOnlyDatabase(at: database.url).read { db in
                try LampModuleSearch.dictionaryEntries(in: db, dictionaries: ids, query: parsedQuery, limit: resultLimit)
            }
            // A dictionary's own file answers for it whatever it calls itself.
            for hit in hits { byDictionary[ids.count == 1 ? ids[0] : hit.moduleID, default: []].append(hit) }
        }
        // In the order the library lists them, by name, as for translations.
        let found = dictionaries.map { dictionary in
            (byDictionary[dictionary.id] ?? []).map { hit in
                LampDictionaryResult(
                    entryID: hit.entryID,
                    moduleID: dictionary.id,
                    moduleName: dictionary.name,
                    key: hit.key,
                    lemma: hit.lemma,
                    transliteration: hit.transliteration,
                    pronunciation: hit.pronunciation,
                    senses: Self.dictionarySenses(from: hit.sensesJSON)
                )
            }
        }
        return LampModuleSearch.sharedEvenly(found, limit: resultLimit)
    }


    /// Returns dictionary entries whose keys exactly match the supplied keys.
    ///
    /// This is deliberately separate from ``searchDictionaries``: lexicon keys
    /// are identifiers, and a text search can also return entries that merely
    /// cite an identifier in their definition.
    public func dictionaryEntries(
        keys: [String],
        moduleIDs: Set<String>? = nil
    ) throws -> [LampDictionaryResult] {
        // A key as given and as normalized, so "G0026" finds an entry kept
        // as G26.
        var seenKeys = Set<String>()
        let normalizedKeys = keys.flatMap { key -> [String] in
            let given = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return [given, LampStrongsKey.normalized(given)].filter {
                !$0.isEmpty && seenKeys.insert($0).inserted
            }
        }
        guard !normalizedKeys.isEmpty else { return [] }

        let dictionaries = try installedModules().filter {
            $0.kind == .dictionary && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        // A headword dictionary (a Bible dictionary's articles) is asked for
        // words only: a Strong's key never answers from one, so a lookup of
        // G26 cannot open an article that happens to be keyed so. Any other
        // key does, which is how a search hit or an entry link opens it.
        let wordKeys = normalizedKeys.filter { LampStrongsKey.typedKey($0) == nil }
        var results: [LampDictionaryResult] = []

        for dictionary in dictionaries {
            // Bundled or installed by the file opened, not by the list read
            // before it: another process may install over a bundled one
            // in between (Codex).
            let url = try databaseURL(moduleID: dictionary.id)
            let bundled = url.path != databasesURL
                .appendingPathComponent(storageKey(for: dictionary.id)).appendingPathExtension("sqlite").path
            let queue = try openReadOnlyDatabase(at: url)
            let entries = try queue.read { db -> [LampDictionaryResult] in
                let tables = try tableNames(in: db)
                guard tables.contains("dictionary_entries") else { return [] }
                let columns = Set(try Row.fetchAll(db, sql: "PRAGMA table_info(dictionary_entries)")
                    .compactMap { $0["name"] as String? })
                guard columns.contains("senses_json") else { return [] }
                let keysAsked = try dictionaryIsHeadword(
                    db, tables: tables, moduleID: dictionary.id, bundled: bundled
                ) ? wordKeys : normalizedKeys
                guard !keysAsked.isEmpty else { return [] }
                let placeholders = Array(repeating: "?", count: keysAsked.count).joined(separator: ", ")

                var arguments = StatementArguments()
                let moduleCondition: String
                if columns.contains("module_id") {
                    moduleCondition = "module_id = ? AND"
                    arguments += [dictionary.id]
                } else {
                    moduleCondition = ""
                }
                arguments += StatementArguments(keysAsked)
                let rows = try Row.fetchAll(db, sql: """
                    SELECT id, key, lemma, transliteration, pronunciation, senses_json
                    FROM dictionary_entries
                    WHERE \(moduleCondition) key COLLATE NOCASE IN (\(placeholders))
                    ORDER BY key, lemma
                    """, arguments: arguments)

                return rows.map { row in
                    let sensesJSON: String? = row["senses_json"]
                    let idValue: DatabaseValue = row["id"]
                    let entryID = String.fromDatabaseValue(idValue)
                        ?? Int64.fromDatabaseValue(idValue).map(String.init)
                        ?? "\(dictionary.id):\(row["key"] as String)"
                    return LampDictionaryResult(
                        entryID: entryID,
                        moduleID: dictionary.id,
                        moduleName: dictionary.name,
                        key: row["key"],
                        lemma: row["lemma"],
                        transliteration: row["transliteration"],
                        pronunciation: row["pronunciation"],
                        senses: Self.dictionarySenses(from: sensesJSON)
                    )
                }
            }
            results.append(contentsOf: entries)
        }

        let keyOrder = Dictionary(uniqueKeysWithValues: normalizedKeys.enumerated().map { ($1, $0) })
        return results.sorted {
            let lhsOrder = keyOrder[$0.key.uppercased()] ?? Int.max
            let rhsOrder = keyOrder[$1.key.uppercased()] ?? Int.max
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            return $0.moduleName.localizedStandardCompare($1.moduleName) == .orderedAscending
        }
    }

    /// Mark entries that have an article without loading their bodies.
    func dictionaryArticleIDs(for entries: [LampDictionaryResult]) throws -> Set<LampDictionaryArticleSummary.ID> {
        var found = Set<LampDictionaryArticleSummary.ID>()
        for (id, group) in Dictionary(grouping: entries, by: { LampExactID($0.moduleID) }) {
            try Task.checkCancellation()
            try readDictionary(moduleID: id.string, otherwise: ()) { db, module in
                guard try LampDictionaryReader.hasArticles(in: db) else { return }
                let statement = try db.makeStatement(sql: """
                    SELECT 1 FROM dictionary_articles
                    WHERE \(LampDictionaryReader.address) AND key COLLATE BINARY = ?
                        AND \(LampDictionaryReader.articleFilter) LIMIT 1
                    """)
                for entry in group where module.accepts(entry.key) && LampDictionaryReader.validID(entry.key) {
                    if try Int.fetchOne(statement, arguments: [module.id, entry.key]) != nil {
                        found.insert(.init(moduleID: id, key: LampExactID(entry.key)))
                    }
                }
            }
        }
        return found
    }

    public func dictionaryArticle(moduleID: String, key: String) throws -> LampDictionaryArticle? {
        try readDictionary(moduleID: moduleID, otherwise: nil) { db, module in
            try LampDictionaryReader.article(in: db, module: module, key: key)
        }
    }

    /// A local dictionary hides its bundled copy even when unreadable,
    /// because dictionaryFile selects the local file for that id.
    public func dictionarySources() throws -> [LampDictionarySource] {
        try dictionarySourceFiles().map(\.source)
    }

    /// Resolve each listing file during shelf inspection. A paged browse can
    /// then use one short-lived read-only connection per file.
    public func dictionarySourceFiles() throws -> [(source: LampDictionarySource, url: URL)] {
        var sources: [(source: LampDictionarySource, url: URL)] = []
        func source(_ item: LampInstalledModule, in db: Database) throws -> LampDictionarySource? {
            try Task.checkCancellation()
            guard LampDictionaryReader.validID(item.id),
                  let module = try dictionaryModule(in: db, moduleID: item.id, bundled: item.isBundled)
            else { return nil }
            let hasArticles = try module.isHeadword && LampDictionaryReader.hasUsableArticle(in: db, module: module)
            return LampDictionarySource(
                moduleID: module.id, name: module.name, isHeadword: module.isHeadword,
                language: item.language, isBundled: item.isBundled, hasArticles: hasArticles,
                abbreviation: item.abbreviation
            )
        }

        var localIDs = Set<LampExactID>()
        // Reuse the inspection connection when the installed inventory is cold.
        _ = try installedDatabases { item, queue in
            localIDs.insert(LampExactID(item.id))
            if let local = try queue.read({ try source(item, in: $0) }) {
                sources.append((local, URL(fileURLWithPath: queue.path)))
            }
        }
        let bundled = try bundledModules().filter {
            $0.kind == .dictionary && !localIDs.contains(LampExactID($0.id))
        }
        if !bundled.isEmpty, let url = try preparedBundledDatabaseURL() {
            sources += try Self.inspectionQueue(at: url).read { db in
                try bundled.compactMap { try source($0, in: db).map { ($0, url) } }
            }
        }
        return sources
    }

    public func dictionaryArticles(
        moduleID: String, after: LampDictionaryReader.BrowseCursor? = nil, limit: Int = 100
    ) throws -> LampDictionaryReader.BrowsePage {
        try readDictionary(moduleID: moduleID, otherwise: .empty) { db, module in
            try LampDictionaryReader.articles(in: db, module: module, after: after, limit: limit)
        }
    }

    public func dictionaryEntries(
        moduleID: String, after: LampDictionaryReader.EntryCursor? = nil, limit: Int = 100
    ) throws -> LampDictionaryReader.EntryPage {
        try Task.checkCancellation()
        guard limit > 0, LampDictionaryReader.validID(moduleID),
              let file = try dictionaryFile(moduleID: moduleID) else { return .empty }
        return try Self.inspectionQueue(at: file.url).read { db in
            guard let module = try dictionaryModule(in: db, moduleID: moduleID, bundled: file.bundled)
            else { return .empty }
            return try LampDictionaryReader.entries(in: db, module: module, after: after, limit: limit)
        }
    }

    public func resolveDictionaryLink(
        _ link: LampApplicationLink
    ) throws -> LampDictionaryReader.LinkDestination? {
        guard case let .dictionaryEntry(moduleID, _, _) = link else { return nil }
        return try readDictionary(moduleID: moduleID, otherwise: nil) { db, module in
            try LampDictionaryReader.resolve(link, in: db, module: module)
        }
    }

    /// The merged inventory keys modules by Swift strings, which can
    /// combine two spellings that the database keeps apart.
    private func readDictionary<T>(
        moduleID: String, otherwise: T,
        _ read: (Database, LampDictionaryReader.Module) throws -> T
    ) throws -> T {
        guard LampDictionaryReader.validID(moduleID) else { return otherwise }
        guard let file = try dictionaryFile(moduleID: moduleID) else { return otherwise }
        return try openReadOnlyDatabase(at: file.url).read { db in
            guard let module = try dictionaryModule(in: db, moduleID: moduleID, bundled: file.bundled)
            else { return otherwise }
            return try read(db, module)
        }
    }

    // Consecutive pages only need to check whether the local file changed.
    private var lastLocalDictionary: (id: LampExactID, revision: LampDatabaseFileRevision)?

    /// A local book with the same id does not hide a bundled dictionary.
    /// A search already knows the local dictionaries for every file.
    private func dictionaryFile(
        moduleID: String, localIDs: Set<LampExactID>? = nil
    ) throws -> (url: URL, bundled: Bool)? {
        let local = databasesURL.appendingPathComponent(storageKey(for: moduleID)).appendingPathExtension("sqlite")
        let id = LampExactID(moduleID)
        if fileManager.fileExists(atPath: local.path) {
            if let localIDs {
                if localIDs.contains(id) { return (local, false) }
            } else if let revision = try? LampDatabaseFileRevision(url: local) {
                if lastLocalDictionary?.id == id, lastLocalDictionary?.revision == revision {
                    return (local, false)
                }
                if try installedDatabases().contains(where: {
                    $0.module.kind == .dictionary && LampExactID($0.module.id) == id
                }) {
                    lastLocalDictionary = (id, revision)
                    return (local, false)
                }
            }
        }
        return try preparedBundledDatabaseURL().map { ($0, true) }
    }

    private func dictionaryModule(
        in db: Database, moduleID: String, bundled: Bool
    ) throws -> LampDictionaryReader.Module? {
        let table = bundled ? "lexicons" : "module_metadata"
        let columns = try columnNames(in: db, table: table)
        guard columns.isSuperset(of: ["id", "name"]) else { return nil }
        // A missing key type is allowed. Treating an oversized one
        // as missing could let a headword dictionary answer a Strong's key.
        let typed = columns.contains("key_type")
        let keyType = typed ? "CASE WHEN \(LampDictionaryReader.text("key_type")) THEN key_type END" : "NULL"
        let bound = typed ? "AND (typeof(key_type) != 'text' OR \(LampDictionaryReader.text("key_type")))" : ""
        let checks = "\(LampDictionaryReader.text("id")) AND \(LampDictionaryReader.text("name")) \(bound)"
        // Even an invalid second match makes the key type ambiguous.
        // Keep validation in the projection so every matching row counts.
        let rows = try Row.fetchAll(db, sql: """
            SELECT CASE WHEN \(checks) THEN name END AS name, \(keyType) AS key_type
            FROM \(table) WHERE id COLLATE BINARY = ? LIMIT 2
            """, arguments: [moduleID])
        guard rows.count == 1, let row = rows.first, let name: String = row["name"] else { return nil }
        return .init(
            id: moduleID, name: name, isHeadword: dictionaryIsHeadword(row["key_type"] as DatabaseValue)
        )
    }

    /// Whether the dictionary `moduleID` in `db` is keyed by headword
    /// (`LampDictionaryKeyType`), by the key type kept where its kind of file
    /// keeps it: a bundled lexicon's in the bundle's `lexicons` row for it,
    /// an installed file's in its `module_metadata`. Chosen by where the
    /// module comes from, not by which tables the file happens to have: an
    /// installed file holding an empty `lexicons` too was read from it, and
    /// its headword entries answered a Strong's key (Codex). A key type
    /// missing, not text, or not kept there is not headword, so every
    /// dictionary written before is read as before.
    private func dictionaryIsHeadword(
        _ db: Database, tables: Set<String>, moduleID: String, bundled: Bool
    ) throws -> Bool {
        let table = bundled ? "lexicons" : "module_metadata"
        guard tables.contains(table), try columnNames(in: db, table: table).contains("key_type") else { return false }
        let stored = bundled
            ? try DatabaseValue.fetchOne(db, sql: "SELECT key_type FROM lexicons WHERE id = ?", arguments: [moduleID])
            : try DatabaseValue.fetchOne(db, sql: "SELECT key_type FROM module_metadata LIMIT 1")
        return dictionaryIsHeadword(stored)
    }

    private func dictionaryIsHeadword(_ stored: DatabaseValue?) -> Bool {
        guard case .string(let keyType)? = stored?.storage else { return false }
        return LampDictionaryKeyType.isHeadword(keyType)
    }

    /// Resolves a lexicon key through the mappings embedded in the bundled
    /// module database (for example, a Strong's Hebrew key to one or more BDB
    /// entry keys).
    public func lexiconMappings(sourceKey: String) throws -> [String] {
        let uppercasedKey = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedKey: String
        if let prefix = uppercasedKey.first, prefix == "H" || prefix == "G" {
            let remainder = uppercasedKey.dropFirst()
            let digits = remainder.prefix { $0.isNumber }
            let suffix = remainder.dropFirst(digits.count)
            let unpaddedDigits = String(digits.drop { $0 == "0" })
            normalizedKey = String(prefix)
                + (unpaddedDigits.isEmpty && !digits.isEmpty ? "0" : unpaddedDigits)
                + suffix
        } else {
            normalizedKey = uppercasedKey
        }
        guard !normalizedKey.isEmpty,
              let databaseURL = try preparedBundledDatabaseURL() else { return [] }

        let queue = try openReadOnlyDatabase(at: databaseURL)
        return try queue.read { db in
            guard try tableNames(in: db).contains("lexicon_mappings") else { return [] }
            // No `COLLATE NOCASE`. `idx_mapping_source` is a binary index, so the
            // collation made this a full table scan rather than an index search —
            // and it bought nothing: the key has already been uppercased above, and
            // every stored key is uppercase.
            let rows = try Row.fetchAll(db, sql: """
                SELECT target_keys_json
                FROM lexicon_mappings
                WHERE source_key = ?
                ORDER BY id
                """, arguments: [normalizedKey])

            var seenTargets = Set<String>()
            return rows.flatMap { row -> [String] in
                let json: String = row["target_keys_json"]
                let targets = (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
                return targets.compactMap { target in
                    let normalized = target.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    guard !normalized.isEmpty, seenTargets.insert(normalized).inserted else { return nil }
                    return normalized
                }
            }
        }
    }

    /// A unit is stored under the chapter its passage starts in. With
    /// `includingEarlierPassages`, the units of a passage that starts in an
    /// earlier chapter and runs into this one are read too, as Mark 8:34–9:1
    /// is for Mark 9.
    public func commentary(
        bookNumber: Int,
        chapterNumber: Int,
        reference: Int? = nil,
        moduleIDs: Set<String>? = nil,
        includingEarlierPassages: Bool = false
    ) throws -> [LampCommentaryUnit] {
        try commentaryPages(
            bookNumber: bookNumber,
            chapterNumber: chapterNumber,
            reference: reference,
            moduleIDs: moduleIDs,
            includingEarlierPassages: includingEarlierPassages
        ).flatMap(\.units)
    }

    /// Each installed commentary's page of a chapter, as
    /// `LampCommentaryReader.page` reads it: its units, and the units above
    /// them it lacks, for an outline. A nil `chapterNumber` reads each one's
    /// units of the book filed under no whole chapter, and ignores
    /// `includingEarlierPassages`.
    public func commentaryPages(
        bookNumber: Int,
        chapterNumber: Int?,
        reference: Int? = nil,
        moduleIDs: Set<String>? = nil,
        includingEarlierPassages: Bool = false
    ) throws -> [LampCommentaryPage] {
        let commentaries = try installedModules().filter {
            $0.kind == .commentary && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        return try commentaries.map { commentaryModule in
            try openDatabase(moduleID: commentaryModule.id).read { db in
                try LampCommentaryReader.page(
                    in: db,
                    module: LampCommentaryReader.Module(
                        id: commentaryModule.id,
                        name: commentaryModule.name,
                        abbreviation: commentaryModule.abbreviation
                    ),
                    bookNumber: bookNumber,
                    chapterNumber: chapterNumber,
                    reference: reference,
                    includingEarlierPassages: includingEarlierPassages
                )
            }
        }
    }

    /// A commentary's front matter and media, read through the library's
    /// own database queue, for an app that holds no `Database` of its own.
    /// Each answers as the reader of the same name does
    /// (`LampCommentaryReader`), and as none for a module that isn't an
    /// installed commentary.
    public func commentaryFrontMatterBooks(moduleID: String) throws -> [Int] {
        try readCommentary(moduleID: moduleID, otherwise: []) { db, module in
            try LampCommentaryReader.frontMatterBooks(in: db, module: module)
        }
    }

    public func commentaryFrontMatterSections(moduleID: String, bookNumber: Int) throws -> [LampCommentaryFrontMatterSection] {
        try readCommentary(moduleID: moduleID, otherwise: []) { db, module in
            try LampCommentaryReader.frontMatterSections(in: db, module: module, bookNumber: bookNumber)
        }
    }

    public func commentaryFrontMatterSection(moduleID: String, bookNumber: Int, sectionID: String) throws -> LampCommentaryFrontMatterPage? {
        try readCommentary(moduleID: moduleID, otherwise: nil) { db, module in
            try LampCommentaryReader.frontMatterSection(in: db, module: module, bookNumber: bookNumber, sectionID: sectionID)
        }
    }

    /// A commentary's media: one volume's with `bookNumber`, the whole
    /// series' with nil.
    public func commentaryMedia(moduleID: String, bookNumber: Int? = nil) throws -> [LampBookMedia] {
        try readCommentary(moduleID: moduleID, otherwise: []) { db, module in
            try LampCommentaryReader.media(in: db, module: module, bookNumber: bookNumber)
        }
    }

    /// Where a commentary link opens, as `LampCommentaryReader.resolve`
    /// answers it, read through the library's own queue from the commentary
    /// the link names; nil for a link to no installed commentary, or no
    /// commentary place at all.
    public func resolveCommentaryLink(_ link: LampApplicationLink) throws -> LampCommentaryReader.LinkDestination? {
        let moduleID: String
        switch link {
        case .commentaryPassage(let id, _, _, _, _, _), .commentaryFrontMatter(let id, _, _, _):
            moduleID = id
        default:
            return nil
        }
        return try readCommentary(moduleID: moduleID, otherwise: nil) { db, _ in
            try LampCommentaryReader.resolve(link, in: db)
        }
    }

    /// Reads the installed commentary `moduleID` (compared by its bytes, as
    /// the library keys modules), or gives `otherwise` when none is.
    private func readCommentary<T>(
        moduleID: String,
        otherwise: T,
        _ read: (Database, LampCommentaryReader.Module) throws -> T
    ) throws -> T {
        guard let installed = try installedModules().first(where: {
            $0.kind == .commentary && $0.id.utf8.elementsEqual(moduleID.utf8)
        }) else { return otherwise }
        let module = LampCommentaryReader.Module(id: installed.id, name: installed.name, abbreviation: installed.abbreviation)
        return try openDatabase(moduleID: installed.id).read { db in try read(db, module) }
    }

    public func readingPlans() throws -> [LampReadingPlan] {
        let modules = try installedModules().filter { $0.kind == .plan }
        return try modules.compactMap { module in
            let queue = try openDatabase(moduleID: module.id)
            return try queue.read { db in
                guard let row = try Row.fetchOne(db, sql: """
                    SELECT id, name, description, author, full_description,
                           duration, readings_per_day
                    FROM plans
                    WHERE id = ?
                    LIMIT 1
                    """, arguments: [module.id]) else {
                    return nil
                }
                return LampReadingPlan(
                    id: row["id"],
                    name: row["name"],
                    description: row["description"],
                    author: row["author"],
                    fullDescription: row["full_description"],
                    duration: row["duration"],
                    readingsPerDay: row["readings_per_day"]
                )
            }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Installs a made plan as a plan module, as if its file had been added.
    @discardableResult
    public func installReadingPlan(_ draft: LampReadingPlanDraft) throws -> LampInstalledModule {
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-plan-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }
        // The compiler holds a module's file to its ID.
        let moduleURL = folder.appendingPathComponent(draft.plan.id).appendingPathExtension("lamp")
        _ = try LampModuleCompiler().compile(
            data: try draft.moduleJSON(),
            sourceFilename: "\(draft.plan.id).json",
            destinationURL: moduleURL
        )
        return try install(from: moduleURL)
    }

    public func readingPlanDay(moduleID: String, day: Int) throws -> LampReadingPlanDay? {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            guard let readingsJSON = try String.fetchOne(db, sql: """
                SELECT readings_json
                FROM plan_days
                WHERE plan_id = ? AND day = ?
                """, arguments: [moduleID, day]),
                  let data = readingsJSON.data(using: .utf8),
                  let values = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return nil
            }
            let readings = try values.enumerated().map { index, value -> LampPlanReading in
                guard let start = value["sv"] as? NSNumber,
                      let end = value["ev"] as? NSNumber else {
                    throw LampLibraryError.unsupportedModuleSchema
                }
                return LampPlanReading(
                    id: index,
                    startReference: start.intValue,
                    endReference: end.intValue
                )
            }
            return LampReadingPlanDay(planID: moduleID, day: day, readings: readings)
        }
    }

    public func bookModules(moduleIDs: Set<String>? = nil) throws -> [LampBook] {
        let modules = try installedModules().filter {
            $0.kind == .book && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
        }
        var books: [LampBook] = []

        for module in modules {
            let queue = try openDatabase(moduleID: module.id)
            if let book = try queue.read({ db -> LampBook? in
                guard try tableNames(in: db).contains("book_modules"),
                      let row = try Row.fetchOne(
                        db,
                        sql: "SELECT * FROM book_modules WHERE id = ? LIMIT 1",
                        arguments: [module.id]
                      ) else { return nil }
                let tagsJSON: String? = row["tags_json"]
                let tags = tagsJSON
                    .flatMap { $0.data(using: .utf8) }
                    .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
                let editable: Int = row["is_editable"]
                let createdTimestamp: Int? = row["created"]
                let modifiedTimestamp: Int? = row["last_modified"]
                return LampBook(
                    id: row["id"],
                    title: row["title"],
                    subtitle: row["subtitle"],
                    description: row["description"],
                    author: row["author"],
                    editor: row["editor"],
                    publisher: row["publisher"],
                    year: row["year"],
                    edition: row["edition"],
                    isbn: row["isbn"],
                    language: row["language"],
                    textDirection: row["text_direction"],
                    copyright: row["copyright"],
                    license: row["license"],
                    version: row["version"],
                    tags: tags,
                    genre: row.hasColumn("genre") ? row["genre"] : nil,
                    coverMediaID: row["cover_media_id"],
                    isEditable: editable != 0,
                    created: createdTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                    lastModified: modifiedTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                    footnotesJSON: row["footnotes_json"],
                    mediaJSON: row["media_json"]
                )
            }) {
                books.append(book)
            }
        }

        return books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    public func bookSections(moduleID: String) throws -> [LampBookSection] {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            guard try tableNames(in: db).contains("book_sections") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            return try Row.fetchAll(db, sql: """
                SELECT * FROM book_sections
                WHERE module_id = ?
                ORDER BY rowid
                """, arguments: [moduleID]).map(decodeBookSection)
        }
    }

    /// Links and pins use the author's section ID, scoped to the book.
    public func bookSection(moduleID: String, sectionID: String) throws -> LampBookSection? {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            guard try tableNames(in: db).contains("book_sections") else { return nil }
            return try Row.fetchOne(db, sql: """
                SELECT * FROM book_sections
                WHERE module_id = ? AND section_id = ?
                ORDER BY rowid
                LIMIT 1
                """, arguments: [moduleID, sectionID]).map(decodeBookSection)
        }
    }

    private func decodeBookSection(_ row: Row) -> LampBookSection {
        let scripturesJSON: String? = row["key_scriptures_json"]
        let contentJSON: String = row["content_json"]
        return LampBookSection(
            id: row["id"],
            moduleID: row["module_id"],
            sectionID: row["section_id"],
            parentID: row["parent_id"],
            type: row["section_type"],
            number: row["number"],
            title: row["title"],
            subtitle: row["subtitle"],
            depth: row["depth"],
            orderIndex: row["order_index"],
            keyScriptures: devotionalScriptureLinks(from: scripturesJSON),
            contentJSON: contentJSON,
            content: LampModuleText.bookSectionText(fromContentJSON: contentJSON)
        )
    }

    /// One section's title, without the text under it.
    ///
    /// `bookSections(moduleID:)` selects every column, so a book's whole body
    /// comes back with it. Naming the section a reader left off in needs the
    /// title alone, and asking for it through that call would read an entire
    /// book per line of a "continue reading" list.
    public func bookSectionTitle(moduleID: String, sectionID: String) throws -> String? {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            guard try tableNames(in: db).contains("book_sections") else { return nil }
            return try String.fetchOne(db, sql: """
                SELECT title FROM book_sections
                WHERE module_id = ? AND id = ?
                """, arguments: [moduleID, sectionID])
        }
    }

    public func devotionals(moduleID: String, query: String? = nil) throws -> [LampDevotional] {
        try devotionals(moduleIDs: [moduleID], query: query)
    }

    /// With or without a query, nil selects My Writing and installed
    /// writings. When requesting specific modules, prefer the held rows
    /// for IDs whose installed files are still awaiting removal.
    public func devotionals(
        moduleIDs: Set<String>? = nil,
        query: String? = nil,
        preferringEditable: Set<LampExactID> = []
    ) throws -> [LampDevotional] {
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        var results: [LampDevotional] = []
        if moduleIDs == nil || moduleIDs?.contains("personal-devotionals") == true {
            results += try personalDevotionals(query: trimmedQuery)
        }
        let modules = try installedModules().filter {
            $0.kind == .devotional && (moduleIDs == nil || moduleIDs?.contains($0.id) == true)
                && (moduleIDs == nil || !preferringEditable.contains(LampExactID($0.id)))
        }
        if let moduleIDs {
            let installed = Set(modules.map(\.id))
            for id in moduleIDs.subtracting(installed) where id != LampPersonalModule.writing.id {
                results += try storedWritings(moduleID: id, query: trimmedQuery)
            }
        }

        for module in modules {
            let queue = try openDatabase(moduleID: module.id)
            let entries = try queue.read { db -> [LampDevotional] in
                guard try tableNames(in: db).contains("devotional_entries") else { return [] }
                let columns = try columnNames(in: db, table: "devotional_entries")
                var conditions: [String] = []
                var arguments = StatementArguments()
                if columns.contains("module_id") {
                    conditions.append("module_id = ?")
                    arguments += [module.id]
                }
                if let trimmedQuery, !trimmedQuery.isEmpty {
                    conditions.append("(title LIKE ? COLLATE NOCASE OR search_text LIKE ? COLLATE NOCASE)")
                    let pattern = "%\(trimmedQuery)%"
                    arguments += [pattern, pattern]
                }
                let whereClause = conditions.isEmpty
                    ? "" : "WHERE \(conditions.joined(separator: " AND "))"
                return try Row.fetchAll(db, sql: """
                    SELECT * FROM devotional_entries
                    \(whereClause)
                    ORDER BY COALESCE(series_name, ''), COALESCE(series_order, 0),
                             COALESCE(date, ''), title
                    """, arguments: arguments)
                    .map { makeModuleDevotional($0, module: module, columns: columns) }
            }
            results.append(contentsOf: entries)
        }
        return results.sorted(by: devotionalSort)
    }

    /// One entry of one collection, without reading the collection.
    ///
    /// `devotionals(moduleIDs:)` reads every row of every module asked for,
    /// which is a great deal of reading — and JSON decoding, for an installed
    /// collection — to answer about one entry. The agent tools asked that way
    /// for a single writing on every call (`Documentation/decisions/0004`).
    public func devotional(moduleID: String = LampPersonalModule.writing.id, id: String) throws -> LampDevotional? {
        if moduleID == LampPersonalModule.writing.id { return try personalDevotional(id: id) }
        guard let module = try installedModules().first(where: {
            $0.kind == .devotional && $0.id == moduleID
        }) else { return try storedWriting(moduleID: moduleID, id: id) }
        return try installedWriting(module: module, id: id)
    }

    /// The writing with this ID in an installed module that can only be read.
    /// None in an editable module, whose installed file can linger, nor in one
    /// with the personal collection's ID, which would be taken for it. A module
    /// that can't be read is told of only where no other has the writing.
    public func installedWriting(id: String) throws -> LampDevotional? {
        let held = Set(([LampSyncLocalDeletion.writingCollectionID] + (try editableModules(kind: .devotional).map(\.id)))
            .map(LampBookMediaFiles.fileSystemKey))
        var failure: Error?
        for module in try installedModules()
        where module.kind == .devotional && !held.contains(LampBookMediaFiles.fileSystemKey(module.id)) {
            try Task.checkCancellation()
            do {
                if let writing = try installedWriting(module: module, id: id) { return writing }
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
        return nil
    }

    // An installed-only permission cannot follow a conversion into UserData.
    func installedWriting(module: LampInstalledModule, id: String) throws -> LampDevotional? {
        let moduleID = module.id
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db -> LampDevotional? in
            guard try tableNames(in: db).contains("devotional_entries") else { return nil }
            let columns = try columnNames(in: db, table: "devotional_entries")
            // An imported file can compare its IDs without case.
            var conditions = ["id = ? COLLATE BINARY"]
            var arguments = StatementArguments([id])
            if columns.contains("module_id") {
                conditions.append("module_id = ?")
                arguments += [moduleID]
            }
            return try Row.fetchOne(db, sql: """
                SELECT * FROM devotional_entries WHERE \(conditions.joined(separator: " AND "))
                """, arguments: arguments)
                .map { makeModuleDevotional($0, module: module, columns: columns) }
        }
    }

    /// One writing in My Writing or an editable module, even while an
    /// installed file with the same module ID awaits removal.
    public func heldWriting(id: String) throws -> LampDevotional? {
        try openUserDatabase().read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM personal_devotionals WHERE id = ?", arguments: [id]),
                  let name = try Self.writingModuleName(db, id: row["module_id"]) else { return nil }
            return makePersonalDevotional(row, moduleName: name)
        }
    }

    /// Include editable modules in cleanup decisions. Keep byte-distinct IDs
    /// for workspace lookup, even when Swift would coalesce them in a Set.
    public func heldWritingIDs() throws -> [String] {
        try Self.heldWritingIDs(in: openUserDatabase())
    }

    private static func heldWritingIDs(in database: DatabaseQueue) throws -> [String] {
        try database.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals")
        }
    }

    /// Whether a writing was deleted and nothing here holds it: no row, and a
    /// deletion on record, in force or set aside for another server. Its
    /// workspace can still be here, waiting to be cleared up.
    public func isWritingDeleted(id: String) throws -> Bool {
        try openUserDatabase().read { db in
            if try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM personal_devotionals WHERE id = ?)",
                                 arguments: [id]) == true { return false }
            return try Row.fetchAll(db, sql: """
                SELECT present_since, deleted_at FROM personal_sync_ledger WHERE kind = :kind AND item_key = :id
                UNION ALL SELECT present_since, deleted_at FROM sync_deletions_set_aside WHERE kind = :kind AND item_key = :id
                """, arguments: ["kind": LampPersonalItemKind.devotional.rawValue, "id": id]).contains { row in
                LampPersonalDeletionLedger.Entry(presentSince: row["present_since"], deletedAt: row["deleted_at"])
                    .isDeleted(itemModified: nil)
            }
        }
    }

    /// Titles across editable collections, including IDs that share a Unicode spelling.
    public func heldWritingTitles() throws -> [(id: String, title: String)] {
        try openUserDatabase().read { db in
            try Self.heldWritingModuleIDs(db).flatMap { module in
                try Row.fetchAll(db, sql: "SELECT id, title FROM personal_devotionals WHERE module_id = ?",
                                 arguments: [module]).map { ($0["id"], $0["title"]) }
            }
        }
    }

    public func heldWritingSavedAt(id: String) throws -> Date? {
        try openUserDatabase().read { try Self.heldWritingSavedAt($0, id: id) }
    }

    private static func heldWritingSavedAt(_ db: Database, id: String) throws -> Date? {
        try Int64.fetchOne(db, sql: heldWritingRevisionStatement, arguments: [id])
            .map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    /// The Mac's source-offload sweep needs dates across modules without reading bodies.
    public func heldWritingModificationDates() throws -> [(id: String, modified: Date)] {
        try writingModificationDates(sql: Self.heldWritingDatesStatement)
    }

    public static let heldWritingDatesStatement = "SELECT id, last_modified FROM personal_devotionals"

    /// Just the identifiers in My Writing.
    public func personalDevotionalIDs() throws -> Set<String> {
        try openUserDatabase().read { db in
            try String.fetchSet(db, sql: "SELECT id FROM personal_devotionals WHERE module_id = 'personal-devotionals'")
        }
    }

    /// The modification dates of My Writing alone.
    public static let personalDevotionalDatesStatement =
        "SELECT id, last_modified FROM personal_devotionals WHERE module_id = 'personal-devotionals'"

    /// One writing's stored second, for a held save's check, from the
    /// (id, last_modified) index: by the primary key SQLite reads the row,
    /// and a long writing's body with it, inside the write.
    public static let heldWritingRevisionStatement =
        "SELECT last_modified FROM personal_devotionals INDEXED BY idx_personal_devotionals_modified WHERE id = ?"

    /// When each entry in My Writing was last saved.
    public func personalDevotionalModificationDates() throws -> [(id: String, modified: Date)] {
        try writingModificationDates(sql: Self.personalDevotionalDatesStatement)
    }

    /// A list of pairs, not a dictionary keyed by id. Swift compares strings
    /// by canonical equivalence, so two ids SQLite holds as different bytes —
    /// an imported writing's path-derived id spelled once composed and once
    /// not — would be one key, and the second row's date would overwrite the
    /// first. Each writing's workspace folder is named from its id's bytes,
    /// so each has to keep its own date.
    private func writingModificationDates(sql: String) throws -> [(id: String, modified: Date)] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Row.fetchAll(db, sql: sql).compactMap { row in
                guard let id: String = row["id"] else { return nil }
                let seconds: Int64 = row["last_modified"] ?? 0
                return (id, Date(timeIntervalSince1970: TimeInterval(seconds)))
            }
        }
    }

    public func personalDevotionals(query: String? = nil) throws -> [LampDevotional] {
        try storedWritings(moduleID: LampPersonalModule.writing.id, query: query)
    }

    private static func writingModuleName(_ db: Database, id: String) throws -> String? {
        if LampExactID.same(id, LampPersonalModule.writing.id) { return LampPersonalModule.writing.name }
        return try String.fetchOne(db, sql: "SELECT name FROM editable_modules WHERE id = ? AND kind = 'devotional'",
                                   arguments: [id])
    }

    func storedWritings(moduleID: String, query: String? = nil) throws -> [LampDevotional] {
        try openUserDatabase().read { try storedWritings($0, moduleID: moduleID, query: query) }
    }

    private func storedWritings(_ db: Database, moduleID: String, query: String? = nil) throws -> [LampDevotional] {
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name = try Self.writingModuleName(db, id: moduleID) else { return [] }
        var sql = "SELECT * FROM personal_devotionals WHERE module_id = ?"
        var arguments = StatementArguments([moduleID])
        if let trimmedQuery, !trimmedQuery.isEmpty {
            let pattern = "%\(trimmedQuery)%"
            sql += """
                 AND (title LIKE ? COLLATE NOCASE
                   OR COALESCE(subtitle, '') LIKE ? COLLATE NOCASE
                   OR COALESCE(author, '') LIKE ? COLLATE NOCASE
                   OR COALESCE(summary, '') LIKE ? COLLATE NOCASE
                   OR content LIKE ? COLLATE NOCASE
                   OR tags_json LIKE ? COLLATE NOCASE)
                """
            arguments += [pattern, pattern, pattern, pattern, pattern, pattern]
        }
        // `id` last makes the order total. Without it, writings tied on the
        // rest come back in table scan order, which moves when a row is
        // deleted and saved again, and the export's bytes move with it.
        sql += " ORDER BY COALESCE(series_name, ''), COALESCE(series_order, 0), COALESCE(devotional_date, ''), title, id"
        return try Row.fetchAll(db, sql: sql, arguments: arguments).map { makePersonalDevotional($0, moduleName: name) }
    }

    @discardableResult
    public func savePersonalDevotional(
        _ devotional: LampDevotional,
        preserveLastModified: Bool = false
    ) throws -> LampDevotional {
        guard case .written(let saved, _) = try writePersonalDevotional(
            devotional, preserveLastModified: preserveLastModified, condition: nil
        ) else { preconditionFailure("an unconditional save is never refused") }
        return saved
    }

    /// Saves a writing as `savePersonalDevotional` does, unless the stored
    /// copy was saved in a later second than `revision`, the copy the caller
    /// began from: another device's, brought in by sync while an editor held
    /// this one, which the save would otherwise write over. Checked and
    /// written in one transaction. Returns nil, having written nothing, when
    /// the stored copy is newer. Whole seconds, as the copy is stored.
    public func savePersonalDevotional(
        _ devotional: LampDevotional, ifNotNewerThan revision: Date
    ) throws -> LampDevotional? {
        guard case .written(let saved, _) = try writePersonalDevotional(
            devotional, preserveLastModified: false, condition: nil, notNewerThan: revision
        ) else { return nil }
        return saved
    }

    /// Saves an edit of a writing the caller holds, over the copy it holds:
    /// the one stored at `revision`, or, given nil, whatever copy is stored.
    /// Checked and written in one transaction. `.newer` when the stored copy
    /// was saved in a later second than `revision` (another device's,
    /// brought in by sync), and `.notStored` when there is no stored copy at
    /// all: the writing was deleted, here or by sync, while the caller held
    /// it, and writing it would bring it back on every device. Neither
    /// writes anything or records anything in the deletion ledger. A writing
    /// not stored yet is saved with `savePersonalDevotional(_:)`.
    public func savePersonalDevotional(
        _ devotional: LampDevotional, overCopySavedAt revision: Date?
    ) throws -> LampHeldWritingSave {
        switch try writePersonalDevotional(
            devotional, preserveLastModified: false, condition: nil,
            notNewerThan: revision, mustBeStored: true
        ) {
        case .written(let saved, let stored): .saved(stored ?? saved)
        case .refused: .newer
        case .notStored, .deletedHere: .notStored
        }
    }

    /// Puts back a writing an editor holds, from the copy saved at `revision`,
    /// after another device deleted it. `.deletedHere`, writing nothing, when
    /// this device deleted it, or deleted the module it was in, even if a
    /// module has been made again under that ID. Checked in the transaction
    /// that writes, so a deletion made here meanwhile is never undone.
    public func putBackWriting(_ writing: LampDevotional, heldAt revision: Date) throws -> LampWritingPutBack {
        switch try writePersonalDevotional(
            writing, preserveLastModified: false, condition: nil, notNewerThan: revision, unlessDeletedHere: true
        ) {
        case .written(let saved, let stored): .saved(stored ?? saved)
        case .refused, .notStored: .newer
        case .deletedHere: .deletedHere
        }
    }

    /// Saves a writing only if the stored copy is still `current` (nil: there
    /// is none), checked and written in one transaction, so no other writer
    /// to the database — another library, sync, the phone's own threads —
    /// can land between the two. Returns the stored copy as read back, or nil
    /// if it had changed. Kept with its own time, it is recorded present at
    /// that time, or now if that is later.
    func savePersonalDevotional(
        _ devotional: LampDevotional,
        preserveLastModified: Bool,
        onlyOver current: LampDevotional?
    ) throws -> LampDevotional? {
        guard case .written(_, let stored) = try writePersonalDevotional(
            devotional, preserveLastModified: preserveLastModified, condition: .some(current),
            recordingPresence: preserveLastModified
        ) else { return nil }
        return stored
    }

    /// What a write of a writing came to.
    private enum PersonalDevotionalWrite {
        case written(saved: LampDevotional, stored: LampDevotional?)
        /// A stale conditional save, or an import blocked by another module.
        case refused
        /// There was no stored copy, and the write needed one.
        case notStored
        /// There is no stored copy because it was deleted on this device.
        case deletedHere
    }

    /// Whether a writing has enough authored content to save or recover.
    /// A date, a category or a media list alone does not make a draft.
    public nonisolated static func hasAuthoredContent(_ devotional: LampDevotional) -> Bool {
        [
            devotional.title,
            devotional.subtitle,
            devotional.author,
            devotional.tags.joined(separator: ""),
            devotional.seriesName,
            devotional.summary,
            devotional.content,
            devotional.footnotes,
        ]
            .compactMap { $0 }
            .contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || !devotional.keyScriptures.isEmpty
    }

    private func writePersonalDevotional(
        _ devotional: LampDevotional,
        preserveLastModified: Bool,
        condition: LampDevotional??,
        notNewerThan: Date? = nil,
        mustBeStored: Bool = false,
        datedAfter: Int? = nil,
        recordingPresence: Bool = false,
        presenceAt: Int64? = nil,
        unlessDeletedHere: Bool = false,
        importingIn importDB: Database? = nil
    ) throws -> PersonalDevotionalWrite {
        guard Self.hasAuthoredContent(devotional) else {
            throw LampLibraryError.invalidPersonalContent("Add devotional content before saving.")
        }
        let identifier = devotional.id.isEmpty ? UUID().uuidString : devotional.id
        try validateIdentifier(identifier)
        /// Writes the row, dated by `stamp` (milliseconds), or with the
        /// writing's own time when there is none. `willWrite` is given the
        /// second it is about to be stored as.
        func writeRow(
            _ db: Database, moduleName: String, stamp: Int64?, willWrite: (_ second: Int) throws -> Void = { _ in }
        ) throws -> LampDevotional {
            let prior = try Row.fetchOne(
                db, sql: "SELECT content, content_json, footnotes, media_json FROM personal_devotionals WHERE id = ?",
                arguments: [identifier]
            )
            let priorContent: String? = prior?["content"]
            let storedContentJSON: String? = prior?["content_json"]
            let storedFootnotes: String? = prior?["footnotes"]
            let storedMediaJSON: String? = prior?["media_json"]
            let now = Date(timeIntervalSince1970: Double(Self.nowMilliseconds()) / 1_000)
            let created = devotional.created ?? now
            // A conditional save — an import's, an undo's — writes exactly
            // what it is given, so a copy with no media or blocks can be put
            // back. An ordinary save keeps them when they were left out.
            let exact = condition != nil
            let contentJSON = exact ? devotional.contentJSON : devotional.contentJSON
                ?? (priorContent == devotional.content ? storedContentJSON : nil)
            let repeatsBody = LampDevotionalFootnotes.fieldRepeatsBody(
                footnotes: devotional.footnotes, content: devotional.content, contentJSON: contentJSON
            )
            // Kept blocks keep the field their markers read. A plain copy
            // left it out because the same words are already in its text.
            let keptBlocks = !exact && devotional.contentJSON == nil && contentJSON != nil
            let keptFootnotes = keptBlocks && devotional.footnotes?.nilIfBlank == nil
                && LampDevotionalFootnotes.fieldRepeatsBody(
                    footnotes: storedFootnotes, content: devotional.content, contentJSON: nil
                ) ? storedFootnotes : nil
            let saved = LampDevotional(
                id: identifier,
                moduleID: devotional.moduleID,
                moduleName: moduleName,
                title: LampDevotional.storedTitle(devotional.title),
                subtitle: devotional.subtitle?.nilIfBlank,
                author: devotional.author?.nilIfBlank,
                date: devotional.date?.nilIfBlank,
                tags: LampDevotional.storedTags(devotional.tags),
                category: devotional.category?.nilIfBlank,
                seriesName: devotional.seriesName?.nilIfBlank,
                seriesOrder: devotional.seriesOrder,
                keyScriptures: devotional.keyScriptures,
                summary: devotional.summary?.nilIfBlank,
                content: devotional.content,
                contentJSON: contentJSON,
                footnotes: keptFootnotes ?? (repeatsBody ? nil : devotional.footnotes?.nilIfBlank),
                mediaJSON: exact ? devotional.mediaJSON : devotional.mediaJSON ?? storedMediaJSON,
                created: created,
                lastModified: stamp.map { Date(timeIntervalSince1970: Double($0) / 1_000) }
                    ?? (devotional.lastModified ?? now),
                isEditable: true
            )
            let storedSecond = stamp.map { Int($0 / 1_000) }
                ?? Int((saved.lastModified ?? now).timeIntervalSince1970)
            let tagsJSON = String(decoding: try JSONEncoder().encode(saved.tags), as: UTF8.self)
            let scriptures = saved.keyScriptures.map { scripture -> [String: Any] in
                var value: [String: Any] = ["sv": scripture.startReference]
                if let end = scripture.endReference { value["ev"] = end }
                if let text = scripture.text { value["label"] = text }
                return value
            }
            let scripturesData = try JSONSerialization.data(withJSONObject: scriptures, options: [.sortedKeys])
            let scripturesJSON = String(decoding: scripturesData, as: UTF8.self)
            try willWrite(storedSecond)
            try db.execute(sql: """
                INSERT INTO personal_devotionals (
                    id, module_id, title, subtitle, author, devotional_date, tags_json,
                    category, series_name, series_order, key_scriptures_json,
                    summary, content, content_json, footnotes, media_json, created, last_modified
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    subtitle = excluded.subtitle,
                    author = excluded.author,
                    devotional_date = excluded.devotional_date,
                    tags_json = excluded.tags_json,
                    category = excluded.category,
                    series_name = excluded.series_name,
                    series_order = excluded.series_order,
                    key_scriptures_json = excluded.key_scriptures_json,
                    summary = excluded.summary,
                    content = excluded.content,
                    content_json = excluded.content_json,
                    footnotes = excluded.footnotes,
                    media_json = excluded.media_json,
                    last_modified = excluded.last_modified
                """, arguments: [
                    saved.id,
                    saved.moduleID,
                    saved.title,
                    saved.subtitle,
                    saved.author,
                    saved.date,
                    tagsJSON,
                    saved.category,
                    saved.seriesName,
                    saved.seriesOrder,
                    scripturesJSON,
                    saved.summary,
                    saved.content,
                    saved.contentJSON,
                    saved.footnotes,
                    saved.mediaJSON,
                    Int(created.timeIntervalSince1970),
                    storedSecond,
                ])
            return saved
        }

        /// The copy as stored, for a caller that is handed it.
        func readBack(_ db: Database, _ id: String, moduleName: String) throws -> LampDevotional? {
            guard condition != nil || mustBeStored || unlessDeletedHere else { return nil }
            return try Row.fetchOne(
                db, sql: "SELECT * FROM personal_devotionals WHERE id = ?", arguments: [id]
            ).map { makePersonalDevotional($0, moduleName: moduleName) }
        }

        func save(_ db: Database, canInsert: Bool) throws -> PersonalDevotionalWrite? {
            // Asked before the module: one deleted here and not made again
            // is the same answer, not a missing module to recover from.
            if unlessDeletedHere, try LampAbsentWritings.isDeletedHere(db, identifier) { return .deletedHere }
            guard let name = try Self.writingModuleName(db, id: devotional.moduleID) else {
                throw LampLibraryError.moduleNotFound(devotional.moduleID)
            }
            let owner = try Self.writingOwner(db, id: identifier)
            // A held save or replacement cannot insert a missing row.
            let requiresRow = mustBeStored || (condition ?? nil) != nil
            if owner == nil && !canInsert && !requiresRow {
                return nil
            }
            if try Self.heldElsewhere(db, id: identifier, owner: owner, moduleID: devotional.moduleID) != nil {
                if importDB != nil { return .refused }
                throw LampLibraryError.invalidPersonalContent(Self.otherWritingModule)
            }
            if let condition {
                // A rename changes the display name, never the copy the writer held.
                let stored = try Row.fetchOne(
                    db, sql: "SELECT * FROM personal_devotionals WHERE id = ?", arguments: [identifier]
                ).map { makePersonalDevotional($0, moduleName: condition?.moduleName ?? name) }
                guard Self.sameWritingCopy(stored, condition) else { return .refused }
            }
            // A copy carried in by sync is written as it comes, with its own
            // time, and nothing held is checked.
            if preserveLastModified {
                assert(notNewerThan == nil && !mustBeStored && datedAfter == nil, "a copy from sync is never held")
                let saved = try writeRow(db, moduleName: name, stamp: nil) { second in
                    guard recordingPresence else { return }
                    // At its own time, where that is ahead of the clock: a
                    // presence left behind the second it is stored as is not
                    // read as the record of this save. Before the row, as
                    // `saveHeld` records it.
                    let own = LampPersonalSaveStamp.stamp(of: Date(timeIntervalSince1970: Double(second)))
                    try LampPersonalLedgerStore.recordSave(
                        db, .devotional, identifier, at: max(presenceAt ?? Self.nowMilliseconds(), own)
                    )
                }
                return .written(saved: saved, stored: try readBack(db, saved.id, moduleName: name))
            }
            // An edit made here is checked against the copy it holds, dated
            // after the stored copy and the deletion it follows, and recorded
            // present at that very time, in one step both apps share. The
            // stored copy's second is read alone: a row read whole here was a
            // whole writing decoded inside the write, for a save that may be
            // refused.
            let heldSecond = notNewerThan.map(Self.wholeSecond)
            let held: LampPersonalLedgerStore.Held = if mustBeStored {
                .copy(savedAt: heldSecond)
            } else if let heldSecond {
                .copyOrNone(savedAt: heldSecond)
            } else {
                .nothing
            }
            var written: LampDevotional?
            let outcome = try LampPersonalLedgerStore.saveHeld(
                db, .devotional, identifier, storedSecondStatement: Self.heldWritingRevisionStatement,
                held: held, datedAfter: datedAfter, now: Self.nowMilliseconds(),
                write: { stamp in written = try writeRow(db, moduleName: name, stamp: stamp) }
            )
            switch outcome {
            case .newer: return .refused
            case .notStored: return .notStored
            case .saved: break
            }
            guard let saved = written else { preconditionFailure("a save that went in wrote its row") }
            return .written(saved: saved, stored: try readBack(db, saved.id, moduleName: name))
        }

        // An import already holds the module lock and the write transaction.
        if let importDB {
            guard let saved = try save(importDB, canInsert: true) else {
                preconditionFailure("a locked import never needs to retry")
            }
            return saved
        }
        let queue = try openUserDatabase()
        // Check and update in one transaction. Release SQLite before waiting
        // for the module lock, then check ownership again under both locks.
        func write(canInsert: Bool) throws -> PersonalDevotionalWrite? {
            try LampWritingImportHolds.savingRow { saved in
                try queue.write { db in
                    let result = try save(db, canInsert: canInsert)
                    if case .written = result { saved() }
                    return result
                }
            }
        }
        if let result = try write(canInsert: false) { return result }
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        guard let result = try write(canInsert: true) else {
            preconditionFailure("a locked save never needs to retry")
        }
        return result
    }

    static let otherWritingModule = "This writing belongs to another module."

    private static func writingOwner(_ db: Database, id: String) throws -> String? {
        try String.fetchOne(db, sql: "SELECT module_id FROM personal_devotionals WHERE id = ?", arguments: [id])
    }

    fileprivate struct HeldItem: Sendable {
        let key: String
        let title: String
        let holder: (moduleID: String, key: String)
    }

    private static func heldElsewhere(
        _ db: Database, id: String, owner: String?, moduleID: String
    ) throws -> (moduleID: String, key: String)? {
        if let owner { return LampExactID.same(owner, moduleID) ? nil : (owner, id) }
        // A new ID must not share another module's media folder or review marks.
        let key = LampBookMediaFiles.fileSystemKey(id)
        let modules = try String.fetchAll(db, sql: "SELECT id FROM editable_modules WHERE kind = 'devotional'")
        for other in modules + [LampPersonalModule.writing.id] where !LampExactID.same(other, moduleID) {
            let ids = try String.fetchCursor(db, sql: "SELECT id FROM personal_devotionals WHERE module_id = ?",
                                             arguments: [other])
            while let held = try ids.next() {
                if LampBookMediaFiles.fileSystemKey(held) == key {
                    return (other, held)
                }
            }
        }
        return nil
    }

    private static func heldOutsideMyWriting(_ db: Database, id: String) throws -> Bool {
        try heldElsewhere(db, id: id, owner: writingOwner(db, id: id), moduleID: LampPersonalModule.writing.id) != nil
    }

    func heldOutsideMyWriting(id: String) throws -> Bool {
        try openUserDatabase().read { try Self.heldOutsideMyWriting($0, id: id) }
    }

    private static func heldWritingModuleIDs(_ db: Database) throws -> [String] {
        let modules = try String.fetchAll(db, sql: "SELECT id FROM editable_modules WHERE kind = 'devotional'")
        return [LampPersonalModule.writing.id] + modules
    }

    func importableHeldWritings() throws -> [LampDevotional] {
        try openUserDatabase().read { db in
            try Self.heldWritingModuleIDs(db).flatMap { try storedWritings(db, moduleID: $0) }
        }
    }

    // A new spelling must not claim an existing media folder. An exact held
    // ID is an update, even in a module that already contains both spellings.
    private static func collidesWithHeldWriting(_ db: Database, id: String) throws -> Bool {
        guard try writingOwner(db, id: id) == nil else { return false }
        let key = LampBookMediaFiles.fileSystemKey(id)
        let ids = try String.fetchCursor(db, sql: "SELECT id FROM personal_devotionals")
        while let held = try ids.next() {
            if LampBookMediaFiles.fileSystemKey(held) == key { return true }
        }
        return false
    }

    func heldWritingRefusal(id: String) throws -> String? {
        if try !matchingInstalledFolders([LampBookMediaFiles.fileSystemKey(id)]).isEmpty {
            return Self.otherWritingModule
        }
        return try openUserDatabase().read { db in
            try Self.collidesWithHeldWriting(db, id: id) ? Self.otherWritingModule : nil
        }
    }

    func importHeldWriting(_ writing: LampDevotional, expecting current: LampDevotional?) throws -> LampDevotional? {
        // An install or a new folder owner can arrive after the plan was shown.
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        guard try matchingInstalledFolders([LampBookMediaFiles.fileSystemKey(writing.id)]).isEmpty else { return nil }
        let queue = try openUserDatabase()
        return try LampWritingImportHolds.savingRow { saved in
            try queue.write { db in
                guard try !Self.collidesWithHeldWriting(db, id: writing.id),
                      case .written(_, let stored) = try writePersonalDevotional(
                        writing, preserveLastModified: true, condition: .some(current),
                        recordingPresence: true, importingIn: db
                      ) else { return nil }
                saved()
                return stored
            }
        }
    }

    /// Delete just this module's writing. The ledger key is the writing
    /// ID across all modules, so a stale request must not reach a new owner.
    @discardableResult
    public func deleteEditableModuleWriting(moduleID: String, id: String) throws -> Date {
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let queue = try openUserDatabase()
        var refusal = LampLibraryError.moduleNotFound(moduleID)
        let removed = try queue.write { db -> (savedAt: Date, shared: Bool)? in
            guard !moduleID.utf8.contains(0), !LampExactID.same(moduleID, LampPersonalModule.writing.id) else { return nil }
            // Refused below, but committed first: this is still the person's
            // last word on it, even if the module has gone too.
            try LampAbsentWritings.noteDeletedHere(db, absent: id, from: moduleID)
            guard try Self.writingModuleName(db, id: moduleID) != nil else { return nil }
            guard !id.utf8.contains(0), try LampExactID.same(Self.writingOwner(db, id: id), moduleID),
                  let savedAt = try Self.heldWritingSavedAt(db, id: id) else {
                refusal = .invalidPersonalContent("This writing is not in that module.")
                return nil
            }
            try Self.recordWritingDeletion(db, id)
            try db.execute(sql: "DELETE FROM personal_devotionals WHERE module_id = ? AND id = ?", arguments: [moduleID, id])
            // Two IDs in this module can share review marks and a media
            // folder on disk. Their document folders include a byte digest.
            let key = LampBookMediaFiles.fileSystemKey(id)
            let siblings = try String.fetchCursor(db, sql: "SELECT id FROM personal_devotionals WHERE module_id = ?",
                                                  arguments: [moduleID])
            while let sibling = try siblings.next() {
                if LampBookMediaFiles.fileSystemKey(sibling) == key { return (savedAt, true) }
            }
            return (savedAt, false)
        }
        guard let (savedAt, shared) = removed else { throw refusal }
        removeDeletedWritingFiles([id], in: queue, cleanup: writingCleanup(for: shared ? [] : [id]),
                                  keepingSharedFiles: shared)
        return savedAt
    }

    /// An absent writing might still live on another device. Only a row
    /// actually removed here authorizes a deletion there.
    @discardableResult
    public func deletePersonalDevotional(id: String) throws -> Date? {
        try openUserDatabase().write { db in
            guard let savedAt = try Self.heldWritingSavedAt(db, id: id) else {
                try LampAbsentWritings.noteDeletedHere(db, absent: id, from: LampPersonalModule.writing.id)
                return nil
            }
            if try Self.heldOutsideMyWriting(db, id: id) {
                throw LampLibraryError.invalidPersonalContent(Self.otherWritingModule)
            }
            try Self.recordWritingDeletion(db, id)
            try db.execute(sql: "DELETE FROM personal_devotionals WHERE id = ?", arguments: [id])
            return savedAt
        }
    }

    /// Deletes a writing only if the stored copy is still `current`, checked
    /// and deleted in one transaction. Says whether it deleted.
    func deletePersonalDevotional(id: String, onlyIf current: LampDevotional) throws -> Bool {
        try openUserDatabase().write { db in
            let stored = try Row.fetchOne(
                db, sql: "SELECT * FROM personal_devotionals WHERE id = ?", arguments: [id]
            ).map { makePersonalDevotional($0, moduleName: current.moduleName) }
            guard LampExactID.same(current.id, id) else { return false }
            guard Self.sameWritingCopy(stored, current) else {
                if stored == nil { try LampAbsentWritings.noteDeletedHere(db, absent: id, from: current.moduleID) }
                return false
            }
            try Self.recordWritingDeletion(db, id)
            try db.execute(sql: "DELETE FROM personal_devotionals WHERE id = ?", arguments: [id])
            return true
        }
    }

    /// Records a deletion of writing `id` made here, after the save it
    /// removes: read before the row goes.
    private static func recordWritingDeletion(_ db: Database, _ id: String, now: Int64 = nowMilliseconds()) throws {
        try LampAbsentWritings.note(db, removing: id, deletedHere: true)
        try LampPersonalLedgerStore.recordDeletion(
            db, .devotional, id, storedSecondStatement: heldWritingRevisionStatement, now: now
        )
        try LampSyncDeletionMarks.tookACopy(db, .devotional, id)
    }

    public func personalDevotionalDocument(id: String) throws -> LampPortableStudyDocument {
        try personalDevotionalDocument(id: id, leavingOutUnreadableMedia: false)
    }

    private func personalDevotionalDocument(
        id: String, leavingOutUnreadableMedia: Bool
    ) throws -> LampPortableStudyDocument {
        guard let devotional = try personalDevotional(id: id) else {
            throw LampLibraryError.moduleNotFound(id)
        }
        let root = try Self.portableDevotional(devotional, leavingOutUnreadableMedia: leavingOutUnreadableMedia)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        return LampPortableStudyDocument(
            moduleID: devotional.id,
            kind: .devotional,
            name: devotional.title,
            jsonData: data
        )
    }

    /// A writing as the portable JSON has it, which can be written.
    static func portableDevotional(
        _ devotional: LampDevotional, leavingOutUnreadableMedia: Bool
    ) throws -> [String: Any] {
        var meta: [String: Any] = [
            "schemaVersion": "1.1",
            "id": devotional.id,
            "type": "devotional",
            "title": devotional.title,
            "tags": devotional.tags,
            "created": Int((devotional.created ?? Date()).timeIntervalSince1970),
            "lastModified": Int((devotional.lastModified ?? Date()).timeIntervalSince1970),
        ]
        if let subtitle = devotional.subtitle { meta["subtitle"] = subtitle }
        if let author = devotional.author { meta["author"] = author }
        if let date = devotional.date { meta["date"] = date }
        if let category = devotional.category { meta["category"] = category }
        if let seriesName = devotional.seriesName {
            var series: [String: Any] = ["name": seriesName]
            if let order = devotional.seriesOrder { series["order"] = order }
            meta["series"] = series
        }
        meta["keyScriptures"] = devotional.keyScriptures.map { scripture in
            var value: [String: Any] = ["sv": scripture.startReference]
            if let end = scripture.endReference { value["ev"] = end }
            if let text = scripture.text { value["label"] = text }
            return value
        }
        let content: Any
        if let contentJSON = devotional.contentJSON {
            content = try JSONSerialization.jsonObject(with: Data(contentJSON.utf8))
        } else {
            content = [["type": "paragraph", "content": ["text": devotional.content]]]
        }
        var root: [String: Any] = ["meta": meta, "content": content]
        if let mediaJSON = devotional.mediaJSON {
            if let media = try? JSONSerialization.jsonObject(with: Data(mediaJSON.utf8)) as? [Any] {
                root["media"] = media
            } else if !leavingOutUnreadableMedia {
                throw LampLibraryError.invalidPersonalContent("Invalid devotional media metadata.")
            }
        }
        if let summary = devotional.summary { root["summary"] = summary }
        if let footnotes = devotional.footnotes { root["footnotes"] = [footnotes] }
        // A number out of range reads as an infinity, and writing one back
        // stops the app.
        guard JSONSerialization.isValidJSONObject(root) else {
            throw LampLibraryError.invalidPersonalContent("A number in this writing is out of range.")
        }
        return root
    }

    public func personalDevotionalCandidates(from sourceURL: URL) throws -> [LampDevotional] {
        try personalDevotionalCandidates(from: sourceURL, allowingEmpty: false)
    }

    private func personalDevotionalCandidates(from sourceURL: URL, allowingEmpty: Bool) throws -> [LampDevotional] {
        let fileExtension = sourceURL.pathExtension.lowercased()
        guard ["json", "lamp"].contains(fileExtension) else {
            throw LampLibraryError.invalidStudyDataExtension
        }
        let scope = LampSecurityScope(sourceURL)
        defer { scope.end() }
        let devotionals: [LampDevotional]
        if fileExtension == "json" {
            let sourceData = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
            devotionals = [try personalDevotional(fromJSONData: sourceData)]
        } else {
            let temporaryURL = fileManager.temporaryDirectory
                .appendingPathComponent("lamp-devotional-import-\(UUID().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? fileManager.removeItem(at: temporaryURL) }
            try Self.unpack(sourceURL, to: temporaryURL)
            devotionals = try devotionalsFromDatabase(at: temporaryURL)
        }
        guard allowingEmpty || !devotionals.isEmpty else { throw LampLibraryError.unsupportedModuleSchema }
        return devotionals
    }

    /// The imported writings, in file order, and the skipped items as named in the file.
    public struct WritingImportResult: RandomAccessCollection, Sendable {
        public let imported: [LampDevotional]
        public var skipped: [(id: String, title: String)] { heldItems.map { ($0.key, $0.title) } }
        fileprivate let heldItems: [HeldItem]
        public var skippedIDs: [String] { skipped.map(\.id) }

        public var startIndex: Int { imported.startIndex }
        public var endIndex: Int { imported.endIndex }
        public subscript(index: Int) -> LampDevotional { imported[index] }
    }

    /// Imports writing from a file.
    ///
    /// - Parameter forSync: the file comes from sync, so writing deleted here
    ///   since that copy was made stays deleted. Otherwise the person chose to
    ///   import it, which brings it back even if it was deleted, and counts as
    ///   a fresh save so sync keeps it too.
    @discardableResult
    public func importPersonalDevotional(
        from sourceURL: URL,
        forSync: Bool = false
    ) throws -> WritingImportResult {
        try importPersonalDevotional(from: sourceURL, forSync: forSync, firstConversion: false).result
    }

    private func importPersonalDevotional(
        from sourceURL: URL, forSync: Bool, firstConversion: Bool, settling: Bool = false
    ) throws -> (result: WritingImportResult, offers: [String: String], incomingIDs: Set<LampExactID>, leftOut: Bool) {
        let devotionals = try personalDevotionalCandidates(from: sourceURL, allowingEmpty: forSync)
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let report = try openUserDatabase().write { db in
            let report = try mergeImportedWritings(
                devotionals, destination: LampPersonalModule.writing.id, forSync: forSync,
                firstConversion: firstConversion, in: db
            )
            if settling, report.leftOut { throw CopyLeftOut(skipped: report.result.skipped) }
            return report
        }
        return (report.result, report.offers, Set(devotionals.map { LampExactID($0.id) }), report.leftOut)
    }

    static func offerKey(_ kind: LampPersonalItemKind, _ key: String) -> String {
        LampSyncContentRevision.digest(for: Data("\(kind.rawValue):\(key)".utf8))
    }

    /// Feed unanswered rows in a stable order. The record contains no item
    /// text, even for a theme, and one large omission costs just one entry.
    private struct RowOffers {
        private var rows: [String: String] = [:]
        private var count = 0
        private var whole = SHA256()

        mutating func add(
            _ kind: LampPersonalItemKind, key: String, second: Int64? = nil, presence: Int64? = nil,
            name: String? = nil, description: String? = nil
        ) throws {
            let id = LampLibrary.offerKey(kind, key)
            let fields = [second.map(String.init), presence.map(String.init), name, description]
            let mark = LampSyncContentRevision.digest(for: try JSONEncoder().encode(fields))
            // Both digests have fixed width. Include every legacy ID sharing a verse.
            whole.update(data: Data((id + mark).utf8))
            count += 1
            if count <= 32 {
                if let earlier = rows[id] {
                    rows[id] = LampSyncContentRevision.digest(for: Data((earlier + mark).utf8))
                } else {
                    rows[id] = mark
                }
            }
        }

        var offers: [String: String] {
            guard count > 32 else { return rows }
            return ["whole": Data(whole.finalize()).base64EncodedString()]
        }
    }

    /// `leftOut` is as for `mergeImportedNotes`.
    private func mergeImportedWritings(
        _ devotionals: [LampDevotional], destination: String, forSync: Bool, firstConversion: Bool,
        presentAt: Int64? = nil, refusedIDs: Set<LampExactID> = [], adopting: Bool = false, in db: Database
    ) throws -> (result: WritingImportResult, offers: [String: String], leftOut: Bool) {
        if forSync { try turnLedger(db) }
        // An installed copy being converted can have come from anywhere.
        let unmet = try forSync && !adopting ? LampSyncUnmetCollections(db, at: Self.syncingAt) : nil
        var answered = refusedIDs
        var heldItems: [HeldItem] = []
        var broughtIn = false
        var leftOut = !refusedIDs.isEmpty
        let imported: [LampDevotional] = try devotionals.compactMap { devotional in
            let key = LampExactID(devotional.id)
            let firstAnswer = forSync && answered.insert(key).inserted
            let deleted = try forSync && Self.isDeleted(
                db, .devotional, devotional.id,
                itemModified: devotional.lastModified.map { Int($0.timeIntervalSince1970) }
            )
            if deleted && !firstConversion {
                // A later save here isn't in the file for that.
                if firstAnswer { answered.remove(key) }
                return nil
            }
            // Keep the writing's own time even when a hand import or
            // first conversion has to record it present again.
            func saveImported(_ writing: LampDevotional) throws -> LampDevotional? {
                guard case .written(let saved, _) = try writePersonalDevotional(
                    writing, preserveLastModified: true, condition: nil,
                    recordingPresence: !forSync || deleted || presentAt != nil, presenceAt: presentAt, importingIn: db
                ) else {
                    if let holder = try Self.heldElsewhere(
                        db, id: writing.id, owner: Self.writingOwner(db, id: writing.id), moduleID: destination
                    ) {
                        heldItems.append(HeldItem(key: writing.id, title: writing.title, holder: holder))
                    }
                    leftOut = true
                    return nil
                }
                broughtIn = true
                if forSync && writing.id.isEmpty { answered.insert(LampExactID(saved.id)) }
                return saved
            }
            if var local = try storedWriting(db, moduleID: destination, id: devotional.id) {
                // Fill missing fields before deciding. A difference in the
                // other field can still require a conflict or a newer copy.
                let fillBlocks = local.contentJSON == nil && devotional.contentJSON != nil
                let enrich = (fillBlocks || local.mediaJSON == nil && devotional.mediaJSON != nil)
                    && local.differingAuthoredFields(from: devotional).isEmpty
                if enrich {
                    local.mediaJSON = local.mediaJSON ?? devotional.mediaJSON
                    if fillBlocks {
                        // The blocks can rely on a field the plain copy omitted.
                        local = local.withBody(
                            content: local.content, contentJSON: devotional.contentJSON, footnotes: devotional.footnotes
                        )
                    }
                    if !forSync { return try saveImported(local) }
                }
                let comparison = Self.compareWriting(local, devotional)
                let sameContent = comparison.sameContent
                let localTime = local.lastModified.map { Int($0.timeIntervalSince1970) }
                let remoteTime = devotional.lastModified.map { Int($0.timeIntervalSince1970) }
                let decision = LampSyncMerge.decide(
                    localModified: localTime, incomingModified: remoteTime, sameContent: sameContent
                )
                // On a sync run, keep this device's copy and set the other
                // aside: one writing two devices disagree about is not a
                // reason to stop a library syncing, and the person is the
                // only one who can say which version they meant. An import
                // they asked for still stops and says so, because there is
                // someone right there to tell.
                let waits = try forSync && LampWaitingWritings.holds(db, local.id)
                let outcome = LampSyncMerge.importOutcome(
                    decision, forSync: forSync, neverSent: waits && !sameContent
                )
                if forSync && !LampSyncMerge.fileAnswers(
                    outcome, localModified: localTime, incomingModified: remoteTime, sameContent: sameContent
                ) { answered.remove(key) }
                if waits && sameContent { try endWaiting(db, [LampExactID(local.id)]) }
                switch outcome {
                case .stop:
                    throw LampLibraryError.importConflict("Your writing “\(local.title)”")
                case .setAside, .keepLocal:
                    if outcome == .setAside, try Self.stashConflict(db, devotional: devotional) { leftOut = true }
                    if outcome == .keepLocal, sameContent {
                        try unmet?.takeIn(db, .devotional, local.id, writingModule: destination)
                    }
                    // Removing a repeat when equal writings meet is no edit.
                    // Keep the local second just as for a missing picture list.
                    if enrich || (outcome == .keepLocal && comparison.sameCore
                        && local.footnotes != nil && local.effectiveFootnotes == nil) {
                        return try saveImported(local)
                    }
                    if deleted { try Self.recordPresence(db, .devotional, local.id) }
                    return nil
                case .takeIncoming:
                    if forSync, let localTime, let remoteTime {
                        try Self.dropStaleConflict(
                            db, kind: .devotional, itemKey: devotional.id, sameAsLive: sameContent,
                            liveModified: localTime, incomingModified: remoteTime
                        )
                    }
                }
            }
            let saved = try saveImported(devotional)
            if let saved { try unmet?.takeIn(db, .devotional, saved.id, writingModule: destination) }
            return saved
        }
        if broughtIn { try LampLocalChanges.broughtIn(db) }
        var beyond = RowOffers()
        if forSync {
            let rows = try Row.fetchCursor(db, sql: """
                SELECT w.id, w.last_modified, l.present_since FROM personal_devotionals w
                LEFT JOIN personal_sync_ledger l ON l.kind = 'devotional' AND l.item_key = w.id
                WHERE module_id = ? ORDER BY w.id
                """, arguments: [destination])
            while let row = try rows.next() {
                let id: String = row["id"]
                guard !answered.contains(LampExactID(id)) else { continue }
                try beyond.add(.devotional, key: id, second: row["last_modified"], presence: row["present_since"])
            }
        }
        return (WritingImportResult(imported: imported, heldItems: heldItems), beyond.offers, leftOut)
    }

    /// One of the person's writings, by id.
    public func personalDevotional(id: String) throws -> LampDevotional? {
        try storedWriting(moduleID: LampPersonalModule.writing.id, id: id)
    }

    func storedWriting(moduleID: String, id: String) throws -> LampDevotional? {
        try openUserDatabase().read { try storedWriting($0, moduleID: moduleID, id: id) }
    }

    private func storedWriting(_ db: Database, moduleID: String, id: String) throws -> LampDevotional? {
        guard let name = try Self.writingModuleName(db, id: moduleID) else { return nil }
        return try Row.fetchOne(db, sql: "SELECT * FROM personal_devotionals WHERE module_id = ? AND id = ?",
                                arguments: [moduleID, id]).map { makePersonalDevotional($0, moduleName: name) }
    }

    /// What the deletion ledger says of a writing, if anything, or a deletion
    /// made here that is set aside.
    public func writingDeletion(id: String) throws -> LampPersonalDeletionLedger.Entry? {
        try openUserDatabase().read { try Self.deletion($0, .devotional, id, includingAside: true) }
    }

    /// `includingAside` counts this device's own deletions of items the
    /// server the ledger is turned to never had from it.
    private static func deletion(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, includingAside: Bool
    ) throws -> LampPersonalDeletionLedger.Entry? {
        let entry = try LampPersonalLedgerStore.entry(db, kind, key)
        guard includingAside, let own = try LampSyncDeletionMarks.ownAside(db, kind, key).entry(kind, key)
        else { return entry }
        return entry?.merged(with: own) ?? own
    }

    private static func compareWriting(
        _ local: LampDevotional, _ incoming: LampDevotional
    ) -> (sameCore: Bool, sameContent: Bool) {
        let sameCore = local.differingAuthoredFields(from: incoming).isEmpty
        let sameContent = sameCore
            && (!LampPersonalWritingFile.hasBlocks(incoming.contentJSON, beyond: incoming.content)
                || LampSyncJSONComparison.sameValue(local.contentJSON, incoming.contentJSON))
            && (incoming.mediaJSON == nil || LampSyncJSONComparison.sameValue(local.mediaJSON, incoming.mediaJSON)
                || LampSyncJSONComparison.sameValue(listAsSent(local), listAsSent(incoming)))
        return (sameCore, sameContent)
    }

    /// The writing's list of pictures as it goes out: with an entry for each
    /// of its links, which the stored list can lack.
    private static func listAsSent(_ writing: LampDevotional) -> String? {
        (try? LampPersonalWritingFile.rowAsWritten(for: writing).mediaJSON) ?? writing.mediaJSON
    }

    // MARK: - Sync conflicts

    /// Carry over disagreements already awaiting a choice, regardless of the
    /// current timestamps. Each personal item key appears once, classified
    /// by its last copy in archive order. Items held by another module
    /// are reported in skippedIDs, separate from missing items.
    public func setAsideSyncConflicts(
        from url: URL
    ) throws -> (setAside: [String], notHeld: [String], alreadyMatching: [String], skippedIDs: [String]) {
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        return try readStudyArchive(at: url, fallbackModuleID: url.deletingPathExtension().lastPathComponent) {
            archive, databaseURL, tables, declared, moduleID in
            switch try Self.editableFileKind(tables, declared: declared) {
            case .notes:
                let (notes, carriesMedia) = try archivedNotes(archive, databaseURL: databaseURL, moduleID: moduleID)
                let canonical = LampSyncModuleFiles.canonicalIdentity(moduleID, isNotes: true)
                let destination = canonical == LampSyncLocalDeletion.notesCollectionID ? LampPersonalModule.notes.id : moduleID
                return try setAside(notes, key: { Self.noteID(moduleID: destination, reference: $0.reference) }) { db, note, id in
                    guard let pair = try Self.importedNote(
                        db, note, id: id, destination: destination, carriesMedia: carriesMedia
                    ) else { return .skipped }
                    guard pair.existingTimestamp != nil else { return .notHeld }
                    guard !pair.sameContent else { return .alreadyMatching }
                    try Self.stashConflict(db, note: pair.incoming)
                    return .setAside
                }
            case .devotional:
                let collection = moduleID == LampSyncLocalDeletion.writingCollectionID
                    || moduleID == LampSyncFolderLayout.FormatThree.writingCollectionID
                let destination = collection ? LampPersonalModule.writing.id : moduleID
                // My Writing imports older files regardless of the ID stored on each row.
                if destination != LampPersonalModule.writing.id {
                    try LampPortableModuleInspector.validateOwnership(
                        databaseURL: databaseURL, expectedID: moduleID, kind: .devotional, verifyIntegrity: false
                    )
                }
                let writings = try devotionalsFromDatabase(at: databaseURL, destination: destination)
                return try setAside(writings, key: { $0.id }) { db, writing, id in
                    if try Self.heldElsewhere(db, id: id, owner: Self.writingOwner(db, id: id), moduleID: destination) != nil {
                        return .skipped
                    }
                    guard let local = try storedWriting(db, moduleID: destination, id: id) else { return .notHeld }
                    guard !Self.compareWriting(local, writing).sameContent else {
                        return .alreadyMatching
                    }
                    try Self.stashConflict(db, devotional: writing)
                    return .setAside
                }
            default:
                throw LampLibraryError.unsupportedModuleSchema
            }
        }
    }

    private enum HandInResult { case setAside, notHeld, alreadyMatching, skipped }

    private func setAside<Item>(
        _ items: [Item], key: (Item) -> String, stashIfHeld: (Database, Item, String) throws -> HandInResult
    ) throws -> (setAside: [String], notHeld: [String], alreadyMatching: [String], skippedIDs: [String]) {
        try openUserDatabase().write { db in
            var setAside: [String] = []
            var notHeld: [String] = []
            var alreadyMatching: [String] = []
            var skippedIDs: [String] = []
            // Notes arrive ordered by verse then ID. Skip earlier copies
            // before writing, since the last may already match the live row.
            for (index, item) in items.enumerated() {
                let id = key(item)
                if index + 1 < items.count, LampExactID(key(items[index + 1])) == LampExactID(id) { continue }
                switch try stashIfHeld(db, item, id) {
                case .setAside: setAside.append(id)
                case .notHeld: notHeld.append(id)
                case .alreadyMatching: alreadyMatching.append(id)
                case .skipped: skippedIDs.append(id)
                }
            }
            return (setAside, notHeld, alreadyMatching, skippedIDs)
        }
    }

    /// Conflicts still waiting for someone to choose a version.
    ///
    /// Compares the live row on this device with the copy set aside.
    /// This sweep drops conflicts with a missing row or unreadable payload
    /// and pairs whose contents agree by the merge comparison, even when
    /// the save times differ.
    public func pendingSyncConflicts() throws -> [LampSyncConflict] {
        try sweepSyncConflicts(kind: nil)
    }

    /// Writes once to remove this kind's settled pairs and conflicts with
    /// a missing local copy or unreadable payload. Returns the remaining
    /// pairs in detection order.
    /// Call before showing conflicts. Note deletions clear their own conflicts
    /// in the same write, so a verse can be reused without a sweep.
    @discardableResult
    public func sweepStaleSyncConflicts(kind: LampSyncConflict.Kind) throws -> [LampSyncConflict] {
        try sweepSyncConflicts(kind: kind)
    }

    private func sweepSyncConflicts(kind: LampSyncConflict.Kind?) throws -> [LampSyncConflict] {
        try openUserDatabase().write { db in
            var conflicts: [LampSyncConflict] = []
            for row in try syncConflictRows(db, kind: kind) {
                if let conflict = try pendingSyncConflictPair(db, row: row)?.conflict {
                    conflicts.append(conflict)
                } else {
                    let rawKind: String = row["kind"]
                    let itemKey: String = row["id"]
                    try db.execute(
                        sql: "DELETE FROM sync_conflicts WHERE kind = ? AND id = ?",
                        arguments: [rawKind, itemKey]
                    )
                }
            }
            return conflicts
        }
    }

    /// Reads this kind's disagreements in detection order. Hides stale and
    /// settled pairs without deleting anything.
    public func pendingSyncConflicts(kind: LampSyncConflict.Kind) throws -> [LampSyncConflict] {
        try openUserDatabase().read { db in
            try syncConflictRows(db, kind: kind).compactMap { try pendingSyncConflictPair(db, row: $0)?.conflict }
        }
    }

    private func syncConflictRows(_ db: Database, kind: LampSyncConflict.Kind?) throws -> [Row] {
        let select = "SELECT kind, id, detected, payload_json FROM sync_conflicts"
        if let kind {
            return try Row.fetchAll(db, sql: select + " WHERE kind = ? ORDER BY detected", arguments: [kind.rawValue])
        }
        return try Row.fetchAll(db, sql: select + " ORDER BY detected")
    }

    /// Build the previews and the copies a click will match from one snapshot.
    public func pendingSyncConflictPairs(kind: LampSyncConflict.Kind? = nil) throws
        -> [(conflict: LampSyncConflict, copies: LampSyncConflictCopies)] {
        try openUserDatabase().read { db in
            try syncConflictRows(db, kind: kind).compactMap { try pendingSyncConflictPair(db, row: $0) }
        }
    }

    private func pendingSyncConflictPair(_ db: Database, row: Row) throws
        -> (conflict: LampSyncConflict, copies: LampSyncConflictCopies)? {
        let itemKey: String = row["id"]
        let detectedTimestamp: Int = row["detected"]
        let detected = Date(timeIntervalSince1970: TimeInterval(detectedTimestamp))
        guard let copies = try conflictCopies(
            db, kind: row["kind"], itemKey: itemKey, payload: row["payload_json"]
        ) else { return nil }
        let conflict = switch copies {
        case .devotional(let local, let incoming):
            devotionalConflict(local, incoming, itemKey: itemKey, detected: detected)
        case .note(let local, let incoming):
            noteConflict(local, incoming, itemKey: itemKey, detected: detected)
        }
        return (conflict, copies)
    }

    /// Read both sides in one snapshot. Returns nil if either copy is
    /// missing or the copies now agree by the merge comparison.
    public func syncConflictCopies(id: String) throws -> LampSyncConflictCopies? {
        guard let (kind, key) = LampSyncConflict.parse(id: id) else { return nil }
        return try openUserDatabase().read { db in
            guard let payload = try String.fetchOne(
                db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = ? AND id = ?",
                arguments: [kind.rawValue, key]
            ) else { return nil }
            return try conflictCopies(db, kind: kind.rawValue, itemKey: key, payload: payload)
        }
    }

    private func conflictCopies(
        _ db: Database, kind: String, itemKey: String, payload: String
    ) throws -> LampSyncConflictCopies? {
        switch LampSyncConflict.Kind(rawValue: kind) {
        case .devotional:
            guard let incoming = LampSyncConflictPayload.devotional(from: payload),
                  let local = try storedWriting(db, moduleID: incoming.moduleID, id: itemKey) else { return nil }
            guard !Self.compareWriting(local, incoming).sameContent else { return nil }
            return .devotional(thisDevice: local, otherDevice: incoming)
        case .note:
            guard let incoming = LampSyncConflictPayload.note(from: payload),
                  let row = try Row.fetchOne(db, sql: "SELECT * FROM personal_notes WHERE id = ?",
                                             arguments: [itemKey]) else { return nil }
            guard try !Self.compareNote(row, incoming).sameContent else { return nil }
            return .note(thisDevice: makeVerseNote(row), otherDevice: incoming)
        case nil:
            return nil
        }
    }

    private func devotionalConflict(
        _ local: LampDevotional, _ incoming: LampDevotional, itemKey: String, detected: Date
    ) -> LampSyncConflict {
        return LampSyncConflict(
            id: LampSyncConflict.identifier(kind: .devotional, itemKey: itemKey),
            kind: .devotional,
            itemKey: itemKey,
            title: local.title,
            thisDeviceModified: local.lastModified,
            otherDeviceModified: incoming.lastModified,
            thisDevicePreview: LampSyncConflictPreview.text(local.content),
            otherDevicePreview: LampSyncConflictPreview.text(incoming.content),
            differences: LampSyncConflict.differences(between: local, and: incoming),
            detected: detected
        )
    }

    /// A note is named by the verse it is attached to when it has no title of
    /// its own, which most notes do not.
    private func noteConflict(
        _ local: LampVerseNote, _ incoming: LampVerseNote, itemKey: String, detected: Date
    ) -> LampSyncConflict {
        // A chapter introduction is filed at verse zero, which has no verse to
        // name; it belongs to the chapter.
        let parts = LampBibleReferenceFormatter.components(of: local.reference)
        let reference = parts.verse == 0
            ? "\(LampBibleReferenceFormatter.bookName(parts.book)) \(parts.chapter)"
            : LampBibleReferenceFormatter.describeRange(
                from: local.reference, to: local.reference
            )
        let title = local.title?.nilIfBlank ?? incoming.title?.nilIfBlank
        return LampSyncConflict(
            id: LampSyncConflict.identifier(kind: .note, itemKey: itemKey),
            kind: .note,
            itemKey: itemKey,
            title: title ?? reference,
            subtitle: title == nil ? nil : reference,
            thisDeviceModified: local.lastModified,
            otherDeviceModified: incoming.lastModified,
            thisDevicePreview: LampSyncConflictPreview.text(local.content),
            otherDevicePreview: LampSyncConflictPreview.text(incoming.content),
            differences: LampSyncConflict.differences(between: local, and: incoming),
            detected: detected
        )
    }

    /// An unmatched choice uses whatever copies are current when called.
    /// For a choice from a list, match the copies shown to the reader.
    ///
    /// The kept version is stamped later than both copies, so the next sync
    /// publishes it as the newer one and no other device raises this same
    /// equal-time disagreement again.
    @discardableResult
    public func resolveSyncConflict(
        id: String,
        keeping side: LampSyncConflict.Side
    ) throws -> LampSyncConflictResolution? {
        guard let (kind, itemKey) = LampSyncConflict.parse(id: id) else { return nil }
        let queue = try openUserDatabase()
        let payload = try queue.read { db in
            try Row.fetchOne(
                db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = ? AND id = ?",
                arguments: [kind.rawValue, itemKey]
            ).map { $0["payload_json"] as String }
        }
        guard let payload else { return nil }
        let resolution: LampSyncConflictResolution? = switch kind {
        case .devotional:
            try resolveDevotionalConflict(itemKey: itemKey, payload: payload, keeping: side)
        case .note:
            try resolveNoteConflict(itemKey: itemKey, payload: payload, keeping: side)
        }
        guard let resolution else { return nil }
        try discardSyncConflict(id: id)
        return resolution
    }

    /// Saves the merge after both copies and clears the conflict in one write,
    /// or returns nil if either copy changed or disappeared.
    /// A blank merge throws and leaves both copies untouched. To keep neither
    /// copy, use `resolveNoteConflictByDeleting(id:matching:)`.
    @discardableResult
    public func resolveNoteConflict(
        id: String, matching copies: LampSyncConflictCopies, saving edit: VerseNoteEdit
    ) throws -> LampVerseNote? {
        try withMatchedNoteConflict(id: id, matching: copies) { db, here, after in
            guard !edit.isEmpty else {
                throw LampLibraryError.invalidPersonalContent(
                    "A merged note cannot be blank. Delete the note to keep neither copy."
                )
            }
            let note = edit.note(id: here.id, moduleID: here.moduleID, reference: here.reference, existing: here)
            return try writeVerseNote(db, note, preserveLastModified: false, datedAfter: after)
        }
    }

    /// Use when the reader keeps neither copy or the chosen copy is blank.
    /// Deletes the note, records its deletion after both copies and clears the
    /// conflict in one write. Throws if no stamp can follow both copies.
    /// Returns false if the pair is stale. If the local note is gone, clears
    /// only its conflict without recording another deletion, and also returns
    /// false. Either way, read the conflicts again. For a whole kind, use
    /// `sweepStaleSyncConflicts(kind:)`.
    @discardableResult
    public func resolveNoteConflictByDeleting(
        id: String, matching copies: LampSyncConflictCopies
    ) throws -> Bool {
        let deletion = try withMatchedNoteConflict(id: id, matching: copies, clearIfMissing: true) { db, here, after in
            // A local presence can date only this device's copy. The incoming
            // copy may have been saved anywhere in its second.
            let floor = LampPersonalSaveStamp.startOfSecond(after: Int64(after))
            guard floor <= LampPersonalSaveStamp.latest else {
                throw LampLibraryError.invalidPersonalContent(
                    "One copy has a change time Lamp can\u{2019}t date a choice after, so nothing was changed."
                )
            }
            return try deleteVerseNote(db, id: here.id, expectedModuleID: nil, now: max(Self.nowMilliseconds(), floor))
        }
        guard let owner = deletion else { return false }
        // The owner is nil when other notes still use the folder.
        if let owner { removeNoteMedia(owner: owner) }
        return true
    }

    private func withMatchedNoteConflict<Result>(
        id: String, matching copies: LampSyncConflictCopies, clearIfMissing: Bool = false,
        apply: (Database, LampVerseNote, _ datedAfter: Int) throws -> Result
    ) throws -> Result? {
        guard let (kind, key) = LampSyncConflict.parse(id: id), kind == .note,
              case .note(let local, let incoming) = copies,
              LampExactID.same(key, local.id), LampExactID.same(key, incoming.id) else { return nil }
        return try openUserDatabase().write { db in
            guard let payload = try String.fetchOne(
                db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = 'note' AND id = ?",
                arguments: [key]
            ) else { return nil }
            let result: Result?
            if case .note(let here, let there) = try conflictCopies(
                db, kind: kind.rawValue, itemKey: key, payload: payload
            ) {
                guard Self.sameNoteCopy(here, local), Self.sameNoteCopy(there, incoming) else { return nil }
                let after = max(Self.wholeSecond(here.lastModified), Self.wholeSecond(there.lastModified))
                result = try apply(db, here, after)
            } else {
                // A settled pair or unreadable payload can also hide a live note.
                guard clearIfMissing,
                      try Row.fetchOne(db, sql: Self.noteSecondStatement, arguments: [key]) == nil else { return nil }
                result = nil
            }
            try db.execute(sql: "DELETE FROM sync_conflicts WHERE kind = 'note' AND id = ?", arguments: [key])
            return result
        }
    }

    // A second incoming copy can replace the first under the same key and timestamp.
    private static func sameNoteCopy(_ a: LampVerseNote, _ b: LampVerseNote) -> Bool {
        a.lastModified == b.lastModified && a.reference == b.reference
            && LampExactID.same(a.id, b.id) && LampExactID.same(a.moduleID, b.moduleID)
            && LampExactID.same(a.title, b.title) && LampExactID.same(a.content, b.content)
            && LampExactID.same(a.mediaJSON, b.mediaJSON) && a.verseReferences == b.verseReferences
            && sameFootnotes(a.footnotes, b.footnotes)
    }

    private static func sameFootnotes(_ a: [LampVerseFootnote], _ b: [LampVerseFootnote]) -> Bool {
        a.elementsEqual(b) {
            LampExactID.same($0.id, $1.id) && LampExactID.same($0.kind, $1.kind)
                && LampExactID.same($0.content, $1.content)
        }
    }

    /// A replacement can carry the same second, even the same preview.
    /// A collection rename alone does not change a writing.
    static func sameWritingCopy(_ first: LampDevotional?, _ second: LampDevotional?) -> Bool {
        guard let a = first, let b = second else { return first == nil && second == nil }
        return LampExactID.same(a.id, b.id) && LampExactID.same(a.moduleID, b.moduleID)
            && a.created == b.created && a.lastModified == b.lastModified && a.isEditable == b.isEditable
            && LampExactID.same(a.title, b.title) && LampExactID.same(a.subtitle, b.subtitle)
            && LampExactID.same(a.author, b.author) && LampExactID.same(a.date, b.date)
            && a.tags.elementsEqual(b.tags) { LampExactID.same($0, $1) }
            && LampExactID.same(a.category, b.category) && LampExactID.same(a.seriesName, b.seriesName)
            && a.seriesOrder == b.seriesOrder && a.keyScriptures.elementsEqual(b.keyScriptures) {
                $0 == $1 && LampExactID.same($0.text, $1.text)
            }
            && LampExactID.same(a.summary, b.summary) && LampExactID.same(a.content, b.content)
            && LampExactID.same(a.contentJSON, b.contentJSON) && LampExactID.same(a.footnotes, b.footnotes)
            && LampExactID.same(a.mediaJSON, b.mediaJSON)
    }

    private func withMatchedWritingConflict<Result>(
        id: String, matching copies: LampSyncConflictCopies, clearIfMissing: Bool = true,
        apply: (Database, LampDevotional, LampDevotional, _ datedAfter: Int?) throws -> Result
    ) throws -> Result? {
        guard let (kind, key) = LampSyncConflict.parse(id: id), kind == .devotional,
              case .devotional(let local, let incoming) = copies,
              LampExactID.same(key, local.id), LampExactID.same(key, incoming.id) else { return nil }
        return try openUserDatabase().write { db in
            guard let payload = try String.fetchOne(
                db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = ? AND id = ?",
                arguments: [kind.rawValue, key]
            ) else { return nil }
            let result: Result?
            if case .devotional(let here, let there) = try conflictCopies(
                db, kind: kind.rawValue, itemKey: key, payload: payload
            ) {
                guard Self.sameWritingCopy(here, local), Self.sameWritingCopy(there, incoming) else { return nil }
                let after = [here.lastModified, there.lastModified].compactMap { $0.map(Self.wholeSecond) }.max()
                result = try apply(db, here, there, after)
            } else {
                // Agreement or an unreadable payload can also hide a live writing.
                guard clearIfMissing, try Self.writingOwner(db, id: key) == nil else { return nil }
                result = nil
            }
            try Self.discardSyncConflict(db, kind: kind, itemKey: key)
            return result
        }
    }

    private func keepWriting(_ chosen: LampDevotional, after: Int?, in db: Database) throws -> LampDevotional {
        guard case .written(_, let stored?) = try writePersonalDevotional(
            chosen, preserveLastModified: false, condition: nil, mustBeStored: true,
            datedAfter: after, importingIn: db
        ) else { throw LampLibraryError.invalidPersonalContent(Self.otherWritingModule) }
        return stored
    }

    /// A stale choice returns nil. A deleted writing leaves only its pair to clear.
    @discardableResult
    public func resolveWritingConflict(
        id: String, matching copies: LampSyncConflictCopies, keeping side: LampSyncConflict.Side
    ) throws -> LampDevotional? {
        try withMatchedWritingConflict(id: id, matching: copies) { db, here, there, after in
            try keepWriting(side == .thisDevice ? here : there, after: after, in: db)
        }
    }

    /// Keep this device's writing and give the other copy its own ID and pictures.
    public func resolveWritingConflictKeepingBoth(
        id: String, matching copies: LampSyncConflictCopies, otherTitled title: String
    ) throws -> (kept: LampDevotional, copy: LampDevotional)? {
        guard case .devotional(_, let other) = copies else { return nil }
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let files = LampRescueFiles(root: rootURL, staging: importStagingURL)
        defer { files.discardUncommittedCopies() }
        // Stage outside SQLite, but report a missing picture only if the pair still matches.
        let staged = Result {
            try LampModuleRescue.copyWriting(other, using: files, moduleID: other.moduleID, title: title)
        }
        let result = try withMatchedWritingConflict(id: id, matching: copies) { db, here, _, after in
            let recovery = try staged.get()
            guard !recovery.droppedPictures else {
                throw LampLibraryError.invalidPersonalContent(
                    "A picture in the other copy hasn't arrived on this device yet. Sync, then try again."
                )
            }
            let kept = try keepWriting(here, after: after, in: db)
            guard case .written(_, let copy?) = try writePersonalDevotional(
                recovery.writing, preserveLastModified: false, condition: .some(nil), importingIn: db
            ) else { throw LampLibraryError.invalidPersonalContent(Self.otherWritingModule) }
            return (kept, copy)
        }
        if result != nil { files.commit() }
        return result
    }

    /// Dismiss only the pair that was shown, without dating or changing either item.
    @discardableResult
    public func discardSyncConflict(id: String, matching copies: LampSyncConflictCopies) throws -> Bool {
        switch copies {
        case .note:
            return try withMatchedNoteConflict(id: id, matching: copies) { _, _, _ in true } ?? false
        case .devotional:
            return try withMatchedWritingConflict(id: id, matching: copies, clearIfMissing: false) {
                _, _, _, _ in true
            } ?? false
        }
    }

    private func resolveDevotionalConflict(
        itemKey: String,
        payload: String,
        keeping side: LampSyncConflict.Side
    ) throws -> LampSyncConflictResolution? {
        guard let incoming = LampSyncConflictPayload.devotional(from: payload) else { return nil }
        let local = try storedWriting(moduleID: incoming.moduleID, id: itemKey)
        let chosen: LampDevotional? = switch side {
        case .thisDevice: local
        case .otherDevice: incoming
        }
        guard let chosen else { return nil }
        // Saved as an edit made here is: dated after both copies and any
        // deletion, and recorded present at that time. Dated a second ahead
        // with no presence, as before, a deletion made just after the choice
        // on another device was outranked by it.
        let seconds = [local?.lastModified, incoming.lastModified].compactMap { $0.map(Self.wholeSecond) }
        guard case .written(let saved, _) = try writePersonalDevotional(
            chosen, preserveLastModified: false, condition: nil, datedAfter: seconds.max()
        ) else { preconditionFailure("a choice is saved over whatever is stored") }
        return .devotional(saved)
    }

    private func resolveNoteConflict(
        itemKey: String,
        payload: String,
        keeping side: LampSyncConflict.Side
    ) throws -> LampSyncConflictResolution? {
        guard let incoming = LampSyncConflictPayload.note(from: payload) else { return nil }
        let queue = try openUserDatabase()
        let local = try queue.read { db in
            try Row.fetchOne(
                db, sql: "SELECT * FROM personal_notes WHERE id = ?",
                arguments: [itemKey]
            )
        }.map(makeVerseNote)
        let chosen: LampVerseNote? = switch side {
        case .thisDevice: local
        case .otherDevice: incoming
        }
        guard let chosen else { return nil }
        // Saved as an edit made here is: dated after both copies and any
        // deletion, and recorded present at that time. Dated a second ahead
        // with presence at the clock, as before, a deletion made just after
        // the choice on another device lost to it.
        let seconds = [local?.lastModified, incoming.lastModified].compactMap { $0.map(Self.wholeSecond) }
        return .note(try writeVerseNote(chosen, preserveLastModified: false, datedAfter: seconds.max()))
    }

    /// Where a note sits, as a person names it: a verse, or for verse 0, the
    /// chapter its introduction opens.
    private static func notePlace(_ reference: Int) -> String {
        let (book, chapter, verse) = LampBibleReferenceFormatter.components(of: reference)
        let name = LampBibleReferenceFormatter.bookName(book)
        return verse == 0 ? "\(name) \(chapter)" : "\(name) \(chapter):\(verse)"
    }

    /// Forget a conflict without choosing, leaving this device's copy as it is.
    public func discardSyncConflict(id: String) throws {
        guard let (kind, itemKey) = LampSyncConflict.parse(id: id) else { return }
        let queue = try openUserDatabase()
        try queue.write { db in
            try Self.discardSyncConflict(db, kind: kind, itemKey: itemKey)
        }
    }

    private static func discardSyncConflict(_ db: Database, kind: LampSyncConflict.Kind, itemKey: String) throws {
        try db.execute(
            sql: "DELETE FROM sync_conflicts WHERE kind = ? AND id = ?",
            arguments: [kind.rawValue, itemKey]
        )
    }

    private static func dropStaleConflict(
        _ db: Database, kind: LampSyncConflict.Kind, itemKey: String,
        sameAsLive: Bool, liveModified: Int, incomingModified: Int
    ) throws {
        guard sameAsLive, let payload = try String.fetchOne(
            db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = ? AND id = ?",
            arguments: [kind.rawValue, itemKey]
        ) else { return }
        // Leave unreadable copies to the sweep. A note's display fallback
        // of zero for a missing date is no evidence of a tie.
        struct Stamp: Decodable { let lastModified: Int }
        guard let stamp = try? JSONDecoder().decode(Stamp.self, from: Data(payload.utf8)) else { return }
        switch kind {
        case .note: guard LampSyncConflictPayload.note(from: payload) != nil else { return }
        case .devotional: guard LampSyncConflictPayload.devotional(from: payload) != nil else { return }
        }
        if LampSyncMerge.staleSetAside(
            sameAsLive: sameAsLive, liveModified: liveModified, stashedModified: stamp.lastModified,
            incomingModified: incomingModified
        ) {
            try discardSyncConflict(db, kind: kind, itemKey: itemKey)
        }
    }

    /// Set the incoming copy aside, whole, so a choice made days later still
    /// has something to choose from. True where it took the place of another
    /// copy, in other words, that was waiting for that choice.
    @discardableResult
    private static func stashConflict(_ db: Database, devotional: LampDevotional) throws -> Bool {
        try stashConflict(db, kind: .devotional, itemKey: devotional.id,
                          payload: LampSyncConflictPayload.encode(devotional))
    }

    @discardableResult
    private static func stashConflict(_ db: Database, note: LampVerseNote) throws -> Bool {
        try stashConflict(db, kind: .note, itemKey: note.id,
                          payload: LampSyncConflictPayload.encode(note))
    }

    private static func stashConflict(
        _ db: Database,
        kind: LampSyncConflict.Kind,
        itemKey: String,
        payload: String
    ) throws -> Bool {
        let earlier = try String.fetchOne(
            db, sql: "SELECT payload_json FROM sync_conflicts WHERE kind = ? AND id = ?", arguments: [kind.rawValue, itemKey]
        )
        try db.execute(sql: """
            INSERT INTO sync_conflicts (kind, id, detected, payload_json)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(kind, id) DO UPDATE SET
                detected = excluded.detected,
                payload_json = excluded.payload_json
            """, arguments: [
                kind.rawValue,
                itemKey,
                Int(Date().timeIntervalSince1970),
                payload,
            ]
        )
        return earlier.map { !LampSyncJSONComparison.sameValue($0, payload) } ?? false
    }

    public func storePersonalDevotionalMedia(
        from sourceURL: URL,
        devotionalID: String
    ) throws -> URL {
        try storePersonalMedia(from: sourceURL, scope: .devotional, ownerID: devotionalID)
    }

    /// Copies a file into the library as one owner's media, under a name of
    /// its own, and says where it went.
    ///
    /// The scope decides the folder — a writing's media and a note's sit
    /// apart — and the name is made safe and made unique, so attaching two
    /// files called `photo.png` keeps both.
    public func storePersonalMedia(
        from sourceURL: URL,
        scope: LampMediaScope,
        ownerID: String
    ) throws -> URL {
        try validateIdentifier(ownerID)
        let access = LampSecurityScope(sourceURL)
        defer { access.end() }
        guard let destinationDirectory = LampPortableDevotionalMedia.folderURL(
            rootURL: rootURL, scope: scope, ownerID: ownerID
        ) else {
            throw LampLibraryError.unsafeModuleIdentifier(ownerID)
        }
        let sourceName = sourceURL.deletingPathExtension().lastPathComponent
        let safeName = sourceName
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
        let filename = "\(safeName.isEmpty ? "attachment" : safeName)-\(UUID().uuidString.prefix(8))"
            + (sourceURL.pathExtension.isEmpty ? "" : ".\(sourceURL.pathExtension.lowercased())")
        let destinationURL = destinationDirectory.appendingPathComponent(filename)
        if scope == .devotional { LampWritingImportHolds.hold(ownerID, file: filename, in: rootURL) }
        try Self.placePersonalMedia(at: destinationURL, in: rootURL, fileManager: fileManager, replacing: false) {
            try fileManager.copyItem(at: sourceURL, to: $0)
        }
        return destinationURL
    }

    // A plus cannot occur in an owner ID. Older builds staged a bare
    // file with a dash, which can also be the name of a real owner folder.
    private static func isAttachmentStage(_ url: URL, using fm: FileManager) throws -> Bool {
        let name = url.lastPathComponent
        guard name.hasPrefix(".attachment+") || name.hasPrefix(".attachment-"),
              UUID(uuidString: String(name.dropFirst(".attachment+".count))) != nil else { return false }
        if name.hasPrefix(".attachment+") { return true }
        return try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
    }

    private func clearStaleAttachments(before cutoff: Date) {
        for scope in LampMediaScope.allCases {
            let parent = rootURL.appendingPathComponent("Media/\(scope.folder)", isDirectory: true)
            guard LampSyncLocalWork.isReachedWithoutALink(parent, from: rootURL.standardizedFileURL, fileManager: fileManager)
            else { continue }
            for name in (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? [] {
                let item = parent.appendingPathComponent(name)
                guard (try? Self.isAttachmentStage(item, using: fileManager)) == true,
                      let attributes = try? fileManager.attributesOfItem(atPath: item.path),
                      let date = attributes[.modificationDate] as? Date, date < cutoff else { continue }
                if attributes[.type] as? FileAttributeType == .typeDirectory {
                    LampExclusivePlacement.unlock(item.appendingPathComponent("file"))
                } else {
                    LampExclusivePlacement.unlock(item)
                }
                try? fileManager.removeItem(at: item)
            }
        }
    }

    // Never wait for a provider under the module lock. Stage outside every
    // owner folder, even when a sweep is about to remove the entire folder.
    static func placePersonalMedia(
        at destination: URL, in root: URL, fileManager: FileManager = .default,
        replacing: Bool, stage: (URL) throws -> Void
    ) throws {
        let folder = destination.deletingLastPathComponent()
        // Age the fresh directory, never the copied photo. Stay on the
        // media volume even when the library root lives on another disk.
        let staging = folder.deletingLastPathComponent()
            .appendingPathComponent(".attachment+\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        let staged = staging.appendingPathComponent("file")
        defer { try? fileManager.removeItem(at: staging) }
        try stage(staged)
        // Finder's Locked flag, and an access list that denies deletion,
        // travel with the copy and prevent rename.
        LampExclusivePlacement.unlock(staged)
        try Task.checkCancellation()
        let lock = try lockModuleIDs(at: root, using: fileManager)
        defer { lock.unlock() }
        try Task.checkCancellation()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        if replacing {
            try Self.replace(destination, withFileAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: destination)
        }
    }

    public func quizModules(planID: String? = nil) throws -> [LampQuizModule] {
        let modules = try installedModules().filter { $0.kind == .quiz }
        return try modules.compactMap { module in
            let queue = try openDatabase(moduleID: module.id)
            return try queue.read { db in
                var sql = "SELECT * FROM quiz_modules WHERE id = ?"
                var arguments: StatementArguments = [module.id]
                if let planID {
                    sql += " AND plan_id = ?"
                    arguments += [planID]
                }
                guard let row = try Row.fetchOne(db, sql: sql, arguments: arguments) else {
                    return nil
                }
                let ageGroupsJSON: String = row["age_groups_json"]
                let ageGroups = ageGroupsJSON.data(using: .utf8).flatMap {
                    try? JSONDecoder().decode([LampQuizAgeGroup].self, from: $0)
                } ?? []
                let questionCount: Int? = row["questions_per_reading"]
                return LampQuizModule(
                    id: row["id"],
                    planID: row["plan_id"],
                    name: row["name"],
                    description: row["description"],
                    questionsPerReading: questionCount ?? 0,
                    ageGroups: ageGroups
                )
            }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func quizQuestions(
        moduleID: String,
        day: Int,
        startReference: Int? = nil,
        endReference: Int? = nil,
        ageGroup: String? = nil
    ) throws -> [LampQuizQuestion] {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            guard try tableNames(in: db).contains("quiz_questions") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            var conditions = ["quiz_module_id = ?", "day = ?"]
            var arguments: StatementArguments = [moduleID, day]
            if let startReference {
                conditions.append("sv = ?")
                arguments += [startReference]
            }
            if let endReference {
                conditions.append("ev = ?")
                arguments += [endReference]
            }
            if let ageGroup {
                conditions.append("age_group = ?")
                arguments += [ageGroup]
            }
            return try Row.fetchAll(db, sql: """
                SELECT * FROM quiz_questions
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY sv, ev, age_group, question_index
                """, arguments: arguments).map { row in
                    let questionJSON: String = row["question_json"]
                    let answerJSON: String = row["answer_json"]
                    let questionContent = annotatedText(fromJSONString: questionJSON)
                    let answerContent = annotatedText(fromJSONString: answerJSON)
                    let referencesJSON: String? = row["references_json"]
                    let crossReferencesJSON: String? = row["cross_references_json"]
                    let christFocused: Int = row["christ_focused"]
                    return LampQuizQuestion(
                        id: row["id"],
                        moduleID: moduleID,
                        day: row["day"],
                        startReference: row["sv"],
                        endReference: row["ev"],
                        ageGroup: row["age_group"],
                        questionIndex: row["question_index"],
                        question: questionContent.text,
                        questionAnnotations: questionContent.annotations,
                        answer: answerContent.text,
                        answerAnnotations: answerContent.annotations,
                        theme: row["theme"],
                        isChristFocused: christFocused != 0,
                        references: integerArray(fromJSONString: referencesJSON),
                        crossReferences: integerArray(fromJSONString: crossReferencesJSON)
                    )
                }
        }
    }

    /// Articles alone for a dictionary pane. Cut snippets after the merge,
    /// for at most 500 hits across all the dictionaries asked for.
    public func searchDictionaryArticles(
        query: String, moduleIDs: Set<String>? = nil, limit: Int = 100
    ) throws -> [LampModuleSearchResult] {
        let request = LampModuleSearchRequest(
            query: query, kinds: [.dictionary], moduleIDs: moduleIDs, includesDictionaryArticles: true
        )
        guard request.hasWords, limit > 0 else { return [] }
        let reads = ModuleSearchReads()
        let sources = LampModuleSearchSources<LampModuleSearchResult>(
            shape: .core,
            databases: { _ in try self.dictionaryArticleDatabases(for: request, reads: reads) },
            results: { hits, _, _, _ in hits },
            translations: { [] }, verses: nil, dictionaries: nil, plans: nil, highlights: nil
        )
        let count = min(limit, 500)
        guard let found = try LampModuleSearch.gather(request, perKind: count, from: sources) else { return [] }
        listWordsIfNeeded(request, reads)
        return try found.ranked(limit: count)
    }

    public func searchModules(
        query: String,
        kinds: Set<LampModuleKind>? = nil,
        moduleIDs: Set<String>? = nil,
        bookRange: ClosedRange<Int>? = nil,
        strongsKey: String? = nil,
        highlightColors: Set<String>? = nil,
        highlightStyles: Set<LampHighlightStyle>? = nil,
        highlightThemes: Set<LampHighlightMark>? = nil,
        listsHighlights: Bool = false,
        devotionalCriteria: LampDevotionalSearchCriteria = .init(),
        includesCommentaryFrontMatter: Bool = false,
        includesDictionaryArticles: Bool = false,
        limit: Int = 200
    ) throws -> [LampModuleSearchResult] {
        let request = LampModuleSearchRequest(
            query: query, kinds: kinds, moduleIDs: moduleIDs, bookRange: bookRange, strongsKey: strongsKey,
            highlightColors: highlightColors, highlightStyles: highlightStyles, highlightThemes: highlightThemes,
            listsHighlights: listsHighlights, devotionalCriteria: devotionalCriteria,
            includesCommentaryFrontMatter: includesCommentaryFrontMatter,
            includesDictionaryArticles: includesDictionaryArticles
        )
        return try searchModules(request, limit: limit, personalHighlightSetIDs: nil)
    }

    /// Agent searches can narrow personal highlight sets independently of
    /// module IDs. The public search uses one selection for both.
    func searchModules(
        _ request: LampModuleSearchRequest, limit: Int, personalHighlightSetIDs: Set<String>?
    ) throws -> [LampModuleSearchResult] {
        // Nothing to look for: the library isn't read.
        guard request.asksForAnything else { return [] }
        let resultLimit = min(max(limit, 1), 500)
        let reads = ModuleSearchReads()
        guard let found = try LampModuleSearch.gather(
            request, perKind: resultLimit,
            from: moduleSearchSources(for: request, reads: reads, personalHighlightSetIDs: personalHighlightSetIDs)
        ) else { return [] }
        listWordsIfNeeded(request, reads)
        return try found.ranked(limit: resultLimit)
    }

    /// The same search, at most 499 places shared among the kinds that matched
    /// (`LampModuleSearch.rankedByKind`), each kind's best, a kind's
    /// together: for a list that shows every kind that matched, rather than
    /// whichever won a merged list's ties. `limit` is the whole page, shared;
    /// a single kind asked for gets all of it.
    ///
    /// `hasMore` says a kind found more than it kept, not how many more. Each
    /// kind is asked for one past the whole page, so it says so truly even
    /// when one kind alone fills the page.
    ///
    /// `preferredTranslationID` takes Scripture from that one translation —
    /// the reader's — or, where it has no match, from the translation with
    /// the most, and names the others that matched (`translationID`,
    /// `alsoInTranslationIDs`). Searched together, every translation put the
    /// same verse on the page once each. For a page of every kind; a page of
    /// Scripture alone wants every translation, and passes nil.
    ///
    /// `includesCommentaryFrontMatter` searches each commentary's front
    /// matter too, as `searchModules` does with it: the request's flag
    /// (`LampModuleSearchRequest.includesCommentaryFrontMatter`), off unless
    /// the app can open a section.
    public func searchModulesByKind(
        query: String,
        kinds: Set<LampModuleKind>? = nil,
        moduleIDs: Set<String>? = nil,
        bookRange: ClosedRange<Int>? = nil,
        strongsKey: String? = nil,
        highlightColors: Set<String>? = nil,
        highlightStyles: Set<LampHighlightStyle>? = nil,
        highlightThemes: Set<LampHighlightMark>? = nil,
        listsHighlights: Bool = false,
        devotionalCriteria: LampDevotionalSearchCriteria = .init(),
        preferredTranslationID: String? = nil,
        includesCommentaryFrontMatter: Bool = false,
        includesDictionaryArticles: Bool = false,
        limit: Int = 200
    ) throws -> [LampModuleSearchKindResults] {
        // At most 499, so one past it fits under the 500 every kind's own
        // search caps at (searchTranslations, searchDictionaries, ...).
        let page = min(max(limit, 1), 499)
        let request = LampModuleSearchRequest(
            query: query, kinds: kinds, moduleIDs: moduleIDs, bookRange: bookRange, strongsKey: strongsKey,
            highlightColors: highlightColors, highlightStyles: highlightStyles, highlightThemes: highlightThemes,
            listsHighlights: listsHighlights, devotionalCriteria: devotionalCriteria,
            preferredTranslationID: preferredTranslationID,
            includesCommentaryFrontMatter: includesCommentaryFrontMatter,
            includesDictionaryArticles: includesDictionaryArticles
        )
        guard request.asksForAnything else { return [] }
        let reads = ModuleSearchReads()
        guard let found = try LampModuleSearch.gather(
            request, perKind: page + 1, from: moduleSearchSources(for: request, reads: reads)
        ) else { return [] }
        listWordsIfNeeded(request, reads)
        let share = try found.rankedByKind(limit: page)
        var groups: [LampModuleSearchKindResults] = []
        for result in share.results {
            if groups.last?.kind == result.kind {
                groups[groups.count - 1].results.append(result)
            } else {
                let scripture = result.kind == .translation ? share.scripture : nil
                groups.append(LampModuleSearchKindResults(
                    kind: result.kind, results: [result],
                    hasMore: share.moreIn.contains(result.kind),
                    translationID: scripture?.translationID,
                    alsoInTranslationIDs: scripture?.alsoIn ?? []
                ))
            }
        }
        return groups
    }

    /// After a search for part of a word, the words of the indexes it read
    /// are listed in the background, so the next such search asks the list
    /// (`listWordsInBackground`).
    private func listWordsIfNeeded(_ request: LampModuleSearchRequest, _ reads: ModuleSearchReads) {
        if request.parsedQuery.hasWithinWordTerms {
            listWordsInBackground(of: Set(reads.databases))
        }
    }

    /// The library's modules as a search of every kind reads them
    /// (`LampModuleSearch.gather`): each module's own database, the bundled
    /// ones together, and the personal indexes, brought up to
    /// date as they are searched. `reads` collects the databases whose
    /// snippets a search may cut, whose words a search for part of a word
    /// lists afterwards.
    private func moduleSearchSources(
        for request: LampModuleSearchRequest,
        reads: ModuleSearchReads,
        personalHighlightSetIDs: Set<String>? = nil
    ) throws -> LampModuleSearchSources<LampModuleSearchResult> {
        let installed = try installedModules()
        let parsedQuery = request.parsedQuery
        let hasTextQuery = request.hasWords
        let includesModule = request.includes(moduleID:)
        /// A result's text cut around what the query found, the found words
        /// marked; without a text query, its opening.
        func snippet(_ text: String) -> String {
            hasTextQuery ? parsedQuery.markedSnippet(text) : searchSnippet(text)
        }
        let translationOrder = installed.filter { $0.kind == .translation }.map(\.id)
        return LampModuleSearchSources(
            shape: .core,
            databases: { kind in
                if kind == .dictionary {
                    return try self.dictionaryArticleDatabases(for: request, reads: reads)
                }
                let searched = try self.searchDatabases(of: kind, in: installed, including: includesModule)
                // Quizzes carry their snippets.
                if kind != .quiz { reads.databases += searched.map(\.url) }
                return searched.map { url, modules in
                    LampModuleSearchDatabase(id: url.path, modules: modules) { body in
                        // The personal indexes have already been brought up to date.
                        try (self.personalIndexQueues[url.path] ?? self.openReadOnlyDatabase(at: url)).read(body)
                    }
                }
            },
            results: { hits, _, _, _ in hits },
            translations: { translationOrder },
            verses: { ids, limit in
                let ids = Set(ids ?? translationOrder)
                // A verse is shown whole, with what the search found marked.
                let matches: [(LampTranslationSearchResult, String)] = try hasTextQuery
                    ? self.searchTranslations(
                        query: request.query, moduleIDs: ids, bookRange: request.bookRange, limit: limit
                    ).map { ($0, parsedQuery.markedSnippet($0.text, limit: 2_000)) }
                    : self.strongsVerses(
                        key: request.strongsKey ?? "", moduleIDs: ids, bookRange: request.bookRange, limit: limit
                    ).map { ($0.result, $0.marked) }
                return matches.map { match, marked in
                    LampModuleSearchResult(
                        id: "translation:\(match.id)",
                        kind: .translation,
                        moduleID: match.translationID,
                        moduleName: match.translationName,
                        title: "\(match.bookName) \(match.chapterNumber):\(match.verseNumber)",
                        subtitle: match.translationAbbreviation,
                        snippet: marked,
                        startReference: match.reference,
                        holdsPhrase: parsedQuery.holdsPhrase(match.text)
                    )
                }
            },
            dictionaries: { limit in
                let dictionaryIDs = Set(installed.filter {
                    $0.kind == .dictionary && includesModule($0.id)
                }.map(\.id))
                guard !dictionaryIDs.isEmpty else { return [] }
                let matches = try request.strongsKey.map { key in
                    try self.dictionaryEntries(keys: [key], moduleIDs: dictionaryIDs).filter { entry in
                        !hasTextQuery || parsedQuery.matches([
                            entry.key, entry.lemma, entry.transliteration,
                            entry.everySense.flatMap { [$0.gloss, $0.shortDefinition, $0.definition].compactMap { $0 } }
                                .joined(separator: LampModuleCompiler.searchTextBoundary),
                        ].compactMap { $0 }.joined(separator: " "))
                    }
                } ?? self.searchDictionaries(query: request.query, moduleIDs: dictionaryIDs, limit: limit)
                return matches.map { match in
                    // Every level of the outline, as the entry's search text holds it.
                    let definition = match.everySense
                        .map { [$0.partOfSpeech, $0.gloss, $0.definition ?? $0.shortDefinition].compactMap { $0 }.joined(separator: ": ") }
                        .joined(separator: " • ")
                    return LampModuleSearchResult(
                        id: "dictionary:\(match.moduleID):\(match.entryID)",
                        kind: .dictionary,
                        moduleID: match.moduleID,
                        moduleName: match.moduleName,
                        title: match.lemma,
                        subtitle: match.transliteration,
                        snippet: snippet(definition.isEmpty ? match.key : definition),
                        holdsPhrase: parsedQuery.holdsPhrase(definition),
                        entryKey: match.key,
                        glosses: LampModuleSearch.glossNames(of: match.everySense)
                    )
                }
            },
            plans: { limit in
                LampModuleSearch.plans(
                    try self.readingPlans().filter { includesModule($0.id) }.map { plan in
                        LampSearchedPlan(
                            id: plan.id, name: plan.name, description: plan.description,
                            fullDescription: plan.fullDescription, author: plan.author, duration: plan.duration
                        )
                    },
                    query: parsedQuery, limit: limit
                )
            },
            highlights: { limit in
                try self.searchHighlights(
                    colors: request.highlightColors,
                    styles: request.highlightStyles,
                    themes: request.highlightThemes,
                    query: hasTextQuery ? parsedQuery : nil,
                    moduleIDs: request.moduleIDs,
                    setIDs: personalHighlightSetIDs ?? request.moduleIDs,
                    bookRange: request.bookRange,
                    limit: limit
                )
            }
        )
    }

    private func dictionaryArticleDatabases(
        for request: LampModuleSearchRequest, reads: ModuleSearchReads
    ) throws -> [LampModuleSearchDatabase] {
        let asked = request.moduleIDs.map { Set($0.map(LampExactID.init)) }
        let local = try installedDatabases().map(\.module).filter { $0.kind == .dictionary }
        let localIDs = Set(local.map { LampExactID($0.id) })
        let dictionaries = local + (try bundledModules().filter { $0.kind == .dictionary })
        var seen = Set<LampExactID>()
        var files: [(url: URL, bundled: Bool, ids: [String])] = []
        for dictionary in dictionaries.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            try Task.checkCancellation()
            let id = LampExactID(dictionary.id)
            guard LampDictionaryReader.validID(dictionary.id), asked?.contains(id) != false, seen.insert(id).inserted,
                  let file = try dictionaryFile(moduleID: dictionary.id, localIDs: localIDs) else { continue }
            if file.bundled, let index = files.firstIndex(where: { $0.bundled }) {
                files[index].ids.append(dictionary.id)
            } else {
                files.append((file.url, file.bundled, [dictionary.id]))
            }
        }
        return try files.map { url, bundled, ids in
            try Task.checkCancellation()
            reads.databases.append(url)
            return LampModuleSearchDatabase(id: url.path, modules: { db in
                try ids.compactMap { id in
                    try Task.checkCancellation()
                    guard let module = try self.dictionaryModule(in: db, moduleID: id, bundled: bundled) else { return nil }
                    return LampSearchedModule(id: id, name: module.name, isHeadwordDictionary: module.isHeadword)
                }
            }, read: { body in try self.openReadOnlyDatabase(at: url).read(body) })
        }
    }

    /// Open a fresh read-only connection for each search. Close it afterwards
    /// and never cache it by URL. A rebuilt index can replace the open file.
    /// Skip nil results. Conversion or a rebuild can remove a listed file
    /// before it opens. A rebuild under way can also make the open or the
    /// search throw, so treat an error from one file as skipping that file,
    /// not as failing the search.
    public nonisolated static func openSearchDatabase(at url: URL) throws -> DatabaseQueue? {
        var configuration = sharedFileConfiguration
        configuration.readonly = true
        configuration.defaultTransactionKind = .deferred
        do {
            return try DatabaseQueue(path: url.path, configuration: configuration)
        } catch let error as DatabaseError where error.resultCode == .SQLITE_CANTOPEN {
            do {
                _ = try FileManager.default.attributesOfItem(atPath: url.path)
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                return nil
            }
            throw error
        }
    }

    /// Files for module searches other than dictionary articles, which have
    /// separate selection for bundled dictionaries, valid IDs and headwords.
    /// IDs in `including` match byte for byte. Pass nil for all or [] for none.
    /// For notes and writing, selected personal indexes are refreshed and
    /// editable modules take precedence over leftover installs.
    /// Request files anew each search and use `openSearchDatabase(at:)`.
    public func searchDatabases(
        of kind: LampModuleKind, including moduleIDs: Set<String>? = nil
    ) throws -> [(url: URL, modules: [LampSearchedModule])] {
        let selected = moduleIDs.map { Set($0.map(LampExactID.init)) }
        return try searchDatabases(of: kind, in: installedModules()) { selected?.contains(LampExactID($0)) != false }
    }

    /// A search across kinds shares one installed list and its request's filter.
    private func searchDatabases(
        of kind: LampModuleKind,
        in installed: [LampInstalledModule],
        including: (String) -> Bool
    ) throws -> [(url: URL, modules: [LampSearchedModule])] {
        var databases: [(url: URL, modules: [LampSearchedModule])] = []
        var editable = Set<LampExactID>()
        if kind == .notes || kind == .devotional {
            try Task.checkCancellation()
            let index = kind == .notes ? Self.noteIndex : Self.writingIndex
            let modules = try editableModules(kind: kind)
            editable = Set(modules.map { LampExactID($0.id) })
            let names = [LampSearchedModule(id: index.collection.id, name: index.collection.name)]
                + modules.map { LampSearchedModule(id: $0.id, name: $0.name) }
            let selected = names.filter { including($0.id) }
            if !selected.isEmpty {
                _ = try kind == .notes ? personalNoteIndex() : personalDevotionalIndex()
                databases.append((personalIndexURL(index), selected))
            }
        }
        // An interrupted conversion can leave the old install beside the rows.
        for module in installed where module.kind == kind && including(module.id) {
            guard !editable.contains(LampExactID(module.id)) else { continue }
            let url = try databaseURL(moduleID: module.id)
            let searched = LampSearchedModule(id: module.id, name: module.name)
            if let index = databases.firstIndex(where: { $0.url == url }) {
                databases[index].modules.append(searched)
            } else {
                databases.append((url, [searched]))
            }
        }
        return databases
    }

    /// Highlights of the marks asked for, or of any when none are
    /// (`LampHighlightSearch.matches`), whose verses hold `query` when one is
    /// given: each set's most recent first, then each highlight module's.
    ///
    /// The highlights are read first and their verses after, so a highlight
    /// is found wherever its verse falls. Found the other way, from the
    /// verses a text search ranks first, one on a verse past the first few
    /// hundred was never seen.
    private func searchHighlights(
        colors: Set<String>?,
        styles: Set<LampHighlightStyle>?,
        themes: Set<LampHighlightMark>?,
        query: LampSearchQuery?,
        moduleIDs: Set<String>?,
        setIDs: Set<String>?,
        bookRange: ClosedRange<Int>?,
        limit: Int
    ) throws -> [LampModuleSearchResult] {
        // My sets, each newest first, then the highlight modules, searched
        // as the phone searches its own, by core.
        var sets: [(id: String, name: String, highlights: [LampVerseHighlight])] = []
        let queue = try openUserDatabase()
        for set in try highlightSets() where setIDs == nil || setIDs?.contains(set.id) == true {
            let highlights = try queue.read { db in
                try personalHighlights(in: db, matching: "h.set_id = ?", arguments: [set.id], ordered: false)
            }
            sets.append((set.id, set.name, highlights))
        }
        let personalCount = sets.count
        let installed = try installedModules()
        for module in installed where module.kind == .highlights
            && (moduleIDs == nil || moduleIDs?.contains(module.id) == true) {
            let moduleQueue = try openDatabase(moduleID: module.id)
            let highlights = try moduleQueue.read { db in
                try readModuleHighlights(in: db, referenceRange: Int.min...Int.max)
            }
            sets.append((module.id, module.name, highlights))
        }

        let abbreviations = Dictionary(
            installed.filter { $0.kind == .translation }.map { ($0.id, $0.abbreviation ?? $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        let names = Dictionary(sets.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let hits = try LampModuleSearch.highlights(
            in: sets.map { ($0.id, $0.highlights) }, query: query, colors: colors, styles: styles, themes: themes,
            bookRange: bookRange, limit: limit
        ) { translationID, references in
            try Task.checkCancellation()
            return (try? verseTexts(moduleID: translationID, references: references)) ?? [:]
        }
        return hits.map { hit in
            let highlight = hit.highlight
            return LampModuleSearchResult(
                id: "highlights:\(hit.setID):\(highlight.id)",
                kind: .highlights,
                moduleID: hit.setID,
                moduleName: names[hit.setID] ?? hit.setID,
                title: LampBibleReferenceFormatter.describeRange(from: highlight.reference, to: highlight.reference),
                subtitle: abbreviations[
                    LampTranslationID.held(highlight.translationID, among: abbreviations.keys) ?? highlight.translationID
                ],
                snippet: LampHighlightSearch.markedVerse(
                    text: hit.text,
                    startOffset: highlight.startOffset,
                    endOffset: highlight.endOffset,
                    context: 80
                ),
                startReference: highlight.reference,
                highlightColor: LampHighlightSearch.normalizedColor(highlight.color),
                highlightStyle: highlight.style,
                personalHighlight: hit.setIndex < personalCount ? highlight : nil,
                holdsPhrase: hit.holdsPhrase
            )
        }
    }

    /// The text of each verse of a translation in `references`, read a few
    /// hundred at a time rather than a chapter at a time.
    private func verseTexts(moduleID requested: String, references: Set<Int>) throws -> [Int: String] {
        // A highlight records the translation it was made in by its first ID.
        let moduleID = heldTranslationID(requested)
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            let table: String
            var condition = ""
            var leading = StatementArguments()
            if tables.contains("translation_meta") && tables.contains("verses") {
                table = "verses"
            } else if tables.contains("translation_verses") {
                table = "translation_verses"
                condition = "translation_id = ? AND "
                leading = [moduleID]
            } else {
                return [:]
            }
            let sorted = references.sorted()
            var texts: [Int: String] = [:]
            for start in stride(from: 0, to: sorted.count, by: 500) {
                let batch = Array(sorted[start..<min(start + 500, sorted.count)])
                var arguments = leading
                arguments += StatementArguments(batch)
                let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ", ")
                for row in try Row.fetchAll(db, sql: """
                    SELECT ref, text FROM \(table) WHERE \(condition)ref IN (\(placeholders))
                    """, arguments: arguments) {
                    texts[row["ref"]] = row["text"]
                }
            }
            return texts
        }
    }

    public func selectedPlanIDs() throws -> Set<String> {
        let queue = try openUserDatabase()
        return try queue.read { db in
            Set(try String.fetchAll(db, sql: "SELECT plan_id FROM selected_plans"))
        }
    }

    public func setPlanSelected(moduleID: String, selected: Bool) throws {
        let queue = try openUserDatabase()
        try queue.write { db in
            if selected {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO selected_plans (plan_id, selected_at) VALUES (?, ?)",
                    arguments: [moduleID, Date()]
                )
            } else {
                try db.execute(sql: "DELETE FROM selected_plans WHERE plan_id = ?", arguments: [moduleID])
            }
            try Self.updatePlanProgressLedger(db) { ledger in
                let now = Self.nowMilliseconds()
                if selected {
                    ledger.recordSelection(moduleID, at: now)
                } else {
                    ledger.recordDeselection(moduleID, at: now)
                }
            }
        }
    }

    /// A mark that every change to personal content on this device changes: a
    /// note, a writing, a highlight, a plan followed, a reading ticked, an
    /// editable module's details, saved or deleted by any process and whatever
    /// the clocks say.
    ///
    /// It says only that something changed. Keep the one read before a pass
    /// starts, and once that pass has gone well another is wanted when this
    /// differs from it. What a pass takes in changes it too, so one more
    /// follows, which changes nothing unless it had something left to do.
    /// Never order two of them (`LampLocalChanges`).
    public func personalChangeStamp() throws -> Int64 {
        let queue = try openUserDatabase()
        return try queue.read { try LampLocalChanges.mark($0) } ?? 0
    }

    // MARK: - Plan progress, as it travels

    /// This library's record of what has been selected and ticked, and when.
    ///
    /// Seeded from the rows themselves on every read. `recordHeld` only ever
    /// sets, never clears, so repeating it is harmless — and it means a tick
    /// written by some path that forgot to record one still travels, at the
    /// cost that it cannot outrank a later untick.
    public func planProgressLedger() throws -> LampSyncPlanProgress {
        let queue = try openUserDatabase()
        return try queue.read { db in
            var ledger = try Self.readPlanProgressLedger(db)
            ledger.recordHeld(
                completed: try Self.heldReadings(db),
                selected: try Self.heldSelections(db)
            )
            return ledger
        }
    }

    /// Folds another device's record into this one. Marks join; nothing is
    /// decided here.
    public func mergePlanProgressLedger(_ incoming: LampSyncPlanProgress) throws {
        let queue = try openUserDatabase()
        try queue.write { db in
            let held = try Self.readPlanProgressLedger(db)
            var joined = held
            joined.merge(incoming)
            guard joined != held else { return }
            try Self.updatePlanProgressLedger(db) { $0 = joined }
        }
    }

    /// Makes the rows say what the joined record says.
    ///
    /// Returns whether anything moved, so a caller can tell a pass that
    /// changed this library from one that did not.
    @discardableResult
    public func applyPlanProgress() throws -> Bool {
        let queue = try openUserDatabase()
        return try queue.write { db in
            var ledger = try Self.readPlanProgressLedger(db)
            ledger.recordHeld(
                completed: try Self.heldReadings(db),
                selected: try Self.heldSelections(db)
            )
            let changes = ledger.changes(
                toApplyTo: try Self.heldReadings(db),
                selected: try Self.heldSelections(db)
            )
            guard !changes.isEmpty else { return false }

            for (readingID, at) in changes.complete {
                guard let parts = LampSyncPlanProgress.readingParts(of: readingID) else { continue }
                try db.execute(sql: """
                    INSERT OR REPLACE INTO completed_readings (
                        id, plan_id, day, reading_index, year, completed_at
                    ) VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        readingID, parts.planID, parts.day, parts.readingIndex, parts.year,
                        Date(timeIntervalSince1970: Double(at) / 1_000),
                    ])
            }
            for readingID in changes.uncomplete {
                try db.execute(
                    sql: "DELETE FROM completed_readings WHERE id = ?", arguments: [readingID]
                )
            }
            for planID in changes.select {
                // Seeding from the arrival time would undo a drop made after the original choice.
                let at = ledger.selections[planID]?.presentSince ?? 0
                try db.execute(
                    sql: "INSERT OR REPLACE INTO selected_plans (plan_id, selected_at) VALUES (?, ?)",
                    arguments: [planID, Date(timeIntervalSince1970: Double(at) / 1_000)]
                )
            }
            for planID in changes.deselect {
                try db.execute(
                    sql: "DELETE FROM selected_plans WHERE plan_id = ?", arguments: [planID]
                )
            }
            return true
        }
    }

    private static func heldReadings(_ db: Database) throws -> [String: Int64] {
        var held: [String: Int64] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, completed_at FROM completed_readings") {
            let at = (row["completed_at"] as Date?) ?? Date(timeIntervalSince1970: 0)
            held[row["id"]] = Int64((at.timeIntervalSince1970 * 1_000).rounded(.down))
        }
        return held
    }

    private static func heldSelections(_ db: Database) throws -> [String: Int64] {
        var held: [String: Int64] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT plan_id, selected_at FROM selected_plans") {
            let at = (row["selected_at"] as Date?) ?? Date(timeIntervalSince1970: 0)
            held[row["plan_id"]] = Int64((at.timeIntervalSince1970 * 1_000).rounded(.down))
        }
        return held
    }

    private static func readPlanProgressLedger(_ db: Database) throws -> LampSyncPlanProgress {
        guard let data = try Data.fetchOne(
            db, sql: "SELECT payload FROM plan_progress_ledger WHERE id = 1"
        ) else { return LampSyncPlanProgress() }
        // An unreadable record is treated as none: the rows are still here and
        // reseed it, where refusing to open the library would lose everything.
        return (try? LampSyncPlanProgress.decode(data)) ?? LampSyncPlanProgress()
    }

    private static func updatePlanProgressLedger(
        _ db: Database,
        _ change: (inout LampSyncPlanProgress) -> Void
    ) throws {
        var ledger = try readPlanProgressLedger(db)
        change(&ledger)
        try db.execute(
            sql: "INSERT OR REPLACE INTO plan_progress_ledger (id, payload) VALUES (1, ?)",
            arguments: [try ledger.encoded()]
        )
    }

    public func completedReadings(
        planID: String? = nil,
        year: Int? = nil
    ) throws -> [LampCompletedReading] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            var conditions: [String] = []
            var arguments = StatementArguments()
            if let planID {
                conditions.append("plan_id = ?")
                arguments += [planID]
            }
            if let year {
                conditions.append("year = ?")
                arguments += [year]
            }
            let whereClause = conditions.isEmpty ? "" : "WHERE \(conditions.joined(separator: " AND "))"
            return try Row.fetchAll(db, sql: """
                SELECT id, plan_id, day, reading_index, year, completed_at
                FROM completed_readings
                \(whereClause)
                ORDER BY completed_at
                """, arguments: arguments).map { row in
                    LampCompletedReading(
                        id: row["id"],
                        planID: row["plan_id"],
                        day: row["day"],
                        readingIndex: row["reading_index"],
                        year: row["year"],
                        completedAt: row["completed_at"]
                    )
                }
        }
    }

    /// Names one reading of a plan, on one day, in one year.
    ///
    /// The phone's format. The Mac used to put an "r" before the index, so the
    /// two apps named the same reading differently; synced together, a
    /// per-record merge keeps both and one finished reading counts twice.
    /// The phone's IDs were already in people's libraries, so the Mac moved.
    ///
    /// Kept in one place because the migration below rebuilds these IDs in SQL,
    /// and a formula written twice is one that drifts.
    public static func completedReadingID(
        planID: String,
        day: Int,
        readingIndex: Int,
        year: Int
    ) -> String {
        "\(planID)_\(day)_\(readingIndex)_\(year)"
    }

    public func setReadingCompleted(
        planID: String,
        day: Int,
        readingIndex: Int,
        year: Int,
        completed: Bool
    ) throws {
        let id = Self.completedReadingID(
            planID: planID, day: day, readingIndex: readingIndex, year: year
        )
        let queue = try openUserDatabase()
        try queue.write { db in
            if completed {
                try db.execute(sql: """
                    INSERT OR REPLACE INTO completed_readings (
                        id, plan_id, day, reading_index, year, completed_at
                    ) VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [id, planID, day, readingIndex, year, Date()])
            } else {
                try db.execute(sql: "DELETE FROM completed_readings WHERE id = ?", arguments: [id])
            }
            // In the same transaction as the row. Unticking deletes the row, so
            // without a record of when, the other device's older tick would win
            // and bring it back; and a ledger that disagrees with the table is
            // what the other device would be told.
            try Self.updatePlanProgressLedger(db) { ledger in
                let now = Self.nowMilliseconds()
                if completed {
                    ledger.recordCompletion(id, at: now)
                } else {
                    ledger.recordUncompletion(id, at: now)
                }
            }
        }
    }

    // MARK: - Editable modules

    /// Keep the ID check and publication together across library instances. Installed
    /// files and editable rows cannot share a SQLite uniqueness constraint.
    private func lockModuleIDs() throws -> LampFileLock {
        try Self.lockModuleIDs(at: rootURL, using: fileManager)
    }

    private static func lockModuleIDs(at rootURL: URL, using fileManager: FileManager) throws -> LampFileLock {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        return try LampFileLock(url: rootURL.appendingPathComponent(".module-ids.lock"))
    }

    private func editableModuleIDs() throws -> Set<String> {
        guard fileManager.fileExists(atPath: userDatabaseURL.path) else { return [] }
        return try openUserDatabase().read { db in
            try String.fetchSet(db, sql: "SELECT id FROM editable_modules")
        }
    }

    /// An installed module's picture can arrive before its archive. Keep the
    /// check and copy under the ID lock so it cannot overwrite the pictures
    /// of an editable module under another spelling on this disk.
    func withNoteModuleMediaFolder(
        moduleID: String, place: @Sendable (_ heldEditable: Bool) throws -> Void
    ) throws {
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let key = LampBookMediaFiles.fileSystemKey(moduleID)
        let ids = try editableModuleIDs()
        if ids.contains(where: { LampExactID.same($0, moduleID) }) {
            try place(true)
        } else if ids.contains(where: { LampBookMediaFiles.fileSystemKey($0) == key }) {
            throw LampLibraryError.reservedModuleIdentifier(moduleID)
        } else {
            try place(false)
        }
    }

    private static func editableModule(_ row: Row) throws -> LampEditableModule {
        guard let kind = LampModuleKind(rawValue: row["kind"]), kind == .notes || kind == .devotional else {
            throw LampLibraryError.unsupportedModuleSchema
        }
        return LampEditableModule(
            id: row["id"], kind: kind, name: row["name"], description: row["description"],
            author: row["author"], version: row["version"], created: row["created"], renamedAt: row["renamed_at"]
        )
    }

    public func editableModules(kind: LampModuleKind? = nil) throws -> [LampEditableModule] {
        try openUserDatabase().read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM editable_modules WHERE ? IS NULL OR kind = ? ORDER BY name COLLATE NOCASE, id
                """, arguments: [kind?.rawValue, kind?.rawValue]).map(Self.editableModule)
        }
    }

    public func editableModule(id: String) throws -> LampEditableModule? {
        try openUserDatabase().read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ?", arguments: [id])
                .map(Self.editableModule)
        }
    }

    public enum EditableModuleAdoption: Equatable, Sendable {
        public enum Reason: Error, Equatable, Sendable {
            case readOnly, repeatedVerse, idRefused
            case unreadable(String)
        }

        case adopted
        case adoptedInstallPending
        case leftInstalled(Reason)

        public var madeEditable: Bool {
            switch self {
            case .adopted, .adoptedInstallPending: true
            case .leftInstalled: false
            }
        }
    }

    public struct AdoptionCandidate: Equatable, Sendable {
        public let module: LampInstalledModule
        public let verdict: EditableModuleAdoption
        /// In file order. Empty when the module stays installed.
        public let skipped: [LampItemHeldElsewhere]

        public static func == (lhs: Self, rhs: Self) -> Bool {
            LampExactID.same(lhs.module.id, rhs.module.id) && lhs.module == rhs.module
                && lhs.verdict == rhs.verdict && lhs.skipped == rhs.skipped
        }
    }

    /// Preview the same ordered imports, including competition between two
    /// installed modules for a writing. Even schema preparation runs on a copy.
    public func editableModuleAdoptionCandidates(
        kinds: Set<LampModuleKind> = [.notes, .devotional]
    ) throws -> [AdoptionCandidate] {
        try installedModuleAdoption(kinds: kinds, preview: true, records: localAdoptionRecords(), source: nil)
    }

    /// Uses the library's own on-disk sync records to build agreed item lists
    /// for matching installed copies.
    @discardableResult
    public func makeInstalledModulesEditable(
        kinds: Set<LampModuleKind> = [.notes, .devotional]
    ) throws -> [AdoptionCandidate] {
        try installedModuleAdoption(kinds: kinds, preview: false, records: localAdoptionRecords(), source: nil)
    }

    /// Adopt after applying the ledger. Within a pass, adoption and every
    /// call to `noteInstalledArchive` must use the same records snapshot across
    /// all sources (nil if unavailable), source and removal queue. Otherwise
    /// adoption and the gather can date the same file differently.
    /// Every uploadedDigest must name bytes a server gave or took at that
    /// exact path. Supply records before adding any seeds for planning.
    /// A recorded copy can establish the agreed items of an empty module.
    ///
    /// Key `removedHere` by the exact, case-sensitive paths returned by
    /// `LampInstalledModuleFile.syncPath()`. Adoption ignores the values and
    /// maps old `Devotionals/<id>.lamp` keys to `Writing/<id>.lamp`.
    /// If you keep your own queue, use `recordingRemoval: false` when deleting
    /// and cancel each adopted module's removal in your queue even if cleanup
    /// is pending.
    @discardableResult
    public func makeInstalledModulesEditable(
        kinds: Set<LampModuleKind> = [.notes, .devotional], records: LampSyncFileRecords?,
        source: String, removedHere: [String: Int64]
    ) throws -> [AdoptionCandidate] {
        try installedModuleAdoption(
            kinds: kinds, preview: false, records: records?.atFormatFourPaths(), source: source,
            removedHere: LampSyncRemovedModules(removedAt: removedHere).atFormatFourPaths().removedAt
        )
    }

    func makeInstalledModulesEditable(records: LampSyncFileRecords?, source: String) throws -> [AdoptionCandidate] {
        try installedModuleAdoption(kinds: [.notes, .devotional], preview: false, records: records, source: source)
    }

    private func localAdoptionRecords() throws -> LampSyncFileRecords? {
        guard var records = LampSyncFileRecords.readIfAvailable(fromLibraryAt: rootURL, fileManager: fileManager)
        else { return nil }
        try pendingErasure().apply(to: &records)
        return records
    }

    private func installedModuleAdoption(
        kinds: Set<LampModuleKind>, preview: Bool, records: LampSyncFileRecords?, source: String?,
        removedHere: [String: Int64]? = nil
    ) throws -> [AdoptionCandidate] {
        // Read core's own queue under the same lock as the install, before
        // committing the rows cancels this path's removal.
        var removals = removedHere
        return try installedModuleAdoption(kinds: kinds, preview: preview) { file in
            if removals == nil {
                removals = try LampSyncRemovedModules.read(
                    fromLibraryAt: rootURL, settingAside: !preview, fileManager: fileManager
                ).removedAt
            }
            let path = try file.syncPath()
            let identity = try LampFileIdentity(regularFileAt: file.fileURL)
            let digest = try LampSyncContentRevision.digest(forFileAt: file.fileURL)
            let removed = removals?[path] != nil
            let pickedAt = LampSyncSavedAt.installedChoice(
                path: path, digest: digest, modified: LampFileModification.date(of: identity),
                records: records, source: source, removedHere: removed
            )
            let agreed = LampSyncSavedAt.arrivalAgreed(
                path: path, digest: digest, records: records, removedHere: removed
            )
            return InstalledArrival(pickedAt: pickedAt, agreedDigest: agreed ? digest : nil, identity: identity)
        }
    }

    @TaskLocal static var beforeReadingImportedArchive: (@Sendable () throws -> Void)?
    @TaskLocal static var beforeReadingInstalledArchive: (@Sendable () throws -> Void)?
    @TaskLocal static var beforeRemovingAdoptedInstall: (@Sendable (String) throws -> Void)?

    private struct InstalledArrival {
        let pickedAt: Int64?
        let agreedDigest: String?
        let identity: LampFileIdentity
    }

    private typealias InstalledChoice = (LampInstalledModuleFile) throws -> InstalledArrival

    private func installedModuleAdoption(
        kinds: Set<LampModuleKind>, preview: Bool, choice: InstalledChoice
    ) throws -> [AdoptionCandidate] {
        let lock = preview ? nil : try lockModuleIDs()
        defer { lock?.unlock() }
        let files = try installedModuleFiles().filter {
            ($0.module.kind == .notes || $0.module.kind == .devotional) && kinds.contains($0.module.kind)
        }
        guard !files.isEmpty else { return [] }
        // The public catalog hides a bundled copy behind a local one.
        // Exempt only this file, keeping every other claim on the key.
        let local = try installedDatabases().map(\.module.id)
        let bundled = try bundledModules().map(\.id)

        func process(_ db: Database) throws -> [AdoptionCandidate] {
            try files.map { file in
                try Task.checkCancellation()
                let module = file.module
                let otherIDs = bundled + local.filter { !LampExactID.same($0, module.id) }
                let skipped: [LampItemHeldElsewhere]
                do {
                    skipped = try takeInstalledModule(file, otherIDs: otherIDs, choice: choice, in: db)
                } catch let reason as EditableModuleAdoption.Reason {
                    return AdoptionCandidate(module: module, verdict: .leftInstalled(reason), skipped: [])
                } catch {
                    try Task.checkCancellation()
                    return AdoptionCandidate(
                        module: module, verdict: .leftInstalled(.unreadable(error.localizedDescription)), skipped: []
                    )
                }
                var verdict = EditableModuleAdoption.adopted
                if !preview {
                    // The rows are durable. A failure here leaves only cleanup
                    // for the next pass, which can safely merge the file again.
                    do {
                        try cancelRemoval(id: module.id, kind: module.kind)
                        try Self.beforeRemovingAdoptedInstall?(module.id)
                        try removeInstalledFiles(moduleID: module.id, reason: .reader)
                    } catch {
                        try Task.checkCancellation()
                        verdict = .adoptedInstallPending
                    }
                }
                return AdoptionCandidate(module: module, verdict: verdict, skipped: skipped)
            }
        }

        if !preview {
            return try openUserDatabase().writeWithoutTransaction(process)
        }
        // SQLite gives an empty filename a private temporary database.
        // Release the live reader before unpacking any archives. Committing
        // each preview there lets later modules see earlier claims on IDs.
        let previewDB = try DatabaseQueue(path: "")
        if fileManager.fileExists(atPath: userDatabaseURL.path) {
            var configuration = Self.sharedFileConfiguration
            configuration.readonly = true
            let source = try DatabaseQueue(path: userDatabaseURL.path, configuration: configuration)
            try source.backup(to: previewDB)
        }
        return try previewDB.writeWithoutTransaction { db in
            try Self.prepareUserTables(db)
            return try process(db)
        }
    }

    private func takeInstalledModule(
        _ file: LampInstalledModuleFile, otherIDs: [String], choice: InstalledChoice, in db: Database
    ) throws -> [LampItemHeldElsewhere] {
        typealias Reason = EditableModuleAdoption.Reason
        let module = file.module
        let id = module.id
        let (readOnly, repeated) = try openDatabase(moduleID: id).read { installed in
            if try installed.tableExists("module_meta"),
               let meta = try Row.fetchOne(installed, sql: "SELECT * FROM module_meta LIMIT 1"),
               Self.moduleFileReadOnly(meta) { return (true, false) }
            guard module.kind == .notes else { return (false, false) }
            let duplicate = try Int.fetchOne(installed, sql: """
                SELECT 1 FROM note_entries GROUP BY verse_id HAVING COUNT(*) > 1 LIMIT 1
                """)
            return (false, duplicate != nil)
        }
        var refused = false
        if !readOnly && !repeated {
            let editable = try String.fetchAll(db, sql: "SELECT id FROM editable_modules WHERE id <> ?", arguments: [id])
            let keys = Set((otherIDs + editable).map(LampBookMediaFiles.fileSystemKey))
            do { try Self.checkModuleID(id, heldKeys: keys, creating: module.kind) }
            catch { refused = true }
        }
        guard LampSyncEditableModules.adoptsInstalled(
            adopts: true, readOnly: readOnly, repeatedVerse: repeated, idRefused: refused
        ) else {
            if readOnly { throw Reason.readOnly }
            if repeated { throw Reason.repeatedVerse }
            throw Reason.idRefused
        }
        let arrival = try choice(file)
        try Self.beforeReadingInstalledArchive?()
        let archive = try readEditableArchive(
            from: file.fileURL, honoursReadOnly: true, expectedID: id, expectedKind: module.kind,
            convertingInstall: true
        )
        let agreedDigest = arrival.identity == (try? LampFileIdentity(regularFileAt: file.fileURL))
            ? arrival.agreedDigest : nil
        // A top-level savepoint commits the module and its local lists together.
        var skipped: [LampItemHeldElsewhere] = []
        try db.inSavepoint {
            let imported = try mergeEditableArchive(
                archive, in: db, installed: otherIDs, creates: true, forSync: true, adopting: true,
                pickedAt: arrival.pickedAt, agreedDigest: agreedDigest
            )
            try db.execute(sql: "DELETE FROM items_held_elsewhere WHERE module_id = ?", arguments: [id])
            let kind: LampPersonalItemKind = module.kind == .notes ? .note : .devotional
            for item in imported.heldItems {
                try db.execute(sql: """
                    INSERT INTO items_held_elsewhere (module_id, kind, item_key, title, holder_id, holder_key)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [id, kind.rawValue, item.key, item.title, item.holder.moduleID, item.holder.key])
            }
            if !imported.heldItems.isEmpty {
                skipped = try Self.itemsHeldElsewhere(db, moduleID: id)
            }
            try Task.checkCancellation()
            return .commit
        }
        return skipped
    }

    /// Recorded in the conversion's write and kept across launches. Listed while the holder still has it, the module
    /// doesn't hold the key itself, and the module exists. Local only. Ordered by module ID, then file order.
    public func itemsHeldElsewhere(moduleID: String? = nil) throws -> [LampItemHeldElsewhere] {
        try openUserDatabase().read { try Self.itemsHeldElsewhere($0, moduleID: moduleID) }
    }

    private static func itemsHeldElsewhere(_ db: Database, moduleID: String?) throws -> [LampItemHeldElsewhere] {
        // Rows are inserted in file order. Only the incoming title is frozen at conversion.
        let rows = try Row.fetchAll(db, sql: """
            SELECT i.*, h.name AS holder_name FROM items_held_elsewhere i
            JOIN editable_modules m ON m.id = i.module_id
            LEFT JOIN editable_modules h ON h.id = i.holder_id
            WHERE ? IS NULL OR i.module_id = ?
            ORDER BY i.module_id, i.rowid
            """, arguments: [moduleID, moduleID])
        return try rows.compactMap { row in
            let module: String = row["module_id"]
            let key: String = row["item_key"]
            let holder: String = row["holder_id"]
            let heldKey: String = row["holder_key"]
            let title: String
            let collection: LampPersonalModule
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { return nil }
            switch kind {
            case .note:
                collection = .notes
                guard let note = try Row.fetchOne(db, sql: """
                    SELECT title, verse_id FROM personal_notes WHERE module_id = ? AND id = ?
                    """, arguments: [holder, heldKey]),
                      try Int.fetchOne(db, sql: "SELECT 1 FROM personal_notes WHERE module_id = ? AND id = ?",
                                       arguments: [module, key]) == nil else { return nil }
                title = (note["title"] as String?)?.nilIfBlank ?? notePlace(note["verse_id"])
            case .devotional:
                collection = .writing
                guard let writing = try String.fetchOne(db, sql: """
                    SELECT title FROM personal_devotionals WHERE module_id = ? AND id = ?
                    """, arguments: [holder, heldKey]),
                      try Int.fetchOne(db, sql: "SELECT 1 FROM personal_devotionals WHERE module_id = ? AND id = ?",
                                       arguments: [module, key]) == nil else { return nil }
                title = writing
            default: return nil
            }
            let name: String? = LampExactID.same(holder, collection.id) ? collection.name : row["holder_name"]
            guard let name else { return nil }
            return LampItemHeldElsewhere(
                moduleID: module, kind: kind, key: key, title: row["title"],
                holder: .init(moduleID: holder, moduleName: name, key: heldKey, title: title)
            )
        }
    }

    /// Omit the ID to mint one that leaves existing notes picture folders alone.
    /// An explicit ID keeps pictures already in place for phone conversion.
    /// Only conversion can create a record while its own install is present.
    /// A new name is dated here. Conversion can pass nil for a name whose time is unknown.
    @discardableResult
    public func createEditableModule(
        kind: LampModuleKind, name: String, description: String? = nil, author: String? = nil,
        version: String? = nil, id: String? = nil,
        renamedAt: Int64? = Int64(Date().timeIntervalSince1970 * 1_000)
    ) throws -> LampEditableModule {
        guard kind == .notes || kind == .devotional else { throw LampLibraryError.unsupportedModuleSchema }
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let installed = try installedModules().map(\.id)
        let module = try openUserDatabase().write { db in
            try checkRemovalQueue()
            return try insertEditableModule(db, kind: kind, id: id, installed: installed, record: .init(
                name: name, description: description, author: author, version: version,
                renamedAt: LampSyncEditableModules.renameTime(renamedAt)
            ))
        }
        try cancelRemoval(id: module.id, kind: module.kind)
        return module
    }

    // A new module can have an old or absent record time. Cancel the
    // previous lifetime's removal after commit, still under the ID lock.
    private func cancelRemoval(id: String, kind: LampModuleKind) throws {
        let path = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(kind), moduleID: id)
        try LampSyncRemovedModules.forget([path], inLibraryAt: rootURL, fileManager: fileManager)
    }

    // Asked inside the write that makes the module. A queue that can't be
    // read fails `cancelRemoval` after the commit, and a module already made
    // would be reported as one that wasn't.
    private func checkRemovalQueue() throws {
        _ = try LampSyncRemovedModules.read(fromLibraryAt: rootURL, fileManager: fileManager)
    }

    private typealias ModuleRecord = LampSyncEditableModules.ModuleRecord

    /// Caller holds the module ID lock through commit.
    private func insertEditableModule(
        _ db: Database, kind: LampModuleKind, id: String?, installed: [String], record: ModuleRecord,
        adopting: Bool = false, createdAt: Int64? = nil
    ) throws -> LampEditableModule {
        let editable = try String.fetchAll(db, sql: "SELECT id FROM editable_modules")
        // Distinct IDs can share a picture folder on a case-insensitive volume.
        let heldKeys = Set((installed + editable).map(LampBookMediaFiles.fileSystemKey))
        let identifier: String
        if let id {
            try Self.checkModuleID(id, heldKeys: heldKeys, creating: kind)
            if !adopting, try hasInstalledFile(for: id) {
                throw LampLibraryError.reservedModuleIdentifier(id)
            }
            identifier = id
        } else {
            let slug = record.name.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: "[^a-z0-9-]", with: "", options: .regularExpression)
            // The ASCII slug leaves room for a numeric suffix and the file or folder name.
            let base = slug.isEmpty ? (kind == .notes ? "notes-module" : "writing-module") : String(slug.prefix(200))
            var candidate = base
            var suffix = 1
            while true {
                do {
                    try Self.checkModuleID(candidate, heldKeys: heldKeys, creating: kind)
                    let folder = LampPortableDevotionalMedia.folderURL(
                        rootURL: rootURL, scope: .note, ownerID: Self.noteModuleMediaOwnerID(candidate)
                    )
                    if try !hasInstalledFile(for: candidate),
                       folder.map({ fileManager.fileExists(atPath: $0.path) }) != true { break }
                } catch LampLibraryError.reservedModuleIdentifier {
                    // Try the next suffix for both reserved and installed IDs.
                }
                suffix += 1
                candidate = "\(base)-\(suffix)"
            }
            identifier = candidate
        }
        let created = createdAt ?? Self.nowMilliseconds() / 1_000
        try db.execute(sql: """
            INSERT INTO editable_modules (id, kind, name, description, author, version, created, renamed_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [identifier, kind.rawValue, record.name, record.description, record.author,
                             record.version, created, record.renamedAt])
        return LampEditableModule(
            id: identifier, kind: kind, name: record.name, description: record.description, author: record.author,
            version: record.version, created: created, renamedAt: record.renamedAt
        )
    }

    enum EditableItems: Sendable {
        case notes([LampVerseNote], carriesMedia: Bool)
        case writings([LampDevotional])
    }

    private static let moduleNoteKeyMatches = "id = module_id || ':' || verse_id"

    /// Read the name and entries in one snapshot, in the phone writer's order.
    func editableContents(id: String) throws -> (LampEditableModule, EditableItems) {
        let (module, items, _) = try editableContents(id: id, forSync: false)
        return (module, items)
    }

    private func editableContents(id: String, forSync: Bool) throws -> (LampEditableModule, EditableItems, Set<LampExactID>) {
        try openUserDatabase().read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ?", arguments: [id])
            else { throw LampLibraryError.moduleNotFound(id) }
            let module = try Self.editableModule(row)
            let pending = forSync ? try Self.pendingKeys(db, id: id, kind: module.kind) : []
            if module.kind == .notes {
                let notes = try Row.fetchAll(db, sql: """
                    SELECT * FROM personal_notes WHERE module_id = ? AND \(Self.moduleNoteKeyMatches)
                    ORDER BY book, chapter, verse, last_modified, id
                    """, arguments: [id]).map(makeVerseNote)
                return (module, .notes(notes, carriesMedia: true), pending)
            }
            return (module, .writings(try storedWritings(db, moduleID: id)), pending)
        }
    }

    // A conflict can arrive or be discarded without changing the module's
    // bytes. Take its keys with the rows, or with the stamp on a cache hit.
    private static func pendingKeys(_ db: Database, id: String, kind: LampModuleKind) throws -> Set<LampExactID> {
        let conflict: LampSyncConflict.Kind = kind == .notes ? .note : .devotional
        let sql = kind == .notes ? """
            SELECT c.id FROM sync_conflicts c JOIN personal_notes i ON i.id = c.id
            WHERE c.kind = ? AND module_id = ?
            """ : """
            SELECT c.id FROM sync_conflicts c JOIN personal_devotionals i ON i.id = c.id
            WHERE c.kind = ? AND module_id = ?
            """
        return Set(try String.fetchAll(db, sql: sql, arguments: [conflict.rawValue, id]).map(LampExactID.init))
    }

    struct EditableModuleState: Sendable {
        let module: LampEditableModule
        let revision: PersonalRevision
        var savedAt: Int64? { [module.renamedAt, revision.savedAt].compactMap { $0 }.max() }
    }

    // Read the stamp and save time together before exporting. A later save
    // must not date an older export or escape the removal check.
    func editableModuleSaveTimes() throws -> [EditableModuleState] {
        try openUserDatabase().read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM editable_modules ORDER BY name COLLATE NOCASE, id").map { row in
                let module = try Self.editableModule(row)
                return EditableModuleState(
                    module: module, revision: try removalRevision(db, id: module.id, kind: module.kind)
                )
            }
        }
    }

    /// What a module's removal must find unchanged: its rows, and the last
    /// save that removal was weighed against. A document saved beside a
    /// writing changes no row and is in no export, so nothing else may count
    /// it as an edit. It only moves the save time.
    ///
    /// That time only rises, to a save made or merged in, so each one puts a
    /// removal off once. The next pass weighs it.
    private func removalRevision(_ db: Database, id: String, kind: LampModuleKind) throws -> PersonalRevision {
        var revision = try editableRevision(db, id: id, kind: kind)
        revision.savedAt = try Int64.fetchOne(db, sql: kind == .notes ? """
            SELECT MAX(l.present_since) FROM personal_notes n
            JOIN personal_sync_ledger l ON l.kind = 'note' AND l.item_key = n.id
            WHERE module_id = ? AND n.id = n.module_id || ':' || n.verse_id
            """ : """
            SELECT MAX(l.present_since) FROM personal_devotionals w
            JOIN personal_sync_ledger l ON l.kind = 'devotional' AND l.item_key = w.id
            WHERE module_id = ?
            """, arguments: [id])
        return revision
    }

    private func editableRevision(_ db: Database, id: String, kind: LampModuleKind) throws -> PersonalRevision {
        let key = kind == .notes ? "note:\(id)" : "devotional:\(id)"
        let stamp = try Row.fetchOne(db, sql: "SELECT rowid, revision FROM personal_revisions WHERE kind = ?",
                                     arguments: [key])
        return PersonalRevision(database: personalDatabaseGeneration, changes: stamp?["revision"] ?? 0,
                                moduleRowID: stamp?["rowid"])
    }

    // A module deleted and recreated by another writer can reach the same
    // revision while these bytes are still cached. New modules get a negative
    // revision rowid from the editable_module counter before the insert
    // advances it. Older modules start at zero and get a positive rowid
    // on first edit.
    private func editableArchiveStamp(id: String) throws -> (
        kind: LampModuleKind, rowID: Int64?, revision: Int64, writingIDs: [String]?, pending: Set<LampExactID>
    ) {
        try openUserDatabase().read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ?", arguments: [id])
            else { throw LampLibraryError.moduleNotFound(id) }
            let kind = try Self.editableModule(row).kind
            let stamp = try editableRevision(db, id: id, kind: kind)
            // The module index covers the IDs. Leave the bodies unread on a cache hit.
            let ids = kind == .devotional ? try String.fetchAll(
                db, sql: "SELECT id FROM personal_devotionals WHERE module_id = ?", arguments: [id]
            ) : nil
            return (kind, stamp.moduleRowID, stamp.changes, ids, try Self.pendingKeys(db, id: id, kind: kind))
        }
    }

    /// The compressed database. Its pictures and recordings travel beside it.
    public func editableModuleArchive(id: String) async throws -> Data {
        // As for the collections, take the stamp before reading the entries.
        let key = "editable:\(id)"
        let stamp = try editableArchiveStamp(id: id)
        let media = stamp.writingIDs.map { devotionalMediaFingerprint(writingIDs: $0) }
        if let held = personalArchives[key], held.mixed == nil, held.moduleRowID == stamp.rowID,
           held.stamp == stamp.revision, held.media == media {
            // A later cache hit can share a digest with an export still in flight.
            personalArchives[key]?.editable?.pending.formUnion(stamp.pending)
            return held.bytes
        }
        let generation = personalArchiveGeneration
        let (module, items, pending) = try editableContents(id: id, forSync: true)
        guard module.kind == stamp.kind else { throw LampLibraryError.reservedModuleIdentifier(id) }
        let root = rootURL
        personalArchiveCompiles += 1
        let (bytes, export) = try await Task.detached(priority: .utility) {
            let bytes = try Self.editableArchive(module, items: items, root: root)
            let versions: [(String, Int)]
            switch items {
            case .notes(let notes, _):
                versions = notes.map { ($0.id, Int($0.lastModified.timeIntervalSince1970)) }
            case .writings(let writings):
                versions = writings.compactMap { writing in
                    writing.lastModified.map { (writing.id, Int($0.timeIntervalSince1970)) }
                }
            }
            return (bytes, EditableExport(
                digest: LampSyncContentRevision.digest(for: bytes), versions: versions, pending: pending
            ))
        }.value
        if generation == personalArchiveGeneration {
            personalArchives[key] = PersonalArchive(
                stamp: stamp.revision, media: media, bytes: bytes, moduleRowID: stamp.rowID, editable: export
            )
        }
        return bytes
    }

    private struct EditableExport: Sendable {
        let digest: String
        let versions: [(key: String, second: Int)]
        var pending: Set<LampExactID>
    }

    struct AgreedItems: Equatable, Sendable {
        let digest: String
        let seconds: [LampExactID: Int]
    }

    /// An empty export still has a digest. Only a missing agreement returns nil.
    func agreedItems(moduleID: String) throws -> AgreedItems? {
        try openUserDatabase().read { try Self.agreedItems($0, moduleID: moduleID) }
    }

    private static func agreedItems(_ db: Database, moduleID: String) throws -> AgreedItems? {
        guard let digest = try String.fetchOne(db, sql: """
            SELECT digest FROM agreed_module_exports WHERE module_id = ?
            """, arguments: [moduleID]) else { return nil }
        var seconds: [LampExactID: Int] = [:]
        let rows = try Row.fetchCursor(db, sql: """
            SELECT item_key, save_second FROM agreed_module_items WHERE module_id = ?
            """, arguments: [moduleID])
        while let row = try rows.next() { seconds[LampExactID(row["item_key"])] = row["save_second"] }
        return AgreedItems(digest: digest, seconds: seconds)
    }

    private static func replaceAgreedExport(_ db: Database, moduleID: String, digest: String) throws -> Statement {
        try db.execute(sql: "DELETE FROM agreed_module_exports WHERE module_id = ?", arguments: [moduleID])
        try db.execute(sql: "INSERT INTO agreed_module_exports (module_id, digest) VALUES (?, ?)",
                       arguments: [moduleID, digest])
        return try db.makeStatement(sql: """
            INSERT INTO agreed_module_items (module_id, item_key, save_second) VALUES (?, ?, ?)
            """)
    }

    func noteAgreed(moduleID: String, kind: LampModuleKind, digest: String) throws {
        guard let archive = personalArchives["editable:\(moduleID)"],
              let export = archive.editable, export.digest == digest else { return }
        let generation = personalDatabaseGeneration
        let queue = try openUserDatabase()
        guard generation == personalDatabaseGeneration else { return }
        try queue.write { db in
            // Another writer can delete and recreate the ID during the pass.
            // Edits in the same lifetime leave the exported versions valid.
            guard try String.fetchOne(db, sql: "SELECT kind FROM editable_modules WHERE id = ?",
                                      arguments: [moduleID]) == kind.rawValue,
                  try editableRevision(db, id: moduleID, kind: kind).moduleRowID == archive.moduleRowID
            else { return }
            let insert = try Self.replaceAgreedExport(db, moduleID: moduleID, digest: digest)
            for (key, second) in export.versions where !export.pending.contains(LampExactID(key)) {
                try insert.execute(arguments: [moduleID, key, second])
            }
        }
    }

    private static func editableArchive(
        _ module: LampEditableModule, items: EditableItems, root: URL, forBackup: Bool = false
    ) throws -> Data {
        let id = module.id
        switch items {
        case .notes(let notes, _):
            return try LampPersonalFile.archive(module, entrySchema: LampPersonalNotesFile.schema, forBackup: forBackup) { db in
                for note in notes { try LampPersonalNotesFile.write(note, moduleID: id, into: db) }
            }
        case .writings(let writings):
            return try LampPersonalFile.archive(module, entrySchema: LampPersonalWritingFile.schema, forBackup: forBackup) { db in
                for writing in writings {
                    try LampPersonalWritingFile.write(writing, moduleID: id, normalizingMediaIn: root, into: db)
                }
            }
        }
    }

    /// Publish referenced pictures. A stray picture inherited with the
    /// folder can only answer for a file the manifest already names.
    public func editableModuleMedia(id: String, members: Set<String> = []) throws -> (
        candidates: [LampSyncLocalFiles.Candidate], missing: [LampSyncLocalFiles.Unreadable]
    ) {
        switch try editableContents(id: id).1 {
        case .notes(let notes, _):
            var seen = Set<LampExactID>()
            var names = try notes.flatMap { try LampPortableDevotionalMedia.filenames(in: $0.mediaJSON) }
                .filter { seen.insert(LampExactID($0)).inserted }
            if !members.isEmpty, let folder = LampPortableDevotionalMedia.folderURL(
                rootURL: rootURL, scope: .note, ownerID: Self.noteModuleMediaOwnerID(id)
            ), let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) {
                for file in files {
                    let name = file.lastPathComponent
                    guard let path = try? LampSyncFolderLayout.noteModuleMediaPath(moduleID: id, filename: name),
                          members.contains(path), seen.insert(LampExactID(name)).inserted,
                          (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                    else { continue }
                    names.append(name)
                }
            }
            return LampSyncLocalFiles.noteModuleMedia(for: [(id, names)], inLibraryAt: rootURL, fileManager: fileManager)
        case .writings(let writings):
            return LampSyncLocalFiles.devotionalMedia(
                for: writings, remoteModuleID: id, inLibraryAt: rootURL, members: members, fileManager: fileManager
            )
        }
    }

    public struct EditableModuleImportResult: Sendable {
        public let module: LampEditableModule
        public let heldRecord: LampSyncEditableModules.ModuleRecord?
        public let arrivedRecord: LampSyncEditableModules.ModuleRecord
        let offers: [String: String]
        var heldBeyondFile: Bool { !offers.isEmpty }
        /// Keep the file's IDs so sync can fetch pictures without unpacking it again.
        let incomingWritingIDs: Set<LampExactID>
        /// As for `mergeImportedNotes`, or a row that couldn't be read.
        let leftOut: Bool
        public let importedCount: Int
        public let skippedCount: Int
        /// Items another module owns, using the verse when a note has no title.
        public var skipped: [(id: String, title: String)] { heldItems.map { ($0.key, $0.title) } }
        fileprivate let heldItems: [HeldItem]
        public var skippedIDs: [String] { skipped.map(\.id) }
    }

    /// Earlier phone files have module_meta and the entries but no module_format.
    private static func editableFileKind(_ tables: Set<String>, declared: LampModuleKind?) throws -> LampModuleKind {
        let kind: LampModuleKind
        switch (tables.contains("note_entries"), tables.contains("devotional_entries")) {
        case (true, false): kind = .notes
        case (false, true): kind = .devotional
        default: throw LampLibraryError.unsupportedModuleSchema
        }
        guard declared == nil || declared == kind else { throw LampLibraryError.unsupportedModuleSchema }
        return kind
    }

    /// Phone conversion and hand import can create the named module.
    /// The pass never calls this. For conversion, merge the deletion
    /// ledger first and set both flags, even if the client has already
    /// created the empty module. A hand import restores deleted items
    /// and stops on a tie with different content, as in the collections.
    /// `expectedKind` is as for `installReporting(from:expectedKind:)`.
    @discardableResult
    public func importEditableModule(
        from url: URL, forSync: Bool = false, firstConversion: Bool = false, expectedKind: LampModuleKind? = nil
    ) throws -> EditableModuleImportResult {
        try takeInEditableModule(from: url, forSync: forSync, creates: true, honoursReadOnly: true,
                                 expectedID: nil, expectedKind: expectedKind, firstConversion: firstConversion)
    }

    /// When moving a client's own store, supply all sources' records and
    /// queued removals. Every uploadedDigest must name bytes a server gave
    /// or took at that exact path. Never include seeds added for planning.
    /// An empty module can keep the rows it takes as agreed items. A module
    /// edited since its last upload keeps no list if its bytes no longer match.
    @discardableResult
    public func importEditableModule(
        from url: URL, forSync: Bool, firstConversion: Bool,
        records: LampSyncFileRecords?, removedHere: [String: Int64]
    ) throws -> EditableModuleImportResult {
        try takeInEditableModule(
            from: url, forSync: forSync, creates: true, honoursReadOnly: true,
            expectedID: nil, expectedKind: nil, firstConversion: firstConversion,
            records: records?.atFormatFourPaths(), removedHere: removedHere
        )
    }

    public struct EditableModuleSyncSpan: Sendable {
        public let before: PersonalRevision, after: PersonalRevision
        public let result: EditableModuleImportResult
    }

    /// Read both revisions in this turn. Only a module still held when
    /// the write runs may take in an arrival, whatever its file's flag.
    func mergeEditableModuleForSync(
        from url: URL, expectedID: String, expectedKind: LampModuleKind, settling: Bool = false
    ) throws -> EditableModuleSyncSpan {
        let kind: LampPersonalItemKind = expectedKind == .notes ? .note : .devotional
        let before = try personalRevision(of: kind)
        let result = try takeInEditableModule(
            from: url, forSync: true, creates: false, honoursReadOnly: false,
            expectedID: expectedID, expectedKind: expectedKind, settling: settling
        )
        return EditableModuleSyncSpan(before: before, after: try personalRevision(of: kind), result: result)
    }

    private enum RestoreSkip: Error { case noSurvivingItems }

    private func takeInEditableModule(
        from url: URL, forSync: Bool, creates: Bool, honoursReadOnly: Bool,
        expectedID: String?, expectedKind: LampModuleKind?, restoring: Bool = false, firstConversion: Bool = false,
        settling: Bool = false, records: LampSyncFileRecords? = nil, removedHere: [String: Int64] = [:]
    ) throws -> EditableModuleImportResult {
        let identity = records.flatMap { _ in try? LampFileIdentity(regularFileAt: url) }
        let digest = try identity.map { _ in try LampSyncContentRevision.digest(forFileAt: url) }
        if digest != nil { try Self.beforeReadingImportedArchive?() }
        let archive = try Self.readingIncomingModule(expectedID: expectedID) {
            try readEditableArchive(
                from: url, honoursReadOnly: honoursReadOnly, expectedID: expectedID, expectedKind: expectedKind,
                restoring: restoring
            )
        }
        let agreedDigest: String?
        if let digest, let identity, identity == (try? LampFileIdentity(regularFileAt: url)),
           let path = try? LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(archive.kind), moduleID: archive.id) {
            let removals = LampSyncRemovedModules(removedAt: removedHere).atFormatFourPaths()
            agreedDigest = LampSyncSavedAt.arrivalAgreed(
                path: path, digest: digest, records: records, removedHere: removals.removedAt[path] != nil
            ) ? digest : nil
        } else {
            agreedDigest = nil
        }
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let installed = creates ? try installedModules().map(\.id) : []
        let imported = try openUserDatabase().write { db in
            let result = try mergeEditableArchive(
                archive, in: db, installed: installed, creates: creates, forSync: forSync,
                firstConversion: firstConversion, agreedDigest: agreedDigest
            )
            if settling, result.leftOut { throw CopyLeftOut(skipped: result.skipped) }
            // For a new module every surviving item is an insert. Roll back
            // the record and its revisions together if none made it through.
            if restoring, result.heldRecord == nil, result.importedCount == 0 {
                throw RestoreSkip.noSurvivingItems
            }
            if result.heldRecord == nil { try checkRemovalQueue() }
            return result
        }
        if imported.heldRecord == nil { try cancelRemoval(id: imported.module.id, kind: imported.module.kind) }
        return imported
    }

    private static func moduleFileReadOnly(_ meta: Row) -> Bool {
        let flag: DatabaseValue? = meta["is_editable"]
        let editable: Int64? = switch flag?.storage {
        case nil, .null: nil
        case .int64(let value): value
        default: 0
        }
        return LampSyncEditableModules.moduleFileReadOnly(isEditable: editable)
    }

    private struct EditableArchive {
        let id: String
        let kind: LampModuleKind
        let record: ModuleRecord
        let items: EditableItems
        let malformedCount: Int
        let refusedVerses: Set<Int>
        let refusedWritingIDs: Set<LampExactID>
        let backupCreated: Int64?
    }

    // Only this personal-content error follows from duplicate rows in
    // the archive. Other failures can depend on local edits.
    static let repeatedVerse = LampLibraryError.invalidPersonalContent("A module with two notes on one verse is read-only.")

    private func readEditableArchive(
        from url: URL, honoursReadOnly: Bool, expectedID: String?, expectedKind: LampModuleKind?,
        convertingInstall: Bool = false, restoring: Bool = false
    ) throws -> EditableArchive {
        let scope = LampSecurityScope(url)
        defer { scope.end() }
        return try readStudyArchive(at: url, fallbackModuleID: "") { db, databaseURL, tables, declared, id in
            // An install can carry its identity in module_format alone.
            let meta: Row
            if tables.contains("module_meta"), let row = try Row.fetchOne(db, sql: "SELECT * FROM module_meta") {
                meta = row
            } else if convertingInstall, !id.isEmpty {
                meta = ["id": id]
            } else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            guard let embedded: String = meta["id"] else { throw LampLibraryError.unsupportedModuleSchema }
            if let expectedID, !LampExactID.same(embedded, expectedID) {
                throw LampLibraryError.moduleIdentifierMismatch(expected: expectedID, actual: embedded)
            }
            guard LampExactID.same(embedded, id) else { throw LampLibraryError.unsupportedModuleSchema }
            let kind = try Self.editableFileKind(tables, declared: declared)
            if let expectedKind, kind != expectedKind {
                throw LampPortableModuleInspector.InspectionError.wrongKind(expected: expectedKind, actual: kind)
            }
            if honoursReadOnly, Self.moduleFileReadOnly(meta) {
                throw LampLibraryError.invalidPersonalContent("This module is read-only.")
            }
            let stored: DatabaseValue? = meta["renamed_at"]
            let renamedAt: Int64? = switch stored?.storage {
            case .int64(let time): LampSyncEditableModules.renameTime(time)
            default: nil
            }
            let record = ModuleRecord(
                name: meta["name"] ?? id, description: meta["description"], author: meta["author"],
                version: meta["version"], renamedAt: renamedAt
            )
            // Check before decoding nonoptional values. A merge can skip
            // a malformed row. Conversion requires every row to be readable
            // and every writing to have a stable ID.
            var malformedCount = 0
            var refusedVerses = Set<Int>()
            var refusedWritingIDs = Set<LampExactID>()
            func malformed(_ row: Row) throws -> Bool {
                guard !convertingInstall else { throw LampLibraryError.unsupportedModuleSchema }
                // Even an unreadable body can carry the key of a held row.
                if kind == .notes {
                    if case .int64(let verse) = (row["verse_id"] as DatabaseValue).storage {
                        refusedVerses.insert(Int(verse))
                    }
                } else if let id: String = row["id"] {
                    refusedWritingIDs.insert(LampExactID(id))
                }
                malformedCount += 1
                return false
            }
            func accept(_ row: Row) throws -> Bool {
                guard let entryID: String = row["id"] else { return try malformed(row) }
                if kind == .notes {
                    let verse: DatabaseValue = row["verse_id"]
                    guard case .int64 = verse.storage, (row["content"] as String?) != nil
                    else { return try malformed(row) }
                } else {
                    guard !convertingInstall || !entryID.isEmpty,
                          (row["title"] as String?) != nil, (row["content_json"] as String?) != nil
                    else { return try malformed(row) }
                }
                return true
            }
            let items: EditableItems
            if kind == .notes {
                let (notes, media) = try archivedNotes(db, databaseURL: databaseURL, moduleID: id, accepting: accept)
                guard Set(notes.map(\.reference)).count == notes.count else {
                    throw Self.repeatedVerse
                }
                if convertingInstall, notes.contains(where: { Self.importableReference($0.reference) == nil }) {
                    throw LampLibraryError.unsupportedModuleSchema
                }
                items = .notes(notes, carriesMedia: media)
            } else {
                try LampPortableModuleInspector.validateOwnership(
                    databaseURL: databaseURL, expectedID: id, kind: kind, verifyIntegrity: false
                )
                items = .writings(try devotionalsFromDatabase(at: databaseURL, destination: id, accepting: accept))
            }
            let created: Int64? = restoring ? Int64.fromDatabaseValue(meta["created"] ?? .null) : nil
            return EditableArchive(id: id, kind: kind, record: record, items: items,
                                   malformedCount: malformedCount, refusedVerses: refusedVerses,
                                   refusedWritingIDs: refusedWritingIDs, backupCreated: created)
        }
    }

    private func mergeEditableArchive(
        _ archive: EditableArchive, in db: Database, installed: [String], creates: Bool,
        forSync: Bool, adopting: Bool = false, pickedAt: Int64? = nil, firstConversion: Bool = false,
        agreedDigest: String? = nil
    ) throws -> EditableModuleImportResult {
        let id = archive.id
        let kind = archive.kind
        let record = archive.record
        // A retry can already hold an edit, even at a second the file also
        // carries. Check before merging, in the same write as the list.
        let canAgree = try agreedDigest != nil && Int.fetchOne(db, sql: kind == .notes
            ? "SELECT 1 FROM personal_notes WHERE module_id = ? LIMIT 1"
            : "SELECT 1 FROM personal_devotionals WHERE module_id = ? LIMIT 1", arguments: [id]) == nil
        let (module, held) = try mergeModuleRecord(
            db, id: id, kind: kind, record: record, installed: installed, creates: creates,
            adopting: adopting, createdAt: archive.backupCreated
        )
        // A held record means a retry only for adoption. A client converting
        // its own store can create the record before bringing in the items.
        let adoption = LampSyncEditableModules.adoptionKeeps(held: held, pickedAt: adopting ? pickedAt : nil)
        let keepDeleted = firstConversion || adoption.keepDeleted
        let imported: EditableModuleImportResult
        switch archive.items {
        case .notes(let notes, let media):
            let result = try mergeImportedNotes(
                notes, destination: id, forSync: forSync, firstConversion: keepDeleted,
                presentAt: adoption.presentAt, carriesMedia: media, refusedVerses: archive.refusedVerses,
                adopting: adopting, in: db
            )
            imported = EditableModuleImportResult(
                module: module, heldRecord: held, arrivedRecord: record,
                offers: result.offers, incomingWritingIDs: [], leftOut: result.leftOut || archive.malformedCount > 0,
                importedCount: result.importedCount, skippedCount: archive.malformedCount + result.skippedCount,
                heldItems: result.heldItems
            )
        case .writings(let writings):
            let (result, beyond, leftOut) = try mergeImportedWritings(
                writings, destination: id, forSync: forSync, firstConversion: keepDeleted,
                presentAt: adoption.presentAt, refusedIDs: archive.refusedWritingIDs, adopting: adopting, in: db
            )
            imported = EditableModuleImportResult(
                module: module, heldRecord: held, arrivedRecord: record,
                offers: beyond, incomingWritingIDs: Set(writings.map { LampExactID($0.id) }),
                leftOut: leftOut || archive.malformedCount > 0,
                importedCount: result.count, skippedCount: archive.malformedCount + writings.count - result.count,
                heldItems: result.heldItems
            )
        }
        if canAgree, let agreedDigest {
            try Self.recordArrival(db, archive: archive, digest: agreedDigest)
        }
        return imported
    }

    private static func recordArrival(_ db: Database, archive: EditableArchive, digest: String) throws {
        let id = archive.id
        var fileSeconds: [LampExactID: Int] = [:]
        switch archive.items {
        case .notes(let notes, _):
            // The merge skips invalid verses before interpreting their dates.
            for note in notes where importableReference(note.reference) != nil {
                let key = noteID(moduleID: id, reference: note.reference)
                fileSeconds[LampExactID(key)] = Int(note.lastModified.timeIntervalSince1970)
            }
        case .writings(let writings):
            for writing in writings {
                guard let modified = writing.lastModified else { continue }
                fileSeconds[LampExactID(writing.id)] = Int(modified.timeIntervalSince1970)
            }
        }

        // A refused key never landed here. A generated save second was
        // never in the file. Neither belongs to this agreement.
        let insert = try replaceAgreedExport(db, moduleID: id, digest: digest)
        let rows = try Row.fetchCursor(db, sql: archive.kind == .notes ? """
            SELECT id, last_modified FROM personal_notes WHERE module_id = ? AND \(moduleNoteKeyMatches)
            """ : """
            SELECT id, last_modified FROM personal_devotionals WHERE module_id = ?
            """, arguments: [id])
        while let row = try rows.next() {
            let key: String = row["id"]
            let second: Int = row["last_modified"]
            guard fileSeconds[LampExactID(key)] == second else { continue }
            try insert.execute(arguments: [id, key, second])
        }
    }

    private func mergeModuleRecord(
        _ db: Database, id: String, kind: LampModuleKind, record: ModuleRecord, installed: [String],
        creates: Bool, adopting: Bool, createdAt: Int64?
    ) throws -> (LampEditableModule, ModuleRecord?) {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ?", arguments: [id]) else {
            guard creates else { throw LampLibraryError.moduleNotFound(id) }
            return (try insertEditableModule(
                db, kind: kind, id: id, installed: installed, record: record, adopting: adopting, createdAt: createdAt
            ), nil)
        }
        let module = try Self.editableModule(row)
        guard module.kind == kind else { throw LampLibraryError.reservedModuleIdentifier(id) }
        let held = ModuleRecord(name: module.name, description: module.description, author: module.author,
                                version: module.version, renamedAt: module.renamedAt)
        let joined = LampSyncEditableModules.joinRecord(held, record)
        guard joined != held else { return (module, held) }
        return (try Self.writeModuleRecord(db, module: module, record: joined), held)
    }

    private static func writeModuleRecord(
        _ db: Database, module: LampEditableModule, record: ModuleRecord
    ) throws -> LampEditableModule {
        try db.execute(sql: """
            UPDATE editable_modules SET name = ?, description = ?, author = ?, version = ?, renamed_at = ? WHERE id = ?
            """, arguments: [record.name, record.description, record.author, record.version, record.renamedAt, module.id])
        return LampEditableModule(
            id: module.id, kind: module.kind, name: record.name, description: record.description,
            author: record.author, version: record.version, created: module.created, renamedAt: record.renamedAt
        )
    }

    @discardableResult
    public func renameEditableModule(id: String, name: String) throws -> LampEditableModule {
        try updateEditableModule(id: id) { held, stamp in
            ModuleRecord(name: name, description: held.description, author: held.author,
                         version: held.version, renamedAt: stamp)
        }
    }

    /// Replace the details as one record. Nil clears the description or
    /// author. Omit the version to keep the one currently stored.
    @discardableResult
    public func updateEditableModule(
        id: String, name: String, description: String?, author: String?, version: String? = nil
    ) throws -> LampEditableModule {
        try updateEditableModule(id: id) { held, stamp in
            ModuleRecord(name: name, description: description, author: author,
                         version: version ?? held.version, renamedAt: stamp)
        }
    }

    // Sync joins the whole record by renamed_at, even when the name stays put.
    private func updateEditableModule(
        id: String, edit: (LampEditableModule, Int64) -> ModuleRecord
    ) throws -> LampEditableModule {
        try openUserDatabase().write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ?", arguments: [id])
            else { throw LampLibraryError.moduleNotFound(id) }
            let module = try Self.editableModule(row)
            guard let stamp = LampSyncEditableModules.stampRecord(now: Self.nowMilliseconds(), held: module.renamedAt) else {
                throw LampLibraryError.invalidPersonalContent("The module’s rename time cannot advance.")
            }
            return try Self.writeModuleRecord(db, module: module, record: edit(module, stamp))
        }
    }

    // If conversion stopped after commit, deleting the rows first would
    // leave an install that the next pass could make editable again.
    private func removeInterruptedInstall(id: String, kind: LampModuleKind) throws {
        guard try hasInstalledFile(for: id) else { return }
        if let url = installedDatabaseURL(moduleID: id),
           let installed = try? Self.inspectDatabase(
               at: url, fallbackID: nil, compressedByteCount: 0, verifyIntegrity: false
           ) {
            guard LampExactID.same(installed.id, id), installed.kind == kind else { return }
        }
        // The storage key still identifies both files if the database is
        // damaged or the previous removal stopped after deleting it.
        try removeInstalledFiles(moduleID: id, reason: .reader)
    }

    /// Records each item's deletion in the personal ledger and returns the
    /// module removal time in milliseconds since 1970. By default core queues
    /// the module path at this stamp, even when the module record is ahead
    /// of the local clock, unless core's rule refuses the path, in which
    /// case there is nothing to queue.
    ///
    /// If you keep your own queue, pass `recordingRemoval: false` and queue
    /// the removal at this stamp. Cancel it in your queue when the module
    /// returns through `createEditableModule`, import, restore or adoption.
    /// Core cancels only entries in its own file.
    @discardableResult
    public func deleteEditableModule(id: String, recordingRemoval: Bool = true) throws -> Int64 {
        // Keep the ID unavailable until the old pictures are gone.
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let queue = try openUserDatabase()
        let removed = try queue.write { db -> (LampEditableModule, [String]?, Int64)? in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ?", arguments: [id])
            else {
                // Refused below, but committed first: this is still the
                // person's last word on what the module held.
                if !id.utf8.contains(0), !LampExactID.same(id, LampPersonalModule.writing.id) {
                    try LampAbsentWritings.noteModuleDeletedHere(db, id)
                }
                return nil
            }
            let module = try Self.editableModule(row)
            try removeInterruptedInstall(id: id, kind: module.kind)
            let time = Self.nowMilliseconds()
            let writings = try Self.deleteEditableRows(db, id: id, kind: module.kind, deletedHereAt: time)
            return (module, writings, time)
        }
        guard let (module, writings, time) = removed else { throw LampLibraryError.moduleNotFound(id) }
        // A failed transaction must never queue a tombstone. Even a failed
        // queue write leaves the local removal committed and due for cleanup.
        defer {
            finishModuleRemoval(id: id, kind: module.kind)
            if let writings {
                removeDeletedWritingFiles(writings, in: queue, cleanup: writingCleanup(for: writings))
            }
        }
        let stamp = LampSyncRemovedModules.removalStamp(for: module, now: time)
        if recordingRemoval {
            _ = try LampSyncRemovedModules.record(
                id: module.id, kind: module.kind, inLibraryAt: rootURL, at: stamp, fileManager: fileManager
            )
        }
        return stamp
    }

    @TaskLocal static var logUnreadableRescueNotice: @Sendable (String) -> Void = { NSLog("%@", $0) }

    /// Rescues on this device, oldest first. Unreadable notices are logged and skipped.
    /// Reading leaves the notices pending across launches. Show each one until the reader acknowledges it.
    public func pendingRescueNotices() throws -> [LampRescueNotice] {
        try openUserDatabase().read { db in
            let decoder = JSONDecoder()
            return try Row.fetchAll(db, sql: "SELECT rowid, notice FROM rescue_notices ORDER BY rowid").compactMap { row in
                if let data = Data.fromDatabaseValue(row["notice"]),
                   let notice = try? decoder.decode(LampRescueNotice.self, from: data) { return notice }
                let number: Int64 = row["rowid"]
                Self.logUnreadableRescueNotice("Could not read rescue notice in row \(number)")
                return nil
            }
        }
    }

    /// Dismiss one local notice after showing it. Safe to repeat. The
    /// rescued notes or writings and other pending notices are unchanged.
    public func acknowledgeRescueNotice(id: UUID) throws {
        try openUserDatabase().write { db in
            try db.execute(sql: "DELETE FROM rescue_notices WHERE id = ?", arguments: [id.uuidString])
        }
    }

    // Agreement and conflicts can change without moving the export revision.
    private struct RescueState: Equatable {
        let revision: PersonalRevision
        let moduleExportAgreed: Bool
        let agreed: AgreedItems?
        let pending: Set<LampExactID>

        func needsRescue(_ row: Row, authored: Bool) -> Bool {
            let key = LampExactID(row["id"])
            return LampSyncEditableModules.removalFate(
                pendingConflict: pending.contains(key), exportAgreed: moduleExportAgreed,
                agreedSecond: agreed?.seconds[key], second: row["last_modified"], authored: authored
            ) == .rescued
        }
    }

    private func rescueState(
        _ db: Database, id: String, kind: LampModuleKind, moduleExportAgreed: Bool
    ) throws -> RescueState {
        try RescueState(revision: removalRevision(db, id: id, kind: kind),
                        moduleExportAgreed: moduleExportAgreed,
                        agreed: moduleExportAgreed ? nil : Self.agreedItems(db, moduleID: id),
                        pending: Self.pendingKeys(db, id: id, kind: kind))
    }

    private enum RemovalPreparation {
        case absent, changed
        case remove(RescueState, LampModuleRescue)
    }

    private func prepareRescue(
        _ db: Database, module: LampEditableModule, state: RescueState
    ) throws -> LampModuleRescue {
        var rescue = LampModuleRescue(module: module)
        // Test an unlisted row with any pending conflict in the module.
        // If even that row goes, skip the scan. Its second is immaterial.
        guard LampSyncEditableModules.removalFate(
            pendingConflict: !state.pending.isEmpty, exportAgreed: state.moduleExportAgreed,
            agreedSecond: nil, second: 0, authored: true
        ) == .rescued else { return rescue }
        let sql = module.kind == .notes ? """
            SELECT * FROM personal_notes WHERE module_id = ? AND \(Self.moduleNoteKeyMatches) ORDER BY verse_id
            """ : """
            SELECT * FROM personal_devotionals WHERE module_id = ? ORDER BY id
            """
        let rows = try Row.fetchCursor(db, sql: sql, arguments: [module.id])
        while let row = try rows.next() {
            // Check agreement before decoding a writing to inspect its content.
            guard state.needsRescue(row, authored: true) else { continue }
            if module.kind == .notes {
                rescue.notes.append(makeVerseNote(row))
            } else {
                let writing = makePersonalDevotional(row, moduleName: module.name)
                guard state.needsRescue(row, authored: Self.hasAuthoredContent(writing)) else { continue }
                rescue.writings.append(writing)
            }
        }
        return rescue
    }

    /// Save a draft whose notes module disappeared while its editor was open.
    /// Replace only the last rescue or recovery for this module and verse
    /// while the My Notes note is unchanged. Otherwise append and record
    /// what was there so the next recovery can replace this draft.
    /// Returns nil for an empty draft. Otherwise switch to the returned My Notes
    /// note and tell the reader directly about any append or lost pictures.
    /// Only the destination records a save. No sync notice is queued.
    /// Words the database would cut short throw, and nothing is written.
    public func recoverNote(
        _ draft: LampVerseNote
    ) throws -> (note: LampVerseNote, appended: Bool, droppedPictures: Bool)? {
        try recoverNote(draft, over: nil, knowsHeld: false)
    }

    /// For a client that knows the version its draft held: the stored note
    /// the draft was begun from or last told of, or nil where there was none.
    /// The rescue or recovery is replaced only when it is that version's, so
    /// a newer one another writer left in the module is kept, with the draft
    /// under it. It is that version's when My Notes says what rescuing `held`
    /// would have written there. Save times don't tell: two writers can save
    /// in one second, and sync can date the same words again. If My Notes
    /// already says what the draft does, it is left as it is.
    public func recoverNote(
        _ draft: LampVerseNote, over held: LampVerseNote?
    ) throws -> (note: LampVerseNote, appended: Bool, droppedPictures: Bool)? {
        try recoverNote(draft, over: held, knowsHeld: true)
    }

    private func recoverNote(
        _ draft: LampVerseNote, over held: LampVerseNote?, knowsHeld: Bool
    ) throws -> (note: LampVerseNote, appended: Bool, droppedPictures: Bool)? {
        let edit = VerseNoteEdit(title: draft.title, content: draft.content, footnotes: draft.footnotes)
        guard !edit.isEmpty else { return nil }
        // Before a list of pictures that can't be read is dropped.
        try Self.requireStorableWords(title: draft.title, content: draft.content, mediaJSON: draft.mediaJSON)
        // The verse may still be in the deletion ledger. Keep the
        // pictures we check until the new row owns them.
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let files = LampRescueFiles(root: rootURL, staging: importStagingURL)
        var dropped = false
        // The module folder has been swept. Keep pictures already held by the verse.
        let note = try LampModuleRescue.copyNote(draft, from: Self.noteMediaOwnerID(draft.reference),
                                                using: files, dropped: &dropped)
        // Whether My Notes says what rescuing `version` over `before` would have
        // written there, and `loses` whether that would lose a picture.
        func isRescue(
            _ current: LampVerseNote, of version: LampVerseNote, over before: LampVerseNote?, loses: inout Bool
        ) throws -> Bool {
            var lost = false
            let copy = try LampModuleRescue.copyNote(version, from: Self.noteMediaOwnerID(version.reference),
                                                     using: files, dropped: &lost)
            let recovery = try LampModuleRescue.recoverNote(copy, under: before, writtenAs: current, dropped: &lost)
            guard try Self.saysTheSame(current, recovery) else { return false }
            loses = loses || lost
            return true
        }
        return try openUserDatabase().write { db in
            let current = try myNote(db, reference: note.reference)
            let key = Self.noteID(moduleID: draft.moduleID, reference: draft.reference)
            if knowsHeld, let current, try isRescue(current, of: note, over: nil, loses: &dropped) {
                return (current, false, dropped)
            }
            if let current, let link = try Row.fetchOne(db, sql: """
                SELECT before_json, new_second FROM rescued_items
                WHERE kind = ? AND module_id = ? AND item_key = ? AND new_key = ?
                """, arguments: [LampModuleKind.notes.rawValue, draft.moduleID, key, current.id]) {
                let json: String? = link["before_json"]
                let before = json.flatMap(LampSyncConflictPayload.note(from:))
                // An unreadable snapshot cannot safely replace anything.
                let isReadable = json == nil || before != nil
                if isReadable, knowsHeld, try isRescue(current, of: note, over: before, loses: &dropped) {
                    return (current, before != nil, dropped)
                }
                // Sync can date the same words again, so only a replacement asks for the rescue's own second.
                let isUntouched = Self.wholeSecond(current.lastModified) == link["new_second"] as Int
                var ignored = false
                if isReadable, isUntouched,
                   try !knowsHeld || held.map({ try isRescue(current, of: $0, over: before, loses: &ignored) }) == true {
                    let saved = try saveRescuedNote(db, note, under: before, dropped: &dropped)
                    try db.execute(sql: """
                        UPDATE rescued_items SET new_second = ? WHERE kind = ? AND item_key = ?
                        """, arguments: [Self.wholeSecond(saved.lastModified), LampModuleKind.notes.rawValue, key])
                    return (saved, before != nil, dropped)
                }
            }
            let saved = try saveRescuedNote(db, note, under: current, dropped: &dropped)
            try Self.linkRescue(db, kind: .notes, moduleID: draft.moduleID, key: key,
                                oldSecond: Self.wholeSecond(draft.lastModified), to: saved.id, at: saved.lastModified,
                                before: current.map(LampSyncConflictPayload.encode))
            return (saved, current != nil, dropped)
        }
    }

    private struct RescuedWriting {
        let id: String
        let oldSecond: Int
        let newSecond: Int
        let storedSecond: Int

        func matches(_ savedAt: Date?) -> Bool {
            savedAt.map(LampLibrary.wholeSecond) == oldSecond && storedSecond == newSecond
        }
    }

    private static func rescuedWriting(_ db: Database, for draft: LampDevotional) throws -> RescuedWriting? {
        try Row.fetchOne(db, sql: """
            SELECT new_key, old_second, new_second, last_modified
            FROM rescued_items JOIN personal_devotionals ON id = new_key
            WHERE kind = ? AND item_key = ? AND rescued_items.module_id = ? AND personal_devotionals.module_id = ?
            """, arguments: [LampModuleKind.devotional.rawValue, draft.id, draft.moduleID, LampPersonalModule.writing.id])
            .map { RescuedWriting(id: $0["new_key"], oldSecond: $0["old_second"],
                                  newSecond: $0["new_second"], storedSecond: $0["last_modified"]) }
    }

    /// Save a draft whose writing module disappeared while its editor was open.
    /// Pass the revision the editor held, or nil for a never-stored draft.
    /// An unchanged rescue of that revision receives the edit. Otherwise both
    /// copies are kept. Switch to the returned ID and media, and tell the reader
    /// the destination and any picture loss. An empty draft returns nil.
    /// Serialize saves with storing pictures and recordings, including registering
    /// their metadata. Recovery can move the writing and sweep its old folder.
    /// No sync notice or old-key save is made. A writing deleted on this device,
    /// alone or with its module, returns nil too: nothing may bring it back.
    /// Then call `copyRecoveredWorkspace(of:)`, once nothing else can open
    /// the new writing.
    ///
    /// Reserve the rescued ID before switching editors. A refusal keeps the
    /// edit beside the rescued copy. The callback runs outside the module lock.
    /// Recheck the link under it.
    ///
    /// The draft's documents, marks and pictures go to the new writing at once
    /// unless `inUse` names the draft's ID, or can't say: they are then someone
    /// else's too, and go with a later pass. Leave out the editor recovering
    /// it. A library that moves no files asks nobody.
    public func recoverWriting(
        _ draft: LampDevotional, savedAt: Date?, reserving reserve: @Sendable (String) async -> Bool,
        inUse: LampSyncWritingFiles.InUse? = nil
    ) async throws -> LampWritingRecovery? {
        var reserved: String?
        if let savedAt, let link = try await openUserDatabase().read({ try Self.rescuedWriting($0, for: draft) }),
           link.matches(savedAt), await reserve(link.id) {
            reserved = link.id
        }
        let lock = try lockModuleIDs()
        let queue = try openUserDatabase()
        guard let (recovery, movesFiles) = try saveRecovery(
            draft, savedAt: savedAt, in: queue, mayFollow: { LampExactID.same($0, reserved) }
        ) else { return nil }
        if movesFiles, movesWritingFiles {
            await finishRecovery(of: draft.id, queue: queue, asking: inUse, cleanup: writingCleanup(for: [draft.id]), lock: lock)
        } else {
            lock.unlock()
        }
        return recovery
    }

    // As in `finishRemovedWritings`, nothing here needs the library's actor.
    private nonisolated func finishRecovery(
        of id: String, queue: DatabaseQueue, asking: LampSyncWritingFiles.InUse?,
        cleanup: WritingCleanup, lock: sending LampFileLock
    ) async {
        defer { lock.unlock() }
        let inUse = await Self.writingsInUse(inLibraryAt: rootURL, sampled: [], asking: asking)
        finishWritingMoves(queue, ids: [LampExactID(id)], inUse: inUse, cleanup: cleanup)
    }

    /// Gives a recovered writing its chats, versions and skill choice, from
    /// the ID its draft had. The editor waits for these, so that its chat is
    /// there when it opens. The rest needs the server's names and comes with
    /// the next pass, as does whatever fails here.
    public func copyRecoveredWorkspace(of id: String) async {
        do {
            try await copyWorkspaces(only: id, manifest: nil) { _, message, detail in
                Self.logWritingCleanupFailure([message, detail].compactMap { $0 }.joined(separator: " "))
            }
        } catch { Self.logWritingCleanupFailure("Could not copy a recovered writing’s workspace. Sync will retry.") }
    }

    /// Call under the module lock. Says too whether the draft's files are the
    /// new writing's to take: not where a row still has them.
    private func saveRecovery(
        _ draft: LampDevotional, savedAt: Date?, in queue: DatabaseQueue, mayFollow: (String) -> Bool
    ) throws -> (LampWritingRecovery, movesFiles: Bool)? {
        guard Self.hasAuthoredContent(draft) else { return nil }
        let key = LampBookMediaFiles.fileSystemKey(draft.id)
        let claimed = try queue.read { db in
            let ids = try String.fetchCursor(db, sql: "SELECT id FROM personal_devotionals")
            while let id = try ids.next() {
                if LampBookMediaFiles.fileSystemKey(id) == key { return true }
            }
            return false
        }
        let link = try queue.read { try Self.rescuedWriting($0, for: draft) }
        let files = LampRescueFiles(root: rootURL, staging: importStagingURL)
        defer { files.discardUncommittedCopies() }
        if let link, link.matches(savedAt), mayFollow(link.id) {
            var copy = try LampModuleRescue.copyWriting(draft, using: files, claimed: claimed,
                                                        rescuedID: link.id, follow: true)
            let result = try queue.write { db -> PersonalDevotionalWrite in
                if try LampAbsentWritings.isDeletedHere(db, draft.id) { return .deletedHere }
                // A sync can install even an earlier second during the file copy.
                guard try Int.fetchOne(db, sql: Self.heldWritingRevisionStatement,
                                       arguments: [link.id]) == link.newSecond else { return .refused }
                let write = try writePersonalDevotional(
                    copy.writing, preserveLastModified: false, condition: nil,
                    notNewerThan: Date(timeIntervalSince1970: Double(link.newSecond)),
                    mustBeStored: true, importingIn: db)
                if case .written(_, let stored?) = write {
                    try recordWritingMove(db, from: draft.id, to: stored.id, movesFiles: !claimed)
                }
                return write
            }
            if case .written(_, let stored?) = result {
                copy.writing = stored
                files.commit()
                return (copy, !claimed)
            }
            if case .deletedHere = result { return nil }
            files.discardUncommittedCopies()
        }
        var copy = try LampModuleRescue.copyWriting(draft, using: files, claimed: claimed, rescuedID: link?.id)
        let saved = try queue.write { [writing = copy.writing] db -> LampDevotional? in
            if try LampAbsentWritings.isDeletedHere(db, draft.id) { return nil }
            let stored = try saveRescuedWriting(db, writing)
            try recordWritingMove(db, from: draft.id, to: stored.id, movesFiles: !claimed)
            return stored
        }
        guard let saved else { return nil }
        copy.writing = saved
        files.commit()
        return (copy, !claimed)
    }

    private func myNote(_ db: Database, reference: Int) throws -> LampVerseNote? {
        let id = Self.noteID(moduleID: LampPersonalModule.notes.id, reference: reference)
        return try Row.fetchOne(db, sql: """
            SELECT * FROM personal_notes WHERE module_id = ? AND verse_id = ? AND id = ?
            """, arguments: [LampPersonalModule.notes.id, reference, id]).map(makeVerseNote)
    }

    private func saveRescuedNote(
        _ db: Database, _ note: LampVerseNote, under existing: LampVerseNote?, dropped: inout Bool
    ) throws -> LampVerseNote {
        let recovered = try LampModuleRescue.recoverNote(note, under: existing, dropped: &dropped)
        return try writeVerseNote(db, recovered, preserveLastModified: false)
    }

    @discardableResult
    private func saveRescuedWriting(_ db: Database, _ writing: LampDevotional) throws -> LampDevotional {
        guard case .written(_, let stored?) = try writePersonalDevotional(
            writing, preserveLastModified: false, condition: .some(nil), importingIn: db
        ) else { throw LampLibraryError.invalidPersonalContent(Self.otherWritingModule) }
        return stored
    }

    // An open editor may save beside a rescue. Its own destination then
    // takes the place of the one waiting for the editor to close. A writing
    // held under another case of the old ID keeps the files. The workspace
    // is by exact ID, and is copied to both destinations.
    private func recordWritingMove(_ db: Database, from old: String, to new: String, movesFiles: Bool = true) throws {
        if movesFiles {
            try db.execute(sql: "INSERT OR REPLACE INTO writing_file_moves (old_id, new_id) VALUES (?, ?)",
                           arguments: [old, new])
            // What still waits to go to a writing goes on with it.
            try db.execute(sql: "UPDATE writing_file_moves SET new_id = :new WHERE new_id = :old AND old_id <> :new",
                           arguments: ["old": old, "new": new])
        }
        if movesWritingFiles { try LampWorkspaceCopies.record(db, from: old, to: new) }
    }

    /// The folders of deleted writings wait for every server in use
    /// (`LampSyncWorkspaceGate`). The phone keeps none, and has no such table.
    ///
    /// A pass says so itself. A client that asks the server anything before
    /// its pass says so first, since that can fail too.
    public func beganPass(at source: String, account: String?) throws {
        #if !os(iOS)
        try LampSyncWorkspaceGate.began(at: source, account: account, in: openUserDatabase())
        #endif
    }

    private var workspaceAttempt: LampSyncWorkspaceGate.Attempt?

    /// Installs, adoption and new writing rows all need this lock. Reading
    /// modules first lets existing rows be saved during the walk. The write
    /// transaction then sees those saves and keeps the rows stable to commit.
    /// `asking` is asked in between, under the lock, for the writings in use.
    /// `inUse` is what the caller had been told already. `isAsListed` is what
    /// `LampSyncWorkspaceGate.isAsListed` said of the server today, or nil
    /// before it is asked, which the result says when to do. Without `trash`
    /// it never does, and no folder's last day is over or anything moved.
    func countWorkspaceDays(
        source: String, account: String?, inUse: Set<String>?, asking: LampSyncWritingFiles.InUse?,
        ledgerMerged: Bool, manifest: LampSyncLibraryManifest, records: LampSyncFileRecords?,
        log: @escaping LampSyncLog = { _, _, _ in }, isAsListed: Bool? = nil, trash: LampSyncWorkspaceGate.Trash? = nil
    ) async throws -> LampSyncWorkspaceGate.Result {
        typealias Gate = LampSyncWorkspaceGate
        guard let account else { return .init(gaps: [.account]) }
        guard let lock = try? lockModuleIDs() else { return .init(gaps: [.lock]) }
        Gate.didLock?(lock)
        guard lock.acquired else { return .init(gaps: [.lock]) }
        // Before the database is, so that a library put in this one's place
        // from here on isn't taken for it.
        let opened = try? Gate.Library(at: rootURL)
        let queue: DatabaseQueue
        do {
            queue = try openUserDatabase()
        } catch {
            lock.unlock()
            return .init(gaps: [.userDatabase])
        }
        Gate.beforeReading?()
        let gate = Gate(source: source, account: account,
                        ledgerMerged: ledgerMerged, manifest: manifest, records: records,
                        root: rootURL, opened: opened, files: fileManager, storageKey: storageKey(for:),
                        turnLedger: { try self.turnLedger($0, to: $1) })
        let (result, attempt) = try await countWorkspaceDays(
            gate, in: queue, now: Self.nowMilliseconds(), attempt: workspaceAttempt,
            inUse: inUse, asking: asking, log: log, isAsListed: isAsListed, trash: trash, lock: lock)
        workspaceAttempt = attempt
        return result
    }

    // A writer may already be blocking the library actor on this lock, so
    // nothing here may need that actor until the lock is let go.
    private nonisolated func countWorkspaceDays(
        _ gate: LampSyncWorkspaceGate, in queue: DatabaseQueue, now: Int64, attempt: LampSyncWorkspaceGate.Attempt?,
        inUse: Set<String>?, asking: LampSyncWritingFiles.InUse?, log: LampSyncLog, isAsListed: Bool?,
        trash: LampSyncWorkspaceGate.Trash?, lock: sending LampFileLock
    ) async throws -> (LampSyncWorkspaceGate.Result, LampSyncWorkspaceGate.Attempt?) {
        defer { lock.unlock() }
        try Task.checkCancellation()
        var attempt = attempt
        do {
            let root = rootURL
            let presentations = isAsListed == true ? gate.readPresentations(log) : nil
            if isAsListed == false {
                log(.warning, "Deleted writings' folders stay, because the server's files aren't as its list has them", nil)
            }
            var result = try await gate.count(
                queue, now: now, attempt: &attempt, presentations: presentations, mayAsk: isAsListed == nil && trash != nil,
                log: log
            ) {
                await Self.writingsInUse(inLibraryAt: root, sampled: inUse, asking: asking)
            }
            if let trash {
                await gate.remove(&result, on: now / 86_400_000, in: queue, asking: {
                    Self.writingsInUse(inLibraryAt: root, sampled: inUse, asking: asking)
                }, presentations: presentations, log: log, to: trash)
            }
            return (result, attempt)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return (.init(gaps: [.userDatabase]), attempt)
        }
    }

    /// Read the rows together because a recovery can change both the owner
    /// and the move journal. The portable ledger's String keys can coalesce
    /// two SQLite IDs that have different workspace hashes.
    func workspaceOwners() throws -> LampSyncWorkspaceInventory.Owners {
        var owners = try openUserDatabase().read { db in
            var owners = LampSyncWorkspaceInventory.Owners()
            for id in try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals") {
                owners.held.insert(LampExactID(id))
            }
            for row in try Row.fetchAll(db, sql: "SELECT old_id, new_id FROM writing_file_moves") {
                owners.moving.insert(LampExactID(row["old_id"]))
                owners.moving.insert(LampExactID(row["new_id"]))
            }
            for link in try LampWorkspaceCopies.incomplete(db) {
                owners.moving.formUnion([LampExactID(link.old), LampExactID(link.new)])
            }
            owners.awaiting = Set(try LampAbsentWritings.awaiting(db).map { LampExactID($0) })
            let rows = try Row.fetchCursor(db, sql: """
                SELECT item_key, present_since, deleted_at FROM personal_sync_ledger WHERE kind = ?
                """, arguments: [LampPersonalItemKind.devotional.rawValue])
            while let row = try rows.next() {
                owners.ledger[LampExactID(row["item_key"])] = .init(
                    presentSince: row["present_since"], deletedAt: row["deleted_at"])
            }
            return owners
        }
        // The ordinary listing leaves out a module it can't read. Any one of
        // them could hold a writing the ledger would otherwise mark as deleted.
        let modules: [LampInstalledModule]
        do {
            modules = try installedModules(onUnreadable: { owners.unreadableInstalls.insert($0) })
            owners.unreadableInstalls.formUnion(try archivesWithoutDatabases())
        } catch {
            owners.unreadableModuleList = true
            return owners
        }
        for module in modules where module.kind == .devotional {
            do {
                try openDatabase(moduleID: module.id).read { db in
                    let rows = try String.fetchCursor(db, sql: "SELECT id FROM devotional_entries")
                    while let id = try rows.next() { owners.held.insert(LampExactID(id)) }
                }
            } catch {
                let file = (try? databaseURL(moduleID: module.id)) ?? installedFileURLs(for: module.id).database
                owners.unreadableInstalls.insert(file.lastPathComponent)
            }
        }
        return owners
    }

    // Hashing the ledger can take much longer than reading it. Only the
    // read runs on this actor, and the hashing holds up neither the library
    // nor the actor that saves drafts and chats.
    nonisolated func workspaceOwnerIndex(
        open: Set<LampExactID>,
        directoryName: @Sendable (String) -> String = { LampWritingWorkspaceLayout.directoryName(for: $0) }
    ) async throws -> LampSyncWorkspaceInventory.OwnerIndex {
        try await workspaceOwners().index(open: open, directoryName: directoryName)
    }

    private static func pendingWritingMoveSourceIDs(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT old_id FROM writing_file_moves")
    }

    func pendingWritingMoveSourceIDs() throws -> [String] {
        try openUserDatabase().read(Self.pendingWritingMoveSourceIDs)
    }

    // A recovery writes its new row and the move together. Read both in
    // one snapshot under the module lock, including moves left by a retry.
    // What a workspace's first copy still needs is as good as on its way.
    static func writingSweepRows(in database: DatabaseQueue) throws -> LampSyncWritingFiles.Rows {
        try database.read { db in
            (try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals"),
             try pendingWritingMoveSourceIDs(db) + LampWorkspaceCopies.incomplete(db).map(\.old),
             // Read-only, a library no build with this table has opened.
             try db.tableExists("absent_writings") ? LampAbsentWritings.awaiting(db) : [])
        }
    }

    /// Asks the client which writings it is using, and adds what the caller
    /// had been told already and the imports under way. Nil once anyone
    /// couldn't say. Ask under the module lock, and act before letting it go.
    @MainActor private static func writingsInUse(
        inLibraryAt root: URL, sampled: Set<String>?, asking inUse: LampSyncWritingFiles.InUse?
    ) -> Set<String>? {
        guard let now = inUse?(), let sampled else { return nil }
        return now.union(sampled).union(LampWritingImportHolds.open(in: root))
    }

    /// The one answer to whether a writing's files may be removed or moved.
    ///
    /// The rows are read after the client has answered: an editor can put its
    /// writing back and close, and is then seen as the one or the other. The
    /// rows the caller read earlier still count, unless their files are now to
    /// follow them: a source seen at gather may have been deleted again, and
    /// only a current row can resume sync for it.
    ///
    /// `toMove` is for moving a writing's own documents, marks and pictures. A
    /// move still to be made, and a save waiting for its writing, keep files
    /// from a sweep so that they can go with that move.
    private nonisolated static func writingSweep(
        in database: DatabaseQueue, held earlier: Set<String> = [], inUse: Set<String>?, toMove: Bool = false
    ) throws -> LampSyncWritingFiles.Sweep {
        var rows = try writingSweepRows(in: database)
        if toMove { (rows.moving, rows.awaiting) = ([], []) }
        let moving = Set(rows.moving.map(LampBookMediaFiles.fileSystemKey))
        rows.held += earlier.filter { moving.isEmpty || !moving.contains(LampBookMediaFiles.fileSystemKey($0)) }
        return .init(rows: rows, inUse: inUse, apart: try database.read(LampWaitingWritings.deletedElsewhere))
    }

    /// Runs `act` with what a sweep may take, which stands until it is done.
    nonisolated func sweepingWritings<Swept>(
        asking inUse: LampSyncWritingFiles.InUse?, fileManager: FileManager,
        _ act: (LampSyncWritingFiles.Sweep) throws -> Swept
    ) async throws -> Swept {
        let database = try await openUserDatabase()
        let lock = try Self.lockModuleIDs(at: rootURL, using: fileManager)
        defer { lock.unlock() }
        let inUse = await Self.writingsInUse(inLibraryAt: rootURL, sampled: [], asking: inUse)
        try Task.checkCancellation()
        return try act(Self.writingSweep(in: database, inUse: inUse))
    }

    /// Removes the decks of writings that have been deleted, for a client that
    /// won't wait for its next pass to do it. Gives the IDs of those that went.
    ///
    /// `afterRemovingDecks` runs once decks have gone, for whatever the client
    /// keeps beside them.
    @discardableResult
    public nonisolated func removeDecksOfDeletedWritings(
        inUse: @escaping LampSyncWritingFiles.InUse, fileManager: FileManager = .default,
        afterRemovingDecks: @Sendable () throws -> Void
    ) async throws -> [String] {
        let ledger = try await personalDeletionLedger()
        return try await sweepingWritings(asking: inUse, fileManager: fileManager) { sweep in
            try LampPresentationDeckSync.removeDecksOfDeletedWritings(
                sweep: sweep, deletedWritings: ledger, in: rootURL, fileManager: fileManager,
                keeps: .init(held: sweep.rows.held, ledger: ledger), log: { _, _, _ in },
                afterRemovingDecks: afterRemovingDecks
            ).removed
        }
    }

    // The move journal and picture cleanup must make the same decision.
    // Sample once under the module lock. An import starting later cannot
    // place its first picture until we unlock.
    private struct WritingCleanup {
        let fileManager: FileManager
        let installed: Set<String>
        /// Folders an installed module that can't be read might own.
        let unsure: Set<String>
        let imports: Set<String>
        let importingKeys: Set<String>
    }

    private func writingCleanup(for ids: [String], imports: Set<String>? = nil) -> WritingCleanup {
        let imports = imports ?? LampWritingImportHolds.open(in: rootURL)
        let keys = Set(ids.map(LampBookMediaFiles.fileSystemKey))
        let owners = installedFolderOwners(among: keys)
        return WritingCleanup(
            fileManager: fileManager, installed: installedWritingFolders(owners, among: keys),
            unsure: unsureFolders(owners, among: keys), imports: imports,
            importingKeys: Set(imports.map(LampBookMediaFiles.fileSystemKey))
        )
    }

    /// A client keeping files outside the library supplies both stores.
    /// `inUse` is its answer as `LampSyncWritingFiles.InUse` gives it.
    public func moveRescuedWritingFiles(
        in files: LampSyncWritingFiles? = nil, device: String?, inUse: Set<String>?,
        queueRemovals: (@Sendable ([String: Int64]) throws -> Void)? = nil
    ) throws {
        guard movesWritingFiles || files != nil else { return }
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let cleanup = try writingCleanup(for: pendingWritingMoveSourceIDs())
        let made = try moveWritingFiles(try openUserDatabase(), in: files, device: device, inUse: inUse, cleanup: cleanup,
                                        queueRemovals: queueRemovals)
        if let failure = made.failure { throw failure }
    }

    /// Whether a move of the old ID's files to `new` waits, and could be made
    /// but for who is using them.
    static func moveWaits(_ db: Database, from old: String, to new: String, inLibraryAt root: URL) throws -> Bool {
        let key = LampBookMediaFiles.fileSystemKey(old)
        guard try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM writing_file_moves WHERE old_id = ? AND new_id = ?)", arguments: [old, new]
        ) == true, !LampWritingImportHolds.open(in: root).contains(where: { LampBookMediaFiles.fileSystemKey($0) == key })
        else { return false }
        let held = try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals")
        return held.contains { LampExactID.same($0, new) } && !held.contains { LampBookMediaFiles.fileSystemKey($0) == key }
    }

    /// Moves whose destination has gone, for documents the person saved since.
    private static func writingMovesToNowhere(_ db: Database) throws -> [String] {
        let waiting = Set(try LampAbsentWritings.awaiting(db).map(LampExactID.init))
        guard !waiting.isEmpty else { return [] }
        return try String.fetchAll(db, sql: """
            SELECT old_id FROM writing_file_moves WHERE new_id NOT IN (SELECT id FROM personal_devotionals)
            """).filter { waiting.contains(LampExactID($0)) }
    }

    /// The journal, with a move added for each document saved after its own
    /// move had ended. One saved while a move waits must not follow it to a
    /// writing deleted since. It goes to the last one still kept, or stays.
    private func writingMovesDue() throws -> [String] {
        let queue = try openUserDatabase()
        if try queue.read({ try !LampWorkspaceCopies.lateSaves($0).isEmpty || !Self.writingMovesToNowhere($0).isEmpty }) {
            try queue.write { db in
                for old in try Self.writingMovesToNowhere(db) {
                    try db.execute(sql: "DELETE FROM writing_file_moves WHERE old_id = ?", arguments: [old])
                }
                for link in try LampWorkspaceCopies.lateSaves(db) {
                    // One still waiting has the later destination.
                    try db.execute(sql: "INSERT OR IGNORE INTO writing_file_moves (old_id, new_id) VALUES (?, ?)",
                                   arguments: [link.old, link.new])
                }
            }
        }
        return try queue.read(Self.pendingWritingMoveSourceIDs)
    }

    /// `isMoreLeft` is set, whether or not this throws, where moves were left
    /// for another pass: one takes files from only so many writings
    /// (`writingMovesPerPass`).
    func replayWritingMoves(
        device: String?, inUse: inout Set<String>?, isMoreLeft: inout Bool, asking: LampSyncWritingFiles.InUse?
    ) async throws {
        guard movesWritingFiles else { return }
        let lock = try lockModuleIDs()
        let ids = try writingMovesDue()
        guard !ids.isEmpty else { return }
        try await replayWritingMoves(
            try openUserDatabase(), device: device, inUse: &inUse, isMoreLeft: &isMoreLeft, asking: asking,
            cleanup: writingCleanup(for: ids), lock: lock
        )
    }

    private nonisolated func replayWritingMoves(
        _ queue: DatabaseQueue, device: String?, inUse: inout Set<String>?, isMoreLeft: inout Bool,
        asking: LampSyncWritingFiles.InUse?, cleanup: WritingCleanup, lock: sending LampFileLock
    ) async throws {
        defer { lock.unlock() }
        // Keep the answer even if a different move fails.
        inUse = await Self.writingsInUse(inLibraryAt: rootURL, sampled: inUse, asking: asking)
        try Task.checkCancellation()
        let made = try moveWritingFiles(queue, in: nil, device: device, inUse: inUse, cleanup: cleanup,
                                        limit: Self.writingMovesPerPass, queueRemovals: nil)
        isMoreLeft = made.isMoreLeft
        if let failure = made.failure { throw failure }
    }

    /// The module lock is held throughout, and pictures can be large.
    @TaskLocal static var writingMovesPerPass = 25

    /// Gives each rescued writing what `LampWorkspaceCopies` hasn't copied
    /// yet. Pass the manifest from a pass, or nil outside one.
    func copyWorkspaces(
        only id: String? = nil, manifest: LampSyncLibraryManifest?, syncsFiles: Bool = true, syncsDecks: Bool = true,
        log: @escaping LampSyncLog
    ) async throws {
        guard movesWritingFiles else { return }
        try await LampWorkspaceCopies.run(.init(
            root: rootURL, queue: openUserDatabase(), fileManager: fileManager,
            manifest: manifest, syncsFiles: syncsFiles, syncsDecks: syncsDecks, log: log
        ), only: id.map(LampExactID.init))
    }

    // A file failure after commit cannot undo a save. Retry at gather, when
    // the client can also tell us which other editors are still open.
    private nonisolated func finishWritingMoves(
        _ queue: DatabaseQueue, ids: Set<LampExactID>, inUse: Set<String>?, cleanup: WritingCleanup
    ) {
        guard movesWritingFiles, !ids.isEmpty else { return }
        do {
            let made = try moveWritingFiles(queue, only: ids, in: nil, device: nil, inUse: inUse, cleanup: cleanup,
                                            queueRemovals: nil)
            if let failure = made.failure { throw failure }
        } catch { Self.logWritingCleanupFailure("Could not finish moving rescued writing files. Sync will retry.") }
    }

    /// Past `limit` the rest of the moves stay in the journal, and more are
    /// left. Only one that took something from the old writing counts, so
    /// those that can never finish leave the others their turn. `failure` is
    /// the last move's that failed; the others went on.
    private nonisolated func moveWritingFiles(
        _ queue: DatabaseQueue, only ids: Set<LampExactID>? = nil,
        in stores: LampSyncWritingFiles?, device: String?, inUse: Set<String>?, cleanup: WritingCleanup,
        limit: Int = .max, queueRemovals: (@Sendable ([String: Int64]) throws -> Void)?
    ) throws -> (isMoreLeft: Bool, failure: Error?) {
        // A writing's own documents go before the ones it was still to be
        // given, and so keep their names. Its links say which are which, in
        // the order they were made. The journal's own order doesn't: a late
        // save puts an earlier move back in it.
        let moves = try queue.read { db in
            let links = try LampWorkspaceCopies.links(db).enumerated().map {
                ([LampExactID($0.element.old), LampExactID($0.element.new)], $0.offset)
            }
            let place = Dictionary(links, uniquingKeysWith: { first, _ in first })
            return try Row.fetchAll(db, sql: "SELECT old_id, new_id FROM writing_file_moves ORDER BY rowid DESC").map {
                (old: $0["old_id"] as String, new: $0["new_id"] as String)
            }.enumerated().sorted {
                let one = place[[LampExactID($0.element.old), LampExactID($0.element.new)]] ?? .max
                let other = place[[LampExactID($1.element.old), LampExactID($1.element.new)]] ?? .max
                return (one, $0.offset) < (other, $1.offset)
            }.map(\.element)
        }
        guard !moves.isEmpty else { return (false, nil) }
        // An import can still roll back. Leave its move in the journal
        // until a row owns the originals or a retry can clear them.
        let owners = try Self.writingSweep(in: queue, inUse: inUse, toMove: true)
        let files = stores ?? LampSyncWritingFiles(libraryRoot: rootURL)
        let now = Date(timeIntervalSince1970: Double(Self.nowMilliseconds()) / 1_000)
        var failure: Error?
        func retire(_ db: Database, _ old: String, _ new: String) throws {
            try db.execute(sql: "DELETE FROM writing_file_moves WHERE old_id = ? AND new_id = ?", arguments: [old, new])
        }
        let pictures = LampRescueFiles(root: rootURL, staging: rootURL.appendingPathComponent(
            Self.importStagingFolderName, isDirectory: true))
        var finished = [(old: String, new: String, media: LampMovedWritingMedia)]()
        var worked = 0, isMoreLeft = false
        for (old, new) in moves where ids?.contains(LampExactID(old)) != false {
            try Task.checkCancellation()
            do {
                if cleanup.importingKeys.contains(LampBookMediaFiles.fileSystemKey(old)) || owners.isDraft(old) { continue }
                guard owners.sweeps(old) else {
                    try queue.write { try retire($0, old, new) }
                    continue
                }
                guard worked < limit else {
                    isMoreLeft = true
                    continue
                }
                let heldFiles = files.holdsFiles(of: old)
                // Before the documents, whose links then name the copies.
                let media = LampMovedWritingMedia(from: old, to: new, using: pictures) {
                    (try? files.documents.documents(writingID: new).map(\.data)) ?? []
                }
                if !media.isComplete {
                    Self.logWritingCleanupFailure("Could not copy a rescued writing’s pictures and recordings. Sync will retry.")
                }
                defer { if media.hasPlaced || heldFiles && !files.holdsFiles(of: old) { worked += 1 } }
                let done = try files.move(
                    from: old, to: new, media: media, device: device, at: now
                ) { paths in
                    if let queueRemovals { return try queueRemovals(paths) }
                    try LampSyncRemovedModules.update(inLibraryAt: rootURL) { removals in
                        // Redating an earlier attempt wakes the next sync
                        // even when the same file still cannot move.
                        for (path, stamp) in paths where removals.removedAt[path] == nil {
                            removals.record(path, at: stamp)
                        }
                    }
                }
                if done { finished.append((old, new, media)) }
            } catch { failure = error }
        }
        // Two IDs can share the folder of originals, so it stays until every
        // move naming it has finished and has all its copies. Only these rows
        // name it, so each goes once the pictures have, or once they are known
        // to belong to an installed module.
        if !finished.isEmpty {
            let done = Set(finished.map { LampExactID($0.old) })
            let waiting = Set(try queue.read(Self.pendingWritingMoveSourceIDs)
                .filter { !done.contains(LampExactID($0)) }.map(LampBookMediaFiles.fileSystemKey))
            let sharing = Dictionary(grouping: finished) { LampBookMediaFiles.fileSystemKey($0.old) }.mapValues { $0.map(\.media) }
            var proved: Set<String> = []
            for (old, new, _) in finished {
                try Task.checkCancellation()
                let key = LampBookMediaFiles.fileSystemKey(old)
                // Reading them all can take a while, so before the transaction,
                // and only for a folder that could go now.
                if proved.insert(key).inserted, !waiting.contains(key), !cleanup.unsure.contains(key),
                   let media = sharing[key], media.allSatisfy(\.isComplete) {
                    for one in media { one.proveCopies() }
                }
                do {
                    // Looked for and retired in one transaction. A document
                    // saved since the move listed the folder is seen here,
                    // and the next move takes it, or its save is recorded
                    // after this and waits again.
                    try queue.write { db in
                        guard !files.holdsFiles(of: old) else { return }
                        Self.afterMoveLook?()
                        try LampAbsentWritings.endWait(db, old, keptAs: new)
                        // One added since the copy goes with the next move.
                        guard !waiting.contains(key), sharing[key]?.allSatisfy({ $0.canClear() }) == true else { return }
                        // Another writing can want the shared folder by now.
                        // It keeps the pictures, and this move is still done.
                        let cleared = try cleanup.unsure.contains(key)
                            ? !hasWritingPictures(old, fileManager: cleanup.fileManager)
                            : LampAbsentWritings.wanted(db, old, sharingFiles: true) != nil
                                || removeDeletedWritingMedia(old, cleanup: cleanup)
                        if cleared { try retire(db, old, new) }
                    }
                } catch { failure = error }
            }
        }
        return (isMoreLeft, failure)
    }

    private static func linkRescue(
        _ db: Database, kind: LampModuleKind, moduleID: String, key: String,
        oldSecond: Int, to newKey: String, at date: Date, before: String? = nil
    ) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO rescued_items
            (kind, item_key, module_id, old_second, new_key, new_second, before_json)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """, arguments: [kind.rawValue, key, moduleID, oldSecond, newKey, wholeSecond(date), before])
    }

    private func saveRescue(_ db: Database, _ rescue: LampModuleRescue) throws -> LampRescueNotice? {
        // A link outlives its notice, but cannot lead to a missing destination.
        try db.execute(sql: """
            DELETE FROM rescued_items WHERE
                (kind = ? AND NOT EXISTS (SELECT 1 FROM personal_notes WHERE id = new_key AND module_id = ?))
                OR (kind = ? AND NOT EXISTS (SELECT 1 FROM personal_devotionals WHERE id = new_key AND module_id = ?))
            """, arguments: [LampModuleKind.notes.rawValue, LampPersonalModule.notes.id,
                             LampModuleKind.devotional.rawValue, LampPersonalModule.writing.id])
        guard !rescue.notes.isEmpty || !rescue.writings.isEmpty else { return nil }
        var appended = false
        var dropped = rescue.droppedPictures
        for note in rescue.notes {
            let existing = try myNote(db, reference: note.reference)
            let saved = try saveRescuedNote(db, note, under: existing, dropped: &dropped)
            try Self.linkRescue(db, kind: rescue.module.kind, moduleID: rescue.module.id, key: note.id,
                                oldSecond: Self.wholeSecond(note.lastModified), to: saved.id, at: saved.lastModified,
                                before: existing.map(LampSyncConflictPayload.encode))
            appended = appended || existing != nil
        }
        for (origin, writing) in zip(rescue.writingOrigins, rescue.writings) {
            let saved = try saveRescuedWriting(db, writing)
            guard let date = saved.lastModified else {
                throw LampLibraryError.invalidPersonalContent("The writing has no save time.")
            }
            try recordWritingMove(db, from: origin.id, to: saved.id)
            try Self.linkRescue(db, kind: rescue.module.kind, moduleID: rescue.module.id, key: origin.id,
                                oldSecond: origin.second, to: saved.id, at: date)
        }
        let notice = LampRescueNotice(
            id: UUID(), moduleName: rescue.module.name, kind: rescue.module.kind,
            noteCount: rescue.notes.count, writingTitles: rescue.writings.map(\.title),
            appended: appended, droppedPictures: dropped,
            destinations: .init(noteReferences: rescue.notes.map(\.reference), writingIDs: rescue.writings.map(\.id),
                                workspaceStayedUnderOldID: rescue.workspaceStayedUnderOldID)
        )
        try db.execute(sql: "INSERT INTO rescue_notices (id, notice) VALUES (?, ?)",
                       arguments: [notice.id.uuidString, try JSONEncoder().encode(notice)])
        return notice
    }

    /// A kind-wide revision would defer this deletion for an unrelated
    /// edit to My Notes or a merge into a different module in the same pass.
    /// Check this module's record and items inside the write that removes them.
    func removeEditableModuleDeletedElsewhere(
        id: String, kind: LampModuleKind, ifUnchangedSince gathered: PersonalRevision?,
        moduleExportAgreed: Bool = false, writingsRemovedByLedger: [String] = [],
        inUse: Set<String>?, asking: LampSyncWritingFiles.InUse?,
        beforeMoving: (@Sendable (URL) -> Void)? = nil,
        onRescue: @Sendable (LampRescueNotice) -> Void = { _ in }
    ) async throws -> Bool {
        let lock = try lockModuleIDs()
        let queue = try openUserDatabase()
        let imports = kind == .devotional ? LampWritingImportHolds.open(in: rootURL) : []
        let result = try commitModuleRemoval(
            queue, id: id, kind: kind, gathered: gathered, moduleExportAgreed: moduleExportAgreed,
            writingsRemovedByLedger: writingsRemovedByLedger, imports: imports, beforeMoving: beforeMoving
        )
        if case .absent = result { return true }
        guard case let .removed(writings, rescued, notice) = result else { return false }
        if let ids = writings {
            await finishRemovedWritings(
                ids, rescued: rescued, queue: queue, inUse: inUse, asking: asking,
                cleanup: writingCleanup(for: ids, imports: imports), lock: lock
            )
        } else {
            lock.unlock()
        }
        if let notice { onRescue(notice) }
        return true
    }

    private enum ModuleRemoval {
        case absent, changed
        case removed([String]?, Set<LampExactID>, LampRescueNotice?)
    }

    private func commitModuleRemoval(
        _ queue: DatabaseQueue, id: String, kind: LampModuleKind, gathered: PersonalRevision?,
        moduleExportAgreed: Bool, writingsRemovedByLedger: [String], imports: Set<String>,
        beforeMoving: (@Sendable (URL) -> Void)?
    ) throws -> ModuleRemoval {
        let prepared = try queue.read { db -> RemovalPreparation in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM editable_modules WHERE id = ? AND kind = ?",
                                             arguments: [id, kind.rawValue]) else { return .absent }
            let state = try rescueState(db, id: id, kind: kind, moduleExportAgreed: moduleExportAgreed)
            guard LampSyncEditableModules.removal(held: true, gathered: gathered, current: state.revision) == .remove
            else { return .changed }
            return .remove(state, try prepareRescue(db, module: Self.editableModule(row), state: state))
        }
        if case .absent = prepared { return .absent }
        guard case .remove(let state, var rescue) = prepared else { return .changed }
        let rescued = Set(rescue.writings.map { LampExactID($0.id) })
        let files = LampRescueFiles(root: rootURL, staging: importStagingURL, beforeMoving: beforeMoving)
        if !imports.isEmpty {
            // A remote module deletion need not carry an item deletion.
            // Without a rescue move there is no journal to retry cleanup.
            let holds = Set(imports.map(LampBookMediaFiles.fileSystemKey))
            let ids = try queue.read {
                try String.fetchAll($0, sql: "SELECT id FROM personal_devotionals WHERE module_id = ?", arguments: [id])
            }
            for old in ids where !rescued.contains(LampExactID(old)) {
                if holds.contains(LampBookMediaFiles.fileSystemKey(old)) { return .changed }
            }
        }
        // A library that moves files copies the workspace at its next pass.
        if !rescued.isEmpty, !movesWritingFiles { rescue.workspaceStayedUnderOldID = files.hasWorkspace(for: rescued) }
        defer { files.discardUncommittedCopies() }
        try rescue.copyPictures(using: files)
        let result = try queue.write { db -> (writings: [String]?, notice: LampRescueNotice?)? in
            guard try String.fetchOne(db, sql: "SELECT kind FROM editable_modules WHERE id = ?",
                                      arguments: [id]) == kind.rawValue,
                  try rescueState(db, id: id, kind: kind, moduleExportAgreed: moduleExportAgreed) == state else { return nil }
            try removeInterruptedInstall(id: id, kind: kind)
            var ids = try Self.deleteEditableRows(db, id: id, kind: kind, deletedHereAt: nil)
            let notice = try saveRescue(db, rescue)
            // The ledger can remove the row before this module goes.
            if kind == .devotional { ids?.append(contentsOf: writingsRemovedByLedger) }
            return (ids, notice)
        }
        guard let result else { return .changed }
        files.commit()
        finishModuleRemoval(id: id, kind: kind)
        return .removed(result.writings, rescued, result.notice)
    }

    // A store waiting on this lock can already occupy the library actor.
    // Finish the committed rescue and unlock without going back to it.
    private nonisolated func finishRemovedWritings(
        _ ids: [String], rescued: Set<LampExactID>, queue: DatabaseQueue, inUse: Set<String>?,
        asking: LampSyncWritingFiles.InUse?, cleanup: WritingCleanup, lock: sending LampFileLock
    ) async {
        defer { lock.unlock() }
        let inUse = await Self.writingsInUse(inLibraryAt: rootURL, sampled: inUse, asking: asking)
        finishWritingMoves(queue, ids: rescued, inUse: inUse, cleanup: cleanup)
        // Unread, a document saved since the commit could go. A pass sweeps
        // what is left of a writing whose own deletion the ledger holds. One
        // that went only with a module deleted elsewhere can have none, and
        // its files stay.
        guard let owners = try? Self.writingSweep(in: queue, inUse: inUse) else { return }
        let closed = ids.filter { owners.sweeps($0) && !rescued.contains(LampExactID($0)) }
        removeDeletedWritingFiles(closed, in: queue, cleanup: cleanup)
    }

    // A removal from another device must not date a new item deletion
    // here. It could defeat a third device's edit after the real deletion.
    private static func deleteEditableRows(
        _ db: Database, id: String, kind: LampModuleKind, deletedHereAt time: Int64?
    ) throws -> [String]? {
        try db.execute(sql: "DELETE FROM items_held_elsewhere WHERE module_id = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM rescued_items WHERE module_id = ?", arguments: [id])
        var writings: [String]?
        if kind == .notes {
            let ids = try String.fetchAll(db, sql: """
                SELECT id FROM personal_notes WHERE module_id = ? AND id = module_id || ':' || verse_id
                """, arguments: [id])
            for noteID in ids {
                if let time { try recordNoteDeletion(db, id: noteID, now: time) }
                try deleteNoteRow(db, id: noteID)
            }
        } else {
            let ids = try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals WHERE module_id = ?",
                                          arguments: [id])
            for writingID in ids {
                if let time { try recordWritingDeletion(db, writingID, now: time) }
                else { try LampAbsentWritings.note(db, removing: writingID, deletedHere: false) }
            }
            if time != nil { try LampAbsentWritings.noteModuleDeletedHere(db, id) }
            try db.execute(sql: "DELETE FROM personal_devotionals WHERE module_id = ?", arguments: [id])
            writings = ids
        }
        try db.execute(sql: "DELETE FROM editable_modules WHERE id = ?", arguments: [id])
        return writings
    }

    private func finishModuleRemoval(id: String, kind: LampModuleKind) {
        personalArchives["editable:\(id)"] = nil
        try? removeFromIndex(id, index: kind == .notes ? Self.noteIndex : Self.writingIndex)
        if kind == .notes, let folder = LampPortableDevotionalMedia.folderURL(
            rootURL: rootURL, scope: .note, ownerID: Self.noteModuleMediaOwnerID(id)
        ) {
            try? fileManager.removeItem(at: folder)
        }
    }

    private struct WritingPictures: Sendable {
        var folders: [String: [URL]]?
        var candidates: Set<String> = []
        var paths: [(path: String, module: LampExactID, key: String, stamp: Int64?)] = []
        var modules: Set<LampExactID> = []
        var installed: Set<String> = []
    }

    private func writingPictures(
        deletedAt: [String: Int64], owners: LampSyncWritingFiles.Sweep, members: [String: Int64],
        recordedPictures: Set<String>
    ) throws -> WritingPictures {
        let deleted = Dictionary(deletedAt.filter { owners.sweeps($0.key) }.map {
            (LampBookMediaFiles.fileSystemKey($0.key), $0.value)
        }, uniquingKeysWith: max)
        guard !deleted.isEmpty else { return .init() }

        // Old deletions stay in the ledger. Find any work before blocking
        // new rows or reading the entries of installed archives.
        let folders = try LampSyncDevotionalMedia.pictureFolders(
            scope: .devotional, matching: Set(deleted.keys), in: rootURL, fileManager: fileManager
        )
        var gone = Set((folders ?? [:]).keys)
        var pictures: [(path: String, module: LampExactID, key: String, stamp: Int64?)] = []
        for path in Array(members.keys) + recordedPictures where LampSyncFolderLayout.kind(of: path) == .devotionalMedia {
            let parts = LampPath.components(path)
            let key = LampBookMediaFiles.fileSystemKey(parts[2])
            guard let deletion = deleted[key] else { continue }
            gone.insert(key)
            let stamp = members[path].map { LampWritingDocumentStore.deletionStamp(written: $0, deletion: deletion) }
            pictures.append((path, LampExactID(parts[1]), key, stamp))
        }
        return WritingPictures(folders: folders, candidates: gone, paths: pictures)
    }

    @TaskLocal static var beforeLastSweepLook: (@Sendable () async -> Void)?
    @TaskLocal static var afterMoveLook: (@Sendable () -> Void)?
    @TaskLocal static var beforeWritingSweep: (@MainActor @Sendable () async throws -> Void)?

    func sweepWritingFiles(
        _ files: LampSyncWritingFiles, deletedAt: [String: Int64], held: Set<String>, inUse: Set<String>?,
        asking: LampSyncWritingFiles.InUse?, members: [String: Int64],
        sweepPictures: Bool, recordedPictures: Set<String>, log: LampSyncLog
    ) async throws -> LampSyncWritingFiles.Sweep {
        if !deletedAt.isEmpty { try await Self.beforeWritingSweep?() }
        let database = try openUserDatabase()
        var pictures = try sweepPictures ? writingPictures(
            deletedAt: deletedAt, owners: Self.writingSweep(in: database, held: held, inUse: inUse),
            members: members, recordedPictures: recordedPictures
        ) : WritingPictures()
        let work = deletedAt.isEmpty ? nil : files.workspaceSweep(deletedAt: deletedAt, members: members)
        let lock = try lockModuleIDs()
        // Finish all actor-isolated reads before handing off the lock.
        if !pictures.candidates.isEmpty {
            pictures.modules = Set(try editableModules(kind: .devotional).map { LampExactID($0.id) })
            pictures.modules.insert(LampExactID(LampSyncLocalDeletion.writingCollectionID))
            if let folders = pictures.folders {
                pictures.installed = installedWritingFolders(matching: Set(folders.keys))
            }
        }
        return try await sweepWritingFiles(
            files, work: work, held: held, inUse: inUse, asking: asking,
            pictures: pictures, database: database, fileManager: fileManager, lock: lock, log: log
        )
    }

    // A writer may already be blocking the library actor on this lock.
    // Neither the workspace operation nor unlock may need that actor.
    private nonisolated func sweepWritingFiles(
        _ files: LampSyncWritingFiles, work: LampSyncWritingFiles.WorkspaceSweep?,
        held: Set<String>, inUse: Set<String>?, asking: LampSyncWritingFiles.InUse?,
        pictures: WritingPictures, database: DatabaseQueue, fileManager: FileManager, lock: sending LampFileLock,
        log: LampSyncLog
    ) async throws -> LampSyncWritingFiles.Sweep {
        defer { lock.unlock() }
        let writes = LampSyncWritingFiles.Writes()
        defer { writes.finish() }
        let inUse = await Self.writingsInUse(inLibraryAt: rootURL, sampled: inUse, asking: asking)
        try Task.checkCancellation()
        let owners = try Self.writingSweep(in: database, held: held, inUse: inUse)
        // This pass still keeps what a wait ended here was keeping.
        if !owners.rows.awaiting.isEmpty { LampAbsentWritings.endWaitsForNothing(inLibraryAt: rootURL, files: files) }
        // A module rescue can leave a move without a writing deletion.
        // Its queued paths still need protection during planning.
        guard let work, !work.times.isEmpty || !pictures.candidates.isEmpty else {
            return owners
        }
        let library = try LampDocumentSaveFate.connection(inLibraryAt: rootURL)
        var sweep = try await files.sweepWorkspaces(
            work, owners: owners, writes: writes, database: library, log: log
        )
        let gone = sweep.unheldPictureKeys(in: pictures.candidates)
        var result = LampSyncWritingFiles.Pictures()
        var kept = Set<String>()
        if !gone.isEmpty, let folders = pictures.folders {
            result.cleared = try clearPictureFolders(
                folders, removing: gone.subtracting(pictures.installed), paths: pictures.paths.map { ($0.path, $0.key) },
                removed: &result.folders, fileManager: fileManager
            ) { folder, key, remove in
                guard try LampAbsentWritings.removing(
                    key, at: folder, sharingFiles: true, in: library, remove
                ) != nil else { return true }
                kept.insert(key)
                return false
            }
        }
        // Installed entries share local bytes but have their own server paths.
        for picture in pictures.paths where pictures.modules.contains(picture.module)
            && gone.contains(picture.key) {
            result.deletions[picture.path] = picture.stamp
        }
        sweep.includePictures(result, writing: true)
        // Each file here was asked about as it went. One only the server has
        // has no such moment, so every kind is asked about once more, and what
        // is wanted by now is left alone for the rest of the pass.
        await Self.beforeLastSweepLook?()
        let last = try Self.writingSweepRows(in: database)
        sweep.keep(kept.union(last.awaiting).union(last.held))
        return sweep
    }

    // A retry after a failed pass can find the folder already gone. A link
    // or an unreadable entry cannot establish that its files are gone.
    private nonisolated func clearPictureFolders(
        _ folders: [String: [URL]], removing keys: Set<String>, paths: [(String, String)],
        removed: inout Int, fileManager: FileManager,
        removing: (_ folder: URL, _ key: String, () throws -> Void) throws -> Bool = { _, _, remove in
            try remove()
            return true
        }
    ) throws -> Set<String> {
        var cleared = keys
        for key in keys.intersection(folders.keys) {
            for candidate in folders[key, default: []] {
                try Task.checkCancellation()
                // Discard directory attributes cached before taking the lock.
                let folder = URL(fileURLWithPath: candidate.path, isDirectory: true)
                guard LampSyncLocalWork.isReachedWithoutALink(
                    folder, from: rootURL.standardizedFileURL, fileManager: fileManager
                ), LampWorkspaceSources.isSafeDirectory(folder) else {
                    cleared.remove(key)
                    continue
                }
                guard try removing(folder, key, { try fileManager.removeItem(at: folder) }) else {
                    cleared.remove(key)
                    continue
                }
                removed += 1
            }
        }
        return Set(paths.compactMap { cleared.contains($0.1) ? $0.0 : nil })
    }

    // An installed writing uses the same folder as a stored writing.
    // Only pictures already published on this source can be fetched again.
    // Check just IDs, once per sweep, and keep the folders on a read error.
    func installedWritingFolders(matching keys: Set<String>) -> Set<String> {
        installedWritingFolders(installedFolderOwners(among: keys), among: keys)
    }

    private func installedWritingFolders(_ owners: InstalledFolderOwners, among keys: Set<String>) -> Set<String> {
        guard let error = owners.failure else { return owners.owned }
        // Every key then counts as installed, which keeps files and zeroes the
        // unrecorded count, so the log is the only sign the read failed.
        Self.logWritingCleanupFailure("Installed writings could not be read, so \(keys.count) picture folders were kept: \(error)")
        return keys
    }

    // The ordinary listing passes over a module it can't read. A folder
    // that only a waiting move still names can't afford that guess.
    private func unsureFolders(_ owners: InstalledFolderOwners, among keys: Set<String>) -> Set<String> {
        let rest = keys.subtracting(owners.owned)
        guard !rest.isEmpty else { return [] }
        if owners.failure == nil, !owners.skipped,
           let missing = try? archivesWithoutDatabases(), missing.isEmpty { return [] }
        return rest
    }

    /// A folder that can't be read might hold some.
    private nonisolated func hasWritingPictures(_ id: String, fileManager: FileManager) -> Bool {
        guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: id)
        else { return false }
        do {
            return try !fileManager.contentsOfDirectory(atPath: folder.path).isEmpty
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return false
        } catch { return true }
    }

    @TaskLocal static var beforeScanningInstalledWritingIDs: (@Sendable () -> Void)?

    // A sweep conservatively keeps files on a read error. An import needs
    // the error itself so it does not report an owner it never found.
    private func matchingInstalledFolders(_ keys: Set<String>) throws -> Set<String> {
        let owners = installedFolderOwners(among: keys)
        if let error = owners.failure { throw error }
        return owners.owned
    }

    private struct InstalledFolderOwners {
        var owned: Set<String> = []
        /// The listing left out a module it couldn't read.
        var skipped = false
        /// The scan stopped here, so `owned` may be short.
        var failure: Error?
    }

    private func installedFolderOwners(among keys: Set<String>) -> InstalledFolderOwners {
        var found = InstalledFolderOwners()
        guard !keys.isEmpty else { return found }
        do {
            let modules = try installedModules(onUnreadable: { _ in found.skipped = true })
            for module in modules where module.kind == .devotional {
                Self.beforeScanningInstalledWritingIDs?()
                try openDatabase(moduleID: module.id).read { db in
                    let rows = try String.fetchCursor(db, sql: "SELECT id FROM devotional_entries")
                    while let id = try rows.next() {
                        let key = LampBookMediaFiles.fileSystemKey(id)
                        if keys.contains(key) { found.owned.insert(key) }
                        if found.owned.count == keys.count { return }
                    }
                }
                if found.owned.count == keys.count { break }
            }
        } catch { found.failure = error }
        return found
    }

    @TaskLocal static var logWritingCleanupFailure: @Sendable (String) -> Void = { NSLog("%@", $0) }

    /// Clean up after commit while the module lock still protects these IDs.
    /// Leave sources and chats alone.
    private nonisolated func removeDeletedWritingFiles(
        _ ids: [String], in queue: DatabaseQueue, cleanup: WritingCleanup, keepingSharedFiles: Bool = false
    ) {
        guard !ids.isEmpty else { return }
        // An old ID can be reused and deleted again before replay.
        guard let rows = try? Self.writingSweepRows(in: queue) else {
            Self.logWritingCleanupFailure("Could not check pending moves before removing writing files.")
            return
        }
        // The caller answers for who is using them, or the person deleted them
        // here. Each file asks for a row or a later save as it goes.
        let owners = LampSyncWritingFiles.Sweep(rows: ([], rows.moving, []), inUse: [])
        let ids = ids.filter(owners.sweeps)
        guard !ids.isEmpty else { return }
        let fileManager = cleanup.fileManager
        let now = Self.nowMilliseconds()
        let reviews = LampWritingReviewStore(rootURL: rootURL)
        let asking: DatabaseQueue?
        do { asking = try LampDocumentSaveFate.connection(inLibraryAt: rootURL) } catch {
            Self.logWritingCleanupFailure("Could not check for later saves before removing writing files.")
            return
        }
        func removing(_ url: URL, _ id: String, sharingFiles: Bool, _ remove: () throws -> Void) throws {
            _ = try LampAbsentWritings.removing(id, at: url, sharingFiles: sharingFiles, in: asking, remove)
        }
        func local(_ folder: URL) -> Bool {
            LampSyncLocalWork.isReachedWithoutALink(folder, from: rootURL.standardizedFileURL, fileManager: fileManager)
        }
        func sweep(_ kind: String, _ body: () throws -> Void) {
            do { try body() }
            catch {
                let failure = error as NSError
                Self.logWritingCleanupFailure("Could not remove writing \(kind) (\(failure.domain) \(failure.code))")
            }
        }
        if !keepingSharedFiles, local(reviews.directoryURL) {
            sweep("review marks") {
                _ = try reviews.removeFiles(of: Dictionary(ids.map { ($0, now) }, uniquingKeysWith: max), members: [:]) {
                    try removing($0, $1, sharingFiles: true, $2)
                }
            }
        }
        let documents = LampWritingDocumentStore(rootURL: LampWritingWorkspace.root(libraryRootURL: rootURL))
        // Workspace folders use the ID's bytes. A Set would collapse equivalent spellings.
        for id in ids {
            let workspace = documents.folderURL(writingID: id)
            guard local(workspace) else { continue }
            sweep("documents") {
                // Only the workspace actor can settle a document baseline.
                // Leave tracked documents for its sweep, even if the first
                // inventory was in progress when the row went away.
                try LampWorkspaceFileLedger.documentInventories.holding(workspace) {
                    guard let ledger = LampWorkspaceFileLedger.loadIfReadable(in: workspace) else {
                        throw LampWorkspaceFileLedger.UnreadableLedger()
                    }
                    guard ledger.synced?.keys.contains(where: LampWorkspaceFileLedger.isDocumentKey) != true else { return }
                    _ = try documents.removeFiles(of: [id: now], members: [:]) {
                        try removing($0, $1, sharingFiles: false, $2)
                    }
                }
            }
        }
        if !keepingSharedFiles {
            for id in ids {
                guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: id)
                else { continue }
                sweep("media") {
                    try removing(folder, id, sharingFiles: true) { removeDeletedWritingMedia(id, cleanup: cleanup) }
                }
            }
        }
    }

    // Call only once a rescued writing's pictures have been copied.
    // Says whether none are left that this ID has to answer for.
    @discardableResult
    private nonisolated func removeDeletedWritingMedia(_ id: String, cleanup: WritingCleanup) -> Bool {
        let fileManager = cleanup.fileManager
        let key = LampBookMediaFiles.fileSystemKey(id)
        if cleanup.installed.contains(key) { return true }
        if cleanup.importingKeys.contains(key) { return false }
        guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: id)
        else { return true }
        guard LampSyncLocalWork.isReachedWithoutALink(folder, from: rootURL.standardizedFileURL, fileManager: fileManager),
              fileManager.fileExists(atPath: folder.path)
        else { return !hasWritingPictures(id, fileManager: fileManager) }
        do {
            for name in try fileManager.contentsOfDirectory(atPath: folder.path) {
                LampExclusivePlacement.unlock(folder.appendingPathComponent(name))
            }
            try fileManager.removeItem(at: folder)
            return true
        } catch {
            let failure = error as NSError
            Self.logWritingCleanupFailure("Could not remove writing media (\(failure.domain) \(failure.code))")
            return !hasWritingPictures(id, fileManager: fileManager)
        }
    }

    // MARK: - Local personal data erasure

    public struct PendingErasure: Sendable {
        public let paths: [String]
        fileprivate let through: Int64

        fileprivate static func read(_ db: Database) throws -> Self {
            let rows = try Row.fetchAll(db, sql: "SELECT id, path FROM pending_erasure ORDER BY id")
            return Self(paths: rows.map { $0["path"] }, through: rows.last?["id"] ?? 0)
        }

        /// Without opening a library, or making one. Nil where it can't be asked.
        static func read(fromLibraryAt root: URL) -> Self? {
            do {
                return try LampDocumentSaveFate.connection(inLibraryAt: root, waitingUpTo: 1)?.read { db in
                    try db.tableExists("pending_erasure") ? read(db) : nil
                } ?? Self(paths: [], through: 0)
            } catch { return nil }
        }

        func apply(to records: inout LampSyncFileRecords) {
            guard !paths.isEmpty else { return }
            let highlights = LampSyncContentKind.highlights.folder + "/"
            for source in Array(records.sources.keys) {
                for path in paths where path != highlights {
                    records.forget(path, in: source)
                }
                if paths.contains(highlights), let kept = records.sources[source] {
                    for path in Set(kept.files.keys).union(kept.namedCopies?.keys ?? [:].keys) where path.hasPrefix(highlights) {
                        records.forget(path, in: source)
                    }
                }
            }
        }
    }

    /// Read before using any source's agreements, including for adoption.
    public func pendingErasure() throws -> PendingErasure {
        let (pending, cleared) = try openUserDatabase().read { db in
            (try PendingErasure.read(db), try Self.uncleared(db).isEmpty)
        }
        // Every pass starts here.
        if !cleared { clearErasedText(waiting: false) }
        return pending
    }

    func pathsErased(after pending: PendingErasure, among paths: [String]) throws -> Set<String> {
        let erased = try openUserDatabase().read { db in
            try String.fetchSet(db, sql: "SELECT path FROM pending_erasure WHERE id > ?", arguments: [pending.through])
        }
        guard !erased.isEmpty else { return [] }
        let highlights = LampSyncContentKind.highlights.folder + "/"
        let allSets = erased.contains(highlights)
        return Set(paths.filter { erased.contains($0) || (allSets && $0.hasPrefix(highlights)) })
    }

    /// After saving the records, retire only the erases that pass saw.
    public func clearPendingErasure(_ pending: PendingErasure) throws {
        guard !pending.paths.isEmpty else { return }
        try openUserDatabase().write { db in
            try db.execute(sql: "DELETE FROM pending_erasure WHERE id <= ?", arguments: [pending.through])
        }
    }

    /// Discard interrupted phone staging or reset local data. The sync pass
    /// never calls this. No deletion, presence or module removal is recorded.
    /// Discarding a staged attempt for a kind the client hasn't claimed yet
    /// clears that kind's ledger too, and removes its editable module records
    /// (`includingLedger: true, keepingModules: false`): before the claim the
    /// library's ledger for the kind is only a copy each attempt joins again,
    /// and a stale copy would differ on every retry. Starting fresh on a
    /// provider switch keeps the ledger and editable modules, so arrivals merge
    /// into them; clearing the ledger then would bring back items this device
    /// deleted. Those stay deletions of the servers that had the items, and a
    /// server first met after the erase is told of none. A debug reset clears
    /// both, and with every kind's ledger the list of servers met
    /// (`LampSyncServersMet`).
    ///
    /// A client can take the return as its commit point. Every kind, its
    /// ledger and what is left to retry commit together, so a throw means
    /// that all of their rows, pictures and indexes are as they were, and
    /// from the commit on nothing throws: what fails is logged, and counted
    /// or tried again. Cancelling the task changes neither. One thing can go
    /// before a throw: a module installed under the ID of one held here, and
    /// not yet joined to it, is a file. It's removed last before the commit,
    /// so only a failure in that removal or the commit itself can follow it.
    ///
    /// The next pass forgets the erased paths at every source. Deleting a
    /// module between erase and that pass therefore leaves no agreement
    /// to delete against. The removal is dropped and the module comes back.
    ///
    /// Media removal follows commit and is best effort, and takes the
    /// pictures of a writing open in an editor. Pictures an import has
    /// added to a writing it hasn't saved yet stay for it to save or roll
    /// back.
    ///
    /// The erased words are overwritten in the library's database file as
    /// their rows go. After the commit the file is compacted, which clears
    /// what earlier edits left in it, and the search index of each erased
    /// kind is emptied where it is, for the next search to fill. If either can't
    /// be done yet, it's logged and tried again when a library next opens
    /// the file, at the next pass and at the next erase.
    ///
    /// A recovered writing whose files still wait to move has pictures under
    /// its old ID, which only the waiting move names. They go with the rest
    /// and the move with them. If they can't be removed, or an installed
    /// module that can't be read might own them, the move keeps waiting as
    /// before, for the next retry or erase to settle.
    ///
    /// Writing workspaces (documents, Context sources and chats under
    /// AgentWorkspaces) and review marks in WritingReview stay. The caller
    /// decides their fate.
    @discardableResult
    public func erasePersonalData(
        kinds: Set<LampPersonalDataKind>, includingLedger: Bool = false, keepingModules: Bool = false
    ) throws -> LampPersonalErasure {
        guard !kinds.isEmpty else { return LampPersonalErasure() }
        let result = try eraseRowsAndMedia(
            kinds: kinds, includingLedger: includingLedger, keepingModules: keepingModules
        )
        // The rows are gone, so nothing from here may throw: a client reads
        // that as an erase that didn't happen, and puts its own copy back.
        clearErasedText(waiting: true)
        LampSyncResolvedCopies(libraryRoot: rootURL).removeAll()
        return result
    }

    private func eraseRowsAndMedia(
        kinds: Set<LampPersonalDataKind>, includingLedger: Bool, keepingModules: Bool
    ) throws -> LampPersonalErasure {
        // A create or install must not claim a folder still due for removal.
        let lock = try lockModuleIDs()
        defer { lock.unlock() }
        let erased = try openUserDatabase().writeWithoutTransaction { db in
            // SQLite can be set to leave deleted words in the pages it frees.
            let setting = try Int.fetchOne(db, sql: "PRAGMA secure_delete") ?? 0
            try db.execute(sql: "PRAGMA secure_delete = ON")
            defer { try? db.execute(sql: "PRAGMA secure_delete = \(setting == 2 ? "FAST" : "\(setting)")") }
            var erased: [PersonalErasure] = []
            try db.inTransaction(.immediate) {
                erased = try LampPersonalDataKind.allCases.filter(kinds.contains).map { kind in
                    try erasePersonalRows(db, kind: kind, includingLedger: includingLedger, keepingModules: keepingModules)
                }
                // With every kind's ledger gone, no deletion is left to
                // belong to a server, and this is a new library to each. Less
                // than that keeps them: the kinds left were synced there.
                if includingLedger, kinds == Set(LampPersonalDataKind.allCases) {
                    try LampSyncServersMet.forget(db)
                }
                // Every kind has queued a path, under an ID SQLite never gives
                // twice. A slower retry can't take this erase for an earlier one.
                for place in ErasedText.allCases where place.kind.map(kinds.contains) != false {
                    try db.execute(sql: """
                        INSERT INTO personal_revisions (kind, revision)
                        SELECT ?, MAX(id) FROM pending_erasure WHERE true
                        ON CONFLICT(kind) DO UPDATE SET revision = excluded.revision
                        """, arguments: [place.rawValue])
                }
                // A rollback can't bring a file back, so these go last.
                for change in erased where change.collection != nil {
                    for id in change.modules {
                        try removeInterruptedInstall(id: id, kind: change.kind == .notes ? .notes : .devotional)
                    }
                }
                return .commit
            }
            return erased
        }
        var result = LampPersonalErasure()
        for var change in erased {
            if let item = change.collection {
                // A detached compile started before the erase must not put
                // the old bytes back. Other kinds keep their cached bytes.
                personalArchiveGeneration += 1
                let prefix = (item.rawValue + ":").utf8
                personalArchives = personalArchives.filter { !$0.key.utf8.starts(with: prefix) }
                for id in change.modules { personalArchives["editable:\(id)"] = nil }
                serverWritingRows.removeAll()
                if item == .note {
                    var stuck = Set<String>()
                    for owner in change.owners {
                        removeErasedMedia(scope: .note, owner: owner, stuck: &stuck, counts: &change.counts)
                    }
                } else {
                    removeErasedWritingMedia(&change)
                }
            }
            result[change.kind] = change.counts
            result.pathsToForget += change.paths
        }
        return result
    }

    /// Where erased words can outlast their rows. Each is a row of
    /// personal_revisions, whose keys are open, from the erase's own commit
    /// until it has been cleared, so a failure or a quit leaves it to retry.
    /// Its number says which erase left it.
    private enum ErasedText: String, CaseIterable {
        case noteIndex = "erased_note_index"
        case writingIndex = "erased_writing_index"
        case freePages = "erased_free_pages"

        /// The only kind of data whose erase leaves words here, or nil for any.
        var kind: LampPersonalDataKind? {
            switch self {
            case .noteIndex: .notes
            case .writingIndex: .writing
            case .freePages: nil
            }
        }
    }

    private static func uncleared(_ db: Database) throws -> [(place: ErasedText, erase: Int64)] {
        try ErasedText.allCases.compactMap { place in
            try Int64.fetchOne(db, sql: "SELECT revision FROM personal_revisions WHERE kind = ?",
                               arguments: [place.rawValue]).map { (place, $0) }
        }
    }

    @TaskLocal static var compact: @Sendable (Database) throws -> Void = { try rewrite($0) }

    /// Rewrites the file without its free pages. In WAL mode the old pages
    /// stay in one file or the other until the log is written back and
    /// emptied. A reader can prevent that, which throws: here before the log
    /// grows by a copy of the file. In any other mode a checkpoint does nothing.
    static func rewrite(_ db: Database) throws {
        _ = try db.checkpoint(.truncate)
        try db.execute(sql: "VACUUM")
        _ = try db.checkpoint(.truncate)
    }

    /// The erase waits for another connection's read or write to end, as
    /// any write does. A retry doesn't: opening the library or starting a
    /// pass shouldn't stall for it, and there will be another.
    private func clearErasedText(waiting: Bool) {
        func attempt(_ name: String, _ body: () throws -> Void) {
            do { try body() } catch {
                let failure = error as NSError
                Self.logErasureFailure("Could not clear erased text from \(name) (\(failure.domain) \(failure.code))")
            }
        }
        attempt("the library") {
            var configuration = Self.sharedFileConfiguration
            if !waiting { configuration.busyMode = .immediateError }
            let queue = try DatabaseQueue(path: userDatabaseURL.path, configuration: configuration)
            for (place, erase) in try queue.read(Self.uncleared) {
                attempt(place.rawValue) {
                    switch place {
                    case .noteIndex: try clearPersonalIndex(Self.noteIndex, configuration: configuration)
                    case .writingIndex: try clearPersonalIndex(Self.writingIndex, configuration: configuration)
                    case .freePages: try compactUserDatabase(queue)
                    }
                    // Another library's later erase still has its own to clear.
                    try queue.write { db in
                        try db.execute(sql: "DELETE FROM personal_revisions WHERE kind = ? AND revision = ?",
                                       arguments: [place.rawValue, erase])
                    }
                }
            }
        }
    }

    /// Edits made before the erase left words in free pages too. SQLite may
    /// renumber a table's rowids here, but only one with no index, and every
    /// table whose rowids are read has a primary key.
    private func compactUserDatabase(_ queue: DatabaseQueue) throws {
        try queue.writeWithoutTransaction { db in
            let schema = try Int.fetchOne(db, sql: "PRAGMA schema_version")
            try Self.compact(db)
            // It moves the schema version on by one and changes no row, so
            // what this library has cached still answers.
            if let schema, preparedUserDatabase?.schema == schema,
               try Int.fetchOne(db, sql: "PRAGMA schema_version") == schema + 1 {
                preparedUserDatabase?.schema = schema + 1
            }
        }
    }

    private struct PersonalErasure {
        let kind: LampPersonalDataKind
        var counts = LampPersonalErasure.Counts()
        var paths: [String] = []
        var collection: LampPersonalItemKind?
        var modules: [String] = []
        var owners: [String] = []
        var moveSources: [String] = []
    }

    private func erasePersonalRows(
        _ db: Database, kind: LampPersonalDataKind, includingLedger: Bool, keepingModules: Bool
    ) throws -> PersonalErasure {
        var change = PersonalErasure(kind: kind)
        let ledgerKinds: [LampPersonalItemKind]
        // Replacing a path gives it a fresh ID even when a pass is already
        // forgetting that same path.
        func queue(_ path: String) throws {
            try db.execute(sql: "INSERT OR REPLACE INTO pending_erasure (path) VALUES (?)", arguments: [path])
            change.paths.append(path)
        }
        switch kind {
        case .highlights:
            try queue(LampSyncContentKind.highlights.folder + "/")
            // Count the children before the set's cascade can take them.
            try db.execute(sql: "DELETE FROM highlights")
            change.counts.rows += db.changesCount
            try db.execute(sql: "DELETE FROM highlight_themes")
            change.counts.rows += db.changesCount
            try db.execute(sql: "DELETE FROM highlight_sets")
            change.counts.rows += db.changesCount
            try db.execute(sql: "DELETE FROM highlight_set_folds")
            try db.execute(sql: "UPDATE personal_revisions SET revision = random() WHERE kind = ?",
                           arguments: [HighlightHistory.key])
            ledgerKinds = [.highlightSet, .highlight, .highlightTheme]
        case .notes, .writing:
            let notes = kind == .notes
            let module: LampModuleKind = notes ? .notes : .devotional
            let item: LampPersonalItemKind = notes ? .note : .devotional
            try db.execute(sql: "DELETE FROM items_held_elsewhere WHERE kind = ?", arguments: [item.rawValue])
            try db.execute(sql: "DELETE FROM rescued_items WHERE kind = ?", arguments: [module.rawValue])
            // Each row goes once its pictures have.
            if !notes {
                change.moveSources = try Self.pendingWritingMoveSourceIDs(db)
                try LampWorkspaceCopies.erase(db)
            }
            try db.execute(sql: """
                DELETE FROM rescue_notices
                WHERE CASE WHEN json_valid(CAST(notice AS TEXT))
                      THEN json_extract(CAST(notice AS TEXT), '$.kind') END = ?
                """, arguments: [module.rawValue])
            change.collection = item
            ledgerKinds = [item]
            change.modules = try String.fetchAll(db, sql: "SELECT id FROM editable_modules WHERE kind = ?",
                                                 arguments: [module.rawValue])
            let content: LampSyncContentKind = notes ? .notes : .devotionals
            let collection = notes ? LampSyncLocalDeletion.notesCollectionID : LampSyncLocalDeletion.writingCollectionID
            try queue(LampSyncFolderLayout.modulePath(kind: content, moduleID: collection))
            for id in change.modules {
                try queue(LampSyncFolderLayout.modulePath(kind: content, moduleID: id))
            }
            try db.execute(sql: """
                DELETE FROM agreed_module_exports
                WHERE module_id IN (SELECT id FROM editable_modules WHERE kind = ?)
                """, arguments: [module.rawValue])
            // Delete items first. Their triggers advance the per-module
            // revisions, which deleting the records then removes.
            if notes {
                // Old orphan rows cannot claim an installed module's folder.
                let verses = try Int.fetchAll(db, sql: """
                    SELECT DISTINCT verse_id FROM personal_notes WHERE module_id = 'personal-notes'
                    """)
                change.owners = verses.map(Self.noteMediaOwnerID) + change.modules.map(Self.noteModuleMediaOwnerID)
                try db.execute(sql: "DELETE FROM personal_notes")
            } else {
                change.owners = try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals")
                try LampAbsentWritings.erase(db, includingDeletions: includingLedger)
                try db.execute(sql: "DELETE FROM personal_devotionals")
            }
            change.counts.rows = db.changesCount
            if !keepingModules {
                try db.execute(sql: "DELETE FROM editable_modules WHERE kind = ?", arguments: [module.rawValue])
                change.counts.modules = db.changesCount
            }
            // A legacy orphan's delete can itself have created a revision
            // with no module record to take it away.
            try db.execute(sql: """
                DELETE FROM personal_revisions WHERE kind GLOB ?
                AND kind NOT IN (SELECT ? || id FROM editable_modules WHERE kind = ?)
                """, arguments: [item.rawValue + ":*", item.rawValue + ":", module.rawValue])
            let conflict: LampSyncConflict.Kind = notes ? .note : .devotional
            try db.execute(sql: "DELETE FROM sync_conflicts WHERE kind = ?", arguments: [conflict.rawValue])
            change.counts.conflicts = db.changesCount
        }
        for item in ledgerKinds { try LampSyncTakenIn.erase(db, item) }
        if includingLedger {
            for item in ledgerKinds {
                try db.execute(sql: "DELETE FROM personal_sync_ledger WHERE kind = ?", arguments: [item.rawValue])
                change.counts.ledgerRows += db.changesCount
                try LampSyncDeletionMarks.erase(db, item)
            }
        }
        return change
    }

    @TaskLocal static var logErasureFailure: @Sendable (String) -> Void = { NSLog("%@", $0) }

    private func removeErasedWritingMedia(_ change: inout PersonalErasure) {
        let imports = LampWritingImportHolds.files(in: rootURL)
        let sources = Set(change.moveSources.map(LampBookMediaFiles.fileSystemKey))
        let keys = sources.union(change.owners.map(LampBookMediaFiles.fileSystemKey))
        let owners = installedFolderOwners(among: keys)
        let unsure = unsureFolders(owners, among: sources)
        let kept = installedWritingFolders(owners, among: keys).union(unsure)
        var stuck = Set<String>()
        for id in change.owners {
            let key = LampBookMediaFiles.fileSystemKey(id)
            guard !kept.contains(key) else { continue }
            removeErasedMedia(scope: .devotional, owner: id, sparing: imports[key] ?? [],
                              stuck: &stuck, counts: &change.counts)
        }
        var finished: [String] = []
        for id in change.moveSources {
            let key = LampBookMediaFiles.fileSystemKey(id)
            if unsure.contains(key) {
                if hasWritingPictures(id, fileManager: fileManager) { continue }
            } else if !kept.contains(key) {
                guard removeErasedMedia(scope: .devotional, owner: id, sparing: imports[key] ?? [],
                                        stuck: &stuck, counts: &change.counts)
                        || !hasWritingPictures(id, fileManager: fileManager) else { continue }
            }
            finished.append(id)
        }
        guard !finished.isEmpty else { return }
        do {
            try openUserDatabase().write { db in
                for id in finished {
                    try db.execute(sql: "DELETE FROM writing_file_moves WHERE old_id = ?", arguments: [id])
                }
            }
        } catch {
            let failure = error as NSError
            Self.logErasureFailure("Could not clear finished writing moves (\(failure.domain) \(failure.code))")
        }
    }

    /// Whether nothing erased is left in the folder. Two spellings of an ID
    /// can name one folder, and only the volume can say whether they do, so
    /// `stuck` remembers a folder that failed by its place on disk.
    @discardableResult
    private func removeErasedMedia(
        scope: LampMediaScope, owner: String, sparing files: Set<String> = [],
        stuck: inout Set<String>, counts: inout LampPersonalErasure.Counts
    ) -> Bool {
        guard let folder = LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: scope, ownerID: owner)
        else { return true }
        var place = folder.path
        do {
            let attributes = try fileManager.attributesOfItem(atPath: folder.path)
            if let device = attributes[.systemNumber], let inode = attributes[.systemFileNumber] {
                place = "\(device):\(inode)"
            }
            if stuck.contains(place) { return false }
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  LampSyncLocalWork.isReachedWithoutALink(folder, from: rootURL.standardizedFileURL, fileManager: fileManager)
            else { throw CocoaError(.fileWriteNoPermission) }
            let names = files.isEmpty ? [] : try fileManager.contentsOfDirectory(atPath: folder.path)
            if names.contains(where: files.contains) {
                for name in names where !files.contains(name) {
                    try fileManager.removeItem(at: folder.appendingPathComponent(name))
                }
            } else {
                try fileManager.removeItem(at: folder)
                counts.foldersRemoved += 1
            }
            return true
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            // Most items have no pictures.
            return true
        } catch {
            stuck.insert(place)
            counts.folderRemovalFailures += 1
            let failure = error as NSError
            Self.logErasureFailure("Could not remove \(scope.folder) media (\(failure.domain) \(failure.code))")
            return false
        }
    }

    public nonisolated static func noteID(moduleID: String, reference: Int) -> String {
        "\(moduleID):\(reference)"
    }

    /// Page personal rows and each installed file before fetching the words
    /// of the highlights that made the combined page.
    public func notesAndHighlights(
        _ query: LampNotesAndHighlights = .init(),
        after: LampNotesAndHighlights.Cursor? = nil, limit: Int = 50
    ) throws -> LampNotesAndHighlights.Page {
        try Task.checkCancellation()
        var page = try openUserDatabase().read { db in
            try query.page(in: db, after: after, limit: limit)
        }
        guard limit > 0 else { return page }
        let editable = try query.readsNotes ? Set(editableModules(kind: .notes).map { LampExactID($0.id) }) : []
        for module in try installedModules() {
            switch module.kind {
            case .notes where query.readsNotes && !editable.contains(LampExactID(module.id)): break
            case .highlights where query.readsHighlights: break
            default: continue
            }
            try Task.checkCancellation()
            let part = try openDatabase(moduleID: module.id).read { db in
                try query.page(in: db, installedModule: module, after: after, limit: limit)
            }
            page = page.merging(part)
        }
        return try page.resolvingHighlights { translation, references in
            try Task.checkCancellation()
            return (try? verseTexts(moduleID: translation, references: references)) ?? [:]
        }
    }

    // MARK: - Verse notes

    // The editor takes the first row the reader shows for a verse.
    private static let verseNoteOrder = "last_modified DESC, id"

    public func verseNotes(reference: Int, moduleID: String = LampPersonalModule.notes.id) throws -> [LampVerseNote] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, module_id, verse_id, title, content,
                       verse_refs_json, footnotes_json, media_json, last_modified
                FROM personal_notes
                WHERE verse_id = ? AND module_id = ?
                  AND (module_id = 'personal-notes' OR id = module_id || ':' || verse_id)
                ORDER BY \(Self.verseNoteOrder)
                """, arguments: [reference, moduleID]).map(makeVerseNote)
        }
    }

    /// Every installed collection's notes for one chapter, in one call.
    ///
    /// A reader turning a page asked each notes module in turn, and each one
    /// crossed onto this actor and back: microseconds a hop on a warm
    /// connection, but one hop per installed module per page turn, and the
    /// page waits for the last of them. Here they are one crossing, and a
    /// module that cannot be read is simply absent from the answer, as it was
    /// when each was asked alone. See Phase 1e of the scalability plan.
    public func moduleVerseNotes(
        moduleIDs: [String], bookNumber: Int, chapterNumber: Int
    ) -> [LampVerseNote] {
        moduleIDs.flatMap { id in
            (try? moduleVerseNotes(moduleID: id, bookNumber: bookNumber, chapterNumber: chapterNumber)) ?? []
        }
    }

    /// The same for highlights, for the same reason.
    public func moduleVerseHighlights(
        moduleIDs: [String], bookNumber: Int, chapterNumber: Int
    ) -> [LampVerseHighlight] {
        moduleIDs.flatMap { id in
            (try? moduleVerseHighlights(moduleID: id, bookNumber: bookNumber, chapterNumber: chapterNumber)) ?? []
        }
    }

    public func moduleVerseNotes(moduleID: String, reference: Int) throws -> [LampVerseNote] {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            guard tables.contains("note_entries") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            let selection = Self.noteEntrySelection(
                columns: try columnNames(in: db, table: "note_entries")
            )
            return try Row.fetchAll(db, sql: """
                SELECT \(selection)
                FROM note_entries
                WHERE verse_id = ?
                ORDER BY last_modified DESC, id
                """, arguments: [reference]).map(makeVerseNote)
        }
    }

    public func moduleVerseNotes(
        moduleID: String,
        bookNumber: Int,
        chapterNumber: Int
    ) throws -> [LampVerseNote] {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            guard tables.contains("note_entries") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            let columns = try columnNames(in: db, table: "note_entries")
            guard columns.contains("book"), columns.contains("chapter"), columns.contains("verse") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            return try Row.fetchAll(db, sql: """
                SELECT \(Self.noteEntrySelection(columns: columns))
                FROM note_entries
                WHERE book = ? AND chapter = ?
                ORDER BY verse, last_modified DESC, id
                """, arguments: [bookNumber, chapterNumber]).map(makeVerseNote)
        }
    }

    public func verseNotes(
        bookNumber: Int, chapterNumber: Int, moduleID: String = LampPersonalModule.notes.id
    ) throws -> [LampVerseNote] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, module_id, verse_id, title, content,
                       verse_refs_json, footnotes_json, media_json, last_modified
                FROM personal_notes
                WHERE book = ? AND chapter = ? AND module_id = ?
                  AND (module_id = 'personal-notes' OR id = module_id || ':' || verse_id)
                ORDER BY verse, \(Self.verseNoteOrder)
                """, arguments: [bookNumber, chapterNumber, moduleID]).map(makeVerseNote)
        }
    }

    /// Reads My Notes or one editable module in book and chapter order,
    /// with each chapter ordered as when read alone.
    public func verseNotes(moduleID: String = LampPersonalModule.notes.id) throws -> [LampVerseNote] {
        try openUserDatabase().read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, module_id, verse_id, title, content,
                       verse_refs_json, footnotes_json, media_json, last_modified
                FROM personal_notes
                WHERE module_id = ?
                  AND (module_id = 'personal-notes' OR id = module_id || ':' || verse_id)
                ORDER BY book, chapter, verse, \(Self.verseNoteOrder)
                """, arguments: [moduleID]).map(makeVerseNote)
        }
    }

    private static func isEditableNotesModule(_ db: Database, id: String) throws -> Bool {
        try Bool.fetchOne(db, sql: """
            SELECT EXISTS (SELECT 1 FROM editable_modules WHERE id = ? AND kind = 'notes')
            """, arguments: [id]) == true
    }

    private static func requireNotesModule(_ db: Database, id: String) throws {
        // Bound, an ID ends at its NUL, and would find the module named by what comes before it.
        if id != LampPersonalModule.notes.id, try id.utf8.contains(0) || !isEditableNotesModule(db, id: id) {
            throw LampLibraryError.moduleNotFound(id)
        }
    }

    /// GRDB binds text up to the first NUL. The rest would go, and the caller
    /// be told it was saved. Footnotes are stored as JSON, which escapes one.
    private static func requireStorableWords(title: String?, content: String, mediaJSON: String?) throws {
        guard ![title, content, mediaJSON].contains(where: { $0?.utf8.contains(0) == true }) else {
            throw LampLibraryError.invalidPersonalContent("This note has a hidden character (NUL) that Lamp can\u{2019}t save.")
        }
    }

    /// A note's stored second, for its saves' and deletions' stamps.
    static let noteSecondStatement = "SELECT last_modified FROM personal_notes WHERE id = ?"

    /// Saves a note made here, over whatever is stored: dated after the
    /// stored copy and any deletion of it, and recorded present at that very
    /// time (`saveStamp`), as a writing is. No copy is held and checked. A
    /// caller that can keep a refused edit has
    /// `savePersonalVerseNote(_:reference:moduleID:over:)`. Returns the note
    /// as stored.
    ///
    /// Refuses a My Notes ID other than the verse's own key. Tests can
    /// use `plantVerseNote` to store a row under another ID.
    ///
    /// `preserveLastModified` keeps the note's own time for a copy that
    /// isn't a save made here. It is recorded present at that time, or now
    /// if that is later. An import's note is stored this way, so one with a
    /// NUL is cut there rather than refused, which would end the import.
    @discardableResult
    public func saveVerseNote(_ note: LampVerseNote, preserveLastModified: Bool = false) throws -> LampVerseNote {
        if note.moduleID == LampPersonalModule.notes.id,
           !LampExactID.same(note.id, Self.noteID(moduleID: LampPersonalModule.notes.id, reference: note.reference)) {
            throw LampLibraryError.invalidPersonalContent("The note ID must match its module and verse.")
        }
        return try openUserDatabase().write { db in
            try writeVerseNote(db, note, preserveLastModified: preserveLastModified, cutsAtNUL: preserveLastModified)
        }
    }

    /// Plants a My Notes row under another ID, which no shipped path writes, to test how Lamp reads and edits it.
    @_spi(Testing) @discardableResult
    public func plantVerseNote(_ note: LampVerseNote, preserveLastModified: Bool = false) throws -> LampVerseNote {
        try writeVerseNote(note, preserveLastModified: preserveLastModified)
    }

    /// `datedAfter`: another copy's second the save must come after too, as
    /// a conflict's choice must come after both copies.
    private func writeVerseNote(
        _ note: LampVerseNote, preserveLastModified: Bool, datedAfter: Int? = nil
    ) throws -> LampVerseNote {
        try openUserDatabase().write { db in
            try writeVerseNote(db, note, preserveLastModified: preserveLastModified, datedAfter: datedAfter)
        }
    }

    /// `cutsAtNUL`: stores what comes before a NUL, as only an import does.
    private func writeVerseNote(
        _ db: Database, _ note: LampVerseNote, preserveLastModified: Bool, datedAfter: Int? = nil,
        cutsAtNUL: Bool = false
    ) throws -> LampVerseNote {
        if !cutsAtNUL {
            try Self.requireStorableWords(title: note.title, content: note.content, mediaJSON: note.mediaJSON)
        }
        let referencesData = try JSONEncoder().encode(note.verseReferences)
        let referencesJSON = String(decoding: referencesData, as: UTF8.self)
        let footnotesJSON = try Self.footnotesJSON(note.footnotes)
        try Self.requireNotesModule(db, id: note.moduleID)
        if note.moduleID != LampPersonalModule.notes.id,
           !LampExactID.same(note.id, Self.noteID(moduleID: note.moduleID, reference: note.reference)) {
            throw LampLibraryError.invalidPersonalContent("The note ID must match its module and verse.")
        }
        // My Notes also accepts legacy IDs. Never let one replace another module's row.
        if let owner = try String.fetchOne(db, sql: "SELECT module_id FROM personal_notes WHERE id = ?",
                                           arguments: [note.id]), !LampExactID.same(owner, note.moduleID) {
            throw LampLibraryError.invalidPersonalContent("This note belongs to another module.")
        }
        func writeRow(second: Int) throws {
            try db.execute(sql: """
                INSERT OR REPLACE INTO personal_notes (
                    id, module_id, verse_id, book, chapter, verse,
                    title, content, verse_refs_json, footnotes_json, media_json,
                    last_modified
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    note.id,
                    note.moduleID,
                    note.reference,
                    note.bookNumber,
                    note.chapterNumber,
                    note.verseNumber,
                    note.title,
                    note.content,
                    referencesJSON,
                    footnotesJSON,
                    note.mediaJSON,
                    second,
                ])
        }
        if preserveLastModified {
            let second = Self.wholeSecond(note.lastModified)
            try writeRow(second: second)
            let own = LampPersonalSaveStamp.stamp(of: Date(timeIntervalSince1970: Double(second)))
            try Self.recordPresence(db, .note, note.id, at: max(Self.nowMilliseconds(), own))
            return note.withLastModified(Date(timeIntervalSince1970: Double(second)))
        }
        var stored = note
        _ = try LampPersonalLedgerStore.saveHeld(
            db, .note, note.id, storedSecondStatement: Self.noteSecondStatement,
            held: .nothing, datedAfter: datedAfter, now: Self.nowMilliseconds()
        ) { stamp in
            try writeRow(second: Int(stamp / 1_000))
            stored = note.withLastModified(Date(timeIntervalSince1970: Double(stamp / 1_000)))
        }
        return stored
    }

    @discardableResult
    /// Writes the reader's note on a verse over whatever is stored, or
    /// deletes it when nothing is left in it.
    /// `savePersonalVerseNote(_:reference:moduleID:over:)` does neither.
    ///
    /// `verseReferences`, `footnotes` and `mediaJSON` are nil to leave what
    /// is already there — a caller editing the text does not have to carry
    /// the rest of the note to avoid erasing it. Media is cleared by passing
    /// an empty array rather than nil, as the others are.
    public func setPersonalVerseNote(
        reference: Int,
        moduleID: String = LampPersonalModule.notes.id,
        title: String? = nil,
        content: String,
        verseReferences: [Int]? = nil,
        footnotes: [LampVerseFootnote]? = nil,
        mediaJSON: String? = nil
    ) throws -> LampVerseNote? {
        let edit = VerseNoteEdit(title: title, content: content, verseReferences: verseReferences,
                                 footnotes: footnotes, mediaJSON: mediaJSON)
        return try writeVerseNotes([.save(reference: reference, edit: edit)], moduleID: moduleID)
    }

    /// Saves one note of a file into My Notes as `setPersonalVerseNote` does,
    /// but cut at a NUL: refused, it would end the import part way.
    func importPersonalVerseNote(reference: Int, edit: VerseNoteEdit) throws {
        _ = try writeVerseNotes([.save(reference: reference, edit: edit)], moduleID: LampPersonalModule.notes.id,
                                cutsAtNUL: true)
    }

    /// Runs between a checked save's comparison and its write.
    @TaskLocal static var beforeCheckedNoteWrite: (@Sendable () throws -> Void)?

    /// Saves an edit of a verse's note only if the stored note is still the
    /// one the caller holds, for a save the reader didn't ask for, such as
    /// one made as a window closes. `held` is the note last loaded or
    /// returned by a save, or nil when there was none. The caller keeps an
    /// edit that is refused.
    ///
    /// The note is read, compared and written in one transaction, so no other
    /// writer to the file, in this process or another, can land between them.
    /// The stored note is the one the reader shows for the verse. It is still
    /// the held one when its title, text, verse references, footnotes and
    /// media say the same. Its modified time doesn't count, because sync can
    /// date the same words again, and neither does its ID, because a My Notes
    /// row under another ID moves to the verse's own key when it is saved.
    ///
    /// A stored note that already says what the edit says is `.saved` and
    /// stays as it is, whatever the caller held. Dated again, it could
    /// outrank an edit made on another device.
    ///
    /// A blank edit is refused before the comparison. It deletes nothing,
    /// records nothing and leaves the pictures alone. Any other edit is
    /// written, dated and recorded as `setPersonalVerseNote` does it. A notes
    /// module that has been deleted throws `moduleNotFound` before either
    /// check, as it does there.
    /// Words the database would cut short throw too, so that `.saved` always
    /// means all of them.
    public func savePersonalVerseNote(
        _ edit: VerseNoteEdit,
        reference: Int,
        moduleID: String = LampPersonalModule.notes.id,
        over held: LampVerseNote?
    ) throws -> LampHeldNoteSave {
        try openUserDatabase().write { db in
            try Self.requireNotesModule(db, id: moduleID)
            guard !edit.isEmpty else { return .blank }
            try Self.requireStorableWords(title: edit.title, content: edit.content, mediaJSON: edit.mediaJSON)
            let row = try Self.shownNoteRow(db, reference: reference, moduleID: moduleID)
            let stored = row.map(makeVerseNote)
            if let stored {
                let edited = edit.note(id: stored.id, moduleID: moduleID, reference: reference, existing: stored)
                if try Self.saysTheSame(stored, edited) { return .saved(stored) }
            }
            let unchanged = switch (stored, held) {
            case (nil, nil): true
            case let (stored?, held?): try Self.saysTheSame(stored, held)
            default: false
            }
            guard unchanged else { return .changed(stored) }
            // The write replaces whatever has the verse's own ID, and the
            // caller holds nothing of a note on another verse.
            if let verse = try Int.fetchOne(db, sql: """
                SELECT verse_id FROM personal_notes WHERE id = ? AND module_id = ?
                """, arguments: [Self.noteID(moduleID: moduleID, reference: reference), moduleID]), verse != reference {
                throw LampLibraryError.invalidPersonalContent("A note on another verse has this note's ID.")
            }
            try Self.beforeCheckedNoteWrite?()
            let written = try saveNote(db, edit, reference: reference, moduleID: moduleID, over: row)
            // The next save compares with what this returns, so it must be what a load gives.
            return .saved(try Self.shownNoteRow(db, reference: reference, moduleID: moduleID)
                .map(makeVerseNote) ?? written)
        }
    }

    /// Whether a stored note says what another does, apart from its ID and
    /// time. Either can be a load, or the note a save was given: reading a
    /// footnote back trims it and drops styles the column doesn't keep.
    /// `savePersonalVerseNote(_:reference:moduleID:over:)` refuses an edit by
    /// this, so a caller telling the reader that a note changed asks it too.
    public static func saysTheSame(_ stored: LampVerseNote, _ other: LampVerseNote) throws -> Bool {
        func title(_ note: LampVerseNote) -> String? { note.title?.nilIfBlank == nil ? nil : note.title }
        return try stored.reference == other.reference && LampExactID.same(stored.moduleID, other.moduleID)
            && LampExactID.same(title(stored), title(other)) && LampExactID.same(stored.content, other.content)
            && stored.verseReferences == other.verseReferences
            && LampSyncJSONComparison.sameValue(stored.mediaJSON, other.mediaJSON)
            && (sameFootnotes(stored.footnotes, other.footnotes)
                || sameFootnotes(asReadBack(stored.footnotes), asReadBack(other.footnotes)))
    }

    private static func asReadBack(_ footnotes: [LampVerseFootnote]) throws -> [LampVerseFootnote] {
        verseFootnotes(from: try footnotesJSON(footnotes))
    }

    private static func footnotesJSON(_ footnotes: [LampVerseFootnote]) throws -> String {
        let values = footnotes.map { footnote -> [String: String] in
            var value = ["id": footnote.id, "content": footnote.content]
            if let kind = footnote.kind { value["type"] = kind }
            return value
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]), as: UTF8.self)
    }

    /// A note's new text, keeping the stored references, footnotes and media wherever the caller leaves them nil.
    public struct VerseNoteEdit: Sendable {
        public let title: String?
        public let content: String
        public let verseReferences: [Int]?
        public let footnotes: [LampVerseFootnote]?
        public let mediaJSON: String?

        public init(
            title: String? = nil, content: String, verseReferences: [Int]? = nil,
            footnotes: [LampVerseFootnote]? = nil, mediaJSON: String? = nil
        ) {
            self.title = title
            self.content = content
            self.verseReferences = verseReferences
            self.footnotes = footnotes
            self.mediaJSON = mediaJSON
        }

        /// True when the title, content and every supplied footnote are blank
        /// after trimming whitespace and newlines. `resolveNoteConflict` uses
        /// this rule to reject blank edits with `invalidPersonalContent`.
        /// Pictures (`mediaJSON`) and verse references don't count, so saving
        /// a picture-only edit deletes the note like any other empty edit.
        /// Nil footnotes count as none even when `note(existing:)` would
        /// keep the stored footnotes.
        public var isEmpty: Bool {
            title?.nilIfBlank == nil && content.nilIfBlank == nil
                && (footnotes ?? []).allSatisfy { $0.content.nilIfBlank == nil }
        }

        fileprivate func note(
            id: String, moduleID: String, reference: Int, existing: LampVerseNote?
        ) -> LampVerseNote {
            LampVerseNote(
                id: id, moduleID: moduleID, reference: reference, title: title?.nilIfBlank == nil ? nil : title,
                content: content, verseReferences: verseReferences ?? existing?.verseReferences ?? [],
                footnotes: footnotes ?? existing?.footnotes ?? [], mediaJSON: mediaJSON ?? existing?.mediaJSON
            )
        }
    }

    /// An edit to one verse, with an empty save deleting the note just as a single save does.
    public enum VerseNoteOperation: Sendable {
        case save(reference: Int, edit: VerseNoteEdit)
        case delete(reference: Int)
    }

    /// Applies one collection's edits in order, committing the notes and
    /// ledger together as one revision or changing nothing.
    public func applyVerseNoteOperations(
        _ operations: [VerseNoteOperation], moduleID: String = LampPersonalModule.notes.id
    ) throws {
        _ = try writeVerseNotes(operations, moduleID: moduleID)
    }

    private func writeVerseNotes(
        _ operations: [VerseNoteOperation], moduleID: String, cutsAtNUL: Bool = false
    ) throws -> LampVerseNote? {
        guard !operations.isEmpty else { return nil }
        let personal = moduleID == LampPersonalModule.notes.id
        var emptyFolders = Set<String>()
        let last = try openUserDatabase().write { db -> LampVerseNote? in
            // The triggers count individual rows. Only this transaction can see
            // those intermediate counts, so publish one step for each counter it moved.
            // An older module may have no revision row until its first edit.
            let revisions = operations.count > 1 ? try Row.fetchAll(db, sql: """
                WITH counters(kind) AS (VALUES ('note'), (?))
                SELECT kind, COALESCE(revision, 0) AS revision
                FROM counters LEFT JOIN personal_revisions USING (kind)
                """, arguments: ["note:" + moduleID]) : []
            var saved: LampVerseNote?
            for operation in operations {
                let reference: Int
                let edit: VerseNoteEdit?
                switch operation {
                case .save(let verse, let change): (reference, edit) = (verse, change)
                case .delete(let verse): (reference, edit) = (verse, nil)
                }
                let id = Self.noteID(moduleID: moduleID, reference: reference)
                let rows = personal ? try Self.myNoteRows(db, reference: reference) : []
                // Other devices hold My Notes by verse. Record nothing under a
                // stray's ID because a module's note can share it elsewhere.
                guard let edit, !edit.isEmpty else {
                    // A blank save where there is no note removes nothing.
                    // Recorded as a deletion, it would outrank an older note
                    // that another device hasn't sent yet.
                    if edit != nil, rows.isEmpty,
                       try Row.fetchOne(db, sql: "SELECT module_id, verse_id FROM personal_notes WHERE id = ?",
                                        arguments: [id]) == nil {
                        try Self.requireNotesModule(db, id: moduleID)
                        saved = nil
                        continue
                    }
                    var now = Self.nowMilliseconds()
                    for row in rows where !LampExactID.same(row["id"], id) {
                        let floor = LampPersonalSaveStamp.startOfSecond(after: row["last_modified"])
                        guard floor <= LampPersonalSaveStamp.latest else {
                            throw LampLibraryError.invalidPersonalContent(
                                "One copy has a change time Lamp can\u{2019}t date a choice after, so nothing was changed."
                            )
                        }
                        now = max(now, floor)
                        try Self.deleteNoteRow(db, id: row["id"])
                    }
                    if let owner = try deleteVerseNote(db, id: id, expectedModuleID: moduleID, now: now) {
                        emptyFolders.insert(owner)
                    } else if !rows.isEmpty {
                        // With only strays there was no row at the verse's key to name the folder.
                        emptyFolders.insert(Self.noteMediaOwnerID(reference))
                    }
                    saved = nil
                    continue
                }
                let shown = try personal ? rows.first : Self.shownNoteRow(db, reference: reference, moduleID: moduleID)
                let note = try saveNote(db, edit, reference: reference, moduleID: moduleID, over: shown, cutsAtNUL: cutsAtNUL)
                saved = note
                // Keep a deleted note's folder only if a later save names a file in it.
                if !emptyFolders.isEmpty,
                   let files = try? LampPortableDevotionalMedia.filenames(in: note.mediaJSON), !files.isEmpty {
                    emptyFolders.remove(Self.noteMediaOwnerID(of: note))
                }
            }
            for row in revisions {
                let before: Int64 = row["revision"]
                let kind: String = row["kind"]
                try db.execute(sql: """
                    UPDATE personal_revisions SET revision = ? + 1 WHERE kind = ? AND revision > ? + 1
                    """, arguments: [before, kind, before])
            }
            return saved
        }
        for owner in emptyFolders { removeNoteMedia(owner: owner) }
        return last
    }

    /// Every My Notes row on a verse, the one the reader shows first.
    private static func myNoteRows(_ db: Database, reference: Int) throws -> [Row] {
        try Row.fetchAll(db, sql: """
            SELECT * FROM personal_notes WHERE module_id = ? AND verse_id = ?
            ORDER BY \(verseNoteOrder)
            """, arguments: [LampPersonalModule.notes.id, reference])
    }

    /// The row the reader shows as a verse's note in My Notes or an editable module.
    private static func shownNoteRow(_ db: Database, reference: Int, moduleID: String) throws -> Row? {
        if moduleID == LampPersonalModule.notes.id { return try myNoteRows(db, reference: reference).first }
        return try Row.fetchOne(db, sql: """
            SELECT * FROM personal_notes WHERE id = ? AND module_id = ? AND verse_id = ?
            """, arguments: [noteID(moduleID: moduleID, reference: reference), moduleID, reference])
    }

    /// Writes an edit at the verse's own key. A row shown under another ID is
    /// removed, and the save is dated after it.
    private func saveNote(
        _ db: Database, _ edit: VerseNoteEdit, reference: Int, moduleID: String, over shown: Row?,
        cutsAtNUL: Bool = false
    ) throws -> LampVerseNote {
        let id = Self.noteID(moduleID: moduleID, reference: reference)
        let note = edit.note(id: id, moduleID: moduleID, reference: reference, existing: shown.map(makeVerseNote))
        guard let shown, !LampExactID.same(shown["id"], id) else {
            return try writeVerseNote(db, note, preserveLastModified: false, cutsAtNUL: cutsAtNUL)
        }
        let saved = try writeVerseNote(db, note, preserveLastModified: false, datedAfter: shown["last_modified"],
                                       cutsAtNUL: cutsAtNUL)
        try Self.deleteNoteRow(db, id: shown["id"])
        return saved
    }

    private static func recordNoteDeletion(_ db: Database, id: String, now: Int64) throws {
        // Read the stored second before deleting so the deletion outranks even a future save.
        try LampPersonalLedgerStore.recordDeletion(
            db, .note, id, storedSecondStatement: noteSecondStatement, now: now
        )
        try LampSyncDeletionMarks.tookACopy(db, .note, id)
    }

    // A new note on this verse will have the same ID. It must never
    // inherit the previous note's incoming copy.
    private static func deleteNoteRow(_ db: Database, id: String) throws {
        try db.execute(sql: "DELETE FROM personal_notes WHERE id = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM sync_conflicts WHERE kind = 'note' AND id = ?", arguments: [id])
    }

    public func deleteVerseNote(id: String) throws {
        let owner = try openUserDatabase().write { db in
            try deleteVerseNote(db, id: id, expectedModuleID: nil)
        }
        if let owner { removeNoteMedia(owner: owner) }
    }

    private func deleteVerseNote(
        _ db: Database, id: String, expectedModuleID: String?, now: Int64 = LampLibrary.nowMilliseconds()
    ) throws -> String? {
        let row = try Row.fetchOne(db, sql: "SELECT module_id, verse_id FROM personal_notes WHERE id = ?",
                                   arguments: [id])
        if let expectedModuleID {
            try Self.requireNotesModule(db, id: expectedModuleID)
            if let row, !LampExactID.same(row["module_id"], expectedModuleID) {
                throw LampLibraryError.invalidPersonalContent("This note belongs to another module.")
            }
        }
        try Self.recordNoteDeletion(db, id: id, now: now)
        try Self.deleteNoteRow(db, id: id)
        guard let row else { return nil }
        let moduleID: String = row["module_id"]
        let reference: Int = row["verse_id"]
        // A module owns all its pictures until removal, even with no notes left.
        guard moduleID == LampPersonalModule.notes.id else { return nil }
        let remaining = try Int.fetchOne(db, sql: """
            SELECT 1 FROM personal_notes WHERE module_id = ? AND verse_id = ? LIMIT 1
            """, arguments: [moduleID, reference])
        return remaining == nil ? Self.noteMediaOwnerID(reference) : nil
    }

    private func removeNoteMedia(owner: String) {
        guard let folder = LampPortableDevotionalMedia.folderURL(
            rootURL: rootURL, scope: .note, ownerID: owner
        ) else { return }
        try? fileManager.removeItem(at: folder)
    }

    /// Adds a column, tolerating another process having just added it.
    ///
    /// Checking the columns and then altering is two steps, and two
    /// libraries opening the same file for the first time can both see the
    /// column missing; the second `ALTER` then fails with "duplicate column
    /// name" and takes that whole open down with it. The library is opened
    /// by the app, by each lamp-mcp and by sync, so first opens do race.
    private static func addColumn(
        _ column: String, type: String, to table: String,
        existing: [String], in db: Database
    ) throws {
        guard !existing.contains(column) else { return }
        do {
            try db.execute(sql: "ALTER TABLE \(table) ADD COLUMN \(column) \(type)")
        } catch let error as DatabaseError where error.message?.contains("duplicate column") == true {
            // Someone else was a moment ahead; the column is there either way.
        }
    }

    /// Every installed notes module that has pictures, and the files each
    /// one needs, for a sync pass planning them.
    ///
    /// A module's pictures are not inside its `.lamp` — a module is one
    /// compressed database — so they travel on their own, as a book's do.
    /// Each module is asked separately, so one whose notes cannot be read
    /// does not hide another's pictures.
    public func noteModuleMediaFilenames() throws -> [(moduleID: String, filenames: [String])] {
        try installedModules()
            .filter { $0.kind == .notes && !$0.isBundled }
            .compactMap { module in
                guard let filenames = try? noteModuleMediaFilenames(moduleID: module.id),
                      !filenames.isEmpty else { return nil }
                return (module.id, filenames)
            }
    }

    /// The files one notes module's pictures live in, without repeats.
    public func noteModuleMediaFilenames(moduleID: String) throws -> [String] {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            let tables = try tableNames(in: db)
            guard tables.contains("note_entries"),
                  try columnNames(in: db, table: "note_entries").contains("media_json")
            else { return [] }
            var seen = Set<String>()
            var filenames: [String] = []
            for json in try String.fetchAll(db, sql: """
                SELECT media_json FROM note_entries WHERE media_json IS NOT NULL
                """) {
                // By filename alone, not through the decoded view: that view
                // knows two kinds of media, and an entry written by a newer
                // Lamp as some third kind would be dropped here — its
                // metadata carried to the other device and its bytes never
                // sent. What a file is called is all this needs to know.
                for filename in (try? LampPortableDevotionalMedia.filenames(in: json)) ?? []
                where seen.insert(filename).inserted {
                    filenames.append(filename)
                }
            }
            return filenames
        }
    }

    // Old imports may have a stray ID, but still render from the verse's folder.
    func heldNoteVerses() throws -> Set<Int> {
        try Self.heldNoteVerses(in: openUserDatabase())
    }

    private static func heldNoteVerses(in database: DatabaseQueue) throws -> Set<Int> {
        try database.read { db in
            try Int.fetchSet(db, sql: "SELECT verse_id FROM personal_notes WHERE module_id = ?",
                             arguments: [LampPersonalModule.notes.id])
        }
    }

    @TaskLocal static var afterNotePanes: (@Sendable () async -> Void)?

    func sweepNotePictures(
        deletedAt: [Int: Int64], open: @MainActor @Sendable () -> LampSyncOpenNotes,
        members: [String: Int64], recordedPictures: Set<String>
    ) async throws -> LampSyncWritingFiles.Pictures {
        guard !deletedAt.isEmpty else { return .init() }
        return try await sweepNotePictures(
            deletedAt: deletedAt, open: open, members: members, recordedPictures: recordedPictures,
            database: openUserDatabase(), fileManager: fileManager
        )
    }

    // Release the blocking lock without having to re-enter the library actor.
    // A concurrent import on that actor may already be waiting for the lock.
    private nonisolated func sweepNotePictures(
        deletedAt: [Int: Int64], open: @MainActor @Sendable () -> LampSyncOpenNotes,
        members: [String: Int64], recordedPictures: Set<String>, database: DatabaseQueue, fileManager: FileManager
    ) async throws -> LampSyncWritingFiles.Pictures {
        var result = LampSyncWritingFiles.Pictures()
        let folders = try LampSyncDevotionalMedia.pictureFolders(
            scope: .note, matching: Set(deletedAt.keys.map(String.init)), in: rootURL, fileManager: fileManager
        )
        var candidates = Set((folders ?? [:]).keys.compactMap(Int.init))
        var pictures: [(path: String, verse: Int)] = []
        for path in Array(members.keys) + recordedPictures {
            guard let verse = LampSyncNotePictures.verse(of: path), deletedAt[verse] != nil else { continue }
            candidates.insert(verse)
            pictures.append((path, verse))
        }
        guard !candidates.isEmpty else { return result }

        let lock = try Self.lockModuleIDs(at: rootURL, using: fileManager)
        defer { lock.unlock() }
        // A pane can save and close while we await it. Check rows after
        // the callback so that save still protects the folder.
        let panes = await open()
        await Self.afterNotePanes?()
        try Task.checkCancellation()
        let held = try Self.heldNoteVerses(in: database)
        let gone = candidates.filter {
            LampSyncWritingFiles.Sweep.swept(deleted: true, held: held.contains($0), open: panes.holds($0), moving: false)
        }
        for (path, verse) in pictures where gone.contains(verse) {
            guard let written = members[path], let deletion = deletedAt[verse] else { continue }
            result.deletions[path] = LampWritingDocumentStore.deletionStamp(written: written, deletion: deletion)
        }
        if let folders {
            result.cleared = try clearPictureFolders(
                folders, removing: Set(gone.map(String.init)), paths: pictures.map { ($0.path, String($0.verse)) },
                removed: &result.folders, fileManager: fileManager
            )
        }
        return result
    }

    /// Every personal note that has media, for a sync pass planning files.
    ///
    /// Only the notes with attachments: a library of thousands of notes and
    /// a handful of pictures should cost a sync the handful.
    public func personalNotesWithMedia() throws -> [LampVerseNote] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, module_id, verse_id, title, content,
                       verse_refs_json, footnotes_json, media_json, last_modified
                FROM personal_notes
                WHERE module_id = 'personal-notes'
                  AND media_json IS NOT NULL AND media_json != '[]'
                ORDER BY verse_id, id
                """).map(makeVerseNote)
        }
    }

    /// Which folder a verse's note keeps its media in.
    ///
    /// The verse, not the note's id: a personal note is one per verse and
    /// its id is `personal-notes:<reference>`, whose colon has no business
    /// in a path. The reference is the stable, safe name for the same thing.
    public nonisolated static func noteMediaOwnerID(_ reference: Int) -> String {
        String(reference)
    }

    /// Which folder a notes **module** keeps its pictures in.
    ///
    /// Named apart from a verse rather than merely *expected* to differ. A
    /// module ID may be any run of letters and digits, `43011035` among
    /// them, and the reader's own notes are keyed by exactly that number —
    /// so a module could have been handed the folder of a verse's pictures,
    /// where receiving the module's copy replaces the reader's and deleting
    /// the reader's last note on that verse takes the module's away. The
    /// prefix makes the two sets of names disjoint, since a verse is all
    /// digits. The *remote* path is unchanged: there the module's own
    /// segment keeps them apart.
    public nonisolated static func noteModuleMediaOwnerID(_ moduleID: String) -> String {
        "module-\(moduleID)"
    }

    /// Which folder a note's media sits in, personal or from a module.
    ///
    /// The reader's own notes are one per verse and keyed by it. A module's
    /// pictures belong to the module — it declares them once at its root and
    /// its notes refer to them by id — so they are keyed by the module, as a
    /// book's are.
    public nonisolated static func noteMediaOwnerID(of note: LampVerseNote) -> String {
        note.moduleID == LampPersonalModule.notes.id
            ? noteMediaOwnerID(note.reference)
            : noteModuleMediaOwnerID(note.moduleID)
    }

    /// Where a note's picture is, for a `media/<id>` link in its text.
    ///
    /// Nil when the note names no such media — a link to an id the note does
    /// not carry resolves to nothing rather than to an invented filename.
    public nonisolated static func noteMediaURL(
        for link: URL, in note: LampVerseNote, rootURL: URL
    ) -> URL? {
        let references = LampMediaReference.list(fromJSON: note.mediaJSON)
        guard !references.isEmpty else { return nil }
        let resolved = LampPortableDevotionalMedia.libraryURL(
            for: link,
            rootURL: rootURL,
            devotionalID: noteMediaOwnerID(of: note),
            references: references,
            scope: .note
        )
        return resolved == link ? nil : resolved
    }

    /// Where this library keeps a verse note's media.
    public nonisolated static func noteMediaFolderURL(
        rootURL: URL, reference: Int
    ) -> URL? {
        LampPortableDevotionalMedia.folderURL(
            rootURL: rootURL, scope: .note, ownerID: noteMediaOwnerID(reference)
        )
    }

    /// A highlight set records its translation by the ID it had first
    /// (`LampTranslationID.original`), so one asked for by either of its IDs
    /// is matched by every ID it has gone by.
    private static func translationIDs(_ translationID: String) -> (placeholders: String, arguments: StatementArguments) {
        let ids = LampTranslationID.equivalents(of: translationID)
        return (Array(repeating: "?", count: ids.count).joined(separator: ", "), StatementArguments(ids))
    }

    public func highlightSets(translationID: String? = nil) throws -> [LampHighlightSet] {
        let queue = try openUserDatabase()
        return try queue.read { db in try highlightSets(in: db, translationID: translationID) }
    }

    private nonisolated func highlightSets(in db: Database, translationID: String?) throws -> [LampHighlightSet] {
        var sql = "SELECT * FROM highlight_sets"
        var arguments = StatementArguments()
        if let translationID {
            let ids = Self.translationIDs(translationID)
            sql += " WHERE translation_id IN (\(ids.placeholders))"
            arguments = ids.arguments
        }
        sql += " ORDER BY name COLLATE NOCASE, created"
        return try Row.fetchAll(db, sql: sql, arguments: arguments).map(makeHighlightSet)
    }

    private nonisolated func makeHighlightSet(_ row: Row) -> LampHighlightSet {
        let created: Int = row["created"]
        let lastModified: Int = row["last_modified"]
        return LampHighlightSet(
            id: row["id"],
            name: row["name"],
            description: row["description"],
            translationID: row["translation_id"],
            created: Date(timeIntervalSince1970: TimeInterval(created)),
            lastModified: Date(timeIntervalSince1970: TimeInterval(lastModified)),
            moduleID: row["module_id"]
        )
    }

    /// Read the live sets in library order for deletion lookup. A set already
    /// synced before the library kept its publication name may never arrive
    /// again, so fill that gap from this source's records on the same pass.
    func highlightSetIDsForSync(backfillingFrom moduleIDs: [String: String]) throws -> [String] {
        let sets = try highlightSets()
        let ids = sets.map(\.id)
        guard !moduleIDs.isEmpty else { return ids }
        let missing = Set(sets.lazy.filter { $0.moduleID == nil }.map { LampExactID($0.id) })
        guard !missing.isEmpty else { return ids }
        let names = moduleIDs.filter { missing.contains(LampExactID($0.key)) }
        guard !names.isEmpty else { return ids }
        let queue = try openUserDatabase()
        try queue.write { db in
            for (setID, moduleID) in names {
                guard !setID.utf8.contains(0), !moduleID.isEmpty, !moduleID.utf8.contains(0) else { continue }
                try db.execute(
                    sql: "UPDATE highlight_sets SET module_id = ? WHERE id = ? AND module_id IS NULL",
                    arguments: [moduleID, setID]
                )
            }
        }
        return ids
    }

    /// The phone's conversion keeps the module ID a set was published under.
    /// This metadata leaves the set's edit time and ledger alone.
    public func recordHighlightSetModuleID(_ moduleID: String?, forSet setID: String) throws {
        if let moduleID, moduleID.isEmpty || moduleID.utf8.contains(0) {
            throw LampLibraryError.invalidPersonalContent("A module ID must be non-empty and contain no NUL.")
        }
        // GRDB binds text up to the first NUL, which could match a different set.
        guard !setID.utf8.contains(0) else {
            throw LampLibraryError.invalidPersonalContent("A highlight set ID cannot contain NUL.")
        }
        let queue = try openUserDatabase()
        try queue.write { db in
            try db.execute(
                sql: "UPDATE highlight_sets SET module_id = ? WHERE id = ?",
                arguments: [moduleID, setID]
            )
            guard db.changesCount > 0 else {
                throw LampLibraryError.invalidPersonalContent("Highlight set \(setID) does not exist.")
            }
        }
    }

    /// Which run of highlight changes a file holds, and how far along it is.
    /// An erase, in any library, starts another run. A copy from before a
    /// fold is in the same run but has counted fewer changes.
    private struct HighlightHistory {
        static let key = "highlight_history"
        let run: Int64
        let changes: Int64

        init?(_ db: Database) throws {
            guard let row = try Row.fetchOne(db, sql: """
                SELECT run.revision AS run, highlight.revision AS changes
                FROM personal_revisions run, personal_revisions highlight
                WHERE run.kind = ? AND highlight.kind = 'highlight'
                """, arguments: [Self.key]) else { return nil }
            (run, changes) = (row["run"], row["changes"])
        }

        func includes(_ earlier: HighlightHistory) -> Bool {
            run == earlier.run && changes >= earlier.changes
        }
    }

    /// Resolve only reader operations. A sync file or ledger entry still
    /// belongs to its exact set, which an older device can publish again.
    private func readerSetID(_ db: Database, _ id: String) throws -> String {
        guard !id.utf8.contains(0) else {
            throw LampLibraryError.invalidPersonalContent("A highlight set ID cannot contain NUL.")
        }
        var current = LampExactID(id)
        var visited = Set<LampExactID>()
        while visited.insert(current).inserted {
            if try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM highlight_sets WHERE id = ?)",
                                 arguments: [current.string]) == true {
                return current.string
            }
            if let redirect = highlightRedirects[current] {
                if try HighlightHistory(db)?.includes(redirect.fold) == true {
                    current = redirect.into
                    continue
                }
                // For good: this file's count can pass the fold's later.
                highlightRedirects[current] = nil
            }
            guard let next = try String.fetchOne(
                db, sql: "SELECT into_id FROM highlight_set_folds WHERE folded_id = ?", arguments: [current.string]
            ) else { return current.string }
            current = LampExactID(next)
        }
        return id
    }

    private func readerKey(_ db: Database, _ key: LampVerseHighlightKey) throws -> LampVerseHighlightKey {
        try LampVerseHighlightKey(
            setID: readerSetID(db, key.setID), reference: key.reference, startOffset: key.startOffset,
            endOffset: key.endOffset, style: key.style, color: key.color
        )
    }

    /// The same identity and initial name as the reader's first mark.
    /// Finding a set, including a renamed one, is not an edit.
    public func ensureDefaultHighlightSet(translationID: String) throws -> LampHighlightSet {
        let original = LampTranslationID.original(translationID)
        return try saveHighlightSet(
            .init(id: "personal-highlights:" + original, name: "My Highlights", translationID: original),
            onlyIfMissing: true
        )
    }

    /// A save preserves the stored module ID and ignores any supplied on the set.
    /// A retired set cannot be renamed because the reader chose a set that is gone.
    @discardableResult
    public func saveHighlightSet(_ set: LampHighlightSet) throws -> LampHighlightSet {
        try saveHighlightSet(set, onlyIfMissing: false)
    }

    private func saveHighlightSet(_ set: LampHighlightSet, onlyIfMissing: Bool) throws -> LampHighlightSet {
        let name = set.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw LampLibraryError.invalidPersonalContent("A highlight set needs a name.")
        }
        let prefix = "personal-highlights:"
        if set.id.utf8.starts(with: prefix.utf8) {
            let translation = String(decoding: set.id.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
            // Renaming a default must not put another translation's marks under its ID.
            guard LampTranslationID.equivalents(of: set.translationID).contains(where: {
                LampExactID.same($0, translation)
            }) else { throw LampLibraryError.unsafeModuleIdentifier(set.id) }
            try validateIdentifier(translation)
        } else {
            try validateIdentifier(set.id)
        }
        let queue = try openUserDatabase()
        // Its own edit is stored in a later second than the stored copy and
        // any deletion (`saveStamp`): by the clock alone, a rename of a set
        // synced from a device whose clock is fast went in older and lost at
        // the merge. Its presence stays at the clock: the pass reads a set's
        // ledger times as its file's, against a tombstone dated by the clock
        // (`LampSyncSavedAt`, `LampSyncHighlightModules.queuedDeletions`).
        return try queue.write { db in
            let now = Self.nowMilliseconds()
            let stored = try Row.fetchOne(db, sql: """
                SELECT * FROM highlight_sets WHERE id = ?
                """, arguments: [set.id])
            if onlyIfMissing, let stored { return makeHighlightSet(stored) }
            if stored == nil {
                let survivor = try readerSetID(db, set.id)
                if !LampExactID.same(survivor, set.id) {
                    // The default itself can have folded into another set.
                    if onlyIfMissing, let row = try Row.fetchOne(
                        db, sql: "SELECT * FROM highlight_sets WHERE id = ?", arguments: [survivor]
                    ) { return makeHighlightSet(row) }
                    throw LampLibraryError.highlightSetNotFound(set.id)
                }
            }
            let stamp = LampPersonalSaveStamp.save(
                now: now, storedSecond: stored?["last_modified"],
                deletedAt: try LampPersonalLedgerStore.entry(db, .highlightSet, set.id)?.deletedAt
            )
            // Recorded by the translation's first ID, which every device writes alike.
            let created: Int = stored?["created"] ?? Int(set.created.timeIntervalSince1970)
            let saved = LampHighlightSet(
                id: set.id,
                name: name,
                description: set.description?.nilIfBlank,
                translationID: LampTranslationID.original(set.translationID),
                created: Date(timeIntervalSince1970: TimeInterval(created)),
                lastModified: Date(timeIntervalSince1970: Double(stamp / 1_000)),
                moduleID: stored?["module_id"]
            )
            try db.execute(sql: """
                INSERT INTO highlight_sets (
                    id, name, description, translation_id, created, last_modified, module_id
                ) VALUES (?, ?, ?, ?, ?, ?, NULL)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    description = excluded.description,
                    translation_id = excluded.translation_id,
                    last_modified = excluded.last_modified,
                    module_id = COALESCE(excluded.module_id, highlight_sets.module_id)
                """, arguments: [
                    saved.id, saved.name, saved.description, saved.translationID,
                    created, stamp / 1_000,
                ])
            try Self.recordPresence(db, .highlightSet, set.id, at: now)
            return saved
        }
    }

    /// Returns the module IDs of folded sets retired with this set. A client
    /// queues one only if it has a file record for that path at that source.
    /// Deleting an already folded set leaves its survivor alone.
    ///
    /// Every device derives the same ID for a default set. With
    /// `keepingSetElsewhere`, record only this set's marks as deleted.
    /// Another device can name the same colour and style differently.
    @discardableResult
    public func deleteHighlightSet(id: String, keepingSetElsewhere: Bool = false) throws -> [String] {
        try deleteHighlightSetUnlessFolded(id: id, keepingSetElsewhere: keepingSetElsewhere) ?? []
    }

    /// ``deleteHighlightSet(id:keepingSetElsewhere:)``, returning nil where the
    /// set had folded into another, so nothing was deleted and its file must
    /// not be queued for removal.
    public func deleteHighlightSetUnlessFolded(
        id: String, keepingSetElsewhere: Bool = false
    ) throws -> [String]? {
        let queue = try openUserDatabase()
        let deleted: [String]? = try queue.write { db in
            guard LampExactID.same(try readerSetID(db, id), id) else { return nil }
            // A changed phone file can have arrived since the fold. If
            // its reader renamed it, it now stands on its own.
            let folded = try Row.fetchAll(db, sql: """
                SELECT f.folded_id, f.module_id AS folded_module, s.*
                FROM highlight_set_folds f LEFT JOIN highlight_sets s ON s.id = f.folded_id
                WHERE f.into_id = ? ORDER BY f.folded_id
                """, arguments: [id])
            var retired: [String] = []
            for row in folded {
                if (row["id"] as String?) != nil {
                    guard let survivor = try Row.fetchOne(db, sql: "SELECT * FROM highlight_sets WHERE id = ?", arguments: [id]),
                          LampSyncHighlightModules.foldsIntoDefault(makeHighlightSet(row), default: makeHighlightSet(survivor))
                    else { continue }
                }
                try Self.recordDeletion(db, .highlightSet, row["folded_id"])
                retired.append(row["folded_module"])
            }
            // A folded set that came back and is deleted now was the reader's
            // own choice. An edit still open on it must not reach the set it
            // once folded into.
            try db.execute(
                sql: "DELETE FROM highlight_set_folds WHERE into_id = ? OR folded_id = ?", arguments: [id, id]
            )
            // A set made again must not bring back the reader's old marks.
            try Self.recordHighlightDeletions(db, matching: "set_id = ?", arguments: [id])
            if !keepingSetElsewhere {
                for row in try Row.fetchAll(
                    db, sql: "SELECT set_id, color, style FROM highlight_themes WHERE set_id = ?",
                    arguments: [id]
                ) {
                    try Self.recordDeletion(db, .highlightTheme, Self.highlightThemeKey(
                        setID: row["set_id"], color: row["color"], style: row["style"]
                    ))
                }
                // At the clock, not after the set's second: the pass queues the
                // set's file for deletion at this time, and one dated ahead would
                // tombstone another set published at that path meanwhile.
                try Self.recordDeletion(db, .highlightSet, id)
            }
            try db.execute(sql: "DELETE FROM highlights WHERE set_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM highlight_themes WHERE set_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM highlight_sets WHERE id = ?", arguments: [id])
            return retired
        }
        guard let deleted else { return nil }
        highlightRedirects[LampExactID(id)] = nil
        return deleted
    }

    /// A sweep by a device unaware of the fold can leave the old file
    /// as the only surviving copy. Release its claim until it comes down.
    func highlightFoldClaims() throws -> [(id: LampExactID, moduleID: String, held: Bool)] {
        try openUserDatabase().read { db in
            try Row.fetchAll(db, sql: """
                SELECT f.folded_id, f.module_id, s.id AS survivor
                FROM highlight_set_folds f LEFT JOIN highlight_sets s ON s.id = f.into_id
                """).map { row in
                    let id: String = row["folded_id"]
                    let alive = (row["survivor"] as String?) != nil
                    let held = try alive || Self.isDeleted(db, .highlightSet, id, itemModified: nil)
                    return (LampExactID(id), row["module_id"], held)
                }
        }
    }

    public struct HighlightSetFold: Equatable, Sendable {
        public let from: String
        public let into: String
        /// Marks moved and duplicate marks joined, before applying deletions.
        public let moved: Int
        public let joined: Int
    }

    /// Another device can still have unsent marks under the retired ID.
    /// Removing the local row must leave no new deletion in the ledger.
    func foldHighlightSet(
        _ from: String, into: String, keepingSurvivorName: Bool = false
    ) throws -> HighlightSetFold? {
        guard from != into, !from.utf8.contains(0), !into.utf8.contains(0) else { return nil }
        let folded: (HighlightSetFold, HighlightHistory?)? = try openUserDatabase().write { db in
            func row(_ id: String) throws -> Row? {
                try Row.fetchOne(db, sql: "SELECT * FROM highlight_sets WHERE id = ?", arguments: [id])
            }
            guard let source = try row(from), let survivor = try row(into),
                  LampTranslationID.sameTranslation(source["translation_id"], survivor["translation_id"])
            else { return nil }

            if keepingSurvivorName {
                // Recheck under the write lock. A rename since gathering
                // can turn the phone default into a deliberate set.
                guard LampSyncHighlightModules.foldsIntoDefault(makeHighlightSet(source), default: makeHighlightSet(survivor))
                else { return nil }
                try db.execute(sql: """
                    INSERT OR REPLACE INTO highlight_set_folds (folded_id, into_id, module_id)
                    VALUES (?, ?, ?)
                    """, arguments: [from, into, source["module_id"] as String])
            }

            // A duplicate can lose its row below. Only a live source row
            // tells us the other set still holds this mark or theme.
            let marks = try Row.fetchAll(db, sql: """
                SELECT ? AS set_id, ref, sc, ec, style, color FROM highlights WHERE set_id = ?
                """, arguments: [into, from]).map(Self.highlightKey)
            let themes = try Row.fetchAll(db, sql: """
                SELECT color, style FROM highlight_themes WHERE set_id = ?
                """, arguments: [from]).map {
                    Self.highlightThemeKey(setID: into, color: $0["color"], style: $0["style"])
                }
            let renamed = [LampExactID(from): into]
            // With several servers listed, a deletion only heard was of its
            // own set's copy, and may not take one held in the other that the
            // set hadn't joined yet.
            var live: [(kind: LampPersonalItemKind, key: String)] = []
            if try LampSyncServersMet(db).servers.count > 1 {
                let kept = try Row.fetchAll(db, sql: "SELECT * FROM highlights WHERE set_id IN (?, ?)", arguments: [from, into])
                    .map { (kind: LampPersonalItemKind.highlight, key: Self.highlightKey($0)) }
                    + Row.fetchAll(db, sql: "SELECT * FROM highlight_themes WHERE set_id IN (?, ?)", arguments: [from, into])
                    .map { (kind: .highlightTheme,
                            key: Self.highlightThemeKey(setID: $0["set_id"], color: $0["color"], style: $0["style"])) }
                let otherSet = [LampExactID(from): into, LampExactID(into): from]
                for (kind, key) in kept {
                    let mine = try LampPersonalLedgerStore.entry(db, kind, key) ?? .init()
                    let other = try LampPersonalLedgerStore.entry(
                        db, kind, Self.renamingSet(in: key, kind: kind, by: otherSet)
                    ) ?? .init()
                    guard LampSyncHighlightModules.staysAsSetsFold(mine, other: other) else { continue }
                    live.append((kind, Self.renamingSet(in: key, kind: kind, by: renamed)))
                }
            }

            // Prefer the survivor's local row ID. GROUP BY puts two NULL
            // colours together, just as the single-mark lookup does.
            try db.execute(sql: """
                DELETE FROM highlights WHERE set_id IN (?, ?) AND id NOT IN (
                    SELECT COALESCE(MIN(CASE WHEN set_id = ? THEN id END), MIN(id))
                    FROM highlights WHERE set_id IN (?, ?)
                    GROUP BY ref, sc, ec, style, color
                )
                """, arguments: [from, into, into, from, into])
            try db.execute(sql: "UPDATE highlights SET set_id = ? WHERE set_id = ?", arguments: [into, from])
            let moved = db.changesCount

            let later = (source["last_modified"] as Int) > (survivor["last_modified"] as Int)
            let named = later && !keepingSurvivorName ? source : survivor
            let description = (named["description"] as String?) ?? (keepingSurvivorName ? source["description"] : nil)
            // A default fold crosses paths. Never inherit the phone path.
            let inherited: String? = keepingSurvivorName ? nil : source["module_id"]
            try db.execute(sql: """
                UPDATE highlight_sets SET name = ?, description = ?, last_modified = MAX(last_modified, ?),
                    created = MIN(created, ?), module_id = COALESCE(module_id, ?) WHERE id = ?
                """, arguments: [
                    named["name"] as String, description, source["last_modified"] as Int,
                    source["created"] as Int, inherited, into
                ])
            let held = try Row.fetchAll(db, sql: "SELECT color, style FROM highlight_themes WHERE set_id = ?", arguments: [into])
                .map { LampExactID(Self.highlightThemeKey(setID: into, color: $0["color"], style: $0["style"])) }
            // A theme has no edit second of its own. Use the parents' seconds.
            try db.execute(sql: """
                INSERT INTO highlight_themes (set_id, color, style, name, description)
                SELECT ?, color, style, name, description FROM highlight_themes WHERE set_id = ?
                ON CONFLICT(set_id, color, style) DO UPDATE SET
                    name = excluded.name, description = excluded.description WHERE ?
                """, arguments: [into, from, later])
            try db.execute(sql: "DELETE FROM highlight_themes WHERE set_id = ?", arguments: [from])

            try Self.moveRenamedSetKeys(db, by: renamed, folding: from)
            try LampSyncDeletionMarks.moveAside(db, folding: from) { Self.renamingSet(in: $1, kind: $0, by: renamed) }
            try LampSyncTakenIn.rename(db, held: Set(held)) { Self.renamingSet(in: $1, kind: $0, by: renamed) }
            // Check the joined deletion so a refold makes the same decision.
            // Dating presence past the set deletion keeps even a slow clock's
            // next removal beyond the reach of this rule.
            if let deletion = try LampPersonalLedgerStore.entry(db, .highlightSet, into)?.deletedAt,
               deletion < .max {
                func keep(_ kind: LampPersonalItemKind, _ keys: [String]) throws {
                    for key in keys {
                        guard let time = try LampPersonalLedgerStore.entry(db, kind, key)?.deletedAt,
                              time <= deletion else { continue }
                        try Self.joinLedgerEntry(db, kind, key, .init(presentSince: deletion + 1, deletedAt: nil))
                    }
                }
                try keep(.highlight, marks)
                try keep(.highlightTheme, themes)
            }
            for (kind, key) in live
            where try Self.isDeleted(db, kind, key, itemModified: nil) && LampSyncDeletionMarks.origin(db, kind, key) == .heard {
                try LampPersonalLedgerStore.recordSave(db, kind, key, at: Self.nowMilliseconds())
            }
            try Self.sweepFoldedHighlights(db, setID: into)
            try db.execute(sql: "DELETE FROM highlight_sets WHERE id = ?", arguments: [from])
            return (HighlightSetFold(from: from, into: into, moved: moved, joined: marks.count - moved),
                    try HighlightHistory(db))
        }
        guard let (fold, history) = folded else { return nil }
        highlightRedirects[LampExactID(fold.from)] = history.map { (LampExactID(fold.into), $0) }
        highlightSetFoldCount &+= 1
        return fold
    }

    /// A deletion in either set can now reach a mark or theme in the other,
    /// but not one of this device's own at a server that never had it.
    ///
    /// One the server made that takes a mark this way stays the server's.
    /// Nobody deleted this device's mark, and no other server is told so.
    private static func sweepFoldedHighlights(_ db: Database, setID: String) throws {
        let arrived = try LampSyncArrivedDeletions(db, at: syncingAt)
        for row in try Row.fetchAll(db, sql: "SELECT * FROM highlights WHERE set_id = ?", arguments: [setID]) {
            let key = highlightKey(row)
            if try isDeleted(db, .highlight, key, itemModified: nil), try !arrived.keeps(db, .highlight, key) {
                try db.execute(sql: "DELETE FROM highlights WHERE id = ?", arguments: [row["id"] as Int64])
            }
        }
        for row in try Row.fetchAll(db, sql: "SELECT * FROM highlight_themes WHERE set_id = ?", arguments: [setID]) {
            let color: String = row["color"], style: Int = row["style"]
            let key = highlightThemeKey(setID: setID, color: color, style: style)
            if try isDeleted(db, .highlightTheme, key, itemModified: nil), try !arrived.keeps(db, .highlightTheme, key) {
                try db.execute(sql: "DELETE FROM highlight_themes WHERE set_id = ? AND color = ? AND style = ?",
                               arguments: [setID, color, style])
            }
        }
    }

    /// Every colour a highlight of mine is made in, as core spells colours:
    /// what a search can be narrowed to besides the palette and the themes.
    public func highlightColorsInUse() throws -> Set<String> {
        let queue = try openUserDatabase()
        let colors = try queue.read { db in
            try String?.fetchAll(db, sql: "SELECT DISTINCT color FROM highlights")
        }
        return Set(colors.map(LampHighlightSearch.normalizedColor))
    }

    public func highlightThemes(setID: String) throws -> [LampHighlightTheme] {
        let queue = try openUserDatabase()
        return try queue.read { db in try highlightThemes(in: db, setID: readerSetID(db, setID)) }
    }

    private func highlightThemes(in db: Database, setID: String) throws -> [LampHighlightTheme] {
        try Row.fetchAll(db, sql: """
            SELECT set_id, color, style, name, description
            FROM highlight_themes WHERE set_id = ?
            ORDER BY name COLLATE NOCASE, color, style
            """, arguments: [setID]).compactMap(makeHighlightTheme)
    }

    @discardableResult
    public func saveHighlightTheme(_ theme: LampHighlightTheme) throws -> LampHighlightTheme {
        let name = theme.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw LampLibraryError.invalidPersonalContent("A highlight theme needs a name.")
        }
        return try openUserDatabase().write { db in
            let saved = LampHighlightTheme(
                setID: try readerSetID(db, theme.setID),
                color: theme.color,
                style: theme.style,
                name: name,
                description: theme.description?.nilIfBlank
            )
            try db.execute(sql: """
                INSERT INTO highlight_themes (set_id, color, style, name, description)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(set_id, color, style) DO UPDATE SET
                    name = excluded.name,
                    description = excluded.description
                """, arguments: [
                    saved.setID, saved.color, saved.style.rawValue, saved.name, saved.description,
                ])
            try Self.recordPresence(db, .highlightTheme, Self.highlightThemeKey(
                setID: saved.setID, color: saved.color, style: saved.style.rawValue
            ))
            return saved
        }
    }

    public func deleteHighlightTheme(setID: String, color: String, style: LampHighlightStyle) throws {
        let normalizedColor = color.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        let queue = try openUserDatabase()
        try queue.write { db in
            let setID = try readerSetID(db, setID)
            try db.execute(sql: """
                DELETE FROM highlight_themes WHERE set_id = ? AND color = ? AND style = ?
                """, arguments: [setID, normalizedColor, style.rawValue])
            try Self.recordDeletion(db, .highlightTheme, Self.highlightThemeKey(
                setID: setID, color: normalizedColor, style: style.rawValue
            ))
        }
    }

    public func verseHighlights(
        translationID: String,
        reference: Int
    ) throws -> [LampVerseHighlight] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT h.id, h.set_id, s.translation_id, h.ref,
                       h.sc, h.ec, h.style, h.color
                FROM highlights h
                JOIN highlight_sets s ON s.id = h.set_id
                WHERE s.translation_id IN (\(Self.translationIDs(translationID).placeholders)) AND h.ref = ?
                ORDER BY h.sc, h.ec, h.id
                """, arguments: Self.translationIDs(translationID).arguments + [reference]).map(makeVerseHighlight)
        }
    }

    public func moduleVerseHighlights(
        moduleID: String,
        reference: Int
    ) throws -> [LampVerseHighlight] {
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            try readModuleHighlights(in: db, referenceRange: reference...reference)
        }
    }

    public func moduleVerseHighlights(
        moduleID: String,
        bookNumber: Int,
        chapterNumber: Int
    ) throws -> [LampVerseHighlight] {
        let base = bookNumber * 1_000_000 + chapterNumber * 1_000
        let queue = try openDatabase(moduleID: moduleID)
        return try queue.read { db in
            try readModuleHighlights(in: db, referenceRange: base...(base + 999))
        }
    }

    public func verseHighlights(
        translationID: String,
        bookNumber: Int,
        chapterNumber: Int
    ) throws -> [LampVerseHighlight] {
        let base = bookNumber * 1_000_000 + chapterNumber * 1_000
        let queue = try openUserDatabase()
        return try queue.read { db in
            try chapterHighlights(in: db, translationID: translationID, base: base)
        }
    }

    private func chapterHighlights(in db: Database, translationID: String, base: Int) throws -> [LampVerseHighlight] {
        let ids = Self.translationIDs(translationID)
        return try personalHighlights(
            in: db, matching: "s.translation_id IN (\(ids.placeholders)) AND h.ref BETWEEN ? AND ?",
            arguments: ids.arguments + [base, base + 999]
        )
    }

    /// One snapshot of all personal sets for the translation, including sets without marks.
    /// Sets follow highlightSets (case-insensitive name, then creation time) and themes
    /// follow highlightThemes (case-insensitive name, then color and style).
    /// Each requested chapter contributes verses 0...999 once. Highlights across all sets
    /// ascend by reference, start offset, end offset, then row ID.
    public func highlightPassage(
        translationID: String, chapters: [(book: Int, chapter: Int)]
    ) throws -> LampHighlightPassage {
        let bases = Set(chapters.map { $0.book * 1_000_000 + $0.chapter * 1_000 })
        let queue = try openUserDatabase()
        return try queue.read { db in
            let sets = try highlightSets(in: db, translationID: translationID).map { set in
                LampHighlightPassage.ThemedSet(set: set, themes: try highlightThemes(in: db, setID: set.id))
            }
            let highlights = try bases.sorted().flatMap { base in
                try chapterHighlights(in: db, translationID: translationID, base: base)
            }
            return LampHighlightPassage(sets: sets, highlights: highlights)
        }
    }

    /// Personal highlights across translations, ascending by reference, start offset,
    /// end offset, then row ID. Each nil filter is unrestricted. An empty filter
    /// matches nothing. Set IDs are compared byte for byte.
    public func verseHighlights(
        setIDs: [String]? = nil, references: Set<Int>? = nil
    ) throws -> [LampVerseHighlight] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            // Bind each list once so a Bible-wide selection fits SQLite's variable limit.
            var filters: [String] = []
            var arguments = StatementArguments()
            if let setIDs {
                let setIDs = try setIDs.map { try readerSetID(db, $0) }
                filters.append("h.set_id IN (SELECT value FROM json_each(?))")
                arguments += [String(decoding: try JSONEncoder().encode(setIDs), as: UTF8.self)]
            }
            if let references {
                filters.append("h.ref IN (SELECT value FROM json_each(?))")
                arguments += [String(decoding: try JSONEncoder().encode(references), as: UTF8.self)]
            }
            return try personalHighlights(
                in: db, matching: filters.isEmpty ? "1" : filters.joined(separator: " AND "),
                arguments: arguments
            )
        }
    }

    private func personalHighlights(
        in db: Database, matching condition: String, arguments: StatementArguments, ordered: Bool = true
    ) throws -> [LampVerseHighlight] {
        // Search keeps its original input order for ranking.
        let order = ordered ? "ORDER BY h.ref, h.sc, h.ec, h.id" : ""
        return try Row.fetchAll(db, sql: """
            SELECT h.id, h.set_id, s.translation_id, h.ref,
                   h.sc, h.ec, h.style, h.color
            FROM highlights h
            JOIN highlight_sets s ON s.id = h.set_id
            WHERE \(condition)
            \(order)
            """, arguments: arguments).map(makeVerseHighlight)
    }

    @discardableResult
    public func saveVerseHighlight(
        translationID: String,
        reference: Int,
        startOffset: Int,
        endOffset: Int,
        style: LampHighlightStyle = .highlight,
        color: String? = nil,
        setID: String? = nil
    ) throws -> LampVerseHighlight {
        // A translation's default set is named, and records it, by its first
        // ID, which every device computes alike, before a rename or after.
        let translationID = LampTranslationID.original(translationID)
        let requested = setID ?? "personal-highlights:\(translationID)"
        let now = Int(Date().timeIntervalSince1970)
        let queue = try openUserDatabase()
        return try queue.write { db in
            let resolvedSetID = try readerSetID(db, requested)
            try db.execute(sql: """
                INSERT INTO highlight_sets (
                    id, name, description, translation_id, created, last_modified
                ) VALUES (?, ?, NULL, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET last_modified = excluded.last_modified
                """, arguments: [resolvedSetID, "My Highlights", translationID, now, now])
            let key = LampVerseHighlightKey(
                setID: resolvedSetID, reference: reference, startOffset: startOffset,
                endOffset: endOffset, style: style, color: color
            )
            return try Self.insertHighlight(db, key.normalizedForSave, translationID: translationID)
        }
    }

    /// Saves using the set's translation. A set deleted during editing stays deleted.
    /// Like a move, this strips one leading # and uppercases only six- or
    /// eight-digit hex colours. Names and short hex colours keep their case.
    @discardableResult
    public func saveVerseHighlight(inExistingSet key: LampVerseHighlightKey) throws -> LampVerseHighlight {
        try openUserDatabase().write { db in
            let key = try readerKey(db, key)
            let translationID = try Self.highlightSetTranslation(db, key.setID)
            try Self.touchHighlightSet(db, key.setID)
            let target = key.normalized(color: normalizedHighlightColor(key.color))
            return try Self.insertHighlight(db, target, translationID: translationID)
        }
    }

    /// Deletes every local copy of this ledger key. An absent key leaves no tombstone.
    @discardableResult
    public func deleteVerseHighlight(key: LampVerseHighlightKey) throws -> Bool {
        try openUserDatabase().write { db in
            try Self.deleteHighlight(db, readerKey(db, key))
        }
    }

    /// Requires the destination set even if the source has gone. Returns false for
    /// an absent source or an unchanged key. A merge keeps the destination row
    /// and records its presence just as a fresh save would.
    /// Like ``saveVerseHighlight(inExistingSet:)``, this strips one leading #
    /// from the destination colour and uppercases only six- or eight-digit hex colours.
    @discardableResult
    public func moveVerseHighlight(
        from source: LampVerseHighlightKey, to destination: LampVerseHighlightKey
    ) throws -> Bool {
        try openUserDatabase().write { db in
            // Imported colour names retain their case. Uppercasing one here
            // would miss the existing destination and create a second key.
            let source = try readerKey(db, source)
            let target = try readerKey(db, destination).normalized(color: normalizedHighlightColor(destination.color))
            let translationID = try Self.highlightSetTranslation(db, target.setID)
            guard source != target,
                  try Self.deleteHighlight(db, source) else { return false }
            try Self.touchHighlightSet(db, target.setID)
            if try target.exists(in: db) {
                try Self.recordHighlightPresence(db, target)
            } else {
                _ = try Self.insertHighlight(db, target, translationID: translationID)
            }
            return true
        }
    }

    /// Removes `old` and saves `new` in one transaction: every row and ledger
    /// entry, or none. Every set named must exist, or this throws and changes
    /// nothing.
    ///
    /// With `requiringOld`, returns false and changes nothing if any of `old`
    /// has gone. Without it, those are passed over and `new` is still saved.
    ///
    /// New colours are spelled as in ``saveVerseHighlight(inExistingSet:)``;
    /// old ones must be as stored. A key in both lists stays. A new mark that
    /// is there already keeps its row and has its presence recorded, as in a
    /// move, and any second copy of it goes without a deletion being recorded.
    @discardableResult
    public func replaceVerseHighlights(
        _ old: [LampVerseHighlightKey], with new: [LampVerseHighlightKey], requiringOld: Bool
    ) throws -> Bool {
        try openUserDatabase().write { db in
            let old = try old.map { try readerKey(db, $0) }
            let new = try new.map { try readerKey(db, $0).normalized(color: normalizedHighlightColor($0.color)) }
            var translations: [LampExactID: String] = [:]
            for key in old + new where translations[LampExactID(key.setID)] == nil {
                translations[LampExactID(key.setID)] = try Self.highlightSetTranslation(db, key.setID)
            }
            if requiringOld {
                for key in old where try !key.exists(in: db) { return false }
            }
            let kept = Set(new)
            for key in old where !kept.contains(key) { _ = try Self.deleteHighlight(db, key) }
            for key in new {
                try Self.touchHighlightSet(db, key.setID)
                if try key.exists(in: db) {
                    try db.execute(sql: """
                        DELETE FROM highlights WHERE \(LampVerseHighlightKey.match)
                        AND id > (SELECT MIN(id) FROM highlights WHERE \(LampVerseHighlightKey.match))
                        """, arguments: key.arguments + key.arguments)
                    try Self.recordHighlightPresence(db, key)
                } else {
                    _ = try Self.insertHighlight(
                        db, key, translationID: translations[LampExactID(key.setID)] ?? ""
                    )
                }
            }
            return true
        }
    }

    private static func highlightSetTranslation(_ db: Database, _ id: String) throws -> String {
        guard let translation = try String.fetchOne(
            db, sql: "SELECT translation_id FROM highlight_sets WHERE id = ?", arguments: [id]
        ) else { throw LampLibraryError.highlightSetNotFound(id) }
        return translation
    }

    private static func touchHighlightSet(_ db: Database, _ id: String) throws {
        try db.execute(
            sql: "UPDATE highlight_sets SET last_modified = ? WHERE id = ?",
            arguments: [Int(Date().timeIntervalSince1970), id]
        )
    }

    private static func deleteHighlight(_ db: Database, _ key: LampVerseHighlightKey) throws -> Bool {
        try db.execute(sql: "DELETE FROM highlights WHERE \(LampVerseHighlightKey.match)", arguments: key.arguments)
        guard db.changesCount > 0 else { return false }
        try recordDeletion(db, .highlight, key.ledgerKey)
        return true
    }

    private static func recordHighlightPresence(_ db: Database, _ key: LampVerseHighlightKey) throws {
        try recordPresence(db, .highlightSet, key.setID)
        try recordPresence(db, .highlight, key.ledgerKey)
    }

    private static func insertHighlight(
        _ db: Database, _ key: LampVerseHighlightKey, translationID: String
    ) throws -> LampVerseHighlight {
        try db.execute(sql: """
            INSERT INTO highlights (set_id, ref, sc, ec, style, color)
            VALUES (?, ?, ?, ?, ?, ?)
            """, arguments: key.arguments)
        let insertedID = db.lastInsertedRowID
        try recordHighlightPresence(db, key)
        return LampVerseHighlight(
            id: insertedID, setID: key.setID, translationID: translationID,
            reference: key.reference, startOffset: key.startOffset, endOffset: key.endOffset,
            style: key.style, color: key.color
        )
    }

    public func deleteVerseHighlight(id: Int64) throws {
        let queue = try openUserDatabase()
        try queue.write { db in
            try Self.recordHighlightDeletions(db, matching: "id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM highlights WHERE id = ?", arguments: [id])
        }
    }

    public func deleteVerseHighlights(setID: String, reference: Int) throws {
        let queue = try openUserDatabase()
        try queue.write { db in
            let setID = try readerSetID(db, setID)
            try Self.recordHighlightDeletions(
                db, matching: "set_id = ? AND ref = ?", arguments: [setID, reference]
            )
            try db.execute(
                sql: "DELETE FROM highlights WHERE set_id = ? AND ref = ?",
                arguments: [setID, reference]
            )
        }
    }

    public func deleteVerseHighlights(translationID: String, reference: Int) throws {
        let queue = try openUserDatabase()
        try queue.write { db in
            let ids = Self.translationIDs(translationID)
            try Self.recordHighlightDeletions(
                db,
                matching: "ref = ? AND set_id IN (SELECT id FROM highlight_sets WHERE translation_id IN (\(ids.placeholders)))",
                arguments: [reference] + ids.arguments
            )
            try db.execute(sql: """
                DELETE FROM highlights
                WHERE ref = ? AND set_id IN (
                    SELECT id FROM highlight_sets WHERE translation_id IN (\(ids.placeholders))
                )
                """, arguments: [reference] + ids.arguments)
        }
    }

    /// The reader's notes on a book, as a document.
    ///
    /// **Carries no media, and a portable backup is the loss worth knowing
    /// about.** A document shared with someone else should carry none: it
    /// holds no files, so references would describe attachments the reader
    /// cannot see. But `exportPortableBackup` writes these same documents
    /// and copies `Media/` beside them, so a backup keeps a note's files
    /// and nothing that says which note they belonged to — restore into a
    /// fresh library and the pictures are on disk, unreachable.
    ///
    /// Closing that is not a flag here. These documents are imported by
    /// being compiled into a module (`NotesModuleCompiler`), whose
    /// `note_entries` has no media column, so carrying it means changing
    /// the module format: a new column, declared in
    /// `LampModuleCompiledSchema`, with the phone's copy following. That
    /// belongs with module-notes media, which is the next piece of this
    /// work, rather than smuggled in behind a default argument.
    /// Found by a Codex review, 2026-11-11.
    public func personalNotesDocument(
        bookNumber: Int,
        moduleID requestedModuleID: String? = nil,
        name requestedName: String? = nil,
        author: String? = nil
    ) throws -> LampPortableStudyDocument {
        let queue = try openUserDatabase()
        let notes = try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, module_id, verse_id, title, content,
                       verse_refs_json, footnotes_json, last_modified
                FROM personal_notes
                WHERE module_id = 'personal-notes' AND book = ?
                ORDER BY chapter, verse, last_modified, id
                """, arguments: [bookNumber]).map(makeVerseNote)
        }
        guard !notes.isEmpty else {
            throw LampLibraryError.noPersonalNotes(book: bookNumber)
        }

        let abbreviation = LampBibleReferenceFormatter.bookAbbreviation(bookNumber)
        let moduleID = requestedModuleID
            ?? "personal-notes-\(safeExportIdentifier(abbreviation.lowercased()))"
        let name = requestedName ?? "My Notes — \(LampBibleReferenceFormatter.bookName(bookNumber))"
        let groupedNotes = Dictionary(grouping: notes, by: \.chapterNumber)
        let chapters: [[String: Any]] = groupedNotes.keys.sorted().map { chapterNumber in
            let chapterNotes = groupedNotes[chapterNumber] ?? []
            var chapter: [String: Any] = ["chapter": chapterNumber]
            if let introduction = chapterNotes.first(where: { $0.verseNumber == 0 }) {
                chapter["introduction"] = introduction.content
                // Versions that predate this name every introduction
                // "Introduction"; they pass over this key.
                if let title = introduction.title?.nilIfBlank, title != Self.defaultIntroductionTitle {
                    chapter["introductionTitle"] = title
                }
                if !introduction.footnotes.isEmpty {
                    chapter["footnotes"] = introduction.footnotes.map { footnote -> [String: String] in
                        var value = ["id": footnote.id, "content": footnote.content]
                        if let kind = footnote.kind { value["type"] = kind }
                        return value
                    }
                }
                let modified = Int(introduction.lastModified.timeIntervalSince1970)
                if modified > 0 { chapter["lastModified"] = modified }
            }
            chapter["verses"] = chapterNotes
                .filter { $0.verseNumber > 0 }
                .map { note -> [String: Any] in
                    var verse: [String: Any] = [
                        "sv": note.reference,
                        "commentary": note.content,
                    ]
                    if let endReference = note.verseReferences.max(),
                       endReference >= note.reference {
                        verse["ev"] = endReference
                    }
                    if let title = note.title, !title.isEmpty {
                        verse["title"] = title
                    }
                    if !note.footnotes.isEmpty {
                        verse["footnotes"] = note.footnotes.map { footnote -> [String: String] in
                            var value = ["id": footnote.id, "content": footnote.content]
                            if let kind = footnote.kind { value["type"] = kind }
                            return value
                        }
                    }
                    let modified = Int(note.lastModified.timeIntervalSince1970)
                    if modified > 0 { verse["lastModified"] = modified }
                    return verse
                }
            return chapter
        }
        var meta: [String: Any] = [
            "schemaVersion": "1.1",
            "id": moduleID,
            "type": "notes",
            "name": name,
        ]
        if let author, !author.isEmpty { meta["author"] = author }
        let root: [String: Any] = [
            "meta": meta,
            "book": abbreviation,
            "bookNumber": bookNumber,
            "chapters": chapters,
        ]
        return LampPortableStudyDocument(
            moduleID: moduleID,
            kind: .notes,
            name: name,
            jsonData: try prettyJSONData(root)
        )
    }

    public func personalHighlightsDocument(
        translationID requestedTranslationID: String,
        moduleID requestedModuleID: String? = nil,
        name requestedName: String? = nil,
        setID requestedSetID: String? = nil
    ) throws -> LampPortableStudyDocument {
        // The default set, and the file it is published as, are named by the
        // translation's first ID, as every device names them.
        let translationID = LampTranslationID.original(requestedTranslationID)
        let setID = requestedSetID ?? "personal-highlights:\(translationID)"
        let queue = try openUserDatabase()
        let export = try queue.read { db -> (name: String?, description: String?, created: Int?, modified: Int?, highlights: [LampVerseHighlight], themes: [LampHighlightTheme]) in
            let metadata = try Row.fetchOne(db, sql: """
                SELECT name, description, created, last_modified
                FROM highlight_sets WHERE id = ?
                """, arguments: [setID])
            let highlights = try Row.fetchAll(db, sql: """
                SELECT h.id, h.set_id, s.translation_id, h.ref,
                       h.sc, h.ec, h.style, h.color
                FROM highlights h
                JOIN highlight_sets s ON s.id = h.set_id
                WHERE h.set_id = ?
                ORDER BY h.ref, h.sc, h.ec, h.id
                """, arguments: [setID]).map(makeVerseHighlight)
            let themes = try Row.fetchAll(db, sql: """
                SELECT set_id, color, style, name, description
                FROM highlight_themes WHERE set_id = ?
                ORDER BY name, color, style
                """, arguments: [setID]).compactMap(makeHighlightTheme)
            let created: Int? = metadata?["created"]
            let modified: Int? = metadata?["last_modified"]
            let name: String? = metadata?["name"]
            let description: String? = metadata?["description"]
            return (name, description, created, modified, highlights, themes)
        }
        // Sync and backup name a set explicitly, even when only its metadata
        // and themes remain. A hand export asks for the translation's marks.
        guard export.name != nil, requestedSetID != nil || !export.highlights.isEmpty else {
            throw LampLibraryError.noPersonalHighlights(translationID: translationID)
        }

        let safeTranslationID = safeExportIdentifier(translationID)
        let moduleID = requestedModuleID ?? (requestedSetID == nil
            ? "personal-highlights-\(safeTranslationID)"
            : safeExportIdentifier(setID))
        let name = requestedName ?? export.name ?? "My Highlights — \(translationID)"
        // What goes in the document, and under what names, is
        // `LampPersonalHighlightsFile`'s: the phone builds the same
        // document from its own records, and the compiler turns either into
        // the same file. What this still decides is which set, and the
        // order its highlights and themes are read in.
        let root = try LampPersonalHighlightsFile.document(for: .init(
            id: setID,
            moduleID: moduleID,
            name: name,
            translationID: translationID,
            description: export.description,
            created: export.created,
            lastModified: export.modified,
            highlights: export.highlights,
            themes: export.themes
        ))
        return LampPortableStudyDocument(
            moduleID: moduleID,
            kind: .highlights,
            name: name,
            jsonData: try prettyJSONData(root)
        )
    }

    // MARK: Taking in a synced collection

    /// How many changes the reader's notes, highlights or writings have had, and in
    /// which user database: one put in place of another, by a restore, can
    /// count the same and hold other rows.
    public struct PersonalRevision: Equatable, Sendable {
        let database: Int
        let changes: Int64
        // A recreated module can reach the same count as its predecessor.
        var moduleRowID: Int64? = nil
        // Set only where a module's removal is weighed (`removalRevision`).
        var savedAt: Int64? = nil
    }

    /// The revision of the reader's notes, highlights or writings, counted by any
    /// process, `lamp-mcp` included. Moves on every change, so two reads
    /// that agree mean nothing of that kind changed between them.
    public func personalRevision(of kind: LampPersonalItemKind) throws -> PersonalRevision {
        // Counted first: opening the database is what notices it replaced.
        let changes = try personalTableRevision(kind)
        return PersonalRevision(database: personalDatabaseGeneration, changes: changes)
    }

    /// Takes in a synced notes file, with the notes' revision read before and
    /// after the import in the same turn of this actor, so no other change
    /// made in this process falls between them. A sync pass compares
    /// `before` with the revision it read when it gathered the notes, to
    /// learn whether the reader changed them since.
    ///
    /// Set firstConversion only when moving the client's own rows into
    /// the library after joining its ledger. Items it would delete are
    /// kept and recorded present past the deletion in the same write.
    public func importNotesForSync(
        from url: URL, firstConversion: Bool = false
    ) throws -> (before: PersonalRevision, after: PersonalRevision) {
        let span = try importNotesForSyncReporting(from: url, firstConversion: firstConversion)
        return (span.before, span.after)
    }

    func importNotesForSyncReporting(
        from url: URL, firstConversion: Bool = false, settling: Bool = false
    ) throws -> (before: PersonalRevision, after: PersonalRevision, offers: [String: String], leftOut: Bool) {
        let before = try personalRevision(of: .note)
        let report = try importStudyReporting(
            from: url, forSync: true, publishedModuleID: nil, firstConversion: firstConversion, settling: settling
        )
        return (before, try personalRevision(of: .note), report.noteOffers, report.leftOut)
    }

    /// As for notes, only the client's first conversion may override deletions.
    public func importWritingsForSync(
        from url: URL, firstConversion: Bool = false
    ) throws -> (before: PersonalRevision, after: PersonalRevision, skipped: [(id: String, title: String)]) {
        let span = try importWritingsForSyncReporting(from: url, firstConversion: firstConversion)
        return (span.before, span.after, span.skipped)
    }

    func importWritingsForSyncReporting(
        from url: URL, firstConversion: Bool = false, settling: Bool = false
    ) throws -> (
        before: PersonalRevision, after: PersonalRevision, skipped: [(id: String, title: String)],
        offers: [String: String], incomingIDs: Set<LampExactID>, leftOut: Bool
    ) {
        let before = try personalRevision(of: .devotional)
        let report = try importPersonalDevotional(
            from: url, forSync: true, firstConversion: firstConversion, settling: settling
        )
        return (before, try personalRevision(of: .devotional), report.result.skipped,
                report.offers, report.incomingIDs, report.leftOut)
    }

    /// A highlight set as a sync pass compares it before and after taking
    /// in its file: the set, its themes, and the document its module is
    /// compiled from, nil only if the document can't be read.
    public struct SyncedHighlightSet: Sendable {
        public let set: LampHighlightSet
        public let themes: [LampHighlightTheme]
        public let document: LampPortableStudyDocument?
    }

    /// Takes in one highlight set's synced file, with the set as it would
    /// be published read before and after the import in the same turn of
    /// this actor. Highlights keep no revision, so a sync pass compares
    /// `before` with what it published from. Nil where the set isn't here.
    /// The import's own failure throws. On the client's first conversion
    /// the set, its highlights and its themes all follow the notes rule.
    public func importHighlightSetForSync(
        from url: URL, setID: String, moduleID: String, firstConversion: Bool = false
    ) throws -> (before: SyncedHighlightSet?, after: SyncedHighlightSet?) {
        let span = try importHighlightSetForSyncReporting(
            from: url, setID: setID, moduleID: moduleID, firstConversion: firstConversion
        )
        return (span.before, span.after)
    }

    struct HighlightSetMerge {
        let before: SyncedHighlightSet?
        let after: SyncedHighlightSet?
        let offers: [String: String]
        var heldBeyondFile: Bool { !offers.isEmpty }
    }

    func importHighlightSetForSyncReporting(
        from url: URL, setID: String, moduleID: String, firstConversion: Bool = false
    ) throws -> HighlightSetMerge {
        let before = syncedHighlightSet(setID: setID, moduleID: moduleID)
        let report = try importStudyReporting(
            from: url, forSync: true, publishedModuleID: moduleID, firstConversion: firstConversion
        )
        return HighlightSetMerge(
            before: before, after: syncedHighlightSet(setID: setID, moduleID: moduleID),
            offers: report.setOffers[LampExactID(setID)] ?? [:]
        )
    }

    func foldHighlightSetForSyncReporting(from: String, into: String, moduleID: String) throws -> (
        fold: HighlightSetFold, source: SyncedHighlightSet?, survivor: SyncedHighlightSet?, after: SyncedHighlightSet?
    )? {
        let source = syncedHighlightSet(setID: from, moduleID: moduleID)
        let survivor = syncedHighlightSet(setID: into, moduleID: moduleID)
        guard let fold = try foldHighlightSet(from, into: into) else { return nil }
        return (fold, source, survivor, syncedHighlightSet(setID: into, moduleID: moduleID))
    }

    /// The set under its name as it stands, since a rename is a change and
    /// an import can bring one.
    private func syncedHighlightSet(setID: String, moduleID: String) -> SyncedHighlightSet? {
        // By its bytes: two IDs Swift finds equal can be two sets.
        guard let set = try? highlightSets().first(where: { $0.id.utf8.elementsEqual(setID.utf8) }) else { return nil }
        return SyncedHighlightSet(
            set: set,
            themes: (try? highlightThemes(setID: set.id)) ?? [],
            document: try? personalHighlightsDocument(
                translationID: set.translationID, moduleID: moduleID, name: set.name, setID: set.id
            )
        )
    }

    /// Imports notes or highlights from a file; `forSync` as for
    /// `importPersonalDevotional(from:forSync:)`. `expectedKind` is as for
    /// `installReporting(from:expectedKind:)`: a file read here as the other
    /// of the two is refused before anything is merged.
    public func importPersonalStudyData(
        from sourceURL: URL,
        forSync: Bool = false,
        expectedKind: LampModuleKind? = nil
    ) throws -> LampStudyImportResult {
        try importPersonalStudyData(
            from: sourceURL, forSync: forSync, publishedModuleID: nil, expectedKind: expectedKind
        )
    }

    func importPersonalStudyData(
        from sourceURL: URL, forSync: Bool, publishedModuleID: String?, firstConversion: Bool = false,
        expectedKind: LampModuleKind? = nil
    ) throws -> LampStudyImportResult {
        try importStudyReporting(
            from: sourceURL, forSync: forSync, publishedModuleID: publishedModuleID, firstConversion: firstConversion,
            expectedKind: expectedKind
        ).result
    }

    private struct StudyMerge {
        let result: LampStudyImportResult
        var noteOffers: [String: String] = [:]
        var leftOut = false
        var setOffers: [LampExactID: [String: String]] = [:]
    }

    private func importStudyReporting(
        from sourceURL: URL, forSync: Bool, publishedModuleID: String?, firstConversion: Bool,
        expectedKind: LampModuleKind? = nil, settling: Bool = false
    ) throws -> StudyMerge {
        let fileExtension = sourceURL.pathExtension.lowercased()
        guard fileExtension == "json" || fileExtension == "lamp" else {
            throw LampLibraryError.invalidStudyDataExtension
        }
        let scope = LampSecurityScope(sourceURL)
        defer { scope.end() }

        if fileExtension == "lamp" {
            return try importPersonalStudyArchive(
                at: sourceURL,
                fallbackModuleID: sourceURL.deletingPathExtension().lastPathComponent,
                publishedModuleID: publishedModuleID, forSync: forSync, firstConversion: firstConversion,
                expectedKind: expectedKind, settling: settling
            )
        }

        let jsonData = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
        let inspection = try ModuleJSONInspector()
            .inspect(jsonData, sourceFilename: sourceURL.lastPathComponent)
        guard inspection.canCompile,
              let kind = inspection.kind,
              kind == .notes || kind == .highlights else {
            throw LampLibraryError.unsupportedModuleSchema
        }
        let moduleID = inspection.metadata.id
            ?? sourceURL.deletingPathExtension().lastPathComponent
        let temporaryDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-study-import-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: temporaryDirectory) }
        let moduleURL = temporaryDirectory
            .appendingPathComponent(moduleID)
            .appendingPathExtension("lamp")
        _ = try LampModuleCompiler().compile(
            data: jsonData,
            sourceFilename: sourceURL.lastPathComponent,
            destinationURL: moduleURL
        )
        return try importPersonalStudyArchive(
            at: moduleURL,
            fallbackModuleID: moduleID,
            publishedModuleID: publishedModuleID, forSync: forSync, firstConversion: firstConversion,
            expectedKind: expectedKind, settling: settling
        )
    }

    @discardableResult
    public func exportPortableBackup(to destinationURL: URL) throws -> LampPortableBackupSummary {
        try prepareDirectories()
        try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        try LampPortableBackupFolder.checkDestination(destinationURL, fileManager: fileManager)
        let modulesDestination = destinationURL.appendingPathComponent(LampPortableBackupLayout.modulesDirectory, isDirectory: true)
        let notesDestination = destinationURL.appendingPathComponent(LampPortableBackupLayout.notesDirectory, isDirectory: true)
        let highlightsDestination = destinationURL.appendingPathComponent(LampPortableBackupLayout.highlightsDirectory, isDirectory: true)
        let devotionalsDestination = destinationURL.appendingPathComponent(LampPortableBackupLayout.devotionalsDirectory, isDirectory: true)
        for directory in [modulesDestination, notesDestination, highlightsDestination, devotionalsDestination] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let editable = try editableModules()
        let editableKeys = Set(editable.map { storageKey(for: $0.id) })
        var pictureFaults: [LampWritingPictureFault] = []
        var moduleCount = 0
        for sourceURL in try fileManager.contentsOfDirectory(
            at: modulesURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) where sourceURL.pathExtension.lowercased() == "lamp" {
            // A conversion interrupted after commit still has its installed copy.
            guard !editableKeys.contains(sourceURL.deletingPathExtension().lastPathComponent) else { continue }
            let destination = modulesDestination.appendingPathComponent(sourceURL.lastPathComponent)
            try fileManager.copyItem(at: sourceURL, to: destination)
            moduleCount += 1
        }

        let editableDestination = destinationURL.appendingPathComponent(
            LampPortableBackupLayout.editableModulesDirectory, isDirectory: true
        )
        if !editable.isEmpty {
            try fileManager.createDirectory(at: editableDestination, withIntermediateDirectories: true)
            for entry in editable {
                try Task.checkCancellation()
                let (module, items) = try editableContents(id: entry.id)
                let file = editableDestination.appendingPathComponent(storageKey(for: module.id) + ".lamp")
                let (bytes, faults) = try Self.exportedArchive(module, items: items, root: rootURL, forBackup: true)
                try bytes.write(to: file, options: .atomic)
                pictureFaults += faults
                moduleCount += 1
            }
        }

        let queue = try openUserDatabase()
        let noteBooks = try queue.read { db in
            try Int.fetchAll(db, sql: """
                SELECT DISTINCT book FROM personal_notes
                WHERE module_id = 'personal-notes' ORDER BY book
                """)
        }
        var noteDocumentCount = 0
        for book in noteBooks {
            let document = try personalNotesDocument(bookNumber: book)
            try document.jsonData.write(
                to: notesDestination.appendingPathComponent(document.suggestedJSONFilename),
                options: .atomic
            )
            noteDocumentCount += 1
        }

        let highlightSets = try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, translation_id FROM highlight_sets
                ORDER BY translation_id, name, id
                """).map { row -> (id: String, translationID: String) in
                    (row["id"], row["translation_id"])
                }
        }
        var highlightDocumentCount = 0
        for set in highlightSets {
            let document = try personalHighlightsDocument(
                translationID: set.translationID,
                setID: set.id
            )
            try document.jsonData.write(
                to: highlightsDestination.appendingPathComponent(document.suggestedJSONFilename),
                options: .atomic
            )
            highlightDocumentCount += 1
        }

        let personalDevotionals = try personalDevotionals()
        for devotional in personalDevotionals {
            if let fault = try LampPersonalWritingFile.exportedRow(
                for: devotional, moduleID: devotional.moduleID, mediaRootURL: rootURL
            ).fault { pictureFaults.append(fault) }
            let document = try personalDevotionalDocument(id: devotional.id, leavingOutUnreadableMedia: true)
            try document.jsonData.write(
                to: devotionalsDestination.appendingPathComponent(document.suggestedJSONFilename),
                options: .atomic
            )
        }

        let ledger = try personalDeletionLedger()
        if !ledger.isEmpty {
            let ledgerURL = destinationURL.appendingPathComponent(LampPortableBackupLayout.deletionLedgerPath)
            try fileManager.createDirectory(
                at: ledgerURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try ledger.encoded().write(to: ledgerURL, options: .atomic)
        }
        let mediaSource = rootURL.appendingPathComponent("Media", isDirectory: true)
        let mediaDestination = destinationURL.appendingPathComponent(LampPortableBackupLayout.mediaDirectory, isDirectory: true)
        if fileManager.fileExists(atPath: mediaSource.path) {
            try fileManager.createDirectory(at: mediaDestination, withIntermediateDirectories: true)
            let writingKeys = Set(try heldWritingIDs().map(LampBookMediaFiles.fileSystemKey))
            for source in try fileManager.contentsOfDirectory(at: mediaSource, includingPropertiesForKeys: nil) {
                let destination = mediaDestination.appendingPathComponent(source.lastPathComponent)
                let key = LampBookMediaFiles.fileSystemKey(source.lastPathComponent)
                let writing = key == LampBookMediaFiles.fileSystemKey(LampMediaScope.devotional.folder)
                guard writing || key == LampBookMediaFiles.fileSystemKey(LampMediaScope.note.folder),
                      try fileManager.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType != .typeSymbolicLink else {
                    try fileManager.copyItem(at: source, to: destination)
                    continue
                }
                guard LampSyncLocalWork.isReachedWithoutALink(
                    source, from: rootURL.standardizedFileURL, fileManager: fileManager
                ) else { throw CocoaError(.fileReadNoPermission) }
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
                for folder in try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                    where !writing || writingKeys.contains(LampBookMediaFiles.fileSystemKey(folder.lastPathComponent)) {
                    if try Self.isAttachmentStage(folder, using: fileManager) { continue }
                    try fileManager.copyItem(at: folder, to: destination.appendingPathComponent(folder.lastPathComponent))
                }
            }
        }

        let summary = LampPortableBackupSummary(
            moduleCount: moduleCount,
            noteDocumentCount: noteDocumentCount,
            highlightDocumentCount: highlightDocumentCount,
            devotionalDocumentCount: personalDevotionals.count,
            pictureFaults: pictureFaults
        )
        let manifest = LampPortableBackupManifest(
            generatedAt: Date(),
            summary: .init(
                moduleCount: summary.moduleCount,
                noteDocumentCount: summary.noteDocumentCount,
                highlightDocumentCount: summary.highlightDocumentCount,
                devotionalDocumentCount: summary.devotionalDocumentCount
            )
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(
            to: destinationURL.appendingPathComponent(LampPortableBackupLayout.manifestPath),
            options: .atomic
        )
        return summary
    }

    public struct PortableBackupImport: Equatable, Sendable {
        public enum SkippedInstall: Equatable, Sendable {
            /// The incoming ID is held by an editable module, possibly under another case.
            case heldByEditableModule(id: String)
        }

        public fileprivate(set) var skippedInstalls: [SkippedInstall] = []
        /// Incoming editable modules whose IDs were reserved during restore.
        public fileprivate(set) var skippedEditableModuleIDs: [String] = []
        public fileprivate(set) var studyEntries = 0
        public fileprivate(set) var devotionals = 0
        public fileprivate(set) var editableModules = 0
    }

    /// Merge a portable folder one file at a time. A missing editable module
    /// returns only if the merge saves an item. A retry keeps completed
    /// imports and pictures already held here.
    @discardableResult
    public func restorePortableBackup(from directory: URL) throws -> PortableBackupImport {
        try Self.$restoresABackup.withValue(true) { try mergePortableBackup(from: directory) }
    }

    /// A backup is this device's own, so what was deleted here since stays
    /// deleted, whichever servers are told.
    @TaskLocal private static var restoresABackup = false

    private func mergePortableBackup(from directory: URL) throws -> PortableBackupImport {
        let scope = LampSecurityScope(directory)
        defer { scope.end() }
        let backup = try LampPortableBackupFolder(directory: directory, fileManager: fileManager)
        if let ledger = backup.ledger {
            try mergePersonalDeletionLedger(LampPersonalDeletionLedger.decode(Data(contentsOf: ledger)))
        }
        var result = PortableBackupImport()
        for module in backup.installed {
            try Task.checkCancellation()
            do {
                _ = try installReporting(from: module, dating: .fetched)
            } catch LampLibraryError.reservedModuleIdentifier(let id) where LampPersonalModule(rawValue: id) == nil {
                // The install checks two reservations under the ID lock.
                // Personal collection IDs remain invalid in a backup.
                result.skippedInstalls.append(.heldByEditableModule(id: id))
            }
        }
        for study in backup.study {
            try Task.checkCancellation()
            result.studyEntries += try importPersonalStudyData(from: study, forSync: true).importedCount
        }
        for writing in backup.writings {
            try Task.checkCancellation()
            result.devotionals += try importPersonalDevotional(from: writing, forSync: true).count
        }
        for file in backup.editable {
            try Task.checkCancellation()
            do {
                _ = try takeInEditableModule(
                    from: file, forSync: true, creates: true, honoursReadOnly: true,
                    expectedID: nil, expectedKind: nil, restoring: true
                )
                result.editableModules += 1
            } catch RestoreSkip.noSurvivingItems {
                continue
            } catch LampLibraryError.reservedModuleIdentifier(let id) {
                result.skippedEditableModuleIDs.append(id)
            }
        }
        try applyPersonalDeletionLedger()
        try backup.restoreMedia(to: rootURL, fileManager: fileManager)
        return result
    }

    private var modulesURL: URL {
        rootURL.appendingPathComponent("Modules", isDirectory: true)
    }

    private func safeExportIdentifier(_ value: String) -> String {
        Self.safeExportIdentifier(value)
    }

    private static func safeExportIdentifier(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }
        let identifier = String(scalars)
        return identifier.isEmpty ? "study-data" : identifier
    }

    /// The default set a translation's highlights belong to, for a set ID as
    /// it may come back from an export.
    ///
    /// Only for a file that does not say which set it is: one written
    /// before `meta.setId` existed, where the set's name had to be guessed
    /// back out of a flattened module ID. Public so the phone can read
    /// those older files the same way rather than guessing differently,
    /// which is how the two apps came to name one set two things.
    ///
    /// The default set is named by the translation's first ID
    /// (`LampTranslationID.original`), whichever of its IDs the file gives.
    public static func canonicalHighlightSetID(_ setID: String, translationID: String) -> String {
        let flattened = Set(LampTranslationID.equivalents(of: translationID).map {
            "personal-highlights-\(safeExportIdentifier($0))"
        })
        return flattened.contains(setID) ? "personal-highlights:\(LampTranslationID.original(translationID))" : setID
    }

    private func prettyJSONData(_ object: Any) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw LampLibraryError.unsupportedModuleSchema
        }
        var data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        data.append(0x0A)
        return data
    }

    nonisolated static func readStudyDatabase<T>(
        at archiveURL: URL, fileManager: FileManager, read: (Database, URL) throws -> T
    ) throws -> T {
        let databaseURL = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-study-import-\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        defer {
            try? fileManager.removeItem(at: databaseURL)
            try? fileManager.removeItem(atPath: databaseURL.path + "-shm")
            try? fileManager.removeItem(atPath: databaseURL.path + "-wal")
        }
        try Self.unpack(archiveURL, to: databaseURL)

        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        return try queue.read { db in try read(db, databaseURL) }
    }

    private func readStudyArchive<T>(
        at archiveURL: URL, fallbackModuleID: String,
        read: (Database, URL, Set<String>, LampModuleKind?, String) throws -> T
    ) throws -> T {
        try Self.readStudyDatabase(at: archiveURL, fileManager: fileManager) { db, databaseURL in
            let quickCheck = try String.fetchAll(db, sql: "PRAGMA quick_check")
            guard quickCheck == ["ok"] else {
                throw LampLibraryError.integrityCheckFailed(quickCheck.joined(separator: "; "))
            }
            let tables = try tableNames(in: db)
            let formatRow = tables.contains("module_format")
                ? try Row.fetchOne(db, sql: "SELECT module_id, module_type FROM module_format LIMIT 1")
                : nil
            let formatModuleID: String? = formatRow?["module_id"]
            let formatType: String? = formatRow?["module_type"]
            let declaredKind = formatType.flatMap(LampModuleKind.init(rawValue:))
            let metadataModuleID = tables.contains("module_meta")
                ? try String.fetchOne(db, sql: "SELECT id FROM module_meta LIMIT 1")
                : nil
            let moduleID = formatModuleID ?? metadataModuleID ?? fallbackModuleID

            return try read(db, databaseURL, tables, declaredKind, moduleID)
        }
    }

    /// Refuses a file for a row its readers can't decode. GRDB stops the
    /// app on a NULL read as a plain value. Merging the other rows would
    /// publish the collection without this one.
    private nonisolated static func requireValues(_ row: Row, text: [String], numbers: [String] = []) throws {
        func value(_ column: String) -> DatabaseValue { (row[column] as DatabaseValue?) ?? .null }
        guard text.allSatisfy({ String.fromDatabaseValue(value($0)) != nil }),
              numbers.allSatisfy({ Int.fromDatabaseValue(value($0)) != nil })
        else { throw LampLibraryError.unsupportedModuleSchema }
    }

    private func archivedNotes(
        _ db: Database, databaseURL: URL, moduleID: String, accepting: (Row) throws -> Bool = { row in
            try requireValues(row, text: ["id", "module_id", "content"], numbers: ["verse_id"])
            return true
        }
    ) throws -> (notes: [LampVerseNote], carriesMedia: Bool) {
        try LampPortableModuleInspector.validateOwnership(
            databaseURL: databaseURL,
            expectedID: moduleID,
            kind: .notes,
            verifyIntegrity: false
        )
        let columns = try columnNames(in: db, table: "note_entries")
        let notes = try Row.fetchAll(db, sql: """
            SELECT \(Self.noteEntrySelection(columns: columns, moduleIDIfAbsent: moduleID))
            FROM note_entries
            ORDER BY verse_id, id
            """).compactMap { row in
                try accepting(row) ? makeVerseNote(row) : nil
            }
        let carriesMedia = columns.contains("media_json")
        return (notes, carriesMedia)
    }

    private func importPersonalStudyArchive(
        at archiveURL: URL,
        fallbackModuleID: String,
        publishedModuleID: String?,
        forSync: Bool, firstConversion: Bool,
        expectedKind: LampModuleKind?, settling: Bool
    ) throws -> StudyMerge {
        func check(_ kind: LampModuleKind) throws {
            guard let expectedKind, kind != expectedKind else { return }
            throw LampPortableModuleInspector.InspectionError.wrongKind(expected: expectedKind, actual: kind)
        }
        return try readStudyArchive(at: archiveURL, fallbackModuleID: fallbackModuleID) {
            db, databaseURL, tables, declaredKind, moduleID in
            if declaredKind == .notes || tables.contains("note_entries") {
                try check(.notes)
                let (notes, carriesMedia) = try archivedNotes(db, databaseURL: databaseURL, moduleID: moduleID)
                return try mergeImportedNotes(
                    notes, moduleID: moduleID, forSync: forSync,
                    firstConversion: firstConversion, carriesMedia: carriesMedia, settling: settling
                )
            }
            if declaredKind == .highlights
                || (tables.contains("highlights")
                    && (tables.contains("highlight_meta") || tables.contains("highlight_sets"))) {
                try check(.highlights)
                try LampPortableModuleInspector.validateOwnership(
                    databaseURL: databaseURL,
                    expectedID: moduleID,
                    kind: .highlights,
                    verifyIntegrity: false
                )
                // The merge groups by String and writes one translation per set.
                // Check even sets without marks before their spellings collapse.
                var owners: [String: (id: String, translation: String)] = [:]
                for table in ["highlight_sets", "highlight_meta"] where tables.contains(table) {
                    let rows = try Row.fetchCursor(db, sql: "SELECT id, translation_id FROM \(table)")
                    while let row = try rows.next() {
                        guard let id: String = row["id"],
                              let translation: String = row["translation_id"] else { continue }
                        guard let first = owners[id] else {
                            owners[id] = (id, translation)
                            continue
                        }
                        if !LampExactID.same(first.id, id),
                           !LampTranslationID.sameTranslation(first.translation, translation) {
                            throw LampLibraryError.invalidPersonalContent(
                                "Highlight set ‘\(id)’ names two different translations."
                            )
                        }
                    }
                }
                // No range holds a NULL, so the read below would leave the
                // mark out rather than refuse the file.
                guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM highlights WHERE ref IS NULL)") == false
                else { throw LampLibraryError.unsupportedModuleSchema }
                let highlights = try readModuleHighlights(
                    in: db,
                    // Sync needs even the keys the importer will refuse.
                    referenceRange: forSync ? Int.min...Int.max : 1_000_000...66_999_999
                )
                // Both formats name the sets independently of their marks.
                // A compact file carries one set, a library archive can carry many.
                let compact = tables.contains("highlight_meta")
                let rows = try Row.fetchCursor(db, sql: compact
                    ? "SELECT * FROM highlight_meta LIMIT 1"
                    : "SELECT id, name, description, translation_id, created, last_modified FROM highlight_sets")
                var setMetadata: [String: ImportedHighlightSetMetadata] = [:]
                while let row = try rows.next() {
                    guard let id: String = row["id"], let translation: String = row["translation_id"],
                          setMetadata[id] == nil else { continue }
                    setMetadata[id] = ImportedHighlightSetMetadata(
                        translationID: translation, name: row["name"] ?? "My Highlights",
                        description: row["description"], created: row["created"], lastModified: row["last_modified"]
                    )
                }
                func importedTheme(_ row: Row) throws -> LampHighlightTheme? {
                    try Self.requireValues(row, text: ["set_id", "color", "name"], numbers: ["style"])
                    return makeHighlightTheme(row)
                }
                let themes: [LampHighlightTheme]
                if tables.contains("highlight_themes") {
                    let themeColumns = try columnNames(in: db, table: "highlight_themes")
                    if themeColumns.contains("set_id") {
                        themes = try Row.fetchAll(db, sql: """
                            SELECT set_id, color, style, name, description
                            FROM highlight_themes ORDER BY set_id, name, color, style
                            """).compactMap(importedTheme)
                    } else {
                        // The set's own id, as the highlights take it — not
                        // the module's. They were the same string until a
                        // set could say who it was; once it could, every
                        // theme in a compact file was being given the
                        // module's name, matching no set, and was dropped
                        // without a word. Found by a Codex review.
                        let setID = compact ? setMetadata.keys.first : nil
                        themes = try Row.fetchAll(db, sql: """
                            SELECT ? AS set_id, color, style, name, description
                            FROM highlight_themes ORDER BY name, color, style
                            """, arguments: [setID ?? moduleID]).compactMap(importedTheme)
                    }
                } else {
                    themes = []
                }
                return try mergeImportedHighlights(
                    highlights, moduleID: moduleID, themes: themes, setMetadata: setMetadata,
                    publishedModuleID: publishedModuleID ?? moduleID,
                    forSync: forSync, firstConversion: firstConversion
                )
            }
            throw LampLibraryError.unsupportedModuleSchema
        }
    }

    private struct ImportedNote {
        let existingTimestamp: Int?
        let incoming: LampVerseNote
        let referencesJSON: String
        let footnotesJSON: String
        let sameContent: Bool
    }

    /// A choice must restore exactly what importing this note would write.
    private static func importedNote(
        _ db: Database, _ note: LampVerseNote, id: String, destination: String, carriesMedia: Bool
    ) throws -> ImportedNote? {
        let existing = try Row.fetchOne(db, sql: """
            SELECT * FROM personal_notes WHERE id = ?
            """, arguments: [id])
        if let existing, !LampExactID.same(existing["module_id"], destination) {
            // A legacy My Notes row can already hold this module's verse key.
            return nil
        }
        let existingTitle: String? = existing?["title"]
        // A chapter introduction from a version that couldn't carry its
        // title arrives with the default one; the title here stands.
        let incomingTitle = LampBibleReferenceFormatter.components(of: note.reference).verse == 0
            && note.title == Self.defaultIntroductionTitle
            && existingTitle?.nilIfBlank != nil
            ? existingTitle : note.title
        // What the incoming note's pictures are: a file that carries
        // media is taken at its word, one that predates the column
        // leaves this device's own alone — silence is not an empty
        // list. Worked out before the merge because the conflict
        // payload needs it as much as the write does: a note set
        // aside without it came back, when the reader chose it, as a
        // note whose pictures had been taken off.
        let incomingMedia: String? = carriesMedia
            ? note.mediaJSON
            : existing?["media_json"]
        let incoming = LampVerseNote(
            id: id, moduleID: destination, reference: note.reference, title: incomingTitle,
            content: note.content, verseReferences: note.verseReferences, footnotes: note.footnotes,
            mediaJSON: incomingMedia, lastModified: note.lastModified
        )
        return try compareNote(existing, incoming)
    }

    // An import has already supplied the effective title and media. A
    // stashed copy keeps those values even if the live note changes later.
    private static func compareNote(_ existing: Row?, _ incoming: LampVerseNote) throws -> ImportedNote {
        let referencesData = try JSONEncoder().encode(incoming.verseReferences)
        let referencesJSON = String(decoding: referencesData, as: UTF8.self)
        let footnotesJSON = try Self.footnotesJSON(incoming.footnotes)
        let sameContent = (existing?["title"] as String?) == incoming.title
            && (existing?["content"] as String?) == incoming.content
            && LampSyncJSONComparison.sameValue(existing?["verse_refs_json"], referencesJSON)
            && LampSyncJSONComparison.sameValue(existing?["footnotes_json"], footnotesJSON)
            && LampSyncJSONComparison.sameValue(existing?["media_json"], incoming.mediaJSON)
        return ImportedNote(
            existingTimestamp: existing?["last_modified"], incoming: incoming,
            referencesJSON: referencesJSON, footnotesJSON: footnotesJSON, sameContent: sameContent
        )
    }

    /// Takes in notes from a file.
    ///
    /// `carriesMedia` is whether the file had a media column at all, which
    /// is not the same as its being empty. A file written before notes had
    /// media says nothing about pictures, so this device keeps its own; a
    /// file that has the column is believed, including when it says the note
    /// has none, because that is how a picture removed on one device is
    /// removed on the other (ios-56's rule).
    private func mergeImportedNotes(
        _ notes: [LampVerseNote],
        moduleID: String,
        forSync: Bool, firstConversion: Bool,
        carriesMedia: Bool, settling: Bool
    ) throws -> StudyMerge {
        try openUserDatabase().write { db in
            let result = try mergeImportedNotes(
                notes, destination: LampPersonalModule.notes.id, forSync: forSync,
                firstConversion: firstConversion, carriesMedia: carriesMedia, in: db
            )
            if settling, result.leftOut { throw CopyLeftOut(skipped: result.heldItems.map { ($0.key, $0.title) }) }
            return StudyMerge(result: LampStudyImportResult(
                moduleID: moduleID, kind: .notes, importedCount: result.importedCount, skippedCount: result.skippedCount
            ), noteOffers: result.offers, leftOut: result.leftOut)
        }
    }

    static func importableReference(_ reference: Int) -> (book: Int, chapter: Int, verse: Int)? {
        let components = LampBibleReferenceFormatter.components(of: reference)
        return (1...66).contains(components.book) && components.chapter > 0 ? components : nil
    }

    /// Something in a copy can't be kept, and its version would be thrown away
    /// (`settling`). So its import is undone, whole. It may have put aside an
    /// earlier copy, which can be in no file by then, where this one still is.
    /// `skipped` are the items another module holds.
    struct CopyLeftOut: Error {
        let skipped: [(id: String, title: String)]
    }

    /// `leftOut` is whether something in the file is in no copy here now: a
    /// note that can't be kept, or one that another set aside made way for.
    /// A note that lost to a later save, or was deleted, was answered.
    private func mergeImportedNotes(
        _ notes: [LampVerseNote], destination: String, forSync: Bool, firstConversion: Bool,
        presentAt: Int64? = nil, carriesMedia: Bool, refusedVerses: Set<Int> = [], adopting: Bool = false,
        in db: Database
    ) throws -> (
        importedCount: Int, skippedCount: Int, heldItems: [HeldItem], offers: [String: String], leftOut: Bool
    ) {
        if forSync { try turnLedger(db) }
        // An installed copy being converted can have come from anywhere.
        let unmet = try forSync && !adopting ? LampSyncUnmetCollections(db, at: Self.syncingAt) : nil
        var answered = refusedVerses
        var heldItems: [HeldItem] = []
        let importTimestamp = Int(Date().timeIntervalSince1970)
        var importedCount = 0
        var skippedCount = 0
        var leftOut = !refusedVerses.isEmpty
        for note in notes {
            // A refused row still carries its verse. Several legacy IDs
            // can answer for one verse, so keep any earlier answer.
            let firstAnswer = forSync && answered.insert(note.reference).inserted
            guard let components = Self.importableReference(note.reference) else {
                skippedCount += 1
                leftOut = true
                continue
            }
            let id = Self.noteID(moduleID: destination, reference: note.reference)
            let incomingTimestamp = Int(note.lastModified.timeIntervalSince1970)
            let deleted = try forSync && Self.isDeleted(db, .note, id, itemModified: incomingTimestamp)
            if deleted && !firstConversion {
                // A later save here isn't in the file for that.
                if firstAnswer { answered.remove(note.reference) }
                skippedCount += 1
                continue
            }
            guard let pair = try Self.importedNote(
                db, note, id: id, destination: destination, carriesMedia: carriesMedia
            ) else {
                if let owner = try String.fetchOne(db, sql: "SELECT module_id FROM personal_notes WHERE id = ?",
                                                   arguments: [id]) {
                    let title = note.title?.nilIfBlank ?? Self.notePlace(note.reference)
                    heldItems.append(HeldItem(key: id, title: title, holder: (owner, id)))
                }
                leftOut = true
                skippedCount += 1
                continue
            }
            let incoming = pair.incoming
            if let existingTimestamp = pair.existingTimestamp {
                let decision = LampSyncMerge.decide(
                    localModified: existingTimestamp,
                    incomingModified: incomingTimestamp,
                    sameContent: pair.sameContent
                )
                let outcome = LampSyncMerge.importOutcome(decision, forSync: forSync)
                // Set aside rather than thrown, for the same reason a
                // writing is: one verse two devices disagree about is not
                // a reason to stop the rest of a library syncing. An
                // import someone asked for still stops and says so.
                if outcome == .stop {
                    throw LampLibraryError.importConflict("Your note on \(Self.notePlace(note.reference))")
                }
                if outcome != .takeIncoming {
                    if firstAnswer && !LampSyncMerge.fileAnswers(
                        outcome, localModified: existingTimestamp, incomingModified: incomingTimestamp,
                        sameContent: pair.sameContent
                    ) { answered.remove(note.reference) }
                    if outcome == .setAside, try Self.stashConflict(db, note: incoming) { leftOut = true }
                    if outcome == .keepLocal, pair.sameContent { try unmet?.takeIn(db, .note, id) }
                    if deleted { try Self.recordPresence(db, .note, id) }
                    skippedCount += 1
                    continue
                }
                if forSync {
                    try Self.dropStaleConflict(
                        db, kind: .note, itemKey: incoming.id, sameAsLive: pair.sameContent,
                        liveModified: existingTimestamp, incomingModified: incomingTimestamp
                    )
                }
            }
            let storedSecond = incomingTimestamp > 0 ? incomingTimestamp : importTimestamp
            // This is INSERT OR REPLACE, so a column left out of it is a
            // column emptied; `incoming.mediaJSON` above is what goes in.
            try db.execute(sql: """
                INSERT OR REPLACE INTO personal_notes (
                    id, module_id, verse_id, book, chapter, verse,
                    title, content, verse_refs_json, footnotes_json, media_json,
                    last_modified
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    id, destination,
                    note.reference,
                    components.book,
                    components.chapter,
                    components.verse,
                    incoming.title,
                    note.content,
                    pair.referencesJSON,
                    pair.footnotesJSON,
                    incoming.mediaJSON,
                    storedSecond,
                ])
            try unmet?.takeIn(db, .note, id)
            // At its own time, where that is ahead of the clock: a presence
            // behind the second it is stored as isn't read as its record.
            if !forSync || deleted || presentAt != nil {
                let own = LampPersonalSaveStamp.stamp(of: Date(timeIntervalSince1970: Double(storedSecond)))
                try Self.recordPresence(db, .note, id, at: max(presentAt ?? Self.nowMilliseconds(), own))
            }
            importedCount += 1
        }
        if importedCount > 0 { try LampLocalChanges.broughtIn(db) }
        var beyond = RowOffers()
        if forSync {
            // My Notes exports legacy IDs too. A module exports only its own verse keys.
            let includeLegacyIDs = LampExactID.same(destination, LampPersonalModule.notes.id)
            let rows = try Row.fetchCursor(db, sql: """
                SELECT n.id, n.verse_id, n.last_modified, l.present_since FROM personal_notes n
                LEFT JOIN personal_sync_ledger l ON l.kind = 'note' AND l.item_key = n.id
                WHERE module_id = ? AND (? OR \(Self.moduleNoteKeyMatches))
                ORDER BY n.verse_id, n.id
                """, arguments: [destination, includeLegacyIDs])
            while let row = try rows.next() {
                let verse: Int = row["verse_id"], saved: Int? = row["last_modified"]
                guard !answered.contains(verse) else { continue }
                // Under an old ID it outlives its verse's deletion, which every
                // device holds against it in a file. Offered, it would be
                // refused and offered again for ever.
                let key = Self.noteID(moduleID: destination, reference: verse)
                if !LampExactID.same(row["id"], key), try Self.isDeleted(db, .note, key, itemModified: saved) { continue }
                try beyond.add(.note, key: String(verse), second: row["last_modified"], presence: row["present_since"])
            }
        }
        return (importedCount, skippedCount, heldItems, beyond.offers, leftOut)
    }

    private func mergeImportedHighlights(
        _ highlights: [LampVerseHighlight],
        moduleID: String,
        themes: [LampHighlightTheme],
        setMetadata: [String: ImportedHighlightSetMetadata],
        publishedModuleID: String,
        forSync: Bool, firstConversion: Bool
    ) throws -> StudyMerge {
        // A translation's default set used to be exported under its module
        // name, which cannot hold the colon in that set's id. Read back, it
        // is the same set — so the name is guessed back.
        //
        // Only where the file did not say. A file that carries `meta.setId`
        // names the set itself, and a set whose id differs from the
        // module's was stated rather than flattened. Guessing at one of
        // those would take a set the reader deliberately named
        // `personal-highlights-<translation>` and merge it into the default
        // one.
        let defaultID = setMetadata[moduleID].map {
            Self.canonicalHighlightSetID(moduleID, translationID: $0.translationID)
        }
        func canonical(_ id: String) -> String {
            if let defaultID, LampExactID.same(id, moduleID) { return defaultID }
            return id
        }
        let sets = Dictionary(setMetadata.map { (canonical($0.key), $0.value) },
                              uniquingKeysWith: { first, _ in first })
        let marks = Dictionary(grouping: highlights) { canonical($0.setID) }
        let themesBySet = Dictionary(grouping: themes) { canonical($0.setID) }
        let queue = try openUserDatabase()
        let now = Int(Self.nowMilliseconds() / 1_000)
        var importedCount = 0
        var skippedCount = 0
        var beyond: [LampExactID: [String: String]] = [:]
        try queue.write { db in
            if forSync { try turnLedger(db) }
            let unmet = try forSync ? LampSyncUnmetCollections(db, at: Self.syncingAt) : nil
            for (setID, metadata) in sets {
                var answeredMarks = Set<String>()
                var answeredThemes = Set<String>()
                let setHighlights = marks[setID] ?? []
                let setDeleted = try forSync && Self.isDeleted(
                    db, .highlightSet, setID, itemModified: metadata.lastModified
                )
                if setDeleted && !firstConversion {
                    skippedCount += setHighlights.count
                    continue
                }
                let wasHeld = try Bool.fetchOne(
                    db, sql: "SELECT EXISTS(SELECT 1 FROM highlight_sets WHERE id = ?)", arguments: [setID]
                ) == true
                // An undated empty set gets a time once. Seeing the same
                // file again must not turn the import time into a rename.
                var modified = metadata.lastModified
                if modified == nil, setHighlights.isEmpty {
                    modified = try Int.fetchOne(db, sql: "SELECT last_modified FROM highlight_sets WHERE id = ?",
                                                arguments: [setID])
                }
                try db.execute(sql: """
                    INSERT INTO highlight_sets (
                        id, name, description, translation_id, created, last_modified, module_id
                    ) VALUES (?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        -- The newer side's name, not the incoming one.
                        -- Taking incoming always meant renaming a set here
                        -- and then syncing from a device that never touched
                        -- the name put the old name back — and this Mac then
                        -- published it, so the rename was gone on both
                        -- (ios-56's scenario, 2026-11-11). The phone already
                        -- gives names to whichever copy changed last.
                        name = CASE
                            WHEN excluded.last_modified > highlight_sets.last_modified
                            THEN excluded.name ELSE highlight_sets.name END,
                        description = CASE
                            WHEN excluded.last_modified > highlight_sets.last_modified
                            THEN excluded.description ELSE highlight_sets.description END,
                        module_id = COALESCE(highlight_sets.module_id, excluded.module_id),
                        translation_id = excluded.translation_id,
                        last_modified = MAX(highlight_sets.last_modified, excluded.last_modified)
                    WHERE excluded.last_modified > highlight_sets.last_modified
                       OR excluded.translation_id != highlight_sets.translation_id
                       OR (highlight_sets.module_id IS NULL AND excluded.module_id IS NOT NULL)
                    """, arguments: [
                        setID,
                        metadata.name,
                        metadata.description,
                        // Its first ID, as this device writes it: a copy
                        // naming the translation otherwise would set the two
                        // devices writing it back and forth.
                        LampTranslationID.original(metadata.translationID),
                        metadata.created ?? now,
                        modified ?? now,
                        forSync ? publishedModuleID : nil,
                    ])
                var broughtIn = db.changesCount > 0
                if !forSync || setDeleted { try Self.recordPresence(db, .highlightSet, setID) }
                // One here already stays this device's, whatever joins it.
                if !wasHeld { try unmet?.takeIn(db, .highlightSet, setID) }
                for highlight in setHighlights {
                    let color = normalizedHighlightColor(highlight.color)
                    let mark = LampVerseHighlightKey(
                        setID: setID, reference: highlight.reference, startOffset: highlight.startOffset,
                        endOffset: highlight.endOffset, style: highlight.style, color: color
                    )
                    let key = mark.ledgerKey
                    if forSync { answeredMarks.insert(key) }
                    let components = LampBibleReferenceFormatter.components(of: highlight.reference)
                    guard (1...66).contains(components.book),
                          components.chapter > 0,
                          components.verse >= 0,
                          highlight.startOffset >= 0,
                          highlight.endOffset > highlight.startOffset else {
                        skippedCount += 1
                        continue
                    }
                    let deleted = try forSync && Self.isDeleted(db, .highlight, key, itemModified: nil)
                    if deleted && !firstConversion {
                        skippedCount += 1
                        continue
                    }
                    try unmet?.takeIn(db, .highlight, key)
                    if try mark.exists(in: db) {
                        if deleted { try Self.recordPresence(db, .highlight, key) }
                        skippedCount += 1
                        continue
                    }
                    try db.execute(sql: """
                        INSERT INTO highlights (set_id, ref, sc, ec, style, color)
                        VALUES (?, ?, ?, ?, ?, ?)
                        """, arguments: [
                            setID,
                            highlight.reference,
                            highlight.startOffset,
                            highlight.endOffset,
                            highlight.style.rawValue,
                            color,
                        ])
                    if !forSync || deleted { try Self.recordPresence(db, .highlight, key) }
                    importedCount += 1
                    broughtIn = true
                }
                for theme in themesBySet[setID] ?? [] {
                    let themeKey = Self.highlightThemeKey(
                        setID: setID, color: theme.color, style: theme.style.rawValue
                    )
                    if forSync { answeredThemes.insert(themeKey) }
                    let deleted = try forSync && Self.isDeleted(db, .highlightTheme, themeKey, itemModified: nil)
                    if deleted && !firstConversion { continue }
                    if !forSync || deleted { try Self.recordPresence(db, .highlightTheme, themeKey) }
                    try unmet?.takeIn(db, .highlightTheme, themeKey)
                    try db.execute(sql: """
                        INSERT INTO highlight_themes (set_id, color, style, name, description)
                        VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(set_id, color, style) DO UPDATE SET
                            name = excluded.name,
                            description = excluded.description
                        WHERE excluded.name != highlight_themes.name
                           OR excluded.description IS NOT highlight_themes.description
                        """, arguments: [
                            setID,
                            theme.color,
                            theme.style.rawValue,
                            theme.name,
                            theme.description,
                        ])
                    if db.changesCount > 0 { broughtIn = true }
                }
                if broughtIn { try LampLocalChanges.broughtIn(db) }
                if forSync {
                    let held = try Int.fetchOne(db, sql: "SELECT last_modified FROM highlight_sets WHERE id = ?",
                                                arguments: [setID])
                    var extra = RowOffers()
                    if let held, held > (modified ?? now) {
                        try extra.add(.highlightSet, key: setID, second: Int64(held))
                    }
                    func presence(_ kind: LampPersonalItemKind, _ key: String) throws -> Int64? {
                        try Int64.fetchOne(db, sql: """
                            SELECT present_since FROM personal_sync_ledger WHERE kind = ? AND item_key = ?
                            """, arguments: [kind.rawValue, key])
                    }
                    let marks = try Row.fetchCursor(db, sql: """
                        SELECT * FROM highlights WHERE set_id = ? ORDER BY ref, sc, ec, style, color
                        """, arguments: [setID])
                    while let row = try marks.next() {
                        let key = Self.highlightKey(row)
                        guard !answeredMarks.contains(key) else { continue }
                        try extra.add(.highlight, key: key, presence: presence(.highlight, key))
                    }
                    let themes = try Row.fetchCursor(db, sql: """
                        SELECT * FROM highlight_themes WHERE set_id = ? ORDER BY color, style
                        """, arguments: [setID])
                    while let row = try themes.next() {
                        guard let theme = makeHighlightTheme(row) else { continue }
                        let key = Self.highlightThemeKey(setID: setID, color: theme.color, style: theme.style.rawValue)
                        guard !answeredThemes.contains(key) else { continue }
                        try extra.add(.highlightTheme, key: key, presence: presence(.highlightTheme, key),
                                      name: theme.name, description: theme.description)
                    }
                    beyond[LampExactID(setID)] = extra.offers
                }
            }
        }
        return StudyMerge(result: LampStudyImportResult(
            moduleID: moduleID, kind: .highlights, importedCount: importedCount, skippedCount: skippedCount
        ), setOffers: beyond)
    }

    private struct ImportedHighlightSetMetadata {
        let translationID: String
        let name: String
        let description: String?
        let created: Int?
        let lastModified: Int?
    }

    private func normalizedHighlightColor(_ color: String?) -> String? {
        guard var color else { return nil }
        if color.hasPrefix("#") { color.removeFirst() }
        let hexDigits = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        let isHex = [6, 8].contains(color.count)
            && color.unicodeScalars.allSatisfy(hexDigits.contains)
        return isHex ? color.uppercased() : color
    }

    private func searchSnippet(_ text: String, limit: Int = 280) -> String {
        LampModuleText.openingSnippet(text, limit: limit)
    }

    private func devotionalSort(_ lhs: LampDevotional, _ rhs: LampDevotional) -> Bool {
        LampDevotional.libraryOrder(lhs, rhs)
    }

    private nonisolated var databasesURL: URL {
        rootURL.appendingPathComponent("Databases", isDirectory: true)
    }

    private var installedModuleIndexURL: URL {
        rootURL.appendingPathComponent("Indexes", isDirectory: true)
            .appendingPathComponent("InstalledModules.json")
    }

    private var bundledDatabasesURL: URL {
        rootURL.appendingPathComponent("Bundled", isDirectory: true)
    }

    static func userDatabaseURL(inLibraryAt root: URL) -> URL {
        root.appendingPathComponent("UserData.sqlite")
    }

    private var userDatabaseURL: URL {
        Self.userDatabaseURL(inLibraryAt: rootURL)
    }

    private func prepareDirectories() throws {
        try fileManager.createDirectory(at: modulesURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: databasesURL, withIntermediateDirectories: true)
    }

    private func openDatabase(moduleID: String) throws -> DatabaseQueue {
        try openReadOnlyDatabase(at: databaseURL(moduleID: moduleID))
    }

    /// `openDatabase`, with the key a cache of what was read from it uses.
    private func openDatabaseKeyed(moduleID: String) throws -> (DatabaseQueue, CachedModuleKey) {
        let url = try databaseURL(moduleID: moduleID)
        return (try openReadOnlyDatabase(at: url), CachedModuleKey(moduleID: moduleID, path: url.path))
    }

    /// A failed lookup of a local database entry, with the original POSIX code.
    public struct InstalledDatabaseLookupError: Error, CustomStringConvertible {
        public let code: Int32

        public var description: String {
            "Couldn't check the installed database (errno \(code): \(String(cString: strerror(code))))"
        }
    }

    /// Whether the local database entry exists, even if unreadable or a dangling link.
    /// One lstat, independent of the actor. Only ENOENT proves absence at lookup
    /// time. Other failures throw InstalledDatabaseLookupError.
    public nonisolated func installedDatabaseExists(moduleID: String) throws -> Bool {
        let path = installedDatabasePath(forKey: storageKey(for: moduleID)).path
        var info = stat()
        if lstat(path, &info) == 0 { return true }
        let code = errno
        if code == ENOENT { return false }
        throw InstalledDatabaseLookupError(code: code)
    }

    /// The derived SQLite database for the one local module with this ID,
    /// whatever its kind. Open it read-only and never write to it.
    /// A nil result does not prove absence. `fileExists` also returns false
    /// when it cannot inspect the file. Use `installedDatabaseExists(moduleID:)`
    /// to distinguish these cases. Never checks the bundle or reads the `.lamp`.
    ///
    /// It checks only that the file exists, which is looser than the
    /// inventory (a hidden file, or one that doesn't hold that module, is
    /// still returned), so ask only for IDs the inventory lists. A reinstall
    /// may replace the file, or a removal delete it, after this returns:
    /// open it and handle failure. A replacement is a whole-file rename, so
    /// the path never names a half-written file.
    public nonisolated func installedDatabaseURL(moduleID: String) -> URL? {
        let url = installedDatabasePath(forKey: storageKey(for: moduleID))
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    private func databaseURL(moduleID: String) throws -> URL {
        if let url = installedDatabaseURL(moduleID: moduleID) {
            return url
        }
        if try bundledModules().contains(where: { $0.id == moduleID }),
           let bundledURL = try preparedBundledDatabaseURL() {
            return bundledURL
        }
        throw LampLibraryError.moduleNotFound(moduleID)
    }

    /// A read-only connection to `url`, reused across calls.
    ///
    /// Opening a connection is not free: it maps the file, reads the header and
    /// parses the schema. The library answers a great many small queries, so
    /// opening one per query meant that fixed cost dominated reads whose SQL takes
    /// well under a millisecond — measured at roughly 200 ms per lookup against a
    /// bundled database of a few hundred megabytes.
    ///
    /// `forgetOpenDatabases()` drops the cache whenever a database file is
    /// rewritten or removed, so nothing can read through a stale handle.
    private func openReadOnlyDatabase(at url: URL) throws -> DatabaseQueue {
        let revision = try LampDatabaseFileRevision(url: url)
        // Its word lists, made by this process or another since it was
        // opened, or made again, are attached by opening it afresh.
        let words = derivedWordListsURL(for: url)
        let wordsIdentity = (try? LampDatabaseFileRevision.identity(of: words)).map(LampDatabaseFileIdentity.init)
        if let existing = openDatabases[url.path], existing.revision == revision, existing.words == wordsIdentity {
            touchOpenDatabase(url.path)
            return existing.queue
        }
        if let existing = openDatabases[url.path], existing.revision != revision {
            // Another process may have reinstalled the module. A live reader
            // must not keep using the old inode or its derived verse numbering.
            versifications.removeAll()
            titleVerseSets.removeAll()
            strongsFingerprints.removeAll()
        }
        var configuration = Configuration()
        configuration.readonly = true
        // The words of its indexes, where this library has listed them in a
        // file of its own. One it can't read is passed over, and a search
        // for part of a word reads the text, as it would without it.
        if wordsIdentity != nil {
            configuration.prepareDatabase { db in
                try? db.execute(sql: "ATTACH DATABASE ? AS \(LampSearchWords.derivedSchema)", arguments: [words.path])
            }
        }
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        openDatabases[url.path] = (revision, wordsIdentity, queue)
        touchOpenDatabase(url.path)
        // Dropping the reference is all this does to the connection: a
        // reader already inside `queue.read` holds its own, and the file
        // closes when the last holder lets go.
        //
        // What goes with it is everything derived from that file. The first
        // version kept the versifications and the Strong's fingerprints, on
        // the reasoning that evicting for space is not the same event as the
        // file changing — and that was wrong, as a Codex review showed: the
        // *invalidation* of those caches happens here, when a path is found
        // with a revision that has moved. Evict the connection and that
        // comparison has nothing to compare, so a translation replaced by
        // another process after an eviction would be reopened fresh with its
        // old versification still in hand.
        while openDatabaseOrder.count > openDatabaseLimit, let oldest = openDatabaseOrder.first {
            openDatabaseOrder.removeFirst()
            openDatabases[oldest] = nil
            versifications.removeAll()
            titleVerseSets.removeAll()
            strongsFingerprints.removeAll()
        }
        return queue
    }

    private func touchOpenDatabase(_ path: String) {
        if let index = openDatabaseOrder.firstIndex(of: path) {
            openDatabaseOrder.remove(at: index)
        }
        openDatabaseOrder.append(path)
    }

    /// Where this library lists the words of `database`'s indexes, for a
    /// module database it mustn't write: an installed module's file syncs
    /// between devices, and the bundle is replaced with each install.
    private func derivedWordListsURL(for database: URL) -> URL {
        rootURL.appendingPathComponent("Indexes", isDirectory: true)
            .appendingPathComponent("Words", isDirectory: true)
            .appendingPathComponent(database.lastPathComponent)
    }

    /// Lists, in the background, the words of each index of `databases`
    /// that has no list as it now is, for a search for part of a word to
    /// ask its index rather than read every text: a module compiled before
    /// lists were, or the bundle. Asked after such a search read one, so the
    /// next finds it listed; looked at again only once its file changes.
    private func listWordsInBackground<Databases: Sequence<URL>>(of databases: Databases) {
        // My writing's and My Notes' indexes list their own.
        for database in databases where wordListTasks[database.path] == nil && personalIndexQueues[database.path] == nil {
            guard let revision = try? LampDatabaseFileRevision(url: database),
                  wordListsChecked[database.path] != revision else { continue }
            let derived = derivedWordListsURL(for: database)
            wordListTasks[database.path] = Task.detached(priority: .utility) { [weak self] in
                _ = try? Self.listWords(of: database, into: derived)
                await self?.finishListingWords(of: database, revision: revision)
            }
        }
    }

    private func finishListingWords(of database: URL, revision: LampDatabaseFileRevision) {
        wordListTasks[database.path] = nil
        wordListsChecked[database.path] = revision
    }

    /// Waits for the words being listed. For tests.
    func wordListsListed() async {
        while let task = wordListTasks.values.first { await task.value }
    }

    /// Whether this library's connection to a module's database has its
    /// word lists attached. For tests.
    func hasWordListsAttached(moduleID: String) -> Bool {
        guard let url = try? databaseURL(moduleID: moduleID) else { return false }
        return openDatabases[url.path]?.words != nil
    }

    /// Lists the words of each of `database`'s indexes without a list as it
    /// now is, in it or in `derived`, into a new file put in `derived`'s
    /// place, so that a search reading the old one reads it to the end, and
    /// `database` itself is only read; whether one was put there.
    nonisolated private static func listWords(of database: URL, into derived: URL) throws -> Bool {
        // A connection that writes only its temporary tables and the file
        // of lists attached to it.
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        let queue = try DatabaseQueue(path: database.path, configuration: configuration)
        defer { try? queue.close() }
        let fileManager = FileManager.default
        let schema = LampSearchWords.derivedSchema
        // Nothing to do where every index is listed, in it or by this
        // library; otherwise each not listed in it is listed afresh, so that
        // the new file holds them all, as the one it replaces did.
        let unlisted = try queue.writeWithoutTransaction { db -> [String]? in
            let attached = fileManager.fileExists(atPath: derived.path)
                && (try? db.execute(sql: "ATTACH DATABASE ? AS \(schema)", arguments: [derived.path])) != nil
            defer { if attached { try? db.execute(sql: "DETACH DATABASE \(schema)") } }
            let indexes = try LampSearchWords.indexes(in: db)
            guard try indexes.contains(where: { try !LampSearchWords.isCurrent(index: $0, in: db) }) else { return nil }
            return try indexes.filter { try !LampSearchWords.isCurrent(index: $0, in: db, ownListsOnly: true) }
        }
        guard let unlisted, !unlisted.isEmpty else { return false }
        let folder = derived.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        // What a listing stopped part way left, as by the app quitting: one
        // of another process still going is younger than this.
        let prefix = ".\(derived.lastPathComponent)-"
        for leftover in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where leftover.lastPathComponent.hasPrefix(prefix) {
            let modified = (try? leftover.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < Date(timeIntervalSinceNow: -600) { try? fileManager.removeItem(at: leftover) }
        }
        let building = folder.appendingPathComponent(prefix + UUID().uuidString)
        defer { try? fileManager.removeItem(at: building) }
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS \(schema)", arguments: [building.path])
            defer { try? db.execute(sql: "DETACH DATABASE \(schema)") }
            for index in unlisted {
                guard let vocabulary = try LampSearchWords.vocabulary(of: index, in: db) else { continue }
                // Into the list's file alone, every write naming it: the
                // module's is never written, or its revision would move.
                try db.inTransaction {
                    try LampSearchWords.write(vocabulary, in: db, into: schema)
                    return .commit
                }
            }
        }
        guard rename(building.path, derived.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: derived.path])
        }
        return true
    }

    /// Drops every cached connection. Called after any write that could replace a
    /// database file underneath one.
    private func forgetOpenDatabases() {
        openDatabases.removeAll()
        openDatabaseOrder.removeAll()
        versifications.removeAll()
        titleVerseSets.removeAll()
        strongsFingerprints.removeAll()
        installedMetadata.removeAll()
        installedTranslationIDs = nil
    }

    private func preparedBundledDatabaseURL() throws -> URL? {
        if let cachedBundledDatabaseURL,
           fileManager.fileExists(atPath: cachedBundledDatabaseURL.path) {
            return cachedBundledDatabaseURL
        }
        guard let archiveURL = bundledModulesArchiveURL,
              fileManager.fileExists(atPath: archiveURL.path) else {
            return nil
        }

        try fileManager.createDirectory(at: bundledDatabasesURL, withIntermediateDirectories: true)
        let databaseURL = bundledDatabasesURL.appendingPathComponent("bundled_modules.sqlite")
        let markerURL = bundledDatabasesURL.appendingPathComponent("bundled_modules.version")
        let archiveSize = try archiveURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let currentVersion = "\(archiveSize)"
        func isCurrent() -> Bool {
            fileManager.fileExists(atPath: databaseURL.path)
                && (try? String(contentsOf: markerURL, encoding: .utf8)) == currentVersion
        }
        if isCurrent() {
            cachedBundledDatabaseURL = databaseURL
            return databaseURL
        }

        // The app and each lamp-mcp open the same library, and after an install
        // that changes the bundle each found it out of date at once: they wrote
        // over one another's file, checked it as another replaced it, and deleted
        // what another had just put in place. One extracts while the rest wait,
        // and those find its marker when their turn comes.
        let lock = try LampFileLock(url: bundledDatabasesURL.appendingPathComponent(".prepare.lock"))
        defer { lock.unlock() }
        if isCurrent() {
            cachedBundledDatabaseURL = databaseURL
            return databaseURL
        }
        // What a holder before this one left when it died mid-extraction. Only
        // the lock's holder writes these, so none is still being written.
        for leftover in (try? fileManager.contentsOfDirectory(atPath: bundledDatabasesURL.path)) ?? []
            where leftover.hasPrefix(".bundled_modules-") {
            try? fileManager.removeItem(at: bundledDatabasesURL.appendingPathComponent(leftover))
        }

        let scope = LampSecurityScope(archiveURL)
        defer { scope.end() }
        // Extracted and checked under a name of its own, and only then put in
        // place, so no reader meets a file half written or not yet checked, and
        // a bad extraction never takes the place of a good one. Verified here,
        // once, rather than on every read of the bundled modules. Unpacked a
        // chunk at a time, and an archive that is not packed is copied: the
        // bundle is far larger than a phone lets an app hold.
        let extractedURL = bundledDatabasesURL
            .appendingPathComponent(".bundled_modules-\(UUID().uuidString).sqlite")
        defer { try? fileManager.removeItem(at: extractedURL) }
        if archiveURL.pathExtension.lowercased() == "zlib" {
            try Self.unpack(archiveURL, to: extractedURL)
        } else {
            try fileManager.copyItem(at: archiveURL.resolvingSymlinksInPath(), to: extractedURL)
        }
        var checking = Configuration()
        checking.readonly = true
        let integrityResults = try DatabaseQueue(path: extractedURL.path, configuration: checking).read { db in
            try String.fetchAll(db, sql: "PRAGMA quick_check")
        }
        guard integrityResults == ["ok"] else {
            throw LampLibraryError.integrityCheckFailed(integrityResults.joined(separator: "; "))
        }

        // The marker goes before the file is replaced, and the new one only
        // after, so a crash between leaves an extraction to redo rather than
        // one to trust. rename(2) replaces the file in one step: a connection
        // still on the previous copy reads that copy to the end, and is
        // dropped here so that the next read opens the new one.
        try? fileManager.removeItem(at: markerURL)
        let renameError = extractedURL.withUnsafeFileSystemRepresentation { from in
            databaseURL.withUnsafeFileSystemRepresentation { to -> Int32 in
                guard let from, let to else { return EINVAL }
                return rename(from, to) == 0 ? 0 : errno
            }
        }
        guard renameError == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(renameError), userInfo: [NSFilePathErrorKey: databaseURL.path])
        }
        forgetOpenDatabases()

        try currentVersion.write(to: markerURL, atomically: true, encoding: .utf8)
        cachedBundledDatabaseURL = databaseURL
        cachedBundledModules = nil
        return databaseURL
    }

    private func bundledModules() throws -> [LampInstalledModule] {
        guard let databaseURL = try preparedBundledDatabaseURL() else { return [] }
        let revision = try LampDatabaseFileRevision(url: databaseURL)
        if let cachedBundledModules, cachedBundledModulesRevision == revision { return cachedBundledModules }
        let queue = try openReadOnlyDatabase(at: databaseURL)
        let modules = try queue.read { db -> [LampInstalledModule] in
            let tables = try tableNames(in: db)
            var modules: [LampInstalledModule] = []
            if tables.contains("translations") {
                let features = try LampModuleText.columnNames(in: db, table: "translations")
                    .contains("features_json") ? ", features_json" : ""
                let books = try LampTranslationCoverage.chapterCountsByTranslation(in: db, tables: tables)
                modules += try Row.fetchAll(db, sql: """
                    SELECT id, name, abbreviation, language\(features) FROM translations
                    ORDER BY name
                    """).map { row in
                        let id: String = row["id"]
                        return LampInstalledModule(
                            id: id, kind: .translation, name: row["name"],
                            abbreviation: row["abbreviation"], language: row["language"],
                            isBundled: true,
                            tagsStrongs: LampInstalledModule.declaresStrongs(
                                row.hasColumn("features_json") ? row["features_json"] : nil
                            ),
                            coveredBooks: books[id] ?? [:]
                        )
                    }
            }
            if tables.contains("lexicons") {
                modules += try Row.fetchAll(db, sql: """
                    SELECT id, name, language FROM lexicons ORDER BY name
                    """).map { row in
                        LampInstalledModule(
                            id: row["id"], kind: .dictionary, name: row["name"],
                            language: row["language"], isBundled: true
                        )
                    }
            }
            if tables.contains("modules") {
                modules += try Row.fetchAll(db, sql: """
                    SELECT id, type, name, series_abbrev FROM modules
                    WHERE type IN ('commentary', 'devotional', 'notes', 'highlights')
                    ORDER BY type, name
                    """).compactMap { row in
                        let type: String = row["type"]
                        guard let kind = LampModuleKind(schemaValue: type) else { return nil }
                        let id: String = row["id"]
                        return LampInstalledModule(
                            id: id, kind: kind, name: row["name"],
                            abbreviation: row["series_abbrev"], isBundled: true,
                            commentary: kind == .commentary
                                ? try LampCommentaryMetadata.read(in: db, moduleID: id) : .init()
                        )
                    }
            }
            if tables.contains("book_modules") {
                modules += try Row.fetchAll(db, sql: """
                    SELECT id, title, language FROM book_modules ORDER BY title
                    """).map { row in
                        LampInstalledModule(
                            id: row["id"], kind: .book, name: row["title"],
                            language: row["language"], isBundled: true
                        )
                    }
            }
            if tables.contains("plans") {
                modules += try Row.fetchAll(db, sql: "SELECT id, name FROM plans ORDER BY name").map { row in
                    LampInstalledModule(id: row["id"], kind: .plan, name: row["name"], isBundled: true)
                }
            }
            if tables.contains("quiz_modules") {
                modules += try Row.fetchAll(db, sql: "SELECT id, name FROM quiz_modules ORDER BY name").map { row in
                    LampInstalledModule(id: row["id"], kind: .quiz, name: row["name"], isBundled: true)
                }
            }
            return modules
        }
        cachedBundledModules = modules
        cachedBundledModulesRevision = revision
        return modules
    }

    // MARK: - Deletion ledger

    /// Every recorded save and deletion of personal content on this device,
    /// merged with those synced from others.
    ///
    /// During a pass, only the deletions that are its server's: one made
    /// since the pass began is judged before it is read
    /// (`LampSyncLedgerTurn`).
    public func personalDeletionLedger() throws -> LampPersonalDeletionLedger {
        let queue = try openUserDatabase()
        guard let place = Self.syncingAt, try queue.read({ try LampSyncLedgerTurn.isNeeded($0, at: place) })
        else { return try queue.read(Self.personalDeletionLedger) }
        return try queue.write { db in
            try turnLedger(db)
            return try Self.personalDeletionLedger(db)
        }
    }

    /// The server the pass running this task is at, or nil outside one.
    /// Whatever reads the deletion ledger there turns it to that server
    /// first, in the same transaction.
    @TaskLocal static var syncingAt: LampSyncServersMet.Place?

    /// Call before a pass's import asks the ledger what was deleted. A
    /// deletion made since the pass began can be of another server's item.
    private func turnLedger(_ db: Database) throws {
        if let place = Self.syncingAt { try turnLedger(db, to: place) }
    }

    private nonisolated func turnLedger(_ db: Database, to place: LampSyncServersMet.Place) throws {
        guard try LampSyncLedgerTurn.isNeeded(db, at: place) else { return }
        let renamed = try highlightSetRenamings(in: db)
        try LampSyncLedgerTurn.turn(
            db, to: place, now: Self.nowMilliseconds(),
            renaming: { Self.renamingSet(in: $1, kind: $0, by: renamed) }
        ) { kind in
            let keys: [String] = switch kind {
            case .note: try String.fetchAll(db, sql: "SELECT id FROM personal_notes")
            case .devotional: try String.fetchAll(db, sql: "SELECT id FROM personal_devotionals")
            case .highlightSet: try String.fetchAll(db, sql: "SELECT id FROM highlight_sets")
            case .highlight:
                try Row.fetchAll(db, sql: "SELECT set_id, ref, sc, ec, style, color FROM highlights").map(Self.highlightKey)
            case .highlightTheme:
                try Row.fetchAll(db, sql: "SELECT set_id, color, style FROM highlight_themes").map {
                    Self.highlightThemeKey(setID: $0["set_id"], color: $0["color"], style: $0["style"])
                }
            }
            return Set(keys.map { LampExactID($0) })
        }
    }

    /// This device's own deletions that are set aside.
    func deletionsSetAside() throws -> LampPersonalDeletionLedger {
        try openUserDatabase().read { try LampSyncDeletionMarks.ownAside($0) }
    }

    /// Takes in the ledger of the server the pass is at, turned to it first
    /// (`LampSyncLedgerTurn.take`).
    func takeDeletionLedger(_ incoming: LampPersonalDeletionLedger) throws {
        guard let place = Self.syncingAt else {
            return try mergePersonalDeletionLedger(incoming) { db in
                try self.noteWordsNeverSent(db, before: incoming)
                return nil
            }
        }
        try openUserDatabase().write { db in
            // The turn can date an item present past a deletion that comes
            // back, which is no save of its words.
            try noteWordsNeverSent(db, before: incoming)
            try turnLedger(db)
            let renamed = try highlightSetRenamings(in: db)
            try LampSyncLedgerTurn.take(incoming, from: place, db) { Self.renamingSet(in: $1, kind: $0, by: renamed) }
            try Self.moveRenamedSetKeys(db, by: renamed)
        }
    }

    private static func personalDeletionLedger(_ db: Database) throws -> LampPersonalDeletionLedger {
        var ledger = LampPersonalDeletionLedger()
        for row in try Row.fetchAll(db, sql: """
            SELECT kind, item_key, present_since, deleted_at FROM personal_sync_ledger
            """) {
            guard let kind = LampPersonalItemKind(rawValue: row["kind"]) else { continue }
            ledger.set(
                LampPersonalDeletionLedger.Entry(
                    presentSince: row["present_since"],
                    deletedAt: row["deleted_at"]
                ),
                kind: kind,
                key: row["item_key"]
            )
        }
        return ledger
    }

    /// Takes in another device's record; for each item, the later save and the
    /// later deletion are kept. Its deletions count as this device's own. A
    /// pass takes its server's by `takeDeletionLedger`.
    public func mergePersonalDeletionLedger(_ incoming: LampPersonalDeletionLedger) throws {
        try mergePersonalDeletionLedger(incoming) { _ in nil }
    }

    /// Takes in the ledger a client kept in a store of its own before this
    /// library had it, and with it the server that store last completed a
    /// sync with, as a pass there will name it, or nil where it never did.
    ///
    /// That server counts as met, and the ledger's deletions are its. With
    /// nil, they belong to no server. Call it before the first pass, and
    /// again on each attempt: the last word given stands
    /// (`LampSyncServersMet`).
    public func mergePersonalDeletionLedger(
        _ incoming: LampPersonalDeletionLedger, lastSyncedAt source: String?, account: String? = nil
    ) throws {
        try mergePersonalDeletionLedger(incoming) { db in
            try LampSyncServersMet.name(db, source: source, account: account)
        }
    }

    /// `lastMet` gives the number the incoming deletions were last met at,
    /// where a client speaks for its own store.
    private func mergePersonalDeletionLedger(
        _ incoming: LampPersonalDeletionLedger, lastMet: (Database) throws -> Int64?
    ) throws {
        let queue = try openUserDatabase()
        let renamed = try queue.read(highlightSetRenamings)
        try queue.write { db in
            let lastMet = try lastMet(db)
            for (kind, entries) in incoming.entries {
                for (key, entry) in entries {
                    let key = Self.renamingSet(in: key, kind: kind, by: renamed)
                    try Self.joinLedgerEntry(db, kind, key, entry)
                }
            }
            // And the ones already here under the old spelling. Rewriting
            // only what arrives would leave those rows matching nothing and
            // **republished every pass**, since this device publishes its
            // whole ledger — so the old names would never die, on any
            // device. Moved once, they go. ios-56 did the same on the
            // phone, for the same reason.
            try Self.moveRenamedSetKeys(db, by: renamed)
            guard let lastMet else { return }
            for (kind, entries) in incoming.entries {
                for (key, entry) in entries {
                    guard let deletedAt = entry.deletedAt else { continue }
                    let key = Self.renamingSet(in: key, kind: kind, by: renamed)
                    try LampSyncDeletionMarks.set(db, kind, key, deletedAt: deletedAt, lastMet: lastMet)
                }
            }
        }
    }

    /// Records as waiting the words here that can't go out, where the save the
    /// ledger names isn't the one `incoming` does. Whoever saved or deleted the
    /// writing there hadn't seen them. Once the two are joined that can't be
    /// told, and a pass that then stops never makes the export that records
    /// them.
    private func noteWordsNeverSent(_ db: Database, before incoming: LampPersonalDeletionLedger) throws {
        let theirs = incoming.entries(of: .devotional)
        for row in try Row.fetchAll(db, sql: """
            SELECT d.id, d.module_id, l.present_since FROM personal_devotionals d
            LEFT JOIN personal_sync_ledger l ON l.kind = ? AND l.item_key = d.id
            WHERE d.id NOT IN (SELECT id FROM waiting_writings)
            """, arguments: [LampPersonalItemKind.devotional.rawValue]) {
            let id: String = row["id"]
            guard (row["present_since"] as Int64?) != theirs[id]?.presentSince,
                  let writing = try storedWriting(db, moduleID: row["module_id"], id: id),
                  !goesOut(writing) else { continue }
            try LampWaitingWritings.add(db, [LampExactID(id)])
        }
    }

    /// Whether the next file for sync can hold this writing as it is here.
    private func goesOut(_ writing: LampDevotional) -> Bool {
        if (try? LampPersonalWritingFile.row(for: writing, normalizingMediaIn: rootURL)) != nil { return true }
        return LampSyncLibrarySide.publishesWritingsAsWritten && (try? LampPersonalWritingFile.rowAsWritten(for: writing)) != nil
    }

    /// Writes nothing where the entry adds nothing, so that being told the
    /// same again is no change (`LampLocalChanges`).
    private static func joinLedgerEntry(
        _ db: Database, _ kind: LampPersonalItemKind, _ key: String, _ entry: LampPersonalDeletionLedger.Entry
    ) throws {
        try db.execute(sql: """
            INSERT INTO personal_sync_ledger (kind, item_key, present_since, deleted_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(kind, item_key) DO UPDATE SET
                present_since = CASE
                    WHEN present_since IS NULL THEN excluded.present_since
                    WHEN excluded.present_since IS NULL THEN present_since
                    ELSE MAX(present_since, excluded.present_since) END,
                deleted_at = CASE
                    WHEN deleted_at IS NULL THEN excluded.deleted_at
                    WHEN excluded.deleted_at IS NULL THEN deleted_at
                    ELSE MAX(deleted_at, excluded.deleted_at) END
            WHERE excluded.present_since > present_since OR excluded.deleted_at > deleted_at
                OR (present_since IS NULL AND excluded.present_since IS NOT NULL)
                OR (deleted_at IS NULL AND excluded.deleted_at IS NOT NULL)
            """, arguments: [kind.rawValue, key, entry.presentSince, entry.deletedAt])
    }

    /// Moves a ledger row to its set's real name, joining whatever is
    /// already there by keeping the later of each time.
    private static func moveRenamedSetKeys(
        _ db: Database, by renamings: [LampExactID: String], folding source: String? = nil
    ) throws {
        guard !renamings.isEmpty else { return }
        let setDeletion = try source.flatMap { try LampPersonalLedgerStore.entry(db, .highlightSet, $0)?.deletedAt }
        let kinds: [LampPersonalItemKind] = [.highlightSet, .highlight, .highlightTheme]
        for kind in kinds {
            // A fold touches one set. Bound the index scan to its exact
            // prefix, from the unit separator up to the next byte.
            let rows: [Row]
            if let source {
                let lower = kind == .highlightSet ? source : source + "\u{1F}"
                let upper = kind == .highlightSet ? source + "\u{1}" : source + " "
                rows = try Row.fetchAll(db, sql: """
                    SELECT item_key, present_since, deleted_at FROM personal_sync_ledger
                    WHERE kind = ? AND item_key >= ? AND item_key < ?
                    """, arguments: [kind.rawValue, lower, upper])
            } else {
                rows = try Row.fetchAll(db, sql: """
                    SELECT item_key, present_since, deleted_at FROM personal_sync_ledger WHERE kind = ?
                    """, arguments: [kind.rawValue])
            }
            for row in rows {
                let key: String = row["item_key"]
                let moved = renamingSet(in: key, kind: kind, by: renamings)
                guard !LampExactID.same(moved, key) else { continue }
                let saved: Int64? = row["present_since"]
                var deleted: Int64? = row["deleted_at"]
                if source != nil {
                    // The set's own deletion and the deletions it made
                    // belong to its earlier incarnation.
                    if kind == .highlightSet { deleted = nil }
                    if let setDeletion, let time = deleted, time <= setDeletion { deleted = nil }
                }
                if saved != nil || deleted != nil {
                    try joinLedgerEntry(db, kind, moved, .init(presentSince: saved, deletedAt: deleted))
                }
                try LampSyncDeletionMarks.move(db, kind, from: key, to: moved)
                try db.execute(sql: """
                    DELETE FROM personal_sync_ledger WHERE kind = ? AND item_key = ?
                    """, arguments: [kind.rawValue, key])
            }
        }
    }

    /// The servers this device has met, in order. Empty before its first pass.
    public func syncServersMet() throws -> LampSyncServersMet {
        try openUserDatabase().read(LampSyncServersMet.init)
    }

    /// Before a pass touches its server (`LampSyncServersMet.start`).
    func startServersMet(records: LampSyncFileRecords?, recordsAbsent: Bool, settled: Set<String>) throws {
        let queue = try openUserDatabase()
        guard try !queue.read(LampSyncServersMet.isStarted) else { return }
        try queue.write {
            try LampSyncServersMet.start($0, records: records, recordsAbsent: recordsAbsent, settled: settled)
        }
    }

    /// After a pass has finished with its server, with the personal
    /// collections it left agreed there and those it didn't. Writes nothing
    /// for a server already met, unless a collection apart there has agreed.
    func meetServer(source: String, account: String?, apart: Set<String> = []) throws {
        let queue = try openUserDatabase()
        guard try queue.read(LampSyncServersMet.init).needsMeeting(source: source, account: account, apart: apart)
        else { return }
        try queue.write {
            try LampSyncServersMet.meet($0, source: source, account: account, apart: apart)
        }
    }

    /// Removes local content that the ledger records as deleted since this
    /// device's copy was last saved. Nothing new is recorded: the deletions
    /// are already in the ledger.
    public func applyPersonalDeletionLedger() throws {
        _ = try applyLedgerReportingRemovals()
    }

    @TaskLocal static var beforeApplyingDeletions: (@Sendable () -> Void)?

    /// The writings removed from each editable module, and every item
    /// removed. During a pass, one the server's own deletion can't mean stays
    /// (`LampSyncArrivedDeletions`).
    func applyLedgerReportingRemovals() throws
        -> (moduleWritings: [LampExactID: [String]], items: [LampSyncPassRemovals.Item]) {
        let queue = try openUserDatabase()
        guard try queue.read({ db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM personal_sync_ledger WHERE deleted_at IS NOT NULL)")
        }) == true else { return ([:], []) }
        Self.beforeApplyingDeletions?()
        return try queue.write { db in
            // Read where the rows go. A document save records itself on a
            // connection of its own, and one landing between the two would
            // lose its writing to the deletion it was made after.
            try turnLedger(db)
            let deletions = try LampPersonalLedgerStore.deletions(db)
            func isDeleted(_ kind: LampPersonalItemKind, _ key: String, itemModified: Int?) -> Bool {
                deletions[kind]?[LampExactID(key)]?.isDeleted(itemModified: itemModified) == true
            }
            let arrived = try LampSyncArrivedDeletions(db, at: Self.syncingAt)
            var removed: [LampExactID: [String]] = [:]
            var items: [LampSyncPassRemovals.Item] = []
            func took(_ kind: LampPersonalItemKind, _ id: String, moduleID: String? = nil) throws {
                try LampSyncDeletionMarks.tookACopy(db, kind, id)
                items.append(.init(kind: kind, id: id, moduleID: moduleID))
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT id, module_id, last_modified FROM personal_devotionals WHERE id IN (
                    SELECT item_key FROM personal_sync_ledger WHERE kind = 'devotional' AND deleted_at IS NOT NULL
                )
                """) {
                let id: String = row["id"]
                let module: String = row["module_id"]
                if isDeleted(.devotional, id, itemModified: row["last_modified"]),
                   try !arrived.keeps(db, .devotional, id, writingModule: module) {
                    // That device deleted a version without these words.
                    if try LampWaitingWritings.holds(db, id) {
                        try returnIfMended(db, id, module: module)
                        continue
                    }
                    if module != LampPersonalModule.writing.id { removed[LampExactID(module), default: []].append(id) }
                    try LampAbsentWritings.note(db, removing: id, deletedHere: false)
                    try db.execute(sql: "DELETE FROM personal_devotionals WHERE id = ?", arguments: [id])
                    try took(.devotional, id, moduleID: module)
                }
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT id, module_id, last_modified FROM personal_notes WHERE id IN (
                    SELECT item_key FROM personal_sync_ledger WHERE kind = 'note' AND deleted_at IS NOT NULL
                )
                """) {
                let id: String = row["id"]
                if isDeleted(.note, id, itemModified: row["last_modified"]), try !arrived.keeps(db, .note, id) {
                    try Self.deleteNoteRow(db, id: id)
                    try took(.note, id, moduleID: row["module_id"])
                }
            }
            for row in try Row.fetchAll(db, sql: "SELECT id, last_modified FROM highlight_sets") {
                let id: String = row["id"]
                if isDeleted(.highlightSet, id, itemModified: row["last_modified"]),
                   try !arrived.keeps(db, .highlightSet, id) {
                    try took(.highlightSet, id)
                    for mark in try Row.fetchAll(db, sql: """
                        SELECT set_id, ref, sc, ec, style, color FROM highlights WHERE set_id = ?
                        """, arguments: [id]) { try took(.highlight, Self.highlightKey(mark)) }
                    for theme in try Row.fetchAll(db, sql: """
                        SELECT color, style FROM highlight_themes WHERE set_id = ?
                        """, arguments: [id]) {
                        try took(.highlightTheme, Self.highlightThemeKey(
                            setID: id, color: theme["color"], style: theme["style"]
                        ))
                    }
                    try db.execute(sql: "DELETE FROM highlights WHERE set_id = ?", arguments: [id])
                    try db.execute(sql: "DELETE FROM highlight_themes WHERE set_id = ?", arguments: [id])
                    try db.execute(sql: "DELETE FROM highlight_sets WHERE id = ?", arguments: [id])
                }
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT id, set_id, ref, sc, ec, style, color FROM highlights
                """) {
                let key = Self.highlightKey(row)
                guard isDeleted(.highlight, key, itemModified: nil), try !arrived.keeps(db, .highlight, key)
                else { continue }
                try db.execute(sql: "DELETE FROM highlights WHERE id = ?", arguments: [row["id"] as Int64])
                try took(.highlight, key)
            }
            for row in try Row.fetchAll(db, sql: "SELECT set_id, color, style FROM highlight_themes") {
                let setID: String = row["set_id"], color: String = row["color"], style: Int = row["style"]
                let key = Self.highlightThemeKey(setID: setID, color: color, style: style)
                if isDeleted(.highlightTheme, key, itemModified: nil), try !arrived.keeps(db, .highlightTheme, key) {
                    try took(.highlightTheme, key)
                    try db.execute(sql: """
                        DELETE FROM highlight_themes WHERE set_id = ? AND color = ? AND style = ?
                        """, arguments: [setID, color, style])
                }
            }
            return (removed, items)
        }
    }

    /// Puts back a waiting writing another device deleted, once its picture
    /// has been found. A save of the person's own does so by itself.
    private func returnIfMended(_ db: Database, _ id: String, module: String) throws {
        guard let writing = try storedWriting(db, moduleID: module, id: id),
              try !LampWaitingWritings.hasLaterCopyAside(db, id, than: writing.lastModified.map(Self.wholeSecond)),
              (try? LampPersonalWritingFile.row(for: writing, moduleID: module, normalizingMediaIn: rootURL)) != nil
        else { return }
        try Self.recordPresence(db, .devotional, id)
    }

    /// What every chapter introduction is called unless it has its own title.
    static let defaultIntroductionTitle = "Introduction"

    // Tests advance the same clock for local saves and manifest writes.
    @TaskLocal static var fixedMilliseconds: Int64?

    static func nowMilliseconds() -> Int64 {
        fixedMilliseconds ?? Int64((Date().timeIntervalSince1970 * 1_000).rounded(.down))
    }

    /// A time's whole second, saturated: one past either end of the range is
    /// no reason to trap, and still compares as the earliest or latest.
    static func wholeSecond(_ date: Date) -> Int {
        let second = date.timeIntervalSince1970.rounded(.down)
        if second >= Double(Int.max) { return .max }
        if second <= Double(Int.min) { return .min }
        return Int(second)
    }

    /// Old spellings of a set's id that this device can safely read as its
    /// own, for a ledger entry written before a set could say who it was.
    ///
    /// A ledger key names the set and nothing else — no module — so a key
    /// saying `personal-highlights-ESV` could be the default set under its
    /// flattened module name, or a set the reader genuinely called that in
    /// a module of its own. Translating blindly would merge the two, which
    /// is the merge `canonicalHighlightSetID`'s condition was narrowed to
    /// stop.
    ///
    /// This device's own sets settle it. Where it holds
    /// `personal-highlights:<translation>` and holds nothing literally
    /// named the flattened form, there is only one set the key can mean.
    /// Where it holds both, or neither, the key is left exactly as it came.
    ///
    /// Without this, a highlight deleted on a device that had not yet
    /// learned a set's real name is never deleted here — and this Mac then
    /// publishes it back, so it returns there too. ios-56 raised it and
    /// left it, for the ambiguity above; the ambiguity is answerable from
    /// what this device holds.
    ///
    /// For a renamed translation, every flattened spelling of either ID goes
    /// to the set named by its first ID, exactly as
    /// `canonicalHighlightSetID` sends a file's contents there: a deletion
    /// must land in the set its highlight did.
    private nonisolated func highlightSetRenamings(in db: Database) throws -> [LampExactID: String] {
        let sets = try highlightSets(in: db, translationID: nil)
        let present = Set(sets.map { LampExactID($0.id) })
        var renamings: [LampExactID: String] = [:]
        for set in sets {
            let prefix = "personal-highlights:"
            guard set.id.hasPrefix(prefix) else { continue }
            let translation = String(set.id.dropFirst(prefix.count))
            // The set named by the first ID where this device holds it, else
            // the set itself: one made under another ID before sets were
            // named by the first keeps its own deletions.
            let original = "personal-highlights:\(LampTranslationID.original(translation))"
            let target = present.contains(LampExactID(original)) ? original : set.id
            for spelling in Set([translation] + LampTranslationID.equivalents(of: translation)) {
                let flattened = "personal-highlights-\(Self.safeExportIdentifier(spelling))"
                guard !present.contains(LampExactID(flattened)) else { continue }
                renamings[LampExactID(flattened)] = target
            }
        }
        return renamings
    }

    /// A ledger key with its set renamed, where the key names one.
    ///
    /// A highlight's key and a theme's both begin with the set, separated
    /// from the rest by the unit separator; a set's key is the id itself.
    private static func renamingSet(
        in key: String, kind: LampPersonalItemKind, by renamings: [LampExactID: String]
    ) -> String {
        guard !renamings.isEmpty else { return key }
        switch kind {
        case .highlightSet:
            return renamings[LampExactID(key)] ?? key
        case .highlight, .highlightTheme:
            let separator: Character = "\u{1F}"
            guard let end = key.firstIndex(of: separator) else { return key }
            guard let renamed = renamings[LampExactID(String(key[..<end]))] else { return key }
            return renamed + String(key[end...])
        case .note, .devotional:
            return key
        }
    }

    /// Records a save of the item, at `time` or now (`stampSet`).
    private static func recordPresence(
        _ db: Database,
        _ kind: LampPersonalItemKind,
        _ key: String,
        at time: Int64? = nil
    ) throws {
        try LampPersonalLedgerStore.recordSave(db, kind, key, at: time ?? nowMilliseconds())
    }

    /// Records a deletion of the item, at `time` or now (`stampCleared`).
    private static func recordDeletion(
        _ db: Database,
        _ kind: LampPersonalItemKind,
        _ key: String,
        at time: Int64? = nil
    ) throws {
        try LampPersonalLedgerStore.recordDeletion(db, kind, key, at: time ?? nowMilliseconds())
        // One heard already, and dated later, would hide that it is.
        try LampSyncDeletionMarks.tookACopy(db, kind, key)
    }

    private static func recordHighlightDeletions(
        _ db: Database,
        matching condition: String,
        arguments: StatementArguments
    ) throws {
        for row in try Row.fetchAll(db, sql: """
            SELECT set_id, ref, sc, ec, style, color FROM highlights WHERE \(condition)
            """, arguments: arguments) {
            try recordDeletion(db, .highlight, highlightKey(row))
        }
    }

    /// Whether the ledger records the item as deleted since the copy at hand,
    /// which was last modified at `itemModified` (in seconds), if known.
    private static func isDeleted(
        _ db: Database,
        _ kind: LampPersonalItemKind,
        _ key: String,
        itemModified: Int?
    ) throws -> Bool {
        try deletion(db, kind, key, includingAside: restoresABackup)?.isDeleted(itemModified: itemModified) == true
    }

    /// How a highlight is named in the deletion ledger: its set, verse,
    /// span, style and colour. Public because the phone has to delete and
    /// look up by the same key — a union of two devices' highlights that
    /// disagreed about the key would resurrect deletions (ios-56).
    public static func highlightKey(
        setID: String,
        reference: Int,
        start: Int,
        end: Int,
        style: Int,
        color: String?
    ) -> String {
        LampPersonalDeletionLedger.highlightKey(
            setID: setID, reference: reference, start: start, end: end, style: style, color: color
        )
    }

    private static func highlightKey(_ row: Row) -> String {
        highlightKey(
            setID: row["set_id"], reference: row["ref"], start: row["sc"], end: row["ec"],
            style: row["style"], color: row["color"]
        )
    }

    private static func highlightThemeKey(setID: String, color: String, style: Int) -> String {
        LampPersonalDeletionLedger.highlightThemeKey(setID: setID, color: color, style: style)
    }

    /// For a file this library writes that others open too: the app, each
    /// lamp-mcp and sync all use the same library. A call waits up to five
    /// seconds for another's write rather than failing at once, and a write
    /// claims the file before it reads, so two writers never each hold what
    /// the other waits for, a wait SQLite would refuse rather than sit out.
    private static var sharedFileConfiguration: Configuration {
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        configuration.defaultTransactionKind = .immediate
        return configuration
    }

    private func openUserDatabase() throws -> DatabaseQueue {
        try prepareDirectories()
        let queue = try DatabaseQueue(path: userDatabaseURL.path, configuration: Self.sharedFileConfiguration)
        let file = (try? LampDatabaseFileRevision.identity(of: userDatabaseURL)).map(LampDatabaseFileIdentity.init)
        let found = try queue.read { try Int.fetchOne($0, sql: "PRAGMA schema_version") ?? 0 }
        if let preparedUserDatabase, file == preparedUserDatabase.file, found == preparedUserDatabase.schema {
            return queue
        }
        // Not as this library last prepared it, so it may hold other rows
        // altogether — a restore, or a copy put there from outside — and
        // nothing read from the one before it answers for this one. Another
        // library's compaction looks the same, and costs a compile.
        personalArchives.removeAll()
        serverWritingRows.removeAll()
        // A redirect can't be read again, so it goes only with its file. A
        // file's schema version never falls, and each redirect checks the rest.
        if file != preparedUserDatabase?.file || found < preparedUserDatabase?.schema ?? 0 {
            highlightRedirects.removeAll()
        }
        personalDatabaseGeneration += 1
        personalArchiveGeneration += 1
        try queue.writeWithoutTransaction(Self.prepareUserTables)
        if movesWritingFiles { try queue.writeWithoutTransaction(LampWorkspaceCopies.prepare) }
        // Asked before anything is written here: a copy from before a fold
        // can later count as many changes as the file that held it.
        if !highlightRedirects.isEmpty, let history = try queue.read(HighlightHistory.init) {
            highlightRedirects = highlightRedirects.filter { history.includes($0.value.fold) }
        }
        if try !queue.read({ try Self.uncleared($0).isEmpty }) { clearErasedText(waiting: false) }
        LampSyncResolvedCopies(libraryRoot: rootURL).removeOld(now: Self.nowMilliseconds())
        let schema = try queue.read { try Int.fetchOne($0, sql: "PRAGMA schema_version") ?? 0 }
        preparedUserDatabase = file.map { ($0, schema) }
        return queue
    }

    static func prepareWritingFileMoves(_ db: Database) throws {
        // Another process can finish a move between a schema check and
        // taking the write lock. Replaying it could take a later owner's files.
        try db.inTransaction(.immediate) {
            // GRDB can have cached the schema before the other writer committed.
            db.clearSchemaCache()
            if try !db.tableExists("writing_file_moves") {
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS writing_file_moves (old_id TEXT PRIMARY KEY NOT NULL, new_id TEXT NOT NULL);
                    INSERT INTO writing_file_moves (old_id, new_id)
                        SELECT item_key, new_key FROM rescued_items WHERE kind = 'devotional';
                    """)
            }
            try db.execute(sql: """
                CREATE INDEX IF NOT EXISTS idx_writing_file_moves_destination ON writing_file_moves(new_id);
                DROP TRIGGER IF EXISTS writing_file_move_deleted;
                """)
            return .commit
        }
    }

    private static func prepareUserTables(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS selected_plans (
                plan_id TEXT PRIMARY KEY,
                selected_at DATETIME NOT NULL
            );
            CREATE TABLE IF NOT EXISTS personal_sync_ledger (
                kind TEXT NOT NULL,
                item_key TEXT NOT NULL,
                present_since INTEGER,
                deleted_at INTEGER,
                PRIMARY KEY (kind, item_key)
            );
            CREATE TABLE IF NOT EXISTS plan_progress_ledger (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                payload BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS completed_readings (
                id TEXT PRIMARY KEY,
                plan_id TEXT NOT NULL,
                day INTEGER NOT NULL,
                reading_index INTEGER NOT NULL,
                year INTEGER NOT NULL,
                completed_at DATETIME NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_completed_readings_plan_year
                ON completed_readings(plan_id, year);
            CREATE TABLE IF NOT EXISTS editable_modules (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                name TEXT NOT NULL,
                description TEXT, author TEXT, version TEXT,
                created INTEGER NOT NULL,
                renamed_at INTEGER
            );
            CREATE TABLE IF NOT EXISTS pending_erasure (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                path TEXT NOT NULL UNIQUE
            );
            CREATE TABLE IF NOT EXISTS rescue_notices (
                id TEXT PRIMARY KEY,
                notice BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS items_held_elsewhere (
                module_id TEXT NOT NULL,
                kind TEXT NOT NULL,
                item_key TEXT NOT NULL,
                title TEXT NOT NULL,
                holder_id TEXT NOT NULL,
                holder_key TEXT NOT NULL,
                PRIMARY KEY (module_id, kind, item_key)
            );
            CREATE TABLE IF NOT EXISTS rescued_items (
                kind TEXT NOT NULL,
                item_key TEXT NOT NULL,
                module_id TEXT NOT NULL,
                old_second INTEGER NOT NULL,
                new_key TEXT NOT NULL,
                new_second INTEGER NOT NULL,
                before_json TEXT,
                PRIMARY KEY (kind, item_key)
            );
            CREATE INDEX IF NOT EXISTS idx_rescued_items_destination ON rescued_items(kind, new_key);
            CREATE TABLE IF NOT EXISTS agreed_module_exports (
                module_id TEXT PRIMARY KEY REFERENCES editable_modules(id) ON DELETE CASCADE,
                digest TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS agreed_module_items (
                module_id TEXT NOT NULL REFERENCES agreed_module_exports(module_id) ON DELETE CASCADE,
                item_key TEXT NOT NULL,
                save_second INTEGER NOT NULL,
                PRIMARY KEY (module_id, item_key)
            );
            CREATE TABLE IF NOT EXISTS personal_notes (
                id TEXT PRIMARY KEY,
                module_id TEXT NOT NULL,
                verse_id INTEGER NOT NULL,
                book INTEGER NOT NULL,
                chapter INTEGER NOT NULL,
                verse INTEGER NOT NULL,
                title TEXT,
                content TEXT NOT NULL,
                verse_refs_json TEXT,
                footnotes_json TEXT,
                media_json TEXT,
                last_modified INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_personal_notes_module ON personal_notes(module_id);
            CREATE INDEX IF NOT EXISTS idx_personal_notes_verse
                ON personal_notes(verse_id);
            CREATE INDEX IF NOT EXISTS idx_personal_notes_chapter
                ON personal_notes(book, chapter, verse);
            CREATE TABLE IF NOT EXISTS personal_devotionals (
                id TEXT PRIMARY KEY,
                module_id TEXT NOT NULL DEFAULT 'personal-devotionals',
                title TEXT NOT NULL,
                subtitle TEXT,
                author TEXT,
                devotional_date TEXT,
                tags_json TEXT NOT NULL,
                category TEXT,
                series_name TEXT,
                series_order INTEGER,
                key_scriptures_json TEXT NOT NULL,
                summary TEXT,
                content TEXT NOT NULL,
                content_json TEXT,
                footnotes TEXT,
                media_json TEXT,
                created INTEGER NOT NULL,
                last_modified INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_personal_devotionals_date
                ON personal_devotionals(devotional_date, last_modified);
            """)
        // Covering, so heldWritingModificationDates() reads dates
        // without walking the writings' bodies. Reaching last_modified
        // past the body in a table scan traverses overflow pages:
        // measured at 402 page-cache accesses against 2, for 100
        // writings of 15 KB each.
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_personal_devotionals_modified
                ON personal_devotionals(id, last_modified);
            CREATE TABLE IF NOT EXISTS highlight_sets (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT,
                translation_id TEXT NOT NULL,
                created INTEGER NOT NULL,
                last_modified INTEGER NOT NULL,
                module_id TEXT
            );
            CREATE TABLE IF NOT EXISTS highlight_set_folds (
                folded_id TEXT PRIMARY KEY,
                into_id TEXT NOT NULL,
                module_id TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_highlight_sets_translation
                ON highlight_sets(translation_id);
            CREATE TABLE IF NOT EXISTS highlights (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                set_id TEXT NOT NULL REFERENCES highlight_sets(id) ON DELETE CASCADE,
                ref INTEGER NOT NULL,
                sc INTEGER NOT NULL,
                ec INTEGER NOT NULL,
                style INTEGER NOT NULL,
                color TEXT
            );
            CREATE INDEX IF NOT EXISTS idx_highlights_set_ref
                ON highlights(set_id, ref, sc);
            CREATE TABLE IF NOT EXISTS highlight_themes (
                set_id TEXT NOT NULL REFERENCES highlight_sets(id) ON DELETE CASCADE,
                color TEXT NOT NULL,
                style INTEGER NOT NULL,
                name TEXT NOT NULL,
                description TEXT,
                PRIMARY KEY (set_id, color, style)
            );
            """)
        #if !os(iOS)
        // A schema change during gather would invalidate the revisions of
        // the exports it just read. The phone never counts workspace days.
        try LampSyncWorkspaceGate.prepare(db)
        #endif
        try db.execute(sql: LampSyncServersMet.schema)
        try db.execute(sql: LampSyncDeletionMarks.schema)
        try db.execute(sql: LampSyncLedgerTurn.schema)
        try db.execute(sql: LampSyncTakenIn.schema)
        try db.execute(sql: Self.personalRevisionsSchema)
        try db.execute(sql: LampLocalChanges.schema)
        let personalNoteColumns = try Row.fetchAll(db, sql: "PRAGMA table_info(personal_notes)")
            .compactMap { $0["name"] as String? }
        if !personalNoteColumns.contains("footnotes_json") {
            try db.execute(sql: "ALTER TABLE personal_notes ADD COLUMN footnotes_json TEXT")
        }
        try Self.addColumn("media_json", type: "TEXT", to: "personal_notes",
                           existing: personalNoteColumns, in: db)
        let highlightSetColumns = try Row.fetchAll(db, sql: "PRAGMA table_info(highlight_sets)")
            .compactMap { $0["name"] as String? }
        try Self.addColumn("module_id", type: "TEXT", to: "highlight_sets",
                           existing: highlightSetColumns, in: db)
        let devotionalColumns = try Row.fetchAll(db, sql: "PRAGMA table_info(personal_devotionals)")
            .compactMap { $0["name"] as String? }
        if !devotionalColumns.contains("media_json") {
            try db.execute(sql: "ALTER TABLE personal_devotionals ADD COLUMN media_json TEXT")
        }
        if !devotionalColumns.contains("content_json") {
            try db.execute(sql: "ALTER TABLE personal_devotionals ADD COLUMN content_json TEXT")
        }
        try Self.addColumn("module_id", type: "TEXT NOT NULL DEFAULT 'personal-devotionals'",
                           to: "personal_devotionals", existing: devotionalColumns, in: db)
        // Cover the date sweep and search change query without reading bodies.
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_personal_devotionals_module
            ON personal_devotionals(module_id, id, last_modified)
            """)
        try prepareWritingFileMoves(db)
        try db.execute(sql: LampAbsentWritings.schema)
        try db.execute(sql: LampWaitingWritings.schema)
        // Forget the link even if the ID is reused before another removal.
        // All writers, including a pass applying the ledger, delete through SQLite.
        try db.execute(sql: """
            CREATE TRIGGER IF NOT EXISTS rescued_note_deleted AFTER DELETE ON personal_notes
            WHEN OLD.module_id = 'personal-notes' BEGIN
                DELETE FROM rescued_items WHERE kind = 'notes' AND new_key = OLD.id;
            END;
            CREATE TRIGGER IF NOT EXISTS rescued_writing_deleted AFTER DELETE ON personal_devotionals
            WHEN OLD.module_id = 'personal-devotionals' BEGIN
                DELETE FROM rescued_items WHERE kind = 'devotional' AND new_key = OLD.id;
            END;
            """)
        try db.execute(sql: Self.moduleArchiveRevisionsSchema)
        try db.execute(sql: Self.syncConflictsTable)
        // The stash only ever holds a copy the other device still has, so a
        // layout from before it stopped being devotional-shaped is dropped
        // rather than migrated: the next run offers the same disagreement
        // again, and nothing a person decided is lost.
        let conflictColumns = try Row.fetchAll(db, sql: "PRAGMA table_info(sync_conflicts)")
            .compactMap { $0["name"] as String? }
        if !conflictColumns.contains("payload_json") {
            try db.execute(sql: "DROP TABLE sync_conflicts")
            try db.execute(sql: Self.syncConflictsTable)
        }
        // Choosing the other device's note used to keep the archive's
        // module ID, hiding it from sync and backups. Only old rows match.
        try db.execute(sql: """
            UPDATE personal_notes SET module_id = 'personal-notes' WHERE module_id = 'notes'
            """)
        // Reading IDs are rebuilt from the columns that hold the truth, so
        // the Mac's old "plan_1_r0_2026" becomes the phone's
        // "plan_1_0_2026" and the two apps name a reading alike. Rows
        // already in the canonical form are untouched, so this settles
        // after the first open. `OR REPLACE` collapses a reading that
        // somehow exists in both forms rather than failing on the key:
        // they are the same reading, and keeping one of them is the point.
        try db.execute(sql: """
            UPDATE OR REPLACE completed_readings
            SET id = plan_id || '_' || day || '_' || reading_index || '_' || year
            WHERE id = plan_id || '_' || day || '_r' || reading_index || '_' || year
            """)
    }

    /// A number each personal table bumps whenever a row of it changes, kept
    /// by the database rather than by whoever writes.
    ///
    /// For caching a published collection (`Documentation/decisions/0002`),
    /// and it has to be the database's own count, because neither of the two
    /// obvious alternatives works.
    ///
    /// The sync ledger is not a record of change. `present_since` means "this
    /// device saved this item", and a copy carried in by sync deliberately
    /// does not stamp it — `writePersonalDevotional` skips it under
    /// `preserveLastModified` so that an arriving copy cannot outrank a
    /// deletion recorded in between. So a sync install, a resolved conflict
    /// and a deletion applied from another device's ledger all change rows
    /// and move no stamp. A cache keyed on the ledger therefore republished
    /// this device's pre-merge bytes over the copy that had just been merged
    /// in, and never published a resolved conflict at all. Its values are
    /// clock readings as well, taken from whichever device wrote them, so a
    /// device whose clock ran fast would hold the maximum still for as long
    /// as it was ahead.
    ///
    /// A counter in this process would miss `lamp-mcp`, which opens the same
    /// library in another one.
    ///
    /// Triggers, so that no writer has to remember: insert, update and delete
    /// each count (a batch of verse edits folds its counts into one before
    /// commit), and `INSERT OR REPLACE` and `ON CONFLICT DO UPDATE` land
    /// on one of those.
    private static let personalRevisionsSchema = """
        CREATE TABLE IF NOT EXISTS personal_revisions (
            kind TEXT PRIMARY KEY,
            revision INTEGER NOT NULL
        );
        INSERT OR IGNORE INTO personal_revisions (kind, revision) VALUES ('devotional', 0);
        INSERT OR IGNORE INTO personal_revisions (kind, revision) VALUES ('note', 0);
        INSERT OR IGNORE INTO personal_revisions (kind, revision) VALUES ('editable_module', 0);
        CREATE TRIGGER IF NOT EXISTS editable_modules_stamp_insert
        AFTER INSERT ON editable_modules BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'editable_module';
        END;
        CREATE TRIGGER IF NOT EXISTS editable_modules_stamp_update
        AFTER UPDATE ON editable_modules BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'editable_module';
        END;
        CREATE TRIGGER IF NOT EXISTS editable_modules_stamp_delete
        AFTER DELETE ON editable_modules BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'editable_module';
        END;
        CREATE TRIGGER IF NOT EXISTS personal_devotionals_inserted
        AFTER INSERT ON personal_devotionals BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'devotional';
        END;
        CREATE TRIGGER IF NOT EXISTS personal_devotionals_updated
        AFTER UPDATE ON personal_devotionals BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'devotional';
        END;
        CREATE TRIGGER IF NOT EXISTS personal_devotionals_deleted
        AFTER DELETE ON personal_devotionals BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'devotional';
        END;
        CREATE TRIGGER IF NOT EXISTS editable_modules_inserted
        AFTER INSERT ON editable_modules BEGIN
            UPDATE personal_revisions SET revision = revision + 1
            WHERE kind = CASE NEW.kind WHEN 'notes' THEN 'note' ELSE 'devotional' END;
        END;
        CREATE TRIGGER IF NOT EXISTS editable_modules_updated
        AFTER UPDATE ON editable_modules BEGIN
            UPDATE personal_revisions SET revision = revision + 1
            WHERE kind = CASE NEW.kind WHEN 'notes' THEN 'note' ELSE 'devotional' END;
        END;
        CREATE TRIGGER IF NOT EXISTS editable_modules_deleted
        AFTER DELETE ON editable_modules BEGIN
            UPDATE personal_revisions SET revision = revision + 1
            WHERE kind = CASE OLD.kind WHEN 'notes' THEN 'note' ELSE 'devotional' END;
        END;
        INSERT OR IGNORE INTO personal_revisions (kind, revision) VALUES ('highlight', 0);
        INSERT OR IGNORE INTO personal_revisions (kind, revision) VALUES ('\(HighlightHistory.key)', random());
        CREATE TRIGGER IF NOT EXISTS highlights_stamp_insert
        AFTER INSERT ON highlights BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'highlight';
        END;
        CREATE TRIGGER IF NOT EXISTS highlights_stamp_update
        AFTER UPDATE ON highlights BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'highlight';
        END;
        CREATE TRIGGER IF NOT EXISTS highlights_stamp_delete
        AFTER DELETE ON highlights BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'highlight';
        END;
        CREATE TRIGGER IF NOT EXISTS highlight_sets_stamp_insert
        AFTER INSERT ON highlight_sets BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'highlight';
        END;
        CREATE TRIGGER IF NOT EXISTS highlight_sets_stamp_update
        AFTER UPDATE ON highlight_sets BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'highlight';
        END;
        CREATE TRIGGER IF NOT EXISTS highlight_sets_stamp_delete
        AFTER DELETE ON highlight_sets BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'highlight';
        END;
        CREATE TRIGGER IF NOT EXISTS personal_notes_inserted
        AFTER INSERT ON personal_notes BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'note';
        END;
        CREATE TRIGGER IF NOT EXISTS personal_notes_updated
        AFTER UPDATE ON personal_notes BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'note';
        END;
        CREATE TRIGGER IF NOT EXISTS personal_notes_deleted
        AFTER DELETE ON personal_notes BEGIN
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = 'note';
        END;
        """

    // Install after the writing migration adds module_id. The pass still
    // needs the kind-wide counters above to spot edits during a gather.
    private static let moduleArchiveRevisionsSchema = """
        CREATE TRIGGER IF NOT EXISTS module_archive_notes_insert
        AFTER INSERT ON personal_notes WHEN NEW.module_id <> 'personal-notes' BEGIN
            \(bumpModuleRevision("'note:' || NEW.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_notes_update
        AFTER UPDATE ON personal_notes WHEN NEW.module_id <> 'personal-notes' BEGIN
            \(bumpModuleRevision("'note:' || NEW.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_notes_move
        AFTER UPDATE OF module_id ON personal_notes
        WHEN OLD.module_id <> NEW.module_id AND OLD.module_id <> 'personal-notes' BEGIN
            \(bumpModuleRevision("'note:' || OLD.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_notes_delete
        AFTER DELETE ON personal_notes WHEN OLD.module_id <> 'personal-notes' BEGIN
            \(bumpModuleRevision("'note:' || OLD.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_writings_insert
        AFTER INSERT ON personal_devotionals WHEN NEW.module_id <> 'personal-devotionals' BEGIN
            \(bumpModuleRevision("'devotional:' || NEW.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_writings_update
        AFTER UPDATE ON personal_devotionals WHEN NEW.module_id <> 'personal-devotionals' BEGIN
            \(bumpModuleRevision("'devotional:' || NEW.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_writings_move
        AFTER UPDATE OF module_id ON personal_devotionals
        WHEN OLD.module_id <> NEW.module_id AND OLD.module_id <> 'personal-devotionals' BEGIN
            \(bumpModuleRevision("'devotional:' || OLD.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_writings_delete
        AFTER DELETE ON personal_devotionals WHEN OLD.module_id <> 'personal-devotionals' BEGIN
            \(bumpModuleRevision("'devotional:' || OLD.module_id"))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_record_insert
        BEFORE INSERT ON editable_modules BEGIN
            INSERT OR IGNORE INTO personal_revisions (rowid, kind, revision)
            SELECT -revision - 1, \(newModuleRevisionKey), 0 FROM personal_revisions WHERE kind = 'editable_module';
            UPDATE personal_revisions SET revision = revision + 1 WHERE kind = \(newModuleRevisionKey);
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_record_update
        AFTER UPDATE ON editable_modules BEGIN
            \(bumpModuleRevision(newModuleRevisionKey))
        END;
        CREATE TRIGGER IF NOT EXISTS module_archive_record_delete
        AFTER DELETE ON editable_modules BEGIN
            DELETE FROM personal_revisions
            WHERE kind = CASE OLD.kind WHEN 'notes' THEN 'note:' ELSE 'devotional:' END || OLD.id;
        END;
        """

    private static let newModuleRevisionKey = "CASE NEW.kind WHEN 'notes' THEN 'note:' ELSE 'devotional:' END || NEW.id"

    // An outer INSERT OR REPLACE (a note save) overrides OR IGNORE inside
    // its trigger. Only offer a missing row or every save resets it to one.
    private static func bumpModuleRevision(_ key: String) -> String {
        """
        INSERT OR IGNORE INTO personal_revisions (kind, revision)
        SELECT \(key), 0 WHERE NOT EXISTS (SELECT 1 FROM personal_revisions WHERE kind = \(key));
        UPDATE personal_revisions SET revision = revision + 1 WHERE kind = \(key);
        """
    }

    /// Narrow on purpose: everything that tells two versions apart lives in the
    /// payload, so a new kind of conflicted record needs no column of its own.
    private static let syncConflictsTable = """
        CREATE TABLE IF NOT EXISTS sync_conflicts (
            kind TEXT NOT NULL,
            id TEXT NOT NULL,
            detected INTEGER NOT NULL,
            payload_json TEXT NOT NULL,
            PRIMARY KEY (kind, id)
        );
        """

    static func noteReferences(fromJSON json: String?) -> [Int] {
        json.flatMap { try? JSONDecoder().decode([Int].self, from: Data($0.utf8)) } ?? []
    }

    private func makeVerseNote(_ row: Row) -> LampVerseNote {
        let references = Self.noteReferences(fromJSON: row["verse_refs_json"])
        let modifiedTimestamp: Int? = row["last_modified"]
        let footnotesJSON: String? = row["footnotes_json"]
        // As for a writing's row below: an older install can lack these.
        let id: String? = row["id"], content: String? = row["content"]
        return LampVerseNote(
            id: id ?? "",
            moduleID: row["module_id"],
            reference: row["verse_id"],
            title: row["title"],
            content: content ?? "",
            verseReferences: references,
            footnotes: Self.verseFootnotes(from: footnotesJSON),
            mediaJSON: row.hasColumn("media_json") ? row["media_json"] : nil,
            lastModified: Date(timeIntervalSince1970: TimeInterval(modifiedTimestamp ?? 0))
        )
    }

    /// One row of an installed collection, as the library gives it out.
    ///
    /// Named rather than inline so that reading a single entry
    /// (`devotional(moduleID:id:)`) cannot drift from reading them all.
    private func makeModuleDevotional(
        _ row: Row, module: LampInstalledModule, columns: Set<String>
    ) -> LampDevotional {
        // An install refuses a row without these now. One made before it
        // did can hold such a row, and sync reads it too.
        let id: String? = row["id"], title: String? = row["title"], storedContent: String? = row["content_json"]
        let contentJSON = storedContent ?? ""
        let summaryJSON: String? = row["summary_json"]
        let footnotesJSON: String? = row["footnotes_json"]
        let scripturesJSON: String? = row["key_scriptures_json"]
        let createdTimestamp: Int? = row["created"]
        let modifiedTimestamp: Int? = row["last_modified"]
        let tags: String? = row["tags"]
        return LampDevotional(
            id: id ?? "",
            moduleID: module.id,
            moduleName: module.name,
            title: title ?? "Untitled",
            subtitle: row["subtitle"],
            author: row["author"],
            date: row["date"],
            tags: tags?.split(separator: ",").map {
                String($0).trimmingCharacters(in: .whitespaces)
            } ?? [],
            category: row["category"],
            seriesName: row["series_name"],
            seriesOrder: row["series_order"],
            keyScriptures: devotionalScriptureLinks(from: scripturesJSON),
            summary: plainText(fromJSONString: summaryJSON),
            content: LampPortableDevotionalContent.plainText(from: contentJSON)
                ?? contentJSON,
            // Only blocks are a structured representation. A client that
            // flattens on the way out sends the body back in this column, and
            // claiming it as blocks rewrites the local row — at an unchanged
            // change time — into something no other device has.
            contentJSON: LampPortableDevotionalContent.isStructured(contentJSON)
                ? contentJSON : nil,
            footnotes: plainText(fromJSONString: footnotesJSON),
            mediaJSON: columns.contains("media_json") ? row["media_json"] : nil,
            created: createdTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            lastModified: modifiedTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    private func makePersonalDevotional(_ row: Row) -> LampDevotional {
        makePersonalDevotional(row, moduleName: LampPersonalModule.writing.name)
    }

    private func makePersonalDevotional(_ row: Row, moduleName: String) -> LampDevotional {
        let tagsJSON: String = row["tags_json"]
        let tags = tagsJSON.data(using: .utf8).flatMap {
            try? JSONDecoder().decode([String].self, from: $0)
        } ?? []
        let scripturesJSON: String = row["key_scriptures_json"]
        let createdTimestamp: Int = row["created"]
        let modifiedTimestamp: Int = row["last_modified"]
        let storedTitle: String = row["title"]
        return LampDevotional(
            id: row["id"],
            moduleID: row["module_id"],
            moduleName: moduleName,
            title: storedTitle == "Untitled Devotional"
                ? "Untitled"
                : storedTitle,
            subtitle: row["subtitle"],
            author: row["author"],
            date: row["devotional_date"],
            tags: tags,
            category: row["category"],
            seriesName: row["series_name"],
            seriesOrder: row["series_order"],
            keyScriptures: devotionalScriptureLinks(from: scripturesJSON),
            summary: row["summary"],
            content: row["content"],
            contentJSON: row["content_json"],
            footnotes: row["footnotes"],
            mediaJSON: row["media_json"],
            created: Date(timeIntervalSince1970: TimeInterval(createdTimestamp)),
            lastModified: Date(timeIntervalSince1970: TimeInterval(modifiedTimestamp)),
            isEditable: true
        )
    }

    private func makeVerseHighlight(_ row: Row) -> LampVerseHighlight {
        let rawStyle: Int = row["style"]
        return LampVerseHighlight(
            id: row["id"],
            setID: row["set_id"],
            translationID: row["translation_id"],
            reference: row["ref"],
            startOffset: row["sc"],
            endOffset: row["ec"],
            style: LampHighlightStyle(rawValue: rawStyle) ?? .highlight,
            color: row["color"]
        )
    }

    private func makeHighlightTheme(_ row: Row) -> LampHighlightTheme? {
        let rawStyle: Int = row["style"]
        guard let style = LampHighlightStyle(rawValue: rawStyle) else { return nil }
        return LampHighlightTheme(
            setID: row["set_id"],
            color: row["color"],
            style: style,
            name: row["name"],
            description: row["description"]
        )
    }

    private func readModuleHighlights(
        in db: Database,
        referenceRange: ClosedRange<Int>
    ) throws -> [LampVerseHighlight] {
        func readable(_ row: Row) throws -> LampVerseHighlight {
            try Self.requireValues(
                row, text: ["set_id", "translation_id"], numbers: ["id", "ref", "sc", "ec", "style"]
            )
            return makeVerseHighlight(row)
        }
        let tables = try tableNames(in: db)
        if tables.contains("highlight_meta") && tables.contains("highlights") {
            return try Row.fetchAll(db, sql: """
                SELECT h.id, m.id AS set_id, m.translation_id, h.ref,
                       h.sc, h.ec, h.style, h.color
                FROM highlights h
                CROSS JOIN highlight_meta m
                WHERE h.ref BETWEEN ? AND ?
                ORDER BY h.ref, h.sc, h.ec, h.id
                """, arguments: [referenceRange.lowerBound, referenceRange.upperBound])
                .map(readable)
        }
        if tables.contains("highlight_sets") && tables.contains("highlights") {
            return try Row.fetchAll(db, sql: """
                SELECT h.id, h.set_id, s.translation_id, h.ref,
                       h.sc, h.ec, h.style, h.color
                FROM highlights h
                JOIN highlight_sets s ON s.id = h.set_id
                WHERE h.ref BETWEEN ? AND ?
                ORDER BY h.ref, h.sc, h.ec, h.id
                """, arguments: [referenceRange.lowerBound, referenceRange.upperBound])
                .map(readable)
        }
        throw LampLibraryError.unsupportedModuleSchema
    }

    /// - Parameter verifyIntegrity: Whether to run `PRAGMA quick_check`, which
    ///   reads every page of the database. Worth it for a file arriving from
    ///   outside the library; ruinous for merely listing what is already
    ///   installed, where it costs seconds per gigabyte on every launch.
    nonisolated static func inspectDatabase(
        at url: URL,
        fallbackID: String?,
        compressedByteCount: Int,
        verifyIntegrity: Bool = true
    ) throws -> LampInstalledModule {
        try inspectDatabase(
            queue: inspectionQueue(at: url), fallbackID: fallbackID,
            compressedByteCount: compressedByteCount, verifyIntegrity: verifyIntegrity
        )
    }

    nonisolated static func inspectionQueue(at url: URL) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.readonly = true
        return try DatabaseQueue(path: url.path, configuration: configuration)
    }

    private nonisolated static func inspectDatabase(
        queue: DatabaseQueue, fallbackID: String?, compressedByteCount: Int, verifyIntegrity: Bool
    ) throws -> LampInstalledModule {
        // GRDB stops the app on a NULL read as a plain String, and a file
        // from outside can hold one anywhere.
        func text(_ row: Row, _ column: String) -> String? {
            String.fromDatabaseValue((row[column] as DatabaseValue?) ?? .null)
        }
        // The readers of these kinds need the name too, so a file without
        // one is refused rather than named here by its ID.
        func required(_ row: Row, _ column: String) throws -> String {
            guard let value = text(row, column) else { throw LampLibraryError.missingModuleMetadata }
            return value
        }
        return try queue.read { db in
            if verifyIntegrity {
                let integrityResults = try String.fetchAll(db, sql: "PRAGMA quick_check")
                guard integrityResults == ["ok"] else {
                    throw LampLibraryError.integrityCheckFailed(integrityResults.joined(separator: "; "))
                }
            }

            let tables = try LampModuleText.tableNames(in: db)
            let formatRow = tables.contains("module_format")
                ? try Row.fetchOne(db, sql: "SELECT module_id, module_type FROM module_format LIMIT 1")
                : nil
            let formatID = formatRow.flatMap { text($0, "module_id") }
            let formatType = formatRow.flatMap { text($0, "module_type") }
            let declaredKind = formatType.flatMap(LampModuleKind.init(rawValue:))

            if tables.contains("translation_meta"),
               let row = try Row.fetchOne(db, sql: "SELECT * FROM translation_meta LIMIT 1") {
                return LampInstalledModule(
                    id: try formatID ?? required(row, "id"),
                    kind: declaredKind ?? .translation,
                    name: try required(row, "name"),
                    abbreviation: text(row, "abbreviation"),
                    language: text(row, "language"),
                    compressedByteCount: compressedByteCount,
                    tagsStrongs: LampInstalledModule.declaresStrongs(text(row, "features_json")),
                    coveredBooks: try LampTranslationCoverage.chapterCounts(
                        in: db, tables: tables, translationID: text(row, "id")
                    )
                )
            }
            if tables.contains("translations"),
               let row = try Row.fetchOne(db, sql: "SELECT * FROM translations LIMIT 1") {
                return LampInstalledModule(
                    id: try formatID ?? required(row, "id"),
                    kind: declaredKind ?? .translation,
                    name: try required(row, "name"),
                    abbreviation: text(row, "abbreviation"),
                    language: text(row, "language"),
                    compressedByteCount: compressedByteCount,
                    tagsStrongs: LampInstalledModule.declaresStrongs(text(row, "features_json")),
                    coveredBooks: try LampTranslationCoverage.chapterCounts(
                        in: db, tables: tables, translationID: text(row, "id")
                    )
                )
            }
            if tables.contains("module_metadata"),
               let row = try Row.fetchOne(db, sql: "SELECT id, name, language FROM module_metadata LIMIT 1") {
                return LampInstalledModule(
                    id: try formatID ?? required(row, "id"),
                    kind: declaredKind ?? .dictionary,
                    name: try required(row, "name"),
                    language: text(row, "language"),
                    compressedByteCount: compressedByteCount
                )
            }
            if tables.contains("series_meta"),
               let row = try Row.fetchOne(db, sql: "SELECT * FROM series_meta LIMIT 1") {
                let id = try formatID ?? required(row, "id")
                return LampInstalledModule(
                    id: id,
                    kind: declaredKind ?? .commentary,
                    name: try required(row, "name"),
                    abbreviation: text(row, "abbreviation"),
                    language: text(row, "language"),
                    compressedByteCount: compressedByteCount,
                    commentary: try LampCommentaryMetadata.read(in: db, moduleID: id)
                )
            }
            if tables.contains("commentary_books"),
               let row = try Row.fetchOne(db, sql: "SELECT * FROM commentary_books LIMIT 1") {
                let moduleID = text(row, "module_id")
                let title = text(row, "title")
                let seriesAbbreviation = text(row, "series_abbrev")
                guard let id = formatID ?? moduleID ?? fallbackID else {
                    throw LampLibraryError.missingModuleMetadata
                }
                return LampInstalledModule(
                    id: id,
                    kind: declaredKind ?? .commentary,
                    name: title ?? id,
                    abbreviation: seriesAbbreviation,
                    compressedByteCount: compressedByteCount,
                    commentary: try LampCommentaryMetadata.read(in: db, moduleID: id)
                )
            }
            if tables.contains("book_modules"),
               let row = try Row.fetchOne(db, sql: "SELECT id, title, language FROM book_modules LIMIT 1") {
                return LampInstalledModule(
                    id: try formatID ?? required(row, "id"),
                    kind: declaredKind ?? .book,
                    name: try required(row, "title"),
                    language: text(row, "language"),
                    compressedByteCount: compressedByteCount
                )
            }
            if tables.contains("plans"),
               let row = try Row.fetchOne(db, sql: "SELECT id, name FROM plans LIMIT 1") {
                return LampInstalledModule(
                    id: try formatID ?? required(row, "id"),
                    kind: declaredKind ?? .plan,
                    name: try required(row, "name"),
                    compressedByteCount: compressedByteCount
                )
            }
            if tables.contains("devotional_entries") {
                let row = tables.contains("module_meta")
                    ? try Row.fetchOne(db, sql: "SELECT id, name FROM module_meta LIMIT 1")
                    : nil
                let metadataID = row.flatMap { text($0, "id") }
                let metadataName = row.flatMap { text($0, "name") }
                guard let id = formatID ?? metadataID ?? fallbackID else {
                    throw LampLibraryError.missingModuleMetadata
                }
                return LampInstalledModule(
                    id: id,
                    kind: declaredKind ?? .devotional,
                    name: metadataName ?? id,
                    compressedByteCount: compressedByteCount
                )
            }
            if tables.contains("quiz_modules"),
               let row = try Row.fetchOne(db, sql: "SELECT id, name FROM quiz_modules LIMIT 1") {
                return LampInstalledModule(
                    id: try formatID ?? required(row, "id"),
                    kind: declaredKind ?? .quiz,
                    name: try required(row, "name"),
                    compressedByteCount: compressedByteCount
                )
            }
            if tables.contains("note_entries") {
                let row = tables.contains("module_meta")
                    ? try Row.fetchOne(db, sql: "SELECT id, name FROM module_meta LIMIT 1")
                    : nil
                let metadataID = row.flatMap { text($0, "id") }
                let metadataName = row.flatMap { text($0, "name") }
                guard let id = formatID ?? metadataID ?? fallbackID else {
                    throw LampLibraryError.missingModuleMetadata
                }
                return LampInstalledModule(
                    id: id,
                    kind: declaredKind ?? .notes,
                    name: metadataName ?? id,
                    compressedByteCount: compressedByteCount
                )
            }
            let highlightModuleID = tables.contains("module_meta")
                ? try String.fetchOne(db, sql: "SELECT id FROM module_meta LIMIT 1")
                : nil
            if tables.contains("highlight_meta"),
               let row = try Row.fetchOne(db, sql: "SELECT id, name FROM highlight_meta LIMIT 1") {
                guard let id = formatID ?? highlightModuleID ?? fallbackID else {
                    throw LampLibraryError.missingModuleMetadata
                }
                return LampInstalledModule(
                    id: id,
                    kind: declaredKind ?? .highlights,
                    name: text(row, "name") ?? id,
                    compressedByteCount: compressedByteCount
                )
            }
            if tables.contains("highlight_sets"),
               let row = try Row.fetchOne(db, sql: "SELECT * FROM highlight_sets LIMIT 1") {
                let metadataModuleID = text(row, "module_id")
                let name = text(row, "name")
                guard let id = formatID ?? highlightModuleID ?? metadataModuleID ?? fallbackID else {
                    throw LampLibraryError.missingModuleMetadata
                }
                return LampInstalledModule(
                    id: id,
                    kind: declaredKind ?? .highlights,
                    name: name ?? id,
                    compressedByteCount: compressedByteCount
                )
            }
            throw LampLibraryError.unsupportedModuleSchema
        }
    }

    private func tableNames(in db: Database) throws -> Set<String> {
        try LampModuleText.tableNames(in: db)
    }

    /// What to read a module's notes with, given the columns its
    /// `note_entries` actually has.
    ///
    /// A notes module is read three ways — one verse, one chapter, and the
    /// whole file on import — and each worked its own column list out. They
    /// drifted: the chapter's, which is what a reader window loads, never
    /// asked for `media_json`, so a module's pictures arrived in the library,
    /// were named by the note that used them, and were never read back. The
    /// reader saw a note with no picture and nothing to say why.
    ///
    /// One list for all three, so a column added for one reader is not
    /// missing from the others. Absence is read as nothing rather than as an
    /// error: a module built before a column existed is still a module, and
    /// `NULL AS` gives `makeVerseNote` the shape it expects.
    ///
    /// `moduleIDIfAbsent` is for a file whose rows do not name their module —
    /// on import the module is known from outside the table.
    private static func noteEntrySelection(
        columns: Set<String>, moduleIDIfAbsent moduleID: String? = nil
    ) -> String {
        func column(_ name: String, or substitute: String = "NULL") -> String {
            columns.contains(name) ? name : "\(substitute) AS \(name)"
        }
        let module: String
        if let moduleID, !columns.contains("module_id") {
            module = "'\(moduleID.replacingOccurrences(of: "'", with: "''"))' AS module_id"
        } else {
            module = "module_id"
        }
        let references = columns.contains("verse_refs")
            && !columns.contains("verse_refs_json")
            ? "verse_refs AS verse_refs_json"
            : column("verse_refs_json")
        return """
            id, \(module), verse_id, \(column("title")), content, \(references), \
            \(column("footnotes_json")), \(column("media_json")), \(column("last_modified"))
            """
    }

    private func columnNames(in db: Database, table: String) throws -> Set<String> {
        try LampModuleText.columnNames(in: db, table: table)
    }

    /// The last line of one rule: `LampModuleIdentifier`, which the inspector
    /// warns by and the compiler refuses by. An archive may arrive from
    /// anywhere, so the check stays here too.
    private func validateIdentifier(_ identifier: String) throws {
        guard LampModuleIdentifier.isValid(identifier) else {
            throw LampLibraryError.unsafeModuleIdentifier(identifier)
        }
    }

    func installedModuleForExport(moduleID: String) throws -> LampInstalledModule {
        guard let module = try installedModules().first(where: { $0.id == moduleID }) else {
            throw LampLibraryError.moduleNotFound(moduleID)
        }
        guard !module.isBundled else {
            throw LampLibraryError.invalidPersonalContent(
                "Built-in modules are supplied with Lamp Bible and do not need to be exported."
            )
        }
        return module
    }

    private func markdownExport(for module: LampInstalledModule) throws -> String {
        let markdown: String
        switch module.kind {
        case .book:
            markdown = try bookMarkdown(module: module)
        case .devotional:
            markdown = try devotionalMarkdown(module: module)
        case .notes:
            markdown = try notesMarkdown(module: module)
        case .translation, .dictionary, .commentary, .plan, .highlights, .quiz:
            throw LampLibraryError.invalidPersonalContent(
                "\(module.name) cannot be represented as Markdown. Export it as a Lamp module instead."
            )
        }
        return markdown.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private func bookMarkdown(module: LampInstalledModule) throws -> String {
        guard let book = try bookModules(moduleIDs: [module.id]).first else {
            throw LampLibraryError.unsupportedModuleSchema
        }
        var blocks = ["# \(markdownHeading(book.title, fallback: module.name))"]
        if let subtitle = markdownValue(book.subtitle) {
            blocks.append("*\(subtitle)*")
        }

        var credits: [String] = []
        if let author = markdownValue(book.author) { credits.append("**Author:** \(author)") }
        if let editor = markdownValue(book.editor) { credits.append("**Editor:** \(editor)") }
        if let publisher = markdownValue(book.publisher) { credits.append("**Publisher:** \(publisher)") }
        if let year = book.year { credits.append("**Year:** \(year)") }
        if !credits.isEmpty { blocks.append(credits.joined(separator: " | ")) }
        if let description = markdownValue(book.description) { blocks.append(description) }

        for section in try bookSections(moduleID: module.id) {
            let level = min(max(section.depth + 2, 2), 6)
            var sectionBlocks = [
                "\(String(repeating: "#", count: level)) \(markdownHeading(section.title, fallback: section.sectionID))",
            ]
            if let subtitle = markdownValue(section.subtitle) {
                sectionBlocks.append("*\(subtitle)*")
            }
            if !section.keyScriptures.isEmpty {
                sectionBlocks.append(
                    "**Scripture:** " + section.keyScriptures.map(\.displayDescription).joined(separator: ", ")
                )
            }
            // Read key by key, as the export always has: its paragraphs are
            // the values the JSON holds. Built from the blocks, three review
            // rounds each found it writing a section otherwise than a reader
            // shows it (a figure's own text, a sparse row's columns, an
            // author's lines), so that is its own change, not step 5's.
            if let content = markdownValue(plainText(fromJSONString: section.contentJSON)) {
                sectionBlocks.append(content)
            }
            blocks.append(sectionBlocks.joined(separator: "\n\n"))
        }
        return blocks.joined(separator: "\n\n")
    }

    private func devotionalMarkdown(module: LampInstalledModule) throws -> String {
        let entries = try devotionals(moduleIDs: [module.id])
        return devotionalMarkdown(title: module.name, entries: entries)
    }

    func devotionalMarkdown(title: String, entries: [LampDevotional]) -> String {
        var blocks = ["# \(markdownHeading(title, fallback: "Writing"))"]
        for devotional in entries {
            blocks.append(LampPersonalMarkdownWriter.devotionalEntry(
                LampMarkdownDevotionalEntry(
                    title: markdownHeading(devotional.title, fallback: "Untitled"),
                    subtitle: devotional.subtitle,
                    author: devotional.author,
                    date: devotional.date,
                    tags: devotional.tags,
                    category: devotional.category,
                    seriesName: devotional.seriesName,
                    seriesOrder: devotional.seriesOrder,
                    scriptureDescriptions: devotional.keyScriptures.map(\.displayDescription),
                    summary: devotional.summary,
                    content: devotional.displayMarkdown,
                    footnotes: devotional.footnotes
                )
            ))
        }
        return blocks.joined(separator: "\n\n---\n\n")
    }

    private func notesMarkdown(module: LampInstalledModule) throws -> String {
        let queue = try openDatabase(moduleID: module.id)
        let notes = try queue.read { db -> [LampVerseNote] in
            guard try tableNames(in: db).contains("note_entries") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            let columns = try columnNames(in: db, table: "note_entries")
            let references = columns.contains("verse_refs_json")
                ? "verse_refs_json"
                : columns.contains("verse_refs")
                    ? "verse_refs AS verse_refs_json" : "NULL AS verse_refs_json"
            let footnotes = columns.contains("footnotes_json")
                ? "footnotes_json" : "NULL AS footnotes_json"
            let title = columns.contains("title") ? "title" : "NULL AS title"
            let modified = columns.contains("last_modified")
                ? "last_modified" : "NULL AS last_modified"
            return try Row.fetchAll(db, sql: """
                SELECT id, verse_id, \(title), content,
                       \(references), \(footnotes), \(modified)
                FROM note_entries
                ORDER BY verse_id, last_modified, id
                """).map { row in
                    let referencesJSON: String? = row["verse_refs_json"]
                    let verseReferences = referencesJSON
                        .flatMap { $0.data(using: .utf8) }
                        .flatMap { try? JSONDecoder().decode([Int].self, from: $0) } ?? []
                    let modifiedTimestamp: Int? = row["last_modified"]
                    let footnotesJSON: String? = row["footnotes_json"]
                    return LampVerseNote(
                        id: row["id"],
                        moduleID: module.id,
                        reference: row["verse_id"],
                        title: row["title"],
                        content: row["content"],
                        verseReferences: verseReferences,
                        footnotes: Self.verseFootnotes(from: footnotesJSON),
                        lastModified: Date(timeIntervalSince1970: TimeInterval(modifiedTimestamp ?? 0))
                    )
                }
        }

        return notesMarkdown(title: module.name, notes: notes)
    }

    private func notesMarkdown(title: String, notes: [LampVerseNote]) -> String {
        var blocks = ["# \(markdownHeading(title, fallback: "Notes"))"]
        var currentBook = 0
        var currentChapter = 0
        var definitions: [(id: String, content: String)] = []
        for note in notes.sorted(by: { $0.reference < $1.reference }) {
            let book = note.reference / 1_000_000
            let chapter = (note.reference / 1_000) % 1_000
            if book != currentBook {
                blocks.append("## \(LampBibleReferenceFormatter.bookName(book))")
                currentBook = book
                currentChapter = 0
            }
            if chapter != currentChapter {
                blocks.append("### Chapter \(chapter)")
                currentChapter = chapter
            }
            let endReference = note.verseReferences.filter { $0 >= note.reference }.max()
                ?? note.reference
            let heading = LampPersonalMarkdownWriter.noteHeading(
                reference: note.reference, endReference: endReference
            )
            var entry = [
                "#### \(heading)",
            ]
            if let title = markdownValue(note.title) { entry.append("**Title:** \(title)") }
            let rewritten = LampPersonalMarkdownWriter.rewritingFootnoteMarkers(
                in: note.content,
                prefix: "\(book)-\(chapter):\(note.reference % 1_000)",
                footnotes: note.footnotes.map { (id: $0.id, content: $0.content) }
            )
            if let content = markdownValue(rewritten.content) { entry.append(content) }
            definitions += rewritten.definitions
            blocks.append(entry.joined(separator: "\n\n"))
        }
        if !definitions.isEmpty {
            blocks.append("---\n\n" + LampPersonalMarkdownWriter.footnoteDefinitions(definitions))
        }
        return blocks.joined(separator: "\n\n")
    }

    private func allPersonalNotes() throws -> [LampVerseNote] {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, module_id, verse_id, title, content,
                       verse_refs_json, footnotes_json, media_json, last_modified
                FROM personal_notes
                WHERE module_id = 'personal-notes'
                ORDER BY book, chapter, verse, last_modified, id
                """).map(makeVerseNote)
        }
    }

    /// The reader's own content as the file that travels, under the name it
    /// travels as.
    ///
    /// A local export is `personal-notes`; a sync publishes `notes`, and a
    /// device that receives it merges the rows into its own collection. The
    /// name used to be put on afterwards, by decompressing the exported
    /// file, updating three tables and compressing it again. Written in from
    /// the start it is one pass, and it is something the phone can produce
    /// too — the rewrite was this app's own step, so no other writer could
    /// ever have matched it.
    /// One collection's archive, and what it was built from.
    private struct PersonalArchive {
        let stamp: Int64
        /// The media fingerprint the writings archive was built against; nil
        /// for a collection that names no files.
        let media: String?
        let bytes: Data
        var moduleRowID: Int64? = nil
        var editable: EditableExport? = nil
        /// Set where a writing couldn't go out as it is here. Only
        /// `writingsForSync` may answer with such a file.
        var mixed: MixedWritings? = nil
        /// The writings that waited until now and whose words are in this
        /// file, to be told apart no longer once the server has it.
        var sending: Set<LampExactID> = []
    }

    private struct MixedWritings: Sendable {
        let asWritten: Bool
        let digest: String
        let apart: Set<LampExactID>
        /// What was asked of the server's file, and what it held.
        let asked: Set<LampExactID>
        let rows: [LampExactID: LampPersonalWritingFile.Row]
        let held: [LampWritingPictureFault]
        let passedOn: [LampWritingPictureFault]
        let unsent: Set<LampExactID>
        let waits: Bool
    }

    private struct ServerWritingRows {
        let revision: String
        var asked: Set<LampExactID>
        var rows: [LampExactID: LampPersonalWritingFile.Row]
    }

    func serverWritingRows(
        _ key: String, revision: String, for ids: Set<LampExactID>
    ) -> [LampExactID: LampPersonalWritingFile.Row]? {
        guard let known = serverWritingRows[key], known.asked.isSuperset(of: ids),
              LampSyncConditionalWrite.namesSameRevision(known.revision, revision) else { return nil }
        return known.rows.filter { ids.contains($0.key) }
    }

    func noteServerWritingRows(
        _ rows: [LampExactID: LampPersonalWritingFile.Row], asked: Set<LampExactID>, _ key: String, revision: String
    ) {
        serverWritingRows[key] = ServerWritingRows(revision: revision, asked: asked, rows: rows)
    }

    struct SyncWritings: Sendable {
        let bytes: Data
        /// The writings whose words here are not in the file.
        var held: [LampWritingPictureFault] = []
        /// Those with such a link whose words here are the server's own.
        var passedOn: [LampWritingPictureFault] = []
        /// Any not in the file as saved here: `held`, those another device
        /// deleted or saved later, and any saved again with the same words.
        var unsent: Set<LampExactID> = []
        /// Whether any of those has other words here than the server has.
        var waits = false
    }

    /// A writings file for sync, `editableID` nil for My Writing.
    ///
    /// Devices on earlier versions stop syncing at a row with a picture link
    /// or list they can't resolve. So a writing with one doesn't go out: the
    /// file repeats the server's own row for it, or leaves it out where the
    /// server has none. That row carries its own earlier time, so it never
    /// replaces a later save, here or anywhere, and a row missing from the
    /// file is no deletion. A row that came from the server this way goes
    /// back as it came. Mending the link or the picture arriving changes
    /// this file, which sends the writing.
    ///
    /// `serverRows` reads the copy of the file this export is to replace.
    /// With `asWritten` the words go out whatever their links, and only a
    /// writing whose picture list can't be read is held.
    ///
    /// Words held back are recorded (`LampWaitingWritings`) until
    /// `noteWritingsOnServer` finds them sent. One another device has since
    /// deleted, or saved later, is held back however sound its links are.
    func writingsForSync(
        editableID: String?, publishedID: String, asWritten: Bool,
        serverRows: (Set<LampExactID>) async throws -> [LampExactID: LampPersonalWritingFile.Row]
    ) async throws -> SyncWritings {
        let key: String, stamp: Int64, rowID: Int64?, media: String
        // Read beside the stamp, with nothing awaited between.
        let waited = try waitingWritings(inModule: editableID ?? LampPersonalModule.writing.id)
        var pending: Set<LampExactID> = []
        if let editableID {
            let found = try editableArchiveStamp(id: editableID)
            guard let ids = found.writingIDs else {
                return SyncWritings(bytes: try await editableModuleArchive(id: editableID))
            }
            (key, stamp, rowID) = ("editable:\(editableID)", found.revision, found.rowID)
            media = devotionalMediaFingerprint(writingIDs: ids)
            pending = found.pending
        } else {
            (key, stamp, rowID) = (
                "\(LampPersonalItemKind.devotional.rawValue):\(publishedID)", try personalTableRevision(.devotional), nil
            )
            media = devotionalMediaFingerprint()
        }
        let known = personalArchives[key].flatMap {
            $0.mixed?.asWritten == asWritten && $0.mixed?.apart == waited.apart
                && $0.stamp == stamp && $0.media == media && $0.moduleRowID == rowID ? $0 : nil
        }
        if let known, let mixed = known.mixed {
            let rows = mixed.asked.isEmpty ? [:] : try await serverRows(mixed.asked)
            if rows == mixed.rows {
                personalArchives[key]?.editable?.pending.formUnion(pending)
                return SyncWritings(bytes: known.bytes, held: mixed.held, passedOn: mixed.passedOn, unsent: mixed.unsent, waits: mixed.waits)
            }
        } else if waited.apart.isEmpty {
            do {
                let bytes = if let editableID { try await editableModuleArchive(id: editableID) }
                    else { try await personalArchive(.writing, moduleID: publishedID) }
                if personalArchives[key]?.stamp == stamp { personalArchives[key]?.sending = waited.ids }
                return SyncWritings(bytes: bytes)
            } catch {
                // Whatever is wrong with the file as a whole is met again below.
                try Task.checkCancellation()
            }
        }

        let generation = personalArchiveGeneration
        let module: LampEditableModule?
        let writings: [LampDevotional]
        if let editableID {
            let contents = try editableContents(id: editableID, forSync: true)
            guard case .writings(let items) = contents.1 else { throw LampLibraryError.reservedModuleIdentifier(editableID) }
            (module, writings, pending) = (contents.0, items, contents.2)
        } else {
            (module, writings) = (nil, try personalDevotionals())
        }
        let root = rootURL
        let prepared = await Task.detached(priority: .utility) {
            writings.map { writing -> (row: LampPersonalWritingFile.Row?, fault: LampWritingPictureFault?) in
                let staysHere = waited.apart.contains(LampExactID(writing.id))
                do {
                    let row = try LampPersonalWritingFile.row(for: writing, moduleID: publishedID, normalizingMediaIn: root)
                    return (staysHere ? nil : row, nil)
                } catch {
                    let fault = LampWritingPictureFault(writing, error: error, mediaRootURL: root)
                    return (asWritten && !staysHere
                        ? try? LampPersonalWritingFile.rowAsWritten(for: writing, moduleID: publishedID) : nil, fault)
                }
            }
        }.value
        let asked = Set(zip(writings, prepared).filter { $0.1.row == nil }.map { LampExactID($0.0.id) })
        let server = asked.isEmpty ? [:] : try await serverRows(asked)

        var rows: [LampPersonalWritingFile.Row] = []
        var versions: [(key: String, second: Int)] = []
        var held: [LampWritingPictureFault] = [], passedOn: [LampWritingPictureFault] = []
        var unsent = Set<LampExactID>(), waits = Set<LampExactID>(), sentBefore = Set<LampExactID>()
        for (writing, own) in zip(writings, prepared) {
            let second = writing.lastModified.map { Int($0.timeIntervalSince1970) }, id = LampExactID(writing.id)
            var agreed = true
            if let row = own.row {
                rows.append(row)
            } else {
                let theirs = server[id]
                if let theirs { rows.append(theirs) }
                let sameWords = theirs.map { Self.saysTheSame(writing, as: $0) } ?? false
                agreed = sameWords && theirs?.lastModified == second
                if !agreed { unsent.insert(id) }
                if sameWords { sentBefore.insert(id) } else { waits.insert(id) }
                if var fault = own.fault {
                    if sameWords {
                        passedOn.append(fault)
                    } else {
                        fault.onServer = theirs.map { ($0.lastModified ?? 0) < second ?? 0 ? .earlier : .later } ?? LampWritingPictureFault.ServerCopy.none
                        held.append(fault)
                    }
                }
            }
            // A version the server never took must still be rescued if
            // another device deletes the module.
            if agreed, let second { versions.append((writing.id, second)) }
        }
        let file = rows, sent = versions, waiting = pending
        personalArchiveCompiles += 1
        let (bytes, digest) = try await Task.detached(priority: .utility) {
            let bytes = if let module {
                try LampPersonalFile.archive(module, entrySchema: LampPersonalWritingFile.schema) { db in
                    for row in file { try LampPersonalWritingFile.write(row, into: db) }
                }
            } else {
                try LampPersonalWritingFile.archive(rows: file, moduleID: publishedID)
            }
            return (bytes, LampSyncContentRevision.digest(for: bytes))
        }.value
        // Whatever else changed meanwhile, the caller hears that these wait.
        let isCurrent = generation == personalArchiveGeneration
        try noteWaitingWritings(
            waits.subtracting(waited.ids), noLonger: isCurrent ? sentBefore.intersection(waited.ids) : []
        )
        if isCurrent {
            personalArchives[key] = PersonalArchive(
                stamp: stamp, media: media, bytes: bytes, moduleRowID: rowID,
                editable: editableID == nil ? nil : EditableExport(digest: digest, versions: sent, pending: waiting),
                mixed: MixedWritings(
                    asWritten: asWritten, digest: digest, apart: waited.apart, asked: asked, rows: server,
                    held: held, passedOn: passedOn, unsent: unsent, waits: !waits.isEmpty
                ),
                sending: waited.ids.subtracting(waits)
            )
        }
        return SyncWritings(bytes: bytes, held: held, passedOn: passedOn, unsent: unsent, waits: !waits.isEmpty)
    }

    private func waitingWritings(inModule moduleID: String) throws -> LampWaitingWritings.Held {
        try openUserDatabase().read { try LampWaitingWritings.held($0, inModule: moduleID) }
    }

    private func noteWaitingWritings(_ ids: Set<LampExactID>, noLonger others: Set<LampExactID>) throws {
        guard !ids.isEmpty || !others.isEmpty else { return }
        try openUserDatabase().write { db in
            try LampWaitingWritings.add(db, ids)
            try endWaiting(db, others)
        }
    }

    /// Ends the wait of words the server the pass is at now has.
    ///
    /// Another server still hasn't, and can hold a deletion made after they
    /// were saved, by someone who never saw them. Nothing here would say so
    /// once the wait is over, and that deletion would take them from every
    /// device. So where more servers than one are listed, they count as saved
    /// now. A writing deleted here meanwhile waits for nothing, and stays
    /// deleted.
    private func endWaiting(_ db: Database, _ ids: some Sequence<LampExactID>) throws {
        let ids = try ids.filter { try LampWaitingWritings.holds(db, $0.string) }
        guard !ids.isEmpty else { return }
        if try LampSyncServersMet(db).servers.count > 1 {
            for id in ids { try Self.recordPresence(db, .devotional, id.string) }
        }
        try LampWaitingWritings.end(db, ids)
    }

    /// Whether the server's row has these words.
    private static func saysTheSame(_ writing: LampDevotional, as row: LampPersonalWritingFile.Row) -> Bool {
        compareWriting(writing, LampPersonalWritingFile.writing(from: row)).sameContent
    }

    /// Told that the server holds the last file made for sync here, if
    /// `digest` is that file's: its waiting words that went have arrived
    /// (`allSent`), and the rows it repeated can be repeated again without
    /// reading the server's copy at `revision`.
    func noteWritingsOnServer(
        editableID: String?, publishedID: String, digest: String, allSent: Bool, revision: String?, under serverKey: String
    ) throws {
        let key = editableID.map { "editable:\($0)" } ?? "\(LampPersonalItemKind.devotional.rawValue):\(publishedID)"
        guard let archive = personalArchives[key], archive.mixed != nil || !archive.sending.isEmpty,
              archive.mixed?.digest ?? LampSyncContentRevision.digest(for: archive.bytes) == digest else { return }
        if let mixed = archive.mixed, let revision {
            noteServerWritingRows(mixed.rows, asked: mixed.asked, serverKey, revision: revision)
        }
        guard allSent, !archive.sending.isEmpty else { return }
        let sent = archive.sending
        try openUserDatabase().write { try endWaiting($0, sent) }
        personalArchives[key]?.sending = []
    }

    /// Whether sync has held this writing's words back and the server doesn't
    /// have them yet. One short read, for a status shown over and over, and
    /// right after a relaunch too. It says nothing of words saved since the
    /// last pass, as `isWritingUnsent` does.
    public func isWritingWaiting(_ id: String, inModule moduleID: String) throws -> Bool {
        try openUserDatabase().read { db in
            try LampWaitingWritings.holds(db, id) && LampExactID.same(Self.writingOwner(db, id: id), moduleID)
        }
    }

    /// Whether a writing's words here have still to reach the server, whose
    /// copy of the module was last agreed as `agreedDigest`. The others in
    /// the module don't count where the last file sync made is still current.
    /// Until a pass has made one, a module with a writing that can't go out
    /// says yes for each.
    public func isWritingUnsent(_ id: String, inModule moduleID: String, agreedDigest: String?) async throws -> Bool {
        let editableID = try editableModule(id: moduleID) == nil ? nil : moduleID
        let published = editableID ?? LampSyncLibrarySide.remoteWritingModuleID
        let key = editableID.map { "editable:\($0)" } ?? "\(LampPersonalItemKind.devotional.rawValue):\(published)"
        let stamp = if let editableID { try editableArchiveStamp(id: editableID).revision }
            else { try personalTableRevision(.devotional) }
        if let archive = personalArchives[key], let mixed = archive.mixed, archive.stamp == stamp {
            return mixed.unsent.contains(LampExactID(id)) || mixed.digest != agreedDigest
        }
        if try await openUserDatabase().read({ try LampWaitingWritings.holds($0, id) }) { return true }
        let bytes = if let editableID { try? await editableModuleArchive(id: editableID) }
            else { try? await personalArchive(.writing, moduleID: published) }
        return bytes.map { LampSyncContentRevision.digest(for: $0) != agreedDigest } ?? true
    }

    /// How many times rows of one kind have changed in this library, as the
    /// database counts them (`personalRevisionsSchema`).
    ///
    /// Per kind rather than one number for the library, because a pass runs
    /// *because* something personal changed: keyed on a library-wide count a
    /// cache would miss on every pass it was meant to spare, and one
    /// writing's autosave would still recompile the notes.
    func personalTableRevision(_ kind: LampPersonalItemKind) throws -> Int64 {
        let queue = try openUserDatabase()
        return try queue.read { db in
            try Int64.fetchOne(
                db,
                sql: "SELECT revision FROM personal_revisions WHERE kind = ?",
                arguments: [kind.rawValue]
            ) ?? 0
        }
    }

    /// The writing media this device holds, by path and modification time.
    ///
    /// The archive carries no picture's bytes, so this is not about content:
    /// it is that the archive **refuses the whole collection** when a picture
    /// a writing names is missing here, and that refusal has to survive
    /// caching. A picture arriving or going changes this fingerprint even
    /// when no row moved — which is exactly the case the row stamp cannot
    /// see, since a picture can arrive by sync on its own.
    ///
    /// The collection walks the whole tree. For an editable module, check
    /// just its owners' folders. Both read file metadata only.
    private func devotionalMediaFingerprint(writingIDs: [String]? = nil) -> String {
        let folders: [URL]
        if let writingIDs {
            folders = writingIDs.compactMap {
                LampPortableDevotionalMedia.folderURL(rootURL: rootURL, scope: .devotional, ownerID: $0)
            }
        } else {
            folders = [rootURL.appendingPathComponent("Media", isDirectory: true)
                .appendingPathComponent(LampMediaScope.devotional.folder, isDirectory: true)]
        }
        // Hidden names included, because the archive requires them like any
        // other: a picture stored from a source called `.photo.png` is kept
        // as `.photo-xxxxxxxx.png`, and a fingerprint that skipped it would
        // serve bytes for a collection that is in fact refused.
        var lines: [String] = []
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        for folder in folders where fileManager.fileExists(atPath: folder.path) {
            guard let walker = fileManager.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { continue }
            for case let url as URL in walker {
                guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
                let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                lines.append("\(url.path):\(Int64(modified * 1_000))")
            }
        }
        return LampSyncContentRevision.digest(
            for: Data(lines.sorted().joined(separator: "\n").utf8)
        )
    }

    /// Compiled once per change rather than once per pass, which is what a
    /// pass used to ask for: `Documentation/decisions/0002`.
    ///
    /// Compiling means a temp database, every row inserted, `ANALYZE`,
    /// `VACUUM`, zlib and a verify — 1.7 s at a thousand writings, measured,
    /// and thirty times what reading the same rows costs. A pass runs
    /// whenever anything personal changed, so an autosave while someone
    /// writes had every collection recompiled every six to ten seconds, this
    /// actor held for all of it and the reader's next chapter behind it.
    ///
    /// The bytes are deterministic, so a cached archive is the archive. What
    /// the cache is keyed on is the whole question — see `personalItemStamp`
    /// for why the key is one kind's stamp rather than this device's, and
    /// `devotionalMediaFingerprint` for the other input.
    ///
    /// The stamp is read **before** the rows, never after: a write landing
    /// between the two then leaves the cache keyed on a stamp older than its
    /// bytes, which costs one needless compile next pass. Keyed on a stamp
    /// taken afterwards, the same write would be cached as though it were
    /// already in the file and never published at all.
    public func personalArchive(
        _ module: LampPersonalModule, moduleID: String
    ) async throws -> Data {
        switch module {
        case .notes:
            let key = "\(LampPersonalItemKind.note.rawValue):\(moduleID)"
            let stamp = try personalTableRevision(.note)
            if let held = personalArchives[key], held.stamp == stamp, held.media == nil {
                return held.bytes
            }
            let notes = try allPersonalNotes()
            let generation = personalArchiveGeneration
            personalArchiveCompiles += 1
            // Off the actor: the rows are in hand and the compile touches
            // nothing of this library's. `FileManager.default` rather than
            // this library's, which no caller has ever supplied and which
            // Foundation will not let cross an isolation boundary.
            let bytes = try await Task.detached(priority: .utility) {
                try LampPersonalNotesFile.archive(notes, moduleID: moduleID)
            }.value
            if generation == personalArchiveGeneration {
                personalArchives[key] = PersonalArchive(stamp: stamp, media: nil, bytes: bytes)
            }
            return bytes
        case .writing:
            let key = "\(LampPersonalItemKind.devotional.rawValue):\(moduleID)"
            let stamp = try personalTableRevision(.devotional)
            let media = devotionalMediaFingerprint()
            if let held = personalArchives[key], held.mixed == nil, held.stamp == stamp, held.media == media {
                return held.bytes
            }
            // Normalised as it goes out, which the old route did afterwards
            // by rewriting the published file: a plain-text wrapper
            // unwrapped to the Markdown the other app reads, the media that
            // Markdown names gathered beside what the writing already
            // listed, and the whole file refused if a picture it refers to
            // is not on this device.
            let writings = try personalDevotionals()
            let root = rootURL
            let generation = personalArchiveGeneration
            personalArchiveCompiles += 1
            let bytes = try await Task.detached(priority: .utility) {
                try LampPersonalWritingFile.archive(
                    writings, moduleID: moduleID, normalizingMediaIn: root
                )
            }.value
            if generation == personalArchiveGeneration {
                personalArchives[key] = PersonalArchive(stamp: stamp, media: media, bytes: bytes)
            }
            return bytes
        case .highlights:
            // There is no such file. Notes and writings travel as the whole
            // collection in one archive; highlights travel as **one file
            // per set**, built by `personalHighlightsDocument` and compiled.
            // This branch was written as though they were alike and sent a
            // highlights database through the notes adapter, which updates
            // `note_entries` — a table it does not have. It threw
            // "could not prepare personal content", which says nothing
            // about the real mistake, and it threw every time. Said plainly
            // instead, and nothing calls it: found by a Codex review.
            throw LampLibraryError.invalidPersonalContent(
                """
                \(LampPersonalModule.highlights.name) is not published as one \
                archive. Each set travels as its own file: build it with \
                personalHighlightsDocument(translationID:moduleID:name:setID:).
                """
            )
        }
    }

    /// The exported archive, for a test that compares it with the published
    /// one. Not a way to publish: `personalArchive(_:moduleID:)` is.
    func exportedPersonalArchiveForTesting(_ module: LampPersonalModule) throws -> Data {
        try personalModuleArchive(for: module)
    }

    private func personalModuleArchive(for module: LampPersonalModule) throws -> Data {
        switch module {
        case .writing:
            // The whole file is `LampPersonalWritingFile`'s, container and
            // all: the rows are not the only thing in the bytes, and a
            // second app that reproduced the rows alone would publish a
            // different file from the same writings.
            return try LampPersonalWritingFile.archive(
                try personalDevotionals(), fileManager: fileManager
            )
        case .notes:
            return try LampPersonalNotesFile.archive(
                try allPersonalNotes(), fileManager: fileManager
            )
        case .highlights:
            return try highlightsArchive()
        }
    }

    /// Still written here: highlights are the last of the three to move, and
    /// move behind the ruling that they merge as a per-highlight union.
    private func highlightsArchive() throws -> Data {
        let databaseURL = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-personal-export-\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        defer {
            try? fileManager.removeItem(at: databaseURL)
            try? fileManager.removeItem(atPath: databaseURL.path + "-shm")
            try? fileManager.removeItem(atPath: databaseURL.path + "-wal")
        }
        try createPersonalHighlightsDatabase(at: databaseURL)
        guard let compressedData = try? LampPublishedSQLite.pack(databaseAt: databaseURL) else {
            throw LampLibraryError.invalidPersonalContent(
                "Lamp Bible could not create the portable \(LampPersonalModule.highlights.name) archive."
            )
        }
        return compressedData
    }

    private func createPersonalHighlightsDatabase(at databaseURL: URL) throws {
        let sourceQueue = try openUserDatabase()
        let export = try sourceQueue.read { db -> (
            sets: [LampHighlightSet],
            highlights: [LampVerseHighlight],
            themes: [LampHighlightTheme]
        ) in
            let sets = try Row.fetchAll(db, sql: """
                SELECT * FROM highlight_sets ORDER BY name COLLATE NOCASE, created, id
                """).map(makeHighlightSet)
            // Every query here needs a total order: sync compares this export's
            // bytes with the last one uploaded (`anUnchangedLibraryExportsTheSameBytes`).
            // Highlights tied on the rest come back in `id` order with or without
            // `h.id`, since `id` is the rowid and can't move without changing
            // what is exported. Themes are already total: their sort covers the
            // (set_id, color, style) primary key.
            let highlights = try Row.fetchAll(db, sql: """
                SELECT h.id, h.set_id, s.translation_id, h.ref,
                       h.sc, h.ec, h.style, h.color
                FROM highlights h JOIN highlight_sets s ON s.id = h.set_id
                ORDER BY h.set_id, h.ref, h.sc, h.ec, h.id
                """).map(makeVerseHighlight)
            let themes = try Row.fetchAll(db, sql: """
                SELECT set_id, color, style, name, description
                FROM highlight_themes ORDER BY set_id, name, color, style
                """).compactMap(makeHighlightTheme)
            return (sets, highlights, themes)
        }

        try createPersonalExportDatabase(
            at: databaseURL,
            module: .highlights,
            schema: """
                CREATE TABLE module_meta (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
                    author TEXT, version TEXT, is_editable INTEGER NOT NULL DEFAULT 1
                );
                CREATE TABLE highlight_sets (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
                    translation_id TEXT NOT NULL, created INTEGER NOT NULL,
                    last_modified INTEGER NOT NULL
                );
                CREATE TABLE highlights (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    set_id TEXT NOT NULL REFERENCES highlight_sets(id) ON DELETE CASCADE,
                    ref INTEGER NOT NULL, sc INTEGER NOT NULL, ec INTEGER NOT NULL,
                    style INTEGER NOT NULL, color TEXT
                );
                CREATE INDEX idx_highlights_set_ref ON highlights(set_id, ref, sc);
                CREATE TABLE highlight_themes (
                    set_id TEXT NOT NULL REFERENCES highlight_sets(id) ON DELETE CASCADE,
                    color TEXT NOT NULL, style INTEGER NOT NULL, name TEXT NOT NULL,
                    description TEXT, PRIMARY KEY (set_id, color, style)
                );
                """
        ) { db in
            try db.execute(sql: """
                INSERT INTO module_meta (id, name, version, is_editable)
                VALUES (?, ?, ?, 1)
                """, arguments: [
                    LampPersonalModule.highlights.id,
                    LampPersonalModule.highlights.name,
                    LampModuleCompiler.formatVersion,
                ])
            for set in export.sets {
                try db.execute(sql: """
                    INSERT INTO highlight_sets (
                        id, name, description, translation_id, created, last_modified
                    ) VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        set.id,
                        set.name,
                        set.description,
                        LampTranslationID.original(set.translationID),
                        Int(set.created.timeIntervalSince1970),
                        Int(set.lastModified.timeIntervalSince1970),
                    ])
            }
            for highlight in export.highlights {
                try db.execute(sql: """
                    INSERT INTO highlights (id, set_id, ref, sc, ec, style, color)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        highlight.id,
                        highlight.setID,
                        highlight.reference,
                        highlight.startOffset,
                        highlight.endOffset,
                        highlight.style.rawValue,
                        highlight.color,
                    ])
            }
            for theme in export.themes {
                try db.execute(sql: """
                    INSERT INTO highlight_themes (set_id, color, style, name, description)
                    VALUES (?, ?, ?, ?, ?)
                    """, arguments: [
                        theme.setID,
                        theme.color,
                        theme.style.rawValue,
                        theme.name,
                        theme.description,
                    ])
            }
        }
    }

    private func createPersonalExportDatabase(
        at databaseURL: URL,
        module: LampPersonalModule,
        schema: String,
        populate: (Database) throws -> Void
    ) throws {
        var configuration = Configuration()
        configuration.label = "LampCore.PersonalModuleExport"
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: """
                CREATE TABLE module_format (
                    format_version TEXT NOT NULL,
                    module_type TEXT NOT NULL,
                    module_id TEXT NOT NULL
                )
                """)
            try db.execute(
                sql: """
                    INSERT INTO module_format (format_version, module_type, module_id)
                    VALUES (?, ?, ?)
                    """,
                arguments: [
                    LampModuleCompiler.formatVersion,
                    module.kind.rawValue,
                    module.id,
                ]
            )
            try db.execute(sql: schema)
            try populate(db)
            try db.execute(sql: "ANALYZE")
            try db.execute(sql: "VACUUM")
        }
        let integrityResults = try queue.read { db in
            try String.fetchAll(db, sql: "PRAGMA quick_check")
        }
        guard integrityResults == ["ok"] else {
            throw LampLibraryError.integrityCheckFailed(integrityResults.joined(separator: "; "))
        }
    }

    private func jsonFragmentString(_ value: Any?) throws -> String? {
        guard let value else { return nil }
        let data = try JSONSerialization.data(
            withJSONObject: value,
            options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self)
    }

    private func markdownHeading(_ value: String, fallback: String) -> String {
        markdownValue(value)?.replacingOccurrences(of: "#", with: "\\#") ?? fallback
    }

    private func markdownValue(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    /// The key hashes the ID alone, so only one local module can hold an ID
    /// across all kinds. Installation refuses to replace a module of a
    /// different kind when it can read the existing one's kind (when both its
    /// database and archive are unreadable it installs anyway, to allow
    /// recovery). A bundled module of another kind can share the ID because
    /// it lives in the bundle's own database; `databaseURL(moduleID:)` then
    /// opens the local one, while readers that go by kind (a dictionary's
    /// lookup, the installed list) keep the bundled one of their kind.
    private nonisolated func storageKey(for moduleID: String) -> String {
        SHA256.hash(data: Data(moduleID.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func makeBook(_ row: Row) -> LampTranslationBook {
        LampTranslationBook(
            id: row["id"],
            osisID: row["book_id"],
            name: row["name"],
            testament: row["testament"],
            chapterCount: row["chapter_count"]
        )
    }

    private func makeVerse(_ row: Row) -> LampVerse {
        let paragraph: Int? = row["paragraph"]
        let text: String = row["text"]
        let annotationsJSON: String? = row["annotations_json"]
        let footnotesJSON: String? = row["footnotes_json"]
        let footnoteReferencesJSON: String? = row["footnote_refs_json"]
        let poetryJSON: String? = row["poetry_json"]
        return LampVerse(
            id: row["id"],
            number: row["number"],
            text: text,
            beginsParagraph: paragraph == 1,
            annotations: Self.verseAnnotations(from: annotationsJSON, verseText: text),
            hasFootnotes: hasJSONArrayEntries(footnotesJSON)
                || hasJSONArrayEntries(footnoteReferencesJSON),
            poetry: versePoetry(from: poetryJSON, text: text),
            // Whether any reads, so a verse that says it has some has one
            // to draw; the translation is the passages', not asked here.
            hasCrossReferences: !Self.verseCrossReferences(
                from: Self.storedCrossReferences(row["cross_references_json"]),
                verseText: text,
                translationID: ""
            ).isEmpty
        )
    }

    /// A verse's footnotes, their marks and its cross-references, from a row
    /// that selects `text`, `footnotes_json`, `footnote_refs_json` and
    /// `cross_references_json`: the columns as stored, read by
    /// `verseApparatus`, the cross-references only where they are text.
    private func makeVerseApparatus(_ row: Row, reference: Int, translationID: String) -> LampVerseApparatus {
        Self.verseApparatus(
            footnotesJSON: row["footnotes_json"],
            footnoteRefsJSON: row["footnote_refs_json"],
            crossReferencesJSON: Self.storedCrossReferences(row["cross_references_json"]),
            verseText: row["text"],
            translationID: translationID,
            reference: reference
        )
    }

    /// A verse's footnotes, their marks and its cross-references from its
    /// stored `footnotes_json`, `footnote_refs_json` and
    /// `cross_references_json` texts: the one reading, for `verseStudyData`,
    /// `chapterApparatus` and a reader of a database the library doesn't
    /// open, the phone's (`LampVerseApparatus.decode`). A value that is
    /// missing or does not read is none, and so is any entry in one that
    /// does not; nothing here traps. Each cross-reference's passages carry
    /// `translationID`.
    ///
    /// A footnote no mark names is given one at the verse's end (its text's
    /// length in code points), after the marks stored, in the notes' order,
    /// so a reader draws every note: a source that gives notes without
    /// marks (the bundled KJV, 5,844 verses) has them placed. A stored mark
    /// is kept as it is, one naming no note among them.
    static func verseApparatus(
        footnotesJSON: String?,
        footnoteRefsJSON: String?,
        crossReferencesJSON: String?,
        verseText: String,
        translationID: String,
        reference: Int
    ) -> LampVerseApparatus {
        let footnotes = verseFootnotes(from: footnotesJSON)
        var marks = verseFootnoteReferences(from: footnoteRefsJSON)
        var marked = Set(marks.map(\.footnoteID))
        let end = verseText.unicodeScalars.count
        for footnote in footnotes where marked.insert(footnote.id).inserted {
            marks.append(LampVerseFootnoteReference(footnoteID: footnote.id, offset: end))
        }
        return LampVerseApparatus(
            translationID: translationID,
            reference: reference,
            footnotes: footnotes,
            footnoteReferences: marks,
            crossReferences: verseCrossReferences(
                from: crossReferencesJSON,
                verseText: verseText,
                translationID: translationID
            )
        )
    }

    /// A verse's `cross_references_json` only where it is stored as text.
    /// Anything else, a BLOB of UTF-8 JSON among them, is none: a typed
    /// `String?` read traps on an integer and decodes a BLOB. As
    /// `storedHeadingKind` reads a heading's kind.
    static func storedCrossReferences(_ value: DatabaseValue) -> String? {
        if case .string(let text) = value.storage { return text }
        return nil
    }

    private func makeHeading(_ row: Row) -> LampHeading {
        LampHeading(
            id: row["id"],
            beforeVerse: row["before_verse"],
            level: row["level"],
            text: row["text"],
            rawKind: Self.storedHeadingKind(row["kind"])
        )
    }

    /// A heading's kind only where it is stored as text. Anything else,
    /// a BLOB of UTF-8 among them, is none, and so a section: a typed
    /// `String?` read traps on an integer and decodes a BLOB. Found by Codex.
    static func storedHeadingKind(_ value: DatabaseValue) -> String? {
        if case .string(let text) = value.storage { return text }
        return nil
    }

    /// A dictionary entry's senses from its `senses_json`. Static, so a
    /// reader of a database the library doesn't open, the phone's bundled
    /// dictionaries, reads them the same way: `LampDictionarySense.senses(fromJSON:)`.
    static func dictionarySenses(from json: String?) -> [LampDictionarySense] {
        guard let json,
              let data = json.data(using: .utf8),
              let values = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return dictionarySenses(in: values, depth: 0)
    }

    /// How deep a sense outline is read (`LampLexiconOutline`).
    static let deepestDictionarySense = LampLexiconOutline.deepestLevel

    /// `values` as senses at `depth`, each with the senses under it. A sense
    /// is read from its own fields: its `senses` are taken out before its
    /// links, styles and notes are, which walk every value they are given and
    /// so made a child's links its parent's.
    private static func dictionarySenses(in values: [Any], depth: Int) -> [LampDictionarySense] {
        values.compactMap { value in
            guard var object = value as? [String: Any] else { return nil }
            let childValues = object.removeValue(forKey: "senses") as? [Any] ?? []
            let children = depth + 1 < deepestDictionarySense
                ? dictionarySenses(in: childValues, depth: depth + 1) : []
            // The compiler drops a null for a top-level sense's other
            // spelling but keeps a child as written. Found by Codex.
            func field(_ keys: String...) -> Any? { LampDictionaryStyles.field(keys, in: object) }
            let references = Self.dictionaryReferences(from: object)
            return LampDictionarySense(
                id: LampModuleText.stringValue(object["id"]),
                label: LampModuleText.stringValue(object["label"]),
                partOfSpeech: LampModuleText.plainText(from: field("partOfSpeech", "part_of_speech")),
                gloss: LampModuleText.plainText(from: object["gloss"]),
                shortDefinition: LampModuleText.plainText(from: field("shortDefinition", "short_definition")),
                definition: LampModuleText.plainText(from: field("definition", "def")),
                derivation: LampModuleText.plainText(from: object["derivation"]),
                usage: LampModuleText.plainText(from: object["usage"]),
                scriptureLinks: Self.dictionaryScriptureLinks(from: object, references: references),
                dictionaryLinks: Self.dictionaryEntryLinks(from: object),
                styles: LampDictionaryStyles.styles(in: object),
                septuagintHebrew: LampSeptuagintHebrew.list(from: field("septuagintHebrew", "septuagint_hebrew")),
                subMeanings: (object["subMeanings"] as? [Any])?.compactMap {
                    ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty } ?? [],
                references: references,
                louwNida: LampModuleText.plainText(from: object["louwNida"]),
                domain: LampModuleText.plainText(from: object["domain"]),
                subdomain: LampModuleText.plainText(from: object["subdomain"]),
                children: children
            )
        }
    }

    /// Dictionary senses can link scripture in two complementary ways: inline
    /// annotated text and an explicit `references` collection. Preserve both so
    /// clients can make inline labels interactive and append references that do
    /// not occur verbatim in the prose.
    /// `references` is the sense's own, read once by the caller.
    private static func dictionaryScriptureLinks(
        from sense: [String: Any], references: [LampScriptureLink]
    ) -> [LampScriptureLink] {
        var links: [LampScriptureLink] = []
        walkLinks(of: sense) { value, field, placing in
            Self.collectScriptureLinks(from: value, lexicon: true, field: field, placing: placing, into: &links)
        }

        // The same passage however its end is written: a verse's own end
        // given, or none. Found by Codex. Looked up in a set, since a
        // common word files thousands of verses.
        struct Passage: Hashable { let start: Int, end: Int }
        func passage(_ link: LampScriptureLink) -> Passage {
            Passage(start: link.startReference, end: link.endReference ?? link.startReference)
        }
        var linked = Set(links.map(passage))
        for reference in references where linked.insert(passage(reference)).inserted {
            links.append(reference)
        }

        var seen = Set<String>()
        return links.filter { seen.insert($0.id).inserted }
    }

    /// The passages a sense's `references` files under it, in the order
    /// written, cited in its text or not.
    private static func dictionaryReferences(from sense: [String: Any]) -> [LampScriptureLink] {
        (sense["references"] as? [Any] ?? []).compactMap { value in
            guard let reference = value as? [String: Any],
                  let startReference = LampModuleText.integerValue(reference["sv"]) else { return nil }
            return LampScriptureLink(
                text: LampModuleText.stringValue(reference["label"] ?? reference["text"]),
                startReference: startReference,
                endReference: LampModuleText.integerValue(reference["ev"])
            )
        }
    }

    /// Extracts annotated links to other lexicon entries. Strong's source data
    /// places these primarily in annotated derivation fields, but walking the
    /// complete sense also supports links embedded in definitions and usage notes.
    private static func dictionaryEntryLinks(from sense: [String: Any]) -> [LampDictionaryLink] {
        var links: [LampDictionaryLink] = []
        walkLinks(of: sense) { value, field, placing in
            Self.collectDictionaryEntryLinks(from: value, field: field, placing: placing, into: &links)
        }
        var seen = Set<String>()
        return links.filter { seen.insert($0.id).inserted }
    }

    /// Hands each part of a lexicon sense to `collect`, a scripture link's
    /// or an entry link's, with the field it is in and where in that field's
    /// shown text, so both are placed alike. Each text field is read as it
    /// is shown, under the spelling its text is read from; a spelling not
    /// shown is not read, so no link points into words no one sees. Found by
    /// Codex. Then any other key, as before, placed nowhere.
    private static func walkLinks(
        of sense: [String: Any],
        _ collect: (Any, LampDictionaryStyle.Field?, (shown: [Unicode.Scalar], offset: Int)?) -> Void
    ) {
        var fieldKeys: Set<String> = []
        // A legacy sense may carry annotations beside its fields, read with
        // its text as the old walk read them, with no field or place. Found
        // by Codex.
        if sense["annotations"] != nil {
            collect(sense.filter { $0.key == "annotations" || $0.key == "text" }, nil, nil)
            fieldKeys.formUnion(["annotations", "text"])
        }
        for (field, keys) in LampDictionaryStyles.fieldKeys {
            fieldKeys.formUnion(keys)
            guard let value = LampDictionaryStyles.field(keys, in: sense) else { continue }
            // A field that shows nothing still gives its links, placed
            // nowhere. Found by Codex.
            guard let shown = LampModuleText.plainText(from: value).map({ Array($0.unicodeScalars) }) else {
                collect(value, field, nil)
                continue
            }
            // Each annotated text at its distance into what is shown, a list
            // at any depth joined by a blank line as `LampModuleText` shows
            // it; anything else the field holds gives its links placed
            // nowhere, as does a blank paragraph. Found by Codex. That
            // includes a legacy wrapper, an annotated text under `content`
            // or the like: placement covers the shapes the lexicon schema
            // writes, and a reader finds an unplaced link by its words, as
            // it did before there were places.
            func walk(_ value: Any, at offset: Int) {
                if let values = value as? [Any] {
                    var offset = offset
                    for element in values {
                        walk(element, at: offset)
                        if let text = LampModuleText.plainText(from: element) { offset += text.unicodeScalars.count + 2 }
                    }
                } else if value is [String: Any] {
                    collect(value, field, (shown, offset))
                }
            }
            walk(value, at: 0)
        }
        for key in sense.keys.sorted() where !fieldKeys.contains(key) {
            collect(sense[key]!, nil, nil)
        }
    }

    /// An entry link is told its field and its place as a scripture link
    /// is, so a reader need not look for its words. Asked for by the Mac.
    private static func collectDictionaryEntryLinks(
        from value: Any,
        field: LampDictionaryStyle.Field? = nil,
        placing: (shown: [Unicode.Scalar], offset: Int)? = nil,
        into links: inout [LampDictionaryLink]
    ) {
        if let values = value as? [Any] {
            for value in values {
                Self.collectDictionaryEntryLinks(from: value, field: field, into: &links)
            }
            return
        }
        guard let object = value as? [String: Any] else { return }

        let parentText = LampModuleText.stringValue(object["text"])
        var parentOffsets: ScalarOffsets?
        let paragraph = placing.flatMap { LampDictionaryStyles.Paragraph(object, at: $0.offset) }
        if let annotations = object["annotations"] as? [Any] {
            for annotationValue in annotations {
                guard let annotation = annotationValue as? [String: Any] else { continue }
                let annotationData = annotation["data"] as? [String: Any]
                // The first key the annotation gives that is one, past a
                // blank or a null. `lexiconId`, how the lexicon schema names
                // another entry of the same lexicon, is read last, so an
                // annotation's other key is still the one it opens. Found by
                // Codex.
                let candidates: [Any?] = [
                    annotationData?["strongs"], annotationData?["key"],
                    annotation["strongs"], annotation["key"], annotationData?["lexiconId"],
                ]
                guard let key = candidates.lazy
                    .compactMap({ LampModuleText.stringValue($0)?.trimmingCharacters(in: .whitespacesAndNewlines) })
                    .first(where: { !$0.isEmpty }) else { continue }
                var text = LampModuleText.stringValue(annotation["text"])
                if text == nil,
                   let parentText,
                   let start = LampModuleText.integerValue(annotation["start"]),
                   let end = LampModuleText.integerValue(annotation["end"]) {
                    let offsets = parentOffsets ?? ScalarOffsets(parentText)
                    parentOffsets = offsets
                    text = offsets.substring(from: start, to: end)
                }
                let range = paragraph.flatMap { paragraph in
                    placing.flatMap { LampDictionaryStyles.shownRange(of: annotation, in: paragraph, shown: $0.shown) }
                }
                links.append(LampDictionaryLink(text: text, key: key, field: field, range: range))
            }
        }

        // In key order, so the links come the same way at every reading.
        for key in object.keys.sorted() where key != "annotations" {
            Self.collectDictionaryEntryLinks(from: object[key]!, field: field, into: &links)
        }
    }

    /// A word's gloss or lettered number that is only space says nothing,
    /// and is not passed on as an empty key.
    private static func nonBlank(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    static func verseAnnotations(from json: String?, verseText: String) -> [LampVerseAnnotation] {
        guard let values = jsonArray(from: json) else { return [] }
        var offsets: ScalarOffsets?
        return values.compactMap { value in
            guard let object = value as? [String: Any],
                  let kind = stringValue(object["type"] ?? object["kind"]),
                  let start = integerValue(object["start"]),
                  let end = integerValue(object["end"]) else {
                return nil
            }
            let data = object["data"] as? [String: Any]
            let stored = stringValue(object["text"])
            var text = stored
            if text == nil {
                let verseOffsets = offsets ?? ScalarOffsets(verseText)
                offsets = verseOffsets
                text = verseOffsets.substring(from: start, to: end)
            }
            return LampVerseAnnotation(
                kind: kind,
                startOffset: start,
                endOffset: end,
                text: text,
                strongs: stringValue(data?["strongs"] ?? object["strongs"]),
                morphology: stringValue(data?["morphology"] ?? object["morphology"]),
                lemma: stringValue(data?["lemma"] ?? object["lemma"]),
                gloss: nonBlank(stringValue(data?["gloss"])),
                subKey: nonBlank(stringValue(data?["subKey"])),
                startReference: integerValue(data?["sv"] ?? object["sv"]),
                endReference: integerValue(data?["ev"] ?? object["ev"]),
                textIsStored: stored != nil
            )
        }
    }

    /// A text addressed the way its annotations address it: by code point,
    /// a verse's and a dictionary entry's alike, its scalars counted once.
    ///
    /// A verse's counted Characters and was named for it, so a Hebrew
    /// annotation without its own `text` (a pointed word is more code points
    /// than Characters) fell outside the verse and came back nil, and the
    /// study pane showed the lemma where the word should have been. A
    /// dictionary entry's counted Characters too, on the word that the
    /// compiler wrote them so; every lexicon written counts code points, as
    /// core's styles and the phone read them, so a link after a pointed word
    /// cut a different word (record 0144).
    ///
    /// Counted once per text, because a definition carries scores of
    /// annotations and `JSONSerialization` hands back bridged strings whose
    /// every step is an Objective-C call: walked once per annotation, one BDB
    /// entry took tens of milliseconds.
    ///
    /// Built on demand, because an annotation that carries its own text needs
    /// nothing from its parent.
    private struct ScalarOffsets {
        private let scalars: [Unicode.Scalar]

        init(_ text: String) {
            scalars = Array(text.unicodeScalars)
        }

        func substring(from start: Int, to end: Int) -> String? {
            guard start >= 0, end > start, end <= scalars.count else { return nil }
            return String(String.UnicodeScalarView(scalars[start..<end]))
        }
    }

    static func verseFootnotes(from json: String?) -> [LampVerseFootnote] {
        guard let values = jsonArray(from: json) else { return [] }
        return values.compactMap { value in
            guard let object = value as? [String: Any],
                  let id = stringValue(object["id"]),
                  let content = plainText(from: object["content"] ?? object["text"]) else {
                return nil
            }
            // The plain words as before, for a caller that draws no
            // styles, and the annotated text beside them, read as the
            // inspection judges it.
            return LampVerseFootnote(
                id: id,
                kind: stringValue(object["type"] ?? object["kind"]),
                content: content,
                annotatedContent: LampTranslationNoteText.annotatedText(from: object["content"])
            )
        }
    }

    private static func verseFootnoteReferences(from json: String?) -> [LampVerseFootnoteReference] {
        guard let values = jsonArray(from: json) else { return [] }
        return values.compactMap { value in
            guard let object = value as? [String: Any],
                  let id = stringValue(object["id"]),
                  let offset = integerValue(object["offset"] ?? object["start"]) else {
                return nil
            }
            return LampVerseFootnoteReference(footnoteID: id, offset: offset)
        }
    }

    /// A verse's `cross_references_json` (`LampVerseCrossReferences`), each
    /// passage with `translationID`, in the order stored.
    ///
    /// Read as the inspection judges it, passing over what it would refuse
    /// rather than trapping: a value that is not a JSON array is none; an
    /// entry whose offset is not a whole number from 0 to the text's length
    /// in code points is none; a passage that is not a verse reference, or
    /// whose end comes before its start, is none; and an entry left with
    /// neither passages nor text is none. A key this build does not know is
    /// passed over. An offset inside a Character is kept as stored, for the
    /// reader to draw at that Character's end (the translation track's
    /// grapheme rule).
    private static func verseCrossReferences(
        from json: String?,
        verseText: String,
        translationID: String
    ) -> [LampVerseCrossReference] {
        guard let values = jsonArray(from: json), !values.isEmpty else { return [] }
        let length = verseText.unicodeScalars.count
        return values.compactMap { value in
            guard let object = value as? [String: Any],
                  let offset = LampJSONNumber.wholeNumber(object["offset"]),
                  (0...length).contains(offset) else {
                return nil
            }
            let references = ((object["refs"] as? [Any]) ?? []).compactMap { value -> LampTranslationPassage? in
                guard let target = value as? [String: Any],
                      let start = LampJSONNumber.wholeNumber(target["sv"]),
                      LampVerseCrossReferences.isVerseReference(start) else {
                    return nil
                }
                var end: Int?
                if let given = target["ev"] {
                    guard let whole = LampJSONNumber.wholeNumber(given),
                          LampVerseCrossReferences.isVerseReference(whole), whole >= start else {
                        return nil
                    }
                    end = whole
                }
                return LampTranslationPassage(translationID: translationID, startReference: start, endReference: end)
            }
            let text = (object["text"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            guard !references.isEmpty || text != nil else { return nil }
            return LampVerseCrossReference(
                label: (object["label"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                offset: offset,
                references: references,
                text: text
            )
        }
    }

    /// A verse's poetry, with its lines where they can be drawn over `text`,
    /// the verse's own (`LampVerseLines.usable(_:in:)`, the test the module
    /// inspector warns by).
    private func versePoetry(from json: String?, text: String) -> LampVersePoetry? {
        guard let json,
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let indent = integerValue(object["indent"]) ?? 0
        let stanzaBreak = (object["stanzaBreak"] as? NSNumber)?.boolValue
            ?? (object["stanza_break"] as? NSNumber)?.boolValue
            ?? false
        let lines = LampVerseLines.lines(fromJSON: object["lines"])
            .flatMap { LampVerseLines.usable($0, in: text) ? $0 : nil }
        return LampVersePoetry(indent: indent, stanzaBreak: stanzaBreak, lines: lines)
    }

    private func hasJSONArrayEntries(_ json: String?) -> Bool {
        jsonArray(from: json)?.isEmpty == false
    }

    /// The scripture a commentary's stored text links, read from its
    /// annotations, each passage once.
    static func annotatedScriptureLinks(fromJSONString json: String?) -> [LampScriptureLink] {
        guard let json,
              let data = json.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return []
        }
        var links: [LampScriptureLink] = []
        Self.collectScriptureLinks(from: value, into: &links)
        var seen: Set<String> = []
        return links.filter { seen.insert($0.passageID).inserted }
    }

    /// `lexicon`: a lexicon sense's annotations, whose schema gives a list of
    /// passages as `data.refs`, read with it, each link told its annotation,
    /// the field it is in, and where in that field's shown text, which
    /// `placing` gives with this annotated text's distance into it. A
    /// commentary's are read as before, with none of these: its units join
    /// several texts' links, so a number would mean nothing across them.
    /// Found by Codex.
    private static func collectScriptureLinks(
        from value: Any, lexicon: Bool = false, field: LampDictionaryStyle.Field? = nil,
        placing: (shown: [Unicode.Scalar], offset: Int)? = nil,
        into links: inout [LampScriptureLink]
    ) {
        if let values = value as? [Any] {
            for value in values {
                Self.collectScriptureLinks(from: value, lexicon: lexicon, field: field, into: &links)
            }
            return
        }
        guard let object = value as? [String: Any] else { return }

        let parentText = LampModuleText.stringValue(object["text"])
        var parentOffsets: ScalarOffsets?
        // Read once for every annotation it holds.
        let paragraph = placing.flatMap { LampDictionaryStyles.Paragraph(object, at: $0.offset) }
        if let annotations = object["annotations"] as? [Any] {
            for annotationValue in annotations {
                guard let annotation = annotationValue as? [String: Any],
                      let kind = LampModuleText.stringValue(annotation["type"] ?? annotation["kind"])?.lowercased(),
                      kind == "scripture" || kind == "crossref" || kind == "cross-reference" else {
                    continue
                }
                let annotationData = annotation["data"] as? [String: Any]
                // Its passage, and then each of a list's, once each: a list
                // is `data.refs`, as "7:21, 28" is written, and was not read,
                // so its passages opened nothing. Found by Codex.
                var passages: [(start: Int, end: Int?)] = []
                if let start = LampModuleText.integerValue(annotationData?["sv"] ?? annotation["sv"]) {
                    passages.append((start, LampModuleText.integerValue(annotationData?["ev"] ?? annotation["ev"])))
                }
                for value in lexicon ? annotationData?["refs"] as? [Any] ?? [] : [] {
                    guard let reference = value as? [String: Any],
                          let start = LampModuleText.integerValue(reference["sv"]) else { continue }
                    let end = LampModuleText.integerValue(reference["ev"])
                    if !passages.contains(where: { $0.start == start && $0.end == end }) { passages.append((start, end)) }
                }
                guard !passages.isEmpty else { continue }
                // Only an annotation without its own text needs cutting out of
                // the parent, so neither the offsets nor the cut is paid for
                // until one asks.
                var text = LampModuleText.stringValue(annotation["text"])
                if text == nil,
                   let parentText,
                   let start = LampModuleText.integerValue(annotation["start"]),
                   let end = LampModuleText.integerValue(annotation["end"]) {
                    let offsets = parentOffsets ?? ScalarOffsets(parentText)
                    parentOffsets = offsets
                    text = offsets.substring(from: start, to: end)
                }
                // One number for the annotation, the next after the last
                // one given, shared by each passage of its list.
                let annotationIndex = lexicon ? (links.last { $0.annotation != nil }?.annotation ?? -1) + 1 : nil
                let range = paragraph.flatMap { paragraph in
                    placing.flatMap { LampDictionaryStyles.shownRange(of: annotation, in: paragraph, shown: $0.shown) }
                }
                for passage in passages {
                    links.append(LampScriptureLink(
                        text: text, startReference: passage.start, endReference: passage.end,
                        annotation: annotationIndex, field: lexicon ? field : nil, range: lexicon ? range : nil
                    ))
                }
            }
        }

        // In key order, so the links, and the numbers their annotations
        // are given, are the same at every reading: a dictionary's own
        // order changes from one run to the next.
        for key in object.keys.sorted() where key != "annotations" {
            Self.collectScriptureLinks(from: object[key]!, lexicon: lexicon, field: field, into: &links)
        }
    }

    private func jsonArray(from json: String?) -> [Any]? {
        Self.jsonArray(from: json)
    }

    private func stringValue(_ value: Any?) -> String? {
        LampModuleText.stringValue(value)
    }

    private func integerValue(_ value: Any?) -> Int? {
        LampModuleText.integerValue(value)
    }

    // The same, for the static readings a reader without a library shares
    // (`verseApparatus`).

    private static func jsonArray(from json: String?) -> [Any]? {
        guard let json,
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [Any]
    }

    private static func stringValue(_ value: Any?) -> String? {
        LampModuleText.stringValue(value)
    }

    private static func integerValue(_ value: Any?) -> Int? {
        LampModuleText.integerValue(value)
    }

    private static func plainText(from value: Any?, decodingEncodedSpans: Bool = false) -> String? {
        LampModuleText.plainText(from: value, decodingEncodedSpans: decodingEncodedSpans)
    }

    private func plainText(fromJSONString json: String?, decodingEncodedSpans: Bool = false) -> String? {
        LampModuleText.plainText(fromJSONString: json, decodingEncodedSpans: decodingEncodedSpans)
    }

    private func annotatedText(
        fromJSONString json: String
    ) -> (text: String, annotations: [LampVerseAnnotation]) {
        guard let data = json.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return (json, [])
        }
        let text = plainText(from: value) ?? json
        guard let object = value as? [String: Any],
              let annotations = object["annotations"] as? [Any],
              let annotationData = try? JSONSerialization.data(withJSONObject: annotations),
              let annotationJSON = String(data: annotationData, encoding: .utf8) else {
            return (text, [])
        }
        return (text, Self.verseAnnotations(from: annotationJSON, verseText: text))
    }

    private func integerArray(fromJSONString json: String?) -> [Int] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([Int].self, from: data)) ?? []
    }

    func personalDevotional(fromJSONData data: Data) throws -> LampDevotional {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["meta"] as? [String: Any],
              let identifier = stringValue(meta["id"]),
              let title = stringValue(meta["title"]),
              let contentValue = root["content"] else {
            throw LampLibraryError.invalidPersonalContent("The devotional JSON needs meta.id, meta.title, and content.")
        }
        // Title-only outlines are valid authored drafts. Their canonical JSON
        // contains the content field, but its paragraph text is intentionally
        // empty and should round-trip without becoming an import error.
        let contentJSON = String(decoding: try JSONSerialization.data(
            withJSONObject: contentValue, options: [.sortedKeys, .fragmentsAllowed]
        ), as: UTF8.self)
        let content = LampPortableDevotionalContent.plainText(from: contentJSON) ?? ""
        // Export wraps a writing that has no blocks in a single paragraph so
        // iOS can read it. Reading that wrapper back as structure would store
        // the body twice and leave this copy differing from every other
        // device's at an unchanged change time.
        let isWrappedBody = LampPortableDevotionalMedia.plainMarkdown(from: contentJSON) != nil
        let tags = (meta["tags"] as? [Any])?.compactMap(stringValue) ?? []
        let series = meta["series"] as? [String: Any]
        let scripturesData = try JSONSerialization.data(
            withJSONObject: meta["keyScriptures"] as? [Any] ?? [],
            options: [.sortedKeys]
        )
        let scripturesJSON = String(decoding: scripturesData, as: UTF8.self)
        let mediaJSON: String?
        if let media = root["media"] {
            guard let values = media as? [Any] else {
                throw LampLibraryError.invalidPersonalContent("Invalid devotional media metadata.")
            }
            mediaJSON = String(decoding: try JSONSerialization.data(
                withJSONObject: values, options: [.sortedKeys]
            ), as: UTF8.self)
        } else {
            mediaJSON = nil
        }
        let created = integerValue(meta["created"]).map {
            Date(timeIntervalSince1970: TimeInterval($0))
        }
        let modified = integerValue(meta["lastModified"]).map {
            Date(timeIntervalSince1970: TimeInterval($0))
        }
        return LampDevotional(
            id: identifier,
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: title,
            subtitle: stringValue(meta["subtitle"]),
            author: stringValue(meta["author"]),
            date: stringValue(meta["date"]),
            tags: tags,
            category: stringValue(meta["category"]),
            seriesName: stringValue(series?["name"]),
            seriesOrder: integerValue(series?["order"]),
            keyScriptures: devotionalScriptureLinks(from: scripturesJSON),
            summary: plainText(from: root["summary"]),
            content: content,
            contentJSON: isWrappedBody ? nil : contentJSON,
            footnotes: plainText(from: root["footnotes"]),
            mediaJSON: mediaJSON,
            created: created,
            lastModified: modified,
            isEditable: true
        )
    }

    private func devotionalsFromDatabase(
        at databaseURL: URL, destination: String = LampPersonalModule.writing.id,
        accepting: (Row) throws -> Bool = { row in
            try requireValues(row, text: ["id", "title", "content_json"])
            return true
        }
    ) throws -> [LampDevotional] {
        let queue = try openReadOnlyDatabase(at: databaseURL)
        return try queue.read { db in
            guard try tableNames(in: db).contains("devotional_entries") else {
                throw LampLibraryError.unsupportedModuleSchema
            }
            let columns = try columnNames(in: db, table: "devotional_entries")
            let moduleName = try db.tableExists("module_meta")
                ? String.fetchOne(db, sql: "SELECT name FROM module_meta LIMIT 1") ?? "Imported Devotionals"
                : destination
            // Read as the sync file's rows are, through the one reader both
            // apps use, so a writing compares alike wherever it came from.
            return try Row.fetchAll(db, sql: "SELECT * FROM devotional_entries ORDER BY title").compactMap { row in
                guard try accepting(row) else { return nil }
                let created: Int? = row["created"]
                return LampPersonalWritingFile.writing(from: LampPersonalWritingFile.Row(
                    id: row["id"],
                    moduleID: destination,
                    title: row["title"],
                    subtitle: row["subtitle"],
                    author: row["author"],
                    date: row["date"],
                    tags: row["tags"],
                    category: row["category"],
                    seriesName: row["series_name"],
                    seriesOrder: row["series_order"],
                    keyScripturesJSON: row["key_scriptures_json"],
                    summaryJSON: row["summary_json"],
                    contentJSON: row["content_json"],
                    footnotesJSON: row["footnotes_json"],
                    created: created ?? 0,
                    lastModified: row["last_modified"],
                    mediaJSON: columns.contains("media_json") ? row["media_json"] : nil
                ), moduleName: moduleName, moduleID: destination)
            }
        }
    }

    private func devotionalScriptureLinks(from json: String?) -> [LampScriptureLink] {
        LampModuleText.scriptureLinks(fromJSONString: json)
    }

    private func plainText(from value: Any?, decodingEncodedSpans: Bool = false) -> String? {
        LampModuleText.plainText(from: value, decodingEncodedSpans: decodingEncodedSpans)
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The databases a search of every kind read whose snippets it may cut:
/// what a search for part of a word lists the words of afterwards.
final class ModuleSearchReads {
    var databases: [URL] = []
}

private extension LampVerseHighlightKey {
    var normalizedForSave: Self {
        normalized(color: color?.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased())
    }

    func normalized(color: String?) -> Self {
        let start = max(startOffset, 0)
        return Self(
            setID: setID, reference: reference, startOffset: start, endOffset: max(endOffset, start),
            style: style, color: color
        )
    }

    static let match = """
        set_id = ? AND ref = ? AND sc = ? AND ec = ?
        AND style = ? AND COALESCE(color, '') = COALESCE(?, '')
        """

    var arguments: StatementArguments {
        [setID, reference, startOffset, endOffset, style.rawValue, color]
    }

    func exists(in db: Database) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM highlights WHERE \(Self.match))", arguments: arguments
        ) ?? false
    }
}
