import Foundation

/// A writing's kind, as its writer names it.
///
/// The vocabulary is open. `suggestions` is what the editors offer; a writer
/// who needs a kind that is not there types it, and it is stored, shown,
/// filtered and grouped like any other. The filter lists and the group-by are
/// built from the kinds a library actually holds, so nothing has to be added
/// here for a new kind to work — which is the point, because a closed list
/// cannot hold the kinds real writing comes in.
///
/// A kind is **stored as it was written** and **compared folded**. Those are
/// two jobs and two functions: `canonical(_:)` tidies a kind without taking
/// the writer's capitals off it, so "Q&A" and "ClassDiscussion_1" survive the
/// round trip, while `foldedKey(_:)` is what tells one kind from another, so
/// "Handout" and "handout" never become two. Folding on the way in would be
/// irreversible — capitals cannot be put back once saved — and nobody asked
/// for it. Tags already work this way.
public enum LampWritingCategory {
    /// The kinds the editors offer, in the order they offer them.
    ///
    /// Writing already carrying a kind that is not here keeps it: dropping a
    /// suggestion is not dropping a value.
    public static let suggestions = [
        "devotional", "exhortation", "reflection", "study", "prayer",
    ]

    /// The spelling a kind is stored in: whitespace tidied, and the two kinds
    /// that have one right spelling snapped to it — a suggestion keeps the
    /// spelling it is offered in, and `sermon` reads as the `exhortation` it
    /// was renamed to. Any other kind keeps the writer's own capitals. Blank
    /// is no kind at all rather than an empty one.
    public static func canonical(_ written: String?) -> String? {
        guard let written else { return nil }
        let tidied = written.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !tidied.isEmpty else { return nil }
        if tidied.caseInsensitiveCompare("sermon") == .orderedSame { return "exhortation" }
        return suggestions.first { $0.caseInsensitiveCompare(tidied) == .orderedSame } ?? tidied
    }

    /// What tells one kind from another. Two writings share a kind when their
    /// folded keys match, so a filter, a group-by and a search all agree
    /// whatever case each was typed in.
    public static func foldedKey(_ stored: String?) -> String? {
        canonical(stored)?.lowercased()
    }

    /// The kind as shown: canonical first, so a stored `sermon` reads as
    /// Exhortation on every platform rather than only where a view remembers
    /// to map it, then the first letter raised and **the rest left as typed**.
    /// "handout" shows as "Handout"; "Q&A" and "ClassDiscussion_1" show as
    /// themselves.
    public static func displayName(_ stored: String?) -> String? {
        guard let kind = canonical(stored), let first = kind.first else { return nil }
        return first.uppercased() + kind.dropFirst()
    }

    /// Every kind a library holds, each once, in order.
    ///
    /// This is what a filter lists, and no more: offering a filter for a kind
    /// nobody has written is noise. Each kind is in the spelling
    /// `spellingsHeld` chooses for it.
    ///
    /// Ordered on the folded key, not the spelling: sorting the spellings puts
    /// every capital first, so a list of Handout, Exhortation, Lament, Study
    /// reads as though it were unsorted.
    public static func kindsHeld(_ stored: [String?]) -> [String] {
        spellingsHeld(stored).sorted { $0.key < $1.key }.map(\.value)
    }

    /// The spelling each kind a library holds is shown in, by its folded key.
    ///
    /// Where a library holds two spellings of one kind, the one more of its
    /// writings use: an import of fifteen talks filed "Bible class" is not
    /// retitled by one writing typed "Bible Class". A tie goes to the earlier
    /// in order, which is the one that kept its capital, so the answer never
    /// depends on the order the writings came out of the library. A filter's
    /// chips and a list grouped by kind both name a kind this way, so the two
    /// always agree.
    public static func spellingsHeld(_ stored: [String?]) -> [String: String] {
        mostUsedSpellings(stored.compactMap(canonical), key: foldedKey)
    }

    /// Each name in `names` that `key` folds together, by its key, in the
    /// spelling used most; a tie to the earlier in order. Kinds and series
    /// are both named this way.
    static func mostUsedSpellings(_ names: [String], key: (String) -> String?) -> [String: String] {
        var uses: [String: [String: Int]] = [:]
        for name in names {
            guard let folded = key(name) else { continue }
            uses[folded, default: [:]][name, default: 0] += 1
        }
        return uses.compactMapValues { spellings in
            spellings.min { lhs, rhs in
                lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
            }?.key
        }
    }

    /// The kinds to offer a writer whose library already holds `stored`: every
    /// suggestion, then every other kind they have used, so the list grows
    /// with their writing rather than with releases.
    public static func offered(forLibraryHolding stored: [String?]) -> [String] {
        let suggested = Set(suggestions.compactMap(foldedKey))
        return suggestions + kindsHeld(stored).filter {
            guard let key = foldedKey($0) else { return false }
            return !suggested.contains(key)
        }
    }

    /// The kind to store, given what an editor is showing and what the library
    /// already holds.
    ///
    /// An editor shows a kind the way the rest of the app does — Exhortation,
    /// not exhortation — so what is shown nearly always differs from what is
    /// stored, and writing it back blindly would rename a kind nobody touched.
    /// A Mac editor autosaves every 1.5 seconds, so that is not a rare event:
    /// it is every save of every writing.
    ///
    /// So where what is shown is the held kind, or exactly how that kind is
    /// shown, the library's own spelling stays — a shared module's `sermon` is
    /// not renamed, and a writer's `handout` is not recapitalised for having
    /// been displayed. Anything else is an edit, and the writer's spelling is
    /// tidied and kept.
    ///
    /// The comparison is exact, not folded. Folding looks safer and is not: it
    /// treats a capitals-only correction as no correction, so a writer whose
    /// `q&a` is shown "Q&a" could type "Q&A" and watch it revert, with no way
    /// to fix it but to clear the kind, save, and type it again. Capitals are
    /// the one thing a writer can only ever change deliberately.
    public static func kindToStore(shown: String?, held: String?) -> String? {
        shown == held || shown == displayName(held) ? held : canonical(shown)
    }

    /// The stored values a request for `requested` should match. A library an
    /// older build wrote still holds `sermon`, so a request for an exhortation
    /// asks for both names; case is folded by the comparison itself rather
    /// than here, because the stored spelling is the writer's.
    public static func storedValuesMatching(_ requested: some Collection<String>) -> [String] {
        var wanted: Set<String> = []
        for kind in requested.compactMap(canonical) {
            wanted.insert(kind)
            if kind == "exhortation" { wanted.insert("sermon") }
        }
        return wanted.sorted()
    }
}
