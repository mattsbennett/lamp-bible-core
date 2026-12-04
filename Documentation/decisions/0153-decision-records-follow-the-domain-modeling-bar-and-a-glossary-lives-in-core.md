# 0153. Decision records follow the domain-modeling bar, and a glossary lives in core

Records had been written for every change to a shape, a rule or what the code
may trust, and superseded rather than deleted; by 0152 they were too many to
read and most restated their commits. The owner adopted the bar from
mattpocock/skills' domain-modeling skill (2026-12-03): write a record only when
a decision is hard to reverse, surprising without context and the result of a
real trade-off; one paragraph is enough; when the code moves on, write a new
record and delete the old, re-pointing what cites it. The same skill keeps one
glossary, core's `GLOSSARY.md`, written as terms settle, with an `_In code_` line
where the code's name differs from the term. The rules are in
`.claude/skills/domain-modeling/`.

## Considered options

- **Keep every-change records, kept as history** (the rule since 0001): dropped
  for the reason above. Records 0001–0152 stay until each is replaced or found
  to fail the bar.
- **Records and a glossary per app**: rejected; both apps read core, and their
  terms and decisions are shared.
