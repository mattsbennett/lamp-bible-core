import Foundation
import LampModuleKit

/// A collection of writings as the one Markdown file they export as, in a
/// folder with the pictures and recordings its links lead to where it has any.
extension LampLibrary {
    /// Makes it of My Writing or a writing module, as they are now.
    public func buildMarkdown(
        ofWritingsIn moduleID: String, in temporary: URL = FileManager.default.temporaryDirectory
    ) throws -> LampBuiltExport {
        let title: String, writings: [LampDevotional]
        var isInstalled = false
        if LampExactID.same(moduleID, LampPersonalModule.writing.id) {
            (title, writings) = (LampPersonalModule.writing.name, try personalDevotionals())
        } else if try editableModule(id: moduleID) != nil {
            let (module, items) = try editableContents(id: moduleID)
            guard case .writings(let held) = items else { throw LampLibraryError.moduleNotFound(moduleID) }
            (title, writings) = (module.name, held)
        } else {
            let module = try installedModuleForExport(moduleID: moduleID)
            guard module.kind == .devotional else { throw LampLibraryError.moduleNotFound(moduleID) }
            (title, writings) = (module.name, try devotionals(moduleIDs: [module.id]))
            isInstalled = true
        }
        var media: [(file: URL, writing: String, filename: String)] = []
        var missing = 0
        // The person's own folders, by the names the disk may give them.
        let own = Set(isInstalled ? try heldWritingIDs().map(LampBookMediaFiles.fileSystemKey) : [])
        let entries = try writings.map { writing in
            let id = writing.id
            let held = own.contains(LampBookMediaFiles.fileSystemKey(id)) ? { _ in nil } : mediaHeld(forWriting: id)
            // Listed under its path, a file is linked as `media/` and it.
            let portable = try LampPortableWriting(
                writing, id: id, moduleID: writing.moduleID, moduleName: writing.moduleName, created: writing.created,
                naming: { Self.escaped(id) + "/" + Self.escaped($0) }
            ) { name in
                guard let file = held(name) else { return false }
                media.append((file, id, name))
                return true
            }
            missing += portable.missing.count
            return portable.files.isEmpty && portable.missing.isEmpty ? writing : portable.writing
        }
        let markdown = devotionalMarkdown(title: title, entries: entries).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        // Room for a number and the extension.
        let reserved = " 10000.md"
        let name = String(LampModuleBundle.filename(titled: title, orElse: "Writing", suffix: reserved).dropLast(reserved.count))
        return try LampBuiltExport.build(in: temporary) { temporary in
            let folder = media.isEmpty ? temporary : temporary.appendingPathComponent(name, isDirectory: true)
            if !media.isEmpty { try fileManager.createDirectory(at: folder, withIntermediateDirectories: false) }
            let words = folder.appendingPathComponent(name + ".md")
            try markdown.write(to: words, atomically: false, encoding: .utf8)
            let placement = LampExclusivePlacement(stagingFolder: temporary)
            for (file, writing, filename) in media {
                try Task.checkCancellation()
                let place = folder.appendingPathComponent("media").appendingPathComponent(writing).appendingPathComponent(filename)
                // Two names can be one on this disk and not on the library's.
                if case .leftAlone = try placement.place(copyOf: file, at: place) {
                    throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: place.path])
                }
            }
            return (media.isEmpty ? words : folder, !media.isEmpty, media.count, missing)
        }
    }

    /// A name as part of a link's path, however it is spelled.
    private static func escaped(_ name: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return name.addingPercentEncoding(withAllowedCharacters: plain) ?? name
    }
}
