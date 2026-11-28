import CoreGraphics
import Foundation

/// An sRGB colour as a deck stores it and a screen blends it: each channel
/// gamma-encoded, from 0 to 1.
public struct LampPresentationColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Six-digit hex, with or without a leading `#`.
    public init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let rgb = UInt64(value, radix: 16) else { return nil }
        self.init(
            red: Double((rgb >> 16) & 0xff) / 255,
            green: Double((rgb >> 8) & 0xff) / 255,
            blue: Double(rgb & 0xff) / 255
        )
    }

    /// WCAG relative luminance.
    public var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast between two colours, from 1 to 21.
    public static func contrast(_ first: Self, _ second: Self) -> Double {
        let a = first.luminance
        let b = second.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This colour with `other` laid over it at `opacity`, blended channel by
    /// channel as SwiftUI composites in sRGB.
    public func under(_ other: Self, opacity: Double) -> Self {
        .init(
            red: red + (other.red - red) * opacity,
            green: green + (other.green - green) * opacity,
            blue: blue + (other.blue - blue) * opacity
        )
    }
}

/// What a picture behind a slide is like where the words fall, and what it
/// takes to read them over it.
///
/// The picture is divided into cells, each a little larger than a stroke of
/// body type, and each remembers the darkest and the lightest colour inside
/// it. An engraving's black lines on white paper are then two colours to read
/// against, not one mid-grey average that either colour of text would pass.
public struct LampPresentationBackdrop: Equatable, Sendable {
    /// One cell: the darkest and the lightest of the picture within it.
    public struct Cell: Equatable, Sendable {
        public var darkest: LampPresentationColor
        public var lightest: LampPresentationColor

        public init(darkest: LampPresentationColor, lightest: LampPresentationColor) {
            self.darkest = darkest
            self.lightest = lightest
        }
    }

    /// How a slide's words are drawn over its picture.
    public struct Treatment: Equatable, Sendable {
        /// The colour of the words: one of the theme's two ground colours.
        public var text: String
        /// Citations and rules: the theme's accent while it still reads over
        /// the picture, and otherwise the text colour.
        public var accent: String
        /// Each of the theme's highlights by name, held to the accent's rule:
        /// its own colour while it still reads, and otherwise the text colour.
        public var highlights: [String: String]
        /// What the picture is darkened or lightened with behind the words:
        /// the theme's other ground colour.
        public var scrim: String
        /// From 0, where the picture is left alone, to 1, where it is hidden:
        /// the most any of the slide's words needs.
        public var scrimOpacity: Double
        /// What each region the treatment was asked about needs, in the order
        /// they were given. A credit in a dark corner of the picture is
        /// covered as much as it needs there, without the scrim behind the
        /// title growing to match.
        public var scrimOpacities: [Double]
        /// The contrast every block of words keeps over at least `coverage`
        /// of what lies behind it, once the scrim is laid: the least of them.
        public var contrast: Double
        /// Whether the colours are the ones a `Preference` asked for. False
        /// where none was asked, and where Lamp overruled one that would not
        /// read (record 0064).
        public var usedPreferred: Bool

        public init(
            text: String,
            accent: String,
            highlights: [String: String] = [:],
            scrim: String,
            scrimOpacity: Double,
            scrimOpacities: [Double] = [],
            contrast: Double,
            usedPreferred: Bool = false
        ) {
            self.text = text
            self.accent = accent
            self.highlights = highlights
            self.scrim = scrim
            self.scrimOpacity = scrimOpacity
            self.scrimOpacities = scrimOpacities
            self.contrast = contrast
            self.usedPreferred = usedPreferred
        }

    }

    /// Colours an author asks for, which Lamp uses only where they read
    /// (record 0064): a composed slide's frame's `ink` and its backing's
    /// `color`, each `#RRGGBB`.
    public struct Preference: Equatable, Hashable, Sendable {
        /// The words' colour. Absent, the theme's ground that reads more on
        /// `scrim`.
        public var ink: String?
        /// What the picture is covered with. Absent, the theme's ground that
        /// contrasts more with `ink`.
        public var scrim: String?
        /// A plate, which may cover the picture wholly.
        public var solid: Bool

        public init(ink: String? = nil, scrim: String? = nil, solid: Bool = false) {
            self.ink = ink
            self.scrim = scrim
            self.solid = solid
        }

