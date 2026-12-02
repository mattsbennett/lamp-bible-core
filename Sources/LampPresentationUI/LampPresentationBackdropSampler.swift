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
    /// Samples along each side of a cell, read unsoftened: one a design
    /// unit, a cell being ten units square. Nothing is spread under the
    /// words then, so a hairline or a grain a unit wide is drawn there as it
    /// is, and is read so: a cell's darkest and lightest are taken over its
    /// hundred. Nine averages read an engraving's black lines on white as a
    /// grey that neither is.
    static let unsoftenedSamplesPerCell = 10

    /// The design's width in units, across which the softening's radius is
    /// measured and the unsoftened samples are taken one a unit.
    static func designWidth(_ aspectRatio: LampPresentationAspectRatio) -> Double {
        aspectRatio == .widescreen ? 1_600 : 1_200
    }

    /// `image` read as the slide shows it: `softened` blurred by
    /// `LampPresentationBackdrop.softening`, as the canvas lays it under the
    /// words, nine samples a cell; else as it is, one sample a design unit.
    static func backdrop(
        from image: CGImage,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus? = nil,
        softened: Bool = true
    ) -> LampPresentationBackdrop? {
        let columns = aspectRatio == .widescreen
            ? widescreenColumns
            : widescreenColumns * 3 / 4
        let perSide = softened ? samplesPerCell : unsoftenedSamplesPerCell
        let width = columns * perSide
        let height = rows * perSide

        // The part of the picture the slide shows, measured from its top.
        let shown = LampPresentationFocus.shown(
            in: CGSize(width: image.width, height: image.height),
            frameRatio: aspectRatio.ratio,
            focus: focus
        )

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
        // Softened, the words are drawn over the picture blurred by
        // `LampPresentationBackdrop.softening`, so it is read blurred as well.
        let picture = softened
            ? Self.softened(image, radius: LampPresentationBackdrop.softening * shown.width / designWidth(aspectRatio)) ?? image
            : image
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
        var cells: [LampPresentationBackdrop.Cell] = []
        cells.reserveCapacity(columns * rows)
        // Every sample, cell by cell, for a wash to choose from again; kept
        // read softened alone, nine a cell. A hundred a cell would make a
        // reading of 4 MB, and a picture read unsoftened is a design's
        // still, which is not washed; washed, its own two are.
        var samples: [UInt8] = []
        if softened { samples.reserveCapacity(columns * rows * perSide * perSide * 3) }
        // Each byte's share of WCAG luminance, as `LampPresentationColor`
        // works it, made once: a hundred samples a cell is 1.4 million.
        let linear = (0..<256).map { byte -> Double in
            let channel = Double(byte) / 255
            return channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        func color(_ offset: Int) -> LampPresentationColor {
            .init(red: Double(pixels[offset]) / 255, green: Double(pixels[offset + 1]) / 255, blue: Double(pixels[offset + 2]) / 255)
        }
        for row in 0..<rows {
            for column in 0..<columns {
                var darkest = (offset: 0, luminance: Double.infinity)
                var lightest = (offset: 0, luminance: -Double.infinity)
                for dy in 0..<perSide {
                    for dx in 0..<perSide {
                        let x = column * perSide + dx
                        let y = row * perSide + dy
                        let offset = y * bytesPerRow + x * 4
                        if softened { samples.append(contentsOf: pixels[offset..<(offset + 3)]) }
                        let luminance = 0.2126 * linear[Int(pixels[offset])] + 0.7152 * linear[Int(pixels[offset + 1])]
                            + 0.0722 * linear[Int(pixels[offset + 2])]
                        if luminance < darkest.luminance { darkest = (offset, luminance) }
                        if luminance > lightest.luminance { lightest = (offset, luminance) }
                    }
                }
                cells.append(.init(darkest: color(darkest.offset), lightest: color(lightest.offset)))
            }
        }
        var backdrop = LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
        if softened { backdrop.samples = .init(perCell: perSide * perSide, rgb: samples) }
        return backdrop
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

    /// Reads the file at `url` upright as it will be drawn: softened, small
    /// enough to be quick, since the blur takes out what a smaller copy
    /// would lose; unsoftened, large enough that the part the slide shows
    /// has a pixel for every design unit, so a hairline is not thinned
    /// into a grey before it is sampled.
    static func backdrop(
        at url: URL,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus? = nil,
        tint: LampPresentationImageTint? = nil,
        theme: LampPresentationTheme? = nil,
        movesTinted: Bool = true,
        softened: Bool = true
    ) -> LampPresentationBackdrop? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: softened
                          ? 1_440
                          : unsoftenedPixelSize(of: source, aspectRatio: aspectRatio, focus: focus),
                  ] as CFDictionary
              )
        else { return nil }
        let shown = theme.flatMap { LampPresentationTint.tinted(image, tint, theme: $0) } ?? image
        var read = backdrop(from: shown, aspectRatio: aspectRatio, focus: focus, softened: softened)
        // The greys a video may show, drawn in the same tint where it plays
        // in it (record 0072); a streamed clip plays untinted.
        read?.greyTint = movesTinted ? theme.flatMap { LampPresentationBackdrop.GreyTint(tint, theme: $0) } : nil
        return read
    }

    /// The longest side to read `source` at, upright, for the part of it
    /// the slide shows to be at least the design's width in pixels: the
    /// file's own where it is no larger.
    private static func unsoftenedPixelSize(
        of source: CGImageSource,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus?
    ) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        // Orientations 5 to 8 turn the picture a quarter.
        let turned = ((properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
        let upright = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let longest = max(upright.width, upright.height)
        guard longest > 0 else { return Int(designWidth(.widescreen)) }
        let shown = LampPresentationFocus.shown(in: upright, frameRatio: aspectRatio.ratio, focus: focus)
        guard shown.width > 0 else { return Int(longest) }
        return Int((longest * min(designWidth(aspectRatio) / shown.width, 1)).rounded(.up))
    }
}
