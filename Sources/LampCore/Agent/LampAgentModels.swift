import Foundation
import LampModuleKit

public struct LampAgentModule: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: LampModuleKind
    public let name: String
    public let abbreviation: String?
    public let language: String?
    public let isBundled: Bool
    public let isPersonal: Bool
    /// For a translation, whether its words are tagged with Strong's numbers,
    /// which `analyze_strongs` and a `strongs_key` search need. Absent for
    /// every other kind.
    public let tagsStrongs: Bool?

    public init(
        id: String,
        kind: LampModuleKind,
        name: String,
        abbreviation: String? = nil,
        language: String? = nil,
        isBundled: Bool = false,
        isPersonal: Bool = false,
        tagsStrongs: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.abbreviation = abbreviation
        self.language = language
        self.isBundled = isBundled
        self.isPersonal = isPersonal
        self.tagsStrongs = tagsStrongs
    }
}

public struct LampAgentReferencePoint: Codable, Equatable, Sendable {
    public let book: Int
    public let chapter: Int
    public let verse: Int?

    public init(book: Int, chapter: Int, verse: Int? = nil) {
        self.book = book
        self.chapter = chapter
        self.verse = verse
    }

    public var reference: Int? {
        verse.map { book * 1_000_000 + chapter * 1_000 + $0 }
    }
}

public struct LampAgentReferenceRange: Codable, Equatable, Sendable {
    public let start: LampAgentReferencePoint
    public let end: LampAgentReferencePoint

    public init(start: LampAgentReferencePoint, end: LampAgentReferencePoint) {
        self.start = start
        self.end = end
    }
}

public struct LampAgentSearchResult: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: LampModuleKind
    public let moduleID: String
    public let moduleName: String
    public let title: String
    public let subtitle: String?
    public let snippet: String
    public let reference: String?
    /// A dictionary article found by its title or words.
    public let entryKey: String?

    public init(
        id: String,
        kind: LampModuleKind,
        moduleID: String,
        moduleName: String,
        title: String,
        subtitle: String?,
        snippet: String,
        reference: String?,
        entryKey: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.title = title
        self.subtitle = subtitle
        self.snippet = snippet
        self.reference = reference
        self.entryKey = entryKey
    }
}

public struct LampAgentAnnotation: Codable, Equatable, Sendable {
    public let kind: String
    public let text: String?
    public let startOffset: Int
    public let endOffset: Int
    public let strongs: String?
    public let lemma: String?
    public let morphology: String?
    /// The morphology code read out, when the key says which language it is.
    /// Here so that reading a passage needs no further call per word.
    public let parsing: String?
    public let scriptureReference: String?
    /// The word's English in its verse, and STEPBible's lettered number beside
    /// `strongs`, where the text gives them (`LampVerseAnnotation`).
    public let gloss: String?
    public let subKey: String?

    public init(
        kind: String,
        text: String?,
        startOffset: Int,
        endOffset: Int,
        strongs: String?,
        lemma: String?,
        morphology: String?,
        parsing: String? = nil,
        scriptureReference: String?,
        gloss: String? = nil,
        subKey: String? = nil
    ) {
        self.kind = kind
        self.text = text
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.strongs = strongs
        self.lemma = lemma
        self.morphology = morphology
        self.parsing = parsing
        self.scriptureReference = scriptureReference
        self.gloss = gloss
        self.subKey = subKey
    }
}

public struct LampAgentVerse: Codable, Equatable, Identifiable, Sendable {
    public var id: Int { referenceID }
    public let referenceID: Int
    public let reference: String
    public let number: Int
    public let text: String
    public let beginsParagraph: Bool
    public let annotations: [LampAgentAnnotation]

    public init(
        referenceID: Int,
        reference: String,
        number: Int,
        text: String,
        beginsParagraph: Bool,
        annotations: [LampAgentAnnotation]
    ) {
        self.referenceID = referenceID
        self.reference = reference
        self.number = number
        self.text = text
        self.beginsParagraph = beginsParagraph
        self.annotations = annotations
    }
}

public struct LampAgentHeading: Codable, Equatable, Sendable {
    public let beforeReference: String
    public let level: Int
    public let text: String

    public init(beforeReference: String, level: Int, text: String) {
        self.beforeReference = beforeReference
        self.level = level
        self.text = text
    }
}

