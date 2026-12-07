import Foundation

/// Detects Lamp module JSON and performs fast structural and semantic checks.
///
/// JSON Schema remains canonical in this package's `Schemas/`. This inspector
/// adds checks that JSON Schema cannot express well, such as BBCCCVVV consistency
/// and duplicate entry keys.
public struct ModuleJSONInspector: Sendable {
    /// The commentary versions this build compiles: `meta.schemaVersion`'s
    /// enum in `Schemas/commentary_schema.json`, as far as it is supported.
    static let commentaryVersions: Set<String> = ["1.0", "2.0", "2.1", "2.2", "2.3"]

    public init() {}

    /// `sourceFilename` is the file the JSON came from, where there is one.
    /// A module that declares no ID takes that filename's stem as its ID
    /// (`LampModuleCompiler.compile`), so without it an inspection cannot
    /// say what the module will be called, nor whether that is storable.
    public func inspect(_ data: Data, sourceFilename: String? = nil) throws -> ModuleInspection {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ModuleInspectionError.invalidJSON(error.localizedDescription)
        }

        guard let root = json as? [String: Any] else {
            throw ModuleInspectionError.rootMustBeObject
        }
        return inspect(root: root, sourceFilename: sourceFilename)
    }

    /// The id a file declares, as `inspect` reads it, without checking it.
    func declaredID(of root: [String: Any]) -> String? {
        let meta = object(root["meta"]) ?? root
        return string(meta["id"]) ?? string(root["id"])
    }

    /// The kind a file is, as `inspect` reads it, without checking it.
    func kind(of root: [String: Any]) -> LampModuleKind? {
        let meta = object(root["meta"]) ?? root
        let declaredType = string(meta["type"]) ?? string(root["type"])
        return declaredType.flatMap(LampModuleKind.init(schemaValue:)) ?? inferKind(root: root, meta: meta)
    }

    /// The commentary schema, read once, every keyword it reaches one the
    /// evaluator reads; nil only if this build's own copy is broken, which
    /// `CommentarySchemaTests` holds against.
    static let commentarySchema: DraftSevenEvaluator? = {
        guard let schema = (try? JSONSerialization.jsonObject(with: Data(CommentarySchemaText.json.utf8))) as? [String: Any] else { return nil }
        let evaluator = DraftSevenEvaluator(root: schema)
        return (try? evaluator.audit(schema)) == nil ? nil : evaluator
    }()

    /// The lexicon schema, read once, as the commentary's is; nil only if
    /// this build's own copy is broken, which `LexiconSchemaTests` holds
    /// against.
    static let lexiconSchema: DraftSevenEvaluator? = {
        guard let schema = (try? JSONSerialization.jsonObject(with: Data(LexiconSchemaText.json.utf8))) as? [String: Any] else { return nil }
        let evaluator = DraftSevenEvaluator(root: schema)
        return (try? evaluator.audit(schema)) == nil ? nil : evaluator
    }()

    /// The lexicon versions read whole, against their closed schema: 3.0's
    /// nested senses, and 3.1's articles beside them. Any other version 3
    /// or above is refused, so what it adds is never lost; anything below
    /// is read as it always was.
    static let lexiconVersion3 = "3.0"
    static let lexiconVersionArticles = "3.1"
    static let lexiconVersions: Set<String> = [lexiconVersion3, lexiconVersionArticles]

    /// Whether a lexicon's version is one past what this build reads: a
    /// major version of 3 or more, other than 3.0 and 3.1.
    static func isLexiconVersionPastThisBuild(_ version: String) -> Bool {
        guard !lexiconVersions.contains(version) else { return false }
        // Compared as digits, so a major past an Int is past this build
        // too, not read as 2.x; and past any space or newline around it, so
        // "\n3.1" or "\n3.0" is not read as 2.x either. Found by Codex.
        let major = version.trimmingCharacters(in: .whitespacesAndNewlines).prefix { $0.isASCII && $0.isNumber }.drop { $0 == "0" }
        return major.count > 1 || (major.first.map { $0 >= "3" } ?? false)
    }

    func inspect(root: [String: Any], sourceFilename: String? = nil) -> ModuleInspection {
        let meta = object(root["meta"]) ?? root
        let declaredType = string(meta["type"]) ?? string(root["type"])
        let kind = kind(of: root)
        let metadata = ModuleMetadataSummary(
            id: string(meta["id"]) ?? string(root["id"]),
            name: string(meta["name"]) ?? string(meta["title"]) ?? string(root["name"]),
            schemaVersion: string(meta["schemaVersion"]),
            declaredType: declaredType
        )

        var issues: [ModuleValidationIssue] = []
        if kind == nil {
            issues.append(.init(
                severity: .error,
                path: declaredType == nil ? "/meta/type" : "/meta/type",
                message: declaredType.map { "Unsupported module type ‘\($0)’." }
                    ?? "Could not detect the module type."
            ))
        }

        if let kind {
            validateRequiredStructure(kind: kind, root: root, meta: meta, issues: &issues)
            validateIdentifier(metadata.id, sourceFilename: sourceFilename, issues: &issues)
            validateSemantics(kind: kind, root: root, issues: &issues)
        }

        return ModuleInspection(
            kind: kind,
            metadata: metadata,
            statistics: statistics(kind: kind, root: root),
            issues: issues.sorted(by: issueSort)
        )
    }

    private func inferKind(root: [String: Any], meta: [String: Any]) -> LampModuleKind? {
        if root["books"] is [Any] { return .translation }
        if root["entries"] is [Any] { return .dictionary }

        if root["days"] is [Any] {
            if meta["planId"] != nil || meta["ageGroups"] != nil { return .quiz }
            return .plan
        }

        if root["verses"] is [Any], meta["translationId"] != nil { return .highlights }
        if root["sections"] is [Any], meta["title"] != nil { return .book }
        if root["content"] != nil, meta["title"] != nil { return .devotional }

        if root["chapters"] is [Any], root["book"] != nil {
            if meta["seriesFull"] != nil || meta["seriesAbbrev"] != nil || meta["title"] != nil {
                return .commentary
            }
            return .notes
        }

        return nil
    }

    private func validateRequiredStructure(
        kind: LampModuleKind,
        root: [String: Any],
        meta: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        requireObject(root, key: "meta", issues: &issues)

        switch kind {
        case .translation:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "name", "abbreviation", "language"], issues: &issues)
            requireArray(root, key: "books", issues: &issues)
        case .dictionary:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "name"], issues: &issues)
            requireArray(root, key: "entries", issues: &issues)
            // Refused, not read as 3.0: what a later version adds would be
            // lost, as a commentary's is.
            if let version = string(meta["schemaVersion"]), Self.isLexiconVersionPastThisBuild(version) {
                issues.append(.init(
                    severity: .error,
                    path: "/meta/schemaVersion",
                    message: "Lexicon version \(version) is not one this build reads (2.1 and earlier, 3.0 and 3.1); building it would lose what it adds."
                ))
            }
        case .commentary:
            requireStrings(meta, keys: ["schemaVersion", "seriesAbbrev", "seriesFull"], issues: &issues)
            // A version this compiler does not know is refused, not read as
            // the nearest one it does: a 2.3 note given as `blocks` alone
            // compiled to an empty unit that looked valid. Found by the
            // converter's run of today's tools.
            if let version = string(meta["schemaVersion"]),
               !Self.commentaryVersions.contains(version) {
                issues.append(.init(
                    severity: .error,
                    path: "/meta/schemaVersion",
                    message: "Commentary version \(version) is not one this build reads (\(Self.commentaryVersions.sorted().joined(separator: ", "))); building it would lose what it adds."
                ))
            }
            if (string(meta["title"]) ?? string(meta["name"]))?.isEmpty != false {
                issues.append(.init(
                    severity: .error,
                    path: "/meta/title",
                    message: "Expected a non-empty title or name."
                ))
            }
            requireInteger(root, key: "bookNumber", issues: &issues)
            requireString(root, key: "book", basePath: "", issues: &issues)
            requireArray(root, key: "chapters", issues: &issues)
            warnAboutMixedSourceOrder(root: root, issues: &issues)
        case .book:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "title", "language"], issues: &issues)
            requireArray(root, key: "sections", issues: &issues)
        case .devotional:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "title"], issues: &issues)
            if root["content"] == nil {
                issues.append(.init(severity: .error, path: "/content", message: "Missing required content."))
            }
        case .notes:
            requireStrings(meta, keys: ["id", "type"], issues: &issues)
            requireInteger(root, key: "bookNumber", issues: &issues)
            requireString(root, key: "book", basePath: "", issues: &issues)
            requireArray(root, key: "chapters", issues: &issues)
        case .plan:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "name"], issues: &issues)
            requireArray(root, key: "days", issues: &issues)
        case .highlights:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "translationId"], issues: &issues)
            requireArray(root, key: "verses", issues: &issues)
        case .quiz:
            requireStrings(meta, keys: ["schemaVersion", "id", "type", "planId", "name"], issues: &issues)
            guard meta["ageGroups"] is [Any] else {
                issues.append(.init(severity: .error, path: "/meta/ageGroups", message: "Expected an array."))
                return
            }
            requireArray(root, key: "days", issues: &issues)
        }
    }

    private func validateIdentifier(
        _ declared: String?,
        sourceFilename: String?,
        issues: inout [ModuleValidationIssue]
    ) {
        // The ID the module will actually be built with, not the one it
        // wrote. Two things this used to miss:
        //
        // `LampModuleCompiler.compile` uses `metadata.id ?? sourceStem`, so
        // a module declaring no ID takes its filename — and that was checked
        // nowhere, while the Mac's installer refused it. A commentary volume
        // usually declares none, so its filename *is* its ID.
        //
        // And commentary was skipped outright, on the reasoning that its
        // `/meta/id` is not the module's ID. But a commentary that declares
        // one is built with it, like every other kind, so skipping it hid a
        // real fault rather than avoiding a false one.
        //
        // A warning, not an error: the compiler deliberately does not refuse
        // an unsafe ID, because the iPhone compiles a JSON book through it
        // and a book whose ID holds "+" imports there today (core 978eb6a).
        // This is where an author is told; the installer is where it stops.
        let stem = sourceFilename.map {
            URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent
        }
        guard let effective = declared ?? stem,
              !effective.isEmpty,
              !LampModuleIdentifier.isValid(effective)
        else { return }

        issues.append(.init(
            severity: .warning,
            path: declared == nil ? "/" : "/meta/id",
            message: declared == nil
                ? "This module declares no ID, so it is built as ‘\(effective)’, after the file it came from. Name the file with \(LampModuleIdentifier.advice)."
                : "Use \(LampModuleIdentifier.advice)."
        ))
    }

    private func validateSemantics(
        kind: LampModuleKind,
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        switch kind {
        case .translation:
            validateTranslationReferences(root: root, issues: &issues)
        case .dictionary:
            validateLexicon(root: root, issues: &issues)
        case .book:
            validateBook(root: root, issues: &issues)
        case .devotional:
            if let content = root["content"], !JSONSupport.isMeaningful(content) {
                issues.append(.init(
                    severity: .error,
                    path: "/content",
                    message: "Expected non-empty devotional content."
                ))
            }
        case .plan:
            validatePlanDays(root: root, issues: &issues)
        case .notes:
            validateNotes(root: root, issues: &issues)
        case .highlights:
            validateHighlights(root: root, issues: &issues)
        case .quiz:
            validateQuiz(root: root, issues: &issues)
        case .commentary:
            validateRichCommentary(root: root, issues: &issues)
        }
    }

    /// A schema's failures as issues: one a place, each thing it fails for
    /// told once, since a base schema and a version's branch both read some
    /// fields.
    private func tell(_ failures: [DraftSevenEvaluator.Failure], in issues: inout [ModuleValidationIssue]) {
        var order: [String] = []
        var told: [String: [String]] = [:]
        for failure in failures {
            let path = failure.path.isEmpty ? "/" : failure.path
            if told[path] == nil { order.append(path) }
            if !(told[path] ?? []).contains(failure.message) { told[path, default: []].append(failure.message) }
        }
        for path in order {
            issues.append(.init(severity: .error, path: path, message: told[path]!.joined(separator: " ")))
        }
    }

    /// What building a 2.3 volume finds — a body given twice, a block the
    /// model does not read whole, an id given twice, a link that opens
    /// nothing — told by the builder itself, dry, so the inspector reads a
    /// unit no way the compiler does not. A volume of an earlier version is
    /// built as it always was, and finds nothing new.
    private func validateRichCommentary(root: [String: Any], issues: inout [ModuleValidationIssue]) {
        // Read without its chapters too, where they are no list: its front
        // matter and media are apart from them. Found by Codex.
        // And without a book number it can use, whose fault is told where
        // the volume's fields are. Found by Codex.
        guard object(root["meta"]).flatMap({ string($0["schemaVersion"]) }) == "2.3" else { return }
        // Held to its schema first, the one statement of a 2.3 volume's
        // shape, and built only once it holds: written by hand per surface,
        // "read whole" let one more field through in each of eight review
        // rounds. A fault of shape is told before one between values, which
        // the builder tells once the shape is right (decision 0062).
        guard let schema = Self.commentarySchema, let failures = try? schema.failures(root) else {
            issues.append(.init(severity: .error, path: "/meta/schemaVersion", message: "This build cannot read its own 2.3 schema, so reads no 2.3 volume."))
            return
        }
        if !failures.isEmpty {
            tell(failures, in: &issues)
            return
        }
        // A whole book number, 1 to 66, told once, and only such a number
        // used: `43.5` was read as 43, and 67.5 told twice. Found by Codex.
        let given = JSONSupport.integer(root["bookNumber"])
        let whole = LampJSONNumber.wholeNumber(root["bookNumber"])
        let bookNumber = whole.flatMap { (1...66).contains($0) ? $0 : nil }
        if given != nil, bookNumber == nil {
            issues.append(.init(severity: .error, path: "/bookNumber", message: "A 2.3 volume's book is a whole number, 1 to 66."))
        }
        let chapters = bookNumber == nil ? nil : array(root["chapters"])
        var builder = CommentaryUnitBuilder(
            moduleID: "inspect",
            bookNumber: bookNumber ?? 0,
            footnotes: array(root["footnotes"]) ?? [],
            sourceOrdered: object(root["extraction"])?["sourceTracked"] as? Bool == true,
            rich: true
        )
        builder.hasTopLevelFootnoteIDs = root["footnoteIds"] != nil
        // The notes a 2.3 volume defines are one list. Found by Codex.
        if let given = root["footnotes"], !(given is NSNull), !(given is [Any]) {
            issues.append(.init(severity: .error, path: "/footnotes", message: "Expected a list of notes."))
        }
        do {
            if let chapters { try builder.append(chapters: chapters) }
        } catch ModuleCompilationError.missingValue(let path) {
            issues.append(.init(severity: .error, path: path, message: "Expected a value here."))
        } catch ModuleCompilationError.invalidValue(let path, let expected) {
            issues.append(.init(severity: .error, path: path, message: "Expected \(expected)."))
        } catch {
            issues.append(.init(severity: .error, path: "/chapters", message: "The volume's units cannot be built."))
        }
        // Read whether or not the units could be: their faults and these are
        // apart, and told in one inspection. Found by Codex.
        builder.append(frontMatter: root["frontMatter"], media: root["media"])
        builder.readVolumeFields(root)

        issues += builder.issues
    }

    /// A warning for a block whose link or scripture targets a reader of the
    /// module will not follow — one written wrong, a passage whose range runs
    /// backwards, a commentary named without its module, a scripture note
    /// that is not a passage — so it is found before the module ships, not as
    /// words that link nowhere. Judged by the resolver's own rule
    /// (`LampBookTextResolver.usableTarget`), in the module's own kind, on
    /// the texts a reader reads: the block's lines as `LampBookDrawnText`
    /// walks them, a figure by its parts — what a reader that knows figures
    /// draws, and what a compiler projects — and by its stored `content`,
    /// which a reader from before figures draws. Read its own way, the
    /// check took a title, second line or notes on any block, which no
    /// reader draws.
    /// Found by Codex, over three reviews, and in planning step 4.
    static func warnAboutDeadLinks(
        _ block: [String: Any]?, path: String, containingKind: String, issues: inout [ModuleValidationIssue]
    ) {
        guard let block,
              let data = try? JSONSerialization.data(withJSONObject: block),
              let decoded = try? JSONDecoder().decode(LampBookContentBlock.self, from: data)
        else { return }
        // A figure by its parts, as a reader that knows figures draws it:
        // the `content` an older reader draws is projected from them when a
        // book is stored (decision 0068), and a commentary's is refused.
        let texts = LampBookDrawnText.lines(of: decoded, figures: .asParts).joined().map(\.text)
        Self.warnAboutDeadLinks(in: texts, path: path, containingKind: containingKind, issues: &issues)
    }

    static let unreadInFigure = "Lamp reads nothing here, so it is left out of the figure: a field the block model has no place for, or a value it cannot read."

    static func undrawnInFigure(_ key: String) -> String {
        "No reader draws a \(key) here, so its words are not shown: put it where it is drawn (a figure's title, caption or notes)."
    }

    /// What a book's figure holds that no reader draws and its stored words
    /// leave out (decision 0068): a key or value the model does not read,
    /// and a field of the figure or a child that the walk does not draw,
    /// such as a table's caption. Warned of, not refused: a book that built
    /// before builds now. Judged by the model and the walk, as a commentary
    /// refuses the same, not by a list. Its `content` is the compiler's.
    static func warnAboutWhatAFigureLeavesOut(_ figure: [String: Any], path: String, issues: inout [ModuleValidationIssue]) {
        var unread = LampBookUnread.paths(inBlock: figure, at: path)
        var undrawn = LampBookDrawnText.undrawnFields(of: figure, figures: .asParts, at: path).filter { $0.1 != "content" }
        for (index, child) in ((figure["children"] as? [Any]) ?? []).enumerated() {
            guard let child = child as? [String: Any] else { continue }
            let childPath = "\(path)/children/\(index)"
            // Each child the figure keeps read on its own too: a list that
            // loses an entry, a figure inside it, is named whole, and its
            // other entries not compared. Found by Codex.
            if LampBookContentBlock.figureChildTypes.contains(child["type"] as? String ?? "") {
                unread += LampBookUnread.paths(inBlock: child, at: childPath).filter { !unread.contains($0) }
            }
            undrawn += LampBookDrawnText.undrawnFields(of: child, figures: .asParts, at: childPath)
        }
        for unreadPath in unread {
            issues.append(.init(severity: .warning, path: unreadPath, message: unreadInFigure))
        }
        // A field whose value is unread is told so, not also told it is in
        // a place no reader draws. Found by Codex.
        for (undrawnPath, key) in undrawn where !unread.contains(undrawnPath) {
            issues.append(.init(severity: .warning, path: undrawnPath, message: undrawnInFigure(key)))
        }
    }

    static func warnAboutDeadLinks(
        in texts: [LampBookAnnotatedText], path: String, containingKind: String,
        strictBounds: Bool = false, issues: inout [ModuleValidationIssue]
    ) {
        // A link is dead when it is tapped on no words, or names nowhere a
        // reader opens. Each case found by Codex:
        // - a target the resolver will not follow;
        // - a passage naming none, whose first passage (the one opened, read
        //   directly rather than by gathering every one) ends before it
        //   starts, or lies in no Bible book's chapter (verse 0, a psalm's
        //   title, is one);
        // - a web link naming nothing a URL can be made of, or with no scheme
        //   to be read without a base.
        // A text's length is counted once, not once per link. Found by Codex.
        var dead = 0
        for text in texts where !text.annotations.isEmpty {
            let length = text.text.unicodeScalars.count
            let covers = { (annotation: LampBookAnnotation) in
                strictBounds
                    ? annotation.start >= 0 && annotation.start < annotation.end && annotation.end <= length
                    : LampBookTextResolver.covers(annotation.start, annotation.end, length: length)
            }
            let real = { (reference: Int) in (1...66).contains(reference / 1_000_000) && reference / 1_000 % 1_000 > 0 }
            dead += text.annotations.filter { annotation in
                let passage = LampBookTextResolver.scriptureTypes.contains(annotation.type)
                let first = annotation.data?.startReference.map { ($0, annotation.data?.endReference) }
                    ?? annotation.data?.references.first.map { ($0.startReference, $0.endReference) }
                let deadPassage = first.map { start, end in (end ?? start) < start || !real(start) || !(end.map(real) ?? true) } ?? true
                if annotation.data?.hasTargetField == true {
                    // Its passage too, which a reader that ignores targets
                    // opens. Found by Codex.
                    return LampBookTextResolver.usableTarget(for: annotation, containingKind: containingKind) == nil
                        || !covers(annotation) || (passage && first != nil && deadPassage)
                }
                if passage { return !covers(annotation) || deadPassage }
                // A media annotation is none of these: placed at a point, as
                // the schema's inline form is, it is drawn by its id. Warned
                // of as over no words, a working picture was called dead.
                // Found by Codex.
                return annotation.type == "link"
                    && (!covers(annotation) || annotation.data?.url.flatMap(URL.init(string:)).flatMap(\.scheme) == nil)
            }.count
        }
        guard dead > 0 else { return }
        issues.append(.init(
            severity: .warning,
            path: path,
            message: "\(dead) link\(dead == 1 ? "" : "s") here name\(dead == 1 ? "s" : "") no place a reader of this \(containingKind) can open."
        ))
    }

    /// A warning for a source-tracked commentary whose pericopae give a
    /// `sourceOrder` some of the time: one without is read at its place among
    /// all of them, where the modules repository's Python read it as 0, so
    /// the two writers ordered such a volume differently. No volume there
    /// mixes them; the warning says where one does. Found by Codex,
    /// reviewing the series compiler.
    private func warnAboutMixedSourceOrder(root: [String: Any], issues: inout [ModuleValidationIssue]) {
        guard object(root["extraction"])?["sourceTracked"] as? Bool == true else { return }
        var given = 0
        var omitted = 0
        for chapter in array(root["chapters"]) ?? [] {
            for pericope in array(object(chapter)?["pericopae"]) ?? [] {
                // An order the builder can use; one that is null, or a
                // string, is read at its place like none at all. Found by
                // Codex.
                if JSONSupport.integer(object(pericope)?["sourceOrder"]) == nil { omitted += 1 } else { given += 1 }
            }
        }
        guard given > 0, omitted > 0 else { return }
        issues.append(.init(
            severity: .warning,
            path: "/chapters",
            message: "\(omitted) of \(given + omitted) pericopae give no sourceOrder, and are read at their place among the rest; give every one an order, or none."
        ))
    }

    /// A warning for a table wider than readers lay out, with a cell at a
    /// column no reader shows, or with a cell reaching down fewer rows than
    /// it says.
    ///
    /// A warning, not an error: the module can be stored, and readers show it
    /// clipped to `LampBookTableLayout.maximumColumnCount`. Refusing it would
    /// make a book that opens on one device open on none, which the
    /// repository has already tried for IDs and undone
    /// (`LampModuleCompiler.compile`).
    static func warnAboutTableLayout(
        _ block: [String: Any]?, path: String, issues: inout [ModuleValidationIssue]
    ) {
        guard let block, JSONSupport.string(block["type"]) == "table" else { return }
        // Read as the readers read it, so the warning describes what they
        // show: a span of 65.5 is not clipped to 64, it makes the table
        // unreadable, and the readers leave the whole of it out. Found by
        // Codex.
        guard let data = try? JSONSerialization.data(withJSONObject: block),
              let table = try? JSONDecoder().decode(LampBookContentBlock.self, from: data)
        else {
            issues.append(.init(
                severity: .warning,
                path: path,
                message: "Readers cannot read this table, and leave it out."
            ))
            return
        }
        let bound = LampBookTableLayout.maximumColumnCount
        let cells = table.rows.flatMap(\.cells)
        let widest = max(
            table.columnCount ?? 0,
            cells.filter { $0.column >= 0 }.map(LampBookTableLayout.reach(of:)).max() ?? 0
        )
        if widest > bound {
            issues.append(.init(
                severity: .warning,
                path: path,
                message: "This table reaches \(widest == .max ? "past every" : "\(widest)") columns; readers show the first \(bound), and leave out any cell past them."
            ))
        }
        // A cell with words the layout does not place — under another's
        // span, or a second at one column — is drawn by no reader, its words
        // lost from search and a projection. Found by Codex.
        let columnCount = LampBookTableLayout.resolvedColumnCount(declared: table.columnCount, rows: table.rows)
        let hidden = table.rows.reduce(0) { count, row in
            let placed = LampBookTableLayout.placements(of: row, columnCount: columnCount).compactMap(\.cell)
            var unplaced = placed
            return count + row.cells.filter { cell in
                // Judged as the layout judges a cell holding nothing: a
                // footnote marker alone is something. Found by Codex.
                guard cell.column >= 0, cell.column < columnCount, !LampBookTableLayout.isBlank(cell) else { return false }
                if let index = unplaced.firstIndex(of: cell) {
                    unplaced.remove(at: index)
                    return false
                }
                return true
            }.count
        }
        if hidden > 0 {
            issues.append(.init(
                severity: .warning,
                path: path,
                message: "\(hidden) cell\(hidden == 1 ? "" : "s") in this table holding words or a marker \(hidden == 1 ? "is" : "are") covered by another's colSpan or share\(hidden == 1 ? "s" : "") its column; readers show neither the cell nor what it holds."
            ))
        }
        if cells.contains(where: { $0.column < 0 }) {
            issues.append(.init(
                severity: .warning,
                path: path,
                message: "A cell in this table names a negative column; readers leave it out."
            ))
        }
        // A rowSpan the grid cuts short: a cell with words below, kept
        // rather than hidden, the table's end, or a blank cell's own span
        // under another's. Not laid out at all for a table spanning no rows.
        // Found by Codex.
        let shortened = cells.contains { $0.rowSpan > 1 }
            ? LampBookTableLayout.shortenedSpans(
                of: table.rows,
                columnCount: LampBookTableLayout.resolvedColumnCount(declared: table.columnCount, rows: table.rows)
            )
            : 0
        if shortened > 0 {
            issues.append(.init(
                severity: .warning,
                path: path,
                message: "\(shortened) cell\(shortened == 1 ? "" : "s") in this table reach\(shortened == 1 ? "es" : "") down fewer rows than \(shortened == 1 ? "its" : "their") rowSpan: laid out by rows, a span stops above a cell that holds anything and at the table's end, and a blank cell under another's span is left out."
            ))
        }
    }

    private func validateBook(
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        // A footnote's links, read and judged as a paragraph's are. Found by
        // Codex.
        for (index, value) in (array(root["footnotes"]) ?? []).enumerated() {
            guard let data = object(value).flatMap({ try? JSONSerialization.data(withJSONObject: $0) }),
                  let note = try? JSONDecoder().decode(LampBookFootnote.self, from: data)
            else { continue }
            Self.warnAboutDeadLinks(
                in: [note.content.annotatedText], path: "/footnotes/\(index)/content",
                containingKind: "book", issues: &issues
            )
        }
        guard let sections = array(root["sections"]) else { return }
        if sections.isEmpty {
            issues.append(.init(
                severity: .error,
                path: "/sections",
                message: "Expected at least one book section."
            ))
            return
        }

        let allowedTypes: Set<String> = [
            "front-matter", "part", "chapter", "section",
            "appendix", "back-matter", "other",
        ]
        var firstPathByID: [String: String] = [:]

        func validateSections(_ values: [Any], path: String) {
            for (index, value) in values.enumerated() {
                let sectionPath = "\(path)/\(index)"
                guard let section = object(value) else {
                    issues.append(.init(severity: .error, path: sectionPath, message: "Expected an object."))
                    continue
                }

                guard let id = string(section["id"]), !id.isEmpty else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/id",
                        message: "Expected a non-empty section ID."
                    ))
                    continue
                }
                if let firstPath = firstPathByID[id] {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/id",
                        message: "Duplicate section ID ‘\(id)’; it first appears at \(firstPath)/id."
                    ))
                } else {
                    firstPathByID[id] = sectionPath
                }

                if string(section["title"])?.isEmpty != false {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/title",
                        message: "Expected a non-empty section title."
                    ))
                }
                if let type = string(section["type"]), allowedTypes.contains(type) {
                    // Valid.
                } else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/type",
                        message: "Expected a supported book section type."
                    ))
                }

                let content = array(section["content"])
                let children = array(section["sections"])
                if section["content"] != nil, content == nil {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/content",
                        message: "Expected an array."
                    ))
                }
                if section["sections"] != nil, children == nil {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/sections",
                        message: "Expected an array."
                    ))
                }
                // Judged as it is stored, a figure's words in its `content`
                // (decision 0068), and what storing it finds told.
                let storing = LampBookStoredContent.blocks(content ?? [])
                for finding in storing.findings {
                    issues.append(.init(severity: .warning, path: "\(sectionPath)/content/\(finding.index)", message: finding.message))
                }
                for (blockIndex, block) in storing.stored.enumerated() {
                    let blockPath = "\(sectionPath)/content/\(blockIndex)"
                    Self.warnAboutTableLayout(object(block), path: blockPath, issues: &issues)
                    Self.warnAboutDeadLinks(object(block), path: blockPath, containingKind: "book", issues: &issues)
                    // And a figure's tables, laid out within the same bound —
                    // a figure's only: another block's `children` is never
                    // drawn. Found by Codex.
                    if string(object(block)?["type"]) == "figure" {
                        for (childIndex, child) in (array(object(block)?["children"]) ?? []).enumerated() {
                            Self.warnAboutTableLayout(
                                object(child), path: "\(blockPath)/children/\(childIndex)", issues: &issues
                            )
                        }
                        if let figure = object(block) { Self.warnAboutWhatAFigureLeavesOut(figure, path: blockPath, issues: &issues) }
                    }
                }
                if (content?.isEmpty ?? true) && (children?.isEmpty ?? true) {
                    issues.append(.init(
                        severity: .error,
                        path: sectionPath,
                        message: "A book section needs content or child sections."
                    ))
                }

                if let orderValue = section["order"],
                   integer(orderValue).map({ $0 >= 0 }) != true {
                    issues.append(.init(
                        severity: .error,
                        path: "\(sectionPath)/order",
                        message: "Expected a non-negative integer."
                    ))
                }

                if let scriptureValues = section["keyScriptures"] {
                    guard let scriptures = array(scriptureValues) else {
                        issues.append(.init(
                            severity: .error,
                            path: "\(sectionPath)/keyScriptures",
                            message: "Expected an array."
                        ))
                        continue
                    }
                    for (scriptureIndex, scriptureValue) in scriptures.enumerated() {
                        let scripturePath = "\(sectionPath)/keyScriptures/\(scriptureIndex)"
                        guard let scripture = object(scriptureValue),
                              let start = integer(scripture["sv"]) else {
                            issues.append(.init(
                                severity: .error,
                                path: scripturePath,
                                message: "Expected an object with an integer sv reference."
                            ))
                            continue
                        }
                        if let endValue = scripture["ev"] {
                            guard let end = integer(endValue) else {
                                issues.append(.init(
                                    severity: .error,
                                    path: "\(scripturePath)/ev",
                                    message: "Expected an integer BBCCCVVV reference."
                                ))
                                continue
                            }
                            if end < start {
                                issues.append(.init(
                                    severity: .error,
                                    path: "\(scripturePath)/ev",
                                    message: "End reference \(end) precedes start reference \(start)."
                                ))
                            }
                        }
                    }
                }

                if let children {
                    validateSections(children, path: "\(sectionPath)/sections")
                }
            }
        }

        validateSections(sections, path: "/sections")
    }

    private func validateQuiz(
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        validatePlanDays(root: root, issues: &issues)
        let meta = object(root["meta"])
        let ageGroups = array(meta?["ageGroups"]) ?? []
        var ageGroupIDs: Set<String> = []
        for (index, value) in ageGroups.enumerated() {
            let path = "/meta/ageGroups/\(index)"
            guard let group = object(value),
                  let id = string(group["id"]), !id.isEmpty,
                  let label = string(group["label"]), !label.isEmpty,
                  let ageRange = string(group["ageRange"]), !ageRange.isEmpty else {
                issues.append(.init(
                    severity: .error,
                    path: path,
                    message: "Expected non-empty id, label, and ageRange values."
                ))
                continue
            }
            if !ageGroupIDs.insert(id).inserted {
                issues.append(.init(
                    severity: .error,
                    path: "\(path)/id",
                    message: "Duplicate age-group ID ‘\(id)’."
                ))
            }
        }

        for (dayIndex, dayValue) in (array(root["days"]) ?? []).enumerated() {
            guard let day = object(dayValue) else { continue }
            for (readingIndex, readingValue) in (array(day["readings"]) ?? []).enumerated() {
                let readingPath = "/days/\(dayIndex)/readings/\(readingIndex)"
                guard let reading = object(readingValue),
                      let quizzes = object(reading["quizzes"]) else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(readingPath)/quizzes",
                        message: "Expected an object keyed by age-group ID."
                    ))
                    continue
                }
                for (ageGroupID, questionValue) in quizzes {
                    let path = "\(readingPath)/quizzes/\(ageGroupID)"
                    if !ageGroupIDs.contains(ageGroupID) {
                        issues.append(.init(
                            severity: .error,
                            path: path,
                            message: "Quiz questions use undefined age group ‘\(ageGroupID)’."
                        ))
                    }
                    guard let questions = array(questionValue) else {
                        issues.append(.init(severity: .error, path: path, message: "Expected an array."))
                        continue
                    }
                    for (questionIndex, value) in questions.enumerated() {
                        let questionPath = "\(path)/\(questionIndex)"
                        guard let question = object(value) else {
                            issues.append(.init(severity: .error, path: questionPath, message: "Expected an object."))
                            continue
                        }
                        for key in ["question", "answer"] where question[key].map(isMeaningfulText) != true {
                            issues.append(.init(
                                severity: .error,
                                path: "\(questionPath)/\(key)",
                                message: "Expected a string or annotated text."
                            ))
                        }
                        if string(question["theme"])?.isEmpty != false {
                            issues.append(.init(
                                severity: .error,
                                path: "\(questionPath)/theme",
                                message: "Expected a non-empty theme."
                            ))
                        }
                        if !(question["christFocused"] is Bool) {
                            issues.append(.init(
                                severity: .error,
                                path: "\(questionPath)/christFocused",
                                message: "Expected a Boolean."
                            ))
                        }
                        if array(question["references"]) == nil {
                            issues.append(.init(
                                severity: .error,
                                path: "\(questionPath)/references",
                                message: "Expected an array of verse references."
                            ))
                        }
                    }
                }
            }
        }
    }

    private func isMeaningfulText(_ value: Any) -> Bool {
        if let string = string(value) { return !string.isEmpty }
        return object(value).flatMap { string($0["text"]) }?.isEmpty == false
    }

    private func validateTranslationReferences(
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        guard let books = array(root["books"]) else { return }

        for (bookIndex, value) in books.enumerated() {
            guard let book = object(value), let bookNumber = integer(book["number"]),
                  let chapters = array(book["chapters"]) else { continue }

            for (chapterIndex, value) in chapters.enumerated() {
                guard let chapter = object(value) else { continue }
                validateHeadingKinds(
                    chapter["headings"],
                    path: "/books/\(bookIndex)/chapters/\(chapterIndex)/headings",
                    issues: &issues
                )
                guard let chapterNumber = integer(chapter["chapter"]),
                      let verses = array(chapter["verses"]) else { continue }

                for (verseIndex, value) in verses.enumerated() {
                    let versePath = "/books/\(bookIndex)/chapters/\(chapterIndex)/verses/\(verseIndex)"
                    Self.refuseNulInVerseText(object(value), path: versePath, issues: &issues)
                    Self.warnAboutVerseLines(object(value), path: versePath, issues: &issues)
                    guard let verse = object(value) else { continue }
                    for (noteIndex, note) in (array(verse["footnotes"]) ?? []).enumerated() {
                        validateNote(note, path: "\(versePath)/footnotes/\(noteIndex)", issues: &issues)
                    }
                    if let crossReferences = verse["crossReferences"] {
                        validateCrossReferences(
                            crossReferences,
                            verseText: string(verse["content"]) ?? object(verse["content"]).flatMap { string($0["text"]) },
                            path: "\(versePath)/crossReferences",
                            issues: &issues
                        )
                    }
                    guard let verseNumber = integer(verse["v"]),
                          let reference = integer(verse["ref"]) else { continue }
                    let expected = bookNumber * 1_000_000 + chapterNumber * 1_000 + verseNumber
                    if reference != expected {
                        issues.append(.init(
                            severity: .error,
                            path: "\(versePath)/ref",
                            message: "Reference \(reference) does not match book \(bookNumber), chapter \(chapterNumber), verse \(verseNumber); expected \(expected)."
                        ))
                    }
                }
            }
        }
    }

    /// A heading's `kind`, where it gives one: a name that is no string is
    /// refused, and one this build does not know is told and drawn as a
    /// section (`LampHeadingKind`), so a module a later Lamp writes still
    /// builds.
    private func validateHeadingKinds(
        _ headings: Any?,
        path: String,
        issues: inout [ModuleValidationIssue]
    ) {
        let known = LampHeadingKind.allCases.map(\.rawValue).joined(separator: ", ")
        for (index, value) in (array(headings) ?? []).enumerated() {
            guard let heading = object(value), let given = heading["kind"] else { continue }
            let kindPath = "\(path)/\(index)/kind"
            guard let kind = string(given) else {
                issues.append(.init(
                    severity: .error,
                    path: kindPath,
                    message: "Expected a heading kind as a string: one of \(known)."
                ))
                continue
            }
            // SQLite's text binding stops at a NUL, so "speaker\u{0}x" would
            // be stored as `speaker` and read as one. Found by Codex.
            if kind.unicodeScalars.contains("\u{0}") {
                issues.append(.init(
                    severity: .error,
                    path: kindPath,
                    message: "A heading kind holds no NUL character."
                ))
                continue
            }
            if LampHeadingKind(rawValue: kind) == nil {
                issues.append(.init(
                    severity: .warning,
                    path: kindPath,
                    message: "‘\(kind)’ is not a heading kind this build knows (\(known)); it is drawn as a section."
                ))
            }
        }
    }

    /// A verse's `crossReferences` (`LampVerseCrossReferences`).
    ///
    /// Refused: a list that is not one; an entry that is not an object; an
    /// offset that is not a whole number from 0 to the text's length in code
    /// points; `refs` missing, or not a list of `{ sv, ev? }` verse
    /// references with `ev` not before `sv`; a `label` or `text` that is not
    /// a string. Told: an entry with neither refs nor text, which a reader
    /// passes over, and an offset inside a Character, which a reader draws
    /// at that Character's end (the translation track's grapheme rule). A
    /// key this build does not know is passed over.
    private func validateCrossReferences(
        _ value: Any,
        verseText: String?,
        path: String,
        issues: inout [ModuleValidationIssue]
    ) {
        guard let entries = array(value) else {
            issues.append(.init(severity: .error, path: path, message: "Expected an array of cross-references."))
            return
        }
        var boundaries: Set<Int>?
        for (index, value) in entries.enumerated() {
            let entryPath = "\(path)/\(index)"
            guard let entry = object(value) else {
                issues.append(.init(severity: .error, path: entryPath, message: "Expected a cross-reference object."))
                continue
            }

            if let offset = LampJSONNumber.wholeNumber(entry["offset"]), offset >= 0 {
                // Without the verse's text, which the structure check
                // refuses, there is no length to hold the offset to.
                if let verseText {
                    let length = verseText.unicodeScalars.count
                    if offset > length {
                        issues.append(.init(
                            severity: .error,
                            path: "\(entryPath)/offset",
                            message: "Offset \(offset) is past the end of the verse's text, which is \(length) code points long."
                        ))
                    } else {
                        let known = boundaries ?? LampVerseCrossReferences.characterBoundaries(in: verseText)
                        boundaries = known
                        if !known.contains(offset) {
                            issues.append(.init(
                                severity: .warning,
                                path: "\(entryPath)/offset",
                                message: "Offset \(offset) falls inside a character; the marker is drawn at that character's end."
                            ))
                        }
                    }
                }
            } else {
                issues.append(.init(
                    severity: .error,
                    path: "\(entryPath)/offset",
                    message: "Expected a non-negative integer offset, in code points into the verse's text."
                ))
            }

            var hasReferences = false
            if let given = entry["refs"] {
                if let references = array(given) {
                    hasReferences = !references.isEmpty
                    for (referenceIndex, value) in references.enumerated() {
                        validateCrossReferenceTarget(value, path: "\(entryPath)/refs/\(referenceIndex)", issues: &issues)
                    }
                } else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(entryPath)/refs",
                        message: "Expected an array of { sv, ev? } verse references."
                    ))
                }
            } else {
                issues.append(.init(
                    severity: .error,
                    path: "\(entryPath)/refs",
                    message: "Missing refs: an array of { sv, ev? } verse references, empty where only the text is kept."
                ))
            }

            for key in ["label", "text"] {
                if let given = entry[key], string(given) == nil {
                    issues.append(.init(severity: .error, path: "\(entryPath)/\(key)", message: "Expected a string."))
                }
            }
            if !hasReferences, string(entry["text"])?.isEmpty != false {
                issues.append(.init(
                    severity: .warning,
                    path: entryPath,
                    message: "This cross-reference has neither refs nor text, so a reader passes over it."
                ))
            }
        }
    }

    /// One of a cross-reference's `refs`: `sv`, and `ev` where given, each
    /// a verse reference (`LampVerseCrossReferences.isVerseReference`), the
    /// end not before the start. Told at `severity`: a note's passage, which
    /// a reader passes over, is a warning.
    private func validateCrossReferenceTarget(
        _ value: Any,
        path: String,
        severity: ModuleValidationSeverity = .error,
        issues: inout [ModuleValidationIssue]
    ) {
        let expected = "Expected a BBCCCVVV verse reference, in a book from 1 to 66, with a chapter."
        guard let target = object(value) else {
            issues.append(.init(severity: severity, path: path, message: "Expected an object with an sv verse reference."))
            return
        }
        guard let start = LampJSONNumber.wholeNumber(target["sv"]),
              LampVerseCrossReferences.isVerseReference(start) else {
            issues.append(.init(severity: severity, path: "\(path)/sv", message: expected))
            return
        }
        guard let given = target["ev"] else { return }
        guard let end = LampJSONNumber.wholeNumber(given),
              LampVerseCrossReferences.isVerseReference(end) else {
            issues.append(.init(severity: severity, path: "\(path)/ev", message: expected))
            return
        }
        if end < start {
            issues.append(.init(
                severity: severity,
                path: "\(path)/ev",
                message: "End reference \(end) precedes start reference \(start)."
            ))
        }
    }

    /// A translation footnote (`LampTranslationNoteText`), by one rule:
    /// refuse only what cannot be read. A note is refused where today's
    /// phone cannot decode it — its `VerseFootnote` list decodes whole or
    /// not at all, so such a note costs it every note on the verse — or
    /// where its words hold a NUL. Everything else a note was built with
    /// before still builds, told where it is doubtful. Found by Codex, over
    /// two reviews.
    ///
    /// Refused, as the phone's decoding refuses it
    /// (`TranslationNoteTextTests`, held to a model of it): a note that is
    /// not an object; an `id` that is not a string; a `type` that is neither
    /// a string nor null; `content` missing, or not a string, an object
    /// holding its words as a string in `text`, or a non-empty list of such
    /// objects; and `footnote_refs` neither null nor a list of objects each
    /// with a string `id` and an offset the phone reads as whole.
    ///
    /// Told: a note whose words are a string in `text`, with no `content`,
    /// which the compiler stores as its content; a note given as a list,
    /// read as one text without styles;
    /// markers, which no reader draws; and, of the annotations, all of which
    /// a reader passes over or draws as it can: annotations that are not a
    /// list, an annotation that is not an object or whose type is not one
    /// a note draws; a span not of whole numbers from 0, past the text, at
    /// or before its start, or starting or ending inside a Character
    /// (drawn over the whole Character); a passage that is not `{ sv, ev? }`
    /// verse references in order; and a link with no target naming a
    /// module by `kind` and `module`, or one the resolver will not follow
    /// (`LampBookTextResolver.usableTarget`). Annotations may come in any
    /// order, and overlap, as a book's may.
    private func validateNote(_ value: Any, path: String, issues: inout [ModuleValidationIssue]) {
        guard let note = object(value) else {
            issues.append(.init(severity: .error, path: path, message: "Expected a note object: { id, content }."))
            return
        }
        if string(note["id"]) == nil {
            issues.append(.init(severity: .error, path: "\(path)/id", message: "Expected the note's id as a string."))
        }
        if let kind = note["type"], !(kind is NSNull), string(kind) == nil {
            issues.append(.init(severity: .error, path: "\(path)/type", message: "Expected the note's type as a string."))
        }
        var contentPath = "\(path)/content"
        var given = note["content"]
        // Words given as `text`, with no `content`: stored as its content
        // (`LampTranslationNoteText.storedNotes`), which every reader reads.
        if given == nil, let words = string(note["text"]) {
            contentPath = "\(path)/text"
            issues.append(.init(
                severity: .warning,
                path: contentPath,
                message: "A note's words are its content: these are stored as content, which every reader reads."
            ))
            given = words
        }
        guard let content = given, !(content is NSNull) else {
            issues.append(.init(
                severity: .error,
                path: contentPath,
                message: "Expected the note's words: a string, or an object holding them as a string in text."
            ))
            return
        }
        if let words = string(content) {
            refuseNul(in: words, path: contentPath, issues: &issues)
        } else if let parts = array(content) {
            guard !parts.isEmpty else {
                issues.append(.init(severity: .error, path: contentPath, message: "Expected the note's words, not an empty list."))
                return
            }
            var readable = true
            for (index, part) in parts.enumerated() {
                readable = readableNoteText(part, path: "\(contentPath)/\(index)", issues: &issues) != nil && readable
            }
            if readable {
                issues.append(.init(
                    severity: .warning,
                    path: contentPath,
                    message: "A note given as a list is read as one text, its parts a blank line apart, and drawn without styles; give it as one text."
                ))
            }
        } else if let read = readableNoteText(content, path: contentPath, issues: &issues) {
            warnAboutNoteAnnotations(read.note["annotations"], text: read.text, path: contentPath, issues: &issues)
        }
    }

    /// A note's words as an object, where the phone's `AnnotatedText` can
    /// decode it: its words a string in `text`, and `footnote_refs` null or
    /// a list of `{ id: String, offset: whole number }`. Refuses what it
    /// cannot, and a NUL in the words; tells of markers, which no reader
    /// draws, since a note cites no note.
    private func readableNoteText(
        _ value: Any, path: String, issues: inout [ModuleValidationIssue]
    ) -> (note: [String: Any], text: String)? {
        guard let note = object(value), let text = string(note["text"]) else {
            issues.append(.init(
                severity: .error,
                path: object(value).map { $0["text"] == nil ? path : "\(path)/text" } ?? path,
                message: "Expected the note's words: a string, or an object holding them as a string in text."
            ))
            return nil
        }
        refuseNul(in: text, path: "\(path)/text", issues: &issues)
        var readable = true
        if let given = note["footnote_refs"], !(given is NSNull) {
            let markersPath = "\(path)/footnote_refs"
            if let markers = array(given) {
                for (index, value) in markers.enumerated() {
                    let markerPath = "\(markersPath)/\(index)"
                    guard let marker = object(value) else {
                        issues.append(.init(severity: .error, path: markerPath, message: "Expected a marker object: { id, offset }."))
                        readable = false
                        continue
                    }
                    if string(marker["id"]) == nil {
                        issues.append(.init(severity: .error, path: "\(markerPath)/id", message: "Expected the id of a note as a string."))
                        readable = false
                    }
                    if !Self.phoneReadsAnInteger(marker["offset"]) {
                        issues.append(.init(severity: .error, path: "\(markerPath)/offset", message: "Expected a whole-number offset."))
                        readable = false
                    }
                }
                if readable, !markers.isEmpty {
                    issues.append(.init(
                        severity: .warning,
                        path: markersPath,
                        message: "A note cites no note, so no reader draws these markers."
                    ))
                }
            } else {
                issues.append(.init(severity: .error, path: markersPath, message: "Expected an array of { id, offset } markers, or none."))
                readable = false
            }
        }
        return readable ? (note, text) : nil
    }

    /// Whether the phone's `JSONDecoder` reads `value` as an `Int`, as it
    /// reads a marker's `offset` (`LampJSONNumber.phoneInteger`). Looser
    /// than `wholeNumber`, which the offsets a reader draws by keep to: the
    /// phone reads 1.000000000000000001 as 1, and a marker no reader draws
    /// is refused only where the phone cannot decode it
    /// (`TranslationNoteTextTests`).
    static func phoneReadsAnInteger(_ value: Any?) -> Bool {
        LampJSONNumber.phoneInteger(value) != nil
    }

    private func refuseNul(in text: String, path: String, issues: inout [ModuleValidationIssue]) {
        guard text.unicodeScalars.contains("\u{0}") else { return }
        issues.append(.init(severity: .error, path: path, message: "A note's text holds no NUL character."))
    }

    /// The annotations of a note's text, each told of where a reader passes
    /// over it or draws it otherwise than written; none refused, since a
    /// reader of any age reads past each (`validateNote`).
    private func warnAboutNoteAnnotations(
        _ given: Any?, text: String, path: String, issues: inout [ModuleValidationIssue]
    ) {
        guard let given, !(given is NSNull) else { return }
        guard let annotations = array(given) else {
            issues.append(.init(
                severity: .warning,
                path: "\(path)/annotations",
                message: "Annotations that are not a list are passed over: the note is drawn without styles."
            ))
            return
        }
        let length = text.unicodeScalars.count
        var boundaries: Set<Int>?
        let known = LampTranslationNoteText.types.joined(separator: ", ")
        func tell(_ path: String, _ message: String) {
            issues.append(.init(severity: .warning, path: path, message: message))
        }
        for (index, value) in annotations.enumerated() {
            let annotationPath = "\(path)/annotations/\(index)"
            guard let annotation = object(value) else {
                tell(annotationPath, "This is no annotation object, and is passed over.")
                continue
            }
            guard let type = string(annotation["type"]), LampTranslationNoteText.types.contains(type) else {
                let named = string(annotation["type"]).map { "‘\($0)’ is not" } ?? "This names no"
                tell("\(annotationPath)/type", "\(named) type a note's text draws (\(known)); a reader passes over it.")
                continue
            }

            var bounds: [Int] = []
            for key in ["start", "end"] {
                if let offset = LampJSONNumber.wholeNumber(annotation[key]), offset >= 0 {
                    bounds.append(offset)
                } else {
                    tell("\(annotationPath)/\(key)", "Expected a non-negative whole number, in code points into the note's text; the annotation is passed over.")
                }
            }
            if bounds.count == 2 {
                let (start, end) = (bounds[0], bounds[1])
                if end > length {
                    tell("\(annotationPath)/end", "End \(end) is past the end of the note's text, which is \(length) code points long; it is drawn to the end.")
                } else if end <= start {
                    tell(annotationPath, "This annotation ends at \(end), not after its start at \(start), so it covers no words.")
                } else {
                    let edges = boundaries ?? LampVerseCrossReferences.characterBoundaries(in: text)
                    boundaries = edges
                    if !edges.contains(start) || !edges.contains(end) {
                        tell(annotationPath, "This annotation starts or ends inside a character; it is drawn over the whole character.")
                    }
                }
            }

            let data = annotation["data"]
            switch type {
            case "scripture":
                validateCrossReferenceTarget(data ?? NSNull(), path: "\(annotationPath)/data", severity: .warning, issues: &issues)
            case "link":
                let targetPath = "\(annotationPath)/data/target"
                guard let target = object(object(data)?["target"]) else {
                    tell(targetPath, "Expected a link target: an object naming its module by kind and module. Its words are drawn plain.")
                    continue
                }
                let missing = ["kind", "module"].filter { target[$0] == nil || target[$0] is NSNull }
                if !missing.isEmpty {
                    tell(targetPath, "A translation holds no place a link can name, so its link names a module by kind and module; this one gives no \(missing.joined(separator: " or ")), and its words are drawn plain.")
                    continue
                }
                let followed = LampTranslationNoteText.target(from: target).flatMap {
                    LampBookTextResolver.usableTarget(
                        for: LampBookAnnotation(type: type, start: 0, end: 1, data: LampBookAnnotationData(target: $0)),
                        containingKind: LampTranslationNoteText.containingKind
                    )
                }
                if followed == nil {
                    tell(targetPath, "This link names no place a reader can open: a commentary's passage or front matter, or a book's section, each in a module named by kind and module. Its words are drawn plain.")
                }
            default:
                break
            }
        }
    }

    /// An error for a verse whose text holds a NUL: the compiled database
    /// keeps the text only up to it, so every offset past it, a tag's, a
    /// note's or a line's, is checked here against words no reader has.
    /// Found by Codex.
    static func refuseNulInVerseText(_ verse: [String: Any]?, path: String, issues: inout [ModuleValidationIssue]) {
        let content = verse?["content"]
        let (text, textPath) = JSONSupport.object(content).map { (JSONSupport.string($0["text"]), "\(path)/content/text") }
            ?? (JSONSupport.string(content), "\(path)/content")
        guard let text, text.unicodeScalars.contains("\u{0}") else { return }
        issues.append(.init(
            severity: .error,
            path: textPath,
            message: "Verse text holds a NUL character; the compiled module would keep only the text before it."
        ))
    }

    /// A warning for a verse whose `poetry.lines` readers cannot draw, by
    /// the test they keep a list by (`LampVerseLines.usable(_:in:)`), over
    /// the text the compiler stores: they draw the verse as one line, by its
    /// `poetry.indent`. A warning, not an error: the verse reads as it did
    /// before lines.
    static func warnAboutVerseLines(_ verse: [String: Any]?, path: String, issues: inout [ModuleValidationIssue]) {
        guard let poetry = JSONSupport.object(verse?["poetry"]), let value = poetry["lines"] else { return }
        let content = verse?["content"]
        let text = JSONSupport.string(JSONSupport.object(content)?["text"]) ?? JSONSupport.string(content) ?? ""
        if let lines = LampVerseLines.lines(fromJSON: value), LampVerseLines.usable(lines, in: text) { return }
        issues.append(.init(
            severity: .warning,
            path: "\(path)/poetry/lines",
            message: "Readers cannot draw these lines, and set the verse as one line by its indent. Lines need whole-number offsets ascending inside the text, each on a Character boundary; indents of 0 or more, the first 1 or more; and more than a single line at offset 0."
        ))
    }

    /// A lexicon: a 3.0 or 3.1 one held to its closed schema first and then
    /// to what a schema cannot say, its key faults errors; one before 3.0
    /// read as it always was, its key faults warnings, and told that a
    /// nested sense or an article it carries is a later version's.
    private func validateLexicon(root: [String: Any], issues: inout [ModuleValidationIssue]) {
        let version = object(root["meta"]).flatMap { string($0["schemaVersion"]) }
        guard let version, Self.lexiconVersions.contains(version) else {
            if let version, Self.isLexiconVersionPastThisBuild(version) { return }
            validateDictionaryKeys(root: root, faultSeverity: .warning, issues: &issues)
            warnOfAnOutlineBefore3(root: root, issues: &issues)
            return
        }
        guard let schema = Self.lexiconSchema, let failures = try? schema.failures(root) else {
            issues.append(.init(severity: .error, path: "/meta/schemaVersion", message: "This build cannot read its own 3.0 schema, so reads no 3.0 lexicon."))
            return
        }
        // A fault of shape is told before one between values, which is told
        // once the shape is right, as for a 2.3 commentary.
        guard failures.isEmpty else {
            tell(failures, in: &issues)
            return
        }
        validateDictionaryKeys(root: root, faultSeverity: .error, issues: &issues)
        validateLexiconOutline(root: root, issues: &issues)
        if version == Self.lexiconVersionArticles {
            validateLexiconArticles(root: root, issues: &issues)
        }
    }

    /// What a 3.1 lexicon's schema cannot say of its articles: each read
    /// whole by the block model, as a commentary's front matter is
    /// (`LampCommentaryBlocks.body`, which also warns of a link that opens
    /// nothing), its block ids unique in the entry; no note cited, as an
    /// article has nowhere to keep one, nor media, which a lexicon carries
    /// from C6 (`Documentation/LexiconArticlesPlan.md`); and a link to an
    /// entry of this lexicon naming one it holds, and a block id of that
    /// entry's article as its anchor, else warned of as a dead link.
    private func validateLexiconArticles(root: [String: Any], issues: inout [ModuleValidationIssue]) {
        let entries = (array(root["entries"]) ?? []).map(object)
        // As a lookup matches a key, folding ASCII case, and an anchor as
        // the walk finds a block, by its bytes.
        var anchorsByKey: [[UInt8]: Set<LampExactID>] = [:]
        for entry in entries {
            guard let entry, let key = string(entry["key"]) else { continue }
            let blocks = LampPortableBookJSON.decodeArray(entry["blocks"].flatMap { try? JSONSupport.jsonString($0) } ?? "[]", as: LampBookContentBlock.self).items
            anchorsByKey[Self.foldedKey(key), default: []].formUnion(LampBlockAnchor.ids(in: blocks).map { LampExactID($0.0) })
        }
        for (index, entry) in entries.enumerated() {
            guard let entry, let blocks = entry["blocks"], !(blocks is NSNull) else { continue }
            let path = "/entries/\(index)/blocks"
            if CommentaryUnitBuilder.citesNotes(blocks) {
                issues.append(.init(severity: .error, path: path, message: "An article carries no notes, so a note cited here would open nothing."))
            }
            // Wherever it is written, read from the JSON itself: found by the
            // walk a reader draws, a media annotation in a cell the table's
            // layout does not place passed, and was stored. Found by Codex.
            if let named = Self.firstMedia(in: blocks, at: path) {
                issues.append(.init(severity: .error, path: named, message: "A lexicon carries no media yet, so this picture or recording would show nothing."))
            }
            var blockIDs = Set<String>()
            _ = LampCommentaryBlocks.body(blocks, path: path, blockIDs: &blockIDs, issues: &issues, olderReaders: false, containingKind: "dictionary")
            for (linkPath, target) in Self.dictionaryTargets(in: blocks, at: path, moduleID: string(object(root["meta"])?["id"])) {
                guard let anchors = anchorsByKey[Self.foldedKey(target.entry)] else {
                    issues.append(.init(severity: .warning, path: linkPath, message: "No entry of this lexicon is keyed \u{2018}\(target.entry)\u{2019}, so this link opens nothing here."))
                    continue
                }
                if let anchor = target.anchor, !anchors.contains(LampExactID(anchor)) {
                    issues.append(.init(severity: .warning, path: linkPath, message: "Entry \u{2018}\(target.entry)\u{2019} has no block with the id \u{2018}\(anchor)\u{2019}, so this link opens the entry at its top."))
                }
            }
        }
    }

    /// The path of the first image or audio block, or media annotation, in
    /// `value`: in an article, the only objects whose `type` is one of these.
    private static func firstMedia(in value: Any, at path: String) -> String? {
        if let list = value as? [Any] {
            for (index, item) in list.enumerated() {
                if let found = firstMedia(in: item, at: "\(path)/\(index)") { return found }
            }
            return nil
        }
        guard let object = value as? [String: Any] else { return nil }
        if ["image", "audio", "media"].contains(object["type"] as? String ?? "") { return path }
        for key in object.keys.sorted() {
            if let found = firstMedia(in: object[key]!, at: "\(path)/\(key)") { return found }
        }
        return nil
    }

    /// Each link in `blocks` to an entry of this lexicon, by the path of its
    /// annotation's target: one a reader follows (`destination(in:)`), on a
    /// link's words or a passage's, naming no module or this one, by its
    /// bytes. Named only as another, it passed unchecked. Found by Codex.
    private static func dictionaryTargets(in value: Any, at path: String, moduleID: String?) -> [(String, (entry: String, anchor: String?))] {
        if let list = value as? [Any] {
            return list.enumerated().flatMap { dictionaryTargets(in: $1, at: "\(path)/\($0)", moduleID: moduleID) }
        }
        guard let object = value as? [String: Any] else { return [] }
        var found: [(String, (entry: String, anchor: String?))] = []
        if let raw = object["target"], let data = try? JSONSerialization.data(withJSONObject: raw),
           let target = try? JSONDecoder().decode(LampLinkTarget.self, from: data),
           target.module.map({ module in moduleID.map { LampExactID.same(module, $0) } ?? false }) ?? true,
           case .dictionaryEntry(let entry, let anchor) = target.destination(in: "dictionary") {
            found.append(("\(path)/target", (entry, anchor)))
        }
        for (key, item) in object.sorted(by: { $0.key < $1.key }) where key != "target" {
            found += dictionaryTargets(in: item, at: "\(path)/\(key)", moduleID: moduleID)
        }
        return found
    }

    /// A 2.x lexicon's nested senses and labels are read, but checked only
    /// in 3.0, so its author is told once, where the first is written; and
    /// an article given in one is kept only as the entry's other fields
    /// are, so told once too, as 3.1's.
    private func warnOfAnOutlineBefore3(root: [String: Any], issues: inout [ModuleValidationIssue]) {
        for (index, value) in (array(root["entries"]) ?? []).enumerated() {
            guard let field = ["blocks", "division"].first(where: { object(value)?[$0] != nil }) else { continue }
            issues.append(.init(
                severity: .warning,
                path: "/entries/\(index)/\(field)",
                message: "Articles are lexicon 3.1's: this file's are kept with the entry's other fields, and read only when it declares schemaVersion 3.1."
            ))
            break
        }
        for (index, value) in (array(root["entries"]) ?? []).enumerated() {
            for (senseIndex, sense) in (object(value).flatMap { array($0["senses"]) } ?? []).enumerated() {
                guard let sense = object(sense), let field = ["senses", "label"].first(where: { sense[$0] != nil }) else { continue }
                issues.append(.init(
                    severity: .warning,
                    path: "/entries/\(index)/senses/\(senseIndex)/\(field)",
                    message: "Nested senses and sense labels are lexicon 3.0's: this file's are read, but checked only when it declares schemaVersion 3.0."
                ))
                return
            }
        }
    }

    /// What a 3.0 lexicon's schema cannot say of its outline: each sense's
    /// id unique in its entry at every level, no deeper than eight levels,
    /// some text or a sense under it, and each annotation's `text` the slice
    /// its offsets mark, counted in code points.
    private func validateLexiconOutline(root: [String: Any], issues: inout [ModuleValidationIssue]) {
        // The lexicon's keys as a lookup matches them, folding ASCII case,
        // for the entries its links name.
        let keys = Set((array(root["entries"]) ?? []).compactMap { object($0).flatMap { string($0["key"]) } }.map(Self.foldedKey))
        for (index, value) in (array(root["entries"]) ?? []).enumerated() {
            guard let entry = object(value), let senses = array(entry["senses"]) else { continue }
            // Byte for byte, as an id is stored (`LampExactID`): a composed
            // and a decomposed accent are two ids. Found by Codex.
            var firstPathByID: [LampExactID: String] = [:]
            func read(_ senses: [Any], at path: String, level: Int) {
                for (senseIndex, value) in senses.enumerated() {
                    guard let sense = object(value) else { continue }
                    let sensePath = "\(path)/\(senseIndex)"
                    guard level <= LampLexiconOutline.deepestLevel else {
                        issues.append(.init(
                            severity: .error,
                            path: sensePath,
                            message: "A sense outline is at most \(LampLexiconOutline.deepestLevel) levels deep; this sense is at level \(level)."
                        ))
                        continue
                    }
                    if let id = string(sense["id"]) {
                        if let first = firstPathByID[LampExactID(id)] {
                            issues.append(.init(
                                severity: .error,
                                path: "\(sensePath)/id",
                                message: "Sense id ‘\(id)’ is given twice in this entry; it first appears at \(first)."
                            ))
                        } else {
                            firstPathByID[LampExactID(id)] = "\(sensePath)/id"
                        }
                    }
                    let children = array(sense["senses"]) ?? []
                    let holdsText = ["definition", "shortDefinition", "gloss"].contains {
                        !JSONSupport.plainText(sense[$0]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                    if !holdsText, children.isEmpty {
                        issues.append(.init(
                            severity: .error,
                            path: sensePath,
                            message: "A sense holds some text (a definition, short definition or gloss) or the senses under it."
                        ))
                    }
                    for field in ["shortDefinition", "definition", "derivation"] {
                        validateAnnotations(sense[field], at: "\(sensePath)/\(field)", keys: keys, issues: &issues)
                    }
                    read(children, at: "\(sensePath)/senses", level: level + 1)
                }
            }
            read(senses, at: "/entries/\(index)/senses", level: 1)
        }
    }

    /// A key as SQLite's NOCASE matches it: ASCII letters folded, bytes
    /// compared.
    static func foldedKey(_ key: String) -> [UInt8] {
        Array(String(key.prefix { $0 != "\0" }).utf8).map { (0x41...0x5A).contains($0) ? $0 + 32 : $0 }
    }

    /// Each annotation's offsets within its text, counted in code points, and
    /// its `text` the slice they mark, scalar for scalar, since a reader
    /// places it by either. A passage a `scripture` annotation names must
    /// be one, as a 3.0 commentary's must; a link that opens nothing, a
    /// passage or an entry of this lexicon it names that is not there, is
    /// warned of, as a commentary's dead link is. Found by Codex.
    private func validateAnnotations(
        _ value: Any?, at path: String, keys: Set<[UInt8]>, issues: inout [ModuleValidationIssue]
    ) {
        guard let text = object(value), let raw = string(text["text"]),
              let annotations = array(text["annotations"]) else { return }
        let scalars = Array(raw.unicodeScalars)
        for (index, value) in annotations.enumerated() {
            guard let annotation = object(value), let given = string(annotation["text"]) else { continue }
            let annotationPath = "\(path)/annotations/\(index)"
            // Read exactly: one past an Int wrapped to a negative start, and
            // its slice trapped. Found by Codex.
            guard let start = LampJSONNumber.wholeNumber(annotation["start"]),
                  let end = LampJSONNumber.wholeNumber(annotation["end"]),
                  start >= 0, start < end, end <= scalars.count else {
                issues.append(.init(
                    severity: .error,
                    path: annotationPath,
                    message: "Annotation offsets are not a stretch of its text, which is \(scalars.count) code points long."
                ))
                continue
            }
            let slice = Array(scalars[start..<end])
            if Array(given.unicodeScalars) != slice {
                issues.append(.init(
                    severity: .error,
                    path: "\(annotationPath)/text",
                    message: "Annotation text ‘\(given)’ is not the stretch its offsets mark, ‘\(String(String.UnicodeScalarView(slice)))’; offsets count code points."
                ))
            }
            let data = object(annotation["data"])
            switch string(annotation["type"]) {
            case "scripture":
                let list = array(data?["refs"]) ?? []
                if data?["sv"] != nil {
                    validateCrossReferenceTarget(data!, path: "\(annotationPath)/data", issues: &issues)
                }
                for (referenceIndex, reference) in list.enumerated() {
                    validateCrossReferenceTarget(reference, path: "\(annotationPath)/data/refs/\(referenceIndex)", issues: &issues)
                }
                if data?["sv"] == nil, list.isEmpty {
                    issues.append(.init(
                        severity: .warning,
                        path: annotationPath,
                        message: "This scripture annotation names no passage (data.sv, or a list in data.refs), so it opens nothing."
                    ))
                }
            default:
                // An entry of this lexicon named by `lexiconId`, where no
                // other key is given, as the reader takes it.
                let otherKey = [data?["strongs"], data?["key"]].contains {
                    !(string($0)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                }
                if !otherKey, let named = string(data?["lexiconId"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !named.isEmpty, !keys.contains(Self.foldedKey(named)) {
                    issues.append(.init(
                        severity: .warning,
                        path: "\(annotationPath)/data/lexiconId",
                        message: "No entry of this lexicon is keyed ‘\(named)’, so this link opens nothing here."
                    ))
                }
            }
        }
    }

    private func validateDictionaryKeys(
        root: [String: Any],
        faultSeverity: ModuleValidationSeverity,
        issues: inout [ModuleValidationIssue]
    ) {
        guard let entries = array(root["entries"]) else { return }
        let meta = object(root["meta"]) ?? root
        let headword = LampDictionaryKeyType.isHeadword(string(meta["keyType"]))
        var firstIndexByKey: [String: Int] = [:]
        var firstIndexByFoldedKey: [[UInt8]: Int] = [:]

        for (index, value) in entries.enumerated() {
            guard let entry = object(value), let key = string(entry["key"]), !key.isEmpty else { continue }
            if let firstIndex = firstIndexByKey[key] {
                issues.append(.init(
                    severity: .error,
                    path: "/entries/\(index)/key",
                    message: "Duplicate entry key ‘\(key)’; it first appears at /entries/\(firstIndex)/key."
                ))
                continue
            }
            firstIndexByKey[key] = index
            // Checked as stored: SQLite keeps a bound key up to its first NUL
            // (Codex).
            let storedKey = String(key.prefix { $0 != "\0" })
            // A lookup matches keys as SQLite's NOCASE does, folding ASCII
            // letters only and comparing bytes, so two keys equal so are one
            // key to a reader. Bytes, not Swift's equality, which takes a
            // composed and a decomposed accent for one (Codex).
            let folded = Self.foldedKey(storedKey)
            if let firstIndex = firstIndexByFoldedKey[folded] {
                issues.append(.init(
                    severity: faultSeverity,
                    path: "/entries/\(index)/key",
                    message: "Entry key ‘\(key)’ differs from the one at /entries/\(firstIndex)/key only in case; "
                        + "a lookup matches keys without case, so one hides the other."
                ))
            } else {
                firstIndexByFoldedKey[folded] = index
            }
            // A Strong's key never opens a headword dictionary's entry (a
            // Bible dictionary's article is not a Strong's number's), so an
            // entry keyed like one is never found by it.
            if headword, LampStrongsKeyShape.typedKey(storedKey) != nil {
                issues.append(.init(
                    severity: faultSeverity,
                    path: "/entries/\(index)/key",
                    message: "Entry key ‘\(key)’ reads as a Strong's number in a headword dictionary; "
                        + "a Strong's lookup never opens it, so key it by its headword."
                ))
            }
        }
    }

    private func validatePlanDays(
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        guard let days = array(root["days"]) else { return }
        var firstIndexByDay: [Int: Int] = [:]

        for (dayIndex, value) in days.enumerated() {
            guard let day = object(value) else {
                issues.append(.init(
                    severity: .error,
                    path: "/days/\(dayIndex)",
                    message: "Expected an object."
                ))
                continue
            }
            guard let dayNumber = integer(day["day"]), (1...366).contains(dayNumber) else {
                issues.append(.init(
                    severity: .error,
                    path: "/days/\(dayIndex)/day",
                    message: "Expected a day number from 1 through 366."
                ))
                continue
            }
            if let firstIndex = firstIndexByDay[dayNumber] {
                issues.append(.init(
                    severity: .error,
                    path: "/days/\(dayIndex)/day",
                    message: "Duplicate day \(dayNumber); it first appears at /days/\(firstIndex)/day."
                ))
            } else {
                firstIndexByDay[dayNumber] = dayIndex
            }

            guard let readings = array(day["readings"]) else {
                issues.append(.init(
                    severity: .error,
                    path: "/days/\(dayIndex)/readings",
                    message: "Expected an array."
                ))
                continue
            }
            for (readingIndex, value) in readings.enumerated() {
                let path = "/days/\(dayIndex)/readings/\(readingIndex)"
                guard let reading = object(value),
                      let start = integer(reading["sv"]),
                      let end = integer(reading["ev"]) else {
                    issues.append(.init(
                        severity: .error,
                        path: path,
                        message: "Expected integer sv and ev references."
                    ))
                    continue
                }
                if start > end {
                    issues.append(.init(
                        severity: .error,
                        path: "\(path)/ev",
                        message: "End reference \(end) precedes start reference \(start)."
                    ))
                }
            }
        }
    }

    private func validateNotes(
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        guard let bookNumber = integer(root["bookNumber"]),
              let chapters = array(root["chapters"]) else { return }
        if !(1...66).contains(bookNumber) {
            issues.append(.init(
                severity: .error,
                path: "/bookNumber",
                message: "Expected a canonical book number from 1 through 66."
            ))
        }
        if let media = root["media"], array(media) == nil {
            issues.append(.init(
                severity: .error,
                path: "/media",
                message: "Expected an array."
            ))
        }

        var chapterIndexes: [Int: Int] = [:]
        var verseIndexes: [Int: String] = [:]
        for (chapterIndex, chapterValue) in chapters.enumerated() {
            let chapterPath = "/chapters/\(chapterIndex)"
            guard let chapter = object(chapterValue) else {
                issues.append(.init(severity: .error, path: chapterPath, message: "Expected an object."))
                continue
            }
            guard let chapterNumber = integer(chapter["chapter"]), chapterNumber > 0 else {
                issues.append(.init(
                    severity: .error,
                    path: "\(chapterPath)/chapter",
                    message: "Expected a positive chapter number."
                ))
                continue
            }
            if let firstIndex = chapterIndexes[chapterNumber] {
                issues.append(.init(
                    severity: .error,
                    path: "\(chapterPath)/chapter",
                    message: "Duplicate chapter \(chapterNumber); it first appears at /chapters/\(firstIndex)/chapter."
                ))
            } else {
                chapterIndexes[chapterNumber] = chapterIndex
            }

            if let introduction = chapter["introduction"] {
                validateTextContent(
                    introduction,
                    path: "\(chapterPath)/introduction",
                    issues: &issues
                )
            }
            if let footnotes = chapter["footnotes"], array(footnotes) == nil {
                issues.append(.init(
                    severity: .error,
                    path: "\(chapterPath)/footnotes",
                    message: "Expected an array."
                ))
            }
            guard let versesValue = chapter["verses"] else { continue }
            guard let verses = array(versesValue) else {
                issues.append(.init(
                    severity: .error,
                    path: "\(chapterPath)/verses",
                    message: "Expected an array."
                ))
                continue
            }
            for (verseIndex, verseValue) in verses.enumerated() {
                let versePath = "\(chapterPath)/verses/\(verseIndex)"
                guard let verse = object(verseValue) else {
                    issues.append(.init(severity: .error, path: versePath, message: "Expected an object."))
                    continue
                }
                guard let reference = integer(verse["sv"]) else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(versePath)/sv",
                        message: "Expected an integer BBCCCVVV reference."
                    ))
                    continue
                }
                let expectedBook = reference / 1_000_000
                let expectedChapter = (reference / 1_000) % 1_000
                let expectedVerse = reference % 1_000
                if expectedBook != bookNumber || expectedChapter != chapterNumber || expectedVerse < 1 {
                    issues.append(.init(
                        severity: .error,
                        path: "\(versePath)/sv",
                        message: "Reference \(reference) does not belong to book \(bookNumber), chapter \(chapterNumber)."
                    ))
                }
                if let firstPath = verseIndexes[reference] {
                    issues.append(.init(
                        severity: .error,
                        path: "\(versePath)/sv",
                        message: "Duplicate note reference \(reference); it first appears at \(firstPath)."
                    ))
                } else {
                    verseIndexes[reference] = "\(versePath)/sv"
                }
                if let endValue = verse["ev"] {
                    if let endReference = integer(endValue) {
                        if endReference < reference {
                            issues.append(.init(
                                severity: .error,
                                path: "\(versePath)/ev",
                                message: "End reference \(endReference) precedes start reference \(reference)."
                            ))
                        }
                    } else {
                        issues.append(.init(
                            severity: .error,
                            path: "\(versePath)/ev",
                            message: "Expected an integer BBCCCVVV reference."
                        ))
                    }
                }
                if let commentary = verse["commentary"] {
                    validateTextContent(commentary, path: "\(versePath)/commentary", issues: &issues)
                } else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(versePath)/commentary",
                        message: "Missing required note content."
                    ))
                }
                if let footnotes = verse["footnotes"], array(footnotes) == nil {
                    issues.append(.init(
                        severity: .error,
                        path: "\(versePath)/footnotes",
                        message: "Expected an array."
                    ))
                }
            }
        }
    }

    private func validateHighlights(
        root: [String: Any],
        issues: inout [ModuleValidationIssue]
    ) {
        guard let verses = array(root["verses"]) else { return }
        var verseIndexes: [Int: Int] = [:]
        for (verseIndex, verseValue) in verses.enumerated() {
            let versePath = "/verses/\(verseIndex)"
            guard let verse = object(verseValue) else {
                issues.append(.init(severity: .error, path: versePath, message: "Expected an object."))
                continue
            }
            guard let reference = integer(verse["ref"]) else {
                issues.append(.init(
                    severity: .error,
                    path: "\(versePath)/ref",
                    message: "Expected an integer BBCCCVVV reference."
                ))
                continue
            }
            let book = reference / 1_000_000
            let chapter = (reference / 1_000) % 1_000
            let verseNumber = reference % 1_000
            if !(1...66).contains(book) || chapter < 1 || verseNumber < 1 {
                issues.append(.init(
                    severity: .error,
                    path: "\(versePath)/ref",
                    message: "Expected a valid BBCCCVVV verse reference."
                ))
            }
            if let firstIndex = verseIndexes[reference] {
                issues.append(.init(
                    severity: .error,
                    path: "\(versePath)/ref",
                    message: "Duplicate highlight reference \(reference); it first appears at /verses/\(firstIndex)/ref."
                ))
            } else {
                verseIndexes[reference] = verseIndex
            }
            guard let highlights = array(verse["highlights"]) else {
                issues.append(.init(
                    severity: .error,
                    path: "\(versePath)/highlights",
                    message: "Expected an array."
                ))
                continue
            }
            for (highlightIndex, highlightValue) in highlights.enumerated() {
                let path = "\(versePath)/highlights/\(highlightIndex)"
                guard let highlight = object(highlightValue) else {
                    issues.append(.init(severity: .error, path: path, message: "Expected an object."))
                    continue
                }
                guard let start = integer(highlight["sc"]), start >= 0 else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(path)/sc",
                        message: "Expected a nonnegative start offset."
                    ))
                    continue
                }
                guard let end = integer(highlight["ec"]), end > start else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(path)/ec",
                        message: "Expected an end offset greater than the start offset."
                    ))
                    continue
                }
                guard let style = integer(highlight["style"]), (0...3).contains(style) else {
                    issues.append(.init(
                        severity: .error,
                        path: "\(path)/style",
                        message: "Expected style 0, 1, 2, or 3."
                    ))
                    continue
                }
                if let color = highlight["color"], !(color is String) {
                    issues.append(.init(
                        severity: .error,
                        path: "\(path)/color",
                        message: "Expected a color name or hex string."
                    ))
                }
            }
        }

        let meta = object(root["meta"])
        if let themesValue = meta?["themes"], array(themesValue) == nil {
            issues.append(.init(
                severity: .error,
                path: "/meta/themes",
                message: "Expected an array."
            ))
        }
        let themes = meta.flatMap { array($0["themes"]) } ?? []
        var themeKeys: Set<String> = []
        for (themeIndex, themeValue) in themes.enumerated() {
            let path = "/meta/themes/\(themeIndex)"
            guard let theme = object(themeValue),
                  let color = string(theme["color"]), !color.isEmpty,
                  let style = integer(theme["style"]), (0...3).contains(style),
                  let name = string(theme["name"]), !name.isEmpty else {
                issues.append(.init(
                    severity: .error,
                    path: path,
                    message: "Expected color, style 0 through 3, and a non-empty theme name."
                ))
                continue
            }
            let key = "\(color.uppercased()):\(style)"
            if !themeKeys.insert(key).inserted {
                issues.append(.init(
                    severity: .error,
                    path: path,
                    message: "Duplicate theme for color \(color) and style \(style)."
                ))
            }
        }
    }

    private func validateTextContent(
        _ value: Any,
        path: String,
        issues: inout [ModuleValidationIssue]
    ) {
        if let text = string(value) {
            if text.isEmpty {
                issues.append(.init(severity: .error, path: path, message: "Expected non-empty text."))
            }
            return
        }
        if let value = object(value), let text = string(value["text"]), !text.isEmpty {
            return
        }
        issues.append(.init(
            severity: .error,
            path: path,
            message: "Expected a string or an annotated-text object with non-empty text."
        ))
    }

    private func statistics(kind: LampModuleKind?, root: [String: Any]) -> [String: Int] {
        guard let kind else { return [:] }

        switch kind {
        case .translation:
            let books = array(root["books"]) ?? []
            let chapters = books.flatMap { object($0).flatMap { array($0["chapters"]) } ?? [] }
            let verses = chapters.flatMap { object($0).flatMap { array($0["verses"]) } ?? [] }
            return ["books": books.count, "chapters": chapters.count, "verses": verses.count]
        case .dictionary:
            return ["entries": array(root["entries"])?.count ?? 0]
        case .commentary:
            return ["chapters": array(root["chapters"])?.count ?? 0]
        case .book:
            func counts(_ values: [Any]) -> (sections: Int, blocks: Int) {
                values.reduce(into: (sections: 0, blocks: 0)) { result, value in
                    guard let section = object(value) else { return }
                    result.sections += 1
                    result.blocks += array(section["content"])?.count ?? 0
                    let childCounts = counts(array(section["sections"]) ?? [])
                    result.sections += childCounts.sections
                    result.blocks += childCounts.blocks
                }
            }
            let result = counts(array(root["sections"]) ?? [])
            return ["sections": result.sections, "contentBlocks": result.blocks]
        case .notes:
            let chapters = array(root["chapters"]) ?? []
            let notes = chapters.reduce(into: 0) { count, value in
                guard let chapter = object(value) else { return }
                if chapter["introduction"] != nil { count += 1 }
                count += array(chapter["verses"])?.count ?? 0
            }
            return ["chapters": chapters.count, "notes": notes]
        case .devotional:
            return ["contentBlocks": array(root["content"])?.count ?? (root["content"] == nil ? 0 : 1)]
        case .plan, .quiz:
            return ["days": array(root["days"])?.count ?? 0]
        case .highlights:
            let verses = array(root["verses"]) ?? []
            let highlights = verses.reduce(into: 0) { count, value in
                count += object(value).flatMap { array($0["highlights"]) }?.count ?? 0
            }
            return ["verses": verses.count, "highlights": highlights]
        }
    }

    private func requireStrings(
        _ object: [String: Any],
        keys: [String],
        issues: inout [ModuleValidationIssue]
    ) {
        for key in keys {
            requireString(object, key: key, basePath: "/meta", issues: &issues)
        }
    }

    private func requireString(
        _ object: [String: Any],
        key: String,
        basePath: String,
        issues: inout [ModuleValidationIssue]
    ) {
        guard let value = string(object[key]), !value.isEmpty else {
            issues.append(.init(severity: .error, path: "\(basePath)/\(key)", message: "Expected a non-empty string."))
            return
        }
    }

    private func requireObject(
        _ root: [String: Any],
        key: String,
        issues: inout [ModuleValidationIssue]
    ) {
        guard object(root[key]) != nil else {
            issues.append(.init(severity: .error, path: "/\(key)", message: "Expected an object."))
            return
        }
    }

    private func requireArray(
        _ root: [String: Any],
        key: String,
        issues: inout [ModuleValidationIssue]
    ) {
        guard array(root[key]) != nil else {
            issues.append(.init(severity: .error, path: "/\(key)", message: "Expected an array."))
            return
        }
    }

    private func requireInteger(
        _ root: [String: Any],
        key: String,
        issues: inout [ModuleValidationIssue]
    ) {
        guard integer(root[key]) != nil else {
            issues.append(.init(severity: .error, path: "/\(key)", message: "Expected an integer."))
            return
        }
    }

    private func object(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private func array(_ value: Any?) -> [Any]? {
        value as? [Any]
    }

    private func string(_ value: Any?) -> String? {
        value as? String
    }

    private func integer(_ value: Any?) -> Int? {
        LampJSONNumber.number(value)?.intValue
    }

    private func issueSort(_ lhs: ModuleValidationIssue, _ rhs: ModuleValidationIssue) -> Bool {
        if lhs.severity != rhs.severity { return lhs.severity == .error }
        if lhs.path != rhs.path { return lhs.path < rhs.path }
        return lhs.message < rhs.message
    }
}
