#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// What became of a frame's asks (record 0071), each kind from a slide
/// drawn to bring it about, and the canvas's preference carrying the same
/// treatments its report does.
@MainActor
struct LampFrameVerdictsTests {
    private final class Box { var value: [LampPresentationFrameTreatment] = [] }
    private final class Published { var value = LampFrameTreatmentsPreference.Value() }

    /// A 1,600 by 900 picture, black on the left half and white on the right.
    private func halves() throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 900))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 800, y: 0, width: 800, height: 900))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-verdicts-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private static let picture = LampPresentationBlock(
        kind: .image, assetPath: "Assets/picture.png", altText: "Black and white", placement: .background
    )

    /// The frame `f`'s treatment as the canvas reports it, after checking the
    /// preference it publishes carries the same.
    private func treatment(
        _ slide: LampPresentationSlide, picture: URL? = nil, theme: LampPresentationTheme = .lampDark
    ) throws -> LampPresentationFrameTreatment {
        let deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
        let reported = Box()
        let published = Published()
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide,
                style: .init(deck: deck),
                assetURL: { $0.isBackground ? picture : nil },
                reportsFrameTreatments: { reported.value = $0 }
            )
            .frame(width: 1_600, height: 900)
            .backgroundPreferenceValue(LampFrameTreatmentsPreference.self) { value in
                let _ = published.value = value
                Color.clear
            }
        )
        renderer.scale = 1
        _ = renderer.cgImage
        #expect(!reported.value.isEmpty)
        #expect(published.value == .init(slideID: slide.id, treatments: reported.value))
        return try #require(reported.value.first { $0.name == "f" })
    }

    private func slide(
        _ frame: LampPresentationFrame, picture: Bool = false, ground: String? = nil
    ) -> LampPresentationSlide {
        .init(
            layout: .titleAndBody,
            blocks: (picture ? [Self.picture] : []) + [.init(kind: .title, text: "Light", frame: "f")],
            backgroundColor: ground,
            composition: .init(frames: [frame])
        )
    }

    /// A mid-grey, which reaches 4.5:1 on neither of the theme's grounds.
    private static let grey = "#7A7A7A"

    @Test func anInkThatDoesntReadIsReplaced() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let frame = LampPresentationFrame(name: "f", x: 0.59, y: 0.3, width: 0.35, height: 0.3, ink: Self.grey)
        let report = try treatment(slide(frame, picture: true), picture: url)
        #expect(report.verdicts == [.inkReplaced(asked: Self.grey, drawn: report.text)])
        #expect(report.text != Self.grey)
    }

    @Test func theSlidesInkThatDoesntReadIsReplaced() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        var slide = slide(.init(name: "f", x: 0.59, y: 0.3, width: 0.35, height: 0.3, ink: "silver"), picture: true)
        slide.theme = .init(foregroundColor: Self.grey)
        let report = try treatment(slide, picture: url)
        #expect(report.verdicts == [.inheritedInkReplaced(inherited: Self.grey, drawn: report.text, unknownAsked: "silver")])
    }

    @Test func aBackingNoInkReadsOnIsReplaced() throws {
        let frame = LampPresentationFrame(
            name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, backing: .init(form: "plate", color: Self.grey)
        )
        let report = try treatment(slide(frame))
        let scrim = try #require(report.scrim)
        #expect(report.cover > 0 && scrim != Self.grey)
        #expect(report.verdicts == [.backingReplaced(asked: Self.grey, laid: .colour(scrim))])
    }

    /// Over a white picture Lamp's dark ink reads with no cover at all, so
    /// the backing it turned down is said to be replaced by nothing, not by
    /// a colour it never drew.
    @Test func aBackingTurnedDownForNoCoverIsReplacedByNothing() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let frame = LampPresentationFrame(
            name: "f", x: 0.59, y: 0.3, width: 0.35, height: 0.3, backing: .init(color: Self.grey)
        )
        let report = try treatment(slide(frame, picture: true), picture: url)
        #expect(report.colorOverruled && report.cover == 0)
        #expect(report.verdicts == [.backingReplaced(asked: Self.grey, laid: .nothing)])
    }

    /// The slide's own ink, taken where the frame names none, kept short
    /// because nothing in the theme reads better, is said to fall short as
    /// a frame's own ink is.
    @Test func theSlidesInkKeptShortIsShort() throws {
        var slide = slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3), ground: Self.grey)
        slide.theme = .init(foregroundColor: "#111827")
        let report = try treatment(slide)
        #expect(report.inheritedInk == "#111827" && !report.inkOverruled)
        #expect(report.verdicts == [.inheritedShort(inherited: "#111827", contrast: report.contrast, unknownAsked: nil)])
    }

    /// An ink kept short is said whatever became of the backing.
    @Test func anInkKeptShortIsSaidBesideAReplacedBacking() {
        let report = LampPresentationFrameTreatment(
            name: "f", text: "#111827", accent: "#F59E0B", scrim: "#F9FAFB", cover: 1, form: .plate, contrast: 4.1,
            askedInk: "background", askedColor: "#7A7A7A", usedPreferred: false, colorOverruled: true, inkKept: true,
            treatment: nil
        )
        #expect(report.verdicts == [
            .backingReplaced(asked: "#7A7A7A", laid: .colour("#F9FAFB")),
            .short(asked: "background", drawn: "#111827", contrast: 4.1, kept: true),
        ])
    }

    /// Kept where the theme has nothing that reads better, and said to fall
    /// short; with a name Lamp couldn't read, the colour short is Lamp's.
    @Test func anInkNothingReadsBetterThanIsShort() throws {
        // On the grey the theme's dark ground reads a little better than
        // its light one, though neither reaches 4.5:1.
        let kept = try treatment(slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "background"), ground: Self.grey))
        #expect(kept.verdicts == [.short(asked: "background", drawn: kept.text, contrast: kept.contrast, kept: true)])
        let unknown = try treatment(slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "nonsense"), ground: Self.grey))
        #expect(unknown.verdicts == [.short(asked: "nonsense", drawn: unknown.text, contrast: unknown.contrast, kept: false)])
    }

    @Test func aRuleNoColourReadsRoundIsShort() throws {
        // Every colour of the theme within a step of its ground.
        let theme = LampPresentationTheme(id: "flat", backgroundColor: "#808080", foregroundColor: "#A0A0A0", accentColor: "#909090")
        let frame = LampPresentationFrame(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, rule: .init(edge: "leading"))
        let report = try treatment(slide(frame), theme: theme)
        let contrast = try #require(report.ruleContrast)
        #expect(report.verdicts == [.ruleShort(contrast: contrast)])
    }

    /// An ink name Lamp can't read, with a colour that reads drawn in its
    /// place, is said to be unknown, not unreadable: Lamp's own, or the
    /// slide's where it gives one.
    @Test func anUnknownInkWithAReadableColourIsSaidToBeUnknown() throws {
        let own = try treatment(slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "not-a-colour")))
        #expect(own.verdicts == [.inkUnknown(asked: "not-a-colour", drawn: own.text, inherited: nil)])
        var slide = slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "not-a-colour"))
        slide.theme = .init(foregroundColor: "#F2E6C9")
        let inherited = try treatment(slide)
        #expect(inherited.verdicts == [.inkUnknown(asked: "not-a-colour", drawn: inherited.text, inherited: "#F2E6C9")])
    }

    /// Two canvases under one reader, each with a frame `f`: each slide's
    /// treatments are kept under its own id, never mixed.
    @Test func twoCanvasesKeepTheirOwnTreatments() throws {
        let unreadable = slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: Self.grey))
        let readable = slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "foreground"))
        let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [unreadable, readable])
        let published = Published()
        let renderer = ImageRenderer(content: VStack(spacing: 0) {
            LampPresentationSlideCanvas(slide: unreadable, style: .init(deck: deck)).frame(width: 800, height: 450)
            LampPresentationSlideCanvas(slide: readable, style: .init(deck: deck)).frame(width: 800, height: 450)
        }
        .backgroundPreferenceValue(LampFrameTreatmentsPreference.self) { value in
            let _ = published.value = value
            Color.clear
        })
        renderer.scale = 1
        _ = renderer.cgImage
        let first = try #require(published.value.slides[unreadable.id]?.first)
        let second = try #require(published.value.slides[readable.id]?.first)
        #expect(first.verdicts.count == 1 && first.inkOverruled)
        #expect(second.verdicts.isEmpty)
    }

    /// A frame whose asks all stand and read has nothing said of it.
    @Test func aFrameThatReadsHasNoVerdict() throws {
        let report = try treatment(slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "foreground")))
        #expect(report.verdicts.isEmpty)
    }

    /// Where neither the ink a frame named nor any of Lamp's reads at the
    /// cover its form draws, Lamp's best is drawn and said to be short too,
    /// beside the ink replaced (Codex, round 4 on item 8): a cell of
    /// `#EE0000` and `#008800`, a green theme whose inks reach 3.64:1 even
    /// solid, and a grey asked on black.
    @Test func aReplacementThatIsShortTooIsSaid() {
        let picture = LampPresentationBackdrop(columns: 1, rows: 1, cells: [
            .init(darkest: LampPresentationColor(hex: "#008800")!, lightest: LampPresentationColor(hex: "#EE0000")!),
        ])
        let theme = LampPresentationTheme(id: "g", backgroundColor: "#007700", foregroundColor: "#000000", accentColor: "#000000")
        let treatment = picture.treatment(
            for: [CGRect(x: 0, y: 0, width: 1, height: 1)], theme: theme,
            preferred: .init(ink: "#555555", scrim: "#000000", form: .shade, floor: nil)
        )
        let report = LampPresentationFrameTreatment(
            name: "f", text: treatment.text, accent: treatment.accent, scrim: treatment.scrim, cover: treatment.drawnOpacity,
            form: .shade, contrast: treatment.drawnContrast, askedInk: "#555555", askedColor: "#000000",
            usedPreferred: treatment.usedPreferred, inkOverruled: treatment.inkOverruled,
            colorOverruled: treatment.colorOverruled, treatment: treatment
        )
        #expect(report.verdicts.contains(.inkReplaced(asked: "#555555", drawn: treatment.text)))
        #expect(report.verdicts.contains(.replacedShort(drawn: treatment.text, contrast: treatment.drawnContrast)), "\(report.verdicts)")
    }
}

#endif
