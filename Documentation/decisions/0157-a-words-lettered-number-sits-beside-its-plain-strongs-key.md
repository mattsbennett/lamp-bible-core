# 0157. A word's lettered number sits beside its plain Strong's key

STEPBible letters many Strong's numbers to say which sub-meaning or which person
is meant (`H1254A` "create" against `H1254B` "be fat"; `G2424I`, Joshua son of
Nun). TAHOT and TAGNT words now carry that lettered number as `subKey`, with
their English in the verse as `gloss`, while `strongs` stays the plain number.
Every lexicon, a reader's own included, is keyed by the plain number, so lookup
is unchanged. The letter only says which of the entries or senses that lookup
finds is meant (`LampVerseAnnotation.subKey`). Decided by the owner on
2026-12-05, who also decided that STEPBible's sub-meaning labels are not
carried. Some of them are doctrinal judgements: κύριος is labelled "God" 510
times, including Luke 22:38, where the disciples address Jesus.

## Considered options

- **Lettered numbers in `strongs`**: no lexicon is keyed by them, so every
  lookup of those words would come back empty.
- **Carry the labels**: about 830 distinct labels to review, for words whose
  `gloss` already says how the verse reads them.
- **Bundle TBESH for the Hebrew sub-meanings**: its definitions are Online
  Bible's abridged BDB and need its permission. The file is labelled CC BY 4.0,
  but its own header says so: "Permission should be gained from Online Bible
  before these definitions are applied in any project." Its number columns and
  glosses are STEPBible's own and are not restricted in this way. The lettered
  numbers reach the bundled BDB through Open Scriptures' index instead.
  STEPBible's formatted full BDB (TFBDB), edited by Tyndale House and not
  Online Bible's, would avoid this permission, but TBESH lists it as "not yet
  available".
