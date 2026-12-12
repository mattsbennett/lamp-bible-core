import Foundation

/// Where the marks are changed by a save's carry and by an assistant's draft
/// taken in: one at a time, in the order they were asked for, off the main
/// actor. In order, a carry asked for before a turn's draft was taken in is
/// done before the draft's marks are made, so it can never take the turn's
/// new marks back to the text before it; off the main actor, the whole
/// manuscript compared, and the wait on the marks file's lock, are not the
/// writer's to feel. Each run holds the app open as its caller asks.
@MainActor
public final class LampWritingReviewWork {
    private let hold: @MainActor () -> @MainActor () -> Void
    private var last: Task<Void, Never>?

    /// Take the hold as a run joins the line. What it returns ends the
    /// hold once the work is done.
    public init(hold: @escaping @MainActor () -> @MainActor () -> Void = { {} }) {
        self.hold = hold
    }

    /// Reserve a document write before a case rename can move its record.
    /// Prose has its own save reservations and may itself be filling one.
    public func writing<Value: Sendable>(
        document: String?, _ work: @escaping @Sendable () -> Value
    ) -> Task<Value, Never> {
        guard document != nil else { return Task.detached(priority: .userInitiated, operation: work) }
        let previous = last
        let write = Task.detached(priority: .userInitiated) {
            await previous?.value
            return work()
        }
        last = Task.detached { _ = await write.value }
        return write
    }

    public func run(_ work: @escaping @Sendable () async -> Void) {
        let previous = last
        let end = hold()
        last = Task.detached(priority: .utility) {
            await previous?.value
            await work()
            await end()
        }
    }

    /// A place in line taken now, for work only known later: a save takes
    /// its place before it waits on the database, so a turn's draft taken in
    /// meanwhile is marked after its carry, never before. Filled with the
    /// work once known, or given up, and either way the line moves on.
    public struct Reservation: Sendable {
        fileprivate let continuation: AsyncStream<@Sendable () async -> Void>.Continuation

        /// False, the work dropped, where the line has already moved on
        /// without it.
        @discardableResult
        public func fill(_ work: @escaping @Sendable () async -> Void) -> Bool {
            if case .terminated = continuation.yield(work) { return false }
            continuation.finish()
            return true
        }

        public func giveUp() {
            continuation.finish()
        }
    }

    /// How long a place in line waits to be filled before the line moves
    /// on without it: far past any save, and short of a queue stopped for
    /// good by a place nobody fills. Work filled in after that is dropped,
    /// not run late: behind what was queued after it, it would be the stale
    /// writer the line exists to prevent. (The stream is finished as the
    /// place gives up, and a finished stream discards what it is given.)
    public var reservationPatience: Duration = .seconds(120)

    public func reserve() -> Reservation {
        let (stream, continuation) = AsyncStream<@Sendable () async -> Void>.makeStream()
        let patience = reservationPatience
        run {
            let work = await withTaskGroup(of: (@Sendable () async -> Void)?.self) { group in
                group.addTask {
                    for await work in stream { return work }
                    return nil
                }
                group.addTask {
                    try? await Task.sleep(for: patience)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                continuation.finish()
                return first
            }
            await work?()
        }
        return Reservation(continuation: continuation)
    }

    /// Returns once everything asked for so far is done.
    public func drained() async {
        await last?.value
    }

    /// Saves of one library. Libraries can share the line without a save
    /// in one overtaking a save in another.
    @MainActor
    public final class Saves {
        private let work: LampWritingReviewWork
        fileprivate let texts: LampWritingReviewTexts

        /// How many saves of each writing have asked for a carry, counted as
        /// each takes its place in line: dates cannot order them, since a save
        /// is stamped to the fraction of a second and stored to the second.
        private var reviewSaveGeneration: [String: Int] = [:]
        /// The latest of those saves that went through. A carry runs only while
        /// no later save did: one that failed or was refused carries nothing,
        /// and supersedes nothing.
        fileprivate var reviewSavedGeneration: [String: Int] = [:]

        public init(work: LampWritingReviewWork, texts: LampWritingReviewTexts) {
            self.work = work
            self.texts = texts
        }

        /// A save's carry, its place taken and its generation counted before the
        /// save waits on the database.
        public func reserveCarry(for writingID: String) -> Carry {
            let generation = (reviewSaveGeneration[writingID] ?? 0) + 1
            reviewSaveGeneration[writingID] = generation
            return Carry(reservation: work.reserve(), writingID: writingID, generation: generation, saves: self)
        }
    }

    /// A save's place in line, with the generation it carries for.
    public struct Carry: Sendable {
        public let reservation: Reservation
        fileprivate let writingID: String
        fileprivate let generation: Int
        fileprivate let saves: Saves

        /// Carries the writing's review marks across an edit, so the rest of a
        /// marked passage the writer typed into stays marked and their own words
        /// do not. Off the main actor — both bodies are rendered and the whole
        /// manuscript compared — and in the order the saves were made. Most
        /// saves touch no mark, and then nothing is written.
        ///
        /// Every save comes through here, an assistant's draft taken in among
        /// them; its marks were made as it was taken in, and the carry leaves a
        /// mark already standing where it was made.
        ///
        /// Render the bodies only once the marks file exists. Ask the
        /// caller whether the saved text still stands, and tell it when
        /// the carry changed the marks.
        @MainActor
        public func saved(
            in store: LampWritingReviewStore,
            from previous: @escaping @Sendable () -> String,
            to current: @escaping @Sendable () -> String,
            known: [String],
            stillStored: @escaping @Sendable (String) async -> Bool,
            onWrite: (@MainActor () -> Void)? = nil
        ) {
            // The versions the saver held, a clear's among them: each mark is
            // carried from the text it is anchored in. A mark anchored in a text
            // the saver never held (another window's draft not yet saved, the
            // phone's body) is left for that text's own save, unless its words
            // stand once in one of these.
            saves.reviewSavedGeneration[writingID] = max(saves.reviewSavedGeneration[writingID] ?? 0, generation)
            reservation.fill { [weak saves, texts = saves.texts, writingID, generation] in
                // Overtaken: a newer save of this writing went through, and its
                // carry takes each mark from its own text.
                let overtaken = (await saves?.reviewSavedGeneration[writingID] ?? 0) > generation
                guard !overtaken,
                      let url = try? store.url(writingID: writingID),
                      FileManager.default.fileExists(atPath: url.path)
                else { return }
                let current = current()
                // A body sync brought since is newer than this save's, and its
                // marks are not this save's to carry to the older text.
                guard await stillStored(current) else { return }
                // Carried even when this save's body did not move (its details
                // did): it may have overtaken a carry still in line for a text
                // save, whose marks then come from the texts known. A carry that
                // moves nothing writes nothing.
                let previous = previous()
                // Compare with the very record the update read under lock.
                var before: LampWritingReview?
                let after = try? store.update(writingID: writingID) {
                    if onWrite != nil { before = $0 }
                    return $0.carryingToText(current, from: known + [previous])
                }
                let wrote = onWrite != nil && after != nil && after != before
                await MainActor.run {
                    texts.remember(current, for: LampWritingReviewPlace(writingID: writingID))
                    if wrote { onWrite?() }
                }
            }
        }
    }
}
