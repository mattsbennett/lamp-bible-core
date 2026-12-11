import Foundation

public struct LampReaderCitationVerse: Equatable, Sendable {
    public let number: Int
    public let text: String
    public let displayPrefix: String

    public init(number: Int, text: String, displayPrefix: String? = nil) {
        self.number = number
        self.text = text
        self.displayPrefix = displayPrefix ?? String(number)
    }
}

public enum LampReaderCitationFormatter {
    /// Formats reader text for pasting into notes and documents. If the system can
    /// provide a selection, its position is mapped back to verse text so display-only
    /// verse numbers and note markers never reach the citation.
    public static func citation(
        bookName: String,
        chapterNumber: Int,
        verses: [LampReaderCitationVerse],
        translationName: String,
        selectedDisplayText: String? = nil
    ) -> String? {
        guard !verses.isEmpty else { return nil }
        let excerpts = selectedDisplayText
            .flatMap { selectedExcerpts(from: $0, in: verses) }
            ?? verses.compactMap { verse in
                let text = normalizedWhitespace(verse.text)
                return text.isEmpty ? nil : (verse.number, text)
            }
        guard let first = excerpts.first, let last = excerpts.last else { return nil }

        let verseDescription = first.0 == last.0
            ? String(first.0)
            : "\(first.0)-\(last.0)"
        let reference = "\(normalizedWhitespace(bookName)) \(chapterNumber):\(verseDescription)"
        let translation = citationTranslationName(translationName)
        let citationLabel = translation.isEmpty ? reference : "\(reference) \(translation)"
        let passage = excerpts.map(\.1).joined(separator: " ")
        return "(\(citationLabel))\n\"\(passage)\""
    }

    /// Strong's-enabled translation variants conventionally add a lowercase `s`
    /// to an otherwise uppercase abbreviation (`ESVs`, `KJVs`). Citations name the
    /// underlying translation instead of exposing that implementation suffix.
    public static func citationTranslationName(_ name: String) -> String {
        let name = normalizedWhitespace(name)
        guard name.last == "s" else { return name }
        let base = name.dropLast()
        guard !base.isEmpty,
              base.allSatisfy({ $0.isUppercase || $0.isNumber }) else { return name }
        return String(base)
    }

    private struct MappedCharacter {
        let character: Character
        let verseIndex: Int?
    }

    private static func selectedExcerpts(
        from selectedText: String,
        in verses: [LampReaderCitationVerse]
    ) -> [(Int, String)]? {
        let selection = Array(normalizedWhitespace(selectedText))
        guard !selection.isEmpty else { return nil }

        var displayed: [MappedCharacter] = []
        for (index, verse) in verses.enumerated() {
            if !displayed.isEmpty {
                displayed.append(MappedCharacter(character: " ", verseIndex: nil))
            }
            displayed += verse.displayPrefix.map {
                MappedCharacter(character: $0, verseIndex: nil)
            }
            displayed.append(MappedCharacter(character: " ", verseIndex: nil))
            displayed += verse.text.map {
                MappedCharacter(character: $0, verseIndex: index)
            }
        }
        displayed = normalizedCharacters(displayed)

        guard selection.count <= displayed.count else { return nil }
        let finalStart = displayed.count - selection.count
        for start in 0...finalStart {
            let range = start..<(start + selection.count)
            guard zip(displayed[range], selection).allSatisfy({ $0.character == $1 }) else {
                continue
            }

            var excerpts: [(verseIndex: Int, text: String)] = []
            for character in displayed[range] {
                guard let verseIndex = character.verseIndex else { continue }
                if excerpts.last?.verseIndex == verseIndex {
                    excerpts[excerpts.count - 1].text.append(character.character)
                } else {
                    excerpts.append((verseIndex, String(character.character)))
                }
            }
            let cleaned = excerpts.compactMap { excerpt -> (Int, String)? in
                let text = normalizedWhitespace(excerpt.text)
                guard !text.isEmpty else { return nil }
                return (verses[excerpt.verseIndex].number, text)
            }
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    private static func normalizedCharacters(_ characters: [MappedCharacter]) -> [MappedCharacter] {
        var result: [MappedCharacter] = []
        for character in characters {
            if character.character.isWhitespace {
                if !result.isEmpty, result.last?.character != " " {
                    result.append(MappedCharacter(character: " ", verseIndex: character.verseIndex))
                }
            } else {
                result.append(character)
            }
        }
        if result.last?.character == " " { result.removeLast() }
        return result
    }

    private static func normalizedWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
