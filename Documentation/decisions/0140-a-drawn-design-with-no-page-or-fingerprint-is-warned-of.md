# 0140. A drawn design with no page or fingerprint is warned of

Status: Accepted, 2026-12-03. Core: `LampPresentationDeckValidator`'s
design issues; `lamp-bible-macos`: `validate_deck.py`'s
`design_warnings`; held by `LampPresentationSlideDesignTests` and by
`DeckValidatorAgreementTests`' `bothValidatorsReadADesignAlike`, where
both validators warn in the same places. The slide design layer plan's
item 10 (`../SlideDesignLayerPlan.md`), its ninth commit.

## Context

A design's `page` names what drew its still, and `drawn.with` the
fingerprint of everything the page read (0114, 0115). `render_deck`'s
stale check draws the page again and compares fingerprints (0130); Studio
draws a kit page again from its `page` (0133, 0135, 0138). A design pasted
by hand, or trimmed, with a still and no page or no `drawn.with`, is drawn
as stored and can never be checked, and until now nothing said so. Codex
raised it in round 6 on item 8; the warning waited for item 10, since
every fixture without a page would gain it.

## Decision

- **A drawn design, one with a still Lamp can draw, is warned of where it
  has no `page`, and where it has no `drawn.with`**, each at its own path,
  `slides[i].design.page` and `slides[i].design.drawn.with`, saying it is
  drawn as stored and never checked, and that the remedy is the `use`
  `render_design` gave, whole.
- **A warning, not an error**: the deck opens and draws as before.
- **A field Lamp can't read** keeps its own warning (0127), and isn't
  warned of again as missing; **a design with no still, or one Lamp can't
  draw**, has its own warning, and isn't warned of for these.
- **Core's validator and `validate_deck.py` say it alike**, held by the
  agreement test.

The existing fixtures needed no change: those with a design and a still
already carried what the agreement corpus expects of both validators.
