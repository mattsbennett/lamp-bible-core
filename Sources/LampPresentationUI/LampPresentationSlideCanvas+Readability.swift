#if canImport(SwiftUI)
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
        /// What its words were judged with and how, for the wash solve
        /// (record 0111); nil for the credit.
        var judged: LampPresentationJudgedAsk?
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
    func composedWords(_ composed: LampPresentationComposedPlan, unit: CGFloat, over backdrop: LampPresentationBackdropSource?) -> AnyView {
        AnyView(composedWordsContent(composed, unit: unit, over: backdrop))
    }

    @ViewBuilder
    private func composedWordsContent(_ composed: LampPresentationComposedPlan, unit: CGFloat, over backdrop: LampPresentationBackdropSource?) -> some View {
        // A chart a frame holds is laid out and judged as words are, on the
        // ground or a plate (record 0094), so there is one path for it.
        let measures = backdrop != nil || composed.frames.contains {
            $0.frame.rule != nil || $0.frame.backing?.drawnForm == .plate || $0.picture?.kind == .chart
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
                                softening: backdrop?.still.flatMap { url in
                                    backgroundStreams || !backdropLook.softened ? nil : backdropPicture(at: url).map { ($0, url) }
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
    private func report(_ looks: [FrameLook], over backdrop: LampPresentationBackdropSource?) {
        reportsFrameTreatments?(looks.compactMap(\.report))
        // Judged, or not: a picture behind that couldn't be read, or a frame
        // a wash could clear left unjudged over it, is never a list of none
        // (Codex, round 3 on item 5).
        if plan.background != nil {
            let unjudged = looks.contains { $0.judged.map { $0.washable && $0.ask == nil } ?? false }
            reportsAsks?(backdrop == nil || unjudged ? .unreadable : .judged(looks.compactMap(\.judged)))
        }
        guard let reportsBackdrop else { return }
        // The words covered most as drawn, the credit's included, stand for
        // the slide where one treatment is asked for.
        // Only words on the slide by now: a frame whose parts are all to come
        // draws no cover yet. A held chart's plate is no treatment of the
        // picture's (record 0094), so it stands for nothing here.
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
        backdrop: LampPresentationBackdropSource?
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
            let mine = parts[placed.id] ?? []
            let chart = placed.picture?.kind == .chart ? placed.picture?.id : nil
            // Asked of the plan, not of whether the picture's file could be
            // read: the chart stands on its plate either way (record 0094).
            let standing = chart != nil && composed.background != nil
            // Its plate fills the frame, so it is laid from the frame's
            // place even where all the frame's ink is cut (Codex, round 8).
            guard !mine.isEmpty || standing && frameRects[placed.id] != nil else { return nil }
            var look = look(
                name: placed.id, frame: placed.frame, parts: mine, frameRect: frameRects[placed.id],
                in: proxy.size, unit: unit, backdrop: backdrop, accented: accented, chart: chart,
                standing: standing
            )
            look.isShown = standing || mine.contains(where: \.isShown)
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
        _ credit: FrameLook, parts: [Part], frames: [FrameLook], in size: CGSize, backdrop: LampPresentationBackdropSource?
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
        backdrop: LampPresentationBackdropSource?,
        accented: Set<String> = [],
        chart: String? = nil,
        standing: Bool = false
    ) -> FrameLook {
        // A held chart over a picture stands on a solid plate, read as a
        // plain ground: the picture takes no part (record 0094, Codex's
        // fourth round), whether or not its file could be read.
        if standing {
            return plainLook(
                name: name, frame: frame, parts: parts, frameRect: frameRect, in: size, unit: unit, accented: accented,
                chart: chart, standing: true
            )
        }
        guard let backdrop else {
            return plainLook(
                name: name, frame: frame, parts: parts, frameRect: frameRect, in: size, unit: unit, accented: accented,
                chart: chart
            )
        }
        let regions = parts.map { Self.fraction($0.rect, of: size) }
        let sampled = sampled(regions, over: backdrop, in: size)
        // Judged once, in core (record 0111): the frame's ask with the
        // slide's own words' colour where it names no ink (record 0065), and
        // again without it where that turned down a backing it named
        // (Codex, round 4 on 0071).
        let ask = LampPresentationFrameAsk(
            name: name ?? "",
            regions: sampled,
            moments: regions.isEmpty ? 1 : sampled.count / regions.count,
            // A video's frames are not read here, so the words are set to
            // read over any grey one may show (record 0072).
            tones: movingTones,
            asked: preference(for: frame),
            own: frame?.readabilityPreference(theme: style.theme),
            laidOut: false
        )
        guard let judged = LampPresentationAssetImageCache.judgement(
            of: ask, over: backdrop, aspectRatio: style.aspectRatio, theme: readingTheme, look: backdropLook
        ) else {
            return plainLook(name: name, frame: frame, parts: parts, frameRect: frameRect, in: size, unit: unit, accented: accented)
        }
        let treatment = judged.treatment
        let inheritedInk = judged.inheritedInk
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
        let moments = regions.isEmpty ? 1 : max(sampled.count / regions.count, 1)
        /// What part `index` of these words was judged on: its region at each
        /// moment, at the cover the treatment's checks assumed.
        func surface(_ index: Int) -> LampSlideSurface {
            LampSlideSurface(
                regions: (0..<moments).compactMap { moment in
                    sampled.indices.contains(moment * regions.count + index) ? sampled[moment * regions.count + index] : nil
                },
                scrim: treatment.scrim,
                opacity: treatment.judgedOpacities.indices.contains(index) ? treatment.judgedOpacities[index] : 0
            )
        }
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
            let judged = ruleOverPicture(
                bar, frame: name, cover: cover, form: form, scrim: treatment.scrim, strength: strength,
                candidates: [
                    style.theme.accentColor, treatment.accent, treatment.text,
                    readingTheme.foregroundColor, readingTheme.backgroundColor,
                ],
                over: backdrop, in: size, picture: picture
            )
            bar.colorHex = judged.ink
            marks.append(judged)
            return bar
        }
        // The words as the treatment judged them, for the agreement test.
        if reportsMarks != nil {
            marks += wordMarks(
                treatment, parts: parts, frame: name, accented: { id in accented.contains(id ?? "") },
                credit: { _ in name == nil },
                surfaces: { [surface($0)] },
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
                    inkOverruled: judged.inkOverruled,
                    colorOverruled: treatment.colorOverruled,
                    inkKept: inkResolves(frame?.ink, to: treatment.text),
                    inkUnread: frame?.ink != nil && style.theme.frameColor(frame?.ink) == nil,
                    colorUnread: backing?.unreadable.contains("color") == true
                        || backing?.color != nil && style.theme.frameColor(backing?.color) == nil,
                    treatment: treatment,
                    inheritedInk: inheritedInk,
                    ruleContrast: marks.first { $0.kind == .rule }?.contrast
                )
            },
            marks: marks,
            judged: name.map { .init(name: $0, ask: ask, washable: ask.washable, uncovered: judged.uncovered) }
        )
    }

    /// A rule judged where it stands over the picture (record 0071): over its
    /// ring, on `cover` where it lies wholly within one that stays, as a
    /// plate sized for every part does; off it where it lies outside any;
    /// and on both where it meets a cover that may not hold it, as a shade
    /// grows with a reveal while the rule, sized for every part so nothing
    /// on the slide moves, does not. Where none of `candidates` reaches 3:1
    /// all round it, the one that reads best under the stroke itself,
    /// judged again round it so the frame's report still flags the ring
    /// (Codex).
    private func ruleOverPicture(
        _ bar: RuleBar, frame name: String?, cover: Cover?, form: LampPresentationFrameBacking.Form,
        scrim: String, strength: Double, candidates: [String], over backdrop: LampPresentationBackdropSource, in size: CGSize,
        picture: LampPresentationBackdrop?
    ) -> LampSlideMark {
        func surfaces(under rect: CGRect) -> [LampSlideSurface] {
            let regions = self.sampled([Self.fraction(rect, of: size)], over: backdrop, in: size)
            let on = LampSlideSurface(regions: regions, scrim: scrim, opacity: strength)
            let off = LampSlideSurface(regions: regions, scrim: scrim, opacity: 0)
            return cover.map { cover -> [LampSlideSurface] in
                guard cover.strength > 0, cover.covered.intersects(rect) else { return [off] }
                // Its rounded corners kept: a ring in the plate's bounds can
                // still lie partly over the picture there (Codex, round 5).
                let holds = form == .plate && cover.holds(rect)
                return holds ? [on] : [on, off]
            } ?? [off]
        }
        let lies = surfaces(under: bar.ring)
        let judged = judge(
            .rule, frame: name, blockID: nil, rect: bar.ring, on: lies, candidates: candidates,
            target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: picture
        )
        guard judged.isShort else { return judged }
        let stroke = judge(
            .rule, frame: name, blockID: nil, rect: bar.rect, on: surfaces(under: bar.rect), candidates: candidates,
            target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: picture
        )
        return judge(
            .rule, frame: name, blockID: nil, rect: bar.ring, on: lies, candidates: [stroke.ink],
            target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: picture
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
        accented: Set<String> = [],
        chart: String? = nil,
        standing: Bool = false
    ) -> FrameLook {
        let theme = style.theme
        let ground = slide.backgroundColor.flatMap { LampPresentationColor(hex: $0) != nil ? $0 : nil }
            ?? theme.backgroundColor
        let backing = frame?.backing
        // Lamp's own choice, where the frame's isn't drawn, is the slide's
        // (record 0065): on the plate, and on the ground. A held chart over
        // a picture stands on its solid plate, judged as a plain ground
        // there, core's look for it (record 0094).
        let settled = standing
            ? frame.flatMap { slide.heldChartLook(in: $0, over: deckTheme) }
            : frame?.plainLook(on: ground, theme: theme, lamp: { slide.groundInk(over: deckTheme, on: $0) })
        var ink = settled?.ink.map {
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
                    isShown: standing || parts.contains(where: \.isShown),
                    clip: frameRect
                )
            }
        }
        var marks: [LampSlideMark] = []
        // A chart a frame holds is drawn in an ink of the frame's always,
        // with its quieter text judged on what it is read on (record 0094).
        if let chart, let part = parts.first(where: { $0.blockID == chart }) {
            if ink == nil {
                ink = Ink(
                    text: Color(lampDeckHex: text) ?? foreground,
                    accent: Color(lampDeckHex: accentHex) ?? accent,
                    highlights: (lampInk?.highlights ?? theme.highlights ?? [:]).compactMapValues { Color(lampDeckHex: $0) }
                )
            }
            let quiet = quietMark(
                ink: text, part: part, frame: name, on: LampSlideSurface(ground: reading), flat: reading, picture: nil
            )
            ink?.quietens = quiet.ink != text
            marks.append(quiet)
        }
        // The theme's own accent first: the frame's may have been replaced
        // for the plate behind the words, not behind the rule; beside the
        // words only, not a chart the frame holds.
        let rule = ruleBar(frame, parts: parts.filter { chart == nil || $0.blockID != chart }, unit: unit).flatMap { bar -> RuleBar? in
            var bar = bar
            // A held chart's plate holds its rule and ring
            // (`LampPresentationFrame.ruleHeld(by:reach:)`), so it is judged
            // on the plate alone; in a frame too small for that, under
            // about 100 units, it is not drawn (record 0094).
            if standing {
                guard let cover, cover.strength > 0, cover.holds(bar.ring) else { return nil }
                let judged = judge(
                    .rule, frame: name, blockID: nil, rect: bar.ring, on: [LampSlideSurface(ground: reading)],
                    candidates: [theme.accentColor, accentHex, text, theme.foregroundColor, theme.backgroundColor],
                    target: LampPresentationBackdrop.accentContrast, isShown: bar.isShown, picture: nil
                )
                bar.colorHex = judged.ink
                marks.append(judged)
                return bar
            }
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
                credit: { _ in name == nil }, chart: chart,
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
                    colorUnread: backing?.unreadable.contains("color") == true
                        || backing?.color != nil && theme.frameColor(backing?.color) == nil,
                    treatment: nil,
                    inheritedInk: inheritedInk,
                    ruleContrast: marks.first { $0.kind == .rule }?.contrast
                )
            },
            marks: marks,
            // Not judged over the picture: one a wash could clear can't be
            // solved here (record 0111).
            judged: name.map { name in
                let preference = frame?.readabilityPreference(theme: style.theme)
                let washable = !standing && preference?.form ?? .auto == .auto && (preference?.floor ?? 0) <= 0
                return .init(name: name, ask: nil, washable: washable, uncovered: false)
            }
        )
    }

    /// Whether a chart's secondary text stays quieter than its ink (record
    /// 0094): one more judgement, of the ink at the chart's quietest share
    /// on the darkest ground quiet text stands on, `flat`, the one colour
    /// under the chart, tinted as an empty chart's panel is, at 3:1, the
    /// rule an accent keeps; then the full ink. Where nothing flat lies
    /// under it, the full ink alone. The mark's ink is the one drawn on
    /// `flat`, where most of it stands.
    func quietMark(
        ink: String, part: Part, frame name: String?, on surface: LampSlideSurface, flat: String?,
        picture: LampPresentationBackdrop?
    ) -> LampSlideMark {
        let colours = flat.flatMap(LampPresentationColor.init(hex:)).flatMap { under in
            LampPresentationColor(hex: ink).map { (under: under, ink: $0) }
        }
        // Judged where it reads least: on the placeholder panel, the flat
        // colour tinted toward the ink, which some quiet text stands on.
        let panelReads = colours.map { colours in
            let panel = colours.under.under(colours.ink, opacity: LampPresentationChartView.placeholderTint)
            let quiet = panel.under(colours.ink, opacity: LampPresentationChartView.quietest)
            return LampPresentationColor.contrast(quiet, panel) >= LampPresentationBackdrop.accentContrast
        } ?? false
        // The mark is the quiet ink as most of it is drawn, on the flat
        // colour itself.
        let quiet = colours.flatMap { colours in
            panelReads ? "#" + colours.under.under(colours.ink, opacity: LampPresentationChartView.quietest).hex : nil
        }
        return judge(
            .quiet, frame: name, blockID: part.blockID, rect: part.rect, on: [surface],
            candidates: (quiet.map { [$0] } ?? []) + [ink],
            target: LampPresentationBackdrop.accentContrast, isShown: part.isShown, picture: picture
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
        let placed = Self.ruleRects(rule, around: words, rightToLeft: layoutDirection == .rightToLeft, unit: unit)
        return RuleBar(
            rect: placed.rect, colorHex: style.theme.accentColor, isShown: parts.contains(where: \.isShown),
            ring: placed.ring
        )
    }

    /// Where a rule stands beside `words`, and the ring it is judged over:
    /// the bar and the gap round it.
    static func ruleRects(
        _ rule: LampPresentationFrameRule, around words: CGRect, rightToLeft: Bool, unit: CGFloat
    ) -> (rect: CGRect, ring: CGRect) {
        let weight = CGFloat(rule.drawnWeight) * unit
        let gap = ruleGap * unit
        let rect = switch rule.drawnEdge {
        case .leading:
            rightToLeft
                ? CGRect(x: words.maxX + gap, y: words.minY, width: weight, height: words.height)
                : CGRect(x: words.minX - gap - weight, y: words.minY, width: weight, height: words.height)
        case .top: CGRect(x: words.minX, y: words.minY - gap - weight, width: words.width, height: weight)
        case .bottom: CGRect(x: words.minX, y: words.maxY + gap, width: words.width, height: weight)
        }
        return (rect, rect.insetBy(dx: -gap, dy: -gap))
    }

    static func union(_ rects: [CGRect]) -> CGRect? {
        let kept = rects.filter { !$0.isNull && !$0.isEmpty }
        guard let first = kept.first else { return nil }
        return kept.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Every frame's cover and rule: the picture blurred behind each cover,
    /// as the sampler read it, where it is softened (`softening`, nil where
    /// it isn't), then the cover, then the rules. Placed from
    /// the page's top left whatever the reading direction, as the words'
    /// bounds are.
    private func covers(
        _ looks: [FrameLook],
        in size: CGSize,
        unit: CGFloat,
        softening picture: (image: Image, url: URL)?
    ) -> some View {
        let drawn = looks.compactMap(\.cover).filter { $0.isShown && $0.strength > 0 }
        // Softened under every shown word, whatever the cover's strength,
        // where the words were judged on the picture softened (record 0071):
        // a cover of none still lies under words to be read.
        let blurred = looks.compactMap(\.cover).filter { $0.isShown && $0.blurs }
        let rules = hidesWords ? [] : looks.compactMap(\.rule).filter(\.isShown)
        // A rule's ring is softened too, being judged so.
        let rings = looks.compactMap(\.rule).filter(\.isShown).map(\.ring)
        return ZStack(alignment: .topLeading) {
            if let picture, !blurred.isEmpty || !rings.isEmpty {
                // Placed exactly as the picture beneath it is, or the blur
                // would show a second picture slid against the first; and
                // laid on the slide's ground, as it is read, so a picture
                // with clear parts isn't softened into a darker copy of
                // itself (record 0128; Codex, round 3 on item 8).
                LampPresentationVideoFrame(playback: playback(of: plan.background)) { frame in
                    focusedFill(frame?.image ?? picture.image, at: picture.url, size: size, pictureSize: frame?.size)
                        .background(background)
                        // Flattened before the blur, or the blur takes the
                        // picture's clear parts apart from the ground.
                        .compositingGroup()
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
    /// Whether the backing colour the frame named is a name Lamp couldn't
    /// read as a colour: overruled on a held chart's plate (record 0094),
    /// which the validator says in its own words.
    public var colorUnread: Bool
    /// The picture's measure, where there is a picture.
    public var treatment: LampPresentationBackdrop.Treatment?

    public init(
        name: String, text: String, accent: String, scrim: String?, cover: Double,
        form: LampPresentationFrameBacking.Form, contrast: Double, askedInk: String?, askedColor: String?,
        usedPreferred: Bool, inkOverruled: Bool = false, colorOverruled: Bool = false, inkKept: Bool = false,
        inkUnread: Bool = false, colorUnread: Bool = false,
        treatment: LampPresentationBackdrop.Treatment?, inheritedInk: String? = nil, ruleContrast: Double? = nil
    ) {
        self.colorUnread = colorUnread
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

#endif
