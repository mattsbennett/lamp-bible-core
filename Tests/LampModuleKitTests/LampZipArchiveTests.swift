import Foundation
import Testing
@testable import LampModuleKit

struct LampZipArchiveTests {
    private let entries = [("a", Data([1]), false), ("b", Data([2]), false)]

    @Test func followsExtraFieldAndCommentToNextEntry() throws {
        let zip = makeZip(entries, firstExtra: Data([1, 0, 0, 0]), firstComment: Data("note".utf8))
        let archive = try LampZipArchive(data: zip)
        #expect(archive.entries.map(\.path) == ["a", "b"])
        let last = try #require(archive.entries.last)
        #expect(try archive.contents(of: last) == Data([2]))
    }

    @Test func omitsEncryptedEntries() throws {
        var zip = makeZip(entries)
        let directory = 2 * (30 + 1 + 1)
        zip[6] |= 1
        zip[directory + 8] |= 1
        #expect(try LampZipArchive(data: zip).entries.map(\.path) == ["b"])
    }

    @Test func refusesZIP64Markers() {
        let zip = makeZip(entries)
        let end = zip.count - 22
        let directory = 2 * (30 + 1 + 1)
        for (offset, width) in [(end + 10, 2), (end + 16, 4), (directory + 20, 4),
                                (directory + 24, 4), (directory + 42, 4)] {
            var marked = zip
            marked.replaceSubrange(offset..<(offset + width), with: repeatElement(0xFF, count: width))
            #expect(throws: LampZipArchive.ReadError.unsupported) {
                try LampZipArchive(data: marked)
            }
        }
    }
}
