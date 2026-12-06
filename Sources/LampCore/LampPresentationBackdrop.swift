#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// An sRGB colour as a deck stores it and a screen blends it: each channel
/// gamma-encoded, from 0 to 1.
public struct LampPresentationColor: Equatable, Hashable, Sendable {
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
    /// One cell: the darkest and the lightest of the picture within it,
    /// its corners, the least and the most of each channel, and, where the
    /// reading kept them, its tones.
    ///
    /// A cover or a wash mixes each channel toward its colour in sRGB, which
    /// can reorder a cell's tones by luminance: `#606060`, `#8000FF` and
    /// `#60C040` under a green cover take the purple below the grey (Codex,
    /// round 3 on item 8). The darkest and lightest are exact where nothing
    /// is laid over the picture. Under a cover, a cell whose tones are kept
    /// (a softened reading's nine) is judged by those tones covered, exactly;
    /// one without (an unsoftened reading's) by its corners covered, which
    /// bound every tone, since each channel is mixed alike and luminance
    /// rises with each (record 0131, amended; Codex, round 4 on item 8).
    public struct Cell: Equatable, Sendable {
        public var darkest: LampPresentationColor
        public var lightest: LampPresentationColor
        /// The least of each channel within it.
        public var floor: LampPresentationColor
        /// The most of each channel within it.
        public var ceiling: LampPresentationColor
        /// Its nine tones as read, three bytes of sRGB each, in the first
        /// 27 of 32; nil where none were kept. Held in the cell, not as a
        /// slice of the reading's bytes, so a cell is a plain value, copied
        /// and dropped with no reference counted: the search copies cells
        /// a dozen times a block (Codex, round 4 on item 8).
        public var tones: SIMD32<UInt8>?
        /// What lies over `tones`, in order: a wash, a plate. `darkest`,
        /// `lightest` and the corners have it laid already.
        public var laid = Laid()

        /// How many tones a cell keeps: a softened reading's nine samples.
        public static let toneCount = 9

        /// A colour laid over a cell's tones at an opacity.
        public struct Layer: Equatable, Sendable {
            public var color: LampPresentationColor
            public var opacity: Double
        }

        /// Up to two layers over a cell's tones, held in the cell: a wash
        /// and one plate are the most any reading lays.
        public struct Laid: Equatable, Sendable {
            public var first: Layer?
            public var second: Layer?

            /// These with `layer` laid over them; nil where both are taken.
            func adding(_ layer: Layer) -> Self? {
                if first == nil { return .init(first: layer, second: nil) }
                if second == nil { return .init(first: first, second: layer) }
                return nil
            }

            /// `color` with these laid over it, in order.
            func over(_ color: LampPresentationColor) -> LampPresentationColor {
                var color = color
                if let first { color = color.under(first.color, opacity: first.opacity) }
                if let second { color = color.under(second.color, opacity: second.opacity) }
                return color
            }
        }

        /// `count` tones of three bytes each from `rgb` at `start`, as a
        /// cell keeps them.
        static func tones(_ rgb: [UInt8], at start: Int) -> SIMD32<UInt8> {
            var tones = SIMD32<UInt8>()
            for index in 0..<(toneCount * 3) { tones[index] = rgb[start + index] }
            return tones
        }

        /// A cell of two tones, its corners theirs.
        public init(darkest: LampPresentationColor, lightest: LampPresentationColor) {
            self.init(
                darkest: darkest, lightest: lightest,
                floor: .init(
                    red: min(darkest.red, lightest.red), green: min(darkest.green, lightest.green),
                    blue: min(darkest.blue, lightest.blue)
                ),
                ceiling: .init(
                    red: max(darkest.red, lightest.red), green: max(darkest.green, lightest.green),
                    blue: max(darkest.blue, lightest.blue)
                )
            )
        }

        public init(
            darkest: LampPresentationColor, lightest: LampPresentationColor,
            floor: LampPresentationColor, ceiling: LampPresentationColor
        ) {
            self.darkest = darkest
            self.lightest = lightest
            self.floor = floor
            self.ceiling = ceiling
        }

        /// This cell with `color` laid over it at `opacity`, as a cover is:
        /// where its tones are kept, its extremes chosen again from them
        /// covered; else its corners covered, and its extremes those
        /// corners, since a cover can reorder its tones. A cover of nothing
        /// is no cover: the cell as it is (Codex, round 4 on item 8).
        func covered(by color: LampPresentationColor, opacity: Double) -> Self {
            guard opacity > 0 else { return self }
            let floor = floor.under(color, opacity: opacity)
            let ceiling = ceiling.under(color, opacity: opacity)
            // A third layer, which no reading lays, leaves the corners.
            guard tones != nil, let laid = laid.adding(.init(color: color, opacity: opacity)) else {
                return .init(darkest: floor, lightest: ceiling, floor: floor, ceiling: ceiling)
            }
            var cell = self
            cell.floor = floor
            cell.ceiling = ceiling
            cell.laid = laid
            var darkest = (color: floor, luminance: Double.infinity)
            var lightest = (color: ceiling, luminance: -Double.infinity)
            cell.eachTone(under: nil, opacity: 0) { tone, luminance in
                if luminance < darkest.luminance { darkest = (tone, luminance) }
                if luminance > lightest.luminance { lightest = (tone, luminance) }
            }
            cell.darkest = darkest.color
            cell.lightest = lightest.color
            return cell
        }

        /// Each of its kept tones, with what lies over them laid, then
        /// `cover` at `opacity`, and its luminance.
        func eachTone(
            under cover: LampPresentationColor?, opacity: Double,
            _ body: (LampPresentationColor, Double) -> Void
        ) {
            guard let tones else { return }
            for index in 0..<Self.toneCount {
                let offset = index * 3
                var tone = laid.over(LampPresentationColor(
                    red: Double(tones[offset]) / 255, green: Double(tones[offset + 1]) / 255,
                    blue: Double(tones[offset + 2]) / 255
                ))
                if let cover { tone = tone.under(cover, opacity: opacity) }
                body(tone, tone.luminance)
            }
        }

