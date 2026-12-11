import Foundation

/// A human label for a writing's file, so a tab beside "Main Prose" reads the
/// same way rather than as a raw filename. In core because a writing chat's
/// links name these files, and both apps draw them by these names.
public enum LampWorkspaceDocumentTitle {
    /// `outline.md` becomes "Outline", `deck-format.md` "Deck Format".
    ///
    /// A word that already carries a capital is left exactly as typed, so
    /// `README.md` and `DEVOTIONAL_CONTEXT.md` are not retitled into something
    /// their author did not write.
    public static func formatted(_ path: String) -> String {
        let filename = (path as NSString).lastPathComponent
        // A dotfile's name is its identity — `.mcp.json` means something that
        // "Mcp" does not — so it is shown as written.
        guard filename.unicodeScalars.first != "." else { return filename }
        let stem = (filename as NSString).deletingPathExtension
        let source = stem.isEmpty ? filename : stem
        let words = source.unicodeScalars
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "." || $0.properties.isWhitespace })
            .map { String(String.UnicodeScalarView($0)) }
        guard !words.isEmpty else { return filename }
        return words.map { word in
            word.contains(where: \.isUppercase) ? word : word.capitalized
        }.joined(separator: " ")
    }

    /// Titles for several files at once, keyed by the path each was given.
    ///
    /// Two files can format to one title — `deck/notes.md` and `notes.md`, or
    /// `outline.md` beside `outline.txt`. Where that happens the whole path is
    /// used for every file that collided, because a tab bar in which two tabs
    /// read alike is worse than one that reads less prettily.
    public static func titles(for paths: [String]) -> [String: String] {
        var byTitle: [String: [String]] = [:]
        for path in paths {
            byTitle[formatted(path), default: []].append(path)
        }
        var result: [String: String] = [:]
        for (title, paths) in byTitle {
            for path in paths {
                result[path] = paths.count == 1 ? title : path
            }
        }
        return result
    }
}
