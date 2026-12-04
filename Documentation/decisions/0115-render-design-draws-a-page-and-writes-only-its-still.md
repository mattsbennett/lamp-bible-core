# 0115. `render_design` draws a page and writes only its still

Status: Accepted, 2026-12-01. `lamp-bible-macos`: the `render_design` tool
and `lamp-mcp --render-design`, both through `LampDesignTool.render`, held
by `DesignToolTests`. Item 6 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its third and fourth commits; the page is
drawn as record 0114 walls it in. Amended 2026-12-02 by 0129: `use` carries
the slide's design, and a background block only where the page drew no
frames; and by 0127: Lamp draws the still as the slide's ground,
unsoftened; and by 0136: a still is named by sixteen hex digits, its stem
lowercased. Amended 2026-12-04: a deck in a folder of the workspace is
drawn for, its page and still beside it.

## Context

The design layer's first step is a tool an agent can use before core knows a
`design` key (item 8). An agent writes a page from Lamp's kit that draws what
lies behind the words, and marks where words go with `data-lamp-frame`. It
needs the page drawn in its deck's colours, the picture saved where a deck
can name it, and the page's geometry in the shape a slide's composition
takes, so it never places a frame by hand again.

## Decision

**`render_design` is one of the animation tools, offered only to a session
opened on a writing's workspace.**

- **It takes** `page`, a file directly in the `Assets` beside the deck (the
  workspace's own with a theme), since a deck's pictures sync only from
  there and the still goes beside the page (one in a folder inside `Assets`
  is refused before anything is read or written); `settings`,
  what `window.lampSettings` holds; and a theme to draw in: exactly one of
  `deck` and `theme`. The schema says `anyOf`, since some clients refuse a
  top-level `oneOf` (0102); a call naming both, or `slide` without `deck`,
  is refused with what to pass.
  - `deck`, a deck file in the workspace, read as the deck tools read
    one (0102), with optional `slide`, whose own theme and ground are laid
    over the deck's. The size follows the deck's aspect: 1920 × 1080 or
    1440 × 1080.
  - or `theme`, a theme in a deck's shape, its `id` optional, drawn
    widescreen.
- **It writes only the still**, a JPEG beside the page named after the page,
  lowercased, and the first sixteen hex digits of its SHA-256 (0136), through the page's folder reached from the workspace with no
  step a link. The name follows the JPEG's bytes, not `with`: the same page
  and the same encoded picture give the same name, and the same inputs need
  not, since a font the page names but one Mac lacks draws another picture
  under the same tokens. The page's folder is held open from the start, and
  the still is written into it once a check has found the page's path still
  naming it. That check is made before the write, not through it: a folder
  moved while the still is being put there can leave it in the folder held,
  at a path no longer its own. It never writes the deck, so the deck tools
  stay read-only.
- **A WebGPU frame Lamp couldn't keep** for its still refuses the drawing, in
  Lamp's own words. Lamp's keep script records the failure's code on its
  registry in the page's world, and Lamp reads the code back after the last
  draw and after the snapshot. Lamp's expression returns nothing, one of
  its own codes, or a fixed fallback, whatever the registry holds, so only a
  known code crosses the bridge, and the page has no handler to post to. A
  page can set or clear that code itself, which changes only whether its own
  still is written.
- **It returns:**
  - the still and its size;
  - `frames`, each frame's content box, with `surface`, its border box,
    each a frame core would draw, its edges rounded to four places and one
    a unit past the slide snapped onto it; a frame turned, flipped, resized
    or under a clip is left out with a note, since a frame may only be
    moved (the clip rule below);
  - `takes` beside them, since a deck's frame has no such field;
  - the page's settings schema, and `applied`, what the page was given;
  - `with`, the fingerprint of what drew it;
  - notes;
  - `use`: a background block naming the still, and a composition of the
    frames, to paste into the slide.
- **Until item 8**, Lamp draws the still as any picture behind a slide,
  softened under the words. So the tool, the skill and the deck format say
  to set no tint, motion or focus on it, any of which would move or change
  it off its frames.
- **What reaches the agent is bounded** as 0114 bounds a page: frame names
  by pattern, the schema parsed in Swift, notes and errors capped. Settings
  given are checked the same way: at most 32, each named by the frame
  pattern, numbers finite, text at most 200 characters.
- **A deck in a folder of the workspace is drawn for beside it.** A deck
  finds its pictures beside it, and the deck tools now do too (0102), so
  the page is in the `Assets` beside the deck, a kit template's still goes
  there, and `use` names the page and the still as the deck does, from its
  folder. A page anywhere else is refused before anything is read or
  written. The page is fingerprinted by that name, so a design draws the
  same, with the same `with`, wherever its deck stands.
- **Clips are judged by a closed rule, unmeasured.** A frame is left out,
  with a note, under a `clip-path` other than `none`, a mask (`mask-image`
  or `-webkit-mask-image` other than `none`) or a legacy `clip` other than
  `auto`, on itself or any ancestor, `html` and `body` included. It is also
  left out under an ancestor (not itself, whose own overflow cuts only what
  it holds) whose `overflow` is other than `visible`, that contains paint
  (`contain` with `paint`, `content` or `strict`), or whose
  `content-visibility` is other than `visible`. Three ancestors are exempt
  from that second list: `html`; `body`'s `overflow` alone (not its paint
  containment or `content-visibility`), when `html`'s overflow is
  `visible`, since that clip then belongs to the viewport; and one with
  square corners whose padding box covers the slide, since what it cuts is
  off the slide, where the bounds check already refuses a frame. A frame
  split across more than one box, more than one non-empty client rect, as
  columns or wrapping inline text make it, is left out too: the box Lamp
  reports must be the one drawn.
