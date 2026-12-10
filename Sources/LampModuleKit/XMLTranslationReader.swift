import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reads OSIS, Zefania and plain book/chapter/verse XML Bibles.
enum XMLTranslationReader {
    /// The format named by the document's root element, if it is one Lamp reads.
    static func format(of data: Data) -> LampTranslationSourceFormat? {
        let start = String(decoding: data.prefix(4096), as: UTF8.self)
        guard let root = rootElementName(in: start) else { return nil }
        switch localName(root).lowercased() {
        case "osis": return .osis
        case "xmlbible": return .zefania
        case "bible": return .xmlBible
        default: return nil
        }
    }

    /// `documents` are one Bible, whole or a book per file, all in `format`.
    static func read(_ documents: [Data], format: LampTranslationSourceFormat) throws -> LampImportedTranslation {
        let delegate: XMLBibleDelegate = format == .osis ? OSISDelegate() : VerseXMLDelegate()
        for data in documents {
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            guard parser.parsedWhole() else {
                let reason = parser.parserError?.localizedDescription ?? "unknown error"
                throw LampTranslationImportError.invalidXML("\(reason) (line \(parser.lineNumber))")
            }
        }
        let books = delegate.collector.finish()
        guard !books.isEmpty else {
            throw LampTranslationImportError.noScripture(skippedBooks: delegate.collector.report.skippedBooks)
        }
        return LampImportedTranslation(
            format: format,
            suggestedName: LampTranslationImporter.suggestion(delegate.metadata["title"]),
            suggestedAbbreviation: LampTranslationImporter.abbreviationSuggestion(delegate.metadata["abbreviation"]),
            language: LampTranslationImporter.iso639_1(delegate.metadata["language"]),
            copyright: LampTranslationImporter.suggestion(delegate.metadata["rights"]),
            report: delegate.collector.report,
            books: books
        )
    }

    /// What an OSIS title that is shown is, highest first: an acrostic
    /// letter by its type; a psalm's title by its type or by `canonical`,
    /// the text's own words, as a section heading never is (the collector
    /// keeps it to the Psalms); the first title of a major section, a
    /// division; and else a section. A subtitle's type is no tier of its
    /// own, so a canonical subtitle is a title and one opening a major
    /// section a division.
    static func osisTitleKind(type: String?, canonical: String?, opensDivision: Bool) -> LampHeadingKind {
        if type == "acrostic" { return .acrostic }
        if type == "psalm" || isTrue(canonical) { return .superscription }
        return opensDivision ? .division : .section
    }

    /// An XML Schema boolean, as OSIS's `canonical` is: `true` or `1`.
    static func isTrue(_ value: String?) -> Bool {
        let value = value?.trimmingCharacters(in: .whitespaces)
        return value == "true" || value == "1"
    }

    static func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    private static func rootElementName(in text: String) -> String? {
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "<") {
            rest = rest[rest.index(after: open)...]
            if rest.hasPrefix("!--") {
                guard let end = rest.range(of: "-->") else { return nil }
                rest = rest[end.upperBound...]
                continue
            }
            guard let first = rest.first, first.isLetter || first == "_" else { continue }
            return String(rest.prefix { !$0.isWhitespace && $0 != ">" && $0 != "/" })
        }
        return nil
    }
}

/// What both XML readers share: the collector, the file's description of
/// itself, and the stack of what each open element began.
private class XMLBibleDelegate: NSObject, XMLParserDelegate {
    enum Capture {
        /// A footnote: its words, and the styles and passages in them.
        case note(words: ImportedNoteBuilder, kind: String)
        /// An OSIS `<note type="crossReference">`: its `n`, its words as
        /// printed, and the passages its `<reference>`s name, nil once one
        /// names none that reads.
        case crossReference(label: String?, text: String, passages: [ImportedPassage]?)
        case heading(text: String, level: Int, kind: LampHeadingKind, beforeVerse: Int?)
        case metadata(key: String, text: String)
        case skipped
    }

    /// What closing an element undoes.
    enum Effect {
        case none
        case finishVerse
        case closeSpan(Int)
        /// Closes added words, which some sources run straight into the
        /// next word: `<transChange>he made</transChange><w>the</w>`.
        case closeAddition(Int)
        /// Closes a span of the note being read (`ImportedNoteBuilder`).
        case closeNoteSpan(Int)
        case endCapture
        case breakLine
        /// A poetry line closes: the words stay apart, and a line it marked
        /// with no words in it leaves none waiting.
        case endLine
    }

