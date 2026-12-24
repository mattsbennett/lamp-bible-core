import Foundation

/// The conversation a chat pane shows, kept in the workspace so it survives a
/// relaunch and travels with sync.
///
/// Each provider keeps its own, fuller record of the same session — tool calls,
/// intermediate reasoning — but in a private store on the device that ran it. This
/// transcript is the part that can go anywhere: enough to read the conversation
/// on another device, and to carry it on there from a recap.
public struct LampAgentChatTranscript: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    public struct Message: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let role: Role
        public let text: String
        public let date: Date

        public init(id: UUID = UUID(), role: Role, text: String, date: Date) {
            self.id = id
            self.role = role
            self.text = text
            self.date = date
        }
    }

    /// One thing that happened in the conversation.
    ///
    /// The transcript used to keep two roles of text and throw the rest away:
    /// the parser read tool calls, activity and failures out of the
    /// provider's stream, and the run summary folded them into one
    /// string. So nothing afterwards could say what the agent had done,
    /// a turn could not be undone, and a reply had to be drawn as one bubble
    /// that grew — which is what scrolled the chat past its end.
    ///
    /// Flat rather than an enum with associated values, and **unknown kinds
    /// are kept**: a newer Lamp will write kinds this one has no name for,
    /// and an event it cannot draw is still an event that happened, still
    /// part of its turn, and must survive being read and written here.
    public struct Event: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        /// The user message this turn began with, so a turn can be found
        /// whole — to undo it, to fork from it, or to show what it did.
        public let turn: UUID
        public let date: Date
        /// `said`, `tool`, `activity`, `failed`, or something a later Lamp
        /// knows about.
        public let kind: String
        public let role: Role?
        public let name: String?
        public let text: String?

        public init(
            id: UUID = UUID(),
            turn: UUID,
            date: Date,
            kind: String,
            role: Role? = nil,
            name: String? = nil,
            text: String? = nil
        ) {
            self.id = id
            self.turn = turn
            self.date = date
            self.kind = kind
            self.role = role
            self.name = name
            self.text = text
        }

        public static let said = "said"
        public static let tool = "tool"
        public static let activity = "activity"
        public static let failed = "failed"
        /// With full access, the turn's agent ran commands and changed files
        /// without asking. Kept by a Lamp that has no name for it, as any kind
        /// is, and drawn by none that hasn't.
        public static let fullAccess = "fullAccess"
        /// After the turn, Lamp put back files of its own in the writing
        /// that the turn had changed; `text` says which, in one line. Kept
        /// by a Lamp that has no name for it, and drawn by none that hasn't.
        public static let lampRestored = "lampRestored"
    }

    /// Replaced whenever the conversation is cleared, so a clear on one device
    /// can be told apart from an older copy of the same conversation on another.
    /// Missing on transcripts written before sync, which all count as one conversation.
    public var conversationID: UUID?
    /// When this conversation began: the moment it was cleared, or created.
    public var startedAt: Date?
    public var sessionID: String?
    /// The install whose provider holds `sessionID`. Provider sessions live in
    /// each tool's private store on the device that ran them, so an ID recorded
    /// anywhere else names a session that cannot be resumed here.
    public var sessionInstallID: String?
    /// What a reader sees, and what a Lamp from before events reads. Kept
    /// written beside `events` rather than derived on load: an older device
    /// opens this file too, and one that rewrites it drops the events it
    /// has no name for — at which point this is the whole conversation
    /// again, which is exactly where we were, rather than nothing.
    public var messages: [Message]
    /// Everything that happened, in order. Absent on a transcript written
    /// before events, which is not the same as a conversation in which
    /// nothing happened.
    public var events: [Event]?
    /// What somebody undid, kept after the turns themselves are gone.
    ///
    /// Two copies of a conversation are reconciled by **union**: every turn
    /// either side has is kept, because a turn one device lacks is a turn it
    /// has not seen yet. A turn that was undone is the one thing that rule
    /// cannot say — removal looks exactly like not having it — so without
    /// this the copy on disk, or on another device, simply put the undone turn
    /// back on the next save.
    ///
    /// So removal is written down rather than performed. Absent means a
    /// Lamp that does not know about undoing, which is silence and not "no
    /// turn was ever undone".
    ///
    /// It names a turn **and every message that was in it**. A copy
    /// rewritten by a Lamp from before events keeps the messages and
    /// loses what grouped them, and each of those messages then reads as a
    /// turn of its own, under its own id. Naming the turn alone took the
    /// question away and left the answer to it — as a turn, in the
    /// conversation, and in the next recap.
    public var removedTurns: [UUID]?
    /// When a turn was last undone here, so that undoing one counts as
    /// activity in this conversation rather than as less of it.
    public var removedAt: Date?

    public init(
        conversationID: UUID? = nil,
        startedAt: Date? = nil,
        sessionID: String? = nil,
        sessionInstallID: String? = nil,
        messages: [Message] = [],
        events: [Event]? = nil,
        removedTurns: [UUID]? = nil,
        removedAt: Date? = nil
    ) {
        self.conversationID = conversationID
        self.startedAt = startedAt
        self.sessionID = sessionID
        self.sessionInstallID = sessionInstallID
        self.messages = messages
        self.events = events
        self.removedTurns = removedTurns
        self.removedAt = removedAt
    }

    /// The most recent thing that happened in this conversation, including it
    /// being cleared.
    /// The steers said in these events: user messages said inside a turn
    /// its own question began (the question's event carries the turn's id; a
    /// steer's carries its own). A paired device is never told one.
    public static func steerIDs(in events: [Event]) -> Set<UUID> {
        Set(events.lazy.filter { $0.kind == Event.said && $0.role == .user && $0.id != $0.turn }.map(\.id))
    }

    public var steerIDs: Set<UUID> { Self.steerIDs(in: events ?? []) }

    public var lastActivity: Date {
        max(
            startedAt ?? .distantPast,
            messages.map(\.date).max() ?? .distantPast,
            removedAt ?? .distantPast
        )
    }

    /// The conversation as turns: each user message with everything that
    /// followed it, in order.
    ///
    /// A transcript from before events has none, so it reads as one turn per
    /// message — which is what it was.
    public var turns: [Turn] {
        // **Every message is in a turn, with or without events.** Events
        // cover what this app recorded; `messages` is the floor, and a
        // message outside the events is not a message that did not happen.
        // It is one from before events, or from a device that rewrote the file
        // without them, or from a merge that kept both sides' messages and
        // only one side's events. Drawing from the events alone dropped
        // those from the pane — and the next send wrote the thinned list
        // back, which is how reading a record destroys it.
        // Only a **said** event stands for a message. Suppressing on any
        // event's id meant a tool or activity event that happened to carry
        // a message's id would take that message out of the conversation —
        // the record deciding the floor it exists to protect.
        let recorded = Set(
            (events ?? []).filter { $0.kind == Event.said }.map(\.id)
        )
        let loose = messages.filter { !recorded.contains($0.id) }.map { message in
            Event(
                id: message.id, turn: message.id, date: message.date,
                kind: Event.said, role: message.role, text: message.text
            )
        }
        let all = (events ?? []) + loose
        guard !all.isEmpty else { return [] }

        // Ordered by when each turn began, and a loose message is a turn
        // of its own. So a message whose time falls inside a recorded
        // turn's span follows that whole turn rather than being dropped
        // into the middle of its tool calls — which is deliberate: a turn
        // is one thing that happened, and splitting it to interleave a
        // message from elsewhere would make both harder to read.
        var order: [UUID] = []
        var grouped: [UUID: [Event]] = [:]
        for event in all.sorted(by: Self.inOrder) {
            if grouped[event.turn] == nil { order.append(event.turn) }
            grouped[event.turn, default: []].append(event)
        }
        return order.compactMap { id in
            guard let events = grouped[id], let first = events.first else { return nil }
            return Turn(id: id, date: first.date, events: events)
        }
    }

    public struct Turn: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let date: Date
        public let events: [Event]

        /// What the person asked, where this turn records it.
        public var question: String? {
            events.first { $0.kind == Event.said && $0.role == .user }?.text
        }

        /// When this turn ran: its first event to its last.
        ///
        /// What the agent changed while it ran is found by this, rather
        /// than by a mark in the revision history. A revision is a synced
        /// record that other Lamps read and write; the time a turn
        /// occupied is already in both and needs nothing added to either.
        public var span: ClosedRange<Date> {
            let dates = events.map(\.date)
            let first = dates.min() ?? date
            return first...(dates.max() ?? first)
        }

        /// The tools this turn used, named once each and in the order they
        /// were first used.
        ///
        /// A run reports the same tool many times, so a list that said
        /// "Read · Read · Read" would be a record of the reporting rather
        /// than of the work.
        public var toolsUsed: [String] {
            var seen = Set<String>()
            return events.compactMap { event in
                guard event.kind == Event.tool, let name = event.name else { return nil }
                return seen.insert(name).inserted ? name : nil
            }
        }
    }

    /// Two devices order the same events the same way.
    static func inOrder(_ left: Event, _ right: Event) -> Bool {
        (left.date, left.id.uuidString) < (right.date, right.id.uuidString)
    }

    /// What a reader sees, from the events — the projection written into
    /// `messages` so an older Lamp still has the conversation.
    public static func messages(from events: [Event]) -> [Message] {
        events.sorted(by: inOrder).compactMap { event in
            guard event.kind == Event.said, let role = event.role, let text = event.text
            else { return nil }
            return Message(id: event.id, role: role, text: text, date: event.date)
        }
    }

    /// This conversation up to and including one turn, as its own
    /// conversation.
    ///
    /// Study is made of tangents: a word leads somewhere, and following it
    /// should not cost the thread it was followed from. A fork keeps
    /// everything up to the turn it was taken at and leaves the rest where
    /// it was.
    ///
    /// It takes **no session**. A provider's session is a single line of
    /// talk in that provider's own store; there is no splitting it, and
    /// pointing two conversations at one session would have each overwrite
    /// the other's end. So a fork carries on from a recap, which is the
    /// same path a conversation already takes when its session is gone.
    public func forked(at turn: UUID) -> LampAgentChatTranscript? {
        let kept = turns
        guard let end = kept.firstIndex(where: { $0.id == turn }) else { return nil }
        let events = kept[...end].flatMap(\.events)
        guard !events.isEmpty else { return nil }
        return LampAgentChatTranscript(
            conversationID: UUID(),
            // Begun **now**. The turns it keeps are as old as they are,
            // but the conversation is new — and housekeeping reads a
            // conversation's last activity to decide what to scrub. Given
            // the original's start, a fork taken from a turn older than
            // the retention period was already past it the moment it was
            // made, and the next launch deleted it.
            startedAt: Date(),
            sessionID: nil,
            sessionInstallID: nil,
            messages: Self.messages(from: events),
            events: events
        )
    }

    /// This conversation without a turn, and without anything after it.
    ///
    /// For undoing a turn: what followed it followed *from* it, so leaving
    /// those behind would leave answers to a question that is no longer
    /// there.
    ///
    /// Takes **no session**, for the same reason a fork does not: a
    /// provider's session is one line of talk in that provider's own store
    /// and cannot be rewound. The next message carries on from a recap of
    /// what is left.
    /// The turns an undo of this one would take: it, and everything that
    /// followed it, in order.
    public func turnsFrom(_ turn: UUID) -> [UUID] {
        let kept = turns
        guard let cut = kept.firstIndex(where: { $0.id == turn }) else { return [] }
        return kept[cut...].map(\.id)
    }

    public func trimmed(from turn: UUID, at date: Date = Date()) -> LampAgentChatTranscript? {
        let kept = turns
        guard let cut = kept.firstIndex(where: { $0.id == turn }) else { return nil }
        return removing(turns: names(of: Set(kept[cut...].map(\.id))), at: date)
    }

    /// Every id these turns are recorded under: each turn's own, and each
    /// message in it.
    ///
    /// What a removal has to name. A copy rewritten without events reads
    /// every message as a turn of its own, so a question's id alone leaves
    /// the answer to it standing as a turn.
    public func names(of ids: Set<UUID>) -> [UUID] {
        turns.filter { ids.contains($0.id) }.flatMap { turn in
            [turn.id] + turn.events.filter { $0.kind == Event.said }.map(\.id)
        }
    }

    /// This conversation without the turns named, and with their names kept
    /// so that no copy of it puts them back.
    ///
    /// A turn is removed wherever it is recorded: from the events, and from
    /// the messages, including a message that is a turn on its own because
    /// no event covers it — which is why what is named here is every id the
    /// removed turns were recorded under, not only the turns'.
    ///
    /// The session goes with anything actually removed. A provider's
    /// session is one line of talk in that provider's own store: it still
    /// holds the turn that was taken out, and resuming it would carry on
    /// from work this conversation no longer has.
    public func removing(turns removed: [UUID], at date: Date? = nil) -> LampAgentChatTranscript {
        var union = Set(removedTurns ?? [])
        union.formUnion(removed)
        guard !union.isEmpty else { return self }
        let all = turns
        let kept = all.filter { !union.contains($0.id) }
        // What is being removed is named as it is met. A turn can still be
        // answered on the device that ran it after another has undone it, and
        // that answer's message was not in the list the undo wrote. Removed
        // here by the turn it belongs to, and then named — or a copy
        // rewritten without events, where it stands as a turn of its own,
        // would be the one thing the list could not take out.
        for going in all where union.contains(going.id) {
            for event in going.events where event.kind == Event.said {
                union.insert(event.id)
            }
        }
        let events = kept.flatMap(\.events)
        var result = self
        result.events = events
        result.messages = Self.messages(from: events)
        result.removedTurns = union.sorted { $0.uuidString < $1.uuidString }
        if kept.count != all.count {
            result.sessionID = nil
            result.sessionInstallID = nil
        }
        // Undoing a turn is something that happened in this conversation,
        // and so is everything the undo took out of it. Left out, the
        // conversation's last activity went *backwards* when a turn was
        // undone, and a cleared conversation from another device then won or
        // lost by the order the copies happened to be merged in — with the
        // loser's turns thrown away either way.
        //
        // The times of what is removed are kept, not only the moment of
        // removing: a turn answered on the device that was still running it
        // arrives later than the undo, and dropping that answer would
        // lower the conversation's activity again every time it was met.
        let removedDates = all
            .filter { union.contains($0.id) }
            .flatMap { $0.events.map(\.date) }
        result.removedAt = ([removedAt, date] + removedDates).compactMap { $0 }.max()
        return result
    }

    /// The session ID this install may hand back to its provider, if any.
    ///
    /// A transcript written before ownership was recorded is taken to be local:
    /// until transcripts synced, it could only have been made here.
    public func resumableSessionID(forInstall installID: String) -> String? {
        guard let sessionID else { return nil }
        guard let sessionInstallID else { return sessionID }
        return sessionInstallID == installID ? sessionID : nil
    }

    /// Records the install that owns an unattributed session, so the transcript
    /// says where its session lives before it leaves this device.
    public func attributingSession(toInstall installID: String) -> LampAgentChatTranscript {
        guard sessionID != nil, sessionInstallID == nil else { return self }
        var attributed = self
        attributed.sessionInstallID = installID
        return attributed
    }
}

