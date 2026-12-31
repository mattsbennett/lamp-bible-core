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

        func install(_ writings: [LampDevotional], name: String = "Daily") async throws {
            let file = root.appendingPathComponent("daily.lamp")
            defer { try? FileManager.default.removeItem(at: file) }
            try LampPersonalWritingFile.archive(rows: writings.map {
                try LampPersonalWritingFile.rowAsWritten(for: $0, moduleID: "daily")
            }, moduleID: "daily", name: name).write(to: file)
            try await library.install(from: file)
        }

        func listed(_ files: [(id: String, filename: String)]) throws -> String {
            try LampMediaLinks.encode(files.map {
                ["id": $0.id, "type": "image", "filename": $0.filename, "mimeType": "image/png"]
            })
        }

        /// As the Mac exports a collection.
        func export(_ moduleID: String = LampPersonalModule.writing.id) async throws -> (url: URL, built: LampBuiltExport) {
            let built = try await library.buildMarkdown(ofWritingsIn: moduleID, in: root)
            defer { built.remove() }
            return (try built.place(in: parent), built)
        }

        func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() }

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
            let links = markdown.matches(of: #/\]\(<?(media/[^)>\s]*)/#)
            #expect(links.count == markdown.components(separatedBy: "](media/").count + markdown.components(separatedBy: "](<media/").count - 2)
            return try links.map { match in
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

        let made = try await fixture.export()
        #expect(made.built.isFolder && made.built.mediaCount == 4 && made.built.missing == 2)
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

    /// Lamp's own import takes the folder back, each picture in its place.
    @Test func theFolderComesBackIn() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let names = ["photo (1).png", "b.png", "c.png", "d.png", "e.png"]
        for id in ["a", "b"] {
            for name in names { try fixture.put(name, for: id, id + name) }
            try await fixture.save(id, """
                ![P](media/p "A title") ![Q [r] s](<media/q>)

                1. One
                    ![R](lamp-media://\(id)/c.png)

                Note[^1]

                [^1]: Words.

                    ![S](lamp-media://\(id)/d.png)

                `![Example](media/p)`
                """, footnotes: "[^2]: ![T](lamp-media://\(id)/e.png)", mediaJSON: fixture.listed([("p", names[0]), ("q", names[1])]))
        }
        let made = try await fixture.export()
        #expect(made.built.mediaCount == 10 && made.built.missing == 0)
        let other = LampLibrary(rootURL: fixture.root.appendingPathComponent("Other"))
        let files = try LampWritingImport.files(at: made.url)
        let plan = try await other.planWritingImport(files)
        #expect(plan.items.map(\.action) == [.create, .create] && plan.items.allSatisfy(\.errors.isEmpty))
        for item in plan.items {
            let writing = try #require(plan.writings[item.id])
            let id = writing.title == "Writing a" ? "a" : "b"
            let media = Dictionary(uniqueKeysWithValues: (plan.media[item.id] ?? []).map { ($0.id, $0.url) })
            #expect(media.count == 5)
            /// What each picture leads to, after its caption.
            func shown(_ text: String?) throws -> [String] {
                try (text ?? "").matches(of: #/!\[((?:[^\[\]]|\[[^\]]*\])*)\]\(<?media/([^)>\s]*)/#).map { match in
                    let file = try media[String(match.2)].map { try String(contentsOf: $0, encoding: .utf8) }
                    return "\(match.1): " + (file ?? String(match.2))
                }
            }
            #expect(try shown(writing.content)
                == ["P: \(id)photo (1).png", "Q [r] s: \(id)b.png", "R: \(id)c.png", "Example: p"])
            #expect(try shown(writing.footnotes) == ["S: \(id)d.png", "T: \(id)e.png"])
        }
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
            let made = try await fixture.export()
            return try String(contentsOf: made.url.appendingPathComponent("My Writing.md"), encoding: .utf8)
        }
        let blocks = #"[{"type":"heading","level":2,"content":{"text":"H"}},{"type":"list","listType":"numbered","items":[{"content":{"text":"One"}}]}"#
        try await fixture.save("a", "x", blocks: blocks + "]")
        try await fixture.save("b", "Plain  \nwords[^n]\n", footnotes: "[^n]: A note\n    of two lines")
        // As the single file read before there was a folder.
        let before = "# My Writing\n\n---\n\n## Writing a\n\n## H\n\n1. One\n\n---\n\n## Writing b\n\nPlain  \nwords[^1]\n\n### Footnotes\n\n[^1]: A note\n    of two lines\n"
        #expect(try await single() == before)
        let plain = try await fixture.library.buildMarkdown(ofWritingsIn: mine, in: fixture.root)
        #expect(!plain.isFolder && plain.url.lastPathComponent == "My Writing.md")
        #expect(try String(contentsOf: plain.url, encoding: .utf8) == before)
        plain.remove()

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

        let made = try await fixture.export()
        #expect(made.url.lastPathComponent == "My Writing 4" && made.built.url.lastPathComponent == "My Writing")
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
        let (library, root, parent, mine) = (fixture.library, fixture.root, fixture.parent, mine)
        func cancelled(_ work: @escaping @Sendable () async throws -> Void) async {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await work()
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        // Its Markdown is written by then, and then the whole copy of it.
        await cancelled { _ = try await library.buildMarkdown(ofWritingsIn: mine, in: root) }
        let built = try await library.buildMarkdown(ofWritingsIn: mine, in: root)
        await cancelled { _ = try built.place(in: parent) }
        built.remove()
        #expect(try fixture.exports().isEmpty && fixture.left() == ["Exports", "Library"])
    }

    /// Root can read any.
    @Test(.enabled(if: getuid() != 0)) func aFileThatCannotBeCopiedFailsTheExport() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.put("p.png", for: "a", "p")
        try await fixture.save("a", "![P](lamp-media://a/p.png)")
        // Found, and can't be read.
        let file = fixture.root.appendingPathComponent("Library/Media/Devotionals/a/p.png")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        await #expect(throws: (any Error).self) { try await fixture.export() }
        #expect(try fixture.exports().isEmpty && fixture.left() == ["Exports", "Library"])
    }

    /// The pictures under an ID both have are the person's own.
    /// Nor where the disk takes its ID for that of one of theirs.
    @Test(arguments: ["same", "Same"]) func anInstalledWritingTakesNoneOfThePersonsPictures(id: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.put("p.png", for: "same", "mine")
        try await fixture.save("same", "![P](lamp-media://same/p.png)")
        try await fixture.install([LampDevotional(
            id: id, moduleID: "daily", moduleName: "Daily", title: "Theirs", content: "![P](lamp-media://\(id)/p.png)")])
        let built = try await fixture.library.buildMarkdown(ofWritingsIn: "daily", in: fixture.root)
        #expect(!built.isFolder && built.mediaCount == 0 && built.missing == 1)
        #expect(try String(contentsOf: built.url, encoding: .utf8).hasSuffix("\nP\n"))
        built.remove()
        #expect(try await fixture.export().built.mediaCount == 1)
    }

    /// The first of two with one ID is the one the Mac shows.
    @Test func theFirstOfTwoEntriesWithOneIDIsTheOne() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for name in ["one.png", "two.png"] { try fixture.put(name, for: "a", name) }
        try await fixture.save("a", "![P](media/p)", mediaJSON: fixture.listed([("p", "one.png"), ("p", "two.png")]))
        let made = try await fixture.export()
        let markdown = try String(contentsOf: made.url.appendingPathComponent("My Writing.md"), encoding: .utf8)
        #expect(try fixture.linked(markdown, in: made.url) == ["one.png"] && made.built.mediaCount == 1)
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
        try await fixture.install(writings, name: "../../Daily")

        let made = try await fixture.export("daily")
        #expect(made.built.mediaCount == 1)
        let name = made.url.lastPathComponent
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
        let built = try await fixture.export("study").built
        #expect(built.url.lastPathComponent == "Study" && built.mediaCount == 1 && built.missing == 0)
        _ = try await fixture.library.createEditableModule(kind: .notes, name: "Notes", id: "notes2")
        await #expect(throws: LampLibraryError.self) { try await fixture.library.buildMarkdown(ofWritingsIn: "notes2") }
    }
}