        /// The least and most luminance of this cell under `cover` at
        /// `opacity`: its exact extremes under none; its tones covered
        /// where they are kept; else its corners covered.
        func range(under cover: LampPresentationColor, opacity: Double) -> (dark: Double, light: Double) {
            guard opacity > 0 else { return (darkest.luminance, lightest.luminance) }
            guard tones != nil else {
                return (floor.under(cover, opacity: opacity).luminance, ceiling.under(cover, opacity: opacity).luminance)
            }
            var dark = Double.infinity, light = -Double.infinity
            eachTone(under: cover, opacity: opacity) { _, luminance in
                dark = min(dark, luminance)
                light = max(light, luminance)
            }
            return (dark, light)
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
        /// read (record 0071).
        public var usedPreferred: Bool
        /// Whether an ink the `Preference` named was not used, and whether
        /// a scrim it named was not: each said apart, since Lamp's own
        /// choice may be one of them.
        public var inkOverruled: Bool
        public var colorOverruled: Bool
        /// The cover drawn, by the `Preference`'s form and floor
        /// (`drawnCover`), and the contrast the words keep at it: the
        /// least of every block's.
        public var drawnOpacity: Double
        public var drawnContrast: Double
        /// The cover each region's words were judged at, in the order the
        /// regions were given (one a block, for a picture that moves): what
        /// the treatment's own checks assumed, for a caller that verifies
        /// marks against the same surface (record 0071).
        public var judgedOpacities: [Double]
        /// On a laid-out slide, the least cover each region's words may be
        /// drawn at: its own band alone, as a reveal shows it before the
        /// parts it would join arrive. Its words were judged at this and at
        /// `judgedOpacities` both. Elsewhere the same as `judgedOpacities`.
        public var judgedLeastOpacities: [Double]

        public init(
            text: String,
            accent: String,
            highlights: [String: String] = [:],
            scrim: String,
            scrimOpacity: Double,
            scrimOpacities: [Double] = [],
            contrast: Double,
            usedPreferred: Bool = false,
            inkOverruled: Bool = false,
            colorOverruled: Bool = false,
            drawnOpacity: Double? = nil,
            drawnContrast: Double? = nil,
            judgedOpacities: [Double]? = nil,
            judgedLeastOpacities: [Double]? = nil
        ) {
            self.text = text
            self.accent = accent
            self.highlights = highlights
            self.scrim = scrim
            self.scrimOpacity = scrimOpacity
            self.scrimOpacities = scrimOpacities
            self.contrast = contrast
            self.usedPreferred = usedPreferred
            self.inkOverruled = inkOverruled
            self.colorOverruled = colorOverruled
            self.drawnOpacity = drawnOpacity ?? scrimOpacity
            self.drawnContrast = drawnContrast ?? contrast
            self.judgedOpacities = judgedOpacities ?? scrimOpacities
            self.judgedLeastOpacities = judgedLeastOpacities ?? self.judgedOpacities
        }

    }

    /// What a composed slide's frame asks of its words' look (record
    /// 0071): the colours it names, which Lamp uses only where they read,
    /// each `#RRGGBB`, and the backing's form and floor, which set the
    /// cover drawn.
    public struct Preference: Equatable, Hashable, Sendable {
        /// The words' colour. Absent, the theme's ground that reads more on
        /// `scrim`.
        public var ink: String?
        /// What the picture is covered with. Absent, the theme's ground that
        /// contrasts more with `ink`.
        public var scrim: String?
        public var form: LampPresentationFrameBacking.Form
        /// The backing's `opacity`, the least cover drawn.
        public var floor: Double?

        public init(
            ink: String? = nil, scrim: String? = nil, form: LampPresentationFrameBacking.Form = .auto, floor: Double? = nil
        ) {
            self.ink = ink
            self.scrim = scrim
            self.form = form
            self.floor = floor
        }

        /// A plate, which may cover the picture wholly.
        public var solid: Bool { form == .plate }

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
    /// the words are drawn over. A picture the canvas draws unsoftened is
    /// read unsoftened, at its own pixels.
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
    public private(set) var cells: [Cell]
    /// How the picture's tint draws a grey, for the greys it may show
    /// while it moves (`greys(in:)`); nil where it is untinted, or plays
    /// untinted, as a streamed clip does.
    public var greyTint: GreyTint?

    /// How a picture's tint draws a grey (record 0072), as Lamp's tint
    /// draws the picture: a duotone runs a grey from its dark end to its
    /// light, a muted picture is washed toward the theme's ground (its
    /// colour lessened, which leaves a grey a grey).
    public enum GreyTint: Equatable, Sendable {
        case ramp(dark: LampPresentationColor, light: LampPresentationColor)
        case wash(LampPresentationColor, opacity: Double)

        public init?(_ tint: LampPresentationImageTint?, theme: LampPresentationTheme) {
            switch tint ?? .none {
            case .none:
                return nil
            case .duotone:
                let ends = LampPresentationImageTint.duotone(of: theme)
                guard let dark = LampPresentationColor(hex: ends.dark), let light = LampPresentationColor(hex: ends.light)
                else { return nil }
                self = .ramp(dark: dark, light: light)
            case .muted:
                guard let ground = LampPresentationColor(hex: theme.backgroundColor) else { return nil }
                self = .wash(ground, opacity: LampPresentationImageTint.mutedWash)
            }
        }

        /// `grey`, from 0 to 1 as sRGB writes it, as the tint draws it.
        public func drawn(_ grey: Double) -> LampPresentationColor {
            switch self {
            case .ramp(let dark, let light): dark.under(light, opacity: grey)
            case .wash(let ground, let opacity): LampPresentationColor(red: grey, green: grey, blue: grey).under(ground, opacity: opacity)
            }
        }
    }

    /// The samples each cell's darkest and lightest were chosen from, where
    /// the sampler kept them: `perCell` colours a cell, cell by cell as
    /// `cells` runs, each three bytes of sRGB. A wash mixes each sample
    /// toward the ground, which can reorder them by luminance: a 30% white
    /// wash takes pure blue below a 25% grey that was darker (Codex, round
    /// 1 on item 5). So `washed(toward:by:)` chooses each cell's extremes
    /// again from its samples washed. Kept as bytes, a third of the size
    /// of the cells themselves.
    public var samples: Samples?

    public struct Samples: Equatable, Sendable {
        public var perCell: Int
        public var rgb: [UInt8]

        public init(perCell: Int, rgb: [UInt8]) {
            self.perCell = perCell
            self.rgb = rgb
        }
    }

    /// The wash laid over the whole picture, under any cover (record 0111);
    /// nil where none is. Its cells are already washed; it says how the
    /// greys a video may show are washed too (`greys(in:)`).
    public var wash: Wash?

