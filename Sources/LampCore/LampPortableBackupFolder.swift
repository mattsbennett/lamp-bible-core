import Foundation
import LampModuleKit

/// The portable folder can hold a whole library. Enumerate paths once
/// and let each importer read its own file, leaving media on disk.
struct LampPortableBackupFolder {
    private typealias Layout = LampPortableBackupLayout

    // Version 1 counts files without identifying them. A previous backup
    // and a reader's own files must both survive a destination collision.
    static func checkDestination(_ directory: URL, fileManager: FileManager) throws {
        let reserved = Set([
            Layout.manifestPath, Layout.modulesDirectory, Layout.editableModulesDirectory,
            Layout.studyDirectory, Layout.devotionalsDirectory, Layout.mediaDirectory,
            LampPath.components(Layout.deletionLedgerPath)[0]
        ].map(LampBookMediaFiles.fileSystemKey))
        for name in try fileManager.contentsOfDirectory(atPath: directory.path)
            where reserved.contains(LampBookMediaFiles.fileSystemKey(name)) {
            throw LampLibraryError.backupDestinationInUse
        }
    }

    private(set) var installed: [URL] = []
    private(set) var editable: [URL] = []
    private(set) var study: [URL] = []
    private(set) var writings: [URL] = []
    private(set) var ledger: URL?
    private var media: [(source: URL, path: String)] = []

    init(directory: URL, fileManager: FileManager) throws {
        var failure: Error?
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let files = fileManager.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys),
            errorHandler: { _, error in failure = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }
        var manifest: LampPortableBackupManifest?
        for case let url as URL in files {
            try Task.checkCancellation()
            guard let path = LampPath.relativePath(of: url, under: directory) else { throw CocoaError(.fileReadInvalidFileName) }
            let parts = LampPath.components(path)
            guard let folder = parts.first else { continue }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
            if folder != Layout.mediaDirectory, url.lastPathComponent.hasPrefix(".") {
                if values.isDirectory == true { files.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true else { continue }
            if path == Layout.manifestPath {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                manifest = try decoder.decode(LampPortableBackupManifest.self, from: Data(contentsOf: url))
                try manifest?.validate()
            } else if path == Layout.deletionLedgerPath {
                ledger = url
            } else if parts.count > 1 {
                switch (folder, url.pathExtension.lowercased()) {
                case (Layout.modulesDirectory, "lamp"): installed.append(url)
                case (Layout.editableModulesDirectory, "lamp"): editable.append(url)
                case (Layout.studyDirectory, "json"): study.append(url)
                case (Layout.devotionalsDirectory, "json"): writings.append(url)
                case (Layout.mediaDirectory, _): media.append((url, path))
                default: break
                }
            }
        }
        if let failure { throw failure }
        guard let manifest else { throw LampSyncArchive.ArchiveError.missingBackupManifest }
        guard manifest.summary.moduleCount == installed.count + editable.count else {
            throw LampPortableBackupManifest.ManifestError.invalidCounts
        }
        installed.sort { $0.path < $1.path }
        editable.sort { $0.path < $1.path }
        study.sort { $0.path < $1.path }
        writings.sort { $0.path < $1.path }
    }

    func restoreMedia(to root: URL, fileManager: FileManager) throws {
        for (source, path) in media {
            try Task.checkCancellation()
            let target = root.appendingPathComponent(path)
            guard LampSyncLocalWork.isReachedWithoutALink(target, from: root.standardizedFileURL, fileManager: fileManager)
            else { throw CocoaError(.fileWriteNoPermission) }
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try fileManager.copyItem(at: source, to: target)
            } catch CocoaError.fileWriteFileExists {
                // Pictures are immutable at a path, as on sync.
                guard fileManager.contentsEqual(atPath: source.path, andPath: target.path)
                else { throw CocoaError(.fileWriteFileExists) }
            }
        }
    }
}
