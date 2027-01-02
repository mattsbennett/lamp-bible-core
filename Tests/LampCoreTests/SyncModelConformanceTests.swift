import Foundation
import GRDB
import Testing
@testable import LampCore
@testable import LampModuleKit

/// The Lean sync model, checked with the other suites, and held to the Swift
/// code it describes.
///
/// `Verification/SyncMerge.lean` proves properties of small models of the
/// sync decisions, and prints a `CONFORMANCE` table of each model's answers.
/// These tests check the proofs go through, then ask the shipped Swift
/// decision every question in each table. A decision changed on one side and
/// not the other fails here, which is what keeps the model from drifting.
///
/// Lean comes from elan (`brew install elan-init`); the version is pinned by
/// `lean-toolchain`. On a machine without it, `LAMP_SKIP_LEAN=1` skips these
/// tests by name rather than letting them pass.
enum SyncModel {
    struct Run {
        let status: Int32
        let lines: [String]
        let problem: String?
    }

    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static let modelURL = packageRoot.appendingPathComponent("Verification/SyncMerge.lean")

    static var skipped: Bool {
        ProcessInfo.processInfo.environment["LAMP_SKIP_LEAN"] == "1"
    }

    /// One run of the model, shared by every test here: checking it takes a
    /// few seconds, and its tables do not change within a test run.
    static let run: Run = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            ProcessInfo.processInfo.environment["LAMP_ELAN"],
            "\(home)/.elan/bin/elan",
            "/opt/homebrew/bin/elan",
            "/usr/local/bin/elan",
        ].compactMap { $0 }
        guard let elan = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return Run(
                status: -1, lines: [],
                problem: "Lean checks the sync model, and elan was not found. Install it with "
                    + "`brew install elan-init` (see Verification/README.md), or set "
                    + "LAMP_SKIP_LEAN=1 on a machine that cannot."
            )
        }
        let toolchain = (try? String(
            contentsOf: packageRoot.appendingPathComponent("lean-toolchain"), encoding: .utf8
        ))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "stable"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: elan)
        process.arguments = ["run", toolchain, "lean", modelURL.path]
        process.currentDirectoryURL = packageRoot
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
        } catch {
            return Run(status: -1, lines: [], problem: "Could not run Lean: \(error)")
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        return Run(status: process.terminationStatus, lines: lines, problem: nil)
    }()

    /// The inputs and answer of every case the model printed for `rule`.
    static func cases(_ rule: String) -> [[String]] {
        run.lines.compactMap { line in
            let fields = line.split(separator: " ").map(String.init)
            guard fields.count > 2, fields[0] == "CONFORMANCE", fields[1] == rule else { return nil }
            return Array(fields.dropFirst(2))
        }
    }

    static var rules: Set<String> {
        Set(run.lines.compactMap { line in
            let fields = line.split(separator: " ")
            return fields.count > 1 && fields[0] == "CONFORMANCE" ? String(fields[1]) : nil
        })
    }
}

@Suite(.disabled(if: SyncModel.skipped, "LAMP_SKIP_LEAN=1"))
struct SyncModelConformanceTests {
    /// Every rule the model prints, with the Swift decision it describes.
    static let checkedRules: Set<String> = [
        "installedChoice", "arrivalAgreed", "adoptedItem",
        "documentSavedAt", "documentAgreement", "documentMarksSavedAt", "keptSavedAt",
        "moduleRecord", "moduleRecordStamp", "moduleFileReadOnly", "adoptsInstalled", "arrivalRoute", "moduleExportAgreed", "moduleRemoval", "removalFate",
        "queuedRemoval", "removalNamesServer", "recordsAtStart", "recordsAtEnd", "recordsAtStop",
        "deckStanding", "sendsDeckDeletion",
        "fileAnswers", "exportAnswersTheFile", "offersSomethingNew", "decide", "importOutcome", "staleSetAside",
        "landing", "tombstone", "tombstoneSecondsCopy", "tombstoneMerge", "baselessReading",
        "namesSameRevision", "needsImport", "preferenceMerge", "replaceFile", "deckPull",
        "mergeMembership", "chooseWholeValue", "chooseReading", "folderSealAccepts",
        "confirmWrite", "webDAVPresence", "webDAVDirectoryReady",
        "guardedETagCondition", "cancellableRunTrace", "backendTransition",
        "selectedCandidateIndex", "moduleFolderListing", "initialSync",
        "mediaBatchComplete", "referencedMediaPhaseComplete", "macHighlightAllowsPublish", "archiveCaptureChoice",
        "sameColumn", "manifestMerge", "recordWrite", "nameOwnWrite", "adoptFile", "pruneTombstone",
        "filePlanAction", "recordIsShared", "confirmNamed", "fetchModulePicture", "installedModuleSavedAt", "prefersLocalInstall", "deleteTarget", "deckFileAction", "deckConflict", "deckSave", "listedRevision", "ownWriteIsUnnamed", "fetchedAgain", "recordsAdeletion",
        "reviewWording", "reviewRouting", "reviewFate",
        "deletionNotCarriedOut", "settingsUpdate", "bundlePathHolds", "directoryWrite", "directoryResolve",
        "settleStep", "settleTakes", "isTheDeletedCopy", "besideMayBeTheNamed", "settleReplaces",
        "directoryDelete", "emptyBundlePath", "versionMerges", "settingsWrite", "copiesStep", "copyMerge", "versionMerge",
        "preferenceStamp", "bundleRead", "earlierLibrary", "mayClaim", "archiveKeeper", "entryFate",
        "macMigrationStep", "writeOutcome", "passTrace",
        "formatFourPath", "formatFourEntry", "formatFourMoveStep", "formatFourCopy", "fetchedForMerge", "changedSinceUpload",
        "saveStamp", "deletionStamp", "sourceAttachment", "sourceRemoval",
        "planMark", "planStamp", "planApply", "planVersionMerge", "planContribution",
        "readingPosition", "readingStamp", "readingVersionMerge", "readingContribution",
        "reviewMerge", "reviewFollow", "documentMerge", "documentDeletion", "openedDocumentSave",
        "takesOldDocument",
        "mergedRecord", "asksRevision",
        "probeWorkHolds", "probeStartsAPass",
        "workspaceStatus", "workspaceDue", "workspaceStep", "workspaceServerInUse", "workspaceIdleAfter", "workspaceSameFolder", "workspaceMayGo", "workspaceDaysBorneOut", "workspaceRemoval", "workspaceActsOn", "workspaceTryKept",
        "writingFilesSwept", "sourceUnderTombstone", "removalIsNamed", "sourceStaysAway", "waitsForItsList", "namedCopyWait", "owesAnotherPass", "fetchedSourceSince", "workspaceFileLeft", "documentSaveFate", "joinDocumentSave", "documentDeletionStamp", "queuedDeletionStamp", "defersDeletion",
        "belongsToServer", "collectionNumber", "unknownCollectionNumber", "markWhenNumbered",
        "turnedDeletion", "ownDeletionBelongs", "arrivedDeletionKeeps",
        "setForModule", "foldSurvivor", "foldKeeps", "foldsIntoDefault", "pathDeletion",
    ]

    // MARK: - The model itself

    @Test func theModelChecks() throws {
        let run = SyncModel.run
        if let problem = run.problem { Issue.record("\(problem)"); return }
        #expect(run.status == 0, "Lean rejected the model:\n\(run.lines.prefix(40).joined(separator: "\n"))")
        // A warning — `sorry`, an unused hypothesis gone stale — is something
        // to read, so anything printed besides the tables fails too.
        let other = run.lines.filter { !$0.hasPrefix("CONFORMANCE ") && !$0.hasPrefix("SYSTEMCHECK ") }
        #expect(other.isEmpty, "Lean printed more than its tables:\n\(other.prefix(40).joined(separator: "\n"))")
    }

