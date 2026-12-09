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

    /// Two pictures of different shapes, each with an edge three eighths
    /// of the way across the slide as a drift's crop shows it: black then
    /// white across a wide one, white then black across a tall one. With
    /// focus 0.3 across, the wide one drifts toward 0.45 of the slide and
    /// the tall one toward 0.3, so the cells either side of the edge take
    /// in what lies across it under one drift and not the other.
    private static let edgedWide = edged(width: 2_400, height: 900, at: 600, darkFirst: true)
    private static let edgedTall = edged(width: 900, height: 2_400, at: 338, darkFirst: false)

    private static func edged(width: Int, height: Int, at edge: Int, darkFirst: Bool) -> URL {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        let first: CGFloat = darkFirst ? 0 : 1
        context.setFillColor(CGColor(srgbRed: first, green: first, blue: first, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: edge, height: height))
        context.setFillColor(CGColor(srgbRed: 1 - first, green: 1 - first, blue: 1 - first, alpha: 1))
        context.fill(CGRect(x: edge, y: 0, width: width - edge, height: height))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-survey-edged-\(UUID().uuidString).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }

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
    private static func expected(_ slide: LampPresentationSlide, url: URL = wide) throws -> LampPresentationBackdrop.Survey {
        let canvas = canvas(slide, url: url)
        let backdrop = try #require(LampPresentationAssetImageCache.backdrop(at: .still(url), aspectRatio: .widescreen, look: look(slide)))
        let drifts = slide.plan.background?.motion == .drift
        return backdrop.survey(
            theme: slide.readingTheme(over: .lampDark),
            moments: { drifts ? canvas.sampled([$0], over: .still(url), in: CGSize(width: 1_600, height: 900)) : [$0] },
            tones: nil
        )
    }

    /// The survey of one picture's pixels under the drift another's shape
    /// gives: what a survey that took the two from different files reads.
    private static func crossed(_ slide: LampPresentationSlide, pixels: URL, shape: URL) throws -> LampPresentationBackdrop.Survey {
        let backdrop = try #require(LampPresentationAssetImageCache.backdrop(at: .still(pixels), aspectRatio: .widescreen, look: look(slide)))
        let anchor = canvas(slide, url: shape)
            .driftAnchor(in: LampPresentationAssetImageCache.size(at: shape), on: CGSize(width: 1_600, height: 900))
        return backdrop.survey(
            theme: slide.readingTheme(over: .lampDark),
            moments: { LampPresentationSlideCanvas.sampled([$0], anchor: anchor) },
            tones: nil
        )
    }

    private static func look(_ slide: LampPresentationSlide) -> LampPresentationAssetImageCache.BackdropLook {
        .init(focus: slide.plan.background?.focus, tint: slide.plan.background?.tint, theme: slide.drawnTheme(over: .lampDark))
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

    /// A drift's survey takes its picture's shape with its pixels, from one
    /// revision of the file. Here every look at the file's revision finds
    /// it replaced by the picture of the other shape, so a survey that
    /// looked again for the shape, as it once did a cell at a time, pairs
    /// one picture's pixels with the other's drift, and matches neither.
    @Test func aDriftIsSurveyedWithTheShapeOfThePixelsItReads() throws {
        final class Looks: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
            var made: Int { lock.withLock { count } }
        }
        let slide = Self.slide(focus: .init(x: 0.3, y: 0.5), drift: true)
        let wide = try Data(contentsOf: Self.edgedWide), tall = try Data(contentsOf: Self.edgedTall)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-survey-swapped-\(UUID().uuidString).png")
        try wide.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let looks = Looks()
        let token = UUID().uuidString
        let surveyed = try LampPresentationAssetImageCache.$readRevision.withValue({ url in
            guard url.path == file.path else { return "\(token)-\(url.path)" }
            let look = looks.next()
            try? (look.isMultiple(of: 2) ? tall : wide).write(to: file, options: .atomic)
            return "\(token)-\(look)"
        }) {
            try Self.canvas(slide, url: file).survey()
        }
        let ofWide = try Self.expected(slide, url: Self.edgedWide), ofTall = try Self.expected(slide, url: Self.edgedTall)
        let read = surveyed.survey == ofWide ? (pixels: Self.edgedWide, shape: Self.edgedTall, survey: ofWide)
            : surveyed.survey == ofTall ? (pixels: Self.edgedTall, shape: Self.edgedWide, survey: ofTall) : nil
        #expect(read != nil, "one picture's pixels under another's drift")
        // And those pixels under the other's drift read otherwise, so the
        // match is no accident.
        if let read {
            #expect(try Self.crossed(slide, pixels: read.pixels, shape: read.shape) != read.survey)
        }
        // Not once a cell: a widescreen slide has 144.
        #expect(looks.made < 10, "the file's revision asked \(looks.made) times")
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
