import Foundation
import Markdown

/// The links and pictures of a Markdown text as a CommonMark parser finds
/// them. All else is words: code, a link left unfinished, one that leads
/// nowhere but through a definition elsewhere.
///
/// The parser says what is a link but not dependably where, on a line that is
/// indented. So a copy is parsed with a numbered mark after every `[` and at
/// the start of every address, and a link found brings back its own two.
enum LampMarkdownLinks {
    enum Replacement {
        case address(String)
        /// Leaves the link's own words, or these where it has none.
        case words(ifBlank: String)
    }

    /// Calls `transform` with each link, in reading order, and gives the text
    /// with what it answers in the place of the address, or of all but the
    /// words. `label` and `written` are as written, and `target` is that
    /// address as the parser reads it. A picture's caption is shown as words,
    /// so a link in one is passed over, and goes if the picture does.
    static func replacing(
        in text: String, _ transform: (_ isImage: Bool, _ label: String, _ target: String, _ written: String) -> Replacement?
    ) -> String {
        guard text.contains("](") else { return text }
        let source = Array(text.utf16)
        func string(_ range: Range<Int>) -> String { String(decoding: source[range], as: UTF16.self) }
        var edits: [(link: Int, range: Range<Int>, new: String)] = []
        var picture = (end: 0, stays: true)
        for (number, link) in links(in: text, source).enumerated() {
            func keepWords(orElse words: String) {
                edits.append((number, link.whole.lowerBound..<link.label.lowerBound, words))
                edits.append((number, link.label.upperBound..<link.whole.upperBound, ""))
            }
            if link.whole.lowerBound < picture.end {
                if !picture.stays { keepWords(orElse: "") }
                continue
            }
            let (label, address) = (string(link.label), string(link.address))
            let new = transform(link.isImage, label, link.target, address)
            if link.isImage { picture = (link.whole.upperBound, true) }
            switch new {
            case .address(let new)? where new != address:
                edits.append((number, link.address, written(new, asIn: source, at: link.address.lowerBound)))
            case .words(let words)?:
                picture.stays = false
                keepWords(orElse: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? words : "")
            case .address?, nil: break
            }
        }
        guard !edits.isEmpty else { return text }
        edits.sort { $0.range.lowerBound < $1.range.lowerBound }
        var end = 0
        // None should meet another. A link with an edit that does stays whole.
        let clashing = Set(edits.compactMap { edit -> Int? in
            guard edit.range.lowerBound >= end else { return edit.link }
            end = edit.range.upperBound
            return nil
        })
        var result = ""
        end = 0
        for edit in edits where !clashing.contains(edit.link) {
            result += string(end..<edit.range.lowerBound) + edit.new
            end = edit.range.upperBound
        }
        return result + string(end..<source.count)
    }

    private struct Found {
        let isImage: Bool
        let whole, label, address: Range<Int>
        let target: String
    }

    private static func links(in text: String, _ source: [UInt16]) -> [Found] {
        // One the text hasn't. Were there none left, the first in each place
        // would still be the one put there.
        let used = Set(text.unicodeScalars.lazy.filter { $0.properties.generalCategory == .privateUse })
        let mark = (0xE000...0xF8FF).lazy.compactMap(Unicode.Scalar.init).first { !used.contains($0) } ?? "\u{E000}"
        // A footnote's label is left for the split below to know, up to its colon.
        var labels: [Int: Int] = [:]
        if text.contains("[^") {
            var start = 0
            for line in text.components(separatedBy: "\n") {
                if LampProse.footnoteOpening(line) != nil {
                    labels[start] = source[start...].firstIndex(of: closing).map { $0 + 2 }
                }
                start += line.utf16.count + 1
            }
        }
        var places: [Int] = []
        var marked: [UInt16] = []
        var index = 0
        func pass(to next: Int) {
            marked += source[index..<next]
            index = next
        }
        func put() {
            marked += "\(mark)\(places.count)\(mark)".utf16
            places.append(index)
        }
        while index < source.count {
            if let end = labels[index] { pass(to: end); continue }
            let unit = source[index]
            pass(to: index + 1)
            if unit == UInt16(ascii: "[") { put() }
            guard unit == closing, index < source.count else { continue }
            // Else a definition, which takes a footnote's picture for its address.
            if source[index] == UInt16(ascii: ":") { put() }
            guard source[index] == UInt16(ascii: "(") else { continue }
            pass(to: index + 1)
            while index < source.count, isSpace(source[index]) { pass(to: index + 1) }
            if index < source.count, source[index] == UInt16(ascii: "<") { pass(to: index + 1) }
            put()
        }

        func number(_ words: String?) -> Int? {
            guard let words = words?.unicodeScalars, words.first == mark else { return nil }
            return Int(String(words.dropFirst().prefix { $0 != mark })).flatMap { places.indices.contains($0) ? $0 : nil }
        }
        var found: [Found] = []
        func read(_ markup: Markup) {
            let address = (markup as? Image)?.source ?? (markup as? Markdown.Link)?.destination
            if let address, let first = number(address), let label = number(firstWords(of: markup)).map({ places[$0] }),
               case let at = places[first], let open = source[..<at].lastIndex(of: UInt16(ascii: "(")), label < open,
               let end = end(ofAddressAt: at, in: source), let close = close(after: end, in: source) {
                let isImage = markup is Image
                let pieces = address.unicodeScalars.split(separator: mark, omittingEmptySubsequences: false).enumerated()
                    .map { (isMark: !$0.offset.isMultiple(of: 2), words: String($0.element)) }
                // A character written as a number can come back as a mark.
                if pieces.lazy.filter(\.isMark).map(\.words).elementsEqual(
                    places.indices[first...].prefix { places[$0] <= end }.map(String.init)) {
                    found.append(Found(
                        isImage: isImage, whole: label - (isImage ? 2 : 1)..<close, label: label..<open - 1, address: at..<end,
                        target: pieces.lazy.filter { !$0.isMark }.map(\.words).joined()))
                }
            }
            markup.children.forEach(read)
        }
        // As they are shown: the body without its footnotes, and each of their
        // lines alone.
        let (body, notes) = LampProse.footnotesTakenOut(of: String(decoding: marked, as: UTF16.self))
        read(LampProse.document(body))
        for note in notes {
            for line in note.source.components(separatedBy: "\n") where line.contains("](") {
                LampProse.paragraph(ofLine: line).map(read)
            }
        }
        return found.sorted { $0.whole.lowerBound < $1.whole.lowerBound }
    }

