#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampModuleKit
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// Limit: a process of the same user can swap a folder for a link while an
// import reads, between the walk's look at a folder and its listing, or a
// folder above the one chosen, which the reopening of that folder follows.
// Such a process already has the user's files, so this is a question of
// correctness, not of security, and each read still stays sound: one
// O_NOFOLLOW open of a regular file, its digest held to the plan's.

/// One file of a writing's workspace that an import's manifest names: a
/// **document** the writer goes on editing, or a **source** kept for
/// reference.
///
/// The manifest decides which a file is, not its extension. A document lands
/// at the top of the workspace under its own name; a source lands under the
/// workspace's `context` folder, a folder's files beneath the folder's name.
public struct LampWritingImportWorkspaceFile: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case document
        case source
    }

    public let kind: Kind
    /// Where it is in what was imported, as the writings' paths are given:
    /// `<folder>/<path inside it>`.
    public let path: String
    /// Where it lands: a document's name at the top of the workspace, or a
    /// source's path under its `context` folder. In NFC.
    public let name: String
    /// Its size when it was found, and once a plan has read it, its size
    /// as read.
    public internal(set) var bytes: Int64
    /// The folder it is read from, and its path inside that folder. Every
    /// read opens it from here one part at a time, following no link.
    public let root: URL
    public let relativePath: String
    /// The most it may hold: one byte more is too large.
    public let byteLimit: Int64
    /// The SHA-256 of its bytes as hex, once a plan has read it: what is
    /// placed must still be these bytes.
    public internal(set) var digest: String?

    public init(
        kind: Kind, path: String, name: String, bytes: Int64, root: URL, relativePath: String,
        byteLimit: Int64, digest: String? = nil
    ) {
        self.kind = kind
        self.path = path
        self.name = name
        self.bytes = bytes
        self.root = root
        self.relativePath = relativePath
        self.byteLimit = byteLimit
        self.digest = digest
    }

    /// Whether it is larger than it may be, as it was found.
    public var isTooLarge: Bool { bytes > byteLimit }

    /// Opens the file from `root`, one folder at a time with no link
    /// followed, and hands `body` the descriptor of a regular file. Throws
    /// where anything on the way, the file included, is a link, or the file
    /// is not a regular file. The descriptor is closed when `body` returns.
    public func withOpenFile<T>(_ body: (_ descriptor: Int32) throws -> T) throws -> T {
        try LampWritingImportWorkspaceFiles.withOpenFile(relativePath, in: root, body)
    }

    /// Reads the file's bytes through `withOpenFile`, at most `byteLimit`:
    /// one byte past it is `tooLarge`.
    public func readContents() throws -> Data {
        try withOpenFile { descriptor in
            try LampWritingImportWorkspaceFiles.readAll(descriptor, limit: byteLimit, name: path)
        }
    }
}

/// An entry the manifest named, or a folder it named held, that is not
/// imported, and why: a link, a hidden entry, an agent's instruction file, a
/// tool's folder.
public struct LampWritingImportWorkspaceSkip: Codable, Equatable, Sendable {
    public let kind: LampWritingImportWorkspaceFile.Kind
    public let path: String
    public let reason: String
    /// Not passed over by rule but unreadable, such as a folder that cannot
    /// be listed: what it holds is not added, and counts against the
    /// writing arriving whole.
    public let unreadable: Bool?

    public init(kind: LampWritingImportWorkspaceFile.Kind, path: String, reason: String, unreadable: Bool? = nil) {
        self.kind = kind
        self.path = path
        self.reason = reason
        self.unreadable = unreadable
    }
}

/// How many workspace files one import may bring for one writing, and how
/// large. A file over its size is not added and is said; a count or a total
/// over its limit refuses the writing's documents and sources whole, since
/// Lamp never picks some of them for the writer.
public struct LampWritingImportWorkspaceLimits: Codable, Equatable, Sendable {
    public var documents: Int
    public var documentBytes: Int64
    public var sources: Int
    public var sourceBytes: Int64
    public var totalSourceBytes: Int64

    public init(documents: Int, documentBytes: Int64, sources: Int, sourceBytes: Int64, totalSourceBytes: Int64) {
        self.documents = documents
        self.documentBytes = documentBytes
        self.sources = sources
        self.sourceBytes = sourceBytes
        self.totalSourceBytes = totalSourceBytes
    }

    /// The owner's limits (2026-12-08): 50 documents of at most 1 MB each,
    /// and 500 source files of at most 200 MB each and 1 GB in all, per
    /// writing. In decimal units, as Finder shows a file's size.
    public static let standard = LampWritingImportWorkspaceLimits(
        documents: 50, documentBytes: 1_000_000,
        sources: 500, sourceBytes: 200_000_000, totalSourceBytes: 1_000_000_000
    )
}

