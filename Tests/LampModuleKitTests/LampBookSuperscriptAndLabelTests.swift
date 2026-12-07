import Foundation
import Testing
@testable import LampModuleKit

/// A block text's `superscript` and a list item's printed `label`, which an
/// article dictionary's source carries (`Documentation/LexiconArticlesPlan.md`,
/// C2): read, resolved, admitted by the book's schema and a commentary's
/// copy of it, and left out by a reader that predates them.
struct LampBookSuperscriptAndLabelTests {
    @Test func aSuperscriptIsResolvedOverItsWordsAlone() {
        let content = LampBookAnnotatedText(text: "Josephus Ant. 18.3", annotations: [
            LampBookAnnotation(type: "superscript", start: 16, end: 18),
            LampBookAnnotation(type: "smallcaps", start: 9, end: 12),
        ])
        let resolved = LampBookTextResolver.resolve(content, footnoteNumbers: [:])
        let raised = resolved.runs.compactMap { run in
            run.bookSuperscript == true ? String(resolved[run.range].characters) : nil
        }
        #expect(raised == [".3"])
        #expect(String(resolved.characters) == "Josephus Ant. 18.3")
        // Its own attribute, beside the others, not one of their styles.
        let small = resolved.runs.compactMap { run in run.bookSmallCaps == true ? String(resolved[run.range].characters) : nil }
        #expect(small == ["Ant"])
        #expect(resolved.runs.allSatisfy { $0.inlinePresentationIntent == nil })
    }

    @Test func aListItemKeepsItsPrintedLabel() throws {
        let json = #"""
        [{"content": {"text": "Temple and cult"}, "label": "1.2.",
          "children": [{"content": {"text": "Priests"}, "label": "(a)"}, {"content": {"text": "Levites"}}]},
         {"content": {"text": "Synagogue"}, "label": ""}]
        """#
        let items = try JSONDecoder().decode([LampBookListItem].self, from: Data(json.utf8))
        #expect(items.map(\.label) == ["1.2.", nil])
        #expect(items[0].children.map(\.label) == ["(a)", nil])
        // Written back as read; with none, no key at all, as before.
        let written = try JSONEncoder().encode(items)
        #expect(try JSONDecoder().decode([LampBookListItem].self, from: written) == items)
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(LampBookListItem(content: LampBookAnnotatedText(text: "x")))) as? [String: Any]
        #expect(plain?["label"] == nil)
        // Made with an empty one, none, which the schema would refuse written.
        #expect(LampBookListItem(content: LampBookAnnotatedText(text: "x"), label: "").label == nil)
    }

    /// A book's list item took any key before labels: one given as a
    /// number is passed over, not the list, and named as unread.
    @Test func aLabelNotGivenAsWordsLosesNothingElse() throws {
        let raw: [String: Any] = ["type": "list", "items": [
            ["content": ["text": "One"], "label": 1], ["content": ["text": "Two"]],
        ]]
        let block = try JSONDecoder().decode(LampBookContentBlock.self, from: JSONSerialization.data(withJSONObject: raw))
        #expect(block.items.map(\.content.text) == ["One", "Two"])
        #expect(block.items.map(\.label) == [nil, nil])
        #expect(LampBookUnread.paths(inBlock: raw) == ["/items/0/label"])
    }

    @Test func theBookSchemaAdmitsBothAndAnEmptyLabelNot() throws {
        let url = SchemaFilesTests.schemasURL.appendingPathComponent("book_schema.json")
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let evaluator = DraftSevenEvaluator(root: schema)
        let item: [String: Any] = ["$ref": "#/definitions/listItem"]
        let annotation: [String: Any] = ["$ref": "#/definitions/annotation"]
        #expect(try evaluator.validates(["content": ["text": "a"], "label": "1.2."], against: item))
        #expect(try !evaluator.validates(["content": ["text": "a"], "label": ""], against: item))
        #expect(try !evaluator.validates(["content": ["text": "a"], "label": 2], against: item))
        #expect(try evaluator.validates(["type": "superscript", "start": 0, "end": 1], against: annotation))
        #expect(try !evaluator.validates(["type": "subscript", "start": 0, "end": 1], against: annotation))
    }

    /// A 2.3 commentary's blocks are the book's, closed: both are admitted
    /// there too, by the body check as by its schema, in a unit, whose
    /// texts an older reader copies, and in front matter, which it does not.
    /// The superscript is left out of the older reader's copy.
    @Test(arguments: [true, false]) func aCommentarysBlocksTakeBoth(olderReaders: Bool) throws {
        let blocks: [Any] = [
            ["type": "paragraph", "content": ["text": "ad 70", "annotations": [["type": "superscript", "start": 0, "end": 2]]]],
            ["type": "list", "listType": "numbered", "items": [["content": ["text": "One"], "label": "1.2."]]],
        ]
        var ids = Set<String>()
        var issues: [ModuleValidationIssue] = []
        let body = LampCommentaryBlocks.body(blocks, path: "/b", blockIDs: &ids, issues: &issues, olderReaders: olderReaders)
        #expect(body != nil)
        #expect(!issues.contains { $0.severity == .error }, "\(issues)")
        if olderReaders {
            let copy = try #require(body?.legacy)
            #expect(!"\(copy)".contains("superscript"), "\(copy)")
            #expect("\(copy)".contains("ad 70"), "\(copy)")
        }
        ids = []
        var refused: [ModuleValidationIssue] = []
        _ = LampCommentaryBlocks.body(
            [["type": "paragraph", "content": ["text": "x", "annotations": [["type": "subscript", "start": 0, "end": 1]]]]],
            path: "/b", blockIDs: &ids, issues: &refused, olderReaders: olderReaders
        )
        #expect(refused.contains { $0.severity == .error })
    }

    /// Every type a block text may hold, a unit's plain text may too: a
    /// unit's block texts are checked as plain ones before the older
    /// reader's copy is made.
    @Test func everyBlockTypeIsAPlainOne() {
        #expect(LampCommentaryBlocks.blockAnnotationTypes.isSubset(of: LampCommentaryBlocks.plainAnnotationTypes))
    }

    /// A reader from before C2 read neither: the label was an unknown key,
    /// the superscript a type it skips. Neither fails the item or the text.
    @Test func anOlderReaderReadsTheWordsAlone() throws {
        struct OlderItem: Decodable {
            let content: LampBookAnnotatedText
            let children: [OlderItem]?
        }
        let item = try JSONDecoder().decode(OlderItem.self, from: Data(#"{"content": {"text": "Priests"}, "label": "(a)"}"#.utf8))
        #expect(item.content.text == "Priests")
    }
}