public enum LampAgentChatTranscriptStore {
    public static let filenamePrefix = LampAgentChatFileNames.transcriptPrefix
    private static let metadataDirectoryName = ".lamp"

    public static func url(providerID: String, in workspace: URL) -> URL {
        directory(in: workspace).appendingPathComponent("\(filenamePrefix)\(providerID).json")
    }

    /// What a transcript's file holds, telling a file that isn't there and
    /// one that can't be read apart from a transcript, a legacy one with no
    /// conversation id included.
    public enum Reading: Equatable, Sendable {
        case missing
        case unreadable
        case transcript(LampAgentChatTranscript)
    }

    public static func read(providerID: String, in workspace: URL) -> Reading {
        let url = url(providerID: providerID, in: workspace)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url), let transcript = try? decode(data) else { return .unreadable }
        return .transcript(transcript)
    }

    /// A missing or unreadable transcript reads as an empty conversation, so a
    /// damaged file never stops the chat pane from opening.
    public static func load(providerID: String, in workspace: URL) -> LampAgentChatTranscript {
        let url = url(providerID: providerID, in: workspace)
        guard let data = try? Data(contentsOf: url),
              let transcript = try? decode(data)
        else { return LampAgentChatTranscript() }
        return transcript
    }

    public static func save(
        _ transcript: LampAgentChatTranscript,
        providerID: String,
        in workspace: URL
    ) throws {
        let url = url(providerID: providerID, in: workspace)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try encode(transcript).write(to: url, options: .atomic)
    }

    /// Read every provider once for the chat list and the writing's activity
    /// clock. A cleared conversation counts. An unreadable file still means
    /// the workspace holds a transcript, even when none can be dated.
    public static func activity(
        in workspace: URL
    ) -> (transcripts: [LampAgentChatTranscript], holdsTranscript: Bool) {
        let folder = directory(in: workspace)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.filter(isTranscriptFilename)
        let transcripts = files
            .compactMap { name -> LampAgentChatTranscript? in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                      let transcript = try? decode(data),
                      !transcript.messages.isEmpty || transcript.startedAt != nil || transcript.removedAt != nil
                else { return nil }
                return transcript
            }
        return (transcripts, !files.isEmpty)
    }

    /// The folder in a workspace that holds its transcripts.
    public static func directory(in workspace: URL) -> URL {
        workspace.appendingPathComponent(metadataDirectoryName, isDirectory: true)
    }

    /// Whether a file is a transcript, by its name: `LampAgentChatFileNames`,
    /// the one rule everything that lists transcripts follows.
    public static func isTranscriptFilename(_ name: String) -> Bool {
        LampAgentChatFileNames.isTranscript(name)
    }

    // The coding matches what the chat pane wrote before transcripts synced, so
    // existing conversations keep loading.
    public static func decode(_ data: Data) throws -> LampAgentChatTranscript {
        try JSONDecoder().decode(LampAgentChatTranscript.self, from: data)
    }

    public static func encode(_ transcript: LampAgentChatTranscript) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(transcript)
        data.append(0x0A)
        return data
    }
}

