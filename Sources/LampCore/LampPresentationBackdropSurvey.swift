#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Where words in each of a theme's two inks need no cover over a picture,
/// and how much they need elsewhere (record 0078): the renderer's own
/// measure, read as a bound an agent can place frames by.
extension LampPresentationBackdrop {
    /// A picture surveyed for words: a grid over the slide, and for each of
    /// the theme's two inks the cover each cell needs and where none is.
    public struct Survey: Equatable, Sendable {
        /// One ink and the scrim laid behind it.
        public struct Ink: Equatable, Sendable {
            public var ink: String
            public var scrim: String
            /// From 0 to 1, a row at a time from the top, `columns` a row:
            /// the most cover words in this ink anywhere in the cell need.
            public var cover: [Double]
            /// Up to three rectangles of cells needing no cover, largest
            /// first, none overlapping, as fractions of the slide from its
            /// top left, each edge rounded inward to a ten-thousandth.
            public var clear: [CGRect]
            /// How a video's greys were judged for this ink; nil for a
            /// picture that doesn't move.
            public var moving: Moving?
        }

        /// How a video's greys were judged, as `treatment` judges them.
        public struct Moving: Equatable, Sendable {
            public enum Greys: Equatable, Sendable {
                /// Its range, where no cover is laid.
                case range(ClosedRange<Double>)
                /// Every grey: it carries no range Lamp trusts.
                case everyGreyWithoutARange
                /// Every grey its tint draws: a tint sets a range aside.
                case everyGreyTinted
            }

            public var greys: Greys
            /// Whether the greys judged are drawn in the picture's tint, as
            /// the video plays in it: every grey after tinting is not every
            /// grey untinted.
            public var tinted: Bool
            /// Cells judged against every grey though a range is read,
            /// because cover is needed there and a range holds only where
            /// none is laid.
            public var everyGreyCells: Int
            /// Under a wash, the greys its range's colours may wash to,
            /// darkest to lightest (`washedRange(of:)`, record 0111); nil
            /// without a wash or a range read.
            public var washedGreys: ClosedRange<Double>? = nil
        }

        public var columns: Int
        public var rows: Int
        public var inks: [Ink]

        /// The cells of the grid `region` (a fraction of the slide) touches,
        /// as indices into each ink's `cover`.
        public func cellIndices(under region: CGRect) -> [Int] {
            let clipped = region.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !clipped.isNull, !clipped.isEmpty else { return [] }
            let first = (max(Int((clipped.minX * Double(columns)).rounded(.down)), 0),
                         max(Int((clipped.minY * Double(rows)).rounded(.down)), 0))
            let last = (min(Int((clipped.maxX * Double(columns)).rounded(.up)), columns) - 1,
                        min(Int((clipped.maxY * Double(rows)).rounded(.up)), rows) - 1)
            guard first.0 <= last.0, first.1 <= last.1 else { return [] }
            return (first.1...last.1).flatMap { row in (first.0...last.0).map { row * columns + $0 } }
        }

        /// The most cover the cells `region` touches carry for `ink`: 0 where
        /// all are clear, and words there need none; otherwise a guide to
        /// what they need, which `treatment` decides.
        public func cover(of ink: Ink, under region: CGRect) -> Double {
            cellIndices(under: region).map { ink.cover[$0] }.max() ?? 0
        }
    }

    /// Sampler cells across and down each cell of a survey.
    public static let surveySpan = 10

