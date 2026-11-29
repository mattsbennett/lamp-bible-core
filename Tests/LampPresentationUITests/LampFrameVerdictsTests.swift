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
        let published = Box()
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
        #expect(published.value == reported.value)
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
        #expect(report.verdicts == [.backingReplaced(asked: Self.grey, drawn: report.scrim)])
        #expect(report.scrim != Self.grey)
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

    /// A frame whose asks all stand and read has nothing said of it.
    @Test func aFrameThatReadsHasNoVerdict() throws {
        let report = try treatment(slide(.init(name: "f", x: 0.1, y: 0.3, width: 0.5, height: 0.3, ink: "foreground")))
        #expect(report.verdicts.isEmpty)
    }
}
