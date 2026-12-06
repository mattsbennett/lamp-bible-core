#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// Readability frame by frame on a composed slide (record 0071), drawn and
/// read back pixel by pixel: each frame's words in their own ink, the
/// picture covered behind them and nowhere else, a plate that hugs its
/// words, and a rule in the accent.
@MainActor
struct LampSlideFrameReadabilityRenderTests {
    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func color(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let offset = (y * width + x) * 4
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
        }

        func near(_ x: Int, _ y: Int, _ hex: String, tolerance: Int) -> Bool {
            let target = LampPresentationColor(hex: hex)!
            let c = color(x, y)
            return abs(c.r - Int(target.red * 255)) + abs(c.g - Int(target.green * 255))
                + abs(c.b - Int(target.blue * 255)) <= tolerance
        }

        /// How many pixels in `rect` (fractions of the slide) lie within
        /// `tolerance` of `hex`.
        func count(near hex: String, in rect: CGRect, tolerance: Int = 24) -> Int {
            var matches = 0
            for y in Int(rect.minY * Double(height))..<Int(rect.maxY * Double(height)) {
                for x in Int(rect.minX * Double(width))..<Int(rect.maxX * Double(width))
                where near(x, y, hex, tolerance: tolerance) {
                    matches += 1
                }
            }
            return matches
        }

