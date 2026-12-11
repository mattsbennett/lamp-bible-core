import Foundation
import LampModuleKit
import Testing

/// A file's date as it is now, however long the URL asked about was kept.
struct LampFileModificationTests {
    @Test func aKeptURLSeesEveryWrite() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        var seen: [Date] = []
        for round in 0..<20 {
            try Data("v\(round)".utf8).write(to: url, options: .atomic)
            // Dated apart by hand: twenty writes in a row can share one
            // time where the file system's clock is coarser, as Linux's is.
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(round))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            seen.append(try #require(LampFileModification.date(of: url)))
            #expect(seen.last == date)
        }
        #expect(Set(seen).count == seen.count)
        #if canImport(Darwin)
        // What it replaces, on Apple: the same URL asked again answers from
        // what it kept the first time. Linux's Foundation keeps nothing on a
        // URL, so there it would see the write either way.
        let first = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try Data("later".utf8).write(to: url, options: .atomic)
        let again = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(first == again)
        #expect(LampFileModification.date(of: url) != first)
        #endif
    }
}
