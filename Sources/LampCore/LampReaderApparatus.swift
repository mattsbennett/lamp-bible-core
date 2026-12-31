import Foundation
import LampModuleKit

/// A module's installed file as it stands: what tells one install from the
/// next over the same id. Installing replaces the file, so its size,
/// modification time or file number changes, where the module's id, name and
/// metadata may not.
public struct LampModuleRevision: Hashable, Sendable {
    public let size: UInt64
    public let modified: Date
    public let fileNumber: UInt64

    public init(size: UInt64, modified: Date, fileNumber: UInt64) {
        self.size = size
        self.modified = modified
        self.fileNumber = fileNumber
    }

    /// The file at `url` as it stands now, read by `stat` rather than from a
    /// URL's cached resource values; nil where it cannot be read.
    public init?(fileAt url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        self.init(
            size: (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
            modified: modified,
            fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        )
    }
}

/// The apparatus the reader holds for the passage it draws, and the
/// translation it was read in. Drawn only over text in that translation: on
/// a switch the reader's selected translation changes before its chapter
/// does, and a read finishing between the two would put the new
/// translation's markers on the old text (found by Codex).
///
/// Held, too, with the revision of the translation's file it was read from
/// (`LampModuleRevision`, nil for one with no file of its own; the client
/// reads it, as the Mac does by `stat`): a
/// translation replaced under the same id is another edition, its markers
/// in other places and its cross-references naming other passages, and
/// the chapter on screen is redrawn from it while its key is unchanged
/// (found by Codex).
///
/// And held with the text of each verse it was read beside, in the same
/// read: drawn only over a verse whose drawn text is that text. A chapter
/// on screen can be an older edition's than the apparatus — a plan
/// reading's copy, or a reload not yet in — and its markers would stand by
/// the wrong words, or past the text (found by Codex).
public struct LampReaderHeldApparatus: Equatable, Sendable {
    public var translationID: String?
    public var revision: LampModuleRevision?
    public var verses: [Int: LampVerseApparatus]
    /// Each held verse's text, as read with its apparatus.
    public var texts: [Int: String]

    public init(
        translationID: String? = nil, revision: LampModuleRevision? = nil,
        verses: [Int: LampVerseApparatus] = [:], texts: [Int: String] = [:]
    ) {
        self.translationID = translationID
        self.revision = revision
        self.verses = verses
        self.texts = texts
    }

    /// `verse`'s apparatus where the verse drawn is in `translationID` at
    /// `revision`, the edition it was read from, and reads `text`, the text
    /// it was read beside; nil otherwise.
    public func apparatus(
        for verse: LampVerse, in translationID: String?, revision: LampModuleRevision?
    ) -> LampVerseApparatus? {
        // Byte for byte: a marker's offset counts code points, and Swift
        // takes a composed and a decomposed accent for one text; so with an
        // id, where two spelled apart are two translations.
        guard let translationID, let held = self.translationID,
              translationID.utf8.elementsEqual(held.utf8), revision == self.revision,
              let text = texts[verse.id], text.utf8.elementsEqual(verse.text.utf8) else { return nil }
        return verses[verse.id]
    }

    /// What a read is for: the chapters drawn, in the translation they are
    /// drawn in, at its revision. Not the selected translation, which on a
    /// switch changes before the chapter does (found by Codex).
    public static func key(for chapters: [LampChapter], revision: LampModuleRevision?) -> String {
        let edition = revision.map { "\($0.size).\($0.modified.timeIntervalSinceReferenceDate).\($0.fileNumber)" } ?? "-"
        // The id by its bytes, so two spelled apart are two reads.
        return chapters.map {
            "\($0.translationID.utf8.map { String($0, radix: 16) }.joined(separator: ".")):\($0.book.id).\($0.number)"
        }.joined(separator: ",") + "@" + edition
    }

