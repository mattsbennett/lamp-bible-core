import Foundation
import LampModuleKit

/// What to tell the person of files that wait for another device's copy
/// (`LampSyncBundlePass.Outcome.awaitingNamedCopy`). iCloud usually brings one
/// within minutes, so nothing is said until a wait has lasted an hour.
enum LampSyncLateCopies {
    static let quietTime: Int64 = 60 * 60 * 1_000

    /// The files whose wait is worth saying, in path order.
    static func late(_ awaiting: [String: Int64], now: Int64) -> [String] {
        awaiting.filter { $0.value.distance(to: now) >= Int(quietTime) }.keys.sorted()
    }

    /// Nil where there is nothing to say. `names` are what the person calls
    /// modules and decks, by path.
    static func notice(_ paths: [String], names: [String: String] = [:]) -> String? {
        var said: [String] = []
        for thing in paths.map({ described($0, names: names) }) where !said.contains(thing) { said.append(thing) }
        guard !said.isEmpty else { return nil }
        let more = said.count - 3
        let list = (said.prefix(3) + (more > 0 ? ["\(more) more"] : []))
            .formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        let isOne = said.count == 1
        return "\(isOne ? "A newer copy" : "Newer copies") of \(list) \(isOne ? "is" : "are") still coming from another device. "
            + "Your changes here are kept, and will be sent once \(isOne ? "it arrives" : "they arrive"). "
            + "Opening Lamp on the other device can help."
    }

    private static func described(_ path: String, names: [String: String]) -> String {
        let file = LampPath.splitLast(path).name
        let id = LampSyncFolderLayout.remoteModuleID(of: path)
        switch LampSyncFolderLayout.kind(of: path) {
        case .module(.notes) where LampExactID.same(id, LampSyncLibrarySide.remoteNotesModuleID): return "your notes"
        case .module(.devotionals) where LampExactID.same(id, LampSyncLibrarySide.remoteWritingModuleID): return "your writing"
        case .module(.highlights): return "your highlights"
        case .writingReview: return "a writing’s review marks"
        case .workspaceFile: return "a writing’s files"
        case .module: return "“\(names[path] ?? id ?? file)”"
        default: return "“\(names[path] ?? file)”"
        }
    }

    /// The names of these files' modules and decks, as far as they can be read.
    static func names(of paths: [String], in library: LampLibrary) async -> [String: String] {
        let modules = (try? await library.installedModules().map { ($0.id, $0.name) }) ?? []
        let editable = (try? await library.editableModules().map { ($0.id, $0.name) }) ?? []
        let decks = LampPresentationDeckStore(rootURL: library.rootURL).decksDirectoryURL
        var names: [String: String] = [:]
        for path in paths {
            if LampSyncFolderLayout.kind(of: path) == .deck {
                let file = decks.appendingPathComponent(LampPath.splitLast(path).name)
                names[path] = (try? Data(contentsOf: file)).flatMap(LampPresentationDeckStore.stated(in:))?.name
            } else if let id = LampSyncFolderLayout.remoteModuleID(of: path) {
                names[path] = (editable + modules).first { LampExactID.same($0.0, id) && !$0.1.isEmpty }?.1
            }
        }
        return names
    }
}
