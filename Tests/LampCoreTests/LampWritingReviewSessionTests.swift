import Foundation
import Testing
@testable import LampCore

struct LampWritingReviewPageChangeTests {
    // MARK: - What the page is told a restore would do

    /// The crossing is positional: one entry to each range the marks are
    /// drawn in, in the order they stand, because that is the order the
    /// page finds its markers in. An entry that did not line up would put
    /// one passage's wording under another's button.
    private func changes(
        _ review: LampWritingReview, in text: String
    ) -> [LampWritingReview.Change?] {
        review.changes(in: text, ranges: review.highlightedRanges(in: text))
    }

    @Test func thePageIsToldWhatComesBackAndWhatGoes() throws {
        let review = LampWritingReview(writingID: "w")
            .markingAssistantChange(from: "The quick brown fox.", to: "The slow red fox.")
        let told = changes(review, in: "The slow red fox.")
        #expect(told.count == 1)
        #expect(told[0]?.now == "slow red")
        #expect(told[0]?.before == "quick brown")
        #expect(told[0]?.reason == nil)
    }

    /// What goes is the mark *and* the space the assistant put in with it,
    /// so the page shows the writer the same thing the restore does.
    @Test func whatGoesIncludesTheSpaceThatCameWithIt() throws {
        let review = LampWritingReview(writingID: "w")
            .markingAssistantChange(from: "One two.", to: "One alpha two.")
        let told = changes(review, in: "One alpha two.")
        #expect(told[0]?.now == "alpha ")
        #expect(told[0]?.before == "")
    }

    /// Where the assistant only took words out there is nothing to see in
    /// the text at all, which is why the page is told rather than left to
    /// work it out from a zero-width marker.
    @Test func aPlaceWordsWereTakenOutSaysWhatWouldComeBack() throws {
        let old = "First sentence. Second sentence. Third sentence."
        let review = LampWritingReview(writingID: "w")
            .markingAssistantChange(from: old, to: "First sentence. Third sentence.")
        let told = changes(review, in: "First sentence. Third sentence.")
        #expect(told[0]?.now == "")
        #expect(told[0]?.before == "Second sentence. ")
    }

    @Test func aPassageTypedIntoSaysWhyItCannotComeBack() throws {
        let review = LampWritingReview(writingID: "w")
            .markingAssistantChange(from: "One two three.", to: "One alpha beta three.")
        let typed = "One alpha mine beta three."
        let carried = review.carryingWriterEdit(from: "One alpha beta three.", to: typed)
        let told = changes(carried, in: typed)
        #expect(told.allSatisfy { $0?.before == nil })
        #expect(told.contains { $0?.reason == "edited" })
    }

    /// A passage whose wording was never kept is not the writer's doing, so
    /// the page is given nothing to say about it rather than a reason that
    /// would read as an accusation.
    @Test func aPassageWhoseWordingWasNeverKeptSaysNothing() throws {
        var review = LampWritingReview(writingID: "w")
            .markingAssistantChange(from: "The quick brown fox.", to: "The slow red fox.")
        review.wordings = []
        #expect(changes(review, in: "The slow red fox.") == [nil])
    }

    /// The page presses by this label, not by a range of the writing's
    /// Markdown: it widens a range to a whole link when it writes markers,
    /// which put two changes in one link label under one button.
    @Test func eachEntryNamesTheMarksItsPassageStandsIn() throws {
        let review = LampWritingReview(writingID: "w")
            .markingAssistantChange(from: "The quick brown fox.", to: "The slow red fox.")
        let told = changes(review, in: "The slow red fox.")
        let id = try #require(review.marks.first?.id)
        #expect(told[0]?.id == id.uuidString)
    }

    @Test func anEntryNamingSeveralMarksSortsThem() throws {
        let one = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!
        let two = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        #expect(LampWritingReview.Change.id(of: [one, two]) == "\(two.uuidString),\(one.uuidString)")
    }

    @Test func thereIsOneEntryToEachDrawnPassageInTheOrderTheyStand() throws {
        let old = "Alpha stands here.\n\nBeta stands here.\n\nGamma stands here."
        let new = "Alpha sits here.\n\nBeta stands here.\n\nGamma rests here."
        let review = LampWritingReview(writingID: "w").markingAssistantChange(from: old, to: new)
        let told = changes(review, in: new)
        #expect(told.count == review.highlightedRanges(in: new).count)
        #expect(told.compactMap { $0?.before } == ["stands", "stands"])
        #expect(told.compactMap { $0?.now } == ["sits", "rests"])
    }
}

@MainActor
struct LampWritingReviewSessionTests {
    private func library() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("review-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    private final class Clock {
        private(set) var registered: [Duration] = []
        private var checked = 0
        var onSleep: Session.Sleep?

        // Stop at the poll and let settles run to completion. Check the
        // registration after the operation returns, even if it never slept.
        func sleep(_ duration: Duration) async throws {
            registered.append(duration)
            if let onSleep { return try await onSleep(duration) }
            guard duration == .milliseconds(300) else { throw CancellationError() }
        }

        func expectWait(_ duration: Duration, sourceLocation: SourceLocation) {
            #expect(Array(registered.dropFirst(checked)) == [duration], sourceLocation: sourceLocation)
            checked = registered.count
        }
    }

    private typealias Session = LampWritingReviewSession
    private typealias Place = LampWritingReviewPlace

    @MainActor
    private final class Events {
        var shown: [Session.Shown] = []
        var writes: [Place] = []
        var holds = 0
        var owed: Set<UUID> = []
        var pressed: [Session.Clear] = []
        var registrations: [Set<UUID>] = []
        var places: [Place] = []
        var readings: [Session.Clear] = []
        var queue: Task<Void, Never>?

        func begin(_ place: Place, _ clear: Session.Clear) -> @MainActor (Task<Bool, Never>) -> Void {
            let ids = owed
            pressed.append(clear)
            places.append(place)
            return { [self] written in
                registrations.append(ids)
                queue = Task { [queue] in
                    await queue?.value
                    if await written.value { self.readings.append(clear) }
                }
            }
        }
    }

    @MainActor
    private final class Fixture {
        let clock = Clock()
        let events = Events()
        let shared = LampWritingReviewTexts()
        let session: Session
        var last: Session.Shown { events.shown.last! }
        var deliveries: [Session.Delivery] { events.shown.compactMap(\.delivery) }

        // The loop clears this again before its first look. Only the
        // clearing Shown can tell us whether a follow began owing a look.
        var checkOwed: Bool? { Mirror(reflecting: session).descendant("checkOwed") as? Bool }

