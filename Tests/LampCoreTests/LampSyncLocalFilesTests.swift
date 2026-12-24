import Foundation
@testable import LampCore
import LampModuleKit
import Testing

/// Gathering what a library holds, in the form the plan reads. The Mac's
/// workspaces are gathered and tested on the Mac, with the check that every
/// kind of synced file is gathered from somewhere.
struct LampSyncLocalFilesTests {
    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-local-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func module(
        id: String,
        kind: LampModuleKind,
        at url: URL
    ) -> LampInstalledModuleFile {
        LampInstalledModuleFile(
            module: LampInstalledModule(id: id, kind: kind, name: id),
            fileURL: url
        )
    }

    private func write(_ contents: String, at relativePath: String, in library: URL) throws {
        let url = library.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(contents.utf8).write(to: url)
    }

    private func writing(id: String, attachment: String) -> LampDevotional {
        let reference = LampDevotionalMediaReference(
            id: "ref-\(attachment)", type: .image, filename: attachment, mimeType: "image/jpeg"
        )
        return LampDevotional(
            id: id,
            moduleID: "personal-devotionals",
            moduleName: "Writing",
            title: "Morning",
            content: "Light on the water.",
            mediaJSON: String(
                decoding: try! JSONEncoder().encode([reference]), as: UTF8.self
            )
        )
    }

