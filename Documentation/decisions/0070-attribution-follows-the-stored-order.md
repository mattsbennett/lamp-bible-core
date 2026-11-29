# 0070. Attribution follows the stored order

Status: Accepted, 2026-11-28. Built (core: `LampPresentationAttribution`,
`LampPresentationSlide.attribution` and `layoutReading`, `layoutProjection`,
the composed reveal, the validator's `attributionIssues`, held by
`LampPresentationAttributionTests` and `LampPresentationCompositionTests`;
`lamp-bible-macos`: the deck skill's `validate_deck.py`, held by
`DeckValidatorAgreementTests`). The owner's decision of 2026-11-28; planned
by Fable (`../SlideCompositionPlan.md`, "Revision after five review rounds",
item 2). Supersedes in part 0058's paragraph on the remote's projection.

## Context

Which citation credits which passage was decided twice on an arranged slide.
A layout reads the blocks in their stored order and closes a group of
passages at each citation (`quoteGroups`, `columnGroups`), and that is what a
shipped phone draws. The composed reveal paired each frame's passages with
the citations in that frame. The two could disagree, and the remote's
projection, which a shipped phone draws, was reordered to make the layout
read as the frames did.

That reorder never settled. Review rounds 2 to 5 each found a case the last
rule broke, and each fix opened the next: flattening frame by frame lent a
frame's uncited passage to the next frame's citation; holding those back
lent a frame's subtitle and caption, which a layout groups with passages;
two columns, set apart by headings rather than citations, needed their
frames' order kept whole; and holding back only what a frame said after its
last citation was the fifth rule in four rounds. Whatever the projection
showed, the phone's own reading still paired by the order it was given.

## Decision

**A slide's attribution is its layout's reading of its stored blocks.**
Frames place words; they never pair them.

- **Asked in one place.** `attribution` gives each passage the citation its
  layout gives it, through `quoteGroups`, or `columnGroups` on a two-column
  slide. An arranged slide is read as a phone reads its projection: the
  stored order, less what the arrangement leaves out, a caption in a frame
  as words (`layoutReading`).
- **The projection is that reading,** with nothing moved. The credit of the
  picture behind stays the only caption, and a framed figure goes as its
  lines.
- **Where the layout would drop framed words, or a blank slide carries a
  citation,** the projection is read as a title and body slide, and a heading after the first goes as a subtitle,
  since no layout has a second place for one. **Not as a blank slide,** the
  fallback before: a blank slide draws every passage and then every citation
  together at its foot, apart from the passages they credit, so its drawing
  pairs nothing at all. A title and body slide sets a citation that closes a
  passage directly under it.
- **The composed reveal brings a citation with the passages attribution
  gives it,** with the last of them to arrive, whichever frame holds it. One
  crediting no passage that arrives is there from the start, as before.
- **Both validators warn where the frames contradict attribution:** a
  citation crediting passages in two frames, a passage followed in its own
  frame by a citation that isn't its own, and on a two-column slide with
  headings, a passage that falls under another frame's heading, since a
  column runs from its heading to the next. Each message says what the
  citation closes as the layout reads it (back to the previous citation, or
  in a headed column to the column's heading) and to reorder the blocks;
  where one source is meant for passages in two frames, which no reorder
  clears, to repeat the citation in each frame or put the passages in one;
  and where a passage's own citation stands in another frame, to move it
  into the passage's frame.
  A block that names no frame takes the frame of the block before it, so the
  advice says to name its frame before moving it. "Quotations share one
  citation" is said of arranged slides too.

## What follows

- **An author pairs by order, in any frame.** A frame may hold a citation
  for a passage in another frame without contradiction only where nothing in
  either frame reads otherwise; the validators name every place that does.
- **The remote's projection draws what the room reads,** credit for credit,
  wherever no warning stands. Where one does, the phone pairs by the stored
  order, as the room's reveal now does too.
- **The property test** generates arranged slides of every framed kind, in
  every order, on every layout and form: the projection keeps the stored
  order and draws every framed word; its plan pairs as `attribution`; the
  reveal brings each citation with its passages; and where nothing is
  warned of, every frame reads as attribution pairs. A sample goes through
  both validators' agreement test.
- **"Quotations share one citation" asks the quotations' own group.** It
  asked whether any group had a citation, so several quotations after a
  citation standing alone were said to share it; the Python validator asked
  rightly. The generated corpus found it, once the warning reached
  arranged slides.
- **A blank slide with a citation is read as title and body even with
  nothing left out** (Codex, the review after 0070 landed): a blank slide
  draws its citations at its foot and pairs none, so reading it as itself
  made a heading in one frame a passage of another frame's source, which is
  ordinary use of a freely arranged slide.
- **Left: an arranged title slide's body read as its subtitle.** With
  scripture, citation, body, citation in one frame, the layout takes the
  body as the line under the heading, so the room reads the body credited
  by the second citation, and the phone draws that citation before the
  body, crediting nothing. Triggered by a body after a cited passage on a
  title slide; the impact is one line read as credited in the room. Warning
  by a framed block's kind instead would also warn on the ordinary title
  slide whose line under the heading stands before an epigraph and its
  citation, so it stays, said here.
- **"Quotations share one citation" reads an arranged slide as its
  projection does,** by the layout it is projected as: an arranged image
  slide, projected as title and body, is checked as one (Codex, the reviews
  after 0070 landed).
- **A heading owns the frames its column's passages share with it.** A
  passage in a frame with no heading, stored after another frame's heading
  and passages, falls under that heading on a phone, and is warned of; a
  heading alone in a frame above its passages owns them, as a header row
  of frames is meant to (Codex, the last round).
- **A plain blank slide pairs nothing,** so its `attribution` gives each
  passage and each citation alone, as it draws them; arranged, it is read
  as title and body.
- **Two frames can cross citations,** each passage's in the other's frame,
  which no reorder clears; the advice is then to move the citation into its
  passage's frame.
- **0058 stays as it was taken.** Its account of the projection's ordering
  is history; this record is the rule.

## Rejected

- **Pairing by frame,** each frame's passages with its own citations: it is
  what the room saw, but not what a phone that draws the layout reads, and
  every projection that tried to make the two agree failed a new case in the
  next round.
- **Reordering the projection** to pair as the frames do (rounds 2 to 5):
  see the context. Each rule was right for the cases it was written for.
- **A blank slide as the fallback:** see above.
- **Storing the pairing,** a citation naming its passages: a new shape every
  shipped phone ignores, and Studio's Duplicate renews every id it would
  name.
