import Foundation

/// Reads USFM, one book per `\id`, into a translation.
///
/// Paragraph and poetry markers, headings, words of Christ, added words, the
/// divine name, Selah, footnotes, cross-references (`\x`) and Strong's
/// numbers on `\w` map onto the translation format. Introductions, figures,
/// published verse numbers and reference ranges have no place in it and are
/// dropped.
struct USFMTranslationReader {
    /// Whether the source is a Septuagint, which decides what its own Esther
    /// and Daniel codes are read as. See `canonicalBook(for:)`.
    let isSeptuagint: Bool

    init(isSeptuagint: Bool = false) {
        self.isSeptuagint = isSeptuagint
    }

    /// A Septuagint's Esther and Daniel, and the books Lamp keys them as.
    /// Ordered rather than a dictionary so a source holding both of a pair is
    /// always reported against the same one.
    static let septuagintBookCodes: [(greek: String, canonical: String)] = [
        ("ESG", "EST"), ("DAG", "DAN"),
    ]

    private enum Token {
        case marker(name: String, closing: Bool)
        /// The rest of the line after a marker such as `\id` or `\toc1`.
        case line(name: String, content: Substring)
        case chapter(String)
        case verse(String)
        /// `\*`, which ends a milestone's attributes.
        case milestoneEnd
        /// A marker written straight on to its attributes and closed by `\*`,
        /// as `\vid|MRK 7:9\*` in the official BSB: it marks a place and
        /// holds no text.
        case milestone(name: String)
        case text(Substring)
    }

    private enum Block {
        case text
        case heading(level: Int, text: String)
        case skipped
    }

    private enum Note {
        case footnote(FootnoteNote)
        case crossReference(CrossReferenceNote)
        case skipped
    }

    /// A `\f` being read: its words, and the styles and `\ref`s in them.
    private struct FootnoteNote {
        var words = ImportedNoteBuilder()
        var awaitingCaller = true
        /// In its origin (`\fr 3:16`), which repeats where the note stands.
        var skippingReference = false
        /// The part being read (`\fq`, `\ft`), where it is one styled
        /// (`noteParts`): its marker and its span.
        var part: (marker: String, span: Int)?
        /// The character markers open inside the part (`\+it See\+it*`,
        /// `\ref`), each with its span where it is styled
        /// (`noteCharacterStyles`).
        var nested: [(marker: String, span: Int?)] = []

        /// Closes the markers open in the part, from the last opened, up to
        /// and with the one at `index`.
        mutating func closeNested(from index: Int) {
            for entry in nested[index...].reversed() {
                if let span = entry.span { words.close(span) }
            }
            nested.removeSubrange(index...)
        }

        /// Ends the part being read, and every marker open in it.
        mutating func endPart() {
            closeNested(from: 0)
            if let part { words.close(part.span) }
            part = nil
        }
    }

    /// A `\x` being read: its caller, its words as printed, and its `\xt`s,
    /// whose words or attributes name the passages.
    private struct CrossReferenceNote {
        var label: String?
        var text = ""
        var awaitingCaller = true
        /// In its origin (`\xo 1:1`), which repeats where the note stands.
        var inOrigin = false
        /// The target whose words are being read: an `\xt`, or an `\xot`,
        /// `\xnt` or `\xdc` section's own words outside the `\xt`s in it.
        var target: Int?
        /// The `\xot`, `\xnt` or `\xdc` section open: an `\xt` inside it
        /// returns to it as it closes.
        var section: Int?
        var targets: [ImportedCrossReference.Target] = []
        /// The character markers open inside the part being read
        /// (`\xt \+w Gen|lemma="Genesis"\+w* 1:1`): a `|` inside one begins
        /// its own attributes, not the target's, unless it is a `\ref`,
        /// whose location is the target's.
        var nested: [String] = []
        /// Whose attributes the words after a `|` are, up to the next marker.
        var attributesOwner = AttributesOwner.none

        enum AttributesOwner {
            case none
            /// The target's own (`\xt Gen 1:1|GEN 1:1`).
            case target(Int)
            /// The location of the last `\ref` in the target.
            case location(Int)
        }
    }

    private struct CharacterSpan {
        let marker: String
        let spanID: Int?
        let dropsContent: Bool
        var attributes = ""
        var collectingAttributes = false
    }

    private var collector = TranslationCollector()
    /// The text after each book's code on its `\id` line. A translation's
    /// name is often there, the same in every book; a description that
    /// differs from book to book is the book's own.
    private var bookDescriptions: [String: Int] = [:]
    /// Every code read from an `\id` line, including the ones left out, so a
    /// source holding both halves of a Septuagint pair can be told apart from
    /// one holding either.
    private var bookCodes: Set<String> = []
    private var bookCount = 0
    /// The names the source gives its books (`\h`, `\toc1` to `\toc3`), by
    /// `TranslationCrossReferenceReading.nameKey`: what an `\xt`'s names are
    /// read against, with Lamp's own. A name given to two books, or to one
    /// Lamp leaves out, is 0 and names none.
    private var bookNames: [String: Int] = [:]
    /// The book whose names are being read: its number, or 0 for one left out.
    private var namingBook: Int?
    private var inChapter = false
    private var block = Block.skipped
    /// What began the heading being read: an acrostic letter can come in
    /// two lines (`\qa ב`, `\qa BETH`) that are one heading.
    private var headingMarker: String?
    private var note: Note?
    private var spans: [CharacterSpan] = []
    private var skippingMilestoneAttributes = false
    /// After a `|` in a heading or note, the rest up to the next marker is the
    /// attributes of the marker it is in (`\ref Mark 1:3|MRK 1:3\ref*`).
    private var skippingAttributes = false
    /// A note's part began, or its verse number ended, where the source has no
    /// space (`transgressors.”\ft See`, `\fv 21\fv*But`): a word coming next
    /// needs one.
    private var noteWordNeedsSpace = false
    /// The marker of the heading just set, while no verse has begun since:
    /// what a `\d` set as a heading straight after it follows. A `\d`
    /// after a verse's words is read as a line of that verse, not here.
    private var precedingHeadingMarker: String?

