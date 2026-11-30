import Foundation
import GRDB
import LampCore
import LampModuleKit
import Testing

struct LampLibraryTranslationImportTests {
    private let bundledKJV = LampInstalledModule(
        id: "KJVs", kind: .translation, name: "King James Version", abbreviation: "KJV", isBundled: true
    )

    @Test func onlyATranslationTheUserInstalledIsReplaced() {
        let earlier = LampInstalledModule(id: "imported-nasb", kind: .translation, name: "NASB 1995", abbreviation: "nasb")
        let replacing = LampTranslationImporter.destination(abbreviation: "NASB", installed: [bundledKJV, earlier])
        #expect(replacing.moduleID == "imported-nasb")
        #expect(replacing.replacedModuleID == "imported-nasb")

        let dictionary = LampInstalledModule(id: "imported-NASB", kind: .dictionary, name: "Not a Bible")
        let avoiding = LampTranslationImporter.destination(abbreviation: "NASB", installed: [dictionary])
        #expect(avoiding.moduleID == "imported-NASB-2")
        #expect(avoiding.replacedModuleID == nil)

        let bundled = LampInstalledModule(id: "imported-KJV", kind: .translation, name: "Bundled", isBundled: true)
        #expect(LampTranslationImporter.destination(abbreviation: "KJV", installed: [bundled]).moduleID == "imported-KJV-2")
    }

    @Test func aTranslationAlreadyShownUnderTheAbbreviationIsFound() {
        let destination = LampTranslationImporter.destination(abbreviation: "kjv", installed: [bundledKJV])
        #expect(LampTranslationImporter.translation(sharingAbbreviation: "kjv", installed: [bundledKJV], except: destination) == bundledKJV)
    }

    /// An imported Bible's tags and notes land on their words for core's
    /// readers, which count code points, with no help from the tag's own
    /// `text`: the import writes one, but another writer need not, and a
    /// reader without it cuts the word from the verse by the offsets alone.
    /// Pointed Hebrew is more code points than Characters, so offsets left
    /// in Characters cut the wrong letters.
    @Test func animportedTagLandsOnItsWordByItsOffsetsAlone() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-import-offsets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let imported = try LampTranslationImporter().read(data: Data(#"""
            \id GEN
            \c 1
            \p
            \v 1 In the beginning \w בְּרֵאשִׁית|strong="H7225"\w*\f + \ft Or In a beginning\f* \w בָּרָא|strong="H1254"\w* \w אֱלֹהִים|strong="H430"\w* created.
            """#.utf8), filename: "hebrew.usfm")
        let compiled = try imported.compile(into: folder, id: "imported-HEB", name: "Hebrew Words", abbreviation: "HEB")

        // Each tag's own text taken out of the stored JSON.
        let database = folder.appendingPathComponent("hebrew.sqlite")
        try ((Data(contentsOf: compiled.outputURL) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        let stored = try Self.strippingAnnotationTexts(of: 1_001_001, in: database)
        try ((Data(contentsOf: database) as NSData).compressed(using: .zlib) as Data).write(to: compiled.outputURL)

        let library = LampLibrary(rootURL: folder.appendingPathComponent("Library"))
        _ = try await library.install(from: compiled.outputURL)
        let chapter = try await library.chapter(moduleID: "imported-HEB", bookNumber: 1, chapterNumber: 1)
        let verse = try #require(chapter.verses.first)
        #expect(verse.text == "In the beginning בְּרֵאשִׁית בָּרָא אֱלֹהִים created.")
        #expect(verse.annotations.map(\.text) == ["בְּרֵאשִׁית", "בָּרָא", "אֱלֹהִים"])

        // The note's marker sits straight after the word it follows.
        let study = try #require(try await library.verseStudyData(moduleID: "imported-HEB", reference: 1_001_001))
        let marker = try #require(study.footnoteReferences.first?.offset)
        #expect(String(String.UnicodeScalarView(verse.text.unicodeScalars.prefix(marker))) == "In the beginning בְּרֵאשִׁית")

        var analyzer = LampStrongsAnalyzer(key: "H1254", translationID: "imported-HEB", translationName: "Hebrew Words")
        analyzer.add(reference: 1_001_001, text: stored.text, annotationsJSON: stored.annotations)
        #expect(analyzer.analysis().occurrences.map(\.text) == ["בָּרָא"])
    }

    /// Takes each tag's own `text` out of a verse's stored JSON, and gives
    /// back the verse's text and the JSON left.
    private static func strippingAnnotationTexts(of reference: Int, in database: URL) throws -> (text: String, annotations: String) {
        let queue = try DatabaseQueue(path: database.path)
        defer { try? queue.close() }
        return try queue.write { db in
            let row = try #require(try Row.fetchOne(
                db, sql: "SELECT text, annotations_json FROM verses WHERE ref = ?", arguments: [reference]
            ))
            let json: String = row["annotations_json"]
            var annotations = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
            #expect(annotations.allSatisfy { $0["text"] != nil })
            for index in annotations.indices { annotations[index]["text"] = nil }
            let stripped = String(
                decoding: try JSONSerialization.data(withJSONObject: annotations, options: [.sortedKeys]), as: UTF8.self
            )
            try db.execute(sql: "UPDATE verses SET annotations_json = ? WHERE ref = ?", arguments: [stripped, reference])
            return (row["text"], stripped)
        }
    }
}
