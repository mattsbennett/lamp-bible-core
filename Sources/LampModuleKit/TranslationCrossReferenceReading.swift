import Foundation

/// A passage a cross-reference names, in the translation's own numbering:
/// BBCCCVVV from `start` to `end`, the same verse where it names one.
struct ImportedPassage: Equatable, Sendable {
    let start: Int
    let end: Int

    init(start: Int, end: Int? = nil) {
        self.start = start
        self.end = end ?? start
    }

    /// As a module stores it: `ev` only where it differs from `sv`.
    var json: [String: Any] {
        end == start ? ["sv": start] : ["sv": start, "ev": end]
    }
}

/// The passages a cross-reference names, read only where they read
/// exactly. A reader keeps a cross-reference's printed text whatever this
/// gives, and draws it as printed: these are what a reader opens.
///
/// Each way of reading answers nil where any part of what it is given does
/// not read, so a list is never read in part: what is read is every passage
/// it names, or none. Nothing is guessed: a book is one only by a name
/// `LampCanonicalBooks` knows or one the source gives a book itself, a
/// chapter and verse only as `C:V`, and anything else in the list (a word
/// such as "See" or "etc.", a verse given alone as "v. 5", a chapter with no
/// verse, a book outside the 66) leaves it unread.
enum TranslationCrossReferenceReading {
    // MARK: OSIS

    /// An OSIS `osisRef`: `Book.C.V`, or a range of two of them in one book,
    /// `Book.C.V-Book.C.V`; several apart by spaces. A part of a verse
    /// (`Gen.1.1!a`) is that verse. One naming another work (`KJV:Gen.1.1`),
    /// a chapter alone or a book outside the 66 does not read.
    static func passages(osisRef: String) -> [ImportedPassage]? {
        let parts = osisRef.split(whereSeparator: \.isWhitespace)
        guard !parts.isEmpty else { return nil }
        var passages: [ImportedPassage] = []
        for part in parts {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count <= 2, let start = osisVerse(ends[0]) else { return nil }
            guard ends.count == 2 else {
                passages.append(ImportedPassage(start: start))
                continue
            }
            guard let end = osisVerse(ends[1]), end / 1_000_000 == start / 1_000_000, end >= start else { return nil }
            passages.append(ImportedPassage(start: start, end: end))
        }
        return passages
    }

    private static func osisVerse(_ text: Substring) -> Int? {
        guard !text.contains(":") else { return nil }
        let withoutGrain = text.split(separator: "!", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let fields = withoutGrain.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, let book = LampCanonicalBooks.book(osisID: String(fields[0])),
              let chapter = number(fields[1]), let verse = number(fields[2]) else { return nil }
        return reference(book.number, chapter, verse)
    }

    // MARK: USFM

    /// A USFM `\xt`'s `link-href`, by that exact name, or its default
    /// attribute given bare (`\xt Gen 1:1|GEN 1:1\xt*`): `BBB C:V`,
    /// `BBB C:V-V` or `BBB C:V-C:V`; or, `name` "loc", a USFM 3.1 `\ref`'s
    /// location. `book` reads the USFM code as the source's own `\id` lines
    /// are read, so a Septuagint's DAG is Daniel.
    ///
    /// Not read yet, and so left to the text alone (a follow-up): the
    /// compact form with no space (`GEN1:1`) and a list in one value
    /// (`GEN 1:1,3`).
    static func passages(
        attribute: String,
        name: String = "link-href",
        book: (String) -> Int? = { LampCanonicalBooks.book(usfmCode: $0)?.number }
    ) -> [ImportedPassage]? {
        guard let value = USFMTranslationReader.attributes(attribute, defaultName: name)[name] else {
            return nil
        }
        let fields = value.split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count == 2, fields[0].count == 3, let number = book(String(fields[0]).uppercased()) else {
            return nil
        }
        var reader = ListReader(Array(fields[1]), names: { _ in nil })
        reader.book = number
        guard let passage = reader.chapterVerseAndRange(), reader.atEnd else { return nil }
        return [passage]
    }

    /// A USFM `\xt`'s words, read as a list: `Gen 1:1; 2:3-5, 7. Ex 3:4`.
    /// A book is named before its first `C:V`; after it, `;` or `.` and a
    /// `C:V` is another chapter of it, and `,` and a verse alone another
    /// verse of the chapter. A range is `-`, `–` or `—` and a verse, or a
    /// `C:V`. `book` reads a name as the source and Lamp know it.
    ///
    /// Not read yet, and so left to the text alone (a follow-up): a name
    /// the source gives that begins with a number and a period, such as
    /// German "4. Mose", which is read as a chapter.
    static func passages(list: String, book: (String) -> Int?) -> [ImportedPassage]? {
        withoutActuallyEscaping(book) { book in
            var reader = ListReader(Array(list), names: book)
            return reader.read()
        }
    }

    /// How a name is compared: as `LampCanonicalBooks.book(named:)`
    /// compares it, without case, spaces or periods.
    static func nameKey(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace && $0 != "." }
    }

    private struct ListReader {
        let characters: [Character]
        let names: (String) -> Int?
        var position = 0
        var book: Int?
        var chapter: Int?

