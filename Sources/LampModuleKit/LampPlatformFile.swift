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

/// Each call of core's file layer whose body differs by platform, behind a
/// signature with no C types in it, so another platform's body is written
/// against the same interface.
///
/// Off Apple, what cannot be asked is unknown, never absent: a file's
/// extended attributes and resource fork are unknown (nil), so a caller
/// deleting a file on the strength of its digest keeps it; and no
/// filesystem is named, so no filesystem's identity is trusted and sync
/// rereads every file. Apple's answers are measured against these
/// filesystems and attribute names, and nobody has measured another's.
///
/// `@usableFromInline` only so `LampExclusivePlacement.Moves`'s public
/// initialiser can default to the system's calls.
@usableFromInline
enum LampPlatformFile {
    // MARK: - Moves that never replace

    /// Moves `from` to `to` only where nothing is at `to`: 0, or the
    /// `errno` it failed with, `EEXIST` for a place already taken.
    ///
    /// `renamex_np` with `RENAME_EXCL` on Apple. Off Apple, `renameat2` with
    /// `RENAME_NOREPLACE`, which Linux has had since 3.15 and glibc since
    /// 2.28, but which Swift's Glibc module does not declare, so it is found
    /// at run time. A C library without it answers `ENOSYS`, and a
    /// filesystem without the flag `EINVAL`: both unsupported, so a
    /// placement falls back to a link.
    static func renameExclusive(_ from: String, _ to: String) -> Int32 {
        #if canImport(Darwin)
        return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
        #else
        guard let renameat2 = renameat2 else { return ENOSYS }
        return renameat2(AT_FDCWD, from, AT_FDCWD, to, renameNoReplace) == 0 ? 0 : errno
        #endif
    }