/// The workspace files a manifest names for one writing, as found: the
/// files to offer, and the entries passed over with their reasons.
public struct LampWritingImportWorkspaceFiles: Equatable, Sendable {
    public var files: [LampWritingImportWorkspaceFile]
    public var skipped: [LampWritingImportWorkspaceSkip]
    public var limits: LampWritingImportWorkspaceLimits
    /// A folder's walk stopped at `entryLimit` entries, those passed over
    /// included, before it had seen everything.
    public var walkStopped: Bool

    public init(
        files: [LampWritingImportWorkspaceFile], skipped: [LampWritingImportWorkspaceSkip],
        limits: LampWritingImportWorkspaceLimits = .standard, walkStopped: Bool = false
    ) {
        self.files = files
        self.skipped = skipped
        self.limits = limits
        self.walkStopped = walkStopped
    }

    /// How many entries the folders named for one writing may hold, those
    /// passed over (hidden files, links, instruction files) counted too, so
    /// a folder of nothing but those is not walked without end.
    public static func entryLimit(for limits: LampWritingImportWorkspaceLimits) -> Int {
        limits.sources * 10 + 100
    }

    /// Nothing named, found or passed over. A walk that stopped short is
    /// not empty, whatever it found: it is refused, and said.
    public var isEmpty: Bool { files.isEmpty && skipped.isEmpty && !walkStopped }

    public var documents: [LampWritingImportWorkspaceFile] { files.filter { $0.kind == .document } }
    public var sources: [LampWritingImportWorkspaceFile] { files.filter { $0.kind == .source } }

