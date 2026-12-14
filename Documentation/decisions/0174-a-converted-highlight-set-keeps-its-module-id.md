# 0174. A converted highlight set keeps its module ID

The nullable `highlight_sets.module_id` column in UserData stores the module
ID under which a highlight set was published. During conversion the phone
uses `recordHighlightSetModuleID` to store it as metadata on an existing set,
even with sync off. Historical IDs such as `kjv+-highlights` need not meet
today's filename rules.

Recording the ID leaves the set's edit time and deletion ledger unchanged.
Advancing either could make an older name win a merge. `saveHighlightSet`
ignores any supplied module ID and preserves the stored one.

When a highlight set arrives by sync, the Mac records its published module
ID if the column is NULL. A later sync keeps the first name. Importing a
file by hand leaves the column alone.

When gathering for a source, use its recorded ID first, then the ID found
on that server. If neither exists, reuse the stored name when it gives a
safe path no other set claims. This lets a set travel to a second server
under its first name. Reserve those names before minting any missing IDs.

## Considered options

We rejected using the stored ID to resolve tombstones because the same
name can belong to an unrelated set on another server. The same risk
rules out preferring the stored ID over a server's own mapping.
