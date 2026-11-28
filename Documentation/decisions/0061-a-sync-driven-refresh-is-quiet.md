# 0061. A refresh a sync asks for is quiet

Status: Accepted, 2026-11-28. Mac `LibraryModel.refresh(quiet:)`, held by
`QuietRefreshTests`. Item R1 of `../WritingEditorPerformancePlan.md`.

## Context

Whenever the launch sync or the 30-second remote check reported that a pass
had run, the Mac read the whole library again. That read raised the
"Refreshing Library…" overlay and assigned each list it publishes: modules,
highlight sets, plans, writings, quizzes and the rest. Every assignment
rebuilt every view that reads the library, the open writing included,
whether or not anything had changed. The owner saw it as lag while writing.
The probe fix in 0057 makes these reads much rarer, and this makes the rest
cheap.

## Decision

A read that a sync asks for is quiet.

- It raises no overlay.
- It assigns a published list only where it changed.
- The writings list is compared off the main thread. It is published only if
  no save published one while the comparison ran: published then, the list
  read before the save would undo it.
- The Strong's indexes are built again only when the modules changed.

The launch read, imports and the Settings buttons stay as they were, and
the reader still reads its chapter again.

## Measured

`QuietRefreshTests`:

- A quiet read that finds nothing new publishes none of the library's
  lists.
- A loud read publishes them all.
- A writing saved behind the model's back still reaches the list, with no
  overlay.
