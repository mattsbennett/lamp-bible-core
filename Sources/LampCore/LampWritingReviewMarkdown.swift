import Foundation

/// Review markers placed so that the Markdown around them still reads as
/// what it is.
///
/// `LampWritingReview.markedMarkdown(in:)` puts a marker at each edge of
/// a marked passage, on the grounds that a private-use character is a
/// letter to every Markdown rule. A letter is the problem. Inside a
/// link's address it is part of the address, so the link goes somewhere
/// else; between the stars of an emphasis run it stops the run being
/// one, so the stars are drawn; before a heading's `#` it stops the line
/// being a heading.
///
/// A renderer shown that Markdown draws the damage. The Mac's editor
/// page instead compares what it parsed against the document it already
/// holds and refuses the marks when they differ — so nothing is drawn
/// wrongly there, and nothing is marked either. Both are failures of the
/// one thing marks are for.
///
/// This moves each marker to the nearest place that leaves the Markdown
/// reading as it did. A marker that cannot stay where it was — inside an
/// address, which is not drawn at all — becomes a point just before,
/// which is something the writer can still reach.
///
/// Ported from the iOS app's `WritingDocumentText`, where codex took it
/// through fifteen rounds; every rule here was a round. Core because
/// both apps need it: only the shapes they draw differ.
public enum LampWritingReviewMarkdown {
    /// Each passage's place is written after its start or point marker,
    /// in private-use digits, so a passage survives Markdown dropping a
    /// marker it read as part of something else and every passage after
    /// it still names its own change.
    public static let placeEnd: Character = "\u{E01A}"
    static let placeFirst: UInt32 = 0xE010
    static let placeLast: UInt32 = 0xE019

