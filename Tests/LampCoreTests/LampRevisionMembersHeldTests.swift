import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// Compaction records the revisions it retires as it deletes them. This
/// device claims those revisions as held so the plan stops downloading
/// them on every pass.
struct LampRevisionMembersHeldTests {
    private let workspace = "Workspaces/Writing/W1-abc"

    private func library() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-retired-\(UUID().uuidString)")
    }

    private func workspaceURL(in library: URL, named name: String) throws -> URL {
        let url = LampWritingWorkspace.root(libraryRootURL: library, fileManager: .default)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: which paths are revisions at all

    /// Nothing but a writing's revision is ever a candidate. A workspace's
    /// document, its context, a deck, a module: absence there means what it
    /// has always meant, and claiming it would stop a real download.
    ///
    /// `Workspaces/Skills/…/Revisions/index.json` is the one a reviewer
    /// found. A custom skill is published by copying its whole directory
    /// with no extension filter, so a skill that happens to keep a folder
    /// called `Revisions` publishes files that match this shape exactly.
    @Test(arguments: [
        "Workspaces/Writing/W1-abc/draft.md",
        "Workspaces/Writing/W1-abc/context/notes.pdf",
        "Workspaces/Writing/W1-abc/Revisions/nested/1700000001000-A.json",
        "Workspaces/Skills/my-skill/Revisions/index.json",
        "Workspaces/Devotionals/W1-abc/Revisions/1700000001000-A.json",
        "Workspaces/Presentations/easter.lampdeck",
        "Translations/bsb.lamp",
        "Workspaces/Writing/W1-abc/Revisions/notjson.txt",
        "Workspaces/Writing/W1-abc/Revisions/.json",
        "Workspaces/Writing/W1-abc/Revisions/\u{301}history.json",
        "Workspaces/Writing//Revisions/1700000001000-A.json",
        "Revisions/1700000001000-A.json",
    ])
    func treatsNothingButArevisionAsAcandidate(path: String) {
        #expect(
            LampWorkspaceSources.claimableRevisionMembers(among: [path], heldAsFiles: []).isEmpty,
            "offered \(path)"
        )
    }

    @Test func offersArevisionThatHasNoFile() {
        let kept = "\(workspace)/Revisions/1700000002000-B.json"
        let gone = "\(workspace)/Revisions/1700000001000-A.json"

        #expect(
            LampWorkspaceSources.claimableRevisionMembers(
                among: [kept, gone], heldAsFiles: [kept]
            ) == [gone]
        )
    }

    /// There is no name parsing left to test: a claim matches the name
    /// compaction wrote down, folded. The parser that used to derive an id
    /// from a name missed the second form and fetched it for ever.
    @Test(arguments: [
        "1700000001000-7A1C9E42-3B55-4D21-9A7E-0C2F5B8D6E11.json",
        "7A1C9E42-3B55-4D21-9A7E-0C2F5B8D6E11.json",
        "hi\u{301}story.json",
    ])
    func claimsEitherNameTheStoreWrites(name: String) async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        // Some readable history, so the trust guard is satisfied.
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace, createdAt: start
        )
        let list = workspace.appendingPathComponent(".lamp/retired-revisions.json")
        let existing = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        let encoded = try #require(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        try Data((existing + "\(UUID().uuidString) \(encoded);\n").utf8).write(to: list)

        let member = "Workspaces/Writing/W1/Revisions/\(name)"
        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: [member], heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed == [member])
    }

    /// A listing that differs only in case names the same file, and the pass
    /// refuses two members that differ only in case, so folding cannot be
    /// choosing between two of them.
    @Test func matchesAnameWhateverItsCase() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B",
            in: workspace, createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let name = "1700000001000-7A1C9E42-3B55-4D21-9A7E-0C2F5B8D6E11.json"
        let list = workspace.appendingPathComponent(".lamp/retired-revisions.json")
        let existing = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        try Data((existing + "\(UUID().uuidString) \(name);\n").utf8).write(to: list)

        // The id's hex in the other case, with the extension left alone:
        // `.JSON` would be a different kind of file altogether, which
        // `storedRevisions` never reads and compaction therefore never
        // deletes, so it is rightly not claimable.
        let shouted = "Workspaces/Writing/W1/Revisions/"
            + name.replacingOccurrences(of: ".json", with: "").lowercased() + ".json"
        #expect(shouted.contains("7a1c9e42"), "the stem really did change case")
        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: [shouted], heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed == [shouted])
    }

    /// What counts as a reader's *source*, and what does not.
    ///
    /// The writing folder is required. A custom skill is published by copying
    /// its whole tree under `Workspaces/Skills/<skill>`, so a skill that
    /// keeps its own `Context` folder would otherwise be taken for a reader's
    /// sources — and a Mac receiving the skill would withhold files the skill
    /// needs. A reviewer found that; `namesARevision` already required the
    /// folder for the same reason.
    @Test(arguments: [
        ("Workspaces/Writing/W1/Context/book.pdf", true),
        ("Workspaces/Writing/W1/Context/\u{301}history.pdf", false),
        ("Workspaces/Writing/W1/Context/hi\u{301}story.pdf", true),
        ("Workspaces/Writing/W1/Context/sources/deep/book.pdf", true),
        ("Workspaces/Skills/my-skill/Context/index.json", false),
        ("Workspaces/Devotionals/W1/Context/book.pdf", false),
        ("Workspaces/Writing/W1/Revisions/1-A.json", false),
        ("Workspaces/Writing/W1/Documents/draft.md", false),
        ("Workspaces/Writing//Context/book.pdf", false),
        ("Context/book.pdf", false),
    ])
    func namesOnlyAreadersSource(path: String, isSource: Bool) {
        #expect(LampWorkspaceSources.namesAsource(path) == isSource, "for \(path)")
    }

    @Test func namesTheWorkspaceAmemberBelongsTo() {
        let path = "Workspaces/Writing/\u{301}W1/Revisions/1-A.json"
        #expect(LampWorkspaceSources.workspaceIdentifier(ofRevisionAt: path) == nil)
        #expect(
            LampWorkspaceSources.workspaceIdentifier(
                ofRevisionAt: "Workspaces/Writing/W1-abc/Revisions/1-A.json"
            ) == "W1-abc"
        )
        #expect(
            LampWorkspaceSources.workspaceIdentifier(
                ofRevisionAt: "Workspaces/Skills/my-skill/Revisions/index.json"
            ) == nil
        )
    }

    // MARK: the claim, end to end against a real workspace

    /// Two of the reader's own edits close enough together to be merged: the
    /// originals are deleted and retired, so their published copies are
    /// claimed rather than fetched back for ever.
    @Test func claimsWhatCompactionRetired() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A lamp", after: "A lamp unto",
            in: workspace, createdAt: start
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A lamp unto", after: "A lamp unto my feet",
            in: workspace, createdAt: start.addingTimeInterval(60)
        )

        let retired = LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace)
        try #require(!retired.isEmpty, "compaction merged the two and retired the originals")

        // The names compaction recorded, which are the names the export
        // published — not a name built from the id, which is the inference
        // this design exists to avoid.
        let members = retired.map { "Workspaces/Writing/W1/Revisions/\($0.publishedName)" }
        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: members, heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed == Set(members))
    }

    /// Two missing members whose names fold alike are both left alone.
    ///
    /// A folded match would otherwise claim both on one retirement, and the
    /// pass checks for case collisions among the planned downloads —
    /// which a claim has already taken them out of. So the collision would
    /// go unreported and the other member, which may be a revision a
    /// demotion needs, would be dropped in silence.
    @Test func leavesTwoNamesThatFoldAlikeToThePass() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B",
            in: workspace, createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let name = "1700000001000-7A1C9E42-3B55-4D21-9A7E-0C2F5B8D6E11.json"
        let list = workspace.appendingPathComponent(".lamp/retired-revisions.json")
        let existing = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        try Data((existing + "\(UUID().uuidString) \(name);\n").utf8).write(to: list)

        let one = "Workspaces/Writing/W1/Revisions/\(name)"
        let other = "Workspaces/Writing/W1/Revisions/"
            + name.replacingOccurrences(of: ".json", with: "").lowercased() + ".json"
        try #require(one != other)

        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: [one, other], heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed.isEmpty)
    }

    /// Two workspaces using the same filename are not a collision.
    ///
    /// Counting basenames rather than whole paths made every workspace's
    /// `autosave.json` collide with every other's, so none of them was ever
    /// claimed and all were fetched for ever — the loop this exists to stop,
    /// reintroduced by the guard against a different one.
    @Test func doesNotMistakeTwoWorkspacesForAcollision() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        var members: [String] = []
        for name in ["W1", "W2"] {
            let workspace = try workspaceURL(in: root, named: name)
            _ = try LampDevotionalAgentRevisionStore.record(
                kind: .userEdit, before: "A", after: "A B",
                in: workspace, createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            let list = workspace.appendingPathComponent(".lamp/retired-revisions.json")
            let existing = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
            try Data((existing + "\(UUID().uuidString) autosave.json;\n").utf8).write(to: list)
            members.append("Workspaces/Writing/\(name)/Revisions/autosave.json")
        }

        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: members, heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed == Set(members))
    }

    /// A revision this device never retired is not claimed, however plausible
    /// its name — that is the difference between evidence and a guess, and
    /// it is what keeps a member another device wrote coming down the first
    /// time.
    @Test func claimsNothingItDidNotRetire() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "one", after: "one two",
            in: workspace, createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let stranger = "Workspaces/Writing/W1/Revisions/1700000001000-\(UUID().uuidString).json"
        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: [stranger], heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed.isEmpty)
    }

    /// A workspace whose history is gone altogether, list and all, claims
    /// nothing and fetches once.
    ///
    /// This is the case the previous design got wrong: it inferred
    /// supersession from *any* local history existing, so one new edit saved
    /// into an emptied folder made it claim every older member and the
    /// server's only copies were skipped. With the list, an emptied `.lamp`
    /// has no evidence and claims nothing.
    @Test func claimsNothingWhenTheListIsGoneToo() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W-lost")

        // The history is gone, and then the writer saves something new.
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "fresh", after: "fresh start",
            in: workspace, createdAt: Date()
        )

        let older = "Workspaces/Writing/W-lost/Revisions/1600000000000-\(UUID().uuidString).json"
        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: [older], heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed.isEmpty, "a new edit is not evidence that an old revision was compacted")
    }

    /// A retirement says the replacement was here *then*. If the history is
    /// lost afterwards, the replacement went with it and the server's copy of
    /// the retired original may be the only one left — so a workspace holding
    /// no revision file claims nothing, list or no list.
    @Test func claimsNothingOnceTheReplacementIsGoneToo() async throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace, createdAt: start
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A B", after: "A B C",
            in: workspace, createdAt: start.addingTimeInterval(60)
        )
        let retired = Set(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id))
        try #require(!retired.isEmpty)
        let members = retired.map {
            "Workspaces/Writing/W1/Revisions/1700000001000-\($0.uuidString).json"
        }

        // The history is lost; the list survives beside it.
        try FileManager.default.removeItem(
            at: workspace.appendingPathComponent(".lamp/revisions")
        )
        try #require(!Set(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id)).isEmpty)
        try #require(LampDevotionalAgentRevisionStore
            .claimableRetiredNames(in: workspace).isEmpty)

        let claimed = await LampWorkspaceSources.revisionMembersHeldWithoutAFile(
            members: members, heldAsFiles: [], inLibraryAt: root
        )

        #expect(claimed.isEmpty, "the only recoverable copies must stay fetchable")
    }
}
