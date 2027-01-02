# Sync verification

`SyncMerge.lean` is a Lean 4 model of the decisions Lamp's sync makes, with
proofs of the properties those decisions are meant to have. It models the
decisions — not the Swift runtime, the databases, the filesystem or the
network. Each area's boundary is described below and recorded in
`coverage.json`.

## Running it

`swift test` in this repository checks the proofs as part of the core suite
(`SyncModelConformanceTests`). Lean comes from elan, pinned by
`lean-toolchain`:

```sh
brew install elan-init                       # once
elan run leanprover/lean4:v4.34.0 lean Verification/SyncMerge.lean
```

A clean run prints only the conformance tables (lines starting
`CONFORMANCE`) and the system checks (`SYSTEMCHECK`). Anything else — an error, or a warning such as a `sorry` —
fails the suite. On a machine without elan, `LAMP_SKIP_LEAN=1 swift test`
skips the Lean-backed tests by name rather than letting them pass.

## Keeping the model and the code together

Four checks run with the core suite, so the model cannot quietly fall behind
the code it describes:

- **The proofs check.** `theModelChecks` runs Lean on the model and fails on
  any error or warning.
- **The model and Swift answer alike.** The model's last section prints a table
  for each decision that has a Swift counterpart: its inputs and the model's
  answer, 43,814 cases across 170 decisions. `SyncModelConformanceTests` asks the
  shipped Swift decision every one of those questions. A decision changed on one
  side and not the other fails the suite and names the case that differs. So
  does a table with no Swift check, or a check with no table.
- **Every sync source is accounted for.** `coverage.json` names each shared
  sync source (by the patterns it lists), the Lean rules that model it, the
  conformance tables that hold it, and what is deliberately not modelled.
  `SyncVerificationCoverageTests` fails on a new sync source with no entry, an
  entry for a file that is gone, or a rule the model does not define. The Mac
  and iOS repositories are held the same way, by their own patterns
  (`platformPatterns`): wherever they are checked out beside this one, a sync
  file in either app with no entry fails too, so sync logic written into an
  app cannot arrive unaccounted for.
- **Every definition is held to something.** `everyDefinitionIsHeldToSomething`
  fails on a definition in the model that nothing reaches: not a coverage
  entry's rules, a conformance table, a system model, or a counterexample, nor
  anything those use. Code that is removed takes its entry with it, and its
  rules then fail here until they leave the model too. The system models and
  the counterexamples are listed in `coverage.json` under `modelOnly`, each
  with the reason it is there.

`filePassesHold` reads the system checks: each must have made runs, and none
may have failed.

When you change a sync decision, change the model in the same commit, update
its conformance table if it has one, and give any new sync source a
`coverage.json` entry. A decision that lives only in an app cannot be held to
the model from here. Move its pure decision into core, as the deletion rules
(`LampSyncBundleLedgers`) and the pass engine (`LampSyncBundlePass`) were.

## Model notes by area

### The per-file library and settings bundle

Each module is its own file, and a manifest in the settings bundle says which
belong to the library. Per path it keeps two stamps, the latest write and the
latest deletion, each a time and the revision it concerned. Stamps order by
time and then by revision, and the manifest merges by keeping the later of
each, a join (`laterStamp_comm`, `_assoc`, `_idem`; `mergeManifestEntry_comm`,
`_assoc`, `_idem`), so devices agree on membership whatever order they merge
in (`membershipIgnoresMergeOrder`). Equal times are a deletion
(`equalTimeDeletesAFile`). A write recorded over the revision the manifest
holds is stamped after it, so a slow clock cannot make the later write lose
(`successorWriteIsStampedLater`), and any write made after a deletion comes out
a member (`writeAfterDeletionIsMember`). Adoption never undoes a deletion
(`adoptionNeverUndoesADeletion`), and a copy put back by hand after one is
adopted (`aCopyPutBackIsAdopted`). A tombstone is never pruned from a member
(`pruneNeverDropsAMember`), nor from a listed file still waiting to be reaped
(`pruneWaitsForTheReap`). The 180-day lifetime has a cost, proved as a
counterexample: a device offline for longer brings the file back
(`tombstoneLifetimeCost`).

`filePlanAction` is the decision for one path. Nothing is deleted locally
without a tombstone, so absence from a listing never deletes
(`deletingNeedsATombstone`). A file nobody tombstoned is adopted, never dropped
(`anUnknownFileIsAdopted`). That is what lets a pass write its files first and
record them all in one bundle update at the end. A client with no record of a
file never writes over the server's copy, but downloads or merges it
(`noRecordNeverOverwrites`). Records are kept per provider, so a provider
switch costs one comparison by value, not a re-upload. On the folder provider a
member's revision comes from the manifest, so an evicted iCloud file is never
read just to be compared (`aRecordedMemberIsNeverRead`). The bundle's update
retries a refused write, never more than its attempts
(`settingsUpdateIsBounded`).

The bundle is format 4. Readers that accept only formats 1 and 2 refuse it
(`oldReadersRefuseTheBundle`), and anything else at the bundle path is never
read as a bundle (`anArchiveIsNeverReadAsTheBundle`), judged from the unpacked
header alone. A format-3 client finds format 4 newer and stops
(`aFormatThreeClientStopsAtFormatFour`); this one moves a format-3 bundle
before reading it (`formatThreeIsNeverReadAsTheBundle`).

Format 4 renames writing in the per-file layout (`formatFourPath`), the Mac's
writing workspaces with it: only writing moves (`everythingElseStays`), each path keeps its kind
(`theRenameKeepsTheKind`), a module already called `writing` is not carried
(`aModuleCalledWritingIsNotCarried`), so no two paths land on one
(`theRenameIsOneToOne`, through the inverse late arrivals are looked for at,
`formatThreeOfUndoesTheRename`). A moved manifest entry keeps its membership
(`theMoveKeepsMembership`), a moved tombstone deletes whatever copy turns up,
an earlier attempt's among them (`aMovedTombstoneDeletesAnyCopy`), and a copy
put back after a deletion is adopted (`aCopyPutBackIsAdoptedByTheMove`). Once the
bundle has moved, the move never writes over a file it did not write
(`theMoveNeverWritesOverAnotherDevicesFile`), and it replaces a copy of what
the old path no longer holds, its own or one a move cut short left while the
format-3 bundle it read still stands (`theMoveReplacesAStaleCopy`). It reads again
when another device wrote first (`aMoveRefusedIsReadAgain`), leaves a bundle
with iCloud versions to the next update (`aMoveBesideVersionsIsLeftForTheUpdate`),
which writes it whatever its change did (`aFormatThreeCopyIsAlwaysWritten`).

### Claiming a library, and moving an earlier one

Nothing at the bundle path is a new library only when no earlier library's
marker or module file is there either (`onlyAnEmptyLibraryIsNew`). So a new
library's first pass claims the path with an empty bundle before writing any
file. Writing files first, its own files would make the closing update call
the library an earlier one, and it could never finish
(`uploadingFirstLocksAFreshLibraryOut`, `claimingFirstNeverMeetsItsOwnFiles`).
An ordinary pass claims only a new library
(`anOrdinaryPassClaimsOnlyANewLibrary`).

An earlier library is the Mac's if its marks are there, and otherwise the
phone's, whose files are already in the per-file layout (`earlierLibrary`).
The phone's move may claim the phone's library, and nothing claims the Mac's
(`thePhoneNeverClaimsAMacLibrary`). On WebDAV the phone's library has a
settings-only file at the bundle path: one holding nothing but settings is the
phone's, and a module or the Mac's own settings make it the Mac's
(`archiveKeeper`, `anArchiveWithAModuleIsTheMacs`,
`theMacsSettingsMarkItsArchive`). Any entry the phone never writes settles it,
however few entries were read (`anEntryThePhoneNeverWritesSettlesIt`). So a
library-sized file is judged from the paths its first 256 KB reach, found
wherever they stand, since the encoder fixes no order for an entry's fields.

The Mac moves a library it kept by writing the first bundle, carrying only
what lives nowhere else under the per-file layout: every setting and ledger
is carried (`everySettingAndLedgerIsCarried`), only the old layout's
bookkeeping and the copy a retired alias left are dropped
(`onlyBookkeepingIsDropped`), and anything it cannot place stops it. The Mac
publishes the content from its library on its next pass. The move writes over
the old file only at the revision it imported
(`theMigrationWritesOnlyOverTheArchiveItImported`), moves only a library the
Mac kept (`theMigrationMovesOnlyTheMacsLibrary`), and run again writes nothing
(`aMigratedLibraryIsLeftAlone`).

### The pass engine

Both apps run `LampSyncBundlePass`. Each pass takes a subset of twelve steps
in a fixed order (`aPassKeepsTheOrder`).

- The pass claims the bundle first (`aPassStartsByClaimingTheBundle`).
- It applies what the bundle carries before gathering the library.
- It finishes downloads, merges and installation before publishing.
- If any files would go up, it asks once which paths to hold back
  (`aPublishPassesTheGate`).
- Media goes before the modules that name it.
- The pass writes the bundle once, after every upload and local deletion
  (`oneBundleWriteAtMost`). On iCloud, versions of the bundle are merged
  before the pass, in a write of their own.
- It reaps bytes only with the bundle write that records their deletion
  (`aReapComesWithItsBundleWrite`).

The question covers ordinary uploads, kept exports, merges and edits over
a new revision of this client's last upload. Only a path in that question
can go up. A throw stops the pass before the first upload. A held path
counts as changed during the pass and keeps its previous record and offers.

The library side holds back paths erased since the pass read the erase
queue, even if it exported them before the erase. The next pass forgets
their records. An erase after the question can still race the write.
The Mac does not erase during a pass and the phone runs its wipe under
the pass gate.

The `passTrace` table checks the engine's step order for every combination
of work in which merges publish their results. When both sides change an
installed module, the engine fetches and rechecks the live archive before
reconciliation. A winning local pick goes back up conditionally against
the fetched revision, otherwise the library takes the remote copy whole.

### When nothing has changed

A pass over a file nobody has touched since the last does nothing: a member
held unchanged at the revision listed, or a deletion every device has carried
out (`aSettledFileNeedsNothing`, `aSettledDeletionNeedsNothing`). The engine
records a client's own digest of a copy it takes, not the downloaded bytes', so
two devices that encode alike content differently settle rather than trade
it for ever (`recordingTheDownloadedBytesNeverSettles`).

### A tree taken in together

A workspace's files are staged as they arrive and taken in together once
every download is done, and that import can stop partway. A staged file is
recorded as installed only once the tree is in. Then nothing has to record how
far the import got: a file it did not reach is absent here, or still the copy
this device last recorded, and either way the next pass takes it again
(`aPartialTreeImportIsCompletedByTheNextPass`). Recorded when staged, a failed
import would leave the record naming the new revision over the old copy, which
the next pass would read as an edit here and send back over the other
device's (`recordingAStagedInstallSendsTheOldCopyBack`).

### Which highlight set a module ID names

Swift tests cover how the Mac chooses a publication name. Conversion can
record a name in `highlight_sets.module_id`. Sync fills a missing name from
an incoming module or, for an existing set, once from the current source's
records. Neither changes the edit time or ledger. Backfill leaves the file
revision unchanged and sends nothing (`highlightBackfillKeepsTheRecordedCopyAgreed`).
A hand import leaves the column alone.