        /// The ink and scrim asked for, each settled against the theme, or
        /// nil where neither is a colour.
        func resolved(in theme: LampPresentationTheme) -> (ink: String, scrim: String)? {
            let foreground = theme.foregroundColor
            let background = theme.backgroundColor
            func contrast(_ a: String, _ b: String) -> Double {
                guard let a = LampPresentationColor(hex: a), let b = LampPresentationColor(hex: b) else { return 0 }
                return LampPresentationColor.contrast(a, b)
            }
            let ink = ink.flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
            let scrim = scrim.flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
            switch (ink, scrim) {
            case let (ink?, scrim?): return (ink, scrim)
            case let (ink?, nil):
                return (ink, contrast(ink, foreground) > contrast(ink, background) ? foreground : background)
            case let (nil, scrim?):
                return (contrast(foreground, scrim) >= contrast(background, scrim) ? foreground : background, scrim)
            case (nil, nil): return nil
            }
        }
    }

    /// What every word on a slide is held to: WCAG's level for body text,
    /// which is also what the deck validator asks of a theme.
    public static let targetContrast = 4.5
    /// What an accent must keep to stay the accent, as for a theme.
    public static let accentContrast = 3.0
    /// The share of the picture behind each block of words that must meet
    /// the target. A glint or a candle flame under one letter should not
    /// darken a whole title.
    ///
    /// It is counted block by block. Counted over every block together, a
    /// small one — a citation, the picture's credit — could fall entirely
    /// within the share forgiven and be left unreadable while the slide as a
    /// whole passed.
    public static let coverage = 0.95
    /// How far the picture is blurred behind the words, in design units: the
    /// radius of the blur the canvas lays under the scrim, which the sampler
    /// applies before it reads the picture so that what it measures is what
    /// the words are drawn over.
    ///
    /// Contrast alone did not make a painting readable behind a verse. A
    /// crowd, a colonnade or a shoreline has edges as fine as a letter's
    /// strokes, and those edges compete with the letters even where every
    /// cell reaches the target. Four units, a little more than a stroke of
    /// body type, takes that detail out from behind the words while the
    /// picture keeps its colours and the shapes of what it shows. Eight read
    /// little better and left the picture a blur behind most of a title
    /// slide.
    public static let softening = 4.0

    public let columns: Int
    public let rows: Int
    /// Row by row from the top left.
    public let cells: [Cell]

    public init(columns: Int, rows: Int, cells: [Cell]) {
        precondition(columns > 0 && rows > 0 && cells.count == columns * rows)
        self.columns = columns
        self.rows = rows
        self.cells = cells
    }

    /// A picture of one colour throughout, for tests and placeholders.
    public static func uniform(_ color: LampPresentationColor, columns: Int = 16, rows: Int = 9) -> Self {
        .init(
            columns: columns,
            rows: rows,
            cells: Array(repeating: .init(darkest: color, lightest: color), count: columns * rows)
        )
    }

    /// The cells under `regions`, each given as a fraction of the slide from
    /// its top left. A cell is counted once however many regions cover it.
    func cells(under regions: [CGRect]) -> [Cell] {
        var indices = Set<Int>()
        for region in regions where !region.isNull && !region.isEmpty {
            let clipped = region.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !clipped.isNull, !clipped.isEmpty else { continue }
            let first = (
                column: max(Int((clipped.minX * Double(columns)).rounded(.down)), 0),
                row: max(Int((clipped.minY * Double(rows)).rounded(.down)), 0)
            )
            let last = (
                column: min(Int((clipped.maxX * Double(columns)).rounded(.up)), columns) - 1,
                row: min(Int((clipped.maxY * Double(rows)).rounded(.up)), rows) - 1
            )
            guard first.column <= last.column, first.row <= last.row else { continue }
            for row in first.row...last.row {
                for column in first.column...last.column {
                    indices.insert(row * columns + column)
                }
            }
        }
        return indices.sorted().map { cells[$0] }
    }