public struct LampAgentTranslationPassage: Codable, Equatable, Sendable {
    public let translationID: String
    public let translationName: String
    public let translationAbbreviation: String?
    public let reference: String
    public let verses: [LampAgentVerse]
    public let headings: [LampAgentHeading]
    public let wasTruncated: Bool

    public init(
        translationID: String,
        translationName: String,
        translationAbbreviation: String?,
        reference: String,
        verses: [LampAgentVerse],
        headings: [LampAgentHeading],
        wasTruncated: Bool
    ) {
        self.translationID = translationID
        self.translationName = translationName
        self.translationAbbreviation = translationAbbreviation
        self.reference = reference
        self.verses = verses
        self.headings = headings
        self.wasTruncated = wasTruncated
    }
}

/// One call's worth of commentary on a range, and where the next call starts
/// when the range holds more than fits in one.
public struct LampAgentCommentaryReading: Codable, Equatable, Sendable {
    public let units: [LampAgentCommentary]
    /// The `offset` that continues from here, or nil when nothing is left.
    public let nextOffset: Int?

    public init(units: [LampAgentCommentary], nextOffset: Int?) {
        self.units = units
        self.nextOffset = nextOffset
    }
}

public struct LampAgentCommentary: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(moduleID):\(unitID)" }
    public let unitID: String
    public let moduleID: String
    public let moduleName: String
    public let seriesAbbreviation: String?
    public let reference: String
    /// The headings this unit sits under, outermost first.
    public let sections: [String]?
    public let title: String?
    public let introduction: String?
    public let translation: String?
    public let commentary: String?
    public let footnotes: String?

    public init(
        unitID: String,
        moduleID: String,
        moduleName: String,
        seriesAbbreviation: String?,
        reference: String,
        sections: [String]? = nil,
        title: String?,
        introduction: String?,
        translation: String?,
        commentary: String?,
        footnotes: String?
    ) {
        self.unitID = unitID
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.seriesAbbreviation = seriesAbbreviation
        self.reference = reference
        self.sections = sections
        self.title = title
        self.introduction = introduction
        self.translation = translation
        self.commentary = commentary
        self.footnotes = footnotes
    }
}

public struct LampAgentDictionarySense: Codable, Equatable, Sendable {
    /// The mark the lexicon prints for this sense ("1.", "a."), where it
    /// prints one.
    public let label: String?
    public let partOfSpeech: String?
    public let gloss: String?
    public let shortDefinition: String?
    public let definition: String?
    public let derivation: String?
    public let usage: String?
    public let relatedEntries: [String]
    /// The Hebrew words the lexicon says the Septuagint renders with this
    /// word, each with its Strong's number where one fits. Absent, rather
    /// than empty, for the lexicons that carry no such note.
    public let septuagintHebrew: [LampAgentSeptuagintHebrew]?
    /// The verses the lexicon files under this sense, readable ("Romans
    /// 8:3"), each once in its order, at most `referencesShown`. Absent
    /// where the sense's own text already cites every one, itself or in a
    /// passage holding it, so a lexicon that cites all it files says
    /// nothing twice.
    public let references: [String]?
    /// How many different filed passages are left out of `references`
    /// past the cap.
    public let referencesOmitted: Int?
    /// The Louw–Nida number, domain and subdomain, where the lexicon gives
    /// them.
    public let louwNida: String?
    public let domain: String?
    public let subdomain: String?
    /// The senses printed under this one, each with its own text and links
    /// (record 0144). Absent, rather than empty, for a sense with none.
    public let senses: [LampAgentDictionarySense]?

    /// The most filed verses one sense lists: Louw–Nida files thousands
    /// under a few meanings.
    public static let referencesShown = 200

