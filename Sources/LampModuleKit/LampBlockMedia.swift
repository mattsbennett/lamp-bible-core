import Foundation

/// Media shared by commentary volumes and lexicon articles.
enum LampBlockMedia {
    /// A picture or sound a block or annotation names, the kind it needs,
    /// and where it is named.
    struct MediaReference {
        let id: String?
        let type: String?
        let path: String
        /// An annotation a reader cannot decode, so it shows nothing.
        var unreadable = false
        /// A `mediaId` on a block that draws no media.
        var misplaced = false
        /// Placed outside its text, so drawn nowhere.
        var outside = false
        /// Where its kind is written, to be told at if it is no kind.
        var typePath: String? = nil
    }

    /// Image and audio blocks name their own kind. An annotation can
    /// optionally say which kind it expects.
    static func collectMediaIDs(
        inBlocks value: Any, path: String, into named: inout [MediaReference], allAnnotations: Bool = false
    ) {
        guard let list = value as? [Any] else { return }
        // A reader may drop a child. Keep the positions as written.
        func visit(_ raw: Any, at path: String) {
            guard let object = raw as? [String: Any] else { return }
            if let type = object["type"] as? String, ["image", "audio"].contains(type) {
                named.append(MediaReference(id: object["mediaId"] as? String, type: type, path: path))
            } else if let id = object["mediaId"] as? String, !id.isEmpty {
                // Kept by the model, drawn by nothing: a figure's picture is
                // its image child's. Found by Codex. An empty one names none.
                named.append(MediaReference(id: nil, type: nil, path: "\(path)/mediaId", misplaced: true))
            }
            for (index, child) in ((object["children"] as? [Any]) ?? []).enumerated() { visit(child, at: "\(path)/children/\(index)") }
        }
        // A lexicon owns every annotation as written, even in a cell
        // skipped by the table layout. Keep its exact path for diagnostics.
        func annotations(_ raw: Any, at path: String) {
            if let list = raw as? [Any] {
                for (i, child) in list.enumerated() { annotations(child, at: "\(path)/\(i)") }
            } else if let object = raw as? [String: Any] {
                collectMediaIDs(inText: object, path: path, into: &named, article: true)
                for (key, child) in object where key != "annotations" { annotations(child, at: "\(path)/\(key)") }
            }
        }
        for (index, item) in list.enumerated() {
            let blockPath = "\(path)/\(index)"
            visit(item, at: blockPath)
            if allAnnotations {
                annotations(item, at: blockPath)
                continue
            }
            guard JSONSerialization.isValidJSONObject(item), let data = try? JSONSerialization.data(withJSONObject: item),
                  let block = try? JSONDecoder().decode(LampBookContentBlock.self, from: data) else { continue }
            for field in LampBookDrawnText.lines(of: block, figures: .asParts).joined() {
                let length = field.text.text.unicodeScalars.count
                for annotation in field.text.annotations where annotation.type == "media" {
                    // Within the text it is in, by the projection's rule: a
                    // span starting within it is clipped to it, not lost; a
                    // point anywhere up to its end is kept. Found by Codex.
                    let start = annotation.start, end = annotation.end
                    if !(start >= 0 && end >= start && (start == end ? start <= length : start < length)) {
                        named.append(MediaReference(id: nil, type: nil, path: blockPath, outside: true))
                    }
                    // Told at the block: the model keeps no path within it.
                    named.append(MediaReference(id: annotation.data?.mediaID, type: mediaKind(annotation.data?.mediaType), path: blockPath, typePath: blockPath))
                }
            }
        }
    }

    /// The media a plain annotated text's own annotations name. Where Rule
    /// B1 holds the text to the older reader (`olderReaderChecked`), an
    /// annotation it refuses is not told again here.
    static func collectMediaIDs(
        inText value: Any, path: String, into named: inout [MediaReference],
        olderReaderChecked: Bool = false, article: Bool = false
    ) {
        guard let annotations = (value as? [String: Any])?["annotations"] as? [Any] else { return }
        for (index, value) in annotations.enumerated() {
            guard let annotation = value as? [String: Any], annotation["type"] as? String == "media" else { continue }
            // Read as a reader reads it, before its media is looked for:
            // one without its offsets was skipped there, and its media was
            // still found here. Found by Codex.
            let readable = JSONSerialization.isValidJSONObject(annotation)
                && (try? JSONSerialization.data(withJSONObject: annotation)).flatMap { try? JSONDecoder().decode(LampBookAnnotation.self, from: $0) } != nil
            if olderReaderChecked, !LampCommentaryBlocks.phoneReads(annotation) { continue }
            if !readable {
                named.append(MediaReference(id: nil, type: nil, path: "\(path)/annotations/\(index)", unreadable: true))
                continue
            }
            // One outside its text is refused by Rule B1, which reads every
            // plain text this does; its payload is read here all the same.
            let data = annotation["data"] as? [String: Any]
            // A kind given as no string is no kind: read as none, it passed
            // any entry. Found by Codex.
            let wanted = data?["mediaType"]
            named.append(MediaReference(
                id: data?["mediaId"] as? String,
                type: wanted == nil || wanted is NSNull ? nil : mediaKind((wanted as? String) ?? "\u{0}"),
                path: article ? "\(path)/annotations/\(index)" : "\(path)/annotations/\(index)/data",
                typePath: "\(path)/annotations/\(index)/data/mediaType"
            ))
        }
    }

    /// A media annotation's kind: `image` or `audio`, nil for none given,
    /// and "" for any other, which is refused.
    private static func mediaKind(_ given: String?) -> String? {
        guard let given else { return nil }
        return ["image", "audio"].contains(given) ? given : ""
    }

