import GRDB
import LampModuleKit

extension LampDictionaryReader {
    public struct LinkDestination: Sendable {
        public let entry: LampDictionaryResult
        /// The bounded payload preserves annotated senses for native entry renderers.
        public let sensesJSON: String?
        public let article: LampDictionaryArticle?
        public let anchor: LampBlockAnchor?
    }

    /// Resolve the entry and its article in the same read. A link whose
    /// anchor has gone still opens the entry at its top.
    /// `resolve` reads `id`, `transliteration` and `pronunciation` from
    /// `dictionary_entries`, columns every dictionary producer wrote.
    /// A link to an entry resolves even if the dictionary has no article tables.
    public static func resolve(
        _ link: LampApplicationLink, in db: Database, module: Module
    ) throws -> LinkDestination? {
        guard case let .dictionaryEntry(moduleID, key, anchor) = link,
              validID(moduleID), LampExactID(moduleID) == LampExactID(module.id),
              validID(key), module.accepts(key) else { return nil }
        let columns = try LampModuleText.columnNames(in: db, table: "dictionary_entries")
        guard columns.isSuperset(of: [
            "id", "module_id", "key", "lemma", "transliteration", "pronunciation", "senses_json"
        ]) else { return nil }
        let filter = """
            (id IS NULL OR typeof(id) = 'integer' OR \(text("id")))
            AND \(text("lemma"))
            AND (transliteration IS NULL OR \(text("transliteration")))
            AND (pronunciation IS NULL OR \(text("pronunciation")))
            AND (senses_json IS NULL OR \(text("senses_json", bytes: jsonBytes)))
            """
        guard let storedKey = try storedKey(in: db, module: module, key: key, table: "dictionary_entries"),
              let row = try Row.fetchOne(db, sql: """
                SELECT id, lemma, transliteration, pronunciation, senses_json FROM dictionary_entries
                WHERE \(address) AND key COLLATE BINARY = ? AND \(filter) LIMIT 1
                """, arguments: [module.id, storedKey]) else { return nil }

        let id: DatabaseValue = row["id"]
        let entry = LampDictionaryResult(
            entryID: String.fromDatabaseValue(id) ?? Int64.fromDatabaseValue(id).map(String.init)
                ?? "\(module.id):\(storedKey)",
            moduleID: module.id, moduleName: module.name, key: storedKey, lemma: row["lemma"],
            transliteration: row["transliteration"], pronunciation: row["pronunciation"],
            senses: LampDictionarySense.senses(fromJSON: row["senses_json"])
        )
        let body = try article(in: db, module: module, key: storedKey, exact: true)
        let place: LampBlockAnchor?
        if let body, let anchor, anchor.utf8.count <= metadataBytes {
            place = LampBlockAnchor.find(anchor, in: body.blocks)
        } else {
            place = nil
        }
        return LinkDestination(entry: entry, sensesJSON: row["senses_json"], article: body, anchor: place)
    }
}
