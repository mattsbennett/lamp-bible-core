#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Darwin)
import Darwin
#endif
import Foundation
import GRDB
import Testing
@testable import LampCore
@testable import LampModuleKit

/// C1 of the media-carrying `.lamp` plan: what unpacking a module costs in
/// memory and time, measured the same way before and after its expansion
/// is streamed.
///
/// Skipped unless `LAMP_STREAM=1`. Each case is its own test, so that a
/// process runs one and its lifetime peak footprint is that case's.
/// `Scripts/measure-streaming.sh` runs each five times, in Release, one
/// process per run, and prints the medians. Run it alone, on a quiet machine.
///
/// The inputs are real modules, named by environment, and stay outside the
/// repository:
///
/// - `LAMP_STREAM_BUNDLE`: the bundled archive (`bundled_modules.db.zlib`);
/// - `LAMP_STREAM_NIC`: `NIC.lamp`, installed and compiled;
/// - `LAMP_STREAM_ESVSB`: `ESVSB.lamp`;
/// - `LAMP_STREAM_BOOK`: a small book, to which `mediaHeavy` adds 400 MiB of
///   incompressible pictures in a `module_media` table, written once to
///   `LAMP_STREAM_MEDIA`.
///
/// Every line of output begins `STREAM`. Nothing asserts a figure.
@Suite(.serialized)
struct LampStreamingMeasurementTests {
    static func enabled() -> Bool {
        ProcessInfo.processInfo.environment["LAMP_STREAM"] == "1"
    }

    static func input(_ name: String) -> URL? {
        ProcessInfo.processInfo.environment[name].map { URL(fileURLWithPath: $0) }
    }

    static func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-stream-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    struct Usage {
        let instructions: UInt64
        let footprint: UInt64
        let peakFootprint: UInt64
    }

    /// Darwin's counts from `proc_pid_rusage`. Off Darwin there is no count
    /// of instructions without a profiler, so it is 0; the footprint is the
    /// anonymous memory resident (`RssAnon`) and the peak the largest
    /// resident set, which counts mapped files too.
    static func usage() -> Usage {
        #if canImport(Darwin)
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return Usage(instructions: info.ri_instructions, footprint: info.ri_phys_footprint,
                     peakFootprint: info.ri_lifetime_max_phys_footprint)
        #else
        var resources = rusage()
        getrusage(RUSAGE_SELF.rawValue, &resources)
        // Read to its end: String(contentsOfFile:) stops at a /proc file's
        // first page.
        let status = FileHandle(forReadingAtPath: "/proc/self/status")
            .map { String(decoding: $0.readDataToEndOfFile(), as: UTF8.self) } ?? ""
        let anonymous = status.split(separator: "\n").first { $0.hasPrefix("RssAnon:") }
            .flatMap { $0.split(whereSeparator: \.isWhitespace).dropFirst().first }.flatMap { UInt64($0) } ?? 0
        return Usage(instructions: 0, footprint: anonymous << 10, peakFootprint: UInt64(resources.ru_maxrss) << 10)
        #endif
    }

    /// Runs `body` once and prints its wall time, the instructions it
    /// retired, and the process's peak footprint with the footprint it
    /// started from.
    static func measure(_ label: String, _ body: () async throws -> Void) async rethrows {
        let before = usage()
        let start = ContinuousClock.now
        try await body()
        let elapsed = ContinuousClock.now - start
        let after = usage()
        let ms = Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15
        let mib = { (bytes: UInt64) in String(format: "%.1f", Double(bytes) / 1_048_576) }
        print("STREAM \(label): \(String(format: "%.1f", ms)) ms, \(String(format: "%.0f", Double(after.instructions &- before.instructions) / 1e6)) M instructions, peak \(mib(after.peakFootprint)) MiB, start \(mib(before.footprint)) MiB")
    }

    static func install(_ variable: String, label: String) async throws {
        guard enabled(), let source = input(variable) else { return }
        try #require(FileManager.default.fileExists(atPath: source.path))
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        try await measure(label) { _ = try await library.install(from: source) }
    }

    // MARK: Cases

