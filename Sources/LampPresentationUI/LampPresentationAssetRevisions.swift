#if canImport(SwiftUI)
import Foundation
import Observation

/// Each deck file's revision as last read from the disk, so a slide drawn
/// on the main thread names its pictures' revisions without asking the
/// disk.
///
/// Every key a slide looks its pictures, their readings and its words'
/// judgements up by starts with the file's revision. Read from the disk at
/// each look, a slide list on a phone spent 7% of its main thread in
/// `lstat` and `getattrlist` while it scrolled. So the main thread reads a
/// file's revision once, at its first look, and from then on takes the
/// one kept here, which is read again off the main thread a second after
/// it was last read. A file replaced in place is so seen within about a
/// second of a look at it, and `changes` tells the slides that drew it to
/// draw again, under its new revision: a replaced file is still read
/// again, a moment later rather than at once.
///
/// Off the main thread, a revision is read from the disk each time, as a
/// read that is about to open the file can afford it.
final class LampPresentationAssetRevisions: @unchecked Sendable {
    static let shared = LampPresentationAssetRevisions()

    /// How long a revision is taken as it was read before it is read again.
    static let lifetime: TimeInterval = 1

    private struct Kept {
        var revision: String
        var read: TimeInterval
    }

    private let lock = NSLock()
    private var kept: [String: Kept] = [:]
    private var rereading: Set<String> = []
    private let queue = DispatchQueue(label: "lamp.asset-revisions", qos: .utility)

    /// The revision of the file at `url`, read by `read` from the disk
    /// where it must be.
    func revision(of url: URL, read: @escaping @Sendable (URL) -> String) -> String {
        let path = url.path
        let now = ProcessInfo.processInfo.systemUptime
        guard Thread.isMainThread else {
            let revision = read(url)
            keep(revision, at: path, readAt: now)
            return revision
        }
        lock.lock()
        let held = kept[path]
        let stale = held.map { now - $0.read >= Self.lifetime && !rereading.contains(path) } ?? false
        if stale { rereading.insert(path) }
        lock.unlock()
        guard let held else {
            let revision = read(url)
            keep(revision, at: path, readAt: now)
            return revision
        }
        if stale {
            queue.async { self.reread(url, read: read) }
        }
        return held.revision
    }

    @discardableResult
    private func keep(_ revision: String, at path: String, readAt time: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let changed = kept[path].map { $0.revision != revision } ?? false
        kept[path] = Kept(revision: revision, read: time)
        return changed
    }

    private func reread(_ url: URL, read: @Sendable (URL) -> String) {
        let revision = read(url)
        let changed = keep(revision, at: url.path, readAt: ProcessInfo.processInfo.systemUptime)
        lock.lock()
        rereading.remove(url.path)
        lock.unlock()
        if changed {
            DispatchQueue.main.async { LampPresentationAssetChanges.shared.generation += 1 }
        }
    }

    /// Reads every kept revision again now, off the main thread, and
    /// returns once the slides have been told of any that changed: as a
    /// second's wait would, for tests.
    func rereadAll(read: @escaping @Sendable (URL) -> String) async {
        lock.lock()
        let paths = Array(kept.keys)
        lock.unlock()
        let changed = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            queue.async {
                var any = false
                for path in paths {
                    let url = URL(fileURLWithPath: path)
                    if self.keep(read(url), at: path, readAt: ProcessInfo.processInfo.systemUptime) { any = true }
                }
                done.resume(returning: any)
            }
        }
        if changed {
            await MainActor.run { LampPresentationAssetChanges.shared.generation += 1 }
        }
    }
}

/// Bumped when a kept revision is found changed: a slide reads it as it
/// draws, so it draws again when one of its files was replaced.
@Observable
final class LampPresentationAssetChanges: @unchecked Sendable {
    static let shared = LampPresentationAssetChanges()
    var generation = 0
}
#endif
