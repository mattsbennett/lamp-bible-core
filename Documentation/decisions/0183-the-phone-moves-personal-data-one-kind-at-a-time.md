# 0183. The phone moves personal data one kind at a time

The phone joins a kind's deletion ledger into the library before importing
its exports in sync mode. If the ledger would delete an item the
phone still holds, the first import records it present after the deletion
and keeps the deletion date.

The phone compares the two stores' exports item by item and checks the
ledger before claiming the whole kind. It leaves the last upload's digest
alone so the next pass can send the library's export if its bytes differ.

## Considered options

- A claim per module would split a kind's ledger between stores. A writing's
  ledger key is just its ID, and readers and sync would have to choose
  between two stores within a kind.
- One claim for all three kinds would rule out checking that sync settles
  on the phone, iPad and Mac after moving just highlights, the simplest kind.
- Swapping in a scratch copy of `UserData.sqlite` built for one kind would
  work only for the first kind. The next swap would replace the data
  already moved.
