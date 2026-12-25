#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
import LampModuleKit
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// The store can be a client adapter. Carry the lifetime of this item
// through it, and learn the library root where the first copy lands.
enum LampWritingImportHolds {
    @TaskLocal static var item: UUID?
    @TaskLocal static var afterCopy: (@Sendable () async -> Void)?
    private static let lock = NSLock()
    private static var active: [UUID: (root: String, id: String, files: Set<String>, saved: Bool)] = [:]

    /// Name each file before it lands, so an erase that finds it knows it
    /// from the pictures the folder already had.
    static func hold(_ id: String, file: String? = nil, in root: URL) {
        guard let item else { return }
        let key = root.resolvingSymlinksInPath().path
        lock.withLock {
            var files = active[item]?.files ?? []
            if let file { files.insert(file) }
            active[item] = (key, id, files, false)
        }
    }

    @TaskLocal static var afterCommit: (@Sendable () -> Void)?

    /// Run the save that gives held files their row. `write` calls `saved`
    /// inside its transaction. An erase deletes the rows in one of its own,
    /// so by then the hold says whether this row was among them. To a sweep
    /// the files stay held until the commit is over.
    static func savingRow<T>(_ write: (_ saved: () -> Void) throws -> T) rethrows -> T {
        guard let item else { return try write({}) }
        do {
            let result = try write { lock.withLock { active[item]?.saved = true } }
            afterCommit?()
            lock.withLock { if active[item]?.saved == true { active[item] = nil } }
            return result
        } catch {
            lock.withLock { active[item]?.saved = false }
            throw error
        }
    }

    static func release(_ token: UUID) {
        lock.withLock { active[token] = nil }
    }

    static func open(in root: URL) -> Set<String> {
        let key = root.resolvingSymlinksInPath().path
        return lock.withLock { Set(active.values.compactMap { $0.root == key ? $0.id : nil }) }
    }

    /// The files with no row yet, by the filesystem key of their folder.
    static func files(in root: URL) -> [String: Set<String>] {
        let key = root.resolvingSymlinksInPath().path
        return lock.withLock {
            Dictionary(active.values.filter { $0.root == key && !$0.saved }.map {
                (LampBookMediaFiles.fileSystemKey($0.id), $0.files)
            }, uniquingKeysWith: { $0.union($1) })
        }
    }
}

/// An import reads, applies and undoes through the same store. The library
/// offers My Writing alone or all editable writing collections. A client
/// can supply its own store, as the phone does.
///
/// Every requirement is stated by each store; none has a default. A default
/// is an `async` method, and a store's own method of the same name that is
/// not `async`, an actor's above all, loses to it wherever it is called by
/// name with `await`. The Mac's store, calling its library so, was refused
/// every deck by a default meant for the phone.
public protocol LampWritingImportStore {
    /// The person's own writings as they stand.
    func importableWritings() async throws -> [LampDevotional]
    /// What the deletion ledger says of a writing, if anything.
    func writingDeletion(id: String) async throws -> LampPersonalDeletionLedger.Entry?
    /// Why an import must leave a writing alone, if it must: one the store
    /// holds but does not offer, such as the phone's subscription and
    /// bundled writings, which a file with the same id would otherwise
    /// overwrite. Nil lets it through.
    func writingRefusal(id: String) async throws -> String?
    /// Saves a writing exactly as given, its `lastModified` included — but
    /// only if the store's copy is still `current` (nil: it has none),
    /// checked and written in one transaction, so an edit or a sync landing
    /// meanwhile is not overwritten — and records it present at that time,
    /// or now if that is later, in the same transaction. Returns the stored
    /// copy as read back, or nil if it did not save.
    func saveImportedWriting(_ writing: LampDevotional, expecting current: LampDevotional?) async throws -> LampDevotional?
    /// Records writings as present now, so sync keeps them, for a store
    /// whose saves don't. Both apps' do: marked again at the end of an
    /// import, a writing deleted on another device in the meantime came back.
    func recordWritingsPresent(_ ids: [String]) async throws
    /// Deletes a writing an import made, as a deletion sync carries, if the
    /// store's copy is still `current`. Says whether it deleted.
    func deleteImportedWriting(id: String, expecting current: LampDevotional) async throws -> Bool
    /// Copies a picture or recording into a writing's media and returns the
    /// file name it is kept under there.
    func storeImportedMedia(from url: URL, writingID: String) async throws -> String
    /// Removes a file an import put in a writing's media.
    func removeImportedMedia(writingID: String, filename: String) async throws
    /// Whether this store keeps decks. The phone only shows them.
    var supportsDecks: Bool { get }
    func importableDecks() async throws -> [LampPresentationDeck]
    /// Saves a deck, and the pictures it names (by the path each is stored
    /// under), if the store's copy is still `current`. Says whether it saved.
    func saveImportedDeck(
        _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
    ) async throws -> Bool
    /// Deletes a deck an import made, as a deletion sync carries, if the
    /// store's copy is still `current`. Says whether it deleted.
    func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) async throws -> Bool
}

/// What an import changed, kept so it can be undone: each writing and deck
/// as the import left it, and as it was before.
public struct LampWritingImportUndo: Codable, Equatable, Identifiable, Sendable {
    public struct Writing: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        /// The writing as the import left it in the store. One that differs
        /// now in any way was changed since, and is left.
        public var written: String
        /// The writing before the import, or nil for one it made.
        public let previous: String?
        /// Media files the import added to it.
        public let addedMedia: [String]

        public init(id: String, title: String, written: String, previous: String?, addedMedia: [String]) {
            self.id = id
            self.title = title
            self.written = written
            self.previous = previous
            self.addedMedia = addedMedia
        }
    }

    public struct Deck: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let written: LampPresentationDeck
        public let previous: LampPresentationDeck?

        public init(id: String, title: String, written: LampPresentationDeck, previous: LampPresentationDeck?) {
            self.id = id
            self.title = title
            self.written = written
            self.previous = previous
        }
    }

    /// A document or source an import added to a writing's workspace: by
    /// where it landed and the bytes it landed with, which are what an undo
    /// takes back, and nothing else.
    public struct WorkspaceFile: Codable, Equatable, Sendable {
        public let writingID: String
        public let kind: LampWritingImportWorkspaceFile.Kind
        /// A document's name, or a source's path under the context folder,
        /// as the disk spelled it when the file was placed.
        public let name: String
        /// The SHA-256 of the bytes added, as hex.
        public let digest: String
        public let bytes: Int64

        public init(writingID: String, kind: LampWritingImportWorkspaceFile.Kind, name: String, digest: String, bytes: Int64) {
            self.writingID = writingID
            self.kind = kind
            self.name = name
            self.digest = digest
            self.bytes = bytes
        }
    }

    public let id: String
    public let importedAt: Date
    public var writings: [Writing]
    public var decks: [Deck]
    /// The workspace files the import added. Optional, so a record kept
    /// before imports added any still reads.
    public var workspaceFiles: [WorkspaceFile]?

    public init(
        id: String, importedAt: Date, writings: [Writing], decks: [Deck], workspaceFiles: [WorkspaceFile]? = nil
    ) {
        self.id = id
        self.importedAt = importedAt
        self.writings = writings
        self.decks = decks
        self.workspaceFiles = workspaceFiles
    }

    public var isEmpty: Bool { writings.isEmpty && decks.isEmpty && (workspaceFiles ?? []).isEmpty }

    /// This record, told that a later import's undo put writings back as
    /// they were: each that this import left as it was put back stands as
    /// this import's own again, so this one can still be undone after it.
    public func carrying(restored: [String: String]) -> LampWritingImportUndo {
        // The public result uses String keys. Read the exact ID from the
        // payload so a Unicode twin can never take over an earlier undo.
        let byID = Dictionary(restored.values.compactMap { copy in
            LampSyncConflictPayload.devotional(from: copy).map { (LampExactID($0.id), (copy, $0)) }
        }, uniquingKeysWith: { first, _ in first })
        var record = self
        for index in record.writings.indices {
            guard let (copy, now) = byID[LampExactID(record.writings[index].id)],
                  let then = LampSyncConflictPayload.devotional(from: record.writings[index].written),
                  LampWritingImport.sameStoredCopy(now, then, ignoringTime: true) else { continue }
            record.writings[index].written = copy
        }
        return record
    }
}

/// What undoing an import did.
public struct LampWritingImportUndoResult: Equatable, Sendable {
    /// Titles put back as they were, or taken away.
    public let undone: [String]
    /// Titles changed since the import, so left as they are.
    public let kept: [String]
    /// Each writing put back, as now stored, for an earlier import's record
    /// (`LampWritingImportUndo.carrying(restored:)`).
    /// Keys are opaque. Each payload carries its own byte-exact writing ID.
    public let restored: [String: String]
    /// Workspace files taken back, by name.
    public let removedFiles: [String]
    /// Workspace files kept, each in a sentence saying why.
    public let keptFiles: [String]
    /// Workspace files whose taking back failed part way, each in a
    /// sentence: the record should be kept, so the undo can be asked again.
    public let failedFiles: [String]
    /// Workspace files no longer where they were placed, so not taken back.
    public let goneFiles: [String]

    public init(
        undone: [String], kept: [String], restored: [String: String],
        removedFiles: [String] = [], keptFiles: [String] = [], failedFiles: [String] = [],
        goneFiles: [String] = []
    ) {
        self.undone = undone
        self.kept = kept
        self.restored = restored
        self.removedFiles = removedFiles
        self.keptFiles = keptFiles
        self.failedFiles = failedFiles
        self.goneFiles = goneFiles
    }
}

