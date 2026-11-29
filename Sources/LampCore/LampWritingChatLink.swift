import Foundation

/// A link an agent writes in a writing's chat, read the way the writer reads
/// the writing (`Documentation/WritingChatLinksPlan.md`).
///
/// Agents link the workspace's files by name and cite lines: Antigravity
/// writes `[draft.md](file:///…/draft.md#L36)` and `[L36](…#L36)`, others
/// `draft.md:36`. The writer sees neither: documents by their tab names, and
/// no line numbers anywhere. So a label that is a file's name is shown as
/// the tab's name, and one that is only a line as ¶. The reply as the agent
/// wrote it is kept; only how it is drawn changes, the same way in both
/// apps.
public enum LampWritingChatLink {
    /// What a link points at: a path, absolute or relative to the
    /// workspace, and the lines it cites, if any, counted from 1.
    public struct Target: Equatable, Sendable {
        public let path: String
        public let lines: ClosedRange<Int>?

        public init(path: String, lines: ClosedRange<Int>?) {
            self.path = path
            self.lines = lines
        }
    }

    /// The target a link's destination names, or nil for one that names no
    /// file: a web link, a mail link, an empty one.
    ///
    /// Read as text, not through `URL` alone: `draft.md:36` reads to `URL`
    /// as the scheme `draft.md`. Lines come from a fragment (`#L36`,
    /// `#L134-L136`, `#L36C2`) or a trailing `:36`, `:36:3` or `:134-136`.
    public static func target(of destination: String) -> Target? {
        var text = destination.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("<"), text.hasSuffix(">") { text = String(text.dropFirst().dropLast()) }
        guard !text.isEmpty else { return nil }

        var fragmentLines: ClosedRange<Int>?
        if let hash = text.lastIndex(of: "#") {
            let fragment = String(text[text.index(after: hash)...])
            fragmentLines = lines(inFragment: fragment.removingPercentEncoding ?? fragment)
            text = String(text[..<hash])
        }

        var path: String
        if text.lowercased().hasPrefix("file:") {
            guard let url = URL(string: text) ?? URL(string: text.addingPercentEncoding(
                withAllowedCharacters: .urlFragmentAllowed) ?? ""),
                  url.isFileURL, isLocal(url)
            else { return nil }
            // Still encoded: an encoded `:` is part of a name, not a line.
            path = url.path(percentEncoded: true)
        } else {
            // Any other scheme is not a file's: `https:`, `mailto:`, `tel:5551234`,
            // `com.example.notes:/entry`. A colon before any slash is one,
            // unless it follows a file's name and a line follows it: `draft.md:36`.
            if let colon = text.firstIndex(of: ":"), !text[..<colon].contains("/") {
                let after = text[text.index(after: colon)...]
                let isLine = text[..<colon].contains(".")
                    && after.range(of: #"^\d+(?:(?:[-–:]|%E2%80%93)\d+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil
                guard isLine else { return nil }
            }
            // `//host/…` names a host, not a path on this machine, and
            // `com.example.notes://…` is a scheme with dots in it.
            guard !text.hasPrefix("//"), !text.lowercased().hasPrefix("%2f") else { return nil }
            if let scheme = text.range(of: "://"), !text[..<scheme.lowerBound].contains("/") { return nil }
            path = text
        }

        // An en dash in a range arrives encoded: `:134%E2%80%93136`.
        path = path.replacingOccurrences(of: "%E2%80%93", with: "–", options: .caseInsensitive)
        var suffixLines: ClosedRange<Int>?
        if let range = path.range(of: #":(\d+)(?:[-–:](\d+))?$"#, options: .regularExpression) {
            let numbers = path[range].dropFirst()
                .split(whereSeparator: { $0 == "-" || $0 == "–" || $0 == ":" }).compactMap { Int($0) }
            // `:36:3` is a line and a column; `:134-136` is lines.
            let isRange = path[range].contains("-") || path[range].contains("–")
            if let first = numbers.first {
                let last = isRange && numbers.count == 2 ? numbers[1] : first
                suffixLines = first <= last ? first...last : nil
            }
            path = String(path[..<range.lowerBound])
        }
        // Decoded once its lines are off it, and `./` is the workspace itself.
        path = path.removingPercentEncoding ?? path
        let wasRelative = !path.hasPrefix("/")
        while path.hasPrefix("./") { path.removeFirst(2) }
        // `.//Volumes/…` is still relative.
        if wasRelative, path.hasPrefix("/") { return nil }
        guard !path.isEmpty else { return nil }
        return Target(path: path, lines: fragmentLines ?? suffixLines)
    }

    /// `L36`, `L134-L136`, `L134-136`, `L36C2`: GitHub's form, which agents
    /// copy.
    static func lines(inFragment fragment: String) -> ClosedRange<Int>? {
        // A line, its column if any, then the same for the range's end.
        guard let regex = try? NSRegularExpression(
            pattern: #"^L(\d+)(?:C\d+)?(?:[-–]L?(\d+)(?:C\d+)?)?$"#, options: .caseInsensitive
        ) else { return nil }
        let ns = fragment as NSString
        guard let match = regex.firstMatch(in: fragment, range: NSRange(location: 0, length: ns.length)),
              let first = Int(ns.substring(with: match.range(at: 1)))
        else { return nil }
        let end = match.range(at: 2)
        let last = end.location == NSNotFound ? first : (Int(ns.substring(with: end)) ?? first)
        return first <= last ? first...last : nil
    }

    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host, !host.isEmpty else { return true }
        return host.lowercased() == "localhost"
    }

