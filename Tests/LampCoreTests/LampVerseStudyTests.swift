import LampCore
import Testing

struct LampVerseStudyTests {
    private static func verse(
        _ id: Int = 19_003_000, annotations: [LampVerseAnnotation] = [], notes: Bool = false
    ) -> LampVerse {
        LampVerse(
            id: id, number: id % 1000, text: "A psalm", beginsParagraph: false,
            annotations: annotations, hasFootnotes: notes
        )
    }

    private func study(
        _ verses: [LampVerse], reference: Int? = 19_003_000, canonical: Bool = false
    ) async -> LampVerseStudy {
        await LampVerseStudy(
            bookName: "Psalms", chapterNumber: 3, verses: verses,
            reference: reference, canonicalCrossReferenceOrder: canonical
        )
    }

    @Test func changingVerseShowsWordsImmediately() {
        for id in [19_003_000, 19_003_001] {
            let word = LampVerseAnnotation(kind: "word", startOffset: 0, endOffset: 1, gloss: String(id))
            let study = LampVerseStudy(
                bookName: "Psalms", chapterNumber: 3, verse: Self.verse(id, annotations: [word], notes: true),
                canonicalCrossReferenceOrder: false
            )
            #expect(study.annotationGroups.first?.id == id)
            #expect(study.annotationGroups.first?.lexical == [word])
        }
    }

    @Test func onlyTheSelectedVerseGetsItsFootnotes() async throws {
        let word = LampVerseAnnotation(kind: "word", startOffset: 2, endOffset: 7, strongs: "H4210")
        let selected = await study([
            Self.verse(19_003_001, annotations: [word], notes: true),
            Self.verse(annotations: [word], notes: true)
        ])
        let notes = [
            LampVerseFootnote(id: "z", kind: "alternate", content: "A melody"),
            LampVerseFootnote(id: "a", content: "A song")
        ]
        #expect(selected.annotationGroups.first?.lexical == [word])
        #expect(selected.annotationGroups.first?.footnotes == [])
        let groups = try await selected.groups(translationID: "P") { translation, reference in
            #expect(translation == "P")
            #expect(reference == 19_003_000)
            return notes
        }
        try #require(groups.count == 1)
        #expect(groups[0].id == 19_003_000)
        #expect(groups[0].title == "Psalms 3:0")
        #expect(groups[0].footnotes == notes)
        #expect(groups[0].lexical == [word])
        #expect(groups[0].scripture.isEmpty)
    }

    @Test func wordsAndPassagesAreIndependentAndOnlyPassagesReorder() async throws {
        let later = LampVerseAnnotation(kind: "scripture", startOffset: 0, endOffset: 1, startReference: 43_001_001)
        let both = LampVerseAnnotation(
            kind: "word", startOffset: 1, endOffset: 2, strongs: "H1", subKey: "H1A",
            startReference: 1_001_001, endReference: 1_001_004
        )
        let tied = LampVerseAnnotation(kind: "scripture", startOffset: 2, endOffset: 3, startReference: 1_001_001)
        let lemma = LampVerseAnnotation(kind: "word", startOffset: 3, endOffset: 4, lemma: "אָב")
        let gloss = LampVerseAnnotation(kind: "word", startOffset: 4, endOffset: 5, gloss: "father")
        let parsing = LampVerseAnnotation(kind: "word", startOffset: 5, endOffset: 6, morphology: "N")
        let ignored = LampVerseAnnotation(kind: "word", startOffset: 6, endOffset: 7, subKey: "H2A", endReference: 1)
        let verse = Self.verse(annotations: [later, both, tied, lemma, gloss, parsing, ignored])
        for canonical in [false, true] {
            let selected = await study([verse], canonical: canonical)
            let groups = try await selected.groups(translationID: "P") { _, _ in
                Issue.record("A verse without footnotes needs no read")
                return []
            }
            #expect(groups.first?.lexical == [both, lemma, gloss, parsing])
            #expect(groups.first?.scripture == (canonical ? [both, tied, later] : [later, both, tied]))
        }
    }

    @Test func absentAndEmptyVersesGiveNoGroup() async throws {
        let ignored = LampVerseAnnotation(kind: "added", startOffset: 0, endOffset: 1, text: "A")
        let verses = [Self.verse(annotations: [ignored]), Self.verse(19_003_001, notes: true)]
        for reference in [nil, 19_003_000, 19_003_002] {
            let selected = await study(verses, reference: reference)
            let groups = try await selected.groups(translationID: "P") { _, _ in
                Issue.record("No selected footnoted verse")
                return []
            }
            #expect(groups.isEmpty)
        }
        let marked = await study([Self.verse(notes: true)])
        let empty = try await marked.groups(translationID: "P") { _, _ in [] }
        #expect(empty.isEmpty)
        let note = LampVerseFootnote(id: "1", content: "A song")
        let notesOnly = try await marked.groups(translationID: "P") { _, _ in [note] }
        #expect(notesOnly.first?.footnotes == [note])
    }

    @Test func noTranslationStillShowsAnnotations() async throws {
        let gloss = LampVerseAnnotation(kind: "word", startOffset: 0, endOffset: 1, gloss: "a")
        let selected = await study([Self.verse(annotations: [gloss], notes: true)])
        let groups = try await selected.groups(translationID: nil) { _, _ in
            Issue.record("No translation to read")
            return []
        }
        #expect(groups.first?.lexical == [gloss])
    }

    @Test func readFailuresReachTheCaller() async {
        struct ReadError: Error {}
        let selected = await study([Self.verse(notes: true)])
        await #expect(throws: ReadError.self) {
            try await selected.groups(translationID: "P") { _, _ in throw ReadError() }
        }
    }

    @Test func cancellationDuringAReadDiscardsItsResult() async {
        let selected = await study([Self.verse(notes: true)])
        let load = Task {
            try await selected.groups(translationID: "P") { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return [LampVerseFootnote(id: "1", content: "Late")]
            }
        }
        await #expect(throws: CancellationError.self) { try await load.value }
    }

    @Test func storedAnnotationsKeepRangesAndCodePointOffsets() {
        let annotations = LampVerseAnnotation.decode(
            annotationsJSON: #"""
            [{"type":"scripture","start":2,"end":3,"data":{"sv":1001001,"ev":1001003}},
             {"type":"strongs","start":0,"end":2,"data":{"strongs":"H1","subKey":"H1A"}}]
            """#,
            verseText: "אָב"
        )
        #expect(annotations == [
            LampVerseAnnotation(
                kind: "scripture", startOffset: 2, endOffset: 3, text: "ב",
                startReference: 1_001_001, endReference: 1_001_003, textIsStored: false
            ),
            LampVerseAnnotation(
                kind: "strongs", startOffset: 0, endOffset: 2, text: "אָ",
                strongs: "H1", subKey: "H1A", textIsStored: false
            )
        ])
    }
}
