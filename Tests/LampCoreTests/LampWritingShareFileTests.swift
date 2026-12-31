import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

private extension LampLibrary {
    func addSharedWriting(
        from url: URL, newID: @Sendable () -> String = { UUID().uuidString }
    ) throws -> SharedWritingAddition {
        let file = try #require(try LampWritingShareFile.open(url))
        return try addSharedWriting(file, newID: newID)
    }

    /// As the Mac exports one of My Writing, over what is there when it asks.
    @discardableResult
    func exportSharedWriting(id: String, to url: URL, now: Date = Date()) throws -> LampBuiltExport {
        let there = try? LampFileIdentity(regularFileAt: url)
        let built = try buildSharedWriting(
            #require(try personalDevotional(id: id)), in: url.deletingLastPathComponent(), now: now)
        defer { built.remove() }
        try built.place(at: url, replacing: there)
        return built
    }
}

private extension LampWritingShareFile {
    static func isOne(_ url: URL) throws -> Bool { try open(url) != nil }
}

/// One writing shared as a file: opening what the phone writes, or what a
/// stranger wrote, and writing what the phone opens.
struct LampWritingShareFileTests {
    private struct Fixture {
        let root: URL
        let library: LampLibrary
        var libraryRoot: URL { root.appendingPathComponent("Library") }

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-shared-writing-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func file(_ data: Data, _ name: String = "Shared.lamp") throws -> URL {
            let url = root.appendingPathComponent(name)
            try data.write(to: url)
            return url
        }

        func media(_ id: String) -> URL { libraryRoot.appendingPathComponent("Media/Devotionals/\(id)") }

        func attach(_ name: String, _ words: String, to id: String) throws {
            try FileManager.default.createDirectory(at: media(id), withIntermediateDirectories: true)
            try Data(words.utf8).write(to: media(id).appendingPathComponent(name))
        }

        func mediaFiles() throws -> [String] {
            let folder = libraryRoot.appendingPathComponent("Media")
            return (FileManager.default.subpaths(atPath: folder.path) ?? []).filter {
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path, isDirectory: &isFolder)
                    && !isFolder.boolValue
            }.sorted()
        }

        /// Everything beside the library, which no file may add to.
        func outside() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        }

        func everything() -> Set<String> { Set(FileManager.default.subpaths(atPath: root.path) ?? []) }

