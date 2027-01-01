import Foundation
import LampModuleKit

/// Where decks live inside a portable backup, a decoded sync archive, and a
/// published sync folder.
///
/// All three use the same relative path, which is what lets a Mac publishing an
/// expanded folder and a Mac publishing a compressed archive feed the same
/// reader on another device. Spelling it once here keeps the two apps from
/// drifting apart on a string.
public enum LampPresentationDeckPortableLayout {
    public static let deckExtension = "lampdeck"
    public static let deletionsFilename = "deleted-decks.json"

    public static var directoryPath: String {
        "\(LampPortableBackupLayout.workspacesDirectory)/\(LampPresentationDeckStore.directoryName)"
    }

    public static var deletionsPath: String {
        "\(directoryPath)/\(deletionsFilename)"
    }

    /// Images live in one flat directory beside the decks, under generated
    /// filenames. Flat rather than per-deck so a sync pull needs a single
    /// listing, and because two decks may legitimately share an image.
    public static var assetsDirectoryPath: String {
        "\(directoryPath)/\(LampPresentationDeckStore.assetsDirectoryName)"
    }

    /// An image file directly inside the assets directory.
    public static func isAssetPath(_ path: String) -> Bool {
        LampSyncFolderLayout.kind(of: path) == .deckAsset
    }

    /// A deck file directly inside the presentations directory. Nested paths are
    /// rejected so a deck can never be read from a subdirectory a future format
    /// version might use for something else.
    public static func isDeckPath(_ path: String) -> Bool {
        LampSyncFolderLayout.kind(of: path) == .deck
    }
}

// MARK: - Whose file it is

/// A deck is the ID written inside its file. Its file's name is made from
/// that ID with some characters replaced and the rest cut off, so two decks
/// can be given one name, and a file can be renamed by hand: a name never
/// says whose file it is. Whatever reads, replaces, removes, dates or
/// publishes a file as a deck's asks here first.
public extension LampPresentationDeckStore {
    /// What a deck's file says it is. Read apart from the slides, so a later
    /// version's deck is known too.
    struct StatedDeck: Decodable, Equatable, Sendable {
        public let id: String
        public let title: String?

        /// What to call it to the person: its title, or its ID without one.
        public var name: String { LampPresentationDeckStore.name(ofDeck: id, titled: title) }

        init(id: String, title: String?) {
            (self.id, self.title) = (id, title)
        }

