import Foundation
import LampModuleKit
import Testing
@testable import LampCore

/// A collection of writings exported as Markdown with its pictures and
/// recordings beside it.
struct LampWritingMarkdownFolderTests {
    private struct Fixture {
        let root: URL
        let library: LampLibrary
        var parent: URL { root.appendingPathComponent("Exports") }

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("lamp-markdown-folder-\(UUID().uuidString)", isDirectory: true)
            library = LampLibrary(rootURL: root.appendingPathComponent("Library"))
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        func put(_ filename: String, for id: String, _ text: String) throws {
            let folder = root.appendingPathComponent("Library/Media/Devotionals/\(id)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appendingPathComponent(filename))
        }

        func save(
            _ id: String, _ content: String, blocks: String? = nil, footnotes: String? = nil, mediaJSON: String? = nil,
            in moduleID: String = LampPersonalModule.writing.id
        ) async throws {
            _ = try await library.savePersonalDevotional(LampDevotional(
                id: id, moduleID: moduleID, moduleName: "", title: "Writing \(id)", content: content,
                contentJSON: blocks, footnotes: footnotes, mediaJSON: mediaJSON))
        }

        func listed(_ files: [(id: String, filename: String)]) throws -> String {
            try LampMediaLinks.encode(files.map {
                ["id": $0.id, "type": "image", "filename": $0.filename, "mimeType": "image/png"]
            })
        }

        /// Everything beside the library, by path.
        func exports() throws -> [String: Data] {
            var files: [String: Data] = [:]
            for case let path as String in FileManager.default.enumerator(atPath: parent.path) ?? .init() {
                files[path] = (try? Data(contentsOf: parent.appendingPathComponent(path))) ?? Data()
            }
            return files
        }

        /// What each link to a file in the folder's Markdown leads to.
        func linked(_ markdown: String, in folder: URL) throws -> [String] {
            try markdown.matches(of: #/\]\((media/[^)]*)\)/#).map { match in
                let path = try #require(String(match.1).removingPercentEncoding)
                return try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
            }
        }
    }

    private let mine = LampPersonalModule.writing.id

    @Test func everyLinkLeadsToItsFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let odd = "Bild (1) 100% #é?.png"
        try fixture.put("photo.png", for: "a", "a's photo")
        try fixture.put(odd, for: "a", "odd")
        try fixture.put("talk.m4a", for: "a", "talk")
        try fixture.put("unused.png", for: "a", "unused")
        try fixture.put("photo.png", for: "b", "b's photo")
        try await fixture.save(
            "a", "![One](media/p1)\n\n![Two](media/p2)\n\n[Talk](lamp-media://a/talk.m4a)\n\n![Gone [x]](media/p3)\n\nNote[^1]",
            footnotes: "[^1]: See ![Again](media/p1)",
            mediaJSON: fixture.listed([("p1", "photo.png"), ("p2", odd), ("p3", "gone.png"), ("p4", "unused.png")]))
        try await fixture.save(
            "b", "x", blocks: #"[{"type":"paragraph","content":{"text":"Words"}},{"type":"image","mediaId":"p ] (1)","caption":{"text":"Mine"}},{"type":"image","mediaId":"none","caption":{"text":"Lost"}}]"#,
            mediaJSON: fixture.listed([("p ] (1)", "photo.png")]))
        try await fixture.save("c", "No pictures, but [a site](https://example.org/media/x)")

        let offer = try await fixture.library.markdownFolder(ofWritingsIn: mine)
        #expect(offer == .init(name: "My Writing", mediaCount: 4, missing: 2))
        #expect(try fixture.exports().isEmpty)
        let made = try await fixture.library.exportMarkdownFolder(ofWritingsIn: mine, into: fixture.parent)
        #expect(made.folder == offer)
        #expect(made.url.lastPathComponent == "My Writing")