    /// Surveys this picture for words in `theme`'s two inks.
    ///
    /// A bound, not the measure a block of words is judged by: `treatment`
    /// forgives `coverage` of what lies behind a block, and words fill only
    /// part of a frame, so a rect that reads over 95% can hold words that
    /// don't. Each cell takes the greatest `leastScrim` of its sampler
    /// cells, alone, so a cell clear here is clear for any words inside.
    /// Outside clear, the cover is a guide, not a bound: one cover laid
    /// across several cells can need more than any of them alone, where it
    /// brings a light cell too near an ink between the grounds.
    ///
    /// `moments` gives, for a part of the slide, the parts of the picture
    /// under it at each moment, as the canvas reads a drifting picture; each
    /// cell takes the worst. `tones` are the greys a video may show, each
    /// judged alone (`greys(in:)`), as `treatment` judges them: its range
    /// where no cover is needed, for the poster or the video, every grey in
    /// any cell where one is.
    public func survey(
        theme: LampPresentationTheme,
        moments: (CGRect) -> [CGRect] = { [$0] },
        tones: LampPresentationMovingTones? = nil
    ) -> Survey {
        let surveyColumns = max(columns / Self.surveySpan, 1)
        let surveyRows = max(rows / Self.surveySpan, 1)
        // Each cell's parts of the picture, at every moment, as sampler
        // cells: read once, for both inks. Drawn in a hair from each edge, so
        // a cell is never read as touching its neighbour's.
        let inset = 1e-9
        let parts: [Set<Int>] = (0..<(surveyColumns * surveyRows)).map { index in
            let column = index % surveyColumns, row = index / surveyColumns
            let cell = CGRect(
                x: Double(column) / Double(surveyColumns) + inset,
                y: Double(row) / Double(surveyRows) + inset,
                width: 1 / Double(surveyColumns) - 2 * inset,
                height: 1 / Double(surveyRows) - 2 * inset
            )
            return cellIndices(under: moments(cell))
        }
        let inks = Self.inkPairs(in: theme).map { pair -> Survey.Ink in
            var needs = [Double?](repeating: nil, count: cells.count)
            func need(_ index: Int) -> Double {
                if let known = needs[index] { return known }
                let found = Self.leastScrim(for: pair.ink, over: [cells[index]], scrim: pair.scrim)
                needs[index] = found
                return found
            }
            // A range holds only with nothing laid over the picture: wherever
            // any cover is laid, for the poster or for the video, the video
            // is judged over every grey, by `treatment`'s own rule
            // (`movingNeed`), the poster's cover forcing one.
            let moves = tones.map { tones in
                (free: movingNeed(for: pair.ink, scrim: pair.scrim, tones: tones, forced: false),
                 covered: movingNeed(for: pair.ink, scrim: pair.scrim, tones: tones, forced: true))
            }
            let cover = parts.map { indices -> Double in
                let own = indices.map(need).max() ?? 0
                guard let moves else { return own }
                return max(own, own > 0 ? moves.covered : moves.free)
            }
            let moving = tones.map { tones -> Survey.Moving in
                let tinted = greyTint != nil
                if let range = rangeRead(of: tones) {
                    return .init(
                        greys: .range(range), tinted: tinted, everyGreyCells: cover.filter { $0 > 0 }.count,
                        washedGreys: washedRange(of: tones)
                    )
                }
                return .init(greys: tinted && tones != .any ? .everyGreyTinted : .everyGreyWithoutARange,
                             tinted: tinted, everyGreyCells: cover.count)
            }
            return Survey.Ink(
                ink: pair.inkHex,
                scrim: pair.scrimHex,
                cover: cover,
                clear: Self.clearRects(cover, columns: surveyColumns, rows: surveyRows),
                moving: moving
            )
        }
        return Survey(columns: surveyColumns, rows: surveyRows, inks: inks)
    }

    /// Up to three of the largest rectangles of cells whose cover is 0, none
    /// overlapping, as fractions rounded inward; the first found wins a tie.
    static func clearRects(_ cover: [Double], columns: Int, rows: Int, most: Int = 3) -> [CGRect] {
        var free = cover.map { $0 == 0 }
        var found: [CGRect] = []
        while found.count < most {
            // Counts of free cells above and left of each corner.
            var sums = [Int](repeating: 0, count: (columns + 1) * (rows + 1))
            for row in 0..<rows {
                for column in 0..<columns {
                    sums[(row + 1) * (columns + 1) + column + 1] = (free[row * columns + column] ? 1 : 0)
                        + sums[row * (columns + 1) + column + 1] + sums[(row + 1) * (columns + 1) + column]
                        - sums[row * (columns + 1) + column]
                }
            }
            var best: (column: Int, row: Int, width: Int, height: Int)?
            for row in 0..<rows {
                for column in 0..<columns where free[row * columns + column] {
                    for bottom in (row + 1)...rows {
                        for right in (column + 1)...columns {
                            let count = sums[bottom * (columns + 1) + right] - sums[row * (columns + 1) + right]
                                - sums[bottom * (columns + 1) + column] + sums[row * (columns + 1) + column]
                            let area = (right - column) * (bottom - row)
                            guard count == area else { continue }
                            if area > (best.map { $0.width * $0.height } ?? 0) {
                                best = (column, row, right - column, bottom - row)
                            }
                        }
                    }
                }
            }
            guard let best else { break }
            for row in best.row..<(best.row + best.height) {
                for column in best.column..<(best.column + best.width) { free[row * columns + column] = false }
            }
            func inward(_ value: Double, up: Bool) -> Double {
                up ? (value * 10_000).rounded(.up) / 10_000 : (value * 10_000).rounded(.down) / 10_000
            }
            let minX = inward(Double(best.column) / Double(columns), up: true)
            let minY = inward(Double(best.row) / Double(rows), up: true)
            let maxX = inward(Double(best.column + best.width) / Double(columns), up: false)
            let maxY = inward(Double(best.row + best.height) / Double(rows), up: false)
            found.append(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
        }
        return found
    }
}