/// One chosen item that could not be imported, and why.
public struct LampWritingImportFailure: Equatable, Sendable {
    public let item: LampWritingImportItem
    public let reason: String
}

public extension LampWritingImport {
    /// What importing these files would do, without writing anything.
    ///
    /// - Parameter workspace: where a writing's documents and sources would
    ///   go, asked what holds each name already.
    /// - Parameter comparingWithLibrary: false checks the files alone, for an
    ///   agent not allowed to read the person's writing: every file reads as
    ///   new, and each item says it was not compared. Lamp compares when it
    ///   shows the import for review.
    static func plan(
        _ files: [LampWritingImportFile],
        in store: some LampWritingImportStore,
        workspace: some LampWritingImportWorkspace,
        comparingWithLibrary: Bool = true
    ) async throws -> LampWritingImportPlan {
        var candidates = files.flatMap(candidates(from:))

        // One row per path: two documents given the same path would share a
        // row's key, and ticking one would import the other.
        let givenKeys = Set(candidates.map(\.key))
        var usedKeys: Set<String> = []
        for index in candidates.indices {
            let key = candidates[index].key
            guard usedKeys.contains(key) else {
                usedKeys.insert(key)
                continue
            }
            var copy = 2
            while usedKeys.contains("\(key)#copy\(copy)") || givenKeys.contains("\(key)#copy\(copy)") {
                copy += 1
            }
            candidates[index].key = "\(key)#copy\(copy)"
            usedKeys.insert(candidates[index].key)
            candidates[index].errors.append("Another file has the same path, \(candidates[index].path); only the first is imported.")
        }

        let existing = comparingWithLibrary ? Dictionary(
            try await store.importableWritings().map { (LampExactID($0.id), $0) },
            uniquingKeysWith: { first, _ in first }
        ) : [:]

        // A derived id finds the writing an earlier import made from a
        // longer or shorter path. A path is not proof it is the same file —
        // another folder may hold one of the same name — so a match is only
        // offered, and a file that would change it waits to be ticked. No
        // match is taken where more than one earlier writing would do, where
        // another file here would find the same one, or where another file
        // here already has that id.
        let importable = candidates.indices.filter {
            candidates[$0].errors.isEmpty && candidates[$0].writing != nil
        }
        let namedIDs = Set(importable.map { LampExactID(candidates[$0].writingID) })
        var found: [Int: (id: String, path: String)] = [:]
        for index in importable where candidates[index].idDerived {
            let candidate = candidates[index]
            guard existing[LampExactID(candidate.writingID)] == nil else { continue }
            let matches = earlierPaths(of: candidate.path, ancestry: candidate.ancestry)
                .map { (id: derivedID(path: $0 + candidate.identitySuffix), path: $0) }
                .filter { existing[LampExactID($0.id)] != nil && !namedIDs.contains(LampExactID($0.id)) }
            if matches.count == 1 {
                found[index] = matches[0]
            } else if matches.count > 1 {
                candidates[index].warnings.append("More than one writing imported before could be this file (from \(matches.map(\.path).joined(separator: ", "))), so it is imported as new.")
            }
        }
        let claims = Dictionary(grouping: found.values.map(\.id), by: LampExactID.init).mapValues(\.count)
        var matched: Set<String> = []
        for (index, match) in found where claims[LampExactID(match.id)] == 1 {
            candidates[index].writingID = match.id
            candidates[index].writing = candidates[index].writing?.withID(match.id)
            candidates[index].normalized.append("Matched the writing imported before from \(match.path).")
            matched.insert(candidates[index].key)
        }

        var idCounts: [LampExactID: Int] = [:]
        for candidate in candidates where candidate.errors.isEmpty {
            idCounts[LampExactID(candidate.writingID), default: 0] += 1
        }
        for index in candidates.indices where (idCounts[LampExactID(candidates[index].writingID)] ?? 0) > 1
            && candidates[index].errors.isEmpty {
            let others = candidates.filter {
                LampExactID.same($0.writingID, candidates[index].writingID) && $0.key != candidates[index].key
            }.map(\.path)
            candidates[index].errors.append("Another file has the same id (\(others.joined(separator: ", "))).")
        }

        for index in candidates.indices where candidates[index].errors.isEmpty && candidates[index].writing != nil {
            if let reason = try await store.writingRefusal(id: candidates[index].writingID) {
                candidates[index].errors.append(reason)
            }
        }

        // Ids settled, the pictures are named, and links between writings
        // made.
        for index in candidates.indices where candidates[index].errors.isEmpty {
            nameMedia(&candidates[index])
        }
        linkWritings(&candidates, existing: Set(existing.keys))

        let existingDecks = comparingWithLibrary && store.supportsDecks
            ? Dictionary(try await store.importableDecks().map { (LampExactID($0.id), $0) }, uniquingKeysWith: { first, _ in first })
            : [:]

        // How the library already spells each kind and series, so a file
        // spelling one another way is told: both are kept as written, and a
        // second spelling shows in some places and not others. Compared as
        // text is shown, so two encodings of one spelling are no difference.
        let kindsHeld = LampWritingCategory.spellingsHeld(existing.values.map(\.category))
        let seriesHeld = LampWritingSeries.spellingsHeld(existing.values.map(\.seriesName))

        var items: [LampWritingImportItem] = []
        var writings: [String: LampDevotional] = [:]
        var locals: [String: LampDevotional] = [:]
        var restored: Set<String> = []
        var media: [String: [LampWritingImportMedia]] = [:]
        var links: [String: [LampExactID: [Int: String]]] = [:]
        var decks: [String: LampWritingImportPlan.PlannedDeck] = [:]
        var deckIDs: [LampExactID: String] = [:]
        var workspaceFiles: [String: [LampWritingImportWorkspaceFile]] = [:]
        for candidate in candidates {
            var warnings = candidate.warnings
            var action = LampWritingImportItem.Action.rejected
            var changes: [String] = []
            var libraryModified: Date?
            if candidate.errors.isEmpty, let writing = candidate.writing {
                // When the file was last changed, if anything says: its front
                // matter, else its own save time. A document handed in with
                // neither is dated when it is imported.
                let incoming = writing.lastModified.map { Int($0.timeIntervalSince1970) }
                if let local = existing[LampExactID(writing.id)] {
                    locals[candidate.key] = local
                    libraryModified = local.lastModified
                    changes = asWritten(local).differingAuthoredFields(from: writing)
                    if changes.isEmpty {
                        action = .unchanged
                    } else if matched.contains(candidate.key) {
                        action = .conflict
                        warnings.append("Found by its path from an earlier import; tick it if it is the same writing.")
                    } else if incoming == nil {
                        // Nothing says the file is newer, so it must not
                        // overwrite an edit made in Lamp without being chosen.
                        action = .conflict
                        warnings.append("The file does not say when it was last changed, so Lamp cannot tell which copy is newer.")
                    } else {
                        let decision = LampSyncMerge.decide(
                            localModified: local.lastModified.map { Int($0.timeIntervalSince1970) },
                            incomingModified: incoming,
                            sameContent: false
                        )
                        action = decision == .incoming ? .update : .conflict
                    }
                } else if !comparingWithLibrary {
                    action = .create
                    warnings.append("Not compared with the library: personal content is closed to agents. Lamp compares it when it shows the import for review.")
                } else {
                    action = .create
                    if try await store.writingDeletion(id: writing.id)?.isDeleted(itemModified: incoming) == true {
                        restored.insert(candidate.key)
                        warnings.append("This writing was deleted from Lamp; importing it brings it back.")
                    }
                }
                if let kind = LampWritingCategory.canonical(writing.category),
                   let held = LampWritingCategory.foldedKey(kind).flatMap({ kindsHeld[$0] }),
                   held != kind {
                    warnings.append("Your writing in Lamp spells this kind \u{201C}\(held)\u{201D}; this file\u{2019}s \u{201C}\(kind)\u{201D} is kept as written.")
                }
                if let series = LampWritingSeries.name(writing.seriesName),
                   let held = LampWritingSeries.foldedKey(series).flatMap({ seriesHeld[$0] }),
                   held != series {
                    warnings.append("Your writing in Lamp spells this series \u{201C}\(held)\u{201D}; this file\u{2019}s \u{201C}\(series)\u{201D} is kept as written.")
                }
                writings[candidate.key] = writing
                media[candidate.key] = candidate.media
                links[candidate.key] = candidate.links
            }
            items.append(LampWritingImportItem(
                id: candidate.key,
                path: candidate.path,
                writingID: candidate.writingID,
                idDerived: candidate.idDerived,
                title: candidate.title,
                action: action,
                changes: changes,
                errors: candidate.errors,
                warnings: warnings,
                normalized: candidate.normalized,
                libraryModified: libraryModified
            ))

            if let deckFile = candidate.deck {
                var planned = planDeck(
                    deckFile, for: candidate, writingAction: action,
                    store: store, existing: existingDecks
                )
                // Two decks with one id would each overwrite the other.
                if let deck = planned.deck {
                    if let other = deckIDs[LampExactID(deck.id)] {
                        planned.item = planned.item.rejecting("Another deck has the same id (\(other)).")
                        planned.deck = nil
                    } else {
                        deckIDs[LampExactID(deck.id)] = deckFile.path
                    }
                }
                items.append(planned.item)
                if let deck = planned.deck {
                    decks[planned.item.id] = .init(
                        deck: deck, assets: planned.assets, fingerprints: planned.fingerprints,
                        local: existingDecks[LampExactID(deck.id)]
                    )
                }
            }

            if let found = candidate.workspace, !found.isEmpty {
                let planned = try await planWorkspace(
                    found, for: candidate, writingAction: action, workspace: workspace,
                    comparingWithLibrary: comparingWithLibrary
                )
                items.append(planned.item)
                if !planned.files.isEmpty { workspaceFiles[planned.item.id] = planned.files }
            }
        }
        return LampWritingImportPlan(
            items: items, writings: writings, locals: locals, restored: restored,
            media: media, decks: decks, workspaceFiles: workspaceFiles, links: links
        )
    }

