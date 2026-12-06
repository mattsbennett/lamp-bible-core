#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import GRDB
import LampDeflate
import Testing
@testable import LampModuleKit

/// Core's own zlib must write the bytes Apple's encoder writes, or a file
/// published from a device without Compression gets another digest, and
/// every device republishes it. Where Compression is present the two are
/// compared directly; the pins hold the bytes where it is not.
struct LampDeflateTests {
    // MARK: Pins, which hold on every platform

    /// Apple's bytes for a short text, taken from `NSData.compressed(using: .zlib)`.
    @Test func packsAShortTextToApplesBytes() throws {
        let text = Data("In the beginning God created the heavens and the earth.".utf8)
        let packed = try LampDeflate.deflate(text)
        #expect(Self.hex(packed) == Self.pinnedShortText)
        #expect(try LampDeflate.inflate(Self.bytes(Self.pinnedShortText)) == text)
    }

    /// The digest of Apple's bytes for the generated corpus, which crosses
    /// several chunks and mixes text, runs and noise.
    @Test func packsTheGeneratedCorpusToApplesDigest() throws {
        let packed = try LampDeflate.deflate(Self.mixed)
        #expect(Self.sha256(packed) == Self.pinnedMixedDigest)
        #expect(try LampDeflate.inflate(packed) == Self.mixed)
    }

    @Test func packsNothingToAnEmptyFinalBlock() throws {
        #expect(try LampDeflate.deflate(Data()) == Data([0x03, 0x00]))
        #expect(try LampDeflate.inflate(Data([0x03, 0x00])) == Data())
    }

    @Test func stopsReadingAtTheStreamsEnd() throws {
        let packed = try LampDeflate.deflate(Data("short".utf8)) + Data("trailing".utf8)
        var reads = 0
        var unpacked = Data()
        try LampDeflate.inflate(reading: { buffer in
            reads += 1
            guard reads == 1 else { Issue.record("read past the end"); return 0 }
            buffer.copyBytes(from: packed)
            return packed.count
        }, sink: { unpacked.append(contentsOf: $0) })
        #expect(unpacked == Data("short".utf8))
    }

