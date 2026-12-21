import Foundation
import LampModuleKit

extension LampSyncLibraryPass {
    /// How sync treats a failed install, judged from the error alone.
    /// Sync also refuses only module paths that no editable module here owns,
    /// so a caller applies its own equivalent of that limit.
    public enum InstallFailure: Sendable, Equatable {
        /// The file can never install under these rules, so it is refused on the first pass.
        case refusal
        /// A short download looks the same, so it is retried and refused only
        /// when the same damage returns on the same revision.
        case suspectedDamage
        /// Anything else, including errors a client raises itself, such as
        /// `LampZlib.DecompressionError`, is worth another try.
        case retryable
    }

    /// A short download can cause `decompressionFailed`, `invalidArchive` or
    /// `integrityCheckFailed`, so sync waits for the same damage on the same
    /// revision in two passes before refusing it.
    public nonisolated static func classifyInstallFailure(_ error: Error) -> InstallFailure {
        guard LampSyncModuleRefusals.isRefusal(error) else { return .retryable }
        return LampSyncModuleRefusals.Damage(error) == nil ? .refusal : .suspectedDamage
    }

    /// A module this device leaves on one server. Other file kinds are ignored.
    /// Supply the revision as listed by the server (the manifest revision
    /// for a folder), or omit it to withhold while the client supplies it.
    public struct SetAside: Hashable, Codable, Sendable {
        public let source: String
        public let path: String
        public let revision: String?

        public init(source: String, path: String, revision: String? = nil) {
            self.source = source
            self.path = path
            self.revision = revision
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            LampExactID.same(lhs.source, rhs.source) && LampExactID.same(lhs.path, rhs.path)
                && LampExactID.same(lhs.revision, rhs.revision)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(LampExactID(source))
            hasher.combine(LampExactID(path))
            hasher.combine(revision.map(LampExactID.init))
        }
    }

    /// On the first pass that refuses a module, its path appears in both
    /// `Result.refusals` and `outcome.failures`. Read refusals first to avoid
    /// showing the same failure twice. Suspected download damage appears
    /// only in failures until another pass confirms it.
    public struct Refusal: Equatable, Sendable {
        public let source: String
        public let path: String
        public let revision: String
        public let reason: String

        public init(source: String, path: String, revision: String, reason: String) {
            self.source = source
            self.path = path
            self.revision = revision
            self.reason = reason
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            LampExactID.same(lhs.source, rhs.source) && LampExactID.same(lhs.path, rhs.path)
                && LampExactID.same(lhs.revision, rhs.revision) && lhs.reason == rhs.reason
        }
    }
}

/// The library pass and an explicit reset share the records' exclusion.
/// A refusal is never evidence of having installed a file.
struct LampSyncModuleRefusals {
    typealias Member = LampSyncLibraryPass.SetAside

    // Bump when install rules change so an upgrade can accept old downloads.
    static let rules = 1

    fileprivate enum Damage: String, Codable {
        case decompression, archive, integrity

        init?(_ error: Error) {
            switch error {
            case LampLibraryError.decompressionFailed: self = .decompression
            case LampPortableModuleInspector.InspectionError.invalidArchive: self = .archive
            case LampLibraryError.integrityCheckFailed: self = .integrity
            default: return nil
            }
        }
    }

    private struct Entry: Codable, Hashable {
        let member: Member
        let pending: Damage?
    }

    private struct Cache: Codable {
        let rules: Int
        let entries: Set<Entry>
    }

    private static func file(in root: URL) -> URL {
        root.appendingPathComponent(".lamp-sync-module-refusals.json")
    }

    static func clear(root: URL) throws {
        try JSONEncoder().encode(Cache(rules: rules, entries: [])).write(to: file(in: root), options: .atomic)
    }

    private let log: LampSyncLog
    private let url: URL
    private let previous: Set<Entry>
    private var rulesChanged = false
    private var invalidated: Set<LampExactID> = []

