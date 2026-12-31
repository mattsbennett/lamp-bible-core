#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampModuleKit

/// One Markdown file offered for import as writing.
public struct LampWritingImportFile: Equatable, Sendable {
    /// Where the file sits, as `<folder>/<path inside it>`: the folder that was
    /// chosen, or the file's own folder when one file was. A writing with no
    /// `id` of its own takes its id from this, so importing the same folder
    /// again, or one file from it, finds the same writings rather than adding
    /// copies.
    public let path: String
    public let markdown: String
    /// When the file was last saved. It stands in for `lastModified` when the
    /// front matter has none: a file saved since the last import reads as
    /// newer than Lamp's copy, and a copy edited in Lamp since reads as newer
    /// than the file.
    public let modified: Date?
    public let created: Date?
    /// The folders above the one chosen, nearest first. A writing imported
    /// before from a folder further up took its id from a longer path; these
    /// let the same file, imported alone or from a folder inside that one,
    /// find it again rather than become a copy.
    public let ancestry: [String]
    /// The pictures and recordings its text links to, by the link as
    /// written, found in the folder that was chosen.
    public let attachments: [String: URL]
    /// A deck delivered beside it, which becomes its deck.
    public let deck: LampWritingImportDeckFile?
    /// Why the file could not be read, when it could not: it comes back as
    /// a rejected row, so one bad file does not hide the rest of a folder.
    public let readError: String?
    /// The documents and sources a manifest names for this writing, found
    /// in the folder. Nil where the manifest names none, and always without
    /// a manifest: only a manifest makes a file a workspace file.
    public let workspace: LampWritingImportWorkspaceFiles?

    public init(
        path: String, markdown: String, modified: Date? = nil, created: Date? = nil,
        ancestry: [String] = [], attachments: [String: URL] = [:],
        deck: LampWritingImportDeckFile? = nil, readError: String? = nil,
        workspace: LampWritingImportWorkspaceFiles? = nil
    ) {
        self.readError = readError
        self.workspace = workspace
        self.path = path
        self.markdown = markdown
        self.modified = modified
        self.created = created
        self.ancestry = ancestry
        self.attachments = attachments
        self.deck = deck
    }
}

/// A `.lampdeck` beside a writing's file: `talk.lampdeck` beside `talk.md`,
/// or one a manifest names for it.
public struct LampWritingImportDeckFile: Equatable, Sendable {
    public let path: String
    public let data: Data
    /// The folder whose `Assets` holds the pictures the deck names.
    public let assetsDirectory: URL?

    public init(path: String, data: Data, assetsDirectory: URL?) {
        self.path = path
        self.data = data
        self.assetsDirectory = assetsDirectory
    }
}

/// What an import would do, or did, with one writing.
public struct LampWritingImportItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case writing
        /// A deck delivered beside a writing, imported with it.
        case deck
        /// The documents and sources a manifest names for a writing, added
        /// to its workspace with it: one row for all of them, so a writing
        /// whose text is unchanged can still take new files.
        case workspace
    }

    public enum Action: String, Codable, Sendable {
        /// Not in the library yet.
        case create
        /// In the library, and the file is newer.
        case update
        /// In the library exactly as the file has it. Nothing is written.
        case unchanged
        /// In the library, changed there since the file was saved. Lamp's copy
        /// is kept unless the person chooses the file's.
        case conflict
        /// The file cannot be imported as it is; `errors` says why.
        case rejected
    }

    /// The file's path; a Lamp Markdown export holding several writings adds
    /// `#2`, `#3` for the second and later.
    public let id: String
    public var kind: Kind = .writing
    public let path: String
    public let writingID: String
    /// The id was made from `path`, because the file did not give one.
    public let idDerived: Bool
    public let title: String
    public let action: Action
    /// The fields that differ from the library's copy.
    public let changes: [String]
    public let errors: [String]
    public let warnings: [String]
    /// What Lamp tidied on the way in, said so nothing changes unseen.
    public let normalized: [String]
    /// When the library's copy last changed, for an update or a conflict.
    public let libraryModified: Date?
    /// For a deck that could be read: its slides and the pictures they name,
    /// as the review shows them beside the row.
    public var deck: LampWritingImportDeckSummary? = nil
    /// For a workspace row: each file, and what the import would do with it.
    public var workspace: LampWritingImportWorkspaceSummary? = nil

    /// Creates and updates are offered ticked; a conflict waits to be chosen.
    public var importsByDefault: Bool { action == .create || action == .update }

    public var canImport: Bool { [.create, .update, .conflict].contains(action) }

    /// A writing's conflict in which Lamp's copy has the file's text and
    /// footnotes, and differs only in its details: its title, date, category,
    /// series and the like.
    ///
    /// A conflict is still a conflict, and waits to be chosen: this says what
    /// choosing it would change. Ticked, it takes the file's details and keeps
    /// Lamp's text, blocks and all, since the text is the same. Its usual case
    /// is a folder imported again to correct dates or categories, where every
    /// row would otherwise read as possibly holding edits made in Lamp.
    public var differsInDetailsOnly: Bool {
        kind == .writing && action == .conflict && !changes.isEmpty
            && !changes.contains(where: LampDevotional.bodyFields.contains)
    }

    /// What a review says of a writing's conflict, for the person choosing,
    /// or nil for anything else. A deck's is the app's to say, since only
    /// the Mac imports decks.
    public var conflictNote: String? {
        guard kind == .writing, action == .conflict else { return nil }
        let when = libraryModified.map { " on \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        return differsInDetailsOnly
            ? "Lamp\u{2019}s copy, last changed\(when), has the same text as the file, and only its details differ. Tick it to take the file\u{2019}s details."
            : "Lamp\u{2019}s copy, last changed\(when), may hold edits made in Lamp. Tick it to replace Lamp\u{2019}s copy with the file."
    }
}

/// The dry run: what importing a set of files would do. Nothing is written
/// until `LampLibrary.applyWritingImport(_:selecting:)`.
public struct LampWritingImportPlan: Sendable {
    public let items: [LampWritingImportItem]
    let writings: [String: LampDevotional]
    /// The library's copy of each writing as the plan saw it, so applying
    /// can tell whether it has changed since, even within the same second.
    let locals: [String: LampDevotional]
    /// Items bringing back a writing deleted here.
    let restored: Set<String>
    /// The pictures and recordings each writing brings.
    let media: [String: [LampWritingImportMedia]]
    /// Each deck row's deck, ready to save.
    let decks: [String: PlannedDeck]
    /// Each workspace row's files to add, each with the digest the plan
    /// read.
    var workspaceFiles: [String: [LampWritingImportWorkspaceFile]] = [:]