        let markdown = try String(contentsOf: made.url.appendingPathComponent("My Writing.md"), encoding: .utf8)
        #expect(try fixture.linked(markdown, in: made.url).sorted() == ["a's photo", "a's photo", "b's photo", "odd", "talk"])
        #expect(!markdown.contains("lamp-media"))
        #expect(markdown.contains("\n\nGone [x]\n\n") && markdown.contains("Lost"))
        #expect(markdown.contains("[a site](https://example.org/media/x)"))
        #expect(try Set(fixture.exports().keys) == [
            "My Writing", "My Writing/My Writing.md", "My Writing/media", "My Writing/media/a", "My Writing/media/b",
            "My Writing/media/a/photo.png", "My Writing/media/a/talk.m4a", "My Writing/media/a/" + odd,
            "My Writing/media/b/photo.png",
        ])
    }

    /// Lamp's own import takes the folder back, pictures and all.
    @Test func theFolderComesBackIn() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for id in ["a", "b"] {
            try fixture.put("photo (1).png", for: id, id)
            try await fixture.save(
                id, "Words ![P](media/p)", mediaJSON: fixture.listed([("p", "photo (1).png")]))
        }
        let made = try await fixture.library.exportMarkdownFolder(ofWritingsIn: mine, into: fixture.parent)
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other"))
        let plan = try await other.planWritingImport(LampWritingImport.files(at: made.url))
        #expect(plan.items.map(\.action) == [.create, .create] && plan.items.allSatisfy(\.errors.isEmpty))
        #expect(plan.media.values.map(\.count) == [1, 1])
    }

    /// But for its links, the Markdown is what the single file holds.
    @Test func theMarkdownIsTheSingleFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        func single() async throws -> String {
            let url = fixture.root.appendingPathComponent("single.md")
            try await fixture.library.exportPersonalModule(.writing, format: .markdown, to: url)
            return try String(contentsOf: url, encoding: .utf8)
        }
        func folder() async throws -> String {
            let made = try await fixture.library.exportMarkdownFolder(ofWritingsIn: mine, into: fixture.parent)
            return try String(contentsOf: made.url.appendingPathComponent("My Writing.md"), encoding: .utf8)
        }
        let blocks = #"[{"type":"heading","level":2,"content":{"text":"H"}},{"type":"list","listType":"numbered","items":[{"content":{"text":"One"}}]}"#
        try await fixture.save("a", "x", blocks: blocks + "]")
        try await fixture.save("b", "Plain  \nwords[^n]\n", footnotes: "[^n]: A note")
        #expect(try await fixture.library.markdownFolder(ofWritingsIn: mine).mediaCount == 0)
        #expect(try await folder() == single())

        try fixture.put("p.png", for: "c", "p")
        try fixture.put("p.png", for: "d", "p")
        let list = try fixture.listed([("p", "p.png")])
        try await fixture.save("c", "x", blocks: blocks + #",{"type":"image","mediaId":"p","caption":{"text":"P"}}]"#, mediaJSON: list)
        try await fixture.save("d", "Plain  \n![P](media/p \"T\")\nwords[^n]", footnotes: "[^n]: A note", mediaJSON: list)
        let markdown = try await folder()
        #expect(markdown.contains("media/c/p.png") && markdown.contains("media/d/p.png"))
        #expect(try await markdown.replacing(#/media/[cd]/p\.png/#, with: "media/p") == single())
    }

    @Test func aTakenNameIsNumberedAndNothingThereChanges() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.put("p.png", for: "a", "p")
        try await fixture.save("a", "![P](lamp-media://a/p.png)")
        let manager = FileManager.default
        // An empty folder, a file and a link that leads nowhere.
        try manager.createDirectory(at: fixture.parent.appendingPathComponent("My Writing"), withIntermediateDirectories: true)
        try Data("theirs".utf8).write(to: fixture.parent.appendingPathComponent("My Writing 2"))
        let link = fixture.parent.appendingPathComponent("My Writing 3").path
        try manager.createSymbolicLink(atPath: link, withDestinationPath: "nowhere")

        let made = try await fixture.library.exportMarkdownFolder(ofWritingsIn: mine, into: fixture.parent)
        #expect(made.url.lastPathComponent == "My Writing 4" && made.folder.name == "My Writing")
        #expect(try manager.contentsOfDirectory(atPath: fixture.parent.appendingPathComponent("My Writing").path).isEmpty)
        #expect(try Data(contentsOf: fixture.parent.appendingPathComponent("My Writing 2")) == Data("theirs".utf8))
        #expect(try manager.destinationOfSymbolicLink(atPath: link) == "nowhere")
        #expect(try manager.contentsOfDirectory(atPath: fixture.parent.path).count == 4)
    }

    @Test func anExportCutShortLeavesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.put("p.png", for: "a", "p")
        try await fixture.save("a", "![P](lamp-media://a/p.png)")
        let (library, parent, mine) = (fixture.library, fixture.parent, mine)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await library.exportMarkdownFolder(ofWritingsIn: mine, into: parent)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try fixture.exports().isEmpty)
    }

    /// Nothing an installed module says of itself or its writings leaves the
    /// folder made, or takes a file from outside its writings' own.
    @Test func anInstalledModuleDecidesNoPath() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.put("p.png", for: "good", "good")
        try fixture.put("secret.png", for: "good/..", "secret")
        let writings = try [("good", "../secret.png"), ("..", "secret.png"), ("good/..", "secret.png")].map { id, filename in
            LampDevotional(
                id: id, moduleID: "daily", moduleName: "Daily", title: id,
                content: "![P](lamp-media://good/p.png) ![S](media/s) ![T](lamp-media://\(id)/\(filename))",
                mediaJSON: try fixture.listed([("s", filename)]))
        }
        let file = fixture.root.appendingPathComponent("daily.lamp")
        try LampPersonalWritingFile.archive(rows: writings.map {
            try LampPersonalWritingFile.rowAsWritten(for: $0, moduleID: "daily")
        }, moduleID: "daily", name: "../../Daily").write(to: file)
        try await fixture.library.install(from: file)

        let made = try await fixture.library.exportMarkdownFolder(ofWritingsIn: "daily", into: fixture.parent)
        #expect(made.folder.mediaCount == 1)
        let name = made.folder.name
        #expect(!name.contains("/") && !name.hasPrefix(".") && name.hasSuffix("Daily"))
        #expect(try Set(fixture.exports().keys) == [
            name, "\(name)/\(name).md", "\(name)/media", "\(name)/media/good", "\(name)/media/good/p.png",
        ])
        #expect(try !String(contentsOf: made.url.appendingPathComponent(name + ".md"), encoding: .utf8).contains("secret"))
    }

    @Test func anEditableModuleGoesTooAndNotesDoNot() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let module = try await fixture.library.createEditableModule(kind: .devotional, name: "Study", id: "study")
        try fixture.put("p.png", for: "a", "p")
        try await fixture.save("a", "![P](lamp-media://a/p.png)", in: module.id)
        #expect(try await fixture.library.markdownFolder(ofWritingsIn: "study")
            == .init(name: "Study", mediaCount: 1, missing: 0))
        _ = try await fixture.library.createEditableModule(kind: .notes, name: "Notes", id: "notes2")
        await #expect(throws: LampLibraryError.self) { try await fixture.library.markdownFolder(ofWritingsIn: "notes2") }
    }
}
