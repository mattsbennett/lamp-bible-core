import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// Whether Lamp draws the surface it measured (record 0071, the plan's
/// "Revision after five review rounds", item 3, step 1): each slide is drawn
/// without its words or rules, and under every mark (words, accent,
/// highlight, rule, credit) the pixels really drawn are compared with the
/// surface the check that chose the mark's ink assumed was there.
///
/// Written against today's code to count what disagrees before any
/// geometry moves. A known disagreement is a known issue, so this passes
/// today, and fails when one is fixed (the known issue is then not
/// recorded) or a new one appears.
@MainActor
struct LampSlideSurfaceAgreementTests {
    // MARK: - Pictures

    enum Picture: String, CaseIterable, Sendable {
        case busy, calm, half, engraved, white
        /// No picture behind the slide at all.
        case none
    }

    private static let pictureURLs: [Picture: URL] = {
        var urls: [Picture: URL] = [:]
        for picture in Picture.allCases where picture != .none {
            let context = CGContext(
                data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )!
            switch picture {
            case .busy:
                // Blocks of every colour, the same on every run.
                var state: UInt64 = 0x5eed
                func next() -> Double {
                    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    return Double(state >> 40) / Double(1 << 24)
                }
                for row in 0..<(900 / 24 + 1) {
                    for column in 0..<(1_600 / 24 + 1) {
                        context.setFillColor(CGColor(srgbRed: next(), green: next(), blue: next(), alpha: 1))
                        context.fill(CGRect(x: column * 24, y: row * 24, width: 24, height: 24))
                    }
                }
            case .calm:
                for y in 0..<900 {
                    let t = Double(y) / 900
                    context.setFillColor(CGColor(srgbRed: 0.2 + 0.6 * t, green: 0.3 + 0.5 * t, blue: 0.5 + 0.4 * t, alpha: 1))
                    context.fill(CGRect(x: 0, y: y, width: 1_600, height: 1))
                }
            case .half:
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 800, height: 900))
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 800, y: 0, width: 800, height: 900))
            case .white:
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
            case .none:
                break
            case .engraved:
                // An engraving's fine black lines on white paper.
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                for y in stride(from: 0, to: 900, by: 3) {
                    context.fill(CGRect(x: 0, y: y, width: 1_600, height: 1))
                }
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-\(picture.rawValue)-\(UUID().uuidString).png")
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            CGImageDestinationFinalize(destination)
            urls[picture] = url
        }
        return urls
    }()

    // MARK: - Cases

    struct Case: Sendable, CustomStringConvertible {
        enum Arrangement: String, Sendable {
            case titleAndBody, title, frame, overlap, creditUnderPlate, named
        }

        var picture: Picture
        var arrangement: Arrangement
        /// See `backing(_:)`; empty on a layout.
        var backing: String = ""
        var rule = false
        var step: Int?
        var standard = false
        var rightToLeft = false
        var video = false
        var drift = false
        /// The slide's own words' colour, on a laid-out slide (record 0065).
        var slideInk = false

        var description: String {
            [
                picture.rawValue, arrangement.rawValue, backing, rule ? "rule" : "", step.map { "step \($0)" } ?? "",
                standard ? "4:3" : "", rightToLeft ? "rtl" : "", video ? "video" : "", drift ? "drift" : "",
                slideInk ? "slide-ink" : "",
            ].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    static let backings = ["auto", "auto.5", "shade", "shade.8", "plate", "plate-frame", "plate.4"]

    static let cases: [Case] = {
        let pictures: [Picture] = [.busy, .calm, .half, .engraved, .white]
        var cases: [Case] = []
        for picture in pictures {
            for arrangement in [Case.Arrangement.titleAndBody, .title] {
                for step in [nil, 0] { cases.append(Case(picture: picture, arrangement: arrangement, step: step)) }
            }
            for backing in backings {
                for rule in [false, true] {
                    for step in [nil, 0] {
                        cases.append(Case(picture: picture, arrangement: .frame, backing: backing, rule: rule, step: step))
                    }
                }
            }
            cases += [
                Case(picture: picture, arrangement: .overlap, backing: "plate-frame"),
                Case(picture: picture, arrangement: .creditUnderPlate, backing: "plate-frame"),
                // A plate in the theme's dark ground over the credit.
                Case(picture: picture, arrangement: .creditUnderPlate, backing: "plate-frame-dark"),
                Case(picture: picture, arrangement: .titleAndBody, slideInk: true),
                Case(picture: picture, arrangement: .titleAndBody, step: 0, slideInk: true),
                Case(picture: picture, arrangement: .named, backing: "named-plate", rule: true),
                Case(picture: picture, arrangement: .named, backing: "named-shade"),
                Case(picture: picture, arrangement: .frame, backing: "auto", video: true),
                Case(picture: picture, arrangement: .titleAndBody, video: true),
                Case(picture: picture, arrangement: .frame, backing: "auto", drift: true),
                Case(picture: picture, arrangement: .titleAndBody, drift: true),
                Case(picture: picture, arrangement: .frame, backing: "shade", rule: true, standard: true),
                Case(picture: picture, arrangement: .titleAndBody, standard: true),
                Case(picture: picture, arrangement: .frame, backing: "shade", rule: true, rightToLeft: true),
            ]
        }
        // No picture: a plate in a colour of its own, with a rule outside it.
        cases += [
            Case(picture: .none, arrangement: .named, backing: "named-plate", rule: true),
            Case(picture: .none, arrangement: .frame, backing: "plate", rule: true),
        ]
        return cases
    }()

    static func backing(_ name: String) -> LampPresentationFrameBacking? {
        switch name {
        case "auto": nil
        case "auto.5": .init(form: "auto", opacity: 0.5)
        case "shade": .init(form: "shade")
        case "shade.8": .init(form: "shade", opacity: 0.8)
        case "plate": .init(form: "plate", padding: 0, color: "#1D2A44")
        case "plate-frame": .init(form: "plate", fit: "frame")
        case "plate-frame-dark": .init(form: "plate", fit: "frame", color: "background")
        case "plate.4": .init(form: "plate", opacity: 0.4)
        case "named-plate": .init(form: "plate", padding: 0, color: "#1D2A44")
        case "named-shade": .init(form: "shade", color: "#FFFFFF")
        default: nil
        }
    }

    static func slide(_ c: Case) -> LampPresentationSlide {
        var picture = LampPresentationBlock(
            id: "picture", kind: .image, assetPath: "Assets/picture.png", altText: "A picture", placement: .background
        )
        if c.video { picture.video = "Assets/loop.mp4" }
        if c.drift { picture.motion = .drift }
        var body = LampPresentationBlock(id: "body", kind: .body, text: "By grace you have been saved through faith.")
        body.emphasis = [.init(text: "faith", highlight: "gold"), .init(text: "grace")]
        var blocks: [LampPresentationBlock] = (c.picture == .none ? [] : [picture]) + [
            .init(id: "title", kind: .title, text: "Grace"),
            body,
            .init(id: "more", kind: .body, text: "Not of works, lest anyone boast."),
            .init(id: "cite", kind: .citation, text: "Ephesians 2:8"),
            .init(id: "credit", kind: .caption, text: "Photo: a test pattern of the agreement test"),
        ]
        let words = c.picture == .none ? 0 : 1
        let reveal: LampPresentationReveal? = c.step == nil ? nil : .stepwise
        func frame(_ name: String, from: Int = words, through: Int) { for index in from...through { blocks[index].frame = name } }
        var slide: LampPresentationSlide
        switch c.arrangement {
        case .titleAndBody, .title:
            slide = LampPresentationSlide(layout: c.arrangement == .title ? .title : .titleAndBody, blocks: blocks, reveal: reveal)
            if c.slideInk { slide.theme = .init(foregroundColor: "#F2E6C9") }
            return slide
        case .frame, .named:
            frame("f", through: words + 3)
            return LampPresentationSlide(layout: .titleAndBody, blocks: blocks, reveal: reveal, composition: .init(frames: [
                .init(name: "f", x: 0.3, y: 0.15, width: 0.4, height: 0.6, size: 44,
                      ink: c.arrangement == .named ? "#F8F1E3" : nil,
                      backing: backing(c.backing), rule: c.rule ? .init(edge: "leading", weight: 8) : nil),
            ]))
        case .overlap:
            // A frame-filling plate lying over part of another frame.
            frame("a", through: words)
            frame("b", from: words + 1, through: words + 3)
            return LampPresentationSlide(layout: .titleAndBody, blocks: blocks, composition: .init(frames: [
                .init(name: "a", x: 0.08, y: 0.1, width: 0.5, height: 0.5, size: 44, backing: backing(c.backing)),
                .init(name: "b", x: 0.4, y: 0.35, width: 0.45, height: 0.4, size: 40),
            ]))
        case .creditUnderPlate:
            // A frame-filling plate over the slide's foot, where the credit
            // of the picture behind is drawn.
            frame("low", through: words + 3)
            return LampPresentationSlide(layout: .titleAndBody, blocks: blocks, composition: .init(frames: [
                .init(name: "low", x: 0.35, y: 0.62, width: 0.65, height: 0.38, size: 28, backing: backing(c.backing)),
            ]))
        }
    }

    static let theme: LampPresentationTheme = {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["gold": "#D4A72C"]
        return theme
    }()

    /// The marks each case must show, at least: its title, the credit of a
    /// picture behind it, and a rule asked for.
    static func expectedKeys(_ c: Case) -> Set<String> {
        let framed: String? = switch c.arrangement {
        case .titleAndBody, .title: nil
        case .frame, .named: "f"
        case .overlap: "a"
        case .creditUnderPlate: "low"
        }
        var keys: Set<String> = ["words \(framed ?? "-")/title"]
        if c.picture != .none { keys.insert("credit -/credit") }
        if c.rule, let framed { keys.insert("rule \(framed)/-") }
        return keys
    }

    // MARK: - Drawing and reading back

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func color(_ x: Int, _ y: Int) -> LampPresentationColor {
            let offset = (y * width + x) * 4
            return .init(red: Double(bytes[offset]) / 255, green: Double(bytes[offset + 1]) / 255, blue: Double(bytes[offset + 2]) / 255)
        }
    }

    private static func render(
        _ slide: LampPresentationSlide, picture url: URL?, step: Int? = nil, standard: Bool = false,
        rightToLeft: Bool = false
    ) throws -> (pixels: Pixels, marks: [LampSlideMark]) {
        var deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        deck.aspectRatio = standard ? .standard : .widescreen
        var marks: [LampSlideMark] = []
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: { $0.isBackground ? url : nil })
                .probingMarks { marks = $0 }
                .revealed(atStep: step)
                .frame(width: standard ? 1_200 : 1_600, height: 900)
                .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (Pixels(width: image.width, height: image.height, bytes: bytes), marks)
    }

    /// The contrast `ink` keeps over 95% of `colors`, and the colour at that
    /// share: the target's own coverage rule.
    private static func coverage(of ink: LampPresentationColor, over colors: [LampPresentationColor])
        -> (contrast: Double, color: LampPresentationColor)? {
        guard !colors.isEmpty else { return nil }
        let ranked = colors.map { (LampPresentationColor.contrast(ink, $0), $0) }.sorted { $0.0 < $1.0 }
        let index = min(Int((Double(ranked.count) * (1 - LampPresentationBackdrop.coverage)).rounded(.down)), ranked.count - 1)
        return ranked[index]
    }

    /// The colour the judgement took to be the worst under `mark`, for the
    /// report: on its first surface.
    private static func assumedColor(_ mark: LampSlideMark, over backdrop: LampPresentationBackdrop?) -> String {
        guard let surface = mark.surfaces.first, let ink = LampPresentationColor(hex: mark.ink) else { return "?" }
        if let ground = surface.ground { return ground }
        guard let backdrop, let scrim = surface.scrim.flatMap(LampPresentationColor.init(hex:)) else { return "?" }
        let worst = surface.regions.flatMap { backdrop.cells(under: [$0]) }.map { cell -> LampPresentationColor in
            let dark = cell.darkest.under(scrim, opacity: surface.opacity)
            let light = cell.lightest.under(scrim, opacity: surface.opacity)
            return LampPresentationColor.contrast(ink, dark) < LampPresentationColor.contrast(ink, light) ? dark : light
        }
        return coverage(of: ink, over: worst).map { "#" + $0.color.hex } ?? "?"
    }

    /// What is drawn under `mark`: every pixel inside its rect.
    private static func drawnUnder(_ mark: LampSlideMark, in pixels: Pixels) -> (contrast: Double, color: LampPresentationColor)? {
        guard let ink = LampPresentationColor(hex: mark.ink) else { return nil }
        let rect = mark.rect.intersection(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        var colors: [LampPresentationColor] = []
        for y in Int(rect.minY.rounded(.up))..<max(Int(rect.maxY.rounded(.down)), Int(rect.minY.rounded(.up)) + 1) {
            for x in Int(rect.minX.rounded(.up))..<max(Int(rect.maxX.rounded(.down)), Int(rect.minX.rounded(.up)) + 1)
            where x < pixels.width && y < pixels.height {
                colors.append(pixels.color(x, y))
            }
        }
        return coverage(of: ink, over: colors)
    }

    struct Disagreement: CustomStringConvertible {
        var key: String
        var assumed: (contrast: Double, color: String)
        var drawn: (contrast: Double, color: String)
        var target: Double
        var description: String {
            "\(key): judged \(assumed.color) at \(String(format: "%.2f", assumed.contrast)):1, drawn \(drawn.color) at "
                + "\(String(format: "%.2f", drawn.contrast)):1 (target \(target))"
        }
    }

    /// How far the drawn contrast may fall short of the judged before it is
    /// a disagreement: from the no-op cases (`theNoOpCasesAgree`), where
    /// what is drawn is what was judged, with room to spare.
    static let tolerance = 0.06

    // MARK: - Tests

    /// The tolerance's basis: over pictures of one colour, nothing covered,
    /// what is drawn is what was judged.
    @Test(arguments: [LampPresentationColor(red: 0.5, green: 0.5, blue: 0.5), .init(red: 0.1, green: 0.2, blue: 0.4), .init(red: 0.9, green: 0.85, blue: 0.7)])
    func theNoOpCasesAgree(color: LampPresentationColor) throws {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-noop-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background),
            .init(id: "title", kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [.init(name: "f", x: 0.2, y: 0.2, width: 0.5, height: 0.4)]))
        let (pixels, marks) = try Self.render(slide, picture: url)
        let mark = try #require(marks.first { $0.kind == .words })
        let drawnUnder = try #require(Self.drawnUnder(mark, in: pixels))
        // Within a third of the tolerance the disagreements are judged by.
        #expect(abs(drawnUnder.contrast / mark.contrast - 1) < Self.tolerance / 3, "\(mark.contrast) \(drawnUnder)")
    }

    /// The disagreements today's code has, by case and mark: each a known
    /// issue until it is fixed.
    static let known: Set<String> = [
        "busy frame auto rule step 0 | rule f/-",
        "busy frame auto rule | rule f/-",
        "busy frame auto.5 rule step 0 | rule f/-",
        "busy frame auto.5 rule | rule f/-",
        "busy frame plate rule step 0 | rule f/-",
        "busy frame plate rule | rule f/-",
        "busy named named-plate rule | rule f/-",
        "busy titleAndBody slide-ink | credit -/credit",
        "busy titleAndBody step 0 slide-ink | credit -/credit",
        "calm titleAndBody slide-ink | accent -/body",
        "calm titleAndBody slide-ink | accent -/cite",
        "calm titleAndBody slide-ink | credit -/credit",
        "calm titleAndBody slide-ink | highlight -/body",
        "calm titleAndBody slide-ink | words -/body",
        "calm titleAndBody slide-ink | words -/more",
        "calm titleAndBody step 0 slide-ink | accent -/body",
        "calm titleAndBody step 0 slide-ink | credit -/credit",
        "calm titleAndBody step 0 slide-ink | highlight -/body",
        "calm titleAndBody step 0 slide-ink | words -/body",
        "engraved creditUnderPlate plate-frame-dark | credit -/credit",
        "engraved frame auto drift | accent f/body",
        "engraved frame auto drift | accent f/cite",
        "engraved frame auto drift | credit -/credit",
        "engraved frame auto drift | highlight f/body",
        "engraved frame auto drift | words f/body",
        "engraved frame auto drift | words f/more",
        "engraved frame auto drift | words f/title",
        "engraved frame auto rule step 0 | accent f/body",
        "engraved frame auto rule step 0 | credit -/credit",
        "engraved frame auto rule step 0 | highlight f/body",
        "engraved frame auto rule step 0 | rule f/-",
        "engraved frame auto rule step 0 | words f/body",
        "engraved frame auto rule step 0 | words f/title",
        "engraved frame auto rule | accent f/body",
        "engraved frame auto rule | accent f/cite",
        "engraved frame auto rule | credit -/credit",
        "engraved frame auto rule | highlight f/body",
        "engraved frame auto rule | rule f/-",
        "engraved frame auto rule | words f/body",
        "engraved frame auto rule | words f/more",
        "engraved frame auto rule | words f/title",
        "engraved frame auto step 0 | accent f/body",
        "engraved frame auto step 0 | credit -/credit",
        "engraved frame auto step 0 | highlight f/body",
        "engraved frame auto step 0 | words f/body",
        "engraved frame auto step 0 | words f/title",
        "engraved frame auto | accent f/body",
        "engraved frame auto | accent f/cite",
        "engraved frame auto | credit -/credit",
        "engraved frame auto | highlight f/body",
        "engraved frame auto | words f/body",
        "engraved frame auto | words f/more",
        "engraved frame auto | words f/title",
        "engraved frame auto.5 rule step 0 | credit -/credit",
        "engraved frame auto.5 rule step 0 | rule f/-",
        "engraved frame auto.5 rule | credit -/credit",
        "engraved frame auto.5 rule | rule f/-",
        "engraved frame auto.5 step 0 | credit -/credit",
        "engraved frame auto.5 | credit -/credit",
        "engraved frame plate rule step 0 | credit -/credit",
        "engraved frame plate rule step 0 | rule f/-",
        "engraved frame plate rule | credit -/credit",
        "engraved frame plate rule | rule f/-",
        "engraved frame plate step 0 | credit -/credit",
        "engraved frame plate | credit -/credit",
        "engraved frame plate-frame rule step 0 | credit -/credit",
        "engraved frame plate-frame rule | credit -/credit",
        "engraved frame plate-frame step 0 | credit -/credit",
        "engraved frame plate-frame | credit -/credit",
        "engraved frame plate.4 rule step 0 | credit -/credit",
        "engraved frame plate.4 rule | credit -/credit",
        "engraved frame plate.4 step 0 | credit -/credit",
        "engraved frame plate.4 | credit -/credit",
        "engraved frame shade rule 4:3 | credit -/credit",
        "engraved frame shade rule rtl | credit -/credit",
        "engraved frame shade rule step 0 | credit -/credit",
        "engraved frame shade rule step 0 | rule f/-",
        "engraved frame shade rule | credit -/credit",
        "engraved frame shade step 0 | credit -/credit",
        "engraved frame shade | credit -/credit",
        "engraved frame shade.8 rule step 0 | credit -/credit",
        "engraved frame shade.8 rule step 0 | rule f/-",
        "engraved frame shade.8 rule | credit -/credit",
        "engraved frame shade.8 step 0 | credit -/credit",
        "engraved frame shade.8 | credit -/credit",
        "engraved named named-plate rule | credit -/credit",
        "engraved named named-plate rule | rule f/-",
        "engraved named named-shade | credit -/credit",
        "engraved overlap plate-frame | accent b/body",
        "engraved overlap plate-frame | credit -/credit",
        "engraved overlap plate-frame | highlight b/body",
        "engraved overlap plate-frame | words b/body",
        "engraved overlap plate-frame | words b/more",
        "engraved title step 0 | accent -/body",
        "engraved title step 0 | accent -/cite",
        "engraved title step 0 | credit -/credit",
        "engraved title step 0 | highlight -/body",
        "engraved title step 0 | words -/title",
        "engraved title | accent -/body",
        "engraved title | accent -/cite",
        "engraved title | credit -/credit",
        "engraved title | highlight -/body",
        "engraved title | words -/title",
        "engraved titleAndBody 4:3 | accent -/body",
        "engraved titleAndBody 4:3 | accent -/cite",
        "engraved titleAndBody 4:3 | credit -/credit",
        "engraved titleAndBody 4:3 | highlight -/body",
        "engraved titleAndBody 4:3 | words -/body",
        "engraved titleAndBody 4:3 | words -/more",
        "engraved titleAndBody 4:3 | words -/title",
        "engraved titleAndBody drift | accent -/body",
        "engraved titleAndBody drift | accent -/cite",
        "engraved titleAndBody drift | credit -/credit",
        "engraved titleAndBody drift | highlight -/body",
        "engraved titleAndBody drift | words -/body",
        "engraved titleAndBody drift | words -/more",
        "engraved titleAndBody drift | words -/title",
        "engraved titleAndBody step 0 | accent -/body",
        "engraved titleAndBody step 0 | credit -/credit",
        "engraved titleAndBody step 0 | highlight -/body",
        "engraved titleAndBody step 0 | words -/body",
        "engraved titleAndBody step 0 | words -/title",
        "engraved titleAndBody | accent -/body",
        "engraved titleAndBody | accent -/cite",
        "engraved titleAndBody | credit -/credit",
        "engraved titleAndBody | highlight -/body",
        "engraved titleAndBody | words -/body",
        "engraved titleAndBody | words -/more",
        "engraved titleAndBody | words -/title",
        "half creditUnderPlate plate-frame-dark | credit -/credit",
        "half frame shade rule step 0 | rule f/-",
        "half frame shade.8 rule step 0 | rule f/-",
        "white creditUnderPlate plate-frame-dark | credit -/credit",
    ]

    @Test(arguments: cases)
    func whatIsDrawnUnderEachMarkIsWhatWasJudged(_ c: Case) throws {
        let slide = Self.slide(c)
        let url = c.picture == .none ? nil : try #require(Self.pictureURLs[c.picture])
        let (pixels, marks) = try Self.render(slide, picture: url, step: c.step, standard: c.standard, rightToLeft: c.rightToLeft)
        let backdrop = url.flatMap {
            LampPresentationAssetImageCache.backdrop(
                at: $0, aspectRatio: c.standard ? .standard : .widescreen,
                look: .init(focus: nil, tint: nil, theme: Self.theme)
            )
        }
        let shown = marks.filter(\.isShown)
        // Measured, not passed by default: every mark the case must show is
        // there, and each is read back.
        let missing = Self.expectedKeys(c).subtracting(shown.map(\.key))
        #expect(missing.isEmpty, "\(c): no mark for \(missing.sorted())")
        var found: [Disagreement] = []
        for mark in shown {
            let drawn = try #require(Self.drawnUnder(mark, in: pixels), "\(c) | \(mark.key): nothing read under it")
            guard drawn.contrast < mark.contrast * (1 - Self.tolerance) else { continue }
            found.append(Disagreement(
                key: "\(c) | \(mark.key)",
                assumed: (mark.contrast, Self.assumedColor(mark, over: backdrop)),
                drawn: (drawn.contrast, "#" + drawn.color.hex), target: mark.target
            ))
        }
        for disagreement in found { print("SURFACE-DISAGREEMENT \(disagreement)") }
        let keys = Set(found.map(\.key))
        for key in Self.known where key.hasPrefix("\(c) | ") {
            withKnownIssue("\(key) disagrees today") {
                #expect(!keys.contains(key))
            }
        }
        for disagreement in found where !Self.known.contains(disagreement.key) {
            Issue.record("A new disagreement: \(disagreement)")
        }
    }
}