    /// For each writing, the links the plan made to other writings: by the
    /// writing linked to, each link's place among all the links to it, and
    /// the link as the file wrote it. Put back if that writing is not there
    /// when the import is applied.
    let links: [String: [LampExactID: [Int: String]]]

    struct PlannedDeck: Sendable {
        let deck: LampPresentationDeck
        /// Each picture the deck names, by the path it is stored under.
        let assets: [String: URL]
        /// What each picture's bytes were when planned.
        let fingerprints: [String: String]
        /// The store's copy as the plan saw it, if it had one.
        let local: LampPresentationDeck?
    }

    public func count(_ action: LampWritingImportItem.Action) -> Int {
        items.filter { $0.action == action }.count
    }

    /// The rows a review's "Tick Details-Only Changes" ticks: every
    /// writing's conflict that differs in its details only.
    public var detailsOnlyItemIDs: Set<String> {
        Set(items.filter(\.differsInDetailsOnly).map(\.id))
    }

    /// The review in a line, as both apps head their sheet: how many rows of
    /// each kind. A details-only conflict is counted apart from the others,
    /// since it holds no edit to the text.
    ///
    /// A writing's documents and sources are counted apart: their row is
    /// not a writing, and counted with the rest a writing whose text is
    /// unchanged would read as new.
    public var reviewSummary: String {
        let detailsOnly = items.filter(\.differsInDetailsOnly).count
        func rows(_ action: LampWritingImportItem.Action) -> Int {
            items.filter { $0.kind != .workspace && $0.action == action }.count
        }
        let workspaces = items.filter { $0.kind == .workspace }
        let parts: [(Int, String)] = [
            (rows(.create), "new"),
            (rows(.update), "updated"),
            (rows(.conflict) - detailsOnly, "changed in Lamp"),
            (detailsOnly, "differing only in details"),
            (rows(.unchanged), "unchanged"),
            (rows(.rejected), "can\u{2019}t be imported"),
            (workspaces.filter { $0.action == .create }.count, "with documents or sources to add"),
            (workspaces.filter { $0.action == .rejected }.count, "with documents or sources that can\u{2019}t be added"),
        ]
        return parts.compactMap { count, label in
            count == 0 ? nil : "\(count) \(label)"
        }.joined(separator: " \u{00B7} ")
    }

    /// The plan as an agent reads it.
    public var report: LampWritingImportReport {
        LampWritingImportReport(
            create: count(.create), update: count(.update), unchanged: count(.unchanged),
            conflict: count(.conflict), rejected: count(.rejected), items: items
        )
    }
}

/// A plan's counts and items, for an agent or a script to read.
public struct LampWritingImportReport: Codable, Equatable, Sendable {
    public let create: Int
    public let update: Int
    public let unchanged: Int
    public let conflict: Int
    public let rejected: Int
    public let items: [LampWritingImportItem]
}

/// A deck row's slides, counted from the deck as the import would store it.
public struct LampWritingImportDeckSummary: Codable, Equatable, Sendable {
    /// The deck's id, by which the library knows it.
    public let id: String
    public let slides: Int
    /// Slides hidden when the deck is presented.
    public let hiddenSlides: Int
    /// The picture and video files the slides name, each once.
    public let pictures: Int
    /// The slides, numbered from 1, that show a picture and no words: the
    /// shape of a deck made of pictures of its slides, whose words then
    /// cannot be edited, re-themed or read aloud.
    public let pictureOnlySlides: [Int]

    public init(id: String, slides: Int, hiddenSlides: Int, pictures: Int, pictureOnlySlides: [Int]) {
        self.id = id
        self.slides = slides
        self.hiddenSlides = hiddenSlides
        self.pictures = pictures
        self.pictureOnlySlides = pictureOnlySlides
    }
}

/// What became of one row of a plan when it was applied.
public struct LampWritingImportOutcome: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Written to the library.
        case imported
        /// The library already had it as the file has it; nothing written.
        case unchanged
        /// It could have been imported, and was left unticked.
        case notChosen
        /// Not written because of something in the library: a copy changed
        /// after the plan was made (an unchanged row's too), or a deck's
        /// writing not there. `reason` says which.
        case refused
        /// Chosen, and not written, because something went wrong.
        case failed
        /// The plan said it could not be imported.
        case rejected
    }

    /// Pictures, recordings and slides, where the row has them.
    public struct Counts: Codable, Equatable, Sendable {
        /// The pictures and recordings a writing's text brings, beside it.
        public var media: Int?
        public var slides: Int?
        public var hiddenSlides: Int?
        /// The picture and video files a deck's slides name, each once.
        public var pictures: Int?

        public init(media: Int? = nil, slides: Int? = nil, hiddenSlides: Int? = nil, pictures: Int? = nil) {
            self.media = media
            self.slides = slides
            self.hiddenSlides = hiddenSlides
            self.pictures = pictures
        }
    }

    public let item: LampWritingImportItem
    /// The row of the writing this belongs to: its own for a writing, and
    /// its writing's for a deck.
    public let writingItemID: String
    public let state: State
    /// What happened, in a sentence the person or an agent can be shown.
    public let reason: String
    public let counts: Counts?
    /// A workspace row's files, each with what became of it.
    public let workspace: [LampWritingImportWorkspaceFileOutcome]?

    public init(
        item: LampWritingImportItem, writingItemID: String, state: State, reason: String, counts: Counts?,
        workspace: [LampWritingImportWorkspaceFileOutcome]? = nil
    ) {
        self.item = item
        self.writingItemID = writingItemID
        self.state = state
        self.reason = reason
        self.counts = counts
        self.workspace = workspace
    }

    /// Whether the library holds it as the file has it now.
    public var isInLibrary: Bool { state == .imported || state == .unchanged }
}

