import Foundation
import LampCore
import LampModuleKit
import Testing

struct LampBibleShelfTests {
    private func counts(_ numbers: some Sequence<Int>) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: numbers.map { ($0, 1) })
    }

    private var septuagint: [Int: Int] {
        var books = counts(1...39)
        books[16] = nil
        books[15] = 23
        books[19] = 151
        return books
    }

    @Test func sectionsFollowThePickerWithBiblicalLanguagesLast() throws {
        let shelf = LampBibleShelf([
            .init(id: "LXX", kind: .translation, name: "Septuagint", language: "grc", coveredBooks: septuagint),
            .init(id: "Brenton", kind: .translation, name: "Brenton", language: "en", coveredBooks: septuagint),
            .init(id: "NT", kind: .translation, name: "Greek", language: "grc-x-koine", coveredBooks: counts(40...66)),
            .init(id: "OT", kind: .translation, name: "Hebrew", language: "hbo", coveredBooks: counts(1...39)),
            .init(id: "Unknown", kind: .translation, name: "Unknown"),
            .init(id: "LSG", kind: .translation, name: "Segond", language: "fr"),
            .init(id: "WEB", kind: .translation, name: "World English Bible", abbreviation: "WEB",
                  language: "en-US", isBundled: true, tagsStrongs: true, coveredBooks: counts(1...66)),
        ], locale: Locale(identifier: "fr_FR"))
        #expect(shelf.sections.map(\.id) == ["fr", "en", "other", "biblical"])
        #expect(shelf.sections.last?.title == "Biblical Languages")
        #expect(shelf.sections.map { $0.rows.map(\.moduleID) } == [
            ["LSG"], ["WEB", "Brenton"], ["Unknown"], ["OT", "NT", "LXX"]
        ])
        let row = try #require(shelf.sections.first { $0.id == "en" }?.rows.first)
        #expect(row.name == "World English Bible")
        #expect(row.abbreviation == "WEB")
        #expect(row.language == "en-US")
        #expect(row.tagsStrongs)
        #expect(row.coverage == .wholeBible)
        #expect(row.coverageLine == "Whole Bible")
    }

    @Test func theSeptuagintHoldsTheOldTestament() throws {
        for language in ["grc", "en"] {
            let row = try row(septuagint, language: language)
            #expect(row.coverage == .oldTestament)
            #expect(row.coverageLine == "Old Testament only")
            #expect(!row.includesApocrypha)
        }
        var partial = septuagint
        partial[15] = 10
        #expect(try row(partial).coverage == .books(38))
    }

    @Test func testamentsAndPartsDependOnTheActualBooks() throws {
        #expect(try row(counts(1...39)).coverage == .oldTestament)
        let nt = try row(counts(40...66))
        #expect(nt.coverage == .newTestament)
        #expect(nt.coverageLine == "New Testament only")
        #expect(!nt.tagsStrongs)
        #expect(try row(counts([19, 43])).coverageLine == "2 books")
        #expect(try row([19: 150]).coverageLine == "1 book")
        #expect(try row(counts(1...40)).coverage == .books(40))
        #expect(try row(counts(39...66)).coverage == .books(28))
    }

    @Test func additionalBooksAreMarkedSeparately() throws {
        var books = septuagint
        books[67] = 14
        let old = try row(books)
        #expect(old.includesApocrypha)
        #expect(old.coverageLine == "Old Testament with Apocrypha")
        #expect(try row(counts(1...67)).coverageLine == "Whole Bible with Apocrypha")
        #expect(try row(counts(40...67)).coverageLine == "New Testament with Apocrypha")
        let partial = try row(counts(2...67))
        #expect(partial.coverage == .books(65))
        #expect(partial.coverageLine == "65 books with Apocrypha")
        #expect(try row(counts([67])).coverageLine == "Apocrypha")
    }

    @Test func noListedBooksOmitsCoverage() throws {
        #expect(try row([:]).coverageLine == nil)
    }

    @Test func pickerAndShelfRecognizeNehemiahWithinEzra() throws {
        var books = septuagint.merging(counts(40...66)) { old, _ in old }
        for chapters in [23, 10] {
            books[15] = chapters
            let module = LampInstalledModule(id: "T", kind: .translation, name: "Text", coveredBooks: books)
            let shelf = try row(books)
            #expect((LampBibleShelf.Coverage(books) == .wholeBible) == (chapters == 23))
            #expect(module.holdsWholeBible == (chapters == 23))
            #expect(module.holdsWholeBible == (shelf.coverage == .wholeBible))
        }
    }

    @Test func otherModulesLeaveTheShelfEmpty() {
        #expect(LampBibleShelf([.init(id: "D", kind: .dictionary, name: "Words")]).sections.isEmpty)
    }

    @Test func anOfferedModuleIsListedOnlyWhileNoneIsHeld() {
        let bsb = LampInstalledModule(id: "BSB", kind: .translation, name: "Berean Standard Bible")
        func offers(heldIDs: [String], offering: [LampOfferedModule] = [.kjv]) -> [String] {
            LampBibleShelf([bsb], offering: offering, heldIDs: heldIDs).offers.map(\.id)
        }
        #expect(offers(heldIDs: ["BSB"]) == ["KJV"])
        #expect(offers(heldIDs: ["BSB", "KJV"]).isEmpty, "held, though the shelf was given no KJV: it is hidden")
        #expect(offers(heldIDs: ["BSB", "KJVs"]).isEmpty, "held under its earlier ID")
        #expect(offers(heldIDs: ["BSB", "imported-KJV"]) == ["KJV"], "the reader's own import is another module")
        #expect(offers(heldIDs: ["BSB"], offering: []).isEmpty, "not offered here")
        #expect(LampBibleShelf([bsb]).offers.isEmpty)
    }

    private func row(_ books: [Int: Int], language: String = "en") throws -> LampBibleShelf.Row {
        let shelf = LampBibleShelf([
            .init(id: "T", kind: .translation, name: "Text", language: language, coveredBooks: books)
        ])
        return try #require(shelf.sections.first?.rows.first)
    }
}
