import Foundation
import LampModuleKit

/// One completed change at a local route. A missing body means confirmed
/// absence. A read failure throws instead. Bytes include any signature.
public struct LampDocumentPublication: Equatable, Sendable {
    public enum Source: Sendable {
        case download, keptCopy, remoteRemoval, localSave, creation, trash, localRemoval, imported
    }

    public struct Observation: Equatable, Sendable {
        public let data: Data?
        public let generation: UInt64
        fileprivate let route: Data

        init(at url: URL, data: Data?) {
            self.data = data
            route = LampDocumentPublication.route(url)
            generation = LampDocumentPublication.generation(for: route)
        }
    }

    public let url: URL
    public let route: Data
    public let source: Source
    public let before: Observation
    public let installed: Data?
    public let generation: UInt64
    public let modified: Date?

    /// Keep only a counter for an unwatched route. A caller interested in
    /// the next change can retain a watch, which holds one transition even
    /// across removal and recreation. It is not an event history.
    public final class Watch: @unchecked Sendable {
        fileprivate var change: LampDocumentPublication?
        public var latest: LampDocumentPublication? { registry.lock.withLock { change } }
    }

    private struct Route {
        var generation: UInt64 = 0
        weak var watch: Watch?
    }

    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var routes: [Data: Route] = [:]
    }

    private static let registry = Registry()

    /// Standardizing a nonexistent leaf on Darwin can change the prefix
    /// from /var to /private/var. Resolve the existing directory, never
    /// the leaf, so installation and deletion leave the route unchanged.
    private static func location(_ url: URL) -> (directory: URL, path: String) {
        #if canImport(Darwin)
        var parent = url.deletingLastPathComponent()
        var suffix = [url.lastPathComponent]
        while parent.pathComponents.count > 1 && !FileManager.default.fileExists(atPath: parent.path) {
            // A trailing ".." can leave the parent unchanged. Keep the
            // original route for the opener to reject under the lock.
            let next = parent.deletingLastPathComponent()
            guard next.pathComponents.count < parent.pathComponents.count else { return (parent, url.path) }
            suffix.append(parent.lastPathComponent)
            parent = next
        }
        return (parent, parent.resolvingSymlinksInPath().path + "/" + suffix.reversed().joined(separator: "/"))
        #else
        return (url.deletingLastPathComponent(), url.standardizedFileURL.path)
        #endif
    }

    static func path(_ url: URL) -> String { location(url).path }

    /// The exclusion lock deliberately folds even on case-sensitive disks.
    /// Evidence there must still distinguish two real files.
    public static func route(_ url: URL) -> Data {
        let location = location(url)
        #if canImport(Darwin)
        if (try? location.directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames == false {
            return Data(LampCommentaryMediaPlacement.volumeKey(location.path).utf8)
        }
        #endif
        return caseSensitiveKey(location.path)
    }

    static func caseSensitiveKey(_ path: String) -> Data {
        #if canImport(Darwin)
        let bytes = FileManager.default.fileSystemRepresentation(withPath: path)
        return Data(bytes: bytes, count: strlen(bytes))
        #else
        return Data(path.utf8)
        #endif
    }

    public static func watch(_ url: URL) -> Watch {
        let key = route(url)
        return registry.lock.withLock {
            if let watch = registry.routes[key]?.watch { return watch }
            let watch = Watch()
            registry.routes[key, default: Route()].watch = watch
            return watch
        }
    }

    /// Called only inside the corresponding document lock.
    static func generation(at url: URL) -> UInt64 {
        generation(for: route(url))
    }

    private static func generation(for key: Data) -> UInt64 {
        registry.lock.withLock { registry.routes[key]?.generation ?? 0 }
    }

    @discardableResult
    static func record(
        at url: URL, from before: Observation, to data: Data?, source: Source,
        notify: ((Self) -> Void)? = nil
    ) -> Self {
        let key = before.route
        let modified = data == nil ? nil : LampFileModification.date(of: url)
        let change = registry.lock.withLock {
            let next = (registry.routes[key]?.generation ?? 0) + 1
            registry.routes[key, default: Route()].generation = next
            let change = Self(
                url: url, route: key, source: source, before: before, installed: data,
                generation: next, modified: modified
            )
            registry.routes[key]?.watch?.change = change
            return change
        }
        notify?(change)
        return change
    }
}

/// A participant may also need the completed transition in its own memory.
/// Called synchronously under the destination lock. Never wait for an actor,
/// do file work, or enter another document lock here.
public protocol LampDocumentPublicationReceiver: Sendable {
    func didPublish(_ change: LampDocumentPublication)
}