        init(work: LampWritingReviewWork? = nil, operations: Session.Operations = .init()) {
            session = Session(
                work: work ?? LampWritingReviewWork(), texts: shared,
                hold: { [events] in
                    events.holds += 1
                    return { events.holds -= 1 }
                },
                clearing: events.begin, didWrite: { [events] in events.writes.append($0) },
                sleep: clock.sleep, operations: operations
            )
            session.onShown = { [events] in events.shown.append($0) }
        }

        func start(
            _ root: URL, _ text: String, id: String = "w", document: String? = nil,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            await session.follow(writingID: id, document: document, text: text, libraryRootURL: root, isShown: true)
            clock.expectWait(.seconds(1), sourceLocation: sourceLocation)
            await session.drawn()
        }

        /// Run one more poll per step. A missing poll returns to the
        /// assertion below even if the step it skipped would have paused.
        func poll(
            _ root: URL, _ text: String, betweenPolls steps: [@MainActor () async throws -> Void],
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            var remaining = steps[...]
            clock.onSleep = { [session] duration in
                guard duration == .seconds(1), let step = remaining.popFirst() else { throw CancellationError() }
                await session.drawn()
                do { try await step() } catch {
                    Issue.record(error, sourceLocation: sourceLocation)
                    throw error
                }
                // A notice woke this wait before its interval ran out.
                try Task.checkCancellation()
            }
            defer { clock.onSleep = nil }
            await session.follow(writingID: "w", text: text, libraryRootURL: root, isShown: true)
            await session.drawn()
            #expect(clock.registered == Array(repeating: .seconds(1), count: steps.count + 1), sourceLocation: sourceLocation)
        }

        func finish() async {
            await events.queue?.value
            await session.drawn()
        }

        func settle(sourceLocation: SourceLocation = #_sourceLocation) async {
            await session.settled()
            clock.expectWait(.milliseconds(300), sourceLocation: sourceLocation)
        }
    }

