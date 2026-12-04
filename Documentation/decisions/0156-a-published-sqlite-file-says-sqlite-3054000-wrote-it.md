# 0156. A published SQLite file says SQLite 3054000 wrote it

Bytes 96–99 of a SQLite file hold the version of the SQLite that last wrote
it, so the same content from two SQLite versions, on two platforms or across
an OS update, would have two digests and be published twice over. Every
finished SQLite export (`LampPublishedSQLite`: the personal files, the
highlights, compiled and media-carrying modules, a stripped import, and the
format-four and WebDAV rewrites) carries 3054000 there, the version macOS 27
and iOS 27 write, so nothing changed for files already published. Decided by
the owner on 2026-12-03. It gives up the writer's provenance (`.dbinfo`), and
only those four bytes change; files already synced and their records are left
as they are. Another value later, or the real version again, costs every
device one republish of each editable collection.

## Considered options

- **Leave the real version, and have the digest pins skip those bytes**: every
  SQLite change on any device would republish each collection, and files from
  off Apple would always differ.
- **Bundle SQLite on Apple too**: app size and a GRDB build change in both
  apps; still possible beside this if SQLite's page output itself changes.
