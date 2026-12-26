import Foundation
import LampModuleKit

/// These counts are for a person to read. Nothing may act on them because
/// they can be wrong for a pass. A writing can be restored during the walk,
/// installed module IDs can compare equal as Swift strings, a module download
/// can fail this pass, or a database's metadata can name another ID.
public enum LampSyncWorkspaceInventory {
    public enum Kind: String, Sendable {
        case owned, leftover, unrecorded, unknown
    }

    public struct Count: Equatable, Sendable {
        public private(set) var files = 0
        /// Sum of known lengths. A withheld member may have no listing.
        public private(set) var bytes: Int64 = 0
        public private(set) var missingSizes = 0

        fileprivate mutating func add(_ size: Int64?) {
            files += 1
            if let size, size >= 0, size <= .max - bytes { bytes += size }
            else { missingSizes += 1 }
        }
    }

    public struct Contents: Equatable, Sendable {
        public fileprivate(set) var sources = Count()
        public fileprivate(set) var chats = Count()
        public fileprivate(set) var versions = Count()
        public fileprivate(set) var topLevel = Count()
        public fileprivate(set) var other = Count()

        fileprivate mutating func add(_ parts: [String], local: Bool, size: Int64?, hidden: Bool = false) -> String? {
            // Sync sends no hidden file, so one is never a source, chat or
            // version. It is still counted, as part of what the folder holds.
            if hidden {
                other.add(size)
                return nil
            }
            if parts.count > 1, parts.first == (local ? "context" : "Context") {
                let path = parts.dropFirst().joined(separator: "/")
                if !LampWritingWorkspaceLayout.isToolOutput(relativePath: path) {
                    sources.add(size)
                    return path
                }
            }
            if parts.count == 2, parts[0] == (local ? ".lamp" : "Conversations"),
               LampAgentChatTranscriptStore.isTranscriptFilename(parts[1]) {
                chats.add(size)
            } else if (local ? parts.dropLast() == [".lamp", "revisions"] : parts.dropLast() == ["Revisions"]),
                      let name = parts.last, LampPath.hasSuffix(".json", in: name.lowercased()) {
                versions.add(size)
            } else if parts.count == 1 || (!local && parts.count == 2 && parts[0] == "Documents") {
                topLevel.add(size)
            } else {
                other.add(size)
            }
            return nil
        }
    }

    public struct Folder: Equatable, Sendable {
        public let name: String
        public let kind: Kind
        public let title: String?
        /// Counts and source names are populated only for leftovers and unrecorded folders.
        public let disk: Contents
        public let manifest: Contents
        /// Relative names of live source members without a file here.
        public let serverOnly: [String]
        /// Explicit offloads are distinguished from members never fetched here.
        public let offloaded: [String]
        /// When the writing was deleted. An unrecorded folder can have one
        /// too, where the deletion counts for nothing at this server: it never
        /// had the writing from here, or another server gave the deletion.
        public internal(set) var deletedAt: Date? = nil
    }

    public struct Report: Equatable, Sendable {
        /// What couldn't be read, for a person to look into. The names
        /// belong on a screen and never in the log.
        public enum Gap: Equatable, Sendable {
            /// The server's record of deleted writings.
            case deletions
            /// The folder that holds the workspaces.
            case workspaces
            /// The library's own writings, deletions and pending moves.
            case writings
            /// The list of installed modules as a whole.
            case moduleList
            /// The file names of installed modules.
            case installs([String])
            /// The names of workspace folders whose own files can't be read,
            /// or that more than one writing ID leads to.
            case folders([String])
        }
        public let folders: [Folder]
        public let gaps: [Gap]
        public var incomplete: Bool { !gaps.isEmpty }

        func logTotals(_ log: LampSyncLog) {
            var counts: [Kind: Int] = [:]
            var away = 0
            for folder in folders {
                counts[folder.kind, default: 0] += 1
                away += folder.serverOnly.count
            }
            log(incomplete ? .warning : .notice,
                "Writing workspaces owned \(counts[.owned, default: 0]), leftover \(counts[.leftover, default: 0]), "
                + "unrecorded \(counts[.unrecorded, default: 0]), unknown \(counts[.unknown, default: 0]), "
                + "sources only on server \(away)", nil)
        }
    }