    var collector = TranslationCollector()
    var metadata: [String: String] = [:]
    var effects: [Effect] = []
    var captures: [Capture] = []
    /// Whether a note, a heading or content with no place in a verse is
    /// being read: its paragraphs, lines and stanzas are its own, not the
    /// verse's layout. Found by Codex.
    var isCapturing: Bool { !captures.isEmpty }
    private var separatesNextWord = false

    func start(_ name: String, attributes: [String: String]) -> Effect { .none }

    final func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        effects.append(start(XMLTranslationReader.localName(elementName), attributes: attributes))
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        guard let effect = effects.popLast() else { return }
        switch effect {
        case .none:
            break
        case .finishVerse:
            collector.finishVerse()
        case .closeSpan(let id):
            collector.closeSpan(id)
        case .closeAddition(let id):
            collector.closeSpan(id)
            separatesNextWord = true
        case .closeNoteSpan(let id):
            if case .note(var words, let kind)? = captures.last {
                words.close(id)
                captures[captures.count - 1] = .note(words: words, kind: kind)
            }
        case .breakLine:
            collector.breakLine()
        case .endLine:
            collector.breakLine()
            collector.endPoetryLine()
        case .endCapture:
            switch captures.popLast() {
            case .note(let words, let kind):
                collector.addFootnote(words, kind: kind)
            case .crossReference(let label, let text, let passages):
                collector.addCrossReference(label: label, refs: passages ?? [], text: text)
            case .heading(let text, let level, let kind, let beforeVerse):
                collector.addHeading(text, level: level, kind: kind, beforeVerse: beforeVerse)
            case .metadata(let key, let text):
                let value = TranslationCollector.collapsingWhitespace(text)
                if metadata[key] == nil, !value.isEmpty {
                    metadata[key] = value
                }
            case .skipped, nil:
                break
            }
        }
    }

    final func parser(_ parser: XMLParser, foundCharacters string: String) {
        text(string)
    }

    final func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text(String(decoding: CDATABlock, as: UTF8.self))
    }

    private func text(_ string: String) {
        guard let capture = captures.last else {
            if separatesNextWord {
                separatesNextWord = false
                if let first = string.first, first.isLetter || first.isNumber, collector.lastCharacter?.isLetter == true {
                    collector.breakLine()
                }
            }
            collector.appendText(string)
            return
        }
        switch capture {
        case .note(var words, let kind):
            words.append(string)
            captures[captures.count - 1] = .note(words: words, kind: kind)
        case .crossReference(let label, let text, let passages):
            captures[captures.count - 1] = .crossReference(label: label, text: text + string, passages: passages)
        case .heading(let text, let level, let kind, let beforeVerse):
            captures[captures.count - 1] = .heading(text: text + string, level: level, kind: kind, beforeVerse: beforeVerse)
        case .metadata(let key, let text):
            captures[captures.count - 1] = .metadata(key: key, text: text + string)
        case .skipped:
            break
        }
    }

    /// Notes and headings inside a heading, a note or skipped content are
    /// dropped with it.
    func beginCapture(_ capture: Capture) -> Effect {
        if let last = captures.last {
            switch last {
            case .heading, .note, .crossReference, .skipped:
                captures.append(.skipped)
                return .endCapture
            case .metadata:
                break
            }
        }
        captures.append(capture)
        return .endCapture
    }

    /// After a parse that stopped partway: close what it opened, so nothing
    /// half-read spills into the next document.
    func abandonOpenElements() {
        while let effect = effects.popLast() {
            switch effect {
            case .closeSpan(let id), .closeAddition(let id):
                collector.closeSpan(id)
            case .endCapture:
                _ = captures.popLast()
            case .none, .closeNoteSpan, .finishVerse, .breakLine, .endLine:
                break
            }
        }
        captures = []
    }

    /// Opens a span of `type` in the note being read, closed with the
    /// element; none outside a note, or in one dropped inside another.
    func openNoteSpan(_ type: String, passage: ImportedPassage? = nil) -> Effect {
        guard case .note(var words, let kind)? = captures.last else { return .none }
        let id = words.open(type, passage: passage)
        captures[captures.count - 1] = .note(words: words, kind: kind)
        return .closeNoteSpan(id)
    }

    func ensureLocation(book: Int, chapter: Int) {
        if collector.bookNumber != book {
            collector.startBook(book)
        }
        if collector.chapterNumber != chapter {
            collector.startChapter(chapter)
        }
    }
}

