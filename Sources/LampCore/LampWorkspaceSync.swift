#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampModuleKit

/// Publishes and imports a writing workspace's portable files. Backups also
/// carry presentation decks. Custom skills travel as one shared catalog,
/// with a separate selection for each workspace. The editor rebuilds the
/// draft, generated instructions, provider configuration and skill copies.
public enum LampWorkspaceSync {
    public static let portableDirectoryName = LampWorkspaceSources.portableDirectoryName
    public typealias WritingFolder = LampWorkspaceSources.WritingFolder

    private static var bundledSkillNames: Set<String> { LampWorkspaceSkillStore.bundledSkillNames }

    /// Run legacy workspace migration during the local pull transaction so
    /// exporting the prepared library does not change the live workspace.
    /// Migrates and compacts a library's workspaces before they are published.
    ///
    /// On the owner: the import below calls this with the live library root,
    /// and `migrateAllWorkspaces` rewrites every workspace's skills there.
    @LampWritingWorkspaceFiles
    public static func prepareLibraryForSync(
        at libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws {
        try LampWorkspaceSkillStore.migrateAllWorkspaces(
            in: libraryRoot,
            fileManager: fileManager
        )
        // Compacted here, inside the staged transaction, so what gets published
        // is the merged history rather than every autosave since the last sync.
        for workspace in try childDirectoriesIfPresent(
            of: LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager),
            fileManager: fileManager
        ) {
            try LampDevotionalAgentRevisionStore.compact(in: workspace)
        }
    }

    /// Writes a portable copy of every workspace for a sync pass to publish.
    ///
    /// On the owner because it reads the live library: a workspace read while
    /// a pane was part-way through rewriting its skills or context would be
    /// published half-written.
    /// `record`, where one is given, is filled with what the export would
    /// have placed and the files are left where they are — see
    /// `WorkspaceExportRecord`. The side effects are unchanged either way:
    /// each workspace's file ledger is still saved and its document
    /// deletions still recorded, which is why this runs on every pass rather
    /// than being replaced by path arithmetic in the caller.
    @LampWritingWorkspaceFiles
    public static func exportPortableWorkspaces(
        from libraryRoot: URL,
        to backupRoot: URL,
        writingFolder: WritingFolder = .backup,
        installID: String = LampInstallIdentity.current(),
        recording record: WorkspaceExportRecord? = nil,
        includingWorkspaceFiles: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        // A documents-only pass still records document deletions. Skip
        // skills and conversations so unreadable ones cannot block it.
        //
        // A record and a backup are different jobs and cannot be done at
        // once: a backup must hold every byte in its own layout, while a
        // record deliberately leaves most files where they are, and the
        // decks a backup carries are copied without being recorded. Asking
        // for both would quietly give neither.
        precondition(
            record == nil || writingFolder == .perFile,
            "a workspace export records what it would place only for a per-file pass"
        )
        let portableRoot = backupRoot
            .appendingPathComponent(portableDirectoryName, isDirectory: true)
        let catalogRoot = LampWorkspaceSkillStore.catalogDirectory(in: libraryRoot)
        for skill in includingWorkspaceFiles ? try childDirectoriesIfPresent(of: catalogRoot, fileManager: fileManager) : []
        where LampWorkspaceSkillStore.isValidSkillName(skill.lastPathComponent)
            && !bundledSkillNames.contains(skill.lastPathComponent.lowercased()) {
            try copyTree(
                from: skill,
                to: portableRoot
                    .appendingPathComponent("Skills", isDirectory: true)
                    .appendingPathComponent(skill.lastPathComponent, isDirectory: true),
                recordingUnder: backupRoot,
                into: record,
                staging: true,
                fileManager: fileManager
            )
        }

        // Only for a backup, which carries the decks inside it. The per-file
        // pass gathers decks and their images from the library itself and
        // `LampSyncLocalFiles.workspaceFiles` skips whatever this staged, so
        // exporting them here copied every deck and every deck image into a
        // scratch directory, on every pass, to be ignored.
        if writingFolder == .backup {
            try LampPresentationDeckSync.exportDecks(
                from: libraryRoot, to: backupRoot, fileManager: fileManager
            )
        }

        let sourceRoot = LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager)
        guard fileManager.fileExists(atPath: sourceRoot.path) else { return }

