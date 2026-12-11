import Foundation
import LampModuleKit
import Testing
@testable import LampCore

struct LampAgentRevisionRetirementTests {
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

    /// `0017`'s remedy: a tagged record dropped under an untagged merge puts
    /// that merge's originals back on the wanted list.
    ///
    /// The merge is what `removingReplaced` would demote in the tagged
    /// record's favour if the originals it covers were all here — and a
    /// retirement from an earlier pass is what keeps them away. Taking them
    /// off the list lets the next pass fetch them, and the demotion gets its
    /// chance. The case this closes is the one where another device can
    /// restore to an intermediate version and this one cannot.
    @Test func putsBackWhatAdemotionWouldNeedWhenAtaggedRecordIsDropped() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let revisions = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        try FileManager.default.createDirectory(at: revisions, withIntermediateDirectories: true)

        let a = UUID(), b = UUID(), c = UUID()
        func sorted(_ ids: [UUID]) -> [UUID] { ids.sorted { $0.uuidString < $1.uuidString } }
        // The tagged record, and the untagged merge that subsumes it.
        let tagged = LampDevotionalAgentRevision(
            kind: .agentEdit, beforeMarkdown: "one", afterMarkdown: "one two",
            replacedRevisionIDs: sorted([a, b]), turnID: UUID()
        )
        let untagged = LampDevotionalAgentRevision(
            kind: .agentEdit, beforeMarkdown: "one", afterMarkdown: "one two three",
            replacedRevisionIDs: sorted([a, b, c])
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        for revision in [tagged, untagged] {
            try encoder.encode(revision).write(
                to: revisions.appendingPathComponent("1700000001000-\(revision.id.uuidString).json")
            )
        }
        // An earlier pass retired the originals the merge covers, plus one
        // unrelated retirement that must survive untouched.
        let unrelated = UUID()
        let list = workspace.appendingPathComponent(".lamp/retired-revisions.json")
        let lines = ([a, b, c, unrelated]).map { "\($0.uuidString) 1600000000000-\($0.uuidString).json;" }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: list)

        try LampDevotionalAgentRevisionStore.compact(in: workspace)

