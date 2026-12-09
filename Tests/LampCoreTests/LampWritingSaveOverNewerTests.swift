import Foundation
import LampCore
import Testing

/// An editor saves only over the copy it began from, never over a newer one
/// sync brought in while it was open.
struct LampWritingSaveOverNewerTests {
    private func writing(_ content: String, modified: TimeInterval) -> LampDevotional {
        LampDevotional(
            id: "W1", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Grace", content: content,
            created: Date(timeIntervalSince1970: 1_800_000_000),
            lastModified: Date(timeIntervalSince1970: modified)
        )
    }

    @Test func aSaveOverANewerCopyWritesNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        // The copy the editor opened, then a newer one from the phone.
        try await library.savePersonalDevotional(writing("mine", modified: 1_800_000_100), preserveLastModified: true)
        let opened = Date(timeIntervalSince1970: 1_800_000_100.7)
        try await library.savePersonalDevotional(writing("phone", modified: 1_800_000_200), preserveLastModified: true)

        let refused = try await library.savePersonalDevotional(writing("mine, edited", modified: 0), ifNotNewerThan: opened)
        #expect(refused == nil)
        #expect(try await library.personalDevotional(id: "W1")?.content == "phone")

        // Saved over the copy it holds, in the same second, it goes in.
        let held = Date(timeIntervalSince1970: 1_800_000_200.4)
        let saved = try await library.savePersonalDevotional(writing("mine, after all", modified: 0), ifNotNewerThan: held)
        #expect(saved?.content == "mine, after all")

        // A writing not stored yet is no conflict.
        let fresh = LampDevotional(id: "W2", moduleID: "personal-devotionals", moduleName: "My Writing", title: "New", content: "x")
        #expect(try await library.savePersonalDevotional(fresh, ifNotNewerThan: .distantPast) != nil)
    }

    /// A save over a held copy that is no longer stored writes nothing: the
    /// writing was deleted, here or by sync, while an editor held it, and a
    /// save that went in would bring it back on every device.
    @Test func aSaveOverAHeldCopyThatIsGoneWritesNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let held = try #require(try await library.savePersonalDevotional(writing("mine", modified: 0)).lastModified)
        try await library.deletePersonalDevotional(id: "W1")
        let deletion = try await library.personalDeletionLedger().entry(.devotional, "W1")

        #expect(try await library.savePersonalDevotional(writing("edited", modified: 0), overCopySavedAt: held) == .notStored)
        #expect(try await library.savePersonalDevotional(writing("edited", modified: 0), overCopySavedAt: nil) == .notStored)
        #expect(try await library.personalDevotional(id: "W1") == nil)
        // Nothing recorded: the deletion still wins over every save before it.
        #expect(try await library.personalDeletionLedger().entry(.devotional, "W1") == deletion)
    }

    @Test func aSaveOverTheHeldCopyOrAnyStoredOneGoesIn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await library.savePersonalDevotional(writing("mine", modified: 1_800_000_100), preserveLastModified: true)
        try await library.savePersonalDevotional(writing("phone", modified: 1_800_000_200), preserveLastModified: true)

        let refused = try await library.savePersonalDevotional(
            writing("edited", modified: 0), overCopySavedAt: Date(timeIntervalSince1970: 1_800_000_100.7)
        )
        #expect(refused == .newer)
        #expect(try await library.personalDevotional(id: "W1")?.content == "phone")

        // Given another creation date, which the stored row does not take.
        let edit = LampDevotional(
            id: "W1", moduleID: "personal-devotionals", moduleName: "My Writing",
            title: "Grace", content: "edited", created: Date(timeIntervalSince1970: 1_900_000_000)
        )
        guard case .saved(let saved) = try await library.savePersonalDevotional(
            edit, overCopySavedAt: Date(timeIntervalSince1970: 1_800_000_200.4)
        ) else { Issue.record("not saved"); return }
        #expect(saved.content == "edited")
        // The copy as stored: its creation kept.
        #expect(saved.created == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(try await library.personalDevotional(id: "W1") == saved)

        guard case .saved = try await library.savePersonalDevotional(
            writing("again", modified: 0), overCopySavedAt: nil
        ) else { Issue.record("not saved over whatever is stored"); return }
        #expect(try await library.personalDevotional(id: "W1")?.content == "again")
    }

    /// Ids that differ only in Unicode form are two writings: a held save of
    /// one does not land on the other.
    @Test func anIDInAnotherUnicodeFormIsAnotherWriting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let composed = "\u{AC00}", decomposed = "\u{1100}\u{1161}"
        try await library.savePersonalDevotional(LampDevotional(
            id: composed, moduleID: "personal-devotionals", moduleName: "My Writing", title: "One", content: "x"
        ))
        let other = LampDevotional(
            id: decomposed, moduleID: "personal-devotionals", moduleName: "My Writing", title: "Two", content: "y"
        )
        #expect(try await library.savePersonalDevotional(other, overCopySavedAt: nil) == .notStored)
        #expect(try await library.personalDevotionals().map(\.title) == ["One"])
    }
}
