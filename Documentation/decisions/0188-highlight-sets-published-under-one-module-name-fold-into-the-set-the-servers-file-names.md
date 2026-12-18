# 0188. Highlight sets published under one module name fold into the set the server's file names

Two devices can each start a highlight set for the same translation before
either sees the other’s first file. At one byte-identical published module
name, keep the ID in that file so devices meeting it agree. A sole reader
default takes precedence because the reader addresses it directly, and
UTF-8 order decides when neither ID is in the file.

## Considered options

- Always choosing the smaller ID could make every device change keys even
  when the file already names one set.
- Deleting the other set through the ledger would sweep unsent marks on a
  device still holding it. Carrying its set deletion or translating later
  arrivals under its old ID could strip the survivor.
- Keeping only the later colour would discard a mark. Folding every set of
  one translation would erase distinctions the reader made deliberately.
- A durable map from retired IDs could publish the survivor at a second path.

## Consequences

The fold keeps both colours or styles at one range. Removing a mark from
either set removes it from the fold unless someone made the same mark
later. The incoming ledger applies first. A fold records no deletion.

Names, descriptions and conflicting themes follow the later stored second
of the parent sets. The survivor wins a tie. Themes have no separate edit
clock and saving a theme leaves the parent second alone, so a later theme
edit alone does not guarantee winning a fold.

The Mac’s default and the phone’s first set normally publish under
different names and stay separate. Sets already published under different
minted names stay separate too.