    /// A stored wash: the theme's ground laid over the whole picture at
    /// `amount`, mixed in sRGB as a cover is (`LampPresentationColor.under`).
    public struct Wash: Equatable, Sendable {
        /// Fixed once made: the top bound's tangent is worked out from them
        /// (Codex, round 2 on item 5).
        public let ground: LampPresentationColor
        public let amount: Double

        /// Where the top bound's line from black meets its curve, and the
        /// line's slope (`lightest(atMost:)`): found once a wash.
        private var tangent = 1.0
        private var slope = 0.0

        public init(ground: LampPresentationColor, amount: Double) {
            self.ground = ground
            self.amount = amount
            // The slope from black rises through sRGB's toe and falls after
            // it: the tangent point is where it is greatest.
            let black = washedLight(0)
            var low = 1e-9
            var high = 1.0
            for _ in 0..<120 {
                let first = low + (high - low) / 3
                let second = high - (high - low) / 3
                if (washedLight(first) - black) / first < (washedLight(second) - black) / second {
                    low = first
                } else {
                    high = second
                }
            }
            tangent = (low + high) / 2
            slope = (washedLight(tangent) - black) / tangent
        }

        /// The washed luminance of a grey of luminance `light`, mixed toward
        /// the neutral grey of the ground's lightest channel.
        private func washedLight(_ light: Double) -> Double {
            let lightestChannel = max(ground.red, ground.green, ground.blue)
            return Self.linear((1 - amount) * LampPresentationVideoRange.grey(ofLuminance: light) + lightestChannel * amount)
        }

        /// `color` washed.
        public func washed(_ color: LampPresentationColor) -> LampPresentationColor {
            color.under(ground, opacity: amount)
        }

        /// The least luminance any colour at least as light as the grey
        /// `grey` (from 0 to 1 as sRGB writes it) washes to (record 0072,
        /// amended). Not the grey washed: a saturated colour mixes toward a
        /// pale ground darker than its grey does. Each channel's washed
        /// luminance, as a function of its own linear light, is concave
        /// above sRGB's toe and convex within it, so it lies above the line
        /// from black at the lesser of its chord's slope and its slope at
        /// black; the colour's luminance, those lines weighed, is at least
        /// washed black's plus the least slope times the grey's luminance.
        public func leastLuminance(atLeast grey: Double) -> Double {
            let floor = washed(.init(red: 0, green: 0, blue: 0)).luminance
            let slope = [ground.red, ground.green, ground.blue].map { channel in
                let chord = Self.linear(1 - amount + channel * amount) - Self.linear(channel * amount)
                let atBlack = (1 - amount) * 12.92 * Self.linearSlope(channel * amount)
                return min(chord, atBlack)
            }.min() ?? 0
            return floor + max(slope, 0) * LampPresentationColor(red: grey, green: grey, blue: grey).luminance
        }

        /// The lightest any colour no lighter than the grey `grey` washes
        /// to, as a grey: each channel mixed toward the neutral grey of the
        /// ground's lightest channel (so toward at least its own), its
        /// washed luminance as a function of its own linear light taken at
        /// its least concave majorant, which bounds a weighted sum of them
        /// at the colour's own luminance; and never past white washed toward
        /// the ground itself, since luminance rises with each channel.
        ///
        /// The function is convex in sRGB's toe and concave above it, so
        /// the majorant is the line from black to the tangent point, then
        /// the function itself. Taken at the function alone, the grey
        /// washed, a near-black colour washed past it: `#001112`, just under
        /// the first of the eighteen steps, under a 3% white wash (Codex,
        /// round 1 on item 5).
        public func lightest(atMost grey: Double) -> LampPresentationColor {
            let black = washedLight(0)
            let light = LampPresentationColor(red: grey, green: grey, blue: grey).luminance
            let bound = light >= tangent ? washedLight(light) : black + slope * light
            let white = washed(.init(red: 1, green: 1, blue: 1)).luminance
            let top = LampPresentationVideoRange.grey(ofLuminance: min(bound, white))
            return .init(red: top, green: top, blue: top)
        }

        static func linear(_ channel: Double) -> Double {
            channel <= 0.039_28 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }

        static func linearSlope(_ channel: Double) -> Double {
            channel <= 0.039_28 ? 1 / 12.92 : 2.4 / 1.055 * pow((channel + 0.055) / 1.055, 1.4)
        }
    }

    /// This reading with `samples` kept, and each cell given its own as its
    /// tones (`Cell.tones`), where there are nine a cell: so a cover is
    /// judged over the tones it covers, not over corners that may lie far
    /// outside them (record 0131; Codex, round 4 on item 8). Each cell's
    /// corners are widened to bound its tones as well: the search passes a
    /// covered cell on its corners alone, which holds only while they bound
    /// every tone, and a cell made from its two extremes has corners of
    /// those two only (Codex, round 5 on item 8).
    public func keeping(_ samples: Samples) -> Self {
        var kept = self
        kept.samples = samples
        let size = samples.perCell * 3
        guard samples.perCell == Cell.toneCount, samples.rgb.count == cells.count * size else { return kept }
        for index in kept.cells.indices {
            let start = index * size
            kept.cells[index].tones = Cell.tones(samples.rgb, at: start)
            var low = [UInt8](repeating: 255, count: 3), high = [UInt8](repeating: 0, count: 3)
            for tone in 0..<samples.perCell {
                for channel in 0..<3 {
                    let byte = samples.rgb[start + tone * 3 + channel]
                    low[channel] = min(low[channel], byte)
                    high[channel] = max(high[channel], byte)
                }
            }
            let floor = kept.cells[index].floor, ceiling = kept.cells[index].ceiling
            kept.cells[index].floor = .init(
                red: min(floor.red, Double(low[0]) / 255), green: min(floor.green, Double(low[1]) / 255),
                blue: min(floor.blue, Double(low[2]) / 255)
            )
            kept.cells[index].ceiling = .init(
                red: max(ceiling.red, Double(high[0]) / 255), green: max(ceiling.green, Double(high[1]) / 255),
                blue: max(ceiling.blue, Double(high[2]) / 255)
            )
        }
        return kept
    }

    /// This picture with its theme's ground laid over it at `amount`, from
    /// 0 to 1 (record 0111): every cell washed, and the greys a video may
    /// show washed with them (`greys(in:)`). An amount of 0, or one that
    /// isn't from 0 to 1, is no wash: the picture itself. For a picture
    /// read as sampled, not one washed already. Where its `samples` are
    /// kept, each cell's darkest and lightest are chosen again from them
    /// washed; else its own two are washed.
    public func washed(toward ground: LampPresentationColor, by amount: Double) -> Self {
        washed(toward: ground, by: amount, cells: nil)
    }

