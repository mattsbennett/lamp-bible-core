# 0212. A deletion goes only to the servers that had the item

Two libraries that never met can hold different items under one ID, since a
note is named by its verse. A device that joined its whole deletion ledger into
every server it visited deleted the other library's notes with its own. So the
library lists the servers it has met, in order, and keeps beside a deletion
which of them had this device's copy. A pass turns its ledger to its server
before anything reads it: this device's own deletions that aren't that server's
are set aside, and come back where they belong. All of this is one device's own
and never syncs. The ledger's format and what a device with one server sends
are unchanged, so older builds need no change.

A first pass that is cut off leaves a server's items here before it is met. So
until then the device writes down which items it took in from there, as each is
stored. A deletion heard there takes only those, and one made here is sent there
only of those. An item kept from a deletion there is written down apart: it is
kept once, and still didn't come from there.

A whole file removed here, such as a book, a module or a source, isn't in that
ledger. It goes to the servers the file records name for its path, those that
took this device's copy or gave it one. The names are written down with the
removal, and once more at the next pass, before it fetches anything. Whether the
server has been met isn't asked, because a record is made as each file goes and
not at the end of a pass.

Each name keeps the time of its own removal, because a server keeps a copy
written after the time it is told. A file removed for one server and then again
after another's copy came down has two times. At the later, the first server
would lose a copy saved there in between, which this device never saw. At the
earlier, the second would send back what was just removed. The first keeps its
own time only where the file records show that the other had the file. If the app
was killed after the other's copy came down and before the records were saved,
nothing shows it, and the first server is told the later time.

Only a whole file has a time for each server. A note, anything else in the
ledger and a presentation have a single one. Deleted for one server and then
again after another's copy came down, such an item is deleted at the first by
the later time, so a version saved there in between goes with it.

A file deleted for one server can come down from another before the first is
told. What happens at the first then depends on what the file is. An installed
one, such as a book, is deleted there, and the other server's copy goes up in its
place at the next pass (0215). A document and its marks stay, because a
document held here could be that server's own. So does a notes or writing module
once it is editable here, which counts as making it. A highlight set
stays if it was saved after the removal. One saved before is deleted there, unless
its own server hadn't been met when the set was deleted here: that one is kept, as
any item is.

Two accounts can share an address, and so its file records. A removal is for an
address and an account, and the records keep, in the same file, whose they are:
the account whose pass last finished there. From the start of a pass for another
account until one finishes, they are nobody's, unless it stopped with nothing
sent or fetched, as it does with no network. A file removed then comes back
once, rather than going from a library that never had it from here. Records an
older build left don't say. They are taken for the account that syncs next, from
the first file it exchanges, whether or not its pass finishes. A removal named
from them before that has no account, and acts only while this device knows of
no second one at the address.

A presentation is a file and its deletion is in a record that syncs, so it goes
by the file records both ways. A server's deletion takes the deck here only
where the two agreed on it, and one made here is sent only there. Otherwise the
deck here is dated after the server's deletion and goes up. One that was sent
with no answer is asked about: its deletion goes only if the server's copy is a
version this device sent, and waits while the server can't say. A deck that
comes down from a server after it was deleted for another's sake is dated after
that deletion, so the record of it stays for the servers still to hear. A
deletion on the server's own record is carried out there by whichever Mac finds
it, and so is that of a deck whose writing the server deleted.

A deleted writing's folder on this device is the same one for every server, but
its 30 days are counted for each. That they are over at one says nothing of
another, where the writing may still be. So the folder goes to the Trash (0214)
only once every server still in use here, and that exchanged a file of the
folder with this device, says so. A device syncs with one server at a time, and
one it has left gets no more passes. Its count would never end, and after any
change of server no folder synced with both would ever go. So a server is no
longer in use once 30 days have been counted at others since a pass last began
there. The pass need not have finished or even reached the server, because one
that fails every day says nothing of what is there. So its beginning is noted
before the server is asked for anything. The days are counted, not reckoned
from a date, so a clock that was wrong for a while neither drops a server nor
holds one for a year. A date the clock comes back to was counted already, and
one more than 31 days ahead counts only once a later one bears it out. The copy
on the server that was left stays there.