    struct Owners: Sendable {
        var held = Set<LampExactID>()
        var moving = Set<LampExactID>()
        /// No row, but a document saved since: held as an open writing's are.
        var awaiting = Set<LampExactID>()
        var ledger: [LampExactID: LampPersonalDeletionLedger.Entry] = [:]
        /// Deletions that aren't in force at this server, made here or heard
        /// from another.
        var setAside: [LampExactID: LampPersonalDeletionLedger.Entry] = [:]
        /// File names, since a module that can't be read has no other name here.
        var unreadableInstalls = Set<String>()
        var unreadableModuleList = false

        func index(
            open: Set<LampExactID>, directoryName: (String) -> String
        ) -> OwnerIndex {
            let open = open.union(awaiting)
            // Only protection follows filesystem equivalence. Each exact ID
            // still names its own folder and has its own deletion history.
            let heldKeys = Set(held.map { LampBookMediaFiles.fileSystemKey($0.string) })
            let openKeys = Set(open.map { LampBookMediaFiles.fileSystemKey($0.string) })
            let movingKeys = Set(moving.map { LampBookMediaFiles.fileSystemKey($0.string) })
            var index = OwnerIndex(unreadableInstalls: unreadableInstalls.sorted(), unreadableModuleList: unreadableModuleList)
            for id in held.union(open).union(moving).union(ledger.keys).union(setAside.keys) {
                let name = directoryName(id.string)
                if index.byName[name] != nil {
                    index.byName[name] = Owner(ambiguous: true)
                    continue
                }
                let key = LampBookMediaFiles.fileSystemKey(id.string)
                index.byName[name] = Owner(held: heldKeys.contains(key), open: openKeys.contains(key),
                                           moving: movingKeys.contains(key), entry: ledger[id],
                                           setAside: setAside[id])
            }
            return index
        }
    }

    struct OwnerIndex: Sendable {
        var byName: [String: Owner] = [:]
        var unreadableInstalls: [String] = []
        var unreadableModuleList = false
        var unreadableInstall: Bool { unreadableModuleList || !unreadableInstalls.isEmpty }
    }

    struct Owner: Sendable {
        var ambiguous = false
        var held = false
        var open = false
        var moving = false
        var entry: LampPersonalDeletionLedger.Entry?
        var setAside: LampPersonalDeletionLedger.Entry?

        var protected: Bool { held || open || moving }
        var deleted: Bool { entry?.isDeleted(itemModified: nil) == true }

        var deletedAt: Date? {
            [entry, setAside].lazy.compactMap { $0 }.first { $0.isDeleted(itemModified: nil) }?.deletedAt
                .map { Date(timeIntervalSince1970: Double($0) / 1_000) }
        }

        func kind(readable: Bool, unreadableInstall: Bool) -> Kind {
            // The module that can't be read may hold any writing not seen elsewhere.
            let uncertain = unreadableInstall && !protected
            return classify(readable: readable && !ambiguous && !uncertain, deleted: deleted,
                            held: held, open: open, moving: moving)
        }
    }

    static func classify(readable: Bool, deleted: Bool, held: Bool, open: Bool, moving: Bool) -> Kind {
        guard readable else { return .unknown }
        if held || open || moving { return .owned }
        return deleted ? .leftover : .unrecorded
    }

    /// These sizes come from the pass's existing opens and listings.
    struct Observed: Sendable {
        var exported: [String: (size: Int64, digest: String, inPlace: String?)] = [:]
        var listed: [String: (bytes: Int64, revision: String?)] = [:]

        func size(_ member: LampSyncLibraryManifest.Entry, record: LampSyncFileRecords.Record?) -> Int64? {
            if let size = listed[member.path], size.revision == member.revision { return size.bytes }
            guard let file = exported[member.path], let revision = member.revision,
                  record?.effectiveRevision == revision, record?.uploadedDigest == file.digest else { return nil }
            return file.size
        }
    }

    private struct Remote {
        var contents = Contents()
        var sources = Set<String>()
    }

    private struct Local {
        var contents = Contents()
        var sources = Set<String>()
        var offloaded = Set<String>()
        var title: String?
        var stamps: [(URL, LampFileIdentity)] = []
        var exported: [String: Int64] = [:]

