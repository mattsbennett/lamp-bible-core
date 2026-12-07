#if canImport(Darwin)
import Darwin
#endif
import Foundation
import GRDB
import LampModuleKit

/// The steps of taking in a module's carried media (`LampModuleMedia`) for
/// a caller that keeps its own library: the phone, which holds rows in its
/// own database and pictures in its cache folders, rather than a
/// `LampLibrary`. The checks, the staging, the strip and what each placement
/// is reported as are core's, so both apps refuse and accept the same
/// tables and say the same of each file. Where each file goes is the
/// caller's: the place its own sync pass would put the same file.
///
/// The order a caller keeps, as `LampLibrary` does:
/// 1. `prepare` the unpacked module, before anything is written.
/// 2. `place` the files, before the module goes in, so a pass that starts
///    meanwhile never finds the module with only some of its pictures.
/// 3. Put the module in.
/// 4. If that fails, remove what was placed (`Placed.removeIfStillHere`),
///    but only while the module's database never went in: once it is live,
///    they are its pictures.
extension LampModuleMedia {
    /// A module's carried media, checked and staged, and the module without
    /// its table.
    public struct Prepared: Sendable {
        public struct File: Equatable, Sendable {
            /// The file's path in the module's media folder, as its row gives it.
            public let path: String
            /// Its bytes, staged whole and checked against the row's size
            /// and sha256.
            public let staged: URL
            /// That sha256, which the staged bytes have.
            let digest: String
        }

        /// Each file to place, in the table's order. None for a kind that
        /// places no media.
        public let files: [File]
        /// The media the module names, which say where the files go.
        public let media: [LampBookMedia]
        /// Rows dropped, unplaced, because the kind places no media.
        public let skippedForKind: Int
        /// The module without its table, compacted and checked; nil when it
        /// carried none, and the module is to be kept byte for byte.
        public let strippedDatabaseURL: URL?
    }

    /// Reads and checks the table in the unpacked module at `databaseURL`,
    /// whose identity and ownership are already checked, then stages each
    /// file into `stagingFolder` and writes the module without its table
    /// there. Throws `LampLibraryError.invalidModuleMedia` for a table that
    /// fails any check, before anything is staged.
    ///
    /// `databaseURL` must be the caller's own scratch copy: the table is
    /// dropped from it in place, and the rest of its rows are left as they
    /// were. `beforeStaging` is told the bytes the staging and the strip
    /// will write, the files carried and the rest of the module twice over,
    /// and throws to stop it: each app keeps its own policy for its volume.
    public static func prepare(
        databaseAt databaseURL: URL,
        moduleID: String,
        kind: LampModuleKind,
        stagingFolder: URL,
        beforeStaging: (_ bytesNeeded: Int64) throws -> Void = { _ in },
        afterEachChunk: () -> Void = {}
    ) throws -> Prepared {
        try prepare(
            try inspect(databaseAt: databaseURL, moduleID: moduleID, kind: kind),
            databaseAt: databaseURL, moduleID: moduleID, kind: kind, stagingFolder: stagingFolder,
            beforeStaging: beforeStaging, afterEachChunk: afterEachChunk
        )
    }

