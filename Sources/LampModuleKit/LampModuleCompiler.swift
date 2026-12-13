#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import GRDB

public struct LampModuleCompiler: Sendable {
    public static let formatVersion = "1.0"
    public static let supportedKinds: Set<LampModuleKind> = [
        .translation,
        .dictionary,
        .commentary,
        .book,
        .devotional,
        .notes,
        .plan,
        .highlights,
        .quiz,
    ]

    public init() {}

    /// Creates a new compiled database with its format row and no module
    /// content. A commentary can be a single volume or a series. Notes use
    /// the schema for notes without embedded media.
    /// Fill the content tables, close the writer, then call `finishDatabase(at:)`.
    public func makeEmptyDatabase(
        kind: LampModuleKind, moduleID: String, at url: URL, asSeries: Bool = false
    ) throws {
        guard !moduleID.isEmpty else { throw ModuleCompilationError.missingValue(path: "/meta/id") }
        // GRDB binds text only up to the first NUL.
        guard !moduleID.utf8.contains(0) else {
            throw ModuleCompilationError.invalidValue(path: "/meta/id", expected: "a module ID without a NUL character")
        }
        guard !asSeries || kind == .commentary else {
            throw ModuleCompilationError.invalidValue(path: "asSeries", expected: "a commentary")
        }
        // Opening even a new database can make SQLite delete existing sidecars.
        for suffix in ["-journal", "-wal", "-shm"] {
            let path = url.path + suffix
            do {
                _ = try FileManager.default.attributesOfItem(atPath: path)
            } catch CocoaError.fileReadNoSuchFile {
                continue
            }
            throw ModuleCompilationError.invalidValue(path: path, expected: "an unused SQLite sidecar path")
        }
        try Data().write(to: url, options: .withoutOverwriting)
        do {
            let queue = try makeDatabaseQueue(at: url)
            try queue.write { db in
                switch kind {
                case .translation: try createTranslationSchema(in: db)
                case .dictionary: try createDictionarySchema(in: db)
                case .commentary where asSeries: try createSeriesSchema(in: db)
                case .commentary: try createCommentarySchema(in: db)
                case .book: try createBookSchema(in: db)
                case .devotional: try createDevotionalSchema(in: db)
                case .notes: try createNotesSchema(in: db, carryingMedia: false)
                case .plan: try createPlanSchema(in: db)
                case .highlights: try createHighlightsSchema(in: db)
                case .quiz: try createQuizSchema(in: db)
                }
                try createFormatMetadata(in: db, kind: kind, moduleID: moduleID)
            }
            // A compiled schema includes the word lists and SQLite's statistics tables.
            try optimize(queue)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Builds the search indexes and checks a database filled after
    /// `makeEmptyDatabase(kind:moduleID:at:asSeries:)`. Close it before finishing.
    public func finishDatabase(at url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        let queue = try makeDatabaseQueue(at: url)
        try queue.write { db in
            // Every compiled FTS5 index reads its content from a separate table.
            for index in try LampSearchWords.indexes(in: db) {
                let table = index.quotedDatabaseIdentifier
                try db.execute(sql: "INSERT INTO \(table)(\(table)) VALUES('rebuild')")
            }
        }
        try optimize(queue)
        try queue.close()
        try verifyDatabase(at: url)
    }

    public func compile(
        sourceURL: URL,
        destinationURL: URL? = nil
    ) throws -> ModuleCompilationResult {
        let scope = LampSecurityScope(sourceURL)
        defer { scope.end() }

        let data = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
        let root = try Self.root(of: data)
        let resolvedDestinationURL: URL
        if let destinationURL {
            resolvedDestinationURL = destinationURL
        } else {
            // Named by the id it declares, read as the inspection reads it,
            // and inspected once, in the compile: a whole inspection here
            // ran the schema pass and the builder twice. Found by Codex.
            let moduleID = ModuleJSONInspector().declaredID(of: root)
                ?? sourceURL.deletingPathExtension().lastPathComponent
            resolvedDestinationURL = sourceURL
                .deletingLastPathComponent()
                .appendingPathComponent(moduleID)
                .appendingPathExtension("lamp")
        }
        return try compile(
            root: root,
            sourceFilename: sourceURL.lastPathComponent,
            destinationURL: resolvedDestinationURL
        )
    }

    public func compile(
        data: Data,
        sourceFilename: String,
        destinationURL requestedDestinationURL: URL? = nil
    ) throws -> ModuleCompilationResult {
        try compile(root: Self.root(of: data), sourceFilename: sourceFilename, destinationURL: requestedDestinationURL)
    }

    private static func root(of data: Data) throws -> [String: Any] {
        let jsonValue: Any
        do {
            jsonValue = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ModuleInspectionError.invalidJSON(error.localizedDescription)
        }
        guard let root = jsonValue as? [String: Any] else {
            throw ModuleInspectionError.rootMustBeObject
        }
        return root
    }

    /// For module JSON built in memory, which needn't be written out and
    /// parsed back to be checked and compiled.
    func compile(
        root: [String: Any],
        sourceFilename: String,
        destinationURL requestedDestinationURL: URL? = nil
    ) throws -> ModuleCompilationResult {
        let inspection = ModuleJSONInspector().inspect(root: root, sourceFilename: sourceFilename)
        let errors = inspection.issues.filter { $0.severity == .error }
        guard errors.isEmpty else {
            throw ModuleCompilationError.validationFailed(inspection.issues)
        }
        guard let kind = inspection.kind else {
            throw ModuleCompilationError.validationFailed(inspection.issues)
        }
        guard Self.supportedKinds.contains(kind) else {
            throw ModuleCompilationError.unsupportedModuleType(kind)
        }

        let sourceStem = URL(fileURLWithPath: sourceFilename).deletingPathExtension().lastPathComponent
        let moduleID = inspection.metadata.id ?? sourceStem
        guard !moduleID.isEmpty else {
            throw ModuleCompilationError.missingValue(path: "/meta/id")
        }
        // Deliberately **not** refused here, though the Mac's installer will
        // refuse it (`LampLibrary.validateIdentifier`, the same
        // `LampModuleIdentifier` rule). Refusing at compile time was tried in
        // d08d007 and reverted: the iPhone compiles a JSON book through this
        // very call (`importBookJSONFromFile`), and a book whose ID holds a
        // character like "+" imports there today. Throwing took a module that
        // worked on one device and made it work on neither, which is the one
        // thing unifying the rule had to avoid.
        //
        // So an unsafe ID is a warning while authoring (`ModuleJSONInspector`)
        // and an error only where it actually cannot be stored. The gap that
        // leaves is real and worth knowing: a commentary volume declares no
        // ID and takes the source filename, which the inspector never sees,
        // so such a volume gets no warning at all and fails at Mac install.
        // Closing it needs the filename to reach the inspection, not a throw
        // here.

        let destinationURL = requestedDestinationURL
            ?? URL(fileURLWithPath: sourceFilename)
                .deletingLastPathComponent()
                .appendingPathComponent(moduleID)
                .appendingPathExtension("lamp")
        // What the module was warned about goes out with it, as a series'
        // does. Found by Codex.
        return try writeModule(
            kind: kind, moduleID: moduleID, destinationURL: destinationURL,
            warnings: inspection.issues.filter { $0.severity == .warning }
        ) { databaseURL in
            switch kind {
            case .translation:
                return try compileTranslation(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .dictionary:
                return try compileDictionary(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .commentary:
                return try compileCommentary(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .book:
                return try compileBook(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .devotional:
                return try compileDevotional(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .notes:
                return try compileNotes(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .plan:
                return try compilePlan(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .highlights:
                return try compileHighlights(root: root, databaseURL: databaseURL, moduleID: moduleID)
            case .quiz:
                return try compileQuiz(root: root, databaseURL: databaseURL, moduleID: moduleID)
            }
        }
    }

    /// Builds a module's database with `build`, then checks, compresses and
    /// writes it to `destinationURL`, which must be named for `moduleID`.
    func writeModule(
        kind: LampModuleKind,
        moduleID: String,
        destinationURL: URL,
        warnings: @autoclosure () -> [ModuleValidationIssue] = [],
        build: (URL) throws -> [String: Int]
    ) throws -> ModuleCompilationResult {
        try validateOutputURL(destinationURL, moduleID: moduleID)

        let fileManager = FileManager.default
        let outputDirectory = destinationURL.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: outputDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ModuleCompilationError.outputDirectoryMissing(outputDirectory.path)
        }

        let temporaryDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-module-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: temporaryDirectory) }

        let databaseURL = temporaryDirectory.appendingPathComponent("module.sqlite")
        let tableCounts: [String: Int]
        do {
            tableCounts = try build(databaseURL)
        } catch let error as ModuleCompilationError {
            throw error
        } catch {
            throw ModuleCompilationError.databaseCreationFailed(error.localizedDescription)
        }

        try verifyDatabase(at: databaseURL)
        // What the library would refuse to install is never written.
        let uncompressedByteCount = try Self.byteCount(of: databaseURL)
        guard Int64(uncompressedByteCount) <= LampZlib.largestModule else {
            throw ModuleCompilationError.moduleTooLarge(byteCount: uncompressedByteCount)
        }

        let destinationScope = LampSecurityScope(destinationURL)
        defer { destinationScope.end() }
        // Packed from file to file beside the destination, on its volume, and
        // checked by the digest of a streamed unpack, so neither the database
        // nor the module is ever in memory. Then put in place in one rename,
        // as an atomic write puts it: a reader never meets a module half
        // written, wherever the destination is. Its name is short whatever
        // the module's is: an ID has no length limit but the file system's.
        let partialURL = outputDirectory.appendingPathComponent(".lamp-compile-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: partialURL) }
        guard (try? LampPublishedSQLite.pack(fileAt: databaseURL, to: partialURL)) != nil else {
            throw ModuleCompilationError.compressionFailed
        }
        let compressedByteCount = try Self.byteCount(of: partialURL)
        let digest = try LampSyncContentRevision.digest(forFileAt: partialURL)
        guard rename(partialURL.path, destinationURL.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: destinationURL.path,
                NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO),
            ])
        }

        return ModuleCompilationResult(
            outputURL: destinationURL,
            moduleID: moduleID,
            kind: kind,
            formatVersion: Self.formatVersion,
            tableCounts: tableCounts,
            uncompressedByteCount: uncompressedByteCount,
            compressedByteCount: compressedByteCount,
            sha256: digest,
            warnings: warnings()
        )
    }

    func makeDatabaseQueue(at url: URL) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.label = "LampModuleKit.Compiler"
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        return queue
    }

    func createFormatMetadata(
        in db: Database,
        kind: LampModuleKind,
        moduleID: String
    ) throws {
        try db.execute(sql: """
            CREATE TABLE module_format (
                format_version TEXT NOT NULL,
                module_type TEXT NOT NULL,
                module_id TEXT NOT NULL
            )
            """)
        try db.execute(
            sql: "INSERT INTO module_format (format_version, module_type, module_id) VALUES (?, ?, ?)",
            arguments: [Self.formatVersion, kind.rawValue, moduleID]
        )
    }

    func optimize(_ queue: DatabaseQueue) throws {
        // Each index's words, for a search for part of a word, once nothing
        // more is written to it.
        try queue.write(LampSearchWords.rebuildAll)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "ANALYZE")
            try db.execute(sql: "VACUUM")
        }
    }

    private func validateOutputURL(_ url: URL, moduleID: String) throws {
        guard url.pathExtension.lowercased() == "lamp" else {
            throw ModuleCompilationError.invalidOutputExtension
        }
        let actualName = url.deletingPathExtension().lastPathComponent
        guard actualName == moduleID else {
            throw ModuleCompilationError.outputNameMismatch(expected: moduleID, actual: actualName)
        }
    }

    private func verifyDatabase(at url: URL) throws {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        try queue.read { db in
            let quickCheck = try String.fetchAll(db, sql: "PRAGMA quick_check")
            guard quickCheck == ["ok"] else {
                throw ModuleCompilationError.integrityCheckFailed(quickCheck.joined(separator: "; "))
            }
            let foreignKeyFailures = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            guard foreignKeyFailures.isEmpty else {
                throw ModuleCompilationError.integrityCheckFailed("Foreign-key check returned \(foreignKeyFailures.count) row(s).")
            }
        }
    }

    private static func byteCount(of url: URL) throws -> Int {
        try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
    }
}
