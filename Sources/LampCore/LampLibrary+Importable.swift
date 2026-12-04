import Foundation
import LampModuleKit

extension LampLibrary {
    /// A module an import would take, as far as it can tell before placing
    /// anything: the module it reads as, and what its media table carries.
    struct Importable {
        let module: LampInstalledModule
        let media: LampModuleMedia.Carried
    }

    /// The import's checks of an unpacked module, short of staging and
    /// placing, in its order: what it reads as (`inspectDatabase`, with its
    /// `quick_check` unless `verifyIntegrity` is false), an ID the library
    /// installs, the rows its own, and its media table (`LampModuleMedia`).
    /// The one home of those checks: an install asks them of what it is
    /// given, and an export of what it writes, so that Lamp never writes a
    /// file it would refuse (decisions/0149). `fallbackID` names a module
    /// whose file does not, which only an import from a file has.
    nonisolated static func importable(
        databaseAt url: URL,
        fallbackID: String?,
        compressedByteCount: Int = 0,
        verifyIntegrity: Bool = true
    ) throws -> Importable {
        let module = try inspectDatabase(
            at: url, fallbackID: fallbackID, compressedByteCount: compressedByteCount,
            verifyIntegrity: verifyIntegrity
        )
        guard LampModuleIdentifier.isValid(module.id) else {
            throw LampLibraryError.unsafeModuleIdentifier(module.id)
        }
        try LampPortableModuleInspector.validateOwnership(
            databaseURL: url,
            expectedID: module.id,
            kind: module.kind,
            verifyIntegrity: false // inspectDatabase has just run quick_check, or was asked not to.
        )
        let media = try LampModuleMedia.inspect(databaseAt: url, moduleID: module.id, kind: module.kind)
        return Importable(module: module, media: media)
    }
}
