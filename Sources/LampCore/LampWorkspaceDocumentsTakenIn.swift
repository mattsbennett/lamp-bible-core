import Dispatch
import Foundation
import LampModuleKit

/// A slow reader can fall arbitrarily many installations behind. Keep a
/// small window in memory and spill older pairs to private temporary files.
/// Only the producer spills, after unlocking. No consumer waits on the
/// document lock while reading the pair.
public final class LampWorkspaceBodies: @unchecked Sendable {
    public static let residentLimit = 8
    public var isResident: Bool { lock.withLock { pair != nil } }

    public struct Pair: Codable, Sendable {
        public let before: Data?
        public let after: Data?
    }

    private let lock = NSLock()
    private var pair: Pair?
    private var file: URL?
    #if DEBUG
    public var spillURL: URL? { lock.withLock { file } }
    #endif

    public init(_ before: Data?, _ after: Data?) {
        pair = Pair(before: before, after: after)
    }

    public func spill() throws {
        // Each pair has a single producer. A concurrent reader can still
        // use the resident copy while the temporary file is being written.
        guard let pair = lock.withLock({ pair }) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try PropertyListEncoder().encode(pair).write(to: url, options: .withoutOverwriting)
        lock.withLock {
            file = url
            self.pair = nil
        }
    }

    public func read() throws -> Pair {
        try lock.withLock {
            if let pair { return pair }
            guard let file else { throw CocoaError(.fileReadUnknown) }
            return try PropertyListDecoder().decode(Pair.self, from: Data(contentsOf: file))
        }
    }

    deinit {
        if let file { try? FileManager.default.removeItem(at: file) }
    }
}

/// Register a spill before leaving the producer's lock. A turn can finish
/// while the temporary write is still running, even after a resident read.
public final class LampWorkspaceSpills: @unchecked Sendable {
    public init() {}

    private let group = DispatchGroup()
    private let lock = NSLock()
    private var failures = 0
    public var failureCount: Int { lock.withLock { failures } }

    public func reserve(_ work: @escaping @Sendable () throws -> Void) -> @Sendable () -> Void {
        group.enter()
        return { [self] in
            do { try work() }
            catch { lock.withLock { failures += 1 } }
            group.leave()
        }
    }

    public func wait() async {
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { continuation.resume() }
        }
    }
}

/// A subscription begins before the opening read. Each editor retains its
/// own outstanding changes, even while another editor finishes leaving.
public final class LampWorkspaceDocumentsTakenIn: @unchecked Sendable {
    public struct Change: Sendable {
        public let id: UUID
        public let url: URL
        public let generation: UInt64
        public let source: LampDocumentPublication.Source
        public let bodies: LampWorkspaceBodies
        public let duringOpening: Bool
    }

    private let lock = NSLock()
    private var pending: [Data: [Change]] = [:]
    private var opening = true

    private struct Recent { weak var pair: LampWorkspaceBodies? }
    private var recent: [Recent] = []
    private var watched = Set<Data>()
    private var subscription: LampDocumentPublication.Subscription?
    private let prefix: Data
    public let spills = LampWorkspaceSpills()

    public init(in workspace: URL) {
        // Derive the directory from a child route so it goes through
        // the same parent resolution as every publication.
        prefix = LampDocumentPublication.route(workspace.appendingPathComponent("x")).dropLast()
        subscription = LampDocumentPublication.Subscription { [weak self] change in
            self?.receive(change)
        }
    }

    public func finishedOpening() {
        lock.withLock { opening = false }
    }

    private func receive(_ change: LampDocumentPublication) -> (@Sendable () -> Void)? {
        guard change.route.starts(with: prefix) else { return nil }
        // Nested context attachments can be very large. Only a hand-opened
        // one has an editor. At the top level also watch for new companions.
        let companion = isCompanion(change.url, route: change.route)
        return lock.withLock {
            guard companion || watched.contains(change.route) else { return nil }
            let bodies = LampWorkspaceBodies(change.before.data, change.installed)
            pending[change.route, default: []].append(Change(
                id: change.id, url: change.url, generation: change.generation, source: change.source,
                bodies: bodies, duringOpening: opening
            ))
            recent.append(Recent(pair: bodies))
            guard recent.count > LampWorkspaceBodies.residentLimit, let older = recent.removeFirst().pair else { return nil }
            // If temporary storage fails keep the originals for this look.
            return spills.reserve { try older.spill() }
        }
    }

    private func isCompanion(_ url: URL, route: Data) -> Bool {
        !route.dropFirst(prefix.count).contains(UInt8(ascii: "/"))
            && LampWritingWorkspaceLayout.isDocumentName(url.lastPathComponent)
    }

    @discardableResult
    public func watch(_ url: URL) -> Data? {
        let route = LampDocumentPublication.route(url)
        guard !isCompanion(url, route: route) else { return nil }
        return lock.withLock { watched.insert(route).inserted ? route : nil }
    }

    public func stopWatching(_ route: Data) {
        let removed = lock.withLock {
            watched.remove(route)
            return pending.removeValue(forKey: route)
        }
        withExtendedLifetime(removed) {}
    }

    // Keep receiving while history drains. Once the queue looks empty,
    // detach and let every committed reservation reach it before the last take.
    public func takeForExit() async -> [Data: [Change]] {
        if lock.withLock({ pending.isEmpty }) { await subscription?.finish() }
        return lock.withLock {
            let batch = pending
            pending = [:]
            return batch
        }
    }

    // A file may have both arrived and gone between two listings.
    public var outstanding: [URL] { lock.withLock { pending.values.compactMap { $0.last?.url } } }

    public func changes(at url: URL, after position: UInt64, through generation: UInt64) -> [Change] {
        let route = LampDocumentPublication.route(url)
        let entries = lock.withLock { pending[route] ?? [] }
        return entries.filter { $0.generation > position && $0.generation <= generation }
    }

    public func accepted(at url: URL, through generation: UInt64) {
        let route = LampDocumentPublication.route(url)
        // Release temporary files outside the subscription lock.
        let removed = lock.withLock { () -> [Change]? in
            guard let entries = pending[route], let first = entries.first, first.generation <= generation,
                  let last = entries.last else { return nil }
            pending[route] = last.generation <= generation ? nil : entries.filter { $0.generation > generation }
            return entries
        }
        withExtendedLifetime(removed) {}
    }
}