    @Test func refusesToUnpackPastTheLimit() throws {
        let packed = try LampDeflate.deflate(Data(repeating: 7, count: 3 << 20))
        #expect(throws: LampDeflate.Failure.tooLarge) {
            try LampDeflate.inflate(packed, maximumBytes: (3 << 20) - 1) { _ in }
        }
        try LampDeflate.inflate(packed, maximumBytes: 3 << 20) { _ in }
    }

    @Test func refusesDamagedOrTruncatedInput() throws {
        let packed = try LampDeflate.deflate(Self.mixed)
        for damaged in [Data(), packed.prefix(1), packed.prefix(packed.count / 2), packed.dropLast(),
                        Data(repeating: 0xFF, count: 64)] {
            #expect(throws: LampDeflate.Failure.invalidData) { try LampDeflate.inflate(Data(damaged)) }
        }
    }

    // MARK: Against Apple's encoder

    #if canImport(Compression)
    @Test(arguments: LampDeflateTests.corpus.indices)
    func packsTheBytesAppleDoes(_ index: Int) throws {
        let (name, data) = Self.corpus[index]
        if name == "sources" { _ = try Self.sourceText() }
        let apple = try (data as NSData).compressed(using: .zlib) as Data
        let ours = try LampDeflate.deflate(data)
        #expect(ours.count == apple.count, "\(name): \(ours.count) bytes, Apple \(apple.count)")
        #expect(ours == apple, "\(name)")
        #expect(try LampDeflate.inflate(apple) == data, "\(name)")
        #expect(try (ours as NSData).decompressed(using: .zlib) as Data == data, "\(name)")
    }

    /// What `LampZlib.compress(fileAt:to:)` writes on Apple platforms, the
    /// streamed encoder, is the same.
    @Test func packsTheBytesApplesStreamedEncoderDoes() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-deflate-\(UUID().uuidString)")
        let packed = source.appendingPathExtension("packed")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: packed)
        }
        try Self.mixed.write(to: source)
        try LampZlib.compress(fileAt: source, to: packed)
        #expect(try Data(contentsOf: packed) == LampDeflate.deflate(Self.mixed))
    }

    /// Each input either unpacks to the same bytes on both or fails on
    /// both: damaged and truncated input fails, a zlib header is not
    /// skipped, and bytes after the end are ignored.
    @Test func unpacksAndFailsAsAppleDoes() throws {
        let text = try Self.sourceText()
        let packed = try (text as NSData).compressed(using: .zlib) as Data
        let short = try (Data("short".utf8) as NSData).compressed(using: .zlib) as Data
        let inputs: [(String, Data)] = [
            ("empty", Data()),
            ("empty final block", Data([0x03, 0x00])),
            ("one byte", packed.prefix(1)),
            ("half", packed.prefix(packed.count / 2)),
            ("all but one byte", packed.dropLast()),
            ("garbage", Data(repeating: 0xFF, count: 64)),
            ("zeros", Data(repeating: 0, count: 64)),
            ("zlib header", Data([0x78, 0x9C]) + short + Data(count: 4)),
            ("trailing bytes", packed + Data("after".utf8)),
            ("two streams", short + short),
            ("flipped byte", { var copy = packed; copy[copy.count / 3] ^= 0x5A; return copy }()),
            ("whole", packed),
        ]
        for (name, input) in inputs {
            let apple = Result { try (input as NSData).decompressed(using: .zlib) as Data }
            let ours = Result { try LampDeflate.inflate(input) }
            switch (apple, ours) {
            case let (.success(a), .success(b)): #expect(a == b, "\(name)")
            case (.failure, .failure): break
            default: Issue.record("\(name): Apple \(apple.isSuccess ? "unpacked" : "failed"), ours \(ours.isSuccess ? "unpacked" : "failed")")
            }
        }
    }

    /// Reads up to a block's whole declared size, as SWORD makes, from
    /// streams cut a few bytes short and whole. Wherever Apple's decoder
    /// gives bytes, ours gives the same. From a cut stream ours may also
    /// give bytes where Apple's refuses, since Apple's will not decode the
    /// last symbol before a cut; they must be the true bytes.
    @Test func readsAWholeBlockAsAppleDoes() throws {
        let verse = Data("And God said, Let there be light: and there was light. And God saw the light.".utf8)
        let run = Data("tail".utf8) + Data(repeating: 0x78, count: 600)
        for text in [verse, run, try Self.sourceText().prefix(70_000)] {
            let packed = try (text as NSData).compressed(using: .zlib) as Data
            for cut in 0...min(8, packed.count - 1) {
                let input = packed.dropLast(cut)
                for count in [text.count - 300, text.count - 10, text.count - 1, text.count, text.count + 1] where count > 0 {
                    let place = "\(text.count) bytes, cut \(cut), \(count) asked"
                    let apple = Result { try LampZlib.decompressedPrefix(of: input, count: count) }
                    let ours = Result { try LampDeflate.inflatePrefix(input, count: count) }
                    if case let .success(bytes) = apple {
                        #expect(try ours.get() == bytes, "\(place)")
                    }
                    if case let .success(bytes) = ours {
                        #expect(bytes == text.prefix(count), "\(place)")
                    }
                    if cut == 0 {
                        #expect(apple.isSuccess && ours.isSuccess, "\(place)")
                    }
                }
            }
        }
    }

    /// A bounded read of the start: the same bytes, or a failure on both.
    @Test func readsAPrefixAsAppleDoes() throws {
        let text = try Self.sourceText()
        let packed = try (text as NSData).compressed(using: .zlib) as Data
        for input in [packed, packed.prefix(packed.count / 2), packed.prefix(10), Data([0x03, 0x00])] {
            for count in [0, 1, 100, 4096, 70_000, text.count, text.count + 10] {
                let apple = Result { try LampZlib.decompressedPrefix(of: input, count: count) }
                let ours = Result { try LampDeflate.inflatePrefix(input, count: count) }
                switch (apple, ours) {
                case let (.success(a), .success(b)): #expect(a == b, "\(input.count) bytes in, \(count) asked")
                case (.failure, .failure): break
                default: Issue.record("\(input.count) bytes in, \(count) asked: Apple \(apple.isSuccess), ours \(ours.isSuccess)")
                }
            }
        }
    }

    /// The never-failing probe of a stream's start gives Apple's bytes for
    /// a whole stream. From a cut one it may give more, never fewer: Apple's
    /// decoder holds back the last bytes it has decoded, and zlib's hands
    /// them over. The one caller reads entry paths from the start and
    /// unpacks the whole archive when they do not settle it, so more of
    /// the start only settles it sooner.
    @Test func readsAStartAsAppleDoes() throws {
        let text = try Self.sourceText()
        let packed = try (text as NSData).compressed(using: .zlib) as Data
        for cut in [0, 1, 2, 10, 100, 4096, packed.count / 2, packed.count] {
            for count in [0, 1, 100, 4096, text.count + 10] {
                let input = packed.prefix(cut)
                let apple = LampZlib.decompressedStart(of: input, upTo: count)
                let ours = LampDeflate.inflateStart(input, upTo: count)
                #expect(ours == text.prefix(ours.count), "\(cut) bytes in, \(count) asked")
                if cut == packed.count {
                    #expect(ours == apple, "\(cut) bytes in, \(count) asked")
                } else {
                    #expect(ours.starts(with: apple), "\(cut) bytes in, \(count) asked: Apple \(apple.count), ours \(ours.count)")
                }
            }
        }
    }
    #endif

    // MARK: Corpus

    /// Each kind of input a published file holds: nothing, a byte, text,
    /// a SQLite database, incompressible noise, long runs, and the mixture.
    static let corpus: [(name: String, data: Data)] = [
        ("empty", Data()),
        ("one byte", Data("A".utf8)),
        ("short", Data("short".utf8)),
        ("sources", sources),
        ("database", database),
        ("noise", noise(count: 3 << 20, seed: 0x5EED)),
        ("zeros", Data(repeating: 0, count: 5 << 20)),
        ("mixed", mixed),
        ("window edge", windowEdge),
    ]

    /// A match at zlib's farthest distance, 32,506 bytes, ending just short
    /// of 64 KiB: handed to zlib as a first piece of 65,535 bytes and then
    /// the rest, this packed to other bytes than Apple's. Whole, it packs
    /// to Apple's.
    static let windowEdge: Data = {
        var data = noise(count: 80_000, seed: 4)
        data.replaceSubrange(65_274..<65_374, with: data[32_768..<32_868])
        return data
    }()

    /// LampModuleKit's own sources, end to end: some hundreds of KB of text.
    static let sources: Data = {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LampModuleKit")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var text = Data()
        for name in names.sorted() where name.hasSuffix(".swift") {
            text.append((try? Data(contentsOf: directory.appendingPathComponent(name))) ?? Data())
        }
        return text
    }()

    /// A SQLite file of the shape a module is: pages of rows, indexes and
    /// free space.
    static let database: Data = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-deflate-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let queue = try DatabaseQueue(path: url.path)
            try queue.write { db in
                try db.execute(sql: "CREATE TABLE verses (id INTEGER PRIMARY KEY, book INTEGER, chapter INTEGER, text TEXT)")
                try db.execute(sql: "CREATE INDEX verses_place ON verses (book, chapter)")
                for id in 0..<20_000 {
                    try db.execute(
                        sql: "INSERT INTO verses (id, book, chapter, text) VALUES (?, ?, ?, ?)",
                        arguments: [id, id / 1000, id % 150, words(count: 12 + id % 25, seed: UInt64(id))]
                    )
                }
            }
            try queue.close()
            return try Data(contentsOf: url)
        } catch {
            Issue.record("could not build the database fixture: \(error)")
            return Data()
        }
    }()

    /// About 5 MB of text, runs and noise in turn, so the encoder's
    /// choices cross several chunks.
    static let mixed: Data = {
        var data = Data()
        var seed: UInt64 = 1
        while data.count < 5_000_000 {
            seed &+= 1
            switch seed % 3 {
            case 0: data.append(Data(words(count: 2_000, seed: seed).utf8))
            case 1: data.append(Data(repeating: UInt8(seed % 256), count: Int(seed % 7) * 4_096))
            default: data.append(noise(count: 3_000, seed: seed))
            }
        }
        return data
    }()

    private static func noise(count: Int, seed: UInt64) -> Data {
        var state = seed
        var noise = Data(count: count)
        noise.withUnsafeMutableBytes { buffer in
            for index in buffer.indices {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                buffer[index] = UInt8(truncatingIfNeeded: state >> 33)
            }
        }
        return noise
    }

    private static func words(count: Int, seed: UInt64) -> String {
        let vocabulary = ["and", "the", "of", "LORD", "said", "unto", "him", "in", "that", "he", "was",
                          "light", "Jerusalem", "covenant", "righteousness", "Ἰησοῦς", "בְּרֵאשִׁית", "beginning"]
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        var words: [String] = []
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            words.append(vocabulary[Int(state >> 33) % vocabulary.count])
        }
        return words.joined(separator: " ")
    }

    /// The sources, refused if the checkout could not be read: an empty
    /// text would let the decoder tests pass on nothing.
    static func sourceText() throws -> Data {
        let text = sources
        try #require(text.count > 100_000, "LampModuleKit's sources were not readable at \(#filePath)")
        return text
    }

    // MARK: Pinned values

    static let pinnedShortText = "f3cc5328c94855484a4dcfcccbcbcc4b5770cf4f51482e4a4d2c494d01cb64a42696a5e6152b24e641f8a9894525197a00"
    static let pinnedMixedDigest = "c3c2d70401c7c5b45fb6b796e9debb8e44f8833d31fc462c1c8f5e4efbf45f1f"

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func bytes(_ hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
