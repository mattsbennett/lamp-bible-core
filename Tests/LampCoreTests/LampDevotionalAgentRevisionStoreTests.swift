import Foundation
import LampModuleKit
import Testing
@testable import LampCore

struct LampDevotionalAgentRevisionStoreTests {
    @Test func revisionsAreDurableOrderedAndReversible() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let firstDate = Date(timeIntervalSince1970: 100)
        let secondDate = Date(timeIntervalSince1970: 200)
        try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit,
            providerName: "Codex",
            before: "Original",
            after: "Agent draft",
            in: workspace,
            createdAt: firstDate
        )
        try LampDevotionalAgentRevisionStore.record(
            kind: .restoration,
            before: "Agent draft",
            after: "Original",
            in: workspace,
            createdAt: secondDate
        )

        let revisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(revisions.map(\.createdAt) == [secondDate, firstDate])
        #expect(revisions[1].beforeMarkdown == "Original")
        #expect(revisions[1].afterMarkdown == "Agent draft")
        #expect(revisions[1].providerName == "Codex")
    }

    @Test func anIncomingPublicationCanRetryUnderAProvenCaseAlias() throws {
        typealias Store = LampDevotionalAgentRevisionStore
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let event = UUID()
        func file(_ path: String, after: String = "é") throws -> LampDevotionalAgentRevision? {
            try Store.record(
                kind: .incomingChange, documentPath: path, before: "A", after: after,
                observedCompanion: true, eventID: event, in: root
            )
        }
        try Data("é".utf8).write(to: root.appendingPathComponent("Outline.md"))
        _ = try file("outline.md")
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("outline.md").path) {
            let retry = try #require(try file("Outline.md"))
            #expect(retry.id == event && retry.resolvedDocumentPath == "outline.md")
            #expect(throws: CocoaError.self) { try file("Outline.md", after: "e\u{301}") }
        } else {
            #expect(throws: CocoaError.self) { try file("Outline.md") }
        }
        #expect(throws: CocoaError.self) { try file("another.md") }
        #expect(try Store.revisions(in: root, documentPath: "outline.md").map(\.id) == [event])
    }

    @Test func observedCompanionsKeepAliasRewritesExactSpellingAndEmptyRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "outline.md"
        for (name, before, after) in [
            (path, "A", "é"), ("Outline.md", "é", "C"), (path, "C", "é"),
            (path, "é", "e\u{301}"), (path, "", ""),
        ] {
            let turn = UUID()
            try LampDevotionalAgentRevisionStore.record(
                kind: .agentEdit, turnID: turn, documentPath: name,
                before: before, after: after, observedCompanion: true, in: root
            )
            let undo = try LampDevotionalAgentRevisionStore.stateBefore(turn: turn, in: root)
            #expect(undo[name]?.utf8.elementsEqual(before.utf8) == true)
        }
        let texts = LampWritingReviewTexts()
        let place = LampWritingReviewPlace(writingID: "w", document: path)
        texts.remember("é", for: place)
        texts.remember("e\u{301}", for: place)
        #expect(texts.known(for: place).count == 1)
        #expect(texts.known(for: place).last?.utf8.elementsEqual("e\u{301}".utf8) == true)
    }

    @Test func normalizationOnlyDraftEditDoesNotSplitANetZeroTurn() throws {
        typealias Store = LampDevotionalAgentRevisionStore
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let turn = UUID()
        let words = ["A", "é", "e\u{301}", "A"]
        for index in 1..<words.count {
            try Store.record(
                kind: .agentEdit, turnID: turn, before: words[index - 1], after: words[index],
                in: root, createdAt: Date(timeIntervalSince1970: Double(index))
            )
        }
        try Store.compact(in: root)
        #expect(try Store.stateBefore(turn: turn, in: root).isEmpty)

        // A companion with an unobserved spelling change has a real gap.
        // Compaction must preserve both sides of that gap for review.
        for index in [1, 3] {
            try Store.record(
                kind: .agentEdit, turnID: turn, documentPath: "outline.md",
                before: words[index - 1], after: words[index], observedCompanion: true,
                in: root, createdAt: Date(timeIntervalSince1970: Double(index))
            )
        }
        try Store.compact(in: root)
        let records = try Store.revisions(in: root, documentPath: "outline.md")
        #expect(records.count == 2)
        #expect(records.first?.beforeMarkdown.utf8.elementsEqual("e\u{301}".utf8) == true)
        #expect(records.last?.afterMarkdown.utf8.elementsEqual("é".utf8) == true)
    }

    @Test func emptyCompanionChangesSurviveCompaction() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let turn = UUID()
        for _ in 0..<3 {
            try LampDevotionalAgentRevisionStore.record(
                kind: .agentEdit, turnID: turn, documentPath: "empty.md",
                before: "", after: "", observedCompanion: true, in: root
            )
        }
        try LampDevotionalAgentRevisionStore.compact(in: root)
        #expect(try LampDevotionalAgentRevisionStore.stateBefore(turn: turn, in: root)["empty.md"] == "")
        let records = try LampDevotionalAgentRevisionStore.revisions(in: root, documentPath: "empty.md")
        #expect(records.count == 3)
        let merged = LampDevotionalAgentRevision(
            kind: .agentEdit, documentPath: "empty.md", beforeMarkdown: "", afterMarkdown: "",
            replacedRevisionIDs: records.map(\.id), turnID: turn
        )
        #expect(!merged.isNoOp)
    }

    @Test func identicalLatestRevisionIsDeduplicated() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let first = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit,
            before: "Before",
            after: "After",
            in: workspace
        )
        let duplicate = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit,
            before: "Before",
            after: "After",
            in: workspace
        )

        #expect(first != nil)
        #expect(duplicate == nil)
        #expect(try LampDevotionalAgentRevisionStore.revisions(in: workspace).count == 1)
    }

    @Test func revisionsAreScopedToEachMarkdownDocument() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit,
            before: "Before",
            after: "After",
            in: workspace
        )
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit,
            documentPath: "outline.md",
            before: "Before",
            after: "After",
            in: workspace
        )

        let draftRevisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        let outlineRevisions = try LampDevotionalAgentRevisionStore.revisions(
            in: workspace,
            documentPath: "outline.md"
        )
        #expect(draftRevisions.count == 1)
        #expect(draftRevisions.first?.resolvedDocumentPath == "draft.md")
        #expect(outlineRevisions.count == 1)
        #expect(outlineRevisions.first?.kind == .userEdit)
        #expect(outlineRevisions.first?.resolvedDocumentPath == "outline.md")
    }

    @Test func legacyRevisionWithoutDocumentPathBelongsToDraft() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let revisionsDirectory = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        try FileManager.default.createDirectory(at: revisionsDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let identifier = UUID()
        let legacyJSON = """
        {
          "afterMarkdown" : "After",
          "beforeMarkdown" : "Before",
          "createdAt" : 100000,
          "id" : "\(identifier.uuidString)",
          "kind" : "agentEdit"
        }
        """
        try Data(legacyJSON.utf8).write(to: revisionsDirectory.appendingPathComponent("legacy.json"))

        let draftRevisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(draftRevisions.count == 1)
        #expect(draftRevisions.first?.documentPath == nil)
        #expect(draftRevisions.first?.resolvedDocumentPath == "draft.md")
        #expect(try LampDevotionalAgentRevisionStore.revisions(
            in: workspace,
            documentPath: "outline.md"
        ).isEmpty)
    }

    @Test func synchronizedDraftRoundTrips() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        #expect(try LampDevotionalAgentRevisionStore.lastSyncedDraft(in: workspace) == nil)
        try LampDevotionalAgentRevisionStore.markSynced("Current draft", in: workspace)
        #expect(try LampDevotionalAgentRevisionStore.lastSyncedDraft(in: workspace) == "Current draft")
    }
}

struct LampAgentRevisionCompactionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let minute: TimeInterval = 60
    private let day: TimeInterval = 86_400

    /// A contiguous chain of edits: each one starts where the previous finished.
    private func chain(
        _ kind: LampDevotionalAgentRevisionKind = .userEdit,
        startingAt start: Date,
        spacing: TimeInterval,
        count: Int,
        provider: String? = nil,
        firstState: Int = 0
    ) -> [LampDevotionalAgentRevision] {
        (0..<count).map { index in
            LampDevotionalAgentRevision(
                createdAt: start.addingTimeInterval(Double(index) * spacing),
                kind: kind,
                providerName: provider,
                beforeMarkdown: "state \(firstState + index)",
                afterMarkdown: "state \(firstState + index + 1)"
            )
        }
    }

    @Test func aTypingSessionBecomesOneRevision() {
        let edits = chain(startingAt: now.addingTimeInterval(-10 * minute), spacing: 5, count: 40)

        let compacted = LampDevotionalAgentRevisionCompactor.compact(edits, now: now)

        #expect(compacted.count == 1)
        let merged = compacted[0]
        #expect(merged.beforeMarkdown == "state 0")
        #expect(merged.afterMarkdown == "state 40")
        #expect(merged.createdAt == edits.first?.createdAt)
        #expect(merged.effectiveDate == edits.last?.createdAt)
        #expect(merged.coveredRevisionIDs == Set(edits.map(\.id)))
    }

    @Test func aLongPauseEndsARecentSession() {
        let morning = chain(startingAt: now.addingTimeInterval(-60 * minute), spacing: 5, count: 3)
        let afterBreak = chain(
            startingAt: now.addingTimeInterval(-30 * minute),
            spacing: 5,
            count: 3,
            firstState: 3
        )

        let compacted = LampDevotionalAgentRevisionCompactor.compact(morning + afterBreak, now: now)

        #expect(compacted.count == 2)
        #expect(compacted.map(\.afterMarkdown) == ["state 3", "state 6"])
    }

    @Test func olderHistoryIsMergedMoreCoarsely() {
        // Twenty-minute pauses split recent sessions but sit inside the hour
        // allowed for history from earlier in the month.
        let recent = chain(startingAt: now.addingTimeInterval(-90 * minute), spacing: 20 * minute, count: 3)
        let lastWeek = chain(startingAt: now.addingTimeInterval(-7 * day), spacing: 20 * minute, count: 3)
        let lastYear = chain(startingAt: now.addingTimeInterval(-300 * day), spacing: 12 * 3_600, count: 3)

        #expect(LampDevotionalAgentRevisionCompactor.compact(recent, now: now).count == 3)
        #expect(LampDevotionalAgentRevisionCompactor.compact(lastWeek, now: now).count == 1)
        #expect(LampDevotionalAgentRevisionCompactor.compact(lastYear, now: now).count == 1)
    }

    @Test func changesThatDoNotFollowOnAreNeverMerged() {
        let first = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-60),
            kind: .userEdit,
            beforeMarkdown: "A",
            afterMarkdown: "B"
        )
        // Starts from a state the previous revision didn't finish at, so merging
        // would claim a transition that never happened.
        let unrelated = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-30),
            kind: .userEdit,
            beforeMarkdown: "X",
            afterMarkdown: "Y"
        )

        #expect(LampDevotionalAgentRevisionCompactor.compact([first, unrelated], now: now).count == 2)
    }

    @Test func kindsStaySeparateAndRestorationsNeverMerge() {
        let typed = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-90), kind: .userEdit,
            beforeMarkdown: "A", afterMarkdown: "B"
        )
        let agent = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-60), kind: .agentEdit,
            beforeMarkdown: "B", afterMarkdown: "C"
        )
        let restoreOne = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-30), kind: .restoration,
            beforeMarkdown: "C", afterMarkdown: "A"
        )
        let restoreTwo = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-10), kind: .restoration,
            beforeMarkdown: "A", afterMarkdown: "C"
        )

        let compacted = LampDevotionalAgentRevisionCompactor.compact(
            [typed, agent, restoreOne, restoreTwo],
            now: now
        )
        #expect(compacted.count == 4)
    }

    @Test func agentTurnsStayDistinctHoweverOld() {
        // Ten minutes apart, two months ago: user edits like these would merge,
        // but each agent turn remains something a writer may want to undo alone.
        let turns = chain(.agentEdit, startingAt: now.addingTimeInterval(-60 * day), spacing: 10 * minute, count: 3, provider: "Codex")
        #expect(LampDevotionalAgentRevisionCompactor.compact(turns, now: now).count == 3)

        let oneTurn = chain(.agentEdit, startingAt: now.addingTimeInterval(-60 * day), spacing: 20, count: 3, provider: "Codex")
        #expect(LampDevotionalAgentRevisionCompactor.compact(oneTurn, now: now).count == 1)
    }

    @Test func agentEditsFromDifferentProvidersStayApart() {
        let codex = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-60), kind: .agentEdit, providerName: "Codex",
            beforeMarkdown: "A", afterMarkdown: "B"
        )
        let claude = LampDevotionalAgentRevision(
            createdAt: now.addingTimeInterval(-30), kind: .agentEdit, providerName: "Claude",
            beforeMarkdown: "B", afterMarkdown: "C"
        )
        #expect(LampDevotionalAgentRevisionCompactor.compact([codex, claude], now: now).count == 2)
    }

    @Test func documentsAreCompactedIndependently() {
        let draft = chain(startingAt: now.addingTimeInterval(-60), spacing: 5, count: 3)
        let outline = (0..<3).map { index in
            LampDevotionalAgentRevision(
                createdAt: now.addingTimeInterval(-58 + Double(index) * 5),
                kind: .userEdit,
                documentPath: "outline.md",
                beforeMarkdown: "outline \(index)",
                afterMarkdown: "outline \(index + 1)"
            )
        }

        let compacted = LampDevotionalAgentRevisionCompactor.compact(draft + outline, now: now)
        #expect(compacted.count == 2)
        #expect(Set(compacted.map(\.resolvedDocumentPath)) == ["draft.md", "outline.md"])
    }

    @Test func originalsThatComeBackThroughSyncAreRecognised() {
        // Sync merges revision folders by union, so another device republishes the
        // originals this one compacted away.
        let originals = chain(startingAt: now.addingTimeInterval(-60), spacing: 5, count: 5)
        let merged = LampDevotionalAgentRevisionCompactor.compact(originals, now: now)

        let afterSync = LampDevotionalAgentRevisionCompactor.removingReplaced(merged + originals)
        #expect(afterSync == merged)
    }

    @Test func aLargerMergeReplacesASmallerOne() {
        let originals = chain(startingAt: now.addingTimeInterval(-60), spacing: 5, count: 6)
        let partial = LampDevotionalAgentRevisionCompactor.compact(Array(originals.prefix(3)), now: now)
        let complete = LampDevotionalAgentRevisionCompactor.compact(originals, now: now)

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced(partial + complete)
        #expect(kept == complete)
    }

    @Test func compactingTheSameHistoryAnywhereGivesTheSameRevisions() {
        // Two devices compacting identical history must write identical files,
        // or each sync would add the other's copy back.
        let history = chain(startingAt: now.addingTimeInterval(-3 * day), spacing: 30, count: 30)
        let here = LampDevotionalAgentRevisionCompactor.compact(history, now: now)
        let there = LampDevotionalAgentRevisionCompactor.compact(history.shuffled(), now: now)
        #expect(here == there)

        // A device that compacted first and one that compacts the union afterwards
        // also agree.
        let union = LampDevotionalAgentRevisionCompactor.compact(here + history, now: now)
        #expect(union == here)
    }
}

