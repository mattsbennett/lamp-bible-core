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
/// one kept here. Each look has it read again off the main thread, no
/// later than a second after it was last read, and `changes` tells the
/// slides to draw again where it changed: a file replaced in place is
/// still read again, within about a second of a look at it rather than
/// at the look itself.
///
/// Off the main thread, a revision is read from the disk each time, as a
/// read that is about to open the file can afford it, and a change found
/// so is told to the slides too.
final class LampPresentationAssetRevisions: @unchecked Sendable {
    static let shared = LampPresentationAssetRevisions()

    /// How long a revision is taken as it was read before it is read again.
    static let lifetime: TimeInterval = 1

    /// The most files kept: past it, all are let go, to be read again at
    /// their next look.
    static let keptAtMost = 4_096

    private struct Kept {
        var revision: String
        var read: TimeInterval
    }

    /// A path by its bytes: two names a `String` holds equal, as composed
    /// and decomposed accents, can be two files.
    private typealias Path = [UInt8]

    private let lock = NSLock()
    private var kept: [Path: Kept] = [:]
    private var rereading: Set<Path> = []
    /// How many changes to each kept file the slides were told of.
    private var told: [Path: Int] = [:]
    private let queue = DispatchQueue(label: "lamp.asset-revisions", qos: .utility)

    /// The revision of the file at `url`, read by `read` from the disk
    /// where it must be.
    func revision(of url: URL, read: @escaping @Sendable (URL) -> String) -> String {
        let path = Path(url.path.utf8)
        guard Thread.isMainThread else { return readNow(url, path, read: read) }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let held = kept[path]
        let asks = held != nil && rereading.insert(path).inserted
        lock.unlock()
        guard let held else { return readNow(url, path, read: read) }
        if asks {
            // As soon as a second has passed since it was read: a file
            // replaced just after that read is seen though this slide is
            // looked at no more.
            let wait = max(0, Self.lifetime - (now - held.read))
            queue.asyncAfter(deadline: .now() + wait) { self.reread(url, path, read: read) }
        }
        return held.revision
    }

    /// The revision of the file at `url` as the disk has it now, kept for
    /// the next look: for a check that must see a file replaced a moment
    /// ago, as a wash's confirmation must (record 0111).
    func freshRevision(of url: URL, read: @Sendable (URL) -> String) -> String {
        readNow(url, Path(url.path.utf8), read: read)
    }

    private func readNow(_ url: URL, _ path: Path, read: (URL) -> String) -> String {
        let revision = read(url)
        if keep(revision, at: path) { tell(path) }
        return revision
    }

    /// Keeps `revision`, and says whether it differs from the one kept.
    private func keep(_ revision: String, at path: Path) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let changed = kept[path].map { $0.revision != revision } ?? false
        if kept[path] == nil, kept.count >= Self.keptAtMost {
            kept.removeAll()
            told.removeAll()
        }
        kept[path] = Kept(revision: revision, read: ProcessInfo.processInfo.systemUptime)
        return changed
    }

    private func reread(_ url: URL, _ path: Path, read: (URL) -> String) {
        let revision = read(url)
        let changed = keep(revision, at: path)
        lock.lock()
        rereading.remove(path)
        lock.unlock()
        if changed { tell(path) }
    }

    /// Tells the slides the file at `path` changed.
    private func tell(_ path: Path) {
        lock.lock()
        told[path, default: 0] += 1
        lock.unlock()
        DispatchQueue.main.async { LampPresentationAssetChanges.shared.generation += 1 }
    }

    /// How many changes to the file at `url` the slides have been told
    /// of: for tests.
    func timesTold(of url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return told[Path(url.path.utf8)] ?? 0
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
                    let url = URL(fileURLWithPath: String(decoding: path, as: UTF8.self))
                    if self.keep(read(url), at: path) {
                        any = true
                        self.lock.lock()
                        self.told[path, default: 0] += 1
                        self.lock.unlock()
                    }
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