    /// As `washed(toward:by:)`, washing only the cells at `indices`, row by
    /// row from the top left, and leaving the rest as read: for a judge
    /// that reads only those (record 0111). Nil washes every cell.
    public func washed(toward ground: LampPresentationColor, by amount: Double, cells indices: Set<Int>?) -> Self {
        guard amount.isFinite, amount > 0, amount <= 1 else { return self }
        let wash = Wash(ground: ground, amount: amount)
        var washed = Self(columns: columns, rows: rows, cells: washedCells(wash, only: indices))
        washed.greyTint = greyTint
        washed.wash = wash
        return washed
    }

    /// Each cell's extremes under `wash`: chosen again from its samples
    /// washed where they are kept, each by its luminance, the first of a
    /// tie as the sampler takes it; else its own two, washed.
    private func washedCells(_ wash: Wash, only indices: Set<Int>?) -> [Cell] {
        guard let samples, samples.perCell > 0, samples.rgb.count == cells.count * samples.perCell * 3 else {
            // Its own two, washed, and ordered again: a wash can reorder
            // them as it can a cell's samples (Codex, round 3 on item 5).
            // With no samples, its corners washed bound it (Codex, round 3
            // on item 8).
            return cells.indices.map { index in
                let cell = cells[index]
                guard indices?.contains(index) ?? true else { return cell }
                let floor = wash.washed(cell.floor), ceiling = wash.washed(cell.ceiling)
                return .init(darkest: floor, lightest: ceiling, floor: floor, ceiling: ceiling)
            }
        }
        // Each channel's washed linear light for each byte, read once.
        let ground = [wash.ground.red, wash.ground.green, wash.ground.blue]
        let light = ground.map { channel in
            (0..<256).map { Wash.linear(Double($0) / 255 * (1 - wash.amount) + channel * wash.amount) }
        }
        let rgb = samples.rgb
        return cells.indices.map { index in
            guard indices?.contains(index) ?? true else { return cells[index] }
            var darkest = (offset: 0, luminance: Double.infinity)
            var lightest = (offset: 0, luminance: -Double.infinity)
            for sample in 0..<samples.perCell {
                let offset = (index * samples.perCell + sample) * 3
                let luminance = 0.2126 * light[0][Int(rgb[offset])] + 0.7152 * light[1][Int(rgb[offset + 1])]
                    + 0.0722 * light[2][Int(rgb[offset + 2])]
                if luminance < darkest.luminance { darkest = (offset, luminance) }
                if luminance > lightest.luminance { lightest = (offset, luminance) }
            }
            func color(_ offset: Int) -> LampPresentationColor {
                wash.washed(.init(
                    red: Double(rgb[offset]) / 255, green: Double(rgb[offset + 1]) / 255, blue: Double(rgb[offset + 2]) / 255
                ))
            }
            // The corners washed as every sample is, channel by channel,
            // and its samples kept as its tones with the wash laid over
            // them, for a cover to be judged over exactly. The corners
            // bound the samples too, not only the cell's own: `samples`
            // can be set on a reading directly, past `keeping(_:)`, and the
            // search passes a covered cell on its corners alone (Codex,
            // round 6 on item 8).
            var low = [UInt8](repeating: 255, count: 3), high = [UInt8](repeating: 0, count: 3)
            for sample in 0..<samples.perCell {
                let offset = (index * samples.perCell + sample) * 3
                for channel in 0..<3 {
                    low[channel] = min(low[channel], rgb[offset + channel])
                    high[channel] = max(high[channel], rgb[offset + channel])
                }
            }
            let own = cells[index]
            let floor = LampPresentationColor(
                red: min(own.floor.red, Double(low[0]) / 255), green: min(own.floor.green, Double(low[1]) / 255),
                blue: min(own.floor.blue, Double(low[2]) / 255)
            )
            let ceiling = LampPresentationColor(
                red: max(own.ceiling.red, Double(high[0]) / 255), green: max(own.ceiling.green, Double(high[1]) / 255),
                blue: max(own.ceiling.blue, Double(high[2]) / 255)
            )
            var cell = Cell(
                darkest: color(darkest.offset), lightest: color(lightest.offset),
                floor: wash.washed(floor), ceiling: wash.washed(ceiling)
            )
            if samples.perCell == Cell.toneCount {
                cell.tones = Cell.tones(rgb, at: index * samples.perCell * 3)
                cell.laid = .init(first: .init(color: wash.ground, opacity: wash.amount))
            }
            return cell
        }
    }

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
        cellIndices(under: regions).sorted().map { cells[$0] }
    }

    /// The indices of the cells under `regions`, as `cells(under:)` finds
    /// them.
    func cellIndices(under regions: [CGRect]) -> Set<Int> {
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
        return indices
    }

    /// The contrast `ink` keeps over `coverage` of `cells`, with `scrim` laid
    /// over them at `opacity`.
    ///
    /// A cell is read as every tone between its darkest and its lightest
    /// (record 0131): where that range, covered, holds the ink's own
    /// luminance, the cell holds a tone the ink can't be read on, and it is
    /// counted at 1:1, however far each extreme lies from the ink. Else its
    /// nearer extreme decides, as contrast falls toward the ink's luminance
    /// from either side. Taken at the covered range, a cover that moves the
    /// range off the ink lifts the cell, so the least cover is still found.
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
        let ratios = cells.map { cell -> Double in
            // Uncovered, its exact extremes; covered, its tones covered
            // where they are kept, exactly (Codex, round 4 on item 8), else
            // its corners covered, which bound every tone a cover may
            // reorder (round 3). So on a reading that keeps no tones, a
            // cover of almost nothing can read a little worse than none:
            // what rises with cover rises from the least cover up.
            let (dark, light) = cell.range(under: scrim, opacity: opacity)
            return cellRatio(dark: dark, light: light, ink: inkLuminance)
        }
        .sorted()
        return ratios[coveredIndex(of: ratios.count)]
    }

    /// The index, in a cell count's ratios sorted from the least, of the
    /// one `contrast(of:over:scrim:opacity:)` gives: what the words reach
    /// over `coverage` of what lies behind them.
    static func coveredIndex(of count: Int) -> Int {
        min(Int((Double(count) * (1 - coverage)).rounded(.down)), count - 1)
    }

