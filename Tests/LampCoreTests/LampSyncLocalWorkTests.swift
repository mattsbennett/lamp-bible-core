import Foundation
import LampModuleKit
import LampTestSupport
import Testing
@testable import LampCore

/// Noticing work a library has to publish that no ledger records.
///
/// `personalChangeStamp()` covers the study content — a note, a writing, a
/// highlight, a tick — because every one of those writes a ledger. A module
/// installed or removed, a deck saved, a review mark cleared: none of them
/// writes anything but the file itself, so none of them used to start a
/// pass, and they waited on the Mac until somebody pressed Sync. The user
/// deleted a plan on the Mac and had to sync by hand, twice, before looking
/// for it on the phone.
///
/// The Mac's own half, its workspaces and skills, is tested in the Mac's
/// `LampSyncLocalWorkTests`, with the check that every kind of synced file
/// is read from somewhere.
///
/// Every test here stamps the whole library with one old date first, so a
/// change is a change rather than two writes landing in the same millisecond.
struct LampSyncLocalWorkTests {
    private let old = Date(timeIntervalSince1970: 1_600_000_000)
    private let newer = Date(timeIntervalSince1970: 1_700_000_000)
    private var fileManager: FileManager { .default }

    /// A library with one of everything this looks at.
    private func makeLibrary() throws -> URL {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-local-work-\(UUID().uuidString)", isDirectory: true)
        for file in [
            "Modules/mcheyne.lamp",
            "Databases/mcheyne.sqlite",
            "Presentations/sunday.lampdeck",
            "Presentations/Assets/picture.png",
            "Media/Commentaries/esvsb/map-01.png",
            "Media/Dictionaries/esvsb/map-01.png",
            "WritingReview/advent.json",
            "Indexes/StrongsIndex.sqlite",
            "Bundled/bundled_modules.db.zlib",
        ] {
            try write("{}", to: root.appendingPathComponent(file))
        }
        try stamp(root, to: old)
        return root
    }

    private func write(_ contents: String, to url: URL) throws {
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Every file and folder given one date, so nothing differs by accident.
    private func stamp(_ root: URL, to date: Date) throws {
        var urls = [root]
        if let walker = fileManager.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in walker { urls.append(url) }
        }
        // Deepest first: setting a date on a file touches its folder.
        for url in urls.sorted(by: { $0.pathComponents.count > $1.pathComponents.count }) {
            try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
    }

    private func marks(_ root: URL) -> [String: Int64] {
        LampSyncLocalWork.marks(inLibraryAt: root, fileManager: fileManager)
    }

    // MARK: - Modules

    /// The user's own report: a plan deleted here, and nothing to say so.
    @Test func removingAModuleIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try fileManager.removeItem(at: library.appendingPathComponent("Modules/mcheyne.lamp"))
        try fileManager.removeItem(at: library.appendingPathComponent("Databases/mcheyne.sqlite"))

        #expect(marks(library) != before)
    }

    /// Recording the removal is a change in its own right, so a removal is
    /// noticed even where the module files were already gone.
    @Test func recordingARemovalIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try LampSyncRemovedModules.record(
            LampInstalledModule(id: "plan-abc", kind: .plan, name: "The Gospels"),
            inLibraryAt: library
        )

