import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// The conversation as a record of what happened, rather than two roles of
/// text.
///
/// The transcript kept `user` and `assistant` strings and discarded
/// everything the parser had read — tool calls, activity, failures. So
/// nothing afterwards could say what the agent did, a turn could not be
/// undone or forked from, and a reply had to be drawn as one bubble that
/// grew.
struct LampAgentChatEventsTests {
    private func event(
        _ turn: UUID, _ seconds: Double, _ kind: String,
        role: LampAgentChatTranscript.Role? = nil,
        name: String? = nil, text: String? = nil
    ) -> LampAgentChatTranscript.Event {
        LampAgentChatTranscript.Event(
            turn: turn, date: Date(timeIntervalSince1970: seconds),
            kind: kind, role: role, name: name, text: text
        )
    }

    @Test func aTurnIsTheQuestionAndEverythingThatFollowedIt() {
        let first = UUID(), second = UUID()
        let transcript = LampAgentChatTranscript(events: [
            event(first, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Who wrote Hebrews?"),
            event(first, 11, LampAgentChatTranscript.Event.tool, name: "search", text: "Hebrews"),
            event(first, 12, LampAgentChatTranscript.Event.said, role: .assistant, text: "Nobody knows."),
            event(second, 20, LampAgentChatTranscript.Event.said, role: .user, text: "Why does it matter?"),
            event(second, 21, LampAgentChatTranscript.Event.said, role: .assistant, text: "It bears on…"),
        ])

        let turns = transcript.turns
        #expect(turns.count == 2)
        #expect(turns[0].question == "Who wrote Hebrews?")
        #expect(turns[0].events.count == 3, "the tool call belongs to its turn")
        #expect(turns[1].question == "Why does it matter?")
    }

    /// What a reader sees is derived, and is what an older Lamp reads.
    @Test func theMessagesAreTheSaidEvents() {
        let turn = UUID()
        let messages = LampAgentChatTranscript.messages(from: [
            event(turn, 12, LampAgentChatTranscript.Event.said, role: .assistant, text: "Nobody knows."),
            event(turn, 11, LampAgentChatTranscript.Event.tool, name: "search", text: "Hebrews"),
            event(turn, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Who wrote Hebrews?"),
        ])
        #expect(messages.map(\.text) == ["Who wrote Hebrews?", "Nobody knows."], "in order")
        #expect(messages.map(\.role) == [.user, .assistant])
    }

    /// A kind this Lamp has no name for is still something that happened,
    /// still part of its turn, and must survive being read and written.
    @Test func anUnknownKindIsKept() throws {
        let turn = UUID()
        let transcript = LampAgentChatTranscript(events: [
            event(turn, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Ask"),
            event(turn, 11, "approval", name: "write", text: "May I?"),
        ])
        let read = try LampAgentChatTranscriptStore.decode(
            try LampAgentChatTranscriptStore.encode(transcript)
        )
        #expect(read.events?.count == 2)
        #expect(read.turns.first?.events.map(\.kind) == ["said", "approval"])
    }

    /// A transcript from before events reads as the conversation it is,
    /// rather than as nothing having happened.
    @Test func aTranscriptFromBeforeEventsStillReads() {
        let transcript = LampAgentChatTranscript(messages: [
            .init(role: .user, text: "Who wrote Hebrews?", date: Date(timeIntervalSince1970: 10)),
            .init(role: .assistant, text: "Nobody knows.", date: Date(timeIntervalSince1970: 11)),
        ])
        #expect(transcript.events == nil)
        #expect(transcript.turns.count == 2, "one per message, which is what it was")
        #expect(transcript.turns.first?.question == "Who wrote Hebrews?")
    }

    /// Two devices that both carried the conversation on keep both sides'
    /// events — and a side that has none says nothing, rather than saying
    /// there were none.
    @Test func mergingKeepsBothSidesEventsAndRespectsSilence() {
        let conversation = UUID()
        let mine = UUID(), theirs = UUID()
        func transcript(_ turn: UUID, _ at: Double, events: Bool) -> LampAgentChatTranscript {
            let said = event(turn, at, LampAgentChatTranscript.Event.said, role: .user, text: "x")
            return LampAgentChatTranscript(
                conversationID: conversation,
                messages: [.init(id: said.id, role: .user, text: "x", date: said.date)],
                events: events ? [said] : nil
            )
        }
        let merged = LampAgentChatTranscriptMerge.merge(
            local: transcript(mine, 10, events: true),
            incoming: transcript(theirs, 20, events: true)
        )
        #expect(merged.events?.count == 2)
        #expect(merged.messages.count == 2)

        let withSilence = LampAgentChatTranscriptMerge.merge(
            local: transcript(mine, 10, events: true),
            incoming: transcript(theirs, 20, events: false)
        )
        #expect(withSilence.events?.count == 1, "silence is not an empty list")
    }

    /// What a turn did, for reading the conversation back.
    ///
    /// The tool calls were shown while the turn ran and then gone. A week
    /// later the conversation said what was asked and what came back, and
    /// nothing about where the answer came from — which for study is the
    /// difference between a claim and a cited one.
    @Test func aTurnSaysWhichToolsItUsed() {
        let turn = UUID()
        let transcript = LampAgentChatTranscript(events: [
            event(turn, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Did Jesus weep?"),
            event(turn, 11, LampAgentChatTranscript.Event.tool, name: "read_passage", text: "John 11"),
            event(turn, 12, LampAgentChatTranscript.Event.activity, text: "Thinking"),
            event(turn, 13, LampAgentChatTranscript.Event.tool, name: "read_passage", text: "John 11:35"),
            event(turn, 14, LampAgentChatTranscript.Event.tool, name: "search", text: "wept"),
            event(turn, 15, LampAgentChatTranscript.Event.said, role: .assistant, text: "Yes."),
        ])

        let used = try? #require(transcript.turns.first).toolsUsed
        #expect(
            used == ["read_passage", "search"],
            "named once each, in the order first used — a run reports the same tool many times"
        )
    }

    @Test func aTurnThatUsedNothingSaysNothing() {
        let turn = UUID()
        let transcript = LampAgentChatTranscript(events: [
            event(turn, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Hello"),
            event(turn, 11, LampAgentChatTranscript.Event.activity, text: "Thinking"),
            event(turn, 12, LampAgentChatTranscript.Event.said, role: .assistant, text: "Hello."),
        ])
        #expect(transcript.turns.first?.toolsUsed.isEmpty == true)
    }

    /// A tangent followed without losing the thread it was followed from.
    @Test func forkingKeepsEverythingUpToTheTurnAndNoSession() throws {
        let first = UUID(), second = UUID(), third = UUID()
        let original = LampAgentChatTranscript(
            conversationID: UUID(),
            startedAt: Date(timeIntervalSince1970: 5),
            sessionID: "session-1",
            sessionInstallID: "install-1",
            events: [
                event(first, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Who wrote Hebrews?"),
                event(first, 11, LampAgentChatTranscript.Event.tool, name: "search", text: "Hebrews"),
                event(first, 12, LampAgentChatTranscript.Event.said, role: .assistant, text: "Nobody knows."),
                event(second, 20, LampAgentChatTranscript.Event.said, role: .user, text: "What about Apollos?"),
                event(second, 21, LampAgentChatTranscript.Event.said, role: .assistant, text: "Luther liked it."),
                event(third, 30, LampAgentChatTranscript.Event.said, role: .user, text: "And Priscilla?"),
            ]
        )

        let fork = try #require(original.forked(at: second))
        #expect(fork.turns.map(\.question) == ["Who wrote Hebrews?", "What about Apollos?"])
        #expect(fork.events?.count == 5, "the tool call comes with its turn")
        #expect(fork.messages.map(\.text).last == "Luther liked it.")

        // A provider's session is one line of talk in its own store; two
        // conversations pointing at it would each overwrite the other's end.
        #expect(fork.sessionID == nil)
        #expect(fork.sessionInstallID == nil)
        #expect(fork.conversationID != original.conversationID, "its own conversation")

        // And the original is untouched — that is the whole point.
        #expect(original.turns.count == 3)
        #expect(original.sessionID == "session-1")

        #expect(original.forked(at: UUID()) == nil, "a turn it does not have")
    }
}

/// What a Codex review of the chat work found, held so it stays found.
struct LampAgentChatRecordFixTests {
    private func said(
        _ id: UUID, _ at: Double, _ role: LampAgentChatTranscript.Role, _ text: String
    ) -> LampAgentChatTranscript.Message {
        LampAgentChatTranscript.Message(
            id: id, role: role, text: text, date: Date(timeIntervalSince1970: at)
        )
    }

    /// **A message outside the events is still a message.** Drawing the
    /// conversation from the events alone dropped every message the events
    /// did not cover — one from before events, from a device that rewrote the
    /// file without them, or from a merge that kept both sides' messages
    /// and one side's events. The next send then wrote the thinned list
    /// back, which is how reading a record destroys it.
    @Test func aMessageWithNoEventOfItsOwnIsStillInTheConversation() {
        let recorded = UUID(), loose = UUID()
        let transcript = LampAgentChatTranscript(
            messages: [
                said(loose, 5, .user, "From an older Mac"),
                said(recorded, 10, .user, "Who wrote Hebrews?"),
            ],
            events: [
                LampAgentChatTranscript.Event(
                    id: recorded, turn: recorded, date: Date(timeIntervalSince1970: 10),
                    kind: LampAgentChatTranscript.Event.said, role: .user, text: "Who wrote Hebrews?"
                ),
            ]
        )
        #expect(
            transcript.turns.map(\.question) == ["From an older Mac", "Who wrote Hebrews?"],
            "in time order, and neither lost"
        )
    }

    /// Events are reconciled in **every** same-conversation branch. A copy
    /// an older app rewrote has the same messages and no events; returning
    /// it whole threw the other side's record away — in one direction only,
    /// so which device synced first decided what survived.
    @Test func aCopyWithoutEventsDoesNotEraseTheRecord() {
        let conversation = UUID(), message = UUID()
        let rich = LampAgentChatTranscript(
            conversationID: conversation,
            messages: [said(message, 10, .user, "Ask")],
            events: [
                LampAgentChatTranscript.Event(
                    id: message, turn: message, date: Date(timeIntervalSince1970: 10),
                    kind: LampAgentChatTranscript.Event.said, role: .user, text: "Ask"
                ),
                LampAgentChatTranscript.Event(
                    turn: message, date: Date(timeIntervalSince1970: 11),
                    kind: LampAgentChatTranscript.Event.tool, name: "read_passage"
                ),
            ]
        )
        let thinned = LampAgentChatTranscript(
            conversationID: conversation,
            messages: [said(message, 10, .user, "Ask")]
        )

        #expect(
            LampAgentChatTranscriptMerge.merge(local: rich, incoming: thinned).events?.count == 2
        )
        #expect(
            LampAgentChatTranscriptMerge.merge(local: thinned, incoming: rich).events?.count == 2,
            "and the same whichever side is read first"
        )
    }
}

/// Only a *said* event stands for a message.
struct LampAgentChatTurnProjectionTests {
    @Test func anEventThatIsNotSpeechCannotTakeAMessageAway() {
        let turn = UUID(), message = UUID()
        let transcript = LampAgentChatTranscript(
            messages: [
                LampAgentChatTranscript.Message(
                    id: message, role: .user, text: "Still mine",
                    date: Date(timeIntervalSince1970: 20)
                ),
            ],
            events: [
                LampAgentChatTranscript.Event(
                    id: turn, turn: turn, date: Date(timeIntervalSince1970: 10),
                    kind: LampAgentChatTranscript.Event.said, role: .user, text: "Asked"
                ),
                // A tool event carrying a message's id. Suppressing on any
                // event's id let the record take away the floor it exists
                // to protect.
                LampAgentChatTranscript.Event(
                    id: message, turn: turn, date: Date(timeIntervalSince1970: 11),
                    kind: LampAgentChatTranscript.Event.tool, name: "read_passage"
                ),
            ]
        )
        #expect(transcript.turns.map(\.question) == ["Asked", "Still mine"])
    }
}

/// Undoing a turn: what it changed, and what it leaves behind.
struct LampAgentChatTurnRevertTests {
    private func event(
        _ turn: UUID, _ at: Double, _ kind: String,
        role: LampAgentChatTranscript.Role? = nil, text: String? = nil
    ) -> LampAgentChatTranscript.Event {
        LampAgentChatTranscript.Event(
            turn: turn, date: Date(timeIntervalSince1970: at),
            kind: kind, role: role, text: text
        )
    }

    /// What followed a turn followed *from* it, so undoing it takes those
    /// with it — otherwise there are answers to a question that is gone.
    @Test func undoingATurnTakesWhatFollowedIt() throws {
        let first = UUID(), second = UUID(), third = UUID()
        let transcript = LampAgentChatTranscript(
            conversationID: UUID(), sessionID: "s1", sessionInstallID: "i1",
            events: [
                event(first, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Tighten the opening"),
                event(first, 11, LampAgentChatTranscript.Event.said, role: .assistant, text: "Done."),
                event(second, 20, LampAgentChatTranscript.Event.said, role: .user, text: "Now the ending"),
                event(second, 21, LampAgentChatTranscript.Event.said, role: .assistant, text: "Done."),
                event(third, 30, LampAgentChatTranscript.Event.said, role: .user, text: "And a title"),
            ]
        )

        let trimmed = try #require(transcript.trimmed(from: second))
        #expect(trimmed.turns.map(\.question) == ["Tighten the opening"])
        #expect(trimmed.messages.count == 2)
        // A provider's session is one line of talk in its own store and
        // cannot be rewound, so what is left carries on from a recap.
        #expect(trimmed.sessionID == nil)
        #expect(trimmed.conversationID == transcript.conversationID, "the same conversation, shorter")

        #expect(transcript.trimmed(from: UUID()) == nil)
        // Undoing the first turn leaves the conversation empty rather than
        // refusing: there is nothing before it.
        #expect(try #require(transcript.trimmed(from: first)).turns.isEmpty)
    }

    @Test func aTurnKnowsWhenItRan() {
        let turn = UUID()
        let transcript = LampAgentChatTranscript(events: [
            event(turn, 10, LampAgentChatTranscript.Event.said, role: .user, text: "Ask"),
            event(turn, 14, LampAgentChatTranscript.Event.said, role: .assistant, text: "Done."),
        ])
        let span = transcript.turns.first?.span
        #expect(span?.lowerBound == Date(timeIntervalSince1970: 10))
        #expect(span?.upperBound == Date(timeIntervalSince1970: 14))
    }
}

/// Undoing a turn has to survive the save that follows it.
///
/// Two copies of a conversation are reconciled by union, and a trimmed copy
/// is a subset of the untrimmed one — so the untrimmed side won and the
/// undone turn came straight back: on this device from the file it had just
/// been removed from, and on another device from sync.
struct LampAgentChatUndoDurabilityTests {
    private func event(
        _ turn: UUID, _ at: Double, _ kind: String,
        role: LampAgentChatTranscript.Role? = nil, text: String? = nil
    ) -> LampAgentChatTranscript.Event {
        LampAgentChatTranscript.Event(
            turn: turn, date: Date(timeIntervalSince1970: at),
            kind: kind, role: role, text: text
        )
    }

    private func conversation(
        _ conversationID: UUID, _ turns: [(UUID, Double, String)]
    ) -> LampAgentChatTranscript {
        let events = turns.flatMap { turn, at, question in
            [
                event(turn, at, LampAgentChatTranscript.Event.said, role: .user, text: question),
                event(turn, at + 1, LampAgentChatTranscript.Event.said, role: .assistant, text: "Done."),
            ]
        }
        return LampAgentChatTranscript(
            conversationID: conversationID,
            sessionID: "s1",
            sessionInstallID: "this-mac",
            messages: LampAgentChatTranscript.messages(from: events),
            events: events
        )
    }

    @Test func theFullCopyOnDiskDoesNotPutAnUndoneTurnBack() throws {
        let id = UUID(), first = UUID(), second = UUID()
        let full = conversation(id, [(first, 10, "Tighten the opening"), (second, 20, "Now the ending")])
        let trimmed = try #require(full.trimmed(from: second))

        let merged = LampAgentChatTranscriptMerge.merge(local: trimmed, incoming: full)
        #expect(merged.turns.map(\.question) == ["Tighten the opening"])
        #expect(merged.messages.count == 2)
        // The turn, and the messages that were in it: a copy rewritten
        // without events reads each of those as a turn of its own.
        #expect(merged.removedTurns?.contains(second) == true)
        #expect(merged.removedTurns?.count == 3)
        // The provider's session still holds the turn that was taken out.
        #expect(merged.sessionID == nil)
    }

    @Test func itIsRememberedWhicheverSideTheRecordIsOn() throws {
        let id = UUID(), first = UUID(), second = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 20, "Two")])
        let trimmed = try #require(full.trimmed(from: second))

        // The other device's copy, which has never heard of the undo.
        let merged = LampAgentChatTranscriptMerge.merge(local: full, incoming: trimmed)
        #expect(merged.turns.map(\.question) == ["One"])
        #expect(merged.removedTurns?.contains(second) == true)
    }