struct LampAgentRevisionStoreCompactionTests {
    private func makeWorkspace() throws -> URL {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        return workspace
    }

    private func revisionFiles(in workspace: URL) throws -> [URL] {
        let directory = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
    }

    private typealias Store = LampDevotionalAgentRevisionStore

    @Test(arguments: [true, false])
    func bothConflictAnswersKeepEveryVersionAfterReload(keepMine: Bool) throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = root.appendingPathComponent("original")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let turn = UUID()
        try Store.record(kind: .incomingChange, providerName: "CLI", turnID: turn,
                         before: "A", after: "B", in: workspace, createdAt: date)
        try Store.record(kind: .conflictAnswer, turnID: turn, before: keepMine ? "B" : "M",
                         after: keepMine ? "M" : "B", in: workspace, createdAt: date)

        var previous = workspace
        for days in [0, 1, 30] {
            let copy = root.appendingPathComponent("day-\(days)")
            try FileManager.default.copyItem(at: previous, to: copy)
            try Store.compact(in: copy, now: date.addingTimeInterval(Double(days) * 86_400))
            let history = try Store.revisions(in: copy)
            #expect(history.map(\.kind) == [.conflictAnswer, .incomingChange])
            #expect(history.map(\.beforeMarkdown) == [keepMine ? "B" : "M", "A"])
            #expect(history.map(\.afterMarkdown) == [keepMine ? "M" : "B", "B"])
            #expect(history.allSatisfy { $0.turnID == nil && $0.providerName == nil && $0.createdAt == date })
            #expect(try Store.stateBefore(turn: turn, in: copy).isEmpty)
            previous = copy
        }
    }

    @Test func overlappingMergesSharingTheirLastEventSortBySurvivingID() {
        typealias Compactor = LampDevotionalAgentRevisionCompactor
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func edit(_ before: String, _ after: String) -> LampDevotionalAgentRevision {
            LampDevotionalAgentRevision(createdAt: date, kind: .userEdit,
                                         beforeMarkdown: before, afterMarkdown: after)
        }
        let a = edit("A", "common")
        let b = edit("B", "common")
        let c = edit("common", "C")
        let ac = Compactor.merge(a, c)
        let bc = Compactor.merge(b, c)
        let expected = [ac.id, bc.id].sorted { $0.uuidString < $1.uuidString }
        for order in [[ac, bc], [bc, ac]] {
            #expect(Compactor.compact(order, now: date).map(\.id) == expected)
        }
    }

    private func publish(_ revision: LampDevotionalAgentRevision, named name: String, in workspace: URL) throws {
        let folder = workspace.appendingPathComponent(".lamp/revisions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(revision).write(to: folder.appendingPathComponent(name + ".json"))
    }

    @Test func undoOrdersOverlappingMergesByTheirFirstEvents() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let turn = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func edit(_ suffix: String, _ sequence: UInt64, _ before: String, _ after: String) -> LampDevotionalAgentRevision {
            .init(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000" + suffix)!,
                  createdAt: date, kind: .agentEdit, beforeMarkdown: before, afterMarkdown: after,
                  turnID: turn, sequence: sequence)
        }
        // The later start has the smaller merge ID. Even the clocks tie.
        let last = edit("A", 3, "common", "final")
        let early = LampDevotionalAgentRevisionCompactor.merge(edit("2", 1, "original", "common"), last)
        let late = LampDevotionalAgentRevisionCompactor.merge(edit("1", 2, "middle", "common"), last)
        #expect(late.id.uuidString < early.id.uuidString)
        try publish(late, named: "a", in: workspace)
        try publish(early, named: "b", in: workspace)
        #expect(try Store.stateBefore(turn: turn, in: workspace)["draft.md"] == "original")
        #expect(try Store.revisions(in: workspace).map(\.id) == [early.id, late.id])
    }

    @Test func anEditInsideAnImportedRunCannotChangeTheUndoBaseline() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let turn = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func edit(_ sequence: UInt64, _ before: String, _ after: String) -> LampDevotionalAgentRevision {
            .init(createdAt: date, kind: .agentEdit, beforeMarkdown: before, afterMarkdown: after,
                  turnID: turn, sequence: sequence)
        }
        let run = LampDevotionalAgentRevisionCompactor.merge(edit(1, "A", "B"), edit(3, "B", "C"))
        let inside = edit(2, "X", "A")
        try publish(run, named: "run", in: workspace)
        try publish(inside, named: "inside", in: workspace)
        #expect(try Store.stateBefore(turn: turn, in: workspace)["draft.md"] == "A")
        try Store.compact(in: workspace, now: date)
        #expect(try Store.stateBefore(turn: turn, in: workspace)["draft.md"] == "A")
        #expect(try Store.revisions(in: workspace).map(\.id) == [run.id, inside.id])
    }

    @Test func syncedRetriesKeepOneBoundaryByFilename() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let event = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func copy(_ seconds: Double) -> LampDevotionalAgentRevision {
            .init(id: event, createdAt: date.addingTimeInterval(seconds), kind: .recoveredTyping,
                  beforeMarkdown: "B", afterMarkdown: "M")
        }
        try publish(copy(3), named: "z", in: workspace)
        try publish(.init(createdAt: date, kind: .userEdit, beforeMarkdown: "A", afterMarkdown: "B"),
                    named: "first", in: workspace)
        try publish(.init(createdAt: date.addingTimeInterval(2), kind: .userEdit,
                          beforeMarkdown: "B", afterMarkdown: "C"), named: "second", in: workspace)
        try publish(copy(1), named: "a", in: workspace)
        let retry = try Store.record(kind: .recoveredTyping, before: "B", after: "M", eventID: event, in: workspace)
        #expect(retry == copy(1))
        #expect(try Store.revisions(in: workspace).map(\.afterMarkdown) == ["C", "M", "B"])
        try Store.compact(in: workspace, now: date.addingTimeInterval(4))
        #expect(try Store.revisions(in: workspace).map(\.afterMarkdown) == ["C", "M", "B"])
        #expect(try revisionFiles(in: workspace).map(\.lastPathComponent).sorted() == ["a.json", "first.json", "second.json"])
        // The recovery between the edits keeps both originals out of the sync claims.
        #expect(Store.retiredRevisions(in: workspace).map(\.publishedName) == ["z.json"])
    }

    @Test func conflictingProtectedCopiesAreNeverDiscarded() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let event = UUID()
        for (name, text) in [("a", "é"), ("b", "e\u{301}")] {
            try publish(.init(id: event, kind: .recoveredTyping, beforeMarkdown: "A", afterMarkdown: text),
                        named: name, in: workspace)
        }
        #expect(throws: CocoaError.self) { try Store.revisions(in: workspace) }
        #expect(throws: CocoaError.self) {
            try Store.record(kind: .recoveredTyping, before: "A", after: "é", eventID: event, in: workspace)
        }
        #expect(throws: CocoaError.self) { try Store.compact(in: workspace) }
        #expect(try revisionFiles(in: workspace).count == 2)
    }

    @Test func anImportedMergeCannotRetireAProtectedEvent() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let event = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Store.record(kind: .recoveredTyping, before: "original", after: "typed", eventID: event,
                         in: workspace, createdAt: date)
        let merge = LampDevotionalAgentRevision(createdAt: date, kind: .userEdit,
                                                beforeMarkdown: "A", afterMarkdown: "C",
                                                updatedAt: date, replacedRevisionIDs: [event, UUID()])
        try publish(merge, named: "imported", in: workspace)
        #expect(throws: CocoaError.self) { try Store.revisions(in: workspace) }
        #expect(throws: CocoaError.self) { try Store.compact(in: workspace, now: date) }
        #expect(try revisionFiles(in: workspace).count == 2)
        #expect(Store.retiredRevisions(in: workspace).isEmpty)
    }

    @Test func protectedRetryCannotReplaceUnreadableHistory() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let event = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func record() throws {
            try Store.record(kind: .recoveredTyping, before: "A", after: "B",
                             eventID: event, in: workspace, createdAt: date)
        }
        try record()
        let file = try #require(try revisionFiles(in: workspace).first)
        let unknown = Data("new format".utf8)
        try unknown.write(to: file, options: .atomic)
        #expect(throws: CocoaError.self) { try record() }
        #expect(try Data(contentsOf: file) == unknown)
    }

    @Test func aRetiredIntermediateMergeCannotBecomeAProtectedEvent() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Store.record(kind: .userEdit, before: "A", after: "B", in: workspace, createdAt: date)
        try Store.record(kind: .userEdit, before: "B", after: "C", in: workspace, createdAt: date)
        let intermediate = try #require(try Store.revisions(in: workspace).first)
        try Store.record(kind: .userEdit, before: "C", after: "D", in: workspace, createdAt: date)
        let survivor = try #require(try Store.revisions(in: workspace).first)
        #expect(!survivor.coveredRevisionIDs.contains(intermediate.id))
        #expect(Store.retiredRevisions(in: workspace).contains { $0.id == intermediate.id })
        #expect(throws: CocoaError.self) {
            try Store.record(kind: .incomingChange, before: "D", after: "E", eventID: intermediate.id, in: workspace)
        }
        #expect(try Store.revisions(in: workspace) == [survivor])
    }

    @Test func aMergedOriginalCannotBecomeAProtectedEvent() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try #require(try Store.record(kind: .userEdit, before: "A", after: "B",
                                                  in: workspace, createdAt: date))
        try Store.record(kind: .userEdit, before: "B", after: "C", in: workspace, createdAt: date)
        // Sync carries the merge without the other device's retirement list.
        let imported = workspace.appendingPathComponent("imported")
        let directory = imported.appendingPathComponent(".lamp/revisions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let merge = try #require(try revisionFiles(in: workspace).first)
        try FileManager.default.copyItem(at: merge, to: directory.appendingPathComponent(merge.lastPathComponent))
        #expect(Store.retiredRevisions(in: imported).isEmpty)
        #expect(try Store.revisions(in: imported).first?.replacedRevisionIDs?.contains(first.id) == true)
        #expect(throws: CocoaError.self) {
            try Store.record(kind: .incomingChange, before: "C", after: "D", eventID: first.id, in: imported)
        }
        #expect(try revisionFiles(in: imported).count == 1)
    }

    @Test(arguments: ["M", "N"])
    func recoveryNeverBecomesAnAutosaveBaseline(submitted: String) throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        try Store.record(kind: .incomingChange, before: "A", after: "B", in: workspace)
        try Store.record(kind: .recoveredTyping, before: "B", after: "M", in: workspace)
        try Store.record(kind: .userEdit, before: "B", after: submitted, continuingLatest: true, in: workspace)
        let history = try Store.revisions(in: workspace)
        #expect(history.map(\.kind) == [.userEdit, .recoveredTyping, .incomingChange])
        #expect(history.first?.beforeMarkdown == "B")
        #expect(history.first?.afterMarkdown == submitted)
    }

    @Test func anOlderIndependentCounterCannotHideANewTurn() throws {
        let root = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old")
        let local = root.appendingPathComponent("local")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let turn = UUID()
        for index in 1...9 {
            try Store.record(kind: .userEdit, documentPath: "notes.md", before: "\(index)", after: "\(index + 1)",
                             in: old, createdAt: date)
        }
        try Store.record(kind: .agentEdit, turnID: UUID(), before: "A", after: "B", in: old, createdAt: date)
        try Store.record(kind: .incomingChange, before: "B", after: "C", in: local, createdAt: date.addingTimeInterval(1))
        for file in try revisionFiles(in: old) {
            try FileManager.default.copyItem(at: file, to: local.appendingPathComponent(".lamp/revisions/" + file.lastPathComponent))
        }
        try Store.compact(in: local, now: date.addingTimeInterval(31 * 86_400))
        #expect(try Store.revisions(in: local).map(\.afterMarkdown) == ["C", "B"])
        try Store.record(kind: .agentEdit, turnID: turn, before: "C", after: "B", in: local, createdAt: date)
        #expect(try Store.stateBefore(turn: turn, in: local)["draft.md"] == "C")
        #expect(try Store.revisions(in: local).map(\.afterMarkdown) == ["B", "C", "B"])
    }

    @Test func anUnrelatedMergeCannotFailAnAnswerAfterItLands() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try #require(try Store.record(kind: .userEdit, before: "A", after: "B",
                                              in: workspace, createdAt: date))
        let second = try #require(try Store.record(kind: .userEdit, before: "B", after: "C",
                                               in: workspace, createdAt: date.addingTimeInterval(600)))
        let merged = LampDevotionalAgentRevisionCompactor.merge(first, second)
        let blocked = workspace.appendingPathComponent(".lamp/revisions/1800000000000-\(merged.id.uuidString).json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        let later = date.addingTimeInterval(2 * 86_400)
        #expect(throws: (any Error).self) { try Store.compact(in: workspace, now: later) }
        try Store.record(kind: .conflictAnswer, before: "M", after: "C", in: workspace, createdAt: later)
        #expect(try Store.revisions(in: workspace).first?.beforeMarkdown == "M")
    }

    @Test func consecutiveArrivalsAndRecoveriesNeverMerge() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Store.record(kind: .incomingChange, before: "A", after: "B", in: workspace, createdAt: date)
        try Store.record(kind: .incomingChange, before: "B", after: "A", in: workspace, createdAt: date)
        try Store.record(kind: .recoveredTyping, before: "A", after: "M", in: workspace, createdAt: date)
        try Store.record(kind: .recoveredTyping, before: "M", after: "N", in: workspace, createdAt: date)
        try Store.compact(in: workspace, now: date.addingTimeInterval(31 * 86_400))
        let history = try Store.revisions(in: workspace)
        #expect(history.map(\.afterMarkdown) == ["N", "M", "A", "B"])
        #expect(history.map(\.beforeMarkdown) == ["M", "A", "B", "A"])
        #expect(try revisionFiles(in: workspace).count == 4)
    }

    @Test func onlyTheSameEventIsADuplicate() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let event = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try Store.record(kind: .conflictAnswer, before: "A", after: "B", in: workspace, createdAt: date)
        try Store.record(kind: .conflictAnswer, before: "M", after: "B", eventID: event,
                         in: workspace, createdAt: date)
        try Store.record(kind: .conflictAnswer, before: "M", after: "B", eventID: UUID(),
                         in: workspace, createdAt: date)
        // Retiring a second name for this same event must still allow its retry.
        let file = try #require(try revisionFiles(in: workspace).first { $0.lastPathComponent.contains(event.uuidString) })
        try FileManager.default.copyItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent("copy.json"))
        try Store.record(kind: .userEdit, before: "B", after: "next", in: workspace, createdAt: date)
        #expect(Store.retiredRevisions(in: workspace).contains { $0.id == event })
        try Store.compact(in: workspace, now: date.addingTimeInterval(31 * 86_400))
        try Store.record(kind: .conflictAnswer, before: "M", after: "B", eventID: event,
                         in: workspace, createdAt: date.addingTimeInterval(32 * 86_400))
        let history = try Store.revisions(in: workspace)
        #expect(history.map(\.beforeMarkdown) == ["B", "M", "M", "A"])
        #expect(history.filter { $0.id == event }.map(\.createdAt) == [date])
        #expect(try revisionFiles(in: workspace).count == 4)
        #expect(throws: CocoaError.self) {
            try Store.record(kind: .conflictAnswer, before: "other", after: "B", eventID: event, in: workspace)
        }
    }

    @Test func recordOrderSurvivesClockReversalMergesAndTagging() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let earlier = date.addingTimeInterval(-100)
        let turn = UUID()
        try Store.record(kind: .agentEdit, turnID: turn, before: "A", after: "B", in: workspace, createdAt: date)
        try Store.record(kind: .userEdit, before: "B", after: "C", in: workspace, createdAt: earlier)
        try Store.record(kind: .userEdit, before: "C", after: "D", in: workspace, createdAt: earlier)
        try Store.record(kind: .agentEdit, before: "D", after: "E", in: workspace, createdAt: earlier)
        try Store.record(kind: .agentEdit, turnID: turn, before: "D", after: "E", in: workspace, createdAt: date)
        try Store.record(kind: .recoveredTyping, before: "D", after: "F", continuingLatest: true,
                         in: workspace, createdAt: earlier)
        try Store.compact(in: workspace, now: date.addingTimeInterval(31 * 86_400))
        let history = try Store.revisions(in: workspace)
        #expect(history.map(\.afterMarkdown) == ["F", "E", "D", "B"])
        #expect(history.map(\.beforeMarkdown) == ["D", "D", "B", "A"])
        #expect(history.map(\.sequence) == [5, 4, 3, 1])
        #expect(history.map(\.createdAt) == [earlier, earlier, earlier, date])
        #expect(try Store.stateBefore(turn: turn, in: workspace)["draft.md"] == "A")
    }

    @Test func autosavesWhileTypingLeaveOneRevisionOnDisk() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<50 {
            try LampDevotionalAgentRevisionStore.record(
                kind: .userEdit,
                before: "draft \(index)",
                after: "draft \(index + 1)",
                in: workspace,
                createdAt: start.addingTimeInterval(Double(index) * 5)
            )
        }

        #expect(try revisionFiles(in: workspace).count == 1)
        let revisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(revisions.count == 1)
        #expect(revisions.first?.beforeMarkdown == "draft 0")
        #expect(revisions.first?.afterMarkdown == "draft 50")
    }

    @Test func aRepeatedNotificationAfterAMergedRunIsIgnored() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "B", in: workspace, createdAt: start
        )
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "B", after: "C", in: workspace, createdAt: start.addingTimeInterval(5)
        )
        // The merged revision now runs A → C; the same B → C replacement reported
        // a second time is not a new change.
        let duplicate = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "B", after: "C", in: workspace, createdAt: start.addingTimeInterval(6)
        )

        #expect(duplicate == nil)
        #expect(try LampDevotionalAgentRevisionStore.revisions(in: workspace).count == 1)
    }

    @Test func anAutosaveContinuesFromAnAgentChangeItDidNotSee() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // The editor last saved "mine", an agent then rewrote the draft, and the
        // writer kept typing from their own copy.
        try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit,
            before: "mine",
            after: "agent",
            in: workspace,
            createdAt: start
        )
        let saved = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit,
            before: "mine",
            after: "mine and more",
            continuingLatest: true,
            in: workspace,
            createdAt: start.addingTimeInterval(2)
        )

        // Recorded from the agent's result, so that version stays somewhere the
        // writer can get back to.
        #expect(saved?.beforeMarkdown == "agent")
        #expect(saved?.afterMarkdown == "mine and more")
        let revisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(revisions.map(\.afterMarkdown) == ["mine and more", "agent"])
    }

    @Test func anAutosaveOfTextAnAgentAlreadyWroteIsNotRecordedTwice() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit,
            before: "mine",
            after: "agent",
            in: workspace,
            createdAt: start
        )
        // The editor has taken the agent's draft in and saved it. The transition
        // is already recorded, under the kind that made it.
        let duplicate = try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit,
            before: "mine",
            after: "agent",
            continuingLatest: true,
            in: workspace,
            createdAt: start.addingTimeInterval(2)
        )

        #expect(duplicate == nil)
        #expect(try LampDevotionalAgentRevisionStore.revisions(in: workspace).count == 1)
    }

    @Test func theHistoryTokenMovesOnlyWhenTheHistoryDoes() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(LampDevotionalAgentRevisionStore.historyToken(in: workspace)
            == LampDevotionalAgentRevisionStore.historyToken(in: workspace))

        let empty = LampDevotionalAgentRevisionStore.historyToken(in: workspace)
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "A", after: "B", in: workspace, createdAt: start
        )
        let recorded = LampDevotionalAgentRevisionStore.historyToken(in: workspace)
        #expect(recorded != empty)
        // A read does not move it, which is what lets the pane skip one.
        _ = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(LampDevotionalAgentRevisionStore.historyToken(in: workspace) == recorded)
    }

    @Test func compactionLeavesUnreadableFilesAlone() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let directory = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unreadable = directory.appendingPathComponent("from-a-newer-version.json")
        try Data("not a revision".utf8).write(to: unreadable)

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<3 {
            try LampDevotionalAgentRevisionStore.record(
                kind: .userEdit,
                before: "s\(index)",
                after: "s\(index + 1)",
                in: workspace,
                createdAt: start.addingTimeInterval(Double(index) * 5)
            )
        }

        #expect(FileManager.default.fileExists(atPath: unreadable.path))
        #expect(try revisionFiles(in: workspace).count == 2)
    }

    @Test func compactionRemovesOriginalsBroughtBackBySync() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let directory = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let originals = (0..<4).map { index in
            LampDevotionalAgentRevision(
                createdAt: start.addingTimeInterval(Double(index) * 5),
                kind: .userEdit,
                documentPath: "draft.md",
                beforeMarkdown: "s\(index)",
                afterMarkdown: "s\(index + 1)"
            )
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        func store(_ revision: LampDevotionalAgentRevision) throws {
            let name = "\(Int64(revision.createdAt.timeIntervalSince1970 * 1_000))-\(revision.id.uuidString).json"
            try encoder.encode(revision).write(to: directory.appendingPathComponent(name))
        }
        for revision in originals { try store(revision) }

        try LampDevotionalAgentRevisionStore.compact(in: workspace, now: start.addingTimeInterval(60))
        #expect(try revisionFiles(in: workspace).count == 1)

        // A pull from another device restores the originals alongside the merge.
        for revision in originals { try store(revision) }
        #expect(try LampDevotionalAgentRevisionStore.revisions(in: workspace).count == 1)
        try LampDevotionalAgentRevisionStore.compact(in: workspace, now: start.addingTimeInterval(60))
        #expect(try revisionFiles(in: workspace).count == 1)
    }

    @Test func aRunThatEndsWhereItBeganIsHiddenButKept() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "Draft", after: "Draft!", in: workspace, createdAt: start
        )
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "Draft!", after: "Draft", in: workspace, createdAt: start.addingTimeInterval(5)
        )

        // Nothing to show — but the file stays, so the originals it replaced
        // are still recognised if another device sends them back.
        #expect(try LampDevotionalAgentRevisionStore.revisions(in: workspace).isEmpty)
        #expect(try revisionFiles(in: workspace).count == 1)
    }

    /// The history the store reads is held decoded against the folder's
    /// identity as well as the count and the newest date. A revision sync
    /// replaces keeps its own date, so where that is older than the newest
    /// the count and the date stay put, and the decoded copy held from
    /// before was served again.
    @Test func aRevisionReplacedUnderAnOlderDateIsReadAgain() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let older = Date(timeIntervalSince1970: 1_800_000_000)
        try LampDevotionalAgentRevisionStore.record(kind: .agentEdit, before: "One", after: "Two", in: workspace, createdAt: older)
        try LampDevotionalAgentRevisionStore.record(
            kind: .userEdit, before: "Two", after: "Three", in: workspace, createdAt: older.addingTimeInterval(86_400 * 3)
        )
        let first = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(first.map(\.afterMarkdown).sorted() == ["Three", "Two"])

        // Sync's merge: the older file replaced whole, by a rename, its own
        // date put back.
        let folder = workspace.appendingPathComponent(".lamp/revisions", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
        let file = folder.appendingPathComponent(try #require(names.first))
        let dated = try #require(LampFileModification.date(of: file))
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(json["afterMarkdown"] as? String == "Two")
        json["afterMarkdown"] = "Two, as another Mac has it"
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: dated], ofItemAtPath: file.path)

        let again = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(again.map(\.afterMarkdown).sorted() == ["Three", "Two, as another Mac has it"], "the decoded history from before the merge was served")
    }
}