        init(_ characters: [Character], names: @escaping (String) -> Int?) {
            self.characters = characters
            self.names = names
        }

        var atEnd: Bool { position >= characters.count }
        private var current: Character? { atEnd ? nil : characters[position] }

        mutating func read() -> [ImportedPassage]? {
            var passages: [ImportedPassage] = []
            /// What came before this part: nothing, `,`, or `;` or `.`.
            var after: Character?
            while true {
                skipSpaces()
                guard !atEnd else { break }
                if startsName() {
                    guard after != ",", let name = readName(), let named = names(name) else { return nil }
                    book = named
                    chapter = nil
                    skipSpaces()
                    guard let passage = chapterVerseAndRange() else { return nil }
                    passages.append(passage)
                } else if after == ",", !isChapterVerseAhead() {
                    guard let passage = verseAndRange() else { return nil }
                    passages.append(passage)
                } else {
                    guard after != nil, let passage = chapterVerseAndRange() else { return nil }
                    passages.append(passage)
                }
                skipSpaces()
                guard let separator = current else { break }
                guard [",", ";", "."].contains(separator) else { return nil }
                position += 1
                after = separator == "," ? "," : ";"
            }
            return passages.isEmpty ? nil : passages
        }

        /// `C:V` in the book named, with a range after it if there is one.
        mutating func chapterVerseAndRange() -> ImportedPassage? {
            guard let book, let chapter = readNumber(), current == ":" else { return nil }
            position += 1
            guard let verse = readNumber() else { return nil }
            self.chapter = chapter
            return range(from: Self.reference(book, chapter, verse))
        }

        /// A verse alone, in the chapter named last, with a range after it.
        mutating func verseAndRange() -> ImportedPassage? {
            guard let book, let chapter, let verse = readNumber() else { return nil }
            return range(from: Self.reference(book, chapter, verse))
        }

        private mutating func range(from start: Int?) -> ImportedPassage? {
            guard let start else { return nil }
            guard let dash = current, ["-", "\u{2013}", "\u{2014}"].contains(dash) else {
                return ImportedPassage(start: start)
            }
            position += 1
            guard let book, let first = readNumber() else { return nil }
            var end: Int?
            if current == ":" {
                position += 1
                guard let verse = readNumber() else { return nil }
                chapter = first
                end = Self.reference(book, first, verse)
            } else if let chapter {
                end = Self.reference(book, chapter, first)
            }
            guard let end, end > start else { return nil }
            return ImportedPassage(start: start, end: end)
        }

        /// Whether a name starts here: a letter, or a book's number (1 to
        /// 3) and a letter after it, as in "1 Co" or "2Kings".
        private func startsName() -> Bool {
            guard let first = current else { return false }
            if first.isLetter { return true }
            guard ["1", "2", "3"].contains(first) else { return false }
            var next = position + 1
            while next < characters.count, characters[next] == " " { next += 1 }
            return next < characters.count && characters[next].isLetter
        }

        /// A name: all of the text up to the next `C:V`, whatever it holds
        /// (hyphens, spaces, a book's number before it), so a name such as
        /// "Ma-thi-ơ" is looked up whole, and one with anything else in it
        /// names nothing. Nil where no `C:V` follows. Found by Codex: read up
        /// to its first hyphen, a source's own hyphenated name never matched.
        private mutating func readName() -> String? {
            let start = position
            var index = position
            while index < characters.count {
                let isNumberStart = Self.isDigit(characters[index]) && (index == 0 || !Self.isDigit(characters[index - 1]))
                if isNumberStart {
                    var end = index
                    while end < characters.count, Self.isDigit(characters[end]) { end += 1 }
                    if end < characters.count, characters[end] == ":" { break }
                    index = end
                } else {
                    index += 1
                }
            }
            guard index < characters.count, index > start else { return nil }
            position = index
            let name = String(characters[start..<index]).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }

        private static func isDigit(_ character: Character) -> Bool {
            character.isASCII && character.isNumber
        }

        private func isChapterVerseAhead() -> Bool {
            var next = position
            while next < characters.count, characters[next].isASCII, characters[next].isNumber { next += 1 }
            return next < characters.count && characters[next] == ":"
        }

        /// A chapter or verse: 1 to 999, in ASCII digits.
        private mutating func readNumber() -> Int? {
            let start = position
            while let character = current, character.isASCII, character.isNumber { position += 1 }
            return TranslationCrossReferenceReading.number(characters[start..<position])
        }

        private mutating func skipSpaces() {
            while let character = current, character.isWhitespace { position += 1 }
        }

        static func reference(_ book: Int, _ chapter: Int, _ verse: Int) -> Int? {
            TranslationCrossReferenceReading.reference(book, chapter, verse)
        }
    }

    private static func number<S: Collection>(_ digits: S) -> Int? where S.Element == Character {
        guard (1...3).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(String(digits)), value > 0 else { return nil }
        return value
    }

    private static func reference(_ book: Int, _ chapter: Int, _ verse: Int) -> Int? {
        let reference = book * 1_000_000 + chapter * 1_000 + verse
        return LampVerseCrossReferences.isVerseReference(reference) ? reference : nil
    }
}
