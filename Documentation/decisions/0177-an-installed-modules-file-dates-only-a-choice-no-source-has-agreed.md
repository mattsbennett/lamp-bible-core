# 0177. An installed module’s file dates only a choice no source has agreed

Following the precedent for skill files in [0049](0049-a-readers-skill-is-deleted-everywhere.md), a download’s arrival says nothing about when the reader chose it. A hand install takes the time of the choice, but that time counts against a deletion only when no source has agreed those bytes at that path. Downloads and portable restores are undated, so a deletion made since the backup still wins.

## Considered options

- Checking only the active source would let an old download’s arrival time bring a deleted module back after a source switch.
- A separate store of install times would distinguish a fresh choice of identical bytes from a touch, but would have to stay in step with every archive replacement and removal. Lamp treats the agreed bytes as unchanged even when picked again.
