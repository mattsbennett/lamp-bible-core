import Foundation
import LampModuleKit

/// The same file merge and pruning rules for the Mac author and iOS mirror.
public enum LampPresentationAssetFiles {
    /// A deck or a kept version that can't be read, whose pictures are then
    /// not known. No picture is removed until it can be, or is gone.
    public struct UnreadableDeck: LocalizedError {
        public let filename: String
        public let underlying: any Error

        public var errorDescription: String? {
            "\u{201C}\(filename)\u{201D} can\u{2019}t be read, so no unused pictures were removed. "
                + underlying.localizedDescription
        }
    }

    @discardableResult
    public static func merge(
        _ incoming: [LampPresentationAssetRevision], into directory: URL,
        fileManager: FileManager = .default
    ) throws -> Bool {
        guard !incoming.isEmpty else { return false }
        try requirePlainDirectory(directory.deletingLastPathComponent(), fileManager: fileManager)
        try requirePlainDirectory(directory, fileManager: fileManager)
        var changed = false
        for asset in incoming {
            // A published filename need not be an authored slide reference.
            // Validate the flat name before joining it to the local directory.
            guard LampPath.isComponent(asset.name), asset.name.unicodeScalars.first != ".",
                  !asset.name.unicodeScalars.contains(":"), asset.name.count <= 1_024 - "Assets/".count
            else { continue }
            let target = directory.appendingPathComponent(asset.name)
            guard (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) == nil else {
                continue
            }
            if fileManager.fileExists(atPath: target.path) {
                let values = try target.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values.isRegularFile == true,
                      LampSyncMerge.shouldReplaceFile(
                        currentData: try Data(contentsOf: target),
                        currentDate: values.contentModificationDate,
                        incomingData: asset.data, incomingDate: asset.modifiedAt
                      ) else { continue }
            }
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try asset.data.write(to: target, options: .atomic)
            try fileManager.setAttributes([.modificationDate: asset.modifiedAt], ofItemAtPath: target.path)
            changed = true
        }
        return changed
    }

    public static func prune(
        in directory: URL, referencedNames: Set<String>, fileManager: FileManager = .default
    ) throws {
        for url in try plainFiles(in: directory, fileManager: fileManager)
        where !referencedNames.contains(url.lastPathComponent) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            try fileManager.removeItem(at: url)
        }
    }

    /// The visible plain files in `directory`, a plain folder in a plain
    /// folder: what a prune may remove.
    static func plainFiles(in directory: URL, fileManager: FileManager) throws -> [URL] {
        try requirePlainDirectory(directory.deletingLastPathComponent(), fileManager: fileManager)
        try requirePlainDirectory(directory, fileManager: fileManager)
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { url in
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }

    private static func requirePlainDirectory(_ directory: URL, fileManager: FileManager) throws {
        guard (try? fileManager.destinationOfSymbolicLink(atPath: directory.path)) == nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        guard fileManager.fileExists(atPath: directory.path) else { return }
        guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }
}

public extension LampPresentationDeckStore {
    /// Removes the images no stored deck names and `keeping` doesn't give.
    /// The versions kept beside a deck count as stored.
    /// Every stored deck is decoded before any image is removed: a damaged
    /// deck is not evidence that its images are unused, so a failed read
    /// preserves them. `keeping` names images something else still needs,
    /// such as an undo that would put back a deck showing them.
    ///
    /// The folder is listed first, and `keeping` and the decks read after,
    /// and only what was listed is removed. So a holder that records its
    /// hold before its file exists is always seen: a file in the listing was
    /// made before it, and its hold before that. A file made since the
    /// listing is never touched (record 0137). What is left to remove is
    /// handed to `removing` with the means to remove each, so a holder of a
    /// name that already exists, as a still's does, can be checked for once
    /// more as the removal is made, under the holders' own lock.
    func pruneUnreferencedAssets(
        keeping: () throws -> Set<String> = { [] },
        removing: (_ unneeded: [URL], _ remove: (URL) throws -> Void) throws -> Void = { unneeded, remove in
            for url in unneeded { try remove(url) }
        },
        fileManager: FileManager = .default
    ) throws {
        guard fileManager.fileExists(atPath: decksDirectoryURL.path) else { return }
        let listed = try LampPresentationAssetFiles.plainFiles(in: assetsDirectoryURL, fileManager: fileManager)
        guard !listed.isEmpty else { return }
        var referenced = try keeping()
        let files = try fileManager.contentsOfDirectory(
            at: decksDirectoryURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension.lowercased() == LampPresentationDeckPortableLayout.deckExtension || Self.isKeptVersion($0) }
        for file in files {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            do {
                referenced.formUnion(try Self.decode(Data(contentsOf: file)).referencedAssetNames)
            } catch {
                throw LampPresentationAssetFiles.UnreadableDeck(filename: file.lastPathComponent, underlying: error)
            }
        }
        try removing(listed.filter { !referenced.contains($0.lastPathComponent) }) { url in
            // Read afresh: a URL keeps the values it was listed with.
            let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
            try fileManager.removeItem(at: url)
        }
    }
}

/// Which of a deck's files a device holds, where it need not hold them all.
///
/// A deck's videos and clips are large, and a phone presenting from a Mac's
/// remote, or reading a deck, has no need of them: without one, a slide
/// shows the picture's still. So on iPhone and iPad they are left on the
/// server unless downloading is turned on, for the app or for one deck.
/// Pictures always come down. Nothing here deletes anything synced: a file
/// a device does not want is only not fetched, or removed from that device.
public enum LampPresentationLargeAssets {
    /// The asset filenames among `decks` that are large: every file named as
    /// a picture's video or a clip.
    public static func largeNames(in decks: [LampPresentationDeck]) -> Set<String> {
        Set(decks.flatMap(\.slides).flatMap(\.blocks).flatMap { block in
            [block.video, block.clip?.assetPath].compactMap { $0 }
        }.filter(LampPresentationDeckValidator.isSafeAssetPath).compactMap { LampPath.components($0).last })
    }

    /// The asset filenames a device holds for `decks`: every one they name,
    /// but a large one only where `downloadsLarge` is on, or a deck that
    /// names it is in `decksDownloadingLarge`. A file two decks share is held
    /// while either wants it.
    public static func wanted(
        decks: [LampPresentationDeck],
        downloadsLarge: Bool,
        decksDownloadingLarge: Set<String>
    ) -> Set<String> {
        decks.reduce(into: Set<String>()) { wanted, deck in
            let names = deck.referencedAssetNames
            if downloadsLarge || decksDownloadingLarge.contains(deck.id) {
                wanted.formUnion(names)
            } else {
                wanted.formUnion(names.subtracting(largeNames(in: [deck])))
            }
        }
    }

    /// Whether the asset `name` is one a device should fetch: wanted, by
    /// the same rule.
    public static func shouldFetch(
        _ name: String,
        decks: [LampPresentationDeck],
        downloadsLarge: Bool,
        decksDownloadingLarge: Set<String>
    ) -> Bool {
        wanted(decks: decks, downloadsLarge: downloadsLarge, decksDownloadingLarge: decksDownloadingLarge)
            .contains(name)
    }

    /// The large files `deck` names that this device holds, by name and size:
    /// what "Remove Downloaded Videos" would free, short of those another
    /// deck still wants.
    public static func held(
        by deck: LampPresentationDeck,
        in directory: URL,
        fileManager: FileManager = .default
    ) -> [(name: String, bytes: Int64)] {
        largeNames(in: [deck]).sorted().compactMap { name in
            let url = directory.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true
            else { return nil }
            return (name, Int64(values.fileSize ?? 0))
        }
    }
}