    mutating func read(_ text: String) {
        var tokenizer = Tokenizer(text)
        while let token = tokenizer.next() {
            handle(token)
        }
    }

    mutating func finish() throws -> LampImportedTranslation {
        endBlock()
        if isSeptuagint, let both = Self.septuagintBookCodes.first(where: {
            bookCodes.contains($0.greek) && bookCodes.contains($0.canonical)
        }) {
            throw LampTranslationImportError.greekAndCanonicalOfOneBook(
                greek: both.greek, canonical: both.canonical
            )
        }
        // Every book's names are known now, a later book's among them.
        let names = bookNames
        let septuagint = isSeptuagint
        collector.readCrossReferences { Self.passages(in: $0, bookNames: names, isSeptuagint: septuagint) }
        collector.readNoteReferences { Self.passage(of: $0, bookNames: names, isSeptuagint: septuagint) }
        let books = collector.finish()
        guard !books.isEmpty else {
            throw LampTranslationImportError.noScripture(skippedBooks: collector.report.skippedBooks)
        }
        let commonDescription = bookDescriptions.max { $0.value < $1.value }
            .flatMap { bookCount == 1 || $0.value > 1 ? $0.key : nil }
        return LampImportedTranslation(
            format: .usfm,
            suggestedName: LampTranslationImporter.suggestion(commonDescription),
            suggestedAbbreviation: nil,
            language: nil,
            copyright: nil,
            report: collector.report,
            books: books
        )
    }

    private mutating func handle(_ token: Token) {
        if case .milestoneEnd = token {
            skippingMilestoneAttributes = false
            return
        }
        if case .text(let text) = token {
            route(text)
            return
        }
        skippingMilestoneAttributes = false
        skippingAttributes = false

        switch token {
        case .line(let name, let content):
            if name == "id" {
                startBook(content)
            } else if Self.bookNameLines.contains(name) {
                nameBook(content)
            }
        case .chapter(let number):
            endBlock()
            note = nil
            closeContentSpans()
            guard collector.bookNumber != nil else { return }
            if let chapter = Int(number.prefix(while: \.isNumber)) {
                collector.startChapter(chapter)
                inChapter = true
                block = .text
            } else {
                collector.noteUnrecognized("\\c \(number)")
            }
        case .verse(let number):
            // `\d \v 1 A Psalm of David.`: a psalm's title written in its first verse.
            // Only a psalm's: Zech 12:1's "This is the burden…" is the verse's own.
            var opensTitle = false
            if case .heading(_, let text) = block, headingMarker == "d", text.allSatisfy(\.isWhitespace),
               collector.bookNumber == Self.psalms {
                opensTitle = true
            }
            endBlock()
            precedingHeadingMarker = nil
            note = nil
            closeContentSpans()
            guard inChapter, let first = Int(number.prefix(while: \.isNumber)) else { return }
            let afterDash = number.drop(while: { $0 != "-" && $0 != "\u{2013}" }).dropFirst()
            // "1a", "1b": a verse in parts.
            let isPart = number.drop(while: \.isNumber).first?.isLetter == true
            // A `\d` after the last verse's words, with a new verse after it:
            // a heading over this one (Ps 119's `\d BETH`), not the end of that.
            collector.takeTrailingLinesAsHeadings(
                level: Self.headingLevels["d"] ?? 2,
                kind: isAcrosticPsalm ? .acrostic : Self.headingKinds["d"] ?? .section,
                before: first
            )
            collector.startVerse(first, through: Int(afterDash.prefix(while: \.isNumber)), continuing: isPart)
            block = .text
            if opensTitle {
                collector.beginTitle(inAcrosticPsalm: isAcrosticPsalm)
            }
        case .marker(let name, let closing):
            closing ? close(name) : open(name)
        case .milestoneEnd, .milestone, .text:
            break
        }
    }

    private mutating func startBook(_ content: Substring) {
        endBlock()
        precedingHeadingMarker = nil
        note = nil
        spans = []
        inChapter = false
        block = .skipped
        let code = String(content.prefix(while: { !$0.isWhitespace }).prefix(3)).uppercased()
        bookCodes.insert(code)
        namingBook = canonicalBook(for: code)?.number ?? 0
        guard let book = canonicalBook(for: code) else {
            collector.skipBook(code, reported: !Self.peripheralBooks.contains(code))
            return
        }
        collector.startBook(book.number)
        bookCount += 1
        let description = content.dropFirst(code.count)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—:")))
        if !description.isEmpty {
            bookDescriptions[description, default: 0] += 1
        }
    }