        @discardableResult
        func save(
            _ id: String, _ content: String, title: String = "Dawn", footnotes: String? = nil, mediaJSON: String? = nil,
            contentJSON: String? = nil
        ) async throws -> LampDevotional {
            let mine = LampPersonalModule.writing
            return try await library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: mine.id, moduleName: mine.name, title: title, content: content,
                contentJSON: contentJSON, footnotes: footnotes, mediaJSON: mediaJSON
            ))
        }
    }

    // MARK: A file as a stranger could make it

    private struct Entry {
        let path: String
        var data: Data
        var deflate = false
        var encrypted = false
        var method: Int?
        var declared: Int?
        /// What it held when its checksum was made.
        var once: Data?

        init(_ path: String, _ words: String) { (self.path, data) = (path, Data(words.utf8)) }
        init(_ path: String, _ data: Data) { (self.path, self.data) = (path, data) }
        func with(_ change: (inout Entry) -> Void) -> Entry { var copy = self; change(&copy); return copy }
    }

    /// Names are UTF-8 and unmarked, as the phone writes them.
    private func zip(_ entries: [Entry]) throws -> Data {
        var archive = Data(), directory = Data()
        func put(_ value: Int, _ width: Int, _ data: inout Data) {
            for byte in 0..<width { data.append(UInt8(value >> (8 * byte) & 0xFF)) }
        }
        for entry in entries {
            let stored = entry.deflate ? try LampZlib.compress(entry.data) : entry.data
            let name = Data(entry.path.utf8), offset = archive.count
            var crc = LampCRC32()
            (entry.once ?? entry.data).withUnsafeBytes { crc.update($0) }
            func fields(_ data: inout Data) {
                put(20, 2, &data); put(entry.encrypted ? 1 : 0, 2, &data)
                put(entry.method ?? (entry.deflate ? 8 : 0), 2, &data); put(0, 4, &data); put(Int(crc.value), 4, &data)
                put(stored.count, 4, &data); put(entry.declared ?? entry.data.count, 4, &data)
                put(name.count, 2, &data); put(0, 2, &data)
            }
            put(0x0403_4B50, 4, &archive); fields(&archive)
            archive.append(name); archive.append(stored)
            put(0x0201_4B50, 4, &directory); put(20, 2, &directory); fields(&directory)
            put(0, 10, &directory); put(offset, 4, &directory)
            directory.append(name)
        }
        let start = archive.count
        archive.append(directory)
        put(0x0605_4B50, 4, &archive); put(0, 4, &archive)
        put(entries.count, 2, &archive); put(entries.count, 2, &archive)
        put(directory.count, 4, &archive); put(start, 4, &archive); put(0, 2, &archive)
        return archive
    }

    private func document(
        id: String = "theirs", _ text: String, media: [[String: Any]] = [], content: Any? = nil,
        extra: [String: Any] = [:]
    ) throws -> Data {
        var writing: [String: Any] = [
            "meta": ["schemaVersion": "1.0", "id": id, "type": "devotional", "title": "Shared"],
            "content": content ?? [["type": "paragraph", "content": ["text": text]]],
        ]
        if !media.isEmpty { writing["media"] = media }
        writing.merge(extra) { $1 }
        return try JSONSerialization.data(withJSONObject: ["version": 2, "exportDate": 1.5, "devotional": writing] as [String: Any])
    }

    private func picture(_ id: String, _ filename: String, type: String = "image") -> [String: Any] {
        ["id": id, "type": type, "filename": filename, "mimeType": "image/png"]
    }

    // MARK: Opening

    private func phoneFile(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/SharedWriting/\(name)")
    }

    @Test func opensThePhonesWordsAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let added = try await fixture.library.addSharedWriting(from: phoneFile("plain.lamp"))
        let writing = added.writing
        #expect(added.mediaAdded == 0 && added.mediaLeftOut == 0 && !added.alreadyHere)
        #expect(writing.id != "5B1C7E0A-6D0F-4B57-9F0B-3E4A1C2D5E6F" && UUID(uuidString: writing.id) != nil)
        #expect(writing.moduleID == LampPersonalModule.writing.id && writing.isEditable)
        #expect(writing.title == "Walking by Faith" && writing.subtitle == "A morning reflection")
        #expect(writing.author == "John Smith" && writing.date == "2026-12-30" && writing.tags == ["faith", "prayer"])
        #expect(writing.category == "reflection" && writing.seriesName == "Advent" && writing.seriesOrder == 2)
        #expect(writing.keyScriptures.map(\.startReference) == [43_003_016] && writing.summary == "Trust before sight.")
        #expect(writing.displayMarkdown
            == "## The road\n\nRead: [John 3:16](lampbible://verse/43003016) first.\n\n- Wait\n- Walk\n\n> Be still.")
        // Dated now, not as the file is.
        #expect(try #require(writing.created).timeIntervalSince1970 > 1_766_000_100)
        #expect(try #require(writing.lastModified).timeIntervalSince1970 > 1_766_000_100)
        #expect(try await fixture.library.personalDevotionals() == [writing])
    }

    @Test func opensThePhonesPictureAndRecording() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let added = try await fixture.library.addSharedWriting(from: phoneFile("with-media.lamp"))
        let id = added.writing.id
        #expect(added.mediaAdded == 2 && added.mediaLeftOut == 0)
        #expect(added.writing.content == """
            # Morning

            ![The Mount of Olives](media/picture-1)

            Words between.

            [A prayer](media/recording-1)
            """)
        #expect(added.writing.mediaReferences.map(\.filename) == ["Ölberg.png", "prayer.m4a"])
        #expect(added.writing.mediaReferences.first?.alt == "The Mount of Olives")
        #expect(try Data(contentsOf: fixture.media(id).appendingPathComponent("prayer.m4a")) == Data("A recording of a prayer.".utf8))
        #expect(try Data(contentsOf: fixture.media(id).appendingPathComponent("Ölberg.png")).starts(with: [0x89, 0x50]))
        #expect(try fixture.mediaFiles().count == 2)
        #expect(try await fixture.library.pictureFault(ofWriting: id, inModule: added.writing.moduleID) == nil)
    }

    @Test func opensAnArchiveMadeFromAFolderWithItsFilesDeflated() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let words = try document("![Hill](media/p)", media: [picture("p", "Ölberg.png")])
        let file = try fixture.file(zip([
            Entry("Shared/", ""), Entry("Shared/devotional.json", words).with { $0.deflate = true },
            Entry("Shared/media/Ölberg.png", "hill hill hill hill").with { $0.deflate = true },
            Entry("media/Ölberg.png", "another folder's"),
        ]))
        let added = try await fixture.library.addSharedWriting(from: file)
        #expect(added.mediaAdded == 1 && added.mediaLeftOut == 0)
        #expect(try Data(contentsOf: fixture.media(added.writing.id).appendingPathComponent("Ölberg.png"))
            == Data("hill hill hill hill".utf8))
    }

    /// The names are the file's own, so each is looked up and never followed.
    @Test(arguments: [
        "../x.png", "../../../../x.png", "ROOT/x.png", "a/b.png", ".hidden", "..", "a\\b.png",
        String(repeating: "x", count: 256),
    ])
    func leavesOutAFileWhoseNameIsAPath(name: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let name = name.replacingOccurrences(of: "ROOT", with: fixture.root.path)
        let words = try document("![Bad](media/bad) ![Good](media/good)",
                                 media: [picture("bad", name), picture("good", "good.png")])
        let file = try fixture.file(zip([
            Entry("devotional.json", words), Entry("media/" + name, "bad"), Entry(name, "bad"),
            Entry("media/good.png", "good"),
        ]))
        // The library's own files are there once it holds a writing.
        _ = try await fixture.library.addSharedWriting(from: phoneFile("plain.lamp"))
        let before = fixture.everything()
        let added = try await fixture.library.addSharedWriting(from: file)
        let folder = "Library/Media/Devotionals/\(added.writing.id)"
        #expect(fixture.everything().subtracting(before).subtracting(["Library/Media", "Library/Media/Devotionals"])
            == [folder, folder + "/good.png"])
        #expect(added.mediaAdded == 1 && added.mediaLeftOut == 1)
        #expect(added.writing.content == "Bad ![Good](media/good)")
        #expect(added.writing.mediaReferences.map(\.id) == ["good"])
        #expect(try fixture.mediaFiles() == ["Devotionals/\(added.writing.id)/good.png"])
    }

    @Test func takesTheFirstOfTwoFilesWithOneNameAndNothingUnnamed() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.file(zip([
            Entry("devotional.json", document("![P](media/p)", media: [picture("p", "p.png")])),
            Entry("media/p.png", "first"), Entry("media/p.png", "second"), Entry("media/unnamed.png", "unnamed"),
        ]))
        let added = try await fixture.library.addSharedWriting(from: file)
        #expect(try fixture.mediaFiles() == ["Devotionals/\(added.writing.id)/p.png"])
        #expect(try Data(contentsOf: fixture.media(added.writing.id).appendingPathComponent("p.png")) == Data("first".utf8))
    }

    @Test func leavesOutANameTheDiskTakesForAnother() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.file(zip([
            Entry("devotional.json", document("![One](media/1) ![Two](media/2)",
                                              media: [picture("1", "P.png"), picture("2", "p.png")])),
            Entry("media/P.png", "one"), Entry("media/p.png", "two"),
        ]))
        let added = try await fixture.library.addSharedWriting(from: file)
        #expect(added.writing.content == "![One](media/1) Two" && added.mediaLeftOut == 1)
        #expect(try fixture.mediaFiles() == ["Devotionals/\(added.writing.id)/P.png"])
    }

    @Test func countsAnEncryptedFileAsMissing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.file(zip([
            Entry("devotional.json", document("![P](media/p)", media: [picture("p", "p.png")])),
            Entry("media/p.png", "locked").with { $0.encrypted = true },
        ]))
        let added = try await fixture.library.addSharedWriting(from: file)
        #expect(added.mediaLeftOut == 1 && added.writing.content == "P")
        #expect(try fixture.mediaFiles().isEmpty)
    }

    private enum Refused: String, CaseIterable, Sendable {
        case oversizeFile, oversizeTogether, tooManyFiles, longDocument, longWords
        case truncated, unreadableWords, unreadablePicture, changedPicture, changedWords, noWriting, nothingWritten
    }

    @Test(arguments: Refused.allCases) private func refusesAndAddsNothing(_ refused: Refused) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let words = Entry("devotional.json", try document("![P](media/p)", media: [picture("p", "p.png")]))
        let picture = Entry("media/p.png", "picture")
        let long = try document(String(repeating: "x", count: 17 << 20))
        let data: Data = switch refused {
        case .oversizeFile: try zip([words, picture.with { $0.declared = 257 << 20 }])
        case .oversizeTogether: try zip([words] + (0..<5).map { index in
            Entry("media/\(index)", "x").with { $0.declared = 250 << 20 }
        })
        case .tooManyFiles: try zip([words] + (0...1_000).map { Entry("media/\($0)", "x") })
        case .longDocument: try zip([Entry("devotional.json", long)])
        case .longWords: long
        case .truncated: try zip([words, picture]).dropLast(30)
        case .unreadableWords: try zip([Entry("devotional.json", "{\"devotional\":")])
        // Found once the folder is made, with an earlier file in it.
        case .unreadablePicture: try zip([
            Entry("devotional.json", document(
                "![A](media/a) ![P](media/p)", media: [self.picture("a", "a.png"), self.picture("p", "p.png")])),
            Entry("media/a.png", "a"), picture.with { $0.method = 12 },
        ])
        case .changedPicture: try zip([words, picture.with { $0.once = Data("pictures".utf8) }])
        case .changedWords: try zip([words.with { $0.once = Data("{}".utf8) }, picture])
        case .noWriting: try zip([picture])
        case .nothingWritten: try document(" ", extra: ["meta": ["id": "x", "title": ""]])
        }
        let expected: LampWritingShareFile.ReadError = switch refused {
        case .oversizeFile, .oversizeTogether, .tooManyFiles, .longDocument, .longWords: .tooLarge
        case .truncated, .unreadableWords, .unreadablePicture, .changedPicture, .changedWords: .damaged
        case .noWriting, .nothingWritten: .notAWriting
        }
        let file = try fixture.file(data)
        await #expect(throws: expected) { try await fixture.library.addSharedWriting(from: file) }
        #expect(try await fixture.library.personalDevotionals().isEmpty)
        #expect(FileManager.default.subpaths(atPath: fixture.libraryRoot.appendingPathComponent("Media/Devotionals").path)?
            .isEmpty != false)
    }

    @Test func refusesWithoutRoomForItsFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = phoneFile("with-media.lamp")
        await LampLibrary.$freeSpace.withValue({ _ in (nil, 64 << 20) }) {
            await #expect(throws: LampLibraryError.insufficientSpace) { try await fixture.library.addSharedWriting(from: file) }
        }
        #expect(try await fixture.library.personalDevotionals().isEmpty)
        #expect(try fixture.mediaFiles().isEmpty)
    }

    @Test func openingTwiceAddsTwo() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = try await fixture.library.addSharedWriting(from: phoneFile("with-media.lamp"))
        let second = try await fixture.library.addSharedWriting(from: phoneFile("with-media.lamp"))
        #expect(first.writing.id != second.writing.id)
        #expect(try await fixture.library.personalDevotionals().count == 2)
        #expect(try fixture.mediaFiles().count == 4)
    }

    /// The person's own, saved since or not, in My Writing or a module they
    /// made, is as it was to the byte, and so are its pictures.
    @Test(arguments: [false, true]) func leavesTheirOwnWritingWithItsIDAsItWas(inModule: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let module = inModule ? try await library.createEditableModule(kind: .devotional, name: "Study", id: "study").id
            : LampPersonalModule.writing.id
        let future = Date(timeIntervalSince1970: 1_000_000_000)
        _ = try await library.savePersonalDevotional(LampDevotional(
            id: "theirs", moduleID: module, moduleName: "M", title: "Mine", content: "Edited ![P](lamp-media://theirs/p.png)",
            mediaJSON: #"[{"id":"p","filename":"p.png","type":"image","mimeType":"image/png"}]"#, lastModified: future
        ), preserveLastModified: true)
        try fixture.attach("p.png", "mine", to: "theirs")
        let before = try #require(try await library.heldWriting(id: "theirs"))
        let ledger = try await library.personalDeletionLedger().entry(.devotional, "theirs")
        // Later than theirs, which merging would take.
        var words = try #require(JSONSerialization.jsonObject(with: document(
            "Shared ![P](lamp-media://theirs/p.png)", media: [picture("lamp-media://theirs/p.png", "p.png")]
        )) as? [String: Any])
        var writing = try #require(words["devotional"] as? [String: Any])
        writing["meta"] = ["id": "theirs", "title": "Shared", "lastModified": 4_000_000_000]
        words["devotional"] = writing
        let file = try fixture.file(zip([
            Entry("devotional.json", JSONSerialization.data(withJSONObject: words)), Entry("media/p.png", "shared"),
        ]))
        let added = try await library.addSharedWriting(from: file)
        #expect(added.alreadyHere && added.writing.id != "theirs")
        #expect(added.writing.content == "Shared ![P](media/media-1)")
        #expect(added.writing.mediaReferences.map(\.id) == ["media-1"])
        #expect(try await library.heldWriting(id: "theirs") == before)
        #expect(try await library.personalDeletionLedger().entry(.devotional, "theirs") == ledger)
        #expect(try Data(contentsOf: fixture.media("theirs").appendingPathComponent("p.png")) == Data("mine".utf8))
        #expect(try Data(contentsOf: fixture.media(added.writing.id).appendingPathComponent("p.png")) == Data("shared".utf8))
    }

    @Test func leavesAnInstalledWritingWithItsIDAsItWas() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.root.appendingPathComponent("theirs.lamp")
        _ = try LampModuleCompiler().compile(data: Data(#"""
            {"meta":{"schemaVersion":"1.1","id":"theirs","type":"devotional","title":"Installed","isEditable":false},
             "content":[{"type":"paragraph","content":{"text":"As installed"}}]}
            """#.utf8), sourceFilename: "theirs.json", destinationURL: source)
        #expect(try !LampWritingShareFile.isOne(source))
        let module = try await fixture.library.install(from: source)
        let before = try await fixture.library.devotionals(moduleID: module.id)
        try #require(before.map(\.id) == ["theirs"])
        let added = try await fixture.library.addSharedWriting(from: fixture.file(document("Shared")))
        #expect(added.alreadyHere)
        #expect(try await fixture.library.devotionals(moduleID: module.id) == before)
        #expect(try await fixture.library.personalDevotionals().map(\.content) == ["Shared"])
    }

    @Test func leavesADeletedWritingDeleted() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.save("theirs", "Mine")
        try await fixture.library.deletePersonalDevotional(id: "theirs")
        let entry = try #require(try await fixture.library.writingDeletion(id: "theirs"))
        let added = try await fixture.library.addSharedWriting(from: fixture.file(document("Shared")))
        #expect(!added.alreadyHere)
        #expect(try await fixture.library.writingDeletion(id: "theirs") == entry)
        #expect(try await fixture.library.isWritingDeleted(id: "theirs"))
        #expect(try await fixture.library.personalDevotionals().map(\.id) == [added.writing.id])
    }

    @Test func passesOverAnIDInUse() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.save("taken", "Mine")
        let mine = try await fixture.library.personalDevotional(id: "taken")
        try fixture.attach("prayer.m4a", "mine", to: "taken")
        let ids = Mutable(["taken", "free"])
        let added = try await fixture.library.addSharedWriting(from: phoneFile("with-media.lamp"), newID: { ids.next() })
        #expect(added.writing.id == "free")
        #expect(try await fixture.library.personalDevotional(id: "taken") == mine)
        #expect(try Data(contentsOf: fixture.media("taken").appendingPathComponent("prayer.m4a")) == Data("mine".utf8))
    }

    private final class Mutable: @unchecked Sendable {
        private var values: [String]
        init(_ values: [String]) { self.values = values }
        func next() -> String { values.removeFirst() }
    }

    /// Every way a writing names a file: none is left that leads nowhere, so
    /// sync has nothing to hold back.
    @Test func whatTheFileLacksBecomesItsCaption() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let words = try document("""
            ![Gone](media/gone) ![](media/gone) ![Unlisted](media/unlisted) ![Theirs](lamp-media://other/q.png)
            ![Broken](lamp-media://theirs) [Voice](lamp-media://theirs/v.m4a) ![Kept](media/kept "A title")
            ![Titled](lamp-media://theirs/kept.png "A title") [A page](https://example.org/media/x)
            """, media: [picture("gone", "gone.png"), picture("kept", "kept.png"), picture("film", "film.mov", type: "video")],
            extra: ["summary": "See ![Sum](media/gone)"])
        let file = try fixture.file(zip([
            Entry("devotional.json", words), Entry("media/kept.png", "kept"), Entry("media/film.mov", "film"),
        ]))
        let added = try await fixture.library.addSharedWriting(from: file)
        let id = added.writing.id
        #expect(added.writing.content == """
            Gone [Picture unavailable] Unlisted Theirs
            Broken Voice ![Kept](media/kept "A title")
            ![Titled](media/kept "A title") [A page](https://example.org/media/x)
            """)
        #expect(added.writing.summary == "See Sum")
        #expect(added.writing.mediaReferences.map(\.id) == ["kept"])
        // gone.png, unlisted, the other writing's, the broken link and v.m4a.
        #expect(added.mediaLeftOut == 5 && added.mediaAdded == 1)
        #expect(try await fixture.library.pictureFault(ofWriting: id, inModule: added.writing.moduleID) == nil)
    }

    @Test func blocksWhoseFileIsMissingBecomeTheirCaptions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let link = { (url: String) -> [String: Any] in ["type": "link", "start": 0, "end": 4, "data": ["url": url]] }
        let content: [[String: Any]] = [
            ["type": "image", "mediaId": "kept", "caption": ["text": "Hill"], "alignment": "left"],
            ["type": "image", "mediaId": "gone", "caption": ["text": "Lost"]],
            ["type": "audio", "mediaId": "lamp-media://theirs/gone.m4a"],
            ["type": "image", "mediaId": "lamp-media://theirs/kept.png"],
            ["type": "paragraph", "content": [
                "text": "Here and there", "annotations": [link("media/gone"), link("lamp-media://theirs/kept.png"), link("https://a.b")],
            ]],
        ]
        let file = try fixture.file(zip([
            Entry("devotional.json", document("", media: [picture("kept", "kept.png"), picture("gone", "gone.png")], content: content)),
            Entry("media/kept.png", "kept"),
        ]))
        let added = try await fixture.library.addSharedWriting(from: file)
        let json = try #require(added.writing.contentJSON)
        let blocks = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        #expect(blocks.map { $0["type"] as? String } == ["image", "paragraph", "paragraph", "image", "paragraph"])
        #expect(blocks.map { $0["mediaId"] as? String } == ["kept", nil, nil, "kept", nil])
        #expect(blocks.map { ($0["content"] as? [String: Any])?["text"] as? String }
            == [nil, "Lost", "[Picture unavailable]", nil, "Here and there"])
        let annotations = (blocks[4]["content"] as? [String: Any])?["annotations"] as? [[String: Any]]
        #expect(annotations?.map { ($0["data"] as? [String: Any])?["url"] as? String } == ["media/kept", "https://a.b"])
        #expect(added.mediaLeftOut == 2)
        // The words kept beside the blocks are what sync reads from them.
        #expect(added.writing.content == LampPortableDevotionalContent.plainText(from: json))
        let synced = LampPersonalWritingFile.writing(
            from: try LampPersonalWritingFile.row(for: added.writing, normalizingMediaIn: fixture.libraryRoot))
        #expect(synced.differingAuthoredFields(from: added.writing).isEmpty && !synced.content.contains("gone"))
    }

    @Test func thePhonesOwnTextIsTheBody() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let data = try document("Flattened", content: [["type": "heading", "level": 1, "content": ["text": "Flattened"]]],
                                extra: ["markdownContent": "# As *written*[^1]\n\n[^1]: Why.",
                                        "footnotes": [["id": "1", "content": "Why."]]])
        let writing = try await fixture.library.addSharedWriting(from: fixture.file(data)).writing
        #expect(writing.content == "# As *written*[^1]\n\n[^1]: Why.")
        #expect(writing.contentJSON == nil && writing.footnotes == nil)
    }

    /// A writing the phone keeps as blocks has its footnotes in a list.
    @Test func footnotesKeepTheirLabels() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let notes: [[String: Any]] = [
            ["id": "lewis", "content": "In *Mere Christianity*.\nPage 4."],
            ["id": "2", "content": ["text": "See the hill", "annotations": [
                ["type": "link", "start": 8, "end": 12, "data": ["url": "https://a.b"]],
            ]]],
        ]
        let blocks: [[String: Any]] = [
            ["type": "heading", "level": 1, "content": ["text": "Dawn"]],
            ["type": "paragraph", "content": ["text": "Light[^2] and joy[^lewis]"]],
        ]
        let writing = try await fixture.library.addSharedWriting(
            from: fixture.file(document("", content: blocks, extra: ["footnotes": notes]))).writing
        #expect(writing.footnotes
            == "[^lewis]: In *Mere Christianity*.\n    Page 4.\n\n[^2]: See the [hill](https://a.b)")
        let read = LampDevotionalFootnotes.numbered(content: writing.displayMarkdown, footnotes: writing.footnotes)
        #expect(read.preamble.isEmpty && read.footnotes.map(\.label) == ["2", "lewis"])

        // Beside Markdown, only those it doesn't define itself.
        let own = try await fixture.library.addSharedWriting(from: fixture.file(document("", content: blocks, extra: [
            "footnotes": notes, "markdownContent": "Light[^2] and joy[^lewis]\n\n[^2]: Here.",
        ]))).writing
        #expect(own.footnotes == "[^lewis]: In *Mere Christianity*.\n    Page 4.")
    }

    @Test func saysWhenSyncWillHoldItBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let text = "[Open](lamp-media://other/a.png\nMore (words)"
        let added = try await fixture.library.addSharedWriting(from: fixture.file(document(text)))
        #expect(added.writing.content == text && added.mediaLeftOut == 0)
        #expect(added.fault?.reason == .anotherWriting)
        #expect(added.fault == (try await fixture.library.pictureFault(ofWriting: added.writing.id, inModule: added.writing.moduleID)))
        // One file as a picture and as a link once held a writing back.
        let words = try document("![P](lamp-media://theirs/p.png) [P](lamp-media://theirs/p.png)")
        let both = try await fixture.library.addSharedWriting(
            from: fixture.file(zip([Entry("devotional.json", words), Entry("media/p.png", "p")])))
        #expect(both.fault == nil && both.writing.content == "![P](media/media-1) [P](media/media-1)")
    }

    @Test func aCancelledOneAddsAndWritesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        func cancelled(_ work: @escaping @Sendable () async throws -> Void) async {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await work()
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        let given = try document("Words")
        let words = try fixture.file(given)
        await cancelled { _ = try await library.addSharedWriting(from: words) }
        #expect(try await library.personalDevotionals().isEmpty)

        try await fixture.save("w", "Words")
        try await fixture.save("p", "![P](lamp-media://p/p.png)")
        try fixture.attach("p.png", "p", to: "p")
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        for id in ["w", "p"] {
            await cancelled { try await library.exportSharedWriting(id: id, to: out) }
            // Built, and cancelled as it is put in place.
            let built = try await library.buildSharedWriting(#require(try await library.personalDevotional(id: id)), in: fixture.root)
            await cancelled { try built.place(at: out, replacing: nil) }
            await cancelled { try built.place(at: words, replacing: LampFileIdentity(regularFileAt: words)) }
            built.remove()
        }
        #expect(try fixture.outside() == ["Library", "Shared.lamp"])
        #expect(try Data(contentsOf: words) == given)
    }

    // MARK: Telling one from a module

    @Test func knowsASharedWritingFromAModule() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        func isOne(_ data: Data) throws -> Bool { try LampWritingShareFile.isOne(fixture.file(data)) }
        let words = try document("Words")
        #expect(try isOne(words))
        #expect(try isOne(Data([0xEF, 0xBB, 0xBF, 0x20, 0x0A]) + words))
        #expect(try isOne(zip([Entry("devotional.json", words)])))

        #expect(try !isOne(words.dropLast(1)))
        #expect(try !isOne(Data(#"{"meta":{"id":"x"},"content":[]}"#.utf8)))
        #expect(try !isOne(Data(#"{"devotional":[]}"#.utf8)))
        #expect(try !isOne(Data(#"["devotional"]"#.utf8)))
        #expect(try !isOne(Data("# Words".utf8)))
        #expect(try !isOne(Data(repeating: UInt8(ascii: "x"), count: 17 << 20)))
        #expect(try !isOne(Data()))
        #expect(try !isOne(Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0 &* 167 &+ 13) })))
        #expect(try !LampWritingShareFile.isOne(fixture.root))
        #expect(try !LampWritingShareFile.isOne(fixture.root.appendingPathComponent("absent.lamp")))
        let module = try fixture.file(LampZlib.compress(Data("SQLite format 3".utf8)), "Module.lamp")
        #expect(try !LampWritingShareFile.isOne(module))
    }

    /// Neither is read to find that out.
    @Test(arguments: [("PK\u{3}\u{4}", (1 << 30) + 1), ("{", (16 << 20) + 1)])
    func refusesAFileTooLongForItsKind(start: String, length: UInt64) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let url = try fixture.file(Data(start.utf8))
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: length)
        try file.close()
        #expect(throws: LampWritingShareFile.ReadError.tooLarge) { try LampWritingShareFile.open(url) }
    }

    @Test func namesTheFileByItsTitle() {
        #expect(LampWritingShareFile.filename(titled: "Grace: a/b") == "Grace- a-b.lamp")
        #expect(LampWritingShareFile.filename(titled: " .. ") == "Writing.lamp")
        #expect(LampWritingShareFile.filename(titled: String(repeating: "é", count: 300)).utf8.count <= 255)
    }

    // MARK: Writing

    /// What the phone's 2.0.0 needs of the file, field for field: it takes one
    /// it can't read this way for a writing whose words are the JSON.
    private struct PhoneFile: Decodable {
        struct Writing: Decodable {
            struct Meta: Decodable {
                struct Series: Decodable { let name: String?, order: Int? }
                struct Scripture: Decodable { let sv: Int, ev: Int?, label: String? }
                let schemaVersion: String, id: String, type: String, title: String
                let tags: [String]?, series: Series?, keyScriptures: [Scripture]?, created: Int?, lastModified: Int?
            }
            struct Text: Decodable {
                struct Annotation: Decodable {
                    enum Kind: String, Decodable { case scripture, strongs, greek, hebrew, link, emphasis, quote }
                    let type: Kind, start: Int, end: Int
                }
                let text: String, annotations: [Annotation]?
            }
            struct Item: Decodable { let content: Text, children: [Item]? }
            struct Block: Decodable {
                enum Kind: String, Decodable { case paragraph, list, blockquote, heading, image, audio, table }
                enum List: String, Decodable { case bullet, numbered }
                let type: Kind, content: Text?, level: Int?, listType: List?, items: [Item]?
                struct Table: Decodable { let headers: [String], rows: [[String]] }
                let mediaId: String?, caption: Text?, tableData: Table?
            }
            struct Media: Decodable {
                enum Kind: String, Decodable { case image, audio }
                let id: String, type: Kind, filename: String, mimeType: String
            }
            let meta: Meta, content: [Block], summary: String?, footnotes: [String]?, media: [Media]?
            let markdownContent: String?
        }
        let version: Int, exportDate: Double, devotional: Writing
    }

    /// The phone reads each entry through the central directory, stored, with
    /// its sizes, at the archive's root.
    private func phoneReads(_ url: URL) throws -> (file: PhoneFile, media: [String: Data]) {
        let data = try Data(contentsOf: url)
        guard data.starts(with: [0x50, 0x4B]) else {
            return (try JSONDecoder().decode(PhoneFile.self, from: data), [:])
        }
        let bytes = [UInt8](data)
        let end = bytes.count - 22
        #expect(LampZipArchive.uint32(bytes, end) == 0x0605_4B50)
        var at = Int(LampZipArchive.uint32(bytes, end + 16)), files: [String: Data] = [:]
        for _ in 0..<LampZipArchive.uint16(bytes, end + 10) {
            let record = try LampZipArchive.CentralRecord(bytes, at: at)
            let local = Int(record.localHeaderOffset), size = Int(record.uncompressedSize)
            #expect(record.method == 0 && record.compressedSize == record.uncompressedSize)
            #expect(LampZipArchive.uint32(bytes, local) == 0x0403_4B50)
            #expect(LampZipArchive.uint32(bytes, local + 18) == record.uncompressedSize)
            #expect(LampZipArchive.uint32(bytes, local + 22) == record.uncompressedSize)
            let start = local + 30 + Int(LampZipArchive.uint16(bytes, local + 26) + LampZipArchive.uint16(bytes, local + 28))
            files[String(decoding: record.nameBytes, as: UTF8.self)] = Data(bytes[start..<(start + size)])
            at += record.length
        }
        struct Manifest: Decodable { let version: Int, type: String }
        let about = files.removeValue(forKey: "manifest.json"), words = files.removeValue(forKey: "devotional.json")
        let manifest = try JSONDecoder().decode(Manifest.self, from: #require(about))
        #expect(manifest.version == 2 && manifest.type == "devotional-bundle")
        let file = try JSONDecoder().decode(PhoneFile.self, from: #require(words))
        return (file, files)
    }

    @Test func wordsAloneGoAsJSON() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mine = LampPersonalModule.writing
        _ = try await fixture.library.savePersonalDevotional(LampDevotional(
            id: "w", moduleID: mine.id, moduleName: mine.name, title: "Dawn", subtitle: "Sub", author: "Me",
            date: "2026-12-31", tags: ["a", "b"], category: "talk", seriesName: "Lent", seriesOrder: 2,
            keyScriptures: [LampScriptureLink(text: "John 3:16", startReference: 43_003_016, endReference: nil)],
            summary: "In / short", content: "# Dawn[^a]\n\n*Light*", footnotes: "[^a]: Early."
        ))
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let built = try await fixture.library.exportSharedWriting(id: "w", to: out, now: now)
        #expect(built.url.lastPathComponent == "Dawn.lamp" && !built.isFolder && built.mediaCount == 0 && built.missing == 0)
        // The phone tries a file as a module first, and as a writing only
        // where it doesn't unpack.
        #expect(throws: LampZlib.DecompressionError.invalidData) {
            try LampZlib.decompress(Data(contentsOf: out), to: fixture.root.appendingPathComponent("module.sqlite"))
        }
        let file = try phoneReads(out).file
        #expect(file.version == 1 && file.exportDate == 800_000_000)
        #expect(file.devotional.meta.id == "w" && file.devotional.meta.title == "Dawn")
        #expect(file.devotional.content.map(\.content?.text) == ["# Dawn[^a]\n\n*Light*"])
        #expect(file.devotional.media == nil && file.devotional.markdownContent == nil)
        #expect(file.devotional.footnotes == ["[^a]: Early."])

        let back = try await fixture.library.addSharedWriting(from: out)
        let stored = try #require(try await fixture.library.personalDevotional(id: "w"))
        #expect(back.alreadyHere && back.writing.differingAuthoredFields(from: stored).isEmpty)
        #expect(back.writing.contentJSON == nil)
    }

    @Test func picturesGoInAZip() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        // One listed by ID, one linked by address alone, one taken out of the
        // words and still listed.
        try await fixture.save(
            "w", "![Hill](media/h) [Voice](lamp-media://w/v.m4a) ![Sky](lamp-media://w/Ölberg.png \"Sky\")",
            footnotes: "[^1]: ![Note](lamp-media://w/note.png)",
            mediaJSON: #"[{"id":"h","type":"image","filename":"h.png","mimeType":"image/png","alt":"Hill"},{"id":"o","type":"image","filename":"out.png","mimeType":"image/png"}]"#
        )
        for name in ["h.png", "v.m4a", "Ölberg.png", "note.png", "out.png", "unlisted.png"] {
            try fixture.attach(name, name, to: "w")
        }
        let before = try await fixture.library.personalDevotional(id: "w")
        let out = try fixture.file(Data("An older file".utf8), "Dawn.lamp")
        let built = try await fixture.library.exportSharedWriting(id: "w", to: out)
        #expect(try built.mediaCount == 4 && built.missing == 0 && built.size == Int64(Data(contentsOf: out).count))
        let (file, media) = try phoneReads(out)
        #expect(file.version == 2)
        // As long as the limits were asked about.
        let sizes = media.map { ($0.key, Int64($0.value.count)) }
        let words = LampZipArchive.uint32([UInt8](try Data(contentsOf: out)), 18)
        #expect(try Int64(Data(contentsOf: out).count)
            == LampModuleBundle.storedLength(sizes + [("devotional.json", Int64(words)), ("manifest.json", 40)]))
        #expect(media == [
            "media/h.png": Data("h.png".utf8), "media/v.m4a": Data("v.m4a".utf8),
            "media/Ölberg.png": Data("Ölberg.png".utf8), "media/note.png": Data("note.png".utf8),
        ])
        #expect(file.devotional.media?.map(\.id)
            == ["h", "media-1", "media-2", "media-3"])
        #expect(file.devotional.content.first?.content?.text
            == "![Hill](media/h) [Voice](media/media-1) ![Sky](media/media-2 \"Sky\")")
        #expect(file.devotional.media?.map(\.type) == [.image, .audio, .image, .image])
        #expect(try fixture.outside() == ["Dawn.lamp", "Library"])
        #expect(try await fixture.library.personalDevotional(id: "w") == before)

        let back = try await fixture.library.addSharedWriting(from: out)
        let id = back.writing.id
        #expect(back.mediaAdded == 4 && back.mediaLeftOut == 0)
        #expect(back.writing.content
            == "![Hill](media/h) [Voice](media/media-1) ![Sky](media/media-2 \"Sky\")")
        #expect(back.writing.footnotes == "[^1]: ![Note](media/media-3)")
        #expect(try Data(contentsOf: fixture.media(id).appendingPathComponent("v.m4a")) == Data("v.m4a".utf8))
        #expect(try await fixture.library.pictureFault(ofWriting: id, inModule: back.writing.moduleID) == nil)
    }

    @Test func namesNothingItLacks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.save(
            "w", "![Gone](media/g) ![Theirs](lamp-media://other/q.png) ![Linked](lamp-media://w/link.png) ![Here](media/h)",
            mediaJSON: #"[{"id":"g","type":"image","filename":"g.png","mimeType":"image/png"},{"id":"h","type":"image","filename":"h.png","mimeType":"image/png"},{"id":"o","type":"image","filename":"unlinked.png","mimeType":"image/png"}]"#
        )
        try fixture.attach("h.png", "here", to: "w")
        try fixture.attach("q.png", "theirs", to: "other")
        try FileManager.default.createSymbolicLink(
            at: fixture.media("w").appendingPathComponent("link.png"),
            withDestinationURL: fixture.media("other").appendingPathComponent("q.png")
        )
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        let built = try await fixture.library.exportSharedWriting(id: "w", to: out)
        // Its words don't show unlinked.png, so nothing is missed.
        #expect(built.missing == 3 && built.mediaCount == 1)
        let (file, media) = try phoneReads(out)
        #expect(file.devotional.content.first?.content?.text == "Gone Theirs Linked ![Here](media/h)")
        #expect(file.devotional.media?.map(\.filename) == ["h.png"])
        #expect(media == ["media/h.png": Data("here".utf8)])
    }

    @Test func aWritingKeptAsBlocksGoesAsBlocks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let blocks = #"[{"content":{"annotations":[{"data":{"sv":43003016},"end":4,"start":0,"type":"scripture"}],"text":"Read"},"type":"paragraph"},{"caption":{"text":"Hill"},"mediaId":"h","type":"image"},{"mediaId":"g","type":"audio"},{"mediaId":"lamp-media://w/v.m4a","type":"audio"},{"tableData":{"headers":["A"],"rows":[["1"]]},"type":"table"}]"#
        try await fixture.save(
            "w", "Read", mediaJSON: #"[{"id":"h","type":"image","filename":"h.png","mimeType":"image/png"},{"id":"g","type":"audio","filename":"g.m4a","mimeType":"audio/mp4"}]"#,
            contentJSON: blocks
        )
        try fixture.attach("h.png", "h", to: "w")
        try fixture.attach("v.m4a", "v", to: "w")
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        #expect(try await fixture.library.exportSharedWriting(id: "w", to: out).missing == 1)
        let (file, media) = try phoneReads(out)
        #expect(file.devotional.content.map(\.type) == [.paragraph, .image, .paragraph, .audio, .table])
        #expect(file.devotional.content.first?.content?.annotations?.count == 1)
        #expect(media.keys.sorted() == ["media/h.png", "media/v.m4a"])
        #expect(file.devotional.media?.map(\.id) == ["h", "media-1"])
    }

    /// Either can come from outside: the phone reads a block's words only in
    /// an object, and a body with no blocks is an empty one.
    @Test func blocksGoAsThePhoneReadsThem() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.save("w", "Words", contentJSON: #"[{"type":"paragraph","content":"Words"}]"#)
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        try await fixture.library.exportSharedWriting(id: "w", to: out)
        #expect(try phoneReads(out).file.devotional.content.map(\.content?.text) == ["Words"])

        var root = try #require(JSONSerialization.jsonObject(with: document("")) as? [String: Any])
        var writing = try #require(root["devotional"] as? [String: Any])
        writing["content"] = [Any]()
        root["devotional"] = writing
        let empty = try await fixture.library.addSharedWriting(from: fixture.file(JSONSerialization.data(withJSONObject: root)))
        #expect(empty.writing.content == "" && empty.writing.contentJSON == nil)
    }

    @Test func theFirstOfTwoEntriesWithOneIDIsTheOne() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for name in ["one.png", "two.png"] { try fixture.attach(name, name, to: "w") }
        let list = try JSONSerialization.data(withJSONObject: [picture("p", "one.png"), picture("p", "two.png")])
        try await fixture.save("w", "![P](media/p)", mediaJSON: String(decoding: list, as: UTF8.self))
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        try await fixture.library.exportSharedWriting(id: "w", to: out)
        #expect(try phoneReads(out).media == ["media/one.png": Data("one.png".utf8)])

        // The other's file has a link of its own.
        try await fixture.save("w", "![Two](lamp-media://w/two.png) ![One](media/p)", mediaJSON: String(decoding: list, as: UTF8.self))
        try await fixture.library.exportSharedWriting(id: "w", to: out)
        let both = try phoneReads(out).file.devotional
        #expect(both.content.first?.content?.text == "![Two](media/media-1) ![One](media/p)")
        #expect(both.media?.map { $0.id + " " + $0.filename } == ["media-1 two.png", "p one.png"])
    }

    /// Share says so only then.
    @Test func exportTakesEveryPictureOrSaysNot() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.attach("p.png", "p", to: "w")
        for (words, takesAll) in [("![P](lamp-media://w/p.png)", true), ("Words", false),
                                  ("![P](lamp-media://w/p.png) ![Q](lamp-media://w/q.png)", false)] {
            try await fixture.save("w", words)
            let writing = try #require(try await fixture.library.personalDevotional(id: "w"))
            #expect(await fixture.library.canShareAllMedia(of: writing) == takesAll)
        }
    }

    private enum TooLarge: CaseIterable, Sendable { case oneFile, together, files, words }

    /// By the reader's own limits (`refusesAndAddsNothing`).
    @Test(arguments: TooLarge.allCases) private func neverWritesWhatItWouldRefuseToOpen(_ kind: TooLarge) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let names = switch kind {
        case .oneFile: ["0.png"]
        case .together: (0..<5).map { "\($0).png" }
        case .files: (0...1_000).map { "\($0).png" }
        case .words: [String]()
        }
        try await fixture.save("w", kind == .words ? String(repeating: "x", count: 17 << 20)
            : names.map { "![P](lamp-media://w/\($0))" }.joined(separator: "\n"))
        for name in names {
            try fixture.attach(name, "", to: "w")
            let file = try FileHandle(forWritingTo: fixture.media("w").appendingPathComponent(name))
            // Sparse, so it takes no room.
            try file.truncate(atOffset: kind == .oneFile ? 257 << 20 : kind == .together ? 250 << 20 : 0)
            try file.close()
        }
        let out = try fixture.file(Data("An older file".utf8), "Dawn.lamp")
        await #expect(throws: LampWritingShareFile.ReadError.tooLarge) {
            try await fixture.library.exportSharedWriting(id: "w", to: out)
        }
        #expect(try Data(contentsOf: out) == Data("An older file".utf8))
        #expect(try fixture.outside() == ["Dawn.lamp", "Library"])
    }

    @Test func aFileUpToTheLimitIsReadAndOneOverIsNot() throws {
        func fits(_ document: Int64, _ media: [Int64], file: Int64 = 0) -> Bool {
            (try? LampWritingShareArchive.checkSize(file: file, document: document, media: media)) != nil
        }
        let quarter: Int64 = 256 << 20
        #expect(fits(16 << 20, []) && !fits((16 << 20) + 1, []))
        #expect(fits(1, [quarter]) && !fits(1, [quarter + 1]))
        #expect(fits(1, Array(repeating: 1, count: 1_000)) && !fits(1, Array(repeating: 1, count: 1_001)))
        // The words count with the rest.
        #expect(fits(1, [quarter, quarter, quarter, quarter - 1]) && !fits(2, [quarter, quarter, quarter, quarter - 1]))
        #expect(fits(1, [], file: 1 << 30) && !fits(1, [], file: (1 << 30) + 1))
    }

    /// Links to files by their names can come back longer, wherever they are.
    @Test(arguments: [false, true]) func refusesWordsThatGrowTooLong(inTheBody: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        func text(_ count: Int) -> String { String(repeating: "![](lamp-media://t/p)", count: count) }
        let long = String(repeating: "i", count: 128)
        // As much again in the title and the summary, neither too long alone.
        let extra: [String: Any] = [
            "meta": ["schemaVersion": "1.0", "id": "t", "type": "devotional", "title": text(65_000)], "summary": text(65_000)]
        let words = try document(
            id: "t", inTheBody ? text(125_000) : "x", media: [picture(long, "p")], extra: inTheBody ? [:] : extra)
        let file = try fixture.file(zip([Entry("devotional.json", words), Entry("media/p", "p")]))
        await #expect(throws: LampWritingShareFile.ReadError.tooLarge) { try await fixture.library.addSharedWriting(from: file) }
        #expect(try await fixture.library.personalDevotionals().isEmpty)
    }

    /// So links to it can't grow without end.
    @Test(arguments: [(128, true), (129, false)]) func aLongIDIsNotKept(length: Int, isKept: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = String(repeating: "i", count: length)
        let words = try document("![P](media/\(id))", media: [picture(id, "p.png")])
        let file = try fixture.file(zip([Entry("devotional.json", words), Entry("media/p.png", "p")]))
        let writing = try await fixture.library.addSharedWriting(from: file).writing
        #expect(writing.content == "![P](media/\(isKept ? id : "media-1"))")
        #expect(writing.mediaReferences.map(\.id) == [isKept ? id : "media-1"])
    }

    @Test func holdsAsManyFilesAsItMay() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let picture = try fixture.file(Data("p".utf8), "p.png")
        let staging = fixture.root.appendingPathComponent("Staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        let out = fixture.root.appendingPathComponent("Full.lamp")
        try LampWritingShareArchive.write(
            document: Data("{}".utf8), media: (0..<1_000).map { (picture, "\($0).png") }, to: out, stagingIn: staging)
        let archive = try LampWritingShareArchive(data: Data(contentsOf: out))
        #expect(archive.size(ofMedia: "0.png") == 1 && archive.size(ofMedia: "999.png") == 1)
    }

    @Test func onlyMyWritingIsExported() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        let module = try await library.createEditableModule(kind: .devotional, name: "Study", id: "study")
        let theirs = try await library.savePersonalDevotional(LampDevotional(
            id: "s", moduleID: module.id, moduleName: "Study", title: "Study", content: "Words"))
        await #expect(throws: LampLibraryError.moduleNotFound("s")) {
            try await library.buildSharedWriting(theirs, in: fixture.root)
        }
        #expect(try fixture.outside() == ["Library"])
    }

    /// What was built is what goes, whatever happens meanwhile.
    @Test func whatWasCheckedIsWhatGoes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let library = fixture.library
        try fixture.attach("p.png", "one", to: "w")
        try await fixture.save("w", "One ![P](lamp-media://w/p.png) ![Q](lamp-media://w/q.png)")
        let built = try await library.buildSharedWriting(#require(try await library.personalDevotional(id: "w")), in: fixture.root)
        #expect(built.mediaCount == 1 && built.missing == 1)
        // As long as it was, and one that was missing.
        try Data("two".utf8).write(to: fixture.media("w").appendingPathComponent("p.png"))
        try fixture.attach("q.png", "q", to: "w")
        try await library.deletePersonalDevotional(id: "w")
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        try built.place(at: out, replacing: nil)
        built.remove()
        let (file, media) = try phoneReads(out)
        #expect(file.devotional.content.first?.content?.text == "One ![P](media/media-1) Q")
        #expect(media == ["media/p.png": Data("one".utf8)])
        #expect(try fixture.outside() == ["Dawn.lamp", "Library"])
    }

    @Test func replacesOnlyTheFileThePersonAgreedTo() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.save("w", "Words")
        let built = try await fixture.library.buildSharedWriting(
            #require(try await fixture.library.personalDevotional(id: "w")), in: fixture.root)
        let out = try fixture.file(Data("Agreed".utf8), "Dawn.lamp")
        let agreed = try LampFileIdentity(regularFileAt: out)
        // Free when it was chosen, and then another where the agreed one was.
        #expect(throws: LampBuiltExport.PlaceError.taken) { try built.place(at: out, replacing: nil) }
        #expect(try Data(contentsOf: out) == Data("Agreed".utf8))
        try FileManager.default.moveItem(at: out, to: fixture.root.appendingPathComponent("Moved.lamp"))
        try Data("Theirs".utf8).write(to: out)
        #expect(throws: LampBuiltExport.PlaceError.taken) { try built.place(at: out, replacing: agreed) }
        #expect(try Data(contentsOf: out) == Data("Theirs".utf8))
        // Gone since, so there is nothing to replace.
        try FileManager.default.removeItem(at: out)
        try built.place(at: out, replacing: agreed)
        #expect(try LampWritingShareFile.isOne(out))
        try Data("Agreed".utf8).write(to: out)
        try built.place(at: out, replacing: LampFileIdentity(regularFileAt: out))
        #expect(try LampWritingShareFile.isOne(out))
        built.remove()
        #expect(try fixture.outside() == ["Dawn.lamp", "Library", "Moved.lamp"])
    }

    // MARK: The phone's links

    /// The forms its editor finds a file by, and those it doesn't, from its
    /// own `testASharedWritingLeavesOutPicturesNothingLinksTo`.
    @Test func readsEveryLinkThePhoneDoes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let text = """
            50% done ![A](media/kept) ![B](media/by%20file) ![C](lamp-media://abc/a'b'c'd'e'f'g.png)
            ![D](media/roadmap.png "map.png, title and all") ![E](<media/e e>) [Talk](media/spoken)
            ![I](media/lamp-media://abc/block.png "Shown")
            ![J](lamp-media://abc/quoted.png 'Its title') [Source](https://example.org/gone) media/prose gone.png
            [Open](media/unfinished ![K](media/beside) ![a [b] c](media/nested) taken out: ](media/bare)
            [Open](media/unfinished
            ![L](media/below) ![Photo](media/photo "A map (north)") ![x [y] z](lamp-media://abc/alone.png)
            """
        let linked = [
            "kept": "1.png", "by file": "2.png", "lamp-media://abc/a'b'c'd'e'f'g.png": "a'b'c'd'e'f'g.png",
            "roadmap.png": "3.png", "e e": "4.png", "spoken": "5.m4a",
            "lamp-media://abc/block.png": "block.png", "lamp-media://abc/quoted.png": "quoted.png", "noted": "6.png",
            "beside": "13.png", "nested": "14.png", "below": "15.png", "photo": "18.png",
        ]
        let others = [
            "private": "kept", "map.png": "7.png", #"roadmap.png "map.png, title and all""#: "8.png", "title": "9.png",
            "gone": "gone.png", "prose": "10.png", "kep": "11.png", "heard": "12.m4a", "lamp-media://abc/plan.png": "plan.png",
            // Links left unfinished are words.
            "bare": "16.png", "unfinished": "17.png",
        ]
        let list = linked.merging(others) { one, _ in one }.sorted { $0.key < $1.key }
            .map { picture($0.key, $0.value, type: $0.value.hasSuffix("m4a") ? "audio" : "image") }
        try await fixture.save(
            "abc", text, footnotes: "[^1]: ![G](media/noted)",
            mediaJSON: String(decoding: JSONSerialization.data(withJSONObject: list), as: UTF8.self))
        for name in Array(linked.values) + others.values + ["alone.png"] { try fixture.attach(name, name, to: "abc") }
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        #expect(try await fixture.library.exportSharedWriting(id: "abc", to: out).missing == 0)
        let (file, media) = try phoneReads(out)
        #expect(Set(media.keys) == Set((linked.values + ["alone.png"]).map { "media/" + $0 }))
        let id = { (name: String) in file.devotional.media?.first { $0.filename == name }?.id ?? "none" }
        #expect(file.devotional.content.first?.content?.text == """
            50% done ![A](media/kept) ![B](media/\(id("2.png"))) ![C](media/\(id("a'b'c'd'e'f'g.png")))
            ![D](media/roadmap.png "map.png, title and all") ![E](<media/\(id("4.png"))>) [Talk](media/spoken)
            ![I](media/\(id("block.png")) "Shown")
            ![J](media/\(id("quoted.png")) 'Its title') [Source](https://example.org/gone) media/prose gone.png
            [Open](media/unfinished ![K](media/beside) ![a [b] c](media/nested) taken out: ](media/bare)
            [Open](media/unfinished
            ![L](media/below) ![Photo](media/photo "A map (north)") ![x [y] z](media/\(id("alone.png")))
            """)
        try expectAllShown(onThePhoneFrom: out, unfinished: 3)

        let back = try await fixture.library.addSharedWriting(from: out)
        #expect(back.mediaAdded == 14 && back.mediaLeftOut == 0 && back.fault == nil)
        #expect(back.writing.content == file.devotional.content.first?.content?.text)
    }

    /// Opening a file, the phone's 2.0.0 gives the writing a new ID
    /// (`giveCopyIdentity`). It mends the entries that hold the old one, and
    /// the links in the Markdown, but none in blocks or footnotes.
    private func expectAllShown(onThePhoneFrom url: URL, unfinished: Int = 0, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let data = try Data(contentsOf: url)
        let words = LampWritingShareArchive.isZip(data) ? try LampWritingShareArchive(data: data).document : data
        let file = try #require(try JSONSerialization.jsonObject(with: words) as? [String: Any])
        var writing = try #require(file["devotional"] as? [String: Any])
        let old = try #require((writing["meta"] as? [String: Any])?["id"] as? String)
        var ids = Set<String>(), moved: [String: String] = [:]
        for entry in writing["media"] as? [[String: Any]] ?? [] {
            let id = try #require(entry["id"] as? String), filename = try #require(entry["filename"] as? String)
            if id == "lamp-media://\(old)/\(filename)" { moved[id] = "lamp-media://new/\(filename)" }
            ids.insert(moved[id] ?? id)
        }
        var texts: [String] = []
        let blocks = try LampMediaLinks.encode(#require(writing["content"]))
        writing["content"] = nil
        if let markdown = LampPortableDevotionalMedia.plainMarkdown(from: blocks) {
            texts.append(moved.reduce(markdown) { $0.replacingOccurrences(of: "](\($1.key)", with: "](\($1.value)") })
        }
        func gather(_ value: Any, key: String = "") {
            if let text = value as? String { texts.append(key == "mediaId" ? "[](media/\(text))" : key == "url" ? "[](\(text))" : text) }
            (value as? [Any])?.forEach { gather($0) }
            (value as? [String: Any])?.forEach { gather($1, key: $0) }
        }
        if texts.isEmpty { gather(try JSONSerialization.jsonObject(with: Data(blocks.utf8))) }
        writing["media"] = nil
        gather(writing)
        var (seen, addresses) = (0, 0)
        // Its own expression (`leaveOutMedia`), and every address besides, so
        // that none is missed by both.
        let link = #/\[(?:[^\[\]]|\[[^\[\]]*\])*\]\(\s*<?(media\/|lamp-media:\/\/)((?:(?!\]\()[^)\n])+?)>?(?:[ \t]+"(?:\\.|[^"\\\n])*")?\)/#
        for text in texts {
            let found = text.matches(of: link)
addresses += text.matches(of: #/\]\(\s*<?(?:media\/|lamp-media:)/#).count
            for match in found {
                seen += 1
                let id = (match.1 == "media/" ? "" : match.1) + match.2.replacing(#/\s+'[^']*'$/#, with: "")
                #expect(ids.contains(String(id)), "\(id)", sourceLocation: sourceLocation)
            }
        }
        #expect(seen > 0 && seen == addresses - unfinished, sourceLocation: sourceLocation)
    }

    @Test func thePhoneShowsEveryPictureUnderItsNewID() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for name in ["h.png", "v.m4a", "note.png"] { try fixture.attach(name, name, to: "w") }
        let note = "[^1]: ![Note](lamp-media://w/note.png)"
        let list = #"[{"id":"lamp-media://w/h.png","type":"image","filename":"h.png","mimeType":"image/png","alt":"Hill"}]"#
        let blocks = #"[{"type":"image","mediaId":"lamp-media://w/h.png"},{"type":"audio","mediaId":"lamp-media://w/v.m4a"},{"type":"paragraph","content":{"text":"Hear","annotations":[{"type":"link","start":0,"end":4,"data":{"url":"lamp-media://w/v.m4a"}}]}}]"#
        for json in [nil, blocks] {
            try await fixture.save("w", "![Hill](lamp-media://w/h.png) [Voice](lamp-media://w/v.m4a)",
                                   footnotes: note, mediaJSON: list, contentJSON: json)
            let out = fixture.root.appendingPathComponent("Dawn.lamp")
            #expect(try await fixture.library.exportSharedWriting(id: "w", to: out).mediaCount == 3)
            try expectAllShown(onThePhoneFrom: out)
        }
    }

    @Test(arguments: [
        ("![Hill](media/h)", true), ("Words", false), ("[Voice](lamp-media://w/v.m4a)", true),
        ("![Sky](lamp-media://other/s.png)", false), ("![Unlisted](media/x)", false), ("![E](<media/h> \"H\")", true),
    ])
    func aWritingShowsMediaItsWordsLinkTo(words: String, shows: Bool) {
        let mine = LampPersonalModule.writing
        func writing(_ content: String, blocks: String? = nil) -> LampDevotional {
            LampDevotional(
                id: "w", moduleID: mine.id, moduleName: mine.name, title: "Dawn", content: content, contentJSON: blocks,
                mediaJSON: #"[{"id":"h","type":"image","filename":"h.png","mimeType":"image/png"}]"#)
        }
        #expect(writing(words).showsMedia == shows)
        #expect(writing("Hill", blocks: #"[{"type":"image","mediaId":"h","caption":{"text":"Hill"}}]"#).showsMedia)
    }
}