    /// The per-file system model's checks: every run up to the model's bound,
    /// settled, holds each property. Each line is a check, the runs made and
    /// the runs that failed.
    @Test func filePassesHold() throws {
        let run = SyncModel.run
        if let problem = run.problem { Issue.record("\(problem)"); return }
        let checks = run.lines.filter { $0.hasPrefix("SYSTEMCHECK ") }.map { $0.split(separator: " ").map(String.init) }
        #expect(Set(checks.map { $0[1] }) == [
            "converges", "quiet", "noLostEdit", "deletionSticks", "neverDeleted",
            "aNamedDeletionSticks", "aLaterPickIsKept", "settles", "quietMeansTheSame", "eraseNeverEmptiesTheServer",
            "noUnsyncedRowIsLost", "SetFold", "DefaultFold",
            "firstMeetingLosesNothing", "aDeletionGoesEverywhere", "aDeletionIsUndoneOnceAtMost",
            "whatCameFromAServerGoesWithIt", "whatNeverCameFromAServerLeavesItsItem", "oneServerIsAsItWas",
        ])
        for check in checks {
            #expect(check.count == 4 && (Int(check[2]) ?? 0) > 0 && check[3] == "0", "\(check.joined(separator: " "))")
        }
        // Dropping the in-pass erase from the enumeration still leaves
        // every property green, but exercises far fewer runs.
        let erasures = try #require(checks.first { $0[1] == "eraseNeverEmptiesTheServer" })
        #expect(Int(erasures[2]) == 153_439)
    }

    /// A table nobody checks is a model nobody holds to the code, and a
    /// checker with no table checks nothing.
    @Test func everyTableIsCheckedAndEveryCheckHasATable() throws {
        try #require(SyncModel.run.problem == nil)
        #expect(SyncModel.rules.subtracting(Self.checkedRules).isEmpty,
                "Tables with no Swift check: \(SyncModel.rules.subtracting(Self.checkedRules).sorted())")
        #expect(Self.checkedRules.subtracting(SyncModel.rules).isEmpty,
                "Swift checks with no table: \(Self.checkedRules.subtracting(SyncModel.rules).sorted())")
    }

    // MARK: - Highlight modules

    @Test func foldsIntoDefault() throws {
        let uuid = "bdbf1207-9975-4da3-bcf0-fc41539f6a27"
        try conform("foldsIntoDefault") { f in
            let reader = LampHighlightSet(
                id: f[0] == "true" ? "personal-highlights:KJVs" : "personal-highlights:KJV",
                name: "Mine", translationID: "KJV"
            )
            let stem = f[3] == "mint" ? uuid : f[3] == "empty" ? "" : "kjv"
            let module: String? = switch f[3] {
            case "missing": nil
            case "suffix": "kjv-highlights-2"
            case "upper": "KJV-highlights"
            default: stem + "-highlights"
            }
            let phone = LampHighlightSet(
                id: f[2] == "true" ? "personal-highlights:Other" : uuid,
                name: f[4] == "true" ? "My \(stem.uppercased()) Highlights" : "Study",
                translationID: f[1] == "true" ? "KJVs" : "Other", moduleID: module
            )
            return LampSyncHighlightModules.foldsIntoDefault(phone, default: reader) == (f[5] == "true")
        }
    }

    @Test func pathDeletion() throws {
        try conform("pathDeletion") { f in
            switch LampSyncHighlightModules.pathDeletion(owner: f[0] == "-" ? nil : f[0], ambiguous: f[1] == "true") {
            case .done: f[2] == "done"
            case .ambiguous: f[2] == "ambiguous"
            case .remove(let id): f[2] == id
            }
        }
    }

    @Test func foldSurvivor() throws {
        let ids = ["1": "a", "2": "b", "3": "personal-highlights:A", "4": "personal-highlights:B"]
        try conform("foldSurvivor") { f in
            let answer = LampSyncHighlightModules.foldSurvivor(ids[f[0]]!, ids[f[1]]!, fileSet: ids[f[2]])
            return LampExactID.same(answer, ids[f[3]])
        }
    }

    @Test func foldKeeps() throws {
        try conform("foldKeeps") { f in
            let stays = LampSyncHighlightModules.staysAsSetsFold(
                .init(presentSince: Int64(f[0]), deletedAt: Int64(f[1])),
                other: .init(presentSince: Int64(f[2]), deletedAt: Int64(f[3]))
            )
            return "\(stays)" == f[4]
        }
    }

    /// The set a module ID stands for is the first set that exists, in the
    /// library's order, published under it.
    @Test func setForModule() throws {
        try conform("setForModule") { f in
            let moduleIDsBySet = Dictionary(uniqueKeysWithValues: f[0].split(separator: ",").compactMap { pair in
                let parts = pair.split(separator: ":").map(String.init)
                return parts[1] == "-" ? nil : (LampExactID(parts[0]), parts[1])
            })
            let existing = f[1] == "-" ? [] : f[1].split(separator: ",").map(String.init)
            let answer = LampSyncHighlightModules.setIDsByModule(moduleIDsBySet, existingSetIDs: existing)[LampExactID(f[2])]
            return LampExactID.same(answer ?? "-", f[3])
        }
    }

    // MARK: - Record decisions

    private func record(_ time: String, _ rank: String) -> LampSyncEditableModules.ModuleRecord {
        // Each higher field wins even when the next field sorts lower.
        let name = rank == "5" ? "Café" : "Cafe\u{301}"
        let version: String? = switch rank {
        case "1": ""
        case "2": "v"
        default: nil
        }
        return .init(name: name, description: rank == "4" ? "D" : nil,
                     author: rank == "3" ? "A" : nil, version: version, renamedAt: Int64(time))
    }

    @Test func adoptsInstalled() throws {
        #expect(SyncModel.cases("adoptsInstalled").count == 16)
        try conform("adoptsInstalled") { f in
            guard f.count == 5 else { return false }
            return LampSyncEditableModules.adoptsInstalled(
                adopts: f[0] == "true", readOnly: f[1] == "true", repeatedVerse: f[2] == "true",
                idRefused: f[3] == "true"
            ) == (f[4] == "true")
        }
    }

    @Test func moduleRemoval() throws {
        try conform("moduleRemoval") { f in
            let decision = LampSyncEditableModules.removal(
                held: f[0] == "true", gathered: Int64(f[1]), current: Int64(f[2])
            )
            return "\(decision)" == f[3]
        }
    }

    @Test func queuedRemoval() throws {
        try conform("queuedRemoval") { f in
            LampSyncRemovedModules.fate(
                namedHere: f[0] == "true", namedElsewhere: f[1] == "true",
                judged: f[2] == "true"
            ).rawValue == f[3]
        }
    }

    @Test func removalNamesServer() throws {
        try conform("removalNamesServer") { f in
            let (name, here) = (Int(f[0]), Int(f[1]))
            return LampSyncRemovedModules.isNamed(
                bySameAccount: name.flatMap { name in here.map { $0 == name } }, hasSeveralAccounts: f[2] == "true"
            ) == (f[3] == "true")
        }
    }

    /// The records of one address, whose they are written as in the tables.
    private func records(_ whose: String, empty: Bool = false) -> LampSyncFileRecords {
        var records = LampSyncFileRecords()
        if empty { records.sources["a"] = .init() } else { records.recordInstall("Books/a.lamp", in: "a", revision: "1") }
        let begun = whose.hasPrefix("begun")
        records.sources["a"]?.account = Int(begun ? String(whose.dropFirst(5)) : whose).map(String.init)
        records.sources["a"]?.isBegun = begun ? true : nil
        records.sources["a"]?.isBetweenAccounts = whose == "between" ? true : nil
        return records
    }

    private func whose(_ records: LampSyncFileRecords) -> String? {
        guard let source = records.sources["a"] else { return nil }
        if source.isBetweenAccounts == true { return source.account == nil && source.isBegun == nil ? "between" : nil }
        if source.isBegun == true { return source.account.map { "begun\($0)" } }
        return source.account ?? "nobodySaid"
    }

    @Test func recordsAtStart() throws {
        try conform("recordsAtStart") { f in
            let before = records(f[0], empty: f[1] == "true")
            var after = before
            let mustBeSaved = after.beginPass(in: "a", as: Int(f[2]).map(String.init))
            return whose(after) == f[3] && mustBeSaved == (f[3] == "between" && f[0] != "between")
        }
    }

    @Test func recordsAtEnd() throws {
        try conform("recordsAtEnd") { f in
            var after = records(f[0])
            after.endPass(in: "a", as: Int(f[1]).map(String.init), since: records(f[0]), manifest: .init())
            return whose(after) == f[2]
        }
    }

    @Test func recordsAtStop() throws {
        try conform("recordsAtStop") { f in
            let before = records(f[0])
            var after = before
            _ = after.beginPass(in: "a", as: Int(f[1]).map(String.init))
            if f[2] == "true" { after.recordInstall("Books/other.lamp", in: "a", revision: "2") }
            after.stopPass(in: "a", since: before)
            return whose(after) == f[3]
        }
    }

    @Test func deckDeletionsByServer() async throws {
        typealias Decks = LampSyncDecksAtServer
        let path = "Workspaces/Presentations/talk.lampdeck"
        try conform("deckStanding") { f in
            var record = LampSyncFileRecords.Record(uploadedDigest: f[1] == "true" ? "d" : nil, installedRevision: f[2] == "true" ? "1" : nil)
            if f[3] == "true" { record.unanswered = ["e"] }
            var records = LampSyncFileRecords()
            records.sources["a", default: .init()].files[path] = record
            records.sources["a"]?.account = f[0] == "true" ? "x" : "y"
            let standing = Decks(records: records, here: .init("a", account: "x")).standing(ofDeck: "talk")
            let said = switch standing { case .agreed: "agreed"; case .sent: "sent"; case .apart: "apart" }
            return said == f[4] && standing.takesDeletion == (f[5] == "true")
        }
        try #require(SyncModel.run.problem == nil)
        var copies = 0
        for f in SyncModel.cases("sendsDeckDeletion") {
            let standing: Decks.Standing = switch f[0] {
            case "agreed": .agreed
            case "sent": .sent(path: path, digests: ["e"])
            default: .apart
            }
            let copy: Decks.Copy = switch f[1] { case "unknown": .unknown; case "anothers": .anothers; default: .sentFromHere }
            let sending = await Decks.sending(standing) { copies += 1; return copy }
            #expect("\(sending)" == f[2], "\(f)")
        }
        // Only a deck that was only sent is asked about.
        #expect(copies == 3)
    }

    @Test func removalFate() throws {
        try conform("removalFate") { f in
            let fate = LampSyncEditableModules.removalFate(
                pendingConflict: f[0] == "true", exportAgreed: f[1] == "true",
                agreedSecond: Int(f[2]), second: Int(f[3])!, authored: f[4] == "true"
            )
            return "\(fate)" == f[5]
        }
    }

    @Test func editableModuleRoutes() throws {
        typealias Rules = LampSyncEditableModules
        try conform("moduleFileReadOnly") { f in
            Rules.moduleFileReadOnly(isEditable: Int64(f[0])) == (f[1] == "true")
        }
        try conform("arrivalRoute") { f in
            let route = Rules.arrivalRoute(collection: f[0] == "true", heldEditable: f[1] == "true")
            return "\(route)" == f[2]
        }
        try conform("moduleExportAgreed") { f in
            Rules.answersOwnExport(
                unchanged: f[0] == "true", held: record(f[1], f[2]), arrived: record(f[3], f[4])
            ) == (f[5] == "true")
        }
    }

    @Test func editableModuleRecords() throws {
        typealias Rules = LampSyncEditableModules
        try conform("moduleRecord") { f in
            Rules.joinRecord(record(f[0], f[1]), record(f[2], f[3])) == record(f[4], f[5])
        }
        try conform("moduleRecordStamp") { f in
            Rules.stampRecord(now: Int64(f[0])!, held: Int64(f[1])) == Int64(f[2])
        }
    }

    @Test func recordDecision() throws {
        try conform("decide") { f in
            name(LampSyncMerge.decide(
                localModified: Int(f[0]), incomingModified: Int(f[1]), sameContent: f[2] == "true"
            )) == f[3]
        }
    }

    @Test func fileAnswers() throws {
        try conform("fileAnswers") { f in
            let outcomes: [LampSyncImportOutcome] = [.takeIncoming, .keepLocal, .setAside, .stop]
            guard let outcome = outcomes.first(where: { String(describing: $0) == f[0] }) else { return false }
            return LampSyncMerge.fileAnswers(outcome, sameContent: f[1] == "true") == (f[2] == "true")
        }
        try conform("exportAnswersTheFile") { f in
            LampSyncMerge.exportAnswersTheFile(
                unchanged: f[0] == "true", heldBeyondFile: f[1] == "true"
            ) == (f[2] == "true")
        }
    }

    @Test func offersSomethingNew() throws {
        func rows(_ a: String, _ b: String) -> [String: String] {
            ["0": a, "1": b].filter { $0.value != "-" }
        }
        try conform("offersSomethingNew") { f in
            LampSyncMerge.offersSomethingNew(
                remembered: rows(f[0], f[1]), offers: rows(f[2], f[3])
            ) == (f[4] == "true")
        }
    }

    @Test func importOutcome() throws {
        try conform("importOutcome") { f in
            let decision = LampSyncMerge.decide(
                localModified: Int(f[1]), incomingModified: Int(f[2]), sameContent: f[3] == "true"
            )
            return "\(LampSyncMerge.importOutcome(decision, forSync: f[0] == "true", neverSent: f[4] == "true"))" == f[5]
        }
    }

    @Test func staleSetAside() throws {
        try conform("staleSetAside") { f in
            LampSyncMerge.staleSetAside(
                sameAsLive: f[0] == "true", liveModified: Int(f[1])!,
                stashedModified: Int(f[2])!, incomingModified: Int(f[3])!
            ) == (f[4] == "true")
        }
    }

    @Test func baselessReading() throws {
        struct Reading: Equatable { let revision: Int; let body: Int }
        func row(_ field: String) -> [String: Reading] {
            guard field != "-" else { return [:] }
            let parts = field.split(separator: ":").compactMap { Int($0) }
            return ["reading": Reading(revision: parts[0], body: parts[1])]
        }
        try conform("baselessReading") { f in
            let plan = try LampSyncSettingsPlanner.planWithoutBase(
                localSettings: 0, localRevision: 1, localReadings: row(f[0]),
                remoteSettings: 0, remoteRevision: 2, remoteReadings: row(f[1]),
                revision: { $0.revision }
            )
            let merged = plan.readings["reading"].map { "\($0.revision):\($0.body)" } ?? "-"
            return merged == f[2]
        }
    }

    // MARK: - Writes

    @Test func writeLanding() throws {
        try conform("landing") { f in
            let condition: LampSyncWriteCondition = switch f[0] {
            case "unconditional": .unconditional
            case "ifAbsent": .ifAbsent
            default: .ifRevision(quoted(String(f[0].dropFirst("ifRevision:".count))))
            }
            let landing = LampSyncConditionalWrite.landing(
                condition: condition, serverRevision: f[1] == "-" ? nil : quoted(f[1])
            )
            return "\(landing)" == f[2]
        }
    }

    // MARK: - Revisions

    @Test func revisionTokens() throws {
        try conform("namesSameRevision") { f in
            LampSyncConditionalWrite.namesSameRevision(spelled(f[0]), spelled(f[1])) == (f[2] == "true")
        }
    }

    @Test func moduleImportGate() throws {
        try conform("needsImport") { f in
            LampSyncModuleFiles.needsImport(
                isNew: f[0] == "true",
                installedPath: "notes/a.lamp",
                remotePath: f[1] == "true" ? "notes/a.lamp" : "notes/b.lamp",
                installedRevision: f[2] == "-" ? nil : f[2],
                remoteRevision: spelled(f[3])
            ) == (f[4] == "true")
        }
    }

    // MARK: - Archive index and reuse

    // MARK: - Deletion ledgers

    @Test func sourceAttachment() throws {
        let key = "Context/map.pdf"
        let now = Date(timeIntervalSince1970: 1)
        try conform("sourceAttachment") { f in
            var ledger = LampWorkspaceFileLedger()
            if f[0] == "return" {
                ledger.recordDeletion(of: key, now: Date(timeIntervalSince1970: 0))
            }
            ledger.deletedAt[key] = Int64(f[2])
            ledger.presentSince[key] = Int64(f[1])
            switch f[0] {
            case "discovered":
                ledger.synced = [:]
                ledger.noteChanges(present: [key: 7], now: now)
            case "first", "return": ledger.noteChanges(present: [key: 7], now: now)
            case "downloaded": ledger.recordSynced([key: 7], now: now)
            default: return false
            }
            let attached = ledger.portable
            let queued = ledger.recordDeletion(of: key, now: now)
            return queued == Int64(f[5]) && ledger.arrivedAt[key] == 1_000 && attached.presentSince[key] == Int64(f[3])
                && attached.deletedAt[key] == Int64(f[4]) && ledger.deletedAt[key] == Int64(f[5])
        }
    }

    @Test func sourceRemoval() throws {
        try conform("sourceRemoval") { f in
            let live: Result<String?, Error> = switch f[2] {
            case "absent": .success(nil)
            case "unreadable": .failure(CocoaError(.fileReadUnknown))
            default: .success(f[2])
            }
            func stamp(_ index: Int) -> LampSyncSourceAttachment? {
                guard f[index] != "missing" else { return nil }
                return LampSyncSourceAttachment(presentSince: Int64(f[index]), arrivedAt: Int64(f[index + 1]))
            }
            let result = LampWorkspaceSources.sourceRemoval(
                expected: f[0] == "-" ? nil : f[0], gathered: stamp(3), current: stamp(5),
                inventoried: f[1] == "true", live: live
            )
            return result.rawValue == f[7]
        }
    }

    @Test func deletionLedgers() throws {
        // Decks keep no saves of their own; the copy's date stands in, and
        // both times are whole seconds, so the two are directly comparable.
        try conform("tombstone") { f in
            guard f[0] == "-", let copy = Int(f[2]) else { return true }
            var ledger = LampPresentationDeckDeletionLedger()
            if let deleted = Int(f[1]) {
                ledger.record("deck", at: Date(timeIntervalSince1970: TimeInterval(deleted)))
            }
            return ledger.deletes("deck", modifiedAt: Date(timeIntervalSince1970: TimeInterval(copy)))
                == (f[3] == "true")
        }
        // Personal content is the other shape, and it had to stop sharing
        // this table: its saves and deletions are milliseconds while the
        // copy's own modification comes from the file in seconds. Read as
        // the start of that second, a deletion recorded earlier in it beat
        // a later save.
        try conform("tombstoneSecondsCopy") { f in
            LampPersonalDeletionLedger.Entry(
                presentSince: Int64(f[0]), deletedAt: Int64(f[1])
            ).isDeleted(itemModified: Int(f[2])) == (f[3] == "true")
        }
        try conform("tombstoneMerge") { f in
            let merged = LampPersonalDeletionLedger.Entry(presentSince: Int64(f[0]), deletedAt: Int64(f[1]))
                .merged(with: .init(presentSince: Int64(f[2]), deletedAt: Int64(f[3])))
            return merged.presentSince.map { "\($0)" } ?? "-" == f[4]
                && merged.deletedAt.map { "\($0)" } ?? "-" == f[5]
        }
        try conform("saveStamp") { f in
            LampPersonalSaveStamp.save(
                now: Int64(f[0])!, storedSecond: Int(f[1]), deletedAt: Int64(f[2])
            ) == Int64(f[3])!
        }
        try conform("deletionStamp") { f in
            LampPersonalSaveStamp.deletion(
                now: Int64(f[0])!, presentSince: Int64(f[1]), storedSecond: Int(f[2])
            ) == Int64(f[3])!
        }
        try conform("collectionNumber") { f in
            let path = "Notes/study.lamp"
            let met = LampSyncServersMet(servers: Int64(f[0]).map { number in
                [.init(number: number, source: "a", collections: f[1] == "true"
                    ? [.init(path: path, number: Int64(f[2]))] : [])]
            } ?? [])
            return met.server(source: "a", account: nil)?.number(ofCollection: path) == Int64(f[3])
        }
        try conform("belongsToServer") { f in
            LampSyncServersMet.belongs(lastMet: Int64(f[1]), to: Int64(f[0])) == (f[2] == "true")
        }
        try conform("unknownCollectionNumber") { f in
            let apart = ["Notes/one.lamp", "Notes/two.lamp"].enumerated().compactMap { index, path in
                f[index + 1] == "absent" ? nil : LampSyncServersMet.Collection(path: path, number: Int64(f[index + 1]))
            }
            let server = Int64(f[0]).map {
                // Another kind's says nothing of it.
                LampSyncServersMet.Server(number: $0, source: "a", collections: apart + [.init(path: "Highlights/a.lamp")])
            }
            return server?.number(ofDeletion: .note, inCollection: nil) == Int64(f[3])
        }
    }

    /// Asked of the tables themselves, since the rule is a statement.
    @Test func markWhenNumbered() throws {
        try conform("markWhenNumbered") { f in
            try DatabaseQueue().write { db in
                try db.execute(sql: LampSyncServersMet.schema + LampSyncDeletionMarks.schema + LampSyncTakenIn.schema + """
                    CREATE TABLE personal_sync_ledger (
                        kind TEXT, item_key TEXT, present_since INTEGER, deleted_at INTEGER, PRIMARY KEY (kind, item_key)
                    );
                    """)
                if let highest = Int64(f[0]), highest > 0 {
                    try db.execute(sql: "INSERT INTO sync_servers_met (number, source) VALUES (?, 'a')", arguments: [highest])
                }
                try db.execute(sql: "INSERT INTO personal_sync_ledger VALUES ('note', 'a:1', NULL, ?)", arguments: [Int64(f[1])])
                if f[2] != "absent" {
                    let mark = f[2].split(separator: ":")
                    try db.execute(sql: "INSERT INTO sync_deletion_marks VALUES ('note', 'a:1', ?, ?)",
                                   arguments: [Int64(mark[0]), Int64(mark[1])])
                }
                try LampSyncDeletionMarks.markBeforeANumber(db)
                return try String.fetchOne(db, sql: """
                    SELECT deleted_at || ':' || COALESCE(last_met, '-') FROM sync_deletion_marks
                    """) == f[3]
            }
        }
    }

    /// This library's ledger with one deletion of a note in it, turned last to
    /// server `last`. `a` and `b` are met, unless `a` never was.
    private func ledger(
        _ db: Database, last: String, heard: Bool, belongs: Bool = true, standing: Bool = true, meetsA: Bool = true
    ) throws {
        try db.execute(sql: "CREATE TABLE personal_devotionals (id TEXT, module_id TEXT);" + LampAbsentWritings.schema
            + LampSyncServersMet.schema + LampSyncDeletionMarks.schema + LampSyncLedgerTurn.schema
            + LampSyncTakenIn.schema + """
                CREATE TABLE personal_sync_ledger (
                    kind TEXT, item_key TEXT, present_since INTEGER, deleted_at INTEGER, PRIMARY KEY (kind, item_key)
                );
                INSERT INTO sync_servers_met (number, source) VALUES (2, 'b');
                """)
        if meetsA { try db.execute(sql: "INSERT INTO sync_servers_met (number, source) VALUES (1, 'a')") }
        try db.execute(sql: "INSERT INTO sync_ledger_turned (id, source, highest) VALUES (1, ?, 1)", arguments: [last])
        try db.execute(sql: "INSERT INTO personal_sync_ledger VALUES ('note', 'a:1', ?, 5)", arguments: [standing ? 4 : 6])
        if heard || !belongs {
            try db.execute(sql: "INSERT INTO sync_deletion_marks VALUES ('note', 'a:1', 5, ?)", arguments: [heard ? nil : 0])
        }
    }

    @Test func turnedDeletion() throws {
        try conform("turnedDeletion") { f in
            let place = LampSyncServersMet.Place(source: "a")
            return try DatabaseQueue().write { db in
                try ledger(db, last: f[1] == "true" ? "a" : "b", heard: f[0] == "true",
                           belongs: f[4] == "true", standing: f[2] == "true")
                try LampSyncLedgerTurn.turn(db, to: place, now: 9, renaming: { $1 }, holdings: { _ in
                    f[3] == "true" ? [LampExactID("a:1")] : []
                })
                let inForce = try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM personal_sync_ledger WHERE deleted_at IS NOT NULL") == 1
                let aside = try Int64.fetchAll(db, sql: "SELECT server FROM sync_deletions_set_aside")
                switch f[5] {
                case "inForce": return inForce && aside.isEmpty
                case "aside": return !inForce && aside == [f[0] == "true" ? 2 : 0]
                default: return !inForce && aside.isEmpty
                }
            }
        }
    }

    @Test func ownDeletionBelongs() throws {
        try conform("ownDeletionBelongs") { f in
            try DatabaseQueue().write { db in
                try ledger(db, last: "a", heard: false, meetsA: f[0] != "-")
                if let lastMet = Int64(f[1]) {
                    try LampSyncDeletionMarks.mark(db, .note, "a:1", deletedAt: 5, lastMet: lastMet)
                }
                // One only kept is not one taken in, and is as good as none.
                try LampSyncTakenIn.add(db, at: .init(source: "a"), .note, "a:1", kept: f[2] == "false")
                try LampSyncLedgerTurn.turn(
                    db, to: .init(source: "a"), now: 9, renaming: { $1 }, holdings: { _ in [] }
                )
                return try "\(Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_deletions_set_aside") == 0)" == f[3]
            }
        }
    }

    @Test func arrivedDeletionKeeps() throws {
        // Taken in or kept before, it is written down.
        for kept in [false, true] { try conform("arrivedDeletionKeeps") { f in
            try DatabaseQueue().write { db in
                try ledger(db, last: "a", heard: f[0] == "true", meetsA: f[1] != "-")
                if f[2] == "true" { try LampSyncTakenIn.add(db, at: .init(source: "a"), .note, "a:1", kept: kept) }
                let keeps = try LampSyncArrivedDeletions(db, at: .init(source: "a")).keeps(db, .note, "a:1")
                let entry = try LampPersonalLedgerStore.entry(db, .note, "a:1")
                // What stays is recorded past the deletion.
                return "\(keeps)" == f[3] && entry?.isDeleted(itemModified: nil) == !keeps
            }
        } }
    }

    // MARK: - Plan progress

    @Test func planProgress() throws {
        typealias Mark = LampSyncPlanProgress.Mark
        func time(_ field: String) -> Int64? { Int64(field) }
        func text(_ time: Int64?) -> String { time.map(String.init) ?? "-" }
        // A mark with neither time stands for none at all: a ledger without the key.
        func mark(_ set: String, _ cleared: String) -> Mark? {
            set == "-" && cleared == "-" ? nil : Mark(presentSince: time(set), deletedAt: time(cleared))
        }
        // One plan and one reading, both "x", each with the mark: built from
        // the wire format, so the format is held to the model too.
        func ledger(_ mark: Mark?) throws -> LampSyncPlanProgress {
            struct File: Encodable {
                let formatVersion = LampSyncPlanProgress.formatVersion
                let readings: [String: Mark]
                let selections: [String: Mark]
            }
            let marks = mark.map { ["x": $0] } ?? [:]
            return try LampSyncPlanProgress.decode(JSONEncoder().encode(File(readings: marks, selections: marks)))
        }
        func part(_ code: String) throws -> Data? {
            guard code != "absent" else { return nil }
            let times = code.split(separator: ":").map(String.init)
            return try ledger(mark(times[0], times[1])).encoded()
        }
        func code(_ part: Data?) throws -> String {
            guard let part else { return "absent" }
            let progress = try LampSyncPlanProgress.decode(part)
            let reading = try #require(progress.readings["x"])
            #expect(progress.selections["x"] == reading)
            return text(reading.presentSince) + ":" + text(reading.deletedAt)
        }

        try conform("planMark") { f in
            LampSyncPlanProgress.isSet(Mark(presentSince: time(f[0]), deletedAt: time(f[1]))) == (f[2] == "true")
        }
        try conform("planStamp") { f in
            let now = try #require(Int64(f[0]))
            let set = LampSyncPlanProgress.set(mark(f[1], f[2]), at: now)
            let cleared = LampSyncPlanProgress.cleared(mark(f[1], f[2]), at: now)
            return [text(set.presentSince), text(set.deletedAt), text(cleared.presentSince), text(cleared.deletedAt)]
                == Array(f[3...6])
        }
        try conform("planApply") { f in
            let held = time(f[2])
            let change = switch LampSyncPlanProgress.apply(mark(f[0], f[1]), held: held) {
            case .leave: "leave"
            case .hold(let at): "hold:\(at)"
            case .drop: "drop"
            }
            guard change == f[3] else { return false }
            // And through what the apps call, for a reading and for a plan,
            // which isn't chosen again at a later time.
            let holding = held.map { ["x": $0] } ?? [:]
            let changes = try ledger(mark(f[0], f[1])).changes(toApplyTo: holding, selected: holding)
            let reading = changes.uncomplete.contains("x") ? "drop"
                : changes.complete["x"].map { "hold:\($0)" } ?? "leave"
            let plan = changes.deselect.contains("x") ? "drop" : changes.select.contains("x") ? "select" : "leave"
            let expectedPlan = f[3] == "drop" ? "drop" : f[3].hasPrefix("hold") && held == nil ? "select" : "leave"
            return reading == f[3] && plan == expectedPlan
        }
        try conform("planVersionMerge") { f in
            var merged = LampSyncSettingsBundle(planProgress: try part(f[0]))
            try merged.merge(version: LampSyncSettingsBundle(planProgress: try part(f[1])))
            return try code(merged.planProgress) == f[2]
        }
        try conform("planContribution") { f in
            let own = try part(f[0]).map(LampSyncPlanProgress.decode) ?? LampSyncPlanProgress()
            var bundle = LampSyncSettingsBundle(planProgress: try part(f[1]))
            try LampSyncBundleLedgers.Contribution(personal: LampPersonalDeletionLedger(), planProgress: own)
                .apply(to: &bundle)
            return try code(bundle.planProgress) == f[2]
        }
    }

    // MARK: - Book reading

    @Test func bookReading() throws {
        typealias Mark = LampSyncBookReading.Mark
        func time(_ field: String) -> Int64? { Int64(field) }
        func text(_ time: Int64?) -> String { time.map(String.init) ?? "-" }
        // The model numbers sections and anchors, 0 for none, and Swift names
        // them: one digit each, so the names sort as the numbers do.
        func position(_ code: String) throws -> LampBookReadingPosition? {
            guard code != "-" else { return nil }
            let fields = code.split(separator: ":").map(String.init)
            return LampBookReadingPosition(
                sectionID: "s\(fields[1])",
                blockIndex: try #require(Int(fields[2])),
                at: try #require(Int64(fields[0])),
                anchor: fields[3] == "0" ? nil : "a\(fields[3])"
            )
        }
        func positionCode(_ position: LampBookReadingPosition?) -> String {
            guard let position else { return "-" }
            let anchor = position.anchor.map { String($0.dropFirst()) } ?? "0"
            return "\(position.at):\(position.sectionID.dropFirst()):\(position.blockIndex):\(anchor)"
        }
        // One book, "x", with the position and a bookmark on its section "x":
        // built from the wire format, so the format is held to the model too.
        func ledger(_ position: LampBookReadingPosition?, _ mark: Mark?) throws -> LampSyncBookReading {
            struct File: Encodable {
                let formatVersion = LampSyncBookReading.formatVersion
                let positions: [String: LampBookReadingPosition]
                let bookmarks: [String: [String: Mark]]
            }
            return try LampSyncBookReading.decode(JSONEncoder().encode(File(
                positions: position.map { ["x": $0] } ?? [:],
                bookmarks: mark.map { ["x": ["x": $0]] } ?? [:]
            )))
        }
        func part(_ code: String) throws -> Data? {
            guard code != "absent" else { return nil }
            let halves = code.split(separator: "|").map(String.init)
            let times = halves[1].split(separator: ":").map(String.init)
            // A mark with neither time stands for none at all.
            let mark = times == ["-", "-"] ? nil : Mark(presentSince: time(times[0]), deletedAt: time(times[1]))
            return try ledger(position(halves[0]), mark).encoded()
        }
        func code(_ part: Data?) throws -> String {
            guard let part else { return "absent" }
            let reading = try LampSyncBookReading.decode(part)
            let mark = reading.bookmarks["x"]?["x"]
            return positionCode(reading.positions["x"]) + "|" + text(mark?.presentSince) + ":" + text(mark?.deletedAt)
        }

        try conform("readingPosition") { f in
            var merged = try ledger(position(f[0]), nil)
            merged.merge(try ledger(position(f[1]), nil))
            return positionCode(merged.positions["x"]) == f[2]
        }
        try conform("readingStamp") { f in
            let now = try #require(Int64(f[0]))
            let stamped = LampSyncBookReading.stamped(
                LampBookReadingPosition(sectionID: "s1", blockIndex: 4, at: now, anchor: "a2"),
                after: try position(f[1])
            )
            return positionCode(stamped) == f[2]
        }
        try conform("readingVersionMerge") { f in
            var merged = LampSyncSettingsBundle(bookReading: try part(f[0]))
            try merged.merge(version: LampSyncSettingsBundle(bookReading: try part(f[1])))
            return try code(merged.bookReading) == f[2]
        }
        try conform("readingContribution") { f in
            let own = try part(f[0]).map(LampSyncBookReading.decode) ?? LampSyncBookReading()
            var bundle = LampSyncSettingsBundle(bookReading: try part(f[1]))
            try LampSyncBundleLedgers.Contribution(personal: LampPersonalDeletionLedger(), bookReading: own)
                .apply(to: &bundle)
            return try code(bundle.bookReading) == f[2]
        }
    }

    // MARK: - Shared preferences

    @Test func preferenceMerge() throws {
        let key = "plans.reminder.hour"
        func uuid(_ revision: String) -> String {
            "00000000-0000-0000-0000-" + String(repeating: "0", count: 12 - revision.count) + revision
        }
        func field(_ text: String) -> LampSharedPreferenceLedger.Field? {
            guard text != "-" else { return nil }
            let parts = text.split(separator: "@").map(String.init)
            return .init(value: Int(parts[0]).map { .integer($0) }, revision: uuid(parts[1]))
        }
        let inputRevisions = Set(["10", "11"].map(uuid))
        func matches(_ actual: LampSharedPreferenceLedger.Field?, _ expected: String) -> Bool {
            guard expected != "-" else { return actual == nil }
            guard let actual else { return false }
            let parts = expected.split(separator: "@").map(String.init)
            guard actual.value == Int(parts[0]).map({ .integer($0) }) else { return false }
            return parts[1] == "fresh" ? !inputRevisions.contains(actual.revision)
                : actual.revision == uuid(parts[1])
        }
        try conform("preferenceMerge") { f in
            let base: LampSharedPreferenceLedger? = f[0] == "true"
                ? .init(fields: field(f[1]).map { [key: $0] } ?? [:]) : nil
            let remote = LampSharedPreferenceLedger(fields: field(f[2]).map { [key: $0] } ?? [:])
            let local: [String: LampSharedPreferenceLedger.Value] = Int(f[3]).map { [key: .integer($0)] } ?? [:]
            let merge = try LampSharedPreferenceLedger.merge(local: local, base: base, remote: remote)
            let published = merge.publishable.fields[key]
            // Applying means this device takes what is published; not
            // applying means the field is left out, so its value stands.
            let applied = f[5] == "true"
                ? merge.applicable.fields[key] == published
                : merge.applicable.fields[key] == nil
            return matches(published, f[4])
                && applied
                && matches(merge.baseline.fields[key], f[6])
                && merge.disputed.contains(key) == (f[7] == "true")
        }
    }

    // MARK: - Files and decks

    @Test func fileOrder() throws {
        try conform("replaceFile") { f in
            let (current, incoming) = (version(f[0]), version(f[1]))
            // The incoming copy lands a fraction of a millisecond later, inside
            // the same bucket, as provider timestamps do.
            return LampSyncMerge.shouldReplaceFile(
                currentData: Data([UInt8(current.bytes)]),
                currentDate: Date(timeIntervalSince1970: TimeInterval(current.tick)),
                incomingData: Data([UInt8(incoming.bytes)]),
                incomingDate: Date(timeIntervalSince1970: TimeInterval(incoming.tick) + 0.0003)
            ) == (f[2] == "true")
        }
    }

    @Test func deckPull() throws {
        func revision(_ field: String) -> LampPresentationDeckRevision {
            let (tick, bytes) = version(field)
            return LampPresentationDeckRevision(
                deck: LampPresentationDeck(id: "deck", title: "Deck", slides: []),
                data: Data([UInt8(bytes)]),
                modifiedAt: Date(timeIntervalSince1970: TimeInterval(tick))
            )
        }
        try conform("deckPull") { f in
            var ledger = LampPresentationDeckDeletionLedger()
            if let deleted = Int(f[0]) {
                ledger.record("deck", at: Date(timeIntervalSince1970: TimeInterval(deleted)))
            }
            let installed = f[1] == "-" ? nil : revision(f[1])
            let incoming = f[2] == "-" ? [] : f[2].split(separator: ",").map { revision(String($0)) }
            let plan = LampPresentationDeckPortablePull.plan(
                incoming: incoming, deletions: ledger, local: installed.map { [$0] } ?? []
            )
            func name(_ revision: LampPresentationDeckRevision) -> String {
                "\(Int(revision.modifiedAt.timeIntervalSince1970)):\(revision.data.first ?? 0)"
            }
            let result: String = if plan.deckIDsToDelete.contains("deck") {
                "-"
            } else if let saved = plan.decksToSave.last(where: { $0.id == "deck" }) {
                name(saved)
            } else {
                installed.map(name) ?? "-"
            }
            return result == f[3]
        }
    }

    // MARK: - Settings planning

    @Test func threeWaySettings() throws {
        try conform("mergeMembership") { f in
            func members(_ field: String) -> Set<Int> { field == "true" ? [1] : [] }
            return LampSyncThreeWaySet.merge(base: members(f[0]), local: members(f[1]), remote: members(f[2]))
                .contains(1) == (f[3] == "true")
        }
        try conform("chooseWholeValue") { f in
            "\(LampSyncThreeWayValue.decide(base: Int(f[0])!, local: Int(f[1])!, remote: Int(f[2])!))" == f[3]
        }
        struct Reading: Equatable { let time: Int; let row: Int }
        try conform("chooseReading") { f in
            let local = Reading(time: Int(f[0])!, row: Int(f[2])!)
            let remote = Reading(time: Int(f[1])!, row: Int(f[3])!)
            do {
                let plan = try LampSyncSettingsPlanner.plan(
                    baseSettings: 0, baseReadingIDs: ["reading"],
                    localSettings: 0, localReadings: ["reading": local],
                    remoteSettings: 0, remoteReadings: ["reading": remote],
                    revision: { $0.time }
                )
                return (plan.readings["reading"] == local ? "local" : "remote") == f[4]
            } catch LampSyncSettingsPlanner.MergeError.concurrentReading {
                return f[4] == "conflict"
            }
        }
    }

    // MARK: - Folders and staged imports

    @Test func folderRecovery() throws {
        func files(_ field: String) -> [Int]? { field == "-" ? nil : field.split(separator: ",").compactMap { Int($0) } }
        try conform("folderSealAccepts") { f in
            LampSyncFolderPublisher.sealAccepts(
                committed: files(f[0])!, pending: files(f[1]), observed: files(f[2])!
            ) == (f[3] == "true")
        }
    }

    // MARK: - Writing to a server

    @Test func confirmingAWrite() async throws {
        try #require(SyncModel.run.problem == nil)
        let cases = SyncModel.cases("confirmWrite")
        #expect(!cases.isEmpty)
        func read(_ field: String) -> LampSyncRemoteFile? {
            guard field != "-" else { return nil }
            let parts = field.split(separator: ":").map(String.init)
            return LampSyncRemoteFile(data: Data([UInt8(parts[0])!]), revision: parts[1] == "-" ? nil : quoted(parts[1]))
        }
        await withTaskGroup(of: (fields: [String], result: String).self) { group in
            for f in cases {
                group.addTask {
                    let store = ScriptedRemoteStore()
                    // The PUT names no revision, so the write is confirmed by
                    // reading it back.
                    store.writeOutcomes["notes/a.lamp"] = .accept(nil)
                    store.scriptedReads = [read(f[0]), read(f[1]), LampSyncRemoteFile(data: Data([5]), revision: "\"9\"")]
                    let revision = try? await LampSyncConditionalWrite.writeAndConfirm(
                        Data([5]), to: "notes/a.lamp", in: store, condition: .unconditional
                    )
                    return (f, revision.map { LampSyncConditionalWrite.token(for: $0) } ?? "-")
                }
            }
            for await (fields, result) in group {
                #expect(result == fields[2], "confirmWrite \(fields.joined(separator: " "))")
            }
        }
    }

    // MARK: - WebDAV

    @Test func webDAVStatuses() throws {
        func answer(_ presence: LampWebDAVStorage.Presence) -> String {
            switch presence {
            case .absent: "false"
            case .present: "true"
            case .askGET, .failed: "-"
            }
        }
        try conform("webDAVPresence") { f in
            // As `exists` asks: HEAD, then GET only when HEAD is refused.
            let afterHEAD = LampWebDAVStorage.presence(afterHEAD: Int(f[0])!)
            let result = afterHEAD == .askGET
                ? answer(LampWebDAVStorage.presence(afterGET: Int(f[1])!)) : answer(afterHEAD)
            return result == f[2]
        }
        try conform("webDAVDirectoryReady") { f in
            let mkcol = Int(f[0])!
            let listing = [LampWebDAVItem(
                path: f[2] == "true" ? "/lamp/notes/" : "/lamp/other/", name: "notes",
                isDirectory: f[3] == "true", etag: nil, lastModified: nil, size: nil
            )]
            // As `createDirectory` asks: PROPFIND only after a 409, and a
            // PROPFIND that fails is no confirmation.
            let existing = mkcol == 409
                ? (LampWebDAVStorage.collectionConfirmed(
                    propfindStatus: Int(f[1])!,
                    listsCollection: { LampWebDAVStorage.listsCollection(listing, at: "lamp/notes") }
                ) ?? false)
                : false
            return LampWebDAVStorage.directoryReady(mkcolStatus: mkcol, existingCollection: existing)
                == (f[4] == "true")
        }
        try conform("guardedETagCondition") { f in
            let bytes = f[0] == "-" ? [] : f[0].split(separator: ".").map { UInt8($0)! }
            return LampWebDAVStorage.isStrongETag(String(decoding: bytes, as: UTF8.self)) == (f[1] == "true")
        }
    }

    // MARK: - Settings archive

    // MARK: - Reading without a precondition

    // MARK: - The pass itself

    @Test func passPhases() async throws {
        try #require(SyncModel.run.problem == nil)
        struct Failure: Error {}
        final class Record: @unchecked Sendable {
            var phases: [Int] = []
            var wiped = false, rolledBack = false, activated = false
        }
        let traces = SyncModel.cases("cancellableRunTrace")
        #expect(!traces.isEmpty)
        for f in traces {
            let flags = f.prefix(5).map { $0 == "true" }
            let record = Record()
            let task = Task {
                if flags[0] { withUnsafeCurrentTask { $0?.cancel() } }
                try await LampSyncEngine.run(
                    pullAndMerge: {
                        record.phases.append(0)
                        if flags[1] { withUnsafeCurrentTask { $0?.cancel() } }
                        if !flags[3] { throw Failure() }
                    },
                    publish: {
                        record.phases.append(1)
                        if flags[2] { withUnsafeCurrentTask { $0?.cancel() } }
                        if !flags[4] { throw Failure() }
                    },
                    complete: { record.phases.append(2) }
                )
            }
            _ = await task.result
            let trace = record.phases.isEmpty ? "-" : record.phases.map(String.init).joined()
            #expect(trace == f[5], "cancellableRunTrace \(f.joined(separator: " "))")
        }
        let transitions = SyncModel.cases("backendTransition")
        #expect(!transitions.isEmpty)
        for f in transitions {
            let flags = f.prefix(5).map { $0 == "true" }
            let record = Record()
            try? await LampSyncBackendTransition.run(
                wipeLocalAfterPublish: flags[3],
                pullAndMerge: { if !flags[0] { throw Failure() } },
                publish: { if !flags[1] { throw Failure() } },
                persistBackend: { () async throws -> Int in
                    if !flags[2] { throw Failure() }
                    return 1
                },
                wipeLocal: {
                    record.wiped = true
                    if !flags[4] { throw Failure() }
                },
                rollbackBackend: { _ in record.rolledBack = true },
                activateBackend: { _ in record.activated = true }
            )
            let observed = ["\(record.wiped)", "\(record.rolledBack)", "\(record.activated)"]
            #expect(observed == Array(f.suffix(3)), "backendTransition \(f.joined(separator: " "))")
        }
    }

    // MARK: - Module files

    @Test func moduleFiles() throws {
        try conform("selectedCandidateIndex") { f in
            // Paths lead with their position, so among two of one format the
            // earlier sorts first, as the model's first occurrence does.
            let candidates = f[1].split(separator: ",").enumerated().map { index, field in
                let parts = field.split(separator: ":").map(String.init)
                return LampSyncModuleFiles.Candidate(
                    identity: parts[0], path: "\(index)-\(parts[0]).\(parts[1])",
                    isSuperseded: parts.count > 2
                )
            }
            let selected = LampSyncModuleFiles.preferredCandidateIndices(candidates)
                .first { candidates[$0].identity == f[0] }
            return (selected.map(String.init) ?? "-") == f[2]
        }
    }

    // MARK: - Records, archive reads and folders

    @Test func moduleFolderListing() async throws {
        try #require(SyncModel.run.problem == nil)
        let cases = SyncModel.cases("moduleFolderListing")
        #expect(!cases.isEmpty)
        for f in cases {
            let store = ScriptedRemoteStore()
            store.listOutcome = switch f[0] {
            case "error": .fail
            case "missing": .missing
            case "-": .entries([])
            default: .entries(f[0].split(separator: ",").enumerated().map { index, code in
                let name = "m\(index)" + (code.last == "s" ? ".lamp" : ".txt")
                return LampSyncRemoteEntry(
                    path: "modules/\(name)", name: name, isDirectory: code.first == "d",
                    revision: nil, modifiedAt: nil, size: nil
                )
            })
            }
            let kept = try? await LampSyncModuleFolder.list(in: store, directory: "modules")
            let shown = kept.map { entries in
                entries.isEmpty ? "-" : entries.map {
                    ($0.isDirectory ? "d" : "f") + ($0.name.hasSuffix(".lamp") ? "s" : "u")
                }.joined(separator: ",")
            } ?? "error"
            #expect(shown == f[1], "moduleFolderListing \(f.joined(separator: " "))")
        }
    }

    // MARK: - Gates and batches

    @Test func initialSyncGate() async throws {
        try #require(SyncModel.run.problem == nil)
        struct Failure: Error {}
        final class Ran: @unchecked Sendable { var succeeded = false, invoked = false }
        let cases = SyncModel.cases("initialSync")
        #expect(!cases.isEmpty)
        for f in cases {
            let once = LampSyncOnce()
            let ran = Ran()
            for earlier in f[0] == "-" ? [] : Array(f[0]) {
                try? await once.run {
                    guard earlier == "t" else { throw Failure() }
                    ran.succeeded = true
                }
            }
            let (succeeded, cancelled) = (f[1] == "true", f[2] == "true")
            // The caller is cancelled while it waits: during the attempt, or
            // before asking, when a run that already succeeded leaves nothing
            // to wait for.
            let alreadyRan = ran.succeeded
            let final = Task {
                if cancelled && alreadyRan { withUnsafeCurrentTask { $0?.cancel() } }
                try await once.run {
                    if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                    if !succeeded { throw Failure() }
                }
            }
            let continued = (try? await final.value) != nil
            let probe = Ran()
            try? await once.run { probe.invoked = true }
            #expect(["\(!probe.invoked)", "\(continued)"] == Array(f.suffix(2)), "initialSync \(f.joined(separator: " "))")
        }
    }

    @Test func mediaBatches() async throws {
        try #require(SyncModel.run.problem == nil)
        struct Failure: Error {}
        let outcomes = { (field: String) in field == "-" ? [] : field.map { $0 == "t" } }
        let batches = SyncModel.cases("mediaBatchComplete")
        #expect(!batches.isEmpty)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("media-batches-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (row, f) in batches.enumerated() {
            let results = outcomes(f[0])
            let items = results.indices.map {
                LampSyncReferencedMedia.Item(
                    remotePath: "\($0)", localURL: folder.appendingPathComponent("\(row)/\($0)")
                )
            }
            let uploaded = (try? await LampSyncReferencedMedia.uploadAll(
                items, readLocal: { _ in Data([1]) },
                publish: { path, _ in if !results[Int(path)!] { throw Failure() } }
            )) != nil
            let downloaded = (try? await LampSyncReferencedMedia.downloadMissing(
                items, readRemote: { path in
                    guard results[Int(path)!] else { throw Failure() }
                    return Data([1])
                }
            )) != nil
            #expect([uploaded, downloaded] == [f[1] == "true", f[1] == "true"], "mediaBatchComplete \(f.joined(separator: " "))")
        }
    }

    @Test func arrivingMediaBatches() async throws {
        try #require(SyncModel.run.problem == nil)
        struct Failure: Error {}
        let batches = SyncModel.cases("referencedMediaPhaseComplete")
        #expect(!batches.isEmpty)
        for f in batches {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("media-arrivals-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let answers = Array(f[0])
            let items = answers.indices.map {
                LampSyncReferencedMedia.Item(remotePath: "\($0)", localURL: folder.appendingPathComponent("\($0)"))
            }
            let finished = (try? await LampSyncReferencedMedia.downloadMissing(items, readRemote: { path in
                switch answers[Int(path)!] {
                case "c": Data([1])
                case "n": nil
                default: throw Failure()
                }
            })) != nil
            #expect(finished == (f[1] == "true"), "referencedMediaPhaseComplete \(f.joined(separator: " "))")
            for (item, answer) in zip(items, answers) {
                #expect(FileManager.default.fileExists(atPath: item.localURL.path) == (answer == "c"))
            }
        }
    }

    @Test func highlightExportGatesThePublish() async throws {
        try #require(SyncModel.run.problem == nil)
        struct Failure: Error {}
        let cases = SyncModel.cases("macHighlightAllowsPublish")
        #expect(cases.count == 3)
        for f in cases {
            // No highlights is a nil export, not a failure, so `try?` cannot tell them apart.
            var allowed = true
            do {
                _ = try await LampSyncPersonalExport.highlightsIfPresent { () async throws -> Int in
                    switch f[0] {
                    case "ready": return 1
                    case "empty": throw LampLibraryError.noPersonalHighlights(translationID: "kjv")
                    default: throw Failure()
                    }
                }
            } catch {
                allowed = false
            }
            #expect(allowed == (f[1] == "true"), "macHighlightAllowsPublish \(f.joined(separator: " "))")
        }
    }

    // MARK: - Capturing the library

    @Test func archiveCapture() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("archive-capture-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let outside = root.appendingPathComponent("outside")
        try Data([1]).write(to: outside)
        var row = 0
        try conform("archiveCaptureChoice") { f in
            row += 1
            let library = root.appendingPathComponent("library-\(row)")
            let folder = library.appendingPathComponent(
                f[0] == "true" ? LampPortableBackupLayout.mediaDirectory : "notes"
            )
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(f[1] == "true" ? ".attachment" : "attachment")
            if f[2] == "true" {
                try fileManager.createSymbolicLink(at: file, withDestinationURL: outside)
            } else {
                try Data([2]).write(to: file)
            }
            let choice: String
            do {
                choice = try LampSyncArchive.create(from: library).entries.isEmpty ? "skip" : "include"
            } catch LampSyncArchive.ArchiveError.unsafePath {
                choice = "reject"
            }
            return choice == f[3]
        }
    }

    @Test func storedValueComparison() throws {
        // Each side spells its value differently, so only the meaning can match.
        func stored(_ field: String, side: Int) -> String? {
            let parts = field.split(separator: ":").map(String.init)
            switch parts[0] {
            case "nothing": return side == 0 ? nil : " null "
            case "json": return side == 0 ? #"{"v":\#(parts[1]),"w":0}"# : #"{ "w" : 0, "v" : \#(parts[1]) }"#
            default: return "text \(parts[1])"
            }
        }
        try conform("sameColumn") { f in
            LampSyncJSONComparison.sameValue(stored(f[0], side: 0), stored(f[1], side: 1)) == (f[2] == "true")
        }
    }

    // MARK: - The per-file library

    /// A model manifest entry, "presentSince:revision:deletedAt:deletedRevision".
    private func manifestEntry(_ field: String, at path: String) -> LampSyncLibraryManifest.Entry {
        let parts = field.split(separator: ":").map(String.init)
        var entry = LampSyncLibraryManifest.Entry(path: path)
        entry.presentSince = Int64(parts[0])
        entry.revision = parts[1] == "-" ? nil : quoted(parts[1])
        entry.deletedAt = Int64(parts[2])
        entry.deletedRevision = parts[3] == "-" ? nil : quoted(parts[3])
        return entry
    }

    private func entryCode(_ entry: LampSyncLibraryManifest.Entry?) -> String {
        guard let entry else { return "-" }
        func revision(_ value: String?) -> String { value.map(LampSyncConditionalWrite.token(for:)) ?? "-" }
        return [entry.presentSince.map(String.init) ?? "-", revision(entry.revision),
                entry.deletedAt.map(String.init) ?? "-", revision(entry.deletedRevision)]
            .joined(separator: ":")
    }

    private func manifest(holding field: String, at path: String) -> LampSyncLibraryManifest {
        var manifest = LampSyncLibraryManifest()
        if field != "-" { manifest.entries[path] = manifestEntry(field, at: path) }
        return manifest
    }

    @Test func manifestStamps() throws {
        let path = "Notes/notes.lamp"
        try conform("manifestMerge") { f in
            let merged = manifest(holding: f[0], at: path).merged(with: manifest(holding: f[1], at: path))
            return entryCode(merged.entry(at: path)) == f[2] && merged.entry(at: path)?.isMember == (f[3] == "true")
        }
        try conform("recordWrite") { f in
            let recorded = try manifest(holding: f[0], at: path).recordingWrite(
                path, revision: quoted("4"), replacing: f[1] == "-" ? nil : quoted(f[1]), at: Int64(f[2])!
            )
            return entryCode(recorded.entry(at: path)) == f[3]
        }
        try conform("nameOwnWrite") { f in
            let named = try manifest(holding: f[0], at: path).naming(
                path, sent: quoted("4"), over: quoted(f[1]), at: Int64(f[2])!
            )
            return entryCode(named.entry(at: path)) == f[3]
        }
        try conform("adoptFile") { f in
            let adopted = try manifest(holding: f[0], at: path).adopting(
                path, revision: quoted(f[1]), at: Int64(f[2])!
            )
            return entryCode(adopted.entry(at: path)) == f[3]
        }
        try conform("pruneTombstone") { f in
            let entry = manifestEntry(f[0], at: f[2] == "true" ? path : "WritingMedia/m/w/a.png")
            return LampSyncLibraryManifest.prunes(entry, now: Int64(f[1])!, present: f[3] == "true")
                == (f[4] == "true")
        }
    }

    @Test func installedModuleSavedAt() throws {
        try conform("installedModuleSavedAt") { f in
            let record = f[1] == "true"
                ? LampSyncFileRecords.Record(uploadedDigest: f[2] == "-" ? nil : f[2]) : nil
            let saved = LampSyncSavedAt.installedModuleSavedAt(
                digest: f[0], record: record, modified: Date(timeIntervalSince1970: Double(f[3])! / 1_000)
            )
            return saved == Int64(f[4])
        }
    }

    @Test func documentSavedAt() throws {
        try conform("documentSavedAt") { f in
            LampSyncSavedAt.documentSavedAt(
                digest: f[0], agreedDigest: f[1] == "-" ? nil : f[1],
                modified: Date(timeIntervalSince1970: Double(f[2])! / 1_000), madeAgain: f[3] == "true"
            ) == Int64(f[4])
        }
    }

    @Test func documentAgreement() throws {
        try conform("documentAgreement") { f in
            var records = LampSyncFileRecords()
            let path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "outline.md")
            records.recordInstall(path, in: "server", revision: "old", digest: f[0] == "-" ? nil : f[0])
            var gathered = LampSyncBundlePass.Gathered()
            if f[1] == "true" { gathered.madeAgain.insert(path) }
            gathered.clearDocumentAgreements(in: &records, source: "server")
            let record = records.record(path, in: "server")
            return record?.installedRevision == "old" && record?.uploadedDigest == (f[2] == "-" ? nil : f[2])
        }
    }

    @Test func documentMarksSavedAt() throws {
        try conform("documentMarksSavedAt") { f in
            LampSyncSavedAt.documentMarksSavedAt(
                document: Int64(f[0]), digest: f[1], agreedDigest: f[2] == "-" ? nil : f[2],
                modified: Double(f[3]).map { Date(timeIntervalSince1970: $0 / 1_000) }
            ) == Int64(f[4])
        }
    }

    @Test func keptSavedAt() throws {
        try conform("keptSavedAt") { f in
            LampSyncSavedAt.keptSavedAt(
                deletion: Int64(f[0]), written: Int64(f[1]), deletedAt: Int64(f[2]), saved: Int64(f[3])
            ) == Int64(f[4])
        }
    }

    @Test func installedChoice() throws {
        try conform("installedChoice") { f in
            var records = LampSyncFileRecords()
            if f[3] == "true" {
                records.sources["server", default: .init()].files["Notes/study.lamp"] =
                    .init(uploadedDigest: f[4] == "-" ? nil : f[4])
            }
            let saved = LampSyncSavedAt.installedChoice(
                path: "Notes/study.lamp", digest: f[2], modified: Date(timeIntervalSince1970: Double(f[5])! / 1_000),
                records: f[1] == "true" ? records : nil, source: "server", removedHere: f[0] == "true"
            )
            return saved == Int64(f[6])
        }
    }

    @Test func arrivalAgreed() throws {
        try conform("arrivalAgreed") { f in
            let path = "Notes/study.lamp"
            var records = LampSyncFileRecords()
            if f[3] == "true" {
                records.sources["server", default: .init()].files[path] = .init(uploadedDigest: f[4] == "-" ? nil : f[4])
            }
            return LampSyncSavedAt.arrivalAgreed(
                path: path, digest: f[2], records: f[1] == "true" ? records : nil, removedHere: f[0] == "true"
            ) == (f[5] == "true")
        }
    }

    @Test func adoptedItem() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE personal_sync_ledger (
                    kind TEXT, item_key TEXT, present_since INTEGER, deleted_at INTEGER,
                    PRIMARY KEY (kind, item_key)
                )
                """)
            try conform("adoptedItem") { f in
                let own = Int(f[2])!
                try db.execute(sql: """
                    INSERT OR REPLACE INTO personal_sync_ledger VALUES (?, 'a', ?, ?)
                    """, arguments: [LampPersonalItemKind.note.rawValue, Int64(f[3]), Int64(f[4])])
                let entry = try LampPersonalLedgerStore.entry(db, .note, "a")
                let decision = LampSyncEditableModules.adoptionKeeps(
                    held: f[0] == "true" ? nil : .init(name: "Study", renamedAt: nil), pickedAt: Int64(f[1])
                )
                let keeps = decision.keepDeleted || entry?.isDeleted(itemModified: own) != true
                if let picked = decision.presentAt {
                    try LampPersonalLedgerStore.recordSave(db, .note, "a", at: max(picked, Int64(own) * 1_000))
                }
                let after = try LampPersonalLedgerStore.entry(db, .note, "a")
                return keeps == (f[5] == "true") && after?.presentSince == Int64(f[6])
            }
        }
    }

    @Test func prefersLocalInstall() throws {
        try conform("prefersLocalInstall") { f in
            let entry = f[1] == "-" ? nil : manifestEntry(f[1], at: "Books/study.lamp")
            return LampSyncSavedAt.prefersLocalInstall(savedAt: Int64(f[0]), over: entry) == (f[2] == "true")
        }
    }

    @Test func fetchModulePicture() throws {
        try conform("fetchModulePicture") { f in
            for (kind, archive, picture) in [
                (LampModuleKind.book, "Books/m.LAMP", "BookMedia/m/plates/a.png"),
                (.commentary, "Commentaries/m.lamp", "CommentaryMedia/m/a.png"),
                (.dictionary, "Dictionaries/m.lamp", "DictionaryMedia/m/a.png")
            ] {
                var manifest = try LampSyncLibraryManifest().recordingWrite(
                    picture, revision: nil, replacing: nil, at: 1
                )
                if f[1] == "true" {
                    manifest = try manifest.recordingWrite(archive, revision: nil, replacing: nil, at: 1)
                }
                let owner = LampExactID(archive)
                var gathered = LampSyncBundlePass.Gathered()
                try gathered.selectModulePictures(in: manifest, installed: [kind: [LampExactID(f[0] == "true" ? "m" : "M")]])
                let fetch = gathered.canDownload(picture, installedThisPass: f[2] == "true" ? [owner] : [])
                if fetch != (f[3] == "true") { return false }
            }
            return true
        }
    }

    /// What Lamp keeps of its own in a writing's published workspace.
    private static let workspaceRecords = [
        "Workspaces/Writing/w-1/DeletedFiles.json",
        "Workspaces/Writing/w-1/EnabledSkills.json",
        "Workspaces/Writing/w-1/Conversations/native-chat-claude.json",
        "Workspaces/Writing/\u{102B}w/Revisions/1-\u{301}a.json",
    ]

    @Test func filePlanAction() throws {
        // Real paths of each class, deletable by a library or not: every
        // kind a class stands for, so a kind added to one is held to the
        // class's rules by its own path, not only by an older kind's.
        let paths: [String: [String]] = [
            "media:true:true": [
                try LampSyncFolderLayout.deckAssetPath(filename: "a.png"),
                "WritingMedia/m/w/a.png",
                "NoteMedia/notes/1001001/a.png",
            ],
            "media:false:false": [
                "NoteMedia/1001001/a.png",
                "NoteMedia/study/1001001/a.png",
                "BookMedia/b/plates/a.png",
                try LampSyncFolderLayout.commentaryMediaPath(moduleID: "c", filename: "a.png"),
                "DictionaryMedia/d/a.png",
            ],
            "listed:true:true": [
                try LampSyncFolderLayout.modulePath(kind: .translations, moduleID: "kjv"),
                try LampSyncFolderLayout.deckPath(deckID: "easter"),
                try LampSyncFolderLayout.writingReviewPath(writingID: "w-1"),
            ],
            "listed:false:false": ["Notes/notes.lamp"],
            "unlisted:false:false": ["Workspaces/a.md", "Workspaces/Writing/w-1/other.json"],
            "unlisted:true:true": [
                "Workspaces/Writing/w-1/Context/a.md", "Workspaces/Writing/w-1/Documents/outline.md",
                "Workspaces/Skills/my-skill/SKILL.md",
            ],
            "unlisted:true:false": Self.workspaceRecords,
        ]
        for (key, examples) in paths {
            for path in examples {
                let target = LampSyncLocalDeletion.target(of: path)
                #expect(key.hasSuffix(":\(target.isAllowed):\(target.isCarriedOutHere)"), "\(path)")
                #expect(LampSyncFolderLayout.kind(of: path)?.isListed == key.hasPrefix("listed"), "\(path)")
            }
        }
        func held(_ field: String, isApart: Bool, at path: String) -> [LampSyncFilePlan.Local] {
            guard field != "-" else { return [] }
            let parts = field.split(separator: ":").map(String.init)
            return [LampSyncFilePlan.Local(
                path: path, changedSinceUpload: parts[0] == "true",
                lastRevision: parts[1] == "-" ? nil : quoted(parts[1]), savedAt: Int64(parts[2]), isApart: isApart
            )]
        }
        func code(_ plan: LampSyncFilePlan.Plan, at path: String) -> String {
            func token(_ revision: String) -> String { LampSyncConditionalWrite.token(for: revision) }
            var tokens: [String] = []
            if plan.downloads.contains(path) { tokens.append("download") }
            if let revision = plan.merge[path] { tokens.append("merge:\(token(revision))") }
            switch plan.uploads[path] {
            case .ifAbsent: tokens.append("upload:ifAbsent")
            case .ifRevision(let revision): tokens.append("upload:ifRevision:\(token(revision))")
            case .unconditional: tokens.append("upload:unconditional")
            case nil: break
            }
            if plan.deleteLocally.contains(path) { tokens.append("deleteLocally") }
            if let revision = plan.adopt[path] { tokens.append("adopt:\(token(revision))") }
            if let time = plan.tombstone[path] { tokens.append("tombstone:\(time)") }
            if let revision = plan.reap[path] { tokens.append("reap:\(token(revision))") }
            if let time = plan.supersede[path] { tokens.append("supersede:\(time)") }
            if plan.settled.contains(path) { tokens.append("settled") }
            return tokens.isEmpty ? "-" : tokens.joined(separator: ",")
        }
        try conform("filePlanAction") { f in
            try #require(paths["\(f[0]):\(f[1]):\(f[2])"]).allSatisfy { path in
                let plan = LampSyncFilePlan.plan(
                    manifest: manifest(holding: f[3], at: path),
                    local: held(f[4], isApart: f[8] == "true", at: path),
                    deletedLocally: f[5] == "-" ? [:] : [path: Int64(f[5])!],
                    listing: f[6] == "-" ? [:] : [path: quoted(f[6])],
                    deletedRecords: f[7] == "-" ? [:] : [path: quoted(f[7])]
                )
                return code(plan, at: path) == f[9]
            }
        }
    }

    /// Whether a device and a server ever shared a file, by the device's
    /// record of it there.
    @Test func recordIsShared() throws {
        try conform("recordIsShared") { f in
            var records = LampSyncFileRecords()
            records.sources["a server", default: .init()].files["Books/study.lamp"] = .init(
                uploadedDigest: f[1] == "-" ? nil : f[1], installedRevision: f[0] == "-" ? nil : quoted(f[0]),
                pendingRevision: f[2] == "-" ? nil : quoted(f[2])
            )
            return "\(records.hasShared("Books/study.lamp", in: "a server"))" == f[3]
        }
    }

    /// What a bundle read back says of a send it counts, by whose record it is.
    @Test func confirmNamed() throws {
        try conform("confirmNamed") { f in
            func revision(_ field: String) -> String? { field == "-" ? nil : quoted(field) }
            let path = "Books/study.lamp"
            var records = LampSyncFileRecords(), manifest = LampSyncLibraryManifest()
            var kept = LampSyncFileRecords.Source()
            kept.files[path] = .init(
                uploadedDigest: f[3] == "-" ? nil : f[3], installedRevision: revision(f[2]), pendingRevision: revision(f[4]))
            if f[0] == "false" { kept.filesOfAnother = [path] }
            records.sources["a server"] = kept
            if let member = revision(f[1]) {
                manifest = try manifest.recordingWrite(path, revision: member, replacing: nil, at: 1)
            }
            records.confirmNamed(by: manifest, in: "a server")
            let after = try #require(records.record(path, in: "a server"))
            return after.installedRevision == revision(f[5]) && after.uploadedDigest == (f[6] == "-" ? nil : f[6])
                && after.pendingRevision == revision(f[7])
        }
    }

    /// Every path of a kind, as each client deletes it: a module names its
    /// own ID, and the two collections, whatever folder they share, are
    /// refused while any other module in that folder is not.
    @Test func deleteTarget() throws {
        let paths: [String: [String]] = [
            "module": [
                try LampSyncFolderLayout.modulePath(kind: .translations, moduleID: "kjv"),
                try LampSyncFolderLayout.modulePath(kind: .notes, moduleID: "grandads-notes"),
                try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: "sermons"),
                try LampSyncFolderLayout.modulePath(kind: .highlights, moduleID: "set-1"),
            ],
            "collection": [
                try LampSyncFolderLayout.modulePath(kind: .notes, moduleID: LampSyncLocalDeletion.notesCollectionID),
                try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: LampSyncLocalDeletion.writingCollectionID),
            ],
            "deck": [try LampSyncFolderLayout.deckPath(deckID: "easter")],
            "deckAsset": [try LampSyncFolderLayout.deckAssetPath(filename: "a.png")],
            "writingMedia": [
                try LampSyncFolderLayout.devotionalMediaPath(moduleID: "m", devotionalID: "w", filename: "a.png"),
                "WritingMedia/writing/w/a.png",
            ],
            "noteMedia": ["NoteMedia/notes/1001001/a.png", "NoteMedia/notes/1001000/a.png"],
            "media": [
                "NoteMedia/notes/a.png",
                "NoteMedia/1001001/a.png",
                "NoteMedia/Notes/1001001/a.png",
                "NoteMedia/study/1001001/a.png",
                "NoteMedia/notes/01001001/a.png",
                "NoteMedia/notes/-1/a.png",
                try LampSyncFolderLayout.bookMediaPath(moduleID: "b", path: "plates/a.png"),
                try LampSyncFolderLayout.commentaryMediaPath(moduleID: "c", filename: "a.png"),
                "DictionaryMedia/d/a.png",
            ],
            "workspaceFile": [
                "Workspaces/a.md",
                "Workspaces/Writing/w-1/Documents/draft.md",
                "Workspaces/Writing/w-1/other.json",
                "Workspaces/Writing/w-1/Conversations/old/claude.json",
                "Workspaces/Writing/w-1/Conversations",
                // Not a skill's name: a skill folder is the Mac's lowercase
                // name, and anything else under Skills travels with its tree.
                "Workspaces/Skills/My Skill/SKILL.md",
                "Workspaces/Skills/.hidden/SKILL.md",
            ],
            "skillFile": [
                "Workspaces/Skills/my-skill/SKILL.md",
                "Workspaces/Skills/my-skill/references/a.md",
                "Workspaces/Skills/my-skill/references/\u{FF9E}notes.md",
                "Workspaces/Skills/my-skill/references/\u{301}notes.md",
                // A custom skill's own `Context` tree is the skill's, not a
                // reader's source.
                "Workspaces/Skills/my-skill/Context/index.json",
            ],
            "contextFile": [
                "Workspaces/Writing/w-1/Context/a.md",
                "Workspaces/Writing/\u{102B}w/Context/\u{903}maps/\u{301}book.pdf",
                "Workspaces/Writing/w-1/Context/sources/deep/book.pdf",
                "Workspaces/Writing/\u{FF9E}w/Context/\u{1F3FB}maps/\u{FF9E}book.pdf",
                "Workspaces/Writing/w-1/Context/Ro\u{0308}mer.pdf",
            ],
            "workspaceRecord": Self.workspaceRecords,
            "writingReview": [try LampSyncFolderLayout.writingReviewPath(writingID: "w-1")],
            "writingDocument": [
                try LampWritingWorkspaceLayout.documentPath(writingID: "w-1", name: "outline.md"),
                "Workspaces/Writing/w-1/Documents/\u{1F3FB}notes.md",
                "Workspaces/Writing/\u{301}w/Documents/\u{20DD}notes.md",
                "Workspaces/Writing/w-1/Documents/Notes – Ro\u{0308}mer.txt",
            ],
            "outside": ["Elsewhere/a.txt", "WritingReview/nested/w.json", "WritingReview/w.txt"],
        ]
        func name(_ target: LampSyncLocalDeletion, at path: String) -> String {
            switch target {
            case .module(let id):
                return id == LampSyncFolderLayout.remoteModuleID(of: path) ? "module:own" : "module:other"
            case .deck: return "deck"
            case .deckAsset: return "deckAsset"
            case .noteMedia(let verse):
                return String(verse) == LampPath.components(path)[2] ? "noteMedia" : "noteMedia:other"
            case .writingMedia(let id): return id == "w" ? "writingMedia" : "writingMedia:other"
            case .writingReview(let id, let documentKey):
                let target = LampSyncFolderLayout.reviewTarget(ofPath: path)
                return id == target?.writingID && documentKey == target?.documentKey
                    ? "writingReview" : "writingReview:other"
            case .writingDocument(let folder, let name):
                let document = LampWritingWorkspaceLayout.document(ofPath: path)
                return document?.folder == folder && document?.name == name ? "writingDocument" : "writingDocument:other"
            case .contextFile(let folder, let relativePath):
                let source = LampWritingWorkspaceLayout.contextFile(ofPath: path)
                return source?.folder == folder && source?.relativePath == relativePath
                    ? "contextFile" : "contextFile:other"
            case .skillFile(let name, let relativePath):
                let file = LampWritingWorkspaceLayout.skillFile(ofPath: path)
                return file?.name == name && file?.relativePath == relativePath ? "skillFile" : "skillFile:other"
            case .workspaceRecord(let folder):
                return folder == LampWritingWorkspaceLayout.workspaceFolder(ofPath: path) ? "workspaceRecord" : "workspaceRecord:other"
            case .collection: return "collection"
            case .unsupported: return "unsupported"
            }
        }
        try conform("deleteTarget") { f in
            let examples = try #require(paths[f[0]])
            return examples.allSatisfy { path in
                let target = LampSyncLocalDeletion.target(of: path)
                return name(target, at: path) == f[1] && String(target.isAllowed) == f[2]
                    && String(target.isCarriedOutHere) == f[3]
            }
        }
    }

    @Test func deckFileAction() throws {
        let changes: [String: LampPresentationDeckFileChange] = [
            "save": .save, "delete": .delete, "install:own": .install(ownName: true), "install:other": .install(ownName: false),
            "pathDeletion:named": .pathDeletion(ledgerNames: true), "pathDeletion:unnamed": .pathDeletion(ledgerNames: false),
        ]
        let held: [String: LampPresentationDeckStore.HeldFile] = [
            "nothing": .nothing, "own": .own, "unstated": .another(nil), "another": .another(.init(id: "a_b", title: nil)),
        ]
        try conform("deckFileAction") { f in
            try #require(changes[f[0]]).action(over: #require(held[f[1]])).rawValue == f[2]
        }
        try conform("deckConflict") { f in
            LampPresentationDeckConflict(sayTheSame: f[0] == "true", savedLaterHere: f[1] == "true").rawValue == f[2]
        }
        // The store itself, over a folder.
        try conform("deckSave") { f in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-deck-save-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let store = LampPresentationDeckStore(rootURL: root)
            func deck(_ version: String) -> LampPresentationDeck? {
                guard version != "-" else { return nil }
                var deck = LampPresentationDeck.starter(title: "version \(version)")
                deck.id = "deck"
                for index in deck.slides.indices { deck.slides[index].id = "slide-\(index)" }
                for index in deck.slides.indices {
                    for block in deck.slides[index].blocks.indices { deck.slides[index].blocks[block].id = "block-\(index)-\(block)" }
                }
                return deck
            }
            if let held = deck(f[0]) { try store.save(held) }
            var moves = LampExclusivePlacement.Moves.system
            if f[2] == "false" {
                let rename = moves.rename
                moves.rename = { $1.contains(".kept") ? EACCES : rename($0, $1) }
            }
            do {
                try store.save(#require(deck("2")), madeFrom: deck(f[1]), moves: moves)
            } catch LampPresentationDeckStoreError.otherVersionNotKept {
                // The file then says so itself.
            }
            func version(_ url: URL) -> String {
                guard let title = (try? Data(contentsOf: url)).flatMap(LampPresentationDeckStore.stated)?.title else { return "-" }
                return String(title.dropFirst("version ".count))
            }
            let home = store.deckFileURL(for: "deck")
            return version(home) == f[3] && version(home.appendingPathExtension("kept")) == f[4]
        }
    }

    @Test func workspaceGate() throws {
        typealias Gate = LampSyncWorkspaceGate
        try conform("workspaceDue") { f in
            let mask = Int(f[0])!
            func bit(_ n: Int) -> Bool { mask & (1 << n) != 0 }
            let proof = Gate.Proof(merged: bit(0), supplied: bit(1), databases: bit(2),
                                   archives: bit(3), archiveIDs: bit(4), agreed: bit(5), localCopy: bit(6),
                                   clock: bit(7), unique: bit(8), deleted: bit(9), free: bit(10), readable: bit(11))
            return String(proof.due(days: Int64(f[1])!, matches: bit(12))) == f[2]
        }
        try conform("workspaceServerInUse") { f in
            String(Gate.Idle(days: Int64(f[0])!).isInUse) == f[1]
        }
        try conform("workspaceIdleAfter") { f in
            Gate.Idle(days: Int64(f[0])!, last: Int64(f[1]), ahead: Int64(f[2])).counting(Int64(f[3])!)
                == Gate.Idle(days: Int64(f[4])!, last: Int64(f[5]), ahead: Int64(f[6]))
        }
        try conform("workspaceSameFolder") { f in
            let now = Int64(f[1]).map(Gate.Seen.here) ?? .nothing
            return String(now.continues(Int64(f[0]))) == f[2]
        }
        try conform("workspaceMayGo") { f in
            let others = f[2] == "none" ? [] : f[2].split(separator: "+").map { Int64($0)! }
            return String(Gate.mayGo(due: f[0] == "true", fresh: f[1] == "true", others: others)) == f[3]
        }
        try conform("workspaceDaysBorneOut") { f in
            Gate.Counter(last: 40, days: Int64(f[0])!).borneOut(f[1] == "true") == .init(last: 40, days: Int64(f[2])!)
        }
        try conform("workspaceRemoval") { f in
            let mask = Int(f[0])!
            func bit(_ n: Int) -> Bool { mask & (1 << n) != 0 }
            return Gate.removal(ready: bit(0), unused: bit(1), deleted: bit(2),
                                unpresented: bit(3), here: bit(4)).rawValue == f[1]
        }
        func wait(tried: String) -> Gate.Wait {
            .init(source: "", account: "", folder: "", id: "", present_since: nil, deleted_at: 1, last_day: 0, days: 0,
                  rule: 0, folder_inode: nil, trash_day: Int64(tried))
        }
        try conform("workspaceActsOn") { f in
            String(!wait(tried: f[0]).isLeftAlone(on: Int64(f[1])!)) == f[2]
        }
        try conform("workspaceTryKept") { f in
            wait(tried: f[0]).trashDay(countedOn: Int64(f[1])!) == Int64(f[2])
        }
        try conform("workspaceStep") { f in
            let mask = Int(f[0])!
            func bit(_ n: Int) -> Bool { mask & (1 << n) != 0 }
            let counter = Gate.Counter.step(.init(last: 40, days: Int64(f[1])!), day: Int64(f[2])!,
                                            proved: bit(0), owner: bit(1), samePair: bit(2), sameRule: bit(3))
            return (counter.map { String($0.last) } ?? "none") == f[3]
                && (counter.map { String($0.days) } ?? "none") == f[4]
        }
    }

    @Test func workspaceStatus() throws {
        try conform("workspaceStatus") { f in
            LampSyncWorkspaceInventory.classify(
                readable: f[0] == "true", deleted: f[1] == "true", held: f[2] == "true",
                open: f[3] == "true", moving: f[4] == "true").rawValue == f[5]
        }
    }

    /// What a person's save of a document means for its writing, and how the
    /// ledger takes the save in.
    @Test func documentSaveFate() throws {
        try conform("documentSaveFate") { f in
            let fate = LampDocumentSaveFate.of(
                held: f[0] == "true", deletedHere: Bool(f[1]), savedAt: Int64(f[2])!, deletedAt: Int64(f[3])
            )
            let names: [LampDocumentSaveFate: String] = [
                .kept: "kept", .before: "before", .awaitsItsWriting: "awaiting", .deletedHere: "deletedHere",
            ]
            return names[fate] == f[4]
        }
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE personal_sync_ledger (
                    kind TEXT, item_key TEXT, present_since INTEGER, deleted_at INTEGER,
                    PRIMARY KEY (kind, item_key)
                );
                CREATE TABLE personal_devotionals (id TEXT PRIMARY KEY, last_modified INTEGER NOT NULL)
                """)
            try conform("joinDocumentSave") { f in
                try db.execute(sql: "INSERT OR REPLACE INTO personal_devotionals VALUES ('a', ?)", arguments: [Int(f[1])!])
                try db.execute(sql: "INSERT OR REPLACE INTO personal_sync_ledger VALUES ('devotional', 'a', ?, ?)",
                               arguments: [Int64(f[2]), Int64(f[3])])
                try LampPersonalLedgerStore.joinDocumentSave(db, beside: "a", at: Int64(f[0])!)
                let after = try LampPersonalLedgerStore.entry(db, .devotional, "a")
                return after == .init(presentSince: Int64(f[4]), deletedAt: Int64(f[5]))
                    && String(after?.isDeleted(itemModified: Int(f[1])!) == true) == f[6]
            }
        }
    }

    /// Whether an editor taking a document along takes the old file too.
    @Test func takesOldDocument() throws {
        try conform("takesOldDocument") { f in
            String(LampWritingDocumentStore.takesOld(
                placed: f[0] == "true", recorded: f[1] == "true", oldUnchanged: f[2] == "true",
                rootsAreLibrary: f[3] == "true", moveWaits: f[4] == "true"
            )) == f[5]
        }
    }

    /// Which writings lose their files, which sources outlive a tombstone,
    /// which files a deleted writing's folder keeps out of sync and when a
    /// document deletion is dated.
    @Test func writingFilesSwept() throws {
        try conform("writingFilesSwept") { f in
            String(LampSyncWritingFiles.Sweep.swept(
                deleted: f[0] == "true", held: f[1] == "true", open: f[2] == "true", moving: f[3] == "true"
            )) == f[4]
        }
        try conform("sourceUnderTombstone") { f in
            let fate = LampSyncWritingFiles.sourceUnderTombstone(
                held: f[0] == "true", recordedDeleted: f[1] == "true",
                namedRemoved: f[2] == "true", listIsLatest: f[3] == "true"
            )
            return "\(fate)" == f[4]
        }
        try conform("removalIsNamed") { f in
            String(LampWorkspaceFileLedger.namesRemoval(
                listed: Int64(f[0]), tombstone: Int64(f[1]), since: Int64(f[2])!
            )) == f[3]
        }
        try conform("waitsForItsList") { f in
            String(LampSyncBundlePass.waitsForItsList(
                listHeld: f[0] == "true", listBehind: f[1] == "true", merged: f[2] == "true",
                deletedAt: Int64(f[3])!, now: Int64(f[4])!
            )) == f[5]
        }
        try conform("namedCopyWait") { f in
            let kept = Int(f[0]).map {
                LampSyncFileRecords.NamedCopy(revision: "\"\($0)\"", since: Int64(f[1]), overdueSince: Int64(f[2]))
            }
            let next = LampSyncFileRecords.NamedCopy.next(
                kept, named: "\"1\"", over: Int(f[3]).map { "\"\($0)\"" }, had: f[4] == "true", now: Int64(f[5])!
            )
            return next == .init(revision: "\"1\"", since: Int64(f[6]), overdueSince: Int64(f[7]))
        }
        try conform("owesAnotherPass") { f in
            var outcome = LampSyncBundlePass.Outcome()
            if f[0] == "true" { outcome.failures = ["a: failed"] }
            if f[1] == "true" { outcome.deferred = ["a"] }
            if f[2] == "true" { outcome.awaitingNamedCopy = ["a": 1] }
            if f[3] == "true" { outcome.changedDuringPass = ["a"] }
            if f[4] == "true" { outcome.otherThanNamed = ["a"] }
            return String(outcome.owesAnotherPass) == f[5]
        }
        try conform("fetchedSourceSince") { f in
            var ledger = LampWorkspaceFileLedger()
            ledger.presentSince["Context/a"] = Int64(f[0])
            ledger.deletedAt["Context/a"] = Int64(f[1])
            if let written = Int64(f[2]) { ledger.noteWritten("Context/a", at: written) }
            return ledger.presentSince["Context/a"].map(String.init) ?? "-" == f[3]
        }
        try conform("sourceStaysAway") { f in
            String(LampSyncWritingFiles.staysAway(
                here: f[0] == "true", listedRemoved: f[1] == "true", had: f[2] == "true",
                removedHere: f[3] == "true", askedFor: f[4] == "true"
            )) == f[5]
        }
        try conform("workspaceFileLeft") { f in
            String(LampSyncFilePlan.leavesWorkspaceFile(
                frozen: f[0] == "true", hasRow: f[1] == "true", tombstoned: f[2] == "true",
                here: f[3] == "true", savedSince: f[4] == "true", putBack: f[5] == "true",
                removedHere: f[6] == "true", namedRemoved: f[7] == "true"
            )) == f[8]
        }
        try conform("documentDeletionStamp") { f in
            let path = "Workspaces/Writing/w/Documents/a.md"
            let members = f[0] == "none" ? [:] : [path: Int64(f[0])!]
            return String(LampWritingDocumentStore.deletionTime(of: path, members: members, now: Int64(f[1])!)) == f[2]
        }
    }

    /// Date a deletion past the recorded write only for a document, marks
    /// or a notes or writing module no longer held here.
    @Test func queuedDeletionStamp() throws {
        try conform("queuedDeletionStamp") { f in
            let path: String
            switch f[0] {
            case "document": path = try LampWritingWorkspaceLayout.documentPath(writingID: "w", name: "a.md")
            case "marks": path = try LampSyncFolderLayout.writingReviewPath(writingID: "w")
            case "notes": path = try LampSyncFolderLayout.modulePath(kind: .notes, moduleID: "study")
            case "writing": path = try LampSyncFolderLayout.modulePath(kind: .devotionals, moduleID: "study")
            case "other": path = try LampSyncFolderLayout.modulePath(kind: .translations, moduleID: "kjv")
            default: return false
            }
            var manifest = LampSyncLibraryManifest()
            if f[3] != "none" {
                let parts = f[3].split(separator: ":").map(String.init)
                manifest = try manifest.recordingWrite(path, revision: quoted(parts[1]), replacing: nil, at: Int64(parts[0])!)
            }
            return String(LampSyncBundlePass.queuedDeletionTime(
                kind: LampSyncFolderLayout.kind(of: path), deletedAt: Int64(f[2])!, held: f[1] == "true",
                entry: manifest.entry(at: path), recorded: f[4] == "none" ? nil : quoted(f[4]),
                listed: f[5] == "none" ? nil : quoted(f[5])
            )) == f[6]
        }
    }

    /// Whether a queued deletion is left out of a pass.
    @Test func defersDeletion() throws {
        try conform("defersDeletion") { f in
            String(LampSyncBundlePass.defersDeletion(
                asked: f[0] == "true", threw: f[1] == "true", hasRevision: f[2] == "true", recordCovered: f[3] == "true"
            )) == f[4]
        }
    }

    /// When a merged path's install is recorded.
    @Test func mergedRecord() throws {
        try conform("mergedRecord") { f in
            String(LampSyncBundlePass.recordsMergedInstall(
                takenTogether: f[0] == "true", reconciled: f[1] == "true", treeIn: f[2] == "true"
            )) == f[3]
        }
    }

    /// Whether a path is a folder probe's work: the listing's revision
    /// against the record, none for none, and whether it is looked at again.
    @Test func probeWorkHolds() throws {
        try conform("probeWorkHolds") { f in
            let revision = { (n: String) in n == "none" ? nil : "\"r\(n)\"" }
            var listing: [String: String] = [:]
            var recorded: [String: String] = [:]
            listing["Translations/a.lamp"] = revision(f[0])
            recorded["Translations/a.lamp"] = revision(f[1])
            let work = LampSyncFilePlan.probeWork(
                listing: listing, recorded: recorded,
                lookAgain: f[2] == "true" ? ["Translations/a.lamp"] : []
            )
            return String(work["Translations/a.lamp"] != nil) == f[3]
        }
    }

    /// The same revision spelled another way is the same work; a new one
    /// is not.
    @Test func probeWorkIsSpelledOnce() {
        let recorded = ["Translations/a.lamp": "\"r1\""]
        let quoted = LampSyncFilePlan.probeWork(listing: ["Translations/a.lamp": "\"r2\""], recorded: recorded)
        let weak = LampSyncFilePlan.probeWork(listing: ["Translations/a.lamp": "W/\"r2\""], recorded: recorded)
        let newer = LampSyncFilePlan.probeWork(listing: ["Translations/a.lamp": "\"r3\""], recorded: recorded)
        #expect(quoted == weak)
        #expect(quoted != newer)
    }

    /// Whether a probe starts a pass, by whether it has work and whether it
    /// is the work last acted on.
    @Test func probeStartsAPass() throws {
        try conform("probeStartsAPass") { f in
            let work: [String: String?] = f[0] == "true" ? [:] : ["Translations/a.lamp": nil]
            let actedOn: [String: String?]? = f[1] == "true" ? work : ["Translations/b.lamp": "\"r1\""]
            return String(LampSyncFilePlan.probeStartsAPass(
                work: work, actedOn: actedOn, actedLongAgo: f[2] == "true"
            )) == f[3]
        }
    }

    /// Which revisions a pass asks for itself.
    @Test func asksRevision() throws {
        try conform("asksRevision") { f in
            let entry: LampSyncBundlePass.ProbeEntry = switch f[4] {
            case "member": .member
            case "deletion": .deletion
            default: .none
            }
            return String(LampSyncBundlePass.asksForRevision(
                planned: f[0] == "true", listedKind: f[1] == "true", media: f[2] == "true", inListing: f[3] == "true",
                entry: entry, held: f[5] == "true", otherSpelling: f[6] == "true", young: f[7] == "true"
            )) == f[8]
        }
    }

    /// A downloaded document, body 1, against the copy held, as body 1 or 2,
    /// and what was last agreed, none for never. A kept copy's name changes
    /// nothing.
    @Test func documentMerge() throws {
        let body = { (n: String) in n == "none" ? nil : Data("body \(n)".utf8) }
        try conform("documentMerge") { f in
            let agreed = body(f[1]).map(LampSyncContentRevision.digest(for:))
            let copy = LampWritingWorkspaceLayout.keptCopyName(of: "outline.md", device: "iPhone", at: Date())
            return try ["outline.md", copy].allSatisfy { name in
                let decision = LampWritingDocumentMerge.decide(
                    name: name, held: body(f[0]), incoming: try #require(body("1")),
                    agreedDigest: agreed, localDevice: "Mac", at: Date()
                )
                let code = switch decision {
                case .keep: "keep"
                case .take: "take"
                case .takeKeepingHeldAs: "takeKeepingHeld"
                }
                return code == f[2]
            }
        }
    }

    /// Exercise the read as well as the decision. Invalid UTF-8 represents
    /// a failed observation, and only the missing case has no file.
    @LampWritingWorkspaceFiles
    @Test func openedDocumentSave() throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        try conform("openedDocumentSave") { f in
            let file = workspace.appendingPathComponent("\(f[0])-\(f[1]).md")
            let before: Data? = switch f[0] {
            case "-": nil
            case "unreadable": Data([0xff])
            default: Data(f[0].utf8)
            }
            try before?.write(to: file)
            let expectation: LampWorkspaceTextFileStore.Expectation = switch f[1] {
            case "absent": .absent
            case "force": .force
            default: .text(f[1])
            }
            let answer: String
            do {
                let result = try LampWorkspaceTextFileStore.writeOpened("1", to: file, in: workspace, expecting: expectation)
                answer = switch result.result {
                case .alreadyCurrent: "current"
                case .removed: "removed"
                case .changed(let body): "changed:\(body)"
                case .saved(let previous): "saved:\(previous ?? "-")"
                }
            } catch {
                answer = "failed"
            }
            let after = f[2].hasPrefix("saved:") ? Data("1".utf8) : before
            if let after { return try answer == f[2] && Data(contentsOf: file) == after }
            return answer == f[2] && !FileManager.default.fileExists(atPath: file.path)
        }
    }

    /// A deletion from elsewhere against the copy held, as body 1 or 2, and
    /// what was last agreed: whether the copy is kept.
    @Test func documentDeletion() throws {
        let body = { (n: String) in n == "none" ? nil : Data("body \(n)".utf8) }
        try conform("documentDeletion") { f in
            let agreed = body(f[1]).map(LampSyncContentRevision.digest(for:))
            return String(LampWritingDocumentMerge.keepsOnDeletion(held: body(f[0]), agreedDigest: agreed)) == f[2]
        }
    }

    /// Two copies of a writing's review marks merged, the model's numbers
    /// standing for marks and a clearance of mark 1: what the merge shows of
    /// each mark, and which version of the clearance applies.
    @Test func reviewMerge() throws {
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        let when = Date(timeIntervalSince1970: 0)
        func piece(_ n: Int, _ version: Int) -> LampWritingReview.Piece {
            .init(text: "m\(n)v\(version)", before: "", after: "", hint: 0)
        }
        func copy(_ one: String, _ two: String, _ clearance: String) -> LampWritingReview {
            var review = LampWritingReview(writingID: "w")
            for (n, code) in [(1, one), (2, two)] {
                if code == "r" {
                    review.retired.append(.init(id: id(n), retiredAt: when))
                } else if let version = Int(code), version > 0 {
                    review.marks.append(.init(id: id(n), pieces: [piece(n, version)], version: version, markedAt: when, turnID: nil))
                }
            }
            if let version = Int(clearance), version > 0 {
                review.clearances.append(.init(
                    id: id(10), markID: id(1), pieces: [piece(10, version)], version: version, clearedAt: when
                ))
            }
            return review
        }
        func code(_ review: LampWritingReview, _ n: Int) -> String {
            if review.retired.contains(where: { $0.id == id(n) }) { return "r" }
            return review.marks.first { $0.id == id(n) }.map { String($0.version) } ?? "0"
        }
        try conform("reviewMerge") { f in
            let merged = copy(f[0], f[1], f[2]).merged(with: copy(f[3], f[4], f[5]))
            let clearance = merged.retired.contains { $0.id == id(1) }
                ? 0 : merged.clearances.first { $0.id == id(10) }?.version ?? 0
            return code(merged, 1) == f[6] && code(merged, 2) == f[7] && String(clearance) == f[8]
        }
    }

    /// Taking in a copy of one mark, its retirement past its lifetime or
    /// not, through the store: what is left of the mark, and whether its
    /// retirement is then what the incoming copy holds. A pass decides
    /// whether to send a record by its bytes, so following must only ever
    /// move the file toward the copy it took in.
    @Test func reviewFollow() throws {
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let lifetime = LampWritingReviewStore.retirementLifetime
        func copy(_ code: String, old: Bool) -> LampWritingReview {
            var review = LampWritingReview(writingID: "w")
            if code == "r" {
                let when = now.addingTimeInterval(old ? -lifetime - 60 : -60)
                review.retired.append(.init(id: id(1), retiredAt: when))
            } else if let version = Int(code), version > 0 {
                review.marks.append(.init(
                    id: id(1), pieces: [.init(text: "m1v\(version)", before: "", after: "", hint: 0)],
                    version: version, markedAt: now, turnID: nil
                ))
            }
            return review
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try conform("reviewFollow") { f in
            let store = LampWritingReviewStore(rootURL: root.appendingPathComponent(f.joined(separator: "-")))
            let old = f[2] == "true"
            try store.save(copy(f[0], old: old))
            let incoming = copy(f[1], old: old)
            try store.takeIn(downloaded: incoming.encoded(), writingID: "w", now: now)
            let followed = try store.review(writingID: "w")
            let retired = followed.retired.contains { $0.id == id(1) }
            let code = retired ? "r" : followed.marks.first { $0.id == id(1) }.map { String($0.version) } ?? "0"
            return code == f[3] && String(retired == incoming.retired.contains { $0.id == id(1) }) == f[4]
        }
    }

    /// What becomes of a document's review record, for every shape its
    /// place can take.
    ///
    /// The Mac answered this three times and was wrong three times, each
    /// one costing a live document every mark on it. It is one rule in
    /// core now, and this holds it to the model.
    @Test func reviewFate() throws {
        func time(_ f: String) -> Int64? { f == "-" ? nil : Int64(f) }
        try conform("reviewFate") { f in
            let deletedHere = time(f[1]).map { (at: $0, revision: f[2] == "true" ? "r1" : "r2") }
            let document = f[3] == "true"
                ? (revision: "r1", isMember: f[4] == "true")
                : nil
            let fate = LampWritingDocumentReview.fate(
                held: f[0] == "true",
                madeAgain: f[7] == "true", marksHeld: f[8] == "true",
                agreedDocumentRevisions: f[9] == "-" ? [] : ["r3", "W/\"\(f[9])\""],
                deletedHere: deletedHere,
                document: document,
                documentWritten: time(f[5]),
                asked: time(f[6]),
                now: 500
            )
            let name: String
            switch fate {
            case .deleted(let at): name = "deleted:\(at)"
            case .cancelled: name = "cancelled"
            case .none: name = "none"
            }
            return name == f[10]
        }
    }

    /// Every pair of places a review record can say it is for and arrive
    /// at: whether it is taken in, and whether a mark of it survives when
    /// it is.
    ///
    /// The merge compares nothing about identity, so two records of
    /// different documents would merge, and each document's marks are
    /// anchored in its own words — the marks of one would be taken for the
    /// other's. What keeps them apart is the taking in, which is held here.
    @Test func reviewRouting() throws {
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        /// The model's document numbers as names: 0 is the writing's own
        /// prose, which has no document.
        func document(_ n: String) -> String? { n == "0" ? nil : "document-\(n).md" }
        func writing(_ n: String) -> String { "w\(n)" }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try conform("reviewRouting") { f in
            // A store of its own for each row: the writing a record is
            // taken in as has to be the writing the model names, so one
            // row's merge must not be left where the next one reads.
            let store = LampWritingReviewStore(
                rootURL: root.appendingPathComponent(f.joined(separator: "-"), isDirectory: true)
            )
            let here = (writing: writing(f[0]), document: document(f[1]))
            let there = (writing: writing(f[2]), document: document(f[3]))
            var incoming = LampWritingReview(writingID: there.writing, document: there.document)
            incoming.marks.append(.init(
                id: id(1),
                pieces: [.init(text: "marked", before: "", after: "", hint: 0)],
                version: 1, markedAt: Date(timeIntervalSince1970: 0), turnID: nil
            ))
            // A place of its own each time, so one row never reads another's.
            let at = (writing: here.writing, document: here.document)
            var taken = true
            do {
                try store.takeIn(
                    downloaded: try incoming.encoded(),
                    writingID: at.writing, document: at.document
                )
            } catch LampWritingReviewStore.StoreError.notThisDocument {
                taken = false
            }
            guard String(taken) == f[4] else { return false }
            let shows = try store
                .review(writingID: at.writing, document: at.document)
                .marks.contains { $0.id == id(1) }
            return String(shows) == f[5]
        }
    }

    /// Two copies of one mark, each holding what stood where it stands or
    /// not, and a restoration of it or not: whether the merge can offer the
    /// assistant's wording back, and whether it still holds the restoration
    /// the assistant has to be told of.
    ///
    /// The first of those is why a wording is kept beside the marks and
    /// unioned rather than carried on the mark: a mark's own fields are
    /// settled by the greater encoding at an equal version, and a copy with
    /// one more key is always the smaller, so a writer that knew nothing of
    /// wordings would strip every one of them and win.
    @Test func reviewWording() throws {
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        let when = Date(timeIntervalSince1970: 0)
        func copy(_ one: String, _ wording: String, _ restored: String) -> LampWritingReview {
            var review = LampWritingReview(writingID: "w")
            if one == "r" {
                review.retired.append(.init(id: id(1), retiredAt: when))
            } else if let version = Int(one), version > 0 {
                review.marks.append(.init(
                    id: id(1), pieces: [.init(text: "m1v\(version)", before: "", after: "", hint: 0)],
                    version: version, markedAt: when, turnID: nil
                ))
            }
            if wording == "true" {
                review.wordings.append(.init(
                    markID: id(1), old: "as it was", lead: "", trail: "",
                    markedDigest: LampWritingReview.digest(of: "as it is"), wasUnread: false
                ))
            }
            if restored == "true" {
                review.restorations.append(.init(
                    markID: id(1), turnID: nil, restored: "as it was", discarded: "as it is",
                    restoredAt: when
                ))
            }
            return review
        }
        try conform("reviewWording") { f in
            let merged = copy(f[0], f[1], f[2]).merged(with: copy(f[3], f[4], f[5]))
            let offers = merged.marks.contains { $0.id == id(1) }
                && merged.wordings.contains { $0.markID == id(1) }
            let restored = merged.restorations.contains { $0.markID == id(1) }
            return String(offers) == f[6] && String(restored) == f[7]
        }
    }

    @Test func listedRevision() async throws {
        let cases = SyncModel.cases("listedRevision")
        #expect(!cases.isEmpty)
        let path = "Notes/notes.lamp"
        for f in cases {
            let store = ListingStore()
            store.items = [LampSyncRemoteEntry(
                path: "/dav/\(path)", name: "notes.lamp", isDirectory: false,
                revision: f[0] == "-" ? nil : quoted(f[0]), modifiedAt: nil, size: nil
            )]
            store.stored = f[2] == "-" ? nil : quoted(f[2])
            let state: String = switch f[1] {
            case "member:2": "1:2:-:-"
            case "member:-": "1:-:-:-"
            case "tombstone:2": "1:2:5:-"
            default: "-"
            }
            let listing = try await LampSyncFilePlan.listing(in: store, manifest: manifest(holding: state, at: path))
            let revision = listing[path].map(LampSyncConditionalWrite.token(for:)) ?? "-"
            #expect(revision == f[3] && store.asked == (f[4] == "true"), "listedRevision \(f.joined(separator: " "))")
        }
    }

    @Test func manifestLeftBehind() throws {
        func revision(_ field: String) -> String? { field == "-" ? nil : quoted(field) }
        let named = try manifest(holding: "5:1:-:-", at: "Notes/notes.lamp").entry(at: "Notes/notes.lamp")
        try #require(named?.revision == quoted("1"))
        try conform("ownWriteIsUnnamed") { f in
            var record = LampSyncFileRecords.Record()
            (record.uploadedDigest, record.pendingRevision, record.installedRevision)
                = (f[0] == "-" ? nil : f[0], revision(f[0]), revision(f[1]))
            let own = f[3] == "true" ? nil : LampSyncBundlePass.unnamedWrite(record, named: named)
            return (own != nil && own?.sent == revision(f[2])) == (f[4] == "true")
        }
        // A server's revision says nothing of what was sent.
        var record = LampSyncFileRecords.Record()
        (record.uploadedDigest, record.pendingRevision, record.installedRevision) = ("sent", quoted("2"), quoted("1"))
        #expect(LampSyncBundlePass.unnamedWrite(record, named: named) == nil)
    }

    /// A fetch of bytes this client's own records name at the revision being
    /// fetched: all it can see of a client that holds content without saying
    /// so, which is fetched again on every pass and never carries out a
    /// deletion made elsewhere. Media answers from the record alone, since
    /// its bytes never change at a path and nothing lists it.
    @Test func fetchedAgain() throws {
        let cases = SyncModel.cases("fetchedAgain")
        #expect(!cases.isEmpty)
        for f in cases {
            let kind: LampSyncFileKind = switch f[0] {
            case "media": .deckAsset
            case "listed": .module(.books)
            default: .workspaceFile
            }
            let recorded = f[1] == "-" ? nil : quoted("r\(f[1])")
            let listed = f[2] == "-" ? nil : quoted("r\(f[2])")
            #expect(
                LampSyncUnclaimedInstalls.isFetchedAgain(
                    kind: kind, recorded: recorded, listed: listed
                ) == (f[3] == "true"),
                "fetchedAgain \(f.joined(separator: " "))"
            )
        }
    }

    /// Whether the manifest ended a pass holding a deletion it did not hold
    /// before. What a pass asks for is not news: the Mac's deletions come
    /// from ledgers that keep their records for ever, so it asks for the same
    /// tombstones on every pass, and anything done on the strength of the ask
    /// is done on every pass too.
    @Test func recordsAdeletion() throws {
        let cases = SyncModel.cases("recordsAdeletion")
        #expect(!cases.isEmpty)
        let path = "Dictionaries/x.lamp"

        func manifest(_ state: String) throws -> LampSyncLibraryManifest {
            switch state {
            case "absent": return LampSyncLibraryManifest()
            case "member":
                return try LampSyncLibraryManifest()
                    .recordingWrite(path, revision: nil, replacing: nil, at: 9)
                    .removing(path, at: 1, revision: nil)
            default:
                let at = Int64(state.split(separator: ":")[1])!
                return try LampSyncLibraryManifest()
                    .recordingWrite(path, revision: nil, replacing: nil, at: 1)
                    .removing(path, at: at, revision: nil)
            }
        }

        for f in cases {
            let before = try manifest(f[0])
            let after = try manifest(f[1])
            #expect(
                after.recordsAdeletion(of: path, notIn: before) == (f[2] == "true"),
                "recordsAdeletion \(f.joined(separator: " "))"
            )
        }
    }

    /// The other half of the same fault, where somebody notices it: a
    /// tombstoned path this client's records name and its claims do not, so
    /// the deletion is never carried out here.
    ///
    /// `deletable` is not a parameter on this side — it is the path's own
    /// (`LampSyncLocalDeletion`) — so a book stands for the paths a library
    /// deletes and the notes collection for the one it never does.
    @Test func deletionNotCarriedOut() throws {
        let cases = SyncModel.cases("deletionNotCarriedOut")
        #expect(!cases.isEmpty)
        for f in cases {
            let member = f[0] == "true"
            let path = f[4] == "true" ? "Books/a.lamp" : "Notes/notes.lamp"
            let manifest = try LampSyncLibraryManifest()
                .recordingWrite(path, revision: "r1", replacing: nil, at: member ? 2 : 1)
                .removing(path, at: member ? 1 : 2, revision: "r1")
            #expect(manifest.entry(at: path)?.isMember == member)

            var records = LampSyncFileRecords()
            if f[1] != "-" { records.recordInstall(path, in: "s", revision: "r\(f[1])") }

            let reported = LampSyncUnclaimedInstalls.deletionsNotCarriedOut(
                manifest: manifest,
                claimed: f[2] == "true" ? [path] : [],
                deletedHere: f[3] == "true" ? [path] : [],
                records: records,
                source: "s",
                planned: { _ in true }
            )
            #expect(
                reported == (f[5] == "true" ? [path] : []),
                "deletionNotCarriedOut \(f.joined(separator: " "))"
            )
        }
    }

    /// Check the engine's step order for each combination of work.
    /// In this table a merge always publishes its result.
    @Test func passTrace() async throws {
        let cases = SyncModel.cases("passTrace")
        #expect(!cases.isEmpty)
        for f in cases {
            let flags = f[0..<6].map { $0 == "true" }
            let observed = try await passSteps(
                download: flags[0], merge: flags[1], uploadMedia: flags[2],
                uploadModule: flags[3], deleteLocally: flags[4], reap: flags[5]
            )
            #expect(observed == f[6], "passTrace \(f.joined(separator: " "))")
        }
    }

    /// One pass over a library holding exactly the work asked for, one file
    /// per kind, and the steps it took, in order.
    private func passSteps(
        download: Bool, merge: Bool, uploadMedia: Bool,
        uploadModule: Bool, deleteLocally: Bool, reap: Bool
    ) async throws -> String {
        let log = PassLog()
        let store = PassOrderStore(log: log)
        let source = LampSyncFileRecords.webDAVSource(URL(string: "https://dav.example.com/sync/")!)
        var manifest = LampSyncLibraryManifest()
        var records = LampSyncFileRecords()
        var gathered = LampSyncBundlePass.Gathered()
        var scratch: [URL] = []
        defer { for url in scratch { try? FileManager.default.removeItem(at: url) } }
        func file(_ text: String) throws -> URL {
            let url = LampSyncScratchFile.url()
            try Data(text.utf8).write(to: url)
            scratch.append(url)
            return url
        }
        func hold(_ path: String, _ text: String) throws {
            gathered.local.append(LampSyncLocalFile(
                path: path, kind: try #require(LampSyncFolderLayout.kind(of: path)), url: try file(text),
                digest: LampSyncContentRevision.digest(for: Data(text.utf8))
            ))
        }
        func onServer(_ path: String, _ revision: String) {
            store.bodies[path] = Data("server \(path)".utf8)
            store.revisions[path] = quoted(revision)
        }
        func member(_ path: String, _ revision: String) throws {
            manifest = try manifest.recordingWrite(path, revision: quoted(revision), replacing: nil, at: 1_000)
        }
        func uploaded(_ path: String, _ text: String, _ revision: String) {
            records.recordUpload(
                path, in: source, digest: LampSyncContentRevision.digest(for: Data(text.utf8)),
                revision: quoted(revision)
            )
            records.confirmRecorded([path: quoted(revision)], in: source)
        }
        if download {
            try member("Translations/kjv.lamp", "k1")
            onServer("Translations/kjv.lamp", "k1")
        }
        if merge {
            try member("Notes/notes.lamp", "n1")
            onServer("Notes/notes.lamp", "n2")
            try hold("Notes/notes.lamp", "mine")
            uploaded("Notes/notes.lamp", "before", "n1")
        }
        if uploadMedia {
            try hold("WritingMedia/w/d/a.png", "png")
        }
        if uploadModule {
            try member("Commentaries/c1.lamp", "c1")
            onServer("Commentaries/c1.lamp", "c1")
            try hold("Commentaries/c1.lamp", "edited")
            uploaded("Commentaries/c1.lamp", "before", "c1")
        }
        if deleteLocally {
            try member("Dictionaries/d1.lamp", "d1")
            manifest = try manifest.removing("Dictionaries/d1.lamp", at: 2_000, revision: quoted("d1"))
            try hold("Dictionaries/d1.lamp", "dictionary")
            uploaded("Dictionaries/d1.lamp", "dictionary", "d1")
        }
        if reap {
            try member("Plans/p1.lamp", "p1")
            onServer("Plans/p1.lamp", "p1")
            gathered.deletedLocally["Plans/p1.lamp"] = 2_500
        }
        var bundle = LampSyncSettingsBundle()
        bundle.manifest = manifest
        store.bodies[LampSyncSettingsStore.path] = try bundle.encoded()
        store.revisions[LampSyncSettingsStore.path] = quoted("b1")
        let merged = try file("merged")
        let library = PassOrderLibrary(log: log, merged: merged)
        let held = gathered
        _ = try await LampSyncBundlePass(store: store, library: library, source: source, now: { 3_000 }).run(
            gathering: { log.events.append("gather"); return held },
            records: &records, patience: .immediate,
            receiving: { _ in log.events.append("receive") }
        )
        return log.steps()
    }

    /// Through `LampSyncConditionalWrite.write` over a server that names no
    /// revision on PUT, as the user's Synology does, so every revision comes
    /// from a read-back.
    @Test func writeOutcome() async throws {
        let cases = SyncModel.cases("writeOutcome")
        #expect(!cases.isEmpty)
        for f in cases {
            let readBacks: [String] = f[1] == "empty" ? [] : f[1].split(separator: ",").map(String.init)
            let store = ScriptedRemoteStore()
            store.writeOutcomeSequence = [f[0] == "true" ? .accept(nil) : .refuse]
            store.scriptedReads = readBacks.map { code in
                guard code != "-" else { return nil }
                let parts = code.split(separator: ":").map(String.init)
                return LampSyncRemoteFile(data: Data(parts[0].utf8), revision: quoted(parts[1]))
            }
            let outcome = try await LampSyncConditionalWrite.write(
                Data("1".utf8), to: "Notes/notes.lamp", in: store, condition: .ifAbsent,
                patience: .init(confirm: Array(repeating: .zero, count: readBacks.count), retry: [])
            )
            let name: String = switch outcome {
            case .written(let revision): "written:" + LampSyncConditionalWrite.token(for: revision)
            case .writtenUnconfirmed: "writtenUnconfirmed"
            case .refused: "refused"
            }
            #expect(name == f[2], "writeOutcome \(f.joined(separator: " "))")
        }
    }

    @Test func settingsUpdate() async throws {
        let cases = SyncModel.cases("settingsUpdate")
        #expect(!cases.isEmpty)
        for f in cases {
            let store = ScriptedRemoteStore()
            store.files[LampSyncSettingsStore.path] = LampSyncRemoteFile(
                data: try LampSyncSettingsBundle().encoded(), revision: "\"1\""
            )
            let refusals = f[1] == "-" ? [] : f[1].map { $0 == "t" }
            store.writeOutcomeSequence = refusals.map { $0 ? .refuse : .accept("\"2\"") }
            let written: String
            do {
                try await LampSyncSettingsStore.update(in: store, attempts: Int(f[0])!, patience: .immediate) {
                    $0.userSettings = Data("changed".utf8)
                }
                written = String(store.writeLog.count)
            } catch LampSyncSettingsStore.StoreError.tooManyAttempts {
                written = "-"
            }
            #expect(written == f[2], "settingsUpdate \(f.joined(separator: " "))")
        }
    }

    /// The first bytes of a body with the model's header.
    private func header(_ field: String) -> Data {
        let header: String = switch field {
        case "entriesFirst": #"{"entries":[{"path":"manifest.json""#
        case "garbage": "PK\u{3}\u{4}"
        default: #"{"formatVersion":\#(field.dropFirst("version:".count)),"entries":["#
        }
        return Data(header.utf8)
    }

    @Test func bundlePathHolds() throws {
        try conform("bundlePathHolds") { f in
            let expected: LampSyncSettingsBundle.Contents = switch f[1] {
            case "bundle": .bundle
            case "archive": .archive
            case "formatThree": .formatThreeBundle
            case "damaged": .damaged
            default: .newerBundle(Int(f[1].dropFirst("newer:".count))!)
            }
            return LampSyncSettingsBundle.contents(ofHeader: header(f[0])) == expected
        }
        try conform("versionMerges") { f in
            LampSyncSettingsStore.versionMerges(LampSyncSettingsBundle.contents(ofHeader: header(f[0])))
                == (f[1] == "true")
        }
    }

    /// The model's paths as real ones: a writing module or a writing's media
    /// in either format's folders, by ID, or a path elsewhere of each kind.
    private func formatThreePath(_ name: String) -> String {
        let parts = name.split(separator: ":").map(String.init)
        func id(_ field: String) -> String {
            switch field {
            case "collection": "devotionals"
            case "calledWriting", "writing": "writing"
            default: "module-\(field.dropFirst("other".count))"
            }
        }
        switch parts[0] {
        case "module": return "Devotionals/\(id(parts[1])).lamp"
        case "media": return "DevotionalMedia/\(id(parts[1]))/w/file-\(parts[2]).png"
        case "workspace": return "Workspaces/Devotionals/advent/Documents/file-\(parts[1]).md"
        default: return parts[1] == "1" ? "Translations/kjv.lamp" : "NoteMedia/notes/43011035/a.png"
        }
    }

    private func formatFourPath(_ name: String) -> String {
        formatThreePath(name)
            .replacingOccurrences(of: "DevotionalMedia/", with: "WritingMedia/")
            .replacingOccurrences(of: "Devotionals/", with: "Writing/")
    }

    @Test func formatFour() throws {
        try conform("formatFourPath") { f in
            LampSyncFolderLayout.formatFourPath(ofFormatThree: formatThreePath(f[0]))
                == (f[1] == "-" ? nil : formatFourPath(f[1]))
        }
        try conform("formatFourEntry") { f in
            let path = f[1] == "true" ? "Devotionals/sermons.lamp" : "Translations/kjv.lamp"
            let target = LampSyncFolderLayout.formatFourPath(ofFormatThree: path)!
            let moved = manifest(holding: f[0], at: path).formatFour(
                copied: f[3] == "-" ? [:] : [path: quoted(f[3])],
                putBack: f[2] == "true" ? [path] : [], at: 20
            )
            return entryCode(moved.entry(at: target)) == f[4]
        }
        try conform("formatFourCopy") { f in
            let step = LampSyncFormatFourMove.formatFourCopy(
                present: f[0] == "true", same: f[1] == "true", ours: f[2] == "true", stillAsRead: f[3] == "true"
            )
            return "\(step)" == f[4]
        }
        try conform("fetchedForMerge") { f in
            func digest(_ field: String) -> String? { field == "-" ? nil : "digest-\(field)" }
            let found = LampSyncBundlePass.fetchedForMerge(
                fetched: digest(f[0]), held: digest(f[1]), lastUpload: digest(f[2]), unanswered: Self.digests(f[3]),
                repeatsUnmerged: f[4] == "true"
            )
            return "\(found)" == f[5]
        }
        try conform("changedSinceUpload") { f in
            var records = LampSyncFileRecords()
            records.recordInstall("a", in: "s", revision: nil, digest: f[1] == "-" ? nil : "digest-\(f[1])")
            for digest in Self.digests(f[2]) { records.recordSending("a", in: "s", digest: digest) }
            return String(records.changedSinceUpload("a", in: "s", digest: "digest-\(f[0])")) == f[3]
        }
        try conform("formatFourMoveStep") { f in
            let outcome: LampSyncConditionalWrite.Outcome = switch f[1] {
            case "writtenUnconfirmed": .writtenUnconfirmed
            case "refused": .refused
            default: .written(quoted(String(f[1].dropFirst("written:".count))))
            }
            let step = LampSyncSettingsStore.formatFourMoveStep(versions: f[0] == "true", outcome: outcome)
            let name = switch step {
            case .moved(let revision): "moved:" + LampSyncConditionalWrite.token(for: revision)
            case .leftForTheUpdate: "leftForTheUpdate"
            case .readAgain: "readAgain"
            case .unconfirmed: "unconfirmed"
            }
            return name == f[2]
        }
    }

    /// Through the whole read, over a real folder: an earlier sync's marker
    /// or a module file, with nothing at the bundle path.
    @Test func emptyBundlePath() async throws {
        let cases = SyncModel.cases("emptyBundlePath")
        #expect(!cases.isEmpty)
        for f in cases {
            let read = try await readFolder(bundle: false, marker: f[0] == "true", content: f[1] == "true")
            #expect((read == "notMigrated") == (f[2] == "true"), "emptyBundlePath \(f.joined(separator: " "))")
        }
    }

    /// A library with a bundle reads it, whatever else is there.
    @Test func bundleRead() async throws {
        let cases = SyncModel.cases("bundleRead")
        #expect(!cases.isEmpty)
        for f in cases {
            let read = try await readFolder(bundle: f[0] == "true", marker: f[1] == "true", content: f[2] == "true")
            #expect(read == f[3], "bundleRead \(f.joined(separator: " "))")
        }
    }

    /// Who kept a real folder: the Mac's seal, the phone's settings folder,
    /// a module file.
    @Test func earlierLibrary() async throws {
        let cases = SyncModel.cases("earlierLibrary")
        #expect(!cases.isEmpty)
        for f in cases {
            let root = try folder(mac: f[0] == "true", phone: f[1] == "true", content: f[2] == "true")
            defer { try? FileManager.default.removeItem(at: root) }
            let earlier = try await LampSyncSettingsStore.earlierLibrary(in: LampSyncDirectoryStore(root: root))
            #expect(earlier.map { "\($0)" } ?? "-" == f[3], "earlierLibrary \(f.joined(separator: " "))")
        }
    }

    /// Through the two ways a pass starts: `readOrClaim`, and
    /// `migratePhoneLibrary` once the person has agreed.
    @Test func mayClaim() async throws {
        let cases = SyncModel.cases("mayClaim")
        #expect(!cases.isEmpty)
        for f in cases {
            let root = try folder(mac: f[1] == "mac", phone: f[1] == "phone", content: f[1] != "-")
            defer { try? FileManager.default.removeItem(at: root) }
            let store = LampSyncDirectoryStore(root: root)
            let claimed: Bool
            do {
                _ = f[0] == "true"
                    ? try await LampSyncSettingsStore.migratePhoneLibrary(in: store, patience: .immediate)
                    : try await LampSyncSettingsStore.readOrClaim(from: store, patience: .immediate)
                claimed = true
            } catch LampSyncSettingsStore.StoreError.notMigrated(nil) {
                claimed = false
            }
            let written = FileManager.default.fileExists(
                atPath: root.appendingPathComponent(LampSyncSettingsStore.path).path
            )
            #expect(claimed == (f[2] == "true") && written == claimed, "mayClaim \(f.joined(separator: " "))")
        }
    }

    /// Through `earlierLibrary(in:)` over a real archive at the bundle path:
    /// one starting with a module is judged from its first entry, the rest
    /// unpacked.
    @Test func archiveKeeper() async throws {
        let paths: [String: String] = [
            "phoneSettings": LampSyncSettingsArchive.path,
            "legacyManifest": LampSyncSettingsArchive.legacyManifestPath,
            "preferences": LampPortableBackupLayout.sharedPreferencesPath,
            "portableManifest": LampPortableBackupLayout.manifestPath,
            "macSettings": LampPortableBackupLayout.settingsPath,
            "module": "Modules/kjv.lamp",
        ]
        let cases = SyncModel.cases("archiveKeeper")
        #expect(!cases.isEmpty)
        for f in cases {
            let entries = (f[0] == "-" ? [] : f[0].split(separator: ",")).map { name in
                let data = Data(name.utf8)
                return LampSyncArchive.Entry(
                    path: paths[String(name)]!, data: data, modifiedAt: Date(timeIntervalSince1970: 0),
                    sha256: LampSyncContentRevision.digest(for: data)
                )
            }.sorted { $0.path < $1.path }
            let store = ScriptedRemoteStore()
            store.files[LampSyncSettingsStore.path] = LampSyncRemoteFile(
                data: try LampSyncArchive(entries: entries).compressedData(), revision: "\"a\""
            )
            let keeper = try await LampSyncSettingsStore.earlierLibrary(in: store)
            #expect(keeper.map { "\($0)" } == f[1], "archiveKeeper \(f.joined(separator: " "))")
        }
    }

    /// A path of each kind an archive or folder tree can hold.
    @Test func entryFate() throws {
        let paths: [String: [String]] = [
            "macSettings": ["settings.plist"],
            "phoneSettings": ["UserData/user-settings.db"],
            "preferences": ["Settings/shared-preferences.json"],
            "personalLedger": ["Deletions/ledger.json"],
            "deckLedger": ["Workspaces/Presentations/deleted-decks.json"],
            "legacyManifest": ["Settings/legacy-ios-settings.json"],
            "compatibilityManifest": ["Compatibility/manifest.json"],
            "portableManifest": ["manifest.json"],
            "seal": ["lamp-sync-snapshot.json"],
            "archiveIndex": ["lamp-bible.lampsync.index.json"],
            "hidden": ["Media/.DS_Store", ".DS_Store", "Translations/.kjv.lamp.icloud"],
            "retiredAlias": ["Notes/bible-notes.lamp"],
            "portableModule": ["Modules/9f86d081884c7d65.lamp"],
            "study": ["Study/Notes/john.json", "Study/Highlights/set.json"],
            "writingDocument": ["Devotionals/daily.json"],
            "media": ["Media/Devotionals/daily/a.png"],
            "workspaceFile": ["Workspaces/Presentations/easter.lampdeck", "Workspaces/sermon/notes.md"],
            "compatibleModule": ["Compatibility/Notes/notes.lamp"],
            // Format 3's writing paths too, which the move copies to format 4's.
            "perFile": [
                "Translations/kjv.lamp", "Writing/daily.lamp", "WritingMedia/w/d/a.png",
                "Devotionals/daily.lamp", "DevotionalMedia/w/d/a.png",
            ],
            "unknown": ["Backups/old.zip", "Devotionals/daily.md", "UserData/other.db", "notes.txt"],
        ]
        try conform("entryFate") { f in
            try #require(paths[f[0]]).allSatisfy { "\(LampSyncLibraryMigration.fate(of: $0))" == f[1] }
        }
    }

    @Test func macMigrationStep() throws {
        try conform("macMigrationStep") { f in
            let keeper: LampSyncSettingsStore.EarlierLibrary? = switch f[3] {
            case "mac": .mac
            case "phone": .phone
            default: nil
            }
            let step = LampSyncLibraryMigration.step(
                bundlePresent: f[0] == "true", imported: f[1] == "-" ? nil : quoted(f[1]),
                current: f[2] == "-" ? nil : quoted(f[2]), keeper: keeper
            )
            let name: String = switch step {
            case .alreadyMigrated: "alreadyMigrated"
            case .write(.ifAbsent): "write:ifAbsent"
            case .write(.ifRevision(let revision)): "write:ifRevision:" + LampSyncConditionalWrite.token(for: revision)
            case .write(.unconditional): "write:unconditional"
            case .importAgain: "importAgain"
            case .notTheMacs: "notTheMacs"
            }
            return name == f[4]
        }
    }

    /// A real folder with the Mac's seal, the phone's settings folder and a
    /// module file, as asked. The caller removes it.
    private func folder(mac: Bool, phone: Bool, content: Bool) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-earlier-library-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Notes"), withIntermediateDirectories: true
        )
        if mac {
            try Data("{}".utf8).write(to: root.appendingPathComponent(LampSyncFolderPublisher.snapshotPath))
        }
        if phone {
            let settings = root.appendingPathComponent(LampSyncLayout.userSettingsPath)
            try FileManager.default.createDirectory(
                at: settings.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data("settings".utf8).write(to: settings)
        }
        if content {
            try Data("notes".utf8).write(to: root.appendingPathComponent("Notes/notes.lamp"))
        }
        return root
    }

    /// What `read` makes of a real folder holding a bundle, an earlier
    /// sync's marker and a module file, as asked.
    private func readFolder(bundle: Bool, marker: Bool, content: Bool) async throws -> String {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-bundle-read-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Notes"), withIntermediateDirectories: true
        )
        if bundle {
            try LampSyncSettingsBundle().encoded().write(to: root.appendingPathComponent(LampSyncSettingsStore.path))
        }
        if marker {
            try Data("{}".utf8).write(to: root.appendingPathComponent(LampSyncFolderPublisher.snapshotPath))
        }
        if content {
            try Data("notes".utf8).write(to: root.appendingPathComponent("Notes/notes.lamp"))
        }
        do {
            return try await LampSyncSettingsStore.read(from: LampSyncDirectoryStore(root: root)) == nil
                ? "fresh" : "bundle"
        } catch LampSyncSettingsStore.StoreError.notMigrated(nil) {
            return "notMigrated"
        }
    }

    @Test func settingsWrite() throws {
        try conform("settingsWrite") { f in
            let write = LampSyncSettingsStore.write(
                current: f[0] == "true", versions: f[1] == "true", merges: f[2] == "true", changed: f[3] == "true"
            )
            return "\(write)" == f[4]
        }
    }

    @Test func copiesStep() throws {
        try conform("copiesStep") { f in
            let step = LampSyncLibraryPass.copiesStep(
                versions: f[0] == "true", inPass: f[1] == "true", client: f[2] == "true", began: f[3] == "true"
            )
            return "\(step)" == f[4]
        }
    }

    @Test func copyMerge() throws {
        try conform("copyMerge") { f in
            let merge = LampSyncLibraryPass.copyMerge(
                client: f[0] == "true", settingsDiffer: f[1] == "true", unreadableLedger: f[2] == "true",
                twoSpellings: f[3] == "true"
            )
            return "\(merge)" == f[4]
        }
    }

    /// Through the three-way merge: a local edit over the field the device
    /// last agreed on, or over nothing.
    @Test func preferenceStamp() throws {
        let key = "plans.reminder.hour"
        try conform("preferenceStamp") { f in
            let base = f[1] == "-" ? nil : LampSharedPreferenceLedger(fields: [
                key: .init(value: .integer(1), modifiedAt: Int64(f[1]))
            ])
            let merge = try LampSharedPreferenceLedger.merge(
                local: [key: .integer(2)], base: base, remote: base, now: Int64(f[0])!
            )
            return merge.publishable.fields[key]?.modifiedAt == Int64(f[2])
        }
    }

    /// Through `merge(version:)` on real bundles: a manifest entry, a shared
    /// preference field, and the app's own settings.
    @Test func versionMerge() throws {
        let path = "Notes/notes.lamp"
        let key = "reader.fontSize"
        func revision(_ n: String) -> String { "00000000-0000-0000-0000-" + String(repeating: "0", count: 12 - n.count) + n }
        func copy(_ stamp: String, _ entry: String, _ own: String) -> LampSyncSettingsBundle {
            let parts = stamp.split(separator: ":").map(String.init)
            let field = LampSharedPreferenceLedger.Field(
                value: .number(Double((Int(parts[0]) ?? 0) * 10 + Int(parts[1])!)),
                revision: revision(parts[1]), modifiedAt: Int64(parts[0])
            )
            return LampSyncSettingsBundle(
                userSettings: Data(own.utf8),
                preferences: LampSharedPreferenceLedger(fields: [key: field]),
                manifest: manifest(holding: entry, at: path)
            )
        }
        try conform("versionMerge") { f in
            var merged = copy(f[0], f[1], f[2])
            try merged.merge(version: copy(f[3], f[4], f[5]))
            let field = try #require(merged.preferences.fields[key])
            let stamp = "\(field.modifiedAt.map(String.init) ?? "-"):\(Int(field.revision.suffix(12))!)"
            return stamp == f[6] && entryCode(merged.manifest.entry(at: path)) == f[7]
                && merged.userSettings == Data(f[8].utf8)
        }
    }

    @Test func directoryWritesAndDeletes() throws {
        func ask(_ f: [String], _ decide: (LampSyncWriteCondition, Bool, () throws -> String, Bool, Bool) throws
            -> LampSyncDirectoryStore.Outcome) throws -> Bool {
            let condition: LampSyncWriteCondition = switch f[0] {
            case "unconditional": .unconditional
            case "ifAbsent": .ifAbsent
            default: .ifRevision(quoted(String(f[0].dropFirst("ifRevision:".count))))
            }
            let outcome = try decide(
                condition, f[1] != "-", { LampSyncDirectoryStore.revision(forDigest: f[1]) },
                f[2] == "true", f[3] == "true"
            )
            return "\(outcome)" == f.last
        }
        try conform("directoryWrite") { f in
            try ask(f) {
                try LampSyncDirectoryStore.writeOutcome(
                    condition: $0, exists: $1, currentRevision: $2, placeholderVisible: $3, unresolved: $4,
                    withdrawn: f[4] == "true"
                )
            }
        }
        try conform("directoryDelete") { f in
            try ask(f) {
                try LampSyncDirectoryStore.deleteOutcome(
                    condition: $0, exists: $1, currentRevision: $2, placeholderVisible: $3, unresolved: $4
                )
            }
        }
        try conform("directoryResolve") { f in
            let outcome = LampSyncDirectoryStore.resolveOutcome(
                kept: quoted(f[0]), exists: f[1] != "-",
                currentRevision: { LampSyncDirectoryStore.revision(forDigest: f[1]) },
                placeholderVisible: f[2] == "true", withdrawn: f[3] == "true"
            )
            return "\(outcome)" == f.last
        }
    }

    @Test func otherCopiesOfAFile() throws {
        func revision(_ n: String) -> String {
            LampSyncDirectoryStore.revision(forDigest: String(repeating: n, count: 64))
        }
        func optional(_ field: String) -> String? { field == "-" ? nil : revision(field) }
        try conform("settleStep") { f in
            let step = LampSyncFileCopies.step(
                tookInEverything: f[0] == "true", holdsMore: f[1] == "true", answered: f[2] == "true"
            )
            return "\(step)" == f[3]
        }
        try conform("settleTakes") { f in
            LampSyncFileCopies.takes(
                revision(f[0]), current: revision(f[1]), deleted: optional(f[2]), named: optional(f[3])
            ) == (f[4] == "true")
        }
        try conform("isTheDeletedCopy") { f in
            LampSyncFileCopies.isTheDeleted(revision(f[0]), deleted: optional(f[1]), named: optional(f[2])) == (f[3] == "true")
        }
        // A server's revision isn't a digest, and no folder could show it.
        try conform("besideMayBeTheNamed") { f in
            let isDigest = f[2] == "true"
            return LampSyncFileCopies.mayBeTheNamed(
                listed: isDigest ? optional(f[0]) : f[0] == "-" ? nil : quoted(f[0]),
                named: isDigest ? revision(f[1]) : quoted(f[1]), isHeldHere: f[3] == "true"
            ) == (f[4] == "true")
        }
        try conform("settleReplaces") { f in
            let read = f[2] == "-" ? [] : f[2].split(separator: "+").map { revision(String($0)) }
            return LampSyncFileCopies.replaces(
                named: optional(f[0]), current: optional(f[1]), read: Set(read), had: f[3] == "true"
            ) == optional(f[4])
        }
    }

    // MARK: - Helpers

    /// A model file version, "tick:bytes".
    private func version(_ field: String) -> (tick: Int, bytes: Int) {
        let parts = field.split(separator: ":").compactMap { Int($0) }
        return (parts[0], parts[1])
    }

    /// Asks `answer` every case of `rule`, recording each disagreement.
    private func conform(
        _ rule: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ answer: ([String]) throws -> Bool
    ) throws {
        try #require(SyncModel.run.problem == nil, sourceLocation: sourceLocation)
        let cases = SyncModel.cases(rule)
        #expect(!cases.isEmpty, "The model printed no \(rule) table", sourceLocation: sourceLocation)
        for fields in cases {
            if try !answer(fields) {
                Issue.record(
                    "Swift disagrees with the model: \(rule) \(fields.joined(separator: " "))",
                    sourceLocation: sourceLocation
                )
            }
        }
    }

    private func name(_ decision: LampSyncMergeDecision) -> String {
        switch decision {
        case .local: "local"
        case .incoming: "incoming"
        case .conflict: "conflict"
        }
    }

    private func quoted(_ tag: String) -> String { "\"\(tag)\"" }

    private static func digests(_ field: String) -> [String] {
        field == "-" ? [] : field.split(separator: "+").map { "digest-\($0)" }
    }

    /// The model's revision spellings: q quoted, b bare, w weak.
    private func spelled(_ field: String) -> String? {
        guard field != "-", let form = field.first else { return nil }
        let tag = String(field.dropFirst())
        return switch form {
        case "q": quoted(tag)
        case "w": "W/" + quoted(tag)
        default: tag
        }
    }
}

