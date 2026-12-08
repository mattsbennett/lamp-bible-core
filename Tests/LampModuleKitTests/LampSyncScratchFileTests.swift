import Foundation
@testable import LampModuleKit
import Testing

/// The phone's launch sweep, applied to one entry of the temporary directory.
///
/// The app's `TemporaryFileSweeper` lists the temporary directory once and
/// removes each entry directly in it whose name is one the app gives its
/// scratch files and whose modification date is older than the launch. This
/// is that rule, judged for the one entry holding a file a test names, so
/// that it never touches what other tests, running at the same time, have
/// in the directory. A test that lists the real directory would race them.
enum LaunchSweep {
    /// The entry directly in the temporary directory that holds `url`: `url`
    /// itself, when it is directly there.
    static func entry(holding url: URL) -> URL {
        let directory = FileManager.default.temporaryDirectory.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.count > directory.count, Array(components.prefix(directory.count)) == directory else {
            Issue.record("\(url.path) is not in the temporary directory")
            return url
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent(components[directory.count])
    }

    /// Removes the entry holding `url` if the sweep would, and says whether
    /// it did.
    @discardableResult
    static func takes(entryHolding url: URL, launchedAt launch: Date) throws -> Bool {
        let entry = entry(holding: url)
        guard isLeftover(named: entry.lastPathComponent),
              let modified = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate,
              modified < launch
        else { return false }
        try FileManager.default.removeItem(at: entry)
        return true
    }

    /// The sweeper's own name rule, as the iOS app has it.
    static func isLeftover(named name: String) -> Bool {
        if name.hasPrefix("NSIRD_") { return true }
        if name.hasPrefix("lamp-") {
            let stem = (name as NSString).deletingPathExtension
            return UUID(uuidString: String(stem.suffix(36))) != nil
        }
        for suffix in [".db", ".db-wal", ".db-shm", ".db-journal"] where name.hasSuffix(suffix) {
            return UUID(uuidString: String(name.dropLast(suffix.count))) != nil
        }
        return UUID(uuidString: name) != nil
    }

    /// A launch a minute ago: after anything dated by `oldDate`, before
    /// anything a test makes.
    static func launch() -> Date { Date().addingTimeInterval(-60) }

    /// A file's date from long before any launch, as a file last changed on
    /// an earlier day has.
    static let oldDate = Date(timeIntervalSince1970: 0)

    static func backdate(_ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
    }

    static func modified(_ url: URL) throws -> Date? {
        try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Whether the file is dated before `launch`: what the sweep would judge
    /// it by, were it at a scratch name of its own.
    static func isDated(_ url: URL, before launch: Date) -> Bool {
        guard let modified = try? modified(url) else { return false }
        return modified < launch
    }
}

/// Scratch files against the phone's launch sweep, which runs beside the
/// first pass of a launch and removes old-dated scratch names
/// (`LampSyncScratchFile`).
struct LampSyncScratchFileTests {
    /// A folder store's read keeps the date of the file it copies, as the
    /// iOS app relies on. Read through `with`, the copy is in a folder made
    /// now, and the sweep leaves it; read to a bare scratch name, the same
    /// copy is swept.
    @Test func aCopyReadThroughWithIsNotSwept() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("scratch-file-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("notes.lamp")
        try Data("written yesterday".utf8).write(to: source)
        try LaunchSweep.backdate(source)
        let store = LampSyncDirectoryStore(root: root) { _ in }
        let launch = LaunchSweep.launch()

        let read = try await LampSyncScratchFile.with { scratch -> Data in
            let file = try #require(try await store.read(path: "notes.lamp", into: scratch))
            #expect(try LaunchSweep.modified(file.url) == LaunchSweep.oldDate, "the copy keeps its source's date")
            #expect(try !LaunchSweep.takes(entryHolding: file.url, launchedAt: launch))
            return try Data(contentsOf: file.url)
        }
        #expect(read == Data("written yesterday".utf8))

        // The control: the same read to a bare scratch name is what the
        // sweep takes, so the sweep above was a real one.
        let bare = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: bare) }
        _ = try #require(try await store.read(path: "notes.lamp", into: bare))
        #expect(try LaunchSweep.takes(entryHolding: bare, launchedAt: launch))
        #expect(!FileManager.default.fileExists(atPath: bare.path))
    }

    /// What the sweep sees of a `with` is one entry with a scratch name, and
    /// nothing is left of it afterwards, however the work ended.
    @Test func withLeavesNothingBehindAfterReturningOrThrowing() async throws {
        let returned = try await LampSyncScratchFile.with { scratch -> URL in
            let entry = LaunchSweep.entry(holding: scratch)
            #expect(entry != scratch, "the scratch is inside a folder of its own")
            #expect(entry.lastPathComponent.hasPrefix(LampSyncScratchFile.prefix))
            #expect(UUID(uuidString: String(entry.lastPathComponent.dropFirst(LampSyncScratchFile.prefix.count))) != nil)
            #expect(LaunchSweep.isLeftover(named: entry.lastPathComponent), "a kill leaves it for the sweep")
            try Data("body".utf8).write(to: scratch)
            try Data("beside it".utf8).write(to: scratch.appendingPathExtension("sqlite"))
            return entry
        }
        #expect(!FileManager.default.fileExists(atPath: returned.path))

        struct Failed: Error {}
        var thrown: URL?
        do {
            try await LampSyncScratchFile.with { scratch in
                thrown = LaunchSweep.entry(holding: scratch)
                try Data("body".utf8).write(to: scratch)
                throw Failed()
            }
            Issue.record("the work's error was not passed on")
        } catch is Failed {}
        let entry = try #require(thrown)
        #expect(!FileManager.default.fileExists(atPath: entry.path))
    }
}