    /// The book schema's `mediaReference`, each field of the kind it says.
    private static let mediaKeys: Set<String> = [
        "id", "type", "filename", "mimeType", "size", "width", "height", "duration", "waveform", "transcription", "alt", "created",
    ]

    @discardableResult
    static func validate(
        _ value: Any?, named namedMedia: [MediaReference], kind: LampBookMediaFiles.Kind,
        issues: inout [ModuleValidationIssue]
    ) -> [[String: Any]] {
        let media = entries(value, kind: kind, issues: &issues)
        var typeByID: [[UInt8]: String] = [:]
        for entry in media {
            if let id = entry["id"] as? String { typeByID[Array(id.utf8)] = entry["type"] as? String ?? "" }
        }
        for named in namedMedia {
            if named.outside {
                issues.append(.init(severity: .warning, path: named.path, message: "A media annotation lies outside its text, so nothing is drawn or played here."))
                continue
            }
            if named.misplaced {
                issues.append(.init(severity: .error, path: named.path, message: "Only an image or audio block draws media; give the picture as an image block, a figure's as its child."))
                continue
            }
            if named.unreadable {
                issues.append(.init(severity: .error, path: named.path, message: "A media annotation a reader cannot read: its offsets, and its data's fields, are of the kinds the schema says."))
                continue
            }
            guard let id = named.id, !id.isEmpty else {
                issues.append(.init(severity: .error, path: named.path, message: "An image or audio block, or a media annotation, names its media by `mediaId`."))
                continue
            }
            if named.type == "" {
                issues.append(.init(severity: .error, path: named.typePath ?? named.path, message: "A media annotation's kind is image or audio."))
                continue
            }
            guard let type = typeByID[Array(id.utf8)] else {
                issues.append(.init(
                    severity: kind == .dictionary ? .error : .warning, path: named.path,
                    message: "No media entry has the id \"\(id)\", so nothing is drawn or played here."
                ))
                continue
            }
            if let wanted = named.type, wanted != type {
                issues.append(.init(
                    severity: kind == .dictionary ? .error : .warning, path: named.path,
                    message: "The media \"\(id)\" is \(type), where \(wanted) is wanted, so nothing is drawn or played here."
                ))
            }
        }
        return media
    }

    private static func entries(
        _ value: Any?, kind: LampBookMediaFiles.Kind, issues: inout [ModuleValidationIssue]
    ) -> [[String: Any]] {
        guard let value, !(value is NSNull) else { return [] }
        guard let list = value as? [Any] else {
            issues.append(.init(severity: .error, path: "/media", message: "Media is a list."))
            return []
        }
        var media: [[String: Any]] = []
        var ids: Set<[UInt8]> = []
        var files = LampMediaPaths()
        for (index, value) in list.enumerated() {
            let path = "/media/\(index)"
            guard let entry = value as? [String: Any] else {
                issues.append(.init(severity: .error, path: path, message: "A media entry is an object."))
                continue
            }
            for key in entry.keys.sorted() where !mediaKeys.contains(key) {
                issues.append(.init(severity: .error, path: "\(path)/\(LampBookUnread.escaped(key))",
                                    message: "A media entry gives no `\(key)`: nothing reads it, so it would be left out."))
            }
            func refuse(_ key: String, _ message: String) {
                issues.append(.init(severity: .error, path: "\(path)/\(key)", message: message))
            }
            // Readers key by String, so IDs must have one spelling.
            if let id = entry["id"] as? String, LampBookMediaFiles.isPlainMediaPath(id) {
                if !ids.insert(Array(id.utf8)).inserted { refuse("id", "Another media entry has the id \"\(id)\".") }
            } else {
                refuse("id", "A media entry's id is ASCII letters, digits, `.`, `_` and `-`, not starting with `.`, 255 bytes at most.")
            }
            if !["image", "audio"].contains(entry["type"] as? String ?? "") { refuse("type", "A media entry is an image or audio.") }
            if let filename = entry["filename"] as? String,
               LampBookMediaFiles.relativePath(forFilename: filename, kind: kind) == filename {
                if let clash = files.insert(filename) {
                    refuse("filename", clash)
                }
            } else {
                refuse("filename", "A media file is one name of ASCII letters, digits, `.`, `_` and `-`, not starting with `.`, 255 bytes at most, in no folder.")
            }
            if (entry["mimeType"] as? String)?.isEmpty != false { refuse("mimeType", "A media entry gives its MIME type.") }
            for (key, least) in [("size", 0), ("width", 1), ("height", 1), ("created", Int.min)] where entry[key] != nil {
                guard let whole = LampJSONNumber.wholeNumber(entry[key]), whole >= least else {
                    refuse(key, "A media entry's \(key) is a whole number\(least == Int.min ? "" : " of at least \(least)").")
                    continue
                }
            }
            if entry["duration"] != nil,
               !(LampJSONNumber.number(entry["duration"]).map { LampJSONNumber.number($0, isIn: 0...Double.infinity) } ?? false) {
                refuse("duration", "A duration is a number of seconds.")
            }
            if let waveform = entry["waveform"] {
                let samples = waveform as? [Any]
                let readable = samples?.allSatisfy { sample in
                    guard let value = LampJSONNumber.number(sample) else { return false }
                    return LampJSONNumber.number(value, isIn: 0...1)
                } ?? false
                if !readable { refuse("waveform", "A waveform is a list of numbers from 0 to 1.") }
            }
            for key in ["transcription", "alt"] where entry[key] != nil && !(entry[key] is String) {
                refuse(key, "A media entry's \(key) is words.")
            }
            media.append(entry)
        }
        return media
    }
}