    private func write(
        _ contents: String,
        as filename: String,
        for devotionalID: String,
        in library: URL
    ) throws {
        let directory = library
            .appendingPathComponent("Media/Devotionals/\(devotionalID)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: directory.appendingPathComponent(filename))
    }

    /// The property the phone enforces: it inspects a downloaded module and
    /// refuses one whose identity disagrees with its filename's stem. The
    /// library names its files by a storage key — a hash of the ID — so
    /// publishing on-disk names would fail every import on the phone.
    @Test func aModuleIsPlacedByItsIdentityAndNotByItsFilename() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let onDisk = directory.appendingPathComponent("9f86d081884c7d65.lamp")
        try Data("a translation".utf8).write(to: onDisk)

        let placed = LampSyncLocalFiles.installedModules([
            module(id: "KJVs", kind: .translation, at: onDisk),
            module(id: "wsd_greek", kind: .dictionary, at: onDisk),
            module(id: "a-light-to-the-gentiles", kind: .book, at: onDisk),
        ])

        #expect(placed.unplaceable.isEmpty)
        #expect(placed.candidates.map(\.path) == [
            "Translations/KJVs.lamp",
            "Dictionaries/wsd_greek.lamp",
            "Books/a-light-to-the-gentiles.lamp",
        ])
        #expect(placed.candidates.first?.kind == .module(.translations))
        #expect(placed.candidates.first?.url == onDisk)
    }

    @Test func aModuleWhoseIdentityCannotBeAPathIsReportedRatherThanMisplaced() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let onDisk = directory.appendingPathComponent("stored.lamp")
        try Data("x".utf8).write(to: onDisk)

        let placed = LampSyncLocalFiles.installedModules([
            module(id: "../escape", kind: .translation, at: onDisk),
            module(id: "fine", kind: .translation, at: onDisk),
        ])

        #expect(placed.candidates.map(\.path) == ["Translations/fine.lamp"])
        #expect(placed.unplaceable.map(\.path) == ["translation/../escape"])
    }

    /// An installed writing module called `writing` would be published at
    /// `Writing/writing.lamp`, where every writing is, and hide them. It is
    /// kept here and said so, and an installed one called `notes` too.
    @Test func anInstalledModuleNamedForACollectionIsKeptHere() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let onDisk = directory.appendingPathComponent("stored.lamp")
        try Data("x".utf8).write(to: onDisk)

        let placed = LampSyncLocalFiles.installedModules([
            module(id: "writing", kind: .devotional, at: onDisk),
            module(id: "notes", kind: .notes, at: onDisk),
            module(id: "sermons", kind: .devotional, at: onDisk),
        ])

        #expect(placed.candidates.map(\.path) == ["Writing/sermons.lamp"])
        #expect(placed.unplaceable.map(\.path) == ["Writing/writing.lamp", "Notes/notes.lamp"])
    }

    @Test func aPersonalModuleIsPlacedUnderTheIdentityThePhoneUses() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.lamp")

        // The Mac's `personal-notes` is published under the phone's
        // `notes`, so the published stem is the phone's.
        let notes = try LampSyncLocalFiles.personalModuleCandidate(
            remoteModuleID: "notes", kind: .notes, at: url
        )
        #expect(notes.path == "Notes/notes.lamp")

        let highlights = try LampSyncLocalFiles.personalModuleCandidate(
            remoteModuleID: "esvs-highlights", kind: .highlights, at: url
        )
        #expect(highlights.path == "Highlights/esvs-highlights.lamp")
    }

    /// Attachments are immutable at a path and published before the module
    /// that names them.
    @Test func theFilesAWritingEmbedsAreGatheredFromTheLibrary() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("a photograph", as: "sunrise.jpg", for: "writing-1", in: library)

        let found = LampSyncLocalFiles.devotionalMedia(
            for: [writing(id: "writing-1", attachment: "sunrise.jpg")],
            remoteModuleID: LampSyncLocalDeletion.writingCollectionID,
            inLibraryAt: library
        )

        #expect(found.missing.isEmpty)
        #expect(found.candidates.map(\.path) == ["WritingMedia/writing/writing-1/sunrise.jpg"])
        #expect(found.candidates.first?.kind.isMedia == true, "never merged, written only where absent")
        #expect(try Data(contentsOf: #require(found.candidates.first).url) == Data("a photograph".utf8))
    }

    /// Every writing shares one module file, so withholding over one missing
    /// image would stop them all. And the gap heals by itself: an immutable
    /// path is a predictable one, so if the file comes back a later pass
    /// writes it there and every device's reference resolves.
    @Test func aMissingAttachmentIsReportedWithoutHidingTheOthers() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("kept", as: "kept.jpg", for: "writing-2", in: library)

        let found = LampSyncLocalFiles.devotionalMedia(
            for: [
                writing(id: "writing-1", attachment: "gone.jpg"),
                writing(id: "writing-2", attachment: "kept.jpg"),
            ],
            remoteModuleID: "writing",
            inLibraryAt: library
        )

        #expect(
            found.candidates.map(\.path) == ["WritingMedia/writing/writing-2/kept.jpg"],
            "the bad writing must not hide the good one's attachments"
        )
        #expect(found.missing.map(\.path) == ["WritingMedia/writing/writing-1/gone.jpg"])
    }

    /// A gap the server already covers needs nothing from this device and
    /// resolves everywhere, so saying so would be noise. One in neither place
    /// is a reference nothing will supply, and worth knowing about. Read from
    /// the manifest, never probed.
    @Test func onlyAGapTheServerDoesNotCoverIsWorthReporting() throws {
        let onServer = "WritingMedia/writing/writing-1/elsewhere.jpg"
        let nowhere = "WritingMedia/writing/writing-2/nowhere.jpg"
        var manifest = LampSyncLibraryManifest()
        manifest = try manifest.recordingWrite(onServer, revision: "\"m1\"", replacing: nil, at: 10)

        let missing = [
            LampSyncLocalFiles.Unreadable(path: onServer, reason: "elsewhere"),
            LampSyncLocalFiles.Unreadable(path: nowhere, reason: "nowhere"),
        ]
        let unresolved = LampSyncLocalFiles.unresolved(
            missing, candidates: [], manifest: manifest
        )

        #expect(unresolved.map(\.path) == [nowhere])
    }

    /// A book's pictures are not inside its module: `media_json` holds only
    /// their metadata, so these files are the library's only copy. Gathered
    /// from every root the reader looks in, in its order, so what is
    /// published is what the reader would show.
    @Test func aBooksPicturesAreGatheredFromEveryRootTheReaderLooksIn() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        // `Media/Modules` wins over `Media/Books` for the same relative path,
        // as it does for the reader (`LampBookMediaFiles`).
        try write("preferred", at: "Media/Modules/atonement/plates/one.jpg", in: library)
        try write("shadowed", at: "Media/Books/atonement/plates/one.jpg", in: library)
        try write("only here", at: "Media/Books/atonement/two.jpg", in: library)
        try write("legacy", at: "Modules/atonement/media/three.jpg", in: library)
        try write("another book", at: "Media/Books/ignored/four.jpg", in: library)

        let found = LampSyncLocalFiles.bookMedia(
            forBookModuleIDs: ["atonement"], inLibraryAt: library
        )

        #expect(found.unplaceable.isEmpty)
        #expect(found.candidates.map(\.path) == [
            "BookMedia/atonement/plates/one.jpg",
            "BookMedia/atonement/two.jpg",
            "BookMedia/atonement/three.jpg",
        ])
        #expect(found.candidates.allSatisfy { $0.kind == .bookMedia })
        #expect(
            try Data(contentsOf: #require(found.candidates.first).url) == Data("preferred".utf8),
            "the root the reader checks first is the copy that is published"
        )
        // A book nobody asked about stays where it is.
        #expect(!found.candidates.contains { $0.path.contains("ignored") })
    }

    /// A book `Study` beside a commentary `study`: only `Media/Books/Study`
    /// is the book's for certain, since no other kind of module writes there.
    @Test func aBookSharingItsIDPublishesOnlyFromItsOwnFolder() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("the book's", at: "Media/Books/Study/map.jpg", in: library)
        try write("the commentary's", at: "Media/Modules/study/notes.jpg", in: library)

        let found = LampSyncLocalFiles.bookMedia(
            books: ["Study"], otherModules: ["study"], remotePaths: [], inLibraryAt: library
        )

        #expect(found.candidates.map(\.path) == ["BookMedia/Study/map.jpg"])
    }

    private static let plainKinds: [LampBookMediaFiles.Kind] = [.commentary, .dictionary]

    /// A commentary's pictures are gathered from `Media/Commentaries/<module>`
    /// for the commentaries here and any the server already names, each one
    /// plain name; nothing for a commentary neither holds, and a file in a
    /// folder of its own is reported, not published.
    @Test(arguments: Self.plainKinds)
    func picturesAreGatheredFromTheirOwnFolder(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("a map", at: "Media/\(kind.folder)/esvsb/map-01.png", in: library)
        try write("nested", at: "Media/\(kind.folder)/esvsb/plates/one.png", in: library)
        try write("on the server", at: "Media/\(kind.folder)/nic-romans/chart.png", in: library)
        try write("removed here", at: "Media/\(kind.folder)/gone/old.png", in: library)
        // A book's of the same ID is not the commentary's.
        try write("the book's", at: "Media/Books/esvsb/cover.png", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: ["esvsb"],
            modulesHere: ["esvsb"],
            remotePaths: ["\(kind.mediaDirectory)/nic-romans/other.png", "BookMedia/gone/old.png"],
            inLibraryAt: library
        )

        #expect(found.candidates.map(\.path) == [
            "\(kind.mediaDirectory)/esvsb/map-01.png",
            "\(kind.mediaDirectory)/nic-romans/chart.png",
        ])
        #expect(found.candidates.allSatisfy { $0.kind == kind.mediaKind })
        #expect(found.unplaceable.map(\.path) == ["esvsb/plates/one.png"])
    }

    /// Two commentaries whose IDs this volume gives one folder: whose a file
    /// is cannot be told, so neither publishes from it.
    @Test(arguments: Self.plainKinds)
    func modulesSharingAFolderPublishNothingFromIt(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("whose?", at: "Media/\(kind.folder)/study/map.png", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: ["study", "Study"], modulesHere: ["study", "Study"],
            remotePaths: [], inLibraryAt: library
        )

        #expect(found.candidates.isEmpty)
    }

    /// A folder where a picture goes holds the person's files, and
    /// installing the picture would delete it first: refused, so the pass
    /// neither fetches nor records it, and says so (`decisions/0013`).
    @Test(arguments: Self.plainKinds)
    func aFolderWhereAPictureGoesIsRefused(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("mine", at: "Media/\(kind.folder)/R/map.png/notes.txt", in: library)
        try write("a chart", at: "Media/\(kind.folder)/R/chart.png", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: [], modulesHere: [],
            remotePaths: ["\(kind.mediaDirectory)/R/map.png"], inLibraryAt: library
        )

        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/R/map.png"])
        #expect(found.candidates.map(\.path) == ["\(kind.mediaDirectory)/R/chart.png"])
    }

    /// A commentary removed leaves its folder. Another of an ID this volume
    /// gives the same folder reads nothing from it: `study`'s pictures are
    /// not `Study`'s to publish, and the server's are refused rather than
    /// fetched to a folder they cannot go in. `study` itself, back again,
    /// still reads its own.
    @Test(arguments: Self.plainKinds)
    func aRemovedModulesFolderIsNotAnothersOfItsSpelling(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("study's", at: "Media/\(kind.folder)/study/map.png", in: library)

        let other = gatheredPlainMedia(
            kind: kind, modules: ["Study"], modulesHere: ["Study"],
            remotePaths: ["\(kind.mediaDirectory)/Study/map.png"], inLibraryAt: library
        )
        #expect(other.candidates.isEmpty)
        #expect(other.refused.map(\.path) == ["\(kind.mediaDirectory)/Study/map.png"])

        let back = gatheredPlainMedia(
            kind: kind, modules: ["study"], modulesHere: ["study"], remotePaths: [], inLibraryAt: library
        )
        #expect(back.candidates.map(\.path) == ["\(kind.mediaDirectory)/study/map.png"])
        #expect(back.refused.isEmpty)
    }

    /// Two IDs the server names alone, `X` and `x`, name one folder here:
    /// neither has it, and their pictures are refused rather than fetched.
    @Test(arguments: Self.plainKinds)
    func twoModulesTheServerNamesInOneFolderHaveNone(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let paths = ["\(kind.mediaDirectory)/X/a.png", "\(kind.mediaDirectory)/x/b.png"]
        let placement = LampPlainMediaPlacement(libraryRoot: library, kind: kind, modulesHere: [], remotePaths: paths)

        #expect(placement.folders(for: "X").read.isEmpty)
        #expect(placement.folders(for: "x").read.isEmpty)
        #expect(placement.destination(forRemotePath: "\(kind.mediaDirectory)/X/a.png") == nil)
        let found = LampSyncLocalFiles.plainMedia(modules: [], remotePaths: paths, placement: placement)
        #expect(found.refused.map(\.path) == paths)
    }

    /// An ID that is not one plain name has no folder, since it has no
    /// spelling of its own on disk. Core keeps such an ID out of every
    /// `CommentaryMedia` path (`kind(of:)`), so the server names none of its
    /// pictures, and those here are reported once
    /// (`picturesAModuleCannotSyncAreSaidOnce`).
    @Test(arguments: Self.plainKinds)
    func aModuleWhoseIDIsNotAPlainNameHasNoFolder(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let paths = ["\(kind.mediaDirectory)/caf\u{E9}/a.png", "\(kind.mediaDirectory)/two words/b.png"]
        let placement = LampPlainMediaPlacement(
            libraryRoot: library, kind: kind, modulesHere: ["caf\u{E9}", "two words"], remotePaths: paths
        )

        #expect(placement.folders(for: "caf\u{E9}").read.isEmpty)
        #expect(placement.folders(for: "two words").read.isEmpty)
        #expect(!placement.folders(for: "esvsb").read.isEmpty, "a plain one has")
        #expect(paths.allSatisfy { LampSyncFolderLayout.kind(of: $0) == nil }, "core names none of their pictures")
    }

    /// Something of another spelling where a manifest's picture goes: the
    /// volume may take one for the other, so the pass leaves both alone,
    /// the server's unfetched and the one here unpublished (the pass
    /// excludes a refused path under every spelling, `decisions/0013`).
    @Test(arguments: Self.plainKinds)
    func aPictureOfAnotherSpellingHereIsRefused(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("mine", at: "Media/\(kind.folder)/R/Map.png", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: ["R"], modulesHere: ["R"],
            remotePaths: ["\(kind.mediaDirectory)/R/map.png", "\(kind.mediaDirectory)/R/Map.png"], inLibraryAt: library
        )

        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/R/map.png"])
    }

    /// A link, or a file, on the way from `Media` to a picture's folder:
    /// nothing could be installed there, so nothing is fetched.
    @Test(arguments: Self.plainKinds, ["/R", "", nil] as [String?])
    func aLinkOnTheWayToAPictureRefusesIt(_ kind: LampBookMediaFiles.Kind, _ suffix: String?) throws {
        let linked = suffix.map { "Media/\(kind.folder)" + $0 } ?? "Media"
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let elsewhere = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        try FileManager.default.createDirectory(
            at: library.appendingPathComponent(linked).deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: library.appendingPathComponent(linked), withDestinationURL: elsewhere
        )

        let found = gatheredPlainMedia(
            kind: kind, modules: ["R"], modulesHere: ["R"],
            remotePaths: ["\(kind.mediaDirectory)/R/one.png"], inLibraryAt: library
        )

        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/R/one.png"], "\(linked)")
    }

    @Test(arguments: Self.plainKinds)
    func aFileWhereAFolderGoesRefusesThePicture(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("not a folder", at: "Media/\(kind.folder)", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: ["R"], modulesHere: ["R"],
            remotePaths: ["\(kind.mediaDirectory)/R/one.png"], inLibraryAt: library
        )

        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/R/one.png"])
    }

    /// A folder of the person's that no picture's path names is theirs:
    /// nothing to report on every pass.
    @Test(arguments: Self.plainKinds)
    func aStrayFolderIsNotReported(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("mine", at: "Media/\(kind.folder)/R/plates/notes.txt", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: ["R"], modulesHere: ["R"],
            remotePaths: ["\(kind.mediaDirectory)/R/one.png"], inLibraryAt: library
        )

        #expect(found.refused.isEmpty)
    }

    /// A commentary the manifest names, not installed yet, counts: the same
    /// pass may install `study` and fetch `Study`'s pictures into the folder
    /// both name here, so neither has it.
    @Test(arguments: Self.plainKinds)
    func aModuleArrivingInThePassCountsForItsFolder(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let paths = [
            try LampSyncFolderLayout.modulePath(kind: LampSyncContentKind(kind.moduleKind), moduleID: "study"),
            "\(kind.mediaDirectory)/Study/map.png",
        ]
        let placement = LampPlainMediaPlacement(libraryRoot: library, kind: kind, modulesHere: [], remotePaths: paths)

        #expect(placement.folders(for: "Study").read.isEmpty)
        #expect(placement.folders(for: "study").read.isEmpty)
        let found = LampSyncLocalFiles.plainMedia(modules: [], remotePaths: paths, placement: placement)
        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/Study/map.png"])
    }

    /// A commentary whose pictures this Mac holds but cannot sync, an ID
    /// with a space in it, is said once, not passed over in silence; one
    /// with no pictures here says nothing.
    @Test(arguments: Self.plainKinds)
    func picturesAModuleCannotSyncAreSaidOnce(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("a map", at: "Media/\(kind.folder)/John Study/map.png", in: library)
        try write("a chart", at: "Media/\(kind.folder)/John Study/chart.png", in: library)

        let found = gatheredPlainMedia(
            kind: kind, modules: ["John Study", "Acts Study"], modulesHere: ["John Study", "Acts Study"],
            remotePaths: [], inLibraryAt: library
        )

        #expect(found.candidates.isEmpty)
        #expect(found.unplaceable.map(\.path) == ["\(kind.mediaDirectory)/John Study"])
        #expect(found.unplaceable.first?.reason == LampBookMediaFiles.unsynced("John Study", kind: kind)?.errorDescription)
    }

    /// One fold, the volume's: `ſtudy.png` is `study.png` on this Mac's
    /// volume, though lowercasing keeps them apart, so the picture is
    /// refused; and a folder `ſtudy` is `study`'s spelling, so `study` has
    /// no folder.
    @Test(arguments: Self.plainKinds)
    func theVolumesFoldDecidesWhatIsAnotherSpelling(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        try write("mine", at: "Media/\(kind.folder)/R/\u{17F}tudy.png", in: library)
        try write("theirs", at: "Media/\(kind.folder)/\u{17F}tudy/map.png", in: library)
        #expect(LampPlainMediaPlacement.volumeKey("\u{17F}tudy.png") == LampPlainMediaPlacement.volumeKey("STUDY.png"))
        #expect(LampPlainMediaPlacement.volumeKey("stra\u{DF}e") == LampPlainMediaPlacement.volumeKey("strasse"))

        let found = gatheredPlainMedia(
            kind: kind, modules: ["R", "study"], modulesHere: ["R", "study"],
            remotePaths: ["\(kind.mediaDirectory)/R/study.png", "\(kind.mediaDirectory)/study/map.png"], inLibraryAt: library
        )

        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/R/study.png", "\(kind.mediaDirectory)/study/map.png"])
    }

    /// A folder's names are folded once a pass, not once for each picture
    /// the manifest names: N members over M files cost about N + M folds,
    /// not N × M.
    @Test(arguments: Self.plainKinds)
    func aFoldersNamesAreFoldedOncePerPass(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let count = 300
        for n in 0..<count { try write("p", at: "Media/\(kind.folder)/R/plate-\(n).png", in: library) }
        let paths = (0..<count).map { "\(kind.mediaDirectory)/R/plate-\($0).png" }
        let placement = LampPlainMediaPlacement(libraryRoot: library, kind: kind, modulesHere: ["R"], remotePaths: paths)
        let before = placement.folds

        let found = LampSyncLocalFiles.plainMedia(modules: ["R"], remotePaths: paths, placement: placement)

        #expect(found.refused.isEmpty)
        #expect(found.candidates.count == count)
        #expect(placement.folds - before <= 3 * count, "\(placement.folds - before) folds")
    }

    /// The gather lists `Media/Commentaries` once and each commentary's
    /// folder once, however many pictures the manifest names: a member's
    /// check does not list the folders again.
    @Test(arguments: Self.plainKinds)
    func theGatherListsEachFolderOnce(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let folders = 50, each = 6
        var paths: [String] = []
        for f in 0..<folders {
            for p in 0..<each {
                try write("p", at: "Media/\(kind.folder)/c\(f)/plate-\(p).png", in: library)
                paths.append("\(kind.mediaDirectory)/c\(f)/plate-\(p).png")
            }
        }
        let ids = (0..<folders).map { "c\($0)" }
        let counting = CountingFileManager()
        let placement = LampPlainMediaPlacement(
            libraryRoot: library, kind: kind, modulesHere: ids, remotePaths: paths, fileManager: counting
        )

        let found = LampSyncLocalFiles.plainMedia(
            modules: ids, remotePaths: paths, placement: placement, fileManager: counting
        )

        #expect(found.refused.isEmpty)
        #expect(found.candidates.count == folders * each)
        #expect(counting.listings <= 2 * folders + 5, "\(counting.listings) listings for \(paths.count) pictures")
        // And folds each name about once: a folder's spelling is asked once
        // an ID, of the names that fold as it does.
        #expect(placement.folds <= 3 * paths.count + 4 * folders, "\(placement.folds) folds for \(paths.count) pictures")
    }

    /// `Media/Commentaries` there and unreadable is not empty: whose a
    /// folder in it is cannot be told, so the manifest's pictures are
    /// refused, with why, before anything is fetched.
    @Test(.enabled(if: geteuid() != 0, "root is not refused by permission bits"), arguments: Self.plainKinds)
    func anUnreadableFolderRefusesThePictures(_ kind: LampBookMediaFiles.Kind) throws {
        let library = try makeDirectory()
        let commentaries = library.appendingPathComponent("Media/\(kind.folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: commentaries.appendingPathComponent("R"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: commentaries.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: commentaries.path)
            try? FileManager.default.removeItem(at: library)
        }

        let found = gatheredPlainMedia(
            kind: kind, modules: ["R"], modulesHere: ["R"], remotePaths: ["\(kind.mediaDirectory)/R/one.png"], inLibraryAt: library
        )

        #expect(found.refused.map(\.path) == ["\(kind.mediaDirectory)/R/one.png"])
        #expect(found.refused.first?.reason.contains("could not be read") == true)
    }

    @Test func aLibraryWithNoBookPicturesYieldsNothing() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let found = LampSyncLocalFiles.bookMedia(
            forBookModuleIDs: ["atonement"], inLibraryAt: library
        )
        #expect(found.candidates.isEmpty)
        #expect(found.unplaceable.isEmpty)
    }

    /// The deck folder also holds the deletion ledger, which must never be
    /// published as a file: it is merged in the settings bundle, and as a file
    /// it would be won instead — two Macs deleting different decks would
    /// overwrite each other's record and a deleted deck would come back.
    @Test func decksAndTheirImagesArePublishedButTheLedgerIsNot() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let store = LampPresentationDeckStore(rootURL: library)
        try FileManager.default.createDirectory(
            at: store.assetsDirectoryURL, withIntermediateDirectories: true
        )
        for (name, directory) in [
            ("deleted-decks.json", store.decksDirectoryURL),
            ("notes.txt", store.decksDirectoryURL),
            ("a1b2c3.jpg", store.assetsDirectoryURL),
        ] {
            try Data(name.utf8).write(to: directory.appendingPathComponent(name))
        }
        try Data(#"{"id":"sunday-evening"}"#.utf8)
            .write(to: store.decksDirectoryURL.appendingPathComponent("sunday-evening.lampdeck"))

        let found = LampSyncLocalFiles.decks(inLibraryAt: library)

        #expect(found.unplaceable.isEmpty)
        #expect(found.candidates.map(\.path) == [
            "Workspaces/Presentations/sunday-evening.lampdeck",
            "Workspaces/Presentations/Assets/a1b2c3.jpg",
        ])
        #expect(found.candidates.map(\.kind) == [.deck, .deckAsset])
        // And the layout agrees that the ledger is outside the library.
        #expect(LampSyncFolderLayout.kind(of: "Workspaces/Presentations/deleted-decks.json") == nil)
    }

    @Test func aLibraryWithNoDecksYieldsNothingRatherThanFailing() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let found = LampSyncLocalFiles.decks(inLibraryAt: library)
        #expect(found.candidates.isEmpty)
        #expect(found.unplaceable.isEmpty)
    }

    /// A name never says whose file it is: the ID inside does, and the
    /// name has to be the one that ID is given.
    @Test func aFileNotNamedForItsDeckIsNotOffered() throws {
        let library = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: library) }
        let decks = LampPresentationDeckStore(rootURL: library).decksDirectoryURL
        try FileManager.default.createDirectory(at: decks, withIntermediateDirectories: true)
        for (name, contents) in [
            ("a_b", #"{"id":"a/b"}"#), ("advent", #"{"id":"easter","title":"Easter"}"#),
            ("caf\u{E9}", #"{"id":"caf\u00e9"}"#), ("deck", #"{"id":""}"#),
            ("later", #"{"id":"later","slides":[{"layout":"later"}]}"#), ("torn", #"{"id":"to"#),
            ("Talk", #"{"id":"talk"}"#),
        ] {
            try Data(contents.utf8).write(to: decks.appendingPathComponent("\(name).lampdeck"))
        }
        let found = LampSyncLocalFiles.decks(inLibraryAt: library)
        // A disk that takes no account of case opens `talk` by either name.
        let talk = LampPresentationDeckStore(rootURL: library).ignoresCase ? ["Talk"] : []
        #expect(found.candidates.map(\.path) == (talk + ["a_b", "cafe\u{301}", "deck", "later"]).map {
            "Workspaces/Presentations/\($0).lampdeck"
        })
        #expect(found.unplaceable.isEmpty)
        #expect(found.damaged.map(\.path) == ["Workspaces/Presentations/torn.lampdeck"])
        #expect(found.refused.first?.reason == "it holds “Easter”, so it stays on this Mac and isn’t synced.")
        // Beside its deck's own file, it is the file that isn't synced.
        try Data(#"{"id":"easter","title":"Easter"}"#.utf8).write(to: decks.appendingPathComponent("easter.lampdeck"))
        #expect(LampSyncLocalFiles.decks(inLibraryAt: library).refused.first?.reason
            == "it’s a copy of “Easter”, so it stays on this Mac. “Easter” itself is synced from its own file.")
    }

    // MARK: - Every kind of content

}