        func current(_ sizes: [String: Int64]) -> Bool {
            exported == sizes && stamps.allSatisfy { (try? LampFileIdentity(url: $0.0)) == $0.1 }
        }
    }

    /// Only the previous inventory of this library is retained. Changes to
    /// membership invalidate a directory, in-place source and revision edits
    /// are visible in the gather, and other local files have their own stamps.
    @LampWritingWorkspaceFiles
    final class Walk {
        nonisolated init() {}
        private var cache: [String: Local] = [:]

        func report(
            library: LampLibrary, source: String, manifest: LampSyncLibraryManifest,
            observed: Observed = .init(), records: LampSyncFileRecords = .init(),
            unreadableLedger: Bool = false, open: Set<LampExactID> = [],
            fileManager: FileManager = .default
        ) async throws -> Report {
            try Task.checkCancellation()
            let root = library.rootURL
            let (remote, sizes) = await Self.byFolder(manifest, observed)

            let disk = try? Self.directories(root, fileManager)
            let names = Set(disk?.keys.map { $0 } ?? []).union(remote.keys)
            var owners: OwnerIndex? = unreadableLedger ? nil : OwnerIndex()
            if !names.isEmpty && !unreadableLedger {
                owners = try? await library.workspaceOwnerIndex(open: open)
            }
            try Task.checkCancellation()
            let readable = disk != nil && owners != nil
            let unreadableInstall = owners?.unreadableInstall == true
            var folders: [Folder] = []
            var fresh: [String: Local] = [:]
            var unreadableFolders: [String] = []
            for name in names.sorted() {
                try Task.checkCancellation()
                let owner = owners?.byName[name] ?? Owner()
                var kind = owner.kind(readable: readable, unreadableInstall: unreadableInstall)
                if owner.ambiguous { unreadableFolders.append(name) }
                var local = Local()
                // An owned folder's contents aren't shown, so nothing in it is read.
                if kind == .leftover || kind == .unrecorded, let workspace = disk?[name] {
                    do {
                        let sizes = sizes[name] ?? [:]
                        if let known = cache[name], known.current(sizes) {
                            local = known
                            fresh[name] = known
                        } else {
                            let ledger = try Self.ledger(in: workspace, fileManager: fileManager)
                            local = try Self.scan(workspace, sizes: sizes, fileManager: fileManager)
                            local.exported = sizes
                            local.offloaded = Set(ledger.contextPaths(withAct: .offloaded))
                            fresh[name] = local
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        kind = .unknown
                        unreadableFolders.append(name)
                    }
                }
                var members = Remote()
                if kind == .leftover || kind == .unrecorded {
                    for (member, parts) in remote[name] ?? [] {
                        let size = observed.size(member, record: records.record(member.path, in: source))
                        if let path = members.contents.add(parts, local: false, size: size) {
                            members.sources.insert(path)
                        }
                    }
                }
                folders.append(Folder(
                    name: name, kind: kind, title: local.title, disk: local.contents, manifest: members.contents,
                    serverOnly: members.sources.subtracting(local.sources).sorted(),
                    offloaded: local.offloaded.subtracting(local.sources).sorted(),
                    deletedAt: owner.deletedAt))
            }
            try Task.checkCancellation()
            cache = fresh
            var gaps: [Report.Gap] = []
            if unreadableLedger { gaps.append(.deletions) }
            if disk == nil { gaps.append(.workspaces) }
            if owners == nil && !unreadableLedger { gaps.append(.writings) }
            if let owners {
                if owners.unreadableModuleList { gaps.append(.moduleList) }
                if !owners.unreadableInstalls.isEmpty { gaps.append(.installs(owners.unreadableInstalls)) }
            }
            if !unreadableFolders.isEmpty { gaps.append(.folders(unreadableFolders)) }
            return Report(folders: folders, gaps: gaps)
        }

        // The manifest can name thousands of files. Sorting them by folder
        // stays off the actor that saves drafts and chats.
        nonisolated private static func byFolder(
            _ manifest: LampSyncLibraryManifest, _ observed: Observed
        ) async -> (
            remote: [String: [(member: LampSyncLibraryManifest.Entry, parts: [String])]],
            sizes: [String: [String: Int64]]
        ) {
            var remote: [String: [(member: LampSyncLibraryManifest.Entry, parts: [String])]] = [:]
            let prefix = LampSyncFolderLayout.writingWorkspacesDirectory + "/"
            for member in manifest.members where member.path.utf8.starts(with: prefix.utf8) {
                let parts = LampPath.components(member.path)
                if parts.count > 3 { remote[parts[2], default: []].append((member, Array(parts.dropFirst(3)))) }
            }
            var sizes: [String: [String: Int64]] = [:]
            for (path, file) in observed.exported {
                guard let local = file.inPlace else { continue }
                let parts = LampPath.components(path)
                if parts.count > 3 { sizes[parts[2], default: [:]][local] = file.size }
            }
            return (remote, sizes)
        }

        private static func directories(_ root: URL, _ fm: FileManager) throws -> [String: URL] {
            // Asking the normal root accessor can move a legacy workspace.
            let parent = root.appendingPathComponent(LampWritingWorkspace.workspacesFolder, isDirectory: true)
            let writing = parent.appendingPathComponent(LampWritingWorkspace.writingFolder, isDirectory: true)
            for directory in [parent, writing] {
                do {
                    guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
                    else { throw CocoaError(.fileReadUnknown) }
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                    return [:]
                }
            }
            var result: [String: URL] = [:]
            for url in try fm.contentsOfDirectory(
                at: writing, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
            ) {
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
                    result[url.lastPathComponent] = url
                }
            }
            return result
        }

