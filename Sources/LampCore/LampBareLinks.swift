import Foundation

/// The web and email addresses written out in drawn text, to be tapped.
///
/// The writer's editor reads Markdown with linkify off, so a bare address is
/// words to it, and core reads it the same way (`LampProse`): what a file
/// says, and where review marks fall in it, never depend on this. This is
/// only for drawing. A reader shows the text as it reads, then makes each
/// address written out in it something to tap, as a reader of anything
/// expects to.
///
/// It works on the text as drawn, so it knows nothing of Markdown, review
/// marks or code. The caller says which ranges are already spoken for (a
/// link the writer made, a passage to review, code), and an address is
/// linked only where it isn't. Each part linked opens the whole address, so
/// one cut by a review mark still goes where it says.
public enum LampBareLinks {
    /// One address found, where it stands in the text (UTF-16) and what it
    /// opens.
    public struct Address: Equatable, Sendable {
        public let range: NSRange
        public let url: URL

        public init(range: NSRange, url: URL) {
            self.range = range
            self.url = url
        }
    }

    /// The addresses written out in `text`, after GitHub's rules for them
    /// (GFM's extended autolinks), which err towards leaving words alone.
    ///
    /// The text is read a word at a time (a run between spaces), each word
    /// once, and a word is linked only where the whole of it, less the
    /// sentence's punctuation around it, is an address: a web address that
    /// begins `https://`, `http://` or `www.` and names a host with a dot in
    /// it, or an email address whose name is letters, digits and
    /// `. + - _`. Never part of one, which would open somewhere else. A
    /// file's name (`outline.md`) or a reference (`John 3.16`) stays words.
    public static func addresses(in text: String) -> [Address] {
        addresses(in: text, reading: { _ in })
    }

