import Foundation

/// What a translation's heading is, as its module JSON's `heading.kind`
/// names it and `headings.kind` stores it.
///
/// - `section`: a translators' section heading, and what a heading with no
///   kind is.
/// - `division`: a major division of a book, such as a book of the Psalms.
/// - `superscription`: a psalm's title, only in the Psalms and only where
///   the source gives titles as headings. One given as verse text stays
///   verse text.
/// - `acrostic`: an acrostic letter, as over each stanza of Psalm 119.
/// - `speaker`: who speaks, as in the Song of Songs.
/// - `note`: an editors' textual note set as a heading.
///
/// A kind this build does not know reads as a section, so a module written
/// by a later Lamp still draws; its name is kept beside it.
public enum LampHeadingKind: String, CaseIterable, Sendable {
    case section, division, superscription, acrostic, speaker, note

    /// The kind a stored or given name reads as: none, and one this build
    /// does not know, read as a section.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .section
    }

    /// What `headings.kind` holds for a given name: NULL for a section or
    /// none, so a module of sections alone writes the rows it wrote before
    /// kinds; any other name as given, a later Lamp's among them.
    static func storedValue(_ given: String?) -> String? {
        given == Self.section.rawValue ? nil : given
    }
}
