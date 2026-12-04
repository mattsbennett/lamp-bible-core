import Foundation
import LampCore
import LampModuleKit
import Testing

/// Annotations that carry no text of their own are cut out of the parent text by
/// code point, as every lexicon is written and as core's styles and the phone
/// read them (record 0144). The entries that exercise this hardest are the long ones —
/// a lexicon definition citing scores of references — which is also where the
/// cutting used to walk the whole string once per annotation.
struct LampDictionaryAnnotationOffsetTests {
    private func install(entries: String) async throws -> (LampLibrary, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-annotation-offsets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let archiveURL = root.appendingPathComponent("TEST_OFFSETS.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data("""
            {
              "meta": {
                "schemaVersion": "2.1", "id": "TEST_OFFSETS",
                "type": "dictionary", "name": "Offset Dictionary"
              },
              "entries": \(entries)
            }
            """.utf8),
            sourceFilename: "TEST_OFFSETS.json",
            destinationURL: archiveURL
        )
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        _ = try await library.install(from: archiveURL)
        return (library, root)
    }

    @Test func anAnnotationWithoutTextIsCutFromTheParentByCodePoint() async throws {
        let (library, root) = try await install(entries: """
        [{
          "key": "G1", "lemma": "alpha", "transliteration": "a",
          "senses": [{
            "shortDefinition": "first",
            "definition": [{
              "type": "paragraph",
              "text": "The first letter. See John 1:1 and Mark 2:3.",
              "annotations": [
                {"type": "scripture", "start": 22, "end": 30, "data": {"sv": 43001001}},
                {"type": "scripture", "start": 35, "end": 43, "data": {"sv": 41002003}}
              ]
            }]
          }]
        }]
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let sense = try #require(
            try await library.searchDictionaries(query: "alpha").first?.senses.first
        )
        #expect(sense.scriptureLinks.map(\.text) == ["John 1:1", "Mark 2:3"])
        #expect(sense.scriptureLinks.map(\.startReference) == [43_001_001, 41_002_003])
    }

    /// Offsets count code points, not Characters or bytes. Hebrew carries its
    /// vowels and cantillation as combining marks, so a text with them has far
    /// more scalars than Characters, and counting the wrong unit silently
    /// slices the wrong words out of the definition: it counted Characters,
    /// and a link after a pointed word cut a different one.
    @Test func offsetsCountCodePointsThroughCombiningMarks() async throws {
        // "רֵאשִׁית means head. See Gen 1:1." — the Hebrew word is 5 Characters
        // built from more scalars.
        let text = "רֵאשִׁית means head. See Gen 1:1."
        let hebrew = "רֵאשִׁית"
        let hebrewScalars = hebrew.unicodeScalars.count
        #expect(hebrew.count == 5)
        #expect(hebrewScalars > hebrew.count)
        let start = text.unicodeScalars.distance(
            from: text.unicodeScalars.startIndex, to: text.range(of: "Gen 1:1")!.lowerBound
        )
        let (library, root) = try await install(entries: """
        [{
          "key": "H7225", "lemma": "beginning", "transliteration": "re'shith",
          "senses": [{
            "shortDefinition": "beginning",
            "definition": [{
              "type": "paragraph",
              "text": "\(text)",
              "annotations": [
                {"type": "scripture", "start": \(start), "end": \(start + 7), "data": {"sv": 1001001}},
                {"type": "strongs", "start": 0, "end": \(hebrewScalars), "data": {"strongs": "H7225"}}
              ]
            }]
          }]
        }]
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let sense = try #require(
            try await library.searchDictionaries(query: "beginning").first?.senses.first
        )
        #expect(sense.scriptureLinks.map(\.text) == ["Gen 1:1"])
        #expect(sense.dictionaryLinks == [
            LampDictionaryLink(text: hebrew, key: "H7225", field: .definition, range: 0..<hebrewScalars)
        ])
    }

    @Test func anAnnotationKeepsItsOwnTextAndOutOfRangeOffsetsYieldNone() async throws {
        let (library, root) = try await install(entries: """
        [{
          "key": "G2", "lemma": "beta", "transliteration": "b",
          "senses": [{
            "shortDefinition": "second",
            "definition": [{
              "type": "paragraph",
              "text": "Short.",
              "annotations": [
                {"type": "scripture", "start": 0, "end": 5, "text": "Given", "data": {"sv": 43001001}},
                {"type": "scripture", "start": 3, "end": 900, "data": {"sv": 43001002}},
                {"type": "scripture", "start": 4, "end": 4, "data": {"sv": 43001003}}
              ]
            }]
          }]
        }]
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let sense = try #require(
            try await library.searchDictionaries(query: "beta").first?.senses.first
        )
        #expect(sense.scriptureLinks.map(\.text) == ["Given", nil, nil])
        #expect(sense.scriptureLinks.map(\.startReference) == [43_001_001, 43_001_002, 43_001_003])
    }

