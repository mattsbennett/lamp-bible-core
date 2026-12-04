import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// Every published SQLite file says the same writer version, so the same
/// content packs to the same bytes whichever SQLite wrote it. These start
/// from a file another SQLite last wrote, since this Mac's own writes
/// already say 3054000.
struct LampPublishedSQLiteTests {
    @Test func stampsTheWriterVersionAndNothingElse() throws {
        let other = try database(writtenBy: 3_050_004)
        #expect(Self.writerVersion(of: other) == 3_050_004)

        let stamped = LampPublishedSQLite.stamped(other)

        #expect(Self.writerVersion(of: stamped) == LampPublishedSQLite.writerVersion)
        #expect(stamped.count == other.count)
        #expect(stamped.prefix(96) == other.prefix(96))
        #expect(stamped.dropFirst(100) == other.dropFirst(100))
        #expect(try quickCheck(stamped) == ["ok"])
        #expect(LampPublishedSQLite.stamped(stamped) == stamped)
    }

    /// A file that already says the published version is handed back as
    /// it is, not copied: on macOS 27 and iOS 27 that is every export.
    @Test func leavesAFileAlreadyStampedUncopied() throws {
        let ours = try database(writtenBy: LampPublishedSQLite.writerVersion)
        let stamped = LampPublishedSQLite.stamped(ours)
        #expect(stamped == ours)
        #expect(stamped.withUnsafeBytes { $0.baseAddress } == ours.withUnsafeBytes { $0.baseAddress })
    }

    /// The same content from two SQLite versions packs to the same bytes,
    /// in memory and file to file, and the file is left stamped.
    @Test func packsTheSameContentToTheSameBytesWhicheverSQLiteWroteIt() throws {
        let ours = try database(writtenBy: LampPublishedSQLite.writerVersion)
        let theirs = try database(writtenBy: 3_050_004)
        #expect(ours != theirs)
        try withFolder { folder in
            let oursFile = folder.appendingPathComponent("ours.sqlite")
            let theirsFile = folder.appendingPathComponent("theirs.sqlite")
            try ours.write(to: oursFile)
            try theirs.write(to: theirsFile)

            let packed = try LampPublishedSQLite.pack(databaseAt: theirsFile)

            #expect(packed == (try LampPublishedSQLite.pack(databaseAt: oursFile)))
            #expect(try LampZlib.decompress(packed) == ours)
            #expect(try Data(contentsOf: theirsFile) == ours)

            try theirs.write(to: theirsFile)
            let packedFile = folder.appendingPathComponent("theirs.lamp")
            try LampPublishedSQLite.pack(fileAt: theirsFile, to: packedFile)
            #expect(try Data(contentsOf: packedFile) == packed)
            #expect(try Data(contentsOf: theirsFile) == ours)
        }
    }

    /// Bytes that are not a SQLite file are packed as they are.
    @Test func leavesWhatIsNotSQLiteAsItIs() throws {
        for bytes in [Data(), Data("SQLite format 3\u{0}".utf8), Data(repeating: 0x41, count: 200),
                      Data("SQLite format 2\u{0}".utf8) + Data(count: 200)] {
            #expect(LampPublishedSQLite.stamped(bytes) == bytes)
            try withFolder { folder in
                let file = folder.appendingPathComponent("file")
                try bytes.write(to: file)
                #expect(try LampZlib.decompress(LampPublishedSQLite.pack(databaseAt: file)) == bytes)
                let packed = folder.appendingPathComponent("file.lamp")
                try LampPublishedSQLite.pack(fileAt: file, to: packed)
                #expect(try LampZlib.decompress(Data(contentsOf: packed)) == bytes)
                #expect(try Data(contentsOf: file) == bytes)
            }
        }
    }

    /// Packing a file over itself, by its own name or through a link, is
    /// refused before anything is written.
    @Test func refusesToPackAFileOverItself() throws {
        let theirs = try database(writtenBy: 3_050_004)
        try withFolder { folder in
            let file = folder.appendingPathComponent("module.sqlite")
            let link = folder.appendingPathComponent("link.lamp")
            try theirs.write(to: file)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            for destination in [file, link] {
                #expect(throws: (any Error).self) { try LampPublishedSQLite.pack(fileAt: file, to: destination) }
                #expect(try Data(contentsOf: file) == theirs)
            }
        }
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-stamp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    /// A small database, closed, as the SQLite numbered `version` would
    /// have left it.
    private func database(writtenBy version: UInt32) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-stamp-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { db in
            try db.execute(sql: "CREATE TABLE verses (id INTEGER PRIMARY KEY, text TEXT NOT NULL)")
            for id in 1...200 {
                try db.execute(sql: "INSERT INTO verses VALUES (?, ?)", arguments: [id, "In the beginning \(id)"])
            }
        }
        try queue.close()
        var data = try Data(contentsOf: url)
        data.replaceSubrange(96..<100, with: withUnsafeBytes(of: version.bigEndian) { Data($0) })
        return data
    }

    private func quickCheck(_ database: Data) throws -> [String] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-stamp-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        try database.write(to: url)
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read { try String.fetchAll($0, sql: "PRAGMA quick_check") }
    }

    private static func writerVersion(of database: Data) -> UInt32 {
        database[96..<100].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