        let destinationRoot = appending([portableDirectoryName, writingFolder.rawValue], to: backupRoot)
        for workspace in try childDirectories(of: sourceRoot, fileManager: fileManager) {
            let portableWorkspace = destinationRoot
                .appendingPathComponent(workspace.lastPathComponent, isDirectory: true)

            for document in try LampWorkspaceSources.childFiles(of: workspace, fileManager: fileManager)
            where LampWorkspaceSources.isPortableDocument(document) {
                // Copied even when the rest is recorded, and the *copy* is
                // what goes into the record: see
                // `snapshotsWhatCanChangeUnderAPass`. A document's digest is
                // the agreedDigest a later pass judges "edited here since"
                // by, so what was hashed has to be what was sent, whatever a
                // pane or an agent writes meanwhile.
                try copyPreservingModificationDate(
                    from: document,
                    to: portableWorkspace
                        .appendingPathComponent("Documents", isDirectory: true)
                        .appendingPathComponent(document.lastPathComponent),
                    recordingUnder: backupRoot,
                    into: record,
                    staging: true,
                    fileManager: fileManager
                )
            }

            if includingWorkspaceFiles {
                try copyTree(
                    from: workspace.appendingPathComponent("context", isDirectory: true),
                    to: portableWorkspace.appendingPathComponent("Context", isDirectory: true),
                    skippingToolFolders: true,
                    recordingUnder: backupRoot,
                    into: record,
                    fileManager: fileManager
                )

                // Staged, not recorded: a pane rewrites this the moment somebody
                // ticks a skill. `isPlainFile` rather than `fileExists`, which
                // follows a link: recording a symlink's own path would have a
                // pass read, hash and publish whatever it pointed at, where
                // copying one left the scratch enumeration to skip it.
                // `childFiles` and `copyTree` exclude links already; this was the
                // one path reached without them.
                let selection = LampWorkspaceSkillStore.selectionURL(in: workspace)
                if isPlainFile(selection) {
                    try copyPreservingModificationDate(
                        from: selection,
                        to: portableWorkspace.appendingPathComponent(LampWritingWorkspaceLayout.enabledSkillsFilename),
                        recordingUnder: backupRoot,
                        into: record,
                        staging: true,
                        fileManager: fileManager
                    )
                }

                try copyTree(
                    from: workspace
                        .appendingPathComponent(".lamp", isDirectory: true)
                        .appendingPathComponent("revisions", isDirectory: true),
                    to: portableWorkspace.appendingPathComponent(LampWritingWorkspaceLayout.revisionsFolder, isDirectory: true),
                    allowedExtensions: ["json"],
                    recordingUnder: backupRoot,
                    into: record,
                    fileManager: fileManager
                )

                // Written rather than placed: a transcript is re-encoded on the
                // way out, so there is no live file that holds those bytes. It
                // goes into the staging directory either way, and is recorded
                // from there.
                try exportConversations(
                    from: workspace,
                    to: portableWorkspace.appendingPathComponent(
                        conversationsDirectoryName,
                        isDirectory: true
                    ),
                    installID: installID,
                    recordingUnder: backupRoot,
                    into: record,
                    fileManager: fileManager
                )
            }

            // A ledger that is there and will not read is left exactly as it
            // is: it may hold the last offload, and the lock on where sync
            // points reads it as unknown and holds. This pass works from a
            // fresh one in memory — the worst that does is fetch an offloaded
            // source back, which loses nothing.
            let readable = LampWorkspaceFileLedger.loadIfReadable(in: workspace)
            var fileLedger = readable ?? LampWorkspaceFileLedger()
            // A source that came back and was never checked — an import that
            // failed after writing it — is checked here, before the gather
            // answers its act.
            fileLedger.checkReturns(inContextOf: workspace, sayChanged: false)
            try LampWorkspaceFileLedger.documentInventories.holding(workspace) {
                let deleted = try fileLedger.noteChanges(in: workspace, fileManager: fileManager)
                try recordDocumentDeletions(deleted, inWorkspace: workspace, libraryRoot: libraryRoot, fileManager: fileManager)
                if readable != nil {
                    try fileLedger.save(in: workspace, onlyIfChanged: includingWorkspaceFiles && record != nil)
                }
            }
            if includingWorkspaceFiles, !fileLedger.isEmpty {
                // Possibly all that's left of the workspace to send. Written,
                // not placed: these bytes exist nowhere else.
                let published = LampPath.relativePath(
                    of: portableWorkspace
                        .appendingPathComponent(LampWorkspaceFileLedger.portableFilename),
                    under: backupRoot
                )
                // Staged by its published path's digest where a record is
                // being kept, as a transcript is: two workspace folder names
                // differing only in case are two published paths and one
                // file on a case-insensitive scratch volume, so the second
                // workspace's deletions would go up under both names.
                // Thrown, not written unrecorded, as for a document.
                if record != nil, published == nil { throw LampSyncError.unsafeArchivePath }
                let ledgerFile = if record != nil, let published {
                    Self.stagedURL(for: published, under: backupRoot)
                } else {
                    portableWorkspace
                        .appendingPathComponent(LampWorkspaceFileLedger.portableFilename)
                }
                try fileManager.createDirectory(
                    at: ledgerFile.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try fileLedger.portable.write(to: ledgerFile)
                if let record, let published { record.place(ledgerFile, at: published) }
            }
        }
    }

