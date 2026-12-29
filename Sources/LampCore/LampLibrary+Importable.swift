import Foundation
import GRDB
import LampModuleKit

extension LampLibrary {
    /// A module an import would take, as far as it can tell before placing
    /// anything: the module it reads as, and what its media table carries.
    struct Importable {
        let module: LampInstalledModule
        let media: LampModuleMedia.Carried
    }

    private static let reservedCreationKeys = Set(
        (["notes", "writing", "devotionals", "bible-notes"] + LampPersonalModule.allCases.map(\.id))
            .map(LampBookMediaFiles.fileSystemKey)
    )

    /// New modules must leave the personal collections their names on disk.
    public nonisolated static func isReservedForModuleCreation(_ id: String) -> Bool {
        reservedCreationKeys.contains(LampBookMediaFiles.fileSystemKey(id))
    }

    /// A new ID must leave room for the notes picture folder's prefix in one filename.
    public nonisolated static func fitsModuleCreationLength(_ id: String) -> Bool {
        id.utf8.count <= 255 - "module-".utf8.count
    }

    /// Creation excludes installed IDs too. An install may replace an installed copy.
    nonisolated static func checkModuleID(_ id: String, heldKeys: Set<String>, creating kind: LampModuleKind? = nil) throws {
        // Bump LampSyncModuleRefusals.rules if ID checks change what sync refuses.
        guard LampModuleIdentifier.isValid(id) else { throw LampLibraryError.unsafeModuleIdentifier(id) }
        let key = LampBookMediaFiles.fileSystemKey(id)
        guard LampPersonalModule(rawValue: id) == nil, !heldKeys.contains(key) else {
            throw LampLibraryError.reservedModuleIdentifier(id)
        }
        guard let kind else { return }
        guard !isReservedForModuleCreation(id) else {
            throw LampLibraryError.reservedModuleIdentifier(id)
        }
        guard fitsModuleCreationLength(id) else {
            throw LampLibraryError.unsafeModuleIdentifier(id)
        }
        _ = try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(kind), moduleID: id)
    }

    /// The import's checks of an unpacked module, short of staging and
    /// placing, in its order: what it reads as (`inspectDatabase`, with its
    /// `quick_check` unless `verifyIntegrity` is false), an ID the library
    /// installs, the columns its readers need, its own rows and media (`LampModuleMedia`).
    /// The one home of those checks: an install asks them of what it is
    /// given, and an export of what it writes, so that Lamp never writes a
    /// file it would refuse. `fallbackID` names a module
    /// whose file does not, which only an import from a file has.
    nonisolated static func importable(
        databaseAt url: URL,
        fallbackID: String?,
        editableIDs: Set<String> = [],
        compressedByteCount: Int = 0,
        verifyIntegrity: Bool = true
    ) throws -> Importable {
        let module = try inspectDatabase(
            at: url, fallbackID: fallbackID, compressedByteCount: compressedByteCount,
            verifyIntegrity: verifyIntegrity
        )
        try checkModuleID(module.id, heldKeys: Set(editableIDs.map(LampBookMediaFiles.fileSystemKey)))
        try validateInstalledEntries(of: module, at: url)
        try LampPortableModuleInspector.validateOwnership(
            databaseURL: url,
            expectedID: module.id,
            kind: module.kind,
            verifyIntegrity: false // inspectDatabase has just run quick_check, or was asked not to.
        )
        let media = try LampModuleMedia.inspect(databaseAt: url, moduleID: module.id, kind: module.kind)
        return Importable(module: module, media: media)
    }

    /// The personal importer can fill gaps as it copies rows. An installed
    /// module is read and searched in place, and its filename changes when
    /// it is staged and again when it is stored.
    private nonisolated static func validateInstalledEntries(of module: LampInstalledModule, at url: URL) throws {
        // Bump LampSyncModuleRefusals.rules if schema checks change what sync refuses.
        let table: String
        let required: [String]
        // What the readers decode as a plain value, so never NULL.
        let filled: [String]
        switch module.kind {
        case .notes:
            // The notes compiler omits media_json when there is no media.
            table = "note_entries"
            required = [
                "id", "module_id", "verse_id", "book", "chapter", "verse", "title", "content",
                "verse_refs_json", "footnotes_json", "last_modified", "search_text"
            ]
            filled = ["id", "module_id", "verse_id", "content"]
        case .devotional:
            table = "devotional_entries"
            required = [
                "id", "module_id", "title", "subtitle", "author", "date", "tags", "category",
                "series_name", "series_order", "key_scriptures_json", "summary_json",
                "content_json", "footnotes_json", "created", "last_modified", "search_text"
            ]
            filled = ["id", "title", "content_json"]
        default:
            return
        }

        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        try queue.read { db in
            let tables = try LampModuleText.tableNames(in: db)
            let formatID = tables.contains("module_format")
                ? try String.fetchOne(db, sql: "SELECT module_id FROM module_format LIMIT 1") : nil
            let metadataID = tables.contains("module_meta")
                ? try String.fetchOne(db, sql: "SELECT id FROM module_meta LIMIT 1") : nil
            guard let id = formatID ?? metadataID, LampExactID.same(id, module.id) else {
                throw LampPortableModuleInspector.InspectionError.missingIdentity
            }
            let declared = try Row.fetchAll(db, sql: "PRAGMA table_xinfo(\(table))")
            let columns = Set(declared.filter { ($0["hidden"] as Int) == 0 }.map { $0["name"] as String })
            if let missing = required.first(where: { !columns.contains($0) }) {
                throw LampPortableModuleInspector.InspectionError.missingImportSchema("\(table).\(missing)")
            }
            // Search decodes rowid as a non-optional integer. A view can
            // return NULL, and even a generated column can shadow an alias.
            let isRowIDTable = try Int.fetchOne(db, sql: """
                SELECT 1 FROM pragma_table_list(?)
                WHERE schema = 'main' AND type = 'table' AND wr = 0
                """, arguments: [table]) != nil
            let aliases: Set<String> = ["rowid", "oid", "_rowid_"]
            guard isRowIDTable,
                  !declared.contains(where: { aliases.contains(($0["name"] as String).lowercased()) }) else {
                throw LampPortableModuleInspector.InspectionError.missingImportSchema("\(table).rowid")
            }
            if let empty = try filled.first(where: {
                try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(table) WHERE \($0) IS NULL)") == true
            }) {
                throw LampPortableModuleInspector.InspectionError.missingImportSchema("\(table).\(empty)")
            }
        }
    }
}
