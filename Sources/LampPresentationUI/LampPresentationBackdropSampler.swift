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
/// the slide draws it in.
enum LampPresentationBackdropSampler {
    /// Cells across a widescreen slide, about ten design units each — a little
    /// more than one stroke of a 48-unit heading.
    static let widescreenColumns = 160
    static let rows = 90
    /// Samples along each side of a cell. The darkest and lightest are taken
    /// from these, each already an average of the pixels under it, so a single
    /// noisy pixel does not count as a highlight.
    static let samplesPerCell = 3

    static func backdrop(
        from image: CGImage,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus? = nil
    ) -> LampPresentationBackdrop? {
        let columns = aspectRatio == .widescreen
            ? widescreenColumns
            : widescreenColumns * 3 / 4
        let width = columns * samplesPerCell
        let height = rows * samplesPerCell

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
        // The words are drawn over the picture blurred by
        // `LampPresentationBackdrop.softening`, so it is read blurred as well.
        let designWidth = aspectRatio == .widescreen ? 1_600.0 : 1_200.0
        let picture = softened(
            image,
            radius: LampPresentationBackdrop.softening * shown.width / designWidth
        ) ?? image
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
        // Every sample, cell by cell, for a wash to choose from again.
        var samples: [UInt8] = []
        samples.reserveCapacity(columns * rows * samplesPerCell * samplesPerCell * 3)
        for row in 0..<rows {
            for column in 0..<columns {
                var darkest: (LampPresentationColor, Double)?
                var lightest: (LampPresentationColor, Double)?
                for dy in 0..<samplesPerCell {
                    for dx in 0..<samplesPerCell {
                        let x = column * samplesPerCell + dx
                        let y = row * samplesPerCell + dy
                        let offset = y * bytesPerRow + x * 4
                        samples.append(contentsOf: pixels[offset..<(offset + 3)])
                        let color = LampPresentationColor(
                            red: Double(pixels[offset]) / 255,
                            green: Double(pixels[offset + 1]) / 255,
                            blue: Double(pixels[offset + 2]) / 255
                        )
                        let luminance = color.luminance
                        if darkest.map({ luminance < $0.1 }) ?? true { darkest = (color, luminance) }
                        if lightest.map({ luminance > $0.1 }) ?? true { lightest = (color, luminance) }
                    }
                }
                cells.append(.init(darkest: darkest!.0, lightest: lightest!.0))
            }
        }
        var backdrop = LampPresentationBackdrop(columns: columns, rows: rows, cells: cells)
        backdrop.samples = .init(perCell: samplesPerCell * samplesPerCell, rgb: samples)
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

    /// Reads the file at `url` small enough to be quick, upright as it will
    /// be drawn.
    static func backdrop(
        at url: URL,
        aspectRatio: LampPresentationAspectRatio,
        focus: LampPresentationFocus? = nil,
        tint: LampPresentationImageTint? = nil,
        theme: LampPresentationTheme? = nil,
        movesTinted: Bool = true
    ) -> LampPresentationBackdrop? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(
                  source,
                  0,
                  [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1_440,
                  ] as CFDictionary
              )
        else { return nil }
        let shown = theme.flatMap { LampPresentationTint.tinted(image, tint, theme: $0) } ?? image
        var read = backdrop(from: shown, aspectRatio: aspectRatio, focus: focus)
        // The greys a video may show, drawn in the same tint where it plays
        // in it (record 0072); a streamed clip plays untinted.
        read?.greyTint = movesTinted ? theme.flatMap { LampPresentationBackdrop.GreyTint(tint, theme: $0) } : nil
        return read
    }
}
