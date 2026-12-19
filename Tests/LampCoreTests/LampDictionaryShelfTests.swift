import LampCore
import LampModuleKit
import Testing

struct LampDictionaryShelfTests {
    private let a = LampDictionarySource(moduleID: "a", name: "Alpha", isHeadword: true)
    private let b = LampDictionarySource(moduleID: "b", name: "Beta", isHeadword: true)
    private let numbers = LampDictionarySource(moduleID: "n", name: "Numbers", isHeadword: false)

    @Test func keyTypeDecidesKindAndTheFirstCopyWins() {
        let bundled = LampDictionarySource(moduleID: "a", name: "A", isHeadword: false, isBundled: true)
        let shelf = LampDictionaryShelf([numbers, a, bundled])
        #expect(a.kind == .dictionary)
        #expect(numbers.kind == .lexicon)
        #expect(shelf.dictionaries == [a])
        #expect(shelf.lexicons == [numbers])
    }

    @Test func hiddenAndRemovedSourcesFallBackToVisibleContent() {
        let shelf = LampDictionaryShelf([a, b, numbers], hidden: [b.id, numbers.id])
        #expect(shelf.dictionaries == [a])
        #expect(shelf.lexicons.isEmpty)
        #expect(shelf.resolved(.source(b.id)) == .allDictionaries)
        #expect(shelf.resolved(.source(LampExactID("gone"))) == .allDictionaries)
        #expect(LampDictionaryShelf([numbers]).resolved(.allDictionaries) == .source(numbers.id))
        #expect(LampDictionaryShelf([]).resolved(.allDictionaries) == nil)
    }

    @Test func foldedNamesTieByNameBytesThenIDBytes() {
        let composed = LampDictionarySource(moduleID: "café", name: "Álpha", isHeadword: true)
        let decomposed = LampDictionarySource(moduleID: "cafe\u{301}", name: "Álpha", isHeadword: true)
        let shelf = LampDictionaryShelf([b, composed, decomposed, a])
        #expect(composed != decomposed)
        #expect(shelf.dictionaries.map(\.id) == [a.id, decomposed.id, composed.id, b.id])
    }

    @Test func storedScopesRoundTrip() {
        for value in ["", "a", "cafe\u{301}"] {
            let scope = LampDictionaryShelf.Scope(stored: value)
            #expect(scope == (value.isEmpty ? .allDictionaries : .source(LampExactID(value))))
            #expect(LampExactID(scope.stored) == LampExactID(value))
        }
    }

    @Test func searchStaysWithinScope() {
        let shelf = LampDictionaryShelf([a, b, numbers])
        let all = shelf.searchPlan(for: "Bethany", in: .allDictionaries)
        #expect(all.entries == [a.id, b.id])
        #expect(all.articles == all.entries)
        let one = shelf.searchPlan(for: "Bethany", in: .source(b.id))
        #expect(one.entries == [b.id])
        #expect(one.articles == one.entries)
        #expect(shelf.searchPlan(for: "Bethany", in: .source(LampExactID("gone"))).entries.isEmpty)
        let lexicon = shelf.searchPlan(for: "G26", in: .source(numbers.id))
        #expect(lexicon.entries == [numbers.id])
        #expect(lexicon.articles.isEmpty)
        for scope in [LampDictionaryShelf.Scope.allDictionaries, .source(a.id)] {
            let plan = shelf.searchPlan(for: "h0430", in: scope)
            #expect(plan.entries.isEmpty)
            #expect(plan.articles.isEmpty)
        }
    }
}