    /// The shape that used to cost seconds: one long definition carrying scores
    /// of annotations.
    ///
    /// Hebrew on purpose. `JSONSerialization` hands back lazily bridged
    /// `NSString`s, and for non-ASCII text those stay in foreign UTF-16 storage,
    /// where stepping one character means an Objective-C call and a grapheme
    /// break. Walking the text from its start once per annotation over storage
    /// like that is what made a lexicon search take seconds; an ASCII fixture
    /// runs the same code in a millisecond and proves nothing.
    @Test func manyAnnotationsOnOneLongDefinitionStayCheap() async throws {
        let sentence = "אוֹר light as diffused in nature, the light of day, from רֵאשִׁית onward;"
        let body = Array(repeating: sentence, count: 450).joined(separator: " ")
        let scalars = Array(body.unicodeScalars)
        let annotations = (0..<750).map { index -> String in
            let start = index * 40
            // A distinct reference each, so none of them are folded together.
            return """
            {"type": "scripture", "start": \(start), "end": \(start + 4), "data": {"sv": \(43_001_001 + index)}}
            """
        }.joined(separator: ",")
        let (library, root) = try await install(entries: """
        [{
          "key": "G3", "lemma": "gamma", "transliteration": "g",
          "senses": [{
            "shortDefinition": "third",
            "definition": [{
              "type": "paragraph",
              "text": "\(body)",
              "annotations": [\(annotations)]
            }]
          }]
        }]
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let started = Date()
        let sense = try #require(
            try await library.searchDictionaries(query: "gamma").first?.senses.first
        )
        let elapsed = Date().timeIntervalSince(started)

        // Every cut matches what walking the string by hand would have produced.
        // Compared as a bag rather than in order: the links come back in
        // whatever order the sense's keys were visited in.
        let expected = (0..<750).map {
            String(String.UnicodeScalarView(scalars[($0 * 40)..<($0 * 40 + 4)]))
        }.sorted()
        #expect(sense.scriptureLinks.compactMap(\.text).sorted() == expected)
        // Each placed in the text too, inside the time allowed.
        #expect(sense.scriptureLinks.allSatisfy { $0.range != nil })
        #expect(elapsed < 0.5, "resolving 750 annotations took \(elapsed)s")
    }

    /// Found by Codex on the fifth round: offsets a little off are mended
    /// by looking outward from them, not by reading the whole definition
    /// for each of hundreds of links.
    @Test func manyShiftedAnnotationsOnOneLongDefinitionStayCheap() async throws {
        let sentence = "אוֹר light as diffused in nature, the light of day, from רֵאשִׁית onward;"
        let body = Array(repeating: sentence, count: 450).joined(separator: " ")
        let scalars = Array(body.unicodeScalars)
        let label = { (index: Int) in String(String.UnicodeScalarView(scalars[(index * 40)..<(index * 40 + 4)])) }
        let annotations = (0..<750).map { index -> String in
            let start = index * 40 + 2
            return """
            {"type": "scripture", "start": \(start), "end": \(start + 4), "text": "\(label(index))",
             "data": {"sv": \(43_001_001 + index)}}
            """
        }.joined(separator: ",")
        let (library, root) = try await install(entries: """
        [{
          "key": "G3", "lemma": "gamma", "transliteration": "g",
          "senses": [{"shortDefinition": "third", "definition": [{"text": "\(body)", "annotations": [\(annotations)]}]}]
        }]
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let started = Date()
        let sense = try #require(try await library.searchDictionaries(query: "gamma").first?.senses.first)
        let elapsed = Date().timeIntervalSince(started)

        let placed = sense.scriptureLinks.sorted { $0.startReference < $1.startReference }.map(\.range)
        #expect(placed == (0..<750).map { Optional($0 * 40..<($0 * 40 + 4)) })
        #expect(elapsed < 0.5, "placing 750 shifted annotations took \(elapsed)s")
    }

    /// Found by Codex on the sixth round: a label not in its paragraph is
    /// looked for near its offsets only, not through the whole definition
    /// for each of hundreds of links.
    @Test func manyLabelsNotInTheirDefinitionStayCheap() async throws {
        let sentence = "אוֹר light as diffused in nature, the light of day, from רֵאשִׁית onward;"
        let body = Array(repeating: sentence, count: 450).joined(separator: " ")
        let annotations = (0..<750).map { index -> String in
            """
            {"type": "scripture", "start": \(index * 40), "end": \(index * 40 + 4), "text": "zzzz",
             "data": {"sv": \(43_001_001 + index)}}
            """
        }.joined(separator: ",")
        let (library, root) = try await install(entries: """
        [{
          "key": "G3", "lemma": "gamma", "transliteration": "g",
          "senses": [{"shortDefinition": "third", "definition": [{"text": "\(body)", "annotations": [\(annotations)]}]}]
        }]
        """)
        defer { try? FileManager.default.removeItem(at: root) }

        let started = Date()
        let sense = try #require(try await library.searchDictionaries(query: "gamma").first?.senses.first)
        let elapsed = Date().timeIntervalSince(started)

        #expect(sense.scriptureLinks.count == 750)
        #expect(sense.scriptureLinks.allSatisfy { $0.range == nil })
        // A whole-paragraph search took eight seconds here; two leaves room
        // for a machine running the rest of the suite at once.
        #expect(elapsed < 2, "looking for 750 missing labels took \(elapsed)s")
    }
}
