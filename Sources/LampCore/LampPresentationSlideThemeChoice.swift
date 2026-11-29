import Foundation

/// How a slide's look stands to its deck's, as Slide Studio offers it: the
/// deck's own, the deck's two colours swapped, or a theme of the slide's own
/// (record 0065).
///
/// Read from what the slide carries, never stored: a slide written by an
/// agent or an older Studio is one of the three as well.
public enum LampPresentationSlideThemeChoice: String, CaseIterable, Identifiable, Sendable {
    /// No theme of the slide's own. Its ground is whatever the slide's
    /// `backgroundColor` says, as before slides had themes.
    case deck
    /// The deck's words' colour as the ground, and its ground as the words'
    /// colour: a section break that is the deck's turned over. Written as a
    /// `backgroundColor`, which a phone that knows no slide theme still
    /// draws, in whichever of the deck's two colours reads there, and a
    /// theme giving the words' colour alone.
    case inverted
    /// A theme of the slide's own, whatever it gives.
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deck: "Deck’s"
        case .inverted: "Inverted"
        case .custom: "Custom"
        }
    }

    /// The choices a slide over `deck` can take: Inverted only where the
    /// deck's two colours are colours a slide can be set in.
    public static func offered(over deck: LampPresentationTheme) -> [Self] {
        canInvert(deck) ? allCases : [.deck, .custom]
    }

    static func canInvert(_ deck: LampPresentationTheme) -> Bool {
        LampPresentationTheme.isHexColor(deck.foregroundColor) && LampPresentationTheme.isHexColor(deck.backgroundColor)
    }
}

extension LampPresentationSlide {
    /// Which of Deck's, Inverted or Custom this slide is over `deck`.
    ///
    /// Inverted is exactly what choosing it writes: the deck's words' colour
    /// as the ground and a theme giving the deck's ground as the words'
    /// colour, and nothing else, over a deck that can be turned over. A
    /// theme that gives anything more is the slide's own, Custom; so is one
    /// the deck has since changed under, since a slide's theme is kept as
    /// written when the deck's changes.
    ///
    /// A Custom theme always carries `highlights`, empty where it sets none
    /// (`markAsCustom()`), which draws nothing and is never Inverted's: so a
    /// Custom slide whose values are all taken back stays Custom.
    public func themeChoice(over deck: LampPresentationTheme) -> LampPresentationSlideThemeChoice {
        guard let theme else { return .deck }
        return isInverted(theme, over: deck) ? .inverted : .custom
    }

    /// Sets this slide to `choice` over `deck`, in one change.
    ///
    /// - Deck's takes the slide's theme away, leaving no `theme` key at all,
    ///   and the ground with it where the slide was Inverted, since Inverted
    ///   set it; a ground chosen on its own stays.
    /// - Inverted writes the ground and the theme's words' colour, in place
    ///   of whatever theme the slide had.
    /// - Custom keeps the theme the slide has, marked as its own, so nothing
    ///   drawn changes: from Deck's an empty theme, from Inverted the
    ///   inverted colours.
    /// - Leaving Custom drops the slide's own highlights, so what named one
    ///   the deck doesn't give is resolved in the same change: an emphasis
    ///   takes the accent, as one naming none does, and a frame's ink or
    ///   backing colour takes the colour itself.
    public mutating func setThemeChoice(_ choice: LampPresentationSlideThemeChoice, over deck: LampPresentationTheme) {
        let current = themeChoice(over: deck)
        guard choice != current else { return }
        if choice == .inverted, !LampPresentationSlideThemeChoice.canInvert(deck) { return }
        if current == .custom { resolveOwnHighlights(over: deck) }
        switch choice {
        case .deck:
            if current == .inverted { backgroundColor = nil }
            theme = nil
        case .inverted:
            backgroundColor = deck.foregroundColor
            theme = LampPresentationSlideTheme(foregroundColor: deck.backgroundColor)
        case .custom:
            var own = theme ?? LampPresentationSlideTheme()
            own.markAsCustom()
            theme = own
        }
    }

    /// Points what names a highlight only this slide's theme gives at
    /// something that stays when the theme goes.
    private mutating func resolveOwnHighlights(over deck: LampPresentationTheme) {
        let drawn = drawnTheme(over: deck).highlights ?? [:]
        let own = Set((theme?.highlights ?? [:]).keys).filter { drawn[$0] != nil && deck.highlights?[$0] == nil }
        guard !own.isEmpty else { return }
        for index in blocks.indices {
            guard var emphasis = blocks[index].emphasis else { continue }
            for entry in emphasis.indices where emphasis[entry].highlight.map(own.contains) == true {
                emphasis[entry].highlight = nil
            }
            blocks[index].emphasis = emphasis
        }
        // A frame's colour names a highlight only where it isn't one of the
        // theme's own colour names or a hex spelling, which come first
        // (`frameColor(_:)`): those stay as written.
        func namesOwn(_ value: String?) -> String? {
            guard let value, own.contains(value), !LampPresentationTheme.frameColorNames.contains(value),
                  !LampPresentationTheme.isFrameHex(value) else { return nil }
            return value
        }
        guard var composition else { return }
        for index in composition.frames.indices {
            if let ink = namesOwn(composition.frames[index].ink) {
                composition.frames[index].ink = drawn[ink]
            }
            if let color = namesOwn(composition.frames[index].backing?.color) {
                composition.frames[index].backing?.color = drawn[color]
            }
        }
        self.composition = composition
    }

    private func isInverted(_ theme: LampPresentationSlideTheme, over deck: LampPresentationTheme) -> Bool {
        func same(_ a: String?, _ b: String) -> Bool { a?.caseInsensitiveCompare(b) == .orderedSame }
        return LampPresentationSlideThemeChoice.canInvert(deck)
            && same(backgroundColor, deck.foregroundColor)
            && same(theme.foregroundColor, deck.backgroundColor)
            && theme.accentColor == nil
            && theme.typeface == nil
            && theme.headingTypeface == nil
            && theme.highlights == nil
            && theme.type == nil
            && theme.unreadable.isEmpty
            && !theme.namesGround
    }
}

extension LampPresentationSlideTheme {
    /// Marks this theme as a slide's own, Custom, without changing anything
    /// it draws: `highlights` is given, empty where it gives none. An empty
    /// set of highlights lays nothing over the deck's (`applying(_:)`), both
    /// validators pass it, and a phone ignores the whole theme; Inverted's
    /// theme never carries it.
    public mutating func markAsCustom() {
        if highlights == nil { highlights = [:] }
    }
}