    public init(_ sense: LampDictionarySense) {
        label = sense.label
        partOfSpeech = sense.partOfSpeech
        gloss = sense.gloss
        shortDefinition = sense.shortDefinition
        definition = sense.definition
        derivation = sense.derivation
        usage = sense.usage
        // Each entry once, though a sense links it from several places.
        // Found by Codex.
        var seen = Set<String>()
        relatedEntries = sense.dictionaryLinks.map(\.key).filter { seen.insert($0).inserted }
        let hebrew = sense.septuagintHebrew.map(LampAgentSeptuagintHebrew.init)
        septuagintHebrew = hebrew.isEmpty ? nil : hebrew
        // A passage with no end written ends where it starts.
        struct Passage: Hashable { let start: Int, end: Int }
        func passage(_ link: LampScriptureLink) -> Passage {
            Passage(start: link.startReference, end: link.endReference ?? link.startReference)
        }
        // Each filed passage once, in the order filed, so repeats don't use
        // up the list.
        var filedOnce = Set<Passage>()
        let filed = sense.references.map(passage).filter { filedOnce.insert($0).inserted }
        // A passage is cited only where the agent is shown the citation: an
        // annotation placed, by its range, on words of a field given above.
        // One in a blank field, under a key not given, or in a filed verse's
        // own note has no range; one placed on nothing but space shows no
        // words. Neither is a citation the agent can see.
        let fields: [LampDictionaryStyle.Field: [Unicode.Scalar]] = [
            .gloss: sense.gloss, .shortDefinition: sense.shortDefinition, .definition: sense.definition,
            .derivation: sense.derivation, .usage: sense.usage,
        ].compactMapValues { $0.map { Array($0.unicodeScalars) } }
        func showsWords(_ link: LampScriptureLink) -> Bool {
            guard let field = link.field, let range = link.range, let text = fields[field] else { return false }
            let placed = range.clamped(to: 0..<text.count)
            return text[placed].contains { !$0.properties.isWhitespace }
        }
        // A cited passage covers every filed one inside it: "1 Cor 3:1-3"
        // cites 3:3. The citations by start, each with the furthest end of
        // those starting at or before it, so a filed passage is inside one
        // exactly when the last citation starting at or before it reaches
        // its end: a binary search, where a common word files thousands.
        let citations = sense.scriptureLinks.filter(showsWords).map(passage).sorted { $0.start < $1.start }
        var reach: [Int] = []
        for citation in citations { reach.append(max(reach.last ?? citation.end, citation.end)) }
        func isCited(_ filed: Passage) -> Bool {
            // How many citations start at or before the filed passage.
            var low = 0, high = citations.count
            while low < high {
                let middle = (low + high) / 2
                if citations[middle].start <= filed.start { low = middle + 1 } else { high = middle }
            }
            return low > 0 && reach[low - 1] >= filed.end
        }
        if filed.allSatisfy(isCited) {
            references = nil
            referencesOmitted = nil
        } else {
            references = filed.prefix(Self.referencesShown).map {
                LampBibleReferenceFormatter.describeRange(from: $0.start, to: $0.end)
            }
            let omitted = filed.count - Self.referencesShown
            referencesOmitted = omitted > 0 ? omitted : nil
        }
        louwNida = sense.louwNida
        domain = sense.domain
        subdomain = sense.subdomain
        senses = sense.children.isEmpty ? nil : sense.children.map(LampAgentDictionarySense.init)
    }
}

public struct LampAgentSeptuagintHebrew: Codable, Equatable, Sendable {
    public let text: String
    public let stem: String?
    public let strongs: String?

    public init(_ hebrew: LampSeptuagintHebrew) {
        text = hebrew.text
        stem = hebrew.stem
        strongs = hebrew.strongs
    }
}

public struct LampAgentDictionaryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(moduleID):\(entryID)" }
    public let entryID: String
    public let moduleID: String
    public let moduleName: String
    public let key: String
    public let lemma: String
    public let transliteration: String?
    public let pronunciation: String?
    public let senses: [LampAgentDictionarySense]
    /// The keys asked for that lead to this entry through a lexicon's own
    /// numbering: a Strong's Hebrew number leads to the BDB entries it maps
    /// to, often more than one, and two numbers can lead to one entry.
    /// Absent for an entry found only by the key itself.
    public let mappedFrom: [String]?
    public let hasArticle: Bool?

    public init(_ entry: LampDictionaryResult, mappedFrom: [String]? = nil, hasArticle: Bool? = nil) {
        self.mappedFrom = mappedFrom
        self.hasArticle = hasArticle
        entryID = entry.entryID
        moduleID = entry.moduleID
        moduleName = entry.moduleName
        key = entry.key
        lemma = entry.lemma
        transliteration = entry.transliteration
        pronunciation = entry.pronunciation
        senses = entry.senses.map(LampAgentDictionarySense.init)
    }
}

/// One page in print order. Block numbers start at zero.
public struct LampAgentDictionaryArticle: Codable, Equatable, Sendable {
    public struct Heading: Codable, Equatable, Sendable {
        public let title: String
        public let level: Int
        public let block: Int
    }