    /// What `ink`, of luminance `ink`, reaches over a cell whose range runs
    /// from `dark` to `light` (record 0131): 1 where the range holds the
    /// ink's luminance, else at its nearer end.
    static func cellRatio(dark: Double, light: Double, ink: Double) -> Double {
        if min(dark, light) <= ink, ink <= max(dark, light) { return 1 }
        func ratio(_ luminance: Double) -> Double {
            (max(ink, luminance) + 0.05) / (min(ink, luminance) + 0.05)
        }
        return min(ratio(dark), ratio(light))
    }

    /// Whether `ink` reaches `target` over `cells` with `scrim` laid at
    /// `opacity`: `contrast(of:over:scrim:opacity:) >= target`, the same
    /// verdict, found faster for the search that asks it a dozen times a
    /// block (Codex, round 4 on item 8). A covered cell whose tones are
    /// kept is first read between its corners, two luminances: the corners
    /// bound every tone, so a range between them that reads makes the
    /// tones' range, within it, read too, and the nine are read only where
    /// the corners fall short. The verdict is whether at most as many
    /// cells fall short as `contrast` passes over.
    static func reads(
        _ ink: LampPresentationColor, over cells: [Cell], scrim: LampPresentationColor, opacity: Double,
        target: Double = targetContrast
    ) -> Bool {
        guard !cells.isEmpty else { return true }
        let inkLuminance = ink.luminance
        let allowed = coveredIndex(of: cells.count)
        var short = 0
        for cell in cells {
            if opacity > 0, cell.tones != nil {
                let floor = cell.floor.under(scrim, opacity: opacity).luminance
                let ceiling = cell.ceiling.under(scrim, opacity: opacity).luminance
                if cellRatio(dark: floor, light: ceiling, ink: inkLuminance) >= target { continue }
            }
            let (dark, light) = cell.range(under: scrim, opacity: opacity)
            if cellRatio(dark: dark, light: light, ink: inkLuminance) < target {
                short += 1
                if short > allowed { return false }
            }
        }
        return true
    }

    /// The cover a laid-out slide draws behind each of `regions` (fractions
    /// of the slide), whose words need `needs`: blocks close enough that
    /// their fades meet are one band, one needing no cover among them, at
    /// the most any of them needs with the margin above (`coverMargin`); a
    /// band needing none, none. The canvas's bands (`bands(joining:strengths:within:)`
    /// and `drawnStrength`), in fractions, the gap being 162 of the slide's
    /// 900 rows.
    public static func bandOpacities(_ regions: [CGRect], needs: [Double], within gap: Double = 162.0 / 900) -> [Double] {
        let order = regions.indices
            .filter { needs.indices.contains($0) && !regions[$0].isNull && !regions[$0].isEmpty }
            .sorted { regions[$0].minY < regions[$1].minY }
        var bands: [(rect: CGRect, need: Double, members: [Int])] = []
        for index in order {
            if let last = bands.last, regions[index].minY - last.rect.maxY <= gap {
                bands[bands.count - 1] = (last.rect.union(regions[index]), max(last.need, needs[index]), last.members + [index])
            } else {
                bands.append((regions[index], needs[index], [index]))
            }
        }
        var opacities = Array(repeating: 0.0, count: regions.count)
        for band in bands {
            for member in band.members { opacities[member] = band.need > 0 ? min(1, band.need + coverMargin) : 0 }
        }
        return opacities
    }

    /// How far above the least a cover is drawn: enough that a passage is
    /// comfortable to read, not merely legible. See the canvas's
    /// `drawnStrength`.
    public static let coverMargin = 0.14

    /// The cover a composed slide's frame draws where its words need
    /// `need` (record 0071): `auto` covers only where the words need it,
    /// `shade` always, and a `plate` is solid unless its author asks for
    /// less; each at least at `floor`, and none below what reading needs.
    public static func drawnCover(need: Double, form: LampPresentationFrameBacking.Form, floor: Double?) -> Double {
        let margined = min(1, need + coverMargin)
        return switch form {
        case .auto: max(need > 0 ? margined : 0, floor ?? 0)
        case .shade: min(1, max(margined, floor ?? 0))
        case .plate: max(margined, floor ?? 1)
        }
    }

    /// The contrast `hex` keeps in `regions` of this picture, each a
    /// fraction of the slide (a region at each moment of a picture that
    /// moves), with `scrim` laid at `opacity`: the least of them, and over
    /// over the greys it may show too where it moves (`tones`, `greys(in:)`).
    /// For a frame's rule, which stands beside the words rather than over
    /// them.
    public func contrast(
        of hex: String, in regions: [CGRect], scrim: String, opacity: Double, tones: LampPresentationMovingTones? = nil
    ) -> Double {
        guard let color = LampPresentationColor(hex: hex), let cover = LampPresentationColor(hex: scrim) else { return 0 }
        var sets = regions.map { cells(under: [$0]) }
        if let tones { sets.append(greys(in: opacity > 0 ? .any : tones)) }
        return sets.map { Self.contrast(of: color, over: $0, scrim: cover, opacity: opacity) }.min() ?? .infinity
    }

    /// As `contrast(of:in:scrim:opacity:tones:)`, with `below`, each
    /// a colour and its opacity, laid over the picture first, in order: one
    /// cover over another, as the credit's own over a frame's plate.
    public func contrast(
        of hex: String, in regions: [CGRect], scrim: String, opacity: Double,
        below: [(color: String, opacity: Double)], tones: LampPresentationMovingTones? = nil
    ) -> Double {
        guard let color = LampPresentationColor(hex: hex), let cover = LampPresentationColor(hex: scrim) else { return 0 }
        let layers = below.compactMap { layer in LampPresentationColor(hex: layer.color).map { ($0, layer.opacity) } }
        func laid(_ cells: [Cell]) -> [Cell] {
            cells.map { cell in
                layers.reduce(cell) { cell, layer in cell.covered(by: layer.0, opacity: layer.1) }
            }
        }
        var sets = regions.map { laid(cells(under: [$0])) }
        // A range holds only where nothing is laid over the picture.
        let covered = opacity > 0 || layers.contains { $0.1 > 0 }
        if let tones { sets.append(laid(greys(in: covered ? .any : tones))) }
        return sets.map { Self.contrast(of: color, over: $0, scrim: cover, opacity: opacity) }.min() ?? .infinity
    }