    /// What a workspace row's id adds to its writing's row id.
    static let workspaceRowSuffix = "#workspace"

    /// A writing's documents and sources, as one row beside it. Each file
    /// is read once here, with no link followed, for the digest that apply
    /// and undo hold it to; then the workspace is asked what holds its
    /// name. Never `update` or `conflict`: a name already held is left
    /// alone, and said.
    private static func planWorkspace(
        _ found: LampWritingImportWorkspaceFiles,
        for candidate: Candidate,
        writingAction: LampWritingImportItem.Action,
        workspace: some LampWritingImportWorkspace,
        comparingWithLibrary: Bool
    ) async throws -> (item: LampWritingImportItem, files: [LampWritingImportWorkspaceFile]) {
        typealias File = LampWritingImportWorkspaceSummary.File
        var errors: [String] = []
        var warnings: [String] = []
        if let refusal = workspace.workspaceRefusal {
            errors.append(refusal)
        } else if candidate.workspaceInSeveral {
            errors.append("This file holds several writings, so the documents and sources named for it belong to none of them. Give each writing a file of its own.")
        } else if writingAction == .rejected {
            errors.append("Its writing cannot be imported, so neither can its documents and sources.")
        } else if let over = found.overLimit {
            errors.append(over)
        }

        var rows: [File] = []
        var toAdd: [LampWritingImportWorkspaceFile] = []
        // Those already there, read too: apply asks again of each, and
        // reports what is true then, not what the plan saw.
        var there: [LampWritingImportWorkspaceFile] = []
        if errors.isEmpty {
            // Two files of this import landing on one name: the second is
            // left out, as a name already held would be.
            var landed: Set<String> = []
            for var file in found.files {
                func row(_ plan: File.Plan, _ reason: String?) -> File {
                    File(kind: file.kind, path: file.path, name: file.name, bytes: file.bytes, plan: plan, reason: reason)
                }
                if file.isTooLarge {
                    rows.append(row(.tooLarge, "Larger than \(LampWritingImportWorkspaceFiles.size(file.byteLimit)), so it is not added."))
                    continue
                }
                let key = "\(file.kind.rawValue)\u{0}" + file.name.precomposedStringWithCanonicalMapping.lowercased()
                guard !landed.contains(key) else {
                    rows.append(row(.nameTaken, "Another file of this import lands at the same name, \(file.name); only the first is added."))
                    continue
                }
                do {
                    if file.kind == .document {
                        let data = try file.readContents()
                        guard LampWritingDocumentText(opening: data) != nil else {
                            rows.append(row(.unreadable, "A document must be UTF-8 text without null characters. Name it under sources to keep it for reference."))
                            continue
                        }
                        file.digest = fingerprint(data)
                        file.bytes = Int64(data.count)
                    } else {
                        let read = try file.readDigest()
                        file.digest = read.digest
                        file.bytes = read.bytes
                    }
                } catch LampWritingImportWorkspaceFiles.ReadError.tooLarge {
                    rows.append(row(.tooLarge, "Larger than \(LampWritingImportWorkspaceFiles.size(file.byteLimit)), so it is not added."))
                    continue
                } catch {
                    rows.append(row(.unreadable, error.localizedDescription))
                    continue
                }
                // Reserved only once read: a file that cannot be added keeps
                // no name from another that can.
                landed.insert(key)
                guard comparingWithLibrary else {
                    rows.append(row(.add, nil))
                    toAdd.append(file)
                    continue
                }
                switch try await workspace.workspaceState(of: file, writingID: candidate.writingID) {
                case .free:
                    rows.append(row(.add, nil))
                    toAdd.append(file)
                case .sameBytes:
                    rows.append(row(.alreadyThere, "The writing\u{2019}s workspace has this file with the same bytes."))
                    there.append(file)
                case .taken(let reason):
                    rows.append(row(.nameTaken, reason))
                }
            }
            // The total again, from the sizes as read: a file grown since
            // it was found, within its own limit, could carry it past.
            let total = rows.filter { $0.kind == .source && [.add, .alreadyThere, .nameTaken].contains($0.plan) }
                .reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
            if total > found.limits.totalSourceBytes {
                errors.append("The sources named for this writing come to \(LampWritingImportWorkspaceFiles.size(total)), more than \(LampWritingImportWorkspaceFiles.size(found.limits.totalSourceBytes)) in all. Lamp adds none of them rather than choose; name fewer.")
            }
            if !comparingWithLibrary, !toAdd.isEmpty {
                warnings.append("Not compared with the writing\u{2019}s workspace: personal content is closed to agents. Lamp compares it when it shows the import for review.")
            }
        } else {
            // Refused whole: each file listed, none read.
            let reason = "Not added: " + errors.joined(separator: " ")
            rows = found.files.map {
                File(kind: $0.kind, path: $0.path, name: $0.name, bytes: $0.bytes, plan: .skipped, reason: reason)
            }
        }
        rows += found.skipped.map {
            File(kind: $0.kind, path: $0.path, name: nil, bytes: nil, plan: $0.unreadable == true ? .unreadable : .skipped, reason: $0.reason)
        }

        let action: LampWritingImportItem.Action
        if !errors.isEmpty {
            action = .rejected
        } else if !toAdd.isEmpty {
            action = .create
        } else if rows.contains(where: { $0.plan == .alreadyThere })
                    && !rows.contains(where: { [.nameTaken, .tooLarge, .unreadable].contains($0.plan) }) {
            action = .unchanged
        } else {
            action = .rejected
            errors.append("None of the documents and sources named for this writing can be added; each file says why.")
        }
        let item = LampWritingImportItem(
            id: candidate.key + workspaceRowSuffix,
            kind: .workspace,
            path: candidate.path,
            writingID: candidate.writingID,
            idDerived: candidate.idDerived,
            title: candidate.title,
            action: action,
            changes: [],
            errors: errors,
            warnings: warnings,
            normalized: [],
            libraryModified: nil,
            workspace: LampWritingImportWorkspaceSummary(files: rows)
        )
        return (item, action == .create ? toAdd + there : action == .unchanged ? there : [])
    }

    /// A deck delivered beside a writing, as its own row. Its pictures are
    /// stored under names of their own — the deck's id and the picture's
    /// bytes — so a picture of the same name another deck shows is never
    /// overwritten, and a replaced picture is a new file an undo can step
    /// back from.
    private static func planDeck(
        _ file: LampWritingImportDeckFile,
        for candidate: Candidate,
        writingAction: LampWritingImportItem.Action,
        store: some LampWritingImportStore,
        existing: [LampExactID: LampPresentationDeck]
    ) -> (item: LampWritingImportItem, deck: LampPresentationDeck?, assets: [String: URL], fingerprints: [String: String]) {
        var errors: [String] = []
        var warnings: [String] = []
        var summary: LampWritingImportDeckSummary?
        var title = (file.path as NSString).lastPathComponent
        var action = LampWritingImportItem.Action.rejected
        var planned: LampPresentationDeck?
        var assets: [String: URL] = [:]
        var assetFingerprints: [String: String] = [:]
        if !store.supportsDecks {
            errors.append("Decks are imported on the Mac.")
            // Its slides still counted for the row, from the file as given,
            // as they are below for a deck whose writing is rejected.
            summary = (try? LampPresentationDeckStore.decodeUnvalidated(file.data)).map(deckSummary)
        } else if writingAction == .rejected {
            errors.append("Its writing cannot be imported, so neither can its deck.")
            summary = (try? LampPresentationDeckStore.decodeUnvalidated(file.data)).map(deckSummary)
        } else {
            do {
                var deck = try LampPresentationDeckStore.decodeUnvalidated(file.data)
                title = deck.title
                // The deck belongs to the writing it was delivered beside,
                // whatever its file said.
                deck.source = LampPresentationSource(kind: .writing, id: candidate.writingID)
                var renamed: [String: String] = [:]
                var missing: [String] = []
                for path in Set(deck.slides.flatMap(\.assetPaths)).sorted() {
                    guard LampPresentationDeckValidator.isSafeAssetPath(path) else { continue }
                    guard let directory = file.assetsDirectory,
                          isFile(directory.appendingPathComponent(path), inside: directory),
                          let bytes = try? Data(contentsOf: directory.appendingPathComponent(path)) else {
                        missing.append(path)
                        continue
                    }
                    let fingerprint = Self.fingerprint(bytes)
                    // Flat in Assets, as sync and the asset merge need, and
                    // safe whatever characters the deck's id has.
                    let owner = Self.fingerprint(Data(deck.id.utf8)).prefix(12)
                    let original = ((path as NSString).lastPathComponent)
                        .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
                    let name = "\(LampPresentationDeckStore.assetsDirectoryName)/\(owner)-\(fingerprint.prefix(12))-\(original)"
                    renamed[path] = name
                    assets[name] = directory.appendingPathComponent(path)
                    assetFingerprints[name] = fingerprint
                }
                for slide in deck.slides.indices {
                    for block in deck.slides[slide].blocks.indices {
                        if let path = deck.slides[slide].blocks[block].assetPath, let name = renamed[path] {
                            deck.slides[slide].blocks[block].assetPath = name
                        }
                        if let path = deck.slides[slide].blocks[block].video, let name = renamed[path] {
                            deck.slides[slide].blocks[block].video = name
                        }
                        if let path = deck.slides[slide].blocks[block].clip?.assetPath, let name = renamed[path] {
                            deck.slides[slide].blocks[block].clip?.source = name
                        }
                    }
                    // A design's still, stored under its new name as a
                    // block's picture is (record 0125).
                    if let path = deck.slides[slide].design?.drawnStill, let name = renamed[path] {
                        deck.slides[slide].design?.still = name
                    }
                }
                // The validator's warnings as well as its errors: a deck
                // that imports can still lose what the source showed.
                for issue in LampPresentationDeckValidator.validate(deck) {
                    let line = "\(issue.path): \(issue.message)"
                    if issue.severity == .error { errors.append(line) } else { warnings.append(line) }
                }
                let counted = deckSummary(deck)
                summary = counted
                if let note = pictureOnlyWarning(counted) { warnings.append(note) }
                if !missing.isEmpty {
                    errors.append("The deck's pictures are not beside it: \(missing.joined(separator: ", ")).")
                }
                if errors.isEmpty {
                    planned = deck
                    if let local = existing[LampExactID(deck.id)] {
                        // Edited in Slide Studio or not, only the person can
                        // say the file's copy should replace it.
                        action = local == deck ? .unchanged : .conflict
                    } else {
                        action = .create
                    }
                }
            } catch {
                errors.append("The deck is not a Lamp deck: \(describe(error)).")
            }
        }
        return (LampWritingImportItem(
            id: candidate.key + deckRowSuffix,
            kind: .deck,
            path: file.path,
            writingID: candidate.writingID,
            idDerived: candidate.idDerived,
            title: title,
            action: action,
            changes: action == .conflict ? ["deck"] : [],
            errors: errors,
            warnings: warnings,
            normalized: [],
            libraryModified: nil,
            deck: summary
        ), planned, planned == nil ? [:] : assets, assetFingerprints)
    }

