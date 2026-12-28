import Foundation
import LampCore
import Testing

/// The always-on discipline every reader chat and MCP client is given.
struct LampScriptureAnswerDisciplineTests {
    /// A doctrinal claim is measured against the matching Bible Teaching
    /// article, whoever makes it: the reader citing, sharing or suggesting
    /// it, a writing being assessed, or the agent about to. So a chat that
    /// never opens the sola-scriptura skill reads it too; and the article
    /// never settles a difference, the passages do, once its own reason has
    /// been given and answered, and only where the library holds it.
    @Test func aDoctrinalClaimIsMeasuredAgainstBibleTeachingAndSettledFromThePassages() {
        let text = LampScriptureAnswerDiscipline.text
        for phrase in [
            "Whenever a doctrinal claim comes up",
            "the reader cites, shares or suggests it",
            "a writing being assessed makes it",
            "you are about to make it",
            "read the matching Bible Teaching article (module bible_teaching)",
            "where the library holds one",
            "say where the claim and the article differ",
            "briefly give and answer the article's own reason for each relevant point you dispute",
            "settle the difference from the passages, never from the article",
        ] {
            #expect(text.contains(phrase), "missing: \(phrase)")
        }
    }
}
