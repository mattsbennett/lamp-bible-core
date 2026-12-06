#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import LampCore

/// What Slide Studio reads of a composed slide's frames: where each block is
/// drawn, where a frame stands, and the colour names a frame may give.
struct LampPresentationCompositionAccessorsTests {
    private static func frame(_ name: String, y: Double) -> LampPresentationFrame {
        .init(name: name, x: 0.1, y: y, width: 0.4, height: 0.3)
    }

    @Test func aBlocksHomeIsTheFrameItIsDrawnInTheCreditBehindOrNowhere() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "bg", kind: .image, assetPath: "Assets/a.jpg", placement: .background),
            .init(id: "t", kind: .title, text: "Grace", frame: "top"),
            // Naming none, it joins the frame before it.
            .init(id: "s", kind: .subtitle, text: "Undeserved"),
            // Naming one the slide doesn't draw, it joins the one before it.
            .init(id: "b", kind: .body, text: "Body", frame: "missing"),
            .init(id: "c", kind: .citation, text: "Eph 2:8", frame: "low"),
            .init(id: "empty", kind: .body, text: " ", frame: "low"),
            .init(id: "credit", kind: .caption, text: "Photo: someone"),
        ], composition: .init(frames: [Self.frame("top", y: 0.1), Self.frame("low", y: 0.6)]))
        let plan = try #require(slide.composedPlan)
        #expect(plan.home(of: "t") == .frame("top"))
        #expect(plan.home(of: "s") == .frame("top"))
        #expect(plan.home(of: "b") == .frame("top"))
        #expect(plan.home(of: "c") == .frame("low"))
        #expect(plan.home(of: "credit") == .credit)
        #expect(plan.home(of: "bg") == .behind)
        #expect(plan.home(of: "empty") == .undrawn)
        #expect(plan.home(of: "not on the slide") == .undrawn)
        // A chart is drawn nowhere on an arranged slide, and the caption
        // its layout gives it goes with it.
        var charted = slide
        charted.blocks.insert(.init(id: "chart", kind: .chart), at: 6)
        let chartedPlan = try #require(charted.composedPlan)
        #expect(chartedPlan.home(of: "chart") == .undrawn)
        #expect(chartedPlan.home(of: "credit") == .undrawn)
    }

    @Test func aFramesRectIsItsPlaceOnTheSlideOrNoneWhereThatCantBeRead() {
        #expect(Self.frame("f", y: 0.6).unitRect == CGRect(x: 0.1, y: 0.6, width: 0.4, height: 0.3))
        #expect(LampPresentationFrame(name: "f", x: 0.1, y: 0.1, width: 0.4).unitRect == nil)
        #expect(LampPresentationFrame(name: "f", x: 0.1, y: 0.1, width: 0, height: 0.3).unitRect == nil)
    }

    /// Each name resolves to a colour, so an editor offering them offers no
    /// name the validators warn of.
    @Test func aThemesFrameColourNamesAreItsThreeThenItsHighlightsByName() {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["warm": "#AA5500", "accent": "#123456", "cool": "#0055AA"]
        #expect(theme.frameColorNames == ["foreground", "background", "accent", "cool", "warm"])
        #expect(theme.frameColorNames.allSatisfy { theme.frameColor($0) != nil })
        theme.highlights = nil
        #expect(theme.frameColorNames == ["foreground", "background", "accent"])
    }

    /// A hex spelling is the colour it spells: a highlight named so isn't
    /// offered by name and never answers for it, so a grey picked as
    /// `#999999` is grey, and the validator warns of the name.
    @Test func aHighlightNamedLikeAColourNeverStandsForIt() {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["#999999": "#FFFFFF", "#abcdef": "#FFFFFF", "warm": "#AA5500"]
        #expect(theme.frameColorNames == ["foreground", "background", "accent", "warm"])
        #expect(theme.frameColor("#999999") == "#999999")
        #expect(theme.frameColor("#abcdef") == "#abcdef")
        #expect(theme.frameColor("warm") == "#AA5500")
        let deck = LampPresentationDeck(title: "D", theme: theme, slides: [
            .init(layout: .titleAndBody, blocks: [.init(kind: .title, text: "T")],
                  theme: .init(highlights: ["#123456": "#FDE68A"])),
        ])
        let paths = LampPresentationDeckValidator.validate(deck).map(\.path)
        #expect(Set(paths).isSuperset(of: ["theme.highlights.#999999", "theme.highlights.#abcdef", "slides[0].theme.highlights.#123456"]))
        #expect(!paths.contains("theme.highlights.warm"))
    }
}
