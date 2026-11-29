import Foundation
import LampCore
import SwiftUI

/// Readability frame by frame on a composed slide (record 0071): each
/// frame's words take their own ink, chosen over the picture under those
/// words alone, and the picture is covered behind them, not in a band
/// across the slide. A slide drawn by its layout keeps its bands.
extension LampPresentationSlideCanvas {
    /// How far a cover that isn't a plate fades out past its padding, in
    /// design units.
    static let coverFeather: CGFloat = 24
    /// The room between a frame's words and its rule, in design units:
    /// core's, which a frame holding a picture is kept clear by.
    static let ruleGap = CGFloat(LampPresentationFrameRule.gap)

    /// One block's words as the page laid them out: where they fell, cut
    /// to their frame; whether the reveal has brought them in; which block.
    typealias Part = (rect: CGRect, isShown: Bool, blockID: String?)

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
        /// Every mark of these words, judged (`judge`), for the agreement
        /// test; the rule's always, the words' only when it asks.
        var marks: [LampSlideMark] = []
        /// Whether any of these words are on the slide yet.
        var isShown = true
    }

    /// What lies behind a frame's words, on the page.
    struct Cover {
        var rect: CGRect
        var strength: Double
        var color: Color
        /// `color` as `#RRGGBB`, for judging what lies under it.
        var colorHex: String
        var radius: CGFloat
        /// Faded out at its edge, as a shade is; a plate's edge is sharp.
        var soft: Bool
        /// Whether the picture is blurred under it.
        var blurs: Bool
        /// Whether any of the words it lies behind are shown yet.
        var isShown: Bool
        /// The frame it is kept within, so it never lies under another
        /// frame's words.
        var clip: CGRect?

        /// Where it covers at full strength: its rect within its frame.
        var covered: CGRect {
            guard let clip else { return rect }
            let kept = rect.intersection(clip)
            return kept.isNull ? .zero : kept
        }

        /// Whether `inner` lies wholly where it covers at full strength,
        /// its rounded corners kept: a corner's cut leaves bare picture.
        func holds(_ inner: CGRect) -> Bool {
            guard covered.insetBy(dx: -0.5, dy: -0.5).contains(inner) else { return false }
            guard radius > 0 else { return true }
            let shape = Path(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), cornerRadius: radius, style: .continuous)
            return [
                CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.minY),
                CGPoint(x: inner.minX, y: inner.maxY), CGPoint(x: inner.maxX, y: inner.maxY),
            ].allSatisfy { shape.contains($0) }
        }
    }

    struct RuleBar {
        var rect: CGRect
        var colorHex: String
        var isShown: Bool
        /// What a reader sees the rule against: its rect and the gap around
        /// it, which is judged, and softened as words are (record 0071).
        var ring: CGRect
    }

    /// The composed slide's words, frame by frame, each with its own ink and
    /// cover. Laid out once unseen, as a layout's words are over a picture,
    /// to find where each frame's words fell; drawn again in the colours
    /// chosen for them. Colour never changes layout, so the two agree.
    func composedWords(_ composed: LampPresentationComposedPlan, unit: CGFloat, over backdrop: URL?) -> AnyView {
        AnyView(composedWordsContent(composed, unit: unit, over: backdrop))
    }

    @ViewBuilder
    private func composedWordsContent(_ composed: LampPresentationComposedPlan, unit: CGFloat, over backdrop: URL?) -> some View {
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
                        let _ = reportsMarks?(looks.flatMap(\.marks))
                        ZStack(alignment: .topLeading) {
                            covers(
                                looks,
                                in: proxy.size,
                                unit: unit,
                                softening: backdrop.flatMap { url in
                                    backgroundStreams ? nil : backdropPicture(at: url).map { ($0, url) }
                                }
                            )
                            // Probing, the words and the credit are hidden
                            // in the page, not a picture a frame holds,
                            // whose pixels are read back too (record 0080).
                            inked(looks).page(unit: unit)
                        }
                        .preference(key: LampFrameTreatmentsPreference.self, value: .init(slideID: slide.id, treatments: looks.compactMap(\.report)))
                    }
                }
        } else {
            // Nothing behind the words and nothing to draw beside them:
            // only each frame's ink to settle, on the slide's ground.
            let looks = composed.frames.filter { !$0.blocks.isEmpty }.map { placed in
                plainLook(name: placed.id, frame: placed.frame, parts: [], frameRect: nil, in: .zero, unit: unit)
            }
            let _ = report(looks, over: nil)
            inked(looks).page(unit: unit)
                .preference(key: LampFrameTreatmentsPreference.self, value: .init(slideID: slide.id, treatments: looks.compactMap(\.report)))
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
        // The words covered most as drawn, the credit's included, stand for
        // the slide where one treatment is asked for.
        // Only words on the slide by now: a frame whose parts are all to come
        // draws no cover yet.
        let worst = looks.filter(\.isShown).compactMap(\.treatment).max { a, b in
            a.drawnOpacity != b.drawnOpacity ? a.drawnOpacity < b.drawnOpacity : a.drawnContrast > b.drawnContrast
        }
        if let worst {
            reportsBackdrop(worst)
        } else if let backdrop, let read = LampPresentationAssetImageCache.treatment(
            // A picture with no words over it was still read.
            for: [], over: backdrop, aspectRatio: style.aspectRatio, theme: readingTheme, look: backdropLook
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
        var parts: [String: [Part]] = [:]
        var credit: [Part] = []
        var frameRects: [String: CGRect] = [:]
        // The inset as the page held it, so the words' place with it around
        // them is the frame as declared.
        let grid = style.aspectRatio == .widescreen ? 1_600.0 : 1_200.0
        let insets = Dictionary(
            composed.frames.map { ($0.id, CGFloat($0.frame.wordsInset(onGrid: grid)) * unit) },
            uniquingKeysWith: { first, _ in first }
        )
        for bound in bounds {
            var rect = proxy[bound.anchor]
            if let clip = bound.clip {
                // The words are cut where they stand in the frame; the frame
                // is that place with the backing's padding around it.
                let frameRect = proxy[clip]
                if let name = bound.frame {
                    let inset = insets[name] ?? 0
                    frameRects[name] = frameRect.insetBy(dx: -inset, dy: -inset)
                }
                // Words a frame cuts off are not read under (record 0058).
                rect = rect.intersection(frameRect)
                if rect.isNull || rect.isEmpty { continue }
            }
            if let name = bound.frame {
                parts[name, default: []].append((rect, bound.isShown, bound.blockID))
            } else {
                credit.append((rect, bound.isShown, bound.blockID))
            }
        }
        // Which words were drawn in the accent, as the page drew them.
        let accented = Set(bounds.filter(\.accented).compactMap(\.blockID))
        var looks = composed.frames.compactMap { placed -> FrameLook? in
            guard let mine = parts[placed.id], !mine.isEmpty else { return nil }
            var look = look(
                name: placed.id, frame: placed.frame, parts: mine, frameRect: frameRects[placed.id],
                in: proxy.size, unit: unit, backdrop: backdrop, accented: accented
            )
            look.isShown = mine.contains(where: \.isShown)
            return look
        }
        if !credit.isEmpty {
            var creditLook = look(
                name: nil, frame: nil, parts: credit, frameRect: nil, in: proxy.size, unit: unit, backdrop: backdrop,
                accented: accented
            )
            creditLook = underFrames(creditLook, parts: credit, frames: looks, in: proxy.size, backdrop: backdrop)
            creditLook.isShown = credit.contains(where: \.isShown)
            looks.append(creditLook)
        }
        return looks
    }

    /// The credit of the picture behind, where a frame's cover lies under
    /// it: judged on that cover, as a rule is (record 0071), not on the bare
    /// picture its own treatment read, in the best of its own ink and the
    /// theme's grounds; and, held wholly within the frame's cover, with no
    /// cover of its own laid over that one.
    private func underFrames(
        _ credit: FrameLook, parts: [Part], frames: [FrameLook], in size: CGSize, backdrop: URL?
    ) -> FrameLook {
        guard let backdrop, let treatment = credit.treatment, let rect = Self.union(parts.map(\.rect)) else { return credit }
        let under = frames.compactMap(\.cover).filter { $0.isShown && $0.strength > 0 && $0.covered.intersects(rect) }
        guard !under.isEmpty else { return credit }
        let regions = sampled([Self.fraction(rect, of: size)], over: backdrop, in: size)
        let held = under.contains { $0.holds(rect) }
        let picture = LampPresentationAssetImageCache.backdrop(at: backdrop, aspectRatio: style.aspectRatio, look: backdropLook)
        let candidates = [treatment.text, readingTheme.foregroundColor, readingTheme.backgroundColor]
        func settle(_ surfaces: [LampSlideSurface]) -> LampSlideMark {
            judge(
                .credit, frame: nil, blockID: parts.first?.blockID, rect: rect, on: surfaces, candidates: candidates,
                target: LampPresentationBackdrop.targetContrast, isShown: parts.contains(where: \.isShown), picture: picture
            )
        }
        var look = credit
        // Its emphasis, judged again on what now lies under it, else in its
        // settled colour: a highlight read on its own cover may not read on
        // the frame's.
        func emphasise(on surfaces: [LampSlideSurface], text: String) {
            func best(_ kind: LampSlideMark.Kind, _ hex: String, blockID: String?, rect: CGRect, isShown: Bool) -> LampSlideMark {
                judge(
                    kind, frame: nil, blockID: blockID, rect: rect, on: surfaces, candidates: [hex, text],
                    target: LampPresentationBackdrop.accentContrast, isShown: isShown, picture: picture
                )
            }
            let whole = (blockID: parts.first?.blockID, rect: rect, isShown: parts.contains(where: \.isShown))
            let accented = best(.accent, treatment.accent, blockID: whole.blockID, rect: whole.rect, isShown: whole.isShown)
            if let ink = Color(lampDeckHex: accented.ink) {
                look.ink?.accent = ink
                look.treatment?.accent = accented.ink
            }
            for (name, hex) in treatment.highlights {
                let judged = best(.highlight, hex, blockID: whole.blockID, rect: whole.rect, isShown: whole.isShown)
                look.ink?.highlights[name] = Color(lampDeckHex: judged.ink)
                look.treatment?.highlights[name] = judged.ink
            }
            look.marks = look.marks.map { mark in
                guard mark.kind == .accent || mark.kind == .highlight else { return mark }
                return best(mark.kind, mark.ink, blockID: mark.blockID, rect: mark.rect, isShown: mark.isShown)
            }
        }
        // Held within the frame's cover, and reading on it alone: the
        // credit lays no cover of its own over the frame's, and with none
        // drawn its treatment stands for nothing on the slide.
        let alone = settle(under.map { LampSlideSurface(regions: regions, scrim: $0.colorHex, opacity: $0.strength) })
        if held, !alone.isShort {
            look.ink?.text = Color(lampDeckHex: alone.ink) ?? foreground
            look.cover = nil
            look.treatment = nil
            look.marks = look.marks.filter { $0.kind != .credit } + [alone]
            emphasise(on: alone.surfaces, text: alone.ink)
            return look
        }
        // Else its own cover stays, laid over the frame's where they meet
        // and on the bare picture beside it.
        let own = (scrim: treatment.scrim, opacity: treatment.drawnOpacity)
        var surfaces = under.map {
            LampSlideSurface(regions: regions, scrim: own.scrim, opacity: own.opacity, below: [.init(color: $0.colorHex, opacity: $0.strength)])
        }
        if !held { surfaces.append(LampSlideSurface(regions: regions, scrim: own.scrim, opacity: own.opacity)) }
        let judged = settle(surfaces)
        look.ink?.text = Color(lampDeckHex: judged.ink) ?? foreground
        // The slide's report gives what is drawn.
        look.treatment?.text = judged.ink
        look.treatment?.drawnContrast = judged.contrast
        look.marks = look.marks.filter { $0.kind != .credit } + [judged]
        emphasise(on: surfaces, text: judged.ink)
        return look
    }

    /// How one frame's words are drawn: over the picture, by what lies
    /// under them alone; else on the slide's ground.
    private func look(
        name: String?,
        frame: LampPresentationFrame?,
        parts: [Part],
        frameRect: CGRect?,
        in size: CGSize,
        unit: CGFloat,
        backdrop: URL?,
        accented: Set<String> = []
    ) -> FrameLook {
        guard let backdrop else {
            return plainLook(name: name, frame: frame, parts: parts, frameRect: frameRect, in: size, unit: unit, accented: accented)
        }
        let regions = parts.map { Self.fraction($0.rect, of: size) }
        let sampled = sampled(regions, over: backdrop, in: size)
        func solved(_ preferred: LampPresentationBackdrop.Preference?) -> LampPresentationBackdrop.Treatment? {
            LampPresentationAssetImageCache.treatment(
                for: sampled,
                over: backdrop,
                aspectRatio: style.aspectRatio,
                theme: readingTheme,
                look: backdropLook,
                moments: regions.isEmpty ? 1 : sampled.count / regions.count,
                // A video's frames are not read here, so the words are set
                // to read over any grey one may show (record 0072).
                tones: movingTones,
                preferred: preferred
            )
        }
        // The slide's own words' colour, where the frame names no ink and
        // takes the slide's (record 0065).
        let own = frame?.readabilityPreference(theme: style.theme)
        let asked = preference(for: frame)
        let inheritedInk = own != nil && own?.ink == nil ? asked?.ink : nil
        guard var treatment = solved(asked) else {
            return plainLook(name: name, frame: frame, parts: parts, frameRect: frameRect, in: size, unit: unit, accented: accented)
        }
        // A backing the frame named isn't turned down for a colour it only
        // inherited: asked again without the slide's ink, it stands where
        // Lamp's own reads on it (Codex, round 4).
        if inheritedInk != nil, treatment.colorOverruled, let alone = solved(own), !alone.colorOverruled {
            treatment = alone
        }
        let inheritedRefused = inheritedInk.map { LampPresentationColor(hex: $0) != LampPresentationColor(hex: treatment.text) } ?? false
        let backing = frame?.backing
        let form = backing?.drawnForm ?? .auto
        // As the treatment measured it: the cover the words are checked at
        // is the cover drawn.
        let strength = treatment.drawnOpacity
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
                colorHex: treatment.scrim,
                radius: Self.radius(of: backing, unit: unit),
                soft: form != .plate,
                blurs: strength < 1 || form != .plate,
                isShown: parts.contains(where: \.isShown),
                clip: frameRect
            )
        }
        let picture = LampPresentationAssetImageCache.backdrop(at: backdrop, aspectRatio: style.aspectRatio, look: backdropLook)
        var marks: [LampSlideMark] = []
        // A rule stands beside the words, so it is judged where it stands:
        // the theme's own accent first, since the frame's may have been
        // replaced for what lies behind the words and not behind the rule,
        // then the frame's, then the words' colour.
        let rule = ruleBar(frame, parts: parts, unit: unit).map { bar in
            var bar = bar
            // On the cover where it lies wholly within one that stays, as a
            // plate sized for every part does; off it where it lies outside
            // any; and on both where it meets a cover that may not hold it,
            // as a shade grows with a reveal while the rule, sized for every
            // part so nothing on the slide moves, does not.
            let regions = self.sampled([Self.fraction(bar.ring, of: size)], over: backdrop, in: size)
            let on = LampSlideSurface(regions: regions, scrim: treatment.scrim, opacity: strength)
            let off = LampSlideSurface(regions: regions, scrim: treatment.scrim, opacity: 0)
            let lies = cover.map { cover -> [LampSlideSurface] in
                guard cover.strength > 0, cover.covered.intersects(bar.ring) else { return [off] }
                let holds = form == .plate && cover.covered.insetBy(dx: -0.5, dy: -0.5).contains(bar.ring)
                return holds ? [on] : [on, off]
            } ?? [off]
            // Then the theme's grounds.
            let candidates = [
                style.theme.accentColor, treatment.accent, treatment.text,
                readingTheme.foregroundColor, readingTheme.backgroundColor,
            ]
            var judged = judge(
                .rule, frame: name, blockID: nil, rect: bar.ring, on: lies, candidates: candidates,
                target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: picture
            )
            // Where none reaches 3:1 all round it, the one that reads best
            // under the stroke itself, judged again round it so the frame's
            // report still flags the ring (Codex).
            if judged.isShort {
                let regions = self.sampled([Self.fraction(bar.rect, of: size)], over: backdrop, in: size)
                let on = LampSlideSurface(regions: regions, scrim: treatment.scrim, opacity: strength)
                let off = LampSlideSurface(regions: regions, scrim: treatment.scrim, opacity: 0)
                let under = cover.map { cover -> [LampSlideSurface] in
                    guard cover.strength > 0, cover.covered.intersects(bar.rect) else { return [off] }
                    let holds = form == .plate && cover.covered.insetBy(dx: -0.5, dy: -0.5).contains(bar.rect)
                    return holds ? [on] : [on, off]
                } ?? [off]
                let stroke = judge(
                    .rule, frame: name, blockID: nil, rect: bar.rect, on: under, candidates: candidates,
                    target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: picture
                )
                judged = judge(
                    .rule, frame: name, blockID: nil, rect: bar.ring, on: lies, candidates: [stroke.ink],
                    target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: picture
                )
            }
            bar.colorHex = judged.ink
            marks.append(judged)
            return bar
        }
        // The words as the treatment judged them, for the agreement test.
        if reportsMarks != nil {
            let moments = regions.isEmpty ? 1 : max(sampled.count / regions.count, 1)
            marks += wordMarks(
                treatment, parts: parts, frame: name, accented: { id in accented.contains(id ?? "") },
                credit: { _ in name == nil },
                surfaces: { index in
                    [LampSlideSurface(
                        regions: (0..<moments).compactMap { moment in
                            sampled.indices.contains(moment * regions.count + index) ? sampled[moment * regions.count + index] : nil
                        },
                        scrim: treatment.scrim,
                        opacity: treatment.judgedOpacities.indices.contains(index) ? treatment.judgedOpacities[index] : 0
                    )]
                },
                picture: picture
            )
        }
        return FrameLook(
            name: name,
            frame: frame,
            ink: ink,
            cover: cover,
            rule: rule,
            treatment: treatment,
            report: name.map { name in
                LampPresentationFrameTreatment(
                    name: name,
                    text: treatment.text,
                    accent: treatment.accent,
                    scrim: treatment.scrim,
                    // Only a cover drawn: a plate before its frame's first
                    // part arrives is not.
                    cover: cover?.isShown == true ? strength : 0,
                    form: form,
                    contrast: treatment.drawnContrast,
                    askedInk: frame?.ink,
                    askedColor: backing?.color,
                    usedPreferred: treatment.usedPreferred,
                    inkOverruled: inheritedInk == nil ? treatment.inkOverruled : inheritedRefused,
                    colorOverruled: treatment.colorOverruled,
                    inkKept: inkResolves(frame?.ink, to: treatment.text),
                    inkUnread: frame?.ink != nil && style.theme.frameColor(frame?.ink) == nil,
                    treatment: treatment,
                    inheritedInk: inheritedInk,
                    ruleContrast: marks.first { $0.kind == .rule }?.contrast
                )
            },
            marks: marks
        )
    }

    /// What is asked of a frame's words over a picture: the frame's own
    /// ink, backing colour, form and floor, and, where the frame names no
    /// ink, the slide's own words' colour in its place (record 0065), as
    /// its words are drawn on a plain ground. The credit, in no frame,
    /// asks the slide's alone.
    func preference(for frame: LampPresentationFrame?) -> LampPresentationBackdrop.Preference? {
        guard var asked = frame?.readabilityPreference(theme: style.theme) else { return slide.readingPreference }
        if asked.ink == nil { asked.ink = slide.readingPreference?.ink }
        return asked
    }

    /// A frame's words on the slide's plain ground, where there is no
    /// picture to read (`LampPresentationFrame.plainLook(on:theme:)`).
    func plainLook(
        name: String?,
        frame: LampPresentationFrame?,
        parts: [Part],
        frameRect: CGRect?,
        in size: CGSize,
        unit: CGFloat,
        accented: Set<String> = []
    ) -> FrameLook {
        let theme = style.theme
        let ground = slide.backgroundColor.flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
            ?? theme.backgroundColor
        let backing = frame?.backing
        // Lamp's own choice, where the frame's isn't drawn, is the slide's
        // (record 0065): on the plate, and on the ground.
        let settled = frame?.plainLook(on: ground, theme: theme, lamp: { slide.groundInk(over: deckTheme, on: $0) })
        let ink = settled?.ink.map {
            Ink(
                text: Color(lampDeckHex: $0.text) ?? foreground,
                accent: Color(lampDeckHex: $0.accent) ?? accent,
                highlights: $0.highlights.compactMapValues { Color(lampDeckHex: $0) }
            )
        }
        // Where the frame settles nothing, its words are drawn as any word
        // on the slide is: on its own ground's ink, else the theme's.
        let lampInk = slide.groundInk(over: deckTheme)
        let text = settled?.ink?.text ?? lampInk?.text ?? theme.foregroundColor
        // The slide's own words' colour, where the frame names none Lamp can
        // read, and whether the settle turned it down (record 0071): it says
        // what was done, not what the frame wrote.
        let inheritedInk = frame != nil && theme.frameColor(frame?.ink) == nil ? slide.readingPreference?.ink : nil
        let inheritedRefused = inheritedInk.map { LampPresentationColor(hex: $0) != LampPresentationColor(hex: text) } ?? false
        let accentHex = settled?.ink?.accent ?? lampInk?.accent ?? theme.accentColor
        let reading = settled?.reading ?? ground
        let cover = settled?.plate.flatMap { plate in
            coverRect(form: .plate, backing: backing, parts: parts, frameRect: frameRect, unit: unit).map { rect in
                Cover(
                    rect: rect,
                    strength: settled?.plateOpacity ?? 1,
                    color: Color(lampDeckHex: plate) ?? background,
                    colorHex: plate,
                    radius: Self.radius(of: backing, unit: unit),
                    soft: false,
                    blurs: false,
                    isShown: parts.contains(where: \.isShown),
                    clip: frameRect
                )
            }
        }
        var marks: [LampSlideMark] = []
        // The theme's own accent first: the frame's may have been replaced
        // for the plate behind the words, not behind the rule.
        let rule = ruleBar(frame, parts: parts, unit: unit).map { bar in
            var bar = bar
            // On the plate where it holds the bar, on both where the bar
            // straddles its edge, else on the ground (Codex: a ring wider
            // than the plate's padding was judged on the ground alone).
            let plate = cover.map { $0.covered.insetBy(dx: -0.5, dy: -0.5) }
            let lies: [LampSlideSurface] = if let plate, plate.contains(bar.rect) {
                [LampSlideSurface(ground: reading)]
            } else if let plate, plate.intersects(bar.rect) {
                [LampSlideSurface(ground: reading), LampSlideSurface(ground: ground)]
            } else {
                [LampSlideSurface(ground: ground)]
            }
            let judged = judge(
                .rule, frame: name, blockID: nil, rect: bar.ring,
                on: lies,
                candidates: [theme.accentColor, accentHex, text, theme.foregroundColor, theme.backgroundColor],
                target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: nil
            )
            bar.colorHex = judged.ink
            marks.append(judged)
            return bar
        }
        if reportsMarks != nil {
            let treatment = LampPresentationBackdrop.Treatment(
                text: text, accent: accentHex, highlights: settled?.ink?.highlights ?? lampInk?.highlights ?? theme.highlights ?? [:],
                scrim: reading, scrimOpacity: 0, contrast: 0
            )
            marks += wordMarks(
                treatment, parts: parts, frame: name, accented: { id in accented.contains(id ?? "") },
                credit: { _ in name == nil },
                surfaces: { _ in [LampSlideSurface(ground: reading)] }, picture: nil
            )
        }
        let contrast = LampPresentationColor(hex: text).flatMap { ink in
            LampPresentationColor(hex: reading).map { LampPresentationColor.contrast(ink, $0) }
        } ?? 0
        return FrameLook(
            name: name,
            frame: frame,
            ink: ink,
            cover: cover,
            rule: rule,
            report: name.map { name in
                LampPresentationFrameTreatment(
                    name: name,
                    text: text,
                    accent: accentHex,
                    scrim: settled?.plate,
                    cover: cover?.isShown == true ? settled?.plateOpacity ?? 0 : 0,
                    form: backing?.drawnForm ?? .auto,
                    contrast: contrast,
                    askedInk: frame?.ink,
                    askedColor: backing?.color,
                    usedPreferred: (settled?.inkOverruled == false && settled?.colorOverruled == false)
                        && (frame?.ink != nil || settled?.plate != nil),
                    inkOverruled: inheritedInk == nil ? settled?.inkOverruled ?? false : inheritedRefused,
                    colorOverruled: settled?.colorOverruled ?? false,
                    inkKept: inkResolves(frame?.ink, to: text),
                    inkUnread: frame?.ink != nil && theme.frameColor(frame?.ink) == nil,
                    treatment: nil,
                    inheritedInk: inheritedInk,
                    ruleContrast: marks.first { $0.kind == .rule }?.contrast
                )
            },
            marks: marks
        )
    }

    /// Whether the ink a frame names is a colour the theme reads as `drawn`:
    /// kept, rather than a name Lamp couldn't read with its own drawn instead.
    func inkResolves(_ named: String?, to drawn: String) -> Bool {
        guard let hex = style.theme.frameColor(named), let asked = LampPresentationColor(hex: hex),
              let color = LampPresentationColor(hex: drawn) else { return false }
        return asked == color
    }

    /// A backing's corner radius, held within its padding, so a rounded
    /// corner never cuts away the cover under the words' corner.
    static func radius(of backing: LampPresentationFrameBacking?, unit: CGFloat) -> CGFloat {
        guard let backing else { return 0 }
        return CGFloat(min(backing.drawnRadius, backing.drawnPadding)) * unit
    }

    /// Where a frame's cover lies on the page: around its words with the
    /// backing's padding, those shown so far for a shade, every part of a
    /// revealing slide for a plate fitted to its text, so it is one size
    /// from the first step; or the frame itself for a plate that fills it.
    /// A shade's and a plate's words stand in from the frame by the padding
    /// (`LampPresentationFrame.wordsInset`), so the cover lies within it.
    private func coverRect(
        form: LampPresentationFrameBacking.Form,
        backing: LampPresentationFrameBacking?,
        parts: [Part],
        frameRect: CGRect?,
        unit: CGFloat
    ) -> CGRect? {
        let padding = CGFloat(backing?.drawnPadding ?? LampPresentationFrameBacking.defaultPadding) * unit
        if form == .plate {
            if backing?.drawnFit == .frame, let frameRect { return frameRect }
            return Self.union(parts.map(\.rect))?.insetBy(dx: -padding, dy: -padding)
        }
        return Self.union(parts.filter(\.isShown).map(\.rect))?.insetBy(dx: -padding, dy: -padding)
    }

    /// The frame's rule, sized from all its words so it doesn't grow as
    /// they arrive, and shown with the first of them: beside them on the
    /// reading direction's leading side, or above or below them. Its colour
    /// is settled where it stands.
    private func ruleBar(_ frame: LampPresentationFrame?, parts: [Part], unit: CGFloat) -> RuleBar? {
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
        return RuleBar(
            rect: rect, colorHex: style.theme.accentColor, isShown: parts.contains(where: \.isShown),
            ring: rect.insetBy(dx: -gap, dy: -gap)
        )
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
        // Softened under every shown word, whatever the cover's strength:
        // the words were judged on the picture softened (record 0071), and
        // a cover of none still lies under words to be read.
        let blurred = looks.compactMap(\.cover).filter { $0.isShown && $0.blurs }
        let rules = hidesWords ? [] : looks.compactMap(\.rule).filter(\.isShown)
        // A rule's ring is softened too, being judged so.
        let rings = looks.compactMap(\.rule).filter(\.isShown).map(\.ring)
        return ZStack(alignment: .topLeading) {
            if let picture, !blurred.isEmpty || !rings.isEmpty {
                // Placed exactly as the picture beneath it is, or the blur
                // would show a second picture slid against the first.
                LampPresentationVideoFrame(playback: playback(of: plan.background)) { frame in
                    focusedFill(frame?.image ?? picture.image, at: picture.url, size: size, pictureSize: frame?.size)
                }
                .blur(radius: LampPresentationBackdrop.softening * unit, opaque: true)
                .mask {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(blurred.enumerated()), id: \.offset) { _, cover in
                            coverShape(cover, fill: .black, unit: unit, in: size)
                        }
                        ForEach(Array(rings.enumerated()), id: \.offset) { _, ring in
                            Rectangle().fill(.black).frame(width: ring.width, height: ring.height).offset(x: ring.minX, y: ring.minY)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                }
            }
            ForEach(Array(drawn.enumerated()), id: \.offset) { _, cover in
                coverShape(cover, fill: cover.color.opacity(cover.strength), unit: unit, in: size)
            }
            ForEach(Array(rules.enumerated()), id: \.offset) { _, rule in
                Rectangle()
                    .fill(Color(lampDeckHex: rule.colorHex) ?? accent)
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
    /// the words and their padding. Either is kept within its frame.
    private func coverShape(_ cover: Cover, fill: Color, unit: CGFloat, in size: CGSize) -> some View {
        let feather = cover.soft ? Self.coverFeather * unit : 0
        let clip = cover.clip ?? CGRect(origin: .zero, size: size)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: cover.radius + feather, style: .continuous)
                .fill(fill)
                .frame(width: cover.rect.width + 2 * feather, height: cover.rect.height + 2 * feather)
                .blur(radius: feather / 2)
                .offset(x: cover.rect.minX - feather, y: cover.rect.minY - feather)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .mask(alignment: .topLeading) {
            Rectangle()
                .frame(width: max(clip.width, 0), height: max(clip.height, 0))
                .offset(x: clip.minX, y: clip.minY)
        }
    }
}

/// How a composed slide's frame set its words to be read (record 0071).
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
    /// What the words reach over what lies behind them, at the cover drawn.
    public var contrast: Double
    /// The frame's `ink` and its backing's `color`, as written.
    public var askedInk: String?
    public var askedColor: String?
    /// Whether what was asked for was used. False where nothing was asked,
    /// and where Lamp overruled it.
    public var usedPreferred: Bool
    /// The slide theme's `foregroundColor`, asked for in the frame's place
    /// where it names no ink (record 0065); nil where the frame names one,
    /// or the slide gives none.
    public var inheritedInk: String?
    /// The contrast the frame's rule keeps where it stands, in the best
    /// colour Lamp had; nil where it has no rule (record 0071).
    public var ruleContrast: Double?
    /// Whether that falls short of 3:1 in every colour Lamp had.
    public var ruleIsShort: Bool { ruleContrast.map { $0 < LampPresentationBackdrop.accentContrast } ?? false }
    /// Whether the ink the frame named, or inherited, and the backing
    /// colour it named, were each not used; one may stand while the other
    /// is overruled.
    public var inkOverruled: Bool
    public var colorOverruled: Bool
    /// Whether the ink the frame named is a colour Lamp read and drew: an
    /// ink name it couldn't read is not kept, though Lamp's own may be
    /// drawn in its place.
    public var inkKept: Bool
    /// Whether the ink the frame named is a name Lamp couldn't read as a
    /// colour (record 0071); its words take another in its place.
    public var inkUnread: Bool
    /// The picture's measure, where there is a picture.
    public var treatment: LampPresentationBackdrop.Treatment?

    public init(
        name: String, text: String, accent: String, scrim: String?, cover: Double,
        form: LampPresentationFrameBacking.Form, contrast: Double, askedInk: String?, askedColor: String?,
        usedPreferred: Bool, inkOverruled: Bool = false, colorOverruled: Bool = false, inkKept: Bool = false,
        inkUnread: Bool = false,
        treatment: LampPresentationBackdrop.Treatment?, inheritedInk: String? = nil, ruleContrast: Double? = nil
    ) {
        self.ruleContrast = ruleContrast
        self.inheritedInk = inheritedInk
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
        self.inkOverruled = inkOverruled
        self.colorOverruled = colorOverruled
        self.inkKept = inkKept
        self.inkUnread = inkUnread
        self.treatment = treatment
    }

    /// Whether the frame asked for a colour Lamp didn't use: its ink, its
    /// backing's colour, or both.
    public var wasOverruled: Bool { inkOverruled || colorOverruled }
}
