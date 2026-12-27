import Foundation
import LampModuleKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The files, source acts and revision history a writing workspace holds.
public enum LampWorkspaceSources {
    public static let portableDirectoryName = LampPortableBackupLayout.workspacesDirectory

    /// The folder a workspace's revision history is published under, beside
    /// the workspace's documents.
    static let revisionsDirectoryName = LampWritingWorkspaceLayout.revisionsFolder

    /// Returns candidate revision paths for which this device has no file.
    /// Never claim a member from this result alone. A restored workspace can
    /// also lack the file, so revisionMembersHeldWithoutAFile checks that
    /// local compaction recorded its retirement.
    public static func claimableRevisionMembers(
        among members: some Collection<String>,
        heldAsFiles: Set<String>
    ) -> Set<String> {
        var claimed: Set<String> = []
        for path in members where !heldAsFiles.contains(path) && namesARevision(path) {
            claimed.insert(path)
        }
        return claimed
    }

    public enum Removal: String { case absent, changed, remove }

    /// Only a successful lookup can establish absence. An intervening import
    /// can inventory identical bytes under a new attachment.
    public static func sourceRemoval(
        expected: String?, gathered: LampSyncSourceAttachment?, current: LampSyncSourceAttachment?,
        inventoried: Bool, live: Result<String?, Error>
    ) -> Removal {
        switch live {
        case .success(nil): return .absent
        case .failure: return .changed
        case .success(let digest?):
            return inventoried && gathered == current && digest == expected ? .remove : .changed
        }
    }

    /// When each source this library holds appeared here, by published path.
    ///
    /// `LampSyncFilePlan` needs it to tell a *replacement* from the copy a
    /// deletion was of. Without it a source attached after another device synced
    /// a deletion at the same path is taken for the deleted copy and removed
    /// — with its stored object pruned, so the replacement is gone for good.
    /// A reviewer found that the moment a source became deletable.
    ///
    /// From the ledger's `presentSince`, which is when this device noticed the
    /// file, because a context file's modification time is the shared
    /// object's and may predate its own attachment.
    @LampWritingWorkspaceFiles
    public static func sourceAttachmentTimes(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> [String: Int64] {
        sourceInventory(
            under: LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager),
            fileManager: fileManager
        ).times
    }

    @LampWritingWorkspaceFiles
    static func sourceInventory(
        under root: URL, fileManager: FileManager
    ) -> (times: [String: Int64], attachments: [String: LampSyncSourceAttachment]) {
        var attachments: [String: LampSyncSourceAttachment] = [:]
        var times: [String: Int64] = [:]
        for workspace in (try? workspaces(under: root, fileManager: fileManager)) ?? [] {
            let ledger = LampWorkspaceFileLedger.load(in: workspace)
            let folder = workspace.lastPathComponent
            for (key, when) in ledger.presentSince {
                guard let relative = LampWorkspaceFileLedger.contextPath(forKey: key) else { continue }
                guard let path = try? LampWritingWorkspaceLayout.contextPath(
                    folder: folder, relativePath: relative
                ) else { continue }
                times[path] = max(times[path] ?? .min, when)
            }
            // A source present since before this ledger had a baseline has no
            // stamp of its own: `noteChanges` records the first pass's files
            // and nothing more. Answered as *now* rather than left out —
            // left out, the plan takes a replacement for the copy a deletion
            // was of and removes it, pruning its stored object with it. Now
            // is wrong in the safe direction, which for this codebase is
            // bringing a deleted file back once rather than destroying one.
            //
            // Not written to the ledger. `presentSince` is published inside
            // the workspace, and stamping it here made the published bytes
            // depend on when the pass ran.
            let now = LampWorkspaceFileLedger.milliseconds(Date())
            for (key, _) in ledger.synced ?? [:] {
                guard let relative = LampWorkspaceFileLedger.contextPath(forKey: key) else { continue }
                guard let path = try? LampWritingWorkspaceLayout.contextPath(
                    folder: folder, relativePath: relative
                ) else { continue }
                attachments[path] = LampSyncSourceAttachment(
                    presentSince: ledger.presentSince[key], arrivedAt: ledger.arrivedAt[key]
                )
                if times[path] == nil { times[path] = now }
            }
        }
        return (times, attachments)
    }

