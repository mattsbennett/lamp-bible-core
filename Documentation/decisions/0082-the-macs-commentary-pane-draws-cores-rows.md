# 0082. The Mac's commentary pane draws core's rows

Status: Accepted, 2026-11-29. M2's first part of `../RichModulesPlan.md` (0029):
Mac cb993b4f..bc1f0537: the Mac's
`CommentaryDocument.build(title:pages:style:)`, `InterimCommentaryOpenings`
and `CommentaryGroup.interimDisplayOrder` in `CommentaryTextPane.swift`, and the load in `StudyInspectorView`'s
commentary pane. Held by `CommentaryDocumentTests`:
`siblingHeadingsAreTwoPaths`, `aSectionFoldsIntoItsSubheadingsPath`,
`aSectionAtOneVerseFoldsIntoItsSubheadingAtALaterOne`,
`aSectionAboveThePageIsNamedOnceBeforeTheTrail`,
`aLaterRowOpensWithItsSectionThoughTheFirstRowHasNone`,
`twoSectionsCarriedOverAreEachNamedAtTheirFirstRow`,
`aHeadingOutOfVerseOrderNeverOpensARow`,
`aCarriedSectionIsNamedAboveItsFirstRowInVerseOrder`,
`aPassageKeepsTheRangeOfASectionFoldedIntoALaterVerse`,
`aFoldedSectionIsReachedFromItsOwnVerse`,
`aFoldedSectionBesideANoteAtItsVerseTakesTheVersesAfterIt`,
`eachFoldedSectionIsReachedOverItsOwnVerses`,
`aFollowedPathIsRecordedAsThePassageShownThere`,
`aFirstRowWithTextHasTheSectionsAboveItAsAPath`, and the fingerprint check in
`clicksOverTheTextReachTheTextView`.

## Context

The Mac pane folded headings itself. `CommentaryPiece.pieces` gathered every
run of adjacent units with a title and no body into one outline path, and
judged "no body" by its own `hasBody` (introduction, translation, commentary
or footnotes). Core 6.1 (37d7d5f) made `LampCommentaryOutline` public, with
one meaning of "title only" for the agent and both apps, and gave readers
`LampLibrary.commentaryPages`: each module's units with the units above them
that the page lacks (`ancestors`).

## Decision

- The pane reads `commentaryPages` and keeps the pages, ancestors and all, in
  the study pane's recents. The document's content fingerprint hashes the
  ancestors (id, book, parent, title, level, order) and the units' `parentID`,
  `hasChildren` and `hasBlocks`, since all of them now change what is drawn.
- The rows are `LampCommentaryOutline.rows(of:)`, called once a module over
  the page's units whole, in the order the pane draws them, and only then
  grouped by the verse the row's own unit starts at, a module's rows
  together in that order. Display order is book, verse (`sv`), `order_index`,
  then id by its bytes; `CommentaryGroup.interimDisplayOrder` sorts the page
  so, interim until core 6.2b's `LampCommentaryOutline.inDisplayOrder(_:)`.
  The fold and the openings run in drawn order: in printed order, a section
  carried over from the chapter before was named over a 2:9 note printed
  first and so drawn under the 2:1 note above it. The fold needs no print
  adjacency for this, since it joins only a `parent_id` descendant and stops
  at a missing titled ancestor. Core's fold
  and its sections opened once both work across the list passed: read a
  group at a time, a section at verse 1 over a sub-heading at verse 3 was a
  stray path of its own, and a section drawn as a row at its first verse
  would be named again over its child in a later group. A folded row is
  drawn at its own unit's verse, its trail with it, so a section starting at
  verse 1 whose first sub-heading is at verse 3 reads "Section › Sub-heading"
  under verse 3, and verse 1 has no group unless another unit starts there.
  A passage's end is the furthest any of the page's units starting at its
  verse gives, folded away or not, so a section over 2:1–11 folded into a
  2:3 sub-heading still makes a surviving 2:1 passage 2:1–11, as its
  heading and its anchor say. A verse whose units all fold away has no
  group.
- Verse navigation follows one rule over the document's `targets`, kept
  apart from `anchors`, the passages the pane's top edge is read as, so
  `anchorLocations` stays in order for that reverse lookup. The targets are
  every passage, at its heading, over the verses its own drawn rows cover,
  and every section folded into a row's trail, at that row's path, over its
  own verses: its start to its end, or its start alone. One a section, not
  one a row: merged into one range, headings at 2:2 and 2:5 folded into a
  path at 2:8 covered 2:3 and took it from a note over 2:1–4. A verse goes to the target
  covering it that starts latest; with none covering it, to the one
  starting latest before it; with none, to the first. A passage wins a tie
  with a path, its heading being above it. So beside a note at 2:1, a
  section over 2:1–11 folded into a 2:3 sub-heading takes 2:2 and 2:4–11
  while the note keeps 2:1, and a section over 2:3–11 folded into a 2:5
  sub-heading, with nothing at 2:3, takes 2:3 and 2:4. A passage's target
  does not take the range of a section folded away from it, which its
  heading shows; that range is the path's. `CommentaryDocument.target(for:)`
  applies the rule. The shared `VerseAnchorResolver`, which the reader's
  scroll link also uses, chooses the same way but breaks ties by list
  order, so it is left as it is.