/// How a workspace's chat files are named, and which of them are
/// transcripts. Shared by readers and writers of workspace chat files.
public enum LampAgentChatFileNames {
    public static let transcriptPrefix = "native-chat-"
    public static let queuePrefix = "native-chat-queue-"

    /// `native-chat-<provider>.json`, with a provider name of letters,
    /// digits, hyphens and underscores only. Sync uses this to decide which
    /// incoming names to accept, so it admits nothing that could address
    /// another path.
    ///
    /// Never a waiting-message queue (`native-chat-queue-<provider>.json`),
    /// told apart by its name, not by whether it decodes: one holding only
    /// sent steers decodes as an empty transcript, and synced as one it would
    /// replace another device's queue. Everything that lists transcripts asks
    /// here.
    public static func isTranscript(_ name: String) -> Bool {
        guard name.hasPrefix(transcriptPrefix), name.hasSuffix(".json"), !name.hasPrefix(queuePrefix)
        else { return false }
        let provider = name.dropFirst(transcriptPrefix.count).dropLast(".json".count)
        guard !provider.isEmpty else { return false }
        return provider.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII
                || scalar == "-" || scalar == "_"
        }
    }
}

/// Reconciles two copies of one provider's transcript after sync.
public enum LampAgentChatTranscriptMerge {
    /// - If they are different conversations — one side cleared it — the one with
    ///   the more recent activity wins, so a clear spreads unless the other device
    ///   carried on chatting after it.
    /// - If one side's messages include all of the other's, that side simply has
    ///   more of the conversation, and its session goes with it.
    /// - If each has messages the other lacks, both devices carried the
    ///   conversation on. Every message is kept, in time order, and neither session is kept:
    ///   neither provider has seen the other's turns, so the next message
    ///   continues from a recap instead.
    public static func merge(
        local: LampAgentChatTranscript,
        incoming: LampAgentChatTranscript
    ) -> LampAgentChatTranscript {
        if local.conversationID != incoming.conversationID {
            let winner: LampAgentChatTranscript
            if local.lastActivity != incoming.lastActivity {
                winner = incoming.lastActivity > local.lastActivity ? incoming : local
            } else {
                // A dead heat is decided the same way on every device.
                let localKey = local.conversationID?.uuidString ?? ""
                let incomingKey = incoming.conversationID?.uuidString ?? ""
                winner = incomingKey > localKey ? incoming : local
            }
            // The loser's conversation goes; what it recorded as **undone**
            // does not. Those ids name turns and messages, which are unique
            // wherever they appear, and a copy of the old conversation can
            // still arrive from a third device after this one was put away —
            // at which point it beats the replacement on activity and
            // brings back the very turns somebody had taken out. Carried
            // across, the record outlives the conversation that held it.
            let removed = (local.removedTurns ?? []) + (incoming.removedTurns ?? [])
            guard !removed.isEmpty else { return winner }
            var kept = winner
            kept.removedAt = [local.removedAt, incoming.removedAt].compactMap { $0 }.max()
            return kept.removing(turns: removed)
        }

        // Events are reconciled in **every** branch, including the two
        // where one side's messages contain the other's. A copy rewritten
        // by an older app has the same messages and no events, and
        // returning it whole threw away the other side's record of what the
        // agent did — in one direction only, so which device synced first
        // decided what survived.
        let events = mergedEvents(local: local, incoming: incoming)
        // Undone turns last. The union above keeps every turn either side
        // has, which is right for a turn one device has not seen and exactly
        // wrong for one somebody took out: a trimmed copy's messages are a
        // subset of the untrimmed one's, so the untrimmed side won and an
        // undo was reversed by the save that followed it — on this device
        // immediately, and on the other as soon as it synced.
        let removed = (local.removedTurns ?? []) + (incoming.removedTurns ?? [])
        let removedAt = [local.removedAt, incoming.removedAt].compactMap { $0 }.max()
        let localIDs = Set(local.messages.map(\.id))
        let incomingIDs = Set(incoming.messages.map(\.id))
        if incomingIDs.isSubset(of: localIDs) {
            var kept = local
            kept.events = events
            kept.removedAt = removedAt
            return kept.removing(turns: removed)
        }
        if localIDs.isSubset(of: incomingIDs) {
            var kept = incoming
            kept.events = events
            kept.removedAt = removedAt
            return kept.removing(turns: removed)
        }

        var seen = Set<UUID>()
        let messages = (local.messages + incoming.messages)
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
        let starts = [local.startedAt, incoming.startedAt].compactMap { $0 }
        return LampAgentChatTranscript(
            conversationID: local.conversationID,
            startedAt: starts.min(),
            sessionID: nil,
            sessionInstallID: nil,
            messages: messages,
            events: events,
            removedAt: removedAt
        ).removing(turns: removed)
    }

