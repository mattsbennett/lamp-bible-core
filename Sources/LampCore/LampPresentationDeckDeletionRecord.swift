import Foundation

/// The library's record of the decks it has deleted, changed by one writer
/// at a time in this app. A deletion, a sync and a sweep each read the whole
/// record and write the whole of it back, so two at once would lose what one
/// of them added.
///
/// Every read made to write the record back goes through `update`, or
/// through `withLock` round both. A deletion holds the lock until the deck
/// has gone or its record is put back, so what reads the record to pass it on
/// reads it under the lock too, as `LampPresentationDeckSync` does. Nobody
/// holds it over a wait for anything else. The app's MCP server never writes
/// the record.
public enum LampPresentationDeckDeletionRecord {
    /// Recursive, so what holds it can call something that takes it.
    private static let lock = NSRecursiveLock()

    /// Whether the caller is inside `withLock`, for a test to ask.
    @TaskLocal internal static var isHeldHere = false

    /// Runs just before the caller waits for the lock, for a test to act there.
    @TaskLocal internal static var beforeLocking: (@Sendable () -> Void)?

    public static func withLock<T>(_ body: () throws -> T) rethrows -> T {
        beforeLocking?()
        lock.lock()
        defer { lock.unlock() }
        return try $isHeldHere.withValue(true, operation: body)
    }

    /// Reads the record in `decksDirectory`, lets `change` change it, and
    /// writes it back if it did. Throws `unreadableRecord`, and changes
    /// nothing, where a record is there that this Lamp can't read: writing
    /// over it would lose deletions the other devices haven't heard of.
    @discardableResult
    public static func update<T>(
        in decksDirectory: URL, fileManager: FileManager = .default,
        _ change: (inout LampPresentationDeckDeletionLedger) throws -> T
    ) throws -> T {
        try withLock {
            let url = decksDirectory.appendingPathComponent(LampPresentationDeckSync.deletionsFilename)
            var record = LampPresentationDeckDeletionLedger()
            let attributes: [FileAttributeKey: Any]?
            do {
                attributes = try fileManager.attributesOfItem(atPath: url.path)
            } catch CocoaError.fileReadNoSuchFile {
                attributes = nil
            }
            if let attributes {
                guard attributes[.type] as? FileAttributeType == .typeRegular, let data = try? Data(contentsOf: url),
                      let saved = LampPresentationDeckDeletionLedger.readable(data)
                else { throw LampPresentationDeckSync.MirrorDeletionRefusal.unreadableRecord }
                record = saved
            }
            let before = record
            let answer = try change(&record)
            if record != before {
                try LampPresentationDeckSync.saveDeletions(record, in: decksDirectory, fileManager: fileManager)
            }
            return answer
        }
    }
}
