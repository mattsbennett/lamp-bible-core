import Foundation

/// The review marks of the writing an editor has open (`LampWritingReview`):
/// what is drawn, how many passages are still to read, and the writer's
/// clears. One per editor, held apart from the editor's view so that none of
/// this is worked out in its body, which is on the typing path.
///
/// The marks file is read again when its date moves — an assistant's turn
/// marked something, or another device's clears arrived by sync — checked
/// about once a second while the writing is open. What to draw is worked out
/// off the main actor, once the text has settled.
@MainActor
public final class LampWritingReviewSession {
    public enum ReadStatus: Sendable {
        case off, unread, read
    }

    /// A delivery with no Markdown clears the page. No delivery leaves it alone.
    public struct Delivery: Sendable {
        public let markedMarkdown: String?
        public let changes: [LampWritingReview.Change?]
    }

    public struct Shown: Sendable {
        /// Nil when the page asks before the editor begins following.
        public let place: LampWritingReviewPlace?
        public let text: String
        public let ranges: [NSRange]
        public let count: Int
        public let restorable: [LampWritingReview.Restorable]
        public let restorations: [LampWritingReview.Restoration]
        public let status: ReadStatus
        public let delivery: Delivery?
    }

    public enum Clear: Equatable, Sendable {
        case passages(NSRange, String)
        case all
    }

    /// Whether a write landed, said by `change` after it returns its task.
    public typealias Write = Task<Bool, Never>

    /// Capture the restores owed at the press. Register the result in that
    /// same turn, before the next clear can be issued.
    public typealias ClearHook = @MainActor (LampWritingReviewPlace, Clear) -> @MainActor (Write) -> Void
    public typealias Hold = @MainActor () -> @MainActor () -> Void
    public typealias Sleep = @MainActor (Duration) async throws -> Void

    private let work: LampWritingReviewWork
    private let sharedTexts: LampWritingReviewTexts
    private let hold: Hold
    private let clearing: ClearHook
    private let didWrite: @MainActor (LampWritingReviewPlace) -> Void
    private let sleep: Sleep
    private let operations: Operations
    public var onShown: (@MainActor (Shown) -> Void)?

    public convenience init(
        work: LampWritingReviewWork, texts: LampWritingReviewTexts,
        hold: @escaping Hold, clearing: @escaping ClearHook,
        didWrite: @escaping @MainActor (LampWritingReviewPlace) -> Void = { _ in },
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.init(work: work, texts: texts, hold: hold, clearing: clearing,
                  didWrite: didWrite, sleep: sleep, operations: Operations())
    }

    typealias Edit = @Sendable (LampWritingReview) -> LampWritingReview
    struct Operations: Sendable {
        typealias Snapshot = LampWritingReviewStore.Snapshot
        var snapshot: @Sendable (LampWritingReviewStore, LampWritingReviewPlace) async -> Snapshot? = { store, place in
            try? store.snapshot(writingID: place.writingID, document: place.document)
        }
        var update: @Sendable (LampWritingReviewStore, LampWritingReviewPlace, Edit) -> Snapshot? = { store, place, edit in
            try? store.updating(writingID: place.writingID, document: place.document, edit)
        }
        var result: @MainActor @Sendable (Task<Snapshot?, Never>) async -> Snapshot? = { await $0.value }
        var clear: @Sendable (LampWritingReview, NSRange, String, [String]) -> LampWritingReview = {
            $0.clearing($1, in: $2, carryingFrom: $3)
        }
        var plan: @Sendable (NSRange, String, LampWritingReview, [String]) async -> LampWritingReview.RestoreOutcome = {
            LampWritingReviewSession.restoring($0, in: $1, review: $2, texts: $3)
        }
        var draw: @Sendable (LampWritingReview, String, [String], Bool) async -> LampWritingReview.Drawing = {
            review, text, known, sendsMarks in
            let live = review.carryingToText(text, from: known)
            // Everything drawn, from one finding of the marks, each
            // piece anchored in this text first so it is placed at a
            // look: asked one by one, each found every mark again, and
            // on a writing gone over many times a clear took seconds to
            // show.
            return live.drawing(in: text, forPlacing: sendsMarks)
        }
    }

