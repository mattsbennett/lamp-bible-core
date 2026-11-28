import Foundation
import LampCore
import SwiftUI

/// Readability frame by frame on a composed slide (record 0064): each
/// frame's words take their own ink, chosen over the picture under those
/// words alone, and the picture is covered behind them, not in a band
/// across the slide. A slide drawn by its layout keeps its bands.
extension LampPresentationSlideCanvas {
    /// How far a cover that isn't a plate fades out past its padding, in
    /// design units.
    static let coverFeather: CGFloat = 24
    /// The room between a frame's words and its rule, in design units.
    static let ruleGap: CGFloat = 16

    /// What one frame's words, or the credit's, are drawn with.
    struct FrameLook {
        /// The frame's name; nil for the credit of the picture behind.
        var name: String?
        var frame: LampPresentationFrame?
        var ink: Ink?
        var cover: Cover?
        var rule: RuleBar?
        /// The picture's measure under these words, where there is one.
        var treatment: LampPresentationBackdrop.Treatment? = nil
        var report: LampPresentationFrameTreatment?
    }

    /// What lies behind a frame's words, on the page.
    struct Cover {
        var rect: CGRect
        var strength: Double
        var color: Color
        var radius: CGFloat
        /// Faded out at its edge, as a shade is; a plate's edge is sharp.
        var soft: Bool
        /// Whether the picture is blurred under it.
        var blurs: Bool
        /// Whether any of the words it lies behind are shown yet.
        var isShown: Bool
    }

    struct RuleBar {
        var rect: CGRect
        var color: Color
        var isShown: Bool
    }

    /// The composed slide's words, frame by frame, each with its own ink and
    /// cover. Laid out once unseen, as a layout's words are over a picture,
    /// to find where each frame's words fell; drawn again in the colours
    /// chosen for them. Colour never changes layout, so the two agree.
    @ViewBuilder
    func composedWords(_ composed: LampPresentationComposedPlan, unit: CGFloat, over backdrop: URL?) -> some View {
        let measures = backdrop != nil || composed.frames.contains {
            $0.frame.rule != nil || $0.frame.backing?.drawnForm == .plate
        }
        if measures {
            measuring().page(unit: unit)
                .hidden()
                .overlayPreferenceValue(LampSlideTextBounds.self) { bounds in
                    GeometryReader { proxy in
                        let looks = looks(of: composed, bounds: bounds, proxy: proxy, unit: unit, backdrop: backdrop)
                        let _ = report(looks, over: backdrop)
                        ZStack(alignment: .topLeading) {
                            covers(
                                looks,
                                in: proxy.size,
                                unit: unit,
                                softening: backdrop.flatMap { url in
                                    backgroundStreams ? nil : backdropPicture(at: url).map { ($0, url) }
                                }
                            )
                            inked(looks).page(unit: unit)
                        }
                    }
                }
        } else {
            // Nothing behind the words and nothing to draw beside them:
            // only each frame's ink to settle, on the slide's ground.
            let looks = composed.frames.filter { !$0.blocks.isEmpty }.map { placed in
                plainLook(name: placed.id, frame: placed.frame, parts: [], frameRect: nil, unit: unit)
            }
            let _ = report(looks, over: nil)
            inked(looks).page(unit: unit)
        }
    }

    /// This canvas drawing each frame's words in its own colours.
    func inked(_ looks: [FrameLook]) -> Self {
        var copy = self
        for look in looks {
            guard let ink = look.ink else { continue }
            if let name = look.name { copy.frameInks[name] = ink } else { copy.creditInk = ink }
        }
        return copy
    }

    /// Tells the tools listening how the frames were set.
    private func report(_ looks: [FrameLook], over backdrop: URL?) {
        reportsFrameTreatments?(looks.compactMap(\.report))
        guard let reportsBackdrop else { return }
        // The words covered most, the credit's included, stand for the
        // slide where one treatment is asked for.
        let worst = looks.compactMap(\.treatment).max { a, b in
            a.scrimOpacity != b.scrimOpacity ? a.scrimOpacity < b.scrimOpacity : a.contrast > b.contrast
        }
        if let worst {
            reportsBackdrop(worst)
        } else if let backdrop, let read = LampPresentationAssetImageCache.treatment(
            // A picture with no words over it was still read.
            for: [], over: backdrop, aspectRatio: style.aspectRatio, theme: style.theme, look: backdropLook
        ) {
            reportsBackdrop(read)
        }
    }

