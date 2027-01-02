import Foundation
import GRDB
@testable import LampModuleKit
import Testing
@testable import LampCore

/// One writing whose picture link leads nowhere must not hold up the others.
/// Its own words wait on this device, and nothing here or on the server is lost.
@MainActor
struct OneBadPictureLinkTests {
    typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    typealias MemoryStore = LampSyncLibraryPassInstallChecksTests.MemoryStore
    typealias Row = LampPersonalWritingFile.Row

    nonisolated enum Fault: String, CaseIterable, Sendable {
        case anotherWriting, missingLinked, missingListed, noFilename, titled, shownAsCode, unnamedInList, unreadableList

        var text: String {
            switch self {
            case .anotherWriting: "Words ![Sun](lamp-media://other/sun.png) after"
            case .missingLinked: "Words ![Sun](lamp-media://w/sun.png) after"
            case .missingListed: "Words ![Sun](media/pic) after"
            case .noFilename: "Words ![Sun](lamp-media://w) after"
            case .titled: "Words ![Sun](lamp-media://other/sun.png \"Dawn\") after"
            case .shownAsCode: "Words\n\n```\n![Sun](lamp-media://other/sun.png)\n```\n\nafter"
            case .unnamedInList, .unreadableList: "Words after"
            }
        }
        var media: String? {
            switch self {
            case .missingListed: #"[{"id":"pic","type":"image","filename":"sun.png"}]"#
            case .unnamedInList: #"[{"id":"pic","type":"image"}]"#
            case .unreadableList: #"{"pic":"sun.png"}"#
            default: nil
            }
        }
        var reason: LampWritingPictureFault.Reason {
            switch self {
            case .anotherWriting, .titled, .shownAsCode: .anotherWriting
            case .missingLinked, .missingListed: .missingFile
            case .noFilename: .brokenLink
            case .unnamedInList, .unreadableList: .unreadableList
            }
        }
    }

    /// My Writing, or a writing module of the reader's own.
    nonisolated enum Place: String, CaseIterable, Sendable {
        case collection, module
        var moduleID: String { self == .collection ? LampPersonalModule.writing.id : "daily" }
        var publishedID: String { self == .collection ? "writing" : "daily" }
        var path: String { "Writing/\(publishedID).lamp" }
    }

    /// Later than the date any file here is written, so that a deletion at a
    /// fixed time comes after the files it takes.
    private let start = LampPinnedClock.secondsAfterAnyRealDate

    private func writing(
        _ id: String, _ text: String, media: String? = nil, in place: Place = .collection, at second: Int
    ) -> LampDevotional {
        LampDevotional(
            id: id, moduleID: place.moduleID, moduleName: "", title: id, content: text, mediaJSON: media,
            created: Date(timeIntervalSince1970: TimeInterval(start)),
            lastModified: Date(timeIntervalSince1970: TimeInterval(second))
        )
    }

    private func save(
        _ id: String, _ text: String, media: String? = nil, in place: Place = .collection, at second: Int, on client: Client
    ) async throws {
        try await client.library.savePersonalDevotional(
            writing(id, text, media: media, in: place, at: second), preserveLastModified: true
        )
    }

    private func save(_ fault: Fault, in place: Place = .collection, at second: Int, on client: Client) async throws {
        try await save("w", fault.text, media: fault.media, in: place, at: second, on: client)
    }

