# 0109. A commentary's front matter takes its own turns in a search merge

Status: Accepted, 2026-12-01. Held by `aSectionTyingWithUnitsTakesTurnsWithThem`.
Follows 0108 and the phone's front-matter search (iOS 1ca792d), whose Codex
review found the ordering.

## Context

A search that asks for front matter (`includesCommentaryFrontMatter`) reads
each commentary database twice: its units by one index, then its front-matter
sections by another. `gather` appends the sections after the units.
The merge ranks every result by `mergeRank`, and many results tie on it. On a
tie, the kinds go in their order, and within a kind each module takes turns,
by how many results it has given so far.

Front matter counted as its module's results. So a section matched only in
its text, tying with that module's units, took its turn after every one of
them. In the owner's study Bible, "covenant" matches 94 sections, and the
phone's Codex placed the first at result 838. It is the same on the Mac,
which ranks through the same merge.

## Decision

- **Front matter is its own stream.** `LampModuleSearch.turnStream(module:frontMatter:)`
  keys a commentary's front matter apart from its units, so on a tie the two
  alternate: unit, section, unit, section. Each still goes best first in its
  own index's order. Both merges use it: core's result list, and `gather`'s,
  which the apps rank through.
- **How a result is known.** By `LampModuleSearchResult.opensCommentaryFrontMatter`,
  which is true when the result's place is a front-matter section. In
  `gather`, it reads core's hit for an app's result.
- No module id holds a NUL, so the key a section takes turns under never
  matches a module's.

## Consequences

- A search with the flag off ranks exactly as before.
- With it on, a front-matter section ranks among a module's units by its own
  index's order. Units and sections are ranked by two different indexes, and
  their scores do not compare, so on a tie taking turns is all the merge can
  fairly do. It treats two modules of one kind the same way.
- Neither app changes: both rank through `gather`.
