#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// A picture replaced by another file is drawn as the new one, though the
/// replacement kept the old one's modification date, as a sync may leave it:
/// the caches of pictures and backdrops know a file by its size as well.
@MainActor
@Suite(.serialized)
struct LampPresentationAssetImageCacheTests {
    /// A PNG of one colour; `side` sets its size in bytes as well.
    private func png(red: CGFloat, blue: CGFloat, side: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: red, green: 0, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // A pattern, so the two files compress to different sizes.
        context.setFillColor(red: red, green: 0.01, blue: blue, alpha: 1)
        for step in stride(from: 0, to: side, by: 3) { context.fill(CGRect(x: step, y: step, width: 1, height: 1)) }
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The slide drawn over the picture at `assetPath`, read at its centre.
    private func centre(of slide: LampPresentationSlide, in folder: URL) throws -> (r: Int, g: Int, b: Int) {
        let canvas = LampPresentationSlideCanvas(
            slide: slide,
            style: .init(theme: LampPresentationTheme.builtIn[0], aspectRatio: .widescreen),
            assetURL: { block in block.assetPath.map { folder.appendingPathComponent($0) } }
        )
        .frame(width: 160, height: 90)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = ((image.height / 2) * image.width + image.width / 2) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }

    /// One file read softened and unsoftened is read twice, and each
    /// reading kept apart: an engraving's black lines on white read
    /// softened are a grey, and unsoftened black and white. Asked in either
    /// order, so a key that left the softening out would serve the first
    /// reading to the second.
    @Test func softenedAndUnsoftenedReadingsOfOneFileAreKeptApart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-soften-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = try #require(CGContext(
            data: nil, width: 1_600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for y in stride(from: 0, to: 900, by: 3) { context.fill(CGRect(x: 0, y: y, width: 1_600, height: 1)) }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        let theme = LampPresentationTheme.builtIn[0]
        for (index, order) in [[true, false], [false, true]].enumerated() {
            let file = folder.appendingPathComponent("engraving-\(index).png")
            try (data as Data).write(to: file)
            var readings: [LampPresentationBackdrop] = []
            for softened in order {
                let look = LampPresentationAssetImageCache.BackdropLook(theme: theme, under: softened ? .softened(wash: nil) : .unsoftened)
                let cached = try #require(LampPresentationAssetImageCache.backdrop(at: .still(file), aspectRatio: .widescreen, look: look))
                let fresh = try #require(LampPresentationBackdropSampler.backdrop(
                    at: file, aspectRatio: .widescreen, theme: theme, softened: softened
                ))
                #expect(cached == fresh, "read \(order), softened \(softened)")
                readings.append(cached)
            }
            #expect(readings[0] != readings[1], "read \(order)")
        }
    }

    @Test func aReplacementKeepingItsDateIsDrawnAsTheNewPicture() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-image-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("picture.png")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let red = try png(red: 1, blue: 0, side: 24)
        let blue = try png(red: 0, blue: 1, side: 48)
        #expect(red.count != blue.count)

        // A picture behind, with no words over it, so the centre is the
        // picture as drawn.
        let slide = LampPresentationSlide(layout: .blank, blocks: [
            .init(kind: .image, assetPath: "picture.png", altText: "P", placement: .background),
        ])
        try red.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let before = try centre(of: slide, in: folder)
        #expect(before.r > 200 && before.b < 60, "drawn red: \(before)")
        let look = LampPresentationAssetImageCache.BackdropLook(theme: LampPresentationTheme.builtIn[0])
        let redBackdrop = try #require(LampPresentationAssetImageCache.backdrop(at: .still(file), aspectRatio: .widescreen, look: look))

        try blue.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        // Seen as the main thread's kept revision is read again, a second
        // after the last look.
        await LampPresentationAssetImageCache.rereadRevisions(of: [file])
        let after = try centre(of: slide, in: folder)
        #expect(after.b > 200 && after.r < 60, "drawn blue: \(after)")

        // The backdrop the words are read over is the new picture's too.
        let backdrop = try #require(LampPresentationAssetImageCache.backdrop(at: .still(file), aspectRatio: .widescreen, look: look))
        let fresh = try #require(LampPresentationBackdropSampler.backdrop(at: file, aspectRatio: .widescreen, focus: nil, tint: nil, theme: LampPresentationTheme.builtIn[0]))
        #expect(backdrop != redBackdrop, "the backdrop read again")
        #expect(backdrop == fresh)
    }

    /// A slide drawn into a picture to keep, right after its picture was
    /// replaced, is drawn with the new one: nothing would draw a picture
    /// already taken again once the kept revision is read again. The kept
    /// revision lives an hour here, so a slide drawn as on screen still
    /// shows the old picture, however long the test takes (Codex, round 1).
    @Test func aPictureDrawnToKeepReadsItsFilesAsTheyAreNow() throws {
        try LampPresentationAssetRevisions.$lifetimeForTests.withValue(3_600) { try pictureDrawnToKeepReadsItsFilesAsTheyAreNow() }
    }

    private func pictureDrawnToKeepReadsItsFilesAsTheyAreNow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-image-now-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("picture.png")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let slide = LampPresentationSlide(layout: .blank, blocks: [
            .init(kind: .image, assetPath: "picture.png", altText: "P", placement: .background),
        ])
        try png(red: 1, blue: 0, side: 24).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let before = try centre(of: slide, in: folder)
        #expect(before.r > 200 && before.b < 60, "drawn red: \(before)")

        try png(red: 0, blue: 1, side: 48).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let kept = try centre(of: slide, in: folder)
        #expect(kept.r > 200 && kept.b < 60, "drawn from the kept revision, red: \(kept)")
        let after = try LampPresentationSlideCanvas.drawingFilesAsTheyAreNow { try centre(of: slide, in: folder) }
        #expect(after.b > 200 && after.r < 60, "drawn blue: \(after)")
    }

    /// A picture's tinted copy is kept under the revision its picture was
    /// read at: a file replaced between two reads of its revision kept the
    /// old picture's tint under the new revision, and drew it from then on
    /// (Codex, round 1 on 74bf387). The revision is read here through a
    /// stand-in, which first gives the old revision, then the new.
    @Test func aTintIsKeptUnderTheRevisionItsPictureWasReadAt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-tint-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("picture.png")
        let theme = LampPresentationTheme.builtIn[0]
        let token = UUID().uuidString
        final class Reads: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
        }
        let reads = Reads()

        // The red picture is read; the file is then replaced by the blue,
        // whose revision every later read gives.
        try png(red: 1, blue: 0, side: 24).write(to: file)
        _ = LampPresentationAssetImageCache.$readRevision.withValue({ _ in
            reads.next() == 1 ? "\(token)-red" : "\(token)-blue"
        }) {
            LampPresentationAssetImageCache.image(at: file, tint: .muted, theme: theme)
        }
        try png(red: 0, blue: 1, side: 48).write(to: file)
        let drawn = try #require(LampPresentationAssetImageCache.$readRevision.withValue({ _ in "\(token)-blue" }) {
            LampPresentationAssetImageCache.image(at: file, tint: .muted, theme: theme)
        })
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let blue = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let expected = try #require(LampPresentationTint.tinted(blue, .muted, theme: theme))
        let got = try #require(drawn.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let a = try centre(of: got)
        let b = try centre(of: expected)
        #expect(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) < 12, "the new picture's tint: \(a) against \(b)")
    }

    private func centre(of image: CGImage) throws -> (r: Int, g: Int, b: Int) {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = ((image.height / 2) * image.width + image.width / 2) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }
}

#endif
