# 0171. Sync keeps notes and writing modules outside the personal collections read-only

On 2026-12-12 the owner chose the published path as the test of ownership
because the phone can mark a separate module editable. Only
`Notes/notes.lamp` and `Writing/writing.lamp` belong to My Notes and My
Writing, so the Mac installs other notes and writing modules read-only
and leaves editing them on the Mac for later. Folding a module into a
personal collection sent its entries back to the phone a second time
under the collection's identity, and we keep existing copies because we
can no longer reliably tell which entries came from a module.

## Consequences

- Outside the two collection paths, sync refuses older notes or writing
  modules that lack an embedded ID or columns needed for reading and
  search, leaving both personal collections untouched.
- The installer refuses an ID outside the identifier rule without folding
  the module. If the filename and embedded ID disagree, sync can fetch the
  file repeatedly or publish it under the embedded ID.
- As with other modules, sync claims the installed file under a lowercase
  `.lamp` extension. It claims `Notes/study.LAMP` as `Notes/study.lamp`
  and fetches the remote file again on each pass.
- Four-part note media paths lose the module ID. Extra writing media can
  collide by writing ID or download repeatedly.
- Installed modules share one ID space. A writing ID shared with a folded
  copy can make selection ambiguous. Older clients can still fold and
  republish entries.
