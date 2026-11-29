import Foundation
import Testing
@testable import LampCore

/// Deck's, Inverted or Custom on a slide, as Slide Studio sets them: each
/// read back as chosen, Deck's leaving no theme behind, and every one clean
/// in the validator and opened by a phone that knows no slide theme.
struct LampPresentationSlideThemeChoiceTests {
    /// The slides a choice is made on: one with nothing of its own, one on a
    /// ground chosen alone (the deck's words' colour, as Studio's Inverse
    /// ground sets it), one already inverted, one with a theme of its own.
    private static func starts(over deck: LampPresentationTheme) -> [LampPresentationSlide] {
        let blocks: [LampPresentationBlock] = [
            .init(kind: .title, text: "Grace"),
            .init(kind: .body, text: "By grace through faith", emphasis: [.init(text: "grace", highlight: "grace")]),
        ]
        var inverted = LampPresentationSlide(layout: .titleAndBody, blocks: blocks)
        inverted.setThemeChoice(.inverted, over: deck)
        return [
            LampPresentationSlide(layout: .titleAndBody, blocks: blocks),
            LampPresentationSlide(layout: .titleAndBody, blocks: blocks, backgroundColor: deck.foregroundColor),
            inverted,
            LampPresentationSlide(
                layout: .titleAndBody, blocks: blocks,
                theme: .init(typeface: "system-serif", type: .init(heading: .init(weight: "heavy")))
            ),
        ]
    }

    private static var themes: [LampPresentationTheme] {
        LampPresentationTheme.builtIn.map { theme in
            var theme = theme
            // Highlights in the theme's own palette, so a slide's emphasis
            // names one the deck gives.
            theme.highlights = ["grace": LampPresentationTheme.highlightPalette(of: theme.id)[0]]
            return theme
        }
    }

    @Test func eachChoiceReadsBackAsChosenAndSurvivesTheFile() throws {
        for theme in Self.themes {
            for start in Self.starts(over: theme) {
                for choice in LampPresentationSlideThemeChoice.offered(over: theme) {
                    var slide = start
                    slide.setThemeChoice(choice, over: theme)
                    #expect(slide.themeChoice(over: theme) == choice, "\(theme.id): \(start.theme as Any) to \(choice)")
                    let deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
                    let read = try JSONDecoder().decode(LampPresentationDeck.self, from: JSONEncoder().encode(deck))
                    #expect(read.slides[0].themeChoice(over: theme) == choice)
                    // Choosing again changes nothing.
                    var again = slide
                    again.setThemeChoice(choice, over: theme)
                    #expect(again == slide)
                }
            }
        }
    }

    @Test func decksLeavesNoThemeKeyAndTakesBackOnlyTheGroundInvertedSet() throws {
        let theme = LampPresentationTheme.parchment
        let starts = Self.starts(over: theme)
        for start in starts {
            var slide = start
            slide.setThemeChoice(.deck, over: theme)
            let object = try #require(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(slide)) as? [String: Any]
            )
            #expect(object["theme"] == nil)
            // A ground chosen alone is the slide's still; Inverted's goes
            // with it.
            #expect(slide.backgroundColor == (start.themeChoice(over: theme) == .inverted ? nil : start.backgroundColor))
        }
        // Inverted is the deck's two colours swapped, and nothing more.
        let inverted = starts[2]
        #expect(inverted.backgroundColor == theme.foregroundColor)
        #expect(inverted.theme == LampPresentationSlideTheme(foregroundColor: theme.backgroundColor))
        // Custom from Inverted keeps what it drew, so the slide looks the same.
        var custom = inverted
        custom.setThemeChoice(.custom, over: theme)
        #expect(custom.backgroundColor == inverted.backgroundColor)
        #expect(custom.theme?.foregroundColor == theme.backgroundColor)
        #expect(custom.theme?.accentColor == inverted.groundInk(over: theme)?.accent)
        #expect(custom.groundInk(over: theme) == inverted.groundInk(over: theme))
        // An inverted slide whose deck has changed under it is its own.
        #expect(inverted.themeChoice(over: .lampDark) == .custom)
    }

    @Test func everyChoiceIsCleanInTheValidatorAndOpensOnAPhoneThatKnowsNone() throws {
        for theme in Self.themes {
            for start in Self.starts(over: theme) {
                for choice in LampPresentationSlideThemeChoice.offered(over: theme) {
                    var slide = start
                    slide.setThemeChoice(choice, over: theme)
                    let deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
                    let issues = LampPresentationDeckValidator.validate(deck)
                    #expect(issues.isEmpty, "\(theme.id) \(choice): \(issues.map { "\($0.path): \($0.message)" })")
                    let shipped = try JSONDecoder().decode(
                        LampPresentationSlideThemeTests.ShippedDeck.self, from: JSONEncoder().encode(deck)
                    )
                    #expect(shipped.slides[0].backgroundColor == slide.backgroundColor)
                    #expect(shipped.slides[0].blocks.map(\.text) == slide.blocks.map(\.text))
                }
            }
        }
    }

    /// A deck theme whose colours aren't colours can't be turned over: the
    /// ground it would write is one the validator refuses.
    @Test func aThemeWithoutTwoColoursOffersNoInverted() {
        var theme = LampPresentationTheme.lampDark
        theme.foregroundColor = "white"
        #expect(LampPresentationSlideThemeChoice.offered(over: theme) == [.deck, .custom])
        let before = LampPresentationSlide(layout: .title)
        var slide = before
        slide.setThemeChoice(.inverted, over: theme)
        #expect(slide == before)
    }
}
