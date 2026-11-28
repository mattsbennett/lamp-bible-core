import Foundation
import Testing
@testable import LampCore

/// A slide's own theme (record 0065) and the deck's type (record 0066): what
/// a slide draws laid over the deck's theme, what the validator says of it,
/// and that a phone which knows neither still opens the deck and draws the
/// slide on its own ground.
struct LampPresentationSlideThemeTests {
    private static func deck(_ slides: LampPresentationSlide..., theme: LampPresentationTheme = .lampDark) -> LampPresentationDeck {
        LampPresentationDeck(title: "D", theme: theme, slides: slides)
    }

    private static func warnings(_ deck: LampPresentationDeck) -> [String] {
        LampPresentationDeckValidator.validate(deck).filter { $0.severity == .warning }.map(\.path)
    }

    @Test func aHighlightResolvesFromTheSlidesOwnTheme() {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["grace": "#60A5FA", "law": "#F87171"]
        let slide = LampPresentationSlide(
            layout: .titleAndBody,
            blocks: [.init(kind: .body, text: "By grace through faith", emphasis: [.init(text: "faith", highlight: "faith")])],
            theme: .init(highlights: ["grace": "#34D399", "faith": "#C4B5FD", "bad": "blue"])
        )
        let drawn = slide.drawnTheme(over: theme)
        #expect(drawn.highlights == ["grace": "#34D399", "law": "#F87171", "faith": "#C4B5FD"])
        // Emphasis naming a highlight only the slide gives is drawn in it,
        // and isn't said to want one the theme lacks.
        let said = Self.warnings(Self.deck(slide, theme: theme))
        #expect(!said.contains("slides[0].blocks[0].emphasis[0]"))
        #expect(said.contains("slides[0].theme.highlights.bad"))
    }

    @Test func theOverrideColoursAndTypefacesAreLaidOverTheDecksAndTheGroundIsNot() {
        let slide = LampPresentationSlide(layout: .title, backgroundColor: "#F4EBD8", theme: .init(
            foregroundColor: "#29221B", accentColor: "not a colour", typeface: "system-serif", headingTypeface: "  "
        ))
        var deckTheme = LampPresentationTheme.lampDark
        deckTheme.headingTypeface = "system-rounded"
        let drawn = slide.drawnTheme(over: deckTheme)
        #expect(drawn.foregroundColor == "#29221B")
        #expect(drawn.accentColor == deckTheme.accentColor)
        #expect(drawn.typeface == "system-serif")
        #expect(drawn.headingTypeface == "system-rounded")
        #expect(drawn.backgroundColor == deckTheme.backgroundColor)
        #expect(drawn.id == deckTheme.id)
        // No theme of its own draws the deck's.
        #expect(LampPresentationSlide(layout: .title).drawnTheme(over: deckTheme) == deckTheme)
    }

    /// A phone that knows no slide theme draws the slide on its own ground
    /// in the deck theme's ink, so the ground is checked against the deck's
    /// theme whatever the slide's says: a slide that reads only by its own
    /// theme is warned of, and one that reads by both isn't, with or without
    /// its theme.
    @Test func theGroundIsCheckedAsAPhoneThatKnowsNoSlideThemeDrawsIt() {
        // Mid-grey: neither of the deck's colours reads, black does.
        let grey = LampPresentationSlide(
            layout: .title, blocks: [.init(kind: .title, text: "Heading")],
            backgroundColor: "#777777", theme: .init(foregroundColor: "#000000")
        )
        #expect(Self.warnings(Self.deck(grey)).contains("slides[0].backgroundColor"))

        let light = LampPresentationSlide(
            layout: .title, blocks: [.init(kind: .title, text: "Heading")],
            backgroundColor: "#F4EBD8", theme: .init(foregroundColor: "#29221B", accentColor: "#8B4513")
        )
        #expect(Self.warnings(Self.deck(light)).isEmpty)
        var deleted = light
        deleted.theme = nil
        #expect(Self.warnings(Self.deck(deleted)).isEmpty)
    }

