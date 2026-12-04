import Foundation
import LampModuleKit

public enum LampPresentationDeckValidator {
    /// Every issue in `deck`, in a fixed order: the deck's own, then each
    /// slide's and, after it, each of its blocks'.
    ///
    /// Each part is a function of its own, never inlined, and the deepest
    /// calls (a slide's composed plan, its reading and reveal, and its
    /// attribution) are made from here rather than from under a slide's
    /// checks. One function holding every check had a Debug frame of 200 KB,
    /// and reached within 21 KB of the end of a 512 KB thread (record 0100);
    /// `LampPresentationDeckValidatorStackTests` holds it to a budget.
    public static func validate(_ deck: LampPresentationDeck) -> [LampPresentationDeckIssue] {
        var issues: [LampPresentationDeckIssue] = []
        deckIssues(deck, into: &issues)
        for (slideIndex, slide) in deck.slides.enumerated() {
            let slidePath = "slides[\(slideIndex)]"
            // The deepest of a slide's plans are asked here, where the frame
            // is small, and handed down: under a slide's checks, each ran
            // the stack 100 KB deeper (record 0100). Each is asked once and
            // handed to the next, which would otherwise build it again under
            // itself (record 0145). An arranged slide is read as its
            // projection is, by the layout it is projected as (record 0070).
            let plan = slide.plan
            let composed = slide.composedPlan(over: plan)
            let read = slide.layoutReading(composed: composed)
            let readPlan = composed == nil ? plan : read.plan
            let attribution = composed == nil ? nil : read.laidOutAttribution(plan: readPlan)
            let reveal = slide.revealPlan(plan: plan, composed: composed, attribution: attribution)
            slideIssues(slide, path: slidePath, composed: composed, in: deck, into: &issues)
            // Frames place words and never pair them: where they set a
            // passage beside a citation the stored order doesn't give it,
            // the room and a phone that draws the layout read different
            // credits (record 0070).
            if let composed, let attribution {
                for (severity, path, message) in attributionIssues(
                    slide, composed: composed, reading: read, readingPlan: readPlan, attribution: attribution,
                    path: slidePath
                ) {
                    issues.append(.init(severity: severity, path: path, message: message))
                }
            }
            slideContentIssues(
                slide, path: slidePath, plan: plan, composed: composed, reading: read, readingPlan: readPlan,
                reveal: reveal, in: deck, into: &issues
            )
            for (blockIndex, block) in slide.blocks.enumerated() {
                blockIssues(block, at: blockIndex, on: slide, path: slidePath, composed: composed, in: deck, into: &issues)
            }
        }
        return issues
    }

