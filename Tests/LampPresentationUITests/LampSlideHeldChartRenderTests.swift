#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// A chart a composed slide's frame holds, drawn (record 0094): over a
/// picture behind the slide on a solid plate filling its frame, in the
/// theme's background unless the frame names another colour; on the plain
/// ground with no plate; in the frame's ink, its quieter text kept quiet
/// only where it reads. Checked as values: exact pixels on flat fills, and
/// the contrast the frame reports.
@MainActor
struct LampSlideHeldChartRenderTests {
    private static func png(_ name: String, width: Int, height: Int, red: Double, green: Double, blue: Double) -> URL {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-held-chart-\(name)-\(UUID().uuidString).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }

    /// Behind the slide: a colour no theme, plate or word draws.
    private static let magentaURL = png("magenta", width: 1_600, height: 900, red: 1, green: 0, blue: 1)

    private static let chartFrame = CGRect(x: 0.5, y: 0.1, width: 0.45, height: 0.6)

    private static func slide(
        behind: Bool, backing: LampPresentationFrameBacking? = nil, ground: String? = nil, caption: Bool = true
    ) -> LampPresentationSlide {
        var blocks: [LampPresentationBlock] = [
            .init(id: "t", kind: .title, text: "Love", frame: "words"),
            .init(id: "chart", kind: .chart, text: "Love by book", chart: .init(
                source: .init(strongs: "G26", translationID: "T"), by: .book,
                values: [.init(label: "John", value: 7), .init(label: "Romans", value: 9), .init(label: "Jude", value: 1)],
                sources: ["Counted in a test translation."]
            ), frame: "chart"),
        ]
        if caption { blocks.append(.init(id: "cap", kind: .caption, text: "Counted in the test translation")) }
        if behind {
            blocks.append(.init(id: "bg", kind: .image, assetPath: "Assets/bg.png", altText: "Magenta", placement: .background))
        }
        var slide = LampPresentationSlide(layout: .titleAndBody, blocks: blocks, composition: .init(frames: [
            .init(name: "words", x: 0.05, y: 0.1, width: 0.35, height: 0.4),
            .init(name: "chart", x: chartFrame.minX, y: chartFrame.minY, width: chartFrame.width,
                  height: chartFrame.height, backing: backing),
        ]))
        slide.backgroundColor = ground
        return slide
    }

    private struct Rendered {
        let width: Int
        let height: Int
        let bytes: [UInt8]
        var marks: [LampSlideMark] = []
        var frames: [LampPresentationFrameTreatment] = []
        var slideWide: LampPresentationBackdrop.Treatment?

        func color(_ x: Int, _ y: Int) -> LampPresentationColor {
            let offset = (y * width + x) * 4
            return .init(red: Double(bytes[offset]) / 255, green: Double(bytes[offset + 1]) / 255, blue: Double(bytes[offset + 2]) / 255)
        }

        /// The pixel at a fraction of the slide.
        func color(at point: CGPoint) -> LampPresentationColor {
            color(Int(point.x * Double(width)), Int(point.y * Double(height)))
        }

        /// How many pixels inside `rect`, a fraction of the slide, are
        /// `color` within a step of rounding.
        func count(_ color: LampPresentationColor, inside rect: CGRect) -> Int {
            var found = 0
            for y in Int(rect.minY * Double(height))..<Int(rect.maxY * Double(height)) {
                for x in Int(rect.minX * Double(width))..<Int(rect.maxX * Double(width)) where Self.near(self.color(x, y), color) {
                    found += 1
                }
            }
            return found
        }

        static func near(_ a: LampPresentationColor, _ b: LampPresentationColor, within steps: Double = 1.5) -> Bool {
            abs(a.red - b.red) * 255 <= steps && abs(a.green - b.green) * 255 <= steps && abs(a.blue - b.blue) * 255 <= steps
        }
    }

    private static let blackURL = png("black", width: 1_600, height: 900, red: 0, green: 0, blue: 0)
    private static let whiteURL = png("white", width: 1_600, height: 900, red: 1, green: 1, blue: 1)

    private func render(
        _ slide: LampPresentationSlide, theme: LampPresentationTheme = .lampDark, probing: Bool = false,
        picture: URL? = Self.magentaURL, fits: (([LampPresentationFrameFit]) -> Void)? = nil,
        assets: ((LampPresentationBlock) -> URL?)? = nil
    ) throws -> Rendered {
        let deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
        var frames: [LampPresentationFrameTreatment] = []
        var slideWide: LampPresentationBackdrop.Treatment?
        var marks: [LampSlideMark] = []
        let canvas = LampPresentationSlideCanvas(
            slide: slide, style: .init(deck: deck), assetURL: assets ?? { $0.id == "bg" ? picture : nil },
            reportsBackdrop: { slideWide = $0 }, reportsFrames: fits, reportsFrameTreatments: { frames = $0 }
        )
        let content = (probing ? canvas.probingMarks { marks = $0 } : canvas).frame(width: 1_600, height: 900)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Rendered(width: image.width, height: image.height, bytes: bytes, marks: marks, frames: frames, slideWide: slideWide)
    }

    private static func color(_ hex: String) throws -> LampPresentationColor {
        try #require(LampPresentationColor(hex: hex))
    }

    /// A point in the frame's padding, inside its bottom right corner: on
    /// the plate, clear of anything the chart draws.
    private static let inPadding = CGPoint(x: chartFrame.maxX - 12.0 / 1_600, y: chartFrame.maxY - 12.0 / 900)

