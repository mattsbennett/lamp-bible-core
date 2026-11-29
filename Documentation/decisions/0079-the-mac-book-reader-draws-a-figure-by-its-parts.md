# 0079. The Mac book reader draws a figure by its parts, and a table's cells across rows

Status: Accepted, 2026-11-29. M1 of `../RichModulesPlan.md` (0029), its step 6
on the Mac: Mac 01f462e5..f8de724b. Held by `BookFigureTests`,
`BookTableGeometryTests`, `BookTableSpanLayoutTests`, `BookTextLinkTests`,
`BookAnchorSupportTests`, `BookLegendKeyAccessibilityTests` and
`ReaderSupportTests`. Planned by Fable, built by four Opus agents in
parallel, reviewed by Codex over five rounds, the fifth run by core.

## Context

Since 0068 a compiled book's `figure` stores the projection of its parts as its
`content`, for readers that know no figures. The Mac was one: it drew a figure
as that `content`, drew tables row by row in SwiftUI's `Grid` (which has no row
span), read no `bookSmallCaps`, `bookLinkTarget` or `bookScriptureTarget`, and
dropped a book link's `anchor`. Every book view was `private` in one
2,669-line file.

## Decision

- **Figures** are drawn by their parts in `LampBookDrawnText.lines(of:figures:
  .asParts)` order — title, subtitle, caption, each child, notes, then the
  legend as a key — and never by their `content`. A child picture's alt text is
  its accessibility label only. The document styles every part off the main
  thread and lists the footnotes the parts cite, by handing
  `LampBookSectionIndex` each figure as one list of its parts' texts (a list,
  not paragraphs, so no later heading's block index moves). That stand-in goes
  when core's index reads a figure by its parts.