    public static func placeDigit(_ character: Character) -> Int? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
              (placeFirst...placeLast).contains(scalar.value) else { return nil }
        return Int(scalar.value - placeFirst)
    }

    public static func isMarker(_ character: Character) -> Bool {
        character == LampWritingReview.markStart || character == LampWritingReview.markEnd
            || character == LampWritingReview.markPoint
            || placeDigit(character) != nil || character == placeEnd
    }

    public static func unmarked(_ text: String) -> String { text.filter { !isMarker($0) } }
    public static func markers(in text: String) -> String { text.filter(isMarker) }

    /// `marked` with each passage's place written after its marker.
    public static func numbered(_ marked: String) -> String {
        var out = ""
        var next = 0
        for character in marked {
            out.append(character)
            guard character == LampWritingReview.markStart
                || character == LampWritingReview.markPoint else { continue }
            for digit in String(next) {
                out.unicodeScalars.append(
                    Unicode.Scalar(placeFirst + UInt32(digit.wholeNumberValue ?? 0))!
                )
            }
            out.append(placeEnd)
            next += 1
        }
        return out
    }

    /// Where a stretch of marked text leaves the count of passages, and a
    /// passage still open at its end, from where it took them up.
    public static func passing(_ text: String, first: Int, open: Int?) -> (next: Int, open: Int?) {
        var next = first
        var open = open
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            switch character {
            case LampWritingReview.markStart, LampWritingReview.markPoint:
                let place = Self.place(after: index, in: characters)?.place ?? next
                if character == LampWritingReview.markStart { open = place }
                next = place + 1
            case LampWritingReview.markEnd:
                open = nil
            default:
                break
            }
        }
        return (next, open)
    }

    static func place(after index: Int, in characters: [Character]) -> (place: Int, end: Int)? {
        var at = index + 1
        var value = 0
        var digits = 0
        while at < characters.count, let digit = placeDigit(characters[at]) {
            value = value * 10 + digit
            digits += 1
            at += 1
        }
        guard digits > 0, at < characters.count, characters[at] == placeEnd else { return nil }
        return (value, at)
    }

    /// Markers taken out of text that is not drawn as written, sorted by
    /// where they go: passages begun and ended there as points before it;
    /// an end of one begun before it, at its end; a start of one running
    /// on past it, after it.
    public static func sortingOut(_ markers: String) -> (before: String, ending: String, after: String) {
        var before = ""
        var ending = ""
        var after = ""
        var group: String?
        for character in asPoints(markers) {
            if character == LampWritingReview.markEnd {
                ending.append(character)
            } else if character == LampWritingReview.markStart {
                group = String(character)
            } else if character == LampWritingReview.markPoint {
                group = nil
                before.append(character)
            } else if group != nil {
                group?.append(character)
                if character == placeEnd, let started = group {
                    after += started
                    group = nil
                }
            } else {
                before.append(character)
            }
        }
        if let group { after += group }
        return (before, ending, after)
    }

    /// Markers from text that is not drawn, each passage begun and ended
    /// among them made a point so it has something to reach; a start or
    /// end belonging to a passage outside them kept as it is.
    public static func asPoints(_ markers: String) -> String {
        let characters = Array(markers)
        var open: [Int] = []
        var ended: Set<Int> = []
        var closing: Set<Int> = []
        for (index, character) in characters.enumerated() {
            if character == LampWritingReview.markStart {
                open.append(index)
            } else if character == LampWritingReview.markEnd, let start = open.popLast() {
                ended.insert(start)
                closing.insert(index)
            }
        }
        var out = ""
        for (index, character) in characters.enumerated() {
            if closing.contains(index) { continue }
            out.append(ended.contains(index) ? LampWritingReview.markPoint : character)
        }
        return out
    }

    /// Markers standing between a backslash and the character it escapes
    /// moved after that character, so the escape still reads.
    public static func keepingEscapes(_ line: String) -> String {
        line.replacing(#/\\([\x{E000}-\x{E01A}]+)([!-\/:-@\[-`{-~])/#) { match in
            "\\\(match.output.2)\(match.output.1)"
        }
    }

    /// The line's inline syntax kept as it reads without markers: escapes
    /// whole, and markers stepped outside an emphasis's `*` or `_`, whose
    /// meaning hangs on what stands beside them. Repeated until nothing
    /// moves, so a run of delimiters a marker split comes back together.
    public static func keepingInlineSyntax(_ line: String) -> String {
        guard line.contains(where: isMarker) else { return line }
        // The parser judges, the hand rules repair.
        //
        // A marker is a private-use scalar, which to cmark is an
        // ordinary character like a letter — so it can turn a literal
        // `*` into a delimiter, or split a run so a real one stops
        // pairing. A parse of the *unmarked* text cannot see either:
        // it never had the marker. So the marked line is parsed too,
        // and the two readings compared.
        //
        // Where they agree the markers changed nothing and stay where
        // they are. Where they differ the hand rules below run and the
        // comparison is made again. If they still differ, the line's
        // markers become points at its start: that loses where in the
        // line each passage was, and never loses the reading.
        //
        // The design is the iOS session's. It answers the thing six
        // rounds of findings had in common — a rule that decided what
        // Markdown means by looking at the marked text.
        return repairingInlineSyntax(line)
    }

    /// A repaired line, judged — and made safe where no repair worked.
    ///
    /// Judged **once, at the end**, after every repair: the inline
    /// rules run before the link and autolink ones, so judging inside
    /// them condemned a line those later rules would have fixed. A
    /// marker breaking `<https://example.com>` was sent to the line's
    /// start as a point when the autolink rule would have put it just
    /// before the link. Found by the iOS session.
    ///
    /// Where the markers still change how the line reads, they become
    /// points — placed **after the line's own block syntax**, not at
    /// its start. Prepended, they undid the block repair that had just
    /// run: `# ~~word~~` with a marker in it became a point before the
    /// `#`, and the heading turned back into a paragraph.
    static func judged(_ line: String) -> String {
        guard line.contains(where: isMarker), !readsTheSame(line) else { return line }
        let syntax = LampMarkdownModel(parsing: unmarked(line)).blockSyntaxLength(ofLineAt: 0)
        var head = ""
        var rest = Substring(line)
        while (head as NSString).length < syntax, let character = rest.first {
            rest = rest.dropFirst()
            if !isMarker(character) { head.append(character) }
        }
        let safe = head + asPoints(markers(in: line)) + unmarked(String(rest))
        // And if even that does not read right, the line is left as the
        // repairs made it: a wrong guess at where the points go is
        // worse than the repairs' own answer.
        return readsTheSame(safe) ? safe : line
    }

    /// Whether a marked line reads as the same Markdown it does with
    /// its markers taken out: the same spans, in order, holding the
    /// same words.
    static func readsTheSame(_ marked: String) -> Bool {
        reading(of: marked) == reading(of: unmarked(marked))
    }

    /// The shape a line parses to, with the markers taken out of its
    /// words.
    ///
    /// The shape, because the rendering cannot tell a real
    /// `**strong**` from the literal stars of a run a marker split:
    /// both write back the same characters once the markers are off.
    /// And the whole shape rather than its spans alone, because an
    /// HTML entity is text to the parser, so `&l\u{E000}t;` and `&lt;`
    /// have the same spans and different words.
    private static func reading(of text: String) -> String {
        LampMarkdownModel.structure(of: text)
    }

    static func repairingInlineSyntax(_ line: String) -> String {
        var kept = keepingEscapes(line)
        for _ in 0..<8 {
            let before = kept
            kept = kept.replacing(#/([*_`])([\x{E000}-\x{E01A}]+)(\1)/#) {
                "\($0.output.1)\($0.output.3)\($0.output.2)"
            }
            kept = kept.replacing(#/\]([\x{E000}-\x{E01A}]+)\(/#) { "\($0.output.1)](" }
            kept = kept.replacing(#/!([\x{E000}-\x{E01A}]+)\[/#) { "\($0.output.1)![" }
            kept = kept.replacing(#/([^\\_*\x{E000}-\x{E01A}]|^)([\x{E000}-\x{E01A}]+)([_*]+)(?=\S)/#) {
                "\($0.output.1)\($0.output.3)\($0.output.2)"
            }
            kept = kept.replacing(#/([^\s\\_*\x{E000}-\x{E01A}])([_*]+)([\x{E000}-\x{E01A}]+)/#) {
                "\($0.output.1)\($0.output.3)\($0.output.2)"
            }
            // An HTML entity is one token to a renderer: a marker
            // anywhere inside it leaves `&lt;` showing as itself. Every
            // marker in it goes after the semicolon, wherever in it it
            // fell — a change from `&lt;` to `&gt;` marks the name, not
            // the `&` or the `;`, so rules that only looked at those two
            // ends never fired.
            // No bound on the name: `&LeftRightArrow;` is longer than
            // any guess, and the markers in it count too.
            kept = kept.replacing(#/&([A-Za-z0-9#xX\x{E000}-\x{E01A}]+);/#) { match in
                let inside = String(match.output.1)
                let name = unmarked(inside)
                guard inside != name,
                      name.wholeMatch(
                          of: #/[A-Za-z][A-Za-z0-9]*|#[0-9]{1,7}|#[Xx][0-9A-Fa-f]{1,6}/#
                      ) != nil
                else { return String(match.output.0) }
                return "&\(name);\(markers(in: inside))"
            }
            // An inline tag is not drawn either, and a marker inside one
            // leaves it showing as its characters: `<u>` is how a writing
            // stores underline, and a change of the tag alone (`<u>` to
            // `<ins>`) marks its name. Every marker in it goes after the
            // `>`, a point where the words it opens or closes stand. An
            // escaped `\<u>` is its characters, drawn, and left alone.
            let tagged = kept
            kept = kept.replacing(#/<([\/A-Za-z0-9\-\x{E000}-\x{E01A}]+)>/#) { match in
                let inside = String(match.output.1)
                let name = unmarked(inside)
                var escapes = 0
                var at = match.range.lowerBound
                while at > tagged.startIndex, tagged[tagged.index(before: at)] == "\\" {
                    escapes += 1
                    at = tagged.index(before: at)
                }
                guard escapes % 2 == 0, inside != name,
                      name.wholeMatch(of: #/\/?[A-Za-z][A-Za-z0-9\-]*/#) != nil
                else { return String(match.output.0) }
                return "<\(name)>\(markers(in: inside))"
            }
            if kept == before { break }
        }
        return kept
    }

    /// Markers inside a link's address moved out before its words, each
    /// passage as a point: in the address they are taken into where the
    /// link goes, and the change they mark has nothing to reach.
    public static func movingMarksOutOfLinks(_ line: String) -> String {
        guard line.contains(where: isMarker) else { return line }
        let escapesKept = keepingInlineSyntax(line)
        return escapesKept.replacing(
            #/(\\?)(!?)\[([^\]]*)\]\(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)/#
        ) { match in
            let address = String(match.output.4)
            guard match.output.1.isEmpty, address.contains(where: isMarker) else {
                return String(match.output.0)
            }
            let moved = sortingOut(markers(in: address))
            return "\(match.output.1)\(moved.before)\(match.output.2)"
                + "[\(match.output.3)\(moved.ending)](\(unmarked(address)))\(moved.after)"
        }
        .replacing(#/<([\x{E000}-\x{E01A}]*[A-Za-z][A-Za-z0-9+.\-\x{E000}-\x{E01A}]*:[^\s<>]*)>/#) { match in
            let link = String(match.output.1)
            guard link.contains(where: isMarker) else { return String(match.output.0) }
            let moved = sortingOut(markers(in: link))
            return moved.before + moved.ending + "<\(unmarked(link))>" + moved.after
        }
        // A bare URL is left alone. cmark-gfm reports no link for
        // one, and the editor page has `linkify` off in its
        // markdown-it, so the writer sees plain text — moving the
        // markers out cost a highlight and left a point beside the
        // line, for a link that was never there. The rule that a pipe
        // ends such a URL goes with it; there is no URL to end.
    }

    /// A line with any marker standing before its block's own syntax — a
    /// heading's `#`, a list's marker, a quote's `>`, a rule's `---` —
    /// moved after it, so the line still reads as what it is.
    public static func clearingBlockSyntax(_ line: String) -> String {
        let bare = unmarked(line)
        // The parser says how much of the line is its opening syntax,
        // rather than a pattern guessing how many `#`s, whether a `)`
        // counts after a number, and how much indentation is a list
        // and how much is code. The editor decides that with
        // CommonMark, so this does too.
        let syntax = LampMarkdownModel(parsing: bare).blockSyntaxLength(ofLineAt: 0)
        guard syntax > 0 else { return line }
        var head = ""
        var moved = ""
        var rest = Substring(line)
        // Counted in UTF-16 units, as the model reports them: a
        // Character count would stop early on any line whose syntax
        // followed a wide character.
        while (head as NSString).length < syntax, let character = rest.first {
            rest = rest.dropFirst()
            if isMarker(character) { moved.append(character) } else { head.append(character) }
        }
        return head + asPoints(moved) + rest
    }

    /// `line` with its code spans taken out, and what to put back.
    ///
    /// Taken out rather than the line cut into pieces: a link may hold
    /// a code span in its label, and a line cut at the span is a line
    /// where no rule can see that link whole — so a marker in its
    /// address stays there and the whole copy is refused. What stands
    /// in their place is a character no rule looks at and no writing
    /// holds, so the line reads to every rule as it did, less whatever
    /// the code said.
    static let codeStandIn: Character = "\u{E030}"

    static func maskingCodeSpans(_ line: String) -> (masked: String, spans: [String]) {
        guard line.contains("`") else { return (line, []) }
        var masked = ""
        var spans: [String] = []
        var rest = Substring(line)
        while let open = rest.firstMatch(of: #/`+/#) {
            let ticks = String(open.output)
            let before = rest[rest.startIndex..<open.range.lowerBound]
            let after = rest[open.range.upperBound...]
            // A backtick a backslash escapes opens nothing. Left to
            // pair with a real span later in the line, it swallowed
            // everything between — a link whose address holds markers
            // among it, which then stayed in the address. An even run
            // of backslashes is the backslashes themselves escaped.
            if before.last == "\\",
               before.dropLast().reversed().prefix(while: { $0 == "\\" }).count % 2 == 0 {
                masked += before + ticks
                rest = after
                continue
            }
            // Closed by a run of exactly the same length, as Markdown
            // has it: a longer or shorter run is other code's.
            guard let close = after.firstRange(of: ticks),
                  after[close.upperBound...].first != "`"
            else {
                masked += before + ticks
                rest = after
                continue
            }
            masked += before
            masked.append(codeStandIn)
            spans.append(ticks + after[after.startIndex..<close.lowerBound] + ticks)
            rest = after[close.upperBound...]
        }
        return (masked + rest, spans)
    }

    static func unmasking(_ line: String, _ spans: [String]) -> String {
        guard !spans.isEmpty else { return line }
        var out = ""
        var next = 0
        for character in line {
            if character == codeStandIn, next < spans.count {
                out += spans[next]
                next += 1
            } else {
                out.append(character)
            }
        }
        return out
    }

    /// Markers moved after a line's leading quote marks.
    ///
    /// Only the quote marks: inside a code block the line's own text
    /// is code, so a `-` there is a hyphen and not a list — but the
    /// `>` that carries the block is the container's, and a marker
    /// before it splits the quote in two. The narrow repair, where
    /// `clearingBlockSyntax` would be too broad.
    static func clearingQuotePrefix(_ line: String) -> String {
        guard line.contains(where: isMarker) else { return line }
        guard let match = unmarked(line).firstMatch(of: #/^(\s{0,3}(?:>\s?)+)/#) else {
            return line
        }
        let prefix = match.output.1.count
        var head = ""
        var moved = ""
        var rest = Substring(line)
        while head.count < prefix, let character = rest.first {
            rest = rest.dropFirst()
            if isMarker(character) { moved.append(character) } else { head.append(character) }
        }
        return head + asPoints(moved) + rest
    }

    /// The range a block's own ✓ asks for, reaching to the start of its
    /// first line and the end of its last over nothing but syntax.
    ///
    /// The page draws a line's syntax apart from the block's words, or not
    /// at all: a heading's `#`, a list's marker, a footnote's `[^1]:`, the
    /// emphasis or link its words open and close with. So its ✓ asks for
    /// the words alone, and a mark on the syntax stayed where no ✓ could
    /// reach it: a passage running through a footnote's label kept a
    /// sliver nobody could clear (owner, 2026-11-26).
    ///
    /// Judged by the characters standing there, not by the parser, which
    /// reads `[^1]: **Note**` as a link's definition and starts indented
    /// code after its indent. Before the words: indentation, `>`, `#`, a
    /// list's marker or number, footnote labels, the `*` `_` `~` `` ` ``
    /// `[` `!` that open emphasis, code or a link, and underline's `<u>`.
    /// After them: the same closing marks, `</u>`, `]`, and a link's
    /// `(destination)`. Anything else,
    /// a word or another table cell's `|`, stops the reach at that end,
    /// so it never takes in words the writer did not see or a neighbour's
    /// cell. A caret is left as it is: on an empty block it clears the
    /// whole mark it stands in.
    ///
    /// From a line's start it also takes the line end before it and the
    /// closing marks the line above ends with, for a place words were taken
    /// out that the page draws at the block's start. Still apart: a place
    /// the page draws at the next block's start from the end of this one's
    /// last line is taken by this ✓ too, and in a writing saved with
    /// `\r\n` endings the page does not see a blank line as one, so a place
    /// at a paragraph's end is drawn on the next paragraph, whose ✓ does not
    /// reach it.
    ///
    /// For a block's ✓ only. A selection never reaches: see the Mac's
    /// `WritingReviewSession.restoring(_:in:)`.
    public static func wholeBlock(_ range: NSRange, of text: String) -> NSRange {
        let source = text as NSString
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= source.length else { return range }
        let first = source.lineRange(for: NSRange(location: range.location, length: 0))
        let last = source.lineRange(for: NSRange(location: NSMaxRange(range) - 1, length: 0))
        var lineEnd = NSMaxRange(last)
        while lineEnd > last.location, [0x0A, 0x0D].contains(source.character(at: lineEnd - 1)) { lineEnd -= 1 }
        let before = source.substring(with: NSRange(location: first.location, length: range.location - first.location))
        var start = isOnlyOpeningSyntax(before) ? first.location : range.location
        // From a line's start, back over the line end before it and the
        // closing syntax the line above ends with: a place words were taken
        // out at the end of that line's words is drawn by the page before
        // the next words, at this block's start (its review-trace.js), so
        // this ✓ is the one beside it. Left behind, it was drawn there again
        // after every press (found reviewing the count, 2026-12-04). After a
        // blank line that line end is the blank line's own, and a place at
        // the end of the paragraph above, drawn there, is not reached. Not
        // from a blank line: a range a page sent for a loose list's item can
        // be found starting on the blank line the page does not write, and
        // the line end before that is the item above's.
        let startsBlank = source.substring(with: first).allSatisfy(\.isWhitespace)
        if start == first.location, start > 0, !startsBlank {
            let crlf = start >= 2 && source.character(at: start - 2) == 0x0D && source.character(at: start - 1) == 0x0A
            start -= crlf ? 2 : 1
            start = Self.beforeClosingSyntax(start, of: source)
        }
        let tail = NSMaxRange(range) < lineEnd
            ? source.substring(with: NSRange(location: NSMaxRange(range), length: lineEnd - NSMaxRange(range)))
            : ""
        // A closing `#` only on a heading's line; anywhere else it is a
        // character the writer sees.
        let isHeading = source.substring(with: last).drop { $0 == " " }.hasPrefix("#")
        var end = isOnlyClosingSyntax(tail, heading: isHeading) ? max(lineEnd, NSMaxRange(range)) : NSMaxRange(range)
        // A Setext heading's underline, which the page writes as a `#`.
        // Whether a line of `-` or `=` underlines this one or is a rule of
        // its own is the parser's to say: after a heading, a quote or a
        // footnote it is a rule, after `#hashtag` or inside a list item it
        // can be an underline, and each reading by hand missed one (iOS
        // session's Codex, then ours). Asked only when such a line follows.
        if end == lineEnd, NSMaxRange(last) < source.length {
            let next = source.lineRange(for: NSRange(location: NSMaxRange(last), length: 0))
            let underline = source.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines)
            if !underline.isEmpty, Set(underline).count == 1, underline.first == "=" || underline.first == "-" {
                var nextEnd = NSMaxRange(next)
                while nextEnd > next.location, [0x0A, 0x0D].contains(source.character(at: nextEnd - 1)) { nextEnd -= 1 }
                let underlines = LampMarkdownModel(parsing: text).blocks.contains {
                    $0.kind == .heading && NSIntersectionRange($0.range, last).length > 0
                        && NSMaxRange($0.range) >= nextEnd
                }
                if underlines { end = nextEnd }
            }
        }
        return NSRange(location: start, length: end - start)
    }

    private static func isOnlyOpeningSyntax(_ prefix: String) -> Bool {
        var rest = prefix
        rest = rest.replacing(#/\[\^[^\]\s]+\]:/#, with: "")
        // A style's opening tag (`<u>`, `<strong>`), drawn as nothing; an
        // escaped one, `\<u>`, is its characters.
        rest = rest.replacingOccurrences(of: "\\<", with: "x")
        rest = rest.replacing(#/(?i)<(?:u|s|del|strike|strong|b|em|i)(?:[ \t][^<>]*)?>/#, with: "")
        rest = rest.replacing(#/\d{1,9}[.)]/#, with: "")
        return rest.allSatisfy { " \t>#-+*_~`[!\\".contains($0) }
    }

    /// Where the closing syntax a line ends with at `end` begins: the
    /// marks that close emphasis or code, a style's closing tag (`</u>`,
    /// `</strong>`) unless it is escaped, and a link's `](destination)`,
    /// which the page draws nothing of. A destination or a tag is looked
    /// for only so far back, so a long line is never read whole.
    private static func beforeClosingSyntax(_ end: Int, of source: NSString) -> Int {
        let lineStart = source.lineRange(for: NSRange(location: end, length: 0)).location
        var at = end
        while at > lineStart {
            let unit = source.character(at: at - 1)
            if [0x2A, 0x5F, 0x7E, 0x60, 0x5D, 0x20, 0x09].contains(unit) {
                at -= 1
                continue
            }
            if unit == 0x3E {
                let from = max(lineStart, at - 16)
                let open = source.range(of: "<", options: .backwards, range: NSRange(location: from, length: at - from))
                if open.location != NSNotFound,
                   LampProse.styleTag(source.substring(with: NSRange(location: open.location, length: at - open.location)))?.opens == false,
                   !isEscaped(open.location, in: source) {
                    at = open.location
                    continue
                }
            }
            if unit == 0x29 {
                let from = max(lineStart, at - 2_048)
                let open = source.range(of: "](", options: .backwards, range: NSRange(location: from, length: at - from))
                if open.location != NSNotFound,
                   isOnlyClosingSyntax(source.substring(with: NSRange(location: open.location, length: end - open.location)), heading: false) {
                    at = open.location
                    continue
                }
            }
            break
        }
        return at
    }

    /// Whether the character at `index` follows an odd run of backslashes.
    private static func isEscaped(_ index: Int, in source: NSString) -> Bool {
        var backslashes = 0
        var at = index
        while at > 0, source.character(at: at - 1) == 0x5C {
            backslashes += 1
            at -= 1
        }
        return backslashes % 2 == 1
    }

    private static func isOnlyClosingSyntax(_ suffix: String, heading: Bool) -> Bool {
        let rest = suffix.replacing(#/\]\([^()\s]*(?:\s+"[^"]*")?\)/#, with: "")
            .replacing(#/(?i)<\/(?:u|s|del|strike|strong|b|em|i)[ \t]*>/#, with: "")
        return rest.allSatisfy { " \t*_~`]".contains($0) || (heading && $0 == "#") }
    }

    /// A range a surface gave back, reaching to the start of its line
    /// where only that line's own block syntax stands before it.
    ///
    /// The inverse of `clearingBlockSyntax`'s move. A change to block
    /// syntax alone — `Title` becoming `# Title`, a line becoming a
    /// list item or a quotation — is drawn as a point after the syntax,
    /// since a marker before it would stop the line being what it now
    /// is. The mark itself is still on the `#`. So a surface stepping
    /// to that point and asking to clear or put back sends a range
    /// beginning after the syntax, which touches no mark at all, and
    /// nothing happens — twice over, since the writer tries again.
    ///
    /// Found by the iOS session; both apps' selections meet it.
    public static func takingInSyntax(_ range: NSRange, of text: String) -> NSRange {
        let source = text as NSString
        guard range.location <= source.length else { return range }
        let line = source.lineRange(for: NSRange(location: range.location, length: 0))
        guard range.location > line.location else { return range }
        // The parser again: the range reaches back only where what
        // stands before it on the line is exactly that line's own
        // opening syntax.
        let syntax = LampMarkdownModel(parsing: text).blockSyntaxLength(ofLineAt: range.location)
        guard syntax > 0, line.location + syntax == range.location else { return range }
        return NSRange(
            location: line.location, length: range.length + (range.location - line.location)
        )
    }

    /// A range reaching outward over the emphasis delimiters against
    /// its edges.
    ///
    /// The inline counterpart of `takingInSyntax`. When the assistant
    /// puts `red dog` in bold, what it changed is the two runs of `**`,
    /// and placement moves their marks to the words' edges — so a clear
    /// of the paragraph, or of a selection of `red dog`, sends a range
    /// covering the words and not the delimiters the marks are on. The
    /// delimiters stay marked, the count does not move, and the writer
    /// has no way to clear what they can see is highlighted.
    ///
    /// Suggested by the iOS session, in their words: the inline
    /// counterpart of what this already does for block syntax.
    /// A range reaching outward over the emphasis delimiters that
    /// enclose it, as the parser sees them.
    ///
    /// When the assistant puts `red dog` in bold, what it changed is
    /// the two runs of `**`, and placement moves their marks to the
    /// words' edges — so a clear of the words sends a range covering
    /// them and not the delimiters the marks sit on. The delimiters
    /// stay marked, the count does not move, and the writer has no way
    /// to clear what they can plainly see highlighted.
    ///
    /// Six hand-written versions of this were wrong, each taking in a
    /// delimiter belonging to text the writer never selected: a run
    /// that merely matched rather than paired, a literal run inside a
    /// code span, an escaped run, a caret, a list bullet, a nested
    /// emphasis. Each was one case narrower than the problem. The
    /// parser decides it now: a span's delimiters come in only when
    /// the selection covers that span's whole content. Covering, not
    /// merely falling inside — a selection within a span would
    /// otherwise widen to the span and sweep everything else it holds,
    /// so clearing ` three` in `**one *two* three**` would reach the
    /// outer `**` and take the inner `*two*` with it. A caret is left
    /// alone; `takingInSyntax` has the rule for a point.
    public static func takingInDelimiters(_ range: NSRange, of text: String) -> NSRange {
        guard range.length > 0 else { return range }
        let source = text as NSString
        guard range.location >= 0, NSMaxRange(range) <= source.length else { return range }
        // Never less than it was given. Returning the one span found
        // would discard the rest of the selection: asked for the whole
        // of `**one** middle **two**` it answered `**one**`, turning a
        // complete clear into a partial one and leaving the rest
        // unread. Every span the selection covers is taken in, and the
        // answer is the union with the selection itself.
        let model = LampMarkdownModel(parsing: text)
        var result = range
        for inline in model.coveredInlines(by: range)
        where inline.kind != .link && inline.kind != .image {
            result = NSUnionRange(result, inline.range)
        }
        // And never across a line. A clear is asked for within one,
        // and a span the parser reports across two would otherwise
        // widen it into text the writer never saw selected.
        let line = source.lineRange(for: range)
        return NSIntersectionRange(result, line).length >= range.length
            ? NSIntersectionRange(result, line)
            : range
    }

    /// Both reaches at once: a changed heading and a changed emphasis
    /// are the same kind of trouble.
    public static func takingInSyntaxAndDelimiters(
        _ range: NSRange, of text: String
    ) -> NSRange {
        takingInSyntax(takingInDelimiters(range, of: text), of: text)
    }

    /// Marked Markdown a renderer can be given: every marker moved to a
    /// place that leaves the Markdown reading as it did without them.
    ///
    /// `numbering` writes each passage's place after its marker, which a
    /// surface wants if it draws whatever it parses: a marker the parser
    /// drops anyway would otherwise leave every passage after it naming
    /// the wrong change. A surface that compares what it parsed against
    /// the document it holds, and refuses the marks when they differ,
    /// needs none of that — it is never drawing from a copy a marker was
    /// dropped from — and the extra characters would only be more for it
    /// to strip.
    public static func drawable(_ marked: String, numbering: Bool = true) -> String {
        // The block pass first: moving a marker past a heading's `#` can
        // leave it between a word and the underscore that opened an
        // emphasis, which the inline pass then puts right. The other way
        // round the block pass undoes the inline one's work, and no
        // amount of stripping markers afterwards repairs a parse.
        // A marked rule is left as it is, and the surface makes of it
        // what it can.
        //
        // A rule may hold nothing but its own character and spaces, so
        // there is no place on its line for a marker, and every place
        // off it belongs to another line: appended to the one before,
        // the markers end a fence that was closing, break a rule that
        // was already placed, or stand before a list's dash and make it
        // a paragraph. Each of those breaks a line that was correct to
        // save one that cannot be, and a surface comparing what it
        // parsed then refuses the lot — so a marked rule took every
        // other mark in the writing down with it.
        //
        // Left alone, the rule itself draws as a paragraph of hyphens
        // on a surface that redraws the Markdown, and is refused whole
        // on one that checks. Both are poor; neither spreads.
        // Code is drawn as it is written, so none of these rules apply
        // inside it: a link in a code span is text, not a link, and a
        // marker moved out of its address leaves the changed word with
        // no mark and a point beside the line. Found by the iOS
        // session, marking `new` in `curl https://x.com/new`.
        // The parser says what is code, rather than a fence tracker
        // and a span scanner written here. Six rounds of review found
        // six ways a hand-written reader of this disagrees with the
        // page about what the writer sees; the page reads CommonMark,
        // so this does too.
        let text = numbering ? numbered(marked) : marked
        let bare = unmarked(text)
        let model = LampMarkdownModel(parsing: bare)
        // A code *block* takes its whole line out of every rule. An
        // inline span does not: a line may hold a span and a link, and
        // the link still needs putting right — the span is held aside
        // for that, not used to skip the line.
        let blocks = model.blocks.filter { $0.kind == .codeBlock }.map(\.range)
        var lines: [String] = []
        var separators: [String] = []
        // Where each line of the bare text begins, to ask the model
        // about it.
        var bareStart = 0
        // Split by scalar on CR, LF and CRLF, as the model does, and
        // carry each line's own separator so rejoining writes the
        // document's endings back unchanged. Splitting on `"\n"` alone
        // ran a paragraph and the block after it together where the
        // endings were bare CRs, and the line the model was asked
        // about was not the line being repaired.
        let split = LampMarkdownModel.linesWithEndings(of: text)
        separators = split.map(\.ending)
        for (line, ending) in split {
            let bareLine = unmarked(line)
            let length = (bareLine as NSString).length
            let lineRange = NSRange(location: bareStart, length: max(length, 1))
            bareStart += length + (ending as NSString).length
            // A line any code covers is drawn as it was written: a link
            // inside it is text, not a link, and a marker moved out of
            // its address would leave the changed word unmarked and a
            // point beside the line.
            if blocks.contains(where: { NSIntersectionRange($0, lineRange).length > 0 }) {
                // The code is left as written, but the container
                // syntax around it is still repaired: a marker before
                // the `>` of a quoted fenced block's content line
                // splits the quote, where it used to move after the
                // `> `. Only what the code itself holds is untouched.
                // Found by the iOS session.
                lines.append(clearingQuotePrefix(line))
                continue
            }
            let (masked, spans) = maskingCodeSpans(clearingBlockSyntax(line))
            lines.append(unmasking(movingMarksOutOfLinks(masked), spans))
        }
        // Judged by paragraph, not by line.
        //
        // A span may cross lines — `_one\ntwo_` — and markers outside
        // it make the underscores intraword, which loses the emphasis.
        // Each half reads soundly on its own, so a line-by-line judge
        // sees nothing wrong. The iOS session found it.
        return judgingParagraphs(of: lines, separators: separators, against: model)
    }

    /// The repaired lines, judged in the groups the parser says belong
    /// together.
    static func judgingParagraphs(
        of lines: [String], separators: [String], against model: LampMarkdownModel
    ) -> String {
        var out = lines
        // Lines and blocks walked together, one index each. Asking
        // every block about every line was quadratic, and every
        // `drawable` paid it even where a single passage was marked —
        // on a Debug build, which is what the phone runs, a long
        // writing would feel it. Found by the iOS session.
        let ordered = model.blocks
            .filter { $0.kind == .paragraph || $0.kind == .codeBlock }
            .sorted { $0.range.location < $1.range.location }
        // Split the way the model splits, which is by Unicode scalar
        // on CR, LF and CRLF. Splitting on `"\n"` alone ran a
        // paragraph and the fenced block after it together as one
        // entry, and the lookup then took the first paragraph that
        // entry met — so a paragraph needing the fallback hoisted
        // markers out of the code block with it, losing the code's
        // highlight. The same fault as the line splitter's, a third
        // time. Found by the iOS session.
        let bareLines = LampMarkdownModel.lines(of: model.text).map(\.line)
        // Rejoined with each line's own ending, so a document written
        // with CRs keeps them.
        func rejoin(_ pieces: [String]) -> String {
            pieces.enumerated()
                .map { $0.element + (separators.indices.contains($0.offset) ? separators[$0.offset] : "") }
                .joined()
        }
        var block = 0
        var group: [Int] = []
        var current: Int?

        func settle() {
            defer { group = [] }
            guard group.count > 1 else {
                if let only = group.first { out[only] = judged(out[only]) }
                return
            }
            // Nothing marked, nothing to judge. Parsing is the cost
            // here and most paragraphs carry no marker at all.
            guard group.contains(where: { out[$0].contains(where: isMarker) }) else { return }
            guard !readsTheSame(group.map { out[$0] }.joined(separator: "\n")) else { return }
            let perLine = group.map { judged(out[$0]) }
            func keepPerLine() {
                for (offset, index) in group.enumerated() { out[index] = perLine[offset] }
            }
            guard !readsTheSame(perLine.joined(separator: "\n")) else { return keepPerLine() }
            // Every marker in the paragraph becomes a point, placed
            // **after the first line's own opening syntax**.
            // Prepended, they undo the block repair that has just run:
            // a marker before a `- ` turns the list into text. That is
            // the same fault as the per-line fallback's, which I had
            // already fixed there and then wrote again here.
            let first = group[0]
            let syntax = LampMarkdownModel(parsing: unmarked(out[first]))
                .blockSyntaxLength(ofLineAt: 0)
            var head = ""
            var rest = Substring(out[first])
            while (head as NSString).length < syntax, let character = rest.first {
                rest = rest.dropFirst()
                if !isMarker(character) { head.append(character) }
            }
            let all = group.map { markers(in: out[$0]) }.joined()
            var pointed = group.map { unmarked(out[$0]) }
            pointed[0] = head + asPoints(all) + unmarked(String(rest))
            // And checked, as the per-line fallback is: a wrong guess
            // at where the points go is worse than the repairs' answer.
            guard readsTheSame(pointed.joined(separator: "\n")) else { return keepPerLine() }
            for (offset, index) in group.enumerated() { out[index] = pointed[offset] }
        }

        var lineStart = 0
        for number in lines.indices {
            let length = ((bareLines.indices.contains(number) ? bareLines[number] : "") as NSString)
                .length
            let at = NSRange(location: lineStart, length: max(length, 1))
            lineStart += length + 1
            while block < ordered.count, NSMaxRange(ordered[block].range) <= at.location {
                block += 1
            }
            let here = block < ordered.count
                && NSIntersectionRange(ordered[block].range, at).length > 0
                ? ordered[block].kind : nil
            // Code is drawn as written and was never repaired, so it is
            // never judged: judging it moved markers a fence's own
            // content had every right to hold.
            if here == .codeBlock {
                if !group.isEmpty { settle() }
                current = nil
                continue
            }
            let paragraph = here == .paragraph ? block : nil
            if paragraph != current, !group.isEmpty { settle() }
            current = paragraph
            if paragraph != nil {
                group.append(number)
            } else {
                out[number] = judged(out[number])
            }
        }
        if !group.isEmpty { settle() }
        return rejoin(out)
    }
}

extension LampWritingReviewMarkdown {
    /// Markers placed, and the order the passages ended up in.
    ///
    /// Placing can put two passages in the other order — a change to a
    /// link's words and a change to where it points, when the second
    /// one's markers come out of the address and go before the first.
    /// A surface that pairs what it is handed with the passages it finds,
    /// in order, then gives each the other's change.
    ///
    /// `numbered` lets a surface read each passage's own place out of
    /// the text, and that is right for one that draws whatever it
    /// parses. A surface that cannot be taught the places does not have
    /// to be: the order is worked out here, by placing the numbered
    /// copy, reading the places off it, and taking them out again. What
    /// it is handed is the plain placed Markdown it already understands,
    /// and the caller hands its own per-passage things over in `order`.
    ///
    /// `order` holds, for each passage in the placed text, which passage
    /// of the original it is.
    public static func placed(_ marked: String) -> (markdown: String, order: [Int]) {
        let drawn = drawable(marked, numbering: true)
        var order: [Int] = []
        var plain = ""
        let characters = Array(drawn)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == LampWritingReview.markStart || character == LampWritingReview.markPoint,
               let found = place(after: index, in: characters) {
                plain.append(character)
                order.append(found.place)
                index = found.end + 1
                continue
            }
            // A place that is not there to read leaves the passage in
            // the order it stands, which is what an unplaced copy does.
            if character == LampWritingReview.markStart || character == LampWritingReview.markPoint {
                order.append(order.count)
            }
            plain.append(character)
            index += 1
        }
        return (plain, order)
    }

    /// `things`, one to each passage of the original, put in the order
    /// the placed text's passages stand. Short or long lists are left
    /// alone: a caller whose things do not match its passages is one
    /// this cannot help, and guessing would pair them wrongly.
    public static func reordered<T>(_ things: [T], by order: [Int]) -> [T] {
        guard things.count == order.count, Set(order) == Set(0..<things.count) else {
            return things
        }
        return order.map { things[$0] }
    }
}
