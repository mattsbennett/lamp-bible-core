import Foundation
import Testing

/// A writing workspace's tree has one owner, `LampWritingWorkspaceFiles`, so a
/// preparation, a pane's own writes and a sync pass taking a workspace in
/// cannot interleave. Nothing in the language holds that here: in Swift 5
/// mode an unannotated writer is a warning and runs on whoever called it. So
/// this reads the source, as the Mac's `WorkspaceFileOwnershipTests` does for
/// its writers.
struct LampWritingWorkspaceOwnershipTests {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The owner exists, and is an actor of its own rather than the main one
    /// under a new name: it serialises file work, and on the main actor it
    /// would serialise drawing with it.
    @Test func theOwnerIsItsOwnActor() throws {
        let source = try source("Sources/LampCore/LampWritingWorkspace.swift")
        let declaration = try #require(source.range(of: "public actor LampWritingWorkspaceFiles"))
        #expect(source[..<declaration.lowerBound].hasSuffix("@globalActor\n"))
    }

    private static let skillStoreExemptions = [
        "catalogDirectory": "builds a path",
        "selectionURL": "builds a path",
        "bundledSkillNames": "reads Lamp's table of its own skills, touching nothing",
        "isReferencePath": "checks a path it is handed, touching nothing",
        "skillFileSavedAt": "compares a digest it is handed with records it is handed, touching nothing",
        "isValidSkillName": "checks a name, touching nothing",
        "isPlainSkill": "reads a skill folder to compare it, writing nothing; the Terminal check calls it on the owner",
        "codexSkillsDirectory": "builds a path",
        "claudeSkillsDirectory": "builds a path",
        "installBundledSkills": """
            installs into whatever skills directories it is given, and \
            the reader's chat workspaces are its other caller. The \
            writing-workspace paths that reach it are on the owner \
            themselves.
            """,
        "treeDigest": "reads a skill tree to compare it, writing nothing",
    ]

    private struct Surface {
        let file: String
        let declaration: String
        let exemptions: [String: String]
        var indent = "    "
    }

    private static let skillStore = Surface(
        file: "LampWorkspaceSkillStore.swift",
        declaration: "public enum LampWorkspaceSkillStore {",
        exemptions: skillStoreExemptions
    )