/// What applying a plan did.
public struct LampWritingImportResult: Equatable, Sendable {
    public let imported: [LampWritingImportItem]
    /// Chosen, but not written: the library's copy changed after the plan was
    /// made, so the plan no longer says what importing would do.
    public let refused: [LampWritingImportItem]
    /// Chosen, but not written, because something went wrong, said item by
    /// item; the rest of the import stands.
    public let failed: [LampWritingImportFailure]
    /// Anything that went wrong after the writings were written, which the
    /// person should hear of.
    public let problems: [String]
    /// What to keep to undo this import.
    public let undo: LampWritingImportUndo
    /// Every row of the plan, in its order, with what became of it.
    public let outcomes: [LampWritingImportOutcome]
}

public enum LampWritingImport {
    /// Folders an import never looks in: tools' own files, not writing. The
    /// same list sync leaves out of a writing's sources.
    static let skippedFolders: Set<String> = LampWritingWorkspaceLayout.toolFolders
    static let markdownExtensions: Set<String> = ["md", "markdown"]
    /// More than this many files is a folder chosen by mistake.
    public static let fileLimit = 5_000

    /// The Markdown files in a folder, or the one file chosen.
    ///
    /// A folder's `lamp-import.json`, if it has one, names the files that are
    /// writing (`{"writings": [{"file": "a.md"}]}`), so an agent can keep its
    /// working files beside the ones it means. Without one, every Markdown
    /// file in the folder and the folders inside it is offered, except hidden
    /// ones and tools' folders.
    ///
    /// A manifest's writing may also name its documents and sources
    /// (`"documents": [{"file": …}]`, `"sources": [{"file": …}, {"folder": …}]`),
    /// found here within `limits` and with no link followed
    /// (`LampWritingImportWorkspaceFiles`). Named at the manifest's top level,
    /// beside `writings`, they belong to no writing, and the manifest is
    /// refused with the fix said.
    public static func files(
        at url: URL, limits: LampWritingImportWorkspaceLimits = .standard
    ) throws -> [LampWritingImportFile] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw LampLibraryError.invalidPersonalContent("There is no file at \(url.path).")
        }
        guard isDirectory.boolValue else {
            guard markdownExtensions.contains(url.pathExtension.lowercased()) else {
                throw LampLibraryError.invalidStudyDataExtension
            }
            let folder = url.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent()
            return [try file(
                at: url, path: folder.lastPathComponent + "/" + url.lastPathComponent,
                ancestry: ancestry(of: folder.deletingLastPathComponent()), root: folder
            )]
        }

        let root = url.resolvingSymlinksInPath().standardizedFileURL
        let rootName = root.lastPathComponent
        let above = ancestry(of: root.deletingLastPathComponent())
        let manifestURL = root.appendingPathComponent("lamp-import.json")
        if fileManager.fileExists(atPath: manifestURL.path) {
            return try manifestFiles(manifestURL, root: root, rootName: rootName, ancestry: above, limits: limits)
        }

        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var found: [LampWritingImportFile] = []
        for case let fileURL as URL in enumerator {
            if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                if skippedFolders.contains(fileURL.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard markdownExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            guard found.count < fileLimit else {
                throw LampLibraryError.invalidPersonalContent(
                    "The folder holds more than \(fileLimit) Markdown files. Choose the folder of writing inside it."
                )
            }
            let relative = relativePath(of: fileURL, in: root)
            found.append(try file(at: fileURL, path: rootName + "/" + relative, ancestry: above, root: root))
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private struct Manifest: Decodable {
        struct Entry: Decodable {
            let file: String
            /// A deck for this writing, if not named after it.
            let deck: String?
            /// The writing's documents and sources.
            let documents: [LampWritingImportWorkspaceFiles.Entry]?
            let sources: [LampWritingImportWorkspaceFiles.Entry]?
        }
        let writings: [Entry]
    }

    private static func manifestFiles(
        _ manifestURL: URL, root: URL, rootName: String, ancestry: [String],
        limits: LampWritingImportWorkspaceLimits
    ) throws -> [LampWritingImportFile] {
        let manifest: Manifest
        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw LampLibraryError.invalidPersonalContent(
                "lamp-import.json must be {\"writings\": [{\"file\": \"name.md\"}, …]}, each writing's documents and sources under it as {\"documents\": [{\"file\": …}], \"sources\": [{\"file\": …}, {\"folder\": …}]}."
            )
        }
        // Documents and sources belong to a writing. Beside `writings` they
        // belong to none, and leaving them out unsaid is how a writer lost
        // them once.
        if let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let stray = ["documents", "sources"].filter { top[$0] != nil }
            if !stray.isEmpty {
                throw LampLibraryError.invalidPersonalContent(
                    "lamp-import.json has \(stray.joined(separator: " and ")) at its top level, where they belong to no writing. Put them under the writing they belong to: {\"writings\": [{\"file\": \"talk.md\", \"documents\": [{\"file\": \"notes/outline.md\"}], \"sources\": [{\"folder\": \"research\"}]}]}."
                )
            }
        }
        return try manifest.writings.map { entry in
            let fileURL = root.appendingPathComponent(entry.file).resolvingSymlinksInPath().standardizedFileURL
            guard fileURL.path.hasPrefix(root.path + "/"),
                  markdownExtensions.contains(fileURL.pathExtension.lowercased()) else {
                throw LampLibraryError.invalidPersonalContent(
                    "lamp-import.json names \(entry.file), which is not a Markdown file in the folder."
                )
            }
            var deckURL: URL?
            if let deck = entry.deck {
                let candidate = root.appendingPathComponent(deck).resolvingSymlinksInPath().standardizedFileURL
                guard candidate.path.hasPrefix(root.path + "/"),
                      candidate.pathExtension.lowercased() == "lampdeck" else {
                    throw LampLibraryError.invalidPersonalContent(
                        "lamp-import.json names \(deck), which is not a .lampdeck in the folder."
                    )
                }
                deckURL = candidate
            }
            var workspace: LampWritingImportWorkspaceFiles?
            if entry.documents?.isEmpty == false || entry.sources?.isEmpty == false {
                workspace = try LampWritingImportWorkspaceFiles.found(
                    documents: entry.documents ?? [], sources: entry.sources ?? [],
                    root: root, rootName: rootName, limits: limits
                )
            }
            return try file(
                at: fileURL, path: rootName + "/" + relativePath(of: fileURL, in: root),
                ancestry: ancestry, root: root, deckURL: deckURL, workspace: workspace
            )
        }
    }

    private static func relativePath(of fileURL: URL, in root: URL) -> String {
        let path = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix(root.path + "/") ? String(path.dropFirst(root.path.count + 1)) : fileURL.lastPathComponent
    }

    /// The folders above `folder`, nearest first, as far as eight.
    static func ancestry(of folder: URL) -> [String] {
        Array(folder.pathComponents.dropFirst().reversed().prefix(8))
    }

    private static func file(
        at url: URL, path: String, ancestry: [String], root: URL, deckURL: URL? = nil,
        workspace: LampWritingImportWorkspaceFiles? = nil
    ) throws -> LampWritingImportFile {
        let markdown: String
        do {
            markdown = try String(contentsOf: url, encoding: .utf8)
        } catch {
            return LampWritingImportFile(
                path: path, markdown: "", ancestry: ancestry, readError: "\(path) is not UTF-8 text.",
                workspace: workspace
            )
        }
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let folder = url.deletingLastPathComponent()

        // Each picture or recording the text links to, if it is a file in
        // the folder chosen. One outside it is not looked for: an import
        // brings in what was chosen.
        var attachments: [String: URL] = [:]
        _ = rewritingLinks(in: text) { _, _, target in
            guard isRelativeLink(target), mediaType(of: target) != nil || target.hasPrefix("media/"),
                  attachments[target] == nil else { return nil }
            let decoded = target.removingPercentEncoding ?? target
            let candidate = folder.appendingPathComponent(decoded).resolvingSymlinksInPath().standardizedFileURL
            let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
            guard candidate.path.hasPrefix(rootPath + "/"),
                  (try? candidate.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { return nil }
            attachments[target] = candidate
            return nil
        }

        // Its deck: the one a manifest named, or one named after it.
        let deckFile = deckURL ?? url.deletingPathExtension().appendingPathExtension("lampdeck")
        var deck: LampWritingImportDeckFile?
        if FileManager.default.fileExists(atPath: deckFile.path) {
            deck = LampWritingImportDeckFile(
                // A deck the manifest names is reported where it is, so two
                // of one name in different folders keep paths of their own.
                path: deckURL == nil
                    ? (path as NSString).deletingLastPathComponent + "/" + deckFile.lastPathComponent
                    : root.lastPathComponent + "/" + relativePath(of: deckFile, in: root),
                data: try Data(contentsOf: deckFile),
                assetsDirectory: deckFile.deletingLastPathComponent()
            )
        }
        return LampWritingImportFile(
            path: path,
            markdown: text,
            modified: values?.contentModificationDate,
            created: values?.creationDate,
            ancestry: ancestry,
            attachments: attachments,
            deck: deck,
            workspace: workspace
        )
    }

    /// The id a writing takes from its path when it gives none: the same path
    /// gives the same id, on any Mac, in any case.
    public static func derivedID(path: String) -> String {
        let normalized = path.precomposedStringWithCanonicalMapping.lowercased()
        var bytes = Array(SHA256.hash(data: Data(("lamp-writing-import\u{0}" + normalized).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let parts = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { range in
            String(hex[hex.index(hex.startIndex, offsetBy: range.lowerBound)..<hex.index(hex.startIndex, offsetBy: range.upperBound)])
        }
        return parts.joined(separator: "-")
    }

    /// The other paths a file's id may have been made from at an earlier
    /// import: shorter, as when it was imported from a folder inside this
    /// one, or alone; and longer, from a folder above. Shorter first, then
    /// longer, each nearest first. Never fewer than a folder and a name.
    static func earlierPaths(of path: String, ancestry: [String]) -> [String] {
        let components = path.split(separator: "/").map(String.init)
        var paths: [String] = []
        if components.count > 2 {
            for drop in 1...(components.count - 2) {
                paths.append(components.dropFirst(drop).joined(separator: "/"))
            }
        }
        for count in ancestry.indices.map({ $0 + 1 }) {
            paths.append((ancestry.prefix(count).reversed() + components).joined(separator: "/"))
        }
        return paths
    }

    // MARK: - Reading one file

    /// One writing read from a file, before it is compared with the library.
    struct Candidate {
        var key: String
        var path: String
        var writing: LampDevotional?
        var writingID: String
        var idDerived: Bool
        var title: String
        var errors: [String] = []
        var warnings: [String] = []
        var normalized: [String] = []
        /// Added to the path a derived id is made from: a writing's place in
        /// a Lamp export holding several.
        var identitySuffix = ""
        var ancestry: [String] = []
        /// Pictures and recordings the text links to, found beside the file.
        var found: [FoundMedia] = []
        /// The same, named once the writing's id is settled.
        var media: [LampWritingImportMedia] = []
        var deck: LampWritingImportDeckFile?
        /// Links made to other writings: the writing linked to, each link's
        /// place among all the links to it, and the link as written.
        var links: [LampExactID: [Int: String]] = [:]
        /// The documents and sources its manifest entry names.
        var workspace: LampWritingImportWorkspaceFiles?
        /// The file holds other writings too, so its workspace files belong
        /// to none of them.
        var workspaceInSeveral = false
    }

    struct FoundMedia: Equatable, Sendable {
        let target: String
        let url: URL
        let type: LampMediaType
        let alt: String?
    }

    static let knownKeys: Set<String> = [
        "id", "title", "subtitle", "author", "date", "category", "tags", "summary",
        "created", "lastmodified", "source", "series", "keyscriptures",
    ]

    static func candidates(from file: LampWritingImportFile) -> [Candidate] {
        let filename = ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension
        if let readError = file.readError {
            var candidate = Candidate(
                key: file.path, path: file.path, writing: nil,
                writingID: derivedID(path: file.path), idDerived: true, title: filename,
                errors: [readError]
            )
            candidate.workspace = file.workspace
            return [candidate]
        }
        let lines = LampPersonalMarkdownDocument.frontmatterLines(in: file.markdown)
        var metadata: [String: String] = [:]
        var body = file.markdown
        var frontmatter: LampDevotionalFrontmatter?
        var warnings: [String] = []

        if let lines {
            let document = LampPersonalMarkdownDocument.frontmatter(in: file.markdown)
            body = document.body
            let structured = LampDevotionalFrontmatter(lines: lines)
            frontmatter = structured
            for (key, value) in structured.values { metadata[key] = value }
            let unknown = lines.compactMap { line -> String? in
                guard line.first?.isWhitespace == false, !line.hasPrefix("#"),
                      let separator = line.firstIndex(of: ":") else { return nil }
                let key = line[..<separator].trimmingCharacters(in: .whitespaces)
                return knownKeys.contains(key.lowercased()) ? nil : key
            }
            if !unknown.isEmpty {
                warnings.append("Front matter key\(unknown.count == 1 ? "" : "s") \(unknown.joined(separator: ", ")) \(unknown.count == 1 ? "is" : "are") not part of a writing and \(unknown.count == 1 ? "was" : "were") left out.")
            }
            for entry in structured.unresolvedScriptures {
                warnings.append("Key scripture “\(entry)” is not a reference Lamp can read, so it was left out.")
            }
        } else if file.markdown.hasPrefix("---\n") {
            warnings.append("The file starts with --- but its front matter is never closed, so it was read as prose.")
        } else if isLampMarkdownExport(body) {
            var found = exportCandidates(from: file, body: body, filename: filename)
            if !found.isEmpty {
                found[0].workspace = file.workspace
                found[0].workspaceInSeveral = found.count > 1
            }
            return found
        }

        var candidate = Candidate(
            key: file.path, path: file.path, writing: nil,
            writingID: "", idDerived: false, title: ""
        )
        candidate.warnings = warnings
        candidate.workspace = file.workspace

        // The title: the front matter's, else a heading the file opens with,
        // else the file's name, which is said.
        var title = metadata["title"]?.trimmingCharacters(in: .whitespaces) ?? ""
        if let heading = leadingTitleHeading(in: body) {
            if title.isEmpty {
                title = heading.title
                body = heading.rest
                candidate.normalized.append("Title taken from the heading the file opens with.")
            } else if heading.title == title {
                body = heading.rest
                candidate.normalized.append("Removed the opening heading, which repeated the title.")
            }
        }
        if title.isEmpty {
            title = filename
            candidate.warnings.append("No title in the file, so its name, “\(filename)”, is the title.")
        }
        candidate.title = title

        if let id = metadata["id"]?.trimmingCharacters(in: .whitespaces), !id.isEmpty {
            candidate.writingID = id
            if !LampModuleIdentifier.isValid(id) {
                candidate.errors.append("The id “\(id)” may use \(LampModuleIdentifier.advice).")
            }
        } else {
            candidate.writingID = derivedID(path: file.path)
            candidate.idDerived = true
            candidate.ancestry = file.ancestry
        }

        let content = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            candidate.errors.append("The writing has no text.")
            return [candidate]
        }

        var lowercased: [String: String] = [:]
        for (key, value) in metadata { lowercased[key.lowercased()] = value }
        let draft = LampPersonalMarkdownParser.devotional(
            title: title, content: content, metadata: lowercased, frontmatter: frontmatter
        )
        if let written = lowercased["category"]?.trimmingCharacters(in: .whitespaces),
           !written.isEmpty, let category = draft.category, category != written {
            candidate.normalized.append("Category “\(written)” filed as “\(category)”.")
        }
        if let date = draft.date, !isISODate(date) {
            candidate.warnings.append("The date “\(date)” is not YYYY-MM-DD; it is kept as written.")
        }
        var created = file.created
        var modified = file.modified
        for (key, name) in [("created", "created"), ("lastmodified", "lastModified")] {
            guard let value = lowercased[key]?.nilIfEmpty else { continue }
            guard let date = timestamp(value) else {
                candidate.warnings.append("\(name) “\(value)” is not a date Lamp can read; the file's own date is used.")
                continue
            }
            if key == "created" { created = date } else { modified = date }
        }
        candidate.writing = LampDevotional(
            id: candidate.writingID,
            moduleID: "personal-devotionals",
            moduleName: "My Writing",
            title: draft.title,
            subtitle: draft.subtitle,
            author: draft.author,
            date: draft.date,
            tags: draft.tags,
            category: draft.category,
            seriesName: draft.seriesName,
            seriesOrder: draft.seriesOrder,
            keyScriptures: draft.keyScriptures,
            summary: draft.summary,
            content: draft.content,
            footnotes: draft.footnotes,
            created: created,
            lastModified: modified,
            isEditable: true
        )
        attachMedia(&candidate, from: file)
        candidate.deck = file.deck
        check(&candidate)
        return [candidate]
    }

    /// Lamp's own Markdown export of writing: a title heading, then each
    /// writing under `##`, ruled off from the next. One writing exported
    /// alone has no rule, so it is known by the details Lamp writes under its
    /// heading (`**Author:** …`, `> **Summary:** …`). A file of the writer's
    /// own that opens `# Title` then `## Section` has neither, and is one
    /// writing.
    static func isLampMarkdownExport(_ body: String) -> Bool {
        var fence = LampMarkdownCodeFence()
        var lines: [String] = []
        for line in body.components(separatedBy: "\n") where !fence.contains(line) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { lines.append(trimmed) }
        }
        guard lines.count >= 3, lines[0].hasPrefix("# ") else { return false }
        if lines[1] == "---" { return lines[2].hasPrefix("## ") }
        guard lines[1].hasPrefix("## ") else { return false }
        // Where Lamp writes them: the line straight under the heading, or
        // under its italic subtitle. Prose there first means it is not.
        var next = lines.dropFirst(2).makeIterator()
        guard var line = next.next() else { return false }
        if line.hasPrefix("*"), !line.hasPrefix("**"), line.hasSuffix("*"), let after = next.next() {
            line = after
        }
        return line.range(
            of: #"^(\*\*(Author|Date|Tags|Category|Series|Series Order|Scripture):\*\*|> \*\*Summary:\*\*)"#,
            options: .regularExpression
        ) != nil
    }

    private static func exportCandidates(
        from file: LampWritingImportFile, body: String, filename: String
    ) -> [Candidate] {
        let drafts: [LampPersonalMarkdownParser.DevotionalDraft]
        do {
            drafts = try LampPersonalMarkdownParser.devotionals(from: body, filename: filename)
        } catch {
            return [Candidate(
                key: file.path, path: file.path, writing: nil,
                writingID: derivedID(path: file.path), idDerived: true, title: filename,
                errors: ["\(error.localizedDescription)"]
            )]
        }
        var seen: [String: Int] = [:]
        return drafts.enumerated().map { index, draft in
            seen[draft.title, default: 0] += 1
            let occurrence = seen[draft.title]!
            let suffix = "#" + draft.title + (occurrence > 1 ? "#\(occurrence)" : "")
            var candidate = Candidate(
                key: index == 0 ? file.path : file.path + "#\(index + 1)",
                path: file.path, writing: nil,
                writingID: derivedID(path: file.path + suffix), idDerived: true, title: draft.title
            )
            candidate.identitySuffix = suffix
            candidate.ancestry = file.ancestry
            candidate.normalized.append("Read as one of \(drafts.count) writings in a Lamp Markdown export.")
            candidate.writing = LampDevotional(
                id: candidate.writingID,
                moduleID: "personal-devotionals",
                moduleName: "My Writing",
                title: draft.title,
                subtitle: draft.subtitle,
                author: draft.author,
                date: draft.date,
                tags: draft.tags,
                category: draft.category,
                seriesName: draft.seriesName,
                seriesOrder: draft.seriesOrder,
                keyScriptures: draft.keyScriptures,
                summary: draft.summary,
                content: draft.content,
                footnotes: draft.footnotes,
                created: file.created,
                lastModified: file.modified,
                isEditable: true
            )
            attachMedia(&candidate, from: file)
            check(&candidate)
            return candidate
        }
    }

    /// `# Title` as the first thing in the file.
    static func leadingTitleHeading(in body: String) -> (title: String, rest: String)? {
        var lines = body.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        guard let first = lines.first, first.hasPrefix("# ") else { return nil }
        let title = String(first.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (title, lines.dropFirst().joined(separator: "\n"))
    }

    // MARK: - Checks on the text

    private static let libraryMediaLink = try! NSRegularExpression(
        pattern: #"\]\((lamp-media://[^)\s]*)(?:\s[^)]*)?\)"#
    )
    private static let htmlTag = try! NSRegularExpression(
        pattern: #"</?([a-zA-Z][a-zA-Z0-9]*)(?:\s[^<>]*)?/?>"#
    )
    private static let footnoteMarker = try! NSRegularExpression(pattern: #"\[\^([^\]\s]+)\](?!:)"#)

    /// The Lamp links a reader of `content` can tap, as that reader holds
    /// them, each once by its bytes, in reading order: read by core's one
    /// reader (`LampProse`), not by a capture of the Markdown. A capture was
    /// a reading of its own: it refused a link a reader opens (`&amp;`
    /// before `sv`, a `)` in a value) and passed one a reader follows
    /// (titled, reference-style). As `String`s, two spellings of one name
    /// were one, and the second, which the route refuses, went unread
    /// (found by Codex), so each is told apart by its bytes.
    static func lampLinks(drawnIn content: String) -> [URL] {
        var seen = Set<[UInt8]>()
        return LampProse.links(in: LampProse.blocks(content, options: .writing))
            .filter { LampApplicationLink.isLampLink($0) && seen.insert(Array($0.absoluteString.utf8)).inserted }
    }

    /// Why a Lamp link a reader can tap is refused, if it is: the route
    /// opens no place from it, or it names a verse the Bible does not have.
    static func linkProblem(_ url: URL) -> String? {
        let link = url.absoluteString
        guard let parsed = LampApplicationLink(url: url) else {
            return "\(link) is not a link Lamp can open."
        }
        let references: [Int]
        switch parsed {
        case .verse(let reference, let end, _), .reading(let reference, let end, _):
            references = [reference] + (end.map { [$0] } ?? [])
        case .reader(let reference, _):
            references = reference.map { [$0] } ?? []
        case .commentaryPassage(_, let reference, let end, _, _, _):
            // A note on a passage the Bible has, as a verse link is
            // checked. Found by Codex.
            references = [reference] + (end.map { [$0] } ?? [])
        default:
            references = []
        }
        if let bad = references.first(where: { !isCanonicalVerse($0) }) {
            return "\(link) names \(bad), which is not a verse in the Bible."
        }
        return nil
    }

    static func check(_ candidate: inout Candidate) {
        guard let writing = candidate.writing else { return }
        let prose = proseOutsideCode(writing.content)
        let range = NSRange(prose.startIndex..., in: prose)
        func captures(_ expression: NSRegularExpression) -> [String] {
            expression.matches(in: prose, range: range).compactMap {
                Range($0.range(at: 1), in: prose).map { String(prose[$0]) }
            }
        }

        // The links its reader draws, each checked once by its bytes, in
        // reading order (decision 0073).
        for url in lampLinks(drawnIn: writing.content) {
            if let problem = linkProblem(url) { candidate.errors.append(problem) }
        }
        let libraryMedia = Set(captures(libraryMediaLink)).sorted()
        if !libraryMedia.isEmpty {
            candidate.errors.append("These name media inside another Lamp library, not files here: \(libraryMedia.joined(separator: ", ")).")
        }
        var tags: [String] = []
        // The style tags are Lamp's own: underline, which Markdown has no
        // syntax for, is stored as `<u>`, the editor writes `<strong>`,
        // `<em>` or `<s>` where Markdown's marks would not read back, and
        // every reader draws them (LampProse.styleTag).
        for tag in captures(htmlTag).map({ $0.lowercased() })
            where LampProse.styleTag("<\(tag)>") == nil && !tags.contains(tag) {
            tags.append(tag)
        }
        if !tags.isEmpty {
            candidate.warnings.append("Contains HTML (\(tags.prefix(6).map { "<\($0)>" }.joined(separator: ", "))). Writing in Lamp is Markdown: make it a heading, list or quotation to be sure it shows as meant.")
        }

        let defined = Set(LampDevotionalFootnotes.numbered(
            content: writing.content, footnotes: writing.footnotes
        ).footnotes.map(\.label))
        let missing = Set(captures(footnoteMarker)).subtracting(defined).sorted()
        if !missing.isEmpty {
            candidate.warnings.append("Footnote \(missing.map { "[^\($0)]" }.joined(separator: ", ")) \(missing.count == 1 ? "has" : "have") no definition.")
        }
    }

    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp",
    ]
    static let audioExtensions: Set<String> = [
        "m4a", "mp3", "wav", "aac", "aif", "aiff", "caf", "flac",
    ]

    static func mediaType(of target: String) -> LampMediaType? {
        let ext = ((target.split(separator: "#").first.map(String.init) ?? target) as NSString)
            .pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .image }
        if audioExtensions.contains(ext) { return .audio }
        return nil
    }

    /// A link to a file beside this one, not a web address, an anchor, a
    /// Lamp link or a path from the top of the disk.
    static func isRelativeLink(_ target: String) -> Bool {
        !target.isEmpty && !target.hasPrefix("#") && !target.hasPrefix("/")
            && !target.contains("://") && !target.hasPrefix("mailto:")
    }

    /// A relative link from a file at `path`, as a path in the same terms.
    static func resolve(_ target: String, from path: String) -> String {
        var parts = path.split(separator: "/").dropLast().map(String.init)
        for component in (target.removingPercentEncoding ?? target).split(separator: "/") {
            switch component {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() } else { return "../" + target }
            default: parts.append(String(component))
            }
        }
        return parts.joined(separator: "/")
    }

    /// A code span: a run of backticks, then anything up to the same run,
    /// across a line break but not a blank line.
    private static let inlineCode = try! NSRegularExpression(
        pattern: #"(`+)(?:(?!\n[ \t]*\n)[\s\S])+?\1"#
    )
    private static let markdownLink = try! NSRegularExpression(
        pattern: #"(!?)\[([^\]]*)\]\(([^)\s]+)\)"#
    )

    /// A link to one of a writing's own files, in every form the phone's
    /// editor finds one: brackets in its words, angle brackets about its
    /// address, a title. One left unfinished ends with its line, or where
    /// another link begins.
    static let mediaLink = try! NSRegularExpression(
        pattern: #"(!?)\[((?:[^\[\]]++|\[[^\[\]]*+\])*+)\]\(\s*<?((?:media/|lamp-media://)(?:(?!\]\()[^)\n])+?)>?(?:[ \t]+"(?:\\.|[^"\\\n])*")?\)"#
    )

    enum LinkReplacement {
        case target(String), whole(String)
    }

    /// Calls `transform` with each `link` in `text` that is outside `code`, in
    /// reading order, and puts what it returns in the place of the target or
    /// of the whole link. `between` is given the text around the links.
    static func replacing(
        _ link: NSRegularExpression, in text: String, outside code: [NSRange] = [], between: (String) -> Void = { _ in },
        _ transform: (_ isImage: Bool, _ label: String, _ target: String) -> LinkReplacement?
    ) -> String {
        let source = text as NSString
        var result = ""
        var end = 0
        func pass(to next: Int) {
            let skipped = source.substring(with: NSRange(location: end, length: next - end))
            between(skipped)
            result += skipped
        }
        for match in link.matches(in: text, range: NSRange(location: 0, length: source.length))
        where !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
            pass(to: match.range.location)
            let whole = source.substring(with: match.range)
            let target = match.range(at: 3)
            switch transform(
                match.range(at: 1).length > 0, source.substring(with: match.range(at: 2)), source.substring(with: target)
            ) {
            case .whole(let words): result += words
            case .target(let address):
                let inside = NSRange(location: target.location - match.range.location, length: target.length)
                result += (whole as NSString).replacingCharacters(in: inside, with: address)
            case nil: result += whole
            }
            end = NSMaxRange(match.range)
        }
        pass(to: source.length)
        return result
    }

    /// Calls `transform` with each link outside code — whether it is a
    /// picture, its text, and its target — and puts any target it returns in
    /// the link's place. Fenced blocks are left whole, and so is inline code,
    /// which may run across a line break within its paragraph.
    static func rewritingLinks(
        in content: String,
        _ transform: (_ isImage: Bool, _ label: String, _ target: String) -> String?
    ) -> String {
        guard content.contains("](") else { return content }
        // The text in runs: fenced code kept apart from the prose around it.
        var runs: [(text: String, isCode: Bool)] = []
        var fence = LampMarkdownCodeFence()
        for line in content.components(separatedBy: "\n") {
            let isCode = fence.contains(line)
            if let last = runs.last, last.isCode == isCode {
                runs[runs.count - 1].text += "\n" + line
            } else {
                runs.append((line, isCode))
            }
        }
        return runs.map { run -> String in
            guard !run.isCode, run.text.contains("](") else { return run.text }
            let whole = NSRange(location: 0, length: (run.text as NSString).length)
            let code = inlineCode.matches(in: run.text, range: whole).map(\.range)
            return replacing(markdownLink, in: run.text, outside: code) { transform($0, $1, $2).map(LinkReplacement.target) }
        }.joined(separator: "\n")
    }

    /// The pictures and recordings a writing's text links to, found in the
    /// folder. One that is not there rejects the file.
    static func attachMedia(_ candidate: inout Candidate, from file: LampWritingImportFile) {
        guard let writing = candidate.writing else { return }
        var found: [FoundMedia] = []
        var missing: [String] = []
        _ = rewritingLinks(in: writing.content) { _, label, target in
            guard isRelativeLink(target) else { return nil }
            let type = mediaType(of: target)
            guard type != nil || target.hasPrefix("media/") else { return nil }
            guard let url = file.attachments[target], let kind = type ?? mediaType(of: url.lastPathComponent) else {
                if !missing.contains(target) { missing.append(target) }
                return nil
            }
            if !found.contains(where: { $0.target == target }) {
                let alt = label.trimmingCharacters(in: .whitespaces)
                found.append(FoundMedia(target: target, url: url, type: kind, alt: alt.isEmpty ? nil : alt))
            }
            return nil
        }
        if !missing.isEmpty {
            candidate.errors.append("Pictures or recordings not found in the folder: \(missing.joined(separator: ", ")). A document passed in, rather than a folder, cannot bring them.")
        }
        candidate.found = found
    }

    /// Names each picture and recording in the text as Lamp names media,
    /// `media/<id>`. The id is made from the writing's id, the link and the
    /// file's bytes: the same picture in the same writing has the same id
    /// however the folder was chosen, so a second import reads as unchanged,
    /// and a picture replaced under the same name has a new one, so it comes
    /// in.
    static func nameMedia(_ candidate: inout Candidate) {
        guard let writing = candidate.writing, !candidate.found.isEmpty else { return }
        var names: [String: LampWritingImportMedia] = [:]
        for item in candidate.found {
            guard let bytes = try? Data(contentsOf: item.url) else {
                candidate.errors.append("\(item.target) cannot be read.")
                return
            }
            let fingerprint = fingerprint(bytes)
            names[item.target] = LampWritingImportMedia(
                id: derivedID(path: "media\u{0}\(candidate.writingID)\u{0}\(item.target)\u{0}\(fingerprint.prefix(16))"),
                url: item.url, type: item.type, alt: item.alt, fingerprint: fingerprint
            )
        }
        candidate.media = candidate.found.compactMap { names[$0.target] }
        let content = rewritingLinks(in: writing.content) { _, _, target in
            names[target].map { "media/\($0.id)" }
        }
        if content != writing.content {
            candidate.writing = writing.withContent(content)
        }
    }

    /// The prose with fenced code taken out, so examples in a code block are
    /// not checked as the writing's own links.
    private static func proseOutsideCode(_ content: String) -> String {
        var fence = LampMarkdownCodeFence()
        return content.components(separatedBy: "\n")
            .filter { !fence.contains($0) }
            .joined(separator: "\n")
    }

    static func isCanonicalVerse(_ reference: Int) -> Bool {
        let book = reference / 1_000_000
        let chapter = (reference / 1_000) % 1_000
        let verse = reference % 1_000
        guard let counts = LampCanonicalBooks.book(book)?.verseCounts,
              counts.indices.contains(chapter - 1) else { return false }
        return verse >= 0 && verse <= counts[chapter - 1]
    }

    static func isISODate(_ value: String) -> Bool {
        value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    /// ISO 8601 with or without a time, or seconds since 1970.
    static func timestamp(_ value: String) -> Date? {
        if let seconds = Int(value) { return Date(timeIntervalSince1970: TimeInterval(seconds)) }
        let full = ISO8601DateFormatter()
        if let date = full.date(from: value) { return date }
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = full.date(from: value) { return date }
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        return day.date(from: value)
    }
}

