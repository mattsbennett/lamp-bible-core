#if canImport(Darwin)
import Darwin
#endif
import Foundation
import LampCore
import LampModuleKit

@main
enum LampModuleCLI {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else {
            printUsage()
            exit(EXIT_FAILURE)
        }

        let succeeded: Bool
        switch arguments[0] {
        case "inspect" where arguments.count > 1:
            succeeded = inspect(paths: Array(arguments.dropFirst()))
        case "build" where arguments.count == 2 || arguments.count == 3:
            succeeded = build(sourcePath: arguments[1], outputPath: arguments.count == 3 ? arguments[2] : nil)
        case "build-series" where arguments.count == 3 || arguments.count == 4:
            succeeded = buildSeries(
                seriesPath: arguments[1], volumesPath: arguments[2],
                outputPath: arguments.count == 4 ? arguments[3] : nil
            )
        case "verify" where arguments.count == 2:
            succeeded = await verify(path: arguments[1])
        case "embed-media" where arguments.count == 4:
            succeeded = embedMedia(modulePath: arguments[1], folderPath: arguments[2], outputPath: arguments[3])
        case "search-words" where arguments.count == 2:
            succeeded = searchWords(path: arguments[1])
        case "import" where arguments.count >= 3:
            guard let options = importOptions(Array(arguments.dropFirst(3))) else {
                printUsage()
                exit(EXIT_FAILURE)
            }
            succeeded = importTranslation(sourcePath: arguments[1], outputDirectory: arguments[2], options: options)
        case "versify" where arguments.count == 3:
            guard let from = LampVersification.Scheme(moduleValue: arguments[1]),
                  let to = LampVersification.Scheme(moduleValue: arguments[2]) else {
                printUsage()
                exit(EXIT_FAILURE)
            }
            succeeded = versify(from: .standard(from), to: .standard(to))
        case "parse" where arguments.count == 1:
            succeeded = parse()
        case "convert" where arguments.count >= 3:
            guard let options = importOptions(Array(arguments.dropFirst(3))), let id = options["id"] else {
                printUsage()
                exit(EXIT_FAILURE)
            }
            succeeded = convertTranslation(sourcePath: arguments[1], outputPath: arguments[2], id: id, options: options)
        default:
            printUsage()
            exit(EXIT_FAILURE)
        }
        exit(succeeded ? EXIT_SUCCESS : EXIT_FAILURE)
    }

    private static func inspect(paths: [String]) -> Bool {
        var failed = false
        for path in paths {
            let url = URL(fileURLWithPath: path)
            do {
                let data = try Data(contentsOf: url, options: [.mappedIfSafe])
                let inspection = try ModuleJSONInspector()
                    .inspect(data, sourceFilename: url.lastPathComponent)
                printInspection(inspection, url: url)
                failed = failed || !inspection.canCompile
            } catch {
                failed = true
                print("\(url.lastPathComponent): invalid")
                print("  error / \(error.localizedDescription)")
            }
        }

        return !failed
    }

    private static func build(sourcePath: String, outputPath: String?) -> Bool {
        let sourceURL = URL(fileURLWithPath: sourcePath)
        let outputURL = outputPath.map { URL(fileURLWithPath: $0) }
        return report {
            try LampModuleCompiler().compile(sourceURL: sourceURL, destinationURL: outputURL)
        }
    }

    /// A commentary series: its `commentary-series` file, and the folder
    /// holding each volume it lists as `<volume id>.json`.
    private static func buildSeries(seriesPath: String, volumesPath: String, outputPath: String?) -> Bool {
        report {
            try LampModuleCompiler().compileSeries(
                seriesURL: URL(fileURLWithPath: seriesPath),
                volumesDirectory: URL(fileURLWithPath: volumesPath, isDirectory: true),
                destinationURL: outputPath.map { URL(fileURLWithPath: $0) }
            )
        }
    }

    private static func report(_ compile: () throws -> ModuleCompilationResult) -> Bool {
        do {
            let result = try compile()
            print("Built \(result.outputURL.path)")
            print("  type: \(result.kind.rawValue)")
            print("  module: \(result.moduleID)")
            print("  size: \(result.compressedByteCount) bytes (\(result.uncompressedByteCount) uncompressed)")
            print("  sha256: \(result.sha256)")
            let counts = result.tableCounts
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")
            print("  contents: \(counts)")
            for warning in result.warnings {
                print("  warning \(warning.path): \(warning.message)")
            }
            return true
        } catch {
            writeError("Build failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func importOptions(_ arguments: [String]) -> [String: String]? {
        var options: [String: String] = [:]
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            // The one flag that carries no value: the source is a Septuagint,
            // so its Greek Esther and Daniel are that book rather than two
            // books Lamp does not number.
            if flag == "--septuagint" {
                options["septuagint"] = "yes"
                continue
            }
            guard ["--name", "--abbreviation", "--language", "--key", "--id", "--license"].contains(flag), let value = remaining.popFirst() else {
                return nil
            }
            options[String(flag.dropFirst(2))] = value
        }
        return options
    }

    private static func importTranslation(sourcePath: String, outputDirectory: String, options: [String: String]) -> Bool {
        let sourceURL = URL(fileURLWithPath: sourcePath)
        do {
            let imported = try LampTranslationImporter(isSeptuagint: options["septuagint"] != nil)
                .read(sourceURL, unlockKey: options["key"])
            let stem = sourceURL.deletingPathExtension().lastPathComponent
            let abbreviation = options["abbreviation"] ?? imported.suggestedAbbreviation ?? stem
            let name = options["name"] ?? imported.suggestedName ?? abbreviation
            let result = try imported.compile(
                into: URL(fileURLWithPath: outputDirectory),
                id: LampTranslationImporter.moduleID(forAbbreviation: abbreviation),
                name: name,
                abbreviation: abbreviation,
                language: options["language"]
            )
            printReport(imported, source: sourceURL, destination: result.outputURL.path)
            print("  name: \(name) (\(abbreviation))")
            return true
        } catch {
            writeError("Import failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Translation JSON rather than a `.lamp`, for a pipeline — the bundle's —
    /// that finishes the JSON itself.
    private static func convertTranslation(sourcePath: String, outputPath: String, id: String, options: [String: String]) -> Bool {
        let sourceURL = URL(fileURLWithPath: sourcePath)
        do {
            let imported = try LampTranslationImporter(isSeptuagint: options["septuagint"] != nil)
                .read(sourceURL, unlockKey: options["key"])
            let abbreviation = options["abbreviation"] ?? imported.suggestedAbbreviation ?? id
            let json = try imported.moduleJSON(
                id: id,
                name: options["name"] ?? imported.suggestedName ?? abbreviation,
                abbreviation: abbreviation,
                language: options["language"],
                license: options["license"] ?? LampImportedTranslation.importedLicense
            )
            try json.write(to: URL(fileURLWithPath: outputPath), options: [.atomic])
            printReport(imported, source: sourceURL, destination: outputPath)
            return true
        } catch {
            writeError("Conversion failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func printReport(_ imported: LampImportedTranslation, source: URL, destination: String) {
        let report = imported.report
        print("Read \(source.lastPathComponent) (\(imported.format.displayName)) into \(destination)")
        print("  contents: \(report.contentsDescription)")
        for notice in report.notices {
            print("  \(notice)")
        }
    }

    private static func verify(path: String) async -> Bool {
        let sourceURL = URL(fileURLWithPath: path)
        let temporaryLibraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-verify-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryLibraryURL) }

        do {
            let library = LampLibrary(rootURL: temporaryLibraryURL)
            let installation = try await library.installReporting(from: sourceURL)
            let module = installation.module
            print("Verified \(sourceURL.path)")
            print("  type: \(module.kind.rawValue)")
            print("  module: \(module.id)")
            print("  name: \(module.name)")
            print("  size: \(module.compressedByteCount) bytes")
            if !installation.media.files.isEmpty {
                let placed = installation.media.files.filter { $0.outcome == .placed }.count
                print("  media: \(placed) of \(installation.media.files.count) carried files placed")
            }
            if installation.media.skippedForKind > 0 {
                print("  media: \(installation.media.skippedForKind) carried files skipped: Lamp places none for a \(module.kind.rawValue)")
            }
            // Unlisted words still search, `*word` reading the text, so this
            // only warns.
            let databases = (try? FileManager.default.contentsOfDirectory(
                at: temporaryLibraryURL.appendingPathComponent("Databases"), includingPropertiesForKeys: nil
            ))?.filter { $0.pathExtension == "sqlite" } ?? []
            for database in databases {
                for list in try LampSearchWords.lists(inDatabaseAt: database) {
                    print(list.isCurrent
                        ? "  word list: \(list.index)"
                        : "  warning: \(list.index) has no list of its words as it now is; a search for part of a word reads its text")
                }
            }

            if module.kind == .translation {
                let books = try await library.translationBooks(moduleID: module.id)
                let chapterCount = books.reduce(0) { $0 + $1.chapterCount }
                print("  contents: books=\(books.count), chapters=\(chapterCount)")
                if let firstBook = books.first {
                    let chapter = try await library.chapter(
                        moduleID: module.id,
                        bookNumber: firstBook.id,
                        chapterNumber: 1
                    )
                    print("  first chapter: \(firstBook.name) 1, verses=\(chapter.verses.count)")
                    if let firstVerse = chapter.verses.first {
                        let probe = firstVerse.text
                            .split(whereSeparator: { $0.isWhitespace })
                            .prefix(3)
                            .joined(separator: " ")
                        let searchResults = try await library.searchTranslations(
                            query: probe,
                            moduleIDs: Set([module.id]),
                            limit: 1
                        )
                        guard !searchResults.isEmpty else {
                            throw LampLibraryError.integrityCheckFailed("Translation search index returned no results for known text.")
                        }
                        print("  search index: ready")
                        if let studyData = try await library.verseStudyData(
                            moduleID: module.id,
                            reference: firstVerse.id
                        ) {
                            print("  verse metadata: annotations=\(studyData.annotations.count), footnotes=\(studyData.footnotes.count)")
                        }
                    }
                }
            } else if module.kind == .plan {
                let plans = try await library.readingPlans()
                guard let plan = plans.first,
                      let firstDay = try await library.readingPlanDay(moduleID: module.id, day: 1) else {
                    throw LampLibraryError.integrityCheckFailed("Reading plan metadata or day 1 is missing.")
                }
                print("  contents: days=\(plan.duration), first-day readings=\(firstDay.readings.count)")
            }
            return true
        } catch {
            writeError("Verification failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Reads `code<tab>key` a line at a time and writes the parsing of each,
    /// so that a decoder owned here can be measured against morphology data
    /// that lives elsewhere — `lamp-bible-modules` checks its STEPBible
    /// sources through this. A code this cannot read writes an empty line
    /// rather than stopping, because a run over a whole text is reporting on
    /// the data as much as reading it.
    private static func parse() -> Bool {
        while let line = readLine(strippingNewline: true) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard let code = fields.first, !code.isEmpty else {
                print("")
                continue
            }
            let key = fields.count > 1 && !fields[1].isEmpty ? String(fields[1]) : nil
            print(LampMorphology.describe(String(code), strongsKey: key) ?? "")
        }
        return true
    }

    /// Each BBCCCVVV reference read, as `target` numbers it, with that
    /// chapter's last verse there: "<reference> <last verse>". A reference the
    /// source doesn't number, or one the target has no verse for, is "-".
    /// Module builders map a source's own numbering into Lamp's with this,
    /// rather than keeping a second copy of the schemes.
    private static func versify(from source: LampVersification, to target: LampVersification) -> Bool {
        while let line = readLine(strippingNewline: true) {
            // A psalm title is verse 0, which `numbers` rightly refuses as a
            // citation — a source citing "51:0" has miscited — but which the
            // schemes do number: the English file says so itself. Refusing it
            // here hid a real mapping fault for a day, so the one tool for
            // looking at mappings now shows it.
            guard let reference = Int(line.trimmingCharacters(in: .whitespaces)),
                  source.numbers(reference) || reference % 1_000 == 0 else {
                print("-")
                continue
            }
            let converted = source.counterparts(of: reference, in: target)
            guard let first = converted.first,
                  let last = target.lastVerse(ofChapterOf: first) else {
                print("-")
                continue
            }
            // Every counterpart, so a verse that answers to two is seen to.
            print("\(converted.map(String.init).joined(separator: ",")) \(last)")
        }
        return true
    }

    private static func printInspection(_ inspection: ModuleInspection, url: URL) {
        let kind = inspection.kind?.rawValue ?? "unknown"
        let status = inspection.canCompile ? "valid" : "invalid"
        print("\(url.lastPathComponent): \(status) \(kind)")

        if let id = inspection.metadata.id {
            print("  id: \(id)")
        }
        if let name = inspection.metadata.name {
            print("  name: \(name)")
        }
        if !inspection.statistics.isEmpty {
            let summary = inspection.statistics
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")
            print("  contents: \(summary)")
        }
        for issue in inspection.issues {
            print("  \(issue.severity.rawValue) \(issue.path) \(issue.message)")
        }
    }

    /// Writes a book, commentary or dictionary `.lamp` carrying the pictures and
    /// recordings it names from `folderPath`, its media folder, as the Mac's
    /// export writes one from a library: for a module to share with its
    /// pictures, and for fixtures.
    private static func embedMedia(modulePath: String, folderPath: String, outputPath: String) -> Bool {
        let source = URL(fileURLWithPath: modulePath)
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true).standardizedFileURL
        let output = URL(fileURLWithPath: outputPath)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            writeError("\(folder.path): not a folder")
            return false
        }
        do {
            let count = try LampModuleMedia.writeCarryingMedia(moduleAt: source, to: output) { _, kind in
                LampBookMediaFiles.Folders(
                    read: [folder], install: folder, anchor: folder, kindOnly: [folder],
                    kind: LampModuleMedia.folderKind(kind)
                )
            }
            print("Embedded media in \(output.path)")
            print("  files: \(count.files), bytes: \(count.bytes)")
            if count.missing > 0 { print("  missing: \(count.missing) named but not in \(folder.path)") }
            if count.webAddresses > 0 { print("  web addresses: \(count.webAddresses), not carried") }
            if count.notCarried > 0 {
                print("  not carried: \(count.notCarried) empty, too large, or a name that clashes with another")
            }
            return true
        } catch {
            writeError("\(source.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }

    /// Lists the words of every full-text index of an SQLite database put
    /// together outside `build`, as the bundle is, for a search for part of a
    /// word, as `build` lists a module's.
    private static func searchWords(path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        do {
            let lists = try LampSearchWords.listWords(inDatabaseAt: url)
            print("Listed the words of \(url.path)")
            if lists.isEmpty { print("  no full-text indexes") }
            for list in lists { print("  \(list.index): \(list.words) words") }
            return true
        } catch {
            writeError("\(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }

    private static func writeError(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }

    private static func printUsage() {
        writeError("""
            Usage:
              lamp-module inspect <module.json> [module.json ...]
              lamp-module build <module.json> [output.lamp]
              lamp-module build-series <series.json> <volumes folder> [output.lamp]
              lamp-module verify <module.lamp>
              lamp-module embed-media <module.lamp> <media folder> <output.lamp>
              lamp-module search-words <database.sqlite>
              lamp-module import <bible file, folder or zip> <output folder> [--name NAME] [--abbreviation ABBR] [--language CODE] [--key UNLOCK-KEY] [--septuagint]
              lamp-module convert <bible file, folder or zip> <output.json> --id ID [--name NAME] [--abbreviation ABBR] [--language CODE] [--license TEXT] [--key UNLOCK-KEY] [--septuagint]
              lamp-module versify <from scheme> <to scheme> < lines of BBCCCVVV
              lamp-module parse < lines of "morphology-code<tab>strongs-key"
            """)
    }
}
