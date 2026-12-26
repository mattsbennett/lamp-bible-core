import Foundation
import LampModuleKit

/// The pictures and recordings of a rescued writing, copied to its new ID so
/// that the documents moving there can name the copies.
///
/// A document can name a file that nothing in the writing's own text or media
/// list does, so the whole folder is copied. An earlier version of a document
/// can name one too, and is copied on its own.
///
/// **A document never waits for a file.** One that can't be copied yet, or
/// whose name something else has, is given its spare name (`spareName`), which
/// nothing but this gives a file. The document goes with a link to that, and
/// shows nothing there until a later attempt can copy the file. So a link
/// never comes to show a different one, whatever turns up under the first name
/// meanwhile. The later attempt knows the name was given by finding it in the
/// writing's documents, or the file under it.
///
/// Only a name that is exactly a file's is changed. Around it are the writer's
/// own words, and where it ends can't be told from the text alone.
///
/// The links in a moved document therefore come out the same for every
/// attempt. The original stays until its copy is in place, so an attempt cut
/// short is recognized by its bytes.
final class LampMovedWritingMedia {
    let old: String
    let new: String
    private let files: LampRescueFiles
    /// Nil where the two IDs share one folder, or the old one can have none.
    private let folder: URL?
    /// Every name the old folder held, whether or not it could be copied.
    private var seen: Set<LampExactID> = []
    /// By exact name, since some disks hold `Map.png` beside `map.png`.
    private var copies: [LampExactID: Copy] = [:]
    /// The first file of each folded name, for a link that spells it otherwise.
    private var folded: [String: LampExactID] = [:]
    /// Files whose folded name another has too.
    private var colliding: Set<LampExactID> = []
    /// The old folder couldn't be listed, so any file could be missing.
    private var isUnread = false
    /// This attempt gave the new writing a file it didn't have.
    private(set) var hasPlaced = false
    private let documents: () -> [Data]
    /// What could be a spare name, without its extension, in those documents.
    private lazy var sparesNamed = Set(documents().flatMap(Self.hexRuns))

    private struct Copy {
        enum State { case proved, alike, missing }
        let file: String
        /// Its name in the new folder.
        var name: String
        var state: State
    }

    /// Whether everything the old folder held has a copy.
    var isComplete: Bool { !isUnread && copies.values.allSatisfy { $0.state != .missing } }

    /// `documents` reads those already beside the new writing.
    init(from old: String, to new: String, using files: LampRescueFiles, documents: @escaping () -> [Data]) {
        (self.old, self.new, self.files, self.documents) = (old, new, files, documents)
        folder = Self.key(old) == Self.key(new) ? nil
            : LampPortableDevotionalMedia.folderURL(rootURL: files.root, scope: .devotional, ownerID: old)
        guard let folder else { return }
        guard LampSyncLocalWork.isReachedWithoutALink(folder, from: files.root, fileManager: .default),
              let names = Self.names(in: folder)
        else {
            isUnread = true
            return
        }
        seen = names
        colliding = Set(Dictionary(grouping: names) { Self.key($0.string) }.values.filter { $0.count > 1 }.joined())
        for name in names.sorted() {
            guard let copy = copy(name.string) else { continue }
            copies[name] = copy
            if folded[Self.key(name.string)] == nil { folded[Self.key(name.string)] = name }
        }
    }

    /// Nil for what isn't a file.
    private func copy(_ file: String) -> Copy? {
        if !isSpareGiven(for: file) {
            switch place(file, as: file) {
            case .placed, .same: return Copy(file: file, name: file, state: .proved)
            case .alike: return Copy(file: file, name: file, state: .alike)
            case .notAFile: return nil
            case .taken: break
            case .failed: return Copy(file: file, name: spareName(for: file), state: .missing)
            }
        }
        return copyToSpare(file)
    }

    private func place(_ file: String, as name: String) -> LampRescueFiles.Copied {
        let copied = files.copy(file, from: old, to: new, as: name)
        if copied == .placed { hasPlaced = true }
        return copied
    }

