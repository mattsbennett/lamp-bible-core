# 0110. The deck commands read the library as Lamp's agent tools read it

Status: Accepted, 2026-12-01. `lamp-bible-macos`: `LampBundledModules`,
`LampAgentAccessPolicyFile`, `LampAgentDeckLibrary`, the `scripture` library
of `render` and `renderFile`, `LampWorkspaceDeckImport`,
`LampPresentationStudioEdits.recordImported` and `sweepMarkers`, and
`LibraryModel.agentAccessPolicy` with `publishAgentAccessPolicy`, held by
`DeckBundledTranslationTests` and `AgentAccessPolicyFileTests`. Core:
`withoutWorkedOutValues` beside `LampLibrary.workedOut`, and the book bounds
in `LampReferenceParser.chapterCount(ofBook:)` and `LampCanonicalBooks.book`,
held by `LampPresentationChartTests`. Item 4 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its seventh loosening.

## Context

Building the golden deck (2026-11-29), an agent in the writing's workspace
ran the app's own helper from a shell: `lamp-mcp --build-deck …` and
`--render-deck …`, each with `--library-root` and nothing else. Every KJV
quotation came back "Could not read KJV 16:8 to check this quotation. Is that
translation installed?", and the Sheol chart came back as two zero bars. The
owner then saw 0 and 0 in Slide Studio, after Lamp had imported the deck.

Three places made a `LampLibrary(rootURL:)` with no bundled-modules archive:
`--build-deck`'s chart worker; the deck preview's quotation check, behind
both `--render-deck` and `render_deck`; and the app's own import of a
workspace's deck, which drew the 0 the owner saw. A library told nothing of
the archive shows no bundled module, even when the bundle is unpacked in its
`Bundled` folder: `preparedBundledDatabaseURL` checks the archive first, and
the marker it trusts is the archive's size.

The first two had no access policy either. And the import wrote the
library's deck, counted from every translation the reader holds, into the
workspace (`.lamp/presentation-in-library.lampdeck`), with the library's chart
diagnostics in `presentation-import.json`. It did so before this record for
imported translations such as the ESV; reading the bundled ones added theirs.
Each window also wrote the policy file from its own state, so hiding a
translation with no writing open left the file allowing it.

**The threat** is an agent learning, from what Lamp volunteers, text or
counts from a module the reader's access policy keeps from it. This is not a
sandbox: an agent running as the reader can name its own `--policy` or open
the library's SQLite, as `LampAgentDescriptor` says.

## Decision

- **One way to find the bundled modules, `LampBundledModules.archiveURL`:**
  `Contents/Resources/bundled_modules.db.zlib`, one folder above the running
  executable's own, after links are resolved. That covers the app in
  `Contents/MacOS` and the helper in `Contents/Helpers`.
  - The app's eight places use it.
  - The helper's serving modes use it after `--bundled-modules-archive` and
    the descriptor. The deck commands return before the descriptor is read,
    so for them it comes straight after `--bundled-modules-archive`.
  - Unpacking stays core's, under its `.prepare.lock`.
- **Two channels.**
  - **Pull.** Module-derived data reaches an agent only as the answer to a
    call it made, through `LampAgentLibrary`, under the policy read at that
    call. What a call returned may stay: revoking access is not retroactive.
  - **Push.** What Lamp writes into a workspace unasked carries nothing
    derived from a module. It is a function of the agent's own deck, the
    writing and Studio's structural edits, so no policy is consulted and
    nothing in it goes stale.
- **The deck commands pull.** They read translations through
  `LampAgentLibrary` (`LampAgentDeckLibrary.commandLibrary`), under
  `--policy` or else the library's policy file, found without being named
  only if it was written for that library. Given `--library-root` with
  neither, the command exits, naming the file and how to write it; without
  `--library-root` it reads no library, as before.
  - **The file is bound to its library by the library folder's name**
    (`"library": "Library"`), which `readBound` checks against the root it
    is asked for. A second library or a backup in the same folder has
    another name and is refused, so it never runs under this library's
    grants. The name, not the path: the file sits beside its library in one
    folder, so the name picks out that folder, and moving the two together
    (another Mac, another home) keeps the binding, where a recorded path
    would break until Lamp wrote the file again. Nor an identifier kept in
    the library: a new file there, which a copy carries. The policy and its
    binding are taken from one read of the file, so a file replaced between
    two reads cannot pair one library's policy with another's name. Charts are worked out with
  `charts(from:)`, the worker `build_deck` shares. Quotations, from the
  command and from `render_deck`, are read with `readPassage`:
  - a withheld translation is "not available to agents, so this quotation
    was not checked";
  - a reference outside the canon's books, or past three digits of chapter
    or verse, is reported on its slide, never packed into a verse identifier,
    where it would overflow or check another passage;
  - a passage cut short by the policy's verse limit is reported as not
    checked whole.
