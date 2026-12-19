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
- Dropping the survivor's old mark deletions at the fold would not last.
  Ledgers join by the later of each time, so the next merge restores the
  deletion and sweeps the mark.

## Consequences

The fold keeps both colours or styles at one range. Removing a mark from
either set removes it from the fold unless someone made the same mark
later. The incoming ledger applies first. A fold records no deletion.

A set's own deletion is not a removal of its marks. The fold leaves behind
child deletions dated at or before the folded-away set's deletion. Where
the survivor was deleted and made again, a mark or theme the folded-away
set still holds outlives a matching deletion at or before the survivor's
set deletion. The fold records it present one millisecond past that set
deletion, keeping any later save, so the deletion cannot take it here or
when it arrives again from another device.

A removal from the survivor after that deletion still wins unless the
mark was saved later. An individual removal before the set was deleted
cannot be told from one the deletion took, and the folded-away set's copy
is kept. A set deletion that reaches a device after it folded can still
take matching marks. A fast clock can also put a child's deletion past
the set's, in which case it counts as an individual removal.

Names, descriptions and conflicting themes follow the later stored second
of the parent sets. The survivor wins a tie. Themes have no separate edit
clock and saving a theme leaves the parent second alone, so a later theme
edit alone does not guarantee winning a fold.

A reader window can still hold a mark whose row disappeared in a fold.
Reader edits address the mark by key. For marks and themes the library
uses a live set with the exact ID first, then follows the folds it made
in memory and the default folds on disk. A cycle stops the lookup.
A rename of a retired set fails and a delete does nothing. Neither can
change the survivor. Files and incoming ledger entries keep their own IDs.

The default set and a phone’s first set can publish under different
names. Record 0189 covers that case. Sets already split under UUID
publication names stay separate.