// MARK: - OSIS

/// OSIS with verses as containers or as `sID`/`eID` milestones, as SWORD,
/// eBible.org and Paratext write it.
private final class OSISDelegate: XMLBibleDelegate {
    private var headerDepth = 0
    private var readingWork = false
    private var finishedWork = false
    /// Words of Christ given as `<q sID … who="Jesus"/>` … `<q eID …/>`.
    private var quoteSpans: [String: Int] = [:]
    /// Some converters put every verse of a psalm in a line group of its
    /// own. Only a group after one of several lines starts a stanza.
    private var linesInGroup = 0
    private var linesInPreviousGroup = 0
    /// A major section (`\ms` in USFM) whose title, if it has one, is still
    /// to come: the next title shown is a division's, unless its own type or
    /// `canonical` says more (`osisTitleKind`). Ended as a title with words
    /// ends, not one that is empty or skipped; by a verse, a chapter or
    /// another division; or by the major section's own end, a container's
    /// close or its milestone's `eID`, which a section with no title comes
    /// to first.
    private var awaitedDivision: AwaitedDivision?
    /// Each `div` open now, by the number it was given as it began, so its
    /// end is known as the one awaited. Milestones end as they begin.
    private var openDivisions: [Int] = []
    private var divisionCount = 0

    private enum AwaitedDivision: Equatable {
        /// A container `div`, by its number.
        case container(Int)
        /// A milestone `div`, by its `sID`.
        case milestone(String)
    }
    /// The work the text's `osisID`s are in, and the one its `osisRef`s
    /// are in, from `<osisText>`; and the header's work being read.
    private var textWork: String?
    private var referenceWork: String?
    private var headerWork: String?

