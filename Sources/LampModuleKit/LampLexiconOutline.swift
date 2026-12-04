import Foundation

/// A lexicon's sense outline as both its builder and its reader bound it,
/// so the two agree on what a lexicon may hold.
public enum LampLexiconOutline {
    /// How many levels deep a sense outline goes: a 3.0 lexicon deeper is
    /// refused when it is built, and the reader, which reads every version
    /// alike, reads no deeper, so no file makes it recurse without end.
    public static let deepestLevel = 8
}
