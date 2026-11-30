import Foundation

/// A scheme for numbering the Bible's verses, and how it differs from the
/// numbering of the original-language texts, which every scheme is mapped
/// through.
///
/// The schemes are Paratext's standard ones, as SIL publishes them: English,
/// the original languages, the Septuagint, the Vulgate, and the Russian
/// canonical and Orthodox numberings. Lamp's own references, which its
/// commentaries, notes and cross-references are keyed to, are in the English
/// scheme.
///
/// References are Lamp's BBCCCVVV integers. A psalm's title, which some
/// schemes number as a verse and others don't, is verse 0.
public struct LampVersification: Sendable {
    public enum Scheme: String, CaseIterable, Sendable {
        case english = "eng"
        case original = "org"
        case septuagint = "lxx"
        case vulgate = "vul"
        case russianCanonical = "rsc"
        case russianOrthodox = "rso"

        /// The scheme a module's `versification` field names, in Paratext's
        /// codes or the names module sources use. An empty field, "standard"
        /// and "kjv" are the English scheme, which is what Lamp has always
        /// read every translation as.
        public init?(moduleValue: String?) {
            let value = (moduleValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch value {
            case "", "standard", "kjv", "english", "eng", "rsv", "nrsv":
                self = .english
            case "org", "original", "hebrew", "bhs", "masoretic", "greek":
                self = .original
            case "lxx", "septuagint":
                self = .septuagint
            case "vul", "vulg", "vulgate", "catholic":
                self = .vulgate
            case "rsc", "russian", "synodal", "russiancanonical":
                self = .russianCanonical
            case "rso", "russianorthodox", "orthodox":
                self = .russianOrthodox
            default:
                return nil
            }
        }
    }

    public let scheme: Scheme
    /// The highest verse of each chapter, by book number and then chapter.
    /// A translation's departures raise it to the highest verse they name.
    public let verseCounts: [Int: [Int: Int]]
    /// Verses this scheme leaves out although their chapter runs past them:
    /// the file's `-GEN 35:21` lines, all of them the Septuagint's. An
    /// omission wins over a mapping line that names the verse, as
    /// `EZR 13:1-32 = NEH 3:1-32` names verses the Septuagint omits.
    private let omitted: Set<Int>
    /// What this numbering is, once its departures are applied: its
    /// mappings in order, its chapters and its omissions. Two numberings of
    /// one scheme with the same are the same numbering, however their lines
    /// were given: one call or two can leave different mappings.
    private let numbering: Numbering

    /// `numbering`'s parts, hashed once when built, and shared by every copy
    /// of the struct, so a standard scheme is the same as itself at a glance.
    private final class Numbering: Sendable {
        let pairs: [Int]
        let verseCounts: [Int: [Int: Int]]
        let omitted: Set<Int>
        let hash: Int

        init(pairs: [(verse: Int, original: Int)], verseCounts: [Int: [Int: Int]], omitted: Set<Int>) {
            self.pairs = pairs.flatMap { [$0.verse, $0.original] }
            self.verseCounts = verseCounts
            self.omitted = omitted
            var hasher = Hasher()
            hasher.combine(self.pairs)
            hasher.combine(verseCounts)
            hasher.combine(omitted)
            hash = hasher.finalize()
        }

        func isSame(as other: Numbering) -> Bool {
            self === other || (hash == other.hash && pairs == other.pairs
                && verseCounts == other.verseCounts && omitted == other.omitted)
        }
    }
    /// Every mapping, in the order that decides between two for one verse:
    /// a translation's own departures first, then the scheme's lines as the
    /// file lists them.
    private let pairs: [(verse: Int, original: Int)]
    /// A verse in this scheme, by the original-language verse it is. Verses
    /// not listed are numbered as the original numbers them.
    private let toOriginal: [Int: Int]
    /// The verse in this scheme an original-language verse is, where this
    /// scheme numbers it differently. Built from every line rather than from
    /// `toOriginal`: a scheme can map one verse to two originals, as the
    /// Vulgate's Psalm 9:22 is both the original 10:0 and 10:1, and each of
    /// them still has to find its way back.
    private let fromOriginal: [Int: Int]
    /// Every original-language verse a verse in this scheme answers to, in
    /// the order the scheme's lines give them. One verse can answer to two:
    /// the English scheme numbers a psalm's whole title verse 0, and its
    /// own file says so — "many of the subscripts that are part of verses
    /// 1,2 in the original text end up as verse #0 in English translations".
    private let toOriginals: [Int: [Int]]
    /// Every verse in this scheme an original-language verse answers to.
    private let fromOriginals: [Int: [Int]]

