# 0056. The writing page keeps its width and counts its body

Status: Accepted, 2026-11-28. Mac `1f2cd9c`, `27e4599`, `ef4fa4f`, `a643fd7`,
`7433653` and `ee0bc24`, held by `TipTapReviewMarksPageTests` (in the bundled
page, in WebKit), `WritingStatisticsTests` and
`eachStaleReportIsAnsweredWhereARefusalIsAnsweredOnce`.

## Context

The owner reported several problems with the writing editor in one list.

- **Smaller type narrowed the page.** The column's maximum width was 35
  ems, so it measured 626 pt at size 13 and 1,061 pt at 24. That read as the
  margins closing in.
- **They asked for more counts.** One count leaves out the headings and the
  footnotes. A count of what is selected sits separately, and the reading
  time follows whichever count is chosen.
- **⌘Z after a restore took every review mark off** until the writing was
  opened again.
- **A selection could not cross a removal bar.**

## Decision

- **The column is a fixed 784 pt**, the width the default size, 17, used to
  give. The reading view's title uses the same constant. A change of size
  changes the type and how many words fit on a line.
- **The count is a choice, and the reading time follows it.** It is either
  every word, or the body alone. The body is read by core's Markdown reader
  (`LampProse.blocks`), the one the page matches. The first version used
  line rules, which Codex's review showed reading underlined headings,
  headings in quotes, code blocks and Windows line endings wrongly.
  - A footnote's marker, `[^1]`, is never a word.
  - The selection is counted as WebKit reads it, as plain text, once it
    holds still.
  - Only the latest read publishes.
- **A page's "marks stale" has its own path.** It is answered every time,
  with no warning. It used to go through the refusal path, which sends one
  text's marks once, so the marks an undo or redo took off were never sent
  again.
- **A restore the page made is the text the coordinator knows**, while no
  newer text has gone to the page. Without this, the host's write of the
  same text went to the page again as a whole-document replace. That put a
  do-nothing step on the page's undo history, and undoing it dropped every
  mark.
- **The removal bar passes the pointer through.** As an uneditable box in
  the line, it received the hit itself, and WebKit then moved the selection
  to the start of the line.

## Measured, and left alone

Selecting about 7,000 words lags. In WebKit, the page's own work per
selection step measures 0.25 ms, and the eight formatting checks it reports
cost 0.4 ms over the whole document. So it is not Lamp's page code, and
going back to WebKit's own selection would change nothing: the selection
already is WebKit's, and only the caret is drawn. What remains is measured
on screen in the performance pass (`../WritingEditorPerformancePlan.md`).