    override func start(_ name: String, attributes: [String: String]) -> Effect {
        if name == "header" {
            headerDepth += 1
            return .none
        }
        if headerDepth > 0 {
            return startInHeader(name, attributes: attributes)
        }

        // Most of a Bible with Strong's numbers is words: check for one first.
        if name == "w" { return word(attributes) }

        let isStart = attributes["eID"] == nil
        let isContainer = attributes["sID"] == nil && attributes["eID"] == nil

        switch name {
        case "reference":
            // A note's origin (USFM's `\xo`) is neither a target, so no note
            // links back to its own verse, nor part of the text as printed.
            // Found by Codex.
            if attributes["type"] == "annotateRef", case .crossReference? = captures.last {
                return beginCapture(.skipped)
            }
            // A cross-reference's passage, read only from its `osisRef`: one
            // without one, or with one that does not read, leaves the note
            // with its text alone.
            if case .crossReference(let label, let text, let passages)? = captures.last {
                let read = attributes["osisRef"].flatMap(TranslationCrossReferenceReading.passages(osisRef:))
                captures[captures.count - 1] = .crossReference(
                    label: label, text: text, passages: read.flatMap { read in passages.map { $0 + read } }
                )
            }
            // A footnote's passage, by the reading a cross-reference's is
            // read by, and only one in the text's versification; never its
            // origin, its own verse. Its words are the note's either way.
            if case .note? = captures.last, attributes["type"] != "annotateRef", referencesAreInTheTextsVersification,
               let read = attributes["osisRef"].flatMap(TranslationCrossReferenceReading.passages(osisRef:)),
               read.count == 1 {
                return openNoteSpan("scripture", passage: read[0])
            }
            return .none
        case "hi":
            // A style inside a note; in a verse's words, as before, none.
            return attributes["type"].flatMap { Self.noteStyles[$0] }.map { openNoteSpan($0) } ?? .none
        case "rdg", "catchWord":
            // A variant reading, and the words of the verse a note quotes,
            // printed in italics.
            return openNoteSpan("italic")
        case "osis", "osisCorpus", "foreign", "name", "abbr",
             "inscription", "mentioned", "date", "a", "salute", "signed", "closer":
            return .none
        case "transChange":
            return attributes["type"] == "added" ? .closeAddition(collector.openSpan(.added)) : .none
        case "seg":
            return attributes["type"] == "x-selah" ? .closeSpan(collector.openSpan(.selah)) : .none
        case "osisText":
            textWork = attributes["osisIDWork"]
            referenceWork = attributes["osisRefWork"]
            metadata["abbreviation"] = metadata["abbreviation"] ?? attributes["osisIDWork"]
            metadata["language"] = metadata["language"] ?? attributes["xml:lang"]
            return .none
        case "div":
            divisionCount += 1
            openDivisions.append(divisionCount)
            return startDivision(attributes, isStart: isStart, isContainer: isContainer)
        case "chapter":
            if isStart { awaitedDivision = nil }
            if isStart, let location = location(attributes["osisID"] ?? attributes["sID"]) {
                if let book = location.book { ensureLocation(book: book, chapter: location.chapter) }
            } else if !isStart {
                collector.finishVerse()
            }
            return isContainer ? .finishVerse : .none
        case "verse":
            guard isStart else {
                collector.finishVerse()
                return .none
            }
            awaitedDivision = nil
            startVerse(attributes["osisID"] ?? attributes["sID"])
            return isContainer ? .finishVerse : .none
        case "title":
            guard isContainer else { return .none }
            // A title not shown, a running head among them, leaves a major
            // section's own title still to come.
            if let type = attributes["type"], Self.skippedTitleTypes.contains(type) {
                return beginCapture(.skipped)
            }
            // The awaited division is taken only by a title that shows
            // words, as it ends.
            let type = attributes["type"]
            let level = ["psalm", "acrostic", "sub"].contains(type) ? 2 : attributes["level"].flatMap(Int.init) ?? 1
            let kind = XMLTranslationReader.osisTitleKind(
                type: type, canonical: attributes["canonical"], opensDivision: awaitedDivision != nil
            )
            return beginCapture(.heading(text: "", level: level, kind: kind, beforeVerse: nil))
        case "speaker":
            return beginCapture(.heading(text: "", level: 2, kind: .speaker, beforeVerse: nil))
        case "note":
            if attributes["type"] == "crossReference" {
                // Passages in another versification would open the wrong
                // verse: such a note keeps its text alone.
                return beginCapture(.crossReference(
                    label: attributes["n"], text: "", passages: referencesAreInTheTextsVersification ? [] : nil
                ))
            }
            return beginCapture(.note(words: ImportedNoteBuilder(), kind: Self.footnoteKind(attributes["type"])))
        case "figure", "index", "caption":
            return isContainer ? beginCapture(.skipped) : .none
        case "q":
            return quote(attributes, isStart: isStart, isContainer: isContainer)
        case "divineName":
            return .closeSpan(collector.openSpan(.divineName))
        case "p":
            if isStart, !isCapturing { collector.markParagraph() }
            return isContainer ? .breakLine : .none
        case "lg":
            if isCapturing {
                if !isStart { collector.breakLine() }
            } else if isStart {
                if linesInGroup > 0 { linesInPreviousGroup = linesInGroup }
                if linesInPreviousGroup > 1 { collector.markStanzaBreak() }
                linesInGroup = 0
            } else {
                collector.breakLine()
            }
            return isContainer ? .breakLine : .none
        case "l":
            guard isStart else {
                // A milestone line's end, `<l eID/>`.
                collector.breakLine()
                if !isCapturing { collector.endPoetryLine() }
                return .none
            }
            if attributes["type"] == "selah" {
                return isContainer ? .closeSpan(collector.openSpan(.selah)) : .none
            }
            if isCapturing { return isContainer ? .breakLine : .none }
            linesInGroup += 1
            collector.markPoetryLine(indent: attributes["level"].flatMap(Int.init) ?? 1)
            // A milestone `<l sID/>` ends as it starts, its line still open.
            return isContainer ? .endLine : .none
        case "lb", "list", "item", "table", "row", "cell", "head":
            collector.breakLine()
            return isContainer ? .breakLine : .none
        case "milestone":
            if !isCapturing, attributes["type"] == "x-p" || attributes["type"] == "pilcrow" || attributes["marker"] == "¶" {
                collector.markParagraph()
            }
            return .none
        default:
            collector.noteUnrecognized("<\(name)>")
            return .none
        }
    }