    private static let workspaceFiles: [Surface] = [
        Surface(
            file: "LampWorkspaceSync.swift",
            declaration: "public enum LampWorkspaceSync {",
            exemptions: [:]
        ),
        Surface(
            file: "LampSyncWorkspaceSources.swift",
            declaration: "public enum LampWorkspaceSources {",
            exemptions: [
                "namesAsource": "reads a published path after the gather has described the workspace, opening nothing",
                "mayReconcileOffloads": "compares two server names it is handed and opens nothing",
                "mayPointSync": """
                    compares two server names it is handed and opens nothing. Settings call it on the main actor \
                    as a change is made, and a hop to the owner there would cost a frame.
                    """,
                "claimableRevisionMembers": """
                    compares two sets of paths it is handed and opens nothing. Its name is distinct from \
                    `revisionMembersHeldWithoutAFile`, which reads the workspace's history on the owner.
                    """,
                "sourceRemoval": "compares a gathered digest and live observation in memory",
                "isHere": "checks file presence, writing nothing",
                "isReadableSource": "checks a source path and read access, writing nothing",
                "reachesWithoutALink": "checks path components for links, writing nothing",
                "destinationIsObstructed": "checks the types of files along a path, writing nothing",
                "workspaces": "lists directories after the shared workspace root handles legacy migration under its own lock",
                "workspaceFiles": "lists files and reads their modification times, writing nothing",
                "isPortableDocument": "checks a filename and opens nothing",
                "childFiles": "lists plain files in a directory, writing nothing",
                "childFilesIfPresent": "lists plain files in a directory that exists, writing nothing",
                "modificationTime": "reads a file's modification time, writing nothing",
                "isSafeDirectory": "checks whether a path is a plain directory, writing nothing",
            ]
        ),
        Surface(
            file: "LampSyncWorkspaceFileLedger.swift",
            declaration: "public struct LampWorkspaceFileLedger:",
            exemptions: [
                "place": "formats an identity it is handed",
                "documentKey": "normalizes a filename into a key",
                "normalized": "normalizes a key",
                "contextKey": "makes a ledger key from a path",
                "contextPath": "extracts a relative path from a ledger key",
                "documentName": "extracts a filename from a ledger key",
                "isContextKey": "checks a key prefix",
                "isDocumentKey": "checks a key prefix",
                "milliseconds": "converts a date to a timestamp",
                "load": "reads a ledger file, writing nothing",
                "loadIfReadable": "reads a ledger file, writing nothing",
                "portable": "reads a portable ledger file, writing nothing",
                "isDeleted": "compares timestamps in memory",
                "isNewHere": "compares timestamps in memory",
                "contextActs": "reads source acts in memory",
                "recordDeletion": "changes only the in-memory ledger",
                "noteAttached": "changes only the in-memory ledger",
                "noteOffloaded": "changes only the in-memory ledger",
                "noteWanted": "changes only the in-memory ledger",
                "noteLeaving": "changes only the in-memory ledger",
                "forgetAct": "changes only the in-memory ledger",
                "noteChanges": "changes only the in-memory ledger",
                "noteSynced": "changes only the in-memory ledger",
                "recordSynced": "changes only the in-memory ledger",
                "merge": "changes only the in-memory ledger",
            ]
        ),
        Surface(
            file: "LampSyncWorkspaceFileLedger.swift",
            declaration: "public struct Portable: Codable, Equatable {",
            exemptions: [:],
            indent: "        "
        ),
        Surface(
            file: "LampWorkspaceContextFileStore.swift",
            declaration: "public enum LampWorkspaceContextFileStore {",
            exemptions: [:]
        ),
        Surface(
            file: "LampWorkspaceTextFileStore.swift",
            declaration: "public enum LampWorkspaceTextFileStore {",
            exemptions: [
                "isMarkdown": "checks a path extension and opens nothing",
                "normalizedMarkdownFilename": "normalizes a filename and opens nothing",
                "snapshots": "lists and reads documents, writing nothing",
                "relativePath": "resolves where a file sits in the workspace, writing nothing",
                "editableText": "decodes supplied bytes without opening or writing a file",
                "observeOpened": "reads an opened route and its generation under the document lock",
                "openableSnapshot": "reads one text file, writing nothing",
                "createMarkdownDocument": "ensures the directory exists and creates one document without overwriting a file",
                "write": "uses the document store's single-file save",
            ]
        ),
    ]

    private func declarations(on surface: Surface) throws -> [(name: String, isOwned: Bool)] {
        let source = try source("Sources/LampCore/\(surface.file)")
        let start = try #require(source.range(of: surface.declaration))
        let closingIndent = surface.indent.dropLast(4)
        let end = try #require(source.range(of: "\n\(closingIndent)}\n", range: start.upperBound..<source.endIndex))
        let lines = source[start.upperBound..<end.lowerBound].components(separatedBy: "\n")
        let prefixes = ["public static func ", "public mutating func ", "public func "]
        var declarations: [(name: String, isOwned: Bool)] = []
        for (index, line) in lines.enumerated() {
            guard line.hasPrefix(surface.indent) else { continue }
            let declaration = line.dropFirst(surface.indent.count)
            guard let prefix = prefixes.first(where: { declaration.hasPrefix($0) }) else { continue }
            let name = declaration.dropFirst(prefix.count).prefix { $0 != "(" && $0 != "<" && !$0.isWhitespace }
            let previous = index > 0 ? lines[index - 1] : ""
            declarations.append((String(name), previous == surface.indent + "@LampWritingWorkspaceFiles"))
        }
        return declarations
    }

    @Test func everySkillStoreFunctionHasAnOwnerOrAnExemption() throws {
        try checkOwnership(of: [Self.skillStore])
    }

    @Test func everyWorkspaceFileFunctionHasAnOwnerOrAnExemption() throws {
        try checkOwnership(of: Self.workspaceFiles)
    }