    @TaskLocal static var afterDocumentMerge: (@LampWritingWorkspaceFiles @Sendable (URL) throws -> Void)?

    /// Takes a synced copy of every workspace into the live library.
    ///
    /// On `LampWritingWorkspaceFiles` because `libraryRoot` here is the library
    /// itself, not a staged copy: this merges each workspace's documents and
    /// context, consolidates and removes context files, and rewrites the
    /// skills selection — the same files a pane's writes and a preparation
    /// rewrite whole. A pane preparing while a pass lands simply waits for it,
    /// which is file work either way.
    ///
    /// Answers each deck left out because its file here holds another one.
    @discardableResult
    @LampWritingWorkspaceFiles
    public static func importPortableWorkspaces(
        from backupRoot: URL,
        into libraryRoot: URL,
        writingFolder: WritingFolder = .backup,
        fileManager: FileManager = .default
    ) throws -> [LampPresentationDeckStoreError] {
        try importPortableWorkspaces(
            from: backupRoot, into: libraryRoot, writingFolder: writingFolder, sources: .init(), fileManager: fileManager
        )
    }

    /// What a pass knows of sources at the server it is syncing with. A folder's
    /// list of removed files speaks for every server its device used, so in a
    /// sync it takes a source only along with this server's own deletion. A
    /// backup has no server, and its list is all there is.
    struct ServerSources: Sendable {
        /// When each was deleted there, by its path. None of a folder the pass
        /// leaves alone.
        var deletedAt: [String: Int64] = [:]
        /// When each it counts was last written there.
        var writtenAt: [String: Int64] = [:]
        /// The removals queued here when the pass planned what to fetch.
        var queued: [String: Int64] = [:]
    }

