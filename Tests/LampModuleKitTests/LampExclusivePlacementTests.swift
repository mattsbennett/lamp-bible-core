#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import Foundation
import Testing
@testable import LampModuleKit

/// Ported from the Mac pass's tests of placing a commentary's pictures,
/// which this placement came from.
struct LampExclusivePlacementTests {
    private struct Place {
        let root: URL
        let staging: URL
        let folder: URL
        let source: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-place-\(UUID().uuidString)", isDirectory: true)
            staging = root.appendingPathComponent(".staging", isDirectory: true)
            folder = root.appendingPathComponent("Media/Books/R", isDirectory: true)
            source = root.appendingPathComponent("incoming")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("theirs".utf8).write(to: source)
        }

        func contents(_ url: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
        }

        /// Nothing staged is left: the folder is empty, or was never made.
        var nothingStaged: Bool {
            ((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []).isEmpty
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func aFileGoesInWhereNothingIsAndItsSourceStays() throws {
        let place = try Place()
        defer { place.remove() }
        let placement = LampExclusivePlacement(stagingFolder: place.staging)

        let outcome = try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png"))

        #expect(outcome == .placed)
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("one.png")) == Data("theirs".utf8))
        #expect(try Data(contentsOf: place.source) == Data("theirs".utf8))
        #expect(place.nothingStaged, "the staged copy goes")
    }

    @Test func aStagedFileIsMovedInAndGone() throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.createDirectory(at: place.staging, withIntermediateDirectories: true)
        let staged = place.staging.appendingPathComponent("staged")
        try Data("theirs".utf8).write(to: staged)

        let outcome = try LampExclusivePlacement(stagingFolder: place.staging)
            .place(staged: staged, at: place.folder.appendingPathComponent("one.png"))

