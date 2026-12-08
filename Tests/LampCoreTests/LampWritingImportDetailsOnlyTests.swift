import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// A folder imported again to correct its details: the same text, with new
/// dates or categories, and the same `lastModified`.
///
/// Every such row ties on its time and is a conflict, which is right: nothing
/// says which copy is newer. What was wrong was the wording. Fifteen rows each
/// said Lamp's copy "may hold edits made in Lamp" when the text of every one
/// was the file's, and the person had no way to tell the fifteen from a row
/// whose text really had been edited.
struct LampWritingImportDetailsOnlyTests {
    private let saved = "2026-01-18T11:30:00Z"

    private func talk(category: String, date: String, text: String = "The days of Noah.") -> String {
        """
        ---
        id: "days-of-noah"
        title: "The Days of Noah"
        date: "\(date)"
        category: "\(category)"
        lastModified: "\(saved)"
        ---

        \(text)
        """
    }

    private func imported(_ markdown: String) async throws -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-details-only-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        let plan = try await library.planWritingImport([LampWritingImportFile(path: "talks/noah.md", markdown: markdown)])
        try await library.applyWritingImport(plan, selecting: Set(plan.items.map(\.id)))
        return (library, root)
    }

    private func replan(_ library: LampLibrary, _ markdown: String) async throws -> LampWritingImportItem {
        let plan = try await library.planWritingImport([LampWritingImportFile(path: "talks/noah.md", markdown: markdown)])
        return try #require(plan.items.first)
    }

    @Test func newDetailsOnTheSameTextAreAdetailsOnlyConflict() async throws {
        let (library, root) = try await imported(talk(category: "Bible Class", date: "2026-01-18"))
        defer { try? FileManager.default.removeItem(at: root) }

        let item = try await replan(library, talk(category: "Bible class", date: "2026-01-19"))
        #expect(item.action == .conflict, "the rules for a conflict are not this change's to move")
        #expect(item.changes == ["date", "category"])
        #expect(item.differsInDetailsOnly)
        #expect(!item.importsByDefault)
        let note = try #require(item.conflictNote)
        #expect(note.contains("has the same text as the file, and only its details differ"))
        #expect(!note.contains("may hold edits made in Lamp"))
    }

    @Test func achangedTextIsNotAdetailsOnlyConflict() async throws {
        let (library, root) = try await imported(talk(category: "Bible class", date: "2026-01-18"))
        defer { try? FileManager.default.removeItem(at: root) }

        for item in [
            try await replan(library, talk(category: "Bible class", date: "2026-01-19", text: "The days of Lot.")),
            try await replan(library, talk(category: "Bible class", date: "2026-01-18", text: "The days of Noah.[^1]\n\n---\n\n[^1]: Luke 17.")),
        ] {
            #expect(item.action == .conflict)
            #expect(!item.differsInDetailsOnly, "\(item.changes)")
            #expect(try #require(item.conflictNote).contains("may hold edits made in Lamp"))
        }
    }

    /// Only a conflict is worded as one: an update or an unchanged row has
    /// no note, whatever its changes.
    @Test func onlyAconflictIsDetailsOnly() async throws {
        let (library, root) = try await imported(talk(category: "Bible class", date: "2026-01-18"))
        defer { try? FileManager.default.removeItem(at: root) }

        let unchanged = try await replan(library, talk(category: "Bible class", date: "2026-01-18"))
        #expect(unchanged.action == .unchanged)
        #expect(!unchanged.differsInDetailsOnly)
        #expect(unchanged.conflictNote == nil)

        let newer = talk(category: "Bible class", date: "2026-01-19")
            .replacingOccurrences(of: saved, with: "2026-01-18T11:30:01Z")
        let update = try await replan(library, newer)
        #expect(update.action == .update)
        #expect(!update.differsInDetailsOnly)
        #expect(update.conflictNote == nil)
    }

    /// Ticked, a details-only conflict takes the file's details and keeps
    /// Lamp's text, its blocks from the phone included, which is what its
    /// note says.
    @Test func atickedDetailsOnlyConflictTakesTheDetailsAndKeepsTheText() async throws {
        let (library, root) = try await imported(talk(category: "Bible class", date: "2026-01-18"))
        defer { try? FileManager.default.removeItem(at: root) }
        let local = try #require(try await library.personalDevotional(id: "days-of-noah"))
        let blocks = String(decoding: try JSONSerialization.data(
            withJSONObject: [["type": "paragraph", "content": local.content]]
        ), as: UTF8.self)
        try await library.savePersonalDevotional(LampDevotional(
            id: local.id, moduleID: local.moduleID, moduleName: local.moduleName, title: local.title,
            date: local.date, category: local.category, content: local.content, contentJSON: blocks,
            created: local.created, lastModified: local.lastModified
        ), preserveLastModified: true)

        let plan = try await library.planWritingImport([
            LampWritingImportFile(path: "talks/noah.md", markdown: talk(category: "Bible class", date: "2026-01-19")),
        ])
        #expect(plan.items.allSatisfy { $0.differsInDetailsOnly })
        try await library.applyWritingImport(plan, selecting: plan.detailsOnlyItemIDs)
        let writing = try #require(try await library.personalDevotional(id: "days-of-noah"))
        #expect(writing.date == "2026-01-19")
        #expect(writing.content == "The days of Noah.")
        #expect(writing.contentJSON == blocks, "Lamp's blocks stay, the text being the same")
    }

    /// The review's line counts a details-only conflict apart from the
    /// others, and "Tick Details-Only Changes" ticks those and no other row:
    /// not a conflict in the text or footnotes, not a deck's, not an update.
    @Test func thereviewCountsAndTicksDetailsOnlyConflictsApart() throws {
        func item(_ id: String, kind: LampWritingImportItem.Kind = .writing,
                  _ action: LampWritingImportItem.Action, _ changes: [String]) -> LampWritingImportItem {
            LampWritingImportItem(
                id: id, kind: kind, path: "talks/\(id)", writingID: id, idDerived: true, title: id,
                action: action, changes: changes, errors: [], warnings: [], normalized: [], libraryModified: nil
            )
        }
        let plan = LampWritingImportPlan(
            items: [
                item("a.md", .conflict, ["date", "category"]),
                item("b.md", .conflict, ["series"]),
                item("c.md", .conflict, ["date", "text"]),
                item("d.md", .conflict, ["footnotes"]),
                item("c.md#deck", kind: .deck, .conflict, ["deck"]),
                item("e.md", .update, ["date"]),
                item("f.md", .create, []),
            ],
            writings: [:], locals: [:], restored: [], media: [:], decks: [:], links: [:]
        )
        #expect(plan.detailsOnlyItemIDs == ["a.md", "b.md"])
        #expect(plan.reviewSummary == "1 new \u{00B7} 1 updated \u{00B7} 3 changed in Lamp \u{00B7} 2 differing only in details")

        let none = LampWritingImportPlan(
            items: [item("a.md", .conflict, ["text"])],
            writings: [:], locals: [:], restored: [], media: [:], decks: [:], links: [:]
        )
        #expect(none.detailsOnlyItemIDs.isEmpty)
        #expect(none.reviewSummary == "1 changed in Lamp")
    }

    /// A footnote corrected with its marker left where it was changes the
    /// footnotes alone, and that is no details-only change either.
    @Test func acorrectedFootnoteIsNotAdetailsOnlyConflict() async throws {
        let noted = "The days of Noah.[^1]\n\n---\n\n[^1]: Luke 17."
        let (library, root) = try await imported(talk(category: "Bible class", date: "2026-01-18", text: noted))
        defer { try? FileManager.default.removeItem(at: root) }

        let item = try await replan(library, talk(
            category: "Bible class", date: "2026-01-18",
            text: noted.replacingOccurrences(of: "Luke 17.", with: "Luke 17:26.")
        ))
        #expect(item.action == .conflict)
        #expect(item.changes == ["footnotes"])
        #expect(!item.differsInDetailsOnly)
        #expect(try #require(item.conflictNote).contains("may hold edits made in Lamp"))
    }

    /// Ticked, a details-only conflict keeps Lamp's text even where a link
    /// in it names a writing that is no longer in Lamp and is left unticked:
    /// the link is Lamp's own, so it is not put back to the file's.
    @Test func adetailsOnlyConflictKeepsAlinkToAwritingLeftOut() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-details-only-link-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        func files(date: String) -> [LampWritingImportFile] {
            [
                LampWritingImportFile(path: "talks/a.md", markdown: """
                    ---
                    id: "a"
                    title: "A"
                    date: "\(date)"
                    lastModified: "\(saved)"
                    ---

                    See [B](b.md).
                    """),
                LampWritingImportFile(path: "talks/b.md", markdown: "---\nid: \"b\"\ntitle: \"B\"\nlastModified: \"\(saved)\"\n---\n\nB."),
            ]
        }
        let first = try await library.planWritingImport(files(date: "2026-01-18"))
        try await library.applyWritingImport(first, selecting: Set(first.items.map(\.id)))
        let linked = try #require(try await library.personalDevotional(id: "a")).content
        #expect(linked.contains("lampbible://writing/b"))
        try await library.deletePersonalDevotional(id: "b")

        let again = try await library.planWritingImport(files(date: "2026-01-19"))
        let a = try #require(again.items.first { $0.writingID == "a" })
        #expect(a.differsInDetailsOnly)
        try await library.applyWritingImport(again, selecting: [a.id])
        let stored = try #require(try await library.personalDevotional(id: "a"))
        #expect(stored.date == "2026-01-19")
        #expect(stored.content == linked)
    }
}
