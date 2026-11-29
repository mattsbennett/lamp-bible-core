import Foundation
import Testing
@testable import LampCore

/// A book section's plain words, which agents and the Mac's filter of a
/// book's sections read: as search reads its blocks, not every string the
/// JSON holds.
struct BookSectionTextTests {
    @Test func asectionReadsAsItsDrawnWords() {
        let json = #"""
        [
          {"type": "paragraph", "content": {"text": "Paragraphword"}},
          {"type": "list", "listType": "bullet", "items": [{"content": {"text": "Listword"}}]},
          {"type": "image", "mediaId": "pictureid", "alignment": "center", "caption": "Pictured"},
          {"type": "table", "columnCount": 2, "rows": [{"cells": [
            {"column": 0, "content": {"text": "Cellword"}},
            {"column": 0, "content": {"text": "Hiddencell"}}
          ]}], "legend": [{"label": "g", "title": "Legendword"}]},
          {"type": "figure", "role": "map", "id": "figureid", "children": [], "content": {"text": "Figurewords"}}
        ]
        """#
        let text = LampModuleText.bookSectionText(fromContentJSON: json)
        // A table's legend too, which both apps' book readers draw as its
        // key.
        for word in ["Paragraphword", "Listword", "Pictured", "Cellword", "Legendword", "Figurewords"] {
            #expect(text.contains(word), "\(word): \(text)")
        }
        // Nothing a reader does not draw: a list's kind, a picture's id or
        // alignment, a figure's role or id, a cell the layout hides.
        for absent in ["bullet", "pictureid", "center", "map", "figureid", "Hiddencell"] {
            #expect(!text.contains(absent), "\(absent): \(text)")
        }
        // Paragraphs apart.
        #expect(text.hasPrefix("Paragraphword\n\nListword"), "\(text.debugDescription)")
    }

    /// A malformed block costs no other: read whole where every block
    /// decodes, and one at a time where one does not. Found by Codex.
    @Test func amalformedBlockCostsNoOther() {
        let text = LampModuleText.bookSectionText(fromContentJSON: #"[{"content": {"text": "No type"}}, {"type": "paragraph", "content": {"text": "Kept"}}]"#)
        #expect(text == "Kept", "\(text)")
    }

    /// Content no block of which decodes is read as it was, as the Mac then
    /// shows it.
    @Test func contentThatIsNoBlocksReadsAsBefore() {
        #expect(LampModuleText.bookSectionText(fromContentJSON: #"[{"text": "Loose words"}]"#) == "Loose words")
        #expect(LampModuleText.bookSectionText(fromContentJSON: #""A string""#) == "A string")
        #expect(LampModuleText.bookSectionText(fromContentJSON: nil) == "")
    }
}