    /// One of the standard schemes.
    public static func standard(_ scheme: Scheme) -> LampVersification {
        standards[scheme]!
    }

    private static let standards: [Scheme: LampVersification] = Dictionary(
        uniqueKeysWithValues: Scheme.allCases.map { scheme in
            (scheme, parse(LampVersificationData.schemes[scheme.rawValue] ?? "", as: scheme))
        }
    )

    /// This scheme with a translation's own departures from it, written as
    /// the scheme's mapping lines are, from this numbering to the original's:
    /// `ROM 14:24-26 = ROM 16:25-27` for a translation that ends Romans 14
    /// with the doxology the English scheme numbers 16:25–27.
    public func departing(by lines: [String]) -> LampVersification {
        let own = Self.mappings(in: lines.joined(separator: "\n"), books: Self.bookNumbers(in: scheme))
        // A translation's own lines **replace** the scheme's for any verse
        // they name, on either side. Prepending alone used to be enough,
        // because the lookups kept the first pair for a verse and dropped
        // the rest; `counterparts` keeps them all, so the scheme's line for
        // the same verse would stand beside the departure and the verse
        // would answer to both. A text whose Jonah 2:1 is the English 1:17
        // would have answered to the original 2:1 *and* 2:2.
        let named = Set(own.map(\.verse))
        let namedOriginals = Set(own.map(\.original))
        let kept = pairs.filter { !named.contains($0.verse) && !namedOriginals.contains($0.original) }
        // A verse the lines name is one this text has: the WEB's Romans 14
        // runs to 26, past the English scheme's 23.
        var counts = verseCounts
        for verse in named where verse % 1_000 > 0 {
            let book = verse / 1_000_000, chapter = verse / 1_000 % 1_000
            counts[book, default: [:]][chapter] = max(counts[book]?[chapter] ?? 0, verse % 1_000)
        }
        return LampVersification(
            scheme: scheme, verseCounts: counts, omitted: omitted.subtracting(named), pairs: own + kept
        )
    }

    /// The original-language verse `reference` in this scheme is.
    public func original(of reference: Int) -> Int {
        toOriginal[reference] ?? reference
    }

    /// The verse in this scheme that an original-language verse is, or nil
    /// where this scheme has no verse for it: its number here means another.
    public func reference(forOriginal original: Int) -> Int? {
        if let mapped = fromOriginal[original] { return mapped }
        return toOriginal[original] == nil ? original : nil
    }

    /// Whether `verse` is a verse of this scheme.
    ///
    /// - Verses 1 to its chapter's last are, but for those the scheme omits.
    /// - A verse 0 is only where a line of this scheme gives it an original
    ///   verse the original numbers: the English Psalm 51:0 is the
    ///   original's 51:1 and 51:2, but the Septuagint's 50:0 is the
    ///   original's 51:0, which is no verse, so the Septuagint has none.
    public func has(_ verse: Int) -> Bool {
        guard let last = lastVerse(ofChapterOf: verse) else { return false }
        let number = verse % 1_000
        guard number > 0 else {
            let original = Self.standard(.original)
            return (toOriginals[verse] ?? []).contains { $0 % 1_000 > 0 && original.has($0) }
        }
        return number <= last && !omitted.contains(verse)
    }

