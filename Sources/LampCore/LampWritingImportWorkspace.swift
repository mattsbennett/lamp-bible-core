import Foundation

/// Where a writing import puts the documents and sources a manifest names:
/// the writing's workspace, on the Mac. Kept apart from
/// `LampWritingImportStore`, which is the library's, because a workspace is
/// files Lamp cannot date or merge, so every call here only adds, or takes
/// back exactly what it added.
///
/// The plan, the apply and the undo each take one, with no default, so every
/// caller chooses: the Mac its workspaces, the phone and core's own wrappers
/// `LampWritingImportNoWorkspace`.
///
/// Every requirement is stated by each conformer; this protocol has no
/// extension. A default is a method of its own, and a conformer's method of
/// the same name, an actor's above all, can lose to it where it is called by
/// name with `await`. That once refused every deck an import brought.
public protocol LampWritingImportWorkspace: Sendable {
    /// Why this place takes no documents or sources, if it takes none. A
    /// writing's workspace row is then refused with this reason.
    var workspaceRefusal: String? { get }
    /// What is at the file's landing name in the writing's workspace now:
    /// nothing, a file with the same bytes (`file.digest`), or something
    /// else that holds the name, and why. Names are compared in NFC and
    /// case-folded, as the disk compares them.
    func workspaceState(
        of file: LampWritingImportWorkspaceFile, writingID: String
    ) async throws -> LampWritingImportWorkspaceState
    /// Adds the file at its landing name, only where nothing holds that
    /// name, reading it through `file.withOpenFile` and placing it only if
    /// its bytes are still `file.digest`. Never replaces, renames or
    /// merges. Throws for a file that changed or could not be placed.
    func addImportedWorkspaceFile(
        _ file: LampWritingImportWorkspaceFile, writingID: String
    ) async throws -> LampWritingImportWorkspaceAddition
    /// Takes back a file an import added, at exactly the name it was placed
    /// under, only if it still holds the bytes added.
    func removeImportedWorkspaceFile(
        _ file: LampWritingImportUndo.WorkspaceFile
    ) async throws -> LampWritingImportWorkspaceRemoval
    /// Whether the writing's workspace holds any document or source: an undo
    /// does not take away a writing it made while it does, since sync would
    /// take the writing's documents everywhere with it.
    func workspaceHoldsFiles(writingID: String) async throws -> Bool
}

/// What holds a workspace file's landing name before it is added.
public enum LampWritingImportWorkspaceState: Equatable, Sendable {
    case free
    /// A file with the same bytes.
    case sameBytes
    /// Something else, and why it is left alone.
    case taken(String)
}

/// What adding a workspace file did.
public enum LampWritingImportWorkspaceAddition: Equatable, Sendable {
    /// Placed, under the name as the disk spells it, each folder as found
    /// or made: what undo looks up, exactly.
    case added(placedAs: String)
    /// A file with the same bytes was there already.
    case alreadyThere
    /// Something else holds the name, and is left as it is.
    case nameTaken(String)
    /// The file had grown past its limit by the time it was read.
    case tooLarge(String)
}

/// What taking back an added workspace file did.
public enum LampWritingImportWorkspaceRemoval: Equatable, Sendable {
    case removed
    /// Not there any more.
    case gone
    /// Changed since it was added, so kept.
    case changed
    /// A source let go to the server since, with no copy on this Mac, so
    /// kept: the only copy is the server's.
    case notHere
}

/// The phone's answer, and core's own wrappers': no workspace here, so a
/// writing's documents and sources are refused, and said to come in on the
/// Mac.
public struct LampWritingImportNoWorkspace: LampWritingImportWorkspace {
    public init() {}

    public var workspaceRefusal: String? {
        "Documents and sources are imported on the Mac."
    }

    public func workspaceState(
        of file: LampWritingImportWorkspaceFile, writingID: String
    ) async throws -> LampWritingImportWorkspaceState {
        .taken("Documents and sources are imported on the Mac.")
    }

    public func addImportedWorkspaceFile(
        _ file: LampWritingImportWorkspaceFile, writingID: String
    ) async throws -> LampWritingImportWorkspaceAddition {
        .nameTaken("Documents and sources are imported on the Mac.")
    }