/// A server whose writes and reads are scripted per test: a write may be
/// accepted (with or without a revision), refused on its precondition, or
/// fail outright; reads may be answered from a queue to stand for a server
/// still settling a write. The third scripted read is never reached by a
/// rule that asks twice.
private final class ScriptedRemoteStore: LampSyncRemoteStore, @unchecked Sendable {
    enum WriteOutcome { case accept(String?), refuse, fail }
    enum ListOutcome { case fail, missing, entries([LampSyncRemoteEntry]) }

    var files: [String: LampSyncRemoteFile] = [:]
    var writeOutcomes: [String: WriteOutcome] = [:]
    /// Outcomes for successive writes to any path, ahead of `writeOutcomes`.
    var writeOutcomeSequence: [WriteOutcome] = []
    var scriptedReads: [LampSyncRemoteFile?]?
    var listOutcome = ListOutcome.missing
    private(set) var readCount = 0
    private(set) var writeLog: [String] = []

    func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
        switch listOutcome {
        case .fail: throw URLError(.notConnectedToInternet)
        case .missing: return nil
        case .entries(let entries): return entries
        }
    }

    func read(path: String) async throws -> LampSyncRemoteFile? {
        readCount += 1
        if var queue = scriptedReads {
            let next = queue.isEmpty ? nil : queue.removeFirst()
            scriptedReads = queue
            return next
        }
        return files[path]
    }

    func revision(path: String) async throws -> String? { files[path]?.revision }

    func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
        writeLog.append(path)
        let outcome = writeOutcomeSequence.isEmpty ? writeOutcomes[path] : writeOutcomeSequence.removeFirst()
        switch outcome ?? .accept("\"w\"") {
        case .accept(let revision):
            files[path] = LampSyncRemoteFile(data: data, revision: revision)
            return revision
        case .refuse:
            throw LampSyncConditionalWrite.WriteError.conflict
        case .fail:
            throw URLError(.notConnectedToInternet)
        }
    }
}