    private func copyToSpare(_ file: String) -> Copy? {
        let name = spareName(for: file)
        switch place(file, as: name) {
        case .placed, .same: return Copy(file: file, name: name, state: .proved)
        case .alike: return Copy(file: file, name: name, state: .alike)
        case .notAFile: return nil
        case .taken, .failed: return Copy(file: file, name: name, state: .missing)
        }
    }

    /// The other name a file can have in the new folder. From what it is
    /// called and not from its bytes, which may not be readable.
    static func spareName(for file: String, from old: String, exactly: Bool = false) -> String {
        let key = exactly ? file : Self.key(file)
        let suffix = (key as NSString).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let digest = LampSyncContentRevision.digest(for: Data("\(Self.key(old))\n\(exactly ? "exactly\n" : "")\(key)".utf8))
        return String(digest.prefix(spareLength)) + (suffix.isEmpty ? "" : ".\(suffix)")
    }

    private static let spareLength = 32

    /// Two files whose names only some disks tell apart have one each.
    private func spareName(for file: String) -> String {
        Self.spareName(for: file, from: old, exactly: colliding.contains(LampExactID(file)))
    }

    private func isSpareGiven(for file: String) -> Bool {
        let name = spareName(for: file)
        return sparesNamed.contains(String(name.prefix(Self.spareLength))) || files.holds(name, of: new)
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
    }

