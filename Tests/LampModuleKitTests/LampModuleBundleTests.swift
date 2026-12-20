import Foundation
import Testing
@testable import LampModuleKit

struct LampModuleBundleTests {
    private typealias Member = (file: URL, name: String)

    private func withFiles(
        _ contents: [(String, Data)], check: ([Member], URL) throws -> Void
    ) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let members = try contents.enumerated().map { i, entry -> Member in
            let file = folder.appendingPathComponent(String(i))
            try entry.1.write(to: file)
            return (file, entry.0)
        }
        try check(members, folder.appendingPathComponent("test.lampbundle"))
    }

    @Test func fileTypeAndTitle() throws {
        #expect(LampModuleBundle.filenameExtension == "lampbundle")
        #expect(LampModuleBundle.typeIdentifier == "com.neus.lamp-bible.lampbundle")
        #expect(LampModuleBundle.isBundle(URL(fileURLWithPath: "A.LampBundle")))
        #expect(!LampModuleBundle.isBundle(URL(fileURLWithPath: "A.lamp")))
        let remote = try #require(URL(string: "https://example.org/A.lampbundle"))
        #expect(!LampModuleBundle.isBundle(remote))
        #expect(LampModuleBundle.filename(titled: "a/b:c") == "a-b-c.lampbundle")
        #expect(LampModuleBundle.filename(titled: "") == "Modules.lampbundle")
        #expect(LampModuleBundle.filename(titled: "  My Series  ") == "My Series.lampbundle")
    }

    @Test func roundTripAcrossBufferBoundaries() throws {
        var large = Data()
        for byte in 1...3 { large.append(Data(repeating: UInt8(byte), count: 1 << 20)) }
        let contents = [("z.lamp", Data([0, 255])), ("a.lamp", large), ("last.lamp", Data())]
        try withFiles(contents) { members, url in
            var progress: [Int] = []
            let written = try LampModuleBundle.write(members, to: url) { progress.append($0) }
            #expect(progress == [0, 1, 2])
            #expect(written == members.map(\.name))
            let archive = try LampZipArchive(data: Data(contentsOf: url))
            #expect(archive.entries.map(\.path) == written)
            for (entry, original) in zip(archive.entries, contents) {
                let bytes = try archive.contents(of: entry)
                #expect(bytes == original.1)
            }
        }
    }

    private let fixture = [
        ("café.lamp", Data("123456789".utf8)),
        ("β.lamp", Data(0..<32)),
        ("空.lamp", Data())
    ]

    @Test func localHeadersCarryCRCAndStoredSizes() throws {
        try withFiles(fixture) { members, url in
            try LampModuleBundle.write(members, to: url)
            let bytes = try Data(contentsOf: url)
            let crcs: [UInt32] = [0xCBF4_3926, 0x9126_7E8A, 0]
            var offset = 0
            for (i, member) in members.enumerated() {
                let size = fixture[i].1.count
                try #require(bytes.count >= offset + 30)
                func field<T: FixedWidthInteger>(_ index: Int, _: T.Type) -> T {
                    bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset + index, as: T.self)) }
                }
                #expect(field(0, UInt32.self) == 0x0403_4B50)
                #expect(field(8, UInt16.self) == 0)
                #expect(field(14, UInt32.self) == crcs[i])
                #expect(field(18, UInt32.self) == size)
                #expect(field(22, UInt32.self) == size)
                #expect(field(26, UInt16.self) == member.name.utf8.count)
                #expect(field(28, UInt16.self) == 0)
                offset += 30 + member.name.utf8.count + size
            }
        }
    }

    @Test func repeatedWritesMatchTheCanonicalBytes() throws {
        try withFiles(fixture) { members, url in
            let other = url.appendingPathExtension("second")
            try LampModuleBundle.write(members, to: url)
            try LampModuleBundle.write(members, to: other)
            let bytes = try Data(contentsOf: url)
            #expect(try Data(contentsOf: other) == bytes)
            // Independently produced with Python's zipfile, made by DOS 2.0 with zero attributes.
            #expect(LampSyncContentRevision.digest(for: bytes)
                == "94a9d26dab31cdf3209493a1c40fa866cb0ca8b808ebb2cff91ae55159533964")
        }
    }

    @Test func refusesBadNamesWithoutLeavingAFile() throws {
        let bad = [
            "a/b.lamp", "../x.lamp", "x.json", ".lamp", "", "a\0b.lamp", "x.LAMP",
            String(repeating: "a", count: 251) + ".lamp",
            String(repeating: "é", count: 125) + "x.lamp"
        ]
        try withFiles(fixture) { members, url in
            for name in bad {
                #expect(!LampModuleBundle.isMemberName(name))
                #expect(throws: LampModuleBundle.WriteError.invalidName(name)) {
                    try LampModuleBundle.write([(members[0].file, name)], to: url)
                }
                #expect(!FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @Test func resolvesCollisionsByUTF8Bytes() throws {
        let long = "a" + String(repeating: "é", count: 124) + "x.lamp"
        let names = ["x.lamp", "x.lamp", "x-2.lamp", "x.lamp", "café.lamp", "cafe\u{301}.lamp", long, long]
        try withFiles(names.map { ($0, Data()) }) { members, url in
            let written = try LampModuleBundle.write(members, to: url)
            let archive = try LampZipArchive(data: Data(contentsOf: url))
            #expect(archive.entries.map { LampExactID($0.path) } == written.map(LampExactID.init))
            try #require(written.count == names.count)
            #expect(written.prefix(4) == ["x.lamp", "x-2.lamp", "x-2-2.lamp", "x-3.lamp"])
            #expect(written[4...6].map(LampExactID.init) == names[4...6].map(LampExactID.init))
            #expect(written[7] == "a" + String(repeating: "é", count: 123) + "-2.lamp")
            #expect(written.allSatisfy(LampModuleBundle.isMemberName))
            #expect(Set(written.map(LampExactID.init)).count == names.count)
        }
    }

    @Test func limitsIncludeBothSetsOfHeaders() {
        #expect(LampModuleBundle.mostMembers == 1_000)
        #expect(LampModuleBundle.holds(byteCounts: Array(repeating: 0, count: 1_000)))
        #expect(!LampModuleBundle.holds(byteCounts: Array(repeating: 0, count: 1_001)))
        #expect(!LampModuleBundle.holds(byteCounts: [-1]))
        #expect(!LampModuleBundle.holds(byteCounts: [.max]))
        #expect(!LampModuleBundle.holds(byteCounts: [1 << 32]))
        #expect(!LampModuleBundle.holds(byteCounts: [5 << 29, 5 << 29]))
        let room = Int64(UInt32.max) - (30 + 255 + 46 + 255)
        #expect(LampModuleBundle.holds(byteCounts: [room]))
        #expect(!LampModuleBundle.holds(byteCounts: [room + 1]))
    }

    @Test func refusesTooManyBeforeWriting() throws {
        try withFiles([("x.lamp", Data([1]))]) { members, url in
            let tooMany = Array(repeating: members[0], count: 1_001)
            #expect(throws: LampModuleBundle.WriteError.tooLarge) {
                try LampModuleBundle.write(tooMany, to: url)
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func checksCombinedFileSizesBeforeWriting() throws {
        enum UnexpectedWrite: Error { case member }
        try withFiles([("x.lamp", Data(count: 5 << 20))]) { members, url in
            let oversized = Array(repeating: members[0], count: 1_000)
            #expect(throws: LampModuleBundle.WriteError.tooLarge) {
                try LampModuleBundle.write(oversized, to: url) { _ in throw UnexpectedWrite.member }
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func changedSizeAfterPreflightRemovesThePartialFile() throws {
        for size in [0, 33] {
            try withFiles(fixture) { members, url in
                #expect(throws: LampModuleBundle.WriteError.changedWhileRead(members[1].name)) {
                    try LampModuleBundle.write(members, to: url) { i in
                        if i == 0 { try Data(count: size).write(to: members[1].file) }
                    }
                }
                #expect(!FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @Test func missingSecondSourceLeavesNoBundle() throws {
        try withFiles(fixture) { members, url in
            try FileManager.default.removeItem(at: members[1].file)
            #expect(throws: (any Error).self) {
                try LampModuleBundle.write(members, to: url)
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func throwingAfterAMemberRemovesThePartialFile() throws {
        enum Stop: Error { case now }
        try withFiles(fixture) { members, url in
            #expect(throws: Stop.now) {
                try LampModuleBundle.write(members, to: url) { i in
                    #expect(i == 0)
                    let partial = try Data(contentsOf: url)
                    #expect(partial.suffix(fixture[0].1.count) == fixture[0].1)
                    throw Stop.now
                }
            }
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func existingDestinationSurvivesEvenWhenItIsASource() throws {
        try withFiles(fixture) { members, url in
            let existing = Data([1, 2, 3])
            try existing.write(to: url)
            for (destination, original) in [(url, existing), (members[1].file, fixture[1].1)] {
                #expect(throws: (any Error).self) {
                    try LampModuleBundle.write(members, to: destination)
                }
                #expect(try Data(contentsOf: destination) == original)
            }
        }
    }
}