    /// Over a magenta picture, the frame is a solid plate in the theme's
    /// background to its edge, and the picture is untouched outside it; the
    /// frame reports that plate, solid, and the contrast of its two
    /// colours; the slide's own treatment is not the chart's plate.
    @Test func overAPictureTheChartStandsOnASolidPlateInTheThemesBackground() throws {
        let rendered = try render(Self.slide(behind: true))
        let ground = try Self.color(LampPresentationTheme.lampDark.backgroundColor)
        #expect(Rendered.near(rendered.color(at: Self.inPadding), ground, within: 0.5), "#\(rendered.color(at: Self.inPadding).hex)")
        // At the frame's very corners, still the plate.
        let corner = CGPoint(x: Self.chartFrame.minX + 2.0 / 1_600, y: Self.chartFrame.minY + 2.0 / 900)
        #expect(Rendered.near(rendered.color(at: corner), ground, within: 0.5))
        // Just outside it, the picture.
        let outside = CGPoint(x: Self.chartFrame.maxX + 4.0 / 1_600, y: Self.chartFrame.midY)
        #expect(Rendered.near(rendered.color(at: outside), .init(red: 1, green: 0, blue: 1), within: 0.5))
        #expect(rendered.count(.init(red: 1, green: 0, blue: 1), inside: Self.chartFrame) == 0)

        let report = try #require(rendered.frames.first { $0.name == "chart" })
        #expect(report.form == .plate && report.cover == 1)
        #expect(report.scrim == LampPresentationTheme.lampDark.backgroundColor)
        #expect(report.askedColor == "background")
        let ink = try Self.color(report.text)
        #expect(abs(report.contrast - LampPresentationColor.contrast(ink, ground)) < 0.000_1, "\(report.contrast)")
        #expect(report.contrast >= LampPresentationBackdrop.targetContrast)
        // The words' frame stands for the slide, not the chart's plate.
        #expect(rendered.slideWide.map { $0.drawnOpacity < 1 } == true, "\(String(describing: rendered.slideWide?.drawnOpacity))")
    }

    /// A rounded plate never leaves picture under the chart (Codex, round 2
    /// on 0094, checked and not a defect): a backing's radius is drawn at
    /// most its padding, so the chart's room, inset by the padding, lies
    /// wholly on the plate and the corner's curve within the padding. Read
    /// probing, the chart hidden, at the four corners of its room; and with
    /// padding, the frame's own corner is cut, so the radius is drawn.
    @Test(arguments: [0.0, 6, 24])
    func aRoundedPlateLiesUnderTheWholeChart(padding: Double) throws {
        let rendered = try render(Self.slide(behind: true, backing: .init(padding: padding, radius: 48)), probing: true)
        let plate = try Self.color(LampPresentationTheme.lampDark.backgroundColor)
        let left = Int(Self.chartFrame.minX * 1_600 + padding), right = Int(Self.chartFrame.maxX * 1_600 - padding) - 1
        let top = Int(Self.chartFrame.minY * 900 + padding), bottom = Int(Self.chartFrame.maxY * 900 - padding) - 1
        for (x, y) in [(left, top), (right, top), (left, bottom), (right, bottom)] {
            #expect(Rendered.near(rendered.color(x, y), plate, within: 0.5), "\(padding) at \(x), \(y): #\(rendered.color(x, y).hex)")
        }
        if padding >= 24 {
            let corner = rendered.color(Int(Self.chartFrame.minX * 1_600), Int(Self.chartFrame.minY * 900))
            #expect(Rendered.near(corner, .init(red: 1, green: 0, blue: 1), within: 0.5), "#\(corner.hex)")
        }
    }

    /// The picture takes no part in the plate's colour or its ink (Codex,
    /// round 3 on 0094, reversing round 1's decline): a backing colour no
    /// ink of the theme reads on gives way to the theme's background, and
    /// an ink that doesn't read on the plate to Lamp's, whether the picture
    /// behind is black or white.
    @Test func thePictureTakesNoPartInThePlateOrItsInk() throws {
        let theme = LampPresentationTheme.lampDark
        func drawn(_ backing: LampPresentationFrameBacking, ink: String? = nil, over picture: URL) throws
            -> (report: LampPresentationFrameTreatment, padding: LampPresentationColor) {
            var slide = Self.slide(behind: true, backing: backing)
            slide.composition?.frames[1].ink = ink
            let rendered = try render(slide, theme: theme, picture: picture)
            return (try #require(rendered.frames.first { $0.name == "chart" }), rendered.color(at: Self.inPadding))
        }
        // Grey: neither of Lamp Dark's inks reaches 4.5:1 on it.
        let grey = LampPresentationColor(hex: "#777777")!
        for hex in [theme.foregroundColor, theme.backgroundColor] {
            #expect(LampPresentationColor.contrast(try Self.color(hex), grey) < 4.5)
        }
        let cases: [(LampPresentationFrameBacking, String?, String, String)] = [
            (.init(color: "#777777"), nil, theme.backgroundColor, theme.foregroundColor),
            (.init(), "background", theme.backgroundColor, theme.foregroundColor),
            (.init(color: "teal"), nil, theme.backgroundColor, theme.foregroundColor),
        ]
        for (backing, ink, plate, text) in cases {
            for picture in [Self.blackURL, Self.whiteURL] {
                let (report, padding) = try drawn(backing, ink: ink, over: picture)
                #expect(report.scrim == plate && report.text == text && report.cover == 1, "\(backing) \(String(describing: ink))")
                #expect(Rendered.near(padding, try Self.color(plate), within: 0.5), "#\(padding.hex)")
            }
        }
        // No treatment of the picture's at all (Codex, round 4 on 0094).
        #expect(try drawn(.init(color: "#777777"), over: Self.whiteURL).report.treatment == nil)
        let grey1 = try drawn(.init(color: "#777777"), over: Self.blackURL).report
        #expect(grey1.colorOverruled && !grey1.inkOverruled)
        let inked = try drawn(.init(), ink: "background", over: Self.whiteURL).report
        #expect(inked.inkOverruled && !inked.colorOverruled)
    }

    /// A file that isn't a picture, as a stage whose still can't be read.
    private static let unreadableURL: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-held-chart-unreadable-\(UUID().uuidString).png")
        try? Data("not a picture".utf8).write(to: url)
        return url
    }()