    private static func firstWords(of markup: Markup) -> String? {
        (markup as? Markdown.Text)?.string ?? markup.child(at: 0).flatMap(firstWords)
    }

    // MARK: What the parser has read already

    private static let closing = UInt16(ascii: "]")

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 0x20 || (0x09...0x0D).contains(unit) }

    /// Whether there is a backslash here that takes away what the next one means.
    private static func escapes(_ index: Int, in source: [UInt16]) -> Bool {
        guard source[index] == UInt16(ascii: "\\"), index + 1 < source.count, (0x21...0x7E).contains(source[index + 1]),
              let next = UnicodeScalar(source[index + 1]) else { return false }
        return !CharacterSet.alphanumerics.contains(next)
    }

    /// Up to the `>` that ends it, or a space or an unmatched `)`.
    private static func end(ofAddressAt start: Int, in source: [UInt16]) -> Int? {
        let isPointed = start > 0 && source[start - 1] == UInt16(ascii: "<")
        var depth = 0
        var index = start
        while index < source.count {
            if escapes(index, in: source) { index += 2; continue }
            switch source[index] {
            case UInt16(ascii: ">") where isPointed: return index
            case _ where isPointed: break
            case UInt16(ascii: "("): depth += 1
            case UInt16(ascii: ")"):
                if depth == 0 { return index }
                depth -= 1
            case let unit where isSpace(unit): return index
            default: break
            }
            index += 1
        }
        return nil
    }

    /// Past the parenthesis that ends the link, and the title before it.
    private static func close(after address: Int, in source: [UInt16]) -> Int? {
        var index = address
        if index < source.count, source[index] == UInt16(ascii: ">") { index += 1 }
        func passSpaces() { while index < source.count, isSpace(source[index]) { index += 1 } }
        passSpaces()
        guard index < source.count else { return nil }
        let quote = source[index]
        if [UInt16(ascii: "\""), UInt16(ascii: "'"), UInt16(ascii: "(")].contains(quote) {
            let last = quote == UInt16(ascii: "(") ? UInt16(ascii: ")") : quote
            index += 1
            while index < source.count, source[index] != last { index += escapes(index, in: source) ? 2 : 1 }
            index += 1
            passSpaces()
        }
        return index < source.count && source[index] == UInt16(ascii: ")") ? index + 1 : nil
    }

    /// An address as it can stand in the link it goes in.
    private static func written(_ address: String, asIn source: [UInt16], at start: Int) -> String {
        let isPointed = source[start - 1] == UInt16(ascii: "<")
        let link = (isPointed ? "<" : "(") + address + (isPointed ? ">" : ")")
        guard end(ofAddressAt: 1, in: Array(link.utf16)) != address.utf16.count + 1 else { return address }
        return address.replacing(#/[\\()<>]/#) { "\\" + $0.output }.replacing(" ", with: "%20")
    }
}

private extension UInt16 {
    init(ascii: Unicode.Scalar) { self = UInt16(UInt8(ascii: ascii)) }
}