The source's record wins, followed by server discovery. The pass reserves
safe, unclaimed stored names before minting any others. Both choices compare
names as the filesystem does and skip paths the manifest tombstones.
Otherwise the next pass could resolve an unrelated deletion through the
new source record (`highlightNamesSkipTombstonesOnASecondServer`).

The Mac publishes each highlight set under a module ID, and a pass acting on a
path resolves that ID back to a set. The recorded mapping outlives the sets in
it — a set deleted here keeps its entry, and the phone gives a new set on the
same translation the same ID — so the Mac resolves an ID only through the sets
that exist (`setForModule`, `aModuleIDResolvesToASetThatExists`). Inverting the
whole mapping instead let a deleted set's entry win, by whichever entry came
first (`invertingTheWholeMappingCanNameADeletedSet`).

Two live sets of one translation at the same byte-exact module ID fold.
A stored name can meet a discovered file of that translation if its
recorded and discovered module IDs match the name byte for byte and
no other live set claims the path. A missing set's old mapping alone
does not compete. The reader's default ID wins when only one is a default.
Otherwise the file names the survivor, with UTF-8 order deciding when
neither ID is in the file (`foldSurvivor`, 80 conformance cases). Set ID
spelling twins defer the fold with a warning. An ambiguous path does
not prevent import of a downloaded set. The incoming ledger applies first.
The fold keeps the later set name and conflicting theme by parent second,
the survivor's on a tie (`foldedName`). It joins mark and theme times and
sweeps again. `foldedLedgerCarryingOnly` excludes deletions at or before
the folded-away parent's deletion. For a live source row whose joined
deletion is covered by the survivor's set deletion, `foldedLedger` joins
presence one millisecond past that set deletion. The proofs cover a repeat
merge, a later removal, an absent row and a repeat fold. Swift supplies
the live rows before deduplication and skips the raise at the largest
representable timestamp.

With several servers listed, a deletion heard under one set's name can be of
another library's mark, so it leaves a copy held under the other's. Where both
names have the same recorded save, that copy had already joined the other set,
and the deletion takes it (`foldKeeps`, 256 cases,
`aCopyTheOtherSetTookInGoesWithItsDeletion`). Two missing times are not one
save (`twoMissingTimesProveNothing`): such a copy stays, and may have to be
deleted a second time.

`SetFold` checks two ordinary IDs, one mark each and one path. Either device
published first. For each of 31 orders of zero through four atomic passes,
the other device takes a turn and then the publisher does. Both must hold
the file's one set and both marks, and either device's next pass must
change nothing. Each turn follows the file's ID at install. This check
has no same-name gather, reader default or third device. Swift tests
catch folding only at install or ignoring the server's file at gather.
Neither this check nor `DefaultFold` includes deletions or tests the raise.

### The default set across two paths

After any same-name folds, gather checks the original translation ID, the
phone set's stored publication name and its exact title (`foldsIntoDefault`,
96 cases). A default keeps its name. Its description takes precedence.
Swift checks the actual strings, the local fold table and a changed phone
file, including a removal sent by an older build and a later identical mark.
A folded member with an install record holds its revision without an export.
Deleting the survivor retires the folded IDs unless the returning set
now stands on its own. A later phone save can bring the member back
even after retirement cleared the local fold row. If only the survivor is swept,
the surviving phone file becomes unclaimed. An unambiguous deletion with
no live owner is complete (`pathDeletion`, four cases).

`DefaultFold` in `SetFold` checks two paths, two folding devices with one
reader mark each and a third device that adds a mark to the phone file
without folding. Either folding device already has the first phone mark
plus one unsent phone mark.
There are 121 orders of zero through four turns for each start, followed
by the older device's turn and three rounds for the others. All 242 runs
leave both folding devices with only the default and all five marks.
Neither writes the phone file and another pass on either changes nothing,
including the download count.

### Save times

A tombstone is asked first whether this device and the server ever shared the
copy (`recordIsShared`). If they didn't, the copy is another file under the same
name. It stays whatever its date (`aFileApartIsNeverDeletedHere`) and goes up
past the deletion (`aFileApartGoesUpPastTheDeletion`), over the deleted copy
if the tombstone names it. One that names no copy could be of an older one than
the server has, so the two are compared first
(`aCopyTheDeletionDoesNotNameIsCompared`). A shared copy
is settled by its last save: saved after
the deletion, it survives and goes back up; otherwise it goes
(`aSaveAfterTheDeletionSurvives`). A shared copy with no save time always goes,
since nothing says the edit came after (`anUnreportedSaveLosesToADeletion`).
So each client must report a save time for every copy that holds a person's
own writing — notes, writing, highlights and decks — and each app's coverage
entry for its gather says which kinds it reports. Media has no save time.

The gather and adoption share `installedChoice`. The epoch never counts,
even on a path queued for removal here. On such a path the old copy is
gone, so a hand pick counts even before the pass forgets the records
at every source. Otherwise missing, unreadable or newer records leave
the archive undated, so it replaces no copy the server counts. With readable records a matching
digest at this path on any source does too, even after a source switch.
Failing a match, a record without a digest on the active source cannot
establish a change. Outside a pass, with no active source, any such
record leaves the copy undated. Swift selects the record and clears
old arrival dates on agreed copies once. Both apps run this pass, so the
rule is the same for every kind.

A hand install takes the time of the choice. Downloads and portable restores
take the epoch, which reports no save (`installedModuleSavedAt`). Under a
tombstone a copy agreed with that server goes (`aTombstoneDeletesAnAgreedInstall`) and a
later choice goes back up (`aLaterChoiceSupersedesATombstone`).
Device clocks still decide the order.
A tie or a clock behind the deletion loses. Once a choice wins, the pass
records its upload past the deletion even if the clock has moved back.

For a changed installed module, `prefersLocalInstall` compares the same
save time with a live member’s manifest write. A pick must be strictly
later (`aPickWinsExactlyAfterAMembersWrite`). An undated or agreed copy
cannot win (`anUndatedInstallNeverWins`, `anAgreedInstallNeverWins`).
The upload time counts even when the other device chose its file earlier.
Swift checks that the fetched revision names the write whose date was
compared. If either revision is missing or the server has moved on, the
pass takes the fetched copy.
The per-file system checks model merges by value. These whole-archive
choices are checked separately by the conformance table and Swift passes.

### Deleting a copy here

`LampSyncLocalDeletion.target` decides what deleting a path removes, and both
sides call it: whether a removal here may be recorded as a deletion, and
whether one recorded elsewhere is carried out, so no client records a
tombstone another refuses (`mayRecordRemoval`,
`everyRecordedRemovalIsCarriedOut`). `Notes/notes.lamp` and
`Writing/writing.lamp` are each one file holding every note or every
writing, so they are never deleted as files; their items are deleted through
the ledger (`aCollectionIsNeverDeletedWhole`). Any other notes or writing
module is a module, and so is a highlight set: deleting a set on one device
deletes it on the others. A module removal names the ID its path carries
(`aModuleRemovalNamesItsPathsID`).

A deck's path names a file, and a deck's filename can stand for more than
one ID. So a path deleted elsewhere takes a deck's file only where the deck
ledger names the ID that file states
(`aPathsDeletionNeverTakesADeckTheLedgerLacks`), and no save, download or
deletion touches a file that states another deck's
(`anotherDecksFileIsNeverTouched`). The `deckFileAction` table holds the
store, the install and the deletion to one decision. Reading what a file
states, and the moment between that and the change, are Swift's.

Of a deck this device and the server both changed, the later save wins and
the other version is kept beside it (`deckConflict`). So neither version, nor
any kept before, is dropped (`aDeckConflictDropsNoVersion`), a further pass has
nothing to send or keep (`aSettledDeckStaysSettled`), and a conflict keeps at
most one version and none twice (`aConflictKeepsOneVersionOnce`). That two files
say the same however each is written, and the limit of a thousand, are Swift's.

An editor holds a deck open while a sync puts another version in its file. So a
save says which version the deck was made from, and one the editor never read is
kept beside it first (`deckSave`,
`aSaveDropsNoVersionItsWriterHadNotSeen`), or the save changes nothing
(`aVersionWithNoRoomIsNotSavedOver`). What Lamp works out by itself, a deck's
notes from its writing, gives way instead: it is saved only while the file
still says what was read, which is Swift's.

A server can take a deck and the answer be lost. What was sent is recorded before
it goes, so that copy is never taken for another device's
(`anUnansweredUploadIsNeverMergedOver`), and a deck put back to what was agreed
before it still goes up (`aCopyPutBackGoesUp`). A server that answers a write
without a revision is asked for the deck itself, and only the bytes sent name one
(`aWriteIsNamedOnlyByItsOwnBytes`), so a version another device wrote in between
is not recorded as this one's.

The `deleteTarget` table checks concrete document, source and skill paths,
including parts beginning with marks, against the same abstract kinds.
Swift tests cover the slash scalar, the spelling of stored names, byte
containment and the walk past each parent directory in the folder provider
and backup. The model assumes a path has already been divided into its parts.

The plan agrees with it. A path no library deletes is never tombstoned,
asked to be deleted here, or reaped (`thePlanNeverAsksForARefusedDeletion`).
Under a tombstone some older client recorded, it is planned as a member: a
device holding none takes the server's copy, one the server has lost is sent
back (`aRefusedTombstoneHidesNothing`), changes go up or are merged as their
revisions say, and the next write supersedes the tombstone
(`aRefusedDeletionGoesBackUp`).

A chat, a saved version, the choice of skills and the list of removed sources
are deleted from the server alone (`aWorkspaceRecordIsDeletedFromTheServerAlone`).
A device that holds one keeps it whatever a tombstone says
(`aServerOnlyDeletionTakesNothingHere`). Where the writing is held or in use
there, the caller dates the copy past the tombstone and it goes up again
(`aWorkspaceRecordSentAgainSupersedesItsTombstone`). A copy still on the server
that the device never had is merged or fetched first.

**A tombstone from a fast clock.** A tombstone carries its deleting device's
time. A write that survives one — saved after it, or on a path no library
deletes — is recorded after it, whatever this device's clock says, so it
supersedes the tombstone; recorded at the pass's own time, a write under a
tombstone dated ahead would leave it in place, and a surviving copy would go
up again on every pass until the clocks met
(`aWriteSupersedesATombstoneFromAFastClock`).

### Writes and revisions

WebDAV sends an atomic HTTP precondition on each conditional write;
`staleConditionalWriteRejected`, `createOnlyWriteCannotOverwrite` and
`observedRemoteDeletionCannotRecreate` model the server-side revision rule. The
shared adapter, `LampWebDAVStorage`, validates one complete strong entity-tag
before using it as an `If-Match` condition. RFC 9110 allows a comma inside the
quoted tag but not an embedded quote that could turn the header into a list
(`combinedETagsCannotAuthorizeWrite`, `commaInsideStrongETagIsValid`,
`weakETagCannotAuthorizeWrite`). The existence check treats only HTTP 404 as
missing, falls back to GET for a server that rejects HEAD with 405, and
propagates other errors (`forbiddenWebDAVHeadIsNotAbsence`,
`unsupportedHeadFallsBackToGET`). `LampSyncRemoteDirectories` prepares parent
paths in root-to-leaf order. After a 409 from MKCOL, the adapter takes any
successful PROPFIND of a collection as proof that it exists, since some servers
answer 200, and treats a failed PROPFIND as an error (`collectionConfirmed`,
`plainSuccessListingAlsoConfirmsTheCollection`); a path that is not a
collection keeps the conflict (`nonCollectionCannotSatisfyMKCOLConflict`).