    /// The verses of this scheme from `first` through `last`, in reading
    /// order, across chapters and books: only those it `has`.
    public func verses(from first: Int, through last: Int) -> [Int] {
        guard first <= last else { return [] }
        var found: [Int] = []
        let firstBook = first / 1_000_000, lastBook = last / 1_000_000
        // Only the books this scheme holds, never every number between the
        // two: a malformed end (an old commentary row's `ev` read as any
        // integer) would otherwise walk billions of book ids. Found by Codex.
        for book in verseCounts.keys.sorted() where book >= firstBook && book <= lastBook {
            guard let chapters = verseCounts[book], let lastChapter = chapters.keys.max() else { continue }
            let from = book == firstBook ? first / 1_000 % 1_000 : 0
            let through = book == lastBook ? min(last / 1_000 % 1_000, lastChapter) : lastChapter
            guard from <= through else { continue }
            for chapter in from...through {
                guard let final = chapters[chapter] else { continue }
                let base = book * 1_000_000 + chapter * 1_000
                let low = max(base, first), high = min(base + final, last)
                guard low <= high else { continue }
                for verse in low...high where has(verse) {
                    found.append(verse)
                }
            }
        }
        return found
    }

    /// What a verse is, in terms every scheme can look up: the original
    /// verses it is, or, for a verse the original doesn't number, the verse
    /// itself in its own scheme alone.
    ///
    /// An original verse can be in a book Lamp doesn't number, as the
    /// Septuagint and the Russian Orthodox scheme both make their Psalm 151
    /// the book `PS2`. Such a verse is an anchor (`isAnchor(_:)`): two
    /// schemes meet at it, but no scheme has it, so it is never a verse to
    /// open.
    private enum Key: Hashable {
        case original(Int)
        case own(Scheme, Int)
    }

    /// What `verse` is (`Key`).
    ///
    /// 1. A verse this scheme's lines name is the original verses they give
    ///    it, those the original numbers or that are anchors.
    /// 2. Any other is the original verse of its own number, where the
    ///    original numbers one and no line here gives that original to
    ///    another verse.
    /// 3. Otherwise, or where its lines give it only originals that are no
    ///    verse, it is numbered here only: the English Isaiah 64:1, which the
    ///    original makes the end of 63:19 and the English scheme has no line
    ///    for, or the Russian canonical Psalm 89:1, whose line gives it the
    ///    original's 90:0. Five English verses are numbered so, and open
    ///    nothing in a scheme of another numbering: Nehemiah 7:68,
    ///    Psalm 13:6, Isaiah 64:1, Acts 19:41 and 2 Corinthians 13:14. The
    ///    English file gives them no line, and the original's verse of the
    ///    same number is another verse or none; that is deliberate here, and
    ///    waits on a decision about the data, not on this code.
    private func keys(of verse: Int) -> [Key] {
        let original = Self.standard(.original)
        if let named = toOriginals[verse] {
            let kept = named.filter { original.has($0) || Self.isAnchor($0) }
            if !kept.isEmpty { return kept.map { .original($0) } }
        } else if fromOriginals[verse] == nil, original.has(verse) {
            return [.original(verse)]
        }
        return [.own(scheme, verse)]
    }

    /// The verses of this scheme `key` is: `keys(of:)` read backwards, over
    /// the verses this scheme has.
    private func verses(for key: Key) -> [Int] {
        switch key {
        case .original(let original):
            if let named = fromOriginals[original] { return named.filter(has) }
            return toOriginals[original] == nil && has(original) ? [original] : []
        case .own(let owner, let verse):
            return owner == scheme && has(verse) && keys(of: verse) == [key] ? [verse] : []
        }
    }

    /// Every verse `target` numbers for `reference` in this one, in order.
    ///
    /// Empty where the target has no counterpart for it. *Several* where one
    /// verse answers to many: a psalm's title is one verse in an
    /// English-numbered text and two in the Septuagint, so the English
    /// Psalm 51:0 is the Septuagint's 50:1 and 50:2 both. Anything that
    /// counts, crosses or lists verses wants all of them; `opens(_:in:)` is
    /// for the one question that wants a single answer.
    ///
    /// Only verses the target has: one that a mapping names but its chapter
    /// doesn't reach, or that it omits, is none. And it is one relation both
    /// ways: `t` is a counterpart of `r` exactly when `r` is one of `t`.
    public func counterparts(of reference: Int, in target: LampVersification) -> [Int] {
        // A verse this scheme omits, or past its chapter's end, is no verse,
        // whatever a line says of it: the Septuagint omits Ezra 13:7 though
        // its line for Ezra 13 names the English Nehemiah 3:7.
        guard has(reference) else { return [] }
        // The same numbering is the same verses, whatever its lines say: the
        // Vulgate gives its Daniel 13:65 and 14:1 both to `BEL 1:1`, but its
        // 14:1 is still its 14:1, not 13:65.
        if scheme == target.scheme, numbering.isSame(as: target.numbering) { return [reference] }
        var found: [Int] = []
        for key in keys(of: reference) {
            for verse in target.verses(for: key) where !found.contains(verse) { found.append(verse) }
        }
        return found
    }

