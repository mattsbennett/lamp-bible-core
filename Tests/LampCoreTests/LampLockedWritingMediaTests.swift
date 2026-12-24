#if canImport(Darwin)
import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

@MainActor
struct LampLockedWritingMediaTests {
    /// Finder's Locked flag goes with a copy, which could then be neither moved
    /// nor removed.
    @Test func lockedFilesMoveAndLeaveNothingBehind() async throws {
        let moves = LampRescuedWorkspaceTests(), old = LampRescuedWorkspaceTests.old
        try await moves.withMacs(furnished: false) { a, b, _, _ in
            let new = try await moves.rescueThenSave(a, b), fm = FileManager.default
            #expect(try moves.write("Words", as: "Words.md", at: LampRescuedWorkspaceTests.later, a) == .awaitsItsWriting)
            defer {
                // A broken copy can leave its lock behind too.
                for case let file as URL in fm.enumerator(at: a.library.rootURL, includingPropertiesForKeys: nil)?.allObjects ?? [] {
                    try? fm.setAttributes([.immutable: false], ofItemAtPath: file.path)
                }
            }
            let picture = moves.media(a, old).appendingPathComponent("walk-1.png")
            for file in [picture] + ["Plan.md", "Words.md"].map({ moves.workspace(a, old).appendingPathComponent($0) }) {
                try fm.setAttributes([.immutable: true], ofItemAtPath: file.path)
            }
            let staging = a.library.rootURL.appendingPathComponent(LampLibrary.importStagingFolderName)
            // As a rescue copies a picture that the writing's own text names.
            let files = LampRescueFiles(root: a.library.rootURL, staging: staging)
            #expect(files.place("walk-1.png", scope: .devotional, from: old, to: "own"))
            #expect(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)
            try await moves.pass(a)
            #expect(try moves.documents(a, new) == ["Plan.md": moves.plan(new), "Words.md": "Words"] && moves.documents(a, old).isEmpty)
            #expect(moves.contents(moves.media(a, new)).count == 2)
            for name in ["Plan.md", "Words.md"] {
                #expect(try fm.attributesOfItem(atPath: moves.workspace(a, new).appendingPathComponent(name).path)[.immutable] as? Bool != true)
            }
            #expect(!fm.fileExists(atPath: moves.media(a, old).path))
            #expect(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)
            #expect(try fm.contentsOfDirectory(atPath: moves.workspace(a, new).path).allSatisfy { !$0.hasPrefix(".move-") })
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
        }
    }
}
#endif