    /// `prepare(databaseAt:…)`, for a caller that has read the table
    /// already (`inspect`): the library, whose checks of a module read it
    /// with the rest (`LampLibrary.importable`).
    static func prepare(
        _ found: Carried,
        databaseAt databaseURL: URL,
        moduleID: String,
        kind: LampModuleKind,
        stagingFolder: URL,
        beforeStaging: (_ bytesNeeded: Int64) throws -> Void = { _ in },
        afterEachChunk: () -> Void = {}
    ) throws -> Prepared {
        let carried: [CarriedFile]
        let media: [LampBookMedia]
        let skipped: Int
        switch found {
        case .none:
            return Prepared(files: [], media: [], skippedForKind: 0, strippedDatabaseURL: nil)
        case .skipped(let count):
            (carried, media, skipped) = ([], [], count)
        case .files(let files, let named):
            (carried, media, skipped) = (files, named, 0)
        }

        // The files carried are written once, staged; the rest of the module
        // twice, stripped and then packed by the caller. The table's bytes
        // are in the unpacked file's size whether they are staged or dropped.
        let carriedBytes = carried.reduce(Int64(0)) { $0 + $1.size }
        let tableBytes = carried.isEmpty ? try skippedBytes(in: databaseURL) : carriedBytes
        let size = Int64(try FileManager.default.attributesOfItem(atPath: databaseURL.path)[.size] as? Int ?? 0)
        try beforeStaging(carriedBytes + 2 * max(0, size - tableBytes))

        // A folder of this call's own, removed if it fails: what it staged
        // is never left behind, and a second call never meets its names.
        let folder = stagingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged: [URL]
        let strippedURL = folder.appendingPathComponent("stripped.sqlite")
        do {
            staged = try stage(carried, from: databaseURL, into: folder, afterEachChunk: afterEachChunk)
            try strip(databaseURL, to: strippedURL)
            // The strip drops one table and must leave the module as the
            // caller named it, by sync's rule for a listed ID (the notes
            // collection may declare its retired alias). One that names no
            // module (an older highlight export, named by its file) has
            // still read whole: the inspection's `quick_check` comes first.
            do {
                let after = try LampPortableModuleInspector.inspect(databaseAt: strippedURL)
                guard after.kind == kind, LampSyncModuleFiles.matchesContentIdentity(
                    listedID: moduleID, contentID: after.id, isNotes: kind == .notes
                ) else {
                    throw refusal("the module reads differently without its media")
                }
            } catch LampPortableModuleInspector.InspectionError.missingIdentity {
            } catch let error as LampLibraryError {
                throw error
            } catch {
                throw refusal("the module does not read without its media")
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return Prepared(
            files: zip(carried, staged).map { Prepared.File(path: $0.path, staged: $1, digest: $0.sha256) },
            media: media,
            skippedForKind: skipped,
            strippedDatabaseURL: strippedURL
        )
    }

    /// The bytes in a table whose rows are dropped unplaced: each row's
    /// size, which `inspect` has checked is its bytes' length.
    private static func skippedBytes(in url: URL) throws -> Int64 {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read { try Int64.fetchOne($0, sql: "SELECT coalesce(sum(size), 0) FROM \(tableName)") } ?? 0
    }

    /// Whether a file can go in at `url`: its path, each of its names, and
    /// the name `placement` gives a staged copy beside it on another volume,
    /// within what the system takes. A carried path may be up to
    /// `longestPath` bytes, which with a folder in front of it may not fit;
    /// such a file is not placed, rather than failing the whole import.
    /// Found by Codex.
    static func fits(_ url: URL, placement: LampExclusivePlacement) -> Bool {
        let folder = url.deletingLastPathComponent().path.utf8.count
        let beside = folder + 1 + placement.stagingFolder.lastPathComponent.utf8.count + 1 + UUID().uuidString.utf8.count
        return max(url.path.utf8.count, beside) < Int(PATH_MAX)
            && url.pathComponents.allSatisfy { $0.utf8.count <= Int(NAME_MAX) }
    }

    /// A file an import placed, known by its identity on disk, so that
    /// undoing the import removes it only while it is still that file and
    /// never what another process put there since.
    ///
    /// The identity is the copy the placement moved, read just before the
    /// move (`LampExclusivePlacement.placeIdentifying`): a rename or a link
    /// keeps it, so a file put in its place in the instant after is never
    /// taken for it, even where the staged file was first copied to the
    /// destination's volume.
    ///
    /// Its bytes must still be the ones placed, too, on every volume. Where
    /// a volume reuses inodes, as exFAT and Linux's do, a file another
    /// process writes in its place the moment after this one is unlinked
    /// can take its number. The identity and the digest come from one open
    /// of the file, read rather than mapped, so a file truncated under the
    /// read is a short read and not a crash. Found by Codex. One window
    /// stays, between that read and the removal.
    public struct Placed: Sendable {
        public let url: URL
        let identity: LampExclusivePlacement.FileIdentity
        /// The digest of the bytes placed, as staging checked them.
        let digest: String

        init(_ url: URL, identity: LampExclusivePlacement.FileIdentity, digest: String) {
            (self.url, self.identity, self.digest) = (url, identity, digest)
        }

        /// Whether the file at `url` is still the one placed.
        public var isStillHere: Bool {
            guard let read = try? LampVerifiedFileRead.read(url) else { return false }
            return read.identity.place == (Int64(identity.device), UInt64(identity.inode))
                && read.digest == digest
        }

        /// Removes the file, only while it is still the one placed.
        public func removeIfStillHere() {
            if isStillHere { unlink(url.path) }
        }
    }

    /// Places each prepared file at `destination(path)`, never over
    /// anything (`placement`), and says what became of each. A path with no
    /// destination, or one too long for the system there (`fits`), is left
    /// alone as having no place here; one whose name
    /// the caller's rules say another file already holds (`isNameTaken`: a
    /// commentary's picture under another spelling, say, which its sync
    /// refuses) is left alone as other bytes, whatever is there. Each file
    /// placed is added to `placed` as it goes in, so a caller undoing a
    /// failed import has them even when this throws partway.
    public static func place(
        _ prepared: Prepared,
        destination: (_ path: String) -> URL?,
        isNameTaken: (_ destination: URL) -> Bool = { _ in false },
        placement: LampExclusivePlacement,
        placed: inout [Placed]
    ) throws -> LampModuleMediaReport {
        var report = LampModuleMediaReport()
        report.skippedForKind = prepared.skippedForKind
        for file in prepared.files {
            guard let url = destination(file.path) else {
                report.files.append(.init(path: file.path, outcome: .leftAlone(.noPlaceHere)))
                continue
            }
            guard fits(url, placement: placement) else {
                report.files.append(.init(path: file.path, outcome: .leftAlone(.noPlaceHere)))
                continue
            }
            guard !isNameTaken(url) else {
                report.files.append(.init(path: file.path, outcome: .leftAlone(.otherBytes)))
                continue
            }
            let outcome: LampModuleMediaReport.Outcome
            let result = try placement.placeIdentifying(staged: file.staged, at: url)
            switch result.outcome {
            case .placed:
                if let moved = result.moved { placed.append(Placed(url, identity: moved, digest: file.digest)) }
                outcome = .placed
            case .alreadyHere:
                outcome = .alreadyHere
            case .leftAlone(.otherBytes):
                outcome = .leftAlone(.otherBytes)
            case .leftAlone(.notAFile):
                outcome = .leftAlone(.notAFile)
            }
            report.files.append(.init(path: file.path, outcome: outcome))
        }
        return report
    }
}
