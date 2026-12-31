import Foundation

/// The zip a writing with pictures or recordings is shared as: `devotional.json`,
/// a manifest, and each file under `media/`. The phone writes and reads the same.
///
/// Its files are only looked up by a name the caller has. No path in it is
/// ever followed or made.
package struct LampWritingShareArchive {
    package static let mostMedia = 1_000
    package static let largestFile = 1 << 30
    package static let largestDocument = 16 << 20

    package enum ReadError: Error, Equatable {
        /// A zip that holds no writing.
        case notAWriting
        case damaged
        case tooLarge
    }

    package let document: Data
    private let zip: LampZipArchive
    /// By name as Swift compares strings, for which two spellings of one
    /// accented letter are the same: the phone's archive can spell a name
    /// otherwise than its document does.
    private var media: [String: LampZipArchive.Entry] = [:]

    package static func isZip(_ data: Data) -> Bool {
        data.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    package init(data: Data) throws {
        guard data.count <= Self.largestFile else { throw ReadError.tooLarge }
        do {
            // The phone names files in UTF-8 and doesn't say so.
            zip = try LampZipArchive(data: data, namesAreUTF8: true)
        } catch is LampZipArchive.ReadError {
            throw ReadError.damaged
        }
        let name = "devotional.json"
        // At the root, or in the one folder an archive made from a folder has.
        guard let entry = zip.entries.first(where: { LampExactID.same($0.path, name) }) ?? zip.entries.first(where: {
            let parts = LampPath.components($0.path)
            return parts.count == 2 && LampExactID.same(parts[1], name)
        }) else { throw ReadError.notAWriting }
        guard entry.declaredSize <= Self.largestDocument else { throw ReadError.tooLarge }
        document = try Self.contents(of: entry, in: zip)

        let folder = LampPath.splitLast(entry.path).folder
        let prefix = (folder.isEmpty ? "" : folder + "/") + "media/"
        var total = 0
        for entry in zip.entries where !entry.isDirectory {
            guard let filename = LampPath.removingPrefix(prefix, from: entry.path) else { continue }
            total += entry.declaredSize
            guard entry.declaredSize <= LampZipArchive.maximumEntrySize, total <= Self.largestFile,
                  media.count < Self.mostMedia else { throw ReadError.tooLarge }
            if media[filename] == nil { media[filename] = entry }
        }
    }

    /// The size a file says it has, or nil where the archive hasn't one.
    package func size(ofMedia filename: String) -> Int? {
        media[filename]?.declaredSize
    }

    package func contents(ofMedia filename: String) throws -> Data {
        guard let entry = media[filename] else { throw ReadError.damaged }
        return try Self.contents(of: entry, in: zip)
    }

    private static func contents(of entry: LampZipArchive.Entry, in zip: LampZipArchive) throws -> Data {
        do { return try zip.contents(of: entry) } catch is LampZipArchive.ReadError { throw ReadError.damaged }
    }

    /// Whether one file can hold media of these sizes beside a document.
    package static func holds(mediaByteCounts: [Int64]) -> Bool {
        LampModuleBundle.holds(byteCounts: mediaByteCounts + [Int64(largestDocument), 64])
    }

    /// Writes the archive where nothing is yet. `folder` is the caller's own,
    /// for the two files made here.
    package static func write(
        document: Data, media: [(file: URL, filename: String)], to url: URL, stagingIn folder: URL
    ) throws {
        let manifest = folder.appendingPathComponent("manifest.json")
        let words = folder.appendingPathComponent("devotional.json")
        try Data(#"{"type":"devotional-bundle","version":2}"#.utf8).write(to: manifest)
        try document.write(to: words)
        let members = [(words, "devotional.json"), (manifest, "manifest.json")]
            + media.map { ($0.file, "media/" + $0.filename) }
        try LampModuleBundle.writeStored(
            members.map { ($0.0, $0.1, try LampModuleBundle.size(of: $0.0)) }, to: url
        )
    }
}
