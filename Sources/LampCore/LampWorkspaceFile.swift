#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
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

/// One of Lamp's own files in a workspace, read and written without following
/// a link: what a writing's files are compared with after a turn, and how
/// they are put back. A file is named by its path in the workspace, and each
/// folder on the way is opened from the one before it, never through a link,
/// starting at the writing's library (`<library>/AgentWorkspaces/Writing/<folder>`),
/// so neither a folder in the writing nor one between it and the library
/// made a link can lead a read or a write out of the writing.
///
/// Limits, a sentence each:
/// - The library folder itself is opened as it is, a link included: where
///   the library lives is the person's choice, not the agent's.
/// - Preparing a workspace finds its folder plain from the library down
///   before writing, then writes most of its files (the identifier, the
///   draft, the brief, the skill copies) by path, so a folder above made a
///   link in the moment between would take those writes with it.
/// - Each file is checked as it is reached, so something swapped in after
///   that and before the rename that replaces it is replaced along with it,
///   never written through.
/// - A file inside a skill's copy is read by its path once the copy's
///   folders were found plain (`digest(of:budget:)`), so a folder in a copy
///   swapped for a link between the listing and the read can lead that one
///   read elsewhere; it is only read, within the check's budget, and the
///   copy is replaced.
/// - The sources a skill copy is compared with, Lamp's bundle and the
///   library's catalogue, are read outside the budget: they are not the
///   workspace's, and the agent doesn't write them.
/// - Once a check's budget is spent, what is left is told by size, identity
///   and date, so a copy Lamp made can be counted as changed and replaced,
///   and a file the turn left alone can be named as changed by it.
/// - A writing's skill selection is read whole, outside the budget, as
///   everywhere else it is read.
/// - Finding the writings' folder first moves an earlier library's
///   `Devotionals` folder to `Writing` by path, once per process, before
///   anything here is opened, so that move follows a link.
public enum LampWorkspaceFile {
    /// Past this size a file is told by its size, identity and date rather
    /// than read: none of Lamp's comes near it, so it is never one Lamp
    /// wrote, and reading it whole at each turn's start and end would cost
    /// what the agent chose.
    public static let digestByteLimit: Int64 = 16 << 20

    /// How much of a workspace one check may read: what Lamp makes there is
    /// far less, and without a bound an agent's files could make each turn's
    /// start and end read as much as it chose. Once spent, a file is told by
    /// size, identity and date, as one past `digestByteLimit` is, which never
    /// matches anything Lamp made, so a copy holding it is replaced. Used by
    /// one check, on one actor, at a time.
    public final class ReadBudget: @unchecked Sendable {
        /// 32 MiB. Lamp's bundled skills come to about 616 KB, copied into
        /// two provider folders and each copy read once per check: about
        /// 1.2 MB, with the instructions and launch files a few KB more. A
        /// writer's own skills are made in Lamp's editor, a file of at most
        /// 256 KB. So 32 MiB leaves room for many of those, and bounds a
        /// check that could otherwise read some 64 GiB (4,096 entries a
        /// copy, each up to `digestByteLimit`).
        public static let perCheck: Int64 = 32 << 20
        public private(set) var remaining: Int64
        public private(set) var spent: Int64 = 0
        public init(_ bytes: Int64 = perCheck) { remaining = bytes }
        func spend(_ bytes: Int64) {
            spent += bytes
            remaining -= bytes
        }
    }

    /// Why a file's folder couldn't be opened.
    public enum FolderRefusal: Error, Equatable {
        /// A folder on the way isn't there (and wasn't to be made).
        case missing
        /// A folder on the way is a link, or not a folder.
        case notAPlainFolder(String)
        /// Anything else, with the part it happened at.
        case failed(String)
    }

    /// Where a workspace's folders are opened from, and the parts from there
    /// down to it: a writing's from its library, through `AgentWorkspaces`
    /// and `Writing`; any other folder from the one it is in.
    static func chain(of workspace: URL) -> (root: String, parts: [String]) {
        let folder = workspace.standardizedFileURL
        guard LampWritingWorkspace.isWritingWorkspace(folder) else {
            return (folder.deletingLastPathComponent().path, [folder.lastPathComponent])
        }
        let parts = Array(folder.pathComponents.suffix(3))
        return (folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path, parts)
    }

    /// The workspace's own folder, opened from its library one part at a
    /// time with no link followed (`chain(of:)`); with `creating`, missing
    /// folders on the way are made. The caller closes the descriptor.
    public static func openWorkspace(_ workspace: URL, creating: Bool) -> Result<Int32, FolderRefusal> {
        let (root, parts) = chain(of: workspace)
        let start = open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard start >= 0 else { return .failure(errno == ENOENT ? .missing : .failed(root)) }
        return walk(from: start, through: parts, creating: creating)
    }

