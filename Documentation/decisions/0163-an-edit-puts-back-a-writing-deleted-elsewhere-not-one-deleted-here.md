# 0163. An edit puts back a writing deleted elsewhere, not one deleted here

A writing open in an editor can be deleted underneath it: on another device,
arriving by sync, or on this device, from the list. The editor's next save
then finds no stored copy. Written anyway, the save records the writing as
present after the deletion, so it comes back on every device. The phone wrote
it back in both cases; the Mac already told them apart.

Both apps now follow the Mac's rule. A writing deleted on another device
while it was open here is put back by the edit, and the app says so: an edit
made after a deletion arrived wins, as sync's own ledger has it, and the
person can delete it again if they meant to. A writing deleted on this
device stays deleted: a save still on its way when the person deleted it
writes nothing and records nothing. Both go through core's held save
(`LampPersonalLedgerStore.saveHeld`): a copy or none for the first, a copy
that must be stored for the second.

On the Mac, a Delete closes the writing's editors first, and a save from work
that outlived its editor (a chat turn finishing later) never puts one back.
On the phone, the one save that outlives the editor is the person's own last
typing, written as the screen goes, so it puts a writing deleted elsewhere
back too. Which writings were deleted here is kept in memory for these text
saves, beside the writes that delete them, since no such save outlives the
app, each with the copy the Delete removed: an editor holding a later copy
(the writing brought back since, by an import) is not refused for it.

A save of a document beside the writing follows the same rule, but its files
do outlive the app. For those core keeps which writings were deleted here in
the user database, and refuses the put-back itself
(`LampLibrary.putBackWriting`; 0207).

## Considered options

- **Never put back** (refuse every save of a writing no longer stored): the
  edit made while the deletion was on its way is lost without a word, though
  it came after.
- **Always put back** (the phone before): a Delete on this device is undone
  by a save that was already queued, and the deletion undone everywhere.