/// Putting a version back is a deliberate act, and what it replaces has to
/// be written down whatever the history already says.
struct LampAgentRevisionRestorationTests {
    @Test func restoringTwiceKeepsWhatWasTypedInBetween() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, before: "Mine", after: "The agent's",
            in: workspace, createdAt: at(10)
        )
        // Put back, then typed in, then put back again — the second restore
        // used to be read as a repeat of the first and recorded nothing, so
        // the writing in between was overwritten and nowhere to be found.
        try LampDevotionalAgentRevisionStore.record(
            kind: .restoration, before: "The agent's", after: "Mine",
            in: workspace, createdAt: at(20)
        )
        let second = try LampDevotionalAgentRevisionStore.record(
            kind: .restoration, before: "Mine, with a new paragraph", after: "Mine",
            in: workspace, createdAt: at(30)
        )

        #expect(second != nil, "a restore from a state the history does not end at is a change")
        let revisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(
            revisions.contains { $0.beforeMarkdown == "Mine, with a new paragraph" },
            "the paragraph typed between the two restores is recoverable"
        )
    }

    @Test func restoringToWhatIsAlreadyThereRecordsNothing() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        #expect(try LampDevotionalAgentRevisionStore.record(
            kind: .restoration, before: "Mine", after: "Mine", in: workspace
        ) == nil)
    }
}

