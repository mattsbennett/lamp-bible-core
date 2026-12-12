import Foundation
import LampModuleKit
import Testing
@testable import LampCore

struct LampAgentChatTranscriptTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func message(
        _ role: LampAgentChatTranscript.Role,
        _ text: String,
        at offset: TimeInterval
    ) -> LampAgentChatTranscript.Message {
        LampAgentChatTranscript.Message(role: role, text: text, date: base.addingTimeInterval(offset))
    }

    @Test func transcriptsWrittenBeforeSyncStillLoad() throws {
        // The shape the chat pane wrote before transcripts synced: no
        // conversation identity and no record of which device owns the session.
        let legacy = """
        {
          "messages" : [
            { "date" : 800000000, "id" : "8A6C1D2E-3F40-4A5B-9C6D-7E8F90A1B2C3", "role" : "user", "text" : "Hello" }
          ],
          "sessionID" : "session-1"
        }
        """
        let transcript = try LampAgentChatTranscriptStore.decode(Data(legacy.utf8))

        #expect(transcript.messages.map(\.text) == ["Hello"])
        #expect(transcript.conversationID == nil)
        // Until transcripts synced, a session could only have been made here.
        #expect(transcript.resumableSessionID(forInstall: "any-install") == "session-1")
    }

    @Test func undoingTheOnlyLegacyTurnCountsAsWorkspaceActivity() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let question = message(.user, "Hello", at: 1)
        let legacy = LampAgentChatTranscript(messages: [question])
        let removed = base.addingTimeInterval(2)
        let undone = try #require(legacy.trimmed(from: question.id, at: removed))
        try #require(undone.messages.isEmpty && undone.startedAt == nil)
        try LampAgentChatTranscriptStore.save(undone, providerID: "claude", in: folder)

        let activity = await LampWorkspaceSourceOffload.lastActivity(ofWorkspaceAt: folder, writingSaved: base)
        #expect(activity == removed)
    }

    @Test func onlyTheOwningInstallMayResume() {
        let transcript = LampAgentChatTranscript(sessionID: "session-1", sessionInstallID: "mac-a")

        #expect(transcript.resumableSessionID(forInstall: "mac-a") == "session-1")
        #expect(transcript.resumableSessionID(forInstall: "mac-b") == nil)
    }

    @Test func attributionOnlyFillsAMissingOwner() {
        let unattributed = LampAgentChatTranscript(sessionID: "session-1")
        let owned = LampAgentChatTranscript(sessionID: "session-1", sessionInstallID: "mac-a")
        let sessionless = LampAgentChatTranscript()

        #expect(unattributed.attributingSession(toInstall: "mac-b").sessionInstallID == "mac-b")
        #expect(owned.attributingSession(toInstall: "mac-b").sessionInstallID == "mac-a")
        #expect(sessionless.attributingSession(toInstall: "mac-b").sessionInstallID == nil)
    }

    @Test func transcriptsRoundTrip() throws {
        let transcript = LampAgentChatTranscript(
            conversationID: UUID(),
            startedAt: base,
            sessionID: "session-1",
            sessionInstallID: "mac-a",
            messages: [message(.user, "Hi", at: 1), message(.assistant, "Hello", at: 2)]
        )
        let decoded = try LampAgentChatTranscriptStore.decode(LampAgentChatTranscriptStore.encode(transcript))
        #expect(decoded == transcript)
    }

    @Test func transcriptFilenamesCannotAddressOtherPaths() {
        #expect(LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-claude.json"))
        #expect(LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-openCode.json"))
        #expect(!LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-.json"))
        #expect(!LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-../x.json"))
        #expect(!LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-a/b.json"))
        #expect(!LampAgentChatTranscriptStore.isTranscriptFilename("draft-sync.json"))
        #expect(!LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-claude.md"))
        // A waiting-message queue is never a transcript, by its name.
        #expect(!LampAgentChatTranscriptStore.isTranscriptFilename("native-chat-queue-codex.json"))
    }

    /// The turn's mark survives a save and is not a message: a recap, and a
    /// Lamp from before it, read the conversation as they did.
    @Test func aTurnsMarkIsKeptAndIsNotAMessage() throws {
        let turn = UUID()
        let date = Date(timeIntervalSince1970: 1_000)
        let transcript = LampAgentChatTranscript(
            conversationID: UUID(),
            messages: [.init(id: turn, role: .user, text: "Build it", date: date)],
            events: [
                .init(id: turn, turn: turn, date: date, kind: LampAgentChatTranscript.Event.said, role: .user, text: "Build it"),
                .init(turn: turn, date: date.addingTimeInterval(0.001), kind: LampAgentChatTranscript.Event.fullAccess),
            ]
        )
        let read = try LampAgentChatTranscriptStore.decode(LampAgentChatTranscriptStore.encode(transcript))
        #expect(read.events?.contains { $0.kind == "fullAccess" } == true)
        #expect(LampAgentChatTranscript.messages(from: read.events ?? []).map(\.text) == ["Build it"])
        #expect(read.turns.count == 1)
        #expect(read.turns.first?.question == "Build it")
    }
}

struct LampAgentChatTranscriptMergeTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private let conversation = UUID()

    private func message(_ text: String, at offset: TimeInterval) -> LampAgentChatTranscript.Message {
        LampAgentChatTranscript.Message(role: .user, text: text, date: base.addingTimeInterval(offset))
    }

    @Test func aLongerCopyOfTheConversationWinsWithItsSession() {
        let first = message("one", at: 1)
        let second = message("two", at: 2)
        let local = LampAgentChatTranscript(
            conversationID: conversation,
            sessionID: "a", sessionInstallID: "mac-a",
            messages: [first]
        )
        let incoming = LampAgentChatTranscript(
            conversationID: conversation,
            sessionID: "b", sessionInstallID: "mac-b",
            messages: [first, second]
        )

        #expect(LampAgentChatTranscriptMerge.merge(local: local, incoming: incoming) == incoming)
        #expect(LampAgentChatTranscriptMerge.merge(local: incoming, incoming: local) == incoming)
    }

    @Test func conversationsCarriedOnInTwoPlacesKeepEveryMessage() {
        let shared = message("shared", at: 1)
        let fromA = message("from a", at: 3)
        let fromB = message("from b", at: 2)
        let local = LampAgentChatTranscript(
            conversationID: conversation,
            sessionID: "a", sessionInstallID: "mac-a",
            messages: [shared, fromA]
        )
        let incoming = LampAgentChatTranscript(
            conversationID: conversation,
            sessionID: "b", sessionInstallID: "mac-b",
            messages: [shared, fromB]
        )

        let merged = LampAgentChatTranscriptMerge.merge(local: local, incoming: incoming)
        #expect(merged.messages.map(\.text) == ["shared", "from b", "from a"])
        // Neither provider session has seen the other device's turns.
        #expect(merged.sessionID == nil)
        // Both devices reach the same result.
        #expect(LampAgentChatTranscriptMerge.merge(local: incoming, incoming: local).messages == merged.messages)
    }

    @Test func aClearSpreadsToOtherMacs() {
        let old = LampAgentChatTranscript(
            conversationID: conversation,
            startedAt: base,
            messages: [message("old", at: 1)]
        )
        let cleared = LampAgentChatTranscript(conversationID: UUID(), startedAt: base.addingTimeInterval(10))

        #expect(LampAgentChatTranscriptMerge.merge(local: old, incoming: cleared) == cleared)
        #expect(LampAgentChatTranscriptMerge.merge(local: cleared, incoming: old) == cleared)
    }

    @Test func chattingAfterAClearElsewhereKeepsTheConversation() {
        let continued = LampAgentChatTranscript(
            conversationID: conversation,
            startedAt: base,
            messages: [message("old", at: 1), message("after the clear", at: 20)]
        )
        let cleared = LampAgentChatTranscript(conversationID: UUID(), startedAt: base.addingTimeInterval(10))

        #expect(LampAgentChatTranscriptMerge.merge(local: cleared, incoming: continued) == continued)
    }
}

struct LampInstallIdentityTests {
    @Test func theIdentityIsCreatedOnceAndKept() throws {
        let suite = "lamp-install-identity-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = LampInstallIdentity.current(in: defaults)
        #expect(!first.isEmpty)
        #expect(LampInstallIdentity.current(in: defaults) == first)
    }
}
