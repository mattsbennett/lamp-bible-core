# Writing chat links plan

Planned by Fable on 2026-11-28, against Mac `dde94da` and core `8442ce4`. The
coordinator checked the load-bearing claims against the code the same day.
The owner approved it the same day: ¶ for a line link, small as it is, and
"Main Prose" for the writing, as its tab is named.

Built 2026-11-28 (decision records 0059, 0060 and 0063): steps 1 to 5, 7 and 8. Step 6
is not built; see its item. Step 5's four-provider measurement has not been
run: the instruction is in, and what agents do with it is unmeasured. On the
phone (step 7) a link to the writing's documents is drawn as on the Mac and
opens nothing, rather than opening the writing's files sheet.

## What was asked

In a writing's assistant chat, agents link file names and line numbers:
"draft.md", "L36", "L134–136". Every one opens Finder. The owner asked for:

- documents named as Lamp names them;
- a line link that opens the spot in the open editor, switching tab first;
- line numbers not mentioned at all.

## What is there today

- A reply is drawn by `AgentMarkdownMessageView`, which also draws reader
  chats. A file link goes to `AgentChatFileLink`, which opens media and PDFs
  as clones and shows anything else in Finder, on purpose: the agent
  controls what a link points at.
- A link with no scheme, such as `draft.md`, reaches neither route and does
  nothing.
- The writing's own tab is "Main Prose"; other documents use
  `WorkspaceDocumentTitle`.
- Only the Footnotes field can be told to show a place (`revealToken`), and it
  places a caret, never a selection.
- Matching Markdown text against the page is done in the page
  (`placeByTrace`, `tiptap-editor/src/review-trace.js`), not in Swift.
- Each tab has its own page, so a place shown after a tab switch must wait
  for that page to load.
- The phone draws a reply's raw text (`AgentRemotePanel.reply`). A link
  there takes UIKit's default action.
- Lamp itself tells the agent line numbers (`WritingEditorFocus.contextText`).

## Measured link shapes

From stored writing chats:

| Provider | What it writes |
|---|---|
| Antigravity | `[draft.md](file:///…/draft.md#L36)`, `[L36](…#L36)`, `[L134–136](…#L134-L136)`, `[line 36](…)`; about 120 unlinked "line N" |
| Claude | no links; code spans such as `` `draft.md` `` |
| Codex | one bare absolute path, a picture |
| OpenCode | none stored |

Still to measure: how Codex, Claude and OpenCode cite places when asked,
whether Antigravity follows AGENTS.md, and how far a keystroke moves lines.

## Shape

- **Labels are rewritten as a reply is drawn.** The transcript keeps what
  the agent wrote. One core rule serves both apps:
  - a label that is exactly a document's file name becomes its tab name;
  - a label that is only a line ("L36", "L134–136", "line 36") becomes ¶,
    with the tooltip "Show in Main Prose";
  - any other label is left alone;
  - a code span that is exactly a tab's file name becomes the tab name,
    linked to the tab.
- **The agent is steered too**, by one instruction: the writer sees
  documents by their tab names and sees no line numbers, so to point at a
  place, link its opening words to the file and line.
- **A click on one of this writing's own documents** switches to its tab and
  shows the place.
  - The match is by path alone, with no disk read.
  - The place is the link's words in the document, at the copy nearest the
    cited line; failing that, the cited line of the text as it is now.
  - It is shown as a caret and a brief flash, never a selection.
- **Every other file link** takes today's route unchanged.
- **The phone** draws the same labels. A link to one of the writing's
  documents opens it in the writing's files sheet; other Mac paths are
  inert.

## Order

1. Core `LampWritingChatLink`: parse a target into file and lines, the label
   rule, and line to range. Unused on landing.
2. Mac: the path match, and a label hook in `AgentProseTextSupport`.
3. Mac, Markdown view: the editor's reference in the environment, a stable
   object rather than a closure; the click branch; the body's reveal token
   and flash. The page view switches tab only.
4. Page view: `revealMarked` in the TipTap source on `placeByTrace`, both
   bundles rebuilt, and `TipTapEditorCoordinator.reveal`.
5. The instruction, then the four-provider measurement.
6. For a line-only link in an older reply, the words of that line found
   through the turn's own `afterMarkdown`. **Not built.** Such a link finds
   the cited line as the text now stands, which may have moved (0060).
7. The phone.
8. Decision records and docs.