extension LampDevotional {
    var effectiveFootnotes: String? {
        footnotesBeyondBody(blocks: contentJSON)
    }

    private func footnotesBeyondBody(blocks: String?) -> String? {
        LampDevotionalFootnotes.fieldRepeatsBody(footnotes: footnotes, content: content, contentJSON: blocks)
            ? nil : footnotes
    }

    func sameFootnotes(as other: LampDevotional) -> Bool {
        // A text edit can leave the field unchanged. Compare repeats against
        // plain text so missing blocks alone cannot turn one into an edit.
        Self.sameFootnotes(footnotes, other.footnotes)
            || Self.sameFootnotes(footnotesBeyondBody(blocks: nil), other.footnotesBeyondBody(blocks: nil))
    }

    private static func sameFootnotes(_ left: String?, _ right: String?) -> Bool {
        guard let left, let right else {
            // Even a literal "null" can be someone's footnote.
            return (left ?? right)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        }
        if LampExactID.same(left, right) { return true }
        // Markdown labels are byte keys. The JSON comparison falls back
        // to Swift text equality for prose, which folds Unicode spellings.
        if left.contains("[^"), !LampDevotionalFootnotes.definitions(in: left).definitions.isEmpty { return false }
        return LampSyncJSONComparison.sameValue(left, right)
    }

