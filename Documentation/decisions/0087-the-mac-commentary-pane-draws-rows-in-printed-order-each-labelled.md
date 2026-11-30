# 0087. The Mac commentary pane draws rows in printed order, each note labelled

Status: Accepted, 2026-11-30. Supersedes 0082's display order, interim
openings and passage headings; 0082 stands otherwise. Mac cb993b4f..bc1f0537 on main (the rows, openings and navigation),
then `m2-printed-order` on main 7dc4b77f: 50be4d66 (printed order), 08c6b20a
(core 6.2b's openings), bf218027 (a label a note), eaba3b03 (core's labels,
review fixes), 4ebf3db3 (labels only over something drawn, exact ids in the
key), f8780b26 (a label not repeated under itself) and 2d5f3610 (a blank title
counted as none). Mac
`CommentaryDocument.build(title:pages:style:)` and `target(for:)` in
`CommentaryTextPane.swift`, and the load in `StudyInspectorView`'s
commentary pane. Held by `CommentaryDocumentTests`:
`eachRowIsFoundWhereItBegins`, `eachNoteIsLabelledByItsVerseInPrintedOrder`,
`eachNoteIsLabelledByCoresRule`, `aRowThatDrawsNothingIsNoPlaceToGo`,
`aLabelsSuffixIsPartOfTheDocument`,
`twoUnitsWhoseIdsSwiftCallsEqualKeepTheirOwnReferences`,
`aParentSpelledAnotherWayIsAnotherDocument`, `theKeyIsThePagesAsGiven`,
`aLabelIsNotRepeatedDirectlyUnderItself`, `aLabelComesBackAfterAnythingBetween`,
`aBlankTitleIsNoTitle`,
`siblingHeadingsAreTwoPaths`, `aSectionFoldsIntoItsSubheadingsPath`,
`aSectionAtOneVerseFoldsIntoItsSubheadingAtALaterOne`,
`aSectionAboveThePageIsNamedOnceBeforeTheTrail`,
`aLaterRowOpensWithItsSectionThoughTheFirstRowHasNone`,
`twoSectionsCarriedOverAreEachNamedAtTheirFirstRow`,
`aHeadingOutOfVerseOrderNeverOpensARow`,
`aSectionsNotesAreDrawnInPrintedOrderUnderOneOpening`,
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
  `hasChildren`, `unitType` and `suffix` (what a label is made of, with its
  title and verses) and stored blocks (`blocksJSON`), since all of them now
  change what is drawn. Unit, ancestor and parent ids are hashed byte for
  byte (`LampExactID`), as core's outline looks them up, so a parent spelled
  decomposed where it was composed, which opens with another section, is
  another document. The key is the pages as the pane is given them: `build`
  sorts them by module only to draw them, so its key and the pane's own
  fingerprint of a read agree for pages out of order or empty. It hashes the blocks as stored: core 6.2b's
  `hasBlocks` decodes them on a first read. The pages are fingerprinted off
  the main actor, as they are read, and kept with their fingerprint in the
  recents, so nothing on the main actor reads a unit's blocks or
  references.
- Rows are drawn in printed order, the commentary's own (`order_index`, the
  page's order), as the phone draws them: the owner's choice, so a section's
  notes stay together under its title. `LampCommentaryOutline.rows(of:)` is
  called once a module over the page's units whole, in that order, and the
  rows are drawn in the order it gives them. Core's fold and its sections
  opened once both work across the list passed, in the order passed: read a
  passage at a time, a section at verse 1 over a sub-heading at verse 3 was
  a stray path of its own. One module's rows follow another's, by name then
  ID. A folded row is drawn where its own unit is, its trail with it.
- No verse heads a run of rows. Each note is labelled by core's
  `LampCommentaryUnit.verseLabel`, as on the phone: the owner's choice. A
  unit with a title is labelled by it, where the pane already set its
  title; an untitled verse note by its verse, "v. 3", "v. 3a", or "vv. 3–5"
  where it ends at another verse, with the suffix after the first verse,
  and a range into another chapter naming both, "vv. 8:28–9:2"; and, the
  owner's choice, every other untitled unit, section or pericope, by its
  verses too (core 3711bc7). A label is drawn only over something else the
  row draws: its words, notes or references, or the outline path above
  it. Core labels an empty container too, and alone its label was a bare
  "vv. 12–25" that its verse went to. Nor is a label drawn directly under
  the same label: a row's label is drawn only where it differs from the
  last label drawn in the module with no path or title between, so a
  pericope's exposition, several units each labelled with its range, reads
  its range once. A title of only blanks counts as none throughout the
  pane, so its unit is labelled by its verses; the pane's
  `interimVerseLabel` does so until core's `verseLabel` trims the title
  itself. A row whose label is not drawn is still an anchor and a
  target, at its first paragraph, so navigation and the reverse lookup
  are unchanged. The label is small,
  semibold and grey, its own line in the title's place, so it reads as the
  note's place and not as its words. A title-only row keeps its outline
  path, which is its title.