    /// The verse to open when showing `reference` in `target`: the first of
    /// its counterparts, or nil where it has none.
    ///
    /// Only for going somewhere, where one destination is all a reader can
    /// be given. It is lossy by design — a title's second half is not where
    /// it sends you — so counting and crossing use `counterparts(of:in:)`.
    public func opens(_ reference: Int, in target: LampVersification) -> Int? {
        counterparts(of: reference, in: target).first
    }

    /// Where a reader shows a passage in the translation it is reading.
    public struct ReaderPlace: Equatable, Sendable {
        /// The verse to open at, in the translation's numbering.
        public let start: Int
        /// The passage's last verse there, or nil for one verse.
        public let end: Int?

        public init(start: Int, end: Int?) {
            self.start = start
            self.end = end
        }
    }

    /// Where to open a passage Lamp names, `reference` through `end` in the
    /// English scheme, in a translation numbered by `target`; nil where the
    /// translation has no verse for `reference`, so the reader stays where
    /// it is rather than opening a verse that is something else.
    ///
    /// The one rule for a link that opens a passage in the reader, as a
    /// link to a commentary's note does until a note can open by itself.
    ///
    /// `source` is the numbering `reference` and `end` are in: English, as
    /// Lamp names a passage, unless the caller has a verse in another, as a
    /// Hebrew word's place is in the original's. What follows says English
    /// for it.
    ///
    /// - A verse the English scheme doesn't have, such as Psalm 3:9, is a
    ///   mistyped link, not a verse to map: a start opens nothing, an end
    ///   is dropped.
    /// - A verse 0 the English scheme titles is a verse like any other. One
    ///   it doesn't, such as Genesis 1:0, is its chapter's head: it opens
    ///   where the chapter's first verse does, at that chapter's verse 0
    ///   there when both are a verse 1. So Joel 3:0 opens the original's
    ///   4:1, the chapter the English 3:1 is in, and the Septuagint's
    ///   1 Samuel 18:0 opens where its first verse, 18:6, does.
    /// - The start is the first of its counterparts (`counterparts(of:in:)`)
    ///   in the translation's reading order, where the passage's run begins:
    ///   the English Isaiah 9:21 is the Vulgate's 9:21 and the end of its
    ///   9:20, and opens at 9:20.
    /// - The end stays only where every verse of the passage has a
    ///   counterpart, and those counterparts, read in the passage's order,
    ///   are exactly the translation's verses from the first through the
    ///   last. Otherwise the start opens alone: where a verse is missing
    ///   (the Septuagint's 1 Samuel 18:30), the order differs (its
    ///   Exodus 20:13–15), or the run takes in verses the passage doesn't
    ///   name (the Vulgate's Daniel 3:24–90), the translation can't draw the
    ///   passage whole, though it still begins there.
    /// - A psalm's title is verse 0. Where the mapped verse is 0 and the
    ///   translation holds no such row, it keeps the title as a heading over
    ///   verse 1, and verse 1 opens; where it holds one, as the ESV does, the
    ///   title is the verse. An end never moves so: a passage ending on a
    ///   title the translation keeps no row for opens at its start alone,
    ///   rather than taking in the psalm's first verse. And verse 1 opens
    ///   only where the translation has it: a counterpart with nowhere to
    ///   open is none, and a start with none opens nothing. `holds` is
    ///   asked only about a verse 0.
    public static func readerOpens(
        _ reference: Int,
        through end: Int? = nil,
        from source: LampVersification = .standard(.english),
        in target: LampVersification,
        holds: (Int) -> Bool
    ) -> ReaderPlace? {
        /// Where `verse` opens: itself, or for a verse 0 the translation
        /// keeps only as a heading, its verse 1, where it has one.
        func shown(_ verse: Int) -> Int? {
            guard verse % 1_000 == 0, !holds(verse) else { return verse }
            return target.has(verse + 1) ? verse + 1 : nil
        }
        /// A verse 0 the source doesn't title, in a chapter it has.
        func isHead(_ verse: Int) -> Bool {
            verse % 1_000 == 0 && !source.has(verse) && source.lastVerse(ofChapterOf: verse) != nil
        }

        let candidates: [Int]
        if source.has(reference) {
            candidates = source.counterparts(of: reference, in: target).sorted()
        } else if isHead(reference) {
            // The chapter's first verse the source has: the Septuagint's
            // 1 Samuel 18 begins at 18:6, its 18:1–5 omitted. Only a verse 1
            // there stands for its chapter's head in the translation.
            guard let anchor = source.verses(from: reference, through: reference + 999).first else { return nil }
            candidates = source.counterparts(of: anchor, in: target).sorted().prefix(1)
                .map { anchor % 1_000 == 1 && $0 % 1_000 == 1 ? $0 - 1 : $0 }
        } else {
            return nil
        }
        guard let start = candidates.first(where: { shown($0) != nil }).flatMap(shown) else { return nil }
        let alone = ReaderPlace(start: start, end: nil)
        guard let end, source.has(end) else { return alone }

        let passage = source.verses(from: reference, through: end)
        var run: [Int] = []
        for verse in passage {
            // In the translation's reading order: its file can list one
            // verse's counterparts out of it, as the Vulgate gives the
            // English Isaiah 9:21 its 9:21 before its 9:20. An order the
            // passage's own verses reverse still fails the check below.
            let mapped = source.counterparts(of: verse, in: target).sorted()
            guard !mapped.isEmpty else { return alone }
            for there in mapped where run.last != there { run.append(there) }
        }
        guard let first = run.first, let last = run.last,
              run == target.verses(from: first, through: last) else { return alone }
        // An end on a title the translation keeps only as a heading would
        // move to verse 1, which the passage doesn't name.
        guard let shownEnd = shown(last), shownEnd == last || run.contains(shownEnd) else { return alone }
        return ReaderPlace(start: start, end: shownEnd)
    }