    /// Why the writing's documents and sources are refused whole, if they
    /// are: more files than the limits allow, or more bytes of sources.
    /// Files too large on their own are not counted in the total; they are
    /// left out one by one.
    public var overLimit: String? {
        if walkStopped {
            return "The folders named for this writing hold more than \(Self.entryLimit(for: limits)) entries, those passed over included. Lamp adds none of them rather than choose; name the folders that matter."
        }
        if documents.count > limits.documents {
            return "More than \(limits.documents) documents are named for this writing. Lamp adds none of them rather than choose; name at most \(limits.documents)."
        }
        if sources.count > limits.sources {
            return "More than \(limits.sources) source files are named for this writing. Lamp adds none of them rather than choose; name at most \(limits.sources), or the folders that matter."
        }
        let total = sources.filter { !$0.isTooLarge }.reduce(Int64(0)) { $0 + $1.bytes }
        if total > limits.totalSourceBytes {
            return "The sources named for this writing come to \(Self.size(total)), more than \(Self.size(limits.totalSourceBytes)) in all. Lamp adds none of them rather than choose; name fewer."
        }
        return nil
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Reading what a manifest names

    /// A manifest entry's file or folder, as written.
    struct Entry: Decodable {
        let file: String?
        let folder: String?
    }

    /// Why an entry is passed over, said the same way everywhere.
    enum Reason {
        static let link = "It is a link. Lamp follows no link into or out of what it imports; copy the file itself into the folder."
        static let throughLink = "It is reached through a link. Lamp follows no link into or out of what it imports; copy the folder itself into the folder."
        static let hidden = "It is hidden. Hidden files are a tool\u{2019}s or the system\u{2019}s, not the writer\u{2019}s."
        static let instructions = "It is an agent\u{2019}s instruction or configuration file, which an import never places in a writing's workspace."
        static let toolFolder = "It is a tool\u{2019}s folder (installed packages, an environment, a cache or a repository's history), which is not a source."
        static let notAFile = "It is not a plain file."
    }

    /// The documents and sources a manifest names for one writing, walked
    /// from `root` with no link followed. Throws for an entry that cannot
    /// mean anything (a path outside the folder, one that is not there, a
    /// document that is not a document); passes over, with the reason, an
    /// entry the rules leave out. A folder's walk stops once it has found
    /// one source more than the limit, which is enough to refuse them.
    static func found(
        documents: [Entry], sources: [Entry], root: URL, rootName: String,
        limits: LampWritingImportWorkspaceLimits
    ) throws -> LampWritingImportWorkspaceFiles {
        var files: [LampWritingImportWorkspaceFile] = []
        var skipped: [LampWritingImportWorkspaceSkip] = []
        func shown(_ relative: String) -> String { rootName + "/" + relative }

        for entry in documents {
            guard let written = entry.file, entry.folder == nil else {
                throw manifestError("Each document is {\"file\": \"name.md\"}: a document is one file.")
            }
            let relative = try checkedPath(written)
            let name = lastPart(relative)
            if name.unicodeScalars.first == "." {
                skipped.append(.init(kind: .document, path: shown(relative), reason: Reason.hidden))
                continue
            }
            if LampWritingWorkspaceLayout.isInstructionName(name) {
                skipped.append(.init(kind: .document, path: shown(relative), reason: Reason.instructions))
                continue
            }
            guard LampWritingWorkspaceLayout.isDocumentName(name) else {
                throw manifestError("lamp-import.json names \(written) as a document. A document is a Markdown or text file (.md, .markdown, .txt or .text), and not draft.md, which is the writing itself; name anything else under sources.")
            }
            switch try look(at: relative, in: root, written: written) {
            case .file(let bytes):
                files.append(.init(
                    kind: .document, path: shown(relative), name: name, bytes: bytes,
                    root: root, relativePath: relative, byteLimit: limits.documentBytes
                ))
            case .folder:
                throw manifestError("lamp-import.json names \(written) as a document, which is a folder. Name a folder under sources.")
            case .skipped(let reason):
                skipped.append(.init(kind: .document, path: shown(relative), reason: reason))
            }
        }

        var sourceCount = 0
        var visited = 0
        for entry in sources {
            switch (entry.file, entry.folder) {
            case (let written?, nil):
                let relative = try checkedPath(written)
                let name = lastPart(relative)
                if let reason = nameReason(name) {
                    skipped.append(.init(kind: .source, path: shown(relative), reason: reason))
                    continue
                }
                switch try look(at: relative, in: root, written: written) {
                case .file(let bytes):
                    sourceCount += 1
                    files.append(.init(
                        kind: .source, path: shown(relative), name: name, bytes: bytes,
                        root: root, relativePath: relative, byteLimit: limits.sourceBytes
                    ))
                case .folder:
                    throw manifestError("lamp-import.json names \(written) as a source file, which is a folder. Write {\"folder\": \"\(written)\"}.")
                case .skipped(let reason):
                    skipped.append(.init(kind: .source, path: shown(relative), reason: reason))
                }
            case (nil, let written?):
                let relative = try checkedPath(written)
                let name = lastPart(relative)
                if let reason = nameReason(name) ?? (isToolFolder(name) ? Reason.toolFolder : nil) {
                    skipped.append(.init(kind: .source, path: shown(relative), reason: reason))
                    continue
                }
                switch try look(at: relative, in: root, written: written) {
                case .folder:
                    walk(
                        folder: relative, landing: name, root: root, shown: shown, limits: limits,
                        count: &sourceCount, visited: &visited, files: &files, skipped: &skipped
                    )
                case .file:
                    throw manifestError("lamp-import.json names \(written) as a source folder, which is a file. Write {\"file\": \"\(written)\"}.")
                case .skipped(let reason):
                    skipped.append(.init(kind: .source, path: shown(relative), reason: reason))
                }
            default:
                throw manifestError("Each source is {\"file\": \"path\"} or {\"folder\": \"path\"}, one or the other.")
            }
        }
        return LampWritingImportWorkspaceFiles(
            files: files, skipped: skipped, limits: limits, walkStopped: visited > entryLimit(for: limits)
        )
    }

    /// Whether a folder of this name is a tool's, compared as the disk
    /// compares names, so `Node_Modules` named in a manifest is the
    /// `node_modules` it opens on a volume that folds case.
    static func isToolFolder(_ name: String) -> Bool {
        let folded = name.decomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
        return LampWritingWorkspaceLayout.toolFolders.contains { folded == $0.folding(options: .caseInsensitive, locale: nil) }
    }

    /// Why a file or folder of this name is passed over wherever it is, if
    /// it is.
    private static func nameReason(_ name: String) -> String? {
        if name.unicodeScalars.first == "." { return Reason.hidden }
        if LampWritingWorkspaceLayout.isInstructionName(name) { return Reason.instructions }
        return nil
    }

    /// Every file under a source folder, depth first in name order, landing
    /// under the folder's own name. Stops once one more source than the
    /// limit has been found.
    private static func walk(
        folder relative: String, landing: String, root: URL, shown: (String) -> String,
        limits: LampWritingImportWorkspaceLimits, count: inout Int, visited: inout Int,
        files: inout [LampWritingImportWorkspaceFile], skipped: inout [LampWritingImportWorkspaceSkip]
    ) {
        let fileManager = FileManager.default
        let url = root.appendingPathComponent(relative, isDirectory: true)
        // Read no more names than may still be seen, so a folder of a
        // million entries is neither held nor sorted whole.
        let room = entryLimit(for: limits) - visited
        guard let names = names(in: url, atMost: room + 1) else {
            skipped.append(.init(kind: .source, path: shown(relative), reason: "The folder could not be read.", unreadable: true))
            return
        }
        if names.count > room {
            visited = entryLimit(for: limits) + 1
            return
        }
        for child in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard count <= limits.sources else { return }
            visited += 1
            guard visited <= entryLimit(for: limits) else { return }
            let childRelative = relative + "/" + child
            let childLanding = landing + "/" + child.precomposedStringWithCanonicalMapping
            if let reason = nameReason(child) {
                skipped.append(.init(kind: .source, path: shown(childRelative), reason: reason))
                continue
            }
            guard let attributes = try? fileManager.attributesOfItem(atPath: url.appendingPathComponent(child).path),
                  let type = attributes[.type] as? FileAttributeType else {
                skipped.append(.init(kind: .source, path: shown(childRelative), reason: "It could not be read.", unreadable: true))
                continue
            }
            switch type {
            case .typeSymbolicLink:
                skipped.append(.init(kind: .source, path: shown(childRelative), reason: Reason.link))
            case .typeDirectory:
                if isToolFolder(child) {
                    skipped.append(.init(kind: .source, path: shown(childRelative), reason: Reason.toolFolder))
                } else {
                    walk(
                        folder: childRelative, landing: childLanding, root: root, shown: shown,
                        limits: limits, count: &count, visited: &visited, files: &files, skipped: &skipped
                    )
                }
            case .typeRegular:
                count += 1
                files.append(.init(
                    kind: .source, path: shown(childRelative), name: childLanding,
                    bytes: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
                    root: root, relativePath: childRelative, byteLimit: limits.sourceBytes
                ))
            default:
                skipped.append(.init(kind: .source, path: shown(childRelative), reason: Reason.notAFile))
            }
        }
    }

