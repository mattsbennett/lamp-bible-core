import Foundation
import LampModuleKit
import LampTestSupport
import Testing
@testable import LampCore

/// Turning Lamp's own skills off in Settings, or keeping one to writings
/// (`SkillsManagementPlan.md`, core decision 0047).
struct LampSkillChoicesTests {
    private func makeDefaults() -> TemporaryDefaults {
        TemporaryDefaults("lamp-skill-choices-")
    }

    @Test func temporaryDefaultsRemoveTheirPlist() throws {
        let temporary = makeDefaults()
        let defaults = temporary.defaults
        let name = temporary.name
        // Only macOS leaves an empty domain plist in ~/Library/Preferences after removal.
        #if os(macOS)
        let plist = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(name).plist")
        #endif
        // Leave no residue even if the cleanup under test regresses.
        defer {
            defaults.removePersistentDomain(forName: name)
            defaults.synchronize()
            #if os(macOS)
            _ = unlink(plist.path)
            #endif
        }
        defaults.set(true, forKey: "probe")
        try #require(defaults.synchronize())
        #if os(macOS)
        try #require(FileManager.default.fileExists(atPath: plist.path))
        #endif

        temporary.remove()

        #expect(defaults.persistentDomain(forName: name)?["probe"] == nil)
        #if os(macOS)
        #expect(!FileManager.default.fileExists(atPath: plist.path))
        #endif
    }

    /// Each choice travels between devices through the settings codec.
    @Test func everyChoiceKeyIsSyncedAndNoOtherIs() {
        let synced = Set(LampPortableSettingsCodec.syncedKeys.filter { $0.hasPrefix("agent.skills.") })
        #expect(synced == Set(LampSkillChoices.keys))
        #expect(LampSkillChoices.keys.count == 6)
        #expect(LampSkillChoices.keys.contains(LampSkillChoices.readerNamesKey))
        #expect(!LampSkillChoices.keys.contains(LampSkillChoices.readerOffKey("build-lamp-deck")))
        #expect(!LampSkillChoices.keys.contains { $0.contains("import-lamp-writing") })
    }

    /// Back on is written as `false`, never by removing the key: a key a
    /// Mac's settings lack is no news to the others, so a removal would leave
    /// every other Mac with the skill still off.
    @Test func turningASkillBackOnWritesFalse() {
        let temporary = makeDefaults()
        defer { temporary.remove() }
        let defaults = temporary.defaults
        LampSkillChoices.set(.off, for: "sola-scriptura", defaults: defaults)
        #expect(LampSkillChoices.current(defaults: defaults).use(of: "sola-scriptura") == .off)
        LampSkillChoices.set(.writingsOnly, for: "sola-scriptura", defaults: defaults)
        #expect(LampSkillChoices.current(defaults: defaults).use(of: "sola-scriptura") == .writingsOnly)
        LampSkillChoices.set(.writingsAndReaderChats, for: "sola-scriptura", defaults: defaults)
        #expect(LampSkillChoices.current(defaults: defaults) == LampSkillChoices())
        #expect(defaults.object(forKey: LampSkillChoices.offKey("sola-scriptura")) as? Bool == false)
        #expect(defaults.object(forKey: LampSkillChoices.readerOffKey("sola-scriptura")) as? Bool == false)
        let encoded = try? LampPortableSettingsCodec.decode(LampPortableSettingsCodec.encode(from: defaults))
        #expect(encoded?[LampSkillChoices.offKey("sola-scriptura")] as? Bool == false)
    }

    /// The import skill is not the reader's to turn off, and the deck skill,
    /// which no reader chat has, has no reader-chat choice to make.
    @Test func whatCannotBeChosenIsNotWritten() {
        let temporary = makeDefaults()
        defer { temporary.remove() }
        let defaults = temporary.defaults
        LampSkillChoices.set(.off, for: "import-lamp-writing", defaults: defaults)
        LampSkillChoices.set(.writingsOnly, for: "build-lamp-deck", defaults: defaults)
        #expect(defaults.object(forKey: LampSkillChoices.offKey("import-lamp-writing")) == nil)
        #expect(defaults.object(forKey: LampSkillChoices.readerOffKey("build-lamp-deck")) == nil)
        #expect(LampSkillChoices.current(defaults: defaults).use(of: "build-lamp-deck") == .writingsAndReaderChats)
        defaults.set(true, forKey: LampSkillChoices.offKey("import-lamp-writing"))
        #expect(LampSkillChoices.current(defaults: defaults).bundledSkillNames(for: .connectedApp)
            .contains("import-lamp-writing"))
    }

    /// Writings only keeps a skill out of reader chats and nowhere else.
    @Test func writingsOnlyIsAboutReaderChatsAlone() {
        let choices = LampSkillChoices(offInReaderChats: ["sola-scriptura"])
        #expect(!choices.bundledSkillNames(for: .readerChat).contains("sola-scriptura"))
        #expect(choices.bundledSkillNames(for: .writing).contains("sola-scriptura"))
        #expect(choices.bundledSkillNames(for: .connectedApp).contains("sola-scriptura"))
    }

    /// The list is written whole and sorted, an empty one kept as one, and a
    /// bundled name is never put in it.
    @Test func theReaderChatListIsWrittenWhole() {
        let temporary = makeDefaults()
        defer { temporary.remove() }
        let defaults = temporary.defaults
        LampSkillChoices.setInReaderChats(true, yourSkill: "sermon-outline", defaults: defaults)
        LampSkillChoices.setInReaderChats(true, yourSkill: "word-study", defaults: defaults)
        LampSkillChoices.setInReaderChats(true, yourSkill: "sola-scriptura", defaults: defaults)
        #expect(defaults.stringArray(forKey: LampSkillChoices.readerNamesKey) == ["sermon-outline", "word-study"])
        LampSkillChoices.setInReaderChats(false, yourSkill: "sermon-outline", defaults: defaults)
        LampSkillChoices.setInReaderChats(false, yourSkill: "word-study", defaults: defaults)
        #expect(defaults.stringArray(forKey: LampSkillChoices.readerNamesKey) == [])
        #expect(LampSkillChoices.current(defaults: defaults).yourSkillsInReaderChats.isEmpty)
    }
}
