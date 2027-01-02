import Foundation
import GRDB
@_spi(Testing) @testable import LampCore
@testable import LampModuleKit
import Testing

/// A file with other copies in a sync folder: what iCloud keeps when two
/// devices save it at once. Real libraries, each with a folder of its own, and
/// a stand-in for iCloud that carries files between them.
@MainActor
struct LampSyncFileCopiesTests {
    private typealias Client = LampSyncLibraryPassInstallChecksTests.Client
    private typealias Pass = LampSyncLibraryPass

    // MARK: - Saves made at once

    enum Kind: String, CaseIterable, Sendable {
        case notes, writing, noteModule, writingModule

        var path: String {
            switch self {
            case .notes: "Notes/notes.lamp"
            case .writing: "Writing/writing.lamp"
            case .noteModule: "Notes/study.lamp"
            case .writingModule: "Writing/study.lamp"
            }
        }
        /// The name iCloud gives a second file of this one's name.
        var beside: String { path.replacingOccurrences(of: ".lamp", with: " 2.lamp") }
        var isModule: Bool { self == .noteModule || self == .writingModule }
        var holdsNotes: Bool { self == .notes || self == .noteModule }
        var moduleID: String {
            isModule ? "study" : holdsNotes ? LampPersonalModule.notes.id : LampPersonalModule.writing.id
        }
    }

    /// Each device saves an item of its own before it hears of the others'.
    /// All of them end on every device, whichever file iCloud put at the path,
    /// and then nothing is written again.
    @Test(arguments: Kind.allCases, [0, 1])
    func savesMadeAtOnceAreAllKept(_ kind: Kind, winner: Int) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(kind, devices: 2)
        try await world.saveApart(kind)
        world.exchange(winner: winner)
        for device in world.devices { try #require(device.folder.versions.at(kind.path).count == 1) }
        try await world.settle(rounds: 2)
        try await world.expectHealed(kind, saying: ["both", "from 0", "from 1"])
    }

    /// The file at the path and two versions of it.
    @Test(arguments: Kind.allCases)
    func threeDevicesSavingAtOnceKeepAllThree(_ kind: Kind) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(kind, devices: 3)
        try await world.saveApart(kind)
        world.exchange(winner: 1)
        for device in world.devices { try #require(device.folder.versions.at(kind.path).count == 2) }
        try await world.settle(rounds: 3)
        try await world.expectHealed(kind, saying: ["both", "from 0", "from 1", "from 2"])
    }