    @discardableResult
    @LampWritingWorkspaceFiles
    static func importPortableWorkspaces(
        from backupRoot: URL,
        into libraryRoot: URL,
        writingFolder: WritingFolder,
        sources: ServerSources,
        fileManager: FileManager = .default
    ) throws -> [LampPresentationDeckStoreError] {
        // Preserve and catalog any pre-centralization local skills before
        // applying an incoming workspace selection.
        try prepareLibraryForSync(at: libraryRoot, fileManager: fileManager)

        let portableRoot = backupRoot
            .appendingPathComponent(portableDirectoryName, isDirectory: true)
        let portableCatalog = portableRoot.appendingPathComponent("Skills", isDirectory: true)
        for skill in try childDirectoriesIfPresent(of: portableCatalog, fileManager: fileManager)
        where LampWorkspaceSkillStore.isValidSkillName(skill.lastPathComponent)
            && !bundledSkillNames.contains(skill.lastPathComponent.lowercased()) {
            try mergeTree(
                from: skill,
                to: LampWorkspaceSkillStore.catalogDirectory(in: libraryRoot)
                    .appendingPathComponent(skill.lastPathComponent, isDirectory: true),
                fileManager: fileManager
            )
        }

        let leftOut = try LampPresentationDeckSync.importDecks(from: backupRoot, into: libraryRoot, fileManager: fileManager)

        let sourceRoot = appending([portableDirectoryName, writingFolder.rawValue], to: backupRoot)
        guard fileManager.fileExists(atPath: sourceRoot.path) else { return leftOut }

        // A source fetched in this pass is one the server still has, whatever
        // the list says. Only a removal made here since is not to be undone.
        let removedSince: Set<String> = writingFolder == .backup ? [] : Set(
            try LampSyncRemovedModules.read(fromLibraryAt: libraryRoot, fileManager: fileManager).removedAt
                .filter { sources.queued[$0.key] != $0.value }.keys
        )
        let destinationRoot = LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager)
        for portableWorkspace in try childDirectories(of: sourceRoot, fileManager: fileManager) {
            let workspace = destinationRoot
                .appendingPathComponent(portableWorkspace.lastPathComponent, isDirectory: true)

            // Deletions made here since the last sync are noted before anything
            // arrives, or the incoming copies would simply put the files back.
            // An unreadable ledger is left as it is; see the export.
            let readableLedger = LampWorkspaceFileLedger.loadIfReadable(in: workspace)
            var fileLedger = readableLedger ?? LampWorkspaceFileLedger()
            fileLedger.checkReturns(inContextOf: workspace, sayChanged: false)
            let deleted = try fileLedger.noteChanges(in: workspace, fileManager: fileManager)
            try recordDocumentDeletions(deleted, inWorkspace: workspace, libraryRoot: libraryRoot, fileManager: fileManager)
            fileLedger.merge(LampWorkspaceFileLedger.portable(
                in: portableWorkspace.appendingPathComponent(LampWorkspaceFileLedger.portableFilename)
            ))

            func member(_ key: String) -> String? {
                LampWorkspaceContextFileStore.contextMember(forKey: key, folder: workspace.lastPathComponent)
            }
            var fetched: Set<String> = []
            func skipsSource(_ path: String, modified: Int64) -> Bool {
                let key = LampWorkspaceFileLedger.contextKey(path)
                guard writingFolder == .perFile else { return fileLedger.isDeleted(key, modified: modified) }
                fetched.insert(key)
                return member(key).map(removedSince.contains) == true
            }
            func removes(_ key: String, modified: Int64) -> Bool {
                guard writingFolder == .perFile else { return fileLedger.isDeleted(key, modified: modified) }
                // A document's deletion is the manifest's: see below.
                guard LampWorkspaceFileLedger.isContextKey(key), !fetched.contains(key), let path = member(key) else { return false }
                return fileLedger.namesRemoval(
                    of: key, tombstone: sources.deletedAt[path], since: max(modified, fileLedger.presentSince[key] ?? .min))
            }

            // A later editor save must not supply the installation date.
            var landed: [String: Int64] = [:]
            let documents = portableWorkspace.appendingPathComponent("Documents", isDirectory: true)
            for document in try LampWorkspaceSources.childFilesIfPresent(of: documents, fileManager: fileManager)
            where LampWorkspaceSources.isPortableDocument(document) {
                let key = LampWorkspaceFileLedger.documentKey(document.lastPathComponent)
                if fileLedger.isDeleted(key, modified: LampWorkspaceSources.modificationTime(of: document)) { continue }
                if let modified = try mergeDocument(
                    from: document,
                    to: workspace.appendingPathComponent(document.lastPathComponent),
                    fileManager: fileManager
                ) {
                    landed[key] = LampWorkspaceFileLedger.milliseconds(modified)
                    try afterDocumentMerge?(workspace.appendingPathComponent(document.lastPathComponent))
                }
            }

            try mergeTree(
                from: portableWorkspace.appendingPathComponent("Context", isDirectory: true),
                to: workspace.appendingPathComponent("context", isDirectory: true),
                contextInstalled: { path, date in
                    landed[LampWorkspaceFileLedger.contextKey(path)] = LampWorkspaceFileLedger.milliseconds(date)
                },
                skipping: skipsSource,
                fileManager: fileManager
            )
            for key in landed.keys {
                guard let path = member(key), let written = sources.writtenAt[path] else { continue }
                fileLedger.noteWritten(key, at: written)
            }
            try LampWorkspaceContextFileStore.consolidate(
                in: workspace,
                libraryRootURL: libraryRoot,
                fileManager: fileManager
            )
            // Deleted elsewhere since this Mac's copy was saved. In a sync, a
            // document's deletion is the manifest's, carried out through
            // `LampWritingDocumentStore`, which keeps an edit made here; the
            // ledger judges by dates, and a slow clock dates a later edit
            // before the deletion it would then lose to.
            for (key, file) in try LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: fileManager)
            where removes(key, modified: file.modified) {
                if LampWorkspaceFileLedger.isContextKey(key) {
                    try LampWorkspaceContextFileStore.removeSyncedContextFile(
                        at: file.url, libraryRootURL: libraryRoot, fileManager: fileManager
                    ) {
                        removes(key, modified: $0)
                    }
                } else {
                    try LampWritingDocumentStore.removeDownloaded(at: file.url, fileManager: fileManager) {
                        fileLedger.isDeleted(key, modified: $0)
                    }
                }
            }
            try LampWorkspaceFileLedger.documentInventories.holding(workspace) {
                var dates = try LampWorkspaceSources.workspaceFiles(in: workspace, fileManager: fileManager).mapValues(\.modified)
                for key in dates.keys {
                    if let date = landed[key] {
                        dates[key] = date
                    } else if writingFolder == .perFile, LampWorkspaceFileLedger.isDocumentKey(key),
                              let date = readableLedger?.synced?[key] {
                        // Per-file document intake already recorded its own baseline.
                        dates[key] = date
                    }
                }
                fileLedger.recordSynced(dates, in: workspace, fileManager: fileManager)
                // A source that has come back is checked against what left.
                fileLedger.checkReturns(inContextOf: workspace, sayChanged: true)
                if readableLedger != nil { try fileLedger.save(in: workspace) }
            }