    /// Expanding the bundled archive, as the first read after an install
    /// that changes the bundle does.
    @Test func bundle() async throws {
        guard Self.enabled(), let archive = Self.input("LAMP_STREAM_BUNDLE") else { return }
        // Without the archive the library has no bundle and unpacks nothing.
        try #require(FileManager.default.fileExists(atPath: archive.path))
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root, bundledModulesArchiveURL: archive)
        try await Self.measure("bundle") { _ = try await library.installedModules() }
    }

    @Test func installNIC() async throws {
        try await Self.install("LAMP_STREAM_NIC", label: "install NIC")
    }

    @Test func installESVSB() async throws {
        try await Self.install("LAMP_STREAM_ESVSB", label: "install ESVSB")
    }

    @Test func installMediaHeavy() async throws {
        guard Self.enabled(), let media = Self.input("LAMP_STREAM_MEDIA"),
              FileManager.default.fileExists(atPath: media.path) else { return }
        try await Self.install("LAMP_STREAM_MEDIA", label: "install media-heavy")
    }

    /// The compiler's write of a finished database: its check, compression
    /// and verification, over NIC's expanded database.
    @Test func compileNIC() async throws {
        guard Self.enabled(), let source = Self.input("LAMP_STREAM_NIC") else { return }
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let expanded = root.appendingPathComponent("NIC.sqlite")
        try LampZlib.decompress(Data(contentsOf: source, options: .alwaysMapped), to: expanded)
        let output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        try await Self.measure("compile NIC") {
            _ = try LampModuleCompiler().writeModule(
                kind: .commentary, moduleID: "NIC", destinationURL: output.appendingPathComponent("NIC.lamp")
            ) { database in
                try FileManager.default.copyItem(at: expanded, to: database)
                return [:]
            }
        }
    }

    // MARK: Inputs

    /// Writes the media-heavy synthetic to `LAMP_STREAM_MEDIA` if it is not
    /// there: the book at `LAMP_STREAM_BOOK` with 400 files of 1 MiB of
    /// seeded random bytes in a `module_media` table, each with its digest
    /// and named in the book's media, so an import places them. The same
    /// seed gives the same file before and after. A change to what it holds
    /// takes a new name in the script, so an older one is never reused.
    @Test func mediaHeavy() throws {
        guard Self.enabled(), let book = Self.input("LAMP_STREAM_BOOK"),
              let destination = Self.input("LAMP_STREAM_MEDIA"),
              !FileManager.default.fileExists(atPath: destination.path) else { return }
        let root = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appendingPathComponent("book.sqlite")
        try LampZlib.decompress(Data(contentsOf: book), to: database)
        var generator = SeededBytes(seed: 0x6C61_6D70)
        let queue = try DatabaseQueue(path: database.path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE module_media (
                    path TEXT NOT NULL PRIMARY KEY, size INTEGER NOT NULL,
                    sha256 TEXT NOT NULL, bytes BLOB NOT NULL)
                """)
            for index in 0..<400 {
                let bytes = generator.next(1 << 20)
                let path = "synthetic/\(index).jpg"
                let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                try db.execute(
                    sql: "INSERT INTO module_media VALUES (?, ?, ?, ?)",
                    arguments: [path, bytes.count, digest, bytes]
                )
                try db.execute(sql: """
                    UPDATE book_modules SET media_json = json_insert(
                        CASE WHEN json_valid(media_json) THEN media_json ELSE '[]' END, '$[#]',
                        json_object('id', ?, 'type', 'image', 'filename', ?, 'mimeType', 'image/jpeg'))
                    """, arguments: ["synthetic-\(index)", path])
            }
        }
        try queue.close()
        // Written beside and renamed, so an interrupted write never leaves
        // a partial file that later runs take for the synthetic.
        let partial = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent)-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partial) }
        try LampZlib.compress(fileAt: database, to: partial)
        try FileManager.default.moveItem(at: partial, to: destination)
        print("STREAM wrote \(destination.path)")
    }
}

/// xorshift64*, so the synthetic's pictures are the same bytes on every run
/// and do not compress.
private struct SeededBytes {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(_ count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buffer in
            let words = buffer.bindMemory(to: UInt64.self)
            for index in words.indices {
                state ^= state >> 12
                state ^= state << 25
                state ^= state >> 27
                words[index] = state &* 0x2545_F491_4F6C_DD1D
            }
        }
        return data
    }
}
