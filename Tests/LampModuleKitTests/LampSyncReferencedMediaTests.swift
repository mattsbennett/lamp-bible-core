import Foundation
import LampModuleKit
import Testing

struct LampSyncReferencedMediaTests {
    private enum TransferFailure: Error, Equatable {
        case unavailable
    }

    @Test func missingDownloadFailsBatchButLaterFileCanArriveAndRetrySkipsIt() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-media-transfer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = LampSyncReferencedMedia.Item(
            remotePath: "first", localURL: root.appendingPathComponent("nested/first")
        )
        let second = LampSyncReferencedMedia.Item(
            remotePath: "second", localURL: root.appendingPathComponent("nested/second")
        )
        await #expect(throws: TransferFailure.unavailable) {
            try await LampSyncReferencedMedia.downloadMissing([first, second]) { path in
                if path == "first" { throw TransferFailure.unavailable }
                return Data("second body".utf8)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: first.localURL.path))
        #expect(try Data(contentsOf: second.localURL) == Data("second body".utf8))

        try await LampSyncReferencedMedia.downloadMissing([first, second]) { path in
            if path == "second" { throw TransferFailure.unavailable }
            return Data("first body".utf8)
        }
        #expect(try Data(contentsOf: first.localURL) == Data("first body".utf8))
    }

    /// A folder where a picture goes is not the picture: it is left as it
    /// is, nothing is asked of the server for it, the phase says why it is
    /// not complete, and the other files still arrive.
    @Test func aFolderWhereAFileGoesIsReportedAndLeftAlone() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-media-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let blocked = LampSyncReferencedMedia.Item(remotePath: "CommentaryMedia/c/plate.jpg", localURL: root.appendingPathComponent("plate.jpg"))
        let other = LampSyncReferencedMedia.Item(remotePath: "CommentaryMedia/c/map.jpg", localURL: root.appendingPathComponent("map.jpg"))
        try FileManager.default.createDirectory(at: blocked.localURL, withIntermediateDirectories: false)
        try Data("kept".utf8).write(to: blocked.localURL.appendingPathComponent("inside"))
        var asked: [String] = []

        await #expect(throws: LampSyncReferencedMedia.DownloadError.placeIsAFolder("CommentaryMedia/c/plate.jpg")) {
            try await LampSyncReferencedMedia.downloadMissing([blocked, other]) { path in
                asked.append(path)
                return Data("a picture".utf8)
            }
        }

        #expect(asked == ["CommentaryMedia/c/map.jpg"])
        #expect(try Data(contentsOf: other.localURL) == Data("a picture".utf8))
        #expect(try Data(contentsOf: blocked.localURL.appendingPathComponent("inside")) == Data("kept".utf8))
        #expect(LampSyncReferencedMedia.DownloadError.placeIsAFolder("x").localizedDescription.contains("folder"))
    }

    /// A folder in the way of one picture and a failed read of another: the
    /// read is what the phase reports, so a caller that waits on a folder
    /// as "not there yet" does not take the failed read for that too.
    @Test func aFailedReadIsReportedOverAFolderInTheWay() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-media-folder-read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let blocked = LampSyncReferencedMedia.Item(remotePath: "CommentaryMedia/c/a.jpg", localURL: root.appendingPathComponent("a.jpg"))
        let unread = LampSyncReferencedMedia.Item(remotePath: "CommentaryMedia/c/b.jpg", localURL: root.appendingPathComponent("b.jpg"))
        try FileManager.default.createDirectory(at: blocked.localURL, withIntermediateDirectories: false)

        await #expect(throws: TransferFailure.unavailable) {
            try await LampSyncReferencedMedia.downloadMissing([blocked, unread]) { _ in
                throw TransferFailure.unavailable
            }
        }
        await #expect(throws: LampSyncReferencedMedia.DownloadError.placeIsAFolder("CommentaryMedia/c/a.jpg")) {
            try await LampSyncReferencedMedia.downloadMissing([blocked, unread]) { _ in Data("b".utf8) }
        }
    }

    @Test func failedUploadKeepsBatchIncompleteAfterLaterFilePublishes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-media-upload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstURL = root.appendingPathComponent("first")
        let secondURL = root.appendingPathComponent("second")
        let publishedURL = root.appendingPathComponent("published")
        try Data("first body".utf8).write(to: firstURL)
        try Data("second body".utf8).write(to: secondURL)
        let items = [
            LampSyncReferencedMedia.Item(remotePath: "first", localURL: firstURL),
            LampSyncReferencedMedia.Item(remotePath: "second", localURL: secondURL),
        ]
        await #expect(throws: TransferFailure.unavailable) {
            try await LampSyncReferencedMedia.uploadAll(
                items,
                readLocal: { try Data(contentsOf: $0) },
                publish: { path, data in
                    if path == "first" { throw TransferFailure.unavailable }
                    try data.write(to: publishedURL)
                }
            )
        }
        #expect(try Data(contentsOf: publishedURL) == Data("second body".utf8))
    }
}