    // MARK: Labels

    /// How a link's label is drawn.
    public enum Label: Equatable, Sendable {
        /// As the agent wrote it.
        case asWritten
        /// The document's tab name in place of its file name.
        case documentName(String)
        /// ¶, for a label that only cites a line, with the document's tab
        /// name to say where it leads.
        case place(in: String)
    }

    /// The mark a line-only label is drawn as.
    public static let placeMark = "¶"

    /// How to draw `text`, a label linking to `document`, whose tab is named
    /// `tabName`. Only a label that is exactly the document's file name, or
    /// only a line, is changed: "L36 of the outline" says something else
    /// and is left as written.
    public static func label(_ text: String, document relativePath: String, tabName: String) -> Label {
        let label = text.trimmingCharacters(in: .whitespaces)
        if isLineLabel(label) { return .place(in: tabName) }
        let fileName = (relativePath as NSString).lastPathComponent
        let bare = label.replacingOccurrences(of: #"(:\d+(?:[-–:]\d+)?|#L\d+(?:[-–]L?\d+)?)$"#, with: "", options: .regularExpression)
        if bare == relativePath || bare == fileName { return .documentName(tabName) }
        return .asWritten
    }

    /// Whether a label only cites a line: `L36`, `L134–136`, `line 36`,
    /// `lines 36–40`, `Line 36`, `ll. 36-40`.
    public static func isLineLabel(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).range(
            of: #"^(?:L|lines?|ll?\.)\s*\d+(?:\s*[-–]\s*L?\d+)?$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    // MARK: Read without the workspace

    /// The writing's own document a link in its chat names, read as a
    /// device that holds no workspace has to read it, the phone: an absolute
    /// path by the Mac's layout alone, `…/AgentWorkspaces/Writing/<folder>/<file>`,
    /// and a relative one, which is the workspace's, as a bare file name.
    /// Only a document beside the writing, `draft.md` or a Markdown or text
    /// file; a source in `context/`, a hidden file or anything deeper is nil.
    public static func writingDocument(of target: Target) -> String? {
        let parts = target.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let file = parts.last else { return nil }
        // The file, then where it sits: directly in a writing's folder.
        if target.path.hasPrefix("/") {
            guard let at = parts.lastIndex(where: { $0 == "AgentWorkspaces" }),
                  parts.count == at + 4, parts[at + 1] == "Writing"
            else { return nil }
        } else {
            guard parts.count == 1 else { return nil }
        }
        let ext = (file as NSString).pathExtension.lowercased()
        guard !file.hasPrefix("."), ["md", "markdown", "txt", "text"].contains(ext) else { return nil }
        return file
    }

    /// The name a writing's document is shown by: "Main Prose" for the
    /// writing itself, its tab's title for the rest.
    public static func tabName(of relativePath: String) -> String {
        relativePath == "draft.md" ? "Main Prose" : LampWorkspaceDocumentTitle.formatted(relativePath)
    }

    // MARK: Places

    /// Where a linked place is in `text`: the label's words, found as the
    /// writer would read them, at the copy nearest the cited line; failing
    /// that, the cited line as the text now stands; failing that, nil.
    ///
    /// Words before lines, because lines move: the reply was written about
    /// the document as it was, and the writer has typed since. A label of
    /// fewer than four letters, or only a line, is no words to look for.
    public static func place(words: String?, lines: ClosedRange<Int>?, in text: String) -> NSRange? {
        let cited = lines.flatMap { range(ofLines: $0, in: text) }
        if let words = searchable(words) {
            // A soft wrap is a space to the reader: each line break or tab
            // is one, unit for unit, so offsets stay the text's.
            let haystack = String(String.UnicodeScalarView(comparable(text).unicodeScalars.map {
                $0 == "\n" || $0 == "\r" || $0 == "\t" ? " " : $0
            })) as NSString
            var found: [NSRange] = []
            var from = 0
            while from < haystack.length {
                let match = haystack.range(
                    of: words, options: [.caseInsensitive, .diacriticInsensitive],
                    range: NSRange(location: from, length: haystack.length - from)
                )
                guard match.location != NSNotFound else { break }
                found.append(match)
                // One on, not past it: a copy can start inside the last one.
                from = match.location + 1
            }
            // Nearest the cited lines, and on them counts as nearest of all.
            let anchor = cited ?? found.first.map { NSRange(location: $0.location, length: 0) }
            if let anchor, let nearest = found.min(by: { distance($0, anchor) < distance($1, anchor) }) {
                return nearest
            }
        }
        return cited
    }

    /// How far a match starts from a range of the text: none within it.
    static func distance(_ match: NSRange, _ range: NSRange) -> Int {
        if match.location < range.location { return range.location - match.location }
        return max(0, match.location - NSMaxRange(range))
    }

    /// The label as words to find: emphasis marks and a trailing ellipsis
    /// gone, quotes made plain, spaces collapsed; nil if too little is left.
    static func searchable(_ words: String?) -> String? {
        guard let words, !isLineLabel(words), words != placeMark else { return nil }
        var text = comparable(words)
            .replacingOccurrences(of: #"[*_`]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Quotes around it first, then an ellipsis it ends on: `“The …”`.
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count > 2 { text = String(text.dropFirst().dropLast()) }
        text = text.replacingOccurrences(of: #"(\.\.\.|…)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text.filter(\.isLetter).count >= 4 ? text : nil
    }

    /// Curly quotes as straight ones, one UTF-16 unit for one, so offsets in
    /// the result are offsets in what it came from.
    static func comparable(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar -> Unicode.Scalar in
            switch scalar {
            case "\u{2018}", "\u{2019}", "\u{201B}": "'"
            case "\u{201C}", "\u{201D}", "\u{201F}": "\""
            default: scalar
            }
        }))
    }

    // MARK: Lines

    /// The range of `text`, in UTF-16 units, that `lines` cover, counted
    /// from 1, each line without its line break. A line past the end is
    /// clamped to the last; line 0 or a text with fewer lines than the
    /// first asked for is nil.
    public static func range(ofLines lines: ClosedRange<Int>, in text: String) -> NSRange? {
        guard lines.lowerBound >= 1 else { return nil }
        let units = Array(text.utf16)
        var starts = [0]
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit == 0x0D, index + 1 < units.count, units[index + 1] == 0x0A {
                starts.append(index + 2)
                index += 2
                continue
            }
            if unit == 0x0A || unit == 0x0D { starts.append(index + 1) }
            index += 1
        }
        guard lines.lowerBound <= starts.count else { return nil }
        let first = starts[lines.lowerBound - 1]
        let lastLine = min(lines.upperBound, starts.count)
        var end = lastLine < starts.count ? starts[lastLine] : units.count
        // Without the line break that ends it.
        if end > first, end <= units.count, lastLine < starts.count {
            end -= 1
            if end > first, units[end] == 0x0A, units[end - 1] == 0x0D { end -= 1 }
        }
        return NSRange(location: first, length: max(0, end - first))
    }
}
