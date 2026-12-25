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
        /// Swaps two files. Unsupported unless set, as for a volume that
        /// has none; `system` has the platform's.
        package var swap: @Sendable (_ one: String, _ other: String) -> Int32 = { _, _ in ENOTSUP }

        public init(
            rename: @escaping @Sendable (String, String) -> Int32,
            link: @escaping @Sendable (String, String) -> Int32,
            plainRename: @escaping @Sendable (String, String) -> Int32 = LampPlatformFile.rename
        ) {
            self.rename = rename
            self.link = link
            self.plainRename = plainRename
        }

        public static let system: Moves = {
            var moves = Moves(rename: LampPlatformFile.renameExclusive, link: LampPlatformFile.link)
            moves.swap = LampPlatformFile.swap
            return moves
        }()

        /// Publish only where nothing is. The caller removes the staging
        /// name afterwards since a hard link leaves both names in place.
        package func moveExclusively(_ from: URL, to destination: URL) -> Int32 {
            let failure = rename(from.path, destination.path)
            return LampExclusivePlacement.isUnsupported(failure) ? link(from.path, destination.path) : failure
        }

        /// What became of a file put in another's place.
        package enum Replacement: Equatable, Sendable {
            case replaced
            /// Another file than the one expected was there. It is still
            /// there, and the staged one is not.
            case foundAnother
        }

        /// Puts `staged` in the place of the file `expected` describes, and
        /// removes it otherwise. One another writer put there meanwhile
        /// comes out in the swap and goes back. Where the volume can't swap,
        /// the place is looked at just before the rename, and a file put
        /// there in that instant is lost.
        ///
        /// One that can't go back is handed to `displaced`, and so is another
        /// file yet, put there before the first went back. Where `displaced`
        /// throws, `LeftHidden` says where the file is.
        package func replace(
            _ expected: LampFileIdentity, at place: URL, with staged: URL, displaced: (URL) throws -> Void
        ) throws -> Replacement {
            func same(_ url: URL, as file: LampFileIdentity) -> Bool {
                (try? LampFileIdentity(regularFileAt: url))?.isTheSameFile(as: file) == true
            }
            func check(_ failure: Int32) throws {
                guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
            }
            var spare = true
            defer { if spare { try? FileManager.default.removeItem(at: staged) } }
            let incoming = try LampFileIdentity(regularFileAt: staged)
            guard same(place, as: expected) else { return .foundAnother }
            let failure = swap(staged.path, place.path)
            if failure == ENOENT { return .foundAnother }
            if LampExclusivePlacement.isUnsupported(failure) {
                try check(plainRename(staged.path, place.path))
                return .replaced
            }
            try check(failure)
            if same(staged, as: expected) { return .replaced }
            // From here what is staged is the other writer's.
            spare = false
            if swap(staged.path, place.path) != 0 || !same(staged, as: incoming) {
                do { try displaced(staged) } catch { throw LeftHidden(file: staged) }
            }
            spare = true
            return same(place, as: incoming) ? .replaced : .foundAnother
        }

        /// What became of a file to be removed.
        package enum Removal: Equatable, Sendable {
            case removed
            /// Another file than the one expected was there, and still is.
            case foundAnother
        }

        /// Removes the file `expected` describes, which held `words`, and no
        /// other. It is moved aside and looked at there, where nobody else
        /// writes, so one put in its place since the last look is found and
        /// goes back. One already gone counts as removed. Without `expected`
        /// a file is known by its words alone, whenever they were saved, and
        /// a link by those of the file it leads to.
        ///
        /// A file that can't go back is handed to `displaced`. Where that
        /// throws, `LeftHidden` says where the file is.
        package func remove(
            _ expected: LampFileIdentity?, saying words: Data, at place: URL,
            removing: (URL) throws -> Void, displaced: (URL) throws -> Void
        ) throws -> Removal {
            // A volume can number a file anew when it is renamed, as exFAT
            // does, so the same words of the same date are the file too.
            func isExpected(_ url: URL) -> Bool {
                guard let expected else { return (try? Data(contentsOf: url)) == words }
                guard let found = try? LampFileIdentity(regularFileAt: url) else { return false }
                return found.isTheSameFile(as: expected)
                    || (found.isDated(as: expected) && (try? Data(contentsOf: url)) == words)
            }
            func putBack(_ aside: URL) throws {
                var failure = moveExclusively(aside, to: place)
                if LampExclusivePlacement.isUnsupported(failure), FileIdentity(of: place) == nil {
                    failure = plainRename(aside.path, place.path)
                }
                if failure != 0 {
                    do { try displaced(aside) } catch { throw LeftHidden(file: aside) }
                }
                // A link leaves both names, and so does a copy.
                try? FileManager.default.removeItem(at: aside)
            }
            guard FileIdentity(of: place) != nil else { return .removed }
            guard isExpected(place) else { return .foundAnother }
            // Nothing else has the name, so a plain rename replaces nothing.
            let aside = place.deletingLastPathComponent().appendingPathComponent(".deleting-\(UUID().uuidString)")
            let failure = plainRename(place.path, aside.path)
            if failure == ENOENT { return .removed }
            guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
            guard isExpected(aside) else {
                try putBack(aside)
                return .foundAnother
            }
            do {
                try removing(aside)
            } catch {
                try putBack(aside)
                throw error
            }
            return .removed
        }

        /// Another writer's file is under the name one was staged by, since it
        /// could be neither put back nor handed over. Whoever catches it tells
        /// the person what the file is.
        package struct LeftHidden: Error {
            package let file: URL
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
        try Self.requireRegularFile(source)
        if let held = try held(source, at: destination) { return held }
        return try place(staged: stage(copyOf: source), at: destination)
    }

    /// A copy of `source` in the staging folder, dated as it is. A copy keeps
    /// Finder's Locked flag, and could then be neither moved nor removed.
    package func stage(copyOf source: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
        let staged = stagingFolder.appendingPathComponent(UUID().uuidString)
        do {
            try fileManager.copyItem(at: source, to: staged)
        } catch {
            Self.unlock(staged)
            try? fileManager.removeItem(at: staged)
            throw error
        }
        Self.unlock(staged)
        _ = LampPlatformFile.copyModificationTime(from: source.path, to: staged.path)
        return staged
    }

    /// Lets a regular file be moved and removed: takes off Finder's Locked
    /// flag, and whatever in its access list denies deletion.
    package static func unlock(_ url: URL) {
        #if canImport(Darwin)
        let fileManager = FileManager.default
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return }
        // First, since a locked file's access list can't be changed.
        if attributes[.immutable] as? Bool == true {
            try? fileManager.setAttributes([.immutable: false], ofItemAtPath: url.path)
        }
        // Take away only what denies deletion. Another entry may be all that
        // lets the file be read.
        guard let list = acl_get_file(url.path, ACL_TYPE_EXTENDED) else { return }
        defer { acl_free(UnsafeMutableRawPointer(list)) }
        var denying: [acl_entry_t] = []
        var entry: acl_entry_t?
        var next = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(list, Int32(next), &entry) == 0, let found = entry {
            next = ACL_NEXT_ENTRY.rawValue
            var tag = ACL_UNDEFINED_TAG
            var permissions: acl_permset_t?
            guard acl_get_tag_type(found, &tag) == 0, tag == ACL_EXTENDED_DENY,
                  acl_get_permset(found, &permissions) == 0, let permissions,
                  acl_get_perm_np(permissions, ACL_DELETE) == 1 else { continue }
            denying.append(found)
        }
        guard !denying.isEmpty else { return }
        for found in denying {
            var permissions: acl_permset_t?
            guard acl_get_permset(found, &permissions) == 0, let permissions else { continue }
            acl_delete_perm(permissions, ACL_DELETE)
        }
        acl_set_file(url.path, ACL_TYPE_EXTENDED, list)
        #endif
    }

    /// Whether two files hold the same bytes, by reading both.
    package static func sameBytes(_ one: URL, _ other: URL) throws -> Bool {
        try LampSyncOpenFile.with(one) { try $0.digest() } == LampSyncOpenFile.with(other) { try $0.digest() }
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
    fileprivate static func isUnsupported(_ failure: Int32) -> Bool {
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
        return try Self.sameBytes(destination, file) ? .alreadyHere : .leftAlone(.otherBytes)
    }

    private static func requireRegularFile(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw PlacementError.notAFile(url.path) }
    }
}