    init(
        work: LampWritingReviewWork, texts: LampWritingReviewTexts,
        hold: @escaping Hold, clearing: @escaping ClearHook,
        didWrite: @escaping @MainActor (LampWritingReviewPlace) -> Void,
        sleep: @escaping Sleep, operations: Operations
    ) {
        self.work = work
        sharedTexts = texts
        self.hold = hold
        self.clearing = clearing
        self.didWrite = didWrite
        self.sleep = sleep
        self.operations = operations
    }

    /// What the session is following, for the holders that are keyed by it.
    public private(set) var key: LampWritingReviewPlace?
    private var lastShown: Shown?
    private var hasPageMarks = false
    private(set) var drawing: Task<Void, Never>?

    /// Wait for the current draw, including a result superseded before it landed.
    public func drawn() async { await drawing?.value }

    /// Wait for the scheduled settle and any draw it starts.
    public func settled() async {
        await settleTask?.value
        await drawn()
    }

    private var store: LampWritingReviewStore?
    /// Where the records are, kept whether or not this session is reading
    /// them: a restore made in one document is still owed its record when
    /// the writer opens something that has none.
    private var libraryRoot: URL?
    private var review: LampWritingReview?
    public private(set) var text = ""
    private var fileDate: Date?
    /// Whether the marks file has been read since the writing was followed:
    /// the first read is drawn even when it finds nothing, so the agent is
    /// told that nothing is marked.
    private var hasRead = false
    private var nap: Task<Bool, Never>?
    private var checkOwed = false
    private var settleTask: Task<Void, Never>?
    private var drawGeneration = 0
    /// Changes to each document's marks file being written. Its marks are
    /// not drawn meanwhile: drawn from the record as it was before the
    /// change, they put back on the page what a ✓ had just taken off, and
    /// the change's own draw took it off again a second later (owner,
    /// 2026-11-26). A draw asked for meanwhile waits for the last write.
    private var writesInFlight: [LampWritingReviewPlace: Int] = [:]
    /// A draw was asked for while a write was in flight.
    private var drawWaiting = false
    /// Writes to the marks files begun, ever: a read that began before one
    /// may have read the record from before it.
    private var writesBegun = 0
    /// The page refused the last marks sent (its text was a moment ahead of
    /// this one's), so the next draw sends them again.
    private var needsResend = false
    /// The text a refused set of marks was last sent again for. Refused
    /// again for the same text, they wait for the text to change rather
    /// than going round every few hundred milliseconds.
    private var resentFor: String?
    /// The texts this editor has held, newest last: what its clears and its
    /// saves' carries take marks from.
    public private(set) var texts: [String] = []

    public static let checkInterval: Duration = .seconds(1)
    public static let settleDelay: Duration = .milliseconds(300)

    /// Keeps the writing's marks current until the task is cancelled: the
    /// editor's `.task(id:)`, keyed on the writing and on whether marks are
    /// shown at all. Shown off, everything is cleared and nothing is read.
    /// `hasMarks` false is a file that is none of the writing's
    /// documents — one opened by hand from a subdirectory — which is not
    /// the same as marks being turned off. Marks off still holds the
    /// texts, so an edit made while they were hidden is carried back to
    /// them when they return; a file that is nothing of the writing's
    /// must leave no trace at all, or its words are offered as a source
    /// when the writing's own marks are carried.
    ///
    /// - Parameter document: The document beside the writing whose marks these are, or nil for
    ///   the writing's own prose. The session follows whichever document the
    ///   editor has open.
    public func follow(
        writingID: String, document: String? = nil, text: String,
        libraryRootURL: URL, isShown: Bool, hasMarks: Bool = true
    ) async {
        // A superseded editor task can start late and redirect the active poll.
        guard !Task.isCancelled else { return }
        // Nothing drawn for what was followed before may land now.
        settleTask?.cancel()
        drawing = nil
        drawGeneration += 1
        // The texts held are kept while the same thing is followed (marks
        // turned off and on again): an edit made meanwhile is carried from
        // them back to the marks. A different document is a different set
        // of marks made of different words, so nothing carries across.
        let place = LampWritingReviewPlace(writingID: writingID, document: document)
        if key != place { texts = [] }
        key = place
        // Before the guard: a restore owed in a document must be
        // recordable while the writer has something open that has none,
        // and that must not depend on a previous follow having set it.
        libraryRoot = libraryRootURL
        self.text = text
        if hasMarks { remember(text) }
        review = nil
        fileDate = nil
        hasRead = false
        checkOwed = false
        needsResend = false
        resentFor = nil
        store = hasMarks && isShown ? LampWritingReviewStore(rootURL: libraryRootURL) : nil
        publish(in: text, delivery: Delivery(markedMarkdown: nil, changes: []))
        guard hasMarks && isShown else { return }
        while !Task.isCancelled {
            checkOwed = false
            await reloadIfMoved()
            guard await pause() else { return }
        }
    }