    /// Two devices that settle one file, each unaware of the other, write the
    /// same bytes, or one would be the other's new version.
    @Test func twoThatSettleAtOnceWriteTheSameFile() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let before = world.devices[0].folder.body(Kind.notes.path)
        for device in world.devices {
            let result = try await device.pass(at: world.later())
            #expect(result.outcome.failures.isEmpty && result.outcome.uploaded == [Kind.notes.path])
            #expect(device.folder.versions.at(Kind.notes.path).isEmpty)
        }
        let after = world.devices.map { $0.folder.body(Kind.notes.path) }
        #expect(after[0] == after[1] && after[0] != before)
        world.exchange(winner: 0)
        #expect(world.devices.allSatisfy { $0.folder.versions.at(Kind.notes.path).isEmpty })
        for device in world.devices {
            let written = device.folder.writes(Kind.notes.path)
            #expect(try await device.pass(at: world.later()).outcome.failures.isEmpty)
            #expect(device.folder.writes(Kind.notes.path) == written)
        }
    }

    /// Only one device saves, and iCloud keeps its older file as a version all
    /// the same. That adds nothing, so it is resolved and the file isn't
    /// written. The bundle is what names the version: with a clock ahead, in
    /// the second case.
    @Test(arguments: [false, true])
    func aCopyThatAddsNothingIsResolvedWithoutAWrite(named: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1]), path = Kind.notes.path
        let older = try #require(here.folder.body(path))
        try await there.save(.notes, "from 1", item: 2, at: world.later())
        try await there.pass(at: world.later())
        world.exchange(winner: 1)
        try await here.pass(at: world.later())
        try here.folder.versions.keep(older, of: path)
        if named { try here.name(path, revision(older), at: world.now + 1_000_000) }
        let file = try here.folder.inode(path), body = here.folder.body(path)
        // Gone before the bundle stopped naming it, it could be gone for good.
        let versions = here.folder.versions, seen = Seen()
        here.folder.hooks.beforeReplacing(Folder.bundlePath) { seen.note(versions.at(path).count) }
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass)
        #expect(here.folder.versions.at(path).isEmpty && seen.counts == (named ? [1] : []))
        #expect(try here.folder.inode(path) == file && here.folder.body(path) == body)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(.notes) == ["both", "from 1"])
    }

    /// The bytes named are the version, stamped by a clock far ahead. What is
    /// written over the path is still what the bundle names afterwards.
    @Test func aVersionNamedByAFastClockGivesWay() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path
        let theirs = try #require(here.folder.versions.at(path).first)
        try here.name(path, revision(theirs), at: world.now + 1_000_000_000)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(.notes) == ["both", "from 0", "from 1"])
    }

    /// This device sent what the other lacked, and remembers that it did. Then
    /// iCloud puts the other's file back, with the one sent as a version. An
    /// ordinary download offers a thing once, and here it goes again: resolved
    /// instead, it would be in no file.
    @Test func whatWasOfferedBeforeIsSentAgain() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 1)
        let here = world.devices[0], path = Kind.notes.path
        let theirs = try #require(here.folder.body(path))
        try await here.pass(at: world.later())
        let both = try #require(here.folder.body(path))
        let records = LampSyncFileRecords.load(fromLibraryAt: here.client.library.rootURL)
        try #require(records.record(path, in: here.client.source)?.offered?.isEmpty == false && both != theirs)
        try here.folder.put(theirs, at: path)
        try here.folder.versions.keep(both, of: path)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.uploaded == [path] && result.outcome.failures.isEmpty && !result.needsAnotherPass)
        #expect(here.folder.body(path) == both && here.folder.versions.at(path).isEmpty)
    }

    /// What keeps the bundle from naming a settled file: its write fails, or
    /// the pass is stopped.
    enum Stop: CaseIterable, Sendable { case refused, stopped }

    /// The copy the bundle names is a version, or beside the path, and is in
    /// the file now there. Until the bundle names that one, no copy goes, and
    /// either device alone can finish it.
    @Test(arguments: Stop.allCases, [(false, 0), (false, 1), (true, 0), (true, 1)])
    func aSettleTheBundleNeverHeardOfIsFinished(_ stop: Stop, where place: (beside: Bool, next: Int)) async throws {
        let world = try World()
        defer { world.remove() }
        let path = Kind.notes.path
        if place.beside {
            try await besideThePath(world)
        } else {
            try await world.begin(.notes, devices: 2)
            try await world.saveApart(.notes)
            world.exchange(winner: 1)
        }
        let here = world.devices[0], versions = here.folder.versions.at(path), before = here.folder.body(path)
        let named = try #require(place.beside ? here.folder.body(Self.beside) : versions.first)
        if !place.beside {
            for device in world.devices { try device.name(path, revision(named), at: world.now + 1) }
        }
        // Copies of the bundle itself are settled by a write of their own.
        for device in world.devices { try device.folder.versions.keep(nil, of: Folder.bundlePath) }
        world.exchange(winner: 0)
        let time = world.later()
        let pass = Task { try await here.pass(at: time) }
        here.folder.hooks.beforeReplacing(Folder.bundlePath) {
            if stop == .stopped { pass.cancel() }
            throw stop == .stopped ? CancellationError() : CocoaError(.fileWriteUnknown)
        }
        await #expect(throws: (any Error).self) { try await pass.value }
        #expect(here.folder.body(path) != before && here.folder.versions.at(path) == versions)
        #expect(try here.named(path) == revision(named))
        world.exchange(winner: 0)

        let next = world.devices[place.next]
        for _ in 1...2 { try await next.pass(at: world.later()) }
        let result = try await next.pass(at: world.later())
        #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty && next.folder.versions.at(path).isEmpty)
        #expect(try next.named(path) == next.folder.body(path).map(revision))
        #expect(try await next.items(.notes) == ["both", "from 0", "from 1"])
        world.exchange(winner: place.next)
        try await world.settle(rounds: 2)
        try await world.expectHealed(.notes, saying: ["both", "from 0", "from 1"])
    }

    /// Two devices save at once, both settle it, and each pass is stopped after
    /// its send by another copy of the bundle. The one the bundle names ends up
    /// written over, whether it was named before (`namedBefore`) or is only
    /// once the lists are joined. Either device finishes alone. A third, which
    /// never had that copy, keeps the version and waits.
    @Test(arguments: [false, true], [0, 1])
    func aNamedCopyWrittenOverIsFinishedByWhoeverHadIt(namedBefore: Bool, next: Int) async throws {
        let world = try World()
        defer { world.remove() }
        let path = Kind.notes.path, all = ["both", "from 0", "from 1"]
        try await world.begin(.notes, devices: 3)
        let pair = Array(world.devices.prefix(2)), third = world.devices[2]
        for (index, device) in pair.enumerated() {
            try await device.save(.notes, "from \(index)", item: 20 + index, at: world.later())
            try await device.pass(at: world.later())
        }
        let copies = try pair.map { try #require($0.folder.body(path)) }
        world.exchange(winner: 1)
        for device in world.devices {
            try device.name(path, revision(copies[namedBefore ? 1 : 0]), at: world.now + 1)
            try device.folder.versions.keep(nil, of: Folder.bundlePath)
        }
        world.exchange(winner: 0)
        for device in pair {
            let versions = device.folder.versions, other = device.folder.body(Folder.bundlePath)
            device.folder.hooks.beforeReplacing(path) { try versions.keep(other, of: Folder.bundlePath) }
            await #expect(throws: (any Error).self) { try await device.pass(at: world.later()) }
            #expect(versions.at(path) == [copies[0]] && device.folder.body(path) != copies[1])
        }
        for device in world.devices {
            try device.folder.versions.keep(nil, of: Folder.bundlePath)
            if !namedBefore { try device.name(path, revision(copies[1]), at: world.now + 1) }
        }
        world.exchange(winner: 0)
        #expect(pair[0].folder.body(path) == pair[1].folder.body(path) && third.folder.versions.at(path) == [copies[0]])

        for _ in 1...2 {
            #expect(try await third.pass(at: world.later()).needsAnotherPass)
            #expect(try third.folder.versions.at(path) == [copies[0]] && third.named(path) == revision(copies[1]))
            #expect(try await third.items(.notes) == all)
        }
        let result = try await pair[next].pass(at: world.later())
        #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty)
        world.exchange(winner: next)
        try await world.settle(rounds: 2)
        try await world.expectHealed(.notes, saying: all)
        for device in world.devices {
            let source = LampSyncFileRecords.load(fromLibraryAt: device.client.library.rootURL).sources[device.client.source]
            let named = try #require(try device.named(path))
            #expect(source?.copiesHad?[path] ?? [named] == [named] && source?.namedCopies == nil)
        }
    }

    /// What this device sent has left the folder, and the bundle names another
    /// copy, which is at the path. The pass that settles it is stopped, and
    /// the lists joined name what was sent again. It was here all the same.
    @Test func whatWasSentBeforeASettleIsRemembered() async throws {
        let world = try World()
        defer { world.remove() }
        let path = Kind.notes.path
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        let here = world.devices[0], theirs = try #require(world.devices[1].folder.body(path)), stranger = try world.device()
        try await stranger.save(.notes, "apart", item: 30, at: world.later())
        try await stranger.pass(at: world.later())
        let sent = try #require(here.folder.body(path)), apart = try #require(stranger.folder.body(path))
        try here.folder.put(theirs, at: path)
        try here.folder.versions.keep(apart, of: path)
        try here.name(path, revision(theirs), at: world.now + 1)
        // The second time, it is no longer what the record says was last sent.
        for _ in 1...2 {
            here.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
            await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
        }
        try here.name(path, revision(sent), at: world.now + 1)
        let result = try await here.pass(at: world.later())
        #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty && here.folder.versions.at(path).isEmpty)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(.notes) == ["apart", "both", "from 0", "from 1"])
    }

    /// The bundle names a copy that was never here, and the wait for it runs
    /// out. That is no reason to put a settled file in its place. When the copy
    /// comes after all, it is taken in like any other.
    @Test func aWaitThatRanOutIsNotHavingHadTheCopy() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path, versions = here.folder.versions.at(path)
        let stranger = try world.device()
        try await stranger.save(.notes, "late", item: 30, at: world.later())
        try await stranger.pass(at: world.later())
        let late = try #require(stranger.folder.body(path))
        // By a clock far ahead, so that a send's own stamp doesn't pass it.
        try here.name(path, revision(late), at: world.now + 1_000_000_000_000)
        var time = world.later()
        for wait in [LampSyncBundlePass.namedCopyWait, LampSyncBundlePass.namedCopyGrace] {
            #expect(try await here.pass(at: time).outcome.awaitingNamedCopy.keys.sorted() == [path])
            time += wait
        }
        #expect(try await here.pass(at: time).outcome.uploaded == [path])
        for _ in 1...2 {
            time += 10_000
            #expect(try await here.pass(at: time).needsAnotherPass)
            #expect(try here.named(path) == revision(late) && here.folder.versions.at(path) == versions)
        }
        try here.folder.put(late, at: path)
        for _ in 1...2 {
            time += 10_000
            try await here.pass(at: time)
        }
        #expect(try await here.items(.notes) == ["both", "from 0", "from 1", "late"])
        #expect(try here.named(path) == here.folder.body(path).map(revision) && here.folder.versions.at(path).isEmpty)
    }

    /// With ordinary clocks the send that ends the wait is later than the copy
    /// waited for, and is named. iCloud gives that copy as a version when it
    /// comes, and it is taken in then.
    @Test func aCopyThatComesAfterItsWaitIsAVersion() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path, stranger = try world.device()
        try await stranger.save(.notes, "late", item: 30, at: world.later())
        try await stranger.pass(at: world.later())
        let late = try #require(stranger.folder.body(path))
        try here.folder.versions.keep(nil, of: Folder.bundlePath)
        try here.name(path, revision(late), at: world.now + 1)
        var time = world.later()
        for wait in [LampSyncBundlePass.namedCopyWait, LampSyncBundlePass.namedCopyGrace] {
            try await here.pass(at: time)
            time += wait
        }
        #expect(try await here.pass(at: time).outcome.uploaded == [path])
        #expect(try here.named(path) == here.folder.body(path).map(revision) && here.folder.versions.at(path).isEmpty)
        try here.folder.versions.keep(late, of: path)
        let result = try await here.pass(at: time + 10_000)
        #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass && here.folder.versions.at(path).isEmpty)
        #expect(try await here.items(.notes) == ["both", "from 0", "from 1", "late"])
        #expect(try here.named(path) == here.folder.body(path).map(revision))
    }

    /// A download left a writing out, as another module here holds it, and the
    /// record says only that the file was downloaded. Its copy has gone from
    /// the folder since, and the bundle still names it. That writing can be in
    /// no other file, so a settled one isn't put in its place.
    @Test func aDownloadThatLeftSomethingOutIsNotHavingHadIt() async throws {
        let world = try World()
        defer { world.remove() }
        let path = Kind.writing.path
        try await world.begin(.writing, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1]), older = try #require(here.folder.body(path))
        try await at(world.later()) {
            _ = try await here.client.library.createEditableModule(kind: .devotional, name: "Held", id: "held", renamedAt: 1_000)
            _ = try await here.client.library.savePersonalDevotional(Device.writing("w-held", "here", in: "held"))
        }
        try await there.save(.writing, "theirs", item: "held", at: world.later())
        try await there.pass(at: world.later())
        world.exchange(winner: 1)
        let full = try #require(here.folder.body(path))
        try await here.pass(at: world.later())
        let source = LampSyncFileRecords.load(fromLibraryAt: here.client.library.rootURL).sources[here.client.source]
        try #require(source?.files[path]?.installedRevision == revision(full) && here.folder.body(path) == full)

        try await there.delete(.writing, item: "held", at: world.later())
        try await there.save(.writing, "more", item: 8, at: world.later())
        try await there.pass(at: world.later())
        try here.folder.put(#require(there.folder.body(path)), at: path)
        try here.folder.versions.keep(older, of: path)
        try #require(try here.named(path) == revision(full))
        for _ in 1...2 {
            #expect(try await here.pass(at: world.later()).needsAnotherPass)
            #expect(try here.named(path) == revision(full) && here.folder.versions.at(path) == [older])
        }
    }

    // MARK: - What is kept of a version

    /// Before a version is resolved its bytes are in the library's folder. If
    /// they can't be kept there, nothing here or in the folder changes.
    @Test(arguments: [false, true]) func aVersionIsKeptHereBeforeItGoes(hasRoom: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path, root = here.client.library.rootURL
        let versions = here.folder.versions.at(path), body = here.folder.body(path)
        let folder = root.appendingPathComponent(LampSyncResolvedCopies.folderName)
        @Sendable func kept() -> [Data] { Device.kept(in: root) }
        // By a clock that was wrong, as this one is less than thirty days old.
        let old = folder.appendingPathComponent("9999999999-old.lamp")
        if hasRoom {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: old)
        } else {
            try Data().write(to: folder)
        }
        let seen = Seen()
        here.folder.versions.beforeResolving { if $0 == path { seen.note(kept() == versions ? 1 : 0) } }
        let result = try await here.pass(at: world.later())
        if !hasRoom {
            #expect(result.needsAnotherPass && result.outcome.failures.contains { $0.hasPrefix("\(path): ") })
            #expect(here.folder.versions.at(path) == versions && here.folder.body(path) == body && seen.counts.isEmpty)
            #expect(try await here.items(.notes) == ["both", "from 0"])
            try FileManager.default.removeItem(at: folder)
            try await here.pass(at: world.later())
        }
        #expect(seen.counts == [1] && here.folder.versions.at(path).isEmpty && kept() == versions)
        // Those past their time also go as the library opens.
        try Data().write(to: old)
        _ = try await at(world.later()) { try await LampLibrary(rootURL: root).verseNotes(moduleID: LampPersonalModule.notes.id) }
        #expect(kept() == versions)
        // They are of no use to a person who has erased their notes.
        _ = try await here.client.library.erasePersonalData(kinds: [.notes])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// A version with the very bytes at the path. Something more here is
    /// written over that copy, so the version is kept too.
    @Test func aVersionLikeTheCopyWrittenOverIsKept() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.notes.path, current = try #require(here.folder.body(path))
        try here.folder.versions.keep(current, of: path)
        try await here.save(.notes, "more", item: 8, at: world.later())
        try await here.pass(at: world.later())
        try #require(here.folder.body(path) != current && here.folder.versions.at(path).isEmpty)
        #expect(Device.kept(in: here.client.library.rootURL) == [current])
    }

    /// The same bytes are kept once, for thirty days, and all of them within a
    /// limit. The oldest go early to make room, but none of the same settle.
    @Test func keptVersionsGoWithTime() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let kept = LampSyncResolvedCopies(libraryRoot: root), day: Int64 = 24 * 60 * 60 * 1_000
        func file(_ text: String) throws -> LampSyncDownloadedFile {
            let url = root.appendingPathComponent(text)
            try Data(text.utf8).write(to: url)
            return LampSyncDownloadedFile(url: url, revision: revision(Data(text.utf8)))
        }
        func all() -> [String] { Device.kept(in: root).map { String(decoding: $0, as: UTF8.self) } }
        let one = try file("one"), two = try file("two"), four = try file("four"), five = try file("fiver")
        // In the order of their times, which the same bytes take the later of.
        try kept.keep([one], now: day, limit: 7)
        try kept.keep([two], now: 2 * day, limit: 7)
        try kept.keep([one], now: 3 * day, limit: 7)
        #expect(all() == ["two", "one"])
        try kept.keep([four], now: 4 * day, limit: 7)
        #expect(all() == ["one", "four"])
        #expect(throws: LampSyncResolvedCopies.Failure.noRoom) { try kept.keep([four, five], now: 5 * day, limit: 7) }
        let other = LampSyncDownloadedFile(url: four.url, revision: one.revision)
        #expect(throws: LampSyncResolvedCopies.Failure.changed) { try kept.keep([other], now: 5 * day, limit: 7) }
        #expect(all() == ["one", "four"])
        try kept.keep([one, four, one], now: 5 * day, limit: 7)
        #expect(all().sorted() == ["four", "one"])
        // The second time it is there already, and needs no more room.
        for _ in 1...2 { try kept.keep([two], now: 6 * day, limit: 10) }
        try Data().write(to: kept.folder.appendingPathComponent("partial-x"))
        kept.removeOld(now: 35 * day - 1)
        #expect(all().count == 3)
        kept.removeOld(now: 35 * day)
        #expect(all() == ["two"])
    }

    /// No record of what was taken in, no write over it.
    @Test func nothingIsSentWhereTheRecordsCannotBeSaved() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path
        let versions = here.folder.versions.at(path), body = here.folder.body(path)
        let written = here.folder.writes(path)
        let file = here.client.library.rootURL.appendingPathComponent(LampSyncFileRecords.filename), records = try Data(contentsOf: file)
        here.folder.hooks.beforeReading(path) {
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file.appendingPathComponent("in the way"), withIntermediateDirectories: true)
        }
        _ = try? await here.pass(at: world.later())
        #expect(here.folder.body(path) == body && here.folder.versions.at(path) == versions && here.folder.writes(path) == written)
        try FileManager.default.removeItem(at: file)
        try records.write(to: file)
        try await here.pass(at: world.later())
        #expect(here.folder.versions.at(path).isEmpty)
        #expect(try await here.items(.notes) == ["both", "from 0", "from 1"])
    }

    // MARK: - A copy beside the path

    private static let beside = "Notes/notes 2.lamp"

    /// A new folder where each Mac's first file met the other's: every list
    /// names the first Mac's file, the path holds the second's, and the first's
    /// is beside it.
    private func besideThePath(_ world: World, _ kind: Kind = .notes) async throws {
        try await world.begin(kind, devices: 2)
        try await world.saveApart(kind)
        let first = try #require(world.devices[0].folder.body(kind.path))
        world.exchange(winner: 1)
        for device in world.devices {
            try device.folder.versions.keep(nil, of: kind.path)
            try device.folder.put(first, at: kind.beside)
            try device.name(kind.path, revision(first), at: world.now + 1)
        }
        world.exchange(winner: 0)
    }

    /// How far the folder had got before the pass that settles it: no list
    /// names the other file; every one does, as an earlier pass finds and
    /// names it; or only one of the two was there to settle it.
    enum Before: CaseIterable, Sendable { case neitherNamesIt, bothNameIt, oneAlone }

    @Test(arguments: Before.allCases, [Kind.notes, .writing])
    func theNamedCopyBesideThePathIsTakenIn(_ before: Before, _ kind: Kind) async throws {
        let world = try World(), path = kind.path, name = kind == .notes ? "notes" : "writing"
        defer { world.remove() }
        try await besideThePath(world, kind)
        let copy = try #require(world.devices[0].folder.body(kind.beside))
        if before == .bothNameIt {
            for device in world.devices { try device.name(kind.beside, revision(copy), at: world.now + 2) }
            world.exchange(winner: 0)
        }
        let settling = before == .oneAlone ? Array(world.devices.prefix(1)) : world.devices
        for device in settling {
            let result = try await device.pass(at: world.later())
            #expect(result.outcome.awaitingNamedCopy.isEmpty && result.outcome.otherThanNamed.isEmpty)
            // The file beside is still met as one of its own, and refused once.
            #expect(result.outcome.failures == [
                "\(kind.beside): The filename identifies module ‘\(name) 2’ but the file contains ‘\(name)’."
            ])
            #expect(try device.named(path) == device.folder.body(path).map(revision))
            #expect(try await device.items(kind) == ["both", "from 0", "from 1"])
        }
        world.exchange(winner: 0)
        try await world.settle(rounds: 2)
        try await world.expectHealed(kind, saying: ["both", "from 0", "from 1"])
        for device in world.devices { #expect(device.folder.body(kind.beside) == copy) }
    }

    /// Nothing is at the path. The device that can put the named bytes back
    /// there does, with what it holds itself, and both end with everything.
    @Test(arguments: [false, true], [Kind.notes, .writing])
    func onlyTheCopyBesideIsThere(hasMore: Bool, _ kind: Kind) async throws {
        let world = try World()
        defer { world.remove() }
        try await besideThePath(world, kind)
        let index = hasMore ? 1 : 0, here = world.devices[index], path = kind.path
        for device in world.devices { device.folder.remove(path) }
        world.exchange(winner: index)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.missing.isEmpty && result.outcome.awaitingNamedCopy.isEmpty)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(kind) == ["both", "from 0"] + (hasMore ? ["from 1"] : []))
        #expect((here.folder.body(path) == here.folder.body(kind.beside)) == !hasMore)
        world.exchange(winner: index)
        try await world.settle(rounds: 2)
        try await world.expectHealed(kind, saying: ["both", "from 0", "from 1"])
    }

    /// A file beside the path is only the named copy if its bytes are. An
    /// older list says it is, and it has been written since.
    @Test(arguments: [false, true]) func otherBytesBesideThePathAreNotTakenIn(listSaysSo: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await besideThePath(world)
        let here = world.devices[1], other = try world.device()
        let first = try #require(here.folder.body(Self.beside))
        try await other.save(.notes, "a stranger's", item: 9, at: world.later())
        try await other.pass(at: world.later())
        try here.folder.put(#require(other.folder.body(Kind.notes.path)), at: Self.beside)
        if listSaysSo { try here.name(Self.beside, revision(first), at: world.now + 2) }
        let result = try await here.pass(at: world.later())
        #expect(try await here.items(.notes) == ["both", "from 1"])
        #expect(result.needsAnotherPass)
        // Once as a file of its own, which it is still met as. And once more:
        // for the listing where no list names it, or on the list's word that
        // it is the other's.
        #expect(here.folder.reads(Self.beside) == 2)
    }

    /// Finder's copy of a healthy file is the person's own. However many
    /// passes run, nothing is written for it, no entry changes and no pass is
    /// owed, and each reads that one member's file.
    @Test func aPersonsOwnDuplicateIsLeftAlone() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.notes.path
        try here.folder.put(#require(here.folder.body(path)), at: Self.beside)
        // The first look names the file, as it does any other.
        for _ in 1...2 { try await here.pass(at: world.later()) }
        let entry = try here.bundle().manifest.entry(at: path), bundle = here.folder.body(Folder.bundlePath)
        let file = try here.folder.inode(path), reads = here.folder.reads(path), besides = here.folder.reads(Self.beside)
        for turn in 1...3 {
            let result = try await here.pass(at: world.later())
            #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty)
            #expect(here.folder.reads(path) == reads + turn)
        }
        #expect(here.folder.reads(Self.beside) == besides)
        #expect(try here.bundle().manifest.entry(at: path) == entry && here.folder.body(Folder.bundlePath) == bundle)
        #expect(try here.folder.inode(path) == file)
    }

    /// A module held here whose ID really is "notes 2" is a file of its own.
    @Test func aModuleOfThatNameIsNotACopy() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0]
        try await at(world.later()) {
            _ = try await here.client.library.createEditableModule(kind: .notes, name: "Two", id: "notes 2", renamedAt: 1_000)
            try await here.client.library.setPersonalVerseNote(reference: 1_001_009, moduleID: "notes 2", content: "a module's")
        }
        try await here.pass(at: world.later())
        let module = try #require(here.folder.body(Self.beside))
        try here.name(Kind.notes.path, revision(module), at: world.now + 1)
        try await here.pass(at: world.later())
        #expect(try await here.items(.notes) == ["both"])
        #expect(here.folder.body(Self.beside) == module)
    }

    // MARK: - A file that isn't merged

    /// A read-only module can't be joined with another copy. One that only
    /// repeats the file is resolved, with nothing written, and the module
    /// comes in. Any other copy stays, and the person is told.
    @Test(arguments: [false, true]) func aReadOnlyModuleIsStoppedByOtherBytesAlone(areOthers: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1]), path = "Dictionaries/words.lamp"
        try await at(world.later()) {
            _ = try await there.client.library.install(from: DictionaryMediaFixture.lamp(id: "words", in: world.root))
        }
        try await there.pass(at: world.later())
        world.exchange(winner: 1)
        let file = try #require(here.folder.body(path))
        for copy in areOthers ? [file, file + Data([0])] : [file, file] { try here.folder.versions.keep(copy, of: path) }
        let versions = here.folder.versions.at(path), inode = try here.folder.inode(path)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.contains { $0.hasPrefix("\(path): ") } == areOthers)
        #expect(result.outcome.installed.contains(path) == !areOthers && result.needsAnotherPass == areOthers)
        #expect(here.folder.versions.at(path) == (areOthers ? versions : []))
        #expect(try here.folder.inode(path) == inode && here.folder.body(path) == file)
    }

    // MARK: - Left as they are

    /// Anything short of every copy taken in whole.
    enum Fault: CaseIterable, Sendable {
        case unreadable, gone, fromALaterLamp, heldByAModule, cannotGoOut, withdrawn, moved, edited
    }

    /// Nothing is written or resolved, the person is told where a pass alone
    /// won't mend it, and another pass is owed. Once it's mended, the next
    /// settles the file.
    @Test(arguments: Fault.allCases, [false, true])
    func aSettleThatCannotFinishChangesNothing(_ fault: Fault, hasMore: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let kind = fault == .heldByAModule || fault == .cannotGoOut ? Kind.writing : .notes, path = kind.path
        try await world.begin(kind, devices: 2)
        try await world.saveApart(kind)
        world.exchange(winner: 0)
        let here = world.devices[0], theirs = try #require(here.folder.versions.at(path).first)
        if !hasMore {
            // The file at the path has it all already, and the version nothing.
            try await world.settle(rounds: 2)
            try here.folder.versions.keep(theirs, of: path)
        }
        let current = try #require(here.folder.body(path))
        switch fault {
        case .unreadable: try here.folder.versions.keep(Data("not a module".utf8), of: path)
        case .gone: here.folder.versions.lose(path)
        case .fromALaterLamp: try here.folder.versions.keep(world.edited(theirs, Self.aColumnMore), of: path)
        case .heldByAModule:
            try await at(world.later()) {
                _ = try await here.client.library.createEditableModule(kind: .devotional, name: "Held", id: "held", renamedAt: 1_000)
                _ = try await here.client.library.savePersonalDevotional(Device.writing("w-held", "here", in: "held"))
            }
            let stranger = try world.device()
            try await stranger.save(.writing, "theirs", item: "held", at: world.later())
            try await stranger.save(.writing, "beside it", item: "free", at: world.later())
            try await stranger.pass(at: world.later())
            try here.folder.versions.keep(#require(stranger.folder.body(path)), of: path)
        case .cannotGoOut:
            // A picture link only its own device can follow.
            let words = "Words ![Sun](lamp-media://other/sun.png) after"
            let row = try LampPersonalWritingFile.rowAsWritten(for: LampDevotional(
                id: "w-linked", moduleID: LampPersonalModule.writing.id, moduleName: "", title: "linked", content: words,
                created: Date(timeIntervalSince1970: 1_000), lastModified: Date(timeIntervalSince1970: 1_000)
            ), moduleID: "writing")
            try here.folder.versions.keep(LampPersonalWritingFile.archive(rows: [row], moduleID: "writing"), of: path)
        case .withdrawn: here.folder.hooks.beforeReplacing(path) { [versions = here.folder.versions] in try? versions.keep(nil, of: path) }
        case .moved:
            let moved = here.folder.url(path)
            here.folder.hooks.beforeReplacing(path) { try? (current + Data([0])).write(to: moved) }
        case .edited: break
        }
        let versions = here.folder.versions.at(path), named = revision(hasMore ? theirs : current), file = try here.folder.inode(path)
        let result: Pass.Result
        if fault == .edited {
            // Saved as the pass reads the copies.
            let library = here.client.library, time = world.later()
            here.folder.hooks.beforeReading(path) {
                let done = DispatchSemaphore(value: 0)
                Task.detached {
                    try await LampLibrary.$fixedMilliseconds.withValue(time) {
                        _ = try await library.setPersonalVerseNote(reference: 1_001_030, content: "meanwhile")
                    }
                    done.signal()
                }
                done.wait()
            }
            result = try await here.pass(at: world.later())
        } else {
            result = try await here.pass(at: world.later())
        }
        #expect(result.needsAnotherPass)
        // What was sent over a copy stands, though a version went meanwhile.
        let isSent = fault == .withdrawn && hasMore
        #expect(result.outcome.uploaded.contains(path) == isSent)
        // An edit, or a file that moved before its copies went, mends itself.
        let isQuiet = fault == .edited || fault == .withdrawn || !hasMore && fault == .moved
        #expect(result.outcome.changedDuringPass == (isQuiet ? [path] : []))
        #expect(result.outcome.failures.contains { $0.hasPrefix("\(path): ") } == !isQuiet)
        if fault != .withdrawn { #expect(here.folder.versions.at(path) == versions) }
        if fault != .moved, !isSent { #expect(try here.folder.body(path) == current && here.folder.inode(path) == file) }
        if fault != .withdrawn, fault != .moved { #expect(try here.named(path) == named) }

        here.folder.hooks.clear()
        switch fault {
        case .withdrawn, .edited: break
        case .moved: try here.folder.put(current, at: path)
        default:
            // The same fault, the same answer, with no screen refreshed twice.
            #expect((result.outcome.heldMerges[path] != nil) == (fault == .heldByAModule || fault == .cannotGoOut))
            let again = try await here.pass(at: world.later())
            #expect(again.needsAnotherPass && again.outcome.failures.contains { $0.hasPrefix("\(path): ") })
            // A writing waiting to go out stops the file before it is read.
            if fault != .cannotGoOut {
                #expect(again.outcome.failures == result.outcome.failures && again.outcome.heldMerges == result.outcome.heldMerges)
            }
            #expect(here.folder.versions.at(path) == versions)
        }
        if fault == .heldByAModule {
            // None of a copy is here unless all of it is.
            #expect(try await !here.items(kind).contains("beside it"))
            try await at(world.later()) { try await here.client.library.deleteEditableModuleWriting(moduleID: "held", id: "w-held") }
        } else if fault == .cannotGoOut {
            try await at(world.later()) { try await here.client.library.deletePersonalDevotional(id: "w-linked") }
        } else {
            try here.folder.versions.keep(nil, of: path)
            try here.folder.versions.keep(theirs, of: path)
        }
        for _ in 1...2 { try await here.pass(at: world.later()) }
        let last = try await here.pass(at: world.later())
        #expect(last.outcome.failures.isEmpty && !last.needsAnotherPass)
        #expect(here.folder.versions.at(path).isEmpty)
        let all = Set(try await here.items(kind))
        #expect(all.isSuperset(of: ["both", "from 0", "from 1"]))
        if fault == .edited { #expect(all.contains("meanwhile")) }
        if fault == .heldByAModule { #expect(all.contains("beside it")) }
    }

    /// What a copy can say that no library keeps.
    enum Loss: CaseIterable, Sendable {
        case laterFormat, undated, noSuchVerse, footnoteWithoutID, footnoteLinks, unreadReferences, richSummary, passageWithMore, richFootnotes
        case undatedWriting, noID, blankID, bodyReadAsJSON, notesInAWritingFile

        var kind: Kind {
            switch self {
            case .laterFormat, .undated, .noSuchVerse, .footnoteWithoutID, .footnoteLinks, .unreadReferences: .notes
            case .richSummary, .passageWithMore, .richFootnotes, .undatedWriting, .noID, .blankID, .bodyReadAsJSON, .notesInAWritingFile:
                .writing
            }
        }
        var change: String {
            switch self {
            case .laterFormat: LampSyncFileCopiesTests.aColumnMore
            case .undated: "UPDATE note_entries SET last_modified = NULL"
            case .noSuchVerse: "UPDATE note_entries SET verse_id = 0 WHERE verse_id = 1001021"
            case .footnoteWithoutID: #"UPDATE note_entries SET footnotes_json = '[{"content": "see there"}]'"#
            case .footnoteLinks: #"UPDATE note_entries SET footnotes_json = '[{"id": "1", "content": "see", "links": [{"sv": 1001001}]}]'"#
            case .unreadReferences: #"UPDATE note_entries SET verse_refs_json = '["Genesis 1"]'"#
            case .richSummary: #"UPDATE devotional_entries SET summary_json = '{"text": "short", "annotations": [{"start": 0}]}'"#
            case .passageWithMore: #"UPDATE devotional_entries SET key_scriptures_json = '[{"sv": 1001001, "note": "more"}]'"#
            case .undatedWriting: "UPDATE devotional_entries SET last_modified = NULL"
            case .noID: "UPDATE devotional_entries SET id = '' WHERE id = 'w-21'"
            case .bodyReadAsJSON: #"UPDATE devotional_entries SET content_json = '{"text": "first", "body": "my only draft"}'"#
            case .notesInAWritingFile:
                """
                CREATE TABLE note_entries (id TEXT, verse_id INTEGER, content TEXT, last_modified INTEGER);
                INSERT INTO note_entries VALUES ('personal-notes:1001001', 1001001, 'a note', 1000)
                """
            case .blankID: "UPDATE devotional_entries SET id = ' ' WHERE id = 'w-21'"
            case .richFootnotes: #"UPDATE devotional_entries SET footnotes_json = '[{"id": "1", "content": "see"}]'"#
            }
        }
    }

    /// One of the copies says something that wouldn't be kept. Then none is
    /// taken in, whichever it is: the newer words in it would replace those
    /// only here, and nothing would say so.
    @Test(arguments: Loss.allCases, [false, true])
    func nothingIsTakenInUnlessAllOfItWouldBeKept(_ loss: Loss, atThePath: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let kind = loss.kind, path = kind.path
        try await world.begin(kind, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1]), stranger = try world.device()
        try await here.save(kind, "only here", item: 5, at: world.later())
        try await there.save(kind, "newer words", item: 5, at: world.later())
        try await there.save(kind, "from 1", item: 21, at: world.later())
        try await there.pass(at: world.later())
        try await stranger.save(kind, "apart", item: 30, at: world.later())
        try await stranger.pass(at: world.later())
        let theirs = try #require(there.folder.body(path)), apart = try #require(stranger.folder.body(path))
        let lossy = try world.edited(theirs, loss.change)
        try here.folder.put(atThePath ? lossy : theirs, at: path)
        for copy in atThePath ? [apart] : [apart, lossy] { try here.folder.versions.keep(copy, of: path) }
        try here.name(path, revision(atThePath ? lossy : theirs), at: world.now + 1)
        let current = here.folder.body(path), versions = here.folder.versions.at(path), named = try here.named(path)
        for _ in 1...2 {
            let result = try await here.pass(at: world.later())
            #expect(result.needsAnotherPass && result.outcome.failures.contains { $0.hasPrefix("\(path): ") })
            #expect(result.outcome.heldMerges.isEmpty && result.outcome.uploaded.isEmpty)
            #expect(try await here.items(kind) == ["both", "only here"])
            #expect(try here.folder.body(path) == current && here.folder.versions.at(path) == versions && here.named(path) == named)
        }
        try here.folder.put(theirs, at: path)
        try here.folder.versions.keep(nil, of: path)
        try here.folder.versions.keep(apart, of: path)
        try here.name(path, revision(theirs), at: world.now + 1)
        for _ in 1...2 { try await here.pass(at: world.later()) }
        #expect(try await here.items(kind) == ["apart", "both", "from 1", "newer words"])
        #expect(here.folder.versions.at(path).isEmpty)
    }

    /// Whereas space around a text, a part with nothing in it, the ids no Lamp
    /// shows, and a writing's date from before 1970 are no reason to leave one.
    @Test(arguments: [
        (Kind.writing, "UPDATE devotional_entries SET last_modified = 0"),
        (.writing, "UPDATE devotional_entries SET last_modified = -86400"),
        (.notes, #"UPDATE note_entries SET footnotes_json = '[{"id": "1", "type": "note", "content": " see ", "links": []}, {"id": "2"}]'"#),
        (.notes, "UPDATE note_entries SET footnotes_json = NULL, verse_refs_json = '[1001002]', record_change_tag = 'x'"),
        (.writing, #"UPDATE devotional_entries SET related_ids = '["w-9"]', summary_json = '" short "', footnotes_json = '[]'"#),
        (.writing, #"UPDATE devotional_entries SET key_scriptures_json = '[{"sv": 1001001, "ev": 1001002, "label": "Genesis"}]'"#),
    ])
    func whatSaysNothingStopsNoCopy(_ kind: Kind, change: String) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(kind, devices: 2)
        try await world.saveApart(kind)
        world.exchange(winner: 0)
        let here = world.devices[0], theirs = try #require(here.folder.versions.at(kind.path).first)
        try here.folder.versions.keep(nil, of: kind.path)
        let edited = try world.edited(theirs, change)
        try here.folder.versions.keep(edited, of: kind.path)
        try here.folder.versions.keep(nil, of: Folder.bundlePath)
        try here.name(kind.path, revision(edited), at: world.now + 1)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass && here.folder.versions.at(kind.path).isEmpty)
        #expect(try await here.items(kind) == ["both", "from 0", "from 1"])
    }

    /// Versions say other words of one item, saved in the same second as this
    /// device's. One waits here for a person to choose, and its version goes.
    /// Then it is in no file, so the next, whether it came with it or later,
    /// doesn't take its place, and keeps its version. Once the person has
    /// chosen, that one is taken in too.
    @Test(arguments: Kind.allCases, [false, true])
    func aCopySetAsideMakesWayForNoOther(_ kind: Kind, together: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(kind, devices: 3)
        let time = world.later(), path = kind.path
        for (index, device) in world.devices.enumerated() {
            try await device.save(kind, "words of \(index)", item: 5, at: time)
            try await device.pass(at: world.later())
        }
        let here = world.devices[0], library = here.client.library
        let copies = try world.devices.dropFirst().map { try #require($0.folder.body(path)) }.sorted { revision($0) < revision($1) }
        try here.folder.versions.keep(copies[0], of: path)
        if together {
            try here.folder.versions.keep(copies[1], of: path)
        } else {
            let first = try await here.pass(at: world.later())
            #expect(first.outcome.failures.isEmpty && here.folder.versions.at(path).isEmpty)
            try here.folder.versions.keep(copies[1], of: path)
        }
        let versions = here.folder.versions.at(path)
        func waiting() async throws -> [String] {
            var all: [String] = []
            for conflict in try await library.pendingSyncConflicts() {
                all.append(String(describing: try await library.syncConflictCopies(id: conflict.id)))
            }
            return all
        }
        var first: [String]?
        for _ in 1...3 {
            let result = try await here.pass(at: world.later())
            #expect(result.needsAnotherPass && result.outcome.failures.contains { $0.hasPrefix("\(path): ") })
            #expect(here.folder.versions.at(path) == versions)
            let now = try await waiting()
            #expect(now.count == 1 && now == first ?? now)
            first = now
        }
        let conflict = try #require(try await library.pendingSyncConflicts().first)
        try await at(world.later()) { _ = try await library.resolveSyncConflict(id: conflict.id, keeping: .otherDevice) }
        for _ in 1...2 { try await here.pass(at: world.later()) }
        let last = try await here.pass(at: world.later())
        #expect(last.outcome.failures.isEmpty && !last.needsAnotherPass && here.folder.versions.at(path).isEmpty)
    }

    // MARK: - Deletions

    /// A note another device deleted is in an older copy, and stays deleted.
    /// The copy is resolved, as it was answered.
    @Test func aDeletedNoteDoesNotReturnFromAnotherCopy() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1]), path = Kind.notes.path
        try await here.save(.notes, "to go", item: 3, at: world.later())
        try await world.settle(rounds: 2)
        let older = try #require(there.folder.body(path))
        try await at(world.later()) {
            try await there.client.library.deleteVerseNote(id: LampLibrary.noteID(moduleID: LampPersonalModule.notes.id, reference: 1_001_003))
        }
        try await there.pass(at: world.later())
        world.exchange(winner: 1)
        try here.folder.versions.keep(older, of: path)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.isEmpty && here.folder.versions.at(path).isEmpty)
        try await world.settle(rounds: 2)
        try await world.expectHealed(.notes, saying: ["both"])
    }

    /// My Notes can hold a note under an old ID of its own on each device. Its
    /// verse was deleted after all of them, and every device holds that against
    /// them in a file. So none is offered, or each would write over the next
    /// for ever.
    @Test func notesUnderOldIDsOfADeletedVerseAreNotOffered() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 3)
        try await world.devices[0].save(.notes, "to go", item: 3, at: world.later())
        try await world.settle(rounds: 3)
        for (index, device) in world.devices.enumerated() {
            let old = LampVerseNote(
                id: "old-\(index)", reference: 1_001_003, content: "old \(index)", lastModified: Date(timeIntervalSince1970: 1_000)
            )
            try await at(world.later()) { _ = try await device.client.library.plantVerseNote(old, preserveLastModified: true) }
        }
        try await world.devices[0].delete(.notes, item: 3, at: world.later())
        try await world.settle(rounds: 3)
        let written = world.devices.map { $0.folder.writes(Kind.notes.path) }
        for _ in 1...2 {
            for device in world.devices {
                let result = try await device.pass(at: world.later())
                #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass)
            }
            #expect(!world.exchange(winner: 0))
        }
        #expect(world.devices.map { $0.folder.writes(Kind.notes.path) } == written)
        for (index, device) in world.devices.enumerated() { #expect(try await device.items(.notes) == ["both", "old \(index)"]) }
    }

    /// The bundle names the file by a server's revision, as from before the
    /// library moved to a folder. No copy here can be told to be that one, so
    /// both are left, and the person is told.
    @Test func aFileNamedByAServersRevisionIsNotSettled() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path
        try here.folder.versions.keep(nil, of: Folder.bundlePath)
        try here.name(path, "\"5f3a-1\"", at: world.now + 1)
        let versions = here.folder.versions.at(path), body = here.folder.body(path)
        for _ in 1...2 {
            let result = try await here.pass(at: world.later())
            #expect(result.outcome.failures == [
                "\(path): \(LampSyncDirectoryStore.StoreError.unresolvedVersions(path).localizedDescription)"
            ])
            #expect(result.outcome.changedDuringPass.isEmpty && result.outcome.otherThanNamed.isEmpty && here.folder.reads(path) == 0)
            #expect(here.folder.versions.at(path) == versions && here.folder.body(path) == body)
        }
    }

    /// Saved, deleted and saved again, and the bundle here has only heard of
    /// the deletion. A file that still has the first save doesn't answer for
    /// the last, which is in no other file once a version is resolved, or the
    /// file it came in is replaced. So it goes up, and then the devices stop.
    @Test(arguments: Kind.allCases, [false, true])
    func anItemSavedAgainGoesOverTheCopyItWasDeletedFrom(_ kind: Kind, settling: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(kind, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1]), path = kind.path
        try await here.save(kind, "first", item: 3, at: world.later())
        try await world.settle(rounds: 2)
        let first = try #require(there.folder.body(path))
        try await there.delete(kind, item: 3, at: world.later())
        try await there.pass(at: world.later())
        let deletion = try #require(there.folder.body(Folder.bundlePath))
        try await there.save(kind, "again", item: 3, at: world.later())
        try await there.pass(at: world.later())
        let again = try #require(there.folder.body(path))
        try here.folder.put(deletion, at: Folder.bundlePath)
        if settling {
            try here.folder.versions.keep(again, of: path)
        } else {
            try here.folder.put(again, at: path)
            try here.name(path, revision(again), at: world.now + 1)
            try await here.pass(at: world.later())
            #expect(try await here.items(kind) == ["again", "both"])
        }
        try here.folder.put(first, at: path)
        try here.name(path, revision(first), at: world.now + 1)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.uploaded == [path] && result.outcome.failures.isEmpty && !result.needsAnotherPass)
        #expect(try await here.items(kind) == ["again", "both"])
        world.exchange(winner: 0)
        try await world.settle(rounds: 3)
        try await world.expectHealed(kind, saying: ["again", "both"])
    }

    /// A version that is the very copy an earlier deletion of the file was of
    /// isn't taken in again, and goes with the rest. Written again since with
    /// the same bytes, it is the copy the bundle names, and is taken in.
    @Test(arguments: [false, true]) func theCopyADeletionNamesIsNotTakenIn(writtenAgain: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], stranger = try world.device(), path = Kind.notes.path
        try await stranger.save(.notes, "deleted", item: 7, at: world.later())
        try await stranger.pass(at: world.later())
        let deleted = try #require(stranger.folder.body(path))
        var bundle = try here.bundle()
        bundle.manifest.entries[path]?.deletedRevision = revision(deleted)
        bundle.manifest.entries[path]?.deletedAt = 1
        if writtenAgain { bundle.manifest.entries[path]?.revision = revision(deleted) }
        try here.folder.put(bundle.encoded(), at: Folder.bundlePath)
        try here.folder.versions.keep(deleted, of: path)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass)
        #expect(here.folder.versions.at(path).isEmpty)
        #expect(try await here.items(.notes) == (writtenAgain ? ["both", "deleted"] : ["both"]))
        #expect(try here.named(path) == here.folder.body(path).map(revision))
    }

    /// A file no list names, or one deleted from it, has versions. None of
    /// them is adopted or thrown away, and the rest of the folder syncs.
    @Test(arguments: [(false, false), (false, true), (true, false)])
    func versionsOfAFileThatIsNoMemberStopNothing(deleted: Bool, heldHere: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.noteModule.path
        if heldHere {
            try await at(world.later()) {
                _ = try await here.client.library.createEditableModule(kind: .notes, name: "Study", id: "study", renamedAt: 1_000)
            }
        }
        try here.folder.put(Data("one".utf8), at: path)
        try here.folder.versions.keep(Data("two".utf8), of: path)
        if deleted {
            var bundle = try here.bundle()
            bundle.manifest = try bundle.manifest.adopting(path, revision: revision(Data("zero".utf8)), at: 5)
            bundle.manifest.entries[path]?.deletedRevision = revision(Data("zero".utf8))
            bundle.manifest.entries[path]?.deletedAt = world.now
            try here.folder.put(bundle.encoded(), at: Folder.bundlePath)
        }
        try await here.save(.notes, "after", item: 4, at: world.later())
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.uploaded == [Kind.notes.path])
        #expect(result.outcome.failures.filter { $0.hasPrefix(path) }.count == (deleted ? 0 : 1))
        #expect(try here.bundle().manifest.entry(at: path)?.isMember != true)
        #expect(here.folder.versions.at(path).count == 1 && here.folder.body(path) == Data("one".utf8))
    }

    /// That copy is at the path, and the one the bundle names is the version.
    /// It is only written over, and nothing it says comes back.
    @Test(arguments: [false, true]) func aDeletedCopyAtThePathIsOnlyWrittenOver(hasMore: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], stranger = try world.device(), path = Kind.notes.path
        let live = try #require(here.folder.body(path))
        try await stranger.save(.notes, "deleted", item: 7, at: world.later())
        try await stranger.pass(at: world.later())
        let deleted = try #require(stranger.folder.body(path))
        var bundle = try here.bundle()
        bundle.manifest.entries[path]?.deletedRevision = revision(deleted)
        bundle.manifest.entries[path]?.deletedAt = 1
        try here.folder.put(bundle.encoded(), at: Folder.bundlePath)
        try here.folder.put(deleted, at: path)
        try here.folder.versions.keep(live, of: path)
        if hasMore { try await here.save(.notes, "more", item: 8, at: world.later()) }
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass)
        #expect(try await here.items(.notes) == ["both"] + (hasMore ? ["more"] : []))
        #expect((here.folder.body(path) == live) == !hasMore && here.folder.body(path) != deleted)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(here.folder.versions.at(path).isEmpty)
    }

    /// The deleted copy was here to be written over, and no more. Put back on
    /// another device since, it is a copy this one never had. The bundle can
    /// name it before it comes, and nothing takes its place.
    @Test func aDeletedCopyWrittenOverWasNeverHad() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], stranger = try world.device(), path = Kind.notes.path
        let live = try #require(here.folder.body(path))
        try await stranger.save(.notes, "deleted", item: 7, at: world.later())
        try await stranger.pass(at: world.later())
        let deleted = try #require(stranger.folder.body(path))
        var bundle = try here.bundle()
        bundle.manifest.entries[path]?.deletedRevision = revision(deleted)
        bundle.manifest.entries[path]?.deletedAt = 1
        try here.folder.put(bundle.encoded(), at: Folder.bundlePath)
        try here.folder.put(deleted, at: path)
        try here.folder.versions.keep(live, of: path)
        here.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
        try await here.save(.notes, "more", item: 8, at: world.later())
        await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
        try #require(here.folder.body(path) != deleted)
        // The live version is what was written from, and is at no path now.
        #expect(Device.kept(in: here.client.library.rootURL) == [live])

        try here.name(path, revision(deleted), at: world.now + 1)
        for _ in 1...2 {
            #expect(try await here.pass(at: world.later()).needsAnotherPass)
            #expect(try here.named(path) == revision(deleted) && here.folder.versions.at(path) == [live])
        }
        try here.folder.put(deleted, at: path)
        for _ in 1...2 { try await here.pass(at: world.later()) }
        #expect(try await here.items(.notes) == ["both", "deleted", "more"])
        #expect(here.folder.versions.at(path).isEmpty)
    }

    // MARK: - What moves meanwhile

    /// A pass ends after its write with no chance to say so, as when Lamp is
    /// made to quit. The copy written over is the one the bundle names. What
    /// this device had of it was on disk before the write, so it can finish.
    @Test func aSettleCutOffAfterItsWriteIsFinished() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 1)
        let here = world.devices[0], path = Kind.notes.path
        let theirs = try #require(here.folder.body(path)), versions = here.folder.versions.at(path)
        try here.folder.versions.keep(nil, of: Folder.bundlePath)
        try here.name(path, revision(theirs), at: world.now + 1)
        let file = here.client.library.rootURL.appendingPathComponent(LampSyncFileRecords.filename), seen = Kept()
        here.folder.hooks.beforeReplacing(Folder.bundlePath) {
            seen.keep(try Data(contentsOf: file))
            throw CocoaError(.fileWriteUnknown)
        }
        await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
        try #require(here.folder.body(path) != theirs && here.folder.versions.at(path) == versions)
        // As they were on disk then, and not as the throw left them.
        try #require(seen.data).write(to: file)

        let result = try await here.pass(at: world.later())
        #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty && here.folder.versions.at(path).isEmpty)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(.notes) == ["both", "from 0", "from 1"])
    }

    /// The copy at the path has all the named one beside it says, so there is
    /// nothing to send or resolve. As the bundle is written to name it, another
    /// comes in its place. The next pass reads that one, though the bundle and
    /// so the listing still name what has gone. So it does where the last look
    /// at the file failed, as a version of it had yet to download.
    @Test(arguments: [false, true]) func aCopyThatCameAsTheBundleWasWrittenIsRead(isUnread: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.notes.path, older = try #require(here.folder.body(path))
        try await here.save(.notes, "more", item: 8, at: world.later())
        try await here.pass(at: world.later())
        let current = try #require(here.folder.body(path)), other = try world.device()
        try await other.save(.notes, "another's", item: 9, at: world.later())
        try await other.pass(at: world.later())
        let theirs = try #require(other.folder.body(path)), file = here.folder.url(path)
        try here.folder.put(older, at: Kind.notes.beside)
        try here.name(path, revision(older), at: world.now + 1)
        let versions = here.folder.versions
        here.folder.hooks.beforeReplacing(Folder.bundlePath) {
            try theirs.write(to: file)
            guard isUnread else { return }
            try versions.keep(theirs, of: path)
            versions.lose(path)
        }
        let result = try await here.pass(at: world.later())
        #expect(try here.folder.body(path) == theirs && here.named(path) == revision(current))
        #expect(result.needsAnotherPass && result.outcome.failures.contains { $0.hasPrefix("\(path): ") } == isUnread)
        try versions.keep(nil, of: path)
        for _ in 1...3 { try await here.pass(at: world.later()) }
        #expect(try await here.items(.notes) == ["another's", "both", "more"])
        #expect(try here.named(path) == here.folder.body(path).map(revision))
    }


    /// The first records of a library, and two files to settle. Lamp is made to
    /// quit once both are written. What was saved before the second write still
    /// says what the first was written over.
    @Test func twoSettlesCutOffAreBothFinished() async throws {
        let world = try World(), kinds = [Kind.notes, .writing]
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        for kind in kinds { try await world.saveApart(kind) }
        world.exchange(winner: 1)
        let here = world.devices[0], theirs = kinds.map { here.folder.body($0.path) }
        try here.folder.versions.keep(nil, of: Folder.bundlePath)
        for kind in kinds { try here.name(kind.path, revision(#require(here.folder.body(kind.path))), at: world.now + 1) }
        let file = here.client.library.rootURL.appendingPathComponent(LampSyncFileRecords.filename), seen = Kept()
        try FileManager.default.removeItem(at: file)
        here.folder.hooks.beforeReplacing(Folder.bundlePath) {
            seen.keep(try Data(contentsOf: file))
            throw CocoaError(.fileWriteUnknown)
        }
        await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
        for (kind, was) in zip(kinds, theirs) { try #require(here.folder.body(kind.path) != was) }
        try #require(seen.data).write(to: file)

        let result = try await here.pass(at: world.later())
        #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty)
        for kind in kinds {
            #expect(try here.named(kind.path) == here.folder.body(kind.path).map(revision) && here.folder.versions.at(kind.path).isEmpty)
        }
    }

    /// The first double save after an update: the records don't say yet which
    /// copies were here. Both devices wrote over the one they agreed on, and
    /// neither's bundle was written. Each wrote over the named copy, so it may
    /// name what has its own write in it. One that only downloaded it can't.
    /// The other's file can also come only once each has read its own again.
    @Test(arguments: [0, 1], [(2, false), (2, true), (3, false), (3, true)])
    func aDoubleSaveWhoseBundlesWereStoppedIsNamed(winner: Int, _ setting: (devices: Int, comesLate: Bool)) async throws {
        let count = setting.devices
        let world = try World()
        defer { world.remove() }
        let path = Kind.notes.path
        try await world.begin(.notes, devices: count)
        for device in world.devices { try device.editRecords { $0.copiesHad = nil } }
        let agreed = try world.devices[0].named(path)
        for (index, device) in world.devices.prefix(2).enumerated() {
            try await device.save(.notes, "from \(index)", item: 5, at: world.later())
            device.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
            await #expect(throws: (any Error).self) { try await device.pass(at: world.later()) }
        }
        /// Stopped once more, and the record no longer says what was written over.
        func stopAgain() async throws {
            for device in world.devices.prefix(2) {
                device.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
                await #expect(throws: (any Error).self) { try await device.pass(at: world.later()) }
            }
        }
        if setting.comesLate { try await stopAgain() }
        world.exchange(winner: winner)
        for device in world.devices {
            try #require(try device.named(path) == agreed && device.folder.versions.at(path).count == 1)
        }
        if count == 3, winner == 1 {
            let last = world.devices[2]
            #expect(try await last.pass(at: world.later()).needsAnotherPass)
            #expect(try last.named(path) == agreed && last.folder.versions.at(path).count == 1)
        }
        if !setting.comesLate { try await stopAgain() }
        world.exchange(winner: winner)
        try await world.settle(rounds: 3)
        try await world.expectHealed(.notes, saying: ["both", "from 1"])
    }

    /// The same double save, and one device alone afterwards. Settling it sends
    /// a file, and the pass ends before its bundle, as when Lamp is made to
    /// quit, or the send is refused. By then no record says that this device
    /// wrote over the named copy, but what was saved before the send does.
    @Test(arguments: [false, true]) func aStoppedSettleOfADoubleSaveIsFinished(isRefused: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let path = Kind.notes.path
        try await world.begin(.notes, devices: 2)
        let here = world.devices[0], agreed = try here.named(path)
        try here.editRecords { $0.copiesHad = nil }
        for (index, device) in world.devices.enumerated() {
            try await device.save(.notes, "from \(index)", item: 20 + index, at: world.later())
            device.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
            await #expect(throws: (any Error).self) { try await device.pass(at: world.later()) }
        }
        world.exchange(winner: 0)
        let sent = here.folder.body(path), versions = here.folder.versions.at(path)
        try #require(try here.named(path) == agreed && versions.count == 1)
        let file = here.client.library.rootURL.appendingPathComponent(LampSyncFileRecords.filename), seen = Kept()
        if isRefused { here.folder.hooks.beforeReplacing(path) { throw CocoaError(.fileWriteNoPermission) } }
        here.folder.hooks.beforeReplacing(Folder.bundlePath) {
            seen.keep(try Data(contentsOf: file))
            throw CocoaError(.fileWriteUnknown)
        }
        await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
        try #require((here.folder.body(path) == sent) == isRefused && here.folder.versions.at(path) == versions)
        try #require(seen.data).write(to: file)

        let result = try await here.pass(at: world.later())
        #expect(!result.needsAnotherPass && result.outcome.failures.isEmpty && here.folder.versions.at(path).isEmpty)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(.notes) == ["both", "from 0", "from 1"])
    }

    /// A write whose bundle was stopped, and the next send is refused. What was
    /// sent and what it replaced stay noted until the bundle names a result,
    /// and then only that.
    @Test func whatWasSentAndReplacedIsNotedUntilOneIsNamed() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.notes.path, root = here.client.library.rootURL
        func noted() -> Set<String> { Set(LampSyncFileRecords.load(fromLibraryAt: root).sources[here.client.source]?.copiesHad?[path] ?? []) }
        let replaced = try #require(try here.named(path))
        var both: Set<String> = []
        for item in 8...9 {
            try await here.save(.notes, "more \(item)", item: item, at: world.later())
            if item == 9 { here.folder.hooks.beforeReplacing(path) { throw CocoaError(.fileWriteNoPermission) } }
            here.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
            await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
            both = [replaced, revision(try #require(here.folder.body(path)))]
            #expect(both.count == 2 && noted() == both)
        }
        for _ in 1...2 { try await here.pass(at: world.later()) }
        let named = try #require(try here.named(path))
        #expect(named == here.folder.body(path).map(revision) && !both.contains(named) && noted() == [named])
    }

    /// A download left a writing out, and the copy the bundle names has gone.
    /// What is sent then is a new file, in the place of none. So to settle that
    /// with a newer one isn't to have what the named copy said.
    @Test func aFileMadeWhereNoneWasTakesNoPlace() async throws {
        let world = try World()
        defer { world.remove() }
        let path = Kind.writing.path
        try await world.begin(.writing, devices: 2)
        let (here, there) = (world.devices[0], world.devices[1])
        try await at(world.later()) {
            _ = try await here.client.library.createEditableModule(kind: .devotional, name: "Held", id: "held", renamedAt: 1_000)
            _ = try await here.client.library.savePersonalDevotional(Device.writing("w-held", "here", in: "held"))
        }
        try await there.save(.writing, "theirs", item: "held", at: world.later())
        try await there.pass(at: world.later())
        world.exchange(winner: 1)
        let full = try #require(here.folder.body(path))
        try await here.pass(at: world.later())
        // By a clock far ahead, so that a send's own stamp doesn't pass it.
        try here.name(path, revision(full), at: world.now + 1_000_000_000_000)
        here.folder.remove(path)
        try await here.save(.writing, "more", item: 8, at: world.later())
        try await here.pass(at: world.later())
        let made = try #require(here.folder.body(path))
        try #require(try here.named(path) == revision(full))

        try await there.delete(.writing, item: "held", at: world.later())
        try await there.save(.writing, "newer", item: 8, at: world.later())
        try await there.pass(at: world.later())
        let newer = try #require(there.folder.body(path))
        try here.folder.put(newer, at: path)
        try here.folder.versions.keep(made, of: path)
        for _ in 1...2 {
            #expect(try await here.pass(at: world.later()).needsAnotherPass)
            #expect(try here.named(path) == revision(full) && here.folder.body(path) == newer && here.folder.versions.at(path) == [made])
        }
    }

    /// A module deleted and made again, and iCloud gives the deleted file both
    /// at the path and as a version. No copy there is the module, so nothing is
    /// taken in or resolved, with an edit here or without, and the person is
    /// told. With the file itself back, it is settled.
    @Test(arguments: [false, true]) func onlyDeletedCopiesOfAFileAreLeft(isEdited: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let kind = Kind.noteModule, path = kind.path
        try await world.begin(kind, devices: 1)
        let here = world.devices[0], live = try #require(here.folder.body(path))
        let old = try world.edited(live, "UPDATE note_entries SET id = 'study:1001007', verse_id = 1001007, content = 'deleted'")
        var bundle = try here.bundle()
        bundle.manifest.entries[path]?.deletedRevision = revision(old)
        bundle.manifest.entries[path]?.deletedAt = 1
        try here.folder.put(bundle.encoded(), at: Folder.bundlePath)
        if isEdited {
            try await here.save(kind, "more", item: 8, at: world.later())
            here.folder.hooks.beforeReplacing(Folder.bundlePath) { throw CocoaError(.fileWriteUnknown) }
            await #expect(throws: (any Error).self) { try await here.pass(at: world.later()) }
        }
        try here.folder.put(old, at: path)
        try here.folder.versions.keep(old, of: path)
        let items = ["both"] + (isEdited ? ["more"] : [])
        for _ in 1...2 {
            let result = try await here.pass(at: world.later())
            #expect(result.outcome.failures == ["\(path): \(LampSyncDirectoryStore.StoreError.unresolvedVersions(path).localizedDescription)"])
            #expect(here.folder.body(path) == old && here.folder.versions.at(path) == [old])
            #expect(try await here.items(kind) == items)
        }
        try here.folder.put(live, at: path)
        for _ in 1...2 { try await here.pass(at: world.later()) }
        #expect(here.folder.versions.at(path).isEmpty)
        #expect(try await here.items(kind) == items)
    }

    /// A library erased here has nothing of what it sent before. The bundle
    /// names that copy, and an older one is in the folder. It isn't named in
    /// its place, and what was erased comes back with the copy.
    @Test func anErasedLibraryNeverHadWhatItSent() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.notes.path, older = try #require(here.folder.body(path))
        try await here.save(.notes, "more", item: 8, at: world.later())
        try await here.pass(at: world.later())
        let sent = try #require(here.folder.body(path))
        // Nor at another server that had it from here.
        try here.editRecords {
            for path in [path, "Highlights/set.lamp"] { $0.namedCopies = ($0.namedCopies ?? [:]).merging([path: .init(revision: revision(sent), since: nil)]) { $1 } }
        }
        let root = here.client.library.rootURL
        var records = LampSyncFileRecords.load(fromLibraryAt: root)
        records.sources["folder:/elsewhere"] = records.sources[here.client.source]
        try #require(records.sources["folder:/elsewhere"]?.had(revision(sent), at: path) == true)
        try records.save(toLibraryAt: root)
        _ = try await here.client.library.erasePersonalData(kinds: [.notes, .highlights], includingLedger: true)

        try here.folder.put(older, at: path)
        try here.folder.versions.keep(older, of: path)
        for _ in 1...2 {
            #expect(try await here.pass(at: world.later()).needsAnotherPass)
            #expect(try here.named(path) == revision(sent) && here.folder.versions.at(path) == [older])
        }
        let elsewhere = try #require(LampSyncFileRecords.load(fromLibraryAt: root).sources["folder:/elsewhere"])
        #expect(elsewhere.files[path] == nil && elsewhere.copiesHad?[path] == nil && elsewhere.namedCopies == nil)
        try here.folder.put(sent, at: path)
        for _ in 1...2 { try await here.pass(at: world.later()) }
        #expect(try await here.items(.notes) == ["both", "more"])
        #expect(here.folder.versions.at(path).isEmpty)
    }

    /// A server has no versions to settle, so nothing is noted of what it was
    /// sent, which nothing would clear.
    @Test func aServerIsNotedNothingOfWhatItWasSent() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.device(), server = Server(folder: here.folder.store)
        for item in 1...2 {
            try await here.save(.notes, "note \(item)", item: item, at: world.later())
            let result = try await here.pass(at: world.later(), on: server)
            #expect(result.outcome.uploaded.contains(Kind.notes.path))
        }
        let source = try #require(LampSyncFileRecords.load(fromLibraryAt: here.client.library.rootURL).sources[here.client.source])
        #expect(source.files[Kind.notes.path] != nil && source.copiesHad == nil)
    }

    /// The copy at the path has it all, and the bundle is to name it. Another
    /// device puts its own there first, which the bundle isn't to name, nor is
    /// the one that has gone.
    @Test func aCopyThatLeftThePathIsNotNamed() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path
        let older = try #require(here.folder.versions.at(path).first)
        try await world.settle(rounds: 2)
        try here.folder.versions.keep(older, of: path)
        try here.name(path, revision(older), at: world.now + 1)
        let other = try world.device()
        try await other.save(.notes, "another's", item: 9, at: world.later())
        try await other.pass(at: world.later())
        let theirs = try #require(other.folder.body(path)), file = here.folder.url(path), hooks = here.folder.hooks
        // After the copies are read, as the bundle is read to be written.
        hooks.beforeReading(path) { hooks.beforeReading(Folder.bundlePath) { try theirs.write(to: file) } }
        let result = try await here.pass(at: world.later())
        try #require(here.folder.body(path) == theirs)
        #expect(result.needsAnotherPass && here.folder.versions.at(path) == [older])
        #expect(try here.named(path) == revision(older))
        for _ in 1...2 { try await here.pass(at: world.later()) }
        #expect(here.folder.versions.at(path).isEmpty)
        #expect(try here.named(path) == here.folder.body(path).map(revision))
        #expect(try await here.items(.notes) == ["another's", "both", "from 0", "from 1"])
    }

    /// A version comes after the copies were read. It stays, and a pass is owed.
    @Test func aVersionThatComesMeanwhileOwesAPass() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        let here = world.devices[0], path = Kind.notes.path
        let older = try #require(here.folder.body(path))
        try await here.save(.notes, "newer", item: 2, at: world.later())
        try await here.pass(at: world.later())
        let other = try world.device()
        try await other.save(.notes, "another's", item: 9, at: world.later())
        try await other.pass(at: world.later())
        let theirs = try #require(other.folder.body(path)), versions = here.folder.versions
        try versions.keep(older, of: path)
        here.folder.hooks.beforeReplacing(path) { try versions.keep(theirs, of: path) }
        let result = try await here.pass(at: world.later())
        #expect(result.needsAnotherPass && result.outcome.failures.isEmpty && versions.at(path) == [theirs])
        #expect(try await !here.pass(at: world.later()).needsAnotherPass)
        #expect(versions.at(path).isEmpty)
        #expect(try await here.items(.notes) == ["another's", "both", "newer"])
    }

    /// The look made every couple of minutes reads no file, and starts a pass
    /// for a version a settle covers. One it doesn't would start one every time.
    @Test func aVersionIsWorkForAProbeWhereItCanBeSettled() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0], path = Kind.notes.path, highlights = "Highlights/set.lamp"
        for _ in 1...2 { try await here.pass(at: world.later()) }
        try here.folder.put(Data("marks".utf8), at: highlights)
        var recorded = LampSyncFileRecords.load(fromLibraryAt: here.client.library.rootURL).listedRevisions(in: here.client.source)
        recorded[highlights] = "known"
        func work() async throws -> [String: String?] {
            LampSyncFilePlan.probeWork(
                listing: try await LampSyncFilePlan.listing(in: here.folder.store, recorded: recorded), recorded: recorded
            )
        }
        #expect(try await work().isEmpty)
        try here.folder.versions.keep(Data("older".utf8), of: highlights)
        #expect(try await work().isEmpty)
        try here.folder.versions.keep(#require(here.folder.body(path)), of: path)
        let reads = here.folder.reads(nil), found = try await work()
        #expect(Array(found.keys) == [path] && here.folder.reads(nil) == reads)
        // The same answer each time, so one that can't be settled waits as
        // long as any other work a pass left.
        #expect(try await work() == found)
        #expect(!LampSyncFilePlan.probeStartsAPass(work: found, actedOn: found, actedLongAgo: false))
        try await here.pass(at: world.later())
        #expect(try await work().isEmpty)
    }

    // MARK: - What it waits for, and what it costs

    /// The bundle names a copy that is in none of those here. What the settle
    /// would send waits for it, and the version stays meanwhile.
    @Test func aNamedCopyStillToComeIsWaitedFor() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 2)
        try await world.saveApart(.notes)
        world.exchange(winner: 0)
        let here = world.devices[0], path = Kind.notes.path
        let versions = here.folder.versions.at(path), body = here.folder.body(path)
        try here.name(path, revision(Data("a third".utf8)), at: world.now + 1)
        let result = try await here.pass(at: world.later())
        #expect(result.outcome.awaitingNamedCopy.keys.sorted() == [path] && result.needsAnotherPass)
        #expect(here.folder.versions.at(path) == versions && here.folder.body(path) == body)
    }

    /// A folder with nothing to do is asked once of each listed file whether
    /// it has versions, and no file's content is read but the bundle's.
    @Test func anIdlePassReadsNoContent() async throws {
        let world = try World()
        defer { world.remove() }
        try await world.begin(.notes, devices: 1)
        let here = world.devices[0]
        for _ in 1...2 { try await here.pass(at: world.later()) }
        let reads = here.folder.reads(nil), asks = here.folder.versions.asks
        let result = try await here.pass(at: world.later())
        #expect(!result.needsAnotherPass && here.folder.reads(nil) == reads)
        #expect(here.folder.versions.asks.filter { $0.key != Folder.bundlePath && $0.value != asks[$0.key, default: 0] + 1 }.isEmpty)
    }

    // MARK: - Fixtures

    nonisolated private static let aColumnMore = "ALTER TABLE note_entries ADD COLUMN mood TEXT; UPDATE note_entries SET mood = 'glad'"

    /// The versions of each file in one folder, resolved as iCloud does.
    private final class Versions: @unchecked Sendable {
        private let lock = NSLock(), root: URL, side: URL
        private var copies: [String: [URL]] = [:], asked: [String: Int] = [:]
        private var resolving: (@Sendable (String) -> Void)?

        init(root: URL) {
            self.root = root
            side = root.appendingPathExtension("versions")
        }

        private func path(_ url: URL) -> String {
            let whole = url.standardizedFileURL.path, base = root.standardizedFileURL.path + "/"
            return whole.hasPrefix(base) ? String(whole.dropFirst(base.count)) : whole
        }
        var asks: [String: Int] { lock.withLock { asked } }
        func at(_ path: String) -> [Data] { lock.withLock { copies[path] ?? [] }.compactMap { try? Data(contentsOf: $0) } }
        /// Nil resolves them all.
        func keep(_ data: Data?, of path: String) throws {
            guard let data else { return lock.withLock { copies[path] = nil } }
            try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true)
            let url = side.appendingPathComponent(UUID().uuidString)
            try data.write(to: url)
            lock.withLock { copies[path, default: []].append(url) }
        }
        func beforeResolving(_ work: @escaping @Sendable (String) -> Void) { lock.withLock { resolving = work } }
        /// iCloud lists them and can't give them.
        func lose(_ path: String) {
            for url in lock.withLock({ copies[path] ?? [] }) { try? FileManager.default.removeItem(at: url) }
        }
        var seam: LampSyncDirectoryStore.ConflictVersions {
            .init(
                unresolved: { [self] url in
                    let path = path(url)
                    return lock.withLock {
                        asked[path, default: 0] += 1
                        return copies[path] ?? []
                    }
                },
                resolve: { [self] url, resolved in
                    let path = path(url)
                    lock.withLock { resolving }?(path)
                    lock.withLock { copies[path]?.removeAll { resolved.contains($0) } }
                }
            )
        }
    }

    private final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: Data?
        var data: Data? { lock.withLock { kept } }
        func keep(_ data: Data) { lock.withLock { kept = data } }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Int] = []
        var counts: [Int] { lock.withLock { all } }
        func note(_ count: Int) { lock.withLock { all.append(count) } }
    }

    /// What the folder was asked for, and what happens first.
    private final class Hooks: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [(path: String, replacing: Bool)] = []
        private var pending: [(path: String, replacing: Bool, work: @Sendable () throws -> Void)] = []

        func beforeReplacing(_ path: String, _ work: @escaping @Sendable () throws -> Void) { lock.withLock { pending.append((path, true, work)) } }
        func beforeReading(_ path: String, _ work: @escaping @Sendable () throws -> Void) { lock.withLock { pending.append((path, false, work)) } }
        func clear() { lock.withLock { pending.removeAll() } }
        func count(_ path: String?, replacing: Bool) -> Int {
            lock.withLock { log.filter { $0.replacing == replacing && (path == nil ? $0.path != Folder.bundlePath : $0.path == path) }.count }
        }
        /// Each happens once.
        func note(_ path: String, replacing: Bool) throws {
            let due = lock.withLock {
                log.append((path, replacing))
                let due = pending.filter { $0.path == path && $0.replacing == replacing }
                pending.removeAll { $0.path == path && $0.replacing == replacing }
                return due
            }
            for item in due { try item.work() }
        }
    }

    private struct Folder {
        static let bundlePath = LampSyncFolderLayout.bundlePath
        let root: URL, versions: Versions, hooks = Hooks()

        init(root: URL) {
            self.root = root
            versions = Versions(root: root)
        }

        func url(_ path: String) -> URL { root.appendingPathComponent(path) }
        func body(_ path: String) -> Data? { try? Data(contentsOf: url(path)) }
        func remove(_ path: String) { try? FileManager.default.removeItem(at: url(path)) }
        func put(_ data: Data, at path: String) throws {
            try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url(path))
        }
        /// A write gives the path another file.
        func inode(_ path: String) throws -> UInt64? {
            try FileManager.default.attributesOfItem(atPath: url(path).path)[.systemFileNumber] as? UInt64
        }
        func reads(_ path: String?) -> Int { hooks.count(path, replacing: false) }
        func writes(_ path: String) -> Int { hooks.count(path, replacing: true) }
        var paths: [String] {
            (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter {
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: url($0).path, isDirectory: &isFolder) && !isFolder.boolValue
            }
        }

        var store: LampSyncDirectoryStore {
            let base = root.standardizedFileURL.path + "/", hooks = hooks
            return .init(
                root: root, downloadTimeout: .zero, conflictVersions: versions.seam,
                coordination: .init { url, access, body in
                    try hooks.note(String(url.standardizedFileURL.path.dropFirst(base.count)), replacing: access != .reading)
                    try body(url)
                },
                startDownloading: { _ in }
            )
        }
    }

    /// A server over a folder, which keeps no versions.
    private struct Server: LampSyncRemoteStore {
        let folder: LampSyncDirectoryStore
        func list(directory: String) async throws -> [LampSyncRemoteEntry]? { try await folder.list(directory: directory) }
        func read(path: String) async throws -> LampSyncRemoteFile? { try await folder.read(path: path) }
        func revision(path: String) async throws -> String? { try await folder.revision(path: path) }
        func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await folder.write(data, to: path, condition: condition)
        }
        func delete(path: String, condition: LampSyncWriteCondition) async throws {
            try await folder.delete(path: path, condition: condition)
        }
    }

    @MainActor private final class Device {
        let client: Client, folder: Folder

        init(folder: Folder) throws {
            client = try Client(savesSettings: true)
            self.folder = folder
        }

        func bundle() throws -> LampSyncSettingsBundle { try .decode(#require(folder.body(Folder.bundlePath))) }
        func named(_ path: String) throws -> String? { try bundle().manifest.entry(at: path)?.revision }
        func name(_ path: String, _ revision: String, at time: Int64) throws {
            var bundle = try bundle()
            bundle.manifest = try bundle.manifest.recordingWrite(
                path, revision: revision, replacing: bundle.manifest.entry(at: path)?.revision, at: time
            )
            try folder.put(bundle.encoded(), at: Folder.bundlePath)
        }

        func editRecords(_ edit: (inout LampSyncFileRecords.Source) -> Void) throws {
            var records = LampSyncFileRecords.load(fromLibraryAt: client.library.rootURL)
            edit(&records.sources[client.source, default: .init()])
            try records.save(toLibraryAt: client.library.rootURL)
        }

        @discardableResult
        func pass(at time: Int64, on server: (any LampSyncRemoteStore)? = nil) async throws -> Pass.Result {
            try await LampLibrary.$fixedMilliseconds.withValue(time) {
                try await Pass(
                    library: client.library, store: server ?? folder.store, source: client.source, preferenceSource: client.source,
                    workspace: client.root.appendingPathComponent("Pass"), defaults: client.defaults,
                    defaultsDomain: client.suiteName, deviceName: "Test device", syncsWorkspaceFiles: false,
                    syncsDecks: true, adoptsEditableModules: true, openWritings: { [] }, settings: .macDefaults, patience: .immediate,
                    log: { _, _, _ in }
                ).run()
            }
        }

        static func writing(_ id: String, _ text: String, in module: String) -> LampDevotional {
            LampDevotional(id: id, moduleID: module, moduleName: "Writing", title: text, content: text)
        }
        func save(_ kind: Kind, _ text: String, item: Int, at time: Int64) async throws {
            if !kind.holdsNotes { return try await save(kind, text, item: "\(item)", at: time) }
            try await LampLibrary.$fixedMilliseconds.withValue(time) {
                _ = try await client.library.setPersonalVerseNote(reference: 1_001_000 + item, moduleID: kind.moduleID, content: text)
            }
        }
        func save(_ kind: Kind, _ text: String, item: String, at time: Int64) async throws {
            try await LampLibrary.$fixedMilliseconds.withValue(time) {
                _ = try await client.library.savePersonalDevotional(Self.writing("w-\(item)", text, in: kind.moduleID))
            }
        }
        /// What is kept of the versions resolved here, in the order it was kept.
        nonisolated static func kept(in root: URL) -> [Data] {
            let folder = root.appendingPathComponent(LampSyncResolvedCopies.folderName)
            return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
                .compactMap { try? Data(contentsOf: folder.appendingPathComponent($0)) }
        }
        func delete(_ kind: Kind, item: Int, at time: Int64) async throws { try await delete(kind, item: "\(item)", at: time) }
        func delete(_ kind: Kind, item: String, at time: Int64) async throws {
            let library = client.library
            try await LampLibrary.$fixedMilliseconds.withValue(time) {
                if kind.holdsNotes {
                    try await library.deleteVerseNote(id: LampLibrary.noteID(moduleID: kind.moduleID, reference: 1_001_000 + (Int(item) ?? 0)))
                } else if kind.isModule {
                    _ = try await library.deleteEditableModuleWriting(moduleID: kind.moduleID, id: "w-\(item)")
                } else {
                    _ = try await library.deletePersonalDevotional(id: "w-\(item)")
                }
            }
        }
        func items(_ kind: Kind) async throws -> [String] {
            kind.holdsNotes ? try await client.library.verseNotes(moduleID: kind.moduleID).map(\.content).sorted()
                : try await client.library.storedWritings(moduleID: kind.moduleID).map(\.title).sorted()
        }
    }

    /// The devices, and iCloud between their folders.
    @MainActor private final class World {
        let root: URL
        private(set) var now: Int64 = 1_000_000
        private(set) var devices: [Device] = []
        private var others: [Device] = []
        private var agreed: [String: Data] = [:]

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-file-copies-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func remove() {
            for device in devices + others { device.client.remove() }
            try? FileManager.default.removeItem(at: root)
        }

        func later() -> Int64 {
            now += 10_000
            return now
        }

        /// The file with its rows changed.
        func edited(_ file: Data, _ sql: String) throws -> Data {
            let packed = root.appendingPathComponent(UUID().uuidString + ".lamp"), open = packed.appendingPathExtension("sqlite")
            try file.write(to: packed)
            try LampLibrary.unpack(packed, to: open)
            let queue = try DatabaseQueue(path: open.path)
            try queue.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
                try db.execute(sql: sql)
            }
            try queue.close()
            return try LampPublishedSQLite.pack(databaseAt: open)
        }

        /// One whose folder iCloud doesn't join to the rest.
        func device() throws -> Device {
            let folder = Folder(root: root.appendingPathComponent(UUID().uuidString, isDirectory: true))
            try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
            let device = try Device(folder: folder)
            others.append(device)
            return device
        }

        /// Devices that agree on a file with one item in it.
        func begin(_ kind: Kind, devices count: Int) async throws {
            for _ in 0..<count { devices.append(try device()) }
            others.removeAll()
            let first = devices[0]
            if kind.isModule {
                try await LampLibrary.$fixedMilliseconds.withValue(later()) {
                    _ = try await first.client.library.createEditableModule(
                        kind: kind.holdsNotes ? .notes : .devotional, name: "Study", id: "study", renamedAt: 1_000
                    )
                }
            }
            try await first.save(kind, "both", item: 1, at: later())
            // One at a time, as the first device alone fills a new folder.
            for device in devices {
                try await device.pass(at: later())
                exchange(winner: devices.firstIndex { $0 === device }!)
            }
            try await settle(rounds: 3)
            for device in devices { try #require(try await device.items(kind) == ["both"]) }
        }

        /// Each saves an item of its own and syncs, with iCloud carrying nothing.
        func saveApart(_ kind: Kind) async throws {
            for (index, device) in devices.enumerated() {
                try await device.save(kind, "from \(index)", item: 20 + index, at: later())
                try await device.pass(at: later())
            }
        }

        /// iCloud catches up. Of several changes to one file, the winner's is
        /// at the path everywhere and the rest are versions of it. One
        /// resolved on any device is resolved on all. True if anything moved.
        @discardableResult
        func exchange(winner: Int) -> Bool {
            var moved = false
            let order = [devices[winner]] + devices.enumerated().filter { $0.offset != winner }.map(\.element)
            for path in Set(devices.flatMap(\.folder.paths)).union(agreed.keys).sorted() {
                let changes = order.map { $0.folder.body(path) }.filter { $0 != agreed[path] }
                let current = changes.isEmpty ? agreed[path] : changes.lazy.compactMap { $0 }.first
                var versions: [Data] = []
                let sets = devices.map { $0.folder.versions.at(path) }
                for copy in sets.flatMap({ $0 }) where !versions.contains(copy) {
                    let wasKnown = kept[path]?.contains(copy) == true
                    if !wasKnown || sets.allSatisfy({ $0.contains(copy) }) { versions.append(copy) }
                }
                for case let change? in changes where change != current && !versions.contains(change) { versions.append(change) }
                if !changes.isEmpty || versions != kept[path] ?? [] { moved = true }
                for device in devices {
                    if let current {
                        if device.folder.body(path) != current { try? device.folder.put(current, at: path) }
                    } else {
                        device.folder.remove(path)
                    }
                    if device.folder.versions.at(path) != versions {
                        try? device.folder.versions.keep(nil, of: path)
                        for copy in versions { try? device.folder.versions.keep(copy, of: path) }
                    }
                }
                agreed[path] = current
                kept[path] = versions
            }
            return moved
        }
        private var kept: [String: [Data]] = [:]

        /// Every device syncs at once, and iCloud catches up, until nothing
        /// moves: by `rounds`, or the devices are answering each other.
        func settle(rounds: Int) async throws {
            for round in 0... {
                for device in devices { try await device.pass(at: later()) }
                guard exchange(winner: round % devices.count) else { return }
                try #require(round < rounds, "still writing after \(rounds) rounds")
            }
        }

        func expectHealed(_ kind: Kind, saying items: [String]) async throws {
            for device in devices {
                let result = try await device.pass(at: later())
                #expect(result.outcome.failures.isEmpty && !result.needsAnotherPass)
                #expect(try await device.items(kind) == items)
                #expect(device.folder.versions.at(kind.path).isEmpty && device.folder.versions.at(Folder.bundlePath).isEmpty)
                #expect(try device.named(kind.path) == device.folder.body(kind.path).map(revision))
            }
            #expect(!exchange(winner: 0))
        }
    }
}

private func revision(_ data: Data) -> String {
    LampSyncDirectoryStore.revision(forDigest: LampSyncContentRevision.digest(for: data))
}

private func at<T>(_ milliseconds: Int64, _ work: @MainActor () async throws -> T) async throws -> T {
    try await LampLibrary.$fixedMilliseconds.withValue(milliseconds) { try await work() }
}
