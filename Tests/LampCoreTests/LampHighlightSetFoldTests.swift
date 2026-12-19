import Foundation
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
            try await name(c, id, title, at: early)
            try await c.library.recordHighlightSetModuleID(published, forSet: id)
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
    private func firstFold(_ phone: Client, _ mac: Client) async throws {
        try await phoneSet(phone)
        _ = try await phone.pass()
        try await mark(mac, nil)
        _ = try await mac.pass()
        _ = try await mac.pass()
        try await check(mac, reader, offsets: [0, 1])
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

    @Test func anOldBuildsRemovalFromThePhoneSetReachesTheDefault() async throws {
        let phone = try Client()
        let mac = try Client(sharing: phone.store)
        defer { phone.remove(); mac.remove() }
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