    /// Each frame's words, and the credit's, as the page laid them out:
    /// where they fell, cut to their frame, and how each is drawn.
    private func looks(
        of composed: LampPresentationComposedPlan,
        bounds: [LampSlideTextBound],
        proxy: GeometryProxy,
        unit: CGFloat,
        backdrop: URL?
    ) -> [FrameLook] {
        var parts: [String: [(rect: CGRect, isShown: Bool)]] = [:]
        var credit: [(rect: CGRect, isShown: Bool)] = []
        var frameRects: [String: CGRect] = [:]
        for bound in bounds {
            var rect = proxy[bound.anchor]
            if let clip = bound.clip {
                let frameRect = proxy[clip]
                if let name = bound.frame { frameRects[name] = frameRect }
                // Words a frame cuts off are not read under (record 0058).
                rect = rect.intersection(frameRect)
                if rect.isNull || rect.isEmpty { continue }
            }
            if let name = bound.frame {
                parts[name, default: []].append((rect, bound.isShown))
            } else {
                credit.append((rect, bound.isShown))
            }
        }
        var looks = composed.frames.compactMap { placed -> FrameLook? in
            guard let mine = parts[placed.id], !mine.isEmpty else { return nil }
            return look(
                name: placed.id, frame: placed.frame, parts: mine, frameRect: frameRects[placed.id],
                in: proxy.size, unit: unit, backdrop: backdrop
            )
        }
        if !credit.isEmpty {
            looks.append(look(name: nil, frame: nil, parts: credit, frameRect: nil, in: proxy.size, unit: unit, backdrop: backdrop))
        }
        return looks
    }

    /// How one frame's words are drawn: over the picture, by what lies
    /// under them alone; else on the slide's ground.
    private func look(
        name: String?,
        frame: LampPresentationFrame?,
        parts: [(rect: CGRect, isShown: Bool)],
        frameRect: CGRect?,
        in size: CGSize,
        unit: CGFloat,
        backdrop: URL?
    ) -> FrameLook {
        guard let backdrop else {
            return plainLook(name: name, frame: frame, parts: parts, frameRect: frameRect, unit: unit)
        }
        let regions = parts.map { Self.fraction($0.rect, of: size) }
        let sampled = sampled(regions, over: backdrop, in: size)
        guard let treatment = LampPresentationAssetImageCache.treatment(
            for: sampled,
            over: backdrop,
            aspectRatio: style.aspectRatio,
            theme: style.theme,
            look: backdropLook,
            moments: regions.isEmpty ? 1 : sampled.count / regions.count,
            // A video's frames are not known ahead, so the words are set to
            // read over anything one shows.
            overAnything: plan.background?.video != nil || plan.background?.clip != nil,
            preferred: frame?.readabilityPreference(theme: style.theme)
        ) else {
            return plainLook(name: name, frame: frame, parts: parts, frameRect: frameRect, unit: unit)
        }
        let backing = frame?.backing
        let form = backing?.drawnForm ?? .auto
        let need = treatment.scrimOpacity
        let floor = backing?.drawnOpacity
        let strength: Double = switch form {
        case .auto: max(Self.drawnStrength(need), floor ?? 0)
        // Always covered, at least by the margin a cover is drawn above
        // what it needs.
        case .shade: min(1, max(need + Self.scrimMargin, floor ?? 0))
        // A panel, solid unless its author asks for less, and never less
        // than reading needs.
        case .plate: max(min(1, need + Self.scrimMargin), floor ?? 1)
        }
        let ink = Ink(
            text: Color(lampDeckHex: treatment.text) ?? foreground,
            accent: Color(lampDeckHex: treatment.accent) ?? accent,
            highlights: treatment.highlights.compactMapValues { Color(lampDeckHex: $0) }
        )
        let cover = coverRect(form: form, backing: backing, parts: parts, frameRect: frameRect, unit: unit).map { rect in
            Cover(
                rect: rect,
                strength: strength,
                color: Color(lampDeckHex: treatment.scrim) ?? background,
                radius: CGFloat(backing?.drawnRadius ?? 0) * unit,
                soft: form != .plate,
                blurs: strength < 1 || form != .plate,
                isShown: parts.contains(where: \.isShown)
            )
        }
        return FrameLook(
            name: name,
            frame: frame,
            ink: ink,
            cover: cover,
            rule: ruleBar(frame, parts: parts, color: ink.accent, unit: unit),
            treatment: treatment,
            report: name.map { name in
                LampPresentationFrameTreatment(
                    name: name,
                    text: treatment.text,
                    accent: treatment.accent,
                    scrim: treatment.scrim,
                    cover: cover == nil ? 0 : strength,
                    form: form,
                    contrast: treatment.contrast,
                    askedInk: frame?.ink,
                    askedColor: backing?.color,
                    usedPreferred: treatment.usedPreferred,
                    treatment: treatment
                )
            }
        )
    }

