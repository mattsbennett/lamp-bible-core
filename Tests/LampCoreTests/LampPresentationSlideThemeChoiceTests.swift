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
                    // The ground and the theme come back as written.
                    #expect(read.slides[0].backgroundColor == slide.backgroundColor)
                    #expect(read.slides[0].theme == slide.theme)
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
        // An inverted slide whose deck has changed under it is its own.
        #expect(inverted.themeChoice(over: .lampDark) == .custom)
    }

    /// Custom is marked by something nothing draws, so choosing it changes
    /// nothing on the slide, a duotone's accent included; and taking back a
    /// value can't make it Inverted again.
    @Test func customChangesNothingDrawnAndStaysCustom() {
        for theme in Self.themes {
            for start in Self.starts(over: theme) where start.themeChoice(over: theme) != .custom {
                var custom = start
                custom.setThemeChoice(.custom, over: theme)
                #expect(custom.drawnTheme(over: theme) == start.drawnTheme(over: theme), "\(theme.id)")
                #expect(custom.readingTheme(over: theme) == start.readingTheme(over: theme))
                #expect(custom.backgroundColor == start.backgroundColor)
                #expect(custom.groundInk(over: theme) == start.groundInk(over: theme), "\(theme.id)")
                // An accent set and taken back, as Studio's well does.
                custom.theme?.accentColor = "#1E5A8C"
                custom.theme?.accentColor = nil
                #expect(custom.themeChoice(over: theme) == .custom)
            }
        }
    }

    /// Custom's mark alone is drawn as no theme: on a deck whose accent and
    /// highlight don't reach 3:1 on its own ground, they stay as the deck
    /// draws them, not turned to the words' colour.
    @Test func customsMarkAloneIsDrawnAsNoTheme() {
        var theme = LampPresentationTheme.lampDark
        theme.accentColor = "#3A3F4B"
        theme.highlights = ["grace": "#2A3040"]
        let plain = LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .title, text: "Grace")])
        var custom = plain
        custom.setThemeChoice(.custom, over: theme)
        #expect(custom.theme == LampPresentationSlideTheme(highlights: [:]))
        #expect(custom.groundInk(over: theme) == plain.groundInk(over: theme))
        #expect(custom.groundInk(over: theme) == nil)
        // Given anything, it is the slide's own palette, as before.
        custom.theme?.typeface = "system-serif"
        #expect(custom.groundInk(over: theme)?.accent == theme.foregroundColor)
    }

    /// A frame's colour that is one of the theme's names or a hex spelling
    /// is that, never a highlight the slide happens to call so, and stays
    /// as written when the slide leaves Custom; an emphasis naming such a
    /// highlight is still resolved.
    @Test func leavingCustomKeepsReservedFrameColours() {
        let theme = Self.themes[1]
        var slide = LampPresentationSlide(
            layout: .titleAndBody,
            blocks: [.init(kind: .body, text: "By grace", emphasis: [.init(text: "grace", highlight: "accent")], frame: "words")],
            theme: .init(highlights: ["accent": "#3F6B2A", "#999999": "#6B3F8C"])
        )
        slide.composition = .init(frames: [
            .init(name: "words", x: 0.1, y: 0.1, width: 0.8, height: 0.5, ink: "accent"),
            .init(name: "credit", x: 0.1, y: 0.7, width: 0.8, height: 0.2, backing: .init(form: "plate", color: "#999999")),
        ])
        for choice in [LampPresentationSlideThemeChoice.deck, .inverted] {
            var left = slide
            left.setThemeChoice(choice, over: theme)
            #expect(left.composition?.frames[0].ink == "accent")
            #expect(left.composition?.frames[1].backing?.color == "#999999")
            #expect(left.blocks[0].emphasis?.first?.highlight == nil)
        }
    }

    /// Leaving Custom takes away the slide's own highlights, so emphasis and
    /// frame colours naming one the deck doesn't give are resolved in the
    /// same change, and the deck is clean in the validator after.
    @Test func leavingCustomResolvesTheSlidesOwnHighlights() throws {
        let theme = Self.themes[1]
        let blocks: [LampPresentationBlock] = [
            .init(kind: .title, text: "Grace and hope", frame: "words"),
            .init(kind: .body, text: "By grace through hope", emphasis: [
                .init(text: "grace", highlight: "grace"), .init(text: "hope", highlight: "hope"),
            ], frame: "words"),
            .init(kind: .citation, text: "Romans 5:2", frame: "credit"),
        ]
        var slide = LampPresentationSlide(
            layout: .titleAndBody, blocks: blocks,
            theme: .init(highlights: ["hope": "#3F6B2A", "grace": "#6B3F8C"])
        )
        slide.composition = .init(frames: [
            .init(name: "words", x: 0.1, y: 0.1, width: 0.8, height: 0.5, ink: "hope"),
            .init(name: "credit", x: 0.1, y: 0.7, width: 0.8, height: 0.2, backing: .init(form: "plate", color: "hope")),
        ])
        #expect(LampPresentationDeckValidator.validate(.init(title: "D", theme: theme, slides: [slide])).isEmpty)
        for choice in [LampPresentationSlideThemeChoice.deck, .inverted] {
            var left = slide
            left.setThemeChoice(choice, over: theme)
            #expect(left.blocks[1].emphasis?.map(\.highlight) == ["grace", nil])
            // A name the deck gives too stays a name, now the deck's colour;
            // one only the slide gave becomes its colour.
            #expect(left.composition?.frames[0].ink == "#3F6B2A")
            #expect(left.composition?.frames[1].backing?.color == "#3F6B2A")
            let issues = LampPresentationDeckValidator.validate(.init(title: "D", theme: theme, slides: [left]))
            #expect(issues.filter { $0.path.contains("emphasis") || $0.path.contains("composition") }.isEmpty,
                    "\(choice): \(issues.map { "\($0.path): \($0.message)" })")
        }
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
                    // The shipped phone reads the deck, passing over the
                    // keys it doesn't know.
                    let data = try JSONEncoder().encode(deck)
                    let written = try #require(
                        (JSONSerialization.jsonObject(with: data) as? [String: Any])?["slides"] as? [[String: Any]]
                    )
                    #expect((written[0]["theme"] != nil) == (slide.theme != nil))
                    let shipped = try JSONDecoder().decode(LampPresentationSlideThemeTests.ShippedDeck.self, from: data)
                    #expect(shipped.slides.map(\.id) == [slide.id])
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
        // A slide of Inverted's shape over it isn't Inverted.
        let shaped = LampPresentationSlide(
            layout: .title, backgroundColor: theme.foregroundColor,
            theme: .init(foregroundColor: theme.backgroundColor)
        )
        #expect(shaped.themeChoice(over: theme) == .custom)
    }
}
