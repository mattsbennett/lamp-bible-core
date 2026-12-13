#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampModuleKit

enum LampDictionaryArticleParts {
    private typealias Page = LampAgentDictionaryArticle

    private struct Line {
        let block: Int
        let index: Int
        let isHeading: Bool
        let text: String
    }

    static func page(
        of article: LampDictionaryArticle, from cursor: String?, budget: Int
    ) throws -> LampAgentDictionaryArticle {
        try Task.checkCancellation()
        let summary = article.summary
        // Bind a position to the stored spellings and the edition it came from.
        var hash = SHA256()
        hash.update(data: Data("\(summary.moduleID)\0\(summary.key)\0".utf8))
        hash.update(data: Data((article.blocksJSON ?? "").utf8))
        let stamp = Data(hash.finalize()).base64EncodedString()
        func position(_ block: Int, _ index: Int) -> String { "\(stamp).\(block).\(index)" }

        var start = 0
        var offset = 0
        if let cursor {
            guard cursor.utf8.count <= 100 else { throw LampAgentError.invalidArticleCursor }
            let fields = cursor.split(separator: ".")
            guard fields.count == 3, let block = Int(fields[1]), let index = Int(fields[2]),
                  article.blocks.indices.contains(block), index >= 0,
                  position(block, index) == cursor else { throw LampAgentError.invalidArticleCursor }
            start = block
            offset = index
        }

        var headings: [Page.Heading] = []
        if cursor == nil {
            var remaining = budget
            for (number, block) in article.blocks.enumerated() {
                try Task.checkCancellation()
                if block.type == "heading", let title = block.content?.text {
                    remaining -= title.utf16.count
                    if remaining < 0 { break }
                    headings.append(.init(title: title, level: block.level ?? 1, block: number))
                    if headings.count == 200 { break }
                }
            }
        }

        // Keep one line beyond what could fit, to know where to resume.
        var lines: [Line] = []
        var units = 0
        blocks: for number in start..<article.blocks.count {
            try Task.checkCancellation()
            let block = article.blocks[number]
            let drawn = LampBookDrawnText.lines(of: block, figures: .asParts)
            if cursor != nil && number == start && !drawn.indices.contains(offset) {
                throw LampAgentError.invalidArticleCursor
            }
            for index in drawn.indices.dropFirst(offset) {
                let text = LampBookDrawnText.projectedLine(drawn[index])
                guard !text.isEmpty else { continue }
                lines.append(Line(block: number, index: index, isHeading: block.type == "heading", text: text))
                if units >= budget { break blocks }
                units += text.utf16.count + 1
            }
            offset = 0
        }

        // Budget the printed JSON in UTF-16 code units, including escapes and
        // the cursor. A pointed Hebrew letter can take several units.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func fits(_ page: Page) throws -> Bool {
            try Task.checkCancellation()
            return String(decoding: try encoder.encode(page), as: UTF8.self).utf16.count <= budget
        }
        func reply(_ count: Int, titles: Int, cut: Int? = nil) -> Page {
            let next = count < lines.count ? position(lines[count].block, lines[count].index) : nil
            return Page(
                moduleID: summary.moduleID, key: summary.key, title: summary.title, division: summary.division,
                headings: cursor == nil ? Array(headings.prefix(titles)) : nil,
                parts: parts(lines.prefix(count), cut: cut), next: next
            )
        }

        // A few final words can take less room than the cursor they replace.
        if units <= budget {
            let whole = reply(lines.count, titles: headings.count)
            if try fits(whole) { return whole }
        }
        let first = min(1, lines.count)
        let minimum: Int
        if try fits(reply(first, titles: 0)) {
            minimum = first
        } else if lines.count > 1, units <= budget, try fits(reply(lines.count, titles: 0)) {
            minimum = lines.count
        } else {
            guard let line = lines.first else { throw LampAgentError.articleMetadataTooLarge }
            // Try only whole Characters so a cut keeps each letter with its marks.
            let length = try longest(upTo: min(budget, line.text.count)) {
                try fits(reply(1, titles: 0, cut: $0))
            }
            guard length > 0 else { throw LampAgentError.articleMetadataTooLarge }
            return reply(1, titles: 0, cut: length)
        }
        let titles = try longest(upTo: headings.count) { try fits(reply(minimum, titles: $0)) }
        let count = try longest(upTo: lines.count) { try fits(reply($0, titles: titles)) }
        return reply(count, titles: titles)
    }

    // A heading starts a part. A continuation starts at its first unread line.
    private static func parts(_ lines: ArraySlice<Line>, cut: Int?) -> [Page.Part] {
        var remaining = lines
        var result: [Page.Part] = []
        while let first = remaining.first {
            let heading = first.isHeading ? first.text : nil
            if first.isHeading { remaining = remaining.dropFirst() }
            let body = remaining.prefix { !$0.isHeading }
            var text = body.map(\.text).joined(separator: "\n")
            var title = heading
            if let cut {
                if first.isHeading { title = String(first.text.prefix(cut)) }
                else { text = String(first.text.prefix(cut)) }
            }
            result.append(.init(heading: title, block: first.block, text: text, wasTruncated: cut == nil ? nil : true))
            remaining = remaining.dropFirst(body.count)
        }
        return result
    }

    /// Try the whole run first. Its last line may save the space of a cursor.
    private static func longest(upTo end: Int, fits: (Int) throws -> Bool) rethrows -> Int {
        if try fits(end) { return end }
        var low = 0
        var high = end
        while high - low > 1 {
            let middle = (low + high) / 2
            if try fits(middle) { low = middle } else { high = middle }
        }
        return low
    }
}