    private static func hexRuns(in document: Data) -> [String] {
        document.split { !isHex($0) }.filter { $0.count == spareLength }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// Reads a copy that only looks like its original, before anything rests
    /// on it. One that is another file after all leaves the original its spare
    /// name.
    private func prove(_ id: LampExactID) {
        guard let copy = copies[id], copy.state == .alike else { return }
        let spare = spareName(for: copy.file)
        switch files.isCopied(copy.file, from: old, to: new, as: copy.name) {
        case true: copies[id]?.state = .proved
        case false where copy.name != spare: copies[id] = copyToSpare(copy.file)
        default: copies[id] = Copy(file: copy.file, name: spare, state: .missing)
        }
    }

    /// Reads now whatever a link's answer could still wait for, so that no
    /// later one does.
    func settle() {
        // One that is another file after all is given a spare name, and the
        // copy under that can need reading too.
        for _ in 0..<2 { for id in copies.keys.sorted() { prove(id) } }
        _ = sparesNamed
    }

    /// Call when nothing else keeps the old folder. Reads nothing while a file
    /// has no copy, since the folder stays then.
    func proveCopies() {
        guard isComplete, let folder, FileManager.default.isDeletableFile(atPath: folder.path) else { return }
        for id in copies.keys.sorted() where isComplete { prove(id) }
    }

    /// Whether the old folder can go: each file it holds has been placed by
    /// this attempt or read beside its copy, and nothing has been added since.
    func canClear() -> Bool {
        guard !isUnread, copies.values.allSatisfy({ $0.state == .proved }) else { return false }
        guard let folder else { return true }
        return Self.names(in: folder)?.isSubset(of: seen) == true
    }

    /// Finder's own file is nobody's picture. Nil when the folder can't be read.
    private static func names(in folder: URL) -> Set<LampExactID>? {
        do {
            return Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).map(LampExactID.init))
                .subtracting([LampExactID(".DS_Store")])
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return []
        } catch { return nil }
    }

    private static func key(_ name: String) -> String { LampBookMediaFiles.fileSystemKey(name) }

    // MARK: Links

    /// A document as it is to stand under the new writing.
    struct Document {
        let data: Data
        /// Nil where no link changed.
        let change: TextChange?
    }

    /// The document with its links to the old folder naming the new one.
    ///
    /// Read as bytes, so one that isn't UTF-8 keeps every other byte. A link
    /// to any other writing's folder stays as it is. A link to a file that
    /// isn't there is still changed: it named this writing's folder.
    func document(_ data: Data) -> Document {
        let edits = edits(in: data)
        guard !edits.isEmpty else { return Document(data: data, change: nil) }
        let result = Self.applying(edits, to: data)
        return Document(data: result, change: TextChange(from: data, to: result, edits: edits, media: self))
    }

    /// Some of a document's words, as an editor holds them or as kept beside
    /// its marks.
    func relinked(_ text: String) -> String {
        let data = Data(text.utf8)
        let edits = edits(in: data)
        guard !edits.isEmpty else { return text }
        return String(decoding: Self.applying(edits, to: data), as: UTF8.self)
    }

    fileprivate typealias Edit = (range: Range<Int>, bytes: Data)

    private static func applying(_ edits: [Edit], to data: Data) -> Data {
        var result = Data()
        var at = 0
        for edit in edits {
            result += data[at..<edit.range.lowerBound] + edit.bytes
            at = edit.range.upperBound
        }
        return result + data[at...]
    }

    private enum Found {
        case kept
        case spare(String)
    }

    /// What a link that names `file` is to name now. Nil where that is no
    /// file's name, as when it runs on into the words after the link.
    private func find(_ file: String) -> Found? {
        guard !file.isEmpty, file != ".", file != "..", !file.contains(where: { $0 == "/" || $0 == "\0" }) else { return nil }
        if let id = copies[LampExactID(file)].map({ LampExactID($0.file) }) ?? folded[Self.key(file)] {
            prove(id)
            guard let copy = copies[id] else { return .kept }
            return copy.name == copy.file ? .kept : .spare(copy.name)
        }
        // The spare name may have been given when the file was still there.
        if isSpareGiven(for: file) { return .spare(spareName(for: file)) }
        guard isUnread, let folder else { return nil }
        // A folder that can't be listed can still have it. One that can't be
        // looked in can't say so, but what has the name in the new folder
        // must not be shown for it.
        guard (try? LampFileIdentity(regularFileAt: folder.appendingPathComponent(file))) != nil
            || files.holds(file, of: new) else { return nil }
        // One from an earlier move of this writing's is already its file's alone.
        let stem = (file as NSString).deletingPathExtension
        return stem.utf8.count == Self.spareLength && stem.utf8.allSatisfy(Self.isHex) ? .kept : .spare(spareName(for: file))
    }

    /// Where the name that begins at `start` can end, likeliest first. The
    /// editor reads up to the first closing bracket. A link with a title, one
    /// in HTML and one in running text go on past the name, and a name can
    /// hold brackets, quotes and spaces itself: so then every place on the
    /// line where one could end, the longest first.
    private static func ends(from start: Int, in data: Data) -> [Int] {
        // Longer than any file's name with each byte escaped.
        let limit = min(data.endIndex, start + 1_024)
        var ends: [Int] = []
        var bracket: Int?
        var at = start
        while at < limit, data[at] != UInt8(ascii: "\n") {
            let byte = data[at]
            if byte == UInt8(ascii: ")"), bracket == nil { bracket = at }
            if byte <= 0x20 || [UInt8(ascii: ")"), UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "<"), UInt8(ascii: ">")].contains(byte) {
                ends.append(at)
            }
            at += 1
        }
        if at == data.endIndex || at < limit { ends.append(at) }
        return (bracket.map { [$0] } ?? []) + ends.reversed()
    }

    private func edits(in document: Data) -> [Edit] {
        // A slice's indices need not start at zero.
        let data = Data(document)
        let owner = Self.key(old)
        var edits: [Edit] = []

        func text(_ range: Range<Int>) -> String {
            let text = String(decoding: data[range], as: UTF8.self)
            return text.removingPercentEncoding ?? text
        }
        func rename(from start: Int) {
            for end in Self.ends(from: start, in: data) {
                guard let found = find(text(start..<end)) else { continue }
                if case .spare(let name) = found { edits.append((start..<end, Data(name.utf8))) }
                return
            }
        }
        func each(_ prefix: String, _ body: (Int) -> Void) {
            var at = 0
            while let found = data.range(of: Data(prefix.utf8), in: at..<data.endIndex) {
                body(found.upperBound)
                at = found.upperBound
            }
        }

        each("lamp-media://") { start in
            guard let end = data[start...].firstIndex(where: {
                $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: ")") || $0 <= 0x20
            }), data[end] == UInt8(ascii: "/"), Self.key(text(start..<end)) == owner else { return }
            edits.append((start..<end, Data(new.utf8)))
            rename(from: end + 1)
        }
        // One that names no writing is read in the folder of the writing the
        // document is beside.
        for prefix in ["](media/", "](<media/"] { each(prefix) { rename(from: $0) } }
        return edits.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    // MARK: Marks

    /// A document's words before and after its links changed, and where each
    /// place in the one is in the other.
    struct TextChange {
        let old: NSString
        let new: NSString
        fileprivate let media: LampMovedWritingMedia
        private var edits: [(old: NSRange, new: NSRange)] = []

        fileprivate init(from old: Data, to new: Data, edits: [Edit], media: LampMovedWritingMedia) {
            self.old = LampTextSearch.native(String(decoding: old, as: UTF8.self))
            self.new = LampTextSearch.native(String(decoding: new, as: UTF8.self))
            self.media = media
            var at = 0, before = 0, after = 0
            func length(_ data: Data) -> Int { String(decoding: data, as: UTF8.self).utf16.count }
            for edit in edits {
                let same = length(old[at..<edit.range.lowerBound])
                let from = NSRange(location: before + same, length: length(old[edit.range]))
                let to = NSRange(location: after + same, length: length(edit.bytes))
                self.edits.append((from, to))
                (at, before, after) = (edit.range.upperBound, NSMaxRange(from), NSMaxRange(to))
            }
        }

        /// A range that begins or ends inside what changed takes all of it.
        func place(_ range: NSRange) -> NSRange {
            func moved(_ offset: Int, isEnd: Bool) -> Int {
                var shift = 0
                for edit in edits where offset > edit.old.location {
                    if offset < NSMaxRange(edit.old) { return isEnd ? NSMaxRange(edit.new) : edit.new.location }
                    shift = NSMaxRange(edit.new) - NSMaxRange(edit.old)
                }
                return offset + shift
            }
            let start = moved(range.location, isEnd: false)
            guard range.length > 0 else { return NSRange(location: start, length: 0) }
            return NSRange(location: start, length: moved(NSMaxRange(range), isEnd: true) - start)
        }

        func relinked(_ text: String) -> String { media.relinked(text) }
    }
}

