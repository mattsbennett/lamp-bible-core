import Foundation
import LampModuleKit

/// A verse editor or a chapter editor can still save pictures before a row exists.
public struct LampSyncOpenNotes: Sendable {
    public let verses: Set<Int>
    public let chapters: Set<Int>

    /// A chapter key is the verse reference divided by 1,000.
    public init(verses: Set<Int> = [], chapters: Set<Int> = []) {
        self.verses = verses
        self.chapters = chapters
    }

    public func holds(_ reference: Int) -> Bool {
        verses.contains(reference) || chapters.contains(reference / 1_000)
    }
}

enum LampSyncNotePictures {
    static func verse(of path: String) -> Int? {
        guard path.hasPrefix(LampSyncFolderLayout.noteMediaDirectory + "/"),
              case .noteMedia(let verse) = LampSyncLocalDeletion.target(of: path) else { return nil }
        return verse
    }

    static func deletedVerses(in ledger: LampPersonalDeletionLedger) -> [Int: Int64] {
        var result: [Int: Int64] = [:]
        let module = LampPersonalModule.notes.id
        let prefix = module + ":"
        for (key, entry) in ledger.entries(of: .note) {
            // A stray ID or a module key cannot speak for this verse's folder.
            guard entry.isDeleted(itemModified: nil), key.hasPrefix(prefix),
                  let verse = Int(key.dropFirst(prefix.count)), verse >= 0,
                  LampExactID.same(key, LampLibrary.noteID(moduleID: module, reference: verse)) else { continue }
            result[verse] = entry.deletedAt
        }
        return result
    }
}
