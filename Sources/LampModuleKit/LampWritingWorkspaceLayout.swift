import Foundation

/// A combining mark at the start of a filename joins the preceding slash
/// into one Character. Match separators and prefixes without consuming it.
public enum LampPath {
    /// Keep empty parts so validation can distinguish a missing name from a separator.
    public static func components(_ path: String) -> [String] {
        components(path, omittingEmptySubsequences: false)
    }

    package static func components(_ path: String, omittingEmptySubsequences: Bool) -> [String] {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: omittingEmptySubsequences)
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// The directory and filename of a member. A bare name has no directory.
    package static func splitLast(_ path: String) -> (folder: String, name: String) {
        let scalars = path.unicodeScalars
        guard let slash = scalars.lastIndex(of: "/") else { return ("", path) }
        return (String(scalars[..<slash]), String(scalars[scalars.index(after: slash)...]))
    }

    /// One relative path part. Layouts decide which hidden names they allow.
    package static func isComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0 == "\0" }
    }

    /// True when a name has a directory separator, even inside a grapheme.
    package static func hasSeparator(_ path: String) -> Bool {
        path.unicodeScalars.contains("/")
    }

    /// A strict descendant. Canonically equal spellings may name different
    /// directories on disk. Match and remove the same bytes, including the
    /// slash, after folding the `/private` links (`foldingPrivate`).
    public static func relativePath(of item: URL, under directory: URL) -> String? {
        let root = foldingPrivate(directory.standardizedFileURL.path)
        let prefix = root == "/" ? root : root + "/"
        guard let relative = removingPrefix(prefix, from: foldingPrivate(item.standardizedFileURL.path)),
              !relative.isEmpty else { return nil }
        return relative
    }

    /// `standardizedFileURL` drops the `/private` of `/private/var`,
    /// `/private/tmp` and `/private/etc` only where the shorter path exists,
    /// so a folder that exists and a file not yet written in it come back
    /// with different beginnings. A pass stages in an iPhone's temporary
    /// folder, under `/private/var`, and a staged file not yet written there
    /// would otherwise read as outside its folder. Both sides are folded the
    /// same way, on Apple platforms only, where those paths lead into
    /// `/private`.
    static func foldingPrivate(_ path: String) -> String {
        #if canImport(Darwin)
        for linked in ["/private/var", "/private/tmp", "/private/etc"] {
            if path.utf8.elementsEqual(linked.utf8) || path.utf8.starts(with: (linked + "/").utf8) {
                return String(decoding: path.utf8.dropFirst("/private".utf8.count), as: UTF8.self)
            }
        }
        #endif
        return path
    }

    public static func removingPrefix(_ prefix: String, from path: String) -> String? {
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        return String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
    }

    public static func hasSuffix(_ suffix: String, in path: String) -> Bool {
        path.utf8.suffix(suffix.utf8.count).elementsEqual(suffix.utf8)
    }
}

/// A writing's workspace as sync sees it: the folder it is kept in, which of
/// its files are the writer's own documents (an outline, notes, sources),
/// and where those sit on the server.
///
/// One statement for both apps. The Mac keeps a workspace for each writing it
/// has opened in its agent pane and the phone keeps the documents, and each
/// names the folder from the writing's id: two copies of the derivation would
/// not fail, they would quietly point at different folders.
///
/// A document's name is compared and written in NFC. macOS can hand back a
/// file's name decomposed, and the same name spelled two ways would be two
/// paths on the server for one file.
public enum LampWritingWorkspaceLayout {
    /// The folder under a workspace's server folder that its documents are in.
    public static let documentsFolder = "Documents"
    public static let documentExtensions: Set<String> = ["md", "markdown", "txt", "text"]
    /// Files a workspace holds that are not the writer's documents: the draft
    /// is the writing itself, which travels in its collection, and the rest
    /// are Lamp's to the agent. Compared without case.
    public static let generatedNames: Set<String> = ["agents.md", "claude.md", "devotional_context.md", "draft.md"]
    /// The files an agent takes its instructions or its configuration from,
    /// by name: what every provider reads (`AGENTS.md`, `CLAUDE.md`), what
    /// Antigravity reads (`GEMINI.md`), and OpenCode's configuration. The
    /// Mac's guard on an agent's edits refuses them at the top of a
    /// workspace, and a writing import never places one anywhere in it, so
    /// a folder handed in cannot set what an agent is told. Compared case
    /// folded (`isInstructionName`).
    public static let instructionNames: Set<String> = [
        "agents.md", "claude.md", "gemini.md", "opencode.json", "opencode.jsonc",
    ]

