import Foundation

/// Orders a backend change so remote preparation succeeds before local state
/// changes. Provider selection is persisted before a destructive wipe, then
/// activated only after the wipe succeeds. Earlier remote writes are not
/// rolled back if a later stage fails.
///
/// Keep per-path sync records separate by provider so a revision agreed
/// with one provider is never offered to another. When the phone wipes
/// personal data it forgets personal module records at every source.
/// On switching back, sync downloads or merges a server module with
/// no local agreement before it can overwrite the server copy
/// (`Verification/SyncMerge.lean`: `noRecordNeverOverwrites`).
public enum LampSyncBackendTransition {
    public enum TransitionError: Error, LocalizedError {
        case rollbackFailed(wipeError: Error, rollbackError: Error)

        public var errorDescription: String? {
            switch self {
            case .rollbackFailed(let wipeError, let rollbackError):
                "The local reset failed (\(wipeError.localizedDescription)), and restoring the previous backend failed (\(rollbackError.localizedDescription))."
            }
        }
    }

    public static func run<Selection>(
        wipeLocalAfterPublish: Bool,
        pullAndMerge: () async throws -> Void,
        publish: () async throws -> Void,
        persistBackend: () async throws -> Selection,
        wipeLocal: () async throws -> Void,
        rollbackBackend: (Selection) async throws -> Void,
        activateBackend: (Selection) async -> Void
    ) async throws {
        try await LampSyncEngine.run(
            pullAndMerge: pullAndMerge,
            publish: publish,
            complete: {
                let selection = try await persistBackend()
                if wipeLocalAfterPublish {
                    do {
                        try await wipeLocal()
                    } catch {
                        let wipeError = error
                        do {
                            try await rollbackBackend(selection)
                        } catch {
                            throw TransitionError.rollbackFailed(
                                wipeError: wipeError,
                                rollbackError: error
                            )
                        }
                        throw wipeError
                    }
                }
                await activateBackend(selection)
            }
        )
    }
}
