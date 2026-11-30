import Foundation

extension LampVerseApparatus {
    /// A verse's footnotes, their marks and its cross-references from its
    /// stored `footnotes_json`, `footnote_refs_json` and
    /// `cross_references_json` texts, read as the library reads them, for an
    /// app reading a translation the library doesn't open (the phone's own
    /// records). A value that is missing or does not read is none, and so is
    /// any entry in one that does not; nothing traps. Each cross-reference's
    /// passages carry `translationID`, the translation whose numbering they
    /// are in.
    ///
    /// The texts are the columns as stored: a caller reading a database
    /// passes `cross_references_json` only where it is stored as text, as the
    /// library does.
    public static func decode(
        footnotesJSON: String?,
        footnoteRefsJSON: String?,
        crossReferencesJSON: String?,
        verseText: String,
        translationID: String,
        reference: Int
    ) -> LampVerseApparatus {
        LampLibrary.verseApparatus(
            footnotesJSON: footnotesJSON,
            footnoteRefsJSON: footnoteRefsJSON,
            crossReferencesJSON: crossReferencesJSON,
            verseText: verseText,
            translationID: translationID,
            reference: reference
        )
    }
}
