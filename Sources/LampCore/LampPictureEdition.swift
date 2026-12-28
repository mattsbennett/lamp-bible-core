import Foundation
import LampModuleKit

/// A bundled dictionary's edition with pictures, which Lamp offers as a
/// download. It has the dictionary's own ID, and its text names the pictures,
/// which the bundled text doesn't. Installed, it is read in place of the
/// bundled one.
///
/// Whether one is offered is read from the modules, never stored: a
/// dictionary installed any way, by a download, by hand or by sync, is the
/// reader's own copy, and Lamp puts nothing over it.
public struct LampPictureEdition: Identifiable, Equatable, Sendable {
    /// Offered in every country, so its storefronts are never asked about.
    public let download: LampOfferedModule
    public let pictureCount: Int

    public var moduleID: String { download.id }
    public var id: String { moduleID }

    public init(download: LampOfferedModule, pictureCount: Int) {
        self.download = download
        self.pictureCount = pictureCount
    }

    public static let fauna = published(
        "ubs_fauna", name: "Animals in the Bible", pictures: 153, size: 64_074_375,
        sha256: "1841587c9bd4edf3580e5077e31087fd188fd6004a088fdf94a0ca913c8fd194"
    )
    public static let flora = published(
        "ubs_flora", name: "Plants and Trees in the Bible", pictures: 198, size: 104_316_480,
        sha256: "105bcd8ee5b59f0e386e5f2ee551b4efe21ad7ed22600b38e24c9608c6416719"
    )
    public static let realia = published(
        "ubs_realia", name: "Human-made Things in the Bible", pictures: 282, size: 109_271_542,
        sha256: "bae20122e579be2ed06ed605ce945ef4ac04fe7982f5112a04c89d83312d3535"
    )

    public static let all = [fauna, flora, realia]

    /// The files of this release never change. A new edition is published in
    /// a release of its own (lamp-bible-modules, README.md, "Published
    /// downloads"), and its address, sizes and hashes are changed here.
    private static let release = "ubs-handbook-pictures-1"

    private static func published(
        _ id: String, name: String, pictures: Int, size: Int64, sha256: String
    ) -> LampPictureEdition {
        LampPictureEdition(
            download: LampOfferedModule(
                id: id, name: name, abbreviation: id, version: "1",
                url: URL(string: "https://github.com/mattsbennett/lamp-bible-web/releases/download/"
                    + "\(release)/\(id)-with-pictures.lamp")!,
                size: size, sha256: sha256, refusedStorefronts: []
            ),
            pictureCount: pictures
        )
    }

    /// The edition of the dictionary with this ID, spelled exactly.
    public static func named(_ moduleID: String) -> LampPictureEdition? {
        all.first { LampExactID.same($0.moduleID, moduleID) }
    }

    /// Whether the dictionary is here as the bundled copy alone.
    public func isOffered(
        bundledDictionaryIDs: some Sequence<String>, installedDictionaryIDs: some Sequence<String>
    ) -> Bool {
        bundledDictionaryIDs.contains { LampExactID.same($0, moduleID) }
            && !installedDictionaryIDs.contains { LampExactID.same($0, moduleID) }
    }

    /// The same, of the library's own list (`LampLibrary.installedModules`),
    /// where an installed copy stands in the bundled one's place.
    public func isOffered(among modules: [LampInstalledModule]) -> Bool {
        let dictionaries = modules.filter { $0.kind == .dictionary }
        return isOffered(
            bundledDictionaryIDs: dictionaries.filter(\.isBundled).map(\.id),
            installedDictionaryIDs: dictionaries.filter { !$0.isBundled }.map(\.id)
        )
    }
}

extension LampLibrary {
    /// Installs a picture edition the reader downloaded. Nil, and nothing
    /// changed, if an installed dictionary has exactly this ID already, even
    /// one that another library or process put there a moment ago.
    ///
    /// It doesn't ask for a bundled copy, since a library opened without the
    /// bundle, as the phone's is, knows of none. Whether to offer the edition
    /// is the caller's question (`LampPictureEdition.isOffered`).
    public func installReporting(
        pictureEdition edition: LampPictureEdition, from url: URL
    ) throws -> LampModuleInstallation? {
        struct IsInstalled: Error {}
        func check() throws {
            // Asked of the installed files, not of `installedModules`, which
            // lists one of two IDs that differ only in their Unicode spelling.
            let isInstalled = try installedDatabases().contains {
                $0.module.kind == .dictionary && LampExactID.same($0.module.id, edition.moduleID)
            }
            if isInstalled { throw IsInstalled() }
        }
        do {
            // Once before the file is unpacked, which takes a while.
            try check()
            return try installReporting(
                from: url, dating: .localImport, expectedID: edition.moduleID, expectedKind: .dictionary,
                mayInstall: check
            )
        } catch is IsInstalled {
            return nil
        }
    }
}
