import Testing
import LampModuleKit

/// What an app may call of `LampBookMediaFiles` without `@testable`: the
/// spelling rule a caller applies to one listing of a commentary folder's
/// parent, so it lists that parent once a pass rather than once a picture.
struct LampBookMediaFilesPublicTests {
    @Test func theSpellingRuleIsAnAppsToApplyToOneListing() {
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["Study"]) == false)
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["STUDY", "creeds"]) == false)
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["study"]))
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["Study", "study"]))
        #expect(LampBookMediaFiles.names("study", itselfAmong: ["creeds"]))
        #expect(LampBookMediaFiles.names("study", itselfAmong: []))
    }

    /// Core's reason for a commentary whose ID isn't one plain ASCII name,
    /// for an app to report as it is, and none for one whose ID is.
    @Test func aCommentaryWhoseIDIsNotPlainHasCoresReason() {
        for id in ["ESVSB", "NIC", "nic_rebuild-2.1"] {
            #expect(LampBookMediaFiles.unsynced(commentaryID: id) == nil, "\(id)")
        }
        for id in ["Caf\u{e9}", "NIC_1 Cor", ".hidden", ""] {
            #expect(LampBookMediaFiles.unsynced(commentaryID: id) == .init(moduleID: id), "\(id)")
        }
        let reason = LampBookMediaFiles.UnsyncedCommentaryID(moduleID: "NIC_1 Cor")
        #expect(reason.moduleID == "NIC_1 Cor")
        #expect(reason.localizedDescription.contains("NIC_1 Cor"))
    }
}
