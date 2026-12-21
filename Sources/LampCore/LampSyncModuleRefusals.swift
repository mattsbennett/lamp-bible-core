import Foundation
import LampModuleKit

extension LampSyncLibraryPass {
    /// A member this device leaves on one server. With no revision the
    /// choice lasts for as long as the client supplies it.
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

    /// The first failed install of this revision. The same failure is in
    /// the pass's failures, so a client can explain it in place.
    public struct Refusal: Sendable {
        public let source: String
        public let path: String
        public let revision: String
        public let reason: String
    }
}

/// Only the library pass writes this file, under the same exclusion as
/// the records. A refusal is never evidence of having installed a file.
struct LampSyncModuleRefusals {
    typealias Member = LampSyncLibraryPass.SetAside
    private let url: URL
    private var refused: Set<Member>

    init(root: URL, fileManager: FileManager) throws {
        url = root.appendingPathComponent(".lamp-sync-module-refusals.json")
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadUnknown)
            }
            // A damaged cache costs another install attempt. Only a
            // client can withhold an unversioned path indefinitely.
            refused = try JSONDecoder().decode(Set<Member>.self, from: Data(contentsOf: url))
                .filter { $0.revision != nil }
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile, is DecodingError {
            refused = []
        }
    }

    func gather(_ client: Set<Member>, source: String, into files: inout LampSyncBundlePass.Gathered) {
        for member in refused.union(client) where LampExactID.same(member.source, source) {
            if let revision = member.revision {
                files.withheldRevisions[LampExactID(member.path), default: []].insert(revision)
            } else {
                files.withheld.insert(member.path)
            }
        }
    }

    mutating func record(
        _ outcome: LampSyncBundlePass.Outcome, source: String
    ) throws -> [LampSyncLibraryPass.Refusal] {
        guard !refused.isEmpty || !outcome.failedInstalls.isEmpty else { return [] }
        let kept = Set(outcome.keptLocal.map(LampExactID.init))
        var replaced = Set((outcome.installed + outcome.reconciled).map(LampExactID.init)).subtracting(kept)
        var notices: [LampSyncLibraryPass.Refusal] = []
        for (path, revision, error) in outcome.failedInstalls {
            guard case .module = LampSyncFolderLayout.kind(of: path),
                  !LampSyncLibrarySide.mergedIntoTheLibrary(path), Self.isRefusal(error) else { continue }
            replaced.insert(LampExactID(path))
            notices.append(.init(source: source, path: path, revision: revision, reason: Self.reason(error)))
        }
        let previous = refused
        refused = refused.filter { !LampExactID.same($0.source, source) || !replaced.contains(LampExactID($0.path)) }
        for notice in notices {
            refused.insert(Member(source: source, path: notice.path, revision: notice.revision))
        }
        if refused != previous {
            try JSONEncoder().encode(refused).write(to: url, options: .atomic)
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