    /// Swaps what is at two paths in one step, so nothing at either is lost:
    /// 0, or the `errno`, `ENOENT` where either is empty. `renamex_np` with
    /// `RENAME_SWAP` on Apple, `renameat2` with `RENAME_EXCHANGE` elsewhere,
    /// and unsupported where `renameExclusive` can be.
    static func swap(_ one: String, _ other: String) -> Int32 {
        #if canImport(Darwin)
        return renamex_np(one, other, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
        #else
        guard let renameat2 = renameat2 else { return ENOSYS }
        return renameat2(AT_FDCWD, one, AT_FDCWD, other, renameExchange) == 0 ? 0 : errno
        #endif
    }

    #if !canImport(Darwin)
    private typealias RenameAt2 = @convention(c) (
        Int32, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, UInt32
    ) -> Int32

    private static let renameat2: RenameAt2? = dlsym(nil, "renameat2").map {
        unsafeBitCast($0, to: RenameAt2.self)
    }

    /// `RENAME_NOREPLACE`, from `linux/fs.h`, which no Swift module brings in.
    private static let renameNoReplace: UInt32 = 1
    /// `RENAME_EXCHANGE`, from the same.
    private static let renameExchange: UInt32 = 2
    #endif

    /// `rename(2)`, over whatever is at `to`: 0, or the `errno`.
    @usableFromInline
    static func rename(_ from: String, _ to: String) -> Int32 {
        #if canImport(Darwin)
        return Darwin.rename(from, to) == 0 ? 0 : errno
        #elseif canImport(Glibc)
        return Glibc.rename(from, to) == 0 ? 0 : errno
        #elseif canImport(Musl)
        return Musl.rename(from, to) == 0 ? 0 : errno
        #elseif canImport(Android)
        return Android.rename(from, to) == 0 ? 0 : errno
        #endif
    }

    /// `link(2)`, which gives a file a second name only where nothing is:
    /// 0, or the `errno`.
    static func link(_ from: String, _ to: String) -> Int32 {
        #if canImport(Darwin)
        return Darwin.link(from, to) == 0 ? 0 : errno
        #elseif canImport(Glibc)
        return Glibc.link(from, to) == 0 ? 0 : errno
        #elseif canImport(Musl)
        return Musl.link(from, to) == 0 ? 0 : errno
        #elseif canImport(Android)
        return Android.link(from, to) == 0 ? 0 : errno
        #endif
    }

    // MARK: - What a path holds

    /// The `errno` `LampFileIdentity(regularFileAt:)` throws for a path that
    /// holds something other than a regular file: `EFTYPE` on Apple. Linux
    /// has no such code, and `EINVAL` stands in. Nothing in core reads it:
    /// `LampVerifiedFileRead` asks the path's type itself.
    static let notARegularFile: Int32 = {
        #if canImport(Darwin)
        return EFTYPE
        #else
        return EINVAL
        #endif
    }()

    /// Gives `to` the access and modification times of `from`, to the
    /// nanosecond, following neither if it is a link: 0, or the `errno`.
    /// Apple's `stat` names the times `st_atimespec` and `st_mtimespec`, and
    /// Linux's `st_atim` and `st_mtim`.
    static func copyModificationTime(from: String, to: String) -> Int32 {
        var info = stat()
        guard fstatat(AT_FDCWD, from, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return errno }
        #if canImport(Darwin)
        var times = [info.st_atimespec, info.st_mtimespec]
        #else
        var times = [info.st_atim, info.st_mtim]
        #endif
        return utimensat(AT_FDCWD, to, &times, AT_SYMLINK_NOFOLLOW) == 0 ? 0 : errno
    }

    // MARK: - Extended attributes

    /// The name of the extended attribute that holds a resource fork, where
    /// files have one.
    static var resourceForkAttribute: String? {
        #if canImport(Darwin)
        return XATTR_RESOURCEFORK_NAME
        #else
        return nil
        #endif
    }

    /// The names of the extended attributes on the open file, or nil where
    /// they could not be listed, or are not asked off Apple.
    static func attributeNames(descriptor: Int32) -> [String]? {
        #if canImport(Darwin)
        let size = flistxattr(descriptor, nil, 0, 0)
        guard size >= 0 else { return nil }
        guard size > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: size)
        guard flistxattr(descriptor, &buffer, size, 0) == size else { return nil }
        // By bit pattern, said so. Darwin hands the names back as signed
        // `CChar`, and the plain value conversion traps on any byte above 0x7F
        // — a name with one non-ASCII letter would crash the app rather than
        // keep the file. The `map(UInt8.init)` this replaced did not trap,
        // but only because of the overload the compiler picked in that exact
        // expression; the same conversion typed as a function does trap.
        // Which one is chosen is not something to leave to inference.
        return buffer.split(separator: 0).map {
            String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        #else
        return nil
        #endif
    }

    /// The bytes of the open file's extended attribute `name`, or nil where
    /// they could not be read, or are not asked off Apple.
    static func attributeValue(descriptor: Int32, name: String) -> [UInt8]? {
        #if canImport(Darwin)
        let size = fgetxattr(descriptor, name, nil, 0, 0, 0)
        guard size >= 0 else { return nil }
        var value = [UInt8](repeating: 0, count: size)
        guard size == 0 || fgetxattr(descriptor, name, &value, size, 0, 0) == size else { return nil }
        return value
        #else
        return nil
        #endif
    }

    /// Whether the open file's extended attribute `name` is there with
    /// anything in it, or nil where that could not be asked, or is not off
    /// Apple. `fgetxattr` answers -1 both for "not there" and for "not
    /// allowed to look", and only the first means there is nothing to lose.
    static func hasAttribute(descriptor: Int32, name: String) -> Bool? {
        #if canImport(Darwin)
        let size = fgetxattr(descriptor, name, nil, 0, 0, 0)
        if size >= 0 { return size > 0 }
        return errno == ENOATTR ? false : nil
        #else
        return nil
        #endif
    }

    // MARK: - Filesystems

    /// What `fstatfs` calls the filesystem the open file or folder is on,
    /// lowercased, or nil where it cannot be asked, or is not off Apple.
    static func filesystemName(descriptor: Int32) -> String? {
        #if canImport(Darwin)
        var info = statfs()
        guard fstatfs(descriptor, &info) == 0 else { return nil }
        return withUnsafeBytes(of: &info.f_fstypename) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self).lowercased()
        }
        #else
        return nil
        #endif
    }

    /// The same of the filesystem holding `path`.
    static func filesystemName(path: UnsafePointer<CChar>) -> String? {
        #if canImport(Darwin)
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return withUnsafeBytes(of: &info.f_fstypename) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self).lowercased()
        }
        #else
        return nil
        #endif
    }

    /// Clones the open file to `path`, which must not exist, where the
    /// filesystem can: true if it did. A clone of an open regular file
    /// cannot come out as anything else. Off Apple, never: the caller copies.
    static func clone(descriptor: Int32, to path: UnsafePointer<CChar>) -> Bool {
        #if canImport(Darwin)
        return fclonefileat(descriptor, AT_FDCWD, path, 0) == 0
        #else
        return false
        #endif
    }
}

/// Access to a file or folder a sandboxed app was handed by a picker, held
/// from `init` until `end()`. Off Apple there is no such scope, and this
/// holds nothing.
public struct LampSecurityScope: Sendable {
    /// The URL whose scope this began, and must end.
    private let begun: URL?

    public init(_ url: URL) {
        #if canImport(Darwin)
        begun = url.startAccessingSecurityScopedResource() ? url : nil
        #else
        begun = nil
        #endif
    }

    public func end() {
        #if canImport(Darwin)
        begun?.stopAccessingSecurityScopedResource()
        #endif
    }
}

/// Runs `body`, letting go of what it autoreleased when it returns rather
/// than when the thread's pool next drains. Only Objective-C's runtime
/// autoreleases; elsewhere this only runs `body`.
func withAutoreleasePool<Result>(_ body: () throws -> Result) rethrows -> Result {
    #if canImport(ObjectiveC)
    return try autoreleasepool(invoking: body)
    #else
    return try body()
    #endif
}