    /// The names in a folder, at most `limit` of them, `.` and `..` left out.
    private static func names(in folder: URL, atMost limit: Int) -> [String]? {
        guard let directory = opendir(folder.path) else { return nil }
        defer { closedir(directory) }
        var found: [String] = []
        while found.count < limit {
            // The end of a listing and a failure both answer nothing; only
            // `errno` tells them apart, and a failure is not the end.
            errno = 0
            guard let item = readdir(directory) else {
                if errno != 0 { return nil }
                break
            }
            let name = withUnsafePointer(to: item.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: item.pointee.d_name)) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." { found.append(name) }
        }
        return found
    }

    /// A path's parts, split on the slash scalar, as the file system splits
    /// it: split on `Character`s, a combining mark after a slash joins it
    /// into one character, and a `..` behind it would go unseen.
    public static func pathParts(_ path: String) -> [String] {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: true)
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// A path's last part, in NFC.
    private static func lastPart(_ path: String) -> String {
        (pathParts(path).last ?? path).precomposedStringWithCanonicalMapping
    }

    /// A manifest path made safe: relative, inside the folder, no `..` or
    /// `.`, no empty part. Normalised to single slashes.
    private static func checkedPath(_ written: String) throws -> String {
        let parts = pathParts(written)
        guard !written.hasPrefix("/"), !written.hasPrefix("~"), !parts.isEmpty,
              !parts.contains(where: { $0 == ".." || $0 == "." || $0.contains("\u{0}") }) else {
            throw manifestError("lamp-import.json names \(written), which is not a path inside the folder. Give each path relative to the folder, with no .. in it.")
        }
        return parts.joined(separator: "/")
    }

    private enum Look {
        case file(bytes: Int64)
        case folder
        case skipped(String)
    }

    /// What is at a manifest path, asked without following a link: each
    /// folder on the way is asked too, so one that is a link passes the
    /// entry over, and so does one a folder's walk would pass over (hidden,
    /// or a tool's).
    private static func look(at relative: String, in root: URL, written: String) throws -> Look {
        let fileManager = FileManager.default
        let parts = pathParts(relative)
        for part in parts.dropLast() {
            if part.unicodeScalars.first == "." { return .skipped(Reason.hidden) }
            if isToolFolder(part) { return .skipped(Reason.toolFolder) }
        }
        var current = root
        for (index, part) in parts.enumerated() {
            current = current.appendingPathComponent(part)
            guard let attributes = try? fileManager.attributesOfItem(atPath: current.path),
                  let type = attributes[.type] as? FileAttributeType else {
                throw manifestError("lamp-import.json names \(written), which is not in the folder.")
            }
            let isLast = index == parts.count - 1
            if type == .typeSymbolicLink { return .skipped(isLast ? Reason.link : Reason.throughLink) }
            if !isLast {
                guard type == .typeDirectory else {
                    throw manifestError("lamp-import.json names \(written), which is not in the folder.")
                }
                continue
            }
            switch type {
            case .typeRegular: return .file(bytes: (attributes[.size] as? NSNumber)?.int64Value ?? 0)
            case .typeDirectory: return .folder
            default: return .skipped(Reason.notAFile)
            }
        }
        throw manifestError("lamp-import.json names \(written), which is not in the folder.")
    }

    static func manifestError(_ words: String) -> LampLibraryError {
        LampLibraryError.invalidPersonalContent(words)
    }

    // MARK: - Opening and reading with no link followed

    /// Why a workspace file could not be read.
    public enum ReadError: Error, LocalizedError, Equatable {
        /// Something on the way, or the file itself, is a link, or is not
        /// what it was: a folder where a folder was, a regular file at the
        /// end.
        case notAPlainFile(String)
        /// It holds more than it may.
        case tooLarge(String, limit: Int64)
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .notAPlainFile(let name): "\(name) is no longer a plain file in the folder, reached with no link."
            case .tooLarge(let name, let limit): "\(name) is larger than \(LampWritingImportWorkspaceFiles.size(limit))."
            case .unreadable(let name): "\(name) could not be read."
            }
        }
    }

    /// Opens `relative` from `root`, each folder with `O_NOFOLLOW` and the
    /// file too, and hands `body` the descriptor of a regular file.
    static func withOpenFile<T>(_ relative: String, in root: URL, _ body: (Int32) throws -> T) throws -> T {
        var parts = pathParts(relative)
        guard let name = parts.popLast(), !parts.contains(".."), !parts.contains("."), name != "..", name != "." else {
            throw ReadError.notAPlainFile(relative)
        }
        // The folder itself is not followed either, should it be swapped
        // for a link after it was chosen.
        var folder = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw ReadError.unreadable(relative) }
        for part in parts {
            let next = openat(folder, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(folder)
            guard next >= 0 else { throw ReadError.notAPlainFile(relative) }
            folder = next
        }
        // Not blocking: what is there may have been swapped for a pipe.
        let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        close(folder)
        guard file >= 0 else { throw ReadError.notAPlainFile(relative) }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw ReadError.notAPlainFile(relative)
        }
        return try body(file)
    }

    /// Reads a descriptor to its end, at most `limit` bytes: one more is
    /// `tooLarge`, and no more than that is read.
    static func readAll(_ descriptor: Int32, limit: Int64, name: String) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let wanted = Int(min(Int64(buffer.count), limit + 1 - Int64(data.count)))
            let count = buffer.withUnsafeMutableBytes { systemRead(descriptor, $0.baseAddress, wanted) }
            if count < 0 { throw ReadError.unreadable(name) }
            if count == 0 { return data }
            data.append(buffer, count: count)
            if Int64(data.count) > limit { throw ReadError.tooLarge(name, limit: limit) }
        }
    }

    /// The SHA-256 of a descriptor's bytes, read in pieces, and how many
    /// there were, at most `limit`: one more is `tooLarge`.
    static func digest(_ descriptor: Int32, limit: Int64, name: String) throws -> (digest: String, bytes: Int64) {
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var total: Int64 = 0
        while true {
            let wanted = Int(min(Int64(buffer.count), limit + 1 - total))
            let count = buffer.withUnsafeMutableBytes { systemRead(descriptor, $0.baseAddress, wanted) }
            if count < 0 { throw ReadError.unreadable(name) }
            if count == 0 { break }
            total += Int64(count)
            if total > limit { throw ReadError.tooLarge(name, limit: limit) }
            hasher.update(data: buffer[0..<count])
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), total)
    }
}

public extension LampWritingImportWorkspaceFile {
    /// The SHA-256 of the file's bytes as hex, read through `withOpenFile`,
    /// at most `byteLimit`: one byte more is `tooLarge`.
    func readDigest() throws -> (digest: String, bytes: Int64) {
        try withOpenFile { descriptor in
            try LampWritingImportWorkspaceFiles.digest(descriptor, limit: byteLimit, name: path)
        }
    }
}

/// `read(2)`, named apart from the readers above.
private func systemRead(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    #if canImport(Darwin)
    Darwin.read(descriptor, buffer, count)
    #elseif canImport(Glibc)
    Glibc.read(descriptor, buffer, count)
    #else
    Musl.read(descriptor, buffer, count)
    #endif
}