    /// `ESG` and `DAG`, Greek Esther and Greek Daniel, are a Septuagint's own
    /// codes for the books Lamp keys as Esther and Daniel — the reading
    /// `LampVersification` already takes for the `lxx` scheme, where it notes
    /// that the Septuagint has no Esther or Daniel of its own codes. Anywhere
    /// else they are separate deuterocanonical books, which Lamp does not
    /// number and leaves out, so this is off unless the import was told the
    /// source is a Septuagint.
    private func canonicalBook(for code: String) -> LampCanonicalBook? {
        Self.canonicalBook(for: code, isSeptuagint: isSeptuagint)
    }

    /// `canonicalBook(for:)` for a source that is or is not a Septuagint:
    /// what an `\id` line's code and an `\xt` attribute's are read by.
    static func canonicalBook(for code: String, isSeptuagint: Bool) -> LampCanonicalBook? {
        if isSeptuagint, let pair = septuagintBookCodes.first(where: { $0.greek == code }) {
            return LampCanonicalBooks.book(usfmCode: pair.canonical)
        }
        return LampCanonicalBooks.book(usfmCode: code)
    }

    /// One of the names the open book's `\h` or `\toc` lines give it.
    private mutating func nameBook(_ content: Substring) {
        let key = TranslationCrossReferenceReading.nameKey(String(content))
        guard let namingBook, !key.isEmpty else { return }
        bookNames[key] = bookNames[key].map { $0 == namingBook ? $0 : 0 } ?? namingBook
    }

    /// The book `name` names, by the source's own names and Lamp's; none
    /// where they disagree, or the source gives it to a book left out.
    private static func book(named name: String, in bookNames: [String: Int]) -> Int? {
        let lamp = LampCanonicalBooks.book(named: name)?.number
        guard let own = bookNames[TranslationCrossReferenceReading.nameKey(name)] else { return lamp }
        return own != 0 && (lamp == nil || lamp == own) ? own : nil
    }

    /// The passages a `\x`'s `\xt`s name: each by its attribute where it
    /// has one, or by its words as a list. None at all unless every one
    /// reads, so a note is never read in part. An attribute's book code is
    /// read as an `\id` line's is (`canonicalBook(for:isSeptuagint:)`).
    static func passages(
        in targets: [ImportedCrossReference.Target], bookNames: [String: Int], isSeptuagint: Bool
    ) -> [ImportedPassage] {
        var passages: [ImportedPassage] = []
        func code(_ code: String) -> Int? { canonicalBook(for: code, isSeptuagint: isSeptuagint)?.number }
        for target in targets {
            let read: [ImportedPassage]?
            if let attribute = target.attribute {
                read = TranslationCrossReferenceReading.passages(attribute: attribute, book: code)
            } else if !target.locations.isEmpty {
                // Each `\ref`'s location, and nothing outside them that
                // could name a passage.
                let located = target.locations.map {
                    TranslationCrossReferenceReading.passages(attribute: $0, name: "loc", book: code)
                }
                read = namesNothing(target.wordsOutsideLocations) && !located.contains(where: { $0 == nil })
                    ? located.compactMap { $0 }.flatMap { $0 } : nil
            } else if namesNothing(target.words) {
                // Only the space or punctuation between a section's `\xt`s.
                continue
            } else {
                // Its words as the entry shows them, whitespace folded, so a
                // no-break space or a line break in "1 Corinthians" leaves
                // the name a name. Found by Codex.
                read = TranslationCrossReferenceReading.passages(
                    list: TranslationCollector.collapsingWhitespace(target.words)
                ) { book(named: $0, in: bookNames) }
            }
            guard let read else { return [] }
            passages += read
        }
        return passages
    }

    /// Words with no letter or digit in them, which can name no passage.
    private static func namesNothing(_ words: String) -> Bool {
        !words.contains { $0.isLetter || $0.isNumber }
    }

    /// The passage a footnote's `\ref` names, by the reading a `\x`'s
    /// targets are read by: its location where it gives one (`|GEN 1:1`,
    /// `loc="GEN 1:1"`), and its words, as `C:V` under a name Lamp or the
    /// source gives a book, where it gives none. Nil unless that reads as
    /// exactly one passage, the one a scripture span holds.
    static func passage(
        of reference: ImportedCrossReference.Target, bookNames: [String: Int], isSeptuagint: Bool
    ) -> ImportedPassage? {
        let read: [ImportedPassage]?
        if let attribute = reference.attribute {
            read = TranslationCrossReferenceReading.passages(attribute: attribute, name: "loc") {
                canonicalBook(for: $0, isSeptuagint: isSeptuagint)?.number
            }
        } else {
            read = TranslationCrossReferenceReading.passages(list: reference.words) { book(named: $0, in: bookNames) }
        }
        guard let read, read.count == 1 else { return nil }
        return read[0]
    }

    // MARK: - Markers