    /// Whether a file of this name is one an agent takes its instructions
    /// or configuration from, compared as the disk compares names: case
    /// folded (so `ſ` is `s`) and decomposed, not merely lowercased.
    public static func isInstructionName(_ name: String) -> Bool {
        instructionNames.contains(
            name.decomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
        )
    }

    /// The longest name a kept copy is given, in UTF-8 bytes: within what
    /// every file system and server Lamp syncs through takes for a name.
    public static let maximumKeptCopyBytes = 240

    /// A folder name from a writing's id: as much of it as reads as a name,
    /// then a hash of the whole so two writings never collide.
    ///
    /// Every existing workspace on every device is named by this function, so
    /// its output is a stored format in all but name. Changing it orphans
    /// them, which is why `aKnownIdentifierKeepsItsFolderName` pins one.
    public static func directoryName(for identifier: String) -> String {
        let readable = identifier.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
                ? Character(String(scalar)) : "_"
        }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in identifier.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let prefix = String(readable.prefix(48))
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return "\(prefix.isEmpty ? "devotional" : prefix)-\(String(hash, radix: 16))"
    }

    /// The writing a workspace folder belongs to, among the ids given.
    ///
    /// A folder's name is its writing's id made safe and shortened with a
    /// digest of the id after it, so it cannot be read back: the ids are
    /// asked instead, and the one whose id makes this name is it. Both
    /// apps needed this and each asked a different place for the ids.
    public static func writingID(ofFolder folder: String, among ids: some Sequence<String>) -> String? {
        ids.first { directoryName(for: $0) == folder }
    }

    /// Whether a file of this name, at the top of a workspace, is one of the
    /// writer's documents: Markdown or text, not one Lamp generates, and a
    /// name every file system keeps. Judged in NFC.
    public static func isDocumentName(_ name: String) -> Bool {
        let name = name.precomposedStringWithCanonicalMapping
        // By scalar: a period with a combining mark after it is one
        // Character that does not begin with ".", but the file is hidden.
        guard !name.isEmpty, name.unicodeScalars.first != ".", name.utf8.count <= 255,
              !name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\\" || $0 == ":"
                  || CharacterSet.controlCharacters.contains($0) })
        else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        let stem = (name as NSString).deletingPathExtension
        return documentExtensions.contains(ext) && !stem.isEmpty && !generatedNames.contains(name.lowercased())
    }

    /// `Workspaces/Writing/<folder>/Documents/<name>`, the name in NFC.
    /// Throws for a name that is not a document's.
    public static func documentPath(writingID: String, name: String) throws -> String {
        try documentPath(folder: directoryName(for: writingID), name: name)
    }

    public static func documentPath(folder: String, name: String) throws -> String {
        let name = name.precomposedStringWithCanonicalMapping
        let path = "\(LampSyncFolderLayout.writingWorkspacesDirectory)/\(folder)/\(documentsFolder)/\(name)"
        guard document(ofPath: path) != nil else { throw LampSyncFolderLayout.PathError.unsafe(path) }
        return path
    }

    /// The workspace folder and the document's name, in NFC, of a document's
    /// server path; nil for any other path.
    public static func document(ofPath path: String) -> (folder: String, name: String)? {
        let components = LampPath.components(path)
        let writing = LampPath.components(LampSyncFolderLayout.writingWorkspacesDirectory)
        guard components.count == writing.count + 3,
              Array(components.prefix(writing.count)) == writing,
              components[writing.count + 1] == documentsFolder
        else { return nil }
        let folder = components[writing.count]
        let name = components[writing.count + 2].precomposedStringWithCanonicalMapping
        guard !folder.isEmpty, folder.unicodeScalars.first != ".",
              !folder.unicodeScalars.contains("\\"), !folder.unicodeScalars.contains("\0"),
              isDocumentName(name) else { return nil }
        return (folder, name)
    }

    /// The folder a writing's sources are published under.
    public static let contextFolder = "Context"

    /// Folders that hold a tool's output rather than the writer's sources:
    /// installed packages, virtual environments, caches, a repository's
    /// history. Reproducible by the tool, and often thousands of files — on
    /// the owner's library one `node_modules` was 489 of 842 synced files.
    /// Nothing under one is a source: it is not published, and a copy
    /// already on the server is removed from it (`decisions/0023`). Matched
    /// by exact name, as the tools write them.
    public static let toolFolders: Set<String> = [
        "node_modules", "venv", ".venv", "__pycache__", ".git",
    ]

    /// Whether a path under `Context/` lies inside a tool's folder: any of
    /// its folders is one. The file's own name is not looked at — a source
    /// called `venv` is still a source.
    ///
    /// Split on the slash scalar, not on `Character`s: a name that begins
    /// with a combining mark joins the slash before it into one character,
    /// and the folder before it would go unseen.
    public static func isToolOutput(relativePath: String) -> Bool {
        LampPath.components(relativePath).dropLast().contains(where: toolFolders.contains)
    }

    /// Where one of a writing's sources is published:
    /// `Workspaces/Writing/<folder>/Context/<relativePath>`.
    public static func contextPath(folder: String, relativePath: String) throws -> String {
        let path = [
            LampSyncFolderLayout.writingWorkspacesDirectory, folder, contextFolder, relativePath,
        ].joined(separator: "/")
        guard LampPath.isComponent(folder), contextFile(ofPath: path) != nil else {
            throw LampSyncFolderLayout.PathError.unsafe(relativePath)
        }
        return path
    }

    /// Where the reader's own skills are published, one folder per skill.
    public static let skillsDirectory = "\(LampSyncFolderLayout.workspacesDirectory)/Skills"

    /// A skill's name as the Mac makes one: lowercase letters and digits,
    /// in runs joined by single hyphens, at most 64 characters.
    public static func isSkillName(_ name: String) -> Bool {
        (1...64).contains(name.count)
            && name.range(of: "^[a-z0-9]+(?:-[a-z0-9]+)*$", options: .regularExpression) != nil
    }

    /// One file of one of the reader's own skills, by the skill's name and
    /// the file's path inside the skill's folder: `SKILL.md`, a reference,
    /// anything the skill holds. Deleting a skill deletes each of them
    /// (`Documentation/decisions` on removing a skill everywhere).
    public static func skillFile(ofPath path: String) -> (name: String, relativePath: String)? {
        let components = LampPath.components(path)
        let skills = LampPath.components(skillsDirectory)
        guard components.count >= skills.count + 2,
              Array(components.prefix(skills.count)) == skills
        else { return nil }
        let name = components[skills.count]
        let rest = Array(components[(skills.count + 1)...])
        guard isSkillName(name), !rest.isEmpty,
              rest.allSatisfy(LampPath.isComponent)
        else { return nil }
        return (name, rest.joined(separator: "/").precomposedStringWithCanonicalMapping)
    }

    /// The published path of one file of one of the reader's own skills.
    public static func skillPath(name: String, relativePath: String) throws -> String {
        let path = [skillsDirectory, name, relativePath].joined(separator: "/")
        // The name on its own first: `word-study/references` joined would
        // read as a file of `word-study`, another skill than the one named.
        guard isSkillName(name), skillFile(ofPath: path)?.name == name else {
            throw LampSyncFolderLayout.PathError.unsafe(relativePath)
        }
        return path
    }

    /// The writing workspace folder a published path is in, whatever the file
    /// is: a document, a source, a chat, a version, the skill choice or the
    /// list of removed files.
    public static func workspaceFolder(ofPath path: String) -> String? {
        let components = LampPath.components(path)
        let writing = LampPath.components(LampSyncFolderLayout.writingWorkspacesDirectory)
        guard components.count >= writing.count + 2,
              Array(components.prefix(writing.count)) == writing,
              components.dropFirst(writing.count).allSatisfy(LampSyncFolderLayout.isSafeComponent)
        else { return nil }
        return components[writing.count]
    }

    /// The folders of a published workspace that hold its chats and versions.
    public static let conversationsFolder = "Conversations"
    public static let revisionsFolder = "Revisions"
    /// A published workspace's choice of skills and its list of removed sources.
    public static let enabledSkillsFilename = "EnabledSkills.json"
    public static let removedFilesFilename = "DeletedFiles.json"

    /// Where the list of `folder`'s removed sources is published.
    package static func removedFilesPath(folder: String) -> String {
        [LampSyncFolderLayout.writingWorkspacesDirectory, folder, removedFilesFilename].joined(separator: "/")
    }

    /// The workspace folder of a chat, a saved version, a choice of skills or
    /// a list of removed sources, or nil for a path that is none of them.
    static func recordFolder(ofPath path: String) -> String? {
        guard let folder = workspaceFolder(ofPath: path) else { return nil }
        let rest = LampPath.components(path).dropFirst(
            LampPath.components(LampSyncFolderLayout.writingWorkspacesDirectory).count + 1
        )
        switch (rest.count, rest.first) {
        case (1, enabledSkillsFilename), (1, removedFilesFilename), (2, conversationsFolder), (2, revisionsFolder):
            return folder
        default:
            return nil
        }
    }

    /// One of a writing's **sources**, by its workspace folder and its
    /// relative path inside `Context/`.
    ///
    /// Nested names are allowed, unlike a document's: a reader's sources come
    /// in folders. In NFC for the same reason document names are — two
    /// devices spell the same filename differently and must agree it is one
    /// file.
    public static func contextFile(ofPath path: String) -> (folder: String, relativePath: String)? {
        let components = LampPath.components(path)
        let writing = LampPath.components(LampSyncFolderLayout.writingWorkspacesDirectory)
        guard components.count >= writing.count + 3,
              Array(components.prefix(writing.count)) == writing,
              components[writing.count + 1] == contextFolder
        else { return nil }
        let folder = components[writing.count]
        let rest = Array(components[(writing.count + 2)...])
        guard LampSyncFolderLayout.isSafeComponent(folder),
              rest.allSatisfy(LampSyncFolderLayout.isSafeComponent)
        else { return nil }
        return (folder, rest.joined(separator: "/").precomposedStringWithCanonicalMapping)
    }

    // MARK: Kept copies

    /// The name this device's edits are kept under when another device
    /// changed the same document since they last agreed:
    /// `<stem> (edits from <device>, <yyyy-MM-dd HH.mm>).<ext>`. The
    /// server's copy keeps the document's own name, since other devices may
    /// already hold it; the one that found both changed names the copy after
    /// itself, which it always knows.
    ///
    /// Always a document's name (`isDocumentName`) of at most
    /// `maximumKeptCopyBytes`: the device's name is cleaned of what a file
    /// name cannot hold, and the stem is cut to fit. `taken` says whether a
    /// name is already used here by something else, and a number is added
    /// to the time until one is free.
    public static func keptCopyName(
        of name: String, device: String, at date: Date, timeZone: TimeZone = .current,
        taken: (String) -> Bool = { _ in false }
    ) -> String {
        let name = name.precomposedStringWithCanonicalMapping
        let rawExt = (name as NSString).pathExtension
        let ext = documentExtensions.contains(rawExt.lowercased()) ? rawExt : "md"
        let stem = (name as NSString).deletingPathExtension
        let device = cleanedDeviceName(device)
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let stamp = formatter.string(from: date)
        for attempt in 1... {
            let suffix = " (edits from \(device), \(stamp)\(attempt == 1 ? "" : " \(attempt)")).\(ext)"
            var cut = stem
            while !cut.isEmpty, (cut + suffix).utf8.count > maximumKeptCopyBytes { cut.removeLast() }
            while let first = cut.unicodeScalars.first, first == "." || first == " " { cut.removeFirst() }
            if cut.isEmpty { cut = "Document" }
            let candidate = cut + suffix
            if !taken(candidate) { return candidate }
        }
        fatalError("unreachable")
    }

    /// Whether a name is one `keptCopyName` makes, as both apps show a kept
    /// copy. A copy both sides changed is kept again like any document, its
    /// name taking a second suffix: no clocks are compared, so nothing makes
    /// copies of its own accord.
    public static func isKeptCopy(_ name: String) -> Bool {
        let stem = (name.precomposedStringWithCanonicalMapping as NSString).deletingPathExtension
        return stem.range(
            of: #" \(edits from [^()]+, \d{4}-\d{2}-\d{2} \d{2}\.\d{2}( \d+)?\)$"#,
            options: .regularExpression
        ) != nil
    }

    /// Whether a name is one `keptCopyName` makes for `name`, on any device
    /// and at any time. A stem cut to fit counts as the whole one.
    public static func isKeptCopy(_ copy: String, of name: String) -> Bool {
        let copy = copy.precomposedStringWithCanonicalMapping
        let (stem, name) = ((copy as NSString).deletingPathExtension, name.precomposedStringWithCanonicalMapping)
        guard isKeptCopy(copy), let suffix = stem.range(of: " (edits from ", options: .backwards) else { return false }
        let base = stem[..<suffix.lowerBound], whole = (name as NSString).deletingPathExtension
        guard base != whole else { return true }
        return whole.hasPrefix(base) && (whole + copy[copy.index(copy.startIndex, offsetBy: base.count)...]).utf8.count > maximumKeptCopyBytes
    }

    /// A device's name as a kept copy holds it: in NFC, without what a file
    /// name or the copy's own pattern cannot hold, and at most 60 bytes,
    /// cut between characters.
    static func cleanedDeviceName(_ device: String) -> String {
        let scalars = device.precomposedStringWithCanonicalMapping.unicodeScalars.map { scalar -> Character in
            "/\\:(),".unicodeScalars.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
                || CharacterSet.newlines.contains(scalar)
                ? " " : Character(String(scalar))
        }
        let words = String(scalars).split(whereSeparator: { $0.isWhitespace })
        var joined = words.joined(separator: " ")
        while joined.utf8.count > 60 { joined.removeLast() }
        joined = joined.trimmingCharacters(in: .whitespaces)
        return joined.isEmpty ? "another device" : joined
    }
}

