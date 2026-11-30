import Foundation
import Testing
@testable import LampModuleKit

/// A commentary's `crossref` and `cross-reference` annotations, read by the
/// resolver exactly as `scripture`: the same passage, `bookScripture`,
/// target and citations. A translation's note keeps its own five types.
struct LampBookCrossReferenceTests {
    private func text(_ type: String) throws -> LampBookAnnotatedText {
        let json = #"""
        {"text": "See John 3:16 and more", "annotations": [{"type": "\#(type)", "start": 4, "end": 13,
          "data": {"sv": 43003016, "ev": 43003017, "target": {"kind": "commentary", "sv": 43003016}}}]}
        """#
        return try JSONDecoder().decode(LampBookAnnotatedText.self, from: Data(json.utf8))
    }

    @Test func eachSpellingOfACrossReferenceResolvesAsScripture() throws {
        let scripture = LampBookTextResolver.resolve(try text("scripture"), footnoteNumbers: [:], containingKind: "commentary")
        #expect(scripture.runs.contains { $0.bookScripture == LampBookPassage(start: 43_003_016, end: 43_003_017) && $0.bookScriptureTarget != nil })
        for type in ["crossref", "cross-reference"] {
            let content = try text(type)
            #expect(LampBookTextResolver.resolve(content, footnoteNumbers: [:], containingKind: "commentary") == scripture, "\(type)")
            #expect(LampBookTextResolver.drawnCitations(in: content) == [.passages([LampBookPassage(start: 43_003_016, end: 43_003_017)])], "\(type)")
        }
    }

    /// A translation's note draws only its five types: `narrowed` drops a
    /// cross-reference before the resolver sees it, so it draws plain.
    @Test func aTranslationNoteStillDrawsACrossReferencePlain() throws {
        for type in ["crossref", "cross-reference"] {
            let content = try text(type)
            #expect(LampTranslationNoteText.narrowed(content).annotations.isEmpty, "\(type)")
            let drawn = LampTranslationNoteText.resolve(content)
            #expect(!drawn.runs.contains { $0.bookScripture != nil }, "\(type)")
            #expect(drawn == LampTranslationNoteText.resolve(LampBookAnnotatedText(text: content.text)), "\(type)")
        }
    }

    /// The projection, and the older readers' copy made from it, keep a
    /// cross-reference as written; resolving the projection draws its
    /// passage.
    @Test func theProjectionKeepsACrossReferenceAsWritten() throws {
        let json = #"""
        [{"type": "paragraph", "content": {"text": "See John 3:16", "annotations": [{"type": "crossref", "start": 4, "end": 13, "data": {"sv": 43003016}}]}}]
        """#
        let blocks = try JSONDecoder().decode([LampBookContentBlock].self, from: Data(json.utf8))
        let projection = LampBookDrawnText.projection(of: blocks, figures: .asParts)
        #expect(projection.annotations.map { "\($0.type) \($0.start) \($0.end)" } == ["crossref 4 13"])
        let older = LampCommentaryBlocks.olderReadersCopy(of: projection)
        #expect(((older["annotations"] as? [[String: Any]]) ?? []).map { $0["type"] as? String } == ["crossref"])
        #expect(LampBookTextResolver.resolve(projection, footnoteNumbers: [:]).runs.contains { $0.bookScripture == LampBookPassage(start: 43_003_016) })
    }
}
