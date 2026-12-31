import Foundation

/// The zip a writing with pictures or recordings is shared as: `devotional.json`,
/// a manifest, and each file under `media/`. The phone writes and reads the same.
///
/// Its files are only looked up by a name the caller has. No path in it is
/// ever followed or made.
package struct LampWritingShareArchive {
    package static let largestDocument = 16 << 20
    private static let manifest = Data(#"{"type":"devotional-bundle","version":2}"#.utf8)

    /// The limits of a shared writing, for reading one and for writing one, so
    /// Lamp opens whatever it writes. `file` is the whole file's length, and
    /// `media` each file's.
    package static func checkSize(file: Int64, document: Int64, media: [Int64]) throws {
        let most: Int64 = 1 << 30
        guard file <= most, document <= largestDocument, media.count <= 1_000,
              media.allSatisfy({ $0 <= LampZipArchive.maximumEntrySize }), media.reduce(0, +) <= most
        else { throw ReadError.tooLarge }
    }

    /// The same, of an archive to be written.
    package static func checkSize(document: Int64, media: [(filename: String, size: Int64)]) throws {
        let members = [("devotional.json", document), ("manifest.json", Int64(manifest.count))]
            + media.map { (path(ofMedia: $0.filename), $0.size) }
        try checkSize(file: LampModuleBundle.storedLength(members), document: document, media: media.map(\.size))
    }

    private static func path(ofMedia filename: String) -> String { "media/" + filename }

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

    /// `start` is the file's first bytes.
    package static func isZip(_ start: Data) -> Bool {
        start.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    package init(data: Data) throws {
        try Self.checkSize(file: Int64(data.count), document: 0, media: [])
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
        let folder = LampPath.splitLast(entry.path).folder
        let prefix = (folder.isEmpty ? "" : folder + "/") + "media/"
        var sizes: [Int64] = []
        for entry in zip.entries where !entry.isDirectory {
            guard let filename = LampPath.removingPrefix(prefix, from: entry.path) else { continue }
            sizes.append(Int64(entry.declaredSize))
            if media[filename] == nil { media[filename] = entry }
        }
        try Self.checkSize(file: Int64(data.count), document: Int64(entry.declaredSize), media: sizes)
        document = try Self.contents(of: entry, in: zip)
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
        do { return try zip.intactContents(of: entry) } catch is LampZipArchive.ReadError { throw ReadError.damaged }
    }

    /// Writes the archive where nothing is yet. `folder` is the caller's own,
    /// for the two files made here.
    package static func write(
        document: Data, media: [(file: URL, filename: String)], to url: URL, stagingIn folder: URL
    ) throws {
        let manifest = folder.appendingPathComponent("manifest.json")
        let words = folder.appendingPathComponent("devotional.json")
        try Self.manifest.write(to: manifest)
        try document.write(to: words)
        let members = [(words, "devotional.json"), (manifest, "manifest.json")]
            + media.map { ($0.file, path(ofMedia: $0.filename)) }
        let sizes = try members.map { try LampModuleBundle.size(of: $0.0) }
        // A file can have grown since its size was asked.
        try checkSize(document: sizes[0], media: Swift.zip(media, sizes.dropFirst(2)).map { ($0.filename, $1) })
        try LampModuleBundle.writeStored(Swift.zip(members, sizes).map { ($0.0, $0.1, $1) }, to: url)
    }
}
