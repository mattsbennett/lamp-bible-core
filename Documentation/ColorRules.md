# Colour Rules

Lamp Bible looks the same on iPhone, iPad and Mac. Red is Lamp's accent everywhere, and it belongs to the app: the things you press and the things you've chosen. The words on the page keep their own colours, so a red never has to mean two things at once.

**Red is the app. Blue takes you somewhere in the text. Every other colour carries one meaning, and only that one.**

The values live in `LampColorRole` and `LampHighlightPalette` (`Sources/LampCore/LampPalette.swift`). Use the role, not a hue: `Color.blue` says nothing about why it's blue.

## Roles

| Role | Light | Dark | Use for | Never for |
|---|---|---|---|---|
| Accent | `#DB344A` | `#EF4F63` | Controls and the app's own chrome: buttons, toolbar and tab icons, toggles. What's selected or current: a checkmark in a list, today, the current slide, the open tab's underline. A control's own state, such as a reading's tick or "All read". Your own things in a conversation, such as your chat bubble. Figures in a chart (see Charts). | A choice among modes, such as List or Ring, Visual or Markdown, or a slide image's placement: these are drawn neutral, with the chosen one raised in the text's colour (the Mac's `LampSegmentedPicker`, Slide Studio's choice tiles, and the iPhone's native segmented control). An inline menu in a page's content is a neutral chip (the iPhone's `LampMenuChip`), not red text. Links inside text, search matches, tags, status. Anything inside scripture text. The app's own mark for a selected verse goes in the margin beside it, as the Mac's reader draws a neutral bar there, never in its words: their underlines and fills are the reader's highlights, and a red numeral beside red-letter text reads as part of the words of Christ. Text selected for copying is the platform's own selection and looks as it does everywhere. |
| Link | `#1A61CC` | `#78ABF5` | Anything in Bible, module, note, devotional or chat text that takes you somewhere: verse references, cross-references, footnote markers and labels, web links, dictionary and topic links. | Controls: anything in a toolbar or styled as a button is the accent. Text that opens nothing: no blue that doesn't tap. |
| Original language | system purple | | Strong's numbers, Greek and Hebrew words, lexicon references. Links of one kind, kept apart from verse references where both run together, as in commentary. The reader's mark on the words a lexicon entry was looked up from, while the entry shows: a light tint with a line along their foot on the Mac (`lampLookupMark`), a tint and a thick underline on the iPhone, never written into the text. The line is what tells it from a purple highlight. | Anything else. |
| Words of Christ | `#BF4848` | `#E07272` | Red-letter text, and only that. Text colour, never a sign of something to tap. | Anything else in scripture. This is why scripture holds no accent: a red footnote marker beside red-letter text reads as part of Jesus's words. |
| Find match | system yellow | | The words searched for, bold, wherever a match is shown: a document, a passage, a find bar, and every row that lists a result (search results, occurrence lists, the Mac's ⌘K palette). In light appearance a background at 40% (`findMatchOpacity`) behind text that keeps its colour, as Safari marks them; the current match solid, with black text. In dark appearance a solid deep amber ground (`findMatchDarkGround`) under cream text (`findMatchDarkText`), 9.9:1 and APCA Lc 91, as readable as body text: the yellow's wash goes olive on charcoal, a light gold block with dark text glares in a list of matches, and yellow text on amber passed WCAG at 6.5:1 yet read dimmer than the words round it (Lc 74). Semibold alone, with no ground, was tried for rows and was too easy to miss as a hit. | Accent-coloured text, bold or not, which reads as a link or a selection. A match is never red. |
| Status | system green, orange, red | | How something went. Green: synced, saved, connected. Orange: waiting, a conflict, something missing. Red: failed or unavailable, destructive buttons (through the platform's destructive role), recording while live. | Hue alone: always an icon or words too, since system red sits close to the accent. A control's own state, which is the accent. |
| Highlights | the person's palette | | Highlights the person makes, in the colours they choose. Offered from `LampHighlightPalette`. | App meaning: the app never uses a highlight colour to say anything. |
| Kinds | a fixed hue per kind | | Telling kinds of things apart at a glance: module-type badges, devotional categories, note markers in the reader. Always with a word or a distinct glyph, and legible text on the fill. | Tags people write themselves, which are neutral chips. The accent. |

## Charts

The word analysis and its deck slides draw in the accent alone. Its marks are told apart by lightness and by words or arrows, never by a second hue.

- **A share** (a ring, a share band, or their keys) uses the accent for the largest part and paler steps for each smaller one, spread over three quarters of the range. In light mode the accent fades toward the card. In dark mode it lightens toward white, because a faded accent on a dark ground turns into maroons that can't be told apart. A share that one part holds at 90% or more (`LampStrongsShare.isDominated`) opens as a list: the ring would show only that one part.
- **More, as expected and fewer** (against a part's size) are the accent, the accent paled, and grey, with ↑ and ↓ beside them. They are the same on both apps and on slides.
- **Counts and strengths** without a standing, such as a companion's strength, are a bar in the accent on a neutral track.

Two things keep their own colours outside these rules: a slide deck's theme (the deck's palette, not the app's), and code and diff colouring in the writing tools.

## Contrast

Each colour is held to the bar its job needs, rather than one bar everywhere.

- **Lamp's own colours, as text**, are held to 4.5:1 against the page: the accent used as text (4.56:1 light, 4.84:1 dark), links (5.79:1, 7.25:1) and red-letter text (4.96:1, 5.53:1). `LampPaletteTests` fails if any slips.
- **A colour used as a fill with a label on it** is held to 3:1, not 4.5:1, and that is a deliberate choice. The label belongs to the platform, not to Lamp: macOS draws white on an accent-filled prominent button, measured on a rendered one, and iOS does the same, measured on the plan's Start Reading button (pure white on exactly `#DB344A` in light and `#EF4F63` in dark). White on `#DB344A` is 4.56:1 and on `#EF4F63` is 3.52:1, so the dark accent clears 3:1 but not the 4.5:1 bar for normal text. Apple's own accents do no better — its default blue is 4.02:1 against white, pink 3.20:1, red 3.18:1, orange 2.57:1, yellow 1.58:1 — so holding 4.5:1 would mean a red darker than either platform's own chrome, losing the lift the dark value exists for. Darkening the dark accent to about `#CE4455` would reach 4.58:1 if that trade is ever wanted.
- **Links are Lamp's own blue, not the system's.** As light-mode text, system blue is 4.02:1, and in a paragraph dense with references, such as a lexicon sense or a commentary, a run of it took the paragraph over. The link blue is a step deeper on white and a step softer on dark, so the words between the references are still what is read.
- **The other system colours carry the platform's numbers, not Lamp's.** As light-mode text, system purple is 4.13:1, a little under 4.5:1. The rules still ask for the system colour.
- **Status cannot be carried by hue.** As light-mode text, system green is 2.22:1 and system orange 2.20:1. This is why status always comes with an icon or words, and the rule matters more than the hue.
- **A find match** keeps black text on solid yellow: 13.9:1 light, 14.9:1 dark.

These are the role values themselves, against white and against `#1C1C1E`, the raised dark surface `LampPaletteTests` measures on.

## Each platform

- **System colours.** Original language, find match and the statuses are the platform's own system colours (`systemPurple`, `systemYellow`, `systemGreen`, `systemOrange`, `systemRed`). In app UI, ask the platform for them. The values in `LampColorRole` are those colours', for the places with no system colour to ask: the writing editor's CSS, exported files, the widget.
- **The link blue** has no system colour behind it, so every place draws it from `LampColorRole.link`, in app UI as much as in the writing editor's CSS.
- **The accent** is each app's `AccentColor` asset, set as the global accent colour (`ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME`), with the values above. macOS uses an app's own accent when the person's accent in System Settings is Multicolor, the default; someone who chose a specific accent there keeps it for standard controls, as Mac apps do. Lamp's own red moments, such as Start Reading and the reading ticks, ask for the accent role directly and stay red either way.
- **Links take their colour explicitly.** SwiftUI draws a `.link` run in the tint, which is the accent, so content links set the link role's colour themselves. On the Mac, SwiftUI's `.link` button style draws the system blue whatever the tint, so it is neither the accent nor Lamp's link blue: a control that is words alone uses the Mac's `LampTextButtonStyle` (`.buttonStyle(.lampText)`, the accent), and a button that is a link in text passes its role's colour (`.lampText(.lampLink)`, `.lampText(.lampOriginalLanguage)`).
- **The writing editor** (TipTap, built in the iOS repo and copied to the Mac) uses `--link-color` for links, verse references and footnotes, with a dark value, and the accent for its caret.
