import Foundation
import GRDB
import LampModuleKit
import Testing
@testable import LampCore

/// A module file the person chose asks before it replaces a different one.
struct LampModuleReplacementTests {
    private typealias Fixture = LampModuleMediaImportTests.Fixture
    private typealias Question = LampModuleReplacementQuestion

    private func book(_ title: String, version: String? = nil, in fixture: Fixture) throws -> URL {
        var json = try #require(JSONSerialization.jsonObject(
            with: Data(LampModuleMediaImportTests.book.utf8)) as? [String: Any])
        var meta = try #require(json["meta"] as? [String: Any])
        meta["title"] = title
        meta["version"] = version
        json["meta"] = meta
        let folder = UUID().uuidString
        let plain = try fixture.compiled(JSONSerialization.data(withJSONObject: json), id: "B", in: folder)
        return try fixture.carrying(
            plain, files: [("two.png", LampModuleMediaImportTests.two)], named: folder + "-carrying")
    }

    /// Everything the library keeps of its modules, by path.
    private func kept(_ fixture: Fixture) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for folder in ["Databases", "Modules", "Media"] {
            let root = fixture.libraryRoot.appendingPathComponent(folder)
            for case let path as String in FileManager.default.enumerator(atPath: root.path) ?? .init() {
                let file = root.appendingPathComponent(path)
                if let data = try? Data(contentsOf: file) { files[folder + "/" + path] = data }
            }
        }
        return files
    }

    private func question(_ outcome: LampModuleInstallOutcome) throws -> Question {
        guard case .asks(let question) = outcome else { throw CocoaError(.featureUnsupported) }
        return question
    }

    private func installation(_ outcome: LampModuleInstallOutcome) throws -> LampModuleInstallation {
        guard case .installed(let installation) = outcome else { throw CocoaError(.featureUnsupported) }
        return installation
    }

    @Test func aDifferentFileAsksAndChangesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try installation(try await fixture.library.installAsking(from: book("First", version: "2", in: fixture)))
        // A picture missing here would come back if the file went in.
        try FileManager.default.removeItem(
            at: fixture.libraryRoot.appendingPathComponent("Media/Books/B/two.png"))
        let before = try kept(fixture)
        let file = try book("Second", version: "1", in: fixture)

        let asked = try question(try await fixture.library.installAsking(from: file))
        #expect(asked.moduleID == "B" && asked.kind == .book)
        #expect(asked.installed == .init(name: "First", version: "2"))
        #expect(asked.file == .init(name: "Second", version: "1"))
        #expect(asked.fileAge == .older)
        #expect(try kept(fixture) == before)
        #expect(try asked.isAbout(file) && !asked.isAbout(book("Third", version: "1", in: fixture)))

        let installed = try installation(try await fixture.library.installAsking(from: file, answering: asked))
        #expect(installed.module.name == "Second")
        #expect(installed.media.files.map(\.outcome) == [.placed])
        #expect(try await fixture.library.installedModules().map(\.name) == ["Second"])
    }

    @Test func anEditionAgreedToGoesWithoutAQuestionAndNoOtherDoes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        func revision() async throws -> LampModuleRevision? {
            try await LampModuleRevision(fileAt: #require(try fixture.library.installedModuleFiles().first).fileURL)
        }
        try await fixture.library.install(from: book("First", in: fixture))
        let first = try #require(try await revision())
        let file = try book("Second", in: fixture)
        #expect(try installation(try await fixture.library.installAsking(from: file, replacing: first)).module.name == "Second")
        _ = try question(try await fixture.library.installAsking(from: book("Third", in: fixture), replacing: first))
        #expect(try await fixture.library.installedModules().map(\.name) == ["Second"])
    }

    @Test func theSameFileAsksNothingAndPutsItsPicturesBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try book("First", in: fixture)
        _ = try installation(try await fixture.library.installAsking(from: file))
        let picture = fixture.libraryRoot.appendingPathComponent("Media/Books/B/two.png")
        try FileManager.default.removeItem(at: picture)

        let again = try installation(try await fixture.library.installAsking(from: file))
        #expect(again.media.files.map(\.outcome) == [.placed])
        #expect(try Data(contentsOf: picture) == LampModuleMediaImportTests.two)

        let plain = try fixture.compiled(Data(LampModuleMediaImportTests.translation.utf8), id: "T", in: "plain")
        _ = try installation(try await fixture.library.installAsking(from: plain))
        _ = try installation(try await fixture.library.installAsking(from: plain))
    }

    @Test(arguments: [true, false])
    func anAnswerIsOnlyForTheFilesItWasGivenFor(installedChanges: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.library.install(from: book("First", in: fixture))
        let file = try book("Second", in: fixture)
        let asked = try question(try await fixture.library.installAsking(from: file))
        let third = try book("Third", in: fixture)
        if installedChanges {
            try await fixture.library.install(from: third)
        } else {
            try Data(contentsOf: third).write(to: file)
        }
        let before = try kept(fixture)

        let again = try question(try await fixture.library.installAsking(from: file, answering: asked))
        #expect(again.installed?.name == (installedChanges ? "Third" : "First"))
        #expect(again.file.name == (installedChanges ? "Second" : "Third"))
        #expect(try kept(fixture) == before)
        #expect(try installation(try await fixture.library.installAsking(from: file, answering: again))
            .module.name == again.file.name)
    }

    /// What is there still counts as installed, whatever is left of it.
    @Test(arguments: ["database", "archive", "both", "archive gone", "database gone"])
    func damagedModulesAreAskedAboutToo(damage: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.library.install(from: book("First", version: "2", in: fixture))
        let (database, archive) = try (fixture.stored("Databases", "sqlite"), fixture.stored("Modules", "lamp"))
        let garbage = Data("damaged".utf8)
        if ["database", "both"].contains(damage) { try garbage.write(to: database) }
        if ["archive", "both"].contains(damage) { try garbage.write(to: archive) }
        if damage == "archive gone" { try FileManager.default.removeItem(at: archive) }
        if damage == "database gone" { try FileManager.default.removeItem(at: database) }
        let before = try kept(fixture)
        let file = try book("Second", version: "3", in: fixture)

        let asked = try question(try await fixture.library.installAsking(from: file))
        #expect(asked.installed == (damage == "both" ? nil : .init(name: "First", version: "2")))
        #expect(asked.fileAge == (damage == "both" ? .unknown : .newer))
        #expect(try kept(fixture) == before)
        #expect(try installation(try await fixture.library.installAsking(from: file, answering: asked))
            .module.name == "Second")
    }

    @Test(arguments: [
        ("1", "2", Question.FileAge.older), ("1.10", "1.9", .newer), ("2", "1.9.9", .newer), ("1.0.1", "1", .newer),
        ("1", "1.0", .unknown), ("1", nil, .unknown), (nil, "1", .unknown), ("2b", "1", .unknown),
        ("2", "1.", .unknown), ("", "1", .unknown), ("99999999999999999999", "1", .unknown), ("٢", "1", .unknown),
    ] as [(String?, String?, Question.FileAge)])
    private func ageIsByTheVersionsNumbers(file: String?, installed: String?, age: Question.FileAge) {
        #expect(Question.age(of: file, beside: installed) == age)
    }

    @Test func onlyBooksAndDictionariesHaveVersions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        func ask(_ id: String, _ json: (String) -> String) async throws -> Question {
            let first = try fixture.compiled(Data(json("1").utf8), id: id, in: "first")
            let second = try fixture.compiled(Data(json("2").utf8), id: id, in: "second")
            try await fixture.library.install(from: first)
            return try question(try await fixture.library.installAsking(from: second))
        }
        let dictionary = try await ask("D") {
            #"{"meta":{"schemaVersion":"2.1","id":"D","type":"dictionary","name":"D","version":"\#($0)"},"#
                + #""entries":[{"key":"a","lemma":"a","senses":[{"definition":"\#($0)"}]}]}"#
        }
        #expect(dictionary.installed?.version == "1" && dictionary.file.version == "2" && dictionary.fileAge == .newer)
        let bible = try await ask("T") {
            LampModuleMediaImportTests.translation.replacingOccurrences(of: "In the beginning", with: "Words \($0)")
        }
        #expect(bible.installed == .init(name: "T", version: nil) && bible.fileAge == .unknown)
        // The one number a writing has is its file format's.
        let writing = try await ask("w") {
            #"{"meta":{"schemaVersion":"\#($0).0","id":"w","type":"devotional","title":"W"},"#
                + #""content":[{"type":"paragraph","content":{"text":"Words"}}]}"#
        }
        #expect(writing.file == .init(name: "W", version: nil) && writing.fileAge == .unknown)
    }

    @Test func aVersionThatIsNotTextIsNone() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.library.install(from: book("First", in: fixture))
        let plain = try fixture.compiled(Data(LampModuleMediaImportTests.book.utf8), id: "B", in: "plain")
        let file = try fixture.carrying(plain) { try $0.execute(sql: "UPDATE book_modules SET version = x'FF00'") }
        #expect(try question(try await fixture.library.installAsking(from: file)).fileAge == .unknown)
    }

    @Test func anotherKindIsStillRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try await fixture.library.install(from: book("First", in: fixture))
        let bible = try fixture.compiled(Data(LampModuleMediaImportTests.translation
            .replacingOccurrences(of: #""id":"T""#, with: #""id":"B""#).utf8), id: "B", in: "bible")
        await #expect(throws: LampLibraryError.moduleKindConflict(id: "B", installed: .book, incoming: .translation)) {
            try await fixture.library.installAsking(from: bible)
        }
    }
}
