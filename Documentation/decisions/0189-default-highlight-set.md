# 0189. A phone's first highlight set and the default set are one set, kept under the default's ID

A phone and a Mac could put the first highlights for one translation in two
sets at different paths. After the incoming ledger and any same-name folds,
gather folds the phone default into `personal-highlights:<original translation ID>`.
The reader addresses this ID directly, and every device can derive it even
after a translation changes its ID.

The phone set must have a non-personal ID, a stored publication name of
`<stem>-highlights` with a nonempty lowercase stem, and exactly the title
`My <UPPERCASE STEM> Highlights`. Both sets must name the same translation.
Numbered names, renamed sets, UUID mints from earlier splits and sets with
no stored publication name stay separate.

## Considered options

- Tombstoning the phone file at the fold could sweep a device's unsent
  highlights before a build without the fold had a chance to send them.
- Folding by translation alone would combine sets the reader kept apart.
- Folding across paths at install could answer the phone file with the
  default's export. Gathering first lets each path keep its own identity.
- Translating arriving ledger keys could apply the deletion of an old set
  to the default. The fold moves child times only when it has both sets.
- Giving the phone the default ID at creation prevents new splits, but
  cannot bring existing pairs together. Core supports both creation under
  that ID and the fold.

## Consequences

A first set made on an older phone's sheet with a blank name or with exactly
the automatic title is indistinguishable from an automatic first set at
the unsuffixed path. Both fold. A household with only phones gets the same
fold when a newer phone's default meets an older phone's first set.

The default keeps its name and takes the phone description only if it has
none. Conflicting themes follow the later stored second of the parent sets,
with ties going to the default. Editing a theme alone leaves that clock
unchanged. Marks and their deletions follow the same rule as a same-name
fold. A default deleted and made again keeps the phone set's matching
highlights. A phone set saved after the default's deletion retired it
comes back with everything its file holds, and folds whole into a default
made again.

A removal on an old build reaches the default when the changed phone
file comes down and folds again. An identical mark saved later survives.

The phone file stays on the server. A local fold row keeps its unchanged
revision claimed without an export. A changed revision comes down for the
next gather. If an older build deletes only the default, the claim lapses
and the surviving phone file comes down again. Deleting the default here
also retires the folded IDs. A client queues a returned module ID only
where it has a file record for that path. A fold at gather drops the
proposed name at a source with no such record because another phone can
publish there before the next pass. The Mac takes a name from legacy
defaults only for a live set or a recorded path. A phone set that has
come back renamed now stands on its own.

The local fold row also lets an edit under the old ID reach the default
after reopening the library. An exact live ID takes precedence if the
phone set returns, and deleting the returned set ends the redirect. A
Mac pass that fails after a fold still tells the
reader to refresh because the local transaction has already committed.

Two devices can each make the default before either has synced. Deleting
it on a device with no record of it at the active source removes the local rows and records
deletions only for its marks. An identical mark on another device goes
too. The set and theme names on that device survive because the same
colour and style can have a different name there. Erasing local highlights
clears the fold rows and in-memory redirects without publishing a deletion.
