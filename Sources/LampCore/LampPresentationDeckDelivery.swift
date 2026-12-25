import Foundation
import LampModuleKit

public extension LampPresentationDeckStore {
    /// The files a deck names, copied from the folder it was delivered in and
    /// waiting beside the library until the deck is saved.
    struct Delivery {
        /// By the paths the deck was delivered with.
        public let imported: [String], missing: [String]
        fileprivate let store: LampPresentationDeckStore, folder: URL
        fileprivate let staged: [String: URL]
        /// Where each goes that isn't in the library already, once `naming`
        /// has said what the deck calls it.
        private var destinations: [(from: URL, to: String)] = []

        fileprivate init(
            imported: [String], missing: [String], store: LampPresentationDeckStore, folder: URL, staged: [String: URL]
        ) {
            (self.imported, self.missing, self.store, self.folder, self.staged) = (imported, missing, store, folder, staged)
        }

        /// The delivered file at this path, or the library's where none was.
        public func url(forAssetPath path: String) -> URL? {
            staged[path] ?? store.assetURL(forAssetPath: path)
        }

        /// The deck with a name of its own for each file whose name another
        /// deck, or a version kept beside one, shows other bytes under. The
        /// name comes from the bytes, so delivering them again changes
        /// nothing. Said just before the save, since the library can have
        /// changed while the deck was being worked out.
        public mutating func naming(_ deck: LampPresentationDeck) throws -> LampPresentationDeck {
            destinations = []
            var renamed: [String: String] = [:], shown: Set<String>?
            for (path, file) in staged.sorted(by: { $0.key < $1.key }) {
                guard let place = store.assetURL(forAssetPath: path) else { continue }
                guard FileManager.default.fileExists(atPath: place.path) else {
                    destinations.append((file, path))
                    continue
                }
                if FileManager.default.contentsEqual(atPath: file.path, andPath: place.path) { continue }
                let names = try shown ?? store.assetNamesShown(besides: deck.id, among: staged.keys)
                shown = names
                guard names.contains(LampPresentationDeckStore.assetKey(path)) else {
                    destinations.append((file, path))
                    continue
                }
                let digest = LampSyncContentRevision.digest(for: try Data(contentsOf: file)).prefix(12)
                let whole = path as NSString, ending = whole.pathExtension
                let own = "\(whole.deletingPathExtension)-\(digest)" + (ending.isEmpty ? "" : ".\(ending)")
                renamed[path] = own
                destinations.append((file, own))
            }
            return deck.renamingAssets(renamed)
        }

        /// Puts the files in the library, the deck that names them being
        /// saved. Each replaces what is there in one step.
        public func place() throws {
            for (file, path) in destinations {
                guard let place = store.assetURL(forAssetPath: path) else { continue }
                try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                let failure = LampExclusivePlacement.Moves.system.plainRename(file.path, place.path)
                guard failure == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
            }
        }

        /// Takes away what wasn't placed.
        public func discard() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Copies the files a deck names from the folder it was delivered in, and
    /// says which weren't there. Nothing in the library changes before
    /// `Delivery.place()`, so a deck that is then refused, or a disk that
    /// fills, leaves every other deck's pictures as they were.
    ///
    /// An agent writing a deck cannot put files in the library — it is told not
    /// to, and the path is not its to know — so it leaves them in an `Assets`
    /// folder next to the deck and Lamp brings them in. Only paths the deck
    /// actually references are copied, and only safe ones, so the folder cannot
    /// be used to write anywhere else.
    func stageAssets(
        from directory: URL, referencedBy deck: LampPresentationDeck, fileManager: FileManager = .default
    ) throws -> Delivery {
        let folder = rootURL.appendingPathComponent(LampSyncLibrarySide.stagingFolderName, isDirectory: true)
            .appendingPathComponent("delivery-\(UUID().uuidString)", isDirectory: true)
        var staged: [String: URL] = [:], missing: [String] = []
        let base = directory.standardizedFileURL
        do {
            for path in Set(deck.slides.flatMap(\.assetPaths).filter(LampPresentationDeckValidator.isSafeAssetPath)).sorted() {
                let source = base.appendingPathComponent(path).standardizedFileURL
                // `isSafeAssetPath` already refuses `..`, but a symbolic link in the
                // delivered folder could still point outside it.
                let isSymbolicLink = (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
                guard LampPath.relativePath(of: source, under: base) != nil,
                      LampPath.relativePath(
                        of: source.resolvingSymlinksInPath(), under: base.resolvingSymlinksInPath()
                      ) != nil,
                      !isSymbolicLink, fileManager.fileExists(atPath: source.path), let place = assetURL(forAssetPath: path)
                else {
                    if !(assetURL(forAssetPath: path).map { fileManager.fileExists(atPath: $0.path) } ?? false) { missing.append(path) }
                    continue
                }
                // Its own ending, which says what kind of file it is.
                let copy = folder.appendingPathComponent("\(staged.count)-\(place.lastPathComponent)")
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                try fileManager.copyItem(at: source, to: copy)
                staged[path] = copy
            }
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
        return Delivery(imported: staged.keys.sorted(), missing: missing, store: self, folder: folder, staged: staged)
    }

    /// Which of these paths' files a deck other than this one shows, or a
    /// version kept beside any deck, by `assetKey`. A file that isn't a deck
    /// this Lamp can read counts as showing each name that is written in it.
    private func assetNamesShown(besides id: String, among paths: some Sequence<String>) throws -> Set<String> {
        let own = deckFileURL(for: id).lastPathComponent
        let asked = Set(paths.map { ($0 as NSString).lastPathComponent })
        var shown: Set<String> = []
        for file in try FileManager.default.contentsOfDirectory(at: decksDirectoryURL, includingPropertiesForKeys: nil) {
            let isDeck = file.pathExtension.lowercased() == LampPresentationDeckPortableLayout.deckExtension
            guard (isDeck && !Self.sameNameButForCase(file.lastPathComponent, own)) || Self.isKeptVersion(file) else { continue }
            let data = try Data(contentsOf: file)
            if let deck = try? Self.decodeUnvalidated(data) {
                shown.formUnion(deck.referencedAssetNames.map(Self.assetKey))
            } else {
                shown.formUnion(asked.filter { data.range(of: Data($0.utf8)) != nil }.map(Self.assetKey))
            }
        }
        return shown
    }

    /// A stored file by its name, as a disk that ignores case knows it.
    fileprivate static func assetKey(_ path: String) -> String {
        LampBookMediaFiles.fileSystemKey((path as NSString).lastPathComponent)
    }
}

extension LampPresentationDeck {
    /// This deck naming its files as `names` has them, by the paths it
    /// names now: each block's, and the still of a design that is drawn.
    func renamingAssets(_ names: [String: String]) -> LampPresentationDeck {
        guard !names.isEmpty else { return self }
        var deck = self
        for slide in deck.slides.indices {
            for block in deck.slides[slide].blocks.indices {
                if let name = deck.slides[slide].blocks[block].assetPath.flatMap({ names[$0] }) {
                    deck.slides[slide].blocks[block].assetPath = name
                }
                if let name = deck.slides[slide].blocks[block].video.flatMap({ names[$0] }) {
                    deck.slides[slide].blocks[block].video = name
                }
                if let name = deck.slides[slide].blocks[block].clip?.assetPath.flatMap({ names[$0] }) {
                    deck.slides[slide].blocks[block].clip?.source = name
                }
            }
            if let name = deck.slides[slide].design?.drawnStill.flatMap({ names[$0] }) {
                deck.slides[slide].design?.still = name
            }
        }
        return deck
    }
}
