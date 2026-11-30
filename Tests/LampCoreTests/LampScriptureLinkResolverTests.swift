import Foundation
@testable import LampModuleKit
import Testing
@testable import LampCore

/// Core's commentary reader (`annotatedScriptureLinks`) and the resolver
/// read the same passages from a text, over every annotated text of the
/// commentary examples, as written and with each `scripture` annotation
/// renamed `crossref` and `cross-reference`, which both read as scripture.
/// Each text is compared as the compiler stores it
/// (`LampCommentaryBlocks.writtenForOlderReaders`): a passage given by
/// `refs` alone gains the first as `sv`, which is all the reader reads (a
/// 2.2 text, stored as written, keeps that gap: record 0090's follow-ups).
struct LampScriptureLinkResolverTests {
    private static func annotatedTexts(in value: Any) -> [[String: Any]] {
        if let object = value as? [String: Any] {
            var found: [[String: Any]] = []
            if object["text"] is String, object["annotations"] != nil { found.append(object) }
            for key in object.keys.sorted() { found += annotatedTexts(in: object[key]!) }
            return found
        }
        if let array = value as? [Any] { return array.flatMap(annotatedTexts(in:)) }
        return []
    }

    private static func renamed(_ object: [String: Any], to type: String) -> [String: Any] {
        var object = object
        object["annotations"] = (object["annotations"] as? [Any] ?? []).map { value -> Any in
            guard var annotation = value as? [String: Any], annotation["type"] as? String == "scripture" else { return value }
            annotation["type"] = type
            return annotation
        }
        return object
    }

    @Test func theReaderAndTheResolverReadTheSamePassages() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var compared = 0, passages = 0
        for name in ["commentary_rich_example", "commentary_example", "commentary_simple_example"] {
            let data = try Data(contentsOf: root.appendingPathComponent("Schemas/\(name).json"))
            for written in Self.annotatedTexts(in: try JSONSerialization.jsonObject(with: data)) {
                for type in ["scripture", "crossref", "cross-reference"] {
                    var issues: [ModuleValidationIssue] = []
                    // Renamed once stored: `cross-reference` is 2.2's, which
                    // is stored as written, and a 2.3 text refuses it.
                    let object = Self.renamed(LampCommentaryBlocks.writtenForOlderReaders(written, path: "", issues: &issues), to: type)
                    let encoded = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                    let read = Set(LampLibrary.annotatedScriptureLinks(fromJSONString: String(decoding: encoded, as: UTF8.self))
                        .map { "\($0.startReference)-\($0.endReference.map(String.init) ?? "")" })
                    let content = try JSONDecoder().decode(LampBookAnnotatedText.self, from: encoded)
                    let resolved = LampBookTextResolver.resolve(content, footnoteNumbers: [:], containingKind: "commentary")
                    let drawn = Set(resolved.runs.compactMap(\.bookScripture).map { "\($0.start)-\($0.end.map(String.init) ?? "")" })
                    #expect(read == drawn, "\(name) \(type) \(object)")
                    compared += 1
                    passages += read.count
                }
            }
        }
        #expect(compared > 0 && passages > 0, "\(compared) texts, \(passages) passages")
    }
}
