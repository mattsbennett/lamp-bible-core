# Lamp

Lamp is a Bible reading and study app for Mac and iPhone, with a shared core:
translations and commentaries to read, the reader's own writing and notes, and
agent chats that work with both. Everything a reader adds syncs through a
folder on their own server.

## Reading

**Translation**:
A Bible text in one language and edition, which the reader reads.
The **Bibles** place names the shelf of editions.
_Avoid_: version, Bible (for one edition)

**Companion**:
A second **Translation** shown with the one being read, beside it or stacked
under it.
_Avoid_: parallel, secondary translation

**Numbering**:
How a **Translation** divides its books into chapters and verses; the
Septuagint's Psalms, for one, are numbered apart from English Bibles.
_Avoid_: versification (in anything a reader sees)
_In code_: versification

**Footnote**:
A translator's note on a verse, marked in the text by a numeral.
_Avoid_: note (alone), translator's note

**Cross-reference**:
A pointer from a verse to other passages, printed by the **Translation** and
marked in the text by its own label, or † where it has none.
_Avoid_: reference, link

**Marker**:
The numeral or label set into a verse's text that opens its **Footnote** or
**Cross-reference**.
_Avoid_: letter, sign

**Poetry line**:
One printed line of a poetic verse, with its indent; a verse can hold several.
_Avoid_: stich, colon

**Heading**:
A title the **Translation** prints between verses; its kind says whether it is
a section, division, superscription, acrostic letter, speaker or note.
_Avoid_: title (alone), caption

**Psalm title**:
A psalm's superscription, kept as its verse 0 where the **Translation** numbers
it as a verse.
_Avoid_: superscription (for this case), heading

**Word gloss**:
A word's English in its verse, given beside the Hebrew or Greek word by an
original-language **Translation**.
_Avoid_: translation (for one word), lexical gloss
_In code_: `gloss`

**Sub-meaning key**:
The lettered Strong's number that says which sub-meaning, or which person of a
name, a word means (`H1254A`, `G2424I`), kept beside the plain number every
**Lexicon** is looked up by.
_Avoid_: dStrong, disambiguated Strong's (in anything a reader sees)
_In code_: `subKey`

**Highlight set**:
A named collection of the reader’s marks and their colour and style themes
for one **Translation**.

**Default set**:
The **Highlight set** Lamp starts for a **Translation** when the reader
first highlights its text without choosing a set.

## Commentary

**Commentary**:
A module of **Commentary notes** on the Bible's text, read beside the **Translation** in
the **Study pane**.
_Avoid_: study notes, notes

**Commentary note**:
One piece of a **Commentary**'s text on a verse or a range of verses, shown in
the **Study pane** under its verse label. Always named in full, never "note"
alone, which could as well be a **Personal note** or a **Footnote**.
_Avoid_: note (alone), unit, entry, comment
_In code_: unit (`LampCommentaryUnit`)

**Front matter**:
A **Commentary**'s introductory sections for a book — introduction, outline,
key themes — read in the **Study pane** in place of the chapter's notes.
_Avoid_: article, introduction (for the whole set)

**Block**:
A figure, table, picture or recording inside a **Commentary note**, a book
section, **Front matter** or an **Article**, drawn as one piece in the text.
_Avoid_: attachment, embed

## Study pane

**Study pane**:
The part of the reader that shows a tool or a **Pinned item**.
Each Mac reader tab has its own pane, as does each reader on the phone.
Commentary, Verse and Notes follow the verse, and Lexicon follows a tapped word.
_Avoid_: inspector, sidebar
_In code_: `LampStudyPane`, shown on the Mac by `StudyInspectorView`

**Verse tool**:
The **Study pane** tool that brings together the **Translation**’s **Footnotes**,
original-language words and **Cross-references** for the verse being read.
_Avoid_: verse details, inspector
_In code_: `LampVerseStudy`

**Pinned item**:
The one item a Mac reader tab or a phone reader keeps in its **Study pane**
as the passage changes. It can be an **Entry** in a **Bible dictionary** or
**Lexicon**, a book section or a **Writing**.
_Avoid_: Beside (except in “Pin Beside Reader”)

**Recent**:
The 12 most recent distinct **Pinned items** on this device, newest first.
All readers on the device share the list.
_Avoid_: reading history, **Continue**

**Away**:
The **Study pane** showing a place other than the reader's own chapter — a
**Commentary note**'s own chapter, or **Front matter** — with a way back.
_Avoid_: detached, unlinked

## Library

**Library**:
Everything installed on one device: the modules, and the reader's own writing,
notes and decks.
_Avoid_: collection, account

**Continue**:
The strip on the Mac’s Today and in the iPhone’s Library with today’s reading,
then the places and items the reader keeps there, then recent items.
_Avoid_: pins, favourites, bookmarks

