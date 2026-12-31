import Foundation
@testable import LampCore
@testable import LampModuleKit
import Testing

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

        /// Everything outside the library, which no file may add to.
        func outside() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        }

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
            func fields(_ data: inout Data) {
                put(20, 2, &data); put(entry.encrypted ? 1 : 0, 2, &data)
                put(entry.method ?? (entry.deflate ? 8 : 0), 2, &data); put(0, 8, &data)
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
        #expect(LampWritingShareFile.isOne(phoneFile("plain.lamp")))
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
        #expect(LampWritingShareFile.isOne(phoneFile("with-media.lamp")))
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
        ("../x.png", "../x.png"), ("../../../../x.png", "../../../../x.png"), ("/tmp/lamp-x.png", "/tmp/lamp-x.png"),
        ("a/b.png", "a/b.png"), (".hidden", ".hidden"), ("..", ".."), ("a\\b.png", "a\\b.png"),
        (String(repeating: "x", count: 256), String(repeating: "x", count: 256)),
    ])
    func leavesOutAFileWhoseNameIsAPath(name: String, path: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let words = try document("![Bad](media/bad) ![Good](media/good)",
                                 media: [picture("bad", name), picture("good", "good.png")])
        let file = try fixture.file(zip([
            Entry("devotional.json", words), Entry("media/" + path, "bad"), Entry(path, "bad"),
            Entry("media/good.png", "good"),
        ]))
        let before = try fixture.outside()
        let added = try await fixture.library.addSharedWriting(from: file)
        #expect(added.mediaAdded == 1 && added.mediaLeftOut == 1)
        #expect(added.writing.content == "Bad ![Good](media/good)")
        #expect(added.writing.mediaReferences.map(\.id) == ["good"])
        #expect(try fixture.mediaFiles() == ["Devotionals/\(added.writing.id)/good.png"])
        #expect(try Set(fixture.outside()).subtracting(["Library"]) == Set(before).subtracting(["Library"]))
        #expect(!FileManager.default.fileExists(atPath: "/tmp/lamp-x.png"))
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
        case truncated, unreadableWords, unreadablePicture, noWriting, nothingWritten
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
            Entry("devotional.json", document("", media: [self.picture("a", "a.png"), self.picture("p", "p.png")])),
            Entry("media/a.png", "a"), picture.with { $0.method = 12 },
        ])
        case .noWriting: try zip([picture])
        case .nothingWritten: try document(" ", extra: ["meta": ["id": "x", "title": ""]])
        }
        let expected: LampWritingShareFile.ReadError = switch refused {
        case .oversizeFile, .oversizeTogether, .tooManyFiles, .longDocument, .longWords: .tooLarge
        case .truncated, .unreadableWords, .unreadablePicture: .damaged
        case .noWriting, .nothingWritten: .notAWriting
        }
        let file = try fixture.file(data)
        #expect(LampWritingShareFile.isOne(file))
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
        #expect(added.writing.content == "Shared ![P](lamp-media://\(added.writing.id)/p.png)")
        #expect(added.writing.mediaReferences.map(\.id) == ["lamp-media://\(added.writing.id)/p.png"])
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
        #expect(!LampWritingShareFile.isOne(source))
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
            ![Titled](lamp-media://\(id)/kept.png) [A page](https://example.org/media/x)
            """)
        #expect(added.writing.summary == "See Sum")
        #expect(added.writing.mediaReferences.map(\.id) == ["kept"])
        // gone.png, unlisted, the other writing's, the broken link, v.m4a and
        // an entry of a kind Lamp can't read.
        #expect(added.mediaLeftOut == 6 && added.mediaAdded == 1)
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
        let new = "lamp-media://\(added.writing.id)/kept.png"
        #expect(blocks.map { $0["type"] as? String } == ["image", "paragraph", "paragraph", "image", "paragraph"])
        #expect(blocks.map { $0["mediaId"] as? String } == ["kept", nil, nil, new, nil])
        #expect(blocks.map { ($0["content"] as? [String: Any])?["text"] as? String }
            == [nil, "Lost", "[Picture unavailable]", nil, "Here and there"])
        let annotations = (blocks[4]["content"] as? [String: Any])?["annotations"] as? [[String: Any]]
        #expect(annotations?.map { ($0["data"] as? [String: Any])?["url"] as? String } == [new, "https://a.b"])
        #expect(added.mediaLeftOut == 2)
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
        #expect(!LampWritingShareFile.isOne(fixture.root))
        #expect(!LampWritingShareFile.isOne(fixture.root.appendingPathComponent("absent.lamp")))
        let module = try fixture.file(LampZlib.compress(Data("SQLite format 3".utf8)), "Module.lamp")
        #expect(!LampWritingShareFile.isOne(module))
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
                let mediaId: String?, caption: Text?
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
        let offer = try await fixture.library.exportSharedWriting(id: "w", to: out, now: now)
        #expect(offer == .init(mediaCount: 0, mediaBytes: 0, missing: 0, suggestedFilename: "Dawn.lamp"))
        #expect(LampWritingShareFile.isOne(out))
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
        let offer = try await fixture.library.exportSharedWriting(id: "w", to: out)
        #expect(offer == .init(mediaCount: 4, mediaBytes: 29, missing: 0, suggestedFilename: "Dawn.lamp"))
        #expect(try await fixture.library.sharedWritingOffer(id: "w") == offer)
        let (file, media) = try phoneReads(out)
        #expect(file.version == 2)
        #expect(media == [
            "media/h.png": Data("h.png".utf8), "media/v.m4a": Data("v.m4a".utf8),
            "media/Ölberg.png": Data("Ölberg.png".utf8), "media/note.png": Data("note.png".utf8),
        ])
        #expect(file.devotional.media?.map(\.id)
            == ["h", "lamp-media://w/v.m4a", "lamp-media://w/Ölberg.png", "lamp-media://w/note.png"])
        #expect(file.devotional.media?.map(\.type) == [.image, .audio, .image, .image])
        #expect(try fixture.outside() == ["Dawn.lamp", "Library"])
        #expect(try await fixture.library.personalDevotional(id: "w") == before)

        let back = try await fixture.library.addSharedWriting(from: out)
        let id = back.writing.id
        #expect(back.mediaAdded == 4 && back.mediaLeftOut == 0)
        #expect(back.writing.content
            == "![Hill](media/h) [Voice](lamp-media://\(id)/v.m4a) ![Sky](lamp-media://\(id)/Ölberg.png)")
        #expect(back.writing.footnotes == "[^1]: ![Note](lamp-media://\(id)/note.png)")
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
        let offer = try await fixture.library.exportSharedWriting(id: "w", to: out)
        // Its words don't show unlinked.png, so nothing is missed.
        #expect(offer.missing == 3 && offer.mediaCount == 1)
        let (file, media) = try phoneReads(out)
        #expect(file.devotional.content.first?.content?.text == "Gone Theirs Linked ![Here](media/h)")
        #expect(file.devotional.media?.map(\.filename) == ["h.png"])
        #expect(media == ["media/h.png": Data("here".utf8)])
    }

    @Test func aWritingKeptAsBlocksGoesAsBlocks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let blocks = #"[{"content":{"annotations":[{"data":{"sv":43003016},"end":4,"start":0,"type":"scripture"}],"text":"Read"},"type":"paragraph"},{"caption":{"text":"Hill"},"mediaId":"h","type":"image"},{"mediaId":"g","type":"audio"},{"mediaId":"lamp-media://w/v.m4a","type":"audio"}]"#
        try await fixture.save(
            "w", "Read", mediaJSON: #"[{"id":"h","type":"image","filename":"h.png","mimeType":"image/png"},{"id":"g","type":"audio","filename":"g.m4a","mimeType":"audio/mp4"}]"#,
            contentJSON: blocks
        )
        try fixture.attach("h.png", "h", to: "w")
        try fixture.attach("v.m4a", "v", to: "w")
        let out = fixture.root.appendingPathComponent("Dawn.lamp")
        #expect(try await fixture.library.exportSharedWriting(id: "w", to: out).missing == 1)
        let (file, media) = try phoneReads(out)
        #expect(file.devotional.content.map(\.type) == [.paragraph, .image, .paragraph, .audio])
        #expect(file.devotional.content.first?.content?.annotations?.count == 1)
        #expect(media.keys.sorted() == ["media/h.png", "media/v.m4a"])
        #expect(file.devotional.media?.map(\.id) == ["h", "lamp-media://w/v.m4a"])
    }

    @Test func onlyMyWritingIsExported() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        await #expect(throws: LampLibraryError.moduleNotFound("absent")) {
            try await fixture.library.sharedWritingOffer(id: "absent")
        }
    }
}