        let retired = Set(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id))
        #expect(retired.isDisjoint(with: [a, b, c]), "the demotion's originals are fetchable again")
        #expect(retired.contains(unrelated), "and nothing else was disturbed")

        // And the tagged record itself is not retired. Freeing the originals
        // alone is useless — the demotion needs a holder that knows a turn,
        // so retiring the record that supplies it means the next pass fetches
        // the originals, still cannot demote, and retires them again.
        #expect(
            !retired.contains(tagged.id),
            "the holder the demotion needs stays fetchable too"
        )
    }

    /// An entry carrying the same published name in another case does not go
    /// on suppressing a revision the demotion wants back.
    @Test func freesEveryRetirementUnderAwantedName() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let metadata = workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        // Some readable history, or `claimableRetiredNames` answers nothing
        // whatever the list says and the check is vacuous.
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B",
            in: workspace, createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let wanted = UUID(), twin = UUID()
        let name = "1600000000000-\(wanted.uuidString).json"
        let list = metadata.appendingPathComponent("retired-revisions.json")
        let existing = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        try Data((
            existing
                + "\(wanted.uuidString) \(name);\n"
                + "\(twin.uuidString) \(name.lowercased());\n"
        ).utf8).write(to: list)

        try LampDevotionalAgentRevisionStore.unretireForTesting([wanted], in: workspace)

        let names = LampDevotionalAgentRevisionStore.claimableRetiredNames(in: workspace)
        #expect(
            !names.contains(LampDevotionalAgentRevisionStore.foldedName(name)),
            "no spelling of that name is left suppressing it"
        )
    }

    /// A log that cannot be read is left exactly as it is, never truncated.
    @Test func leavesAnunreadableLogAlone() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let metadata = workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let list = metadata.appendingPathComponent("retired-revisions.json")
        let kept = UUID()
        try Data("\(kept.uuidString) a.json;\n".utf8).write(to: list)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: list.path)
        defer { try? FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: list.path
        ) }

        try LampDevotionalAgentRevisionStore.unretireForTesting([UUID()], in: workspace)

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: list.path
        )
        #expect(
            LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id) == [kept],
            "the log survived a pass that could not read it"
        )
    }

    /// A link where the list should be is refused, read and written.
    ///
    /// `FileHandle` follows one, so compaction appended retirement entries
    /// into whatever it pointed at — and the write *succeeding* is why `try?`
    /// did not protect the other file.
    @Test func willNotReadOrWriteAlinkWhereTheListBelongs() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let metadata = workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)

        let elsewhere = root.appendingPathComponent("not-for-the-list.txt")
        try Data("someone else's bytes\n".utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(
            at: metadata.appendingPathComponent("retired-revisions.json"),
            withDestinationURL: elsewhere
        )

        // Reading answers nothing rather than reading the other file.
        #expect(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).isEmpty)

        // And a compaction that would retire something leaves it alone.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace, createdAt: start
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A B", after: "A B C",
            in: workspace, createdAt: start.addingTimeInterval(60)
        )

        #expect(
            try Data(contentsOf: elsewhere) == Data("someone else's bytes\n".utf8),
            "nothing was appended through the link"
        )
    }

    /// A record cut short is skipped, not read as a shorter name.
    ///
    /// An append of `draft.json.backup.json` interrupted after `draft.json`
    /// would otherwise be a valid retirement for a different file that
    /// really exists — and the next append, which starts a line of its own,
    /// would leave the fragment looking complete for ever.
    @Test func skipsArecordCutShortRatherThanReadingAshorterName() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let metadata = workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let id = UUID()
        try Data("\(id.uuidString) draft.json\n".utf8).write(
            to: metadata.appendingPathComponent("retired-revisions.json")
        )

        let read = LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace)

        #expect(read.isEmpty, "no terminator, so the name may be a truncation of another")
    }

    /// A published name is recorded as it is, whatever it holds. The store
    /// reads any `.json` in the folder, so a name can carry a space — or a
    /// newline, which is the list's own record separator.
    @Test func roundTripsAnawkwardPublishedName() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let revisions = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        try FileManager.default.createDirectory(at: revisions, withIntermediateDirectories: true)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace, createdAt: start
        )

        // Written by hand, as an import of someone else's folder could leave
        // it: a leading space, and a newline inside the name.
        let awkward = " run\nthrough.json"
        let id = UUID()
        let list = workspace.appendingPathComponent(".lamp/retired-revisions.json")
        let encoded = awkward.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(
                CharacterSet(charactersIn: "-._~")
            )
        )!
        let existing = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        try Data((existing + "\(id.uuidString) \(encoded);\n").utf8).write(to: list)

        let read = LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace)

        #expect(read.contains(
            LampDevotionalAgentRevisionStore.RetiredRevision(id: id, publishedName: awkward)
        ))
    }

    /// A replacement that is there but unreadable is no replacement. Its
    /// filename satisfied the guard this replaced, and then the retired
    /// originals — the only recoverable copies — were claimed rather than
    /// fetched.
    @Test func claimsNothingWhenTheOnlyHistoryLeftWillNotDecode() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let revisions = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        try FileManager.default.createDirectory(at: revisions, withIntermediateDirectories: true)
        try Data("{ this is not a revision".utf8).write(
            to: revisions.appendingPathComponent("1700000002000-\(UUID().uuidString).json")
        )
        let retired = UUID()
        try Data("\(retired.uuidString) 1600000000000-\(retired.uuidString).json;\n".utf8).write(
            to: workspace.appendingPathComponent(".lamp/retired-revisions.json")
        )
        try #require(Set(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id))
            .contains(retired))

        #expect(
            LampDevotionalAgentRevisionStore.claimableRetiredNames(in: workspace).isEmpty,
            "a file that will not decode is not evidence the history survived"
        )
    }

    /// The list is appended to, not rewritten: an autosave that compacts must
    /// not pay for every id retired before it.
    @Test func appendsToTheListRatherThanRewritingIt() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let metadata = workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        let list = metadata.appendingPathComponent("retired-revisions.json")

        // An id retired earlier, then an append interrupted mid-id with no
        // newline after it. Writing straight onto that fragment would glue
        // the next good id to it and lose the retirement.
        let old = UUID()
        try Data("\(old.uuidString) old.json;\n9F3A17".utf8).write(to: list)

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "A B", in: workspace, createdAt: start
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A B", after: "A B C",
            in: workspace, createdAt: start.addingTimeInterval(60)
        )

        let ids = Set(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id))
        #expect(ids.contains(old), "what was already retired is still retired")
        #expect(ids.count > 1, "and the new retirements were added")
        let text = try String(contentsOf: list, encoding: .utf8)
        #expect(text.hasPrefix(old.uuidString), "appended, so the first line is untouched")
        #expect(!text.contains("\"ids\""), "a line per id, not a rewritten document")
        #expect(
            !text.contains("9F3A17-"),
            "the new id began a line of its own rather than joining the fragment"
        )
    }

    /// One damaged byte loses its own line and nothing else.
    ///
    /// Decoding the whole file as UTF-8 first meant a single bad byte
    /// anywhere answered "nothing is retired" — after which compaction would
    /// append good entries behind the damage and neither the old nor the new
    /// ones would ever be seen again, so the downloads would repeat for ever.
    @Test func keepsTheGoodLinesAroundAdamagedOne() throws {
        let root = library()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try workspaceURL(in: root, named: "W1")
        let metadata = workspace.appendingPathComponent(".lamp", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)

        let before = UUID()
        let after = UUID()
        var bytes = Data("\(before.uuidString) a.json;\n".utf8)
        bytes.append(contentsOf: [0xFF, 0xFE, UInt8(ascii: "\n")])
        bytes.append(Data("\(after.uuidString) b.json;\n".utf8))
        try bytes.write(to: metadata.appendingPathComponent("retired-revisions.json"))

        let ids = Set(LampDevotionalAgentRevisionStore.retiredRevisions(in: workspace).map(\.id))

        #expect(ids == [before, after])
    }
}