**Did a refused write land?** `landing` claims "not written" only while the
server still satisfies the write's condition, and "written" only for a write
that asserted nothing (`landingIsSound`). Everything else is undecidable, and
is settled by comparing bytes (`settleByBytes`). `writeAndConfirm` names a
revision only from a read returning this write's bytes, asking twice
(`settlingServerConfirmsOnTheSecondRead`, `anotherDevicesBytesNeverConfirm`,
`aThirdReadIsNeverMade`). The read-back is streamed to disk and compared by
SHA-256 digest, so a library-sized body is never held twice; equal digests
standing for equal bytes is the assumption `contentRevision` already makes.
This compares this client's own upload with the server's copy of it. Imports
compare values, never bytes, since two clients encode one value differently.

**A write the server took but has not shown back.** A server can take a write
and still answer the next reads with what it held before, as the user's
Synology does after a PUT that names no revision. `writeOutcome` keeps "taken
but not yet shown back" apart from "refused": a write the server took is never
a refusal (`anAcceptedWriteIsNeverRefused`), and only a read-back of the bytes
sent names its revision (`aWriteIsNamedOnlyByItsOwnBytes`). So the bundle's
update, the claim and the move wait for the server instead of retrying into a
refusal of their own write.

`namesSameRevision` treats quoted, bare and weak spellings of one tag as one
revision, and absent and present as different
(`spellingsOfOneTagNameOneRevision`, `namesSameRevision_symm`). Content
revisions share `LampSyncContentRevision.digest`; SHA-256 collision resistance
is assumed rather than proved.

### The folder provider

On the folder provider, `directoryWrite` and `directoryDelete` decide a
conditional write or delete inside the coordinated block, and a write goes
ahead exactly when the coordinated check allowed it
(`directoryWriteIsTheCoordinatedCheck`). Unresolved iCloud versions stop a
file (`unresolvedVersionsStopTheFile`), bytes merged from a version that has
gone are never written (`aWithdrawnVersionIsNeverWritten`), versions resolved
with nothing written ask what the write would have
(`aResolveAsksWhatAWriteAsks`), and a reap never removes a copy other
than the one named (`aDeleteNeverRemovesAnotherCopy`). The settings bundle's
versions are merged in a write of their own. The store accepts format 4 and
moves format 3 before merging (`anArchiveVersionIsNeverMerged`). Versions
require a merge (`aVersionIsMergedOrStops`). The write resolves every
merged version even when the bundle is unchanged
(`mergedVersionsAreAlwaysResolved`). With decks off, the merge still joins
each new or later deck deletion from the versions (`deckDeletionAdvances`).
If none advances the ledger, Swift keeps its exact bytes or leaves it absent.

Core leaves each app to merge its own settings. The parts core joins come
out the same whichever copy iCloud kept as current, and fold in any order
(`versionMergeIgnoresWhichCopyIsCurrent`, `versionsFoldInAnyOrder`). That
needs no base, which matters: a device that lost a write has recorded its own
write as its base. So the shared preferences carry a time per field, raised
past the field it replaced, and the later edit survives the join either way
(`aLaterEditSurvivesEitherWay`, `aSetFieldBeatsWhatItReplaced`).

The library is synced only from one bundle (`thePassRunsOnlyFromOneBundle`). A
run that finds versions first merges them in a write of their own, and one that
meets a version later ends (`copiesStep`, `aMergeComesOnlyBeforeThePass`). After
merging, the Mac goes on to the pass and a client's run ends.

A version stays, and the run stops with no bundle written, where merging it
would lose something (`copyMerge`, `aMergedCopyLosesNothing`): a ledger of its own
that the merged copy doesn't hold as it is, where either can't be read; a name
the two spell in different bytes that are equal as text; or, on the Mac, a phone's
settings that differ. A path that both record the same deletion of, equal in all
four stamps, doesn't count, because the join leaves the current copy's entry as it
was (`respellingStops`, `theSameDeletionRespelledChangesNothing`). The model takes
these as given. That Swift finds them in the bundles is held by tests.

A client prepares from the current copy with its versions merged
(`foldVersions`), so the update finds its preparation standing unless the
copies changed meanwhile (`preparationStands`, `aPreparationFromTheFoldStands`).
Prepared from the current copy alone, it would never finish beside a version
that adds something (`theCurrentCopyAloneNeverStands`).

The model covers these decisions. It doesn't prove that the Swift runs beside
versions converge, and doesn't cover what both merges leave out: shared
preferences where a client part joins them, and deck deletions with decks off.

iCloud offers no server-side precondition, so a later device upload can
supersede a locally checked write (`stableICloudReadDoesNotProtectLaterWrite`).
Every iCloud write goes through `LampSyncDirectoryStore`'s coordinated check;
the phone's reads stop on a conflict the OS reports
(`reportedICloudVersionConflictStopsRead`).

A pass settles the other copies of a notes or writing file. It takes each in as a
download, the copy at the path last, and writes only what that one lacks
(`settleStep`, `aSettleThatLacksNothingWritesNothing`). A version it throws away
was taken in whole, or has the same bytes as the copy at the path, or is the
deleted copy and not the one named as the member (`nothingIsResolvedUnlessTakenIn`).
The deleted copy at the path is written over (`theDeletedCopyIsNeverTheAnswer`).
Another file is a copy by its bytes alone (`besideMayBeTheNamed`,
`otherBytesAreNeverTheNamed`). The result takes the place of the copy the manifest
names where this device read that now or had it before, however fast the clock that
named it (`aSettledFileTakesTheNameItKnows`), and otherwise competes with it as any
write does (`aNameNotKnownIsNotTaken`). The library holds all that copy had, and the
result all the library holds (`theNamePassesToACopyWithAllItHad`). A
copy counts as had if this device sent it, wrote over it or took it in to settle the
file (`notedOfAWrite`, `onlyWhatWasNotedWasHad`). One written over does because naming
that write would have taken its name (`aSettleOverAnOwnWriteNamesBothAtOnce`).

The versions go last, once the bundle names the result. A pass stopped after its
send can leave the copy named nowhere. Then any one device that had it, as the one
that wrote it did, settles the file alone however many passes stopped so
(`aStoppedSettleIsNeverStranded`, `aDeviceThatHadTheNamedCopySettlesAlone`), and the
others fetch the result (`theOthersThenFollow`). No other device can
(`aNameThatIsNowhereWaitsForADeviceThatHadIt`). Resolved with the send, the versions
would be gone and nothing left to settle (`resolvingWithTheSendStrandsTheName`).

That a copy went in whole is what the library answers, and tests hold it. Words in
two copies saved in the same second count as taken in once they are set aside for
the person.

### Editable modules

For one notes or writing module, the later record edit wins (`aLaterRenameWins`).
A local edit of the description, author or version advances the same stamp
as a rename. The join takes all four fields together.
An older writer drops `module_meta.renamed_at` when it rewrites the file.
That undated record loses to any timed one (`aRecordWithNoTimeNeverRenames`).
A device with no dated copy cannot recover the lost time. Equal times,
including two absent times, take the greater record by UTF-8 bytes, comparing
name, description, author and version in order, absent before present.
The model represents this order by a rank. Creation time stays local.

The join is independent of arrival order and repetition (`joinRecord_comm`,
`joinRecord_assoc`, `joinRecord_idem`). A rename here advances past the held
time even with a slow clock (`aRenameHoldsWhereItWasMade`). The tables
`moduleRecord` and `moduleRecordStamp` check both decisions. The items
themselves follow the personal import and deletion rules below.

An arriving notes or writing file goes by the ID the library holds, never
by the file's flag (`anEditableModuleIsNeverMadeReadOnly`). A held editable
module merges its items independently of the collections. Other modules
install whole. The `moduleFileReadOnly` and `arrivalRoute` tables check the
flag and the route separately.

After applying the ledgers and before gathering, a client can ask to make
installed modules editable. A file that arrives later waits for the next
pass. The default leaves it installed (`aClientThatDoesNotAdoptInstallsEveryModule`).
The `adoptsInstalled` table checks all 16 combinations of the client choice,
a read-only flag, repeated verses and a refused ID.
A read-only file stays installed (`aReadOnlyFileIsNeverAdopted`). For a
qualifying file, arrival followed by conversion leaves both libraries
editable from any starting holding (`adoptionEndsADisagreement`). Without
conversion, an editable and an installed copy stay that way
(`aDisagreementWithoutAdoptionIsStable`). Swift tests cover the transaction
and retry. The library commits the record and items before removing the
install. The `adoptedItem` table checks what survives.
For items free to import, a first adoption of a dated choice records each
present at the later of the pick and the item's stored second. The
ledger raises that time past any deletion already received, even one
made elsewhere after the pick. This presence travels with the module
and counts toward its save time. An undated install or a retry with
a held editable record applies the ledger and records no presence. A client
converting its own collections, editable modules and highlights still
keeps every item and records presence only where the ledger would
otherwise remove it.

A writing's ledger key is its ID wherever it is held. The bounded
`ModuleLife` world has one place per key. In Swift, conversion skips a
writing or note held elsewhere, leaves its ledger entry alone and records
the omission locally with the module. The list shows the current holder
while it still holds the item and the converted module exists without it.
Deleting the held writing after conversion leaves the deletion in force for
both dated and undated installs (`deletingTheHolderDoesNotRetryAdoption`).
Two devices can settle with the writing in different places
(`aSkippedWritingSurvivesOnTheOtherHolder`).
When My Notes shows a row stored under another ID, a save lands at the
verse's own key, dated after that row, and removes it. A blank save
removes every such row on the verse and dates its deletion of the verse's
key after them. Neither records anything in the ledger under such a row's
ID (`renamingAHeldNoteAfterAdoptionReleasesTheModulesKey`).
The public save refuses a My Notes ID that isn't the verse's own key,
so only a test can plant one.

A device holding a later record cannot agree its own export with an
older writer's undated file (`aRecordTheFileLacksGoesBackUp`).
Two libraries holding different timed records therefore meet at the join
(`joinRecord_comm`). The `moduleExportAgreed` table checks when the pass
may record its own export as agreed with the module record.

For the rows of a module, collection or highlight set, `fileAnswers`
counts a copy taken, a matching version or a conflict set aside for the
reader. A row the ledger deletes answers for nothing, so a later save of that item
here goes out, on any download. Only keys held in the resulting export need answers.
The theorems
cover the pure agreement decision in `exportAnswersTheFile`. Keeping a
different local version prevents agreement (`aKeptRowGoesBackUp`). A stable
merge can agree after taking the incoming copy or setting it aside
(`aMergeThatTookEverythingAgrees`, `aSetAsideCopyWaits`).

