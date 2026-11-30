import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// A translation with poetry lines, as a phone from before them reads it: a
/// model of its decoding, after iOS `ModuleModels.swift` (`VersePoetry`,
/// which `TranslationVerse.poetry` decodes from `poetry_json` with a
/// `JSONDecoder`), held to every verse row the import's sources compile to.
/// It decodes `indent` and `stanzaBreak` by name and passes over `lines`,
/// so it reads every verse as it read it before lines, except a verse whose
/// only poetry starts inside it, which now has a poetry object (0090).
struct TranslationOlderReaderTests {
    /// The phone's `VersePoetry`, field for field.
    private struct PhoneVersePoetry: Codable, Equatable {
        var indent: Int?
        var stanzaBreak: Bool?
    }

    /// Lines of every kind, in one source: inside a verse, above 0 with
    /// prose before, flush after poetry, and with a stanza inside a verse.
    private static let lined = TranslationShapeFixtures.usfm("lines-of-every-kind", #"""
        \id PSA
        \c 2
        \q1
        \v 1 Why do the nations rage
        \q2 and the peoples plot in vain?
        \p
        \v 2 The kings of the earth set themselves, saying,
        \q1 Let us burst their bonds apart.
        \b
        \q1 He who sits in the heavens laughs.
        \m So it was said.
        """#)

    @Test(arguments: (TranslationShapeFixtures.all + [lined]).map(\.name))
    func aphoneFromBeforeLinesReadsEveryVersesPoetryAsItDid(_ name: String) throws {
        let fixture = try #require((TranslationShapeFixtures.all + [Self.lined]).first { $0.name == name })
        let rows = try Self.poetryRows(of: fixture.read())
        var lined = 0
        for (reference, json) in rows {
            guard let json else { continue }
            let decoded = try JSONDecoder().decode(PhoneVersePoetry.self, from: Data(json.utf8))
            let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            guard object["lines"] != nil else { continue }
            lined += 1
            var without = object
            without["lines"] = nil
            let before = try JSONDecoder().decode(
                PhoneVersePoetry.self, from: JSONSerialization.data(withJSONObject: without)
            )
            #expect(decoded == before, "\(reference): \(json)")
            #expect(decoded.indent == object["indent"] as? Int, "\(reference)")
        }
        if name == Self.lined.name {
            // Both verses: the second's poetry starts inside it, and the
            // phone reads it as a verse of poetry with no indent of its own.
            #expect(lined == 2)
            let second = try #require(rows.first { $0.reference == 19_002_002 }?.json)
            #expect(try JSONDecoder().decode(PhoneVersePoetry.self, from: Data(second.utf8)) == PhoneVersePoetry())
        }
    }

    /// Each verse row's `poetry_json`, as the compiler stores it.
    private static func poetryRows(of imported: LampImportedTranslation) throws -> [(reference: Int, json: String?)] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-older-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try imported.compile(into: directory, id: "TST", name: "Test", abbreviation: "TST")
        let database = directory.appendingPathComponent("translation.sqlite")
        try ((Data(contentsOf: result.outputURL) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        return try DatabaseQueue(path: database.path).read { db in
            try Row.fetchAll(db, sql: "SELECT ref, poetry_json FROM verses ORDER BY id").map { ($0["ref"], $0["poetry_json"]) }
        }
    }
}