Which files a server exchanged is told by the file records, and only where all
of those at its address are its own account's. Otherwise every folder waits for
it.

Where the record can't say, an item comes back once rather than a deletion
going where it doesn't belong: a note deleted before the first pass at a server
returns from it, and can be deleted again. The same happens to something of this
device's own that reached a server in a pass that was cut off and is deleted
before that server is met, and to the items of an installed module that is made
editable after first passes that were cut off, since an installed copy can have
come from anywhere. It happens to a presentation whose file records are gone or
are nobody's, or that was last synced under another address of the same server.
With several servers listed it happens as well to a mark or theme deleted from
one highlight set as another joins it, unless the ledger says both held the same
save.

An upload the server took without its answer arriving is remembered only for a
presentation. Any other file sent that way and removed before the next pass has
no record of that server. A book or module comes back once. A source, document
or skill doesn't, as no list names it, and its copy stays on the server. A
presentation sent that way and then changed by another device is no longer the
version sent, so one deleted here comes back once. One deleted there goes up
again once from here, and so does the deck of a writing deleted there, which
then stays with no writing.

Any other whole file is asked the same of a deletion heard from a server: it goes
only if the two shared it (0215).

An iPhone's old store doesn't say where it heard of a deletion. Those of notes,
writings and highlights are named for the server it last finished a sync with,
and only while that server is still the one in use. After a switch, a deletion
it had yet to send there names none, and the item comes back from that server
once. By then the store may hold deletions heard from the next server, which
should not count as the first one's. The phone still says that it had met the
first server, so what was deleted there meanwhile is deleted here. One case
can't be told apart: a first sync at the next server is cut off, and the phone
goes back to the first before it converts. What it heard at the next server
then counts as the first one's, as its old store would have sent it.
Only the last server is named. After a sync at one, then at another, then the
update, what other devices deleted at the first since comes back there once.

An older build that saves the list of removals drops the names. The next pass
asks the file records again. If another server's own file of the same name came
down before that, the records name that server, and its file is deleted. It takes
going back to an older build with a removal still waiting.

## Considered options

- **Ask the list of servers met about removed files too.** A book deleted after
  a first pass that was cut off, or a module deleted while it was apart, then
  came back from the server that gave it.
- **Hold a removal back at an address met only as another account.** That lasts
  one visit. The other account is on the list from then on, and the next pass
  deleted its file.
- **Filter the ledger wherever it is used.** About ten places read it, and one
  forgotten sends a deletion to the wrong library.
- **Keep a time per server for each deletion.** Clocks differ between devices,
  and a deletion made during a pass has no order against it. The order in which
  servers were met needs no clock.
- **Go by the last day counted at a server to tell whether it is in use.** One
  whose check never finishes has no such day, though it is used daily and the
  writing can still be alive there.
- **Wait for every server listed before a deleted writing's folder goes.** One
  that was left never finishes its count. The cost of not waiting: if the
  writing is still alive there, what this device never sent there is only in the
  Trash.
- **Judge a presentation by when its server was met,** as an item is. A server
  is met by a pass with presentations off, and would then have been told to
  delete one it never had from here.
- **Keep a whole ledger per server.** Every deletion would be written once for
  each, and one made here would still need a rule for which to write.
- **Keep everything a server deletes until it is met.** A new device whose first
  pass was cut off then brought back what the others deleted meanwhile, on all
  of them, and at every pass while a file of its own stayed refused.
- **Write down what was here before a server was reached.** That says what its
  deletions may take, but not which made here it is owed: a note tried out on a
  new phone and deleted would take the Mac's note on the verse. What was brought
  from another server since has to be added, and the server's own items with it.
- **Write down which files, not items, came from a server.** From the first file
  taken in, a deletion there of the server's own note on a verse would take this
  device's different note on it.
- **Forget what was only heard on leaving a server.** The next visit would hear
  it again as news and delete another library's item picked up meanwhile. It is
  kept aside as that server's instead.
