import Foundation
import Testing
@testable import LampModuleKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The file layer's calls that differ by platform, each held to the same
/// answer, or to the answer that keeps a file, on every platform.
struct LampPlatformFileTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-platform-file-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// A plain file has no attributes to lose on Apple, where they are
    /// listed. Off Apple they are not asked, so they are unknown, and a
    /// caller deleting on the strength of the digest keeps the file.
    @Test func attributesOffAppleAreUnknownSoAFileIsKept() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("source.pdf")
        try Data("data".utf8).write(to: file)

        let read = try LampVerifiedFileRead.read(file)
        try LampSyncOpenFile.with(file) { open in
            #if canImport(Darwin)
            #expect(open.hasResourceFork() == false)
            #expect(open.hasAttributesNoStoreKeeps() == false)
            #else
            #expect(open.hasResourceFork() == nil)
            #expect(open.hasAttributesNoStoreKeeps() == nil)
            #endif
        }
        #if canImport(Darwin)
        #expect(!read.hasResourceFork && !read.hasAttributesNoStoreKeeps)
        #else
        #expect(read.hasResourceFork && read.hasAttributesNoStoreKeeps)
        #expect(!read.identityIsTrusted)
        #endif
    }

    /// No filesystem is named off Apple, so none is trusted and sync rereads
    /// every file. On Apple the tests' own volume is APFS.
    @Test func noFilesystemIsTrustedOffApple() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        #if canImport(Darwin)
        #expect(LampSyncIdentityTrust.filesystemName(ofVolumeAt: root) == "apfs")
        #expect(LampSyncIdentityTrust.trustedDevice(ofVolumeAt: root) == (try LampFileIdentity(url: root)).device)
        #else
        #expect(LampSyncIdentityTrust.filesystemName(ofVolumeAt: root) == nil)
        #expect(LampSyncIdentityTrust.trustedDevice(ofVolumeAt: root) == nil)
        #endif
        #expect(LampSyncIdentityTrust.trustedDevice(ofVolumeAt: root.appendingPathComponent("nothing")) == nil)
    }

    /// What a path that would not open holds: anything but a regular file,
    /// or nothing, is not an ordinary file; a regular file is unreadable.
    @Test func aPathThatWouldNotOpenIsNamedByWhatItHolds() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file")
        try Data("x".utf8).write(to: file)
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fifo = root.appendingPathComponent("fifo")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let dangling = root.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("gone"))
        // Short, for a socket's address: the temporary folder, not `/tmp`,
        // which a sandboxed runner may not write.
        let socketFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ls-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: socketFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: socketFolder) }
        let socketPath = socketFolder.appendingPathComponent("s")
        let descriptor = try Self.boundSocket(at: socketPath.path)
        defer { close(descriptor) }

        #expect(LampVerifiedFileRead.whyItWouldNotOpen(file) == .unreadable)
        for other in [folder, fifo, link, dangling, socketPath, root.appendingPathComponent("missing"), file.appendingPathComponent("under-a-file")] {
            #expect(LampVerifiedFileRead.whyItWouldNotOpen(other) == .notAnOrdinaryFile, "\(other.lastPathComponent)")
        }
        // And a verified read of each says so, whichever step refused it.
        for other in [folder, fifo, link, socketPath, root.appendingPathComponent("missing")] {
            #expect(throws: LampVerifiedFileRead.Failure.notAnOrdinaryFile, "\(other.lastPathComponent)") {
                try LampVerifiedFileRead.read(other)
            }
        }
    }

    /// `LampFileIdentity(regularFileAt:)` refuses anything but a regular
    /// file with a POSIX error: `EFTYPE` on Apple, which Linux does not have.
    @Test func anIdentityIsOnlyOfARegularFile() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file")
        try Data("x".utf8).write(to: file)
        #expect(try LampFileIdentity(regularFileAt: file) == LampFileIdentity(url: file))
        let error = #expect(throws: NSError.self) { try LampFileIdentity(regularFileAt: root) }
        #expect(error?.domain == NSPOSIXErrorDomain)
        #expect(error?.code == Int(LampPlatformFile.notARegularFile))
        #if canImport(Darwin)
        #expect(LampPlatformFile.notARegularFile == EFTYPE)
        #endif
    }

    /// The system's moves never replace: an exclusive rename refuses a place
    /// that is taken and leaves both files as they were, as does a link.
    @Test func anExclusiveMoveNeverReplaces() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let from = root.appendingPathComponent("from")
        let taken = root.appendingPathComponent("taken")
        let empty = root.appendingPathComponent("empty")
        try Data("incoming".utf8).write(to: from)
        try Data("theirs".utf8).write(to: taken)
        let moves = LampExclusivePlacement.Moves.system

        #expect(moves.rename(from.path, taken.path) == EEXIST)
        #expect(moves.link(from.path, taken.path) == EEXIST)
        #expect(try Data(contentsOf: taken) == Data("theirs".utf8))
        #expect(try Data(contentsOf: from) == Data("incoming".utf8))

        #expect(moves.rename(from.path, empty.path) == 0)
        #expect(try Data(contentsOf: empty) == Data("incoming".utf8))
        #expect(!FileManager.default.fileExists(atPath: from.path))

        #expect(moves.plainRename(empty.path, taken.path) == 0)
        #expect(try Data(contentsOf: taken) == Data("incoming".utf8))
    }

    @Test func anAutoreleasePoolHandsBackWhatItsBodyDoes() throws {
        struct Refused: Error {}
        #expect(withAutoreleasePool { 7 } == 7)
        #expect(throws: Refused.self) { try withAutoreleasePool { throw Refused() } }
    }

    /// A Unix socket bound at `path`, which must be short: an address has
    /// room for 104 bytes on Apple and 108 on Linux.
    private static func boundSocket(at path: String) throws -> Int32 {
        #if canImport(Glibc)
        let stream = Int32(SOCK_STREAM.rawValue)
        #else
        let stream = SOCK_STREAM
        #endif
        let descriptor = socket(AF_UNIX, stream, 0)
        try #require(descriptor >= 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        try #require(path.utf8.count < room)
        withUnsafeMutableBytes(of: &address.sun_path) { bytes in
            bytes.copyBytes(from: Array(path.utf8))
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bound == 0)
        return descriptor
    }
}