    /// Opens each of `parts` in turn from `folder`, which it takes over,
    /// never following a link.
    private static func walk(from folder: Int32, through parts: [String], creating: Bool) -> Result<Int32, FolderRefusal> {
        var folder = folder
        for part in parts {
            guard !part.isEmpty, part != ".", part != ".." else { close(folder); return .failure(.failed(part)) }
            var next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0, errno == ENOENT {
                guard creating else { close(folder); return .failure(.missing) }
                guard mkdirat(folder, part, 0o755) == 0 || errno == EEXIST else { close(folder); return .failure(.failed(part)) }
                next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            close(folder)
            guard next >= 0 else { return .failure(.notAPlainFolder(part)) }
            folder = next
        }
        return .success(folder)
    }

    /// The folder `relative` is in, opened from the writing's library one
    /// part at a time with no link followed (`openWorkspace`), and the
    /// file's name in it. With `creating`, a missing folder on the way is
    /// made. The caller closes the descriptor.
    public static func openFolder(
        of relative: String, in workspace: URL, creating: Bool
    ) -> Result<(folder: Int32, name: String), FolderRefusal> {
        // On the slash's code point, never as Characters: a part that
        // starts with a combining mark is one Character with the slash
        // before it, which would hand `openat` a name with a slash in it,
        // where only the last part is kept from following a link.
        var parts = relative.unicodeScalars.split(separator: "/").map { String(String.UnicodeScalarView($0)) }
        guard let name = parts.popLast(), !parts.contains(".."), name != "..", name != "." else { return .failure(.failed(relative)) }
        switch openWorkspace(workspace, creating: creating) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let start):
            return walk(from: start, through: parts, creating: creating).map { ($0, name) }
        }
    }

    /// Whether the file at `relative` in `workspace` is a plain file holding
    /// exactly `bytes`. A link, a folder, a missing file, or one behind a
    /// linked folder holds nothing; a file of another size is not read.
    public static func holds(_ bytes: Data, at relative: String, in workspace: URL) -> Bool {
        guard case .success(let (folder, name)) = openFolder(of: relative, in: workspace, creating: false) else { return false }
        defer { close(folder) }
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == bytes.count else { return false }
        // Not blocking: what is there may have been swapped for a pipe.
        let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return false }
        defer { close(file) }
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        var read = Data(count: bytes.count)
        let count = read.withUnsafeMutableBytes { systemRead(file, $0.baseAddress, bytes.count) }
        guard count == bytes.count else { return false }
        // One more byte read is a file that grew meanwhile.
        var extra: UInt8 = 0
        return systemRead(file, &extra, 1) == 0 && read == bytes
    }

    /// What is at `relative` in `workspace`, as a digest (`digest(in:named:budget:)`);
    /// behind a folder that is a link, a value saying so. Nil where nothing
    /// is there.
    public static func digest(at relative: String, in workspace: URL, budget: ReadBudget? = nil) -> String? {
        switch openFolder(of: relative, in: workspace, creating: false) {
        case .success(let (folder, name)):
            defer { close(folder) }
            return digest(in: folder, named: name, budget: budget)
        case .failure(.missing): return nil
        case .failure(let refusal): return "unreachable:\(refusal)"
        }
    }

    /// What is at `url`, as `digest(in:named:budget:)` reads it, its folders
    /// taken as they are: for entries inside a folder already found plain.
    public static func digest(of url: URL, budget: ReadBudget? = nil) -> String? {
        let folder = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        defer { close(folder) }
        return digest(in: folder, named: url.lastPathComponent, budget: budget)
    }

    /// What is at `name` in `folder`, as a digest: of the bytes of a plain
    /// file, read in pieces, up to `digestByteLimit` and what is left of
    /// `budget`, and told by size, identity and date past either; of where
    /// a link points; or of the kind of anything else. Nil where nothing is
    /// there.
    static func digest(in folder: Int32, named name: String, budget: ReadBudget? = nil) -> String? {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        let limit = min(digestByteLimit, budget?.remaining ?? digestByteLimit)
        switch info.st_mode & S_IFMT {
        case S_IFREG where Int64(info.st_size) > limit:
            return large(info)
        case S_IFREG:
            // Not blocking: what is there may have been swapped for a pipe.
            let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { return "unreadable" }
            defer { close(file) }
            guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return "kind:\(info.st_mode & S_IFMT)" }
            var hasher = SHA256()
            var buffer = [UInt8](repeating: 0, count: 1 << 16)
            var total: Int64 = 0
            defer { budget?.spend(total) }
            while true {
                // Never more than one byte past the limit, which says the
                // file grew past it as it was read.
                let wanted = Int(min(Int64(buffer.count), limit + 1 - total))
                let count = buffer.withUnsafeMutableBytes { systemRead(file, $0.baseAddress, wanted) }
                if count < 0 { return "unreadable" }
                if count == 0 { break }
                total += Int64(count)
                if total > limit { return fstat(file, &info) == 0 ? large(info) : "unreadable" }
                hasher.update(data: buffer[0..<count])
            }
            return "file:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
        case S_IFLNK:
            var target = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let count = readlinkat(folder, name, &target, Int(PATH_MAX))
            let bytes = count > 0 ? Data(bytes: target, count: count) : Data()
            return "link:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        default:
            return "kind:\(info.st_mode & S_IFMT)"
        }
    }

    private static func large(_ info: stat) -> String {
        let time = modificationTime(info)
        return "large:\(info.st_size):\(info.st_ino):\(time.seconds).\(time.nanoseconds)"
    }
}
