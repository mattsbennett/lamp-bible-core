#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampModuleKit

/// A bounded, read-only, agent-facing view of a Lamp library.
///
/// This deliberately exposes semantic operations rather than database tables or
/// portable module schemas. The same API backs local MCP clients and remains
/// useful to other agent transports without coupling LampCore to MCP itself.
public actor LampAgentLibrary {
    private let library: LampLibrary
    private var policy: LampAgentAccessPolicy

    public init(library: LampLibrary, policy: LampAgentAccessPolicy = .init()) {
        self.library = library
        self.policy = policy
    }

    public init(
        libraryRootURL: URL,
        bundledModulesArchiveURL: URL? = nil,
        policy: LampAgentAccessPolicy = .init()
    ) {
        library = LampLibrary(
            rootURL: libraryRootURL,
            bundledModulesArchiveURL: bundledModulesArchiveURL
        )
        self.policy = policy
    }

    public func updatePolicy(_ policy: LampAgentAccessPolicy) {
        self.policy = policy
    }

    /// A writing import's dry run. Compared with the person's writing only
    /// when personal content is open to agents; otherwise the files are
    /// checked alone, and the report says so; a writing's workspace too.
    public func planWritingImport(
        _ files: [LampWritingImportFile], workspace: some LampWritingImportWorkspace
    ) async throws -> LampWritingImportPlan {
        try requireEnabled()
        return try await LampWritingImport.plan(
            files, in: library, workspace: workspace, comparingWithLibrary: policy.includesPersonalContent
        )
    }

    public func listModules(kinds: Set<LampModuleKind>? = nil) async throws -> [LampAgentModule] {
        try requireEnabled()
        var modules = try await permittedInstalledModules(kinds: kinds).map(Self.agentModule)
        if policy.includesPersonalContent {
            let personal = LampPersonalModule.allCases.map {
                LampAgentModule(id: $0.id, kind: $0.kind, name: $0.name, isPersonal: true)
            }
            modules += personal.filter { module in
                (kinds == nil || kinds?.contains(module.kind) == true)
                    && policy.allows(moduleID: module.id)
            }
            modules += try await permittedEditableModules(kinds: kinds).map {
                LampAgentModule(id: $0.id, kind: $0.kind, name: $0.name, isPersonal: true)
            }
        }
        return modules.sorted {
            if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// `range` names whole books, as `analyzeStrongs` reads it ("NT",
    /// "Romans", "Matthew-John"); `strongsKey` finds the verses and lexicon
    /// entries a key tags; `highlightColors` narrows highlights to colours.
    public func searchLibrary(
        query: String,
        kinds: Set<LampModuleKind>? = nil,
        moduleIDs: Set<String>? = nil,
        range: String? = nil,
        strongsKey: String? = nil,
        highlightColors: Set<String>? = nil,
        limit: Int = 20
    ) async throws -> [LampAgentSearchResult] {
        try requireEnabled()
        let allowedIDs = try await permittedModuleIDs(requested: moduleIDs, kinds: kinds)
        let boundedLimit = min(max(limit, 1), policy.maximumSearchResults)
        let request = LampModuleSearchRequest(
            query: query,
            kinds: kinds,
            moduleIDs: allowedIDs.modules,
            bookRange: try range.map(LampReferenceParser.books),
            strongsKey: strongsKey,
            highlightColors: highlightColors,
            includesDictionaryArticles: true
        )
        let results = try await library.searchModules(
            request, limit: boundedLimit, personalHighlightSetIDs: allowedIDs.highlightSets
        )
        return results.compactMap { result in
            if result.opensDictionaryArticle && !allowsArticle(in: result.moduleID) { return nil }
            return LampAgentSearchResult(
                id: result.id,
                kind: result.kind,
                moduleID: result.moduleID,
                moduleName: result.moduleName,
                title: result.title,
                subtitle: result.subtitle,
                snippet: limitedText(result.snippet),
                reference: result.referenceDescription,
                entryKey: result.opensDictionaryArticle ? result.entryKey : nil
            )
        }
    }

    /// How many translations `readPassage` reads when none is named.
    private static let defaultTranslationCount = 3

    /// The passage in each translation named, or in the first three that have
    /// it when none is: many hold part of the Bible, or number its chapters
    /// their own way, and one of those must not cost the caller the others.
    /// A named translation without the passage is an error.
    public func readPassage(
        reference: String,
        translationIDs: [String]? = nil,
        includeHeadings: Bool = true,
        includeAnnotations: Bool = false
    ) async throws -> [LampAgentTranslationPassage] {
        try requireEnabled()
        let range = try LampReferenceParser.parse(reference)
        let translations = try await selectedModules(
            kind: .translation,
            requestedIDs: translationIDs.map(Set.init)
        )
        guard !translations.isEmpty else { throw LampAgentError.noMatchingModule(.translation) }

        // All of them, as an allowlist's ID is read by which spellings are here.
        let installed = try await library.installedModules().filter { $0.kind == .translation }.map(\.id)
        func passage(in translation: LampInstalledModule) async throws -> LampAgentTranslationPassage {
            // Asked again for each: the person can close one, or all, while
            // another is being read.
            try requireEnabled()
            guard policy.allowedModuleIDs(holding: installed)?.contains(translation.id) ?? true else {
                throw LampAgentError.moduleNotAllowed(translation.id)
            }
            return try await self.passage(
                range, in: translation, source: reference,
                includeHeadings: includeHeadings, includeAnnotations: includeAnnotations
            )
        }

        var passages: [LampAgentTranslationPassage] = []
        guard translationIDs == nil else {
            for translation in translations { passages.append(try await passage(in: translation)) }
            return passages
        }
        var firstMiss: (any Error)?
        for translation in translations where passages.count < Self.defaultTranslationCount {
            do {
                passages.append(try await passage(in: translation))
            } catch let miss as LampAgentError {
                switch miss {
                case .bookNotInModule, .invalidReference, .itemNotFound, .moduleNotAllowed, .repeatedBookNumber:
                    firstMiss = firstMiss ?? miss
                default: throw miss
                }
            } catch let miss as LampLibraryError {
                guard case .emptyChapter = miss else { throw miss }
                firstMiss = firstMiss ?? miss
            }
        }
        if passages.isEmpty, let firstMiss { throw firstMiss }
        return passages
    }

    private func passage(
        _ range: LampAgentReferenceRange,
        in translation: LampInstalledModule,
        source reference: String,
        includeHeadings: Bool,
        includeAnnotations: Bool
    ) async throws -> LampAgentTranslationPassage {
        var books: [Int: LampTranslationBook] = [:]
        for book in try await library.translationBooks(moduleID: translation.id) {
            guard books.updateValue(book, forKey: book.id) == nil else {
                throw LampAgentError.repeatedBookNumber(moduleID: translation.id, book: book.id)
            }
        }
        try validate(range, against: books, in: translation.id, source: reference)
        var verses: [LampAgentVerse] = []
        var headings: [LampAgentHeading] = []
        var foundMore = false

        passage: for bookNumber in range.start.book...range.end.book {
            guard let book = books[bookNumber], book.chapterCount > 0 else {
                throw LampAgentError.bookNotInModule(
                    book: Self.bookName(bookNumber),
                    moduleID: translation.id
                )
            }
            let firstChapter = bookNumber == range.start.book ? range.start.chapter : 1
            let lastChapter = bookNumber == range.end.book ? range.end.chapter : book.chapterCount
            for chapterNumber in firstChapter...lastChapter {
                let chapter = try await library.chapter(
                    moduleID: translation.id,
                    bookNumber: bookNumber,
                    chapterNumber: chapterNumber
                )
                let firstVerse = bookNumber == range.start.book
                        && chapterNumber == range.start.chapter
                    ? range.start.verse ?? 1 : 1
                let lastVerse = bookNumber == range.end.book
                        && chapterNumber == range.end.chapter
                    ? range.end.verse ?? Int.max : Int.max
                let matching = chapter.verses.filter {
                    $0.number >= firstVerse && $0.number <= lastVerse
                }
                for verse in matching {
                    if verses.count >= policy.maximumPassageVerses {
                        foundMore = true
                        break passage
                    }
                    verses.append(agentVerse(verse, includeAnnotations: includeAnnotations))
                }
                if includeHeadings {
                    headings += chapter.headings.compactMap { heading in
                        guard heading.beforeVerse >= firstVerse,
                              heading.beforeVerse <= lastVerse else { return nil }
                        let headingReference = bookNumber * 1_000_000
                            + chapterNumber * 1_000 + heading.beforeVerse
                        return LampAgentHeading(
                            beforeReference: LampBibleReferenceFormatter.describeRange(
                                from: headingReference,
                                to: headingReference
                            ),
                            level: heading.level,
                            text: heading.text
                        )
                    }
                }
            }
        }

        guard let first = verses.first?.referenceID,
              let last = verses.last?.referenceID else {
            throw LampAgentError.itemNotFound(reference)
        }
        return LampAgentTranslationPassage(
            translationID: translation.id,
            translationName: translation.name,
            translationAbbreviation: translation.abbreviation,
            reference: LampBibleReferenceFormatter.describeRange(from: first, to: last),
            verses: verses,
            headings: headings.filter { heading in
                guard let parsed = try? LampReferenceParser.parse(heading.beforeReference),
                      let value = parsed.start.reference else { return false }
                return value >= first && value <= last
            },
            wasTruncated: foundMore
        )
    }

    /// What one `readCommentary` call returns at most, in characters of text.
    ///
    /// A client puts a cap on what it will show a model, and a result over it
    /// is not shortened but set aside — Claude Code saves it to a file, which a
    /// reader chat has no tool to open. John 1:1–2 came back as 77,000
    /// characters and was lost whole that way. This leaves room under the cap.
    static let commentaryCharacterBudget = 30_000

    /// Commentary on a range, served as its text and the headings it sits under.
    ///
    /// A unit with no prose of its own is not served. It is a heading, or the
    /// container a module files a pericope's blocks under; its title reaches
    /// the agent as one of the `sections` of the units beneath it. Its
    /// footnotes are left behind. Every unit with prose carries the notes its
    /// text cites, and a container's are its whole source scope: in NIC that
    /// runs to hundreds of notes gathered from across a volume, and served
    /// first, they were all an agent got of a passage. A 2.2 verse with no
    /// words of its own carries its chapter's or passage's notes, so a unit
    /// whose notes are all it has is not served either, or those notes came
    /// as that verse's comment (found by Codex).
    ///
    /// `limit` counts units with text, and a call stops short of it once its
    /// text passes `commentaryCharacterBudget`; `nextOffset` continues from
    /// there. Within a chapter the modules take turns, so one long commentary
    /// cannot fill a call before the others are heard from.
    public func readCommentary(
        reference: String,
        moduleIDs: Set<String>? = nil,
        limit: Int = 30,
        offset: Int = 0
    ) async throws -> LampAgentCommentaryReading {
        try requireEnabled()
        let range = try LampReferenceParser.parse(reference)
        let modules = try await selectedModules(
            kind: .commentary,
            requestedIDs: moduleIDs
        )
        guard !modules.isEmpty else { throw LampAgentError.noMatchingModule(.commentary) }
        let allowedIDs = Set(modules.map(\.id))
        let startReference = packed(range.start, missingVerse: 1)
        let endReference = packed(range.end, missingVerse: 999)
        let first = max(offset, 0)
        let pageLimit = min(max(limit, 1), policy.maximumSearchResults)
        var outline = LampCommentaryOutline()
        var seen = Set<String>()
        var ordered: [LampCommentaryUnit] = []

        outer: for bookNumber in range.start.book...range.end.book {
            let firstChapter = bookNumber == range.start.book ? range.start.chapter : 1
            let lastChapter = bookNumber == range.end.book ? range.end.chapter : 999
            for chapterNumber in firstChapter...lastChapter {
                // A passage running into the range from an earlier chapter is
                // stored under that chapter; later chapters' are read in turn.
                let pages = try await library.commentaryPages(
                    bookNumber: bookNumber,
                    chapterNumber: chapterNumber,
                    moduleIDs: allowedIDs,
                    includingEarlierPassages: chapterNumber == firstChapter
                )
                var byModule: [String: [LampCommentaryUnit]] = [:]
                for page in pages { outline.add(page) }
                for unit in pages.flatMap(\.units) {
                    let unitEnd = unit.endReference ?? unit.startReference
                    guard LampCommentaryOutline.hasProse(unit),
                          unit.startReference <= endReference, unitEnd >= startReference,
                          seen.insert(unit.id).inserted else { continue }
                    byModule[unit.moduleID, default: []].append(unit)
                }
                let turns = modules.compactMap { byModule[$0.id] }
                for index in 0..<(turns.map(\.count).max() ?? 0) {
                    for units in turns where index < units.count {
                        ordered.append(units[index])
                    }
                }
                // One unit past the page is enough to know there is more.
                if ordered.count > first + pageLimit { break outer }
                // A parser-valid cross-book request can contain many chapters.
                // Stop at the canonical chapter count rather than probing to 999.
                if bookNumber != range.end.book,
                   chapterNumber >= LampReferenceParser.chapterCount(ofBook: bookNumber) ?? 999 {
                    break
                }
            }
        }

        var page: [LampAgentCommentary] = []
        var characters = 0
        for unit in ordered.dropFirst(first) where page.count < pageLimit {
            let served = agentCommentary(unit, sections: outline.sections(above: unit))
            // Always one, however long, or a call could never move on.
            guard page.isEmpty
                || characters + served.characterCount <= Self.commentaryCharacterBudget
            else { break }
            page.append(served)
            characters += served.characterCount
        }
        let next = first + page.count
        // Served a module at a time, in the order they were listed.
        let byModule = Dictionary(grouping: page, by: \.moduleID)
        return LampAgentCommentaryReading(
            units: modules.flatMap { byModule[$0.id] ?? [] },
            nextOffset: next < ordered.count ? next : nil
        )
    }

    private func agentCommentary(
        _ unit: LampCommentaryUnit,
        sections: [String]
    ) -> LampAgentCommentary {
        LampAgentCommentary(
            unitID: unit.unitID,
            moduleID: unit.moduleID,
            moduleName: unit.moduleName,
            seriesAbbreviation: unit.seriesAbbreviation,
            reference: LampBibleReferenceFormatter.describeRange(
                from: unit.startReference,
                to: unit.endReference ?? unit.startReference
            ),
            sections: sections.isEmpty ? nil : sections,
            title: unit.title,
            introduction: limitedOptionalText(unit.introduction),
            translation: limitedOptionalText(unit.translation),
            commentary: limitedOptionalText(unit.commentary),
            footnotes: limitedOptionalText(unit.footnotes)
        )
    }

    // Set<String> equates Unicode spellings that a dictionary stores separately.
    private func allowsArticle(in moduleID: String) -> Bool {
        policy.allowedModuleIDs?.contains { LampExactID($0) == LampExactID(moduleID) } ?? true
    }

    public func readDictionaryArticle(
        moduleID: String, key: String, from cursor: String? = nil
    ) async throws -> LampAgentDictionaryArticle {
        try requireAllowed(moduleID)
        guard allowsArticle(in: moduleID),
              try await permittedInstalledModules(kinds: [.dictionary]).contains(where: {
                  LampExactID($0.id) == LampExactID(moduleID)
              }) else { throw LampAgentError.moduleNotAllowed(moduleID) }
        let article = try await library.dictionaryArticle(moduleID: moduleID, key: key)
        try requireAllowed(moduleID)
        guard allowsArticle(in: moduleID) else { throw LampAgentError.moduleNotAllowed(moduleID) }
        guard let article else { throw LampAgentError.itemNotFound(key) }
        // A client sets a larger reply aside whole. Keep the smaller of the
        // policy limit and readCommentary's 30,000 characters.
        return try LampDictionaryArticleParts.page(
            of: article, from: cursor, budget: min(policy.maximumItemCharacters, Self.commentaryCharacterBudget)
        )
    }

    public func searchDictionary(
        query: String,
        moduleIDs: Set<String>? = nil,
        limit: Int = 20
    ) async throws -> [LampAgentDictionaryEntry] {
        try requireEnabled()
        let modules = try await selectedModules(
            kind: .dictionary,
            requestedIDs: moduleIDs
        )
        guard !modules.isEmpty else { throw LampAgentError.noMatchingModule(.dictionary) }
        let entries = try await library.searchDictionaries(
            query: query,
            moduleIDs: Set(modules.map(\.id)),
            limit: min(max(limit, 1), policy.maximumSearchResults)
        )
        return try await dictionaryEntries(entries)
    }

    private func dictionaryEntries(
        _ entries: [LampDictionaryResult], mappedFrom: [String: [String]] = [:]
    ) async throws -> [LampAgentDictionaryEntry] {
        let articles = try await library.dictionaryArticleIDs(for: entries.filter { allowsArticle(in: $0.moduleID) })
        return entries.map { entry in
            let id = LampDictionaryArticleSummary.ID(moduleID: LampExactID(entry.moduleID), key: LampExactID(entry.key))
            return LampAgentDictionaryEntry(
                entry, mappedFrom: mappedFrom[entry.key.uppercased()], hasArticle: articles.contains(id) ? true : nil
            )
        }
    }

    public func lookupDictionaryKeys(
        _ keys: [String],
        moduleIDs: Set<String>? = nil
    ) async throws -> [LampAgentDictionaryEntry] {
        try requireEnabled()
        let modules = try await selectedModules(
            kind: .dictionary,
            requestedIDs: moduleIDs
        )
        guard !modules.isEmpty else { throw LampAgentError.noMatchingModule(.dictionary) }
        let requested = Array(keys.prefix(50))
        let moduleIDs = Set(modules.map(\.id))
        let direct = try await library.dictionaryEntries(keys: requested, moduleIDs: moduleIDs)

        // BDB keeps its own numbers, so a Strong's key finds it only through
        // the mapping, as the app's dictionary pane does. Without this an
        // agent asking `bdb` for H2617 got nothing, and no sign why. Every
        // key asked that leads to an entry is kept: H12 and H13 both lead to
        // BDB10.
        var sourcesByTarget: [String: [String]] = [:]
        var targets: [String] = []
        for key in requested {
            for target in try await library.lexiconMappings(sourceKey: key) {
                if sourcesByTarget[target] == nil { targets.append(target) }
                if sourcesByTarget[target]?.contains(key) != true { sourcesByTarget[target, default: []].append(key) }
            }
        }
        let directIDs = Set(direct.map { "\($0.moduleID):\($0.entryID)" })
        let mapped = targets.isEmpty ? [] : try await library.dictionaryEntries(keys: targets, moduleIDs: moduleIDs)
            .filter { !directIDs.contains("\($0.moduleID):\($0.entryID)") }
        var seen = Set<String>()
        let entries = (direct + mapped).filter { seen.insert($0.id).inserted }
        return try await dictionaryEntries(entries, mappedFrom: sourcesByTarget)
    }

    public func listReadingPlans() async throws -> [LampAgentReadingPlan] {
        try requireEnabled()
        let allowed = Set(try await permittedInstalledModules(kinds: [.plan]).map(\.id))
        return try await library.readingPlans()
            .filter { allowed.contains($0.id) }
            .map(LampAgentReadingPlan.init)
    }

    public func readPlanDay(moduleID: String, day: Int) async throws -> LampAgentReadingPlanDay {
        try requireAllowed(moduleID)
        guard try await permittedInstalledModules(kinds: [.plan]).contains(where: { $0.id == moduleID }) else {
            throw LampAgentError.moduleNotAllowed(moduleID)
        }
        guard let result = try await library.readingPlanDay(moduleID: moduleID, day: day) else {
            throw LampAgentError.itemNotFound("\(moduleID), day \(day)")
        }
        return LampAgentReadingPlanDay(result)
    }

    /// A reading plan laid out from what to read and how fast, to show before
    /// anything is added. Nothing is installed: the dates and readings are
    /// the ones `LampLibrary.installReadingPlan` would install for the same
    /// request on the same day.
    public func draftReadingPlan(_ request: LampAgentReadingPlanRequest) async throws -> LampAgentReadingPlanDraft {
        try requireEnabled()
        return LampAgentReadingPlanDraft(try request.request().draft())
    }

    public func listBooks() async throws -> [LampAgentBook] {
        try requireEnabled()
        let allowed = Set(try await permittedInstalledModules(kinds: [.book]).map(\.id))
        return try await library.bookModules(moduleIDs: allowed).map(LampAgentBook.init)
    }

    public func listBookSections(moduleID: String) async throws -> [LampAgentBookSectionSummary] {
        try requireAllowed(moduleID)
        guard try await permittedInstalledModules(kinds: [.book])
            .contains(where: { $0.id == moduleID }) else {
            throw LampAgentError.moduleNotAllowed(moduleID)
        }
        return try await library.bookSections(moduleID: moduleID)
            .map(LampAgentBookSectionSummary.init)
    }

    public func readBookSection(
        moduleID: String,
        sectionID: String
    ) async throws -> LampAgentBookSection {
        try requireAllowed(moduleID)
        guard try await permittedInstalledModules(kinds: [.book])
            .contains(where: { $0.id == moduleID }) else {
            throw LampAgentError.moduleNotAllowed(moduleID)
        }
        guard let section = try await library.bookSections(moduleID: moduleID)
            .first(where: { $0.sectionID == sectionID }) else {
            throw LampAgentError.itemNotFound("\(moduleID), section \(sectionID)")
        }
        return LampAgentBookSection(section, content: limitedText(section.content))
    }

    public func readDevotional(moduleID: String, devotionalID: String) async throws -> LampAgentDevotional {
        try requireEnabled()
        let editable = try await library.editableModule(id: moduleID)
        let writing: LampDevotional?
        if moduleID == LampPersonalModule.writing.id || editable != nil {
            guard editable == nil || editable?.kind == .devotional,
                  allowsPersonalModule(moduleID) else {
                throw LampAgentError.moduleNotAllowed(moduleID)
            }
            writing = try await library.storedWriting(moduleID: moduleID, id: devotionalID)
        } else {
            try requireAllowed(moduleID)
            guard let module = try await permittedInstalledModules(kinds: [.devotional])
                .first(where: { LampExactID.same($0.id, moduleID) }) else {
                throw LampAgentError.moduleNotAllowed(moduleID)
            }
            writing = try await library.installedWriting(module: module, id: devotionalID)
        }
        guard let devotional = writing else {
            throw LampAgentError.itemNotFound(devotionalID)
        }
        return LampAgentDevotional(devotional, content: limitedText(devotional.content))
    }

    /// A fingerprint of a personal devotional's whole stored body, or nil when
    /// there is no such devotional: what a write compares at read and at write
    /// to know the writer hasn't changed it in between.
    ///
    /// Not `readDevotional`, which answers for an agent: it applies the access
    /// policy and cuts long text to the policy's limit, so a check built on it
    /// stops working when reading is off and misses an edit past the cut. This
    /// reads past both, and gives out a SHA-256 rather than any text.
    ///
    /// The body is composed (NFC) first. The same sentence spelled with
    /// decomposed accents is not a change to the writing, and pasted or
    /// filed text often arrives that way; hashed as stored, it would refuse a
    /// write and blame the writer's own editing for it.
    public func personalDevotionalRevision(_ devotionalID: String) async throws -> String? {
        guard let devotional = try await library.personalDevotional(id: devotionalID)
        else { return nil }
        return Self.revision(of: devotional)
    }

    /// Check the whole stored body, including text beyond the read limit.
    /// Refuse a denied writing so it cannot be mistaken for a draft only on disk.
    public func heldWritingRevision(_ id: String) async throws -> String? {
        try requireEnabled()
        guard let writing = try await library.heldWriting(id: id) else { return nil }
        guard allowsPersonalModule(writing.moduleID) else {
            throw LampAgentError.moduleNotAllowed(writing.moduleID)
        }
        return Self.revision(of: writing)
    }

    /// Whether the writing was deleted, so that a draft for it has nowhere to
    /// go (`LampLibrary.isWritingDeleted`).
    public func isWritingDeleted(_ id: String) async throws -> Bool {
        try requireEnabled()
        return try await library.isWritingDeleted(id: id)
    }

    /// Whether an installed module that agents may read has the writing. It
    /// can't be edited there.
    public func isInstalledWriting(_ id: String) async throws -> Bool {
        for module in try await permittedInstalledModules(kinds: [.devotional])
        where try await library.installedWriting(module: module, id: id) != nil { return true }
        return false
    }

    private static func revision(of devotional: LampDevotional) -> String {
        SHA256.hash(data: Data(devotional.content.precomposedStringWithCanonicalMapping.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public func listQuizModules(planID: String? = nil) async throws -> [LampAgentQuizModule] {
        try requireEnabled()
        let allowed = Set(try await permittedInstalledModules(kinds: [.quiz]).map(\.id))
        return try await library.quizModules(planID: planID)
            .filter { allowed.contains($0.id) }
            .map(LampAgentQuizModule.init)
    }

    public func readQuizQuestions(
        moduleID: String,
        day: Int,
        reference: String? = nil,
        ageGroup: String? = nil
    ) async throws -> [LampAgentQuizQuestion] {
        try requireAllowed(moduleID)
        guard try await permittedInstalledModules(kinds: [.quiz]).contains(where: { $0.id == moduleID }) else {
            throw LampAgentError.moduleNotAllowed(moduleID)
        }
        let range = try reference.map(LampReferenceParser.parse)
        return try await library.quizQuestions(
            moduleID: moduleID,
            day: day,
            startReference: range.map { packed($0.start, missingVerse: 1) },
            endReference: range.map { packed($0.end, missingVerse: 999) },
            ageGroup: ageGroup
        ).map(LampAgentQuizQuestion.init)
    }

    public func readStudyMaterial(
        reference: String,
        translationID: String
    ) async throws -> LampAgentStudyMaterial {
        try requireEnabled()
        let parsed = try LampReferenceParser.parse(reference)
        guard parsed.start == parsed.end, let referenceID = parsed.start.reference else {
            throw LampAgentError.invalidReference(reference)
        }
        guard try await selectedModules(
            kind: .translation,
            requestedIDs: [translationID]
        ).contains(where: { LampTranslationID.held(translationID, among: [$0.id]) != nil }) else {
            throw LampAgentError.moduleNotAllowed(translationID)
        }

        let data = try await library.verseStudyData(moduleID: translationID, reference: referenceID)
        var notes: [LampVerseNote] = []
        var highlights: [LampVerseHighlight] = []
        if policy.includesPersonalContent {
            if policy.allows(moduleID: "personal-notes") {
                notes += try await library.verseNotes(reference: referenceID)
            }
            for module in try await permittedEditableModules(kinds: [.notes]) {
                notes += try await library.verseNotes(reference: referenceID, moduleID: module.id)
            }
            if policy.allows(moduleID: "personal-highlights") {
                highlights += try await library.verseHighlights(
                    translationID: translationID,
                    reference: referenceID
                )
            }
        }
        for module in try await permittedInstalledModules(kinds: [.notes]) {
            notes += try await library.moduleVerseNotes(moduleID: module.id, reference: referenceID)
        }
        for module in try await permittedInstalledModules(kinds: [.highlights]) {
            highlights += try await library.moduleVerseHighlights(moduleID: module.id, reference: referenceID)
        }
        return LampAgentStudyMaterial(
            translationID: translationID,
            reference: LampBibleReferenceFormatter.describeRange(from: referenceID, to: referenceID),
            annotations: data?.annotations.map(agentAnnotation) ?? [],
            footnotes: data?.footnotes.map { limitedText($0.content) } ?? [],
            notes: notes.map(LampAgentNote.init),
            highlights: highlights.map(LampAgentHighlight.init)
        )
    }

    /// `key` analysed in each permitted translation that tags its language in
    /// `range`: a run of whole books such as "NT", "Romans" or
    /// "Matthew-John". The key and its companions carry the first permitted
    /// lexicon's lemma and gloss.
    public func analyzeStrongs(
        key: String,
        translationIDs: [String]? = nil,
        range: String? = nil
    ) async throws -> [LampAgentStrongsAnalysis] {
        try requireEnabled()
        let translations = try await selectedModules(
            kind: .translation,
            requestedIDs: translationIDs.map(Set.init)
        )
        guard !translations.isEmpty else { return [] }
        let analyses = try await library.strongsAnalyses(
            key: key,
            moduleIDs: Set(translations.map(\.id)),
            bookRange: try range.map(LampReferenceParser.books)
        )
        let companionLimit = 15
        var keys = [LampStrongsKey.normalized(key)]
        for analysis in analyses {
            keys += analysis.companions.prefix(companionLimit).map(\.key)
        }
        let dictionaryIDs = Set(try await permittedInstalledModules(kinds: [.dictionary]).map(\.id))
        let found = dictionaryIDs.isEmpty
            ? []
            : (try? await library.dictionaryEntries(keys: keys, moduleIDs: dictionaryIDs)) ?? []
        let headwords = LampStrongsHeadword.merging(found)
        func entry(_ key: String) -> LampAgentStrongsAnalysis.Entry {
            let headword = headwords[key]
            return .init(
                key: key,
                lemma: headword?.lemma,
                transliteration: headword?.transliteration,
                gloss: headword?.gloss
            )
        }

        let referenceLimit = policy.maximumSearchResults
        return analyses.map { analysis in
            LampAgentStrongsAnalysis(
                entry: entry(analysis.key),
                translationID: analysis.translationID,
                translationName: analysis.translationName,
                occurrences: analysis.occurrenceCount,
                verses: analysis.verseCount,
                taggedWords: analysis.wordCount,
                perThousandWords: (analysis.ratePerThousandWords * 100).rounded() / 100,
                renderings: analysis.renderings.prefix(20).map { rendering in
                    .init(
                        text: rendering.text,
                        count: rendering.count,
                        variants: rendering.variants.prefix(6).map { .init(text: $0.text, count: $0.count) }
                    )
                },
                originalForms: analysis.forms.prefix(20).map { .init(text: $0.text, count: $0.count) },
                parsings: analysis.parsings.prefix(20).map {
                    .init(code: $0.code, description: $0.description, count: $0.count)
                },
                grammar: analysis.grammar.map {
                    .init(feature: $0.feature.title, value: $0.value, count: $0.count)
                },
                books: analysis.books.map(LampAgentStrongsAnalysis.Division.init),
                sections: analysis.sections.map(LampAgentStrongsAnalysis.Division.init),
                companions: analysis.companions.prefix(companionLimit).map {
                    .init(
                        entry: entry($0.key),
                        sharedVerses: $0.sharedVerseCount,
                        verses: $0.verseCount,
                        timesChance: ($0.lift * 10).rounded() / 10
                    )
                },
                references: analysis.references.prefix(referenceLimit).map {
                    LampBibleReferenceFormatter.describeRange(from: $0, to: $0)
                },
                referencesOmitted: max(analysis.references.count - referenceLimit, 0)
            )
        }
    }

    /// `deck`'s charts worked out as `LampLibrary.workingOutCharts` does,
    /// but only from translations the policy permits. A chart naming any
    /// other keeps the values it carries, and says why in words that do not
    /// tell an agent whether that translation is installed.
    public func workingOutCharts(in deck: LampPresentationDeck) async throws -> LampPresentationChartReport {
        try requireEnabled()
        let permitted = Set(try await permittedInstalledModules(kinds: [.translation]).map(\.id))
        let installed = try await library.installedModules().filter { $0.kind == .translation }.map(\.id)
        let dictionaries = Set(try await permittedInstalledModules(kinds: [.dictionary]).map(\.id))
        var screened = deck
        var withheld: [(slide: Int, block: Int)] = []
        var issues: [LampPresentationDeckIssue] = []
        for (slideIndex, slide) in deck.slides.enumerated() {
            for (blockIndex, block) in slide.blocks.enumerated() {
                guard block.kind == .chart, let chart = block.chart else { continue }
                // A comparison names its translations, or takes every one the
                // policy permits; a chart of one translation names that one.
                let named = chart.by == .translation
                    ? chart.source.translations ?? []
                    : [chart.source.translationID]
                // Each read as the installed translation it names, which is
                // the one the chart would be worked out from.
                let refused = named.filter { !permitted.contains(installedID($0, among: installed)) }
                guard !refused.isEmpty else { continue }
                // Without its chart the library passes the block by.
                screened.slides[slideIndex].blocks[blockIndex].chart = nil
                withheld.append((slideIndex, blockIndex))
                issues.append(.init(
                    severity: .warning,
                    path: "slides[\(slideIndex)].blocks[\(blockIndex)].chart.source",
                    message: "\(refused.joined(separator: ", ")) "
                        + (refused.count == 1 ? "is" : "are")
                        + " not available to agents, so the chart keeps the values it carries."
                ))
            }
        }
        var report = await library.workingOutCharts(
            in: screened, translationIDs: permitted, dictionaryIDs: dictionaries
        )
        for (slideIndex, blockIndex) in withheld {
            report.deck.slides[slideIndex].blocks[blockIndex].chart =
                deck.slides[slideIndex].blocks[blockIndex].chart
        }
        report.issues = issues + report.issues
        return report
    }

    // MARK: - Policy and mapping

    private func requireEnabled() throws {
        guard policy.isEnabled else { throw LampAgentError.disabled }
    }

    private func requireAllowed(_ moduleID: String) throws {
        try requireEnabled()
        guard policy.allows(moduleID: moduleID) else {
            throw LampAgentError.moduleNotAllowed(moduleID)
        }
    }

    private func allowsPersonalModule(_ id: String) -> Bool {
        policy.includesPersonalContent && (policy.allowedModuleIDs?.contains { LampExactID.same($0, id) } ?? true)
    }

    private func permittedEditableModules(kinds: Set<LampModuleKind>?) async throws -> [LampEditableModule] {
        guard policy.includesPersonalContent, kinds?.isDisjoint(with: [.notes, .devotional]) != true else { return [] }
        return try await library.editableModules().filter {
            (kinds?.contains($0.kind) ?? true) && allowsPersonalModule($0.id)
        }
    }

    private func permittedInstalledModules(
        kinds: Set<LampModuleKind>? = nil
    ) async throws -> [LampInstalledModule] {
        try requireEnabled()
        let installed = try await library.installedModules()
        // An interrupted conversion leaves an install behind. It cannot
        // grant access when the reader has closed personal content.
        let converted = kinds?.isDisjoint(with: [.notes, .devotional]) == true
            ? [] : try await library.editableModules().map { LampExactID($0.id) }
        let editable = Set(converted)
        // A translation's rename is followed (`allowedModuleIDs(holding:)`);
        // any other kind is allowed only as the allowlist names it, so a
        // dictionary sharing a translation's new ID gains nothing by it.
        let translations = policy.allowedModuleIDs(holding: installed.filter { $0.kind == .translation }.map(\.id))
        return installed.filter { module in
            let allowed = module.kind == .translation
                ? translations?.contains(module.id) ?? true
                : policy.allows(moduleID: module.id)
            return allowed && !editable.contains(LampExactID(module.id))
                && (kinds == nil || kinds?.contains(module.kind) == true)
        }
    }

    /// `id` read as the installed module it names (`LampTranslationID.held`),
    /// or as it is where none is installed.
    private func installedID(_ id: String, among installed: [String]) -> String {
        LampTranslationID.held(id, among: installed) ?? id
    }

    private func selectedModules(
        kind: LampModuleKind,
        requestedIDs: Set<String>?
    ) async throws -> [LampInstalledModule] {
        let permitted = try await permittedInstalledModules(kinds: [kind])
        if let requestedIDs {
            // Each asked-for ID read as the installed module it names
            // (`LampTranslationID`), so one asked for by an ID it no longer
            // goes by is still found, and with both spellings installed it
            // is the one named, permitted or not.
            // A translation's rename is followed; any other kind is named
            // exactly.
            let installed = try await library.installedModules().filter { $0.kind == kind }.map(\.id)
            func installedID(_ id: String, among installed: [String]) -> String {
                kind == .translation ? self.installedID(id, among: installed) : id
            }
            let permittedIDs = Set(permitted.map(\.id))
            for requested in requestedIDs {
                let id = installedID(requested, among: installed)
                let refused = installed.contains(id)
                    ? !permittedIDs.contains(id)
                    : !policy.allows(moduleID: requested)
                if refused { throw LampAgentError.moduleNotAllowed(requested) }
            }
            let resolved = Set(requestedIDs.map { installedID($0, among: installed) })
            return permitted.filter { resolved.contains($0.id) }
        }
        return permitted
    }

    private func permittedModuleIDs(
        requested: Set<String>?,
        kinds: Set<LampModuleKind>?
    ) async throws -> (modules: Set<String>, highlightSets: Set<String>) {
        let allowed = Set(try await listModules(kinds: kinds).map(\.id))
        // A set and an editable module can have the same ID. Permission
        // to search one must neither grant nor withdraw access to the other.
        var sets = Set<String>()
        if allowsPersonalModule("personal-highlights"), kinds == nil || kinds?.contains(.highlights) == true {
            sets = Set(try await library.highlightSets().map(\.id))
            if let requested { sets.formIntersection(requested) }
        }
        // Each asked-for ID as it is where it names a permitted module, and
        // otherwise read as the translation it names, as a search would.
        let installed = try await library.installedModules().filter { $0.kind == .translation }.map(\.id)
        let modules = requested.map { asked in
            allowed.intersection(asked.map { allowed.contains($0) ? $0 : installedID($0, among: installed) })
        } ?? allowed
        return (modules, sets)
    }

    private static func agentModule(_ module: LampInstalledModule) -> LampAgentModule {
        LampAgentModule(
            id: module.id,
            kind: module.kind,
            name: module.name,
            abbreviation: module.abbreviation,
            language: module.language,
            isBundled: module.isBundled,
            tagsStrongs: module.kind == .translation ? module.tagsStrongs : nil
        )
    }

    private func agentVerse(
        _ verse: LampVerse,
        includeAnnotations: Bool
    ) -> LampAgentVerse {
        LampAgentVerse(
            referenceID: verse.id,
            reference: LampBibleReferenceFormatter.describeRange(from: verse.id, to: verse.id),
            number: verse.number,
            text: verse.text,
            beginsParagraph: verse.beginsParagraph,
            annotations: includeAnnotations ? verse.annotations.map(agentAnnotation) : []
        )
    }

    private func agentAnnotation(_ annotation: LampVerseAnnotation) -> LampAgentAnnotation {
        LampAgentAnnotation(
            kind: annotation.kind,
            text: annotation.text,
            startOffset: annotation.startOffset,
            endOffset: annotation.endOffset,
            strongs: annotation.strongs,
            lemma: annotation.lemma,
            morphology: annotation.morphology,
            parsing: annotation.morphology.flatMap {
                LampMorphology.describe($0, strongsKey: annotation.strongs)
            },
            scriptureReference: annotation.scriptureDescription,
            gloss: annotation.gloss,
            subKey: annotation.subKey
        )
    }

    private func limitedText(_ value: String) -> String {
        guard value.count > policy.maximumItemCharacters else { return value }
        return String(value.prefix(policy.maximumItemCharacters)) + "\n\n[Result truncated by Lamp Bible]"
    }

    private func limitedOptionalText(_ value: String?) -> String? {
        value.map(limitedText)
    }

    private func packed(_ point: LampAgentReferencePoint, missingVerse: Int) -> Int {
        point.book * 1_000_000 + point.chapter * 1_000 + (point.verse ?? missingVerse)
    }

    /// A module that does not carry the book is a different answer from a
    /// reference that could not be read, and calling `John 1:1` an invalid
    /// reference because the module asked is the Hebrew sends the caller to
    /// correct a reference that was right.
    private func validate(
        _ range: LampAgentReferenceRange,
        against books: [Int: LampTranslationBook],
        in moduleID: String,
        source: String
    ) throws {
        for number in [range.start.book, range.end.book] where books[number] == nil {
            throw LampAgentError.bookNotInModule(
                book: Self.bookName(number),
                moduleID: moduleID
            )
        }
        guard let startBook = books[range.start.book],
              let endBook = books[range.end.book],
              range.start.chapter >= 1, range.start.chapter <= startBook.chapterCount,
              range.end.chapter >= 1, range.end.chapter <= endBook.chapterCount else {
            throw LampAgentError.invalidReference(source)
        }
    }

    /// The book a number is, for an error its caller reads: its own name, the
    /// number being Lamp's and meaning nothing to them.
    private static func bookName(_ number: Int) -> String {
        LampCanonicalBooks.book(number)?.name ?? "book \(number)"
    }
}

private extension LampAgentCommentary {
    var characterCount: Int {
        ([title, introduction, translation, commentary, footnotes] + (sections ?? []))
            .reduce(0) { $0 + ($1?.count ?? 0) }
    }
}
