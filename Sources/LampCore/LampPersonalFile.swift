import Foundation
import GRDB
import LampModuleKit

/// What every file the reader's own content travels in has in common.
///
/// Small, and worth having apart all the same: the way a value is spelled
/// is the contract between two apps. Two encoders that disagree about key
/// order or an escaped slash make each device decide the other's file is
/// new and upload its own in reply — a sync that never settles, from a
/// difference nobody would call a bug on either side.
public enum LampPersonalFile {
    /// The metadata table the personal collections use, written here so
    /// that its text — which `sqlite_master` keeps verbatim, and which is
    /// therefore part of the bytes — is the same whoever writes the file.
    public static let metaSchema = """
        CREATE TABLE module_meta (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
            author TEXT, version TEXT, is_editable INTEGER NOT NULL DEFAULT 1
        );
        """

    /// The collections keep their original DDL. Only a named editable module
    /// has a rename time, including a NULL for an undated name from a phone.
    static func archive(
        _ module: LampEditableModule, entrySchema: String, forBackup: Bool = false, entries: (Database) throws -> Void
    ) throws -> Data {
        let schema = """
            CREATE TABLE module_meta (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
                author TEXT, version TEXT, is_editable INTEGER NOT NULL DEFAULT 1,
                renamed_at INTEGER
            );
            \(entrySchema)
            """
        return try archive(kind: module.kind, moduleID: module.id, schema: schema) { db in
            try db.execute(sql: """
                INSERT INTO module_meta (id, name, description, author, version, is_editable, renamed_at)
                VALUES (?, ?, ?, ?, ?, 1, ?)
                """, arguments: [
                    module.id, module.name, module.description, module.author,
                    module.version ?? LampModuleCompiler.formatVersion, module.renamedAt
                ])
            // Sync supplies a missing version and dates creation locally.
            // A portable backup must reproduce both stored values exactly.
            if forBackup {
                try db.execute(sql: "ALTER TABLE module_meta ADD COLUMN created INTEGER")
                try db.execute(sql: "UPDATE module_meta SET created = ?, version = ?", arguments: [module.created, module.version])
            }
            try entries(db)
        }
    }

