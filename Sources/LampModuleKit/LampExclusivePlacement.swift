import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif

/// Puts a file where nothing is, and never over anything.
///
/// What is already at a destination may be the person's: a file of another
/// spelling the volume takes for this one (`Map.png` for `map.png`), one put
/// there a moment ago, a folder, or a link. So a file is staged whole first,
/// and moved in only where the place is still empty (`RENAME_EXCL`). Nothing
/// at a destination is ever removed, and the final path never holds part of
/// a file. The same bytes already there count as placed. Other bytes, or
/// anything but a file, are left alone and said so.
///
/// Files are staged in `stagingFolder`, which the caller keeps out of
/// anything that reads folder dates as work: making and removing a file
/// beside its place would move that folder's date. Where the staging folder
/// is on another volume than the destination (`EXDEV`), a file is staged
/// beside its place after all, and the folder's date is put back if it does
/// not go in.
///
/// A volume without an exclusive rename, as SMB's is, or a C library without
/// one, gets a second name for the staged copy, which `link` gives only
/// where nothing is. Without links either, the place is looked at and, if
/// still empty, the staged copy is renamed in. A file put there in the
/// instant between the look and the rename would be replaced. That is the
/// one window left, where neither move is had, and the bytes at the final
/// path are still never partial.
///
/// Ported from the Mac pass's placement of a commentary's pictures, which
/// can adopt this in its place.
public struct LampExclusivePlacement: Sendable {
    /// The calls that put a file in place without replacing anything, each
    /// answering 0 or the `errno` it failed with. The system's by default; a
    /// test hands in ones that fail as a volume without them does.
    public struct Moves: Sendable {
        /// Moves a file to where nothing is (`renamex_np` with `RENAME_EXCL` on
        /// Apple, `renameat2` with `RENAME_NOREPLACE` elsewhere).
        public var rename: @Sendable (_ from: String, _ to: String) -> Int32
        /// Gives a file a second name where nothing is (`link(2)`).
        public var link: @Sendable (_ from: String, _ to: String) -> Int32
        /// Moves a file, over whatever is there (`rename(2)`). Asked only
        /// where neither of the others is supported, and only once the place
        /// is seen empty.
        public var plainRename: @Sendable (_ from: String, _ to: String) -> Int32

        public init(
            rename: @escaping @Sendable (String, String) -> Int32,
            link: @escaping @Sendable (String, String) -> Int32,
            plainRename: @escaping @Sendable (String, String) -> Int32 = LampPlatformFile.rename
        ) {
            self.rename = rename
            self.link = link
            self.plainRename = plainRename
        }

        public static let system = Moves(
            rename: LampPlatformFile.renameExclusive,
            link: LampPlatformFile.link
        )

        /// Publish only where nothing is. The caller removes the staging
        /// name afterwards since a hard link leaves both names in place.
        package func moveExclusively(_ from: URL, to destination: URL) -> Int32 {
            let failure = rename(from.path, destination.path)
            return LampExclusivePlacement.isUnsupported(failure) ? link(from.path, destination.path) : failure
        }
    }

    public enum Outcome: Equatable, Sendable {
        /// The file went in.
        case placed
        /// The same bytes were there already.
        case alreadyHere
        /// Something else is there, and was left as it is.
        case leftAlone(Reason)
    }

    public enum Reason: Equatable, Sendable {
        /// A file with other bytes.
        case otherBytes
        /// A folder, a link, or anything else that is not a file, there or
        /// where one of its folders should be.
        case notAFile
    }

    /// A file on disk, by its device and inode: what a rename or a link
    /// keeps, and a file put in its place afterwards does not have.
    public struct FileIdentity: Equatable, Sendable {
        public let device: dev_t
        public let inode: ino_t

        public init(device: dev_t, inode: ino_t) {
            self.device = device
            self.inode = inode
        }

        /// The identity of what is at `url`, a link not followed, if
        /// anything is there.
        public init?(of url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            (device, inode) = (info.st_dev, info.st_ino)
        }
    }

    public enum PlacementError: Error, Equatable {
        /// What was given to place is not a regular file: a folder or a
        /// link would go in and then not be shown by the reader.
        case notAFile(String)
    }

    public let stagingFolder: URL
    private let moves: Moves
    private let beforeMoving: (@Sendable (URL) -> Void)?

    /// `beforeMoving` runs between staging and the move, with the
    /// destination, for a test to put something in the place mid-placement.
    public init(stagingFolder: URL, moves: Moves = .system, beforeMoving: (@Sendable (URL) -> Void)? = nil) {
        self.stagingFolder = stagingFolder
        self.moves = moves
        self.beforeMoving = beforeMoving
    }