/// What the retired list actually claims, as one property instead of one
/// test per guess.
///
/// `Documentation/decisions/0017`. A retirement says *this
/// device holds that history in merged form*, and that is exactly true when a
/// retired file coming back would change nothing the store keeps. Four
/// versions of a predicate about demotions were each wrong in a new way,
/// every one shipping a test that encoded the version it came with — which
/// is how the same thing was wrong four rounds running. This is the check
/// the list is held to instead: if it fails, the fault is in `compact` or
/// `removingReplaced`, not in anything beside them.
///
/// **The property holds given a precondition**: that no untagged merge
/// covers a change that knows its turn. `canMerge` refuses to cross turns
/// and refuses to mix kinds, so this build never writes that shape — only an
/// older one could. Outside the precondition the kept set genuinely depends
/// on which files are present, and so on arrival order; a reviewer found the
/// case and `0017` accepts it. What is still true there, and asserted here,
/// is what the code's own comment promises: the answer does not depend on
/// the order the folder happened to list, and running it twice changes
/// nothing.
struct LampRetirementKeepsWhatItClaimsTests {
    /// A small deterministic generator, seeded per case: runs of edits by
    /// the person and by an agent, merged runs, turns on some and not
    /// others, **coverage that overlaps between merges**, and an id that is
    /// never present at all.
    ///
    /// The overlap matters. A first version drew fresh ids for every merge's
    /// coverage, so no two merges ever shared a change and the one shape
    /// that breaks the unconditional property could not be generated.
    private func revisions(seed: UInt64) -> [LampDevotionalAgentRevision] {
        var state = seed | 1
        func next(_ bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(bound))
        }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var made: [LampDevotionalAgentRevision] = []
        var text = "lamp"
        var at = start
        let turns = [UUID(), UUID()]

        // A pool the merges draw their coverage from, so they overlap, plus
        // one id nothing ever holds.
        let pool = (0..<4).map { _ in UUID() }
        let neverPresent = UUID()

