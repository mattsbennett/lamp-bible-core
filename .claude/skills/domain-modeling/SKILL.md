---
name: domain-modeling
description: Build and sharpen Lamp's domain model — its glossary and its decision records. Use when discussing what a Lamp term means or which word to use, when writing or editing GLOSSARY.md, when deciding whether a change needs a decision record, or when writing, replacing or deleting one in core's Documentation/decisions. Modeled on mattpocock/skills' domain-modeling.
---

# Domain modeling

Actively build and sharpen Lamp's domain model as you design: challenge terms,
invent edge-case scenarios, and write the glossary and the decisions down the
moment they settle. (Merely *reading* `GLOSSARY.md` for vocabulary is not this
skill — any session should do that. This skill is for when the model is
changing.)

## Where things live

Lamp is one context shared by three apps, so there is one glossary and one set
of records, both in core, which the Mac and the phone both read:

```
lamp-bible-core/
├── GLOSSARY.md                     ← the language, grouped by area
└── Documentation/
    └── decisions/
        ├── README.md               ← the index and the bar
        └── NNNN-short-title.md
```

A decision about one app still goes in core: a decision about a shape usually
reaches both apps. This skill lives in core only, so there is one copy; an app
checkout reaches it with `--add-dir` on core or an untracked symlink, as for
`lamp-change-workflow`.

## During the session

### Challenge against the glossary

When a term conflicts with `GLOSSARY.md`, say so at once: "The glossary calls
the user's own text a **Writing**; you said 'devotional' — do you mean the
category or the whole thing?"

### Sharpen fuzzy language

When a word is vague or overloaded, propose the canonical one. Lamp has real
collisions — "note" is never used alone: it is a **Commentary note**, a
**Personal note** or a **Footnote**, named in full; "bundle" can mean the **Bundled modules** or a shared file.
Ask which, then use the glossary's word.

### Discuss concrete scenarios

Stress-test relationships with specific cases that force a boundary: "A
Septuagint reader is on Psalm 50 and the commentary note is filed under English
Psalm 51 — is the pane **Away**?"

### Cross-reference with code

When someone states how something works, check the code agrees, and surface a
contradiction: "You said a picture is replaced when it changes, but the install
never replaces a file. Which is right?"

### Update GLOSSARY.md inline

When a term is resolved, write it into `GLOSSARY.md` there and then, in the
format in [GLOSSARY-FORMAT.md](./GLOSSARY-FORMAT.md). Don't batch.

The glossary is a glossary and nothing else: no specs, plans or implementation
decisions. The one allowance is an `_In code_` line where the code's name for a
term differs from the term itself (the UI says **Writing**, the code says
devotional), so nobody puts the code name in front of a reader or renames the
code to match the word.

### Offer a decision record sparingly

Only when all three hold:

1. **Hard to reverse** — changing your mind later costs something real.
2. **Surprising without context** — a future reader will wonder "why this way?"
3. **A real trade-off** — there were genuine alternatives and one was picked for
   reasons.

If any is missing, skip the record. Format, numbering and what to do when a
decision changes: [ADR-FORMAT.md](./ADR-FORMAT.md).

New code never cites a record number: a comment says the *why* in a sentence,
since a record is deleted when the code moves on. Existing citations go as the
code around them is touched (ADR-FORMAT.md, "Code doesn't cite records").