The engine compares the offers for those rows with this source's file
record (`offersSomethingNew`). A known mark for every key lets it record
the local export without sending (`anOfferIsNeverRepeated`). A new key or
changed mark earns a send (`aNewMarkIsOffered`). Swift builds the marks
and keeps them across installs. A winning module record bypasses the bound.

Swift tests check that a stable merge sends a newly offered row or a later
module record back in the same pass (`aRestoredItemGoesBackUpOnDownload`,
`aDroppedRenameTimeGoesBackUp`). The send requires the revision read by
the download (`aLaterNoteAndAnIncomingVerseGoUpTogether`). A competing
write after that read prevents the send, and a refusal leaves the
downloaded digest for the next pass (`aRefusedRepairKeepsTheDownloadAndRetries`).

A local deletion records each item in the ledger and queues the module
path after commit, dated at least one millisecond past the record time.
Creating the module again cancels the queue entry, for every server.

A removal is for the servers that took this device's copy or gave it one,
which are those whose file records name the path. They are written down with
the removal, because the records forget a removed file at every source as the
first server hears of it, and can be lost. The first pass to see it adds any its
own records name, before it sends or fetches anything: an upload under way at
the time is recorded only as its pass ends. Nothing is added later, so a file
the next server sends to that path isn't removed there. `queuedRemoval` says
what a pass then does. It acts where its server is named. Named only elsewhere
it waits (`aRemovalNamedElsewhereAsksNothingHere`), and an unpublished export
of a module still gone is left out. Named nowhere it is dropped
(`aRemovalForNoServerIsDropped`), and the file can come back once.

A server is an address and an account there, and two accounts can share one
address and so its file records. Those are of the account whose pass last
finished there (`aFinishedPassMakesThemItsOwn`). From the start of a pass for
another until one finishes they name nothing (`noPassRunsOnAnothersRecords`, `aStoppedPassLeavesThemNobodys`),
and after it all but the files that pass neither exchanged nor found as its
manifest has them. A removal for one account is never carried out for another
(`aRemovalNeverActsForAnotherAccount`). Where a name or a pass has no account it
is, unless this device has been two there (`removalNamesServer`).

On each bundle update attempt Swift checks the original queued time again.
A cancelled removal neither tombstones the path nor reaps its bytes.
The check and the server write are separate operations.
For a module, a writing document or a writing's marks still absent here,
`queuedDeletionStamp` advances the deletion past a manifest write of the
recorded revision unless the listing shows a different copy. This covers
an upload that finished after the deletion (`aModuleDeletedInFlightIsReaped`),
and marks that a rescue moved in the pass that first sent them
(`marksMovedInFlightAreReaped`).

A device applying that deletion first applies the ledger.
The module survives if its record time or the latest ledger presence of
an item it still holds is later than the deletion. Swift tests check the
join by item kind and key.

The `moduleRemoval` table checks the final decision. An absent module needs
no removal. A direct call without a gather can remove a held module. During
a pass an edit after gathering defers removal (`aModuleEditedDuringThePassIsKept`).
Swift checks the database generation, revision row ID and change count in
the deleting write. Only that module counts, so an unrelated merge of the
same kind cannot defer it. File cleanup follows commit.

When a device makes an installed copy editable or moves its own module
into the library, `arrivalAgreed` checks for a source that recorded those
bytes at the byte-exact path. Unreadable records and a removal queued
here rule out agreement. By default, `makeInstalledModulesEditable(kinds:)`
uses the library's own on-disk sync records to build agreed item lists.
Clients supplying records must exclude planning seeds.
Swift rechecks the file identity after reading. If the module held
no item before the merge, the same write lists the keys it took at the
file's own save seconds. A retry into a populated module leaves the list
alone. A plain import establishes no list.

This lets untouched items go even when an older writer encoded the file
differently or the device skipped a key. A later edit changes its save
second and is rescued. An edit before the move can leave the whole file
unmatched, so every surviving authored item is rescued.

For each surviving note or writing, `removalFate` decides what to rescue
before the module goes. Empty writings go with the module. A pending
conflict keeps this device's copy even when the export matches a recorded
digest. For other rows a matching digest suffices. Without one, only a key
listed at its current save second goes with the module. A missing list then
rescues every authored row. In `ModuleLife`, `noUnsyncedRowIsLost` checks
that every row discarded on remote removal has appeared in a server file
under that key at that second. Rows that go with the module, and rescued rows, leave the ledger alone.
Recording presence under the old key would bring the module back on a third holder
(`keepingTheKeyBringsTheModuleBack`). Swift tests cover the `rescued_items`
links, saving an open editor's draft into the rescued copy and handling a
picture that could not be copied. A note recovery without a usable link
records the My Notes note as it was before the append and the saved second
in the same write. A repeat for that module and verse replaces only its
earlier draft while the second is unchanged. A client that names the version
its draft held replaces only that version's rescue or recovery, told by what
the note says. Otherwise it appends and records a fresh link.

### Records, conflicts and deletions

`LampSyncMerge` holds the record decision and the fixed millisecond file
order. Newer record revisions win, equal revisions with different content
report a conflict, and file merge is commutative, idempotent and associative.
Portable note and writing import compares payloads before treating an
equal-time import as an unchanged duplicate, with JSON columns compared by
meaning (`sameColumn`, an equivalence; text that is not JSON never matches JSON
or an absence: `sameColumn_trans`, `textIsNeverTheSameAsJSONOrNothing`). A
disagreement that remains is set aside on a sync run: this device's copy stays,
the other is stashed for the person to choose, and the import carries on
(`portableImportOutcome`, `syncImportNeverStops`). An import someone asked for
still stops with an error (`requestedImportStopsOnDisagreement`). Choosing a
version later saves it past both copies, by the save stamp over the later of
their seconds, so the device that chose prefers it, and so does the other
(`resolvedChoiceWinsWhereItWasMade`, `resolvedChoiceWinsOnTheOtherDevice`).
Neither raises the same disagreement again.

**Disagreements set aside.** When another device chooses this device's
copy, the two copies here still disagree. A sync import taking a later
save clears the set-aside copy if the arrival matches the live copy by
the merge comparison and the live and set-aside seconds still agree
(`staleSetAside`, `aChoiceForThisCopyElsewhereClearsTheSetAside`).
Reading back the same upload leaves the choice open (`anUnansweredTieWaits`).
So does a save here since the tie (`anEditHereKeepsTheSetAside`) or a
different arrival (`aDifferentLaterCopyKeepsTheSetAside`). Swift checks
the import path and the stored payload. A portable backup restore is
imported as sync, so it can clear a pair too; other hand imports leave
the pair alone. The sweep still removes unreadable copies, missing rows and pairs
whose contents now agree.

Until the phone has converted a kind, an unresolved conflict stays in its
module database across restarts, and the app doesn't offer it. No pass runs
before then. Conversion moves each conflict into the library with its item, or
saves it in Files if the item can't move. A module whose last conflict was
settled in the module database is marked for publication
(`locallyKeptRowRequiresPublication`). The mark doesn't stop conversion, and
core's first pass compares the module itself. An unconverted kind takes no
module by hand, and highlights, notes and writing take no save.

**Deletion ledgers.** Personal content, decks and workspace files keep one
ledger shape: per item, the latest save and the latest deletion, merged by
keeping the later of each. `later` and `mergeTombstone` are commutative,
associative and idempotent, so two devices reach one verdict whatever order
they exchange ledgers in (`exchangedLedgersAgree`). A deletion no earlier than
the last save deletes, and an equal time favours the deletion
(`equalTimeFavoursDeletion`). An edit or save after a deletion survives it
(`editAfterDeletionSurvives`, `saveAfterDeletionSurvives`). A workspace
document's deletion is stamped with the version this Mac last had, so an edit
made elsewhere after that survives (`documentDeletionSparesALaterEdit`). The
deck pull keeps the greatest undeleted copy in the shared file order and never
keeps a deleted deck (`deckPullNeverKeepsADeletedDeck`), whatever order copies
arrive in (`deckPullIgnoresArrivalOrder`). The ledgers travel in the settings
bundle and are joined, never replaced (`LampSyncBundleLedgers`).

An inventory dates a returned source past any deletion it knows
(`sourceAttachment`). On the first listing only a removal here proves a
return. A listing replaces the source baselines with what it found, so a context
folder that could not be listed in part dates its unchanged sources as
returns once it can be (a recorded limit).
Downloads leave the portable time alone. A second removal covers
the attachment in the ledger and the manifest queue (`sourceDeletionTime`).

On a manifest removal the owner checks that the gathered bytes are still
there and the inventory still lists the same attachment (`sourceRemoval`).
Both its portable stamp and its local arrival must match the gather, even
if an import has put identical bytes back in the inventory. Only confirmed
absence settles a missing file. A failed read counts as changed. An
unreadable ledger cannot disprove the inventory and stays untouched.

A tombstone on a source of a writing that was once deleted can come from a
device clearing up after the deletion, and not from a person who removed the
source. A device holding the writing takes the source only where the folder's
list of removed files names it (`aSourceAPersonRemovedIsTaken`,
`aSourceNobodyRemovedIsNeverTaken`). Where the list here is behind the
server's the source waits a pass (`sourceUnderTombstone`). Otherwise it goes up
again, dated as one attached again (`aSourceSentAgainOutlivesItsTombstone`).

The list goes to every server its device uses, so in a sync it removes nothing
alone (`aListAloneRemovesNoSource`). A person's removal is one that the server's
own tombstone is of too, with a date the list reaches (`removalIsNamed`,
`aRemovalMadeByHandIsNamed`, `clearingUpIsNotNamed`), and a source attached
since is another one (`aSourceAttachedSinceIsNotNamed`). A device that carried
out a removal heard at one server doesn't fetch the source from another that
still has it (`aSourceTakenElsewhereStaysAway`). One that never had it does
(`aSourceNeverHadIsFetched`). A source the server's copy of which was written
after the removal is another one, and is dated by that write as it is fetched
(`aSourceWrittenSinceItsRemovalIsAnotherOne`).

A tombstone that comes without the list reads as one made in clearing up. So the
device that removed the source holds its tombstone back until its list is up
(`waitsForItsList`): for one pass where both sides changed the list, for a day
where the server won't take it (`aRefusedListHoldsNoRemovalForGood`), and for as
long as the list itself waits for a copy the manifest names
(`aRemovalWaitsForAHeldList`).

A folder that iCloud fills can have the bundle before a file it names. A device
that never had the named copy doesn't send its own over the older one
(`namedCopyWait`, `aLateCopyIsWaitedFor`), and never waits twice for the same
one (`aWaitOverIsOverForGood`). A wait ends by the device's own clock, whatever
other devices do, so two that wait for each other both go on
(`aCopyThatNeverComesHoldsNothingForGood`). It doesn't end at the first pass to
find it overdue (`anOverdueCopyIsLookedForOnceMore`), and that pass's time is
noted once (`aNoteNeverMoves`).

That a wait ends is proved for one name that stays in the manifest, a device
that keeps its record of the wait, and two later passes with something to send:
one with the day gone, and one after the grace. Lean decides that a pass owes
another (`owesAnotherPass`), from what the pass lists. That each thing left is
listed is Swift's, and tests hold it, as they do that reading another copy than
the one named leaves no trace after the first time. When the next is made is
each app's, and can be long after the grace is over, since the wait between
passes grows. A pass that stops hands back its records too, and the library
saves them where the disk takes them: a test of the engine holds the first for
a wait that has begun, in memory, and none saves them after such a pass and
reads them again. The model starts from the manifest a pass opened with. It
says nothing of one that comes before that pass updates the bundle, of a
library also reached through a server, whose revisions are no digests, or of
two spellings of one path.

