#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// A composed slide drawn (record 0058): its words where its frames are, at
/// both ratios, stepped down to fit rather than spilling out, and the same
/// after a duplicate renews every block's id.
@MainActor
struct LampSlideCompositionRenderTests {
    private func render(
        _ slide: LampPresentationSlide, aspectRatio: LampPresentationAspectRatio = .widescreen
    ) throws -> (image: CGImage, pixels: [UInt8]) {
        var deck = LampPresentationDeck(title: "D", slides: [slide])
        deck.aspectRatio = aspectRatio
        let width = aspectRatio == .widescreen ? 1_600.0 : 1_200.0
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(slide: slide, deck: deck).frame(width: width, height: 900)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bytesPerRow = image.width * 4
        var pixels = [UInt8](repeating: 0, count: image.height * bytesPerRow)
        let context = try #require(CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (image, pixels)
    }

    /// How many pixels inside, and outside, `rect` (fractions of the slide)
    /// differ from the deck's ground, #111827.
    private func ink(
        _ rendered: (image: CGImage, pixels: [UInt8]), inside rect: CGRect
    ) -> (inside: Int, outside: Int) {
        let image = rendered.image
        var inside = 0
        var outside = 0
        for y in stride(from: 0, to: image.height, by: 2) {
            for x in stride(from: 0, to: image.width, by: 2) {
                let offset = (y * image.width + x) * 4
                let distance = abs(Int(rendered.pixels[offset]) - 0x11)
                    + abs(Int(rendered.pixels[offset + 1]) - 0x18)
                    + abs(Int(rendered.pixels[offset + 2]) - 0x27)
                guard distance > 30 else { continue }
                let point = CGPoint(x: Double(x) / Double(image.width), y: Double(y) / Double(image.height))
                if rect.contains(point) { inside += 1 } else { outside += 1 }
            }
        }
        return (inside, outside)
    }

    private static let corner = CGRect(x: 0.55, y: 0.55, width: 0.4, height: 0.4)

    private static func cornered(_ blocks: [LampPresentationBlock], size: Double? = nil) -> LampPresentationSlide {
        LampPresentationSlide(layout: .titleAndBody, blocks: blocks, composition: .init(frames: [
            .init(name: "corner", x: corner.minX, y: corner.minY, width: corner.width, height: corner.height, size: size),
        ]))
    }

    @Test(arguments: [LampPresentationAspectRatio.widescreen, .standard])
    func theWordsAreDrawnInTheirFrame(aspectRatio: LampPresentationAspectRatio) throws {
        let slide = Self.cornered([
            .init(kind: .title, text: "Grace"),
            .init(kind: .body, text: "Saved through faith, and that not of yourselves."),
        ])
        let drawn = ink(try render(slide, aspectRatio: aspectRatio), inside: Self.corner)
        #expect(drawn.inside > 200)
        #expect(drawn.outside == 0)

        // Plain, the layout sets its heading at the top left.
        var plain = slide
        plain.composition = nil
        let layout = ink(try render(plain, aspectRatio: aspectRatio), inside: Self.corner)
        #expect(layout.outside > 200)
    }

    /// A frame's x is from the slide's left in a right-to-left setting too,
    /// where it was placed against the picture.
    @Test func aFrameStaysWhereItWasPlacedRightToLeft() throws {
        let slide = Self.cornered([.init(kind: .title, text: "Grace")])
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(slide: slide, deck: deck)
                .frame(width: 1_600, height: 900)
                .environment(\.layoutDirection, .rightToLeft)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bytesPerRow = image.width * 4
        var pixels = [UInt8](repeating: 0, count: image.height * bytesPerRow)
        let context = try #require(CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let drawn = ink((image, pixels), inside: Self.corner)
        #expect(drawn.inside > 100 && drawn.outside == 0)
    }