    /// A chapter of one book: where a commentary files its units, by `book`
    /// and `chapter`.
    ///
    /// A pair rather than a number, because a chapter's verses can cross
    /// into another book: the Septuagint numbers Nehemiah as Ezra 11–23, so
    /// its Ezra 13 is the English Nehemiah 3 and 4. A `BBCCC000` reference would
    /// read as a psalm's title verse, and `book × 1000 + chapter` would be a
    /// third way of writing a place beside the two Lamp has.
    public struct Chapter: Hashable, Comparable, Sendable {
        public let book: Int
        public let chapter: Int

        public init(book: Int, chapter: Int) {
            self.book = book
            self.chapter = chapter
        }

        public static func < (lhs: Chapter, rhs: Chapter) -> Bool {
            (lhs.book, lhs.chapter) < (rhs.book, rhs.chapter)
        }
    }

    /// The English-numbered chapters that hold any verse of a reader's
    /// chapter, `chapter` of `book` as `source` numbers it, in the English
    /// reading order.
    ///
    /// What a commentary panel asks for while a reader reads on, since every
    /// commentary is keyed to the English scheme: the Septuagint's Psalm 50
    /// is the English Psalm 51, and English Psalm 50 is another psalm. A
    /// chapter can be two: the Septuagint's Psalm 9 is the English 9 and 10,
    /// and the original's Malachi 3 runs on into the English Malachi 4. A
    /// chapter can be in another book: the Septuagint's Ezra 13 is the
    /// English Nehemiah 3 and the start of Nehemiah 4.
    ///
    /// - Each verse of the chapter that `source` has maps as a reader
    ///   opening it would (`readerOpens`): every one of its counterparts
    ///   (`counterparts(of:in:)`), a verse 0 the source titles among them,
    ///   as the Septuagint's Psalm 147:0 is the English 147:12.
    /// - The same numbering as English is the chapter itself, read without
    ///   mapping a verse, as `counterparts` reads it.
    /// - A chapter `source` lacks, or whose verses no English chapter holds,
    ///   is no chapter: the Septuagint's Psalm 151 is in no English psalm.
    public static func englishChapters(
        covering chapter: Int,
        of book: Int,
        in source: LampVersification
    ) -> [Chapter] {
        let english = LampVersification.standard(.english)
        guard source.verseCounts[book]?[chapter] != nil else { return [] }
        if source.scheme == english.scheme, source.numbering.isSame(as: english.numbering) {
            return [Chapter(book: book, chapter: chapter)]
        }
        let head = book * 1_000_000 + chapter * 1_000
        var found = Set<Chapter>()
        for verse in source.verses(from: head, through: head + 999) {
            for there in source.counterparts(of: verse, in: english) {
                found.insert(Chapter(book: there / 1_000_000, chapter: there / 1_000 % 1_000))
            }
        }
        return found.sorted()
    }

