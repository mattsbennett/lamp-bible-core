#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// Frames sized together (record 0142): a table's cells naming one
/// `sizeWith` share one step down their sizes, so one long cell sets its
/// row at its size rather than alone at a smaller one. What is said of
/// each frame's fit is what is drawn.
@MainActor
struct LampSlideSizeGroupRenderTests {
    /// The slide drawn 1,600 by 900, with each frame's fit as reported.
    private func drawing(
        _ slide: LampPresentationSlide, step: Int? = nil
    ) throws -> (fits: [String: LampPresentationFrameFit], pixels: [UInt8], width: Int) {
        var fits: [LampPresentationFrameFit] = []
        let deck = LampPresentationDeck(title: "D", slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(slide: slide, style: .init(deck: deck), reportsFrames: { fits = $0 })
                .revealed(atStep: step)
                .frame(width: 1_600, height: 900)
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
        return (Dictionary(fits.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first }), pixels, image.width)
    }

    /// The tallest run of inked rows inside `rect` (fractions of the
    /// slide): about one line's height, so a smaller size draws less.
    private func tallestLine(_ drawn: (pixels: [UInt8], width: Int), in rect: CGRect) -> Int {
        let height = drawn.pixels.count / (drawn.width * 4)
        let columns = Int(rect.minX * Double(drawn.width))..<Int(rect.maxX * Double(drawn.width))
        var tallest = 0
        var run = 0
        for y in Int(rect.minY * Double(height))..<Int(rect.maxY * Double(height)) {
            let inked = columns.contains { x in
                let offset = (y * drawn.width + x) * 4
                return abs(Int(drawn.pixels[offset]) - 0x11) + abs(Int(drawn.pixels[offset + 1]) - 0x18)
                    + abs(Int(drawn.pixels[offset + 2]) - 0x27) > 30
            }
            run = inked ? run + 1 : 0
            tallest = max(tallest, run)
        }
        return tallest
    }

    private static let long = String(repeating: "By grace you have been saved through faith. ", count: 3)

    /// A row of three cells, `texts` in them, sized together where `group`
    /// names their group, each at `sizes`.
    private static func row(
        _ texts: [String], group: String? = "cells", sizes: [Double?] = [nil, nil, nil], reveal: LampPresentationReveal? = nil
    ) -> LampPresentationSlide {
        let names = ["a", "b", "c"]
        return LampPresentationSlide(
            layout: .titleAndBody,
            blocks: zip(names, texts).map { .init(id: $0, kind: .body, text: $1, frame: $0) },
            reveal: reveal,
            composition: .init(frames: names.indices.map { index in
                .init(
                    name: names[index], x: 0.04 + 0.32 * Double(index), y: 0.3, width: 0.28, height: 0.3,
                    size: sizes[index], sizeWith: group
                )
            })
        )
    }

    private static func rect(_ index: Int) -> CGRect {
        CGRect(x: 0.04 + 0.32 * Double(index), y: 0.3, width: 0.28, height: 0.3)
    }

