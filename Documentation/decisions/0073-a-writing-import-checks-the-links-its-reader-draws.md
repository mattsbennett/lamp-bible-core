# 0073. A writing import checks the links its reader draws

Status: Accepted, 2026-11-28. Step 6a of `../RichModulesPlan.md` (0029):
`LampProse.links(in:)` and `LampWritingImport.lampLinks(drawnIn:)`. Held by
`LampWritingImportLinkTests` and `LampProseFootnoteLineTests`. Planned by
Fable, reviewed by Codex.

## Context

A writing import refuses a writing whose Lamp link opens nothing, or names a
verse the Bible does not have. It found those links with a capture of the
Markdown: `](lampbible://…)` up to the first `)` or space, outside fenced
code. That capture was a reading of its own. It refused links a reader opens:
`&amp;` before `sv`, read as a query item named `amp;sv`, and a `)` inside a
value, where it cut the link. And it passed links a reader follows: titled,
angle-bracketed, autolinked and reference-style links, and `lampbible:/` with
one slash.

## Decision

The import checks the links core's reader draws. `LampProse.blocks(content,
options: .writing)` reads the writing, and `LampProse.links(in:)` lists every
run's `link`, through every block that draws text: headings, paragraphs,
quotes, list items, table cells and footnotes. Code, raw HTML, recordings,
pictures and rules draw none. The import keeps the Lamp links among them
(`LampApplicationLink.isLampLink`, the route's own scheme test), each once by
its bytes, in reading order, and puts each `URL`, as the reader holds it,
through the route. The import builds no `URL` and parses no Markdown for
links, so it cannot refuse a link core's reader opens.

Rejected:

- A string entry point to refuse `%2`, which `URL(string:)` repairs to `%252`.
  Every reader opens the repaired URL, so that is what is checked.
- Keeping the capture beside the reader's links. It would keep the false
  refusals.
- A walk of the Markdown parser's links (tried earlier, for three reviews). It
  was a third reading, neither the capture nor the reader's.

## Consequences

- The phone's and the Mac's writing pages are the TipTap editor
  (markdown-it), not `LampProse`. `LampProse` is written to read as the editor
  does, so what is left are parity edges: an inline `<a href>`, `^[x](…)` and a
  Markdown link inside an HTML block are links on some reader and characters
  in `LampProse`, so unchecked. A footnote's definition, which `LampProse`
  read as one document, it now reads as the page does, a line at a time as
  inline text: review found it reading a note otherwise twice. The editor page's WebKit check holds the seam
  app-side.
- A destination `URL(string:)` cannot build, a link with no text and
  `![x](lampbible://…)` are drawn as no link, and are no longer refused.
- A link the route reads that names no verse is still refused, now in every
  drawn form.
- A writing's footnotes field, which the Markdown import moves a trailing
  `---` or `### Footnotes` section into, is not checked, as it never was.
  Checking it was built and taken out after three review rounds, each finding
  another way it judged links no reader draws: its own definitions resolving
  references, a label defined more than once (the Mac keeps the first, the
  phone the last), a legacy `- **1:**` entry, an HTML comment in one note
  hiding the next. The readers do not read the field one way, so there was no
  reader's reading to check. It can be checked once they do. The route itself no longer traps on a reference whose chapter or
  verse no BBCCCVVV holds, which the import's wider reach found: it opens
  nothing from one.
