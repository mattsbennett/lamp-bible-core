import Foundation
import GRDB
@testable import LampCore
@testable import LampModuleKit
import Testing

/// The pictures and recordings that only a rescued writing's documents name.
/// They are in the writing's media folder, and in no list.
extension LampRescuedWorkspaceTests {
    // MARK: Steps

    func media(_ client: Client, _ id: String) -> URL {
        client.library.rootURL.appendingPathComponent("Media/Devotionals").appendingPathComponent(id)
    }

    func link(_ id: String, _ file: String) -> String { "lamp-media://\(id)/\(file)" }

    func plan(_ id: String, picture: String = "walk-1.png") -> String {
        """
        # Plan
        ![The walk](\(link(id, picture)))
        [The talk](\(link(id, "talk-1.m4a")))
        ![Again](media/\(picture)) and ![Another](\(link("other", "walk-1.png")))
        """
    }

    func addMedia(_ client: Client) throws {
        try put("picture", at: media(client, Self.old).appendingPathComponent("walk-1.png"))
        try put("recording", at: media(client, Self.old).appendingPathComponent("talk-1.m4a"))
    }

    /// A rescued writing whose move has ended, with a document saved beside
    /// the old one since.
    func rescueThenSave(_ a: Client, _ b: Client) async throws -> String {
        let new = try await rescue(a, b)
        try await settle(a, b, rounds: 1)
        try #require(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
        try addMedia(a)
        #expect(try write(plan(Self.old), as: "Plan.md", at: Self.later, a) == .awaitsItsWriting)
        return new
    }

    // MARK: The files

