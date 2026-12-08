#if canImport(SwiftUI)
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import LampCore

/// Reads a picture as a slide will show it behind its words.
///
/// The canvas fills the slide with the picture, cropping what overflows
/// around the picture's focus, so the sampler crops the same way before it
/// looks (`LampPresentationFocus.shown`), and reads the picture in the tint
/// the slide draws it in, softened or not as the canvas draws it.
enum LampPresentationBackdropSampler {
    /// Cells across a widescreen slide, ten design units each — a little
    /// more than one stroke of a 48-unit heading.
    static let widescreenColumns = 160
    static let rows = 90
    /// Samples along each side of a cell, read softened. The darkest and
    /// lightest are taken from these, each already an average of the pixels
    /// under it, so a single noisy pixel does not count as a highlight: the
    /// blur has already spread it, as the canvas spreads it under the words.
    static let samplesPerCell = 3
    /// The design's width in units, across which the softening's radius is
    /// measured.
    static func designWidth(_ aspectRatio: LampPresentationAspectRatio) -> Double {
        aspectRatio == .widescreen ? 1_600 : 1_200
    }

    /// `image` read as the slide shows it: `softened` blurred by
    /// `LampPresentationBackdrop.softening`, as the canvas lays it under the
    /// words, nine samples a cell; else as it is
    /// (`unsoftened(_:shown:columns:)`).
    static func backdrop(
        from image: CGImage,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus? = nil,
        softened: Bool = true,
        ground: LampPresentationColor? = nil
    ) -> LampPresentationBackdrop? {
        let columns = aspectRatio == .widescreen
            ? widescreenColumns
            : widescreenColumns * 3 / 4
        // The part of the picture the slide shows, measured from its top.
        let shown = LampPresentationFocus.shown(
            in: CGSize(width: image.width, height: image.height),
            frameRatio: aspectRatio.ratio,
            focus: focus
        )
        guard softened else { return unsoftened(image, shown: shown, columns: columns, ground: ground) }
        // What shows through a transparent picture is the slide's ground,
        // as the canvas draws it there (Codex, round 2 on item 8).
        let image = ground.flatMap { Self.laid(image, over: $0) } ?? image
        let perSide = samplesPerCell
        let width = columns * perSide
        let height = rows * perSide

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        context.interpolationQuality = .high
        // The words are drawn over the picture blurred by
        // `LampPresentationBackdrop.softening`, so it is read blurred as well.
        let picture = Self.softened(image, radius: LampPresentationBackdrop.softening * shown.width / designWidth(aspectRatio)) ?? image
        // Scale the whole picture so that the shown part lands exactly on the
        // bitmap; Core Graphics clips the rest.
        let scaleX = Double(width) / shown.width
        let scaleY = Double(height) / shown.height
        context.draw(
            picture,
            in: CGRect(
                x: -shown.minX * scaleX,
                y: -(Double(image.height) - shown.maxY) * scaleY,
                width: Double(image.width) * scaleX,
                height: Double(image.height) * scaleY
            )
        )

        // The bitmap's first row in memory is the top of the picture.
        // Every sample, cell by cell, for a wash to choose from again.
        var samples: [UInt8] = []
        samples.reserveCapacity(columns * rows * perSide * perSide * 3)
        let cells = Self.extremes(
            of: pixels, bytesPerRow: bytesPerRow, columns: columns,
            spans: { column, row in (column * perSide..<(column + 1) * perSide, row * perSide..<(row + 1) * perSide) },
            keeping: &samples
        )
        // Kept as each cell's tones too, for a cover to be judged over.
        return LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
            .keeping(.init(perCell: perSide * perSide, rgb: samples))
    }

