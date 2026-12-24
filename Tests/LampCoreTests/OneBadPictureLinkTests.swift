import Foundation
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

    private let start = 1_700_000_000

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

    /// A later save elsewhere still wins, as it does over any writing.
    @Test func aLaterSaveElsewhereReplacesAWaitingWriting() async throws {
        try await pair { a, b in
            try await save("w", "First", at: start + 10, on: a)
            try await pass(a)
            try await pass(b)
            try await save(.anotherWriting, at: start + 20, on: a)
            try await pass(a, held: ["w"])
            try await save("w", "Later", at: start + 30, on: b)
            try await pass(b)
            try await pass(a)
            #expect(try await words(a) == ["w": "Later"])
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

    /// Where the other device held both writings, its deletion covers them,
    /// and a waiting one fares as any edit made here before the deletion.
    @Test func aWaitingWritingMeetsADeletionLikeAnyUnsentEdit() async throws {
        try await pair(.module) { a, b in
            let day = Int64(start) * 1_000
            try await LampLibrary.$fixedMilliseconds.withValue(day + 10_000) {
                for id in ["w", "x"] { try await save(id, "First", in: .module, at: start + 10, on: a) }
                for client in [a, b, a] { try await pass(client) }
            }
            try await LampLibrary.$fixedMilliseconds.withValue(day + 20_000) {
                try await save(.anotherWriting, in: .module, at: start + 20, on: a)
                try await pass(a, held: ["w"])
                try await save("x", "Offline", in: .module, at: start + 20, on: a)
            }
            try await LampLibrary.$fixedMilliseconds.withValue(day + 90_000_000) {
                try await b.library.deleteEditableModule(id: "daily")
                _ = try await b.pass()
                _ = try await a.pass()
                let kept = try await words(a).values
                #expect(kept.contains("Offline") == kept.contains(Fault.anotherWriting.text))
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
            try await pass(a)
            #expect(try Data(contentsOf: file) == Data("sun".utf8))
            try await pass(a)
            #expect(try serverRow(in: a.store)?.contentJSON == "More. " + Fault.missingLinked.text)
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
            #expect(try await words(a, place) == ["w": fault.text])
            #expect(try serverRow("w", place, in: a.store) == row)
            try await a.expectQuietPass()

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
            #expect(b.lastResult?.gaps.map(\.path) == ["WritingMedia/writing/w/sun.png"])
            let revision = try await a.store.revision(path: Place.collection.path)
            _ = try place("sun.png", on: a)
            try await pass(a)
            #expect(try await a.store.revision(path: Place.collection.path) == revision)
            try await pass(b)
            #expect(try Data(contentsOf: b.library.rootURL.appendingPathComponent("Media/Devotionals/w/sun.png")) == Data("sun".utf8))
            #expect(b.lastResult?.gaps.isEmpty == true)
        }
    }

    // MARK: - What still stops

    private final class FaultyStore: MemoryStore, @unchecked Sendable {
        enum Answer { case fails, absent, body(Data, String) }
        struct Refused: LocalizedError { var errorDescription: String? { "The server refused it." } }
        private let answers = NSLock()
        private var next: [String: Answer] = [:]
        func answer(_ path: String, _ answer: Answer?) { answers.withLock { next[path] = answer } }
        override func read(path: String) async throws -> LampSyncRemoteFile? {
            switch answers.withLock({ next[path] }) {
            case .fails: throw Refused()
            case .absent: return nil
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
            _ = try await a.pass()
            #expect(try serverRow("w", place, in: store) == row)
            store.answer(place.path, nil)
            try await pass(a, held: ["w"])
            #expect(try serverRow("w", place, in: store) == row)
            #expect(try serverRow("fine", place, in: store)?.contentJSON == "Fine")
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
        }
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