/// History tidied by a Lamp that does not know about turns.
struct LampAgentRevisionAttributionTests {
    @Test func anUntaggedMergeGivesWayToTheTaggedChangesItCovers() {
        let turn = UUID()
        let first = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "B", turnID: turn
        )
        let second = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 20), kind: .agentEdit,
            beforeMarkdown: "B", afterMarkdown: "C", turnID: UUID()
        )
        // What an older client writes when it merges the two: the same span,
        // and nothing left to say which turn either change belonged to.
        let merged = LampDevotionalAgentRevision(
            createdAt: first.createdAt, kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "C",
            updatedAt: second.createdAt,
            replacedRevisionIDs: [first.id, second.id]
        )

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced([first, second, merged])
        #expect(Set(kept.map(\.id)) == [first.id, second.id], "the coarser record is the one that goes")
    }

    @Test func aTaggedMergeStillReplacesWhatItCovers() {
        let turn = UUID()
        let first = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "B", turnID: turn
        )
        let second = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 20), kind: .agentEdit,
            beforeMarkdown: "B", afterMarkdown: "C", turnID: turn
        )
        let merged = LampDevotionalAgentRevision(
            createdAt: first.createdAt, kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "C",
            updatedAt: second.createdAt,
            replacedRevisionIDs: [first.id, second.id],
            turnID: turn
        )

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced([first, second, merged])
        #expect(kept.map(\.id) == [merged.id])
    }

    /// The originals need not still be files of their own. This device may
    /// have merged them already, so what covers them is a tagged merge —
    /// and asking for the originals by id would find nothing and let the
    /// legacy merge take both turns with it.
    @Test func aSurvivingTaggedMergeCountsAsTheOriginalsItCovers() {
        let firstTurn = UUID(), secondTurn = UUID()
        let a = UUID(), b = UUID()
        let merged = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "C",
            updatedAt: Date(timeIntervalSince1970: 12),
            replacedRevisionIDs: [a, b], turnID: firstTurn
        )
        let later = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 20), kind: .agentEdit,
            beforeMarkdown: "C", afterMarkdown: "D", turnID: secondTurn
        )
        // What an older Lamp writes, having merged all three: it names the
        // original changes, not the merge that now stands for two of them.
        let legacy = LampDevotionalAgentRevision(
            createdAt: merged.createdAt, kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "D",
            updatedAt: later.createdAt,
            replacedRevisionIDs: [a, b, later.id]
        )

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced([merged, later, legacy])
        #expect(Set(kept.map(\.id)) == [merged.id, later.id])
        #expect(kept.compactMap(\.turnID).count == 2, "both turns can still be undone")
    }

    /// Only where the originals are all still here. A merge whose changes
    /// are nowhere else is the only copy of them.
    @Test func anUntaggedMergeStandsWhenItsOriginalsAreGone() {
        let first = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "B", turnID: UUID()
        )
        let merged = LampDevotionalAgentRevision(
            createdAt: first.createdAt, kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "C",
            updatedAt: Date(timeIntervalSince1970: 20),
            replacedRevisionIDs: [first.id, UUID()]
        )

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced([merged])
        #expect(kept.map(\.id) == [merged.id])
    }
}

