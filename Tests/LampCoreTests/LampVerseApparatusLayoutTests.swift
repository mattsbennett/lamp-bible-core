import Foundation
import LampCore
import LampModuleKit
import Testing

/// A verse's apparatus laid out with its lines: each mark's index is into
/// the apparatus's footnote markers or its cross-references.
struct LampVerseApparatusLayoutTests {
    @Test func anapparatussMarkersArePlacedByIndex() {
        let text = "Why do the nations rage and the peoples plot in vain?"
        let apparatus = LampVerseApparatus(
            translationID: "TST", reference: 19_002_001,
            footnotes: [LampVerseFootnote(id: "1", content: "Or tumult"), LampVerseFootnote(id: "2", content: "Or murmur")],
            footnoteReferences: [
                LampVerseFootnoteReference(footnoteID: "2", offset: 53),
                LampVerseFootnoteReference(footnoteID: "1", offset: 23),
            ],
            crossReferences: [
                LampVerseCrossReference(offset: 24, references: [], text: "Acts 4:25"),
                LampVerseCrossReference(label: "b", offset: 53, references: [
                    LampTranslationPassage(translationID: "TST", startReference: 44_004_026),
                ]),
            ]
        )
        let runs = LampVerseLayout.runs(
            LampVerseOffsets(text), lines: [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 24, indent: 2)],
            indent: 1, stanzaBreak: false, apparatus: apparatus
        )
        #expect(runs.map(\.marks) == [
            [.init(kind: .footnote, index: 1, offset: 23), .init(kind: .crossReference, index: 0, offset: 23)],
            [.init(kind: .footnote, index: 0, offset: 53), .init(kind: .crossReference, index: 1, offset: 53)],
        ])
        let none = LampVerseLayout.runs(LampVerseOffsets(text), lines: nil, indent: 0, stanzaBreak: false, apparatus: nil)
        #expect(none.map(\.marks) == [[]])
    }
}
