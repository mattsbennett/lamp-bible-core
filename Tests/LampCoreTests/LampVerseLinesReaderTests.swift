import Foundation
import LampCore
import LampModuleKit
import Testing

/// A verse's poetry lines as `LampLibrary` reads them, and as the module
/// inspector warns of them: a list the reader keeps is one the inspector
/// passes, and one it passes over is one the inspector warns of, by the one
/// test, `LampVerseLines.usable(_:in:)`.
struct LampVerseLinesReaderTests {
    private static let english = "Why do the nations rage and the peoples plot in vain?"
    private static let hebrew = "בְּרֵאשִׁית בָּרָא"

    /// Each verse's text, its `poetry.lines` as JSON, and the lines a reader
    /// keeps, or nil.
    private static let cases: [(text: String, lines: String, kept: [LampVerseLine]?)] = [
        (english, #"[{"offset": 0, "indent": 1}, {"offset": 24, "indent": 2}]"#,
         [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 24, indent: 2)]),
        (english, #"[{"offset": 24, "indent": 1}]"#, [LampVerseLine(offset: 24, indent: 1)]),
        (english, #"[{"offset": 0, "indent": 1}, {"offset": 24, "indent": 2, "stanzaBreak": true}, {"offset": 40, "indent": 0}]"#,
         [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 24, indent: 2, stanzaBreak: true), LampVerseLine(offset: 40, indent: 0)]),
        (hebrew, #"[{"offset": 0, "indent": 1}, {"offset": 12, "indent": 2}]"#,
         [LampVerseLine(offset: 0, indent: 1), LampVerseLine(offset: 12, indent: 2)]),
        (english, #"[{"offset": 0, "indent": 1}]"#, nil),
        (english, #"[]"#, nil),
        (english, #"[{"offset": 0, "indent": 1}, {"offset": 40, "indent": 2}, {"offset": 24, "indent": 2}]"#, nil),
        (english, #"[{"offset": 0, "indent": 1}, {"offset": 53, "indent": 2}]"#, nil),
        (hebrew, #"[{"offset": 0, "indent": 1}, {"offset": 2, "indent": 2}]"#, nil),
        (english, #"[{"offset": "24", "indent": 1}]"#, nil),
        (english, #"[{"offset": 24.5, "indent": 1}]"#, nil),
        (english, #"{"offset": 24, "indent": 1}"#, nil),
        (english, #"null"#, nil),
        (english, #"[{"offset": 0, "indent": 0}, {"offset": 24, "indent": 1}]"#, nil),
        (english, #"[{"offset": 0, "indent": 1}, {"offset": 24, "indent": -1}]"#, nil),
    ]

    /// A verse whose text holds a NUL is refused. The inspector read its
    /// lines over the whole text and passed them, but the database stores the
    /// text cut at the NUL, so the reader passed over a list the inspector
    /// had passed. Asked of both: the inspector refuses the verse, and no
    /// module is compiled whose reader could disagree with it. Found by Codex.
    @Test func averseTextHoldingANulIsRefused() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-verse-nul-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        let data = Data(#"""
            {
              "meta": {"schemaVersion": "1.0", "id": "NUL", "type": "translation", "name": "Nul", "abbreviation": "NUL", "language": "en"},
              "books": [{"id": "Ps", "name": "Psalms", "number": 19, "testament": "OT",
                "chapters": [{"chapter": 2, "verses": [
                  {"v": 1, "ref": 19002001, "content": {"text": "Why do\u0000 the nations rage and the peoples plot?"},
                   "poetry": {"indent": 1, "lines": [{"offset": 0, "indent": 1}, {"offset": 25, "indent": 2}]}}
                ]}]}]
            }
            """#.utf8)
        let inspection = try ModuleJSONInspector().inspect(data, sourceFilename: "NUL.json")
        let refused = inspection.issues.contains {
            $0.severity == .error && $0.path == "/books/0/chapters/0/verses/0/content/text"
        }
        let moduleURL = fixtureURL.appendingPathComponent("NUL.lamp")
        if (try? LampModuleCompiler().compile(data: data, sourceFilename: "NUL.json", destinationURL: moduleURL)) != nil {
            // Compiled: what the reader keeps must be what the inspector passed.
            let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
            _ = try await library.install(from: moduleURL)
            let verse = try #require(try await library.chapter(moduleID: "NUL", bookNumber: 19, chapterNumber: 2).verses.first)
            let warned = inspection.issues.contains { $0.path.hasSuffix("/poetry/lines") }
            #expect((verse.poetry?.lines == nil) == warned, "stored as \(verse.text.debugDescription)")
        }
        #expect(refused, "\(inspection.issues)")
    }

    @Test func theInspectorPassesExactlyTheLinesTheReaderKeeps() async throws {
        let fixtureURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-verse-lines-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureURL, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixtureURL) }

        var verses = Self.cases.enumerated().map { index, item in
            #"{"v": \#(index + 1), "ref": \#(19_002_000 + index + 1), "content": {"text": "\#(item.text)"}, "poetry": {"indent": 1, "lines": \#(item.lines)}}"#
        }
        // A verse whose content is its text alone, and one with no lines.
        let plain = Self.cases.count + 1
        verses.append(#"{"v": \#(plain), "ref": \#(19_002_000 + plain), "content": "\#(Self.english)", "poetry": {"lines": [{"offset": 24, "indent": 1}]}}"#)
        verses.append(#"{"v": \#(plain + 1), "ref": \#(19_002_000 + plain + 1), "content": {"text": "\#(Self.english)"}, "poetry": {"indent": 2}}"#)
        let data = Data(#"""
            {
              "meta": {"schemaVersion": "1.0", "id": "LINES", "type": "translation", "name": "Lines", "abbreviation": "LNS", "language": "en"},
              "books": [{"id": "Ps", "name": "Psalms", "number": 19, "testament": "OT",
                "chapters": [{"chapter": 2, "verses": [\#(verses.joined(separator: ",\n"))]}]}]
            }
            """#.utf8)

        let inspection = try ModuleJSONInspector().inspect(data, sourceFilename: "LINES.json")
        #expect(inspection.canCompile, "\(inspection.issues)")
        let warned = Set(inspection.issues.filter { $0.path.hasSuffix("/poetry/lines") }.map(\.path))
        #expect(inspection.issues.filter { $0.path.hasSuffix("/poetry/lines") }.allSatisfy { $0.severity == .warning })

        let moduleURL = fixtureURL.appendingPathComponent("LINES.lamp")
        _ = try LampModuleCompiler().compile(data: data, sourceFilename: "LINES.json", destinationURL: moduleURL)
        let library = LampLibrary(rootURL: fixtureURL.appendingPathComponent("Library"))
        _ = try await library.install(from: moduleURL)
        let chapter = try await library.chapter(moduleID: "LINES", bookNumber: 19, chapterNumber: 2)
        #expect(chapter.verses.count == Self.cases.count + 2)

        // Every verse that gives lines.
        for (index, verse) in chapter.verses.enumerated() where index < plain {
            let path = "/books/0/chapters/0/verses/\(index)/poetry/lines"
            #expect(warned.contains(path) == (verse.poetry?.lines == nil), "verse \(verse.number)")
            if index < Self.cases.count {
                #expect(verse.poetry?.lines == Self.cases[index].kept, "verse \(verse.number): \(Self.cases[index].lines)")
                #expect(verse.poetry?.indent == 1)
            }
        }
        #expect(chapter.verses[plain - 1].poetry == LampVersePoetry(lines: [LampVerseLine(offset: 24, indent: 1)]))
        // A verse with no lines is not warned of, and reads as it did.
        #expect(chapter.verses[plain].poetry == LampVersePoetry(indent: 2))
        #expect(!warned.contains("/books/0/chapters/0/verses/\(plain)/poetry/lines"))
        #expect(warned.count == Self.cases.filter { $0.kept == nil }.count)
    }
}