## Tests that must bite

- **Parsing:** every measured shape, plus `#L36C2`, `:36`, `:36:3`, and
  `draft.md:36`, which `URL` reads as a scheme.
- **Labels:** "L36 of the outline" is left alone.
- **Line to range:** CRLF, a last line without a newline, line 0, past the
  end, and text outside the BMP.
- **Path match refusals:**
  - `context/x.md`, `../other/draft.md` and another writing's `draft.md`;
  - `file://host/…`, and a name that is no tab.

  These pass with a workspace folder that does not exist.
- **Page:** placement in a list, a table and after a footnote; false on
  another text; undo and dirty state untouched.
- **Phone:** "Main Prose" is drawn, and no Mac path stays tappable.

## Risks

- **Agents may ignore the steering,** leaving step 6 to carry line-only
  links.
- **A loosely quoted label** can land on the wrong copy; the flash shows
  where.
- **A library reached through a symlinked path** fails the match and goes
  to Finder, which is safe.
- **¶ is a small target to click.**

## Review

Codex (gpt-6.2-sol, xhigh), round 1, against the pass's own commits.

Fixed, each with a test that fails without it where one could be made:

- **P1, typing lost to a click.** A link that switched tabs bypassed
  `selectWorkspaceDocument`, so the page's last 300 ms of typing was
  dropped. The click now reads the page's edits first, as a tab switch
  does.
- **A cross-tab reveal went to the outgoing page**, and **a same-tab one
  after typing was refused** against text the page no longer held. The
  place is found in the text as just read back; a switch leaves it for the
  new page to take when it reports ready.
- **A Markdown reveal replayed** in another document's freshly made text
  view. The body's view no longer answers a token it was made with.
- **An encoded `#`** (`draft.md%23appendix.md`) was decoded before the
  fragment was split, so it opened Main Prose.
- **A redrawn label overrode the cited line.** "Outline" or ¶ is Lamp's
  word, not the passage's: the line decides.
- **The phone skipped relative links**, the form the agent is told to write.
  It now reads them as the writing's, and only in a writing's chat; in any
  other chat no file link is kept.
- **A reveal at a rule put the caret on a block boundary**, where typing
  made a new paragraph. The caret goes to the nearest text.
- **A label with styles in it** was classified a run at a time on the Mac
  and lost its styles on the phone.
- **The page's late flash** could land on a document loaded in the
  meantime.

Left, as rare and cheap:

- **The phone names another writing's `draft.md` "Main Prose"** when a
  writing's chat links it. It cannot tell writings' folders apart: their
  names are not derived from anything it holds. Agents in a writing's chat
  link its own files. The marker opens nothing.
- **A top-level file the Mac shows no tab for** (`AGENTS.md`) is drawn on
  the phone as a document, by its formatted name. Cosmetic; it opens
  nothing.
- **Two Markdown documents equal but for Unicode normalization.** The
  reused text view can keep the first's text, so the place's offsets are
  off by a unit and the flash's bounds check refuses it. It needs two tabs
  whose text differs only that way.
- **Two tabs with one file name in different folders**: a code span
  `notes.md` links to one of them, not chosen by any rule.

Round 2, against the whole pass with round 1's fixes. No P0 or P1. Fixed:

- **A Markdown-only tab opened from the page took no reveal**: round 1's
  guard against replay also refused the text view made for the click. The
  flash is now handed only to the document it was found in, and a mode
  change drops it.
- **A page reveal for a tab left before its page was ready** was shown on
  coming back. Leaving the tab drops it.
- **The opener's closure held the editor's state** after the writing
  closed. It is let go on disappear.
- **Nearest to the cited line** was measured from the line's start, so a
  copy on the line lost to one just above it. A copy on the cited lines is
  now nearest of all.
- **A click on part of a styled link** sent only that part's words. The
  whole link's range is read.
- **An encoded `:`** (`draft.md%3A36`) was read as a line; **`tel:` links**
  were taken for files and unlinked on the phone; **`file://otherhost`**
  kept its link there; **`.text` companions** were not the writing's on the
  phone.

Left:

- **Emphasis in the document** (`The **new covenant** begins`) stops the
  label's plain words matching it, and the cited line decides. Matching
  across the marks needs an offset map from the plain text back to the
  Markdown; the line is usually right.
- **The Markdown view, made again for a mode change**, puts the caret back
  in sight and takes focus, as it does for the footnotes field. Nothing is
  flashed.