    public struct Part: Codable, Equatable, Sendable {
        /// Present where the heading is drawn, once across all pages.
        public let heading: String?
        public let block: Int
        public let text: String
        /// Only a line too long for a page on its own is shortened.
        public let wasTruncated: Bool?
    }

    public let moduleID: String
    public let key: String
    public let title: String
    public let division: String?
    /// As many as fit on the first page, up to 200.
    public let headings: [Heading]?
    public let parts: [Part]
    public let next: String?
}

public struct LampAgentReadingPlan: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let author: String?
    public let fullDescription: String?
    public let duration: Int
    public let readingsPerDay: Int?

    public init(_ plan: LampReadingPlan) {
        id = plan.id
        name = plan.name
        description = plan.description
        author = plan.author
        fullDescription = plan.fullDescription
        duration = plan.duration
        readingsPerDay = plan.readingsPerDay
    }
}

public struct LampAgentPlanReading: Codable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let reference: String

    public init(_ reading: LampPlanReading) {
        id = reading.id
        reference = reading.displayDescription
    }
}

public struct LampAgentReadingPlanDay: Codable, Equatable, Sendable {
    public let planID: String
    public let day: Int
    public let readings: [LampAgentPlanReading]

    public init(_ planDay: LampReadingPlanDay) {
        planID = planDay.planID
        day = planDay.day
        readings = planDay.readings.map(LampAgentPlanReading.init)
    }
}

/// A reading plan asked for in the words an agent writes: passages as people
/// write them, a start date as 2026-11-01, rest days by name. Whatever asks,
/// a tool's arguments or the on-device model's answer, says it this way.
public struct LampAgentReadingPlanRequest: Codable, Equatable, Sendable {
    public struct Track: Codable, Equatable, Sendable {
        /// Read in order: "Matthew–John", "Psalms 1–41", "NT".
        public var passages: [String]
        public var chaptersPerDay: Int?

        public init(passages: [String], chaptersPerDay: Int? = nil) {
            self.passages = passages
            self.chaptersPerDay = chaptersPerDay
        }
    }

    public var name: String
    public var description: String?
    public var tracks: [Track]
    public var readingDays: Int?
    /// The first day, as year-month-day. Nil is today.
    public var startDate: String?
    /// "saturday", "sun", or "weekends" for both.
    public var restDays: [String]?

    public init(
        name: String,
        description: String? = nil,
        tracks: [Track],
        readingDays: Int? = nil,
        startDate: String? = nil,
        restDays: [String]? = nil
    ) {
        self.name = name
        self.description = description
        self.tracks = tracks
        self.readingDays = readingDays
        self.startDate = startDate
        self.restDays = restDays
    }

    public func request(
        today: Date = Date(),
        calendar: Calendar = LampPlanCalendar.calendar
    ) throws -> LampReadingPlanRequest {
        LampReadingPlanRequest(
            name: name,
            description: description,
            tracks: try tracks.map { track in
                .init(passages: try track.passages.map(LampPlanPassage.init), chaptersPerDay: track.chaptersPerDay)
            },
            readingDays: readingDays,
            start: try startDate.map { try Self.date($0, calendar: calendar) } ?? today,
            restDays: Set(try (restDays ?? []).flatMap(Self.weekdays))
        )
    }

    private static func date(_ text: String, calendar: Calendar) throws -> Date {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-").compactMap { Int($0) }
        let components = parts.count == 3 ? DateComponents(year: parts[0], month: parts[1], day: parts[2]) : nil
        guard let components,
              let date = calendar.date(from: components),
              // No 30 February rolled over into March.
              calendar.dateComponents([.year, .month, .day], from: date) == components else {
            throw LampReadingPlanError.unknownDate(text)
        }
        return date
    }

    /// A weekday by its name or the start of it, "sat" or "thurs", one or
    /// many: "sundays".
    private static func weekdays(_ text: String) throws -> [LampWeekday] {
        var name = text.trimmingCharacters(in: .whitespaces).lowercased()
        if name == "weekend" || name == "weekends" { return [.saturday, .sunday] }
        if name.count > 3 && name.hasSuffix("s") { name.removeLast() }
        guard name.count >= 3,
              let day = LampWeekday.allCases.first(where: { $0.rawValue.hasPrefix(name) }) else {
            throw LampReadingPlanError.unknownWeekday(text)
        }
        return [day]
    }
}

