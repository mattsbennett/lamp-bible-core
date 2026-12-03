# 0134. Studio's redraws are latest-wins, with no clock

Status: Accepted, 2026-12-02. `lamp-bible-macos` 9d64a4f8: `LampStudioRedraws`;
held by `StudioRedrawsTests`. The slide design layer plan's item 10
(`../SlideDesignLayerPlan.md`), its second commit.

## Context

A setting dragged in Studio asks for a new drawing at every step, and a
drawing takes 75 to 120 ms (G1, item 6), more in the app. G1's tiers said a
debounce past 300 ms and drawing only at a build past 1 s, both by the
clock, and record 0115 left the call provisional until a whole Studio edit
was timed.

## Decision

Each slide has at most one drawing in flight and one waiting. A newer ask
replaces the waiting one; a drawing that lands starts its slide's waiting
one. So however fast the steps come, a drag draws its first step and then
its latest, and never one superseded while it waited; no timer decides
anything. A gone slide starts nothing more. A landed drawing is written
only if its slide still asks for it (0133). The queue once also took every
design at once for a theme edit, the selected slide's first, holding the
rest behind it; that went with 0138, where a theme edit redraws nothing
and Redraw Designs draws its batch apart from the queue.

G1's tiers now decide only feedback: how soon Studio shows that a still is
being drawn, which Studio shows the moment it is asked.

## G1, measured

Measured end to end in the app once Studio drew (item 10, the fifth
commit), from a setting's asking to the deck holding its drawing, on a
Release build on the owner's Mac with the machine quiet: a single edit, a
median of 172 ms (128 to 207 ms; one turn of the main queue later, about
176 ms); a drag of eight steps, from its last step to the deck settled, a
median of 212 ms (162 to 235 ms). Both are under G1's 300 ms tier, so no
debounce would have been called for even by the clock. The first drawing
after launch takes about 2 s, the session's WebKit setting itself up.

## Rejected

- **A debounce by the clock.** A timer's length is a guess, and a test of
  it a test of timing.
- **Cancelling the drawing in flight for each new step.** On a fast drag
  nothing would land until the drag stopped.
