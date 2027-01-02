import Foundation
@testable import LampModuleKit
import Testing

/// A folder iCloud fills file by file, whose bundle came before a file it
/// names. Each device has a folder of its own, and the test carries files
/// between them.
struct LampSyncNamedCopyWaitTests {
    private static let notes = "Notes/mine.lamp"
    private static let hour: Int64 = 60 * 60 * 1_000, day = 24 * hour
    private static let start: Int64 = 1_800_000_000_000
    private static let grace = LampSyncBundlePass.namedCopyGrace

    // MARK: - What is withheld

    /// Edited here, over the older copy this device agreed on.
    @Test func anEditWaitsForTheCopyTheManifestNames() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        let named = try here.named()
        for minute in 0..<3 as Range<Int64> {
            let outcome = try await here.pass(at: Self.start + minute * 60_000)
            #expect(outcome.awaitingNamedCopy == [Self.notes: Self.start])
            #expect(outcome.changedDuringPass == [Self.notes] && outcome.owesAnotherPass)
            #expect(outcome.uploaded.isEmpty && outcome.failures.isEmpty)
            // The copy merged is the one agreed on.
            #expect(outcome.heldMerges.isEmpty)
            #expect(try here.named() == named)
            #expect(here.inFolder() == "one" && here.held() == "mine one")
        }