The workspace of a writing recorded deleted, with nobody using it, is frozen:
a pass leaves its files as they are, on this device and the server, and only
reaps a file under a tombstone of which it has no copy
(`aFrozenFolderIsOnlyReaped`). A source the person removed on this device
still goes from the server, and brings nothing down
(`aRemovalLeavesAFrozenFolder`). In a folder that has no row here for any other
reason a tombstone takes no file (`aTombstoneTakesNoFileWithoutARow`), but for a
source a person removed (`aSourceAPersonRemovedGoesWithoutARow`).

A writing or a note saved or deleted on a device is dated by one stamp in milliseconds:
stored as its second, recorded in the ledger as itself. A save is stamped in a
later second than the stored copy it replaces and the deletion it follows,
past that second's first millisecond (`saveStamp`), so a device's successive saves never tie in `decide`
(`successiveSavesNeverTie`), and the ledger compares the save exactly and keeps
it (`aStampedSaveIsKept`). A deletion is stamped after the save it removes:
after its recorded presence, and after the end of its stored second unless the
ledger recorded that save exactly (`deletionStamp`). So it deletes that copy
whichever way the ledger reads it (`aStampedDeletionDeletesTheCopy`), an edit
made after it on a device still holding the copy survives it, whether or not
the ledger recorded the save exactly (`anEditElsewhereAfterADeletionSurvives`,
`anEditElsewhereAfterAFallbackDeletionSurvives`), and a deletion stamped by the clock
alone, as an older app makes it, still deletes a stamped save
(`aDeletionAsBeforeStillDeletesAStampedSave`).

**The servers a deletion belongs to.** A ledger says when an item went, not
which servers knew it, and two libraries that never met can hold different
items under one ID. `LampSyncServersMet` lists the servers this device has met,
numbered in order. A deletion belongs to those met before this device's copy
went (`belongsToServer`): to none that was never met
(`aServerNeverMetOwnsNoDeletion`) or met later
(`aServerMetLaterOwnsNoEarlierDeletion`), and meeting another takes none from
those met already (`meetingAnotherTakesNoDeletionAway`). A collection the first
pass at a server couldn't agree on is apart there (`collectionNumber`): none of
its deletions are the server's until the two agree, or neither has it any more
(`aCollectionApartOwesTheServerNothing`), and it holds up no other
(`aCollectionApartHoldsUpNoOther`). Where nothing says which collection an item
was in, its deletion waits for every one of its kind that is apart, and then
goes by the latest of their numbers (`unknownCollectionNumber`), so it reaches
no server it wouldn't by its real one
(`aDeletionOfAnUnknownCollectionBelongsInEveryOne`).

A deletion is this device's own and made since the last number was given,
unless a mark beside it says otherwise. Before another is given, every deletion
without one is marked with the highest so far (`markWhenNumbered`), which it
keeps (`numberingAgainChangesNoMark`) and which puts it out of the next one's
reach (`theNextNumberOwnsNoDeletionBeforeIt`). A mark counts only for the
deletion it was put on (`aMarkOnAnEarlierDeletionDoesNotCount`). A device with
one server and nothing apart there writes none.

A pass first turns the ledger to its server (`turnedDeletion`). This device's
own deletions that aren't the server's go aside, and none is ever forgotten
(`noDeletionOfThisDevicesOwnIsEverForgotten`), so all it is sent is its own
(`whatIsSentToAServerIsItsOwn`). What was only heard from the server left goes
aside as that server's. At the one server a device always uses, nothing moves
(`turningToTheOnlyServerMovesNothing`).

Until a server has a number for a collection, `LampSyncTakenIn` writes down
which of its items came from there, and that decides both ways. A deletion
heard from the server doesn't take an item that didn't come from it
(`arrivedDeletionKeeps`, `aServerMayDeleteWhatCameFromIt`), and one made here is
sent to it only of an item that did (`ownDeletionBelongs`). An item kept that way
is written down apart, so that it is kept once, and still isn't the server's. The
second is asked
only of a deletion with no mark (`aMarkedDeletionIsJudgedByNumbersAlone`) that
is still in the ledger. One set aside waits for the server to be met, and is
marked then whatever has come from there since. Once the server has a number,
only numbers are asked (`aServerWithANumberIsJudgedByItAlone`,
`aServerThatHasTheCopyMayDeleteIt`).

A second system model, `Servers`, has two servers that hold different items
under one ID, a device at each, and one that travels between them. Every run up
to its bound is checked, with passes among them that stop before the files are
exchanged or are cut off right after. Whatever either library held when the two
first met is held by everyone in the end (`firstMeetingLosesNothing`), short of
what came from a server and was deleted, and of what was kept from one deletion
there and had another reach it before the server was met. A
deletion reaches everyone where each server is met and holds the item, or the
traveller took it in from there (`aDeletionGoesEverywhere`), as a new device
does at its only server (`whatCameFromAServerGoesWithIt`). An item the
traveller made and deleted itself takes nothing of a server's
(`whatNeverCameFromAServerLeavesItsItem`). With neither server met, one of the
traveller's own can come back once and no more
(`aDeletionIsUndoneOnceAtMost`). A device that visits one server
publishes what it did before there was a turn (`oneServerIsAsItWas`).

### Shared preferences

The shared preference ledger's per-field choice is modelled
(`choosePreference`) and tested in Swift. A field both devices changed
differently is set aside rather than stopping the sync: the server keeps its
value, so the other device's edit survives; this device keeps what its user
set; and the baseline keeps what the two last agreed, so the dispute shows
again until they hold one value (`preferenceMerge`,
`disputedPreferenceKeepsTheServersValue`, `disputePersistsWhileTheValuesDiffer`).
A client with no baseline meets the server: the server's value stands, and a
value only this client holds is contributed (`firstMeetingKeepsTheServersValue`,
`firstMeetingContributesALocalOnlyValue`). The Mac reads only explicitly stored
settings from the app's persistent domain, so registered UI defaults do not
become local edits (`registeredDefaultWithoutStoredPreferenceIsNotAnEdit`).
Both apps use `LampSyncPreferenceState` to validate, encode and keep a base per
sync source (`failedPreferencePublishKeepsEveryBase`,
`publishedPreferenceUpdatesItsSource`, `publishedPreferenceKeepsAnotherSource`).

The phone merges its settings database with `LampSyncSettingsPlanner`, against
a locally stored baseline. `mergeMembership` proves the per-ID add and delete
rule for completed readings; `chooseWholeValue` proves that different
concurrent edits to a settings row are a conflict. A reading both sides kept
takes the later completion time, and tied times with different row data are a
conflict (`chooseReading`). With no baseline, each setting is first merged against its installed
value, and one changed on both sides goes to the later row, the remote's on a
tie. `chooseWithoutBase` models the timestamp choice left for when the
installed values can't be read, which refuses an equal-time disagreement.
Reading rows without a baseline are merged rather than refused: every row
either side holds is kept, and a row both hold takes the newer copy, the
remote's on a tie (`baselessReading`, `baselessMergeKeepsEveryRow`). A row only
one side holds may be an addition here or a deletion there, so a deletion this
device never saw comes back once (`baselessMergeRevivesAnUnseenDeletion`);
from the next merge on there is a baseline. The uploaded database omits
device-local provider configuration, and carries the library's own values for
where a plan's readings open, which each device chooses for itself.

The Mac writes the settings a pass brings down through a journal kept with the
library: staged, applied to UserDefaults, cleared, and replayed at startup and
before each sync after a crash. Staging refuses when the live settings moved
after the plan was made, so a preference changed during a pass is never
reverted by a plan made before it (`aSettingChangedDuringThePassIsNeverReverted`).
A distinct settings edit after staging blocks the replay and leaves the
journal for repair (`pendingMacSettingsReplayCompletesPull`,
`distinctMacSettingsEditBlocksReplay`);
when a crash leaves some keys written and others not, the check is per key
(`mixedMacSettingsReplayToWholePlan`, `unrelatedMacSettingBlocksWholeReplay`).
The runtime guarantee depends on the property-list write, the UserDefaults
flush and the journal's removal surviving interruption in that order.

### Module files and import

When a JSON module and its .lamp successor coexist, `LampSyncModuleFiles`
selects one current representation, preferring .lamp even if JSON was
installed. Superseded files are removed before ranking, so a stale .lamp cannot
hide a later JSON edit (`supersededCanonicalCannotHideActiveLegacy`).
`preferredCandidateIndices` picks one active occurrence per identity and keeps
its payload paired with the chosen listing
(`duplicateSupersededPathChoosesActiveOccurrence`). `LampSyncModuleFolder.list`
keeps a missing folder apart from a failed listing and filters to supported
files (`moduleFolderListing`). Matching hashes on different filenames cannot
skip an import (`changedModulePathRequiresImport`). `needsImport` downloads
whenever the remote revision is missing, even if the stored one is missing
too (`missingRemoteRevisionRequiresImport`). Revisions compare as tokens, so a
quoted listing tag matches the bare revision recorded after this device's own
upload (`quotedListingOfOwnUploadMaySkip`). A weak tag cannot skip an import
if the caller drops it first (`weakListingCannotSkipThroughTheAdapter`,
`needsImportByToken`). Neither app calls `needsImport`. The file plan decides
what a pass fetches.

A store reads a file's body and its revision together: WebDAV returns bytes
and ETag from one GET, and the folder store derives a digest from its
coordinated read. The listing revision only decides whether to fetch
(`changedModuleBetweenListAndGetUsesGetRevision`,
`iCloudModuleRevisionDescribesReadBody`).

`LampPortableModuleInspector.inspectRemote` checks a downloaded body and its
kind before local replacement. Canonical .lamp files need an embedded identity,
except older compact highlight files whose `highlight_meta.id` names the set
rather than the module; older .db and .db.zlib files without one use their
filenames (`canonicalModuleRequiresEmbeddedIdentity`,
`legacyModuleWithoutIdentityCanUseFilename`,
`damagedOrMismatchedSQLiteCannotReplace`,
`legacyCompactHighlightMayUseListedID`,
`unrelatedSchemaCannotUseLegacyFallback`,
`wrongKindOrDamagedRemoteCannotFallBack`). The two highlight IDs stay separate
(`compactHighlightSetIDCannotSupplyModuleID`, `canonicalHighlightUsesHeaderID`).
The inspector also checks every present owner column against the module ID,
so a matching header over foreign rows is refused
(`foreignSQLiteOwnerKeepsInstalled`, `foreignPersonalStudyRowCannotMerge`).

A module opened by hand on the phone goes into the library, as on the Mac. A
kind that the phone hasn't converted refuses it. An editable notes or writing
module is installed first and adopted after, its rows and conflicts in one
transaction (`failedEditableMergePreservesWholeState`), which relies on
SQLite's. One that can't be adopted stays an installed module. The phone
imports SQLite modules only. Core compiles a translation in another format into
a module first, and it takes the same path.

