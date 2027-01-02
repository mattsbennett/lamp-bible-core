import Foundation

/// How a folder's other copies of one file are settled.
///
/// Two devices can write a file at once. iCloud then keeps one at its path and
/// the other as an unresolved version of it, or in a new folder renames one to
/// sit beside the path ("notes 2.lamp"). A pass takes each other copy in as
/// the download it would have been, and the copy at the path last. Then it
/// writes only what that copy lacks.
///
/// Resolving a version throws it away. So it is done only where the copy at
/// the path, or the one just written over it, has all that every copy read
/// had, or what it lacks is set aside here for a person to choose, as from any
/// download. And only once the bundle names that copy. Stopped before then,
/// every version is still there, and the next pass settles them. Where the
/// copy the bundle names was written over, that is the pass of any device that
/// has had it, such as the one that wrote it. And it must end: a device with
/// nothing to add writes nothing, or two that settle at once would each make
/// the other a new version, for ever.
/// (`Verification/SyncMerge.lean`: `settlingAtOnceEnds`.)
package enum LampSyncFileCopies {
    /// The files that merge by item, each of whose copies says something of
    /// its own. A library settles those it holds as its own.
    package static func mayBeSettled(_ path: String) -> Bool {
        let kind = LampSyncFolderLayout.kind(of: path)
        return kind == .module(.notes) || kind == .module(.devotionals)
    }

    /// Whether a folder can tell which copy the manifest names.
    static func isNamedByDigest(_ entry: LampSyncLibraryManifest.Entry) -> Bool {
        entry.revision.map(LampSyncDirectoryStore.isRevision) == true
    }

    /// What is done once every copy has been taken in.
    enum Step: Equatable {
        /// Write what is here over the copy at the path, then resolve the rest.
        case send
        /// That copy has it all: resolve the rest, and write nothing.
        case resolve
        /// Change nothing.
        case leave
    }

    /// `tookInEverything` of each copy read, and after the last of them,
    /// whether the library kept more than that copy has (`holdsMore`) or says
    /// the copy answers for all of it (`answered`). With neither, something
    /// changed here meanwhile, or couldn't be told. (`settleStep`.)
    static func step(tookInEverything: Bool, holdsMore: Bool, answered: Bool) -> Step {
        guard tookInEverything else { return .leave }
        return holdsMore ? .send : answered ? .resolve : .leave
    }

    /// Whether a version has to be taken in before it is resolved. Not one the
    /// copy at the path repeats, nor the copy a deletion was of.
    /// (`settleTakes`.)
    static func takes(_ version: String, current: String, deleted: String?, named: String?) -> Bool {
        !LampSyncConditionalWrite.namesSameRevision(version, current)
            && !isTheDeleted(version, deleted: deleted, named: named)
    }

    /// Whether a copy is the one a deletion of this file was of. Taken in, it
    /// would bring back what was deleted, so at the path it is only what the
    /// result is written over. It can also be the one `named` as the member,
    /// written again with the same bytes since, and is then like any other.
    static func isTheDeleted(_ copy: String, deleted: String?, named: String?) -> Bool {
        LampSyncConditionalWrite.namesSameRevision(copy, deleted)
            && !LampSyncConditionalWrite.namesSameRevision(copy, named)
    }

    /// Whether `other`, in the folder of a member the manifest names at
    /// `named`, may hold the bytes named. Only their digest says so: the
    /// name proves nothing, and the file is read before it is believed.
    /// `listed` is the revision in hand for it, without a read. One held
    /// here under its own name is a file of its own. (`besideMayBeTheNamed`.)
    static func mayBeTheNamed(listed: String?, named: String, isHeldHere: Bool) -> Bool {
        !isHeldHere && LampSyncDirectoryStore.isRevision(named) && LampSyncConditionalWrite.namesSameRevision(listed, named)
    }

    /// The revision a settled file takes the place of in the manifest. It is
    /// the one named where that copy was read, or this device has `had` it
    /// (`LampSyncFileRecords.copiesHad`). Either way the library took in all it
    /// said, and the result has all the library has. Any other could still
    /// come, so the result is only put in place of the copy at the path.
    /// (`settleReplaces`.)
    static func replaces(named: String?, current: String?, read: Set<String>, had: Bool) -> String? {
        named.flatMap { named in
            had || read.contains { LampSyncConditionalWrite.namesSameRevision($0, named) } ? named : nil
        } ?? current
    }
}

