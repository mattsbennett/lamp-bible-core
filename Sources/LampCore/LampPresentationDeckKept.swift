import Foundation
import LampModuleKit

/// Saving a deck over a file another writer may have changed, and the
/// versions kept beside a deck when two were changed apart.
public extension LampPresentationDeckStore {
    /// Saves a deck its writer made from `base`, the version it last read
    /// from the file or wrote there, or nil where it knows of none. A version
    /// put there since, by sync or another window, is kept beside the deck
    /// first. Answers the names those are kept under: none, nearly always.
    ///
    /// Where such a version can't be kept, `otherVersionNotKept` is thrown
    /// and the file stays as it is. The one gap left is on a volume that
    /// can't swap two files, for a version put there in the instant between
    /// the last look and the rename.
    @discardableResult
    func save(_ deck: LampPresentationDeck, madeFrom base: LampPresentationDeck?) throws -> [String] {
        try save(deck, madeFrom: base, moves: .system)
    }

    internal func save(
        _ deck: LampPresentationDeck, madeFrom base: LampPresentationDeck?, moves: LampExclusivePlacement.Moves
    ) throws -> [String] {
        let data = try encoded(deck)
        let home = deckFileURL(for: deck.id)
        try FileManager.default.createDirectory(at: decksDirectoryURL, withIntermediateDirectories: true)
        defer { LampPresentationDeckCache.shared.forget(at: home) }
        var kept: [String] = []
        func keepOther(_ version: URL, _ words: Data) throws {
            let name = try self.keepOther(version, saying: words, of: deck, moves: moves)
            if !kept.contains(name) { kept.append(name) }
        }
        // Again where the file moved between being read and replaced.
        for _ in 0..<5 {
            guard let found = try? LampFileIdentity(regularFileAt: home) else {
                switch try LampExclusivePlacement(stagingFolder: decksDirectoryURL, moves: moves).place(staged: stage(data), at: home) {
                case .placed, .alreadyHere: return kept
                case .leftAlone(.otherBytes): continue
                case .leftAlone(.notAFile): break
                }
                try save(deck)
                return kept
            }
            let held = try Data(contentsOf: home)
            guard let stated = Self.stated(in: held), LampExactID.same(stated.id, deck.id) else {
                // Another deck's file is refused, and a damaged one replaced.
                try save(deck)
                return kept
            }
            if Self.holdsAnotherVersion(held, than: [base, deck]) { try keepOther(home, held) }
            let outcome = try Self.replace(
                found, at: home, with: stage(data), named: Self.name(ofDeck: deck.id, titled: deck.title), moves: moves
            ) { try keepOther($0, Data(contentsOf: $0)) }
            if outcome == .replaced { return kept }
        }
        throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: home.path])
    }

    /// Saves a deck worked out from `read`, the version its writer read from
    /// the file, or nil where there was none, only while the file is still
    /// that one. Says whether it saved. Anything saved there since stays.
    ///
    /// Nearly always that leaves nothing beside the deck. A version put there
    /// in the instant of the save that can't go back is kept there, and
    /// logged, since what this answers can't say it. Where it can't be kept
    /// either, `otherVersionHidden` is thrown.
    func save(_ deck: LampPresentationDeck, onlyOver read: LampPresentationDeck?) throws -> Bool {
        try save(deck, onlyOver: read, moves: .system)
    }

    internal func save(
        _ deck: LampPresentationDeck, onlyOver read: LampPresentationDeck?, moves: LampExclusivePlacement.Moves
    ) throws -> Bool {
        let data = try encoded(deck)
        let home = deckFileURL(for: deck.id)
        defer { LampPresentationDeckCache.shared.forget(at: home) }
        guard let read else {
            try FileManager.default.createDirectory(at: decksDirectoryURL, withIntermediateDirectories: true)
            if case .leftAlone = try LampExclusivePlacement(stagingFolder: decksDirectoryURL, moves: moves)
                .place(staged: stage(data), at: home) { return false }
            return true
        }
        guard let found = try? LampFileIdentity(regularFileAt: home), let held = try? Data(contentsOf: home),
              (try? Self.decodeUnvalidated(held)) == read else { return false }
        return try Self.replace(
            found, at: home, with: stage(data), named: Self.name(ofDeck: deck.id, titled: deck.title), moves: moves
        ) {
            let kept = try keepOther($0, saying: Data(contentsOf: $0), of: deck, moves: moves)
            Self.logKeptVersion("Kept a deck saved twice at the same moment as \(kept)")
        } == .replaced
    }

    @TaskLocal internal static var logKeptVersion: @Sendable (String) -> Void = { NSLog("%@", $0) }

    /// `LampExclusivePlacement.Moves.replace` for a deck's file, `name` being
    /// the deck's to the person. A version left under a hidden name is thrown
    /// as `otherVersionHidden`, which tells them what is in it.
    internal static func replace(
        _ expected: LampFileIdentity, at home: URL, with staged: URL, named name: String,
        moves: LampExclusivePlacement.Moves, displaced: (URL) throws -> Void
    ) throws -> LampExclusivePlacement.Moves.Replacement {
        try naming(name) { try moves.replace(expected, at: home, with: staged, displaced: displaced) }
    }

    private static func naming<T>(_ name: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let left as LampExclusivePlacement.Moves.LeftHidden {
            throw LampPresentationDeckStoreError.otherVersionHidden(
                name, filename: left.file.lastPathComponent, folder: left.file.deletingLastPathComponent().path
            )
        }
    }

    /// Removes a deck's file that a deletion was weighed against, and says
    /// whether it did. Another version saved there since stays, for the
    /// deletion to be weighed against that one. One that can't go back to its
    /// place is kept beside the deck saved there meanwhile.
    ///
    /// `found` is nil where the same words saved again are to go too: a
    /// person deletes what a deck says, but a server's deletion is weighed
    /// by when it was saved.
    internal func remove(
        _ found: LampFileIdentity?, saying words: Data, at home: URL,
        moves: LampExclusivePlacement.Moves = .system, fileManager: FileManager = .default
    ) throws -> Bool {
        let name = Self.stated(in: words)?.name ?? home.lastPathComponent
        return try Self.naming(name) {
            try moves.remove(found, saying: words, at: home, removing: fileManager.removeItem(at:)) { other in
                guard try keep(other, saying: Data(contentsOf: other), besideDeckAt: home, moves: moves) != nil else {
                    throw CocoaError(.fileWriteFileExists)
                }
            }
        } == .removed
    }

    /// Puts a deck that was weighed against `weighed`, or against no deck, in
    /// its own file with the date given, and says whether it did. A version
    /// saved there since stays, for this one to be weighed against that. One
    /// that can't go back to its place is kept beside the deck.
    internal func put(
        _ data: Data, of deck: LampPresentationDeck, dated date: Date, over weighed: (url: URL, identity: LampFileIdentity)?,
        moves: LampExclusivePlacement.Moves = .system, fileManager: FileManager = .default
    ) throws -> Bool {
        func staged() throws -> URL {
            let staged = try stage(data)
            do {
                try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: staged.path)
            } catch {
                try? FileManager.default.removeItem(at: staged)
                throw error
            }
            return staged
        }
        let home = weighed?.url ?? deckFileURL(for: deck.id)
        defer { LampPresentationDeckCache.shared.forget(at: home) }
        guard try refusingAnothersFile(for: deck) != .place else {
            guard weighed == nil else { return false }
            let placement = LampExclusivePlacement(stagingFolder: decksDirectoryURL, moves: moves)
            if case .leftAlone = try placement.place(staged: staged(), at: home) { return false }
            return true
        }
        guard let found = weighed?.identity ?? (try? LampFileIdentity(regularFileAt: home)) else { return false }
        // Only a file no deck can be read from was left out of the weighing.
        if weighed == nil, (try? Self.decode(Data(contentsOf: home))) != nil { return false }
        return try Self.replace(
            found, at: home, with: staged(), named: Self.name(ofDeck: deck.id, titled: deck.title), moves: moves
        ) {
            let kept = try keepOther($0, saying: Data(contentsOf: $0), of: deck, moves: moves)
            Self.logKeptVersion("Kept a deck saved as a backup was restored as \(kept)")
        } == .replaced
    }

    /// A deck's bytes under a hidden name, and not a deck's, as an ordinary
    /// save's are. What puts it in place takes it away again.
    private func stage(_ data: Data) throws -> URL {
        let staged = decksDirectoryURL.appendingPathComponent(".saving-\(UUID().uuidString)")
        do {
            try data.write(to: staged)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return staged
    }

    private func keepOther(
        _ version: URL, saying words: Data, of deck: LampPresentationDeck, moves: LampExclusivePlacement.Moves
    ) throws -> String {
        let home = deckFileURL(for: deck.id), name: String?
        do {
            name = try keep(version, saying: words, besideDeckAt: home, moves: moves)
        } catch {
            throw LampPresentationDeckStoreError.otherVersionNotKept(
                Self.name(ofDeck: deck.id, titled: deck.title), reason: error.localizedDescription
            )
        }
        if let name { return name }
        throw LampPresentationDeckStoreError.otherVersionNotKept(
            Self.name(ofDeck: deck.id, titled: deck.title), reason: "Lamp has kept so many versions beside it that "
                + "there is no room for one more. Move the files whose names start with "
                + "\u{201C}\(Self.keptVersion(1, besideDeckAt: home).lastPathComponent)\u{201D} to another folder."
        )
    }

    /// Whether these bytes hold a version of the deck that is none of those
    /// given. Notes that follow the writing are left out: Lamp works them out
    /// again from it, and saves the deck each time the writing changes. A
    /// deck given is also known by what its file says: a value this Lamp
    /// can't read is remembered on the deck as such, and isn't written.
    /// (`Verification/SyncMerge.lean`: `deckSave`.)
    internal static func holdsAnotherVersion(_ held: Data, than known: [LampPresentationDeck?]) -> Bool {
        guard let deck = try? decodeUnvalidated(held) else { return true }
        func authored(_ deck: LampPresentationDeck) -> LampPresentationDeck {
            guard deck.followsManuscript else { return deck }
            var deck = deck
            for index in deck.slides.indices { deck.slides[index].speakerNotes = "" }
            return deck
        }
        let version = authored(deck)
        return !known.contains { known in
            guard let known else { return false }
            return authored(known) == version
                || (try? decodeUnvalidated(encodedUnvalidated(known))).map(authored) == version
        }
    }

    /// How many versions of one deck are kept beside it. Lamp removes none,
    /// so past this many a conflict waits until the person moves some.
    internal static let mostKept = 1_000

    /// Puts a copy of a deck's version beside the deck, under a name no
    /// listing takes for a deck, and answers that name, or nil where there is
    /// no room for another. A version already kept is not kept again.
    internal func keep(
        _ version: URL, saying words: Data, besideDeckAt home: URL, moves: LampExclusivePlacement.Moves = .system
    ) throws -> String? {
        let placement = LampExclusivePlacement(
            stagingFolder: rootURL.appendingPathComponent(LampSyncLibrarySide.stagingFolderName, isDirectory: true), moves: moves
        )
        for number in 1...Self.mostKept {
            let kept = Self.keptVersion(number, besideDeckAt: home)
            if case .leftAlone = try placement.place(copyOf: version, at: kept),
               !((try? Data(contentsOf: kept)).map { Self.saysTheSame($0, words) } ?? false) { continue }
            return kept.lastPathComponent
        }
        return nil
    }

    /// What to tell the person of versions `save(_:madeFrom:)` kept: `was`
    /// says how the other version came to be there.
    static func keptNotice(of deck: LampPresentationDeck, was: String, keptAs names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let quoted = names.map { "\u{201C}\($0)\u{201D}" }.joined(separator: " and ")
        return "\u{201C}\(name(ofDeck: deck.id, titled: deck.title))\u{201D} \(was) "
            + (names.count == 1 ? "The other version was" : "The other versions were") + " kept beside it, as \(quoted)."
    }
}
