#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// A slide's picture surveyed by the canvas that draws it (record 0078):
/// read through its own look, theme, drift and tones, so a survey changes
/// exactly as what a render judges does.
@MainActor
struct LampPresentationBackdropSurveyCanvasTests {
    /// A picture wider than the slide, black then white, so its crop moves
    /// with its focus, with a soft grey band down the middle.
    private static let wide: URL = {
        let context = CGContext(
            data: nil, width: 2_400, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_200, height: 900))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 1_200, y: 0, width: 1_200, height: 900))
        context.setFillColor(CGColor(srgbRed: 0.48, green: 0.48, blue: 0.48, alpha: 1))
        context.fill(CGRect(x: 1_100, y: 0, width: 200, height: 900))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-survey-\(UUID().uuidString).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }()

    private static func slide(
        focus: LampPresentationFocus? = nil, tint: LampPresentationImageTint? = nil,
        foreground: String? = nil, accent: String? = nil, drift: Bool = false
    ) -> LampPresentationSlide {
        var picture = LampPresentationBlock(
            id: "picture", kind: .image, assetPath: "Assets/picture.png", altText: "A picture", placement: .background
        )
        picture.focus = focus
        picture.tint = tint
        if drift { picture.motion = .drift }
        var slide = LampPresentationSlide(layout: .title, blocks: [picture, .init(id: "title", kind: .title, text: "Grace")])
        if foreground != nil || accent != nil { slide.theme = .init(foregroundColor: foreground, accentColor: accent) }
        return slide
    }

    private static func canvas(_ slide: LampPresentationSlide, url: URL? = wide) -> LampPresentationSlideCanvas {
        LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: LampPresentationDeck(title: "D", theme: .lampDark, slides: [slide])),
            assetURL: { $0.isBackground ? url : nil }
        )
    }

    /// The survey the canvas's own reading gives, built from its parts.
    private static func expected(_ slide: LampPresentationSlide) throws -> LampPresentationBackdrop.Survey {
        let canvas = canvas(slide)
        let look = LampPresentationAssetImageCache.BackdropLook(
            focus: slide.plan.background?.focus, tint: slide.plan.background?.tint, theme: slide.drawnTheme(over: .lampDark)
        )
        let backdrop = try #require(LampPresentationAssetImageCache.backdrop(at: .still(wide), aspectRatio: .widescreen, look: look))
        let drifts = slide.plan.background?.motion == .drift
        return backdrop.survey(
            theme: slide.readingTheme(over: .lampDark),
            moments: { drifts ? canvas.sampled([$0], over: .still(wide), in: CGSize(width: 1_600, height: 900)) : [$0] },
            tones: nil
        )
    }

    @Test func theSurveyChangesAsTheCanvassBackdropDoes() throws {
        let base = try Self.canvas(Self.slide()).survey()
        #expect(base.picture == "Assets/picture.png" && !base.drifts && base.tones == nil)
        #expect(base.survey == (try Self.expected(Self.slide())))
        // Each against the slide it differs from by that alone.
        let variants: [(String, LampPresentationSlide, LampPresentationSlide)] = [
            ("focus", Self.slide(focus: .init(x: 0, y: 0.5)), Self.slide()),
            ("tint", Self.slide(tint: .duotone), Self.slide()),
            // A slide's own accent sets the ends of its duotone.
            ("slide accent", Self.slide(tint: .duotone, accent: "#2F80ED"), Self.slide(tint: .duotone)),
            ("drift", Self.slide(focus: .init(x: 0.3, y: 0.5), drift: true), Self.slide(focus: .init(x: 0.3, y: 0.5))),
        ]
        for (name, slide, reference) in variants {
            let surveyed = try Self.canvas(slide).survey()
            #expect(surveyed.survey == (try Self.expected(slide)), "\(name)")
            #expect(surveyed.survey != (try Self.canvas(reference).survey()).survey, "\(name) changed nothing")
        }
        // A slide's own words' colour is offered over the deck's two inks,
        // never in place of them (record 0065), and draws no picture: the
        // pairs surveyed, and the picture, are the deck's, as a render's.
        let ink = try Self.canvas(Self.slide(foreground: "#F2C94C")).survey()
        #expect(ink.survey == (try Self.expected(Self.slide(foreground: "#F2C94C"))))
        #expect(ink.survey == base.survey)
        #expect(try Self.canvas(Self.slide(drift: true)).survey().drifts)
    }

    @Test func aSlideWithoutAPictureOrItsFileSaysSo() throws {
        let words = LampPresentationSlide(layout: .title, blocks: [.init(id: "title", kind: .title, text: "Grace")])
        #expect(throws: LampPresentationBackdropSurveyError.noPictureBehind) { try Self.canvas(words).survey() }
        #expect(throws: LampPresentationBackdropSurveyError.noFile("Assets/picture.png")) {
            try Self.canvas(Self.slide(), url: nil).survey()
        }
    }

    /// A loop carries the tones the canvas judges it by: every grey with no
    /// range, so nothing is clear.
    @Test func aLoopWithNoRangeIsSurveyedAgainstEveryGrey() throws {
        var slide = Self.slide()
        slide.blocks[0].video = "Assets/loop.mp4"
        let surveyed = try Self.canvas(slide).survey()
        #expect(surveyed.tones == .any)
        #expect(surveyed.survey.inks.allSatisfy { $0.clear.isEmpty && $0.cover.allSatisfy { $0 > 0 } })
    }
}

#endif
