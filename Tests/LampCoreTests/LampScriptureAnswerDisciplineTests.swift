import Foundation
import LampCore
import Testing

/// The always-on discipline every reader chat and MCP client is given.
struct LampScriptureAnswerDisciplineTests {
    /// A doctrinal claim cited, shared or suggested, by the reader, a writing
    /// or the agent, sends the agent to the matching Bible Teaching article,
    /// so a chat that never opens the sola-scriptura skill reads it too, and
    /// only where the library holds it.
    @Test func aDoctrinalClaimIsReadAgainstTheMatchingBibleTeachingArticle() {
        let text = LampScriptureAnswerDiscipline.text
        #expect(text.contains("Whenever a doctrinal claim is cited, shared or suggested"))
        #expect(text.contains("by the reader, a writing you assess or you"))
        #expect(text.contains("or you, read the matching Bible Teaching article (bible_teaching) if installed"))
    }

    /// The Summary of Bible Teaching, opened by its fixed key where the module
    /// has it, serves only to find the articles that bear on a claim; the
    /// articles are what an answer cites and weighs, and where a summary line
    /// differs from its article, the agent follows the article and reports the
    /// difference. Each clause runs on from the words before it, so an added
    /// "not" or a dropped "only" fails here.
    @Test func theSummaryFindsTheArticlesAndTheArticlesGovern() {
        let text = LampScriptureAnswerDiscipline.text
        for clause in [
            "If the module has the Summary of Bible Teaching (key summary-of-bible-teaching), use it only to find the articles that bear on the claim.",
            "the claim. Cite and weigh the articles themselves.",
            "Where a summary line and its article differ, follow the article and report the difference.",
        ] {
            #expect(text.contains(clause), "missing: \(clause)")
        }
    }

    /// An article's conclusion is where every answer starts, and it stands
    /// until the agent gives a reading that meets every condition together;
    /// a weaker verse is a remark about that verse, and the reasons given are
    /// scripture's, never the article's name. Each clause keeps its verb and
    /// its polarity, so a reversal of any condition fails here.
    @Test func anArticlesConclusionStandsUntilABetterReadingReplacesIt() {
        let text = LampScriptureAnswerDiscipline.text
        for clause in [
            "Cite it by title, never as what Lamp teaches",
            "tradition, start from its conclusion",
            "Say where the claim differs from it",
            "unsupported, give a reading that accounts for every passage it rests on",
            "rests on, agrees with the other articles",
            "contradicts neither scripture nor itself",
            "and answers the article's reasons and its treatment of objections",
            "Otherwise the conclusion stands",
            "say so of that verse only, with what else the conclusion rests on",
            "Give scriptural reasons, never \"Bible Teaching says\"",
        ] {
            #expect(text.contains(clause), "missing: \(clause)")
        }
    }
}