    /// On the slide's own ground, its own words' colour is drawn where it
    /// reads there, though the deck's ground colour reads better; where it
    /// doesn't, the words take the deck theme's, as before.
    @Test func onItsOwnGroundTheSlidesWordsColourIsDrawnWhereItReads() throws {
        let deck = LampPresentationTheme.lampDark
        let own = LampPresentationSlideTheme(foregroundColor: "#8B1A1A")
        let drawn = deck.applying(own)
        #expect(try #require(drawn.ink(on: "#FFFFFF", preferring: own)).text == "#8B1A1A")
        #expect(try #require(drawn.ink(on: "#FFFFFF")).text == deck.backgroundColor)
        let faint = LampPresentationSlideTheme(foregroundColor: "#DDDDDD")
        #expect(try #require(deck.applying(faint).ink(on: "#FFFFFF", preferring: faint)).text == deck.backgroundColor)
    }

    @Test func theValidatorWarnsOfWhatTheSlidesThemeCantDraw() {
        let slide = LampPresentationSlide(
            layout: .title, blocks: [.init(kind: .title, text: "Heading")],
            theme: .init(
                foregroundColor: "#333333", accentColor: "#1A1F2B", typeface: "", headingTypeface: "Georgia",
                highlights: ["dim": "#222222", " ": "#FFFFFF", "fine": "#F9FAFB", "bad": "#12345"]
            )
        )
        let issues = LampPresentationDeckValidator.validate(Self.deck(slide))
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(Set(issues.map(\.path)) == [
            "slides[0].theme.foregroundColor", "slides[0].theme.accentColor", "slides[0].theme.typeface",
            "slides[0].theme.highlights.dim", "slides[0].theme.highlights", "slides[0].theme.highlights.bad",
        ])
        // On the slide's own ground, where it has one.
        var grounded = slide
        grounded.backgroundColor = "#FFFFFF"
        grounded.theme = .init(foregroundColor: "#F9FAFB")
        #expect(Self.warnings(Self.deck(grounded)).contains("slides[0].theme.foregroundColor"))
    }

    @Test func aMalformedOverrideReadsAsAbsent() throws {
        func slide(_ theme: String) throws -> LampPresentationSlide {
            let json = #"{"id":"s","layout":"title","speakerNotes":"","isHidden":false,"blocks":[{"id":"b","kind":"title","text":"Hi"}],"theme":"#
                + theme + "}"
            return try JSONDecoder().decode(LampPresentationSlide.self, from: Data(json.utf8))
        }
        for shape in ["5", "\"dark\"", "[1,2]", "true"] {
            let read = try slide(shape)
            #expect(read.theme == nil)
            #expect(read.$theme.isUnreadable)
            let issues = LampPresentationDeckValidator.validate(Self.deck(read))
            #expect(issues.map(\.path) == ["slides[0].theme"] && issues.allSatisfy { $0.severity == .warning })
            // Written back, it is no key.
            #expect(!String(decoding: try JSONEncoder().encode(read), as: UTF8.self).contains("\"theme\""))
        }
        #expect(try slide("null").theme == nil)
        #expect(try slide("null").$theme.isUnreadable == false)

        // Values of the wrong shape, each read as absent and said so.
        let fields = try slide(##"{"foregroundColor":5,"typeface":[],"highlights":{"a":1,"b":"#60A5FA"},"type":"big","backgroundColor":"#000000","later":{"x":1}}"##)
        let theme = try #require(fields.theme)
        #expect(theme.foregroundColor == nil && theme.typeface == nil && theme.type == nil)
        #expect(theme.highlights == ["b": "#60A5FA"])
        #expect(theme.unreadable == ["foregroundColor", "typeface", "highlights.a", "type"])
        #expect(Set(Self.warnings(Self.deck(fields))) == [
            "slides[0].theme.foregroundColor", "slides[0].theme.typeface", "slides[0].theme.highlights.a",
            "slides[0].theme.type", "slides[0].theme.backgroundColor",
        ])
        #expect(try slide(#"{"highlights":"blue"}"#).theme?.unreadable == ["highlights"])

