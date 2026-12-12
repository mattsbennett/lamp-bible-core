import Foundation
import LampModuleKit

/// The workspace importer and Mac WebDAV adapter share the unsafe path
/// error. A translated write refusal still has to reach the retry loop.
public enum LampSyncError: LocalizedError, LampSyncRefusal {
    case unsafeArchivePath
    case unsupportedArchiveVersion
    case invalidResponse
    case httpStatus(Int)
    case remoteChanged
    case archiveConversionFailed
    case invalidModuleJSON

    public var errorDescription: String? {
        switch self {
        case .unsafeArchivePath: "The sync archive contains an unsafe file path."
        case .unsupportedArchiveVersion: "This Lamp Bible sync archive version is not supported."
        case .invalidResponse: "The sync server returned an invalid response."
        case .httpStatus(let status): "The sync server returned HTTP status \(status)."
        case .remoteChanged: "The remote library changed while syncing. Sync again to merge it."
        case .archiveConversionFailed: "Lamp Bible could not prepare personal content for cross-device sync."
        case .invalidModuleJSON: "The WebDAV module JSON is not in a supported Lamp Bible format."
        }
    }

    /// Only `remoteChanged`, which is what a 412 or 428 becomes. The storage
    /// layer raises `preconditionFailed` for both and never reports either as
    /// an `httpStatus`, so no status code needs reading here.
    public var isRefusal: Bool {
        if case .remoteChanged = self { return true }
        return false
    }
}