/// The gather's call, with the placement it builds first.
private func gatheredPlainMedia(
    kind: LampBookMediaFiles.Kind, modules: [String], modulesHere: [String], remotePaths: [String], inLibraryAt library: URL
) -> (candidates: [LampSyncLocalFiles.Candidate], unplaceable: [LampSyncLocalFiles.Unreadable],
      refused: [LampSyncLocalFiles.Unreadable]) {
    LampSyncLocalFiles.plainMedia(
        modules: modules, remotePaths: remotePaths,
        placement: LampPlainMediaPlacement(
            libraryRoot: library, kind: kind, modulesHere: modulesHere, remotePaths: remotePaths
        )
    )
}

/// A file manager that counts the folders it is asked to list.
final class CountingFileManager: FileManager, @unchecked Sendable {
    private let lock = NSLock()
    private var _listings = 0
    var listings: Int { lock.withLock { _listings } }

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        lock.withLock { _listings += 1 }
        return try super.contentsOfDirectory(atPath: path)
    }

    // Linux's Foundation declares this one in an extension, where it cannot
    // be overridden, so there only listings by path are counted.
    #if canImport(Darwin)
    override func contentsOfDirectory(
        at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options mask: FileManager.DirectoryEnumerationOptions = []
    ) throws -> [URL] {
        lock.withLock { _listings += 1 }
        return try super.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: mask)
    }
    #endif
}