/// A made plan as an agent shows it, before anything is added.
public struct LampAgentReadingPlanDraft: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        /// Year-month-day.
        public let date: String
        /// The plan's day number, as read_plan_day takes it.
        public let day: Int
        public let readings: [String]
    }

    public let name: String
    public let description: String?
    public let readingDays: Int
    public let readingsPerDay: Int?
    public let days: [Day]

    public init(_ draft: LampReadingPlanDraft, calendar: Calendar = LampPlanCalendar.calendar) {
        name = draft.plan.name
        description = draft.plan.description
        readingDays = draft.plan.duration
        readingsPerDay = draft.plan.readingsPerDay
        days = draft.days.map { day in
            let parts = calendar.dateComponents([.year, .month, .day], from: day.date)
            return Day(
                date: String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0),
                day: day.number,
                readings: day.readings.map(\.displayDescription)
            )
        }
    }
}

public struct LampAgentDevotional: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let moduleID: String
    public let moduleName: String
    public let title: String
    public let subtitle: String?
    public let author: String?
    public let date: String?
    public let tags: [String]
    public let category: String?
    public let seriesName: String?
    public let seriesOrder: Int?
    public let keyScriptures: [String]
    public let summary: String?
    public let content: String
    public let footnotes: String?

    public init(_ devotional: LampDevotional, content: String? = nil) {
        id = devotional.id
        moduleID = devotional.moduleID
        moduleName = devotional.moduleName
        title = devotional.title
        subtitle = devotional.subtitle
        author = devotional.author
        date = devotional.date
        tags = devotional.tags
        category = devotional.category
        seriesName = devotional.seriesName
        seriesOrder = devotional.seriesOrder
        keyScriptures = devotional.keyScriptures.map(\.displayDescription)
        summary = devotional.summary
        self.content = content ?? devotional.content
        footnotes = devotional.footnotes
    }
}

public struct LampAgentBook: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let description: String?
    public let author: String?
    public let editor: String?
    public let publisher: String?
    public let year: Int?
    public let language: String
    public let tags: [String]

    public init(_ book: LampBook) {
        id = book.id
        title = book.title
        subtitle = book.subtitle
        description = book.description
        author = book.author
        editor = book.editor
        publisher = book.publisher
        year = book.year
        language = book.language
        tags = book.tags
    }
}

public struct LampAgentBookSectionSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: String { sectionID }
    public let sectionID: String
    public let parentSectionID: String?
    public let type: String
    public let number: String?
    public let title: String
    public let subtitle: String?
    public let depth: Int
    public let keyScriptures: [String]

    public init(_ section: LampBookSection) {
        sectionID = section.sectionID
        parentSectionID = section.parentID.map { parentID in
            let prefix = "\(section.moduleID):"
            return parentID.hasPrefix(prefix) ? String(parentID.dropFirst(prefix.count)) : parentID
        }
        type = section.type
        number = section.number
        title = section.title
        subtitle = section.subtitle
        depth = section.depth
        keyScriptures = section.keyScriptures.map(\.displayDescription)
    }
}

public struct LampAgentBookSection: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(moduleID):\(section.sectionID)" }
    public let moduleID: String
    public let section: LampAgentBookSectionSummary
    public let content: String

    public init(_ section: LampBookSection, content: String? = nil) {
        moduleID = section.moduleID
        self.section = LampAgentBookSectionSummary(section)
        self.content = content ?? section.content
    }
}

public struct LampAgentQuizModule: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let planID: String
    public let name: String
    public let description: String?
    public let questionsPerReading: Int
    public let ageGroups: [LampQuizAgeGroup]

    public init(_ module: LampQuizModule) {
        id = module.id
        planID = module.planID
        name = module.name
        description = module.description
        questionsPerReading = module.questionsPerReading
        ageGroups = module.ageGroups
    }
}