    /// A notice that the marks may have changed ends the wait for the
    /// next look. If a look is under way, any number of notices ask for
    /// one more when it finishes. The notice reads nothing itself, so
    /// two reads cannot land out of order. With marks off it does nothing.
    public func checkNow() {
        guard store != nil else { return }
        checkOwed = true
        nap?.cancel()
    }

    /// A notice cancels just the wait. Cancelling the follow ends both.
    private func pause() async -> Bool {
        guard !Task.isCancelled else { return false }
        if checkOwed { return true }
        let nap = Task { [sleep] () -> Bool in
            do {
                try await sleep(Self.checkInterval)
                return true
            } catch { return false }
        }
        self.nap = nap
        let slept = await withTaskCancellationHandler {
            await nap.value
        } onCancel: {
            nap.cancel()
        }
        if self.nap == nap { self.nap = nil }
        guard !Task.isCancelled else { return false }
        return slept || checkOwed
    }

    /// The writing's text moved: what to draw is worked out again once it
    /// settles. The visual page is not sent the marks again for it, unless
    /// it refused the last ones.
    public func textChanged(_ text: String) {
        guard text != self.text else { return }
        self.text = text
        guard review != nil else { return }
        scheduleDraw()
    }

    /// The page could not place the marks it was sent: its text was not
    /// this one. They go again once the text settles.
    public func marksRejected() {
        marksNeedResend()
    }

    /// An undo or a redo in the page changed what its marks describe, and
    /// may have taken them all off: they are drawn again, every time. Not
    /// a refusal, so neither warned of nor held back by `resentFor`, which
    /// keeps a page that refuses one text from being sent it for ever. The
    /// same text can come back by one undo and go again by its redo, and
    /// each wants its marks.
    public func marksStale() {
        needsResend = true
        scheduleDraw()
    }

    /// Something else wants the marks sent again — a restore the page
    /// refused, whose marks it may no longer agree with. Not a sign
    /// that the marks cannot be drawn: they may be on the screen as
    /// this is called, and refusing an edit says nothing about them.
    public func marksNeedResend() {
        needsResend = true
        guard resentFor != text else { return }
        resentFor = text
        scheduleDraw()
    }

    // MARK: - Clearing

    /// Clears what of the marks `range` of the writing covers. A caret with
    /// nothing selected clears the mark it stands in.
    ///
    /// The marks are carried to the text as it is now first: typed into
    /// since they were read, a marked passage would otherwise not be found
    /// and the clear would do nothing.
    @discardableResult
    public func clear(range: NSRange) -> Write? {
        clear(range: range, in: text)
    }