    /// The deck's own issues: its fields, its theme, its notes and its slide IDs.
    @inline(never)
    static func deckIssues(_ deck: LampPresentationDeck, into issues: inout [LampPresentationDeckIssue]) {
        func issue(
            _ severity: LampPresentationDeckIssue.Severity,
            _ path: String,
            _ message: String
        ) {
            issues.append(.init(severity: severity, path: path, message: message))
        }

        if deck.schemaVersion != LampPresentationDeck.currentSchemaVersion {
            issue(
                .error,
                "schemaVersion",
                "Expected schema version \(LampPresentationDeck.currentSchemaVersion)."
            )
        }
        if deck.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "id", "A deck ID is required.")
        }
        if deck.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "title", "A deck title is required.")
        }
        if deck.slides.isEmpty {
            issue(.error, "slides", "A deck must contain at least one slide.")
        }
        if let source = deck.source,
           source.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "source.id", "A linked source must have an ID.")
        }
        if deck.theme.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "theme.id", "A theme ID is required.")
        }
        if let typeface = deck.theme.typeface,
           typeface.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "theme.typeface", "A typeface must name a font family or system style.")
        }
        if let typeface = deck.theme.headingTypeface,
           typeface.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(
                .error,
                "theme.headingTypeface",
                "A heading typeface must name a font family or system style; omit it to use the body's."
            )
        }
        for (key, value) in [
            ("theme.backgroundColor", deck.theme.backgroundColor),
            ("theme.foregroundColor", deck.theme.foregroundColor),
            ("theme.accentColor", deck.theme.accentColor),
        ] where !isHexColor(value) {
            issue(.error, key, "Use a six-digit hexadecimal colour such as #111827.")
        }

        // A custom theme can pass every format check and still be unreadable
        // from the back of a room.
        for (key, value, floor, role) in [
            ("theme.foregroundColor", deck.theme.foregroundColor, 4.5, "Body text"),
            ("theme.accentColor", deck.theme.accentColor, 3.0, "Accent text"),
        ] {
            guard let ratio = contrastRatio(value, deck.theme.backgroundColor) else { continue }
            if ratio < floor {
                issue(
                    .warning,
                    key,
                    "\(role) contrasts with the background at only "
                        + "\(formattedRatio(ratio)):1; aim for \(formattedRatio(floor)):1 or more."
                )
            }
        }

        // Held to the accent's 3:1, WCAG's level for large and bold text,
        // which emphasised words on a slide always are; 4.5:1 is for body
        // text at reading size.
        for (name, value) in (deck.theme.highlights ?? [:]).sorted(by: { $0.key < $1.key }) {
            let path = "theme.highlights.\(name)"
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issue(.error, "theme.highlights", "A highlight needs a name for emphasis to give.")
            } else if !isHexColor(value) {
                issue(.error, path, "Use a six-digit hexadecimal colour such as #111827.")
            } else if let ratio = contrastRatio(value, deck.theme.backgroundColor), ratio < 3.0 {
                issue(
                    .warning,
                    path,
                    "Highlighted words contrast with the background at only "
                        + "\(formattedRatio(ratio)):1; aim for 3.0:1 or more."
                )
            }
            if LampPresentationTheme.isFrameHex(name) {
                issue(.warning, path, Self.hexHighlightNameMessage)
            }
        }

        // The deck's type (record 0066): nothing in it stops a deck opening,
        // so every fault is a warning.
        if deck.theme.$type.isUnreadable {
            issue(.warning, "theme.type", Self.unreadableTypeMessage)
        }
        if let type = deck.theme.type {
            typeIssues(type, path: "theme.type").forEach { issue($0.0, $0.1, $0.2) }
        }

        if deck.followsManuscript {
            if let kind = deck.source?.kind, kind != .devotional, kind != .writing {
                issue(
                    .warning,
                    "speakerNotesSource",
                    "Notes can only follow a devotional or writing source, and this deck's "
                        + "is \(kind.rawValue). Its notes will stay as written."
                )
            } else if deck.source == nil {
                issue(
                    .warning,
                    "speakerNotesSource",
                    "Notes follow the manuscript but this deck is linked to no writing."
                )
            }
            if deck.slides.allSatisfy({ ($0.notesAnchor ?? "").trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty }) {
                issue(
                    .warning,
                    "slides",
                    "Notes follow the manuscript but no slide says where its passage "
                        + "begins. Give each spoken slide a notesAnchor."
                )
            }
        }

        let slideIDs = deck.slides.map(\.id)
        for duplicate in duplicates(in: slideIDs) {
            issue(.error, "slides", "Slide ID '\(duplicate)' is duplicated.")
        }
    }

    /// A slide's issues before its attribution's: its ID, its blocks and notes,
    /// and its composition.
    @inline(never)
    static func slideIssues(
        _ slide: LampPresentationSlide, path slidePath: String, composed: LampPresentationComposedPlan?,
        in deck: LampPresentationDeck, into issues: inout [LampPresentationDeckIssue]
    ) {
        func issue(
            _ severity: LampPresentationDeckIssue.Severity,
            _ path: String,
            _ message: String
        ) {
            issues.append(.init(severity: severity, path: path, message: message))
        }

        if slide.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "\(slidePath).id", "A slide ID is required.")
        }
        if slide.layout != .blank && slide.blocks.isEmpty {
            issue(.error, "\(slidePath).blocks", "This layout needs at least one content block.")
        }
        if slide.speakerNotes.count > 5_000 {
            issue(.warning, "\(slidePath).speakerNotes", "Speaker notes exceed 5,000 characters.")
        }

        if let composition = slide.composition {
            compositionIssues(
                composition, composed: composed, slide: slide, deck: deck.theme, aspectRatio: deck.aspectRatio,
                path: slidePath
            ).forEach { issue($0.0, $0.1, $0.2) }
        }
    }

    /// A slide's issues after its attribution's: what it doesn't draw, its
    /// passages and crowding, its form, ground and theme, its reveal, what it
    /// plays, and its block IDs.
    @inline(never)
    static func slideContentIssues(
        _ slide: LampPresentationSlide, path slidePath: String, plan: LampPresentationSlidePlan,
        composed: LampPresentationComposedPlan?, reading read: LampPresentationSlide,
        readingPlan readPlan: LampPresentationSlidePlan, reveal: LampPresentationRevealPlan,
        in deck: LampPresentationDeck, into issues: inout [LampPresentationDeckIssue]
    ) {
        func issue(
            _ severity: LampPresentationDeckIssue.Severity,
            _ path: String,
            _ message: String
        ) {
            issues.append(.init(severity: severity, path: path, message: message))
        }

        // Blocks a layout will never draw. The deck is still valid — an
        // older deck should not stop opening — but the author has said
        // something the slide cannot show, and silence here is what sent
        // deck authors reading the renderer to find out. `plan` is the
        // slide's, `readPlan` its reading's, handed down (record 0145).
        // A composed slide draws its words in frames, one picture
        // behind them and the picture beside them a frame holds,
        // whatever its layout would leave out; a picture or chart not
        // drawn is said to be, with why (record 0080).
        for ignored in composed?.ignored ?? [] {
            let index = slide.blocks.firstIndex(of: ignored).map(String.init) ?? "?"
            issue(.warning, "\(slidePath).blocks[\(index)]", composed?.undrawnMessage(for: ignored) ?? "")
        }
        for ignored in composed == nil ? plan.ignored : [] {
            let index = slide.blocks.firstIndex(of: ignored).map(String.init) ?? "?"
            issue(
                .warning,
                "\(slidePath).blocks[\(index)]",
                "A \(slide.layout.rawValue) slide does not draw \(ignored.kind.rawValue) "
                    + "content\(ignoredHint(for: ignored, layout: slide.layout)). "
                    + "Move it to another slide or change the layout."
            )
        }

        // Several passages sharing one attribution read as one passage with
        // a list of sources under it.
        // Only quoted matter counts. A slide with a bulleted list, one
        // quotation and its citation has one thing quoted, not two.
        // The group's own citation, not any: a citation standing alone
        // before them credits none of the quotations after it. An
        // arranged slide is read as its projection is, by the layout it
        // is projected as (record 0070): `read`.
        let quoted = readPlan.quoteGroups
            .map { group in
                (group.quotations.filter { $0.kind == .quotation || $0.kind == .scripture }, group.citation)
            }
            .filter { !$0.0.isEmpty }
        // On an arranged slide too: its passages are paired by the
        // stored order, as a layout's are (record 0070).
        if quoted.count == 1,
           let only = quoted.first?.0,
           only.count > 1,
           quoted.first?.1 != nil,
           read.layout == .scripture || read.layout == .quotation
               || read.layout == .titleAndBody || read.layout == .title
               || read.layout == .closing {
            issue(
                .warning,
                "\(slidePath).blocks",
                "\(only.count) quotations share one citation. Give each "
                    + "its own, directly after it, or join passages from the same "
                    + "place into one quotation with an ellipsis."
            )
        }

        // Text scales down to 45% before it is clipped, so an over-full
        // slide passes every other check and simply becomes unreadable.
        if composed == nil, let crowding = crowdingMessage(for: plan, layout: slide.layout) {
            issue(.warning, "\(slidePath).blocks", crowding)
        }

        // A variant on a layout that has no such form draws the plain
        // layout, which the author should know.
        if let variant = slide.variant, variant != .none, !variant.layouts.contains(slide.layout) {
            let names = variant.layouts.map(\.rawValue).sorted().joined(separator: " or ")
            issue(
                .warning,
                "\(slidePath).variant",
                "A \(variant.rawValue) is a form of a \(names) slide; this \(slide.layout.rawValue) slide is drawn plain."
            )
        }
        if slide.drawnVariant == .comparison, plan.columnGroups.count < 2 {
            issue(
                .warning,
                "\(slidePath).variant",
                "A comparison marks the words in which columns differ, and this slide has fewer than two."
            )
        }
        // A column too long to mark marks nothing (record 0105).
        if slide.comparisonIsTooLongToMark {
            issue(
                .warning,
                "\(slidePath).variant",
                "A column here reads more than \(LampPresentationComparison.mostWords) words, too long to compare "
                    + "word by word, so where the columns differ isn't marked. Shorten it: a column reads best at "
                    + "a few dozen words."
            )
        }
        // How a comparison marks its columns (record 0105): read on a
        // comparison only, and a mode Lamp doesn't know reads as the first.
        if slide.compare != nil || slide.$compare.isUnreadable {
            if slide.drawnVariant != .comparison {
                issue(
                    .warning,
                    "\(slidePath).compare",
                    "Only a comparison marks columns, so compare is not read on this slide."
                )
            } else if slide.$compare.isUnreadable {
                issue(
                    .warning,
                    "\(slidePath).compare",
                    "A comparison's compare is first, majority or each; this one is read as first."
                )
            }
        }

        // A slide's own ground is held to the theme's own floor for words,
        // since the words can only take one of the theme's two grounds.
        if let ground = slide.backgroundColor {
            if !isHexColor(ground) {
                issue(.error, "\(slidePath).backgroundColor", "Use a six-digit hexadecimal colour such as #111827.")
            } else if let ink = deck.theme.ink(on: ground), ink.contrast < 4.5 {
                issue(
                    .warning,
                    "\(slidePath).backgroundColor",
                    "Neither of the theme's colours reads well on this background: the words "
                        + "contrast at only \(formattedRatio(ink.contrast)):1; aim for 4.5:1 or more."
                )
            }
        }

        // A slide's own theme (record 0065) is laid over the deck's and
        // never stops a deck opening, so every fault is a warning.
        if slide.$theme.isUnreadable {
            issue(
                .warning,
                "\(slidePath).theme",
                "A slide's theme is an object of colours, typefaces, highlights and type; this one isn't, "
                    + "so the slide takes the deck's."
            )
        }
        if let override = slide.theme {
            let ground = slide.backgroundColor.flatMap { isHexColor($0) ? $0 : nil } ?? deck.theme.backgroundColor
            slideThemeIssues(override, ground: ground, path: "\(slidePath).theme").forEach { issue($0.0, $0.1, $0.2) }
        }
        // A slide's design (record 0127), read leniently: every fault a
        // warning.
        designIssues(slide, composed: composed, path: slidePath).forEach { issue($0.0, $0.1, $0.2) }

        // A reveal with nothing to bring in a part at a time leaves the
        // slide arriving whole; said, so no one rehearses clicks that
        // will not come.
        if slide.reveal == .stepwise, reveal.units.isEmpty {
            issue(
                .warning,
                "\(slidePath).reveal",
                slide.layout == .image
                    ? "An image slide arrives whole. Reveal brings in passages, list items and columns."
                    : "This slide has only one part to bring in, so it arrives whole. Reveal brings in "
                        + "each passage, list item or column in turn."
            )
        }
        if slide.revealsEmphasis == true, !reveal.emphasisStep {
            issue(
                .warning,
                "\(slidePath).revealsEmphasis",
                "No words on this slide are emphasised, or only a zoomed timeline's, which are lit "
                    + "throughout, so there is nothing to light up."
            )
        }

        // One video plays on a slide: the picture behind it's, else the
        // first that has one, of those Lamp can play (the others are
        // warned of as unplayable below).
        // A composed slide plays what it draws: the picture behind it and
        // the one a frame holds (record 0069, amended), its
        // `pictureBehind` and `pictureBeside`, as `playedClip` and
        // `playback` ask them, read here from the plans already made.
        // Asked inside the closure, whose frame is its own, so that this
        // function's Debug frame stays small (record 0100).
        // A background block naming a design's still is drawn as the still,
        // which plays nothing (record 0127), whatever it carries (Codex,
        // round 1 on item 8); and on a slide that draws a design, only what
        // its layout or composition draws plays, not a picture behind the
        // still displaced (round 2).
        let designStill = slide.design?.drawnStill
        let drawnByLayout = designStill == nil || composed != nil ? [] : Set(plan.drawn.map(\.id))
        let drawnMedia = { (index: Int) in
            let block = slide.blocks[index]
            guard designStill == nil || !(block.isBackground && block.assetPath == designStill) else { return false }
            if composed == nil { return designStill == nil || drawnByLayout.contains(block.id) }
            return [plan.background?.id, composed?.heldPicture?.id].contains(block.id)
        }
        // Those that may loop, as `playback` asks it: a picture with a
        // clip plays the clip, and is said to below.
        let videos = slide.blocks.indices.filter(drawnMedia).filter {
            slide.blocks[$0].playableLoop.map(isSafeAssetPath) == true
        }
        let playedVideo = videos.first { slide.blocks[$0].isBackground } ?? videos.first
        for index in videos where index != playedVideo {
            issue(
                .warning,
                "\(slidePath).blocks[\(index)].video",
                "A slide plays one video, the picture behind it's or else the first; this picture is shown still."
            )
        }

        // One clip plays on a slide, chosen as its video is.
        let clips = slide.blocks.indices.filter(drawnMedia).filter {
            slide.blocks[$0].kind == .image && slide.blocks[$0].clip.map { $0.origin != .unplayable } == true
        }
        let playedClip = clips.first { slide.blocks[$0].isBackground } ?? clips.first
        for index in clips where index != playedClip {
            issue(
                .warning,
                "\(slidePath).blocks[\(index)].clip",
                "A slide plays one clip, the picture behind it's or else the first; this picture is shown still."
            )
        }

        let blockIDs = slide.blocks.map(\.id)
        for duplicate in duplicates(in: blockIDs) {
            issue(.error, "\(slidePath).blocks", "Block ID '\(duplicate)' is duplicated.")
        }
    }

    /// A slide's design's issues (record 0127), each a warning: one that
    /// isn't an object, a field Lamp can't read, a design with no still to
    /// draw, a drawn design with no page or no `drawn.with` (0140), and, where the page drew frames, a background block naming its
    /// still, which a Lamp that doesn't know designs draws under the
    /// layout's words, and a slide with no composition to put its words in
    /// the frames.
    @inline(never)
    static func designIssues(
        _ slide: LampPresentationSlide, composed: LampPresentationComposedPlan?, path slidePath: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        let path = "\(slidePath).design"
        if slide.$design.isUnreadable {
            issues.append((
                .warning, path,
                "A slide's design is an object of its page, settings, still and what drew it; this one isn't, "
                    + "so the slide is drawn without it."
            ))
        }
        guard let design = slide.design else { return issues }
        let fields: [(String, String)] = [
            ("page", "A design's page is a file in the workspace's Assets, such as Assets/steps.html; this one "
                + "isn't, so it is left out."),
            ("still", "A design's still is a file in Assets, such as Assets/steps-3f9a.png; this one isn't, so "
                + "the slide is drawn as if it had no design."),
            ("settings", "A design's settings are an object of names; these aren't, so they are left out."),
            ("drawn", "A design's drawn is an object of with and frames; this one isn't, so it is left out."),
            ("drawn.with", "drawn.with is the fingerprint render_design gave, as text; this one isn't, so it is "
                + "left out."),
            ("drawn.frames", "drawn.frames is a list of frames; this one isn't, so it is left out."),
        ]
        // A page or still set in code rather than read from a file isn't
        // checked as it is read, so its path is checked here (Codex, round 1
        // on item 8).
        let unsafe: Set<String> = Set([("page", design.page), ("still", design.still)].compactMap { field, value in
            value.map { isSafeAssetPath($0) ? nil : field } ?? nil
        })
        for (field, message) in fields where design.unreadable.contains(field) || unsafe.contains(field) {
            issues.append((.warning, "\(path).\(field)", message))
        }
        for field in design.unreadable.filter({ $0.hasPrefix("settings.") }).sorted() {
            issues.append((
                .warning, "\(path).\(field)",
                "A setting is true or false, a number, or text of at most "
                    + "\(LampPresentationSlideDesign.longestText) characters; this one isn't, so it is left out."
            ))
        }
        if design.still == nil, !design.unreadable.contains("still") {
            issues.append((
                .warning, "\(path).still",
                "This design names no still, so the slide is drawn as if it had no design. Give it the still "
                    + "render_design wrote."
            ))
        }
        // A drawn design with no page, or no fingerprint of what drew it, is
        // drawn as stored and never checked: render_deck can't say when it
        // is stale, and Studio can't draw it again (record 0140).
        // A still Lamp can draw: one it can't is warned of above, and the
        // slide drawn as if it had no design (Codex, on item 10's ninth
        // commit).
        if design.drawnStill != nil {
            if design.page == nil, !design.unreadable.contains("page") {
                issues.append((
                    .warning, "\(path).page",
                    "This design names no page, so it is drawn as stored and never checked against what drew "
                        + "it. Paste the use render_design gave, page and all."
                ))
            }
            if design.drawn?.with == nil, !design.unreadable.contains("drawn"), !design.unreadable.contains("drawn.with") {
                issues.append((
                    .warning, "\(path).drawn.with",
                    "This design has no drawn.with, the fingerprint of what drew it, so it is never checked for "
                        + "staleness. Paste the use render_design gave, drawn and all."
                ))
            }
        }
        // Sync carries only files directly in Assets: a still deeper down
        // draws here and is missing on every other device (Codex, round 6
        // on item 8).
        if let still = design.drawnStill, !Self.travelsWithItsDeck(still) {
            issues.append((
                .warning, "\(path).still",
                "This still isn't directly in Assets, so it doesn't sync: other devices draw the slide as if it "
                    + "had no design. Keep it as render_design writes it, such as Assets/steps-3f9a.png."
            ))
        }
        guard design.drewFrames, let still = design.drawnStill else { return issues }
        for (index, block) in slide.blocks.enumerated() where block.isBackground && block.assetPath == still {
            issues.append((
                .warning, "\(slidePath).blocks[\(index)]",
                "This picture is the design's still, and the design drew frames: a Lamp that doesn't know "
                    + "designs draws it behind the layout's words, across cards drawn for the frames. Leave it "
                    + "out; the design draws the still."
            ))
        }
        if composed == nil {
            issues.append((
                .warning, path,
                "This design drew frames for words, but the slide has no composition to set them in: the "
                    + "layout's words lie across what was drawn for the frames. Give the slide the composition "
                    + "render_design returned."
            ))
        }
        return issues
    }

    /// One block's issues, at `blockIndex` on `slide`.
    @inline(never)
    static func blockIssues(
        _ block: LampPresentationBlock, at blockIndex: Int, on slide: LampPresentationSlide, path slidePath: String,
        composed: LampPresentationComposedPlan?, in deck: LampPresentationDeck,
        into issues: inout [LampPresentationDeckIssue]
    ) {
        func issue(
            _ severity: LampPresentationDeckIssue.Severity,
            _ path: String,
            _ message: String
        ) {
            issues.append(.init(severity: severity, path: path, message: message))
        }

        let blockPath = "\(slidePath).blocks[\(blockIndex)]"
        if block.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "\(blockPath).id", "A content block ID is required.")
        }
        // A video's tones (record 0072): never an error, since the
        // words are then judged against every grey, as before.
        if let message = Self.videoRangeIssue(block) {
            issue(.warning, "\(blockPath).videoRange", message)
        }
        // A wash (record 0111): never an error, since a wash Lamp can't
        // use is drawn as none.
        if let message = Self.washIssue(block) {
            issue(.warning, "\(blockPath).wash", message)
        }
        if let focus = block.focus {
            if !focus.isValid {
                issue(.error, "\(blockPath).focus", "A focus's x and y each run from 0 to 1.")
            } else if block.kind != .image {
                issue(.warning, "\(blockPath).focus", "Only a picture has a focus.")
            } else if !block.isBackground {
                issue(
                    .warning,
                    "\(blockPath).focus",
                    "A focus moves a picture behind the slide, which is cropped to fill it. "
                        + "A picture beside the words is shown whole."
                )
            }
        }
        if let figure = block.figure, figure != .none {
            figureIssues(figure, block: block, path: blockPath).forEach { issue($0.0, $0.1, $0.2) }
            if block.kind == .body, composed?.drawn.contains(where: { $0.id == block.id }) == true {
                issue(
                    .warning,
                    "\(blockPath).figure",
                    "In a frame a figure's lines are drawn as text; give the figure a slide of its own to draw it."
                )
            } else if block.kind == .body, !LampPresentationFigure.isDrawn(on: slide.layout) {
                issue(
                    .warning,
                    "\(blockPath).figure",
                    "A \(slide.layout.rawValue) slide draws a figure's lines as a list; "
                        + "a figure is drawn on title-and-body, blank, scripture and quotation slides."
                )
            }
        }
        if block.$frame.isUnreadable {
            issue(
                .warning,
                "\(blockPath).frame",
                "This block's frame isn't a name Lamp can read, so Lamp reads the block as naming no frame."
            )
        }
        if let name = block.frame {
            if block.isBackground {
                issue(
                    .warning,
                    "\(blockPath).frame",
                    "A picture behind the slide fills it, so its frame is not read; a frame holds words, "
                        + "and the picture or chart the layout draws beside them."
                )
            } else if !block.kind.isFramed {
                // A picture or chart a frame doesn't hold is said
                // not to be drawn, with why, at the block itself.
                if composed == nil {
                    // Its layout's own warning says whether it
                    // draws the block at all.
                    issue(
                        .warning,
                        "\(blockPath).frame",
                        "This slide has no frame Lamp draws, so this block's frame is not read."
                    )
                }
            } else if composed == nil {
                issue(
                    .warning,
                    "\(blockPath).frame",
                    "This slide has no frame Lamp draws, so the block is drawn by its layout."
                )
            } else if let composed, composed.strays.contains(where: { $0.id == block.id }) {
                // Where it went, as the plan placed it: with the
                // block before it among the frames that hold no
                // picture, else the first of those, or under the
                // picture it captions (record 0080).
                let home = if case .frame(let frame) = composed.home(of: block.id) { frame } else { "" }
                let under = composed.pictureCaption?.id == block.id
                    && composed.frames.first { $0.id == home }?.picture != nil
                issue(
                    .warning,
                    "\(blockPath).frame",
                    "This slide draws no frame named '\(name)'; the block is drawn in frame '\(home)'"
                        + (under ? ", under the \(composed.heldPicture?.kind == .chart ? "chart" : "picture") it captions." : ".")
                )
            }
        }
        if block.map != nil, block.figure != .map {
            issue(.warning, "\(blockPath).map", "Only a map figure reads map options; this block is drawn without them.")
        }
        if let zoom = block.zoom {
            zoomIssues(zoom, block: block, path: blockPath).forEach { issue($0.0, $0.1, $0.2) }
        }
        if let tint = block.tint, tint != .none, block.kind != .image {
            issue(.warning, "\(blockPath).tint", "Only a picture can be tinted.")
        }
        if let motion = block.motion, motion != .none, block.kind != .image {
            issue(.warning, "\(blockPath).motion", "Only a picture can drift.")
        }
        if let clip = block.clip {
            clipIssues(clip, block: block).forEach { issue($0.0, "\(blockPath).clip", $0.1) }
        }
        if let video = block.video {
            if !isSafeAssetPath(video) {
                issue(
                    .error,
                    "\(blockPath).video",
                    "Use a relative path inside the presentation folder, such as Assets/clip.mp4."
                )
            } else if block.kind != .image {
                issue(.warning, "\(blockPath).video", "Only a picture can play a video; this one is not played.")
            } else if !LampPresentationVideo.isPlayable(video) {
                issue(
                    .warning,
                    "\(blockPath).video",
                    "Lamp plays .mp4, .mov and .m4v video; this picture is shown still."
                )
            }
        }
        if block.kind == .image {
            if block.assetPath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                issue(.error, "\(blockPath).assetPath", "An image block needs an asset path.")
            } else if let assetPath = block.assetPath,
                      !isSafeAssetPath(assetPath) {
                // Decks travel between machines, so a path that climbs
                // out of the presentations directory is refused here
                // rather than at every reader.
                issue(
                    .error,
                    "\(blockPath).assetPath",
                    "Use a relative path inside the presentation folder, such as Assets/photo.jpg."
                )
            }
            if block.altText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                issue(.warning, "\(blockPath).altText", "Describe the picture. VoiceOver reads the description while presenting, an untitled slide is listed by it, and an agent working on the deck learns from it what the picture shows.")
            }
        } else if block.kind == .chart {
            // A chart's text is an optional heading over its bars.
            for (severity, path, message) in chartIssues(block.chart) {
                issue(severity, "\(blockPath).\(path)", message)
            }
        } else if block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issue(.error, "\(blockPath).text", "This content block cannot be empty.")
        }
        if block.chart != nil && block.kind != .chart {
            issue(.error, "\(blockPath).chart", "A chart is supported on chart content.")
        }
        if LampPresentationQuoteTypography.applies(to: block, layout: slide.layout),
           hasTypedOuterQuotationMarks(block.text) {
            issue(
                .warning,
                "\(blockPath).text",
                "Lamp adds the quotation marks; remove these. Set "
                    + "\"typography\": \"verbatim\" to draw the text exactly as stored."
            )
        }
        if block.manuscriptCheck != nil {
            let checkable = block.kind == .quotation || block.kind == .scripture
            if !checkable {
                issue(
                    .warning,
                    "\(blockPath).manuscriptCheck",
                    "Only quotation and scripture content is checked against the "
                        + "manuscript, so this has no effect."
                )
            }
        }
        if block.listStyle != nil && block.kind != .body {
            issue(.error, "\(blockPath).listStyle", "List formatting is supported on body content.")
        }
        if block.placement != nil && block.kind != .image {
            issue(.error, "\(blockPath).placement", "Placement is supported on image content.")
        }
        if let reference = block.scriptureReference {
            if block.kind != .scripture {
                issue(
                    .error,
                    "\(blockPath).scriptureReference",
                    "A scripture reference is supported on scripture content."
                )
            }
            if reference.translationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issue(.error, "\(blockPath).scriptureReference.translationID", "A translation ID is required.")
            }
            if reference.bookNumber < 1 {
                issue(.error, "\(blockPath).scriptureReference.bookNumber", "A book number is required.")
            }
            if reference.chapterNumber < 1 {
                issue(.error, "\(blockPath).scriptureReference.chapterNumber", "A chapter number is required.")
            }
            if reference.startVerse < 1 || reference.endVerse < reference.startVerse {
                issue(
                    .error,
                    "\(blockPath).scriptureReference",
                    "Use a positive verse range in ascending order."
                )
            }
        }
        for (path, message) in emphasisIssues(in: block, theme: slide.drawnTheme(over: deck.theme)) {
            issue(.warning, "\(blockPath).\(path)", message)
        }
        if block.kind == .title && block.text.count > 90 {
            issue(.warning, "\(blockPath).text", "This title may be too long for a slide.")
        }
        if block.kind == .body && block.shownTextLength(on: slide.layout) > 700 {
            issue(.warning, "\(blockPath).text", "This body may be too dense for a slide.")
        }
    }

    /// Where an arranged slide's frames contradict its attribution, the
    /// stored order's pairing of passages and citations (record 0070): a
    /// citation crediting passages in two frames, a passage followed in its
    /// own frame by a citation that isn't its own, and on a two-column
    /// slide, a passage that falls under another frame's heading.
    ///
    /// `reading` is the slide's `layoutReading`, `readingPlan` its plan and
    /// `attribution` the slide's, handed down by the driver that holds
    /// them, so none is built again under this check (record 0145).
    static func attributionIssues(
        _ slide: LampPresentationSlide, composed: LampPresentationComposedPlan, reading: LampPresentationSlide,
        readingPlan: LampPresentationSlidePlan, attribution: LampPresentationAttribution, path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        let columns = reading.layout == .twoColumn ? readingPlan.columnGroups : []
        let headed = columns.contains { $0.heading != nil }
        let frameOf = Dictionary(
            composed.frames.flatMap { placed in placed.blocks.map { ($0.id, placed.id) } },
            uniquingKeysWith: { first, _ in first }
        )
        func at(_ id: String) -> String {
            "\(path).blocks[\(slide.blocks.firstIndex { $0.id == id }.map(String.init) ?? "?")]"
        }
        // What a citation closes, said as the layout reads it.
        let closes = if headed {
            "a citation credits the passages before it in its column, back to the previous citation or the "
                + "column's heading"
        } else if reading.layout == .twoColumn {
            "on two columns with no headings, a citation credits only the prose block just before it, which "
                + "is a column of its own"
        } else {
            "a citation credits every passage before it, back to the previous citation"
        }
        // Blocks that name no frame take the one before them, so a move
        // can carry them into another.
        let inherited = "Name the frame of any block that has none before moving it, since it takes the frame "
            + "of the block before it."
        for group in attribution.groups {
            guard let citation = group.citation else { continue }
            var frames: [String] = []
            for passage in group.quotations {
                if let frame = frameOf[passage.id], !frames.contains(frame) { frames.append(frame) }
            }
            guard frames.count > 1 else { continue }
            let named = frames.map { "'\($0)'" }.joined(separator: " and ")
            issues.append((
                .warning,
                at(citation.id),
                "This citation credits passages in frames \(named), as the blocks' order pairs them: \(closes). "
                    + "Reorder the blocks so it directly follows only the passages it credits; where one source "
                    + "is meant for passages in two frames, repeat the citation in each frame, or put the "
                    + "passages in one frame. \(inherited)"
            ))
        }
        // Each passage's citation, found once.
        var credited: [String: String?] = [:]
        for group in attribution.groups {
            for passage in group.quotations where credited[passage.id] == nil { credited[passage.id] = .some(group.citation?.id) }
        }
        for placed in composed.frames {
            // Walked once from the frame's end, knowing the next citation.
            var following: String?
            var found: [LampPresentationBlock] = []
            for block in placed.blocks.reversed() {
                if block.kind == .citation {
                    following = block.id
                } else if let own = credited[block.id], let following, own != following {
                    found.append(block)
                }
            }
            for block in found.reversed() {
                issues.append((
                    .warning,
                    at(block.id),
                    "In frame '\(placed.id)' this passage is followed by a citation that the blocks' order gives "
                        + "to other words (\(closes)), so a Lamp that draws the layout credits it differently. "
                        + "Reorder the blocks so the passage directly precedes its own citation; where its own "
                        + "citation stands in another frame, move that citation into this passage's frame. "
                        + inherited
                ))
            }
        }
        // A column runs from its heading to the next, in the blocks' order,
        // whatever frames they stand in: a passage in a frame with a heading
        // of its own belongs under one of them, and one in a frame with none
        // doesn't belong to a heading whose own frame holds the column's
        // other passages. A heading standing alone in a frame above its
        // passages is a column too.
        if headed {
            let headingFrames = Set(columns.compactMap { $0.heading.flatMap { frameOf[$0.id] } })
            for column in columns {
                let headingFrame = column.heading.flatMap { frameOf[$0.id] }
                let besideHeading = column.prose.contains { frameOf[$0.id] == headingFrame }
                for passage in column.prose {
                    guard let frame = frameOf[passage.id], let headingFrame, frame != headingFrame,
                          headingFrames.contains(frame) || besideHeading
                    else { continue }
                    issues.append((
                        .warning,
                        at(passage.id),
                        "This passage falls under another frame's heading: a column runs from its heading to the "
                            + "next, in the blocks' order. Put each heading directly before its own passages. "
                            + inherited
                    ))
                }
            }
        }
        return issues
    }

    /// What is wrong with a block's `videoRange`, read without its file:
    /// one Lamp can't read, out of order or past 0 to 1, naming no bytes, or
    /// on a picture that plays no file (record 0072).
    static func videoRangeIssue(_ block: LampPresentationBlock) -> String? {
        let fallback = "so the words over it are judged against every grey."
        if block.$videoRange.isUnreadable {
            return "A videoRange is an object of low, high and bytes; this one isn't, \(fallback)"
        }
        guard let range = block.videoRange else { return nil }
        if !range.unreadable.isEmpty || range.low == nil || range.high == nil || (range.bytes ?? -1) < 0 {
            return "A videoRange gives its low and high grey, each a number from 0 to 1, and the bytes of the "
                + "file measured; this one lacks one, \(fallback)"
        }
        if range.greys == nil {
            return "A videoRange's low and high run from 0 to 1, low no higher than high; this one doesn't, "
                + fallback
        }
        if block.movingFile == nil {
            return "This block is not a picture playing a file Lamp plays, a loop or a clip in the deck's folder, "
                + "so its videoRange is unused. Remove it."
        }
        return nil
    }

    /// What is wrong with a block's `wash` (record 0111): one that isn't a
    /// number, one outside 0 to 1, or one on a block that isn't the picture
    /// behind the slide. Asked of the block's own fields alone, in a frame
    /// of its own, to keep `blockIssues` small (record 0100).
    @inline(never)
    static func washIssue(_ block: LampPresentationBlock) -> String? {
        if block.$wash.isUnreadable {
            return "A wash is a number from 0 to 1; this one isn't, so the picture is drawn unwashed."
        }
        guard let wash = block.wash else { return nil }
        if !wash.isFinite || wash < 0 || wash > 1 {
            return "A wash runs from 0, none, to 1, the theme's ground alone; this one doesn't, "
                + "so the picture is drawn unwashed."
        }
        if !block.isBackground {
            return "Only the picture behind the slide is washed, and this block isn't one, so its wash is unused. "
                + "Remove it."
        }
        return nil
    }

    static let unreadableTypeMessage = "Type is an object of heading, body, label and citation, and a scale; "
        + "this one isn't, so it is read as if absent."

    /// What Lamp won't draw of a slide's own theme at `path`, on the slide's
    /// `ground` (record 0065). Held to the deck theme's floors: words 4.5:1,
    /// the accent and each highlight 3:1.
    static func slideThemeIssues(
        _ theme: LampPresentationSlideTheme, ground: String, path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        if theme.namesGround {
            issues.append((
                .warning,
                "\(path).backgroundColor",
                "A slide's ground is its own backgroundColor, beside its theme, so a Lamp that doesn't know "
                    + "slide themes draws it too; this one is ignored."
            ))
        }
        for (key, value, floor, role) in [
            ("foregroundColor", theme.foregroundColor, 4.5, "Body text"),
            ("accentColor", theme.accentColor, 3.0, "Accent text"),
        ] {
            guard let value else {
                if theme.unreadable.contains(key) {
                    issues.append((.warning, "\(path).\(key)", Self.slideColourMessage))
                }
                continue
            }
            if !isHexColor(value) {
                issues.append((.warning, "\(path).\(key)", Self.slideColourMessage))
            } else if let ratio = contrastRatio(value, ground), ratio < floor {
                issues.append((
                    .warning,
                    "\(path).\(key)",
                    "\(role) contrasts with this slide's background at only \(formattedRatio(ratio)):1; "
                        + "aim for \(formattedRatio(floor)):1 or more."
                ))
            }
        }
        for key in ["typeface", "headingTypeface"] {
            let value = key == "typeface" ? theme.typeface : theme.headingTypeface
            let blank = value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            if blank || theme.unreadable.contains(key) {
                issues.append((
                    .warning,
                    "\(path).\(key)",
                    "A typeface names a font family or system style; this slide takes the deck's."
                ))
            }
        }
        if theme.unreadable.contains("highlights") {
            issues.append((
                .warning,
                "\(path).highlights",
                "A slide's highlights are an object of names and colours; these are read as if absent."
            ))
        }
        for name in theme.unreadable.compactMap({ $0.hasPrefix("highlights.") ? String($0.dropFirst(11)) : nil }) {
            issues.append((.warning, "\(path).highlights.\(name)", Self.slideColourMessage))
        }
        for (name, value) in (theme.highlights ?? [:]).sorted(by: { $0.key < $1.key }) {
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append((
                    .warning,
                    "\(path).highlights",
                    "A highlight needs a name for emphasis to give; this one is left out."
                ))
            } else if !isHexColor(value) {
                issues.append((.warning, "\(path).highlights.\(name)", Self.slideColourMessage))
            } else if let ratio = contrastRatio(value, ground), ratio < 3.0 {
                issues.append((
                    .warning,
                    "\(path).highlights.\(name)",
                    "Highlighted words contrast with this slide's background at only "
                        + "\(formattedRatio(ratio)):1; aim for 3.0:1 or more."
                ))
            }
            if LampPresentationTheme.isFrameHex(name) {
                issues.append((.warning, "\(path).highlights.\(name)", Self.hexHighlightNameMessage))
            }
        }
        if theme.unreadable.contains("type") {
            issues.append((.warning, "\(path).type", Self.unreadableTypeMessage))
        }
        if let type = theme.type {
            issues.append(contentsOf: typeIssues(type, path: "\(path).type"))
        }
        return issues
    }

    /// A highlight named `#RRGGBB`: a frame naming it gets the colour that
    /// name spells (`LampPresentationTheme.frameColor`).
    private static let hexHighlightNameMessage =
        "A highlight's name spelled as a colour is read as that colour wherever a frame names it, never as "
            + "this highlight; give it a word for a name."

    private static let slideColourMessage =
        "Use a six-digit hexadecimal colour such as #111827; this slide takes the deck's."

    /// What Lamp won't draw, or draws other than written, of type tokens at
    /// `path` (record 0066). A value Lamp doesn't draw is read as absent,
    /// so the layer before gives it; a number out of range is clamped.
    static func typeIssues(
        _ type: LampPresentationTypeTokens, path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        func warn(_ at: String, _ message: String) { issues.append((.warning, "\(path).\(at)", message)) }
        for role in LampPresentationTypeRole.allCases {
            let key = role.rawValue
            if type.unreadable.contains(key) {
                warn(key, "A role's type is an object of weight, case, tracking and leading; this one isn't, "
                    + "so it is read as if absent.")
            }
            guard let style = type[role] else { continue }
            let names = role.weights.map(\.rawValue)
            let allowed = names.dropLast().joined(separator: ", ") + " or " + names.last!
            if style.unreadable.contains("weight") {
                warn("\(key).weight", "A weight is a word: \(allowed). This one is read as if absent.")
            } else if let weight = style.weight, style.drawnWeight(as: role) == nil {
                warn(
                    "\(key).weight",
                    LampPresentationTypeWeight(rawValue: weight) != nil
                        ? "A \(key) is set \(allowed), so its emphasis, drawn bold, is heavier than the words "
                            + "around it; '\(weight)' is read as if absent."
                        : "'\(weight)' is not a weight Lamp sets; use \(allowed). It is read as if absent."
                )
            }
            if !role.takesCase, style.textCase != nil || style.unreadable.contains("case") {
                warn("\(key).case", "Body text is never set in capitals or small capitals: uppercase would "
                    + "erase the difference between LORD and Lord. A subtitle or caption takes one under label. "
                    + "This case is read as if absent.")
            } else if style.unreadable.contains("case")
                || style.textCase.map({ LampPresentationTypeCase(rawValue: $0) == nil }) == true {
                warn("\(key).case", "A case is none, uppercase or small-caps; this one is read as if absent.")
            }
            if !role.takesTracking, style.tracking != nil || style.unreadable.contains("tracking") {
                warn("\(key).tracking", "Tracking is drawn on headings, labels and citations; body text keeps its "
                    + "spacing, and this is read as if absent.")
            } else if style.unreadable.contains("tracking") {
                warn("\(key).tracking", "Tracking is a number of em from -0.02 to 0.25; this one is read as if absent.")
            } else if let tracking = style.tracking, !LampPresentationResolvedType.trackings.contains(tracking) {
                warn("\(key).tracking", "Tracking runs from -0.02 to 0.25 em; this is set at "
                    + "\(Self.formattedNumber(style.drawnTracking(as: role) ?? 0)).")
            }
            if !role.takesLeading, style.leading != nil || style.unreadable.contains("leading") {
                warn("\(key).leading", "Leading is set on body text and labels; a \(key) keeps Lamp's, and this "
                    + "is read as if absent.")
            } else if style.unreadable.contains("leading") {
                warn("\(key).leading", "Leading is a fraction of the size from 0 to 0.5; this one is read as if absent.")
            } else if let leading = style.leading, !LampPresentationResolvedType.leadings.contains(leading) {
                warn("\(key).leading", "Leading runs from 0 to 0.5 of the size; this is set at "
                    + "\(Self.formattedNumber(style.drawnLeading(as: role) ?? 0)).")
            }
        }
        let scales = LampPresentationResolvedType.scales
        let scaleRange = "from \(Self.formattedNumber(scales.lowerBound)) to \(Self.formattedNumber(scales.upperBound))"
        if type.unreadable.contains("scale") {
            warn("scale", "A heading's scale is a number \(scaleRange); this one is read as if absent.")
        } else if let scale = type.scale, !scales.contains(scale) {
            let clamped = min(max(scale, scales.lowerBound), scales.upperBound)
            warn("scale", "A heading's scale, its size over the frame's prose, runs \(scaleRange); this is set at "
                + "\(Self.formattedNumber(clamped)).")
        }
        return issues
    }

    private static func formattedNumber(_ value: Double) -> String {
        String(format: "%g", value)
    }

    /// What is wrong with a slide's composition, at `path`, the slide's.
    static func compositionIssues(
        _ composition: LampPresentationComposition,
        composed: LampPresentationComposedPlan?,
        slide: LampPresentationSlide,
        deck: LampPresentationTheme,
        aspectRatio: LampPresentationAspectRatio,
        path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        // Colours are named by the slide's drawn theme (record 0065); the
        // grounds Lamp chooses between are the deck's own two.
        let theme = slide.drawnTheme(over: deck)
        let grounds: LampPresentationTheme? = deck
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        let base = "\(path).composition"
        var named = Set<String>()
        var drawnIndex: [String: Int] = [:]
        for (index, frame) in composition.frames.enumerated() {
            let framePath = "\(base).frames[\(index)]"
            if let name = frame.trimmedName {
                if !named.insert(name).inserted {
                    issues.append((.warning, "\(framePath).name", "Frame name '\(name)' is duplicated; the first is drawn."))
                } else if frame.isDrawable {
                    drawnIndex[name] = index
                }
            } else {
                issues.append((.warning, "\(framePath).name", "A frame needs a name, for its blocks to give as their frame."))
            }
            for (key, value, isPosition) in [
                ("x", frame.x, true), ("y", frame.y, true),
                ("width", frame.width, false), ("height", frame.height, false),
            ] {
                let fits = value.map { isPosition ? (0...1).contains($0) : $0 > 0 && $0 <= 1 } ?? false
                if !fits {
                    issues.append((
                        .warning,
                        "\(framePath).\(key)",
                        "A frame's x, y, width and height are fractions of the slide from 0 to 1, its width and height more than 0."
                    ))
                }
            }
            if frame.hasValidGeometry, !frame.liesOnSlide {
                issues.append((
                    .warning,
                    framePath,
                    "This frame runs off the slide: its x plus its width, and its y plus its height, are at most 1."
                ))
            }
            if frame.unreadable.contains("size") {
                issues.append((
                    .warning,
                    "\(framePath).size",
                    "This frame's size isn't a number Lamp can read; it runs from 14 to 160 design units. "
                        + "This frame starts at 48."
                ))
            }
            if frame.unreadable.contains("align") {
                issues.append((
                    .warning,
                    "\(framePath).align",
                    "This frame's align isn't a word Lamp can read; use leading, center or trailing. "
                        + "This frame is aligned leading."
                ))
            }
            if frame.unreadable.contains("anchor") {
                issues.append((
                    .warning,
                    "\(framePath).anchor",
                    "This frame's anchor isn't a word Lamp can read; use top, middle or bottom. "
                        + "This frame's words start at the top."
                ))
            }
            if let size = frame.size, !size.isFinite || !LampPresentationFrame.sizes.contains(size) {
                issues.append((
                    .warning,
                    "\(framePath).size",
                    "A frame's size runs from 14 to 160 design units; this frame starts at \(Int(frame.drawnSize))."
                ))
            }
            if let align = frame.align, LampPresentationFrame.Align(rawValue: align) == nil {
                issues.append((
                    .warning,
                    "\(framePath).align",
                    "'\(align)' is not an alignment Lamp draws; use leading, center or trailing. This frame is aligned leading."
                ))
            }
            // Type tokens (record 0066).
            if frame.unreadable.contains("type") {
                issues.append((.warning, "\(framePath).type", Self.unreadableTypeMessage))
            }
            if let type = frame.type {
                issues.append(contentsOf: typeIssues(type, path: "\(framePath).type"))
            }
            // End of type tokens.
            if let anchor = frame.anchor, LampPresentationFrame.Anchor(rawValue: anchor) == nil {
                issues.append((
                    .warning,
                    "\(framePath).anchor",
                    "'\(anchor)' is not an anchor Lamp draws; use top, middle or bottom. This frame's words start at the top."
                ))
            }
            // Frames sized together (record 0142).
            if frame.unreadable.contains("sizeWith") {
                issues.append((
                    .warning,
                    "\(framePath).sizeWith",
                    "This frame's sizeWith isn't text Lamp can read; it names the frames this one is sized with. "
                        + "This frame is sized alone."
                ))
            }
            // Readability (record 0071). A chart's frame over a picture
            // stands on a solid plate whatever its form, fit and opacity,
            // which its own warning says (record 0094).
            let standsAChart = composed?.background != nil && frame.trimmedName.map { drawnIndex[$0] == index } == true
                && composed?.frames.first { $0.picture?.kind == .chart }?.id == frame.trimmedName
            issues += readabilityIssues(frame, theme: theme, grounds: grounds, path: framePath, standsAChart: standsAChart)
        }
        // Readability (records 0071 and 0106): a backing is kept within its
        // own frame, but a frame lying over another can still put it under
        // that frame's words. Said here of a frame whose backing always lays
        // a cover. Lamp's automatic cover is laid only where the words need
        // it, which the drawing knows: `render_deck` says where one it drew
        // overlaps another frame.
        let drawn = drawnIndex.values.sorted()
        for index in drawn where composition.frames[index].asksForCover {
            let frame = composition.frames[index]
            guard let other = drawn.first(where: { $0 != index && frame.overlaps(composition.frames[$0]) }) else {
                continue
            }
            issues.append((
                .warning,
                "\(base).frames[\(index)].backing",
                "This frame's backing always lays a cover, which overlaps frame "
                    + "'\(composition.frames[other].trimmedName ?? "")' and can lie under its words; keep a frame "
                    + "with a shade, a plate or an opacity clear of the others."
            ))
        }
        if let composed {
            for placed in composed.frames where placed.drawn.isEmpty {
                guard let index = drawnIndex[placed.id] else { continue }
                issues.append((.warning, "\(base).frames[\(index)]", "No block is drawn in this frame."))
            }
            // A frame holding a picture or chart sizes its caption alone
            // (record 0142).
            for placed in composed.frames where placed.frame.drawnSizeWith != nil {
                guard let picture = placed.picture, let index = drawnIndex[placed.id] else { continue }
                issues.append((
                    .warning,
                    "\(base).frames[\(index)].sizeWith",
                    "This frame holds a \(picture.kind == .chart ? "chart" : "picture"), so it is sized alone: only frames holding "
                        + "words alone are sized together."
                ))
            }
            issues += heldChartIssues(
                composition, composed: composed, drawnIndex: drawnIndex, aspectRatio: aspectRatio,
                slide: slide, deck: deck, path: base
            )
        } else {
            issues.append((
                .warning,
                base,
                "This composition has no frame Lamp can draw, so the slide is drawn by its layout."
            ))
        }
        return issues
    }

    /// What is said of the frame holding a chart (record 0094), at `path`,
    /// the composition's: over a picture behind the slide, the backing's
    /// form, fit and opacity it names, which the plate it stands on doesn't
    /// read; and a frame smaller than the room a layout gives a chart,
    /// whose type is set for that room.
    static func heldChartIssues(
        _ composition: LampPresentationComposition,
        composed: LampPresentationComposedPlan,
        drawnIndex: [String: Int],
        aspectRatio: LampPresentationAspectRatio,
        slide: LampPresentationSlide,
        deck: LampPresentationTheme,
        path base: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        guard let held = composed.frames.first(where: { $0.picture?.kind == .chart }),
              let index = drawnIndex[held.id] else { return [] }
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        let frame = composition.frames[index]
        let framePath = "\(base).frames[\(index)]"
        // A rule's ring kept on the plate (after Codex's fifth to seventh
        // rounds): said where that grows the padding or cuts the radius.
        if composed.background != nil, let reach = frame.rule?.reach {
            let held = LampPresentationFrame.ruleHeld(by: frame.backing, reach: reach)
            let padding = frame.backing?.drawnPadding ?? LampPresentationFrameBacking.defaultPadding
            let radius = min(frame.backing?.drawnRadius ?? LampPresentationFrameBacking.defaultRadius, padding)
            if held.padding > padding || held.radius < radius {
                issues.append((
                    .warning,
                    framePath,
                    "This frame holds a chart over the picture behind the slide, on a solid plate that holds its "
                        + "rule and the room the rule is read in, so its padding is drawn at "
                        + "\(Self.plain(held.padding)) design units and its radius at \(Self.plain(held.radius))."
                ))
            }
        }
        if composed.background != nil, let backing = frame.backing {
            // Given, whether or not Lamp could read what was given.
            let named = [("form", backing.form != nil), ("fit", backing.fit != nil), ("opacity", backing.opacity != nil)]
                .filter { $0.1 || backing.unreadable.contains($0.0) }
                .map(\.0)
            if !named.isEmpty {
                let list = named.count == 1 ? named[0] : named.dropLast().joined(separator: ", ") + " and " + named[named.count - 1]
                issues.append((
                    .warning,
                    "\(framePath).backing",
                    "This frame holds a chart over the picture behind the slide, so it stands on a solid plate "
                        + "filling the frame, and its backing's \(list) \(named.count == 1 ? "is" : "are") not read; "
                        + "its padding, radius and color are."
                ))
            }
            // The plate's colour, decided as the canvas decides it, with no
            // part for the picture (after Codex's fourth round): said where
            // a colour the author named gives way.
            if let color = slide.drawnTheme(over: deck).frameColor(backing.color), LampPresentationColor(hex: color) != nil,
               let look = slide.heldChartLook(in: frame, over: deck), look.colorOverruled,
               let plate = look.plate, !LampPresentationBackdrop.sameHex(plate, color) {
                issues.append((
                    .warning,
                    "\(framePath).backing.color",
                    "Neither this frame's ink, the slide's nor the theme's reads at 4.5:1 on this frame's backing color "
                        + "\(color), so the chart it holds stands on \(plate) instead."
                ))
            }
        }
        // The room inside its padding, as the frame is drawn: on a plate
        // over a picture, else as written, on the deck's own grid, as the
        // canvas lays it out (Codex, round 2 on 0094).
        let least = LampPresentationFrame.leastChartSize
        if !frame.givesAChartItsRoom(overAPicture: composed.background != nil, aspectRatio: aspectRatio) {
            issues.append((
                .warning,
                framePath,
                "This frame holds a chart, whose type is set for the room a layout gives one, so its labels can "
                    + "crowd or be cut where the frame, inside its backing's padding, is narrower than "
                    + "\(Self.plain(least.width)) of the slide or lower than "
                    + "\(Self.plain(LampPresentationFrame.leastChartHeightSaid)) of it. "
                    + "Make the frame at least that size, with its padding."
            ))
        }
        return issues
    }

    /// What is wrong with a frame's ink, backing and rule (record 0071), at
    /// `path`, the frame's. Warnings all: Lamp draws a default for each.
    static func readabilityIssues(
        _ frame: LampPresentationFrame,
        theme: LampPresentationTheme,
        grounds groundTheme: LampPresentationTheme? = nil,
        path: String,
        standsAChart: Bool = false
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        // Colours are named by the slide's drawn theme (record 0065); the
        // grounds Lamp chooses between are the deck's own two.
        let groundTheme = groundTheme ?? theme
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        func warn(_ at: String, _ message: String) { issues.append((.warning, "\(path).\(at)", message)) }
        let colours = "name foreground, background, accent or one of the theme's highlights, or give #RRGGBB"
        func colour(_ at: String, _ value: String?, unreadable: Bool, what: String, otherwise: String) {
            if unreadable {
                warn(at, "This frame's \(what) isn't a colour Lamp can read; \(colours). \(otherwise)")
            } else if let value, theme.frameColor(value) == nil {
                warn(at, "'\(value)' is not a colour Lamp knows; \(colours). \(otherwise)")
            }
        }
        func word(_ at: String, _ value: String?, unreadable: Bool, known: [String], what: String, otherwise: String) {
            let choices = known.dropLast().joined(separator: ", ") + " or " + (known.last ?? "")
            if unreadable {
                warn(at, "This frame's \(what) isn't a word Lamp can read; use \(choices). \(otherwise)")
            } else if let value, !known.contains(value) {
                warn(at, "'\(value)' is not a \(what) Lamp draws; use \(choices). \(otherwise)")
            }
        }
        func number(_ at: String, _ value: Double?, unreadable: Bool, range: ClosedRange<Double>, what: String, drawn: String) {
            let span = "\(Self.plain(range.lowerBound)) to \(Self.plain(range.upperBound))"
            if unreadable {
                warn(at, "This frame's \(what) isn't a number Lamp can read; it runs from \(span). \(drawn)")
            } else if let value, !value.isFinite || !range.contains(value) {
                warn(at, "A frame's \(what) runs from \(span). \(drawn)")
            }
        }

        colour("ink", frame.ink, unreadable: frame.unreadable.contains("ink"), what: "ink",
               otherwise: "Lamp chooses this frame's ink.")
        if let named = theme.frameColor(frame.ink), let ink = LampPresentationColor(hex: named) {
            let grounds = [groundTheme.foregroundColor, groundTheme.backgroundColor].compactMap { LampPresentationColor(hex: $0) }
            if !grounds.isEmpty, grounds.allSatisfy({ LampPresentationColor.contrast(ink, $0) < LampPresentationBackdrop.targetContrast }) {
                warn("ink", "This frame's ink reaches 4.5:1 on neither of the theme's grounds, so Lamp will "
                    + "use its own wherever the ink doesn't read; give an ink that does, or a backing color it reads on.")
            }
        }

        if frame.unreadable.contains("backing") {
            warn("backing", "This frame's backing isn't an object Lamp can read; give form, fit, padding, radius, "
                + "color and opacity in one. Lamp covers the picture as reading needs.")
        }
        if let backing = frame.backing {
            let bad = backing.unreadable
            // A held chart's plate reads none of form, fit and opacity, which
            // its own warning says in place of these (record 0094).
            if !standsAChart {
                word("backing.form", backing.form, unreadable: bad.contains("form"),
                     known: LampPresentationFrameBacking.Form.allCases.map(\.rawValue), what: "backing form",
                     otherwise: "This frame's backing is auto.")
                word("backing.fit", backing.fit, unreadable: bad.contains("fit"),
                     known: LampPresentationFrameBacking.Fit.allCases.map(\.rawValue), what: "backing fit",
                     otherwise: "This frame's backing fits its text.")
            }
            // A shade, and Lamp's own cover, lie around the words shown; only
            // a plate fills its frame (record 0071).
            if !standsAChart, let fit = backing.fit, LampPresentationFrameBacking.Fit(rawValue: fit) != nil,
               backing.drawnForm != .plate {
                warn("backing.fit", "A backing's fit is a plate's; this frame's \(backing.drawnForm.rawValue) lies around "
                    + "its words whatever its fit. Make it a plate to fill the frame.")
            }
            number("backing.padding", backing.padding, unreadable: bad.contains("padding"),
                   range: LampPresentationFrameBacking.paddings, what: "backing padding",
                   drawn: "This frame's is drawn at \(Self.plain(backing.drawnPadding)) design units.")
            number("backing.radius", backing.radius, unreadable: bad.contains("radius"),
                   range: LampPresentationFrameBacking.radii, what: "backing radius",
                   drawn: "This frame's is drawn at \(Self.plain(backing.drawnRadius)) design units.")
            colour("backing.color", backing.color, unreadable: bad.contains("color"), what: "backing color",
                   otherwise: "Lamp chooses the backing's colour.")
            if !standsAChart {
                number("backing.opacity", backing.opacity, unreadable: bad.contains("opacity"),
                       range: LampPresentationFrameBacking.opacities, what: "backing opacity",
                       drawn: "It is the least cover Lamp lays, never the most.")
            }
        }

        if frame.unreadable.contains("rule") {
            warn("rule", "This frame's rule isn't an object Lamp can read; give its edge and weight in one. "
                + "This frame has no rule.")
        }
        if let rule = frame.rule {
            word("rule.edge", rule.edge, unreadable: rule.unreadable.contains("edge"),
                 known: LampPresentationFrameRule.Edge.allCases.map(\.rawValue), what: "rule edge",
                 otherwise: "This frame's rule stands at its leading edge.")
            number("rule.weight", rule.weight, unreadable: rule.unreadable.contains("weight"),
                   range: LampPresentationFrameRule.weights, what: "rule weight",
                   drawn: "This frame's is drawn at \(Self.plain(rule.drawnWeight)) design units.")
        }
        return issues
    }

    /// A number as a person writes it: no ".0" on a whole one.
    static func plain(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    /// Validates a deck and additionally checks that every image and video it
    /// names is really there, which the pure format check cannot know.
    ///
    /// `assetExists` is asked for each safe `assetPath` and `video`, and each
    /// design's still (record 0127), relative to the
    /// presentation folder. A named file that is absent renders as a
    /// placeholder on every platform, so it is reported rather than fatal.
    public static func validate(
        _ deck: LampPresentationDeck,
        assetExists: (String) -> Bool
    ) -> [LampPresentationDeckIssue] {
        validate(deck, assetExists: assetExists, videoFacts: { _ in nil })
    }

    /// As `validate(_:assetExists:)`, and warns of a video a deck names that
    /// is over what a deck carries (`LampPresentationVideo.largestFileBytes`
    /// for a moving background, `LampPresentationClip.largestFileBytes` for a
    /// clip) or in a codec not every iPhone and iPad plays, each pointing to
    /// `prepare_video`, which makes one that fits. Warnings, not errors, so a
    /// deck already made keeps opening. `videoFacts` is asked for each named
    /// video that is there; nil says nothing is known of it.
    public static func validate(
        _ deck: LampPresentationDeck,
        assetExists: (String) -> Bool,
        videoFacts: (String) -> LampPresentationVideoFacts?
    ) -> [LampPresentationDeckIssue] {
        var issues = validate(deck)
        for (slideIndex, slide) in deck.slides.enumerated() {
            // A composed slide draws the picture behind it and the one a
            // frame holds (record 0080); another picture's file still
            // matters to a Lamp that draws the layout, where the layout
            // draws it.
            let undrawn = Set(slide.composedPlan?.ignored.map(\.id) ?? [])
            let layoutDraws: Set<String> = {
                var plain = slide
                plain.composition = nil
                return Set(plain.plan.drawn.map(\.id))
            }()
            func leftOut(_ block: LampPresentationBlock, _ file: String, what: String) -> String? {
                guard undrawn.contains(block.id) else { return nil }
                return layoutDraws.contains(block.id)
                    ? "No file at '\(file)'. The composed slide doesn't draw this picture, but a Lamp "
                        + "that draws its layout \(what)."
                    : "No file at '\(file)'. Neither the composed slide nor its layout draws this picture."
            }
            // A design's still that isn't here draws the slide's ground, its
            // words unjudged (record 0127).
            if let still = slide.design?.drawnStill, !assetExists(still) {
                issues.append(.init(
                    severity: .warning,
                    path: "slides[\(slideIndex)].design.still",
                    message: "No file at '\(still)'. The slide draws its ground behind the words until the "
                        + "design's still is delivered beside the deck."
                ))
            }
            for (blockIndex, block) in slide.blocks.enumerated() where block.kind == .image {
                if let assetPath = block.assetPath, isSafeAssetPath(assetPath), !assetExists(assetPath) {
                    issues.append(.init(
                        severity: .warning,
                        path: "slides[\(slideIndex)].blocks[\(blockIndex)].assetPath",
                        message: leftOut(block, assetPath, what: "shows a placeholder for it")
                            // A held picture's placeholder takes only the
                            // room its caption leaves, which may be none.
                            ?? (block.id == slide.composedPlan?.heldPicture?.id
                                ? "No file at '\(assetPath)'. The picture a frame holds can't be shown until the "
                                    + "image is delivered beside the deck; Lamp draws a placeholder where the frame "
                                    + "leaves it room."
                                : "No file at '\(assetPath)'. The slide renders a placeholder "
                                    + "until the image is delivered beside the deck.")
                    ))
                }
                if let path = block.clip?.assetPath, !assetExists(path) {
                    issues.append(.init(
                        severity: .warning,
                        path: "slides[\(slideIndex)].blocks[\(blockIndex)].clip",
                        message: leftOut(block, path, what: "shows it still")
                            ?? "No file at '\(path)'. The picture is shown still "
                                + "until the clip is delivered beside the deck."
                    ))
                }
                if let video = block.video, isSafeAssetPath(video), !assetExists(video) {
                    issues.append(.init(
                        severity: .warning,
                        path: "slides[\(slideIndex)].blocks[\(blockIndex)].video",
                        message: leftOut(block, video, what: "shows it still")
                            ?? "No file at '\(video)'. The picture is shown still "
                                + "until the video is delivered beside the deck."
                    ))
                }
                // A range measured from another file than the one there now.
                if let range = block.videoRange, range.greys != nil, let bytes = range.bytes, bytes >= 0,
                   let file = block.movingFile, isSafeAssetPath(file), assetExists(file),
                   let facts = videoFacts(file), facts.byteCount != bytes {
                    issues.append(.init(
                        severity: .warning,
                        path: "slides[\(slideIndex)].blocks[\(blockIndex)].videoRange",
                        message: "This range was measured from a file of \(bytes) bytes, and '\(file)' is "
                            + "\(facts.byteCount): it has changed since, so the words are judged against every grey. "
                            + "Measure it again with prepare_video or render_animation, or remove videoRange."
                    ))
                }
                let named: [(field: String, path: String?, limit: Int64, use: String)] = [
                    ("video", block.video, LampPresentationVideo.largestFileBytes, "a moving background"),
                    ("clip", block.clip?.assetPath, LampPresentationClip.largestFileBytes, "a clip"),
                ]
                for (field, path, limit, use) in named {
                    guard let path, isSafeAssetPath(path), assetExists(path), let facts = videoFacts(path) else { continue }
                    for message in videoAdvice(path: path, facts: facts, limit: limit, use: use) {
                        issues.append(.init(
                            severity: .warning,
                            path: "slides[\(slideIndex)].blocks[\(blockIndex)].\(field)",
                            message: message
                        ))
                    }
                }
            }
        }
        return issues
    }

    /// What a video's size and codec mean for a deck, in words.
    static func videoAdvice(
        path: String, facts: LampPresentationVideoFacts, limit: Int64, use: String
    ) -> [String] {
        var advice: [String] = []
        if facts.byteCount > limit {
            let megabytes = (facts.byteCount + 999_999) / 1_000_000
            advice.append(
                "'\(path)' is \(megabytes) MB, over the \(limit / 1_000_000) MB a deck carries for \(use). "
                    + "Bring it in with prepare_video, which makes it smaller; if it is still over, shorten it."
            )
        }
        if let codec = facts.videoCodec, !LampPresentationVideo.everyDevicePlays.contains(codec) {
            advice.append(
                "'\(path)' is \(LampPresentationVideo.codecName(codec)) video, which an iPhone or iPad may not play. "
                    + "Bring it in with prepare_video, which saves it as HEVC."
            )
        }
        return advice
    }

    /// What is wrong with a clip, as severity and message.
    private static func clipIssues(
        _ clip: LampPresentationClip,
        block: LampPresentationBlock
    ) -> [(LampPresentationDeckIssue.Severity, String)] {
        var issues: [(LampPresentationDeckIssue.Severity, String)] = []
        let text = clip.source.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            issues.append((.error, "A clip needs a source: a file such as Assets/clip.mp4, or a YouTube or Vimeo address."))
        } else if clip.origin == .unplayable {
            let looksLikeAddress = text.contains("://")
            if !looksLikeAddress && !isSafeAssetPath(text) {
                issues.append((.error, "Use a relative path inside the presentation folder, such as Assets/clip.mp4."))
            } else {
                issues.append((
                    .warning,
                    "Lamp plays clips from .mp4, .mov and .m4v files in the deck, and from YouTube and Vimeo; "
                        + "this picture is shown still."
                ))
            }
        }
        if let start = clip.start, !(start.isFinite && start >= 0) {
            issues.append((.error, "A clip's start is seconds from its beginning, 0 or more."))
        }
        if let end = clip.end, !(end.isFinite && end > 0) {
            issues.append((.error, "A clip's end is seconds from its beginning, more than 0."))
        }
        if let start = clip.start, let end = clip.end, start.isFinite, end.isFinite, end <= start {
            issues.append((.error, "A clip's end must come after its start."))
        }
        if let raw = clip.unrecognisedStarts {
            issues.append((.warning, "Lamp starts a clip on click or on arrival; '\(raw)' is read as click."))
        }
        if block.kind != .image {
            issues.append((.warning, "Only a picture can carry a clip; this one is not played."))
        } else if block.video != nil {
            issues.append((.warning, "A picture with a clip plays the clip, not its looping video."))
        }
        return issues
    }

    /// What is wrong with a chart block's chart, as severity, path within the
    /// block and message.
    private static func chartIssues(
        _ chart: LampPresentationChart?
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        guard let chart else {
            return [(.error, "chart", "A chart block needs a chart: its source, by and measure.")]
        }
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        let key = LampStrongsKey.normalized(chart.source.strongs)
        if key.isEmpty {
            issues.append((.error, "chart.source.strongs", "Name a Strong's key, such as G26."))
        } else if key.first != "H" && key.first != "G" {
            issues.append((
                .warning,
                "chart.source.strongs",
                "A bare number counts Hebrew and Greek alike. Prefix it with H or G."
            ))
        }
        if chart.by != .translation,
           chart.source.translationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append((.error, "chart.source.translationID", "A translation ID is required."))
        }
        if chart.by == .translation, let named = chart.source.translations,
           named.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            issues.append((
                .error,
                "chart.source.translations",
                "Name the translations to compare, or leave the list out to compare every tagged one."
            ))
        }
        if chart.source.translations != nil && chart.by != .translation {
            issues.append((
                .warning,
                "chart.source.translations",
                "Only a chart by translation compares translations; this one counts translationID."
            ))
        }
        if chart.source.includesOriginalLanguages && chart.by != .translation {
            issues.append((
                .warning,
                "chart.source.includesOriginalLanguages",
                "Only a chart by translation can hold the Hebrew and Greek texts back, or let them in."
            ))
        }
        if let filter = chart.source.filter {
            if filter.isEmpty {
                issues.append((
                    .warning,
                    "chart.source.filter",
                    "This filter names nothing, so every occurrence is counted."
                ))
            }
            let narrowsGrouping = switch chart.by {
            case .rendering: filter.rendering != nil
            case .form: filter.form != nil
            case .grammar: filter.grammar != nil && filter.grammar?.feature == chart.feature
            default: false
            }
            if narrowsGrouping {
                issues.append((
                    .warning,
                    "chart.source.filter",
                    "The filter keeps only one of the values this chart is grouped by, "
                        + "so it draws a single value."
                ))
            }
        }
        if chart.by == .grammar && chart.feature == nil {
            issues.append((
                .error,
                "chart.feature",
                "A chart by grammar names its feature, such as grammaticalCase or tense."
            ))
        }
        if chart.feature != nil && chart.by != .grammar {
            issues.append((.warning, "chart.feature", "A feature is read only by a chart by grammar."))
        }
        if chart.drawnStyle == .card && chart.by != .book {
            issues.append((
                .error,
                "chart.by",
                "A card draws a column for each book under the word, so it charts by book."
            ))
        }
        if chart.drawnStyle == .share && !chart.by.isPartOfWhole {
            issues.append((
                .error,
                "chart.style",
                chart.by == .translation
                    ? "Each translation counts the whole again, so they are not slices of one ring."
                    : "Companions are measured against chance, not counted, so they make no ring."
            ))
        }
        // Verses are only countable where a division holds them. A
        // rendering or a grammatical value is a count of occurrences, and
        // the verses behind it are not divided that way, so the chart would
        // silently draw occurrences under a verses label.
        if chart.measure == .verses && !chart.by.countsVerses {
            issues.append((
                .error,
                "chart.measure",
                "Only a chart by book, section or translation can count verses; "
                    + "\(chart.by.title.lowercased()) groups occurrences, which are not "
                    + "divided into verses."
            ))
        }
        // A grid shades each chapter, and a chapter holds no verse count.
        if chart.measure == .verses && chart.drawnStyle == .grid {
            issues.append((
                .error,
                "chart.measure",
                "A grid shades chapters, which hold no verse count; count occurrences "
                    + "or draw it as bars."
            ))
        }
        if chart.by == .companion && chart.measure == .perThousandWords {
            issues.append((
                .warning,
                "chart.measure",
                "A companion is measured by how many times chance it shares the key's verses, "
                    + "so the measure is not read."
            ))
        }
        if chart.headword != nil && chart.drawnStyle != .card {
            issues.append((.warning, "chart.headword", "Only a card draws a headword."))
        }
        if let figures = chart.figures {
            if chart.drawnStyle != .card {
                issues.append((.warning, "chart.figures", "Only a card prints figures."))
            }
            // A name Lamp does not know is left out rather than refused, so
            // that a deck from a newer Lamp opens; said all the same, because
            // the likelier writer of an unknown name is a typo, and a card
            // that quietly prints its usual three looks like it was obeyed.
            let unknown = figures.filter { LampStrongsCardFigure(rawValue: $0) == nil }
            if !unknown.isEmpty {
                issues.append((
                    .warning,
                    "chart.figures",
                    "\(unknown.map { "“\($0)”" }.joined(separator: ", ")) "
                        + "\(unknown.count == 1 ? "is not a figure" : "are not figures") a card prints, "
                        + "so \(unknown.count == 1 ? "it is" : "they are") left out. The figures are "
                        + LampStrongsCardFigure.allCases.map(\.rawValue).joined(separator: ", ") + "."
                ))
            }
            if figures.count > LampStrongsCardChoice.slots {
                issues.append((
                    .warning,
                    "chart.figures",
                    "A card prints \(LampStrongsCardChoice.slots) figures, "
                        + "so the rest are not drawn."
                ))
            }
        }
        if let range = chart.source.range, (try? LampReferenceParser.books(range)) == nil {
            issues.append((
                .error,
                "chart.source.range",
                "Name whole books, such as NT, Romans or Matthew-John, or leave the range out."
            ))
        }
        if chart.drawnStyle == .grid && chart.by != .book {
            issues.append((.error, "chart.by", "A grid shades each book's chapters, so it charts by book."))
        }
        if chart.drawnStyle == .share && chart.measure == .perThousandWords {
            issues.append((
                .warning,
                "chart.measure",
                "A share is of occurrences: rates per thousand words do not add up to a whole, "
                    + "so the ring counts occurrences."
            ))
        }
        if let values = chart.values {
            switch chart.drawnStyle {
            case .bars where values.count > LampPresentationChart.readableBars:
                issues.append((
                    .warning,
                    "chart.values",
                    "\(values.count) bars are hard to read from the back of a room. "
                        + "Chart by section, or narrow the range."
                ))
            case .grid where values.count > LampPresentationChart.readableGridRows:
                issues.append((
                    .warning,
                    "chart.values",
                    "A grid of \(values.count) books is too dense to read. Narrow the range."
                ))
            case .grid where chart.by == .book && values.contains { $0.chapters == nil }:
                issues.append((
                    .warning,
                    "chart.values",
                    "This grid has no chapters yet. Lamp works them out when the deck is built."
                ))
            case .share where values.count > LampPresentationChart.shareSlices:
                issues.append((
                    .warning,
                    "chart.values",
                    "A share of \(values.count) slices cannot be told apart. "
                        + "Build the deck again to gather the smallest."
                ))
            default:
                break
            }
        } else {
            issues.append((
                .warning,
                "chart.values",
                "No values yet. Lamp works them out from the library when the deck is built."
            ))
        }
        return issues
    }

    public static func errors(in deck: LampPresentationDeck) -> [LampPresentationDeckIssue] {
        validate(deck).filter { $0.severity == .error }
    }

    /// Whether an asset path is one sync carries: a file directly in
    /// Assets, as every picture Lamp writes is (Codex, round 6 on item 8).
    public static func travelsWithItsDeck(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0] == "Assets" && !parts[1].isEmpty
    }

    /// A relative path that stays inside the presentations directory.
    ///
    /// Rejects absolute paths, Windows-style drive and UNC paths, any `..`
    /// component, and paths with an empty or hidden component, so a deck can
    /// only ever name a file the library actually owns.
    public static func isSafeAssetPath(_ assetPath: String) -> Bool {
        let value = assetPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 1_024 else { return false }
        guard !value.hasPrefix("/"), !value.hasPrefix("~"), !value.hasPrefix("\\") else { return false }
        guard !value.contains("\\"), !value.contains(":") else { return false }
        guard value.unicodeScalars.allSatisfy({ $0 != "\0" }) else { return false }
        // The checks here read the path's syntax by characters, and a path is
        // walked, and read by the skill's script, a scalar at a time: the two
        // agree only where each of `/ \ : ~ .` is a whole character, with no
        // mark on it and nothing joined to it, and the path doesn't start
        // with a mark. A slash joined to a prepended mark before it is one
        // character to Swift, so `Assets\u{600}/..` would be one component
        // here and `..` to the walk; a slash with a combining mark on it
        // likewise hides a folder. No real name is refused: a mark needs a
        // base before it, and nothing is prepended to a slash.
        guard let first = value.unicodeScalars.first, !extendsCharacter(first) else { return false }
        let syntax: Set<Unicode.Scalar> = ["/", "\\", ":", "~", "."]
        guard !value.contains(where: { $0.unicodeScalars.count > 1 && $0.unicodeScalars.contains(where: syntax.contains) })
        else { return false }

        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty else { return false }
        return components.allSatisfy { component in
            !component.isEmpty && component != "." && component != ".." && !component.hasPrefix(".")
        }
    }

    /// Whether `scalar` joins the character before it: a mark of any kind,
    /// a zero-width joiner or non-joiner, a halfwidth sound mark, an emoji
    /// modifier or a tag. The skill's script holds the same set, in its
    /// test of whether a code point extends a grapheme, so both validators
    /// refuse the same paths.
    static func extendsCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: break
        }
        switch scalar.value {
        case 0x200C, 0x200D, 0xFF9E, 0xFF9F, 0x1F3FB...0x1F3FF, 0xE0020...0xE007F: return true
        default: return false
        }
    }

    /// Whether the author wrapped the whole text in quotation marks, which Lamp
    /// would then draw a second pair around.
    private static func hasTypedOuterQuotationMarks(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let marks: Set<Character> = ["\"", "\u{201C}", "\u{201D}"]
        guard trimmed.count >= 2,
              let first = trimmed.first, marks.contains(first),
              let last = trimmed.last, marks.contains(last)
        else { return false }
        // Marks at both ends with another between them belong to the text: two
        // speakers quoted in turn, not one quotation wrapped by hand.
        return !trimmed.dropFirst().dropLast().contains { marks.contains($0) }
    }

    /// Emphasis that will not be drawn as written, by the path of its entry
    /// within the block.
    ///
    /// Each is a warning, never an error: a deck that fails validation cannot
    /// be saved or synced, and rewording a slide in Slide Studio must not
    /// make its deck unsavable because an entry named the old words.
    private static func emphasisIssues(
        in block: LampPresentationBlock,
        theme: LampPresentationTheme
    ) -> [(path: String, message: String)] {
        guard let emphasis = block.emphasis, !emphasis.isEmpty else { return [] }
        guard block.kind != .image else {
            return [("emphasis", "Emphasis is drawn on words, and an image block has none.")]
        }
        guard block.kind != .chart else {
            return [("emphasis", "Emphasis is not drawn on a chart's heading.")]
        }
        var issues: [(path: String, message: String)] = []
        let characters = Array(block.text)
        var taken = [Bool](repeating: false, count: characters.count)
        for (index, entry) in emphasis.enumerated() {
            let path = "emphasis[\(index)]"
            guard !entry.text.isEmpty else {
                issues.append((path, "Name the words to emphasise."))
                continue
            }
            if let name = entry.highlight, theme.highlights?[name] == nil {
                issues.append((
                    path,
                    "The theme has no highlight named '\(name)', so these words take the accent colour."
                ))
            }
            let matches = entry.matches(in: characters)
            if matches.isEmpty {
                issues.append((
                    path,
                    "'\(entry.text)' is not in this block's text as whole words, so nothing is "
                        + "emphasised. Copy the words exactly as the text has them."
                ))
                continue
            }
            if let occurrence = entry.occurrence, !matches.indices.contains(occurrence - 1) {
                issues.append((
                    path,
                    occurrence < 1
                        ? "Count occurrences from 1."
                        : "'\(entry.text)' appears \(matches.count) time\(matches.count == 1 ? "" : "s") "
                            + "in this block's text, so occurrence \(occurrence) emphasises nothing."
                ))
                continue
            }
            var overlaps = false
            for match in entry.drawnMatches(in: characters) {
                if taken[match].contains(true) {
                    overlaps = true
                } else {
                    for offset in match { taken[offset] = true }
                }
            }
            if overlaps {
                issues.append((
                    path,
                    "'\(entry.text)' overlaps words an earlier entry emphasises, so it is not drawn there."
                ))
            }
        }
        return issues
    }

    /// Why a block went undrawn, when the reason is worth naming.
    /// What a figure's lines would draw badly or not at all.
    static func figureIssues(
        _ figure: LampPresentationFigure,
        block: LampPresentationBlock,
        path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        let figurePath = "\(path).figure"
        guard block.kind == .body else {
            return [(.warning, figurePath, "Only a body block is drawn as a figure; this one is drawn as it is.")]
        }
        let lines = block.listItemRuns.map { $0.map(\.text).joined() }
        switch figure {
        case .timeline:
            var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
            if block.zoom != nil {
                if lines.count > LampPresentationTimelineZoom.mostEvents {
                    issues.append((.warning, figurePath,
                        "A timeline of \(lines.count) events is too long to show whole, even as marks along a line; "
                            + "keep a zoomed timeline to \(LampPresentationTimelineZoom.mostEvents), "
                            + "or split it across slides."))
                }
            } else if lines.count > LampPresentationFigure.mostTimelineEntries {
                issues.append((.warning, figurePath,
                    "A timeline of \(lines.count) events is too crowded to read across a slide; "
                        + "keep it to \(LampPresentationFigure.mostTimelineEntries), zoom it, "
                        + "or split it across slides."))
            }
            let undated = lines.enumerated().filter { LampPresentationFigure.timelineSplit($0.element) == nil }
            if !undated.isEmpty {
                let numbers = undated.map { String($0.offset + 1) }.joined(separator: ", ")
                issues.append((.warning, figurePath,
                    "Timeline line \(numbers) has no date: write each as a date, a spaced dash, and the event, "
                        + "such as \u{201C}c. 1000 BC \u{2014} David king in Jerusalem\u{201D}."))
            }
            return issues
        case .map:
            return mapIssues(block: block, path: figurePath)
        case .chiasm where lines.count < 3:
            return [(.warning, figurePath, "A chiasm needs at least three lines: a pair and its centre, or two pairs.")]
        case .parallel where lines.count % 2 == 1:
            return [(.warning, figurePath,
                "Parallel lines go in pairs, and the last line here has no partner; it is drawn on its own.")]
        default:
            return []
        }
    }

    /// The most places a map names before its names crowd each other.
    public static let mostMapPlaces = 16

    /// A map's places Lamp cannot find, cannot tell apart, or places only
    /// uncertainly.
    static func mapIssues(
        block: LampPresentationBlock,
        path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        let stops = block.mapStops
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        if stops.count > mostMapPlaces {
            issues.append((.warning, path,
                "A map of \(stops.count) places is too crowded to read; keep it to \(mostMapPlaces), "
                    + "or split it across slides."))
        }
        for (index, stop) in stops.enumerated() {
            let line = "Map line \(index + 1), \u{201C}\(stop.name)\u{201D},"
            switch stop.match {
            case .unknown:
                issues.append((.warning, path,
                    "\(line) is not a place Lamp knows, so it is left off the map. "
                        + "Name it as OpenBible.info does, such as \u{201C}Antioch 1\u{201D} or \u{201C}Ephesus\u{201D}."))
            case .ambiguous(let places):
                let named = places.prefix(4).map { "\($0.name) (\($0.firstVerse))" }.joined(separator: ", ")
                issues.append((.warning, path,
                    "\(line) names more than one place, so it is left off the map; name one of \(named)."))
            case .place(let place) where place.isUncertain:
                issues.append((.warning, path,
                    "\(line) is drawn as an uncertain site: OpenBible.info's confidence in this location is "
                        + "\(place.confidence / 10)%. Say so in the talk, or leave it off."))
            case .place:
                break
            }
        }
        // Places a map cannot draw apart: even at its closest, about Galilee,
        // two sites this near share one mark, and their names are set off to
        // the side with lines back to it.
        let found = stops.enumerated().compactMap { index, stop in stop.place.map { (index, $0) } }
        for (offset, (index, place)) in found.enumerated() {
            guard let (earlier, other) = found[..<offset].first(where: {
                LampMapFrame.tooCloseToTellApart($0.1, place)
            }) else { continue }
            issues.append((.warning, path,
                "Map lines \(earlier + 1) and \(index + 1), \(other.name) and \(place.name), are too close "
                    + "together to tell apart on a map, which shows no less than about Galilee; "
                    + "their names are set off to the side."))
        }
        return issues
    }

    /// What a timeline's zoom would draw differently from what it asks.
    static func zoomIssues(
        _ zoom: LampPresentationTimelineZoom,
        block: LampPresentationBlock,
        path: String
    ) -> [(LampPresentationDeckIssue.Severity, String, String)] {
        let zoomPath = "\(path).zoom"
        guard block.kind == .body, block.figure == .timeline else {
            return [(.warning, zoomPath, "Only a timeline zooms; this block is drawn without it.")]
        }
        let spans = LampPresentationTimelineZoom.spans
        var issues: [(LampPresentationDeckIssue.Severity, String, String)] = []
        if !spans.contains(zoom.span) {
            issues.append((.warning, "\(zoomPath).span",
                "A zoomed view shows \(spans.lowerBound) to \(spans.upperBound) events; "
                    + "this one is drawn showing \(min(max(zoom.span, spans.lowerBound), spans.upperBound))."))
        }
        let span = min(max(zoom.span, spans.lowerBound), spans.upperBound)
        let count = block.listItemRuns.count
        if count <= span {
            issues.append((.warning, zoomPath,
                "A view of \(span) events shows all \(count) of this timeline, so it is drawn whole without zooming."))
            return issues
        }
        for (key, value) in [("from", zoom.from), ("through", zoom.through)] {
            if let value, !(1...count).contains(value) {
                issues.append((.warning, "\(zoomPath).\(key)",
                    "The timeline's events are numbered 1 to \(count); \(value) is held to the nearer end."))
            }
        }
        if let from = zoom.from, let through = zoom.through, from > through {
            issues.append((.warning, zoomPath,
                "A zoom's from comes after its through, so only event \(min(max(from, 1), count)) is explored."))
        }
        return issues
    }

    private static func ignoredHint(
        for block: LampPresentationBlock,
        layout: LampPresentationSlideLayout
    ) -> String {
        if block.isBackground {
            return " behind it more than once"
        }
        switch (layout, block.kind) {
        case (.scripture, .title), (.quotation, .title):
            return " — these layouts are set without a heading"
        case (.title, _), (.closing, _):
            return " beyond its heading and one line beneath it"
        case (.twoColumn, .body), (.twoColumn, .subtitle),
             (.twoColumn, .scripture), (.twoColumn, .quotation):
            return " beyond its first four columns"
        case (.twoColumn, .citation):
            return " unless it directly follows the column it attributes"
        case (.twoColumn, .image), (.twoColumn, .chart):
            return " — two-column slides draw no picture or chart"
        case (_, .caption):
            return " without an image or chart to caption"
        case (_, .image), (_, .chart):
            return " — a slide draws one picture or chart"
        default:
            return ""
        }
    }

    /// Whether a slide is carrying more than it can show at a readable size.
    ///
    /// This is an estimate from character counts, not a measurement: the
    /// renderer is the only thing that can say for certain, and it is not
    /// available here. The thresholds are deliberately generous so that only a
    /// slide well past full is named.
    private static func crowdingMessage(
        for plan: LampPresentationSlidePlan,
        layout: LampPresentationSlideLayout
    ) -> String? {
        let prose = (plan.prose + plan.columns + plan.citations)
            .reduce(0) { $0 + $1.shownTextLength(on: layout) }
        guard prose > 0 else { return nil }
        // A picture takes about half the slide, so the prose beside it has
        // roughly half the room. Passages under a title share the slide with
        // a heading set at its largest, which leaves them about as much.
        let underTitle = layout == .title || layout == .closing
        let ceiling = plan.image == nil && !underTitle ? 900 : 450
        guard prose > ceiling else { return nil }
        let shape = underTitle
            ? "the passages under this slide's title"
            : plan.image == nil
                ? "this slide"
                : "the half of this slide left by its image"
        return "About \(prose) characters of text for \(shape). Text shrinks to fit "
            + "before it is clipped, so split this across slides to keep it readable."
    }

    /// WCAG relative-luminance contrast between two deck colours, or nil when
    /// either is not a colour this format accepts.
    static func contrastRatio(_ first: String, _ second: String) -> Double? {
        guard let a = relativeLuminance(first), let b = relativeLuminance(second) else {
            return nil
        }
        let lighter = max(a, b)
        let darker = min(a, b)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private static func relativeLuminance(_ value: String) -> Double? {
        LampPresentationColor(hex: value)?.luminance
    }

    private static func formattedRatio(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func isHexColor(_ value: String) -> Bool {
        value.range(
            of: "^#[0-9A-Fa-f]{6}$",
            options: .regularExpression
        ) != nil
    }

    private static func duplicates(in values: [String]) -> [String] {
        var seen = Set<String>()
        var duplicates = Set<String>()
        for value in values where !seen.insert(value).inserted {
            duplicates.insert(value)
        }
        return duplicates.sorted()
    }
}
