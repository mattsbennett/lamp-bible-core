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

    @Test func memberSuffixCanShareAGraphemeWithTheID() throws {
        let id = "x\u{0D4E}"
        let name = id + ".lamp"
        #expect(LampModuleIdentifier.isValid(id))
        #expect(LampModuleBundle.isMemberName(name))
        try withFiles([(name, Data())]) { members, url in
            let written = try LampModuleBundle.write(members + members, to: url)
            #expect(written == [name, id + "-2.lamp"])
            let contents = try Contents(fileAt: url)
            #expect(contents.members.map(\.name) == written)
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

extension LampModuleBundleTests {
    private typealias Contents = LampModuleBundle.Contents
    private typealias ReadError = LampModuleBundle.ReadError

    @Test func errorMessages() {
        typealias WriteError = LampModuleBundle.WriteError
        #expect(WriteError.invalidName("").localizedDescription == "A module has an invalid filename.")
        #expect(WriteError.tooLarge.localizedDescription == "These modules are too large to share as one file.")
        #expect(WriteError.changedWhileRead("a.lamp").localizedDescription
            == "A module changed while it was being shared. Try again.")
        #expect(ReadError.notABundle.localizedDescription == "This isn't a Lamp module bundle.")
        #expect(ReadError.damaged.localizedDescription == "This module bundle is damaged and can't be opened.")
        #expect(ReadError.newerFormat.localizedDescription
            == "This module bundle was made by a newer version of Lamp. Update Lamp to open it.")
        #expect(ReadError.empty.localizedDescription == "This module bundle holds no modules.")
    }

    @Test func unpacksInOrderAcrossBufferBoundaries() throws {
        var large = Data(repeating: 0xAA, count: 1 << 20)
        large.append(contentsOf: [1, 2, 3])
        let originals = [("z.lamp", large), ("a.lamp", Data()), ("z.lamp", Data([9]))]
        try withFiles(originals) { members, url in
            let names = try LampModuleBundle.write(members, to: url)
            let contents = try Contents(fileAt: url)
            #expect(contents.members.map(\.name) == names)
            #expect(contents.members.map(\.byteCount) == originals.map { Int64($0.1.count) })
            #expect(contents.unknownEntries == 0)
            let folder = url.appendingPathExtension("out")
            let files = try contents.unpack(into: folder)
            try #require(files.count == originals.count)
            for i in files.indices {
                #expect(files[i].path == folder.path + "/\(i)/\(names[i])")
                #expect(try Data(contentsOf: files[i]) == originals[i].1)
            }
        }
    }

    @Test func opensWriterNamesByteForByte() throws {
        let names = [
            "..lamp", "...lamp", "a..b.lamp", " .lamp", "A_b-2.lamp", "a_b-2.lamp",
            "café.lamp", "cafe\u{301}.lamp", "書.lamp", String(repeating: "é", count: 125) + ".lamp"
        ]
        try withFiles(names.map { ($0, Data()) }) { members, url in
            let written = try LampModuleBundle.write(members + members, to: url)
            let contents = try Contents(fileAt: url)
            #expect(contents.members.map { LampExactID($0.name) } == written.map(LampExactID.init))
        }
    }

    @Test func skipsUnknownEntriesWithoutGivingThemFolders() throws {
        try withFiles([]) { _, url in
            let zip = makeZip([("manifest.json", Data([1]), false), ("x.lamp", Data(), false)])
            try zip.write(to: url)
            let contents = try Contents(fileAt: url)
            #expect(contents.unknownEntries == 1)
            #expect(contents.members.map(\.name) == ["x.lamp"])
            let folder = url.appendingPathExtension("out")
            let files = try contents.unpack(into: folder)
            #expect(files.map(\.path) == [folder.path + "/0/x.lamp"])
            #expect(try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted() == ["0", "0/x.lamp"])

            var badHeader = zip
            badHeader[30] ^= 1
            try badHeader.write(to: url)
            let changed = try Contents(fileAt: url)
            #expect(throws: ReadError.damaged) { try changed.unpack(into: folder.appendingPathExtension("bad")) }
        }
    }

    @Test func corruptSecondBodyOpensButRollsBackBothFiles() throws {
        try withFiles(fixture) { members, url in
            try LampModuleBundle.write(members, to: url)
            var zip = try Data(contentsOf: url)
            let second = 30 + members[0].name.utf8.count + fixture[0].1.count
            zip[second + 30 + members[1].name.utf8.count] ^= 1
            try zip.write(to: url)
            let contents = try Contents(fileAt: url)
            let folder = url.appendingPathExtension("out")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            #expect(throws: ReadError.damaged) { try contents.unpack(into: folder) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
    }

    @Test func outputCollisionRollsBackOnlyNewFiles() throws {
        try withFiles(fixture) { members, url in
            try LampModuleBundle.write(members, to: url)
            let contents = try Contents(fileAt: url)
            let folder = url.appendingPathExtension("out")
            let existing = folder.appendingPathComponent("1")
            try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
            let file = existing.appendingPathComponent(members[1].name)
            try Data([42]).write(to: file)
            #expect(throws: (any Error).self) { try contents.unpack(into: folder) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["1"])
            #expect(try Data(contentsOf: file) == Data([42]))
        }
    }

    private func refuses(
        _ data: Data, at url: URL, as error: ReadError, _ reason: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try data.write(to: url)
        #expect(throws: error, "\(reason)", sourceLocation: sourceLocation) { try Contents(fileAt: url) }
    }

    @Test func distinguishesEmptyFromNonBundles() throws {
        try withFiles([]) { _, url in
            try refuses(Data([0]), at: url, as: .notABundle, "short")
            try refuses(Data(count: 64), at: url, as: .notABundle, "not a zip")
            try refuses(makeZip([]), at: url, as: .empty, "no entries")
            try refuses(makeZip([("manifest.json", Data(), false)]), at: url, as: .empty, "only unknown")
        }
    }

    @Test func refusesUnsafeAndDuplicateNamesEvenAmongUnknownEntries() throws {
        try withFiles([]) { _, url in
            for name in ["", ".", "..", "/x.lamp", "a/b.lamp", "../x.lamp", "a\\b", "a\0b", "x.lamp", "manifest.json"] {
                let zip = makeZip([("x.lamp", Data(), false), ("manifest.json", Data(), false), (name, Data(), false)])
                try refuses(zip, at: url, as: .damaged, name)
            }
        }
    }

    private var pair: [(String, Data)] { [("a.lamp", Data([1])), ("b.lamp", Data([2]))] }

    @Test func refusesNoncanonicalLayout() throws {
        try withFiles(pair) { members, url in
            try LampModuleBundle.write(members, to: url)
            let zip = try Data(contentsOf: url)
            let end = zip.count - 22
            let first = 2 * (30 + 6 + 1)
            let second = first + 46 + 6
            func damaged(_ reason: String, _ change: (inout Data) -> Void) throws {
                var copy = zip
                change(&copy)
                try refuses(copy, at: url, as: .damaged, reason)
            }
            try damaged("truncated") { $0.removeLast() }
            try damaged("trailing byte") { $0.append(0) }
            try damaged("end comment") { $0[end + 20] = 1; $0.append(65) }
            try damaged("end comment length") { $0[end + 20] = 1 }
            try damaged("disk count") { $0[end + 8] = 1 }
            try damaged("wrong count") { $0[end + 8] = 1; $0[end + 10] = 1 }
            try damaged("directory size") { $0[end + 12] += 1 }
            try damaged("directory offset") { $0[end + 16] -= 1 }
            try damaged("signature") { $0[first] = 0 }
            try damaged("timestamp") { $0[first + 14] = 0 }
            try damaged("not UTF-8") { $0[first + 46] = 0xFF }
            try damaged("missing UTF-8 flag") { $0[first + 9] = 0 }
            try damaged("different sizes") { $0[first + 24] = 2 }
            try damaged("same local header") { $0[second + 42] = 0 }
            try damaged("gap between entries") {
                $0[second + 42] += 1
                $0[end + 16] += 1
                $0.insert(0, at: 37)
            }
            try damaged("gap before directory") {
                $0[end + 16] += 1
                $0.insert(0, at: first)
            }
            let entry = [("a.lamp", Data(), false)]
            try refuses(makeZip(entry, firstExtra: Data([1, 0, 0, 0])), at: url, as: .damaged, "extra")
            try refuses(makeZip(entry, firstComment: Data([1])), at: url, as: .damaged, "comment")
        }
    }

    @Test func refusesNewerFeaturesAndZIP64() throws {
        try withFiles(pair) { members, url in
            try LampModuleBundle.write(members, to: url)
            let zip = try Data(contentsOf: url)
            let end = zip.count - 22
            let first = 2 * (30 + 6 + 1)
            for (index, bit) in [(10, 8), (8, 1), (8, 8)] {
                var changed = zip
                changed[index - 2] |= UInt8(bit)
                changed[first + index] |= UInt8(bit)
                try refuses(changed, at: url, as: .newerFormat, "field \(index) bit \(bit)")
            }
            for (offset, width) in [(end + 4, 2), (end + 6, 2), (end + 8, 2), (end + 10, 2),
                                    (end + 12, 4), (end + 16, 4), (first + 20, 4), (first + 24, 4),
                                    (first + 34, 2), (first + 42, 4)] {
                var marked = zip
                marked.replaceSubrange(offset..<(offset + width), with: repeatElement(0xFF, count: width))
                try refuses(marked, at: url, as: .newerFormat, "ZIP64 field at \(offset)")
            }
            var locator = zip
            locator.insert(contentsOf: Data([0x50, 0x4B, 6, 7]) + Data(count: 16), at: end)
            try refuses(locator, at: url, as: .newerFormat, "ZIP64 locator")
            let tooMany = (0...LampModuleBundle.mostMembers).map { ("\($0).lamp", Data(), false) }
            try refuses(makeZip(tooMany), at: url, as: .newerFormat, "entry limit")
        }
    }

    @Test func refusesOversizedDirectoryBeforeParsingIt() throws {
        try withFiles([]) { _, url in
            // The comment inflates the directory while keeping its end offset exact.
            // Reaching the deflated entry would report newerFormat.
            let zip = makeZip([("a.lamp", Data([1]), true)], firstComment: Data(count: 65_535))
            try refuses(zip, at: url, as: .damaged, "oversized directory")
        }
    }

    @Test func refusesOverlongNameWithinDirectoryBudget() throws {
        try withFiles([]) { _, url in
            let name = String(repeating: "é", count: 128)
            let zip = makeZip([("a.lamp", Data(), false), (name, Data(), false)])
            try refuses(zip, at: url, as: .damaged, "256-byte name")
        }
    }

    @Test func unpackRefusesFileThatGrewAfterOpening() throws {
        try withFiles(pair) { members, url in
            try LampModuleBundle.write(members, to: url)
            let contents = try Contents(fileAt: url)
            var zip = try Data(contentsOf: url)
            zip.append(0)
            try zip.write(to: url)
            let folder = url.appendingPathExtension("out")
            #expect(throws: ReadError.damaged) { try contents.unpack(into: folder) }
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test func directoryMustFitWithinTheWriterLimit() throws {
        try withFiles([]) { _, url in
            let size = UInt32.max - 37
            let offset = size + 36
            var tail = Data(makeZip([("a.lamp", Data(), false)]).dropFirst(36))
            func set(_ value: UInt32, at index: Int) {
                withUnsafeBytes(of: value.littleEndian) {
                    tail.replaceSubrange(index..<(index + 4), with: $0)
                }
            }
            set(size, at: 20)
            set(size, at: 24)
            set(offset, at: tail.count - 6)
            // Leave the body as a hole. Opening reads only the directory and end.
            try Data().write(to: url)
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seek(toOffset: UInt64(offset))
            try file.write(contentsOf: tail)
            #expect(throws: ReadError.newerFormat) { try Contents(fileAt: url) }
        }
    }

    @Test func checksLocalHeadersOnlyWhenUnpacking() throws {
        try withFiles(pair) { members, url in
            try LampModuleBundle.write(members, to: url)
            let zip = try Data(contentsOf: url)
            for field in [0, 6, 8, 14, 18, 22, 26, 28, 30] {
                let folder = url.appendingPathExtension("out-\(field)")
                var changed = zip
                changed[37 + field] ^= 1
                try changed.write(to: url)
                let contents = try Contents(fileAt: url)
                #expect(throws: ReadError.damaged, "local field \(field)") { try contents.unpack(into: folder) }
                #expect(!FileManager.default.fileExists(atPath: folder.path))
            }
            for field in [18, 22] {
                var marked = zip
                marked.replaceSubrange(field..<(field + 4), with: repeatElement(0xFF, count: 4))
                try marked.write(to: url)
                let contents = try Contents(fileAt: url)
                #expect(throws: ReadError.newerFormat) { try contents.unpack(into: url.appendingPathExtension("out")) }
            }
        }
    }
}