    /// The same held apparatus, byte for byte where `apparatus(for:in:revision:)`
    /// is: its translation's id and the text each verse was read beside.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        func same(_ a: String?, _ b: String?) -> Bool {
            switch (a, b) {
            case (nil, nil): true
            case let (a?, b?): a.utf8.elementsEqual(b.utf8)
            default: false
            }
        }
        return same(lhs.translationID, rhs.translationID) && lhs.revision == rhs.revision
            && lhs.verses == rhs.verses
            && lhs.texts.count == rhs.texts.count
            && lhs.texts.allSatisfy { same($0.value, rhs.texts[$0.key]) }
    }
}

/// What a translation prints beside the verses on screen: each verse's
/// footnotes, where their markers stand, and its cross-references, read a
/// chapter at a time (`LampLibrary.chapterApparatus`).
///
/// One read a chapter, not one a verse: a chapter of Genesis asked the
/// library once per footnoted verse, and a verse with only
/// cross-references, which advertises no footnotes, was never asked at all.
/// Core gives a note no mark names a mark at the verse's end; that mark is
/// kept as given.
public enum LampReaderApparatusLoader {
    /// A chapter by book and number.
    public struct Chapter: Hashable, Sendable {
        public let book: Int
        public let number: Int

        public init(book: Int, number: Int) {
            self.book = book
            self.number = number
        }
    }

    /// The apparatus of every verse in `chapters` that has any, by verse
    /// reference, each chapter read once by `read` however often it is
    /// named. A chapter that fails to read has none, as a verse that failed
    /// to read had none before; cancellation is thrown.
    public static func apparatus(
        in chapters: [Chapter],
        read: (Chapter) async throws -> [LampVerseApparatus]
    ) async throws -> [Int: LampVerseApparatus] {
        try Task.checkCancellation()
        var seen: Set<Chapter> = []
        var result: [Int: LampVerseApparatus] = [:]
        for chapter in chapters where seen.insert(chapter).inserted {
            try Task.checkCancellation()
            let notes: [LampVerseApparatus]?
            do {
                notes = try await read(chapter)
            } catch is CancellationError {
                // A read given up is the caller's to hear, never a chapter
                // with no notes.
                throw CancellationError()
            } catch {
                notes = nil
            }
            try Task.checkCancellation()
            for verse in notes ?? [] where !verse.isEmpty {
                result[verse.reference] = verse
            }
        }
        return result
    }

    /// What the passage `chapters` prints beside it, read in the translation
    /// its chapters are drawn in (they share one), for the reader to hold.
    public static func apparatus(
        of chapters: [LampChapter], revision: LampModuleRevision?, library: LampLibrary
    ) async throws -> LampReaderHeldApparatus {
        try Task.checkCancellation()
        guard let translationID = chapters.first?.translationID else { return LampReaderHeldApparatus() }
        let places = chapters.filter { $0.translationID.utf8.elementsEqual(translationID.utf8) }.map { Chapter(book: $0.book.id, number: $0.number) }
        let verses = try await apparatus(in: places, translationID: translationID, library: library)
        // The text each was read beside, read now from the same file.
        var texts: [Int: String] = [:]
        for place in Set(places) {
            try Task.checkCancellation()
            let chapter: LampChapter?
            do {
                chapter = try await library.chapter(
                    moduleID: translationID, bookNumber: place.book, chapterNumber: place.number
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                chapter = nil
            }
            guard let chapter else { continue }
            for verse in chapter.verses where verses[verse.id] != nil { texts[verse.id] = verse.text }
        }
        try Task.checkCancellation()
        return LampReaderHeldApparatus(translationID: translationID, revision: revision, verses: verses, texts: texts)
    }

    /// The same, from `library`, in `translationID`.
    public static func apparatus(
        in chapters: [Chapter], translationID: String, library: LampLibrary
    ) async throws -> [Int: LampVerseApparatus] {
        try await apparatus(in: chapters) { chapter in
            try await library.chapterApparatus(
                moduleID: translationID, bookNumber: chapter.book, chapterNumber: chapter.number
            )
        }
    }
}
