# 0174. A highlight set keeps the module ID it was published under

A highlight set should keep its published name when it travels to a second
server. The phone records that name in `highlight_sets.module_id` during
conversion, even with sync off. Sync fills a NULL column from an incoming
module or, for an existing set, once from the current server's records.

## Considered options

Previously, sync neither read nor wrote the column. Discovery found a set
already on the server, but a second server without a copy could give it a
different name. The owner chose to keep the name across servers in stage 3,
question 12.

We rejected using the stored ID to resolve deletions or override a server's
own mapping. The phone can reuse a name such as `kjv-highlights` for an
unrelated set after deleting the first one.

## Consequences

The source's record wins, followed by discovery on that server. A stored
name must give a safe, unclaimed path. Sync reserves those names before
minting and excludes tombstoned paths from both choices.

Recording the ID leaves the edit time and deletion ledger alone. Advancing
either could make an older name win a merge. Backfill leaves the file
revision unchanged and triggers no upload. A hand import and
`saveHighlightSet` preserve the stored ID, even a historical name such as
`kjv+-highlights`.