    init(root: URL, fileManager: FileManager, log: @escaping LampSyncLog) {
        self.log = log
        url = Self.file(in: root)
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadUnknown)
            }
            let cache = try JSONDecoder().decode(Cache.self, from: Data(contentsOf: url))
            rulesChanged = cache.rules != Self.rules
            previous = rulesChanged ? [] : cache.entries.filter { $0.member.revision != nil }
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            previous = []
        } catch {
            log(.warning, "Could not read module refusals. Sync will retry those modules.", String(describing: error))
            previous = []
        }
    }

    mutating func gather(
        _ client: Set<Member>, source: String, editablePaths: [String], into files: inout LampSyncBundlePass.Gathered
    ) {
        var choices = client
        // A local import or edit since a refusal must be able to sync.
        // Explicit client choices have their own lifetime.
        let here = previous.filter { LampExactID.same($0.member.source, source) }
        if !here.isEmpty {
            let local = Set(files.local.map(\.path)).union(files.heldWithoutAFile)
                .union(files.refused.keys).union(files.deletedLocally.keys).union(editablePaths)
            let held = Set(local.map(LampSyncBundlePass.folded))
            for entry in here {
                let path = entry.member.path
                guard LampSyncFolderLayout.remoteModuleID(of: path) != nil else { continue }
                if held.contains(LampSyncBundlePass.folded(path)) {
                    invalidated.insert(LampExactID(path))
                } else if entry.pending == nil {
                    choices.insert(entry.member)
                }
            }
        }
        for member in choices where LampExactID.same(member.source, source) {
            guard case .module = LampSyncFolderLayout.kind(of: member.path) else { continue }
            if let revision = member.revision {
                files.withheldRevisions[LampExactID(member.path), default: []].insert(revision)
            } else {
                files.withheld.insert(member.path)
            }
        }
    }

    // The bundle and records are already committed, so a cache failure must preserve the pass result.
    @MainActor func record(
        _ outcome: LampSyncBundlePass.Outcome, source: String, library: LampLibrary
    ) async -> [LampSyncLibraryPass.Refusal] {
        guard rulesChanged || !previous.isEmpty || !outcome.failedInstalls.isEmpty else { return [] }
        let kept = Set(outcome.keptLocal.map(LampExactID.init))
        var replaced = Set((outcome.installed + outcome.reconciled).map(LampExactID.init)).subtracting(kept)
        replaced.formUnion(invalidated)
        var notices: [LampSyncLibraryPass.Refusal] = []
        var additions = Set<Entry>()
        var candidates = outcome.failedInstalls.filter { path, _, error in
            guard case .module = LampSyncFolderLayout.kind(of: path),
                  LampSyncFolderLayout.remoteModuleID(of: path) != nil else { return false }
            return !LampSyncLibrarySide.mergedIntoTheLibrary(path) && Self.isRefusal(error)
        }
        // An editable owner can appear during download under another spelling
        // of this path, before it has an exported file.
        if !candidates.isEmpty {
            do {
                let owners = try await library.editableModules()
                let held = try Set(owners.map { module in
                    LampSyncBundlePass.folded(try LampSyncFolderLayout.modulePath(
                        kind: LampSyncContentKind(module.kind), moduleID: module.id
                    ))
                })
                candidates.removeAll { held.contains(LampSyncBundlePass.folded($0.path)) }
            } catch {
                log(.warning, "Could not check editable modules. Sync will retry failed installs.", String(describing: error))
                candidates.removeAll()
            }
        }
        for (path, revision, error) in candidates {
            replaced.insert(LampExactID(path))
            let member = Member(source: source, path: path, revision: revision)
            // A short response can look like a damaged archive. Some stores
            // report no size, so require the same damage on two passes.
            if let damage = Damage(error), !previous.contains(where: {
                $0.pending == damage && LampExactID.same($0.member.source, source)
                    && LampExactID.same($0.member.path, path)
                    && LampSyncConditionalWrite.namesSameRevision($0.member.revision, revision)
            }) {
                additions.insert(Entry(member: member, pending: damage))
                continue
            }
            additions.insert(Entry(member: member, pending: nil))
            notices.append(.init(source: source, path: path, revision: revision, reason: Self.reason(error)))
        }
        let manifest = outcome.written?.bundle.manifest
        let entries = previous.filter {
            !LampExactID.same($0.member.source, source) || !replaced.contains(LampExactID($0.member.path))
        }.union(additions).filter {
            guard LampExactID.same($0.member.source, source) else { return true }
            let entry = manifest?.entry(at: $0.member.path)
            return entry?.isMember == true && LampExactID.same(entry?.path, $0.member.path)
        }
        if rulesChanged || entries != previous {
            do {
                try JSONEncoder().encode(Cache(rules: Self.rules, entries: entries)).write(to: url, options: .atomic)
            } catch {
                log(.warning, "Could not save module refusals. Sync may retry those modules.", String(describing: error))
            }
        }
        return notices
    }

    private static func reason(_ error: Error) -> String {
        func name(_ kind: LampModuleKind) -> String { kind == .devotional ? "writing" : kind.rawValue }
        switch error {
        case LampLibraryError.moduleKindConflict(let id, let installed, let incoming):
            return "Cannot install the \(name(incoming)) module ‘\(id)’. An installed \(name(installed)) module already uses that identifier."
        case LampPortableModuleInspector.InspectionError.wrongKind(let expected, let actual):
            return "The portable module is \(name(actual)), not \(name(expected))."
        default:
            return error.localizedDescription
        }
    }

    /// Filesystem failures, cancellation and database access errors give
    /// no reason to expect the same failure on a later attempt.
    static func isRefusal(_ error: Error) -> Bool {
        switch error {
        case let error as LampLibraryError where error == LampLibrary.repeatedVerse:
            true
        case LampLibraryError.unsafeModuleIdentifier, LampLibraryError.reservedModuleIdentifier,
             LampLibraryError.moduleKindConflict, LampLibraryError.moduleIdentifierMismatch,
             LampLibraryError.decompressionFailed, LampLibraryError.moduleTooLarge,
             LampLibraryError.integrityCheckFailed, LampLibraryError.unsupportedModuleSchema,
             LampLibraryError.missingModuleMetadata, LampLibraryError.invalidModuleMedia,
             is LampPortableModuleInspector.InspectionError:
            true
        default:
            false
        }
    }
}