/// Undoing a turn takes everything after it, so what it puts back has to
/// account for all of them.
struct LampAgentTurnSuffixUndoTests {
    @Test func theStateBeforeIsTheStateBeforeTheEarliestTurnGoing() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("suffix-undo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        let first = UUID(), second = UUID()
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: first, before: "A", after: "B",
            in: workspace, createdAt: at(10)
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: second, documentPath: "notes.md",
            before: "", after: "A note", in: workspace, createdAt: at(400)
        )

        // The named turn alone: the draft goes back, and the second turn's
        // note stays although its question is about to be taken away.
        let named = try LampDevotionalAgentRevisionStore.stateBefore(turn: first, in: workspace)
        #expect(named["notes.md"] == nil)

        let going = try LampDevotionalAgentRevisionStore.stateBefore(
            turns: [first, second], in: workspace
        )
        #expect(going[LampDevotionalAgentRevisionStore.primaryDocumentPath] == "A")
        #expect(going["notes.md"] == "", "the second turn's document is in the answer, so the undo refuses")
    }
}

/// Two panes on one workspace both notice what the agent wrote.
struct LampAgentRevisionTurnOwnershipTests {
    @Test func aTaggedRecordReplacesTheUntaggedOneItRepeats() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("turn-ownership-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        // The pane that opened during the run and had no turn to mark it with.
        let untagged = try #require(try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, before: "A", after: "B", in: workspace, createdAt: at(10)
        ))
        let turn = UUID()
        let tagged = try #require(try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: turn, before: "A", after: "B",
            in: workspace, createdAt: at(11)
        ))
        #expect(tagged.turnID == turn)

        let revisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(revisions.count == 1, "one record of the change, not two")
        #expect(revisions.first?.turnID == turn)
        #expect(revisions.first?.coveredRevisionIDs.contains(untagged.id) == true)

        // And the turn can be undone, which was the point.
        let before = try LampDevotionalAgentRevisionStore.stateBefore(turn: turn, in: workspace)
        #expect(before[LampDevotionalAgentRevisionStore.primaryDocumentPath] == "A")
    }

    @Test func anUntaggedRepeatDoesNotDisplaceATaggedRecord() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("turn-ownership-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        let turn = UUID()
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: turn, before: "A", after: "B",
            in: workspace, createdAt: at(10)
        )
        #expect(try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, before: "A", after: "B", in: workspace, createdAt: at(11)
        ) == nil)
        let revisions = try LampDevotionalAgentRevisionStore.revisions(in: workspace)
        #expect(revisions.count == 1)
        #expect(revisions.first?.turnID == turn)
    }
}

