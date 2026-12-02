# 0132. The plain-layout check is the author's to choose

Status: Accepted, 2026-12-02. `lamp-bible-macos` cc5ca64f: the deck skill,
`deck-format.md` and `render_deck`'s `plain` description. The slide design
layer plan's item 9 (`../SlideDesignLayerPlan.md`), the plan's loosening 8.

## Context

A Lamp that doesn't know composition, slide themes or designs, such as an
iPhone still on 1.2.1, draws every slide by its layout. The deck skill told
an agent to check each composed, themed or designed slide that way with
`render_deck`'s `plain` option, as the only guard for such phones. The owner
dropped that check from their own work on the golden deck, and the plan
deferred loosening it until the design layer gave a designed slide its own
fallback (item 8: a frameless design writes its still as a background block
for an older Lamp; a framed one is warned of where it has no composition).

## Decision

The check is asked for only where the deck will be shown on a Lamp that
doesn't know composition; otherwise it is the author's to skip. The skill,
the format reference and the tool's own description say so. `plain` itself
is unchanged. The validators still warn of a framed design's still kept as
a background block, which an older Lamp would draw behind its layout's
words. Their warning of a framed design with no composition is not only
about older Lamps: a Lamp that knows designs draws such a slide's layout
over the still too, so it stands whoever the deck is for.

## Rejected

- **Dropping `plain`.** It is still how to see what an older phone draws.
- **Keeping the check for every slide.** It costs an agent a render of the
  whole deck for phones the author may never present on.
