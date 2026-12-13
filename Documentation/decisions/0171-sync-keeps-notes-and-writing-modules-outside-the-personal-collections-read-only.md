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
- Sync refuses a standalone module whose embedded ID disagrees with its
  filename. The installer also refuses invalid IDs and IDs reserved for
  personal collections. A refusal leaves the collections free to reconcile.
- An older `.LAMP` spelling on a case-sensitive server can replace a held
  `.lamp` module's archive and be uploaded over it. This is pre-existing
  for every module kind, since Lamp itself writes lowercase `.lamp`.
  We record it here and leave it unresolved.
- Four-part note media paths lose the module ID. Extra writing media can
  collide by writing ID or download repeatedly.
- Installing a standalone writing module does not fetch its attachments.
  Sync gathers writing media only for My Writing, so it does not republish
  those attachments either. Support is planned with media for installed
  modules.
- Installed modules share one ID space. A writing ID shared with a folded
  copy can make selection ambiguous. Older clients can still fold and
  republish entries.
- If a damaged derived database lacks a required metadata column, reinstalling
  can trap in the inspection code's non-throwing decode, which predates this change.
- Conformance checks tables, columns and identity but not every row's values,
  so a hand-made archive with NULL entry IDs can install and then trap a reader.