    private mutating func open(_ name: String) {
        if name.hasSuffix("-s") || name.hasSuffix("-e") || name == "ts" {
            skippingMilestoneAttributes = true
            return
        }
        if Self.noteMarkers.contains(name) {
            // Notes in headings and introductions have no verse to belong to.
            if case .text = block, inChapter, Self.footnoteMarkers.contains(name) {
                note = .footnote(FootnoteNote())
            } else if case .text = block, inChapter, name == "x", note == nil {
                note = .crossReference(CrossReferenceNote())
            } else {
                // A `\x` inside another note is dropped, and the note with
                // it, as before cross-references were read.
                note = .skipped
            }
            return
        }
        if case .crossReference(var cross) = note {
            cross.awaitingCaller = false
            // Only a new part changes what the words are; a word's own marker
            // inside one (`\xt \+bk Gen\+bk* 1:1`) leaves them as they were.
            if Self.crossReferenceOrigins.contains(name) {
                cross.inOrigin = true
                cross.target = nil
                cross.section = nil
                cross.nested = []
                noteWordNeedsSpace = false
            } else if Self.notePartMarkers.contains(name) {
                cross.inOrigin = false
                cross.nested = []
                if name == "xt" || Self.crossReferenceSections.contains(name) {
                    // A target: an `\xt`, or an `\xot`, `\xnt` or `\xdc`
                    // section, whose words are read as one too, so a note
                    // never names some of its printed targets and not others.
                    // Found by Codex.
                    cross.targets.append(.init(words: "", attribute: nil))
                    cross.target = cross.targets.count - 1
                    if name != "xt" { cross.section = cross.target }
                } else {
                    cross.target = nil
                }
                noteWordNeedsSpace = true
            } else {
                cross.nested.append(name)
                if name == "ref", let target = cross.target {
                    // USFM 3.1's explicit target: its location comes after
                    // its `|`, and none is no location.
                    cross.targets[target].locations.append("")
                }
            }
            note = .crossReference(cross)
            return
        }
        if case .footnote(var footnote) = note {
            // Inside a note every marker is a part of the note; only the
            // origin reference (\fr 3:16) repeats what the reader shows.
            footnote.awaitingCaller = false
            footnote.skippingReference = name == "fr" || name == "xo"
            // Only a new part runs on. A word's own marker inside the note
            // (`“\+wh אֱלֹהִ֑ים\+wh*”`) leaves the spacing as it was.
            if name == "fr" || name == "xo" {
                noteWordNeedsSpace = false
            } else if Self.notePartMarkers.contains(name) {
                noteWordNeedsSpace = true
            }
            if Self.noteNestedParts.contains(name) || !(Self.notePartMarkers.contains(name) || name == "fr" || name == "xo") {
                // A word's own marker, or a verse number inside the part
                // (`\fqa \fv 21\fv*But this kind`), which leaves the part open.
                let style = name == "ref" ? "scripture" : Self.noteCharacterStyles[name]
                footnote.nested.append((name, style.map { footnote.words.open($0, isReference: name == "ref") }))
            } else {
                // A new part ends the one before, and its style with it.
                footnote.endPart()
                if let style = Self.noteParts[name] {
                    footnote.part = (name, footnote.words.open(style))
                }
            }
            note = .footnote(footnote)
            return
        }
        if note != nil { return }
        if Self.headingLevels[name] != nil || Self.paragraphMarkers.contains(name) || Self.poetryMarkers[name] != nil
            || Self.lineBreakMarkers.contains(name) || name == "b" || name == "nb" {
            // A new block ends a psalm's title written in its first verse,
            // and the line a `\d` began after a verse's words.
            collector.endTitle()
            collector.closeTrailingLine()
        }
        if name == "d", collector.lastCharacter != nil {
            // A `\d` after a verse's words is not a title but the verse's own
            // last line, a subscription (Hab 3:19 "For the choirmaster."),
            // unless a verse follows in the chapter, when it heads that one.
            // Read into the verse, with its words' tags, until that is known.
            endBlock()
            collector.beginTrailingLine()
            return
        }

        if let level = Self.headingLevels[name] {
            if name == "qa", headingMarker == "qa", case .heading(let level, let text) = block {
                block = .heading(level: level, text: text + " ")
                return
            }
            endBlock(before: name)
            block = inChapter ? .heading(level: level, text: "") : .skipped
            headingMarker = name
            return
        }
        if Self.paragraphMarkers.contains(name) {
            endBlock()
            if inChapter {
                block = .text
                collector.markParagraph()
            }
            return
        }
        if let indent = Self.poetryMarkers[name] {
            endBlock()
            if inChapter {
                block = .text
                collector.markPoetryLine(indent: indent)
            }
            return
        }
        if Self.lineBreakMarkers.contains(name) {
            endBlock()
            if inChapter {
                block = .text
                collector.breakLine()
            }
            return
        }
        switch name {
        case "b":
            endBlock()
            if inChapter {
                block = .text
                collector.markStanzaBreak()
            }
            return
        case "nb":
            endBlock()
            if inChapter { block = .text }
            return
        default:
            break
        }
        if Self.skippedBlocks.contains(name) || Self.isIntroduction(name) {
            endBlock()
            block = .skipped
            return
        }

        guard case .text = block else { return }
        if let style = Self.styles[name] {
            spans.append(CharacterSpan(marker: name, spanID: collector.openSpan(style), dropsContent: false))
        } else if name == "w" {
            spans.append(CharacterSpan(marker: name, spanID: collector.openSpan(.word(strongs: [])), dropsContent: false))
        } else if Self.droppedContent.contains(name) {
            spans.append(CharacterSpan(marker: name, spanID: nil, dropsContent: true))
        } else {
            if !Self.plainStyles.contains(name) {
                collector.noteUnrecognized("\\\(name)")
            }
            spans.append(CharacterSpan(marker: name, spanID: nil, dropsContent: false))
        }
    }

