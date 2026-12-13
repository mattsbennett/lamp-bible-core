import Foundation
import Testing
@testable import LampModuleKit

struct LampUnicodeArchiveTrapTests {
    private let first = LampSyncArchive.Entry(
        path: "Compatibility/Notes/Café.lamp", data: Data([1]), modifiedAt: .distantPast
    )
    private let second = LampSyncArchive.Entry(
        path: "Compatibility/Notes/Cafe\u{301}.lamp", data: Data([2]), modifiedAt: .distantPast
    )

    @Test func compatibilityPathsKeepFirstPayload() throws {
        let manifest = LampCompatibilityManifest(files: [
            .init(path: "Notes/Cafe\u{301}.lamp", data: first.data, baseRevision: nil)
        ])
        try manifest.validatePayloads(in: [first, second])
    }

    // Compare unvalidated entries directly since archive validation rejects duplicate paths.
    @Test func observedPathsKeepFirstPayload() {
        let observed = LampSyncArchive(entries: [first, second])
        #expect(LampSyncSettingsArchive.preservesOtherContents(from: observed, to: .init(entries: [first])))
        #expect(!LampSyncSettingsArchive.preservesOtherContents(from: observed, to: .init(entries: [second])))
    }

    @Test func currentPathsKeepFirstPayload() {
        let current = LampSyncArchive(entries: [first, second])
        #expect(LampSyncSettingsArchive.preservesOtherContents(from: .init(entries: [first]), to: current))
        #expect(!LampSyncSettingsArchive.preservesOtherContents(from: .init(entries: [second]), to: current))
    }
}