    /// Places a copy of the file at `source`, which is left as it is.
    public func place(copyOf source: URL, at destination: URL) throws -> Outcome {
        let fileManager = FileManager.default
        try Self.requireRegularFile(source)
        if let held = try held(source, at: destination) { return held }
        try fileManager.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
        let staged = stagingFolder.appendingPathComponent(UUID().uuidString)
        try fileManager.copyItem(at: source, to: staged)
        return try place(staged: staged, at: destination)
    }

    /// Places `staged`, a file the caller made for this in `stagingFolder`,
    /// and removes it whatever happens.
    public func place(staged: URL, at destination: URL) throws -> Outcome {
        try placeIdentifying(staged: staged, at: destination).outcome
    }

    /// `place(staged:at:)`, and for a file that went in, the identity of the
    /// copy moved there, read just before the move: a rename or a link keeps
    /// it, so a file another process puts there in the instant after is
    /// never taken for this one, even where the staged file had to be
    /// copied to the destination's volume first, which gives it a new one.
    public func placeIdentifying(staged: URL, at destination: URL) throws -> (outcome: Outcome, moved: FileIdentity?) {
        let fileManager = FileManager.default
        var incoming = staged
        var folderDate: Date?
        var placed = false
        let folder = destination.deletingLastPathComponent()
        defer {
            try? fileManager.removeItem(at: incoming)
            if !placed, let folderDate {
                try? fileManager.setAttributes([.modificationDate: folderDate], ofItemAtPath: folder.path)
            }
        }
        try Self.requireRegularFile(incoming)
        if let held = try held(incoming, at: destination) { return (held, nil) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        beforeMoving?(destination)
        var moved = FileIdentity(of: incoming)
        // An exclusive rename, or a link where there is none. Either may be
        // the one to say the staging folder is on another volume: the link
        // does where the C library has no exclusive rename.
        var failure = moves.moveExclusively(incoming, to: destination)
        if failure == EXDEV {
            folderDate = (try? fileManager.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
            let beside = folder.appendingPathComponent("\(stagingFolder.lastPathComponent)-\(UUID().uuidString)")
            try fileManager.moveItem(at: incoming, to: beside)
            incoming = beside
            // A copy on the destination's volume: a file of its own.
            moved = FileIdentity(of: incoming)
            failure = moves.moveExclusively(incoming, to: destination)
        }
        if Self.isUnsupported(failure) {
            if let held = try held(incoming, at: destination) {
                placed = held == .alreadyHere
                return (held, nil)
            }
            failure = moves.plainRename(incoming.path, destination.path)
        }
        if failure == 0 {
            placed = true
            return (.placed, moved)
        }
        guard failure == EEXIST, let held = try held(incoming, at: destination) else {
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        // Put there by someone else while this staged: the folder did
        // change, and its date says so, so it is not put back. Otherwise
        // anything else they added beside it would wait, unseen, for an
        // unrelated change.
        placed = held == .alreadyHere
        return (held, nil)
    }

    /// The `errno` a volume answers for a call it does not support.
    /// `ENOSYS` is a C library without `renameat2`.
    private static func isUnsupported(_ failure: Int32) -> Bool {
        failure == ENOTSUP || failure == EINVAL || failure == EPERM || failure == EOPNOTSUPP || failure == ENOSYS
    }

    /// What is at `destination`, if anything: nil only for nothing there,
    /// `alreadyHere` for the same bytes as `file`, and otherwise why it is
    /// left alone. A link is never followed. A place that cannot be looked
    /// at throws rather than reading as empty: the fallback without an
    /// exclusive rename would otherwise replace what it could not see.
    /// Both files are read through a descriptor, not a mapping, so one
    /// truncated while it is compared is a short read, not a crash
    /// (`decisions/0012`).
    private func held(_ file: URL, at destination: URL) throws -> Outcome? {
        var info = stat()
        guard lstat(destination.path, &info) == 0 else {
            let failure = errno
            if failure == ENOENT { return nil }
            // A file where one of its folders should be: occupied, as a
            // folder in its own place is, not a failure of the whole
            // import. Found by Codex.
            if failure == ENOTDIR { return .leftAlone(.notAFile) }
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return .leftAlone(.notAFile) }
        let here = try LampSyncOpenFile.with(destination) { try $0.digest() }
        let incoming = try LampSyncOpenFile.with(file) { try $0.digest() }
        return here == incoming ? .alreadyHere : .leftAlone(.otherBytes)
    }

    private static func requireRegularFile(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw PlacementError.notAFile(url.path) }
    }
}