    /// Made in `text` with the marks carried there, changing only the marks
    /// it touches: `text` can be a moment behind the latest marks (the
    /// page's, pressed before a turn's draft reached it), and carried whole
    /// into it, a mark with no words there would be retired by a clear of
    /// some other passage.
    private func clear(
        range: NSRange, in text: String, answersPage: Bool = false, wholeBlock: Bool = false
    ) -> Write? {
        guard let key else { return nil }
        remember(text)
        let known = texts
        // Reaching back over a line's own block syntax where the range
        // begins just after it. Not outward over emphasis delimiters:
        // see the note on the other call site. a change to that syntax alone is drawn
        // as a point after it while the mark sits on it, so a clear
        // from that point touches nothing and the writer watches the
        // mark stay (core's `takingInSyntax`).
        //
        // A block's own ✓ asks for the block's words, which the page draws
        // apart from its line's syntax: it reaches to the line's ends over
        // that syntax, a footnote's `[^1]:` and the emphasis the words open
        // and close with among it, or a passage running through the label
        // kept a sliver no ✓ could clear (owner, 2026-11-26). A selection
        // never reaches: see `restoring(_:in:)` on why.
        let asked = wholeBlock
            ? LampWritingReviewMarkdown.wholeBlock(range, of: text)
            : LampWritingReviewMarkdown.takingInSyntax(range, of: text)
        let register = clearing(key, .passages(asked, text))
        let clear = operations.clear
        let written = change(drawsAnyway: answersPage, { clear($0, asked, text, known) })
        register(written)
        return written
    }

    /// Clears the range the visual page marked in the Markdown it sent.
    ///
    /// Where that is the writing as held here, give or take spelling, the
    /// clear is made in it. Otherwise the page was ahead or behind (typed
    /// into within the settle before its text is reported, or pressed
    /// before a turn's draft reached it), and the clear is made in the
    /// page's own text, `pageText`, which it sends unmarked beside the
    /// marked: that text is then known, so the next draw and save carry the
    /// clear on from it. Never held back for a text typing may already have
    /// passed.
    ///
    /// Never made in the marked Markdown with its markers taken out: a
    /// marker can change how the page writes what is round it (inside an
    /// autolink, `<url>` becomes `[url](url)`), so that is text the page
    /// never held. A page that sends no text of its own clears only where
    /// it matches the writing here.
    ///
    /// The page takes the block's marks off as it is pressed, before this
    /// answers, so by default the marks are sent again in the current text. Where
    /// the record comes back unchanged, the write fails, or the range
    /// cannot be placed, nothing else would put back what the page took off.
    ///
    /// `wholeBlock` is a block's own ✓, as against a selection.
    @discardableResult
    public func clear(
        markedMarkdown marked: String, pageText: String? = nil,
        wholeBlock: Bool = false, answersPage: Bool = true
    ) -> Write? {
        if let range = LampWritingReview.markedRange(in: marked, of: text) {
            return clear(range: range, in: text, answersPage: answersPage, wholeBlock: wholeBlock)
        } else if let pageText, let range = LampWritingReview.markedRange(in: marked, of: pageText) {
            return clear(range: range, in: pageText, answersPage: answersPage, wholeBlock: wholeBlock)
        } else if answersPage {
            draw(sendsMarks: true)
        }
        return nil
    }

    @discardableResult
    public func clearAll() -> Write? {
        guard let key else { return nil }
        let register = clearing(key, .all)
        let written = change({ $0.clearingAll() })
        register(written)
        return written
    }

    // MARK: - Putting a wording back

    /// The restore `range` of the writing asks for, or nil where it cannot
    /// be made exactly: every marked passage it touches whole, and nothing
    /// unless all of them can be put back.
    ///
    /// Worked out here rather than taken from `restorable` so that the
    /// refusal is the record's own: a selection holding one passage the
    /// writer has typed into is refused, and that is not a thing the drawn
    /// list can say, holding only what can be put back.
    ///
    /// Worked out off the main actor: it carries the marks into `text`,
    /// which compares whole drafts, and on a long writing that was the
    /// better part of a second each time the writer asked. Nil where the
    /// record changed meanwhile — a clear landed, say — so that the answer
    /// is about marks that are no longer these.
    public func restoring(_ range: NSRange, in text: String? = nil) async -> LampWritingReview.RestoreOutcome? {
        let text = text ?? self.text
        guard let review else { return .nothingTouched }
        let texts = texts
        let plan = operations.plan
        let outcome = await Task.detached(priority: .userInitiated) {
            await plan(range, text, review, texts)
        }.value
        return self.review == review ? outcome : nil
    }