    /// `addresses(in:)`, telling `reading` how many places it looks at, so a
    /// test can hold the work to the text's length by count, not by a
    /// clock. Each search over a word goes through the counted helpers
    /// below (`firstIndex`, `hasPrefix`, `count`), or counts in its own
    /// loop, so the count is the searching's own and not a tally kept
    /// beside it. Copies of a word, Foundation's URL parsing and the email
    /// pattern are counted at the length they are given.
    static func addresses(in text: String, reading: (Int) -> Void) -> [Address] {
        let source = text as NSString
        var found: [Address] = []
        var at = 0
        while at < source.length {
            guard !isSpace(source.character(at: at)) else {
                reading(1)
                at += 1
                continue
            }
            var end = at
            while end < source.length, !isSpace(source.character(at: end)) { end += 1 }
            reading(end - at)
            if let address = address(in: source, word: NSRange(location: at, length: end - at), reading: reading) {
                found.append(address)
            }
            at = end
        }
        return found
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// The address a word is, if it's one.
    private static func address(in source: NSString, word: NSRange, reading: (Int) -> Void) -> Address? {
        let scalars = Array(source.substring(with: word).unicodeScalars)
        reading(word.length)
        // A web address may follow words it's written against with no space
        // (`参照：https://…`), but only after punctuation, never a letter.
        if let start = webStart(in: scalars, reading: reading) {
            var kept = Array(scalars[start...])
            reading(kept.count)
            // Up to the quote or bracket that closes the one before it, and
            // never past another script's closing punctuation (`」`, `。`).
            if start > 0, let opener = Optional(scalars[start - 1]), let closer = closers[opener] {
                if opener == "(" || opener == "[" {
                    // The bracket that closes the prose's: the first the
                    // address hasn't opened itself.
                    var depth = 0
                    for (index, scalar) in kept.enumerated() {
                        reading(1)
                        if scalar == opener { depth += 1 }
                        if scalar == closer {
                            if depth == 0 {
                                kept.removeSubrange(index...)
                                break
                            }
                            depth -= 1
                        }
                    }
                } else if let end = opener == "'"
                    ? lastIndex(in: kept[...], reading: reading, where: { $0 == closer })
                    : firstIndex(in: kept[...], reading: reading, where: { $0 == closer }) {
                    // A quote: the first that closes it, but for an
                    // apostrophe, which may stand in the address: the last.
                    kept.removeSubrange(end...)
                }
            }
            if let end = firstIndex(in: kept[...], reading: reading, where: { !$0.isASCII && closingPunctuation.contains($0) }) {
                // Another script's punctuation ends it, unless it's a dot
                // between a host's labels (`example.com。au`): then it's
                // no address to guess at.
                let host = hasPrefix(kept[...], "https://", reading: reading) ? 8
                    : hasPrefix(kept[...], "http://", reading: reading) ? 7 : 0
                if end + 1 < kept.count, CharacterSet.alphanumerics.contains(kept[end + 1]),
                   host <= end, firstIndex(in: kept[host..<end], reading: reading, where: { $0 == "/" }) == nil { return nil }
                kept.removeSubrange(end...)
            }
            trimClosing(&kept, reading: reading)
            if let address = web(kept, at: word.location + utf16Count(scalars[..<start], reading: reading), reading: reading) {
                return address
            }
        }
        // An email address is the whole word, less the punctuation around it.
        guard firstIndex(in: scalars[...], reading: reading, where: { $0 == "@" }) != nil else { return nil }
        let start = firstIndex(in: scalars[...], reading: reading, where: { !opening.contains($0) }) ?? scalars.count
        var kept = Array(scalars[start...])
        reading(kept.count)
        trimClosing(&kept, reading: reading)
        // `'`, `*` and `~` may begin a mailbox's name: one is taken as a
        // wrapper only where the same closes it.
        var head = 0
        var closer = start + kept.count
        while head < kept.count, "'*~".unicodeScalars.contains(kept[head]), closer < scalars.count, scalars[closer] == kept[head] {
            reading(1)
            head += 1
            closer += 1
        }
        let named = start + head
        if head > 0 {
            kept = Array(kept[head...])
            reading(kept.count)
        }
        // An address ended by `_` is no address (GFM).
        if named + kept.count < scalars.count, scalars[named + kept.count] == "_" { return nil }
        let written = String(String.UnicodeScalarView(kept))
        // Making it, matching it against the pattern, and its URL.
        reading(3 * kept.count)
        guard !written.isEmpty,
              written.wholeMatch(of: #/[A-Za-z0-9.+_-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]*[A-Za-z0-9])+/#) != nil,
              let url = URL(string: "mailto:" + written) else { return nil }
        let location = word.location + utf16Count(scalars[..<named], reading: reading)
        return Address(range: NSRange(location: location, length: (written as NSString).length), url: url)
    }

    private static func utf16Count(_ scalars: ArraySlice<Unicode.Scalar>, reading: (Int) -> Void) -> Int {
        reading(scalars.count)
        return scalars.reduce(0) { $0 + String($1).utf16.count }
    }

    /// Where `scalars` first holds one that `matches`, telling `reading`
    /// each place looked at.
    private static func firstIndex(
        in scalars: ArraySlice<Unicode.Scalar>, reading: (Int) -> Void, where matches: (Unicode.Scalar) -> Bool
    ) -> Int? {
        let found = scalars.firstIndex(where: matches)
        reading(found.map { $0 - scalars.startIndex + 1 } ?? scalars.count)
        return found
    }

    /// Where `scalars` last holds one that `matches`, telling `reading`
    /// each place looked at.
    private static func lastIndex(
        in scalars: ArraySlice<Unicode.Scalar>, reading: (Int) -> Void, where matches: (Unicode.Scalar) -> Bool
    ) -> Int? {
        let found = scalars.lastIndex(where: matches)
        reading(found.map { scalars.endIndex - $0 } ?? scalars.count)
        return found
    }

    /// How many of `scalars` are `scalar`, telling `reading` each place
    /// looked at.
    private static func count(of scalar: Unicode.Scalar, in scalars: [Unicode.Scalar], reading: (Int) -> Void) -> Int {
        reading(scalars.count)
        return scalars.reduce(0) { $1 == scalar ? $0 + 1 : $0 }
    }

    /// A web address beginning `https://`, `http://` or `www.`, if `scalars`
    /// is one: a valid host, no user before it, and no `<`, which ends one.
    private static func web(_ scalars: [Unicode.Scalar], at location: Int, reading: (Int) -> Void) -> Address? {
        guard !scalars.isEmpty, firstIndex(in: scalars[...], reading: reading, where: { $0 == "<" }) == nil else { return nil }
        // Making the string, parsing it, and reading its host.
        reading(3 * scalars.count)
        let written = String(String.UnicodeScalarView(scalars))
        let full = hasPrefix(scalars[...], "www.", reading: reading) ? "http://" + written : written
        // A name before `@` would be what Foundation calls the host's user,
        // and the link would open the host after it.
        guard let url = URL(string: full), url.user == nil, url.password == nil,
              let host = url.host, isHost(host) else { return nil }
        return Address(range: NSRange(location: location, length: (written as NSString).length), url: url)
    }

    /// Whether `scalars` begins with ASCII `prefix`, either case, telling
    /// `reading` each place compared.
    private static func hasPrefix(_ scalars: ArraySlice<Unicode.Scalar>, _ prefix: String, reading: (Int) -> Void) -> Bool {
        let wanted = Array(prefix.unicodeScalars)
        guard scalars.count >= wanted.count else { return false }
        var compared = 0
        defer { reading(compared) }
        for (have, want) in zip(scalars, wanted) {
            compared += 1
            guard have == want || (have.isASCII && Character(have).lowercased() == String(want)) else { return false }
        }
        return true
    }

    /// Where a web address begins in a word: at its start, or after
    /// punctuation (a quote, a bracket, a colon in another script).
    private static func webStart(in scalars: [Unicode.Scalar], reading: (Int) -> Void) -> Int? {
        for index in scalars.indices {
            let rest = scalars[index...]
            guard hasPrefix(rest, "http://", reading: reading) || hasPrefix(rest, "https://", reading: reading)
                || hasPrefix(rest, "www.", reading: reading) else { continue }
            guard index > 0 else { return 0 }
            // Inside another scheme's address (`ftp://…(https://…)`) it's
            // that address's.
            if firstIndex(in: scalars[..<index], reading: reading, where: { $0 == ":" }) != nil
                || hasPrefix(scalars[...], "//", reading: reading) { return nil }
            let before = scalars[index - 1]
            if CharacterSet.alphanumerics.contains(before) || ".+_-/:@=&?#%\\".unicodeScalars.contains(before) {
                // The word goes on, or names another scheme (`mailto:`).
                return nil
            }
            return index
        }
        return nil
    }

    /// A host to link to: labels of letters, digits, `-` and `_`, at least
    /// two of them, and no `_` in the last two (GFM's rule).
    private static func isHost(_ host: String) -> Bool {
        let labels = (host.hasSuffix(".") ? String(host.dropLast()) : host).split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard labels.allSatisfy({ $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return false }
        return !labels.suffix(2).contains { $0.contains("_") }
    }

    /// Where a trailing `&name;` begins, reading back only through its name.
    private static func entityStart(in scalars: [Unicode.Scalar], reading: (Int) -> Void) -> Int? {
        var index = scalars.count - 2
        while index >= 0, CharacterSet.alphanumerics.contains(scalars[index]) {
            reading(1)
            index -= 1
        }
        reading(1)
        guard index >= 0, index < scalars.count - 2, scalars[index] == "&" else { return nil }
        return index
    }

    /// What opens a quotation or an aside around an address.
    private static let opening = Set("([{<\"‘“«「『【〔《〈".unicodeScalars)

    /// Each opening quote or bracket, and what closes it.
    private static let closers: [Unicode.Scalar: Unicode.Scalar] = [
        "(": ")", "[": "]", "{": "}", "<": ">", "'": "'", "\"": "\"", "‘": "’", "“": "”", "«": "»",
        "「": "」", "『": "』", "【": "】", "〔": "〕", "《": "》", "〈": "〉",
    ]

    /// What ends a sentence or closes a quotation, never an address's own
    /// last character.
    private static let closingPunctuation = Set("?!.,:;*_~'\"’”»」』】〕》〉>}。、，：；！？…".unicodeScalars)

    /// The sentence's punctuation off an address's end: a closing bracket
    /// only where the address didn't open it, and a trailing `&name;` whole.
    private static func trimClosing(_ scalars: inout [Unicode.Scalar], reading: (Int) -> Void) {
        var parens = (open: count(of: "(", in: scalars, reading: reading), close: count(of: ")", in: scalars, reading: reading))
        var squares = (open: count(of: "[", in: scalars, reading: reading), close: count(of: "]", in: scalars, reading: reading))
        while let last = scalars.last {
            reading(1)
            if last == ")", parens.close > parens.open {
                parens.close -= 1
            } else if last == "]", squares.close > squares.open {
                squares.close -= 1
            } else if last == ";", let ampersand = entityStart(in: scalars, reading: reading) {
                scalars.removeSubrange(ampersand...)
                continue
            } else if !closingPunctuation.contains(last) {
                return
            }
            scalars.removeLast()
        }
    }

    /// The addresses to link in drawn text, `taken` being the ranges
    /// already spoken for: a link the writer made, a passage to review, a
    /// footnote's number, code, anything the reader drew that isn't the
    /// writer's words. Those split the text, and addresses are looked for
    /// only between them; one that runs up against one is left as words,
    /// since it may go on past it, or be cut by it, and a link to part of an
    /// address opens somewhere else.
    public static func links(in text: String, excluding taken: [NSRange]) -> [Address] {
        let source = text as NSString
        var merged: [NSRange] = []
        for range in taken.filter({ $0.length > 0 }).sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        var stretches: [NSRange] = []
        var from = 0
        for range in merged {
            if range.location > from { stretches.append(NSRange(location: from, length: range.location - from)) }
            from = max(from, NSMaxRange(range))
        }
        if from < source.length { stretches.append(NSRange(location: from, length: source.length - from)) }
        return stretches.flatMap { stretch -> [Address] in
            let piece = source.substring(with: stretch) as NSString
            // The words at the stretch's edges run on into what's spoken
            // for: an address in either may be cut by it, though the
            // sentence's punctuation trimmed off it no longer touches.
            var first = 0
            while first < piece.length, !isSpace(piece.character(at: first)) { first += 1 }
            var last = piece.length
            while last > 0, !isSpace(piece.character(at: last - 1)) { last -= 1 }
            return addresses(in: piece as String).compactMap { found in
                if stretch.location > 0, found.range.location < first { return nil }
                if NSMaxRange(stretch) < source.length, NSMaxRange(found.range) > last { return nil }
                return Address(range: NSRange(location: stretch.location + found.range.location, length: found.range.length), url: found.url)
            }
        }
    }


}
