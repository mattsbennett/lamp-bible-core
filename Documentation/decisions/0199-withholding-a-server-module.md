# 0199. A device can leave a module on the server

Fetching a module the phone set aside would undo the set-aside.
The client supplies those choices, and core remembers an install refusal
by source, path and revision only if the device has neither a held copy
nor an editable owner at that path. An editable module of another kind
can reserve the same ID while occupying a different path.
Either choice leaves the server copy alone without claiming it.

## Considered options

Failing every pass would prevent the phone from completing sync. Retrying
every pass without failing would still download the same rejected bytes.
Keying refusals on the app build would retry them after unrelated updates,
so core stamps the cache with the version of its install rules.

## Consequences

A held copy must still report failed replacements and merges so that local
edits and removals keep syncing. The first confirmed refusal appears alongside
the failure, then the device waits for a different revision. A folder member
takes its revision from the manifest. A local import at the same path releases
the hold, but clearing an unrelated ID conflict alone can still leave it in
place. An upgrade that changes the rules stamp or an explicit reset clears
core’s cache across sources. The client keeps its own choices.

Suspected damage takes two matching failures because a short response can
look like a broken archive. This accepts that a proxy cutting the same response
at the same point twice can confirm damage to a valid module. A new revision
or `clearModuleRefusals` releases it.

Held copies are matched with spelling folded, so on a case-sensitive volume a
local `Books/Study.lamp` keeps a refused server `Books/study.lamp` failing on
every pass rather than withheld. Twins that differ only by case are left for a
person to resolve.
