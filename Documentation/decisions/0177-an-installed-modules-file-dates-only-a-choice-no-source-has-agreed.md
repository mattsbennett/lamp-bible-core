# 0177. An installed module’s file dates only a choice no source has agreed

Following the precedent for skill files in [0049](0049-a-readers-skill-is-deleted-everywhere.md), a download’s arrival says nothing about when the reader chose it. A hand install takes the time of the choice, but that time counts against a deletion only when no source has agreed those bytes at that path. Downloads and portable restores are undated, so a deletion made since the backup still wins.

## Considered options

- Checking only the active source would let an old download’s arrival time bring a deleted module back after a source switch.
- A separate store of install times would distinguish a fresh choice of identical bytes from a touch, but would have to stay in step with every archive replacement and removal. While the agreed copy remains installed, Lamp treats the same bytes as unchanged even when picked again.

## Consequences

When the reader removes a module or sync carries out another device’s deletion here, no agreed local copy remains. Lamp forgets that path at every source so a later hand install of the same bytes counts as a new choice.

Missing or unreadable records leave every install undated for that pass. A new device’s first sync looks the same as a device that lost its records. To avoid reviving an old download, a hand install before that first sync loses to a tombstone. Once the pass saves readable records, picking the file again gives it the time of that choice.

Core clears old arrival dates on agreed archives once. The phone’s own sync pass still checks only the active source and has no migration for those dates. Bringing it into line is work for the phone.