    @Test func theMarksAreReadAndCounted() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let new = "One deux three.\n\nFour cinq six."
        try store.save(LampWritingReview(writingID: "w").markingAssistantChange(
            from: "One two three.\n\nFour five six.", to: new
        ))
        let fixture = Fixture()
        await fixture.start(root, new)
        #expect(fixture.last.count == 2)
        #expect(fixture.last.ranges.map { (new as NSString).substring(with: $0) } == ["deux", "cinq"])
    }

    /// Review's case: the writer types into a marked passage and clears it
    /// before the save that would carry the marks. The clear still lands.
    @Test func aClearAfterTypingIntoAMarkStillClears() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let new = "One alpha beta gamma three."
        try store.save(LampWritingReview(writingID: "w").markingAssistantChange(from: "One two three.", to: new))
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, new)
        #expect(fixture.last.count == 1)

        let typed = "One alpha mine beta gamma three."
        session.textChanged(typed)
        session.clear(range: (typed as NSString).range(of: "gamma"))
        await fixture.finish()
        await fixture.settle()
        let review = try store.review(writingID: "w")
        #expect(review.highlightedRanges(in: typed).map { (typed as NSString).substring(with: $0) } == ["alpha", "beta"])
    }

    /// Codex's case: the ✓ is pressed on text the page holds but has not
    /// reported yet, twice, and typing goes on past both before the text is
    /// reported. Each clear lands, in the text it was made in.
    @Test func clearsAheadOfTheirTextLandAsTypingGoesOn() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let new = "One alpha three.\n\nFour beta six.\n\nSeven gamma nine."
        try store.save(LampWritingReview(writingID: "w").markingAssistantChange(
            from: "One two three.\n\nFour five six.\n\nSeven eight nine.", to: new
        ))
        let firstResult = Gate(), secondResult = Gate()
        defer { firstResult.release(); secondResult.release() }
        let results = Log<Bool>()
        var ops = Session.Operations()
        ops.result = { write in
            let result = await write.value
            await (results.append(true) == 1 ? firstResult : secondResult).pause()
            return result
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await fixture.start(root, new)
        #expect(fixture.last.count == 3)

        let first = "One alpha three.\n\nFour beta six. More."
        let written = session.clear(markedMarkdown: marking("beta", in: first), pageText: first)
        try await firstResult.waitForResult(of: written)
        let second = "One alpha three.\n\nFour beta six. More.\n\nSeven gamma nine. And"
        let next = session.clear(markedMarkdown: marking("alpha", in: second), pageText: second)
        let reported = "One alpha three.\n\nFour beta six. More.\n\nSeven gamma nine. And more."
        session.textChanged(reported)
        try await secondResult.waitForResult(of: next)
        #expect(results.values.count == 2)
        firstResult.release()
        _ = await written?.value
        secondResult.release()
        await fixture.finish()
        await fixture.settle()
        let review = try store.review(writingID: "w")
        let known = fixture.shared.known(for: Place(writingID: "w"))
        #expect(review.carryingToText(reported, from: known).highlightedRanges(in: reported)
            .map { (reported as NSString).substring(with: $0) } == ["gamma"])
        #expect(fixture.last.count == 1)
    }

    /// The page takes a block's marks off as its ✓ is pressed, so every
    /// clear from it is answered with the marks, drawn again and sent: one
    /// that changes nothing in the record, and one this cannot place,
    /// would otherwise leave whatever the page took off, off.
    @Test func aClearFromThePageIsAlwaysAnsweredWithTheMarks() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let id = "answered-\(UUID().uuidString)"
        let new = "One alpha three.\n\nFour five six."
        try store.save(LampWritingReview(writingID: id).markingAssistantChange(
            from: "One two three.\n\nFour five six.", to: new
        ))
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, new, id: id)
        #expect(fixture.last.count == 1 && fixture.deliveries.count > 0)
        let before = try store.review(writingID: id)

        // A block with no marks in it: the record is unchanged.
        let original = try #require(fixture.last.delivery?.markedMarkdown)
        let settled = fixture.deliveries.count
        session.clear(
            markedMarkdown: new.replacingOccurrences(
                of: "Four five six.", with: "\(LampWritingReview.markStart)Four five six.\(LampWritingReview.markEnd)"
            ),
            pageText: new
        )
        await fixture.finish()
        #expect(fixture.deliveries.count == settled + 1)
        #expect(fixture.last.delivery?.markedMarkdown == original)
        #expect(try store.review(writingID: id) == before)

        // Text neither here nor the page's: nothing can be placed.
        let placed = fixture.deliveries.count
        session.clear(markedMarkdown: "Elsewhere \(LampWritingReview.markStart)entirely\(LampWritingReview.markEnd).")
        await fixture.finish()
        #expect(fixture.deliveries.count == placed + 1)
        #expect(fixture.last.delivery?.markedMarkdown == original)
        #expect(try store.review(writingID: id) == before)
    }

    /// The owner's case (2026-11-26): a ✓ was accepted, unaccepted and
    /// accepted again a second later. The page takes the marks off as it is
    /// pressed; a draw worked out from the record before the clear landed
    /// (one already running, or one asked for while the write was in
    /// flight) sent them back. Nothing sent after the press may hold the
    /// cleared mark.
    @Test func nothingSentWhileAClearIsWrittenPutsItsMarkBack() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let old = Gate(), write = Gate()
        defer { old.release(); write.release() }
        let draws = Log<String>()
        var ops = Session.Operations()
        let draw = ops.draw
        ops.draw = { review, text, known, sends in
            let result = await draw(review, text, known, sends)
            if draws.append(text) == 2 { await old.pause() }
            return result
        }
        ops.result = {
            let result = await $0.value
            await write.pause()
            return result
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await fixture.start(root, body)
        #expect(fixture.last.count == 1 && fixture.last.delivery?.markedMarkdown?.contains("alpha") == true)
        let before = fixture.events.shown.count
        session.clear(markedMarkdown: "Elsewhere")
        let drawing = try await old.runUntilPausedOrFinished { await session.drawn() }
        #expect(draws.values.count == 2)
        let clear = session.clear(markedMarkdown: marking("alpha", in: body), pageText: body)
        try await write.waitForResult(of: clear)
        session.clear(markedMarkdown: "Elsewhere")
        old.release()
        await drawing.value
        await session.drawn()
        #expect(fixture.events.shown.count == before)
        write.release()
        await fixture.finish()
        #expect(fixture.events.shown.count == before + 1)
        #expect(fixture.last.count == 0)
        #expect(fixture.last.delivery != nil && fixture.last.delivery?.markedMarkdown == nil)
    }

    /// The owner's footnote (2026-11-26): a passage reaching into a
    /// footnote through its label, and a footnote opening with bold, are
    /// cleared whole by the footnote's ✓. The page asks from inside the
    /// `**`, after the label it draws apart; a selection would not reach.
    @Test func aFootnotesCheckClearsItsLabelAndOpeningEmphasis() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let id = "footnote-\(UUID().uuidString)"
        let new = "Body here.\n\n[^1]: **Note** on it."
        try store.save(LampWritingReview(writingID: id).markingAssistantChange(from: "Body here.", to: new))
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, new, id: id)
        #expect(fixture.last.count == 1)
        let line = (new as NSString).range(of: "[^1]: **Note** on it.")
        // What the page sends for the footnote's block: its text, from
        // inside the bold.
        let pressed = "Body here.\n\n[^1]: **\(LampWritingReview.markStart)Note** on it.\(LampWritingReview.markEnd)"
        session.clear(markedMarkdown: pressed, pageText: new, wholeBlock: true)
        await fixture.finish()
        let left = (try? store.review(writingID: id))?.highlightedRanges(in: new)
            .filter { NSIntersectionRange($0, line).length > 0 } ?? [line]
        #expect(left.isEmpty)
    }

    /// Codex's case: markers can change how the page writes what is round
    /// them, so the marked Markdown with its markers taken out is text the
    /// page never held. A page that sends no text of its own clears only
    /// where its marked Markdown matches the writing here, and nothing is
    /// remembered from it.
    @Test func aClearWithNoPageTextIsMadeOnlyInTheWritingHere() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let id = "no-page-text-\(UUID().uuidString)"
        let new = "One alpha three.\n\nFour beta six."
        try store.save(LampWritingReview(writingID: id).markingAssistantChange(
            from: "One two three.\n\nFour five six.", to: new
        ))
        let before = try store.review(writingID: id)
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, new, id: id)
        #expect(fixture.last.count == 2)

        let ahead = "One alpha three.\n\nFour beta six. More."
        session.clear(markedMarkdown: ahead.replacingOccurrences(
            of: "beta", with: "\(LampWritingReview.markStart)beta\(LampWritingReview.markEnd)"
        ))
        await fixture.finish()
        #expect(fixture.events.pressed.isEmpty)
        #expect(try store.review(writingID: id) == before)
        #expect(!session.texts.contains(ahead))
    }

    /// Codex's case: a selection inside an autolink. The page (iOS a70d4db,
    /// its script in the Mac's copy) takes the whole link between its
    /// markers and writes it as it always does, and sends its own text
    /// beside it; the clear lands, from the writing here or from that text.
    @Test func aSelectionInsideAnAutolinkClears() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let id = "autolink-\(UUID().uuidString)"
        let link = "<https://example.org>"
        let new = "See \(link) now."
        try store.save(LampWritingReview(writingID: id).markingAssistantChange(from: "See it now.", to: new))
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, new, id: id)
        #expect(fixture.last.count == 1)

        let marked = "See \(LampWritingReview.markStart)\(link)\(LampWritingReview.markEnd) now."
        session.clear(markedMarkdown: marked, pageText: new)
        await fixture.finish()
        #expect((try? store.review(writingID: id))?.isEmpty == true)

        // Ahead of the writing here: made in the page's own text.
        try store.save(LampWritingReview(writingID: id + "-ahead").markingAssistantChange(from: "See it now.", to: new))
        let ahead = new + " More."
        let second = Fixture()
        let other = second.session
        await second.start(root, new, id: id + "-ahead")
        #expect(second.last.count == 1)
        other.clear(
            markedMarkdown: "See \(LampWritingReview.markStart)\(link)\(LampWritingReview.markEnd) now. More.",
            pageText: ahead
        )
        await second.finish()
        #expect((try? store.review(writingID: id + "-ahead"))?.isEmpty == true)
    }

    /// Codex's case: typing into a marked passage, not yet saved, splits it.
    /// Both halves are still counted and drawn, not nothing.
    @Test func unsavedTypingIntoAMarkKeepsItCounted() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let new = "One alpha beta gamma three."
        try store.save(LampWritingReview(writingID: "w").markingAssistantChange(from: "One two three.", to: new))
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, new)
        #expect(fixture.last.count == 1)

        let typed = "One alpha mine beta gamma three."
        session.textChanged(typed)
        await fixture.settle()
        #expect(fixture.last.ranges.map { (typed as NSString).substring(with: $0) } == ["alpha", "beta gamma"])
        #expect(fixture.last.count > 0)
    }

    /// Codex's case: another window took the assistant's draft in, and its
    /// marks are made, but its save has not landed. A clear in a window that
    /// still holds the text before carries nothing from the draft it never
    /// held, so the draft's new words keep their mark.
    @Test func aClearLeavesTheMarksOfADraftItsWindowNeverHeld() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let id = "other-window-\(UUID().uuidString)"
        let held = "One alpha three.\n\nFour five six."
        let draft = "One alpha three.\n\nFour beta six."
        try store.save(
            LampWritingReview(writingID: id)
                .markingAssistantChange(from: "One two three.\n\nFour five six.", to: held)
                .markingAssistantChange(from: held, to: draft)
        )
        let fixture = Fixture()
        fixture.shared.remember(draft, for: Place(writingID: id))
        let session = fixture.session
        await fixture.start(root, held, id: id)
        #expect(fixture.last.count == 1)

        session.clear(range: (held as NSString).range(of: "alpha"))
        await fixture.finish()
        let review = try store.review(writingID: id)
        #expect(review.highlightedRanges(in: draft).map { (draft as NSString).substring(with: $0) } == ["beta"])
    }

    /// Codex's case: the window takes an assistant's draft in and the
    /// writer types into it before the text settles. The draft is held at
    /// once, so a clear still carries its mark from it.
    @Test func aDraftTakenInIsHeldBeforeTypingIntoIt() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let id = "draft-held-\(UUID().uuidString)"
        let before = "One two three."
        let draft = "One alpha beta gamma three."
        try store.save(LampWritingReview(writingID: id).markingAssistantChange(from: before, to: draft))
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, before, id: id)
        #expect(session.texts == [before])

        session.holds(draft)
        let typed = "One alpha mine beta gamma three."
        session.textChanged(typed)
        session.clear(range: (typed as NSString).range(of: "gamma"))
        await fixture.finish()
        await fixture.settle()
        let review = try store.review(writingID: id)
        #expect(review.highlightedRanges(in: typed).map { (typed as NSString).substring(with: $0) } == ["alpha", "beta"])
    }

    /// Codex's case: marks turned off and on again, with an edit between.
    /// The texts the editor held before are kept, to carry from.
    @Test func turningMarksOffAndOnKeepsTheTextsHeld() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = "off-and-on-\(UUID().uuidString)"
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, "One alpha three.", id: id)
        #expect(session.texts == ["One alpha three."])
        await session.follow(writingID: id, text: "One alpha three. More.", libraryRootURL: root, isShown: false)
        await fixture.start(root, "One alpha three. More.", id: id)
        #expect(session.texts == ["One alpha three.", "One alpha three. More."])
        await fixture.start(root, "Else.", id: "another-\(id)")
        #expect(session.texts == ["Else."])
    }

    /// Stop after the operation has its result, before the session takes
    /// it up. Neither the file lock nor an executor thread is held.
    private final class Gate: Sendable {
        private let arrived = AsyncStream<Void>.makeStream()
        private let resume = AsyncStream<Void>.makeStream()
        private let pauses = Log<Bool>()

        func pause() async {
            pauses.append(true)
            arrived.continuation.finish()
            for await _ in resume.stream {}
        }

        /// A skipped operation must also wake the test. Check before moving
        /// on so the next operation cannot accidentally stop at this gate.
        @MainActor
        func runUntilPausedOrFinished<Value: Sendable>(
            sourceLocation: SourceLocation = #_sourceLocation,
            _ operation: @escaping @MainActor () async -> Value
        ) async throws -> Task<Value, Never> {
            let task = Task {
                defer { arrived.continuation.finish() }
                return await operation()
            }
            for await _ in arrived.stream {}
            try #require(pauses.values.count == 1, sourceLocation: sourceLocation)
            return task
        }

        @MainActor
        func waitForResult(of write: Session.Write?, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            _ = try await runUntilPausedOrFinished(sourceLocation: sourceLocation) { await write?.value }
        }

        func release() { resume.continuation.finish() }
    }

    private final class Log<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [Value] = []
        var values: [Value] { lock.withLock { entries } }

        @discardableResult
        func append(_ value: Value) -> Int {
            lock.withLock {
                entries.append(value)
                return entries.count
            }
        }
    }

    private let body = "One alpha three.\n\nFour five six."
    private func markedStore(_ root: URL, document: String? = nil) throws -> LampWritingReviewStore {
        let store = LampWritingReviewStore(rootURL: root)
        try store.save(LampWritingReview(writingID: "w", document: document)
            .markingAssistantChange(from: "One two three.\n\nFour five six.", to: body))
        return store
    }

    private func marking(_ word: String, in text: String) -> String {
        text.replacingOccurrences(of: word, with: "\(LampWritingReview.markStart)\(word)\(LampWritingReview.markEnd)")
    }

    private func watchingReads(_ reads: Log<Place>, holdingFirstAt gate: Gate? = nil) -> Session.Operations {
        var ops = Session.Operations()
        let snapshot = ops.snapshot
        ops.snapshot = { store, place in
            let number = reads.append(place)
            let read = await snapshot(store, place)
            if number == 1 { await gate?.pause() }
            return read
        }
        return ops
    }

    @Test func noticesDuringALookAskForJustOneMore() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        defer { gate.release() }
        let reads = Log<Place>()
        let fixture = Fixture(operations: watchingReads(reads, holdingFirstAt: gate))
        let following = try await gate.runUntilPausedOrFinished {
            await fixture.start(root, body)
        }
        for _ in 0..<100 { fixture.session.checkNow() }
        #expect(reads.values.count == 1)
        gate.release()
        await following.value
        #expect(reads.values.count == 2)
        #expect(fixture.clock.registered == [.seconds(1)])
    }

    @Test func aNoticeEndsTheWaitForTheNextLook() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Fixture()
        await fixture.poll(root, body, betweenPolls: [{
            #expect(fixture.last.count == 0)
            _ = try markedStore(root)
            fixture.session.checkNow()
            #expect(Task.isCancelled)
        }])
        #expect(fixture.last.status == .read && fixture.last.count == 1)
    }

    @Test func aNoticeDuringAClearNeitherReadsNorDraws() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let gate = Gate()
        defer { gate.release() }
        let reads = Log<Place>()
        var ops = watchingReads(reads)
        ops.result = { write in
            let result = await write.value
            await gate.pause()
            return result
        }
        let fixture = Fixture(operations: ops)
        var before = 0
        await fixture.poll(root, body, betweenPolls: [{
            #expect(fixture.last.count == 1)
            before = fixture.events.shown.count
            try await gate.waitForResult(of: fixture.session.clearAll())
            fixture.session.checkNow()
            #expect(Task.isCancelled)
        }])
        #expect(reads.values.count == 1)
        #expect(fixture.events.shown.count == before)
        gate.release()
        await fixture.finish()
        #expect(fixture.events.shown.count == before + 1)
        #expect(fixture.last.status == .read && fixture.last.count == 0)
    }

    /// Same place, so only the cancellation keeps the old look from landing.
    @Test func aCancelledLookCannotPutBackMarksTurnedOff() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let gate = Gate()
        defer { gate.release() }
        let fixture = Fixture(operations: watchingReads(Log<Place>(), holdingFirstAt: gate))
        let session = fixture.session
        let following = try await gate.runUntilPausedOrFinished {
            await session.follow(writingID: "w", text: body, libraryRootURL: root, isShown: true)
        }
        following.cancel()
        await session.follow(writingID: "w", text: body, libraryRootURL: root, isShown: false)
        #expect(fixture.last.status == .off && fixture.last.count == 0)
        let cleared = fixture.events.shown.count
        gate.release()
        await following.value
        await session.drawn()
        #expect(fixture.events.shown.count == cleared)
    }

    @Test func aNoticeIsNotOwedAtTheNextPlace() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        defer { gate.release() }
        let reads = Log<Place>()
        let fixture = Fixture(operations: watchingReads(reads, holdingFirstAt: gate))
        let session = fixture.session
        let following = try await gate.runUntilPausedOrFinished {
            await session.follow(writingID: "a", text: body, libraryRootURL: root, isShown: true)
        }
        session.checkNow()
        #expect(fixture.checkOwed == true)
        following.cancel()
        let shown = session.onShown
        defer { session.onShown = shown }
        session.onShown = { value in
            if value.status == .unread { #expect(fixture.checkOwed == false) }
            shown?(value)
        }
        await fixture.start(root, body, id: "b")
        gate.release()
        await following.value
        #expect(reads.values == [Place(writingID: "a"), Place(writingID: "b")])
        #expect(fixture.clock.registered == [.seconds(1)])
    }

    /// After each notice, change the file without telling the session.
    /// The very next interval must take up that change.
    @Test func pollingContinuesAfterNotices() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let reading = Gate(), writing = Gate()
        defer { reading.release(); writing.release() }
        let reads = Log<Place>()
        var ops = Session.Operations()
        let snapshot = ops.snapshot
        ops.snapshot = { store, place in
            let read = await snapshot(store, place)
            if reads.append(place) == 2 { await reading.pause() }
            return read
        }
        ops.result = { write in
            let result = await write.value
            await writing.pause()
            return result
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await session.follow(writingID: "w", text: body, libraryRootURL: root, isShown: false)
        session.checkNow()
        let following = try await reading.runUntilPausedOrFinished {
            await fixture.poll(root, body, betweenPolls: [
                { _ = try markedStore(root) },
                {
                    // The second look was held and a third was owed.
                    #expect(reads.values.count == 3)
                    #expect(fixture.last.count == 1)
                    try store.remove(writingID: "w")
                },
                {
                    #expect(fixture.last.count == 0)
                    session.checkNow()
                },
                { _ = try markedStore(root) },
                {
                    #expect(fixture.last.count == 1)
                    try await writing.waitForResult(of: session.clearAll())
                    session.checkNow()
                },
                {
                    writing.release()
                    await fixture.finish()
                    #expect(fixture.last.count == 0)
                    _ = try markedStore(root)
                    // Give the new file a date distinct from the clear's.
                    let url = try store.url(writingID: "w")
                    try FileManager.default.setAttributes(
                        [.modificationDate: Date(timeIntervalSince1970: 42)], ofItemAtPath: url.path
                    )
                }
            ])
        }
        session.checkNow()
        reading.release()
        await following.value
        #expect(fixture.last.status == .read && fixture.last.count == 1)
    }

    @Test func aNoticeWithMarksOffDoesNothing() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let reads = Log<Place>()
        let fixture = Fixture(operations: watchingReads(reads))
        await fixture.session.follow(writingID: "w", text: body, libraryRootURL: root, isShown: false)
        fixture.session.checkNow()
        #expect(fixture.checkOwed == false)
        #expect(reads.values.isEmpty && fixture.clock.registered.isEmpty)
        #expect(fixture.events.shown.map(\.status) == [.off])
    }

    @Test func pollAndSettleRunIndependently() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let reads = Log<Place>()
        var ops = Session.Operations()
        let snapshot = ops.snapshot
        ops.snapshot = { store, place in
            reads.append(place)
            return await snapshot(store, place)
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        let clock = fixture.clock
        let following = Task {
            await session.follow(writingID: "w", text: body, libraryRootURL: root, isShown: true)
        }
        defer { clock.onSleep = nil }
        clock.onSleep = { duration in
            switch (clock.registered.count, duration) {
            case (1, .seconds(1)):
                await session.drawn()
                #expect(reads.values.count == 1)
                session.textChanged(body + " A")
                // The first settle schedules its replacement before returning.
                await session.settled()
                await session.settled()
                #expect(!session.texts.contains(body + " A"))
                #expect(fixture.last.text == body + " B")
                #expect(fixture.events.shown.count == 3)
                #expect(reads.values.count == 1)
            case (2, .milliseconds(300)):
                session.textChanged(body + " B")
                #expect(Task.isCancelled)
                try Task.checkCancellation()
            case (3, .milliseconds(300)):
                break
            case (4, .seconds(1)):
                following.cancel()
            default:
                Issue.record("Unexpected wait for \(duration)")
                throw CancellationError()
            }
        }
        await following.value
        #expect(reads.values.count == 2)
        #expect(clock.registered == [.seconds(1), .milliseconds(300), .milliseconds(300), .seconds(1)])
    }

    @Test func anAlreadyCancelledFollowDoesNotStopTheActivePoll() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Fixture()
        let session = fixture.session
        await fixture.poll(root, body, betweenPolls: [{
            // A superseded editor task first runs while the live one sleeps.
            let stale = Task { @MainActor in
                #expect(Task.isCancelled)
                await session.follow(writingID: "w", text: body, libraryRootURL: root, isShown: true)
            }
            stale.cancel()
            await stale.value
            _ = try markedStore(root)
        }])
        #expect(fixture.last.place == Place(writingID: "w"))
        #expect(fixture.last.status == .read && fixture.last.count == 1)
    }

    @Test func anAlreadyCancelledFollowCannotRedirectTheActivePollToAnotherDocument() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let prose = Place(writingID: "w")
        let reads = Log<Place>()
        var ops = Session.Operations()
        let snapshot = ops.snapshot
        ops.snapshot = { store, place in
            reads.append(place)
            return await snapshot(store, place)
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await fixture.poll(root, body, betweenPolls: [{
            let ranges = [(body as NSString).range(of: "alpha")]
            #expect(fixture.last.ranges == ranges)
            let stale = Task { @MainActor in
                #expect(Task.isCancelled)
                await session.follow(
                    writingID: "w", document: "notes.md", text: "Notes.", libraryRootURL: root, isShown: true
                )
            }
            stale.cancel()
            await stale.value
            #expect(session.key == prose)
            #expect(session.text == body)
            #expect(fixture.last.place == prose)
            #expect(fixture.last.ranges == ranges)
        }])
        #expect(reads.values == [prose, prose])
    }

    @Test func aPollSkipsAWriteInFlight() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        defer { gate.release() }
        let reads = Log<Place>()
        var ops = Session.Operations()
        let snapshot = ops.snapshot
        ops.snapshot = { store, place in
            reads.append(place)
            return await snapshot(store, place)
        }
        ops.result = { write in
            let result = await write.value
            await gate.pause()
            return result
        }
        let fixture = Fixture(operations: ops)
        await fixture.poll(root, body, betweenPolls: [
            {
                #expect(fixture.last.count == 0)
                _ = try markedStore(root)
            },
            {
                #expect(fixture.last.count == 1)
                try await gate.waitForResult(of: fixture.session.clearAll())
            }
        ])
        #expect(reads.values.count == 2)
        #expect(fixture.last.count == 1)
        gate.release()
        await fixture.finish()
        #expect(fixture.last.count == 0)
    }

    @Test func aReadAcrossACompletedWriteIsDropped() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let gate = Gate()
        defer { gate.release() }
        let reads = Log<Place>()
        var ops = Session.Operations()
        let snapshot = ops.snapshot
        ops.snapshot = { store, place in
            guard let read = await snapshot(store, place) else { return nil }
            if reads.append(place) == 2 {
                await gate.pause()
                return .init(review: read.review, modified: Date(timeIntervalSince1970: 12))
            }
            return read
        }
        let fixture = Fixture(operations: ops)
        let following = try await gate.runUntilPausedOrFinished {
            await fixture.poll(root, body, betweenPolls: [{
                #expect(fixture.last.restorable.count == 1)
            }])
        }
        #expect(reads.values.count == 2)
        fixture.session.clearAll()
        await fixture.finish()
        let cleared = fixture.events.shown.count
        gate.release()
        await following.value
        #expect(fixture.events.shown.count == cleared)
        #expect(fixture.last.count == 0 && fixture.last.restorable.isEmpty)
        #expect(fixture.last.ranges.isEmpty && fixture.last.restorations.isEmpty)
        #expect(fixture.last.status == .read && fixture.last.text == body)
    }

    @Test func twoOutstandingWritesHoldOnlyTheirOwnPlace() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        _ = try markedStore(root, document: "other.md")
        let first = Gate(), second = Gate()
        defer { first.release(); second.release() }
        let writes = Log<Bool>()
        var ops = Session.Operations()
        ops.result = {
            let result = await $0.value
            await (writes.append(true) == 1 ? first : second).pause()
            return result
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await fixture.start(root, body)
        let before = fixture.events.shown.count
        let one = session.clear(range: (body as NSString).range(of: "five"))
        try await first.waitForResult(of: one)
        try await second.waitForResult(of: session.clearAll())
        #expect(writes.values.count == 2)
        first.release()
        _ = await one?.value
        session.clear(markedMarkdown: "Elsewhere")
        await session.drawn()
        #expect(fixture.events.shown.count == before)
        second.release()
        await fixture.finish()
        #expect(fixture.last.count == 0 && fixture.events.shown.count == before + 1)

        let work = LampWritingReviewWork()
        let pending = work.reserve()
        defer { pending.giveUp() }
        let other = Fixture(work: work)
        await other.start(root, body, document: "other.md")
        other.session.clearAll()
        _ = try markedStore(root)
        await other.start(root, body)
        #expect(other.last.status == .read && other.last.place == Place(writingID: "w") && other.last.count == 1)
        pending.giveUp()
        await other.finish()
        #expect(other.last.place == Place(writingID: "w") && other.last.count == 1)
    }

    @Test func aFailedClearStillAnswersAndTypingLeavesThatAnswerAlone() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        var ops = Session.Operations()
        ops.update = { _, _, _ in nil }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await fixture.start(root, body)
        let before = fixture.deliveries.count
        session.clear(markedMarkdown: marking("alpha", in: body), pageText: body)
        await fixture.finish()
        #expect(fixture.events.holds == 0 && fixture.events.writes.isEmpty)
        #expect(fixture.deliveries.count == before + 1)
        let marked = try #require(fixture.last.delivery?.markedMarkdown)
        session.textChanged(body + " More.")
        await fixture.settle()
        #expect(fixture.last.delivery == nil)
        #expect(fixture.deliveries.last?.markedMarkdown == marked)
        session.clear(markedMarkdown: "Elsewhere", answersPage: false)
        await session.drawn()
        #expect(fixture.deliveries.count == before + 1)
        session.clear(markedMarkdown: "Elsewhere", pageText: body)
        await session.drawn()
        #expect(fixture.last.text == body + " More." && fixture.last.delivery != nil)
    }

    @Test func proseRunsIndependentlyAndDocumentWritesPrecedeRenameEvenAfterRelease() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try markedStore(root)
        _ = try markedStore(root, document: "notes.md")
        let order = Log<String>()
        var runs = 0
        let work = LampWritingReviewWork {
            runs += 1
            return {}
        }
        // A busy machine can hold this test up past the usual patience.
        work.reservationPatience = .seconds(86_400)
        let reservation = work.reserve()
        defer { reservation.giveUp() }
        var ops = Session.Operations()
        let update = ops.update
        ops.update = { store, place, edit in
            order.append(place.document ?? "prose")
            return update(store, place, edit)
        }
        var fixture: Fixture? = Fixture(work: work, operations: ops)
        let events = try #require(fixture?.events)
        await fixture?.start(root, body)
        let prose = fixture?.session.clearAll()
        // A run takes a second work-line hold synchronously. Release the
        // reservation before awaiting a wrongly queued prose write.
        if runs != 1 { reservation.giveUp() }
        #expect(runs == 1)
        #expect(await prose?.value == true)
        #expect(events.holds == 0)
        await fixture?.start(root, body, document: "notes.md")
        let document = fixture?.session.clearAll()
        #expect(events.holds == 1)
        work.run {
            order.append("rename")
            do {
                var moved = try store.review(writingID: "w", document: "notes.md")
                moved.document = "renamed.md"
                try store.save(moved)
                try store.remove(writingID: "w", document: "notes.md")
            } catch { Issue.record(error) }
        }
        let released = { [weak session = fixture?.session] in session == nil }
        fixture = nil
        #expect(released())
        let filled = reservation.fill { order.append("reserved") }
        #expect(filled)
        await work.drained()
        #expect(await document?.value == true)
        await events.queue?.value
        #expect(order.values == ["prose", "reserved", "notes.md", "rename"])
        #expect(try store.review(writingID: "w", document: "renamed.md").isEmpty)
        #expect(events.holds == 0 && events.writes.map(\.document) == [nil, "notes.md"])
    }

    @Test func onlyDrawingCarriesFromAnotherEditorsDraft() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let drawn = Log<[String]>(), cleared = Log<[String]>()
        var ops = Session.Operations()
        let draw = ops.draw, clear = ops.clear
        ops.draw = {
            drawn.append($2)
            return await draw($0, $1, $2, $3)
        }
        ops.clear = {
            cleared.append($3)
            return clear($0, $1, $2, $3)
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        fixture.shared.remember("other draft", for: Place(writingID: "w"))
        await fixture.start(root, body)
        session.clear(range: (body as NSString).range(of: "alpha"))
        await fixture.finish()
        #expect(drawn.values.first == ["other draft", body])
        #expect(cleared.values == [[body]])
        for i in 0..<28 { session.holds("draft \(i)") }
        await session.follow(writingID: "w", text: "hidden", libraryRootURL: root, isShown: false)
        await fixture.start(root, body)
        let expected = (6..<28).map { "draft \($0)" } + ["hidden", body]
        #expect(session.texts == expected)
    }

    @Test func aSelectionReachesOverHeadingSyntaxInUTF16() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let text = "📖\n\n# Title"
        let review = LampWritingReview(writingID: "w").markingAssistantChange(from: "📖\n\nTitle", to: text)
        try store.save(review)
        let fixture = Fixture()
        await fixture.start(root, text)
        let words = (text as NSString).range(of: "Title")
        #expect(words.location == 6 && !review.isEmpty)
        fixture.session.clear(range: words)
        await fixture.finish()
        #expect(fixture.events.pressed == [.passages(NSRange(location: 4, length: 7), text)])
        #expect(try store.review(writingID: "w").isEmpty)
    }

    @Test func clearRegistrationsCaptureThePressAndReadOnlySuccessesInOrder() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try markedStore(root)
        let first = Gate(), second = Gate()
        defer { first.release(); second.release() }
        let results = Log<Bool>()
        var ops = Session.Operations()
        ops.result = {
            let result = await $0.value
            switch results.append(true) {
            case 1: await first.pause()
            case 2: await second.pause()
            default: return nil
            }
            return result
        }
        let fixture = Fixture(operations: ops)
        let events = fixture.events
        await fixture.start(root, body)
        let a = UUID(), b = UUID()
        events.owed = [a]
        let page = body + " More."
        let request = Session.Clear.passages((page as NSString).range(of: "alpha"), page)
        let passages = fixture.session.clear(markedMarkdown: marking("alpha", in: page), pageText: page)
        try await first.waitForResult(of: passages)
        events.owed.insert(b)
        let all = fixture.session.clearAll()
        try await second.waitForResult(of: all)
        let failed = fixture.session.clear(range: (body as NSString).range(of: "five"))
        #expect(events.registrations == [[a], [a, b], [a, b]])
        #expect(events.places == Array(repeating: Place(writingID: "w"), count: 3))
        #expect(events.pressed == [request, .all, .passages((body as NSString).range(of: "five"), body)])
        #expect(await failed?.value == false)
        #expect(results.values.count == 3)
        second.release()
        #expect(await all?.value == true)
        #expect(events.readings.isEmpty)
        first.release()
        await fixture.finish()
        #expect(events.readings == [request, .all])
        #expect(events.writes.count == 2 && events.holds == 0)
    }

    @Test func planningUsesIDsAndExactCarriedPassagesAndDropsAStaleResult() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LampWritingReviewStore(rootURL: root)
        let text = "[The red fox ran to the tall tree](https://example.org)"
        let review = LampWritingReview(writingID: "w").markingAssistantChange(
            from: "[The grey fox ran to the old tree](https://example.org)", to: text
        )
        try store.save(review)
        let gate = Gate()
        defer { gate.release() }
        var ops = Session.Operations()
        let plan = ops.plan
        ops.plan = { range, text, review, known in
            let outcome = await plan(range, text, review, known)
            if text.contains("https://") { await gate.pause() }
            return outcome
        }
        let fixture = Fixture(operations: ops)
        let session = fixture.session
        await fixture.start(root, text)
        let marks = review.located(in: text)
        #expect(marks.count == 2)
        let id = try #require(marks.first { $0.ranges.contains((text as NSString).range(of: "red")) }?.id)
        let chosen = await session.pageRestore(ids: id.uuidString, pageText: text)
        #expect(chosen?.plan.marks == [id])
        #expect(chosen?.restored == "[The grey fox ran to the tall tree](https://example.org)")
        #expect(await session.pageRestore(ids: "bad,,ids", pageText: text) == nil)
        let pending = try await gate.runUntilPausedOrFinished {
            await session.restoring((text as NSString).range(of: "red"))
        }
        session.clearAll()
        await fixture.finish()
        gate.release()
        #expect(await pending.value == nil)

        let base = "A plain word stands _firmly_ here."
        let page = "A plain word stands *firmly* here."
        let original = "A plain word stands here."
        let spelling = LampWritingReview(writingID: "w").markingAssistantChange(from: original, to: base)
        try store.save(spelling)
        await fixture.start(root, base)
        let ids = spelling.marks.map { $0.id.uuidString }.joined(separator: ",")
        let carried = await session.pageRestore(ids: ids, pageText: page)
        #expect(carried?.base == page && carried?.restored == original)
        let different = await session.pageRestore(ids: ids, pageText: "Unrelated.")
        #expect(different?.base == base && different?.restored == original)

        let new = "One alpha beta three.\n\nFour cinq six."
        try store.save(LampWritingReview(writingID: "w")
            .markingAssistantChange(from: "One two three.\n\nFour five six.", to: new))
        await fixture.start(root, new)
        let edited = "One alpha mine beta three.\n\nFour cinq six."
        #expect(await session.restoring(NSRange(location: 0, length: edited.utf16.count), in: edited) == .notExact)
    }

    /// Recording returns no task. Collect every reply until the operation
    /// lets go of its callback, including the case where it never called it.
    private func restoreReplies(_ record: (@escaping @MainActor (Bool) -> Void) -> Void) async -> [Bool] {
        final class Replies {
            let continuation: AsyncStream<Bool>.Continuation
            init(_ continuation: AsyncStream<Bool>.Continuation) { self.continuation = continuation }
            deinit { continuation.finish() }
        }
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        record { [replies = Replies(continuation)] in replies.continuation.yield($0) }
        var results: [Bool] = []
        for await result in stream { results.append(result) }
        return results
    }

    @Test func aRestoreAfterSwitchingRecordsOnlyThePromisedMarksInTheOriginalDocument() async throws {
        for unreviewable in [false, true] {
            let root = try library()
            defer { try? FileManager.default.removeItem(at: root) }
            let store = try markedStore(root, document: "b.md")
            let a = Place(writingID: "w", document: "a.md")
            let text = "The bird sat.\n\nThe sky is blue."
            let review = LampWritingReview(writingID: "w", document: a.document)
                .markingAssistantChange(from: "The cat sat.\n\nThe sky is grey.", to: "The dog sat.\n\nThe sky is grey.")
                .markingAssistantChange(from: "The dog sat.\n\nThe sky is grey.", to: text)
            try store.save(review)
            let fixture = Fixture()
            let session = fixture.session
            await fixture.start(root, text, document: a.document)
            let ids = fixture.last.restorable.map { $0.markID.uuidString }.joined(separator: ",")
            let proposed = await session.pageRestore(ids: ids, pageText: nil)
            let restore = try #require(proposed)
            #expect(restore.plan.marks.count == 2)
            let dog = try #require(restore.plan.edits.first { $0.unread && $0.replacement.contains("dog") })
            let before = try store.snapshot(writingID: "w", document: "b.md")
            if unreviewable {
                await session.follow(writingID: "w", text: "Loose", libraryRootURL: root, isShown: false, hasMarks: false)
                #expect(session.texts.isEmpty && fixture.last.status == .off)
            } else {
                await fixture.start(root, body, document: "b.md")
                #expect(fixture.last.count == 1)
            }
            let shown = fixture.events.shown.count
            let held = restore.restored + " More."
            let completions = await restoreReplies { reply in
                session.recordRestore(restore, held: held, for: a, only: [dog.markID], remarkingUnread: false, then: reply)
            }
            await session.drawn()
            #expect(completions == [true])
            #expect(fixture.events.writes == [a] && fixture.events.holds == 0)
            #expect(fixture.events.shown.count == shown)
            #expect(session.text == (unreviewable ? "Loose" : body))
            #expect(try store.snapshot(writingID: "w", document: "b.md") == before)
            let recorded = try store.review(writingID: "w", document: a.document)
            #expect(recorded.restorations.map(\.markID) == [dog.markID])
            #expect(Set(recorded.marks.map(\.id)) == Set(restore.plan.marks).subtracting([dog.markID]))
            #expect(fixture.shared.known(for: a).suffix(2) == [text, held])
        }
    }

    @Test func anImmediateRestoreChangesTextButDelayedRecordingKeepsLaterTyping() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try markedStore(root)
        let fixture = Fixture()
        let session = fixture.session
        await fixture.start(root, body)
        let id = try #require(fixture.last.restorable.first?.markID)
        let planned = await session.pageRestore(ids: id.uuidString, pageText: nil)
        let restore = try #require(planned)
        let write = session.restored(restore.plan, in: body, to: restore.restored)
        #expect(session.text == restore.restored)
        #expect(await write?.value == true)
        await session.drawn()
        #expect(fixture.last.text == restore.restored)
        #expect(try store.review(writingID: "w").restorations.map(\.markID) == [id])

        _ = try markedStore(root)
        await fixture.start(root, body)
        let next = try #require(fixture.last.restorable.first?.markID)
        let delayed = await session.pageRestore(ids: next.uuidString, pageText: nil)
        let accepted = try #require(delayed)
        let later = accepted.restored + " More."
        session.textChanged(later)
        await fixture.settle()
        let recorded = await restoreReplies { reply in
            session.recordRestore(accepted, held: accepted.restored, for: Place(writingID: "w"), then: reply)
        }
        await session.drawn()
        #expect(recorded == [true] && session.text == later && fixture.last.text == later)
        #expect(fixture.last.restorations.map(\.markID) == [next])
    }

    @Test func aFailedReadKeepsTheDrawingAndRecoveryRedrawsEvenTheSameRecord() async throws {
        let root = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = Fixture()
        let store = try markedStore(root)
        let url = try store.url(writingID: "w")
        let data = try Data(contentsOf: url)
        try store.remove(writingID: "w")
        func replace(_ data: Data) throws {
            try data.write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 42)], ofItemAtPath: url.path)
        }
        let broken = Data("broken".utf8)
        await fixture.poll(root, body, betweenPolls: [
            { try replace(broken) }, { try replace(data) },
            { try replace(broken) }, { try replace(data) }
        ])
        let shown = fixture.events.shown
        try #require(shown.map(\.status) == [.unread, .read, .unread, .read, .unread, .read])
        #expect(shown[1].count == 0 && shown[1].delivery != nil)
        #expect(shown[2].delivery == nil)
        let drawn = shown[3], unread = shown[4], recovered = shown[5]
        #expect(drawn.count == 1 && drawn.delivery?.markedMarkdown != nil)
        #expect(unread.delivery == nil && unread.count == drawn.count)
        #expect(unread.ranges == drawn.ranges && unread.restorable == drawn.restorable)
        #expect(recovered.delivery?.markedMarkdown == drawn.delivery?.markedMarkdown)
    }
}
