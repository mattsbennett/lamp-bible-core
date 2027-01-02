# Decision records

A record says *that* a decision was made and *why*, where the code alone would
not tell a reader. The code stays the source of truth for *what* Lamp does.

Write one only when all three hold (from 2026-12-03; the bar and the format are
in core's `.claude/skills/domain-modeling/ADR-FORMAT.md`):

1. **Hard to reverse** — changing your mind later costs something real.
2. **Surprising without context** — a reader will wonder "why this way?"
3. **A real trade-off** — there were genuine alternatives, and one was picked
   for reasons.

A record can be one paragraph: `# NNNN. Title`, then the context, the decision
and the reason. Add **Considered options** or **Consequences** only when they
earn their place.

**When the code moves on from a record**, write a new record for the new
decision, name the old approach in its Considered options, and delete the old
record — git keeps it. Delete, too, any record that fails the bar. Before
deleting, point everything that cites it (code comments in core and both apps,
plans, other records, this index) at the new one.

**Code doesn't cite records.** New code says its *why* in a sentence, never
"see NNNN"; existing citations are replaced as the code around them is touched
or the record is deleted. Comments citing the Lean model's rules in
`Verification/` are not records, and stay.

**Numbering**: the next number on origin, checked again just before pushing;
sessions write records at the same time.

Records 0001–0152 were written under the earlier rule (a record for every
change to a shape, a rule or what the code may trust, kept as history and
superseded rather than deleted). They stay until each is replaced or found to
fail the bar.

The terms records use are defined in core's `GLOSSARY.md`.

## Index

Records 0001–0017 (0014 has since gone) come out of the scalability pass of 2026-11-24, and 0018–0024 from the context-sync question it raised,
(`../ScalabilityPlan.md`), which holds the measurements and the sequencing.
0025 on comes out of the animation runtime pass of 2026-11-26
(`../AnimationRuntimePlan.md`).
0035 to 0037 come out of the review marks performance pass of 2026-11-27
(`../ReviewMarksPerformancePlan.md`).
0041 is the review record's prune (`../ReviewPrunePlan.md`).
0042 to 0045 come out of the agent holds and approvals pass of 2026-11-27
(`../AgentHoldsAndApprovalsPlan.md`).
0046 to 0052 come out of the skills management pass of 2026-11-28
(`../SkillsManagementPlan.md`).
0053 to 0055 come out of the sync controller harness of 2026-11-28
(`../SyncControllerHarnessPlan.md`).
0056 is the writing editor fixes of 2026-11-28, and 0057 and 0061 come out
of the writing editor performance pass (`../WritingEditorPerformancePlan.md`).
0058 comes out of the slide composition pass of 2026-11-28
(`../SlideCompositionPlan.md`), and so do 0071 (each frame made readable;
it was 0064, then 0068, as origin took each first), 0065 (a slide's own
theme) and 0066 (type by role), its items 2, 4 and 3, and 0076 (Studio
edits a slide's frames) and 0077 (Studio sets a slide's look), its item 7; 0069 (what a slide
plays) and 0070 (attribution follows the stored order) come out of its
revision after five review rounds, 0072 (a video carries the greys it
shows) out of its item 6, 0078 (a survey of where words need no cover)
out of its item 5, and 0080 (a frame holds the picture its layout draws
beside the words) and 0084 (Studio offers a picture only the choices that
keep what the slide draws) out of its item 8, step 1, and 0094 (a chart in a
frame stands on a solid plate over a picture) out of its step 2.
0059, 0060 and 0063 come out of the writing chat links pass of 2026-11-28
(`../WritingChatLinksPlan.md`); its first record took 0058 at the same
moment as the slides record and was renumbered 0063.
0029, 0062, 0068, 0073, 0074, 0075, 0079 and 0082 come out of the rich modules plan
(`../RichModulesPlan.md`): 0029 the plan's decision, 0062 its step 4,
commentary 2.3, 0068 its step 5, a book figure's stored content, 0073
its step 6a, a writing import's links, 0074 its step 6, core's commentary
reader, 0075 its step 7, a commentary's pictures in sync, 0079 the Mac book reader of its
step 6 (M1), 0082 the Mac commentary pane's rows (M2's first part), and
0090 its translation track, done in core (a translation's offsets count
code points, and its verses carry lines, heading kinds, cross-references
and footnotes with inline styles, laid out alike for both apps).
0067 comes out of the writing page text hand-off plan of 2026-11-28
(`../PageTextHandOffPlan.md`).
0081 (a scratch copy sits in a folder made for it) is a sync fix of
2026-11-29, out of no plan: the phone's launch sweep could take a scratch copy
that kept an old file's date.
0083 (Launch asks to stop a writing's chat) is an owner request of
2026-11-29, out of no plan: Launch in Terminal mode did nothing while a chat
was replying in the writing.
0085 (the Mac book reader indexes a section through core) follows 0079 once
core's index read a figure by its parts (core 1820e7a).
0086 (a writing chat can be sent with full access) is an owner request of
2026-11-29, planned by Fable and revised twice after review; native steering, its release 2, follows in its own record.
0087 (the Mac commentary pane draws rows in printed order, each note
labelled) follows 0082 from the rich modules plan, by the owner's choices of
printed order and a label on each note.
0091 to 0093 come out of the writing tabs pass of 2026-11-29
(`../WritingTabsPlan.md`): conflicts answered where the file is, a closed
tab still watched with ⌘W closing the tab in front, and a writer's delete to
the Trash. They were written as 0087 to 0089 while origin was taking 0087 and
0090, and the Mac's commits of the pass cite those first numbers.
0095 (the Mac syncs a commentary's pictures from Media/Commentaries) is the
rich modules plan's step 7.2, the Mac's half beside core's 7.1 and the
phone's 7.3, landed the same day.
0096 (Stop interrupts an OpenCode turn, which runs on the shared service) is an
owner request of 2026-11-29, out of no plan: Stop left OpenCode's step running
on its shared service.
0097 (the commentary panel reads the English chapters a reader's chapter
covers, and stands apart at a link) follows 0074 from the rich modules plan:
the owner's decision of 2026-11-30 on a link landing, and core's
`LampVersification.englishChapters(covering:of:in:)` for reading on.
0098 (the Mac reader places a translation verse's offsets by code point) is
the Mac's half of 0090's commit 2, pushed straight after core's translation
stack.
0099 (the Mac commentary pane draws a 2.3 unit's blocks) is M2's second half
on the Mac, after 0082 and 0087: prose as the pane's own text, figures, tables
and pictures as the book reader's views in TextKit 2 attachments.
0100 (the deck validator is a function a check, held to a stack budget) is
item 1 of the slide design layer pass of 2026-11-30
(`../SlideDesignLayerPlan.md`), whose records are numbered from here as each
item lands.
0101 (the Mac reader trusts only stored tag words, and reads quiz annotations
by code point) closes 0098's first edge after core 74fe785, and moves the quiz
page to code points as core settled.
0102 (the deck tools read a deck file in the workspace) is the slide design
layer pass's item 2, the second of its loosenings, on the Mac. It was written
as 0101 while origin was taking 0101, and the Mac's commits of the item
(48300f83 to c52ebfe0) cite that first number.
0103 (a waiting message can steer a Codex writing chat's running turn) is
release 2 of the owner's chat request of 2026-11-29, after 0086's full access:
redesigned twice with the planner over eight Codex rounds and a real-Codex probe.
0104 (subtitles and captions are set as labels, and a frame's title up to 3.5
times its prose) is the slide design layer pass's loosening 4, in its item 3.
0105 (a comparison marks its first column where the slide asks) is its
loosening 5.
0106 (an overlapping cover is warned of where it is always laid, and noted
where it was drawn) is its loosening 6.
0107 (the Mac reader keeps right-to-left footnote markers in order by a figure
space) closes 0098's second edge and amends its numbering clause, after the
isolates (iOS 633126a's rule) leaked on three Mac paths.
0108 (a commentary's front-matter outline is core's) follows step 6's
front-matter reads, asked for by the Mac before its M3: the phone's outline
rules lifted into `LampCommentaryFrontMatterContents`, and a page's stored
`blocksJSON`.
0109 (a commentary's front matter takes its own turns in a search merge)
follows 0108 and the phone's front-matter search: a section tying with a
module's units no longer waits behind all of them.
0110 (the deck commands read the library as Lamp's agent tools read it) is
the slide design layer pass's loosening 7, its item 4: one way for every Lamp
process to find the bundled modules, module data reaching an agent only as
the answer to its own call, and one policy file per library with one writer.
0111 (a picture behind a slide may be washed toward the ground) is the slide
design layer pass's item 5: a stored, reviewable `wash` in place of a file
darkened offline, drawn and judged in one place each, and a ranged video's
bounds under it, which review corrected twice.
0112 (the Mac draws a commentary's front matter in the commentary pane) is M3
of the rich modules plan on the Mac: front matter read through core (0108),
drawn by M2's pane, found by search (0109), and left by Back, another
commentary or a verse chosen.
0113 (the Mac follows links inside commentaries and books) is M4 of the rich
modules plan on the Mac: the pane reads across numberings (0097), links resolve
through core to a note, a block, front matter, a book section or a passage, and
the pane goes to a note's own chapter with a way back.
0114 (a page Lamp draws is walled in) is the slide design layer pass's item
6: a design's or an animation's page reads only its folder held open,
through no link and no second name, under a Content-Security-Policy, and
what it says is bounded.
0115 (`render_design` draws a page and writes only its still) is the tool on
top of it: a page drawn in a deck's slide's theme, its still written beside
it, and its frames returned as a composition to paste; the deck untouched.
0116 (a run's group is killed until no one is left in it) follows 0083: a
chat's Stop, the end of a run and Quit kill an agent's process group again
until two kills in a row reach no one, since one kill can miss a process
forked as it lands.
0117 (the commentary pane lays its viewport out again until each block's view
is in) fixes the half-drawn pane the owner saw at a chapter's open, after 0099.
0118 (the Mac reader draws a translation's lines, markers, headings and notes)
is the Mac's half of 0090's translation stack and the last rich-modules item on
the Mac: chapterApparatus, poetry lines on core's runs, cross-reference markers
with their panel and setting, styled notes, heading kinds, and carry-on.
0119 (the kit ships beside three.js and is served by its manifest) is the
slide design layer pass's item 7, its first commit: Lamp's design kit in
`AnimationRuntime/kit/`, served to a design's page at `/lamp/kit/` only by
its manifest, and fingerprinted by each file's bytes.
0120 (a design's frame says its scale, ink and rule) is its second commit,
amending 0115: a frame's title scale, its ink by a theme colour's name and
its rule, read from the page into the composition `render_design` returns.
0121 (the kit is classes and scripts, and names no colour) is its third
commit: the structure classes, no custom elements, every colour from a
token, held by a lint and by a grey theme drawing grey.
0122 (the lit ground and tone are canvas, with the kit's own grain) is its
fourth commit: `lampKit`'s ground, tone, colour and frame, drawn at the
slide's pixels from the tokens. 0123 (Vespers Candlelight is core's Vespers
under the lit ground) records that no theme was added for it.
0124 (a template passes in every built-in theme and both shapes) is its
fifth commit: the nine templates, each one script after the kit's, drawn in
all seven themes with words in every frame, judged needing no cover.
0125 (a slide's files are asked in one place) is the slide design layer
pass's item 8, its third core commit: `LampPresentationSlide.assetPaths`, a
slide's blocks' files and its design's still, asked by everything that
lists a deck's files; the design's page is left in the writing's
workspace, recorded and never read (0154).
0127 (a slide's design, and its still as the picture behind) and 0128 (a
design's still is read and drawn unsoftened, amending 0071 and 0124) are
its fourth core commit, after the key itself (its second): the still is
the slide's picture behind, its path and words alone; a background block for an old
phone only where the page drew no frames; no picture of a framed design
sent to a shipped remote; and the still drawn and read with nothing
softened, at its own pixels, after its first commit made softening
the backdrop look's. 0122 is amended beside them: the kit's grain moves a
pixel only away from the ink.
0129 (`use` carries the design, and no tool writes a deck, amending 0115)
and 0130 (a stale design is said, never redrawn) are the item's Mac half:
`render_design`'s `use` written through core's one writer, the template
matrix judged as designs, and `render_deck`'s stale note.
0131 (a cell is read as every tone between its extremes, amending 0071
and 0128) is Codex's second round on item 8, ruled by Fable: a cell whose
range holds the ink's luminance reads at 1:1. Its third and fourth rounds
amended it: a covered cell's range is taken over its tones covered where
the reading keeps them, a softened one's nine, else between its corners,
the least and most of each channel, covered; and 0071 is amended beside
it: each ink is solved at the cover its form draws.
0132 (the plain-layout check is the author's to choose) is the slide design
layer's item 9: `render_deck`'s `plain` check is asked for only where a deck
will be shown on a Lamp that doesn't know composition.
0133 (Studio writes a design whole) is item 10's first commit: a design is
written when its drawing lands, only while its slide still asks for it, its
frames the page's geometry with the author's other edits kept.
0134 (Studio's redraws are latest-wins, with no clock) is item 10's second
commit: a slide has one drawing in flight and one waiting, a newer ask
replacing the waiting one.
0135 (a kit page is drawn from the kit alone) is item 10's
third commit: the kit's nine pages, `lamp/kit/templates/<name>.html`, are
drawn on any Mac with no workspace opened and nothing of it served, which
answers 0114 for them.
0136 (a still's name stands for its bytes, amending 0115) is item 10's
fourth commit, ruled by Fable: `render_design`'s stills and Studio's are
named `<stem>-<16 hex>.jpg` by one function, the stem lowercased, and always
published, replacing what is there, which under that name is the same
picture.

0137 (the asset prune trusts one registry of holds) is item 10's fifth
commit's, ruled by Fable: the Mac's prune keeps what saved decks name and
what `LampPresentationAssetHolds` holds, Studio's undo, its deck on screen,
a still being drawn and a picture being added, each held before its file
exists, and lists the folder before it reads the holds. Another Mac's prune
is carried out here whatever this Mac holds, a recorded limit.

0138 (Studio redraws designs when asked, as one step), ruled by Fable, is
item 10's sixth commit: a theme, type, ground or shape edit redraws
nothing, as 0130 has it, and Studio says how many kit designs it left in
the old look; Redraw Designs draws them all and writes them as one step of
undo, each only where its slide still asks for what was drawn.

0139 (the gallery inserts a drawn template) is item 10's seventh commit:
Studio's gallery shows the kit's nine templates drawn in the deck's look,
in memory, and inserts one drawn whole as one step of undo, a placeholder
block in each frame and a plain layout from a table of the nine.

0140 (a drawn design with no page or fingerprint is warned of) is item
10's ninth commit: core's validator and `validate_deck.py` warn, alike,
of a design with a still and no `page`, or no `drawn.with`, since it is
drawn as stored and never checked.

0141 (words set by WebKit are not trialled) is the owner's decision of
2026-12-03 closing the slide design layer plan's item 11, its gate G4 not
run: what set words would cost outweighs evening a table's cells, which
0142 does natively.

0142 (frames that belong together share one size step) takes item 11's
place, planned by Fable: a frame's `sizeWith`, written by the kit, groups
frames of words whose sizes step down together, the deepest any member
needs, each on its own ladder; a member no size can hold is drawn alone.

0143 (the phone reads a picked module once, by what it holds) is P1 of the
media-carrying lamp plan, on the phone: a shared `.lamp` copied once and
streamed to a temporary database with C1's `LampZlib.decompress(fileAt:)`,
named by core's identity rules rather than its file's name, so a renamed
file imports.

0144 (a 3.0 lexicon nests its senses, and a Strong's key opens no headword
entry) is the lexicon nested-senses plan: BDB's outline carried in the
lexicon itself rather than a new module kind, each sense its own level's
text, read whole against a closed schema, offsets in code points; and a
headword dictionary answers words only, never a Strong's key.

0145 (the plan getters are asked once and handed down) is the slide design
layer plan's item 1b, amending 0100's budget: each public plan getter is a
wrapper over an internal variant handed what it needs, and the validator
asks each plan once, so `validate` reaches 234,288 bytes of stack in Debug
rather than 348,952, held to 286 KB.
0146 (the Mac says what became of a module's media files, and publishes it
stripped) is the Mac's M1 of the media-carrying lamp plan, on core's C4a.

0147 (the phone places the media a module carries where its pass would) is P2
of the media-carrying lamp plan, on the phone: core's checks, staging and
placement made public for a caller with its own library
(`LampModuleMedia.prepare` and `place`), each file placed where the phone's
pass would put it, and the module installed in the library without its table.

0148 (a module is unpacked a chunk at a time, file to file) and 0149 (a
shared `.lamp` may carry its pictures, in `module_media`) are core's part of
the media-carrying lamp plan (`../MediaCarryingLampPlan.md`): every install,
the bundle and the compiler streamed, measured before and after; and a
table of a module's own files, imported where sync would put them and never
over anything, and exported from the Mac and `lamp-module embed-media`,
amending 0029 and 0095.

0150 (a flaky test is made deterministic or dropped) is process win 2 of
the owner's process-wins plan: six tests that failed only in full runs made
deterministic, one of them a real race in Studio's still write, and the
workflow skill's flake triage step.
0151 (the Mac offers a book's or commentary's media files in its export) is the
Mac's M2 of the media-carrying lamp plan, on core's C4b (0148, 0149); with it
the plan is done on core, the Mac (0146) and the phone (0143, 0147).

0152 (the library places carried media by the phone's steps, and placement
names the copy it moved) is that plan's follow-up: one mapping of a module's
carried media for both apps, and a rollback that never takes another
process's file for the one placed, closing what 0147 and 0149 left.
0153 adopts this bar and the glossary (the domain-modeling skill).
0154 (Studio draws a workspace page only from its deck's own writing, on
this Mac) is item 10's eighth commit, and replaces 0126 (a design's page
stays in its workspace), deleted.

0155 (a published file is deflated at zlib level 5, by Apple's encoder or a
zlib core carries) and 0156 (a published SQLite file says SQLite 3054000
wrote it) come out of the core portability plan of 2026-12-03
(`../CorePortabilityPlan.md`), its items 1 and 9.

0157 (a word's lettered number sits beside its plain Strong's key) is item 2
of the word gloss and sub-meaning plan of 2026-12-05
(`../WordGlossAndSubMeaningPlan.md`).

0158 (a lexicon's article lives in a table beside its entry) is item C3 of the
lexicon 3.1 plan of 2026-12-06 (`../LexiconArticlesPlan.md`).

0159 (off Apple, a file's attributes are unknown and no filesystem's
identity is trusted) is item 4 of the core portability plan.

0160 (a writing import adds workspace files and never replaces one) is step
3 of the writing import plan of 2026-12-08, kept beside the three
repositories (`lamp-writing-import-plan.md`).

0161 (a slide list shows pictures its canvas drew and kept) is item 1 of the
slide list pictures plan of 2026-12-07 (`../SlideListPicturesPlan.md`).

0162 (a save is dated after what it follows, and recorded as itself) is item 1
of the writing save stamp plan of 2026-12-10 (`../WritingSaveStampPlan.md`).

0163 (an edit puts back a writing deleted elsewhere, not one deleted here) is
item 3 of the writing save stamp plan of 2026-12-10 (`../WritingSaveStampPlan.md`).

0164 (a copy the person chooses is dated as a save) is item 4 of the writing
save stamp plan of 2026-12-10 (`../WritingSaveStampPlan.md`).

0165 (a note's edit is saved over whatever is stored) is item 1 of the notes
and highlight sets save stamp plan of 2026-12-11
(`../NotesHighlightsSaveStampPlan.md`).

0166 (a set's own edit is dated after its copy; its ledger times stay on the
clock) is item 3 of the same plan.

0167 (a deleted set's path that another set publishes is not deleted) is
follow-up B of the same plan.

0168 (a slash separates workspace path parts, and stored names keep their
identity) covers workspace storage and transfer.

0169 (a document arrival and a writer's conflict answer remain recoverable
separately) is item 5c of the document provenance addendum of 2026-12-11
(`lamp-sync-editor-provenance-addendum.md` beside the repositories).

0170 (an inventory dates a returned source past its deletion) covers source
returns and removals in a writing workspace.

0171 (a lexicon's media is listed per article and synced under DictionaryMedia)
covers lexicon 3.1 pictures and recordings.

0173 (a leading signature is not a document's text, and a text that starts
with U+FEFF is written behind one) covers how the Mac and phone read and
save a writing's documents.

0174 (a highlight set keeps the module ID it was published under) covers
phone conversion and how sync keeps the name on a second server (stage 3,
question 12).

0178 (a client settings part owns plan progress) keeps a removal in the
phone’s library from unfollowing a plan on every device.

0179 (a later local pick wins over an installed module’s manifest write)
covers which whole archive survives when both copies changed.

0180 (a merge that kept something the arriving file lacks sends its export
back) covers when a download must also publish the merged rows.

0183 (the phone moves personal data one kind at a time) covers the ledger,
the comparison and the claim as highlights move first.

0184 (items a deleted module's last agreed copy never held are kept in
My Notes or My Writing) covers offline edits, fresh writing IDs and the
notice on the device that rescued them.

0185 (making a notes or writing module editable skips items held
elsewhere) covers conversion, who holds each item, and how edits and
deletions travel.

0186 (a set-aside copy is dropped once another device saves this
device's copy after the tie) covers how sync recognises a choice made
elsewhere for a note or writing.

0187 (an installed copy's date is set when it arrives and counts only as
a choice no source has agreed; a client hands core its records, never a
pick time) covers when a pick outlives a path or item deletion. It
replaces 0181 (an installed copy's date is kept when the copy is made
editable), deleted.

0188 (highlight sets published under one module name fold into the set
the server's file names) covers the survivor and the marks and deletions
that travel with the fold.

0189 (a phone's first highlight set and the default set are one set,
kept under the default's ID) covers the cross-path fold and when to
retire the phone file.

0190 (a writing keeps footnotes it defines in the body only once) covers
when the field repeats the body and why flattened text has no labels to check.

0191 (a module bundle stores whole modules in share order) covers the
file format chosen for sharing several modules together.

0193 (each reader tab keeps one pinned item) covers what follows the
passage, what stays put and what Chat gives back.

0194 (a writing's documents and marks follow its words) covers the move
after rescue or editor recovery and why an open editor can defer it.

0195 (a document made again under a deleted name is a new file) covers
when a document and its marks survive a deletion elsewhere.

0196 (a removed module leaves its pictures on the server) covers local
folder ownership and how a reinstall recovers the pictures.

0197 (one claim moves the phone’s sync history and files) covers why sync
and the new folders start together and how the phone recovers ownership.

0199 (a device can leave a module on the server) covers client choices
and the revisions core withholds after a refused install.

0200 (a swept file is deleted when its writing was) covers how a held
writing keeps its documents, marks and decks across sync retries.

0201 (a writing's pictures go with its words) covers folder ownership,
server deletion and why a named picture survives any tombstone.

0202 (Lamp's keys follow the Mac's own) covers why the chapter step moved
to a pair shared by every place, and why the keys all move in one release.

0203 (the KJV is a checked download) covers why it left the bundle, why the
app pins the file, and what happens to work on it while none is held.
0204 (an automatic note save is checked) covers what the Mac may write when
a tab or window closes, or Lamp quits, with an unsaved note, and which
rescued copy a note whose module was deleted may replace.
0205 (a hand-off note waits in a file of its own) covers why a note an agent
leaves for a writing's chat is written into a transcript only by the chat
that sends it.
0206 (a note written beneath blocks is stored in the Footnotes field) covers
why a footnote typed on the Mac's page is in the field when the writing is
next opened, and why it can take another number.
0207 (a document saved after its writing was deleted elsewhere brings the
writing back) covers whose save counts, why it is recorded before the bytes
land, and why each device keeps a list of the writings deleted on it.
0208 (a rescued writing's workspace is copied) covers why sources, chats
and decks are copied to the new ID rather than moved, and what stays under
the old one.
0209 (the iPhone's Library is a view beneath Lamp's own bar) covers why the
phone has no system tab bar, and what Back leads to.
0210 (a writing with a bad picture link waits on its device) covers why the
server's row for it is repeated, and when the words will go out as written.
0211 (a deck is refused rather than renamed when its file is taken) covers
why two decks can be given one filename, why neither is moved, and which
files a save, a sync, a restore and a deletion leave alone. It also covers
what becomes of a damaged deck file, and of the version that loses when two
devices changed one deck.
0212 (a deletion goes only to the servers that had the item) covers why a
deletion is set aside at some servers, and why an item can come back once.
0213 (the Mac chat's place is a state with one writer) covers why Lamp draws
the chat's list itself, what following a reply means, and why only one thing
moves the view.
0215 (a server's deletion takes only a file it shared with this device) covers
why a file with a deleted one's name stays and goes up, and why a deleted file
can come back once.
0216 (a deleted writing's folder goes to the Trash after 30 counted days)
covers why it is one move made inside the daily check, why the server's copies
stay, and what keeps a folder here.
0217 (the phone moves its old library without the server) covers why a module
rebuilt on the phone can stay in use, when a file record still stands, and why
sync alone waits for a server that looks empty.
0218 (a picture edition is an ordinary installed module) covers why a
downloaded dictionary's pictures sync, why its text stays when the app brings
newer text, and why nothing records that it was downloaded.
0219 (the phone refuses a change to a kind it hasn't moved) covers why a
person's import, removal or save can be refused, and why the old library isn't
used in its place.
0220 (a Bible Teaching article stands until a better reading replaces it)
covers why an article's conclusion is the starting reading, what an agent must
offer before disputing it, why a remark about one passage stays allowed, and
why the passages, never the article's name, are the reason given. It replaces
0214, which measured a claim and the article alike.
0221 (the Bible Teaching summary finds the articles, and the articles govern)
covers why an agent uses the summary only to find the articles that bear on a
claim, why it cites and weighs the articles, never a summary line, and why it
follows the article and reports the difference where the two differ.
0222 (a shared writing is the phone's file, and opening one makes a copy) covers
why the Mac exports and opens a single writing as the phone's `.lamp` and not as
a module, why the file's ID and dates never touch a writing already here, and why
a link to a file that isn't carried becomes its caption.
0223 (copies of the bundle are merged before the library syncs) covers why a run
that finds iCloud's copies of the bundle writes them together first, why a
phone's run ends there, and when the merge stops and leaves every copy.
0224 (a file's other copies are taken in as downloads) covers why a pass that
settles iCloud's copies of a notes or writing file writes only what the copy at
the path lacks, why the others are thrown away last, and which files still stop
at a version.