    /// Whether the text's `osisRef`s are in the versification of its own
    /// `osisID`s: they are where `<osisText>` names no other `osisRefWork`,
    /// or the header gives both works the same `refSystem`. Where it gives
    /// either none, or different ones, they are not, and a cross-reference
    /// keeps its text alone, since read as they stand they would open the
    /// wrong verse. Found by Codex. Mapping them through `LampVersification`
    /// is the follow-up.
    private var referencesAreInTheTextsVersification: Bool {
        guard let referenceWork, referenceWork != textWork else { return true }
        guard let textWork, let textSystem = metadata[Self.refSystemKey(textWork)],
              let referenceSystem = metadata[Self.refSystemKey(referenceWork)] else { return false }
        return textSystem == referenceSystem
    }

    private static func refSystemKey(_ work: String) -> String { "refSystem \(work)" }

    private func startInHeader(_ name: String, attributes: [String: String]) -> Effect {
        switch name {
        case "work":
            readingWork = !finishedWork
            headerWork = attributes["osisWork"]
            return .none
        case "title", "language", "rights":
            return readingWork ? beginCapture(.metadata(key: name, text: "")) : .none
        case "refSystem":
            return headerWork.map { beginCapture(.metadata(key: Self.refSystemKey($0), text: "")) } ?? .none
        default:
            return .none
        }
    }

    override func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let name = XMLTranslationReader.localName(elementName)
        if name == "header" {
            headerDepth -= 1
        } else if name == "work", readingWork {
            readingWork = false
            finishedWork = true
        } else if name == "div", headerDepth == 0, let ended = openDivisions.popLast(),
                  awaitedDivision == .container(ended) {
            awaitedDivision = nil
        } else if name == "title", case .endCapture? = effects.last, case .heading(let text, _, _, _)? = captures.last,
                  !TranslationCollector.collapsingWhitespace(text).isEmpty {
            // A title with words ends: it was the major section's, if one
            // was awaited. One empty, or of spaces, leaves it still to come.
            awaitedDivision = nil
        }
        super.parser(parser, didEndElement: elementName, namespaceURI: namespaceURI, qualifiedName: qualifiedName)
    }

    /// A parse that stopped partway leaves its divisions open: none of them
    /// will end, so none is still awaited.
    override func abandonOpenElements() {
        super.abandonOpenElements()
        openDivisions = []
        awaitedDivision = nil
    }

    /// The `<hi>` types a note's words draw, by the type each is.
    private static let noteStyles: [String: String] = ["italic": "italic", "bold": "bold", "small-caps": "smallcaps"]

    /// Titles the reader does not show: a book's or chapter's own, running
    /// heads, parallel passages and the like.
    private static let skippedTitleTypes: Set<String> = [
        "main", "chapter", "runningHead", "parallel", "scope", "x-chapterLabel",
    ]

    private func startDivision(_ attributes: [String: String], isStart: Bool, isContainer: Bool) -> Effect {
        guard isStart else {
            if let id = attributes["eID"], awaitedDivision == .milestone(id) { awaitedDivision = nil }
            return .none
        }
        if attributes["type"] == "majorSection" {
            awaitedDivision = isContainer ? .container(divisionCount) : attributes["sID"].map(AwaitedDivision.milestone)
        } else {
            awaitedDivision = nil
        }
        switch attributes["type"] {
        case "book":
            guard let id = attributes["osisID"] ?? attributes["sID"] else { return .none }
            if let book = LampCanonicalBooks.book(osisID: id) {
                if collector.bookNumber != book.number { collector.startBook(book.number) }
            } else {
                collector.skipBook(id)
            }
            quoteSpans = [:]
            return .none
        case "paragraph", "x-p":
            if !isCapturing { collector.markParagraph() }
            return isContainer ? .breakLine : .none
        case "introduction", "front", "back", "preface", "titlePage", "glossary", "coverPage", "index":
            return isContainer ? beginCapture(.skipped) : .none
        default:
            return .none
        }
    }

    private func startVerse(_ identifier: String?) {
        let references = (identifier ?? "").split(whereSeparator: \.isWhitespace)
        guard let first = references.first, let start = location(String(first)), let verse = start.verse else {
            return
        }
        guard let book = start.book else {
            collector.skipBook(String(first.split(separator: ".").first ?? first))
            return
        }
        ensureLocation(book: book, chapter: start.chapter)
        let last = references.count > 1 ? location(String(references[references.count - 1]))?.verse : nil
        collector.startVerse(verse, through: last)
    }

    private func quote(_ attributes: [String: String], isStart: Bool, isContainer: Bool) -> Effect {
        let marker = attributes["marker"] ?? ""
        if isContainer {
            return attributes["who"] == "Jesus" ? .closeSpan(collector.openSpan(.redLetter)) : .none
        }
        if isStart {
            collector.appendText(marker)
            if attributes["who"] == "Jesus", let id = attributes["sID"] {
                quoteSpans[id] = collector.openSpan(.redLetter)
            }
        } else {
            if let id = attributes["eID"], let span = quoteSpans.removeValue(forKey: id) {
                collector.closeSpan(span)
            }
            collector.appendText(marker)
        }
        return .none
    }

    private func word(_ attributes: [String: String]) -> Effect {
        guard let lemmaAttribute = attributes["lemma"], lemmaAttribute.contains("strong:") else { return .none }
        let lemmas = lemmaAttribute.split(whereSeparator: \.isWhitespace)
        let strongs = lemmas.compactMap { $0.hasPrefix("strong:") ? String($0.dropFirst("strong:".count)) : nil }
        let lemma = lemmas.first { $0.hasPrefix("lemma.") }
            .flatMap { $0.split(separator: ":", maxSplits: 1).last.map(String.init) }
        let morphology = (attributes["morph"] ?? "").split(whereSeparator: \.isWhitespace)
            .map { USFMTranslationReader.withoutMorphologyScheme(String($0)) }
        return .closeSpan(collector.openSpan(.word(
            strongs: strongs,
            morphology: morphology.isEmpty ? nil : morphology.joined(separator: ","),
            lemma: lemma
        )))
    }

    /// "Gen.1.1" → (1, 1, 1); a book outside the 66 gives a nil book.
    private func location(_ osisID: String?) -> (book: Int?, chapter: Int, verse: Int?)? {
        guard let osisID else { return nil }
        let parts = osisID.split(separator: "!").first.map { $0.split(separator: ".") } ?? []
        guard parts.count >= 2, let chapter = Int(parts[1]) else { return nil }
        let verse = parts.count >= 3 ? Int(parts[2]) : nil
        return (LampCanonicalBooks.book(osisID: String(parts[0]))?.number, chapter, verse)
    }

    private static func footnoteKind(_ type: String?) -> String {
        switch type {
        case "variant": "manuscript"
        case "alternative": "alternate"
        case "explanation", "study": "explanation"
        default: "translation"
        }
    }
}