### Writing content and media

`LampPortableDevotionalContent` projects the phone's rich blocks — headings,
annotated text, lists, media, tables and section trees — for the Mac's reader
and editor, and converts an edit back. Identical blocks keep their full source
JSON, including blocks an older renderer cannot display; outline edits keep the
root and matched section metadata, IDs included, when sections move or change
depth (`richDevotionalBlocksKeepTheirContent`,
`unchangedRichDevotionalBlockIsExact`,
`editedRichDevotionalBlockKeepsOpaqueFields`,
`editedRichDevotionalBlockUsesNewBody`, `movedRichSectionKeepsIdentity`,
`movedRichSectionKeepsOpaqueFields`, `changedRichOutlineKeepsRootFields`). The
phone keeps authored Markdown for plain drafts and stores revised blocks for
rich sources, and tells rich JSON by its block schema, so a Markdown body
beginning with `[` or `{` still loads as Markdown
(`iosRichEditStoresRevisedBlocks`, `iosPlainEditKeepsAuthoredMarkdown`,
`bracketedMarkdownWithoutBlockSchemaKeepsMarkdown`). Media metadata is kept and
enriched, never dropped (`existingMediaMetadataIsPreserved`,
`macImportEnrichesMissingMetadata`, `macMetadataEditKeepsStructuredBlocks`).

`LampSyncReferencedMedia` transfers the files a module names and reports the
first failure after trying the rest; a batch completes only if every file did
(`mediaBatchComplete`, `failedMediaTransferBlocksCompletion`). A download
the server doesn't have, by its own listing, is passed over: the words come in
and the file stays named (`referencedMediaPhaseComplete`,
`failedMediaStopsAnArrival`). A writing whose picture links can't all be
followed stays on its device, and the file repeats the server's own row for it
(`publishedWritingRow`, `theRowLeftBehindNeverReplacesTheWordsHere`,
`anOutOfDateReadIsNeverRepeated`). Words kept back like that are neither
replaced by a later copy nor taken by a deletion made elsewhere
(`wordsHeldBackAreNeverReplaced`, `aDeletionElsewhereLeavesWordsHeldBack`). In the pass, a
media file is a library member like any other: one with no local copy is
downloaded, and an upload is decided by digest against the records. A notes
or writing picture outside the collections stays on the server but is
withheld when the module is absent here and either absent from the manifest
or queued for removal here. An installed writing module claims pictures on
disk that the manifest names.

The Mac's highlight export skips only the one expected empty set, and the pass carries
on; any other failure reaches the pass, so the set is never recorded as
published (`emptyMacHighlightSetMayBeSkipped`,
`failedMacHighlightExportStopsPublish`).

### Switching provider on the phone

The phone uses the publish step of `LampSyncBackendTransition` to check
that a new remote endpoint answers. The first pass there handles publication.
The switch saves the new provider after the check, performs any requested
wipe after saving and activates the provider only on success. A failed wipe
requests a rollback of the provider choice
(`failedBackendPublishCannotWipe`, `failedBackendPersistenceCannotWipe`,
`failedWipeRequestsBackendRollback`).

For a switch without migration the phone records the previous settings in
its switch journal in user.db before saving the new choice. Under the pass
gate it sets writing documents aside and forgets the sync records for
personal module paths at every source. It then erases the library's claimed
personal rows, keeping the deletion ledger. A final transaction in the old
store rechecks the database generation and claims, clears unclaimed personal
rows and forgets the records again. Clearing the journal's marker is a
separate write after that, the last step recovery depends on; the erase
list's cleanup follows it.

An interruption or a failed clear can leave the marker in place after the
records or rows are gone, including after the final transaction. On launch
or before sync, a surviving marker calls for restoring the documents and
the previous provider. Sync stays suspended if recovery fails. The model
runs the switch as an ordered trace: once the new provider is saved, every
stop either leaves the marker or comes after the rows are wiped, and the
new provider is available only after the whole switch
(`clearedMarkerIsNotPending`, `failedBackendWipeRetainsMarker`,
`pendingMarkerSuspendsNewBackend`, `backendSwitchStopKeepsMarkerOrWipedRows`,
`newBackendOnlyAfterTheWholeSwitch`, `wipedRowsKeepMarkerUntilCleared`).
This assumes SQLite transaction durability.

The model doesn't say why restoring the previous provider over erased rows
is safe; the phone's boundary does. Without the sync claim the switch
forgot every personal kind's records at every source. With it, the old
tables stay frozen, and before planning core applies the library's pending
erasure to every source's records, clearing it only after saving them.
Either way the old provider's first pass has no agreed record for what was
erased and can't publish over the server's copy.

`LampSyncEngine.run` checks cancellation before each phase. Cancellation
after the pull prevents publication, and cancellation after publication
prevents completion
(`cancellableRunTrace`).

`LampSyncOnce` coalesces concurrent first-sync calls and closes only after a
success, so a failed attempt can retry (`failedInitialSyncCanRetry`,
`successfulInitialSyncClosesGate`); a cancelled caller stops at the gate even if
another caller finishes the attempt (`cancelledInitialSyncWaiterCannotContinue`).

## What the system models prove

### Whole content

The section "Devices interleaving whole passes" runs the decisions together:
two devices editing, pulling and publishing in any interleaving, against one
server whose writes are conditional on the revision a device read. Content is,
per item, a version in a total order, merged by taking the later — which is
what `mergeFile`, a record's time and a deletion ledger each provide.

- **Nothing the server holds is ever lost, under any interleaving**
  (`serverNeverLosesAlongRun`), starting from any state in which each device's
  last read is in it — which any library whose devices have not yet synced
  satisfies (`unsyncedDevicesAgree`, `agreesAlongRun`).
- **What an accepted publish put there stays** (`publishedContentIsNeverLost`),
  and **a refused publish changes nothing** (`refusedPublishChangesNothing`).
- **Retrying works:** reading and then publishing with nobody else publishing
  in between is always accepted (`pullThenPublishIsAccepted`), which is what
  the bundle's update relies on when it reads again after a refused write.
- **Devices converge:** once editing stops, one quiet round — A reads and
  publishes, B reads and publishes, A reads — leaves both devices and the
  server holding everything any of them held (`aQuietRoundConverges`), from
  any prior state.
- **Why the condition matters:** on one schedule a conditional write keeps
  another device's edit (`conditionalPublishKeepsTheOtherEdit`), and an
  unconditional one — iCloud's situation — loses it
  (`unconditionalPublishLosesTheOtherEdit`).

Assumed: the server honours the condition and gives each accepted write a new
revision; steps are atomic; storage is durable. Device clocks decide which of
two edits to one item wins; skew changes the winner, never these results. Not
a join, and so outside this model: an equal-time disagreement over a record,
which each device keeps its own copy of until someone chooses, and a settings
merge with no baseline, which may bring back an unseen deletion once.

### Devices settling one file at once

`Settling` has any number of devices take in the same copies of one file and then
write, in rounds. iCloud puts whichever file it likes at the path and keeps the
others written as versions. Here it is proved, not checked to a bound:

- **They end with everything, and stop writing** (`settlingAtOnceEnds`): after two
  rounds every library and every copy holds all that any of them held, and nobody
  writes again (`aSettledFolderStaysQuiet`). Where each save was already in one of
  the copies, one round does it (`savesMadeAtOnceTakeOneRound`).
- **No round throws anything away** (`aRoundLosesNothing`): whatever was in a copy
  is in every one left.
- **Two rules that look alike never end.** Sending the file again to resolve the
  versions leaves two devices a new version every round
  (`resolvingByRewritingNeverEnds`). Sending it wherever the bytes differ does so
  with three (`writingWhereBytesDifferNeverEnds`). With two it leaves none
  (`ofTwoOnlyOneWrites`), so a test needs three.

Assumed: an install says by value whether the library holds more than the copy,
every copy goes in whole, and every device sees the same copies. A tie that waits
for a person is outside it, as above.

### The per-file pass

The section "Devices running the per-file pass" runs the plan and the bundle
update across two devices over one path — the plan and the manifest both
decide path by path, so paths do not interact. A pass reads, then acts:
downloads and merges, uploads conditioned on the revision it planned against,
deletes locally, makes one bundle update stamping each write and adoption at
the pass's time and each tombstone at its deletion's, and reaps conditioned on
the revision listed. Reading and acting are separate steps, so the other device
can act in between and a write it beats is refused. Each device encodes
content its own way. This world models a download as a replacement.
Its single content version cannot represent a merge keeping a row the
file lacks.

This is checked, not proved: every sequence of up to five edits, deletions,
reads and acts — from an empty library, from one both devices hold, and from
one a device with a fast clock has tombstoned — for a
path libraries delete and one they never do, is run, followed by any pass
still under way and two rounds of passes — 55,986 runs. Every run:

- **converges:** both devices and the server hold the same copy, or none;
- **is quiet afterwards:** another round changes nothing;
- **loses no edit** except to a deletion made after it;
- **keeps a deletion** made by a device that had every edit, when nothing was
  edited after it;
- **never deletes** a path no library deletes.

Assumed: an edit made while a deletion waits to be recorded cancels it;
tombstones outlive the run; the bundle update is one step, as its
read-merge-retry makes it.

**An edit made during a pass.** The pass acts on a local copy — installs the
other device's over it, or deletes it — only while it is still the one the
plan saw, as a write to the server is conditioned on the revision it read. An
edit made in between is left for the next pass, which merges it or keeps it
(`anEditDuringAPassSurvives`; the engine lists such paths as
`changedDuringPass`, not as failures). A copy made at a path the pass planned
to take while holding none has nothing to compare with, and is installed over
(`aCopyMadeDuringAPassCanBeOverwritten`): a file made at the very path another
device's copy is arriving at, within one pass. The loss-of-edits check leaves
those copies out, and names them. This is a limit of the generic engine.
Document intake checks the live body and keeps an unagreed edit beside the
download. Under the destination lock each successful publication advances
a process-local generation for that route. A kept copy advances independently
even if the following replacement fails. Intake returns the actual preimage
for review and the installed file’s date for the ledger. Both use those
values after unlocking. A keep, failed write or unchanged save has no
publication.

A poll snapshot, strict opened-file observation or conditional save pairs
the observed body or confirmed absence with its generation. Failed reads
supply no authoritative body. A save reports its own publication separately.
The workspace owner precedes the lock for conditional saves, including
nested context files. The Mac editor supplies the persisted text for edits
and the version shown for revision restores. Keep Mine expects the version
the writer answered. Keep It expects absence and recreates exclusively.
The store and poll use Swift equality for conflict decisions. History and
review retain exact decoded UTF-8 spelling. A refusal still accounts for
the observation. An unchanged save settles with the observed spelling and
adds no writer revision. Main Prose retains its separate reconciliation.

Swift tests cover ordering, retries and compaction of protected revisions
for incoming changes, conflict answers and recovered typing. The Mac
records incoming changes and conflict answers separately without an
assistant turn, and protects unsaved typing on exit. Each editor accepts
publications through the generation of its locked read. It reserves
history before waiting for page text. A subscription reserves delivery
under the lock and spills excess bodies after the outermost document lock
is released. Revision files travel as workspace members under the existing
sync rules.
Swift tests also exercise declaration evidence, filesystem alias checks,
page ordering and quit recovery. Undo waits for ordered history.
The model makes no claim about observer positions or actor scheduling.

