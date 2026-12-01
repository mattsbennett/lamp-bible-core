# 0115. `render_design` draws a page and writes only its still

Status: Accepted, 2026-12-01. `lamp-bible-macos`: the `render_design` tool
and `lamp-mcp --render-design`, both through `LampDesignTool.render`, held
by `DesignToolTests`. Item 6 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its third and fourth commits; the page is
drawn as record 0114 walls it in.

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

- **It takes** `page`, a file under the workspace's `Assets`; `settings`,
  what `window.lampSettings` holds; and a theme to draw in, as `anyOf`:
  - `deck`, a deck file's path in the workspace, read as the deck tools read
    one (0102), with optional `slide`, whose own theme and ground are laid
    over the deck's. The size follows the deck's aspect: 1920 × 1080 or
    1440 × 1080.
  - or `theme`, a theme in a deck's shape, its `id` optional, drawn
    widescreen.
- **It writes only the still**, a JPEG beside the page named after the page
  and the first eight hex digits of its SHA-256, as `render_animation` names
  what it draws, through the page's folder reached from the workspace with no
  step a link. The same inputs give the same name. It never writes the deck,
  so the deck tools stay read-only.
- **It returns:**
  - the still and its size;
  - `frames`, each frame's content box, with `surface`, its border box;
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
- **The helper keeps one design session** for its life, so a second design
  draws warm. `--render-design` draws with a session of its own.

## Rejected

- **Writing the deck**, by placing the still and frames itself: it would make
  a deck tool write, which 0102 keeps them from, and the agent has the deck
  open anyway.
- **An aspect or size argument beside `theme`**: a design is drawn for a
  deck, whose aspect the tool reads. A theme alone is for trying a page out.
- **`takes` on the composition's frames**: a frame has no such field, and
  core reads a frame knowing only its own keys, so it would be lost the
  first time Lamp wrote the deck.