**Module**:
One installable piece of content — a **Translation**, a **Commentary**, a book,
a **Lexicon** or a **Bible dictionary** — kept as one `.lamp` file.
_Avoid_: package, resource

**Editable module**:
A **Module** of **Personal notes** or of **Writings** that the reader writes in,
kept beside My Notes and My Writing and synced as its own file.
Use “make editable” for the change from an installed **Module**.
_Avoid_: personal module, extra module, collection, notebook
_In code_: `LampEditableModule`, `editable_modules`

**Bundled modules**:
The **Modules** that ship inside the app, installed with no download.
_Avoid_: built-ins, defaults
_In code_: the bundled archive (`LampBundledModules`)

**Offered module**:
A **Module** Lamp lists in **Bibles** as a download until the reader has it,
where it is offered; not one of the **Bundled modules**.
_Avoid_: optional module, store, catalogue
_In code_: `LampOfferedModule`

**Picture edition**:
A bundled **Bible dictionary** with its pictures, which the reader can download
while the bundled copy is the only one here. Installed, it is read in place of
that copy.
_Avoid_: picture pack, add-on, illustrated version
_In code_: `LampPictureEdition`

**Module bundle**:
One `.lampbundle` file holding several **Modules** for sharing together.
_Avoid_: bundle (alone), **Bundled modules**, sync settings bundle
_In code_: `LampModuleBundle`

**Media files**:
The pictures and recordings named by a book, a **Commentary** or an
**Article**, kept beside the **Module**. A shared book or **Commentary** may carry them inside.
_Avoid_: assets, attachments, images (for pictures and recordings together)

## Lexicon

**Lexicon**:
A **Module** of **Entries** for Greek or Hebrew words, looked up by number.
_In code_: `dictionary` (`LampModuleKind.dictionary`) and `LampDictionarySource.Kind.lexicon`

**Entry**:
One word in a **Lexicon** or **Bible dictionary**, found by its key.

**Sense**:
One meaning of an **Entry** as its source prints it, holding its own level's text
and the **Senses** printed under it, marked by a label such as `1.` or `a.`.

**Outline**:
An **Entry**'s **Senses** at every level, in print order; a summary or a popover
reads only its top level.
_Avoid_: tree (in anything a reader sees)

**Article**:
An **Entry**'s text as a book prints it (headings, paragraphs, lists, tables,
figures) rather than **Senses**. Found in **Bible dictionaries** and in some
**Lexicon** **Entries** beside **Senses**.
_Avoid_: page, essay

**Division**:
The printed part of a **Bible dictionary** or **Lexicon** an **Article** is
listed under, such as a letter's page.
_Avoid_: section, chapter

**Bible dictionary**:
A **Module** of **Entries** looked up by their words, usually as **Articles**.
Some have only **Senses**.
_In code_: `LampDictionarySource.Kind.dictionary` excludes **Lexicons**.
`LampModuleKind.dictionary` covers both **Bible dictionaries** and **Lexicons**.
A **Bible dictionary** has key type `headword` (`LampDictionaryKeyType`).

## Writing

**Writing**:
A piece the reader writes in Lamp — a devotional, an exhortation, a study,
a prayer — kept in their **Library**.
_Avoid_: devotional (in anything a reader sees; it is one category)
_In code_: devotional

**Shared writing**:
One **Writing** as a `.lamp` file, with the pictures and recordings its words
show. It isn't a **Module**: opening one adds a new **Writing** to My Writing.
_Avoid_: writing module, exported devotional
_In code_: `LampWritingShareFile`

**Category**:
The kind of a **Writing**, from suggestions or typed by the writer; open, not a
fixed list.
_Avoid_: type, genre

**Workspace**:
A **Writing**'s folder on the Mac beside its text: its **Documents**, its
**Sources**, and what Lamp keeps there for its **Writing chat**.
_Avoid_: project folder, context folder
_In code_: agent workspace (`AgentWorkspaces/Writing/<folder>`)

**In use**:
Of a **Writing**: an editor has it open or is still closing, a **Writing
chat** or a Terminal is running in its **Workspace**, or a save or an import
of its files isn't finished. Its files are left where they are meanwhile.
_Avoid_: busy, locked

**Frozen**:
Of a **Workspace**: its **Writing** is recorded deleted and isn't **In use**, so
sync fetches, sends and counts none of its files.
_Avoid_: archived, retired

**Document**:
A Markdown or text file in a **Workspace** that the writer goes on editing
beside the **Writing**, such as an outline or notes for a leader; it syncs to
the phone.
_Avoid_: companion, attachment

**Signature**:
The first U+FEFF at the start of a **Document** file. It identifies UTF-8.
Any further U+FEFF belongs to the writer's text.

