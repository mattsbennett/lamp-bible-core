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
    /// colour, and nothing else. A theme that gives anything more is the
    /// slide's own, Custom; so is one the deck has since changed under, since
    /// a slide's theme is kept as written when the deck's changes.
    public func themeChoice(over deck: LampPresentationTheme) -> LampPresentationSlideThemeChoice {
        guard let theme else { return .deck }
        return isInverted(theme, over: deck) ? .inverted : .custom
    }

    /// Sets this slide to `choice` over `deck`.
    ///
    /// - Deck's takes the slide's theme away, leaving no `theme` key at all,
    ///   and the ground with it where the slide was Inverted, since Inverted
    ///   set it; a ground chosen on its own stays.
    /// - Inverted writes the ground and the theme's words' colour, in place
    ///   of whatever theme the slide had.
    /// - Custom keeps a theme the slide already has. From Deck's it starts
    ///   empty, which draws as the deck's; from Inverted it keeps the
    ///   inverted colours and writes the accent the slide draws there, so the
    ///   slide is its own from then on and the accent shown can be changed.
    public mutating func setThemeChoice(_ choice: LampPresentationSlideThemeChoice, over deck: LampPresentationTheme) {
        let current = themeChoice(over: deck)
        guard choice != current else { return }
        switch choice {
        case .deck:
            if current == .inverted { backgroundColor = nil }
            theme = nil
        case .inverted:
            guard LampPresentationSlideThemeChoice.canInvert(deck) else { return }
            backgroundColor = deck.foregroundColor
            theme = LampPresentationSlideTheme(foregroundColor: deck.backgroundColor)
        case .custom:
            if current == .inverted, var own = theme {
                // What the slide draws its accent in on this ground: the
                // deck's where it reads, else its words' colour.
                own.accentColor = groundInk(over: deck)?.accent ?? own.foregroundColor
                theme = own
            } else {
                theme = LampPresentationSlideTheme()
            }
        }
    }

    private func isInverted(_ theme: LampPresentationSlideTheme, over deck: LampPresentationTheme) -> Bool {
        func same(_ a: String?, _ b: String) -> Bool { a?.caseInsensitiveCompare(b) == .orderedSame }
        return same(backgroundColor, deck.foregroundColor)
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