    private mutating func close(_ name: String) {
        if Self.noteMarkers.contains(name) {
            if case .footnote(var footnote) = note {
                footnote.endPart()
                collector.addFootnote(footnote.words)
            } else if case .crossReference(let cross) = note {
                collector.addCrossReference(label: cross.label, refs: [], text: cross.text, targets: cross.targets)
            }
            note = nil
            return
        }
        if case .crossReference(var cross) = note {
            if let index = cross.nested.lastIndex(of: name) {
                // A word's own marker closes, and any opened inside it.
                cross.nested.removeSubrange(index...)
            } else if Self.crossReferenceOrigins.contains(name) {
                cross.inOrigin = false
                noteWordNeedsSpace = false
            } else if Self.crossReferenceSections.contains(name) {
                cross.section = nil
                cross.target = nil
                cross.nested = []
                noteWordNeedsSpace = false
            } else if Self.notePartMarkers.contains(name) {
                // Back to the section the part is in, if one is open.
                cross.target = cross.section
                cross.nested = []
                noteWordNeedsSpace = false
            }
            note = .crossReference(cross)
            return
        }
        if case .footnote(var footnote) = note {
            footnote.awaitingCaller = false
            footnote.skippingReference = false
            if name == "fv" {
                noteWordNeedsSpace = true
            } else if Self.notePartMarkers.contains(name) {
                noteWordNeedsSpace = false
            }
            if let index = footnote.nested.lastIndex(where: { $0.marker == name }) {
                // A word's own marker closes, and any opened inside it.
                footnote.closeNested(from: index)
            } else if footnote.part?.marker == name {
                footnote.endPart()
            }
            note = .footnote(footnote)
            return
        }
        if note != nil { return }
        guard let index = spans.lastIndex(where: { $0.marker == name }) else { return }
        // Anything opened inside it and left open ends with it.
        while spans.count > index {
            end(spans.removeLast())
        }
    }

    private mutating func end(_ span: CharacterSpan) {
        guard let id = span.spanID else { return }
        guard span.marker == "w" else {
            collector.closeSpan(id)
            return
        }
        let attributes = Self.attributes(span.attributes, defaultName: "lemma")
        let strongs = (attributes["strong"] ?? "")
            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map(String.init)
        collector.closeSpan(id, style: .word(
            strongs: strongs,
            morphology: attributes["x-morph"].map(Self.withoutMorphologyScheme),
            lemma: attributes["lemma"]
        ))
    }

    /// A verse or chapter ends spans whose content is not verse text (a
    /// published verse number, a word's attributes) even if the file never
    /// closes them; spans of verse text carry on.
    private mutating func closeContentSpans() {
        while let index = spans.lastIndex(where: { $0.dropsContent || $0.collectingAttributes }) {
            while spans.count > index {
                end(spans.removeLast())
            }
        }
    }

    /// `next` is the heading marker that ends the block, where one does.
    private mutating func endBlock(before next: String? = nil) {
        if case .heading(let level, let text) = block {
            let marker = headingMarker ?? ""
            collector.addHeading(text, level: level, kind: headingKind(marker, before: next))
            if text.contains(where: { !$0.isWhitespace }) { precedingHeadingMarker = marker }
        }
        headingMarker = nil
        block = inChapter ? .text : .skipped
    }

    /// What a heading is, by its marker and, for `\d`, by where it stands.
    /// In the acrostic psalm (`isAcrosticPsalm`) every `\d` heading is a
    /// stanza's letter, the first over verse 1 among them. One straight
    /// after a division's heading and ended by a section heading is that
    /// division's label, as "Psalms 1–41" under "BOOK I"; one that runs on
    /// from the division into the psalm is the psalm's title. Any other is a
    /// psalm's title, which the collector keeps to the Psalms.
    private func headingKind(_ marker: String, before next: String?) -> LampHeadingKind {
        guard marker == "d" else { return Self.headingKinds[marker] ?? .section }
        if let preceding = precedingHeadingMarker, Self.headingKinds[preceding] == .division,
           let next, Self.headingLevels[next] != nil, Self.headingKinds[next] == nil {
            return .division
        }
        if isAcrosticPsalm { return .acrostic }
        return Self.headingKinds["d"] ?? .section
    }

    /// Whether the chapter being read is the acrostic psalm, which has no
    /// title: Psalm 119, and in a Septuagint's numbering Psalm 118, its 119
    /// being the Song of Ascents that is 120 elsewhere. What is written into
    /// its first verse (`\d \v 1`) is split off by the collector: a stanza's
    /// letter where it is one word with no small letter, as `ALEPH`, and a
    /// title, a superscription, where it is not, as a Septuagint's
    /// "Alleluia.".
    private var isAcrosticPsalm: Bool {
        collector.bookNumber == Self.psalms && collector.chapterNumber == (isSeptuagint ? 118 : 119)
    }

    // MARK: - Text