/// What a device does with a document a pass downloaded, given the copy it
/// holds and what it last agreed with the server on (`agreedDigest`, the
/// digest of the bytes it last sent or took, nil for never). No clocks are
/// compared: a downloaded file's date is when it arrived, and devices'
/// clocks disagree. Nor is the plan's word that both sides changed taken:
/// a save can land between the plan and the install, so what this device
/// holds is judged as it stands, under the file's lock.
///
/// - nothing held: take the server's;
/// - the same bytes either side: keep, nothing to do;
/// - held as last agreed, so only the server moved: take the server's;
/// - otherwise both changed: take the server's under the document's name,
///   and keep this device's edits beside it under `keptCopyName`, so every
///   body survives.
///
/// (`Verification/SyncMerge.lean`: `documentMerge`.)
public enum LampWritingDocumentMerge {
    public enum Decision: Equatable, Sendable {
        case keep
        case take
        case takeKeepingHeldAs(String)
    }

    public static func decide(
        name: String, held: Data?, incoming: Data, agreedDigest: String?,
        localDevice: String, at date: Date, timeZone: TimeZone = .current,
        taken: (String) -> Bool = { _ in false }
    ) -> Decision {
        guard let held else { return .take }
        if held == incoming { return .keep }
        if LampSyncContentRevision.digest(for: held) == agreedDigest { return .take }
        return .takeKeepingHeldAs(LampWritingWorkspaceLayout.keptCopyName(
            of: name, device: localDevice, at: date, timeZone: timeZone, taken: taken
        ))
    }

    /// Whether a document deleted on another device is kept here as a copy
    /// rather than removed: where this device edited it since it last
    /// agreed with the server. A deletion takes the document away, never an
    /// edit the deleting device did not see.
    /// (`Verification/SyncMerge.lean`: `documentDeletionKeeps`.)
    public static func keepsOnDeletion(held: Data?, agreedDigest: String?) -> Bool {
        guard let held else { return false }
        return LampSyncContentRevision.digest(for: held) != agreedDigest
    }
}
