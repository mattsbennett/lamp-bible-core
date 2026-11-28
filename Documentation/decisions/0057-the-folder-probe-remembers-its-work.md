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
- **What starts a pass again for the same work:**
  - a pass started for it that did not run, which forgets it;
  - 30 minutes passing (`probeRetryInterval`). A pass that ran can still
    leave work unsettled, such as a download that failed while the rest of
    the pass went through. The old probe retried such work only because
    this Mac's own uploads happened to move the listing.
- **Revisions are held in one spelling**, so `"r2"` and `W/"r2"` are the
  same work.
- **Proved in the model:**
  - an own upload listed at its recorded revision is never work;
  - a recorded file gone is always work;
  - unacted work always starts a pass;
  - the work last acted on, unchanged and recent, never does;
  - work left unsettled is tried again once it has waited.

## Rejected

- **Ignoring marked files in the probe altogether.** One coming back at the
  exact revision recorded here must still be looked at, and no comparison of
  revisions sees that.

## Review

Codex's first review of this found the following.

- **P2: work a pass did not settle was never tried again.** The retry
  above answers it.
- **P3: a file returning a second time at the same revision.** The retry
  settles it within 30 minutes.
- **P3: ETag spellings.** They are now held in one spelling.
- **P3: the Mac test could pass for the wrong reason.** It now detects a
  pass by its bundle read, which only a pass makes, and brings back a valid
  file.
