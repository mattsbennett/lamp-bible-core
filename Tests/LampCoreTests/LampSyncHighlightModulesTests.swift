import Foundation
import LampCore
import LampModuleKit
import Testing

/// A client missing a source's mapping must discover it before choosing a
/// name, or it may publish a second module for the same set.
struct LampSyncHighlightModulesTests {
    /// A set the ledger records as deleted queues its file's deletion, but
    /// not while this client still publishes that file: it outlived the
    /// deletion, and a queued deletion would keep it off the server for good.
    @Test func aSetDeletionIsQueuedOnlyForASetNoLongerHeld() {
        var ledger = LampPersonalDeletionLedger()
        ledger.set(.init(presentSince: 100, deletedAt: 500), kind: .highlightSet, key: "gone")
        ledger.set(.init(presentSince: 100, deletedAt: 600), kind: .highlightSet, key: "kept")
        ledger.set(.init(presentSince: 900), kind: .highlightSet, key: "live")
        let moduleIDs = ["gone": "gone-highlights", "kept": "kept-highlights", "live": "live-highlights"]

        // "kept" was edited here after its deletion, in seconds only.
        let queued = LampSyncHighlightModules.queuedDeletions(
            in: ledger, moduleIDs: moduleIDs,
            held: ["Highlights/kept-highlights.lamp", "Highlights/live-highlights.lamp"],
            lastModified: ["kept": 1, "live": 0]
        )

        #expect(queued == ["Highlights/gone-highlights.lamp": 500])
    }

    /// A set deleted after its copy was gathered: the copy is stale, and the
    /// deletion is still queued.
    @Test func aStaleGatheredCopyDoesNotHideItsSetsDeletion() {
        var ledger = LampPersonalDeletionLedger()
        ledger.set(.init(presentSince: 100, deletedAt: 5_000), kind: .highlightSet, key: "set")

        let queued = LampSyncHighlightModules.queuedDeletions(
            in: ledger, moduleIDs: ["set": "set-highlights"],
            held: ["Highlights/set-highlights.lamp"], lastModified: ["set": 2]
        )

        #expect(queued == ["Highlights/set-highlights.lamp": 5_000])
    }

    /// A deleted set's path that another set here now publishes (the phone
    /// names a new set on a translation by the module ID the old one had)
    /// queues nothing: asked of that path for good, the old set's deletion
    /// tombstoned the new set's file and reaped it.
    @Test func aDeletedSetsPathThatAnotherSetPublishesQueuesNothing() {
        var ledger = LampPersonalDeletionLedger()
        ledger.set(.init(presentSince: 100, deletedAt: 500), kind: .highlightSet, key: "old")
        let moduleIDs = ["old": "esvs-highlights", "new": "esvs-highlights"]

        let held = LampSyncHighlightModules.queuedDeletions(
            in: ledger, moduleIDs: moduleIDs, held: ["Highlights/esvs-highlights.lamp"], lastModified: ["new": 900]
        )
        #expect(held.isEmpty)
        // Not gathered yet (made after the gather, or its export failed): the
        // path is still the other set's.
        let unheld = LampSyncHighlightModules.queuedDeletions(
            in: ledger, moduleIDs: moduleIDs, held: [], lastModified: ["new": 900]
        )
        #expect(unheld.isEmpty)
    }

    /// Two sets deleted one after the other at one path: the file there was the
    /// second's. Many pairs, since a dictionary's order can hide the wrong one.
    @Test func theLastOfTheSetsDeletedAtAPathDatesItsRemoval() {
        for index in 0..<50 {
            var ledger = LampPersonalDeletionLedger()
            ledger.set(.init(presentSince: 100, deletedAt: 500), kind: .highlightSet, key: "first-\(index)")
            ledger.set(.init(presentSince: 600, deletedAt: 900), kind: .highlightSet, key: "second-\(index)")
            let queued = LampSyncHighlightModules.queuedDeletions(
                in: ledger, moduleIDs: ["first-\(index)": "esvs-highlights", "second-\(index)": "esvs-highlights"],
                held: [], lastModified: [:]
            )
            #expect(queued == ["Highlights/esvs-highlights.lamp": 900])
        }
    }

