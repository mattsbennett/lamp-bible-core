# 0223. Copies of the bundle are merged before the library syncs

When two devices write the settings bundle at once, iCloud keeps both copies.
`LampSyncLibraryPass` merges them in a write of their own and only then syncs,
from the one bundle. The Mac does both in one run. A phone's run ends at the
merge, because its settings part prepares for one write, and the phone starts the
next in the same call, so nobody is told. The part of the merging run joins the
copies and leaves the phone's own settings as they were. The next run brings them
in as it does any bundle, so it gets wrong what an ordinary pass still does: it can
take what an unfinished pass brought for a change made here, or what an older bundle
lacks for a removal, and two phones can hand an old value back and forth. A copy that
arrives while a pass runs ends that pass.

The merge stops, and leaves every copy, where a deletion ledger, plan progress or
book reading can't be read in one of them and another doesn't hold the same bytes,
where they hold one name in two spellings that only look the same, and on the Mac
where a copy holds other phone settings, which only a phone can merge. A file path
in two spellings doesn't stop it where both record the very same deletion, which
joining can't change. A Mac whose phone never syncs again stays stopped. Staying
stopped loses nothing, and a wrong deletion can't be taken back.

## Considered options

- **Merging the copies inside the ordinary pass.** We did this, and dropped it: it
  applied the deletions of every copy but planned files from the current one,
  since a folder's listing takes its revisions from that one. Working from two
  views, one pass could delete the file of another deck with the same file name,
  send back a module deleted elsewhere, or delete a highlight set that another
  copy had put back.
- **The Mac dropping the other copy's phone settings.** Rejected: the phone's
  settings would roll back, and the older values go out again as new edits.
- **Syncing the rest beside a copy left for the phone.** Rejected: the pass would
  again run beside a copy, and every check would find it and run a whole pass.
