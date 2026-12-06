import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// A word's lettered number (`subKey`) says where to open what its plain
/// number found: a sense that names it, else the entry a lettered mapping row
/// names, else nowhere in particular.
struct LampSubMeaningTests {
    private func install(_ lexicon: String, id: String) async throws -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-sub-meaning-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let archiveURL = root.appendingPathComponent("\(id).lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(lexicon.utf8), sourceFilename: "\(id).json", destinationURL: archiveURL
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archiveURL)
        return (library, root)
    }

    /// TBESG gives Jesus and Joshua son of Nun one definition and the Joshua
    /// of Luke 3:29 another; each sense lists the lettered numbers it is.
    /// Written as 3.0, whose senses are closed, so the schema must allow it.
    @Test func aSenseNamingTheLetteredNumberIsPickedByItsOutlineRow() async throws {
        let (library, root) = try await install("""
        {"meta": {"schemaVersion": "3.0", "id": "SUBS", "type": "dictionary", "name": "Subs", "keyType": "strongs-greek", "language": "greek"},
         "entries": [{"key": "G2424", "lemma": "Ἰησοῦς", "senses": [
           {"id": "1", "label": "1.", "gloss": "Jesus; Joshua", "subMeanings": ["G2424G", "G2424I"], "senses": [
             {"id": "1.a", "label": "a.", "gloss": "Jesus Justus", "subMeanings": ["G2424J"]}]},
           {"id": "2", "label": "2.", "gloss": "Joshua", "subMeanings": ["G2424K"]}]},
          {"key": "G25", "lemma": "ἀγαπάω", "senses": [{"id": "1", "gloss": "to love"}]}]}
        """, id: "SUBS")
        defer { try? FileManager.default.removeItem(at: root) }

        let entries = try await library.dictionaryEntries(keys: ["G2424"])
        let jesus = try #require(entries.first)
        #expect(jesus.senses.map(\.subMeanings) == [["G2424G", "G2424I"], ["G2424K"]])
        #expect(jesus.senses[0].children.first?.subMeanings == ["G2424J"])
        let love = try #require(try await library.dictionaryEntries(keys: ["G25"]).first)
        #expect(love.senses.first?.subMeanings == [])

        // Rows of the outline: 1., its a., then 2.
        #expect(LampSubMeaning.pick(subKey: "G2424K", entries: entries)?.outlineRow == 2)
        #expect(LampSubMeaning.pick(subKey: "G2424J", entries: entries)?.outlineRow == 1)
        #expect(LampSubMeaning.pick(subKey: "G2424I", entries: entries)
            == LampSubMeaning.Pick(moduleID: "SUBS", entryID: jesus.entryID, outlineRow: 0))
        // The letter's case is the number's own: g2424k names no sense.
        #expect(LampSubMeaning.pick(subKey: "G2424k", entries: entries) == nil)
    }

    /// BDB lists ברא's "create" and "be fat" as two entries the plain number
    /// opens; the lettered mapping row names the one meant.
    @Test func anEntryTheLetteredMappingNamesIsPickedWhenNoSenseNamesTheNumber() {
        let create = LampDictionaryResult(entryID: "1", moduleID: "bdb", moduleName: "BDB", key: "BDB-1431",
                                          lemma: "בָּרָא", senses: [LampDictionarySense(gloss: "create")])
        let fat = LampDictionaryResult(entryID: "2", moduleID: "bdb", moduleName: "BDB", key: "BDB-1434",
                                       lemma: "בָּרָא", senses: [LampDictionarySense(gloss: "be fat")])
        #expect(LampSubMeaning.pick(subKey: "H1254B", entries: [create, fat], letteredTargets: ["bdb-1434"])
            == LampSubMeaning.Pick(moduleID: "bdb", entryID: "2"))
        // No row, or a row naming none of what was found: nothing picked.
        #expect(LampSubMeaning.pick(subKey: "H1254A", entries: [create, fat]) == nil)
        #expect(LampSubMeaning.pick(subKey: "H1254A", entries: [create, fat], letteredTargets: ["BDB-9"]) == nil)
    }

    /// A sense that names the number wins over an earlier entry a mapping row
    /// names; and a 2.0 lexicon, as TBESG is written, carries `subMeanings` too.
    @Test func aSenseMatchBeatsAnEarlierMappedEntryInA2Lexicon() async throws {
        let (library, root) = try await install("""
        {"meta": {"schemaVersion": "2.0", "id": "TWO", "type": "dictionary", "name": "Two", "keyType": "strongs-greek"},
         "entries": [{"key": "G1", "lemma": "α", "senses": [{"id": 1, "gloss": "Alpha", "subMeanings": ["G1G"]},
                                                            {"id": 2, "gloss": "ah!", "subMeanings": ["G1H"]}]}]}
        """, id: "TWO")
        defer { try? FileManager.default.removeItem(at: root) }
        let alpha = try #require(try await library.dictionaryEntries(keys: ["G1"]).first)
        #expect(alpha.senses.map(\.subMeanings) == [["G1G"], ["G1H"]])
        let mapped = LampDictionaryResult(entryID: "9", moduleID: "other", moduleName: "Other", key: "X9",
                                          lemma: "α", senses: [LampDictionarySense(gloss: "elsewhere")])
        #expect(LampSubMeaning.pick(subKey: "G1H", entries: [mapped, alpha], letteredTargets: ["X9"])
            == LampSubMeaning.Pick(moduleID: "TWO", entryID: alpha.entryID, outlineRow: 1))
    }

    @Test func eachPlainKeyOfAWordHasItsOwnLetteredNumber() {
        #expect(LampSubMeaning.key(for: "H559", strongs: "H559,H413", subKey: "H559A,H413") == "H559A")
        #expect(LampSubMeaning.key(for: "H0559", strongs: "H559,H413", subKey: "H559A,H413") == "H559A")
        #expect(LampSubMeaning.key(for: "H413", strongs: "H559,H413", subKey: "H559A,H413") == nil)
        #expect(LampSubMeaning.key(for: "H2148", strongs: "H2148", subKey: "H2148z") == "H2148z")
        // Lists that don't line up, or a lettered number of another key, say nothing.
        #expect(LampSubMeaning.key(for: "H559", strongs: "H559,H413", subKey: "H559A") == nil)
        #expect(LampSubMeaning.key(for: "H559", strongs: "H559", subKey: "H560A") == nil)
        // Another number that starts with this one's digits is not this one's.
        #expect(LampSubMeaning.key(for: "H12", strongs: "H12,H123", subKey: "H123A,H12B") == nil)
        #expect(LampSubMeaning.key(for: "H12", strongs: "H12", subKey: "H12AB") == nil)
        // An empty field keeps its place: H413 has none, H559 is second.
        #expect(LampSubMeaning.key(for: "H559", strongs: "H413,H559", subKey: ",H559A") == "H559A")
        #expect(LampSubMeaning.key(for: "H559", strongs: "H559", subKey: nil) == nil)
    }
}
