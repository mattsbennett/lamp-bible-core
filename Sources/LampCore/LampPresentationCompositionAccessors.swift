#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// What an editor reads of a composed slide to show its frames and offer
/// their choices: where a block is drawn, where a frame stands, and the
/// colours a frame may name. Asked here so Slide Studio doesn't work any of
/// them out for itself (record 0058's "what a slide draws is asked in one
/// place").
extension LampPresentationComposedPlan {
    /// Where a block of the slide is drawn.
    public enum Home: Equatable, Sendable {
        /// In the drawn frame of this name: the one it names, or the one it
        /// joined; or, for the picture beside the words, the frame holding
        /// it (record 0080).
        case frame(String)
        /// At the slide's foot, as the credit of the picture behind it.
        case credit
        /// Behind the slide's words, as its picture.
        case behind
        /// Nowhere: a picture or chart beside the words that no frame
        /// holds, a second picture behind them, words with no text, or a
        /// block the slide doesn't hold.
        case undrawn
    }

    /// Where the block `blockID` is drawn.
    public func home(of blockID: String) -> Home {
        if let placed = frames.first(where: { $0.drawn.contains { $0.id == blockID } }) {
            return .frame(placed.id)
        }
        if credit?.id == blockID { return .credit }
        if background?.id == blockID { return .behind }
        return .undrawn
    }
}

extension LampPresentationFrame {
    /// The frame as a rectangle in fractions of the slide from its top left,
    /// as it is stored; nil where its place can't be read (`hasValidGeometry`).
    public var unitRect: CGRect? {
        guard hasValidGeometry, let x, let y, let width, let height else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

extension LampPresentationTheme {
    /// Every name a frame's `ink` or a backing's `color` may give for one of
    /// this theme's colours: the foreground, the ground, the accent, then
    /// each highlight's, by name. Each resolves by `frameColor(_:)` to that
    /// colour, so a highlight named like one of the first three, or spelled
    /// as a hex colour, is left out: the name means something else there.
    public var frameColorNames: [String] {
        Self.frameColorNames + (highlights ?? [:]).keys
            .filter { !Self.frameColorNames.contains($0) && !Self.isFrameHex($0) }
            .sorted()
    }
}
