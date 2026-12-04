import Foundation
@testable import LampCore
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

    /// Search finds an entry by words printed at any level of its outline:
    /// the entry's search text, unified search's snippet and its Strong's
    /// filter. A child's other spelling is made one, as a top-level sense's
    /// is, so the words it holds are found.
    @Test func searchFindsAnEntryByWordsUnderASense() async throws {
        let (library, root) = try await install(entry: """
        {"key": "G25", "lemma": "deep", "senses": [
          {"id": "1", "gloss": "head", "definition": "top", "senses": [
            {"id": "1.a", "definition": null, "def": "burrowing", "senses": [
              {"id": "1.a.i", "gloss": "mole"}]}]}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(try await library.searchDictionaries(query: "burrowing").map(\.key) == ["G25"])
        #expect(try await library.searchDictionaries(query: "mole").map(\.key) == ["G25"])

        let found = try #require(try await library.searchModules(query: "burrowing", kinds: [.dictionary]).first)
        #expect(found.snippet.contains("burrowing"))
        #expect(found.glosses.contains("mole"))
        let filtered = try await library.searchModules(query: "mole", kinds: [.dictionary], strongsKey: "G25")
        #expect(filtered.map(\.entryKey) == ["G25"])
    }

    /// A quoted phrase is found within one sense's text, not across two:
    /// "scarlet" ending one sense and "thread" starting the next are not the
    /// phrase, though both words still find the entry. Found by Codex, as is
    /// a sense whose only text is its short definition.
    @Test func aPhraseIsFoundWithinASenseAndAShortDefinitionIsRead() async throws {
        let (library, root) = try await install(entry: """
        {"key": "G26", "lemma": "cord", "senses": [
          {"id": "1", "definition": "dyed scarlet", "senses": [
            {"id": "1.a", "definition": "thread of flax"},
            {"id": "1.b", "shortDefinition": "twine"}]}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(try await library.searchDictionaries(query: "\"scarlet thread\"").isEmpty)
        #expect(try await library.searchDictionaries(query: "scarlet thread").map(\.key) == ["G26"])
        #expect(try await library.searchModules(query: "\"scarlet thread\"", kinds: [.dictionary], strongsKey: "G26").isEmpty)
        #expect(try await library.searchModules(query: "\"thread of\"", kinds: [.dictionary], strongsKey: "G26").map(\.entryKey) == ["G26"])

        let twine = try await library.searchModules(query: "twine", kinds: [.dictionary], strongsKey: "G26")
        #expect(twine.map(\.entryKey) == ["G26"])
        #expect(twine.first?.snippet.contains("twine") == true)
    }

    @Test func theSeptuagintsHebrewIsReadUnderASenseToo() {
        let child = LampDictionarySense(septuagintHebrew: [LampSeptuagintHebrew(text: "רנן", strongs: "H7442")])
        let senses = [
            LampDictionarySense(septuagintHebrew: [LampSeptuagintHebrew(text: "שׂמח")]),
            LampDictionarySense(children: [child, child]),
        ]
        #expect(LampSeptuagintSection.words(in: senses).map(\.text) == ["שׂמח", "רנן"])
    }

    /// The published 3.0 example, read as an app reads it: its outline, and
    /// the entry its lettered point names by `lexiconId`, which no link
    /// opened. Found by Codex.
    @Test func thePublishedExampleReadsWithItsLinks() async throws {
        let schemas = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-sense-example-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = root.appendingPathComponent("lexicon_example.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(contentsOf: schemas.appendingPathComponent("lexicon_example.json")),
            sourceFilename: "lexicon_example.json",
            destinationURL: archiveURL
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archiveURL)

        let entry = try #require(try await library.dictionaryEntries(keys: ["EX1"]).first)
        #expect(entry.outline.map(\.sense.label) == [nil, "1.", "a.", "b.", "i.", "2."])
        #expect(entry.outline.map(\.depth) == [0, 0, 1, 1, 2, 0])
        let lettered = entry.senses[1].children[0]
        #expect(lettered.dictionaryLinks.map(\.key) == ["EX2"])
        #expect(lettered.dictionaryLinks.map(\.text) == ["EX2"])
        #expect(lettered.styles.map(\.kind) == [.hebrew])
        #expect(entry.senses[0].scriptureLinks.map(\.startReference) == [1001003])
    }

    /// An annotation's other key opens before its `lexiconId`, which is read
    /// last; and a list of passages in `data.refs` opens each. Found by
    /// Codex.
    @Test func lexiconIdIsReadLastAndAListOfPassagesIsRead() async throws {
        let (library, root) = try await install(entry: """
        {"key": "BDB6", "lemma": "listed", "senses": [
          {"id": "1", "definition": {"text": "see G26 and K1; 7:21, 28", "annotations": [
            {"type": "strongs", "start": 4, "end": 7, "text": "G26", "strongs": "G26", "data": {"lexiconId": "BDB9"}},
            {"type": "lexicon-ref", "start": 12, "end": 14, "text": "K1", "key": "K1", "data": {"lexiconId": ""}},
            {"type": "lexicon-ref", "start": 4, "end": 7, "text": "G26", "data": {"strongs": " ", "lexiconId": "BDB7"}},
            {"type": "scripture", "start": 16, "end": 24, "text": "7:21, 28", "data": {"refs": [
              {"sv": 1007021}, {"sv": 1007028}, {"sv": 1007021}]}}]}}
        ]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let sense = try #require(try await library.dictionaryEntries(keys: ["BDB6"]).first?.senses.first)
        // A blank key gives way to the next one given. Found by Codex.
        #expect(sense.dictionaryLinks.map(\.key) == ["G26", "K1", "BDB7"])
        #expect(sense.scriptureLinks.map(\.startReference) == [1007021, 1007028])
        #expect(sense.scriptureLinks.map(\.text) == ["7:21, 28", "7:21, 28"])
    }

    /// Each passage says which annotation gave it, so a reader places each
    /// annotation once: two lists printing the same words, two citations
    /// written alike, and one citation printed twice. Asked for by the Mac,
    /// whose guess from the label's commas got the second case wrong.
    @Test func eachLinkSaysWhichAnnotationGaveIt() async throws {
        let text = "Dn 7:21, 28; Mt 7:21, 28; 7,21; 7,21; Gn 1:1, Gn 1:1"
        let (library, root) = try await install(entry: """
        {"key": "BDB8", "lemma": "cited", "senses": [{"id": "1", "definition": {"text": "\(text)", "annotations": [
          {"type": "scripture", "start": 3, "end": 11, "text": "7:21, 28", "data": {"refs": [{"sv": 27007021}, {"sv": 27007028}]}},
          {"type": "scripture", "start": 16, "end": 24, "text": "7:21, 28", "data": {"refs": [{"sv": 40007021}, {"sv": 40007028}]}},
          {"type": "scripture", "start": 26, "end": 30, "text": "7,21", "data": {"sv": 27007021}},
          {"type": "scripture", "start": 32, "end": 36, "text": "7,21", "data": {"sv": 40007021}},
          {"type": "scripture", "start": 38, "end": 44, "text": "Gn 1:1", "data": {"sv": 1001001}},
          {"type": "scripture", "start": 46, "end": 52, "text": "Gn 1:1", "data": {"sv": 1001001}}]},
          "derivation": {"text": "cf. Ps 1:1", "annotations": [
            {"type": "scripture", "start": 4, "end": 10, "text": "Ps 1:1", "data": {"sv": 19001001}}]},
          "references": [{"sv": 19023001}]}]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let sense = try #require(try await library.dictionaryEntries(keys: ["BDB8"]).first?.senses.first)
        // Fields in key order, `definition` before `derivation`, whatever
        // order a dictionary keeps them in.
        #expect(sense.scriptureLinks.map(\.annotation) == [0, 0, 1, 1, 2, 3, 4, 5, 6, nil])
        #expect(sense.scriptureLinks.map(\.startReference) == [
            27007021, 27007028, 40007021, 40007028, 27007021, 40007021, 1001001, 1001001, 19001001, 19023001,
        ])
        // One citation printed twice is two links, told apart by their ids.
        #expect(Set(sense.scriptureLinks.map(\.id)).count == sense.scriptureLinks.count)
        // The same numbers at every reading.
        let again = try #require(try await library.dictionaryEntries(keys: ["BDB8"]).first?.senses.first)
        #expect(again.scriptureLinks == sense.scriptureLinks)
    }

    /// Found by Codex on the annotation numbers: each link says the field
    /// its annotation is in, since the same words in two fields can cite two
    /// passages; an explicit reference to a verse an annotation already
    /// cites is not added again however its end is written; an annotated
    /// link's id is never an unannotated one's; and a commentary's links
    /// carry no number, its unit joining several texts' links.
    @Test func eachLinkSaysItsFieldAndAReferenceIsNotACopy() async throws {
        let (library, root) = try await install(entry: """
        {"key": "BDB9", "lemma": "fields", "senses": [{"id": "1",
          "definition": {"text": "cf. 7:21", "annotations": [
            {"type": "scripture", "start": 4, "end": 8, "text": "7:21", "data": {"sv": 27007021}}]},
          "shortDefinition": {"text": "7:21 and 7:21", "annotations": [
            {"type": "scripture", "start": 0, "end": 4, "text": "7:21", "data": {"sv": 27007021}},
            {"type": "scripture", "start": 9, "end": 13, "text": "7:21", "data": {"sv": 40007021}}]},
          "references": [{"sv": 27007021, "ev": 27007021}, {"sv": 1001001}]}]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let links = try #require(try await library.dictionaryEntries(keys: ["BDB9"]).first?.senses.first).scriptureLinks
        // Fields as a sense shows them: short definition before definition.
        #expect(links.map(\.field) == [.shortDefinition, .shortDefinition, .definition, nil])
        #expect(links.map(\.startReference) == [27007021, 40007021, 27007021, 1001001])
        #expect(links.map(\.range) == [0..<4, 9..<13, 4..<8, nil])

        let annotated = LampScriptureLink(text: "Gen 1:1", startReference: 1001001, annotation: 0)
        let written = LampScriptureLink(text: "Gen 1:1#0", startReference: 1001001)
        #expect(annotated.id != written.id)

        let commentary = LampLibrary.annotatedScriptureLinks(fromJSONString: """
        {"text": "Gen 1:1", "annotations": [{"type": "scripture", "start": 0, "end": 7, "text": "Gen 1:1", "data": {"sv": 1001001}}]}
        """)
        #expect(commentary.map(\.annotation) == [nil])
        #expect(commentary.map(\.field) == [nil])
    }

    /// Found by Codex on the second round of the annotation numbers: each
    /// link says where its words are in its field's shown text, so a label
    /// printed three times and linked twice is linked where it is marked;
    /// and a spelling a sense does not show gives no link.
    @Test func eachLinkSaysWhereItIsAndAHiddenSpellingGivesNone() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1",
          "definition": {"text": "  7:21; 7:21; 7:21", "annotations": [
            {"type": "scripture", "start": 2, "end": 6, "text": "7:21", "data": {"sv": 27007021}},
            {"type": "scripture", "start": 14, "end": 18, "text": "7:21", "data": {"sv": 27007021}}]},
          "def": {"text": "7:21", "annotations": [
            {"type": "scripture", "start": 0, "end": 4, "text": "7:21", "data": {"sv": 40007021}}]},
          "usage": [{"text": "first"}, {"text": "see Gn 1:1", "annotations": [
            {"type": "scripture", "start": 4, "end": 10, "text": "Gn 1:1", "data": {"sv": 1001001}}]}]}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [27007021, 27007021, 1001001])
        // Trimmed as the field is shown; the second annotated text of a list
        // is past the first and its blank line.
        #expect(links.map(\.range) == [0..<4, 12..<16, 11..<17])
        #expect(links.map(\.field) == [.definition, .definition, .usage])
    }

    /// Found by Codex on the third round: a span over space its field trims
    /// is placed by its visible words, not matched with the space at a
    /// later occurrence or at none.
    @Test func aSpanOverTrimmedSpaceIsPlacedByItsVisibleWords() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1",
          "definition": {"text": " 7:21; 7:21 ", "annotations": [
            {"type": "scripture", "start": 0, "end": 5, "text": " 7:21", "data": {"sv": 27007021}},
            {"type": "scripture", "start": 7, "end": 12, "text": "7:21 ", "data": {"sv": 40007021}}]}}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [27007021, 40007021])
        #expect(links.map(\.range) == [0..<4, 6..<10])
    }

    /// Found by Codex on the third round: a list within a field's list is
    /// shown joined as the outer one is, and its links are read and placed.
    @Test func aListWithinAListIsReadAndPlaced() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1",
          "definition": [[{"text": "a"}, {"text": "see Gn 1:1", "annotations": [
            {"type": "scripture", "start": 4, "end": 10, "text": "Gn 1:1", "data": {"sv": 1001001}}]}],
            {"text": "Ex 2:2", "annotations": [
            {"type": "scripture", "start": 0, "end": 6, "text": "Ex 2:2", "data": {"sv": 2002002}}]}]}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [1001001, 2002002])
        // "a", a blank line, "see Gn 1:1", a blank line, "Ex 2:2".
        #expect(links.map(\.range) == [7..<13, 15..<21])
        #expect(links.map(\.field) == [.definition, .definition])
    }

    /// Found by Codex on the third round: annotations written beside a
    /// sense's fields, not in one, are still read, with no field or place.
    @Test func annotationsBesideASensesFieldsAreStillRead() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": "see Gn 1:1", "annotations": [
            {"type": "scripture", "start": 4, "end": 10, "data": {"sv": 1001001}}]}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [1001001])
        #expect(links.map(\.annotation) == [0])
        #expect(links.map(\.field) == [nil])
        #expect(links.map(\.range) == [nil])
    }

    /// Found by Codex on the fourth round: a link whose words are not in
    /// its own paragraph is placed nowhere, not on the same words in the
    /// next one.
    @Test func aLinksWordsAreLookedForOnlyInItsOwnParagraph() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": [{"text": "Gn 1:1 here"}, {"text": "see it", "annotations": [
            {"type": "scripture", "start": 4, "end": 6, "text": "Gn 1:1", "data": {"sv": 1001001}}]}]}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [1001001])
        #expect(links.map(\.range) == [nil])
    }

    /// Found by Codex on the fourth round: a field, or a paragraph of one,
    /// that shows nothing still gives its passages, placed nowhere.
    @Test func aBlankFieldOrParagraphStillGivesItsPassages() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": "words",
          "derivation": {"text": "   ", "annotations": [
            {"type": "scripture", "start": 0, "end": 3, "data": {"sv": 1001001}}]},
          "usage": [{"text": "a"}, {"text": " ", "annotations": [
            {"type": "scripture", "start": 0, "end": 1, "data": {"sv": 2002002}}]}]}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [1001001, 2002002])
        #expect(links.map(\.field) == [.derivation, .usage])
        #expect(links.map(\.range) == [nil, nil])
    }

    /// Found by Codex on the fifth round: offsets written as strings place
    /// a link as they cut its words, and a label of only the space the
    /// field trims places it nowhere.
    @Test func stringOffsetsPlaceALinkAndTrimmedSpacePlacesNone() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": [{"text": "see Gn 1:1", "annotations": [
            {"type": "scripture", "start": "4", "end": "10", "data": {"sv": 1001001}}]},
          {"text": " Gen 2:2", "annotations": [
            {"type": "scripture", "start": 0, "end": 1, "text": " ", "data": {"sv": 2002002}}]}]}]
        """)
        let links = try #require(senses.first).scriptureLinks
        #expect(links.map(\.startReference) == [1001001, 2002002])
        #expect(links.map(\.range) == [4..<10, nil])
    }

    /// Asked for by the Mac: an entry link says its field and where its
    /// words are, as a scripture link does, so the annotated "ek (1537)" is
    /// linked, not an earlier "1537" no annotation names; and two
    /// annotations opening one entry with the same words are two links.
    @Test func anEntryLinkSaysItsFieldAndWhereItIs() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": {"text": "1537 then 15 and ek (1537), ek (1537)", "annotations": [
            {"type": "scripture", "start": 10, "end": 12, "text": "15", "data": {"sv": 43015001}},
            {"type": "lexicon-ref", "start": 17, "end": 26, "text": "ek (1537)", "data": {"strongs": "G1537"}},
            {"type": "lexicon-ref", "start": 28, "end": 37, "text": "ek (1537)", "data": {"strongs": "G1537"}}]},
          "usage": "from G1"}]
        """)
        let sense = try #require(senses.first)
        #expect(sense.dictionaryLinks.map(\.key) == ["G1537", "G1537"])
        #expect(sense.dictionaryLinks.map(\.field) == [.definition, .definition])
        #expect(sense.dictionaryLinks.map(\.range) == [17..<26, 28..<37])
        #expect(sense.scriptureLinks.map(\.range) == [10..<12])
        // The agent is told each entry once. Found by Codex.
        #expect(LampAgentDictionarySense(sense).relatedEntries == ["G1537"])
    }

    /// Found by Codex: a label written to look like another link's place
    /// is still its own link.
    @Test func aLabelCannotPassForAPlacedLinksPlace() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": {"text": "G1 x", "annotations": [
            {"type": "lexicon-ref", "start": 0, "end": 2, "text": "G1", "data": {"strongs": "G1"}}]},
          "annotations": [
            {"type": "lexicon-ref", "text": "G1\\u0000definition:0-2", "data": {"strongs": "G1"}}]}]
        """)
        let links = try #require(senses.first).dictionaryLinks
        #expect(links.count == 2)
        #expect(links.compactMap(\.range) == [0..<2])
        // And told apart by a reader. Found by Codex.
        #expect(Set(links.map(\.id)).count == 2)
    }

    /// Found by Codex on the seventh round: annotations within a legacy
    /// reference are read, as the old walk read them, placed nowhere.
    @Test func annotationsWithinAReferenceAreStillRead() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": "d", "references": [{"sv": 1001001, "note": {"text": "see Ex 2:2 (G2)", "annotations": [
            {"type": "scripture", "start": 4, "end": 10, "data": {"sv": 2002002}},
            {"type": "lexicon-ref", "start": 12, "end": 14, "data": {"strongs": "G2"}}]}}]}]
        """)
        let sense = try #require(senses.first)
        #expect(sense.scriptureLinks.map(\.startReference) == [2002002, 1001001])
        #expect(sense.dictionaryLinks.map(\.key) == ["G2"])
        #expect(sense.dictionaryLinks.map(\.range) == [nil])
    }

    /// Found by Codex on the eighth round: an entry linked with the same
    /// words from two fields, placed in neither, is a link in each.
    @Test func anUnplacedEntryLinkKeepsItsField() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1",
          "definition": {"text": " ", "annotations": [{"type": "lexicon-ref", "text": "G1", "data": {"strongs": "G1"}}]},
          "usage": {"text": " ", "annotations": [{"type": "lexicon-ref", "text": "G1", "data": {"strongs": "G1"}}]}}]
        """)
        let links = try #require(senses.first).dictionaryLinks
        #expect(links.map(\.field) == [.definition, .usage])
        #expect(links.map(\.range) == [nil, nil])
    }

    /// Found by Codex on the tenth round: a label written as a number
    /// places its link as it labels it, not by stale offsets alone.
    @Test func aLabelWrittenAsANumberPlacesItsLink() throws {
        let senses = LampLibrary.dictionarySenses(from: """
        [{"id": "1", "definition": {"text": "word 1537", "annotations": [
            {"type": "lexicon-ref", "start": 0, "end": 4, "text": 1537, "data": {"strongs": "G1537"}}]}}]
        """)
        let links = try #require(senses.first).dictionaryLinks
        #expect(links.map(\.text) == ["1537"])
        #expect(links.map(\.range) == [5..<9])
    }
}
