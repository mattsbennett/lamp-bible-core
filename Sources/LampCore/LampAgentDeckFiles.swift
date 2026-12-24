import Foundation

/// The deck an agent writes in a workspace, and what Lamp keeps beside it to
/// tell its changes from the reader's. All are paths under the workspace.
public enum LampAgentDeckFiles {
    public static let deck = "presentation.lampdeck"
    /// The deck's bytes as Lamp last imported them.
    public static let imported = ".lamp/presentation-imported.lampdeck"
    /// The deck as that import saved it in the library.
    public static let inLibrary = ".lamp/presentation-in-library.lampdeck"
    /// What the agent is told of its last import.
    public static let status = "presentation-import.json"

    /// The files as they read under a rescued writing's ID. The same bytes
    /// always give the same answer, so files that matched still match.
    /// Fields this build has no name for stay, and so does a file it can't
    /// read.
    struct Rewrite {
        let to: String

        func deck(_ data: Data) -> Data {
            edited(data) { deck in
                guard let id = deck["id"] as? String else { return false }
                deck["id"] = LampWorkspaceCopies.copiedDeckID(id, to: to)
                if var source = deck["source"] as? [String: Any] {
                    source["id"] = to
                    deck["source"] = source
                }
                return true
            }
        }

        func status(_ data: Data) -> Data {
            edited(data) { status in
                guard let id = status["deckID"] as? String else { return rename(&status, key: "lastImport") }
                if let message = status["message"] as? String {
                    status["message"] = message.replacingOccurrences(
                        of: filename(id), with: filename(LampWorkspaceCopies.copiedDeckID(id, to: to)))
                }
                rename(&status, key: "lastImport")
                return rename(&status)
            }
        }

        private func filename(_ id: String) -> String {
            LampPresentationDeckStore(rootURL: URL(fileURLWithPath: "/")).deckFileURL(for: id).lastPathComponent
        }

        @discardableResult
        private func rename(_ status: inout [String: Any], key: String? = nil) -> Bool {
            if let key {
                guard var inner = status[key] as? [String: Any], rename(&inner) else { return false }
                status[key] = inner
                return true
            }
            guard let id = status["deckID"] as? String else { return false }
            status["deckID"] = LampWorkspaceCopies.copiedDeckID(id, to: to)
            return true
        }

        private func edited(_ data: Data, _ change: (inout [String: Any]) -> Bool) -> Data {
            guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], change(&object),
                  let edited = try? JSONSerialization.data(
                      withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            else { return data }
            return edited
        }
    }

    /// What goes with the deck, and how each is rewritten.
    static func records(_ rewrite: Rewrite) -> [(name: String, rewrite: (Data) -> Data)] {
        [(inLibrary, rewrite.deck), (status, rewrite.status), (imported, rewrite.deck)]
    }
}
