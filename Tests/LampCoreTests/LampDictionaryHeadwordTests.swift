import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

/// A dictionary keyed by headword (a Bible dictionary's articles) is never
/// opened by a Strong's key, wherever its key type is kept, and is opened by
/// its own words: how a search hit, an entry link or the agent opens it.
struct LampDictionaryHeadwordTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-headword-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    private func install(
        _ id: String, keyType: String?, keys: [String], root: URL, into library: LampLibrary
    ) async throws {
        let keyTypeField = keyType.map { #", "keyType": "\#($0)""# } ?? ""
        let entries = keys.map { key in
            #"{"key": "\#(key)", "lemma": "\#(key) in \#(id)", "senses": [{"definition": "\#(id)'s \#(key)"}]}"#
        }.joined(separator: ", ")
        let archiveURL = root.appendingPathComponent("\(id).lamp")
        _ = try LampModuleCompiler().compile(
            data: Data("""
            {
              "meta": {"schemaVersion": "2.1", "id": "\(id)", "type": "dictionary", "name": "\(id)"\(keyTypeField)},
              "entries": [\(entries)]
            }
            """.utf8),
            sourceFilename: "\(id).json",
            destinationURL: archiveURL
        )
        _ = try await library.install(from: archiveURL)
    }

    @Test func aStrongsKeyOpensNoInstalledHeadwordEntryAndItsWordsDo() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try await install("STR", keyType: "strongs", keys: ["G26"], root: root, into: library)
        // A 2.x file may still hold a key shaped like a Strong's number.
        try await install("ART", keyType: " Headword ", keys: ["G26", "agape"], root: root, into: library)
        try await install("OLD", keyType: nil, keys: ["G26"], root: root, into: library)

        let padded = try await library.dictionaryEntries(keys: ["G0026"])
        #expect(padded.map(\.moduleID).sorted() == ["OLD", "STR"])
        #expect(try await library.dictionaryEntries(keys: ["g26"], moduleIDs: ["ART"]).isEmpty)

        let word = try await library.dictionaryEntries(keys: ["agape"], moduleIDs: ["ART"])
        #expect(word.map(\.key) == ["agape"])
        let anyCase = try await library.dictionaryEntries(keys: ["AGAPE"])
        #expect(anyCase.map(\.moduleID) == ["ART"])
    }

    /// An installed file is read by its own metadata, whatever else it holds:
    /// one carrying an empty `lexicons` too was read from that, found no row,
    /// and answered a Strong's key. Found by Codex.
    @Test func anInstalledFileIsReadByItsOwnMetadataThoughItHoldsALexiconsTable() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        try await install("ART", keyType: "headword", keys: ["G26"], root: root, into: library)
        #expect(try await library.dictionaryEntries(keys: ["G26"]).isEmpty)

        let database = try #require(FileManager.default.contentsOfDirectory(
            at: library.rootURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
        ).first { $0.pathExtension == "sqlite" })
        let writer = try DatabaseQueue(path: database.path)
        try await writer.write { db in
            try db.execute(sql: "CREATE TABLE lexicons (id TEXT PRIMARY KEY, name TEXT, language TEXT, key_type TEXT)")
        }
        try writer.close()
        #expect(try await library.dictionaryEntries(keys: ["G26"]).isEmpty)
    }

    @Test func aBundledHeadwordLexiconIsReadByItsRowAndABundleWithoutKeyTypesAsBefore() async throws {
        func bundle(keyTypes: Bool, in root: URL) async throws -> URL {
            let databaseURL = root.appendingPathComponent("bundled-\(keyTypes).sqlite")
            try await DatabaseQueue(path: databaseURL.path).write { db in
                try db.execute(sql: keyTypes
                    ? "CREATE TABLE lexicons (id TEXT PRIMARY KEY, name TEXT, language TEXT, key_type TEXT)"
                    : "CREATE TABLE lexicons (id TEXT PRIMARY KEY, name TEXT, language TEXT)")
                try db.execute(sql: keyTypes
                    ? "INSERT INTO lexicons VALUES ('art', 'Articles', 'en', 'headword'), ('str', 'Strong', 'el', 'strongs')"
                    : "INSERT INTO lexicons VALUES ('art', 'Articles', 'en'), ('str', 'Strong', 'el')")
                try db.execute(sql: """
                    CREATE TABLE dictionary_entries (
                        id INTEGER PRIMARY KEY, module_id TEXT, key TEXT, lemma TEXT,
                        transliteration TEXT, pronunciation TEXT, senses_json TEXT NOT NULL
                    );
                    INSERT INTO dictionary_entries (module_id, key, lemma, senses_json) VALUES
                        ('art', 'G26', 'an article keyed so', '[]'),
                        ('art', 'agape', 'agape', '[]'),
                        ('str', 'G26', 'agapē', '[]');
                    """)
            }
            let archiveURL = root.appendingPathComponent("bundled-\(keyTypes).db.zlib")
            try ((Data(contentsOf: databaseURL) as NSData).compressed(using: .zlib) as Data).write(to: archiveURL)
            return archiveURL
        }
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }

        let typed = LampLibrary(
            rootURL: root.appendingPathComponent("Typed"), bundledModulesArchiveURL: try await bundle(keyTypes: true, in: root)
        )
        #expect(try await typed.dictionaryEntries(keys: ["G26"]).map(\.moduleID) == ["str"])
        #expect(try await typed.dictionaryEntries(keys: ["agape"]).map(\.moduleID) == ["art"])

        // No key types kept: every lexicon answers, as before.
        let untyped = LampLibrary(
            rootURL: root.appendingPathComponent("Untyped"), bundledModulesArchiveURL: try await bundle(keyTypes: false, in: root)
        )
        #expect(try await untyped.dictionaryEntries(keys: ["G26"]).map(\.moduleID).sorted() == ["art", "str"])
    }
}
