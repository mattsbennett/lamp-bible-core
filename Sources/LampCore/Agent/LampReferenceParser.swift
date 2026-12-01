import Foundation

public enum LampReferenceParser {
    public static func parse(_ source: String) throws -> LampAgentReferenceRange {
        try parse(source, bookNames: [:])
    }

    /// `bookNames` are a translation's own names for its books, by number
    /// ("Génesis"), read before the English ones: see `bookNumber(for:names:)`.
    public static func parse(
        _ source: String,
        bookNames: [Int: String]
    ) throws -> LampAgentReferenceRange {
        let normalized = source
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        guard !normalized.isEmpty else { throw LampAgentError.invalidReference(source) }

        let pieces = normalized.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let start = try parseCompletePoint(pieces[0], bookNames: bookNames, source: source)
        let end = pieces.count == 1
            ? start
            : try parseEndPoint(pieces[1], inheriting: start, bookNames: bookNames, source: source)
        guard sortValue(end, missingVerse: 999) >= sortValue(start, missingVerse: 1) else {
            throw LampAgentError.invalidReference(source)
        }
        return LampAgentReferenceRange(start: start, end: end)
    }

    /// How many chapters a canonical book has, or nil for a number that
    /// names no book.
    public static func chapterCount(ofBook book: Int) -> Int? {
        // Bounds before arithmetic: `book - 1` traps for `Int.min`, and a
        // deck read unvalidated can hold any number (record 0110).
        (1...chapterCounts.count).contains(book) ? chapterCounts[book - 1] : nil
    }

    private static let chapterCounts = [
        50, 40, 27, 36, 34, 24, 21, 4, 31, 24, 22, 25, 29, 36, 10, 13, 10,
        42, 150, 31, 12, 8, 66, 52, 5, 48, 12, 14, 3, 9, 1, 4, 7, 3, 3, 3,
        2, 14, 4, 28, 16, 24, 21, 28, 16, 16, 13, 6, 6, 4, 4, 5, 3, 6, 4, 3,
        1, 13, 5, 5, 3, 5, 1, 1, 1, 22,
    ]