    /// A deck's slides counted: how many, how many hidden, the files they
    /// name, and which show a picture and no words.
    static func deckSummary(_ deck: LampPresentationDeck) -> LampWritingImportDeckSummary {
        LampWritingImportDeckSummary(
            id: deck.id,
            slides: deck.slides.count,
            hiddenSlides: deck.slides.filter(\.isHidden).count,
            pictures: Set(deck.slides.flatMap(\.assetPaths)).count,
            pictureOnlySlides: deck.slides.indices.filter { showsPictureOnly(deck.slides[$0]) }.map { $0 + 1 }
        )
    }

    /// A slide with a picture on it, its design's still among them, and no
    /// words it draws: no block with text but a picture's that its layout
    /// or frames draw, and no chart. Words the slide holds but does not draw
    /// are not on it to read. Asked of an imported deck only. A photograph
    /// on a slide of its own is a fine slide in Slide Studio; a deck made
    /// all of them is likely pictures of slides, which is what an import
    /// should catch.
    static func showsPictureOnly(_ slide: LampPresentationSlide) -> Bool {
        guard !slide.assetPaths.isEmpty else { return false }
        let plan = slide.plan
        let undrawn = Set((slide.composedPlan(over: plan)?.ignored ?? plan.ignored).map(\.id))
        return !slide.blocks.contains { block in
            !undrawn.contains(block.id) && (block.kind == .chart
                || (block.kind != .image && !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }

    /// The deck row's warning when slides show a picture and no words, said
    /// more strongly when they are most of the deck.
    static func pictureOnlyWarning(_ summary: LampWritingImportDeckSummary) -> String? {
        let numbers = summary.pictureOnlySlides
        guard !numbers.isEmpty else { return nil }
        if numbers.count * 2 > summary.slides {
            let which = numbers.count == summary.slides
                ? "Every slide shows" : "\(numbers.count) of \(summary.slides) slides show"
            return "\(which) a picture and no words, so this deck may be pictures of its slides, whose words cannot be edited, re-themed or read aloud in Lamp."
        }
        if numbers.count == 1 {
            return "Slide \(numbers[0]) shows a picture and no words. If the picture holds the slide\u{2019}s words, they cannot be edited, re-themed or read aloud in Lamp."
        }
        let shown = numbers.prefix(8).map(String.init)
        let list = numbers.count > shown.count
            ? shown.joined(separator: ", ") + " and \(numbers.count - shown.count) more"
            : shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        return "Slides \(list) show a picture and no words. If the pictures hold the slides\u{2019} words, those words cannot be edited, re-themed or read aloud in Lamp."
    }

    /// The SHA-256 of some bytes, as hex: what names a picture by what it
    /// is, and what tells whether it is still that picture.
    static func fingerprint(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// What is wrong with a deck's JSON, by where it is wrong, so whoever
    /// wrote it can find it: Foundation's own words say only that something
    /// is missing.
    static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return error.localizedDescription }
        func path(_ context: DecodingError.Context, _ key: CodingKey? = nil) -> String {
            let keys = context.codingPath + (key.map { [$0] } ?? [])
            let written = keys.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            return written.hasPrefix(".") ? String(written.dropFirst()) : written
        }
        switch decoding {
        case .keyNotFound(let key, let context): return "it has no \(path(context, key))"
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "\(path(context)) is not what a deck holds there"
        case .dataCorrupted(let context):
            return context.codingPath.isEmpty ? "it is not JSON" : "\(path(context)) cannot be read"
        @unknown default: return error.localizedDescription
        }
    }

    /// A regular file, inside `folder` once links are followed.
    private static func isFile(_ url: URL, inside folder: URL) -> Bool {
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        return resolved.path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
            && (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

    /// Links between files of the same import become links between their
    /// writings, and so does a link to a file an earlier import brought in,
    /// found by the id its path gives. A link to anything else stays as
    /// written and is warned about.
    internal static func linkWritings(_ candidates: inout [Candidate], existing: Set<LampExactID>) {
        var byPath: [String: LampExactID] = [:]
        for candidate in candidates where candidate.errors.isEmpty && candidate.writing != nil {
            let path = candidate.path.precomposedStringWithCanonicalMapping.lowercased()
            if byPath[path] == nil { byPath[path] = LampExactID(candidate.writingID) }
        }
        for index in candidates.indices {
            guard let writing = candidates[index].writing else { continue }
            var unresolved: [String] = []
            var made: [LampExactID: [Int: String]] = [:]
            var seen: [LampExactID: Int] = [:]
            let candidate = candidates[index]
            let content = rewritingLinks(in: writing.content) { isImage, _, target in
                // A link the writer wrote to a writing counts in the places,
                // so putting links back never takes one of theirs.
                if let id = writingID(inLink: target) {
                    seen[LampExactID(id), default: 0] += 1
                    return nil
                }
                guard !isImage, isRelativeLink(target) else { return nil }
                let file = target.split(separator: "#", maxSplits: 1).first.map(String.init) ?? target
                guard ["md", "markdown"].contains((file as NSString).pathExtension.lowercased()) else {
                    return nil
                }
                let resolved = resolve(file, from: candidate.path)
                let earlier = ([resolved] + earlierPaths(of: resolved, ancestry: candidate.ancestry))
                    .map { derivedID(path: $0) }
                    .first { existing.contains(LampExactID($0)) }
                guard let id = byPath[resolved.precomposedStringWithCanonicalMapping.lowercased()]?.string ?? earlier else {
                    if !unresolved.contains(target) { unresolved.append(target) }
                    return nil
                }
                made[LampExactID(id), default: [:]][seen[LampExactID(id), default: 0]] = target
                seen[LampExactID(id), default: 0] += 1
                return LampApplicationLink.writingURL(id: id).absoluteString
            }
            candidates[index].links = made
            if content != writing.content {
                candidates[index].writing = writing.withContent(content)
                candidates[index].normalized.append("Links to other writings of this import open them in Lamp.")
            }
            if !unresolved.isEmpty {
                candidates[index].warnings.append("Links to files not in this import will not open in Lamp: \(unresolved.prefix(5).joined(separator: ", "))\(unresolved.count > 5 ? ", and \(unresolved.count - 5) more" : "").")
            }
        }
    }

    /// A private copy of a file, made only if its bytes are still those the
    /// plan named: what is checked is then what is stored, whatever happens
    /// to the file meanwhile. The copy keeps the file's name, in a folder of
    /// its own, for the caller to remove.
    static func stage(_ url: URL, fingerprint expected: String) throws -> URL {
        guard let bytes = try? Data(contentsOf: url), fingerprint(bytes) == expected else {
            throw LampLibraryError.invalidPersonalContent(
                "\(url.lastPathComponent) changed after the plan, or can no longer be read."
            )
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-writing-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try bytes.write(to: copy)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return copy
    }

    /// The text with each link the import made to a writing not in
    /// `available` put back as the file wrote it, walking the links as the
    /// plan did, so code is left alone and each link gets its own target.
    static func restoringLinks(
        in content: String, made: [String: [Int: String]], available: Set<String>
    ) -> String {
        restoringLinks(
            in: content, made: Dictionary(uniqueKeysWithValues: made.map { (LampExactID($0.key), $0.value) }),
            available: Set(available.map(LampExactID.init))
        )
    }

    private static func restoringLinks(
        in content: String, made: [LampExactID: [Int: String]], available: Set<LampExactID>
    ) -> String {
        let missing = made.filter { !available.contains($0.key) }
        guard !missing.isEmpty else { return content }
        var seen: [LampExactID: Int] = [:]
        return rewritingLinks(in: content) { _, _, target in
            guard let id = writingID(inLink: target) else { return nil }
            defer { seen[LampExactID(id), default: 0] += 1 }
            return missing[LampExactID(id)]?[seen[LampExactID(id), default: 0]]
        }
    }

    /// The writing a `lampbible://writing/<id>` link names.
    static func writingID(inLink target: String) -> String? {
        guard let url = URL(string: target), case .writing(let id)? = LampApplicationLink(url: url) else {
            return nil
        }
        return id
    }

    /// A writing as its Markdown reads, for comparing with a file. One made
    /// on the phone is kept as blocks, with only their plain text beside
    /// them — "## Grace" stored as "Grace" — so its own Markdown export,
    /// imported again unchanged, would otherwise read as changed, and taking
    /// it would drop the blocks.
    static func asWritten(_ writing: LampDevotional) -> LampDevotional {
        guard let blocks = writing.contentJSON,
              LampPortableDevotionalContent.isStructured(blocks),
              let markdown = LampPortableDevotionalContent.markdown(from: blocks),
              !markdown.isEmpty, markdown != writing.content else { return writing }
        return writing.withContent(markdown)
    }

    /// Whether two stored copies of a writing are the same: every field a
    /// person writes, its blocks, its media and, unless asked not to, when it
    /// was last saved.
    static func sameStoredCopy(_ a: LampDevotional, _ b: LampDevotional, ignoringTime: Bool = false) -> Bool {
        LampExactID.same(a.id, b.id) && LampExactID.same(a.moduleID, b.moduleID)
            && a.differingAuthoredFields(from: b).isEmpty
            && LampSyncJSONComparison.sameValue(a.contentJSON, b.contentJSON)
            && LampSyncJSONComparison.sameValue(a.mediaJSON, b.mediaJSON)
            && (ignoringTime || a.lastModified.map { Int($0.timeIntervalSince1970) }
                == b.lastModified.map { Int($0.timeIntervalSince1970) })
    }

    /// A copy's time as an edit made here dates it (`saveStamp`): now, but
    /// in a later second than `second` and any deletion of the writing. Nil
    /// where either is so late that no time comes after it: past the latest
    /// stamp, or where a time that large can't hold the next second.
    private static func stamp(
        _ id: String, after second: Int?, in store: some LampWritingImportStore
    ) async throws -> Date? {
        let deletedAt = try await store.writingDeletion(id: id)?.deletedAt
        let stamp = LampPersonalSaveStamp.save(
            now: LampPersonalSaveStamp.milliseconds(Date()), storedSecond: second, deletedAt: deletedAt
        )
        // As the store will write it: the time's own second, not the stamp's.
        let date = Date(timeIntervalSince1970: Double(stamp) / 1_000)
        let written = Int64(LampLibrary.wholeSecond(date))
        if let second, written <= Int64(second) { return nil }
        if let deletedAt, written <= deletedAt / 1_000 { return nil }
        return date
    }

    /// Writes the chosen items of a plan. Each is checked again first: one
    /// whose copy in the store changed after the plan was made is refused
    /// rather than overwritten, since the plan no longer describes what would
    /// happen. One that fails is reported, and the rest go on, so what was
    /// written can still be undone.
    ///
    /// Importing is the person's choice, so it counts as a fresh save for
    /// sync. A chosen conflict is stamped newer than both copies, so the
    /// other devices take it too; a writing brought back after a deletion is
    /// dated after that deletion, and one whose file gave no time is dated
    /// now. Each by the stamp an edit made here takes (`saveStamp`), so the
    /// store records it present at that very time.
    ///
    /// A writing's documents and sources go in last, into its workspace,
    /// only beside a writing the library holds, chosen or not, so no file
    /// lands in a folder no writing owns. Each is added only where nothing
    /// holds its name, and only with the bytes the plan read.
    ///
    /// Limit: "the library holds" is as this apply read it at its start and
    /// wrote it since; a writing deleted by sync while it runs can still be
    /// given its files, which then wait in a folder no writing owns until
    /// the writing comes back.
    static func apply(
        _ plan: LampWritingImportPlan,
        selecting itemIDs: Set<String>,
        to store: some LampWritingImportStore,
        workspace: some LampWritingImportWorkspace
    ) async throws -> LampWritingImportResult {
        let existing = Dictionary(
            try await store.importableWritings().map { (LampExactID($0.id), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var imported: [LampWritingImportItem] = []
        var refused: [LampWritingImportItem] = []
        var failed: [LampWritingImportFailure] = []
        var problems: [String] = []
        // What became of each chosen row, and why, said as it happens.
        var decided: [String: (state: LampWritingImportOutcome.State, reason: String)] = [:]
        var saved: [LampExactID: LampDevotional] = [:]
        var undo = LampWritingImportUndo(id: UUID().uuidString, importedAt: Date(), writings: [], decks: [])
        let chosen = plan.items.filter { $0.kind == .writing && itemIDs.contains($0.id) && $0.canImport }
        // Links first go to every writing chosen; any to one that does not
        // arrive are put back afterwards, against what was really written.
        let hoped = Set(existing.keys).union(chosen.map { LampExactID($0.writingID) })
        for item in chosen {
            guard let planned = plan.writings[item.id] else { continue }
            let local = existing[LampExactID(planned.id)]
            // The whole copy, not only what an import compares: an edit in
            // the editor may change the structured body or media alone, in
            // the same second.
            guard LampLibrary.sameWritingCopy(local, plan.locals[item.id]) else {
                refused.append(item)
                decided[item.id] = (.refused, "Changed in Lamp after this import was planned, so Lamp\u{2019}s copy was kept. Import again to compare it with the file.")
                continue
            }
            let hold = UUID()
            defer { LampWritingImportHolds.release(hold) }
            var added: [String] = []
            do {
                var writing = planned
                // The same text as planned is Lamp's own, links and all: a
                // link Lamp's copy already holds is not put back to the
                // file's, even where its writing is not there.
                let sameAsPlanned = local.map { asWritten($0).content == planned.content } ?? false
                writing = writing.withContent(restoringLinks(
                    in: writing.content, made: plan.links[item.id] ?? [:], available: hoped
                ))
                // Blocks kept from the phone stay while the text is the same.
                if let local, sameAsPlanned || asWritten(local).content == writing.content {
                    writing = writing.withContent(local.content)
                    writing.contentJSON = local.contentJSON
                }
                // A copy the person chose is dated as an edit made here:
                // now, but after both copies and any deletion it follows,
                // and the store records it present at that time.
                func stamped(after copies: [Date?]) async throws -> LampDevotional {
                    let after = copies.compactMap { $0.map(LampLibrary.wholeSecond) }.max()
                    guard let stamp = try await Self.stamp(writing.id, after: after, in: store) else {
                        throw LampLibraryError.invalidPersonalContent(
                            "Lamp\u{2019}s copy or the file has a change time Lamp can\u{2019}t date an import after, so it wasn\u{2019}t imported."
                        )
                    }
                    return writing.withLastModified(stamp)
                }
                switch item.action {
                case .conflict:
                    writing = try await stamped(after: [local?.lastModified, writing.lastModified])
                case .create where plan.restored.contains(item.id):
                    // After the deletion: a copy another device kept is no
                    // later than the deletion, give or take its clock.
                    writing = try await stamped(after: [local?.lastModified])
                case .create where writing.lastModified == nil:
                    writing = try await stamped(after: [local?.lastModified])
                default:
                    break
                }

                // Pictures and recordings: copied in, and listed with the
                // writing, under the ids its text already names. One already
                // listed is the same file, since its id holds its bytes; one
                // whose bytes changed after the plan is not the picture the
                // plan named.
                var mediaJSON = local?.mediaJSON
                let listed = Set((local?.mediaReferences ?? []).map { LampExactID($0.id) })
                for file in plan.media[item.id] ?? [] where !listed.contains(LampExactID(file.id)) {
                    let staged = try stage(file.url, fingerprint: file.fingerprint)
                    defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
                    let filename = try await LampWritingImportHolds.$item.withValue(hold) {
                        try await store.storeImportedMedia(from: staged, writingID: writing.id)
                    }
                    added.append(filename)
                    await LampWritingImportHolds.afterCopy?()
                    mediaJSON = try LampPortableDevotionalMedia.appending(
                        file.reference(storedAs: filename), to: mediaJSON
                    )
                }
                writing.mediaJSON = mediaJSON
                let stored = try await LampWritingImportHolds.$item.withValue(hold) {
                    try await store.saveImportedWriting(writing, expecting: local)
                }
                guard let stored else {
                    // Changed while this ran: the copy stays, and so must
                    // not the files brought for it.
                    for filename in added {
                        try? await store.removeImportedMedia(writingID: writing.id, filename: filename)
                    }
                    refused.append(item)
                    decided[item.id] = (.refused, "Changed in Lamp while it was being imported, so Lamp\u{2019}s copy was kept. Import again to compare it with the file.")
                    continue
                }
                saved[LampExactID(writing.id)] = stored
                imported.append(item)
                decided[item.id] = (.imported, importedReason(item, restored: plan.restored.contains(item.id)))
                undo.writings.append(.init(
                    id: writing.id,
                    title: writing.title,
                    written: try LampSyncConflictPayload.encode(stored),
                    previous: try local.map(LampSyncConflictPayload.encode),
                    addedMedia: added
                ))
            } catch {
                for filename in added {
                    try? await store.removeImportedMedia(writingID: planned.id, filename: filename)
                }
                failed.append(.init(item: item, reason: error.localizedDescription))
                decided[item.id] = (.failed, error.localizedDescription)
            }
        }

        // A link to a chosen writing that did not arrive is put back.
        let arrived = Set(existing.keys).union(saved.keys)
        for (index, entry) in undo.writings.enumerated() {
            // Only links to writings chosen but not arrived: those to
            // writings never chosen were put back already, and their places
            // counted again now would land on others.
            guard let item = imported.first(where: { LampExactID.same($0.writingID, entry.id) && $0.kind == .writing }),
                  let made = plan.links[item.id], let stored = saved[LampExactID(entry.id)] else { continue }
            let pending = made.filter { hoped.contains($0.key) && !arrived.contains($0.key) }
            guard !pending.isEmpty else { continue }
            do {
                // Read as written: a writing that kept its blocks shows their
                // text, which is where the links are; repairing it means
                // saving that text, without the blocks.
                let shown = asWritten(stored).content
                let text = restoringLinks(in: shown, made: pending, available: arrived)
                guard text != shown else { continue }
                if let again = try await store.saveImportedWriting(stored.withContent(text), expecting: stored) {
                    saved[LampExactID(entry.id)] = again
                    undo.writings[index].written = try LampSyncConflictPayload.encode(again)
                } else {
                    problems.append("\(entry.title) still links to a writing that was not imported: it changed before the link could be put back.")
                }
            } catch {
                problems.append("\(entry.title) still links to a writing that was not imported: \(error.localizedDescription)")
            }
        }

        do {
            try await store.recordWritingsPresent(saved.keys.map(\.string))
        } catch {
            problems.append("The writings were imported but could not be marked for sync to keep: \(error.localizedDescription)")
        }

        let deckItems = plan.items.filter { $0.kind == .deck && itemIDs.contains($0.id) && $0.canImport }
        if !deckItems.isEmpty, store.supportsDecks {
            for item in deckItems {
                guard let planned = plan.decks[item.id] else { continue }
                // A deck goes in only beside its writing, and only over the
                // copy the plan saw, with the pictures the plan saw. A writing
                // already in the library counts, chosen or not, so a deck
                // that failed before comes in again on its own.
                guard arrived.contains(LampExactID(item.writingID)) else {
                    refused.append(item)
                    // Said as it was: its writing left unticked, or chosen
                    // and not written, not a change made in Lamp.
                    let writingRow = Self.writingItemID(of: item)
                    decided[item.id] = (.refused, itemIDs.contains(writingRow)
                        ? "Its writing was not imported (see its row), so neither was its deck. Import again once the writing can be."
                        : "Its writing was left unticked and is not in Lamp, so the deck could not go in without it. Import again with the writing ticked.")
                    continue
                }
                var staged: [String: URL] = [:]
                defer { for url in staged.values { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
                do {
                    for (name, url) in planned.assets {
                        staged[name] = try stage(url, fingerprint: planned.fingerprints[name] ?? "")
                    }
                    guard try await store.saveImportedDeck(
                        planned.deck, assets: staged, expecting: planned.local
                    ) else {
                        refused.append(item)
                        decided[item.id] = (.refused, "The deck in Lamp changed after this import was planned, in Slide Studio or by sync, so Lamp\u{2019}s copy was kept. Import again to compare it with the file.")
                        continue
                    }
                    imported.append(item)
                    decided[item.id] = (.imported, importedReason(item, restored: false))
                    undo.decks.append(.init(
                        id: planned.deck.id, title: planned.deck.title,
                        written: planned.deck, previous: planned.local
                    ))
                } catch {
                    failed.append(.init(item: item, reason: error.localizedDescription))
                    decided[item.id] = (.failed, error.localizedDescription)
                }
            }
        }

        // Each writing's documents and sources, by file. Kept out of the
        // older lists of paths (`imported`, `refused`, `failed`): those name
        // writings and decks, and a workspace row shares its writing's path.
        // By kind and destination: one file may be named both a document
        // and a source, or reached as a source twice, and each landing has
        // an outcome of its own.
        var fileOutcomes: [String: [String: LampWritingImportWorkspaceFileOutcome]] = [:]
        let workspaceItems = plan.items.filter { $0.kind == .workspace && itemIDs.contains($0.id) && $0.canImport }
        for item in workspaceItems {
            guard let files = plan.workspaceFiles[item.id] else { continue }
            guard arrived.contains(LampExactID(item.writingID)) else {
                let writingRow = Self.writingItemID(of: item)
                decided[item.id] = (.refused, itemIDs.contains(writingRow)
                    ? "Its writing was not imported (see its row), so neither were its documents and sources. Import again once the writing can be."
                    : "Its writing was left unticked and is not in Lamp, so its documents and sources could not go in without it. Import again with the writing ticked.")
                continue
            }
            if let refusal = workspace.workspaceRefusal {
                decided[item.id] = (.refused, refusal)
                continue
            }
            var outcomes: [String: LampWritingImportWorkspaceFileOutcome] = [:]
            var added = (documents: 0, sources: 0)
            for file in files {
                func outcome(_ state: LampWritingImportWorkspaceFileOutcome.State, _ reason: String?) {
                    outcomes[workspaceOutcomeKey(file.kind, file.name)] = .init(
                        kind: file.kind, path: file.path, name: file.name, bytes: file.bytes, state: state, reason: reason
                    )
                }
                do {
                    switch try await workspace.addImportedWorkspaceFile(file, writingID: item.writingID) {
                    case .added(let placed):
                        outcome(.added, nil)
                        if file.kind == .document { added.documents += 1 } else { added.sources += 1 }
                        if let digest = file.digest {
                            undo.workspaceFiles = (undo.workspaceFiles ?? []) + [.init(
                                writingID: item.writingID, kind: file.kind, name: placed,
                                digest: digest, bytes: file.bytes
                            )]
                        }
                    case .alreadyThere:
                        outcome(.alreadyThere, "The writing\u{2019}s workspace has this file with the same bytes.")
                    case .nameTaken(let reason):
                        outcome(.nameTaken, reason)
                    case .tooLarge(let reason):
                        outcome(.tooLarge, reason)
                    }
                } catch {
                    outcome(.failed, error.localizedDescription)
                }
            }
            fileOutcomes[item.id] = outcomes
            if added.documents + added.sources > 0 {
                var parts: [String] = []
                if added.documents > 0 { parts.append("\(added.documents) document\(added.documents == 1 ? "" : "s")") }
                if added.sources > 0 { parts.append("\(added.sources) source\(added.sources == 1 ? "" : "s")") }
                // Left out at the plan too: a name already held, a file too
                // large or unreadable, which apply never tried.
                let short = outcomes.values.contains { $0.countsAgainstComplete }
                    || item.workspace?.files.contains { [.nameTaken, .tooLarge, .unreadable].contains($0.plan) } == true
                decided[item.id] = (.imported, "Added \(parts.joined(separator: " and ")) to the writing\u{2019}s workspace."
                    + (short ? " Some files were not added; each says why." : ""))
            } else if !outcomes.isEmpty, outcomes.values.allSatisfy({ $0.state == .alreadyThere }) {
                decided[item.id] = (.unchanged, "Every document and source was already in the writing\u{2019}s workspace.")
            } else {
                decided[item.id] = (.failed, "None of its documents and sources could be added; each file says why.")
            }
        }

        // A row whose files were all there when planned, asked again, so
        // what it reports is what is true now. Nothing is written for it.
        for item in plan.items where item.kind == .workspace && item.action == .unchanged {
            guard let files = plan.workspaceFiles[item.id], workspace.workspaceRefusal == nil else { continue }
            var outcomes: [String: LampWritingImportWorkspaceFileOutcome] = [:]
            for file in files {
                let (state, reason): (LampWritingImportWorkspaceFileOutcome.State, String?)
                switch (try? await workspace.workspaceState(of: file, writingID: item.writingID)) ?? .taken("It could not be looked at.") {
                case .sameBytes: (state, reason) = (.alreadyThere, "The writing\u{2019}s workspace has this file with the same bytes.")
                case .free: (state, reason) = (.notAdded, "Gone from the writing\u{2019}s workspace since this import was planned. Import again to add it.")
                case .taken(let why): (state, reason) = (.nameTaken, why)
                }
                outcomes[workspaceOutcomeKey(file.kind, file.name)] = .init(
                    kind: file.kind, path: file.path, name: file.name, bytes: file.bytes, state: state, reason: reason
                )
            }
            fileOutcomes[item.id] = outcomes
            if outcomes.values.contains(where: { $0.state != .alreadyThere }) {
                decided[item.id] = (.refused, "Changed in the writing\u{2019}s workspace after this import was planned, when every file was there. Import again to compare.")
            }
        }

        let outcomes = plan.items.map { item -> LampWritingImportOutcome in
            let (state, reason): (LampWritingImportOutcome.State, String) = if let done = decided[item.id] {
                done
            } else if item.action == .rejected {
                (.rejected, item.errors.joined(separator: " "))
            } else if item.action == .unchanged, item.kind == .writing,
                      !LampLibrary.sameWritingCopy(existing[LampExactID(item.writingID)], plan.locals[item.id]) {
                // Changed or gone since the plan read it the same as the
                // file: not as the file has it now, whatever the plan said.
                (.refused, "Changed in Lamp after this import was planned, when it matched the file, so it was left as it is. Import again to compare it with the file.")
            } else if item.action == .unchanged {
                (.unchanged, item.kind == .deck
                    ? "Lamp already has this deck as the file has it."
                    : item.kind == .workspace
                        ? "Every document and source is already in the writing\u{2019}s workspace."
                        : "Lamp already has it as the file has it.")
            } else if itemIDs.contains(item.id) {
                // Chosen, and nothing above wrote it or said why.
                (.failed, "It was chosen, and Lamp could not import it.")
            } else {
                (.notChosen, "Left unticked in the review.")
            }
            let media = plan.media[item.id]?.count ?? 0
            let counts: LampWritingImportOutcome.Counts? = if let deck = item.deck {
                .init(slides: deck.slides, hiddenSlides: deck.hiddenSlides, pictures: deck.pictures)
            } else if item.kind == .writing, media > 0 {
                .init(media: media)
            } else {
                nil
            }
            return LampWritingImportOutcome(
                item: item, writingItemID: item.kind == .writing ? item.id : Self.writingItemID(of: item),
                state: state, reason: reason, counts: counts,
                workspace: item.workspace.map { workspaceOutcomes($0, applied: fileOutcomes[item.id]) }
            )
        }
        return LampWritingImportResult(
            imported: imported, refused: refused, failed: failed, problems: problems, undo: undo,
            outcomes: outcomes
        )
    }

    /// The row of the writing a deck or workspace row belongs to.
    private static func writingItemID(of row: LampWritingImportItem) -> String {
        for suffix in [deckRowSuffix, workspaceRowSuffix] where row.id.hasSuffix(suffix) {
            return String(row.id.dropLast(suffix.count))
        }
        return row.id
    }

    private static func workspaceOutcomeKey(_ kind: LampWritingImportWorkspaceFile.Kind, _ name: String) -> String {
        kind.rawValue + "\u{0}" + name
    }

    /// A workspace row's files as they ended: as applied where they were
    /// tried, else as the plan left them, a file it meant to add then not
    /// added, its row's reason saying why.
    private static func workspaceOutcomes(
        _ summary: LampWritingImportWorkspaceSummary,
        applied: [String: LampWritingImportWorkspaceFileOutcome]?
    ) -> [LampWritingImportWorkspaceFileOutcome] {
        summary.files.map { file in
            // Only a file that was sent to the workspace: a second file of
            // this import landing on the same name was not.
            if [.add, .alreadyThere].contains(file.plan), let name = file.name,
               let done = applied?[workspaceOutcomeKey(file.kind, name)] { return done }
            let state: LampWritingImportWorkspaceFileOutcome.State = switch file.plan {
            case .add: .notAdded
            case .alreadyThere: .alreadyThere
            case .nameTaken: .nameTaken
            case .tooLarge: .tooLarge
            case .skipped: .skipped
            case .unreadable: .failed
            }
            return .init(kind: file.kind, path: file.path, name: file.name, bytes: file.bytes, state: state, reason: file.reason)
        }
    }

    /// What a deck row adds to its writing's row id.
    static let deckRowSuffix = "#deck"

    /// What importing a row did, said for the person.
    private static func importedReason(_ item: LampWritingImportItem, restored: Bool) -> String {
        switch (item.kind, item.action) {
        case (.writing, .create): restored ? "Brought back: it had been deleted from Lamp." : "New in Lamp."
        case (.writing, .update): "Lamp\u{2019}s copy was updated from the file."
        case (.writing, .conflict):
            item.differsInDetailsOnly
                ? "Took the file\u{2019}s details and kept Lamp\u{2019}s text."
                : "Lamp\u{2019}s copy was replaced with the file\u{2019}s."
        case (.deck, .conflict): "The deck in Lamp was replaced with the file\u{2019}s."
        default: "New in Lamp."
        }
    }

    /// Puts back what an import changed: a writing or deck it made goes, and
    /// one it changed is restored. Anything changed since the import, in any
    /// way, is left as it is, and said.
    ///
    /// A writing the import made is never taken while a deck in the library
    /// names it, other than a deck this undo takes away: sync would take the
    /// deck after its writing, edits and all. Such a writing is kept, and
    /// said, wherever its deck came from.
    ///
    /// Documents and sources the import added are taken back first, each
    /// only if it still holds the bytes added; one changed since, or a
    /// source let go to the server since, is kept and said. Nor is a writing
    /// the import made taken away while its workspace still holds a
    /// document or source, whoever put it there: sync would take its
    /// documents everywhere with it.
    ///
    /// Limits: a deck this undo means to take away but then finds changed
    /// in the moment between the two is left after its writing has gone;
    /// the phone's store lists no decks, so an undo there cannot see a
    /// deck that sync brought; and the phone has no workspace to ask, so
    /// it takes away a writing it made even where sync has since brought
    /// that writing documents from the Mac; and the hold is
    /// asked a moment before the writing goes, in another call, so a
    /// document added to its workspace in that moment (a pane, a pass) goes
    /// with it, as sync takes a deleted writing's documents.
    static func undo(
        _ record: LampWritingImportUndo,
        in store: some LampWritingImportStore,
        workspace: some LampWritingImportWorkspace
    ) async throws -> LampWritingImportUndoResult {
        var removedFiles: [String] = []
        var keptFiles: [String] = []
        var failedFiles: [String] = []
        var goneFiles: [String] = []
        for file in (record.workspaceFiles ?? []).reversed() {
            do {
                switch try await workspace.removeImportedWorkspaceFile(file) {
                case .removed: removedFiles.append(file.name)
                case .gone: goneFiles.append(file.name)
                case .changed: keptFiles.append("\(file.name) changed since the import, so it was left as it is.")
                case .notHere: keptFiles.append("\(file.name) was let go to the server since the import, so it was left there.")
                }
            } catch {
                failedFiles.append("\(file.name) could not be taken back: \(error.localizedDescription)")
            }
        }

        let current = Dictionary(
            try await store.importableWritings().map { (LampExactID($0.id), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let decks = store.supportsDecks ? Dictionary(
            try await store.importableDecks().map { (LampExactID($0.id), $0) },
            uniquingKeysWith: { first, _ in first }
        ) : [:]
        // The decks this undo takes away: ones it made, still as it made
        // them. Every other deck holds the writing it names. Matched without
        // case, as the sync that would take the deck matches.
        let takenAway = Set(record.decks.filter { entry in
            entry.previous == nil && decks[LampExactID(entry.id)] == entry.written
        }.map { LampExactID($0.id) })
        let heldByDecks = Set(decks.values.filter { !takenAway.contains(LampExactID($0.id)) }
            .compactMap { $0.writingID.map { LampExactID($0.lowercased()) } })
        var undone: [String] = []
        var kept: [String] = []
        var restoredIDs: [String] = []
        var restored: [String: String] = [:]
        for entry in record.writings.reversed() {
            guard let writing = current[LampExactID(entry.id)] else { continue }
            guard let written = LampSyncConflictPayload.devotional(from: entry.written),
                  sameStoredCopy(writing, written),
                  entry.previous != nil || !heldByDecks.contains(LampExactID(entry.id.lowercased())) else {
                kept.append(entry.title)
                continue
            }
            if entry.previous == nil, try await workspace.workspaceHoldsFiles(writingID: entry.id) {
                kept.append(entry.title)
                continue
            }
            let done: Bool
            if let payload = entry.previous,
               let previous = LampSyncConflictPayload.devotional(from: payload) {
                // Dated after the import, so sync carries the undoing too:
                // as an edit made here, recorded present at that time. Left
                // where no time comes after the import's.
                if let stamp = try await Self.stamp(
                    entry.id, after: writing.lastModified.map(LampLibrary.wholeSecond), in: store
                ), let stored = try await store.saveImportedWriting(
                    previous.withLastModified(stamp), expecting: writing
                ) {
                    restoredIDs.append(entry.id)
                    // The public result transports payloads through a string
                    // dictionary, where raw Unicode IDs could overwrite one another.
                    let key = Data(entry.id.utf8).base64EncodedString()
                    restored[key] = try LampSyncConflictPayload.encode(stored)
                    done = true
                } else {
                    done = false
                }
            } else {
                done = try await store.deleteImportedWriting(id: entry.id, expecting: writing)
            }
            guard done else {
                kept.append(entry.title)
                continue
            }
            for filename in entry.addedMedia {
                try? await store.removeImportedMedia(writingID: entry.id, filename: filename)
            }
            undone.append(entry.title)
        }
        try await store.recordWritingsPresent(restoredIDs)

        if !record.decks.isEmpty, store.supportsDecks {
            for entry in record.decks.reversed() {
                guard let deck = decks[LampExactID(entry.id)] else { continue }
                guard deck == entry.written else {
                    kept.append(entry.title)
                    continue
                }
                // The pictures the earlier copy named are still there: an
                // import stores a changed picture under a new name.
                let done = if let previous = entry.previous {
                    try await store.saveImportedDeck(previous, assets: [:], expecting: deck)
                } else {
                    try await store.deleteImportedDeck(id: entry.id, expecting: deck)
                }
                if done { undone.append(entry.title) } else { kept.append(entry.title) }
            }
        }
        return LampWritingImportUndoResult(
            undone: undone, kept: kept, restored: restored, removedFiles: removedFiles, keptFiles: keptFiles,
            failedFiles: failedFiles, goneFiles: goneFiles
        )
    }
}

extension LampWritingImportItem {
    /// The same row, refused for `reason`.
    func rejecting(_ reason: String) -> LampWritingImportItem {
        LampWritingImportItem(
            id: id, kind: kind, path: path, writingID: writingID, idDerived: idDerived,
            title: title, action: .rejected, changes: [], errors: errors + [reason],
            warnings: warnings, normalized: normalized, libraryModified: libraryModified, deck: deck,
            workspace: workspace
        )
    }
}

/// A picture or recording a writing's text names, found beside its file.
public struct LampWritingImportMedia: Equatable, Sendable {
    /// The id the writing's text names it by (`media/<id>`).
    public let id: String
    public let url: URL
    public let type: LampMediaType
    public let alt: String?
    /// The file's bytes when planned, as `LampWritingImport.fingerprint`.
    public let fingerprint: String

    func reference(storedAs filename: String) -> LampDevotionalMediaReference {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        var width: Int?
        var height: Int?
        if type == .image {
            #if canImport(ImageIO)
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                width = properties[kCGImagePropertyPixelWidth] as? Int
                height = properties[kCGImagePropertyPixelHeight] as? Int
            }
            #else
            let size = LampPictureHeader.size(ofFileAt: url)
            width = size?.width
            height = size?.height
            #endif
        }
        #if canImport(UniformTypeIdentifiers)
        let mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        #else
        let mimeType = LampMediaMIMEType.of(extension: url.pathExtension)
        #endif
        return LampDevotionalMediaReference(
            id: id,
            type: type,
            filename: filename,
            mimeType: mimeType ?? "application/octet-stream",
            size: (attributes?[.size] as? NSNumber)?.intValue,
            width: width,
            height: height,
            alt: type == .image ? alt : nil
        )
    }
}

extension LampLibrary {
    /// New writings go to the chosen collection. An update or undo stays
    /// with the collection that held the writing when it was read.
    public nonisolated func writingImportStore(
        newWritingsInto moduleID: String, supportingDecks: Bool = true
    ) -> some LampWritingImportStore {
        HeldWritingImportStore(library: self, destination: moduleID, supportsDecks: supportingDecks)
    }
}

private struct HeldWritingImportStore: LampWritingImportStore, Sendable {
    let library: LampLibrary
    let destination: String
    let supportsDecks: Bool

    func importableWritings() async throws -> [LampDevotional] {
        try await library.importableHeldWritings()
    }

    func writingDeletion(id: String) async throws -> LampPersonalDeletionLedger.Entry? {
        try await library.writingDeletion(id: id)
    }

    func writingRefusal(id: String) async throws -> String? {
        try await library.heldWritingRefusal(id: id)
    }

    func saveImportedWriting(
        _ writing: LampDevotional, expecting current: LampDevotional?
    ) async throws -> LampDevotional? {
        let target = writing.withID(writing.id, in: current?.moduleID ?? destination)
        do {
            return try await library.importHeldWriting(target, expecting: current)
        } catch LampLibraryError.moduleNotFound(let id) where LampExactID.same(id, target.moduleID) {
            guard current == nil else { return nil }
            throw LampLibraryError.invalidPersonalContent(
                "The collection chosen for new writing is no longer here. Import again and choose another."
            )
        }
    }

    func recordWritingsPresent(_ ids: [String]) async throws {
        try await library.recordWritingsPresent(ids)
    }

    func deleteImportedWriting(id: String, expecting current: LampDevotional) async throws -> Bool {
        try await library.deleteImportedWriting(id: id, expecting: current)
    }

    func storeImportedMedia(from url: URL, writingID: String) async throws -> String {
        try await library.storeImportedMedia(from: url, writingID: writingID)
    }

    func removeImportedMedia(writingID: String, filename: String) async throws {
        try await library.removeImportedMedia(writingID: writingID, filename: filename)
    }

    func importableDecks() async throws -> [LampPresentationDeck] {
        supportsDecks ? try await library.importableDecks() : []
    }

    func saveImportedDeck(
        _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
    ) async throws -> Bool {
        guard supportsDecks else { throw LampLibraryError.invalidPersonalContent("Decks are imported on the Mac.") }
        return try await library.saveImportedDeck(deck, assets: assets, expecting: current)
    }

    func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) async throws -> Bool {
        guard supportsDecks else { throw LampLibraryError.invalidPersonalContent("Decks are imported on the Mac.") }
        return try await library.deleteImportedDeck(id: id, expecting: current)
    }
}

extension LampLibrary: LampWritingImportStore {
    public func importableWritings() throws -> [LampDevotional] {
        try personalDevotionals()
    }

    public func writingRefusal(id: String) throws -> String? {
        try heldOutsideMyWriting(id: id) ? Self.otherWritingModule : nil
    }

    public func saveImportedWriting(
        _ writing: LampDevotional, expecting current: LampDevotional?
    ) throws -> LampDevotional? {
        try savePersonalDevotional(writing, preserveLastModified: true, onlyOver: current)
    }

    /// Each save records its writing as present already, at its own time.
    public func recordWritingsPresent(_ ids: [String]) throws {}

    public func deleteImportedWriting(id: String, expecting current: LampDevotional) throws -> Bool {
        try deletePersonalDevotional(id: id, onlyIf: current)
    }

    public func storeImportedMedia(from url: URL, writingID: String) throws -> String {
        try storePersonalDevotionalMedia(from: url, devotionalID: writingID).lastPathComponent
    }

    public func removeImportedMedia(writingID: String, filename: String) throws {
        guard LampPortableDevotionalMedia.isSafePathComponent(filename),
              let folder = LampPortableDevotionalMedia.folderURL(
                rootURL: rootURL, scope: .devotional, ownerID: writingID
              ) else { return }
        let file = folder.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    public nonisolated var supportsDecks: Bool { true }

    public func importableDecks() throws -> [LampPresentationDeck] {
        try LampPresentationDeckStore(rootURL: rootURL).decks()
    }

    /// Checked and saved within one call on the library's actor; decks are
    /// files, which only the app's own windows write besides. The pictures
    /// go in first: a picture copied for a deck then refused shows in no
    /// deck, and pruning takes it.
    ///
    /// A deck saved since `current` was read stays, and this one is refused.
    ///
    /// Limit: a prune on the Mac that reads the decks between a picture's copy
    /// and the deck's write can take that picture, which nothing holds.
    public func saveImportedDeck(
        _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?
    ) throws -> Bool {
        try saveImportedDeck(deck, assets: assets, expecting: current, moves: .system)
    }

    func saveImportedDeck(
        _ deck: LampPresentationDeck, assets: [String: URL], expecting current: LampPresentationDeck?,
        moves: LampExclusivePlacement.Moves
    ) throws -> Bool {
        let store = LampPresentationDeckStore(rootURL: rootURL)
        // Before its pictures go in, since the save would refuse it after.
        try store.refusingAnothersFile(for: deck)
        for (path, source) in assets.sorted(by: { $0.key < $1.key }) {
            guard LampPresentationDeckValidator.isSafeAssetPath(path) else { continue }
            let destination = store.decksDirectoryURL.appendingPathComponent(path)
            // Named by the deck and the picture's bytes, so a file already
            // there is this very picture.
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: source, to: destination)
        }
        guard try store.deck(id: deck.id) == current else { return false }
        return try store.save(deck, onlyOver: current, moves: moves)
    }

    /// Removes the deck's file only. A deletion other Macs must hear of is
    /// recorded by the app, which keeps the deck ledger.
    public func deleteImportedDeck(id: String, expecting current: LampPresentationDeck) throws -> Bool {
        let store = LampPresentationDeckStore(rootURL: rootURL)
        guard try store.deck(id: id) == current else { return false }
        try store.delete(id: id)
        return true
    }

    /// What importing these files would do, without writing anything. With
    /// no workspace: a writing's documents and sources are the Mac's, which
    /// plans through `LampWritingImport.plan` with its own.
    public func planWritingImport(
        _ files: [LampWritingImportFile],
        comparingWithLibrary: Bool = true
    ) async throws -> LampWritingImportPlan {
        try await LampWritingImport.plan(
            files, in: self, workspace: LampWritingImportNoWorkspace(), comparingWithLibrary: comparingWithLibrary
        )
    }

    /// Writes the chosen items of a plan, with no workspace: see
    /// `LampWritingImport.apply`.
    @discardableResult
    public func applyWritingImport(
        _ plan: LampWritingImportPlan,
        selecting itemIDs: Set<String>
    ) async throws -> LampWritingImportResult {
        try await LampWritingImport.apply(plan, selecting: itemIDs, to: self, workspace: LampWritingImportNoWorkspace())
    }

    /// Puts back what an import changed, with no workspace: see
    /// `LampWritingImport.undo`.
    public func undoWritingImport(_ record: LampWritingImportUndo) async throws -> LampWritingImportUndoResult {
        try await LampWritingImport.undo(record, in: self, workspace: LampWritingImportNoWorkspace())
    }
}