    private mutating func route(_ text: Substring) {
        guard !skippingMilestoneAttributes else { return }

        switch note {
        case .footnote(var footnote):
            guard !skippingAttributes else { return }
            var text = text
            if footnote.awaitingCaller {
                // The caller (+, -, or a letter) comes first and isn't content.
                text = text.drop(while: \.isWhitespace).drop(while: { !$0.isWhitespace })
            }
            if let bar = text.firstIndex(of: "|") {
                // A `\ref`'s location, where it is the marker open; any
                // other marker's attributes are its own.
                if let last = footnote.nested.last, last.marker == "ref", let span = last.span {
                    footnote.words.setAttribute(String(text[text.index(after: bar)...]), of: span)
                }
                text = text[..<bar]
                skippingAttributes = true
            }
            if !footnote.skippingReference {
                let noteText = footnote.words.text
                if noteWordNeedsSpace, let first = text.first, first.isLetter || first.isNumber || "“‘\"'(".contains(first),
                   let last = noteText.last, !last.isWhitespace, !Self.endsInAnOpening(noteText) {
                    footnote.words.append(" ")
                }
                noteWordNeedsSpace = false
                footnote.words.append(text)
            }
            footnote.awaitingCaller = false
            note = .footnote(footnote)
            return
        case .crossReference(var cross):
            defer { note = .crossReference(cross) }
            var text = text
            if skippingAttributes {
                // The rest of the attributes, up to the next marker.
                switch cross.attributesOwner {
                case .target(let target):
                    cross.targets[target].attribute? += text
                case .location(let target):
                    cross.targets[target].locations[cross.targets[target].locations.count - 1] += text
                case .none:
                    break
                }
                return
            }
            if cross.awaitingCaller {
                // The caller (+, -, or a letter) comes first: a letter is the
                // label the reader prints, + and - ask for none.
                cross.awaitingCaller = false
                let caller = text.drop(while: \.isWhitespace).prefix(while: { !$0.isWhitespace })
                if !caller.isEmpty, !["+", "-", "*"].contains(caller) { cross.label = String(caller) }
                text = text.drop(while: \.isWhitespace).drop(while: { !$0.isWhitespace })
            }
            if let bar = text.firstIndex(of: "|") {
                // The target's own attributes only where no word's marker
                // inside it is open: those are the word's, but for a
                // `\ref`'s, which are its location. Found by Codex.
                let attributes = String(text[text.index(after: bar)...])
                cross.attributesOwner = .none
                if let target = cross.target {
                    if cross.nested.isEmpty {
                        cross.targets[target].attribute = attributes
                        cross.attributesOwner = .target(target)
                    } else if cross.nested.last == "ref", !cross.targets[target].locations.isEmpty {
                        cross.targets[target].locations[cross.targets[target].locations.count - 1] = attributes
                        cross.attributesOwner = .location(target)
                    }
                }
                text = text[..<bar]
                skippingAttributes = true
            }
            guard !cross.inOrigin else { return }
            if noteWordNeedsSpace, let first = text.first, first.isLetter || first.isNumber || "“‘\"'(".contains(first),
               let last = cross.text.last, !last.isWhitespace, !Self.endsInAnOpening(cross.text) {
                cross.text += " "
            }
            noteWordNeedsSpace = false
            cross.text += text
            if let target = cross.target {
                cross.targets[target].words += text
                if !cross.nested.contains("ref") { cross.targets[target].wordsOutsideLocations += text }
            }
            return
        case .skipped:
            return
        case nil:
            break
        }

        switch block {
        case .skipped:
            return
        case .heading(let level, var heading):
            guard !skippingAttributes else { return }
            if let bar = text.firstIndex(of: "|") {
                heading += text[..<bar]
                skippingAttributes = true
            } else {
                heading += text
            }
            block = .heading(level: level, text: heading)
            return
        case .text:
            break
        }

        if let index = spans.indices.last, spans[index].collectingAttributes {
            spans[index].attributes += text
            return
        }
        if spans.contains(where: \.dropsContent) { return }
        if let index = spans.indices.last, let bar = text.firstIndex(of: "|") {
            collector.appendText(text[..<bar])
            spans[index].attributes = String(text[text.index(after: bar)...])
            spans[index].collectingAttributes = true
            return
        }
        collector.appendText(text)
    }

    /// Whether a note's text so far ends by opening a quotation or bracket,
    /// after which a part runs on with no space: `The word “\fq God`. A “ or
    /// ‘ opens only after a space or another opening, since German closes
    /// with them: `„Gott“\ft bedeutet` needs its space.
    private static func endsInAnOpening(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        if "([{".contains(last) { return true }
        guard "“‘".contains(last) else { return false }
        guard let before = text.dropLast().last else { return true }
        return before.isWhitespace || "([{“‘\"'—–".contains(before)
    }

    /// `strong="H1234" x-morph="…"`, or a bare value for the marker's
    /// default attribute (`\w gracious|grace\w*`).
    static func attributes(_ text: String, defaultName: String) -> [String: String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains("=") else {
            return text.isEmpty ? [:] : [defaultName: text]
        }
        var attributes: [String: String] = [:]
        var rest = Substring(text)
        while let equals = rest.firstIndex(of: "=") {
            let name = rest[..<equals].trimmingCharacters(in: .whitespaces)
            rest = rest[rest.index(after: equals)...].drop(while: \.isWhitespace)
            guard rest.first == "\"" else { break }
            rest = rest.dropFirst()
            guard let quote = rest.firstIndex(of: "\"") else { break }
            attributes[name] = String(rest[..<quote])
            rest = rest[rest.index(after: quote)...]
        }
        return attributes
    }