/// Tidying history must never take a version with it.
struct LampAgentRevisionDemotionSafetyTests {
    private func merge(
        _ before: String, _ after: String, covering: [UUID],
        turn: UUID? = nil, at seconds: Double = 10
    ) -> LampDevotionalAgentRevision {
        LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: seconds), kind: .agentEdit,
            beforeMarkdown: before, afterMarkdown: after,
            updatedAt: Date(timeIntervalSince1970: seconds + 1),
            replacedRevisionIDs: covering, turnID: turn
        )
    }

    /// Overlapping legacy merges can each find one of the others holding
    /// what they need. Demoted together, a version that was in none of the
    /// survivors is gone for good.
    @Test func overlappingLegacyMergesDoNotJustifyEachOther() {
        let a = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "B", turnID: UUID()
        )
        let d = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 40), kind: .agentEdit,
            beforeMarkdown: "D", afterMarkdown: "E", turnID: UUID()
        )
        let b = UUID(), c = UUID()
        let ab = merge("A", "C", covering: [a.id, b], at: 10)
        let abc = merge("A", "D", covering: [a.id, b, c], at: 11)
        let cd = merge("C", "E", covering: [c, d.id], at: 30)

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced([a, d, ab, abc, cd])
        #expect(
            kept.contains { $0.afterMarkdown == "C" } || kept.contains { $0.beforeMarkdown == "C" },
            "the version between the merges is still somewhere in the history"
        )
        // Demotion takes none of them: each is justified only by another
        // that the same pass could remove. What is left is the ordinary
        // replacement rule's answer, which covers every change end to end.
        #expect(Set(kept.map(\.id)) == [abc.id, cd.id])
    }

    /// What tidying may lose is an **intermediate** of a run somebody
    /// already merged. What it may never leave is a gap: a kept record
    /// starting from a version no kept record ends at.
    @Test func whatSurvivesIsStillAChain() {
        let a = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "B", turnID: UUID()
        )
        let bID = UUID(), c = UUID(), d = UUID()
        let b = LampDevotionalAgentRevision(
            id: bID, createdAt: Date(timeIntervalSince1970: 20), kind: .agentEdit,
            beforeMarkdown: "B", afterMarkdown: "C"
        )
        let ab = merge("A", "C", covering: [a.id, bID], at: 10)
        let bcd = merge("B", "E", covering: [bID, c, d], at: 20)

        let kept = LampDevotionalAgentRevisionCompactor.removingReplaced([a, b, ab, bcd])
            .sorted { $0.createdAt < $1.createdAt }
        let ends = Set(kept.map(\.afterMarkdown))
        let starts = kept.dropFirst().map(\.beforeMarkdown)
        #expect(
            starts.allSatisfy(ends.contains),
            "every record left starts where another one finished: \(kept.map { "\($0.beforeMarkdown)->\($0.afterMarkdown)" })"
        )
    }

    /// Which record a directory happens to list first must not decide
    /// whether a turn keeps its name.
    @Test func theAnswerDoesNotDependOnTheOrderTheyAreRead() {
        let turn = UUID()
        let first = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 10), kind: .agentEdit,
            beforeMarkdown: "A", afterMarkdown: "B", turnID: turn
        )
        let second = LampDevotionalAgentRevision(
            createdAt: Date(timeIntervalSince1970: 20), kind: .agentEdit,
            beforeMarkdown: "B", afterMarkdown: "C"
        )
        let legacy = merge("A", "C", covering: [first.id, second.id], at: 10)

        let orders: [[LampDevotionalAgentRevision]] = [
            [first, second, legacy], [legacy, first, second], [second, legacy, first],
            [legacy, second, first], [first, legacy, second], [second, first, legacy],
        ]
        let answers = Set(orders.map { order in
            LampDevotionalAgentRevisionCompactor.removingReplaced(order)
                .map(\.id.uuidString).sorted().joined(separator: ",")
        })
        #expect(answers.count == 1, "one answer, whatever order they were read in")
    }
}