- **The boundary:** Lamp vouches for where a frame's box is, not that the
  page painted it there. Opacity, visibility, and anything drawn over the
  frame are left to the sampler.
- **The helper keeps one design session** for its life, holding the compiled
  content rules and what it reads of Lamp's files; each drawing has a web
  view of its own (0114). Concurrent first calls share it: one made while
  another call stored one is let go. `--render-design` draws with a session
  of its own.

## Wrong first

The helper's session first kept one web view, so a second design drew warm.
Codex's second round found it leaked from one drawing into the next (0114's
"Wrong first"), and Fable ruled for a web view per drawing. That round also
found frames read under a scale or a flip with their padding on the wrong
side, and an edge a hair past the slide reported as a frame core then
wouldn't draw. A frame may now only be moved, and is kept only where core
would draw it.

The third round found the WebGPU frame unkept for a design, and its fourth
a frame an ancestor's overflow cut, read at its full size. Its fifth found
three more:

- Round 4's clip check measured an ancestor's rectangular padding box, so
  it missed a rounded corner's cut, and refused panels under a body of no
  height whose clip the root hands to the viewport. Fable ruled for the
  closed, unmeasured rule above.
- A design page in a folder inside `Assets` had its still written there,
  where it doesn't sync. Such a page is now refused.
- Two first calls to `render_design` at once could each make a session.
  The one stored first is now used.

Its sixth, and last, found two more: the body's exemption skipped every
check, its paint containment and `content-visibility` included, where only
its overflow reaches the viewport; and a frame split across columns or
lines was reported as one box. Both are now as the decision says.

The frame's geometry was found short in every round, a new way each time,
however the check was measured. So the closed list here is the boundary:
a frame under anything on it is refused, and anything not on it lies
outside what Lamp vouches for, which is where the frame's box is, not that
the page painted it there.

## Rejected

- **Writing the deck**, by placing the still and frames itself: it would make
  a deck tool write, which 0102 keeps them from, and the agent has the deck
  open anyway.
- **An aspect or size argument beside `theme`**: a design is drawn for a
  deck, whose aspect the tool reads. A theme alone is for trying a page out.
- **`takes` on the composition's frames**: a frame has no such field, and
  core reads a frame knowing only its own keys, so it would be lost the
  first time Lamp wrote the deck.
