import Foundation
import LampModuleKit
import Testing
@testable import LampCore

struct LampWorkspaceFileTests {
    /// A file past the limit is told apart without being read, and is
    /// never taken for Lamp's: an agent can't make each turn's check read
    /// as much as it likes.
    @Test func aHugeFileIsNotRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("AGENTS.md")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        // Sparse: no bytes are written to make it this long.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(LampWorkspaceFile.digestByteLimit) + 1)
        try handle.close()
        // Unreadable, so a digest that opened it would say so.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        #expect(LampWorkspaceFile.digest(at: "AGENTS.md", in: folder)?.hasPrefix("large:") == true)
        #expect(!LampWorkspaceFile.holds(Data("# Lamp".utf8), at: "AGENTS.md", in: folder))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try Data("# Lamp".utf8).write(to: url)
        #expect(LampWorkspaceFile.digest(at: "AGENTS.md", in: folder)?.hasPrefix("file:") == true)
        #expect(LampWorkspaceFile.holds(Data("# Lamp".utf8), at: "AGENTS.md", in: folder))
    }

    /// Past what is left of the budget a file is told by size, identity and
    /// date, unread; within it, by its bytes, which are counted.
    @Test func aFilePastTheBudgetIsNotRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(repeating: 1, count: 100).write(to: folder.appendingPathComponent("big"))
        try Data(repeating: 1, count: 5).write(to: folder.appendingPathComponent("small"))
        let budget = LampWorkspaceFile.ReadBudget(10)
        #expect(LampWorkspaceFile.digest(at: "big", in: folder, budget: budget)?.hasPrefix("large:") == true)
        #expect(budget.spent == 0)
        #expect(LampWorkspaceFile.digest(at: "small", in: folder, budget: budget)?.hasPrefix("file:") == true)
        #expect(budget.spent == 5)
        #expect(LampWorkspaceFile.digest(at: "small", in: folder, budget: budget)?.hasPrefix("file:") == true)
        #expect(LampWorkspaceFile.digest(at: "small", in: folder, budget: budget)?.hasPrefix("large:") == true)
        #expect(budget.spent == 10)
    }
}
