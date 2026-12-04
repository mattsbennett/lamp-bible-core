# 0102. The deck tools read a deck file in the workspace

Status: Accepted, 2026-11-30. `lamp-bible-macos`: `LampDeckTools.deckFile`
and the `path` argument of `validate_deck`, `build_deck`, `render_deck` and
`survey_backdrop`, held by `DeckToolPathTests`. Item 2 of the slide design
layer plan (`../SlideDesignLayerPlan.md`), its second loosening.

## Context

The deck tools took the deck as its complete JSON in the call (`deck`),
because the apps they were first written for, Claude Desktop among them,
have no folder to put a file in. An agent in a writing's workspace has the
deck as a file, `presentation.lampdeck`, and had to paste it into every
call. The golden deck of 2026-11-29 was about 100 KB, and the agents
building it found that impractical. One got "The data couldn't be read
because it is missing." from `render_deck` on a 26 KB deck: Foundation's
words for a key or value missing from what was decoded, so what arrived
was not the deck on disk.

`prepare_video` and `render_animation` already take a file in the
workspace by its path, and the deck tools already read the files a deck
names from there (record 0026, "What follows").

## Decision

**In a session opened on a writing's workspace, each deck tool takes
`path`, the deck's file relative to the workspace, in place of `deck`.**
Exactly one of the two is given; neither, or both, is refused with what to
pass. Without a workspace, `path` is refused and `deck` still works. The
schemas say nearly the same: a workspace session's ask for one of `deck`
and `path` (`anyOf`), and any other session's offer no `path` and require
`deck`. A call naming both still passes the schema and is refused by the
handler with what to pass: a top-level `oneOf` would say it exactly, but
some clients refuse a top-level combinator in a tool's schema, and `anyOf`
is the one Lamp's catalog has offered since `search_scripture` and
`import_writing` without a client refusing it.

The file is read as record 0026 reaches a file:

- **The workspace itself opened as a folder that is not a link**
  (`O_NOFOLLOW`), as Lamp opens it to write an agent's configuration.
- **From the workspace a folder at a time**, the path split on the slash
  scalar, refused with a NUL, a leading slash, an empty part, `.` or `..`;
  each folder opened without following a link, the file itself opened
  without following one and without waiting, and taken only if it is a
  plain file (`LampWorkspaceFiles.openPlainFile`). A path out of the
  workspace, a link at the file or at any folder on the way, a folder, a
  pipe and a missing file all get the same answer: no deck file there.
- **A file with a second name is refused** (`st_nlink` over 1). A hard link
  can make a file outside the workspace look like one inside it, and what
  the tools return (a validator's messages, a slide drawn with the words)
  would show it. 0026 left making hard links outside its adversary; a deck
  file has no reason for two names, so refusing one costs nothing.
- **Its name looked at again in the folder held open**, without following
  it (`fstatat` with `AT_SYMLINK_NOFOLLOW`), after the file is opened: it
  must be the same device and inode as the descriptor, with one link.
  Otherwise a deck hard-linked from outside, its inside name removed or
  replaced between the open and the check, would leave the descriptor one
  name, outside, and pass.
- **Checked and read through one descriptor**, so nothing swapped in after
  the check is what is read.
- **At most 16 MB**, past any deck (the golden deck is about 100 KB) and
  short of filling the helper's memory.

The bytes read are then handed to the same functions as `deck`'s text, so a
file at the workspace's top and its text give the same answer: `validate`
and `surveyBackdrop` with the workspace, `render` with its files brought in
by `LampWorkspaceFiles.bringIn`, and `build` with its charts worked out
through the agent library, under the access policy. The files a deck names
are found beside it, in its file's own folder, a deck given as its text
standing at the top (since 2026-12-04, when they agreed with
`lamp-mcp --render-deck`, the deck format and every other reader of a
deck; before then a deck in a subfolder had them found at the top).

## What follows

- The skill's workflow passes `"path": "presentation.lampdeck"` to each
  deck tool, and keeps `deck` for a session with no workspace.
- `build_deck` still returns the filled-in deck as text for the agent to
  write back, and writes nothing: the deck tools stay read-only, which is
  what lets an app run them without asking.
- `manuscript` is still text. A talk's draft is shorter than its deck, and
  can be given a path the same way if it becomes a problem.

## Wrong first

Codex's first round found three holes in the first version, each with a
test now that fails with it put back (`DeckToolPathTests`): the link count
was read from the descriptor alone, so the race above passed; the
workspace was opened following a link, so a workspace that was, or
became, a link was read through; and the schemas offered `path` where no
workspace could serve it. Codex also asked for `oneOf` so a call naming
both is invalid by schema; that was built and taken back the same day, for
the client risk above.

## Rejected

- **The command line's `renderFile` and `buildFile`**, which take a deck's
  URL. They read the deck through its path, following any link, and
  `renderFile` finds the deck's pictures beside it by path too, where the
  tools bring each in through the workspace walk. `buildFile` rewrites the
  deck in place, a write from a tool that says it only reads.
- **Any path on disk**: Lamp's answer about a file would show an agent
  confined to its workspace what lies outside it.
- **Only `presentation.lampdeck`**: an agent may keep a variant or a draft
  of a deck under another name, and the walk reaches every file in the
  workspace as safely.
- **Following links inside the workspace**: telling a link that stays in
  the workspace from one that leaves it is the string comparison 0026
  removed.