/// The versions resolved here, kept for a while in the library's own folder.
///
/// A settle only resolves what it took in, but that rests on this Lamp reading
/// every part of a file it may not have written. So the bytes stay, for a
/// person to be helped with. Nothing in Lamp reads them, or what was deleted
/// could come back by them.
package struct LampSyncResolvedCopies {
    /// Hidden, which every listing of the library passes over.
    package static let folderName = ".lamp-sync-resolved-copies"
    /// Thirty days, in milliseconds.
    static let lifetime: Int64 = 30 * 24 * 60 * 60 * 1_000
    /// What they may come to, in bytes.
    static let limit: Int64 = 200_000_000

    let folder: URL
    private let fileManager = FileManager.default

    package init(libraryRoot: URL) {
        folder = libraryRoot.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    enum Failure: LocalizedError {
        case noRoom, changed

        var errorDescription: String? {
            switch self {
            case .noRoom: "its other copies are too large to keep on this device, so they are left in the sync folder"
            case .changed: "another copy of it couldn’t be kept on this device, so it is left in the sync folder"
            }
        }
    }

    private var names: [String] { (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [] }

    private static func time(of name: String) -> Int64? { name.split(separator: "-").first.flatMap { Int64($0) } }

    /// Removes those past their time, and what a stop left half written. Each
    /// name begins with when it was kept, which moving a library can't change.
    package func removeOld(now: Int64) {
        for name in names {
            if let kept = Self.time(of: name),
               kept.distance(to: now).magnitude < UInt(Self.lifetime) { continue }
            try? fileManager.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    package func removeAll() { try? fileManager.removeItem(at: folder) }

    /// Keeps the copies of one settle, each once for the same bytes. The oldest
    /// of other settles make room for them. A throw means one isn't kept, and
    /// then no version is to be resolved.
    package func keep(_ copies: [LampSyncDownloadedFile], now: Int64, limit: Int64 = Self.limit) throws {
        var wanted: [String: URL] = [:]
        for copy in copies {
            let digest = try LampSyncContentRevision.digest(forFileAt: copy.url)
            guard LampSyncConditionalWrite.namesSameRevision(
                LampSyncDirectoryStore.revision(forDigest: digest), copy.revision
            ) else { throw Failure.changed }
            wanted[digest] = copy.url
        }
        func size(_ file: URL) throws -> Int64 {
            (try fileManager.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        }
        let needed = try wanted.values.reduce(0) { $0 + (try size($1)) }
        guard needed <= limit else { throw Failure.noRoom }
        var others = names.filter { name in !wanted.keys.contains { name.hasSuffix("-\($0).lamp") } }
            .map { (kept: Self.time(of: $0) ?? 0, url: folder.appendingPathComponent($0)) }.sorted { $0.kept > $1.kept }
        while try others.reduce(needed, { $0 + (try size($1.url)) }) > limit {
            try fileManager.removeItem(at: others.removeLast().url)
        }
        if !wanted.isEmpty { try fileManager.createDirectory(at: folder, withIntermediateDirectories: true) }
        for (digest, url) in wanted.sorted(by: { $0.key < $1.key }) {
            let kept = folder.appendingPathComponent("\(now)-\(digest).lamp")
            let earlier = names.filter { $0.hasSuffix("-\(digest).lamp") }.map(folder.appendingPathComponent)
            let partial = folder.appendingPathComponent("partial-\(UUID().uuidString)")
            defer { try? fileManager.removeItem(at: partial) }
            try fileManager.copyItem(at: url, to: partial)
            guard try LampSyncContentRevision.digest(forFileAt: partial) == digest else { throw Failure.changed }
            for file in earlier { try fileManager.removeItem(at: file) }
            try fileManager.moveItem(at: partial, to: kept)
        }
    }
}
