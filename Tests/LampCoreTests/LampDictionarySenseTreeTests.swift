import Foundation
import LampCore
import LampModuleKit
import Testing

/// A lexicon's senses as its source prints them, an outline: each sense with
/// its mark and the senses under it, each holding only its own level's text
/// and links (record 0144).
struct LampDictionarySenseTreeTests {
    private func install(entry: String) async throws -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-sense-tree-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let archiveURL = root.appendingPathComponent("TREE.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data("""
            {"meta": {"schemaVersion": "2.1", "id": "TREE", "type": "dictionary", "name": "Tree", "keyType": "bdb"},
             "entries": [\(entry)]}
            """.utf8),
            sourceFilename: "TREE.json",
            destinationURL: archiveURL
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archiveURL)
        return (library, root)
    }

    @Test func aSenseHoldsItsChildrenAndOnlyItsOwnLevelsLinks() async throws {
        let (library, root) = try await install(entry: """
        {"key": "BDB1", "lemma": "thief", "senses": [
          {"id": "0", "gloss": "thief", "definition": "one who steals"},
          {"id": 1, "label": "1.", "definition": {"text": "See Gen 1:1.", "annotations": [
            {"type": "scripture", "start": 4, "end": 11, "text": "Gen 1:1", "data": {"sv": 1001001}}]},
           "senses": [
             {"id": "1.a", "label": "a.", "definition": {"text": "cf. Exod 2:3", "annotations": [
               {"type": "scripture", "start": 4, "end": 12, "text": "Exod 2:3", "data": {"sv": 2002003}}]}}]}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try #require(try await library.dictionaryEntries(keys: ["BDB1"]).first)
        #expect(entry.senses.count == 2)
        let point = entry.senses[1]
        #expect(point.id == "1")
        #expect(point.label == "1.")
        #expect(point.scriptureLinks.map(\.text) == ["Gen 1:1"])
        let lettered = try #require(point.children.first)
        #expect(lettered.id == "1.a")
        #expect(lettered.label == "a.")
        #expect(lettered.definition == "cf. Exod 2:3")
        #expect(lettered.scriptureLinks.map(\.text) == ["Exod 2:3"])

        #expect(entry.outline.map(\.depth) == [0, 0, 1])
        #expect(entry.everySense.map(\.label) == [nil, "1.", "a."])
        // A popover reads top-level senses alone.
        #expect(entry.summary == "thief")
    }

    @Test func anOutlineIsReadNoDeeperThanEightLevels() async throws {
        var sense = #"{"id": "x9", "definition": "deepest"}"#
        for level in (0..<9).reversed() {
            sense = #"{"id": "x\#(level)", "definition": "level \#(level)", "senses": [\#(sense)]}"#
        }
        let (library, root) = try await install(entry: #"{"key": "BDB2", "lemma": "deep", "senses": [\#(sense)]}"#)
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try #require(try await library.dictionaryEntries(keys: ["BDB2"]).first)
        #expect(entry.outline.map(\.depth) == Array(0..<8))
    }

    /// A child's styles are read now, and a style whose offsets lie past its
    /// text did arithmetic that overflowed and trapped the lookup. Found by
    /// Codex.
    @Test func aStyleWithOffsetsPastItsTextIsDroppedAndTheEntryOpens() async throws {
        let (library, root) = try await install(entry: """
        {"key": "BDB3", "lemma": "far", "senses": [
          {"id": "1", "definition": "head", "senses": [
            {"id": "1.a", "definition": {"text": "abc", "annotations": [
              {"type": "hebrew", "start": 9223372036854775806, "end": 9223372036854775807, "text": "bc"},
              {"type": "hebrew", "start": 1, "end": 2, "text": "b"}]}}]}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try #require(try await library.dictionaryEntries(keys: ["BDB3"]).first)
        let child = try #require(entry.senses.first?.children.first)
        #expect(child.styles == [LampDictionaryStyle(field: .definition, kind: .hebrew, start: 1, end: 2)])
    }

    /// A field written null gives way to its other spelling at every depth,
    /// as the compiler makes it at the top. Found by Codex.
    @Test func aChildsNullFieldGivesWayToItsOtherSpelling() async throws {
        let (library, root) = try await install(entry: """
        {"key": "BDB4", "lemma": "spelt", "senses": [
          {"id": "1", "definition": "head", "senses": [
            {"id": "1.a", "definition": null, "def": "kept", "shortDefinition": null, "short_definition": "short",
             "partOfSpeech": null, "part_of_speech": "verb"}]}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try #require(try await library.dictionaryEntries(keys: ["BDB4"]).first)
        let child = try #require(entry.senses.first?.children.first)
        #expect(child.definition == "kept")
        #expect(child.shortDefinition == "short")
        #expect(child.partOfSpeech == "verb")
    }

    /// The agent reads the outline too: a link printed under a sense was the
    /// parent's before, and is the child's now. Found by Codex.
    @Test func theAgentReadsEachSensesLabelAndTheSensesUnderIt() async throws {
        let (library, root) = try await install(entry: """
        {"key": "BDB5", "lemma": "linked", "senses": [
          {"id": "1", "label": "1.", "definition": "head", "senses": [
            {"id": "1.a", "label": "a.", "definition": {"text": "see BDB1", "annotations": [
              {"type": "entry", "start": 4, "end": 8, "text": "BDB1", "data": {"key": "BDB1"}}]}}]}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try #require(try await library.dictionaryEntries(keys: ["BDB5"]).first)
        let sense = try #require(LampAgentDictionaryEntry(entry).senses.first)
        #expect(sense.label == "1.")
        #expect(sense.relatedEntries.isEmpty)
        let child = try #require(sense.senses?.first)
        #expect(child.label == "a.")
        #expect(child.relatedEntries == ["BDB1"])
        #expect(child.senses == nil)
    }
}
