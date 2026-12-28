import Foundation
import LampTestSupport
import Testing

/// Settings a test keeps in memory answer as saved ones do.
struct TemporaryDefaultsTests {
    @Test func inMemoryAnswersAsSavedOnesDo() {
        let saved = TemporaryDefaults("TemporaryDefaultsTests."), memory = TemporaryDefaults("TemporaryDefaultsTests.", inMemory: true)
        let values: [(String, Any)] = [
            ("text", "caf\u{E9}"), ("number text", "2.5"), ("yes text", "YES"), ("no text", "no"), ("one text", "1"), ("whole", 7), ("part", 1.5), ("yes", true),
            ("list", ["a", "b"]), ("mixed", ["a", 1] as [Any]), ("map", ["a": 1]), ("data", Data([1, 2])),
            ("date", Date(timeIntervalSinceReferenceDate: 5)),
        ]
        for owner in [saved, memory] {
            // Nil on Apple's systems, and empty on Linux.
            #expect(owner.defaults.persistentDomain(forName: owner.name)?.isEmpty ?? true)
            for (key, value) in values { owner.defaults.set(value, forKey: key) }
            owner.defaults.set("gone", forKey: "gone")
            owner.defaults.removeObject(forKey: "gone")
            owner.defaults.set(nil as Any?, forKey: "whole gone")
            #expect(owner.defaults.synchronize())
        }
        func said(_ owner: TemporaryDefaults, _ key: String) -> [String] {
            let it = owner.defaults
            return [
                "\(String(describing: it.string(forKey: key)))",
                "\(String(describing: it.stringArray(forKey: key)))", "\(it.array(forKey: key)?.count ?? -1)",
                "\(it.dictionary(forKey: key)?.count ?? -1)", "\(String(describing: it.data(forKey: key)))",
                "\(it.integer(forKey: key))", "\(it.double(forKey: key))", "\(it.float(forKey: key))", "\(it.bool(forKey: key))",
            ]
        }
        for key in values.map(\.0) + ["gone", "never"] {
            #expect(said(memory, key) == said(saved, key), "\(key)")
            #expect(memory.defaults.object(forKey: key) as? NSObject == saved.defaults.object(forKey: key) as? NSObject, "\(key)")
        }
        let kept = memory.defaults.persistentDomain(forName: memory.name)
        #expect(kept.map { NSDictionary(dictionary: $0) } == saved.defaults.persistentDomain(forName: saved.name).map { NSDictionary(dictionary: $0) })
        #expect(memory.reopen()?.string(forKey: "text") == "caf\u{E9}")
        memory.defaults.removePersistentDomain(forName: memory.name)
        #expect(memory.defaults.object(forKey: "text") == nil)
    }
}
