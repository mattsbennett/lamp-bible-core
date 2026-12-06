#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import LampCore

/// A composed slide's frame's ink, backing and rule (record 0071): read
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

    /// A wash (record 0111) is a key a shipped phone doesn't know: it still
    /// opens the slide, and draws the picture unwashed.
    @Test func aPhoneThatKnowsNoWashStillOpensAWashedSlide() throws {
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .title, text: "Grace"),
            .init(kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background, wash: 0.4),
        ])
        let data = try JSONEncoder().encode(slide)
        #expect(String(decoding: data, as: UTF8.self).contains("\"wash\":0.4"))
        let shipped = try JSONDecoder().decode(ShippedSlide.self, from: data)
        #expect(shipped.blocks.map(\.kind) == [.title, .image])
        #expect(shipped.blocks[1].placement == .background)
        #expect(try JSONDecoder().decode(LampPresentationSlide.self, from: data) == slide)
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
            let form = LampPresentationFrameBacking.Form.allCases.randomElement(using: &random)!
            let solid = form == .plate
            let floor = Bool.random(using: &random) ? Double.random(in: 0...1, using: &random) : nil
            let region = CGRect(
                x: Double.random(in: 0...0.5, using: &random), y: Double.random(in: 0...0.5, using: &random),
                width: 0.3, height: 0.2
            )
            let tones: LampPresentationMovingTones? = Int.random(in: 0..<5, using: &random) == 0 ? .any : nil
            let treatment = backdrop.treatment(
                for: [region], theme: theme, tones: tones,
                preferred: .init(ink: ink, scrim: scrim, form: form, floor: floor)
            )
            if treatment.usedPreferred {
                used += 1
                #expect(treatment.text == ink)
                #expect(treatment.contrast >= LampPresentationBackdrop.targetContrast, "\(ink) over \(region): \(treatment)")
                let scrimColor = LampPresentationColor(hex: treatment.scrim)!
                #expect(LampPresentationColor.contrast(LampPresentationColor(hex: ink)!, scrimColor) >= 4.5)
                #expect(solid || treatment.scrimOpacity < 1)
                // And at the cover drawn, which may be more than the least.
                #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast, "\(ink) at \(treatment.drawnOpacity)")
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
            preferred: .init(ink: "#1A1A1A", scrim: "#FFFFFF", form: .plate)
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

    /// More cover can lower a named ink's contrast: a grey that reads over
    /// black as it is fades into a white shade laid at its floor. It is
    /// checked where it is drawn, and refused there.
    @Test func aNamedInkIsCheckedAtTheCoverDrawn() {
        let black = LampPresentationBackdrop.uniform(.init(red: 0, green: 0, blue: 0))
        let region = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)
        let theme = LampPresentationTheme.lampDark
        let treatment = black.treatment(
            for: [region], theme: theme, preferred: .init(ink: "#767676", scrim: "#FFFFFF", form: .shade, floor: 0.46)
        )
        #expect(!treatment.usedPreferred && treatment.inkOverruled && treatment.colorOverruled)
        #expect(treatment.drawnOpacity == 0.46)
        #expect(treatment.drawnContrast >= LampPresentationBackdrop.targetContrast)
    }

    /// The ink and the backing colour are overruled each on its own: where
    /// Lamp's choice is the ink asked for, only the colour is said to be.
    @Test func anInkAndABackingColourAreOverruledApart() {
        let black = LampPresentationBackdrop.uniform(.init(red: 0, green: 0, blue: 0))
        let theme = LampPresentationTheme.lampDark
        // The theme's own light ink doesn't reach 4.5:1 on mid-grey.
        let treatment = black.treatment(
            for: [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)], theme: theme,
            preferred: .init(ink: theme.foregroundColor, scrim: "#777777", form: .plate)
        )
        #expect(!treatment.usedPreferred && treatment.text == theme.foregroundColor)
        #expect(!treatment.inkOverruled && treatment.colorOverruled)
    }

    /// On a plain ground, a plate whose colour no ink reads on is raised
    /// where that helps, and its colour overruled where it can't.
    @Test func aPlateOnAPlainGroundIsRaisedOrOverruledUntilItsWordsRead() throws {
        let theme = LampPresentationTheme.lampDark
        func reads(_ look: LampPresentationPlainFrameLook) -> Bool {
            guard let ink = look.ink, let text = LampPresentationColor(hex: ink.text),
                  let ground = LampPresentationColor(hex: look.reading) else { return false }
            return LampPresentationColor.contrast(text, ground) >= LampPresentationBackdrop.targetContrast
        }
        let grey = LampPresentationFrame(name: "f", backing: .init(form: "plate", color: "#777777"))
        let overruled = try #require(grey.plainLook(on: theme.backgroundColor, theme: theme))
        #expect(overruled.colorOverruled && overruled.plate != "#777777" && reads(overruled))
        // White at 0.42 over the dark ground is a mid-grey neither ink reads
        // on; a little more and the dark ink does.
        let faint = LampPresentationFrame(name: "f", backing: .init(form: "plate", color: "#FFFFFF", opacity: 0.42))
        let raised = try #require(faint.plainLook(on: theme.backgroundColor, theme: theme))
        #expect(!raised.colorOverruled && raised.plate == "#FFFFFF" && raised.plateOpacity > 0.42 && reads(raised))
    }

    /// A frame carrying a backing over another frame is warned of, at its
    /// backing.
    @Test func aBackingOverAnotherFrameIsWarnedOf() {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "A", frame: "a"),
            .init(kind: .title, text: "B", frame: "b"),
            .init(kind: .title, text: "C", frame: "c"),
        ], composition: .init(frames: [
            .init(name: "a", x: 0, y: 0, width: 0.5, height: 0.5, backing: .init(form: "plate")),
            .init(name: "b", x: 0.4, y: 0.4, width: 0.3, height: 0.3),
            // Only touching a: no warning.
            .init(name: "c", x: 0.5, y: 0, width: 0.5, height: 0.3, backing: .init(form: "shade")),
        ]))
        let paths = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide])).map(\.path)
        #expect(paths.contains("slides[0].composition.frames[0].backing"))
        #expect(!paths.contains("slides[0].composition.frames[2].backing"))
        #expect(!paths.contains("slides[0].composition.frames[1].backing"))
    }

    /// An ink the theme has nothing better than is kept, not called
    /// replaced, though it falls short of the target.
    @Test func anInkKeptBecauseNothingReadsBetterIsNotOverruled() throws {
        let theme = LampPresentationTheme.lampDark
        let frame = LampPresentationFrame(name: "f", ink: theme.foregroundColor)
        let look = try #require(frame.plainLook(on: "#777777", theme: theme))
        #expect(look.ink?.text == theme.foregroundColor && !look.inkOverruled)
        // One that is replaced is said to be.
        let faint = try #require(LampPresentationFrame(name: "f", ink: "#2A3040").plainLook(on: theme.backgroundColor, theme: theme))
        #expect(faint.inkOverruled)
    }

    /// Only a frame whose backing always lays a cover (a shade, a plate, or
    /// an opacity above 0) is warned of overlapping another, over a picture
    /// or not. Lamp's automatic cover, laid only where the words need it,
    /// is left to the drawing, which says where one it drew overlaps
    /// (record 0106).
    @Test func onlyABackingThatAlwaysLaysACoverIsWarnedOfOverlapping() {
        let backings: [(LampPresentationFrameBacking?, Bool)] = [
            (nil, false),
            (.init(), false),
            (.init(form: "auto"), false),
            (.init(form: "auto", opacity: 0), false),
            (.init(form: "glass"), false),
            (.init(opacity: -1), false),
            (.init(opacity: .nan), false),
            (.init(form: "shade"), true),
            (.init(form: "plate"), true),
            (.init(form: "plate", opacity: 0), true),
            (.init(form: "auto", opacity: 0.3), true),
            (.init(form: "glass", opacity: 4), true),
        ]
        for picture in [true, false] {
            for (backing, warned) in backings {
                let slide = LampPresentationSlide(layout: .titleAndBody, blocks: (picture ? [
                    LampPresentationBlock(kind: .image, assetPath: "Assets/a.jpg", altText: "A", placement: .background),
                ] : []) + [
                    .init(kind: .title, text: "A", frame: "a"),
                    .init(kind: .title, text: "B", frame: "b"),
                ], composition: .init(frames: [
                    .init(name: "a", x: 0, y: 0, width: 0.5, height: 0.5, backing: backing),
                    .init(name: "b", x: 0.4, y: 0.4, width: 0.3, height: 0.3),
                ]))
                #expect(slide.composition?.frames[0].asksForCover == warned)
                let paths = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide])).map(\.path)
                #expect(paths.contains("slides[0].composition.frames[0].backing") == warned, "\(String(describing: backing)), picture: \(picture)")
                // The frame it overlaps asks for none.
                #expect(!paths.contains("slides[0].composition.frames[1].backing"))
            }
        }
    }

    /// A fit is a plate's: a shade or Lamp's own cover lies around the words
    /// whatever it says, and is warned of (record 0071).
    @Test func aFitOnAShadeIsWarnedOf() {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "A", frame: "a"),
            .init(kind: .title, text: "B", frame: "b"),
            .init(kind: .title, text: "C", frame: "c"),
        ], composition: .init(frames: [
            .init(name: "a", x: 0, y: 0, width: 0.3, height: 0.3, backing: .init(form: "shade", fit: "frame")),
            .init(name: "b", x: 0.35, y: 0, width: 0.3, height: 0.3, backing: .init(fit: "text")),
            .init(name: "c", x: 0.7, y: 0, width: 0.3, height: 0.3, backing: .init(form: "plate", fit: "frame")),
        ]))
        let paths = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide])).map(\.path)
        #expect(paths.contains("slides[0].composition.frames[0].backing.fit"))
        #expect(paths.contains("slides[0].composition.frames[1].backing.fit"))
        #expect(!paths.contains("slides[0].composition.frames[2].backing.fit"))
    }
}