    /// A frame's words on the slide's plain ground, where there is no
    /// picture to read: a named ink kept where it reads on the ground, or
    /// on a plate in a colour its author names; else the theme's that does.
    func plainLook(
        name: String?,
        frame: LampPresentationFrame?,
        parts: [(rect: CGRect, isShown: Bool)],
        frameRect: CGRect?,
        unit: CGFloat
    ) -> FrameLook {
        let theme = style.theme
        let ground = slide.backgroundColor.flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
            ?? theme.backgroundColor
        let backing = frame?.backing
        // Only a plate in a colour of its own shows on a plain ground; a
        // shade or a plate in the ground's own colour would cover nothing.
        var plate: (hex: String, opacity: Double)?
        if backing?.drawnForm == .plate,
           let named = theme.frameColor(backing?.color), LampPresentationColor(hex: named) != nil {
            plate = (named, backing?.drawnOpacity ?? 1)
        }
        var reading = ground
        if let plate, let under = LampPresentationColor(hex: ground), let over = LampPresentationColor(hex: plate.hex) {
            reading = "#" + under.under(over, opacity: plate.opacity).hex
        }
        let chosen = (plate != nil || frame?.ink != nil) ? frame?.ink(on: reading, theme: theme) ?? nil : nil
        let ink = chosen.map {
            Ink(
                text: Color(lampDeckHex: $0.ink.text) ?? foreground,
                accent: Color(lampDeckHex: $0.ink.accent) ?? accent,
                highlights: $0.ink.highlights.compactMapValues { Color(lampDeckHex: $0) }
            )
        }
        // Where the frame settles nothing, its words are drawn as any word
        // on the slide is: on its own ground's ink, else the theme's.
        let lampInk = slide.backgroundColor.flatMap { theme.ink(on: $0) }
        let text = chosen?.ink.text ?? lampInk?.text ?? theme.foregroundColor
        let accentHex = chosen?.ink.accent ?? lampInk?.accent ?? theme.accentColor
        let cover = plate.flatMap { plate in
            coverRect(form: .plate, backing: backing, parts: parts, frameRect: frameRect, unit: unit).map { rect in
                Cover(
                    rect: rect,
                    strength: plate.opacity,
                    color: Color(lampDeckHex: plate.hex) ?? background,
                    radius: CGFloat(backing?.drawnRadius ?? 0) * unit,
                    soft: false,
                    blurs: false,
                    isShown: parts.contains(where: \.isShown)
                )
            }
        }
        let contrast = LampPresentationColor(hex: text).flatMap { ink in
            LampPresentationColor(hex: reading).map { LampPresentationColor.contrast(ink, $0) }
        } ?? 0
        return FrameLook(
            name: name,
            frame: frame,
            ink: ink,
            cover: cover,
            rule: ruleBar(frame, parts: parts, color: ink?.accent ?? accent, unit: unit),
            report: name.map { name in
                LampPresentationFrameTreatment(
                    name: name,
                    text: text,
                    accent: accentHex,
                    scrim: plate?.hex,
                    cover: cover == nil ? 0 : plate?.opacity ?? 0,
                    form: backing?.drawnForm ?? .auto,
                    contrast: contrast,
                    askedInk: frame?.ink,
                    askedColor: backing?.color,
                    usedPreferred: chosen?.usedPreferred ?? false,
                    treatment: nil
                )
            }
        )
    }

    /// Where a frame's cover lies on the page: around its words with the
    /// backing's padding, those shown so far for a shade, every part of a
    /// revealing slide for a plate fitted to its text, so it is one size
    /// from the first step; or the frame itself, with the padding around
    /// it, for a plate that fills it.
    private func coverRect(
        form: LampPresentationFrameBacking.Form,
        backing: LampPresentationFrameBacking?,
        parts: [(rect: CGRect, isShown: Bool)],
        frameRect: CGRect?,
        unit: CGFloat
    ) -> CGRect? {
        let padding = CGFloat(backing?.drawnPadding ?? LampPresentationFrameBacking.defaultPadding) * unit
        if form == .plate {
            // The frame and its padding, so its words don't touch the
            // plate's edge.
            if backing?.drawnFit == .frame, let frameRect { return frameRect.insetBy(dx: -padding, dy: -padding) }
            return Self.union(parts.map(\.rect))?.insetBy(dx: -padding, dy: -padding)
        }
        return Self.union(parts.filter(\.isShown).map(\.rect))?.insetBy(dx: -padding, dy: -padding)
    }

    /// The frame's rule, sized from all its words so it doesn't grow as
    /// they arrive, and shown with the first of them: beside them on the
    /// reading direction's leading side, or above or below them.
    private func ruleBar(
        _ frame: LampPresentationFrame?, parts: [(rect: CGRect, isShown: Bool)], color: Color, unit: CGFloat
    ) -> RuleBar? {
        guard let rule = frame?.rule, let words = Self.union(parts.map(\.rect)) else { return nil }
        let weight = CGFloat(rule.drawnWeight) * unit
        let gap = Self.ruleGap * unit
        let rect = switch rule.drawnEdge {
        case .leading:
            layoutDirection == .rightToLeft
                ? CGRect(x: words.maxX + gap, y: words.minY, width: weight, height: words.height)
                : CGRect(x: words.minX - gap - weight, y: words.minY, width: weight, height: words.height)
        case .top: CGRect(x: words.minX, y: words.minY - gap - weight, width: words.width, height: weight)
        case .bottom: CGRect(x: words.minX, y: words.maxY + gap, width: words.width, height: weight)
        }
        return RuleBar(rect: rect, color: color, isShown: parts.contains(where: \.isShown))
    }