    /// The fields a person writes that differ from `other`'s, by name. An
    /// empty field and a missing one are the same: export leaves out empty
    /// fields, so writing that stored "" must still match its own copy coming
    /// back. Import and sync compare with this one list, so they cannot drift.
    func differingAuthoredFields(from other: LampDevotional) -> [String] {
        func same(_ a: String?, _ b: String?) -> Bool {
            a?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                == b?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        var fields: [String] = []
        if Self.storedTitle(title) != Self.storedTitle(other.title) { fields.append("title") }
        if !same(subtitle, other.subtitle) { fields.append("subtitle") }
        if !same(author, other.author) { fields.append("author") }
        if !same(date, other.date) { fields.append("date") }
        if Self.storedTags(tags) != Self.storedTags(other.tags) { fields.append("tags") }
        if !same(category, other.category) { fields.append("category") }
        if !same(seriesName, other.seriesName) { fields.append("series") }
        if seriesOrder != other.seriesOrder { fields.append("series order") }
        if keyScriptures != other.keyScriptures { fields.append("key scriptures") }
        if !same(summary, other.summary) { fields.append("summary") }
        if content != other.content { fields.append(Self.textField) }
        if !sameFootnotes(as: other) { fields.append(Self.footnotesField) }
        return fields
    }

    /// The title a save stores. A read also maps the legacy title
    /// "Untitled Devotional" to "Untitled" for display.
    public static func storedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
    }