    static func withoutMorphologyScheme(_ morphology: String) -> String {
        for scheme in ["strongMorph:", "robinson:"] where morphology.hasPrefix(scheme) {
            return String(morphology.dropFirst(scheme.count))
        }
        return morphology
    }

    // MARK: - Marker tables

    private static let psalms = 19

    private static let headingLevels: [String: Int] = [
        "s": 1, "s1": 1, "s2": 2, "s3": 3, "s4": 4,
        "ms": 1, "ms1": 1, "ms2": 2, "ms3": 3,
        "mt": 1, "mt1": 1, "mt2": 2, "mt3": 3, "mt4": 4,
        // Psalm titles, speakers and acrostic letters sit above their verse.
        "d": 2, "sp": 2, "qa": 2,
    ]

    /// What each heading marker's heading is; `\s` and its levels, and any
    /// marker not named, give a section. A major section, `\ms`, and a
    /// title inside a chapter, `\mt`, divide a book, as the Psalms' five
    /// books; a `\mt` before the first chapter is the book's own title and
    /// is dropped. `\d` is a psalm's title wherever the reader sets it as a
    /// heading in the Psalms, and a section elsewhere, as Zechariah 12's
    /// oracle (the collector's `appendHeading` decides); one it keeps as
    /// verse text, a subscription or a title that is all its verse holds,
    /// stays so. Reference lines, `\r`, `\mr` and
    /// `\sr`, are dropped, not headings, so they have no kind.
    private static let headingKinds: [String: LampHeadingKind] = [
        "ms": .division, "ms1": .division, "ms2": .division, "ms3": .division,
        "mt": .division, "mt1": .division, "mt2": .division, "mt3": .division, "mt4": .division,
        "d": .superscription, "sp": .speaker, "qa": .acrostic,
    ]

    private static let paragraphMarkers: Set<String> = [
        "p", "m", "po", "pr", "pc", "cls", "pmo", "pm", "pmc", "pmr", "mi",
        "pi", "pi1", "pi2", "pi3", "pi4", "ph", "ph1", "ph2", "ph3",
        "li", "li1", "li2", "li3", "li4", "lh", "lf", "lim", "lim1", "lim2", "lim3",
    ]

    private static let poetryMarkers: [String: Int] = [
        "q": 1, "q1": 1, "q2": 2, "q3": 3, "q4": 4,
        "qc": 1, "qr": 1, "qd": 1, "qm": 1, "qm1": 1, "qm2": 2, "qm3": 3,
    ]

    /// Table rows and cells: the words stay apart, the table doesn't survive.
    private static let lineBreakMarkers: Set<String> = [
        "tr", "th1", "th2", "th3", "th4", "thr1", "thr2", "thr3", "thr4",
        "tc1", "tc2", "tc3", "tc4", "tcr1", "tcr2", "tcr3", "tcr4",
    ]

    /// Reference ranges, chapter descriptions and other blocks with no place
    /// in a verse.
    private static let skippedBlocks: Set<String> = [
        "r", "mr", "sr", "sd", "sd1", "sd2", "sd3", "sd4", "cd", "lit", "pb", "periph", "mte", "mte1", "mte2",
    ]

    private static func isIntroduction(_ name: String) -> Bool {
        guard name.hasPrefix("i"), name != "it" else { return false }
        let base = name.dropFirst().prefix(while: \.isLetter)
        return ["mt", "mte", "s", "p", "pi", "m", "mi", "pq", "mq", "pr", "q", "b", "li", "ot", "o", "ex", "e"]
            .contains(String(base))
    }

    /// Footnotes, endnotes, cross-references, and the extended
    /// cross-references and figures that are written like them but dropped.
    private static let noteMarkers: Set<String> = ["f", "fe", "ef", "x", "ex", "fig"]
    private static let footnoteMarkers: Set<String> = ["f", "fe", "ef"]
    /// A cross-reference's origin, and the origin as published: where the
    /// note stands, which the reader shows already.
    private static let crossReferenceOrigins: Set<String> = ["xo", "xop"]
    /// A cross-reference's Old Testament, New Testament and deuterocanonical
    /// parts, each holding targets, as an `\xt` does.
    private static let crossReferenceSections: Set<String> = ["xot", "xnt", "xdc"]
    /// The lines that name a book: its running head and its tables of
    /// contents' long, short and abbreviated names.
    private static let bookNameLines: Set<String> = ["h", "h1", "h2", "h3", "toc1", "toc2", "toc3"]
    /// The markers that begin a note's parts: its text, quotations, keywords,
    /// labels, verse numbers and cross-references' targets. A word after one
    /// is a new word even where the source runs it on.
    private static let notePartMarkers: Set<String> = [
        "ft", "fq", "fqa", "fk", "fl", "fw", "fp", "fv", "fdc",
        "xk", "xq", "xt", "xta", "xop", "xot", "xnt", "xdc",
    ]

    /// The parts of a footnote drawn in a style, which runs to the next
    /// part, the part's own closing marker or the note's end: a quotation
    /// of the verse (`\fq`), an alternative translation (`\fqa`) and a
    /// keyword (`\fk`), each printed in italics. No open Bible has a
    /// keyword, or styles one otherwise.
    private static let noteParts: [String: String] = ["fq": "italic", "fqa": "italic", "fk": "italic"]

