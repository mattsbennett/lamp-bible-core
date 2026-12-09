# Working in lamp-bible-core

Core is the Swift package that the Mac and iOS apps both build against, and it
owns the module contract in `Schemas/`. [README.md](README.md) and
[Documentation/Architecture.md](Documentation/Architecture.md) describe what
lives here.

## Shared checkouts

Other agent sessions are editing this checkout, and the app checkouts beside
it, while you work.

- Never run `git stash`. For isolated work, use a worktree under `.worktrees/`.
- Stage by path, never `git add -A`, and check what's already staged before
  you commit: a peer may have left something in the index.
- Commit on `main`. Rebase before pushing, and don't leave branches behind.
- The apps build against this checkout on disk, not against origin. After
  pushing from a worktree, fast-forward this checkout under the build lock:
  `git merge --ff-only origin/main`, and only when it's clean. Then tell the
  waiting sessions its new HEAD.
- If a core change stops an app from compiling, push it only once that app's
  half is committed and its session is ready to push straight away.

## Building and testing

- Run heavy work under `~/.claude/bin/buildlock`, or `~/.claude/bin/anybuild`,
  which also uses the second machine. Exit 75 means the lock timed out:
  wait and retry, and never build without the lock.
- Take timings only on this Mac, with `--here`, and only while the machine is
  quiet (`uptime`, and no `swift-frontend` running).
- Each commit runs the focused suites (`Scripts/lampcheck`). The full suites
  run once per change, after the last review round and before the push,
  never once per round. Batch mutation checks, and stop a run that stalls
  for about 20 minutes. The `lamp-change-workflow` skill has the details.
- Run a full suite, core's or the Mac's, with core's `Scripts/lampsuite`,
  in that repo's folder and through `anybuild`
  (`--repo lamp-bible-macos -- ../lamp-bible-core/Scripts/lampsuite`), not
  with a bare `swift test`. It builds once and runs the suite as shards side
  by side, keeping every test that encodes video in one shard. It fails if
  any shard fails, crashes or stalls for 20 minutes, and prints every
  shard's `Test run with` lines and a failed shard's issues. Read its exit
  status and all of those lines, not a tail.
- `swift test` also checks the Lean proofs in `Verification/`, which need elan
  (see [Verification/README.md](Verification/README.md)). The Lean model and
  the boundaries written in `Verification/coverage.json` must stay true to the
  code.
- `everyCitedRuleIsInTheModel` only runs when the app checkouts sit beside
  core, so a worktree's suite skips it. Before pushing, check the comments
  you changed: a backticked lowercase name after "(`" has to be a Lean model
  name or a name defined in code.

## Making a change

- A substantial change follows the `lamp-change-workflow` skill
  (`.claude/skills/`). In order: plan, implement, review with Codex, fix what
  the review confirms, and go back to the planner when evidence contradicts
  the plan. Push without asking once the review loop has closed, the full
  suite passes and the citation check is clean.
- Lamp's terms are in [GLOSSARY.md](GLOSSARY.md). Decision records live in
  `Documentation/decisions/`. The `domain-modeling` skill says when a change
  needs a record and how to write, replace or delete one.
- Code doesn't cite record numbers. A comment gives its reason in a sentence.
- Docs describe the current code only. Plans and decision records are the
  exceptions, since they're history.
- Read [Documentation/ColorRules.md](Documentation/ColorRules.md) before
  naming a colour; both apps follow it. Red is the app (controls and what's
  selected), blue takes you somewhere in the text, and every other colour
  carries one meaning. Ask for the role (`LampColorRole`), never a hue.
  Nothing in scripture text is drawn in the accent, and charts use the accent
  alone.
- Core is the only home of these skills. The app repos link to them, and the
  links stay untracked.
