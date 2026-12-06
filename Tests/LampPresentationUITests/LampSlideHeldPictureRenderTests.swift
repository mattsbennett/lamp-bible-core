#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// A picture a composed slide's frame holds, drawn (record 0080): inside
/// its frame and nowhere else, whole, at both ratios and right to left,
/// with or without a picture behind the slide and a caption under it.
/// Checked as values: a flat-colour picture's own colour at its middle, and
/// no pixel of that colour outside its frame.
@MainActor
struct LampSlideHeldPictureRenderTests {
    /// A colour no theme, cover or word draws.
    private static let magenta = (red: 255, green: 0, blue: 255)

    private static func png(_ name: String, width: Int, height: Int, fill: (CGContext) -> Void) -> URL {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        fill(context)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-held-\(name)-\(UUID().uuidString).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return url
    }

    private static let pictureURL = png("magenta", width: 400, height: 300) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    /// Half black, half white, behind the slide.
    private static let behindURL = png("half", width: 1_600, height: 900) { context in
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 900))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 800, y: 0, width: 800, height: 900))
    }

    private static let wordsFrame = CGRect(x: 0.05, y: 0.1, width: 0.4, height: 0.7)
    private static let pictureFrame = CGRect(x: 0.55, y: 0.2, width: 0.4, height: 0.5)

    private static func slide(behind: Bool, caption: Bool) -> LampPresentationSlide {
        var blocks: [LampPresentationBlock] = [
            .init(id: "t", kind: .title, text: "Grace", frame: "words"),
            .init(id: "b", kind: .body, text: "By grace you have been saved through faith."),
            .init(id: "pic", kind: .image, assetPath: "Assets/p.png", altText: "A flat colour", frame: "picture"),
        ]
        if caption { blocks.append(.init(id: "cap", kind: .caption, text: "Photo: a flat colour")) }
        if behind {
            blocks.append(.init(id: "bg", kind: .image, assetPath: "Assets/bg.png", altText: "Half", placement: .background))
        }
        return LampPresentationSlide(layout: .titleAndBody, blocks: blocks, composition: .init(frames: [
            .init(name: "words", x: wordsFrame.minX, y: wordsFrame.minY, width: wordsFrame.width, height: wordsFrame.height,
                  backing: .init(form: "plate", fit: "frame"), rule: .init(edge: "leading", weight: 8)),
            .init(name: "picture", x: pictureFrame.minX, y: pictureFrame.minY, width: pictureFrame.width,
                  height: pictureFrame.height, align: "center", anchor: "middle", size: 40),
        ]))
    }

    private struct Rendered {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func isMagenta(_ x: Int, _ y: Int) -> Bool {
            let offset = (y * width + x) * 4
            return abs(Int(bytes[offset]) - LampSlideHeldPictureRenderTests.magenta.red) < 12
                && abs(Int(bytes[offset + 1]) - LampSlideHeldPictureRenderTests.magenta.green) < 12
                && abs(Int(bytes[offset + 2]) - LampSlideHeldPictureRenderTests.magenta.blue) < 12
        }

        /// The magenta pixels inside and outside `rect`, a fraction of the
        /// slide.
        func magenta(inside rect: CGRect) -> (inside: Int, outside: Int) {
            var inside = 0, outside = 0
            for y in 0..<height {
                for x in 0..<width where isMagenta(x, y) {
                    let point = CGPoint(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height))
                    if rect.contains(point) { inside += 1 } else { outside += 1 }
                }
            }
            return (inside, outside)
        }
    }

    private func render(
        _ slide: LampPresentationSlide, standard: Bool, rightToLeft: Bool, presenting: Bool = false,
        fits: ((([LampPresentationFrameFit]) -> Void))? = nil
    ) throws -> Rendered {
        var deck = LampPresentationDeck(title: "D", slides: [slide])
        deck.aspectRatio = standard ? .standard : .widescreen
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide, style: .init(deck: deck),
                assetURL: { block in
                    switch block.id {
                    case "pic": Self.pictureURL
                    case "bg": Self.behindURL
                    default: nil
                    }
                },
                reportsFrames: fits
            )
            .presenting(presenting)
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
        return Rendered(width: image.width, height: image.height, bytes: bytes)
    }

    struct Case: Sendable, CustomStringConvertible {
        var standard: Bool
        var rightToLeft: Bool
        var behind: Bool
        var caption: Bool
        var description: String {
            [standard ? "4:3" : "16:9", rightToLeft ? "rtl" : "", behind ? "behind" : "", caption ? "caption" : ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    static let cases: [Case] = [false, true].flatMap { standard in
        [false, true].flatMap { rightToLeft in
            [false, true].flatMap { behind in
                [false, true].map { caption in
                    Case(standard: standard, rightToLeft: rightToLeft, behind: behind, caption: caption)
                }
            }
        }
    }

    @Test(arguments: cases)
    func theHeldPictureIsDrawnInItsFrameAndNowhereElse(_ c: Case) throws {
        let slide = Self.slide(behind: c.behind, caption: c.caption)
        #expect(slide.composedPlan?.heldPicture?.id == "pic")
        var fits: [LampPresentationFrameFit] = []
        let rendered = try render(slide, standard: c.standard, rightToLeft: c.rightToLeft) { fits = $0 }
        let counted = rendered.magenta(inside: Self.pictureFrame)
        // Drawn, and kept within its frame: none of it over the words'
        // frame or anywhere else.
        #expect(counted.inside > 10_000, "\(c): \(counted)")
        #expect(counted.outside == 0, "\(c): \(counted)")
        #expect(rendered.magenta(inside: Self.wordsFrame).inside == 0, "\(c)")
        // Centred by the frame's align and anchor: with nothing under it,
        // its middle is the frame's; with a caption, above it.
        let middle = (
            x: Int(Self.pictureFrame.midX * Double(rendered.width)),
            y: Int((c.caption ? Self.pictureFrame.minY + Self.pictureFrame.height * 0.3 : Self.pictureFrame.midY)
                * Double(rendered.height))
        )
        #expect(rendered.isMagenta(middle.x, middle.y), "\(c)")
        // Whole, as a layout shows it: 4:3 in a frame of another shape, so
        // the frame's corners stay clear of it.
        let corner = (x: Int((Self.pictureFrame.minX + 0.005) * Double(rendered.width)),
                      y: Int((Self.pictureFrame.minY + 0.005) * Double(rendered.height)))
        #expect(!rendered.isMagenta(corner.x, corner.y), "\(c)")
        // The caption is fitted, and fits, in the room under the picture.
        if c.caption {
            #expect(fits.contains { $0.name == "picture" && !$0.overflows }, "\(c): \(fits)")
        } else {
            #expect(!fits.contains { $0.name == "picture" }, "\(c): \(fits)")
        }
    }

    /// In a frame taller than its picture, the caption stands the stated
    /// gap under the picture as drawn, not at the frame's foot: 16 design
    /// units, or the frame's rule's reach where it has one, the two placed
    /// together by the anchor (Codex, record 0080). Read as values: the
    /// caption's place as the probe reports it, and the picture's last row
    /// of its own colour down the frame's middle.
    @Test(arguments: [false, true].flatMap { standard in
        ["top", "middle", "bottom"].flatMap { anchor in [false, true].map { ruled in (standard, anchor, ruled) } }
    })
    func theCaptionStandsTheGapUnderThePicture(standard: Bool, anchor: String, ruled: Bool) throws {
        let tall = CGRect(x: 0.55, y: 0.05, width: 0.4, height: 0.9)
        let rule: LampPresentationFrameRule? = ruled ? .init(edge: "top", weight: 8) : nil
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(id: "t", kind: .title, text: "Grace", frame: "words"),
            .init(id: "pic", kind: .image, assetPath: "Assets/p.png", altText: "A flat colour", frame: "picture"),
            .init(id: "cap", kind: .caption, text: "Photo: a flat colour"),
        ], composition: .init(frames: [
            .init(name: "words", x: 0.05, y: 0.1, width: 0.4, height: 0.5, backing: .init(form: "plate", fit: "frame")),
            .init(name: "picture", x: tall.minX, y: tall.minY, width: tall.width, height: tall.height,
                  align: "center", anchor: anchor, size: 40, rule: rule),
        ]))
        #expect(slide.composedPlan?.heldPicture?.id == "pic")
        var deck = LampPresentationDeck(title: "D", slides: [slide])
        deck.aspectRatio = standard ? .standard : .widescreen
        var marks: [LampSlideMark] = []
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide, style: .init(deck: deck), assetURL: { $0.id == "pic" ? Self.pictureURL : nil }
            )
            .probingMarks { marks = $0 }
            .frame(width: standard ? 1_200 : 1_600, height: 900)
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
        let rendered = Rendered(width: image.width, height: image.height, bytes: bytes)
        let caption = try #require(marks.first { $0.kind == .words && $0.blockID == "cap" }, "\(marks.map(\.key))")
        let middle = Int(tall.midX * Double(image.width))
        let rows = (0..<image.height).filter { rendered.isMagenta(middle, $0) }
        let top = try #require(rows.first)
        let bottom = try #require(rows.last) + 1
        let gap = ruled ? (rule?.reach ?? 0) : 16
        #expect(abs(Double(caption.rect.minY) - Double(bottom) - gap) <= 1.5, "\(caption.rect) after \(bottom), gap \(gap)")
        // Placed together by the anchor: at the frame's top, its middle or
        // its foot.
        let frameTop = tall.minY * 900, frameBottom = tall.maxY * 900
        let stackMiddle = (Double(top) + Double(caption.rect.maxY)) / 2
        switch anchor {
        case "top": #expect(abs(Double(top) - frameTop) <= 1.5, "\(top)")
        case "middle": #expect(abs(stackMiddle - (frameTop + frameBottom) / 2) <= 3, "\(stackMiddle)")
        default: #expect(Double(caption.rect.maxY) <= frameBottom + 0.5 && Double(caption.rect.maxY) > frameBottom - 6, "\(caption.rect)")
        }
    }

    /// A held picture that plays a loop or a clip from a file (0069,
    /// amended at the composition plan's item 8, step 3) is held, and drawn
    /// as its still in its frame and nowhere else: always where the slide
    /// isn't presented, and presented where its movie's file isn't here,
    /// which plays nothing.
    @Test(arguments: [("loop", false), ("loop", true), ("clip", false), ("clip", true), ("streamed", false)])
    func aHeldPictureThatPlaysDrawsItsStill(motion: String, presenting: Bool) throws {
        var slide = Self.slide(behind: true, caption: true)
        switch motion {
        case "loop": slide.blocks[2].video = "Assets/missing.mp4"
        case "clip": slide.blocks[2].clip = .init(source: "Assets/missing.mp4")
        default: slide.blocks[2].clip = .init(source: "https://youtu.be/dQw4w9WgXcQ")
        }
        #expect(slide.composedPlan?.heldPicture?.id == "pic")
        let rendered = try render(slide, standard: false, rightToLeft: false, presenting: presenting)
        let counted = rendered.magenta(inside: Self.pictureFrame)
        #expect(counted.inside > 10_000, "\(motion) \(presenting): \(counted)")
        #expect(counted.outside == 0, "\(motion) \(presenting): \(counted)")
    }
}

#endif