    /// The contrast `ink` keeps over `coverage` of `cells`, with `scrim` laid
    /// over them at `opacity`.
    static func contrast(
        of ink: LampPresentationColor,
        over cells: [Cell],
        scrim: LampPresentationColor,
        opacity: Double
    ) -> Double {
        guard !cells.isEmpty else { return .infinity }
        // The ink is the same against every cell, and luminance is most of
        // the cost of a search that reads every cell a dozen times.
        let inkLuminance = ink.luminance
        func ratio(_ color: LampPresentationColor) -> Double {
            let luminance = color.luminance
            return (max(inkLuminance, luminance) + 0.05) / (min(inkLuminance, luminance) + 0.05)
        }
        let ratios = cells.map { cell in
            min(
                ratio(cell.darkest.under(scrim, opacity: opacity)),
                ratio(cell.lightest.under(scrim, opacity: opacity))
            )
        }
        .sorted()
        let index = min(Int((Double(ratios.count) * (1 - coverage)).rounded(.down)), ratios.count - 1)
        return ratios[index]
    }

    /// The least scrim that lets `ink` reach the target over `cells`.
    ///
    /// Laying more of the scrim always helps, because the scrim is the ground
    /// the ink was chosen against, so the search can halve its way there. It
    /// stops at hundredths: finer than anyone can see, and steady enough that
    /// a redraw never flickers between two answers.
    static func leastScrim(
        for ink: LampPresentationColor,
        over cells: [Cell],
        scrim: LampPresentationColor
    ) -> Double {
        let target = targetContrast
        if contrast(of: ink, over: cells, scrim: scrim, opacity: 0) >= target { return 0 }
        if contrast(of: ink, over: cells, scrim: scrim, opacity: 1) < target { return 1 }
        var low = 0.0
        var high = 1.0
        while high - low > 0.001 {
            let middle = (low + high) / 2
            if contrast(of: ink, over: cells, scrim: scrim, opacity: middle) >= target {
                high = middle
            } else {
                low = middle
            }
        }
        return min((high * 100).rounded(.up) / 100, 1)
    }