        private enum CodingKeys: CodingKey { case id, title }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try? container.decode(String.self, forKey: .title)
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            LampExactID.same(lhs.id, rhs.id) && lhs.title == rhs.title
        }
    }

    /// What is in the one file the store keeps a deck in.
    enum HeldFile: Equatable, Sendable {
        case nothing
        /// The deck's own file: it states that ID.
        case own
        /// Another deck, or a file that states no ID, which could be anybody's.
        case another(StatedDeck?)
    }

    /// The ID and title these bytes give themselves, or nil for no ID.
    static func stated(in data: Data) -> StatedDeck? {
        try? JSONDecoder().decode(StatedDeck.self, from: data)
    }

    /// The name one of a deck's kept versions has beside it. It doesn't end as
    /// a deck's does, so no listing takes it for one, in an older Lamp either.
    internal static func keptVersion(_ number: Int, besideDeckAt home: URL) -> URL {
        home.appendingPathExtension(number == 1 ? "kept" : "kept-\(number)")
    }

    internal static func isKeptVersion(_ url: URL) -> Bool {
        let ending = url.pathExtension
        return (ending == "kept" || ending.hasPrefix("kept-"))
            && url.deletingPathExtension().pathExtension.lowercased() == LampPresentationDeckPortableLayout.deckExtension
    }

    /// Whether two files say the same, however each is written: its fields in
    /// another order, or spaced another way. What this version can't read
    /// of a later one's deck counts as well.
    internal static func saysTheSame(_ one: Data, _ other: Data) -> Bool {
        func sorted(_ data: Data) -> Data? {
            guard let object = try? JSONSerialization.jsonObject(with: data),
                  JSONSerialization.isValidJSONObject(object) else { return nil }
            return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
        if one == other { return true }
        guard let one = sorted(one) else { return false }
        return one == sorted(other)
    }

    /// Whether the file at `url`, in the decks folder, is the own file of the
    /// deck it states: the one the store opens when asked for that ID.
    ///
    /// Its name is the one the store gives that ID, or differs from it only
    /// in case where the disk opens the same file by either. A save over
    /// `Talk.lampdeck` keeps that name whatever case the ID is in. A second
    /// name for the file made by hand is no more its own than a copy is.
    internal func isOwn(_ url: URL, stating id: String) -> Bool {
        let own = deckFileURL(for: id)
        if Self.sameName(url.lastPathComponent, own.lastPathComponent) { return true }
        guard Self.sameNameButForCase(url.lastPathComponent, own.lastPathComponent),
              let file = LampExclusivePlacement.FileIdentity(of: url) else { return false }
        return file == LampExclusivePlacement.FileIdentity(of: own)
    }

    /// Whether a deck stating this ID and arriving under this name goes in
    /// its own file here. Case counts only where the disk tells names apart
    /// by it.
    internal func isOwn(arriving filename: String, stating id: String) -> Bool {
        let own = deckFileURL(for: id).lastPathComponent
        return Self.sameName(filename, own) || (Self.sameNameButForCase(filename, own) && ignoresCase)
    }

    /// Both names go through a URL, which spells an accent one way on Apple
    /// whichever way it was written, as the names of listed files are.
    internal static func sameName(_ one: String, _ other: String) -> Bool {
        let folder = URL(fileURLWithPath: "/")
        return LampExactID.same(
            folder.appendingPathComponent(one).lastPathComponent, folder.appendingPathComponent(other).lastPathComponent
        )
    }

    internal static func sameNameButForCase(_ one: String, _ other: String) -> Bool {
        LampExactID.same(LampBookMediaFiles.fileSystemKey(one), LampBookMediaFiles.fileSystemKey(other))
    }

    /// Whether this library's disk opens one file by its name in any case,
    /// asked of the decks folder, or the library's before there is one.
    internal var ignoresCase: Bool {
        for folder in [decksDirectoryURL, rootURL] {
            guard let here = LampExclusivePlacement.FileIdentity(of: folder) else { continue }
            let name = folder.lastPathComponent
            let other = name == name.uppercased() ? name.lowercased() : name.uppercased()
            guard other != name else { continue }
            return here == LampExclusivePlacement.FileIdentity(
                of: folder.deletingLastPathComponent().appendingPathComponent(other)
            )
        }
        return false
    }

    /// Whether the store keeps this ID under itself, unchanged. A path made
    /// from any other ID is some other deck's, or nobody's.
    static func isItsOwnFilename(_ id: String) -> Bool {
        LampExactID.same(storageKey(for: id), id)
    }

    /// What the file kept for this ID holds. A file that is there and cannot
    /// be read throws: it may be another deck's.
    func held(for id: String) throws -> HeldFile {
        do {
            let stated = try statedDeck(at: deckFileURL(for: id), on: trustedDevice(decksDirectoryURL))
            return stated.map { LampExactID.same($0.id, id) } == true ? .own : .another(stated)
        } catch CocoaError.fileReadNoSuchFile {
            return .nothing
        }
    }

    /// What this file says it holds: from the listing's copy of the deck
    /// or what the last read found while the file has not moved since, and
    /// otherwise by reading it.
    internal func statedDeck(at url: URL, on trustedDevice: Int64?) throws -> StatedDeck? {
        let cache = LampPresentationDeckCache.shared
        let revision = try? LampDatabaseFileRevision(url: url)
        if let revision {
            if let held = cache.deck(at: url, revision: revision, on: trustedDevice) {
                return StatedDeck(id: held.id, title: held.title)
            }
            if let held = cache.stated(at: url, revision: revision, on: trustedDevice) { return held }
        }
        let stated = Self.stated(in: try Data(contentsOf: url))
        if let revision, let stated { cache.remember(stated, at: url, revision: revision, on: trustedDevice) }
        return stated
    }

    /// A deck of this ID in a file that is not its own: a copy, or one
    /// renamed by hand.
    internal func strayFile(of id: String) -> (url: URL, stated: StatedDeck)? {
        let trusted = trustedDevice(decksDirectoryURL)
        let files = (try? LampPresentationDeckSync.deckFiles(in: decksDirectoryURL, fileManager: .default)) ?? []
        for url in files.map(\.url).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let stated = try? statedDeck(at: url, on: trusted), LampExactID.same(stated.id, id),
                  !isOwn(url, stating: id) else { continue }
            return (url, stated)
        }
        return nil
    }

    internal static func name(ofDeck id: String, titled title: String?) -> String {
        guard let title, title.contains(where: { !$0.isWhitespace }) else { return id }
        return title
    }

    /// Two decks' names side by side, with their IDs where the names alone
    /// would not say which is which.
    internal static func names(of one: StatedDeck, and other: StatedDeck) -> (String, String) {
        guard one.name == other.name else { return (one.name, other.name) }
        return ("\(one.name) (\(one.id))", "\(other.name) (\(other.id))")
    }
}