    /// Whether a source is **here**: a regular file at its path under the
    /// workspace's context directory.
    ///
    /// Observed, never stored. Links do not count because the digest walk
    /// skips them. A folder at the path does not count either.
    /// Counting one would stop withholding a member the gather
    /// has no file for, and the next pass would then try to install the
    /// server's copy over a directory.
    public static func isHere(
        _ relativePath: String, inContextOf workspace: URL, fileManager: FileManager = .default
    ) -> Bool {
        let context = workspace.appendingPathComponent("context", isDirectory: true)
        let file = context.appendingPathComponent(relativePath)
        guard let values = try? file.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey,
        ]) else { return false }
        // And reached without leaving the context directory. A folder on the
        // way replaced by a link to somewhere holding the same name would
        // show a regular file at the leaf, while the gather — which follows
        // no links — has no source there at all: the Download row would go
        // and the lock on the server would lift with nothing restored.
        guard values.isRegularFile == true, values.isSymbolicLink != true else { return false }
        // No link anywhere on the way, as the gather follows none.
        // Comparing resolved prefixes would let through a folder linked to
        // another folder *inside* the context directory, which the gather skips.
        return reachesWithoutALink(relativePath, under: context)
    }

    /// Whether `relativePath` is reached from `context` through folders, none
    /// of them a link — the context folder itself included. The gather
    /// follows no links, so neither may anything that
    /// decides a source is here or deletes one: resolving and comparing
    /// prefixes lets a folder linked to another folder *inside* the context
    /// directory through, and the gather still skips it.
    public static func reachesWithoutALink(_ relativePath: String, under context: URL) -> Bool {
        guard let root = try? context.resourceValues(forKeys: [.isSymbolicLinkKey]),
              root.isSymbolicLink != true
        else { return false }
        var step = context
        for component in LampPath.components(relativePath).dropLast() {
            step = step.appendingPathComponent(component)
            guard let link = try? step.resourceValues(forKeys: [.isSymbolicLinkKey]),
                  link.isSymbolicLink != true
            else { return false }
        }
        return true
    }

    /// Every source this reader has done something to that is not here, with
    /// what was done. The one derivation the withholding, the pane's rows and
    /// the agent's inventory all read, so they cannot disagree.
    @LampWritingWorkspaceFiles
    public static func sourcesNotHere(
        in workspace: URL, fileManager: FileManager = .default
    ) -> [String: LampWorkspaceSourceAct] {
        let ledger = LampWorkspaceFileLedger.load(in: workspace)
        var notHere: [String: LampWorkspaceSourceAct] = [:]
        for (path, act) in ledger.contextActs() where act != .leaving {
            switch sourcePresence(path, in: workspace, fileManager: fileManager) {
            case .invalid, .readable: continue
            case .absent, .unreadable: notHere[path] = LampWorkspaceSourceAct(act)
            }
        }
        return notHere
    }

    /// Every workspace with sources the reader has asked to go back to the
    /// server, and which.
    @LampWritingWorkspaceFiles
    public static func requestedOffloads(
        inLibraryAt libraryRoot: URL, fileManager: FileManager = .default
    ) -> [(workspace: URL, paths: [String])] {
        ((try? workspaces(in: libraryRoot, fileManager: fileManager)) ?? []).compactMap { workspace in
            let paths = leavingSourceNames(in: workspace, fileManager: fileManager)
            return paths.isEmpty ? nil : (workspace, paths)
        }
    }

    /// The sources the reader has asked to go back to the server, whose files
    /// are still here.
    @LampWritingWorkspaceFiles
    public static func leavingSourceNames(
        in workspace: URL, fileManager: FileManager = .default
    ) -> [String] {
        LampWorkspaceFileLedger.load(in: workspace).contextPaths(withAct: .leaving)
            .filter { isReadableSource($0, in: workspace, fileManager: fileManager) }
    }

    /// The sources one workspace has let go to the server and does not hold.
    @LampWritingWorkspaceFiles
    public static func offloadedSourceNames(in workspace: URL) -> [String] {
        sourcesNotHere(in: workspace).filter { $0.value == .offloaded }.keys.sorted()
    }

    /// What came back that was not as it left — another copy, or one whose
    /// quarantine would not take — read and cleared, for the app to say once.
    @LampWritingWorkspaceFiles
    public static func takeReturnNotices(
        inLibraryAt libraryRoot: URL, fileManager: FileManager = .default
    ) -> (changed: [String], unmarked: [String]) {
        var changed: [String] = []
        var unmarked: [String] = []
        for workspace in (try? workspaces(in: libraryRoot, fileManager: fileManager)) ?? [] {
            guard var ledger = LampWorkspaceFileLedger.loadIfReadable(in: workspace),
                  !ledger.returnNotices.isEmpty else { continue }
            for (key, notice) in ledger.returnNotices {
                guard let path = LampWorkspaceFileLedger.contextPath(forKey: key) else { continue }
                switch notice {
                case .changed: changed.append(path)
                case .unmarked: unmarked.append(path)
                }
            }
            ledger.returnNotices = [:]
            try? ledger.save(in: workspace)
        }
        return (changed.sorted(), unmarked.sorted())
    }

    /// The sources asked back that have not arrived.
    ///
    /// The ask outlives the attempt: a download that failed, or whose server
    /// was briefly unreachable, keeps its row and something to press again.
    @LampWritingWorkspaceFiles
    public static func awaitedSourceNames(in workspace: URL) -> [String] {
        sourcesNotHere(in: workspace).filter { $0.value == .wanted }.keys.sorted()
    }

    /// The same for these folders, as published member paths.
    @LampWritingWorkspaceFiles
    static func sourcesAskedBack(in folders: Set<String>, under root: URL) -> Set<String> {
        var paths: Set<String> = []
        for folder in folders {
            let workspace = root.appendingPathComponent(folder, isDirectory: true)
            guard isSafeDirectory(workspace) else { continue }
            paths.formUnion(awaitedSourceNames(in: workspace).compactMap {
                try? LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: $0)
            })
        }
        return paths
    }

    /// Forgets whatever this device did to any source the server no longer
    /// counts as a member — offloaded or wanted alike.
    ///
    /// When both devices have offloaded a source and one removes it, the other
    /// has no local file for the plan to delete, so nothing carries the
    /// deletion out here: the row would go on saying "On the server", or
    /// "Coming back" for something never coming, and a later attachment at
    /// that path could be withheld against a member that no longer exists.
    ///
    /// Judged on the **manifest**, which is what membership means, and never
    /// on a folder listing. A failed listing cannot prove deletion.
    @discardableResult
    @LampWritingWorkspaceFiles
    public static func forgetActsNoLongerOnTheServer(
        inLibraryAt libraryRoot: URL,
        deleted: Set<String>,
        fileManager: FileManager = .default
    ) -> [String] {
        // Called only with the manifest of the server the offloads went to
        // (`mayReconcileOffloads`). Not narrowed further by whether a record
        // survives: when another device deletes a source, its record is
        // reaped, and requiring one left the row on the server for ever.
        var forgotten: [String] = []
        for workspace in (try? workspaces(in: libraryRoot, fileManager: fileManager)) ?? [] {
            var ledger = LampWorkspaceFileLedger.load(in: workspace)
            let acted = ledger.contextActs()
            guard !acted.isEmpty else { continue }
            var changed = false
            // Not a request to leave: that source is here, and may not be on
            // the server yet — forgetting the request would cancel it.
            for path in acted.keys.sorted() where acted[path] != .leaving {
                // Only a deletion the manifest records. A path it says
                // nothing about may be one a restored, older manifest never
                // knew — the copy can still be on the server, and forgetting
                // it would drop its row and lift the lock.
                guard let member = try? LampWritingWorkspaceLayout.contextPath(
                    folder: workspace.lastPathComponent, relativePath: path
                ), deleted.contains(member)
                else { continue }
                ledger.forgetAct(LampWorkspaceFileLedger.contextKey(path))
                forgotten.append(member)
                changed = true
            }
            if changed { try? ledger.save(in: workspace) }
        }
        return forgotten
    }

    /// Whether a source could not land at its path: a folder stands at the
    /// path itself, or something other than a folder — a file, a link — at
    /// any folder on the way. The import would fail to put it there, and the
    /// failure would stop the rest of the workspace's import with it.
    ///
    /// By the importer's rules: every folder on the way, the context folder
    /// included, a real folder and not a link; and at the path itself
    /// nothing, or a readable plain file. The importer reads an existing
    /// copy before deciding whether to replace it.
    public static func destinationIsObstructed(_ relativePath: String, inContextOf workspace: URL) -> Bool {
        guard LampWorkspaceFileLedger.validSourcePath(forKey: LampWorkspaceFileLedger.contextKey(relativePath)) != nil
        else { return true }
        var at = workspace.appendingPathComponent("context", isDirectory: true)
        var info = stat()
        // Only confirmed absence leaves room for the import.
        guard lstat(at.path, &info) == 0 else { return errno != ENOENT && errno != ENOTDIR }
        if (info.st_mode & S_IFMT) != S_IFDIR { return true }
        let parts = LampPath.components(relativePath)
        for (index, part) in parts.enumerated() {
            at = at.appendingPathComponent(part)
            guard lstat(at.path, &info) == 0 else { return errno != ENOENT && errno != ENOTDIR }
            let kind = info.st_mode & S_IFMT
            if index == parts.count - 1 {
                return kind != S_IFREG || !isReadableSource(relativePath, in: workspace)
            }
            if kind != S_IFDIR { return true }
        }
        return false
    }

    /// Marks the sources away from this device that the manifest says nothing
    /// about — neither a member nor a recorded deletion — and unmarks the
    /// rest. Only the marks change; the acts, and so the withholding and the
    /// lock, stay until the reader removes such a row from the list.
    @LampWritingWorkspaceFiles
    public static func noteSourcesTheServerDoesNotName(
        inLibraryAt libraryRoot: URL,
        members: Set<String>,
        deleted: Set<String>,
        fileManager: FileManager = .default
    ) {
        for workspace in (try? workspaces(in: libraryRoot, fileManager: fileManager)) ?? [] {
            guard var ledger = LampWorkspaceFileLedger.loadIfReadable(in: workspace) else { continue }
            var marks: Set<String> = []
            for (path, act) in ledger.contextActs() where act != .leaving {
                guard let member = try? LampWritingWorkspaceLayout.contextPath(
                    folder: workspace.lastPathComponent, relativePath: path
                ), !members.contains(member), !deleted.contains(member)
                else { continue }
                marks.insert(LampWorkspaceFileLedger.normalized(LampWorkspaceFileLedger.contextKey(path)))
            }
            guard marks != ledger.unaccounted else { continue }
            ledger.unaccounted = marks
            try? ledger.save(in: workspace)
        }
    }

    /// The sources here drawn as no longer on the server, relative paths.
    @LampWritingWorkspaceFiles
    public static func unaccountedSourceNames(in workspace: URL) -> Set<String> {
        Set(LampWorkspaceFileLedger.load(in: workspace).unaccounted
            .compactMap { LampWorkspaceFileLedger.contextPath(forKey: $0) })
    }

    public struct ServerSourceInventory: Sendable, Equatable {
        public let members: [String]
        /// Members with a local copy the importer cannot read.
        public let unreadableMembers: Set<String>
        /// Outstanding acts with no valid published member name.
        public let unrepresentableCount: Int
        public let hasReadFailure: Bool

        public var hasOutstandingActs: Bool { !members.isEmpty || unrepresentableCount > 0 }
        public var isComplete: Bool { !hasReadFailure && unrepresentableCount == 0 }
        public var isConfirmedEmpty: Bool { isComplete && !hasOutstandingActs }
    }

    private enum SourcePresence { case invalid, absent, unreadable, readable }

    /// Only a valid key and a readable regular file reached without links
    /// can answer an act. A listing alone sees even an unreadable file.
    private static func sourcePresence(
        _ path: String, in workspace: URL, fileManager: FileManager
    ) -> SourcePresence {
        let key = LampWorkspaceFileLedger.contextKey(path)
        guard LampWorkspaceFileLedger.validSourcePath(forKey: key) != nil else { return .invalid }
        guard isHere(path, inContextOf: workspace, fileManager: fileManager) else { return .absent }
        let file = workspace.appendingPathComponent("context").appendingPathComponent(path)
        return fileManager.isReadableFile(atPath: file.path) ? .readable : .unreadable
    }

    public static func isReadableSource(_ path: String, in workspace: URL, fileManager: FileManager = .default) -> Bool {
        sourcePresence(path, in: workspace, fileManager: fileManager) == .readable
    }

    /// Every source this device has only on the server — let go, or asked back
    /// and not yet arrived — as published member paths.
    ///
    /// While there are any, sync may not be pointed at another server.
    /// These sources exist only on the server they were offloaded to, so
    /// a different one could neither give them back nor be told to remove them.
    /// Known acts establish a lock even when they cannot be named as members.
    /// Only a complete inventory can establish that none remain.
    @LampWritingWorkspaceFiles
    public static func sourcesOnlyOnTheServer(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> ServerSourceInventory {
        let root = LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager)
        guard let all = try? workspaceChildren(under: root, fileManager: fileManager, options: []) else {
            return ServerSourceInventory(members: [], unreadableMembers: [], unrepresentableCount: 0, hasReadFailure: true)
        }
        return sourcesOnlyOnTheServer(in: all, fileManager: fileManager, load: LampWorkspaceFileLedger.loadIfReadable)
    }

    /// How many of one writing's sources this device has only on the server,
    /// for a person about to delete it. Nil where that can't be told, which is
    /// never the same as none. One asked back is on its way here, and needn't
    /// be counted.
    @LampWritingWorkspaceFiles
    public static func countOnlyOnTheServer(
        ofWriting id: String, askedBackToo: Bool = true, inLibraryAt libraryRoot: URL, fileManager: FileManager = .default
    ) -> Int? {
        let workspace = LampWritingWorkspace.url(libraryRootURL: libraryRoot, writingID: id)
        do {
            guard try fileManager.attributesOfItem(atPath: workspace.path)[.type] as? FileAttributeType == .typeDirectory
            else { return nil }
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            // Most writings never have one.
            return 0
        } catch { return nil }
        let found = sourcesOnlyOnTheServer(
            in: [workspace], acts: askedBackToo ? [.offloaded, .wanted] : [.offloaded],
            fileManager: fileManager, load: LampWorkspaceFileLedger.loadIfUnderstood)
        return found.hasReadFailure ? nil : found.members.count + found.unrepresentableCount
    }

    static func sourcesOnlyOnTheServer(
        in workspaces: [URL], acts: Set<LampWorkspaceFileLedger.SourceAct> = [.offloaded, .wanted],
        fileManager: FileManager, load: (URL) -> LampWorkspaceFileLedger?
    ) -> ServerSourceInventory {
        var members: [String] = []
        var unreadableMembers: Set<String> = []
        var unrepresentableCount = 0
        var hasReadFailure = false
        for workspace in workspaces {
            guard let values = try? workspace.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                hasReadFailure = true
                continue
            }
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            // Use the ledger we checked. A second read could fail and look empty.
            guard let ledger = load(workspace) else {
                hasReadFailure = true
                continue
            }
            // The pane can omit names it cannot display. The lock must
            // account for every outstanding act, even a malformed key.
            for (key, act) in ledger.acts where acts.contains(act) {
                guard let path = LampWorkspaceFileLedger.contextPath(forKey: key) else {
                    unrepresentableCount += 1
                    continue
                }
                let presence = sourcePresence(path, in: workspace, fileManager: fileManager)
                if presence == .readable { continue }
                guard presence != .invalid, let member = try? LampWritingWorkspaceLayout.contextPath(
                    folder: workspace.lastPathComponent, relativePath: path
                ) else {
                    unrepresentableCount += 1
                    continue
                }
                members.append(member)
                if presence == .unreadable { unreadableMembers.insert(member) }
            }
        }
        return ServerSourceInventory(
            members: members.sorted(), unreadableMembers: unreadableMembers,
            unrepresentableCount: unrepresentableCount, hasReadFailure: hasReadFailure
        )
    }

    /// Asks for every source this device has let go to the server. The way out
    /// of the lock above: once they have all arrived, sync may go anywhere.
    @discardableResult
    @LampWritingWorkspaceFiles
    public static func askForEverySourceOnTheServer(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> Int {
        var asked = 0
        for workspace in (try? workspaces(in: libraryRoot, fileManager: fileManager)) ?? [] {
            var ledger = LampWorkspaceFileLedger.load(in: workspace)
            let offloaded = ledger.contextPaths(withAct: .offloaded)
            guard !offloaded.isEmpty else { continue }
            for path in offloaded {
                // Not one something stands in the way of: it cannot land, and
                // its failure would stop the whole workspace's import, keeping
                // every other source behind it away too. Its row says so.
                guard sourcePresence(path, in: workspace, fileManager: fileManager) == .absent,
                      (try? LampWritingWorkspaceLayout.contextPath(
                          folder: workspace.lastPathComponent, relativePath: path
                      )) != nil,
                      !destinationIsObstructed(path, inContextOf: workspace)
                else { continue }
                ledger.noteWanted(LampWorkspaceFileLedger.contextKey(path))
                asked += 1
            }
            try? ledger.save(in: workspace)
        }
        return asked
    }

    /// Whether sync may be pointed at `destination` while offloads are held
    /// by `heldBy`: always to nowhere — turning sync off changes no server —
    /// and otherwise only back to that server.
    ///
    /// `heldBy` is the server the offloads were *made against*, written down
    /// when the first one began. It used to be inferred: any server this device
    /// had a confirmed record for was taken to hold the source. A record is a
    /// memory of one upload, though, and an old server's copy may since have
    /// been deleted or overwritten — switching back to it on the strength of
    /// that record would have left Download fetching the wrong version or
    /// nothing, while the only current copy sat on the server just left.
    public static func mayPointSync(at destination: String?, heldBy: String?) -> Bool {
        guard let heldBy, let destination else { return true }
        return destination == heldBy
    }

    /// Whether a pass's manifest may settle this device's offloads: only one
    /// from the server they were made against. Another server's manifest
    /// never counted them, and forgetting them on its word would make them
    /// vanish while their only copy sat on the server they went to.
    public static func mayReconcileOffloads(
        withManifestOf observed: String, heldBy: String?
    ) -> Bool {
        heldBy == nil || heldBy == observed
    }

    /// Every source this library is withholding, as published member paths:
    /// let go to the server, and no file here.
    ///
    /// Read from each workspace's own ledger rather than inferred from what
    /// is missing. A new device has done nothing to any source, so it withholds
    /// nothing and fetches the library's sources. Treating every missing
    /// source as offloaded once prevented a new device from fetching any.
    ///
    /// And only while there is no file: one back at the path — a fetch that
    /// landed, something new attached under the name — is this device's again,
    /// and withholding it would keep it from the server for ever.
    @LampWritingWorkspaceFiles
    public static func offloadedSources(
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        offloadedSources(
            under: LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager),
            fileManager: fileManager
        )
    }

    @LampWritingWorkspaceFiles
    static func offloadedSources(under root: URL, fileManager: FileManager) -> Set<String> {
        var paths: Set<String> = []
        for workspace in (try? workspaces(under: root, fileManager: fileManager)) ?? [] {
            // And one asked back that cannot land — something in its way —
            // which a download would only fail on, stopping the rest of the
            // workspace's import with it.
            // Never tool output: it is removed from the server whatever its
            // mark, and withholding it would strip the tombstone that
            // removal needs.
            for (path, act) in sourcesNotHere(in: workspace, fileManager: fileManager)
            where !LampWritingWorkspaceLayout.isToolOutput(relativePath: path)
                && (act == .offloaded
                    || (act == .wanted && destinationIsObstructed(path, inContextOf: workspace))) {
                guard let member = try? LampWritingWorkspaceLayout.contextPath(
                    folder: workspace.lastPathComponent, relativePath: path
                ), namesAsource(member) else { continue }
                paths.insert(member)
            }
        }
        return paths
    }

    /// Whether `path` is a published **source**:
    /// `Workspaces/<kind>/<workspace>/Context/<name...>`.
    ///
    /// Only `Context`. A workspace publishes documents, revisions,
    /// conversations and sources, and only the sources are the hundreds of
    /// megabytes a device may reasonably decline to hold. Nested names are
    /// allowed, unlike revisions, because a reader's sources come in folders.
    public static func namesAsource(_ path: String) -> Bool {
        let parts = LampPath.components(path, omittingEmptySubsequences: false)
        // The writing folder is required, as `namesARevision` requires it. A
        // custom skill is published by copying its whole tree under
        // `Workspaces/Skills/<skill>`, so a skill that keeps its own
        // `Context` folder would otherwise be classified as a reader's
        // sources — and a receiving device would take the skill while silently
        // leaving out files it needs.
        guard parts.count >= 5, parts[0] == portableDirectoryName,
              parts[1] == WritingFolder.perFile.rawValue,
              parts[3] == "Context",
              !parts[2].isEmpty, !parts[4].isEmpty
        else { return false }
        return true
    }

    /// Whether `path` is a published revision file of a *writing* workspace:
    /// `Workspaces/Writing/<workspace>/Revisions/<name>.json`.
    ///
    /// The writing folder is required, and not merely a folder called
    /// `Revisions` three deep. A custom skill is published by copying its
    /// whole directory with no extension filter at all, so
    /// `Workspaces/Skills/<skill>/Revisions/index.json` is a perfectly
    /// ordinary file of a skill's own — and claiming that as held would stop
    /// sync restoring it. Only `Writing` carries the write-once,
    /// compaction-only history this claim reasons about.
    static func namesARevision(_ path: String) -> Bool {
        let parts = LampPath.components(path, omittingEmptySubsequences: false)
        guard parts.count == 5,
              parts[0] == portableDirectoryName,
              parts[1] == WritingFolder.perFile.rawValue,
              parts[3] == revisionsDirectoryName,
              LampPath.hasSuffix(".json", in: parts[4]),
              !parts[2].isEmpty, parts[4].utf8.count > ".json".utf8.count
        else { return false }
        return true
    }

    /// The revision members this device holds the history of although no file
    /// sits at the path.
    ///
    /// Each workspace that has a missing member is asked for the names
    /// its own compaction retired. Only a member whose name is on that
    /// list can be claimed. No revisions are decoded. The pass reads
    /// one small file per workspace, and only for workspaces that have a
    /// missing member at all, so an unchanged library reads nothing.
    ///
    /// This replaced two guesses that stood in for the list and each left a
    /// hole a reviewer found: inferring supersession from *any* local history
    /// existing, which a single new edit in an emptied folder satisfied; and
    /// scanning every untagged merge's replaced ids, which decoded the whole
    /// library's history on every pass while holding the owner the editor
    /// queues behind. A record says *installed here once*; only the deleter
    /// can say *removed here deliberately*.
    /// `members` is a `Collection` on purpose: it is walked twice, once for
    /// the candidates and once to count folded spellings, and a single-pass
    /// sequence would be empty the second time — which would quietly reject
    /// every claim.
    @LampWritingWorkspaceFiles
    public static func revisionMembersHeldWithoutAFile(
        members: some Collection<String>,
        heldAsFiles: Set<String>,
        inLibraryAt libraryRoot: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        revisionMembersHeldWithoutAFile(
            members: members, heldAsFiles: heldAsFiles,
            under: LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager)
        )
    }

    @LampWritingWorkspaceFiles
    static func revisionMembersHeldWithoutAFile(
        members: some Collection<String>, heldAsFiles: Set<String>, under root: URL
    ) -> Set<String> {
        let missing = claimableRevisionMembers(among: members, heldAsFiles: heldAsFiles)
        guard !missing.isEmpty else { return [] }

        // Two missing members whose names fold alike are left to the pass.
        // A folded match could otherwise claim both on one retirement, and
        // the pass checks for case collisions only among the
        // *planned downloads* — which a claim has already taken them out of,
        // so the collision would go unreported and the other member, which
        // may be a revision a demotion needs, would be silently dropped.
        // Folded whole **paths**, and over every member with no file rather
        // than only the revisions among them. Counting basenames made two
        // workspaces' `autosave.json` look like a collision — so both were
        // left unclaimed and fetched for ever, the thing this is here to
        // stop — and missed a real collision with a name this claim filters
        // out before counting.
        var spellings: [String: Int] = [:]
        for path in members where !heldAsFiles.contains(path) {
            spellings[LampDevotionalAgentRevisionStore.foldedName(path), default: 0] += 1
        }

        var claimable: [String: Set<String>] = [:]
        var claimed: Set<String> = []
        for path in missing {
            guard let identifier = workspaceIdentifier(ofRevisionAt: path),
                  let name = LampPath.components(path, omittingEmptySubsequences: false).last
            else { continue }
            let names = claimable[identifier] ?? {
                let workspace = root.appendingPathComponent(identifier, isDirectory: true)
                let answer = LampDevotionalAgentRevisionStore.claimableRetiredNames(in: workspace)
                claimable[identifier] = answer
                return answer
            }()
            // The published name, folded, against the names compaction wrote
            // down — never an id parsed back out of the name. A revision file
            // is whatever the store called it: it writes
            // `<millis>-<uuid>.json` and accepts `<uuid>.json`, which sync's
            // own tests publish, and `storedRevisions` asks only for the
            // extension. So the only key with the store's own tolerance is
            // the name itself, and a matcher that parsed the convention broke
            // on the convention's second shape.
            guard spellings[LampDevotionalAgentRevisionStore.foldedName(path)] == 1 else { continue }
            let folded = LampDevotionalAgentRevisionStore.foldedName(name)
            if names.contains(folded) { claimed.insert(path) }
        }
        return claimed
    }

    /// The workspace a published revision belongs to, from its path.
    static func workspaceIdentifier(ofRevisionAt path: String) -> String? {
        guard namesARevision(path) else { return nil }
        return LampPath.components(path, omittingEmptySubsequences: false)[2]
    }

    /// The writing workspaces' folder under `Workspaces/`. A portable backup
    /// and the archive sync keep `Devotionals`, which every backup already
    /// made holds; the per-file sync layout calls it `Writing` since bundle
    /// format 4 (`LampSyncFolderLayout.writingWorkspacesDirectory`).
    public enum WritingFolder: String, Sendable {
        case backup = "Devotionals"
        case perFile = "Writing"
    }

    /// The writing workspaces this device keeps, each a directory of its own.
    ///
    /// The gather and the exporter read the same workspace directories.
    public static func workspaces(
        in libraryRoot: URL,
        fileManager: FileManager = .default
    ) throws -> [URL] {
        try workspaces(
            under: LampWritingWorkspace.root(libraryRootURL: libraryRoot, fileManager: fileManager),
            fileManager: fileManager
        )
    }

    private static func workspaces(under root: URL, fileManager: FileManager) throws -> [URL] {
        try workspaceChildren(under: root, fileManager: fileManager, options: [.skipsHiddenFiles]).filter(isSafeDirectory)
    }

    private static func workspaceChildren(
        under root: URL, fileManager: FileManager, options: FileManager.DirectoryEnumerationOptions
    ) throws -> [URL] {
        // Empty only where the folder is confirmed absent. `fileExists` and a
        // failed resource read both answer "nothing here" for a folder Lamp
        // has lost permission to search — and an inventory of nothing would
        // lift the lock that guards sources only on the server. Anything but
        // "no such file" throws, and every caller that guards the lock reads
        // a throw as unknown.
        var info = stat()
        guard lstat(root.path, &info) == 0 else {
            if errno == ENOENT { return [] }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            throw POSIXError(.ENOTDIR)
        }
        return try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: options
        )
    }

    /// Core's rule, which the phone keeps to as well.
    public static func isPortableDocument(_ url: URL) -> Bool {
        LampWritingWorkspaceLayout.isDocumentName(url.lastPathComponent)
    }

    public static func childFiles(
        of directory: URL,
        fileManager: FileManager
    ) throws -> [URL] {
        guard isSafeDirectory(directory) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { url in
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }

    public static func childFilesIfPresent(
        of directory: URL,
        fileManager: FileManager
    ) throws -> [URL] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try childFiles(of: directory, fileManager: fileManager)
    }

    public static func modificationTime(of url: URL) -> Int64 {
        LampWorkspaceFileLedger.milliseconds(LampFileModification.date(of: url) ?? .distantPast)
    }

    /// The workspace's own files that sync carries: top-level documents and
    /// everything in `context`, keyed as `LampWorkspaceFileLedger` keys them.
    public static func workspaceFiles(
        in workspace: URL,
        fileManager: FileManager
    ) throws -> [String: (url: URL, modified: Int64)] {
        var files: [String: (url: URL, modified: Int64)] = [:]
        for document in try childFilesIfPresent(of: workspace, fileManager: fileManager)
        where isPortableDocument(document) {
            files[LampWorkspaceFileLedger.documentKey(document.lastPathComponent)] =
                (document, modificationTime(of: document))
        }
        let context = workspace.appendingPathComponent("context", isDirectory: true)
        guard isSafeDirectory(context),
              let enumerator = fileManager.enumerator(
                at: context,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else { return files }
        let prefix = context.standardizedFileURL.path + "/"
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            // Tool output stays out of the ledger because it is not a source.
            if values.isDirectory == true,
               LampWritingWorkspaceLayout.toolFolders.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let path = url.standardizedFileURL.path
            guard values.isRegularFile == true, let relative = LampPath.removingPrefix(prefix, from: path) else { continue }
            files[LampWorkspaceFileLedger.contextKey(relative)] =
                (url, modificationTime(of: url))
        }
        return files
    }

    public static func isSafeDirectory(_ directory: URL) -> Bool {
        guard let values = try? directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}

/// What a reader has done to a source, as the pane and the sweep see it.
/// The ledger's own value, made public; see `LampWorkspaceFileLedger.acts`.
public enum LampWorkspaceSourceAct: String, Equatable, Sendable {
    case leaving, offloaded, wanted

    init(_ act: LampWorkspaceFileLedger.SourceAct) {
        switch act {
        case .leaving: self = .leaving
        case .offloaded: self = .offloaded
        case .wanted: self = .wanted
        }
    }
}