    private func words(_ client: Client, _ place: Place = .collection) async throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try await client.library.storedWritings(moduleID: place.moduleID).map { ($0.id, $0.content) })
    }

    private func serverRow(_ id: String = "w", _ place: Place = .collection, in store: MemoryStore) throws -> Row? {
        let body = try #require(store.body(at: place.path))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("row-\(UUID().uuidString).lamp")
        defer { try? FileManager.default.removeItem(at: file) }
        try body.write(to: file)
        return try LampPersonalWritingFile.rows(inFileAt: file, for: [LampExactID(id)])[LampExactID(id)]
    }

    /// Puts rows on the server as another device would have sent them.
    private func seed(_ rows: [Row], _ place: Place = .collection, in store: MemoryStore) async throws {
        let revision = try #require(try await store.revision(path: place.path))
        _ = try await store.write(LampPersonalWritingFile.archive(
            rows: rows, moduleID: place.publishedID, name: place == .collection ? "My Writing" : "Daily"
        ), to: place.path, condition: .ifRevision(revision))
    }

    private func pair(
        _ place: Place = .collection, store: MemoryStore = MemoryStore(), _ work: (Client, Client) async throws -> Void
    ) async throws {
        let a = try Client(sharing: store), b = try Client(sharing: store)
        defer { a.remove(); b.remove() }
        if place == .module {
            for client in [a, b] {
                try await client.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: 1)
            }
        }
        for client in [a, b, a] { _ = try await client.pass() }
        try await work(a, b)
    }

    private func pass(_ client: Client, held: [String] = []) async throws {
        _ = try await client.pass()
        #expect(client.lastOutcome?.failures == [])
        #expect(client.lastResult?.heldWritings.map(\.title) == held)
        #expect(try await client.library.pendingSyncConflicts().isEmpty)
    }

    private func quiet(_ clients: Client...) async throws {
        for _ in 0..<2 { for client in clients { try await client.expectQuietPass() } }
    }

    private func place(_ name: String, for id: String = "w", on client: Client) throws -> URL {
        let file = client.library.rootURL.appendingPathComponent("Media/Devotionals/\(id)/\(name)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("sun".utf8).write(to: file)
        return file
    }

    // MARK: - Holding a writing back

    @Test func wordsWithABadLinkStayOffTheServerUntilEveryDeviceAcceptsThem() {
        #expect(!LampSyncLibrarySide.publishesWritingsAsWritten)
    }

    @Test(arguments: Fault.allCases, Place.allCases)
    func aWritingTheServerNeverHadWaitsAlone(_ fault: Fault, in place: Place) async throws {
        try await pair(place) { a, b in
            try await save(fault, in: place, at: start + 10, on: a)
            try await save("fine", "Fine", in: place, at: start + 10, on: a)
            try await a.library.setPersonalVerseNote(reference: 1_001_001, content: "Note")
            try await pass(a, held: ["w"])
            #expect(a.lastResult?.heldWritings.first?.reason == fault.reason)
            #expect(a.lastResult?.gaps.isEmpty == true)
            #expect(try serverRow("w", place, in: a.store) == nil)

            try await pass(b)
            #expect(try await words(b, place) == ["fine": "Fine"])
            #expect(try await b.library.verseNotes(reference: 1_001_001).first?.content == "Note")
            try await save("theirs", "Theirs", in: place, at: start + 20, on: b)
            try await pass(b)
            try await pass(a, held: ["w"])
            #expect(try await words(a, place) == ["w": fault.text, "fine": "Fine", "theirs": "Theirs"])
            #expect(try serverRow("w", place, in: a.store) == nil)
            try await quiet(a, b)

            try await save("w", "Mended", media: "[]", in: place, at: start + 30, on: a)
            try await pass(a)
            try await pass(b)
            #expect(try await words(b, place)["w"] == "Mended")
            try await quiet(a, b)
        }
    }

    /// The server keeps its own earlier row, and that row never takes the
    /// place of the words here, however often the file comes round.
    @Test(arguments: Fault.allCases, Place.allCases)
    func aWritingTheServerHasIsLeftThereAsItWas(_ fault: Fault, in place: Place) async throws {
        try await pair(place) { a, b in
            try await save("w", "First", in: place, at: start + 10, on: a)
            try await pass(a)
            try await pass(b)
            let row = try #require(try serverRow("w", place, in: a.store))

            try await save(fault, in: place, at: start + 20, on: a)
            try await save("fine", "Fine", in: place, at: start + 20, on: a)
            try await pass(a, held: ["w"])
            #expect(try serverRow("w", place, in: a.store) == row)
            for round in 1...3 {
                try await pass(b)
                #expect(try await words(b, place)["w"] == "First")
                try await save("theirs", "Theirs \(round)", in: place, at: start + 20 + round, on: b)
                try await pass(b)
                // Both sides changed on the odd rounds, and only theirs on the even.
                if round % 2 == 1 { try await save("fine", "Fine \(round)", in: place, at: start + 20 + round, on: a) }
                try await pass(a, held: ["w"])
                #expect(try await words(a, place)["w"] == fault.text)
                #expect(try await words(a, place)["theirs"] == "Theirs \(round)")
                #expect(try serverRow("w", place, in: a.store) == row)
            }
            try await pass(b)
            try await quiet(a, b)

            try await save("w", "Mended", media: "[]", in: place, at: start + 30, on: a)
            try await pass(a)
            try await pass(b)
            #expect(try await words(b, place)["w"] == "Mended")
        }
    }

    /// The other device saved without seeing the words here, however long
    /// they have waited, so the person is given both.
    @Test(arguments: Place.allCases) func aLaterSaveElsewhereIsSetAsideBesideWaitingWords(in place: Place) async throws {
        try await pair(place) { a, b in
            for id in ["w", "x"] { try await save(id, "First", in: place, at: start + 10, on: a) }
            for client in [a, b] { try await pass(client) }
            try await save(.anotherWriting, in: place, at: start + 20, on: a)
            try await pass(a, held: ["w"])
            for id in ["w", "x"] { try await save(id, "Later", in: place, at: start + 30, on: b) }
            try await pass(b)

            _ = try await a.pass()
            #expect(try await words(a, place) == ["w": Fault.anotherWriting.text, "x": "Later"])
            let conflict = try #require(try await a.library.pendingSyncConflicts().first)
            guard case .devotional(_, let theirs) = try await a.library.syncConflictCopies(id: conflict.id) else {
                Issue.record("No copy set aside"); return
            }
            #expect(theirs.content == "Later")
            #expect(a.lastResult?.heldWritings.map(\.onServer) == [.later])
            _ = try await b.pass()
            #expect(try await words(b, place) == ["w": "Later", "x": "Later"])
            try await quiet(a, b)

            // Mended by its next save, which is later than both.
            try await save("w", "Mended", in: place, at: start + 40, on: a)
            _ = try await a.pass()
            try await pass(b)
            #expect(try await words(b, place) == ["w": "Mended", "x": "Later"])
            // The server has these words now, so the next save elsewhere is taken.
            _ = try await a.library.resolveSyncConflict(id: conflict.id, keeping: .thisDevice)
            _ = try await a.pass()
            try await pass(b)
            let second = try #require(try await b.library.storedWriting(moduleID: place.moduleID, id: "w")?.lastModified)
            try await save("w", "Theirs", in: place, at: Int(second.timeIntervalSince1970) + 10, on: b)
            for client in [b, a] { try await pass(client) }
            #expect(try await words(a, place)["w"] == "Theirs")
            try await quiet(a, b)
        }
    }

    /// Its picture turning up sends no older words over the later ones.
    @Test func waitingWordsDoNotGoOverALaterCopySetAside() async throws {
        try await pair { a, b in
            try await save("w", "First", at: start + 10, on: a)
            for client in [a, b] { try await pass(client) }
            try await save(.missingLinked, at: start + 20, on: a)
            try await pass(a, held: ["w"])
            try await save("w", "Later", at: start + 30, on: b)
            try await pass(b)
            _ = try await a.pass()
            _ = try place("sun.png", on: a)
            for client in [a, b, a] { _ = try await client.pass() }
            #expect(try serverRow(in: a.store)?.contentJSON == "Later")
            #expect(try await words(a)["w"] == Fault.missingLinked.text)
            let conflict = try #require(try await a.library.pendingSyncConflicts().first)
            _ = try await a.library.resolveSyncConflict(id: conflict.id, keeping: .thisDevice)
            for client in [a, b] { try await pass(client) }
            #expect(try await words(b)["w"] == Fault.missingLinked.text)
            try await quiet(a, b)
        }
    }

    /// One writing is mended while another in its file still waits. The
    /// server has the first one's words, so a later save elsewhere is taken.
    @Test(arguments: Place.allCases) func aMendedWritingWaitsNoLongerBesideOneThatDoes(in place: Place) async throws {
        try await pair(place) { a, b in
            for id in ["w", "x"] { try await save(id, Fault.anotherWriting.text, in: place, at: start + 10, on: a) }
            try await pass(a, held: ["w", "x"])
            try await save("w", "Mended", in: place, at: start + 20, on: a)
            try await pass(a, held: ["x"])
            #expect(try await a.library.isWritingWaiting("x", inModule: place.moduleID))
            #expect(try await a.library.isWritingWaiting("w", inModule: place.moduleID) == false)
            #expect(try await a.library.isWritingWaiting("x", inModule: "elsewhere") == false)
            try await pass(b)
            #expect(try await words(b, place) == ["w": "Mended"])
            try await save("w", "Theirs", in: place, at: start + 30, on: b)
            try await pass(b)
            try await pass(a, held: ["x"])
            #expect(try await words(a, place) == ["w": "Theirs", "x": Fault.anotherWriting.text])
            try await quiet(a, b)
        }
    }

    nonisolated private static let sun = #"{"id":"lamp-media://w/sun.png","type":"image","filename":"sun.png","mimeType":"image/png"}"#

    /// A list can lack a picture the words link to, and goes out with it. A
    /// change to another writing then brings the longer list back.
    @Test(arguments: ["[]", "[\(sun)]"], Place.allCases)
    func aWritingIsNotInConflictWithItselfOverItsList(stored: String, in place: Place) async throws {
        try await pair(place) { a, b in
            for name in ["sun.png", "moon.png"] { _ = try self.place(name, on: a) }
            let text = "Words ![Sun](lamp-media://w/sun.png) and ![Moon](lamp-media://w/moon.png)"
            try await save("w", text, media: stored, in: place, at: start + 10, on: a)
            for client in [a, b] { try await pass(client) }
            #expect(try serverRow("w", place, in: a.store)?.mediaJSON?.contains("moon.png") == true)
            try await save("x", "Another", in: place, at: start + 20, on: b)
            for client in [b, a] { try await pass(client) }
            #expect(try await words(a, place) == ["w": text, "x": "Another"])
            let file = a.root.appendingPathComponent("copy.lamp")
            try #require(a.store.body(at: place.path)).write(to: file)
            #expect(try await a.library.setAsideSyncConflicts(from: file).setAside == [])
            try await quiet(a, b)
        }
    }

    /// The other way round, the server has the shorter list.
    @Test(arguments: [true, false]) func aShorterListOnTheServerIsNoConflict(theFileIsHere: Bool) async throws {
        try await pair { a, b in
            var files: [URL] = []
            for client in [a, b] { files.append(try place("sun.png", on: client)) }
            try await save("w", Fault.missingLinked.text, media: "[\(Self.sun)]", at: start + 10, on: a)
            for client in [a, b] { try await pass(client) }
            var row = try #require(try serverRow(in: a.store))
            row.mediaJSON = "[]"
            try await seed([row], in: a.store)
            if !theFileIsHere {
                for file in files { try FileManager.default.removeItem(at: file) }
                for path in a.store.paths where path.contains("sun.png") {
                    try await a.store.delete(path: path, condition: .ifRevision(#require(try await a.store.revision(path: path))))
                }
            }
            for client in [a, b] { try await pass(client) }
            #expect(try await a.library.personalDevotional(id: "w")?.mediaJSON?.contains("sun.png") == true)
            try await quiet(a, b)
        }
    }

    /// Only the entry a link would be given anyway makes no difference.
    @Test(arguments: [
        ("[]", #"[\#(sun),{"id":"extra","type":"image","filename":"sun.png","caption":"Dawn"}]"#),
        ("[]", sun.replacingOccurrences(of: "{", with: #"[{"caption":"Dawn","#) + "]"),
        (#"{"pic":"sun.png"}"#, #"{"pic":"moon.png"}"#),
    ]) func aListThatSaysMoreIsStillAConflict(here: String, there: String) async throws {
        try await pair { a, _ in
            _ = try place("sun.png", on: a)
            try await save("w", Fault.missingLinked.text, media: "[]", at: start + 10, on: a)
            try await pass(a)
            var row = try #require(try serverRow(in: a.store))
            try await save("w", Fault.missingLinked.text, media: here, at: start + 10, on: a)
            row.mediaJSON = there
            try await seed([row], in: a.store)
            _ = try await a.pass()
            #expect(try await a.library.pendingSyncConflicts().count == 1)
        }
    }

    // MARK: - A version this device hasn't seen

    /// What this device did between saving the words that can't go out and
    /// the pass that first meets the other device's version.
    nonisolated enum Before: CaseIterable, Sendable { case nothing, aPass, aPassAndARelaunch }

    /// The words another device's copy of "w" was set aside with here.
    private func copyAside(_ client: Client) async throws -> String? {
        let conflicts = try await client.library.pendingSyncConflicts()
        #expect(conflicts.count <= 1)
        guard let conflict = conflicts.first,
              case .devotional(_, let theirs) = try await client.library.syncConflictCopies(id: conflict.id) else { return nil }
        return theirs.content
    }

    /// Later passes find nothing to do and leave the file on the server alone.
    private func settled(_ client: Client, _ place: Place) async throws {
        try await client.expectQuietPass()
        let reads = client.store.reads(of: place.path), downloads = client.store.downloads(of: place.path)
        for _ in 1...2 { try await client.expectQuietPass() }
        #expect(client.store.reads(of: place.path) == reads)
        #expect(client.store.downloads(of: place.path) == downloads)
    }

    /// The file made here repeats the other device's row. With every other
    /// writing the same on both, its time included, it is the server's to the
    /// byte, and that row was never merged.
    @Test(arguments: [20, 11].flatMap { second in Before.allCases.map { (second, $0) } }, Place.allCases)
    func aVersionNeverSeenHereIsSetAside(_ history: (second: Int, before: Before), in place: Place) async throws {
        let (second, before) = history
        try await pair(place) { a, b in
            for id in ["w", "x"] { try await save(id, "First", in: place, at: start + 10, on: a) }
            for client in [a, b] { try await pass(client) }
            try await save(.missingLinked, in: place, at: start + 11, on: a)
            if before != .nothing { try await pass(a, held: ["w"]) }
            // Alone here, so the files are the same, and later beside another
            // change of theirs.
            try await save("w", "Theirs", in: place, at: start + second, on: b)
            try await pass(b)
            _ = try await a.pass(through: before == .aPassAndARelaunch ? a.library.rootURL : nil)
            #expect(try await copyAside(a) == "Theirs")
            try await settled(a, place)
            for id in ["w", "x"] { try await save(id, "Theirs again", in: place, at: start + 25, on: b) }
            try await pass(b)
            _ = try await a.pass(through: before == .aPassAndARelaunch ? a.library.rootURL : nil)
            #expect(try await copyAside(a) == "Theirs again")
            #expect(try await words(a, place) == ["w": Fault.missingLinked.text, "x": "Theirs again"])
            #expect(try serverRow("w", place, in: a.store)?.contentJSON == "Theirs again")
            try await settled(a, place)

            try await save("w", "Mended", in: place, at: start + 30, on: a)
            _ = try await a.pass()
            try await pass(b)
            #expect(try await words(b, place)["w"] == "Mended")
            #expect(try await copyAside(a) == "Theirs again")
            try await quiet(a, b)
        }
    }

    /// One pass takes in what they changed at the same time.
    @Test(arguments: [20, 11], Place.allCases)
    func whatChangedBesideAVersionNeverSeenComesInWithIt(second: Int, in place: Place) async throws {
        try await pair(place) { a, b in
            for id in ["w", "x"] { try await save(id, "First", in: place, at: start + 10, on: a) }
            for client in [a, b] { try await pass(client) }
            try await save(.missingLinked, in: place, at: start + 11, on: a)
            for id in ["w", "x", "y"] { try await save(id, "Theirs", in: place, at: start + second, on: b) }
            try await pass(b)
            _ = try await a.pass()
            #expect(try await words(a, place) == ["w": Fault.missingLinked.text, "x": "Theirs", "y": "Theirs"])
            #expect(try await copyAside(a) == "Theirs")
            try await settled(a, place)
        }
    }

    /// Another writing's time is enough to make the two files differ.
    @Test(arguments: [20, 11], Place.allCases)
    func aVersionNeverSeenIsSetAsideWhereAnotherWritingsTimeDiffers(second: Int, in place: Place) async throws {
        try await pair(place) { a, b in
            for id in ["w", "x"] { try await save(id, "First", in: place, at: start + 10, on: a) }
            for client in [a, b] { try await pass(client) }
            try await save(.missingLinked, in: place, at: start + 11, on: a)
            try await save("x", "Same", in: place, at: start + 12, on: a)
            try await save("w", "Theirs", in: place, at: start + second, on: b)
            try await save("x", "Same", in: place, at: start + 13, on: b)
            try await pass(b)
            _ = try await a.pass()
            #expect(a.lastOutcome?.alreadyInStep.contains(place.path) == false)
            #expect(try await words(a, place) == ["w": Fault.missingLinked.text, "x": "Same"])
            #expect(try await copyAside(a) == "Theirs")
            #expect(try serverRow("w", place, in: a.store)?.contentJSON == "Theirs")
            try await settled(a, place)
        }
    }

    /// Both devices began a writing under one ID, before or after they had
    /// a file between them.
    @Test(arguments: [true, false], Place.allCases)
    func aWritingNewOnBothSidesIsSetAside(sharesAFile: Bool, in place: Place) async throws {
        func work(_ a: Client, _ b: Client) async throws {
            try await save("w", "Theirs", in: place, at: start + 20, on: b)
            try await pass(b)
            try await save(.missingLinked, in: place, at: start + 11, on: a)
            _ = try await a.pass()
            #expect(try await words(a, place) == ["w": Fault.missingLinked.text])
            #expect(try await copyAside(a) == "Theirs")
            #expect(try serverRow("w", place, in: a.store)?.contentJSON == "Theirs")
            try await settled(a, place)
        }
        if sharesAFile { return try await pair(place, work) }
        let a = try Client(), b = try Client(sharing: a.store)
        defer { a.remove(); b.remove() }
        if place == .module {
            for client in [a, b] {
                try await client.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: 1)
            }
        }
        try await work(a, b)
    }

    /// With the words of every other writing going out as written, those
    /// under a list that can't be read still wait.
    @Test(arguments: [20, 11], Place.allCases)
    func aVersionNeverSeenIsSetAsideOnceWordsGoOutAsWritten(second: Int, in place: Place) async throws {
        try await asWritten {
            try await pair(place) { a, b in
                try await save("w", "First", in: place, at: start + 10, on: a)
                for client in [a, b] { try await pass(client) }
                try await save(.unreadableList, in: place, at: start + 11, on: a)
                try await save("w", "Theirs", in: place, at: start + second, on: b)
                try await pass(b)
                _ = try await a.pass()
                #expect(try await words(a, place) == ["w": Fault.unreadableList.text])
                #expect(try await copyAside(a) == "Theirs")
                try await settled(a, place)
            }
        }
    }

    nonisolated enum Stop: CaseIterable, Sendable { case afterTheExport, atTheDownload, afterTheMerge }

    /// Wherever a pass stops, the next one merges the version it met.
    @Test(arguments: Stop.allCases, Place.allCases)
    func aStoppedPassLeavesTheVersionToTheNext(_ stop: Stop, in place: Place) async throws {
        try await pair(place) { a, b in
            for id in ["w", "x"] { try await save(id, "First", in: place, at: start + 10, on: a) }
            for client in [a, b] { try await pass(client) }
            let agreed = a.record(place.path)
            try await save(.missingLinked, in: place, at: start + 11, on: a)
            try await save("w", "Theirs", in: place, at: start + 20, on: b)
            try await pass(b)
            // In a task of its own, so that the rest of the test isn't cancelled.
            await Task {
                func cancel() { withUnsafeCurrentTask { $0?.cancel() } }
                if stop == .atTheDownload {
                    a.store.beforeDownload(place.path) { cancel(); throw CancellationError() }
                }
                _ = try? await LampSyncLibrarySide.$beforeMergeExport.withValue(stop == .afterTheMerge ? { _ in
                    cancel()
                    throw CancellationError()
                } : nil) {
                    try await a.pass(whileGathering: stop == .afterTheExport ? { cancel() } : nil)
                }
            }.value
            #expect(a.record(place.path) == agreed)
            #expect(try await copyAside(a) == (stop == .afterTheMerge ? "Theirs" : nil))
            _ = try await a.pass()
            #expect(try await words(a, place) == ["w": Fault.missingLinked.text, "x": "First"])
            #expect(try await copyAside(a) == "Theirs")
            try await settled(a, place)
        }
    }

    /// The same words saved again elsewhere are nothing to merge.
    @Test(arguments: Place.allCases) func theSameWordsFromElsewhereNeedNoMerge(in place: Place) async throws {
        try await pair(place) { a, b in
            try await save(.anotherWriting, in: place, at: start + 11, on: a)
            try await save(.anotherWriting, in: place, at: start + 20, on: b)
            try await asWritten { try await pass(b) }
            try await pass(a)
            #expect(a.lastOutcome?.alreadyInStep.contains(place.path) == true)
            #expect(a.lastOutcome?.reconciled == [])
            #expect(try await a.library.isWritingWaiting("w", inModule: place.moduleID) == false)
            try await quiet(a, b)
        }
    }

    /// Deleted elsewhere before any pass had met the words here. They were
    /// saved without the other device seeing them, as after such a pass.
    @Test(arguments: [true, false], Place.allCases)
    func aDeletionMadeBeforeTheFirstPassLeavesTheWords(savedThereFirst: Bool, in place: Place) async throws {
        try await pair(place) { a, b in
            // As the person saves them, which the deletion ledger records.
            func save(_ id: String, _ text: String, at second: Int, on client: Client) async throws {
                try await client.library.savePersonalDevotional(writing(id, text, in: place, at: start + second))
            }
            try await at(10) {
                for id in ["w", "x"] { try await save(id, "First", at: 10, on: a) }
                for client in [a, b, a] { try await pass(client) }
            }
            try await at(11) {
                try await save("w", Fault.missingLinked.text, at: 11, on: a)
                try await save("x", "Offline", at: 11, on: a)
            }
            if savedThereFirst {
                try await at(20) {
                    try await save("w", "Theirs", at: 20, on: b)
                    try await pass(b)
                }
            }
            try await at(100_000) {
                for id in ["w", "x"] { try await delete(id, place, on: b) }
                try await pass(b)
                for _ in 1...2 {
                    try await pass(a, held: ["w"])
                    #expect(a.lastResult?.heldWritings.map(\.onServer) == [LampWritingPictureFault.ServerCopy.none])
                }
                // What could have gone out gives way to the later deletion.
                #expect(try await words(a, place) == ["w": Fault.missingLinked.text])
                try await pass(b)
                #expect(try await words(b, place) == [:])
                #expect(try serverRow("w", place, in: a.store) == nil)
                try await quiet(a, b)
            }
        }
    }

    /// A pass that stops after joining the ledgers makes no export to record
    /// the words, and a deletion made since names the same last save.
    @Test(arguments: Place.allCases)
    func aDeletionAfterAPassThatStoppedLeavesTheWords(in place: Place) async throws {
        try await pair(place) { a, b in
            func save(_ text: String, at second: Int) async throws {
                try await a.library.savePersonalDevotional(writing("w", text, in: place, at: start + second))
            }
            try await at(10) {
                try await save("First", at: 10)
                for client in [a, b, a] { try await pass(client) }
            }
            try await at(11) {
                try await save(Fault.missingLinked.text, at: 11)
                a.store.beforeRead(place.path) { throw URLError(.networkConnectionLost) }
                _ = try? await a.pass()
                // Without the failure this would be the test above.
                #expect(a.lastResult?.heldWritings.isEmpty != false)
            }
            try await at(100_000) {
                try await pass(b)
                try await delete("w", place, on: b)
                try await pass(b)
                try await pass(a, held: ["w"])
                #expect(try await words(a, place) == ["w": Fault.missingLinked.text])
                try await pass(b)
                #expect(try await words(b, place) == [:])
                try await quiet(a, b)
            }
        }
    }

    /// The same where the whole module was deleted. The words are rescued.
    @Test func aModuleDeletedBeforeTheFirstPassLeavesTheWords() async throws {
        try await pair(.module) { a, b in
            func save(_ id: String, _ text: String, at second: Int) async throws {
                try await a.library.savePersonalDevotional(writing(id, text, in: .module, at: start + second))
            }
            try await at(10) {
                for id in ["w", "x"] { try await save(id, "First", at: 10) }
                for client in [a, b, a] { try await pass(client) }
            }
            try await at(11) {
                try await save("w", Fault.anotherWriting.text, at: 11)
                try await save("x", "Offline", at: 11)
            }
            try await at(100_000) {
                try await b.library.deleteEditableModule(id: "daily")
                _ = try await b.pass()
                _ = try await a.pass()
                #expect(try await a.library.editableModule(id: "daily") == nil)
                let left = try await words(a).values.sorted()
                #expect(left == [Fault.anotherWriting.text])
                try await pass(a, held: ["w"])
                try await quiet(a, b)
            }
        }
    }

    /// Where the picture turns up: here once both versions have met, or on
    /// the server with theirs.
    nonisolated enum Arrival: CaseIterable, Sendable { case here, onTheServer }

    /// Words held for want of a file are whole again when it arrives, with no
    /// save to say so. They don't go over a later version they have met. One
    /// of the same second is an even disagreement: both devices keep their
    /// own words and have the other's aside.
    @Test(arguments: [(20, true), (20, false), (11, true), (11, false)], Arrival.allCases)
    func aPictureArrivingSendsNothingOverTheirVersion(
        _ history: (second: Int, passedFirst: Bool), at arrival: Arrival
    ) async throws {
        try await arrivesAfterTheirs(history, arrival, in: .collection)
        try await arrivesAfterTheirs(history, arrival, in: .module)
    }

    private func arrivesAfterTheirs(
        _ history: (second: Int, passedFirst: Bool), _ arrival: Arrival, in place: Place
    ) async throws {
        try await pair(place) { a, b in
            let theirs = "Theirs ![Sun](lamp-media://w/sun.png)"
            try await save("w", "First", in: place, at: start + 10, on: a)
            for client in [a, b] { try await pass(client) }
            try await save(.missingLinked, in: place, at: start + 11, on: a)
            if history.passedFirst { try await pass(a, held: ["w"]) }
            try await save("w", arrival == .here ? "Theirs" : theirs, in: place, at: start + history.second, on: b)
            if arrival == .onTheServer {
                // Theirs goes out with its picture, which comes down with it.
                _ = try self.place("sun.png", on: b)
            }
            try await pass(b)
            _ = try await a.pass()
            let aside = arrival == .here ? "Theirs" : theirs
            #expect(try await copyAside(a) == aside)
            if arrival == .here { _ = try self.place("sun.png", on: a) }
            for _ in 1...2 { for client in [a, b] { _ = try await client.pass() } }

            #expect(try await copyAside(a) == aside)
            #expect(try await words(a, place)["w"] == Fault.missingLinked.text)
            #expect(try await words(b, place)["w"] == aside)
            #expect(try Data(contentsOf: a.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")) == Data("sun".utf8))
            let sent = try serverRow("w", place, in: a.store)?.contentJSON
            if history.second == 20 {
                #expect(sent == aside)
                #expect(try await copyAside(b) == nil)
            } else {
                #expect(sent == Fault.missingLinked.text)
                #expect(try await copyAside(b) == Fault.missingLinked.text)
            }
            try await quiet(a, b)
        }
    }

    /// What isn't an entry can't be sent on or left out, so the writing waits
    /// with its list as it is.
    @Test(arguments: [#"["sun.png",\#(sun)]"#, "[null]", "[1]"], Place.allCases)
    func aListHoldingWhatIsNoEntryIsKeptWhole(list: String, in place: Place) async throws {
        try await pair(place) { a, b in
            _ = try self.place("sun.png", on: a)
            try await save("w", Fault.missingLinked.text, media: list, in: place, at: start + 10, on: a)
            try await pass(a, held: ["w"])
            #expect(a.lastResult?.heldWritings.first?.reason == .unreadableList)
            #expect(try serverRow("w", place, in: a.store) == nil)
            #expect(try await a.library.storedWriting(moduleID: place.moduleID, id: "w")?.mediaJSON == list)

            // One like it on the server is taken in and goes back as it came.
            var row = Row(id: "x", moduleID: place.publishedID, title: "x", contentJSON: "Theirs", created: start, lastModified: start + 20)
            row.mediaJSON = list
            try await seed([row], place, in: a.store)
            try await save("fine", "Fine", in: place, at: start + 20, on: a)
            _ = try await a.pass()
            #expect(try serverRow("x", place, in: a.store)?.mediaJSON == list)
            #expect(try serverRow("fine", place, in: a.store)?.contentJSON == "Fine")
        }
    }

    #if canImport(Darwin)
    /// Foundation reads this number here as an infinity, and stops the app if
    /// asked to write it.
    @Test func aListWithANumberOutOfRangeIsNeverWrittenBack() throws {
        let client = try Client()
        defer { client.remove() }
        let list = #"[{"id":"pic","type":"image","filename":"sun.png","mimeType":"image/png","size":-1e999}]"#
        let own = writing("w", Fault.missingLinked.text, media: list, at: start)
        #expect(LampMediaReference.list(fromJSON: list).isEmpty)
        #expect(LampSyncJSONComparison.sameValue(list, list))
        #expect(!LampSyncJSONComparison.sameValue(list, "[-1e999]"))
        #expect(throws: LampWebDAVCompatibilityError.self) { try LampPersonalWritingFile.rowAsWritten(for: own) }
        #expect(throws: LampPortableDevotionalMedia.MetadataError.self) {
            try LampPortableDevotionalMedia.appending(
                .init(type: .image, filename: "moon.png", mimeType: "image/png"), to: list
            )
        }
        _ = try place("sun.png", on: client)
        let files = LampRescueFiles(root: client.library.rootURL, staging: client.root, beforeMoving: nil)
        defer { files.discardUncommittedCopies() }
        #expect(try LampModuleRescue.copyWriting(own, using: files).droppedPictures)
    }
    #endif

    /// The person still has a later copy to choose about, so finding the
    /// picture doesn't undo the deletion made after it.
    @Test func aDeletedWaitingWritingStaysWhileALaterCopyIsAside() async throws {
        try await pair { a, b in
            try await at(10) {
                try await save("w", "First", at: start + 10, on: a)
                for client in [a, b] { try await pass(client) }
                try await save(.missingLinked, at: start + 11, on: a)
                try await pass(a, held: ["w"])
            }
            try await at(20) {
                try await save("w", "Later", at: start + 20, on: b)
                try await pass(b)
                _ = try await a.pass()
                try #require(try await a.library.pendingSyncConflicts().count == 1)
            }
            try await at(100_000) {
                try await b.library.deletePersonalDevotional(id: "w")
                try await pass(b)
                _ = try await a.pass()
                try #require(try await a.library.pendingSyncConflicts().count == 1)
                _ = try place("sun.png", on: a)
                for client in [a, b, a] { _ = try await client.pass() }
                #expect(try await words(a) == ["w": Fault.missingLinked.text])
                #expect(try await words(b) == [:])
                #expect(try serverRow(in: a.store) == nil)
                #expect(a.store.paths.filter { $0.contains("sun.png") } == [])
                for client in [a, b] {
                    #expect(try await client.library.writingDeletion(id: "w")?.isDeleted(itemModified: nil) == true)
                }
                try await quiet(a, b)
            }
        }
    }

    /// Saved again with its link still bad, a writing deleted elsewhere is
    /// back, though the other device has no row for it. Its presentation
    /// goes there once and stays.
    @Test(arguments: [true, false], Place.allCases)
    func aPresentationIsNotPassedBackAndForth(heardFirst: Bool, in place: Place) async throws {
        try await pair(place) { a, b in
            try await at(10) {
                try putBesideTheWriting(on: a)
                try await save("w", "First", in: place, at: start + 10, on: a)
                for client in [a, b, a, b] { try await pass(client) }
                try await save(.anotherWriting, in: place, at: start + 11, on: a)
                try await pass(a, held: ["w"])
            }
            try await at(100_000) {
                #expect(try besideTheWriting(b) == ["outline.md", "w", "Dawn"])
                try await delete("w", place, on: b)
                try await pass(b)
                #expect(try besideTheWriting(b) == [])
                if heardFirst { for _ in 1...2 { try await pass(a, held: ["w"]) } }
            }
            try await at(100_100) {
                // As the person saves it, which the deletion ledger records.
                try await a.library.savePersonalDevotional(
                    writing("w", "More. " + Fault.anotherWriting.text, in: place, at: start + 100_100)
                )
                try await pass(a, held: ["w"])
                try await pass(b)
                for _ in 1...3 { try await quiet(a, b) }
                #expect(try besideTheWriting(a) == ["outline.md", "w", "Dawn"])
                #expect(try LampPresentationDeckStore(rootURL: b.library.rootURL).decks().map(\.title) == ["Dawn"])
                #expect(try await words(a, place) == ["w": "More. " + Fault.anotherWriting.text])
            }
        }
    }

    private func delete(_ id: String, _ place: Place, on client: Client) async throws {
        switch place {
        case .collection: try await client.library.deletePersonalDevotional(id: id)
        case .module: try await client.library.deleteEditableModuleWriting(moduleID: place.moduleID, id: id)
        }
    }

    /// A document, marks and a presentation, as each device has them.
    private func besideTheWriting(_ client: Client) throws -> [String] {
        let documents = LampWritingDocumentStore(rootURL: client.documentsRoot)
        return try documents.documents(writingID: "w").map(\.name)
            + LampWritingReviewStore(rootURL: client.library.rootURL).writingIDs()
            + LampPresentationDeckStore(rootURL: client.library.rootURL).decks().map(\.title)
    }

    private func putBesideTheWriting(on client: Client) throws {
        let documents = LampWritingDocumentStore(rootURL: client.documentsRoot)
        try #require(try documents.write(Data("Outline".utf8), writingID: "w", name: "outline.md", replacing: nil))
        try LampWritingReviewStore(rootURL: client.library.rootURL)
            .save(LampWritingReview(writingID: "w").markingAssistantChange(from: "old", to: "new"))
        var deck = LampPresentationDeck(title: "Dawn", slides: [
            .init(layout: .scripture, blocks: [.init(kind: .title, text: "Dawn")])
        ])
        deck.source = .init(kind: .writing, id: "w")
        let files = [
            try LampPresentationDeckStore(rootURL: client.library.rootURL).save(deck),
            try documents.url(writingID: "w", name: "outline.md"),
        ]
        for file in files {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: TimeInterval(start + 10))], ofItemAtPath: file.path
            )
        }
    }

    private func at<T>(_ second: Int, _ work: () async throws -> T) async throws -> T {
        try await LampLibrary.$fixedMilliseconds.withValue(Int64(start + second) * 1_000, operation: work)
    }

    /// What another device deleted was an earlier version. The words here
    /// stay, on this device alone.
    @Test(arguments: Place.allCases) func waitingWordsOutliveADeletionElsewhere(in place: Place) async throws {
        try await pair(place) { a, b in
            let media = a.library.rootURL.appendingPathComponent("Media/Devotionals/w/moon.png")
            let text = Fault.anotherWriting.text + " ![Moon](lamp-media://w/moon.png)"
            try await at(10) {
                _ = try self.place("moon.png", on: a)
                try putBesideTheWriting(on: a)
                for id in ["w", "x"] {
                    try await save(id, id == "w" ? "First ![Moon](lamp-media://w/moon.png)" : "First", in: place, at: start + 10, on: a)
                }
                for client in [a, b, a] { try await pass(client) }
            }
            try await at(20) {
                try await save("w", text, in: place, at: start + 20, on: a)
                for client in [a, b] { try await pass(client, held: client === a ? ["w"] : []) }
            }
            #expect(a.lastResult?.heldWritings.map(\.onServer) == [.earlier])
            let day = 100_000
            try await at(day) {
                #expect(try besideTheWriting(b) == ["outline.md", "w", "Dawn"])
                for id in ["w", "x"] { try await delete(id, place, on: b) }
                try await pass(b)
                for _ in 1...3 {
                    try await pass(a, held: ["w"])
                    #expect(a.lastResult?.heldWritings.map(\.onServer) == [LampWritingPictureFault.ServerCopy.none])
                    try await pass(b)
                }
                #expect(try await words(a, place) == ["w": text])
                #expect(try Data(contentsOf: media) == Data("sun".utf8))
                #expect(try await words(b, place) == [:])
                #expect(try serverRow("w", place, in: a.store) == nil)
                #expect(try besideTheWriting(a) == ["outline.md", "w", "Dawn"])
                #expect(try besideTheWriting(b) == [])
                #expect(a.store.paths.filter { path in
                    ["moon", "outline", "Presentations/", "WritingReview/"].contains { path.contains($0) }
                } == [])
                try await quiet(a, b)
            }
            // Mended, it goes everywhere again, picture and all.
            try await at(day + 10) {
                try await save("w", "Mended ![Moon](lamp-media://w/moon.png)", in: place, at: start + day + 10, on: a)
                // Its other files follow the row, a pass later.
                for client in [a, b, b] { try await pass(client) }
                #expect(try await words(b, place) == ["w": "Mended ![Moon](lamp-media://w/moon.png)"])
                #expect(try Data(contentsOf: b.library.rootURL.appendingPathComponent("Media/Devotionals/w/moon.png")) == Data("sun".utf8))
                #expect(try besideTheWriting(b) == ["outline.md", "w", "Dawn"])
                try await quiet(a, b)
            }
            // And now that the server has had it, a deletion takes it as any other.
            try await at(day * 2) {
                try await delete("w", place, on: b)
                for client in [b, a, a] { _ = try await client.pass() }
                #expect(try await words(a, place) == [:])
                #expect(try besideTheWriting(a) == [])
                try await quiet(a, b)
            }
        }
    }

    /// Sent words that merely come from a row with a bad link here are no
    /// one's to keep.
    @Test func aRowPassedOnGoesWithItsDeletion() async throws {
        try await pair { a, b in
            try await at(10) {
                try await seed([phoneRow(.anotherWriting)], in: a.store)
                for client in [a, b] { try await pass(client) }
                try await save("mine", "Mine", at: start + 10, on: a)
                for client in [a, b] { try await pass(client) }
            }
            try await at(100_000) {
                try await b.library.deletePersonalDevotional(id: "w")
                for client in [b, a] { try await pass(client) }
                #expect(try await words(a) == ["mine": "Mine"])
                try await quiet(a, b)
            }
        }
    }

    /// The picture turns up after the deletion: whole again, it goes back out.
    @Test func aDeletedWaitingWritingReturnsOnceItsPictureIsFound() async throws {
        try await pair { a, b in
            try await at(10) {
                try await save("w", "First", at: start + 10, on: a)
                for client in [a, b] { try await pass(client) }
                try await save(.missingLinked, at: start + 11, on: a)
                try await pass(a, held: ["w"])
            }
            try await at(100_000) {
                try await b.library.deletePersonalDevotional(id: "w")
                for client in [b, a] { try await pass(client, held: client === a ? ["w"] : []) }
                _ = try place("sun.png", on: a)
                for client in [a, b] { try await pass(client) }
                #expect(try await words(b) == ["w": Fault.missingLinked.text])
                #expect(try await words(a) == ["w": Fault.missingLinked.text])
                try await quiet(a, b)
            }
        }
    }

    @Test(arguments: Place.allCases) func aDeletionMadeHereStillTakesWaitingWords(in place: Place) async throws {
        try await pair(place) { a, b in
            try await at(10) {
                try await save("w", "First", in: place, at: start + 10, on: a)
                for client in [a, b] { try await pass(client) }
                try await save(.anotherWriting, in: place, at: start + 11, on: a)
                try await pass(a, held: ["w"])
            }
            try await at(100_000) {
                try await delete("w", place, on: a)
                for client in [a, b] {
                    try await pass(client)
                    #expect(try await words(client, place) == [:])
                }
                try await quiet(a, b)
            }
            // A writing that takes the ID later doesn't wait in its place, so
            // it gives way to a later save as any other does.
            try await at(100_200) {
                try await save("w", "Here", in: place, at: start + 100_100, on: a)
                try await save("w", "There", in: place, at: start + 100_200, on: b)
                for client in [b, a] { try await pass(client) }
                #expect(try await words(a, place) == ["w": "There"])
            }
        }
    }

    /// Rows agreed with the server go when their module does. Words still
    /// waiting were never agreed, so they are rescued. On its own, a waiting
    /// writing leaves a file that matches the server's to the byte.
    @Test(arguments: [false, true]) func wordsStillWaitingOutliveTheirModule(alone: Bool) async throws {
        try await pair(.module) { a, b in
            let day = Int64(start) * 1_000
            try await LampLibrary.$fixedMilliseconds.withValue(day + 20_000) {
                try await save(.anotherWriting, in: .module, at: start + 20, on: a)
                if !alone { try await save("fine", "Fine", in: .module, at: start + 20, on: a) }
                for client in [a, b, a] { try await pass(client, held: client === a ? ["w"] : []) }
                try await quiet(a, b)
                #expect(try await a.library.agreedItems(moduleID: "daily")?.seconds
                    == (alone ? [:] : [LampExactID("fine"): start + 20]))
            }
            try await LampLibrary.$fixedMilliseconds.withValue(day + 90_000_000) {
                try await b.library.deleteEditableModule(id: "daily")
                _ = try await b.pass()
                _ = try await a.pass()
                #expect(try await a.library.editableModule(id: "daily") == nil)
                #expect(try await Array(words(a).values) == [Fault.anotherWriting.text])
            }
        }
    }

    /// The module's deletion covers both writings, since the other device
    /// had both. An ordinary edit from before it goes. The words it never
    /// saw are rescued into My Writing.
    @Test func aModulesDeletionTakesAnOfflineEditAndLeavesWaitingWords() async throws {
        try await pair(.module) { a, b in
            try await at(10) {
                for id in ["w", "x"] { try await save(id, "First", in: .module, at: start + 10, on: a) }
                for client in [a, b, a] { try await pass(client) }
            }
            try await at(20) {
                try await save(.anotherWriting, in: .module, at: start + 20, on: a)
                try await pass(a, held: ["w"])
                try await save("x", "Offline", in: .module, at: start + 20, on: a)
            }
            try await at(100_000) {
                try await b.library.deleteEditableModule(id: "daily")
                _ = try await b.pass()
                _ = try await a.pass()
                #expect(try await a.library.editableModule(id: "daily") == nil)
                #expect(try await Array(words(a).values) == [Fault.anotherWriting.text])
                try await pass(a, held: ["w"])
                try await pass(b)
                #expect(try await words(b) == [:])
                try await quiet(a, b)
            }
        }
    }

    // MARK: - Sending it by itself

    @Test(arguments: Place.allCases) func aPictureThatArrivesHereSendsItsWriting(in place: Place) async throws {
        try await pair(place) { a, b in
            try await save(.missingLinked, in: place, at: start + 10, on: a)
            try await pass(a, held: ["w"])
            _ = try self.place("sun.png", on: a)
            try await pass(a)
            try await pass(b)
            #expect(try await words(b, place) == ["w": Fault.missingLinked.text])
            #expect(try Data(contentsOf: b.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")) == Data("sun".utf8))
            try await quiet(a, b)
        }
    }

    /// Nothing to tell anyone: the picture comes down in the same pass.
    @Test func aPictureOnlyTheServerHasNeedsNobody() async throws {
        try await pair { a, _ in
            try await save(.missingLinked, at: start + 10, on: a)
            let file = try place("sun.png", on: a)
            try await pass(a)
            try FileManager.default.removeItem(at: file)
            try await save("w", "More. " + Fault.missingLinked.text, at: start + 20, on: a)
            // One that couldn't be fetched is a failure, not a lost picture.
            a.store.beforeDownload("WritingMedia/writing/w/sun.png") { throw CocoaError(.fileReadUnknown) }
            _ = try await a.pass()
            #expect(a.lastOutcome?.failures.count == 1)
            #expect(a.lastResult?.heldWritings.isEmpty == true)
            try await pass(a)
            #expect(try Data(contentsOf: file) == Data("sun".utf8))
            // It came too late for this pass to send its writing.
            #expect(a.lastResult?.needsAnotherPass == true)
            try await pass(a)
            #expect(a.lastResult?.needsAnotherPass == false)
            #expect(try serverRow(in: a.store)?.contentJSON == "More. " + Fault.missingLinked.text)
        }
    }

    /// The library still names the picture, but no one has it any more.
    @Test(arguments: Place.allCases) func aPictureGoneFromEverywhereIsReported(in place: Place) async throws {
        try await pair(place) { a, _ in
            try await save(.missingLinked, in: place, at: start + 10, on: a)
            let file = try self.place("sun.png", on: a)
            try await pass(a)
            try FileManager.default.removeItem(at: file)
            try await a.store.delete(path: "WritingMedia/\(place.publishedID)/w/sun.png", condition: .unconditional)
            // With nothing new to send, there is nothing to say of it.
            try await pass(a)
            #expect(a.lastResult?.passedOnWritings.map(\.title) == ["w"])
            try await save("w", "More. " + Fault.missingLinked.text, in: place, at: start + 20, on: a)
            for _ in 1...3 {
                try await pass(a, held: ["w"])
                #expect(a.lastResult?.needsAnotherPass == false)
            }
        }
    }

    // MARK: - Taking one in

    /// A row in full, with the columns only the phone fills.
    private func phoneRow(_ fault: Fault) -> Row {
        Row(id: "w", moduleID: "writing", title: "w", seriesID: "s-1", seriesName: "Series", seriesOrder: 2,
            summaryJSON: #"{"annotations":[],"text":"Short"}"#, contentJSON: fault.text, relatedIDs: "x,y",
            created: start, lastModified: start + 10, subscriptionID: "sub", isReadOnly: 0, mediaJSON: fault.media)
    }

    @Test(arguments: Fault.allCases, Place.allCases)
    func aRowFromTheServerGoesBackAsItCame(_ fault: Fault, in place: Place) async throws {
        try await pair(place) { a, b in
            var row = phoneRow(fault)
            row.moduleID = place.publishedID
            try await seed([row], place, in: a.store)
            try await pass(a)
            #expect(a.lastResult?.passedOnWritings.map(\.title) == ["w"])
            #expect(a.lastResult?.gaps.isEmpty == true)
            #expect(try await words(a, place) == ["w": fault.text])
            #expect(try serverRow("w", place, in: a.store) == row)
            try await a.expectQuietPass()
            #expect(a.lastResult?.passedOnWritings.map(\.title) == ["w"])
            #expect(a.lastResult?.gaps.isEmpty == true)

            try await save("mine", "Mine", in: place, at: start + 20, on: a)
            try await pass(a)
            #expect(try serverRow("w", place, in: a.store) == row)
            // Both sides changed.
            try await pass(b)
            try await save("theirs", "Theirs", in: place, at: start + 30, on: b)
            try await pass(b)
            try await save("mine", "Mine too", in: place, at: start + 30, on: a)
            try await pass(a)
            #expect(try serverRow("w", place, in: a.store) == row)
            try await pass(b)
            #expect(try await words(b, place) == ["w": fault.text, "mine": "Mine too", "theirs": "Theirs"])
            try await quiet(a, b)
        }
    }

    /// One device holds the picture and the other can't get it. Neither
    /// takes it off the list, and they come to rest.
    @Test func aDeviceMissingThePictureLeavesItListed() async throws {
        try await pair { a, b in
            try await save(.missingLinked, at: start + 10, on: a)
            _ = try place("sun.png", on: a)
            try await pass(a)
            let row = try #require(try serverRow(in: a.store))
            #expect(try LampPortableDevotionalMedia.filenames(in: row.mediaJSON) == ["sun.png"])
            try await pass(b)
            // Lost on b, and from the server by hand.
            try FileManager.default.removeItem(at: b.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png"))
            try await a.store.delete(path: "WritingMedia/writing/w/sun.png", condition: .unconditional)
            for round in 1...3 {
                try await save("theirs", "Theirs \(round)", at: start + 20 + round, on: b)
                try await pass(b)
                #expect(try serverRow(in: a.store) == row)
                try await save("mine", "Mine \(round)", at: start + 20 + round, on: a)
                try await pass(a)
                #expect(try serverRow(in: a.store) == row)
                try await pass(b)
            }
            for client in [a, b] {
                #expect(try await client.library.personalDevotional(id: "w")?.mediaJSON == row.mediaJSON)
            }
            try await quiet(a, b)
        }
    }

    @Test func aPictureLostHereIsNotTakenAnywhereElse() async throws {
        try await pair { a, b in
            try await save(.missingLinked, at: start + 10, on: a)
            let here = try place("sun.png", on: a)
            try await pass(a)
            try await pass(b)
            let there = b.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")
            let listed = try await b.library.personalDevotional(id: "w")?.mediaJSON
            try FileManager.default.removeItem(at: here)
            try await save("mine", "Mine", at: start + 20, on: a)
            try await pass(a)
            #expect(try Data(contentsOf: here) == Data("sun".utf8))
            #expect(a.store.body(at: "WritingMedia/writing/w/sun.png") == Data("sun".utf8))
            try await pass(b)
            #expect(try Data(contentsOf: there) == Data("sun".utf8))
            #expect(try await b.library.personalDevotional(id: "w")?.mediaJSON == listed)
            #expect(try await words(b)["mine"] == "Mine")
        }
    }

    @Test func aPictureThatReachesTheServerLaterIsFetched() async throws {
        try await pair { a, b in
            let sent = writing("w", Fault.missingListed.text, media: Fault.missingListed.media, at: start + 10)
            try await seed([LampPersonalWritingFile.rowAsWritten(for: sent, moduleID: "writing")], in: a.store)
            for client in [a, b, b] { try await pass(client) }
            #expect(b.lastResult?.passedOnWritings.map(\.missingFiles) == [["sun.png"]])
            let revision = try await a.store.revision(path: Place.collection.path)
            _ = try place("sun.png", on: a)
            try await pass(a)
            #expect(try await a.store.revision(path: Place.collection.path) == revision)
            try await pass(b)
            #expect(try Data(contentsOf: b.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")) == Data("sun".utf8))
            #expect(b.lastResult?.passedOnWritings.isEmpty == false)
            try await pass(b)
            #expect(b.lastResult?.passedOnWritings.isEmpty == true)
        }
    }

    // MARK: - What still stops

    private final class FaultyStore: MemoryStore, @unchecked Sendable {
        enum Answer { case fails, absent, unversioned, body(Data, String) }
        struct Refused: LocalizedError { var errorDescription: String? { "The server refused it." } }
        private let answers = NSLock()
        private var next: [String: Answer] = [:]
        func answer(_ path: String, _ answer: Answer?) { answers.withLock { next[path] = answer } }
        override func read(path: String) async throws -> LampSyncRemoteFile? {
            switch answers.withLock({ next[path] }) {
            case .fails: throw Refused()
            case .absent: return nil
            case .unversioned: return try await super.read(path: path).map { LampSyncRemoteFile(data: $0.data, revision: nil) }
            case .body(let data, let revision): return LampSyncRemoteFile(data: data, revision: revision)
            case nil: return try await super.read(path: path)
            }
        }
    }

    /// Only a server without the file lets the import go on. One that lists
    /// it but doesn't give it, or gives an error, is asked again.
    @Test(arguments: [false, true], Place.allCases)
    func aPictureTheServerFailsToGiveIsStillAFailure(isListed: Bool, in place: Place) async throws {
        let store = FaultyStore()
        try await pair(place, store: store) { a, b in
            let picture = "WritingMedia/\(place.publishedID)/w/sun.png"
            try await save(.missingLinked, in: place, at: start + 10, on: b)
            _ = try self.place("sun.png", on: b)
            try await pass(b)
            store.answer(picture, isListed ? .absent : .fails)
            _ = try await a.pass()
            #expect(a.lastOutcome?.failures.contains { $0.hasPrefix(place.path + ": ") } == true)
            #expect(a.record(place.path)?.installedRevision != (try await store.revision(path: place.path)))
            store.answer(picture, nil)
            _ = try await a.pass()
            #expect(try Data(contentsOf: a.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")) == Data("sun".utf8))
            for client in [a, b] { try await pass(client) }
            try await quiet(a, b)
        }
    }

    /// A server can answer with a copy older than its own listing. The row
    /// in it must not go up over the one that is there now.
    @Test(arguments: Place.allCases) func anOutOfDateAnswerIsNeverSentBack(in place: Place) async throws {
        let store = FaultyStore()
        try await pair(place, store: store) { a, _ in
            try await save("w", "First", in: place, at: start + 10, on: a)
            try await pass(a)
            let old = try #require(try await store.read(path: place.path))
            try await save("w", "Second", in: place, at: start + 20, on: a)
            try await pass(a)
            let row = try #require(try serverRow("w", place, in: store))

            try await save(.anotherWriting, in: place, at: start + 30, on: a)
            try await save("fine", "Fine", in: place, at: start + 30, on: a)
            store.answer(place.path, .body(old.data, try #require(old.revision)))
            for _ in 1...3 {
                _ = try await a.pass()
                #expect(try serverRow("w", place, in: store) == row)
                #expect(a.lastResult?.needsAnotherPass == true)
            }
            store.answer(place.path, nil)
            try await pass(a, held: ["w"])
            #expect(try serverRow("w", place, in: store) == row)
            #expect(try serverRow("fine", place, in: store)?.contentJSON == "Fine")
            #expect(a.lastResult?.needsAnotherPass == false)
        }
    }

    /// Some servers name no revision with a file. What was last agreed can
    /// then be told by its bytes.
    @Test(arguments: Place.allCases) func aServerThatNamesNoRevisionStillTakesTheOthers(in place: Place) async throws {
        let store = FaultyStore()
        try await pair(place, store: store) { a, _ in
            try await save("w", "First", in: place, at: start + 10, on: a)
            try await pass(a)
            let row = try #require(try serverRow("w", place, in: store))
            store.answer(place.path, .unversioned)
            for round in 1...2 {
                try await save(.anotherWriting, in: place, at: start + 20 + round, on: a)
                try await save("fine", "Fine \(round)", in: place, at: start + 20 + round, on: a)
                try await pass(a, held: ["w"])
                #expect(a.lastResult?.needsAnotherPass == false)
                #expect(try serverRow("w", place, in: store) == row)
                #expect(try serverRow("fine", place, in: store)?.contentJSON == "Fine \(round)")
            }
        }
    }

    @Test(arguments: [false, true], Place.allCases)
    func aServerCopyThatCannotBeReadStopsOnlyThatFile(isMissing: Bool, in place: Place) async throws {
        let store = FaultyStore()
        try await pair(place, store: store) { a, _ in
            try await save("w", "First", in: place, at: start + 10, on: a)
            try await pass(a)
            let body = store.body(at: place.path)
            try await save(.anotherWriting, in: place, at: start + 20, on: a)
            try await save("fine", "Fine", in: place, at: start + 20, on: a)
            try await a.library.setPersonalVerseNote(reference: 1_001_001, content: "Note")
            store.answer(place.path, isMissing ? .absent : .fails)
            _ = try await a.pass()
            let failures = try #require(a.lastOutcome?.failures)
            #expect(failures.count == 1 && failures.first?.hasPrefix("\(place.path): A writing here can’t go out yet") == true)
            #expect(store.body(at: place.path) == body)
            #expect(a.lastOutcome?.uploaded == ["Notes/notes.lamp"])
            store.answer(place.path, nil)
            try await pass(a, held: ["w"])
        }
    }

    @Test func aWaitingWritingDoesNotDownloadTheCollectionEveryPass() async throws {
        try await pair { a, _ in
            try await save("w", "First", at: start + 10, on: a)
            try await pass(a)
            try await save(.anotherWriting, at: start + 20, on: a)
            try await pass(a, held: ["w"])
            let reads = a.store.reads(of: Place.collection.path)
            let compiles = await a.library.personalArchiveCompiles
            try await pass(a, held: ["w"])
            #expect(a.store.reads(of: Place.collection.path) == reads)
            #expect(await a.library.personalArchiveCompiles == compiles)
            // Nor does each save while it waits.
            for round in 1...3 {
                try await save("fine", "Fine \(round)", at: start + 30 + round, on: a)
                try await pass(a, held: ["w"])
                #expect(try serverRow("fine", in: a.store)?.contentJSON == "Fine \(round)")
            }
            #expect(a.store.reads(of: Place.collection.path) == reads)
        }
    }

    /// The picture is lost everywhere. The writing's list was only ever made
    /// from its links as it went out, so nothing of it is waiting.
    @Test func wordsTheServerHasDoNotWaitForWantOfAList() async throws {
        try await pair { a, _ in
            try await save(.missingLinked, at: start + 10, on: a)
            let file = try place("sun.png", on: a)
            try await pass(a)
            #expect(try await a.library.personalDevotional(id: "w")?.mediaJSON == nil)
            try FileManager.default.removeItem(at: file)
            try await a.store.delete(path: "WritingMedia/writing/w/sun.png", condition: .unconditional)
            try await save("fine", "Fine", at: start + 20, on: a)
            try await pass(a)
            #expect(a.lastResult?.passedOnWritings.map(\.title) == ["w"])
        }
    }

    /// What an app asks before it lets another device answer for a writing.
    @Test(arguments: Place.allCases) func oneWaitingWritingDoesNotMakeTheOthersUnsent(in place: Place) async throws {
        try await pair(place) { a, _ in
            func unsent(_ id: String) async throws -> Bool {
                try await a.library.isWritingUnsent(
                    id, inModule: place.moduleID, agreedDigest: a.record(place.path)?.uploadedDigest
                )
            }
            try await save("fine", "Fine", in: place, at: start + 10, on: a)
            #expect(try await unsent("fine"))
            try await pass(a)
            #expect(try await !unsent("fine"))
            try await save(.anotherWriting, in: place, at: start + 20, on: a)
            #expect(try await unsent("w"))
            try await pass(a, held: ["w"])
            #expect(try await unsent("w"))
            #expect(try await !unsent("fine"))
            try await save("fine", "Finer", in: place, at: start + 30, on: a)
            #expect(try await unsent("fine"))
        }
    }

    // MARK: - What the person is told

    @Test func eachMessageNamesTheTroubleAndWhatMendsIt() throws {
        let client = try Client()
        defer { client.remove() }
        _ = try place("moon.png", on: client)
        func said(_ text: String, media: String? = nil, _ onServer: LampWritingPictureFault.ServerCopy? = LampWritingPictureFault.ServerCopy.none) throws -> (String, String) {
            var own = writing("w", text, media: media, at: start)
            own = LampDevotional(id: "w", moduleID: own.moduleID, moduleName: "", title: "Lent", content: text, mediaJSON: media,
                                 created: own.created, lastModified: own.lastModified)
            do {
                _ = try LampPersonalWritingFile.row(for: own, normalizingMediaIn: client.library.rootURL)
                Issue.record("Nothing wrong with \(text)")
                return ("", "")
            } catch {
                var fault = LampWritingPictureFault(own, error: error, mediaRootURL: client.library.rootURL)
                let left = fault.leftOut
                fault.onServer = onServer
                let four = LampWritingPictureFault.waitingLines(Array(repeating: fault, count: 4))
                #expect(four == Array(repeating: fault.waitingToSync, count: 3) + ["1 more writing is waiting."])
                #expect(LampWritingPictureFault.waitingLines(Array(repeating: fault, count: 5)).last == "2 more writings are waiting.")
                #expect(LampWritingPictureFault.waitingLines(Array(repeating: fault, count: 3)).count == 3)
                return (fault.waitingToSync, left)
            }
        }
        let other = try said("![Sun](lamp-media://other/the%20sun.png \"Dawn\")", .earlier)
        #expect(other.0 == "“Lent” is waiting to sync. It links to another writing’s picture, “the sun.png”. "
            + "Take the link out, and add the picture to this writing if you want it here. "
            + "Your other devices still show the earlier version.")
        #expect(other.1 == "“Lent” was included, but it links to another writing’s picture, “the sun.png”.")
        #expect(try said("![Sun](lamp-media://w/sun.png)").0 == "“Lent” is waiting to sync. "
            + "Its file “sun.png” can’t be found here or on the server. Take it out, and add it again if you have it. The writing is only on this device.")
        #expect(try said("![Sun](lamp-media://w/sun.png)").1 == "“Lent” was included, but its file “sun.png” can’t be found.")
        // Taken out of the words, a listed file would still be missing.
        #expect(try said("![Sun](media/pic)", media: Fault.missingListed.media).0.contains(
            "can’t be found here or on the server. Copy its words into a new writing and add the pictures there."
        ))
        #expect(try said("![Sun](lamp-media://w)", .later).0 == "“Lent” is waiting to sync. Lamp can’t follow this link in it: `lamp-media://w`. "
            + "Take it out and add the picture again. Your other devices show a version saved later.")
        #expect(try said("![Moon](lamp-media://w/moon.png \"Night\")").0.contains(
            "Older versions of Lamp can’t read a picture link with a title: `lamp-media://w/moon.png \"Night\"`. Take it out and add the picture again."
        ))
        #expect(try said("Words", media: Fault.unreadableList.media).0.contains(
            "Its list of pictures can’t be read. Copy its words into a new writing and add the pictures there."
        ))
        let long = try said("![Sun](lamp-media://w/a/" + String(repeating: "b", count: 200) + ".png)").0
        #expect(long.contains("`lamp-media://w/a/bbb") && long.contains("b…`") && long.count < 230)
    }

    /// One bad link used to hide the writing's own pictures too.
    @Test func itsOtherPicturesAreStillFound() throws {
        let client = try Client()
        defer { client.remove() }
        _ = try place("moon.png", on: client)
        let text = Fault.anotherWriting.text + " ![Moon](lamp-media://w/moon.png)"
        let files = LampSyncLocalFiles.devotionalMedia(
            for: [writing("w", text, at: start)], remoteModuleID: "writing", inLibraryAt: client.library.rootURL
        )
        #expect(files.candidates.map(\.path) == ["WritingMedia/writing/w/moon.png"])
        #expect(files.missing.isEmpty)
    }

    // MARK: - Files a person asks for

    @Test(arguments: Fault.allCases) func aBackupAndAnExportKeepTheWords(_ fault: Fault) async throws {
        let a = try Client(), b = try Client(), c = try Client()
        defer { a.remove(); b.remove(); c.remove() }
        try await a.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: 1)
        try await save("w", fault.text, media: fault.media, in: .module, at: start, on: a)
        try await save("mine", fault.text, media: fault.media, at: start, on: a)
        let file = a.root.appendingPathComponent("daily.lamp"), backup = a.root.appendingPathComponent("Backup")
        let faults = try await a.library.exportModuleAsWritten(moduleID: "daily", format: .lamp, to: file)
        #expect(faults.map(\.title) == ["w"])
        #expect(faults.first?.reason == fault.reason)
        let alone = a.root.appendingPathComponent("writing.lamp")
        let mine = try await a.library.exportPersonalModule(.writing, format: .lamp, to: alone)
        #expect(mine.map(\.title) == ["mine"])
        #expect(try await a.library.exportPortableBackup(to: backup).pictureFaults.map(\.title) == ["w", "mine"])

        try await b.library.importEditableModule(from: file)
        _ = try await c.library.restorePortableBackup(from: backup)
        for client in [b, c] {
            let held = try #require(try await client.library.storedWritings(moduleID: "daily").first)
            #expect(held.content == fault.text)
            #expect(LampSyncJSONComparison.sameValue(held.mediaJSON, fault.media) || fault == .missingLinked)
        }
        #expect(try await words(c) == ["mine": fault.text])
    }

    /// For sharing one writing: what the whole module's export says of it.
    @Test(arguments: Fault.allCases, Place.allCases)
    func oneWritingsFaultIsTheOneItsModulesExportGives(_ fault: Fault, in place: Place) async throws {
        try await pair { a, _ in
            let library = a.library
            for id in ["daily", "other"] {
                try await library.createEditableModule(kind: .devotional, name: id, id: id, renamedAt: 1)
            }
            let accented = "caf\u{e9}", decomposed = "cafe\u{301}"
            try await save(fault, in: place, at: start + 10, on: a)
            try await save(accented, Fault.anotherWriting.text, in: place, at: start + 10, on: a)
            try await save("whole", "Words ![Sun](lamp-media://whole/sun.png)", in: place, at: start + 10, on: a)
            _ = try self.place("sun.png", for: "whole", on: a)
            // Another module's, whose IDs differ only in case or in accents.
            // No save makes one, but an older library can hold it.
            for id in ["W", decomposed] {
                try await save("new", "Fine", in: .module, at: start + 10, on: a)
                try await DatabaseQueue(path: LampLibrary.userDatabaseURL(inLibraryAt: library.rootURL).path).write {
                    try $0.execute(
                        sql: "UPDATE personal_devotionals SET id = ?, module_id = 'other' WHERE id = 'new'", arguments: [id]
                    )
                }
            }

            let file = a.root.appendingPathComponent("export.lamp")
            let exported = switch place {
            case .collection: try await library.exportPersonalModule(.writing, format: .lamp, to: file)
            case .module: try await library.exportModuleAsWritten(moduleID: "daily", format: .lamp, to: file)
            }
            let found = try #require(try await library.pictureFault(ofWriting: "w", inModule: place.moduleID))
            #expect(found.reason == fault.reason && found.onServer == nil)
            #expect(try await library.pictureFault(ofWriting: accented, inModule: place.moduleID)?.reason == .anotherWriting)
            for writing in try await library.storedWritings(moduleID: place.moduleID) {
                #expect(try await library.pictureFault(ofWriting: writing.id, inModule: place.moduleID)
                    == exported.first { LampExactID.same($0.id, writing.id) })
            }
            #expect(try await library.pictureFault(ofWriting: "whole", inModule: place.moduleID) == nil)
            for (id, module) in [("W", "other"), (decomposed, "other"), ("w", "other"), ("W", place.moduleID),
                                 (decomposed, place.moduleID), ("gone", place.moduleID), ("w", "gone"), ("w", place.moduleID.uppercased())] {
                #expect(try await library.pictureFault(ofWriting: id, inModule: module) == nil)
            }
        }
    }

    /// The check the phone makes before it moves a store across is not relaxed.
    @Test(arguments: Fault.allCases) func theStrictFilesStillRefuse(_ fault: Fault) async throws {
        let a = try Client()
        defer { a.remove() }
        try await a.library.createEditableModule(kind: .devotional, name: "Daily", id: "daily", renamedAt: 1)
        try await save(fault, in: .module, at: start, on: a)
        try await save("mine", fault.text, media: fault.media, at: start, on: a)
        // Nor does a pass's own file answer for it.
        try await pass(a, held: ["w", "mine"])
        await #expect(throws: (any Error).self) {
            try await a.library.exportModule(moduleID: "daily", format: .lamp, to: a.root.appendingPathComponent("x.lamp"))
        }
        await #expect(throws: (any Error).self) { try await a.library.editableModuleArchive(id: "daily") }
        await #expect(throws: (any Error).self) { try await a.library.personalArchive(.writing, moduleID: "writing") }
    }

    // MARK: - Reading the links

    @Test func aWritingsOwnLinksAreReadWithoutTheirTitles() {
        let text = """
            ![Sun](lamp-media://w/sun.png "Dawn") [Talk](lamp-media://w/talk.m4a) ![Sun](lamp-media://w/sun.png)
            ![Other](lamp-media://other/a.png) ![None](lamp-media://w) ![Up](lamp-media://w/../b.png) ![Deep](lamp-media://w/c/d.png)
            """
        let found = LampPortableDevotionalMedia.ownReferences(in: text, devotionalID: "w")
        #expect(found.map(\.filename) == ["sun.png", "talk.m4a"])
        #expect(found.map(\.id) == ["lamp-media://w/sun.png", "lamp-media://w/talk.m4a"])
    }

    @Test func aTitledLinkIntoAnotherLibraryIsRefusedOnImport() {
        func problems(_ text: String) -> Int {
            var candidate = LampWritingImport.Candidate(
                key: "w", path: "w.md", writing: writing("w", text, at: start), writingID: "w", idDerived: false, title: "w"
            )
            LampWritingImport.check(&candidate)
            return candidate.errors.count
        }
        #expect(problems(Fault.titled.text) == problems(Fault.anotherWriting.text))
        #expect(problems(Fault.titled.text) == problems("Words") + 1)
        #expect(problems(Fault.shownAsCode.text) == problems("Words"))
    }

    // MARK: - Once every device accepts them

    private func asWritten(_ work: () async throws -> Void) async throws {
        try await LampSyncLibrarySide.$publishesWritingsAsWritten.withValue(true, operation: work)
    }

    @Test(arguments: Fault.allCases, Place.allCases)
    func theWordsGoOutAsWritten(_ fault: Fault, in place: Place) async throws {
        try await asWritten {
            try await pair(place) { a, b in
                // A list that can't be read can't be added to, so it still waits.
                let sent = fault != .unreadableList
                try await save(fault, in: place, at: start + 10, on: a)
                try await save("fine", "Fine", in: place, at: start + 10, on: a)
                try await pass(a, held: sent ? [] : ["w"])
                try await pass(b)
                #expect(try await words(b, place) == (sent ? ["w": fault.text, "fine": "Fine"] : ["fine": "Fine"]))
                #expect(try serverRow("w", place, in: a.store)?.contentJSON == (sent ? fault.text : nil))
                try await save("theirs", "Theirs", in: place, at: start + 20, on: b)
                try await pass(b)
                try await pass(a, held: sent ? [] : ["w"])
                #expect(try await words(a, place) == ["w": fault.text, "fine": "Fine", "theirs": "Theirs"])
                try await quiet(a, b)
            }
        }
    }

    /// What goes out can't depend on which files a device happens to hold.
    @Test func theListIsTheSameWithAndWithoutThePicture() throws {
        let client = try Client()
        defer { client.remove() }
        let own = writing("w", Fault.missingLinked.text, media: Fault.missingListed.media, at: start)
        let without = try LampPersonalWritingFile.rowAsWritten(for: own)
        _ = try place("sun.png", on: client)
        #expect(try LampPersonalWritingFile.row(for: own, normalizingMediaIn: client.library.rootURL) == without)
        #expect(try LampPortableDevotionalMedia.filenames(in: without.mediaJSON) == ["sun.png", "sun.png"])
    }
}
