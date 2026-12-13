import Testing
@testable import LampCore

struct LampStrongsSearchTests {
    @Test func anOldImportMarksTheLastOfTwoIdenticalWords() {
        let json = #"""
        [
            {"data":{"strongs":"H1"},"start":0,"end":3,"type":"strongs","text":"בְּרֵא"},
            {"data":{"strongs":"H2"},"start":4,"end":6,"type":"strongs","text":"אב"},
            {"data":{"strongs":"H3"},"start":7,"end":9,"type":"strongs","text":"אב"}
        ]
        """#
        let marked = LampStrongsSearch.markedText("בְּרֵא אב אב", annotationsJSON: json, key: "H3")
        #expect(Array(marked.unicodeScalars) == Array("בְּרֵא אב <mark>אב</mark>".unicodeScalars))
    }

    @Test func paddedAndSuffixedKeysMarkOnlyTheMatchingLanguage() {
        let json = #"[{"start":0,"end":4,"data":{"strongs":"g03588a"}},{"start":5,"end":10,"data":{"strongs":"H3588a"}}]"#
        #expect(LampStrongsSearch.markedText("word other", annotationsJSON: json, key: " G3588A ")
            == "<mark>word</mark> other")
        #expect(LampStrongsSearch.markedText("word other", annotationsJSON: json, key: "G3588b")
            == "word other")
    }

    @Test func marksOnlyMatchingAnnotationsAndMergesRanges() {
        let json = #"[{"start":0,"end":4,"data":{"strongs":"G3056"}},{"start":3,"end":6,"data":{"strongs":"g3056"}},{"start":7,"end":10,"data":{"strongs":"H1"}}]"#
        #expect(LampStrongsSearch.markedText("worded abc", annotationsJSON: json, key: "G3056")
            == "<mark>worded</mark> abc")
        #expect(LampStrongsSearch.sqlLikePattern(for: " G3056 ")
            == "%\"strongs\":%\"G3056\"%")
        #expect(LampStrongsSearch.markedText("worded abc", annotationsJSON: nil, key: "G3056")
            == "worded abc")
    }
}