The model assumes a submission the editor can save and read back.
`Document.text`, the Mac editor and review carry consume one UTF-8
signature, so the phone and Mac agree on review digests. The conditional
writer decides conflicts before encoding. It preserves an existing signature
and writes a literal leading U+FEFF behind one so it survives reopening.

**Still outside the model.**

- Some definitions have no direct Swift conformance table.
  - Counterexamples (`uploadBeforeRead`, `earlyBackendWipe` and the like,
    listed under `modelOnly`) show what a rule prevents, and have no Swift
    counterpart by design.
  - The system models' own parts (`step`, `run`, `Agrees`, `settle`) describe
    devices, not code.
  - Decisions made in the apps are held by the apps' own tests: the phone's
    import checks (`sqliteImportAllowed`, `importSchemaAllows` and their kin)
    and the Mac's settings recovery (`recoverMacSettings`). The phone's
    provider switch is held the same way, though the model traces its order
    (`backendSwitchSteps`). A table needs the decision moved into core first.
  - Core decisions still held only by Swift unit tests:
    - settings and preferences without a shared base (`chooseWithoutBase`,
      `choosePreference`, `explicitPreferenceValue`,
      `preferenceBasesAfterPublish`);
    - revising rich writing blocks (`reviseRichDevotionalBlock` and its kin,
      `devotionalStoredBody`);
    - which kinds the gather reports a save time for: the obligation is
      modelled, the reporting is Swift's.
    - portable media import (`mediaImportChoice`, `portableMediaMayCommit`,
      `mediaMetadataAfterBridge`).

    For module reads (`pairedModuleImport`, `contentModuleImport`), pairing a
    body with its own revision is fixed by the function's signature, so there
    is nothing for a table to ask.

- The phone serialises settings syncs — one in flight, later requests wait.
  That is Swift concurrency, not a decision.
- Presentation assets carry no deletion ledger. An image is kept while any deck
  names it, by design.

## Implementation map

| Path | Shared implementation | Lean rules | Remaining verification boundary |
| --- | --- | --- | --- |
| Per-file library and settings bundle | `LampSyncFolderLayout`, `LampSyncLibraryManifest`, `LampSyncFilePlan`, `LampSyncSettingsBundle`, `LampSyncSettingsStore`, conditional `delete(path:condition:)` | `mergeManifestEntry`, `recordWrite`, `adoptFile`, `pruneTombstone`, `filePlanAction`, `listedRevision`, `settingsUpdate` and `bundlePathHolds` (conformance), `bundleRead`, `mayClaim` and `settingsWrite` (conformance), `deletingNeedsATombstone`, `anUnknownFileIsAdopted`, `noRecordNeverOverwrites`, `aRecordedMemberIsNeverRead`, `tombstoneLifetimeCost` | Revisions are compared within one provider; a value-equal import must not mark content changed, which each app's importer keeps |
| Pass engine | `LampSyncBundlePass`, `LampSyncFileRecords`, `LampSyncLocalFile`, `LampSyncLibraryLayout`, `LampSyncBundleLedgers` | `passTrace` (conformance), `aPassKeepsTheOrder`, `aPassStartsByClaimingTheBundle`, `aPublishPassesTheGate`, `oneBundleWriteAtMost`, `aReapComesWithItsBundleWrite` | The settings a client supplies, and what it shows of the result, are the client's |
| Deleting a copy here | `LampSyncLocalDeletion`, the plan's `deletable` | `deleteTarget` (conformance), `mayRecordRemoval`, `everyRecordedRemovalIsCarriedOut`, `aCollectionIsNeverDeletedWhole`, `aModuleRemovalNamesItsPathsID`, `aWorkspaceRecordIsDeletedFromTheServerAlone`, `aServerOnlyDeletionTakesNothingHere`, `thePlanNeverAsksForARefusedDeletion`, `aRefusedDeletionGoesBackUp`, `aRefusedTombstoneHidesNothing`, `aWriteSupersedesATombstoneFromAFastClock` | Each app must call it on both sides; its library carries the deletion out |
| A deck saved over another version | `LampPresentationDeckStore.save(_:madeFrom:)` | `deckSave` (conformance), `aSaveDropsNoVersionItsWriterHadNotSeen`, `aVersionWithNoRoomIsNotSavedOver`, `anUndisturbedSaveKeepsNothing` | The writer must name what its deck was made from. Slide Studio does, its drafts too |
| A deck both sides changed | `LampPresentationDeckConflict`, `LampSyncLibrarySide.settle` | `deckConflict` (conformance), `aDeckConflictDropsNoVersion`, `aSettledDeckStaysSettled`, `aConflictKeepsOneVersionOnce` | The save times are the gather's: `prefersLocalInstall`. The version is kept before the upload or the replacement, held by Swift tests |
| Whose file a deck's name is | `LampPresentationDeckFileChange`, `LampPresentationDeckStore.held(for:)`, `LampSyncDeckRefusals` | `deckFileAction` (conformance), `anotherDecksFileIsNeverTouched`, `aPathsDeletionNeverTakesADeckTheLedgerLacks`, `onlyASaveReplacesAFileThatStatesNoID`, `aDownloadKeepsAFileThatStatesNoID`, `noDeletionTakesAFileThatStatesNoID` | What a file states is read in Swift. Another process can still write between the read and a replacement. The phone's mirror doesn't ask |
| Save times and quiet passes | `LampSyncSavedAt`, `LampSyncFilePlan`, `LampSyncFileRecords`, `LampSyncLibrarySide` | `arrivalAgreed`, `installedChoice`, `installedModuleSavedAt` and `prefersLocalInstall` (conformance), `anAgreedCopyIsNeverAChoice`, `aPathRemovedHereAgreesNothing`, `unreadableRecordsAgreeNothing`, `aSaveAfterTheDeletionSurvives`, `anUnreportedSaveLosesToADeletion`, `aSettledFileNeedsNothing`, `aSettledDeletionNeedsNothing` | Which kinds report a save time is the gather's, held by Swift tests |
| Moving an earlier library | `LampSyncSettingsStore.earlierLibrary`, `migratePhoneLibrary`, `LampSyncLibraryMigration`, `LampSyncArchiveRemote.read`, `LampSyncFolderPublisher.capture` | `earlierLibrary`, `archiveKeeper`, `entryFate` and `macMigrationStep` (conformance), `onlyAnEmptyLibraryIsNew`, `anEntryThePhoneNeverWritesSettlesIt`, `everySettingAndLedgerIsCarried`, `onlyBookkeepingIsDropped`, `theMigrationWritesOnlyOverTheArchiveItImported`, `aMigratedLibraryIsLeftAlone` | Reading the old files is format conversion, tested against captured fixtures |
| Writes and revisions | `LampSyncConditionalWrite`, `LampWebDAVStorage`, `LampSyncRemoteDirectories`, `LampSyncContentRevision` | `conditionalWrite`, `landing` (conformance), `landingIsSound`, `settleByBytes`, `confirmWrite`, `writeOutcome` (conformance), `namesSameRevision` (conformance), `collectionConfirmed`, `combinedETagsCannotAuthorizeWrite`, `forbiddenWebDAVHeadIsNotAbsence` | The server must honour strong ETag preconditions; transport behaviour is Swift-tested |
| Folder provider | `LampSyncDirectoryStore`, `LampSyncSettingsBundle.merge(version:)`, `LampSharedPreferenceLedger` | `directoryWrite`, `directoryDelete`, `directoryResolve`, `versionMerges` and `versionMerge` (conformance), `directoryWriteIsTheCoordinatedCheck`, `unresolvedVersionsStopTheFile`, `aWithdrawnVersionIsNeverWritten`, `aVersionIsMergedOrStops`, `versionMergeIgnoresWhichCopyIsCurrent`, `aLaterEditSurvivesEitherWay` | No server-side precondition against a later remote upload; file coordination and `NSFileVersion` are the OS's |
| A content file's other copies | `LampSyncFileCopies`, `LampSyncBundlePass`, `LampSyncLibrarySide` | `settleStep`, `settleTakes`, `besideMayBeTheNamed` and `settleReplaces` (conformance), `nothingIsResolvedUnlessTakenIn`, `aDeviceThatHadTheNamedCopySettlesAlone`, `settlingAtOnceEnds` | Whether a copy went in whole is the library's answer, held by Swift tests; which copies iCloud keeps, and where, is the OS's |
| Shared preferences | `LampSharedPreferenceLedger`, `LampSyncPreferenceState` | `choosePreference`, `preferenceMerge` (conformance), `disputedPreferenceKeepsTheServersValue`, `firstMeetingKeepsTheServersValue`, `failedPreferencePublishKeepsEveryBase`, `publishedPreferenceUpdatesItsSource`, `publishedPreferenceKeepsAnotherSource` | UserDefaults persistence and each app's local preference mapping |
| Phone settings merge | `LampSyncSettingsPlanner`, `LampSyncThreeWaySet`, `LampSyncThreeWayValue` | `mergeMembership`, `chooseWholeValue`, `chooseReading`, `baselessReading` (conformance), `chooseWithoutBase` | SQLite serialisation of the settings database |
| Mac settings journal | macOS `LampSyncSettingsCommit`, `LampSyncBundleSettings` | `stageMacSettings`, `aSettingChangedDuringThePassIsNeverReverted`, `recoverMacSettings`, `pendingMacSettingsReplayCompletesPull`, `distinctMacSettingsEditBlocksReplay`, `mixedMacSettingsReplayToWholePlan` | Property-list write, UserDefaults flush and journal removal surviving interruption |
| Module files and import | `LampSyncModuleFiles`, `LampSyncModuleFolder`, `LampPortableModuleInspector` | `selectedCandidateIndex`, `needsImportByToken`, `moduleFolderListing` (conformance), `supersededCanonicalCannotHideActiveLegacy`, `missingRemoteRevisionRequiresImport`, `canonicalModuleRequiresEmbeddedIdentity`, `foreignSQLiteOwnerKeepsInstalled`, `sqliteImportAllowed`, `failedEditableMergePreservesWholeState` | SQLite execution and JSON decoding |
| Writing content and media | `LampPortableDevotionalContent`, `LampDevotionalMediaReference`, `LampPortableDevotionalMedia`, `LampSyncReferencedMedia`, `LampSyncDevotionalMedia`, `LampSyncPersonalExport` | `richDevotionalBlocksKeepTheirContent`, `unchangedRichDevotionalBlockIsExact`, `movedRichSectionKeepsIdentity`, `iosRichEditStoresRevisedBlocks`, `bracketedMarkdownWithoutBlockSchemaKeepsMarkdown`, `existingMediaMetadataIsPreserved`, `mediaBatchComplete` and `referencedMediaPhaseComplete` (conformance), `failedMediaTransferBlocksCompletion`, `publishedWritingRow`, `repeatsServerRows`, `macHighlightAllowsPublish` (conformance), `emptyMacHighlightSetMayBeSkipped` | Media has no merge base; local media files and SQLite rows are separate writes |
| Phone provider switching | `LampSyncBackendTransition`, `LampSyncEngine`, local recovery record | `deferredBackendWipe`, `backendActivationOccurs`, `backendTransition` and `cancellableRunTrace` (conformance), `pendingBackendMarker`, `newBackendAt` | The switch spans user.db, the old module store and the library, with no transaction across them; sync is suspended until a failed rollback can be recovered |
| Personal deletions (notes, writing, highlights, themes, sets) | `LampPersonalDeletionLedger`, `LampLibrary` ledger merge and apply, `LampSyncBundleLedgers` | `tombstoneDeletes` and `mergeTombstone` (conformance: `tombstone`, `tombstoneMerge`), `mergeTombstone_comm`, `mergeTombstone_assoc`, `mergeTombstone_idem`, `exchangedLedgersAgree`, `editAfterDeletionSurvives`, `equalTimeFavoursDeletion` | Device clocks are assumed comparable; the SQL upsert is the Swift `merged(with:)` rule |
| Files removed here, by server | `LampSyncRemovedModules`, `LampSyncFileRecords`, `LampSyncLibraryPass` | `queuedRemoval`, `removalNamesServer`, `recordsAtStart`, `recordsAtEnd` and `recordsAtStop` (conformance), `aRemovalNeverActsForAnotherAccount`, `noPassRunsOnAnothersRecords`, `unfinishedPassesKeepTheirAccountsRecords`, `aRemovalNamedElsewhereAsksNothingHere`, `aNamedRemovalIsNeverDropped`, `anUnjudgedRemovalIsNeverDropped`, `aRemovalForNoServerIsDropped` | When the servers are named, the file they are kept in, and what cancels a removal are held by Swift tests |
| Deletions by server (system model, checked to a bound) | `LampSyncServersMet`, `LampSyncDeletionMarks`, `LampSyncTakenIn`, `LampSyncLedgerTurn`, `LampLibrary` ledger merge and apply | `belongsToServer`, `collectionNumber`, `unknownCollectionNumber`, `markWhenNumbered`, `turnedDeletion`, `ownDeletionBelongs` and `arrivedDeletionKeeps` (conformance), `firstMeetingLosesNothing`, `aDeletionGoesEverywhere`, `aDeletionIsUndoneOnceAtMost`, `whatCameFromAServerGoesWithIt`, `whatNeverCameFromAServerLeavesItsItem`, `oneServerIsAsItWas` | One item, two servers and three devices; up to five or six steps. A stopped pass ends before the exchange or right after it. Collections apart, set names, clocks that disagree and an older build are held by Swift tests |
| Slide decks | `LampPresentationDeckDeletionLedger`, `LampPresentationDeckPortablePull`, macOS `LampPresentationDeckSync` | `tombstoneDeletes` (conformance: `tombstone`), `deckPull`, `deckPullNeverKeepsADeletedDeck`, `deckPullIgnoresArrivalOrder` | Assets have no ledger and are kept while any deck names them |
| Workspace files | Core’s `LampWorkspaceFileLedger`, `LampWorkspaceSources` and `LampWorkspaceSync` | `tombstoneDeletes`, `workspaceDeletionTime`, `documentDeletionSparesALaterEdit`, `sourceAttachment`, `sourceDeletionTime`, `sourceRemoval`, `mergeFile` | Swift tests check that the inventory confirms a supported document’s absence before inferring deletion. Sources require explicit removal. |
| Opened documents | `LampWorkspaceTextFileStore` and `LampWritingDocumentStore` | `openedDocumentSave` (conformance), `onlyForceBypassesExpectation`, `identicalTextNeverRewrites`, `unreadableNeverSaves` | Bodies represent decoded editor text. Swift tests check path safety, exact no-op spelling, exclusive recreation, locked publication generations, review preimages and ledger dates. Mac companion saves supply text or absence expectations. Swift tests cover refusal, conflict answers and review carry. |
| Documents an editor takes along | `LampWritingDocumentStore.takeAlong` | `takesOldDocument` (conformance), `anOldDocumentStaysUntilItIsPlaced`, `anOldDocumentStaysUntilItsSaveIsRecorded`, `anOldDocumentChangedSinceStays`, `anOldDocumentGoesOnlyWhileItsMoveWaits` | The model answers only whether the old file goes. Swift tests cover the locks, the queued removal and one that fails. |
| Conflicts set aside and resolved | `LampSyncMerge.importOutcome`, `LampSyncMerge.staleSetAside`, `LampSyncConflict`, `LampLibrary.resolveSyncConflict` | `portableImportOutcome` (conformance: `importOutcome`), `syncImportNeverStops`, `resolvedChoiceWinsWhereItWasMade`, `resolvedChoiceWinsOnTheOtherDevice`, `staleSetAside`, `sameColumn` | Swift handles the UI choice and stored payload. JSONSerialization classifies JSON columns. |
| Two devices exchanging whole content (system model) | the per-item orders of `LampSyncMerge` and the deletion ledgers, over `LampSyncConditionalWrite` | `serverNeverLosesAlongRun`, `agreesAlongRun`, `publishedContentIsNeverLost`, `refusedPublishChangesNothing`, `pullThenPublishIsAccepted`, `aQuietRoundConverges`, `conditionalPublishKeepsTheOtherEdit`, `unconditionalPublishLosesTheOtherEdit` | The server honours conditions and issues new revisions; steps are atomic; storage is durable; equal-time record disagreements and baseless settings merges are not joins |
| Two devices running the per-file pass (system model, checked to a bound) | `filePlanAction`, `recordWrite`, `adoptFile` and `removeFile` as `LampSyncFilePlan`, `LampSyncLibraryManifest` and `LampSyncBundlePass` run them | `converges`, `quiet`, `noLostEdit`, `deletionSticks`, `neverDeleted` (system checks), `anEditDuringAPassSurvives`, `aCopyMadeDuringAPassCanBeOverwritten`, `recordingTheDownloadedBytesNeverSettles`, `anUnreportedSaveLosesAnEditMadeAfterTheDeletion` | One path; up to five steps from three starts; a copy made during a pass at a path it planned to take while holding none is installed over |
| Two devices merging an editable module (`ModuleLife`, checked to a bound) | `LampSyncLibrarySide`, `LampSyncBundlePass`, `LampSyncFileRecords` | `settles`, `aNamedDeletionSticks` and `noUnsyncedRowIsLost` for all rows, `aLaterPickIsKept`, `quietMeansTheSame` and `eraseNeverEmptiesTheServer` for rows both devices accept, `aRefusedKeyIsSkippedOnConversion`, `aHeldItemNoLongerBlocksConversion`, `aDatedPickSkipsAHeldItem`, `aRefusedRowIsOfferedOnce`, `aSecondRevivalIsSentAgain`, `anErasedModuleIsMergedBack`, `anEraseDuringAPassPublishesNothing`, `aNamedRemovalOutlivesTheRecords`, `lostRecordsUndoARemoval`, `anOfflineRowIsRescued`, `aRescueRecordsNothingUnderTheOldKey`, `keepingTheKeyBringsTheModuleBack`, `aModuleSyncedBeforeListsRescuesNothing`, `aRowTakenFromAnAgreedCopyGoesWithItsModule`, `aPickedCopyNoSourceAgreedIsStillRescued`, `anOwnModuleMovedUnchangedGoesWithItsModule`, `anEditBeforeTheMoveRescuesEveryRow` | Two keys, up to four steps from five starts, 152,781 runs. Passes are atomic. The `eraseKeepingInPass` step models an erase after preparation that keeps the module, blocks publication and forgets the record and offers. When a merge is held back, Swift has already merged the server’s rows into the library, but the model’s `publish` leaves the device unchanged, so the model assumes less arrived locally and merges again on the next pass. The bounded run excludes other encoders. Refusing a key makes the export differ from the download. The two move proofs use a hand-built device with a record from an older writer. Each device has one place per key. Refusal over-approximates an item held elsewhere. A device can save a refused key locally and keep it on merge. Malformed rows are outside the model. Swift throws on conversion and skips them row by row on merge. Conversion skips a refused key without changing its ledger entry, even on a dated pick. In both examples the other device keeps its row after settling. Agreement covers only keys both devices accept. For three devices the argument relies on remembering every offered key across changing omissions. Swift tests a three-library schedule. Above 32 rows a single set digest weakens that bound. |

