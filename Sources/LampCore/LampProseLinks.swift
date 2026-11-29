import Foundation

public extension LampProse {
    /// Every link a reader of these blocks can tap, in reading order: each
    /// run's `link`, through headings, paragraphs, quotes, list items, a
    /// table's headers and rows, and footnotes. Code, raw HTML, a recording,
    /// a picture and a rule are drawn as no link. The URL is the one the
    /// reader holds, built once by the reader (`LampProse`), so whoever
    /// checks a writing's links checks what a reader opens, not a reading of
    /// the Markdown of its own (decision 0073). A link drawn across runs, as
    /// one word of it emphasised, is listed once a run.
    static func links(in blocks: [LampProseBlock]) -> [URL] {
        var found: [URL] = []
        func read(_ text: LampProseText) {
            for run in text.text.runs {
                if let url = run.link { found.append(url) }
            }
        }
        func walk(_ blocks: [LampProseBlock]) {
            for block in blocks {
                // Every case named, so a new one is decided before it builds.
                switch block {
                case .heading(_, let text): read(text)
                case .paragraph(let text): read(text)
                case .quote(let inner): walk(inner)
                case .list(_, _, let items): for item in items { walk(item.blocks) }
                case .table(let headers, let rows):
                    headers.forEach(read)
                    rows.forEach { $0.forEach(read) }
                case .footnote(_, let inner): walk(inner)
                case .code, .html, .audio, .picture, .rule: break
                }
            }
        }
        walk(blocks)
        return found
    }
}