    /// A run of whole books: "OT", "New Testament", "Romans", "Matthew-John",
    /// or any reference, whose books are taken whole.
    public static func books(_ source: String) throws -> ClosedRange<Int> {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "ot", "old testament": return 1...39
        case "nt", "new testament": return 40...66
        default: break
        }
        let names = trimmed
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .split(separator: "-", maxSplits: 1)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let firstName = names.first,
           let first = bookNumber(for: firstName),
           let last = names.count == 2 ? bookNumber(for: names[1]) : first {
            guard first <= last else { throw LampAgentError.invalidReference(source) }
            return first...last
        }
        let range = try parse(trimmed)
        return range.start.book...range.end.book
    }

    private static func parseCompletePoint(
        _ value: String,
        bookNames: [Int: String],
        source: String
    ) throws -> LampAgentReferencePoint {
        let captures = try match(#"^(.+?)\s+(\d+)(?::(\d+))?$"#, in: value)
        guard captures.count == 3,
              let book = bookNumber(for: captures[0], names: bookNames),
              let chapter = Int(captures[1]), (1...999).contains(chapter) else {
            throw LampAgentError.invalidReference(source)
        }
        let verse: Int?
        if captures[2].isEmpty {
            verse = nil
        } else {
            guard let value = Int(captures[2]), (1...999).contains(value) else {
                throw LampAgentError.invalidReference(source)
            }
            verse = value
        }
        return LampAgentReferencePoint(book: book, chapter: chapter, verse: verse)
    }

    private static func parseEndPoint(
        _ value: String,
        inheriting start: LampAgentReferencePoint,
        bookNames: [Int: String],
        source: String
    ) throws -> LampAgentReferencePoint {
        if value.rangeOfCharacter(from: .letters) != nil {
            return try parseCompletePoint(value, bookNames: bookNames, source: source)
        }
        if let colon = value.firstIndex(of: ":") {
            let chapterText = value[..<colon].trimmingCharacters(in: .whitespaces)
            let verseText = value[value.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let chapter = Int(chapterText), (1...999).contains(chapter),
                  let verse = Int(verseText), (1...999).contains(verse) else {
                throw LampAgentError.invalidReference(source)
            }
            return LampAgentReferencePoint(book: start.book, chapter: chapter, verse: verse)
        }
        guard let number = Int(value), (1...999).contains(number) else {
            throw LampAgentError.invalidReference(source)
        }
        return start.verse == nil
            ? LampAgentReferencePoint(book: start.book, chapter: number)
            : LampAgentReferencePoint(book: start.book, chapter: start.chapter, verse: number)
    }

    private static func match(_ pattern: String, in value: String) throws -> [String] {
        let expression = try NSRegularExpression(pattern: pattern)
        let range = NSRange(value.startIndex..., in: value)
        guard let result = expression.firstMatch(in: value, range: range),
              result.range == range else { return [] }
        return (1..<result.numberOfRanges).map { index in
            let capture = result.range(at: index)
            guard capture.location != NSNotFound,
                  let range = Range(capture, in: value) else { return "" }
            return String(value[range])
        }
    }

    private static func sortValue(_ point: LampAgentReferencePoint, missingVerse: Int) -> Int {
        point.book * 1_000_000 + point.chapter * 1_000 + (point.verse ?? missingVerse)
    }

    /// The book `value` names. A translation's own `names` come first, so a
    /// Spanish reader's "Judas" is Jude: the whole name, or the start of
    /// just one of them, three letters or more ("Apoc", "Gén"). Then the
    /// English names and abbreviations. Case and accents aside, so
    /// "genesis" is Génesis.
    public static func bookNumber(for value: String) -> Int? {
        bookNumber(for: value, names: [:])
    }

    public static func bookNumber(for value: String, names: [Int: String]) -> Int? {
        let key = normalizeBook(value)
        guard !key.isEmpty else { return nil }
        if !names.isEmpty {
            let own = names.map { (book: $0.key, name: normalizeBook($0.value)) }
            if let whole = own.first(where: { $0.name == key }) { return whole.book }
            if key.count >= 3 {
                let starting = Set(own.filter { $0.name.hasPrefix(key) }.map(\.book))
                if starting.count == 1 { return starting.first }
            }
        }
        return aliases[key]
    }

    private static func normalizeBook(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .unicodeScalars.compactMap { scalar -> Character? in
                if CharacterSet.alphanumerics.contains(scalar) { return Character(String(scalar)) }
                return nil
            }.reduce(into: "") { $0.append($1) }
    }

    private static let aliases: [String: Int] = {
        var result: [String: Int] = [:]
        for number in 1...66 {
            result[normalizeBook(LampBibleReferenceFormatter.bookName(number))] = number
            result[normalizeBook(LampBibleReferenceFormatter.bookAbbreviation(number))] = number
        }
        let extras: [Int: [String]] = [
            1: ["Ge"], 2: ["Ex", "Exo"], 3: ["Le"], 4: ["Nu"], 5: ["Dt", "Deu"],
            6: ["Jos"], 7: ["Jdg"], 8: ["Rut"], 9: ["1 Sa", "I Samuel", "Samuel"], 10: ["2 Sa", "II Samuel"],
            11: ["1 Ki", "I Kings", "Kings"], 12: ["2 Ki", "II Kings"],
            13: ["1 Ch", "I Chronicles", "Chronicles"], 14: ["2 Ch", "II Chronicles"],
            15: ["Ezr"], 17: ["Est"], 19: ["Psalm", "Psa"], 20: ["Pro"],
            21: ["Eccles", "Ecc"], 22: ["Song of Solomon", "Canticles", "Sos", "Sng"],
            26: ["Eze"], 29: ["Joe"], 30: ["Amo"], 31: ["Oba"], 32: ["Jon"],
            36: ["Zep"], 38: ["Zec"],
            40: ["Mt", "Mat"], 41: ["Mr", "Mk", "Mrk", "Mar"], 42: ["Lk", "Luk"],
            43: ["Jn", "Joh", "Jhn"], 44: ["Act"],
            45: ["Ro"], 46: ["1 Co", "I Corinthians", "Corinthians"], 47: ["2 Co", "II Corinthians"], 50: ["Php"],
            52: ["1 Th", "I Thessalonians", "Thessalonians"], 53: ["2 Th", "II Thessalonians"],
            54: ["1 Ti", "I Timothy", "Timothy"], 55: ["2 Ti", "II Timothy"],
            56: ["Tit"], 57: ["Phm"], 59: ["Jam"],
            60: ["1 Pe", "I Peter", "Peter"], 61: ["2 Pe", "II Peter"],
            62: ["1 Jn", "1 Jo", "I John"], 63: ["2 Jn", "2 Jo", "II John"],
            64: ["3 Jn", "3 Jo", "III John"], 65: ["Jud"], 66: ["Apocalypse", "Revelations"],
        ]
        for (number, names) in extras {
            for name in names { result[normalizeBook(name)] = number }
        }
        return result
    }()
}