        // A theme's type that isn't an object reads as none, said too.
        let deckJSON = ##"{"schemaVersion":1,"id":"60910124-99b3-48ca-9310-11c63ed118c0","title":"D","aspectRatio":"widescreen","theme":{"id":"lamp-dark","accentColor":"#F59E0B","backgroundColor":"#111827","foregroundColor":"#F9FAFB","type":[1]},"slides":[{"id":"s","layout":"title","speakerNotes":"","isHidden":false,"blocks":[{"id":"b","kind":"title","text":"Hi"}]}]}"##
        let deck = try LampPresentationDeckStore.decode(Data(deckJSON.utf8))
        #expect(deck.theme.type == nil && deck.theme.$type.isUnreadable)
        #expect(Self.warnings(deck) == ["theme.type"])
    }

    @Test func theRemotesProjectionKeepsTheSlidesTheme() {
        let theme = LampPresentationSlideTheme(foregroundColor: "#FDE68A", highlights: ["grace": "#34D399"])
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace", frame: "f"),
            .init(kind: .chart),
        ], composition: .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.5, height: 0.5)]), theme: theme)
        #expect(slide.layoutProjection.composition == nil)
        #expect(slide.layoutProjection.theme == theme)
        #expect(LampPresentationRemoteState.sent(slide, at: 0).slide?.theme == theme)
        var plain = slide
        plain.composition = nil
        #expect(plain.layoutProjection.theme == theme)
    }

    /// Every new key, written and read back as it was, as Studio saves.
    private static var everyKey: LampPresentationDeck {
        var theme = LampPresentationTheme.lampDark
        theme.type = .init(
            heading: .init(weight: "semibold", textCase: "uppercase", tracking: 0.08),
            body: .init(weight: "medium", leading: 0.2),
            citation: .init(weight: "regular", textCase: "small-caps", tracking: 0.04),
            scale: 2
        )
        let slide = LampPresentationSlide(
            layout: .titleAndBody,
            blocks: [
                .init(kind: .title, text: "Grace", frame: "f"),
                .init(kind: .body, text: "By grace", emphasis: [.init(text: "grace", highlight: "grace")]),
            ],
            backgroundColor: "#0B1220",
            composition: .init(frames: [
                .init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.6, type: .init(heading: .init(textCase: "none"), scale: 1.2)),
            ]),
            theme: .init(
                foregroundColor: "#FDE68A", accentColor: "#F59E0B", typeface: "system-serif", headingTypeface: "system-sans",
                highlights: ["grace": "#34D399"], type: .init(body: .init(weight: "regular"))
            )
        )
        return LampPresentationDeck(title: "D", theme: theme, slides: [slide])
    }

    @Test func everyNewKeyIsWrittenAndReadBack() throws {
        let deck = Self.everyKey
        let data = try JSONEncoder().encode(deck)
        let read = try LampPresentationDeckStore.decode(data)
        #expect(read == deck)
        #expect(LampPresentationDeckValidator.validate(read).isEmpty)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""case":"uppercase""#) && !text.contains("textCase") && !text.contains("unreadable"))
    }

    /// Today's shipped phone reads a deck, its theme and its slides with
    /// these shapes and nothing more; frozen here so a new required field or
    /// enum value can't slip in.
    private struct ShippedDeck: Decodable {
        var schemaVersion: Int
        var id: String
        var title: String
        var aspectRatio: LampPresentationAspectRatio
        var theme: ShippedTheme
        var slides: [ShippedSlide]
    }

    private struct ShippedTheme: Decodable {
        var id: String
        var backgroundColor: String
        var foregroundColor: String
        var accentColor: String
        var typeface: String?
        var headingTypeface: String?
        var highlights: [String: String]?
    }

    private struct ShippedSlide: Decodable {
        var id: String
        var layout: LampPresentationSlideLayout
        var blocks: [ShippedBlock]
        var speakerNotes: String
        var isHidden: Bool
        var backgroundColor: String?
        var variant: LampPresentationSlideVariant?
    }

    private struct ShippedBlock: Decodable {
        var id: String
        var kind: LampPresentationBlockKind
        var text: String
        var emphasis: [LampPresentationEmphasis]?
    }

    @Test func aPhoneThatKnowsNoSlideThemeOrTypeStillOpensTheDeckOnTheSlidesGround() throws {
        let data = try JSONEncoder().encode(Self.everyKey)
        let shipped = try JSONDecoder().decode(ShippedDeck.self, from: data)
        #expect(shipped.theme.id == "lamp-dark")
        #expect(shipped.slides[0].backgroundColor == "#0B1220")
        #expect(shipped.slides[0].blocks.map(\.text) == ["Grace", "By grace"])
    }
}
