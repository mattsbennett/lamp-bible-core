import Foundation
import LampModuleKit

/// What the pass's log says of the writings' folders, and what tells a client
/// whether to check them again another day. Nothing may be removed by it,
/// because it can be wrong for a pass. A writing can be restored during the walk,
/// installed module IDs can compare equal as Swift strings, a module download
/// can fail this pass, or a database's metadata can name another ID.
public enum LampSyncWorkspaceInventory {
    public enum Kind: String, Sendable {
        case owned, leftover, unrecorded, unknown
    }

    public struct Folder: Equatable, Sendable {
        public let name: String
        public let kind: Kind
        /// Read, as `serverOnly` is, only for leftovers and unrecorded folders.
        public let title: String?
        /// Relative names of live source members without a file here.
        public let serverOnly: [String]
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
            for id in held.union(open).union(moving).union(ledger.keys) {
                let name = directoryName(id.string)
                if index.byName[name] != nil {
                    index.byName[name] = Owner(ambiguous: true)
                    continue
                }
                let key = LampBookMediaFiles.fileSystemKey(id.string)
                index.byName[name] = Owner(held: heldKeys.contains(key), open: openKeys.contains(key),
                                           moving: movingKeys.contains(key), entry: ledger[id])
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

        var protected: Bool { held || open || moving }
        var deleted: Bool { entry?.isDeleted(itemModified: nil) == true }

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

    private struct Local {
        var sources = Set<String>()
        var title: String?
        var stamps: [(URL, LampFileIdentity)] = []

        var isCurrent: Bool { stamps.allSatisfy { (try? LampFileIdentity(url: $0.0)) == $0.1 } }
    }

    /// Only the previous inventory of this library is retained. Changes to
    /// membership invalidate a directory, and the files that are read have
    /// their own stamps.
    @LampWritingWorkspaceFiles
    final class Walk {
        nonisolated init() {}
        private var cache: [String: Local] = [:]

        func report(
            library: LampLibrary, manifest: LampSyncLibraryManifest,
            unreadableLedger: Bool = false, open: Set<LampExactID> = [],
            fileManager: FileManager = .default
        ) async throws -> Report {
            try Task.checkCancellation()
            let root = library.rootURL
            let remote = await Self.sourcesByFolder(manifest)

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
                // Nothing is said of an owned folder's contents, so none is read.
                if kind == .leftover || kind == .unrecorded, let workspace = disk?[name] {
                    do {
                        if let known = cache[name], known.isCurrent {
                            local = known
                            fresh[name] = known
                        } else {
                            try Self.checkLedger(in: workspace, fileManager: fileManager)
                            local = try Self.scan(workspace, fileManager: fileManager)
                            fresh[name] = local
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        kind = .unknown
                        unreadableFolders.append(name)
                    }
                }
                let sources = kind == .leftover || kind == .unrecorded ? remote[name] ?? [] : []
                folders.append(Folder(
                    name: name, kind: kind, title: local.title,
                    serverOnly: sources.subtracting(local.sources).sorted()))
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
        nonisolated private static func sourcesByFolder(_ manifest: LampSyncLibraryManifest) async -> [String: Set<String>] {
            var remote: [String: Set<String>] = [:]
            let prefix = LampSyncFolderLayout.writingWorkspacesDirectory + "/"
            for member in manifest.members where member.path.utf8.starts(with: prefix.utf8) {
                let parts = LampPath.components(member.path)
                guard parts.count > 3 else { continue }
                // A folder counts whatever the server has of it.
                remote[parts[2], default: []].formUnion(source(Array(parts.dropFirst(3)), in: "Context").map { [$0] } ?? [])
            }
            return remote
        }

        /// A source's name within its folder, or nil for any other file.
        nonisolated private static func source(_ parts: [String], in directory: String) -> String? {
            guard parts.count > 1, parts[0] == directory else { return nil }
            let path = parts.dropFirst().joined(separator: "/")
            return LampWritingWorkspaceLayout.isToolOutput(relativePath: path) ? nil : path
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

        private static func checkLedger(in workspace: URL, fileManager: FileManager) throws {
            guard LampWorkspaceSources.isSafeDirectory(workspace) else { throw CocoaError(.fileReadUnknown) }
            let directory = workspace.appendingPathComponent(".lamp", isDirectory: true)
            do {
                guard try fileManager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
                else { throw CocoaError(.fileReadUnknown) }
                _ = try LampFileIdentity(regularFileAt: directory.appendingPathComponent("sync-files.json"))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                return
            }
            guard LampWorkspaceFileLedger.loadIfReadable(in: workspace) != nil else { throw CocoaError(.fileReadUnknown) }
        }

        private static func scan(_ workspace: URL, fileManager: FileManager) throws -> Local {
            var local = Local()
            var pending: [(url: URL, path: [String])] = [(workspace, [])]
            while let (directory, path) = pending.popLast() {
                local.stamps.append((directory, try LampFileIdentity(url: directory)))
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
                for file in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) {
                    // One workspace can hold thousands of files, and a
                    // cancelled pass is waiting for this to stop.
                    try Task.checkCancellation()
                    let values = try file.resourceValues(forKeys: keys)
                    let parts = path + [file.lastPathComponent]
                    if values.isSymbolicLink == true {
                        if parts == [".lamp"] || parts == [".lamp", "sync-files.json"] { throw CocoaError(.fileReadUnknown) }
                    } else if values.isDirectory == true {
                        pending.append((file, parts))
                    } else if values.isRegularFile == true {
                        if let source = Self.source(parts, in: "context") { local.sources.insert(source) }
                        // Of what is read, a directory stamp alone misses an edit.
                        let isDraft = parts == [LampWritingWorkspace.draftFilename]
                        if isDraft || parts == [".lamp", "sync-files.json"] {
                            local.stamps.append((file, try LampFileIdentity(regularFileAt: file)))
                        }
                        if isDraft {
                            let handle = try FileHandle(forReadingFrom: file)
                            defer { try? handle.close() }
                            let data = try handle.read(upToCount: 64 * 1024) ?? Data()
                            local.title = LampWritingWorkspace.title(ofDraft: String(decoding: data, as: UTF8.self))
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