    private nonisolated static func restoring(
        _ range: NSRange, in text: String, review: LampWritingReview, texts: [String]
    ) -> LampWritingReview.RestoreOutcome {
        // The same reach back over a line's block syntax as a clear's.
        //
        // Not outward over emphasis delimiters. What the assistant
        // changed to make `red dog` bold is the two runs of `**`, so a
        // selection of the words does not cover them and the marks on
        // them stay — a sliver a second clear or a caret clear
        // removes. That is the small cost.
        //
        // Reaching for them cost more. Six rounds of the iOS session's
        // codex found six ways a hand-written pairing takes in a
        // delimiter belonging to a word the writer never selected,
        // which partly clears that word's mark and leaves its change
        // unrestorable: a run that merely matches, a literal run in a
        // code span, an escaped run, a caret, a list bullet, and a
        // nested emphasis. Each fix was one case narrower than the
        // problem.
        //
        // The rule behind all of them is CommonMark's delimiter-run
        // algorithm — flanking runs and the emphasis-processing pass —
        // which is what the editor page itself follows, through
        // markdown-it, and so what decides what the writer sees as
        // bold. Matching it means parsing with cmark, or porting that
        // pass faithfully and testing against the spec's own emphasis
        // examples. Until one of those is done, this reaches only for
        // block syntax. Do not add emphasis back by hand.
        let asked = LampWritingReviewMarkdown.takingInSyntax(range, of: text)
        // Planned against the marks carried into `text`, as drawing
        // carries them. Against the stored record a restore can put words
        // back in the wrong place: a mark whose own words the writer has
        // typed into is not found where it stands, and the same words
        // standing somewhere else — an untouched sentence that happens to
        // repeat them — are found instead, where they pass the digest and
        // are replaced. The carry is what ties a mark to its own place.
        return review.carryingToText(text, from: texts).restoring(asked, in: text)
    }

    /// Records a restore the editor's own surface has just made, the text
    /// going from what it held to `restored`.
    ///
    /// The surface makes the edits, not this: in the visual page they are a
    /// transaction of its own, so the writer's ⌘Z takes them back, and in
    /// the Markdown view they are the text view's edit for the same reason.
    @discardableResult
    public func restored(
        _ plan: LampWritingReview.RestorePlan, in from: String, to restored: String
    ) -> Write? {
        guard key != nil else { return nil }
        remember(from)
        remember(restored)
        text = restored
        let known = texts
        return change { $0.restoringWording(plan, from: from, to: restored, carryingFrom: known) }
    }

    /// A restore the visual page has asked for: the Markdown it sent with
    /// markers at the edges of the passage, and its own text beside it.
    ///
    /// Worked out and handed back rather than recorded, because the page
    /// makes the edit — as one transaction of its own, so the writer's ⌘Z
    /// takes it back — and it may refuse. Recorded by `recordRestore` once
    /// the page says what it now holds.
    ///
    /// The page's own text is tried first: it is the text the press was
    /// made in. A page that sends none is answered against the writing as
    /// held here.
    ///
    /// By id rather than by a range of text: the page widens a range to a
    /// whole link when it writes its markers, so two changes inside one
    /// link label came back under the first one's button.
    ///
    /// Off the main actor: carrying the marks into the page's text and
    /// planning reads every mark, a quarter of a second on a long writing,
    /// and on the main actor that held the whole window still after the
    /// press. Worked out from the record and texts as they stand when it is
    /// asked; the page makes the edit only if it still holds `base`.
    public func pageRestore(ids: String, pageText: String?) async -> PageRestore? {
        guard let review else { return nil }
        let text = text
        let texts = texts
        return await Task.detached(priority: .userInitiated) {
            Self.pageRestore(ids: ids, pageText: pageText, review: review, text: text, texts: texts)
        }.value
    }

