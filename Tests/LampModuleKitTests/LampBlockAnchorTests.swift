import Foundation
import Testing
@testable import LampModuleKit

/// The one walk over block ids, for a book's section and a commentary's row
/// alike (step 6, commit 7): where an anchor lands, and ids told apart by
/// their bytes.
struct LampBlockAnchorTests {
    /// A book section as the phone's reader found anchors in it before core
    /// had the walk: a block by its own id, the first of two that share one,
    /// and a figure's child as the figure and which child. The same answers
    /// through the shared walk.
    @Test func aBlockIDFindsItsBlockTheFirstOfTwoAndAFiguresChildItself() throws {
        let blocks = [
            LampBookContentBlock(type: "paragraph", id: "intro"),
            LampBookContentBlock(type: "paragraph"),
            LampBookContentBlock(
                type: "figure", id: "fig1",
                children: [LampBookContentBlock(type: "image", id: "map1"), LampBookContentBlock(type: "paragraph", id: "key")]
            ),
            LampBookContentBlock(type: "heading", id: "intro"),
            LampBookContentBlock(type: "paragraph", id: "end"),
        ]
        #expect(LampBlockAnchor.find("intro", in: blocks) == LampBlockAnchor(block: 0))
        #expect(LampBlockAnchor.find("fig1", in: blocks) == LampBlockAnchor(block: 2))
        #expect(LampBlockAnchor.find("map1", in: blocks) == LampBlockAnchor(block: 2, child: 0))
        #expect(LampBlockAnchor.find("key", in: blocks) == LampBlockAnchor(block: 2, child: 1))
        #expect(LampBlockAnchor.find("end", in: blocks) == LampBlockAnchor(block: 4))
        #expect(LampBlockAnchor.find("missing", in: blocks) == nil)
        // Every id, in reading order, the one given twice listed twice.
        #expect(LampBlockAnchor.ids(in: blocks).map(\.id) == ["intro", "fig1", "map1", "key", "intro", "end"])

        // A section read from JSON, as a book stores it: a child of a block
        // that is not a figure is never read, so never found.
        let stored = #"""
        [{"type": "paragraph", "id": "p", "content": {"text": "a"}},
         {"type": "table", "children": [{"type": "paragraph", "id": "inner", "content": {"text": "b"}}]},
         {"type": "figure", "id": "f", "children": [{"type": "paragraph", "id": "c", "content": {"text": "c"}}]}]
        """#
        let read = LampPortableBookJSON.decodeArray(stored, as: LampBookContentBlock.self).items
        #expect(LampBlockAnchor.find("c", in: read) == LampBlockAnchor(block: 2, child: 0))
        #expect(LampBlockAnchor.find("inner", in: read) == nil)
    }

    /// `café` composed and decomposed are two ids, as SQLite and the stored
    /// JSON hold them, though Swift's `String` takes them for one.
    @Test func idsInTwoUnicodeFormsAreTwoIDs() {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        #expect(composed == decomposed, "Swift's String no longer equates the two forms")
        let blocks = [
            LampBookContentBlock(type: "paragraph", id: composed),
            LampBookContentBlock(type: "figure", children: [LampBookContentBlock(type: "image", id: decomposed)]),
        ]
        #expect(LampBlockAnchor.find(composed, in: blocks) == LampBlockAnchor(block: 0))
        #expect(LampBlockAnchor.find(decomposed, in: blocks) == LampBlockAnchor(block: 1, child: 0))

        #expect(LampExactID(composed) != LampExactID(decomposed))
        #expect(Set([LampExactID(composed), LampExactID(decomposed)]).count == 2)
        #expect(LampExactID.same(composed, composed) && !LampExactID.same(composed, decomposed))
        // Ordered as SQLite's BINARY collation orders them: by bytes, so
        // `e` (0x65) before `é` (0xC3 0xA9).
        #expect(LampExactID(decomposed) < LampExactID(composed))
    }
}