/// What a change may do to the one file a deck's name gives, by what that
/// file holds. Another deck's file is refused to every change.
/// (`Verification/SyncMerge.lean`: `deckFileAction`.)
enum LampPresentationDeckFileChange: Equatable, Sendable {
    case save
    /// A deck off a server, and whether the name it came under is its own.
    case install(ownName: Bool)
    case delete
    /// A path deleted elsewhere, which names no deck, and whether the deck
    /// ledger names the one the file states.
    case pathDeletion(ledgerNames: Bool)

    enum Action: String, Sendable {
        /// Already as it was wanted.
        case nothing
        /// Put a file where none is, and only while none is.
        case place
        case replace, remove, refuse
        /// Keep what is there under another name, then put the deck in.
        case setAside
    }

    func action(over held: LampPresentationDeckStore.HeldFile) -> Action {
        switch (self, held) {
        case (.install(ownName: false), _), (_, .another(.some)): .refuse
        case (.save, .nothing), (.install, .nothing): .place
        case (.delete, .nothing), (.pathDeletion, .nothing): .nothing
        // Whatever it was, no deck can be read from it, and the deck being
        // saved is in hand. One off a server may be older than what was
        // lost, so the file is kept. A deletion has no deck to put there.
        case (.save, .another(nil)): .replace
        case (.install, .another(nil)): .setAside
        case (_, .another(nil)): .refuse
        case (.save, .own), (.install, .own): .replace
        case (.delete, .own), (.pathDeletion(ledgerNames: true), .own): .remove
        case (.pathDeletion(ledgerNames: false), .own): .refuse
        }
    }
}

/// What becomes of a deck both this device and the server changed. The later
/// save wins, and the version that loses is kept beside the deck.
/// (`Verification/SyncMerge.lean`: `deckConflict`.)
enum LampPresentationDeckConflict: String, Sendable {
    /// Both say the same, and the server's copy is taken so nothing is sent.
    case none
    /// This device's version goes up, and the server's is kept.
    case sendsOurs
    /// The server's version comes down, and this device's is kept.
    case takesTheirs

    init(sayTheSame: Bool, savedLaterHere: Bool) {
        self = sayTheSame ? .none : savedLaterHere ? .sendsOurs : .takesTheirs
    }
}

/// Records that a deck was deleted, so sync does not resurrect it from a copy
/// that predates the deletion.
///
/// A deck saved after it was deleted elsewhere survives, as the newer change.
public struct LampPresentationDeckDeletionLedger: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var deletedAt: [String: Date]

    public init(formatVersion: Int = Self.currentFormatVersion, deletedAt: [String: Date] = [:]) {
        self.formatVersion = formatVersion
        self.deletedAt = deletedAt
    }

    public var isEmpty: Bool { deletedAt.isEmpty }

    /// Unreadable or future-versioned ledgers decode as empty rather than
    /// throwing: losing a deletion record is recoverable, refusing to sync is
    /// not.
    public static func decoded(from data: Data) -> LampPresentationDeckDeletionLedger {
        readable(data) ?? LampPresentationDeckDeletionLedger()
    }

    /// Nil for a ledger this version cannot read, for a caller that is about
    /// to replace it and would lose what it holds.
    static func readable(_ data: Data) -> LampPresentationDeckDeletionLedger? {
        guard let ledger = try? JSONDecoder().decode(Self.self, from: data),
              ledger.formatVersion == currentFormatVersion else { return nil }
        return ledger
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public mutating func record(_ deckID: String, at date: Date = Date()) {
        deletedAt[deckID] = max(deletedAt[deckID] ?? .distantPast, date)
    }

    public mutating func merge(_ other: LampPresentationDeckDeletionLedger) {
        for (id, date) in other.deletedAt {
            record(id, at: date)
        }
    }

    /// Whether this records a deletion of the deck with exactly this ID,
    /// whenever it was made.
    func names(_ deckID: String) -> Bool {
        deletedAt.index(forKey: deckID).map { LampExactID.same(deletedAt[$0].key, deckID) } ?? false
    }

    /// A deck is deleted only when the deletion is at least as new as the copy
    /// in hand. Equal timestamps favour the deletion, matching folder sync.
    public func deletes(_ deckID: String, modifiedAt: Date) -> Bool {
        guard names(deckID), let deleted = deletedAt[deckID] else { return false }
        return deleted >= modifiedAt
    }
}

/// One stored copy of a deck: the decoded document plus the bytes and
/// modification time the merge decision needs.
public struct LampPresentationDeckRevision: Sendable {
    public let deck: LampPresentationDeck
    public let data: Data
    public let modifiedAt: Date

    public init(deck: LampPresentationDeck, data: Data, modifiedAt: Date) {
        self.deck = deck
        self.data = data
        self.modifiedAt = modifiedAt
    }

    public var id: String { deck.id }
}