/// OSIS a verse at a time, as SWORD stores it. One delegate reads every
/// verse, so what runs across verses — words of Christ given as milestones —
/// carries on from one to the next.
final class OSISFragmentReader {
    private let delegate = OSISDelegate()

    var collector: TranslationCollector {
        get { delegate.collector }
        set { delegate.collector = newValue }
    }

    func read(_ fragment: String, osisID: String) {
        let parser = XMLParser(data: Data("<verse osisID=\"\(osisID)\">\(fragment)</verse>".utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard !parser.parsedWhole() else { return }
        // A verse that isn't well-formed keeps its words, without its markup.
        delegate.abandonOpenElements()
        delegate.collector.discardVerseText()
        delegate.collector.appendText(TagText.plain(fragment))
        delegate.collector.finishVerse()
        delegate.collector.noteUnrecognized("malformed OSIS")
    }
}

/// Text with its tags taken out and its entities read.
enum TagText {
    static func plain(_ markup: String) -> String {
        decodingEntities(markup.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression))
    }

    static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            let afterAmpersand = rest[rest.index(after: ampersand)...]
            guard let semicolon = afterAmpersand.prefix(10).firstIndex(of: ";") else {
                result += "&"
                rest = afterAmpersand
                continue
            }
            let name = afterAmpersand[..<semicolon]
            if let character = character(forEntity: String(name)) {
                result.append(character)
            } else {
                result += "&\(name);"
            }
            rest = afterAmpersand[afterAmpersand.index(after: semicolon)...]
        }
        return result + rest
    }

    private static func character(forEntity name: String) -> Character? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{00A0}"
        default:
            let number = name.hasPrefix("#x") || name.hasPrefix("#X")
                ? UInt32(name.dropFirst(2), radix: 16)
                : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
            return number.flatMap(Unicode.Scalar.init).map(Character.init)
        }
    }
}

// MARK: - Zefania and plain XML

/// Zefania (`XMLBIBLE` / `BIBLEBOOK` / `CHAPTER` / `VERS`) and the plainer
/// formats shaped like it: `<b n><c n><v n>` and Beblia's
/// `<book number><chapter number><verse number>`.
private final class VerseXMLDelegate: XMLBibleDelegate {
    private var readingInformation = false