    /// The verse a reader moves to for a commentary row on the English
    /// `start` through `end`, in a translation numbered by `source`, among
    /// the verses it has loaded; nil where none of the row's verses is
    /// loaded there, so the reader stays where it is.
    ///
    /// What a panel asks while it follows the reader, the panel's side of
    /// verse sync (the reader's side is `counterparts(of:in:)` into
    /// English). A tap on a link, outside that sync, opens by
    /// `readerOpens`, which may go anywhere; this stays among the verses
    /// `loaded` accepts, since a verse the reader hasn't loaded is not one
    /// it can move to:
    ///
    /// - It walks the row's English verses in order, the ones the English
    ///   scheme has (`verses(from:through:)`), and for each takes all of
    ///   its counterparts in `source`, in `source`'s reading order. The
    ///   first that `loaded` accepts is the answer. So a ranged note
    ///   starting outside the reader's chapter still lands in it (the
    ///   English Joel 2:18–32 beside the Septuagint's Joel 3, which is
    ///   2:28–32), a verse with two counterparts lands on the loaded one
    ///   (the English Isaiah 63:19 is the Russian 63:19 and 64:1), and a
    ///   verse with none, such as the English Isaiah 64:1 in the original,
    ///   is passed over for the next.
    /// - A verse 0 counterpart counts where the reader keeps that row
    ///   (`loaded` is asked about it as about any verse); where the
    ///   translation keeps the title only as a heading, the row lands on
    ///   that chapter's verse 1, as `readerOpens` opens it. `holds`, as in
    ///   `readerOpens`, says whether the translation keeps a verse-0 row at
    ///   all: where it does, an unloaded title is one a reading left out,
    ///   and the row does not move to verse 1. Without `holds`, every
    ///   unloaded title is taken as kept only as a heading.
    /// - A row on a chapter's head, a verse 0 English does not title, is
    ///   read from that chapter's verse 1.
    /// - An end in another book than the start is the start alone, and the
    ///   walk covers only the books the scheme holds.
    /// - English, or a numbering the same as English, is the first of the
    ///   row's verses that `loaded` accepts, read without mapping.
    /// - `end` nil is the one verse `start`.
    public static func readerVerse(
        forEnglish start: Int,
        through end: Int? = nil,
        in source: LampVersification,
        loaded: (Int) -> Bool,
        holds: ((Int) -> Bool)? = nil
    ) -> Int? {
        let english = LampVersification.standard(.english)
        // A chapter's head, a verse 0 English does not title (where a
        // chapter's introduction is filed), is the chapter's first verse.
        let first = start % 1_000 == 0 && !english.has(start) ? start + 1 : start
        // An end in another book than the start is no range a row can mean:
        // the row is its start alone. Found by the phone's Codex.
        let last = end.map { $0 / 1_000_000 == first / 1_000_000 ? max($0, first) : first } ?? first
        let row = english.verses(from: first, through: last)
        if source.scheme == english.scheme, source.numbering.isSame(as: english.numbering) {
            return row.first(where: loaded)
        }
        for verse in row {
            for there in english.counterparts(of: verse, in: source).sorted() {
                if loaded(there) { return there }
                // A title the reader keeps only as a heading, over verse 1,
                // as `readerOpens` opens it. Where `holds` says the reader
                // keeps the title as a verse, an unloaded title is a verse a
                // reading left out, and the row stays where it is (the
                // phone's Codex).
                if there % 1_000 == 0, holds?(there) != true, loaded(there + 1) { return there + 1 }
            }
        }
        return nil
    }

