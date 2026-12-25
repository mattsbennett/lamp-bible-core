import Foundation
import LampModuleKit

public extension LampPresentationDeckStore {
    /// The files a deck names, copied from the folder it was delivered in and
    /// waiting beside the library until the deck is about to be saved.
    struct Delivery {
        /// By the paths the deck was delivered with.
        public let imported: [String], missing: [String]
        fileprivate let store: LampPresentationDeckStore, folder: URL
        fileprivate let staged: [String: URL]

        /// The delivered file at this path, or the library's where none was.
        public func url(forAssetPath path: String) -> URL? {
            staged[path] ?? store.assetURL(forAssetPath: path)
        }

        /// Puts the files in the library and answers the deck naming them as
        /// they went in, to be saved next. Nothing shows them before that, so
        /// where the save is refused after all, the next prune takes them.
        /// One before the save would too, so `holding` is given every name
        /// the caller is to keep a prune from until then, each before its
        /// file goes in.
        /// A deck the save is sure to refuse throws here, with none put in.
        ///
        /// No file already there is replaced. Sync takes a picture as never
        /// changing under its name, and an undo, a draft or another deck can
        /// be showing the old one. A file with other bytes than the one of
        /// its name has a name of its own, made from its bytes, so
        /// delivering it again changes nothing.
        public func place(
            for deck: LampPresentationDeck, holding: (_ names: Set<String>) -> Void
        ) throws -> LampPresentationDeck {
            try place(for: deck, holding: holding, beforeMoving: nil)
        }

        /// `beforeMoving` runs with each file staged and about to go in, for
        /// a test to look then.
        internal func place(
            for deck: LampPresentationDeck, holding: (_ names: Set<String>) -> Void, beforeMoving: (@Sendable (URL) -> Void)?
        ) throws -> LampPresentationDeck {
            let errors = LampPresentationDeckValidator.errors(in: deck)
            guard errors.isEmpty else { throw LampPresentationDeckStoreError.invalidDeck(errors) }
            try store.refusingAnothersFile(for: deck)
            // In the delivery's own folder, so what a stop leaves goes with it
            // at the next launch. By this name, since one put beside its place
            // on another volume is named after it, and has to be hidden there.
            let placement = LampExclusivePlacement(
                stagingFolder: folder.appendingPathComponent(LampSyncLibrarySide.stagingFolderName, isDirectory: true),
                beforeMoving: beforeMoving
            )
            var renamed: [String: String] = [:], names = deck.referencedAssetNames
            holding(names)
            for (path, file) in staged.sorted(by: { $0.key < $1.key }) {
                func goesIn(as path: String) throws -> Bool {
                    guard let place = store.assetURL(forAssetPath: path) else { return false }
                    if case .leftAlone = try placement.place(copyOf: file, at: place) { return false }
                    return true
                }
                if try goesIn(as: path) { continue }
                let digest = try LampSyncContentRevision.digest(forFileAt: file).prefix(12)
                let whole = path as NSString, ending = whole.pathExtension
                let own = "\(whole.deletingPathExtension)-\(digest)" + (ending.isEmpty ? "" : ".\(ending)")
                names.insert((own as NSString).lastPathComponent)
                holding(names)
                guard try goesIn(as: own) else {
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: own])
                }
                renamed[path] = own
            }
            return deck.renamingAssets(renamed)
        }

        /// Takes away what wasn't placed.
        public func discard() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Copies the files a deck names from the folder it was delivered in, and
    /// says which weren't there. Nothing in the library changes before
    /// `Delivery.place(for:holding:)`.
    ///
    /// An agent writing a deck cannot put files in the library — it is told not
    /// to, and the path is not its to know — so it leaves them in an `Assets`
    /// folder next to the deck and Lamp brings them in. Only paths the deck
    /// actually references are copied, and only safe ones, so the folder cannot
    /// be used to write anywhere else.
    func stageAssets(
        from directory: URL, referencedBy deck: LampPresentationDeck, fileManager: FileManager = .default
    ) throws -> Delivery {
        let name = Self.deliveryPrefix + UUID().uuidString
        LampPresentationDeliveries.make(name)
        let folder = rootURL.appendingPathComponent(LampSyncLibrarySide.stagingFolderName, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        var staged: [String: URL] = [:], missing: [String] = []
        let base = directory.standardizedFileURL
        do {
            for path in Set(deck.slides.flatMap(\.assetPaths).filter(LampPresentationDeckValidator.isSafeAssetPath)).sorted() {
                let source = base.appendingPathComponent(path).standardizedFileURL
                // `isSafeAssetPath` already refuses `..`, but a symbolic link in the
                // delivered folder could still point outside it.
                let isFile = (try? source.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                guard LampPath.relativePath(of: source, under: base) != nil,
                      LampPath.relativePath(
                        of: source.resolvingSymlinksInPath(), under: base.resolvingSymlinksInPath()
                      ) != nil,
                      isFile, let place = assetURL(forAssetPath: path)
                else {
                    if !(assetURL(forAssetPath: path).map { fileManager.fileExists(atPath: $0.path) } ?? false) { missing.append(path) }
                    continue
                }
                // Its own ending, which says what kind of file it is.
                let copy = folder.appendingPathComponent("\(staged.count)-\(place.lastPathComponent)")
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                // A copy keeps Finder's Locked flag, and couldn't be removed.
                defer { LampExclusivePlacement.unlock(copy) }
                try fileManager.copyItem(at: source, to: copy)
                staged[path] = copy
            }
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
        return Delivery(imported: staged.keys.sorted(), missing: missing, store: self, folder: folder, staged: staged)
    }

    /// Removes the deliveries a stop left behind, but none this process has
    /// made. Asked at launch.
    func removeLeftDeliveries() {
        let folder = rootURL.appendingPathComponent(LampSyncLibrarySide.stagingFolderName, isDirectory: true)
        for left in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where left.lastPathComponent.hasPrefix(Self.deliveryPrefix) && !LampPresentationDeliveries.made(left.lastPathComponent) {
            // A stop can come before a copy was unlocked.
            for file in (try? FileManager.default.contentsOfDirectory(at: left, includingPropertiesForKeys: nil)) ?? [] {
                LampExclusivePlacement.unlock(file)
            }
            try? FileManager.default.removeItem(at: left)
        }
    }

    fileprivate static let deliveryPrefix = "delivery-"
}

/// The deliveries this process has made, by their folders' names.
private enum LampPresentationDeliveries {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var names: Set<String> = []

    static func make(_ name: String) { lock.withLock { _ = names.insert(name) } }
    static func made(_ name: String) -> Bool { lock.withLock { names.contains(name) } }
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