/// Decides what a read-only or read-write consumer should do with a set of
/// incoming decks. Both apps share this so iOS and macOS never disagree about
/// which copy of a deck wins.
public enum LampPresentationDeckPortablePull {
    public struct Plan: Sendable {
        /// Decks to write locally, newest copy per ID.
        public let decksToSave: [LampPresentationDeckRevision]
        /// Deck IDs deleted elsewhere since the local copy was saved.
        public let deckIDsToDelete: [String]

        public var isEmpty: Bool { decksToSave.isEmpty && deckIDsToDelete.isEmpty }

        public init(decksToSave: [LampPresentationDeckRevision], deckIDsToDelete: [String]) {
            self.decksToSave = decksToSave
            self.deckIDsToDelete = deckIDsToDelete
        }
    }

    public static func plan(
        incoming: [LampPresentationDeckRevision],
        deletions: LampPresentationDeckDeletionLedger,
        local: [LampPresentationDeckRevision]
    ) -> Plan {
        var resolved: [String: LampPresentationDeckRevision] = [:]
        for revision in local {
            resolved[revision.id] = revision
        }

        var decksToSave: [LampPresentationDeckRevision] = []
        for candidate in incoming.sorted(by: { $0.modifiedAt < $1.modifiedAt }) {
            if deletions.deletes(candidate.id, modifiedAt: candidate.modifiedAt) { continue }
            if let current = resolved[candidate.id] {
                guard LampSyncMerge.shouldReplaceFile(
                    currentData: current.data,
                    currentDate: current.modifiedAt,
                    incomingData: candidate.data,
                    incomingDate: candidate.modifiedAt
                ) else { continue }
            }
            resolved[candidate.id] = candidate
            decksToSave.removeAll { $0.id == candidate.id }
            decksToSave.append(candidate)
        }

        let deckIDsToDelete = resolved.values
            .filter { deletions.deletes($0.id, modifiedAt: $0.modifiedAt) }
            .map(\.id)
            .sorted()

        return Plan(
            decksToSave: decksToSave.filter { !deckIDsToDelete.contains($0.id) },
            deckIDsToDelete: deckIDsToDelete
        )
    }
}

public extension LampPresentationDeck {
    /// Filenames in the assets directory this deck's slides name: pictures,
    /// their videos, and designs' stills (`LampPresentationSlide.assetPaths`).
    var referencedAssetNames: Set<String> {
        Set(
            slides
                .flatMap(\.assetPaths)
                .filter { LampPresentationDeckValidator.isSafeAssetPath($0) }
                .compactMap { LampPath.components($0).last }
        )
    }
}

public extension Collection where Element == LampPresentationDeck {
    /// Every asset these decks still use.
    ///
    /// Assets carry no deletion ledger of their own: an image is kept for as
    /// long as some deck names it, which is what lets sync union-merge them
    /// without a deletion racing a deck that still needs the file.
    var referencedAssetNames: Set<String> {
        reduce(into: Set<String>()) { $0.formUnion($1.referencedAssetNames) }
    }
}

/// One image file travelling with the decks that reference it.
public struct LampPresentationAssetRevision: Sendable {
    /// Filename inside the assets directory.
    public let name: String
    public let data: Data
    public let modifiedAt: Date

    public init(name: String, data: Data, modifiedAt: Date) {
        self.name = name
        self.data = data
        self.modifiedAt = modifiedAt
    }
}

public extension LampSyncArchive {
    /// Deck files carried by a decoded sync archive, skipping any copy this
    /// build cannot validate rather than failing the whole sync.
    func presentationDeckRevisions() -> [LampPresentationDeckRevision] {
        entries.compactMap { entry in
            guard LampPresentationDeckPortableLayout.isDeckPath(entry.path),
                  let deck = try? LampPresentationDeckStore.decode(entry.data)
            else { return nil }
            return LampPresentationDeckRevision(
                deck: deck,
                data: entry.data,
                modifiedAt: entry.modifiedAt
            )
        }
    }

    /// Images carried alongside the decks.
    func presentationAssetRevisions() -> [LampPresentationAssetRevision] {
        entries.compactMap { entry in
            guard LampPresentationDeckPortableLayout.isAssetPath(entry.path) else { return nil }
            return LampPresentationAssetRevision(
                name: LampPath.splitLast(entry.path).name,
                data: entry.data,
                modifiedAt: entry.modifiedAt
            )
        }
    }

    func presentationDeckDeletions() -> LampPresentationDeckDeletionLedger {
        guard let entry = entries.first(where: {
            $0.path == LampPresentationDeckPortableLayout.deletionsPath
        }) else { return LampPresentationDeckDeletionLedger() }
        return LampPresentationDeckDeletionLedger.decoded(from: entry.data)
    }
}