        #expect(outcome == .placed)
        #expect(place.nothingStaged)
    }

    /// A file already where one goes is never replaced: the same bytes
    /// count as placed, and other bytes are left alone, whether they were
    /// there before or are another spelling the volume takes for this one.
    @Test func aFileAlreadyThereIsNeverReplaced() throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
        let placement = LampExclusivePlacement(stagingFolder: place.staging)

        try Data("mine".utf8).write(to: place.folder.appendingPathComponent("one.png"))
        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png"))
            == .leftAlone(.otherBytes))
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("one.png")) == Data("mine".utf8))

        try Data("theirs".utf8).write(to: place.folder.appendingPathComponent("two.png"))
        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("two.png"))
            == .alreadyHere)

        try Data("mine".utf8).write(to: place.folder.appendingPathComponent("Map.png"))
        let folds = FileManager.default.fileExists(atPath: place.folder.appendingPathComponent("map.png").path)
        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("map.png"))
            == (folds ? .leftAlone(.otherBytes) : .placed))
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("Map.png")) == Data("mine".utf8))
        #expect(try place.contents(place.folder).allSatisfy { !$0.hasPrefix(".") }, "nothing hidden is left behind")
        #expect(place.nothingStaged)
    }

    /// A folder or a link where a file goes keeps what it holds or points at.
    @Test func aFolderOrALinkInTheWayIsLeftAlone() throws {
        let place = try Place()
        defer { place.remove() }
        let mine = place.folder.appendingPathComponent("one.png/notes.txt")
        try FileManager.default.createDirectory(at: mine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mine)
        let target = place.root.appendingPathComponent("target")
        try Data("theirs".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(
            at: place.folder.appendingPathComponent("two.png"), withDestinationURL: target
        )
        let placement = LampExclusivePlacement(stagingFolder: place.staging)

        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png"))
            == .leftAlone(.notAFile))
        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("two.png"))
            == .leftAlone(.notAFile), "a link to the same bytes is still not a file")
        #expect(try Data(contentsOf: mine) == Data("mine".utf8))
        #expect(try Data(contentsOf: target) == Data("theirs".utf8))
    }

    /// A file where one of the place's folders should be is left alone, as
    /// a folder in its own place is, rather than failing. Found by Codex.
    @Test func aFileWhereAFolderShouldBeIsLeftAlone() throws {
        let place = try Place()
        defer { place.remove() }
        let mine = place.folder.appendingPathComponent("figures")
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mine)

        #expect(try LampExclusivePlacement(stagingFolder: place.staging)
            .place(copyOf: place.source, at: mine.appendingPathComponent("one.png")) == .leftAlone(.notAFile))
        #expect(try Data(contentsOf: mine) == Data("mine".utf8))
        #expect(place.nothingStaged)
    }

    /// One put there between staging and the move survives it.
    @Test func aFileArrivingMidPlacementSurvivesIt() throws {
        let place = try Place()
        defer { place.remove() }
        let placement = LampExclusivePlacement(stagingFolder: place.staging) { destination in
            try? Data("mine".utf8).write(to: destination)
        }

        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png"))
            == .leftAlone(.otherBytes))
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("one.png")) == Data("mine".utf8))
        #expect(try place.contents(place.folder) == ["one.png"])
        #expect(place.nothingStaged)
    }

    /// On a volume without an exclusive rename, as SMB's is, a file goes in
    /// by a second name (`link`), and without links by a rename once the
    /// place is seen empty: where nothing is, and never over a file there.
    @Test(arguments: [false, true])
    func aFileGoesInWithoutAnExclusiveRename(withoutLinks: Bool) throws {
        let place = try Place()
        defer { place.remove() }
        let noLink: @Sendable (String, String) -> Int32 = { _, _ in ENOTSUP }
        let moves = LampExclusivePlacement.Moves(
            rename: { _, _ in ENOTSUP }, link: withoutLinks ? noLink : LampExclusivePlacement.Moves.system.link
        )
        let placement = LampExclusivePlacement(stagingFolder: place.staging, moves: moves)

        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png")) == .placed)
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("one.png")) == Data("theirs".utf8))

        try Data("mine".utf8).write(to: place.folder.appendingPathComponent("two.png"))
        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("two.png"))
            == .leftAlone(.otherBytes))
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("two.png")) == Data("mine".utf8))
        #expect(try place.contents(place.folder) == ["one.png", "two.png"])
        #expect(place.nothingStaged)
    }

    /// With neither an exclusive rename nor links, a rename that fails
    /// leaves nothing at the final path, never part of a file.
    @Test func aFileThatCannotGoInLeavesNothingAtItsPlace() throws {
        let place = try Place()
        defer { place.remove() }
        let moves = LampExclusivePlacement.Moves(
            rename: { _, _ in ENOTSUP }, link: { _, _ in ENOTSUP }, plainRename: { _, _ in EIO }
        )

        #expect(throws: POSIXError.self) {
            try LampExclusivePlacement(stagingFolder: place.staging, moves: moves)
                .place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png"))
        }
        #expect(try place.contents(place.folder).isEmpty)
        #expect(place.nothingStaged, "the staged copy goes")
    }

    /// Staged on another volume than its place (`EXDEV`), a file is staged
    /// beside its place and goes in from there. If it does not go in, the
    /// folder's date is put back and nothing is left beside it.
    @Test(arguments: [true, false])
    func aFileStagedOnAnotherVolumeGoesInFromBesideItsPlace(goesIn: Bool) throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: place.folder.path)
        let staging = place.staging.lastPathComponent
        let moves = LampExclusivePlacement.Moves(
            rename: { from, to in
                if from.contains("/\(staging)/") { return EXDEV }
                guard goesIn else { return EIO }
                return LampExclusivePlacement.Moves.system.rename(from, to)
            },
            link: { _, _ in EIO }
        )
        let placement = LampExclusivePlacement(stagingFolder: place.staging, moves: moves)

        if goesIn {
            #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png")) == .placed)
            #expect(try place.contents(place.folder) == ["one.png"])
        } else {
            #expect(throws: POSIXError.self) {
                try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png"))
            }
            #expect(try place.contents(place.folder).isEmpty)
            let date = try FileManager.default.attributesOfItem(atPath: place.folder.path)[.modificationDate] as? Date
            #expect(date == old)
        }
        #expect(place.nothingStaged)
    }

    /// Staged beside its place for another volume, the file found the same
    /// picture put there meanwhile, with another beside it: the folder did
    /// change, so its date is not put back, or the other would wait unseen
    /// by anything that reads the folder's date. Found by Codex.
    @Test func aMatchPutThereWhileStagingBesideLeavesTheFolderItsDate() throws {
        let place = try Place()
        defer { place.remove() }
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: place.folder.path)
        let staging = place.staging.lastPathComponent
        let destination = place.folder.appendingPathComponent("one.png")
        let folder = place.folder
        let moves = LampExclusivePlacement.Moves(
            rename: { from, to in
                if from.contains("/\(staging)/") { return EXDEV }
                try? Data("theirs".utf8).write(to: destination)
                try? Data("another".utf8).write(to: folder.appendingPathComponent("two.png"))
                return EEXIST
            },
            link: { _, _ in EIO }
        )
        let placement = LampExclusivePlacement(stagingFolder: place.staging, moves: moves)

        #expect(try placement.place(copyOf: place.source, at: destination) == .alreadyHere)
        #expect(try place.contents(place.folder) == ["one.png", "two.png"])
        let date = try FileManager.default.attributesOfItem(atPath: place.folder.path)[.modificationDate] as? Date
        #expect(date != old)
        #expect(place.nothingStaged)
    }

    /// Where the C library has no exclusive rename, the link is what says
    /// the staging folder is on another volume, and the file is staged
    /// beside its place and goes in from there all the same. Found by Codex.
    @Test func aLinkThatSaysAnotherVolumeIsStagedBesideItsPlace() throws {
        let place = try Place()
        defer { place.remove() }
        let staging = place.staging.lastPathComponent
        let moves = LampExclusivePlacement.Moves(
            rename: { _, _ in ENOSYS },
            link: { from, to in
                if from.contains("/\(staging)/") { return EXDEV }
                return LampExclusivePlacement.Moves.system.link(from, to)
            },
            plainRename: { _, _ in EIO }
        )
        let placement = LampExclusivePlacement(stagingFolder: place.staging, moves: moves)

        #expect(try placement.place(copyOf: place.source, at: place.folder.appendingPathComponent("one.png")) == .placed)
        #expect(try place.contents(place.folder) == ["one.png"])
        #expect(try Data(contentsOf: place.folder.appendingPathComponent("one.png")) == Data("theirs".utf8))
        #expect(place.nothingStaged)
    }

    /// What a placement says went in is the copy it moved, read before the
    /// move, not whatever is at the place after: a file another process
    /// puts there in the instant after is never taken for it. So too from
    /// beside its place, where a file staged on another volume goes in
    /// from.
    @Test(arguments: [false, true])
    func whatWentInIsKnownByTheCopyMovedNotByWhatIsThereAfter(fromBeside: Bool) throws {
        let place = try Place()
        defer { place.remove() }
        final class Seen: @unchecked Sendable {
            var moved: LampExclusivePlacement.FileIdentity?
            var after: LampExclusivePlacement.FileIdentity?
        }
        let seen = Seen()
        let staging = place.staging.lastPathComponent
        let moves = LampExclusivePlacement.Moves(
            rename: { from, to in
                if fromBeside, from.contains("/\(staging)/") { return EXDEV }
                seen.moved = LampExclusivePlacement.FileIdentity(of: URL(fileURLWithPath: from))
                let failure = LampExclusivePlacement.Moves.system.rename(from, to)
                guard failure == 0 else { return failure }
                // Another process's file, in the instant after: made before
                // this one goes, so a volume that reuses inodes cannot give
                // it this one's.
                let theirs = to + ".theirs"
                FileManager.default.createFile(atPath: theirs, contents: Data("another's".utf8))
                _ = LampExclusivePlacement.Moves.system.plainRename(theirs, to)
                seen.after = LampExclusivePlacement.FileIdentity(of: URL(fileURLWithPath: to))
                return 0
            },
            link: { _, _ in EIO }
        )
        try FileManager.default.createDirectory(at: place.staging, withIntermediateDirectories: true)
        let staged = place.staging.appendingPathComponent("one")
        try Data("theirs".utf8).write(to: staged)

        let result = try LampExclusivePlacement(stagingFolder: place.staging, moves: moves)
            .placeIdentifying(staged: staged, at: place.folder.appendingPathComponent("one.png"))

        #expect(result.outcome == .placed)
        #expect(result.moved != nil && result.moved == seen.moved)
        #expect(result.moved != seen.after)
    }

    /// Only a regular file is placed: a folder or a link would go in and
    /// then not be shown by the reader.
    @Test func aFolderOrALinkIsNeverPlaced() throws {
        let place = try Place()
        defer { place.remove() }
        let folder = place.root.appendingPathComponent("a-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = place.root.appendingPathComponent("a-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: place.source)
        let placement = LampExclusivePlacement(stagingFolder: place.staging)

        for source in [folder, link] {
            #expect(throws: LampExclusivePlacement.PlacementError.notAFile(source.path)) {
                try placement.place(copyOf: source, at: place.folder.appendingPathComponent("one.png"))
            }
        }
        try FileManager.default.createDirectory(at: place.staging, withIntermediateDirectories: true)
        let stagedFolder = place.staging.appendingPathComponent("staged", isDirectory: true)
        try FileManager.default.createDirectory(at: stagedFolder, withIntermediateDirectories: true)
        #expect(throws: LampExclusivePlacement.PlacementError.notAFile(stagedFolder.path)) {
            try placement.place(staged: stagedFolder, at: place.folder.appendingPathComponent("one.png"))
        }
        #expect(!FileManager.default.fileExists(atPath: place.folder.appendingPathComponent("one.png").path))
    }

    /// A place that cannot be looked at is not taken for empty: without an
    /// exclusive rename or links, that would replace what is there unseen.
    @Test func aPlaceThatCannotBeLookedAtThrowsAndIsNotReplaced() throws {
        let place = try Place()
        defer {
            chmod(place.folder.path, 0o755)
            place.remove()
        }
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
        let mine = place.folder.appendingPathComponent("one.png")
        try Data("mine".utf8).write(to: mine)
        // Records whether the replacing rename was reached at all: a volume
        // that hid the file's attributes might still let it be replaced.
        let asked = Asked()
        let moves = LampExclusivePlacement.Moves(
            rename: { _, _ in ENOTSUP }, link: { _, _ in ENOTSUP },
            plainRename: { _, _ in asked.set(); return EIO }
        )
        try #require(chmod(place.folder.path, 0o000) == 0)

        #expect(throws: (any Error).self) {
            try LampExclusivePlacement(stagingFolder: place.staging, moves: moves).place(copyOf: place.source, at: mine)
        }
        try #require(chmod(place.folder.path, 0o755) == 0)
        #expect(!asked.value, "the replacing rename was asked for a place never seen")
        #expect(try Data(contentsOf: mine) == Data("mine".utf8))
    }
}

private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var asked = false
    var value: Bool { lock.withLock { asked } }
    func set() { lock.withLock { asked = true } }
}
