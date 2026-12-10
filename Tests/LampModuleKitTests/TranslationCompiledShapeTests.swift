#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// What today's translation import writes, row by row, held still.
///
/// The translation track (Documentation/RichModulesPlan.md) changes what the
/// collector writes: offsets in code points, poetry lines, heading kinds,
/// cross-references. Each step must leave alone what it does not mean to
/// change. So every source the import tests read is imported, written as
/// module JSON and compiled, and what it gives is compared with what it gave
/// before the work began: the JSON's `meta` and `books` by a digest of their
/// bytes, each heading row as written, and each verse row with its text and
/// its short columns as written and its annotations and notes by digest.
struct TranslationCompiledShapeTests {
    /// What the import wrote before the work began, with what later steps
    /// add taken out again: a verse's `poetry.lines`, and a `poetry` object
    /// left empty without them, and `features.poetry` as the verses left
    /// say it; a heading's `kind`; and a note's styles, each note given as
    /// its words alone, as `flatteningNotes` gives it, so every note's words
    /// are held to the string it was, byte for byte.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func asourceImportsToTheRowsItAlwaysHas(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let rows = try Self.rows(of: Self.flatteningNotes(fixture.read()), droppingLines: true, droppingKinds: true)
        #expect(
            rows == Self.pinned[name],
            "compiled \(name):\n\(rows.map { "\"\($0)\"," }.joined(separator: "\n"))"
        )
    }

    /// What poetry lines add, and only that: each source compiles to its
    /// pinned rows, with only the rows `linePins` names replaced, each
    /// verse row by one that differs from it only in its `poetry_json`, and
    /// `books` and `meta` (by `features.poetry`) where those change. Heading
    /// kinds are taken out, as `asourceGainsOnlyItsKinds` holds them, and
    /// notes' styles, as `asourceGainsOnlyItsNoteStyles` holds them.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func asourceGainsOnlyItsLines(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let rows = try Self.rows(of: Self.flatteningNotes(fixture.read()), droppingKinds: true)
        let pinned = try #require(Self.pinned[name])
        let added = Self.linePins[name] ?? []
        let replacing = Dictionary(added.map { (Self.key(of: $0), $0) }, uniquingKeysWith: { first, _ in first })
        #expect(replacing.count == added.count, "two line pins for one row")
        #expect(Set(replacing.keys).isSubset(of: Set(pinned.map(Self.key(of:)))), "a line pin for no pinned row")
        #expect(
            rows == pinned.map { replacing[Self.key(of: $0)] ?? $0 },
            "compiled \(name), the rows lines change:\n\(zip(rows, pinned).filter { $0 != $1 }.map { "\"\($0.0)\"," }.joined(separator: "\n"))"
        )
        for row in added where row.hasPrefix("verse ") {
            let before = try #require(pinned.first { Self.key(of: $0) == Self.key(of: row) })
            #expect(Self.withoutPoetry(row) == Self.withoutPoetry(before), "\(row)")
            #expect(row.contains(#""lines":["#), "\(row)")
        }
    }

    /// What heading kinds add, and only that: each source compiles to its
    /// pinned rows, each heading row with its `kind` written after it, in
    /// order, as `kindPins` gives them (`∅`, a section, for a source it
    /// does not name), and `books` by the digest `kindPins` gives where a
    /// kind is written, since the JSON names no kind for a section. Poetry
    /// lines are taken out, as `asourceGainsOnlyItsLines` holds them, and
    /// notes' styles, as `asourceGainsOnlyItsNoteStyles` holds them.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func asourceGainsOnlyItsKinds(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let rows = try Self.rows(of: Self.flatteningNotes(fixture.read()), droppingLines: true)
        let pinned = try #require(Self.pinned[name])
        let headingCount = pinned.filter { $0.hasPrefix("heading ") }.count
        let pin = Self.kindPins[name]
        let kinds = pin?.kinds ?? Array(repeating: "∅", count: headingCount)
        #expect(kinds.count == headingCount, "a kind for each heading row")
        #expect(pin.map { $0.kinds.contains { $0 != "∅" } } != false, "a kind pin that writes no kind")
        var remaining = kinds[...]
        let expected = pinned.map { row -> String in
            if row.hasPrefix("books "), let pin { return "books \(pin.books)" }
            guard row.hasPrefix("heading ") else { return row }
            return row + "|" + (remaining.popFirst() ?? "?")
        }
        #expect(
            rows == expected,
            "compiled \(name), the rows that differ:\n\(zip(rows, expected).filter { $0 != $1 }.map { "\"\($0.0)\"," }.joined(separator: "\n"))"
        )
    }

    /// What cross-references add, and only that: the rows above are each
    /// source's with them taken out, and beside those rows each verse's
    /// `cross_references_json` is NULL but where `crossReferencePins` gives
    /// it, as its verse's JSON gives it. The verse's text, compared whole
    /// above, is the text it had before them.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func asourceGainsOnlyItsCrossReferences(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let imported = try fixture.read()
        let stored = try Self.crossReferenceRows(of: imported)
        #expect(stored == (Self.crossReferencePins[name] ?? []), "compiled \(name):\n\(stored.map { "\"\($0)\"," }.joined(separator: "\n"))")
    }

    /// What notes' styles add, and only that: each source compiles to the
    /// rows it compiles to with every note given as its words alone, but
    /// for each verse whose notes carry a style, whose `footnotes_json` is
    /// as `notePins` gives it, and `books`, which holds the notes. Lines and
    /// kinds are taken out, as the tests above hold them.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func asourceGainsOnlyItsNoteStyles(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let imported = try fixture.read()
        let styled = try Self.rows(of: imported, droppingLines: true, droppingKinds: true)
        let plain = try Self.rows(of: Self.flatteningNotes(imported), droppingLines: true, droppingKinds: true)
        let stored = try TranslationNoteStyleImportTests.storedFootnotes(of: imported)
            .filter { $0.value.contains(#""annotations""#) }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)|\($0.value)" }
        #expect(stored == (Self.notePins[name] ?? []), "compiled \(name):\n\(stored.map { "#\"\($0)\"#," }.joined(separator: "\n"))")
        let styledRefs = Set(stored.map { "verse i:" + $0.prefix { $0 != "|" } })
        #expect(styled.count == plain.count)
        for (row, before) in zip(styled, plain) where row != before {
            if row.hasPrefix("books ") {
                #expect(!stored.isEmpty, "\(name): books moved with no note styled")
                continue
            }
            #expect(styledRefs.contains(Self.key(of: row)), "\(name): moved \(row)")
            // Only the notes' digest, the fourth field.
            var fields = row.split(separator: "|", omittingEmptySubsequences: false)
            var beforeFields = before.split(separator: "|", omittingEmptySubsequences: false)
            fields.remove(at: 3)
            beforeFields.remove(at: 3)
            #expect(fields == beforeFields, "\(name): \(row)")
        }
        #expect(styled.filter { $0.hasPrefix("verse ") && !plain.contains($0) }.count == stored.count, "\(name)")
    }

    @Test func everySourceIsPinned() {
        #expect(Set(TranslationShapeFixtures.all.map(\.name)) == Set(Self.pinned.keys))
        #expect(Set(Self.notePins.keys).isSubset(of: Set(Self.pinned.keys)))
        #expect(Set(Self.linePins.keys).isSubset(of: Set(Self.pinned.keys)))
        #expect(Set(Self.kindPins.keys).isSubset(of: Set(Self.pinned.keys)))
        #expect(Set(Self.crossReferencePins.keys).isSubset(of: Set(Self.pinned.keys)))
        #expect(TranslationShapeFixtures.all.count == Set(TranslationShapeFixtures.all.map(\.name)).count)
    }

    /// A verse's lines, laid out by `LampVerseLayout` and joined with single
    /// spaces, are its text, for every verse of every source; and every
    /// list written is one readers keep.
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func averseDrawnByItsLinesIsItsText(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        for verse in try fixture.read().books.flatMap(\.chapters).flatMap(\.verses) where !verse.lines.isEmpty {
            #expect(LampVerseLines.usable(verse.lines, in: verse.text), "\(verse.number): \(verse.lines)")
            #expect(Self.drawnRuns(verse).joined(separator: " ") == verse.text, "\(verse.number): \(verse.lines)")
        }
    }

    /// The row a pin stands for: `meta`, `books`, a heading by its place in
    /// order, or a verse by its ref.
    static func key(of row: String) -> String {
        if row.hasPrefix("verse ") { return String(row.prefix { $0 != "|" }) }
        return row.hasPrefix("heading ") ? row : String(row.prefix { $0 != " " })
    }

    /// A verse row without its last field, `poetry_json`.
    static func withoutPoetry(_ row: String) -> String {
        String(row[..<(row.range(of: "|", options: .backwards)?.lowerBound ?? row.endIndex)])
    }

    /// What each of a verse's runs draws, laid out by its lines.
    static func drawnRuns(_ verse: ImportedVerse) -> [String] {
        let offsets = LampVerseOffsets(verse.text)
        return LampVerseLayout.runs(
            offsets, lines: verse.lines.isEmpty ? nil : verse.lines,
            indent: verse.poetryIndent, stanzaBreak: verse.stanzaBreak
        ).map { offsets.substring(fromScalar: $0.drawnRange.lowerBound, to: $0.drawnRange.upperBound) ?? "" }
    }

    // MARK: The open Bibles the bundle is built from

    /// The open Bibles the bundle is built from, where `LAMP_BIBLE_MODULES`
    /// names the modules repository: each verse's and each chapter's
    /// headings' JSON by digest, written to `LAMP_TRANSLATION_DIGESTS` (or a
    /// file in the temporary folder) for a later step to compare against.
    /// With `LAMP_TRANSLATION_DIGESTS_BASE` naming an earlier run, it says
    /// what moved, by `compareDigests`: a verse whose text has no character of
    /// several code points is held to its digest, and one that has is
    /// counted. The whole of each verse is compared, unless
    /// `LAMP_TRANSLATION_DIGESTS_STRIP_LINES=1` says the earlier run is from
    /// before poetry lines, when they are taken out of this one first. A
    /// baseline that is the file this run would write is refused before
    /// anything is read. Every verse's lines are ones readers keep, the
    /// inspector passes, and drawn and joined with single spaces are its
    /// text. Headings are digested without their kinds, which are counted
    /// instead, and the inspection finds nothing at all.
    /// `LAMP_TRANSLATION_DIGESTS_STRIP_CROSS_REFERENCES=1` says the earlier
    /// run is from before cross-references, which are then taken out of this
    /// one's verses before they are digested. Each source's cross-references
    /// are counted, and laid out with its footnotes every marker is in one
    /// run. `LAMP_TRANSLATION_DIGESTS_FLATTEN_NOTES=1` says the earlier run
    /// is from before notes' styles, and each note is digested as its words
    /// alone (`droppingNoteStyles(_:)`), so a note whose words changed moves.
    /// Each source's notes are counted, and today's phone (the arbiter's
    /// model, `TranslationNoteTextTests`) reads every verse's notes, each to
    /// its words and the italic, bold and passage spans it draws.
    @Test func theOpenBiblesDigestAsTheyDid() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let modules = environment["LAMP_BIBLE_MODULES"] else { return }
        let (output, base) = try Self.digestFiles(environment)
        let strippingCrossReferences = environment["LAMP_TRANSLATION_DIGESTS_STRIP_CROSS_REFERENCES"] == "1"
        let flatteningNotes = environment["LAMP_TRANSLATION_DIGESTS_FLATTEN_NOTES"] == "1"
        var misplaced: [String] = []
        var unreadByThePhone: [String] = []
        let bibles = URL(fileURLWithPath: modules).appendingPathComponent("sources/bibles")
        let sources: [(name: String, path: String, septuagint: Bool)] = [
            ("WEB", "WEB_usfm", false),
            ("BSB", "BSB_strongs_usfm", false),
            ("Brenton", "eng-Brenton_usfm.zip", true),
            ("LXX", "grcbrent_usfm.zip", true),
            ("LSG", "fraLSG_usfm.zip", false),
        ]
        let strippingLines = Self.stripsLines(environment)
        var lines: [String] = []
        var withoutLines: [String] = []
        var unusable: [String] = []
        var undrawn: [String] = []
        for source in sources {
            let imported = try LampTranslationImporter(isSeptuagint: source.septuagint)
                .read(bibles.appendingPathComponent(source.path))
            let root = imported.moduleRoot(id: source.name, name: source.name, abbreviation: source.name)
            var digested = strippingCrossReferences ? Self.droppingCrossReferences(root) : root
            if flatteningNotes { digested = Self.droppingNoteStyles(digested) }
            let digests = try Self.digests(of: digested, name: source.name)
            var notes = 0, styledNotes = 0, notesWithPassages = 0
            var spans: [String: Int] = [:]
            let unreadReferences = imported.books.flatMap(\.chapters).flatMap(\.verses).flatMap(\.footnotes)
                .map(\.content.unreadReferences).reduce(0, +)
            lines += digests.full
            withoutLines += digests.withoutLines
            var verses = 0, lined = 0, aboveZero = 0, gained = 0, flush = 0, stanzas = 0, most = 0, doubled = 0
            var kinds: [String: Int] = [:]
            var entries = 0, withRefs = 0, textOnly = 0, passages = 0, ranges = 0, labelled = 0, mostEntries = 0
            for book in root["books"] as? [[String: Any]] ?? [] {
                for chapter in book["chapters"] as? [[String: Any]] ?? [] {
                    for heading in chapter["headings"] as? [[String: Any]] ?? [] {
                        kinds[heading["kind"] as? String ?? "section", default: 0] += 1
                    }
                    for verse in chapter["verses"] as? [[String: Any]] ?? [] {
                        let text = (verse["content"] as? [String: Any])?["text"] as? String ?? ""
                        let key = "\(source.name) \(verse["ref"] as? Int ?? 0)"
                        if let given = verse["footnotes"] as? [[String: Any]] {
                            notes += given.count
                            for note in given {
                                let annotations = TranslationNoteStyleImportTests.annotations(note["content"] ?? NSNull())
                                if note["content"] is [String: Any] { styledNotes += 1 }
                                if annotations.contains(where: { $0["type"] as? String == "scripture" }) { notesWithPassages += 1 }
                                for annotation in annotations { spans[annotation["type"] as? String ?? "?", default: 0] += 1 }
                            }
                            let read = try? JSONDecoder().decode(
                                [TranslationNoteTextTests.PhoneVerseFootnote].self,
                                from: JSONSerialization.data(withJSONObject: given)
                            )
                            // Each to its words, with every italic, bold and
                            // passage span: the types the phone draws.
                            let drawn = given.map { note in
                                TranslationNoteStyleImportTests.annotations(note["content"] ?? NSNull())
                                    .filter { ["italic", "bold", "scripture"].contains($0["type"] as? String) }.count
                            }
                            let readDrawn = read?.map { note -> Int in
                                guard case .annotated(let annotated) = note.content else { return 0 }
                                return annotated.annotations?.count ?? 0
                            }
                            if read?.map(\.content.plainText) != given.map({ TranslationNoteStyleImportTests.words($0["content"] ?? NSNull()) })
                                || readDrawn != drawn {
                                unreadByThePhone.append(key)
                            }
                        }
                        let crossReferences = verse["crossReferences"] as? [[String: Any]] ?? []
                        entries += crossReferences.count
                        mostEntries = max(mostEntries, crossReferences.count)
                        for entry in crossReferences {
                            let refs = entry["refs"] as? [[String: Any]] ?? []
                            if refs.isEmpty { textOnly += 1 } else { withRefs += 1 }
                            passages += refs.count
                            ranges += refs.filter { $0["ev"] != nil }.count
                            if entry["label"] != nil { labelled += 1 }
                        }
                        let footnoteOffsets = ((verse["content"] as? [String: Any])?["footnote_refs"] as? [[String: Any]] ?? [])
                            .compactMap { $0["offset"] as? Int }
                        let crossReferenceOffsets = crossReferences.compactMap { $0["offset"] as? Int }
                        if !(footnoteOffsets.isEmpty && crossReferenceOffsets.isEmpty) {
                            let poetry = verse["poetry"] as? [String: Any]
                            let offsets = LampVerseOffsets(text)
                            let laidOut = LampVerseLayout.runs(
                                offsets, lines: poetry?["lines"].flatMap(LampVerseLines.lines(fromJSON:)),
                                indent: poetry?["indent"] as? Int ?? 0, stanzaBreak: poetry?["stanzaBreak"] as? Bool ?? false,
                                footnoteOffsets: footnoteOffsets, crossReferenceOffsets: crossReferenceOffsets
                            )
                            let marks = laidOut.flatMap(\.marks)
                            if marks.count != footnoteOffsets.count + crossReferenceOffsets.count
                                || marks.contains(where: { !offsets.isCharacterBoundary(scalar: $0.offset) }) {
                                misplaced.append(key)
                            }
                        }
                        let stripped = Self.droppingLines(verse: verse)
                        if text.contains("  ") { doubled += 1 }
                        verses += 1
                        let poetry = verse["poetry"] as? [String: Any]
                        guard let value = poetry?["lines"] else { continue }
                        lined += 1
                        if stripped["poetry"] == nil { gained += 1 }
                        guard let list = LampVerseLines.lines(fromJSON: value), LampVerseLines.usable(list, in: text) else {
                            unusable.append(key)
                            continue
                        }
                        if list[0].offset > 0 { aboveZero += 1 }
                        if list.contains(where: { $0.indent == 0 }) { flush += 1 }
                        if list.contains(where: { $0.stanzaBreak && $0.offset > 0 }) { stanzas += 1 }
                        most = max(most, list.count)
                        let offsets = LampVerseOffsets(text)
                        let drawn = LampVerseLayout.runs(
                            offsets, lines: list, indent: poetry?["indent"] as? Int ?? 0,
                            stanzaBreak: poetry?["stanzaBreak"] as? Bool ?? false
                        ).map { offsets.substring(fromScalar: $0.drawnRange.lowerBound, to: $0.drawnRange.upperBound) ?? "" }
                        if drawn.joined(separator: " ") != text { undrawn.append(key) }
                    }
                }
            }
            let inspection = try ModuleJSONInspector().inspect(
                imported.moduleJSON(id: source.name, name: source.name, abbreviation: source.name)
            )
            let warned = inspection.issues.filter { $0.path.hasSuffix("/poetry/lines") }.count
            #expect(warned == 0, "\(source.name): \(warned) verses' lines warned of")
            // Each module as the import writes it, kinds and all.
            #expect(
                inspection.issues.isEmpty,
                "\(source.name): \(inspection.issues.prefix(20).map { "\($0.path) \($0.message)" })"
            )
            print("TRANSLATION INSPECTION \(source.name) issues=\(inspection.issues.count)")
            print("TRANSLATION KINDS \(source.name) \(kinds.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
            #expect(doubled == 0, "\(source.name): \(doubled) verses with two spaces together")
            let crossReferenceIssues = inspection.issues.filter { $0.path.contains("/crossReferences") }
            #expect(crossReferenceIssues.isEmpty, "\(source.name): \(crossReferenceIssues.prefix(5))")
            print("TRANSLATION XREFS \(source.name) entries=\(entries) withRefs=\(withRefs) textOnly=\(textOnly) passages=\(passages) ranges=\(ranges) labelled=\(labelled) mostInAVerse=\(mostEntries) issues=\(crossReferenceIssues.count)")
            print("TRANSLATION DIGESTS \(source.name) verses=\(verses) doubledSpaces=\(doubled)")
            print("TRANSLATION NOTES \(source.name) notes=\(notes) styled=\(styledNotes) withPassages=\(notesWithPassages) refUnread=\(unreadReferences) spans=\(spans.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))")
            print("TRANSLATION LINES \(source.name) verses=\(lined) firstAboveZero=\(aboveZero) gainedPoetry=\(gained) flush=\(flush) stanzaInside=\(stanzas) mostLines=\(most) warned=\(warned)")
        }
        #expect(unusable.isEmpty, "lines readers pass over: \(unusable.prefix(20))")
        #expect(undrawn.isEmpty, "drawn by their lines, not their text: \(undrawn.prefix(20))")
        #expect(misplaced.isEmpty, "a marker in no run, or inside a character: \(misplaced.prefix(20))")
        #expect(unreadByThePhone.isEmpty, "notes the phone does not read as their words: \(unreadByThePhone.prefix(20))")
        print("TRANSLATION NOTES unreadByThePhone=\(unreadByThePhone.count) flattened=\(flatteningNotes)")
        print("TRANSLATION XREFS misplaced=\(misplaced.count) stripped=\(strippingCrossReferences)")
        print("TRANSLATION LINES unusable=\(unusable.count) undrawn=\(undrawn.count)")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: output)
        print("TRANSLATION DIGESTS written=\(lines.count) to \(output.path)")

        guard let base else { return }
        let comparison = Self.compareDigests(
            earlier: try String(contentsOf: base, encoding: .utf8),
            full: lines, withoutLines: withoutLines, strippingLines: strippingLines
        )
        #expect(!comparison.rowsCameOrWent, "rows came or went")
        print("TRANSLATION DIGESTS compared \(strippingLines ? "with lines stripped" : "whole")")
        for source in sources {
            print("TRANSLATION DIGESTS \(source.name) moved=\(comparison.movedMarked[source.name] ?? 0) of marked=\(comparison.marked[source.name] ?? 0)")
        }
        print("TRANSLATION DIGESTS movedUnmarked=\(comparison.movedUnmarked.count) \(comparison.movedUnmarked.prefix(20))")
        #expect(comparison.movedUnmarked.isEmpty, "moved without a character of several code points: \(comparison.movedUnmarked.prefix(20))")
    }

    /// Whether the earlier run is from before poetry lines, and they are to
    /// be taken out of this run's verses before they are compared:
    /// `LAMP_TRANSLATION_DIGESTS_STRIP_LINES=1`. Otherwise each verse is
    /// compared whole. Found by Codex: stripping by default hid every change
    /// to lines from a run compared with one that had them.
    static func stripsLines(_ environment: [String: String]) -> Bool {
        environment["LAMP_TRANSLATION_DIGESTS_STRIP_LINES"] == "1"
    }

    /// Each chapter's headings and each verse of a module root by digest, a
    /// line each, `name ref digest m|-`, marked m where the text has a
    /// character of several code points: whole, as a run writes them, and with poetry
    /// lines taken out by `droppingLines(verse:)`, to compare with a run from
    /// before them. Headings are digested without their kinds either way:
    /// a kind is what may move, and the run counts kinds instead.
    static func digests(of root: [String: Any], name: String) throws -> (full: [String], withoutLines: [String]) {
        var full: [String] = []
        var withoutLines: [String] = []
        for book in root["books"] as? [[String: Any]] ?? [] {
            let bookNumber = book["number"] as? Int ?? 0
            for chapter in book["chapters"] as? [[String: Any]] ?? [] {
                let chapterNumber = chapter["chapter"] as? Int ?? 0
                if let headings = chapter["headings"] as? [[String: Any]] {
                    let line = "\(name) h\(bookNumber * 1_000 + chapterNumber) \(try digest(withoutKinds(headings))) -"
                    full.append(line)
                    withoutLines.append(line)
                }
                for verse in chapter["verses"] as? [[String: Any]] ?? [] {
                    let text = (verse["content"] as? [String: Any])?["text"] as? String ?? ""
                    let mark = text.unicodeScalars.count != text.count ? "m" : "-"
                    let key = "\(name) \(verse["ref"] as? Int ?? 0)"
                    full.append("\(key) \(try digest(verse)) \(mark)")
                    withoutLines.append("\(key) \(try digest(droppingLines(verse: verse))) \(mark)")
                }
            }
        }
        return (full, withoutLines)
    }

    struct DigestComparison {
        var rowsCameOrWent = false
        /// By translation: the verses with a character of several code
        /// points, and those of them that moved.
        var marked: [String: Int] = [:]
        var movedMarked: [String: Int] = [:]
        /// Every other row that moved, by key.
        var movedUnmarked: [String] = []
    }

    /// This run's digests against an earlier run's: whole, or with poetry
    /// lines taken out where `strippingLines`, as `stripsLines(_:)` reads it.
    static func compareDigests(
        earlier: String, full: [String], withoutLines: [String], strippingLines: Bool
    ) -> DigestComparison {
        func entries(_ lines: [Substring]) -> [String: (digest: String, marked: Bool)] {
            var entries: [String: (String, Bool)] = [:]
            for line in lines {
                let fields = line.split(separator: " ")
                guard fields.count == 4 else { continue }
                entries["\(fields[0]) \(fields[1])"] = (String(fields[2]), fields[3] == "m")
            }
            return entries
        }
        let before = entries(earlier.split(separator: "\n"))
        let now = entries((strippingLines ? withoutLines : full).map { Substring($0) })
        var comparison = DigestComparison(rowsCameOrWent: Set(before.keys) != Set(now.keys))
        for (key, entry) in now.sorted(by: { $0.key < $1.key }) {
            let translation = String(key.split(separator: " ")[0])
            if entry.marked { comparison.marked[translation, default: 0] += 1 }
            guard let earlier = before[key], earlier.digest != entry.digest else { continue }
            if entry.marked {
                comparison.movedMarked[translation, default: 0] += 1
            } else {
                comparison.movedUnmarked.append(key)
            }
        }
        return comparison
    }

    /// Both ways of comparing, over a source whose poetry has lines: whole,
    /// a run with lines is held to one with them, and one from before lines
    /// shows every verse that gained them as moved; with lines stripped, a
    /// run from before lines is held to this one, and one with them shows
    /// them moved. The flag is read only as `1`.
    @Test func digestsAreComparedWholeUnlessAskedToStripLines() throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == "usfm-poetry" })
        let root = try fixture.read().moduleRoot(id: "TST", name: "TST", abbreviation: "TST")
        let digests = try Self.digests(of: root, name: "TST")
        let lined = ["TST 19003001", "TST 19003002"]
        let withLines = digests.full.joined(separator: "\n")
        let beforeLines = digests.withoutLines.joined(separator: "\n")
        #expect(withLines != beforeLines)

        func moved(_ earlier: String, stripping: Bool) -> [String] {
            let comparison = Self.compareDigests(
                earlier: earlier, full: digests.full, withoutLines: digests.withoutLines, strippingLines: stripping
            )
            #expect(!comparison.rowsCameOrWent)
            return comparison.movedUnmarked
        }
        #expect(moved(withLines, stripping: false).isEmpty)
        #expect(moved(beforeLines, stripping: false) == lined)
        #expect(moved(beforeLines, stripping: true).isEmpty)
        #expect(moved(withLines, stripping: true) == lined)

        #expect(!Self.stripsLines([:]))
        #expect(!Self.stripsLines(["LAMP_TRANSLATION_DIGESTS_STRIP_LINES": "0"]))
        #expect(Self.stripsLines(["LAMP_TRANSLATION_DIGESTS_STRIP_LINES": "1"]))
    }

    struct BaseIsOutput: Error, CustomStringConvertible {
        let path: String
        var description: String {
            "LAMP_TRANSLATION_DIGESTS_BASE is the file this run writes, \(path): name another for LAMP_TRANSLATION_DIGESTS"
        }
    }

    /// Where the digests are written, and the earlier run's to compare with.
    /// Refused when the two are one file: written over, the earlier run would
    /// be compared with itself and nothing could move. Asked before the
    /// Bibles are read. Found by Codex, reviewing the pin.
    static func digestFiles(_ environment: [String: String]) throws -> (output: URL, base: URL?) {
        let output = environment["LAMP_TRANSLATION_DIGESTS"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("lamp-translation-digests.txt")
        let base = environment["LAMP_TRANSLATION_DIGESTS_BASE"].map(URL.init(fileURLWithPath:))
        if let base, resolvedPath(base) == resolvedPath(output) {
            throw BaseIsOutput(path: output.path)
        }
        return (output, base)
    }

    /// A path standardized and with its links resolved (`/tmp` is
    /// `/private/tmp`), whether or not the file is there yet: the file's own
    /// where it is, else its folder's and its name.
    static func resolvedPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        let folder = (path as NSString).deletingLastPathComponent
        guard let real = realpath(folder, nil) else { return path }
        defer { free(real) }
        return (String(cString: real) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// A baseline that is the file the run writes is refused, however the two
    /// paths are spelled, and the default output counts as that file.
    @Test func adigestBaselineThatIsTheOutputIsRefused() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-digests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("digests.txt").path
        let link = folder.appendingPathComponent("link.txt").path
        try Data("x".utf8).write(to: URL(fileURLWithPath: file))
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
        // A file not written yet, in a folder also named through a link, as
        // the Mac's /tmp is /private/tmp.
        let folderLink = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-digests-link-\(UUID().uuidString)").path
        try FileManager.default.createSymbolicLink(atPath: folderLink, withDestinationPath: folder.path)
        defer { try? FileManager.default.removeItem(atPath: folderLink) }
        let notThere = folder.appendingPathComponent("not-there.txt").path
        let defaultOutput = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-digests.txt").path

        let sameFile: [(output: String?, base: String)] = [
            (file, file),
            (file, folder.appendingPathComponent("sub/../digests.txt").path),
            (file, link),
            // Not written yet, and named once through its folder's link.
            (notThere, folderLink + "/not-there.txt"),
            // No output named: the default is written.
            (nil, defaultOutput),
        ]
        for pair in sameFile {
            var environment = ["LAMP_TRANSLATION_DIGESTS_BASE": pair.base]
            environment["LAMP_TRANSLATION_DIGESTS"] = pair.output
            #expect(throws: BaseIsOutput.self, "\(environment)") { try Self.digestFiles(environment) }
        }
        let other = folder.appendingPathComponent("other.txt").path
        let files = try Self.digestFiles(["LAMP_TRANSLATION_DIGESTS": other, "LAMP_TRANSLATION_DIGESTS_BASE": file])
        #expect(files.output.path == other && files.base?.path == file)
        #expect(try Self.digestFiles([:]).base == nil)
    }

    // MARK: Rows

    /// Each row `imported` compiles to, a heading's with its `kind` last.
    /// `droppingLines` takes poetry lines out again, as `droppingLines(_:)`
    /// does, from the JSON and from each verse's `poetry_json`, and
    /// `droppingKinds` takes kinds out of the JSON and the heading rows, for
    /// the rows as they were before them. Cross-references are always taken
    /// out of the JSON (`droppingCrossReferences(_:)`); no row's columns hold
    /// them, and `asourceGainsOnlyItsCrossReferences` holds what they add.
    static func rows(
        of imported: LampImportedTranslation, droppingLines: Bool = false, droppingKinds: Bool = false
    ) throws -> [String] {
        var json = try JSONSerialization.jsonObject(
            with: imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        ) as? [String: Any] ?? [:]
        json = Self.droppingCrossReferences(json)
        if droppingLines {
            json = Self.droppingLines(json)
        }
        if droppingKinds, let books = json["books"] as? [[String: Any]] {
            json["books"] = Self.droppingKinds(books)
        }
        func poetry(_ row: Row) throws -> String {
            guard droppingLines, let text: String = row["poetry_json"],
                  var object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                return field(row, "poetry_json")
            }
            object["lines"] = nil
            guard !object.isEmpty else { return "∅" }
            return "s:" + String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        }
        var rows = [
            "meta \(try digest(json["meta"] ?? NSNull()))",
            "books \(try digest(json["books"] ?? NSNull()))",
        ]

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-shape-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try imported.compile(into: directory, id: "TST", name: "Test", abbreviation: "TST")
        let database = directory.appendingPathComponent("translation.sqlite")
        try (LampZlib.decompress(Data(contentsOf: result.outputURL))).write(to: database)
        let queue = try DatabaseQueue(path: database.path)
        try queue.read { db in
            rows += try Row.fetchAll(db, sql: "SELECT * FROM headings ORDER BY id").map { row in
                "heading " + ([
                    field(row, "book"), field(row, "chapter"), field(row, "before_verse"),
                    field(row, "level"), field(row, "text"),
                ] + (droppingKinds ? [] : [field(row, "kind")])).joined(separator: "|")
            }
            rows += try Row.fetchAll(db, sql: "SELECT * FROM verses ORDER BY id").map { row in
                "verse " + [
                    field(row, "ref"), field(row, "text"),
                    digest(row, "annotations_json"), digest(row, "footnotes_json"),
                    field(row, "footnote_refs_json"), field(row, "paragraph"), try poetry(row),
                ].joined(separator: "|")
            }
        }
        return rows
    }

    /// A module root without poetry lines: each verse's `poetry.lines` taken
    /// out, a `poetry` object left empty by that dropped, and
    /// `features.poetry` as the verses left say it, which is how the import
    /// said it before lines.
    static func droppingLines(_ root: [String: Any]) -> [String: Any] {
        var root = root
        var hasPoetry = false
        root["books"] = (root["books"] as? [[String: Any]])?.map { book in
            var book = book
            book["chapters"] = (book["chapters"] as? [[String: Any]])?.map { chapter in
                var chapter = chapter
                chapter["verses"] = (chapter["verses"] as? [[String: Any]])?.map { verse in
                    let verse = droppingLines(verse: verse)
                    if verse["poetry"] != nil { hasPoetry = true }
                    return verse
                }
                return chapter
            }
            return book
        }
        if var meta = root["meta"] as? [String: Any], var features = meta["features"] as? [String: Any] {
            features["poetry"] = hasPoetry
            meta["features"] = features
            root["meta"] = meta
        }
        return root
    }

    /// `imported` with every note given as its words alone, no style in
    /// them, as the import wrote notes before their styles were read.
    static func flatteningNotes(_ imported: LampImportedTranslation) -> LampImportedTranslation {
        LampImportedTranslation(
            format: imported.format, suggestedName: imported.suggestedName,
            suggestedAbbreviation: imported.suggestedAbbreviation, language: imported.language,
            copyright: imported.copyright, report: imported.report,
            books: imported.books.map { book in
                ImportedBook(number: book.number, chapters: book.chapters.map { chapter in
                    ImportedChapter(number: chapter.number, headings: chapter.headings, verses: chapter.verses.map { verse in
                        var verse = verse
                        verse.footnotes = verse.footnotes.map { note in
                            var note = note
                            note.content = ImportedNoteContent(text: note.content.text)
                            return note
                        }
                        return verse
                    })
                })
            }
        )
    }

    /// A module root with each note's `content` given as its words alone,
    /// where it is annotated text, as the import wrote notes before their
    /// styles were read.
    static func droppingNoteStyles(_ root: [String: Any]) -> [String: Any] {
        var root = root
        root["books"] = (root["books"] as? [[String: Any]])?.map { book in
            var book = book
            book["chapters"] = (book["chapters"] as? [[String: Any]])?.map { chapter in
                var chapter = chapter
                chapter["verses"] = (chapter["verses"] as? [[String: Any]])?.map { verse in
                    guard let notes = verse["footnotes"] as? [[String: Any]] else { return verse }
                    var verse = verse
                    verse["footnotes"] = notes.map { note in
                        var note = note
                        if let content = note["content"] as? [String: Any], let text = content["text"] as? String {
                            note["content"] = text
                        }
                        return note
                    }
                    return verse
                }
                return chapter
            }
            return book
        }
        return root
    }

    /// A module root without cross-references: each verse's
    /// `crossReferences` taken out, as the import wrote verses before them.
    static func droppingCrossReferences(_ root: [String: Any]) -> [String: Any] {
        var root = root
        root["books"] = (root["books"] as? [[String: Any]])?.map { book in
            var book = book
            book["chapters"] = (book["chapters"] as? [[String: Any]])?.map { chapter in
                var chapter = chapter
                chapter["verses"] = (chapter["verses"] as? [[String: Any]])?.map { verse in
                    var verse = verse
                    verse["crossReferences"] = nil
                    return verse
                }
                return chapter
            }
            return book
        }
        return root
    }

    /// Each verse row `imported` compiles to whose `cross_references_json`
    /// is not NULL, as `ref|cross_references_json`, after checking that the
    /// column is the verse's `crossReferences` as its JSON gives them.
    static func crossReferenceRows(of imported: LampImportedTranslation) throws -> [String] {
        let json = try JSONSerialization.jsonObject(
            with: imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        ) as? [String: Any] ?? [:]
        var given: [Int: Any] = [:]
        for book in json["books"] as? [[String: Any]] ?? [] {
            for chapter in book["chapters"] as? [[String: Any]] ?? [] {
                for verse in chapter["verses"] as? [[String: Any]] ?? [] {
                    if let entries = verse["crossReferences"], let ref = verse["ref"] as? Int { given[ref] = entries }
                }
            }
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-xrefs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try imported.compile(into: directory, id: "TST", name: "Test", abbreviation: "TST")
        let database = directory.appendingPathComponent("translation.sqlite")
        try (LampZlib.decompress(Data(contentsOf: result.outputURL))).write(to: database)
        let queue = try DatabaseQueue(path: database.path)
        let stored = try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT ref, cross_references_json FROM verses WHERE cross_references_json IS NOT NULL ORDER BY id")
                .map { (ref: $0["ref"] as Int, json: $0["cross_references_json"] as String) }
        }
        #expect(Set(stored.map(\.ref)) == Set(given.keys), "stored for exactly the verses that give them")
        for row in stored {
            let column = try JSONSerialization.jsonObject(with: Data(row.json.utf8))
            #expect(try digest(column) == digest(given[row.ref] ?? NSNull()), "\(row.ref) stored as given")
        }
        return try stored.map { "\($0.ref)|\(String(decoding: try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: Data($0.json.utf8)), options: [.sortedKeys]), as: UTF8.self))" }
    }

    /// A verse without its `poetry.lines`, and without a `poetry` object
    /// left empty by that.
    static func droppingLines(verse: [String: Any]) -> [String: Any] {
        guard var poetry = verse["poetry"] as? [String: Any], poetry["lines"] != nil else { return verse }
        var verse = verse
        poetry["lines"] = nil
        verse["poetry"] = poetry.isEmpty ? nil : poetry
        return verse
    }

    /// A column's value as stored, every kind tagged — `s:` text, `i:`
    /// integer, `r:` real, `b:` blob, `∅` NULL — with `\` and `|` escaped, so
    /// a value holding the separator cannot read as two.
    private static func field(_ row: Row, _ column: String) -> String {
        let value: DatabaseValue = row[column]
        switch value.storage {
        case .null: return "∅"
        case .string(let text):
            return "s:" + text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "|", with: "\\|")
        case .int64(let number): return "i:\(number)"
        case .double(let number): return "r:\(number)"
        case .blob(let data): return "b:" + hex(SHA256.hash(data: data))
        }
    }

    /// The first twelve hex digits of a column's SHA-256, or ∅ for NULL.
    private static func digest(_ row: Row, _ column: String) -> String {
        guard let text: String = row[column] else { return "∅" }
        return hex(SHA256.hash(data: Data(text.utf8)))
    }

    /// Module JSON's books with each heading's `kind` taken out.
    static func droppingKinds(_ books: [[String: Any]]) -> [[String: Any]] {
        books.map { book in
            var book = book
            book["chapters"] = (book["chapters"] as? [[String: Any]])?.map { chapter in
                var chapter = chapter
                if let headings = chapter["headings"] as? [[String: Any]] {
                    chapter["headings"] = withoutKinds(headings)
                }
                return chapter
            }
            return book
        }
    }

    static func withoutKinds(_ headings: [[String: Any]]) -> [[String: Any]] {
        headings.map { heading in
            var heading = heading
            heading["kind"] = nil
            return heading
        }
    }

    /// The same of a JSON value, its keys sorted.
    static func digest(_ value: Any) throws -> String {
        hex(SHA256.hash(data: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: What notes' styles add

    /// For each source with a note that carries a style, each such verse's
    /// `footnotes_json` as stored, `ref|json`.
    static let notePins: [String: [String]] = [
        "usfm-headings-paragraphs-spans": [
            #"1001002|[{"content":{"annotations":[{"end":11,"start":3,"type":"italic"}],"text":"Or formless"},"id":"1","type":"translation"}]"#,
        ],
        "usfm-note-words-after-a-verse-number": [
            #"40017020|[{"content":{"annotations":[{"end":51,"start":19,"type":"italic"}],"text":"BYZ and TR include 21 But this kind does not go out, they say."},"id":"1","type":"translation"}]"#,
            #"40017022|[{"content":{"annotations":[{"end":15,"start":0,"type":"italic"}],"text":"transgressors.” See Isaiah 53:12"},"id":"2","type":"translation"}]"#,
        ],
        "usfm-note-words-inside-their-marker": [
            #"1001002|[{"content":{"annotations":[{"end":10,"start":0,"type":"italic"},{"end":14,"start":11,"type":"italic"}],"text":"formless.” See Jeremiah 4:23"},"id":"2","type":"translation"}]"#,
            #"1001003|[{"content":{"annotations":[{"end":13,"start":10,"type":"italic"},{"end":49,"start":39,"type":"italic"}],"text":"The word “God” means deity. Literally (mighty one)."},"id":"3","type":"translation"}]"#,
            #"1001004|[{"content":{"annotations":[{"end":6,"start":0,"type":"italic"}],"text":"„Gott“ bedeutet Gottheit."},"id":"4","type":"translation"}]"#,
        ],
        "usfm-note-references": [
            #"1001003|[{"content":{"annotations":[{"data":{"sv":47004006},"end":26,"start":9,"type":"scripture"}],"text":"Cited in 2 Corinthians 4:6"},"id":"1","type":"translation"}]"#,
            #"1001004|[{"content":{"annotations":[{"data":{"sv":19104002},"end":15,"start":4,"type":"scripture"}],"text":"See Psalm 104:2, and John 1:5."},"id":"2","type":"translation"}]"#,
        ],
        "usfm-word-after-note-and-acrostic": [
            #"19119009|[{"content":{"annotations":[{"end":8,"start":3,"type":"italic"}],"text":"Or clean"},"id":"1","type":"translation"}]"#,
        ],
    ]

    // MARK: What heading kinds add

    /// For each source that writes a kind: its `books` digest with kinds,
    /// and the kind of each of its heading rows in order, `∅` a section.
    /// `\d` is a superscription where the reader sets it as a heading, but
    /// in Psalm 119 each is an acrostic letter;
    /// `\sp` is a speaker, `\qa` an acrostic letter, and OSIS's psalm title
    /// a superscription.
    static let kindPins: [String: (books: String, kinds: [String])] = [
        "usfm-poetry": ("092086c23c79", ["s:superscription"]),
        "usfm-psalm-title-in-first-verse": ("8fe7cf3c365f", ["∅", "s:superscription"]),
        "usfm-descriptive-title-between-verses": ("a75b04ec2a7a", ["s:acrostic", "s:acrostic", "s:superscription"]),
        "usfm-descriptive-line-among-parts": ("8c2d02311c1b", [
            "∅", "∅", "∅", "s:acrostic", "s:acrostic",
            "s:acrostic", "s:acrostic", "∅", "s:acrostic",
        ]),
        "usfm-heading-inside-a-verse": ("8075d7c78dd3", ["s:speaker", "s:speaker"]),
        "usfm-word-after-note-and-acrostic": ("21fc6f95e31a", ["s:acrostic"]),
        "osis-milestones-header-markup": ("30aba80a1437", ["s:superscription", "∅"]),
        "sword-ztext-osis": ("44441f3b82a8", ["s:superscription"]),
    ]

    // MARK: What they compiled to before the work began

    static let pinned: [String: [String]] = [
        "usfm-headings-paragraphs-spans": [
            #"meta 1537b8be0988"#,
            #"books 7849fe6c62a3"#,
            #"heading i:1|i:1|i:1|i:1|s:The Creation"#,
            #"verse i:1001001|s:In the beginning God created the heavens and the earth.|5abb80d19bef|∅|∅|i:1|∅"#,
            #"verse i:1001002|s:And the earth was without form, and void; and darkness was upon the deep.|fd2876c9b006|9b8e1d290dc0|s:[{"id":"1","offset":30}]|i:0|∅"#,
            #"verse i:1001003|s:And God said, Let there be light.|∅|∅|∅|i:1|∅"#,
            #"verse i:1002004|s:In the day that the LORD God made the earth,|21cb56e7bca6|∅|∅|i:0|∅"#,
        ],
        "usfm-poetry": [
            #"meta b60af6e9b066"#,
            #"books 9033f8e5887a"#,
            #"heading i:19|i:3|i:1|i:2|s:A Psalm of David."#,
            #"verse i:19003001|s:LORD, how are they increased that trouble me! many are they that rise up against me.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19003002|s:Many there be which say of my soul, There is no help for him in God. Selah|eb1c9f345b74|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19003003|s:But thou, O LORD, art a shield for me;|∅|∅|∅|i:0|s:{"indent":1,"stanzaBreak":true}"#,
            #"verse i:19004001|s:Hear me when I call,|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-psalm-title-in-first-verse": [
            #"meta cd3f6246259f"#,
            #"books 94fdb8f33423"#,
            #"heading i:19|i:3|i:1|i:1|s:Deliver Me, O LORD!"#,
            #"heading i:19|i:3|i:1|i:2|s:A Psalm of David."#,
            #"verse i:19003001|s:O LORD, how my foes have increased! How many rise up against me!|b3d7ee2174c3|e5e780079835|s:[{"id":"1","offset":0}]|i:0|s:{"indent":1}"#,
            #"verse i:19004001|s:For the choirmaster.|∅|∅|∅|i:0|∅"#,
            #"verse i:19005001|s:Give ear to my words.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-superscription-and-subscription": [
            #"meta 41fb99560d55"#,
            #"books f88b1a28a21a"#,
            #"verse i:35003019|s:He makes me walk upon the heights! For the choirmaster. With stringed instruments.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:38012001|s:This is the burden of the word of the LORD concerning Israel. Thus declares the LORD, who stretches out the heavens.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-descriptive-title-between-verses": [
            #"meta b60af6e9b066"#,
            #"books 3c79e9c31521"#,
            #"heading i:19|i:119|i:1|i:2|s:ALEPH"#,
            #"heading i:19|i:119|i:3|i:2|s:BETH"#,
            #"heading i:19|i:120|i:1|i:2|s:A Song of Ascents."#,
            #"verse i:19119001|s:Blessed are those whose ways are blameless.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19119002|s:Blessed are those who keep his statutes.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19119003|s:How can a young man keep his way pure?|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19120001|s:In my distress, I cried to Yahweh.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-descriptive-line-among-parts": [
            #"meta f329fae971ff"#,
            #"books 40369c5f7914"#,
            #"heading i:19|i:1|i:3|i:1|s:Section"#,
            #"heading i:19|i:119|i:9|i:1|s:Section"#,
            #"heading i:19|i:119|i:9|i:2|s:Subsection"#,
            #"heading i:19|i:119|i:9|i:2|s:Hebrew label"#,
            #"heading i:19|i:119|i:9|i:2|s:BETH"#,
            #"heading i:19|i:119|i:11|i:2|s:GIMEL"#,
            #"heading i:19|i:119|i:12|i:2|s:First label"#,
            #"heading i:19|i:119|i:12|i:1|s:Section"#,
            #"heading i:19|i:119|i:12|i:2|s:DALETH"#,
            #"verse i:19001001|s:First. Middle. Rest.|∅|∅|∅|i:0|∅"#,
            #"verse i:19001002|s:Second. Closing. still verse two.|∅|∅|∅|i:0|∅"#,
            #"verse i:19001003|s:Third.|∅|∅|∅|i:0|∅"#,
            #"verse i:19119008|s:Eighth.|∅|∅|∅|i:0|∅"#,
            #"verse i:19119009|s:Ninth.|∅|∅|∅|i:1|∅"#,
            #"verse i:19119010|s:Tenth.|∅|∅|∅|i:0|∅"#,
            #"verse i:19119011|s:Eleventh.|∅|∅|∅|i:1|∅"#,
            #"verse i:19119012|s:First half. Second half.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-closing-line": [
            #"meta f206c3e8dd9d"#,
            #"books b2a44e371e7a"#,
            #"verse i:19003001|s:Many say of me, A line marked as a title and the verse goes on.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19003002|s:But you are a shield.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:35003018|s:I will rejoice.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:35003019|s:He makes me walk upon the heights! For the choirmaster.|7436d753d323|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-note-words-after-a-verse-number": [
            #"meta eb94b0e57d4d"#,
            #"books 4deb04940d0c"#,
            #"verse i:40017020|s:It will move.|∅|9682c1c22e7b|s:[{"id":"1","offset":13}]|i:1|∅"#,
            #"verse i:40017022|s:He said, “He was numbered with the transgressors.”|∅|deb30d6006be|s:[{"id":"2","offset":50}]|i:0|∅"#,
        ],
        "usfm-note-words-inside-their-marker": [
            #"meta eb94b0e57d4d"#,
            #"books 16bad63c4914"#,
            #"verse i:1001001|s:In the beginning, God created.|∅|d647d290523b|s:[{"id":"1","offset":21}]|i:1|∅"#,
            #"verse i:1001002|s:The earth was formless.|∅|d7226080b61a|s:[{"id":"2","offset":23}]|i:0|∅"#,
            #"verse i:1001003|s:God said.|∅|a7c8d825d8ba|s:[{"id":"3","offset":9}]|i:0|∅"#,
            #"verse i:1001004|s:Gott.|∅|0c40fa45fcda|s:[{"id":"4","offset":5}]|i:0|∅"#,
        ],
        "usfm-words-of-christ": [
            #"meta 9acf12e26de2"#,
            #"books 3b8d80cf9700"#,
            #"verse i:41001014|s:Jesus came into Galilee, saying,|∅|∅|∅|i:1|∅"#,
            #"verse i:41001015|s:“The time is fulfilled and the kingdom is at hand.”|dbf78856ac09|e7eeb3ee4b85|s:[{"id":"1","offset":22}]|i:0|∅"#,
            #"verse i:41001016|s:He saw Simon and Andrew.|∅|547ec7d3c2b1|s:[{"id":"2","offset":23}]|i:0|∅"#,
            #"verse i:41001017|s:Come after me,|3187c1618aa0|∅|∅|i:0|∅"#,
            #"verse i:41001018|s:and I will make you fishers of men.|7f513ef081b7|∅|∅|i:0|∅"#,
        ],
        "usfm-note-references": [
            #"meta eb94b0e57d4d"#,
            #"books 901d0026c479"#,
            #"verse i:1001003|s:And God said, “Let there be light,” and there was light.|∅|c811ea47f05e|s:[{"id":"1","offset":35}]|i:1|∅"#,
            #"verse i:1001004|s:God saw the light.|∅|89fd7b83dd27|s:[{"id":"2","offset":18}]|i:0|∅"#,
        ],
        "usfm-heading-inside-a-verse": [
            #"meta b60af6e9b066"#,
            #"books a331068e6a6d"#,
            #"heading i:22|i:1|i:4|i:2|s:Beloved"#,
            #"heading i:22|i:1|i:5|i:2|s:Beloved"#,
            #"verse i:22001004|s:Take me away with you. We will be glad. They are right to love you.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:22001005|s:I am dark, but lovely.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-bridges-repeats-omissions": [
            #"meta 93d5870714c7"#,
            #"books c2214f1873a3"#,
            #"verse i:45001001|s:Paul, a servant.|∅|∅|∅|i:0|∅"#,
            #"verse i:45016025|s:Now to him who is able to establish you.|∅|∅|∅|i:1|∅"#,
        ],
        "usfm-books-outside-the-sixty-six": [
            #"meta 50f95b82bfc5"#,
            #"books c6d7cb7089e4"#,
            #"verse i:65001001|s:Jude, a servant of Jesus Christ.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-septuagint-esther-daniel": [
            #"meta 50f95b82bfc5"#,
            #"books 6fbaf6a024b4"#,
            #"verse i:17001001|s:In the second year of the reign of Artaxerxes the great.|∅|∅|∅|i:0|∅"#,
            #"verse i:27003024|s:And they walked in the midst of the fire.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-greek-esther-elsewhere": [
            #"meta 50f95b82bfc5"#,
            #"books c6d7cb7089e4"#,
            #"verse i:65001001|s:Jude, a servant of Jesus Christ.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-both-esthers-greek-first": [
            #"meta 50f95b82bfc5"#,
            #"books 2830dc173bb2"#,
            #"verse i:17001001|s:Esther, as EST.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-both-esthers-greek-second": [
            #"meta 50f95b82bfc5"#,
            #"books 2830dc173bb2"#,
            #"verse i:17001001|s:Esther, as EST.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-attribute-milestones": [
            #"meta d1ba1565430d"#,
            #"books 33d95f6354cb"#,
            #"heading i:41|i:7|i:14|i:1|s:What Defiles a Man"#,
            #"verse i:41007014|s:Once again Jesus called the crowd to Him and said, “All of you, listen.”|198a0d5c9c39|∅|∅|i:1|∅"#,
        ],
        "usfm-word-after-note-and-acrostic": [
            #"meta 396561c6ecc6"#,
            #"books 723b2a3e7134"#,
            #"heading i:19|i:119|i:9|i:2|s:ב BETH"#,
            #"verse i:19119008|s:I will keep Your statutes; do not utterly forsake me.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19119009|s:How can a young man keep his way pure? “By guarding it”|e3119a279cb1|bd64f7337ecc|s:[{"id":"1","offset":38}]|i:0|s:{"indent":1,"stanzaBreak":true}"#,
        ],
        "usfm-unknown-markers": [
            #"meta 93d5870714c7"#,
            #"books f395744a243e"#,
            #"verse i:43001001|s:In the beginning was the Word.|∅|∅|∅|i:1|∅"#,
        ],
        "usfm-compiles": [
            #"meta bbef5fa17dcf"#,
            #"books 23db136374c3"#,
            #"verse i:43003016|s:For God so loved the world.|b218a589298f|∅|∅|i:1|∅"#,
        ],
        "usfm-joel-hebrew": [
            #"meta 393b23f4d014"#,
            #"books f3772d80015e"#,
            #"verse i:29001020|s:a|∅|∅|∅|i:0|∅"#,
            #"verse i:29002027|s:b|∅|∅|∅|i:0|∅"#,
            #"verse i:29003005|s:c|∅|∅|∅|i:0|∅"#,
            #"verse i:29004021|s:d|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-joel-english": [
            #"meta 50f95b82bfc5"#,
            #"books aba883776a31"#,
            #"verse i:29001020|s:a|∅|∅|∅|i:0|∅"#,
            #"verse i:29002032|s:b|∅|∅|∅|i:0|∅"#,
            #"verse i:29003021|s:c|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-zip": [
            #"meta 50f95b82bfc5"#,
            #"books 0678021be507"#,
            #"verse i:1001001|s:In the beginning.|∅|∅|∅|i:0|∅"#,
            #"verse i:2001001|s:Now these are the names.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-folder": [
            #"meta 50f95b82bfc5"#,
            #"books 964f9216c621"#,
            #"verse i:40001001|s:The book of the generation.|∅|∅|∅|i:0|∅"#,
            #"verse i:41001001|s:The beginning of the gospel.|∅|∅|∅|i:0|∅"#,
        ],
        "osis-zip-a-book-per-file": [
            #"meta 50f95b82bfc5"#,
            #"books 964f9216c621"#,
            #"verse i:40001001|s:The book of the generation.|∅|∅|∅|i:0|∅"#,
            #"verse i:41001001|s:The beginning of the gospel.|∅|∅|∅|i:0|∅"#,
        ],
        "osis-milestones-header-markup": [
            #"meta 4c0bcab28ad6"#,
            #"books 610a9ab42208"#,
            #"heading i:19|i:23|i:1|i:2|s:A Psalm of David."#,
            #"heading i:40|i:5|i:1|i:1|s:The Beatitudes"#,
            #"verse i:19023001|s:The Lord is my shepherd.|f838cba0df02|∅|∅|i:0|∅"#,
            #"verse i:40005001|s:And seeing the multitudes, he went up into a mountain:|∅|∅|∅|i:1|∅"#,
            #"verse i:40005002|s:And he taught them, saying,|∅|∅|∅|i:0|∅"#,
            #"verse i:40005003|s:Blessed are the poor in spirit: for theirs is the kingdom of heaven.|c98320e2cefd|6a557813f0ea|s:[{"id":"1","offset":31}]|i:0|s:{"indent":1}"#,
            #"verse i:40005004|s:Blessed are they that mourn.|157216129fd8|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "osis-apostolic-bible-polyglot": [
            #"meta 9999c9b4cc0c"#,
            #"books bd648eddc5b1"#,
            #"verse i:1001002|s:earth was unseen and unready, is Laban x|12ddca8bd408|∅|∅|i:0|∅"#,
        ],
        "osis-one-line-groups": [
            #"meta 41fb99560d55"#,
            #"books 78f13fce1c4d"#,
            #"verse i:19001001|s:Blessed is the man.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19001002|s:But his delight is in the law.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "osis-stanzas": [
            #"meta 41fb99560d55"#,
            #"books 765d3554f481"#,
            #"verse i:19001001|s:Blessed is the man who walks not astray.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19001002|s:But his delight is in the law.|∅|∅|∅|i:0|s:{"indent":1,"stanzaBreak":true}"#,
        ],
        "zefania": [
            #"meta 60592e024e0a"#,
            #"books bdd8e4f78266"#,
            #"heading i:1|i:1|i:1|i:1|s:Die Schöpfung"#,
            #"verse i:1001001|s:Im Anfang schuf Gott Himmel und Erde.|a2a74ac69261|9ae5c8ab4cbd|s:[{"id":"1","offset":20}]|i:0|∅"#,
            #"verse i:1001002|s:Und die Erde war wüst.|∅|∅|∅|i:0|∅"#,
            #"verse i:43003016|s:Also hat Gott die Welt geliebt, daß er seinen eingeborenen Sohn gab.|a0d94388ec09|∅|∅|i:0|∅"#,
        ],
        "xml-bible-named": [
            #"meta 50f95b82bfc5"#,
            #"books 812fa068da6c"#,
            #"verse i:1001001|s:In the beginning.|∅|∅|∅|i:0|∅"#,
        ],
        "xml-bible-beblia": [
            #"meta 50f95b82bfc5"#,
            #"books 61727872eb33"#,
            #"verse i:43003016|s:For God so loved the world.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-ztext-osis": [
            #"meta 6187f6d59e89"#,
            #"books d163984f4bba"#,
            #"heading i:19|i:3|i:1|i:2|s:A Psalm of David."#,
            #"verse i:1001001|s:In the beginning God created.|b7a1a1e35d22|∅|∅|i:1|∅"#,
            #"verse i:1001002|s:he made the stars also.|a1a7ea24c5c9|∅|∅|i:0|∅"#,
            #"verse i:19003001|s:LORD, how are they increased that trouble me!|∅|∅|∅|i:0|∅"#,
            #"verse i:40005003|s:Blessed are the poor in spirit:|ec6f2af02ce3|∅|∅|i:0|∅"#,
            #"verse i:40005004|s:Blessed are they that mourn.|157216129fd8|∅|∅|i:0|∅"#,
        ],
        "sword-locked": [
            #"meta 50f95b82bfc5"#,
            #"books 61727872eb33"#,
            #"verse i:43003016|s:For God so loved the world.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-locked-latin1": [
            #"meta 50f95b82bfc5"#,
            #"books ae2735a2cd1b"#,
            #"verse i:43001001|s:Au commencement était la Parole, et la Parole était avec Dieu, et la Parole était Dieu.|∅|∅|∅|i:0|∅"#,
            #"verse i:43001002|s:Elle était au commencement avec Dieu.|∅|∅|∅|i:0|∅"#,
            #"verse i:43001003|s:Toutes choses ont été faites par elle, et rien de ce qui a été fait n'a été fait sans elle.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-rawtext-gbf": [
            #"meta ba73945ae8cb"#,
            #"books 9ebbd6c28c4b"#,
            #"verse i:1001001|s:In the beginning God created the heaven.|fe60839dcca0|∅|∅|i:0|∅"#,
            #"verse i:1001002|s:And the earth was without form.|∅|∅|∅|i:1|∅"#,
            #"verse i:40005003|s:Blessed are the poor in spirit:|3e435f27e043|32548367f2a4|s:[{"id":"1","offset":30}]|i:0|∅"#,
        ],
        "sword-ztext4-thml": [
            #"meta ae8f67ab2bb6"#,
            #"books 10fb47e2adde"#,
            #"verse i:40011028|s:Come unto me, all ye that labour & are heavy laden.|5b0b7611dd2a|c4eb436730b6|s:[{"id":"1","offset":12}]|i:0|∅"#,
        ],
        "sword-rawtext4-latin1": [
            #"meta 50f95b82bfc5"#,
            #"books 1827066ed366"#,
            #"verse i:43001001|s:Au commencement était la Parole.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-conf-alone": [
            #"meta 50f95b82bfc5"#,
            #"books 812fa068da6c"#,
            #"verse i:1001001|s:In the beginning.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-zipped": [
            #"meta 50f95b82bfc5"#,
            #"books 3631d33652e3"#,
            #"verse i:66022021|s:The grace of our Lord be with you all.|∅|∅|∅|i:0|∅"#,
        ],
    ]

    // MARK: What poetry lines change

    /// The rows each source's poetry lines replace, for `asourceGainsOnlyItsLines`.
    static let linePins: [String: [String]] = [
        "usfm-closing-line": [
            #"books 73525d3270a5"#,
            #"verse i:19003001|s:Many say of me, A line marked as a title and the verse goes on.|∅|∅|∅|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":2,"offset":41}]}"#,
        ],
        "usfm-heading-inside-a-verse": [
            #"books 9b91f7befad2"#,
            #"verse i:22001004|s:Take me away with you. We will be glad. They are right to love you.|∅|∅|∅|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":1,"offset":23},{"indent":1,"offset":40}]}"#,
        ],
        "usfm-psalm-title-in-first-verse": [
            #"books e0fe822b7903"#,
            #"verse i:19003001|s:O LORD, how my foes have increased! How many rise up against me!|b3d7ee2174c3|e5e780079835|s:[{"id":"1","offset":0}]|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":2,"offset":36}]}"#,
        ],
        "usfm-poetry": [
            #"books 5dc608eba2b9"#,
            #"verse i:19003001|s:LORD, how are they increased that trouble me! many are they that rise up against me.|∅|∅|∅|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":2,"offset":46}]}"#,
            #"verse i:19003002|s:Many there be which say of my soul, There is no help for him in God. Selah|eb1c9f345b74|∅|∅|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":2,"offset":36}]}"#,
        ],
        "usfm-descriptive-line-among-parts": [
            #"books 6799ebb43e2a"#,
            #"verse i:19001001|s:First. Middle. Rest.|∅|∅|∅|i:0|s:{"lines":[{"indent":1,"offset":15}]}"#,
            #"verse i:19001002|s:Second. Closing. still verse two.|∅|∅|∅|i:0|s:{"lines":[{"indent":1,"offset":17}]}"#,
        ],
        "usfm-word-after-note-and-acrostic": [
            #"books 9be226bf00aa"#,
            #"verse i:19119008|s:I will keep Your statutes; do not utterly forsake me.|∅|∅|∅|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":2,"offset":27}]}"#,
        ],
        "osis-milestones-header-markup": [
            #"books 84e45e37d843"#,
            #"verse i:40005003|s:Blessed are the poor in spirit: for theirs is the kingdom of heaven.|c98320e2cefd|6a557813f0ea|s:[{"id":"1","offset":31}]|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":2,"offset":32}]}"#,
        ],
        "osis-stanzas": [
            #"books fdf4132b459c"#,
            #"verse i:19001001|s:Blessed is the man who walks not astray.|∅|∅|∅|i:0|s:{"indent":1,"lines":[{"indent":1,"offset":0},{"indent":1,"offset":19}]}"#,
        ],
    ]

    // MARK: What cross-references add

    /// Each source's stored cross-references, for
    /// `asourceGainsOnlyItsCrossReferences`: `ref|cross_references_json`,
    /// keys sorted. The one source with any gives a note whose reference
    /// has no `osisRef`, so it keeps its text alone.
    static let crossReferencePins: [String: [String]] = [
        "osis-milestones-header-markup": [
            #"40005003|[{"offset":68,"refs":[],"text":"Luke 6:20"}]"#,
        ],
    ]
}