    /// How to draw words in `regions` of this picture in `theme`, each region
    /// being one block of words.
    ///
    /// The words take whichever of the theme's two ground colours needs less
    /// of the picture covered to be read, and the scrim is the other one. A
    /// dark theme over a pale photograph is set in its dark colour rather
    /// than drowning the picture in black, and the reverse.
    ///
    /// Each region is covered as much as its own words need, so every block
    /// reaches the target over `coverage` of what lies behind it.
    ///
    /// For a picture that moves, `regions` is every block at each of
    /// `moments`: all the blocks at the first, then all at the next. Each
    /// block is covered as much as its worst moment needs, and the colours
    /// are chosen, and an accent kept, only where they read at every moment
    /// under that cover. `scrimOpacities` then has one entry a block.
    ///
    /// `overAnything` is for a picture whose later look is not known, a
    /// video: each block is also judged over a moment where anything at all
    /// lies behind it, every grey from black to white in steps fine enough
    /// that none between is far from one judged, so the words read whatever
    /// a frame shows and never change colour as it plays.
    ///
    /// `preferred` is an author's ink and scrim (record 0064). They are used
    /// where the ink reaches the target against the scrim itself and the
    /// words reach it at a cover short of hiding the picture, or with a
    /// plate (`solid`) at any cover; otherwise Lamp's own choice stands, and
    /// `usedPreferred` says so.
    public func treatment(
        for regions: [CGRect],
        theme: LampPresentationTheme,
        moments: Int = 1,
        overAnything: Bool = false,
        preferred: Preference? = nil
    ) -> Treatment {
        let moments = moments > 0 && regions.count % moments == 0 ? moments : 1
        let blockCount = regions.count / moments
        let foreground = LampPresentationColor(hex: theme.foregroundColor)
            ?? .init(red: 1, green: 1, blue: 1)
        let ground = LampPresentationColor(hex: theme.backgroundColor)
            ?? .init(red: 0, green: 0, blue: 0)
        var blocks = regions.map { cells(under: [$0]) }
        if overAnything, blockCount > 0 {
            // Nineteen, so the share of a block the target forgives
            // (`coverage`) forgives none of them.
            let anything = (0...18).map { step in
                let grey = Double(step) / 18
                let color = LampPresentationColor(red: grey, green: grey, blue: grey)
                return Cell(darkest: color, lightest: color)
            }
            blocks += Array(repeating: anything, count: blockCount)
        }

        struct Option {
            var ink: LampPresentationColor
            var inkHex: String
            var scrim: LampPresentationColor
            var scrimHex: String
            var opacities: [Double]
            var contrast: Double
            var most: Double { opacities.max() ?? 0 }
            var total: Double { opacities.reduce(0, +) }
        }
        func option(
            _ ink: LampPresentationColor, _ inkHex: String, _ scrim: LampPresentationColor, _ scrimHex: String
        ) -> Option {
            let each = blocks.map { Self.leastScrim(for: ink, over: $0, scrim: scrim) }
            // A block's cover is laid at every moment, so it must read at
            // every one: at least the worst moment's own, and raised from
            // there until all of them do. A cover can lower the contrast of
            // a detail the words read against without one, as a pale scrim
            // does a black line under grey words, so the worst moment's
            // alone is not enough.
            let opacities = (0..<blockCount).map { block -> Double in
                let moments = Array(stride(from: block, to: each.count, by: max(blockCount, 1)))
                var opacity = moments.map { each[$0] }.max() ?? 0
                guard moments.count > 1 else { return opacity }
                while opacity < 1, moments.contains(where: {
                    Self.contrast(of: ink, over: blocks[$0], scrim: scrim, opacity: opacity) < Self.targetContrast
                }) {
                    opacity = min(((opacity * 100).rounded() + 1) / 100, 1)
                }
                return opacity
            }
            let drawn = blocks.indices.map { opacities[$0 % max(blockCount, 1)] }
            let contrasts = zip(blocks, drawn).map { cells, opacity in
                Self.contrast(of: ink, over: cells, scrim: scrim, opacity: opacity)
            }
            return Option(
                ink: ink,
                inkHex: inkHex,
                scrim: scrim,
                scrimHex: scrimHex,
                opacities: opacities,
                contrast: contrasts.min() ?? .infinity
            )
        }
        let options = [
            option(foreground, theme.foregroundColor, ground, theme.backgroundColor),
            option(ground, theme.backgroundColor, foreground, theme.foregroundColor),
        ]
        // Less covered wins — first where it is covered most, then over all;
        // where both leave the picture alone, the one that reads more clearly.
        // The theme's own foreground wins a tie, so a slide looks like the
        // rest of its deck when it can.
        let lamps = options.dropFirst().reduce(options[0]) { best, next in
            if next.most < best.most { return next }
            if next.most == best.most && next.total < best.total { return next }
            if next.most == best.most && next.total == best.total
                && next.contrast > best.contrast + 0.5 { return next }
            return best
        }
        // An author's colours are checked, never trusted: the ink must read
        // on the scrim itself, and the words over the picture short of
        // hiding it, unless the author asked for a plate.
        let asked = preferred?.resolved(in: theme).flatMap { asked -> Option? in
            guard let ink = LampPresentationColor(hex: asked.ink),
                  let scrim = LampPresentationColor(hex: asked.scrim),
                  LampPresentationColor.contrast(ink, scrim) >= Self.targetContrast
            else { return nil }
            let candidate = option(ink, asked.ink, scrim, asked.scrim)
            return preferred?.solid == true || candidate.most < 1 ? candidate : nil
        }
        let chosen = asked ?? lamps

        // A colour stays itself only while every block it may be used in
        // still reads in it.
        let drawn = blocks.indices.map { chosen.opacities[$0 % max(blockCount, 1)] }
        func reading(_ hex: String) -> String {
            guard let color = LampPresentationColor(hex: hex),
                  zip(blocks, drawn).contains(where: { cells, opacity in
                      Self.contrast(of: color, over: cells, scrim: chosen.scrim, opacity: opacity)
                          < Self.accentContrast
                  })
            else { return hex }
            return chosen.inkHex
        }

        return Treatment(
            text: chosen.inkHex,
            accent: reading(theme.accentColor),
            highlights: (theme.highlights ?? [:]).mapValues(reading),
            scrim: chosen.scrimHex,
            scrimOpacity: chosen.most,
            scrimOpacities: chosen.opacities,
            contrast: chosen.contrast.isFinite ? chosen.contrast : LampPresentationColor.contrast(chosen.ink, chosen.scrim),
            usedPreferred: asked != nil
        )
    }
}