extension LampWritingReview {
    /// The record for the same document with its links changed. Nobody wrote
    /// anything, so each mark covers what it covered, can still be put back,
    /// and keeps its version.
    func relinked(_ change: LampMovedWritingMedia.TextChange) -> LampWritingReview {
        let text = change.old as String
        let here = Self.digest(of: text), there = Self.digest(of: change.new as String)
        let search = LampTextSearch(change.old)
        func moved(_ piece: Piece) -> Piece {
            let found = piece.anchoredIn == here ? Self.exact(piece, in: change.old) : Self.find(piece, in: search)
            if let found { return Self.piece(change.place(found), in: change.new, anchoredIn: there) }
            return Piece(text: change.relinked(piece.text), before: change.relinked(piece.before),
                         after: change.relinked(piece.after), hint: piece.hint, anchoredIn: piece.anchoredIn)
        }
        let standing = Dictionary(located(in: text).map { ($0.id, $0.ranges) }, uniquingKeysWith: { first, _ in first })
        var result = self
        result.marks = marks.map {
            Mark(id: $0.id, pieces: $0.pieces.map(moved), version: $0.version, markedAt: $0.markedAt, turnID: $0.turnID)
        }
        result.clearances = clearances.map {
            Clearance(id: $0.id, markID: $0.markID, pieces: $0.pieces.map(moved), version: $0.version, clearedAt: $0.clearedAt)
        }
        result.wordings = wordings.map { wording in
            var digest = wording.markedDigest
            if let ranges = standing[wording.markID], ranges.count == 1,
               Self.digest(of: change.old.substring(with: ranges[0])) == digest {
                digest = Self.digest(of: change.new.substring(with: change.place(ranges[0])))
            }
            return Wording(markID: wording.markID, old: change.relinked(wording.old), lead: wording.lead,
                           trail: wording.trail, markedDigest: digest, wasUnread: wording.wasUnread)
        }
        result.restorations = restorations.map {
            Restoration(markID: $0.markID, turnID: $0.turnID, restored: change.relinked($0.restored),
                        discarded: change.relinked($0.discarded), restoredAt: $0.restoredAt)
        }
        return result
    }
}
