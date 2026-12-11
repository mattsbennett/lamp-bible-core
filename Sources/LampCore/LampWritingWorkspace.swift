import Foundation
import LampModuleKit
#if canImport(Glibc)
import Glibc
#endif

/// The one owner of a writing workspace's tree: whatever writes or moves a
/// workspace's files as a whole (a preparation, a pane's own tree writes, a
/// sync pass taking a workspace in) runs on it, so none tears another's work.
/// Document intake also takes the file's lock, which it shares with
/// editor saves (`LampWritingDocumentStore`).
///
/// Deliberately not the main actor: the work is files, not drawing. Swift 5
/// mode makes an unannotated writer only a warning, which then runs on
/// whoever called it, so a test holds the writers to it
/// (`LampWritingWorkspaceOwnershipTests`, and the Mac's
/// `WorkspaceFileOwnershipTests`).
@globalActor
public actor LampWritingWorkspaceFiles {
    public static let shared = LampWritingWorkspaceFiles()
}

/// A combining mark at the start of a filename joins the preceding slash
/// into one Character. Match separators and prefixes without consuming it.
enum LampPath {
    static func components(_ path: String, omittingEmptySubsequences: Bool = true) -> [String] {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: omittingEmptySubsequences)
            .map { String(String.UnicodeScalarView($0)) }
    }

    static func removingPrefix(_ prefix: String, from path: String) -> String? {
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        return String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
    }

    static func hasSuffix(_ suffix: String, in path: String) -> Bool {
        path.utf8.suffix(suffix.utf8.count).elementsEqual(suffix.utf8)
    }
}

/// Where a writing's agent workspace lives, and what is in it.
///
/// The app has always known this; the helper now needs it too, because a tool
/// names a writing by its identifier and has to find the folder itself. The
/// derivation lives here so there is exactly one of it: two copies of a
/// path-deriving hash would not fail, they would quietly point at a different
/// folder, and the symptom would be a writing that appears to have no
/// workspace while its workspace sits beside it under another name.
///
/// A tool names a writing by identifier and never by path, which is what keeps
/// an outside app from reaching a file of its own choosing.
public enum LampWritingWorkspace {
    public static let draftFilename = "draft.md"
    public static let contextFilename = "DEVOTIONAL_CONTEXT.md"
    public static let identifierFilename = "DEVOTIONAL_ID"

    /// `<library>/AgentWorkspaces/Writing/<folder>`.
    public static func url(libraryRootURL: URL, writingID: String) -> URL {
        root(libraryRootURL: libraryRootURL)
            .appendingPathComponent(directoryName(for: writingID), isDirectory: true)
    }

    /// `<library>/AgentWorkspaces/Writing`, where every writing's workspace
    /// is, and the one place that says so: the app, its sync and the helper
    /// all ask here.
    ///
    /// It was `AgentWorkspaces/Devotionals` until writing was renamed with
    /// sync's bundle format 4, and the first ask in each process moves an
    /// earlier library's folder (`moveEarlierFolder`), so nothing that finds
    /// a workspace can look before the move.
    public static func root(libraryRootURL: URL, fileManager: FileManager = .default) -> URL {
        let workspaces = libraryRootURL.appendingPathComponent(workspacesFolder, isDirectory: true)
        let root = workspaces.appendingPathComponent(writingFolder, isDirectory: true)
        moveEarlierFolder(
            from: workspaces.appendingPathComponent("Devotionals", isDirectory: true), to: root,
            fileManager: fileManager
        )
        return root
    }

    /// The folders from a library down to every writing's workspace.
    static let workspacesFolder = "AgentWorkspaces"
    static let writingFolder = "Writing"

    /// Whether this path names a workspace in the writing workspace layout.
    public static func isWritingWorkspace(_ workspace: URL) -> Bool {
        let folder = workspace.standardizedFileURL
        let id = folder.lastPathComponent
        let writing = folder.deletingLastPathComponent()
        let workspaces = writing.deletingLastPathComponent()
        return !id.isEmpty && id != "/" && id != ".." && writing.lastPathComponent == writingFolder
            && workspaces.lastPathComponent == workspacesFolder
    }

    /// `AgentWorkspaces/Writing/<folder>`: the steps from a library down to
    /// a writing's workspace, worked out with nothing moved or made, for a
    /// reader that must leave the library as it is, as Slide Studio drawing
    /// a design's page does. `url` names the same folder, but asks `root`
    /// first, which may move an earlier library's folder.
    public static func steps(writingID: String) -> String {
        "\(workspacesFolder)/\(writingFolder)/\(directoryName(for: writingID))"
    }

    /// One move at a time in this process, held for the whole of it, so no
    /// caller is handed the new folder while the old is still being moved
    /// into it.
    private static let moving = NSLock()

