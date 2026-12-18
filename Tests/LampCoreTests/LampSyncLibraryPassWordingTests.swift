import Foundation
import LampCore
import LampModuleKit
import Testing

struct LampSyncLibraryPassWordingTests {
    private func check(_ original: String, mac: String?, phone: String?, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(mac == original, sourceLocation: sourceLocation)
        #expect(phone == original.replacingOccurrences(of: "this Mac", with: "this iPhone"), sourceLocation: sourceLocation)
    }

    @Test func installErrorsNameTheDevice() {
        typealias Failure = LampSyncLibrarySide.PassError
        check(
            "Notes/study.lamp was erased on this Mac while sync was running, so it was left for the next sync.",
            mac: Failure.erasedHereDuringThePass("Notes/study.lamp").errorDescription,
            phone: Failure.erasedHereDuringThePass("Notes/study.lamp", here: "this iPhone").errorDescription
        )
        check(
            "outline.md was deleted on this Mac while sync was running, so it was left deleted.",
            mac: Failure.deletedHereDuringThePass("outline.md").errorDescription,
            phone: Failure.deletedHereDuringThePass("outline.md", here: "this iPhone").errorDescription
        )
        check(
            "map.png was not installed: a folder or a link is where it goes on this Mac, so it was left alone.",
            mac: Failure.occupied("map.png").errorDescription,
            phone: Failure.occupied("map.png", here: "this iPhone").errorDescription
        )
        check(
            "map.png was not installed: a different picture is already where it goes on this Mac, so it was left alone.",
            mac: Failure.anotherPictureIsHere("map.png").errorDescription,
            phone: Failure.anotherPictureIsHere("map.png", here: "this iPhone").errorDescription
        )
    }

    @Test func aReservedModuleIDNamesTheDevice() {
        let modules = [LampInstalledModuleFile(
            module: LampInstalledModule(id: "notes", kind: .notes, name: "Notes"),
            fileURL: URL(fileURLWithPath: "/notes.lamp")
        )]
        check(
            "Its ID, “notes”, is the one Lamp Bible publishes every note or writing under, so it is kept on this Mac rather than published.",
            mac: LampSyncLocalFiles.installedModules(modules).unplaceable.first?.reason,
            phone: LampSyncLocalFiles.installedModules(modules, here: "this iPhone").unplaceable.first?.reason
        )
    }

    @Test func pictureRefusalsNameTheDevice() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let media = LampCommentaryMediaPlacement.directory(in: root)
        func placements(at library: URL) -> (LampCommentaryMediaPlacement, LampCommentaryMediaPlacement) {
            let ids = ["R", "blocked", "study", "Study"]
            return (
                .init(libraryRoot: library, commentariesHere: ids, remotePaths: []),
                .init(libraryRoot: library, commentariesHere: ids, remotePaths: [], here: "this iPhone")
            )
        }
        // A file in the directory's place makes listing it fail even as root.
        try files.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: media)
        let (unreadable, phoneUnreadable) = placements(at: root)
        check(
            "Media/Commentaries on this Mac could not be read, so whose a folder in it is cannot be told, and the picture was left on the server.",
            mac: unreadable.refusal(forRemotePath: "CommentaryMedia/R/map.png"),
            phone: phoneUnreadable.refusal(forRemotePath: "CommentaryMedia/R/map.png")
        )
        try files.removeItem(at: media)
        for folder in ["R/folder.png", "study"] {
            try files.createDirectory(at: media.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for name in ["R/Map.png", "blocked", "study/map.png"] {
            try Data("picture".utf8).write(to: media.appendingPathComponent(name))
        }
        let (mac, phone) = placements(at: root)
        func refusal(_ path: String, _ original: String) {
            check(original, mac: mac.refusal(forRemotePath: path), phone: phone.refusal(forRemotePath: path))
        }
        refusal("CommentaryMedia/blocked/map.png",
                "A link, or something other than a folder, is on the way to where this picture goes on this Mac, so it was left alone.")
        refusal("CommentaryMedia/R/folder.png",
                "A folder or a link is where this picture goes on this Mac, so it was left alone.")
        refusal("CommentaryMedia/R/map.png",
                "Something named map.png in another spelling is where this picture goes on this Mac, so both were left alone.")
        refusal("CommentaryMedia/study/map.png",
                "Its folder on this Mac, Media/Commentaries/study, would be another commentary's too, or its name is not one a folder of pictures can have, so the picture was left on the server.")
        check(
            "Its pictures, in Media/Commentaries/study, share that folder with another commentary's as this Mac compares names, so they stay on this Mac.",
            mac: mac.unsyncable(commentaries: ["study"]).first?.reason,
            phone: phone.unsyncable(commentaries: ["study"]).first?.reason
        )
    }
}
