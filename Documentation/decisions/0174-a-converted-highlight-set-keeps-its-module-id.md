# 0174. A converted highlight set keeps its module ID

The nullable `highlight_sets.module_id` column in UserData stores the module
ID under which a highlight set was published. During conversion the phone
uses `recordHighlightSetModuleID` to store it as metadata on an existing set,
even with sync off. Historical IDs such as `kjv+-highlights` need not meet
today's filename rules.

Recording the ID leaves the set's edit time and deletion ledger unchanged.
Advancing either could make an older name win a merge. `saveHighlightSet`
ignores any supplied module ID and preserves the stored one.

Sync neither reads nor writes the column. When the current source has no
record for a set, discovery finds its module if the server holds it. If the
server has no copy, minting a fresh name duplicates nothing. The owner's
question 12, whether sync should write the column, remains open.

## Considered options

We first tried using the stored ID to resolve tombstones. Review rejected
that because the same name can belong to an unrelated set on another server.
We then tried it as a preferred publication name. Review rejected that too
because it introduced name collisions without preventing duplicates.
