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

    /// The same content from two SQLite versions packs to the same bytes.
    @Test func packsTheSameContentToTheSameBytesWhicheverSQLiteWroteIt() throws {
        let ours = try database(writtenBy: LampPublishedSQLite.writerVersion)
        let theirs = try database(writtenBy: 3_050_004)
        #expect(ours != theirs)

        let packed = try LampPublishedSQLite.pack(theirs)

        #expect(packed == (try LampPublishedSQLite.pack(ours)))
        #expect(try LampZlib.decompress(packed) == ours)
    }

    @Test func stampsAFileInPlaceAndPacksIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-stamp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("module.sqlite")
        let packed = directory.appendingPathComponent("module.lamp")
        let theirs = try database(writtenBy: 3_050_004)
        try theirs.write(to: file)

        try LampPublishedSQLite.pack(fileAt: file, to: packed)

        let stamped = try Data(contentsOf: file)
        #expect(stamped == LampPublishedSQLite.stamped(theirs))
        #expect(try LampZlib.decompress(Data(contentsOf: packed)) == stamped)
        #expect(try Data(contentsOf: packed) == LampPublishedSQLite.pack(theirs))
    }

    /// Bytes that are not a SQLite file are packed as they are.
    @Test func leavesWhatIsNotSQLiteAsItIs() throws {
        for bytes in [Data(), Data("SQLite format 3\u{0}".utf8), Data(repeating: 0x41, count: 200),
                      Data("SQLite format 2\u{0}".utf8) + Data(count: 200)] {
            #expect(LampPublishedSQLite.stamped(bytes) == bytes)
            #expect(try LampZlib.decompress(LampPublishedSQLite.pack(bytes)) == bytes)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-stamp-\(UUID().uuidString)")
        let packed = url.appendingPathExtension("lamp")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: packed)
        }
        let text = Data(repeating: 0x41, count: 200)
        try text.write(to: url)
        try LampPublishedSQLite.pack(fileAt: url, to: packed)
        #expect(try Data(contentsOf: url) == text)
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