            let portableSelection = portableWorkspace.appendingPathComponent(LampWritingWorkspaceLayout.enabledSkillsFilename)
            let hasPortableSelection = fileManager.fileExists(atPath: portableSelection.path)
            if hasPortableSelection {
                try mergeFile(
                    from: portableSelection,
                    to: LampWorkspaceSkillStore.selectionURL(in: workspace),
                    fileManager: fileManager
                )
            } else {
                // Backward compatibility: older backups stored complete custom
                // skill folders under every workspace instead of a shared catalog.
                let portableSkills = portableWorkspace.appendingPathComponent(
                    "Skills",
                    isDirectory: true
                )
                var enabled = try LampWorkspaceSkillStore.enabledSkillNames(
                    in: workspace,
                    libraryRootURL: libraryRoot,
                    fileManager: fileManager
                )
                for skill in try childDirectoriesIfPresent(
                    of: portableSkills,
                    fileManager: fileManager
                ) where LampWorkspaceSkillStore.isValidSkillName(skill.lastPathComponent)
                    && !bundledSkillNames.contains(skill.lastPathComponent.lowercased()) {
                    enabled.insert(try LampWorkspaceSkillStore.importLegacySkill(
                        from: skill,
                        libraryRootURL: libraryRoot,
                        fileManager: fileManager
                    ))
                }
                if !enabled.isEmpty {
                    try LampWorkspaceSkillStore.applySelectionData(
                        JSONEncoder().encode(LampWorkspaceSkillSelection(names: enabled)),
                        to: workspace,
                        libraryRootURL: libraryRoot,
                        fileManager: fileManager
                    )
                }
            }

            try LampWorkspaceSkillStore.synchronizeWorkspace(
                workspace,
                libraryRootURL: libraryRoot,
                fileManager: fileManager
            )

            try mergeTree(
                from: portableWorkspace.appendingPathComponent(LampWritingWorkspaceLayout.revisionsFolder, isDirectory: true),
                to: workspace
                    .appendingPathComponent(".lamp", isDirectory: true)
                    .appendingPathComponent("revisions", isDirectory: true),
                allowedExtensions: ["json"],
                fileManager: fileManager
            )
            // The union merge above brings back any original that another Mac
            // still holds, even after it was compacted away here. Compacting the
            // merged set recognises those against the revisions that replaced them.
            //
            // The server is such a holder too, and the one that never lets go:
            // nothing compacts it, so every revision ever uploaded stays listed
            // there for as long as the writing is kept. That is why the
            // gather claims the ones it has compacted away — otherwise each of
            // them arrives here, is written, and is deleted again on the line
            // below, on every pass, for ever.
            try LampDevotionalAgentRevisionStore.compact(in: workspace)

