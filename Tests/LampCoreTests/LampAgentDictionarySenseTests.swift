import Foundation
@testable import LampCore
import Testing

/// What an agent is told of a lexicon's sense beyond its text: the verses
/// the lexicon files under it, where its text doesn't already cite them all,
/// and its Louw–Nida number and domain.
struct LampAgentDictionarySenseTests {
    private func senses(_ json: String) -> [LampAgentDictionarySense] {
        LampDictionarySense.senses(fromJSON: json).map(LampAgentDictionarySense.init)
    }

    /// A Louw–Nida meaning cites one of its verses in its text, files that
    /// one and two more, and names a third verse in a note without filing
    /// it: every filed verse is listed, readable and in the order filed, and
    /// the note's verse is not.
    @Test func aMeaningListsEveryVerseItFilesAndNotOneItOnlyMentions() throws {
        let sense = try #require(senses("""
        [{"id": 1, "gloss": "flesh", "louwNida": "8.63",
          "domain": "Body, Body Parts, and Body Products", "subdomain": "Parts of the Body",
          "definition": {"text": "As in Rom 8:3. Note: compare Gal 5:17.", "annotations": [
            {"type": "scripture", "start": 6, "end": 13, "text": "Rom 8:3", "data": {"sv": 45008003}},
            {"type": "scripture", "start": 29, "end": 37, "text": "Gal 5:17", "data": {"sv": 48005017}}]},
          "references": [{"sv": 45008003}, {"sv": 46015039}, {"sv": 49002014, "ev": 49002015}]}]
        """).first)

        #expect(sense.references == ["Romans 8:3", "1 Corinthians 15:39", "Ephesians 2:14–15"])
        #expect(sense.referencesOmitted == nil)
        #expect(sense.louwNida == "8.63")
        #expect(sense.domain == "Body, Body Parts, and Body Products")
        #expect(sense.subdomain == "Parts of the Body")
    }

    /// A lexicon that cites in its text every verse it files, as BDB and
    /// Abbott-Smith do, gives no list, so what an agent reads of it doesn't
    /// grow: a filed verse matches a citation however its end is written.
    @Test func aSenseWhoseTextCitesEveryFiledVerseGivesNoList() throws {
        let sense = try #require(senses("""
        [{"id": "1", "definition": {"text": "Gen 1:1; Ps 23:1-2", "annotations": [
            {"type": "scripture", "start": 0, "end": 7, "text": "Gen 1:1", "data": {"sv": 1001001}},
            {"type": "scripture", "start": 9, "end": 18, "text": "Ps 23:1-2", "data": {"sv": 19023001, "ev": 19023002}}]},
          "references": [{"sv": 1001001, "ev": 1001001}, {"sv": 19023001, "ev": 19023002}]}]
        """).first)

        #expect(sense.references == nil)
        #expect(sense.referencesOmitted == nil)
        let encoded = String(decoding: try JSONEncoder().encode(sense), as: UTF8.self)
        for key in ["references", "referencesOmitted", "louwNida", "domain", "subdomain"] {
            #expect(!encoded.contains("\"\(key)\""), "\(key) in \(encoded)")
        }
    }

    /// A citation the agent isn't shown doesn't count as one: an
    /// annotation in a field whose text is blank, under a key the agent
    /// isn't given, inside a field's own note, in a filed verse's note, or
    /// placed on nothing but space.
    /// Each sense files the verse only such a place cites, so lists it.
    @Test func onlyACitationTheAgentIsShownCounts() throws {
        let annotation = #"{"type": "scripture", "start": 0, "end": 7, "text": "Rom 8:3", "data": {"sv": 45008003}}"#
        let unseen = senses("""
        [{"id": "blank", "gloss": "flesh", "definition": {"text": "  ", "annotations": [\(annotation)]},
          "references": [{"sv": 45008003}]},
         {"id": "notes", "gloss": "flesh", "notes": {"text": "Rom 8:3", "annotations": [\(annotation)]},
          "references": [{"sv": 45008003}]},
         {"id": "examples", "definition": {"text": "flesh", "examples": {"text": "Rom 8:3", "annotations": [\(annotation)]}},
          "references": [{"sv": 45008003}]},
         {"id": "filed note", "gloss": "flesh",
          "references": [{"sv": 45008003, "note": {"text": "Rom 8:3", "annotations": [\(annotation)]}}]},
         {"id": "space", "definition": {"text": "see below", "annotations": [
            {"type": "scripture", "start": 3, "end": 4, "data": {"sv": 45008003}}]},
          "references": [{"sv": 45008003}]}]
        """)

        #expect(unseen.count == 5)
        for sense in unseen {
            #expect(sense.references == ["Romans 8:3"], "\(sense)")
        }
        // The same citation in the definition's own text is seen.
        let seen = try #require(senses("""
        [{"id": "shown", "definition": {"text": "Rom 8:3", "annotations": [\(annotation)]},
          "references": [{"sv": 45008003}]}]
        """).first)
        #expect(seen.references == nil)
    }

    /// `count` different verses, Matthew 1:1–100, 2:1–100, 3:1 and on,
    /// each written as `written` gives it.
    private func filed(_ count: Int, written: (Int) -> [String] = { ["{\"sv\": \($0)}"] }) -> String {
        (0..<count).flatMap { written(40_000_000 + ($0 / 100 + 1) * 1_000 + $0 % 100 + 1) }
            .joined(separator: ", ")
    }

    /// A meaning that files more verses than an agent is shown gives the
    /// first 200 and says how many it left out; one that files exactly 200
    /// leaves none out.
    @Test func aLongListStopsAtTheCapAndCountsTheRest() throws {
        let long = try #require(senses("""
        [{"id": 1, "gloss": "be", "references": [\(filed(250))]}]
        """).first)

        #expect(LampAgentDictionarySense.referencesShown == 200)
        #expect(long.references?.count == 200)
        #expect(long.references?.first == "Matthew 1:1")
        #expect(long.references?.last == "Matthew 2:100")
        #expect(long.referencesOmitted == 50)

        let full = try #require(senses("""
        [{"id": 1, "gloss": "be", "references": [\(filed(200))]}]
        """).first)
        #expect(full.references?.count == 200)
        #expect(full.referencesOmitted == nil)

        // The text cites the first 200 (Matthew 1:1–2:100) and not the last
        // 50: every one is looked at, not only those the list can show.
        let partly = try #require(senses("""
        [{"id": 1, "definition": {"text": "Mt 1:1-2:100", "annotations": [
            {"type": "scripture", "start": 0, "end": 12, "text": "Mt 1:1-2:100", "data": {"sv": 40001001, "ev": 40002100}}]},
          "references": [\(filed(250))]}]
        """).first)
        #expect(partly.references?.count == 200)
        #expect(partly.references?.last == "Matthew 2:100")
        #expect(partly.referencesOmitted == 50)
    }

    /// A verse filed more than once, its end left out or written as its
    /// start, is listed once, where it was first filed, and repeats neither
    /// use up the list nor count as left out.
    @Test func aVerseFiledTwiceIsListedOnce() throws {
        let repeated = Array(repeating: "{\"sv\": 40001001}, {\"sv\": 40001001, \"ev\": 40001001}", count: 100)
        let once = try #require(senses("""
        [{"id": 1, "gloss": "be", "references": [\(repeated.joined(separator: ", ")), {"sv": 41001001}]}]
        """).first)
        #expect(once.references == ["Matthew 1:1", "Mark 1:1"])
        #expect(once.referencesOmitted == nil)

        let each = filed(250) { ["{\"sv\": \($0)}", "{\"sv\": \($0), \"ev\": \($0)}"] }
        let twice = try #require(senses("""
        [{"id": 1, "gloss": "be", "references": [\(each)]}]
        """).first)
        #expect(twice.references?.count == 200)
        #expect(twice.references?.last == "Matthew 2:100")
        #expect(twice.referencesOmitted == 50)

        // A verse and a passage starting at it are two, each kept once in
        // the order filed, by the agent and in the sense's links alike.
        let json = """
        [{"id": 1, "gloss": "be", "references": [{"sv": 45008003}, {"sv": 45008003, "ev": 45008005},
          {"sv": 45008003, "ev": 45008003}, {"sv": 45008003, "ev": 45008005}]}]
        """
        let sameStart = try #require(senses(json).first)
        #expect(sameStart.references == ["Romans 8:3", "Romans 8:3–5"])
        let links = try #require(LampDictionarySense.senses(fromJSON: json).first).scriptureLinks
        #expect(links.map { [$0.startReference, $0.endReference ?? $0.startReference] } == [
            [45008003, 45008003], [45008003, 45008005],
        ])
    }

    /// A filed verse inside a passage the text cites is cited: Louw–Nida's
    /// σάρκινος files 1 Corinthians 3:3 and cites 3:1–3. A filed passage
    /// running past the citation, or a verse outside it, is not.
    @Test func aVerseInsideACitedPassageIsCited() throws {
        let citation = #"{"text": "See 1Cor 3:1-3.", "annotations": [{"type": "scripture", "start": 4, "end": 14, "text": "1Cor 3:1-3", "data": {"sv": 46003001, "ev": 46003003}}]}"#
        let inside = try #require(senses("""
        [{"id": 3, "definition": \(citation), "references": [{"sv": 46003003}, {"sv": 46003001, "ev": 46003002}]}]
        """).first)
        #expect(inside.references == nil)

        let beyond = try #require(senses("""
        [{"id": 3, "definition": \(citation), "references": [{"sv": 46003003}, {"sv": 46003002, "ev": 46003004}]}]
        """).first)
        #expect(beyond.references == ["1 Corinthians 3:3", "1 Corinthians 3:2–4"])

        let outside = try #require(senses("""
        [{"id": 3, "definition": \(citation), "references": [{"sv": 46004003}]}]
        """).first)
        #expect(outside.references == ["1 Corinthians 4:3"])
    }

    /// A sense printed under another carries its own filed verses and
    /// domain, and its parent holds nothing of them.
    @Test func aChildSenseCarriesItsOwnVersesAndDomain() throws {
        let parent = try #require(senses("""
        [{"id": "1", "gloss": "parent", "louwNida": "9.11", "domain": "People",
          "references": [{"sv": 40024022}],
          "senses": [{"id": "1.a", "gloss": "child", "louwNida": "8.4", "domain": "Body", "subdomain": "Body",
            "references": [{"sv": 45012001}]}]}]
        """).first)

        #expect(parent.references == ["Matthew 24:22"])
        #expect(parent.louwNida == "9.11")
        #expect(parent.domain == "People")
        #expect(parent.subdomain == nil)
        let child = try #require(parent.senses?.first)
        #expect(child.references == ["Romans 12:1"])
        #expect(child.louwNida == "8.4")
        #expect(child.domain == "Body")
        #expect(child.subdomain == "Body")
    }

    /// A sense with no domain keys, as every lexicon but Louw–Nida writes
    /// one, has none.
    @Test func aSenseWithoutDomainKeysHasNone() throws {
        let sense = try #require(senses("""
        [{"id": 1, "gloss": "flesh", "definition": "the soft substance of the body"}]
        """).first)

        #expect(sense.louwNida == nil)
        #expect(sense.domain == nil)
        #expect(sense.subdomain == nil)
        #expect(sense.references == nil)
    }
}
