import Foundation
import GRDB
import LampModuleKit
@testable import LampCore
import Testing

@MainActor
struct LampHighlightSetFoldTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private let module = "kjv-highlights"
    private let path = "Highlights/kjv-highlights.lamp"
    private let verse = 1_001_001
    private let early: Int64 = 3_000_000_000_000

    @discardableResult
    private func mark(_ client: Client, _ id: String?, _ offset: Int = 0, color: String? = nil,
                      style: LampHighlightStyle = .highlight, translation: String = "KJVs") async throws -> LampVerseHighlightKey {
        try await client.library.saveVerseHighlight(
            translationID: translation, reference: verse, startOffset: offset, endOffset: offset + 1,
            style: style, color: color, setID: id
        ).key
    }

    private func marks(_ client: Client) async throws -> [LampVerseHighlightKey] {
        try await client.library.verseHighlights(translationID: "KJVs", reference: verse).map(\.key)
    }

    private func theme(_ client: Client, _ id: String, _ name: String, color: String = "123456") async throws {
        try await client.library.saveHighlightTheme(.init(
            setID: id, color: color, style: .highlight, name: name, description: name + " theme"
        ))
    }

    private func name(_ client: Client, _ id: String, _ name: String, at time: Int64) async throws {
        try await LampLibrary.$fixedMilliseconds.withValue(time) {
            _ = try await client.library.saveHighlightSet(.init(
                id: id, name: name, description: name + " set", translationID: "KJVs",
                created: Date(timeIntervalSince1970: Double(time / 1000))
            ))
        }
    }

    @Test func aFoldKeepsEveryMarkOfBothSets() async throws {
        let c = try Client()
        defer { c.remove() }
        let kept = try await mark(c, "a")
        try await mark(c, "b")
        try await mark(c, "b", color: "112233")
        try await mark(c, "b", color: "112233")
        try await mark(c, "b", style: .underlineSolid)
        try await theme(c, "b", "Theme")
        try await c.library.recordHighlightSetModuleID(module, forSet: "b")
        let fold = try #require(try await c.library.foldHighlightSet("b", into: "a"))
        #expect(fold.moved == 2 && fold.joined == 2)
        let rows = try await marks(c)
        #expect(rows.count == 3)
        #expect(Set(rows) == [kept,
            .init(setID: "a", reference: verse, startOffset: 0, endOffset: 1, color: "112233"),
            .init(setID: "a", reference: verse, startOffset: 0, endOffset: 1, style: .underlineSolid)])
        #expect(try await c.library.highlightSets().map(\.moduleID) == [module])
        let ledger = try await c.library.personalDeletionLedger()
        #expect(!ledger.hasDeletions)
        #expect(ledger.entry(.highlightSet, "b") == nil)
        #expect(ledger.entries(of: .highlight).count == 3)
        #expect(rows.allSatisfy { ledger.entry(.highlight, $0.ledgerKey)?.presentSince != nil })
        #expect(ledger.entries(of: .highlightTheme).count == 1)
        #expect(ledger.entries(of: .highlightTheme).keys.allSatisfy { $0.hasPrefix("a\u{1F}") })
    }

    @Test func theLaterNameAndThemeWinAFold() async throws {
        for delta: Int64 in [-1000, 0, 1000] {
            let c = try Client()
            defer { c.remove() }
            try await name(c, "a", "Held", at: early)
            try await name(c, "b", "Other", at: early + delta)
            try await c.library.recordHighlightSetModuleID("held", forSet: "a")
            try await c.library.recordHighlightSetModuleID("other", forSet: "b")
            try await theme(c, "a", "Held")
            try await theme(c, "b", "Other")
            try await theme(c, "b", "Unique", color: "654321")
            _ = try await c.library.foldHighlightSet("b", into: "a")
            let set = try #require(try await c.library.highlightSets().first)
            let expected = delta > 0 ? "Other" : "Held"
            #expect(set.name == expected && set.description == expected + " set")
            #expect(set.moduleID == "held")
            #expect(set.created.timeIntervalSince1970 == Double(min(early, early + delta) / 1000))
            #expect(set.lastModified.timeIntervalSince1970 == Double(max(early, early + delta) / 1000))
            let themes = try await c.library.highlightThemes(setID: "a")
            #expect(themes.map(\.name) == [expected, "Unique"])
            #expect(themes.first?.description == expected + " theme")
        }
    }

    @Test func aMarkRemovedFromTheFoldedSetStaysRemoved() async throws {
        let c = try Client()
        defer { c.remove() }
        let key = try await mark(c, "a")
        let other = try await mark(c, "b")
        for id in ["a", "b"] { try await theme(c, id, id) }
        try await LampLibrary.$fixedMilliseconds.withValue(early) {
            _ = try await c.library.deleteVerseHighlight(key: other)
            try await c.library.deleteHighlightTheme(setID: "b", color: "123456", style: .highlight)
        }
        _ = try await c.library.foldHighlightSet("b", into: "a")
        #expect(try await marks(c).isEmpty)
        #expect(try await c.library.highlightThemes(setID: "a").isEmpty)
        let ledger = try await c.library.personalDeletionLedger()
        #expect(ledger.entry(.highlight, key.ledgerKey)?.deletedAt == early)
        #expect(ledger.entry(.highlight, other.ledgerKey) == nil)
    }

    @Test func aMarkMadeAfterItsTwinsRemovalIsKept() async throws {
        let c = try Client()
        defer { c.remove() }
        let key = try await mark(c, "a")
        try await LampLibrary.$fixedMilliseconds.withValue(early) {
            _ = try await c.library.deleteVerseHighlight(key: key)
        }
        try await LampLibrary.$fixedMilliseconds.withValue(early + 1) { _ = try await mark(c, "b") }
        _ = try await c.library.foldHighlightSet("b", into: "a")
        try await c.library.applyPersonalDeletionLedger()
        #expect(try await marks(c) == [key])
        let ledger = try await c.library.personalDeletionLedger()
        #expect(ledger.entry(.highlight, key.ledgerKey) == .init(presentSince: early + 1, deletedAt: early))
    }

    @Test func aDeletionOfTheFoldedSetItselfIsNotCarried() async throws {
        let c = try Client()
        defer { c.remove() }
        let kept = try await mark(c, "a")
        try await mark(c, "b")
        for id in ["a", "b"] { try await theme(c, id, id) }
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early) { try await c.library.deleteHighlightSet(id: "b") }
        try await name(c, "b", "Recreated", at: early + 1000)
        _ = try await c.library.foldHighlightSet("b", into: "a")
        let ledger = try await c.library.personalDeletionLedger()
        #expect(ledger.entry(.highlightSet, "a")?.deletedAt == nil)
        #expect(ledger.entry(.highlight, kept.ledgerKey)?.deletedAt == nil)
        #expect(try await marks(c) == [kept])
        #expect(try await c.library.highlightThemes(setID: "a").map(\.name) == ["a"])
    }

    @discardableResult
    private func recreate(_ c: Client, _ id: String = "a", offset: Int = 0) async throws -> LampVerseHighlightKey {
        let key = try await LampLibrary.$fixedMilliseconds.withValue(early - 1000) {
            try await mark(c, id, offset)
        }
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await c.library.deleteHighlightSet(id: id)
        }
        try await name(c, id, "Recreated", at: early + 1000)
        return key
    }

    @Test func aMarkOfTheFoldedSetOutlivesTheSurvivorsEarlierSetDeletion() async throws {
        let c = try Client()
        defer { c.remove() }
        let later = try await mark(c, "a", 1)
        try await theme(c, "a", "Old")
        let key = try await recreate(c)
        let old = try await c.library.personalDeletionLedger()
        try await mark(c, "b")
        try await theme(c, "b", "Kept")
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early + 10) { try await mark(c, "b", 1) }
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early + 2000) {
            try await c.library.foldHighlightSet("b", into: "a")
        }
        let expected = LampPersonalDeletionLedger.Entry(presentSince: early + 1, deletedAt: early)
        for mergeAgain in [false, true] {
            if mergeAgain {
                try await c.library.mergePersonalDeletionLedger(old)
                try await c.library.applyPersonalDeletionLedger()
            }
            #expect(try await marks(c) == [key, later])
            #expect(try await c.library.highlightThemes(setID: "a").map(\.name) == ["Kept"])
            let ledger = try await c.library.personalDeletionLedger()
            #expect(ledger.entry(.highlight, key.ledgerKey) == expected)
            #expect(ledger.entry(.highlight, later.ledgerKey)?.presentSince == early + 10)
            #expect(Array(ledger.entries(of: .highlightTheme).values) == [expected])
            #expect(ledger.entry(.highlightSet, "a") == old.entry(.highlightSet, "a"))
        }
    }

    @Test func aMarkRemovedFromTheFoldedSetStaysRemovedUnderARecreatedSurvivor() async throws {
        let c = try Client()
        defer { c.remove() }
        let key = try await recreate(c)
        let other = try await mark(c, "b")
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early - 1) {
            try await c.library.deleteVerseHighlight(key: other)
        }
        _ = try await c.library.foldHighlightSet("b", into: "a")
        #expect(try await marks(c).isEmpty)
        #expect(try await c.library.personalDeletionLedger().isDeleted(.highlight, key.ledgerKey, itemModified: nil))
    }

    @Test func aPresenceRowWithoutAMarkRaisesNothing() async throws {
        let c = try Client()
        defer { c.remove() }
        let key = try await recreate(c)
        try await name(c, "b", "Empty", at: early)
        var remote = LampPersonalDeletionLedger()
        let missing = LampVerseHighlightKey(setID: "b", reference: verse, startOffset: 0, endOffset: 1)
        remote.recordPresence(.highlight, missing.ledgerKey, at: early - 1)
        try await c.library.mergePersonalDeletionLedger(remote)
        _ = try await c.library.foldHighlightSet("b", into: "a")
        let entry = try await c.library.personalDeletionLedger().entry(.highlight, key.ledgerKey)
        #expect(entry == .init(presentSince: early - 1, deletedAt: early))
        #expect(try await marks(c).isEmpty)
    }

    @Test func aRemovalFromTheSurvivorAfterItsSetDeletionStillReachesTheFoldedMark() async throws {
        let c = try Client()
        defer { c.remove() }
        let key = try await recreate(c)
        try await mark(c, "b")
        // A second removal arrives without the save it removed. Even
        // raising just to the set's time plus one would change this entry.
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early - 10) {
            try await mark(c, "b", 1)
        }
        let missing = LampVerseHighlightKey(setID: "a", reference: verse, startOffset: 1, endOffset: 2)
        var removed = LampPersonalDeletionLedger()
        removed.recordDeletion(.highlight, missing.ledgerKey, at: early + 5)
        try await c.library.mergePersonalDeletionLedger(removed)
        try await LampLibrary.$fixedMilliseconds.withValue(early + 2) {
            try await mark(c, "a")
            _ = try await c.library.deleteVerseHighlight(key: key)
        }
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early + 2000) {
            try await c.library.foldHighlightSet("b", into: "a")
        }
        #expect(try await marks(c).isEmpty)
        let entry = try await c.library.personalDeletionLedger().entry(.highlight, key.ledgerKey)
        #expect(entry == .init(presentSince: early + 2, deletedAt: early + 3))
        let second = try await c.library.personalDeletionLedger().entry(.highlight, missing.ledgerKey)
        #expect(second == .init(presentSince: early - 10, deletedAt: early + 5))
    }

    @Test func aRemovalAfterTheFoldSurvivesARefold() async throws {
        let c = try Client()
        defer { c.remove() }
        // A child deletion can precede the parent's by several milliseconds.
        let key = try await mark(c, "a")
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early - 10) {
            try await c.library.deleteVerseHighlight(key: key)
        }
        try await recreate(c, offset: 1)
        try await mark(c, "b")
        _ = try await c.library.foldHighlightSet("b", into: "a")
        #expect(try await marks(c) == [key])
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early - 100) {
            try await c.library.deleteVerseHighlight(key: key)
        }
        // A different writer still knows only the old set ID.
        try await LampLibrary(rootURL: c.library.rootURL).saveVerseHighlight(
            translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 1, setID: "b"
        )
        _ = try #require(try await c.library.foldHighlightSet("b", into: "a"))
        #expect(try await marks(c).isEmpty)
        let entry = try await c.library.personalDeletionLedger().entry(.highlight, key.ledgerKey)
        #expect(entry == .init(presentSince: early + 1, deletedAt: early + 2))
    }

    @Test func foldingAgainWritesNothing() async throws {
        let c = try Client()
        defer { c.remove() }
        try await recreate(c, offset: 1)
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early - 100) { try await mark(c, "a") }
        // Only the moved ledger knows this duplicate was removed and made again.
        let writer = LampLibrary(rootURL: c.library.rootURL)
        func fold(at time: Int64) async throws {
            try await LampLibrary.$fixedMilliseconds.withValue(early - 10) {
                let key = try await writer.saveVerseHighlight(
                    translationID: "KJVs", reference: verse, startOffset: 0, endOffset: 1, setID: "b"
                ).key
                _ = try await writer.deleteVerseHighlight(key: key)
                try await writer.saveVerseHighlight(inExistingSet: key)
            }
            _ = try await LampLibrary.$fixedMilliseconds.withValue(time) {
                try #require(try await c.library.foldHighlightSet("b", into: "a"))
            }
        }
        try await fold(at: early + 2000)
        let first = try await c.library.personalDeletionLedger()
        let duplicate = try #require(try await marks(c).first)
        #expect(first.entry(.highlight, duplicate.ledgerKey)?.presentSince == early + 1)
        let stamp = try await c.library.personalChangeStamp()
        try await fold(at: early + 3000)
        #expect(try await c.library.personalDeletionLedger() == first)
        #expect(try await c.library.personalChangeStamp() == stamp)
    }

    @Test func twoDevicesFoldingApartRecordTheSameTime() async throws {
        let a = try Client()
        let b = try Client()
        defer { a.remove(); b.remove() }
        func fold(_ c: Client, at time: Int64) async throws -> LampPersonalDeletionLedger.Entry? {
            let key = try await recreate(c)
            try await mark(c, "b")
            _ = try await LampLibrary.$fixedMilliseconds.withValue(time) {
                try await c.library.foldHighlightSet("b", into: "a")
            }
            return try await c.library.personalDeletionLedger().entry(.highlight, key.ledgerKey)
        }
        let first = try await fold(a, at: early + 2000)
        let second = try await fold(b, at: early + 3000)
        #expect(first == second)
        #expect(first == .init(presentSince: early + 1, deletedAt: early))
    }

    @Test func aFoldRefusesAnotherTranslationAndSpellingTwins() async throws {
        let c = try Client()
        defer { c.remove() }
        let a = "Caf\u{e9}", b = "Cafe\u{301}"
        #expect(LampSyncHighlightModules.foldSurvivor(a, b, fileSet: b) == nil)
        try await mark(c, a)
        try await mark(c, b)
        try await mark(c, "different", translation: "Other")
        try await mark(c, "x")
        for id in [a, b, "different", "x\u{0}tail", "missing"] {
            #expect(try await c.library.foldHighlightSet(id, into: a) == nil)
        }
        let side = LampSyncLibrarySide(library: c.library, workspace: c.root) { _ in Data() }
        try await mark(c, "y")
        let names = [LampExactID("y"): a, LampExactID("x"): b]
        #expect(try await side.foldHighlightSetsSharingAName(names, onServer: [:]).isEmpty)
        #expect(try await c.library.highlightSets().count == 5)
    }

    @Test func aFoldCarriesTheLaterSaveTime() async throws {
        let c = try Client()
        defer { c.remove() }
        try await mark(c, "a")
        try await mark(c, "b", 1)
        try await name(c, "a", "First", at: early)
        try await name(c, "b", "Second", at: early + 2)
        _ = try await c.library.foldHighlightSet("b", into: "a")
        var ledger = LampPersonalDeletionLedger()
        ledger.recordDeletion(.highlightSet, "a", at: early + 1)
        try await c.library.mergePersonalDeletionLedger(ledger)
        try await c.library.applyPersonalDeletionLedger()
        #expect(try await marks(c).count == 2)
        #expect(try await c.library.personalDeletionLedger().entry(.highlightSet, "a")?.presentSince == early + 2)
    }

    private func publish(_ c: Client, _ id: String, offset: Int = 0, translation: String = "KJVs") async throws {
        try await mark(c, id, offset, translation: translation)
        try await c.library.recordHighlightSetModuleID(module, forSet: id)
    }

    private func record(_ c: Client, _ ids: [String]) throws {
        var records = LampSyncFileRecords()
        for id in ids { records.setHighlightModuleID(module, forSet: id, in: c.source) }
        try records.save(toLibraryAt: c.library.rootURL)
    }

    private func check(_ c: Client, _ id: String, offsets: [Int]) async throws {
        #expect(try await c.library.highlightSets().map(\.id) == [id])
        let rows = try await marks(c)
        #expect(rows.map(\.startOffset) == offsets)
        #expect(rows.allSatisfy { LampExactID.same($0.setID, id) })
        #expect(c.lastOutcome?.failures == [])
    }

    private func serverLedger(_ c: Client) throws -> LampPersonalDeletionLedger {
        let bytes = try #require(c.store.body(at: LampSyncFolderLayout.bundlePath))
        return try #require(LampSyncBundleLedgers.personalDeletions(in: LampSyncSettingsBundle.decode(bytes)))
    }

    @Test func theOldDeletionArrivingFromTheOtherDeviceLeavesTheFoldedMark() async throws {
        let mac = try Client()
        let other = try Client(sharing: mac.store)
        defer { mac.remove(); other.remove() }
        try await mac.hasSyncedBefore()
        let key = try await mark(mac, "a")
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await mac.library.deleteHighlightSet(id: "a")
        }
        _ = try await mac.pass()
        _ = try await other.pass()
        let old = try await other.library.personalDeletionLedger()
        #expect(old.entry(.highlight, key.ledgerKey)?.deletedAt == early)
        try await name(mac, "a", "Recreated", at: early + 1000)
        try await mark(mac, "b")
        try record(mac, ["a", "b"])
        _ = try await mac.pass()
        #expect(mac.lastResult?.foldedHighlightSets.map(\.from) == ["b"])
        let expected = LampPersonalDeletionLedger.Entry(presentSince: early + 1, deletedAt: early)
        #expect(try serverLedger(mac).entry(.highlight, key.ledgerKey) == expected)

        // Make the other device contribute its ledger even though the only
        // set file is already up to date.
        try await other.library.deleteHighlightSet(id: "unrelated")
        _ = try await other.pass()
        #expect(try serverLedger(other).entry(.highlightSet, "unrelated")?.deletedAt != nil)
        _ = try await mac.pass()
        #expect(try serverLedger(mac).entry(.highlight, key.ledgerKey) == expected)
        // A redundant download of identical bytes can be reported as
        // already in step, so check the store as well as the outcome.
        let reads = mac.store.reads(of: path)
        for c in [mac, other] {
            try await check(c, "a", offsets: [0])
            try await c.expectQuietPass()
            #expect(c.store.reads(of: path) == reads)
            #expect(c.lastOutcome?.changedDuringPass == [])
            #expect(try await c.library.personalDeletionLedger().entry(.highlight, key.ledgerKey) == expected)
        }
    }

    @Test func aThirdDevicesOldMarksStayDeleted() async throws {
        let mac = try Client()
        let phone = try Client(sharing: mac.store)
        let third = try Client(sharing: mac.store)
        defer { mac.remove(); phone.remove(); third.remove() }
        for c in [mac, third] {
            try await c.hasSyncedBefore()
            try await mark(c, reader, 1)
            try await mark(c, reader)
            try record(c, [reader])
        }
        try await publish(phone, "b")
        _ = try await phone.pass()
        try await recreate(mac, reader)
        // The existing reader ID wins over the incoming phone ID.
        try await mac.library.recordHighlightSetModuleID(module, forSet: reader)
        _ = try await mac.pass()
        #expect(mac.lastResult?.foldedHighlightSets.map(\.from) == ["b"])
        _ = try await third.pass()
        try await check(third, reader, offsets: [0])
        // A first merge can rewrite the file. Read it without any ledger
        // that could hide a mark the third device sent back.
        let fresh = try Client()
        defer { fresh.remove() }
        let file = fresh.root.appendingPathComponent("server.lamp")
        try #require(third.store.body(at: path)).write(to: file)
        _ = try await side(fresh).install(path, from: file)
        #expect(try await marks(fresh).map(\.startOffset) == [0])
        _ = try await phone.pass()
        try await check(phone, reader, offsets: [0])
        for c in [mac, third, phone] { _ = try await c.pass() }
        for c in [mac, third, phone] {
            try await c.expectQuietPass()
            try await check(c, reader, offsets: [0])
        }
    }

    @Test func twoDevicesThatMadeASetUnderOneNameSettleOnOneSet() async throws {
        // The server's ordinary ID beats a smaller ID. A reader default
        // beats the file, so reconciliation must also export under a new ID.
        for useDefault in [false, true] {
            let a = try Client()
            let b = try Client(sharing: a.store)
            defer { a.remove(); b.remove() }
            try await publish(a, "z")
            let local = try await mark(b, useDefault ? nil : "a", 1).setID
            try await mark(b, local, color: "123456")
            try await mark(b, local, style: .underlineSolid)
            try await b.library.recordHighlightSetModuleID(module, forSet: local)
            let winner = useDefault ? local : "z"
            _ = try await a.pass()
            _ = try await b.pass()
            #expect(b.lastResult?.foldedHighlightSets.map(\.into) == [winner])
            #expect(b.lastOutcome?.uploaded.contains(path) == true)
            let body = try #require(a.store.body(at: path))
            #expect(try LampWebDAVPersonalArchiveAdapter.highlightSetID(in: body) == winner)
            let bytes = try #require(a.store.body(at: LampSyncFolderLayout.bundlePath))
            let bundle = try LampSyncSettingsBundle.decode(bytes)
            let ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
            let union = try await marks(b)
            #expect(union.allSatisfy { ledger.entry(.highlight, $0.ledgerKey)?.presentSince != nil })
            _ = try await a.pass()
            for c in [a, b] {
                try await check(c, winner, offsets: [0, 0, 0, 1])
                #expect(Set(try await marks(c)) == Set(union))
            }
            let revision = try await a.store.revision(path: path)
            for _ in 1...2 {
                for c in [a, b] {
                    try await c.expectQuietPass()
                    #expect(c.lastResult?.foldedHighlightSets.isEmpty == true)
                    #expect(c.lastOutcome?.changedDuringPass.isEmpty == true)
                    #expect(try await c.store.revision(path: path) == revision)
                }
            }
            #expect(a.store.paths.filter { $0.hasPrefix("Highlights/") } == [path])
        }
    }

    @Test func theNewcomersLaterRenameReachesTheOtherDevice() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "server")
        try await name(a, "server", "First", at: early)
        _ = try await a.pass()
        try await publish(b, "local", offset: 1)
        try await name(b, "local", "Renamed", at: early + 1000)
        _ = try await b.pass()
        _ = try await a.pass()
        #expect(try await a.library.highlightSets().map(\.name) == ["Renamed"])
    }

    @Test func existingSetsRecordedUnderOneNameFoldOnTheNextPass() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "z")
        _ = try await a.pass()
        try await mark(b, "a", 1)
        try await mark(b, "z", 2)
        try record(b, ["a", "z"])
        // An install can mask a missed migration. Inspect the sets before
        // the file plan has had a chance to download anything.
        _ = try await b.pass(whileGathering: {
            let gathered = try? await b.library.highlightSets()
            #expect(gathered?.map(\.id) == ["z"])
        })
        #expect(b.lastResult?.foldedHighlightSets.map(\.from) == ["a"])
        try await check(b, "z", offsets: [0, 1, 2])
        _ = try await a.pass()
        try await check(a, "z", offsets: [0, 1, 2])
    }

    @Test func withNoFileAtThePathTheSmallerIDSurvives() async throws {
        for other in ["z", nil] {
            let c = try Client()
            defer { c.remove() }
            let id = try await mark(c, other).setID
            try await mark(c, "a", 1)
            try record(c, [id, "a"])
            _ = try await c.pass()
            try await check(c, other == nil ? id : "a", offsets: [0, 1])
        }
    }

    @Test func aThirdDeviceStillHoldingTheFoldedSetFoldsWhenItMeetsTheFile() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        let c = try Client(sharing: a.store)
        defer { a.remove(); b.remove(); c.remove() }
        try await publish(a, "server")
        try await publish(b, "other", offset: 1)
        try await publish(c, "other", offset: 2)
        try record(c, ["other"])
        _ = try await a.pass()
        _ = try await b.pass()
        _ = try await b.pass()
        _ = try await c.pass()
        try await check(c, "server", offsets: [0, 1, 2])
        _ = try await a.pass()
        try await check(a, "server", offsets: [0, 1, 2])
    }

    @Test func aSetDeletedElsewhereIsSweptBeforeTheFold() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await mark(b, "a")
        try await mark(b, "b", 1)
        try record(b, ["a", "b"])
        for c in [a, b] { try await c.hasSyncedBefore() }
        try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await a.library.deleteHighlightSet(id: "b")
        }
        _ = try await a.pass()
        _ = try await b.pass()
        #expect(b.lastResult?.foldedHighlightSets.isEmpty == true)
        try await check(b, "a", offsets: [0])
    }

    @Test func anEditToTheFoldedSetDuringThePassIsNotRecordedAsSent() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "server")
        try await publish(b, "local", offset: 1)
        _ = try await a.pass()
        let library = b.library
        b.store.beforeDownload(path) {
            try await library.saveVerseHighlight(
                translationID: "KJVs", reference: 1_001_001, startOffset: 2, endOffset: 3, setID: "local"
            )
        }
        _ = try await b.pass()
        try await check(b, "server", offsets: [0, 1, 2])
        #expect(b.lastOutcome?.uploaded.contains(path) == false)
        #expect(b.lastOutcome?.changedDuringPass == [path])
        _ = try await b.pass()
        #expect(b.lastOutcome?.uploaded.contains(path) == true)
        _ = try await a.pass()
        try await check(a, "server", offsets: [0, 1, 2])
    }

    @Test func aStoredNameTheServersFileHoldsForTheSameTranslationStands() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "server")
        _ = try await a.pass()
        try await publish(b, "local", offset: 1, translation: "KJV")
        _ = try await b.pass()
        let names = LampSyncFileRecords.load(fromLibraryAt: b.library.rootURL).highlightModuleIDs(in: b.source)
        #expect(names == ["server": module])
        try await check(b, "server", offsets: [0, 1])
    }

    @Test func anAmbiguousHighlightModuleStillImportsItsFile() async throws {
        let publisher = try Client()
        let c = try Client()
        defer { publisher.remove(); c.remove() }
        try await publish(publisher, "file", offset: 2)
        _ = try await publisher.pass()
        let url = c.root.appendingPathComponent("received.lamp")
        try #require(publisher.store.body(at: path)).write(to: url)
        let first = "Caf\u{e9}", second = "Cafe\u{301}"
        try await mark(c, first)
        try await mark(c, second, 1)
        let learned = LampSyncLibrarySide.Learned()
        let expected = path
        try await confirmation { warned in
            let installer = LampSyncLibrarySide(
                library: c.library, workspace: c.root, learned: learned,
                highlightSetIDsByModule: [LampExactID(module): first],
                log: { level, message, path in
                    if level == .warning, message.contains("ambiguous"), path == expected { warned() }
                }
            ) { _ in Data() }
            _ = try await installer.install(path, from: url)
        }
        #expect(learned.foldedHighlightSets.isEmpty)
        #expect(learned.deferredMerges == [path])
        #expect(try await marks(c).map { LampExactID($0.setID) } == [first, second, "file"].map(LampExactID.init))
    }

    @Test func aRecordedAliasCannotClaimTheDiscoveredFilesExactName() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "server")
        _ = try await a.pass()
        var records = LampSyncFileRecords()
        records.setHighlightModuleID("KJV-highlights", forSet: "server", in: b.source)
        try records.save(toLibraryAt: b.library.rootURL)
        try await publish(b, "local", offset: 1)
        _ = try await b.pass()
        let names = LampSyncFileRecords.load(fromLibraryAt: b.library.rootURL).highlightModuleIDs(in: b.source)
        #expect(names["local"] == "local-highlights")
        #expect(b.store.paths.contains("Highlights/local-highlights.lamp"))
        #expect(b.lastResult?.foldedHighlightSets.isEmpty == true)
        #expect(try await marks(b).map(\.startOffset) == [0, 1])
        #expect(b.lastOutcome?.failures == [])
    }

    @Test func aMissingSetsOldClaimDoesNotBlockTheStoredName() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "server")
        _ = try await a.pass()
        try record(b, ["gone"])
        try await publish(b, "local", offset: 1)
        _ = try await b.pass()
        try await check(b, "server", offsets: [0, 1])
        #expect(b.lastResult?.foldedHighlightSets.map(\.from) == ["local"])
        #expect(!b.store.paths.contains("Highlights/local-highlights.lamp"))
        try await b.expectQuietPass()
    }

    @Test func aStoredNameTheServersFileHoldsForAnotherTranslationIsNamedApart() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await publish(a, "server")
        _ = try await a.pass()
        try await publish(b, "local", translation: "Other")
        _ = try await b.pass()
        let names = LampSyncFileRecords.load(fromLibraryAt: b.library.rootURL).highlightModuleIDs(in: b.source)
        #expect(names == ["server": module, "local": "local-highlights"])
        #expect(b.store.paths.contains("Highlights/local-highlights.lamp"))
        #expect(try await b.library.highlightSets().count == 2)
    }

    private let reader = "personal-highlights:KJVs"
    private let readerPath = "Highlights/personal-highlights-kjvs-highlights.lamp"
    private let automatic = "My KJV Highlights"

    private func phoneSet(_ c: Client, translation: String = "KJV") async throws {
        try await c.library.saveHighlightSet(.init(id: "phone", name: automatic, translationID: translation))
        try await c.library.recordHighlightSetModuleID(module, forSet: "phone")
        try await mark(c, "phone", 1, translation: translation)
    }

    private func side(_ c: Client) -> LampSyncLibrarySide {
        LampSyncLibrarySide(library: c.library, workspace: c.root) { _ in Data() }
    }

    @Test func aSuffixedRenamedOrMintedSetIsNotAPhoneDefault() async throws {
        let c = try Client()
        defer { c.remove() }
        try await mark(c, nil)
        let uuid = "bdbf1207-9975-4da3-bcf0-fc41539f6a27"
        let cases: [(String, String?, String)] = [
            ("second", "kjv-highlights-2", automatic), ("renamed", module, "Promises"),
            (uuid, uuid + "-highlights", automatic), ("other", uuid + "-highlights", "My \(uuid.uppercased()) Highlights"),
            ("absent", nil, automatic), ("empty", "-highlights", "My  Highlights"),
            ("case", "KJV-highlights", automatic), ("personal-highlights:Other", module, automatic)
        ]
        for (id, published, title) in cases {
            if LampExactID.same(id, "personal-highlights:Other") {
                // A file can claim a different translation's default ID even
                // though a local save must refuse that combination.
                let document = try LampPersonalHighlightsFile.document(for: .init(
                    id: id, moduleID: module, name: title, translationID: "KJVs", highlights: []
                ))
                let file = c.root.appendingPathComponent("other.json")
                try JSONSerialization.data(withJSONObject: document).write(to: file)
                _ = try await c.library.importHighlightSetForSync(from: file, setID: id, moduleID: module)
            } else {
                try await name(c, id, title, at: early)
                try await c.library.recordHighlightSetModuleID(published, forSet: id)
            }
        }
        #expect(try await side(c).foldHighlightSets([:], onServer: nil).isEmpty)
        #expect(try await c.library.highlightSets().count == cases.count + 1)
    }

    @Test func aPhoneDefaultOfAnotherTranslationIsLeftAlone() async throws {
        let c = try Client()
        defer { c.remove() }
        try await mark(c, nil)
        try await phoneSet(c, translation: "Other")
        let sets = try await c.library.highlightSets()
        let other = try #require(sets.first { $0.id == "phone" })
        let survivor = try #require(sets.first { $0.id == reader })
        #expect(!LampSyncHighlightModules.foldsIntoDefault(other, default: survivor))
        #expect(try await side(c).foldHighlightSets([:], onServer: nil).isEmpty)
        #expect(try await c.library.highlightSets().count == 2)
    }

    @Test func theMacAndPhoneDefaultsSettleOnTheDefaultSet() async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await phoneSet(a)
        _ = try await a.pass()
        let revision = try #require(try await a.store.revision(path: path))
        try await mark(b, nil)
        _ = try await b.pass()
        _ = try await a.pass()
        let reads = a.store.reads(of: path)
        for c in [a, b] {
            _ = try await c.pass()
            #expect(c.lastResult?.foldedHighlightSets.map(\.from) == ["phone"])
            #expect(c.lastResult?.foldedHighlightSets.map(\.into) == [reader])
            try await check(c, reader, offsets: [0, 1])
            let ledger = try await c.library.personalDeletionLedger()
            #expect(ledger.entry(.highlightSet, "phone")?.deletedAt == nil)
            let bundle = try LampSyncSettingsBundle.decode(#require(c.store.body(at: LampSyncFolderLayout.bundlePath)))
            let gathered = try await side(c).editableCollections(kinds: [.highlights], manifest: bundle.manifest) { _ in
                "personal-highlights-kjvs-highlights"
            }
            #expect(gathered.foldedAwayPaths == [path])
            #expect(gathered.heldWithoutAFile.contains(path))
        }
        for _ in 1...2 {
            for c in [a, b] {
                try await c.expectQuietPass()
                #expect(c.lastResult?.foldedHighlightSets.isEmpty == true)
                #expect(c.lastOutcome?.changedDuringPass.isEmpty == true)
                #expect(c.lastOutcome?.tombstoned.isEmpty == true)
                try await check(c, reader, offsets: [0, 1])
            }
        }
        #expect(try await a.store.revision(path: path) == revision)
        #expect(a.store.reads(of: path) == reads)
        #expect(a.store.paths.filter { $0.hasPrefix("Highlights/") } == [path, readerPath])
        let fresh = try Client(sharing: a.store)
        defer { fresh.remove() }
        _ = try await fresh.pass()
        let published = try await marks(fresh).filter { $0.setID == reader }
        #expect(published.map(\.startOffset) == [0, 1])
    }

    @Test func theDefaultFoldKeepsTheSurvivorsName() async throws {
        for renamed in [true, false] {
            let c = try Client()
            defer { c.remove() }
            _ = try await c.library.ensureDefaultHighlightSet(translationID: "KJV")
            if renamed { try await name(c, reader, "Mine", at: early) }
            try await phoneSet(c)
            try await name(c, "phone", automatic, at: early + 2000)
            try await theme(c, reader, "Held")
            try await theme(c, "phone", "Later")
            let folds = try await side(c).foldHighlightSets([:], onServer: nil)
            #expect(folds.map(\.into) == [reader])
            let set = try #require(try await c.library.highlightSets().first)
            #expect(set.name == (renamed ? "Mine" : "My Highlights"))
            #expect(set.description == (renamed ? "Mine set" : automatic + " set"))
            #expect(set.moduleID == nil)
            #expect(try await c.library.highlightThemes(setID: reader).map(\.name) == ["Later"])
        }
    }

    @Test func editsFollowTheFoldEvenWhenTheOriginalRowWasJoined() async throws {
        for (isDefault, reopen) in [(false, false), (true, false), (true, true)] {
            let c = try Client()
            defer { c.remove() }
            let survivor = isDefault ? reader : "other"
            try await mark(c, survivor, 1)
            try await phoneSet(c)
            let old = LampVerseHighlightKey(setID: "phone", reference: verse, startOffset: 1, endOffset: 2)
            let new = LampVerseHighlightKey(setID: "phone", reference: verse, startOffset: 1, endOffset: 2, color: "123456")
            let fold = try #require(try await c.library.foldHighlightSet(
                "phone", into: survivor, keepingSurvivorName: isDefault
            ))
            #expect(fold.joined == 1)
            let library = reopen ? LampLibrary(rootURL: c.library.rootURL) : c.library
            #expect(try await library.moveVerseHighlight(from: old, to: new))
            let moved = try await library.verseHighlights(setIDs: ["phone"])
            #expect(moved.map(\.color) == ["123456"])
            #expect(moved.map(\.setID) == [survivor])
            #expect(try await library.deleteVerseHighlight(key: new))
            #expect(try await marks(c).isEmpty)
            let saved = try await library.saveVerseHighlight(
                translationID: "KJV", reference: verse, startOffset: 0, endOffset: 1, setID: "phone"
            )
            #expect(saved.setID == survivor)
            #expect(try await library.saveVerseHighlight(inExistingSet: old).setID == survivor)
            try await library.deleteVerseHighlights(setID: "phone", reference: verse)
            #expect(try await marks(c).isEmpty)
            #expect(try await library.highlightSets().map(\.id) == [survivor])
        }
    }

    @Test func marksAndThemesFollowAChainByExactID() async throws {
        let c = try Client()
        defer { c.remove() }
        let old = "Caf\u{e9}", twin = "Cafe\u{301}"
        try await mark(c, old)
        try await phoneSet(c)
        try await mark(c, nil, 2)
        _ = try #require(try await c.library.foldHighlightSet(old, into: "phone"))
        _ = try #require(try await c.library.foldHighlightSet("phone", into: reader, keepingSurvivorName: true))
        #expect(try await mark(c, old, 3).setID == reader)
        #expect(try await mark(c, twin, 4).setID.utf8.elementsEqual(twin.utf8))
        try await theme(c, old, "Promises")
        #expect(try await c.library.highlightThemes(setID: old).map(\.setID) == [reader])
        #expect(try await c.library.highlightThemes(setID: reader).map(\.name) == ["Promises"])
        try await c.library.deleteHighlightTheme(setID: old, color: "123456", style: .highlight)
        #expect(try await c.library.highlightThemes(setID: reader).isEmpty)
    }

    @Test func aFoldCycleWithoutALiveSetFallsBackToTheRequestedID() async throws {
        let c = try Client()
        defer { c.remove() }
        for id in ["first", "a", "b"] { try await mark(c, id) }
        _ = try #require(try await c.library.foldHighlightSet("first", into: "a"))
        _ = try #require(try await c.library.foldHighlightSet("a", into: "b"))
        // A writer that still knows a can bring it back under a different server's name.
        try await LampLibrary(rootURL: c.library.rootURL).saveVerseHighlight(
            translationID: "KJV", reference: verse, startOffset: 0, endOffset: 1, setID: "a"
        )
        _ = try #require(try await c.library.foldHighlightSet("b", into: "a"))
        // Another device's deletion leaves this one's folds in place.
        var removed = LampPersonalDeletionLedger()
        removed.recordDeletion(.highlightSet, "a", at: 9_000_000_000_000)
        try await c.library.mergePersonalDeletionLedger(removed)
        try await c.library.applyPersonalDeletionLedger()
        #expect(try await c.library.highlightSets().isEmpty)
        #expect(try await mark(c, "first").setID == "first")
    }

    @Test func aReturnedSetTakesPrecedenceOverItsFold() async throws {
        let c = try Client()
        defer { c.remove() }
        try await phoneSet(c)
        let document = try await c.library.personalHighlightsDocument(translationID: "KJV", moduleID: module, setID: "phone")
        let file = c.root.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: file)
        try await mark(c, nil)
        _ = try #require(try await c.library.foldHighlightSet("phone", into: reader, keepingSurvivorName: true))
        _ = try await c.library.importHighlightSetForSync(from: file, setID: "phone", moduleID: module)
        #expect(try await mark(c, "phone", 2).setID == "phone")
        #expect(try await c.library.verseHighlights(setIDs: [reader]).map(\.startOffset) == [0, 1])
        #expect(try await c.library.verseHighlights(setIDs: ["phone"]).map(\.startOffset) == [1, 2])
    }

    @Test func anEditUnderAReturnedSetDeletedSinceLeavesTheDefaultAlone() async throws {
        let c = try Client()
        defer { c.remove() }
        try await phoneSet(c)
        let held = try #require(try await c.library.verseHighlights(setIDs: ["phone"]).first).key
        let document = try await c.library.personalHighlightsDocument(translationID: "KJV", moduleID: module, setID: "phone")
        let file = c.root.appendingPathComponent(document.suggestedJSONFilename)
        try document.jsonData.write(to: file)
        try await mark(c, nil)
        _ = try #require(try await c.library.foldHighlightSet("phone", into: reader, keepingSurvivorName: true))
        _ = try await c.library.importHighlightSetForSync(from: file, setID: "phone", moduleID: module)
        try await c.library.deleteHighlightSet(id: "phone")
        for library in [c.library, try LampLibrary(rootURL: c.library.rootURL)] {
            #expect(try await !library.deleteVerseHighlight(key: held))
            await #expect(throws: LampLibraryError.self) { try await library.saveVerseHighlight(inExistingSet: held) }
            #expect(try await library.verseHighlights(setIDs: [reader]).map(\.startOffset) == [0, 1])
        }
    }

    @Test func aDefaultThatFoldedAwayIsFoundInItsSurvivor() async throws {
        let c = try Client()
        defer { c.remove() }
        try await publish(c, "a")
        try await publish(c, reader, offset: 1)
        _ = try #require(try await c.library.foldHighlightSet(reader, into: "a"))
        #expect(try await c.library.ensureDefaultHighlightSet(translationID: "KJVs").id == "a")
        #expect(try await c.library.highlightSets().map(\.id) == ["a"])
    }

    @Test func deletingOrRenamingARetiredSetLeavesTheSurvivorAlone() async throws {
        let c = try Client()
        defer { c.remove() }
        try await phoneSet(c)
        try await mark(c, nil)
        _ = try #require(try await c.library.foldHighlightSet("phone", into: reader, keepingSurvivorName: true))
        let sets = try await c.library.highlightSets()
        let ledger = try await c.library.personalDeletionLedger()
        #expect(try await c.library.deleteHighlightSet(id: "phone").isEmpty)
        #expect(try await c.library.personalDeletionLedger() == ledger)
        do {
            try await name(c, "phone", "Study", at: early)
            Issue.record("Renamed a retired set")
        } catch LampLibraryError.highlightSetNotFound("phone") {}
        #expect(try await c.library.highlightSets() == sets)
        #expect(try await c.library.personalDeletionLedger() == ledger)
        #expect(try await marks(c).map(\.startOffset) == [0, 1])
    }

    @Test(arguments: [1, 2])
    func aRecolourUnderTheRetiredPhoneIDSettlesOnBothDevices(servers: Int) async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await meet(servers: servers, phone, mac)
        try await firstFold(phone, mac)
        let old = LampVerseHighlightKey(setID: "phone", reference: verse, startOffset: 1, endOffset: 2)
        let new = LampVerseHighlightKey(setID: "phone", reference: verse, startOffset: 1, endOffset: 2, color: "123456")
        #expect(try await mac.library.moveVerseHighlight(from: old, to: new))
        for c in [mac, phone, phone, mac] { _ = try await c.pass() }
        for c in [phone, mac] {
            try await c.expectQuietPass()
            try await check(c, reader, offsets: [0, 1])
            #expect(try await marks(c).map(\.color) == [nil, "123456"])
        }
    }

    private enum Copies: CaseIterable { case joined, separate, undated }

    /// The Mac's set took the phone's mark and theme in, and the Mac deletes
    /// them before the phone has folded its own copy. With more servers than
    /// one listed, a copy the Mac made for itself, or one with no record of
    /// when it was saved, can't be told from another library's: it comes back
    /// once.
    @Test(arguments: [1, 2], Copies.allCases)
    private func whatTheMacDeletesFromTheDefaultGoesFromThePhone(servers: Int, copies: Copies) async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await meet(servers: servers, phone, mac)
        try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await phoneSet(phone)
            try await theme(phone, "phone", "Hope")
        }
        if copies == .undated {
            // As one made before saves were recorded.
            try await database(phone).write {
                try $0.execute(sql: "DELETE FROM personal_sync_ledger WHERE kind IN ('highlight', 'highlightTheme')")
            }
        }
        if copies == .separate {
            try await LampLibrary.$fixedMilliseconds.withValue(early + 1) {
                try await mark(mac, nil, 1)
                try await theme(mac, reader, "Hope")
            }
        }
        _ = try await phone.pass()
        try await mark(mac, nil)
        for _ in 1...2 { _ = try await mac.pass() }
        try await check(mac, reader, offsets: [0, 1])
        func delete() async throws {
            _ = try await mac.library.deleteVerseHighlight(key: #require(try await marks(mac).last))
            try await mac.library.deleteHighlightTheme(setID: reader, color: "123456", style: .highlight)
            for c in [mac, phone, phone, mac] { _ = try await c.pass() }
        }
        func expect(held: Bool) async throws {
            for c in [phone, mac] {
                try await c.expectQuietPass()
                try await check(c, reader, offsets: held ? [0, 1] : [0])
                #expect(try await c.library.highlightThemes(setID: reader).map(\.name) == (held ? ["Hope"] : []))
            }
        }
        try await delete()
        let returns = servers > 1 && copies != .joined
        try await expect(held: returns)
        guard returns else { return }
        try await delete()
        try await expect(held: false)
    }

    @Test func anUnpublishedFoldCannotRetireAnotherPhonesFile() async throws {
        try await checkUnpublishedFold()
        try await checkUnpublishedFold(recordedName: true)
        try await checkUnpublishedFold(legacyName: true)
    }

    private func checkUnpublishedFold(recordedName: Bool = false, legacyName: Bool = false) async throws {
        let a = try Client()
        let b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        try await phoneSet(a)
        try await mark(a, nil)
        if recordedName { try record(a, ["phone"]) }
        if legacyName { a.seedHighlightModuleIDs = ["phone": module] }
        _ = try await a.pass()
        #expect(a.record(path) == nil)
        let records = LampSyncFileRecords.load(fromLibraryAt: a.library.rootURL)
        #expect(records.highlightModuleID(forSet: "phone", in: a.source) == nil)
        try await name(b, "other-phone", automatic, at: early)
        try await publish(b, "other-phone", offset: 3)
        _ = try await b.pass()
        let revision = try #require(try await a.store.revision(path: path))
        #expect(try await a.library.deleteHighlightSet(id: reader) == [module])
        #expect(try await a.pass().contains(path))
        #expect(a.lastOutcome?.tombstoned.contains(path) == false)
        #expect(try await a.store.revision(path: path) == revision)
        try await check(a, "other-phone", offsets: [3])
        _ = try await b.pass()
        try await check(b, "other-phone", offsets: [3])
        for c in [a, b] { try await c.expectQuietPass() }
    }

    @Test func aPhoneDefaultNeverUploadedLeavesNoFile() async throws {
        let c = try Client()
        defer { c.remove() }
        try await phoneSet(c)
        try await mark(c, nil)
        _ = try await c.pass()
        try await check(c, reader, offsets: [0, 1])
        #expect(c.store.paths.filter { $0.hasPrefix("Highlights/") } == [readerPath])
        #expect(c.lastOutcome?.tombstoned.isEmpty == true)
        try await c.expectQuietPass()
        #expect(c.store.body(at: path) == nil)
        try await c.library.erasePersonalData(kinds: [.highlights])
        #expect(try await c.library.highlightFoldClaims().isEmpty)
    }

    // The publisher still has only the phone set at its second gather.
    // Its edit goes up before it sees the reader's file for the first time.
    private func database(_ c: Client) throws -> DatabaseQueue {
        try DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: c.library.rootURL).path)
    }

    /// Lists another server first, so that a fold sees as many as this.
    private func meet(servers: Int, _ clients: Client...) async throws {
        guard servers > 1 else { return }
        for c in clients { try await c.library.meetServer(source: "another", account: nil) }
    }

    private func firstFold(_ phone: Client, _ mac: Client) async throws {
        try await phoneSet(phone)
        _ = try await phone.pass()
        try await mark(mac, nil)
        _ = try await mac.pass()
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [0, 1])
    }

    @Test func aDefaultDeletedAndMadeAgainKeepsThePhonesMatchingHighlights() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await phoneSet(phone)
        _ = try await phone.pass()
        try await mac.hasSyncedBefore()
        let key = try await recreate(mac, reader, offset: 1)
        _ = try await mac.pass()
        _ = try await mac.pass()
        #expect(mac.lastResult?.foldedHighlightSets.map(\.into) == [reader])
        try await check(mac, reader, offsets: [1])
        #expect(try serverLedger(mac).entry(.highlight, key.ledgerKey)?.presentSince == early + 1)
        _ = try await phone.pass()
        _ = try await phone.pass()
        for c in [phone, mac] {
            try await c.expectQuietPass()
            try await check(c, reader, offsets: [1])
        }
    }

    @Test func aRetiredPhoneSetIsNotBroughtBackByTheRaise() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        let key = try #require(try await marks(mac).last)
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await mac.library.deleteHighlightSet(id: reader)
        }
        try await name(mac, reader, "Recreated", at: early + 1000)
        let before = try await mac.library.personalDeletionLedger().entry(.highlight, key.ledgerKey)
        // Deliver the stale file before the next pass can retire its path.
        let stale = mac.root.appendingPathComponent("stale.lamp")
        try #require(mac.store.body(at: path)).write(to: stale)
        _ = try await side(mac).install(path, from: stale)
        #expect(try await mac.library.highlightSets().map(\.id) == [reader])
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [])
        #expect(mac.lastResult?.foldedHighlightSets.isEmpty == true)
        #expect(try await mac.library.personalDeletionLedger().entry(.highlight, key.ledgerKey) == before)
        #expect(mac.store.body(at: path) == nil)
        try await mac.expectQuietPass()
    }

    @Test func aPhoneSetSavedAfterItsRetirementFoldsBackWhole() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await mac.library.deleteHighlightSet(id: reader)
        }
        try await name(mac, reader, "Recreated", at: early + 1000)
        // The phone has not seen its retirement. Its next save carries
        // both its original mark and the new one.
        try await LampLibrary.$fixedMilliseconds.withValue(early + 2000) {
            try await mark(phone, "phone", 2)
            _ = try await phone.pass()
        }
        #expect(try await mac.pass().contains(path))
        #expect(try await marks(mac).filter { $0.setID == "phone" }.map(\.startOffset) == [1, 2])
        _ = try await mac.pass()
        #expect(mac.lastResult?.foldedHighlightSets.map(\.from) == ["phone"])
        try await check(mac, reader, offsets: [1, 2])
        for c in [phone, mac, phone] { _ = try await c.pass() }
        for c in [mac, phone] {
            try await c.expectQuietPass()
            try await check(c, reader, offsets: [1, 2])
        }
    }

    @Test func erasingHighlightsDuringAPassHoldsBackTheFoldedExport() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await phoneSet(phone)
        _ = try await phone.pass()
        try await mark(mac, nil)
        _ = try await mac.pass()
        let snapshot = try await mac.library.pendingErasure()
        let gate = LampSyncLibrarySide(library: mac.library, workspace: mac.root, pendingErasure: snapshot) { _ in Data() }
        let paths: Set<String> = [readerPath, path]
        let files = paths.map { ($0, mac.store.body(at: $0), mac.record($0)) }
        _ = try await mac.pass(whileGathering: {
            do { try await mac.library.erasePersonalData(kinds: [.highlights]) }
            catch { Issue.record(error) }
        })
        #expect(mac.lastResult?.foldedHighlightSets.map(\.from) == ["phone"])
        #expect(try await gate.heldBack(from: paths) == paths)
        #expect(mac.lastOutcome?.changedDuringPass == [readerPath])
        #expect(mac.lastOutcome?.uploaded == [])
        #expect(mac.lastOutcome?.failures == [])
        for (path, body, record) in files {
            #expect(mac.store.body(at: path) == body)
            #expect(mac.record(path) == record)
        }
        #expect(try await mac.library.highlightFoldClaims().isEmpty)
        #expect(try await mac.pass().isSuperset(of: paths))
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [0, 1])
        try await mac.expectQuietPass()
    }

    @Test func aChangedFileAtTheFoldedPathIsTakenIntoTheDefaultSet() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        let key = try #require(try await marks(mac).first { $0.startOffset == 1 })
        try await LampLibrary.$fixedMilliseconds.withValue(early) {
            _ = try await mac.library.deleteVerseHighlight(key: key)
        }
        try await mark(phone, "phone", 2)
        _ = try await phone.pass()
        #expect(try await mac.pass().contains(path))
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [0, 2])
        try await mac.expectQuietPass()
    }

    @Test func aDeletionPredatingThePhoneSetCannotRetireItsFoldedPath() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        // Another device brings an older deletion to the bundle after
        // the fold. The phone set's more recent presence still stands.
        let file = LampSyncFolderLayout.bundlePath
        var bundle = try LampSyncSettingsBundle.decode(#require(mac.store.body(at: file)))
        var ledger = try #require(LampSyncBundleLedgers.personalDeletions(in: bundle))
        var earlier = LampPersonalDeletionLedger()
        earlier.recordDeletion(.highlightSet, "phone", at: 1)
        ledger.merge(earlier)
        bundle.personalDeletions = try ledger.encoded()
        let revision = try #require(try await mac.store.revision(path: file))
        _ = try await mac.store.write(bundle.encoded(), to: file, condition: .ifRevision(revision))
        for _ in 1...2 {
            try await mac.expectQuietPass()
            let bundle = try LampSyncSettingsBundle.decode(#require(mac.store.body(at: LampSyncFolderLayout.bundlePath)))
            #expect(bundle.manifest.entry(at: path)?.deletedAt == nil)
        }
    }

    @Test func discoveryForAnotherSetSkipsTheUnchangedFoldedFile() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        let reads = mac.store.reads(of: path)
        try await mark(mac, "study", 3)
        _ = try await mac.pass()
        #expect(mac.store.reads(of: path) == reads)
        #expect(mac.store.body(at: "Highlights/study-highlights.lamp") != nil)
    }

    @Test func aRenamedPhoneSetSurvivesDeletionOfItsFormerDefault() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        try await name(phone, "phone", "Study", at: early)
        _ = try await phone.pass()
        _ = try await mac.pass()
        let retired = try await LampLibrary.$fixedMilliseconds.withValue(early + 2000) {
            try await mac.library.deleteHighlightSet(id: reader)
        }
        #expect(retired.isEmpty)
        _ = try await mac.pass()
        try await check(mac, "phone", offsets: [1])
        #expect(mac.store.body(at: path) != nil)
    }

    @Test(arguments: [1, 2])
    func anOldBuildsRemovalFromThePhoneSetReachesTheDefault(servers: Int) async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await meet(servers: servers, phone, mac)
        try await firstFold(phone, mac)
        let key = try #require(try await marks(phone).first { $0.startOffset == 1 })
        let other = try await mark(phone, "phone", 0)
        try await LampLibrary.$fixedMilliseconds.withValue(early) {
            _ = try await phone.library.deleteVerseHighlight(key: key)
            _ = try await phone.library.deleteVerseHighlight(key: other)
        }
        try await LampLibrary.$fixedMilliseconds.withValue(early + 1) { _ = try await mark(mac, nil) }
        _ = try await phone.pass()
        #expect(try await mac.pass().contains(path))
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [0])
        let survivor = try #require(try await marks(mac).first)
        let entry = try await mac.library.personalDeletionLedger().entry(.highlight, survivor.ledgerKey)
        #expect(entry == .init(presentSince: early + 1, deletedAt: early))
        try await mac.expectQuietPass()
    }

    @Test func deletingTheDefaultSetRetiresWhatFoldedIntoIt() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        let retired = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await mac.library.deleteHighlightSet(id: reader)
        }
        #expect(retired == [module])
        #expect(try await mac.library.personalDeletionLedger().entry(.highlightSet, "phone")?.deletedAt == early)
        _ = try await mac.pass()
        #expect(Set(mac.lastOutcome?.tombstoned ?? []) == [readerPath, path])
        #expect(mac.store.body(at: path) == nil)
        let fresh = try Client(sharing: phone.store)
        defer { fresh.remove() }
        _ = try await fresh.pass()
        #expect(try await fresh.library.highlightSets().isEmpty)
        #expect(try await marks(fresh).isEmpty)
        try await fresh.expectQuietPass()
    }

    /// A new phone's first set has the ID of the Mac's old one.
    @Test func deletingAnUnsyncedDefaultLeavesTheOtherDevicesSet() async throws {
        let mac = try Client()
        let phone = try Client(sharing: mac.store)
        defer { mac.remove(); phone.remove() }
        try await mark(mac, nil, 0)
        try await mark(mac, nil, 1)
        try await theme(mac, reader, "Promises")
        _ = try await mac.pass()
        try await mark(phone, nil, 2)
        try await theme(phone, reader, "Questions")
        #expect(try await phone.library.deleteHighlightSet(id: reader, keepingSetElsewhere: true) == [])
        #expect(try await phone.library.highlightSets().isEmpty)
        for _ in 0..<2 {
            _ = try await phone.pass()
            _ = try await mac.pass()
        }
        for c in [phone, mac] {
            try await c.expectQuietPass()
            try await check(c, reader, offsets: [0, 1])
            #expect(try await c.library.highlightThemes(setID: reader).map(\.name) == ["Promises"])
        }
    }

    @Test func anUnsyncedDefaultStillRetiresWhatFoldedIntoItAndKeepsItsMarksDeleted() async throws {
        let c = try Client()
        defer { c.remove() }
        try await LampLibrary.$fixedMilliseconds.withValue(early - 2000) {
            try await phoneSet(c)
            try await mark(c, nil, 5)
            try await mark(c, "other", 1)
            try await mark(c, "other", 3)
        }
        _ = try #require(try await c.library.foldHighlightSet("phone", into: reader, keepingSurvivorName: true))
        let retired = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await c.library.deleteHighlightSet(id: reader, keepingSetElsewhere: true)
        }
        #expect(retired == [module])
        let ledger = try await c.library.personalDeletionLedger()
        #expect(ledger.entry(.highlightSet, "phone")?.deletedAt == early)
        #expect(ledger.entry(.highlightSet, reader)?.deletedAt == nil)
        // The reader removed these marks, not a set that held them. A fold
        // into the default made again must not bring them back.
        try await LampLibrary.$fixedMilliseconds.withValue(early + 1000) {
            _ = try await c.library.ensureDefaultHighlightSet(translationID: "KJVs")
        }
        _ = try #require(try await c.library.foldHighlightSet("other", into: reader))
        #expect(try await marks(c).map(\.startOffset) == [3])
    }

    @Test func aTombstoneAtAPathNoSetHoldsIsDoneAndQuiet() async throws {
        let c = try Client()
        defer { c.remove() }
        try await phoneSet(c)
        _ = try await c.pass()
        var bundle = try LampSyncSettingsBundle.decode(#require(c.store.body(at: LampSyncFolderLayout.bundlePath)))
        bundle.manifest = try await bundle.manifest.removing(path, at: early, revision: c.store.revision(path: path))
        let file = LampSyncFolderLayout.bundlePath
        _ = try await c.store.write(bundle.encoded(), to: file, condition: .ifRevision(#require(try await c.store.revision(path: file))))
        // The gather saw a set, but the ledger swept it before deletion.
        _ = try await c.pass(whileGathering: {
            do {
                var ledger = LampPersonalDeletionLedger()
                ledger.recordDeletion(.highlightSet, "phone", at: early)
                try await c.library.mergePersonalDeletionLedger(ledger)
                try await c.library.applyPersonalDeletionLedger()
            } catch { Issue.record(error) }
        })
        #expect(c.lastOutcome?.deletedLocally == [path])
        #expect(c.lastOutcome?.failures == [])
        #expect(c.record(path) == nil)
        try await c.expectQuietPass()
    }

    @Test func aDefaultSweptElsewhereBringsThePhoneSetBack() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
        try await firstFold(phone, mac)
        // This client has received the default but never folded the phone set.
        _ = try await phone.pass()
        _ = try await LampLibrary.$fixedMilliseconds.withValue(early) {
            try await phone.library.deleteHighlightSet(id: reader)
        }
        _ = try await phone.pass()
        #expect(try await mac.pass().contains(path))
        try await check(mac, "phone", offsets: [1])
        try await mac.expectQuietPass()
    }

    @Test func theDefaultSetCanBeEnsuredAndRenamed() async throws {
        let c = try Client()
        defer { c.remove() }
        let set = try await c.library.ensureDefaultHighlightSet(translationID: "KJV")
        #expect(set.id == reader && set.translationID == "KJVs" && set.moduleID == nil)
        try await name(c, reader, "Mine", at: early)
        let renamed = try await c.library.ensureDefaultHighlightSet(translationID: "KJVs")
        #expect(renamed.name == "Mine")
        #expect(try await c.library.highlightSets() == [renamed])
        for bad in ["personal-highlights:", "personal-highlights:a:b", "other:KJV"] {
            await #expect(throws: LampLibraryError.self) { try await name(c, bad, "Invalid", at: early) }
        }
    }

    @Test func aDeviceHoldingOnlyThePhoneSetFoldsWhenTheDefaultArrives() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        let offline = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove(); offline.remove() }
        try await phoneSet(phone)
        _ = try await phone.pass()
        _ = try await offline.pass()
        try await mark(offline, "phone", 2)
        try await mark(mac, nil)
        _ = try await mac.pass()
        _ = try await mac.pass()
        #expect(try await offline.pass().contains(readerPath))
        _ = try await offline.pass()
        try await check(offline, reader, offsets: [0, 1, 2])
        _ = try await mac.pass()
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [0, 1, 2])
        try await offline.expectQuietPass()
    }
}