        /// The bounds, in pixels, of every pixel within `tolerance` of `hex`.
        func bounds(of hex: String, tolerance: Int = 12) -> CGRect? {
            var low = (x: Int.max, y: Int.max)
            var high = (x: Int.min, y: Int.min)
            for y in 0..<height {
                for x in 0..<width where near(x, y, hex, tolerance: tolerance) {
                    low = (min(low.x, x), min(low.y, y))
                    high = (max(high.x, x), max(high.y, y))
                }
            }
            guard low.x <= high.x else { return nil }
            return CGRect(x: low.x, y: low.y, width: high.x - low.x + 1, height: high.y - low.y + 1)
        }
    }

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
        return try write(context)
    }

    private func grey() throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        return try write(context)
    }

    private func write(_ context: CGContext) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-readability-\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    /// A 1,600 by 900 picture of `base`, with a band of `band` from `x`
    /// to `x + width` pixels across.
    private func banded(base: CGColor, band: CGColor, x: Int, width: Int) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(base)
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        context.setFillColor(band)
        context.fill(CGRect(x: x, y: 0, width: width, height: 900))
        return try write(context)
    }

    private func render(
        _ slide: LampPresentationSlide,
        picture: URL?,
        step: Int? = nil,
        direction: LayoutDirection = .leftToRight,
        frames: ((([LampPresentationFrameTreatment]) -> Void))? = nil,
        backdrop: ((LampPresentationBackdrop.Treatment) -> Void)? = nil,
        theme: LampPresentationTheme = .lampDark
    ) throws -> Pixels {
        let deck = LampPresentationDeck(title: "D", theme: theme, slides: [slide])
        let renderer = ImageRenderer(
            content: LampPresentationSlideCanvas(
                slide: slide,
                style: .init(deck: deck),
                assetURL: { $0.isBackground ? picture : nil },
                reportsBackdrop: backdrop,
                reportsFrameTreatments: frames
            )
            .revealed(atStep: step)
            .frame(width: 1_600, height: 900)
            .environment(\.layoutDirection, direction)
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
        return Pixels(width: image.width, height: image.height, bytes: bytes)
    }

    private static let picture = LampPresentationBlock(
        kind: .image, assetPath: "Assets/picture.png", altText: "Black and white", placement: .background
    )

    /// The cover lies behind the frame's words and no further: the white
    /// half of the picture, across from a frame on the black half, is
    /// untouched, where a band across the slide would darken it.
    @Test func aFramesCoverLeavesTheRestOfThePictureUntouched() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Grace", frame: "left"),
            .init(kind: .body, text: "Saved through faith.", frame: "left"),
        ], composition: .init(frames: [
            .init(name: "left", x: 0.06, y: 0.3, width: 0.3, height: 0.4, size: 40,
                  backing: .init(form: "shade", opacity: 0.9)),
        ]))
        let drawn = try render(slide, picture: url)
        var touched = 0
        for y in 0..<drawn.height {
            for x in Int(0.55 * Double(drawn.width))..<drawn.width {
                let c = drawn.color(x, y)
                if c.r < 250 || c.g < 250 || c.b < 250 { touched += 1 }
            }
        }
        #expect(touched == 0)
        // And the frame's words were covered: #111827 at 0.9 over black.
        let shade = LampPresentationColor(red: 0, green: 0, blue: 0)
            .under(LampPresentationColor(hex: "#111827")!, opacity: 0.9).hex
        let shadeHex = "#" + shade
        #expect(drawn.count(near: shadeHex, in: CGRect(x: 0.04, y: 0.28, width: 0.3, height: 0.44), tolerance: 6) > 5_000)
    }

    /// Two frames over opposite halves take opposite inks, each chosen for
    /// what lies under its own words.
    @Test func twoFramesOnOppositeHalvesTakeOppositeInks() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Darkness", frame: "left"),
            .init(kind: .title, text: "Light", frame: "right"),
        ], composition: .init(frames: [
            .init(name: "left", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 48),
            .init(name: "right", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 48),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        let drawn = try render(slide, picture: url) { reports = $0 }
        #expect(reports.first { $0.name == "left" }?.text == "#F9FAFB")
        #expect(reports.first { $0.name == "right" }?.text == "#111827")
        // Neither needed covering, so both were left as the picture is.
        #expect(reports.allSatisfy { $0.cover == 0 })
        let left = CGRect(x: 0.06, y: 0.3, width: 0.35, height: 0.3)
        let right = CGRect(x: 0.59, y: 0.3, width: 0.35, height: 0.3)
        #expect(drawn.count(near: "#F9FAFB", in: left, tolerance: 12) > 1_000)
        #expect(drawn.count(near: "#111827", in: right, tolerance: 12) > 1_000)
    }

    /// A plate fitted to its text hugs the words: it grows when they do,
    /// and is the same at a reveal's first step as at its last.
    @Test func aPlateHugsItsWordsThroughARevealAndAsTheyLengthen() throws {
        let url = try grey()
        defer { try? FileManager.default.removeItem(at: url) }
        let plate = "#3355AA"
        func slide(_ body: String) -> LampPresentationSlide {
            LampPresentationSlide(layout: .titleAndBody, blocks: [
                Self.picture,
                .init(kind: .title, text: "Grace", frame: "f"),
                .init(kind: .body, text: body, frame: "f"),
                .init(kind: .body, text: "Not of works.", frame: "f"),
            ], reveal: .stepwise, composition: .init(frames: [
                .init(name: "f", x: 0.1, y: 0.1, width: 0.6, height: 0.8, size: 40,
                      backing: .init(form: "plate", radius: 16, color: plate)),
            ]))
        }
        let short = slide("By grace you have been saved.")
        let steps = short.revealPlan.stepCount
        // The second passage arrives on a step of its own.
        #expect(steps >= 1)
        let first = try #require(try render(short, picture: url, step: 0).bounds(of: plate))
        let last = try #require(try render(short, picture: url, step: steps).bounds(of: plate))
        #expect(abs(first.minX - last.minX) <= 1 && abs(first.maxX - last.maxX) <= 1)
        #expect(abs(first.minY - last.minY) <= 1 && abs(first.maxY - last.maxY) <= 1)
        var reports: [LampPresentationFrameTreatment] = []
        let long = slide("By grace you have been saved through faith, and that not of yourselves: it is the gift of God.")
        let longer = try #require(try render(long, picture: url, frames: { reports = $0 }).bounds(of: plate))
        #expect(longer.maxY > last.maxY + 20)
        #expect(reports.first?.usedPreferred == true && reports.first?.cover == 1)
    }

    /// A rule stands on the edge its frame names, in the accent: beside the
    /// words on the reading direction's leading side, which right to left
    /// is the right, or above or below them.
    @Test(arguments: ["leading", "leading-rtl", "top", "bottom"])
    func aRuleDrawsOnItsEdgeInTheAccent(edge: String) throws {
        let frame = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            .init(kind: .title, text: "Grace", frame: "f"),
            .init(kind: .body, text: "Saved through faith.", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 40,
                  rule: .init(edge: edge == "leading-rtl" ? "leading" : edge, weight: 8)),
        ]))
        let drawn = try render(slide, picture: nil, direction: edge == "leading-rtl" ? .rightToLeft : .leftToRight)
        let rule = try #require(drawn.bounds(of: "#F59E0B"))
        let words = try #require(drawn.bounds(of: "#F9FAFB", tolerance: 30))
        let wide = Double(drawn.width)
        switch edge {
        case "leading":
            #expect(rule.maxX < words.minX && rule.maxX < frame.minX * wide && rule.width <= 9)
            #expect(rule.height > 60)
        case "leading-rtl":
            #expect(rule.minX > words.maxX && rule.minX > frame.maxX * wide - 1 && rule.width <= 9)
        case "top":
            #expect(rule.maxY < words.minY && rule.height <= 9 && rule.width > 60)
        default:
            #expect(rule.minY > words.maxY && rule.height <= 9 && rule.width > 60)
        }
    }

    /// A named ink that doesn't read where it is asked is overruled, and
    /// the drawing says so; one that does is used.
    @Test func aNamedInkIsUsedOnlyWhereItReads() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Darkness", frame: "left"),
            .init(kind: .title, text: "Light", frame: "right"),
        ], composition: .init(frames: [
            // Gold reads on black as it is. A mid-grey reaches 4.5:1 on
            // neither of the theme's grounds, so no cover makes it read.
            .init(name: "left", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 48, ink: "#E8C547"),
            .init(name: "right", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 48, ink: "#7A7A7A"),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        _ = try render(slide, picture: url) { reports = $0 }
        let left = try #require(reports.first { $0.name == "left" })
        let right = try #require(reports.first { $0.name == "right" })
        #expect(left.usedPreferred && left.text == "#E8C547" && !left.wasOverruled)
        // Lamp's own ink over the white half stands in its place.
        #expect(!right.usedPreferred && right.wasOverruled && right.text == "#111827")
    }

    /// A frame's backing stays within its frame: a shade's fade doesn't run
    /// past the frame's edge over the picture beside it, where another
    /// frame's words could be.
    @Test func aShadeStaysWithinItsFrame() throws {
        let url = try grey()
        defer { try? FileManager.default.removeItem(at: url) }
        let frame = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.3)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .body, text: "By grace you have been saved through faith, not of works.", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 40,
                  backing: .init(form: "shade", padding: 8, opacity: 0.9)),
        ]))
        let drawn = try render(slide, picture: url)
        var outside = 0
        var inside = 0
        for y in 0..<drawn.height {
            for x in 0..<drawn.width {
                let c = drawn.color(x, y)
                guard abs(c.r - 128) + abs(c.g - 128) + abs(c.b - 128) > 9 else { continue }
                let point = CGPoint(x: (Double(x) + 0.5) / Double(drawn.width), y: (Double(y) + 0.5) / Double(drawn.height))
                if frame.insetBy(dx: -0.001, dy: -0.002).contains(point) { inside += 1 } else { outside += 1 }
            }
        }
        #expect(inside > 5_000)
        #expect(outside == 0)
    }

    /// A plate that fills its frame keeps its words in from its edge by
    /// its padding, inside the frame, rather than reaching past the frame.
    @Test func aFrameFillingPlateKeepsItsWordsInByItsPadding() throws {
        let url = try grey()
        defer { try? FileManager.default.removeItem(at: url) }
        let plate = "#3355AA"
        let frame = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 40,
                  backing: .init(form: "plate", fit: "frame", padding: 40, color: plate)),
        ]))
        let drawn = try render(slide, picture: url)
        let bounds = try #require(drawn.bounds(of: plate))
        #expect(abs(bounds.minX - frame.minX * 1_600) <= 1 && abs(bounds.maxX - frame.maxX * 1_600) <= 1)
        #expect(abs(bounds.minY - frame.minY * 900) <= 1 && abs(bounds.maxY - frame.maxY * 900) <= 1)
        let words = try #require(drawn.bounds(of: "#F9FAFB", tolerance: 30))
        #expect(words.minX >= frame.minX * 1_600 + 38 && words.minY >= frame.minY * 900 + 38, "\(words)")
    }

    /// A rounded plate's corner never cuts away the cover under its words:
    /// with no padding, its radius is held to none.
    @Test func aRoundedPlateKeepsItsWordsCovered() throws {
        let url = try grey()
        defer { try? FileManager.default.removeItem(at: url) }
        let plate = "#3355AA"
        let frame = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Grace", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 40,
                  backing: .init(form: "plate", fit: "frame", padding: 0, radius: 48, color: plate)),
        ]))
        let drawn = try render(slide, picture: url)
        // Where the words begin, the frame's top leading corner.
        #expect(drawn.near(Int(frame.minX * 1_600) + 2, Int(frame.minY * 900) + 2, plate, tolerance: 12))
    }

    /// A rule is coloured for where it stands: beside words over black, the
    /// accent reads under them, but the rule falls on a band of brown the
    /// accent doesn't reach 3:1 on, so it takes the words' colour.
    @Test func aRuleIsColouredForWhereItStands() throws {
        // Brown #8A5A00, from x 470 to 500: left of the words' first cell.
        let url = try banded(
            base: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
            band: CGColor(srgbRed: 0x8A / 255.0, green: 0x5A / 255.0, blue: 0, alpha: 1), x: 470, width: 30
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Grace", frame: "f"),
            .init(kind: .citation, text: "Ephesians 2:8", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: 0.32, y: 0.3, width: 0.4, height: 0.4, size: 48, rule: .init(edge: "leading", weight: 6)),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        let drawn = try render(slide, picture: url) { reports = $0 }
        // The citation keeps the accent, which reads over black.
        #expect(reports.first?.accent == "#F59E0B")
        let band = CGRect(x: 470.0 / 1_600, y: 0.3, width: 30.0 / 1_600, height: 0.3)
        #expect(drawn.count(near: "#F9FAFB", in: band, tolerance: 12) > 100)
        #expect(drawn.count(near: "#F59E0B", in: band, tolerance: 40) == 0)
    }

    /// The slide's one treatment is the frame covered most as drawn, and a
    /// frame's contrast is reported at its cover as drawn.
    @Test func reportsAreOfTheCoverDrawn() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Darkness", frame: "left"),
            .init(kind: .title, text: "Light", frame: "right"),
        ], composition: .init(frames: [
            // Over black, needing none, shaded at half.
            .init(name: "left", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 48,
                  backing: .init(form: "shade", opacity: 0.5)),
            .init(name: "right", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 48),
        ]))
        var slideWide: LampPresentationBackdrop.Treatment?
        var reports: [LampPresentationFrameTreatment] = []
        _ = try render(slide, picture: url, frames: { reports = $0 }, backdrop: { slideWide = $0 })
        let reported = try #require(slideWide)
        #expect(reported.drawnOpacity == 0.5 && reported.text == "#F9FAFB")
        let left = try #require(reports.first { $0.name == "left" })
        let measured = try #require(left.treatment)
        #expect(left.cover == 0.5)
        #expect(left.contrast == measured.drawnContrast && left.contrast < measured.contrast)
    }

    /// Two frames alike but for their backing's floor each draw their own:
    /// the remembered treatment is keyed on the whole request.
    @Test func framesDifferingOnlyInTheirFloorAreNotConfused() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        func slide(_ floor: Double) -> LampPresentationSlide {
            LampPresentationSlide(layout: .titleAndBody, blocks: [
                Self.picture,
                .init(kind: .title, text: "Darkness", frame: "left"),
            ], composition: .init(frames: [
                .init(name: "left", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 48,
                      backing: .init(form: "shade", opacity: floor)),
            ]))
        }
        for floor in [0.3, 0.8] {
            var reports: [LampPresentationFrameTreatment] = []
            _ = try render(slide(floor), picture: url) { reports = $0 }
            #expect(reports.first?.cover == floor)
        }
    }

    /// A frame too small for its padding holds the padding to the room it
    /// has, so its plate stays within the frame as declared, never reaching
    /// into the slide below it.
    @Test func aFrameTooSmallForItsPaddingKeepsItsPlateWithinIt() throws {
        let url = try grey()
        defer { try? FileManager.default.removeItem(at: url) }
        let plate = "#3355AA"
        // 100 design units high, with 64 of padding asked on each side.
        let frame = CGRect(x: 0.2, y: 0.3, width: 0.5, height: 100.0 / 900)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .body, text: "Grace", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 20,
                  backing: .init(form: "plate", fit: "frame", padding: 64, color: plate)),
        ]))
        let bounds = try #require(try render(slide, picture: url).bounds(of: plate))
        #expect(bounds.minY >= frame.minY * 900 - 1 && bounds.maxY <= frame.maxY * 900 + 1, "\(bounds)")
        #expect(bounds.minX >= frame.minX * 1_600 - 1 && bounds.maxX <= frame.maxX * 1_600 + 1, "\(bounds)")
    }

    /// A rule beside a plate stands on what lies outside it, so the theme's
    /// own accent is tried there first: Parchment's brown, replaced for the
    /// dark plate behind the words, still reads on the parchment beside it.
    @Test(arguments: [false, true])
    func aRuleOutsideItsPlateTakesTheThemesAccent(overPicture: Bool) throws {
        let parchment = LampPresentationTheme.parchment
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0xF4 / 255.0, green: 0xEB / 255.0, blue: 0xD8 / 255.0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        let url = try write(context)
        defer { try? FileManager.default.removeItem(at: url) }
        let frame = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: (overPicture ? [Self.picture] : []) + [
            .init(kind: .title, text: "Grace", frame: "f"),
            .init(kind: .citation, text: "Ephesians 2:8", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: frame.minX, y: frame.minY, width: frame.width, height: frame.height, size: 48,
                  backing: .init(form: "plate", padding: 0, color: "#111827"), rule: .init(edge: "leading", weight: 8)),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        let drawn = try render(slide, picture: overPicture ? url : nil, frames: { reports = $0 }, theme: parchment)
        // Behind the words, on the dark plate, the brown gave way.
        #expect(reports.first?.accent != parchment.accentColor)
        let rule = try #require(drawn.bounds(of: parchment.accentColor, tolerance: 12))
        #expect(rule.maxX < frame.minX * 1_600 && rule.width <= 9 && rule.height > 40, "\(rule)")
    }

    /// A plate whose frame has shown nothing yet draws no cover, so its
    /// frame reports none and the slide's treatment isn't its (record 0071).
    @Test func aPlateNotYetShownReportsNoCover() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .body, text: "First, over the dark.", frame: "a"),
            .init(kind: .body, text: "Then, on a plate.", frame: "b"),
        ], reveal: .stepwise, composition: .init(frames: [
            .init(name: "a", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 40),
            .init(name: "b", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 40,
                  backing: .init(form: "plate", color: "#1D2A44")),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        var slideWide: LampPresentationBackdrop.Treatment?
        _ = try render(slide, picture: url, step: 0, frames: { reports = $0 }, backdrop: { slideWide = $0 })
        #expect(reports.first { $0.name == "b" }?.cover == 0)
        #expect(try #require(slideWide).drawnOpacity < 1)
        _ = try render(slide, picture: url, step: 1, frames: { reports = $0 })
        #expect(reports.first { $0.name == "b" }?.cover == 1)
    }

    /// A shade whose words are all to come lays no cover yet, so the
    /// slide's treatment is the shown frame's, not its (Codex).
    @Test func aShadeNotYetShownIsNotTheSlidesTreatment() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        let slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .body, text: "First, over the dark.", frame: "a"),
            .init(kind: .body, text: "Then, over the light.", frame: "b"),
        ], reveal: .stepwise, composition: .init(frames: [
            .init(name: "a", x: 0.06, y: 0.3, width: 0.35, height: 0.3, size: 40),
            .init(name: "b", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 40, backing: .init(form: "shade")),
        ]))
        var reports: [LampPresentationFrameTreatment] = []
        var slideWide: LampPresentationBackdrop.Treatment?
        _ = try render(slide, picture: url, step: 0, frames: { reports = $0 }, backdrop: { slideWide = $0 })
        let shown = try #require(reports.first { $0.name == "a" })
        #expect(try #require(slideWide) == shown.treatment)
    }

    /// A frame naming an ink Lamp can't read takes the slide's own; the
    /// report says it was the slide's that was turned down (record 0071).
    @Test func anUnknownInkReportsTheSlidesInheritedInk() throws {
        let url = try halves()
        defer { try? FileManager.default.removeItem(at: url) }
        var slide = LampPresentationSlide(layout: .titleAndBody, blocks: [
            Self.picture,
            .init(kind: .title, text: "Light", frame: "f"),
        ], composition: .init(frames: [
            .init(name: "f", x: 0.59, y: 0.3, width: 0.35, height: 0.3, size: 48, ink: "silver"),
        ]))
        // A mid-grey, which reads on neither of the theme's grounds, so no
        // cover makes it read.
        slide.theme = .init(foregroundColor: "#7A7A7A")
        var reports: [LampPresentationFrameTreatment] = []
        _ = try render(slide, picture: url, frames: { reports = $0 })
        let report = try #require(reports.first)
        #expect(report.askedInk == "silver" && report.inheritedInk == "#7A7A7A" && report.inkOverruled)
    }
}

#endif