    /// Two conversations as one, for a writing whose chat follows it to
    /// where another has begun. The earlier messages go first. The later
    /// conversation carries on, so its ID and session stay.
    ///
    /// Joining the same two again adds nothing.
    public static func joining(
        _ earlier: LampAgentChatTranscript, before later: LampAgentChatTranscript
    ) -> LampAgentChatTranscript {
        var joined = later
        var seen = Set<UUID>()
        joined.messages = (earlier.messages + later.messages).filter { seen.insert($0.id).inserted }
        joined.events = mergedEvents(local: earlier, incoming: later)
        let removed = Set((earlier.removedTurns ?? []) + (later.removedTurns ?? []))
        joined.removedAt = [earlier.removedAt, later.removedAt].compactMap { $0 }.max()
        guard !removed.isEmpty else { return joined }
        joined.removedTurns = removed.sorted { $0.uuidString < $1.uuidString }
        // Neither copy has the turns it undid itself. Only one that the
        // other had undone is still to go.
        return joined.turns.contains { removed.contains($0.id) } ? joined.removing(turns: Array(removed)) : joined
    }

    /// The same union, for events.
    ///
    /// Absent on one side is silence, not emptiness: a device from before
    /// events, or one that rewrote the file without them, says nothing
    /// about what happened — so the side that has them keeps them rather
    /// than having them cleared by a copy that never knew.
    private static func mergedEvents(
        local: LampAgentChatTranscript, incoming: LampAgentChatTranscript
    ) -> [LampAgentChatTranscript.Event]? {
        switch (local.events, incoming.events) {
        case (nil, nil): return nil
        case let (mine?, nil): return mine
        case let (nil, theirs?): return theirs
        case let (mine?, theirs?):
            var seen = Set<UUID>()
            return (mine + theirs)
                .filter { seen.insert($0.id).inserted }
                .sorted(by: LampAgentChatTranscript.inOrder)
        }
    }
}

/// A stable identifier for this installation of Lamp, used to record which device
/// holds a provider session. It lives in this device's defaults and is never
/// synced.
public enum LampInstallIdentity {
    public static let defaultsKey = "agent.installIdentifier"

    public static func current(in defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: defaultsKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        defaults.set(created, forKey: defaultsKey)
        return created
    }
}
