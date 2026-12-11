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

    private func skillStoreDeclarations() throws -> [(name: String, isOwned: Bool)] {
        let source = try source("Sources/LampCore/LampWorkspaceSkillStore.swift")
        let start = try #require(source.range(of: "public enum LampWorkspaceSkillStore {"))
        let end = try #require(source.range(of: "\n}\n", range: start.upperBound..<source.endIndex))
        let lines = source[start.upperBound..<end.lowerBound].components(separatedBy: "\n")
        let prefix = "public static func "
        var declarations: [(name: String, isOwned: Bool)] = []
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(prefix) else { continue }
            let name = trimmed.dropFirst(prefix.count).prefix { $0 != "(" && $0 != "<" && !$0.isWhitespace }
            let previous = index > 0 ? lines[index - 1].trimmingCharacters(in: .whitespaces) : ""
            declarations.append((String(name), previous == "@LampWritingWorkspaceFiles"))
        }
        return declarations
    }

    @Test func everySkillStoreFunctionHasAnOwnerOrAnExemption() throws {
        let unowned = try skillStoreDeclarations()
            .filter { !$0.isOwned && Self.skillStoreExemptions[$0.name] == nil }
            .map(\.name)
        #expect(
            unowned.isEmpty,
            """
            Annotate each LampWorkspaceSkillStore function with @LampWritingWorkspaceFiles \
            or give its exemption a reason. Missing: \(unowned.joined(separator: ", "))
            """
        )
    }

    @Test func everySkillStoreExemptionNamesADeclaration() throws {
        let declared = Set(try skillStoreDeclarations().map(\.name))
        let stale = Set(Self.skillStoreExemptions.keys).subtracting(declared).sorted()
        #expect(stale.isEmpty, "Stale skill store exemptions: \(stale.joined(separator: ", "))")
    }

    /// A workspace tree writer or a read serialised with it names the owner
    /// on the line before its declaration.
    @Test(arguments: [
        ("Sources/LampCore/LampSyncRemovedModules.swift", "static func queueToolOutput("),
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