    /// The part markers that open inside a part rather than end it: a
    /// verse number, closed by its own `\fv*`, as in `\fqa \fv 21\fv*But this
    /// kind does not go out\fqa*`, where the alternative runs on past it.
    private static let noteNestedParts: Set<String> = ["fv"]

    /// The character styles a footnote's words draw, nested in a part
    /// (`\+it See\+it*`). A `\ref` is a passage (`passage(of:bookNames:
    /// isSeptuagint:)`).
    private static let noteCharacterStyles: [String: String] = ["bd": "bold", "it": "italic", "sc": "smallcaps"]

    private static let styles: [String: SpanStyle] = [
        "wj": .redLetter, "add": .added, "nd": .divineName, "qs": .selah,
    ]

    /// Character styles whose text is verse text, shown without the style.
    private static let plainStyles: Set<String> = [
        "bd", "it", "bdit", "em", "sc", "no", "sup", "ord", "pn", "png", "bk", "k", "tl",
        "sig", "sls", "qt", "qac", "lik", "liv", "liv1", "liv2", "litl", "dc", "wg", "wh", "wa",
        "rb", "pro", "ndx", "addpn", "jmp", "xt", "ref", "fv",
    ]

    /// Character styles whose content isn't verse text: published and
    /// alternate verse and chapter numbers, inline quotation references.
    private static let droppedContent: Set<String> = ["va", "vp", "ca", "rq", "cat", "fm"]

    private static let peripheralBooks: Set<String> = [
        "FRT", "BAK", "OTH", "INT", "CNC", "GLO", "TDX", "NDX",
        "XXA", "XXB", "XXC", "XXD", "XXE", "XXF", "XXG",
    ]

    // MARK: - Tokenizer

    private struct Tokenizer {
        private let bytes: [UInt8]
        private var position = 0

        init(_ text: String) {
            bytes = Array(text.utf8)
            // A byte-order mark is not text.
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { position = 3 }
        }

        private static let backslash = UInt8(ascii: "\\")
        private static let lineMarkers: Set<String> = [
            "id", "ide", "sts", "rem", "usfm", "h", "h1", "h2", "h3",
            "toc1", "toc2", "toc3", "toca1", "toca2", "toca3", "cl", "cp",
        ]

        mutating func next() -> Token? {
            guard position < bytes.count else { return nil }
            guard bytes[position] == Self.backslash, let marker = readMarker() else {
                return readText()
            }
            return marker
        }

        private mutating func readText() -> Token {
            let start = position
            position += 1
            while position < bytes.count, bytes[position] != Self.backslash {
                position += 1
            }
            return .text(substring(start, position))
        }

        private mutating func readMarker() -> Token? {
            var cursor = position + 1
            guard cursor < bytes.count else { return nil }
            if bytes[cursor] == UInt8(ascii: "*") {
                position = cursor + 1
                return .milestoneEnd
            }
            if bytes[cursor] == UInt8(ascii: "+") { cursor += 1 }
            let nameStart = cursor
            while cursor < bytes.count, Self.isNameByte(bytes[cursor]) {
                cursor += 1
            }
            guard cursor > nameStart else { return nil }
            let name = String(decoding: bytes[nameStart..<cursor], as: UTF8.self)
            if cursor < bytes.count, bytes[cursor] == UInt8(ascii: "*") {
                position = cursor + 1
                return .marker(name: name, closing: true)
            }
            if cursor < bytes.count, bytes[cursor] == UInt8(ascii: "|") {
                position = cursor + 1
                while position + 1 < bytes.count, !(bytes[position] == Self.backslash && bytes[position + 1] == UInt8(ascii: "*")) {
                    position += 1
                }
                position = min(bytes.count, position + 2)
                return .milestone(name: name)
            }
            position = cursor
            skipOneSpace()

            if name == "c" || name == "v" {
                while position < bytes.count, bytes[position] == UInt8(ascii: " ") || bytes[position] == UInt8(ascii: "\t") {
                    position += 1
                }
                let start = position
                while position < bytes.count, !Self.isSpace(bytes[position]), bytes[position] != Self.backslash {
                    position += 1
                }
                let number = String(substring(start, position))
                skipOneSpace()
                return name == "c" ? .chapter(number) : .verse(number)
            }
            if Self.lineMarkers.contains(name) {
                let start = position
                while position < bytes.count, bytes[position] != UInt8(ascii: "\n"), bytes[position] != Self.backslash {
                    position += 1
                }
                return .line(name: name, content: substring(start, position))
            }
            return .marker(name: name, closing: false)
        }

        private mutating func skipOneSpace() {
            guard position < bytes.count, Self.isSpace(bytes[position]) else { return }
            if bytes[position] == UInt8(ascii: "\r"), position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "\n") {
                position += 1
            }
            position += 1
        }

        private func substring(_ start: Int, _ end: Int) -> Substring {
            Substring(String(decoding: bytes[start..<end], as: UTF8.self))
        }

        private static func isNameByte(_ byte: UInt8) -> Bool {
            (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
                || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
                || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
                || byte == UInt8(ascii: "-")
        }

        private static func isSpace(_ byte: UInt8) -> Bool {
            byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
        }
    }
}