    private func checkOwnership(of surfaces: [Surface]) throws {
        for surface in surfaces {
            let unowned = try declarations(on: surface)
                .filter { !$0.isOwned && surface.exemptions[$0.name] == nil }
                .map(\.name)
            #expect(
                unowned.isEmpty,
                """
                Annotate each function in \(surface.declaration) with @LampWritingWorkspaceFiles \
                or give its exemption a reason. Missing: \(unowned.joined(separator: ", "))
                """
            )
        }
    }

    @Test func everySkillStoreExemptionNamesADeclaration() throws {
        try checkExemptions(on: [Self.skillStore])
    }

    @Test func everyWorkspaceFileExemptionNamesADeclaration() throws {
        try checkExemptions(on: Self.workspaceFiles)
    }

    private func checkExemptions(on surfaces: [Surface]) throws {
        for surface in surfaces {
            let declared = Set(try declarations(on: surface).map(\.name))
            let stale = Set(surface.exemptions.keys).subtracting(declared).sorted()
            #expect(stale.isEmpty, "Stale exemptions in \(surface.declaration) \(stale.joined(separator: ", "))")
        }
    }

    /// Both synchronous writers delegate publication. The intake race in
    /// LampWritingDocumentStoreTests checks that each takes the same lock.
    @Test func anOpenedFileSaveUsesTheDocumentStoresLock() throws {
        let editor = try source("Sources/LampCore/LampWorkspaceTextFileStore.swift")
        let start = try #require(editor.range(of: "public static func write("))
        let saves = editor[start.lowerBound...]
        #expect(saves.contains("LampWritingDocumentStore.writeOpened("))
        #expect(!saves.contains(".write(to:"))
    }

    /// A workspace tree writer or a read serialised with it names the owner
    /// on the line before its declaration.
    @Test(arguments: [
        ("Sources/LampCore/LampSyncLocalFiles.swift", "public static func workspaceFiles("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func exportConversations("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func importConversations("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "static func recordDocumentDeletions("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func copyTree("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func mergeTree("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func copyPreservingModificationDate(\n        from source: URL,\n        to destination: URL,\n        recordingUnder"),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func copyPreservingModificationDate(\n        from source: URL,\n        to destination: URL,\n        fileManager"),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func mergeDocument("),
        ("Sources/LampCore/LampWorkspaceSync.swift", "private static func mergeFile("),
        ("Sources/LampCore/LampSyncRemovedModules.swift", "static func queueToolOutput("),
        ("Sources/LampCore/LampSyncLibrarySide.swift", "private func takeInDocument("),
        ("Sources/LampCore/LampSyncLibrarySide.swift", "private func removeContextFile("),
        ("Sources/LampCore/LampWorkspaceSourceOffload.swift", "public static func workspaces("),
        ("Sources/LampCore/LampWorkspaceSourceOffload.swift", "public static func rows(\n        inWorkspaceAt"),
        ("Sources/LampCore/LampWorkspaceSourceOffload.swift", "public static func verify("),
        ("Sources/LampCore/LampWorkspaceSourceOffload.swift", "static func lastActivity("),
        ("Sources/LampCore/LampWorkspaceSourceOffload.swift", "static func contextRelativePaths("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func unlinkVerifiedFile("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func validatedContextDirectory("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func addDirectoryContents("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func materialize("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func ensureObject("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func finishRemoval("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func pruneObjects("),
        ("Sources/LampCore/LampWorkspaceContextFileStore.swift", "private static func makeReadOnly("),
        ("Sources/LampCore/LampSyncLibrarySide.swift", "private func removeDocument("),
        ("Sources/LampCore/LampWritingDocumentStore.swift", "static func writeOpened(\n"),
        ("Sources/LampCore/LampWritingDocumentStore.swift", "public static func mergeDownloaded("),
        ("Sources/LampCore/LampWritingDocumentStore.swift", "public static func removeDownloaded("),
        ("Sources/LampCore/LampSyncWorkspaceFileLedger.swift", "static func lastSyncHeld("),
        ("Sources/LampCore/LampSyncWorkspaceFileLedger.swift", "static func didSync("),
    ])
    func eachWriterIsOnTheOwner(file: String, declaration: String) throws {
        let source = try source(file)
        let found = try #require(source.range(of: declaration), "\(declaration) is gone from \(file)")
        // The whole line above the declaration's own, past its indent.
        let above = source[..<found.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        let before = above.last ?? ""
        #expect(before.contains("@LampWritingWorkspaceFiles"), "\(declaration) is off the owner")
    }
}
