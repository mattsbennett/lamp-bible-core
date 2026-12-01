# 0114. A page Lamp draws is walled in

Status: Accepted, 2026-12-01. `lamp-bible-macos`: `LampDesignRenderer`,
`LampAnimationRenderer.SceneFiles` and `LampWorkspaceFiles.openSoleFile`,
held by `SceneWallTests`. Item 6 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its second commit.

## Context

`LampAnimationRenderer` refused every address but the page's folder "for
the video's sake, not a wall against the page's author: the agent that
writes a page can reach the network itself". That held while the only page
Lamp drew was one the agent in front of it had just written.

The design layer changes who that is. Page sources become a deck's files and
sync with it (the plan's "Sync"), and Slide Studio draws a design again on a
change of theme or setting. So a page drawn on this Mac may have been
written by an agent on another Mac, or have come in with a deck, and is drawn
in the owner's session, not the author's. Its author is then the adversary,
and what they would want is:

- to send something off the Mac: the theme, the settings, other files in
  the workspace;
- to read a file outside the page's folder, through a link, a hard link or
  a path, and have it drawn into a still that syncs back;
- to make Lamp keep, or show, text without limit.

The animation renderer's folder was compared as a path string, links
resolved, the comparison records 0026 and 0102 removed elsewhere.

## Decision

**A page Lamp draws, a design's or an animation's, is walled in.**

- **Files.** Each file is read through the page's folder, held open from
  the start of the drawing: for a design, the workspace's `Assets`, opened
  from the workspace with no step a link; for an animation, the page's
  folder, reached from the workspace the same way when `render_animation`
  passes it. A file is served only if `LampWorkspaceFiles.openSoleFile`
  reaches it: a folder at a time, no step a link, a plain file with one
  name, its name looked at again after the open, and read through that one
  descriptor. That is `deckFile`'s check (0102), now shared. Lamp's three.js
  is served only by its manifest.
- **A Content-Security-Policy on every page served:**
  - `default-src 'none'`;
  - scripts and styles from `lamp-scene:` and inline;
  - pictures, fonts and media from `lamp-scene:`, `data:` and `blob:`;
  - `connect-src lamp-scene:`, and the page's own `data:` and `blob:`
    addresses, which are in memory and reach no network;
  - `worker-src`, `base-uri` and `form-action` `'none'`.

  The content rules already block every scheme but Lamp's, `data:`,
  `blob:` and `about:`. The policy adds what they can't: `eval`;
  WebAssembly; a worker, whose own script would be served with no policy;
  a base address; a form.
- **No peer connections.** A script of Lamp's run at the start of every
  document, in the page's world and every frame, takes away
  `RTCPeerConnection`, `webkitRTCPeerConnection`, `RTCDataChannel`,
  `RTCSessionDescription`, `RTCIceCandidate` and `WebTransport`. Peer
  connections open sockets of their own, past the content rules, and the
  policy doesn't cover them, so this guard is part of the wall: a renderer
  that copies the rules and the policy without it has a hole.
- **What the page says is bounded** before Lamp keeps it. A design's frames
  are read by Lamp's script in its own content world. It reads the first 64
  marked elements and cuts each attribute to 200 characters. A settings
  schema longer than 16,384 UTF-16 units isn't sent at all, rather than cut,
  and the page is told it offers no settings. Swift keeps at most 32 frames, each named by
  `^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$`, once, and with room inside the slide.
  The schema is parsed in Swift with the same bounds, and errors are capped
  at 10 of 500 characters and notes at 20. What the page leaves on the keep
  script's registry crosses only as Lamp's own values: a known WebGPU
  failure code or a fixed fallback, and `webgl`, `webgpu` or both for what
  it drew with. A design's drawing answers at most 512 distinct paths, and
  64 KB of their names, and fails past either, and holds at most 128 MB of
  the page's files, a file over what is left refused before it is read. An
  animation's `SceneFiles` checks only each file, at 64 MB.
- **Each design drawing has a web view and a server of its own**, at the
  same address an animation's page has, torn down however the drawing ends:
  the page unloaded, its handlers gone, nothing more served or heard. An
  animation's drawing has always been so.

## What the wall doesn't hold

- **The page's own script.** Inline script stays, because every golden page
  and Lamp's import map are inline. This is an egress wall, not an
  isolation: the page has its document, its folder and the system's fonts,
  and draws what it likes into the still.
- **The whole of `Assets`** is a design page's folder, so it can draw any
  picture in the workspace into its still. The workspace is its author's
  agent's already.
- **WebKit.** A flaw past both the content rules and the policy is past the
  wall.
- **Anything that loads nothing**, such as timing, or a page that spins.
  Lamp's ceilings, `readyTimeout` and `frameTimeout`, bound each step of a
  drawing (its load, its fonts, its pictures, its readiness, its draw, its
  reads and its snapshot), not the drawing as a whole, and reading and
  hashing the page's files is outside them. So nothing bounds how long a page
  drawn again in Studio takes all told; a test chooses no ceiling at all.
- **An animation drawn without a workspace**, by a caller other than
  `render_animation`, has its folder opened by its path, links above it
  followed.
- **When a deck this Mac didn't build is drawn again.** Whether that takes an
  explicit action is still open in the plan. It matters beyond the page's
  script: a page drawn again here reads this Mac's `Assets`, pictures its
  author never saw included. So a design that came with a synced or
  imported deck, drawn again on this Mac, can bake this Mac's own pictures
  into a still that then syncs to other devices.

## Wrong first

Codex's first round on the Mac's commits found the wall short in five
places, each now held by a test:

- `render_animation` resolved a page that was a link before the folder's
  check saw it, so the link's target was drawn. It now opens the page by its
  own name.
- An SVG can be loaded as a document and run script, and was served without
  the policy. It is now served under it, as a page is.
- A design page could post to the error handler itself, and what it posted
  was formatted before it was cut short. A design's problems are now
  reported from Lamp's own content world, and both renderers look at a
  report's type and length before formatting it.
- What a page says was cut by UTF-16 units, so a cut could split a character
  and fail the whole report. It is now cut at whole characters, and a schema
  too long to read isn't sent.
- A design that failed or timed out left its page running in the kept web
  view. It is now unloaded, and the view let go.

Codex's second round found the first answer to that last one short, and
Fable ruled on it (a change to the plan): the design session kept one web
view between drawings, and each drawing was a new document at an address of
its own, `d1`, `d2` and on. That kept view leaked from one drawing into the
next: the address and `history.length` grew, a page's timers outlived its
drawing, and an error it reported late landed on the next one. So the same
inputs did not draw the same picture. The session now keeps only the
compiled rules, three's manifest and the scripts' sources, and each drawing
makes its own web view and server at the one address and tears them down
however it ends. Two more holes in the same class closed with it: CSS motion
a page made `!important` outranked Lamp's rule against it, so Lamp cancels
each CSS animation and transition before it reads the frames; and a timer or
a script's animation could move the frames between the read and the
snapshot, so Lamp reads them again after the snapshot and refuses a page
whose frames differ between the two reads. That catches a difference
between the reads, not every motion during the capture: a frame that moves
and comes back before the second read passes.

Codex's third round found three more:

- The policy refused connections to the page's own `data:` and `blob:`
  addresses, the first version listing them as something it added. Nothing
  in the wall needs them refused, since they are in memory and reach no
  network, and three's GLTFLoader reads a model's embedded buffers and
  pictures through them, so a model with them embedded lost its texture or
  failed. They are now allowed; scripts and workers are as they were.
- A file the page asked for twice in one drawing was read twice, so one
  rewritten between the requests was drawn in both versions and
  fingerprinted as the second. Each path is now answered once a drawing, a
  refusal included, and every later request gets that answer; the page's
  files a drawing holds are capped at 128 MB.
- Lamp's three.js was fingerprinted by its manifest's hash, never by the
  bytes read. Each file is now read once a session, its bytes hashed and
  checked against the manifest, and a file that differs is refused.

Its fourth round found four more:

- A frame an ancestor's `overflow` or `contain: paint` cut, or a clip path,
  was read at its full size, which the still doesn't show. It is now left
  out with a note, under Fable's class-B ruling: a frame drawn at another
  size than laid out is refused.
- The session kept a three.js path the manifest doesn't name, with its
  refusal, for the helper's life, so a page could make it grow. A path the
  manifest doesn't name is now refused before anything is kept, and the
  session keeps only Lamp's own files.
- The WebGPU status crossed the bridge as whatever the page put on the
  registry, a megabyte of text included, before Lamp chose its own words
  for it. Lamp's expression now returns only a known code or a fixed
  fallback.
- A data URL given as a setting reached the page in two spellings: as its
  text from the command line, and re-encoded from the MCP SDK's data. Both
  now take one spelling, `data:<type>;base64,<data>`, and the length limit
  applies to it, so one setting has one fingerprint either way.

Its fifth round found two more in the wall (and three in the tool and its
frames, in 0115):

- A drawing kept every path it was asked for, misses and empty files
  included, which the 128 MB cap didn't count. A design's drawing now
  answers at most 512 paths and 64 KB of their names, and fails past
  either.
- What an animation drew with crossed as whatever the page left on the
  registry, a megabyte of text included. Only `webgl`, `webgpu` or both
  cross now.

Its sixth, and last, round found two more:

- The expression bounding what an animation drew with used the page's own
  array methods, which the page can replace. It now asks for each mode on
  its own and returns one of four fixed literals.
- A design's file was read whole before the drawing's budget was checked.
  What is left of the budget is now passed into the read, and a file over
  it is refused by its size before any of it is read.

## Rejected

- **No inline script** (a nonce or hash for each): every golden page would
  have to be rewritten, and so would Lamp's import map, for a wall whose
  point is egress.
- **WebAssembly and blob workers allowed.** The animation suites pass
  without either (48 tests). No addon Lamp ships needs them: `WorkerPool.js`
  ships, but only for loaders Lamp doesn't.
- **Following links that stay inside the folder**: telling one that stays
  from one that leaves is the string comparison 0026 removed.