    private nonisolated static func pageRestore(
        ids: String, pageText: String?, review: LampWritingReview, text: String, texts: [String]
    ) -> PageRestore? {
        let wanted = Set(ids.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        guard !wanted.isEmpty else { return nil }
        // The marks carried into a text, as drawing carries them (`restoring`).
        func live(in text: String) -> LampWritingReview { review.carryingToText(text, from: texts) }
        // The page's own text first, since a plan made in it needs no
        // carrying at all.
        if let pageText, case .plan(let plan) = live(in: pageText).restoring(marks: wanted, in: pageText) {
            return PageRestore(base: pageText, restored: plan.applied(to: pageText), plan: plan)
        }
        guard case .plan(let plan) = live(in: text).restoring(marks: wanted, in: text)
        else { return nil }
        // Then the writing as it is held, carried into the page's own
        // spelling of it.
        //
        // The page writes its own Markdown — `*firmly*` where the file
        // says `_firmly_` — and carrying marks into that text reads the
        // difference as the writer's edits, so no plan is made there.
        // Sent as the file spells it, the page rightly refuses an edit
        // against text it is not holding, and a passage nobody has
        // touched cannot be put back at all. This was written to run
        // after the plan in the file failed, which is never: the file's
        // plan is exactly what succeeds in that case.
        if let pageText, let carried = plan.carried(from: text, to: pageText) {
            return PageRestore(
                base: pageText, restored: carried.applied(to: pageText), plan: carried
            )
        }
        return PageRestore(base: text, restored: plan.applied(to: text), plan: plan)
    }

    /// A restore the page has made, recorded against the text it now holds.
    ///
    /// `held` is the page's own Markdown afterwards, not what the plan
    /// worked out: the page writes its own spelling, and a word of it may
    /// come back another way. Only the marks put back change either way.
    /// `for` is what the restore was made in, which is not always what
    /// this session is following now: the proof of a restore is worked
    /// out off the main actor, and the writer can open another document
    /// while it runs. Written through the session regardless, the
    /// outline's restorations and marks would land in the notes.
    public func recordRestore(
        _ restore: PageRestore, held: String, for key: LampWritingReviewPlace,
        only marks: Set<UUID>? = nil,
        remarkingUnread: Bool = true, then: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        guard key != self.key else {
            guard store != nil else { return then(false) }
            return recordRestoreHere(
                restore, held: held, only: marks, remarkingUnread: remarkingUnread, then: then
            )
        }
        do {
            // Something else is open. The record is written straight to
            // its own file, off the actor as `change` does, and nothing
            // of this session's state is touched: none of it is that
            // document's.
            //
            // Its own store, not this session's, which is nil whenever
            // the writer has something open that has no marks at all. A
            // restore already made is owed its record whatever they look
            // at next, and nothing else would come back for it.
            guard let root = libraryRoot else { return then(false) }
            let store = LampWritingReviewStore(rootURL: root)
            let known = sharedTexts.known(for: key)
            sharedTexts.remember(restore.base, for: key)
            sharedTexts.remember(held, for: key)
            let end = hold()
            let didWrite = didWrite
            let write = work.writing(document: key.document) {
                try? store.update(writingID: key.writingID, document: key.document) {
                    $0.restoringWording(
                        restore.plan, from: restore.base, to: held, only: marks,
                        remarkingUnread: remarkingUnread, carryingFrom: known
                    )
                }
            }
            Task {
                let written = await write.value
                end()
                if written != nil { didWrite(key) }
                then(written != nil)
            }
            return
        }
    }

    /// The same for the document this session is following, which can use
    /// everything it holds.
    private func recordRestoreHere(
        _ restore: PageRestore, held: String, only marks: Set<UUID>?,
        remarkingUnread: Bool, then: @escaping @MainActor (Bool) -> Void
    ) {
        remember(restore.base)
        remember(held)
        // Not `text = held`: this runs after the writing was saved, and
        // the writer may have typed since. Setting it back would draw the
        // marks in a text nobody is holding, and tell the assistant about
        // that one. The editor reports its text as it settles.
        let known = texts
        change(
            { $0.restoringWording(
                restore.plan, from: restore.base, to: held, only: marks,
                remarkingUnread: remarkingUnread, carryingFrom: known
            ) },
            then: then
        )
    }

    /// A restore worked out for the page, before the page has made it.
    public struct PageRestore: Codable, Sendable {
        public let base: String
        public let restored: String
        public let plan: LampWritingReview.RestorePlan

        public init(base: String, restored: String, plan: LampWritingReview.RestorePlan) {
            self.base = base
            self.restored = restored
            self.plan = plan
        }
    }

    /// A text the editor is about to hold, an assistant's draft it takes
    /// in: remembered at once rather than as the text settles, since the
    /// writer may type into it first.
    public func holds(_ text: String) {
        remember(text)
    }

    // MARK: - Internals

    /// Remembers a text this editor holds, here and among every window's.
    private func remember(_ text: String) {
        guard let key else { return }
        sharedTexts.remember(text, for: key)
        guard texts.last != text else { return }
        texts.append(text)
        texts = Array(texts.suffix(LampWritingReviewTexts.kept))
    }

    /// Changes the marks file off the main actor — another writer can hold
    /// its lock for as long as a long manuscript takes to compare — and
    /// takes up what was written, with the file's date read under the same
    /// lock. Counted as a pending write, so quitting waits for a clear.
    /// `drawsAnyway` draws the marks again and sends them however the write
    /// goes, for a change the page has already shown (`clear(markedMarkdown:)`).
    @discardableResult
    private func change(
        drawsAnyway: Bool = false, _ edit: @escaping Edit,
        then: @escaping @MainActor (Bool) -> Void = { _ in }
    ) -> Write {
        guard let store, let place = key else {
            then(false)
            return Task { false }
        }
        let end = hold()
        // A draw already being worked out read the record before this
        // change: it is dropped, and one is owed in its place once the write
        // lands, whether or not the write changes anything. The marks it
        // was to send go with that one.
        writesInFlight[place, default: 0] += 1
        writesBegun += 1
        drawGeneration += 1
        drawWaiting = true
        let update = operations.update
        let didWrite = didWrite
        let write = work.writing(document: place.document) {
            update(store, place, edit)
        }
        let result = operations.result
        return Task { [weak self] in
            let written = await result(write)
            end()
            if written != nil { didWrite(place) }
            // Said either way, and said here: the caller may be waiting to
            // tell the writer that the writing took their restore and the
            // marks file would not.
            then(written != nil)
            guard let self else { return written != nil }
            self.writesInFlight[place, default: 1] -= 1
            if self.writesInFlight[place] == 0 { self.writesInFlight[place] = nil }
            // The draw that waited, once the last write has landed, if what
            // follows did not draw already.
            defer {
                if self.drawWaiting, let key = self.key, self.writesInFlight[key] == nil {
                    self.draw(sendsMarks: false)
                }
            }
            // Not for a writing or document left since, nor once marks
            // were turned off.
            guard self.key == place, self.store != nil else { return written != nil }
            guard let written else {
                if drawsAnyway { self.draw(sendsMarks: true) }
                return false
            }
            self.apply(written.review, date: written.modified, drawsAnyway: drawsAnyway)
            return true
        }
    }

    /// Reads the marks file again if its date has moved since it was last
    /// read: the record and its date together, under the file's lock, so a
    /// write can never be taken for the one before it. Off the main actor,
    /// for the same reason as `change`.
    private func reloadIfMoved() async {
        guard let store, let place = key else { return }
        // Not while a write is being made: the read could take the record
        // from before it and be taken up after it. The next look reads.
        guard writesInFlight[place] == nil else { return }
        let begun = writesBegun
        let snapshot = operations.snapshot
        let read = await Task.detached(priority: .utility) {
            await snapshot(store, place)
        }.value
        guard key == place, !Task.isCancelled else { return }
        // Not a read that a write of this session's began during, or is still
        // being made across: it can hold the record from before the write,
        // with a date other than the one the write left, and taken up it put
        // back a mark a ✓ had just cleared. The next look reads again.
        guard writesBegun == begun, writesInFlight[place] == nil else { return }
        guard let read else {
            // Unreadable now, though it was read before: the agent is told
            // so rather than what was read then, until a read succeeds.
            if hasRead, let shown = lastShown {
                hasRead = false
                let unread = Shown(
                    place: shown.place, text: shown.text, ranges: shown.ranges, count: shown.count,
                    restorable: shown.restorable, restorations: shown.restorations, status: .unread, delivery: nil
                )
                lastShown = unread
                onShown?(unread)
            }
            return
        }
        guard read.modified != fileDate || !hasRead else { return }
        apply(read.modified == nil ? nil : read.review, date: read.modified)
    }

    private func apply(_ review: LampWritingReview?, date: Date?, drawsAnyway: Bool = false) {
        fileDate = date
        let isFirstRead = !hasRead
        hasRead = true
        guard review != self.review || isFirstRead || drawsAnyway else { return }
        self.review = review
        draw(sendsMarks: true)
    }

    private func scheduleDraw() {
        settleTask?.cancel()
        settleTask = Task { [weak self, sleep] in
            do { try await sleep(Self.settleDelay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.remember(self.text)
            // Sent too while none are shown but some stand: marks that placed
            // nowhere in the text before (a newer body arrived) may place in
            // this one.
            let unplaced = !self.hasPageMarks && !(self.review?.isEmpty ?? true)
            self.draw(sendsMarks: self.needsResend || unplaced)
        }
    }

    private func draw(sendsMarks asked: Bool) {
        // Owed until a draw that sends them lands: a later draw supersedes
        // this one (a typing settle while it is worked out), and the marks
        // it was to send are then that draw's to send.
        if asked { needsResend = true }
        if let key, writesInFlight[key, default: 0] > 0 {
            drawWaiting = true
            return
        }
        drawWaiting = false
        drawGeneration += 1
        let generation = drawGeneration
        let sendsMarks = needsResend
        let text = self.text
        guard let review, !review.isEmpty else {
            drawing = nil
            needsResend = false
            publish(in: text, delivery: sendsMarks ? Delivery(markedMarkdown: nil, changes: []) : nil)
            return
        }
        // Drawn from the marks carried into the text as it is now, each from
        // the text it is anchored in: typed into since they were saved, a
        // marked passage would otherwise be found nowhere, and not counted,
        // until the next save carries it.
        let known = key.map { sharedTexts.known(for: $0) } ?? []
        let draw = operations.draw
        drawing = Task { [weak self] in
            let (drawing, delivery) = await Task.detached(priority: .userInitiated) {
                let drawing = await draw(review, text, known, sendsMarks)
                // The page places the marks by where it writes each
                // character of its document (its review-trace.js), each
                // passage carrying its own place, which pairs it with its
                // change whatever order the page finds them in.
                let placed = drawing.markedMarkdown.map { LampWritingReviewMarkdown.drawable($0) }
                return (drawing, sendsMarks ? Delivery(markedMarkdown: placed, changes: drawing.changes) : nil)
            }.value
            guard let self, self.drawGeneration == generation else { return }
            if sendsMarks { self.needsResend = false }
            self.publish(
                in: text, ranges: drawing.ranges,
                // Passages as drawn, not marks: see `passageCount`.
                count: drawing.passageCount, restorable: drawing.restorable, delivery: delivery
            )
        }
    }

    private func publish(
        in text: String, ranges: [NSRange] = [], count: Int = 0,
        restorable: [LampWritingReview.Restorable] = [], delivery: Delivery?
    ) {
        if let delivery { hasPageMarks = delivery.markedMarkdown != nil }
        let shown = Shown(
            place: key, text: text, ranges: ranges, count: count, restorable: restorable,
            restorations: review?.restorations ?? [],
            status: store == nil ? .off : hasRead ? .read : .unread, delivery: delivery
        )
        lastShown = shown
        onShown?(shown)
    }
}