public struct LampAgentQuizQuestion: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let moduleID: String
    public let day: Int
    public let reference: String
    public let ageGroup: String
    public let questionIndex: Int
    public let question: String
    public let answer: String
    public let theme: String
    public let isChristFocused: Bool
    public let references: [String]
    public let crossReferences: [String]

    public init(_ question: LampQuizQuestion) {
        id = question.id
        moduleID = question.moduleID
        day = question.day
        reference = question.readingDescription
        ageGroup = question.ageGroup
        questionIndex = question.questionIndex
        self.question = question.question
        answer = question.answer
        theme = question.theme
        isChristFocused = question.isChristFocused
        references = question.references.map {
            LampBibleReferenceFormatter.describeRange(from: $0, to: $0)
        }
        crossReferences = question.crossReferences.map {
            LampBibleReferenceFormatter.describeRange(from: $0, to: $0)
        }
    }
}

public struct LampAgentNote: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let moduleID: String
    public let reference: String
    public let title: String?
    public let content: String
    public let verseReferences: [String]

    public init(_ note: LampVerseNote) {
        id = note.id
        moduleID = note.moduleID
        reference = LampBibleReferenceFormatter.describeRange(from: note.reference, to: note.reference)
        title = note.title
        content = note.content
        verseReferences = note.verseReferences.map {
            LampBibleReferenceFormatter.describeRange(from: $0, to: $0)
        }
    }
}

public struct LampAgentHighlight: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let setID: String
    public let translationID: String
    public let reference: String
    public let startOffset: Int
    public let endOffset: Int
    public let style: LampHighlightStyle
    public let color: String?

    public init(_ highlight: LampVerseHighlight) {
        id = highlight.id
        setID = highlight.setID
        translationID = highlight.translationID
        reference = LampBibleReferenceFormatter.describeRange(
            from: highlight.reference,
            to: highlight.reference
        )
        startOffset = highlight.startOffset
        endOffset = highlight.endOffset
        style = highlight.style
        color = highlight.color
    }
}

public struct LampAgentStudyMaterial: Codable, Equatable, Sendable {
    public let translationID: String
    public let reference: String
    public let annotations: [LampAgentAnnotation]
    public let footnotes: [String]
    public let notes: [LampAgentNote]
    public let highlights: [LampAgentHighlight]

    public init(
        translationID: String,
        reference: String,
        annotations: [LampAgentAnnotation],
        footnotes: [String],
        notes: [LampAgentNote],
        highlights: [LampAgentHighlight]
    ) {
        self.translationID = translationID
        self.reference = reference
        self.annotations = annotations
        self.footnotes = footnotes
        self.notes = notes
        self.highlights = highlights
    }
}