    /// The greys a picture that moves may show behind the words, in its
    /// tint (record 0072): for `.any`, nineteen from black to white, so the
    /// share of a block the target forgives (`coverage`) forgives none of
    /// them; for a measured range, those of the nineteen from the step at or
    /// below its low to the step at or above its high. Snapped outward to
    /// the steps, a narrower range only ever drops a grey, never adds one
    /// between, so it never asks more cover than a wider.
    ///
    /// A range is read only for an untinted picture, and only from 0 to 1:
    /// it is measured from the file as made, and a tint moves colours of one
    /// grey apart (pure red, a mid grey, desaturates to a dark one), so a
    /// tinted picture is judged against every grey its tint draws.
    ///
    /// Under a wash (record 0111) each grey is washed as the picture is.
    /// A range then bounds what its colours wash to, not their greys: each
    /// step is a cell from the least any colour at least that light washes
    /// to (`Wash.leastLuminance(atLeast:)`) to the most any no lighter does
    /// (`Wash.lightest(atMost:)`), record 0072 amended. A wider range still
    /// only adds steps.
    public func greys(in tones: LampPresentationMovingTones) -> [Cell] {
        let steps = 18
        var span = 0...steps
        let range = rangeRead(of: tones)
        if let greys = range {
            let low = Int((greys.lowerBound * Double(steps) + 1e-9).rounded(.down))
            let high = max(Int((greys.upperBound * Double(steps) - 1e-9).rounded(.up)), low)
            span = min(low, steps)...min(high, steps)
        }
        return span.map { step in
            let grey = Double(step) / Double(steps)
            let color = greyTint?.drawn(grey) ?? LampPresentationColor(red: grey, green: grey, blue: grey)
            guard let wash else { return Cell(darkest: color, lightest: color) }
            guard range != nil else { return Cell(darkest: wash.washed(color), lightest: wash.washed(color)) }
            let least = LampPresentationVideoRange.grey(ofLuminance: wash.leastLuminance(atLeast: grey))
            return Cell(darkest: .init(red: least, green: least, blue: least), lightest: wash.lightest(atMost: grey))
        }
    }

    /// The greys, from 0 to 1 as sRGB writes them, a washed picture's video
    /// may show by its range (`greys(in:)`): from the darkest cell's to the
    /// lightest's. Nil where it isn't washed or no range is read.
    public func washedRange(of tones: LampPresentationMovingTones) -> ClosedRange<Double>? {
        guard wash != nil, rangeRead(of: tones) != nil else { return nil }
        let luminances = greys(in: tones).flatMap { [$0.darkest.luminance, $0.lightest.luminance] }
        guard let low = luminances.min(), let high = luminances.max() else { return nil }
        return LampPresentationVideoRange.grey(ofLuminance: low)...LampPresentationVideoRange.grey(ofLuminance: high)
    }

    /// The range `greys(in:)` reads of `tones`: its own where it is a range
    /// from 0 to 1 over an untinted picture; nil, every grey, otherwise.
    public func rangeRead(of tones: LampPresentationMovingTones) -> ClosedRange<Double>? {
        guard case .range(let greys) = tones, greyTint == nil,
              (0...1).contains(greys.lowerBound), (0...1).contains(greys.upperBound) else { return nil }
        return greys
    }

    /// The least cover `ink` on `scrim` needs over the greys a moving
    /// picture may show (record 0072): none where they read with nothing
    /// laid over them and no cover is `forced`, as a shade's or a floor's
    /// is; else, since a cover is then laid and a range doesn't hold under
    /// one, the least over every grey. `drawn` is the cover drawn for a
    /// need, as in `leastScrim(for:over:scrim:drawn:)`.
    func movingNeed(
        for ink: LampPresentationColor, scrim: LampPresentationColor, tones: LampPresentationMovingTones, forced: Bool,
        drawn: (Double) -> Double = { $0 }
    ) -> Double {
        if !forced, Self.contrast(of: ink, over: greys(in: tones), scrim: scrim, opacity: 0) >= Self.targetContrast {
            return 0
        }
        return Self.leastScrim(for: ink, over: greys(in: .any), scrim: scrim, drawn: drawn)
    }

    /// The least scrim that lets `ink` reach the target over `cells`, both
    /// at itself and at the cover drawn for it, `drawn(need)`: the need
    /// itself by default; a frame's form draws more (`drawnCover`), and a
    /// need of nothing is judged as nothing only where nothing is what is
    /// drawn (record 0071; Codex, round 4 on item 8). So the margin a form
    /// draws above the need is kept, and the words read under it too. One
    /// that can't reach the target is 1.
    ///
    /// More of the scrim doesn't always read better: a chromatic scrim can
    /// carry a picture's colour through the ink's own luminance on its way,
    /// and the cover drawn sits above the need, so the covers that read
    /// needn't be one run. Halving its way assumed they were, and could
    /// skip a run of covers that read for none at all (Codex, round 6 on
    /// item 8). So it counts up in hundredths and takes the first that
    /// reads: finer than anyone can see, and steady enough that a redraw
    /// never flickers between two answers.
    static func leastScrim(
        for ink: LampPresentationColor,
        over cells: [Cell],
        scrim: LampPresentationColor,
        drawn: (Double) -> Double = { $0 }
    ) -> Double {
        let target = targetContrast
        func reads(_ need: Double) -> Bool {
            Self.reads(ink, over: cells, scrim: scrim, opacity: need, target: target)
                && Self.reads(ink, over: cells, scrim: scrim, opacity: drawn(need), target: target)
        }
        for hundredths in 0...100 {
            let need = Double(hundredths) / 100
            if reads(need) { return need }
        }
        return 1
    }

    /// One of the ways words may be set over a picture in a theme: an ink,
    /// and the scrim laid behind it.
    public struct InkPair: Equatable, Sendable {
        public var ink: LampPresentationColor
        public var inkHex: String
        public var scrim: LampPresentationColor
        public var scrimHex: String
    }

