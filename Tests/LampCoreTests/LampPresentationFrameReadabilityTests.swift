import CoreGraphics
import Foundation
import Testing
@testable import LampCore

/// A composed slide's frame's ink, backing and rule (record 0064): read
/// leniently and written back whole, checked by the validator, and an ink
/// its author names used only where it reads.
struct LampPresentationFrameReadabilityTests {
    static let everyKey = LampPresentationFrame(
        name: "verse", x: 0.06, y: 0.56, width: 0.42, height: 0.36,
        ink: "#F8F1E3",
        backing: .init(form: "plate", fit: "frame", padding: 32, radius: 12, color: "background", opacity: 0.8),
        rule: .init(edge: "top", weight: 8)
    )

    @Test func aFrameUsingEveryKeyRoundTripsUnchanged() throws {
        let data = try JSONEncoder().encode(Self.everyKey)
        let read = try JSONDecoder().decode(LampPresentationFrame.self, from: data)
        #expect(read == Self.everyKey)
        #expect(read.unreadable.isEmpty)
        // Written back: a re-save keeps every key.
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["ink"] as? String == "#F8F1E3")
        let backing = try #require(object["backing"] as? [String: Any])
        #expect(Set(backing.keys) == ["form", "fit", "padding", "radius", "color", "opacity"])
        let rule = try #require(object["rule"] as? [String: Any])
        #expect(Set(rule.keys) == ["edge", "weight"])
    }

    @Test func wrongTypesReadAsAbsentAndUnknownWordsDrawTheDefault() throws {
        let json = #"""
        {"name":"f","x":0,"y":0,"width":1,"height":1,"ink":7,"backing":"plate","rule":[1]}
        """#
        let frame = try JSONDecoder().decode(LampPresentationFrame.self, from: Data(json.utf8))
        #expect(frame.ink == nil && frame.backing == nil && frame.rule == nil)
        #expect(frame.unreadable == ["ink", "backing", "rule"])

        let fields = #"""
        {"name":"f","backing":{"form":"glass","fit":3,"padding":"wide","radius":true,"color":[],"opacity":"half"},
         "rule":{"edge":"trailing","weight":"heavy"}}
        """#
        let read = try JSONDecoder().decode(LampPresentationFrame.self, from: Data(fields.utf8))
        let backing = try #require(read.backing)
        #expect(backing.drawnForm == .auto && backing.form == "glass")
        #expect(backing.drawnFit == .text && backing.drawnPadding == 24 && backing.drawnRadius == 0)
        #expect(backing.drawnOpacity == nil)
        #expect(backing.unreadable == ["fit", "padding", "radius", "color", "opacity"])
        let rule = try #require(read.rule)
        #expect(rule.drawnEdge == .leading && rule.drawnWeight == 6 && rule.unreadable == ["weight"])
        // Out of range, drawn at the nearest that is.
        let far = LampPresentationFrameBacking(padding: 200, radius: -3, opacity: 4)
        #expect(far.drawnPadding == 64 && far.drawnRadius == 0 && far.drawnOpacity == 1)
        #expect(LampPresentationFrameRule(weight: 40).drawnWeight == 16)
    }

    private struct ShippedSlide: Decodable {
        var id: String
        var layout: LampPresentationSlideLayout
        var blocks: [ShippedBlock]
        var speakerNotes: String
        var isHidden: Bool
        var variant: LampPresentationSlideVariant?
    }

    private struct ShippedBlock: Decodable {
        var id: String
        var kind: LampPresentationBlockKind
        var text: String
        var placement: LampPresentationImagePlacement?
    }

    /// A shipped phone, which knows none of this, still opens the deck.
    @Test func aDeckUsingEveryNewKeyStillOpensOnAShippedPhone() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace", frame: "verse"),
        ], composition: .init(frames: [Self.everyKey]))
        let data = try JSONEncoder().encode(slide)
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.text) == ["Grace"])
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: data) == slide)
    }

    @Test func aFramesColoursAreNamedByTheThemeOrGivenAsHex() {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["gold": "#D4A72C"]
        #expect(theme.frameColor("foreground") == theme.foregroundColor)
        #expect(theme.frameColor("background") == theme.backgroundColor)
        #expect(theme.frameColor("accent") == theme.accentColor)
        #expect(theme.frameColor("gold") == "#D4A72C")
        #expect(theme.frameColor("#a1B2c3") == "#a1B2c3")
        #expect(theme.frameColor("a1b2c3") == nil)
        #expect(theme.frameColor("#a1b2c") == nil)
        #expect(theme.frameColor("silver") == nil)
    }

    // MARK: - The validator

    @Test func theValidatorWarnsOfEveryReadabilityFault() {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "A", frame: "a"),
            .init(kind: .title, text: "B", frame: "b"),
            .init(kind: .title, text: "C", frame: "c"),
        ], composition: .init(frames: [
            .init(name: "a", x: 0, y: 0, width: 0.3, height: 0.3, ink: "silver",
                  backing: .init(form: "glass", fit: "page", padding: 80, radius: 60, color: "#12345", opacity: 1.5),
                  rule: .init(edge: "trailing", weight: 20)),
            // Mid-grey reads on neither of lampDark's grounds.
            .init(name: "b", x: 0.35, y: 0, width: 0.3, height: 0.3, ink: "#7A7A7A"),
            .init(name: "c", x: 0.7, y: 0, width: 0.3, height: 0.3, ink: "foreground",
                  backing: .init(form: "plate", fit: "text", padding: 0, radius: 48, color: "accent", opacity: 0),
                  rule: .init(edge: "bottom", weight: 1)),
        ]))
        let issues = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide]))
        let paths = Set(issues.filter { $0.path.contains(".frames[") }.map(\.path))
        let a = "slides[0].composition.frames[0]"
        #expect(paths == [
            "\(a).ink", "\(a).backing.form", "\(a).backing.fit", "\(a).backing.padding", "\(a).backing.radius",
            "\(a).backing.color", "\(a).backing.opacity", "\(a).rule.edge", "\(a).rule.weight",
            "slides[0].composition.frames[1].ink",
        ])
        #expect(issues.allSatisfy { $0.severity == .warning })
    }

    // MARK: - A named ink is checked, never trusted

    /// A random colour, from a seeded generator so a failure can be rerun.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private static func color(_ random: inout Seeded) -> LampPresentationColor {
        .init(
            red: Double.random(in: 0...1, using: &random),
            green: Double.random(in: 0...1, using: &random),
            blue: Double.random(in: 0...1, using: &random)
        )
    }

    /// Whatever ink an author names, over whatever picture, the words reach
    /// 4.5:1 in it, or Lamp refuses it and uses its own.
    @Test func aNamedInkEitherReadsOrIsRefused() {
        var random = Seeded(state: 0x5eed)
        let theme = LampPresentationTheme.lampDark
        var used = 0
        var refused = 0
        for _ in 0..<400 {
            let cells = (0..<(8 * 6)).map { _ -> LampPresentationBackdrop.Cell in
                let a = Self.color(&random)
                let b = Self.color(&random)
                return a.luminance < b.luminance ? .init(darkest: a, lightest: b) : .init(darkest: b, lightest: a)
            }
            let backdrop = LampPresentationBackdrop(columns: 8, rows: 6, cells: cells)
            let ink = "#" + Self.color(&random).hex
            let scrim = Bool.random(using: &random) ? "#" + Self.color(&random).hex : nil
            let solid = Int.random(in: 0..<4, using: &random) == 0
            let region = CGRect(
                x: Double.random(in: 0...0.5, using: &random), y: Double.random(in: 0...0.5, using: &random),
                width: 0.3, height: 0.2
            )
            let overAnything = Int.random(in: 0..<5, using: &random) == 0
            let treatment = backdrop.treatment(
                for: [region], theme: theme, overAnything: overAnything,
                preferred: .init(ink: ink, scrim: scrim, solid: solid)
            )
            if treatment.usedPreferred {
                used += 1
                #expect(treatment.text == ink)
                #expect(treatment.contrast >= LampPresentationBackdrop.targetContrast, "\(ink) over \(region): \(treatment)")
                let scrimColor = LampPresentationColor(hex: treatment.scrim)!
                #expect(LampPresentationColor.contrast(LampPresentationColor(hex: ink)!, scrimColor) >= 4.5)
                #expect(solid || treatment.scrimOpacity < 1)
            } else {
                refused += 1
                #expect([theme.foregroundColor, theme.backgroundColor].contains(treatment.text))
            }
        }
        // Both happen, or the property says nothing.
        #expect(used > 20 && refused > 20, "used \(used), refused \(refused)")
    }

    /// The accent stays itself only where it reads on the scrim chosen for
    /// the named ink.
    @Test func theAccentIsCheckedAgainstTheChosenScrim() {
        let theme = LampPresentationTheme.lampDark
        let grey = LampPresentationColor(red: 0.5, green: 0.5, blue: 0.5)
        // A pale plate, which the dark theme's amber accent doesn't reach 3:1 on.
        let treatment = LampPresentationBackdrop.uniform(grey).treatment(
            for: [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)], theme: theme,
            preferred: .init(ink: "#1A1A1A", scrim: "#FFFFFF", solid: true)
        )
        #expect(treatment.usedPreferred && treatment.scrim == "#FFFFFF")
        let accent = LampPresentationColor(hex: theme.accentColor)!
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        if LampPresentationColor.contrast(accent, white) < 3 {
            #expect(treatment.accent == "#1A1A1A")
        } else {
            #expect(treatment.accent == theme.accentColor)
        }
    }

    /// With nothing behind the words, a named ink is checked against the
    /// ground, and the theme's that reads is used where it doesn't.
    @Test func onAPlainGroundANamedInkIsCheckedAgainstIt() throws {
        let theme = LampPresentationTheme.lampDark
        let reads = LampPresentationFrame(name: "f", ink: "#F8F1E3")
        let kept = try #require(reads.ink(on: theme.backgroundColor, theme: theme))
        #expect(kept.usedPreferred && kept.ink.text == "#F8F1E3")
        let faint = LampPresentationFrame(name: "f", ink: "#2A3040")
        let refused = try #require(faint.ink(on: theme.backgroundColor, theme: theme))
        #expect(!refused.usedPreferred && refused.ink.text == theme.foregroundColor)
    }
}
