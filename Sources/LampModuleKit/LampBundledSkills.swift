import Foundation

/// The canonical study instructions, shared by workspace installation and MCP.
/// Reference files stay on demand rather than being inlined into every prompt.
public enum LampBundledSkills {
    /// The skills that ship with Lamp, by the folder name each has under
    /// `Resources/AgentSkills`, and what each one asks of the surface it is
    /// installed on.
    ///
    /// Written down once, and every rule reads it: a built-in is kept out of
    /// the custom catalog, refused by every editing path, left out of the sync
    /// export, and given to a surface only through `names(for:)`. The settings
    /// codec also reads this table so it syncs the same choices. A skill added
    /// to the resources but missing from this table becomes editable and
    /// syncable, which is how a reader's copy silently diverges from the one
    /// their build ships.
    public static let table: [LampBundledSkill] = [
        LampBundledSkill(
            name: "build-lamp-deck", title: "Build a slide deck",
            writesFiles: true, installsInWorkspace: true, readableOutside: true, canBeTurnedOff: true
        ),
        LampBundledSkill(
            name: "import-lamp-writing", title: "Import writings",
            writesFiles: true, installsInWorkspace: false, readableOutside: true, canBeTurnedOff: false
        ),
        LampBundledSkill(
            name: "original-languages", title: "Read the Hebrew or Greek",
            writesFiles: false, installsInWorkspace: true, readableOutside: true, canBeTurnedOff: true
        ),
        LampBundledSkill(
            name: "sola-scriptura", title: "Audit against scripture alone",
            writesFiles: false, installsInWorkspace: true, readableOutside: true, canBeTurnedOff: true
        ),
    ]

    public static var names: Set<String> { Set(table.map(\.name)) }

    /// The one answer to which of Lamp's skills a surface is given.
    ///
    /// `offEverywhere` is what the reader turned off in Settings, and
    /// `offOnSurface` what they turned off for this surface alone. Off wins:
    /// a skill off in either is not given, and one Lamp needs on
    /// (`canBeTurnedOff == false`) is given whatever either says.
    public static func names(
        for surface: LampSkillSurface,
        offEverywhere: Set<String> = [],
        offOnSurface: Set<String> = []
    ) -> Set<String> {
        let off = offEverywhere.union(offOnSurface)
        return Set(table.lazy.filter { skill in
            skill.belongs(on: surface) && !(skill.canBeTurnedOff && off.contains(skill.name))
        }.map(\.name))
    }

    /// What an app outside Lamp can read with `read_skill`: the study skills,
    /// the writing import's format, and the deck format an import's decks are
    /// built to, which such an app needs and has no workspace to find them in.
    public static var externalSkillNames: Set<String> {
        names(for: .connectedApp)
    }
}

/// Where an agent is given skills.
public enum LampSkillSurface: Sendable, CaseIterable {
    /// A writing's workspace, its chat and its Terminal.
    case writing
    /// A reader chat, which cannot write anything.
    case readerChat
    /// An app outside Lamp reading `read_skill` with no workspace of its own.
    case connectedApp
}

/// One of the skills that ship with Lamp.
public struct LampBundledSkill: Equatable, Sendable {
    public let name: String
    /// What Settings calls it.
    public let title: String
    /// Keeps a skill out of a read-only surface. A reader chat cannot write
    /// anything, and a skill whose steps end in a file is worse there than
    /// no skill at all: the agent follows it and fails at the last step,
    /// having spent the reader's time.
    public let writesFiles: Bool
    /// A separate question from `writesFiles`, because writing a file is not
    /// the same as belonging to a writing. `import-lamp-writing` builds its
    /// bundle outside the library and brings in writings that do not exist
    /// yet, so no one writing's workspace is its home. It is read from the
    /// bundled catalog instead, wherever `read_skill` is offered alongside the
    /// import tools.
    public let installsInWorkspace: Bool
    /// Whether an app outside Lamp may read it with `read_skill`.
    public let readableOutside: Bool
    /// Whether the reader may take it away. `import-lamp-writing` is the
    /// format Add to Library's import is built to, so it stays.
    public let canBeTurnedOff: Bool

    func belongs(on surface: LampSkillSurface) -> Bool {
        switch surface {
        case .writing: installsInWorkspace
        case .readerChat: !writesFiles
        case .connectedApp: readableOutside
        }
    }
}

