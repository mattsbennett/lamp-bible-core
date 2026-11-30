import Foundation
import LampCore
import LampModuleKit
import Testing

/// A translation's footnotes as `LampLibrary` reads them, given as plain
/// words or as annotated text (`LampTranslationNoteText`): `content` the
/// note's words, as a reader that draws no styles (the Mac's `Text(content)`)
/// always showed them, and the annotated text beside it, resolved by the
/// resolver a book's text is.
struct LampTranslationNoteReaderTests {
    /// Verse 1's second note is "Gk. lógos; the LORD, as Gen. 1:1; see the
    /// introduction", its ó an o and a combining acute, so each span after
    /// it is one code point further on than in Characters; verse 2's note
    /// links to a book section by a target that names none.
    private static let source = #"""
        {
          "meta": {
            "schemaVersion": "1.0", "id": "NOTE", "type": "translation",
            "name": "Notes", "abbreviation": "NTE", "language": "en"
          },
          "books": [{
            "id": "John", "name": "John", "number": 43, "testament": "NT",
            "chapters": [{
              "chapter": 1,
              "verses": [
                {"v": 1, "ref": 43001001,
                 "content": {"text": "In the beginning was the Word", "footnote_refs": [{"id": "f1", "offset": 29}, {"id": "f2", "offset": 29}]},
                 "footnotes": [
                   {"id": "f1", "content": "Or the Logos"},
                   {"id": "f2", "type": "explanation", "content": {
                     "text": "Gk. lógos; the LORD, as Gen. 1:1; see the introduction",
                     "annotations": [
                       {"type": "bold", "start": 0, "end": 3},
                       {"type": "italic", "start": 4, "end": 10},
                       {"type": "smallcaps", "start": 17, "end": 20},
                       {"type": "scripture", "start": 25, "end": 33, "data": {"sv": 1001001}},
                       {"type": "link", "start": 43, "end": 55, "data": {"target": {"kind": "book", "module": "STUDY", "section": "intro"}}},
                       {"type": "page", "start": 0, "end": 1, "data": {"pageNum": "4"}}
                     ]}}
                 ]},
                {"v": 2, "ref": 43001002,
                 "content": {"text": "He was in the beginning", "footnote_refs": [{"id": "f3", "offset": 6}]},
                 "footnotes": [{"id": "f3", "content": {"text": "See the notes", "annotations": [
                   {"type": "link", "start": 4, "end": 13, "data": {"target": {"kind": "book", "module": "STUDY", "sv": 1001001, "section": "intro"}}}
                 ]}}]}
              ]
            }]
          }]
        }
        """#

    private static let noteWords = "Gk. lo\u{301}gos; the LORD, as Gen. 1:1; see the introduction"

    @Test func anAnnotatedNoteReadsBackResolvedWithEachType() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-notes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let moduleURL = folder.appendingPathComponent("NOTE.lamp")
        let compiled = try LampModuleCompiler().compile(
            data: Data(Self.source.utf8), sourceFilename: "NOTE.json", destinationURL: moduleURL
        )
        // Told of the type a note does not draw, and the link that opens
        // nothing; built.
        let notes = "/books/0/chapters/0/verses"
        #expect(compiled.warnings.map(\.path).sorted() == [
            "\(notes)/0/footnotes/1/content/annotations/5/type",
            "\(notes)/1/footnotes/0/content/annotations/0/data/target",
        ])
        let library = LampLibrary(rootURL: folder.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)

        let study = try #require(try await library.verseStudyData(moduleID: "NOTE", reference: 43_001_001))
        #expect(study.footnotes.map(\.id) == ["f1", "f2"])
        // The plain words, for a reader that draws no styles.
        #expect(study.footnotes.map(\.content) == ["Or the Logos", Self.noteWords])
        #expect(study.footnotes.map(\.kind) == [nil, "explanation"])

        let plain = study.footnotes[0]
        #expect(plain.annotatedContent == nil)
        #expect(plain.resolvedContent == AttributedString("Or the Logos"))

        let annotated = try #require(study.footnotes[1].annotatedContent)
        #expect(annotated.text == Self.noteWords)
        // The page is no type a note draws, and is left out.
        #expect(annotated.annotations.map(\.type) == ["bold", "italic", "smallcaps", "scripture", "link"])
        let resolved = study.footnotes[1].resolvedContent
        #expect(String(resolved.characters) == Self.noteWords)

        var drawn: [String: [String]] = [:]
        for run in resolved.runs {
            let words = String(resolved[run.range].characters)
            if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true { drawn["bold", default: []].append(words) }
            if run.inlinePresentationIntent?.contains(.emphasized) == true { drawn["italic", default: []].append(words) }
            if run.bookSmallCaps == true { drawn["smallcaps", default: []].append(words) }
            if let passage = run.bookScripture {
                #expect(passage == LampBookPassage(start: 1_001_001))
                #expect(run.bookScriptureTarget == nil)
                drawn["scripture", default: []].append(words)
            }
            if let target = run.bookLinkTarget {
                #expect(target == LampLinkTarget(kind: "book", module: "STUDY", section: "intro"))
                #expect(target.destination(in: LampTranslationNoteText.containingKind) == .bookSection(section: "intro", anchor: nil))
                #expect(run.link == nil)
                drawn["link", default: []].append(words)
            }
            #expect(run.bookPage == nil)
        }
        #expect(drawn == [
            "bold": ["Gk."],
            "italic": ["lo\u{301}gos"],
            "smallcaps": ["ORD"],
            "scripture": ["Gen. 1:1"],
            "link": ["introduction"],
        ])

        // A link naming no place is drawn as plain words.
        let dead = try #require(try await library.verseStudyData(moduleID: "NOTE", reference: 43_001_002)?.footnotes.first)
        #expect(dead.content == "See the notes")
        #expect(dead.annotatedContent?.annotations.count == 1)
        #expect(dead.resolvedContent.runs.allSatisfy { $0.bookLinkTarget == nil && $0.link == nil })
        #expect(String(dead.resolvedContent.characters) == "See the notes")

        // The chapter read is the per-verse reads.
        let apparatus = try await library.chapterApparatus(moduleID: "NOTE", bookNumber: 43, chapterNumber: 1)
        #expect(apparatus.map(\.footnotes) == [study.footnotes, [dead]])
    }

    /// A note made in code, from annotated text decoded any way, keeps only
    /// what a note draws: no marker, page or footnote span. Found by Codex.
    @Test func aNoteMadeInCodeKeepsOnlyWhatANoteDraws() {
        let decoded = LampBookAnnotatedText(text: "Or the Word", annotations: [
            LampBookAnnotation(type: "italic", start: 0, end: 2),
            LampBookAnnotation(type: "page", start: 3, end: 3, data: LampBookAnnotationData(pageNumber: "4")),
            LampBookAnnotation(type: "footnote", start: 3, end: 6, data: LampBookAnnotationData(footnoteID: "n1")),
        ], footnoteReferences: [LampBookFootnoteReference(id: "n1", offset: 2)])
        let note = LampVerseFootnote(id: "f1", content: "Or the Word", annotatedContent: decoded)
        #expect(note.annotatedContent == LampBookAnnotatedText(
            text: "Or the Word", annotations: [LampBookAnnotation(type: "italic", start: 0, end: 2)]
        ))
        #expect(String(note.resolvedContent.characters) == "Or the Word")
        #expect(note.resolvedContent.runs.allSatisfy { $0.bookFootnote == nil && $0.bookPage == nil })
    }
}