/// One listed folder holding one file, which counts the revisions it is asked for.
private final class ListingStore: LampSyncRemoteStore, @unchecked Sendable {
    var items: [LampSyncRemoteEntry] = []
    var stored: String?
    private(set) var asked = false

    func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
        directory == "Notes/" ? items : nil
    }

    func read(path: String) async throws -> LampSyncRemoteFile? { nil }

    func revision(path: String) async throws -> String? {
        asked = true
        return stored
    }

    func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? { nil }
}

/// A server reduced to what the archive index reads: files by path.
private final class InMemoryRemoteStore: LampSyncRemoteStore, @unchecked Sendable {
    var files: [String: Data] = [:]

    func list(directory: String) async throws -> [LampSyncRemoteEntry]? { nil }

    func read(path: String) async throws -> LampSyncRemoteFile? {
        files[path].map { LampSyncRemoteFile(data: $0, revision: "\"r\"") }
    }

    func revision(path: String) async throws -> String? {
        files[path] == nil ? nil : "\"r\""
    }

    func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
        files[path] = data
        return "\"r\""
    }
}

/// One timeline for a pass: the store's requests and the library's calls,
/// in the order they happened.
private final class PassLog: @unchecked Sendable {
    var events: [String] = []

    /// The steps the events amount to, in the model's names.
    func steps() -> String {
        var steps: [String] = []
        var claimed = false
        for event in events {
            let parts = event.split(separator: " ", maxSplits: 1).map(String.init)
            let path = parts.count > 1 ? parts[1] : ""
            let step: String? = switch parts[0] {
            case "read" where path == LampSyncSettingsStore.path && !claimed: "claim"
            case "receive": "receive"
            case "gather": "gather"
            case "install": "download"
            case "reconcile": "merge"
            case "finish": "finishInstalling"
            case "holdBack": "holdBack"
            case "write" where path == LampSyncSettingsStore.path: "writeBundle"
            case "write": (LampSyncFolderLayout.kind(of: path)?.isMedia ?? false) ? "uploadMedia" : "uploadModule"
            case "deleteLocally": "deleteLocally"
            case "delete": "reap"
            default: nil
            }
            if step == "claim" { claimed = true }
            if let step, step == "holdBack" || steps.last != step { steps.append(step) }
        }
        return steps.joined(separator: ",")
    }
}

