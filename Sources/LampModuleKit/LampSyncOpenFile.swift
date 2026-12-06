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
#endif

/// A file a pass is holding open, so that everything it needs to know comes
/// from the one file rather than from several resolutions of a path.
///
/// `Documentation/decisions/0012`. A pass used to ask a path what it held, open
/// it to hash it, and open it again to copy it — three walks of the same
/// directories, which a reviewer found three different ways of disagreeing.
/// What is here instead is one `open`, and the identity, the kind of file and
/// the bytes all taken from that descriptor.
///
/// Two things it does **not** do, both written down in `0012`:
///
/// - `O_NOFOLLOW` refuses a symbolic link as the *last* component only. A
///   directory on the way replaced between a caller's two calls is not caught
///   by this; catching it needs `openat` relative to a descriptor on the
///   library root, which needs a refusal the plan can carry.
/// - The copy it writes is a path afterwards, read by the store and by the
///   read-back confirmation. It is in the pass's own scratch directory, which
///   is out of the library but not out of reach of another process of the same
///   user.
struct LampSyncOpenFile {
    private let descriptor: Int32
    private let url: URL

    /// Opens `url` and hands it to `body`, closing it afterwards however that
    /// ends.
    ///
    /// Synchronous on purpose. Both callers — `LampSyncLocalFiles.describe`
    /// and the upload loop — are done with the file before they await
    /// anything, so nothing has to hold a descriptor across a suspension.
    /// The descriptor is closed when `body` returns, so a `LampSyncOpenFile`
    /// that escapes the closure holds a number the system is free to give to
    /// another file — at which point it would answer about that one. The type
    /// is **internal** for that reason: the two callers that want it are in
    /// this module, and an escape hatch nobody needs is not worth making
    /// public. A `~Copyable` value with a closing `deinit` would enforce it,
    /// and costs the testing macros their view of the value
    /// (`Documentation/decisions/0012`).
    /// - Parameter followingLinks: whether to open what a symbolic link
    ///   points at. **A gather must**, and an upload must not.
    ///
    ///   Refusing a link looks like the safer default and is not. A gather
    ///   that refuses one leaves the path out of the plan's locals, which
    ///   reads as "this client does not hold it" — so the plan schedules a
    ///   download and the install writes the server's bytes *through* the
    ///   link, into whatever it points at. That is worse than publishing it,
    ///   and it is `0010`'s rejection of refusing in `describe`. The place a
    ///   refusal is safe is the upload, where it is a reported failure and
    ///   nothing else follows from it.
    static func with<T>(
        _ url: URL,
        followingLinks: Bool = false,
        _ body: (LampSyncOpenFile) throws -> T
    ) throws -> T {
        let descriptor = try url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { throw Failure.cannotBeOpened(errno: EINVAL) }
            // `O_NONBLOCK`, so that opening is not where this waits. A
            // named pipe with no writer blocks an ordinary open for as long
            // as nobody writes to it — and a pass that met one where it
            // expected a file would stop there, for ever, rather than
            // reporting that the path holds something it will not publish.
            // On a regular file the flag changes nothing.
            let flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK | (followingLinks ? 0 : O_NOFOLLOW)
            let opened = open(path, flags)
            guard opened >= 0 else { throw Failure.cannotBeOpened(errno: errno) }
            return opened
        }
        let file = LampSyncOpenFile(descriptor: descriptor, url: url)
        defer { close(descriptor) }
        return try body(file)
    }

    private init(descriptor: Int32, url: URL) {
        self.descriptor = descriptor
        self.url = url
    }

    /// Which file this is, from the descriptor rather than from the path.
    func identity() throws -> LampFileIdentity {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw Failure.cannotBeRead(errno: errno)
        }
        return LampFileIdentity(info)
    }

    /// Whether this file carries a resource fork with anything in it.
    ///
    /// The digest is of the data fork, and the stores write the data fork:
    /// a resource fork is neither hashed nor uploaded. A caller deleting the
    /// file on the strength of the digest would delete the fork with it, and
    /// a download could never put it back.
    func hasResourceFork() -> Bool? {
        hasAttribute(XATTR_RESOURCEFORK_NAME)
    }

    /// Whether this file carries an extended attribute that is not on the
    /// list of ones the system writes for itself — or nil where they could
    /// not be listed.
    ///
    /// No store carries extended attributes, so a download brings back the
    /// bytes and nothing else. Finder tags, Finder comments, and whatever an
    /// app the reader uses writes next would all be lost; checking for each by
    /// name was the same hunt, one review round at a time. So this is a list
    /// of what is known to be safe to lose, never a list of what is known not
    /// to be — `LampSyncIdentityTrust`'s rule for filesystems, for the same
    /// reason: an attribute nobody here has thought about keeps the file.
    func hasAttributesNoStoreKeeps() -> Bool? {
        #if canImport(Darwin)
        let size = flistxattr(descriptor, nil, 0, 0)
        guard size >= 0 else { return nil }
        guard size > 0 else { return false }
        var buffer = [CChar](repeating: 0, count: size)
        guard flistxattr(descriptor, &buffer, size, 0) == size else { return nil }
        // By bit pattern, said so. Darwin hands the names back as signed
        // `CChar`, and the plain value conversion traps on any byte above 0x7F
        // — a name with one non-ASCII letter would crash the app rather than
        // keep the file. The `map(UInt8.init)` this replaced did not trap,
        // but only because of the overload the compiler picked in that exact
        // expression; the same conversion typed as a function does trap.
        // Which one is chosen is not something to leave to inference.
        let names = buffer.split(separator: 0).map {
            String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        for name in names {
            if name == LampVerifiedFileRead.finderInfoName {
                guard let value = attributeValue(name),
                      LampVerifiedFileRead.finderInfoIsSafeToLose(value)
                else { return true }
                continue
            }
            if !LampVerifiedFileRead.isSafeToLose(attributeNamed: name) { return true }
        }
        return false
        #else
        return false
        #endif
    }

    /// The bytes of the extended attribute `name`, or nil where they could
    /// not be read.
    private func attributeValue(_ name: String) -> [UInt8]? {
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

    /// Whether the extended attribute `name` is here with anything in it —
    /// or nil where that could not be asked. `fgetxattr` answers -1 both for
    /// "not there" and for "not allowed to look", and only the first means
    /// there is nothing to lose.
    private func hasAttribute(_ name: String) -> Bool? {
        #if canImport(Darwin)
        let size = fgetxattr(descriptor, name, nil, 0, 0, 0)
        if size >= 0 { return size > 0 }
        return errno == ENOATTR ? false : nil
        #else
        return false
        #endif
    }

    /// The file's type from the descriptor, or nil where `fstat` itself
    /// failed — which is a file that could not be read, not one that is not
    /// a file.
    func fileType() -> mode_t? {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        return info.st_mode & S_IFMT
    }

    /// What `fstatfs` calls the filesystem this file is on — from the
    /// descriptor, so it is the volume the bytes were read from, not whatever
    /// is mounted at the path by the time anyone asks.
    func filesystemName() -> String? {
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

    /// Whether this is an ordinary file — not a directory, a socket or a
    /// device. A symbolic link never gets this far: `O_NOFOLLOW` refuses one
    /// at `open`.
    ///
    /// A hard link **is** ordinary. A workspace's context files are links
    /// into a store of content-addressed objects, so a published file whose
    /// link count is above one is normal.
    var isOrdinaryFile: Bool {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG
    }

    /// SHA-256 of this file's bytes, read from the descriptor.
    ///
    /// Read rather than mapped. A mapping of a file that is truncated under it
    /// raises SIGBUS and takes the process with it, and since `0008` these are
    /// live files in the library that a pane or an agent may be writing; a
    /// read that runs out of file is a short read.
    func digest() throws -> String {
        var hash = SHA256()
        try eachRunOfBytes { bytes in hash.update(bufferPointer: bytes) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Reads the whole file from the start, handing each run of bytes to
    /// `take`.
    ///
    /// The buffer is allocated once per call, uninitialised, and no bigger
    /// than the file. Zeroing a fixed 256 KB for each of fourteen thousand
    /// candidates — most of them a few kilobytes — cost four times what
    /// mapping them had, which is what the first version of this did.
    private func eachRunOfBytes(_ take: (UnsafeRawBufferPointer) throws -> Void) throws {
        // What it is, before anything is asked of it. Nothing but an ordinary
        // file is read: a character device never reaches the end of itself —
        // `/dev/zero` would be read until the disk filled or the pass was
        // killed — a pipe cannot be seeked at all, and a directory read is an
        // error on some filesystems and a surprise on others. Asked first so
        // that what comes back names the thing that is wrong, rather than
        // whichever syscall happened to refuse first.
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw Failure.cannotBeRead(errno: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.notAnOrdinaryFile }
        guard lseek(descriptor, 0, SEEK_SET) >= 0 else {
            throw Failure.cannotBeRead(errno: errno)
        }
        let size = Int(clamping: info.st_size)
        let capacity = max(1, min(size == 0 ? 1 : size, 1 << 18))
        let buffer = UnsafeMutableRawBufferPointer.allocate(
            byteCount: capacity, alignment: MemoryLayout<UInt64>.alignment
        )
        defer { buffer.deallocate() }
        while true {
            let count = read(descriptor, buffer.baseAddress, buffer.count)
            if count == 0 { break }
            guard count > 0 else {
                if errno == EINTR { continue }
                throw Failure.cannotBeRead(errno: errno)
            }
            try take(UnsafeRawBufferPointer(rebasing: buffer[..<count]))
        }
    }

    /// Copies this file's bytes to `destination`, which must not exist.
    ///
    /// Cloned where the filesystem can, which on APFS moves no bytes. A clone
    /// of an open regular file cannot come out as anything else, which is the
    /// point: a path that changed under the copy cannot make the copy
    /// something other than this file.
    func copy(into destination: URL) throws {
        let cloned = destination.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            #if canImport(Darwin)
            return fclonefileat(descriptor, AT_FDCWD, path, 0)
            #else
            return -1
            #endif
        }
        if cloned == 0 { return }

        // No clone: another volume, or a filesystem without them.
        let out = try destination.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { throw Failure.cannotBeWritten(errno: EINVAL) }
            let opened = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard opened >= 0 else { throw Failure.cannotBeWritten(errno: errno) }
            return opened
        }
        defer { close(out) }
        try eachRunOfBytes { bytes in
            var written = 0
            while written < bytes.count {
                let wrote = write(out, bytes.baseAddress!.advanced(by: written), bytes.count - written)
                guard wrote > 0 else {
                    if errno == EINTR { continue }
                    throw Failure.cannotBeWritten(errno: errno)
                }
                written += wrote
            }
        }
    }

    enum Failure: Error, Equatable {
        case cannotBeOpened(errno: Int32)
        case cannotBeRead(errno: Int32)
        case cannotBeWritten(errno: Int32)
        /// The path holds something a pass will not publish: a directory, a
        /// socket, a device. A symbolic link never reaches this — it is
        /// refused at the open, where `followingLinks` is false.
        case notAnOrdinaryFile

        /// Whether this says the file is not there, as against there and
        /// unreadable. A pass reports the first as a file that changed under
        /// it and the second as a failure.
        var namesAMissingFile: Bool {
            switch self {
            case .cannotBeOpened(let code): code == ENOENT || code == ENOTDIR
            case .cannotBeRead, .cannotBeWritten, .notAnOrdinaryFile: false
            }
        }

        /// Whether this says the path holds something a pass will not
        /// publish: a symbolic link, which `O_NOFOLLOW` refuses with `ELOOP`.
        var namesALink: Bool {
            switch self {
            case .cannotBeOpened(let code): code == ELOOP
            case .cannotBeRead, .cannotBeWritten, .notAnOrdinaryFile: false
            }
        }

        /// Whether this says the path holds something other than an ordinary
        /// file — a link included, which is the same answer to a pass.
        var namesSomethingUnpublishable: Bool {
            self == .notAnOrdinaryFile || namesALink
        }
    }
}

/// What one open of a file said about it: which file it was, and the digest
/// of its bytes — for a caller outside this module that is about to act on
/// the answer.
///
/// The Mac deletes a reader's source on the strength of a digest matching
/// what it uploaded. Hashing a path and then asking the path who it is are
/// two resolutions that can name two files, which is how a review found it
/// binding one file's verified bytes to another's identity. Both come from a
/// single descriptor here (`Documentation/decisions/0012`).
///
/// The descriptor itself stays inside this module, for `0012`'s reason: one
/// that escapes its closure names whatever the system gives the number to
/// next. Only the answer leaves, and it can only be made by reading —
/// there is no public initialiser.
public struct LampVerifiedFileRead: Equatable, Sendable {
    public let identity: LampFileIdentity
    public let digest: String
    /// Whether this file's identity can be trusted to say its bytes have not
    /// changed since — `LampSyncIdentityTrust`, `decisions/0007`.
    ///
    /// A caller that will act on the identity alone later, as the Mac's
    /// offload does when it deletes a source it read earlier, must not where
    /// this is false. On exFAT there is no change time in the format, and a
    /// share can mirror the write time into it, so a file rewritten at the
    /// same size with its date put back keeps an identity that matches.
    public let identityIsTrusted: Bool
    /// Whether the file has a resource fork with anything in it. Neither the
    /// digest nor any store carries one, so a caller deleting on the strength
    /// of the digest must not where this is true: the fork would be gone, and
    /// no download could bring it back.
    public let hasResourceFork: Bool
    /// Whether the file carries any extended attribute not known to be safe
    /// to lose — Finder tags, a Finder comment, an app's own — or attributes
    /// that could not be read at all, which are no less lost.
    public let hasAttributesNoStoreKeeps: Bool

    /// Extended attributes the system or an app writes for its own purposes,
    /// which a source can lose on a round trip through a store without the
    /// reader losing anything they made.
    ///
    /// Measured, not guessed: these are every name found on the owner's 72
    /// sources on 2026-11-25, and every one of those sources carried
    /// `com.apple.provenance` — so a list that missed it would have kept the
    /// whole library from ever being offloaded, with every test still green.
    ///
    /// Only what was measured. Two names were first added from memory beside
    /// these, and one of them was wrong: `com.apple.TextEncoding` can be the
    /// only record of how a legacy text file's bytes decode.
    ///
    /// `com.apple.quarantine` is here because the Mac keeps its value and puts
    /// it back when the source is downloaded; it is not lost, only carried.
    static let attributesSafeToLose: Set<String> = [
        "com.apple.provenance",
        "com.apple.quarantine",
        "com.apple.macl",
        "com.apple.metadata:kMDItemWhereFroms",
        "com.apple.lastuseddate#PS",
        "INFileURLIsMarkedForDeletionOnDeallocation",
        "com.apple.iwork.documentUUID#PS",
        "com.apple.metadata:kMDItemIsScreenCapture",
        "com.apple.metadata:kMDItemScreenCaptureType",
        "com.apple.metadata:kMDItemScreenCaptureGlobalRect",
    ]

    /// Spotlight's own labels, named by a generated suffix.
    static let attributePrefixesSafeToLose = ["com.apple.metadata:kMDLabel_"]

    static let finderInfoName = "com.apple.FinderInfo"

    /// Whether a file's Finder info can be lost: type and creator codes and
    /// Finder flags can, but a colour label cannot. A label set in an older
    /// Finder lives only here, with no tag beside it, and is the reader's.
    /// Both FinderInfo values on the owner's sources carry flags and no label.
    public static func finderInfoIsSafeToLose(_ value: [UInt8]) -> Bool {
        // fdFlags is bytes 8–9, big-endian; the label is bits 1–3.
        guard value.count >= 10 else { return true }
        return (value[9] >> 1) & 0x07 == 0
    }

    public static func isSafeToLose(attributeNamed name: String) -> Bool {
        attributesSafeToLose.contains(name)
            || attributePrefixesSafeToLose.contains { name.hasPrefix($0) }
    }

    public enum Failure: Error, Equatable {
        /// Not an ordinary file, or a symbolic link, or not there.
        case notAnOrdinaryFile
        /// Written to while it was being read: the bytes hashed are not the
        /// bytes of any one moment.
        case changedWhileRead
        case unreadable
    }

    /// What a path that would not open holds, asked without following a link.
    ///
    /// Not there, or not a regular file: not an ordinary file. A regular file,
    /// or one whose type cannot be learned because a folder on the way denies
    /// it: unreadable — the path may well hold a source the process is not
    /// allowed to see, and calling that "not a file" would let a caller treat
    /// it as gone.
    static func whyItWouldNotOpen(_ url: URL) -> Failure {
        do {
            _ = try LampFileIdentity(regularFileAt: url)
            return .unreadable
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain {
            switch Int32(error.code) {
            case ENOENT, ENOTDIR, EFTYPE: return .notAnOrdinaryFile
            default: return .unreadable
            }
        } catch {
            return .unreadable
        }
    }

    /// Opens `url` once, without following a link, and reads its identity
    /// and digest from that descriptor.
    ///
    /// The identity is taken either side of the read and must agree in
    /// full — change time included — so the digest is of the bytes the
    /// identity names rather than of a file rewritten part way through.
    public static func read(_ url: URL) throws -> LampVerifiedFileRead {
        do {
            return try LampSyncOpenFile.with(url, followingLinks: false) { file in
                // A failed `fstat` is a file that could not be read, not one
                // that is not a file.
                guard let type = file.fileType() else { throw Failure.unreadable }
                guard type == S_IFREG else { throw Failure.notAnOrdinaryFile }
                let before = try file.identity()
                let digest = try file.digest()
                let after = try file.identity()
                // The whole identity, change time included. `0007`: a file
                // replaced at the same size with its date put back is noticed
                // by the change time, and nothing else will notice it.
                guard before == after else { throw Failure.changedWhileRead }
                return LampVerifiedFileRead(
                    identity: before,
                    digest: digest,
                    identityIsTrusted: LampSyncIdentityTrust.trustsIdentity(
                        filesystemNamed: file.filesystemName()
                    ),
                    // Unknown counts as present: a fork that could not be
                    // looked at is no less lost by deleting the file.
                    hasResourceFork: file.hasResourceFork() ?? true,
                    hasAttributesNoStoreKeeps: (file.hasAttributesNoStoreKeeps() ?? true)
                        || file.hasResourceFork() == nil
                )
            }
        } catch let failure as Failure {
            throw failure
        } catch LampSyncOpenFile.Failure.notAnOrdinaryFile {
            throw Failure.notAnOrdinaryFile
        } catch LampSyncOpenFile.Failure.cannotBeOpened {
            // Asked of the path, without following a link, rather than read
            // from the errno: a socket refuses to open with `EOPNOTSUPP`, a
            // link with `ELOOP`, and the list of errnos that mean "not a
            // file" is not one to keep by hand. A regular file that would not
            // open — no permission, no descriptors left — is unreadable, which
            // a caller must not mistake for one that is not there.
            throw Self.whyItWouldNotOpen(url)
        } catch {
            throw Failure.unreadable
        }
    }
}