    public func removeImportedWorkspaceFile(
        _ file: LampWritingImportUndo.WorkspaceFile
    ) async throws -> LampWritingImportWorkspaceRemoval {
        .notHere
    }

    public func workspaceHoldsFiles(writingID: String) async throws -> Bool {
        false
    }
}

/// A workspace row's files as the review shows them: each with what the
/// import would do with it, and why where it would not add it.
public struct LampWritingImportWorkspaceSummary: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public enum Plan: String, Codable, Sendable {
            case add
            /// The same bytes are there under its name.
            case alreadyThere
            /// Something else holds its name, and is left as it is.
            case nameTaken
            case tooLarge
            /// Passed over by rule: a link, a hidden entry, an instruction
            /// file, a tool's folder.
            case skipped
            /// It could not be read as found, or is not text where a
            /// document must be.
            case unreadable
        }

        public let kind: LampWritingImportWorkspaceFile.Kind
        /// Where it is in what was imported.
        public let path: String
        /// Where it would land; nil for an entry passed over.
        public let name: String?
        public let bytes: Int64?
        public let plan: Plan
        public let reason: String?

        public init(
            kind: LampWritingImportWorkspaceFile.Kind, path: String, name: String?, bytes: Int64?,
            plan: Plan, reason: String?
        ) {
            self.kind = kind
            self.path = path
            self.name = name
            self.bytes = bytes
            self.plan = plan
            self.reason = reason
        }
    }

    public let files: [File]

    public init(files: [File]) {
        self.files = files
    }

    public func count(_ kind: LampWritingImportWorkspaceFile.Kind, _ plans: Set<File.Plan>) -> Int {
        files.filter { $0.kind == kind && plans.contains($0.plan) }.count
    }

    /// The row in a line: "2 documents, 14 sources (212 MB) to add; 1
    /// already there; 3 not added".
    public var line: String {
        let documents = count(.document, [.add])
        let sources = count(.source, [.add])
        let bytes = files.filter { $0.plan == .add }.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        var parts: [String] = []
        var adding: [String] = []
        if documents > 0 { adding.append("\(documents) document\(documents == 1 ? "" : "s")") }
        if sources > 0 { adding.append("\(sources) source\(sources == 1 ? "" : "s")") }
        if !adding.isEmpty {
            parts.append(adding.joined(separator: ", ")
                + " (\(LampWritingImportWorkspaceFiles.size(bytes))) to add")
        }
        let there = files.filter { $0.plan == .alreadyThere }.count
        if there > 0 { parts.append("\(there) already there") }
        let left = files.filter { ![.add, .alreadyThere].contains($0.plan) }.count
        if left > 0 { parts.append("\(left) not added") }
        return parts.isEmpty ? "No documents or sources" : parts.joined(separator: "; ")
    }
}

/// What became of one workspace file when its row was applied.
public struct LampWritingImportWorkspaceFileOutcome: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case added
        case alreadyThere
        /// Something else holds its name, and was left as it is.
        case nameTaken
        case tooLarge
        /// Passed over by rule, with the reason: it does not count against
        /// the writing arriving whole.
        case skipped
        case failed
        /// Its row was not applied (left unticked, refused or rejected); the
        /// row's reason says why.
        case notAdded
    }

    public let kind: LampWritingImportWorkspaceFile.Kind
    public let path: String
    public let name: String?
    public let bytes: Int64?
    public let state: State
    public let reason: String?

    public init(
        kind: LampWritingImportWorkspaceFile.Kind, path: String, name: String?, bytes: Int64?,
        state: State, reason: String?
    ) {
        self.kind = kind
        self.path = path
        self.name = name
        self.bytes = bytes
        self.state = state
        self.reason = reason
    }

    /// Whether the writing's workspace holds it as the file has it now.
    public var isInWorkspace: Bool { state == .added || state == .alreadyThere }

    /// Whether it keeps the writing from having arrived whole.
    public var countsAgainstComplete: Bool { [.nameTaken, .tooLarge, .failed, .notAdded].contains(state) }
}