    /// Inside a frame placed from the left, words keep the reading
    /// direction around the slide: leading is the right, right to left.
    @Test func wordsInAFrameKeepTheReadingDirection() throws {
        let frame = CGRect(x: 0.05, y: 0.3, width: 0.9, height: 0.3)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .title, text: "Grace")], composition: .init(frames: [
            .init(name: "wide", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 40),
        ]))
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        func drawn(_ direction: LayoutDirection) throws -> (inside: Int, outside: Int) {
            let renderer = ImageRenderer(
                content: LampPresentationSlideCanvas(slide: slide, deck: deck)
                    .frame(width: 1_600, height: 900)
                    .environment(\.layoutDirection, direction)
            )
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            let bytesPerRow = image.width * 4
            var pixels = [UInt8](repeating: 0, count: image.height * bytesPerRow)
            let context = try #require(CGContext(
                data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return ink((image, pixels), inside: CGRect(x: 0.5, y: frame.minY, width: 0.45, height: frame.height))
        }
        let rightToLeft = try drawn(.rightToLeft)
        #expect(rightToLeft.inside > 100 && rightToLeft.outside == 0)
        let leftToRight = try drawn(.leftToRight)
        #expect(leftToRight.inside == 0 && leftToRight.outside > 100)
    }

    /// A frame is fitted across as well as down: a list whose marker and
    /// word are wider than the frame at its own size is set smaller, and a
    /// word too wide for it even at the smallest is said to overrun it.
    @Test func aFrameFitsItsWidestWordAcross() throws {
        let list = LampPresentationComposedPlan.Placed(
            frame: .init(name: "list", x: 0, y: 0, width: 0.1, height: 0.56, size: 160),
            blocks: [.init(kind: .body, text: "Go", listStyle: .ordered)]
        )
        let theme = LampPresentationTheme.lampDark
        let sizes = LampPresentationSlideCanvas.sizes(for: list, across: 160, theme: theme)
        #expect(sizes.first.map { $0 < 160 } == true)
        #expect(sizes.allSatisfy { LampPresentationSlideCanvas.widestWord(of: list, at: $0, theme: theme) <= 160 })
        // Measured, not guessed: a short word fits a frame a little wider
        // than it at the smallest size, which a half-em a letter did not.
        let still = LampPresentationComposedPlan.Placed(
            frame: .init(name: "still", x: 0, y: 0, width: 0.03, height: 0.5),
            blocks: [.init(kind: .body, text: "still")]
        )
        #expect(LampPresentationSlideCanvas.widestWord(of: still, at: 14, theme: theme) < 32)

        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .body, text: "Unsearchable", frame: "narrow"),
        ], composition: .init(frames: [.init(name: "narrow", x: 0.1, y: 0.1, width: 0.02, height: 0.8)]))
        #expect(try drawing(slide).overflowing == ["narrow"])
    }

    /// What the width check measures is what the frame draws: Chinese
    /// broken where it may break, the quotation marks Lamp adds, bold only
    /// where a word is, and a list's widest number.
    @Test func aFramesWidestWordIsMeasuredAsItIsDrawn() {
        let theme = LampPresentationTheme.lampDark
        func placed(_ block: LampPresentationBlock, layout: LampPresentationSlideLayout = .blank) -> LampPresentationComposedPlan.Placed {
            .init(frame: .init(name: "f", x: 0, y: 0, width: 0.5, height: 0.5), blocks: [block], layout: layout)
        }
        let chinese = placed(.init(kind: .body, text: "神愛世人甚至將他的獨生子賜給他們"))
        #expect(LampPresentationSlideCanvas.widestWord(of: chinese, at: 48, theme: theme) < 48 * 1.5)

        let bare = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .scripture, text: "Amen")), at: 48, theme: theme)
        let quoted = LampPresentationSlideCanvas.widestWord(
            of: placed(.init(kind: .scripture, text: "Amen"), layout: .scripture), at: 48, theme: theme
        )
        #expect(quoted > bare)

        let plain = LampPresentationBlock(kind: .body, text: "unsearchable riches")
        var marked = plain
        marked.emphasis = [.init(text: "riches")]
        #expect(LampPresentationSlideCanvas.widestWord(of: placed(marked), at: 48, theme: theme)
            == LampPresentationSlideCanvas.widestWord(of: placed(plain), at: 48, theme: theme))

        // A line may break at a zero-width space too, as the system breaks
        // lines; and each word is measured at the size it is drawn, since a
        // face's widths don't scale evenly.
        let spaced = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "un\u{200B}searchable")), at: 48, theme: theme)
        let unspaced = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "unsearchable")), at: 48, theme: theme)
        let half = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "searchable")), at: 48, theme: theme)
        #expect(spaced == half && half < unspaced)
        let small = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "unsearchable")), at: 14, theme: theme)
        #expect(small == Double(LampPresentationTextMeasure.size(
            "unsearchable", family: theme.typeface, size: 14, bold: false, floor: 0, rounded: false
        ).width))
        // Not rounded up to a whole point: on a small canvas a point is a
        // large part of a narrow frame.
        let tiny = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "still")), at: 14, theme: theme, unit: 0.25)
        let exact = Double(LampPresentationTextMeasure.size("still", family: theme.typeface, size: 3.5, bold: false, floor: 0, rounded: false).width) / 0.25
        #expect(tiny == exact)
        // A citation is measured at medium, as it is drawn (record 0066),
        // which is narrower than bold.
        let cite = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .citation, text: "Philippians")), at: 30, theme: theme)
        let medium = Double(LampPresentationTextMeasure.size(
            [.init(text: "Philippians", mark: nil)], family: theme.typeface, size: LampPresentationSlideCanvas.citationSize(beside: 30),
            weight: .medium, emphasis: .bold, floor: 0, rounded: false
        ).width)
        let bold = Double(LampPresentationTextMeasure.size(
            "Philippians", family: theme.typeface, size: LampPresentationSlideCanvas.citationSize(beside: 30), bold: true, floor: 0, rounded: false
        ).width)
        #expect(cite == medium && medium < bold)
        // A line breaks after a hyphen, so each half is a word of its own.
        let hyphened = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "God-given")), at: 48, theme: theme)
        let whole = LampPresentationSlideCanvas.widestWord(of: placed(.init(kind: .body, text: "Godgiven")), at: 48, theme: theme)
        #expect(hyphened < whole * 0.8)
        // Each row's marker with its own words: a long first word beside
        // "1." and a short tenth beside "10." are not added together.
        let rows = ["unsearchable"] + Array(repeating: "a", count: 9)
        let list = placed(.init(kind: .body, text: rows.joined(separator: "\n"), listStyle: .ordered))
        let firstRow = placed(.init(kind: .body, text: "unsearchable", listStyle: .ordered))
        #expect(LampPresentationSlideCanvas.widestWord(of: list, at: 48, theme: theme)
            == LampPresentationSlideCanvas.widestWord(of: firstRow, at: 48, theme: theme))
        let two = placed(.init(kind: .body, text: "a\nb", listStyle: .ordered))
        let ten = placed(.init(kind: .body, text: (1...10).map { _ in "a" }.joined(separator: "\n"), listStyle: .ordered))
        #expect(LampPresentationSlideCanvas.widestWord(of: ten, at: 48, theme: theme)
            > LampPresentationSlideCanvas.widestWord(of: two, at: 48, theme: theme))
    }

    @Test func aFrameWithNoWordsReportsNoFit() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .title, text: "Grace", frame: "full")], composition: .init(frames: [
            .init(name: "full", x: 0.1, y: 0.1, width: 0.5, height: 0.3),
            .init(name: "empty", x: 0.1, y: 0.6, width: 0.5, height: 0.3, size: 14),
        ]))
        #expect(try drawing(slide).fits.map(\.name) == ["full"])
    }

    @Test func aBodyTooLongForItsFrameStepsDownAndStaysInside() throws {
        let long = String(repeating: "By grace you have been saved through faith. ", count: 14)
        let slide = Self.cornered([.init(kind: .body, text: long)], size: 60)
        let rendered = try render(slide)
        let drawn = ink(rendered, inside: Self.corner)
        #expect(drawn.inside > 200)
        #expect(drawn.outside == 0)
        // Smaller, not merely cut: its lines are well under the 60 it asked
        // for, and the frame says it fitted them.
        #expect(tallestLine(rendered, in: Self.corner) < 40)
        let fit = try #require(try drawing(slide).fits.first)
        #expect(!fit.overflows && fit.size < 60)
    }

    /// The tallest run of inked rows inside `rect`: about one line's height.
    private func tallestLine(_ rendered: (image: CGImage, pixels: [UInt8]), in rect: CGRect) -> Int {
        let image = rendered.image
        let columns = Int(rect.minX * Double(image.width))..<Int(rect.maxX * Double(image.width))
        var tallest = 0
        var run = 0
        for y in Int(rect.minY * Double(image.height))..<Int(rect.maxY * Double(image.height)) {
            let inked = columns.contains { x in
                let offset = (y * image.width + x) * 4
                return abs(Int(rendered.pixels[offset]) - 0x11) + abs(Int(rendered.pixels[offset + 1]) - 0x18)
                    + abs(Int(rendered.pixels[offset + 2]) - 0x27) > 30
            }
            run = inked ? run + 1 : 0
            tallest = max(tallest, run)
        }
        return tallest
    }

    @Test func wordsThatCanNeverFitAreCutAtTheFrameAndTheFrameIsNamed() throws {
        let endless = String(repeating: "By grace you have been saved through faith. ", count: 60)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .body, text: endless, frame: "small"),
            .init(kind: .body, text: "Fits.", frame: "roomy"),
        ], composition: .init(frames: [
            .init(name: "small", x: 0.05, y: 0.05, width: 0.3, height: 0.2),
            .init(name: "roomy", x: 0.5, y: 0.5, width: 0.45, height: 0.45),
        ]))
        var named: [String] = []
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide, style: .init(deck: deck), reportsFrames: { named = $0.filter(\.overflows).map(\.name) }
            )
                .frame(width: 1_600, height: 900)
        )
        renderer.scale = 1
        _ = try #require(renderer.cgImage)
        #expect(Set(named) == ["small"])
        // Nothing runs out of the small frame into the slide below it.
        let drawn = ink(try render(slide), inside: CGRect(x: 0.05, y: 0.05, width: 0.3, height: 0.2))
        let roomy = ink(try render(slide), inside: CGRect(x: 0.5, y: 0.5, width: 0.45, height: 0.45))
        #expect(drawn.inside > 200)
        #expect(drawn.outside == roomy.inside)
    }

    /// What a frame reports overrunning, and how the picture was covered,
    /// drawn `width` wide.
    private func drawing(
        _ slide: LampPresentationSlide, width: Double = 1_600, picture: URL? = nil
    ) throws -> (overflowing: [String], fits: [LampPresentationFrameFit], treatment: LampPresentationBackdrop.Treatment?) {
        var fits: [LampPresentationFrameFit] = []
        var treatment: LampPresentationBackdrop.Treatment?
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide,
                style: .init(deck: deck),
                assetURL: { $0.isBackground ? picture : nil },
                reportsBackdrop: { treatment = $0 },
                reportsFrames: { fits = $0 }
            )
            .frame(width: width, height: width * 9 / 16)
        )
        renderer.scale = 1
        _ = try #require(renderer.cgImage)
        return (fits.filter(\.overflows).map(\.name), fits, treatment)
    }

    /// A frame sized for its words in design units fits them on a phone's
    /// small canvas too: type there is not raised to a floor the frame was
    /// never sized for.
    @Test func aFrameThatFitsItsWordsFitsThemOnASmallCanvas() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .body, text: "Grace\npeace", frame: "short"),
        ], composition: .init(frames: [.init(name: "short", x: 0.1, y: 0.1, width: 0.5, height: 0.07, size: 14)]))
        #expect(try drawing(slide).overflowing.isEmpty)
        #expect(try drawing(slide, width: 400).overflowing.isEmpty)
    }

    /// Words a frame cuts off aren't read under: over a picture black where
    /// the frame is and white below it, the light words need no cover.
    @Test func wordsAFrameCutsOffDoNotChooseTheCover() throws {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        // Core Graphics counts up from the bottom: the top fifth is black.
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 720, width: 1_600, height: 180))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-frame-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))

        let endless = String(repeating: "By grace you have been saved through faith. ", count: 60)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .image, assetPath: "Assets/picture.png", altText: "Black over white", placement: .background),
            .init(kind: .body, text: endless, frame: "top"),
            // Cut off whole, below the frame, over the white.
            .init(kind: .body, text: "Amen.", frame: "top"),
        ], composition: .init(frames: [.init(name: "top", x: 0.1, y: 0.05, width: 0.8, height: 0.1)]))
        let drawn = try drawing(slide, picture: url)
        #expect(drawn.overflowing == ["top"])
        let treatment = try #require(drawn.treatment)
        #expect(treatment.scrimOpacity == 0, "\(treatment)")
    }

    @Test func voiceOverReadsAComposedSlideFrameByFrame() {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "ha", kind: .title, text: "A", frame: "a"),
            .init(id: "hb", kind: .title, text: "B", frame: "b"),
            .init(id: "pa", kind: .body, text: "About A", frame: "a"),
            .init(id: "pb", kind: .body, text: "About B", frame: "b"),
            .init(id: "chart", kind: .chart),
        ], composition: .init(frames: [
            .init(name: "a", x: 0, y: 0, width: 0.5, height: 1),
            .init(name: "b", x: 0.5, y: 0, width: 0.5, height: 1),
        ]))
        let canvas = LampPresentationSlideCanvas(slide: slide, deck: LampPresentationDeck(title: "D", slides: [slide]))
        #expect(canvas.spokenOrder.map(\.id) == ["ha", "pa", "hb", "pb"])
    }

    /// A design's still is said first, in the words of the background
    /// block naming it (core record 0127; Codex, round 1 on item 8).
    @Test func voiceOverSaysADesignsStillInItsBlocksWords() {
        var slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "ha", kind: .title, text: "A", frame: "a"),
        ], composition: .init(frames: [.init(name: "a", x: 0, y: 0, width: 0.5, height: 1)]))
        slide.write(design: .init(still: "Assets/still.png", drawn: .init(with: "w")), altText: "Three cards on a lit ground")
        let canvas = LampPresentationSlideCanvas(slide: slide, deck: LampPresentationDeck(title: "D", slides: [slide]))
        let first = canvas.spokenOrder.first
        #expect(first?.assetPath == "Assets/still.png" && first?.altText == "Three cards on a lit ground")
        #expect(canvas.spokenOrder.map(\.id).dropFirst() == ["ha"])
    }

    @Test func anchoredAtTheBottomTheWordsSitInTheFramesLowerPart() throws {
        let frame = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.8)
        func slide(anchor: String) -> LampPresentationSlide {
            LampPresentationSlide(layout: .titleAndBody, blocks: [.init(kind: .body, text: "Grace")], composition: .init(frames: [
                .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, anchor: anchor, size: 40),
            ]))
        }
        let lowerHalf = CGRect(x: frame.minX, y: frame.midY, width: frame.width, height: frame.height / 2)
        let bottom = ink(try render(slide(anchor: "bottom")), inside: lowerHalf)
        #expect(bottom.inside > 50 && bottom.outside == 0)
        let top = ink(try render(slide(anchor: "top")), inside: lowerHalf)
        #expect(top.inside == 0 && top.outside > 50)
    }

    @Test func aDuplicatedSlideDrawsTheSameFrames() throws {
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace", frame: "top"),
            .init(kind: .body, text: "Saved through faith.", frame: "low"),
        ], composition: .init(frames: [
            .init(name: "low", x: 0.5, y: 0.6, width: 0.45, height: 0.3),
            .init(name: "top", x: 0.05, y: 0.05, width: 0.6, height: 0.25),
        ]))
        var copy = slide
        copy.id = UUID().uuidString.lowercased()
        copy.blocks = copy.blocks.map { var block = $0; block.id = UUID().uuidString.lowercased(); return block }
        // The same words in the same frames. Compared by what each frame
        // holds rather than pixel for pixel: two renderings of one slide
        // were seen to differ by a few pixels of antialiasing.
        let original = try render(slide)
        let copied = try render(copy)
        for rect in [CGRect(x: 0.5, y: 0.6, width: 0.45, height: 0.3), CGRect(x: 0.05, y: 0.05, width: 0.6, height: 0.25)] {
            let before = ink(original, inside: rect)
            let after = ink(copied, inside: rect)
            #expect(before.inside > 100)
            #expect(abs(before.inside - after.inside) <= before.inside / 50, "\(before) \(after)")
        }
        let both = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.85)
        #expect(ink(original, inside: both).outside == 0 && ink(copied, inside: both).outside == 0)
    }
}

#endif
