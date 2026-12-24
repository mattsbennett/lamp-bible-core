import Foundation

/// Owns one fresh domain. Keep the owner until all clients of the suite are done.
///
/// A test that isn't about saving settings asks for them `inMemory`. macOS
/// saves each domain in a file, through one process that may have 256 open:
/// some hundred tests at once, each with a domain of its own, and it refuses
/// their writes, which a sync pass reports as a failure.
package final class TemporaryDefaults {
    package let name: String
    package let defaults: UserDefaults
    private var removed = false

    package init(_ prefix: String, inMemory: Bool = false) {
        precondition(!prefix.contains("/"))
        name = prefix + UUID().uuidString
        #if canImport(Darwin)
        if inMemory {
            defaults = MemoryDefaults(domain: name)
            removed = true
            return
        }
        #endif
        defaults = UserDefaults(suiteName: name)!
    }

    /// Another client of the domain, as another launch would open it.
    package func reopen() -> UserDefaults? {
        #if canImport(Darwin)
        if defaults is MemoryDefaults { return defaults }
        #endif
        return UserDefaults(suiteName: name)
    }

    package func remove() {
        guard !removed else { return }
        removed = true
        defaults.removePersistentDomain(forName: name)
        defaults.synchronize()
        #if os(macOS)
        let plist = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(name).plist")
        guard FileManager.default.fileExists(atPath: plist.path) else { return }

        // cfprefsd can rewrite the empty plist seconds after synchronize().
        // Have a second client read the cleared domain before unlinking it.
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        reader.arguments = ["read", name]
        reader.standardOutput = FileHandle.nullDevice
        reader.standardError = FileHandle.nullDevice
        // waitUntilExit pumps the run loop and can reenter main-actor tests during cleanup.
        let exited = DispatchSemaphore(value: 0)
        reader.terminationHandler = { _ in exited.signal() }
        if (try? reader.run()) != nil { exited.wait() }
        _ = unlink(plist.path)
        #endif
    }

    deinit { remove() }
}

#if canImport(Darwin)
/// One domain, held in memory and never saved. Values go through a property
/// list and back, as saved ones do, so one that can't be saved is still
/// caught. Nothing registered or global shows through.
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private let domain: String
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    init(domain: String) {
        self.domain = domain
        super.init(suiteName: domain)!
    }

    override func object(forKey key: String) -> Any? { lock.withLock { values[key] } }

    override func set(_ value: Any?, forKey key: String) {
        guard let value else { return removeObject(forKey: key) }
        let saved = try! PropertyListSerialization.data(fromPropertyList: [key: value], format: .binary, options: 0)
        let read = try! PropertyListSerialization.propertyList(from: saved, format: nil) as! [String: Any]
        lock.withLock { values[key] = read[key] }
    }

    override func removeObject(forKey key: String) { lock.withLock { values[key] = nil } }

    override func set(_ value: Int, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ value: Float, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ value: Double, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ value: Bool, forKey key: String) { set(value as Any?, forKey: key) }
    override func set(_ url: URL?, forKey key: String) { fatalError("URLs aren't kept in memory") }

    override func string(forKey key: String) -> String? {
        object(forKey: key) as? String ?? (object(forKey: key) as? NSNumber)?.stringValue
    }
    override func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    override func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    override func integer(forKey key: String) -> Int { number(key)?.intValue ?? text(key).flatMap { Int($0) } ?? 0 }
    override func float(forKey key: String) -> Float { number(key)?.floatValue ?? text(key).flatMap { Float($0) } ?? 0 }
    override func double(forKey key: String) -> Double { number(key)?.doubleValue ?? text(key).flatMap { Double($0) } ?? 0 }
    override func bool(forKey key: String) -> Bool {
        number(key)?.boolValue ?? text(key).map { ["yes", "true", "1"].contains($0.lowercased()) } ?? false
    }
    override func url(forKey key: String) -> URL? { fatalError("URLs aren't kept in memory") }

    private func number(_ key: String) -> NSNumber? { object(forKey: key) as? NSNumber }
    private func text(_ key: String) -> String? { object(forKey: key) as? String }

    override func dictionaryRepresentation() -> [String: Any] { lock.withLock { values } }

    override func persistentDomain(forName name: String) -> [String: Any]? {
        name == domain ? lock.withLock { values.isEmpty ? nil : values } : nil
    }
    override func setPersistentDomain(_ values: [String: Any], forName name: String) {
        precondition(name == domain)
        lock.withLock { self.values = [:] }
        for (key, value) in values { set(value, forKey: key) }
    }
    override func removePersistentDomain(forName name: String) {
        precondition(name == domain)
        lock.withLock { values = [:] }
    }
    override func synchronize() -> Bool { true }
}
#endif