- **Tables** are laid out from `LampBookTableLayout.grid(of:columnCount:)`. A
  table where some cell spans rows uses a custom `Layout`: a row is as tall as
  its tallest one-row cell, and a spanning cell taller than its rows shares the
  shortfall among them equally. Every other table stays on `Grid`, fed from the
  same slots, so it draws as before. A custom `Layout` mirrors for
  right-to-left as `Grid` does; it flips nothing itself. Cell `align` is drawn
  (`right` as the trailing edge, as a picture's alignment is read).
- **Legend labels** are drawn alike by shades of the one accent, stepped by
  legend order, with a key of swatch and title. The shades fade toward the page
  in both appearances: each keeps the link colour at 4.5:1 and the words at
  7:1, on white, #1C1C1E and #1E1E1E. A header in a shaded table takes a
  neutral ground, so it is never read as a shade.
- **Small capitals** are set on the main thread, as the view's own font with
  `.smallCaps()`, so they keep the reader's size and typeface; both typefaces
  carry the feature.
- **Links**: a link target naming a book section opens it through
  `LampApplicationLink(target:containingKind: "book", containingModuleID:)`,
  the section looked up before anything moves, and otherwise opens its web
  address. The lookup is asynchronous, so the link action takes a fallback to
  run rather than answering at once, and only the last link followed lands: an
  older lookup still reading another book does nothing once any newer link (a
  place, a citation, a footnote or a web address) or a move by hand overtakes
  it.
- **No commentary target is followed yet.** A citation's note target
  (`bookScriptureTarget`) and a link target naming a commentary passage or
  front matter are carried and unused: the citation previews its own passage,
  as a plain citation does, and the link opens its web address or nothing.
  Which note a target means — the active translation's numbering, a verse-0
  title, the unit at the verse — is core's step 6 resolver; M4 turns targets on
  through it. The phone and the Mac's standalone book window already behave
  this way.
- **Anchors** are kept. Opening a section scrolls to the block whose `id` is
  the anchor, or a figure child's, the first in drawn order, compared by bytes;
  no match opens the section's top. The finder is the Mac's until core's
  block-id walk (its step 6.7) replaces it. An outside link's book, section
  and anchor are kept as one value, the latest link's, read once its book's
  sections are and spent there, found or not; on its own book only.

Rejected:

- Opening the named commentary in the study pane at the note's passage, as
  first built. Codex found a fault in that path in each of two rounds: no notes
  in the chapter left an empty pane; a translation without the book left "No
  Chapter Selected"; a note on another verse of the chapter was taken for the
  one named; verse 0 made the pane focus a psalm's verse-1 note. Each patch
  would guess at core's step 6 rule, which has two further holes listed in the
  plan, so the path was cut rather than patched (0022's stopping rule), and so
  was the middle course of opening it only where the translation and the exact
  verse are covered.

- Every table on the custom layout. One path, but `Grid`'s fit-to-content
  column widths can't be reproduced without `Grid`, so every table in every
  book would change.
- A second hue per legend label, and the dark shades lifted toward white as
  the analysis charts do: both break `../ColorRules.md`'s 4.5:1 for links (Codex round 1
  measured links at 3.1:1; the lift put every dark step under 4.5:1).
- Searching a figure's parts in "Search this book". A book compiled by current
  core stores the parts' projection as its `content`, which is what search
  reads; only a figure book built before core 8e69210 would differ, and none
  exists (the one figure book was built after it; no installed book holds a
  figure). Left as a recorded edge case at `filteredSections`.

## Consequences

- A ≤4-column table changes its width rule when it gains its first spanning
  cell (weighted shares instead of `Grid`'s).
- Light-mode legend shades are close together: for the link to keep 4.5:1 the
  ground stays above L* 90, so four steps share about 8 L*. The key's words and
  each cell's accessibility value carry the meaning.
- Until M4 a book citation has no one-click way into the commentary that
  annotates it; its preview opens the passage in the reader, whose study pane
  shows the reader's own commentary.
- A picture's own caption is drawn with its links and footnote markers, in a
  figure or out of one (it was plain text before, its footnotes listed but
  unmarked). A figure's caption and notes, every table cell and every
  picture's caption draw the pictures and recordings their `media`
  annotations name, by core's rule for which a text places, in a figure or
  out of one: a figure's projection kept a child's, so a reader drawing it
  showed them. A caption never draws its own picture, and nothing nests past
  one level.
- A table cell's `align` names a side of the page, so `right` is on the right
  in a right-to-left book. A picture's `alignment` is still read as an edge
  that mirrors (from before M1): the owner's call.
- Recorded edge cases, each with no instance today:
  - a figure book compiled before core 8e69210, whose figures store no
    projection: "Search this book" misses its figures' words (`filteredSections`);
  - a phrase only in a table's own legend is not searched, in the book or its
    full-text index, because core's `.asContent` projection omits table legends
    (`LampBookDrawnText.swift:105`; core's to decide, since the phone draws no
    legend);
  - an older book's sections can arrive after a newer book's when books are
    switched quickly (`loadSections`, from before M1);
  - two identical texts whose link targets differ only in Unicode
    normalisation share one styled string, so one link carries the other's
    anchor (Codex rounds 3 to 5): the cache key compares as Swift strings
    do, and `BookAnchor.find` by bytes. No book has such ids; core settles
    normalisation once, for both apps, in its anchor walk (6.7).
  Rounds 3 and 4 found three faults first left here as rare: a second
  outside link into one book while its sections loaded opened the first
  link's section at the second's anchor; a citation, footnote or web link
  did not overtake a place still looked up; and table-cell and caption
  media were not drawn. Round 5, core's, asked for all three fixed, and they
  were, each with a test that fails without it; the fix for the first also
  stopped an outside link's section reopening when the reader came back to
  the book by hand.
- Measured with `BookPaneMeasurementTests` (LAMP_SCALE=1) on this Mac, quiet:
  first layout at 760 pt, mean of five, before (314d5ec) → after (4e74735):
  90,000 characters of prose 143 → 122 ms; the same with a 24-column, 40-row
  table 1,326 → 642 ms; twenty 4-column, 12-row tables 1,047 → 914 ms.
  Preparing a section stayed 17–40 ms. Nothing is slower. The harness's first
  baseline timed an empty pane: GRDB's `SQL`, visible in the test target,
  captured the table fixture's untyped string closures, so both table sections
  decoded to nothing; the closures are typed now and the test expects every
  fixture to decode whole.
