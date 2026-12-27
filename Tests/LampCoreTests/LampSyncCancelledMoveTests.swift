import Foundation
@testable import LampModuleKit
import Testing
@testable import LampCore

/// The one-time moves, called off as sync is turned off or pointed elsewhere:
/// nothing more is asked of the server left, except that a first bundle on
/// its way arrives and is answered for.
struct LampSyncCancelledMoveTests {
    enum Move: CaseIterable { case mac, phone }

    /// As both stores treat a cancelled task: no request starts, and one under
    /// way ends in an error, whether or not the server took it, unless its
    /// answer was already here.
    private final class Store: LampSyncLibraryPassInstallChecksTests.MemoryStore, @unchecked Sendable {
        private let lock = NSLock()
        private var made: [String] = []
        private var stopsAt: Int?
        private var answersFirst = false
        private var move: Task<LampSyncSettingsStore.Snapshot, any Error>?

        var requests: [String] { lock.withLock { made } }

        func start(
            stoppingAt index: Int?, answersFirst: Bool, _ move: () -> Task<LampSyncSettingsStore.Snapshot, any Error>
        ) -> Task<LampSyncSettingsStore.Snapshot, any Error> {
            lock.withLock {
                (made, stopsAt, self.answersFirst) = ([], index, answersFirst)
                let task = move()
                self.move = task
                return task
            }
        }

        private func request<T>(_ name: String, _ answer: () async throws -> T) async throws -> T {
            try Task.checkCancellation()
            let throwsWhenStopped = lock.withLock {
                made.append(name)
                if made.count - 1 == stopsAt { move?.cancel() }
                return !answersFirst
            }
            let result = try await answer()
            if throwsWhenStopped, Task.isCancelled { throw URLError(.cancelled) }
            return result
        }

        override func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            try await request("list \(directory)") { try await super.list(directory: directory) }
        }
        override func read(path: String) async throws -> LampSyncRemoteFile? {
            try await request("read \(path)") { try await super.read(path: path) }
        }
        override func revision(path: String) async throws -> String? {
            try await request("ask \(path)") { try await super.revision(path: path) }
        }
        override func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            // Names no revision, as some servers don't, so it's asked for after.
            try await request("write \(path)") {
                _ = try await super.write(data, to: path, condition: condition)
                return nil
            }
        }
    }

    private let picture = Data("png".utf8)

    /// The library as the earlier sync left it, with a picture to copy first.
    private func prepared(
        _ move: Move, stoppingAt index: Int?, answersFirst: Bool = false
    ) async throws -> (Store, Task<LampSyncSettingsStore.Snapshot, any Error>) {
        let store = Store()
        var archive = try LampSyncSettingsArchive.replacingData(Data("phone".utf8), in: nil)
        if move == .mac {
            archive = try archive.replacingEntry(at: LampPortableBackupLayout.settingsPath, with: Data("mac".utf8))
        }
        _ = try await store.write(archive.compressedData(), to: LampSyncSettingsStore.path, condition: .ifAbsent)
        _ = try await store.write(
            picture, to: LampSyncFolderLayout.FormatThree.writingMediaDirectory + "/personal-devotionals/w/a.png",
            condition: .ifAbsent
        )
        let revision = try #require(try await store.revision(path: LampSyncSettingsStore.path))
        let imported = archive
        return (store, store.start(stoppingAt: index, answersFirst: answersFirst) {
            Task {
                switch move {
                case .mac: try await LampSyncLibraryMigration.migrate(
                    in: store, imported: imported, revision: revision, patience: .immediate
                )
                case .phone: try await LampSyncSettingsStore.migratePhoneLibrary(in: store, patience: .immediate)
                }
            }
        })
    }

    @Test(arguments: Move.allCases, [false, true])
    func aMoveCalledOffAsksNothingMoreButFinishesItsLastWrite(_ move: Move, answersFirst: Bool) async throws {
        let (whole, moved) = try await prepared(move, stoppingAt: nil)
        let first = try await moved.value
        let requests = whole.requests
        let last = try #require(requests.lastIndex(of: "write \(LampSyncSettingsStore.path)"))
        #expect(last > 5 && last < requests.count - 1, "\(requests)")

        for index in requests.indices {
            let (store, task) = try await prepared(move, stoppingAt: index, answersFirst: answersFirst)
            if index < last {
                await #expect(throws: (any Error).self, "\(requests[index])") { try await task.value }
                #expect(store.requests == Array(requests[...index]))
            } else {
                let snapshot = try await task.value
                #expect(snapshot.bundle == first.bundle)
                #expect(store.requests == requests)
            }
        }
    }
}
