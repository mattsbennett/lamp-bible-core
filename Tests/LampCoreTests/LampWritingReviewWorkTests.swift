import Foundation
import Testing
import LampCore

@MainActor
struct LampWritingReviewWorkTests {
    @Test func aPlaceInLineIsFilledInOrderAndGivingUpMovesTheLineOn() async {
        let log = Log()
        let work = LampWritingReviewWork()
        let first = work.reserve()
        work.run { await log.add("second") }
        let third = work.reserve()
        third.giveUp()
        let accepted = first.fill { await log.add("first") }
        #expect(accepted)
        await work.drained()
        #expect(await log.entries == ["first", "second"])
    }

    @Test func workFilledInAfterItsPlaceGaveUpIsDroppedNotRunLate() async {
        let work = LampWritingReviewWork()
        work.reservationPatience = .zero
        let log = Log()
        let late = work.reserve()
        work.run { await log.add("after") }
        await work.drained()
        let accepted = late.fill { await log.add("late") }
        #expect(!accepted)
        await work.drained()
        #expect(await log.entries == ["after"])
    }

    private actor Log {
        var entries: [String] = []
        func add(_ entry: String) { entries.append(entry) }
    }

    @Test func eachRunHoldsFromQueueingUntilItFinishes() async {
        var events: [String] = []
        let work = LampWritingReviewWork {
            events.append("begin")
            return { events.append("end") }
        }
        let first = work.reserve()
        work.run { await MainActor.run { events.append("second") } }
        #expect(events == ["begin", "begin"])
        first.fill { await MainActor.run { events.append("first") } }
        await work.drained()
        #expect(events == ["begin", "begin", "first", "end", "second", "end"])
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let previous = "One alpha beta gamma three."
    private let current = "One alpha mine beta gamma three."

    private func markedStore() throws -> LampWritingReviewStore {
        let store = LampWritingReviewStore(rootURL: root)
        try store.save(LampWritingReview(writingID: "w").markingAssistantChange(from: "One two three.", to: previous))
        return store
    }

    @Test func aLaterSuccessfulSaveOvertakesAnEarlierCarry() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try markedStore()
        let before = try store.review(writingID: "w")
        let work = LampWritingReviewWork()
        let texts = LampWritingReviewTexts()
        let saves = LampWritingReviewWork.Saves(work: work, texts: texts)
        defer { withExtendedLifetime(saves) {} }
        let first = saves.reserveCarry(for: "w")
        let second = saves.reserveCarry(for: "w")
        // The later save finishes first and leaves the marked text alone.
        second.saved(in: store, from: { previous }, to: { previous }, known: [], stillStored: { _ in true })
        first.saved(in: store, from: { previous }, to: { current }, known: [], stillStored: { _ in true })
        await work.drained()
        #expect(try store.review(writingID: "w") == before)
        #expect(texts.known(for: .init(writingID: "w")) == [previous])
    }

    @Test func aSaveNoLongerStoredLeavesTheMarksAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try markedStore()
        let before = try store.review(writingID: "w")
        let work = LampWritingReviewWork()
        let texts = LampWritingReviewTexts()
        let saves = LampWritingReviewWork.Saves(work: work, texts: texts)
        let carry = saves.reserveCarry(for: "w")
        carry.saved(in: store, from: { previous }, to: { current }, known: [], stillStored: { _ in false })
        await work.drained()
        #expect(try store.review(writingID: "w") == before)
        #expect(texts.known(for: .init(writingID: "w")).isEmpty)
    }

    @Test func aCarryReportsOnlyAChangeAndRemembersTheText() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try markedStore()
        let work = LampWritingReviewWork()
        let texts = LampWritingReviewTexts()
        let saves = LampWritingReviewWork.Saves(work: work, texts: texts)
        var writes = 0
        for _ in 0..<2 {
            let carry = saves.reserveCarry(for: "w")
            carry.saved(
                in: store, from: { previous }, to: { current }, known: [],
                stillStored: { $0 == current }, onWrite: { writes += 1 }
            )
            await work.drained()
            #expect(writes == 1)
        }
        let ranges = try store.review(writingID: "w").highlightedRanges(in: current)
        #expect(ranges.map { (current as NSString).substring(with: $0) } == ["alpha", "beta gamma"])
        #expect(texts.known(for: .init(writingID: "w")) == [current])
    }
}