            try importConversations(
                from: portableWorkspace.appendingPathComponent(
                    conversationsDirectoryName,
                    isDirectory: true
                ),
                into: workspace,
                fileManager: fileManager
            )
        }
        return leftOut
    }

    /// Chat transcripts travel; the providers' own session stores do not. A
    /// transcript is enough to read a conversation on another Mac and to carry it
    /// on from a recap, at a few kilobytes rather than the providers' private,
    /// version-specific files.
    private static let conversationsDirectoryName = LampWritingWorkspaceLayout.conversationsFolder

    @LampWritingWorkspaceFiles
    private static func exportConversations(
        from workspace: URL,
        to destination: URL,
        installID: String,
        recordingUnder root: URL? = nil,
        into record: WorkspaceExportRecord? = nil,
        fileManager: FileManager
    ) throws {
        let source = LampAgentChatTranscriptStore.directory(in: workspace)
        guard fileManager.fileExists(atPath: source.path) else { return }
        for url in try LampWorkspaceSources.childFiles(of: source, fileManager: fileManager)
        where LampAgentChatTranscriptStore.isTranscriptFilename(url.lastPathComponent) {
            // An unreadable transcript stays where it is rather than spreading.
            guard let transcript = try? LampAgentChatTranscriptStore.decode(Data(contentsOf: url))
            else { continue }
            let published = LampPath.relativePath(
                of: destination.appendingPathComponent(url.lastPathComponent), under: root ?? destination
            )
            // Written where the record can tell two published paths apart,
            // for the same reason a document is staged there: two transcript
            // names differing only in case are two published paths and one
            // file on a case-insensitive scratch volume, so the second would
            // go up under both names.
            if record != nil, root != nil, published == nil { throw LampSyncError.unsafeArchivePath }
            let target = if record != nil, let root, let published {
                Self.stagedURL(for: published, under: root)
            } else {
                destination.appendingPathComponent(url.lastPathComponent)
            }
            try ensureSafeDestination(target, fileManager: fileManager)
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            // Stamped on the way out, so the other Mac can tell the session is
            // this one's even if the transcript predates ownership being recorded.
            try LampAgentChatTranscriptStore
                .encode(transcript.attributingSession(toInstall: installID))
                .write(to: target, options: .atomic)
            if let record, let published { record.place(target, at: published) }
        }
    }

    @LampWritingWorkspaceFiles
    private static func importConversations(
        from source: URL,
        into workspace: URL,
        fileManager: FileManager
    ) throws {
        for incomingURL in try LampWorkspaceSources.childFilesIfPresent(of: source, fileManager: fileManager)
        where LampAgentChatTranscriptStore.isTranscriptFilename(incomingURL.lastPathComponent) {
            guard let incoming = try? LampAgentChatTranscriptStore.decode(Data(contentsOf: incomingURL))
            else { continue }
            let localURL = LampAgentChatTranscriptStore.directory(in: workspace)
                .appendingPathComponent(incomingURL.lastPathComponent)

            let merged: LampAgentChatTranscript
            if fileManager.fileExists(atPath: localURL.path) {
                let values = try localURL.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey,
                ])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw LampSyncError.unsafeArchivePath
                }
                // Last-writer-wins by modification date would drop whichever side
                // chatted less recently, so the two copies are reconciled instead.
                if let local = try? LampAgentChatTranscriptStore.decode(Data(contentsOf: localURL)) {
                    merged = LampAgentChatTranscriptMerge.merge(local: local, incoming: incoming)
                    guard merged != local else { continue }
                } else {
                    merged = incoming
                }
            } else {
                merged = incoming
            }

            try ensureSafeDestination(localURL, fileManager: fileManager)
            try fileManager.createDirectory(
                at: localURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try LampAgentChatTranscriptStore.encode(merged).write(to: localURL, options: .atomic)
        }
    }

    /// Writes down the documents the ledger has just found gone from a
    /// workspace, for the next pass to tombstone (`LampSyncRemovedModules`),
    /// so the phone and other Macs delete theirs. A document is deleted
    /// everywhere by the manifest, as a deck is; the ledger's own record
    /// goes on serving the workspace's other files. Recorded once, as the
    /// deletion is first noticed, and dated then.
    @LampWritingWorkspaceFiles
    private static func recordDocumentDeletions(
        _ keys: [String], inWorkspace workspace: URL, libraryRoot: URL, fileManager: FileManager
    ) throws {
        let paths = keys.compactMap { key -> String? in
            guard let name = LampWorkspaceFileLedger.documentName(forKey: key) else { return nil }
            // Never one still there, however its name is spelled.
            guard !fileManager.fileExists(atPath: workspace.appendingPathComponent(name).path) else { return nil }
            return try? LampWritingWorkspaceLayout.documentPath(folder: workspace.lastPathComponent, name: name)
        }
        guard !paths.isEmpty else { return }
        let now = LampWorkspaceFileLedger.milliseconds(Date())
        try LampSyncRemovedModules.update(inLibraryAt: libraryRoot, fileManager: fileManager) { removed in
            for path in paths { removed.record(path, at: now) }
        }
    }

    private static func appending(_ components: [String], to root: URL) -> URL {
        components.reduce(root) { result, component in
            result.appendingPathComponent(component, isDirectory: true)
        }
    }

    private static func childDirectories(
        of directory: URL,
        fileManager: FileManager
    ) throws -> [URL] {
        guard LampWorkspaceSources.isSafeDirectory(directory) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { url in
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
    }

    private static func childDirectoriesIfPresent(
        of directory: URL,
        fileManager: FileManager
    ) throws -> [URL] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try childDirectories(of: directory, fileManager: fileManager)
    }

    @LampWritingWorkspaceFiles
    private static func copyTree(
        from source: URL,
        to destination: URL,
        allowedExtensions: Set<String>? = nil,
        skippingToolFolders: Bool = false,
        recordingUnder root: URL? = nil,
        into record: WorkspaceExportRecord? = nil,
        staging: Bool = false,
        fileManager: FileManager
    ) throws {
        guard LampWorkspaceSources.isSafeDirectory(source),
              let enumerator = fileManager.enumerator(
                at: source,
                includingPropertiesForKeys: [
                    .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey,
                ],
                options: [.skipsHiddenFiles]
              ) else { return }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            // A tool's output — `node_modules` and the like — is not a
            // source and is not published.
            if skippingToolFolders, values.isDirectory == true,
               LampWritingWorkspaceLayout.toolFolders.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true else { continue }
            if let allowedExtensions,
               !allowedExtensions.contains(url.pathExtension.lowercased()) { continue }
            guard let relativePath = LampPath.relativePath(of: url, under: source) else {
                throw LampSyncError.unsafeArchivePath
            }
            try copyPreservingModificationDate(
                from: url,
                to: destination.appendingPathComponent(relativePath),
                recordingUnder: root,
                into: record,
                staging: staging,
                fileManager: fileManager
            )
        }
    }

    @LampWritingWorkspaceFiles
    private static func mergeTree(
        from source: URL,
        to destination: URL,
        allowedExtensions: Set<String>? = nil,
        contextInstalled: ((String, Date) -> Void)? = nil,
        skipping shouldSkip: ((_ relativePath: String, _ modified: Int64) -> Bool)? = nil,
        fileManager: FileManager
    ) throws {
        guard LampWorkspaceSources.isSafeDirectory(source),
              let enumerator = fileManager.enumerator(
                at: source,
                includingPropertiesForKeys: [
                    .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
                ],
                options: [.skipsHiddenFiles]
              ) else { return }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true else { continue }
            if let allowedExtensions,
               !allowedExtensions.contains(url.pathExtension.lowercased()) { continue }
            guard let relativePath = LampPath.relativePath(of: url, under: source) else {
                throw LampSyncError.unsafeArchivePath
            }
            if let shouldSkip, shouldSkip(relativePath, LampWorkspaceSources.modificationTime(of: url)) { continue }
            let target = destination.appendingPathComponent(relativePath)
            if let contextInstalled {
                if let date = try mergeDocument(from: url, to: target, fileManager: fileManager) {
                    contextInstalled(relativePath, date)
                }
            } else {
                try mergeFile(from: url, to: target, fileManager: fileManager)
            }
        }
    }

    /// What an export placed, and where it came from, for a caller that
    /// wants the paths rather than a second copy of the files.
    ///
    /// A pass stages a workspace so the exporter — the one place that knows
    /// what each published path is — decides the paths, and then enumerates
    /// what it wrote. Copying the files to do that was 2.9 s at two hundred
    /// and fifty workspaces, which with the per-pass compile cached and the
    /// hashing identity-keyed made it the largest thing a pass does. The cost
    /// is **per file, not per byte**: `copyItem` on APFS clones, so hard
    /// linking instead measured *slower* (4.8 s — tried and reverted), and
    /// what is left is five or so syscalls a file, fifteen thousand times.
    ///
    /// So a pass records instead: the path mapping stays exactly where it
    /// was, and nothing is copied for the kinds whose live file is what
    /// would be published anyway. What a writer can rewrite mid-pass is
    /// still copied — see `snapshotsWhatCanChangeUnderAPass`.
    public final class WorkspaceExportRecord: @unchecked Sendable {
        private let lock = NSLock()
        private var files: [(path: String, url: URL, isFixedAtItsPath: Bool)] = []
        /// Where each path sits in `files`, so placing a path a second time
        /// replaces the first without a scan. A linear `removeAll` here cost
        /// more than the copying this record was written to remove: at two
        /// hundred and fifty workspaces it is fifteen thousand files, and the
        /// gather measured 7.1 s of string comparisons against 2.9 s of
        /// actual copies.
        private var placements: [String: Int] = [:]

        public init() {}

        /// - Parameter isFixedAtItsPath: whether nothing rewrites this file
        ///   where it sits. True for a file recorded in place whose bytes
        ///   only ever change by the file being replaced — a revision, a
        ///   context object. False for anything staged into the scratch
        ///   directory, which has a new path every pass, and false for a
        ///   file this export wrote there itself. Carried to
        ///   `LampSyncLocalFiles.Candidate`, where it decides whether a
        ///   digest may be kept against the file's identity.
        func place(_ source: URL, at path: String, isFixedAtItsPath: Bool = false) {
            lock.lock()
            defer { lock.unlock() }
            if let placement = placements[path] {
                files[placement] = (path, source, isFixedAtItsPath)
                return
            }
            placements[path] = files.count
            files.append((path, source, isFixedAtItsPath))
        }

        /// Everything the export placed, by its path within the backup root.
        public var placed: [(path: String, url: URL, isFixedAtItsPath: Bool)] {
            lock.lock()
            defer { lock.unlock() }
            return files
        }
    }

    /// Whether a file is one this may record or one it must snapshot.
    ///
    /// A recorded path is read again later, at the gather and at the upload,
    /// so recording the live file is only sound where nothing rewrites the
    /// file at that path in between.
    ///
    /// The upload no longer trusts the gather's digest — it takes its own
    /// copy and hashes it. That makes a recorded path safe. What it does not
    /// buy is a path whose file is rewritten under the reader between the two:
    /// the digest the plan was made from would describe bytes nobody holds,
    /// and the pass would publish a file the plan never saw.
    ///
    /// Recorded, because the path's bytes are fixed: a revision (written once
    /// under a timestamped name) and a context file (content-addressed and
    /// read-only).
    ///
    /// Snapshotted, because a writer can rewrite them mid-pass: a document
    /// (a pane, an agent or a command-line tool), a custom skill
    /// (`LampWorkspaceSkillStore.saveSkill`) and the enabled-skills selection
    /// (`LampWorkspaceSkillStore.writeSelection`, on every tick of a checkbox).
    /// Those are five or six
    /// files a workspace against fifty-odd revisions, so the copy costs
    /// almost nothing and buys the whole question away.
    ///
    /// Transcripts and the portable ledger are produced into the scratch
    /// directory in any case: there is no live file holding those bytes.
    private static let snapshotsWhatCanChangeUnderAPass = true

    /// A real file, not a link to one and not a directory.
    private static func isPlainFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        ) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    /// Places a file: copied, or recorded where a record is being kept.
    ///
    /// `staging` copies it even then, and records the copy — for a file that
    /// can be rewritten at its path while the pass runs. See
    /// `snapshotsWhatCanChangeUnderAPass`.
    @LampWritingWorkspaceFiles
    private static func copyPreservingModificationDate(
        from source: URL,
        to destination: URL,
        recordingUnder root: URL? = nil,
        into record: WorkspaceExportRecord? = nil,
        staging: Bool = false,
        fileManager: FileManager
    ) throws {
        guard let record, let root else {
            try copyPreservingModificationDate(
                from: source, to: destination, fileManager: fileManager
            )
            return
        }
        // Thrown, not copied unrecorded: a file left out of the record is one
        // the pass does not know it holds, and it is downloaded on every pass.
        guard let path = LampPath.relativePath(of: destination, under: root) else {
            throw LampSyncError.unsafeArchivePath
        }
        if !staging {
            record.place(source, at: path, isFixedAtItsPath: true)
            return
        }
        // Staged under the published path's own digest rather than at the
        // destination, because two published paths can want the same file
        // there. A library on a case-sensitive volume can hold both
        // `Outline.md` and `outline.md`; the scratch directory is on the
        // system volume, which is case-insensitive, so the second copy
        // replaces the first and both paths would be published with the
        // second one's bytes. Caught by a Codex review. Nothing reads this
        // tree by name any more — the record carries the mapping — so the
        // name only has to be unique per published path.
        let staged = Self.stagedURL(for: path, under: root)
        try copyPreservingModificationDate(
            from: source, to: staged, fileManager: fileManager
        )
        record.place(staged, at: path)
    }

    /// Where a staged copy of `path` goes: one directory per published path,
    /// named by its digest, so no two published paths share a file.
    static func stagedURL(for path: String, under root: URL) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
            .map { String(format: "%02x", $0) }.joined().prefix(20)
        return root
            .appendingPathComponent(stagedDirectoryName, isDirectory: true)
            .appendingPathComponent(String(digest), isDirectory: true)
            .appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// Holds the staged copies of files a pass publishes from a snapshot.
    /// Hidden, so a tree walk that skips hidden files does not meet it.
    private static let stagedDirectoryName = ".staged"

    @LampWritingWorkspaceFiles
    private static func copyPreservingModificationDate(
        from source: URL,
        to destination: URL,
        fileManager: FileManager
    ) throws {
        let modifiedAt = LampFileModification.date(of: source)
        try ensureSafeDestination(destination, fileManager: fileManager)
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
        if let modifiedAt {
            try fileManager.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: destination.path)
        }
    }

    @LampWritingWorkspaceFiles
    private static func mergeDocument(
        from source: URL, to destination: URL, fileManager: FileManager
    ) throws -> Date? {
        let values = try source.resourceValues(forKeys: [
            .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        try ensureSafeDestination(destination, fileManager: fileManager)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try LampWritingDocumentStore.mergeDownloaded(
            Data(contentsOf: source), modified: values.contentModificationDate, at: destination,
            fileManager: fileManager
        )?.modified
    }

    @LampWritingWorkspaceFiles
    private static func mergeFile(
        from source: URL,
        to destination: URL,
        fileManager: FileManager
    ) throws {
        let sourceValues = try source.resourceValues(forKeys: [
            .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
        ])
        guard sourceValues.isRegularFile == true, sourceValues.isSymbolicLink != true else { return }
        let sourceData = try Data(contentsOf: source)

        if fileManager.fileExists(atPath: destination.path) {
            let destinationValues = try destination.resourceValues(forKeys: [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
            ])
            guard destinationValues.isRegularFile == true,
                  destinationValues.isSymbolicLink != true else {
                throw LampSyncError.unsafeArchivePath
            }
            let destinationData = try Data(contentsOf: destination)
            guard shouldReplace(
                destinationData: destinationData,
                destinationDate: destinationValues.contentModificationDate,
                with: sourceData,
                sourceDate: sourceValues.contentModificationDate
            ) else { return }
        }

        try ensureSafeDestination(destination, fileManager: fileManager)
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try sourceData.write(to: destination, options: .atomic)
        if let modifiedAt = sourceValues.contentModificationDate {
            try fileManager.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: destination.path)
        }
    }

    private static func shouldReplace(
        destinationData: Data,
        destinationDate: Date?,
        with sourceData: Data,
        sourceDate: Date?
    ) -> Bool {
        LampSyncMerge.shouldReplaceFile(
            currentData: destinationData,
            currentDate: destinationDate,
            incomingData: sourceData,
            incomingDate: sourceDate
        )
    }

    private static func ensureSafeDestination(
        _ destination: URL,
        fileManager: FileManager
    ) throws {
        var parent = destination.deletingLastPathComponent()
        while parent.path != "/" {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: parent.path, isDirectory: &isDirectory) {
                let values = try parent.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard values.isSymbolicLink != true, isDirectory.boolValue else {
                    throw LampSyncError.unsafeArchivePath
                }
                return
            }
            parent.deleteLastPathComponent()
        }
    }
}