/// What the reader chose in Settings for Lamp's own skills: off everywhere,
/// or kept to writings and out of reader chats.
///
/// Each choice is its own boolean in the device's settings, which sync per key
/// (`LampPortableSettingsCodec.syncedKeys`). Absent means on, so a device whose
/// build never knew a key changes nothing. Turning a skill back on writes
/// `false` rather than removing the key: a key a device's settings lack is no
/// news to the others, so a removal would never reach them.
///
/// The reader's own skills are off in reader chats until chosen there, and
/// the ones chosen are one list of names (`readerNamesKey`), because their
/// names are the reader's and cannot be listed in core.
public struct LampSkillChoices: Equatable, Sendable {
    public var offEverywhere: Set<String>
    public var offInReaderChats: Set<String>
    /// The reader's own skills a reader chat is given. A writing is given one
    /// only when it is ticked there, whatever this says.
    public var yourSkillsInReaderChats: Set<String>

    public init(
        offEverywhere: Set<String> = [],
        offInReaderChats: Set<String> = [],
        yourSkillsInReaderChats: Set<String> = []
    ) {
        self.offEverywhere = offEverywhere
        self.offInReaderChats = offInReaderChats
        self.yourSkillsInReaderChats = yourSkillsInReaderChats
    }

    public static let readerNamesKey = "agent.skills.readerNames"

    public static func offKey(_ name: String) -> String { "agent.skills.off.\(name)" }
    public static func readerOffKey(_ name: String) -> String { "agent.skills.readerOff.\(name)" }

    /// Every key a choice is kept under: one for each skill that can be
    /// turned off, and a reader-chat one for each that a reader chat is
    /// given at all.
    public static var keys: [String] {
        LampBundledSkills.table.filter(\.canBeTurnedOff).flatMap { skill in
            [offKey(skill.name)] + (skill.belongs(on: .readerChat) ? [readerOffKey(skill.name)] : [])
        } + [readerNamesKey]
    }

    public static func current(defaults: UserDefaults = .standard) -> LampSkillChoices {
        let skills = LampBundledSkills.table.filter(\.canBeTurnedOff)
        return LampSkillChoices(
            offEverywhere: Set(skills.lazy.filter { defaults.bool(forKey: offKey($0.name)) }.map(\.name)),
            offInReaderChats: Set(skills.lazy.filter {
                $0.belongs(on: .readerChat) && defaults.bool(forKey: readerOffKey($0.name))
            }.map(\.name)),
            yourSkillsInReaderChats: Set(defaults.stringArray(forKey: readerNamesKey) ?? [])
        )
    }

    /// The skills a surface is given under these choices.
    public func bundledSkillNames(for surface: LampSkillSurface) -> Set<String> {
        LampBundledSkills.names(
            for: surface,
            offEverywhere: offEverywhere,
            offOnSurface: surface == .readerChat ? offInReaderChats : []
        )
    }

    /// Where a skill is used, as Settings offers it.
    public enum Use: String, CaseIterable, Sendable {
        case writingsAndReaderChats
        case writingsOnly
        case off
    }

    public func use(of name: String) -> Use {
        if offEverywhere.contains(name) { return .off }
        if offInReaderChats.contains(name) { return .writingsOnly }
        return .writingsAndReaderChats
    }

    /// Puts one of the reader's own skills in reader chats or takes it out.
    /// An empty list is written as one, not removed, for the same reason as
    /// `false` is.
    public static func setInReaderChats(
        _ inReaderChats: Bool, yourSkill name: String, defaults: UserDefaults = .standard
    ) {
        guard !LampBundledSkills.names.contains(name) else { return }
        var names = Set(defaults.stringArray(forKey: readerNamesKey) ?? [])
        // Written only when it changes: an empty list written for a skill
        // that was never in it reads as this device's own edit, and would be
        // published over another device's choice.
        let before = names
        if inReaderChats { names.insert(name) } else { names.remove(name) }
        guard names != before else { return }
        defaults.set(names.sorted(), forKey: readerNamesKey)
    }

    /// Writes one skill's choice, each of its keys explicitly.
    public static func set(_ use: Use, for name: String, defaults: UserDefaults = .standard) {
        guard let skill = LampBundledSkills.table.first(where: { $0.name == name }),
              skill.canBeTurnedOff else { return }
        defaults.set(use == .off, forKey: offKey(name))
        if skill.belongs(on: .readerChat) {
            defaults.set(use == .writingsOnly, forKey: readerOffKey(name))
        }
    }
}