- Having followed a verse, the pane records with the scroll link the
  passage it is read as at the destination (`passage(showing:)`, which is
  what `anchorIndex(containing:)` gives there), not the verse or section it
  was sent to. Followed from 2:3 to a path under 2:5 and recorded as 2:3, a
  later layout's report of 2:5 went to the reader as the pane's own move.
- A row whose unit is title only (no `hasText`, a title) is one outline path:
  its trail's titles and its own. A row with text is drawn as a unit was.
  `rows(of:)` folds only chains of title-only units, so a text row has no
  trail; were one to have it, it is drawn as a path above the unit.
- A unit's title is set as prose or as a quiet heading by core's `hasText`,
  which counts blocks too, in place of the Mac's `hasBody`.
  `footnotesAreTheComment` is unchanged.
- Interim, until core 6.2b's `Row.opening` replaces it: each row opens with
  the sections above it that the page lacks. For each row, in the order
  drawn, these are the titles of the row unit's ancestors by `parent_id`,
  walked through the page's units and then `page.ancestors`, that are not
  units of the page, compared by unit id. Any already given on an earlier
  row of the page is left out. They are ordered
  outermost first and drawn before the row's own trail. No heading enters
  them. `InterimCommentaryOpenings` is a small pure type, one a module, that
  the M2b commit deletes.

Rejected:

- Folding sibling title-only units, as `CommentaryPiece.pieces` did. Two
  sections at one verse became one trail that read the first as the second's
  parent ("Opening discussion › Text, Exposition, and Notes" when neither
  holds the other). The owner's decision: sibling headings stay two rows.
- Telling a section above the page from the page's own by title. NIC repeats
  titles such as "Text, Exposition, and Notes" in every pericope, so a match
  by title would hide a real section; two units of one title are two
  sections.
- Naming the sections only over a module's first row, as cb993b4f did, from
  `sections(above:)` less the titles the same walk gives over the page's
  units alone. See below.
- Drawing a section over every row under it. Repeated, it would be a
  heading on every row.

## Consequences

- A unit whose only body is blocks now draws its title as prose rather than
  as an outline path. The Mac pane does not draw blocks yet, so such a unit
  shows a title over nothing until it does.
- Two modules of the same name are sorted by module ID within a group, so
  each is one run of rows.
- `UnifiedSearchView` still reads `LampLibrary.commentary`, which returns the
  pages' units, and folds nothing.
- A title-only unit can fold across a section the page lacks: Outer and
  Inner on this page with Middle, filed in an earlier chapter, between them.
  Drawing the opening before the trail then reads "Middle › Outer › Inner".
  Core's rows fix it at 6.2b, where such a unit no longer folds; it stands
  only in this interim build.

## What review found

Codex reviewed cb993b4f and found two faults in its first-row rule, both
real.

- Keyed by module, only the first row was opened. A chapter with notes under
  two sections that both began a chapter earlier named only the first, and a
  chapter whose first row is an introduction with no ancestors named none.
  The phone found the same on 97 ESVSB chapters.
- `sections(above:)` also names the heading before each level. Walking an
  ancestor, it can pick up a heading on the page that sorts before that
  ancestor, while the page-only walk stops short of it, so subtracting a
  count of titles left that heading in the path. In a commentary whose
  printed order is not its verse order, Codex's John 2 fixture drew a 2:9
  heading above the 2:1 note and again at 2:9.

The by-id rule above answers both, and a test pins each. Its second round
found the misordered path above, and core's answer that the rows be read a
page at a time. Its third found a surviving passage's range shrunk to the
rows drawn in it, and a carried section named below its first drawn row
when printed order is not verse order; core's answer is display order. Its
fourth found that a section folded into a later verse could not be reached
from its own verse, which went to the passage before; its fifth, that a
section folded away from a verse with a note of its own was reached at that
note. The rule above replaces the two case-by-case targets. Its sixth found
the rule's folded targets merged a row's sections into one range, now one
target a section, and the pane recording the verse it was sent to rather
than the passage it then shows.

## Checked

Real NIC pages (Mark 1, 4, 5 and 9, from lamp-bible-modules' NIC.lamp) were
drawn through `CommentaryDocument.build` on cb993b4f, 61928e9f, ade4fd2f and f3a3210e. Mark 5 opens inside
"5. The Vanquishing of Powers Hostile to God. Ch. 4:35–5:43" and Mark 9
inside "2. The Requirements for Following Jesus. Chs. 8:34–9:1". Each is
drawn once, as the path over the chapter's first verse, and the sections that
start in the chapter keep their own paths. Each of those chapters carries one
section over, and all four commits draw the same paths.
