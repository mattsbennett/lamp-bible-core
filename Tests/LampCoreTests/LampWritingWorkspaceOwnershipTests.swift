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

    /// A workspace tree writer or a read serialised with it names the owner
    /// on the line before its declaration.
    @Test(arguments: [
        ("Sources/LampCore/LampSyncRemovedModules.swift", "static func queueToolOutput("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func restoreSkillCopies("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func skillCopyDigests("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func skillCopyPaths("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func tickedSkillNames("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func catalogSkills("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func enabledSkillNames("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func builtInSkillsOff("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func setBuiltInSkill("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func migrateWorkspaceSkills("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func migrateAllWorkspaces("),
        (
            "Sources/LampCore/LampWorkspaceSkillStore.swift",
            "static func saveSkill(\n        name: String,\n        description: String,\n        instructions: String,\n        in libraryRootURL:"
        ),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func enableSkill("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func disableSkill("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func synchronizeWorkspace("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func markdownFiles(\n        ofSkill"),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func saveReference("),
        (
            "Sources/LampCore/LampWorkspaceSkillStore.swift",
            "static func saveSkill(\n        name: String,\n        description: String,\n        instructions: String,\n        references:"
        ),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func removeReference("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func deleteSkill("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func removeDeletedSkillFile("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func installReaderSkills("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func synchronizeAllEnabledWorkspaces("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func applySelectionData("),
        ("Sources/LampCore/LampWorkspaceSkillStore.swift", "static func importLegacySkill("),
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
