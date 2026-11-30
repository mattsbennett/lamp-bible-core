import CryptoKit
import Foundation
import GRDB
import Testing
@testable import LampModuleKit

/// What today's translation import writes, row by row, held still.
///
/// The translation track (Documentation/RichModulesPlan.md) changes what the
/// collector writes: offsets in code points, poetry lines, heading kinds,
/// cross-references. Each step must leave alone what it does not mean to
/// change. So every source the import tests read is imported, written as
/// module JSON and compiled, and what it gives is compared with what it gave
/// before the work began: the JSON's `meta` and `books` by a digest of their
/// bytes, each heading row as written, and each verse row with its text and
/// its short columns as written and its annotations and notes by digest.
struct TranslationCompiledShapeTests {
    @Test(arguments: TranslationShapeFixtures.all.map(\.name))
    func asourceImportsToTheRowsItAlwaysHas(_ name: String) throws {
        let fixture = try #require(TranslationShapeFixtures.all.first { $0.name == name })
        let rows = try Self.rows(of: fixture.read())
        #expect(
            rows == Self.pinned[name],
            "compiled \(name):\n\(rows.map { "\"\($0)\"," }.joined(separator: "\n"))"
        )
    }

    @Test func everySourceIsPinned() {
        #expect(Set(TranslationShapeFixtures.all.map(\.name)) == Set(Self.pinned.keys))
        #expect(TranslationShapeFixtures.all.count == Set(TranslationShapeFixtures.all.map(\.name)).count)
    }

    // MARK: The open Bibles the bundle is built from

    /// The open Bibles the bundle is built from, where `LAMP_BIBLE_MODULES`
    /// names the modules repository: each verse's and each chapter's
    /// headings' JSON by digest, written to `LAMP_TRANSLATION_DIGESTS` (or a
    /// file in the temporary folder) for a later step to compare against.
    /// With `LAMP_TRANSLATION_DIGESTS_BASE` naming an earlier run, it says
    /// what moved: a verse whose text has no character of several code points
    /// is held to its digest, and one that has is counted. A baseline that is
    /// the file this run would write is refused before anything is read.
    @Test func theOpenBiblesDigestAsTheyDid() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let modules = environment["LAMP_BIBLE_MODULES"] else { return }
        let (output, base) = try Self.digestFiles(environment)
        let bibles = URL(fileURLWithPath: modules).appendingPathComponent("sources/bibles")
        let sources: [(name: String, path: String, septuagint: Bool)] = [
            ("WEB", "WEB_usfm", false),
            ("BSB", "BSB_strongs_usfm", false),
            ("Brenton", "eng-Brenton_usfm.zip", true),
            ("LXX", "grcbrent_usfm.zip", true),
            ("LSG", "fraLSG_usfm.zip", false),
        ]
        var lines: [String] = []
        for source in sources {
            let imported = try LampTranslationImporter(isSeptuagint: source.septuagint)
                .read(bibles.appendingPathComponent(source.path))
            let root = imported.moduleRoot(id: source.name, name: source.name, abbreviation: source.name)
            var verses = 0
            for book in root["books"] as? [[String: Any]] ?? [] {
                let bookNumber = book["number"] as? Int ?? 0
                for chapter in book["chapters"] as? [[String: Any]] ?? [] {
                    let chapterNumber = chapter["chapter"] as? Int ?? 0
                    if let headings = chapter["headings"] {
                        lines.append("\(source.name) h\(bookNumber * 1_000 + chapterNumber) \(try Self.digest(headings)) -")
                    }
                    for verse in chapter["verses"] as? [[String: Any]] ?? [] {
                        let text = (verse["content"] as? [String: Any])?["text"] as? String ?? ""
                        let marked = text.unicodeScalars.count != text.count
                        lines.append("\(source.name) \(verse["ref"] as? Int ?? 0) \(try Self.digest(verse)) \(marked ? "m" : "-")")
                        verses += 1
                    }
                }
            }
            print("TRANSLATION DIGESTS \(source.name) verses=\(verses)")
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: output)
        print("TRANSLATION DIGESTS written=\(lines.count) to \(output.path)")

        guard let base else { return }
        func entries(_ text: String) -> [String: (digest: String, marked: Bool)] {
            var entries: [String: (String, Bool)] = [:]
            for line in text.split(separator: "\n") {
                let fields = line.split(separator: " ")
                guard fields.count == 4 else { continue }
                entries["\(fields[0]) \(fields[1])"] = (String(fields[2]), fields[3] == "m")
            }
            return entries
        }
        let earlier = entries(try String(contentsOf: base, encoding: .utf8))
        let now = entries(lines.joined(separator: "\n"))
        #expect(Set(earlier.keys) == Set(now.keys), "rows came or went")
        var movedMarked: [String: Int] = [:]
        var marked: [String: Int] = [:]
        var movedUnmarked: [String] = []
        for (key, entry) in now.sorted(by: { $0.key < $1.key }) {
            let translation = String(key.split(separator: " ")[0])
            if entry.marked { marked[translation, default: 0] += 1 }
            guard let before = earlier[key], before.digest != entry.digest else { continue }
            if entry.marked {
                movedMarked[translation, default: 0] += 1
            } else {
                movedUnmarked.append(key)
            }
        }
        for source in sources {
            print("TRANSLATION DIGESTS \(source.name) moved=\(movedMarked[source.name] ?? 0) of marked=\(marked[source.name] ?? 0)")
        }
        #expect(movedUnmarked.isEmpty, "moved without a character of several code points: \(movedUnmarked.prefix(20))")
    }

    struct BaseIsOutput: Error, CustomStringConvertible {
        let path: String
        var description: String {
            "LAMP_TRANSLATION_DIGESTS_BASE is the file this run writes, \(path): name another for LAMP_TRANSLATION_DIGESTS"
        }
    }

    /// Where the digests are written, and the earlier run's to compare with.
    /// Refused when the two are one file: written over, the earlier run would
    /// be compared with itself and nothing could move. Asked before the
    /// Bibles are read. Found by Codex, reviewing the pin.
    static func digestFiles(_ environment: [String: String]) throws -> (output: URL, base: URL?) {
        let output = environment["LAMP_TRANSLATION_DIGESTS"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("lamp-translation-digests.txt")
        let base = environment["LAMP_TRANSLATION_DIGESTS_BASE"].map(URL.init(fileURLWithPath:))
        if let base, resolvedPath(base) == resolvedPath(output) {
            throw BaseIsOutput(path: output.path)
        }
        return (output, base)
    }

    /// A path standardized and with its links resolved (`/tmp` is
    /// `/private/tmp`), whether or not the file is there yet: the file's own
    /// where it is, else its folder's and its name.
    static func resolvedPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        let folder = (path as NSString).deletingLastPathComponent
        guard let real = realpath(folder, nil) else { return path }
        defer { free(real) }
        return (String(cString: real) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// A baseline that is the file the run writes is refused, however the two
    /// paths are spelled, and the default output counts as that file.
    @Test func adigestBaselineThatIsTheOutputIsRefused() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-digests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("digests.txt").path
        let link = folder.appendingPathComponent("link.txt").path
        try Data("x".utf8).write(to: URL(fileURLWithPath: file))
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
        let notThere = "/tmp/lamp-not-there-\(UUID().uuidString).txt"
        let defaultOutput = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-digests.txt").path

        let sameFile: [(output: String?, base: String)] = [
            (file, file),
            (file, folder.appendingPathComponent("sub/../digests.txt").path),
            (file, link),
            // Not written yet, and named once through /private.
            (notThere, "/private" + notThere),
            // No output named: the default is written.
            (nil, defaultOutput),
        ]
        for pair in sameFile {
            var environment = ["LAMP_TRANSLATION_DIGESTS_BASE": pair.base]
            environment["LAMP_TRANSLATION_DIGESTS"] = pair.output
            #expect(throws: BaseIsOutput.self, "\(environment)") { try Self.digestFiles(environment) }
        }
        let other = folder.appendingPathComponent("other.txt").path
        let files = try Self.digestFiles(["LAMP_TRANSLATION_DIGESTS": other, "LAMP_TRANSLATION_DIGESTS_BASE": file])
        #expect(files.output.path == other && files.base?.path == file)
        #expect(try Self.digestFiles([:]).base == nil)
    }

    // MARK: Rows

    static func rows(of imported: LampImportedTranslation) throws -> [String] {
        let json = try JSONSerialization.jsonObject(
            with: imported.moduleJSON(id: "TST", name: "Test", abbreviation: "TST")
        ) as? [String: Any] ?? [:]
        var rows = [
            "meta \(try digest(json["meta"] ?? NSNull()))",
            "books \(try digest(json["books"] ?? NSNull()))",
        ]

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-translation-shape-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try imported.compile(into: directory, id: "TST", name: "Test", abbreviation: "TST")
        let database = directory.appendingPathComponent("translation.sqlite")
        try ((Data(contentsOf: result.outputURL) as NSData).decompressed(using: .zlib) as Data).write(to: database)
        let queue = try DatabaseQueue(path: database.path)
        try queue.read { db in
            rows += try Row.fetchAll(db, sql: "SELECT * FROM headings ORDER BY id").map { row in
                "heading " + [
                    field(row, "book"), field(row, "chapter"), field(row, "before_verse"),
                    field(row, "level"), field(row, "text"),
                ].joined(separator: "|")
            }
            rows += try Row.fetchAll(db, sql: "SELECT * FROM verses ORDER BY id").map { row in
                "verse " + [
                    field(row, "ref"), field(row, "text"),
                    digest(row, "annotations_json"), digest(row, "footnotes_json"),
                    field(row, "footnote_refs_json"), field(row, "paragraph"), field(row, "poetry_json"),
                ].joined(separator: "|")
            }
        }
        return rows
    }

    /// A column's value as stored, every kind tagged — `s:` text, `i:`
    /// integer, `r:` real, `b:` blob, `∅` NULL — with `\` and `|` escaped, so
    /// a value holding the separator cannot read as two.
    private static func field(_ row: Row, _ column: String) -> String {
        let value: DatabaseValue = row[column]
        switch value.storage {
        case .null: return "∅"
        case .string(let text):
            return "s:" + text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "|", with: "\\|")
        case .int64(let number): return "i:\(number)"
        case .double(let number): return "r:\(number)"
        case .blob(let data): return "b:" + hex(SHA256.hash(data: data))
        }
    }

    /// The first twelve hex digits of a column's SHA-256, or ∅ for NULL.
    private static func digest(_ row: Row, _ column: String) -> String {
        guard let text: String = row[column] else { return "∅" }
        return hex(SHA256.hash(data: Data(text.utf8)))
    }

    /// The same of a JSON value, its keys sorted.
    static func digest(_ value: Any) throws -> String {
        hex(SHA256.hash(data: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: What they compiled to before the work began

    static let pinned: [String: [String]] = [
        "usfm-headings-paragraphs-spans": [
            #"meta 1537b8be0988"#,
            #"books 7849fe6c62a3"#,
            #"heading i:1|i:1|i:1|i:1|s:The Creation"#,
            #"verse i:1001001|s:In the beginning God created the heavens and the earth.|5abb80d19bef|∅|∅|i:1|∅"#,
            #"verse i:1001002|s:And the earth was without form, and void; and darkness was upon the deep.|fd2876c9b006|9b8e1d290dc0|s:[{"id":"1","offset":30}]|i:0|∅"#,
            #"verse i:1001003|s:And God said, Let there be light.|∅|∅|∅|i:1|∅"#,
            #"verse i:1002004|s:In the day that the LORD God made the earth,|21cb56e7bca6|∅|∅|i:0|∅"#,
        ],
        "usfm-poetry": [
            #"meta b60af6e9b066"#,
            #"books 9033f8e5887a"#,
            #"heading i:19|i:3|i:1|i:2|s:A Psalm of David."#,
            #"verse i:19003001|s:LORD, how are they increased that trouble me! many are they that rise up against me.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19003002|s:Many there be which say of my soul, There is no help for him in God. Selah|eb1c9f345b74|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19003003|s:But thou, O LORD, art a shield for me;|∅|∅|∅|i:0|s:{"indent":1,"stanzaBreak":true}"#,
            #"verse i:19004001|s:Hear me when I call,|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-psalm-title-in-first-verse": [
            #"meta cd3f6246259f"#,
            #"books 94fdb8f33423"#,
            #"heading i:19|i:3|i:1|i:1|s:Deliver Me, O LORD!"#,
            #"heading i:19|i:3|i:1|i:2|s:A Psalm of David."#,
            #"verse i:19003001|s:O LORD, how my foes have increased! How many rise up against me!|b3d7ee2174c3|e5e780079835|s:[{"id":"1","offset":0}]|i:0|s:{"indent":1}"#,
            #"verse i:19004001|s:For the choirmaster.|∅|∅|∅|i:0|∅"#,
            #"verse i:19005001|s:Give ear to my words.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-superscription-and-subscription": [
            #"meta 41fb99560d55"#,
            #"books f88b1a28a21a"#,
            #"verse i:35003019|s:He makes me walk upon the heights! For the choirmaster. With stringed instruments.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:38012001|s:This is the burden of the word of the LORD concerning Israel. Thus declares the LORD, who stretches out the heavens.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-descriptive-title-between-verses": [
            #"meta b60af6e9b066"#,
            #"books 3c79e9c31521"#,
            #"heading i:19|i:119|i:1|i:2|s:ALEPH"#,
            #"heading i:19|i:119|i:3|i:2|s:BETH"#,
            #"heading i:19|i:120|i:1|i:2|s:A Song of Ascents."#,
            #"verse i:19119001|s:Blessed are those whose ways are blameless.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19119002|s:Blessed are those who keep his statutes.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19119003|s:How can a young man keep his way pure?|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19120001|s:In my distress, I cried to Yahweh.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-descriptive-line-among-parts": [
            #"meta f329fae971ff"#,
            #"books 40369c5f7914"#,
            #"heading i:19|i:1|i:3|i:1|s:Section"#,
            #"heading i:19|i:119|i:9|i:1|s:Section"#,
            #"heading i:19|i:119|i:9|i:2|s:Subsection"#,
            #"heading i:19|i:119|i:9|i:2|s:Hebrew label"#,
            #"heading i:19|i:119|i:9|i:2|s:BETH"#,
            #"heading i:19|i:119|i:11|i:2|s:GIMEL"#,
            #"heading i:19|i:119|i:12|i:2|s:First label"#,
            #"heading i:19|i:119|i:12|i:1|s:Section"#,
            #"heading i:19|i:119|i:12|i:2|s:DALETH"#,
            #"verse i:19001001|s:First. Middle. Rest.|∅|∅|∅|i:0|∅"#,
            #"verse i:19001002|s:Second. Closing. still verse two.|∅|∅|∅|i:0|∅"#,
            #"verse i:19001003|s:Third.|∅|∅|∅|i:0|∅"#,
            #"verse i:19119008|s:Eighth.|∅|∅|∅|i:0|∅"#,
            #"verse i:19119009|s:Ninth.|∅|∅|∅|i:1|∅"#,
            #"verse i:19119010|s:Tenth.|∅|∅|∅|i:0|∅"#,
            #"verse i:19119011|s:Eleventh.|∅|∅|∅|i:1|∅"#,
            #"verse i:19119012|s:First half. Second half.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-closing-line": [
            #"meta f206c3e8dd9d"#,
            #"books b2a44e371e7a"#,
            #"verse i:19003001|s:Many say of me, A line marked as a title and the verse goes on.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19003002|s:But you are a shield.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:35003018|s:I will rejoice.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:35003019|s:He makes me walk upon the heights! For the choirmaster.|7436d753d323|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-note-words-after-a-verse-number": [
            #"meta eb94b0e57d4d"#,
            #"books 4deb04940d0c"#,
            #"verse i:40017020|s:It will move.|∅|9682c1c22e7b|s:[{"id":"1","offset":13}]|i:1|∅"#,
            #"verse i:40017022|s:He said, “He was numbered with the transgressors.”|∅|deb30d6006be|s:[{"id":"2","offset":50}]|i:0|∅"#,
        ],
        "usfm-note-words-inside-their-marker": [
            #"meta eb94b0e57d4d"#,
            #"books 16bad63c4914"#,
            #"verse i:1001001|s:In the beginning, God created.|∅|d647d290523b|s:[{"id":"1","offset":21}]|i:1|∅"#,
            #"verse i:1001002|s:The earth was formless.|∅|d7226080b61a|s:[{"id":"2","offset":23}]|i:0|∅"#,
            #"verse i:1001003|s:God said.|∅|a7c8d825d8ba|s:[{"id":"3","offset":9}]|i:0|∅"#,
            #"verse i:1001004|s:Gott.|∅|0c40fa45fcda|s:[{"id":"4","offset":5}]|i:0|∅"#,
        ],
        "usfm-words-of-christ": [
            #"meta 9acf12e26de2"#,
            #"books 3b8d80cf9700"#,
            #"verse i:41001014|s:Jesus came into Galilee, saying,|∅|∅|∅|i:1|∅"#,
            #"verse i:41001015|s:“The time is fulfilled and the kingdom is at hand.”|dbf78856ac09|e7eeb3ee4b85|s:[{"id":"1","offset":22}]|i:0|∅"#,
            #"verse i:41001016|s:He saw Simon and Andrew.|∅|547ec7d3c2b1|s:[{"id":"2","offset":23}]|i:0|∅"#,
            #"verse i:41001017|s:Come after me,|3187c1618aa0|∅|∅|i:0|∅"#,
            #"verse i:41001018|s:and I will make you fishers of men.|7f513ef081b7|∅|∅|i:0|∅"#,
        ],
        "usfm-note-references": [
            #"meta eb94b0e57d4d"#,
            #"books 901d0026c479"#,
            #"verse i:1001003|s:And God said, “Let there be light,” and there was light.|∅|c811ea47f05e|s:[{"id":"1","offset":35}]|i:1|∅"#,
            #"verse i:1001004|s:God saw the light.|∅|89fd7b83dd27|s:[{"id":"2","offset":18}]|i:0|∅"#,
        ],
        "usfm-heading-inside-a-verse": [
            #"meta b60af6e9b066"#,
            #"books a331068e6a6d"#,
            #"heading i:22|i:1|i:4|i:2|s:Beloved"#,
            #"heading i:22|i:1|i:5|i:2|s:Beloved"#,
            #"verse i:22001004|s:Take me away with you. We will be glad. They are right to love you.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:22001005|s:I am dark, but lovely.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "usfm-bridges-repeats-omissions": [
            #"meta 93d5870714c7"#,
            #"books c2214f1873a3"#,
            #"verse i:45001001|s:Paul, a servant.|∅|∅|∅|i:0|∅"#,
            #"verse i:45016025|s:Now to him who is able to establish you.|∅|∅|∅|i:1|∅"#,
        ],
        "usfm-books-outside-the-sixty-six": [
            #"meta 50f95b82bfc5"#,
            #"books c6d7cb7089e4"#,
            #"verse i:65001001|s:Jude, a servant of Jesus Christ.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-septuagint-esther-daniel": [
            #"meta 50f95b82bfc5"#,
            #"books 6fbaf6a024b4"#,
            #"verse i:17001001|s:In the second year of the reign of Artaxerxes the great.|∅|∅|∅|i:0|∅"#,
            #"verse i:27003024|s:And they walked in the midst of the fire.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-greek-esther-elsewhere": [
            #"meta 50f95b82bfc5"#,
            #"books c6d7cb7089e4"#,
            #"verse i:65001001|s:Jude, a servant of Jesus Christ.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-both-esthers-greek-first": [
            #"meta 50f95b82bfc5"#,
            #"books 2830dc173bb2"#,
            #"verse i:17001001|s:Esther, as EST.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-both-esthers-greek-second": [
            #"meta 50f95b82bfc5"#,
            #"books 2830dc173bb2"#,
            #"verse i:17001001|s:Esther, as EST.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-attribute-milestones": [
            #"meta d1ba1565430d"#,
            #"books 33d95f6354cb"#,
            #"heading i:41|i:7|i:14|i:1|s:What Defiles a Man"#,
            #"verse i:41007014|s:Once again Jesus called the crowd to Him and said, “All of you, listen.”|198a0d5c9c39|∅|∅|i:1|∅"#,
        ],
        "usfm-word-after-note-and-acrostic": [
            #"meta 396561c6ecc6"#,
            #"books 723b2a3e7134"#,
            #"heading i:19|i:119|i:9|i:2|s:ב BETH"#,
            #"verse i:19119008|s:I will keep Your statutes; do not utterly forsake me.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19119009|s:How can a young man keep his way pure? “By guarding it”|e3119a279cb1|bd64f7337ecc|s:[{"id":"1","offset":38}]|i:0|s:{"indent":1,"stanzaBreak":true}"#,
        ],
        "usfm-unknown-markers": [
            #"meta 93d5870714c7"#,
            #"books f395744a243e"#,
            #"verse i:43001001|s:In the beginning was the Word.|∅|∅|∅|i:1|∅"#,
        ],
        "usfm-compiles": [
            #"meta bbef5fa17dcf"#,
            #"books 23db136374c3"#,
            #"verse i:43003016|s:For God so loved the world.|b218a589298f|∅|∅|i:1|∅"#,
        ],
        "usfm-joel-hebrew": [
            #"meta 393b23f4d014"#,
            #"books f3772d80015e"#,
            #"verse i:29001020|s:a|∅|∅|∅|i:0|∅"#,
            #"verse i:29002027|s:b|∅|∅|∅|i:0|∅"#,
            #"verse i:29003005|s:c|∅|∅|∅|i:0|∅"#,
            #"verse i:29004021|s:d|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-joel-english": [
            #"meta 50f95b82bfc5"#,
            #"books aba883776a31"#,
            #"verse i:29001020|s:a|∅|∅|∅|i:0|∅"#,
            #"verse i:29002032|s:b|∅|∅|∅|i:0|∅"#,
            #"verse i:29003021|s:c|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-zip": [
            #"meta 50f95b82bfc5"#,
            #"books 0678021be507"#,
            #"verse i:1001001|s:In the beginning.|∅|∅|∅|i:0|∅"#,
            #"verse i:2001001|s:Now these are the names.|∅|∅|∅|i:0|∅"#,
        ],
        "usfm-folder": [
            #"meta 50f95b82bfc5"#,
            #"books 964f9216c621"#,
            #"verse i:40001001|s:The book of the generation.|∅|∅|∅|i:0|∅"#,
            #"verse i:41001001|s:The beginning of the gospel.|∅|∅|∅|i:0|∅"#,
        ],
        "osis-zip-a-book-per-file": [
            #"meta 50f95b82bfc5"#,
            #"books 964f9216c621"#,
            #"verse i:40001001|s:The book of the generation.|∅|∅|∅|i:0|∅"#,
            #"verse i:41001001|s:The beginning of the gospel.|∅|∅|∅|i:0|∅"#,
        ],
        "osis-milestones-header-markup": [
            #"meta 4c0bcab28ad6"#,
            #"books 610a9ab42208"#,
            #"heading i:19|i:23|i:1|i:2|s:A Psalm of David."#,
            #"heading i:40|i:5|i:1|i:1|s:The Beatitudes"#,
            #"verse i:19023001|s:The Lord is my shepherd.|f838cba0df02|∅|∅|i:0|∅"#,
            #"verse i:40005001|s:And seeing the multitudes, he went up into a mountain:|∅|∅|∅|i:1|∅"#,
            #"verse i:40005002|s:And he taught them, saying,|∅|∅|∅|i:0|∅"#,
            #"verse i:40005003|s:Blessed are the poor in spirit: for theirs is the kingdom of heaven.|c98320e2cefd|6a557813f0ea|s:[{"id":"1","offset":31}]|i:0|s:{"indent":1}"#,
            #"verse i:40005004|s:Blessed are they that mourn.|157216129fd8|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "osis-apostolic-bible-polyglot": [
            #"meta 9999c9b4cc0c"#,
            #"books bd648eddc5b1"#,
            #"verse i:1001002|s:earth was unseen and unready, is Laban x|12ddca8bd408|∅|∅|i:0|∅"#,
        ],
        "osis-one-line-groups": [
            #"meta 41fb99560d55"#,
            #"books 78f13fce1c4d"#,
            #"verse i:19001001|s:Blessed is the man.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19001002|s:But his delight is in the law.|∅|∅|∅|i:0|s:{"indent":1}"#,
        ],
        "osis-stanzas": [
            #"meta 41fb99560d55"#,
            #"books 765d3554f481"#,
            #"verse i:19001001|s:Blessed is the man who walks not astray.|∅|∅|∅|i:0|s:{"indent":1}"#,
            #"verse i:19001002|s:But his delight is in the law.|∅|∅|∅|i:0|s:{"indent":1,"stanzaBreak":true}"#,
        ],
        "zefania": [
            #"meta 60592e024e0a"#,
            #"books bdd8e4f78266"#,
            #"heading i:1|i:1|i:1|i:1|s:Die Schöpfung"#,
            #"verse i:1001001|s:Im Anfang schuf Gott Himmel und Erde.|a2a74ac69261|9ae5c8ab4cbd|s:[{"id":"1","offset":20}]|i:0|∅"#,
            #"verse i:1001002|s:Und die Erde war wüst.|∅|∅|∅|i:0|∅"#,
            #"verse i:43003016|s:Also hat Gott die Welt geliebt, daß er seinen eingeborenen Sohn gab.|a0d94388ec09|∅|∅|i:0|∅"#,
        ],
        "xml-bible-named": [
            #"meta 50f95b82bfc5"#,
            #"books 812fa068da6c"#,
            #"verse i:1001001|s:In the beginning.|∅|∅|∅|i:0|∅"#,
        ],
        "xml-bible-beblia": [
            #"meta 50f95b82bfc5"#,
            #"books 61727872eb33"#,
            #"verse i:43003016|s:For God so loved the world.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-ztext-osis": [
            #"meta 6187f6d59e89"#,
            #"books d163984f4bba"#,
            #"heading i:19|i:3|i:1|i:2|s:A Psalm of David."#,
            #"verse i:1001001|s:In the beginning God created.|b7a1a1e35d22|∅|∅|i:1|∅"#,
            #"verse i:1001002|s:he made the stars also.|a1a7ea24c5c9|∅|∅|i:0|∅"#,
            #"verse i:19003001|s:LORD, how are they increased that trouble me!|∅|∅|∅|i:0|∅"#,
            #"verse i:40005003|s:Blessed are the poor in spirit:|ec6f2af02ce3|∅|∅|i:0|∅"#,
            #"verse i:40005004|s:Blessed are they that mourn.|157216129fd8|∅|∅|i:0|∅"#,
        ],
        "sword-locked": [
            #"meta 50f95b82bfc5"#,
            #"books 61727872eb33"#,
            #"verse i:43003016|s:For God so loved the world.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-locked-latin1": [
            #"meta 50f95b82bfc5"#,
            #"books ae2735a2cd1b"#,
            #"verse i:43001001|s:Au commencement était la Parole, et la Parole était avec Dieu, et la Parole était Dieu.|∅|∅|∅|i:0|∅"#,
            #"verse i:43001002|s:Elle était au commencement avec Dieu.|∅|∅|∅|i:0|∅"#,
            #"verse i:43001003|s:Toutes choses ont été faites par elle, et rien de ce qui a été fait n'a été fait sans elle.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-rawtext-gbf": [
            #"meta ba73945ae8cb"#,
            #"books 9ebbd6c28c4b"#,
            #"verse i:1001001|s:In the beginning God created the heaven.|fe60839dcca0|∅|∅|i:0|∅"#,
            #"verse i:1001002|s:And the earth was without form.|∅|∅|∅|i:1|∅"#,
            #"verse i:40005003|s:Blessed are the poor in spirit:|3e435f27e043|32548367f2a4|s:[{"id":"1","offset":30}]|i:0|∅"#,
        ],
        "sword-ztext4-thml": [
            #"meta ae8f67ab2bb6"#,
            #"books 10fb47e2adde"#,
            #"verse i:40011028|s:Come unto me, all ye that labour & are heavy laden.|5b0b7611dd2a|c4eb436730b6|s:[{"id":"1","offset":12}]|i:0|∅"#,
        ],
        "sword-rawtext4-latin1": [
            #"meta 50f95b82bfc5"#,
            #"books 1827066ed366"#,
            #"verse i:43001001|s:Au commencement était la Parole.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-conf-alone": [
            #"meta 50f95b82bfc5"#,
            #"books 812fa068da6c"#,
            #"verse i:1001001|s:In the beginning.|∅|∅|∅|i:0|∅"#,
        ],
        "sword-zipped": [
            #"meta 50f95b82bfc5"#,
            #"books 3631d33652e3"#,
            #"verse i:66022021|s:The grace of our Lord be with you all.|∅|∅|∅|i:0|∅"#,
        ],
    ]
}