    /// The bite of record 0142: one long cell and its row are set at one
    /// size, the size the long cell takes alone, and its short neighbours
    /// are drawn at it, smaller than they would be alone.
    @Test func oneLongCellAndItsRowAreSetAtOneSize() throws {
        let alone = try drawing(Self.row(["Grace", "Peace", Self.long], group: nil))
        let together = try drawing(Self.row(["Grace", "Peace", Self.long]))
        let longAlone = try #require(alone.fits["c"])
        #expect(!longAlone.overflows && longAlone.size < LampPresentationFrame.defaultSize)
        #expect(alone.fits["a"]?.size == LampPresentationFrame.defaultSize)
        for name in ["a", "b", "c"] {
            let fit = try #require(together.fits[name])
            #expect(fit.size == longAlone.size, "\(name)")
            #expect(!fit.overflows && fit.sizedBy == "c", "\(name)")
        }
        // Drawn so, not only said: the short cell's line is lower.
        let shortAlone = tallestLine((alone.pixels, alone.width), in: Self.rect(0))
        let shortTogether = tallestLine((together.pixels, together.width), in: Self.rect(0))
        #expect(shortTogether < shortAlone, "\(shortTogether) against \(shortAlone)")
        #expect(shortTogether > 10)
        // The long cell itself is drawn as it was alone.
        #expect(tallestLine((together.pixels, together.width), in: Self.rect(2))
            == tallestLine((alone.pixels, alone.width), in: Self.rect(2)))
    }

    /// A name no other frame gives is no group: the slide is drawn as it is
    /// without the key, pixel for pixel.
    @Test func aGroupOfOneDrawsAsTheSlideWithoutTheKey() throws {
        var lone = Self.row(["Grace", "Peace", Self.long], group: nil)
        lone.composition?.frames[2].sizeWith = "cells"
        lone.composition?.frames[0].sizeWith = "heads"
        #expect(lone.composedPlan?.sizeGroups == [])
        let plain = try drawing(Self.row(["Grace", "Peace", Self.long], group: nil))
        let keyed = try drawing(lone)
        #expect(keyed.pixels == plain.pixels)
        #expect(keyed.fits == plain.fits)
    }

    /// A cell whose words run past it even at the smallest size doesn't
    /// speak for its row: it is cut and said alone, and the rest keep the
    /// size they need.
    @Test func aCellThatCanNeverFitDoesNotDragItsRow() throws {
        let endless = String(repeating: "By grace you have been saved through faith. ", count: 40)
        let drawn = try drawing(Self.row(["Grace", Self.long, endless]))
        let alone = try drawing(Self.row(["Grace", Self.long, endless], group: nil))
        let cut = try #require(drawn.fits["c"])
        #expect(cut.overflows && cut.sizedBy == nil)
        #expect(cut.size == LampPresentationFrame.sizes.lowerBound)
        let longAlone = try #require(alone.fits["b"]?.size)
        #expect(longAlone > LampPresentationFrame.sizes.lowerBound)
        for name in ["a", "b"] {
            #expect(drawn.fits[name]?.size == longAlone, "\(name)")
            #expect(drawn.fits[name]?.overflows == false && drawn.fits[name]?.sizedBy == "b", "\(name)")
        }
    }

    /// Frames of different sizes share a step, not a size: each steps down
    /// its own ladder as far as the deepest needs, so 44 and 32 keep their
    /// ratio.
    @Test func framesOfDifferentSizesKeepTheirRatio() throws {
        let drawn = try drawing(Self.row([Self.long, "Grace", "Peace"], sizes: [44, 32, 32]))
        let alone = try drawing(Self.row([Self.long, "Grace", "Peace"], group: nil, sizes: [44, 32, 32]))
        let wide = LampPresentationFrame(size: 44).steppedSizes
        let narrow = LampPresentationFrame(size: 32).steppedSizes
        let longAlone = try #require(alone.fits["a"]?.size)
        let step = try #require(wide.firstIndex(of: longAlone))
        #expect(step > 0)
        #expect(alone.fits["b"]?.size == 32)
        #expect(drawn.fits["a"]?.size == wide[step])
        #expect(drawn.fits["b"]?.size == narrow[step] && drawn.fits["c"]?.size == narrow[step])
        let large = try #require(drawn.fits["a"]?.size)
        let small = try #require(drawn.fits["b"]?.size)
        let ratio = large / small
        #expect(abs(ratio - 44.0 / 32) < 0.000_001)
    }

    /// A row revealed a cell at a time is set at one step throughout: the
    /// cells still to come count as much as those shown.
    @Test func theStepHoldsAcrossAReveal() throws {
        let slide = Self.row(["Grace", "Peace", Self.long], reveal: .stepwise)
        let whole = try drawing(slide)
        for step in 0..<3 {
            let shown = try drawing(slide, step: step)
            #expect(shown.fits == whole.fits, "step \(step)")
        }
        #expect(Set(whole.fits.values.map(\.size)).count == 1)
    }

    /// A frame lying over another is drawn over it as it is without the
    /// group: every frame is drawn in one stack, in the composition's order
    /// (Codex, round 1). A group at its first step draws pixel for pixel as
    /// the slide without the key, a later frame's words over a member's.
    @Test func aFrameOverAMemberIsDrawnOverItAsWithoutTheGroup() throws {
        func slide(group: String?) -> LampPresentationSlide {
            LampPresentationSlide(layout: .titleAndBody, blocks: [
                .init(id: "a", kind: .body, text: "MMMM", frame: "a"),
                .init(id: "b", kind: .body, text: "Grace", frame: "b"),
                .init(id: "over", kind: .body, text: "MMMM", frame: "over"),
            ], composition: .init(frames: [
                .init(name: "a", x: 0.1, y: 0.1, width: 0.4, height: 0.3, sizeWith: group),
                .init(name: "b", x: 0.55, y: 0.1, width: 0.4, height: 0.3, sizeWith: group),
                .init(name: "over", x: 0.1, y: 0.1, width: 0.4, height: 0.3, ink: "accent"),
            ]))
        }
        let grouped = try drawing(slide(group: "cells"))
        let plain = try drawing(slide(group: nil))
        #expect(grouped.fits["a"]?.size == LampPresentationFrame.defaultSize)
        #expect(grouped.pixels == plain.pixels)
    }

    /// A frame beside a group, holding a chart, is said as it is without the
    /// group: its caption's size and the room its chart is drawn in.
    @Test func aChartBesideAGroupIsSaidAsWithoutTheGroup() throws {
        func slide(group: String?) -> LampPresentationSlide {
            LampPresentationSlide(layout: .titleAndBody, blocks: [
                .init(id: "a", kind: .body, text: "Grace", frame: "a"),
                .init(id: "b", kind: .body, text: Self.long, frame: "b"),
                .init(
                    id: "chart", kind: .chart, text: "Love by book",
                    chart: .init(
                        source: .init(strongs: "G26", translationID: "T"), by: .book,
                        values: [.init(label: "John", value: 7), .init(label: "Romans", value: 9)]
                    ),
                    frame: "chart"
                ),
                .init(id: "cap", kind: .caption, text: "Counted in a test translation", frame: "chart"),
            ], composition: .init(frames: [
                .init(name: "a", x: 0.04, y: 0.1, width: 0.24, height: 0.3, sizeWith: group),
                .init(name: "b", x: 0.04, y: 0.5, width: 0.24, height: 0.3, sizeWith: group),
                .init(name: "chart", x: 0.4, y: 0.1, width: 0.55, height: 0.85),
            ]))
        }
        let grouped = try drawing(slide(group: "cells"))
        let plain = try drawing(slide(group: nil))
        #expect(slide(group: "cells").composedPlan?.heldPicture?.id == "chart")
        let chart = try #require(grouped.fits["chart"])
        #expect(chart == plain.fits["chart"])
        #expect(chart.chartHeight != nil && chart.captionHeight != nil)
        #expect(grouped.fits["a"]?.sizedBy == "b")
    }
}


#endif