    override func start(_ name: String, attributes: [String: String]) -> Effect {
        let name = name.lowercased()
        if readingInformation {
            switch name {
            case "title", "identifier", "language", "rights":
                return beginCapture(.metadata(key: name == "identifier" ? "abbreviation" : name, text: ""))
            default:
                return .none
            }
        }

        switch name {
        case "xmlbible", "bible":
            metadata["title"] = metadata["title"] ?? attributes["biblename"] ?? attributes["translation"] ?? attributes["name"]
            return .none
        case "information":
            readingInformation = true
            return .none
        case "testament", "div", "sup":
            return .none
        case "biblebook", "book", "b":
            startBook(attributes)
            return .none
        case "chapter", "c":
            if collector.bookNumber != nil, let chapter = Self.number(attributes, keys: ["cnumber", "number", "n"]) {
                collector.startChapter(chapter)
            }
            return .none
        case "vers", "verse", "v":
            let value = attributes["vnumber"] ?? attributes["number"] ?? attributes["n"] ?? ""
            guard collector.chapterNumber != nil, let verse = Int(value.prefix(while: \.isNumber)) else {
                return .none
            }
            let afterDash = value.drop(while: { $0 != "-" }).dropFirst()
            collector.startVerse(verse, through: Int(afterDash.prefix(while: \.isNumber)))
            return .finishVerse
        case "caption":
            let beforeVerse = attributes["vref"].flatMap { Int($0.prefix(while: \.isNumber)) }
            return beginCapture(.heading(text: "", level: 1, kind: .section, beforeVerse: beforeVerse))
        case "gr", "gram":
            return word(attributes)
        case "style":
            guard let style = Self.style(attributes) else { return .none }
            return .closeSpan(collector.openSpan(style))
        case "note":
            return beginCapture(.note(words: ImportedNoteBuilder(), kind: "translation"))
        case "br":
            collector.breakLine()
            return .none
        case "xref", "media", "prolog", "remark":
            return beginCapture(.skipped)
        default:
            collector.noteUnrecognized("<\(name)>")
            return .none
        }
    }

    override func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if XMLTranslationReader.localName(elementName).lowercased() == "information" {
            readingInformation = false
        }
        super.parser(parser, didEndElement: elementName, namespaceURI: namespaceURI, qualifiedName: qualifiedName)
    }

    private func startBook(_ attributes: [String: String]) {
        let name = attributes["bname"] ?? attributes["name"] ?? attributes["bsname"]
        if let number = Self.number(attributes, keys: ["bnumber", "number", "id", "n"]) {
            if let book = LampCanonicalBooks.book(number) {
                collector.startBook(book.number)
            } else {
                collector.skipBook(name ?? "Book \(number)")
            }
            return
        }
        let label = name ?? attributes["n"] ?? ""
        if let book = LampCanonicalBooks.book(named: label) {
            collector.startBook(book.number)
        } else {
            collector.skipBook(label.isEmpty ? "Unnamed book" : label)
        }
    }

    /// `str` holds bare numbers in Zefania; the testament says which lexicon.
    private func word(_ attributes: [String: String]) -> Effect {
        let prefix = (collector.bookNumber ?? 1) <= 39 ? "H" : "G"
        let strongs = (attributes["str"] ?? "").split(whereSeparator: \.isWhitespace).map { key in
            key.first?.isLetter == true ? String(key) : prefix + key
        }
        guard !strongs.isEmpty else { return .none }
        return .closeSpan(collector.openSpan(.word(strongs: strongs, morphology: attributes["rmac"])))
    }

    private static func style(_ attributes: [String: String]) -> SpanStyle? {
        let css = (attributes["css"] ?? "").lowercased().filter { !$0.isWhitespace }
        if css.contains("color:red") || css.contains("#ff0000") || css.contains("#f00") {
            return .redLetter
        }
        switch attributes["fs"]?.lowercased() {
        case "italic": return .added
        case "divinename", "small-caps": return .divineName
        default: return nil
        }
    }

    private static func number(_ attributes: [String: String], keys: [String]) -> Int? {
        for key in keys {
            if let value = attributes[key], let number = Int(value.trimmingCharacters(in: .whitespaces)) {
                return number
            }
        }
        return nil
    }
}