    /// Whether this scheme has `reference` as a verse: its book's chapter, and
    /// a verse from 1 to that chapter's last that it doesn't omit. A source
    /// that cites a verse past a chapter's end has miscited it.
    public func numbers(_ reference: Int) -> Bool {
        reference % 1_000 >= 1 && has(reference)
    }

    /// The last verse of `reference`'s chapter in this scheme, or nil where the
    /// scheme has no such chapter.
    public func lastVerse(ofChapterOf reference: Int) -> Int? {
        verseCounts[reference / 1_000_000]?[reference / 1_000 % 1_000]
    }

    /// The standard scheme whose chapter lengths best match a translation's,
    /// for a translation that doesn't say which it follows. English wins a tie:
    /// it is what Lamp has always assumed.
    public static func likeliestScheme(forVerseCounts counts: [Int: [Int: Int]]) -> Scheme {
        var best = Scheme.english
        var bestScore = -1
        for scheme in Scheme.allCases {
            let reference = standard(scheme).verseCounts
            var score = 0
            for (book, chapters) in counts {
                for (chapter, last) in chapters where reference[book]?[chapter] == last {
                    score += 1
                }
            }
            if score > bestScore {
                best = scheme
                bestScore = score
            }
        }
        return best
    }

    // MARK: - Reading the schemes

    private init(
        scheme: Scheme,
        verseCounts: [Int: [Int: Int]],
        omitted: Set<Int>,
        pairs: [(verse: Int, original: Int)]
    ) {
        self.scheme = scheme
        self.verseCounts = verseCounts
        self.omitted = omitted
        self.pairs = pairs
        self.numbering = Numbering(pairs: pairs, verseCounts: verseCounts, omitted: omitted)
        var toOriginal: [Int: Int] = [:]
        var fromOriginal: [Int: Int] = [:]
        var toOriginals: [Int: [Int]] = [:]
        var fromOriginals: [Int: [Int]] = [:]
        for (verse, original) in pairs {
            // The single answers are verse numbers, so an anchor, which is
            // a key and no verse, stays out of them.
            if !Self.isAnchor(original) {
                if toOriginal[verse] == nil { toOriginal[verse] = original }
                if fromOriginal[original] == nil { fromOriginal[original] = verse }
            }
            // Kept whole, where the single maps keep only the first. The
            // order is the file's, so the halves of a title stay in the
            // order they are read in.
            if toOriginals[verse, default: []].contains(original) == false {
                toOriginals[verse, default: []].append(original)
            }
            if fromOriginals[original, default: []].contains(verse) == false {
                fromOriginals[original, default: []].append(verse)
            }
        }
        self.toOriginal = toOriginal
        self.fromOriginal = fromOriginal
        self.toOriginals = toOriginals
        self.fromOriginals = fromOriginals
    }

    private static func parse(_ text: String, as scheme: Scheme) -> LampVersification {
        let books = bookNumbers(in: scheme)
        var counts: [Int: [Int: Int]] = [:]
        for line in contentLines(of: text) where !line.contains("=") {
            let parts = line.split(separator: " ")
            guard let code = parts.first, let book = books[String(code)] else { continue }
            for entry in parts.dropFirst() {
                let pair = entry.split(separator: ":")
                guard pair.count == 2, let chapter = Int(pair[0]), let last = Int(pair[1]) else { continue }
                counts[book, default: [:]][chapter] = last
            }
        }
        var omitted = Set<Int>()
        for line in contentLines(of: text) where line.hasPrefix("-") {
            omitted.formUnion(verses(in: String(line.dropFirst()), books: books) ?? [])
        }
        return LampVersification(
            scheme: scheme, verseCounts: counts, omitted: omitted, pairs: mappings(in: text, books: books)
        )
    }

    /// The text's lines with comments taken off, and blank ones left out.
    private static func contentLines(of text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            return line.isEmpty ? nil : line
        }
    }