Round 3. Fixed:

- **P1, one document's text written into another.** Older than this pass:
  just after a tab switch, until the new page reports ready, the page
  coordinator held is still the last document's, and reading the page's
  edits then wrote that document's text into the one now selected. A
  second quick switch reached it; a chat link's click was another way in.
  The coordinator now carries the document its page was made for, and the
  page's edits are read only when that is the document selected.
- **A tab closed while the page's text was read** was selected anyway.
- **A reveal handed to a page** stayed armed after a mode change, and a
  page not yet ready for its document took a reveal meant for after it
  was.
- **A soft wrap in the Markdown** stopped the label's words matching across
  it. Line breaks and tabs count as spaces, unit for unit.
- **`alias/..` in an absolute link** was collapsed without the disk, where
  a symbolic link could lead out of the workspace. Such a link is left to
  the file route.
- **A label that is the tab's name**, with no line cited, is looked for as
  words: a heading reading "Outline".
- **The chat's tab names** were each worked out from every tab's title.

Left:

- **Two links side by side to the same place** (`[draft.md](draft.md#L36)[L36](draft.md#L36)`)
  are one link to the text system, and are drawn and searched as one label.
  An agent seldom writes two links with nothing between them.
- **The phone draws `` `draft.md` `` as written**: it relabels links only,
  not code spans. Cosmetic; it opens nothing either way.

Round 4. No P0 or P1. Fixed:

- **Drawing a reply could ask the disk** whether a linked path was a
  folder, which a stalled mount would hold. It is said to be a file.
- **A click still reading the page** switched tabs over a tab the writer
  chose meanwhile. The writer's choice wins.
- **The last document's page, reporting ready late,** could take the next
  tab's reveal. Only the page made for that document takes it.
- **`//host/…`** was read as a path on this machine.
- **A refused reveal stayed armed** for a later load. A page reveal is
  tried once.
- **`./draft.md`**, an encoded en dash in `#L134–L136`, and a column only
  at a range's end (`#L36-L40C2`) were misread.

Left:

- **A CRLF soft wrap** is two spaces to the search and one in the label, so
  a phrase across it matches only elsewhere, or the line decides. Lamp
  writes LF; it needs a CRLF document with the phrase repeated.
- **A flash already drawn** lasts its 1.4 s if the page is handed to another
  tab meanwhile.

Round 5. No P0 or P1. Fixed:

- **Drawing a code span as a tab's link** still asked the disk about the
  path. Folder and file are said, not looked up.
- **An agent's own label that happens to read as a tab's name**
  (`[Conclusion](conclusion.md#L8)`) was taken for Lamp's and not searched
  for. A label Lamp draws now carries a mark saying so; the click goes by
  the mark, not the words.
- **`.//Volumes/…`** became an absolute path; **an encoded en dash in
  `:134–136`** was missed; **a scheme with dots** (`com.example.notes://`)
  was taken for a file.

Left:

- **A Markdown reference definition** (`[unused]: https://…`) or a
  reference-style link in the document stops the page placing a revealed
  place, as it stops review marks: TipTap drops or rewrites them, and the
  trace refuses a text it cannot account for. The tab still opens. Lamp's
  own editors write inline links, and a visual edit rewrites a reference
  link as one.
- **Two chat clicks during one slow page read** can leave the first link's
  tab showing: the second sees the first's switch as the writer's.

Round 6. Fixed: after a page reveal the keyboard stayed with the chat
(the page is now made first responder, as find does); an encoded leading
`/`, and `scheme:/…` with dots, were read as files; a copy of the words
starting inside the last one found was skipped.

Open, P1, older than this pass: **the page's text, read back on a tab
switch, can be refused while a late edit report lands.** Type, pause, type
again, then switch: if the page's debounced report of the first typing
arrives while the switch reads the page, `collectVisualEditorText`'s
"nothing changed meanwhile" check refuses the newer text, and the switch
drops it. A plain tab switch reaches it; a chat link's click is one more
way in. Rounds 1, 3, 4 and 6 each found a defect in this hand-off of the
page's text around a switch, so it goes back to planning rather than
another patch. Planned in `PageTextHandOffPlan.md`, and closed by it (decision 0067).

Left: **a click read slowly while the writer goes to another tab and back**
still switches to the link's tab; the check compares only where the writer
ended up.