    @Test(arguments: [true, false])
    func aMovedDocumentKeepsItsPicturesAndRecordings(late: Bool) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new: String
            if late {
                new = try await rescueThenSave(a, b)
                try await pass(a)
            } else {
                try addMedia(a)
                // Named by nothing now, but an earlier version could.
                try put("before", at: media(a, Self.old).appendingPathComponent("early-1.png"))
                try LampWritingDocumentStore(rootURL: a.documentsRoot)
                    .write(Data(plan(Self.old).utf8), writingID: Self.old, name: "Plan.md", replacing: nil)
                new = try await rescue(a, b)
            }
            #expect(try documents(a, new) == ["Plan.md": plan(new)] && documents(a, Self.old).isEmpty)
            #expect(contents(media(a, new)) == ["walk-1.png": Data("picture".utf8), "talk-1.m4a": Data("recording".utf8)]
                .merging(late ? [:] : ["early-1.png": Data("before".utf8)]) { $1 })
            #expect(!FileManager.default.fileExists(atPath: media(a, Self.old).path))
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
            try await settle(a, b)
            #expect(try documents(b, new) == ["Plan.md": plan(new)] && documents(b, Self.old).isEmpty)
            for client in [a, b] { #expect(touched(try await pass(client)) == []) }
        }
    }

    /// The copy has the changed links and the original hasn't gone.
    @Test(arguments: [true, false])
    func aMoveCutShortIsFinishedWithOneDocument(nameTaken: Bool) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescueThenSave(a, b)
            if nameTaken { try put("another", at: media(a, new).appendingPathComponent("walk-1.png")) }
            let original = workspace(a, Self.old).appendingPathComponent("Plan.md")
            let date = Date(timeIntervalSince1970: 1_000)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: original.path)
            struct Stop: Error {}
            await confirmation { stopped in
                await LampSyncWritingFiles.$afterCopy.withValue({ _ in stopped(); throw Stop() }) {
                    _ = try? await a.pass(syncsWorkspaceFiles: true, openWritings: Self.nobody)
                }
            }
            #expect(try documents(a, Self.old) == ["Plan.md": plan(Self.old)])
            #expect(contents(media(a, Self.old)).count == 2)
            try await pass(a)
            let files = contents(media(a, new))
            let name = try #require(files.first { $0.value == Data("picture".utf8) }?.key)
            #expect((name != "walk-1.png") == nameTaken && name.hasSuffix(".png"))
            #expect(files.count == (nameTaken ? 3 : 2))
            #expect(nameTaken == (files["walk-1.png"] == Data("another".utf8)))
            #expect(try documents(a, new) == ["Plan.md": plan(new, picture: name)] && documents(a, Self.old).isEmpty)
            #expect(LampFileModification.date(of: workspace(a, new).appendingPathComponent("Plan.md")) == date)
            #expect(!FileManager.default.fileExists(atPath: media(a, Self.old).path))
        }
    }

    /// The names a document has for its files, in order.
    func names(in text: String, of id: String) -> [String] {
        text.matches(of: #/lamp-media://([^/)]+)/([^)]+)\)/#).filter { $0.1 == id }.map { String($0.2) }
    }

    enum Blocked: CaseIterable {
        case newFolder, oldFolder, file

        /// Root reads a file whatever its permissions.
        static var here: [Blocked] { allCases.filter { $0 != .file || getuid() != 0 } }
    }

    /// The words go at once. Their files stay where they are, and follow when
    /// they can. Another file that took a name meanwhile isn't shown for one.
    @Test(arguments: Blocked.here, [false, true])
    func aFileThatCannotBeCopiedFollowsItsDocument(_ blocked: Blocked, thenTaken: Bool) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescueThenSave(a, b), fm = FileManager.default
            let old = media(a, Self.old), aside = a.root.appendingPathComponent("aside")
            try? fm.removeItem(at: media(a, new))
            switch blocked {
            case .newFolder: try put("in the way", at: media(a, new))
            case .file:
                for name in ["walk-1.png", "talk-1.m4a"] {
                    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: old.appendingPathComponent(name).path)
                }
            // Reached through a link, it isn't taken for the writing's.
            case .oldFolder:
                try fm.moveItem(at: old, to: aside)
                try fm.createSymbolicLink(at: old, withDestinationURL: aside)
            }
            for _ in 0..<2 { try await pass(a) }
            let moved = try #require(try documents(a, new)["Plan.md"])
            #expect(try documents(a, Self.old).isEmpty)
            let names = names(in: moved, of: new)
            #expect(names == ["walk-1.png", "talk-1.m4a"].map { LampMovedWritingMedia.spareName(for: $0, from: Self.old) })
            #expect(moved.contains("(media/\(names[0]))") && moved.contains(link("other", "walk-1.png")))
            #expect(try fm.contentsOfDirectory(atPath: (blocked == .oldFolder ? aside : old).path).count == 2)
            #expect(try await a.library.pendingWritingMoveSourceIDs() == [Self.old])
            #expect(try await a.library.deckSweepRows().awaiting.isEmpty)
            try await pass(b)
            #expect(try documents(b, new) == ["Plan.md": moved])

            switch blocked {
            case .newFolder: try fm.removeItem(at: media(a, new))
            case .file:
                for name in ["walk-1.png", "talk-1.m4a"] {
                    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.appendingPathComponent(name).path)
                }
            case .oldFolder:
                try fm.removeItem(at: old)
                try fm.moveItem(at: aside, to: old)
            }
            if thenTaken { try put("another", at: media(a, new).appendingPathComponent("walk-1.png")) }
            try await pass(a)
            #expect(try documents(a, new) == ["Plan.md": moved])
            var expected = [names[0]: Data("picture".utf8), names[1]: Data("recording".utf8)]
            if thenTaken { expected["walk-1.png"] = Data("another".utf8) }
            #expect(contents(media(a, new)) == expected)
            #expect(!fm.fileExists(atPath: old.path))
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
        }
    }

    /// The kept writing is itself recovered under a new ID before its file came.
    @Test func aFileStillToComeGoesOnWithItsWriting() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let first = try await rescueThenSave(a, b)
            try? FileManager.default.removeItem(at: media(a, first))
            try put("in the way", at: media(a, first))
            try await pass(a)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, first, at: Self.later + 1_000)
            try await a.library.mergePersonalDeletionLedger(ledger)
            try await a.library.applyPersonalDeletionLedger()
            // Its document, as an editor open on it puts it back.
            let text = plan(first, picture: LampMovedWritingMedia.spareName(for: "walk-1.png", from: Self.old))
            try LampWritingDocumentStore(rootURL: a.documentsRoot)
                .write(Data(text.utf8), writingID: first, name: "Plan.md", replacing: try documents(a, first)["Plan.md"].map { Data($0.utf8) })
            let second = try #require(try await a.library.recoverWriting(LampDevotional(
                id: first, moduleID: "gone", moduleName: "Gone", title: "Dawn", content: "After"), savedAt: nil)?.writing.id)
            try? FileManager.default.removeItem(at: media(a, first))
            for _ in 0..<2 { try await pass(a) }
            let gone = try #require(try documents(a, second)["Plan.md"])
            let name = try #require(names(in: gone, of: second).first)
            #expect(contents(media(a, second))[name] == Data("picture".utf8))
            #expect(!FileManager.default.fileExists(atPath: media(a, Self.old).path))
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
        }
    }

    /// How many times a pass reads a file in the old folder or the new.
    func reads(_ a: Client, _ body: () async throws -> Void) async rethrows -> [String] {
        let read = LockedValue<[String]>([])
        try await LampSyncOpenFile.$didDigest.withValue({ url in
            guard url.path.contains("/Media/Devotionals/") else { return }
            read.withLock { $0.append(url.lastPathComponent) }
        }) { try await body() }
        return read.withLock { $0 }.sorted()
    }

    @Test func aMoveThatCannotFinishReadsNoCopyAgain() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescueThenSave(a, b), fm = FileManager.default
            try put("blocked", at: media(a, Self.old).appendingPathComponent("blocked-1.png"))
            let inTheWay = ["blocked-1.png", LampMovedWritingMedia.spareName(for: "blocked-1.png", from: Self.old)]
                .map { media(a, new).appendingPathComponent($0) }
            for folder in inTheWay { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
            try await pass(a)
            #expect(try documents(a, new) == ["Plan.md": plan(new)])
            #expect(try await reads(a) { for _ in 0..<2 { try await pass(a) } } == [])
            // Another date is a reason to look.
            let copy = media(a, new).appendingPathComponent("talk-1.m4a")
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: copy.path)
            #expect(try await reads(a) { try await pass(a) } == ["talk-1.m4a", "talk-1.m4a"])
            #expect(contents(media(a, Self.old)).count == 3)
            for folder in inTheWay { try fm.removeItem(at: folder) }
            // Before the originals go, each copy not made now is read beside its own.
            #expect(try await reads(a) { try await pass(a) } == ["talk-1.m4a", "talk-1.m4a", "walk-1.png", "walk-1.png"])
            #expect(contents(media(a, new)).count == 3 && !fm.fileExists(atPath: media(a, Self.old).path))
        }
    }

    /// Neither a link nor the end of the old folder rests on size and date.
    @Test func aFileThatOnlyLooksLikeTheCopyIsNotTakenForIt() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescueThenSave(a, b)
            try put("unnamed", at: media(a, Self.old).appendingPathComponent("early-1.png"))
            let date = Date(timeIntervalSince1970: 1_000)
            for (name, other) in [("walk-1.png", "PICTURE"), ("early-1.png", "UNNAMED")] {
                try put(other, at: media(a, new).appendingPathComponent(name))
                for id in [Self.old, new] {
                    try FileManager.default.setAttributes(
                        [.modificationDate: date], ofItemAtPath: media(a, id).appendingPathComponent(name).path)
                }
            }
            try await pass(a)
            let walk = LampMovedWritingMedia.spareName(for: "walk-1.png", from: Self.old)
            let early = LampMovedWritingMedia.spareName(for: "early-1.png", from: Self.old)
            #expect(try documents(a, new) == ["Plan.md": plan(new, picture: walk)])
            #expect(contents(media(a, new)).mapValues { String(decoding: $0, as: UTF8.self) } == [
                "walk-1.png": "PICTURE", walk: "picture", "early-1.png": "UNNAMED", early: "unnamed", "talk-1.m4a": "recording",
            ])
            #expect(!FileManager.default.fileExists(atPath: media(a, Self.old).path))
        }
    }

    @Test func aPictureAddedDuringTheMoveIsCopiedByTheNext() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescueThenSave(a, b)
            let added = media(a, Self.old).appendingPathComponent("added-1.png")
            try await LampLibrary.$afterMoveLook.withValue({ try? Data("added".utf8).write(to: added) }) {
                try await pass(a)
            }
            #expect(contents(media(a, Self.old))["added-1.png"] == Data("added".utf8))
            #expect(try await a.library.pendingWritingMoveSourceIDs() == [Self.old])
            try await pass(a)
            #expect(contents(media(a, new))["added-1.png"] == Data("added".utf8))
            #expect(!FileManager.default.fileExists(atPath: media(a, Self.old).path))
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
        }
    }

    // MARK: The links

    @Test func onlyLinksToTheOldFolderChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = LampRescueFiles(root: root, staging: root.appendingPathComponent("staging"))
        func moved(_ data: Data, from old: String) -> Data {
            LampMovedWritingMedia(from: old, to: "new", using: files) { [] }.document(data).data
        }
        func moved(_ text: String, from old: String = "Caf\u{e9}") -> String {
            String(decoding: moved(Data(text.utf8), from: old), as: UTF8.self)
        }
        // Every spelling that the disk takes for the old folder.
        for owner in ["Caf\u{e9}", "Cafe\u{301}", "CAF\u{c9}", "Caf%C3%A9"] {
            #expect(moved("![A](\(link(owner, "a.png")))") == "![A](\(link("new", "a.png")))")
        }
        for text in [
            "![A](\(link("Cafe", "a.png")))", "![A](\(link("other", "a.png")))", "lamp-media://Caf\u{e9}",
            "lamp-media://Caf\u{e9})/a.png", "![A](media/a.png)", "https://a.org/Caf\u{e9}/a.png", "", "Words\r\n",
        ] { #expect(Data(moved(text).utf8) == Data(text.utf8)) }
        #expect(LampMovedWritingMedia(from: "old", to: "new", using: files) { [] }.document(Data("Words".utf8)).change == nil)
        // Not UTF-8: the rest of its bytes stay as they are.
        let caption = Data([0x21, 0x5b, 0xe9, 0xff, 0x5d, 0x28]), end = Data([0x29, 0x0d, 0x0a, 0xc3])
        #expect(moved(caption + Data(link("old", "a.png").utf8) + end, from: "old")
            == caption + Data(link("new", "a.png").utf8) + end)
        let wide = try #require("![A](\(link("old", "a.png")))".data(using: .utf16))
        #expect(moved(wide, from: "old") == wide)
    }

    enum OldFolder: CaseIterable {
        /// Listed and copied; reached through a link, so not listed, though a
        /// file in it can be looked for; or closed to any look.
        case readable, linked, closed

        static var here: [OldFolder] { allCases.filter { $0 != .closed || getuid() != 0 } }
    }

    /// Documents made of links and words, so what each must become is known.
    /// Whatever follows a name, only the host and a file's exact name change.
    @Test(arguments: OldFolder.here, [false, true])
    func onlyTheHostAndAFilesNameChange(_ state: OldFolder, taken: Bool) throws {
        struct Seeded: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state &+= 0x9E37_79B9_7F4A_7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return z ^ (z >> 31)
            }
        }
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folders = root.appendingPathComponent("Media/Devotionals"), old = folders.appendingPathComponent("old")
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.path)
            try? fm.removeItem(at: root)
        }
        let held = ["pic.png", "Old map (1).png", "caf\u{e9}.png", "Bob's walk.png", "map(2).png", "a&b.png", "talk"]
        let gone = ["gone.png", "Old (9).png"]
        for name in held { try put("ours \(name)", at: old.appendingPathComponent(name)) }
        let others: Set<String> = taken ? ["pic.png", "Old map (1).png", "map(2).png", "gone.png"] : []
        for name in others { try put("another \(name)", at: folders.appendingPathComponent("new").appendingPathComponent(name)) }
        switch state {
        case .readable: break
        case .linked:
            try fm.moveItem(at: old, to: root.appendingPathComponent("aside"))
            try fm.createSymbolicLink(at: old, withDestinationURL: root.appendingPathComponent("aside"))
        case .closed: try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: old.path)
        }
        let media = LampMovedWritingMedia(
            from: "old", to: "new", using: LampRescueFiles(root: root, staging: root.appendingPathComponent("staging"))) { [] }
        #expect(media.isComplete == (state == .readable))
        func expected(_ name: String) -> String? {
            let isRenamed = switch state {
            case .readable: held.contains(name) && others.contains(name)
            case .linked: held.contains(name) || others.contains(name)
            case .closed: others.contains(name)
            }
            return isRenamed ? LampMovedWritingMedia.spareName(for: name, from: "old") : nil
        }

        var random = Seeded(state: 0x1890)
        let around = [
            ("![A](", ")"), ("![A](", " \"The old map\")"), ("![A](", " 'Map (1890)')"), ("![A](<", ">)"),
            ("![A](<", "> \"The (old) map\")"), ("<img src=\"", "\" alt=\"Map (1890)\">"), ("<img src='", "' alt='Map'>"),
            ("See ", " for the map (1890)."), ("(see ", ")"), ("At ", "\nThen (1)."), ("At ", "\r\n"), ("[A](", ") (and more)"),
        ]
        let words = [Data(" ".utf8), Data("\n".utf8), Data("Dawn (1890) \"of\" <b>it</b>. ".utf8), Data([0xff, 0x20, 0xc3]),
                     Data("\u{5d0}\u{5d5}\u{5e8} ".utf8), Data("old/pic.png ".utf8), Data("![B](media/) ".utf8)]
        for _ in 0..<400 {
            var before = Data(), after = Data()
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                let word = words.randomElement(using: &random)!
                before += word; after += word
                let name = (held + gone).randomElement(using: &random)!
                let spelled = Bool.random(using: &random) ? name
                    : name.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
                let (open, close) = around.randomElement(using: &random)!
                let isLast = Int.random(in: 0..<8, using: &random) == 0
                switch Int.random(in: 0..<4, using: &random) {
                case 0:
                    let link = open + "lamp-media://other/" + spelled + close
                    before += Data(link.utf8); after += Data(link.utf8)
                case 1 where open.hasSuffix("](") || open.hasSuffix("](<"):
                    before += Data((open + "media/" + spelled + close).utf8)
                    after += Data((open + "media/" + (expected(name) ?? spelled) + close).utf8)
                default:
                    let host = ["old", "OLD", "%6Fld"].randomElement(using: &random)!
                    before += Data((open + "lamp-media://\(host)/" + spelled + (isLast ? "" : close)).utf8)
                    after += Data((open + "lamp-media://new/" + (expected(name) ?? spelled) + (isLast ? "" : close)).utf8)
                }
                if isLast { break }
            }
            let result = media.document(before).data
            guard result == after else {
                Issue.record("\(String(decoding: before, as: UTF8.self))\n-- became --\n\(String(decoding: result, as: UTF8.self))")
                return
            }
        }
    }

    /// Whether the disk tells `Map.png` from `map.png`.
    nonisolated static let diskTellsCaseApart: Bool = {
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("case-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: probe) }
        return FileManager.default.createFile(atPath: probe.path, contents: nil)
            && !FileManager.default.fileExists(atPath: probe.path.uppercased().replacingOccurrences(
                of: probe.deletingLastPathComponent().path.uppercased(), with: probe.deletingLastPathComponent().path))
    }()

    @Test(.enabled(if: diskTellsCaseApart && getuid() != 0))
    func filesWhoseNamesOnlyThisDiskTellsApartAreEachCopied() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let folders = root.appendingPathComponent("Media/Devotionals"), old = folders.appendingPathComponent("old")
        let words = ["Map.png": "one", "map.png": "two", "Cafe\u{301}.png": "three", "caf\u{e9}.png": "four"]
        for (name, text) in words { try put(text, at: old.appendingPathComponent(name)) }
        try #require(try fm.contentsOfDirectory(atPath: old.path).count == 4)
        func media(_ documents: [Data] = []) -> LampMovedWritingMedia {
            LampMovedWritingMedia(from: "old", to: "new", using: LampRescueFiles(
                root: root, staging: root.appendingPathComponent("staging"))) { documents }
        }
        func shown(_ name: String, _ media: LampMovedWritingMedia) throws -> String? {
            let moved = String(decoding: media.document(Data("![A](\(link("old", name)))".utf8)).data, as: UTF8.self)
            let file = try #require(names(in: moved, of: "new").first)
            return (try? Data(contentsOf: folders.appendingPathComponent("new/\(file)"))).map { String(decoding: $0, as: UTF8.self) }
        }
        for unreadable in ["Map.png", "Cafe\u{301}.png"] {
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: old.appendingPathComponent(unreadable).path)
        }
        let first = media()
        first.proveCopies()
        #expect(!first.isComplete && !first.canClear())
        #expect(try shown("map.png", first) == "two" && shown("Map.png", first) == nil)
        #expect(try shown("caf\u{e9}.png", first) == "four" && shown("Cafe\u{301}.png", first) == nil)
        for name in words.keys { try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.appendingPathComponent(name).path) }
        let second = media(words.keys.map { first.document(Data("![A](\(link("old", $0)))".utf8)).data })
        second.proveCopies()
        #expect(second.canClear())
        for (name, text) in words { #expect(try shown(name, second) == text) }
    }

    /// Both have a document of one name. The later rescue's own keeps it,
    /// whichever move was written down last.
    @Test(arguments: [false, true])
    func aWritingsOwnDocumentsGoBeforeTheOnesItWasStillToBeGiven(lateSave: Bool) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let first = try await rescue(a, b)
            try await settle(a, b, rounds: 1)
            var ledger = LampPersonalDeletionLedger()
            ledger.recordDeletion(.devotional, first, at: Self.later + 1_000)
            try await a.library.mergePersonalDeletionLedger(ledger)
            try await a.library.applyPersonalDeletionLedger()
            let second = try #require(try await a.library.recoverWriting(LampDevotional(
                id: first, moduleID: "gone", moduleName: "Gone", title: "Dawn", content: "After"), savedAt: nil)?.writing.id)
            try put("earlier", at: workspace(a, Self.old).appendingPathComponent("Plan.md"))
            try put("own", at: workspace(a, first).appendingPathComponent("Plan.md"))
            try await database(a).write { db in
                try db.execute(sql: "DELETE FROM writing_file_moves")
                for old in lateSave ? [first, Self.old] : [Self.old, first] {
                    try db.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES (?, ?)", arguments: [old, second])
                }
            }
            for _ in 0..<2 { try await pass(a) }
            let moved = try documents(a, second)
            #expect(moved["Plan.md"] == "own")
            #expect(moved.count == 2 && moved.values.contains("earlier"))
        }
    }

    // MARK: Marks

    /// A mark over a picture covers it still, can still be put back, and one
    /// past it is at its own copy of a repeated word.
    @Test(arguments: [true, false], [true, false])
    func marksOverALinkGoWithIt(adding: Bool, cutShort: Bool) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescueThenSave(a, b)
            let turn = UUID(), at = Date(timeIntervalSince1970: 1_000)
            let own = link(Self.old, "walk-1.png")
            let first = "![First](\(own))\n\nOne.\n\n"
            let shown = "![Dawn](\(own))", none = "Nothing here."
            let before = first + (adding ? none : shown) + "\n\nlight light light"
            let after = first + (adding ? shown : none) + "\n\nlight light bright light"
            let review = LampWritingReview(writingID: Self.old, document: "Plan.md")
                .markingAssistantChange(from: before, to: after, turnID: turn, at: at)
            let picture = try #require(review.restorable(in: after).first)
            try #require((adding ? picture.words : picture.restored).contains(own))
            try #require(review.located(in: after).count == 2)
            let folder = workspace(a, Self.old).appendingPathComponent("Plan.md")
            try Data(after.utf8).write(to: folder)
            let store = LampWritingReviewStore(rootURL: a.library.rootURL)
            try store.save(review)
            if cutShort {
                struct Stop: Error {}
                await LampSyncWritingFiles.$afterCopy.withValue({ _ in throw Stop() }) {
                    _ = try? await a.pass(syncsWorkspaceFiles: true, openWritings: Self.nobody)
                }
            }
            try await pass(a)
            func relinked(_ text: String) -> String { text.replacingOccurrences(of: "//\(Self.old)/", with: "//\(new)/") }
            #expect(try documents(a, new) == ["Plan.md": relinked(after)])
            let moved = try store.review(writingID: new, document: "Plan.md")
            func words(_ review: LampWritingReview, in text: String) -> [String] {
                review.located(in: text).flatMap(\.ranges).map { (text as NSString).substring(with: $0) }
            }
            #expect(words(moved, in: relinked(after)) == words(review, in: after).map(relinked))
            func versions(_ review: LampWritingReview) -> [UUID: Int] {
                Dictionary(uniqueKeysWithValues: review.marks.map { ($0.id, $0.version) })
            }
            #expect(versions(moved) == versions(review))
            #expect(moved.marks.flatMap(\.pieces).allSatisfy { $0.anchoredIn == LampWritingReview.digest(of: relinked(after)) })
            let there = try #require(moved.restorable(in: relinked(after)).first)
            #expect(there.words == relinked(picture.words) && there.restored == relinked(picture.restored))
            #expect(moved.restorable(in: relinked(after)).count == review.restorable(in: after).count)
            #expect(try store.reviewed().allSatisfy { $0.writingID == new })
        }
    }

    // MARK: The save a move carries

    /// The writing was kept under a new ID while a window was open on it. That
    /// one is deleted before the window closes, with a document saved since.
    @Test(arguments: [true, false])
    func aWaitingMoveToADeletedWritingLetsItsDocumentGo(anotherIsKept: Bool) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let kept = anotherIsKept ? try await rescue(a, b) : nil
            let new: String
            if kept == nil {
                new = try await rescue(a, b, open: { [Self.old] })
            } else {
                new = try #require(try await a.library.recoverWriting(draft(), savedAt: nil)?.writing.id)
                try await database(a).write {
                    try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES (?, ?)", arguments: [Self.old, new])
                }
            }
            #expect(try await a.library.pendingWritingMoveSourceIDs() == [Self.old])
            #expect(try write("Late", at: Self.later, a) == .awaitsItsWriting)
            try await a.library.deletePersonalDevotional(id: new)
            for _ in 0..<2 { try await pass(a) }
            #expect(try documents(a, kept ?? Self.old) == ["later.md": "Late"] && documents(a, new).isEmpty)
            #expect(try await a.library.deckSweepRows().awaiting == (kept == nil ? [Self.old] : []))
            #expect(try await a.library.pendingWritingMoveSourceIDs().isEmpty)
        }
    }

    /// The other Mac deletes the kept writing, and this one hears of it after
    /// the document has moved there.
    @Test(arguments: [-1_000, 1_000] as [Int64])
    func aLateDocumentKeepsItsWritingFromAnEarlierDeletion(deletedAfterTheSave offset: Int64) async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescue(a, b)
            try await settle(a, b, rounds: 2)
            try #require(try await b.library.heldWriting(id: new) != nil)
            #expect(try write("Late", at: Self.later, a) == .awaitsItsWriting)
            try await LampLibrary.$fixedMilliseconds.withValue(Self.later + offset) {
                try await b.library.deletePersonalDevotional(id: new)
            }
            for client in [a, b] { try await pass(client) }
            // This one can hear of the deletion as it sends the document, and
            // finds the server's copy gone.
            _ = try await a.pass(syncsWorkspaceFiles: true, openWritings: Self.nobody)
            #expect(try await (a.library.heldWriting(id: new) != nil) == (offset < 0))
            #expect(try documents(a, new) == (offset < 0 ? ["later.md": "Late"] : [:]))
            try await settle(a, b)
            #expect(try await (b.library.heldWriting(id: new) != nil) == (offset < 0))
        }
    }

    /// Stopped after its documents had moved, a move still has the time to pass on.
    @Test func aWaitLastsUntilItsMoveHasPassedItOn() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            let new = try await rescue(a, b)
            try await settle(a, b, rounds: 1)
            #expect(try write("Late", at: Self.later, a) == .awaitsItsWriting)
            try FileManager.default.removeItem(at: workspace(a, Self.old).appendingPathComponent("later.md"))
            try await database(a).write {
                try $0.execute(sql: "INSERT INTO writing_file_moves (old_id, new_id) VALUES (?, ?)", arguments: [Self.old, new])
            }
            LampAbsentWritings.endWaitsForNothing(
                inLibraryAt: a.library.rootURL, files: LampSyncWritingFiles(libraryRoot: a.library.rootURL))
            #expect(try await a.library.deckSweepRows().awaiting == [Self.old])
            try await pass(a)
            #expect(try await a.library.deckSweepRows().awaiting.isEmpty)
            let entry = try await database(a).read { try LampPersonalLedgerStore.entry($0, .devotional, new) }
            #expect(entry?.presentSince == Self.later)
        }
    }

    // MARK: The links' tables

    @Test func aLibraryWithTheTablesAndNoTriggerGetsIt() async throws {
        try await withMacs(furnished: false) { a, b, _, _ in
            _ = try await rescue(a, b)
            try await settle(a, b, rounds: 1)
            let before = try await links(a)
            try #require(before.map(\.complete) == [true])
            try await a.library.savePersonalDevotional(LampDevotional(
                id: "back", moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dusk", content: "Mine"))
            // As one stored again while no trigger was there to see it.
            try await database(a).write {
                try $0.execute(sql: """
                    DROP TRIGGER copied_writing_stored;
                    INSERT INTO writing_workspace_copies (old_id, new_id) VALUES ('back', 'x')
                    """)
            }
            let library = LampLibrary(rootURL: a.library.rootURL, movesWritingFiles: true)
            try #require(try await library.heldWriting(id: "back") != nil)
            #expect(try await links(a) == before)
            try await library.savePersonalDevotional(LampDevotional(
                id: Self.old, moduleID: LampPersonalModule.writing.id, moduleName: "My Writing", title: "Dawn", content: "Back"))
            #expect(try await links(a).isEmpty)
        }
    }
}