- **The import pushes.** It moved out of the view into
  `LampWorkspaceDeckImport`. `presentation-import.json` validates the deck as
  the agent wrote it, before its charts are worked out, and carries no chart
  diagnostics: the agent has those from `build_deck`, and the reader sees the
  library's on screen. It leaves out the warnings the launch sweep takes out
  (below), "no values yet" on every chart written as it should be among
  them, so the sweep never rewrites a status this Lamp wrote; the warnings
  about the chart as written stay. The marker holds the deck without chart values,
  headword or sources (`withoutWorkedOutValues`, in core beside `workedOut`,
  so what is filled and what is cleared live together); Studio's edits are
  compared with them left out on both sides. The library's deck keeps every
  value; the reader sees the library's chart notes, by slide, in the pane
  alone. The draft, context, instructions, revisions and editor focus carry
  the writing's own text and references, nothing read from a module.
- **At launch, what an earlier Lamp pushed is migrated, once**, as a
  workspace never opened again is where a shell agent would read: each
  marker is rewritten stripped, and each `presentation-import.json` loses
  the warnings an import took from the library (at `chart`, `….chart.source`
  or `….chart.values`; the validator's own name a field of the source) and
  keeps its account of the import, its message recounted. The sweep reads
  and rewrites each workspace under the one in-process lock that every
  marker write and every status read-modify-write takes (an import's, and
  the speaker notes' update), so neither puts back what the other wrote
  between its read and its write, and it passes by a link anywhere on the
  way, which could lead into another library.
- **One policy file per library**, `AgentAccessPolicy.json` beside it: the
  bytes every writing session's helper reads. `LibraryModel.agentAccessPolicy`
  is a function of the AI switch, the module-access settings and the modules.
  `publishAgentAccessPolicy` is the file's one writer: on resolving the hidden
  modules (a hide, an unhide, the modules read or installed), on a preference
  change and on the AI switch settling.
  - **Revocation first.** A policy that turns access off (AI or module access
    off) is written at once, at launch too, since an older file may allow
    what the settings no longer do. Only an allowlist of enabled modules waits
    for the modules, which before they load would allow none.
  - It compares before it writes, over bytes that are the same for equal
    policies (the allowlist sorted), and writes whole and renames, so a
    failed write leaves the old file, and throws: Test Module Tools reports
    that rather than calling the old file Ready.
  - Settings, the descriptor's republish, a writing chat's preparation,
    remote chats and the health check call that writer and use the URL it
    returns. The descriptor grants outside apps access only beside a policy
    written then: where the write fails or waits for the modules, it goes
    out with every switch off, and one granting nothing always goes out. A
    writing chat's preparation, here or for a paired phone, throws rather
    than start a helper on an older file.
- **Bounds before arithmetic.** `chapterCount(ofBook:)` and
  `LampCanonicalBooks.book` compared `book - 1` with their indices, which
  traps for `Int.min`; both test the range first.

## What follows

- A helper started by hand with only `--library-root` serves the bundled
  modules too. Its unnamed policy is still every module.
- A reader chat's helper still reads its own copy of the policy in its
  workspace.
- The bundle's marker is still the archive's size.

## Wrong first

Round 1 wrote the marker and the status as "the agent's view": charts worked
out again under the policy at import time. Round 2 found that data at rest
under a policy goes stale. Access revoked after an import left the counts in
the workspace. The policy file itself went stale when a translation was
hidden with no workspace open. Fable re-planned the boundary as the two
channels above. That plan's "never before the modules load" was wrong for
revocation, as round 3 found: at a launch with AI off it left the old
enabled file in force until the modules were read. The sweep at first
stripped markers only, raced an import, and followed links.

## Rejected

- **`agentView`, redacting pushed data under the policy.** Data at rest
  under a policy needs redaction again on every change of it, in every
  workspace.
- **Refusing to run without `--policy`.** The default is the same file a
  session's server is started with anyway.
- **Withheld chart paths on `LampPresentationChartReport`**, to drop the
  validator's "no values yet" beside "not available to agents". Only round
  1's import status put the two together; no deck tool (`build`,
  `buildFile`, `render`, `validate`) combines validator and chart-worker
  issues, and the status now carries no chart-worker issues.
- **Reading an unpacked `Bundled/bundled_modules.sqlite` with no archive.**
  Nothing could tell a stale unpack from a current one.
- **A plain `LampLibrary` given the archive** for the commands. It would read
  translations the policy withholds.
- **Defaulting the serve mode's missing policy to the library's file.**
  Sessions start `lamp-mcp` by hand with `--library-root` and expect every
  module; that is its own decision.