- A row that draws nothing, label aside (an untitled unit with no text,
  such as a container whose notes are filed in the next chapter), is no
  anchor and no target: its verse goes to the row before, as a verse between rows does.
  Given a place at the text's end, following it had the pane read past the
  text.
  Run headings were rejected: in printed order NIC returns to a pericope's
  first verse between later ones, so a heading at each change of verse
  repeated (Mark 1's ran 1, 2, 1, 3, 1, 4, …), 81 headings in Mark 1 where
  verse order had 40.
- `anchors` and `anchorLocations` are one per row, where it begins, over its
  own unit's verses, in document order: the locations rise, so
  `anchorIndex(containing:)`'s search by offset holds, though the references
  need not, and one verse can begin several rows. Read at the top edge, the
  pane reports the row it is in, its verse.
- Verse navigation follows one rule over the document's `targets`, kept
  apart from `anchors`, the rows the pane's top edge is read as, so
  `anchorLocations` stays in order for that reverse lookup. The targets are
  every row, where it begins (its sections' path when it opens with one,
  then its label), over its own unit's verses, and every section folded
  into a row's trail, at that row's path, over its
  own verses: its start to its end, or its start alone. One a section, not
  one a row: merged into one range, headings at 2:2 and 2:5 folded into a
  path at 2:8 covered 2:3 and took it from a note over 2:1–4. A verse goes to the target
  covering it that starts latest; with none covering it, to the one
  starting latest before it; with none, to the first. A row wins a tie with
  a folded section's path, and of two rows starting at one verse the first
  in reading order wins, unless a later target starts later and covers the
  verse. So beside a note at 2:1, a
  section over 2:1–11 folded into a 2:3 sub-heading takes 2:2 and 2:4–11
  while the note keeps 2:1, and a section over 2:3–11 folded into a 2:5
  sub-heading, with nothing at 2:3, takes 2:3 and 2:4. A row's target does
  not take the range of a section folded away from it; that range is the
  path's. `CommentaryDocument.target(for:)`
  applies the rule. The shared `VerseAnchorResolver`, which the reader's
  scroll link also uses, chooses the same way but breaks ties by list
  order, so it is left as it is.
- Having followed a verse, the pane records with the scroll link the
  row it is read as at the destination (`passage(showing:)`, which is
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
- Each row opens with core 6.2b's `Row.opening`, drawn before its trail:
  the titles of the row unit's ancestors by `parent_id` that are not units
  of the page, compared by unit id, less any an earlier row of the same
  `rows(of:)` call gave, outermost first. No heading enters them. It
  replaces the Mac's interim `InterimCommentaryOpenings`, which held the
  same rule until core had it.

Rejected:

- Folding sibling title-only units, as `CommentaryPiece.pieces` did. Two
  sections at one verse became one trail that read the first as the second's
  parent ("Opening discussion › Text, Exposition, and Notes" when neither
  holds the other). The owner's decision: sibling headings stay two rows.
- Display order, verse then `order_index`, which this pane drew in before
  the owner's decision (`interimDisplayOrder`, for core's planned
  `inDisplayOrder`). It took a section's notes apart when the commentary
  prints them out of verse order, putting each under a different verse's
  passage, and it differed from the phone, which draws printed order. Core
  6.2b has no display order; `rows(of:)` takes the units in the order they
  are drawn.
- Telling a section above the page from the page's own by title. NIC repeats
  titles such as "Text, Exposition, and Notes" in every pericope, so a match
  by title would hide a real section; two units of one title are two
  sections.
- Naming the sections only over a module's first row, as 8b3cd54 did, from
  `sections(above:)` less the titles the same walk gives over the page's
  units alone. See below.
- Drawing a section over every row under it. Repeated, it would be a
  heading on every row.
- A verse heading over each run of rows at one verse, which d252706 drew.
  In printed order the runs are short and their verses repeat; the phone
  labels each note instead, and the owner chose that for both apps.

## Consequences

- A unit whose only body is blocks now draws its title as prose rather than
  as an outline path. The Mac pane does not draw blocks yet, so such a unit
  shows a title over nothing until it does.
- One module's rows come after another's, by name then ID; the pane shows
  one module in practice. Two modules' notes at one verse are no longer
  under one heading.
- A passage no longer has a range of its own: the round-three fix that gave
  a verse's heading the end of a section folded away from it went with the
  headings. A folded section's range is its own target, at its path.
- A unit's `scriptureLinks` is read from the unit where it is needed, for
  the fingerprint and for the text; core works it out on a first read and
  keeps it. Gathered once a build into a table by unit id, two ids SQLite
  tells apart and Swift calls equal (composed and decomposed spellings)
  shared one unit's links.
- `UnifiedSearchView` still reads `LampLibrary.commentary`, which returns the
  pages' units, and folds nothing.
- Core 6.2b's fold does not join a title-only unit to a descendant across a
  titled ancestor the page lacks. Outer and Inner on the page with Middle,
  filed in an earlier chapter, between them now draw as two rows, "Outer"
  and then "Middle › Inner", where the fold had read "Middle › Outer ›
  Inner".

## Edge cases left

- Blocks are not drawn yet (M2's body work): a unit whose only body is
  blocks draws its title as prose, or, untitled, nothing and no label, and
  is no place to go.
- `interimVerseLabel` goes when core's `verseLabel` counts a blank title as
  none; the switch is one line.
- Two rows with the same label and verses are equal targets: a verse they
  cover goes to the first, by design, and the reverse lookup still reads
  each as its own row.
- One module's rows follow another's, by name then ID; the pane shows one
  module in practice, so rows of two commentaries are never interleaved by
  verse.
- A pericope range comes back after any other label between, so in NIC's
  printed order it can recur several times in a pericope ("vv. 1–8"
  returns after each verse note).
- `UnifiedSearchView` still reads `LampLibrary.commentary`, units only,
  and folds nothing.

## What review found

Codex reviewed 8b3cd54 and found two faults in its first-row rule, both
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
when printed order is not verse order; core's answer was display order, and
the owner then chose printed order, which answers it by drawing the rows in
the order the openings are given. Its
fourth found that a section folded into a later verse could not be reached
from its own verse, which went to the passage before; its fifth, that a
section folded away from a verse with a note of its own was reached at that
note. The rule above replaces the two case-by-case targets. Its sixth found
the rule's folded targets merged a row's sections into one range, now one
target a section, and the pane recording the verse it was sent to rather
than the passage it then shows.

Review of the printed-order branch found that a row drawing nothing was
given a target at the text's end, which crashed the pane when followed; that
the fingerprint left out what a label is made of; and that links gathered
by unit id merged byte-distinct ids. All three are fixed above, each with a
test. Its second round, with core labelling every untitled unit, found an
empty container given a bare label and a place to go, a row-start test
reading prose where labels now stand, ids hashed as Swift compares them
rather than byte for byte, and `build` keying the pages it sorted where the
pane keyed them as read. All four are fixed above. Its third found a title
of only blanks drawn as a title, which left its note unlabelled and an
empty unit a blank place to go; that is fixed above, and the review loop
closed with it.

## Checked

The branch's shas below are as committed before it was rebased onto main
7dc4b77f; the status line gives the rebased ones.

Real NIC pages (Mark 1, 4, 5 and 9, from lamp-bible-modules' NIC.lamp) were
drawn through `CommentaryDocument.build` on each commit of the first part.
Mark 5 opens inside "5. The Vanquishing of Powers Hostile to God. Ch.
4:35–5:43" and Mark 9 inside "2. The Requirements for Following Jesus. Chs.
8:34–9:1"; each is named once, as the path over the chapter's first verse.

In printed order (d252706 on core cf93368, and bd276b3 on core e058c39,
identical) the outline paths were the same as in verse order, in the same
order, but the run headings were not: NIC's printed order returns to a
pericope's first verse between the verses after it (Mark 1 headed 1, 2, 1,
3, 1, 4, 5, …). Mark 1 had 81 headings to verse order's 40, with 23 verses
heading more than one; Mark 4 66 to 35; Mark 5 54 to 37; Mark 9 83 to 45.

With a label a note (88a6d87, core 5216ea7's descendant d501347): Mark 1
draws 144 rows and 24 verse labels (17 of them ranges, none repeated), and
15 titled units are labelled by their titles; the other rows are untitled
pericope units, which the phone's rule leaves unlabelled. Mark 4: 119 rows,
35 verse labels (12 ranges; v. 10 and v. 13 twice each), 4 titled. Mark 5:
54 rows, 54 verse labels (15 ranges, 2 repeated), none titled. Mark 9: 103
rows, 31 verse labels (12 ranges, none repeated), 7 titled. Mark 5's top,
rendered light and dark, shows each label as a small grey line above the
serif text, read as the note's place.

With every untitled unit labelled (1f0f035, core 3711bc7), Mark 1 draws 144
rows and 131 verse labels, 76 of them ranges, and 15 titles; its 107
untitled pericope units now carry their range. The ranges repeat over a
pericope's exposition ("vv. 1–13" over the prologue's two paragraphs, "vv.
1–8" over most of the first pericope's), 20 labels used more than once.
Rendered light and dark, they read as labels.

With a label not drawn directly under itself (7f6ca01), Mark 1 draws 92 verse
labels, 39 of them ranges, where it drew 131 (76 ranges): the prologue's
"vv. 1–13" stands once over its two paragraphs, and "vv. 1–8" now returns
only after a verse note between. Rendered light and dark, the second
paragraph follows its rule with no label.
