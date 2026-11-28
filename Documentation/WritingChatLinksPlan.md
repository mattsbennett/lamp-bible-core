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