    static func union(_ rects: [CGRect]) -> CGRect? {
        let kept = rects.filter { !$0.isNull && !$0.isEmpty }
        guard let first = kept.first else { return nil }
        return kept.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Every frame's cover and rule: the picture blurred behind each cover,
    /// as the sampler read it, then the cover, then the rules. Placed from
    /// the page's top left whatever the reading direction, as the words'
    /// bounds are.
    private func covers(
        _ looks: [FrameLook],
        in size: CGSize,
        unit: CGFloat,
        softening picture: (image: Image, url: URL)?
    ) -> some View {
        let drawn = looks.compactMap(\.cover).filter { $0.isShown && $0.strength > 0 }
        let blurred = drawn.filter(\.blurs)
        let rules = looks.compactMap(\.rule).filter(\.isShown)
        return ZStack(alignment: .topLeading) {
            if let picture, !blurred.isEmpty {
                // Placed exactly as the picture beneath it is, or the blur
                // would show a second picture slid against the first.
                LampPresentationVideoFrame(playback: playback(of: plan.background)) { frame in
                    focusedFill(frame?.image ?? picture.image, at: picture.url, size: size, pictureSize: frame?.size)
                }
                .blur(radius: LampPresentationBackdrop.softening * unit, opaque: true)
                .mask {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(blurred.enumerated()), id: \.offset) { _, cover in
                            coverShape(cover, fill: .black, unit: unit)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                }
            }
            ForEach(Array(drawn.enumerated()), id: \.offset) { _, cover in
                coverShape(cover, fill: cover.color.opacity(cover.strength), unit: unit)
            }
            ForEach(Array(rules.enumerated()), id: \.offset) { _, rule in
                Rectangle()
                    .fill(rule.color)
                    .frame(width: rule.rect.width, height: rule.rect.height)
                    .offset(x: rule.rect.minX, y: rule.rect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }

    /// One cover's shape: a plate's edge sharp at its rect; a shade's
    /// reaching past it and fading out, so it is at full strength across
    /// the words and their padding.
    private func coverShape(_ cover: Cover, fill: Color, unit: CGFloat) -> some View {
        let feather = cover.soft ? Self.coverFeather * unit : 0
        return RoundedRectangle(cornerRadius: cover.radius + feather, style: .continuous)
            .fill(fill)
            .frame(width: cover.rect.width + 2 * feather, height: cover.rect.height + 2 * feather)
            .blur(radius: feather / 2)
            .offset(x: cover.rect.minX - feather, y: cover.rect.minY - feather)
    }
}

/// How a composed slide's frame set its words to be read (record 0064).
public struct LampPresentationFrameTreatment: Equatable, Sendable {
    public var name: String
    /// The words' colour, `#RRGGBB`.
    public var text: String
    public var accent: String
    /// What the picture is covered with, or the plate's colour; nil on a
    /// plain ground with nothing laid on it.
    public var scrim: String?
    /// How strongly the cover is drawn, from 0, none, to 1, solid.
    public var cover: Double
    public var form: LampPresentationFrameBacking.Form
    /// What the words reach over what lies behind them.
    public var contrast: Double
    /// The frame's `ink` and its backing's `color`, as written.
    public var askedInk: String?
    public var askedColor: String?
    /// Whether what was asked for was used. False where nothing was asked,
    /// and where Lamp overruled it.
    public var usedPreferred: Bool
    /// The picture's measure, where there is a picture.
    public var treatment: LampPresentationBackdrop.Treatment?

    public init(
        name: String, text: String, accent: String, scrim: String?, cover: Double,
        form: LampPresentationFrameBacking.Form, contrast: Double, askedInk: String?, askedColor: String?,
        usedPreferred: Bool, treatment: LampPresentationBackdrop.Treatment?
    ) {
        self.name = name
        self.text = text
        self.accent = accent
        self.scrim = scrim
        self.cover = cover
        self.form = form
        self.contrast = contrast
        self.askedInk = askedInk
        self.askedColor = askedColor
        self.usedPreferred = usedPreferred
        self.treatment = treatment
    }

    /// Whether the frame asked for a colour Lamp didn't use.
    public var wasOverruled: Bool { (askedInk != nil || askedColor != nil) && !usedPreferred }
}
