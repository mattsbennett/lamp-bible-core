import Foundation
import LampModuleKit

extension LampVerseLayout {
    /// A verse's runs with its apparatus's markers placed in them: each
    /// mark's `index` is into `apparatus.footnoteReferences` for a footnote
    /// and `apparatus.crossReferences` for a cross-reference. A verse with
    /// no apparatus has no marks.
    public static func runs(
        _ offsets: LampVerseOffsets, lines: [LampVerseLine]?, indent: Int, stanzaBreak: Bool,
        apparatus: LampVerseApparatus?
    ) -> [Run] {
        runs(
            offsets, lines: lines, indent: indent, stanzaBreak: stanzaBreak,
            footnoteOffsets: apparatus?.footnoteReferences.map(\.offset) ?? [],
            crossReferenceOffsets: apparatus?.crossReferences.map(\.offset) ?? []
        )
    }
}