/// Which turn followed which is the conversation's to say, not a clock's.
struct LampAgentTurnBaselineOrderTests {
    @Test func theBaselineComesFromTheEarliestTurnInTheConversation() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("baseline-order-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let first = UUID(), second = UUID()
        // The second turn's change carries the earlier time: it was made on
        // a device whose clock is behind.
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: second, before: "B", after: "C",
            in: workspace, createdAt: Date(timeIntervalSince1970: 160)
        )
        _ = try LampDevotionalAgentRevisionStore.record(
            kind: .agentEdit, turnID: first, before: "A", after: "B",
            in: workspace, createdAt: Date(timeIntervalSince1970: 200)
        )

        let before = try LampDevotionalAgentRevisionStore.stateBefore(
            turns: [first, second], in: workspace
        )
        #expect(before[LampDevotionalAgentRevisionStore.primaryDocumentPath] == "A")
    }
}

/// What one turn changed in the workspace.
struct LampAgentTurnEditsTests {
    @Test func onlyTheAgentsOwnEditsInThatTurnCount() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("turn-edits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let turn = UUID(), earlier = UUID(), later = UUID()
        func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        func record(
            _ kind: LampDevotionalAgentRevisionKind, _ before: String, _ after: String,
            at date: Date, turn: UUID? = nil, document: String = "draft.md"
        ) throws {
            _ = try LampDevotionalAgentRevisionStore.record(
                kind: kind, turnID: turn, documentPath: document,
                before: before, after: after, in: workspace, createdAt: date
            )
        }

        try record(.agentEdit, "", "First draft", at: at(5), turn: earlier)
        try record(.agentEdit, "First draft", "Tighter draft", at: at(11), turn: turn)
        try record(.agentEdit, "Tighter draft", "Tighter still", at: at(14), turn: turn)
        try record(.agentEdit, "", "A note", at: at(15), turn: turn, document: "notes.md")
        // Typed by the person while the reply arrived: theirs, not the
        // turn's, though it happened inside it.
        try record(.userEdit, "Tighter still", "Tighter still, mine", at: at(16))
        try record(.agentEdit, "Tighter still, mine", "Later work", at: at(25), turn: later)

        let edits = try LampDevotionalAgentRevisionStore.agentEdits(in: workspace, forTurn: turn)
        #expect(Set(edits.keys) == ["draft.md", "notes.md"])

        let before = try LampDevotionalAgentRevisionStore.stateBefore(turn: turn, in: workspace)
        #expect(
            before["draft.md"] == "First draft",
            "what it said before this turn touched it, not before the one before"
        )
        #expect(before["notes.md"] == "")

        // The run before this turn is a separate record, though it is
        // seconds away and would otherwise have been merged into it.
        #expect(
            try LampDevotionalAgentRevisionStore.stateBefore(turn: earlier, in: workspace)["draft.md"]
                == ""
        )
    }
}