    /// The whole published file, compressed, from records alone.
    ///
    /// Core owns the container and not merely the rows, because the rows are
    /// not the only thing in the bytes: the journal mode, the `module_format`
    /// row, the text of every `CREATE`, what `ANALYZE` leaves in
    /// `sqlite_stat1`, `VACUUM`, and the zlib step all land in the file two
    /// devices are comparing. A second app that reproduced the rows and not
    /// those would publish a different file from the same notes, and the two
    /// would trade uploads for ever. ios-56 made this point about the first
    /// cut of the notes writer, which exposed the rows alone; it was right.
    ///
    /// `moduleID` is a parameter because the same records are published
    /// under different names: the reader's collection travels as `notes`
    /// while a local backup is `personal-notes`, and a notes module of the
    /// reader's own making travels under its own id. Writing the id in from
    /// the start is also what retires the rewrite-after-the-fact step, which
    /// decompressed the file, updated three tables and compressed it again.
    public static func archive(
        kind: LampModuleKind,
        moduleID: String,
        schema: String,
        fileManager: FileManager = .default,
        populate: (Database) throws -> Void
    ) throws -> Data {
        let databaseURL = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-personal-export-\(UUID().uuidString)")
            .appendingPathExtension("sqlite")
        defer {
            try? fileManager.removeItem(at: databaseURL)
            try? fileManager.removeItem(atPath: databaseURL.path + "-shm")
            try? fileManager.removeItem(atPath: databaseURL.path + "-wal")
        }

        var configuration = Configuration()
        configuration.label = "LampCore.PersonalModuleExport"
        let queue = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: """
                CREATE TABLE module_format (
                    format_version TEXT NOT NULL,
                    module_type TEXT NOT NULL,
                    module_id TEXT NOT NULL
                )
                """)
            try db.execute(
                sql: """
                    INSERT INTO module_format (format_version, module_type, module_id)
                    VALUES (?, ?, ?)
                    """,
                arguments: [LampModuleCompiler.formatVersion, kind.rawValue, moduleID]
            )
            try db.execute(sql: schema)
            try populate(db)
            try db.execute(sql: "ANALYZE")
            try db.execute(sql: "VACUUM")
        }
        let integrityResults = try queue.read { db in
            try String.fetchAll(db, sql: "PRAGMA quick_check")
        }
        guard integrityResults == ["ok"] else {
            throw LampLibraryError.integrityCheckFailed(integrityResults.joined(separator: "; "))
        }

        try queue.close()
        guard let compressed = try? LampPublishedSQLite.pack(databaseAt: databaseURL) else {
            throw LampLibraryError.invalidPersonalContent(
                "Lamp Bible could not create the portable archive."
            )
        }
        return compressed
    }

    /// The tables and columns this Lamp reads a personal file's notes or
    /// writings from, or writes: those it writes itself, a backup's date, and
    /// an earlier name.
    private static let known: [String: Set<String>]? = try? DatabaseQueue().write { db in
        try db.execute(sql: metaSchema + LampPersonalNotesFile.schema + LampPersonalWritingFile.schema)
        var known = ["module_format": Set(["format_version", "module_type", "module_id"])]
        for table in ["module_meta", "note_entries", "devotional_entries"] {
            known[table] = Set(try db.columns(in: table).map(\.name))
        }
        known["module_meta"]?.formUnion(["renamed_at", "created"])
        known["note_entries"]?.insert("verse_refs")
        return known
    }

    /// Whether taking a file of notes or writings in keeps all it says, asked
    /// before any of it is. Reading passes over some things without a word: a
    /// table or column of a later Lamp's, and the parts of a footnote, summary
    /// or passage it has no place for. So it does over every row of another
    /// kind of file than `isOfNotes` says this is. An item with no save time is
    /// stored as saved now, which beats any real one, and so is a note with
    /// zero. A note on no verse is left out, once others of its file are in.
    /// And a writing with no ID is another writing each time.
    ///
    /// The ids no Lamp shows (`related_ids`, `series_id` and the like) aren't
    /// asked about. No library keeps them.
    static func isKeptWhole(
        _ archive: URL, isOfNotes: Bool, fileManager: FileManager = .default
    ) throws -> Bool {
        guard let known else { return false }
        return try LampLibrary.readStudyDatabase(at: archive, fileManager: fileManager) { db, _ in
            let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
            for table in tables {
                guard let columns = known[table], try db.columns(in: table).allSatisfy({ columns.contains($0.name) })
                else { return false }
            }
            if tables.contains("module_format") {
                guard try String.fetchAll(db, sql: "SELECT format_version FROM module_format")
                    .allSatisfy({ $0 == LampModuleCompiler.formatVersion }) else { return false }
            }
            for table in ["note_entries", "devotional_entries"] where tables.contains(table) {
                let rows = try Row.fetchCursor(db, sql: "SELECT * FROM \(table)")
                while let row = try rows.next() {
                    guard isOfNotes == (table == "note_entries"),
                          isOfNotes ? noteIsKeptWhole(row) : writingIsKeptWhole(row) else { return false }
                }
            }
            return true
        }
    }

    private static func text(_ row: Row, _ column: String) -> String? {
        row.hasColumn(column) ? String.fromDatabaseValue(row[column]) : nil
    }

    private static func savedAt(_ row: Row) -> Int64? {
        row.hasColumn("last_modified") ? Int64.fromDatabaseValue(row["last_modified"]) : nil
    }

    private static func noteIsKeptWhole(_ row: Row) -> Bool {
        let references = text(row, row.hasColumn("verse_refs_json") ? "verse_refs_json" : "verse_refs")
        guard row.hasColumn("verse_id"), let verse = Int.fromDatabaseValue(row["verse_id"]),
              LampLibrary.importableReference(verse) != nil else { return false }
        return savedAt(row).map { $0 > 0 } == true && text(row, "content") != nil
            && saysTheSame(references, as: LampLibrary.noteReferences(fromJSON: references))
            && footnotesAreKept(text(row, "footnotes_json"))
    }

    private static func footnotesAreKept(_ json: String?) -> Bool {
        guard let all = words(json) else { return false }
        // One with nothing written in it is dropped, and was nothing.
        let written = (all as? [Any])?.filter { entry in
            (entry as? [String: Any]).map { !Set($0.keys).isSubset(of: ["id", "type", "kind"]) } ?? true
        } ?? all
        let kept = LampLibrary.verseFootnotes(from: json).map { footnote in
            ["id": footnote.id, "content": footnote.content].merging(footnote.kind.map { ["type": $0] } ?? [:]) { _, new in new }
        }
        return same(words(written), words(kept))
    }

    private static func writingIsKeptWhole(_ row: Row) -> Bool {
        guard savedAt(row) != nil, let id = text(row, "id"), !id.allSatisfy(\.isWhitespace), let title = text(row, "title"), let content = text(row, "content_json")
        else { return false }
        let summary = text(row, "summary_json"), footnotes = text(row, "footnotes_json")
        let scriptures = text(row, "key_scriptures_json")
        let writing = LampPersonalWritingFile.writing(from: .init(
            id: id, moduleID: "", title: title, keyScripturesJSON: scriptures, summaryJSON: summary, contentJSON: content,
            footnotesJSON: footnotes, created: 0
        ))
        // A body that only looks like JSON is read as the text in it.
        return (writing.contentJSON != nil || writing.content == content)
            && saysTheSame(summary, as: writing.summary) && saysTheSame(footnotes, as: writing.footnotes)
            && saysTheSame(scriptures, as: LampPersonalWritingFile.scriptureValues(writing.keyScriptures))
    }

    /// Whether what was read from a JSON column says all the column does.
    /// Space around a text, and a part left empty, say nothing.
    private static func saysTheSame(_ json: String?, as read: Any?) -> Bool {
        words(json).map { same($0, words(read ?? NSNull())) } ?? false
    }

    /// A JSON column's value without the parts that say nothing: an empty
    /// array where none does. Nil for a text that isn't JSON.
    private static func words(_ json: String?) -> Any? {
        guard let json, !json.allSatisfy(\.isWhitespace) else { return [Any]() }
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])).map(words(_:))
    }

    private static func words(_ value: Any) -> Any {
        func said(_ value: Any) -> Any? {
            switch value {
            case is NSNull: return nil
            case let text as String:
                let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            case let values as [Any]:
                let values = values.compactMap(said)
                return values.isEmpty ? nil : values
            case let object as [String: Any]:
                let object = object.compactMapValues(said)
                return object.isEmpty ? nil : object
            default: return value
            }
        }
        return said(value) ?? [Any]()
    }

    private static func same(_ one: Any, _ other: Any) -> Bool { NSArray(object: one).isEqual(to: [other]) }

    /// What a file's `search_text` holds, derived from the row rather than
    /// taken from whoever sent it.
    ///
    /// It is a **derived** column: each app rebuilds it for its own index
    /// on the way in, so what the sender put there is nobody's business but
    /// the file's. Taken from the sender it is the one column two apps can
    /// disagree about while holding identical content — which is enough to
    /// make each publish its own file in reply to the other for ever.
    ///
    /// It is not dead weight either. An installed module is searched
    /// through this column (`LampModuleSearch`), so a module one device
    /// publishes and another installs is findable only by what is written
    /// here. So: everything a reader would search for, joined, from the row.
    /// ios-56 asked for the rule; this is it.
    public static func searchText(_ parts: [String?]) -> String {
        parts
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// The words inside a JSON value, in the order they are written.
    ///
    /// For a column that holds structured text — a note's footnotes, a
    /// writing's summary — where what a reader searches for is the text and
    /// not the shape around it. A value that is not JSON at all is itself
    /// the text, which is what a writing's content column holds once it has
    /// been unwrapped to Markdown.
    public static func searchableText(in value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        guard let data = value.data(using: .utf8),
              let decoded = try? JSONSerialization.jsonObject(
                  with: data, options: [.fragmentsAllowed]
              )
        else { return value }
        var words: [String] = []
        func walk(_ item: Any) {
            switch item {
            case let text as String: words.append(text)
            case let list as [Any]: list.forEach(walk)
            case let object as [String: Any]:
                // Sorted, so one device's dictionary order cannot reach the
                // bytes: Swift seeds that per process.
                for key in object.keys.sorted() { walk(object[key] as Any) }
            default: break
            }
        }
        walk(decoded)
        let joined = words
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    /// JSON written the one way: keys sorted, slashes unescaped, a bare
    /// value allowed.
    public static func jsonFragment(_ value: Any?) throws -> String? {
        guard let value else { return nil }
        let data = try JSONSerialization.data(
            withJSONObject: value,
            options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self)
    }
}