    /// A turn asked on another device after the undo is new work, not undone
    /// work: it is kept, and the undone one still goes.
    @Test func aTurnAskedElsewhereSurvivesTheUndo() throws {
        let id = UUID(), first = UUID(), second = UUID(), elsewhere = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 20, "Two")])
        let trimmed = try #require(full.trimmed(from: second))
        var theirs = full
        let added = [
            event(elsewhere, 30, LampAgentChatTranscript.Event.said, role: .user, text: "Three"),
        ]
        theirs.events = (theirs.events ?? []) + added
        theirs.messages += LampAgentChatTranscript.messages(from: added)

        let merged = LampAgentChatTranscriptMerge.merge(local: trimmed, incoming: theirs)
        #expect(merged.turns.map(\.question) == ["One", "Three"])
    }

    @Test func undoingTwiceRemembersBoth() throws {
        let id = UUID(), first = UUID(), second = UUID(), third = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 20, "Two"), (third, 30, "Three")])
        let once = try #require(full.trimmed(from: third))
        let twice = try #require(once.trimmed(from: second))
        #expect(twice.turns.map(\.question) == ["One"])
        #expect(Set(twice.removedTurns ?? []).isSuperset(of: [second, third]))

        let merged = LampAgentChatTranscriptMerge.merge(local: twice, incoming: full)
        #expect(merged.turns.map(\.question) == ["One"])
    }

    /// Written down, so it is still known after a relaunch.
    @Test func theRecordSurvivesBeingWrittenAndRead() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("undo-record-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let id = UUID(), first = UUID(), second = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 20, "Two")])
        let trimmed = try #require(full.trimmed(from: second))
        try LampAgentChatTranscriptStore.save(trimmed, providerID: "claude", in: workspace)
        let loaded = LampAgentChatTranscriptStore.load(providerID: "claude", in: workspace)
        #expect(loaded.removedTurns?.contains(second) == true)
        #expect(loaded.turns.map(\.question) == ["One"])
    }

    /// An undo removes what was agreed, not what the conversation has
    /// grown into since. A turn arriving from another device between the
    /// check and the trim is work nobody put back.
    @Test func onlyTheAgreedTurnsAreTaken() throws {
        let id = UUID(), first = UUID(), second = UUID(), arrived = UUID()
        let checked = conversation(id, [(first, 10, "One"), (second, 20, "Two")])
        // What the host was asked about, and put the writing back for.
        let agreed = [second]

        var grown = checked
        let added = [
            event(arrived, 30, LampAgentChatTranscript.Event.said, role: .user, text: "Three"),
            event(arrived, 31, LampAgentChatTranscript.Event.said, role: .assistant, text: "Done."),
        ]
        grown.events = (grown.events ?? []) + added
        grown.messages += LampAgentChatTranscript.messages(from: added)

        let trimmed = grown.removing(turns: grown.names(of: Set(agreed)))
        #expect(trimmed.turns.map(\.question) == ["One", "Three"])
        #expect(trimmed.removedTurns?.contains(arrived) != true)
    }

    /// A Lamp from before events rewrites the file with the messages and
    /// without what grouped them. Every message then reads as a turn of
    /// its own — so a tombstone naming the question alone took the
    /// question away and left the answer to it.
    @Test func anUndoneAnswerDoesNotComeBackOnItsOwn() throws {
        let id = UUID(), first = UUID(), second = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 20, "Two")])
        let trimmed = try #require(full.trimmed(from: second))

        var stripped = full
        stripped.events = nil

        let merged = LampAgentChatTranscriptMerge.merge(local: trimmed, incoming: stripped)
        #expect(merged.messages.map(\.text) == ["One", "Done."])
        #expect(merged.turns.map(\.question) == ["One"])
    }

    /// An answer written after the undo, on the device that was still
    /// running the turn, is removed **and named** — or a later copy
    /// without events reads it as a turn of its own and keeps it.
    @Test func anAnswerThatArrivesAfterTheUndoIsNamedToo() throws {
        let id = UUID(), turn = UUID()
        let question = conversation(id, [(turn, 10, "One")])
        let undone = try #require(question.trimmed(from: turn))

        // The device that ran it finishes and records the answer.
        var answered = question
        let late = [event(turn, 40, LampAgentChatTranscript.Event.said, role: .assistant, text: "Late.")]
        answered.events = (answered.events ?? []) + late
        answered.messages += LampAgentChatTranscript.messages(from: late)

        let merged = LampAgentChatTranscriptMerge.merge(local: undone, incoming: answered)
        #expect(merged.turns.isEmpty)
        let lateID = try #require(late.first?.id)
        #expect(merged.removedTurns?.contains(lateID) == true, "the late answer is named")

        // And a copy rewritten without events cannot bring it back.
        var stripped = answered
        stripped.events = nil
        let again = LampAgentChatTranscriptMerge.merge(local: merged, incoming: stripped)
        #expect(again.messages.isEmpty)
    }

    /// Undoing a turn is something that happened, so a conversation does
    /// not become *less* recent by having one taken out of it — which
    /// decided, by merge order alone, whether it survived a clear from
    /// another device.
    @Test func anUndoDoesNotMakeAConversationOlder() throws {
        let id = UUID(), first = UUID(), second = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 30, "Two")])
        // The undo happens at 50; the clear on the other device at 20, before
        // it. The undo is the more recent thing to have happened.
        let undone = try #require(
            full.trimmed(from: second, at: Date(timeIntervalSince1970: 50))
        )
        var cleared = conversation(UUID(), [(UUID(), 15, "Fresh")])
        cleared.startedAt = Date(timeIntervalSince1970: 20)

        let oneWay = LampAgentChatTranscriptMerge.merge(
            local: LampAgentChatTranscriptMerge.merge(local: full, incoming: undone),
            incoming: cleared
        )
        let other = LampAgentChatTranscriptMerge.merge(
            local: LampAgentChatTranscriptMerge.merge(local: full, incoming: cleared),
            incoming: undone
        )
        #expect(oneWay.conversationID == other.conversationID, "the same conversation survives either way")
    }

    /// What was undone outlives the conversation that recorded it. A copy
    /// of the old conversation can still arrive from a third device after it
    /// was put away — and beat the replacement on activity, bringing back
    /// the very turns somebody took out.
    @Test func whatWasUndoneSurvivesTheConversationBeingReplaced() throws {
        let id = UUID(), first = UUID(), second = UUID()
        let full = conversation(id, [(first, 10, "One"), (second, 20, "Two")])
        let undone = try #require(
            full.trimmed(from: second, at: Date(timeIntervalSince1970: 25))
        )
        var fresh = conversation(UUID(), [(UUID(), 30, "A fresh start")])
        fresh.startedAt = Date(timeIntervalSince1970: 30)

        // The replacement wins, and carries the record with it.
        let replaced = LampAgentChatTranscriptMerge.merge(local: undone, incoming: fresh)
        #expect(replaced.conversationID == fresh.conversationID)
        #expect(replaced.removedTurns?.contains(second) == true, "the record came across")

        // The third device's untrimmed copy, later again, does not bring the
        // turn back with it.
        var late = full
        let answer = [
            event(second, 40, LampAgentChatTranscript.Event.said, role: .assistant, text: "Late."),
        ]
        late.events = (late.events ?? []) + answer
        late.messages += LampAgentChatTranscript.messages(from: answer)

        let merged = LampAgentChatTranscriptMerge.merge(local: replaced, incoming: late)
        #expect(
            merged.turns.allSatisfy { $0.id != second },
            "an undone turn stays undone, whichever conversation survives"
        )
    }

    /// A conversation that was cleared is a different conversation, and
    /// its own turns are its own: what was undone in the one before names
    /// turns and messages that are not in it.
    ///
    /// This test used to give the new conversation the **same** turn id as
    /// the undone one, and passed because the record was thrown away with
    /// the conversation that held it. Keeping that record is what stops an
    /// undone turn coming back from a third device — and ids are made per
    /// message, so the reuse was the fiction, not the rule.
    @Test func clearingIsNotHeldToAnEarlierUndo() throws {
        let first = UUID(), second = UUID()
        let full = conversation(UUID(), [(first, 10, "One"), (second, 20, "Two")])
        // Undone at 25, and cleared on the other device at 40 — after it, so
        // the clear is what happened last and the one that spreads.
        let trimmed = try #require(
            full.trimmed(from: second, at: Date(timeIntervalSince1970: 25))
        )
        let fresh = conversation(UUID(), [(UUID(), 40, "Asked again")])

        let merged = LampAgentChatTranscriptMerge.merge(local: trimmed, incoming: fresh)
        #expect(merged.conversationID == fresh.conversationID)
        #expect(merged.turns.map(\.question) == ["Asked again"])
        #expect(merged.removedTurns?.contains(second) == true, "and the record came with it")
    }
}
