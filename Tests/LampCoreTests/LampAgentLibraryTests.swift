import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

struct LampAgentLibraryTests {
    @Test func parsesHumanReferencesAndCommonAliases() throws {
        #expect(try LampReferenceParser.parse("John 1:1-3") == LampAgentReferenceRange(
            start: LampAgentReferencePoint(book: 43, chapter: 1, verse: 1),
            end: LampAgentReferencePoint(book: 43, chapter: 1, verse: 3)
        ))
        #expect(try LampReferenceParser.parse("Jn 1:1–2:3") == LampAgentReferenceRange(
            start: LampAgentReferencePoint(book: 43, chapter: 1, verse: 1),
            end: LampAgentReferencePoint(book: 43, chapter: 2, verse: 3)
        ))
        #expect(try LampReferenceParser.parse("1 John 1") == LampAgentReferenceRange(
            start: LampAgentReferencePoint(book: 62, chapter: 1),
            end: LampAgentReferencePoint(book: 62, chapter: 1)
        ))
        #expect(throws: LampAgentError.self) {
            try LampReferenceParser.parse("John 2:3-1:1")
        }
    }

    /// An agent reading a passage sees a word's gloss and lettered number where the
    /// text gives them, beside the plain key, and no empty keys where it doesn't.
    @Test func aWordsGlossAndSubKeyReachTheAgentOnlyWhenGiven() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-agent-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let moduleURL = fixture.appendingPathComponent("GLOSS_TEST.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "GLOSS_TEST", "type": "translation",
                "name": "Gloss Test", "abbreviation": "GT", "language": "he",
                "features": {"strongs": true, "morphology": true}
              },
              "books": [{
                "id": "Gen", "name": "Genesis", "number": 1, "testament": "OT",
                "chapters": [{"chapter": 1, "verses": [
                  {"v": 1, "ref": 1001001, "content": {"text": "בָּרָא אֵת", "annotations": [
                    {"type": "strongs", "start": 0, "end": 6, "text": "בָּרָא",
                     "data": {"strongs": "H1254", "morphology": "HVqp3ms", "gloss": "he created", "subKey": "H1254A"}},
                    {"type": "strongs", "start": 7, "end": 10, "text": "אֵת",
                     "data": {"strongs": "H853", "gloss": "", "subKey": "  "}}
                  ]}}
                ]}]
              }]
            }
            """#.utf8),
            sourceFilename: "GLOSS_TEST.json",
            destinationURL: moduleURL
        )
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let passage = try #require(try await LampAgentLibrary(library: library).readPassage(
            reference: "Genesis 1:1", translationIDs: ["GLOSS_TEST"], includeAnnotations: true
        ).first)
        let words = try #require(passage.verses.first?.annotations)
        #expect(words.map(\.strongs) == ["H1254", "H853"])
        #expect(words.map(\.gloss) == ["he created", nil])
        #expect(words.map(\.subKey) == ["H1254A", nil])
        let encoded = { (annotation: LampAgentAnnotation) throws -> [String: Any] in
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(annotation)) as? [String: Any])
        }
        #expect(try encoded(words[0])["subKey"] as? String == "H1254A")
        #expect(try encoded(words[0])["gloss"] as? String == "he created")
        #expect(try encoded(words[1]).keys.contains("gloss") == false)
        #expect(try encoded(words[1]).keys.contains("subKey") == false)
    }

    @Test func readsCleanCrossChapterPassagesAndEnforcesPolicy() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-agent-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }

        let moduleURL = fixture.appendingPathComponent("AGENT_TEST.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "AGENT_TEST", "type": "translation",
                "name": "Agent Test Bible", "abbreviation": "ATB", "language": "en",
                "features": {"strongs": true}
              },
              "books": [{
                "id": "John", "name": "John", "number": 43, "testament": "NT",
                "chapters": [
                  {"chapter": 1, "verses": [
                    {"v": 1, "ref": 43001001, "content": {"text": "The Word was in the beginning"}},
                    {"v": 2, "ref": 43001002, "content": {"text": "He was with God"}}
                  ]},
                  {"chapter": 2, "verses": [
                    {"v": 1, "ref": 43002001, "content": {"text": "On the third day"}},
                    {"v": 2, "ref": 43002002, "content": {"text": "Jesus was invited"}}
                  ]}
                ]
              }]
            }
            """#.utf8),
            sourceFilename: "AGENT_TEST.json",
            destinationURL: moduleURL
        )
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let agent = LampAgentLibrary(library: library)

        let catalog = try await agent.listModules()
        #expect(catalog.map(\.id) == ["AGENT_TEST"])
        #expect(catalog.first?.tagsStrongs == true)
        let passage = try #require(try await agent.readPassage(
            reference: "John 1:2-2:1",
            translationIDs: ["AGENT_TEST"]
        ).first)
        #expect(passage.reference == "John 1:2–2:1")
        #expect(passage.verses.map(\.text) == ["He was with God", "On the third day"])
        #expect(passage.verses.allSatisfy { $0.annotations.isEmpty })

        let search = try await agent.searchLibrary(query: "invited")
        #expect(search.first?.moduleID == "AGENT_TEST")
        #expect(search.first?.reference == "John 2:2")

        await agent.updatePolicy(LampAgentAccessPolicy(allowedModuleIDs: []))
        #expect(try await agent.listModules().isEmpty)
        await #expect(throws: LampAgentError.self) {
            try await agent.readPassage(
                reference: "John 1:1",
                translationIDs: ["AGENT_TEST"]
            )
        }
    }

    /// The bundle's third translation by name is Brenton's Septuagint, which
    /// has no New Testament. With none named, a translation without the
    /// passage is passed over, for want of the book, the chapter or the verse.
    @Test func aPassageWithNoTranslationNamedIsReadWhereItIs() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-agent-default-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        // Read in name order, and none before D has John 2:2.
        let texts: [(id: String, book: Int, chapters: [Int: [Int]])] = [
            ("A_BOOK", 1, [1: [1]]), ("B_CHAPTER", 43, [1: [1]]), ("C_VERSE", 43, [1: [1], 2: [1]]),
            ("C1_GAP", 43, [1: [1], 3: [1]]), ("C2_NO_CHAPTERS", 43, [:]),
            ("D_ALL", 43, [1: [1], 2: [1, 2]]), ("E_ALL", 43, [1: [1], 2: [1, 2]]),
            ("F_ALL", 43, [1: [1], 2: [1, 2]]), ("G_ALL", 43, [1: [1], 2: [1, 2]]),
        ]
        for text in texts {
            let chapters = text.chapters.sorted { $0.key < $1.key }.map { chapter -> String in
                let verses = chapter.value.map { verse -> String in
                    #"{"v": \#(verse), "ref": \#(text.book * 1_000_000 + chapter.key * 1_000 + verse), "content": {"text": "Words"}}"#
                }
                return #"{"chapter": \#(chapter.key), "verses": [\#(verses.joined(separator: ","))]}"#
            }
            let name = text.book == 1 ? "Genesis" : "John", testament = text.book == 1 ? "OT" : "NT"
            let moduleURL = fixture.appendingPathComponent("\(text.id).lamp")
            _ = try LampModuleCompiler().compile(
                data: Data(#"""
                {
                  "meta": {
                    "schemaVersion": "1.0", "id": "\#(text.id)", "type": "translation",
                    "name": "\#(text.id)", "abbreviation": "\#(text.id)", "language": "en"
                  },
                  "books": [{
                    "id": "\#(name)", "name": "\#(name)", "number": \#(text.book),
                    "testament": "\#(testament)", "chapters": [\#(chapters.joined(separator: ","))]
                  }]
                }
                """#.utf8),
                sourceFilename: "\(text.id).json",
                destinationURL: moduleURL
            )
            _ = try await library.install(from: moduleURL)
        }
        let agent = LampAgentLibrary(library: library)

        #expect(try await agent.readPassage(reference: "John 2:2").map(\.translationID)
            == ["D_ALL", "E_ALL", "F_ALL"])
        // One with nothing in a book the passage crosses has not the passage.
        let crossing = fixture.appendingPathComponent("H_CROSSING.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "H_CROSSING", "type": "translation",
                "name": "Crossing", "abbreviation": "CR", "language": "en"
              },
              "books": [
                {"id": "2John", "name": "2 John", "number": 63, "testament": "NT", "chapters": [
                  {"chapter": 1, "verses": [{"v": 13, "ref": 63001013, "content": {"text": "Words"}}]}]},
                {"id": "3John", "name": "3 John", "number": 64, "testament": "NT", "chapters": []},
                {"id": "Jude", "name": "Jude", "number": 65, "testament": "NT", "chapters": [
                  {"chapter": 1, "verses": [{"v": 1, "ref": 65001001, "content": {"text": "Words"}}]}]}
              ]
            }
            """#.utf8),
            sourceFilename: "H_CROSSING.json",
            destinationURL: crossing
        )
        _ = try await library.install(from: crossing)
        await #expect(throws: LampAgentError.bookNotInModule(book: "3 John", moduleID: "H_CROSSING")) {
            try await agent.readPassage(reference: "2 John 1:13-Jude 1:1", translationIDs: ["H_CROSSING"])
        }
        // A named one that lacks it still says so, and so do all of them
        // when none has it.
        await #expect(throws: LampAgentError.bookNotInModule(book: "John", moduleID: "A_BOOK")) {
            try await agent.readPassage(reference: "John 2:2", translationIDs: ["A_BOOK", "D_ALL"])
        }
        await #expect(throws: LampAgentError.invalidReference("John 2:2")) {
            try await agent.readPassage(reference: "John 2:2", translationIDs: ["C2_NO_CHAPTERS"])
        }
        await #expect(throws: LampAgentError.bookNotInModule(book: "Romans", moduleID: "A_BOOK")) {
            try await agent.readPassage(reference: "Romans 8:3")
        }
    }

    /// A module holding part of the Bible is the normal case — `TAHOT` is the
    /// Hebrew, `TAGNT` the Greek, the Septuagint modules have no Nehemiah — and
    /// asking one for a book it does not carry used to be reported as the
    /// reference being invalid, which sent the caller to correct `John 1:1`.
    @Test func amoduleWithoutTheBookSaysSoRatherThanBlamingTheReference() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-agent-books-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }

        let moduleURL = fixture.appendingPathComponent("AGENT_JOHN.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "AGENT_JOHN", "type": "translation",
                "name": "John Only", "abbreviation": "JO", "language": "en"
              },
              "books": [{
                "id": "John", "name": "John", "number": 43, "testament": "NT",
                "chapters": [
                  {"chapter": 1, "verses": [
                    {"v": 1, "ref": 43001001, "content": {"text": "The Word was in the beginning"}}
                  ]}
                ]
              }]
            }
            """#.utf8),
            sourceFilename: "AGENT_JOHN.json",
            destinationURL: moduleURL
        )
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let agent = LampAgentLibrary(library: library)

        await #expect(throws: LampAgentError.bookNotInModule(
            book: "Nehemiah", moduleID: "AGENT_JOHN"
        )) {
            try await agent.readPassage(reference: "Nehemiah 1:1", translationIDs: ["AGENT_JOHN"])
        }
        let said = LampAgentError.bookNotInModule(book: "Nehemiah", moduleID: "AGENT_JOHN")
            .errorDescription ?? ""
        #expect(said.contains("‘AGENT_JOHN’ has no Nehemiah"))
        #expect(!said.contains("not a valid Bible reference"))
        #expect(said.contains("inside another"))

        // A chapter the module's own book does not reach is still the
        // reference's problem, and a reference that cannot be read still is.
        await #expect(throws: LampAgentError.invalidReference("John 99:1")) {
            try await agent.readPassage(reference: "John 99:1", translationIDs: ["AGENT_JOHN"])
        }
        await #expect(throws: LampAgentError.self) {
            try await agent.readPassage(reference: "not a reference", translationIDs: ["AGENT_JOHN"])
        }
    }

    @Test func accessPolicyRoundTripsAsJSON() throws {
        let policy = LampAgentAccessPolicy(
            allowedModuleIDs: ["A", "B"],
            includesPersonalContent: true,
            maximumSearchResults: 25,
            maximumPassageVerses: 80,
            maximumItemCharacters: 12_000
        )
        let data = try JSONEncoder().encode(policy)
        #expect(try JSONDecoder().decode(LampAgentAccessPolicy.self, from: data) == policy)
        let everyModule = LampAgentAccessPolicy()
        #expect(try JSONDecoder().decode(LampAgentAccessPolicy.self, from: JSONEncoder().encode(everyModule)) == everyModule)
    }

    @Test func heldWritingRevisionRequiresPersonalAndModuleAccess() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        let module = try await library.createEditableModule(kind: .devotional, name: "Studies")
        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: module.id, moduleName: module.name, title: "Light", content: "abc"))
        let agent = LampAgentLibrary(library: library, policy: .init(
            allowedModuleIDs: [module.id], includesPersonalContent: true))
        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "mine", moduleID: "personal-devotionals", moduleName: "My Writing", title: "Day", content: "abc"))
        await #expect(throws: LampAgentError.moduleNotAllowed("personal-devotionals")) {
            try await agent.heldWritingRevision("mine")
        }
        #expect(try await agent.heldWritingRevision("w") ==
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        for policy in [LampAgentAccessPolicy(allowedModuleIDs: [], includesPersonalContent: true),
                       LampAgentAccessPolicy(allowedModuleIDs: [module.id], includesPersonalContent: false)] {
            await agent.updatePolicy(policy)
            await #expect(throws: LampAgentError.moduleNotAllowed(module.id)) {
                try await agent.heldWritingRevision("w")
            }
        }
    }

    /// What a write checks against: the whole body, whatever the agent may
    /// read, and no text given out.
    @Test func aPersonalDevotionalsRevisionFollowsItsWholeBody() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("LampAgentRevision-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        let opening = String(repeating: "In the beginning was the Word. ", count: 2_000)
        func save(_ ending: String) async throws {
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: "w", moduleID: "personal-devotionals", moduleName: "My Writing",
                title: "Beginnings", content: opening + ending
            ))
        }
        // Reading is off, and the body is longer than any limit an agent reads to.
        let agent = LampAgentLibrary(library: library, policy: .disabled)

        #expect(try await agent.personalDevotionalRevision("w") == nil)
        try await save("And the Word was with God.")
        let first = try #require(try await agent.personalDevotionalRevision("w"))
        #expect(first.count == 64)
        #expect(try await agent.personalDevotionalRevision("w") == first)
        // An edit past where an agent's read would have been cut.
        try await save("And the Word was God.")
        #expect(try await agent.personalDevotionalRevision("w") != first)

        // The same words, accents composed or not, are the same writing. Swift's
        // == calls the two equal, so their bytes show they really differ.
        let composed = "Caf\u{E9} and gr\u{E2}ce."
        let decomposed = "Cafe\u{301} and gra\u{302}ce."
        #expect(Array(composed.utf8) != Array(decomposed.utf8))
        try await save(decomposed)
        // Stored as written, so it is the hash that composes it.
        let stored = try await library.personalDevotionals().first { $0.id == "w" }?.content
        #expect(stored.map { Array($0.utf8) } == Array((opening + decomposed).utf8))
        let fromDecomposed = try await agent.personalDevotionalRevision("w")
        try await save(composed)
        #expect(try await agent.personalDevotionalRevision("w") == fromDecomposed)
    }

    /// A policy missing keys still reads, with access off unless it says
    /// otherwise, so a field added later leaves the files on disk readable.
    @Test func anAccessPolicyMissingKeysReadsWithItsDefaults() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(LampAgentAccessPolicy.self, from: Data("{}".utf8)) == LampAgentAccessPolicy(isEnabled: false))
        #expect(try decoder.decode(LampAgentAccessPolicy.self, from: Data(#"{"isEnabled":true}"#.utf8)) == LampAgentAccessPolicy())
    }

    /// A limit edited by hand is held to the bounds the app's own are.
    @Test func anAccessPolicyLimitFromAFileIsClamped() throws {
        let file = #"{"isEnabled":true,"maximumSearchResults":10000,"maximumPassageVerses":0,"maximumItemCharacters":5}"#
        let policy = try JSONDecoder().decode(LampAgentAccessPolicy.self, from: Data(file.utf8))
        #expect(policy.maximumSearchResults == 200)
        #expect(policy.maximumPassageVerses == 1)
        #expect(policy.maximumItemCharacters == 1_000)
    }

    @Test func browsesAndReadsLongFormBookSections() async throws {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-agent-book-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }

        let moduleURL = fixture.appendingPathComponent("AGENT_BOOK.lamp")
        _ = try LampModuleCompiler().compile(
            data: Data(#"""
            {
              "meta": {
                "schemaVersion": "1.0", "id": "AGENT_BOOK", "type": "book",
                "title": "Agent Book", "author": "Lamp", "language": "en"
              },
              "sections": [{
                "id": "chapter-1", "type": "chapter", "title": "Grace",
                "keyScriptures": [{"sv": 43001014}],
                "content": [{"type": "paragraph", "content": "Grace and truth came through Jesus Christ."}]
              }]
            }
            """#.utf8),
            sourceFilename: "AGENT_BOOK.json",
            destinationURL: moduleURL
        )
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let agent = LampAgentLibrary(library: library)

        #expect(try await agent.listBooks().map(\.id) == ["AGENT_BOOK"])
        let summary = try #require(try await agent.listBookSections(moduleID: "AGENT_BOOK").first)
        #expect(summary.sectionID == "chapter-1")
        #expect(summary.keyScriptures == ["John 1:14"])
        let section = try await agent.readBookSection(
            moduleID: "AGENT_BOOK",
            sectionID: "chapter-1"
        )
        #expect(section.content == "Grace and truth came through Jesus Christ.")
    }

    /// Laid out as NIC is: a pericope with no text of its own, its source
    /// scope naming every note, over blocks that each carry the notes they
    /// cite, with a sub-heading among them. A note whose marker was lost goes
    /// with the block citing its neighbour, not to the container.
    ///
    /// Served as stored, the container came first and was all a reader chat
    /// got of John 1:1–2 — its notes, and none of the exposition.
    @Test func commentaryIsServedAsItsTextUnderItsHeadings() async throws {
        let fixture = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let library = try await commentaryLibrary(in: fixture, [
            "OUTLINED": #"""
            {"meta":{"schemaVersion":"2.2","id":"OUTLINED","seriesAbbrev":"OC","seriesFull":"Outlined Commentary","title":"John"},
             "book":"John","bookNumber":43,
             "footnotes":[
               {"id":"1","label":"1","content":{"text":"A note the exposition cites."}},
               {"id":"2","label":"2","content":{"text":"A note whose marker was lost."}}
             ],
             "chapters":[{"chapter":1,"pericopae":[
               {"title":"Preamble (1:1–5)","sv":43001001,"ev":43001005,"footnoteIds":["1","2"],"content":[
                 {"type":"commentary","content":{"text":"The Word was there before anything.","footnote_refs":[{"id":"1","offset":10}]}},
                 {"type":"heading","content":{"text":"The light"}},
                 {"type":"commentary","sv":43001004,"ev":43001005,"content":{"text":"Life is the light."}}
               ]}
             ]}]}
            """#,
        ])
        let units = try await LampAgentLibrary(library: library)
            .readCommentary(reference: "John 1:4").units

        #expect(units.map(\.commentary) == ["The Word was there before anything.", "Life is the light."])
        #expect(units.first?.footnotes?.contains("A note the exposition cites.") == true)
        #expect(units.first?.footnotes?.contains("A note whose marker was lost.") == true,
                "a note no block cites was not served with the block citing its neighbour")
        #expect(units.last?.footnotes == nil)
        #expect(units.first?.sections == ["Preamble (1:1–5)"],
                "a heading reached the text before it")
        #expect(units.last?.sections == ["Preamble (1:1–5)", "The light"])
    }

    /// A commentary keeps its source's font-encoded Greek and Hebrew as written
    /// and gives each span its Unicode reading in an annotation.
    @Test func commentaryEncodedGreekAndHebrewReadAsUnicode() async throws {
        let fixture = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let library = try await commentaryLibrary(in: fixture, [
            "ENCODED": #"""
            {"meta":{"schemaVersion":"2.2","id":"ENCODED","seriesAbbrev":"EC","seriesFull":"Encoded Commentary","title":"John"},
             "book":"John","bookNumber":43,
             "footnotes":[
               {"id":"1","label":"1","content":{"text":"Hebrew vDlUwM here.","annotations":[
                 {"type":"hebrew","start":7,"end":13,"text":"vDlUwM","data":{"unicode":"שָׁלוֹם","sourceEncoding":"accordance-hebrew"}}
               ]}}
             ],
             "chapters":[{"chapter":1,"pericopae":[
               {"title":"The Word (1:1)","sv":43001001,"ev":43001001,"footnoteIds":["1"],"content":[
                 {"type":"commentary","content":{"text":"The phrase oJ lo/gos is masculine; qeo/v is not.","annotations":[
                   {"type":"greek","start":11,"end":20,"text":"oJ lo/gos","data":{"unicode":"ὁ λόγος","sourceEncoding":"accordance-greek"}},
                   {"type":"greek","start":0,"end":5,"text":"qeo/v","data":{"unicode":"θεός","sourceEncoding":"accordance-greek"}}
                 ],"footnote_refs":[{"id":"1","offset":20}]}}
               ]}
             ]}]}
            """#,
        ])
        let unit = try await LampAgentLibrary(library: library)
            .readCommentary(reference: "John 1:1").units.first

        #expect(unit?.commentary == "The phrase ὁ λόγος is masculine; qeo/v is not.",
                "a span whose offsets miss its own text was rewritten, or a matching one was not")
        #expect(unit?.footnotes?.contains("Hebrew שָׁלוֹם here.") == true)
    }

    /// A passage is stored under the chapter it starts in, so a verse in a
    /// later chapter is reached only by its range.
    @Test func commentaryOnAPassageFromAnEarlierChapterIsServed() async throws {
        let fixture = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let library = try await commentaryLibrary(in: fixture, [
            "CROSSING": #"""
            {"meta":{"schemaVersion":"2.2","id":"CROSSING","seriesAbbrev":"CC","seriesFull":"Crossing Commentary","title":"Mark"},
             "book":"Mark","bookNumber":41,
             "chapters":[
               {"chapter":8,"pericopae":[
                 {"title":"Peter's Confession (8:27–33)","sv":41008027,"ev":41008033,"content":[
                   {"type":"commentary","content":{"text":"Who do you say I am?"}}
                 ]},
                 {"title":"Following Jesus (8:34–9:1)","sv":41008034,"ev":41009001,"content":[
                   {"type":"commentary","content":{"text":"Take up the cross."}}
                 ]}
               ]},
               {"chapter":9,"pericopae":[
                 {"title":"The Transfiguration (9:2–8)","sv":41009002,"ev":41009008,"content":[
                   {"type":"commentary","content":{"text":"On the mountain."}}
                 ]}
               ]}
             ]}
            """#,
        ])
        let agent = LampAgentLibrary(library: library)

        let verse = try await agent.readCommentary(reference: "Mark 9:1").units
        #expect(verse.map(\.commentary) == ["Take up the cross."])
        #expect(verse.first?.sections == ["Following Jesus (8:34–9:1)"])

        let range = try await agent.readCommentary(reference: "Mark 9:1-2").units
        #expect(range.map(\.commentary) == ["Take up the cross.", "On the mountain."])
    }

    /// A client sets aside a result over its cap rather than shortening it, so
    /// a call stops short of its limit and says where to go on.
    @Test func commentaryLongerThanOneResultIsReadInTurns() async throws {
        let paragraph = String(repeating: "Exposition. ", count: 400)
        func module(_ id: String, name: String, blocks: Int) -> String {
            let content = (0..<blocks).map { index in
                #"{"type":"commentary","content":{"text":"\#(index) \#(paragraph)"}}"#
            }.joined(separator: ",")
            return #"""
            {"meta":{"schemaVersion":"2.2","id":"\#(id)","seriesAbbrev":"\#(id)","seriesFull":"\#(name)","title":"John"},
             "book":"John","bookNumber":43,
             "chapters":[{"chapter":1,"pericopae":[{"title":"All of it","sv":43001001,"ev":43001005,"content":[\#(content)]}]}]}
            """#
        }
        // Named so the long one is listed first: read a module at a time, it
        // would fill every call before the short one was reached.
        let fixture = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let library = try await commentaryLibrary(in: fixture, [
            "LONG": module("LONG", name: "A Long Commentary", blocks: 12),
            "SHORT": module("SHORT", name: "B Short Commentary", blocks: 1),
        ])
        let agent = LampAgentLibrary(library: library)

        var offset: Int? = 0
        var calls: [LampAgentCommentaryReading] = []
        while let next = offset, calls.count < 20 {
            let reading = try await agent.readCommentary(reference: "John 1:1", offset: next)
            calls.append(reading)
            offset = reading.nextOffset
        }
        #expect(calls.count > 1)
        for reading in calls {
            let characters = reading.units.reduce(0) { $0 + ($1.commentary?.count ?? 0) }
            #expect(characters <= 30_000, "one call held \(characters) characters")
        }
        let served = calls.flatMap(\.units)
        #expect(served.count == 13)
        #expect(Set(served.map(\.id)).count == 13, "a unit was served twice, or one was skipped")
        #expect(calls.first?.units.contains { $0.moduleID == "SHORT" } == true,
                "the first call was all one commentary")

        let limited = try await agent.readCommentary(reference: "John 1:1", limit: 2)
        #expect(limited.units.count == 2)
        #expect(limited.nextOffset == 2)
    }

    /// BDB keeps its own numbers, so a Strong's Hebrew key reaches it only
    /// through the bundled mapping, and each entry it leads to says which key
    /// it was asked for. A Greek lexicon's Septuagint Hebrew comes with it.
    @Test func aStrongsKeyFindsTheBDBEntriesItMapsTo() async throws {
        let fixture = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: fixture) }
        let databaseURL = fixture.appendingPathComponent("bundled.sqlite")
        do {
            let queue = try DatabaseQueue(path: databaseURL.path)
            try await queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
                try db.execute(sql: #"""
                    CREATE TABLE lexicons (id TEXT PRIMARY KEY, name TEXT, language TEXT);
                    CREATE TABLE dictionary_entries (
                        id INTEGER PRIMARY KEY, module_id TEXT, key TEXT, lemma TEXT,
                        transliteration TEXT, pronunciation TEXT, senses_json TEXT,
                        metadata_json TEXT, search_text TEXT
                    );
                    CREATE TABLE lexicon_mappings (
                        id INTEGER PRIMARY KEY AUTOINCREMENT, mapping_id TEXT,
                        source_key TEXT, target_keys_json TEXT
                    );
                    INSERT INTO lexicons VALUES ('bdb', 'Brown-Driver-Briggs', 'he');
                    INSERT INTO lexicons VALUES ('tbesg', 'TBESG', 'el');
                    INSERT INTO dictionary_entries VALUES (
                        1, 'bdb', 'BDB2965', 'חֶסֶד', NULL, NULL,
                        '[{"definition":"goodness, kindness"}]', NULL, 'kindness'
                    );
                    INSERT INTO dictionary_entries VALUES (
                        2, 'bdb', 'BDB2970', 'חֶסֶד', NULL, NULL,
                        '[{"definition":"shame, reproach"}]', NULL, 'shame'
                    );
                    INSERT INTO dictionary_entries VALUES (
                        3, 'tbesg', 'G26', 'ἀγάπη', NULL, NULL,
                        '[{"gloss":"love","septuagintHebrew":[{"text":"אַהֲבָה","strongs":"H0160"}]},{"gloss":"love feasts"}]',
                        NULL, 'love'
                    );
                    INSERT INTO dictionary_entries VALUES (
                        4, 'bdb', 'BDB10', 'אֲבַגְתָא', NULL, NULL,
                        '[{"definition":"a eunuch of Ahasuerus"}]', NULL, 'eunuch'
                    );
                    INSERT INTO lexicon_mappings (mapping_id, source_key, target_keys_json)
                    VALUES ('strongs_hebrew_to_bdb', 'H2617', '["BDB2965","BDB2970"]');
                    INSERT INTO lexicon_mappings (mapping_id, source_key, target_keys_json)
                    VALUES ('strongs_hebrew_to_bdb', 'H12', '["BDB10"]');
                    INSERT INTO lexicon_mappings (mapping_id, source_key, target_keys_json)
                    VALUES ('strongs_hebrew_to_bdb', 'H13', '["BDB10"]');
                    """#)
            }
        }
        let archiveURL = fixture.appendingPathComponent("bundled_modules.db.zlib")
        try LampZlib.compress((try Data(contentsOf: databaseURL)))
            .write(to: archiveURL)
        let agent = LampAgentLibrary(library: LampLibrary(
            rootURL: fixture.appendingPathComponent("Library"),
            bundledModulesArchiveURL: archiveURL
        ))

        // Only a translation says whether it is tagged.
        #expect(try await agent.listModules().allSatisfy { $0.tagsStrongs == nil })

        let hebrew = try await agent.lookupDictionaryKeys(["H02617"], moduleIDs: ["bdb"])
        #expect(hebrew.map(\.key) == ["BDB2965", "BDB2970"])
        #expect(hebrew.map(\.mappedFrom) == [["H02617"], ["H02617"]])

        // Two keys that lead to one entry both name it, either way round,
        // and an entry asked for by its own key as well keeps both.
        let shared = try await agent.lookupDictionaryKeys(["H12", "H13", "BDB10"], moduleIDs: ["bdb"])
        #expect(shared.map(\.key) == ["BDB10"])
        #expect(shared.first?.mappedFrom == ["H12", "H13"])
        let reversed = try await agent.lookupDictionaryKeys(["H13", "H12"], moduleIDs: ["bdb"])
        #expect(reversed.first?.mappedFrom == ["H13", "H12"])

        let greek = try await agent.lookupDictionaryKeys(["G26"])
        #expect(greek.map(\.key) == ["G26"])
        #expect(greek.first?.mappedFrom == nil)
        #expect(greek.first?.senses.first?.septuagintHebrew?.map(\.strongs) == ["H160"])
        #expect(greek.first?.senses.last?.septuagintHebrew == nil)
    }

    private func articleLibrary(
        in root: URL, ids: [String], long: Bool = false, editSQL: String? = nil
    ) async throws -> LampLibrary {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas/lexicon_article_example.json")
        var example = try String(contentsOf: source, encoding: .utf8)
        if long {
            let items = (1...150).map { number in
                #"{"content":{"text":"\#(number) \#(String(repeating: "x", count: 497))"}}"#
            }
            example = example.replacingOccurrences(of: #""items": ["#, with: #""items": ["# + items.joined(separator: ",") + ",")
        }
        let library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        for id in ids {
            let file = root.appendingPathComponent(id + ".lamp")
            let json = example.replacingOccurrences(of: "example-articles", with: id)
            _ = try LampModuleCompiler().compile(
                data: Data(json.utf8), sourceFilename: source.lastPathComponent, destinationURL: file
            )
            if let editSQL {
                let database = root.appendingPathComponent(id + ".sqlite")
                try LampZlib.decompress(Data(contentsOf: file)).write(to: database)
                let queue = try DatabaseQueue(path: database.path)
                try await queue.write { db in
                    try db.execute(sql: editSQL)
                }
                try queue.close()
                _ = try await library.install(compiledDatabaseAt: database)
            } else {
                _ = try await library.install(from: file)
            }
        }
        return library
    }

    @Test func articleAccessRequiresTheInstalledAndAllowedSpelling() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = "café"
        let other = "cafe\u{301}"
        let library = try await articleLibrary(in: root, ids: [id])
        let agent = LampAgentLibrary(library: library, policy: .disabled)
        await #expect(throws: LampAgentError.disabled) {
            try await agent.readDictionaryArticle(moduleID: id, key: "temple")
        }
        for allowed in ["another", other] {
            await agent.updatePolicy(.init(allowedModuleIDs: [allowed]))
            await #expect(throws: LampAgentError.moduleNotAllowed(id)) {
                try await agent.readDictionaryArticle(moduleID: id, key: "temple")
            }
        }
        await #expect(throws: LampAgentError.moduleNotAllowed(other)) {
            try await agent.readDictionaryArticle(moduleID: other, key: "temple")
        }
        await agent.updatePolicy(.init(allowedModuleIDs: [id]))
        let page = try await agent.readDictionaryArticle(moduleID: id, key: "TEMPLE")
        #expect(LampExactID(page.moduleID) == LampExactID(id))
        #expect(page.key == "temple" && page.title == "Temple" && page.division == "T")
        #expect(page.headings?.first?.title == "The Courts")
        #expect(page.headings?.first?.level == 1 && page.headings?.first?.block == 1)
        #expect(page.parts.map(\.block) == [0, 1])
        #expect(page.parts.last?.heading == "The Courts")
        // The courts' part holds its paragraph, then its figure, served as its caption.
        let courts = try #require(page.parts.last?.text)
        #expect(courts.hasPrefix("Its courts were open to the people (Ps 84:2).\n"))
        #expect(courts.hasSuffix("A schematic view of the courts."))
        #expect(page.next == nil)
    }

    @Test func articleSearchRequiresTheAllowedModuleSpelling() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await articleLibrary(in: root, ids: ["café"])
        let agent = LampAgentLibrary(library: library, policy: .init(allowedModuleIDs: ["cafe\u{301}"]))
        let hits = try await agent.searchLibrary(query: "Nazareth")
        #expect(hits.compactMap(\.entryKey).isEmpty)
        await agent.updatePolicy(.init(allowedModuleIDs: ["café"]))
        #expect(try await agent.searchLibrary(query: "Nazareth").compactMap(\.entryKey) == ["synagogue"])
    }

    @Test func articleFlagRequiresTheAllowedModuleSpelling() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await articleLibrary(in: root, ids: ["café"])
        let agent = LampAgentLibrary(library: library, policy: .init(allowedModuleIDs: ["cafe\u{301}"]))
        let entry = try #require(try await agent.lookupDictionaryKeys(["temple"]).first)
        #expect(entry.hasArticle == nil)
        await agent.updatePolicy(.init(allowedModuleIDs: ["café"]))
        #expect(try await agent.lookupDictionaryKeys(["temple"]).first?.hasArticle == true)
    }

    @Test(arguments: [
        """
        ALTER TABLE dictionary_articles RENAME TO original;
        CREATE TABLE dictionary_articles AS SELECT * FROM original;
        UPDATE dictionary_articles SET title = NULL WHERE key = 'temple';
        """,
        "UPDATE dictionary_articles SET blocks_json = printf('%*s', 4 * 1024 * 1024 + 1, '[]') WHERE key = 'temple'",
        "ALTER TABLE dictionary_articles DROP COLUMN title",
    ])
    func unreadableArticlesAreNotAdvertised(editSQL: String) async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await articleLibrary(in: root, ids: ["words"], editSQL: editSQL)
        let agent = LampAgentLibrary(library: library)
        #expect(try await library.dictionaryArticle(moduleID: "words", key: "temple") == nil)
        let entry = try #require(try await agent.lookupDictionaryKeys(["temple"]).first)
        #expect(entry.hasArticle == nil)
    }

    @Test func entryWithoutAnArticleOmitsTheFlag() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await articleLibrary(
            in: root, ids: ["words"], editSQL: "DELETE FROM dictionary_articles WHERE key = 'temple'"
        )
        let agent = LampAgentLibrary(library: library)
        let entries = try await agent.lookupDictionaryKeys(["temple", "synagogue"])
        let entry = try #require(entries.first { $0.key == "temple" })
        #expect(entry.hasArticle == nil)
        #expect(entries.first { $0.key == "synagogue" }?.hasArticle == true)
    }

    @Test func aHeadwordArticleCannotAnswerAStrongsKey() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        // The compiler refuses this spelling. A hand-made module can still hold it.
        let library = try await articleLibrary(in: root, ids: ["words"], editSQL: """
            UPDATE dictionary_entries SET key = 'G26' WHERE key = 'sanctuary';
            UPDATE dictionary_articles SET key = 'G26' WHERE key = 'sanctuary';
            """)
        let agent = LampAgentLibrary(library: library)
        await #expect(throws: LampAgentError.itemNotFound("G26")) {
            try await agent.readDictionaryArticle(moduleID: "words", key: "G26")
        }
        #expect(try await agent.lookupDictionaryKeys(["G26"]).isEmpty)
        let entry = try #require(try await agent.lookupDictionaryKeys(["temple"]).first)
        #expect(entry.senses.isEmpty && entry.hasArticle == true)
        #expect(try await agent.searchDictionary(query: "synagogue").first?.hasArticle == true)
    }

    @Test func articleSearchGivesOnlyPermittedKeysAndHonoursTheLimit() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await articleLibrary(in: root, ids: ["words", "hidden"])
        let agent = LampAgentLibrary(library: library, policy: .init(allowedModuleIDs: ["words"]))
        let hits = try await agent.searchLibrary(query: "Nazareth")
        #expect(hits.map(\.moduleID) == ["words"])
        #expect(hits.map(\.entryKey) == ["synagogue"])
        #expect(try await agent.searchLibrary(query: "temple").count > 1)
        await agent.updatePolicy(.init(allowedModuleIDs: ["words"], maximumSearchResults: 1))
        #expect(try await agent.searchLibrary(query: "temple").count == 1)
    }

    @Test func articlePagesUseTheSmallerOfThePolicyAndClientLimits() async throws {
        let root = try temporaryFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try await articleLibrary(in: root, ids: ["words"], long: true)
        let agent = LampAgentLibrary(library: library)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var cursor: String?
        for number in 1...3 {
            let page = try await agent.readDictionaryArticle(moduleID: "words", key: "synagogue", from: cursor)
            #expect(String(decoding: try encoder.encode(page), as: UTF8.self).utf16.count <= 30_000)
            #expect((page.next == nil) == (number == 3))
            cursor = page.next
        }
        await agent.updatePolicy(.init(maximumItemCharacters: 1_000))
        let small = try await agent.readDictionaryArticle(moduleID: "words", key: "synagogue")
        #expect(String(decoding: try encoder.encode(small), as: UTF8.self).utf16.count <= 1_000)
    }

    private func temporaryFixture() throws -> URL {
        let fixture = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-agent-commentary-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        return fixture
    }

    private func commentaryLibrary(
        in fixture: URL,
        _ modules: [String: String]
    ) async throws -> LampLibrary {
        let library = LampLibrary(rootURL: fixture.appendingPathComponent("Library"))
        for (id, json) in modules {
            let moduleURL = fixture.appendingPathComponent("\(id).lamp")
            _ = try LampModuleCompiler().compile(
                data: Data(json.utf8),
                sourceFilename: "\(id).json",
                destinationURL: moduleURL
            )
            _ = try await library.install(from: moduleURL)
        }
        return library
    }
}