    /// `image` read as it is drawn unsoftened, a design's still (record
    /// 0128): at its own pixels, never scaled, each cell's darkest and
    /// lightest over every pixel of the shown part that the cell touches.
    /// Nothing is spread under the words, so a hairline or a grain a pixel
    /// wide is drawn there as it is, at whatever size the screen shows it,
    /// and is read so. Read at the design's 1,600 units, a 1,920-pixel
    /// still's hairline was averaged away (Codex, round 1 on item 8); nine
    /// averages read an engraving's black lines on white as a grey that
    /// neither is. No samples are kept: a picture read unsoftened is never
    /// washed (`BackdropLook.Under.unsoftened`).
    /// What shows through a transparent part is `ground`, the slide's, as
    /// the canvas draws the picture over it; black where none is given.
    static func unsoftened(
        _ image: CGImage, shown: CGRect, columns: Int, ground: LampPresentationColor? = nil
    ) -> LampPresentationBackdrop? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, shown.width > 0, shown.height > 0 else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        if let ground {
            context.setFillColor(CGColor(srgbRed: ground.red, green: ground.green, blue: ground.blue, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // The pixels a span of the shown part touches: each from the one its
        // start lies in to the one its end lies in, one at least, inside the
        // picture.
        // Two pixels past each side as well: a still drawn at another size
        // blends pixels across a cell's edge into it, so its corners bound
        // what the resize filter reaches, not only its own pixels (Codex,
        // round 9 on item 8).
        let apron = 2
        func span(_ index: Int, of count: Int, from start: Double, across length: Double, limit: Int) -> Range<Int> {
            let low = start + length * Double(index) / Double(count)
            let high = start + length * Double(index + 1) / Double(count)
            let first = min(max(Int(low.rounded(.down)) - apron, 0), limit - 1)
            let last = min(max(Int(high.rounded(.up)) + apron, first + 1), limit)
            return first..<last
        }
        var unkept: [UInt8] = []
        let cells = Self.extremes(
            of: pixels, bytesPerRow: bytesPerRow, columns: columns,
            spans: { column, row in
                (span(column, of: columns, from: shown.minX, across: shown.width, limit: width),
                 span(row, of: rows, from: shown.minY, across: shown.height, limit: height))
            },
            keeping: &unkept, keeps: false
        // Read as its corners, covered or not: a still drawn at another
        // size blends neighbouring pixels in sRGB, and a blend of two
        // pixels can read worse than either (alternating `#FF0000` and
        // `#009500` pass 5.25:1 against black; their half blend 2.92:1).
        // Every blend of a cell's pixels lies within its per-channel
        // corners, so they bound what any size draws, and a cell reads the
        // same covered or not (Codex, round 8 on item 8).
        ).map { cell in
            LampPresentationBackdrop.Cell(darkest: cell.floor, lightest: cell.ceiling, floor: cell.floor, ceiling: cell.ceiling)
        }
        return LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
    }

    /// Each cell's darkest and lightest by WCAG luminance, the first of a
    /// tie, over the pixels `spans` gives it, row by row from the top left;
    /// each pixel kept in `samples` where `keeps`.
    private static func extremes(
        of pixels: [UInt8], bytesPerRow: Int, columns: Int,
        spans: (Int, Int) -> (Range<Int>, Range<Int>),
        keeping samples: inout [UInt8], keeps: Bool = true
    ) -> [LampPresentationBackdrop.Cell] {
        // Each byte's share of WCAG luminance, as `LampPresentationColor`
        // works it, made once.
        let linear = (0..<256).map { byte -> Double in
            let channel = Double(byte) / 255
            return channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        func color(_ offset: Int) -> LampPresentationColor {
            .init(red: Double(pixels[offset]) / 255, green: Double(pixels[offset + 1]) / 255, blue: Double(pixels[offset + 2]) / 255)
        }
        var cells: [LampPresentationBackdrop.Cell] = []
        cells.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let (xs, ys) = spans(column, row)
                var darkest = (offset: 0, luminance: Double.infinity)
                var lightest = (offset: 0, luminance: -Double.infinity)
                // Each channel's least and most: the corners a cover is
                // judged by (record 0131, amended).
                var floor: (UInt8, UInt8, UInt8) = (255, 255, 255)
                var ceiling: (UInt8, UInt8, UInt8) = (0, 0, 0)
                for y in ys {
                    for x in xs {
                        let offset = y * bytesPerRow + x * 4
                        if keeps { samples.append(contentsOf: pixels[offset..<(offset + 3)]) }
                        let (r, g, b) = (pixels[offset], pixels[offset + 1], pixels[offset + 2])
                        floor = (min(floor.0, r), min(floor.1, g), min(floor.2, b))
                        ceiling = (max(ceiling.0, r), max(ceiling.1, g), max(ceiling.2, b))
                        let luminance = 0.2126 * linear[Int(r)] + 0.7152 * linear[Int(g)] + 0.0722 * linear[Int(b)]
                        if luminance < darkest.luminance { darkest = (offset, luminance) }
                        if luminance > lightest.luminance { lightest = (offset, luminance) }
                    }
                }
                func corner(_ channels: (UInt8, UInt8, UInt8)) -> LampPresentationColor {
                    .init(red: Double(channels.0) / 255, green: Double(channels.1) / 255, blue: Double(channels.2) / 255)
                }
                cells.append(.init(
                    darkest: color(darkest.offset), lightest: color(lightest.offset), floor: corner(floor), ceiling: corner(ceiling)
                ))
            }
        }
        return cells
    }

    /// The context the blur is drawn through.
    ///
    /// Made once and kept: a `CIContext` compiles its kernels and claims its
    /// drawing resources as it is created, which measured 8 to 15 ms against
    /// 1 ms for the blur itself. One per picture made opening a deck pay that
    /// cost for nothing.
    private static let softeningContext = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
    ])

    /// `image` blurred by `radius` pixels, the edges held rather than faded
    /// to transparent, as SwiftUI's opaque blur holds them.
    static func softened(_ image: CGImage, radius: Double) -> CGImage? {
        guard radius > 0 else { return image }
        let input = CIImage(cgImage: image)
        let blurred = input
            .clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .cropped(to: input.extent)
        return softeningContext.createCGImage(blurred, from: input.extent)
    }

    /// `image` drawn over `ground`, opaque.
    static func laid(_ image: CGImage, over ground: LampPresentationColor) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: ground.red, green: ground.green, blue: ground.blue, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// The longest side an unsoftened read takes a picture at: its own up to
    /// twice `render_design`'s widescreen width, 3,840 pixels, so a design's
    /// still is read at its own pixels, and an imported picture of 12,000
    /// by 8,000 isn't decoded and copied whole, some 700 MB, to be read
    /// (Codex, round 2 on item 8). Above it the picture is read scaled down.
    static let largestUnsoftenedSide = 3_840

    /// The longest side an unsoftened read takes a picture whose own longest
    /// side is `longest` at.
    static func unsoftenedReadSize(_ longest: Int) -> Int {
        min(longest, largestUnsoftenedSide)
    }

    /// Reads the file at `url` upright as it will be drawn, over `ground`
    /// where it is transparent: softened, small enough to be quick, since
    /// the blur takes out what a smaller copy would lose; unsoftened, at its
    /// own size up to `largestUnsoftenedSide`, so a hairline is read at the
    /// pixels it is drawn with.
    static func backdrop(
        at url: URL,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus? = nil,
        tint: LampPresentationImageTint? = nil,
        theme: LampPresentationTheme? = nil,
        movesTinted: Bool = true,
        softened: Bool = true,
        ground: LampPresentationColor? = nil
    ) -> LampPresentationBackdrop? {
        guard LampPresentationAssetOpening.mayOpen(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: softened ? 1_440 : unsoftenedReadSize(ownSize(of: source)),
                  ] as CFDictionary
              )
        else { return nil }
        let shown = theme.flatMap { LampPresentationTint.tinted(image, tint, theme: $0) } ?? image
        var read = backdrop(from: shown, aspectRatio: aspectRatio, focus: focus, softened: softened, ground: ground)
        // The greys a video may show, drawn in the same tint where it plays
        // in it (record 0072); a streamed clip plays untinted.
        read?.greyTint = movesTinted ? theme.flatMap { LampPresentationBackdrop.GreyTint(tint, theme: $0) } : nil
        return read
    }

    /// The longest side of the picture in `source`: read at it, the picture
    /// is read whole, never scaled.
    private static func ownSize(of source: CGImageSource) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return max(width, height, 1)
    }
}

#endif