The listed Lean rules prove properties of models that correspond to shared
Swift decisions. Swift tests exercise each shared implementation with the
same edge cases. This is not a machine-checked proof of the Swift runtime,
database engines, filesystem, or network provider.

## Agent chats on the phone

`AgentRemote.lean` is a second, smaller model: the decisions behind following
a Mac's reader and writing chats from a paired phone (`LampAgentRemote*` in
LampCore). It
models the decisions, not CryptoKit, the network or the apps. It is checked
with the core suite by `AgentRemoteModelConformanceTests`, in the same way as
the sync model: the proofs must check with nothing else printed, and the
shipped Swift is asked every question in its tables (27,448 cases across
six decisions).

What it proves:

- **A code pairs at most once** (`aCodePairsAtMostOnce`), however the right
  and wrong attempts fall, and a window is closed by as many wrong codes as
  it allows (`wrongCodesClose`); once closed it stays closed and pairs
  nothing (`foldClosed`).
- **A channel opens only the frames in the order they were sealed**
  (`openedIsTheSealedOrder`), so no frame opens twice (`aReplayDoesNotOpen`):
  a frame replayed, dropped or reordered ends the connection there.
- **A host lets in only a paired device not since forgotten, or the open
  pairing code** (`aForgottenDeviceIsNotLetIn`, `aSpentCodeIsNotLetIn`).
- **The update contract**: events a host sends, applied to the snapshot a
  device holds, give the next snapshot (`eventsArriveAtTheNextSnapshot`). The
  host checks this before sending, so where events cannot say a change — a
  message taken away, a failure cleared with no turn begun — it sends a
  snapshot instead (`aMessageTakenAwayNeedsASnapshot`,
  `aClearedFailureNeedsASnapshot`). An ordinary turn is told by events, in
  order (`anOrdinaryTurnIsToldByEvents`, `anOrdinaryTurnIsToldInOrder`), and
  the `chatPlanOrdinaryNeedsNoSnapshot` system check counts, over every case
  in the table, the ordinary changes (messages only added, no failure
  cleared) that would need a snapshot: there must be none. What a turn waits
  on the person for is part of the contract, and goes with its turn
  (`noApprovalOutlivesItsTurn`, `aWaitIsToldByEvents`); the table varies it
  only while a chat runs, since a snapshot of one not running holds none.
- **A device's answer to a request**: only the request shown, still waiting
  in the turn it was shown in, unchanged, and one a device may allow, is
  allowed (`onlyTheShownRequestIsAllowed`); a decision the host doesn't know
  allows nothing (`anUnknownDecisionNeverAllows`). Its table holds every
  combination.
- **Whether a host takes a device's turn**: never while a Terminal session
  runs in the writing (`aLiveTerminalAdmitsNoTurn`), and with AI on that is
  what the device is told, a reply arriving or not
  (`terminalOpenIsSaidBeforeBusy`). Its table holds every combination.

Not modelled: the handshake's cryptography (CryptoKit's X25519, HKDF and
ChaCha20-Poly1305 are taken as given), the network, the host's keychain, and
how each app draws a chat.