        here.bring(from: there)
        let outcome = try await here.pass(at: Self.start + Self.hour)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        #expect(here.inFolder() == "mine one theirs")
        #expect(here.waits == nil)
    }

    /// Nothing at the path yet, and this device has one of its own.
    @Test func aFileOfItsOwnWaitsToo() async throws {
        let world = try World()
        defer { world.remove() }
        let there = try world.device(), here = try world.device()
        there.edit("theirs")
        _ = try await there.pass(at: Self.start)
        here.bringBundle(from: there)
        here.edit("mine")
        let outcome = try await here.pass(at: Self.start)
        #expect(outcome.awaitingNamedCopy == [Self.notes: Self.start] && outcome.uploaded.isEmpty)
        #expect(here.inFolder() == nil)
        #expect(here.records.record(Self.notes, in: here.source) == nil)

        here.bring(from: there)
        _ = try await here.pass(at: Self.start + 1)
        #expect(here.inFolder() == "mine theirs")
    }

    /// What iCloud was seen to give for a file it hadn't brought: the old
    /// bytes, or no file and nothing in its place.
    enum Late: CaseIterable { case oldBytes, noFile }

    /// Neither is sent over, taken for the other device's deletion, or a
    /// failure, whether or not there is something here to send.
    @Test(arguments: Late.allCases, [true, false])
    func aLateFileIsLeftAsItIs(_ late: Late, edited: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        if late == .noFile { here.take() }
        if !edited { here.edit("one") }
        let named = try here.named(), held = here.held(), inFolder = here.inFolder()
        try #require(inFolder == (late == .noFile ? nil : "one"))
        for minute in 0..<3 as Range<Int64> {
            let outcome = try await here.pass(at: Self.start + minute * 60_000)
            #expect(outcome.awaitingNamedCopy == (edited ? [Self.notes: Self.start] : [:]))
            #expect(outcome.otherThanNamed == (late == .oldBytes ? [Self.notes] : []))
            #expect(outcome.failures.isEmpty && outcome.uploaded.isEmpty)
            #expect(outcome.deletedLocally.isEmpty && outcome.tombstoned.isEmpty)
            #expect(here.held() == held && here.inFolder() == inFolder)
            #expect(try here.named() == named)
            #expect(try here.bundle().manifest.entry(at: Self.notes)?.isMember == true)
        }
        here.bring(from: there)
        let outcome = try await here.pass(at: Self.start + Self.hour)
        #expect(outcome.failures.isEmpty && outcome.awaitingNamedCopy.isEmpty)
        #expect(here.held() == (edited ? "mine one theirs" : "one theirs"))
        #expect(here.inFolder() == here.held())
    }

    /// Neither the older copy agreed on nor the one named.
    @Test func aThirdCopyIsNotSentOverEither() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.put("one third")
        let named = try here.named()
        for time in [Self.start, Self.start + 1] {
            let outcome = try await here.pass(at: time)
            #expect(outcome.awaitingNamedCopy == [Self.notes: Self.start])
            // Its words are here, and a screen may not show them.
            #expect(outcome.heldMerges == [Self.notes: Self.revision("one third")])
            #expect(here.held() == "mine one third" && here.inFolder() == "one third")
        }
        #expect(try here.named() == named)
    }

    /// The copy only came down, over nothing edited here, and the words it
    /// hasn't are still to go back over it.
    @Test func aHeldMergeOfADownloadIsToldToo() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        (here.library.mergesInstalls, here.library.keepsExports) = (true, true)
        here.edit("one")
        here.put("third")
        for time in [Self.start, Self.start + 1] {
            let outcome = try await here.pass(at: time)
            #expect(outcome.awaitingNamedCopy == [Self.notes: Self.start])
            #expect(outcome.heldMerges == [Self.notes: Self.revision("third")])
            #expect(outcome.installed.isEmpty && outcome.reconciled.isEmpty && outcome.uploaded.isEmpty)
            #expect(here.held() == "one third" && here.inFolder() == "third")
        }
    }

    /// iCloud can take the older file away between the listing and the read.
    /// Nothing is merged and nothing can be sent, and the edit is still owed a
    /// pass: once the file is there, no change of the folder's list starts one.
    /// That holds however far its wait is, and leaves it there.
    @Test(arguments: Wait.allCases) func anEditWhoseFileVanishesIsStillOwedAPass(_ wait: Wait) async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        let over = Self.start + Self.day + Self.grace
        if wait != .none { _ = try await here.pass(at: Self.start) }
        if wait == .over {
            _ = try await here.pass(at: Self.start + Self.day)
            here.store.refusesWrites = true
            let refused = try await here.pass(at: over)
            try #require(refused.failures.count == 1 && refused.awaitingNamedCopy.isEmpty)
            here.store.refusesWrites = false
        }
        let waits = here.waits, time = wait == .over ? over : Self.start
        try #require((waits == nil) == (wait == .none))
        try #require((waits?[Self.notes]?.since == nil) == (wait != .begun))
        for time in [time + 1, time + 2] {
            here.store.vanishing = [Self.notes]
            let outcome = try await here.pass(at: time)
            try #require(here.store.vanishing.isEmpty)
            #expect(outcome.owesAnotherPass && outcome.changedDuringPass == [Self.notes])
            #expect(outcome.awaitingNamedCopy.isEmpty && outcome.failures.isEmpty && outcome.uploaded.isEmpty)
            #expect(here.waits == waits)
        }
        if wait != .over { here.bring(from: there) }
        let outcome = try await here.pass(at: time + 3)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        #expect(here.inFolder() == (wait == .over ? "mine one" : "mine one theirs"))
    }

    enum Wait: CaseIterable { case none, begun, over }

    /// Nothing here to send, and a listed file gone when it is read.
    @Test func aDownloadThatVanishesIsOwedAPass() async throws {
        let world = try World()
        defer { world.remove() }
        let there = try world.device(), here = try world.device()
        there.edit("theirs")
        _ = try await there.pass(at: Self.start)
        here.copyFolder(from: there)
        here.store.vanishing = [Self.notes]
        let gone = try await here.pass(at: Self.start + 1)
        #expect(gone.owesAnotherPass && gone.changedDuringPass == [Self.notes])
        #expect(gone.installed.isEmpty && gone.failures.isEmpty && here.held() == nil)
        let outcome = try await here.pass(at: Self.start + 2)
        #expect(!outcome.owesAnotherPass && outcome.installed == [Self.notes] && here.held() == "theirs")
    }

    /// The older bytes come down to a device with no copy, and are left alone
    /// where it has them. Only a read finds the named ones, so a pass is owed
    /// until then, which writes nothing and brings nothing.
    @Test(arguments: [false, true]) func olderBytesOweAPassUntilTheNamedOnesCome(joining: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let (had, there) = try await world.withALateCopy()
        let here = joining ? try world.device() : had
        if joining {
            here.copyFolder(from: had)
            let first = try await here.pass(at: Self.start)
            #expect(first.installed == [Self.notes] && first.otherThanNamed == [Self.notes] && first.owesAnotherPass)
        } else {
            here.edit("one")
        }
        let bundle = try here.bundle(), records = here.records, installs = here.library.installs
        here.store.calls = []
        for time in 1...3 as ClosedRange<Int64> {
            let outcome = try await here.pass(at: Self.start + time)
            #expect(outcome.otherThanNamed == [Self.notes] && outcome.owesAnotherPass)
            #expect(outcome.installed + outcome.reconciled + outcome.alreadyInStep + outcome.changedDuringPass == [])
            #expect(outcome.uploaded.isEmpty && outcome.failures.isEmpty && outcome.awaitingNamedCopy.isEmpty)
        }
        #expect(here.library.installs == installs && here.held() == "one" && here.records == records)
        #expect(try here.bundle() == bundle)
        #expect(!here.store.calls.contains { $0.hasPrefix("write") })

        here.bring(from: there)
        let outcome = try await here.pass(at: Self.start + 4)
        #expect(outcome.installed == [Self.notes] && here.held() == "one theirs")
        #expect(outcome.otherThanNamed.isEmpty && !outcome.owesAnotherPass)
    }

    /// Other bytes than those this device has are taken in, once.
    @Test func aThirdCopyIsTakenInOnce() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.edit("one")
        here.put("third")
        for installed in [[Self.notes], []] {
            let outcome = try await here.pass(at: Self.start)
            #expect(outcome.installed == installed && outcome.otherThanNamed == [Self.notes])
            #expect(here.held() == "third")
        }
    }

    /// A server gave what its listing said, or what came since.
    @Test func aServersOtherCopyOwesNothing() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.edit("one")
        here.isVersioned = false
        #expect(try await !here.pass(at: Self.start).owesAnotherPass)
    }

    /// Nothing lists a picture, and nobody may ever send this one.
    @Test func aPictureNotSentYetOwesNothing() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.device(), picture = "WritingMedia/writing/w/sun.png"
        try await here.name(picture, Self.revision("sun"))
        here.store.calls = []
        for time in 0...1 as ClosedRange<Int64> {
            let outcome = try await here.pass(at: Self.start + time)
            #expect(!outcome.owesAnotherPass && outcome.failures.isEmpty && outcome.installed.isEmpty)
        }
        #expect(here.store.calls.filter { $0 == "read \(picture)" }.count == 2)
    }

    /// The folder refused a picture over the one there, which is then gone.
    @Test func aPictureGoneAfterItsRefusalIsOwedAPass() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.device(), picture = "WritingMedia/writing/w/sun.png"
        here.edit("sun", at: picture)
        here.put("sun", at: picture)
        here.store.vanishing = [picture]
        let gone = try await here.pass(at: Self.start)
        try #require(here.store.vanishing.isEmpty)
        #expect(gone.owesAnotherPass && gone.changedDuringPass == [picture])
        #expect(gone.failures.isEmpty && gone.uploaded.isEmpty)
        let outcome = try await here.pass(at: Self.start + 1)
        #expect(!outcome.owesAnotherPass && outcome.alreadyInStep == [picture])
        #expect(try here.named(picture) == Self.revision("sun"))
    }

    /// One read fails for all that are merged together.
    @Test func aFileThatVanishesIsListedThoughItsGroupFails() async throws {
        let world = try World()
        defer { world.remove() }
        let other = "Notes/other.lamp"
        let (here, there) = try await world.withALateCopy()
        there.edit("other", at: other)
        _ = try await there.pass(at: Self.start - 2)
        for path in [LampSyncFolderLayout.bundlePath, other] { here.bring(path, from: there) }
        here.edit("mine", at: other)
        here.store.vanishing = [Self.notes]
        here.store.unreadable = [other]
        let outcome = try await here.pass(at: Self.start)
        #expect(outcome.failures.count == 1 && outcome.changedDuringPass == [Self.notes])
    }

    /// Nothing in the bundle moves for a send the folder refuses.
    @Test func aRefusedSendOwesAPass() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.device()
        here.edit("one")
        for time in 0...2 as ClosedRange<Int64> { _ = try await here.pass(at: Self.start + time) }
        here.edit("one two")
        let before = try here.bundle()
        here.store.refusesWrites = true
        let refused = try await here.pass(at: Self.start + 3)
        #expect(refused.owesAnotherPass && refused.failures.count == 1)
        #expect(try here.bundle() == before)
        here.store.refusesWrites = false
        let sent = try await here.pass(at: Self.start + 4)
        #expect(!sent.owesAnotherPass && sent.uploaded == [Self.notes])
    }

    /// The list that says a person removed a source waits, so the source's
    /// deletion waits for the list, however long ago it was. Once the list may
    /// go, the deletion follows it, or goes without it where it is refused.
    @Test(arguments: [false, true], [false, true])
    func aRemovedSourceWaitsForItsList(longAgo: Bool, refused: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let folder = LampWritingWorkspaceLayout.directoryName(for: "w")
        let list = LampWritingWorkspaceLayout.removedFilesPath(folder: folder)
        let source = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "source.txt")
        let there = try world.device(), here = try world.device()
        there.edit("source", at: source)
        there.edit("list", at: list)
        _ = try await there.pass(at: Self.start - 3 * Self.day)
        here.copyFolder(from: there)
        for time in [Self.start, Self.start + 1] { _ = try await here.pass(at: time) }
        try #require(here.held(source) == "source")
        there.edit("list other", at: list)
        _ = try await there.pass(at: Self.start + 2)
        here.bringBundle(from: there)

        here.edit("list removed", at: list)
        here.edit(nil, at: source)
        let first = Self.start + 3, overdue = first + Self.day, deleting = [source: longAgo ? first - 2 * Self.day : first]
        for time in [first, overdue, overdue + Self.grace - 1] {
            let outcome = try await here.pass(at: time, deleting: deleting)
            #expect(outcome.awaitingNamedCopy == [list: first])
            #expect(outcome.deferred == [source])
            #expect(try here.bundle().manifest.entry(at: source)?.isMember == true)
            #expect(here.inFolder(source) == "source")
        }
        here.store.refusesWrites = refused
        here.store.calls = []
        let outcome = try await here.pass(at: overdue + Self.grace, deleting: deleting)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.deferred.isEmpty)
        #expect(outcome.uploaded == (refused ? [] : [list]))
        #expect(try here.bundle().manifest.entry(at: source)?.isMember == false)
        #expect(here.store.calls.contains("write \(list)"))
    }

    /// Another file of the group fails, so the list isn't merged and isn't
    /// sent. It waits for no copy, and the removal goes after its own day.
    @Test func aRemovedSourceWaitsADayForAGroupThatFails() async throws {
        let world = try World()
        defer { world.remove() }
        let folder = LampWritingWorkspaceLayout.directoryName(for: "w")
        let list = LampWritingWorkspaceLayout.removedFilesPath(folder: folder)
        let source = try LampWritingWorkspaceLayout.contextPath(folder: folder, relativePath: "source.txt")
        let there = try world.device(), here = try world.device()
        for (text, path) in [("source", source), ("list", list), ("one", Self.notes)] { there.edit(text, at: path) }
        _ = try await there.pass(at: Self.start - 3)
        here.copyFolder(from: there)
        for time in [Self.start - 2, Self.start - 1] { _ = try await here.pass(at: time) }
        there.edit("list other", at: list)
        there.edit("one theirs")
        _ = try await there.pass(at: Self.start)
        here.copyFolder(from: there)

        here.edit("list removed", at: list)
        here.edit("mine one")
        here.edit(nil, at: source)
        here.store.unreadable = [Self.notes]
        for (time, waits) in [(Self.start + 1, true), (Self.start + LampSyncBundlePass.listWait, true),
                              (Self.start + LampSyncBundlePass.listWait + 1, false)] {
            let outcome = try await here.pass(at: time, deleting: [source: Self.start + 1])
            #expect(outcome.awaitingNamedCopy.isEmpty && here.waits == nil && outcome.failures.count == 1)
            #expect(outcome.deferred == (waits ? [source] : []))
            #expect(try here.bundle().manifest.entry(at: source)?.isMember == waits)
        }
    }

    // MARK: - What isn't

    /// The bundle still names what this device sent or took before its own
    /// last write, which it couldn't name.
    @Test(arguments: [false, true]) func aCopyThisDeviceHadIsNotWaitedFor(taken: Bool) async throws {
        let world = try World()
        defer { world.remove() }
        let here = try await world.withAnUnnamedWrite(taken: taken)
        for text in ["five four one two", "five four one six two"] {
            here.edit(text)
            here.store.refusesTheBundle = true
            await #expect(throws: (any Error).self) { try await here.pass(at: Self.start) }
            #expect(here.inFolder() == text)
            here.store.refusesTheBundle = false
        }
        here.edit("one seven")
        let outcome = try await here.pass(at: Self.start + 1)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.failures.isEmpty)
        #expect(here.inFolder() == "one seven")
        #expect(try here.named() == Self.revision("one seven"))
    }

    /// An older copy put back is taken in, which moves the record off the
    /// named one. A later pass still knows that it was here.
    @Test func aCopyHadBeforeAnOlderOneWasTakenIsNotWaitedFor() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try await world.withAnUnnamedWrite(taken: false)
        here.put("one")
        _ = try await here.pass(at: Self.start)
        try #require(here.held() == "one")
        try #require(here.records.record(Self.notes, in: here.source)?.has(here.named()!) == false)
        here.edit("one seven")
        let outcome = try await here.pass(at: Self.start + 1)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        _ = try await here.pass(at: Self.start + 2)
        #expect(here.waits == nil)
    }

    /// Another device named what this one sent and couldn't, and this one's
    /// next send goes over the last thing that says so.
    @Test func aCopySentAndNamedElsewhereIsNotWaitedFor() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.device()
        func sendUnnamed(_ text: String) async throws {
            here.edit(text)
            here.store.refusesTheBundle = true
            await #expect(throws: (any Error).self) { try await here.pass(at: Self.start) }
            here.store.refusesTheBundle = false
            try #require(here.inFolder() == text)
        }
        _ = try await here.pass(at: Self.start - 1)
        try await sendUnnamed("one two")
        try await here.name(Self.notes, Self.revision("one two"))
        try await sendUnnamed("one three two")
        here.edit("four one three two")
        let outcome = try await here.pass(at: Self.start + 1)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        _ = try await here.pass(at: Self.start + 2)
        #expect(here.waits == nil)
    }

    /// The named copy came, and the one here goes over it whole, as a module
    /// picked here since does. No record says it was ever had.
    @Test func aSendOverTheNamedCopyItselfIsNotWaitedFor() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        here.bring(from: there)
        let outcome = try await here.pass(at: Self.start + 1, preferringOwn: true)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        #expect(here.inFolder() == "mine one")
    }

    /// A server has what its bundle names, and a wrapper that isn't a folder
    /// kept by iCloud stands for one.
    @Test func aServerIsNotWaitedFor() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.isVersioned = false
        let outcome = try await here.pass(at: Self.start)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        #expect(here.waits == nil)
    }

    /// Named by a device that reaches the same folder through a server: no
    /// copy here could ever show that revision.
    @Test(arguments: ["\"5f3a-1\"", "W/\"12\"", "\"" + String(repeating: "Z", count: 64) + "\""])
    func aServersOwnRevisionIsNotWaitedFor(revision: String) async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        try await here.name(Self.notes, revision)
        let outcome = try await here.pass(at: Self.start)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
    }

    /// A picture's bytes never change at its path.
    @Test func aPictureIsNotWaitedFor() async throws {
        let world = try World()
        defer { world.remove() }
        let here = try world.device()
        let picture = "WritingMedia/writing/w/sun.png"
        try await here.name(picture, Self.revision("sun"))
        here.edit("sun", at: picture)
        let outcome = try await here.pass(at: Self.start)
        #expect(outcome.awaitingNamedCopy.isEmpty)
        #expect(here.inFolder(picture) == "sun")
    }

    // MARK: - The wait

    /// It ends by this device's clock, and a copy that never came is then
    /// named no more. The first pass to find the day gone holds it too.
    @Test func aWaitEndsAfterADay() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        let overdue = Self.start + Self.day
        for (time, noted) in [(Self.start, nil), (overdue - 1, nil), (overdue, overdue), (overdue + Self.grace - 1, overdue)] as [(Int64, Int64?)] {
            #expect(try await here.pass(at: time).awaitingNamedCopy == [Self.notes: Self.start])
            #expect(here.waits?[Self.notes]?.overdueSince == noted)
        }
        let outcome = try await here.pass(at: overdue + Self.grace)
        #expect(outcome.awaitingNamedCopy.isEmpty && outcome.uploaded == [Self.notes])
        // The older copy it read is no longer there, nor another named.
        #expect(!outcome.owesAnotherPass)
        #expect(try here.named() == here.inFolder().map(Self.revision))
        _ = try await here.pass(at: overdue + Self.grace + 1)
        #expect(here.waits == nil)
    }

    /// Lamp closed for the whole day, and iCloud with it: the file comes once
    /// Lamp is open again.
    @Test func aCopyThatComesOnceLampIsOpenAgainIsMerged() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        let opened = Self.start + 26 * Self.hour
        #expect(try await here.pass(at: opened).awaitingNamedCopy == [Self.notes: Self.start])
        here.bring(from: there)
        #expect(try await here.pass(at: opened + Self.grace).uploaded == [Self.notes])
        #expect(here.inFolder() == "mine one theirs")
    }

    /// Opened for under two minutes at a time, a fresh launch each. The time
    /// it was noted overdue is the first's, so the file goes at last.
    @Test func aPhoneOpenedBrieflyEachDaySends() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        let overdue = Self.start + 26 * Self.hour
        for time in [Self.start, overdue, overdue + 60_000, overdue + Self.grace - 1] {
            try here.relaunch()
            #expect(try await here.pass(at: time).awaitingNamedCopy == [Self.notes: Self.start])
        }
        try here.relaunch()
        #expect(here.waits?[Self.notes]?.overdueSince == overdue)
        #expect(try await here.pass(at: overdue + Self.day).uploaded == [Self.notes])
    }

    /// The send that follows can fail, and the clock be set back before the
    /// next. The same copy isn't waited for twice.
    @Test func aWaitThatEndedDoesNotStartAgain() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        _ = try await here.pass(at: Self.start + Self.day)
        here.store.refusesWrites = true
        let refused = try await here.pass(at: Self.start + Self.day + Self.grace)
        try #require(refused.uploaded.isEmpty && refused.awaitingNamedCopy.isEmpty)
        here.store.refusesWrites = false
        #expect(try await here.pass(at: Self.start + 1).uploaded == [Self.notes])
    }

    /// Another copy named since is waited for from when it was.
    @Test func aNewerNameStartsAWaitOfItsOwn() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        there.edit("one theirs more")
        _ = try await there.pass(at: Self.start + 1)
        here.bringBundle(from: there)
        let later = Self.start + Self.day + 1
        #expect(try await here.pass(at: later).awaitingNamedCopy == [Self.notes: later])
        #expect(here.inFolder() == "one")
    }

    /// The clock is set back a day or a year. The wait doesn't end at once,
    /// and does end.
    @Test(arguments: [1, 365] as [Int64]) func aWaitDatedAheadEnds(days: Int64) async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        let ahead = Self.start + days * Self.day
        for time in [ahead, Self.start, Self.start + Self.grace - 1] {
            #expect(try await here.pass(at: time).awaitingNamedCopy == [Self.notes: ahead])
        }
        #expect(try await here.pass(at: Self.start + Self.grace).uploaded == [Self.notes])
    }

    /// Noted overdue by a clock since set back. It ends then, too.
    @Test func aWaitNotedAheadEnds() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        for time in [Self.start, Self.start + Self.day] { _ = try await here.pass(at: time) }
        try #require(here.waits?[Self.notes]?.overdueSince == Self.start + Self.day)
        #expect(try await here.pass(at: Self.start + Self.hour).uploaded == [Self.notes])
    }

    /// A pass that stops at the bundle keeps the time it began to wait.
    @Test func aPassThatThrowsKeepsTheWait() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.edit("other", at: "Notes/other.lamp")
        here.store.refusesTheBundle = true
        await #expect(throws: (any Error).self) { try await here.pass(at: Self.start) }
        here.store.refusesTheBundle = false
        try #require(here.waits?[Self.notes]?.since == Self.start)
        #expect(try await here.pass(at: Self.start + Self.hour).awaitingNamedCopy == [Self.notes: Self.start])
    }

    /// Nothing outlives the copy it waits for.
    @Test(arguments: Gone.allCases) func aWaitGoesWithItsCopy(_ gone: Gone) async throws {
        let world = try World()
        defer { world.remove() }
        let (here, there) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        try #require(here.waits?.count == 1)
        var deleting: [String: Int64] = [:]
        switch gone {
        case .deletedThere:
            there.edit(nil)
            _ = try await there.pass(at: Self.start + 1, deleting: [Self.notes: Self.start + 1])
            here.bringBundle(from: there)
        case .deletedHere:
            here.edit(nil)
            deleting = [Self.notes: Self.start + 2]
        case .anotherAccount:
            here.copyFolder(from: try world.device())
        case .arrivedUnedited:
            here.bring(from: there)
            here.edit("one")
        }
        let outcome = try await here.pass(at: Self.start + 2, deleting: deleting)
        #expect(outcome.awaitingNamedCopy.isEmpty)
        // The older file there isn't the one the deletion is of, and stays.
        if gone != .deletedHere { #expect(outcome.failures == []) }
        _ = try await here.pass(at: Self.start + 3)
        #expect(here.waits == nil)
    }

    enum Gone: CaseIterable { case deletedThere, deletedHere, arrivedUnedited, anotherAccount }

    /// The edit taken back: nothing is sent, and the wait is still the one
    /// that began, should there be something again.
    @Test func anEditTakenBackLeavesTheWaitAsItWas() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        here.edit("one")
        #expect(try await here.pass(at: Self.start + 1).awaitingNamedCopy.isEmpty)
        here.edit("mine one")
        #expect(try await here.pass(at: Self.start + 2).awaitingNamedCopy == [Self.notes: Self.start])
    }

    /// Each folder's waits are its own.
    @Test func anotherFolderStartsAfresh() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        _ = try await here.pass(at: Self.start)
        let first = here.source
        here.source = "folder:another"
        let later = Self.start + Self.day * 2
        #expect(try await here.pass(at: later).awaitingNamedCopy == [Self.notes: later])
        #expect(here.records.sources[first]?.namedCopies?[Self.notes]?.since == Self.start)
    }

    /// Each sent a copy and edited on, and has the bundle that names the
    /// other's, without the file. Both waits end. Once the files cross too,
    /// both have all of it, with no edit more.
    @Test func twoDevicesWaitingForEachOtherBothGoOn() async throws {
        let world = try World()
        defer { world.remove() }
        let first = try world.device(), second = try world.device()
        first.edit("one")
        _ = try await first.pass(at: Self.start)
        second.copyFolder(from: first)
        for time in 1...2 as ClosedRange<Int64> { _ = try await second.pass(at: Self.start + time) }
        first.copyFolder(from: second)
        for (device, sent) in [(first, "a one"), (second, "b one")] {
            device.library.mergesInstalls = true
            device.edit(sent)
            #expect(try await device.pass(at: Self.start + 10).uploaded == [Self.notes])
        }
        let before = try world.device()
        before.copyFolder(from: first)
        first.bringBundle(from: second)
        second.bringBundle(from: before)
        try #require(try first.named() == second.inFolder().map(Self.revision))
        try #require(try second.named() == first.inFolder().map(Self.revision))

        first.edit("a one x")
        second.edit("b one y")
        let began = Self.start + 20
        for device in [first, second] {
            for time in [began, began + Self.day] {
                #expect(try await device.pass(at: time).awaitingNamedCopy == [Self.notes: began])
            }
            #expect(try await device.pass(at: began + Self.day + Self.grace).uploaded == [Self.notes])
        }

        let later = Self.start + 2 * Self.day
        second.copyFolder(from: first)
        for time in later...(later + 1) { _ = try await second.pass(at: time) }
        first.copyFolder(from: second)
        for time in (later + 2)...(later + 3) { _ = try await first.pass(at: time) }
        for device in [first, second] {
            #expect(device.held() == "a b one x y" && device.inFolder() == "a b one x y")
            #expect(try device.named() == Self.revision("a b one x y") && device.waits == nil)
        }
    }

    /// Withholding asks the folder nothing, and is no reason to wait for it:
    /// the calls are those of a pass whose wait is over, less the send. Of the
    /// file itself that is the one read its merge needs.
    @Test func aWaitingPassAsksNothingMore() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.store.calls = []
        _ = try await here.pass(at: Self.start)
        let waiting = here.store.calls
        #expect(waiting.filter { $0.hasSuffix(Self.notes) } == ["read \(Self.notes)"])
        here.records.sources[here.source]?.namedCopies?[Self.notes]?.since = nil
        here.store.calls = []
        _ = try await here.pass(at: Self.start + 1)
        let sending = here.store.calls
        #expect(sending.contains("write \(Self.notes)") && !waiting.contains("write \(Self.notes)"))
        var left = sending
        for call in waiting { if let index = left.firstIndex(of: call) { left.remove(at: index) } else { Issue.record("asked \(call)") } }
    }

    /// Nothing is asked about a file that isn't to go.
    @Test func theLibraryIsNotAskedOfAFileThatWaits() async throws {
        let world = try World()
        defer { world.remove() }
        let (here, _) = try await world.withALateCopy()
        here.library.asked = []
        _ = try await here.pass(at: Self.start)
        #expect(here.library.asked.isEmpty)
        here.edit("other", at: "Notes/other.lamp")
        #expect(try await here.pass(at: Self.start + 1).uploaded == ["Notes/other.lamp"])
        #expect(here.library.asked == [["Notes/other.lamp"]])
    }

    /// Kept in the records file, which a Lamp without waits reads as before.
    @Test func theRecordsKeepAWait() async throws {
        var records = LampSyncFileRecords()
        records.recordUpload(Self.notes, in: "s", digest: "d", revision: nil)
        let before = try JSONEncoder().encode(records)
        #expect(!String(decoding: before, as: UTF8.self).contains("namedCopies") && !String(decoding: before, as: UTF8.self).contains("copiesHad"))
        #expect(try JSONDecoder().decode(LampSyncFileRecords.self, from: before) == records)
        records.sources["s"]?.namedCopies = [
            Self.notes: .init(revision: Self.revision("b"), since: 5, overdueSince: 6), "Notes/had.lamp": .init(revision: "\"c\"", since: nil)
        ]
        records.sources["s"]?.copiesHad = [Self.notes: [Self.revision("a")]]
        let after = try JSONEncoder().encode(records)
        #expect(try JSONDecoder().decode(LampSyncFileRecords.self, from: after) == records)
        #expect(records.formatVersion == 1)
    }

    // MARK: - Two devices

    private static func digest(_ text: String) -> String { LampSyncContentRevision.digest(for: Data(text.utf8)) }
    private static func revision(_ text: String) -> String { LampSyncDirectoryStore.revision(forDigest: digest(text)) }

    private struct World {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-named-copy-\(UUID().uuidString)", isDirectory: true)

        init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        func remove() { try? FileManager.default.removeItem(at: root) }
        func device() throws -> Device { try Device(root: root.appendingPathComponent(UUID().uuidString, isDirectory: true)) }

        /// Two devices that agreed on "one". The other has sent "one theirs"
        /// since, this one has "mine one", and only the bundle has come.
        func withALateCopy() async throws -> (here: Device, there: Device) {
            let there = try device(), here = try device()
            let before = LampSyncNamedCopyWaitTests.start - 1_000
            there.edit("one")
            _ = try await there.pass(at: before)
            here.copyFolder(from: there)
            for time in 1...2 as ClosedRange<Int64> { _ = try await here.pass(at: before + time) }
            there.copyFolder(from: here)
            there.edit("one theirs")
            _ = try await there.pass(at: before + 3)
            here.bringBundle(from: there)
            here.edit("mine one")
            try #require(here.inFolder() == "one")
            try #require(try here.named() == LampSyncNamedCopyWaitTests.revision("one theirs"))
            return (here, there)
        }

        /// A device that agreed on "one two", sent or `taken`, and has sent
        /// "four one two" since, which the bundle doesn't say.
        func withAnUnnamedWrite(taken: Bool) async throws -> Device {
            let there = try device(), here = try device()
            let before = LampSyncNamedCopyWaitTests.start - 1_000
            (taken ? there : here).edit("one two")
            _ = try await (taken ? there : here).pass(at: before)
            if taken { here.copyFolder(from: there) }
            for time in 1...2 as ClosedRange<Int64> { _ = try await here.pass(at: before + time) }
            here.edit("four one two")
            here.store.refusesTheBundle = true
            await #expect(throws: (any Error).self) { try await here.pass(at: before + 3) }
            here.store.refusesTheBundle = false
            try #require(here.inFolder() == "four one two")
            try #require(try here.named() == LampSyncNamedCopyWaitTests.revision("one two"))
            return here
        }
    }

    private final class Device {
        let folder: URL
        let library: Library
        let store: Store
        var source: String
        var isVersioned = true
        var records = LampSyncFileRecords()
        var waits: [String: LampSyncFileRecords.NamedCopy]? { records.sources[source]?.namedCopies }

        init(root: URL) throws {
            folder = root.appendingPathComponent("Folder", isDirectory: true)
            library = Library(root: root.appendingPathComponent("Library", isDirectory: true))
            for url in [folder, library.root] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            store = Store(folder: LampSyncDirectoryStore(root: folder))
            source = LampSyncFileRecords.folderSource(folder)
        }

        func held(_ path: String = notes) -> String? { library.files[path] }
        func edit(_ text: String?, at path: String = notes) { library.files[path] = text }
        func inFolder(_ path: String = notes) -> String? { Self.text(folder.appendingPathComponent(path)) }
        func put(_ text: String, at path: String = notes) { Self.place(Data(text.utf8), at: folder.appendingPathComponent(path)) }
        func take(_ path: String = notes) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(path)) }
        func bundle() throws -> LampSyncSettingsBundle {
            try .decode(Data(contentsOf: folder.appendingPathComponent(LampSyncFolderLayout.bundlePath)))
        }
        func named(_ path: String = notes) throws -> String? { try bundle().manifest.entry(at: path)?.revision }

        func bring(_ path: String = notes, from other: Device) {
            guard let data = try? Data(contentsOf: other.folder.appendingPathComponent(path)) else { return }
            Self.place(data, at: folder.appendingPathComponent(path))
        }
        func bringBundle(from other: Device) { bring(LampSyncFolderLayout.bundlePath, from: other) }
        func copyFolder(from other: Device) {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.copyItem(at: other.folder, to: folder)
        }

        /// The next launch has only what the last one saved.
        func relaunch() throws {
            try records.save(toLibraryAt: library.root)
            records = try #require(try LampSyncFileRecords.readIfPresent(fromLibraryAt: library.root))
        }

        /// As another device's bundle would.
        func name(_ path: String, _ revision: String, at time: Int64 = start - 1) async throws {
            _ = try await LampSyncSettingsStore.update(in: LampSyncDirectoryStore(root: folder)) { bundle in
                bundle.manifest = try bundle.manifest.recordingWrite(path, revision: revision, replacing: nil, at: time)
            }
        }

        func pass(at time: Int64, deleting: [String: Int64] = [:], preferringOwn: Bool = false) async throws -> LampSyncBundlePass.Outcome {
            var gathered = LampSyncBundlePass.Gathered()
            gathered.local = try library.files.keys.sorted().map { path in
                LampSyncLocalFile(
                    path: path, kind: try #require(LampSyncFolderLayout.kind(of: path)), url: try library.url(path),
                    digest: digest(library.files[path] ?? "")
                )
            }
            gathered.deletedLocally = deleting
            if preferringOwn { gathered.preferredOver = [LampExactID(notes): try #require(try named())] }
            // As the apps ask after workspace files, which no listing reaches.
            for path in (try? bundle().manifest.members.map(\.path)) ?? [] where LampSyncFolderLayout.kind(of: path) == .workspaceFile {
                gathered.extraListing[path] = inFolder(path).map(revision)
            }
            return try await LampSyncBundlePass(
                store: isVersioned ? store : Plain(store: store), library: library, source: source, now: { time }
            ).run(gathering: { gathered }, records: &records, patience: .immediate)
        }

        private static func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
        private static func place(_ data: Data, at url: URL) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }

    /// Keeps each file's text, and merges two by their words.
    private final class Library: LampSyncPassLibrary {
        let root: URL
        var files: [String: String] = [:]
        var asked: [Set<String>] = []
        var installs = 0
        /// As the personal notes do. Otherwise what comes is put over it.
        var mergesInstalls = false
        /// As they do too: what an install kept of its own goes back up.
        var keepsExports = false
        private var exports: [String: LampSyncKeptExport] = [:]

        init(root: URL) { self.root = root }

        func url(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path.replacingOccurrences(of: "/", with: "_"))
            try Data((files[path] ?? "").utf8).write(to: url)
            return url
        }
        func heldBack(from publishing: Set<String>) async throws -> Set<String> {
            asked.append(publishing)
            return []
        }
        func install(_ path: String, from url: URL) async throws -> String? {
            installs += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            if mergesInstalls { _ = try await reconcile([path: url]) } else { files[path] = text }
            if keepsExports, let held = files[path], held != text {
                let offers = held.split(separator: " ").map { (String($0), "1") }
                exports[path] = .init(file: try self.url(path), offers: .init(uniqueKeysWithValues: offers), alwaysNew: false)
            }
            return nil
        }
        func keptOverInstall(_ path: String) async throws -> LampSyncKeptExport? { exports.removeValue(forKey: path) }
        func reconcile(_ downloaded: [String: URL]) async throws -> [String: URL] {
            try downloaded.reduce(into: [:]) { merged, file in
                let words = try [files[file.key] ?? "", String(contentsOf: file.value, encoding: .utf8)].flatMap { $0.split(separator: " ") }
                files[file.key] = Set(words).sorted().joined(separator: " ")
                merged[file.key] = try url(file.key)
            }
        }
        func deleteLocally(_ path: String) async throws { files[path] = nil }
    }

    /// A server over the same folder: every call goes through, and it keeps
    /// no versions.
    private struct Plain: LampSyncRemoteStore {
        let store: Store
        func list(directory: String) async throws -> [LampSyncRemoteEntry]? { try await store.list(directory: directory) }
        func read(path: String) async throws -> LampSyncRemoteFile? { try await store.read(path: path) }
        func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? { try await store.read(path: path, into: url) }
        func revision(path: String) async throws -> String? { try await store.revision(path: path) }
        func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await store.write(data, to: path, condition: condition)
        }
        func write(fileAt source: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            try await store.write(fileAt: source, to: path, condition: condition)
        }
        func delete(path: String, condition: LampSyncWriteCondition) async throws { try await store.delete(path: path, condition: condition) }
    }

    /// The folder, with its calls noted.
    private final class Store: LampSyncVersionedStore {
        struct Refused: Error {}
        let folder: LampSyncDirectoryStore
        var calls: [String] = []
        var refusesWrites = false, refusesTheBundle = false
        /// Listed, and gone when next read.
        var vanishing: Set<String> = []
        var unreadable: Set<String> = []

        init(folder: LampSyncDirectoryStore) { self.folder = folder }

        func list(directory: String) async throws -> [LampSyncRemoteEntry]? {
            calls.append("list \(directory)")
            return try await folder.list(directory: directory)
        }
        func read(path: String) async throws -> LampSyncRemoteFile? {
            calls.append("read \(path)")
            return try await folder.read(path: path)
        }
        func read(path: String, into url: URL) async throws -> LampSyncDownloadedFile? {
            calls.append("read \(path)")
            if vanishing.remove(path) != nil { return nil }
            if unreadable.contains(path) { throw Refused() }
            return try await folder.read(path: path, into: url)
        }
        func revision(path: String) async throws -> String? {
            calls.append("revision \(path)")
            return try await folder.revision(path: path)
        }
        func write(_ data: Data, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            calls.append("write \(path)")
            if path == LampSyncFolderLayout.bundlePath ? refusesTheBundle : refusesWrites { throw Refused() }
            return try await folder.write(data, to: path, condition: condition)
        }
        func write(fileAt source: URL, to path: String, condition: LampSyncWriteCondition) async throws -> String? {
            calls.append("write \(path)")
            if refusesWrites { throw Refused() }
            return try await folder.write(fileAt: source, to: path, condition: condition)
        }
        func delete(path: String, condition: LampSyncWriteCondition) async throws {
            calls.append("delete \(path)")
            try await folder.delete(path: path, condition: condition)
        }
        func readWithVersions(
            path: String, into url: URL
        ) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile]) {
            calls.append("read \(path)")
            return try await folder.readWithVersions(path: path, into: url)
        }
        func resolveVersions(
            of path: String, writing data: Data, ifRevision revision: String, resolving versions: Set<String>
        ) async throws -> String {
            try await folder.resolveVersions(of: path, writing: data, ifRevision: revision, resolving: versions)
        }
        func resolveVersions(of path: String, keeping revision: String, resolving versions: Set<String>) async throws {
            calls.append("resolve \(path)")
            try await folder.resolveVersions(of: path, keeping: revision, resolving: versions)
        }
        func hasVersions(path: String) async throws -> Bool { try await folder.hasVersions(path: path) }
    }
}
