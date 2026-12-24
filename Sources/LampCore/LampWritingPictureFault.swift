import Foundation
import LampModuleKit

/// A writing with a picture link, or an entry in its picture list, that
/// leads to no file here. Its words are whole.
public struct LampWritingPictureFault: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case anotherWriting, brokenLink, missingFile, unreadableList, other
    }

    /// The writing's own module here, not the name it is published under.
    public let moduleID: String
    public let id: String
    public let title: String
    public let reason: Reason
    /// The files it names that aren't here, by filename.
    public let missingFiles: [String]

    init(_ writing: LampDevotional, error: Error, mediaRootURL: URL, fileManager: FileManager = .default) {
        moduleID = writing.moduleID
        id = writing.id
        title = writing.title
        let folder = LampPortableDevotionalMedia.folderURL(rootURL: mediaRootURL, scope: .devotional, ownerID: writing.id)
        let content = (try? LampPersonalWritingFile.contentJSON(for: writing)) ?? writing.content
        let named = LampPortableDevotionalMedia.ownReferences(
            in: LampPortableDevotionalMedia.plainMarkdown(from: content) ?? content, devotionalID: writing.id
        ).map(\.filename) + LampPortableDevotionalMedia.usableFilenames(in: writing.mediaJSON)
        var seen = Set<LampExactID>()
        missingFiles = named.filter { name in
            guard seen.insert(LampExactID(name)).inserted else { return false }
            let values = try? folder?.appendingPathComponent(name)
                .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values?.isRegularFile != true || values?.isSymbolicLink == true
        }
        reason = switch error {
        case LampPortableDevotionalMedia.ReferenceError.wrongDevotional: .anotherWriting
        case is LampPortableDevotionalMedia.ReferenceError: .brokenLink
        // A title kept in the link reads as part of the filename, so the
        // file it asks for is missing while the picture is right here.
        case LampWebDAVCompatibilityError.missingDevotionalMedia: missingFiles.isEmpty ? .brokenLink : .missingFile
        default: (try? LampPortableDevotionalMedia.filenames(in: writing.mediaJSON)) == nil ? .unreadableList : .other
        }
    }

    private var name: String { title.isEmpty ? "Untitled" : title }

    private var because: String {
        switch reason {
        case .anotherWriting: "it links to a picture that belongs to another writing"
        case .brokenLink: "one of its picture links isn’t written correctly"
        case .missingFile: "a picture or recording it uses can’t be found"
        case .unreadableList: "its list of pictures can’t be read"
        case .other: "it couldn’t be prepared"
        }
    }

    /// Why sync left this writing's words here.
    public var waitingToSync: String {
        "“\(name)” hasn’t synced because \(because). It’s safe here and will sync once that’s fixed"
    }

    /// What a backup or an export the person asked for is missing.
    public var leftOut: String {
        "“\(name)” was included, but \(because)"
    }

    /// One line for several writings, naming the first two.
    public static func line(_ sentences: [String]) -> String? {
        guard !sentences.isEmpty else { return nil }
        let more = sentences.count - 2
        return sentences.prefix(2).joined(separator: ". ") + (more > 0 ? ". And \(more) more" : "")
    }
}