    @Test func aMintedIdentityIsDerivedFromTheSetAndSafeForAPath() {
        #expect(LampSyncHighlightModules.mintedModuleID(forSet: "ESVs") == "esvs-highlights")
        #expect(
            LampSyncHighlightModules.mintedModuleID(forSet: "My Highlights")
                == "my-highlights-highlights"
        )
        // Nothing that could leave the folder it belongs in.
        for awkward in ["../escape", "a/b", "", "???"] {
            let minted = LampSyncHighlightModules.mintedModuleID(forSet: awkward)
            #expect(!minted.contains("/"))
            #expect(!minted.contains(".."))
            #expect(
                (try? LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: minted)) != nil,
                "a minted ID must be spellable as a path: \(minted)"
            )
        }
    }

    @Test func mintingSkipsCaseAliasesOfTheBaseAndSuffix() {
        let name = LampSyncHighlightModules.mintedModuleID(
            forSet: "kjv", avoiding: ["KJV-highlights", "kjv-Highlights-2"]
        )
        #expect(name == "kjv-highlights-3")
    }

    @Test func anEmptyHighlightsFolderYieldsNothingRatherThanFailing() async throws {
        #expect(try await LampSyncHighlightModules.discover(in: EmptyStore()).isEmpty)
    }

    /// A module whose contents cannot be read teaches nothing, and must not
    /// stop the rest from being read.
    @Test func anUnreadableModuleIsSkipped() async throws {
        let store = HighlightsStore(bodies: [
            "Highlights/one.lamp": Data("not a module".utf8),
            "Highlights/two.lamp": Data("also not".utf8),
        ])
        #expect(try await LampSyncHighlightModules.discover(in: store).isEmpty)
    }
}

private struct EmptyStore: LampSyncRemoteStore {
    func list(directory: String) async throws -> [LampSyncRemoteEntry]? { nil }
    func read(path: String) async throws -> LampSyncRemoteFile? { nil }
    func revision(path: String) async throws -> String? { nil }
    func write(
        _ data: Data, to path: String, condition: LampSyncWriteCondition
    ) async throws -> String? { nil }
}

private struct HighlightsStore: LampSyncRemoteStore {
    let bodies: [String: Data]

    func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
        bodies.keys.sorted().map { path in
            LampSyncRemoteEntry(
                path: path,
                name: String(path.split(separator: "/").last ?? ""),
                isDirectory: false,
                revision: "\"\(path)\"",
                modifiedAt: nil,
                size: Int64(bodies[path]?.count ?? 0)
            )
        }
    }

    func read(path: String) async throws -> LampSyncRemoteFile? {
        bodies[path].map { LampSyncRemoteFile(data: $0, revision: "\"\(path)\"") }
    }

    func revision(path: String) async throws -> String? { bodies[path] == nil ? nil : "\"\(path)\"" }

    func write(
        _ data: Data, to path: String, condition: LampSyncWriteCondition
    ) async throws -> String? { nil }
}

/// A recorded set-to-module mapping outlives the sets in it, and the phone
/// reuses a module ID as soon as the set holding it goes. Together those make
/// one module ID point at two sets, one of them gone — and a pass that acts on
/// a path has to pick the live one every time, not most of the time.
struct HighlightSetIDsByModuleTests {
    @Test func thesetAModuleStandsForIsTheOneThatStillExists() {
        // The phone's naming: delete a YLT set, make another, and it is
        // `ylt-highlights` again. This client learned both.
        let mapping = [
            LampExactID("set-deleted-earlier"): "ylt-highlights",
            LampExactID("set-made-just-now"): "ylt-highlights",
        ]

        let resolved = LampSyncHighlightModules.setIDsByModule(
            mapping, existingSetIDs: ["set-made-just-now"]
        )

        #expect(
            resolved[LampExactID("ylt-highlights")] == "set-made-just-now",
            "inverting the whole mapping picks whichever came out first, which is unordered"
        )
    }

    /// Run it enough times to catch an answer that depends on dictionary
    /// order. A per-process hash seed means one run proves nothing: the
    /// version this replaced passed and failed the same assertion on
    /// different launches.
    @Test func theanswerDoesNotDependOnDictionaryOrder() {
        for index in 0..<200 {
            let stale = "set-deleted-\(index)"
            let live = "set-live-\(index)"
            let resolved = LampSyncHighlightModules.setIDsByModule(
                [LampExactID(stale): "ylt-highlights", LampExactID(live): "ylt-highlights"],
                existingSetIDs: [live]
            )
            #expect(resolved[LampExactID("ylt-highlights")] == live)
        }
    }

    /// A set with no recorded module ID contributes nothing rather than an
    /// empty or guessed entry: the pass must not be handed a module ID it
    /// cannot justify.
    @Test func asetWithNoRecordedModuleIsLeftOut() {
        let resolved = LampSyncHighlightModules.setIDsByModule(
            [LampExactID("mapped"): "esvs-highlights"], existingSetIDs: ["mapped", "never-synced"]
        )

        #expect(resolved == [LampExactID("esvs-highlights"): "mapped"])
    }
}