        let after = marks(library)
        #expect(after != before)
        #expect(after[LampSyncRemovedModules.filename] != nil)
    }

    @Test func installingAModuleIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try write("{}", to: library.appendingPathComponent("Modules/plan-abc.lamp"))
        try write("{}", to: library.appendingPathComponent("Databases/plan-abc.sqlite"))

        #expect(marks(library) != before)
    }

    /// A folder whose membership is the change is read by its own date, so a
    /// library of hundreds of modules costs one stat rather than hundreds.
    @Test func theModuleFoldersAreNotListedFileByFile() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }

        let marks = marks(library)

        #expect(marks["Modules"] != nil)
        #expect(marks["Databases"] != nil)
        #expect(marks["Modules/mcheyne.lamp"] == nil)
    }

    /// A pass that keeps a version beside a deck leaves nothing to send.
    @Test func aKeptVersionOfADeckIsNoWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let deck = LampPresentationDeckStore(rootURL: library).deckFileURL(for: "sunday")
        try write("{}", to: deck)
        let before = marks(library)
        for number in 1...2 { try write("{}", to: LampPresentationDeckStore.keptVersion(number, besideDeckAt: deck)) }
        #expect(marks(library) == before)
        try fileManager.removeItem(at: deck)
        #expect(marks(library) != before)
    }

    // MARK: - Media added by hand

    /// A picture put in a module's folder by hand is recorded nowhere
    /// else, and this Mac is the one that publishes it first.
    @Test(arguments: ["Dictionaries", "Commentaries"])
    func aPictureAddedToAModuleFolderIsWorkToPublish(_ folder: String) throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try write("a map", to: library.appendingPathComponent("Media/\(folder)/esvsb/map-02.png"))

        let after = marks(library)
        #expect(after != before)
        #expect(after["Media/\(folder)/esvsb"] != before["Media/\(folder)/esvsb"])
    }

    /// And a module's first picture, which makes its folder.
    @Test(arguments: ["Dictionaries", "Commentaries"])
    func aNewMediaFolderIsWorkToPublish(_ folder: String) throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try write("a chart", to: library.appendingPathComponent("Media/\(folder)/nic-romans/chart.png"))

        let after = marks(library)
        #expect(after != before)
        #expect(after["Media/\(folder)/nic-romans"] != nil)
        #expect(after["Media/\(folder)"] != before["Media/\(folder)"])
        // By folder: the pictures themselves are not listed one by one.
        #expect(after["Media/\(folder)/nic-romans/chart.png"] == nil)
    }

    // MARK: - Decks

    @Test func savingADeckAgainIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        let deck = library.appendingPathComponent("Presentations/sunday.lampdeck")
        try write("{\"slides\":[]}", to: deck)
        try fileManager.setAttributes([.modificationDate: newer], ofItemAtPath: deck.path)

        #expect(marks(library) != before)
    }

    /// A deleted deck leaves no file to report it, so the folder's own date is
    /// read too — the deletion is the only thing that moved.
    @Test func deletingADeckIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try fileManager.removeItem(at: library.appendingPathComponent("Presentations/sunday.lampdeck"))

        #expect(marks(library) != before)
    }

    @Test func addingADecksPictureIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try write("png", to: library.appendingPathComponent("Presentations/Assets/second.png"))

        #expect(marks(library) != before)
    }

    /// Deleting a deck, as `deleteSelectedDeck` does it: the deletion is
    /// recorded for the other devices, and the deck's own file goes. The file
    /// going is what is read here — see `therecordOfDeletedDecksIsNotWork`
    /// for why the record itself cannot be.
    @Test func deletingADeckThroughItsOwnPathIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: library)
        try fileManager.removeItem(at: library.appendingPathComponent("Presentations/sunday.lampdeck"))

        #expect(marks(library) != before)
    }

    /// Only the record of the mirror named counts, and only for a client
    /// that names one.
    @Test func aMirrorsDeletionRecordIsLocalWork() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let mirror = try makeLibrary()
        defer { try? fileManager.removeItem(at: mirror) }
        func mirrored(_ source: String) -> [String: Int64] {
            LampSyncLocalWork.marks(
                inLibraryAt: library, includingWorkspaceFiles: false, mirroredDecks: (mirror, source)
            )
        }
        var deck = LampPresentationDeck.starter(title: "Psalm 23")
        deck.id = "sunday"
        try LampPresentationDeckStore(rootURL: mirror).save(deck)
        let plain = marks(library), before = mirrored("server"), other = mirrored("another")
        try #require(try LampPresentationDeckSync.deleteDeck("sunday", in: mirror, mirroring: "server", at: .distantFuture))
        #expect(mirrored("server") != before)
        #expect(mirrored("another") == other)
        #expect(marks(library) == plain)
    }

    /// The ledger of deleted decks is not read, because a pass writes it:
    /// applying another device's copy saves it here. Counting it would leave
    /// work behind for the next pass to find, and this Mac would sync every
    /// six seconds for as long as it was open — and one deck deleted on any
    /// device was all it would have taken.
    @Test func therecordOfDeletedDecksIsNotWork() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: library)
        let before = marks(library)

        // As a pass would: the same record written again, a moment later.
        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: library)
        let ledger = library
            .appendingPathComponent("Presentations")
            .appendingPathComponent(LampPresentationDeckSync.deletionsFilename)
        try fileManager.setAttributes([.modificationDate: newer], ofItemAtPath: ledger.path)

        #expect(marks(library) == before)
        #expect(marks(library).keys.contains { $0.hasSuffix(LampPresentationDeckSync.deletionsFilename) } == false)
    }

    // MARK: - Review marks

    /// A cleared or a marked turn writes only the writing's review file.
    @Test func aWritingsReviewMarksChangingIsWorkToPublish() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        let review = library.appendingPathComponent("WritingReview/advent.json")
        try write("{\"marks\":[]}", to: review)
        try fileManager.setAttributes([.modificationDate: newer], ofItemAtPath: review.path)

        let after = marks(library)
        #expect(after != before)
        #expect(after["WritingReview/advent.json"] != before["WritingReview/advent.json"])
    }

    // MARK: - A client's own folders

    /// `fileMarks(under:from:)`, which a client reads its own folders with:
    /// every file under the tree, hidden ones too, keyed by its path in the
    /// library, and nothing through a link. Not part of the library's own
    /// answer.
    @Test func aClientsOwnTreeIsReadFileByFile() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let tree = library.appendingPathComponent("Own", isDirectory: true)
        try write("a", to: tree.appendingPathComponent("one.md"))
        try write("b", to: tree.appendingPathComponent("deeper/.hidden/two.json"))
        let outside = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-outside-\(UUID().uuidString)", isDirectory: true)
        try write("c", to: outside.appendingPathComponent("three.md"))
        defer { try? fileManager.removeItem(at: outside) }
        try fileManager.createSymbolicLink(at: tree.appendingPathComponent("linked"), withDestinationURL: outside)

        let own = LampSyncLocalWork.fileMarks(under: tree, from: library, fileManager: fileManager)

        #expect(Set(own.keys) == ["Own/one.md", "Own/deeper/.hidden/two.json"])
        #expect(marks(library)["Own/one.md"] == nil, "a client's folder is not the library's")
        #expect(LampSyncLocalWork.mark(of: tree.appendingPathComponent("one.md")) == own["Own/one.md"])
        #expect(LampSyncLocalWork.mark(of: tree.appendingPathComponent("absent.md")) == nil)
    }

    /// A tree reached through a link has no marks, whether the link is the
    /// tree itself or a folder on the way to it: what it points at is not
    /// this library's, and its changes are no work to publish.
    @Test func aTreeReachedThroughALinkHasNoMarks() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let outside = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-outside-\(UUID().uuidString)", isDirectory: true)
        try write("c", to: outside.appendingPathComponent("deeper/three.md"))
        defer { try? fileManager.removeItem(at: outside) }
        let linked = library.appendingPathComponent("Linked", isDirectory: true)
        try fileManager.createSymbolicLink(at: linked, withDestinationURL: outside)

        #expect(!LampSyncLocalWork.isReachedWithoutALink(linked, from: library, fileManager: fileManager))
        #expect(!LampSyncLocalWork.isReachedWithoutALink(
            linked.appendingPathComponent("deeper", isDirectory: true), from: library, fileManager: fileManager
        ))
        #expect(LampSyncLocalWork.isReachedWithoutALink(
            library.appendingPathComponent("Presentations", isDirectory: true), from: library, fileManager: fileManager
        ))
        #expect(LampSyncLocalWork.fileMarks(under: linked, from: library, fileManager: fileManager).isEmpty)
        #expect(LampSyncLocalWork.fileMarks(
            under: linked.appendingPathComponent("deeper", isDirectory: true), from: library, fileManager: fileManager
        ).isEmpty)
    }

    /// Two names a Swift string takes for one, `café` composed and
    /// decomposed, which a volume telling them apart holds as two files:
    /// two keys, so each file's mark is its own and the two swapping names
    /// moves the marks. A name in ASCII is its own key.
    @Test func twoSpellingsOfOneNameAreTwoKeys() throws {
        let composed = try #require(LampSyncLocalWork.key(
            ofPath: "/library/Presentations/caf\u{E9}.lampdeck", inside: "/library"
        ))
        let decomposed = try #require(LampSyncLocalWork.key(
            ofPath: "/library/Presentations/cafe\u{301}.lampdeck", inside: "/library"
        ))

        #expect(composed != decomposed)
        var before: [String: Int64] = [:], swapped: [String: Int64] = [:]
        before[composed] = 1; before[decomposed] = 2
        swapped[composed] = 2; swapped[decomposed] = 1
        #expect(before != swapped, "the two swapping names moved nothing")
        #expect(LampSyncLocalWork.key(ofPath: "/library/Presentations/sunday.lampdeck", inside: "/library")
                == "Presentations/sunday.lampdeck")
    }

    /// A folder beside the library whose name is the library's in another
    /// spelling is not inside it.
    @Test func aSiblingSpelledLikeTheLibraryIsNotInIt() {
        #expect(LampSyncLocalWork.key(ofPath: "/libraries/cafe\u{301}/Own/one.md", inside: "/libraries/caf\u{E9}") == nil)
        #expect(LampSyncLocalWork.key(ofPath: "/libraries/caf\u{E9}/Own/one.md", inside: "/libraries/caf\u{E9}") != nil)
    }

    // MARK: - A pass leaves no work behind

    /// The property that makes the six-second check safe, and the one the
    /// record of deleted decks broke: a pass that takes nothing new in must
    /// leave a client's answer exactly as it found it. Otherwise the next
    /// tick finds work, starts a pass, which leaves work again, and the Mac
    /// syncs every six seconds for as long as it is open.
    ///
    /// Composed on purpose, over all three parts of the answer at once. The
    /// parts were each tested on their own and the deck ledger still got
    /// through: `applyDeletions` rewrote a file whose content had not moved,
    /// which no test of `marks` alone and no test of `applyDeletions` alone
    /// could see. Three parts means three ways to leave work behind — a file
    /// rewritten, a ledger row touched, a preference written back — and only
    /// the first of them had been looked at.
    ///
    /// The bundle applied is this Mac's *own* contribution, which is the
    /// exact shape the bug had: another device's bundle carrying the deck
    /// deletions this Mac had already made.
    @Test func apassThatTakesNothingInLeavesNoWorkBehind() async throws {
        let root = try makeLibrary()
        defer { try? fileManager.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        // A deck already recorded as deleted, so the ledger carried is not
        // empty: an empty one never rewrote the file, which is how this sat
        // unnoticed.
        try LampPresentationDeckSync.recordDeletion(of: "easter", in: root)
        // And a note already recorded as deleted, so the personal and plan
        // ledgers are not empty either. The bundle a pass applies has to
        // have something in every part, or the parts that are empty pass by
        // doing nothing.
        var personal = LampPersonalDeletionLedger()
        personal.recordDeletion(.note, "note-1", at: 1_600_000_000_000)
        try await library.mergePersonalDeletionLedger(personal)
        var progress = LampSyncPlanProgress()
        progress.recordSelection("mcheyne", at: 1_600_000_000_000)
        try await library.mergePlanProgressLedger(progress)
        // Asked on every tick, so the first call happens before the first
        // answer is recorded — and it is what creates the user database.
        _ = try await library.personalChangeStamp()
        try stamp(root, to: old)

        let before = try await work(library, root)
        var bundle = LampSyncSettingsBundle()
        try await LampSyncBundleLedgers.contribute(for: nil, from: library, to: &bundle)
        // Each branch of `apply` has something to do, so none of them passes
        // by being skipped.
        #expect(bundle.personalDeletions != nil)
        #expect(bundle.planProgress != nil)
        #expect(bundle.deckDeletions != nil)

        try await LampSyncBundleLedgers.apply(bundle, to: library, afterRemovingDecks: {})

        let after = try await work(library, root)
        #expect(after.files == before.files, "a pass rewrote a file it was watching")
        #expect(after.personal == before.personal, "a pass moved the ledgers' own stamp")
    }

    /// The same for the settings half, which travels separately and can
    /// leave work behind the same way: an applied plan that writes the
    /// values back, identical, moves the dictionary the check compares.
    @Test func apassThatTakesNoNewSettingsInLeavesNoWorkBehind() throws {
        let root = try makeLibrary()
        defer { try? fileManager.removeItem(at: root) }
        let temporary = TemporaryDefaults("LampSyncLocalWorkTests.")
        let defaults = temporary.defaults
        let suiteName = temporary.name
        defer { temporary.remove() }
        // One of each route: a shared preference, which travels in the
        // bundle's own ledger, and a Mac-only one, which travels in the
        // plist of `macSettings`. Setting only a shared key would leave the
        // plist half of this untested, and the plist half is the larger one.
        #expect(LampSharedPreferenceLedger.sharedKeys.contains("reader.fontSize"))
        #expect(!LampSharedPreferenceLedger.sharedKeys.contains("reader.lineSpacing"))
        defaults.set(18.0, forKey: "reader.fontSize")
        defaults.set(1.4, forKey: "reader.lineSpacing")

        let settings = LampSyncBundleSettings(
            defaults: defaults,
            libraryRoot: root,
            source: "webdav:https://dav.example.com/sync/",
            domainName: suiteName,
            fileManager: fileManager
        )
        var bundle = LampSyncSettingsBundle()
        try settings.contribute(try settings.plan(bundle), to: &bundle)
        #expect(bundle.macSettings != nil, "this Mac has settings to carry")

        let before = syncedSettings(defaults)
        let files = marks(root)
        _ = try settings.receive(bundle)

        #expect(LampPropertyListEquality.same(syncedSettings(defaults), before), "a pass wrote settings back unchanged")
        // And nothing was staged into the library on the way, which is the
        // other thing an unneeded write would leave behind.
        #expect(marks(root) == files)
    }

    /// The positive control the two above need. A bundle that really does
    /// carry something new leaves work behind, and must: that is how the
    /// deck the other device deleted reaches the server from here.
    @Test func apassThatTakesSomethingInDoesLeaveWorkBehind() async throws {
        let root = try makeLibrary()
        defer { try? fileManager.removeItem(at: root) }
        let library = LampLibrary(rootURL: root)
        // A real deck, encoded by the store: the deletion planner only acts
        // on decks it can decode, so a hand-written file would let this pass
        // by finding nothing at all.
        try LampPresentationDeckStore(rootURL: root).save(
            LampPresentationDeck(
                id: "sunday",
                title: "Sunday",
                slides: [LampPresentationSlide(
                    id: "sunday-1",
                    layout: .title,
                    blocks: [LampPresentationBlock(
                        id: "sunday-1-title", kind: .title, text: "Sunday"
                    )]
                )]
            )
        )
        _ = try await library.personalChangeStamp()
        try stamp(root, to: old)

        let before = try await work(library, root)
        // Another device deleted the deck this library still holds.
        var bundle = LampSyncSettingsBundle()
        var elsewhere = try LampPresentationDeckSync.deletions(in: root)
        elsewhere.record("sunday", at: Date(timeIntervalSince1970: 1_650_000_000))
        bundle.deckDeletions = try elsewhere.encoded()

        let applied = try await LampSyncBundleLedgers.apply(bundle, to: library, afterRemovingDecks: {})

        #expect(applied.decksRemoved == ["sunday"])
        let after = try await work(library, root)
        #expect(after.files != before.files, "the deck going is work this Mac has to publish")
    }

    /// The other half of a pass: not what it applies, but what it writes
    /// down afterwards.
    ///
    /// `apassThatTakesNothingInLeavesNoWorkBehind` covers the applying, and
    /// it did not cover this — which is where the loop that was actually
    /// running lived. The record of removed modules was rewritten after every
    /// pass with the bytes it already held, and its date is a mark, so the Mac
    /// saw work to publish every time it published. Suggested by the macos-7f
    /// session, on the grounds that two files have now had the same bug and
    /// each was found only once it fired.
    ///
    /// The paths handed to `forget` here are the *asks* — every path the plan
    /// tombstoned, including ones carried long ago — not the shorter list
    /// core now hands over. That is deliberate: the property has to hold
    /// however generous the caller is, since the generous caller is what this
    /// was.
    @Test func thebookkeepingAfterApassLeavesNoWorkBehind() throws {
        let root = try makeLibrary()
        defer { try? fileManager.removeItem(at: root) }
        // A library that has deleted a deck and removed a module, with the
        // removal already carried by an earlier pass — which is the ordinary
        // state of things, and the one the loop ran in.
        try LampPresentationDeckSync.recordDeletion(of: "sunday", in: root)
        try LampSyncRemovedModules.record(
            LampInstalledModule(id: "mcheyne", kind: .plan, name: "M'Cheyne"), inLibraryAt: root
        )
        try LampSyncRemovedModules.forget(["Plans/mcheyne.lamp"], inLibraryAt: root)
        try stamp(root, to: old)
        let before = marks(root)

        // What a settled pass writes into the library when it carried
        // nothing: its per-path records, and the removals the manifest now
        // holds.
        var records = LampSyncFileRecords()
        records.recordInstall("Plans/mcheyne.lamp", in: "s", revision: "\"r1\"")
        try records.save(toLibraryAt: root)
        try LampSyncRemovedModules.forget(
            [
                "Workspaces/Presentations/sunday.lampdeck",
                "Highlights/set-1.lamp",
                "Plans/mcheyne.lamp",
            ],
            inLibraryAt: root
        )

        #expect(marks(root) == before, "a pass's own bookkeeping left work behind")
    }

    /// The two halves of the answer a pass can move, read the way
    /// `LibrarySyncController` reads them.
    private func work(
        _ library: LampLibrary, _ root: URL
    ) async throws -> (personal: Int64, files: [String: Int64]) {
        (try await library.personalChangeStamp(), marks(root))
    }

    private func syncedSettings(_ defaults: UserDefaults) -> [String: Any] {
        var settings: [String: Any] = [:]
        for key in LampPortableSettingsCodec.syncedKeys {
            if let value = defaults.object(forKey: key) { settings[key] = value }
        }
        return settings
    }

    // MARK: - What is not work

    /// Indexes and the bundled modules are built here from what is already
    /// here, and travel nowhere.
    @Test func whatIsNeverPublishedIsNotWork() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let before = marks(library)

        let index = library.appendingPathComponent("Indexes/StrongsIndex.sqlite")
        try write("rebuilt", to: index)
        try fileManager.setAttributes([.modificationDate: newer], ofItemAtPath: index.path)
        try write("rebuilt", to: library.appendingPathComponent("Bundled/second.db.zlib"))
        // My writing's and My Notes' search indexes, the word lists of module
        // files, and what building those or extracting the bundle leaves for
        // a moment: all made again from what the library holds.
        for derived in [
            "Indexes/PersonalDevotionals.sqlite",
            "Indexes/PersonalNotes.sqlite",
            "Indexes/Words/mcheyne.sqlite",
            "Indexes/Words/.mcheyne.sqlite-\(UUID().uuidString)",
            "Bundled/.prepare.lock",
            "Bundled/.bundled_modules-\(UUID().uuidString).sqlite",
        ] {
            try write("rebuilt", to: library.appendingPathComponent(derived))
        }

        #expect(marks(library) == before)
    }

    @Test func thesameLibraryAsksTheSameQuestionTwice() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }

        #expect(marks(library) == marks(library))
    }

    /// A module that fails to install is no work to publish. Core unpacks
    /// and checks a module in a hidden folder of its own at the library's
    /// root (`LampLibrary.importStagingFolderName`), never in `Modules` or
    /// `Databases`, and removes its copy whether the install works or not.
    /// Were that folder, or the root it is made in, read here, a module on
    /// the server that kept failing to install would start a pass on every
    /// pass. Refused for the pictures it carries, a book and a commentary.
    @Test func amoduleThatFailsToInstallLeavesNoWorkBehind() async throws {
        let root = try makeLibrary()
        defer { try? fileManager.removeItem(at: root) }
        let fixtures = try LampModuleMediaImportTests.Fixture()
        defer { fixtures.remove() }
        // Each carries a picture its module does not name.
        let book = try fixtures.carrying(
            fixtures.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "book"),
            files: [("stray.png", LampModuleMediaImportTests.one)], named: "book-carrying"
        )
        let commentary = try fixtures.carrying(
            fixtures.compiled(Self.commentary, id: "R", in: "commentary"),
            files: [("stray.png", LampModuleMediaImportTests.one)], named: "commentary-carrying"
        )
        let library = LampLibrary(rootURL: root)
        let before = marks(root)

        for module in [book, commentary] {
            await #expect(throws: LampLibraryError.self) { try await library.installReporting(from: module) }
        }

        #expect(marks(root) == before)
        #expect(fileManager.fileExists(atPath: root.appendingPathComponent(".lamp-import-staging").path),
                "the install did stage, so the check above is of something")
    }

    /// A commentary module, compiled as a publisher's would be, whose one
    /// volume names one picture in its `media_json`.
    private static let commentary = Data(#"""
    {"meta":{"schemaVersion":"2.3","id":"R","type":"commentary","seriesAbbrev":"R","seriesFull":"A study of John","title":"John"},
     "book":"John","bookNumber":43,
     "media":[{"id":"m0","type":"image","filename":"one.png","mimeType":"image/png"}],
     "chapters":[{"chapter":1,"sections":[{"id":"prologue","title":"Prologue","sv":43001001,
       "blocks":[{"type":"image","mediaId":"m0"},{"type":"paragraph","content":{"text":"In the beginning."}}]}]}]}
    """#.utf8)

    /// A library that holds none of this answers with nothing rather than
    /// failing: sync may be switched on before anything has been put in it.
    @Test func anEmptyLibraryHasNoWork() throws {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-local-work-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        #expect(marks(root).isEmpty)
    }

    /// A link is skipped here as it is everywhere else: what it points at is
    /// not this library's to publish, and following one could walk out of the
    /// library altogether.
    @Test func alinkIsNotFollowed() throws {
        let library = try makeLibrary()
        defer { try? fileManager.removeItem(at: library) }
        let outside = fileManager.temporaryDirectory
            .appendingPathComponent("lamp-outside-\(UUID().uuidString)", isDirectory: true)
        try write("{}", to: outside.appendingPathComponent("elsewhere.lampdeck"))
        defer { try? fileManager.removeItem(at: outside) }

        try fileManager.createSymbolicLink(
            at: library.appendingPathComponent("Presentations/Linked"),
            withDestinationURL: outside
        )

        #expect(marks(library).keys.contains { $0.hasSuffix("elsewhere.lampdeck") } == false)
    }
}
