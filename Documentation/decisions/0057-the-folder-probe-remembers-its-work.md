# 0057. The folder probe remembers its work, not the listing

Status: Accepted, 2026-11-28. Core `LampSyncFilePlan.probeWork` and
`probeStartsAPass`, modelled as `probeWorkHolds` and `probeStartsAPass` in
`Verification/SyncMerge.lean` with their tables. Held on the Mac by
`workAPassCannotSettleStartsOnePassNotOneAfterEveryUpload`. Item R2 of
`../WritingEditorPerformancePlan.md`.

## Context

The owner saw lag while writing, and it coincided with the "Refreshing
Library…" overlay. The installed app's log for 1 h 48 m of writing shows the
cause.

- The two-minute folder probe started a pass 16 times. Each pass ended in a
  refresh of the whole library, about 50 s after the typing stopped.
- Three translations recorded here are gone from the server. A pass marks
  them and never deletes them, so `remoteChanges` named them as work on every
  probe.
- The probe kept the whole listing it had acted on. This Mac's own uploads
  move that listing, so after every burst of writing the listing differed and
  the same unsettled work started another pass.

## Decision

The probe remembers its work, not the listing. The work is each path a pass
would act on, plus the marked files to look at again, each with what the
listing says of it now. A pass starts only when that work is non-empty and
differs from the work last acted on.

- **What still starts a pass:**
  - a file dropped in, replaced or removed by hand;
  - a marked file returning, at any revision;
  - any change to the work itself.
- **Proved in the model:**
  - an own upload listed at its recorded revision is never work;
  - a recorded file gone is always work;
  - unacted work always starts a pass;
  - the work last acted on, unchanged, never does.

## Rejected

- **Ignoring marked files in the probe altogether.** One coming back at the
  exact revision recorded here must still be looked at, and no comparison of
  revisions sees that.
