#if canImport(SwiftUI)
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
        /// Wide stripes of a 25% grey and pure blue: a pale wash puts the
        /// blue below the grey (Codex, round 1 on item 5).
        case blueGrey
        /// The theme's dark ground with the kit's hairline, its accent at
        /// 22%, one pixel wide, across and down the slide, and a grain of a
        /// few levels: a design's still as a page draws it.
        case hairline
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
            case .blueGrey:
                for x in stride(from: 0, to: 1_600, by: 96) {
                    context.setFillColor(CGColor(srgbRed: 64.0 / 255, green: 64.0 / 255, blue: 64.0 / 255, alpha: 1))
                    context.fill(CGRect(x: x, y: 0, width: 48, height: 900))
                    context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
                    context.fill(CGRect(x: x + 48, y: 0, width: 48, height: 900))
                }
            case .none:
                break
            case .hairline:
                context.setFillColor(CGColor(srgbRed: 0x11 / 255.0, green: 0x18 / 255.0, blue: 0x27 / 255.0, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
                // The grain: up to four levels either way, the same every run.
                var state: UInt64 = 0x6a1e
                let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
                for y in 0..<900 {
                    for x in 0..<1_600 {
                        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                        let k = Int(state >> 61) - 4
                        let offset = y * context.bytesPerRow + x * 4
                        for channel in 0..<3 { bytes[offset + channel] = UInt8(Int(bytes[offset + channel]) + k) }
                    }
                }
                context.setFillColor(CGColor(srgbRed: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0, alpha: 0.22))
                for y in stride(from: 45, to: 900, by: 90) { context.fill(CGRect(x: 0, y: y, width: 1_600, height: 1)) }
                for x in stride(from: 80, to: 1_600, by: 160) { context.fill(CGRect(x: x, y: 0, width: 1, height: 900)) }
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

    /// A picture a frame holds (record 0080): one flat colour, which no
    /// cover or ground draws, so any mark over it is read back as a
    /// disagreement.
    private static let heldURL: URL = {
        let context = CGContext(
            data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-held-\(UUID().uuidString).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }()

    /// Each picture's range, measured as a loop of it alone would be, of
    /// its own file's size, so the canvas trusts it.
    private static let pictureRanges: [Picture: LampPresentationVideoRange] = {
        var ranges: [Picture: LampPresentationVideoRange] = [:]
        for (picture, url) in pictureURLs {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            var meter = LampPresentationToneMeter()
            meter.add(image)
            ranges[picture] = meter.range(bytes: fileSize(url))
        }
        return ranges
    }()

    private static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    // MARK: - Cases

    struct Case: Sendable, CustomStringConvertible {
        enum Arrangement: String, Sendable {
            case titleAndBody, title, frame, overlap, creditUnderPlate, named
            /// A ruled frame of words beside a frame holding a picture and
            /// its caption (record 0080).
            case held
            /// The same with a chart in the picture's place (record 0094).
            case heldChart
            /// Three frames in a row sized together (record 0142), whose
            /// words are drawn over the probes that chose their step.
            case grouped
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
        /// The video carries its measured range (record 0072).
        var ranged = false
        var drift = false
        /// The slide's own words' colour, on a laid-out slide (record 0065).
        var slideInk = false
        /// The picture in the theme's duotone.
        var duotone = false
        /// The picture washed toward the theme's ground (record 0111).
        var wash: Double?
        /// Drawn in `paleTheme`, black on white, not `theme`.
        var pale = false
        /// The picture drawn and read as it is, with no softening under the
        /// words (`BackdropLook.softened`).
        var unsoftened = false
        /// The picture a design's still (record 0127), which the canvas
        /// draws unsoftened of itself; with `unsoftened`.
        var design = false

        var description: String {
            [
                picture.rawValue, arrangement.rawValue, backing, rule ? "rule" : "", step.map { "step \($0)" } ?? "",
                standard ? "4:3" : "", rightToLeft ? "rtl" : "", video ? "video" : "", ranged ? "ranged" : "", drift ? "drift" : "",
                slideInk ? "slide-ink" : "", duotone ? "duotone" : "", wash.map { "wash \($0)" } ?? "", pale ? "pale" : "",
                unsoftened ? "unsoftened" : "", design ? "design" : "",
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
                Case(picture: picture, arrangement: .frame, backing: "auto", video: true, ranged: true),
                Case(picture: picture, arrangement: .titleAndBody, video: true, ranged: true),
                Case(picture: picture, arrangement: .frame, backing: "auto", drift: true),
                Case(picture: picture, arrangement: .titleAndBody, drift: true),
                Case(picture: picture, arrangement: .frame, backing: "shade", rule: true, standard: true),
                Case(picture: picture, arrangement: .titleAndBody, standard: true),
                Case(picture: picture, arrangement: .frame, backing: "shade", rule: true, rightToLeft: true),
                // Washed (record 0111): a still, its duotone, a ranged
                // video and a drift, on a frame and a layout.
                Case(picture: picture, arrangement: .frame, backing: "auto", wash: 0.5),
                Case(picture: picture, arrangement: .titleAndBody, wash: 0.5),
                Case(picture: picture, arrangement: .frame, backing: "auto", duotone: true, wash: 0.5),
                Case(picture: picture, arrangement: .titleAndBody, duotone: true, wash: 0.3),
                Case(picture: picture, arrangement: .frame, backing: "auto", video: true, ranged: true, wash: 0.5),
                Case(picture: picture, arrangement: .titleAndBody, video: true, ranged: true, wash: 0.3),
                Case(picture: picture, arrangement: .frame, backing: "auto", drift: true, wash: 0.5),
                Case(picture: picture, arrangement: .titleAndBody, drift: true, wash: 0.3),
            ]
        }
        // A frame holding a picture beside a ruled frame at each backing,
        // at both ratios, right to left and part way through a reveal: no
        // mark lies over the held picture (record 0080).
        for picture in pictures + [.none] {
            for backing in backings {
                cases.append(Case(picture: picture, arrangement: .held, backing: backing, rule: true))
            }
            cases += [
                Case(picture: picture, arrangement: .held, backing: "shade", rule: true, step: 0),
                Case(picture: picture, arrangement: .held, backing: "plate", rule: true, standard: true),
                Case(picture: picture, arrangement: .held, backing: "plate-frame", rule: true, rightToLeft: true),
            ]
        }
        // The same with a chart in the picture's place, on its plate over a
        // picture and on the ground without one: no disagreement of the
        // chart's own (record 0094).
        for picture in pictures + [.none] {
            for backing in backings {
                cases.append(Case(picture: picture, arrangement: .heldChart, backing: backing, rule: true))
            }
            cases += [
                Case(picture: picture, arrangement: .heldChart, backing: "shade", rule: true, step: 0),
                Case(picture: picture, arrangement: .heldChart, backing: "plate", rule: true, standard: true),
                Case(picture: picture, arrangement: .heldChart, backing: "plate-frame", rule: true, rightToLeft: true),
            ]
        }
        // A wash that reorders a cell's samples (Codex, round 1 on item 5).
        cases += [
            Case(picture: .blueGrey, arrangement: .frame, backing: "auto", wash: 0.3, pale: true),
            Case(picture: .blueGrey, arrangement: .titleAndBody, wash: 0.3, pale: true),
            Case(picture: .blueGrey, arrangement: .frame, backing: "auto", pale: true),
        ]
        // Unsoftened: drawn and read as it is, at its own pixels,
        // over an engraving, the busy blocks, the halves and the kit's
        // hairline and grain, on a frame and a layout.
        for picture in [Picture.engraved, .busy, .half, .hairline] {
            cases += [
                Case(picture: picture, arrangement: .frame, backing: "auto", unsoftened: true),
                Case(picture: picture, arrangement: .frame, backing: "shade", rule: true, unsoftened: true),
                Case(picture: picture, arrangement: .frame, backing: "plate.4", step: 0, unsoftened: true),
                Case(picture: picture, arrangement: .titleAndBody, unsoftened: true),
                Case(picture: picture, arrangement: .title, step: 0, unsoftened: true),
                // A wash asked for is neither drawn nor read.
                Case(picture: picture, arrangement: .frame, backing: "auto", wash: 0.5, unsoftened: true),
            ]
        }
        // A design's still, drawn unsoftened by the canvas's own choice.
        cases += [
            Case(picture: .hairline, arrangement: .frame, backing: "auto", unsoftened: true, design: true),
            Case(picture: .busy, arrangement: .titleAndBody, unsoftened: true, design: true),
        ]
        // Frames sized together (record 0142): their words are drawn over
        // the probes that chose their step, and still reach the judge.
        for picture in pictures {
            cases += [
                Case(picture: picture, arrangement: .grouped, backing: "auto"),
                Case(picture: picture, arrangement: .grouped, backing: "shade", step: 0),
            ]
        }
        cases.append(Case(picture: .none, arrangement: .grouped, backing: "plate"))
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
        var slide = arranged(c)
        if c.design { slide.design = .init(still: "Assets/picture.png", drawn: .init(with: "agreement")) }
        return slide
    }

    private static func arranged(_ c: Case) -> LampPresentationSlide {
        var picture = LampPresentationBlock(
            id: "picture", kind: .image, assetPath: "Assets/picture.png", altText: "A picture", placement: .background
        )
        if c.video { picture.video = "Assets/loop.mp4" }
        // A loop whose every frame is the still: its range, measured.
        if c.ranged { picture.videoRange = pictureRanges[c.picture] }
        if c.drift { picture.motion = .drift }
        if c.duotone { picture.tint = .duotone }
        picture.wash = c.wash
        var body = LampPresentationBlock(id: "body", kind: .body, text: "By grace you have been saved through faith.")
        body.emphasis = [.init(text: "faith", highlight: "gold"), .init(text: "grace")]
        // A design's still is no block of the slide's (record 0127).
        let carriesPicture = c.picture != .none && !c.design
        var blocks: [LampPresentationBlock] = (carriesPicture ? [picture] : []) + [
            .init(id: "title", kind: .title, text: "Grace"),
            body,
            .init(id: "more", kind: .body, text: "Not of works, lest anyone boast."),
            .init(id: "cite", kind: .citation, text: "Ephesians 2:8"),
            .init(id: "credit", kind: .caption, text: "Photo: a test pattern of the agreement test"),
        ]
        let words = carriesPicture ? 1 : 0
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
        case .grouped:
            // The last cell's words are long enough to step its row down.
            frame("a", through: words)
            frame("b", from: words + 1, through: words + 1)
            frame("c", from: words + 2, through: words + 3)
            blocks[words + 2].text += " For we are his workmanship, created in Christ Jesus for good works."
            return LampPresentationSlide(layout: .titleAndBody, blocks: blocks, reveal: reveal, composition: .init(frames: [
                .init(name: "a", x: 0.04, y: 0.2, width: 0.28, height: 0.4, size: 44, backing: backing(c.backing), sizeWith: "cells"),
                .init(name: "b", x: 0.36, y: 0.2, width: 0.28, height: 0.4, size: 44, backing: backing(c.backing), sizeWith: "cells"),
                .init(name: "c", x: 0.68, y: 0.2, width: 0.28, height: 0.4, size: 44, backing: backing(c.backing), sizeWith: "cells"),
            ]))
        case .held, .heldChart:
            // The caption, which names no frame, goes under the picture as
            // its caption, not the credit of the one behind.
            frame("f", through: words + 3)
            blocks.insert(
                c.arrangement == .held
                    ? .init(id: "held", kind: .image, assetPath: "Assets/held.png", altText: "A flat colour", frame: "p")
                    : Self.chart,
                at: words + 4
            )
            return LampPresentationSlide(layout: .titleAndBody, blocks: blocks, reveal: reveal, composition: .init(frames: [
                .init(name: "f", x: 0.05, y: 0.15, width: 0.4, height: 0.6, size: 40,
                      backing: backing(c.backing), rule: c.rule ? .init(edge: "leading", weight: 8) : nil),
                // Ruled too, above its caption, where the rule and its ring
                // stand between the caption and the picture.
                .init(name: "p", x: 0.55, y: 0.2, width: 0.38, height: 0.55, size: 40,
                      rule: c.rule ? .init(edge: "top", weight: 8) : nil),
            ]))
        }
    }

    /// A chart with bars of each standing, its secondary text and its key.
    static let chart = LampPresentationBlock(
        id: "held", kind: .chart, text: "Love by book",
        chart: .init(
            source: .init(strongs: "G26", translationID: "T"), by: .book,
            values: [
                .init(label: "John", value: 7, detail: "love (7)"), .init(label: "Romans", value: 9, standing: .more),
                .init(label: "Jude", value: 1, standing: .fewer),
            ],
            sources: ["Counted in a test translation."]
        ),
        frame: "p"
    )

    static let theme: LampPresentationTheme = {
        var theme = LampPresentationTheme.lampDark
        theme.highlights = ["gold": "#D4A72C"]
        return theme
    }()

    /// Black on white, where a wash lightens toward white.
    static let paleTheme = LampPresentationTheme(
        id: "pale", backgroundColor: "#FFFFFF", foregroundColor: "#000000", accentColor: "#B4432C",
        highlights: ["gold": "#7A5A00"]
    )

    /// The marks each case must show, at least: its title, the credit of a
    /// picture behind it, and a rule asked for.
    static func expectedKeys(_ c: Case) -> Set<String> {
        let framed: String? = switch c.arrangement {
        case .titleAndBody, .title: nil
        case .frame, .named: "f"
        case .overlap: "a"
        case .creditUnderPlate: "low"
        case .held, .heldChart: "f"
        case .grouped: "a"
        }
        var keys: Set<String> = ["words \(framed ?? "-")/title"]
        // Every frame of the group is judged (record 0142); part way
        // through a reveal, the last cell's words are still to come.
        if c.arrangement == .grouped { keys.formUnion(["words b/body"] + (c.step == nil ? ["words c/more"] : [])) }
        if c.arrangement == .held || c.arrangement == .heldChart {
            keys.insert("words p/credit")
            if c.rule { keys.insert("rule p/-") }
            // A chart's ink, its accent and its quieter text (record 0094).
            if c.arrangement == .heldChart { keys.formUnion(["words p/held", "accent p/held", "quiet p/held"]) }
        } else if c.picture != .none {
            keys.insert("credit -/credit")
        }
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

    /// `locate`, where given, finds the slide's files in place of the
    /// picture's `url` for anything behind and `heldURL` for the held one.
    private static func render(
        _ slide: LampPresentationSlide, picture url: URL?, step: Int? = nil, standard: Bool = false,
        rightToLeft: Bool = false, theme: LampPresentationTheme = Self.theme,
        locate: ((LampPresentationBlock) -> URL?)? = nil, presenting: Bool = false, unsoftened: Bool = false,
        height: CGFloat = 900
    ) throws -> (pixels: Pixels, marks: [LampSlideMark], frames: [LampPresentationFrameTreatment]) {
        try renderReporting(
            slide, picture: url, step: step, standard: standard, rightToLeft: rightToLeft, theme: theme,
            locate: locate, presenting: presenting, unsoftened: unsoftened, height: height
        ).drawn
    }

    private static func renderReporting(
        _ slide: LampPresentationSlide, picture url: URL?, step: Int? = nil, standard: Bool = false,
        rightToLeft: Bool = false, theme: LampPresentationTheme = Self.theme,
        locate: ((LampPresentationBlock) -> URL?)? = nil, presenting: Bool = false, unsoftened: Bool = false,
        height: CGFloat = 900
    ) throws -> (drawn: (pixels: Pixels, marks: [LampSlideMark], frames: [LampPresentationFrameTreatment]),
                 slideWide: LampPresentationBackdrop.Treatment?) {
        var deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
        deck.aspectRatio = standard ? .standard : .widescreen
        var marks: [LampSlideMark] = []
        var frames: [LampPresentationFrameTreatment] = []
        var slideWide: LampPresentationBackdrop.Treatment?
        var canvas = LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck),
            assetURL: locate ?? { $0.isBackground ? url : $0.id == "held" ? Self.heldURL : nil },
            reportsBackdrop: { slideWide = $0 }, reportsFrameTreatments: { frames = $0 }
        )
        if unsoftened { canvas = canvas.unsoftened() }
        let renderer = ImageRenderer(
            content: canvas
                .presenting(presenting)
                .probingMarks { marks = $0 }
                .revealed(atStep: step)
                .frame(width: height * (standard ? 4.0 / 3 : 16.0 / 9), height: height)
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
        return ((Pixels(width: image.width, height: image.height, bytes: bytes), marks, frames), slideWide)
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
        /// For a cell judged otherwise than drawn: which, and how far apart.
        var cell: String?
        var description: String {
            if let cell { return "\(key): \(cell)" }
            return "\(key): judged \(assumed.color) at \(String(format: "%.2f", assumed.contrast)):1, drawn \(drawn.color) at "
                + "\(String(format: "%.2f", drawn.contrast)):1 (target \(target))"
        }
    }

    /// How far, in levels of 255, a cell's drawn darkest or lightest may
    /// stand from the judged cell's laid under its cover, in any channel,
    /// on a picture drawn unsoftened: the rounding of a cover composited
    /// in eight bits (`cellDisagreement(_:over:in:)`).
    static let cellTolerance = 2

    /// The most, in levels of 255, that taking a cover off may loosen the
    /// check of what lies beyond a cell's extremes: its rounding divided by
    /// what the cover lets through. A cell under covers that let through
    /// less than 3/8 is not checked, so a heavy cover can't loosen the
    /// check without limit; its mark is held by the pixel floor alone.
    static let cellMarginCap = 8.0

    /// How many of a mark's cells were checked, on a picture drawn
    /// unsoftened, and where they were judged otherwise than drawn: nil
    /// where every cell checked has, on one of the surfaces the mark was
    /// judged on, the judged cell's darkest and
    /// lightest: each is among the pixels drawn there, laid under that
    /// surface's covers, and no pixel there is darker or lighter, the
    /// covers taken off again. The judge's own grain (record 0071's
    /// cells), so a hairline in a cell is held to be drawn where it was
    /// judged, as the judge counts it, not by how many pixels it covers.
    ///
    /// - Only cells wholly inside the mark: the judge lays a mark's cover
    ///   over every cell its words touch, and a cell that its words only
    ///   touch can reach past the cover drawn, onto picture no word stands
    ///   on.
    /// - Darker and lighter with the covers off: a cover mixes in sRGB and
    ///   can reorder two colours of a cell by luminance, as a wash can
    ///   (record 0111), and the judge takes a cell's extremes before its
    ///   cover, as the sampler read them. Taking a cover off divides its
    ///   rounding by what it lets through, which the margin allows for.
    /// - Each cell on any of the mark's surfaces: a rule's ring is judged
    ///   on its cover and off it, and lies partly on each.
    /// - Surfaces of a flat colour, a plate's, are not the picture's, and
    ///   are left to the pixel floor.
    /// - A cell under any cover too heavy to take off within
    ///   `cellMarginCap` is left to the pixel floor.
    ///
    /// A mark may have no cell checked: one too small to hold a whole
    /// cell, or on a plate, or under a heavy cover. Those are named in
    /// `cellless`, and held by the pixel floor alone.
    private static func cellDisagreement(
        _ mark: LampSlideMark, over backdrop: LampPresentationBackdrop, in pixels: Pixels, exact: Bool
    ) -> (checked: Int, disagreement: String?) {
        let side = pixels.width / backdrop.columns
        guard side > 0, pixels.height / backdrop.rows == side else { return (0, "cells of \(side) pixels") }
        func apart(_ a: LampPresentationColor, _ b: LampPresentationColor) -> Int {
            Int((max(abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue)) * 255).rounded())
        }
        // Unclamped, as a colour with its cover taken off may stand a
        // little past black or white.
        func shifted(_ c: LampPresentationColor, _ levels: Double) -> LampPresentationColor {
            .init(red: c.red + levels / 255, green: c.green + levels / 255, blue: c.blue + levels / 255)
        }
        let inside = backdrop.cellIndices(under: [CGRect(
            x: mark.rect.minX / Double(pixels.width), y: mark.rect.minY / Double(pixels.height),
            width: mark.rect.width / Double(pixels.width), height: mark.rect.height / Double(pixels.height)
        )]).filter { index in
            let (row, column) = index.quotientAndRemainder(dividingBy: backdrop.columns)
            return mark.rect.contains(CGRect(x: column * side, y: row * side, width: side, height: side))
        }
        // Each picture surface: its cells, and how a colour is laid under
        // its covers and taken out from under them.
        typealias Cover = (cells: Set<Int>, laid: (LampPresentationColor) -> LampPresentationColor,
                           bare: (LampPresentationColor) -> LampPresentationColor, through: Double)
        // A cell under a cover too heavy to take off may be drawn under it,
        // so it is not checked against a lighter one either.
        var heavy = Set<Int>()
        let covers: [Cover] = mark.surfaces.compactMap { surface in
            guard surface.ground == nil, let scrim = surface.scrim.flatMap(LampPresentationColor.init(hex:)) else { return nil }
            let layers = surface.below.compactMap { layer in LampPresentationColor(hex: layer.color).map { ($0, layer.opacity) } }
                + [(scrim, surface.opacity)]
            let through = layers.reduce(1.0) { $0 * (1 - $1.1) }
            guard through > 0, Double(cellTolerance + 1) / through <= cellMarginCap else {
                heavy.formUnion(backdrop.cellIndices(under: surface.regions))
                return nil
            }
            func off(_ c: LampPresentationColor, _ over: LampPresentationColor, _ opacity: Double) -> LampPresentationColor {
                .init(
                    red: (c.red - over.red * opacity) / (1 - opacity), green: (c.green - over.green * opacity) / (1 - opacity),
                    blue: (c.blue - over.blue * opacity) / (1 - opacity)
                )
            }
            return (
                Set(backdrop.cellIndices(under: surface.regions)),
                { color in layers.reduce(color) { $0.under($1.0, opacity: $1.1) } },
                { color in layers.reversed().reduce(color) { off($0, $1.0, $1.1) } },
                through
            )
        }
        var worst: (levels: Int, note: String)?
        var checked = 0
        for index in inside.sorted() where !heavy.contains(index) && covers.contains(where: { $0.cells.contains(index) }) {
            checked += 1
            let (row, column) = index.quotientAndRemainder(dividingBy: backdrop.columns)
            var drawn: [LampPresentationColor] = []
            for y in (row * side)..<((row + 1) * side) {
                for x in (column * side)..<((column + 1) * side) { drawn.append(pixels.color(x, y)) }
            }
            let judged = backdrop.cells[index]
            // The cell's least disagreement over the surfaces it was judged on.
            var least: (levels: Int, note: String)?
            for cover in covers where cover.cells.contains(index) {
                var levels = 0
                var note = ""
                // An unsoftened cell is judged as its corners (record 0128),
                // which on a grey picture are among its pixels, and so still
                // catch a wrong region; where its channels peak in different
                // pixels, as the hairline's blue does in the ground, they lie
                // outside them and only bound them (Codex, round 8 on item 8).
                for (name, extreme) in [("darkest", judged.darkest), ("lightest", judged.lightest)] where exact {
                    let expected = cover.laid(extreme)
                    let nearest = drawn.min { apart($0, expected) < apart($1, expected) }!
                    if apart(nearest, expected) > levels {
                        levels = apart(nearest, expected)
                        note = "cell \(index) \(name) judged #\(expected.hex), nearest drawn #\(nearest.hex)"
                    }
                }
                // None beyond them, the covers off, by more than their
                // rounding taken off with them.
                let margin = Double(cellTolerance + 1) / cover.through
                let floor = shifted(judged.darkest, -margin).luminance
                let ceiling = shifted(judged.lightest, margin).luminance
                if let beyond = drawn.first(where: { let l = cover.bare($0).luminance; return l < floor || l > ceiling }) {
                    levels = max(levels, 255)
                    note = "cell \(index) drawn #\(beyond.hex) beyond judged #\(judged.darkest.hex) to #\(judged.lightest.hex)"
                }
                if least.map({ levels < $0.levels }) ?? true { least = (levels, note) }
            }
            guard let least else { continue }
            if worst.map({ least.levels > $0.levels }) ?? true { worst = least }
        }
        guard let worst, worst.levels > cellTolerance else { return (checked, nil) }
        return (checked, worst.note + ", \(worst.levels) levels apart")
    }

    /// How far the drawn contrast may fall short of the judged before it is
    /// a disagreement: from the no-op cases (`theNoOpCasesAgree`), where
    /// what is drawn is what was judged, with room to spare.
    static let tolerance = 0.06

    /// How far the drawn surface may read better than judged before it is
    /// a disagreement: wider, since the sampler softens a picture by its own
    /// blur and the canvas by SwiftUI's, which differ under fine detail by
    /// about a tenth (`theSofteningNoOpAgrees`, an engraving with no cover).
    static let surfaceTolerance = 0.16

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
        let (pixels, marks, _) = try Self.render(slide, picture: url)
        let mark = try #require(marks.first { $0.kind == .words })
        let drawnUnder = try #require(Self.drawnUnder(mark, in: pixels))
        // Within a third of the tolerance the disagreements are judged by.
        #expect(abs(drawnUnder.contrast / mark.contrast - 1) < Self.tolerance / 3, "\(mark.contrast) \(drawnUnder)")
    }

    /// The surface tolerance's basis: words needing no cover over an
    /// engraving, softened by the sampler and drawn softened by the canvas,
    /// agree within it, though not within the tight one.
    @Test func theSofteningNoOpAgrees() throws {
        let url = try #require(Self.pictureURLs[.engraved])
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background),
            .init(id: "title", kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [.init(name: "f", x: 0.2, y: 0.2, width: 0.5, height: 0.4)]))
        let (pixels, marks, _) = try Self.render(slide, picture: url)
        let mark = try #require(marks.first { $0.kind == .words })
        let drawnUnder = try #require(Self.drawnUnder(mark, in: pixels))
        #expect(abs(drawnUnder.contrast / mark.contrast - 1) < Self.surfaceTolerance / 1.3, "\(mark.contrast) \(drawnUnder)")
    }

    /// The disagreements today's code has, by case and mark: each a known
    /// issue until it is fixed. The 133 the test first found closed (record
    /// 0071) with the blur under every shown word and rule ring, a rule
    /// judged on and off a cover a reveal may move, the credit judged on a
    /// frame's cover, and a laid-out slide judged at its bands. Comparing in
    /// both directions finds 11 more, each reading better than judged:
    /// - **A frame's words over another frame's plate, 4.** Frames that
    ///   overlap: the words were judged on the picture, under their own
    ///   cover, and drawn on the neighbour's plate. Judging them so needs
    ///   two covers composited under one mark, which is when the full
    ///   surface model is due; both validators warn of the overlap.
    /// - **A thin rule over the busy picture, 7.** Its ring, a few points
    ///   wide, is judged on cells a hundred wide.
    ///
    /// A frame holding a picture (record 0080) adds none of its own. Its
    /// arrangement puts the ruled frame at a new place on the busy picture,
    /// where 5 more read better than judged, the same with the picture left
    /// unframed and so not held (checked 2026-11-29):
    /// - **The thin rule there, 3,** as above.
    /// - **A citation's accent there, 2,** over the busy picture's fine
    ///   blocks, which the sampler's blur and SwiftUI's soften apart by more
    ///   than the surface tolerance under so short a line.
    ///
    /// A frame holding a chart (record 0094) adds none of its own either:
    /// its ink, accent and quieter text agree on its plate and on the
    /// ground. Its arrangement is the held picture's, so the same 5 of the
    /// ruled frame beside it come again.
    static let known: Set<String> = [
        "busy heldChart auto rule | accent f/cite [surface]",
        "busy heldChart auto rule | rule f/- [surface]",
        "busy heldChart auto.5 rule | accent f/cite [surface]",
        "busy heldChart auto.5 rule | rule f/- [surface]",
        "busy heldChart plate rule | rule f/- [surface]",
        "busy held auto rule | accent f/cite [surface]",
        "busy held auto rule | rule f/- [surface]",
        "busy held auto.5 rule | accent f/cite [surface]",
        "busy held auto.5 rule | rule f/- [surface]",
        "busy held plate rule | rule f/- [surface]",
        "busy frame auto rule step 0 | rule f/- [surface]",
        "busy frame auto rule | rule f/- [surface]",
        "busy frame auto.5 rule step 0 | rule f/- [surface]",
        "busy frame auto.5 rule | rule f/- [surface]",
        "busy frame plate rule step 0 | rule f/- [surface]",
        "busy frame plate rule | rule f/- [surface]",
        "busy named named-plate rule | rule f/- [surface]",
        "busy overlap plate-frame | accent b/cite [surface]",
        "busy overlap plate-frame | words b/more [surface]",
        "calm overlap plate-frame | accent b/cite [surface]",
        "engraved overlap plate-frame | accent b/cite [surface]",
    ]

    /// The marks over a picture drawn unsoftened with no cell checked
    /// (`cellDisagreement(_:over:in:)`), held by the pixel floor alone:
    /// every mark over the engraving and the halves, whose white asks a
    /// cover heavier than `cellMarginCap` lets a cell be checked under.
    /// The busy blocks and the hairline have a cell checked under every
    /// mark.
    static let cellless: Set<String> = [
        // The busy picture under a frame's auto cover: its corners reach
        // two pixels past each cell (Codex, round 9 on item 8), so its
        // covers are too heavy to take off within the margin's cap.
        "busy frame auto unsoftened | accent f/body",
        "busy frame auto unsoftened | accent f/cite",
        "busy frame auto unsoftened | highlight f/body",
        "busy frame auto unsoftened | words f/body",
        "busy frame auto unsoftened | words f/more",
        "busy frame auto unsoftened | words f/title",
        "busy frame auto wash 0.5 unsoftened | accent f/body",
        "busy frame auto wash 0.5 unsoftened | accent f/cite",
        "busy frame auto wash 0.5 unsoftened | highlight f/body",
        "busy frame auto wash 0.5 unsoftened | words f/body",
        "busy frame auto wash 0.5 unsoftened | words f/more",
        "busy frame auto wash 0.5 unsoftened | words f/title",
        "engraved frame auto unsoftened | accent f/body",
        "engraved frame auto unsoftened | accent f/cite",
        "engraved frame auto unsoftened | credit -/credit",
        "engraved frame auto unsoftened | highlight f/body",
        "engraved frame auto unsoftened | words f/body",
        "engraved frame auto unsoftened | words f/more",
        "engraved frame auto unsoftened | words f/title",
        "engraved frame auto wash 0.5 unsoftened | accent f/body",
        "engraved frame auto wash 0.5 unsoftened | accent f/cite",
        "engraved frame auto wash 0.5 unsoftened | credit -/credit",
        "engraved frame auto wash 0.5 unsoftened | highlight f/body",
        "engraved frame auto wash 0.5 unsoftened | words f/body",
        "engraved frame auto wash 0.5 unsoftened | words f/more",
        "engraved frame auto wash 0.5 unsoftened | words f/title",
        "engraved frame plate.4 step 0 unsoftened | accent f/body",
        "engraved frame plate.4 step 0 unsoftened | credit -/credit",
        "engraved frame plate.4 step 0 unsoftened | highlight f/body",
        "engraved frame plate.4 step 0 unsoftened | words f/body",
        "engraved frame plate.4 step 0 unsoftened | words f/title",
        "engraved frame shade rule unsoftened | accent f/body",
        "engraved frame shade rule unsoftened | accent f/cite",
        "engraved frame shade rule unsoftened | credit -/credit",
        "engraved frame shade rule unsoftened | highlight f/body",
        "engraved frame shade rule unsoftened | rule f/-",
        "engraved frame shade rule unsoftened | words f/body",
        "engraved frame shade rule unsoftened | words f/more",
        "engraved frame shade rule unsoftened | words f/title",
        "engraved title step 0 unsoftened | accent -/body",
        "engraved title step 0 unsoftened | accent -/cite",
        "engraved title step 0 unsoftened | credit -/credit",
        "engraved title step 0 unsoftened | highlight -/body",
        "engraved title step 0 unsoftened | words -/title",
        "engraved titleAndBody unsoftened | accent -/body",
        "engraved titleAndBody unsoftened | accent -/cite",
        "engraved titleAndBody unsoftened | credit -/credit",
        "engraved titleAndBody unsoftened | highlight -/body",
        "engraved titleAndBody unsoftened | words -/body",
        "engraved titleAndBody unsoftened | words -/more",
        "engraved titleAndBody unsoftened | words -/title",
        "half frame auto unsoftened | accent f/body",
        "half frame auto unsoftened | accent f/cite",
        "half frame auto unsoftened | highlight f/body",
        "half frame auto unsoftened | words f/body",
        "half frame auto unsoftened | words f/more",
        "half frame auto unsoftened | words f/title",
        "half frame auto wash 0.5 unsoftened | accent f/body",
        "half frame auto wash 0.5 unsoftened | accent f/cite",
        "half frame auto wash 0.5 unsoftened | highlight f/body",
        "half frame auto wash 0.5 unsoftened | words f/body",
        "half frame auto wash 0.5 unsoftened | words f/more",
        "half frame auto wash 0.5 unsoftened | words f/title",
        "half frame plate.4 step 0 unsoftened | accent f/body",
        "half frame plate.4 step 0 unsoftened | highlight f/body",
        "half frame plate.4 step 0 unsoftened | words f/body",
        "half frame plate.4 step 0 unsoftened | words f/title",
        "half frame shade rule unsoftened | accent f/body",
        "half frame shade rule unsoftened | accent f/cite",
        "half frame shade rule unsoftened | highlight f/body",
        "half frame shade rule unsoftened | rule f/-",
        "half frame shade rule unsoftened | words f/body",
        "half frame shade rule unsoftened | words f/more",
        "half frame shade rule unsoftened | words f/title",
        "half title step 0 unsoftened | accent -/body",
        "half title step 0 unsoftened | accent -/cite",
        "half title step 0 unsoftened | highlight -/body",
        "half title step 0 unsoftened | words -/title",
        "half titleAndBody unsoftened | accent -/body",
        "half titleAndBody unsoftened | accent -/cite",
        "half titleAndBody unsoftened | highlight -/body",
        "half titleAndBody unsoftened | words -/body",
        "half titleAndBody unsoftened | words -/more",
        "half titleAndBody unsoftened | words -/title",
    ]

    /// The cases in thirds, each third a test of its own, so the three run
    /// in processes side by side (`Scripts/lampsuite`): every case draws on
    /// the main thread, and a process has one.
    nonisolated static func third(_ index: Int) -> [Case] {
        cases.indices.filter { $0 % 3 == index }.map { cases[$0] }
    }

    @Test func theThirdsHoldEveryCaseOnce() {
        let thirds = (0..<3).map { Self.third($0).map(\.description) }
        #expect(thirds.allSatisfy { !$0.isEmpty })
        #expect(thirds.joined().sorted() == Self.cases.map(\.description).sorted())
    }

    @Test(arguments: third(0))
    func whatIsDrawnUnderEachMarkIsWhatWasJudgedInTheFirstThird(_ c: Case) throws {
        try drawnUnderEachMarkIsWhatWasJudged(c)
    }

    @Test(arguments: third(1))
    func whatIsDrawnUnderEachMarkIsWhatWasJudgedInTheSecondThird(_ c: Case) throws {
        try drawnUnderEachMarkIsWhatWasJudged(c)
    }

    @Test(arguments: third(2))
    func whatIsDrawnUnderEachMarkIsWhatWasJudgedInTheLastThird(_ c: Case) throws {
        try drawnUnderEachMarkIsWhatWasJudged(c)
    }

    private func drawnUnderEachMarkIsWhatWasJudged(_ c: Case) throws {
        let slide = Self.slide(c)
        let url = c.picture == .none ? nil : try #require(Self.pictureURLs[c.picture])
        let theme = c.pale ? Self.paleTheme : Self.theme
        let (pixels, marks, frames) = try Self.render(
            slide, picture: url, step: c.step, standard: c.standard, rightToLeft: c.rightToLeft, theme: theme,
            unsoftened: c.unsoftened && !c.design
        )
        let backdrop = url.flatMap {
            LampPresentationAssetImageCache.backdrop(
                at: .still($0), aspectRatio: c.standard ? .standard : .widescreen,
                look: .init(
                    focus: nil, tint: c.duotone ? .duotone : nil, theme: theme,
                    under: c.unsoftened
                        ? .unsoftened
                        : .softened(wash: c.wash.map { .init(ground: LampPresentationColor(hex: theme.backgroundColor)!, amount: $0) })
                )
            )
        }
        let shown = marks.filter(\.isShown)
        // A held picture is drawn while the words are probed, so a mark
        // lying over it would be read back (record 0080).
        if c.arrangement == .heldChart {
            #expect(slide.composedPlan?.heldPicture?.kind == .chart, "\(c)")
            // Its marks judged on its plate's colour, or the slide's ground,
            // as one flat colour: over a picture the plate hides it, so it
            // isn't read again under every mark (Codex, round 3 on 0094).
            for mark in marks where mark.blockID == "held" {
                #expect(mark.surfaces.allSatisfy { $0.ground != nil && $0.regions.isEmpty }, "\(c) | \(mark.key)")
            }
            // Its frame's rule stands by the caption, under the chart, not
            // above the chart and caption together.
            if let rule = marks.first(where: { $0.key == "rule p/-" }),
               let chart = marks.first(where: { $0.key == "words p/held" }) {
                #expect(rule.rect.minY >= chart.rect.maxY - 1, "\(c): rule at \(rule.rect), chart at \(chart.rect)")
            }
        }
        if c.arrangement == .held {
            #expect(slide.composedPlan?.heldPicture?.id == "held", "\(c)")
            var magenta = 0
            for y in stride(from: 0, to: pixels.height, by: 4) {
                for x in stride(from: 0, to: pixels.width, by: 4) {
                    let color = pixels.color(x, y)
                    if color.red > 0.95, color.green < 0.05, color.blue > 0.95 { magenta += 1 }
                }
            }
            #expect(magenta > 1_000, "\(c): the held picture isn't drawn while probing")
        }
        // Measured, not passed by default: every mark the case must show is
        // there, and each is read back.
        let missing = Self.expectedKeys(c).subtracting(shown.map(\.key))
        #expect(missing.isEmpty, "\(c): no mark for \(missing.sorted())")
        // A rule short of its target in every colour Lamp had is flagged
        // on its frame's report, so render_deck lists the slide.
        for rule in marks where rule.kind == .rule {
            let report = frames.first { $0.name == rule.frame }
            #expect(report?.ruleContrast == rule.contrast, "\(c) | \(rule.key)")
            #expect(report?.ruleIsShort == rule.isShort, "\(c) | \(rule.key)")
            if rule.isShort { print("SURFACE-SHORT \(c) | \(rule.key) at \(rule.contrast)") }
        }
        // Two assertions a mark. The contrast drawn is not short of the
        // least it was judged at: the words read as well as Lamp said. And
        // the surface drawn is the one judged, in both directions: a cover
        // darker or lighter than judged, such as a neighbour's plate behind
        // light words, is a disagreement even where it happens to read.
        var found: [Disagreement] = []
        var cellless: Set<String> = []
        for mark in shown {
            let drawn = try #require(Self.drawnUnder(mark, in: pixels), "\(c) | \(mark.key): nothing read under it")
            let low = mark.contrasts.min() ?? mark.contrast
            let high = mark.contrasts.max() ?? mark.contrast
            // A mark over a video is judged over every grey a frame could
            // show, so the still drawn reads better by design: only short
            // is asked of it. Over a picture drawn unsoftened, the surface
            // is held at the judge's grain, cell by cell, not by a ratio:
            // a hairline in a hundredth of a cell is that cell's extreme
            // to the judge, and too few pixels to move a share of them.
            if c.unsoftened, !mark.moving, drawn.contrast >= low * (1 - Self.tolerance), let backdrop {
                let cells = Self.cellDisagreement(
                    mark, over: backdrop, in: pixels, exact: [.engraved, .half].contains(c.picture)
                )
                if cells.checked == 0 { cellless.insert("\(c) | \(mark.key)") }
                if let cell = cells.disagreement {
                    found.append(Disagreement(
                        key: "\(c) | \(mark.key) [cell]", assumed: (high, ""), drawn: (drawn.contrast, ""), target: mark.target, cell: cell
                    ))
                }
                continue
            }
            let side: String? = if drawn.contrast < low * (1 - Self.tolerance) {
                "short"
            } else if !mark.moving, !c.unsoftened, drawn.contrast > high * (1 + Self.surfaceTolerance) {
                "surface"
            } else {
                nil
            }
            guard let side else { continue }
            found.append(Disagreement(
                key: "\(c) | \(mark.key) [\(side)]",
                assumed: (side == "short" ? low : high, Self.assumedColor(mark, over: backdrop)),
                drawn: (drawn.contrast, "#" + drawn.color.hex), target: mark.target
            ))
        }
        for disagreement in found { print("SURFACE-DISAGREEMENT \(disagreement)") }
        // The marks no cell of which was checked are the ones named: a new
        // one fails, and so does one named that now has a cell.
        let named = Self.cellless.filter { $0.hasPrefix("\(c) | ") }
        for key in cellless.subtracting(named).sorted() { print("SURFACE-CELLLESS \(key)") }
        #expect(cellless == named, "\(c): no cell checked under \(cellless.subtracting(named).sorted()), cells under \(named.subtracting(cellless).sorted())")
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

    /// A frame written inside the survey's clear rect for light words on the
    /// half picture (record 0078) draws no cover, and what is drawn under its
    /// marks is what was judged.
    @Test func aFrameInASurveyedClearRectDrawsNoCoverAndAgrees() throws {
        let url = try #require(Self.pictureURLs[.half])
        var slide = Self.slide(Case(picture: .half, arrangement: .frame, backing: "auto"))
        let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        let surveyed = try LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck), assetURL: { $0.isBackground ? url : nil }
        ).survey()
        let light = try #require(surveyed.survey.inks.first { $0.ink == Self.theme.foregroundColor })
        let clear = try #require(light.clear.first).insetBy(dx: 0.02, dy: 0.02)
        #expect(clear.maxX <= 0.5, "\(clear)")
        var frame = try #require(slide.composition?.frames.first)
        frame.x = clear.minX
        frame.y = clear.minY
        frame.width = clear.width
        frame.height = clear.height
        frame.ink = light.ink
        slide.composition?.frames = [frame]
        let (pixels, marks, frames) = try Self.render(slide, picture: url)
        let report = try #require(frames.first { $0.name == "f" })
        #expect(report.cover == 0, "\(report)")
        // Its words, read back as the agreement test reads every mark.
        let framed = marks.filter { $0.isShown && $0.frame == "f" && $0.kind != .rule }
        #expect(!framed.isEmpty)
        for mark in framed {
            let drawn = try #require(Self.drawnUnder(mark, in: pixels), "\(mark.key): nothing read under it")
            let low = mark.contrasts.min() ?? mark.contrast
            let high = mark.contrasts.max() ?? mark.contrast
            #expect(drawn.contrast >= low * (1 - Self.tolerance), "\(mark.key) short: \(drawn.contrast) against \(low)")
            #expect(drawn.contrast <= high * (1 + Self.surfaceTolerance), "\(mark.key) surface: \(drawn.contrast) against \(high)")
            #expect(drawn.contrast >= LampPresentationBackdrop.targetContrast * (1 - Self.tolerance) || mark.kind != .words,
                    "\(mark.key) reads at \(drawn.contrast)")
        }
    }

    /// A picture of white with a patch of `patch`, filled by `paint`, from
    /// `x` and `y` to its far corner, written to a file.
    private static func picture(from x: Int, _ y: Int, paint: (CGContext, CGRect) -> Void) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        // Core Graphics counts up from the foot.
        paint(context, CGRect(x: x, y: 0, width: 1_600 - x, height: 900 - y))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-patch-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// A rule within a plate's padding is judged on the plate, though its
    /// ring reaches past it (Codex): on a black slide, the amber accent
    /// reads on the ground but not on a white plate.
    @Test func aRuleOnAPlateIsJudgedOnThePlate() throws {
        var slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "title", kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: 0.3, y: 0.3, width: 0.4, height: 0.4, size: 44,
                  backing: .init(form: "plate", color: "#FFFFFF"), rule: .init(edge: "leading", weight: 6)),
        ]))
        slide.backgroundColor = "#000000"
        let (_, marks, _) = try Self.render(slide, picture: nil)
        let rule = try #require(marks.first { $0.kind == .rule })
        let ink = try #require(LampPresentationColor(hex: rule.ink))
        #expect(LampPresentationColor.contrast(ink, .init(red: 1, green: 1, blue: 1)) >= 3, "\(rule.ink)")
    }

    /// A credit held within a frame's faint plate, which can't make it read
    /// alone, keeps its own cover over the plate (Codex), and reads.
    @Test func aCreditKeepsItsCoverWhereTheFramesFallsShort() throws {
        // Black from x 1350 rightward to the slide's foot: the credit, at
        // the foot's right, lies over black and white both.
        let url = try Self.picture(from: 1_350, 760) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: rect.minX, y: rect.minY, width: 120, height: rect.height))
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = Self.creditSlide(plate: .init(form: "plate", fit: "frame", color: "#FFFFFF", opacity: 0.2))
        let (pixels, marks, _) = try Self.render(slide, picture: url)
        let credit = try #require(marks.first { $0.kind == .credit })
        let drawn = try #require(Self.drawnUnder(credit, in: pixels))
        #expect(credit.contrast >= LampPresentationBackdrop.targetContrast, "\(credit.contrast)")
        #expect(drawn.contrast >= LampPresentationBackdrop.targetContrast * (1 - Self.tolerance), "\(drawn)")
    }

    /// A credit that lays no cover of its own leaves no treatment for the
    /// slide's report to choose (Codex): the slide-wide treatment is a
    /// frame's, though the credit's own, on the busy patch, needed more.
    @Test func aCreditWithoutACoverIsNotTheSlidesTreatment() throws {
        // Black, so the frame's words need little, and busy only at the
        // credit, whose own cover (0.63) would outweigh the frame's 0.6.
        let url = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(rect)
            var state: UInt64 = 0x5eed
            for y in stride(from: 0, to: 120, by: 12) {
                for x in stride(from: 1_000, to: 1_600, by: 12) {
                    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let on = state >> 63 == 1
                    context.setFillColor(CGColor(srgbRed: on ? 1 : 0, green: on ? 1 : 0, blue: on ? 1 : 0, alpha: 1))
                    context.fill(CGRect(x: x, y: y, width: 12, height: 12))
                }
            }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = Self.creditSlide(plate: .init(form: "plate", fit: "frame", color: "#111827", opacity: 0.6))
        let (drawn, slideWide) = try Self.renderReporting(slide, picture: url)
        let credit = try #require(drawn.marks.first { $0.kind == .credit })
        // Settled on the frame's plate alone, so it drew no cover of its own.
        #expect(credit.surfaces.count == 1 && credit.surfaces[0].below.isEmpty && credit.surfaces[0].scrim == "#111827")
        let chosen = try #require(slideWide)
        #expect(drawn.frames.contains { $0.treatment == chosen }, "\(chosen.drawnOpacity)")
    }

    /// A credit settled on a frame's plate has its emphasis judged there
    /// too (Codex): gold read over black is lost on a white plate.
    @Test func aCreditsHighlightIsJudgedOnThePlateItSettlesOn() throws {
        // Black, so the credit's own treatment keeps its gold.
        let url = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(rect)
        }
        defer { try? FileManager.default.removeItem(at: url) }
        var slide = Self.creditSlide(plate: .init(form: "plate", fit: "frame", color: "#FFFFFF", opacity: 0.9))
        slide.blocks[2].emphasis = [.init(text: "test pattern", highlight: "gold")]
        let (pixels, marks, _) = try Self.render(slide, picture: url)
        let gold = try #require(marks.first { $0.kind == .highlight && $0.frame == nil })
        let drawn = try #require(Self.drawnUnder(gold, in: pixels))
        #expect(drawn.contrast >= LampPresentationBackdrop.accentContrast * (1 - Self.tolerance), "\(drawn)")
    }

    /// A rounded plate's corner is cut away, so a credit standing in it is
    /// partly on bare picture and keeps its own cover (Codex): the plate's
    /// corner, ten points past the credit's, rounds 48 inward.
    @Test func aCreditInARoundedCornerKeepsItsCover() throws {
        let url = try Self.picture(from: 1_600, 900) { _, _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "picture", kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background),
            .init(id: "title", kind: .title, text: "Grace", frame: "low"),
            .init(id: "credit", kind: .caption, text: "Photo: a test pattern of the agreement test"),
        ], composition: .init(frames: [
            .init(name: "low", x: 0.35, y: 0.62, width: 0.63125, height: 0.362222, size: 28,
                  backing: .init(form: "plate", fit: "frame", padding: 48, radius: 48, color: "#111827", opacity: 0.85)),
        ]))
        let (_, marks, _) = try Self.render(slide, picture: url)
        let credit = try #require(marks.first { $0.kind == .credit })
        #expect(credit.rect.maxX > 1_555 && credit.rect.maxY > 869, "\(credit.rect)")
        // Under its own cover, laid over the plate and alone on the corner.
        #expect(credit.surfaces.count == 2 && credit.surfaces.contains { !$0.below.isEmpty }, "\(credit.surfaces.count)")
    }

    /// Where no colour reads all round a rule, the one that reads under
    /// its stroke is drawn, and the ring is still flagged (Codex): on a
    /// black plate over white, white, not a near-black accent.
    @Test func aRuleNoInkReadsRoundTakesTheBestUnderItsStroke() throws {
        var theme = LampPresentationTheme.lampDark
        theme.accentColor = "#111111"
        theme.foregroundColor = "#FFFFFF"
        theme.backgroundColor = "#000000"
        let url = try Self.picture(from: 1_600, 900) { _, _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "picture", kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background),
            .init(id: "title", kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: 0.3, y: 0.3, width: 0.4, height: 0.4, size: 44,
                  backing: .init(form: "plate", color: "#000000", opacity: 1), rule: .init(edge: "leading", weight: 6)),
        ]))
        let (_, marks, frames) = try Self.render(slide, picture: url, theme: theme)
        let rule = try #require(marks.first { $0.kind == .rule })
        let ink = try #require(LampPresentationColor(hex: rule.ink))
        #expect(LampPresentationColor.contrast(ink, .init(red: 0, green: 0, blue: 0)) >= 3, "\(rule.ink)")
        #expect(rule.isShort && frames.first?.ruleIsShort == true)
    }

    /// A credit keeping its own cover over a frame's faint plate, re-judged
    /// there, is reported as judged (Codex): the slide's treatment, the
    /// credit's here, gives the ink and contrast drawn.
    @Test func aCreditKeepingItsCoverIsReportedAsDrawn() throws {
        // White, busy at the credit.
        let url = try Self.picture(from: 0, 0) { context, _ in
            var state: UInt64 = 0x5eed
            for y in stride(from: 0, to: 120, by: 12) {
                for x in stride(from: 1_000, to: 1_600, by: 12) {
                    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let on = state >> 63 == 1
                    context.setFillColor(CGColor(srgbRed: on ? 1 : 0, green: on ? 1 : 0, blue: on ? 1 : 0, alpha: 1))
                    context.fill(CGRect(x: x, y: y, width: 12, height: 12))
                }
            }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = Self.creditSlide(plate: .init(form: "plate", fit: "frame", color: "#FFFFFF", opacity: 0.3))
        let (drawn, slideWide) = try Self.renderReporting(slide, picture: url)
        let credit = try #require(drawn.marks.first { $0.kind == .credit })
        let chosen = try #require(slideWide)
        #expect(credit.surfaces.contains { !$0.below.isEmpty } && !drawn.frames.contains { $0.treatment == chosen })
        #expect(chosen.text == credit.ink && chosen.drawnContrast == credit.contrast, "\(chosen.drawnContrast) \(credit.contrast)")
    }

    /// A frame's words over a loop of `#101010`, with `range`.
    private static func loopSlide(_ range: LampPresentationVideoRange?) -> LampPresentationSlide {
        var picture = LampPresentationBlock(
            id: "picture", kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background
        )
        picture.video = "Assets/loop.mp4"
        picture.videoRange = range
        return LampPresentationSlide(layout: .titleAndBody, blocks: [
            picture, .init(id: "title", kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [.init(name: "f", x: 0.3, y: 0.3, width: 0.4, height: 0.3, size: 44)]))
    }

    private static func darkLoop() throws -> URL {
        try picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0x10 / 255, green: 0x10 / 255, blue: 0x10 / 255, alpha: 1))
            context.fill(rect)
        }
    }

    /// Over a dark loop, white words need no cover where its range says
    /// it stays dark, and are covered where nothing is known of it
    /// (record 0072).
    @Test func aDarkLoopsRangeLeavesWhiteWordsUncovered() throws {
        let url = try Self.darkLoop()
        defer { try? FileManager.default.removeItem(at: url) }
        let ranged = LampPresentationVideoRange(low: 0, high: 0.2, bytes: Self.fileSize(url))
        let with = try #require(Self.render(Self.loopSlide(ranged), picture: url).frames.first)
        let without = try #require(Self.render(Self.loopSlide(nil), picture: url).frames.first)
        #expect(with.text == Self.theme.foregroundColor && with.cover == 0, "\(with.text) \(with.cover)")
        #expect(without.cover > 0, "\(without.cover)")
    }

    /// A wash (record 0111) is drawn over the picture, toward the theme's
    /// ground, and the words are judged under it: a light grey the theme's
    /// light words need covering over reads with none once washed. Asked
    /// unwashed, washed and unwashed again, so a reading kept without its
    /// wash would be served to the other.
    @Test func aWashIsDrawnOverThePictureAndJudgedUnderIt() throws {
        let url = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
            context.fill(rect)
        }
        defer { try? FileManager.default.removeItem(at: url) }
        func slide(wash: Double?) -> LampPresentationSlide {
            var slide = Self.loopSlide(nil)
            slide.blocks[0].video = nil
            slide.blocks[0].wash = wash
            return slide
        }
        let ground = try #require(LampPresentationColor(hex: Self.theme.backgroundColor))
        for wash in [nil, 0.7, nil] {
            let drawn = try Self.render(slide(wash: wash), picture: url)
            let frame = try #require(drawn.frames.first)
            // Far from the words, the picture as drawn: washed or not.
            let corner = drawn.pixels.color(20, 20)
            let expected = Self.grey(0.6).under(ground, opacity: wash ?? 0)
            #expect(abs(corner.red - expected.red) <= 2 / 255 && abs(corner.blue - expected.blue) <= 2 / 255, "\(wash ?? 0): #\(corner.hex)")
            if wash == nil {
                #expect(frame.cover > 0 || frame.text != Self.theme.foregroundColor, "\(frame.text) \(frame.cover)")
            } else {
                #expect(frame.text == Self.theme.foregroundColor && frame.cover == 0, "\(frame.text) \(frame.cover)")
            }
        }
    }

    /// A picture drawn unsoftened is never washed, though its block asks
    /// for one: its reading keeps no samples to wash, and a cell's own two
    /// washed can be reordered as its samples would not be (record 0111).
    /// The look can't carry a wash then, the canvas draws none, and no
    /// reading is offered for a tool to wash.
    @Test func anUnsoftenedPictureIsNeverWashed() throws {
        let url = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
            context.fill(rect)
        }
        defer { try? FileManager.default.removeItem(at: url) }
        var slide = Self.loopSlide(nil)
        slide.blocks[0].video = nil
        slide.blocks[0].wash = 0.7
        let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: { $0.isBackground ? url : nil })
        #expect(canvas.backdropLook.wash != nil && canvas.washReading() != nil)
        let unsoftened = canvas.unsoftened()
        #expect(unsoftened.backdropLook.under == .unsoftened)
        #expect(unsoftened.backdropLook.wash == nil)
        #expect(unsoftened.washReading() == nil)
        // Far from the words, the picture as it is, not washed.
        let drawn = try Self.render(slide, picture: url, unsoftened: true)
        let corner = drawn.pixels.color(20, 20)
        #expect(abs(corner.red - 0.6) <= 2 / 255 && abs(corner.blue - 0.6) <= 2 / 255, "#\(corner.hex)")
    }

    /// A design's still (record 0127) is drawn as the page drew it, with
    /// nothing spread under the words: on the hairline and its grain, every
    /// pixel under a frame's words, drawn with no cover, is the still's own.
    @Test func thePixelUnderAFramesWordsIsTheStillsOnAHairline() throws {
        let url = try #require(Self.pictureURLs[.hairline])
        let slide = Self.slide(Case(picture: .hairline, arrangement: .frame, backing: "auto", unsoftened: true, design: true))
        let (pixels, marks, frames) = try Self.render(slide, picture: url)
        #expect(frames.first { $0.name == "f" }?.cover == 0)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var still = [UInt8](repeating: 0, count: 1_600 * 900 * 4)
        let context = try #require(CGContext(
            data: &still, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 1_600 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1_600, height: 900))
        let words = marks.filter { $0.isShown && $0.kind == .words && $0.frame == "f" }
        #expect(!words.isEmpty)
        var apart = 0, hairlines = 0
        for mark in words {
            for y in Int(mark.rect.minY.rounded(.up))..<Int(mark.rect.maxY.rounded(.down)) {
                for x in Int(mark.rect.minX.rounded(.up))..<Int(mark.rect.maxX.rounded(.down)) {
                    let at = (y * 1_600 + x) * 4
                    let drawn = pixels.color(x, y)
                    let own = [still[at], still[at + 1], still[at + 2]].map { Double($0) / 255 }
                    apart = max(apart, Int((max(abs(drawn.red - own[0]), abs(drawn.green - own[1]), abs(drawn.blue - own[2])) * 255).rounded()))
                    if y % 90 == 45 { hairlines += 1 }
                }
            }
        }
        // The hairline crosses the words, so there was one to spread.
        #expect(hairlines > 0)
        #expect(apart <= 1, "a pixel under the words stands \(apart) levels from the still's")
    }

    /// Read softened, a cell where wide black and white stripes meet is
    /// spread from a dark grey to a light one: an ink between them, as far
    /// from each as it can be, keeps 2:1 or more against either extreme, yet
    /// can't be read on the tones between, and the cell is judged at 1:1
    /// (record 0131; Codex, round 2 on item 8).
    @Test func aSoftenedCellSpanningTheInkFails() throws {
        let url = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for x in stride(from: 0, to: 1_600, by: 160) { context.fill(CGRect(x: CGFloat(x), y: 0, width: 80, height: rect.height)) }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let read = try #require(LampPresentationBackdropSampler.backdrop(at: url, aspectRatio: .widescreen))
        let widest = try #require(read.cells.max { a, b in
            a.lightest.luminance / (a.darkest.luminance + 0.05) < b.lightest.luminance / (b.darkest.luminance + 0.05)
        })
        let dark = widest.darkest.luminance, light = widest.lightest.luminance
        // The luminance as far from both, by contrast, as can be.
        let middle = ((dark + 0.05) * (light + 0.05)).squareRoot() - 0.05
        let level = LampPresentationVideoRange.grey(ofLuminance: middle)
        let ink = LampPresentationColor(red: level, green: level, blue: level)
        #expect(LampPresentationColor.contrast(ink, widest.darkest) >= 2 && LampPresentationColor.contrast(ink, widest.lightest) >= 2,
                "#\(widest.darkest.hex) to #\(widest.lightest.hex)")
        #expect(LampPresentationBackdrop.contrast(of: ink, over: [widest], scrim: .init(red: 0, green: 0, blue: 0), opacity: 0) == 1)
    }

    /// A still with a part left transparent shows the slide's ground there,
    /// and is read so: on a white slide, the light ink isn't chosen over it
    /// as if it were black, and the readings over two grounds are kept apart
    /// (Codex, round 2 on item 8).
    @Test func aTransparentStillIsReadOverTheSlidesGround() throws {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-clear-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        defer { try? FileManager.default.removeItem(at: url) }
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        let black = LampPresentationColor(red: 0, green: 0, blue: 0)
        for (under, ground) in [(LampPresentationAssetImageCache.BackdropLook.Under.unsoftened, white), (.unsoftened, black),
                                (.softened(wash: nil), white)] {
            let read = try #require(LampPresentationAssetImageCache.backdrop(
                at: .still(url), aspectRatio: .widescreen, look: .init(theme: Self.theme, under: under, ground: ground)
            ))
            #expect(read.cells.allSatisfy { $0.darkest == ground && $0.lightest == ground }, "\(under) over #\(ground.hex)")
        }
        // Drawn on a white slide, the words aren't the theme's light ink
        // laid on nothing.
        var slide = LampPresentationSlide(
            layout: .titleAndBody,
            blocks: [.init(id: "title", kind: .title, text: "Grace", frame: "f")],
            composition: .init(frames: [.init(name: "f", x: 0.2, y: 0.2, width: 0.5, height: 0.4, size: 44)]),
            design: .init(still: "Assets/still.png", drawn: .init(with: "w"))
        )
        slide.backgroundColor = "#FFFFFF"
        let (pixels, marks, frames) = try Self.render(slide, picture: url)
        let frame = try #require(frames.first { $0.name == "f" })
        #expect(frame.text != Self.theme.foregroundColor || frame.cover > 0, "\(frame.text) at \(frame.cover)")
        for mark in marks where mark.isShown && mark.kind == .words {
            let drawn = try #require(Self.drawnUnder(mark, in: pixels))
            #expect(drawn.contrast >= LampPresentationBackdrop.targetContrast * (1 - Self.tolerance), "\(mark.key) at \(drawn.contrast)")
        }
    }

    /// A half-transparent black poster on a white slide is softened as it
    /// is read, laid over the ground first (Codex, round 3 on item 8): read
    /// mid-grey, it was drawn with a blurred copy of the poster alone laid
    /// over the grey, darker under the words than the grey they were judged
    /// on. On a composed slide and a slide-wide one.
    @Test(arguments: [false, true])
    func aTransparentPictureIsSoftenedOverTheSlidesGround(composed: Bool) throws {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-veil-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        defer { try? FileManager.default.removeItem(at: url) }
        let poster = LampPresentationBlock(
            id: "picture", kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background
        )
        var slide = composed
            ? LampPresentationSlide(
                layout: .titleAndBody,
                blocks: [poster, .init(id: "title", kind: .title, text: "Grace", frame: "f")],
                composition: .init(frames: [.init(name: "f", x: 0.2, y: 0.2, width: 0.5, height: 0.4, size: 44)])
            )
            : LampPresentationSlide(layout: .titleAndBody, blocks: [poster, .init(id: "title", kind: .title, text: "Grace")])
        slide.backgroundColor = "#FFFFFF"
        let (pixels, marks, _) = try Self.render(slide, picture: url)
        let words = marks.filter { $0.isShown && $0.kind == .words }
        #expect(!words.isEmpty)
        for mark in words {
            let drawn = try #require(Self.drawnUnder(mark, in: pixels))
            #expect(drawn.contrast >= LampPresentationBackdrop.targetContrast * (1 - Self.tolerance), "\(mark.key) at \(drawn.contrast) over #\(drawn.color.hex)")
        }
    }

    /// An unsoftened read takes a picture at its own size up to 3,840
    /// pixels on its longest side, so `render_design`'s stills are read at
    /// their own pixels and an imported one of 12,000 is not decoded whole
    /// (Codex, round 2 on item 8).
    @Test func anUnsoftenedReadIsBounded() {
        #expect(LampPresentationBackdropSampler.unsoftenedReadSize(1_920) == 1_920)
        #expect(LampPresentationBackdropSampler.unsoftenedReadSize(1_440) == 1_440)
        #expect(LampPresentationBackdropSampler.unsoftenedReadSize(12_000) == 3_840)
    }

    /// A design's still is read at its own pixels (Codex, round 1 on item
    /// 8): at `render_design`'s sizes, 1,920 by 1,080 and 1,440 by 1,080,
    /// black hairlines a pixel wide every four on white, under black words,
    /// drawn at those sizes. Read at the design's 1,600 units, the hairlines
    /// were averaged into a grey the words read over, and drawn sharp they
    /// read short.
    @Test(arguments: [false, true])
    func aDesignsStillIsReadAtItsOwnPixels(standard: Bool) throws {
        let width = standard ? 1_440 : 1_920
        let context = try #require(CGContext(
            data: nil, width: width, height: 1_080, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: 1_080))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        for y in stride(from: 0, to: 1_080, by: 4) { context.fill(CGRect(x: 0, y: y, width: width, height: 1)) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-native-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        defer { try? FileManager.default.removeItem(at: url) }
        // Every cell holds a hairline, read black.
        let read = try #require(LampPresentationBackdropSampler.backdrop(
            at: url, aspectRatio: standard ? .standard : .widescreen, softened: false
        ))
        #expect(read.cells.allSatisfy { $0.darkest == .init(red: 0, green: 0, blue: 0) }, "a cell read no hairline")
        let slide = LampPresentationSlide(
            layout: .titleAndBody,
            blocks: [
                .init(id: "title", kind: .title, text: "Grace", frame: "f"),
                .init(id: "body", kind: .body, text: "By grace you have been saved through faith.", frame: "f"),
            ],
            composition: .init(frames: [.init(name: "f", x: 0.2, y: 0.2, width: 0.6, height: 0.5, size: 44)]),
            design: .init(still: "Assets/still.png", drawn: .init(with: "w"))
        )
        let (pixels, marks, _) = try Self.render(slide, picture: url, standard: standard, theme: Self.paleTheme, height: 1_080)
        #expect(pixels.width == width && pixels.height == 1_080)
        let words = marks.filter { $0.isShown && $0.kind == .words }
        #expect(!words.isEmpty)
        for mark in words {
            let drawn = try #require(Self.drawnUnder(mark, in: pixels))
            let low = mark.contrasts.min() ?? mark.contrast
            #expect(drawn.contrast >= low * (1 - Self.tolerance), "\(mark.key) short: \(drawn.contrast) against \(low)")
        }
    }

    /// A background block naming a design's still, as an old phone draws
    /// it, is not read for the design (record 0127): its wash, tint and
    /// focus are neither drawn nor judged, and the still is drawn
    /// unsoftened, with no wash to read again.
    @Test func aFallbackBlocksWashIsntRead() throws {
        let url = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
            context.fill(rect)
        }
        defer { try? FileManager.default.removeItem(at: url) }
        var slide = Self.loopSlide(nil)
        slide.blocks[0].video = nil
        slide.blocks[0].wash = 0.7
        slide.blocks[0].tint = .duotone
        slide.blocks[0].focus = .init(x: 0.9, y: 0.9)
        slide.design = .init(still: slide.blocks[0].assetPath, drawn: .init(with: "w"))
        let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: { $0.isBackground ? url : nil })
        #expect(canvas.backdropLook.under == .unsoftened)
        #expect(canvas.backdropLook.tint == nil && canvas.backdropLook.focus == nil)
        #expect(canvas.washReading() == nil)
        let drawn = try Self.render(slide, picture: url)
        let corner = drawn.pixels.color(20, 20)
        #expect(abs(corner.red - 0.6) <= 2 / 255 && abs(corner.blue - 0.6) <= 2 / 255, "#\(corner.hex)")
    }

    /// A loop from a file plays washed, so its greys are judged washed; a
    /// clip streamed over the picture plays unwashed over the washed
    /// poster, so its greys are judged as they are (record 0111).
    @Test func aStreamedClipPlaysUnwashedOverItsWashedPoster() throws {
        let url = try Self.darkLoop()
        defer { try? FileManager.default.removeItem(at: url) }
        var looped = Self.loopSlide(nil)
        looped.blocks[0].wash = 0.7
        var streamed = looped
        streamed.blocks[0].video = nil
        streamed.blocks[0].clip = .init(source: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        let loop = try #require(Self.render(looped, picture: url).frames.first)
        #expect(loop.text == Self.theme.foregroundColor && loop.cover == 0, "\(loop.text) \(loop.cover)")
        let clip = try Self.render(streamed, picture: url)
        let report = try #require(clip.frames.first)
        #expect(report.cover > 0, "\(report.cover)")
        let ground = try #require(LampPresentationColor(hex: Self.theme.backgroundColor))
        let poster = Self.grey(0x10 / 255).under(ground, opacity: 0.7)
        let corner = clip.pixels.color(20, 20)
        #expect(abs(corner.green - poster.green) <= 2 / 255, "#\(corner.hex) against #\(poster.hex)")
    }

    private static func grey(_ value: Double) -> LampPresentationColor { .init(red: value, green: value, blue: value) }

    /// A loop played with no still to read is judged over its ground and
    /// the greys it may show, washed as its frames are drawn: light words
    /// over a loop of any grey take a cover, and none once it is washed
    /// wholly to the ground (Codex, round 1 on item 5).
    @Test func aLoopWithNoStillIsJudgedOverWhatItMayShow() throws {
        let loop = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-loop-\(UUID().uuidString).mp4")
        try Data(repeating: 7, count: 64).write(to: loop)
        defer { try? FileManager.default.removeItem(at: loop) }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-none-\(UUID().uuidString).png")
        func frame(wash: Double?) throws -> LampPresentationFrameTreatment {
            var slide = Self.loopSlide(nil)
            slide.blocks[0].wash = wash
            let drawn = try Self.render(
                slide, picture: nil,
                locate: { $0.assetPath == "Assets/loop.mp4" ? loop : $0.isBackground ? missing : nil }
            )
            return try #require(drawn.frames.first)
        }
        let unwashed = try frame(wash: nil)
        #expect(unwashed.cover > 0, "\(unwashed.cover)")
        let washed = try frame(wash: 1)
        #expect(washed.cover == 0 && washed.text == Self.theme.foregroundColor, "\(washed.text) \(washed.cover)")
        // Where the still isn't found at all, as a tool's files are looked
        // for, the file played stands in for it.
        var slide = Self.loopSlide(nil)
        slide.blocks[0].wash = nil
        let unfound = try Self.render(slide, picture: nil, locate: { $0.assetPath == "Assets/loop.mp4" ? loop : nil })
        #expect((try #require(unfound.frames.first)).cover > 0)
    }

    /// A loop with no still is read as its ground and what it may show,
    /// from a source that can't be opened as a picture: a red picture
    /// planted where the old reading named it, beside the loop, is never
    /// read, so nothing red is softened under the words (Codex, rounds 2 and
    /// 3 on item 5). The survey reads it so too, rather than refusing it.
    @Test func aLoopWithNoStillIsNeverReadAsAStill() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let loop = folder.appendingPathComponent("loop.mp4")
        try Data(repeating: 7, count: 64).write(to: loop)
        let red = try Self.picture(from: 0, 0) { context, rect in
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(rect)
        }
        try FileManager.default.moveItem(at: red, to: loop.appendingPathExtension("lamp-posterless"))
        var slide = Self.loopSlide(nil)
        slide.blocks[0].assetPath = nil
        let locate: (LampPresentationBlock) -> URL? = { $0.assetPath == "Assets/loop.mp4" ? loop : nil }
        let drawn = try Self.render(slide, picture: nil, locate: locate)
        let words = try #require(drawn.marks.first { $0.kind == .words })
        let under = drawn.pixels.color(Int(words.rect.midX), Int(words.rect.midY))
        // The ground and its cover under the words, both near neutral: no
        // red softened in beneath them.
        #expect(under.red - under.blue < 0.1, "#\(under.hex) under the words")
        let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: locate)
        guard case .posterless(let movie, _)? = canvas.backdropSource else {
            Issue.record("\(String(describing: canvas.backdropSource))")
            return
        }
        #expect(movie == loop)
        let surveyed = try canvas.survey()
        #expect(surveyed.tones != nil)
    }

    /// A slide whose still can't be read reports that its words weren't
    /// judged, laid out or composed: never a list of none (Codex, round 3
    /// on item 5).
    @Test func aStillThatCantBeReadIsReportedUnjudged() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-none-\(UUID().uuidString).png")
        let picture = LampPresentationBlock(kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background)
        let slides = [
            LampPresentationSlide(layout: .title, blocks: [picture, .init(kind: .title, text: "Grace")]),
            Self.slide(Case(picture: .calm, arrangement: .frame, backing: "auto")),
        ]
        for slide in slides {
            var judged: LampPresentationSlideJudgement?
            let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
            let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: { $0.isBackground ? missing : nil })
                .reportingAsks { judged = $0 }
            let renderer = ImageRenderer(content: canvas.frame(width: 1_600, height: 900))
            renderer.scale = 1
            _ = renderer.cgImage
            #expect(judged == .unreadable, "\(slide.layout): \(String(describing: judged))")
        }
    }

    /// A still whose file is there but won't decode is no still: a loop
    /// played over it is judged as a loop with no still, and the survey
    /// reads it so, rather than the words being chosen for the bare ground
    /// (Codex, round 4 on item 5).
    @Test func aStillThatWontDecodeIsNoStill() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let loop = folder.appendingPathComponent("loop.mp4")
        try Data(repeating: 7, count: 64).write(to: loop)
        let broken = folder.appendingPathComponent("still.png")
        try Data("not a picture".utf8).write(to: broken)
        let slide = Self.loopSlide(nil)
        let locate: (LampPresentationBlock) -> URL? = { $0.assetPath == "Assets/loop.mp4" ? loop : $0.isBackground ? broken : nil }
        let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        var judged: LampPresentationSlideJudgement?
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: locate)
            .reportingAsks { judged = $0 }
        guard case .posterless? = canvas.backdropSource else {
            Issue.record("\(String(describing: canvas.backdropSource))")
            return
        }
        let renderer = ImageRenderer(content: canvas.frame(width: 1_600, height: 900))
        renderer.scale = 1
        _ = renderer.cgImage
        guard case .judged(let asks)? = judged else {
            Issue.record("\(String(describing: judged))")
            return
        }
        #expect(asks.contains { $0.ask != nil })
        #expect(try canvas.survey().tones != nil)
    }

    /// Two sets of words either side of a sampler cell's edge, closer than
    /// a thousandth of the slide, read different cells and are judged
    /// apart: the one reaching over a dark column needs cover, the other
    /// none (Codex, round 4 on item 5).
    @Test func wordsEitherSideOfACellsEdgeAreJudgedApart() throws {
        let url = try Self.picture(from: 0, 0) { context, _ in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 795, height: 900))
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let theme = LampPresentationTheme.parchment
        let look = LampPresentationAssetImageCache.BackdropLook(theme: theme)
        func ask(_ x: Double) -> LampPresentationFrameAsk {
            .init(
                name: "f", regions: [CGRect(x: x, y: 0.3, width: 0.02, height: 0.1)], moments: 1, tones: nil,
                asked: .init(), own: .init(), laidOut: false
            )
        }
        func judged(_ x: Double) -> LampPresentationFrameJudgement? {
            LampPresentationAssetImageCache.judgement(
                of: ask(x), over: .still(url), aspectRatio: .widescreen, theme: theme, look: look
            )
        }
        let clear = try #require(judged(0.5001))
        let reaching = try #require(judged(0.4999))
        #expect(clear.uncovered, "\(clear.treatment)")
        #expect(!reaching.uncovered, "\(reaching.treatment)")
    }

    /// A loop Lamp won't play, as a `.webm`, never plays, so with its still
    /// missing it is no picture to judge over: unreadable, not judged as a
    /// loop with no still (Codex, round 3 on item 5).
    @Test func aLoopLampWontPlayIsNotJudgedWithoutItsStill() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let webm = folder.appendingPathComponent("loop.webm")
        try Data(repeating: 7, count: 64).write(to: webm)
        var slide = Self.loopSlide(nil)
        slide.blocks[0].video = "Assets/loop.webm"
        let locate: (LampPresentationBlock) -> URL? = { block in
            block.assetPath == "Assets/loop.webm" ? webm : block.isBackground ? folder.appendingPathComponent("none.png") : nil
        }
        let deck = LampPresentationDeck(title: "D", theme: Self.theme, slides: [slide])
        var judged: LampPresentationSlideJudgement?
        let canvas = LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), assetURL: locate)
            .reportingAsks { judged = $0 }
        if case .posterless? = canvas.backdropSource { Issue.record("judged as a loop with no still") }
        let renderer = ImageRenderer(content: canvas.frame(width: 1_600, height: 900))
        renderer.scale = 1
        _ = renderer.cgImage
        #expect(judged == .unreadable)
    }

    /// A washed reading is made under one look at the file: read twice, a
    /// file replaced between the reads would keep the old pixels under the
    /// new revision (Codex, round 2 on item 5).
    @Test func aWashedReadingLooksAtItsFileOnce() throws {
        let url = try #require(Self.pictureURLs[.calm])
        final class Count: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
            var seen: Int { lock.lock(); defer { lock.unlock() }; return value }
        }
        let count = Count()
        let token = UUID().uuidString
        let look = LampPresentationAssetImageCache.BackdropLook(
            theme: Self.theme, wash: .init(ground: LampPresentationColor(hex: Self.theme.backgroundColor)!, amount: 0.37)
        )
        let read = LampPresentationAssetImageCache.$readRevision.withValue({ _ in "\(token)-\(count.next())" }) {
            LampPresentationAssetImageCache.backdrop(at: .still(url), aspectRatio: .widescreen, look: look)
        }
        #expect(read != nil)
        #expect(count.seen == 1, "\(count.seen) looks")
    }

    /// The wash laid on a reading is the reading of the washed picture: a
    /// checker of a 25% grey, pure blue and white, whose corners give cells
    /// all three, the blue between until a pale wash puts it lowest (Codex,
    /// round 1 on item 5). Each cell's darkest and lightest agree within
    /// two bytes near white; a cell whose extremes are washed, not its
    /// samples, is farther apart than that.
    @Test func aWashedReadingIsTheReadingOfTheWashedPicture() throws {
        func picture(washed: Bool) throws -> CGImage {
            let context = try #require(CGContext(
                data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            let colours = [CGColor(srgbRed: 64.0 / 255, green: 64.0 / 255, blue: 64.0 / 255, alpha: 1),
                           CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)]
            for row in 0..<(900 / 15) {
                for column in 0..<(1_600 / 15 + 1) {
                    context.setFillColor(colours[(row + column) % 3])
                    context.fill(CGRect(x: column * 15, y: row * 15, width: 15, height: 15))
                }
            }
            if washed {
                context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.3))
                context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
            }
            return try #require(context.makeImage())
        }
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        let read = try #require(LampPresentationBackdropSampler.backdrop(from: try picture(washed: false), aspectRatio: .widescreen))
        #expect(read.samples?.rgb.count == read.cells.count * 27)
        let washedReading = read.washed(toward: white, by: 0.3)
        let readingWashed = try #require(LampPresentationBackdropSampler.backdrop(from: try picture(washed: true), aspectRatio: .widescreen))
        let apart = zip(washedReading.cells, readingWashed.cells).map { washed, read in
            max(abs(washed.darkest.luminance - read.darkest.luminance), abs(washed.lightest.luminance - read.lightest.luminance))
        }
        #expect((apart.max() ?? 0) < 0.02, "\(apart.max() ?? 0) apart in \(apart.filter { $0 >= 0.02 }.count) cells")
    }

    /// Read unsoftened, a cell is its hundred pixels' darkest and lightest,
    /// on a picture of the design's own size: a single black pixel on white is its
    /// cell's darkest wherever in the cell it stands, and no other cell's,
    /// at either shape. Read softened, it is spread into a grey.
    @Test func anUnsoftenedReadingTakesEachCellsExtremesOverItsHundred() throws {
        let black = LampPresentationColor(red: 0, green: 0, blue: 0)
        let white = LampPresentationColor(red: 1, green: 1, blue: 1)
        let dots: [(x: Int, y: Int, ratio: LampPresentationAspectRatio)] = [
            (10, 20, .widescreen), (19, 29, .widescreen), (1_595, 3, .widescreen), (803, 456, .widescreen), (803, 456, .standard),
        ]
        for dot in dots {
            let url = try Self.picture(from: 1_600, 900) { context, _ in
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                // Core Graphics counts up from the foot.
                context.fill(CGRect(x: dot.x, y: 899 - dot.y, width: 1, height: 1))
            }
            defer { try? FileManager.default.removeItem(at: url) }
            // The standard shape shows the middle 1,200 of the 1,600.
            let columns = dot.ratio == .widescreen ? 160 : 120
            let x = dot.ratio == .widescreen ? dot.x : dot.x - 200
            let cell = (dot.y / 10) * columns + x / 10
            let unsoftened = try #require(LampPresentationBackdropSampler.backdrop(at: url, aspectRatio: dot.ratio, softened: false))
            #expect(unsoftened.columns == columns && unsoftened.rows == 90)
            #expect(unsoftened.cells[cell].darkest == black, "\(dot): #\(unsoftened.cells[cell].darkest.hex)")
            #expect(unsoftened.cells[cell].lightest == white, "\(dot)")
            // And of every cell whose two-pixel apron reaches it, a resize's
            // blend across a cell's edge (Codex, round 9 on item 8), and no
            // other.
            let reached = Set(unsoftened.cells.indices.filter { index in
                let (row, column) = index.quotientAndRemainder(dividingBy: columns)
                return (column * 10 - 2..<column * 10 + 12).contains(x) && (row * 10 - 2..<row * 10 + 12).contains(dot.y)
            })
            #expect(reached.contains(cell))
            let others = unsoftened.cells.indices.filter { unsoftened.cells[$0].darkest != white }
            #expect(Set(others) == reached, "\(dot): \(others.prefix(6)) against \(reached.sorted().prefix(6))")
            let softened = try #require(LampPresentationBackdropSampler.backdrop(at: url, aspectRatio: dot.ratio))
            #expect(softened.cells[cell].darkest.luminance > 0.2, "\(dot): #\(softened.cells[cell].darkest.hex)")
        }
    }

    /// Read unsoftened, a cell is its corners, which bound any blend of its
    /// pixels a still drawn at another size shows: alternating `#FF0000`
    /// and `#009500` columns each read 5.25:1 against black, their half
    /// blend 2.92:1, so black words are judged short over them (Codex,
    /// round 8 on item 8).
    @Test func anUnsoftenedCellBoundsTheBlendsAResizedStillShows() throws {
        let url = try Self.picture(from: 1_600, 900) { context, _ in
            for x in stride(from: 0, to: 1_600, by: 2) {
                context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 1, height: 900))
                context.setFillColor(CGColor(srgbRed: 0, green: 0x95 / 255, blue: 0, alpha: 1))
                context.fill(CGRect(x: x + 1, y: 0, width: 1, height: 900))
            }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let unsoftened = try #require(LampPresentationBackdropSampler.backdrop(at: url, aspectRatio: .widescreen, softened: false))
        let black = LampPresentationColor(red: 0, green: 0, blue: 0)
        let blend = LampPresentationColor(red: 0.5, green: 0x95 / 255 / 2, blue: 0)
        let cell = unsoftened.cells[unsoftened.columns * 45 + 80]
        #expect(cell.darkest.luminance <= blend.luminance, "#\(cell.darkest.hex)")
        #expect(LampPresentationBackdrop.contrast(of: black, over: [cell], scrim: black, opacity: 0) < 4.5)
    }

    /// A cell's corners reach two pixels past its edges, where a still drawn
    /// at another size blends its neighbours in: red and green stripes as
    /// wide as a cell, each read on its own at over 5.2:1 against black,
    /// blend at their edges to about 2.9:1 (Codex, round 9 on item 8).
    @Test func anUnsoftenedCellReachesPastItsEdges() throws {
        let url = try Self.picture(from: 1_600, 900) { context, _ in
            for x in stride(from: 0, to: 1_600, by: 20) {
                context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 10, height: 900))
                context.setFillColor(CGColor(srgbRed: 0, green: 0x95 / 255, blue: 0, alpha: 1))
                context.fill(CGRect(x: x + 10, y: 0, width: 10, height: 900))
            }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let unsoftened = try #require(LampPresentationBackdropSampler.backdrop(at: url, aspectRatio: .widescreen, softened: false))
        let black = LampPresentationColor(red: 0, green: 0, blue: 0)
        let cell = unsoftened.cells[unsoftened.columns * 45 + 80]
        #expect(LampPresentationBackdrop.contrast(of: black, over: [cell], scrim: black, opacity: 0) < 4.5, "#\(cell.darkest.hex)")
    }

    /// A range measured from a file of another size is not trusted: the
    /// words are judged against every grey, as with none (record 0072).
    @Test func aStaleRangeIsJudgedAgainstEveryGrey() throws {
        let url = try Self.darkLoop()
        defer { try? FileManager.default.removeItem(at: url) }
        let stale = LampPresentationVideoRange(low: 0, high: 0.2, bytes: Self.fileSize(url) + 1)
        let judged = try #require(Self.render(Self.loopSlide(stale), picture: url).frames.first)
        let none = try #require(Self.render(Self.loopSlide(nil), picture: url).frames.first)
        #expect(judged.cover > 0 && judged.cover == none.cover, "\(judged.cover) \(none.cover)")
    }

    /// A loop whose file isn't on this device plays nothing, and the canvas
    /// draws the still, presented or not; so the words are judged on the
    /// still, its range set aside with the file (record 0072, amended): over
    /// a dark still, the light ink with no cover, as with a range the file
    /// matches, not the cover every grey asks. The phone without deck
    /// 3583373A's video laid a cream plate at 0.68 under dark ink.
    @Test func aLoopWhoseFileIsntHereIsJudgedOnItsStill() throws {
        let url = try Self.darkLoop()
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-surface-gone-\(UUID().uuidString).mp4")
        let ranged = LampPresentationVideoRange(low: 0, high: 0.2, bytes: Self.fileSize(url))
        for range in [ranged, nil] as [LampPresentationVideoRange?] {
            let slide = Self.loopSlide(range)
            // Found where the library would keep it, with nothing there; or
            // not found at all.
            for movie in [missing, nil] as [URL?] {
                let locate: (LampPresentationBlock) -> URL? = { $0.assetPath == "Assets/loop.mp4" ? movie : url }
                for presenting in [false, true] {
                    let drawn = try Self.render(slide, picture: url, locate: locate, presenting: presenting)
                    let words = try #require(drawn.frames.first)
                    let said = "\(String(describing: range)) \(String(describing: movie)) \(presenting)"
                    #expect(words.text == Self.theme.foregroundColor && words.cover == 0, "\(words.text) \(words.cover) \(said)")
                    // The still is what is drawn behind the words.
                    let corner = drawn.pixels.color(40, 40)
                    #expect(abs(corner.red - 0x10 / 255) < 0.02 && abs(corner.blue - 0x10 / 255) < 0.02, "\(corner) \(said)")
                }
            }
        }
        // The file here again, of another size: every grey, as before.
        let stale = LampPresentationVideoRange(low: 0, high: 0.2, bytes: Self.fileSize(url) + 1)
        let judged = try #require(Self.render(Self.loopSlide(stale), picture: url).frames.first)
        #expect(judged.cover > 0, "\(judged.cover)")
    }

    /// `color` as Lamp's tint draws it in `theme`.
    private static func tinted(
        _ color: LampPresentationColor, _ tint: LampPresentationImageTint, theme: LampPresentationTheme
    ) throws -> LampPresentationColor {
        var pixels = [UInt8](repeating: 0, count: 16)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(
            data: &pixels, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try #require(context.makeImage())
        let drawn = try #require(LampPresentationTint.tinted(image, tint, theme: theme))
        var out = [UInt8](repeating: 0, count: 16)
        let reader = try #require(CGContext(
            data: &out, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        reader.draw(drawn, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        return .init(red: Double(out[0]) / 255, green: Double(out[1]) / 255, blue: Double(out[2]) / 255)
    }

    /// A tinted video's range is of its file untinted, and the tint moves a
    /// saturated colour from the grey it measured (Codex): pure red, a mid
    /// grey, desaturates near black in Parchment's duotone. So the words
    /// read over the frame as the tint draws it.
    @Test func aTintedVideosSaturatedFrameReads() throws {
        let theme = LampPresentationTheme.parchment
        let red = LampPresentationColor(red: 1, green: 0, blue: 0)
        let frame = try Self.tinted(red, .duotone, theme: theme)
        let light = try Self.tinted(.init(red: 1, green: 1, blue: 1), .duotone, theme: theme)
        var still = LampPresentationBackdrop.uniform(light)
        still.greyTint = try #require(.init(.duotone, theme: theme))
        let range = try #require(LampPresentationVideoRange.measured(darkest: red.luminance, lightest: red.luminance, bytes: 1).greys)
        let treatment = still.treatment(for: [CGRect(x: 0, y: 0, width: 1, height: 1)], theme: theme, tones: .range(range))
        let ink = try #require(LampPresentationColor(hex: treatment.text))
        let scrim = try #require(LampPresentationColor(hex: treatment.scrim))
        let contrast = LampPresentationColor.contrast(ink, frame.under(scrim, opacity: treatment.drawnOpacity))
        #expect(contrast >= LampPresentationBackdrop.targetContrast * (1 - Self.tolerance), "#\(frame.hex) at \(contrast)")
    }

    /// A clip streamed over a tinted picture plays untinted, so its words
    /// are set to read over every grey as drawn, white among them (Codex).
    @Test func aStreamedClipOverATintIsJudgedUntinted() throws {
        let url = try Self.darkLoop()
        defer { try? FileManager.default.removeItem(at: url) }
        var picture = LampPresentationBlock(
            id: "picture", kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background
        )
        picture.clip = .init(source: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        picture.tint = .duotone
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            picture, .init(id: "title", kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [.init(name: "f", x: 0.3, y: 0.3, width: 0.4, height: 0.3, size: 44)]))
        let report = try #require(Self.render(slide, picture: url).frames.first)
        let treatment = try #require(report.treatment)
        let ink = try #require(LampPresentationColor(hex: treatment.text))
        let scrim = try #require(LampPresentationColor(hex: treatment.scrim))
        let white = LampPresentationColor(red: 1, green: 1, blue: 1).under(scrim, opacity: report.cover)
        #expect(LampPresentationColor.contrast(ink, white) >= LampPresentationBackdrop.targetContrast, "\(report.cover)")
    }

    /// A video's greys are judged in its tint as Lamp's tint draws them.
    @Test func aVideosGreysAreTintedAsThePictureIs() throws {
        for tint in [LampPresentationImageTint.duotone, .muted] {
            let drawn = try #require(LampPresentationBackdrop.GreyTint(tint, theme: Self.theme))
            for grey in [0.0, 0.25, 0.5, 0.75, 1.0] {
                var pixels = [UInt8](repeating: 0, count: 16)
                let context = try #require(CGContext(
                    data: &pixels, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ))
                context.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
                let image = try #require(context.makeImage())
                let tinted = try #require(LampPresentationTint.tinted(image, tint, theme: Self.theme))
                var out = [UInt8](repeating: 0, count: 16)
                let reader = try #require(CGContext(
                    data: &out, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ))
                reader.draw(tinted, in: CGRect(x: 0, y: 0, width: 2, height: 2))
                let expected = drawn.drawn(grey)
                let got = LampPresentationColor(red: Double(out[0]) / 255, green: Double(out[1]) / 255, blue: Double(out[2]) / 255)
                #expect(
                    abs(got.red - expected.red) < 3 / 255 && abs(got.green - expected.green) < 3 / 255
                        && abs(got.blue - expected.blue) < 3 / 255,
                    "\(tint) \(grey): drawn #\(got.hex), judged #\(expected.hex)"
                )
            }
        }
    }

    /// A frame filling the slide's foot with `plate`, its words at its top
    /// over the white, and the credit of the picture behind under it.
    private static func creditSlide(plate: LampPresentationFrameBacking) -> LampPresentationSlide {
        LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "picture", kind: .image, assetPath: "Assets/p.png", altText: "P", placement: .background),
            .init(id: "title", kind: .title, text: "Grace", frame: "low"),
            .init(id: "credit", kind: .caption, text: "Photo: a test pattern of the agreement test"),
        ], composition: .init(frames: [
            .init(name: "low", x: 0.35, y: 0.62, width: 0.65, height: 0.38, size: 28, backing: plate),
        ]))
    }
}


#endif
