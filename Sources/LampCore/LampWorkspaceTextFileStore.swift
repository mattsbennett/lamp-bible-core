import Foundation
import LampModuleKit

/// A UTF-8 Markdown or text document stored directly inside an agent workspace.
public struct LampWorkspaceTextFileSnapshot: Equatable, Identifiable, Sendable {
    public let url: URL
    public let contents: String

    public init(url: URL, contents: String) {
        self.url = url
        self.contents = contents
    }

    public var id: String { url.lastPathComponent }
}

/// Discovers and safely writes the user-facing text artifacts in an agent workspace.
/// Infrastructure, context, skills, and presentation files deliberately stay out of
/// the editor's document tabs.
public enum LampWorkspaceTextFileStore {
    public static let supportedExtensions: Set<String> = ["md", "markdown", "txt", "text"]
    private static let markdownExtensions: Set<String> = ["md", "markdown"]
    private static let reservedMarkdownStems: Set<String> = [
        "agents", "claude", "devotional_context", "draft",
    ]

    /// Whether the file is Markdown rather than plain text.
    public static func isMarkdown(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    /// Normalizes a user-entered top-level Markdown filename. An omitted
    /// extension becomes `.md`; explicit non-Markdown extensions are rejected.
    public static func normalizedMarkdownFilename(_ proposedName: String) -> String? {
        let trimmed = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.first != ".",
              trimmed.unicodeScalars.last != ".",
              !trimmed.unicodeScalars.contains(where: {
                  $0 == "/" || $0 == "\\" || $0 == ":" || CharacterSet.controlCharacters.contains($0)
              }) else {
            return nil
        }

        let source = URL(fileURLWithPath: trimmed)
        let filename = source.pathExtension.isEmpty ? "\(trimmed).md" : trimmed
        let candidate = URL(fileURLWithPath: filename)
        guard LampWritingWorkspaceLayout.isDocumentName(filename),
              candidate.lastPathComponent == filename,
              !candidate.deletingPathExtension().lastPathComponent.isEmpty,
              markdownExtensions.contains(candidate.pathExtension.lowercased()),
              !reservedMarkdownStems.contains(
                candidate.deletingPathExtension().lastPathComponent.lowercased()
              ),
              filename.utf8.count <= 240 else { return nil }
        return filename
    }

    @discardableResult
    public static func createMarkdownDocument(
        named proposedName: String,
        in workspaceURL: URL,
        initialContents: String = "",
        fileManager: FileManager = .default
    ) throws -> LampWorkspaceTextFileSnapshot {
        guard let filename = normalizedMarkdownFilename(proposedName) else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSLocalizedDescriptionKey: "Use a top-level .md or .markdown filename that is not reserved by Lamp.",
            ])
        }

        let data = try editableData(initialContents)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: workspaceURL.path, isDirectory: &isDirectory) {
            let values = try workspaceURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard isDirectory.boolValue, values.isSymbolicLink != true else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [
                    NSLocalizedDescriptionKey: "The writing workspace is not a safe directory.",
                ])
            }
        } else {
            try fileManager.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
        }

        try requireAvailableName(filename, in: workspaceURL, fileManager: fileManager)
        let destination = workspaceURL.appendingPathComponent(filename)
        try data.write(to: destination, options: .withoutOverwriting)
        return LampWorkspaceTextFileSnapshot(url: destination, contents: initialContents)
    }

    static func requireAvailableName(
        _ filename: String, in workspaceURL: URL, fileManager: FileManager = .default
    ) throws {
        let existingNames = try fileManager.contentsOfDirectory(atPath: workspaceURL.path)
        guard !existingNames.contains(where: { $0.caseInsensitiveCompare(filename) == .orderedSame }) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [
                NSLocalizedDescriptionKey: "A workspace file named \(filename) already exists.",
            ])
        }
    }

    public static func snapshots(
        in workspaceURL: URL,
        excludingFilenames: Set<String> = []
    ) throws -> [LampWorkspaceTextFileSnapshot] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: workspaceURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else { return [] }

        let excluded = Set(excludingFilenames.map { $0.lowercased() })
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        return try FileManager.default.contentsOfDirectory(
            at: workspaceURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ).compactMap { url in
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  supportedExtensions.contains(url.pathExtension.lowercased()),
                  !excluded.contains(url.lastPathComponent.lowercased()),
                  // The Mac treats an omitted companion as removed. Keep listing
                  // valid UTF-8 containing NUL even though a conditional save refuses it.
                  let data = try? Data(contentsOf: url),
                  let contents = editorText(data) else {
                return nil
            }
            return LampWorkspaceTextFileSnapshot(url: url, contents: contents)
        }.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    public static func write(
        _ contents: String,
        to fileURL: URL,
        in workspaceURL: URL
    ) throws {
        let workspace = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
        let parent = fileURL.deletingLastPathComponent()
            .standardizedFileURL
            .resolvingSymlinksInPath()
        guard parent == workspace,
              supportedExtensions.contains(fileURL.pathExtension.lowercased()) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Workspace documents must be Markdown or text files stored at the top level of the writing workspace.",
            ])
        }
        try LampWritingDocumentStore.writeOpened(contents, to: fileURL)
    }

    // MARK: - Opening a file by hand

    /// Where `url` sits inside the workspace, or nil if it sits outside it.
    ///
    /// Both sides are resolved first, so a path that leaves the workspace
    /// through a symbolic link or `..` is recognised as outside it however it
    /// is spelled.
    public static func relativePath(of url: URL, in workspaceURL: URL) -> String? {
        let workspace = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        let workspaceComponents = workspace.pathComponents
        let fileComponents = file.pathComponents
        // A filesystem can keep two canonically equivalent folder names side by side.
        guard fileComponents.count > workspaceComponents.count,
              fileComponents.starts(with: workspaceComponents, by: { $0.utf8.elementsEqual($1.utf8) })
        else { return nil }
        return fileComponents.dropFirst(workspaceComponents.count).joined(separator: "/")
    }

    private static let signature = Data("\u{FEFF}".utf8)

    static func editableData(_ text: String, preservingSignature: Bool = false) throws -> Data {
        // Without an existing signature the editor would consume the writer's
        // first scalar on reopening. Never invent a signature to escape it.
        guard !text.utf8.contains(0), preservingSignature || text.unicodeScalars.first != "\u{FEFF}" else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return preservingSignature ? signature + Data(text.utf8) : Data(text.utf8)
    }

    /// The Mac editor consumes one signature. Document.text decodes all bytes.
    private static func editorText(_ data: Data) -> String? {
        let bytes = data.starts(with: signature) ? data.dropFirst(signature.count) : data
        return String(validating: bytes, as: UTF8.self)
    }

    static func editableText(in data: Data) -> String? {
        guard let text = editorText(data), !text.utf8.contains(0) else { return nil }
        return text
    }

    static func editableFile(at url: URL) throws -> (text: String, hasSignature: Bool) {
        let data = try Data(contentsOf: url)
        guard let text = editableText(in: data) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [
                NSLocalizedDescriptionKey: "\(url.lastPathComponent) is not a text file, so it can't be edited here.",
            ])
        }
        return (text, data.starts(with: signature))
    }

    /// Opens any readable text file inside the workspace, at any depth,
    /// provided the route to it does not go through a symbolic link.
    ///
    /// The document tabs list only the writing's companions on purpose —
    /// infrastructure, context and skills would bury them — but anything in the
    /// workspace can be opened deliberately, which is what this is for. The
    /// limits that remain are the ones that protect the editor rather than tidy
    /// it: inside the workspace, a real file, and text rather than bytes.
    public static func openableSnapshot(
        at url: URL,
        in workspaceURL: URL
    ) throws -> LampWorkspaceTextFileSnapshot {
        do {
            guard try LampWritingDocumentStore.openedFileIsPresent(at: url, in: workspaceURL) else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: url])
            }
            guard relativePath(of: url, in: workspaceURL) != nil else {
                throw CocoaError(.fileWriteNoPermission)
            }
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            throw CocoaError(.fileReadNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Choose a file inside this writing's workspace without going through a symbolic link.",
            ])
        }
        return try LampWorkspaceTextFileSnapshot(url: url, contents: editableFile(at: url).text)
    }

    public enum Expectation: Equatable, Sendable {
        case text(String)
        case absent
        /// Intentionally replace or recreate the document.
        case force
    }

    public enum SaveResult: Equatable, Sendable {
        case saved(previous: String?)
        case alreadyCurrent(observed: String)
        case changed(String)
        case removed
    }

    /// Compare and save under the same lock as a download or removal.
    /// Only a confirmed absence counts as missing. A failed read throws.
    public static func writeOpened(
        _ contents: String,
        to fileURL: URL,
        in workspaceURL: URL,
        expecting expectation: Expectation
    ) throws -> SaveResult {
        try LampWritingDocumentStore.writeOpened(contents, to: fileURL, in: workspaceURL, expecting: expectation)
    }

    /// The Mac compares separately and records the submitted spelling as saved.
    /// It cannot yet recover edits rejected by the conditional writer.
    public static func writeOpened(
        _ contents: String,
        to fileURL: URL,
        in workspaceURL: URL
    ) throws {
        guard relativePath(of: fileURL, in: workspaceURL) != nil else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Only files inside this writing's workspace can be saved here.",
            ])
        }
        try LampWritingDocumentStore.writeOpened(contents, to: fileURL)
    }

    // MARK: - Deleting a document

    /// Moves one of the writer's documents to the Trash, on the writer's word.
    ///
    /// Only a document of the writing's own: at the top of the workspace, and
    /// named as one (`LampWritingWorkspaceLayout.isDocumentName`), so never the
    /// draft, nor a file Lamp writes for the assistant. A context file is not
    /// one either — sync reads a missing one as nothing, and it is removed by
    /// its own act (`WorkspaceContextFileStore.removeContextItem`). The file
    /// itself, never a link: trashing a link would leave the file it leads to
    /// where it is, and the document would come back at the next look.
    ///
    /// Sync finds the document gone at its next pass and removes it on every
    /// device, as it does any removal. On Apple platforms the Trash keeps a
    /// copy on this device, and a volume with no Trash is an error. On
    /// other platforms the default removes the file; callers can supply a
    /// different operation.
    ///
    /// Only what the caller saw: the document is saved before it is
    /// trashed, so the file holds the writer's words and nothing here writes
    /// it. Writing them in on the way out could overwrite a download
    /// and leave nowhere for its words if the move then failed.
    ///
    /// On the workspace's owner, as sync's import is: an import that saw the
    /// document present could otherwise copy it back after it went, and the
    /// deletion would never be noticed.
    ///
    /// `expectingBytes`, where given, must be the file's bytes exactly.
    ///
    /// `expecting` is the text the caller saw in the file and planned the
    /// document's history on. If the file holds anything else by now, or no
    /// longer reads as text, it is left where it is (`TrashRefusal`), for the
    /// caller to look again.
    @LampWritingWorkspaceFiles
    public static func moveToTrash(
        _ fileURL: URL,
        in workspaceURL: URL,
        expecting expected: String? = nil,
        expectingBytes expectedBytes: Data? = nil,
        trash: @Sendable (URL) throws -> Void = { url in
            #if canImport(Darwin)
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            #else
            try FileManager.default.removeItem(at: url)
            #endif
        }
    ) throws {
        let name = fileURL.lastPathComponent
        let workspace = workspaceURL.standardizedFileURL.resolvingSymlinksInPath()
        let parent = fileURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard parent == workspace, LampWritingWorkspaceLayout.isDocumentName(name) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Only this writing’s own documents can be moved to the Trash here.",
            ])
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "\(name) is not a file of its own, so it can’t be moved to the Trash here.",
            ])
        }
        // Read as the editor reads it, so a byte-order mark it drops is not
        // a change.
        if let expected {
            guard let data = try? Data(contentsOf: fileURL), editorText(data) == expected else {
                throw TrashRefusal.fileChanged(name)
            }
        }
        // Or byte for byte, for a caller that holds the bytes: two spellings
        // of one text are one `String`, and not one file.
        if let expectedBytes {
            guard let held = try? Data(contentsOf: fileURL), held == expectedBytes else {
                throw TrashRefusal.fileChanged(name)
            }
        }
        try trash(fileURL)
    }

    public enum TrashRefusal: LocalizedError, Equatable {
        /// The file changed after the caller read it.
        case fileChanged(String)

        public var errorDescription: String? {
            switch self {
            case .fileChanged(let name):
                "\(name) changed on disk just now, so it was left where it is. Look at it again before moving it to the Trash."
            }
        }
    }
}