/// A WebDAV server with strong revisions that logs each request to the pass's
/// timeline.
private final class PassOrderStore: LampSyncRemoteStore, @unchecked Sendable {
    let log: PassLog
    var bodies: [String: Data] = [:]
    var revisions: [String: String] = [:]
    private var counter = 0

    init(log: PassLog) { self.log = log }

    func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        let entries = bodies.keys.filter { $0.hasPrefix(prefix) }.sorted().map { path in
            LampSyncRemoteEntry(
                path: path, name: String(path.dropFirst(prefix.count)), isDirectory: false,
                revision: revisions[path], modifiedAt: nil, size: nil
            )
        }
        return entries.isEmpty ? nil : entries
    }

    func read(path: String) async throws -> LampSyncRemoteFile? {
        log.events.append("read \(path)")
        return bodies[path].map { LampSyncRemoteFile(data: $0, revision: revisions[path]) }
    }

    func revision(path: String) async throws -> String? { revisions[path] }

    func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
        switch condition {
        case .ifAbsent where bodies[path] != nil:
            throw LampSyncConditionalWrite.WriteError.conflict
        case .ifRevision(let expected) where revisions[path] != expected:
            throw LampSyncConditionalWrite.WriteError.conflict
        default:
            break
        }
        log.events.append("write \(path)")
        counter += 1
        bodies[path] = data
        revisions[path] = "\"w\(counter)\""
        return revisions[path]
    }

    func delete(path: String, condition: LampSyncWriteCondition) async throws {
        log.events.append("delete \(path)")
        bodies[path] = nil
        revisions[path] = nil
    }
}

/// A library that logs each call to the pass's timeline. A merge publishes
/// the file `merged`.
private final class PassOrderLibrary: LampSyncPassLibrary, @unchecked Sendable {
    let log: PassLog
    let merged: URL

    init(log: PassLog, merged: URL) {
        self.log = log
        self.merged = merged
    }

    func install(_ path: String, from url: URL) async throws -> String? {
        log.events.append("install \(path)")
        return nil
    }

    func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
        log.events.append("reconcile")
        return downloaded.mapValues { _ in merged }
    }

    func deleteLocally(_ path: String) async throws { log.events.append("deleteLocally \(path)") }

    func finishInstalling() async throws { log.events.append("finish") }

    func heldBack(from publishing: Set<String>) async throws -> Set<String> {
        log.events.append("holdBack")
        return []
    }
}

