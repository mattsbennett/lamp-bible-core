import Foundation
import LampModuleKit

/// A writing with a picture link, or an entry in its picture list, that
/// leads to no file here. Its words are whole.
public struct LampWritingPictureFault: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case anotherWriting, brokenLink, titledLink, missingFile, unreadableList, other
    }

    /// The writing as the server has it, where its words here wait.
    public enum ServerCopy: String, Codable, Sendable {
        case none, earlier
        /// Saved elsewhere since, and set aside here for the person to choose.
        case later
    }

    /// The writing's own module here, not the name it is published under.
    public let moduleID: String
    public let id: String
    public let title: String
    public let reason: Reason
    /// The link that can't be followed, as written.
    public let link: String?
    /// The file that `link` or the list names, for showing.
    public let file: String?
    /// Whether the writing's picture list names `file`. Taking the picture
    /// out of the words leaves it listed.
    public let isListed: Bool
    /// The files it names that aren't here, by filename.
    public let missingFiles: [String]
    /// Nil for a file the person asked for.
    public internal(set) var onServer: ServerCopy?

    init(_ writing: LampDevotional, error: Error, mediaRootURL: URL) {
        moduleID = writing.moduleID
        id = writing.id
        title = writing.title
        let content = (try? LampPersonalWritingFile.contentJSON(for: writing)) ?? writing.content
        let markdown = LampPortableDevotionalMedia.plainMarkdown(from: content) ?? content
        let listed = LampPortableDevotionalMedia.usableFilenames(in: writing.mediaJSON)
        let named = LampPortableDevotionalMedia.ownReferences(in: markdown, devotionalID: writing.id).map(\.filename)
        missingFiles = Self.missing(named + listed, of: writing.id, mediaRootURL: mediaRootURL)
        let titled = LampPortableDevotionalMedia.firstTitledLink(in: markdown, devotionalID: writing.id)
        reason = switch error {
        case LampPortableDevotionalMedia.ReferenceError.wrongDevotional: .anotherWriting
        case is LampPortableDevotionalMedia.ReferenceError: .brokenLink
        case LampWebDAVCompatibilityError.missingDevotionalMedia:
            !missingFiles.isEmpty ? .missingFile : titled != nil ? .titledLink : .other
        default: (try? LampPortableDevotionalMedia.filenames(in: writing.mediaJSON)) == nil ? .unreadableList : .other
        }
        link = switch reason {
        case .anotherWriting, .brokenLink:
            LampPortableDevotionalMedia.firstUnreadableLink(in: markdown, devotionalID: writing.id)
        case .titledLink: titled
        case .missingFile, .unreadableList, .other: nil
        }
        file = reason == .missingFile ? missingFiles.first : link.flatMap(LampPortableDevotionalMedia.filename(inLink:))
        isListed = file.map { name in listed.contains { LampExactID.same($0, name) } } ?? false
    }

    /// The names, once each, with no file of this writing's here.
    private static func missing(_ names: [String], of id: String, mediaRootURL: URL) -> [String] {
        let folder = LampPortableDevotionalMedia.folderURL(rootURL: mediaRootURL, scope: .devotional, ownerID: id)
        var seen = Set<LampExactID>()
        return names.filter { name in
            guard seen.insert(LampExactID(name)).inserted else { return false }
            let values = try? folder?.appendingPathComponent(name)
                .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values?.isRegularFile != true || values?.isSymbolicLink == true
        }
    }

    /// Whether everything it waited for has since come.
    func isMended(mediaRootURL: URL) -> Bool {
        reason == .missingFile && Self.missing(missingFiles, of: id, mediaRootURL: mediaRootURL).isEmpty
    }

    private var name: String { title.isEmpty ? "Untitled" : title }

    private static func shown(_ text: String?, upTo length: Int = 60) -> String {
        guard let text else { return "" }
        return text.count > length ? text.prefix(length - 1) + "…" : text
    }

    private var problem: String {
        switch reason {
        case .anotherWriting:
            "it links to another writing’s picture" + (file == nil ? "" : ", “\(Self.shown(file))”")
        case .brokenLink: "Lamp can’t follow this link in it: `\(Self.shown(link))`"
        case .titledLink: "older versions of Lamp can’t read a picture link with a title: `\(Self.shown(link))`"
        case .missingFile:
            "its file “\(Self.shown(file))” can’t be found" + (onServer == nil ? "" : " here or on the server")
        case .unreadableList: "its list of pictures can’t be read"
        case .other: "Lamp couldn’t prepare it"
        }
    }

    /// A picture added again has a new filename, so the old link has to go
    /// as well. Nothing in an editor takes a file off the list.
    private var remedy: String {
        switch reason {
        case .anotherWriting: "Take the link out, and add the picture to this writing if you want it here."
        case .brokenLink, .titledLink: "Take it out and add the picture again."
        case .missingFile where !isListed: "Take it out, and add it again if you have it."
        case .missingFile, .unreadableList: "Copy its words into a new writing and add the pictures there."
        case .other: "Copy its words into a new writing."
        }
    }

    /// Why sync left this writing's words here, and what to do.
    public var waitingToSync: String {
        let elsewhere = switch onServer {
        case .earlier: " Your other devices still show the earlier version."
        case .later: " Your other devices show a version saved later."
        case ServerCopy.none?: " The writing is only on this device."
        case nil: ""
        }
        return "“\(name)” is waiting to sync. \(problem.prefix(1).uppercased() + problem.dropFirst()). \(remedy)\(elsewhere)"
    }

    /// What a backup or an export the person asked for is missing.
    public var leftOut: String { "“\(name)” was included, but \(problem)." }

    /// What to say of the writings that wait, a line for each of the first
    /// three.
    public static func waitingLines(_ waiting: [LampWritingPictureFault]) -> [String] {
        let more = waiting.count - 3
        return waiting.prefix(3).map(\.waitingToSync)
            + (more > 0 ? [more == 1 ? "1 more writing is waiting." : "\(more) more writings are waiting."] : [])
    }
}
