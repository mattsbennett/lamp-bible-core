# 0191. A module bundle stores whole modules in share order

AirDrop delivers separate modules as separate files to open, so a
`.lampbundle` carries them together in one zip. Each `.lamp` is already
packed, and storing it unchanged keeps the space needed to unpack the
bundle within the size of the file. Lamp identifies each module by its
contents, so a manifest would give a second account that could disagree.

## Left as they are

- Writing and unpacking can stop for cancellation only between members.
  A gigabyte module can't be stopped partway through a share.
- A module bundle with only unknown entries says “holds no modules”
  instead of asking the reader to update Lamp.
- A local size of `0xFFFFFFFF` signals a newer format even when it
  contradicts the directory and would otherwise indicate damage.
- The writer writes in place, so callers use a fresh folder for each share.