    /// Tags as the library stores them: each trimmed, blank ones dropped.
    public static func storedTags(_ tags: [String]) -> [String] {
        tags.compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
    }

    static let textField = "text"
    static let footnotesField = "footnotes"
    /// The fields that are the writing itself rather than its details.
    static let bodyFields: Set<String> = [textField, footnotesField]
}

extension LampDevotional {
    /// The same writing with other text.
    func withContent(_ newContent: String) -> LampDevotional {
        withBody(content: newContent, contentJSON: nil, footnotes: footnotes)
    }

    func withBody(content: String, contentJSON: String?, footnotes: String?) -> LampDevotional {
        LampDevotional(
            id: id, moduleID: moduleID, moduleName: moduleName, title: title,
            subtitle: subtitle, author: author, date: date, tags: tags, category: category,
            seriesName: seriesName, seriesOrder: seriesOrder, keyScriptures: keyScriptures,
            summary: summary, content: content, contentJSON: contentJSON, footnotes: footnotes,
            mediaJSON: mediaJSON, created: created, lastModified: lastModified, isEditable: isEditable
        )
    }

    /// The same writing under another id.
    func withID(_ newID: String, in collection: String? = nil) -> LampDevotional {
        LampDevotional(
            id: newID, moduleID: collection ?? moduleID, moduleName: moduleName, title: title,
            subtitle: subtitle, author: author, date: date, tags: tags, category: category,
            seriesName: seriesName, seriesOrder: seriesOrder, keyScriptures: keyScriptures,
            summary: summary, content: content, contentJSON: contentJSON, footnotes: footnotes,
            mediaJSON: mediaJSON, created: created, lastModified: lastModified, isEditable: isEditable
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
