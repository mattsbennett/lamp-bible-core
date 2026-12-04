# Decision record format

Records live in core's `Documentation/decisions/`, numbered in the order they are
taken: `NNNN-short-title.md`.

## Template

```md
# NNNN. {Short title of the decision}

{1–3 sentences: the context, what was decided, and why.}
```

That is a whole record. Its value is recording *that* a decision was made and
*why*, not filling in sections.

## Optional sections

Only when they add something real; most records need neither.

- **Considered options** — only when a rejected alternative is worth
  remembering, typically because someone will propose it again.
- **Consequences** — only when a downstream effect is not obvious.

## When a decision changes

The code says *what* Lamp does and stays the source of truth for it; a record
adds *why*. When the code moves on from a record, write a new record for the
new decision, list the old approach in its Considered options ("we did this,
and dropped it, because …"), and delete the old record. Git keeps it. Also
delete any record that fails the bar below.

Before deleting a record, find what cites it — code comments
(`git grep -n "NNNN"` across core and both apps), plan documents, other records
and the README's index. A plan, record or index line points at the new record.
A code comment loses the number and gets the reason in a sentence instead (see
below), so no reference dangles.

## Code doesn't cite records

Because a record is deleted when the code moves on, a comment that says "see
0098" eventually points at nothing, and it tempts a session to keep a stale
record alive because code names it.

- **New code never cites a record number.** Where the *why* matters, the comment
  says it in a sentence. A record, if there is one, names the code it is about;
  the code doesn't name the record.
- **Existing citations stay** until the code around them is touched, or the
  record they cite is deleted. Then replace the number with the sentence. No
  sweep: they go as the work reaches them.
- **Not this rule:** a comment citing a rule of the Lean model in
  `Verification/` (core's coverage test checks those). Those rules aren't
  decision records and aren't deleted this way, so keep citing them.

## Numbering

Take the next number **from origin**, not from your checkout, and check again
just before pushing: several sessions write records at once, and numbers have
collided. If one is taken, renumber yours. Add the record's line to the README's
index.

## When to offer a record

All three must be true:

1. **Hard to reverse** — the cost of changing your mind later is meaningful.
2. **Surprising without context** — a reader looking at the code will wonder
   "why on earth was it done this way?"
3. **A real trade-off** — there were genuine alternatives, and one was picked
   for specific reasons.

Easy to reverse: skip it, you'll just reverse it. Not surprising: nobody will
wonder. No real alternative: there is nothing to record beyond "we did the
obvious thing".

### What qualifies

- **Architectural shape.** "Sync places a commentary's pictures only as
  manifest members; one writer."
- **How the apps and core divide work.** "Module search lives in core; the apps
  only draw results."
- **Technology choices that carry lock-in.** Storage formats, the sync server,
  the agent CLIs Lamp drives — not every library.
- **Boundary and scope decisions**, the explicit no-s included. "Lamp uses only
  documented agent CLI interfaces."
- **Deliberate deviations from the obvious path.** "Footnote numerals at one
  place are set apart by a figure space, not bidi isolates." These stop the next
  session from "fixing" something deliberate.
- **Constraints not visible in the code.** "Copyrighted translations come only
  from files the owner holds, never a publisher's API."
- **Rejected alternatives when the rejection is not obvious.**