    /// The two ways words are set over a picture in `theme`: in its
    /// foreground over a scrim of its background, then the reverse. The
    /// theme's own foreground is first, and wins a tie. `treatment` chooses
    /// between them, and `survey` measures both.
    public static func inkPairs(in theme: LampPresentationTheme) -> [InkPair] {
        let foreground = LampPresentationColor(hex: theme.foregroundColor) ?? .init(red: 1, green: 1, blue: 1)
        let ground = LampPresentationColor(hex: theme.backgroundColor) ?? .init(red: 0, green: 0, blue: 0)
        return [
            InkPair(ink: foreground, inkHex: theme.foregroundColor, scrim: ground, scrimHex: theme.backgroundColor),
            InkPair(ink: ground, inkHex: theme.backgroundColor, scrim: foreground, scrimHex: theme.foregroundColor),
        ]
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
    /// `tones` is for a picture that moves, a video, whose frames are not
    /// read here: each block is also judged over a moment where any grey it
    /// may show lies behind it (`greys(in:)`), every grey from black to
    /// white where nothing is known of it, or those its measured range holds
    /// (record 0072), in steps fine enough that none between is far from
    /// one judged, so the words read whatever a frame shows and never change
    /// colour as it plays.
    ///
    /// `preferred` is an author's ink and scrim (record 0071). They are used
    /// where the ink reaches the target against the scrim itself and the
    /// words reach it at a cover short of hiding the picture, or with a
    /// plate (`solid`) at any cover; otherwise Lamp's own choice stands, and
    /// `usedPreferred` says so.
    public func treatment(
        for regions: [CGRect],
        theme: LampPresentationTheme,
        moments: Int = 1,
        tones: LampPresentationMovingTones? = nil,
        preferred: Preference? = nil,
        laidOut: Bool = false
    ) -> Treatment {
        let moments = moments > 0 && regions.count % moments == 0 ? moments : 1
        let blockCount = regions.count / moments
        var blocks = regions.map { cells(under: [$0]) }
        if let tones, blockCount > 0 {
            blocks += Array(repeating: greys(in: tones), count: blockCount)
        }
        // A range holds only where nothing is laid over the picture: a cover
        // mixes with each colour in sRGB as written, and a saturated colour
        // mixes away from the grey of its own luminance (pure blue under a
        // white veil is darker than the grey it measures). So under any
        // cover a moving moment is every grey (record 0072).
        let everyGrey = tones.map { _ in greys(in: .any) }
        // A frame whose form or floor lays a cover however little its words
        // need: its moving moments are solved over every grey.
        let form = preferred?.form ?? .auto
        let floor = preferred?.floor
        let forced = !laidOut && Self.drawnCover(need: 0, form: form, floor: floor) > 0
        func judged(_ index: Int, at opacity: Double) -> [Cell] {
            guard index >= regions.count, opacity > 0, let everyGrey else { return blocks[index] }
            return everyGrey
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
        // The cover drawn for a block needing `need`, at the least: a
        // frame's by its form and floor; a laid-out block's by its own band
        // (record 0071). Each option is solved at the cover drawn, not the
        // need, and judged at no cover only where none is drawn (Codex,
        // round 4 on item 8).
        func drawnFor(_ need: Double) -> Double {
            laidOut ? (need > 0 ? min(1, need + Self.coverMargin) : 0) : Self.drawnCover(need: need, form: form, floor: floor)
        }
        func option(
            _ ink: LampPresentationColor, _ inkHex: String, _ scrim: LampPresentationColor, _ scrimHex: String
        ) -> Option {
            let each = blocks.indices.map { index in
                guard index >= regions.count, let tones else {
                    return Self.leastScrim(for: ink, over: blocks[index], scrim: scrim, drawn: drawnFor)
                }
                return movingNeed(for: ink, scrim: scrim, tones: tones, forced: forced, drawn: drawnFor)
            }
            // A block's cover is laid at every moment, so it must read at
            // every one: at least the worst moment's own, and raised from
            // there until all of them do. A cover can lower the contrast of
            // a detail the words read against without one, as a pale scrim
            // does a black line under grey words, so the worst moment's
            // alone is not enough.
            let alone = (0..<blockCount).map { block -> Double in
                let moments = Array(stride(from: block, to: each.count, by: max(blockCount, 1)))
                var opacity = moments.map { each[$0] }.max() ?? 0
                guard moments.count > 1 else { return opacity }
                while opacity < 1, moments.contains(where: { moment in
                    [opacity, drawnFor(opacity)].contains { at in
                        !Self.reads(ink, over: judged(moment, at: at), scrim: scrim, opacity: at)
                    }
                }) {
                    opacity = min(((opacity * 100).rounded() + 1) / 100, 1)
                }
                return opacity
            }
            // A frame lays one cover for all its words, its most: raised from
            // there until every block reads under it, at it and at the cover
            // drawn for it. A block solved alone at less can fall short under
            // another's more, as words read on a pale scrim against a picture
            // can at 15% and not at 25% (Codex, round 5 on item 8).
            var shared = alone.max() ?? 0
            if !laidOut, blockCount > 1, shared > 0 {
                while shared < 1, blocks.indices.contains(where: { index in
                    [shared, drawnFor(shared)].contains { at in
                        !Self.reads(ink, over: judged(index, at: at), scrim: scrim, opacity: at)
                    }
                }) {
                    shared = min(((shared * 100).rounded() + 1) / 100, 1)
                }
            }
            let most = alone.max() ?? 0
            var opacities = shared > most ? alone.map { $0 == most ? shared : $0 } : alone
            // A laid-out slide draws blocks close together as one band, at
            // the most any of them needs with the margin above: raised band
            // by band until every member reads under the cover its band
            // draws, as a frame's one cover is (Codex, round 7 on item 8).
            if laidOut, blockCount > 1 {
                let rects = Array(regions.prefix(blockCount))
                var raising = true
                while raising {
                    raising = false
                    let banded = Self.bandOpacities(rects, needs: opacities)
                    for block in 0..<blockCount where banded[block] > 0 && opacities[block] < 1 {
                        let moments = Array(stride(from: block, to: blocks.count, by: blockCount))
                        guard moments.contains(where: { moment in
                            !Self.reads(ink, over: judged(moment, at: banded[block]), scrim: scrim, opacity: banded[block])
                        }) else { continue }
                        // Its band raised a hundredth past what it draws now.
                        let need = max(opacities[block], banded[block] - Self.coverMargin)
                        opacities[block] = min(((need * 100).rounded() + 1) / 100, 1)
                        raising = true
                        break
                    }
                }
                // Every member at its whole band's strength, whoever else is
                // shown: a reveal that hides blocks only splits a band, so
                // any band a step draws is at a strength each member was
                // judged at over its own cells, with no reveal order known
                // (Codex, round 8 on item 8). An early step draws the cover
                // its band will end at, and the cover never changes as
                // blocks arrive.
                let whole = Self.bandOpacities(rects, needs: opacities)
                for block in 0..<blockCount where whole[block] > 0 {
                    opacities[block] = max(opacities[block], ((whole[block] - Self.coverMargin) * 100).rounded() / 100)
                }
            }
            // What the words reach at their need; at the cover drawn is the
            // treatment's `drawnContrast`.
            let contrasts = blocks.indices.map { index in
                let need = opacities[index % max(blockCount, 1)]
                return Self.contrast(of: ink, over: judged(index, at: need), scrim: scrim, opacity: need)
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
        let options = Self.inkPairs(in: theme).map { option($0.ink, $0.inkHex, $0.scrim, $0.scrimHex) }
        // An author's colours are checked, never trusted: the ink must read
        // on the scrim itself, and the words over the picture short of
        // hiding it, unless the author asked for a plate.
        // The cover is drawn above the least, by the frame's form and floor,
        // and more of a scrim can lower the contrast of an ink between the
        // picture and the scrim, so the ink is checked again where it is
        // drawn.
        // The cover drawn behind each block: on a laid-out slide its band's
        // (`bandOpacities`), as the canvas draws it; on a frame one cover
        // for all its words. Asked explicitly (`laidOut`), not read from
        // whether colours were asked for (record 0071).
        func drawnOpacities(_ option: Option) -> [Double] {
            laidOut
                ? Self.bandOpacities(Array(regions.prefix(blockCount)), needs: option.opacities)
                : Array(repeating: Self.drawnCover(need: option.most, form: form, floor: floor), count: max(blockCount, 1))
        }
        // A laid-out block may be drawn at its own band alone, while a
        // reveal holds back the parts its band would join, so it is judged
        // at that too.
        func leastOpacities(_ option: Option) -> [Double] {
            laidOut
                ? Self.bandOpacities(Array(regions.prefix(blockCount)), needs: option.opacities, within: -1)
                : drawnOpacities(option)
        }
        func drawnCover(_ option: Option) -> Double { drawnOpacities(option).max() ?? 0 }
        func drawnContrast(_ option: Option) -> Double {
            let most = drawnOpacities(option)
            let least = leastOpacities(option)
            return blocks.indices.map { index in
                let most = most[index % max(most.count, 1)]
                let least = least[index % max(least.count, 1)]
                return min(
                    Self.contrast(of: option.ink, over: judged(index, at: most), scrim: option.scrim, opacity: most),
                    Self.contrast(of: option.ink, over: judged(index, at: least), scrim: option.scrim, opacity: least)
                )
            }.min() ?? .infinity
        }
        // Whether `option` reads at every cover drawn: `drawnContrast` at
        // the target, the same verdict, found as the search's is.
        func readsDrawn(_ option: Option) -> Bool {
            let most = drawnOpacities(option)
            let least = leastOpacities(option)
            return blocks.indices.allSatisfy { index in
                [most[index % max(most.count, 1)], least[index % max(least.count, 1)]].allSatisfy { at in
                    Self.reads(option.ink, over: judged(index, at: at), scrim: option.scrim, opacity: at)
                }
            }
        }
        // Lamp's own: less covered wins — first where it is covered most,
        // then over all; where both leave the picture alone, the one that
        // reads more clearly. The theme's own foreground wins a tie, so a
        // slide looks like the rest of its deck when it can. Each is solved
        // at the cover drawn (`drawnFor`), so it reads there wherever that
        // cover stops short of whole; where neither does, both are drawn
        // whole, and read alike, and the one drawn is said to be short
        // (Codex, round 4 on item 8).
        let lamps = options.dropFirst().reduce(options[0]) { best, next in
            if next.most < best.most { return next }
            if next.most == best.most && next.total < best.total { return next }
            if next.most == best.most && next.total == best.total
                && next.contrast > best.contrast + 0.5 { return next }
            return best
        }
        let asked = preferred?.resolved(in: theme).flatMap { asked -> Option? in
            guard let ink = LampPresentationColor(hex: asked.ink),
                  let scrim = LampPresentationColor(hex: asked.scrim),
                  LampPresentationColor.contrast(ink, scrim) >= Self.targetContrast
            else { return nil }
            let candidate = option(ink, asked.ink, scrim, asked.scrim)
            // Short of hiding the picture as drawn, not as needed: a shade
            // drawn whole hides it, whatever its words needed.
            guard preferred?.solid == true || drawnCover(candidate) < 1 else { return nil }
            return readsDrawn(candidate) ? candidate : nil
        }
        let chosen = asked ?? lamps

        // A colour stays itself only while every block it may be used in
        // still reads in it: at the least cover on a slide its layout draws,
        // and at the cover drawn on a composed slide's frame.
        let chosenOpacities = drawnOpacities(chosen)
        let chosenLeast = leastOpacities(chosen)
        let drawn = blocks.indices.map { chosenOpacities[$0 % max(chosenOpacities.count, 1)] }
        let drawnLeast = blocks.indices.map { chosenLeast[$0 % max(chosenLeast.count, 1)] }
        func reading(_ hex: String) -> String {
            guard let color = LampPresentationColor(hex: hex),
                  // Its verdict at each cover, as the search's is found.
                  blocks.indices.contains(where: { index in
                      [drawn[index], drawnLeast[index]].contains { at in
                          !Self.reads(color, over: judged(index, at: at), scrim: chosen.scrim, opacity: at, target: Self.accentContrast)
                      }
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
            usedPreferred: asked != nil,
            inkOverruled: preferred?.ink.map { !Self.sameHex($0, chosen.inkHex) } ?? false,
            colorOverruled: preferred?.scrim.map { !Self.sameHex($0, chosen.scrimHex) } ?? false,
            drawnOpacity: drawnCover(chosen),
            drawnContrast: {
                let contrast = drawnContrast(chosen)
                return contrast.isFinite ? contrast : LampPresentationColor.contrast(chosen.ink, chosen.scrim)
            }(),
            judgedOpacities: Array(drawn.prefix(blockCount)),
            judgedLeastOpacities: Array(drawnLeast.prefix(blockCount))
        )
    }

    /// Whether two `#RRGGBB` name one colour, whatever their case.
    static func sameHex(_ a: String, _ b: String) -> Bool {
        LampPresentationColor(hex: a).map { first in LampPresentationColor(hex: b).map { $0 == first } ?? false } ?? false
    }
}