        // In runs, so revisions really are mergeable: a merge needs the same
        // kind, the same turn, a contiguous before/after and a gap inside
        // the policy's.
        for _ in 0..<(2 + next(3)) {
            let agent = next(2) == 0
            let turn = agent && next(3) != 0 ? turns[next(turns.count)] : nil
            for _ in 0..<(2 + next(3)) {
                let before = text
                text += " \(made.count)"
                at = at.addingTimeInterval(Double(30 + next(600)))
                var covered: [UUID] = []
                for _ in 0..<next(3) { covered.append(pool[next(pool.count)]) }
                if next(4) == 0 { covered.append(neverPresent) }
                made.append(
                    LampDevotionalAgentRevision(
                        createdAt: at,
                        kind: agent ? .agentEdit : .userEdit,
                        beforeMarkdown: before,
                        afterMarkdown: text,
                        replacedRevisionIDs: covered.isEmpty
                            ? nil
                            : Array(Set(covered)).sorted { $0.uuidString < $1.uuidString },
                        turnID: turn
                    )
                )
            }
            at = at.addingTimeInterval(Double(8 * 3_600))
        }

        // Singles standing for pooled changes, some of which know a turn —
        // which is what can put an untagged merge over a tagged change.
        for id in pool where next(2) == 0 {
            at = at.addingTimeInterval(60)
            made.append(
                LampDevotionalAgentRevision(
                    id: id, createdAt: at, kind: .agentEdit,
                    beforeMarkdown: "p", afterMarkdown: "p q",
                    turnID: next(2) == 0 ? turns[next(turns.count)] : nil
                )
            )
        }
        if let first = made.first, next(2) == 0 { made.append(first) }
        return made
    }

    /// Whether any untagged merge covers a change that knows its turn —
    /// the shape only an older build can write.
    private func anUntaggedMergeCoversAtaggedChange(
        _ revisions: [LampDevotionalAgentRevision]
    ) -> Bool {
        let tagged = Set(revisions.lazy.filter { $0.turnID != nil }.map(\.id))
        for revision in revisions
        where revision.turnID == nil && revision.replacedRevisionIDs?.isEmpty == false {
            if !Set(revision.replacedRevisionIDs ?? []).isDisjoint(with: tagged) { return true }
        }
        return false
    }

    @Test(arguments: Array(1...60) as [UInt64])
    func aretiredRevisionComingBackChangesNothingKept(seed: UInt64) throws {
        let all = revisions(seed: seed)
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let kept = LampDevotionalAgentRevisionCompactor.compact(all, now: now)
        let keptIDs = Set(kept.map(\.id))
        let dropped = all.filter { !keptIDs.contains($0.id) }
        guard !dropped.isEmpty else { return }

        guard !anUntaggedMergeCoversAtaggedChange(all) else {
            // Outside the precondition. What is kept really does depend on
            // what is present, so only the two promises the code makes for
            // itself are asserted: order does not decide, and twice is the
            // same as once.
            //
            // Compared with each other, not with `kept`: `compact` reduces
            // first and *then* merges, so a merge it forms can subsume
            // something it kept, and a further reduction drops that. Benign
            // — the next compaction settles it — and nothing to do with the
            // list, but it means `kept` is not the baseline for either
            // promise.
            let forwards = LampDevotionalAgentRevisionCompactor.removingReplaced(kept)
            let backwards = LampDevotionalAgentRevisionCompactor.removingReplaced(kept.reversed())
            let twice = LampDevotionalAgentRevisionCompactor.removingReplaced(forwards)
            #expect(
                Set(forwards.map(\.id)) == Set(backwards.map(\.id)),
                "seed \(seed): the order the folder listed decided what is kept"
            )
            #expect(
                Set(twice.map(\.id)) == Set(forwards.map(\.id)),
                "seed \(seed): reducing twice is not the same as once"
            )
            return
        }

        for take in 1...min(dropped.count, 3) {
            for start in 0...(dropped.count - take) {
                let returning = Array(dropped[start..<(start + take)])
                let after = LampDevotionalAgentRevisionCompactor.removingReplaced(kept + returning)
                #expect(
                    Set(after.map(\.id)) == keptIDs,
                    "seed \(seed): \(returning.count) returning changed what is kept"
                )
            }
        }
    }
}
