import CoreGraphics
import Foundation
import LampCore

/// Measures the greys a video shows, frame by frame, as Lamp reads a
/// picture behind words (record 0072): each frame read whole through the
/// backdrop sampler, its cells' darkest and lightest kept, and the range
/// they span widened a grey step each way.
public struct LampPresentationToneMeter: Sendable {
    private var darkest = 1.0
    private var lightest = 0.0
    public private(set) var frames = 0

    public init() {}

    /// Reads `frame`, every part of it.
    public mutating func add(_ frame: CGImage) {
        guard let backdrop = LampPresentationBackdropSampler.backdrop(from: frame, aspectRatio: .widescreen, whole: true)
        else { return }
        for cell in backdrop.cells {
            darkest = min(darkest, cell.darkest.luminance)
            lightest = max(lightest, cell.lightest.luminance)
        }
        frames += 1
    }

    /// The range every frame read lies in, widened a grey step, for a file
    /// of `bytes`; nil where no frame was read.
    public func range(bytes: Int64) -> LampPresentationVideoRange? {
        guard frames > 0 else { return nil }
        return .measured(darkest: darkest, lightest: lightest, bytes: bytes)
    }
}
