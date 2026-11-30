import Foundation
import Testing
@testable import LampModuleKit

/// `LampJSONNumber.wholeNumber`, the one exact reading of a whole number,
/// held at each reader that kept its own rounded copy until record 0090's
/// follow-up: a verse's poetry lines, a commentary's annotations as the
/// compiler judges them, and a commentary series' book numbers. Each copy
/// read 1.000000000000000001, which `JSONSerialization` keeps as an exact
/// decimal, as 1.
struct LampJSONNumberTests {
    /// 1.000000000000000001 as `JSONSerialization` reads it from a module
    /// file, and as a decimal made by hand.
    private static func nearlyOne() throws -> [Any] {
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data("[1.000000000000000001]".utf8)) as? [Any])
        return [parsed[0], NSDecimalNumber(string: "1.000000000000000001")]
    }

    private static func line(offset: Any) -> Any {
        [["offset": offset, "indent": 1] as [String: Any]]
    }

    @Test func aPoetryLineOffsetIsWholeOnlyExactly() throws {
        for value in try Self.nearlyOne() {
            #expect(LampVerseLines.lines(fromJSON: Self.line(offset: value)) == nil)
        }
        #expect(LampVerseLines.lines(fromJSON: Self.line(offset: NSNumber(value: 2.0)))?.first?.offset == 2)
        #expect(LampVerseLines.lines(fromJSON: Self.line(offset: NSDecimalNumber(string: "3")))?.first?.offset == 3)
    }

    /// A commentary's older-reader text is judged as the phone reads it,
    /// which takes 1.000000000000000001 as 1: refused only where the phone
    /// cannot read it (record 0090), so it is no new compile error. Made
    /// exact, it was refused.
    @Test func aCommentaryAnnotationOffsetIsReadAsThePhoneReadsIt() throws {
        func bold(start: Any) -> [String: Any] { ["type": "bold", "start": start, "end": 5] }
        for value in try Self.nearlyOne() {
            #expect(LampJSONNumber.phoneInteger(value) == 1)
            #expect(LampCommentaryBlocks.phoneReads(bold(start: value)))
        }
        #expect(LampCommentaryBlocks.phoneReads(bold(start: NSNumber(value: 2.0))))
        #expect(LampCommentaryBlocks.phoneReads(bold(start: NSDecimalNumber(string: "3"))))
        #expect(!LampCommentaryBlocks.phoneReads(bold(start: NSNumber(value: 1.5))))
        #expect(LampJSONNumber.phoneInteger(NSNumber(value: true)) == nil)
    }

    /// A note span in a label a source-tracked entry trims, ending at
    /// 1.000000000000000001: the trim reads it as 1 and drops it, so the
    /// check that tells the loss reads it the same way. Read exactly there,
    /// the loss went untold. Found by Codex.
    @Test func aNoteSpanInATrimmedLabelIsToldAsTheTrimReadsIt() throws {
        let chapters = #"""
        [{"chapter": 1, "pericopae": [{"id": "p", "sv": 43001001, "content": [{"type": "commentary", "source": {}, "displayPrefixLength": 2,
          "content": {"text": "1 see", "annotations": [{"type": "footnote", "start": 0, "end": 1.000000000000000001, "data": {"footnoteId": "n"}}]}}]}]}]
        """#
        let footnotes = #"[{"id": "n", "content": {"text": "A note"}}]"#
        var builder = CommentaryUnitBuilder(
            moduleID: "M", bookNumber: 43,
            footnotes: try #require(try JSONSerialization.jsonObject(with: Data(footnotes.utf8)) as? [Any]),
            sourceOrdered: true, rich: true
        )
        try builder.append(chapters: try #require(try JSONSerialization.jsonObject(with: Data(chapters.utf8)) as? [Any]))
        #expect(builder.issues.contains { $0.severity == .error && $0.message.contains("within the label to be trimmed") }, "\(builder.issues)")
    }

    @Test func aCommentaryWithAnOffsetThePhoneReadsCompiles() throws {
        let volume = #"""
        {"meta": {"schemaVersion": "2.3", "id": "W", "type": "commentary", "seriesAbbrev": "W", "seriesFull": "Whole", "title": "Whole"},
         "book": "John", "bookNumber": 43,
         "chapters": [{"chapter": 1, "verses": [{"sv": 43001001, "commentary": {
           "text": "In the beginning", "annotations": [{"type": "bold", "start": 1.000000000000000001, "end": 6}],
           "footnote_refs": [{"id": "n1", "offset": 2.000000000000000001}]}}]}],
         "footnotes": [{"id": "n1", "content": {"text": "A note"}}]}
        """#
        let root = try #require(try JSONSerialization.jsonObject(with: Data(volume.utf8)) as? [String: Any])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("whole-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        // Built: the older-reader checks read the offset as the phone does.
        // (The schema validator's own "Expected integer" for it predates
        // this, and is recorded in 0090's follow-ups.)
        _ = try LampModuleCompiler().compileCommentary(root: root, databaseURL: url, moduleID: "W")
    }

    @Test func aSeriesBookNumberIsWholeOnlyExactly() throws {
        for value in try Self.nearlyOne() {
            #expect(LampModuleCompiler.bookNumber(value) == nil)
        }
        #expect(LampModuleCompiler.bookNumber(NSNumber(value: 2.0)) == 2)
        #expect(LampModuleCompiler.bookNumber(NSDecimalNumber(string: "3")) == 3)
    }
}