**Download generation**:
The position of a completed change at one local **Document** path while Lamp
is running. A save or removal advances it too, even when earlier words return.

**Protected revision**:
A change in a **Document**'s history that keeps both versions through
compaction. Its kind identifies an incoming change, the writer's answer
to a conflict or typing filed for recovery.

**Source**:
A file kept in a **Workspace** for reference, such as a PDF or a folder of
notes; it is read, not edited, and can be let go to the **Server**.
_Avoid_: context, context file, attachment
_In code_: context (`context/`, `Context/`)

**Personal note**:
A note the reader attaches to a verse, shown in the Notes tool.
_Avoid_: note (alone), annotation
_In code_: personal notes (`personal-notes`)

## Sync

**Server**:
The folder on the reader's own server (a NAS share) that every device syncs
through.
_Avoid_: cloud, backend

**Pass**:
One run of sync on a device: read what changed, then send and fetch.
_Avoid_: sync (for one run), cycle

**Meet**:
What a device does with a **Server** in its first **Pass** to finish there.
From then on a deletion made on that device is the **Server**'s to hear of too.
A file the two couldn't agree on stays apart until they do, or neither has it.
_Avoid_: connect, register

**Set aside**:
Of a deletion: kept on the device while it syncs with a **Server** the deletion
says nothing about, and put back for one it does.
_Avoid_: pending, queued

**Taken in**:
Of an item: stored on the device from a **Server** it hasn't **Met** yet. A
deletion of it goes between the two, as it would once they have met. An
item only kept from a deletion there isn't taken in, and nor are those of an
installed module made editable: deleted before the two have met, one of these
can come back once.
_Avoid_: imported, downloaded

**Fold**:
To bring two **Highlight sets** for the same **Translation** together as
one set, keeping their marks under one identity.
_Avoid_: merge, and “fold” for filename case

**Manifest**:
The list of files that belong to the library on the **Server**, including
the record of which files were deleted.
_Avoid_: index, listing

**Adopt**:
To add an unknown file found on the **Server** to the **Manifest**.
_Avoid_: adopt for making an installed **Module** editable. Say “make editable”.
_In code_: `EditableModuleAdoption`, `adoptsEditableModules`, `adoptsInstalled`,
`.adoptedInstallPending` and `adoptionEndsADisagreement` refer to making a module editable.

**Rescue**:
Keeping a **Personal note** in My Notes or a **Writing** in My Writing
when a deleted **Module**'s last agreed copy never held it in its current form.
A rescued **Writing** has a new ID. Its **Documents** and review marks move
there, and it gets a copy of its **Sources**, **Writing chats** and decks.
_In code_: `recoverNote` and `recoverWriting` name the open editor's separate save.

## Chat

**Chat**:
A conversation with an agent run by a **Provider**, in Lamp.
_Avoid_: session, conversation (for the feature)

**Reader chat**:
A **Chat** about what is being read: it reads the **Library** but edits nothing
in it, though it can start a new **Writing**.
_Avoid_: study chat, reading assistant

**Writing chat**:
A **Chat** working in a **Writing**'s own folder, which can edit it.
_Avoid_: devotional chat, editor chat

**Hand-off note**:
What an agent in one **Chat** leaves for a **Writing chat** when it asks Lamp
to open that **Writing**: a short text the reader sees there, sent with their
next message in it.
_Avoid_: note (alone), handoff, handover, brief

**Provider**:
The agent tool a **Chat** runs: Claude, Codex, OpenCode or Antigravity.
_Avoid_: model, backend, engine

**Turn**:
One message the reader sends and the agent's reply to it, start to finish.
_Avoid_: request, run

**Steer**:
Sending a waiting message into a **Turn** that is still running, without
stopping it; only some **Providers** take one.
_Avoid_: interrupt, inject

**Stop and Send**:
Stopping a running **Turn** and sending a waiting message as the next one.
_Avoid_: interrupt and send, restart

**Full access**:
A **Writing chat** let run without asking for each tool, until it is turned
off, the conversation changes or Lamp quits.
_Avoid_: yolo, unrestricted, bypass

## Decks

**Deck**:
A slide presentation made in Lamp, kept in the reader's **Library**.
_Avoid_: presentation (for the file), slideshow
_In code_: presentation (`LampPresentationDeck`)

**Kept version**:
What a **Deck** said before another version took its place: on the side that
lost, when two devices changed it, or in the library, when it was changed there
while open in Slide Studio, or when a deck file holding another version of it
was opened. It stays in a file beside the deck, on one device, and never syncs.
_Avoid_: backup, conflicted copy

**Studio**:
The editor where a **Deck**'s slides are made and changed.
_Avoid_: designer, editor (alone)