        private static func ledger(in workspace: URL, fileManager: FileManager) throws -> LampWorkspaceFileLedger {
            guard LampWorkspaceSources.isSafeDirectory(workspace) else { throw CocoaError(.fileReadUnknown) }
            let directory = workspace.appendingPathComponent(".lamp", isDirectory: true)
            do {
                guard try fileManager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
                else { throw CocoaError(.fileReadUnknown) }
                _ = try LampFileIdentity(regularFileAt: directory.appendingPathComponent("sync-files.json"))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return .init()
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                return .init()
            }
            guard let ledger = LampWorkspaceFileLedger.loadIfReadable(in: workspace) else {
                throw CocoaError(.fileReadUnknown)
            }
            return ledger
        }

        private static func scan(_ workspace: URL, sizes: [String: Int64], fileManager: FileManager) throws -> Local {
            var local = Local()
            var pending: [(url: URL, path: [String], hidden: Bool)] = [(workspace, [], false)]
            while let (directory, path, inHidden) = pending.popLast() {
                local.stamps.append((directory, try LampFileIdentity(url: directory)))
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isHiddenKey]
                for file in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) {
                    // One workspace can hold thousands of files, and a
                    // cancelled pass is waiting for this to stop.
                    try Task.checkCancellation()
                    let values = try file.resourceValues(forKeys: keys)
                    let parts = path + [file.lastPathComponent]
                    // The version and chat stores live under the
                    // workspace's own .lamp folder, which is hidden too.
                    // Linux reports no file as hidden, so the name counts as well.
                    let dotted = file.lastPathComponent.utf8.first == UInt8(ascii: ".")
                    let hidden = inHidden || ((values.isHidden == true || dotted) && parts != [".lamp"])
                    if values.isSymbolicLink == true {
                        if parts == [".lamp"] || parts == [".lamp", "sync-files.json"] { throw CocoaError(.fileReadUnknown) }
                        local.contents.other.add(nil)
                    } else if values.isDirectory == true {
                        pending.append((file, parts, hidden))
                    } else if values.isRegularFile == true {
                        if let source = local.contents.add(
                            parts, local: true, size: values.fileSize.map(Int64.init), hidden: hidden) {
                            local.sources.insert(source)
                        }
                        // The gather already observes each in-place file. For
                        // other files a directory stamp alone misses an edit.
                        if sizes[file.path] == nil {
                            local.stamps.append((file, try LampFileIdentity(regularFileAt: file)))
                            if parts == [LampWritingWorkspace.draftFilename] {
                                let handle = try FileHandle(forReadingFrom: file)
                                defer { try? handle.close() }
                                let data = try handle.read(upToCount: 64 * 1024) ?? Data()
                                local.title = LampWritingWorkspace.title(ofDraft: String(decoding: data, as: UTF8.self))
                            }
                        }
                    } else {
                        throw CocoaError(.fileReadUnknown)
                    }
                }
            }
            return local
        }
    }
}
