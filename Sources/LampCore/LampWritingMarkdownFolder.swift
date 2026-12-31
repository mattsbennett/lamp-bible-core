import Foundation
import LampModuleKit

/// A collection of writings as a folder: the one Markdown file they export as,
/// with the pictures and recordings its links lead to beside it.
extension LampLibrary {
    public struct MarkdownFolder: Equatable, Sendable {
        /// What the folder is called, before a number where that is taken.
        public let name: String
        public let mediaCount: Int
        /// Pictures and recordings the words link to that aren't here. Each
        /// link to one becomes its caption.
        public let missing: Int
    }

    /// What `exportMarkdownFolder` would make of My Writing or a writing
    /// module now.
    public func markdownFolder(ofWritingsIn moduleID: String) throws -> MarkdownFolder {
        try writingsAsMarkdown(moduleID: moduleID).folder
    }

    /// Makes the folder in `parent`, under the first name nothing has, and
    /// says what went into it. Nothing there is changed.
    public func exportMarkdownFolder(
        ofWritingsIn moduleID: String, into parent: URL
    ) throws -> (url: URL, folder: MarkdownFolder) {
        let (markdown, media, folder) = try writingsAsMarkdown(moduleID: moduleID)
        let scope = LampSecurityScope(parent)
        defer { scope.end() }
        let staging = parent.appendingPathComponent(".lamp-export-\(UUID().uuidString)", isDirectory: true)
        let made = staging.appendingPathComponent("folder", isDirectory: true)
        try fileManager.createDirectory(at: made, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        try markdown.write(to: made.appendingPathComponent(folder.name + ".md"), atomically: false, encoding: .utf8)
        let placement = LampExclusivePlacement(stagingFolder: staging)
        for (file, writing, filename) in media {
            try Task.checkCancellation()
            let place = made.appendingPathComponent("media").appendingPathComponent(writing).appendingPathComponent(filename)
            // Two names can be one on this disk and not on the library's.
            if case .leftAlone = try placement.place(copyOf: file, at: place) {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: place.path])
            }
        }
        try Task.checkCancellation()
        var number = 1
        while true {
            let url = parent.appendingPathComponent(number == 1 ? folder.name : "\(folder.name) \(number)", isDirectory: true)
            number += 1
            do {
                // Never over anything.
                try fileManager.moveItem(at: made, to: url)
                return (url, folder)
            } catch where LampExclusivePlacement.FileIdentity(of: url) != nil {
                continue
            }
        }
    }

    private func writingsAsMarkdown(
        moduleID: String
    ) throws -> (markdown: String, media: [(file: URL, writing: String, filename: String)], folder: MarkdownFolder) {
        let title: String, writings: [LampDevotional]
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
        }
        var media: [(file: URL, writing: String, filename: String)] = []
        var missing = 0
        let entries = try writings.map { writing in
            let id = writing.id
            let held = mediaHeld(forWriting: id)
            func path(_ filename: String) -> String { Self.escaped(id) + "/" + Self.escaped(filename) }
            // Listed under that path, a file is linked as `media/` and it.
            var links = LampMediaLinks(scope: .devotional, old: id, new: id, alone: true, naming: path) { held($0) != nil }
            let copy = try links.copy(
                of: writing, moduleID: writing.moduleID, moduleName: writing.moduleName, created: writing.created)
            missing += links.unlinked.count
            let linked = links.copied.keys.filter { links.linked.contains(LampExactID(path($0.string))) }
            media += linked.map(\.string).sorted().compactMap { name in held(name).map { ($0.file, id, name) } }
            return links.linked.isEmpty && links.unlinked.isEmpty ? writing : copy
        }
        // Room for a number and the extension.
        let reserved = " 10000.md"
        let name = String(LampModuleBundle.filename(titled: title, orElse: "Writing", suffix: reserved).dropLast(reserved.count))
        let markdown = devotionalMarkdown(title: title, entries: entries).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        return (markdown, media, MarkdownFolder(name: name, mediaCount: media.count, missing: missing))
    }

    /// A name as part of a link's path, however it is spelled.
    private static func escaped(_ name: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return name.addingPercentEncoding(withAllowedCharacters: plain) ?? name
    }
}
