# 0154. Studio draws a workspace page only from its deck's own writing, on this Mac

A design whose page isn't one of the kit's keeps that page in its **Writing**'s
workspace, whose `Assets` doesn't sync: the slide records the page's path
(`design.page`), and nothing imports, fetches, prunes or checks it, so a
**Deck** that arrives by sync or import brings its still and frames and no page.
**Studio** draws such a page only from the workspace of the writing the deck
names (`writingID`), found from the **Library** by fixed steps,
`AgentWorkspaces/Writing/<folder>/Assets`, following no link; only on the
author's action (a setting, Draw Again, Redraw Designs); and it writes only the
still, into the library's `Presentations/Assets`, where `render_design`'s still
of the same drawing has the same name and fingerprint. Where that workspace or
page isn't on this Mac, Studio says so and draws the design as stored: it never
looks in another workspace, nor takes the kit's page in its place. So a deck
made elsewhere never has this Mac's pictures baked into its still, while a deck
that claims a writing this Mac holds is drawn from this Mac's page with the
deck's settings, the case 0114 left open, accepted because the writing and its
workspace are the author's own, and a page changed since its still was drawn is
said, never redrawn by itself.

## Considered options

- **A workspace page never drawn again in Studio** (the earlier record, a
  design's page stays in its workspace): Studio drew such a design only as
  stored and said nothing of it, so its settings couldn't be changed there,
  nor its look redrawn after a theme edit. Dropped for this.
- **Pages and their files copied into, or synced through, `Presentations/Assets`**:
  a page's own files are named by no deck, so the prune would delete them; the
  fingerprint hashes the page's path, so a page renamed to keep two decks'
  apart draws as another; and that folder is every deck's, so a page drawn
  there could bake any deck's pictures into a still that syncs.
- **The still written beside the page, in the workspace**: Studio would become
  a writer of a folder only agents and the helper write, and the still would
  still reach the deck only through the next import.