/// A Strong's key analysed in one translation, for an agent to read, quote or
/// chart. Every count comes from the installed text, so a chart drawn from it
/// says what the library says.
public struct LampAgentStrongsAnalysis: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let key: String
        public let lemma: String?
        public let transliteration: String?
        public let gloss: String?

        public init(key: String, lemma: String?, transliteration: String?, gloss: String?) {
            self.key = key
            self.lemma = lemma
            self.transliteration = transliteration
            self.gloss = gloss
        }
    }

    public struct Count: Codable, Equatable, Sendable {
        public let text: String
        public let count: Int

        public init(text: String, count: Int) {
            self.text = text
            self.count = count
        }
    }

    public struct Rendering: Codable, Equatable, Sendable {
        /// Empty for tags with no English of their own.
        public let text: String
        public let count: Int
        public let variants: [Count]

        public init(text: String, count: Int, variants: [Count]) {
            self.text = text
            self.count = count
            self.variants = variants
        }
    }

    public struct Parsing: Codable, Equatable, Sendable {
        public let code: String
        public let description: String?
        public let count: Int

        public init(code: String, description: String?, count: Int) {
            self.code = code
            self.description = description
            self.count = count
        }
    }

    public struct Grammar: Codable, Equatable, Sendable {
        public let feature: String
        public let value: String
        public let count: Int

        public init(feature: String, value: String, count: Int) {
            self.feature = feature
            self.value = value
            self.count = count
        }
    }

    public struct Division: Codable, Equatable, Sendable {
        public let name: String
        public let firstBook: Int
        public let lastBook: Int
        public let occurrences: Int
        /// The division's verses holding the key.
        public let verses: Int
        public let taggedWords: Int
        public let expectedOccurrences: Double
        /// Occurrences per thousand of the division's tagged words.
        public let perThousandWords: Double
        /// `more`, `fewer` or `asExpected`: whether the count differs from
        /// what the division's share of the words predicts beyond what chance
        /// explains (log-likelihood, p < 0.001).
        public let standing: String

        public init(_ division: LampStrongsAnalysis.Division) {
            name = division.name
            firstBook = division.bookRange.lowerBound
            lastBook = division.bookRange.upperBound
            occurrences = division.occurrenceCount
            verses = division.verseCount
            taggedWords = division.wordCount
            expectedOccurrences = (division.expectedCount * 10).rounded() / 10
            perThousandWords = (division.ratePerThousandWords * 100).rounded() / 100
            standing = division.expectation.rawValue
        }
    }

    public struct Companion: Codable, Equatable, Sendable {
        public let entry: Entry
        public let sharedVerses: Int
        public let verses: Int
        /// How many times more often the two share a verse than chance predicts.
        public let timesChance: Double

        public init(entry: Entry, sharedVerses: Int, verses: Int, timesChance: Double) {
            self.entry = entry
            self.sharedVerses = sharedVerses
            self.verses = verses
            self.timesChance = timesChance
        }
    }

    public let entry: Entry
    public let translationID: String
    public let translationName: String
    public let occurrences: Int
    /// Verses holding the key.
    public let verses: Int
    /// Tagged words of the key's language in range: what the rates measure against.
    public let taggedWords: Int
    /// Occurrences per thousand of `taggedWords`.
    public let perThousandWords: Double
    public let renderings: [Rendering]
    public let originalForms: [Count]
    public let parsings: [Parsing]
    public let grammar: [Grammar]
    public let books: [Division]
    public let sections: [Division]
    public let companions: [Companion]
    /// The first verses with an occurrence, in canonical order.
    public let references: [String]
    public let referencesOmitted: Int

    public init(
        entry: Entry,
        translationID: String,
        translationName: String,
        occurrences: Int,
        verses: Int,
        taggedWords: Int,
        perThousandWords: Double,
        renderings: [Rendering],
        originalForms: [Count],
        parsings: [Parsing],
        grammar: [Grammar],
        books: [Division],
        sections: [Division],
        companions: [Companion],
        references: [String],
        referencesOmitted: Int
    ) {
        self.entry = entry
        self.translationID = translationID
        self.translationName = translationName
        self.occurrences = occurrences
        self.verses = verses
        self.taggedWords = taggedWords
        self.perThousandWords = perThousandWords
        self.renderings = renderings
        self.originalForms = originalForms
        self.parsings = parsings
        self.grammar = grammar
        self.books = books
        self.sections = sections
        self.companions = companions
        self.references = references
        self.referencesOmitted = referencesOmitted
    }
}

public enum LampAgentError: Error, LocalizedError, Equatable, Sendable {
    case disabled
    case invalidReference(String)
    /// A reference that is a real one, asked of a module that does not carry
    /// that book. Told apart from an unreadable reference because the remedy
    /// differs: the caller has nothing to correct, and the module may hold the
    /// text under another book.
    case bookNotInModule(book: String, moduleID: String)
    case repeatedBookNumber(moduleID: String, book: Int)
    case referenceRangeTooLarge(Int)
    case moduleNotAllowed(String)
    case noMatchingModule(LampModuleKind)
    case itemNotFound(String)
    case invalidArticleCursor
    case articleMetadataTooLarge

    public var errorDescription: String? {
        switch self {
        case .disabled:
            "Lamp module access is disabled in Settings."
        case .invalidReference(let reference):
            "‘\(reference)’ is not a valid Bible reference. Try a form such as John 1:1–3."
        case .bookNotInModule(let book, let moduleID):
            "‘\(moduleID)’ has no \(book). A module may cover only part of the Bible, "
                + "or number a book's chapters inside another, as a Septuagint "
                + "numbers Nehemiah inside Ezra."
        case .repeatedBookNumber(let moduleID, let book):
            "Malformed module ‘\(moduleID)’ repeats book number \(book)."
        case .referenceRangeTooLarge(let maximum):
            "That passage is too large. Request at most \(maximum) verses at a time."
        case .moduleNotAllowed(let moduleID):
            "The module ‘\(moduleID)’ is not available to agents."
        case .noMatchingModule(let kind):
            "No permitted \(kind.rawValue) module is available."
        case .itemNotFound(let identifier):
            "No permitted library item matches ‘\(identifier)’."
        case .invalidArticleCursor:
            "Use the previous page’s next value for this article, or start again without from."
        case .articleMetadataTooLarge:
            "The article’s identifying details exceed the reply limit."
        }
    }
}