    /// Every verse a text's mapping lines move, paired with where it goes.
    ///
    /// A range maps verse by verse. Where its two sides differ in length, as
    /// where one scheme joins two psalms the other keeps apart, they pair as
    /// far as both go and the longer side's rest goes to the other's last
    /// verse. Parts of a verse (`3a`, `3b`) map as the whole verse: Lamp's
    /// references have no parts. A verse in a book Lamp doesn't number is
    /// passed over on this scheme's side, and kept as an anchor on the
    /// original's (`anchorBook(_:)`).
    private static func mappings(
        in text: String,
        books: [String: Int]
    ) -> [(verse: Int, original: Int)] {
        var result: [(verse: Int, original: Int)] = []
        // The original's side is always in the original's codes.
        let originalBooks = bookNumbers(in: .original)
        for line in contentLines(of: text) where line.contains("=") {
            let sides = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard sides.count == 2,
                  let from = verses(in: sides[0], books: books),
                  let to = verses(in: sides[1], books: originalBooks) ?? verses(in: sides[1], anchoring: true),
                  !from.isEmpty, !to.isEmpty else { continue }
            for (index, verse) in from.enumerated() {
                result.append((verse, to[min(index, to.count - 1)]))
            }
        }
        return result
    }

    /// The verses one side of a mapping line names: `PSA 3:0-8`, `JOL 3:1`.
    /// Anchoring, a book Lamp doesn't number is read as its anchor book.
    private static func verses(in side: String, books: [String: Int] = [:], anchoring: Bool = false) -> [Int]? {
        let parts = side.split(separator: " ")
        guard parts.count == 2 else { return nil }
        let code = String(parts[0])
        guard let book = anchoring ? anchorBook(code) : books[code] else { return nil }
        let place = parts[1].split(separator: ":")
        guard place.count == 2, let chapter = Int(place[0]) else { return nil }
        let range = place[1].split(separator: "-").map { Int($0.filter(\.isNumber)) }
        guard let first = range.first ?? nil else { return nil }
        let last = range.count > 1 ? (range[1] ?? first) : first
        guard last >= first else { return nil }
        return (first...last).map { book * 1_000_000 + chapter * 1_000 + $0 }
    }

    /// The book each of a scheme's codes is in Lamp's numbering.
    ///
    /// The Septuagint has no Esther or Daniel of its own codes: it numbers
    /// the Greek books, which a Lamp translation still keys as Esther and
    /// Daniel. Elsewhere those codes are separate deuterocanonical books,
    /// which Lamp doesn't number, so the reading is the Septuagint's alone.
    private static func bookNumbers(in scheme: Scheme) -> [String: Int] {
        var books = canonicalBookNumbers
        if scheme == .septuagint {
            books["ESG"] = books["EST"]
            books["DAG"] = books["DAN"]
        }
        return books
    }

    /// A number for a book Lamp doesn't number, from its three-character
    /// code, past every book Lamp does: the same code is the same book in
    /// every scheme, so schemes that both name `PS2 1:3` meet there. Only a
    /// code the schemes' files use for such a book is one, so a mistyped
    /// code, `GEN 1:1 = GNE 1:1`, is a line passed over as before.
    private static func anchorBook(_ code: String) -> Int? {
        let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard anchorCodes.contains(code) else { return nil }
        var number = 0
        for character in code {
            guard let digit = digits.firstIndex(of: character) else { return nil }
            number = number * 36 + digit
        }
        return 1_000 + number
    }

    /// The codes the schemes' files give, on the original's side, to books
    /// Lamp doesn't number. Six are reached from a book Lamp does: `PS2`
    /// (Psalm 151), `S3Y`, `SUS`, `BEL` and `DAG` (the Greek Daniel) and
    /// `MAN` (the Prayer of Manasseh). The rest stand only on lines whose
    /// other side Lamp doesn't number either.
    private static let anchorCodes: Set<String> = [
        "PS2", "S3Y", "SUS", "BEL", "DAG", "MAN",
        "1ES", "2ES", "1MA", "2MA", "ESG", "EZA", "LJE", "WIS",
    ]

    /// Whether `verse` is in an anchor book (`anchorBook(_:)`).
    private static func isAnchor(_ verse: Int) -> Bool {
        verse / 1_000_000 >= 1_000
    }

    private static let canonicalBookNumbers: [String: Int] = Dictionary(
        uniqueKeysWithValues: LampCanonicalBooks.all.map { ($0.usfmCode, $0.number) }
    )
}
