#if canImport(Darwin)
import Darwin
#endif
import Foundation
import Testing
@testable import LampModuleKit

struct LampZlibTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-zlib-\(UUID().uuidString)")
    }

    /// Several chunks' worth, so the output crosses chunk boundaries.
    private let original = Data((0..<(3 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 13) })

    @Test func unpacksWhatNSDataPacked() throws {
        let packed = try LampZlib.compress(original)
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try LampZlib.decompress(packed, to: url)

        #expect(try Data(contentsOf: url) == original)
    }

    @Test func replacesWhatWasAlreadyThere() throws {
        let packed = try LampZlib.compress(Data("short".utf8))
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try original.write(to: url)

        try LampZlib.decompress(packed, to: url)

        #expect(try Data(contentsOf: url) == Data("short".utf8))
    }

    @Test func refusesATruncatedStream() throws {
        let packed = try LampZlib.compress(original)
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(throws: LampZlib.DecompressionError.invalidData) {
            try LampZlib.decompress(packed.prefix(packed.count / 2), to: url)
        }
    }

    @Test func refusesDataThatIsNotZlib() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(throws: LampZlib.DecompressionError.invalidData) {
            try LampZlib.decompress(Data(repeating: 0xFF, count: 64), to: url)
        }
        #expect(throws: LampZlib.DecompressionError.invalidData) {
            try LampZlib.decompress(Data(), to: url)
        }
    }

    // MARK: File to file

    /// What packs to almost nothing, what does not pack at all, and a
    /// stream shorter than one chunk.
    private var fixtures: [Data] {
        var state: UInt64 = 0x5EED
        var noise = Data(count: 3 << 20)
        noise.withUnsafeMutableBytes { buffer in
            for index in buffer.indices {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                buffer[index] = UInt8(truncatingIfNeeded: state >> 33)
            }
        }
        return [original, noise, Data("short".utf8), Data(repeating: 0, count: 5 << 20)]
    }

    private func packedFile(_ data: Data) throws -> URL {
        let url = temporaryURL()
        try (LampZlib.compress(data)).write(to: url)
        return url
    }

    @Test func unpacksAFileAsNSDataUnpacksIt() throws {
        for fixture in fixtures {
            let packed = try packedFile(fixture)
            let url = temporaryURL()
            defer {
                try? FileManager.default.removeItem(at: packed)
                try? FileManager.default.removeItem(at: url)
            }

            try LampZlib.decompress(fileAt: packed, to: url)

            let expected = try LampZlib.decompress(Data(contentsOf: packed))
            #expect(try Data(contentsOf: url) == expected)
            #expect(expected == fixture)
        }
    }

    @Test func aTruncatedFileThrowsAndLeavesNothing() throws {
        let packed = try LampZlib.compress(original)
        for length in [packed.count / 2, packed.count - 1, 1] {
            let source = temporaryURL()
            let url = temporaryURL()
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: url)
            }
            try packed.prefix(length).write(to: source)

            #expect(throws: LampZlib.DecompressionError.invalidData) {
                try LampZlib.decompress(fileAt: source, to: url)
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func aFileThatIsNotZlibThrowsAndLeavesNothing() throws {
        for bytes in [Data(repeating: 0xFF, count: 64), Data()] {
            let source = temporaryURL()
            let url = temporaryURL()
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: url)
            }
            try bytes.write(to: source)

            #expect(throws: LampZlib.DecompressionError.invalidData) {
                try LampZlib.decompress(fileAt: source, to: url)
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func aMissingSourceThrowsAndWritesNothing() {
        let url = temporaryURL()
        #expect(throws: (any Error).self) {
            try LampZlib.decompress(fileAt: temporaryURL(), to: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// An output that is the source, by its own name or a link's, is
    /// refused before it is emptied: the source is left whole.
    @Test func anOutputThatIsTheSourceIsRefusedAndTheSourceKept() throws {
        let packed = try packedFile(original)
        let link = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: packed)
            try? FileManager.default.removeItem(at: link)
        }
        let bytes = try Data(contentsOf: packed)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: packed)

        for output in [packed, link] {
            #expect(throws: (any Error).self) { try LampZlib.decompress(fileAt: packed, to: output) }
            #expect(try Data(contentsOf: packed) == bytes)
        }
    }

    /// A FIFO is refused at once, not waited on for a writer.
    @Test func aSourceThatIsNotAFileIsRefusedWithoutWaiting() throws {
        let fifo = temporaryURL()
        let url = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: fifo)
            try? FileManager.default.removeItem(at: url)
        }
        try #require(mkfifo(fifo.path, 0o600) == 0)

        #expect(throws: LampZlib.DecompressionError.invalidData) {
            try LampZlib.decompress(fileAt: fifo, to: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func unpackingPastTheCapThrowsAndLeavesNothing() throws {
        let packed = try packedFile(original)
        let url = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: packed)
            try? FileManager.default.removeItem(at: url)
        }

        #expect(throws: LampZlib.DecompressionError.tooLarge) {
            try LampZlib.decompress(fileAt: packed, to: url, maximumBytes: Int64(original.count - 1))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))

        try LampZlib.decompress(fileAt: packed, to: url, maximumBytes: Int64(original.count))
        #expect(try Data(contentsOf: url) == original)
    }

    /// Bytes after the end of the stream are ignored, as `NSData` ignores
    /// them: a file that unpacked before still unpacks.
    @Test func bytesAfterTheStreamAreIgnoredAsBefore() throws {
        var packed = try LampZlib.compress(original)
        packed.append(Data("trailing".utf8))
        let source = temporaryURL()
        let url = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: url)
        }
        try packed.write(to: source)

        #expect(try LampZlib.decompress(packed) == original)
        try LampZlib.decompress(fileAt: source, to: url)
        #expect(try Data(contentsOf: url) == original)
    }

    /// The unpack holds a chunk of each side, never a file: 64 MiB that
    /// will not pack grows the footprint by far less than its size. The
    /// footprint is the whole process's, so it is measured in a process of
    /// its own that does nothing else: in the test process, the suites
    /// running beside this one grew it too. The bound is still half the
    /// file, not the two chunks the unpack needs. It catches the unpacked
    /// bytes held in memory, as `NSData.decompressed` holds them; a mapped
    /// read of the source is not in the footprint.
    @Test func theFootprintStaysBoundedWhileUnpacking() async {
        await #expect(processExitsWith: .success) {
            let grew = try LampZlibTests.footprintGrowthUnpacking(bytes: 64 << 20)
            #expect(grew < 32 << 20, "grew \(grew >> 20) MiB")
            if grew >= 32 << 20 { exit(EXIT_FAILURE) }
        }
    }

    /// How far the footprint rose above where it started while `bytes` of
    /// noise, which will not pack, were unpacked from a file to a file.
    private static func footprintGrowthUnpacking(bytes size: Int) throws -> Int {
        var state: UInt64 = 0x6C61_6D70
        var noise = Data(count: size)
        noise.withUnsafeMutableBytes { buffer in
            let words = buffer.bindMemory(to: UInt64.self)
            for index in words.indices {
                state ^= state >> 12
                state ^= state << 25
                state ^= state >> 27
                words[index] = state &* 0x2545_F491_4F6C_DD1D
            }
        }
        let directory = FileManager.default.temporaryDirectory
        let packed = directory.appendingPathComponent("lamp-zlib-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("lamp-zlib-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: packed)
            try? FileManager.default.removeItem(at: url)
        }
        try (LampZlib.compress(noise)).write(to: packed)
        noise = Data()

        let start = footprint()
        var peak = start
        try LampZlib.decompress(fileAt: packed, to: url, maximumBytes: .max) {
            peak = max(peak, footprint())
        }
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int == size)
        return peak - start
    }

    /// The streamed packer writes what packing in memory writes, exactly:
    /// on Apple that is `NSData.compressed(using: .zlib)`, and module
    /// digests are pinned, so any change republishes them.
    @Test func packingAFileWritesWhatNSDataWrites() throws {
        for fixture in fixtures {
            let source = temporaryURL()
            let url = temporaryURL()
            defer {
                try? FileManager.default.removeItem(at: source)
                try? FileManager.default.removeItem(at: url)
            }
            try fixture.write(to: source)

            try LampZlib.compress(fileAt: source, to: url)

            #expect(try Data(contentsOf: url) == LampZlib.compress(fixture))
        }
    }

    /// The process's footprint: Darwin's physical footprint, or off Darwin
    /// the anonymous memory resident (`RssAnon`), which like it leaves out
    /// a mapped read of the source. With neither, the measuring process
    /// stops rather than pass on a count of nothing.
    private static func footprint() -> Int {
        #if canImport(Darwin)
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return Int(info.ri_phys_footprint)
        #else
        // Read to its end: String(contentsOfFile:) stops at a /proc file's
        // first page.
        guard let file = FileHandle(forReadingAtPath: "/proc/self/status"),
              case let status = String(decoding: file.readDataToEndOfFile(), as: UTF8.self),
              let line = status.split(separator: "\n").first(where: { $0.hasPrefix("RssAnon:") }),
              let kilobytes = line.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap({ Int($0) })
        else { preconditionFailure("no RssAnon in /proc/self/status") }
        return kilobytes << 10
        #endif
    }
}