    /// The plan, not the file, says a chart stands on its plate (Codex, round
    /// 4 on 0094): over a picture that is read, one whose still can't be
    /// read, as the stage has it, and one with no file, as a remote has it,
    /// the plate and its ink are the same, and the frame's report has no
    /// treatment of the picture's.
    @Test func theChartStandsOnTheSamePlateWhateverOfThePictureIsRead() throws {
        for backing in [LampPresentationFrameBacking(), .init(color: "#777777"), .init(color: "#203A5C"), .init(color: "foreground"), .init(color: "teal")] {
            var seen: [(String?, String, String)] = []
            // Core's look for the frame: its ink, and its accent, which on a
            // light plate the theme's amber gives way for (Codex, round 4).
            let slide = Self.slide(behind: true, backing: backing)
            let stored = try #require(slide.composition?.frames[1])
            let core = try #require(slide.heldChartLook(in: stored, over: .lampDark))
            for picture in [Self.magentaURL, Self.unreadableURL, nil] {
                let rendered = try render(slide, picture: picture)
                let report = try #require(rendered.frames.first { $0.name == "chart" }, "\(backing) \(String(describing: picture))")
                #expect(report.treatment == nil && report.cover == 1 && report.form == .plate)
                #expect(report.scrim == core.plate && report.text == core.ink?.text && report.accent == core.ink?.accent,
                        "\(backing): \(report.accent) against \(String(describing: core.ink?.accent))")
                #expect(Rendered.near(rendered.color(at: Self.inPadding), try Self.color(report.scrim ?? ""), within: 0.5))
                seen.append((report.scrim, report.text, report.accent))
            }
            #expect(seen.allSatisfy { $0 == seen[0] }, "\(backing): \(seen)")
        }
    }

    // MARK: - The chart's room first (after Codex's seventh round)

    struct Division: Sendable, CustomStringConvertible {
        var inner: Double
        var least: Double
        var captions: [Double]
        var budget: Double
        var size: Double?
        var chart: Double
        var description: String { "\(inner) less \(least), captions \(captions)" }
    }

    /// A held chart's frame divided: the caption offered what a layout's
    /// room for a chart leaves, taking the largest of its sizes (40, 35,
    /// 30) that fits that, else its smallest, and the chart exactly what
    /// is left, none where the caption runs past the frame.
    static let divisions: [Division] = [
        .init(inner: 600, least: 450, captions: [120, 100, 80], budget: 150, size: 40, chart: 480),
        .init(inner: 600, least: 450, captions: [200, 170, 140], budget: 150, size: 30, chart: 460),
        .init(inner: 600, least: 450, captions: [300, 250, 200], budget: 150, size: 30, chart: 400),
        .init(inner: 400, least: 450, captions: [100, 90, 80], budget: 0, size: 30, chart: 320),
        .init(inner: 500, least: 300, captions: [240, 210, 190], budget: 200, size: 30, chart: 310),
        .init(inner: 500, least: 450, captions: [900, 800, 700], budget: 50, size: 30, chart: 0),
        .init(inner: 600, least: 450, captions: [], budget: 150, size: nil, chart: 600),
    ]

    @Test(arguments: divisions)
    func aHeldChartsFrameIsDividedChartFirst(_ d: Division) {
        let captions = zip([40.0, 35, 30], d.captions).map { (size: $0, height: $1) }
        let divided = LampHeldChartLayout.divided(inner: d.inner, least: d.least, captions: captions)
        #expect(divided.budget == d.budget && divided.size == d.size && divided.chart == d.chart, "\(d): \(divided)")
        #expect(LampHeldChartLayout.captionBudget(inner: CGFloat(d.inner) * 2, unit: 2, least: d.least) == CGFloat(d.budget) * 2)
    }

    /// The caption's room, the room above it included, and the chart's,
    /// as a probing draw marks them.
    private func divided(_ slide: LampPresentationSlide) throws
        -> (fit: LampPresentationFrameFit, chart: CGRect?, caption: CGRect?) {
        var found: [LampPresentationFrameFit] = []
        let rendered = try render(slide, probing: true, fits: { found = $0 })
        let fit = try #require(found.first { $0.name == "chart" }, "\(found)")
        let chart = rendered.marks.first { $0.blockID == "chart" && $0.kind == .quiet }?.rect
        let caption = LampPresentationSlideCanvas.union(
            rendered.marks.filter { $0.blockID == "cap" && $0.kind == .words }.map(\.rect)
        )
        return (fit, chart, caption)
    }

    /// A caption leaving the chart less than its heading, its least room
    /// and its sources once took the frame's room past its foot, cut there,
    /// the chart keeping its own (Codex, round 7 on 0094). Now, at each
    /// anchor, the caption is drawn whole inside the frame and the chart
    /// takes the frame's room less the caption's.
    @Test(arguments: ["top", "middle", "bottom"])
    func aCaptionIsDrawnWholeInsideItsFrameBesideAChart(anchor: String) throws {
        var slide = Self.slide(behind: false)
        slide.composition?.frames[1].anchor = anchor
        slide.blocks[2].text = String(repeating: "Counted in the test translation, every occurrence of the word. ", count: 12)
        // The caption at its smallest, measured in a frame lower than a
        // chart's least room, then a frame 20 units taller than it.
        slide.composition?.frames[1].height = 0.4
        let caption = try #require(try divided(slide).fit.captionHeight)
        let height = caption + 20
        slide.composition?.frames[1].height = height / 900
        let (fit, chart, drawn) = try divided(slide)
        let top = Self.chartFrame.minY * 900
        #expect(abs((fit.captionHeight ?? 0) - caption) < 0.5, "\(fit)")
        let chartRect = try #require(chart, "no chart mark")
        let captionRect = try #require(drawn, "no caption mark")
        #expect(abs(chartRect.minY - top) < 1 && abs(chartRect.height - 20) < 1, "chart at \(chartRect)")
        #expect(abs(captionRect.minY - 16 - chartRect.maxY) < 1, "caption at \(captionRect), chart at \(chartRect)")
        #expect(abs(captionRect.height + 16 - caption) < 1.5 && captionRect.maxY <= top + height + 0.5, "caption at \(captionRect)")
        // Lower than a layout's room for a chart, the frame is too small,
        // whatever its caption; drawn whole, it doesn't overflow.
        #expect(fit.chartRoom == .frameTooSmall && !fit.overflows, "\(fit)")
    }

    /// What the fit says is what is drawn, over no caption, one line, a
    /// caption that steps down to fit, one that doesn't fit beside the
    /// chart's room at its smallest, and one longer than the frame: the
    /// caption's measured height at the size reported is the one drawn, and
    /// the chart's room the one it is drawn in, short of a layout's where
    /// that is under 574 of the slide's 900 rows (Codex, rounds 5 to 8 on
    /// 0094). In a frame 0.85 of the slide high, room enough for a chart.
    @Test(arguments: [-1, 0, 1, 3, 20, 80])
    func theFitSaysWhatIsDrawnBesideAChart(repeats: Int) throws {
        var slide = Self.slide(behind: false, caption: repeats >= 0)
        slide.composition?.frames[1].height = 0.85
        if repeats >= 0 {
            slide.blocks[2].text = repeats == 0
                ? "Counted" : String(repeating: "Counted in the test translation, every occurrence of the word. ", count: repeats)
        }
        let inner = 0.85 * 900
        let least = LampPresentationFrame.leastChartSize.height * 900
        let (fit, chart, caption) = try divided(slide)
        let drawn = try #require(fit.chartHeight, "\(fit)")
        guard let measured = fit.captionHeight else {
            #expect(repeats < 0 && abs(drawn - inner) < 0.5 && fit.chartRoom == .enough && !fit.overflows, "\(fit)")
            #expect(abs((chart?.height ?? 0) - inner) < 1)
            return
        }
        #expect(abs(drawn - max(inner - measured, 0)) < 0.5, "\(fit)")
        #expect(fit.chartRoom == (drawn + 0.5 < least ? .captionTakesIt : .enough), "\(fit)")
        #expect(fit.overflows == (measured > inner + 0.5), "\(fit)")
        if drawn > 1 {
            let chartRect = try #require(chart)
            let captionRect = try #require(caption)
            #expect(abs(chartRect.height - drawn) < 1, "chart at \(chartRect)")
            #expect(abs(captionRect.height + 16 - measured) < 1.5, "caption at \(captionRect)")
        }
        switch repeats {
        case 0, 1: #expect(fit.chartRoom == .enough)
        case 20: #expect(fit.chartRoom == .captionTakesIt && !fit.overflows)
        case 80: #expect(fit.overflows && drawn == 0)
        default: break
        }
    }

    /// The least room a held chart's caption takes, as Studio asks it
    /// (`LampHeldChartCaption`), is the room the canvas draws a one-line
    /// caption at its smallest in, rounded up to under a unit and a half
    /// more; so a frame of a layout's room past it leaves the chart enough,
    /// and two units lower, too little, as the fit report says (Codex,
    /// round 3 on the composition plan's item 8, step 4).
    @Test func aHeldChartsLeastCaptionIsWhatTheCanvasDraws() throws {
        var slide = Self.slide(behind: false)
        slide.blocks[2].text = "Counted"
        let theme = slide.drawnTheme(over: .lampDark)
        func held() throws -> (LampPresentationComposedPlan.Placed, LampPresentationBlock) {
            let plan = try #require(slide.composedPlan)
            return (try #require(plan.frames.first { $0.id == "chart" }), try #require(plan.pictureCaption))
        }
        // Drawn at its smallest in a frame lower than a chart's least room.
        slide.composition?.frames[1].height = 0.4
        let (placed, caption) = try held()
        let least = LampHeldChartCaption.leastHeight(of: caption, in: placed, theme: theme)
        let measured = try #require(try divided(slide).fit.captionHeight)
        #expect(measured <= least + 0.01 && least - measured < 1.5, "least \(least), drawn \(measured)")
        #expect(LampHeldChartCaption.smallestSize == 14)
        // One line whatever its breaks (Codex, round 4 on item 8's step 4):
        // a caption written over lines asks what the same words on one do.
        for broken in ["Counted\nin the test\ntranslation", "Counted\r\nagain", "Counted\u{2028}there"] {
            var lines = caption
            lines.text = broken
            var one = caption
            one.text = broken.components(separatedBy: .newlines).joined(separator: " ")
            #expect(LampHeldChartCaption.leastHeight(of: lines, in: placed, theme: theme)
                == LampHeldChartCaption.leastHeight(of: one, in: placed, theme: theme), "\(broken.debugDescription)")
        }
        var twoLines = caption
        twoLines.text = "Counted\nin the test translation"
        #expect(LampHeldChartCaption.leastHeight(of: twoLines, in: placed, theme: theme) < least + 2, "one line, not two")
        let room = LampPresentationFrame.leastChartSize.height * 900
        for (extra, expected) in [(0.0, LampPresentationFrameFit.ChartRoom.enough), (-2, .captionTakesIt)] {
            slide.composition?.frames[1].height = (room + least + extra) / 900
            #expect(try divided(slide).fit.chartRoom == expected, "\(extra)")
            let (at, _) = try held()
            #expect(LampHeldChartCaption.leavesTheChartItsRoom(at, caption: caption, theme: theme, aspectRatio: .widescreen)
                == (expected == .enough), "\(extra)")
        }
    }

    /// A frame holding a chart and no caption has its room said by its size
    /// alone: at a layout's room, enough; narrower or lower, too small. And
    /// a frame too narrow is the frame's doing, whatever its caption.
    @Test func aChartsRoomIsSaidByItsFramesSizeAlone() throws {
        func room(width: Double, height: Double, caption: Bool) throws -> LampPresentationFrameFit.ChartRoom {
            var slide = Self.slide(behind: false, caption: caption)
            slide.composition?.frames[1].width = width
            slide.composition?.frames[1].height = height
            if caption { slide.blocks[2].text = "Counted" }
            var found: [LampPresentationFrameFit] = []
            _ = try render(slide, fits: { found = $0 })
            return try #require(found.first { $0.name == "chart" }, "\(found)").chartRoom
        }
        #expect(try room(width: 0.36, height: 574.0 / 900, caption: false) == .enough)
        #expect(try room(width: 0.35, height: 574.0 / 900, caption: false) == .frameTooSmall)
        #expect(try room(width: 0.36, height: 573.0 / 900, caption: false) == .frameTooSmall)
        // At the old least, half the slide, too small now (Codex, round 8).
        #expect(try room(width: 0.45, height: 0.6, caption: false) == .frameTooSmall)
        #expect(try room(width: 0.2, height: 0.85, caption: true) == .frameTooSmall)
    }

    // MARK: - The plate holds the rule (after Codex's fifth to seventh rounds)

    /// Over every weight, padding, radius and edge, in both directions, in
    /// a frame of a layout's room and a small one, the rule's ring beside
    /// words anywhere inside the frame's padding lies wholly on the plate a
    /// held chart stands on, its rounded corners kept.
    @Test func aChartsPlateHoldsItsRulesRing() {
        var missed: [String] = []
        for (across, down) in [(720.0, 540.0), (300, 200)] {
            for edge in LampPresentationFrameRule.Edge.allCases {
                for weight in [1.0, 2, 6, 8, 12, 16] {
                    for padding in [0.0, 8, 24, 33, 38, 48, 64] {
                        for radius in [0.0, 6, 12, 24, 31, 48] {
                            let rule = LampPresentationFrameRule(edge: edge.rawValue, weight: weight)
                            let frame = LampPresentationFrame(
                                name: "f", x: 0, y: 0, width: across / 1_600, height: down / 900,
                                backing: .init(padding: padding, radius: radius), rule: rule
                            ).standingAChart
                            let plate = CGRect(x: 100, y: 100, width: across, height: down)
                            let inset = CGFloat(frame.wordsInset(onGrid: 1_600))
                            let inner = plate.insetBy(dx: inset, dy: inset)
                            let cover = LampPresentationSlideCanvas.Cover(
                                rect: plate, strength: 1, color: .black, colorHex: "#000000",
                                radius: LampPresentationSlideCanvas.radius(of: frame.backing, unit: 1),
                                soft: false, blurs: false, isShown: true, clip: plate
                            )
                            let words: [CGRect] = [
                                inner,
                                CGRect(x: inner.minX, y: inner.minY, width: 40, height: 20),
                                CGRect(x: inner.maxX - 40, y: inner.minY, width: 40, height: 20),
                                CGRect(x: inner.minX, y: inner.maxY - 20, width: 40, height: 20),
                                CGRect(x: inner.maxX - 40, y: inner.maxY - 20, width: 40, height: 20),
                                CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: 20),
                                CGRect(x: inner.minX, y: inner.maxY - 20, width: inner.width, height: 20),
                                CGRect(x: inner.minX, y: inner.minY, width: 30, height: inner.height),
                                CGRect(x: inner.maxX - 30, y: inner.minY, width: 30, height: inner.height),
                            ]
                            for rightToLeft in [false, true] {
                                for (index, rect) in words.enumerated() {
                                    let ring = LampPresentationSlideCanvas.ruleRects(rule, around: rect, rightToLeft: rightToLeft, unit: 1).ring
                                    if !cover.holds(ring) {
                                        missed.append("\(Int(across)) \(edge) \(weight) \(padding) \(radius) \(rightToLeft) \(index)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(missed.isEmpty, "\(missed.count) rings off the plate: \(missed.prefix(12))")
    }

    /// A rule beside a held chart's caption is judged on its plate alone,
    /// so on a light plate it is drawn in the one colour over a black
    /// photo, with no file, and with a video playing and no poster; and in
    /// a frame too small for its plate to hold it, it isn't drawn (Codex,
    /// round 7 on 0094).
    @Test func aChartsRuleStandsOnItsPlateWhateverOfThePictureIsRead() throws {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-held-chart-loop-\(UUID().uuidString).mp4")
        try Data("not a movie, but a file".utf8).write(to: movie)
        var slide = Self.slide(behind: true, backing: .init(color: "#EFEFEF"))
        slide.composition?.frames[1].rule = .init(edge: "leading")
        var video = slide
        video.blocks[3].video = "Assets/loop.mp4"
        let cases: [(LampPresentationSlide, (LampPresentationBlock) -> URL?)] = [
            (slide, { $0.id == "bg" ? Self.blackURL : nil }),
            (slide, { _ in nil }),
            (video, { $0.assetPath == "Assets/loop.mp4" ? movie : nil }),
        ]
        var inks: [String] = []
        for (index, (drawn, assets)) in cases.enumerated() {
            let probed = try render(drawn, probing: true, assets: assets)
            let rule = try #require(probed.marks.first { $0.kind == .rule && $0.frame == "chart" }, "\(index)")
            #expect(rule.surfaces.count == 1 && rule.surfaces[0].ground == "#EFEFEF" && rule.surfaces[0].regions.isEmpty,
                    "\(index): \(rule.surfaces)")
            let rendered = try render(drawn, assets: assets)
            let pixel = rendered.color(Int(rule.rect.midX), Int(rule.rect.midY))
            #expect(Rendered.near(pixel, try Self.color(rule.ink), within: 1.5), "\(index): #\(pixel.hex) against \(rule.ink)")
            inks.append(rule.ink)
        }
        #expect(Set(inks).count == 1, "\(inks)")
        // Under about 100 units across, the padding can't hold the reach.
        var small = slide
        small.composition?.frames[1].width = 0.045
        #expect(small.composedPlan?.heldPicture?.id == "chart")
        let probed = try render(small, probing: true, assets: cases[0].1)
        #expect(!probed.marks.contains { $0.kind == .rule && $0.frame == "chart" }, "\(probed.marks.map(\.key))")
    }

    /// A held chart's frame so small its padding leaves a unit of room,
    /// where the chart has none and its caption starts below the cut, still
    /// stands on its plate over the picture, laid from the frame's place
    /// (Codex, round 8 on 0094): the theme's background inside the frame,
    /// reported as a solid plate, not the picture.
    @Test func aHeldChartsPlateIsLaidWhereAllItsInkIsCut() throws {
        var slide = Self.slide(behind: true)
        slide.composition?.frames[1].width = 64.0 / 1_600
        slide.composition?.frames[1].height = 49.0 / 900
        #expect(slide.composedPlan?.heldPicture?.id == "chart")
        let rendered = try render(slide)
        let ground = try Self.color(LampPresentationTheme.lampDark.backgroundColor)
        let inside = rendered.color(Int(Self.chartFrame.minX * 1_600) + 32, Int(Self.chartFrame.minY * 900) + 24)
        #expect(Rendered.near(inside, ground, within: 0.5), "#\(inside.hex)")
        let report = try #require(rendered.frames.first { $0.name == "chart" }, "\(rendered.frames.map(\.name))")
        #expect(report.form == .plate && report.cover == 1 && report.scrim == LampPresentationTheme.lampDark.backgroundColor)
    }

    /// A bar chart shares its height between its rows, its key and its
    /// ranking note with nothing left over, in a frame and on a layout
    /// alike, one view drawing both (Codex, round 6 on 0094: the note was
    /// laid after rows sized for the whole height, and ran past it).
    @Test(arguments: [(400.0, 12, true, true), (400, 12, false, true), (400, 3, true, true), (120, 30, true, false)])
    func aBarChartsRowsKeyAndNoteFitItsHeight(height: Double, rows: Int, key: Bool, note: Bool) {
        let budget = LampPresentationChartView.barsBudget(
            height: CGFloat(height), rows: rows, detailed: false, key: key, note: note, unit: 1
        )
        #expect(CGFloat(rows) * budget.row + budget.key + budget.note <= CGFloat(height) + 0.001, "\(budget)")
        #expect(budget.note == (note ? 36 : 0) && budget.key == (key ? 44 : 0))
        #expect(budget.row <= 64)
    }

    /// A held chart is cut at the room its caption leaves, so what it can't
    /// fit never runs into the caption (Codex, round 6 on 0094): a card's
    /// headword, taller than that room, leaves the gap above the caption
    /// the slide's ground.
    @Test func aHeldChartIsCutAtTheRoomItsCaptionLeaves() throws {
        var slide = Self.slide(behind: false)
        slide.blocks[1].chart = .init(
            source: .init(strongs: "G26", translationID: "T"), by: .book, style: .card,
            values: [.init(label: "John", value: 7), .init(label: "Romans", value: 9)]
        )
        slide.blocks[2].text = "Counted"
        slide.composition?.frames[1].height = 0.15
        // The chart's own room, as its mark gives it: the gap under it,
        // above the caption, is the caption's room standing off it.
        let probed = try render(slide, probing: true)
        let chart = try #require(probed.marks.first { $0.blockID == "chart" && $0.kind == .quiet }, "\(probed.marks.map(\.key))")
        let rendered = try render(slide)
        let ground = try Self.color(LampPresentationTheme.lampDark.backgroundColor)
        let xs = Int(Self.chartFrame.minX * 1_600)..<Int(Self.chartFrame.maxX * 1_600)
        let band = Int(chart.rect.maxY) + 2..<Int(chart.rect.maxY) + 14
        let inked = band.flatMap { y in xs.filter { !Rendered.near(rendered.color($0, y), ground, within: 1.5) }.map { ($0, y) } }
        #expect(inked.isEmpty, "\(inked.count) inked pixels in the gap under the chart's room at \(chart.rect.maxY)")
    }

    /// A backing colour given as something that isn't a name, a number, is
    /// overruled and reported unread as a name Lamp doesn't know is; one
    /// left out is not (Codex, round 6 on 0094).
    @Test func aBackingColourThatIsntANameIsReportedUnread() throws {
        func report(_ backingJSON: String) throws -> LampPresentationFrameTreatment {
            let backing = try JSONDecoder().decode(LampPresentationFrameBacking.self, from: Data(backingJSON.utf8))
            let rendered = try render(Self.slide(behind: true, backing: backing))
            return try #require(rendered.frames.first { $0.name == "chart" })
        }
        let rejected = try report(#"{"color": 42}"#)
        #expect(rejected.colorOverruled && rejected.colorUnread && !rejected.usedPreferred, "\(rejected)")
        let omitted = try report(#"{"padding": 24}"#)
        #expect(!omitted.colorOverruled && !omitted.colorUnread, "\(omitted)")
    }

    /// A backing colour Lamp can't read is said in the report to be
    /// overruled and unread, so its asks aren't called used, and its
    /// verdicts leave the name to the validator, which says it isn't a
    /// colour Lamp knows (Codex, round 5 on 0094).
    @Test func anUnreadPlateColourIsReportedOverruled() throws {
        let rendered = try render(Self.slide(behind: true, backing: .init(color: "teal")))
        let report = try #require(rendered.frames.first { $0.name == "chart" })
        #expect(report.askedColor == "teal" && report.colorOverruled && report.colorUnread && !report.usedPreferred)
        #expect(!report.verdicts.contains { if case .backingReplaced = $0 { true } else { false } }, "\(report.verdicts)")
        let said = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [Self.slide(behind: true, backing: .init(color: "teal"))]))
        #expect(said.contains { $0.path.hasSuffix(".backing.color") && $0.message.contains("not a colour Lamp knows") })
        #expect(!said.contains { $0.message.contains("so the chart it holds stands on") })
    }

    /// A colour the frame's backing names is the plate's, and its padding
    /// is the plate's padding.
    @Test func aColourTheFrameNamesIsThePlates() throws {
        let rendered = try render(Self.slide(behind: true, backing: .init(padding: 40, color: "#203A5C")))
        #expect(Rendered.near(rendered.color(at: Self.inPadding), try Self.color("#203A5C"), within: 0.5))
        let report = try #require(rendered.frames.first { $0.name == "chart" })
        #expect(report.scrim == "#203A5C" && report.cover == 1 && !report.colorOverruled)
    }

    /// On the slide's plain ground there is no plate: inside the frame is
    /// the slide's own ground, not the theme's background.
    @Test func onThePlainGroundTheChartStandsOnTheSlidesGround() throws {
        let rendered = try render(Self.slide(behind: false, ground: "#2B3A2E"))
        let ground = try Self.color("#2B3A2E")
        #expect(Rendered.near(rendered.color(at: Self.inPadding), ground, within: 0.5), "#\(rendered.color(at: Self.inPadding).hex)")
        let report = try #require(rendered.frames.first { $0.name == "chart" })
        #expect(report.scrim == nil && report.cover == 0)
    }

    /// The chart is drawn in its frame's ink: on a plate in the theme's
    /// light colour, the frame's ink is the dark one, so a bar, drawn in
    /// the ink at 62%, is that dark over the light plate, where the
    /// slide's own light ink would leave it light. With no caption, so
    /// the chart alone gives its frame its look.
    @Test func theChartIsDrawnInItsFramesInk() throws {
        let theme = LampPresentationTheme.lampDark
        let rendered = try render(Self.slide(behind: true, backing: .init(color: "foreground"), caption: false), theme: theme)
        let report = try #require(rendered.frames.first { $0.name == "chart" })
        #expect(report.text == theme.backgroundColor && report.scrim == theme.foregroundColor)
        let plate = try Self.color(theme.foregroundColor)
        let bar = plate.under(try Self.color(report.text), opacity: 0.62)
        #expect(rendered.count(bar, inside: Self.chartFrame) > 2_000, "#\(bar.hex)")
    }

    /// The quieter text keeps its share of the ink only where that reads
    /// at 3:1: in a theme whose ink at 65% falls under it on its ground,
    /// the mark is in the full ink and the frame's ink says so; Lamp's own
    /// themes keep it quiet, on their ground and on a plate.
    @Test func quietTextStaysQuietOnlyWhereItReads() throws {
        let grey = LampPresentationTheme(id: "grey", backgroundColor: "#000000", foregroundColor: "#808080", accentColor: "#B0B0B0")
        #expect(LampPresentationColor.contrast(try Self.color("#808080"), try Self.color("#000000")) >= 4.5)
        let short = try render(Self.slide(behind: false), theme: grey, probing: true)
        let mark = try #require(short.marks.first { $0.kind == .quiet && $0.frame == "chart" }, "\(short.marks.map(\.key))")
        #expect(mark.ink == "#808080" && mark.contrast >= 3, "\(mark.ink) \(mark.contrast)")
        let quietGrey = try Self.color("#000000").under(try Self.color("#808080"), opacity: LampPresentationChartView.quietest)
        #expect(LampPresentationColor.contrast(quietGrey, try Self.color("#000000")) < 3)

        // Judged on the empty chart's panel, tinted toward the ink, which is
        // darker under light quiet ink than the ground (Codex, round 1 on
        // 0094): on mid-grey, light quiet ink reads at 3:1 on the ground and
        // not on the panel, so it is drawn in the full ink.
        let pale = LampPresentationTheme(id: "pale", backgroundColor: "#707070", foregroundColor: "#FAFAFA", accentColor: "#FFFFFF")
        let ground = try Self.color("#707070"), light = try Self.color("#FAFAFA")
        #expect(LampPresentationColor.contrast(ground.under(light, opacity: LampPresentationChartView.quietest), ground) >= 3)
        let panel = ground.under(light, opacity: LampPresentationChartView.placeholderTint)
        #expect(LampPresentationColor.contrast(panel.under(light, opacity: LampPresentationChartView.quietest), panel) < 3)
        let onPanel = try render(Self.slide(behind: false), theme: pale, probing: true)
        let paleMark = try #require(onPanel.marks.first { $0.kind == .quiet && $0.frame == "chart" })
        #expect(paleMark.ink == "#FAFAFA", "\(paleMark.ink) \(paleMark.contrast)")

        for theme in LampPresentationTheme.builtIn {
            for behind in [false, true] {
                let kept = try render(Self.slide(behind: behind), theme: theme, probing: true)
                let quiet = try #require(kept.marks.first { $0.kind == .quiet && $0.frame == "chart" }, "\(theme.id)")
                let ink = try #require(kept.frames.first { $0.name == "chart" }?.text)
                #expect(quiet.ink != ink && quiet.contrast >= 3, "\(theme.id) \(behind): \(quiet.ink) at \(quiet.contrast)")
                print("QUIET \(theme.id) \(behind ? "plate" : "ground") \(quiet.ink) \(String(format: "%.2f", quiet.contrast))")
            }
        }
    }

    /// The brightest channel of the chart's lowest line of text, its
    /// sources, drawn quiet: the lowest band of rows in the chart's frame
    /// with any ink on the ground `ground`.
    private static func brightestOfLowestLine(_ rendered: Rendered, ground: LampPresentationColor) -> Double? {
        let xs = Int(chartFrame.minX * 1_600)..<Int(chartFrame.maxX * 1_600)
        func inked(_ y: Int) -> Bool { xs.contains { !Rendered.near(rendered.color($0, y), ground, within: 6) } }
        guard let bottom = (Int(chartFrame.minY * 900)..<Int(chartFrame.maxY * 900)).reversed().first(where: inked)
        else { return nil }
        var top = bottom
        while top > 0, inked(top - 1) { top -= 1 }
        return (top...bottom).flatMap { y in xs.map { rendered.color($0, y) } }
            .map { max($0.red, $0.green, $0.blue) }.max()
    }

    /// The quiet judgement is drawn: the sources line under the chart is
    /// at most the quiet share of the ink where that reads, and reaches the
    /// full ink where it doesn't.
    @Test func quietTextIsDrawnAsJudged() throws {
        let grey = LampPresentationTheme(id: "grey", backgroundColor: "#000000", foregroundColor: "#808080", accentColor: "#B0B0B0")
        let full = try render(Self.slide(behind: false, caption: false), theme: grey)
        let fullest = try #require(Self.brightestOfLowestLine(full, ground: try Self.color("#000000")))
        // The quiet share would be 0x53 at most; the full ink reaches 0x80.
        #expect(fullest > 0x70 / 255.0 && fullest <= 0x81 / 255.0, "\(fullest * 255)")

        let dark = LampPresentationTheme.lampDark
        let quiet = try render(Self.slide(behind: false, caption: false), theme: dark)
        let quietest = try #require(Self.brightestOfLowestLine(quiet, ground: try Self.color(dark.backgroundColor)))
        let composite = try Self.color(dark.backgroundColor).under(try Self.color(dark.foregroundColor), opacity: LampPresentationChartView.quietest)
        #expect(quietest <= max(composite.red, composite.green, composite.blue) + 2 / 255.0, "\(quietest * 255)")
    }

    /// The chart view draws its quieter text at its share only where told
    /// it may.
    @Test func theChartViewQuietensOnlyWhereTold() {
        let block = LampPresentationBlock(kind: .chart)
        let quiet = LampPresentationChartView(block: block, unit: 1, foreground: .white, accent: .orange)
        let full = LampPresentationChartView(block: block, unit: 1, foreground: .white, accent: .orange, quietens: false)
        #expect(quiet.quiet(0.7) == Color.white.opacity(0.7))
        #expect(full.quiet(0.7) == Color.white && full.quiet(LampPresentationChartView.quietest) == Color.white)
    }
}

#endif