    /// Moves `AgentWorkspaces/Devotionals` to `AgentWorkspaces/Writing` by
    /// renaming it, which keeps every file and the context files' hard links
    /// as they are. Where both are there, each workspace the new folder lacks
    /// is moved in, and one in both is left where it was rather than merged:
    /// nothing is deleted. The old folder goes only once it is empty, by a
    /// removal that refuses a folder anything was written into meanwhile. A
    /// symbolic link is never followed.
    ///
    /// Asked on every call, at the cost of one look for the old folder, so a
    /// move that failed is tried again, and a folder that appears later, from
    /// an older Lamp or a restore, is moved too. Never throws.
    static func moveEarlierFolder(from old: URL, to new: URL, fileManager: FileManager) {
        func isFolder(_ url: URL) -> Bool {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
        guard isFolder(old) else { return }
        moving.lock()
        defer { moving.unlock() }
        guard isFolder(old) else { return }
        if !fileManager.fileExists(atPath: new.path) {
            try? fileManager.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fileManager.moveItem(at: old, to: new)) != nil { return }
        }
        guard isFolder(new),
              let workspaces = try? fileManager.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)
        else { return }
        for workspace in workspaces where workspace.lastPathComponent != ".DS_Store" {
            let destination = new.appendingPathComponent(workspace.lastPathComponent, isDirectory: true)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            try? fileManager.moveItem(at: workspace, to: destination)
        }
        guard let left = try? fileManager.contentsOfDirectory(atPath: old.path),
              left.allSatisfy({ $0 == ".DS_Store" }) else { return }
        try? fileManager.removeItem(at: old.appendingPathComponent(".DS_Store"))
        // `rmdir` removes only an empty folder.
        _ = old.withUnsafeFileSystemRepresentation { $0.map { rmdir($0) } }
    }

    /// A folder name from an identifier, by core's rule, which the phone
    /// names a writing's documents' folder by too. A stored format: see
    /// `LampWritingWorkspaceLayout.directoryName(for:)`.
    public static func directoryName(for identifier: String) -> String {
        LampWritingWorkspaceLayout.directoryName(for: identifier)
    }

    /// Whether this writing has a workspace at all.
    ///
    /// A writing that has never been opened in its agent pane has none, and
    /// one is not made here: scaffolding a workspace means writing the context
    /// document and the agent instructions as Lamp writes them, which is Lamp's
    /// to do and cannot be done well while Lamp is closed.
    public static func exists(
        libraryRootURL: URL,
        writingID: String,
        fileManager: FileManager = .default
    ) -> Bool {
        let draft = url(libraryRootURL: libraryRootURL, writingID: writingID)
            .appendingPathComponent(draftFilename)
        return fileManager.fileExists(atPath: draft.path)
    }

    /// A writing that has a workspace, as a tool reports it.
    public struct Listed: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        /// The draft's first heading, or its first line of prose. Lamp keeps
        /// the authoritative title in the library; this is what the draft
        /// itself says, which is what an agent about to edit it should match.
        public let title: String?
        public let draftCharacters: Int
        public let hasContext: Bool
        public let changedAt: Date?
    }

    /// Every writing with a workspace, newest change first.
    ///
    /// Read from the folders rather than from the library, because having a
    /// workspace is exactly what makes a writing reachable by these tools, and
    /// the folder is what decides that. Each one records its own writing's
    /// identifier, so no name has to be derived backwards out of a folder.
    public static func listed(
        libraryRootURL: URL,
        fileManager: FileManager = .default
    ) -> [Listed] {
        let root = root(libraryRootURL: libraryRootURL, fileManager: fileManager)
        guard let folders = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var writings: [Listed] = []
        for folder in folders {
            let draft = folder.appendingPathComponent(draftFilename)
            guard fileManager.fileExists(atPath: draft.path),
                  let identifier = try? String(
                      contentsOf: folder.appendingPathComponent(identifierFilename),
                      encoding: .utf8
                  ).trimmingCharacters(in: .whitespacesAndNewlines),
                  !identifier.isEmpty
            else { continue }
            let text = (try? String(contentsOf: draft, encoding: .utf8)) ?? ""
            writings.append(Listed(
                id: identifier,
                title: title(ofDraft: text),
                draftCharacters: text.count,
                hasContext: fileManager.fileExists(
                    atPath: folder.appendingPathComponent(contextFilename).path
                ),
                changedAt: LampFileModification.date(of: draft)
            ))
        }
        return writings.sorted {
            ($0.changedAt ?? .distantPast) > ($1.changedAt ?? .distantPast)
        }
    }

    /// The draft's own title: its first Markdown heading, else its first line
    /// with words in it.
    public static func title(ofDraft draft: String) -> String? {
        for line in draft.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("#") {
                let heading = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                return heading.isEmpty ? nil : heading
            }
            return trimmed
        }
        return nil
    }

    public static func readDraft(
        libraryRootURL: URL,
        writingID: String
    ) throws -> String {
        try String(
            contentsOf: url(libraryRootURL: libraryRootURL, writingID: writingID)
                .appendingPathComponent(draftFilename),
            encoding: .utf8
        )
    }

    /// The context document Lamp wrote for the agent, when there is one. Absent
    /// rather than an error: a workspace without one is usable.
    public static func readContext(
        libraryRootURL: URL,
        writingID: String
    ) -> String? {
        try? String(
            contentsOf: url(libraryRootURL: libraryRootURL, writingID: writingID)
                .appendingPathComponent(contextFilename),
            encoding: .utf8
        )
    }
}
