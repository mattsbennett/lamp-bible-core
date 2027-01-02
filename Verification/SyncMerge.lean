import Init

/-!
An executable model of LampSyncMerge's two decisions. `revision` models the
stored integer modification time (nil maps to zero). `FileVersion.tick` models
the fixed millisecond bucket; `bytes` is an ordered stand-in for file bytes.
This proves the decision rules, not the Swift runtime or transport adapters.
-/

namespace LampSyncVerification

inductive Decision where
  | local | incoming | conflict
  deriving DecidableEq, Repr

def decide (current incoming : Int) (sameContent : Bool) : Decision :=
  if current < incoming then .incoming
  else if incoming < current then .local
  else if sameContent then .local else .conflict

theorem newerIncomingWins (l r : Int) (same : Bool) (h : l < r) :
    decide l r same = .incoming := by
  simp [decide, h]

theorem newerLocalWins (l r : Int) (same : Bool) (h : r < l) :
    decide l r same = .local := by
  have hnot : ¬ l < r := by omega
  simp [decide, hnot, h]

theorem equalContentKeepsLocal (t : Int) : decide t t true = .local := by
  simp [decide]

theorem equalTimeDifferentContentConflicts (t : Int) :
    decide t t false = .conflict := by
  simp [decide]

structure FileVersion where
  tick : Int
  bytes : Nat
  deriving DecidableEq, Repr

def fileLE (a b : FileVersion) : Prop :=
  a.tick < b.tick ∨ (a.tick = b.tick ∧ a.bytes ≤ b.bytes)

instance (a b : FileVersion) : Decidable (fileLE a b) := by
  unfold fileLE
  infer_instance

theorem fileLE_refl (a : FileVersion) : fileLE a a := by
  simp [fileLE]

theorem fileLE_antisymm (a b : FileVersion)
    (hab : fileLE a b) (hba : fileLE b a) : a = b := by
  cases a with
  | mk ta ba =>
    cases b with
    | mk tb bb =>
      simp only [fileLE] at hab hba
      have ht : ta = tb := by omega
      have hb : ba = bb := by omega
      simp [ht, hb]

theorem fileLE_trans (a b c : FileVersion)
    (hab : fileLE a b) (hbc : fileLE b c) : fileLE a c := by
  simp only [fileLE] at *
  omega

theorem fileLE_total (a b : FileVersion) : fileLE a b ∨ fileLE b a := by
  simp only [fileLE]
  omega

def mergeFile (a b : FileVersion) : FileVersion :=
  if fileLE a b then b else a

theorem mergeFile_comm (a b : FileVersion) : mergeFile a b = mergeFile b a := by
  by_cases hab : fileLE a b
  · by_cases hba : fileLE b a
    · have heq := fileLE_antisymm a b hab hba
      simp [mergeFile, heq]
    · simp [mergeFile, hab, hba]
  · have hba : fileLE b a := (fileLE_total a b).resolve_left hab
    simp [mergeFile, hab, hba]

theorem mergeFile_idempotent (a : FileVersion) : mergeFile a a = a := by
  simp [mergeFile, fileLE_refl]

theorem mergeFile_upper_left (a b : FileVersion) : fileLE a (mergeFile a b) := by
  by_cases hab : fileLE a b
  · simp [mergeFile, hab]
  · simp [mergeFile, hab, fileLE_refl]

theorem mergeFile_upper_right (a b : FileVersion) : fileLE b (mergeFile a b) := by
  by_cases hab : fileLE a b
  · simp [mergeFile, hab, fileLE_refl]
  · have hba : fileLE b a := (fileLE_total a b).resolve_left hab
    simpa [mergeFile, hab] using hba

theorem mergeFile_least_upper (a b c : FileVersion)
    (hac : fileLE a c) (hbc : fileLE b c) : fileLE (mergeFile a b) c := by
  by_cases hab : fileLE a b
  · simpa [mergeFile, hab] using hbc
  · simpa [mergeFile, hab] using hac

theorem mergeFile_assoc (a b c : FileVersion) :
    mergeFile (mergeFile a b) c = mergeFile a (mergeFile b c) := by
  apply fileLE_antisymm
  · apply mergeFile_least_upper
    · apply mergeFile_least_upper
      · exact mergeFile_upper_left a (mergeFile b c)
      · exact fileLE_trans b (mergeFile b c) (mergeFile a (mergeFile b c))
          (mergeFile_upper_left b c) (mergeFile_upper_right a (mergeFile b c))
    · exact fileLE_trans c (mergeFile b c) (mergeFile a (mergeFile b c))
        (mergeFile_upper_right b c) (mergeFile_upper_right a (mergeFile b c))
  · apply mergeFile_least_upper
    · exact fileLE_trans a (mergeFile a b) (mergeFile (mergeFile a b) c)
        (mergeFile_upper_left a b) (mergeFile_upper_left (mergeFile a b) c)
    · apply mergeFile_least_upper
      · exact fileLE_trans b (mergeFile a b) (mergeFile (mergeFile a b) c)
          (mergeFile_upper_right a b) (mergeFile_upper_left (mergeFile a b) c)
      · exact mergeFile_upper_right (mergeFile a b) c

-- The former sliding 1 ms tolerance was not transitive. These three files
-- formed a cycle: A beats B by bytes, B beats C by bytes, C beats A by time.
def oldReplace (currentTime incomingTime : Int)
    (currentBytes incomingBytes : Nat) : Bool :=
  if (incomingTime - currentTime).natAbs > 1000 then
    currentTime < incomingTime
  else currentBytes < incomingBytes

theorem oldWindowHasCycle :
    oldReplace 600 0 2 3 = true ∧
    oldReplace 1200 600 1 2 = true ∧
    oldReplace 0 1200 3 1 = true := by
  decide

-- A shared WebDAV existence check distinguishes a missing resource from a
-- failed request and uses GET when a server does not support HEAD.
def webDAVPresence (head get : Nat) : Option Bool :=
  if head == 404 then some false
  else if head == 405 then
    if get == 404 then some false
    else if 200 ≤ get ∧ get < 300 then some true else none
  else if 200 ≤ head ∧ head < 300 then some true else none

theorem forbiddenWebDAVHeadIsNotAbsence :
    webDAVPresence 403 200 = none := by decide

theorem unsupportedHeadFallsBackToGET :
    webDAVPresence 405 204 = some true ∧
    webDAVPresence 405 404 = some false := by decide

theorem missingWebDAVHeadIsAbsence :
    webDAVPresence 404 200 = some false := by decide

-- A 409 from MKCOL is accepted only after a separate PROPFIND confirms that
-- the requested path is already a collection. The Swift adapter checks the
-- returned href as well; this abstracts that path comparison as `samePath`.
-- A PROPFIND's 404 is no collection, any success is whatever its listing
-- shows (207 usually, 200 from some servers), and anything else is an error.
-- Until 19 October this said 207 only, which the adapter never required.
def collectionConfirmed (propfindStatus : Nat) (listsCollection : Bool) : Option Bool :=
  if propfindStatus == 404 then some false
  else if 200 ≤ propfindStatus ∧ propfindStatus < 300 then some listsCollection
  else none

def webDAVDirectoryReady
    (mkcolStatus propfindStatus : Nat)
    (samePath isCollection : Bool) : Bool :=
  [200, 201, 204, 405].contains mkcolStatus ||
    (mkcolStatus == 409 && collectionConfirmed propfindStatus (samePath && isCollection) == some true)

theorem plainSuccessListingAlsoConfirmsTheCollection :
    webDAVDirectoryReady 409 200 true true = true := by decide

theorem failedPropfindConfirmsNothing :
    webDAVDirectoryReady 409 500 true true = false := by decide

theorem existingWebDAVCollectionAcceptsConflict :
    webDAVDirectoryReady 409 207 true true = true := by decide

theorem missingWebDAVCollectionKeepsConflict :
    webDAVDirectoryReady 409 404 true true = false := by decide

theorem nonCollectionCannotSatisfyMKCOLConflict :
    webDAVDirectoryReady 409 207 true false = false := by decide

theorem differentWebDAVPathCannotSatisfyMKCOLConflict :
    webDAVDirectoryReady 409 207 false true = false := by decide

-- A whole-file upload before reading the remote file cannot preserve a
-- remote-only edit, which is why every write is conditioned on the revision
-- it read.

def uploadBeforeRead (current _remote : Nat) : Nat × Nat := (current, current)

theorem uploadFirstLosesRemoteOnlyEdit :
    (uploadBeforeRead 1 2).2 ≠ 2 := by
  decide

-- WebDAV If-Match and If-None-Match evaluate the revision at the write.
-- `none` as an expected revision means the client requires an absent file.
def conditionalWrite (expected : Option Nat) (remote : Option (Nat × Nat))
    (content : Nat) : Option (Nat × Nat) :=
  match expected, remote with
  | none, none => some (1, content)
  | some revision, some (currentRevision, _) =>
      if revision == currentRevision then some (currentRevision + 1, content) else none
  | _, _ => none

theorem staleConditionalWriteRejected (expected actual oldContent newContent : Nat)
    (h : expected ≠ actual) :
    conditionalWrite (some expected) (some (actual, oldContent)) newContent = none := by
  simp [conditionalWrite, h]

theorem createOnlyWriteCannotOverwrite (revision oldContent newContent : Nat) :
    conditionalWrite none (some (revision, oldContent)) newContent = none := by
  simp [conditionalWrite]

theorem observedRemoteDeletionCannotRecreate (revision newContent : Nat) :
    conditionalWrite (some revision) none newContent = none := by
  simp [conditionalWrite]

-- RFC 9110's opaque-tag admits visible bytes except an inner quote, plus
-- obs-text. The HTTP adapter must accept one strong entity-tag, since a
-- combined header value could otherwise become an If-Match validator list.
def validETagByte (byte : Nat) : Bool :=
  byte == 33 || (if 35 ≤ byte ∧ byte ≤ 126 then true else false) ||
    (if 128 ≤ byte ∧ byte ≤ 255 then true else false)

def strongETagBytes : List Nat → Bool
  | 34 :: rest =>
      match rest.reverse with
      | 34 :: interior => interior.all validETagByte
      | _ => false
  | _ => false

def guardedETagCondition (bytes : List Nat) : Option (List Nat) :=
  if strongETagBytes bytes then some bytes else none

theorem emptyStrongETagIsValid :
    guardedETagCondition [34, 34] = some [34, 34] := by
  decide

theorem commaInsideStrongETagIsValid :
    guardedETagCondition [34, 97, 44, 98, 34] = some [34, 97, 44, 98, 34] := by
  decide

theorem combinedETagsCannotAuthorizeWrite :
    guardedETagCondition [34, 97, 34, 44, 34, 98, 34] = none := by
  decide

theorem weakETagCannotAuthorizeWrite :
    guardedETagCondition [87, 47, 34, 97, 34] = none := by
  decide

theorem newlineInsideETagCannotAuthorizeWrite :
    guardedETagCondition [34, 97, 10, 34] = none := by
  decide

-- `LampSyncThreeWaySet` applies this decision independently to each reading
-- ID. An observed member is removed if either side removed it; a new member
-- is retained if either side added it.
def mergeMembership (base device remote : Bool) : Bool :=
  if base then device && remote else device || remote

theorem mergeMembership_comm (base device remote : Bool) :
    mergeMembership base device remote = mergeMembership base remote device := by
  cases base <;> cases device <;> cases remote <;> decide

theorem independentAdditionSurvives (remote : Bool) :
    mergeMembership false true remote = true := by
  cases remote <;> decide

theorem observedDeletionSurvives (remote : Bool) :
    mergeMembership true false remote = false := by
  cases remote <;> decide

theorem unchangedMemberFollowsRemote (remote : Bool) :
    mergeMembership true true remote = remote := by
  cases remote <;> decide

theorem mergedMembershipHasSource (base device remote : Bool)
    (h : mergeMembership base device remote = true) :
    device = true ∨ remote = true := by
  cases base <;> cases device <;> cases remote <;> simp_all [mergeMembership]

inductive ThreeWayChoice where
  | local | remote | conflict
  deriving DecidableEq, Repr

def chooseWholeValue (base device remote : Nat) : ThreeWayChoice :=
  if device = remote || remote = base then .local
  else if device = base then .remote
  else .conflict

theorem unchangedLocalTakesRemote (base remote : Nat)
    (h : remote ≠ base) :
    chooseWholeValue base base remote = .remote := by
  simp [chooseWholeValue, h, Ne.symm h]

theorem unchangedRemoteKeepsLocal (base device : Nat) :
    chooseWholeValue base device base = .local := by
  simp [chooseWholeValue]

theorem divergentWholeValuesConflict (base device remote : Nat)
    (hLocal : device ≠ base)
    (hRemote : remote ≠ base)
    (hDifferent : device ≠ remote) :
    chooseWholeValue base device remote = .conflict := by
  simp [chooseWholeValue, hLocal, hRemote, hDifferent]

-- `LampSyncSettingsPlanner` compares the completion time of records retained
-- by both sides. If times tie but the rows differ, it reports a conflict so
-- two devices cannot each keep their own metadata indefinitely.
def chooseReading (deviceTime remoteTime deviceRow remoteRow : Nat) : ThreeWayChoice :=
  if deviceTime > remoteTime then .local
  else if remoteTime > deviceTime then .remote
  else if deviceRow = remoteRow then .local
  else .conflict

theorem laterDeviceCompletionWins (deviceTime remoteTime deviceRow remoteRow : Nat)
    (h : deviceTime > remoteTime) :
    chooseReading deviceTime remoteTime deviceRow remoteRow = .local := by
  simp [chooseReading, h]

theorem laterRemoteCompletionWins (deviceTime remoteTime deviceRow remoteRow : Nat)
    (h : remoteTime > deviceTime) :
    chooseReading deviceTime remoteTime deviceRow remoteRow = .remote := by
  have hnot : ¬ deviceTime > remoteTime := by omega
  simp [chooseReading, hnot, h]

theorem equalCompletionDifferentRowsConflict (time deviceRow remoteRow : Nat)
    (h : deviceRow ≠ remoteRow) :
    chooseReading time time deviceRow remoteRow = .conflict := by
  simp [chooseReading, h]

-- Settings with no membership base use the timestamp rule, refusing an
-- equal-time disagreement. The phone merges setting by setting first and
-- keeps both sides' followed plans, so it reaches this rule only for the rest.
def chooseWithoutBase (deviceTime remoteTime : Nat) (sameSettings : Bool) : ThreeWayChoice :=
  if deviceTime = remoteTime && !sameSettings then .conflict
  else if remoteTime > deviceTime then .remote
  else .local

-- Readings without a baseline: a row only one side holds is either an addition
-- here or a deletion there, and nothing says which. Refusing the merge then
-- changed nothing, so it refused forever and the device never earned the
-- baseline that would tell the two apart. `planWithoutBase` now keeps every
-- row, takes the newer copy of a row both sides hold, and keeps the remote's
-- on a tie because this device is the one joining. A row is (revision, body).
def baselessReading (device remote : Option (Nat × Nat)) : Option (Nat × Nat) :=
  match device, remote with
  | none, r => r
  | some d, none => some d
  | some d, some r => if d.1 > r.1 then some d else some r

theorem baselessMergeKeepsEveryRow (device remote : Option (Nat × Nat))
    (h : device.isSome = true ∨ remote.isSome = true) :
    (baselessReading device remote).isSome = true := by
  cases device with
  | none =>
    cases remote with
    | none => simp at h
    | some r => rfl
  | some d =>
    cases remote with
    | none => rfl
    | some r => simp only [baselessReading]; split <;> rfl

theorem baselessNewerDeviceRowWins (d r : Nat × Nat) (h : d.1 > r.1) :
    baselessReading (some d) (some r) = some d := by
  simp [baselessReading, h]

theorem baselessTiedOrNewerRemoteRowWins (d r : Nat × Nat) (h : ¬ d.1 > r.1) :
    baselessReading (some d) (some r) = some r := by
  simp [baselessReading, h]

theorem baselessMergeOfAgreeingSidesChangesNothing (row : Option (Nat × Nat)) :
    baselessReading row row = row := by
  cases row with
  | none => rfl
  | some r => simp [baselessReading]

-- The stated cost: a reading deleted elsewhere before this device held any
-- baseline comes back, once. From the next merge on there is a baseline.
theorem baselessMergeRevivesAnUnseenDeletion :
    baselessReading (some (1, 7)) none = some (1, 7) := rfl

-- The plan publishes when its rows differ from the remote's, or when this
-- device's settings win and differ.
def baselessNeedsPublish (rowsDiffer settingsLocal settingsDiffer : Bool) : Bool :=
  rowsDiffer || (settingsLocal && settingsDiffer)

theorem agreeingBaselessSidesNeedNoPublish (settingsLocal : Bool) :
    baselessNeedsPublish false settingsLocal false = false := by
  cases settingsLocal <;> rfl

theorem equalTimeDifferentSettingsConflict (time : Nat) :
    chooseWithoutBase time time false = .conflict := by
  simp [chooseWithoutBase]

theorem newerRemoteSettingsWinWithoutBase (deviceTime remoteTime : Nat)
    (sameSettings : Bool) (h : remoteTime > deviceTime) :
    chooseWithoutBase deviceTime remoteTime sameSettings = .remote := by
  have hne : deviceTime ≠ remoteTime := by omega
  simp [chooseWithoutBase, hne, h]

theorem newerDeviceSettingsWinWithoutBase (deviceTime remoteTime : Nat)
    (sameSettings : Bool) (h : deviceTime > remoteTime) :
    chooseWithoutBase deviceTime remoteTime sameSettings = .local := by
  have hne : deviceTime ≠ remoteTime := by omega
  have hnot : ¬ remoteTime > deviceTime := by omega
  simp [chooseWithoutBase, hne, hnot]

-- The Mac's highlight export may skip an empty set, and the pass carries on.
-- Any other export error reaches the pass, so the set is never recorded as
-- published.
inductive MacHighlightExport where
  | ready | empty | failed
  deriving DecidableEq, Repr

def macHighlightAllowsPublish : MacHighlightExport → Bool
  | .ready | .empty => true
  | .failed => false

theorem emptyMacHighlightSetMayBeSkipped :
    macHighlightAllowsPublish .empty = true := by
  rfl

theorem failedMacHighlightExportStopsPublish :
    macHighlightAllowsPublish .failed = false := by
  rfl

def oldMacHighlightAllowsPublish (_ : MacHighlightExport) : Bool := true

theorem swallowedMacHighlightFailureCouldPublish :
    oldMacHighlightAllowsPublish .failed = true := by
  rfl

-- iCloud offers no atomic conditional write, so a revision on the folder
-- provider is a content digest, assuming SHA-256 distinguishes the particular
-- bodies. A modification date alone could remain equal across different
-- writes.
def modificationDateToken (_body date : Nat) : Nat := date

theorem equalModificationDateCanHideChangedBody :
    modificationDateToken 1 10 = modificationDateToken 2 10 ∧ 1 ≠ 2 := by
  decide

-- Identity stands for a collision-free content digest in this finite model;
-- the Swift implementation computes SHA-256 and tests equal-date files.
def contentRevision (body : Nat) : Nat := body

theorem differentBodiesHaveDifferentContentRevisions (first second : Nat)
    (h : first ≠ second) : contentRevision first ≠ contentRevision second := by
  simpa [contentRevision] using h

def iCloudReadReady (unresolvedVersions : Bool) (body : Option Nat) : Option Nat :=
  if unresolvedVersions then none else body

theorem reportedICloudVersionConflictStopsRead (body : Option Nat) :
    iCloudReadReady true body = none := by
  simp [iCloudReadReady]

-- A coordinated iCloud read of revision 1 can still be followed by another
-- device's write before this client's unconditional upload. The later upload
-- then replaces that remote-only content. This is a verified limitation of
-- the provider path, not a guarantee supplied by the read.
def unconditionedSettingsWrite (_observedToken : Option Nat)
    (currentRemote : Nat × Nat) (localContent : Nat) : Nat × Nat :=
  (currentRemote.1 + 1, localContent)

theorem stableICloudReadDoesNotProtectLaterWrite :
    unconditionedSettingsWrite (some 1) (2, 99) 7 = (3, 7) := by
  decide

-- The shared preference ledger compares a field with the version this device
-- last applied. A local value change can be published when the remote revision
-- is unchanged; simultaneous different values require user resolution.
inductive PreferenceChoice where
  | local | remote | conflict
  deriving DecidableEq, Repr

-- Registered UserDefaults values are effective UI defaults, not explicit
-- local edits in the app's persistent domain.
def explicitPreferenceValue (stored _registered : Option Nat) : Option Nat :=
  stored

theorem registeredDefaultWithoutStoredPreferenceIsNotAnEdit
    (registered : Option Nat) :
    explicitPreferenceValue none registered = none := by
  rfl

def choosePreference (baseRevision remoteRevision : Option Nat)
    (baseValue localValue remoteValue : Option Nat) : PreferenceChoice :=
  if localValue != baseValue && remoteRevision != baseRevision &&
      localValue != remoteValue then .conflict
  else if localValue != baseValue && remoteRevision == baseRevision then .local
  else .remote

theorem independentLocalPreferenceWins (baseRevision : Option Nat)
    (baseValue localValue remoteValue : Option Nat)
    (h : localValue ≠ baseValue) :
    choosePreference baseRevision baseRevision baseValue localValue remoteValue = .local := by
  simp [choosePreference, h]

theorem independentRemotePreferenceWins (baseRevision remoteRevision : Option Nat)
    (baseValue remoteValue : Option Nat) :
    choosePreference baseRevision remoteRevision baseValue baseValue remoteValue = .remote := by
  simp [choosePreference]

theorem divergentPreferenceEditsConflict (baseRevision remoteRevision : Option Nat)
    (baseValue localValue remoteValue : Option Nat)
    (hLocal : localValue ≠ baseValue)
    (hRemote : remoteRevision ≠ baseRevision)
    (hDifferent : localValue ≠ remoteValue) :
    choosePreference baseRevision remoteRevision baseValue localValue remoteValue = .conflict := by
  simp [choosePreference, hLocal, hRemote, hDifferent]

theorem matchingPreferenceEditsConverge (baseRevision remoteRevision : Option Nat)
    (baseValue value : Option Nat)
    (hRemote : remoteRevision ≠ baseRevision) :
    choosePreference baseRevision remoteRevision baseValue value value = .remote := by
  simp [choosePreference, hRemote]

-- Both clients now use one source-keyed base store. When publication is
-- required, a failed write cannot advance the base for that source.
def preferenceBasesAfterPublish
    (bases : String → Option Nat) (source : String)
    (revision : Nat) (published : Bool) : String → Option Nat :=
  fun key => if published && key == source then some revision else bases key

theorem failedPreferencePublishKeepsEveryBase
    (bases : String → Option Nat) (source : String) (revision : Nat) :
    preferenceBasesAfterPublish bases source revision false = bases := by
  funext key
  simp [preferenceBasesAfterPublish]

theorem publishedPreferenceUpdatesItsSource
    (bases : String → Option Nat) (source : String) (revision : Nat) :
    preferenceBasesAfterPublish bases source revision true source = some revision := by
  simp [preferenceBasesAfterPublish]

theorem publishedPreferenceKeepsAnotherSource
    (bases : String → Option Nat) (source other : String) (revision : Nat)
    (different : other ≠ source) :
    preferenceBasesAfterPublish bases source revision true other = bases other := by
  simp [preferenceBasesAfterPublish, different]

def completed (settingsOK modulesOK uploadOK : Bool) : Bool :=
  settingsOK && modulesOK && uploadOK

theorem failedStageCannotComplete (s m u : Bool)
    (h : s = false ∨ m = false ∨ u = false) :
    completed s m u = false := by
  cases s <;> cases m <;> cases u <;> simp_all [completed]

-- The shared runner executes these stages in this order and exits on throw.
def runTrace (pullOK publishOK : Bool) : List Nat :=
  if !pullOK then [0]
  else if !publishOK then [0, 1]
  else [0, 1, 2]

theorem failedPullStopsBeforePublish (publishOK : Bool) :
    runTrace false publishOK = [0] := by
  simp [runTrace]

-- The shared runner checks task cancellation before each phase. Cancellation
-- cannot interrupt work already underway inside a platform callback.
def cancellableRunTrace
    (cancelBeforePull cancelAfterPull cancelAfterPublish pullOK publishOK : Bool) :
    List Nat :=
  if cancelBeforePull then []
  else if !pullOK || cancelAfterPull then [0]
  else if !publishOK || cancelAfterPublish then [0, 1]
  else [0, 1, 2]

theorem cancelledPullCannotReachPublish
    (cancelAfterPublish pullOK publishOK : Bool) :
    cancellableRunTrace false true cancelAfterPublish pullOK publishOK = [0] := by
  simp [cancellableRunTrace]

theorem cancelledPublishCannotRecordCompletion (publishOK : Bool) :
    cancellableRunTrace false false true true publishOK = [0, 1] := by
  simp [cancellableRunTrace]

theorem alreadyCancelledRunDoesNothing (pullOK publishOK : Bool) :
    cancellableRunTrace true false false pullOK publishOK = [] := by
  simp [cancellableRunTrace]

-- Both apps use the shared once gate for their optional initial sync. A
-- failed attempt is retryable; successful completion closes the gate.
def initialSyncCompletedAfterAttempt (completed succeeded : Bool) : Bool :=
  completed || succeeded

theorem failedInitialSyncCanRetry :
    initialSyncCompletedAfterAttempt false false = false := by
  rfl

theorem successfulInitialSyncClosesGate :
    initialSyncCompletedAfterAttempt false true = true := by
  rfl

theorem completedInitialSyncStaysComplete (succeeded : Bool) :
    initialSyncCompletedAfterAttempt true succeeded = true := by
  cases succeeded <;> rfl

def initialSyncCallerMayContinue (completed cancelled : Bool) : Bool :=
  completed && !cancelled

theorem cancelledInitialSyncWaiterCannotContinue (completed : Bool) :
    initialSyncCallerMayContinue completed true = false := by
  cases completed <;> rfl

-- The coordinator exposes a new endpoint or completion marker in memory
-- only after UserDatabase has persisted the same settings value.
def iosVisibleSettingsAfterPersist
    (current selected : Nat) (persistSucceeded : Bool) : Nat :=
  if persistSucceeded then selected else current

theorem failedIOSSettingsPersistKeepsVisibleChoice
    (current selected : Nat) :
    iosVisibleSettingsAfterPersist current selected false = current := by
  rfl

theorem successfulIOSSettingsPersistExposesChoice
    (current selected : Nat) :
    iosVisibleSettingsAfterPersist current selected true = selected := by
  rfl

-- A book identity row is insufficient for installation: the importer also
-- needs its parent columns and complete sections table.
def bookImportSchemaValid (parentColumns sectionsColumns : Bool) : Bool :=
  parentColumns && sectionsColumns

def bookInspectionAllows
    (requireImportSchema parentColumns sectionsColumns : Bool) : Bool :=
  !requireImportSchema || bookImportSchemaValid parentColumns sectionsColumns

theorem identityOnlyBookInspectionKeepsLegacySchema
    (parentColumns sectionsColumns : Bool) :
    bookInspectionAllows false parentColumns sectionsColumns = true := by
  simp [bookInspectionAllows]

theorem archiveBookInspectionRejectsMissingSections :
    bookInspectionAllows true true false = false := by
  rfl

-- A module read by its legacy layout must carry the columns its import reads
-- (the inspector's legacy fallback checks them). Identity-only inspection used
-- by other callers does not impose that stricter schema contract.
def importSchemaAllows (requireImportSchema : Bool) (requiredColumns : List Bool) : Bool :=
  !requireImportSchema || requiredColumns.all id

theorem identityOnlyModuleInspectionKeepsLegacySchema (columns : List Bool) :
    importSchemaAllows false columns = true := by
  simp [importSchemaAllows]

-- Compiled plans carry content columns but omit local installation fields.
-- An installation keeps its path, revision and timestamps itself, so those
-- columns are not an import requirement.
def planSourceUsable (contentColumns _localInstallColumns : Bool) : Bool :=
  contentColumns

theorem compiledPlanWithoutLocalColumnsCanImport :
    planSourceUsable true false = true := by
  rfl

theorem planMissingContentColumnsCannotImport (localColumns : Bool) :
    planSourceUsable false localColumns = false := by
  rfl

-- The shared module-folder listing removes directories and unsupported
-- filenames but keeps duplicate file observations. An absent folder is empty;
-- a listing failure remains an error that stops the pull.
structure ModuleFolderEntry where
  isDirectory : Bool
  supportedFilename : Bool
  deriving DecidableEq

def moduleFolderListing
    (response : Option (Option (List ModuleFolderEntry))) :
    Option (List ModuleFolderEntry) :=
  match response with
  | none => none
  | some none => some []
  | some (some entries) =>
      some (entries.filter fun entry => !entry.isDirectory && entry.supportedFilename)

theorem failedModuleFolderListingIsNotEmptySuccess :
    moduleFolderListing none = none := by rfl

theorem missingModuleFolderIsEmpty :
    moduleFolderListing (some none) = some [] := by rfl

theorem moduleFolderKeepsOnlySupportedFiles :
    moduleFolderListing (some (some [
      ⟨false, true⟩, ⟨true, true⟩, ⟨false, false⟩, ⟨false, true⟩
    ])) = some [⟨false, true⟩, ⟨false, true⟩] := by
  decide

-- Treating an unreadable iCloud directory as an empty successful listing
-- would allow publication. The adapter now throws so the pull stage fails.
theorem swallowedListingErrorCouldReachCompletion :
    runTrace true true = [0, 1, 2] ∧
    runTrace false true = [0] := by
  decide

theorem failedPublishStopsBeforeComplete :
    runTrace true false = [0, 1] := by
  simp [runTrace]

theorem successfulRunReachesComplete :
    runTrace true true = [0, 1, 2] := by
  simp [runTrace]

-- iOS's Switch Only operation persists the new provider configuration after
-- remote publication, then wipes local modules, then activates the provider.
-- Keeping the wipe in the pull stage would delete modules on publish failure.
def earlyBackendWipe (requested pullOK : Bool) : Bool := requested && pullOK

def deferredBackendWipe (requested pullOK publishOK persistOK : Bool) : Bool :=
  if 2 ∈ runTrace pullOK publishOK then requested && persistOK else false

theorem failedBackendPublishCannotWipe (requested persistOK : Bool) :
    deferredBackendWipe requested true false persistOK = false := by
  simp [deferredBackendWipe, runTrace]

theorem failedBackendPullCannotWipe (requested publishOK persistOK : Bool) :
    deferredBackendWipe requested false publishOK persistOK = false := by
  simp [deferredBackendWipe, runTrace]

theorem failedBackendPersistenceCannotWipe (requested pullOK publishOK : Bool) :
    deferredBackendWipe requested pullOK publishOK false = false := by
  cases pullOK <;> cases publishOK <;> simp [deferredBackendWipe, runTrace]

theorem successfulSwitchOnlyMayWipe :
    deferredBackendWipe true true true true = true := by
  simp [deferredBackendWipe, runTrace]

theorem earlyWipeLosesDataOnFailedPublish :
    earlyBackendWipe true true = true ∧
    deferredBackendWipe true true false true = false := by
  simp [earlyBackendWipe, deferredBackendWipe, runTrace]

def backendActivationOccurs (pullOK publishOK persistOK wipeRequested wipeOK : Bool) : Bool :=
  pullOK && publishOK && persistOK && (!wipeRequested || wipeOK)

theorem failedBackendWipeCannotActivate (pullOK publishOK persistOK : Bool) :
    backendActivationOccurs pullOK publishOK persistOK true false = false := by
  simp [backendActivationOccurs]

theorem successfulMigrationCanActivate (pullOK publishOK : Bool)
    (hPull : pullOK = true) (hPublish : publishOK = true) :
    backendActivationOccurs pullOK publishOK true false false = true := by
  simp [backendActivationOccurs, hPull, hPublish]

def localDataWiped (pullOK publishOK persistOK wipeOK : Bool) : Bool :=
  deferredBackendWipe true pullOK publishOK persistOK && wipeOK

theorem failedPersistenceLeavesLocalData (pullOK publishOK wipeOK : Bool) :
    localDataWiped pullOK publishOK false wipeOK = false := by
  simp [localDataWiped, failedBackendPersistenceCannotWipe]

def rollbackAttempted (pullOK publishOK persistOK wipeOK : Bool) : Bool :=
  deferredBackendWipe true pullOK publishOK persistOK && !wipeOK

theorem failedWipeRequestsBackendRollback :
    rollbackAttempted true true true false = true ∧
    backendActivationOccurs true true true true false = false := by
  simp [rollbackAttempted, deferredBackendWipe,
    backendActivationOccurs, runTrace]

-- The phone records the previous provider in its switch journal before the
-- provider database changes. The wipe's final transaction erases the rows, and
-- clearing the marker is a separate write after it, so a stop between the two
-- leaves rows erased with the marker still there. A remaining marker suspends
-- sync until the previous provider is restored.
def pendingBackendMarker (prepared markerCleared rollbackCleared : Bool) : Bool :=
  prepared && !markerCleared && !rollbackCleared

def newBackendAvailable (persisted rowsWiped markerPresent : Bool) : Bool :=
  persisted && rowsWiped && !markerPresent

theorem clearedMarkerIsNotPending (rollbackCleared : Bool) :
    pendingBackendMarker true true rollbackCleared = false := by
  simp [pendingBackendMarker]

theorem failedBackendWipeRetainsMarker :
    pendingBackendMarker true false false = true := by
  simp [pendingBackendMarker]

theorem pendingMarkerSuspendsNewBackend (persisted rowsWiped : Bool) :
    newBackendAvailable persisted rowsWiped true = false := by
  simp [newBackendAvailable]

theorem failedWipeCannotExposeNewBackend (persisted rollbackCleared : Bool) :
    newBackendAvailable persisted false
      (pendingBackendMarker true false rollbackCleared) = false := by
  simp [newBackendAvailable]

-- The switch in the order the phone runs it. A stop after any step leaves
-- the steps before it done. Moving the marker's clear before the final
-- transaction breaks the first and last theorems below.
inductive BackendSwitchStep where
  | journal | persist | forgetRecords | eraseLibrary | finalTransaction | clearMarker
  deriving DecidableEq, Repr

def backendSwitchSteps : List BackendSwitchStep :=
  [.journal, .persist, .forgetRecords, .eraseLibrary, .finalTransaction, .clearMarker]

def backendSwitchDone (stop : Nat) (step : BackendSwitchStep) : Bool :=
  (backendSwitchSteps.take stop).contains step

def backendMarkerAt (stop : Nat) : Bool :=
  pendingBackendMarker (backendSwitchDone stop .journal) (backendSwitchDone stop .clearMarker) false

def newBackendAt (stop : Nat) : Bool :=
  newBackendAvailable (backendSwitchDone stop .persist)
    (backendSwitchDone stop .finalTransaction) (backendMarkerAt stop)

-- Once the new provider is saved, a stop either leaves the marker for
-- recovery or comes after the rows are wiped.
theorem backendSwitchStopKeepsMarkerOrWipedRows :
    ∀ stop : Fin 7, backendSwitchDone stop.val .persist = true →
      backendMarkerAt stop.val = true ∨ backendSwitchDone stop.val .finalTransaction = true := by
  decide

theorem newBackendOnlyAfterTheWholeSwitch :
    ∀ stop : Fin 7, newBackendAt stop.val = true ↔ stop.val = 6 := by
  decide

theorem wipedRowsKeepMarkerUntilCleared :
    backendSwitchDone 5 .finalTransaction = true ∧ backendMarkerAt 5 = true ∧
      newBackendAt 5 = false := by
  decide

-- A resolved choice and any locally retained newer row need publication.
def pendingPublicationAfterMerge (previous localKept : Bool) : Bool :=
  previous || localKept

theorem locallyKeptRowRequiresPublication (previous : Bool) :
    pendingPublicationAfterMerge previous true = true := by
  simp [pendingPublicationAfterMerge]

-- The format model covers the canonical .lamp and legacy .json case. Swift
-- also ranks .db.zlib and .db between them.
inductive ModuleFormat where
  | lamp | json
  deriving DecidableEq

def selectModuleFormat
    (_installed : Option ModuleFormat) (hasLamp hasJSON : Bool) : Option ModuleFormat :=
  if hasLamp then some .lamp else if hasJSON then some .json else none

theorem canonicalFileWinsOverInstalledLegacy :
    selectModuleFormat (some .json) true true = some .lamp := by
  rfl

theorem freshModulePrefersCanonicalFile :
    selectModuleFormat none true true = some .lamp := by
  rfl

theorem legacyUsedWhenCanonicalMissing :
    selectModuleFormat (some .lamp) false true = some .json := by
  rfl

-- The format choice for one identity among a listing's files. Choosing a
-- canonical successor for one identity must not discard another identity's.
def selectModuleFormatForIdentity
    (identity : Nat) (files : List (Nat × ModuleFormat)) : Option ModuleFormat :=
  selectModuleFormat none
    (files.any fun file => if file.1 = identity ∧ file.2 = .lamp then true else false)
    (files.any fun file => if file.1 = identity ∧ file.2 = .json then true else false)

structure ModuleCandidate where
  identity : Nat
  format : ModuleFormat
  superseded : Bool
  deriving DecidableEq

def selectCurrentModuleFormatForIdentity
    (identity : Nat) (files : List ModuleCandidate) : Option ModuleFormat :=
  selectModuleFormatForIdentity identity
    ((files.filter fun file => !file.superseded).map fun file =>
      (file.identity, file.format))

theorem supersededCanonicalCannotHideActiveLegacy :
    selectCurrentModuleFormatForIdentity 1 [
      ⟨1, .lamp, true⟩, ⟨1, .json, false⟩
    ] = some .json := by
  decide

theorem whollySupersededIdentityUsesArchive :
    selectCurrentModuleFormatForIdentity 1 [
      ⟨1, .lamp, true⟩, ⟨1, .json, true⟩
    ] = none := by
  decide

-- After format ranking, both apps now take the first active occurrence of
-- that identity and format. The Swift selector also compares full paths.
def firstActiveCandidateIndex (identity : Nat) (format : ModuleFormat) :
    List ModuleCandidate → Nat → Option Nat
  | [], _ => none
  | candidate :: rest, index =>
      if candidate.identity == identity && candidate.format == format
          && !candidate.superseded then
        some index
      else firstActiveCandidateIndex identity format rest (index + 1)

def selectedCandidateIndexForIdentity
    (identity : Nat) (files : List ModuleCandidate) : Option Nat :=
  match selectCurrentModuleFormatForIdentity identity files with
  | none => none
  | some format => firstActiveCandidateIndex identity format files 0

theorem duplicateSupersededPathChoosesActiveOccurrence :
    selectedCandidateIndexForIdentity 1 [
      ⟨1, .lamp, true⟩, ⟨1, .lamp, false⟩, ⟨1, .lamp, false⟩
    ] = some 1 := by
  decide

def moduleNeedsImport
    (isNew samePath hasRemoteRevision sameRevision : Bool) : Bool :=
  isNew || !samePath || !hasRemoteRevision || !sameRevision

theorem changedModulePathRequiresImport
    (isNew hasRemoteRevision sameRevision : Bool) :
    moduleNeedsImport isNew false hasRemoteRevision sameRevision = true := by
  simp [moduleNeedsImport]

theorem unchangedModulePathAndRevisionMaySkip :
    moduleNeedsImport false true true true = false := by
  rfl

theorem missingRemoteRevisionRequiresImport
    (isNew samePath sameRevision : Bool) :
    moduleNeedsImport isNew samePath false sameRevision = true := by
  simp [moduleNeedsImport]

theorem weakETagCannotSkipModuleImport :
    moduleNeedsImport false true
      (strongETagBytes [87, 47, 34, 97, 34]) true = true := by
  decide

-- The module listing chooses which path to import. The saved revision must
-- come from the same GET as the imported bytes, or from those exact bytes for
-- iCloud. A listing revision may describe an earlier body.
def pairedModuleImport (_listedRevision : Option Nat)
    (getRevision getBody : Nat) : Nat × Nat :=
  (getRevision, getBody)

theorem changedModuleBetweenListAndGetUsesGetRevision
    (listed getRevision getBody : Nat) (different : listed ≠ getRevision) :
    (pairedModuleImport (some listed) getRevision getBody).1 ≠ listed := by
  simp [pairedModuleImport, Ne.symm different]

def contentModuleImport (body : Nat) : Nat × Nat := (body, body)

theorem iCloudModuleRevisionDescribesReadBody (body : Nat) :
    (contentModuleImport body).1 = (contentModuleImport body).2 := by
  rfl

inductive ModuleInspection where
  | matched | mismatched | missingIdentity | damaged
  deriving DecidableEq

def sqliteImportAllowed (canonical : Bool) (inspection : ModuleInspection) : Bool :=
  match inspection with
  | .matched => true
  | .missingIdentity => !canonical
  | .mismatched | .damaged => false

theorem canonicalModuleRequiresEmbeddedIdentity :
    sqliteImportAllowed true .missingIdentity = false := by
  rfl

theorem legacyModuleWithoutIdentityCanUseFilename :
    sqliteImportAllowed false .missingIdentity = true := by
  rfl

theorem damagedOrMismatchedSQLiteCannotReplace (canonical : Bool) :
    sqliteImportAllowed canonical .damaged = false ∧
    sqliteImportAllowed canonical .mismatched = false := by
  constructor <;> rfl

-- Shared remote inspection grants one canonical exception to old compact
-- highlight archives. A wrong declared kind or damaged body never falls back.
def remoteSQLiteImportAllowed
    (canonical compactHighlight schemaMatches : Bool)
    (inspection : ModuleInspection) : Bool :=
  match inspection with
  | .matched => true
  | .missingIdentity => (!canonical || compactHighlight) && schemaMatches
  | .mismatched | .damaged => false

theorem legacyCompactHighlightMayUseListedID :
    remoteSQLiteImportAllowed true true true .missingIdentity = true := by
  rfl

theorem canonicalOtherModuleNeedsStoredID :
    remoteSQLiteImportAllowed true false true .missingIdentity = false := by
  rfl

theorem unrelatedSchemaCannotUseLegacyFallback
    (canonical compactHighlight : Bool) :
    remoteSQLiteImportAllowed canonical compactHighlight false .missingIdentity = false := by
  simp [remoteSQLiteImportAllowed]

theorem wrongKindOrDamagedRemoteCannotFallBack
    (canonical compactHighlight schemaMatches : Bool) :
    remoteSQLiteImportAllowed canonical compactHighlight schemaMatches .mismatched = false ∧
    remoteSQLiteImportAllowed canonical compactHighlight schemaMatches .damaged = false := by
  constructor <;> rfl

-- A payload header alone cannot authorize copying rows with another owner.
-- The importer checks all present owner columns before any local replacement.
def ownedSQLiteRows (expected : Nat) (owners : List Nat) : Bool :=
  owners.all (· == expected)

def ownedSQLiteReplacement
    (expected : Nat) (owners : List Nat) (installed incoming : Nat) : Nat :=
  if ownedSQLiteRows expected owners then incoming else installed

theorem foreignSQLiteOwnerKeepsInstalled
    (expected foreign installed incoming : Nat) (different : foreign ≠ expected) :
    ownedSQLiteReplacement expected [expected, foreign] installed incoming = installed := by
  simp [ownedSQLiteReplacement, ownedSQLiteRows, different]

theorem ownedSQLiteRowsAllowReplacement (expected installed incoming : Nat) :
    ownedSQLiteReplacement expected [expected] installed incoming = incoming := by
  simp [ownedSQLiteReplacement, ownedSQLiteRows]

-- Compact highlight_meta.id names the set. New files carry their module ID in
-- module_format; legacy files use the known file path for that ID. The set ID
-- must not be promoted into a module identity during inspection.
def compactHighlightModuleID (header : Option Nat) (_setID : Nat) : Option Nat :=
  header

theorem compactHighlightSetIDCannotSupplyModuleID (setID : Nat) :
    compactHighlightModuleID none setID = none := by
  rfl

theorem canonicalHighlightUsesHeaderID (moduleID setID : Nat) :
    compactHighlightModuleID (some moduleID) setID = some moduleID := by
  rfl

-- Mac personal study import and shared full-highlight inspection prefer a
-- stored module owner over the temporary download filename when no header is
-- present. Compact highlights have neither and keep the caller's path ID.
def personalStudyModuleID
    (header metadata : Option Nat) (filenameID : Nat) : Nat :=
  match header with
  | some moduleID => moduleID
  | none => metadata.getD filenameID

theorem legacyPersonalStudyUsesMetadata
    (moduleID filenameID : Nat) :
    personalStudyModuleID none (some moduleID) filenameID = moduleID := by
  rfl

theorem compactHighlightUsesKnownFilename (filenameID : Nat) :
    personalStudyModuleID none none filenameID = filenameID := by
  rfl

def personalStudyArchiveImport
    (expected : Nat) (owners : List Nat) (installed incoming : Nat) : Nat :=
  ownedSQLiteReplacement expected owners installed incoming

theorem foreignPersonalStudyRowCannotMerge
    (expected foreign installed incoming : Nat) (different : foreign ≠ expected) :
    personalStudyArchiveImport expected [expected, foreign] installed incoming = installed := by
  simp [personalStudyArchiveImport, ownedSQLiteReplacement, ownedSQLiteRows, different]

-- Reconciling an editable module saves its metadata, merged entries and
-- conflict records in one database transaction.
structure EditableSyncState where
  revision : Nat
  rows : Nat
  conflicts : Nat
  publicationPending : Bool
  deriving DecidableEq, Repr

def editableCommit
    (installed : EditableSyncState) (prepared : Option EditableSyncState) :
    EditableSyncState :=
  prepared.getD installed

theorem failedEditableMergePreservesWholeState
    (installed : EditableSyncState) :
    editableCommit installed none = installed := by
  rfl

-- The Mac writes the settings a pass brings down through a journal kept with
-- the library: staged first, then applied to UserDefaults and cleared. A crash
-- between the two leaves the journal, and the next launch or pass replays it.
-- Staging refuses when the live settings moved after the plan was made, so a
-- preference changed during the pass is never reverted by a plan made before
-- it. A distinct edit after staging blocks replay instead of being overwritten.
structure MacJournalState where
  settings : Nat
  pending : Option (Nat × Nat)
  deriving DecidableEq, Repr

def stageMacSettings (state : MacJournalState) (baseline planned : Nat) :
    Option MacJournalState :=
  if state.settings == baseline then some { state with pending := some (baseline, planned) }
  else none

def recoverMacSettings (state : MacJournalState) : Option MacJournalState :=
  match state.pending with
  | none => some state
  | some (baseline, prepared) =>
      if state.settings == baseline || state.settings == prepared then
        some { state with settings := prepared, pending := none }
      else none

theorem aSettingChangedDuringThePassIsNeverReverted
    (state : MacJournalState) (baseline planned : Nat) (moved : state.settings ≠ baseline) :
    stageMacSettings state baseline planned = none := by
  simp [stageMacSettings, moved]

theorem stagedMacSettingsKeepTheJournal (state : MacJournalState) (planned : Nat) :
    stageMacSettings state state.settings planned =
      some { state with pending := some (state.settings, planned) } := by
  simp [stageMacSettings]

theorem pendingMacSettingsReplayCompletesPull (settings planned : Nat) :
    recoverMacSettings { settings := settings, pending := some (settings, planned) } =
      some { settings := planned, pending := none } := by
  simp [recoverMacSettings]

theorem distinctMacSettingsEditBlocksReplay
    (baseline prepared changed : Nat)
    (notBase : changed ≠ baseline) (notPrepared : changed ≠ prepared) :
    recoverMacSettings { settings := changed, pending := some (baseline, prepared) } = none := by
  simp [recoverMacSettings, notBase, notPrepared]

-- UserDefaults may contain a mixture of old and planned values after a crash
-- inside the per-key write loop. Each key, including an absent value, is
-- checked independently before any remaining writes are replayed.
structure MacSettingJournalKey where
  baseline : Option Nat
  planned : Option Nat
  current : Option Nat
  deriving DecidableEq

def macSettingKeysReplayable (keys : List MacSettingJournalKey) : Bool :=
  keys.all fun key => key.current == key.baseline || key.current == key.planned

def recoverMacSettingKeys (keys : List MacSettingJournalKey) :
    Option (List (Option Nat)) :=
  if macSettingKeysReplayable keys then some (keys.map (·.planned)) else none

theorem mixedMacSettingsReplayToWholePlan :
    recoverMacSettingKeys [
      ⟨some 16, some 19, some 19⟩,
      ⟨some 12, some 14, some 12⟩,
      ⟨some 1, none, some 1⟩
    ] = some [some 19, some 14, none] := by
  decide

theorem unrelatedMacSettingBlocksWholeReplay :
    recoverMacSettingKeys [
      ⟨some 16, some 19, some 19⟩,
      ⟨some 12, some 14, some 22⟩
    ] = none := by
  decide

theorem replayableMacSettingsReachPlannedValues
    (keys : List MacSettingJournalKey)
    (allowed : macSettingKeysReplayable keys = true) :
    recoverMacSettingKeys keys = some (keys.map (·.planned)) := by
  simp [recoverMacSettingKeys, allowed]

def mediaBatchComplete (referencesAndTransfers : List Bool) : Bool :=
  referencesAndTransfers.all id

theorem failedMediaTransferBlocksCompletion (before after : List Bool) :
    mediaBatchComplete (before ++ [false] ++ after) = false := by
  simp [mediaBatchComplete, List.all_append]

def coordinatedGenericFileWriteAllowed
    (expected observed : Option Nat) (placeholderVisible : Bool) : Bool :=
  !placeholderVisible && expected == observed

theorem hiddenRemotePlaceholderStopsCreate :
    coordinatedGenericFileWriteAllowed none none true = false := by
  simp [coordinatedGenericFileWriteAllowed]

theorem changedMediaBodyStopsCoordinatedWrite
    (expected observed : Option Nat) (different : expected ≠ observed) :
    coordinatedGenericFileWriteAllowed expected observed false = false := by
  simp [coordinatedGenericFileWriteAllowed, different]

-- Archive capture keeps hidden media attachments because published devotional
-- content may reference them. Hidden files elsewhere remain excluded. A
-- visible media symlink cannot be silently omitted from a complete snapshot.
inductive ArchiveCaptureChoice where
  | include | skip | reject
  deriving DecidableEq

def archiveCaptureChoice
    (isMedia hidden symlink : Bool) : ArchiveCaptureChoice :=
  if hidden && !isMedia then .skip
  else if symlink then .reject
  else .include

theorem hiddenMediaAttachmentIsIncluded :
    archiveCaptureChoice true true false = .include := by
  rfl

theorem hiddenNonMediaFileIsSkipped (symlink : Bool) :
    archiveCaptureChoice false true symlink = .skip := by
  cases symlink <;> rfl

theorem mediaSymlinkStopsArchiveCapture (hidden : Bool) :
    archiveCaptureChoice true hidden true = .reject := by
  cases hidden <;> rfl

def mediaImportChoice (symlink : Bool) : ArchiveCaptureChoice :=
  if symlink then .reject else .include

theorem hiddenMediaAttachmentSurvivesPortableRoundTrip :
    archiveCaptureChoice true true false = .include ∧
      mediaImportChoice false = .include := by
  exact ⟨rfl, rfl⟩

theorem mediaSymlinkStopsPortableImport :
    mediaImportChoice true = .reject := by
  rfl

inductive PortableDevotionalContentShape where
  | plainParagraph | richBlocks
  deriving DecidableEq

def compatibleDevotionalContent
    (shape : PortableDevotionalContentShape) (original markdown : Nat) : Nat :=
  if shape == .plainParagraph then markdown else original

theorem richDevotionalBlocksKeepTheirContent (original markdown : Nat) :
    compatibleDevotionalContent .richBlocks original markdown = original := by
  rfl

def mediaMetadataAfterBridge (existing generated : List Nat) : List Nat :=
  existing ++ generated.filter (fun id => !existing.contains id)

theorem existingMediaMetadataIsPreserved (existing generated : List Nat) :
    (mediaMetadataAfterBridge existing generated).take existing.length = existing := by
  simp [mediaMetadataAfterBridge]

def portableMediaMayCommit (allReferencedPresent copiesSucceeded : Bool) : Bool :=
  allReferencedPresent && copiesSucceeded

theorem missingPortableAttachmentStopsCommit (copiesSucceeded : Bool) :
    portableMediaMayCommit false copiesSucceeded = false := by
  rfl

theorem failedPortableMediaCopyStopsCommit (allReferencedPresent : Bool) :
    portableMediaMayCommit allReferencedPresent false = false := by
  cases allReferencedPresent <;> rfl

def macMediaMetadataAfterImport
    (stored incoming : Option Nat) : Option Nat :=
  match stored, incoming with
  | none, some value => some value
  | some value, none => some value
  | _, _ => stored

theorem macImportEnrichesMissingMetadata (value : Nat) :
    macMediaMetadataAfterImport none (some value) = some value := by
  rfl

theorem macImportKeepsRicherMetadataWhenIncomingOmitsIt (value : Nat) :
    macMediaMetadataAfterImport (some value) none = some value := by
  rfl

def macStructuredContentAfterSave
    (stored incoming : Option Nat) (bodyUnchanged : Bool) : Option Nat :=
  match incoming with
  | some content => some content
  | none => if bodyUnchanged then stored else none

theorem macMetadataEditKeepsStructuredBlocks (blocks : Nat) :
    macStructuredContentAfterSave (some blocks) none true = some blocks := by
  rfl

theorem macChangedBodyDoesNotReuseOldBlocks (blocks : Nat) :
    macStructuredContentAfterSave (some blocks) none false = none := by
  rfl

-- The Mac editor now supplies revised rich JSON for a body edit. Its shared
-- block merger keeps the opaque fields of an unchanged block, and updates
-- only the rendered field of a same-shape changed block. This abstracts the
-- Swift JSON parser and block alignment, which are exercised in Swift tests.
structure RichDevotionalBlock where
  rendered : Nat
  unknown : Nat
  deriving DecidableEq

def reviseRichDevotionalBlock
    (original : RichDevotionalBlock) (edited : Nat) : RichDevotionalBlock :=
  if original.rendered == edited then original
  else { original with rendered := edited }

theorem unchangedRichDevotionalBlockIsExact (original : RichDevotionalBlock) :
    reviseRichDevotionalBlock original original.rendered = original := by
  simp [reviseRichDevotionalBlock]

theorem editedRichDevotionalBlockKeepsOpaqueFields
    (original : RichDevotionalBlock) (edited : Nat) :
    (reviseRichDevotionalBlock original edited).unknown = original.unknown := by
  by_cases h : original.rendered = edited
  · simp [reviseRichDevotionalBlock, h]
  · simp [reviseRichDevotionalBlock, h]

theorem editedRichDevotionalBlockUsesNewBody
    (original : RichDevotionalBlock) (edited : Nat) :
    (reviseRichDevotionalBlock original edited).rendered = edited := by
  by_cases h : original.rendered = edited
  · simp [reviseRichDevotionalBlock, h]
  · simp [reviseRichDevotionalBlock, h]

-- Outline reconstruction may change a matched section's title and depth.
-- Its identity and opaque fields belong to the section, not its old position.
-- Swift tests exercise the title/body matching and tree construction.
structure RichDevotionalSection where
  title : Nat
  level : Nat
  identity : Nat
  unknown : Nat
  deriving DecidableEq

def reviseRichDevotionalSection
    (original : RichDevotionalSection) (title level : Nat) : RichDevotionalSection :=
  { original with title := title, level := level }

theorem movedRichSectionKeepsIdentity
    (original : RichDevotionalSection) (title level : Nat) :
    (reviseRichDevotionalSection original title level).identity = original.identity := by
  rfl

theorem movedRichSectionKeepsOpaqueFields
    (original : RichDevotionalSection) (title level : Nat) :
    (reviseRichDevotionalSection original title level).unknown = original.unknown := by
  rfl

structure RichDevotionalOutline where
  rootUnknown : Nat
  sections : List RichDevotionalSection

def reviseRichDevotionalOutline
    (original : RichDevotionalOutline) (sections : List RichDevotionalSection) :
    RichDevotionalOutline :=
  { original with sections := sections }

theorem changedRichOutlineKeepsRootFields
    (original : RichDevotionalOutline) (sections : List RichDevotionalSection) :
    (reviseRichDevotionalOutline original sections).rootUnknown = original.rootUnknown := by
  rfl

-- Both editors use the shared block parser. iOS keeps authored Markdown for
-- plain drafts and saves revised JSON when its source was a rich block tree.
def devotionalStoredBody (richSource : Bool) (revisedBlocks markdown : Nat) : Nat :=
  if richSource then revisedBlocks else markdown

theorem iosRichEditStoresRevisedBlocks (revisedBlocks markdown : Nat) :
    devotionalStoredBody true revisedBlocks markdown = revisedBlocks := by
  rfl

theorem iosPlainEditKeepsAuthoredMarkdown (revisedBlocks markdown : Nat) :
    devotionalStoredBody false revisedBlocks markdown = markdown := by
  rfl

-- A body beginning with `[` or `{` is only rich JSON when it has the expected
-- content schema and decodes successfully. Its first character is irrelevant.
def decodedDevotionalBlocks (hasSchema decodeSucceeded : Bool) : Bool :=
  hasSchema && decodeSucceeded

theorem bracketedMarkdownWithoutBlockSchemaKeepsMarkdown (decodeSucceeded : Bool) :
    decodedDevotionalBlocks false decodeSucceeded = false := by
  cases decodeSucceeded <;> rfl

-- What became of each picture or recording an arriving file names. Only a
-- file the server doesn't have, by its own listing, lets the words in
-- without it. It stays named, and later passes ask for it again.
inductive MediaArrival where
  | copied | notOnServer | failed
  deriving DecidableEq

def referencedMediaPhaseComplete (files : List MediaArrival) : Bool :=
  files.all (· != .failed)

theorem failedMediaStopsAnArrival (before after : List MediaArrival) :
    referencedMediaPhaseComplete (before ++ [.failed] ++ after) = false := by
  simp [referencedMediaPhaseComplete, List.all_append]

theorem mediaTheServerLacksChangesNoAnswer (before after : List MediaArrival) :
    referencedMediaPhaseComplete (before ++ [.notOnServer] ++ after) =
      referencedMediaPhaseComplete (before ++ after) := by
  have passed : (MediaArrival.notOnServer != .failed) = true := by decide
  simp [referencedMediaPhaseComplete, List.all_append, passed]

-- The folder publisher writes a sidecar containing the complete old and
-- intended new content signatures before changing any payload file. Capture
-- accepts only one of those whole signatures, including the case where all
-- payloads were written but the final sidecar update did not finish.
def folderSealAccepts
    (committed : List Nat) (pending : Option (List Nat)) (observed : List Nat) : Bool :=
  observed == committed || pending == some observed

theorem pendingFolderSealAcceptsOld (old next : List Nat) :
    folderSealAccepts old (some next) old = true := by
  simp [folderSealAccepts]

theorem pendingFolderSealAcceptsCompleteNew (old next : List Nat) :
    folderSealAccepts old (some next) next = true := by
  simp [folderSealAccepts]

theorem mixedFolderSnapshotIsRejected
    (old next mixed : List Nat) (notOld : mixed ≠ old) (notNew : mixed ≠ next) :
    folderSealAccepts old (some next) mixed = false := by
  have nextNotMixed : next ≠ mixed := Ne.symm notNew
  simp [folderSealAccepts, notOld, nextNotMixed]

theorem committedFolderSealRejectsLaterEdit
    (committed changed : List Nat) (different : changed ≠ committed) :
    folderSealAccepts committed none changed = false := by
  simp [folderSealAccepts, different]

/-! ## Disagreements set aside

Since 15 October a sync run no longer stops on an equal-time disagreement over
a note or a writing. `LampLibrary`'s personal import keeps this device's copy,
stashes the other device's copy until someone chooses or the copies come to
agree, and carries on with the rest. An import someone asked for still stops
because someone is there to tell. Choosing later saves the kept copy past
both, by `saveStamp` over the later of the two seconds, so neither device
raises the same disagreement again (`resolvedChoiceWinsWhereItWasMade`,
`resolvedChoiceWinsOnTheOtherDevice`, after the save stamp below). -/

inductive ImportOutcome where
  | keepLocal | takeIncoming | setAside | stop
  deriving DecidableEq, Repr

-- `neverSent`: sync has been holding this device's words back, and they
-- differ. Nobody who saved a later copy had seen them.
def portableImportOutcome (forSync : Bool) (current incoming : Int)
    (sameContent : Bool) (neverSent : Bool := false) : ImportOutcome :=
  match decide current incoming sameContent with
  | .incoming => if forSync && neverSent then .setAside else .takeIncoming
  | .local => .keepLocal
  | .conflict => if forSync then .setAside else .stop

-- A writing with a picture link that leads nowhere can't go out. The file
-- carries the server's own row for it, or none if the server has none. A row
-- is its save second and its content.
def publishedWritingRow (goesOut : Bool) (here : Int × Nat) (server : Option (Int × Nat)) :
    Option (Int × Nat) :=
  if goesOut then some here else server

theorem aHeldWritingChangesNothingOnTheServer (here : Int × Nat) (server : Option (Int × Nat)) :
    publishedWritingRow false here server = server := by
  rfl

theorem theRowLeftBehindNeverReplacesTheWordsHere
    (here server : Int × Nat) (same : Bool) (earlier : server.1 < here.1) :
    portableImportOutcome true here.1 server.1 same = .keepLocal := by
  have h : ¬ here.1 < server.1 := by omega
  simp [portableImportOutcome, decide, h, earlier]

theorem wordsHeldBackAreNeverReplaced (current incoming : Int) :
    portableImportOutcome true current incoming false true ≠ .takeIncoming := by
  unfold portableImportOutcome
  split <;> simp

-- A deletion in the ledger takes the copy here only if whoever deleted the
-- writing could have seen these words.
def ledgerTakesWriting (deleted neverSent : Bool) : Bool := deleted && !neverSent

theorem aDeletionElsewhereLeavesWordsHeldBack (deleted : Bool) :
    ledgerTakesWriting deleted true = false := by
  simp [ledgerTakesWriting]

theorem aDeletionTakesWordsTheServerHas : ledgerTakesWriting true false = true := rfl

-- Words that can't go out are told so by a pass's export (`recorded`), and a
-- deletion can arrive before any export has met them. Each side's ledger
-- names the writing's last save there, read before the two are joined. The
-- answer is recorded at every join, whether or not a deletion came with it.
def wordsNeverSent (recorded goesOut : Bool) (savedHere savedThere : Option Nat) : Bool :=
  recorded || (!goesOut && savedHere != savedThere)

theorem aDeletionLeavesWordsItNeverSaw (deleted : Bool) (here there : Option Nat) (different : here ≠ there) :
    ledgerTakesWriting deleted (wordsNeverSent false false here there) = false := by
  simp [ledgerTakesWriting, wordsNeverSent, different]

theorem aDeletionTakesARowPassedOn (saved : Option Nat) :
    ledgerTakesWriting true (wordsNeverSent false false saved saved) = true := by
  simp [ledgerTakesWriting, wordsNeverSent]

theorem aDeletionTakesAnEditThatCouldHaveGoneOut (here there : Option Nat) :
    ledgerTakesWriting true (wordsNeverSent false true here there) = true := by
  simp [ledgerTakesWriting, wordsNeverSent]

-- Rows are repeated only from the revision the upload is to replace, or
-- from the very bytes last agreed.
def repeatsServerRows (read agreed : Option Nat) (sameBytes : Bool) : Bool :=
  read.isSome && read == agreed || sameBytes

theorem anOutOfDateReadIsNeverRepeated (read agreed : Option Nat) (different : read ≠ agreed) :
    repeatsServerRows read agreed false = false := by
  simp [repeatsServerRows, different]

-- Whether an export repeats rows not merged here, or leaves them out, over
-- other words here (`waits`).
def repeatsUnmergedRows (waits : Bool) (read agreed : Option Nat) (sameBytes : Bool) : Bool :=
  waits && !repeatsServerRows read agreed sameBytes

theorem syncImportNeverStops (current incoming : Int) (same : Bool) :
    portableImportOutcome true current incoming same ≠ .stop := by
  unfold portableImportOutcome
  split <;> simp

theorem syncSetsEqualTimeDisagreementAside (t : Int) :
    portableImportOutcome true t t false = .setAside := by
  simp [portableImportOutcome, decide]

theorem requestedImportStopsOnDisagreement (t : Int) :
    portableImportOutcome false t t false = .stop := by
  simp [portableImportOutcome, decide]

theorem matchingContentIsNeverSetAside (forSync : Bool) (current incoming : Int) :
    portableImportOutcome forSync current incoming true ≠ .setAside := by
  by_cases h : current < incoming
  · simp [portableImportOutcome, decide, h]
  · by_cases k : incoming < current <;> simp [portableImportOutcome, decide, h, k]

theorem setAsideNeverTakesTheIncomingCopy (current incoming : Int) (same : Bool) :
    portableImportOutcome true current incoming same = .setAside →
    decide current incoming same = .conflict := by
  unfold portableImportOutcome
  split <;> simp_all

-- A sync import taking a later save of the live copy can recognise a
-- choice made elsewhere only while the live copy still dates from the tie.
def staleSetAside (sameAsLive : Bool) (live stashed incoming : Int) : Bool :=
  if sameAsLive ∧ live = stashed ∧ live < incoming then true else false

theorem anUnansweredTieWaits (t : Int) :
    staleSetAside true t t t = false := by
  simp [staleSetAside]

theorem anEditHereKeepsTheSetAside (live stashed incoming : Int) (h : live ≠ stashed) :
    staleSetAside true live stashed incoming = false := by
  simp [staleSetAside, h]

theorem aDifferentLaterCopyKeepsTheSetAside (live stashed incoming : Int) :
    staleSetAside false live stashed incoming = false := by
  simp [staleSetAside]

/-! ## Preferences: disputes set aside, first meetings

`LampSharedPreferenceLedger.merge` returns what to publish, what to apply and
what to remember as agreed. A field both devices changed differently is set
aside: the server keeps its value, so the other device's edit survives; this
device keeps what its user set; the baseline keeps what the two last agreed, so
the dispute shows again until they hold one value. With no baseline at all the
two have never met: the server's value stands, and a value only this device
holds is contributed. `choosePreference` above is the per-field classification
when a baseline exists. -/

structure PrefField where
  value : Option Nat
  revision : Nat
  deriving DecidableEq, Repr

structure PreferenceOutcome where
  published : Option PrefField
  applies : Bool
  baseline : Option PrefField
  disputed : Bool
  deriving DecidableEq, Repr

-- `fresh` is the new revision Swift mints for a value this device publishes.
def preferenceMerge (hasBase : Bool) (previous remote : Option PrefField)
    (localValue : Option Nat) (fresh : Nat) : PreferenceOutcome :=
  let incoming := remote <|> previous
  if !hasBase then
    let published := match incoming, localValue with
      | none, some v => some ⟨some v, fresh⟩
      | i, _ => i
    ⟨published, true, published, false⟩
  else
    let localChanged := localValue != previous.bind (·.value)
    let remoteChanged := incoming.map (·.revision) != previous.map (·.revision)
    if localChanged && remoteChanged && localValue != incoming.bind (·.value) then
      ⟨incoming, false, previous, true⟩
    else if localChanged && !remoteChanged then
      let mine := some ⟨localValue, fresh⟩
      ⟨mine, true, mine, false⟩
    else
      ⟨incoming, true, incoming, false⟩

theorem disputedPreferenceKeepsTheServersValue
    (previous remote : Option PrefField) (localValue : Option Nat) (fresh : Nat)
    (h : (preferenceMerge true previous remote localValue fresh).disputed = true) :
    (preferenceMerge true previous remote localValue fresh).published = (remote <|> previous) ∧
    (preferenceMerge true previous remote localValue fresh).applies = false ∧
    (preferenceMerge true previous remote localValue fresh).baseline = previous := by
  unfold preferenceMerge at *
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte] at *
  split at h
  · simp_all
  · split at h <;> simp at h

theorem agreeingPreferenceIsNeverDisputed
    (previous remote : Option PrefField) (fresh : Nat)
    (value : Option Nat) (h : value = (remote <|> previous).bind (·.value)) :
    (preferenceMerge true previous remote value fresh).disputed = false := by
  unfold preferenceMerge
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split
  · next hd => simp_all
  · split <;> rfl

theorem firstMeetingNeverDisputes
    (previous remote : Option PrefField) (localValue : Option Nat) (fresh : Nat) :
    (preferenceMerge false previous remote localValue fresh).disputed = false := by
  simp [preferenceMerge]

theorem firstMeetingKeepsTheServersValue
    (field : PrefField) (localValue : Option Nat) (fresh : Nat) :
    (preferenceMerge false none (some field) localValue fresh).published = some field := by
  cases localValue <;> rfl

theorem firstMeetingContributesALocalOnlyValue (value fresh : Nat) :
    (preferenceMerge false none none (some value) fresh).published =
      some ⟨some value, fresh⟩ := rfl

theorem disputePersistsWhileTheValuesDiffer :
    (preferenceMerge true (some ⟨some 1, 10⟩) (some ⟨some 2, 11⟩) (some 3) 12).disputed = true ∧
    (preferenceMerge true (some ⟨some 1, 10⟩) (some ⟨some 2, 11⟩) (some 3) 12).baseline =
      some ⟨some 1, 10⟩ := by
  decide

/-! ## Deletion ledgers

Personal content (`LampPersonalDeletionLedger`), slide decks
(`LampPresentationDeckDeletionLedger`) and workspace files (macOS
`WorkspaceSyncLedger`) keep ledgers of one shape: per item, the latest recorded
save and the latest recorded deletion. Two ledgers merge by keeping the later
of each, which is what the SQL upsert in `mergePersonalDeletionLedger` does.
An item is deleted when its deletion is no earlier than the later of its
recorded save and the copy in hand; an equal time favours the deletion.
Absent times read as zero, as Swift's `Int64.min` stand-in does. -/

def later : Option Nat → Option Nat → Option Nat
  | some a, some b => some (max a b)
  | some a, none => some a
  | none, b => b

theorem later_comm (a b : Option Nat) : later a b = later b a := by
  cases a <;> cases b <;> simp [later, Nat.max_comm]

theorem later_assoc (a b c : Option Nat) :
    later (later a b) c = later a (later b c) := by
  cases a <;> cases b <;> cases c <;> simp [later, Nat.max_assoc]

theorem later_idem (a : Option Nat) : later a a = a := by
  cases a <;> simp [later]

structure Tombstone where
  presentSince : Option Nat
  deletedAt : Option Nat
  deriving DecidableEq, Repr

def mergeTombstone (a b : Tombstone) : Tombstone :=
  ⟨later a.presentSince b.presentSince, later a.deletedAt b.deletedAt⟩

def tombstoneDeletes (t : Tombstone) (copyModified : Option Nat) : Bool :=
  match t.deletedAt with
  | none => false
  | some d => Decidable.decide ((later t.presentSince copyModified).getD 0 ≤ d)

theorem mergeTombstone_comm (a b : Tombstone) :
    mergeTombstone a b = mergeTombstone b a := by
  simp [mergeTombstone, later_comm]

theorem mergeTombstone_assoc (a b c : Tombstone) :
    mergeTombstone (mergeTombstone a b) c = mergeTombstone a (mergeTombstone b c) := by
  simp [mergeTombstone, later_assoc]

theorem mergeTombstone_idem (a : Tombstone) : mergeTombstone a a = a := by
  simp [mergeTombstone, later_idem]

-- Whatever order two devices exchange ledgers in, they reach one verdict.
theorem exchangedLedgersAgree (a b : Tombstone) (copy : Option Nat) :
    tombstoneDeletes (mergeTombstone a b) copy = tombstoneDeletes (mergeTombstone b a) copy := by
  rw [mergeTombstone_comm]

theorem noDeletionNeverDeletes (presentSince copy : Option Nat) :
    tombstoneDeletes ⟨presentSince, none⟩ copy = false := rfl

theorem deletionAfterLastSaveDeletes (saved deleted : Nat) (h : saved ≤ deleted) :
    tombstoneDeletes ⟨some saved, some deleted⟩ none = true := by
  simp [tombstoneDeletes, later, h]

theorem editAfterDeletionSurvives (presentSince : Option Nat) (deleted edited : Nat)
    (h : deleted < edited) :
    tombstoneDeletes ⟨presentSince, some deleted⟩ (some edited) = false := by
  show Decidable.decide ((later presentSince (some edited)).getD 0 ≤ deleted) = false
  apply decide_eq_false
  cases presentSince with
  | none => simp [later]; omega
  | some p => simp [later]; omega

theorem saveAfterDeletionSurvives (saved deleted : Nat) (h : deleted < saved) :
    tombstoneDeletes ⟨some saved, some deleted⟩ none = false := by
  show Decidable.decide ((later (some saved) none).getD 0 ≤ deleted) = false
  apply decide_eq_false
  simp [later]; omega

theorem equalTimeFavoursDeletion (t : Nat) :
    tombstoneDeletes ⟨some t, some t⟩ (some t) = true := by
  simp [tombstoneDeletes, later]

/- An inventory dates a source discovered after known absence.
A first inventory has that evidence only where this device removed the
source. Times here have a representable successor. -/
inductive SourceArrival where
  | discovered | first (removedHere : Bool) | downloaded

def sourceAttachment (arrival : SourceArrival) (now : Nat) (t : Tombstone) : Tombstone :=
  match arrival with
  | .downloaded | .first false => t
  | .discovered | .first true =>
    let floor := (t.deletedAt.map Nat.succ).getD 0
    ⟨some (max (t.presentSince.getD 0) (max now floor)), t.deletedAt⟩

theorem reattachmentSurvives (p : Option Nat) (now d : Nat) (copy : Option Nat) :
    tombstoneDeletes (sourceAttachment .discovered now ⟨p, some d⟩) copy = false := by
  cases copy <;> simp only [sourceAttachment, tombstoneDeletes, later, Option.map, Option.getD] <;>
    apply decide_eq_false <;> omega

theorem aReturnAfterLocalRemovalCounts (now : Nat) (t : Tombstone) :
    sourceAttachment (.first true) now t = sourceAttachment .discovered now t := rfl

theorem firstInventoryKeepsPresence (now : Nat) (t : Tombstone) :
    sourceAttachment (.first false) now t = t := rfl

theorem downloadKeepsPresence (now : Nat) (t : Tombstone) :
    sourceAttachment .downloaded now t = t := rfl

/-! #### A copy whose time is known only to the second

The personal ledger keeps `presentSince` and `deletedAt` in **milliseconds**,
and the item's own modification time comes from the file in **seconds**. So
the two are not comparable as they stand. Multiplying the seconds by a
thousand silently reads the copy as having been saved at the *start* of its
second, which lets a deletion recorded earlier in that same second win over a
later save — an earlier deletion beating a later edit, purely from the
rounding.

The copy was saved somewhere inside that second, and nothing in the file says
where. So a deletion is known to be later only once the second has passed.
That errs towards keeping the copy, which is the side to err on: a note kept
that should have gone can be deleted again, and a note deleted that should
have been kept is gone.
-/

def tombstoneDeletesSecondsCopy (t : Tombstone) (copySeconds : Option Nat) : Bool :=
  match copySeconds with
  | none => tombstoneDeletes t none
  | some s =>
    match t.presentSince with
    -- A presence at or after the start of that second is the record of
    -- that very save: exact, so compared exactly.
    | some p => if s * 1000 ≤ p then tombstoneDeletes ⟨some p, t.deletedAt⟩ none
                else tombstoneDeletes t (some ((s + 1) * 1000))
    -- Nothing exact to go on, so the end of the second is assumed.
    | none => tombstoneDeletes t (some ((s + 1) * 1000))

-- Where the ledger recorded the save itself, a deletion after it counts,
-- even inside the same second. Without this a note deleted moments after
-- it was written came back on every device, for good.
theorem anExactSaveIsComparedExactly (s p d : Nat) (hp : s * 1000 ≤ p) (h : p ≤ d) :
    tombstoneDeletesSecondsCopy ⟨some p, some d⟩ (some s) = true := by
  simp [tombstoneDeletesSecondsCopy, hp, tombstoneDeletes, later, h]

-- And a deletion before that exact save still loses to it.
theorem anExactSaveBeatsAnEarlierDeletion (s p d : Nat) (hp : s * 1000 ≤ p) (h : d < p) :
    tombstoneDeletesSecondsCopy ⟨some p, some d⟩ (some s) = false := by
  simp only [tombstoneDeletesSecondsCopy]
  split
  case isTrue =>
    show Decidable.decide ((later (some p) none).getD 0 ≤ d) = false
    apply decide_eq_false
    simp [later]; omega
  case isFalse notExact => exact absurd hp notExact

-- With nothing exact recorded, a deletion anywhere inside the second the
-- copy was saved in leaves it alone, including one recorded before it.
theorem deletionInsideTheSavesSecondKeepsTheCopy (s ms : Nat) (h : ms < 1000) :
    tombstoneDeletesSecondsCopy ⟨none, some (s * 1000 + ms)⟩ (some s) = false := by
  show Decidable.decide ((later none (some ((s + 1) * 1000))).getD 0 ≤ s * 1000 + ms) = false
  apply decide_eq_false
  simp [later]; omega

-- Once the second has passed, it deletes.
theorem deletionAfterTheSavesSecondDeletes (s : Nat) :
    tombstoneDeletesSecondsCopy ⟨none, some ((s + 1) * 1000)⟩ (some s) = true := by
  simp [tombstoneDeletesSecondsCopy, tombstoneDeletes, later]

-- A save with no copy to compare against speaks for itself, as before.
theorem anExactSaveStillCounts (p d : Nat) (h : d < p) :
    tombstoneDeletesSecondsCopy ⟨some p, some d⟩ none = false := by
  show Decidable.decide ((later (some p) none).getD 0 ≤ d) = false
  apply decide_eq_false
  simp [later]; omega

-- A workspace document's deletion is stamped with the last version this Mac
-- had, so an edit made elsewhere after that survives it. A context file's
-- shared object date says nothing about its attachment. Start with the
-- time of removal and cover the portable evidence below.
def workspaceDeletionTime (isContext : Bool) (lastSeenModified noticed : Nat) : Nat :=
  if isContext then noticed else lastSeenModified

-- Both the portable ledger and the manifest queue cover the attachment being removed.
def sourceDeletionTime (t : Tombstone) (noticed : Nat) : Nat :=
  max (t.deletedAt.getD 0) (max (t.presentSince.getD 0) (workspaceDeletionTime true 0 noticed))

theorem removingAnAttachmentCoversItsStamp (p : Nat) (d : Option Nat) (noticed : Nat) :
    p ≤ sourceDeletionTime ⟨some p, d⟩ noticed := by
  simp only [sourceDeletionTime, Option.getD]
  omega

theorem documentDeletionRemovesTheVersionSeen (seen noticed : Nat) :
    tombstoneDeletes ⟨none, some (workspaceDeletionTime false seen noticed)⟩ (some seen) = true := by
  simp [tombstoneDeletes, workspaceDeletionTime, later]

theorem documentDeletionSparesALaterEdit (seen noticed edited : Nat) (h : seen < edited) :
    tombstoneDeletes ⟨none, some (workspaceDeletionTime false seen noticed)⟩ (some edited) = false := by
  show Decidable.decide
    ((later none (some edited)).getD 0 ≤ workspaceDeletionTime false seen noticed) = false
  apply decide_eq_false
  simp [later, workspaceDeletionTime]; omega

/-! ### Plan progress

`LampSyncPlanProgress` keeps, for each followed plan and each finished
reading, the deletion ledger's two times: when it was last set (chosen,
ticked) and last cleared, joined by `mergeTombstone`.

It is a join rather than the three-way merge the apps' own settings use. An
app from before it decodes the bundle, passes over the key it does not know,
and writes the bundle back without it. Merged three ways, that absence would
read as every reading unticked on another device. Joined, a missing part or
a missing mark says nothing, and the next client to contribute puts its marks
back.

A tie keeps the tick, the reverse of `tombstoneDeletes`: there a tie would
bring a deleted thing back, here it would lose someone's progress. -/

def planMarkIsSet (m : Tombstone) : Bool :=
  match m.presentSince, m.deletedAt with
  | none, _ => false
  | some _, none => true
  | some s, some c => Decidable.decide (c ≤ s)

-- A change is stamped now, but never at or before the time it overrides, so
-- a device's own change holds against its own clock, and against a clock
-- behind the device whose change it undoes.
def stampSet (now : Nat) (m : Tombstone) : Tombstone :=
  mergeTombstone m ⟨some (max now ((m.deletedAt.map (· + 1)).getD now)), none⟩

def stampCleared (now : Nat) (m : Tombstone) : Tombstone :=
  mergeTombstone m ⟨none, some (max now ((m.presentSince.map (· + 1)).getD now))⟩

theorem aTickHoldsWhereItWasMade (now : Nat) (m : Tombstone) :
    planMarkIsSet (stampSet now m) = true := by
  rcases m with ⟨p, d⟩
  cases p <;> cases d <;> simp [stampSet, mergeTombstone, later, planMarkIsSet] <;> omega

theorem anUntickHoldsWhereItWasMade (now : Nat) (m : Tombstone) :
    planMarkIsSet (stampCleared now m) = false := by
  rcases m with ⟨p, d⟩
  cases p <;> cases d <;> simp [stampCleared, mergeTombstone, later, planMarkIsSet] <;> omega

theorem aTieKeepsTheTick (t : Nat) : planMarkIsSet ⟨some t, some t⟩ = true := by
  simp [planMarkIsSet]

/-! ### A save's stamp

A save or a deletion made on a device is dated by one stamp, in milliseconds:
the item is stored as the stamp's second, and the ledger records the stamp
itself (`stampSet`, `stampCleared`). A save is stamped in a later second than
the stored copy it replaces and the deletion it follows, and past that
second's first millisecond, which a deletion without an exact record takes. A deletion is
stamped after the save it removes: after its recorded presence, and after the
end of the copy's second unless the ledger recorded that save exactly, where
pushing it there would also outrank an edit made after it elsewhere. So a
device's saves never tie with each other in `decide`, the ledger compares each
one exactly, and a deletion outranks the copy it removed whichever way the
ledger reads it. `LampPersonalSaveStamp`, used for
a writing's and a note's saves and deletions. -/

def saveStamp (now : Nat) (storedSecond deletedAt : Option Nat) : Nat :=
  match later storedSecond (deletedAt.map (· / 1000)) with
  | none => now
  | some f => max now ((f + 1) * 1000 + 1)

def deletionStamp (now : Nat) (presentSince storedSecond : Option Nat) : Nat :=
  match presentSince, storedSecond with
  | some p, some s =>
    if s * 1000 ≤ p then max now (p + 1) else max now (max (p + 1) ((s + 1) * 1000))
  | some p, none => max now (p + 1)
  | none, some s => max now ((s + 1) * 1000)
  | none, none => now

theorem aSaveIsDatedAfterTheStoredCopy (now s : Nat) (d : Option Nat) :
    s < saveStamp now (some s) d / 1000 := by
  cases d <;> simp [saveStamp, later] <;> omega

theorem aChoiceForThisCopyElsewhereClearsTheSetAside (now t : Nat) (d : Option Nat) :
    staleSetAside true t t ((saveStamp now (some t) d / 1000 : Nat) : Int) = true := by
  have h := aSaveIsDatedAfterTheStoredCopy now t d
  generalize saveStamp now (some t) d / 1000 = incoming at *
  simp [staleSetAside, h]

theorem aSaveIsDatedAfterTheDeletion (now : Nat) (stored : Option Nat) (d : Nat) :
    d < saveStamp now stored (some d) := by
  cases stored <;> simp [saveStamp, later] <;> omega

-- A choice between two copies, saved past the later of their seconds, wins
-- where it was made and on the other device, so neither raises the same
-- disagreement again.
theorem resolvedChoiceWinsWhereItWasMade (now device incoming : Nat) (d : Option Nat) (same : Bool) :
    decide ((saveStamp now (some (max device incoming)) d / 1000 : Nat) : Int) incoming same = .local := by
  have h := aSaveIsDatedAfterTheStoredCopy now (max device incoming) d
  have hm : incoming ≤ max device incoming := Nat.le_max_right _ _
  apply newerLocalWins
  omega

theorem resolvedChoiceWinsOnTheOtherDevice (now device incoming : Nat) (d : Option Nat) (same : Bool) :
    decide incoming ((saveStamp now (some (max device incoming)) d / 1000 : Nat) : Int) same = .incoming := by
  have h := aSaveIsDatedAfterTheStoredCopy now (max device incoming) d
  have hm : incoming ≤ max device incoming := Nat.le_max_right _ _
  apply newerIncomingWins
  omega

-- A copy recorded at or after the start of its second, with any deletion
-- before that record, is kept.
theorem aRecordedSaveOutlivesAnEarlierDeletion (p s : Nat) (d : Option Nat)
    (hs : s * 1000 ≤ p) (hd : ∀ x, d = some x → x < p) :
    tombstoneDeletesSecondsCopy ⟨some p, d⟩ (some s) = false := by
  simp only [tombstoneDeletesSecondsCopy, hs, ite_true]
  cases d with
  | none => rfl
  | some x =>
    have := hd x rfl
    simp only [tombstoneDeletes, later, Option.getD]
    exact decide_eq_false (by omega)

-- A deletion after the end of the copy's second and after any recorded
-- save deletes it, whichever way the ledger reads it.
theorem aDeletionAfterTheSaveAndItsSecondDeletes (p : Option Nat) (d s : Nat)
    (hs : (s + 1) * 1000 ≤ d) (hp : ∀ x, p = some x → x ≤ d) :
    tombstoneDeletesSecondsCopy ⟨p, some d⟩ (some s) = true := by
  cases p with
  | none =>
    simp only [tombstoneDeletesSecondsCopy, tombstoneDeletes, later, Option.getD]
    exact decide_eq_true (by omega)
  | some x =>
    have := hp x rfl
    simp only [tombstoneDeletesSecondsCopy]
    split <;> simp only [tombstoneDeletes, later, Option.getD] <;> exact decide_eq_true (by omega)

theorem stampSet_fields (t : Nat) (m : Tombstone) :
    (stampSet t m).deletedAt = m.deletedAt ∧
    ∃ p, (stampSet t m).presentSince = some p ∧ t ≤ p ∧ ∀ x, m.deletedAt = some x → x < p := by
  rcases m with ⟨p, d⟩
  cases p <;> cases d <;> simp [stampSet, mergeTombstone, later] <;> omega

theorem stampCleared_fields (t : Nat) (m : Tombstone) :
    (stampCleared t m).presentSince = m.presentSince ∧
    ∃ d, (stampCleared t m).deletedAt = some d ∧ t ≤ d ∧ ∀ x, m.presentSince = some x → x < d := by
  rcases m with ⟨p, d⟩
  cases p <;> cases d <;> simp [stampCleared, mergeTombstone, later] <;> omega

-- Recorded at its own stamp, a save is compared exactly, and kept.
theorem aStampedSaveIsKept (now : Nat) (stored : Option Nat) (m : Tombstone) :
    tombstoneDeletesSecondsCopy (stampSet (saveStamp now stored m.deletedAt) m)
      (some (saveStamp now stored m.deletedAt / 1000)) = false := by
  have hS := Nat.div_mul_le_self (saveStamp now stored m.deletedAt) 1000
  obtain ⟨hd, p, hp, hle, hlt⟩ := stampSet_fields (saveStamp now stored m.deletedAt) m
  generalize hT : stampSet (saveStamp now stored m.deletedAt) m = T at hd hp
  rcases T with ⟨tp, td⟩
  simp only at hd hp
  subst hp hd
  exact aRecordedSaveOutlivesAnEarlierDeletion p _ _ (by omega) hlt

-- A deletion stamped by the rule deletes the copy it removed, whether the
-- ledger recorded that save or not.
theorem aStampedDeletionDeletesTheCopy (now s : Nat) (m : Tombstone) :
    tombstoneDeletesSecondsCopy (stampCleared (deletionStamp now m.presentSince (some s)) m)
      (some s) = true := by
  obtain ⟨hp, d, hd, hle, hlt⟩ := stampCleared_fields (deletionStamp now m.presentSince (some s)) m
  generalize hT : stampCleared (deletionStamp now m.presentSince (some s)) m = T at hp hd
  rcases T with ⟨tp, td⟩
  simp only at hp hd
  subst hd
  rcases m with ⟨mp, md⟩
  simp only at hp hle hlt
  subst hp
  cases tp with
  | none =>
    have : (s + 1) * 1000 ≤ deletionStamp now none (some s) := by
      simp only [deletionStamp]; exact Nat.le_max_right _ _
    exact aDeletionAfterTheSaveAndItsSecondDeletes none d s (by omega) (by simp)
  | some p =>
    have hpd := hlt p rfl
    by_cases hx : s * 1000 ≤ p
    · exact anExactSaveIsComparedExactly s p d hx (by omega)
    · have : (s + 1) * 1000 ≤ deletionStamp now (some p) (some s) := by
        simp [deletionStamp, hx]; omega
      exact aDeletionAfterTheSaveAndItsSecondDeletes (some p) d s (by omega)
        (fun x hx' => by cases hx'; omega)

-- After a save the ledger recorded exactly, a deletion is dated by the clock
-- and that save, not pushed to the end of the copy's second: an edit made
-- after it on a device still holding the copy survives it.
theorem anEditElsewhereAfterADeletionSurvives (now now' p s : Nat) (hp : s * 1000 ≤ p)
    (h : max now (p + 1) < now') :
    tombstoneDeletesSecondsCopy
      (mergeTombstone ⟨some p, some (deletionStamp now (some p) (some s))⟩
        ⟨some (saveStamp now' (some s) none), none⟩)
      (some (saveStamp now' (some s) none / 1000)) = false := by
  have hD : deletionStamp now (some p) (some s) = max now (p + 1) := by simp [deletionStamp, hp]
  have hS : now' ≤ saveStamp now' (some s) none := by simp [saveStamp, later]; omega
  have hS' := Nat.div_mul_le_self (saveStamp now' (some s) none) 1000
  rw [hD]
  generalize saveStamp now' (some s) none = S at hS hS'
  show tombstoneDeletesSecondsCopy ⟨some (max p S), some (max now (p + 1))⟩ (some (S / 1000)) = false
  have hlt : max now (p + 1) < max p S := by omega
  have hsec : S / 1000 * 1000 ≤ max p S := Nat.le_trans hS' (Nat.le_max_right p S)
  have hdel : ∀ x, some (max now (p + 1)) = some x → x < max p S := by
    intro x hx; cases hx; exact hlt
  exact aRecordedSaveOutlivesAnEarlierDeletion (max p S) (S / 1000) (some (max now (p + 1))) hsec hdel

-- Without an exact record, a deletion takes the first millisecond after the
-- copy's second, and a save following that copy the one after it: so an edit
-- made after the deletion on a device still holding the copy survives it,
-- rather than tying with it, and a tie deletes.
theorem anEditElsewhereAfterAFallbackDeletionSurvives (now now' s : Nat) (h : now < now') :
    tombstoneDeletesSecondsCopy
      (mergeTombstone ⟨none, some (deletionStamp now none (some s))⟩
        ⟨some (saveStamp now' (some s) none), none⟩)
      (some (saveStamp now' (some s) none / 1000)) = false := by
  have hD : deletionStamp now none (some s) = max now ((s + 1) * 1000) := by simp [deletionStamp]
  have hS : max now' ((s + 1) * 1000 + 1) = saveStamp now' (some s) none := by simp [saveStamp, later]
  rw [hD, ← hS]
  have hS' := Nat.div_mul_le_self (max now' ((s + 1) * 1000 + 1)) 1000
  generalize hSdef : max now' ((s + 1) * 1000 + 1) = S at hS'
  show tombstoneDeletesSecondsCopy ⟨some S, some (max now ((s + 1) * 1000))⟩ (some (S / 1000)) = false
  have hlt : max now ((s + 1) * 1000) < S := by omega
  exact aRecordedSaveOutlivesAnEarlierDeletion S (S / 1000) (some (max now ((s + 1) * 1000)))
    hS' (fun x hx => by cases hx; exact hlt)

-- A deletion stamped as before (`stampCleared` at the clock, by an older
-- app) still deletes a save stamped by the rule.
theorem aDeletionAsBeforeStillDeletesAStampedSave (now now' : Nat) (stored : Option Nat) (m : Tombstone) :
    tombstoneDeletesSecondsCopy
      (stampCleared now' (stampSet (saveStamp now stored m.deletedAt) m))
      (some (saveStamp now stored m.deletedAt / 1000)) = true := by
  have hS := Nat.div_mul_le_self (saveStamp now stored m.deletedAt) 1000
  obtain ⟨_, p, hp, hle, _⟩ := stampSet_fields (saveStamp now stored m.deletedAt) m
  obtain ⟨hp', d, hd, _, hlt⟩ := stampCleared_fields now' (stampSet (saveStamp now stored m.deletedAt) m)
  generalize hT : stampCleared now' (stampSet (saveStamp now stored m.deletedAt) m) = T at hp' hd
  rcases T with ⟨tp, td⟩
  simp only at hp' hd
  rw [hp] at hp'
  subst hp' hd
  exact anExactSaveIsComparedExactly _ p d (by omega) (Nat.le_of_lt (hlt p hp))

theorem successiveSavesNeverTie (first second : Nat) (stored d₁ d₂ : Option Nat) (same : Bool) :
    decide (saveStamp first stored d₁ / 1000 : Nat)
      (saveStamp second (some (saveStamp first stored d₁ / 1000)) d₂ / 1000 : Nat) same = .incoming := by
  apply newerIncomingWins
  have := aSaveIsDatedAfterTheStoredCopy second (saveStamp first stored d₁ / 1000) d₂
  omega

-- Whatever order two devices exchange their marks in, they agree.
theorem exchangedPlanMarksAgree (a b : Tombstone) :
    planMarkIsSet (mergeTombstone a b) = planMarkIsSet (mergeTombstone b a) := by
  rw [mergeTombstone_comm]

-- A device with no mark for something changes nothing by joining.
theorem aMissingMarkSaysNothing (m : Tombstone) : mergeTombstone m ⟨none, none⟩ = m := by
  rcases m with ⟨p, d⟩
  cases p <;> cases d <;> simp [mergeTombstone, later]

inductive PlanChange where
  | leave
  | hold (time : Nat)
  | drop
  deriving DecidableEq, Repr

-- `LampSyncPlanProgress.apply`: what a client changes to hold what a joined
-- ledger says. Its own copy counts as a mark set at its time, so a copy held
-- since after the clearing stays.
def planApply (m : Tombstone) (held : Option Nat) : PlanChange :=
  let joined := mergeTombstone m ⟨held, none⟩
  if planMarkIsSet joined then
    match joined.presentSince with
    | some s => if held = some s then .leave else .hold s
    | none => .leave
  else if held.isSome then .drop else .leave

-- Nothing is taken away without a mark clearing it: a part an older app
-- dropped, or a mark no device made, takes nothing away.
theorem noClearingNeverDrops (p held : Option Nat) : planApply ⟨p, none⟩ held ≠ .drop := by
  cases p <;> cases held <;> simp [planApply, mergeTombstone, later, planMarkIsSet] <;> split <;> simp

theorem later_none (a : Option Nat) : later a none = a := by cases a <;> rfl

-- Reading a selection back must preserve the mark so a later drop still wins.
theorem reseedingAPlanPreservesItsMark (chosen stored : Nat) (d : Option Nat)
    (h : stored ≤ chosen) :
    mergeTombstone ⟨some chosen, d⟩ ⟨some stored, none⟩ = ⟨some chosen, d⟩ := by
  cases d <;> simp [mergeTombstone, later, Nat.max_eq_left h]

-- The joined mark, spelled out.
theorem planApply_eq (p d held : Option Nat) :
    planApply ⟨p, d⟩ held =
      if planMarkIsSet ⟨later p held, d⟩ then
        (match later p held with
         | some s => if held = some s then .leave else .hold s
         | none => .leave)
      else if held.isSome then .drop else .leave := by
  simp [planApply, mergeTombstone, later_none]

-- A copy held since the clearing stays.
theorem aTickSinceTheUntickStays (p : Option Nat) (c t : Nat) (h : c ≤ t) :
    planApply ⟨p, some c⟩ (some t) ≠ .drop := by
  rw [planApply_eq]
  have hs : planMarkIsSet ⟨later p (some t), some c⟩ = true := by
    cases p <;> simp [later, planMarkIsSet] <;> omega
  simp only [hs, ↓reduceIte]
  cases hl : later p (some t) <;> simp
  split <;> simp

-- Applying settles: once a client holds what it was told to, applying the
-- same ledger again changes nothing.
theorem planApplySettlesAHold (p d held : Option Nat) (s : Nat)
    (h : planApply ⟨p, d⟩ held = .hold s) : planApply ⟨p, d⟩ (some s) = .leave := by
  rw [planApply_eq] at h ⊢
  by_cases hs : planMarkIsSet ⟨later p held, d⟩ = true
  · simp only [hs, ↓reduceIte] at h
    cases hl : later p held with
    | none => rw [hl] at h; simp at h
    | some s' =>
      rw [hl] at h
      by_cases he : held = some s'
      · simp [he] at h
      · simp [he] at h
        subst h
        have hl2 : later p (some s') = some s' := by
          cases p <;> cases held <;> simp_all [later] <;> omega
        rw [hl2]
        have hs2 : planMarkIsSet ⟨some s', d⟩ = true := by rw [← hl]; exact hs
        simp [hs2]
  · simp only [Bool.not_eq_true] at hs
    simp only [hs, Bool.false_eq_true, ↓reduceIte] at h
    split at h <;> simp at h

theorem planApplySettlesADrop (p d held : Option Nat)
    (h : planApply ⟨p, d⟩ held = .drop) : planApply ⟨p, d⟩ none = .leave := by
  rw [planApply_eq] at h ⊢
  by_cases hs : planMarkIsSet ⟨later p held, d⟩ = true
  · simp only [hs, ↓reduceIte] at h
    split at h <;> (try split at h) <;> simp at h
  · simp only [Bool.not_eq_true] at hs
    simp only [hs, Bool.false_eq_true, ↓reduceIte] at h
    rw [later_none]
    have hm : planMarkIsSet ⟨p, d⟩ = false := by
      cases p <;> cases d <;> cases held <;> simp_all [later, planMarkIsSet] <;> omega
    simp [hm]

-- The bundle's plan part: absent, or a ledger, here one mark of it.
def mergePlanPart : Option Tombstone → Option Tombstone → Option Tombstone
  | none, b => b
  | some a, none => some a
  | some a, some b => some (mergeTombstone a b)

theorem planPartsJoinInAnyOrder (a b : Option Tombstone) :
    mergePlanPart a b = mergePlanPart b a := by
  cases a <;> cases b <;> simp [mergePlanPart, mergeTombstone_comm]

-- `Contribution.apply`: this client's whole ledger joined in, every pass, and
-- nothing written by a client with nothing of its own.
def contributePlan (own : Tombstone) (part : Option Tombstone) : Option Tombstone :=
  if own = ⟨none, none⟩ then part else mergePlanPart (some own) part

-- A part an older app wrote the bundle without comes back with the next
-- contribution of a client that holds it.
theorem aDroppedPartIsRestored (own : Tombstone) (h : own ≠ ⟨none, none⟩) :
    contributePlan own none = some own := by
  simp [contributePlan, h, mergePlanPart]

-- A contribution with no unticks of its own never takes back a tick the
-- part held.
theorem aContributionWithoutUnticksKeepsTheTick (own m : Tombstone)
    (hset : planMarkIsSet m = true) (hown : own.deletedAt = none) :
    ∃ r, contributePlan own (some m) = some r ∧ planMarkIsSet r = true := by
  rcases own with ⟨op, od⟩
  rcases m with ⟨p, d⟩
  simp at hown
  subst hown
  cases op <;> cases p <;> cases d <;>
    simp_all [contributePlan, mergePlanPart, mergeTombstone, later, planMarkIsSet] <;> omega

/-! ### Book reading

`LampSyncBookReading` keeps, for each book, where the person last was in it,
and for each section bookmarked, the plan ledger's two times. A bookmark is a
plan mark: `planMarkIsSet`, `stampSet` and `stampCleared` decide it, and a tie
keeps the bookmark.

A position is one value, so it can't be joined field by field: the later one
stands whole. Two recorded at the same millisecond are ordered by section,
block and anchor, so every device keeps the same one whatever order they
arrive in. It is a join for the reason plan progress is: an app from before
it writes the bundle back without it. Sections and anchors are numbered here,
0 for no anchor; Swift compares them as strings, no anchor as empty. -/

structure ReadingPosition where
  time : Nat
  sectionKey : Nat
  block : Int
  anchor : Nat
  deriving DecidableEq, Repr

-- Whether `a` comes after `b`.
def positionAfter (a b : ReadingPosition) : Bool :=
  Decidable.decide (b.time < a.time ∨ (b.time = a.time ∧
    (b.sectionKey < a.sectionKey ∨ (b.sectionKey = a.sectionKey ∧
      (b.block < a.block ∨ (b.block = a.block ∧ b.anchor < a.anchor))))))

def laterPosition (a b : ReadingPosition) : ReadingPosition :=
  if positionAfter b a then b else a

def joinPosition : Option ReadingPosition → Option ReadingPosition → Option ReadingPosition
  | none, b => b
  | some a, none => some a
  | some a, some b => some (laterPosition a b)

-- The order is total: of two positions that differ, one comes after the other.
theorem positionAfter_asymm (a b : ReadingPosition) (h : positionAfter a b = true) :
    positionAfter b a = false := by
  rcases a with ⟨t1, s1, b1, n1⟩; rcases b with ⟨t2, s2, b2, n2⟩
  simp only [positionAfter, decide_eq_true_eq, decide_eq_false_iff_not] at h ⊢
  omega

theorem positionAfter_total (a b : ReadingPosition) (h1 : positionAfter a b = false)
    (h2 : positionAfter b a = false) : a = b := by
  rcases a with ⟨t1, s1, b1, n1⟩; rcases b with ⟨t2, s2, b2, n2⟩
  simp only [positionAfter, decide_eq_false_iff_not, ReadingPosition.mk.injEq] at h1 h2 ⊢
  omega

theorem laterPosition_comm (a b : ReadingPosition) : laterPosition a b = laterPosition b a := by
  unfold laterPosition
  cases hba : positionAfter b a <;> cases hab : positionAfter a b <;> simp
  · exact positionAfter_total a b hab hba
  · exact absurd (positionAfter_asymm b a hba) (by simp [hab])

theorem laterPosition_assoc (a b c : ReadingPosition) :
    laterPosition (laterPosition a b) c = laterPosition a (laterPosition b c) := by
  unfold laterPosition
  cases hba : positionAfter b a <;> cases hcb : positionAfter c b <;> cases hca : positionAfter c a <;>
    simp [hba, hcb, hca]
  all_goals
    rcases a with ⟨t1, s1, b1, n1⟩; rcases b with ⟨t2, s2, b2, n2⟩; rcases c with ⟨t3, s3, b3, n3⟩
    simp only [positionAfter, decide_eq_true_eq, decide_eq_false_iff_not] at hba hcb hca
    omega

theorem laterPosition_idem (a : ReadingPosition) : laterPosition a a = a := by
  simp [laterPosition]

theorem joinPosition_comm (a b : Option ReadingPosition) : joinPosition a b = joinPosition b a := by
  cases a <;> cases b <;> simp [joinPosition, laterPosition_comm]

theorem joinPosition_assoc (a b c : Option ReadingPosition) :
    joinPosition (joinPosition a b) c = joinPosition a (joinPosition b c) := by
  cases a <;> cases b <;> cases c <;> simp [joinPosition, laterPosition_assoc]

theorem joinPosition_idem (a : Option ReadingPosition) : joinPosition a a = a := by
  cases a <;> simp [joinPosition, laterPosition_idem]

-- A device with no position for a book changes nothing by joining.
theorem aMissingPositionSaysNothing (a : Option ReadingPosition) : joinPosition a none = a := by
  cases a <;> rfl

-- `LampSyncBookReading.stamped`: a move is recorded now, but never at or
-- before the position it replaces, as `stampSet` records a tick.
def stampPosition (now : Nat) (current : Option ReadingPosition) (sectionKey : Nat) (block : Int)
    (anchor : Nat) : ReadingPosition :=
  ⟨max now ((current.map (·.time + 1)).getD now), sectionKey, block, anchor⟩

-- So a move stands where it was made, against its own device's clock and
-- against a clock ahead of it that recorded the position it moves from.
theorem aMoveHoldsWhereItWasMade (now : Nat) (current : Option ReadingPosition)
    (s : Nat) (b : Int) (n : Nat) :
    joinPosition current (some (stampPosition now current s b n))
      = some (stampPosition now current s b n) := by
  cases current with
  | none => rfl
  | some c =>
    have h : c.time < max now (c.time + 1) := by omega
    simp [joinPosition, laterPosition, positionAfter, stampPosition, h]

-- The bundle's book-reading part: absent, or a ledger, here one book's
-- position and one section's bookmark.
structure ReadingPart where
  position : Option ReadingPosition
  bookmark : Tombstone
  deriving DecidableEq, Repr

def mergeReadingPart : Option ReadingPart → Option ReadingPart → Option ReadingPart
  | none, b => b
  | some a, none => some a
  | some a, some b =>
    some ⟨joinPosition a.position b.position, mergeTombstone a.bookmark b.bookmark⟩

theorem readingPartsJoinInAnyOrder (a b : Option ReadingPart) :
    mergeReadingPart a b = mergeReadingPart b a := by
  cases a <;> cases b <;> simp [mergeReadingPart, joinPosition_comm, mergeTombstone_comm]

-- `Contribution.apply`: this client's whole ledger joined in, every pass, and
-- nothing written by a client with nothing of its own.
def contributeReading (own : ReadingPart) (part : Option ReadingPart) : Option ReadingPart :=
  if own = ⟨none, ⟨none, none⟩⟩ then part else mergeReadingPart (some own) part

theorem aDroppedReadingPartIsRestored (own : ReadingPart) (h : own ≠ ⟨none, none, none⟩) :
    contributeReading own none = some own := by
  simp [contributeReading, h, mergeReadingPart]

-- A contribution never takes a book back to an earlier place than the part
-- holds: whatever it brings, the part's position is still there, or a later one.
theorem aContributionNeverMovesBack (own : ReadingPart) (part : ReadingPart) (p : ReadingPosition)
    (h : part.position = some p) :
    ∃ r q, contributeReading own (some part) = some r ∧ r.position = some q
      ∧ (q = p ∨ positionAfter q p = true) := by
  unfold contributeReading
  split
  · exact ⟨part, p, rfl, h, Or.inl rfl⟩
  · cases ho : own.position with
    | none => exact ⟨_, p, rfl, by simp [joinPosition, ho, h], Or.inl rfl⟩
    | some o =>
      refine ⟨_, laterPosition o p, rfl, by simp [joinPosition, ho, h], ?_⟩
      unfold laterPosition
      split
      · exact Or.inl rfl
      · rename_i hn
        rcases o with ⟨t1, s1, b1, n1⟩
        rcases p with ⟨t2, s2, b2, n2⟩
        by_cases e : t1 = t2 ∧ s1 = s2 ∧ b1 = b2 ∧ n1 = n2
        · left
          obtain ⟨rfl, rfl, rfl, rfl⟩ := e
          rfl
        · right
          simp only [positionAfter, decide_eq_true_eq] at hn ⊢
          omega

/-! ### Deck pull

`LampPresentationDeckPortablePull.plan` keeps, per deck, the greatest copy in
the shared file order (`mergeFile`) among those the ledger does not delete,
then deletes the result if the ledger deletes it. -/

def deckKeep (deleted : FileVersion → Bool) (acc : Option FileVersion)
    (candidate : FileVersion) : Option FileVersion :=
  if deleted candidate then acc else
    match acc with
    | none => some candidate
    | some current => some (mergeFile current candidate)

def deckFinal (deleted : FileVersion → Bool) : Option FileVersion → Option FileVersion
  | some kept => if deleted kept then none else some kept
  | none => none

def deckPull (deleted : FileVersion → Bool) (installed : Option FileVersion)
    (incoming : List FileVersion) : Option FileVersion :=
  deckFinal deleted (incoming.foldl (deckKeep deleted) installed)

theorem deckPullNeverKeepsADeletedDeck (deleted : FileVersion → Bool)
    (installed : Option FileVersion) (incoming : List FileVersion) (k : FileVersion)
    (h : deckPull deleted installed incoming = some k) : deleted k = false := by
  unfold deckPull at h
  generalize incoming.foldl (deckKeep deleted) installed = kept at h
  cases kept with
  | none => simp [deckFinal] at h
  | some x =>
    simp only [deckFinal] at h
    cases hx : deleted x <;> simp_all

theorem mergeFile_right_comm (v a b : FileVersion) :
    mergeFile (mergeFile v a) b = mergeFile (mergeFile v b) a := by
  rw [mergeFile_assoc, mergeFile_comm a b, ← mergeFile_assoc]

theorem deckPullIgnoresArrivalOrder (deleted : FileVersion → Bool)
    (installed : Option FileVersion) (a b : FileVersion) :
    deckPull deleted installed [a, b] = deckPull deleted installed [b, a] := by
  unfold deckPull
  cases ha : deleted a <;> cases hb : deleted b <;> cases installed <;>
    simp only [List.foldl, deckKeep, ha, hb, Bool.false_eq_true, ↓reduceIte] <;>
    first | rfl | rw [mergeFile_right_comm] | rw [mergeFile_comm]

/-! ### The servers a deletion belongs to

A deletion says something about a server's item only if that server had this
device's copy: only if it was met before the copy went
(`LampSyncServersMet`). Servers are numbered from one in the order they are
met. A collection the first pass there couldn't agree on is apart: it has no
number at that server until the two agree on it or neither has it any more,
then a later one of its own.
`collectionNumber` is given the server's number, none where it hasn't been
met, and for a collection that was apart, its own number or none. `server` in
`belongsToServer` is the answer. `lastMet` is the highest number given when the copy went: zero from
before any meeting, and none for a deletion made since the last. The numbering,
the table, what counts as a meeting and what an earlier library is taken to
have met are Swift's. -/

def collectionNumber (server : Option Nat) (late : Option (Option Nat)) : Option Nat :=
  match server, late with
  | none, _ => none
  | some n, none => some n
  | some _, some own => own

def belongsToServer (server lastMet : Option Nat) : Bool :=
  match server, lastMet with
  | none, _ => false
  | some _, none => true
  | some n, some last => Decidable.decide (n ≤ last)

theorem aServerNeverMetOwnsNoDeletion (lastMet : Option Nat) :
    belongsToServer none lastMet = false := rfl

theorem aCollectionApartOwesTheServerNothing (server lastMet : Option Nat) :
    belongsToServer (collectionNumber server (some none)) lastMet = false := by
  cases server <;> rfl

-- One collection the server never takes holds up no other.
theorem aCollectionApartHoldsUpNoOther (n : Nat) (lastMet : Option Nat) :
    belongsToServer (collectionNumber (some n) none) lastMet = belongsToServer (some n) lastMet := rfl

-- Its number is given when it is no longer apart, after the last one written
-- on a deletion made while it was.
theorem agreeingLaterClaimsNoEarlierDeletion (n own last : Nat) (h : last < own) :
    belongsToServer (collectionNumber (some n) (some (some own))) (some last) = false := by
  simp [collectionNumber, belongsToServer]; omega

-- Nothing has to be written down for a device with one server and nothing
-- apart there.
theorem theOnlyServerOwnsEveryDeletionSince (n : Nat) :
    belongsToServer (some n) none = true := rfl

theorem aServerMetLaterOwnsNoEarlierDeletion (n last : Nat) (h : last < n) :
    belongsToServer (some n) (some last) = false := by
  simp [belongsToServer]; omega

theorem aDeletionBeforeAnyMeetingBelongsToNoServer (n : Nat) (h : 0 < n) :
    belongsToServer (some n) (some 0) = false :=
  aServerMetLaterOwnsNoEarlierDeletion n 0 h

-- Meeting another server writes the last number on the deletions so far. The
-- servers met already own what they did.
theorem meetingAnotherTakesNoDeletionAway (n last : Nat) (h : n ≤ last) :
    belongsToServer (some n) (some last) = belongsToServer (some n) none := by
  simp [belongsToServer, h]

/-! A deletion whose collection isn't known could be of any of its kind.
`unknownCollectionNumber` is given the server's number and those of the kind's
collections that were apart there, none for one that still is. -/

def unknownCollectionNumber (server : Option Nat) : List (Option Nat) → Option Nat
  | [] => server
  | none :: _ => none
  | some own :: rest => (unknownCollectionNumber server rest).map (max own)

theorem withNothingApartAnUnknownCollectionHasTheServersNumber (server : Option Nat) :
    unknownCollectionNumber server [] = server := rfl

theorem anUnknownCollectionWaitsForEveryOneApart (server : Option Nat) (kind : List (Option Nat))
    (h : none ∈ kind) : unknownCollectionNumber server kind = none := by
  induction kind with
  | nil => simp at h
  | cons first rest ih => cases first with
    | none => rfl
    | some own => simp [unknownCollectionNumber, ih (by simpa using h)]

-- Whichever collection it was in, the deletion is that server's by its number
-- too, so not knowing sends none where it doesn't belong.
theorem aDeletionOfAnUnknownCollectionBelongsInEveryOne (n last : Nat) (kind : List (Option Nat))
    (h : belongsToServer (unknownCollectionNumber (some n) kind) (some last) = true) :
    belongsToServer (some n) (some last) = true ∧
      ∀ own ∈ kind, belongsToServer (collectionNumber (some n) (some own)) (some last) = true := by
  induction kind with
  | nil => simpa [unknownCollectionNumber] using h
  | cons first rest ih => cases first with
    | none => simp [unknownCollectionNumber, belongsToServer] at h
    | some own =>
      cases hr : unknownCollectionNumber (some n) rest with
      | none => simp [unknownCollectionNumber, hr, belongsToServer] at h
      | some latest =>
        simp only [unknownCollectionNumber, hr, Option.map_some, belongsToServer, decide_eq_true_eq] at h
        have both := ih (by simp only [hr, belongsToServer, decide_eq_true_eq]; omega)
        refine ⟨both.1, fun each member => ?_⟩
        rcases List.mem_cons.mp member with rfl | later
        · simp only [collectionNumber, belongsToServer, decide_eq_true_eq]; omega
        · exact both.2 each later

/-! What is kept beside a deletion (`LampSyncDeletionMarks`). A mark holds the
highest number given when the copy went, or none for a deletion heard from the
server the ledger is turned to. It counts only for the deletion time it names.
`markWhenNumbered` is what is there once another number is about to be given.
The ledger's row and the transaction are Swift's. -/

structure DeletionMark where
  deletedAt : Nat
  lastMet : Option Nat
  deriving DecidableEq, Repr

def markThatCounts (deletedAt : Nat) : Option DeletionMark → Option DeletionMark
  | some mark => if mark.deletedAt = deletedAt then some mark else none
  | none => none

def markWhenNumbered (highest deletedAt : Nat) (mark : Option DeletionMark) : DeletionMark :=
  (markThatCounts deletedAt mark).getD ⟨deletedAt, some highest⟩

-- One already marked keeps what it has, so its number is the one given when
-- the copy went however many are given after.
theorem numberingAgainChangesNoMark (first later deletedAt : Nat) (mark : Option DeletionMark) :
    markWhenNumbered later deletedAt (some (markWhenNumbered first deletedAt mark)) =
      markWhenNumbered first deletedAt mark := by
  have named : (markWhenNumbered first deletedAt mark).deletedAt = deletedAt := by
    cases mark with
    | none => rfl
    | some m => by_cases h : m.deletedAt = deletedAt <;> simp [markWhenNumbered, markThatCounts, h]
  simp [markWhenNumbered, markThatCounts] at named ⊢
  simp [named]

-- An item that came back and was deleted again, by a build that writes no
-- marks, is judged by its second deletion.
theorem aMarkOnAnEarlierDeletionDoesNotCount (highest deletedAt : Nat) (mark : DeletionMark)
    (h : mark.deletedAt ≠ deletedAt) :
    markWhenNumbered highest deletedAt (some mark) = ⟨deletedAt, some highest⟩ := by
  simp [markWhenNumbered, markThatCounts, h]

-- The number about to be given owns none of the deletions there are.
theorem theNextNumberOwnsNoDeletionBeforeIt (highest next deletedAt : Nat) (h : highest < next) :
    belongsToServer (some next) (markWhenNumbered highest deletedAt none).lastMet = false :=
  aServerMetLaterOwnsNoEarlierDeletion next highest h

/-! What becomes of a deletion in the ledger as it is turned to a server
(`LampSyncLedgerTurn`), and what the ledger may take once the server's own has
been joined to it. `belongs` is `belongsToServer`'s answer for a deletion of
this device's own. `standing` is no save recorded after it. One heard from a
server goes aside as that server's when it is left, unless the item is held
here: then it was never carried out, and is to be heard again. -/

inductive DeletionPlace where
  | inForce | aside | forgotten
  deriving DecidableEq, Repr

def turnedDeletion (heard sameServer standing held belongs : Bool) : DeletionPlace :=
  if heard then
    if sameServer then .inForce
    else if standing && !held then .aside else .forgotten
  else if standing && !belongs then .aside else .inForce

/-- `belongs` for a deletion of this device's own in the ledger. `takenIn` is
whether the item is written down as having come from the server
(`LampSyncTakenIn`). It is asked only while the server has no number, and only
of a deletion with no mark. -/
def ownDeletionBelongs (number lastMet : Option Nat) (takenIn : Bool) : Bool :=
  belongsToServer number lastMet || (number.isNone && lastMet.isNone && takenIn)

/-- Whether the item held here stays, though the ledger has it deleted.
`number` is the server's for its collection. `writtenDown` is whether the item
is recorded as having come from the server, or as kept from a deletion there
already. -/
def arrivedDeletionKeeps (heard : Bool) (number : Option Nat) (writtenDown : Bool) : Bool :=
  heard && number.isNone && !writtenDown

theorem noDeletionOfThisDevicesOwnIsEverForgotten (sameServer standing held belongs : Bool) :
    turnedDeletion false sameServer standing held belongs ≠ .forgotten := by
  cases standing <;> cases belongs <;> simp [turnedDeletion]

-- The server a device always uses, with nothing apart there, owns every
-- deletion since: `theOnlyServerOwnsEveryDeletionSince`.
theorem turningToTheOnlyServerMovesNothing (heard standing held : Bool) (n : Nat) :
    turnedDeletion heard true standing held (belongsToServer (some n) none) = .inForce := by
  cases heard <;> simp [turnedDeletion, belongsToServer]

theorem whatIsSentToAServerIsItsOwn (standing held : Bool) (server lastMet : Option Nat)
    (h : turnedDeletion false false standing held (belongsToServer server lastMet) = .inForce) :
    standing = false ∨ belongsToServer server lastMet = true := by
  cases standing <;> cases hb : belongsToServer server lastMet <;> simp_all [turnedDeletion]

theorem aServerWithANumberIsJudgedByItAlone (n : Nat) (lastMet : Option Nat) (takenIn : Bool) :
    ownDeletionBelongs (some n) lastMet takenIn = belongsToServer (some n) lastMet := by simp [ownDeletionBelongs]

-- A marked deletion was made before a number was given, and what came from
-- the server can have come since.
theorem aMarkedDeletionIsJudgedByNumbersAlone (number : Option Nat) (m : Nat) (takenIn : Bool) :
    ownDeletionBelongs number (some m) takenIn = belongsToServer number (some m) := by simp [ownDeletionBelongs]

theorem aServerThatHasTheCopyMayDeleteIt (heard writtenDown : Bool) (n : Nat) :
    arrivedDeletionKeeps heard (some n) writtenDown = false := by simp [arrivedDeletionKeeps]

theorem aServerMayDeleteWhatCameFromIt (heard : Bool) (number : Option Nat) :
    arrivedDeletionKeeps heard number true = false := by simp [arrivedDeletionKeeps]

/-! One ID held by two libraries. A traveller syncs with server A, where a
device at home is too, and with B, where a native is. An item is the set of
the libraries whose words are in it, as bits: 1 is A's and 2 is B's, and two
copies that meet hold both. Each pass is a turn, the merge of the server's
ledger, the removals, and the exchange of the file and the ledger. One that
stops early ends before the exchange, and one cut off after the file has gone
both ways, with the ledger unpublished and the server not met. A stop inside
the first three is the same as none, since each is a transaction that the next
pass does again.

Checked to a bound, over every run:
- `firstMeetingLosesNothing`: whatever either library held when the two first
  met is held by everyone in the end, however many passes stopped before. Not
  what the traveller took in from B, and was then deleted by it or there, nor
  what was kept from one deletion at B and had another reach it before the two
  met. Also run from where B had deleted one under the ID already.
- `aDeletionGoesEverywhere`: one made by anyone takes the item from everyone,
  where each server is met and has it, or the traveller took it in from there.
- `aDeletionIsUndoneOnceAtMost`: with both servers holding it, neither met, and
  one of them having it from the traveller, the item can come back. Deleted
  again, it goes from everyone.
- `whatNeverCameFromAServerLeavesItsItem`: a traveller makes an item and
  deletes it before B's under the same ID comes down. Everyone ends with B's.
- `whatCameFromAServerGoesWithIt`: a new device's first pass is cut off with the
  item taken in. A deletion made at home takes it from everyone, whatever
  passes follow there.
- `oneServerIsAsItWas`: with B never visited, the server gets the traveller's
  whole ledger joined to its own, and nothing is set aside.

A collection apart, the collections themselves, sets and their names, other
clocks and an older build are held by Swift tests. -/
namespace Servers

structure Copy where
  words : Nat := 0
  saved : Nat := 0
  deriving DecidableEq

structure Resident where
  copy : Copy := {}
  ledger : Tombstone := ⟨none, none⟩
  deriving DecidableEq

structure Own where
  said : Tombstone
  lastMet : Option Nat
  deriving DecidableEq

structure Traveller where
  copy : Copy := {}
  ledger : Tombstone := ⟨none, none⟩
  heard : Bool := false
  lastMet : Option Nat := none
  ownAside : Option Own := none
  heardAtA : Option Tombstone := none
  heardAtB : Option Tombstone := none
  atB : Option Bool := none
  metA : Option Nat := none
  metB : Option Nat := none
  /-- Whether the item is written down as taken in from the server. -/
  tookA : Bool := false
  tookB : Bool := false
  /-- Whether it is written down as kept from a deletion there. -/
  keptA : Bool := false
  keptB : Bool := false
  deriving DecidableEq

structure World where
  clock : Nat := 10
  me : Traveller := {}
  home : Resident := {}
  native : Resident := {}
  a : Resident := {}
  b : Resident := {}
  deriving DecidableEq

/-- `remembers` keeps what was heard from a server aside as its own. The rest
are on what was taken in from a server not met: `asks` lets a deletion there
take it, `judges` sends it one made here, and `exempts` leaves such a deletion
unmarked as the server is met. `separates` has the last two tell an item only
kept from a deletion there from one that was taken in. -/
structure Rules where
  turns : Bool := true
  keeps : Bool := true
  remembers : Bool := true
  asks : Bool := true
  judges : Bool := true
  exempts : Bool := true
  separates : Bool := true

def standing (t : Tombstone) : Bool := tombstoneDeletes t none

def gone (t : Tombstone) (c : Copy) : Bool := tombstoneDeletes t (some c.saved)

def join (one other : Copy) : Copy := ⟨one.words ||| other.words, max one.saved other.saved⟩

def saveHere (now words : Nat) (d : Resident) : Resident :=
  let time := max now ((d.ledger.deletedAt.map Nat.succ).getD 0)
  ⟨⟨d.copy.words ||| words, time⟩, ⟨later d.ledger.presentSince (some time), d.ledger.deletedAt⟩⟩

def deleteHere (now : Nat) (d : Resident) : Resident :=
  if d.copy.words == 0 then d else
  let time := max now ((d.ledger.presentSince.map Nat.succ).getD 0)
  ⟨{}, ⟨d.ledger.presentSince, later d.ledger.deletedAt (some time)⟩⟩

/-- The exchange every device ends with. -/
def exchange (d server : Resident) : Resident × Resident :=
  let taken := if server.copy.words == 0 || gone d.ledger server.copy then d.copy
    else if d.copy.words == 0 then server.copy else join d.copy server.copy
  (⟨taken, d.ledger⟩, ⟨taken, mergeTombstone server.ledger d.ledger⟩)

def residentPass (d server : Resident) : Resident × Resident :=
  let ledger := mergeTombstone d.ledger server.ledger
  exchange ⟨if gone ledger d.copy then {} else d.copy, ledger⟩ server

def number (me : Traveller) (toB : Bool) : Option Nat := if toB then me.metB else me.metA

def highest (me : Traveller) : Nat := max (me.metA.getD 0) (me.metB.getD 0)

def takenIn (me : Traveller) (toB : Bool) : Bool := if toB then me.tookB else me.tookA

def writeDown (toB taken : Bool) (me : Traveller) : Traveller :=
  if toB then { me with tookB := taken } else { me with tookA := taken }

def kept (me : Traveller) (toB : Bool) : Bool := if toB then me.keptB else me.keptA

/-- Whether a deletion made here is sent there on the item's account. -/
def cameFrom (rules : Rules) (me : Traveller) (toB : Bool) : Bool :=
  takenIn me toB || (!rules.separates && kept me toB)

/-- Whether an exchange leaves the server's copy here: there was none, or an
earlier one with nothing of its own in it. -/
def takesIn (d server : Resident) : Bool :=
  server.copy.words != 0 && !gone d.ledger server.copy &&
    (d.copy.words == 0 ||
      (d.copy.saved < server.copy.saved && d.copy.words ||| server.copy.words == server.copy.words))

/-- Its own save of a copy still held outlives a deletion taken from the row. -/
def takeOut (me : Traveller) : Traveller :=
  let present := if me.copy.words == 0 then none else me.ledger.presentSince
  { me with ledger := ⟨present, none⟩, heard := false, lastMet := none }

/-- An own deletion the server's own stands over goes aside, to reach the
other server, if that has been met. -/
def hear (others : Bool) (said : Tombstone) (me : Traveller) : Traveller :=
  let joined := mergeTombstone me.ledger said
  if joined.deletedAt == me.ledger.deletedAt then { me with ledger := joined } else
  let aside := if others && !me.heard && me.ledger.deletedAt.isSome && standing me.ledger then
      some ⟨me.ledger, me.lastMet⟩ else me.ownAside
  { me with ledger := joined, heard := true, lastMet := none, ownAside := aside }

/-- A copy held as its deletion comes back was taken in elsewhere. One whose
recorded save is later already says so. -/
def keepWhatIsHeld (now : Nat) (me : Traveller) : Traveller :=
  if me.copy.words == 0 || !standing me.ledger then me else
  let time := max now ((me.ledger.deletedAt.map Nat.succ).getD 0)
  { me with ledger := ⟨later me.ledger.presentSince (some time), me.ledger.deletedAt⟩ }

def turn (rules : Rules) (now : Nat) (toB : Bool) (start : Traveller) : Traveller := Id.run do
  let mut me := start
  let same := me.atB == some toB
  let mine := number me toB
  if me.ledger.deletedAt.isSome then
    match turnedDeletion me.heard same (standing me.ledger) (me.copy.words != 0)
        (ownDeletionBelongs mine me.lastMet (rules.judges && cameFrom rules me toB)) with
    | .inForce => pure ()
    | .forgotten => me := takeOut me
    | .aside =>
      if !me.heard then
        me := takeOut { me with ownAside := some ⟨me.ledger, me.lastMet⟩ }
      else
        let left := me.atB.bind (number me)
        if rules.remembers && left.isSome then
          me := if toB then { me with heardAtA := some me.ledger } else { me with heardAtB := some me.ledger }
        me := takeOut me
  if mine.isSome then
    if let some said := if toB then me.heardAtB else me.heardAtA then
      me := keepWhatIsHeld now (hear true said me)
      me := if toB then { me with heardAtB := none } else { me with heardAtA := none }
  if let some own := me.ownAside then
    if belongsToServer mine own.lastMet then
      unless me.heard && Decidable.decide (own.said.deletedAt.getD 0 ≤ me.ledger.deletedAt.getD 0) do
        let last := if me.ledger.deletedAt.isSome && !me.heard then
            own.lastMet.bind fun one => me.lastMet.map (max one) else own.lastMet
        me := keepWhatIsHeld now
          { me with ledger := mergeTombstone me.ledger own.said, heard := false, lastMet := last, ownAside := none }
  return { me with atB := some toB }

def carryOut (rules : Rules) (now : Nat) (toB : Bool) (me : Traveller) : Traveller :=
  if me.copy.words == 0 || !gone me.ledger me.copy then me
  else if rules.keeps && arrivedDeletionKeeps me.heard (number me toB)
      ((rules.asks && takenIn me toB) || kept me toB) then
    let me := keepWhatIsHeld now me
    if toB then { me with keptB := true } else { me with keptA := true }
  else { me with copy := {}, heard := false, lastMet := if me.heard then none else me.lastMet }

def meet (rules : Rules) (toB : Bool) (me : Traveller) : Traveller :=
  if (number me toB).isSome then me else
  let highest := highest me
  let last := if me.ledger.deletedAt.isSome && !me.heard && !(rules.exempts && cameFrom rules me toB) then
      some (me.lastMet.getD highest) else me.lastMet
  let aside := me.ownAside.map fun own => { own with lastMet := some (own.lastMet.getD highest) }
  let me := writeDown toB false { me with lastMet := last, ownAside := aside }
  if toB then { me with metB := some (highest + 1), keptB := false }
  else { me with metA := some (highest + 1), keptA := false }

/-- Where a pass ends: whole, with nothing exchanged, or with the file
exchanged, the ledger unpublished and the server not met. -/
inductive Ends where
  | whole | early | cutOff
  deriving DecidableEq

def travellerPass (rules : Rules) (toB : Bool) (ends : Ends) (w : World) : World :=
  let server := if toB then w.b else w.a
  let turned := if rules.turns then turn rules w.clock toB w.me else w.me
  let heard := if rules.turns then hear (number w.me !toB).isSome server.ledger turned
    else { turned with ledger := mergeTombstone turned.ledger server.ledger }
  let me := carryOut rules w.clock toB heard
  if ends == .early then { w with me := me } else
  let (mine, sent) := exchange ⟨me.copy, me.ledger⟩ server
  let me := if (number me toB).isNone && takesIn ⟨me.copy, me.ledger⟩ server then writeDown toB true me else me
  if ends == .cutOff then
    let w := { w with me := { me with copy := mine.copy } }
    let server := { server with copy := sent.copy }
    if toB then { w with b := server } else { w with a := server }
  else
  let me := meet rules toB { me with copy := mine.copy }
  if toB then { w with me := me, b := sent } else { w with me := me, a := sent }

inductive Step where
  | pass (toB : Bool) (ends : Ends) | save | delete
  | homePass | homeSave | homeDelete | nativePass | nativeSave | nativeDelete
  deriving DecidableEq

def step (rules : Rules) (before : World) (s : Step) : World :=
  let w := { before with clock := before.clock + 10 }
  let mine : Resident := ⟨w.me.copy, w.me.ledger⟩
  match s with
  | .pass toB ends => travellerPass rules toB ends w
  | .save => let d := saveHere w.clock 1 mine
    { w with me := { w.me with copy := d.copy, ledger := d.ledger } }
  | .delete => let d := deleteHere w.clock mine
    if d == mine then w else
    { w with me := { w.me with copy := d.copy, ledger := d.ledger, heard := false, lastMet := none } }
  | .homePass => let (d, s) := residentPass w.home w.a; { w with home := d, a := s }
  | .homeSave => { w with home := saveHere w.clock 1 w.home }
  | .homeDelete => { w with home := deleteHere w.clock w.home }
  | .nativePass => let (d, s) := residentPass w.native w.b; { w with native := d, b := s }
  | .nativeSave => { w with native := saveHere w.clock 2 w.native }
  | .nativeDelete => { w with native := deleteHere w.clock w.native }

def run (rules : Rules) (w : World) (steps : List Step) : World := steps.foldl (step rules) w

def round : List Step := [.pass false .whole, .homePass, .pass true .whole, .nativePass]

def runs (steps : List Step) : Nat → List (List Step)
  | 0 => [[]]
  | n + 1 => (runs steps n).flatMap fun rest => steps.map (· :: rest)

def everyone (w : World) : List Copy := [w.me.copy, w.home.copy, w.native.copy, w.a.copy, w.b.copy]

/-- What each library holds as its device and server agree, before the two
have met. -/
def firstMeetingLosesNothing (rules : Rules) (before : List Step) : Bool :=
  let apart := run rules {} (before ++ [.pass false .whole, .homePass, .pass false .whole, .nativePass])
  let deletedHere := apart.me.copy.words == 0 && standing apart.me.ledger && !apart.me.heard && apart.me.lastMet.isNone
  let deletedThere := gone apart.b.ledger apart.me.copy
  if (apart.me.tookB && (deletedHere || deletedThere)) || (apart.me.keptB && deletedThere) then true else
  let words := apart.a.copy.words ||| apart.b.copy.words
  (everyone (run rules apart (.pass true .whole :: round ++ round ++ round))).all (·.words == words)

/-- The traveller has met A and has an item there, under the ID of one B
deleted before the traveller first went there. -/
def bOnceDeletedOne : List Step := [.save, .nativeSave, .nativeDelete, .nativePass, .pass false .whole]

/-- Both servers holding it. Both are met, or one is and the traveller took it
in from the other, or neither is and it took it in from both. -/
def bothHold : List World :=
  [[.save] ++ round ++ round,
   [.nativeSave, .nativePass, .pass true .cutOff, .pass false .whole, .homePass],
   [.homeSave, .homePass, .pass false .cutOff, .pass true .whole, .nativePass],
   [.homeSave, .homePass, .pass false .cutOff, .pass true .cutOff, .nativePass, .nativeSave, .nativePass,
    .pass true .cutOff]].map (run {} {})

/-- Both holding it, neither met, and B with the traveller's words too. -/
def bothReached : World :=
  run {} {} [.homeSave, .homePass, .nativeSave, .nativePass, .pass false .cutOff, .pass true .cutOff, .homePass, .nativePass]

def aDeletionIsUndoneOnceAtMost (rules : Rules) (before : List Step) (deletes : Step) (after : List Step) : Bool :=
  let settled := run rules bothReached (before ++ [deletes] ++ after ++ round ++ round ++ round)
  (everyone (run rules settled ([deletes] ++ round ++ round ++ round))).all (·.words == 0)

def whatCameFromAServerGoesWithIt (rules : Rules) (after : List Step) : Bool :=
  let settle : List Step := [.pass false .whole, .homePass]
  let steps := [.homeSave, .homePass, .pass false .cutOff, .homeDelete] ++ after ++ settle ++ settle
  (everyone (run rules {} steps)).all (·.words == 0)

def aDeletionGoesEverywhere (rules : Rules) (start : World) (before : List Step) (deletes : Step) (after : List Step) : Bool :=
  (everyone (run rules start (before ++ [deletes] ++ after ++ round ++ round ++ round))).all (·.words == 0)

def whatNeverCameFromAServerLeavesItsItem (rules : Rules) (between after : List Step) : Bool :=
  let steps := [.nativeSave, .nativePass, .save] ++ between ++ [.delete] ++ after ++ round ++ round ++ round
  (everyone (run rules {} steps)).all fun copy => copy.words &&& 2 != 0

def isAsItWas (before after : World) : Bool :=
  after.a.ledger == mergeTombstone before.a.ledger before.me.ledger &&
    after.me.ownAside == none && after.me.heardAtA == none && after.me.metA == some 1

def oneServerIsAsItWas (steps : List Step) : Bool := Id.run do
  let mut w := run {} {} [.pass false .whole]
  for s in steps do
    let next := step {} w s
    if s == .pass false .whole && !isAsItWas w next then return false
    w := next
  return true

-- Without the turn, or either rule kept with it, one of the two libraries
-- loses its item.
#guard firstMeetingLosesNothing {} [.nativeSave, .save, .pass false .whole, .delete]
#guard !firstMeetingLosesNothing { turns := false } [.nativeSave, .save, .pass false .whole, .delete]
#guard !firstMeetingLosesNothing { keeps := false } [.save, .nativeSave, .nativePass, .nativeDelete]
#guard !firstMeetingLosesNothing { remembers := false } [.nativeSave, .homeSave, .homePass, .homeDelete, .homePass]
-- What the traveller brought is kept from B's old deletion, and what it took
-- in goes by a new one.
#guard firstMeetingLosesNothing {} [.homeSave, .homePass, .nativeSave, .nativeDelete, .nativePass, .pass true .cutOff]
#guard whatCameFromAServerGoesWithIt {} [.homePass, .pass false .cutOff]
-- What was kept from B's old deletion never came from B. A deletion of it
-- leaves what is made there since.
#guard firstMeetingLosesNothing {} (bOnceDeletedOne ++ [.pass true .early, .nativeSave, .delete])
#guard !firstMeetingLosesNothing { separates := false } (bOnceDeletedOne ++ [.pass true .early, .nativeSave, .delete])
#guard !whatCameFromAServerGoesWithIt { asks := false } [.homePass, .pass false .cutOff]
-- By its numbers alone, a deletion of what came from a server isn't sent there.
#guard bothHold.all fun start => aDeletionGoesEverywhere {} start [] .delete []
#guard !(bothHold.all fun start => aDeletionGoesEverywhere { judges := false } start [] .delete [])
#guard !(bothHold.all fun start => aDeletionGoesEverywhere { exempts := false } start [] .delete [.pass false .whole])

#eval show IO Unit from do
  let mut made := 0
  let mut failed := 0
  let apart : List Step :=
    [.pass false .whole, .pass false .early, .pass true .early, .pass true .cutOff, .save, .delete, .homePass, .homeSave, .homeDelete,
     .nativePass, .nativeSave, .nativeDelete]
  for steps in runs apart 5 ++ (runs apart 4).map (bOnceDeletedOne ++ ·) do
    made := made + 1
    unless firstMeetingLosesNothing {} steps do failed := failed + 1
  IO.println s!"SYSTEMCHECK firstMeetingLosesNothing {made} {failed}"
  made := 0
  failed := 0
  let passes : List Step :=
    [.pass false .whole, .pass false .early, .pass false .cutOff,
     .pass true .whole, .pass true .early, .pass true .cutOff, .homePass, .nativePass]
  for start in bothHold do
    for deletes in [Step.delete, .homeDelete, .nativeDelete] do
      for before in runs passes 1 do
        for after in runs passes 3 do
          made := made + 1
          unless aDeletionGoesEverywhere {} start before deletes after do failed := failed + 1
  IO.println s!"SYSTEMCHECK aDeletionGoesEverywhere {made} {failed}"
  made := 0
  failed := 0
  for deletes in [Step.delete, .homeDelete, .nativeDelete] do
    for before in runs passes 1 do
      for after in runs passes 2 do
        made := made + 1
        unless aDeletionIsUndoneOnceAtMost {} before deletes after do failed := failed + 1
  IO.println s!"SYSTEMCHECK aDeletionIsUndoneOnceAtMost {made} {failed}"
  made := 0
  failed := 0
  for after in runs [.pass false .whole, .pass false .early, .pass false .cutOff, .homePass] 5 do
    made := made + 1
    unless whatCameFromAServerGoesWithIt {} after do failed := failed + 1
  IO.println s!"SYSTEMCHECK whatCameFromAServerGoesWithIt {made} {failed}"
  made := 0
  failed := 0
  for between in runs [.pass false .whole, .pass false .early, .pass false .cutOff, .pass true .early, .homePass] 2 do
    for after in runs passes 3 do
      made := made + 1
      unless whatNeverCameFromAServerLeavesItsItem {} between after do failed := failed + 1
  IO.println s!"SYSTEMCHECK whatNeverCameFromAServerLeavesItsItem {made} {failed}"
  made := 0
  failed := 0
  for steps in runs [.pass false .whole, .pass false .early, .save, .delete, .homePass, .homeSave, .homeDelete] 6 do
    made := made + 1
    unless oneServerIsAsItWas steps do failed := failed + 1
  IO.println s!"SYSTEMCHECK oneServerIsAsItWas {made} {failed}"

end Servers

/-! ## Did a refused write land?

`LampSyncConditionalWrite.landing` judges, after a write reported failure,
whether it landed. The server revision afterwards can show a write did not
land — the file is still where its condition left it — but not that it did: a
conditional write is refused precisely when another device wrote first, which
moves the file off the condition just as an accepted write would. The rule
before 19 October said such a file was written. -/

inductive WriteCondition where
  | unconditional | ifAbsent | ifRevision (expected : Nat)
  deriving DecidableEq, Repr

inductive Landing where
  | wrote | didNotWrite | undecidable
  deriving DecidableEq, Repr

def landingBefore : WriteCondition → Option Nat → Landing
  | .unconditional, _ => .wrote
  | .ifRevision e, s => if s == some e then .didNotWrite else .wrote
  | .ifAbsent, s => if s.isNone then .didNotWrite else .undecidable

def landing : WriteCondition → Option Nat → Landing
  | .unconditional, _ => .wrote
  | .ifRevision e, s => if s == some e then .didNotWrite else .undecidable
  | .ifAbsent, s => if s.isNone then .didNotWrite else .undecidable

-- Whether the server still satisfies the condition the write carried.
def stillSatisfies : WriteCondition → Option Nat → Bool
  | .unconditional, _ => true
  | .ifAbsent, s => s.isNone
  | .ifRevision e, s => s == some e

-- The old rule, wrong: this write was refused because another device wrote
-- revision 2 over the expected 1, and the rule called it written.
theorem refusedWriteCanLookWritten :
    landingBefore (.ifRevision 1) (some 2) = .wrote := rfl

-- The rule now claims "not written" only while the server still satisfies the
-- condition — which an accepted write always moves it off — and "written"
-- only for a write that asserted nothing and so could not be refused.
theorem landingIsSound (c : WriteCondition) (s : Option Nat) :
    (landing c s = .didNotWrite → stillSatisfies c s = true) ∧
    (landing c s = .wrote → c = .unconditional) := by
  cases c with
  | unconditional => simp [landing, stillSatisfies]
  | ifAbsent => cases s <;> simp [landing, stillSatisfies]
  | ifRevision e =>
    constructor
    · intro h
      simp only [landing] at h
      split at h
      · simp_all [stillSatisfies]
      · simp at h
    · intro h
      simp only [landing] at h
      split at h <;> simp at h

-- An undecidable case is settled by the bytes the server now holds.
def settleByBytes (serverBytes : Option Nat) (sent : Nat) : Landing :=
  if serverBytes == some sent then .wrote else .didNotWrite

theorem anotherDevicesBytesMeanNotWritten (theirs sent : Nat) (h : theirs ≠ sent) :
    settleByBytes (some theirs) sent = .didNotWrite := by
  simp [settleByBytes, h]

-- `writeAndConfirm` names the revision a write produced from a read that
-- returns this write's bytes with a strong revision, asking twice: a server
-- still settling a large body answers once with the version before it.
def confirmWrite (sent : Nat) (reads : List (Option (Nat × Option Nat))) : Option Nat :=
  (reads.take 2).findSome? fun r =>
    match r with
    | some (bytes, some revision) => if bytes == sent then some revision else none
    | _ => none

theorem settlingServerConfirmsOnTheSecondRead :
    confirmWrite 5 [some (4, some 1), some (5, some 2)] = some 2 := rfl

theorem oneReadWouldHaveCalledItLost :
    confirmWrite 5 [some (4, some 1)] = none := rfl

theorem anotherDevicesBytesNeverConfirm (theirs sent r1 r2 : Nat) (h : theirs ≠ sent) :
    confirmWrite sent [some (theirs, some r1), some (theirs, some r2)] = none := by
  simp [confirmWrite, List.findSome?, h]

theorem aThirdReadIsNeverMade :
    confirmWrite 5 [none, none, some (5, some 3)] = none := rfl

/-! ## Revision tokens

A server may spell one ETag differently between a PROPFIND and a GET: quoted,
bare or weak. `LampSyncConditionalWrite.token` keeps only the tag, and
`namesSameRevision` compares tokens; two absent revisions name the same
nothing, one absent and one present do not. -/

structure SpelledRevision where
  weak : Bool
  quoted : Bool
  tag : Nat
  deriving DecidableEq, Repr

def revisionToken (r : SpelledRevision) : Nat := r.tag

def namesSameRevision (a b : Option SpelledRevision) : Bool :=
  a.map revisionToken == b.map revisionToken

theorem spellingsOfOneTagNameOneRevision (tag : Nat) (w1 q1 w2 q2 : Bool) :
    namesSameRevision (some ⟨w1, q1, tag⟩) (some ⟨w2, q2, tag⟩) = true := by
  simp [namesSameRevision, revisionToken]

theorem absentAndPresentNameDifferentRevisions (r : SpelledRevision) :
    namesSameRevision none (some r) = false := by
  simp [namesSameRevision]

theorem namesSameRevision_symm (a b : Option SpelledRevision) :
    namesSameRevision a b = namesSameRevision b a := by
  apply Bool.eq_iff_iff.mpr
  simp only [namesSameRevision, beq_iff_eq]
  exact eq_comm

-- `LampSyncModuleFiles.needsImport` compares tokens, so a caller must drop a
-- weak listing tag first. No revision forces the import.
def webDAVAdapterRevision (r : SpelledRevision) : Option SpelledRevision :=
  if r.weak then none else some r

def needsImportByToken (isNew samePath : Bool) (installed : Option Nat)
    (remote : Option SpelledRevision) : Bool :=
  match remote with
  | none => true
  | some r => isNew || !samePath || installed != some (revisionToken r)

theorem quotedListingOfOwnUploadMaySkip (tag : Nat) :
    needsImportByToken false true (some tag) (some ⟨false, true, tag⟩) = false := by
  simp [needsImportByToken, revisionToken]

theorem weakListingCannotSkipThroughTheAdapter (tag : Nat) (quoted : Bool) :
    needsImportByToken false true (some tag) (webDAVAdapterRevision ⟨true, quoted, tag⟩) = true := by
  simp [needsImportByToken, webDAVAdapterRevision]

theorem changedTokenRequiresImport (installed tag : Nat) (w q : Bool) (h : installed ≠ tag) :
    needsImportByToken false true (some installed) (some ⟨w, q, tag⟩) = true := by
  simp [needsImportByToken, revisionToken, h]

/-! ## Stored JSON sameness

`LampSyncJSONComparison.sameValue` compares stored JSON columns by meaning:
nothing, `null` and an empty list or object are one absence; JSON compares by
its sorted-key encoding; anything that is not JSON compares exactly as
written, whitespace included, since leading spaces in Markdown are meaning.
Classifying a string is Swift's (tested there); the comparison is this. -/

inductive StoredColumn where
  | nothing | json (canonical : Nat) | text (raw : Nat)
  deriving DecidableEq, Repr

def sameColumn : StoredColumn → StoredColumn → Bool
  | .nothing, .nothing => true
  | .json a, .json b => a == b
  | .text a, .text b => a == b
  | _, _ => false

theorem sameColumn_refl (c : StoredColumn) : sameColumn c c = true := by
  cases c <;> simp [sameColumn]

theorem sameColumn_symm (a b : StoredColumn) : sameColumn a b = sameColumn b a := by
  cases a <;> cases b <;>
    (apply Bool.eq_iff_iff.mpr; simp only [sameColumn, beq_iff_eq]; try exact eq_comm)

theorem sameColumn_trans (a b c : StoredColumn)
    (hab : sameColumn a b = true) (hbc : sameColumn b c = true) : sameColumn a c = true := by
  cases a <;> cases b <;> cases c <;> simp_all [sameColumn]

theorem textIsNeverTheSameAsJSONOrNothing (raw canonical : Nat) :
    sameColumn (.text raw) (.json canonical) = false ∧ sameColumn (.text raw) .nothing = false := by
  simp [sameColumn]

/-! ## Devices interleaving whole passes

Everything above proves one decision at a time. This runs them together:
two devices editing, pulling and publishing in any interleaving, against one
server whose writes are conditional on the revision a device read — the
`LampSyncEngine` pull-then-publish pass over `LampSyncConditionalWrite`.

Content is, per item, a version in a total order, and merging takes the later
of each: `join`. That is what the per-item rules above provide —
`mergeFile` is the least upper bound in the shared file order
(`mergeFile_least_upper`, `mergeFile_comm`, `mergeFile_assoc`), a record's
last-writer-wins time is ordered, and a deletion ledger keeps the later of
each event (`mergeTombstone_comm`, `mergeTombstone_assoc`). Two exceptions
are not a join and are outside this model: an equal-time disagreement over a
record is set aside on each device, which keeps its own copy until someone
chooses or the copies come to agree (`syncSetsEqualTimeDisagreementAside`,
`matchingContentIsNeverSetAside`). A choice wins on both devices
(`resolvedChoiceWinsOnTheOtherDevice`). The other exception is a settings
merge with no baseline, which may bring back a deletion once
(`baselessMergeRevivesAnUnseenDeletion`).

Assumed, not proved: the server honours the write condition (WebDAV does;
iCloud cannot, as the last two theorems show); each accepted write gets a new
revision; device clocks give versions whose order decides who wins — skew
changes the winner, never the theorems; and storage is durable. Steps are
atomic: a device's pass is many steps here, and any interleaving of them is
covered. -/

namespace Interleaving

abbrev Content := Nat → Nat

def join (a b : Content) : Content := fun i => max (a i) (b i)

def Covers (big small : Content) : Prop := ∀ i, small i ≤ big i

theorem join_comm (a b : Content) : join a b = join b a := by
  funext i; simp only [join]; omega

theorem join_assoc (a b c : Content) : join (join a b) c = join a (join b c) := by
  funext i; simp only [join]; omega

theorem join_idem (a : Content) : join a a = a := by
  funext i; simp only [join]; omega

theorem join_covers_left (a b : Content) : Covers (join a b) a := by
  intro i; simp only [join]; omega

theorem join_covers_right (a b : Content) : Covers (join a b) b := by
  intro i; simp only [join]; omega

theorem covers_refl (a : Content) : Covers a a := fun _ => Nat.le_refl _

theorem covers_trans (a b c : Content) (hab : Covers a b) (hbc : Covers b c) : Covers a c :=
  fun i => Nat.le_trans (hbc i) (hab i)

structure Server where
  revision : Nat
  content : Content

structure Device where
  content : Content
  seen : Option (Nat × Content)

structure World where
  server : Server
  a : Device
  b : Device

inductive Who where | a | b
  deriving DecidableEq, Repr

inductive Step where
  | edit (who : Who) (item version : Nat)
  | pull (who : Who)
  | publish (who : Who)

def World.device (w : World) : Who → Device
  | .a => w.a
  | .b => w.b

def World.setDevice (w : World) : Who → Device → World
  | .a, d => { w with a := d }
  | .b, d => { w with b := d }

def edited (item version : Nat) : Content := fun j => if j = item then version else 0

-- A pull merges the server's content in and remembers the revision it read.
-- A publish is the conditional write: accepted only while the server still
-- holds that revision, and then it holds this device's content.
def step (w : World) : Step → World
  | .edit who item version =>
    let d := w.device who
    w.setDevice who { d with content := join d.content (edited item version) }
  | .pull who =>
    let d := w.device who
    w.setDevice who ⟨join d.content w.server.content, some (w.server.revision, w.server.content)⟩
  | .publish who =>
    let d := w.device who
    match d.seen with
    | some (r, _) =>
      if r = w.server.revision then
        { (w.setDevice who { d with seen := some (r + 1, d.content) }) with
            server := ⟨r + 1, d.content⟩ }
      else w
    | none => w

def run (w : World) : List Step → World
  | [] => w
  | s :: rest => run (step w s) rest

-- What a device last read is still in it, and if the server has not moved
-- since, it is what the server holds.
def DeviceAgrees (server : Server) (d : Device) : Prop :=
  match d.seen with
  | none => True
  | some (r, c) => Covers d.content c ∧ r ≤ server.revision ∧ (r = server.revision → c = server.content)

def Agrees (w : World) : Prop := DeviceAgrees w.server w.a ∧ DeviceAgrees w.server w.b

theorem device_setDevice_same (w : World) (who : Who) (d : Device) :
    (w.setDevice who d).device who = d := by cases who <;> rfl

theorem server_setDevice (w : World) (who : Who) (d : Device) :
    (w.setDevice who d).server = w.server := by cases who <;> rfl

-- The server never loses anything: every step leaves it covering what it held.
theorem serverNeverLoses (w : World) (s : Step) (h : Agrees w) :
    Covers (step w s).server.content w.server.content := by
  cases s with
  | edit who item version =>
    simp only [step, server_setDevice]; exact covers_refl _
  | pull who =>
    simp only [step, server_setDevice]; exact covers_refl _
  | publish who =>
    have hd : DeviceAgrees w.server (w.device who) := by cases who <;> simp [World.device, h.1, h.2]
    simp only [step]
    split
    · next r c hseen =>
      split
      · next hr =>
        simp only [DeviceAgrees, hseen] at hd
        have hc := hd.2.2 hr
        subst hc
        exact hd.1
      · exact covers_refl _
    · exact covers_refl _

theorem deviceAgrees_grow (s : Server) (d d' : Device) (h : DeviceAgrees s d)
    (grow : Covers d'.content d.content) (same : d'.seen = d.seen) : DeviceAgrees s d' := by
  unfold DeviceAgrees at *
  rw [same]
  cases hs : d.seen with
  | none => trivial
  | some p =>
    rw [hs] at h
    exact ⟨covers_trans _ _ _ grow h.1, h.2.1, h.2.2⟩

theorem deviceAgrees_pulled (s : Server) (content : Content) :
    DeviceAgrees s ⟨join content s.content, some (s.revision, s.content)⟩ := by
  unfold DeviceAgrees
  exact ⟨join_covers_right _ _, Nat.le_refl _, fun _ => rfl⟩

theorem deviceAgrees_published (d : Device) (r : Nat) :
    DeviceAgrees ⟨r + 1, d.content⟩ { d with seen := some (r + 1, d.content) } := by
  unfold DeviceAgrees
  exact ⟨covers_refl _, Nat.le_refl _, fun _ => rfl⟩

-- The other device's last read is now behind the server, so nothing more is
-- claimed about it than that it is behind.
theorem deviceAgrees_afterOtherPublishes (s : Server) (d : Device) (h : DeviceAgrees s d)
    (r : Nat) (hr : r = s.revision) (content : Content) :
    DeviceAgrees ⟨r + 1, content⟩ d := by
  unfold DeviceAgrees at *
  cases hs : d.seen with
  | none => trivial
  | some p =>
    rw [hs] at h
    obtain ⟨cov, le, _⟩ := h
    refine ⟨cov, ?_, fun e => ?_⟩
    · show p.1 ≤ r + 1
      omega
    · exfalso
      have : p.1 = r + 1 := e
      omega

theorem agreesAfterStep (w : World) (s : Step) (h : Agrees w) : Agrees (step w s) := by
  obtain ⟨ha, hb⟩ := h
  cases s with
  | edit who item version =>
    cases who
    · exact ⟨deviceAgrees_grow _ _ _ ha (join_covers_left _ _) rfl, hb⟩
    · exact ⟨ha, deviceAgrees_grow _ _ _ hb (join_covers_left _ _) rfl⟩
  | pull who =>
    cases who
    · exact ⟨deviceAgrees_pulled _ _, hb⟩
    · exact ⟨ha, deviceAgrees_pulled _ _⟩
  | publish who =>
    cases who
    · simp only [step, World.device]
      split
      · next r c hseen =>
        split
        · next hr =>
          exact ⟨deviceAgrees_published _ _, deviceAgrees_afterOtherPublishes _ _ hb _ hr _⟩
        · exact ⟨ha, hb⟩
      · exact ⟨ha, hb⟩
    · simp only [step, World.device]
      split
      · next r c hseen =>
        split
        · next hr =>
          exact ⟨deviceAgrees_afterOtherPublishes _ _ ha _ hr _, deviceAgrees_published _ _⟩
        · exact ⟨ha, hb⟩
      · exact ⟨ha, hb⟩

theorem agreesAlongRun (w : World) (steps : List Step) (h : Agrees w) : Agrees (run w steps) := by
  induction steps generalizing w with
  | nil => exact h
  | cons s rest ih => exact ih _ (agreesAfterStep w s h)

-- Whatever the devices do, in whatever order, the server never loses
-- anything it held.
theorem serverNeverLosesAlongRun (w : World) (steps : List Step) (h : Agrees w) :
    Covers (run w steps).server.content w.server.content := by
  induction steps generalizing w with
  | nil => exact covers_refl _
  | cons s rest ih =>
    exact covers_trans _ _ _ (ih _ (agreesAfterStep w s h)) (serverNeverLoses w s h)

-- Devices that have not synced yet claim nothing, so any library starts out
-- agreeing.
theorem unsyncedDevicesAgree (server : Server) (a b : Content) :
    Agrees ⟨server, ⟨a, none⟩, ⟨b, none⟩⟩ := ⟨trivial, trivial⟩

-- A publish the server refuses changes nothing anywhere.
theorem refusedPublishChangesNothing (w : World) (who : Who)
    (h : ∀ r c, (w.device who).seen = some (r, c) → r ≠ w.server.revision) :
    step w (.publish who) = w := by
  simp only [step]
  split
  · next r c hseen =>
    have := h r c hseen
    simp [this]
  · rfl

-- Reading and then publishing, with nobody else publishing in between, is
-- accepted: the bundle's update, reading again after a refused write,
-- succeeds unless another device publishes again inside it.
theorem pullThenPublishIsAccepted (w : World) (who : Who) :
    (run w [.pull who, .publish who]).server =
      ⟨w.server.revision + 1, join (w.device who).content w.server.content⟩ := by
  cases who <;> simp [run, step, World.device, World.setDevice]

-- What an accepted publish put on the server stays there, whatever happens
-- after.
theorem publishedContentIsNeverLost (w : World) (who : Who) (h : Agrees w)
    (steps : List Step) :
    Covers (run (run w [.pull who, .publish who]) steps).server.content
      (join (w.device who).content w.server.content) := by
  have hAgree : Agrees (run w [.pull who, .publish who]) := agreesAlongRun _ _ h
  have hLater := serverNeverLosesAlongRun _ steps hAgree
  rw [pullThenPublishIsAccepted] at hLater
  exact hLater

-- Once editing stops, one quiet round brings both devices and the server to
-- the same content: everything any of them held.
theorem aQuietRoundConverges (w : World) :
    let after := run w [.pull .a, .publish .a, .pull .b, .publish .b, .pull .a]
    after.a.content = after.b.content ∧
    after.b.content = after.server.content ∧
    after.server.content = join (join w.a.content w.b.content) w.server.content := by
  simp only [run, step, World.device, World.setDevice, ↓reduceIte]
  refine ⟨?_, ?_, ?_⟩
  all_goals first | trivial | (funext i; simp only [join]; omega)

/-! ### Without the condition

iCloud's provider path has no server-side precondition: a write replaces
whatever is there. On the same schedule as the theorem below, a conditional
write keeps the other device's edit, and an unconditional one loses it. -/

def publishUnconditionally (w : World) (who : Who) : World :=
  let d := w.device who
  { w with server := ⟨w.server.revision + 1, d.content⟩ }

def blank : World := ⟨⟨0, fun _ => 0⟩, ⟨fun _ => 0, none⟩, ⟨fun _ => 0, none⟩⟩

-- Both read; B edits item 1 and publishes; A, whose read is now stale,
-- publishes too.
theorem conditionalPublishKeepsTheOtherEdit :
    (run blank [.pull .a, .pull .b, .edit .b 1 5, .publish .b, .publish .a]).server.content 1 = 5 := by
  simp [run, step, blank, World.device, World.setDevice, join, edited]

theorem unconditionalPublishLosesTheOtherEdit :
    (publishUnconditionally
      (publishUnconditionally (run blank [.pull .a, .pull .b, .edit .b 1 5]) .b) .a).server.content 1 = 0 := by
  simp [run, step, blank, World.device, World.setDevice, join, publishUnconditionally]

end Interleaving

/-! ## Connecting rules for conformance

Two older rules are stated over shapes the Swift code does not use. These say
what the Swift decision computes and prove it agrees with the rule. -/

-- `LampSyncMerge.shouldReplaceFile` answers whether an incoming file replaces
-- the current one: whether `mergeFile` chooses it and it is not the same.
def replaceFile (current incoming : FileVersion) : Bool :=
  mergeFile current incoming == incoming && current != incoming

theorem replacedFileIsWhatMergeChooses (current incoming : FileVersion)
    (h : replaceFile current incoming = true) : mergeFile current incoming = incoming := by
  simp [replaceFile] at h
  exact h.1

theorem keptFileIsWhatMergeChooses (current incoming : FileVersion)
    (h : replaceFile current incoming = false) : mergeFile current incoming = current := by
  unfold replaceFile at h
  unfold mergeFile at *
  split at h <;> simp_all

/-! ## The per-file library (design B)

Each module is its own file, and the manifest in the settings bundle says
which files belong to the library (`LampSyncLibraryManifest`). Per path it
keeps two stamps: the latest write and the latest deletion, each a time and
the revision it concerned. Revisions are opaque, so numbers here. -/

abbrev Stamp := Option Nat × Option Nat

-- An absent time or revision orders before any present one.
def optKey : Option Nat → Nat
  | none => 0
  | some n => n + 1

theorem optKey_inj {a b : Option Nat} (h : optKey a = optKey b) : a = b := by
  cases a <;> cases b <;> simp_all [optKey]

-- Stamps order by time, then by revision, so equal times still pick one the
-- same way on every device.
def stampLE (a b : Stamp) : Prop :=
  optKey a.1 < optKey b.1 ∨ (optKey a.1 = optKey b.1 ∧ optKey a.2 ≤ optKey b.2)

instance (a b : Stamp) : Decidable (stampLE a b) := by
  unfold stampLE; infer_instance

theorem stampLE_refl (a : Stamp) : stampLE a a := by unfold stampLE; omega

theorem stampLE_total (a b : Stamp) : stampLE a b ∨ stampLE b a := by unfold stampLE; omega

theorem stampLE_trans {a b c : Stamp} (h1 : stampLE a b) (h2 : stampLE b c) : stampLE a c := by
  unfold stampLE at *; omega

theorem stampLE_antisymm {a b : Stamp} (h1 : stampLE a b) (h2 : stampLE b a) : a = b := by
  unfold stampLE at h1 h2
  exact Prod.ext (optKey_inj (by omega)) (optKey_inj (by omega))

def laterStamp (a b : Stamp) : Stamp := if stampLE a b then b else a

theorem laterStamp_left (a b : Stamp) : stampLE a (laterStamp a b) := by
  unfold laterStamp; split
  · assumption
  · exact stampLE_refl a

theorem laterStamp_right (a b : Stamp) : stampLE b (laterStamp a b) := by
  unfold laterStamp; split
  · exact stampLE_refl b
  · rename_i h; exact (stampLE_total a b).resolve_left h

theorem laterStamp_cases (a b : Stamp) : laterStamp a b = a ∨ laterStamp a b = b := by
  unfold laterStamp; split <;> simp

theorem laterStamp_comm (a b : Stamp) : laterStamp a b = laterStamp b a :=
  stampLE_antisymm
    (by rcases laterStamp_cases a b with h | h <;> rw [h]
        · exact laterStamp_right b a
        · exact laterStamp_left b a)
    (by rcases laterStamp_cases b a with h | h <;> rw [h]
        · exact laterStamp_right a b
        · exact laterStamp_left a b)

theorem laterStamp_idem (a : Stamp) : laterStamp a a = a := by
  rcases laterStamp_cases a a with h | h <;> exact h

theorem laterStamp_assoc (a b c : Stamp) :
    laterStamp (laterStamp a b) c = laterStamp a (laterStamp b c) := by
  have la := stampLE_trans (laterStamp_left a b) (laterStamp_left (laterStamp a b) c)
  have lb := stampLE_trans (laterStamp_right a b) (laterStamp_left (laterStamp a b) c)
  have lc := laterStamp_right (laterStamp a b) c
  have ra := laterStamp_left a (laterStamp b c)
  have rb := stampLE_trans (laterStamp_left b c) (laterStamp_right a (laterStamp b c))
  have rc := stampLE_trans (laterStamp_right b c) (laterStamp_right a (laterStamp b c))
  apply stampLE_antisymm
  · rcases laterStamp_cases (laterStamp a b) c with h | h <;> rw [h]
    · rcases laterStamp_cases a b with h' | h' <;> rw [h'] <;> assumption
    · assumption
  · rcases laterStamp_cases a (laterStamp b c) with h | h <;> rw [h]
    · assumption
    · rcases laterStamp_cases b c with h' | h' <;> rw [h'] <;> assumption

structure ManifestEntry where
  presentSince : Option Nat
  revision : Option Nat
  deletedAt : Option Nat
  deletedRevision : Option Nat
  deriving DecidableEq, Repr

def ManifestEntry.written (e : ManifestEntry) : Stamp := (e.presentSince, e.revision)
def ManifestEntry.deleted (e : ManifestEntry) : Stamp := (e.deletedAt, e.deletedRevision)

def ManifestEntry.withStamps (w d : Stamp) : ManifestEntry := ⟨w.1, w.2, d.1, d.2⟩

@[simp] theorem ManifestEntry.written_withStamps (w d : Stamp) :
    (ManifestEntry.withStamps w d).written = w := rfl

@[simp] theorem ManifestEntry.deleted_withStamps (w d : Stamp) :
    (ManifestEntry.withStamps w d).deleted = d := rfl

def emptyEntry : ManifestEntry := ⟨none, none, none, none⟩

-- Two manifests merge path by path, keeping the later of each stamp.
def mergeManifestEntry (a b : ManifestEntry) : ManifestEntry :=
  .withStamps (laterStamp a.written b.written) (laterStamp a.deleted b.deleted)

theorem mergeManifestEntry_comm (a b : ManifestEntry) :
    mergeManifestEntry a b = mergeManifestEntry b a := by
  simp [mergeManifestEntry, laterStamp_comm]

theorem mergeManifestEntry_assoc (a b c : ManifestEntry) :
    mergeManifestEntry (mergeManifestEntry a b) c = mergeManifestEntry a (mergeManifestEntry b c) := by
  simp only [mergeManifestEntry, ManifestEntry.written_withStamps,
    ManifestEntry.deleted_withStamps, laterStamp_assoc]

theorem mergeManifestEntry_idem (a : ManifestEntry) : mergeManifestEntry a a = a := by
  simp only [mergeManifestEntry, laterStamp_idem]; rfl

-- A file is a member while it was written after its latest deletion. Equal
-- times are a deletion, as the other ledgers rule.
def entryIsMember (e : ManifestEntry) : Bool :=
  match e.presentSince, e.deletedAt with
  | none, _ => false
  | some _, none => true
  | some p, some d => Decidable.decide (d < p)

-- Two copies of the manifest can record one path in bytes that differ and are
-- equal as text. Joined, they are one entry, so the merge stops, unless both
-- are the same deletion, equal in all four stamps.
def respellingStops (ours theirs : ManifestEntry) : Bool :=
  entryIsMember ours || ours.deletedAt.isNone || Decidable.decide (ours ≠ theirs)

-- Then the join is the entry the current copy has, and nothing is deleted
-- that this copy alone would have left.
theorem theSameDeletionRespelledChangesNothing (ours theirs : ManifestEntry)
    (h : respellingStops ours theirs = false) :
    mergeManifestEntry ours theirs = ours ∧ entryIsMember ours = false := by
  simp only [respellingStops, Bool.or_eq_false_iff, decide_eq_false_iff_not, Decidable.not_not] at h
  obtain ⟨⟨member, _⟩, same⟩ := h
  exact ⟨by rw [← same, mergeManifestEntry_idem], member⟩

theorem equalTimeDeletesAFile (t : Nat) (r d : Option Nat) :
    entryIsMember ⟨some t, r, some t, d⟩ = false := by
  simp [entryIsMember]

-- Devices that merged the same manifests, in any order, agree on membership.
theorem membershipIgnoresMergeOrder (a b : ManifestEntry) :
    entryIsMember (mergeManifestEntry a b) = entryIsMember (mergeManifestEntry b a) := by
  rw [mergeManifestEntry_comm]

-- A write recorded over the revision the manifest holds is that write's
-- successor, and is stamped after it, so a slow clock cannot make the later
-- write lose. Any other write takes the later stamp.
def recordWrite (e : ManifestEntry) (rev previous : Option Nat) (time : Nat) : ManifestEntry :=
  if e.revision = previous then
    { e with presentSince := some (max time ((e.presentSince.map (· + 1)).getD time)),
             revision := rev }
  else .withStamps (laterStamp e.written (some time, rev)) e.deleted

theorem successorWriteIsStampedLater (e : ManifestEntry) (rev : Option Nat) (time p : Nat)
    (h : e.presentSince = some p) :
    ∃ q, (recordWrite e rev e.revision time).presentSince = some q ∧ p < q := by
  simp [recordWrite, h]; omega

-- Whichever branch records it, a write is stamped no earlier than it was made.
theorem recordedWriteIsNoEarlier (e : ManifestEntry) (rev previous : Option Nat) (time : Nat) :
    ∃ q, (recordWrite e rev previous time).presentSince = some q ∧ time ≤ q := by
  unfold recordWrite
  split
  · exact ⟨_, rfl, Nat.le_max_left _ _⟩
  · have h := laterStamp_right e.written (some time, rev)
    unfold stampLE at h
    revert h
    generalize laterStamp e.written (some time, rev) = s
    obtain ⟨s1, s2⟩ := s
    cases s1 <;> simp [ManifestEntry.withStamps, optKey] <;> omega

-- So a copy written after a deletion comes out a member, on either branch.
theorem writeAfterDeletionIsMember (e : ManifestEntry) (rev previous : Option Nat)
    (time d : Nat) (hd : e.deletedAt = some d) (hlater : d < time) :
    entryIsMember (recordWrite e rev previous time) = true := by
  obtain ⟨q, hq, hle⟩ := recordedWriteIsNoEarlier e rev previous time
  have hdel : (recordWrite e rev previous time).deletedAt = some d := by
    unfold recordWrite; split <;> simp [ManifestEntry.withStamps, ManifestEntry.deleted, hd]
  simp [entryIsMember, hq, hdel]; omega

-- Whether a copy at `r` is the one a tombstone deleted, or the write it
-- recorded before that. A tombstone with neither recorded matches any copy.
def deletesRevision (e : ManifestEntry) (r : Nat) : Bool :=
  match e.revision, e.deletedRevision with
  | none, none => true
  | a, b => a == some r || b == some r

-- Whether a tombstone says which copy it is of. One that doesn't deletes any,
-- and can't tell the deleted copy from one written since.
def namesACopy (e : ManifestEntry) : Bool := e.revision.isSome || e.deletedRevision.isSome

def removeFile (e : ManifestEntry) (time : Nat) (rev : Option Nat) : ManifestEntry :=
  .withStamps e.written (laterStamp e.deleted (some time, rev))

-- Adopting a file found on the server: one dropped in by hand, or one a pass
-- wrote and ended before recording. The deleted copy, waiting to be reaped,
-- is never adopted; anything else put back is, after the deletion.
def adoptFile (e : ManifestEntry) (rev time : Nat) : ManifestEntry :=
  if entryIsMember e then
    if e.revision.isNone then { e with revision := some rev } else e
  else if e.deletedAt.isSome && deletesRevision e rev then e
  else { e with presentSince := some (max time (((later e.presentSince e.deletedAt).map (· + 1)).getD time)),
                revision := some rev }

theorem adoptionNeverUndoesADeletion (e : ManifestEntry) (r t : Nat)
    (hm : entryIsMember e = false) (hd : e.deletedAt.isSome = true) (hr : deletesRevision e r = true) :
    adoptFile e r t = e := by
  simp [adoptFile, hm, hd, hr]

theorem aCopyPutBackIsAdopted (e : ManifestEntry) (r t d : Nat)
    (hm : entryIsMember e = false) (hd : e.deletedAt = some d) (hr : deletesRevision e r = false) :
    entryIsMember (adoptFile e r t) = true := by
  have bound : ∃ m, later e.presentSince (some d) = some m ∧ d ≤ m := by
    cases e.presentSince <;> simp [later] <;> omega
  obtain ⟨m, hl, hle⟩ := bound
  unfold adoptFile
  rw [hm]
  simp only [hd, hr, hl, Option.isSome_some, Bool.and_false, Bool.false_eq_true, ite_false,
    Option.map_some, Option.getD_some]
  simp [entryIsMember]; omega

-- A deletion is remembered for 180 days, in milliseconds.
def tombstoneLifetime : Nat := 180 * 24 * 60 * 60 * 1000

-- A tombstone goes once it is older than that, and, for a listed kind, once
-- its file is gone too: until then it is what tells devices to reap it.
def pruneTombstone (e : ManifestEntry) (now : Nat) (listed present : Bool) : Bool :=
  !entryIsMember e
    && (match e.deletedAt with | some d => Decidable.decide (d + tombstoneLifetime ≤ now) | none => false)
    && (!listed || !present)

theorem pruneNeverDropsAMember (e : ManifestEntry) (now : Nat) (listed present : Bool)
    (h : entryIsMember e = true) : pruneTombstone e now listed present = false := by
  simp [pruneTombstone, h]

theorem pruneWaitsForTheReap (e : ManifestEntry) (now : Nat) :
    pruneTombstone e now true true = false := by
  simp [pruneTombstone]

-- The cost accepted with the lifetime: once a tombstone is pruned, a device
-- offline for longer still holds the file and records it again, at the time
-- it last saved it, which predates the deletion. It comes back.
theorem tombstoneLifetimeCost :
    let deleted := ⟨some 1, some 1, some 5, some 1⟩
    pruneTombstone deleted (5 + tombstoneLifetime) false false = true
      ∧ entryIsMember (recordWrite emptyEntry (some 1) none 1) = true := by
  decide

-- Whether the manifest ended a pass holding a deletion it did not hold
-- before: the tombstone having been *taken*, rather than asked for.
--
-- A pass asks for one on every path its client says it has deleted, and
-- whether that is news is the client's business, not the manifest's. The
-- phone's deletions are a queue it clears. The Mac's come from ledgers that
-- keep their records for ever — every deck it has deleted, every highlight
-- set — so it asks for the same tombstones on every pass and the manifest
-- already holds them all.
--
-- Which is why anything done *because* a deletion was recorded has to read
-- this. The Mac's record of its removed modules read the asks instead, and so
-- rewrote itself on every pass; that file's date is read as a sign of work to
-- publish, so the Mac saw work every time it published and ran a pass every
-- six seconds for as long as it was open. (`recordsAdeletion`.)
def recordsAdeletion (before after : Option ManifestEntry) : Bool :=
  match after with
  | none => false
  | some a =>
    !entryIsMember a && (a.deleted != (before.bind (·.deletedAt), before.bind (·.deletedRevision)))

-- The case that bit: the same deletion, asked for again.
theorem thesameDeletionAskedForAgainIsNotRecorded (e : ManifestEntry)
    (gone : entryIsMember e = false) :
    recordsAdeletion (some e) (some e) = false := by
  simp [recordsAdeletion, gone, ManifestEntry.deleted]

-- And one this very update pruned: asked for past its lifetime, added and
-- dropped inside one change, leaving nothing for a caller to act on.
theorem adeletionPrunedByTheSameUpdateIsNotRecorded (before : Option ManifestEntry) :
    recordsAdeletion before none = false := by
  simp [recordsAdeletion]

-- A member is never a deletion, whatever was asked.
theorem amemberIsNeverArecordedDeletion (before : Option ManifestEntry) (a : ManifestEntry)
    (member : entryIsMember a = true) :
    recordsAdeletion before (some a) = false := by
  simp [recordsAdeletion, member]

-- What it does report. A path the manifest knew nothing of, now tombstoned;
-- and one whose deletion has moved on since, because the tombstone there now
-- is not the one that was. Concrete, since the interesting content is the
-- comparison and not the arithmetic: presentSince 1, deleted at 5, then 9.
theorem afirstDeletionIsRecorded :
    recordsAdeletion none (some ⟨some 1, none, some 5, none⟩) = true := by decide

theorem alaterDeletionIsRecordedAgain :
    recordsAdeletion (some ⟨some 1, none, some 5, none⟩) (some ⟨some 1, none, some 9, none⟩)
      = true := by decide

-- The same deletion recorded under a different revision is news too: a
-- caller told the file went at one revision and then another has had two
-- different things happen to it.
theorem thesameTimeAtAnotherRevisionIsRecorded :
    recordsAdeletion (some ⟨some 1, none, some 5, some 2⟩) (some ⟨some 1, none, some 5, some 3⟩)
      = true := by decide

/-! ### Editable modules

For one module ID and kind, bytes ranks the portable fields in their UTF-8
order. No time sorts below even a recorded zero. -/

structure ModuleRecord where
  renamedAt : Option Nat
  bytes : Nat
  deriving DecidableEq, Repr

def recordAfter (a b : ModuleRecord) : Prop :=
  optKey a.renamedAt > optKey b.renamedAt ∨
    (a.renamedAt = b.renamedAt ∧ a.bytes > b.bytes)

instance (a b : ModuleRecord) : Decidable (recordAfter a b) := by
  unfold recordAfter; infer_instance

def joinRecord (a b : ModuleRecord) : ModuleRecord := if recordAfter a b then a else b

theorem aLaterRenameWins (a b : ModuleRecord) (h : optKey a.renamedAt > optKey b.renamedAt) :
    joinRecord a b = a := by
  simp [joinRecord, recordAfter, h]

theorem aRecordWithNoTimeNeverRenames (t a b : Nat) :
    joinRecord ⟨none, a⟩ ⟨some t, b⟩ = ⟨some t, b⟩ := by
  simp [joinRecord, recordAfter, optKey]

theorem joinRecord_comm (a b : ModuleRecord) : joinRecord a b = joinRecord b a := by
  obtain ⟨ta, x⟩ := a
  obtain ⟨tb, y⟩ := b
  by_cases h : ta = tb
  · subst tb
    simp [joinRecord, recordAfter]
    split <;> split <;> simp_all <;> omega
  · have ne : optKey ta ≠ optKey tb := fun e => h (optKey_inj e)
    simp [joinRecord, recordAfter, h, Ne.symm h]
    split <;> split <;> first | rfl | omega

theorem joinRecord_assoc (a b c : ModuleRecord) :
    joinRecord (joinRecord a b) c = joinRecord a (joinRecord b c) := by
  have inj : ∀ x y, x = y ↔ optKey x = optKey y :=
    fun _ _ => ⟨congrArg optKey, optKey_inj⟩
  unfold joinRecord recordAfter
  simp only [inj]
  repeat' split
  all_goals first | rfl | omega

theorem joinRecord_idem (a : ModuleRecord) : joinRecord a a = a := by
  simp [joinRecord]

def stampRecord (now : Nat) (held : Option Nat) : Nat :=
  match held with
  | none => now
  | some t => max now (t + 1)

theorem aRenameHoldsWhereItWasMade (now : Nat) (held : ModuleRecord) (bytes : Nat) :
    let edit : ModuleRecord := ⟨some (stampRecord now held.renamedAt), bytes⟩
    joinRecord held edit = edit := by
  intro edit
  rw [joinRecord_comm]
  apply aLaterRenameWins
  cases h : held.renamedAt <;> simp [edit, stampRecord, h, optKey] <;> omega

def moduleFileReadOnly : Option Nat → Bool
  | none => false
  | some flag => flag != 1

inductive ArrivalRoute where
  | mergeCollection | mergeModule | install
  deriving DecidableEq, Repr

def arrivalRoute (collection heldEditable : Bool) : ArrivalRoute :=
  if collection then .mergeCollection else if heldEditable then .mergeModule else .install

inductive ModuleRemoval where
  | absent | changed | remove
  deriving DecidableEq, Repr

-- A revision names the database, the module's lifetime and its change count.
def moduleRemoval (held : Bool) (gathered current : Option Nat) : ModuleRemoval :=
  if !held then .absent
  else if gathered = none ∨ gathered = current then .remove
  else .changed

theorem aModuleEditedDuringThePassIsKept (gathered : Nat) (current : Option Nat)
    (moved : some gathered ≠ current) :
    moduleRemoval true (some gathered) current = .changed := by
  simp [moduleRemoval, moved]

inductive RemovalFate where
  | goesWithModule | rescued
  deriving DecidableEq, Repr

-- The last agreed export lists a save second for each key it covers.
-- A missing list and a missing key both give none.
def removalFate (pending exportAgreed : Bool) (listed : Option Nat)
    (second : Nat) (authored : Bool) : RemovalFate :=
  if !authored then .goesWithModule
  else if pending || (!exportAgreed && listed != some second) then .rescued
  else .goesWithModule

theorem anUnsyncedRowIsNeverDeleted (pending : Bool) (listed : Option Nat) (second : Nat)
    (unsynced : listed ≠ some second) :
    removalFate pending false listed second true = .rescued := by
  simp [removalFate, unsynced]

theorem aPendingConflictIsRescued (exportAgreed : Bool) (listed : Option Nat) (second : Nat) :
    removalFate true exportAgreed listed second true = .rescued := by
  simp [removalFate]

theorem anAgreedExportRescuesOnlyConflicts (pending : Bool) (listed : Option Nat) (second : Nat) :
    removalFate pending true listed second true = .rescued ↔ pending = true := by
  cases pending <;> simp [removalFate]

theorem aMissingListRescuesEveryRow (pending : Bool) (second : Nat) :
    removalFate pending false none second true = .rescued :=
  anUnsyncedRowIsNeverDeleted pending none second (by simp)

-- Shortening a list can omit this key, but cannot change its second.
theorem aShorterListNeverRescuesLess (pending exportAgreed : Bool)
    (listed shorter : Option Nat) (second : Nat) (authored : Bool)
    (subset : shorter = none ∨ shorter = listed)
    (rescued : removalFate pending exportAgreed listed second authored = .rescued) :
    removalFate pending exportAgreed shorter second authored = .rescued := by
  rcases subset with rfl | rfl
  · cases authored <;> cases exportAgreed <;> simp_all [removalFate]
  · exact rescued

theorem anEmptyWritingHasNothingToRescue (pending exportAgreed : Bool)
    (listed : Option Nat) (second : Nat) :
    removalFate pending exportAgreed listed second false = .goesWithModule := by
  simp [removalFate]

-- A file removed here waits in a queue, with the servers it is for: those the
-- file records named (`LampSyncRemovedModules`). `judged` says a pass has asked
-- its records too, before sending or fetching anything.
inductive QueuedRemoval where
  | acts | waits | dropped
  deriving DecidableEq, Repr

def queuedRemoval (namedHere namedElsewhere judged : Bool) : QueuedRemoval :=
  if namedHere then .acts
  else if namedElsewhere || !judged then .waits
  else .dropped

theorem aRemovalNamedElsewhereAsksNothingHere (namedElsewhere judged : Bool) :
    queuedRemoval false namedElsewhere judged ≠ .acts := by
  cases namedElsewhere <;> cases judged <;> simp [queuedRemoval]

theorem aNamedRemovalIsNeverDropped (namedHere namedElsewhere judged : Bool)
    (named : (namedHere || namedElsewhere) = true) :
    queuedRemoval namedHere namedElsewhere judged ≠ .dropped := by
  cases namedHere <;> cases namedElsewhere <;> simp_all [queuedRemoval]

theorem anUnjudgedRemovalIsNeverDropped (namedHere namedElsewhere : Bool) :
    queuedRemoval namedHere namedElsewhere false ≠ .dropped := by
  cases namedHere <;> simp [queuedRemoval]

theorem aRemovalForNoServerIsDropped : queuedRemoval false false true = .dropped := rfl

-- A server is an address and an account there. A name and a pass at one
-- address are of the same server where their accounts are the same, or, where
-- either has none, where this device has only ever been one there.
def removalNamesServer (name here : Option Nat) (several : Bool) : Bool :=
  match name, here with
  | some name, some here => name == here
  | _, _ => !several

theorem aRemovalNeverActsForAnotherAccount (name here : Nat) (several : Bool) (other : name ≠ here) :
    removalNamesServer (some name) (some here) several = false := by
  simp [removalNamesServer, other]

theorem whereThereWereSeveralOnlyAnAccountTells (name here : Option Nat)
    (told : removalNamesServer name here true = true) : ∃ account, name = some account ∧ here = some account := by
  cases name <;> cases here <;> simp_all [removalNamesServer]

-- Whose the file records of one address are (`LampSyncFileRecords`): the
-- account of the last pass to finish there. From the start of one for another
-- account until any finishes they are nobody's, and name nothing, unless it
-- stopped with nothing exchanged (`recordsAtStop`). Where nobody had said, as
-- after an update, the first account to begin speaks for them (`begun`), and
-- a pass that finishes still asks which files are its own.
inductive RecordsOf where
  | nobodySaid | between | begun (n : Nat) | account (n : Nat)
  deriving DecidableEq, Repr

def recordsAtStart (before : RecordsOf) (empty : Bool) : Option Nat → RecordsOf
  | none => before
  | some here =>
    if empty then .account here
    else match before with
      | .nobodySaid => .begun here
      | .between => .between
      | .begun n => if n == here then .begun here else .between
      | .account n => if n == here then .account here else .between

def recordsAtEnd (before : RecordsOf) : Option Nat → RecordsOf
  | none => if before == .between then .nobodySaid else before
  | some here => .account here

theorem noPassRunsOnAnothersRecords (before : RecordsOf) (here other : Nat) (differs : other ≠ here) :
    recordsAtStart before false (some here) ≠ .account other
      ∧ recordsAtStart before false (some here) ≠ .begun other := by
  cases before with
  | nobodySaid => simpa [recordsAtStart] using Ne.symm differs
  | between => simp [recordsAtStart]
  | begun n => by_cases same : n = here <;> simp_all [recordsAtStart, Ne.symm differs]
  | account n => by_cases same : n = here <;> simp_all [recordsAtStart, Ne.symm differs]

theorem aStoppedPassLeavesThemNobodys (here next : Nat) (differs : next ≠ here) :
    recordsAtStart (recordsAtStart (.account here) false (some next)) false (some here) = .between := by
  simp [recordsAtStart, Ne.symm differs]

-- A pass that stopped. Where it exchanged nothing, as with no network, they
-- are whose they were before it began.
def recordsAtStop (before : RecordsOf) (exchanged : Bool) (began : RecordsOf) : RecordsOf :=
  if exchanged then began else before

theorem aPassThatMetNobodyChangesNothing (before : RecordsOf) (empty : Bool) (here : Option Nat) :
    recordsAtStop before false (recordsAtStart before empty here) = before := rfl

-- However many passes are killed or cut off, an update costs one account
-- nothing. Only another that has been there takes the records from it.
theorem unfinishedPassesKeepTheirAccountsRecords (here : Nat) (exchanged : Bool) :
    recordsAtStart .nobodySaid false (some here) = .begun here
      ∧ recordsAtStart (.begun here) false (some here) = .begun here
      ∧ recordsAtStop (.begun here) exchanged (recordsAtStart (.begun here) false (some here)) = .begun here := by
  cases exchanged <;> simp [recordsAtStart, recordsAtStop]

theorem anotherAccountAfterAnUnfinishedPassMakesThemNobodys (here other : Nat) (differs : other ≠ here) :
    recordsAtStart (.begun other) false (some here) = .between := by
  simp [recordsAtStart, differs]

theorem aFinishedPassMakesThemItsOwn (before : RecordsOf) (here : Nat) :
    recordsAtEnd before (some here) = .account here := rfl

-- What the file records say has passed between this library and a server of
-- one deck (`LampSyncDecksAtServer`). A deletion passes between them only by
-- that: a deck one of them never had from the other is its own.
inductive DeckStanding where
  | agreed | sent | apart
  deriving DecidableEq, Repr

-- The server's copy of a deck that was only sent, once it is asked for.
inductive SentCopy where
  | unknown | anothers | sentFromHere
  deriving DecidableEq, Repr

inductive DeckSending where
  | goes | stays | waits
  deriving DecidableEq, Repr

def deckStanding (named digest revision unanswered : Bool) : DeckStanding :=
  if !named then .apart
  else if digest || revision then .agreed
  else if unanswered then .sent
  else .apart

def takesDeckDeletion (standing : DeckStanding) : Bool := standing == .agreed

def sendsDeckDeletion (standing : DeckStanding) (copy : SentCopy) : DeckSending :=
  match standing, copy with
  | .agreed, _ => .goes
  | .apart, _ => .stays
  | .sent, .sentFromHere => .goes
  | .sent, .anothers => .stays
  | .sent, .unknown => .waits

theorem noDeckGoesFromAServerThatNeverHadIt (digest revision unanswered : Bool) (copy : SentCopy) :
    sendsDeckDeletion (deckStanding false digest revision unanswered) copy = .stays := by
  simp [deckStanding, sendsDeckDeletion]

theorem noServerDeletesADeckItNeverHad (digest revision unanswered : Bool) :
    takesDeckDeletion (deckStanding false digest revision unanswered) = false := by
  simp [deckStanding, takesDeckDeletion]

-- Either half of a record is enough, as an older build can leave one.
theorem anAgreedDeckGoesBothWays (digest revision unanswered : Bool) (copy : SentCopy)
    (agreed : (digest || revision) = true) :
    takesDeckDeletion (deckStanding true digest revision unanswered) = true
      ∧ sendsDeckDeletion (deckStanding true digest revision unanswered) copy = .goes := by
  simp [deckStanding, takesDeckDeletion, sendsDeckDeletion, agreed]

theorem aDeckOnlySentGoesOnlyAsItWasSent (copy : SentCopy)
    (goes : sendsDeckDeletion .sent copy = .goes) : copy = .sentFromHere := by
  cases copy <;> simp_all [sendsDeckDeletion]

inductive Holding where
  | absent | installed | editable
  deriving DecidableEq, Repr

def holdingAfterArrival (held : Holding) : Holding :=
  match arrivalRoute false (held == .editable) with
  | .mergeModule => .editable
  | .install => .installed
  | .mergeCollection => held

-- Making an installed module editable is separate from adding an unknown
-- file to the manifest. It happens before the next gather, after the ledger.
def adoptsInstalled (adopts readOnly repeatedVerse idRefused : Bool) : Bool :=
  adopts && !readOnly && !repeatedVerse && !idRefused

-- A missing result drops the row. A kept row carries its resulting ledger
-- entry, unchanged unless a first adoption records the reader's choice.
-- The stored row is in seconds, the choice and the ledger in milliseconds.
def adoptedItem (first : Bool) (picked : Option Nat) (own : Nat) (t : Tombstone) :
    Option Tombstone :=
  match first, picked with
  | true, some p => some (stampSet (max p (own * 1000)) t)
  | _, _ => if tombstoneDeletesSecondsCopy t (some own) then none else some t

theorem aPickedInstallKeepsEveryItem (p own : Nat) (t : Tombstone) :
    ∃ kept, adoptedItem true (some p) own t = some kept ∧
      tombstoneDeletesSecondsCopy kept (some own) = false ∧
      ∃ s, kept.presentSince = some s ∧ p ≤ s ∧ own * 1000 ≤ s := by
  refine ⟨stampSet (max p (own * 1000)) t, rfl, ?_⟩
  obtain ⟨hd, s, hs, hle, hlt⟩ := stampSet_fields (max p (own * 1000)) t
  generalize stampSet (max p (own * 1000)) t = kept at hd hs ⊢
  rcases kept with ⟨tp, td⟩
  simp only at hd hs
  subst hs hd
  exact ⟨aRecordedSaveOutlivesAnEarlierDeletion s _ _ (by omega) hlt, s, rfl, by omega, by omega⟩

theorem anUndatedInstallRecordsNothing (first : Bool) (own : Nat) (t : Tombstone) :
    adoptedItem first none own t =
      if tombstoneDeletesSecondsCopy t (some own) then none else some t := by
  cases first <;> rfl

theorem aRetryAppliesTheLedger (picked : Option Nat) (own : Nat) (t : Tombstone) :
    adoptedItem false picked own t =
      if tombstoneDeletesSecondsCopy t (some own) then none else some t := rfl

def holdingAfterAdoption (adopts : Bool) (flag : Option Nat)
    (repeated idRefused : Bool) : Holding → Holding
  | .installed =>
    if adoptsInstalled adopts (moduleFileReadOnly flag) repeated idRefused then
      .editable
    else .installed
  | other => other

theorem aReadOnlyFileIsNeverAdopted (flag : Option Nat) (readOnly : moduleFileReadOnly flag = true)
    (adopts repeated idRefused : Bool) :
    holdingAfterAdoption adopts flag repeated idRefused .installed = .installed := by
  simp [holdingAfterAdoption, adoptsInstalled, readOnly]

theorem aClientThatDoesNotAdoptInstallsEveryModule (held : Holding) (h : held ≠ .editable)
    (flag : Option Nat) (repeated idRefused : Bool) :
    holdingAfterAdoption false flag repeated idRefused (holdingAfterArrival held)
      = .installed := by
  cases held <;> first | rfl | contradiction

theorem adoptionEndsADisagreement (held : Holding) (flag : Option Nat)
    (eligible : moduleFileReadOnly flag = false) :
    holdingAfterAdoption true flag false false (holdingAfterArrival held) = .editable := by
  cases held <;> simp [holdingAfterArrival, arrivalRoute, holdingAfterAdoption, adoptsInstalled, eligible]

theorem aDisagreementWithoutAdoptionIsStable (flag : Option Nat)
    (repeated idRefused : Bool) :
    holdingAfterAdoption false flag repeated idRefused (holdingAfterArrival .installed)
      = .installed ∧
    holdingAfterAdoption false flag repeated idRefused (holdingAfterArrival .editable)
      = .editable := ⟨rfl, rfl⟩

def answersOwnExport (unchanged : Bool) (held arrived : ModuleRecord) : Bool :=
  unchanged && Decidable.decide (joinRecord held arrived = arrived)

-- Count only rows in the resulting export. A key absent from the file has no
-- answer, nor has one whose row there the ledger deletes: a later save here isn't
-- in the file for that. A tie set aside waits for the reader's choice.
def fileAnswers (outcome : ImportOutcome) (sameContent : Bool) : Bool :=
  match outcome with
  | .takeIncoming | .setAside => true
  | .keepLocal => sameContent
  | .stop => false

def exportAnswersTheFile (unchanged heldBeyondFile : Bool) : Bool :=
  unchanged && !heldBeyondFile

-- Each key stands for a digest. Only equality of marks matters.
def offersSomethingNew {α : Type} [DecidableEq α]
    (remembered offers : List (Nat × α)) : Bool :=
  offers.any fun (key, mark) => remembered.lookup key != some mark

theorem anOfferIsNeverRepeated {α : Type} [DecidableEq α]
    (remembered offers : List (Nat × α))
    (known : ∀ row ∈ offers, remembered.lookup row.1 = some row.2) :
    offersSomethingNew remembered offers = false := by
  apply List.any_eq_false.mpr
  intro row h
  simp [known row h]

theorem aNewMarkIsOffered {α : Type} [DecidableEq α]
    (remembered offers : List (Nat × α)) (key : Nat) (mark : α)
    (held : (key, mark) ∈ offers) (fresh : remembered.lookup key ≠ some mark) :
    offersSomethingNew remembered offers = true := by
  apply List.any_eq_true.mpr
  exact ⟨(key, mark), held, by simp [fresh]⟩

theorem aKeptRowGoesBackUp (unchanged : Bool) :
    exportAnswersTheFile unchanged (!fileAnswers .keepLocal false) = false := by
  simp [exportAnswersTheFile, fileAnswers]

theorem aMergeThatTookEverythingAgrees (same : Bool) :
    exportAnswersTheFile true (!fileAnswers .takeIncoming same) = true := rfl

theorem aSetAsideCopyWaits (t : Int) :
    exportAnswersTheFile true (!fileAnswers (portableImportOutcome true t t false) false) = true := by
  simp [portableImportOutcome, decide, fileAnswers, exportAnswersTheFile]

theorem aFileThatSaysNothingIsEditable : moduleFileReadOnly none = false := rfl

-- Only the holding chooses the route. The file cannot change it.
theorem anEditableModuleIsNeverMadeReadOnly :
    holdingAfterArrival .editable = .editable := rfl

theorem anArrivalNeverMakesAModuleEditable (held : Holding) (h : held ≠ .editable) :
    holdingAfterArrival held = .installed := by
  cases held <;> first | rfl | contradiction

theorem aRecordTheFileLacksGoesBackUp (held arrived : ModuleRecord) (h : recordAfter held arrived) :
    answersOwnExport true held arrived = false := by
  have ne : held ≠ arrived := by
    intro eq
    subst arrived
    simp [recordAfter] at h
  simp [answersOwnExport, joinRecord, h, ne]

theorem aDroppedRenameTimeGoesBackUp (t a b : Nat) :
    answersOwnExport true ⟨some t, a⟩ ⟨none, b⟩ = false := by
  apply aRecordTheFileLacksGoesBackUp
  simp [recordAfter, optKey]

theorem theJoinedRecordIsAgreed (held arrived : ModuleRecord) (h : ¬ recordAfter held arrived) :
    answersOwnExport true held arrived = true := by
  simp [answersOwnExport, joinRecord, h]

/-! ### What a pass does with each file

`LampSyncFilePlan.plan` decides, per path, from the manifest entry, this
client's copy, a deletion made here and not yet in a written bundle, and the
revision a listing found on the server. One rule underlies the rest: a file
and the manifest disagreeing means the file changed, and is compared by
value. It is never a conflict or a loss. That is what lets a pass write its
files first and record them in one bundle update at the end. -/

-- Media never changes at a path. Listed kinds (modules, decks) are found by
-- listing their folders; workspace files are checked one at a time.
inductive FileClass where
  | media | listed | unlisted
  deriving DecidableEq, Repr

structure HeldFile where
  changed : Bool
  lastRevision : Option Nat
  savedAt : Option Nat
  deriving DecidableEq, Repr

structure PlanAction where
  download : Bool := false
  merge : Option Nat := none
  upload : Option WriteCondition := none
  deleteLocally : Bool := false
  adopt : Option Nat := none
  tombstone : Option Nat := none
  reap : Option Nat := none
  -- An upload that survives a tombstone, with its time: the write is recorded
  -- after it, so it supersedes the tombstone however fast the clock that
  -- dated it.
  supersede : Option Nat := none
  -- A deletion queued here that the manifest already carries, a copy written
  -- since standing: nothing left to do, reported for the client to drop.
  settled : Bool := false
  deriving DecidableEq, Repr

def uploadAction (c : WriteCondition) : PlanAction := { upload := some c }

-- For a missing picture member, the media download below also needs its
-- module. A listing alone can install an archive before it becomes a member.
def fetchModulePicture (installed liveArchive installedThisPass : Bool) : Bool :=
  installed || (liveArchive && installedThisPass)

-- A member, or a file being adopted: this client's copy against the server's.
def changeAction (cls : FileClass) (held : Option HeldFile) (listed : Option Nat) : PlanAction :=
  match cls, held, listed with
  | .media, none, _ => { download := true }
  | .media, some h, _ => if h.lastRevision.isNone then uploadAction .ifAbsent else {}
  | _, none, none => {}
  | _, none, some _ => { download := true }
  | _, some h, none => if h.changed || h.lastRevision.isNone then uploadAction .ifAbsent else {}
  | _, some h, some r =>
    match h.lastRevision != some r, h.changed with
    | false, false => {}
    | false, true => uploadAction (.ifRevision r)
    | true, false => { download := true }
    | true, true => { merge := some r }

-- A path no library deletes, under a tombstone some older client recorded:
-- planned as a member, a copy the server has lost sent back, and any write
-- recorded after the tombstone, which it then supersedes.
def refusedTombstoneAction (cls : FileClass) (held : Option HeldFile) (listed : Option Nat)
    (d : Nat) : PlanAction :=
  let a := match held, listed with
    | some _, none => uploadAction .ifAbsent
    | _, _ => changeAction cls held listed
  if a.upload.isSome || a.merge.isSome then { a with supersede := some d } else a

def savedAfter (h : HeldFile) (d : Nat) : Bool :=
  match h.savedAt with
  | some s => Decidable.decide (d < s)
  | none => false

-- `deletable` is whether the path is ever deleted as a file (`deleteTarget`).
-- One that isn't is never tombstoned, asked to be deleted here, or reaped: a
-- held copy survives a tombstone and goes back up. `carriedOutHere` is whether
-- a deletion made elsewhere takes the held copy (`deletionCarriedOutHere`).
-- `apart` is whether the held copy never passed between this device and the
-- server (`recordIsShared`): a deletion there was of another file, so this
-- one stays whatever any clock says.
def filePlanAction (cls : FileClass) (entry : Option ManifestEntry) (held : Option HeldFile)
    (deletedHere listed : Option Nat) (deletable : Bool := true)
    (deletedRecord : Option Nat := none) (carriedOutHere : Bool := true)
    (apart : Bool := false) : PlanAction :=
  match if deletable then deletedHere else none with
  | some d =>
    let after := removeFile (entry.getD emptyEntry) d listed
    -- Already deleted, and the server's copy is neither the one deleted nor
    -- the one this client last had (`deletedRecord`): written or put back
    -- since, by someone else, not yet recorded. Put back, as a tombstone's
    -- put-back copy is, and the queued deletion settled. The copy this client
    -- had is its own deletion's, planned below.
    let writtenSince := match entry, listed with
      | some e, some r =>
        !entryIsMember e && e.deletedAt.isSome && !deletesRevision e r && deletedRecord != some r
      | _, _ => false
    if writtenSince then { changeAction cls held listed with adopt := listed, settled := true }
    else if entryIsMember after then
      -- Written elsewhere after it was deleted here: it comes back, and the
      -- deletion is settled.
      { tombstone := some d, download := held.isNone && (listed.isSome || cls == .media), settled := true }
    else
      -- Unasked, an unlisted file's revision is the copy this client deleted,
      -- or failing a record of it the manifest's (an ask with no answer leaves
      -- the deletion out of the pass: `defersDeletion`).
      let candidate := match listed with
        | some r => some r
        | none => if cls == .listed then none else (deletedRecord.orElse fun _ => entry.bind (·.revision))
      { tombstone := some d,
        reap := candidate,
        -- Carried already by a deletion at or after it, which covers the copy
        -- the server shows: settled. One it does not cover waits for the reap;
        -- unasked, the manifest's word is taken, or the deletion would wait on
        -- a copy nobody asks about again, for good.
        settled := entry.any fun e =>
          (e.deletedAt.any fun t => Nat.ble d t) && listed.all (deletesRevision e) }
  | none =>
    match entry with
    | none =>
      match listed with
      | none => if held.isSome then uploadAction .ifAbsent else {}
      | some r => { changeAction cls held listed with adopt := some r }
    | some e =>
      if entryIsMember e then changeAction cls held listed
      else if !deletable && e.deletedAt.isSome then refusedTombstoneAction cls held listed (e.deletedAt.getD 0)
      else match e.deletedAt with
        | none =>
          match listed with
          | none => if held.isSome then uploadAction .ifAbsent else {}
          | some r => { changeAction cls held listed with adopt := some r }
        | some d =>
          match listed with
          | some r =>
            if !deletesRevision e r then { changeAction cls held listed with adopt := some r }
            else match held with
              | some h => if savedAfter h d || (carriedOutHere && apart) then
                  -- Dated by its writing and not by its own words: a server
                  -- copy this client never had is compared first.
                  if !carriedOutHere && h.lastRevision != some r then
                    let a := changeAction cls held listed
                    if a.upload.isSome || a.merge.isSome then { a with supersede := some d } else a
                  -- Nor does one apart go over a copy the deletion can't say
                  -- it was of.
                  else if carriedOutHere && apart && cls != .media && !namesACopy e then
                    { merge := some r, supersede := some d }
                  else { uploadAction (if cls == .media then .ifAbsent else .ifRevision r) with supersede := some d }
                else { deleteLocally := carriedOutHere, reap := some r }
              | none => { reap := some r }
          | none =>
            match held with
            | some h => if savedAfter h d || (carriedOutHere && apart) then
                  { uploadAction .ifAbsent with supersede := some d }
                else { deleteLocally := carriedOutHere }
            | none => {}

theorem changeActionNeverReaps (cls : FileClass) (held : Option HeldFile) (listed : Option Nat) :
    (changeAction cls held listed).reap = none ∧ (changeAction cls held listed).tombstone = none := by
  unfold changeAction
  split <;> (try split) <;> (try split) <;> exact ⟨rfl, rfl⟩

theorem changeActionNeverDeletes (cls : FileClass) (held : Option HeldFile) (listed : Option Nat) :
    (changeAction cls held listed).deleteLocally = false
      ∧ (changeAction cls held listed).adopt = none := by
  unfold changeAction
  split <;> (try split) <;> (try split) <;> exact ⟨rfl, rfl⟩

-- Absence from a listing never deletes: nothing is deleted here without a
-- tombstone in the manifest.
theorem deletingNeedsATombstone (cls : FileClass) (entry : Option ManifestEntry)
    (held : Option HeldFile) (listed : Option Nat)
    (h : (filePlanAction cls entry held none listed).deleteLocally = true) :
    ∃ e d, entry = some e ∧ e.deletedAt = some d ∧ entryIsMember e = false := by
  have keeps := (changeActionNeverDeletes cls held listed).1
  unfold filePlanAction at h
  cases entry with
  | none =>
    cases listed with
    | none => cases held <;> simp [uploadAction] at h
    | some r => simp [keeps] at h
  | some e =>
    by_cases hm : entryIsMember e = true
    · simp [hm, keeps] at h
    · cases hd : e.deletedAt with
      | none =>
        simp only [hm, hd] at h
        cases listed with
        | none => cases held <;> simp [uploadAction] at h
        | some r => simp [keeps] at h
      | some d => exact ⟨e, d, rfl, hd, by simpa using hm⟩

-- A file on the server that nobody tombstoned is adopted, never dropped.
theorem anUnknownFileIsAdopted (cls : FileClass) (held : Option HeldFile) (r : Nat) :
    (filePlanAction cls none held none (some r)).adopt = some r
      ∧ (filePlanAction cls none held none (some r)).deleteLocally = false := by
  simp [filePlanAction, (changeActionNeverDeletes cls held (some r)).1]

-- With no record of what it last installed, a client never writes over the
-- server's copy: it downloads it, or merges with it. Records are kept per
-- provider, so a provider switch starts here rather than re-uploading.
theorem noRecordNeverOverwrites (cls : FileClass) (e : ManifestEntry) (h : HeldFile) (r : Nat)
    (hc : cls ≠ .media) (hm : entryIsMember e = true) (hr : h.lastRevision = none) :
    (filePlanAction cls (some e) (some h) none (some r)).upload = none := by
  simp only [filePlanAction, hm, ite_true]
  cases cls with
  | media => exact absurd rfl hc
  | listed | unlisted =>
    have hne : ((none : Option Nat) != some r) = true := rfl
    cases hch : h.changed <;> simp [changeAction, hr, hch, hne]

/-! ### When nothing has changed

A pass over a file nobody has touched since the last one does nothing: a
member held unchanged at the revision listed, or a deletion every device has
carried out. Every loop the apps have hit — the same file installed on every
pass, two devices trading one encoding for another — broke this. -/

theorem aSettledFileNeedsNothing (cls : FileClass) (e : ManifestEntry) (r : Nat)
    (saved : Option Nat) (member : entryIsMember e = true) :
    filePlanAction cls (some e) (some ⟨false, some r, saved⟩) none (some r) = {} := by
  cases cls <;> simp [filePlanAction, member, changeAction]

theorem aSettledDeletionNeedsNothing (cls : FileClass) (e : ManifestEntry) (d : Nat)
    (gone : entryIsMember e = false) (deleted : e.deletedAt = some d) :
    filePlanAction cls (some e) none none none = {} := by
  simp [filePlanAction, gone, deleted]

/-! ### Saying what you hold

Every rule above reads `held`, and `held` is what a client *says* it holds,
not what it has. Core has no way to look: it cannot read another app's
database, and a client holding content without saying so is, path by path,
indistinguishable from one that never had it.

Two things follow from getting that wrong, and both are silent. The file comes
down and is installed again on every pass, for ever. And a deletion made on
another device is never carried out, because the plan asks a client to delete
only what it says it holds. Both happened at once: a reading plan installed on
the phone was never registered among its modules, so the phone claimed nothing
at `Plans/<id>.lamp` — it fetched the plan again every pass, and a plan its
owner deleted on their Mac stayed on their phone through sync after sync.

Nothing here can prevent it. What it can do is name the obligation and prove
what breaking it costs, so the cost is written down rather than discovered.
`fetchedAgain` is the one part of it a pass can see for itself. -/

theorem anUnclaimedMemberComesDownForEver (cls : FileClass) (e : ManifestEntry) (r : Nat)
    (member : entryIsMember e = true) :
    filePlanAction cls (some e) none none (some r) = { download := true } := by
  cases cls <;> simp [filePlanAction, member, changeAction]

theorem anUnclaimedDeletionIsNeverCarriedOut (cls : FileClass) (e : ManifestEntry)
    (d : Nat) (listed : Option Nat)
    (gone : entryIsMember e = false) (deleted : e.deletedAt = some d) :
    (filePlanAction cls (some e) none none listed).deleteLocally = false := by
  have keeps := (changeActionNeverDeletes cls none listed).1
  cases listed with
  | none => simp [filePlanAction, gone, deleted]
  | some r =>
    by_cases hr : deletesRevision e r = true
    · simp [filePlanAction, gone, deleted, hr]
    · simp only [Bool.not_eq_true] at hr
      simp [filePlanAction, gone, deleted, hr, keeps]

-- A claim is honoured only where a recorded install stands behind it, and
-- that guard is load-bearing rather than tidy. A client may hold a path's
-- content without holding a *file* at that path — an editable collection is
-- merged into the library — and it says so through `heldWithoutAFile`, which
-- carries no revision of its own. Honoured with none, the claim reads as a
-- file never uploaded from here, and the plan asks for it to be published:
-- an upload of a path with nothing to send. So a claim with no record is
-- dropped, which is also what keeps a client free to name every member of a
-- merged kind without first knowing whether it ever had that one.
theorem aclaimWithNoRecordWouldBeAskedToPublishNothing (cls : FileClass) (saved : Option Nat) :
    (changeAction cls (some ⟨false, none, saved⟩) none).upload = some .ifAbsent := by
  cases cls <;> simp [changeAction, uploadAction]

-- What a pass can see for itself: a path its own records name, with no claim
-- behind it. Either the client holds those bytes and did not say so, or it
-- lost them without recording a deletion — and a deletion carried out
-- forgets the record, so the second is never the ordinary case.
-- (`LampSyncUnclaimedInstalls`.)
--
-- For a fetch, the record has to name the revision being fetched: one naming
-- another revision is the server's copy having moved, which is an ordinary
-- download, and a first fetch has no record at all. Media is the exception
-- and has to be: a path never changes its bytes, so the record names the same
-- content whatever the server says, and the record alone is the answer.
-- Which matters because nothing lists media — a caller asks for each such
-- revision one path at a time, or doesn't, and a client that asks for none
-- could never be told anything by comparing revisions.
def fetchedAgain (cls : FileClass) (recorded listed : Option Nat) : Bool :=
  match recorded with
  | none => false
  | some _ => if cls == .media then true else listed.isSome && recorded == listed

theorem afirstFetchIsNotReported (cls : FileClass) (listed : Option Nat) :
    fetchedAgain cls none listed = false := by
  simp [fetchedAgain]

theorem afetchOfAmovedCopyIsNotReported (cls : FileClass) (recorded listed : Nat)
    (notMedia : cls ≠ .media) (moved : recorded ≠ listed) :
    fetchedAgain cls (some recorded) (some listed) = false := by
  cases cls <;> simp_all [fetchedAgain]

-- The case it is for: a member nobody claims is downloaded (above), and the
-- record of the last install names the revision being downloaded.
theorem therepeatedFetchIsTheOneReported (cls : FileClass) (e : ManifestEntry) (r : Nat)
    (member : entryIsMember e = true) :
    (filePlanAction cls (some e) none none (some r)).download = true
      ∧ fetchedAgain cls (some r) (some r) = true := by
  refine ⟨?_, ?_⟩
  · simp [anUnclaimedMemberComesDownForEver cls e r member]
  · cases cls <;> simp [fetchedAgain]

-- Media with no listing at all: the download happens anyway, because a copy
-- this client does not hold is fetched whether or not anybody asked the
-- server about it — and now it is reported, where before the missing
-- revision was the reason nothing could be.
theorem anUnclaimedMediaMemberComesDownUnlisted (e : ManifestEntry) (r : Nat)
    (member : entryIsMember e = true) :
    filePlanAction .media (some e) none none none = { download := true }
      ∧ fetchedAgain .media (some r) none = true := by
  refine ⟨by simp [filePlanAction, member, changeAction], by simp [fetchedAgain]⟩

/-! ### The deletion that is never carried out

The other consequence, and the one somebody notices: a thing deleted on one
device still on this one, pass after pass. It was thought uncatchable, on the
grounds that a client claiming nothing at a tombstoned path looks exactly
like one that never had the file. It does not. One that never had it has no
record, and the record is the same evidence a repeated fetch is read from —
still there on the pass the deletion arrives, whether or not the file is on
the server for the plan to fetch or to reap.

Two exclusions, both ordinary business. A deletion made *here* is why the
tombstone exists, so claiming nothing at that path is right and the record
goes when the file is reaped. And a deletion no library carries out has failed
nowhere: its path is never deleted (`refusedTombstoneAction`), or only ever
from the server (`deletionCarriedOutHere`).

The report can repeat while a reap can still need the record. Once the
pass forgets it, the report stops (`aforgottenRecordIsNotReportedAgain`). -/

def deletionNotCarriedOut (e : ManifestEntry) (recorded : Option Nat)
    (claimed deletedHere deletable : Bool) : Bool :=
  !entryIsMember e && recorded.isSome && !claimed && !deletedHere && deletable

-- The file plan leaves a reported path alone. A later owner sweep can
-- still remove a picture folder independently of the file plan.
theorem whatIsReportedIsNeverDeleted (cls : FileClass) (e : ManifestEntry) (d r : Nat)
    (listed : Option Nat) (deleted : e.deletedAt = some d)
    (reported : deletionNotCarriedOut e (some r) false false true = true) :
    (filePlanAction cls (some e) none none listed).deleteLocally = false := by
  have gone : entryIsMember e = false := by
    simpa [deletionNotCarriedOut] using reported
  exact anUnclaimedDeletionIsNeverCarriedOut cls e d listed gone deleted

/-- The pass forgets an untouched record once the deletion reaches the
reap retry window. This includes pictures whose folders remain on disk.
Forgetting the record fetches and deletes nothing. A later folder sweep
uses the owner ledger even after the record and tombstone are gone. -/
theorem aforgottenRecordIsNotReportedAgain (e : ManifestEntry)
    (claimed deletedHere deletable : Bool) :
    deletionNotCarriedOut e none claimed deletedHere deletable = false := by
  simp [deletionNotCarriedOut]

-- This step precedes expiry of old reported records. A confirmed sweep
-- can retire even a young record unless a presence cancels the sweep or
-- the closing manifest names a live member.
def pictureRecordAfterSweep (recorded : Option Nat) (cleared cancelled member : Bool) : Option Nat :=
  if cleared && !cancelled && !member then none else recorded

theorem aSweptPictureIsNotReported (e : ManifestEntry) (recorded : Option Nat) :
    deletionNotCarriedOut e (pictureRecordAfterSweep recorded true false false) false false true = false :=
  aforgottenRecordIsNotReportedAgain e false false true

theorem aKeptPictureRetainsItsRecord (r : Nat) (cleared cancelled member : Bool)
    (kept : cleared = false ∨ cancelled = true ∨ member = true) :
    pictureRecordAfterSweep (some r) cleared cancelled member = some r := by
  rcases kept with h | h | h <;> simp [pictureRecordAfterSweep, h]

-- The shape the reading plan actually had by the time anybody looked: the
-- Mac had already reaped the file, so the server listed nothing and the plan
-- for the path was empty — no fetch to notice, no reap to notice. The pass
-- did nothing at all, and said nothing at all. Now it says this.
theorem thepassThatDoesNothingSaysSo (cls : FileClass) (e : ManifestEntry) (d r : Nat)
    (gone : entryIsMember e = false) (deleted : e.deletedAt = some d) :
    filePlanAction cls (some e) none none none = {}
      ∧ deletionNotCarriedOut e (some r) false false true = true := by
  refine ⟨by simp [filePlanAction, gone, deleted], by simp [deletionNotCarriedOut, gone]⟩

theorem apathNeverInstalledHereIsNotReported (e : ManifestEntry)
    (claimed deletedHere deletable : Bool) :
    deletionNotCarriedOut e none claimed deletedHere deletable = false := by
  simp [deletionNotCarriedOut]

-- A claimed path is not reported, and it is not reported because the
-- deletion is carried out: a copy saved no later than the deletion goes.
theorem aclaimedDeletionIsCarriedOutAndNotReported (cls : FileClass) (e : ManifestEntry)
    (d r : Nat) (recorded : Option Nat) (deletedHere deletable : Bool)
    (gone : entryIsMember e = false) (deleted : e.deletedAt = some d)
    (deletesIt : deletesRevision e r = true) :
    (filePlanAction cls (some e) (some ⟨false, some r, none⟩) none (some r)).deleteLocally = true
      ∧ deletionNotCarriedOut e recorded true deletedHere deletable = false := by
  refine ⟨?_, by simp [deletionNotCarriedOut]⟩
  simp [filePlanAction, gone, deleted, deletesIt, savedAfter]

theorem adeletionMadeHereIsNotReported (e : ManifestEntry) (recorded : Option Nat)
    (claimed deletable : Bool) :
    deletionNotCarriedOut e recorded claimed true deletable = false := by
  simp [deletionNotCarriedOut]

-- A path no library deletes is not reported, and is not reported because
-- nothing is waiting to happen: it is planned as a member, and its next
-- write supersedes the tombstone.
theorem arefusedTombstoneIsNotReported (e : ManifestEntry) (recorded : Option Nat)
    (claimed deletedHere : Bool) :
    deletionNotCarriedOut e recorded claimed deletedHere false = false := by
  simp [deletionNotCarriedOut]

-- And a member is not a deletion at all: the download, not this.
theorem amemberIsNotAdeletion (e : ManifestEntry) (recorded : Option Nat)
    (claimed deletedHere deletable : Bool) (member : entryIsMember e = true) :
    deletionNotCarriedOut e recorded claimed deletedHere deletable = false := by
  simp [deletionNotCarriedOut, member]

/-! ### A tree taken in together

A workspace's files are staged as they arrive and taken in together once
every download is done (`isTakenInTogether`), and that import can stop
partway. A staged file is recorded as installed only once the tree is in. Then
nothing has to record how far the import got: a file it did not reach is
absent here, or still the copy this device last recorded, and either way the
next pass takes it again, since only the server moved. -/

theorem aPartialTreeImportIsCompletedByTheNextPass (cls : FileClass) (e : ManifestEntry)
    (old r : Nat) (saved : Option Nat) (member : entryIsMember e = true) (moved : old ≠ r)
    (notMedia : cls ≠ .media) :
    filePlanAction cls (some e) none none (some r) = { download := true } ∧
      filePlanAction cls (some e) (some ⟨false, some old, saved⟩) none (some r) = { download := true } := by
  have differs : (some old != some r) = true := by simp [moved]
  cases cls
  · exact absurd rfl notMedia
  all_goals
    refine ⟨by simp [filePlanAction, member, changeAction], ?_⟩
    simp only [filePlanAction, member, ↓reduceIte, changeAction]
    split <;> simp_all

-- Recorded when staged, a failed import leaves the record naming the new
-- revision over the old copy: it reads as an edit here, and goes up over the
-- other device's.
theorem recordingAStagedInstallSendsTheOldCopyBack (cls : FileClass) (e : ManifestEntry)
    (r : Nat) (saved : Option Nat) (member : entryIsMember e = true) (notMedia : cls ≠ .media) :
    filePlanAction cls (some e) (some ⟨true, some r, saved⟩) none (some r) =
      uploadAction (.ifRevision r) := by
  cases cls <;> simp_all [filePlanAction, changeAction]

/-! ### Which highlight set a module ID names

`LampSyncHighlightModules.setIDsByModule`: the set a highlight
module's ID stands for, when a pass acts on a path rather than on a set. The
recorded mapping outlives the sets in it — a set deleted here keeps its entry,
and the phone gives a new set on the same translation the same module ID — so
it is read only through the sets that exist, the first of them in the
library's order. -/

def setForModule (moduleOf : Nat → Option Nat) (existing : List Nat) (m : Nat) : Option Nat :=
  existing.find? fun s => moduleOf s == some m

theorem aModuleIDResolvesToASetThatExists (moduleOf : Nat → Option Nat) (existing : List Nat)
    (m s : Nat) (h : setForModule moduleOf existing m = some s) :
    s ∈ existing ∧ moduleOf s = some m := by
  unfold setForModule at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

-- Inverting the whole mapping instead: a deleted set's entry left under the
-- same module ID can win, decided only by which entry the inversion meets
-- first — in Swift, a dictionary's order, seeded per process.
def setForModuleFromTheWholeMapping (entries : List (Nat × Nat)) (m : Nat) : Option Nat :=
  (entries.find? fun e => e.2 == m).map (·.1)

theorem invertingTheWholeMappingCanNameADeletedSet :
    setForModuleFromTheWholeMapping [(1, 7), (2, 7)] 7 = some 1 ∧
      setForModule (fun s => if s = 1 ∨ s = 2 then some 7 else none) [2] 7 = some 2 := by
  decide

/-! ### Highlight sets published under one name

A natural number ranks an exact ID by UTF-8 bytes. The caller excludes
spelling twins and checks the translation and published name. -/

def foldSurvivor (personal : Nat → Bool) (a b : Nat) (file : Option Nat) : Nat :=
  if personal a ≠ personal b then (if personal a then a else b)
  else if file = some a then a else if file = some b then b else min a b

theorem foldSurvivor_comm (p : Nat → Bool) (a b : Nat) (f : Option Nat) :
    foldSurvivor p a b f = foldSurvivor p b a f := by
  cases ha : p a <;> cases hb : p b <;> simp [foldSurvivor, ha, hb, Nat.min_comm] <;>
    split <;> split <;> simp_all

theorem foldSurvivorIsOneOfTheTwo (p : Nat → Bool) (a b : Nat) (f : Option Nat) :
    foldSurvivor p a b f = a ∨ foldSurvivor p a b f = b := by
  unfold foldSurvivor
  split
  · split
    · exact Or.inl rfl
    · exact Or.inr rfl
  · split
    · exact Or.inl rfl
    · split
      · exact Or.inr rfl
      · by_cases h : a ≤ b
        · exact Or.inl (Nat.min_eq_left h)
        · exact Or.inr (Nat.min_eq_right (by omega))

theorem aFoldFollowsTheServersFile (p : Nat → Bool) (a b : Nat) (same : p a = p b) :
    foldSurvivor p a b (some b) = b := by
  simp [foldSurvivor, same]
  exact Eq.symm

theorem devicesMeetingOneFileAgree (p : Nat → Bool) (a b file : Nat)
    (ha : p a = p file) (hb : p b = p file) :
    foldSurvivor p a file (some file) = foldSurvivor p b file (some file) := by
  rw [aFoldFollowsTheServersFile p a file ha, aFoldFollowsTheServersFile p b file hb]

def heldAtModuleAfterInstall (p : Nat → Bool) (localID file : Nat) : List Nat :=
  [foldSurvivor p localID file (some file)]

theorem anInstallLeavesOneSetAtTheModule (p : Nat → Bool) (a b : Nat) :
    (heldAtModuleAfterInstall p a b).length = 1 := by rfl

def heldAtModuleUnderTheFilesOwnID (a b : Nat) : List Nat :=
  if a = b then [a] else [a, b]

theorem takingTheFileUnderItsOwnIDLeavesTwoSetsAtOneModule :
    heldAtModuleUnderTheFilesOwnID 1 2 = [1, 2] := by decide

-- The child's save travels. A deletion made with its old parent stays behind.
def foldedLedgerCarryingOnly (kept moved : Tombstone) (parent : Option Nat) : Tombstone :=
  let d := match moved.deletedAt, parent with
    | some t, some u => if t ≤ u then none else some t
    | d, _ => d
  mergeTombstone kept ⟨moved.presentSince, d⟩

-- Only a live row in the other set can outlive the survivor's old deletion.
def foldedLedger (kept moved : Tombstone) (parent keptParent : Option Nat) (live : Bool) : Tombstone :=
  let j := foldedLedgerCarryingOnly kept moved parent
  let r := match live, j.deletedAt, keptParent with
    | true, some t, some u => if t ≤ u then some (u + 1) else none
    | _, _, _ => none
  mergeTombstone j ⟨r, none⟩

theorem aMarkNeitherLedgerDeletedIsKept (a b parent keptParent : Option Nat) (live : Bool) :
    tombstoneDeletes (foldedLedger ⟨a, none⟩ ⟨b, none⟩ parent keptParent live) none = false := by
  cases parent <;> rfl

theorem aDeletionThatWentWithTheSetIsNotCarried (k : Tombstone) (s keptParent : Option Nat)
    (live : Bool) (d t : Nat) (h : d ≤ t) :
    (foldedLedger k ⟨s, some d⟩ (some t) keptParent live).deletedAt = k.deletedAt := by
  simp [foldedLedger, foldedLedgerCarryingOnly, h, mergeTombstone, later_none]

theorem nothingIsRaisedWithoutALiveMark (k m : Tombstone) (p u : Option Nat) :
    foldedLedger k m p u false = foldedLedgerCarryingOnly k m p := by
  exact aMissingMarkSaysNothing _

theorem aMarkRemovedFromTheFoldedSetStaysRemoved (a b d : Nat) (ha : a ≤ d) (hb : b ≤ d)
    (keptParent : Option Nat) :
    tombstoneDeletes (foldedLedger ⟨some a, none⟩ ⟨some b, some d⟩ none keptParent false) none = true := by
  rw [nothingIsRaisedWithoutALiveMark]
  simp [foldedLedgerCarryingOnly, mergeTombstone, later, tombstoneDeletes]
  exact decide_eq_true (by omega)

theorem aMarkMadeAfterItsTwinsRemovalIsKept (a b d : Nat) (h : d < b)
    (keptParent : Option Nat) (live : Bool) :
    tombstoneDeletes (foldedLedger ⟨some a, some d⟩ ⟨some b, none⟩ none keptParent live) none = false := by
  cases live <;> cases keptParent <;>
    simp [foldedLedger, foldedLedgerCarryingOnly, mergeTombstone, later, tombstoneDeletes]
  all_goals try exact decide_eq_false (by omega)
  split <;> simp <;> omega

theorem theSurvivorsOldSetDeletionTakesTheFoldedSetsMark :
    tombstoneDeletes (foldedLedgerCarryingOnly ⟨none, some 5⟩ ⟨some 3, none⟩ none) none = true := by decide

theorem droppingTheSurvivorsDeletionIsUndoneByTheNextMerge :
    tombstoneDeletes (mergeTombstone ⟨some 3, none⟩ ⟨none, some 5⟩) none = true := by decide

-- If the joined deletion is later than the survivor's, it came from the
-- moved ledger, where the mark was already saved past it.
private theorem liveFoldTimes (k m : Tombstone) (parent : Option Nat) (t u : Nat)
    (hk : k.deletedAt = some t) (ht : t ≤ u) (hm : tombstoneDeletes m none = false) :
    ∃ s d, foldedLedger k m parent (some u) true = ⟨some s, some d⟩ ∧ u < s ∧ d < s := by
  obtain ⟨a, _⟩ := k
  simp only at hk
  subst_vars
  obtain ⟨b, del⟩ := m
  have joined : ∃ d, (foldedLedgerCarryingOnly ⟨a, some t⟩ ⟨b, del⟩ parent).deletedAt = some d ∧
      (d ≤ u ∨ d < b.getD 0) := by
    cases del with
    | none => exact ⟨t, rfl, .inl ht⟩
    | some v =>
      have hv : v < b.getD 0 := by
        simp only [tombstoneDeletes, later_none, decide_eq_false_iff_not] at hm
        omega
      cases parent with
      | none => exact ⟨max t v, rfl, by omega⟩
      | some w =>
        by_cases h : v ≤ w
        · exact ⟨t, by simp [foldedLedgerCarryingOnly, mergeTombstone, h, later], .inl ht⟩
        · exact ⟨max t v, by simp [foldedLedgerCarryingOnly, mergeTombstone, h, later], by omega⟩
  obtain ⟨d, hd, bound⟩ := joined
  have hj : foldedLedgerCarryingOnly ⟨a, some t⟩ ⟨b, del⟩ parent = ⟨later a b, some d⟩ := by
    rw [← hd]
    rfl
  simp only [foldedLedger, hj]
  by_cases h : d ≤ u
  · refine ⟨max ((later a b).getD 0) (u + 1), d, ?_, by omega, by omega⟩
    cases a <;> cases b <;> simp [mergeTombstone, h, later]
  · have hb : d < b.getD 0 := bound.resolve_left h
    cases b with
    | none => simp at hb
    | some v =>
      simp only [Option.getD_some] at hb
      refine ⟨max (a.getD 0) v, d, ?_, by omega, by omega⟩
      cases a <;> simp [mergeTombstone, h, later]

theorem aMarkTheFoldedSetHoldsOutlivesTheSurvivorsSetDeletion (k m : Tombstone)
    (parent : Option Nat) (t u : Nat) (hk : k.deletedAt = some t) (ht : t ≤ u)
    (hm : tombstoneDeletes m none = false) :
    tombstoneDeletes (foldedLedger k m parent (some u) true) none = false := by
  obtain ⟨s, d, h, _, hd⟩ := liveFoldTimes k m parent t u hk ht hm
  rw [h]
  exact decide_eq_false (Nat.not_le.mpr hd)

theorem theOldDeletionArrivingAgainLeavesTheMark (k m : Tombstone)
    (parent p : Option Nat) (t u e : Nat) (hk : k.deletedAt = some t) (ht : t ≤ u)
    (hm : tombstoneDeletes m none = false) (he : e ≤ u) :
    tombstoneDeletes (mergeTombstone (foldedLedger k m parent (some u) true) ⟨p, some e⟩) none = false := by
  obtain ⟨s, d, h, hu, hd⟩ := liveFoldTimes k m parent t u hk ht hm
  rw [h]
  cases p <;> simp [mergeTombstone, tombstoneDeletes, later] <;> exact decide_eq_false (by omega)

theorem aLaterRemovalFromTheSurvivorStillRemoves (u t a b : Nat)
    (h : u < t) (ha : a ≤ t) (hb : b ≤ t) :
    tombstoneDeletes (foldedLedger ⟨some a, some t⟩ ⟨some b, none⟩ none (some u) true) none = true := by
  simp [foldedLedger, foldedLedgerCarryingOnly, mergeTombstone, later, tombstoneDeletes, Nat.not_le.mpr h]
  omega

theorem foldingAgainChangesNothing (k m : Tombstone) (p u : Option Nat) (l : Bool) :
    foldedLedger (foldedLedger k m p u l) m p u l = foldedLedger k m p u l := by
  unfold foldedLedger foldedLedgerCarryingOnly
  generalize (match m.deletedAt, p with
    | some t, some v => if t ≤ v then none else some t
    | d, _ => d) = del
  have absorb (a b c : Tombstone) :
      mergeTombstone (mergeTombstone (mergeTombstone a b) c) b = mergeTombstone (mergeTombstone a b) c := by
    rw [mergeTombstone_assoc, mergeTombstone_comm c b, ← mergeTombstone_assoc,
        mergeTombstone_assoc a b b, mergeTombstone_idem]
  have unchanged (j : Tombstone) (r : Option Nat) :
      (mergeTombstone j ⟨r, none⟩).deletedAt = j.deletedAt := later_none _
  simp only [absorb, unchanged]
  rw [mergeTombstone_assoc _ _ (Tombstone.mk _ none), mergeTombstone_idem]

/-- With several servers listed, whether a mark held under its own set's name
stays, though a deletion only heard under the other set's name now reaches it.
`mine` and `other` are the two names' entries before the fold. The same
recorded save under both is one save: the other set had taken this copy in, and
the deletion was of it. -/
def foldKeeps (mine other : Tombstone) : Bool :=
  let joinedBefore := mine.presentSince.isSome && Decidable.decide (mine.presentSince = other.presentSince)
  !tombstoneDeletes mine none && !(joinedBefore && tombstoneDeletes other none)

theorem aCopyTheOtherSetTookInGoesWithItsDeletion (mine : Option Nat) (s d : Nat) (h : s ≤ d) :
    foldKeeps ⟨some s, mine⟩ ⟨some s, some d⟩ = false := by
  simp [foldKeeps, tombstoneDeletes, later, h]

theorem twoMissingTimesProveNothing (d : Nat) : foldKeeps ⟨none, none⟩ ⟨none, some d⟩ = true := by rfl

theorem aCopySavedAtAnotherTimeStays (mine other : Tombstone) (live : tombstoneDeletes mine none = false)
    (h : mine.presentSince ≠ other.presentSince) : foldKeeps mine other = true := by
  simp [foldKeeps, live, h]

def foldedName (kept moved : Nat) (here there : Int) : Nat :=
  if here < there then moved else kept

theorem theLaterNameWinsAFold (a b : Nat) (s t : Int) (h : s < t) :
    foldedName a b s t = b ∧ foldedName b a t s = b := by
  simp [foldedName, h, Int.not_lt.mpr (Int.le_of_lt h)]

theorem anEqualSecondKeepsTheSurvivorsName (a b : Nat) (s : Int) :
    foldedName a b s s = a := by simp [foldedName]

/-! ### Two names for the default set

Swift supplies exact identity, translation equality and publication shape.
Only the unsuffixed, lower-case, nonempty abbreviation can be automatic. -/
inductive PhoneName where
  | automatic | missing | suffix | mint | upper | empty
  deriving DecidableEq

def foldsIntoDefault (reader same personal : Bool) (moduleName : PhoneName) (title : Bool) : Bool :=
  reader && same && !personal && moduleName == .automatic && title

structure GatherSets where
  reader : Bool
  phoneDefault : Bool
  made : Bool
  deriving DecidableEq

def setsAfterGather (s : GatherSets) : GatherSets :=
  if foldsIntoDefault s.reader true false .automatic true then
    { s with phoneDefault := false }
  else s

theorem aGatherLeavesNoPhoneDefaultBesideTheDefault (s : GatherSets) (h : s.reader = true) :
    (setsAfterGather s).phoneDefault = false := by
  simp [setsAfterGather, foldsIntoDefault, h]

theorem aSetMadeOnPurposeIsNeverFolded (s : GatherSets) (shape : PhoneName) (title : Bool)
    (made : shape ≠ .automatic ∨ title = false) :
    foldsIntoDefault s.reader true false shape title = false ∧ (setsAfterGather s).made = s.made := by
  constructor
  · cases made with
    | inl h => simp [foldsIntoDefault, h]
    | inr h => simp [foldsIntoDefault, h]
  · unfold setsAfterGather
    split <;> rfl

def gatherLeavingTheDefaultsApart (s : GatherSets) := s

theorem leavingTheDefaultsApartKeepsTwoSetsForOneTranslation :
    gatherLeavingTheDefaultsApart ⟨true, true, false⟩ = ⟨true, true, false⟩ ∧
    setsAfterGather ⟨true, true, false⟩ = ⟨true, false, false⟩ := by decide

theorem aFoldedSetsFileIsHeldUnchanged (e : ManifestEntry) (r : Nat) (member : entryIsMember e = true) :
    filePlanAction .listed (some e) (some ⟨false, some r, none⟩) none (some r) = {} :=
  aSettledFileNeedsNothing .listed e r none member

theorem aFoldedSetsFileComesDownWhenItChanges (e : ManifestEntry) (old r : Nat)
    (member : entryIsMember e = true) (changed : old ≠ r) :
    filePlanAction .listed (some e) (some ⟨false, some old, none⟩) none (some r) = { download := true } :=
  (aPartialTreeImportIsCompletedByTheNextPass .listed e old r none member changed (by decide)).2

def deletedWithASet (id : Nat) (folds : List (Nat × Nat)) : List Nat :=
  id :: folds.filterMap fun (source, target) => if target = id then some source else none

theorem deletingTheSurvivorDeletesWhatFoldedIntoIt (id source : Nat) (folds : List (Nat × Nat))
    (h : (source, id) ∈ folds) : source ∈ deletedWithASet id folds := by
  apply List.mem_cons_of_mem
  exact List.mem_filterMap.mpr ⟨(source, id), h, by simp⟩

-- With only the survivor retired a fresh device has no record for the old member.
theorem aFoldedSetsFileOutlivesItsSurvivor (e : ManifestEntry) (r : Nat) (member : entryIsMember e = true) :
    2 ∉ deletedWithASet 1 [] ∧
    filePlanAction .listed (some e) none none (some r) = { download := true } :=
  ⟨by decide, anUnclaimedMemberComesDownForEver .listed e r member⟩

inductive HighlightDeletion where
  | done | remove (id : Nat) | ambiguous
  deriving DecidableEq

def pathDeletion (owner : Option Nat) (ambiguous : Bool) : HighlightDeletion :=
  if ambiguous then .ambiguous else owner.elim .done HighlightDeletion.remove

theorem aPathNoSetHoldsIsDone : pathDeletion none false = .done := by decide

/-! One path, one mark made on each device. Either device published first.
A pass meets the current file and publishes the union atomically. -/
namespace SetFold

structure Copy where
  ids : List Nat
  first : Bool
  second : Bool
  deriving DecidableEq

structure World where
  a : Copy
  b : Copy
  file : Copy
  deriving DecidableEq

def pass (old : Bool) (w : World) (right : Bool) : World :=
  let held := if right then w.b else w.a
  let id := held.ids.headD 0
  let file := w.file.ids.headD 0
  let ids := if old then heldAtModuleUnderTheFilesOwnID id file
             else heldAtModuleAfterInstall (fun _ => false) id file
  let joined : Copy := ⟨ids, held.first || w.file.first, held.second || w.file.second⟩
  let sent := { joined with ids := [if old then file else ids.headD 0] }
  if right then { w with b := joined, file := sent } else { w with a := joined, file := sent }

def orders : Nat → List (List Bool)
  | 0 => [[]]
  | n + 1 => [] :: (orders n).flatMap fun rest => [false :: rest, true :: rest]

def settlesOnOneSet (old publisher : Bool) (steps : List Bool) : Bool :=
  let a : Copy := ⟨[1], true, false⟩
  let b : Copy := ⟨[2], false, true⟩
  let start : World := ⟨a, b, if publisher then b else a⟩
  let final := (steps ++ [!publisher, publisher]).foldl (pass old) start
  final.file.ids.length == 1 && final.file.first && final.file.second &&
    final.a == final.file && final.b == final.file &&
    pass old final false == final && pass old final true == final

#eval show IO Unit from do
  let mut made := 0
  let mut failed := 0
  for publisher in [false, true] do
    for steps in orders 4 do
      made := made + 1
      unless settlesOnOneSet false publisher steps do failed := failed + 1
  IO.println s!"SYSTEMCHECK SetFold {made} {failed}"

/-! Two paths. Marks are bits, their union is bitwise OR. The two
folding devices start with distinct reader marks and either can already
hold the phone file with an unsent mark. An older device adds a mark on its
first turn. A changed file installs after gather, ready for the next turn. -/
structure Device where
  reader : Nat
  phone : Nat
  recorded : Option Nat
  deriving DecidableEq

structure Library where
  left : Device
  right : Device
  readerFile : Nat
  phoneFile : Nat
  wrotePhone : Bool := false
  downloads : Nat := 0
  deriving DecidableEq

inductive Turn where
  | left | right | legacy
  deriving DecidableEq

def gatherPass (old : Bool) (w : Library) (turn : Turn) : Library :=
  if turn == .legacy then { w with phoneFile := w.phoneFile ||| 8 } else
  let d := if turn == .left then w.left else w.right
  let gather := if old then gatherLeavingTheDefaultsApart else setsAfterGather
  let sets := gather ⟨d.reader != 0, d.phone != 0, false⟩
  let reader := d.reader ||| (if sets.phoneDefault then 0 else d.phone) ||| w.readerFile
  let exportMarks := if sets.phoneDefault then d.phone else 0
  let held := d.recorded.map fun r => HeldFile.mk (sets.phoneDefault && exportMarks != r) (some r) none
  let entry : ManifestEntry := ⟨some 1, some w.phoneFile, none, none⟩
  let plan := filePlanAction .listed (some entry) held none (some w.phoneFile)
  let fetch := plan.download || plan.merge.isSome
  let write := plan.upload.isSome || plan.merge.isSome
  let phone := exportMarks ||| (if fetch then w.phoneFile else 0)
  let published := if write then phone else w.phoneFile
  let next : Device := ⟨reader, phone, some published⟩
  { left := if turn == .left then next else w.left
    right := if turn == .right then next else w.right
    readerFile := reader
    phoneFile := published
    wrotePhone := w.wrotePhone || write
    downloads := w.downloads + (if fetch then 1 else 0) }

def schedules : Nat → List (List Turn)
  | 0 => [[]]
  | n + 1 => [] :: (schedules n).flatMap fun rest => [.left :: rest, .right :: rest, .legacy :: rest]

def defaultsSettle (old first : Bool) (steps : List Turn) : Bool :=
  let start : Library := {
    left := if first then ⟨1, 20, some 4⟩ else ⟨1, 0, none⟩
    right := if first then ⟨2, 0, none⟩ else ⟨2, 20, some 4⟩
    readerFile := 0
    phoneFile := 4 }
  let run := steps ++ [.legacy, .left, .right, .left, .right, .left, .right]
  let final := run.foldl (gatherPass old) start
  let expected : Device := ⟨31, 0, some 12⟩
  final.left == expected && final.right == expected && final.readerFile == 31 &&
    final.phoneFile == 12 && !final.wrotePhone &&
    gatherPass old final .left == final && gatherPass old final .right == final

#eval show IO Unit from do
  let mut made := 0
  let mut failed := 0
  for first in [false, true] do
    for steps in schedules 4 do
      made := made + 1
      unless defaultsSettle false first steps do failed := failed + 1
  IO.println s!"SYSTEMCHECK DefaultFold {made} {failed}"

end SetFold

/-! ### Save times

The plan settles a tombstone against a copy by the copy's last save: saved
after the deletion, it survives and goes back up; otherwise it goes. A copy
with no save time always goes, since nothing says the edit came after. So a
client must report a save time for every copy that holds a person's own
writing — notes, writing, highlights and decks. An installed module's date
counts only for a choice. Swift selects a matching record from any source
before falling back to the active record. A record with no digest cannot
establish a change. Zero marks an undated archive. -/

def installedModuleSavedAt (digest : Nat) (record : Option (Option Nat)) (modified : Nat) :
    Option Nat :=
  if modified = 0 then none else
    match record with
    | none => some modified
    | some none => none
    | some (some agreed) => if agreed = digest then none else some modified

def installedChoice (removedHere readable : Bool) (digest : Nat)
    (record : Option (Option Nat)) (modified : Nat) : Option Nat :=
  if modified = 0 then none
  else if removedHere then some modified
  else if readable then installedModuleSavedAt digest record modified else none

def arrivalAgreed (removedHere readable : Bool) (digest : Nat) (record : Option (Option Nat)) : Bool :=
  !removedHere && readable && record == some (some digest)

-- A queued deletion took the copy the device agreed on. The revision
-- still identifies the server write, but its digest cannot stand for a
-- document the writer made again under that name.
def documentAgreement (agreed : Option Nat) (madeAgain : Bool) : Option Nat :=
  if madeAgain then none else agreed

def documentSavedAt (digest : Nat) (agreed : Option Nat) (modified : Nat)
    (madeAgain : Bool) : Option Nat :=
  if documentAgreement agreed madeAgain = some digest then none else some modified

def documentMarksSavedAt (document : Option Nat) (digest : Nat)
    (agreed modified : Option Nat) : Option Nat :=
  later document (if agreed = some digest then none else modified)

theorem aCopyAsTakenInIsNeverDated (digest modified : Nat) :
    documentSavedAt digest (some digest) modified false = none := by
  simp [documentSavedAt, documentAgreement]

theorem aDocumentMadeAgainIsDatedWhateverItsBytes (digest modified : Nat) (agreed : Option Nat) :
    documentSavedAt digest agreed modified true = some modified := by
  simp [documentSavedAt, documentAgreement]

-- The old revision may still be on the server or already reaped.
theorem aDocumentWrittenAfterItsDeletionGoesBackUp (changed madeAgain : Bool)
    (digest modified d : Nat) (agreed last listed : Option Nat)
    (written : documentAgreement agreed madeAgain ≠ some digest) (after : d < modified) :
    filePlanAction .unlisted (some ⟨none, none, some d, listed⟩)
      (some ⟨changed, last, documentSavedAt digest agreed modified madeAgain⟩) none listed =
        { uploadAction (listed.map WriteCondition.ifRevision |>.getD .ifAbsent) with supersede := some d } := by
  cases listed <;> simp [filePlanAction, entryIsMember, deletesRevision, savedAfter,
    documentSavedAt, written, after]

theorem marksOutliveTheDeletionTheirDocumentOutlives (saved d digest : Nat)
    (agreed modified : Option Nat) (after : d < saved) :
    ∃ s, documentMarksSavedAt (some saved) digest agreed modified = some s ∧ d < s := by
  unfold documentMarksSavedAt
  cases (if agreed = some digest then none else modified) with
  | none => exact ⟨saved, rfl, after⟩
  | some m => exact ⟨max saved m, rfl, Nat.lt_of_lt_of_le after (Nat.le_max_left _ _)⟩

theorem anAgreedCopyIsNeverAChoice (removedHere readable : Bool) (digest modified : Nat)
    (record : Option (Option Nat)) (agreed : arrivalAgreed removedHere readable digest record = true) :
    installedChoice removedHere readable digest record modified = none := by
  simp [arrivalAgreed] at agreed
  simp [installedChoice, installedModuleSavedAt, agreed]

theorem aPathRemovedHereAgreesNothing (readable : Bool) (digest : Nat) (record : Option (Option Nat)) :
    arrivalAgreed true readable digest record = false := rfl

theorem unreadableRecordsAgreeNothing (removedHere : Bool) (digest : Nat) (record : Option (Option Nat)) :
    arrivalAgreed removedHere false digest record = false := by
  simp [arrivalAgreed]

theorem aFetchedCopyIsNeverAChoice (removedHere readable : Bool) (digest : Nat)
    (record : Option (Option Nat)) :
    installedChoice removedHere readable digest record 0 = none := rfl

theorem aPathRemovedHereIsAChoiceWithoutRecords (readable : Bool) (digest modified : Nat)
    (record : Option (Option Nat)) (dated : modified ≠ 0) :
    installedChoice true readable digest record modified = some modified := by
  simp [installedChoice, dated]

theorem unreadableRecordsDateNothingElse (digest modified : Nat) (record : Option (Option Nat)) :
    installedChoice false false digest record modified = none := by
  simp [installedChoice]

theorem aFetchedCopyNeverRevivesADeletion (removedHere readable first : Bool) (digest own : Nat)
    (record : Option (Option Nat)) (t : Tombstone)
    (deleted : tombstoneDeletesSecondsCopy t (some own) = true) :
    adoptedItem first (installedChoice removedHere readable digest record 0) own t = none := by
  rw [aFetchedCopyIsNeverAChoice, anUndatedInstallRecordsNothing, deleted]
  rfl

theorem anAgreedInstallIsNeverDated (digest modified : Nat) :
    installedModuleSavedAt digest (some (some digest)) modified = none := by
  simp [installedModuleSavedAt]

theorem anUnrecordedInstallIsDated (digest modified : Nat) (dated : modified ≠ 0) :
    installedModuleSavedAt digest none modified = some modified := by
  simp [installedModuleSavedAt, dated]

theorem aChangedInstallIsDated (digest agreed modified : Nat) (changed : agreed ≠ digest)
    (dated : modified ≠ 0) :
    installedModuleSavedAt digest (some (some agreed)) modified = some modified := by
  simp [installedModuleSavedAt, changed, dated]

-- Reconcile only after the engine has found that both copies changed.
-- The manifest dates the other device's write, even if it picked earlier.
def prefersLocalInstall (saved : Option Nat) (entry : Option ManifestEntry) : Bool :=
  match saved, entry with
  | some picked, some e =>
    match e.presentSince with
    | some written => entryIsMember e && Decidable.decide (written < picked)
    | none => false
  | _, _ => false

theorem anUndatedInstallNeverWins (entry : Option ManifestEntry) :
    prefersLocalInstall none entry = false := by
  cases entry <;> rfl

theorem anAgreedInstallNeverWins (digest modified : Nat) (entry : Option ManifestEntry) :
    prefersLocalInstall (installedModuleSavedAt digest (some (some digest)) modified) entry = false := by
  rw [anAgreedInstallIsNeverDated, anUndatedInstallNeverWins]

theorem aPickWinsExactlyAfterAMembersWrite (picked written : Nat) (e : ManifestEntry)
    (stamp : e.presentSince = some written) :
    prefersLocalInstall (some picked) (some e) = true ↔
      entryIsMember e = true ∧ written < picked := by
  simp [prefersLocalInstall, stamp]

-- The tombstone still covers the listed revision, or it has already been reaped.
theorem aTombstoneDeletesAnAgreedInstall (changed : Bool) (last listed : Option Nat)
    (digest modified d : Nat) :
    (filePlanAction .listed (some ⟨none, none, some d, listed⟩)
      (some ⟨changed, last, installedModuleSavedAt digest (some (some digest)) modified⟩)
      none listed).deleteLocally = true := by
  rw [anAgreedInstallIsNeverDated]
  cases listed <;> simp [filePlanAction, entryIsMember, deletesRevision, savedAfter]

theorem aLaterChoiceSupersedesATombstone (changed : Bool) (last listed : Option Nat)
    (digest modified d : Nat) (record : Option (Option Nat))
    (dated : installedModuleSavedAt digest record modified = some modified) (later : d < modified) :
    (filePlanAction .listed (some ⟨none, none, some d, listed⟩)
      (some ⟨changed, last, installedModuleSavedAt digest record modified⟩)
      none listed).supersede = some d := by
  rw [dated]
  cases listed <;> simp [filePlanAction, entryIsMember, deletesRevision, savedAfter, later]

-- One adopted item suffices. Other surviving items and the module's
-- rename can only raise the save time the gather reports.
theorem aPickedModuleOutlivesAnEarlierTombstone (removedHere readable changed : Bool)
    (digest modified own d : Nat) (record : Option (Option Nat)) (t : Tombstone)
    (last listed other : Option Nat)
    (picked : installedChoice removedHere readable digest record modified = some modified)
    (earlier : d < modified) :
    let kept := adoptedItem true (installedChoice removedHere readable digest record modified) own t
    (filePlanAction .listed (some ⟨none, none, some d, listed⟩)
      (some ⟨changed, last, later (kept.bind (·.presentSince)) other⟩) none listed).supersede = some d := by
  obtain ⟨kept, h, _, s, hs, hle, _⟩ := aPickedInstallKeepsEveryItem modified own t
  simp only [picked, h, Option.bind_some, hs]
  obtain ⟨u, hu, hsu⟩ : ∃ u, later (some s) other = some u ∧ s ≤ u := by
    cases other <;> simp [later] <;> omega
  have dated := anUnrecordedInstallIsDated digest u (by omega)
  have upload := aLaterChoiceSupersedesATombstone changed last listed digest u d none dated (by omega)
  rw [hu, ← dated]
  exact upload

theorem anUnreportedSaveLosesToADeletion (changed : Bool) (last : Option Nat) (r d : Nat) :
    (filePlanAction .listed (some ⟨some 0, some r, some d, some r⟩)
      (some ⟨changed, last, none⟩) none (some r)).deleteLocally = true := by
  simp [filePlanAction, entryIsMember, deletesRevision, savedAfter]

theorem aSaveAfterTheDeletionSurvives (changed : Bool) (last : Option Nat) (r d s : Nat)
    (after : d < s) :
    filePlanAction .listed (some ⟨some 0, some r, some d, some r⟩)
      (some ⟨changed, last, some s⟩) none (some r) =
        { uploadAction (.ifRevision r) with supersede := some d } := by
  simp [filePlanAction, entryIsMember, deletesRevision, savedAfter, after]

-- An import can recreate an inventory entry for identical bytes. Compare
-- both its portable stamp and its local arrival with the gathered pair.
abbrev SourceAttachmentStamp := Option (Option Nat × Option Nat)

inductive LiveSource where
  | absent | unreadable | verified (digest : Nat)

inductive SourceRemoval where
  | absent | changed | remove
  deriving DecidableEq

def sourceRemoval (expected : Option Nat) (gathered current : SourceAttachmentStamp)
    (inventoried : Bool) (live : LiveSource) : SourceRemoval :=
  match live with
  | .absent => .absent
  | .unreadable => .changed
  | .verified digest =>
    if inventoried ∧ gathered = current ∧ expected = some digest then .remove else .changed

theorem onlyThePlannedSourceGoes (expected : Option Nat) (gathered current : SourceAttachmentStamp)
    (inventoried : Bool) (digest : Nat) :
    sourceRemoval expected gathered current inventoried (.verified digest) = .remove ↔
      inventoried ∧ gathered = current ∧ expected = some digest := by
  simp [sourceRemoval]

theorem anUnreadableSourceIsNotAbsent (expected : Option Nat) (gathered current : SourceAttachmentStamp)
    (inventoried : Bool) :
    sourceRemoval expected gathered current inventoried .unreadable = .changed ∧
    sourceRemoval expected gathered current inventoried .absent = .absent := ⟨rfl, rfl⟩

/-! ### A deleted writing's files

A row, an open editor or a waiting move from this ID prevents a sweep.
A sweep takes the writing's deletion time, advanced past the last upload.
A held row uses the same bound on every gather, even after a failed pass. -/

def writingFilesSwept (deleted held isOpen moving : Bool) : Bool :=
  deleted && !held && !isOpen && !moving

-- Classification is only a report. The file plan never consults it.
inductive WorkspaceStatus where
  | owned | leftover | unrecorded | unknown
  deriving DecidableEq

def workspaceStatus (readable deleted held isOpen moving : Bool) : WorkspaceStatus :=
  if !readable then .unknown
  else if held || isOpen || moving then .owned
  else if deleted then .leftover else .unrecorded

theorem leftoverNeedsDeletion (r d h o m : Bool)
    (found : workspaceStatus r d h o m = .leftover) :
    r = true ∧ d = true ∧ h = false ∧ o = false ∧ m = false := by
  revert found
  cases r <;> cases d <;> cases h <;> cases o <;> cases m <;> decide

-- A daily proof describes this instant only. In particular, no theorem
-- below turns a report into authority to act after releasing the lock.
structure WorkspaceProof where
  merged : Bool
  supplied : Bool
  databases : Bool
  archives : Bool
  archiveIDs : Bool
  agreed : Bool
  localCopy : Bool
  clock : Bool
  unique : Bool
  deleted : Bool
  free : Bool
  readable : Bool
  recordMatches : Bool

def workspaceDue (p : WorkspaceProof) (days : Nat) : Bool :=
  p.merged && p.supplied && p.databases && p.archives && p.archiveIDs && p.agreed &&
  p.localCopy && p.clock &&
  p.unique && p.deleted && p.free && p.readable && p.recordMatches && days == 31

theorem workspaceDueNeedsMerged (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.merged = true := by
  cases h : p.merged <;> simp [workspaceDue, h]

theorem workspaceDueNeedsSupplied (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.supplied = true := by
  cases h : p.supplied <;> simp [workspaceDue, h]

theorem workspaceDueNeedsDatabases (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.databases = true := by
  cases h : p.databases <;> simp [workspaceDue, h]

theorem workspaceDueNeedsArchives (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.archives = true := by
  cases h : p.archives <;> simp [workspaceDue, h]

theorem workspaceDueNeedsArchiveIDs (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.archiveIDs = true := by
  cases h : p.archiveIDs <;> simp [workspaceDue, h]

theorem workspaceDueNeedsAgreed (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.agreed = true := by
  cases h : p.agreed <;> simp [workspaceDue, h]

theorem workspaceDueNeedsLocalCopy (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.localCopy = true := by
  cases h : p.localCopy <;> simp [workspaceDue, h]

theorem workspaceDueNeedsClock (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.clock = true := by
  cases h : p.clock <;> simp [workspaceDue, h]

theorem workspaceDueNeedsUnique (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.unique = true := by
  cases h : p.unique <;> simp [workspaceDue, h]

theorem workspaceDueNeedsDeleted (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.deleted = true := by
  cases h : p.deleted <;> simp [workspaceDue, h]

theorem workspaceDueNeedsFree (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.free = true := by
  cases h : p.free <;> simp [workspaceDue, h]

theorem workspaceDueNeedsReadable (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.readable = true := by
  cases h : p.readable <;> simp [workspaceDue, h]

theorem workspaceDueNeedsMatchingRecord (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → p.recordMatches = true := by
  cases h : p.recordMatches <;> simp [workspaceDue, h]

theorem workspaceDueNeedsThirtyOne (p : WorkspaceProof) (d : Nat) :
    workspaceDue p d = true → d = 31 := by
  simp only [workspaceDue, Bool.and_eq_true, beq_iff_eq]
  exact fun h => h.2

/-! A folder is the same one for every server, so its days must be over at each
other server still in use here that exchanged a file of it with this device. A
pass beginning at a server sets its idle days to 0, whatever becomes of the pass,
and each day first counted at another adds one. A server left behind gets no more
passes and can never be waited for. A day the clock comes back to adds nothing,
and one far ahead nothing until a later day bears it out. The client's
answer about who is using what is asked under the lock, and `supplied` is that
answer's. `fresh` is the one check of a day that read everything and marked the
day. What it names may go to the Trash in that same run (`workspaceRemoval`). -/

/-- The days counted elsewhere since a pass last began at a server, the last of
them, and one that may only be a clock reading far ahead. -/
structure WorkspaceIdle where
  days : Nat
  last : Option Nat
  ahead : Option Nat

/-- Whether a day far past the last is no longer a single reading. -/
def workspaceBornOut (ahead : Option Nat) (day : Nat) : Bool :=
  match ahead with
  | some a => Nat.blt a day && Nat.ble day (a + 31)
  | none => false

def workspaceIdleAfter (idle : WorkspaceIdle) (day : Nat) : WorkspaceIdle :=
  match idle.last with
  | none => ⟨idle.days + 1, some day, none⟩
  | some last =>
    if day + 31 < last then ⟨0, some day, none⟩
    else if day ≤ last then ⟨idle.days, some last, none⟩
    else if last + 31 < day ∧ workspaceBornOut idle.ahead day = false then ⟨idle.days, some last, some day⟩
    else ⟨idle.days + 1, some day, none⟩

/-- The first day can be the one the pass itself ran on, so 31 make 30 whole. -/
def workspaceServerInUse (idleDays : Nat) : Bool := Nat.ble idleDays 31

/-- A day counted elsewhere adds one at most, whatever the clock read. -/
theorem workspaceIdleAddsOneAtMost (idle : WorkspaceIdle) (day : Nat) :
    (workspaceIdleAfter idle day).days ≤ idle.days + 1 := by
  unfold workspaceIdleAfter; (repeat' split) <;> simp

theorem workspaceIdleBound (idle : WorkspaceIdle) (counted : List Nat) :
    (counted.foldl workspaceIdleAfter idle).days ≤ idle.days + counted.length := by
  induction counted generalizing idle with
  | nil => simp
  | cons day rest more =>
    have next := more (workspaceIdleAfter idle day)
    have one := workspaceIdleAddsOneAtMost idle day
    simp only [List.foldl_cons, List.length_cons]; omega

/-- A server stays in use through 31 days counted elsewhere, on any clock. -/
theorem workspaceServerStaysInUse (last : Option Nat) (counted : List Nat) (few : counted.length ≤ 31) :
    workspaceServerInUse (counted.foldl workspaceIdleAfter ⟨0, last, none⟩).days = true := by
  have bound := workspaceIdleBound ⟨0, last, none⟩ counted
  simp only [workspaceServerInUse, Nat.ble_eq]; simp only at bound; omega

/-- A second server that counts the same day adds nothing. -/
theorem workspaceIdleCountsADayOnce (idle : WorkspaceIdle) (day : Nat) :
    workspaceIdleAfter (workspaceIdleAfter idle day) day = workspaceIdleAfter idle day := by
  obtain ⟨days, last, ahead⟩ := idle
  cases last with
  | none => simp [workspaceIdleAfter]
  | some last =>
    by_cases back : day + 31 < last
    · simp [workspaceIdleAfter, back]
    by_cases seen : day ≤ last
    · simp [workspaceIdleAfter, back, seen]
    by_cases far : last + 31 < day ∧ workspaceBornOut ahead day = false
    · have itself : workspaceBornOut (some day) day = false := by simp [workspaceBornOut, Nat.blt_eq]
      simp [workspaceIdleAfter, back, seen, far, itself]
    · simp [workspaceIdleAfter, back, seen, far]

/-- Only a day later than every one counted since the last start adds to them,
so a clock set back adds nothing by coming to the same dates again. -/
theorem workspaceIdleOnlyGoesForward (idle : WorkspaceIdle) (day last : Nat) (was : idle.last = some last) :
    let next := workspaceIdleAfter idle day
    (idle.days < next.days → last < day ∧ next.last = some day) ∧
      (next.days = 0 ∨ ∃ now, next.last = some now ∧ last ≤ now) := by
  simp only [workspaceIdleAfter, was]
  (repeat' split) <;> simp_all <;> omega

/-- One reading more than 31 days ahead, put right before the next, is as if
it had never been. -/
theorem workspaceIdleForgetsOneReadingFarAhead (days last ahead day : Nat)
    (far : last + 31 < ahead) (right : day ≤ last + 31) (sane : last ≤ day + 31) :
    workspaceIdleAfter (workspaceIdleAfter ⟨days, some last, none⟩ ahead) day =
      workspaceIdleAfter ⟨days, some last, none⟩ day := by
  have a : ¬ ahead + 31 < last := by omega
  have b : ¬ ahead ≤ last := by omega
  have c : ¬ last + 31 < day := by omega
  simp [workspaceIdleAfter, workspaceBornOut, a, b, c, far]

structure OtherServer where
  idleDays : Nat
  exchanged : Bool
  days : Nat

def workspaceWaitsFor (s : OtherServer) : Bool := s.exchanged && workspaceServerInUse s.idleDays

def workspaceMayGo (p : WorkspaceProof) (days : Nat) (fresh : Bool) (others : List OtherServer) : Bool :=
  workspaceDue p days && fresh && others.all fun s => !workspaceWaitsFor s || s.days == 31

theorem workspaceMayGoNeedsDue (p : WorkspaceProof) (d : Nat) (f : Bool) (o : List OtherServer)
    (go : workspaceMayGo p d f o = true) : workspaceDue p d = true := by
  simp only [workspaceMayGo, Bool.and_eq_true] at go; exact go.1.1

theorem workspaceMayGoNeedsHolds (p : WorkspaceProof) (d : Nat) (f : Bool) (o : List OtherServer)
    (go : workspaceMayGo p d f o = true) : p.supplied = true ∧ p.free = true :=
  have due := workspaceMayGoNeedsDue p d f o go
  ⟨workspaceDueNeedsSupplied p d due, workspaceDueNeedsFree p d due⟩

theorem workspaceMayGoNeedsAFreshCheck (p : WorkspaceProof) (d : Nat) (f : Bool) (o : List OtherServer)
    (go : workspaceMayGo p d f o = true) : f = true := by
  simp only [workspaceMayGo, Bool.and_eq_true] at go; exact go.1.2

theorem workspaceMayGoNeedsEveryServerInUse (p : WorkspaceProof) (d : Nat) (f : Bool)
    (o : List OtherServer) (go : workspaceMayGo p d f o = true)
    (s : OtherServer) (listed : s ∈ o) (used : workspaceServerInUse s.idleDays = true)
    (had : s.exchanged = true) : s.days = 31 := by
  simp only [workspaceMayGo, Bool.and_eq_true, List.all_eq_true] at go
  have one := go.2 s listed
  simpa [workspaceWaitsFor, had, used] using one

/-- What a check leaves of a server's days. They are over only where it found
that server's files as its list has them, today, and no presentation there that
needs the folder. -/
def workspaceDaysBorneOut (days : Nat) (borneOut : Bool) : Nat :=
  if borneOut then days else min 30 days

theorem workspaceDaysBorneOutAddsNothing (d : Nat) (b : Bool) : workspaceDaysBorneOut d b ≤ d := by
  cases b <;> simp [workspaceDaysBorneOut]; omega

/-- So a folder that one server in use refused goes by no other's check. -/
theorem aServerThatRefusesHoldsTheFolder (p : WorkspaceProof) (d : Nat) (f : Bool) (o : List OtherServer)
    (s : OtherServer) (listed : s ∈ o) (used : workspaceServerInUse s.idleDays = true)
    (had : s.exchanged = true) (days : Nat) (refused : s.days = workspaceDaysBorneOut days false) :
    workspaceMayGo p d f o = false := by
  cases go : workspaceMayGo p d f o with
  | false => rfl
  | true =>
    have over := workspaceMayGoNeedsEveryServerInUse p d f o go s listed used had
    simp [workspaceDaysBorneOut] at refused
    omega

theorem aServerLeftBehindHoldsNothing (s : OtherServer) (left : 31 < s.idleDays) :
    workspaceWaitsFor s = false := by
  have old : Nat.ble s.idleDays 31 = false := by
    rw [← Bool.not_eq_true, Nat.ble_eq]; omega
  simp [workspaceWaitsFor, workspaceServerInUse, old]

/-! The move to the Trash is made in the check that named the folder, under its
lock. Each thing that can have changed since is asked again, and one that can't
be told counts as false. Only this device's folder is moved. A move that fails
leaves it, and a folder that is only on the server is passed over. `here` is
whether the folder is still the one whose days were counted. -/

inductive WorkspaceRemoval where
  | nothing | move
  deriving DecidableEq

def workspaceRemoval (ready unused deleted unpresented here : Bool) : WorkspaceRemoval :=
  if ready && unused && deleted && unpresented && here then .move else .nothing

theorem aRemovalNeedsEveryAnswer (ready unused deleted unpresented here : Bool) :
    workspaceRemoval ready unused deleted unpresented here = .move ↔
      ready = true ∧ unused = true ∧ deleted = true ∧ unpresented = true ∧ here = true := by
  cases ready <;> cases unused <;> cases deleted <;> cases unpresented <;> cases here <;>
    simp [workspaceRemoval]

theorem aRemovalNeedsTheDaysCheck (p : WorkspaceProof) (d : Nat) (f : Bool) (o : List OtherServer)
    (unused deleted unpresented here : Bool)
    (go : workspaceRemoval (workspaceMayGo p d f o) unused deleted unpresented here = .move) :
    f = true ∧ d = 31 :=
  have may := ((aRemovalNeedsEveryAnswer _ _ _ _ _).mp go).1
  ⟨workspaceMayGoNeedsAFreshCheck p d f o may, workspaceDueNeedsThirtyOne p d (workspaceMayGoNeedsDue p d f o may)⟩

/-! A folder is tried once a day, whichever server's check it is. `tried` is
the day it was last tried. A count keeps it, but not from a clock that was far
ahead. -/

def workspaceActsOn (tried : Option Nat) (today : Nat) : Bool :=
  match tried with
  | none => true
  | some day => day < today

def workspaceTryKept (tried : Option Nat) (today : Nat) : Option Nat :=
  tried.filter (· ≤ today + 31)

theorem aFolderIsActedOnOnceADay (day today : Nat) :
    workspaceActsOn (some day) today = true ↔ day < today := by
  simp [workspaceActsOn]

/-- So whatever the clock had said, a try holds the folder 31 days at most. -/
theorem aTryHoldsNoFolderForLong (tried : Option Nat) (today later : Nat) (past : today + 31 < later) :
    workspaceActsOn (workspaceTryKept tried today) later = true := by
  cases tried with
  | none => simp [workspaceTryKept, workspaceActsOn]
  | some day =>
    by_cases near : day ≤ today + 31
    · have : day < later := by omega
      simp [workspaceTryKept, workspaceActsOn, Option.filter, near, this]
    · simp [workspaceTryKept, workspaceActsOn, Option.filter, near]

/-- Whether the folder is still here afterwards. `worked` is the move's own. -/
def workspaceFolderAfter (removal : WorkspaceRemoval) (worked here : Bool) : Bool :=
  here && !(removal == .move && worked)

theorem aFailedMoveLeavesTheFolder (removal : WorkspaceRemoval) (here : Bool) :
    workspaceFolderAfter removal false here = here := by
  simp [workspaceFolderAfter]

/-- Whether a wait can be for the folder found `now`, by the number of the one
`counted`, none for no folder. Its answer is part of `samePair` below. -/
def workspaceSameFolder (counted now : Option Nat) : Bool :=
  match now with
  | none => true
  | some _ => now == counted

/-- A folder that comes back was gone, whichever it is. -/
theorem aFolderPutBackStartsOver (now : Nat) : workspaceSameFolder none (some now) = false := by
  simp [workspaceSameFolder]

theorem anotherFolderStartsOver (counted now : Nat) (other : counted ≠ now) :
    workspaceSameFolder (some counted) (some now) = false := by
  simp [workspaceSameFolder, Ne.symm other]

theorem aFolderThatWentKeepsItsDays (counted : Option Nat) : workspaceSameFolder counted none = true := rfl

-- The pair is (last UTC day, counted increments). An absent row has no
-- matching pair. Swift rejects negative stored fields before arithmetic.
def workspaceStep (last days today : Nat) (proved owner samePair sameRule : Bool) :
    Option (Nat × Nat) :=
  let start := if proved then some (today, 0) else none
  if owner then none
  else if !samePair || !sameRule || days > 31 then start
  else if !proved then some (last, days)
  else if last > today + 31 then start
  else if today > last then some (today, min 31 (days + 1))
  else some (last, days)

theorem workspaceStepBounds (l d t next count : Nat) (p o a v : Bool)
    (step : workspaceStep l d t p o a v = some (next, count)) :
    count ≤ 31 ∧ count ≤ d + 1 ∧ (d < count → l < t ∧ next = t) := by
  unfold workspaceStep at step
  dsimp only at step
  (repeat' split at step) <;> simp_all <;> omega

theorem workspaceClosedAddsNothing (l d t next count : Nat) (o a v : Bool)
    (step : workspaceStep l d t false o a v = some (next, count)) :
    next = l ∧ count = d := by
  simp [workspaceStep] at step
  (repeat' split at step) <;> simp_all <;> omega

theorem workspaceOwnerClears (l d t : Nat) (p a v : Bool) :
    workspaceStep l d t p true a v = none := by
  simp [workspaceStep]

theorem workspaceReset (l d t : Nat) (p a v : Bool)
    (reset : a = false ∨ v = false) :
    workspaceStep l d t p false a v = if p then some (t, 0) else none := by
  rcases reset with h | h <;> simp [workspaceStep, h]

-- Count actual increments since the last start. A non-increasing count
-- cannot move the last day backwards except when the wait starts over.
inductive WorkspaceRun (first : Nat) : Nat → Nat → Nat → Prop where
  | start : WorkspaceRun first first 0 0
  | step {l d n t next count : Nat} {p : Bool} :
      WorkspaceRun first l d n →
      l ≤ t + 31 →
      workspaceStep l d t p false true true = some (next, count) →
      WorkspaceRun first next count (if d < count then n + 1 else n)
  | refused {l d n : Nat} :
      WorkspaceRun first l d n → WorkspaceRun first l (workspaceDaysBorneOut d false) n

theorem workspaceRunBound (first last days increments : Nat)
    (run : WorkspaceRun first last days increments) :
    days ≤ last - first ∧ days ≤ increments ∧ days ≤ 31 ∧ first ≤ last := by
  induction run with
  | start => simp
  | @step l d n t next count p _ near step ih =>
    have bound := workspaceStepBounds _ _ _ _ _ _ _ _ _ step
    have mono : l ≤ next := by
      have sane := ih.2.2.1
      simp [workspaceStep, Nat.not_lt.mpr near, Nat.not_lt.mpr sane] at step
      (repeat' split at step) <;> simp_all <;> omega
    split <;> omega
  | @refused l d n _ ih =>
    have less := workspaceDaysBorneOutAddsNothing d false
    omega

theorem workspaceDueNeedsIncrements (first last days increments : Nat) (p : WorkspaceProof)
    (run : WorkspaceRun first last days increments) (due : workspaceDue p days = true) :
    31 ≤ increments := by
  have bound := workspaceRunBound _ _ _ _ run
  have full := workspaceDueNeedsThirtyOne p days due
  omega

def documentDeletionStamp (memberWrite : Option Nat) (now : Nat) : Nat :=
  match memberWrite with
  | none => now
  | some m => max now (m + 1)

def keptSavedAt (deletion written deletedAt saved : Option Nat) : Option Nat :=
  match deletion, deletedAt with
  | some t, some d =>
    if d ≤ documentDeletionStamp written t then later saved (some (d + 1)) else saved
  | _, _ => saved

theorem aLaterDeletionGetsNoKeep (t d : Nat) (written saved : Option Nat)
    (after : documentDeletionStamp written t < d) :
    keptSavedAt (some t) written (some d) saved = saved := by
  simp [keptSavedAt, Nat.not_le.mpr after]

theorem aSweepIsWithinItsWritingsBound (a b : Nat) (x y : Option Nat)
    (deletion : a ≤ b) (written : later x y = y) :
    documentDeletionStamp x a ≤ documentDeletionStamp y b := by
  cases x <;> cases y <;> simp [later, documentDeletionStamp] at * <;> omega

-- A surviving upload or a reaped file, on either kind of path.
theorem aKeptWritingsFileOutlivesItsTombstone (cls : FileClass) (ordinary : cls ≠ .media)
    (changed : Bool) (last saved written : Option Nat) (r d t : Nat)
    (tombstone : entryIsMember ⟨written, some r, some d, some r⟩ = false)
    (covered : d ≤ documentDeletionStamp written t) :
    let entry : ManifestEntry := ⟨written, some r, some d, some r⟩
    let file : HeldFile := ⟨changed, last, keptSavedAt (some t) written (some d) saved⟩
    filePlanAction cls (some entry) (some file) none (some r) =
        { uploadAction (.ifRevision r) with supersede := some d } ∧
    filePlanAction cls (some entry) (some file) none none =
        { uploadAction .ifAbsent with supersede := some d } := by
  obtain ⟨s, date, after⟩ : ∃ s, keptSavedAt (some t) written (some d) saved = some s ∧ d < s := by
    cases saved <;> simp [keptSavedAt, covered, later] <;> omega
  simp [filePlanAction, tombstone, date, deletesRevision, savedAfter, after, ordinary]

theorem aSweptFileOfAHeldWritingSurvives (cls : FileClass) (ordinary : cls ≠ .media)
    (changed : Bool) (last saved x y : Option Nat) (r a b : Nat)
    (deletion : a ≤ b) (written : later x y = y)
    (tombstone : entryIsMember ⟨y, some r, some (documentDeletionStamp x a), some r⟩ = false) :
    let d := documentDeletionStamp x a
    let entry : ManifestEntry := ⟨y, some r, some d, some r⟩
    let file : HeldFile := ⟨changed, last, keptSavedAt (some b) y (some d) saved⟩
    filePlanAction cls (some entry) (some file) none (some r) =
        { uploadAction (.ifRevision r) with supersede := some d } ∧
    filePlanAction cls (some entry) (some file) none none =
        { uploadAction .ifAbsent with supersede := some d } :=
  aKeptWritingsFileOutlivesItsTombstone cls ordinary changed last saved y r _ b tombstone
    (aSweepIsWithinItsWritingsBound a b x y deletion written)

theorem aHeldWritingKeepsItsDocuments (deleted isOpen moving : Bool) :
    writingFilesSwept deleted true isOpen moving = false := by
  simp [writingFilesSwept]

theorem anOpenWritingKeepsItsFiles (deleted held moving : Bool) :
    writingFilesSwept deleted held true moving = false := by
  simp [writingFilesSwept]

theorem aWaitingMoveKeepsItsSourceFiles (deleted held isOpen : Bool) :
    writingFilesSwept deleted held isOpen true = false := by
  simp [writingFilesSwept]

/-! ### A document an editor takes along

An editor that has recovered its writing under a new ID takes a document
there without waiting for the move. The old file goes only once it stands
there and the library has the save, is what was read, and a move of it still
waits. -/

def takesOldDocument (placed recorded oldUnchanged rootsAreLibrary moveWaits : Bool) : Bool :=
  placed && recorded && oldUnchanged && rootsAreLibrary && moveWaits

theorem anOldDocumentStaysUntilItIsPlaced (recorded oldUnchanged rootsAreLibrary moveWaits : Bool) :
    takesOldDocument false recorded oldUnchanged rootsAreLibrary moveWaits = false := by
  simp [takesOldDocument]

-- Unrecorded, the new file can still go with a deletion made before it.
theorem anOldDocumentStaysUntilItsSaveIsRecorded (placed oldUnchanged rootsAreLibrary moveWaits : Bool) :
    takesOldDocument placed false oldUnchanged rootsAreLibrary moveWaits = false := by
  simp [takesOldDocument]

theorem anOldDocumentChangedSinceStays (placed recorded rootsAreLibrary moveWaits : Bool) :
    takesOldDocument placed recorded false rootsAreLibrary moveWaits = false := by
  simp [takesOldDocument]

-- With the move waiting, no sweep takes the old files either.
theorem anOldDocumentGoesOnlyWhileItsMoveWaits
    (placed recorded oldUnchanged rootsAreLibrary moveWaits deleted held isOpen : Bool)
    (goes : takesOldDocument placed recorded oldUnchanged rootsAreLibrary moveWaits = true) :
    writingFilesSwept deleted held isOpen moveWaits = false := by
  simp_all [takesOldDocument, writingFilesSwept]

/-! ### A source of a writing that was once deleted

Clearing up after a deleted writing puts its sources under tombstones, and a
device still holding the writing meets them. A person can have removed a
source by hand too, and the folder's list of removed files names those. Until
the list here is the server's latest it can't be asked, so the source waits. -/

inductive SourceFate where
  | carriedOut | sentAgain | left
  deriving DecidableEq

def sourceUnderTombstone (held recordedDeleted namedRemoved listIsLatest : Bool) : SourceFate :=
  if !held || !recordedDeleted || namedRemoved then .carriedOut
  else if listIsLatest then .sentAgain else .left

theorem aSourceNobodyRemovedIsNeverTaken (listIsLatest : Bool) :
    sourceUnderTombstone true true false listIsLatest ≠ .carriedOut := by
  cases listIsLatest <;> decide

theorem aSourceAPersonRemovedIsTaken (held recordedDeleted listIsLatest : Bool) :
    sourceUnderTombstone held recordedDeleted true listIsLatest = .carriedOut := by
  simp [sourceUnderTombstone]

/-! The list goes to every server a device uses, and can be there before the
tombstone is. So it says a source was removed only along with that server's own
tombstone. A person's removal has one date in both. A later tombstone was made
in clearing up, and a source here `since` after the tombstone is another one. -/

def removalIsNamed (listed tombstone : Option Nat) (since : Nat) : Bool :=
  match listed, tombstone with
  | some l, some t => Nat.ble since t && Nat.ble t l
  | _, _ => false

theorem aListAloneRemovesNoSource (listed : Option Nat) (since : Nat) :
    removalIsNamed listed none since = false := by
  cases listed <;> rfl

theorem aRemovalMadeByHandIsNamed (d since : Nat) (before : since ≤ d) :
    removalIsNamed (some d) (some d) since = true := by
  simp [removalIsNamed, before]

-- Another server's list can only be merged in, which moves its date later.
theorem anotherServersListTakesNoRemovalBack (d other since : Nat) (before : since ≤ d) :
    removalIsNamed (some (max d other)) (some d) since = true := by
  simp only [removalIsNamed, Bool.and_eq_true, Nat.ble_eq]
  omega

theorem clearingUpIsNotNamed (l t since : Nat) (later : l < t) :
    removalIsNamed (some l) (some t) since = false := by
  have after : Nat.ble t l = false := by rw [← Bool.not_eq_true, Nat.ble_eq]; omega
  simp [removalIsNamed, after]

theorem aSourceAttachedSinceIsNotNamed (listed : Option Nat) (now d : Nat) (p : Option Nat) :
    removalIsNamed listed (some d) ((sourceAttachment .discovered now ⟨p, some d⟩).presentSince.getD 0) = false := by
  cases listed with
  | none => rfl
  | some l => simp [removalIsNamed, sourceAttachment]; omega

/-! A tombstone that comes without its list reads as one made in clearing up. So
the device that removed the source holds the tombstone back while its list has
still to go up: until the next pass where it has just merged the server's, and
for a day where the server doesn't take it. -/

def waitsForItsList (listHeld listBehind merged : Bool) (deletedAt now wait : Nat) : Bool :=
  listHeld || (listBehind && (merged || Nat.blt (now - deletedAt + (deletedAt - now)) wait))

-- A list held for a copy the manifest names has not been refused, however old
-- the removal. `aCopyThatNeverComesHoldsNothingForGood` says when it goes.
theorem aRemovalWaitsForAHeldList (listBehind merged : Bool) (deletedAt now wait : Nat) :
    waitsForItsList true listBehind merged deletedAt now wait = true := by simp [waitsForItsList]

theorem aRemovalGoesWithItsList (merged : Bool) (deletedAt now wait : Nat) :
    waitsForItsList false false merged deletedAt now wait = false := by simp [waitsForItsList]

theorem aRemovalWaitsForAMergedList (deletedAt now wait : Nat) :
    waitsForItsList false true true deletedAt now wait = true := by simp [waitsForItsList]

-- Whatever clock dated the removal, a time comes when it goes.
theorem aRefusedListHoldsNoRemovalForGood (deletedAt now wait : Nat) (over : deletedAt + wait ≤ now) :
    waitsForItsList false true false deletedAt now wait = false := by
  have : Nat.blt (now - deletedAt + (deletedAt - now)) wait = false := by
    rw [← Bool.not_eq_true, Nat.blt_eq]; omega
  simp [waitsForItsList, this]

/-! A fetched source that the list names is another one where the server's copy
was written after the removal. It is dated by that write. -/

def fetchedSourceSince (t : Tombstone) (written : Option Nat) : Option Nat :=
  match t.deletedAt, written with
  | some d, some w => if t.presentSince.getD 0 ≤ d ∧ d < w then some w else t.presentSince
  | _, _ => t.presentSince

theorem aSourceWrittenSinceItsRemovalIsAnotherOne (listed p : Option Nat) (d w : Nat) (since : d < w) :
    removalIsNamed listed (some d) ((fetchedSourceSince ⟨p, some d⟩ (some w)).getD 0) = false := by
  cases listed with
  | none => rfl
  | some l =>
    simp only [removalIsNamed, fetchedSourceSince, Bool.and_eq_false_iff]
    left
    rw [← Bool.not_eq_true, Nat.ble_eq]
    split <;> simp_all <;> omega

theorem aFetchDatesNothingTheListLeavesAlone (p written : Option Nat) :
    fetchedSourceSince ⟨p, none⟩ written = p := by cases written <;> rfl

/-! A device that uses two servers can hear of a removal at one and find the
source still counted at the other. It had that copy, so it doesn't fetch it
again, and the one server's removal doesn't meet it again. A device that never
had it, or that a person asks for it, does fetch it. -/

def sourceStaysAway (here listedRemoved had removedHere askedFor : Bool) : Bool :=
  !here && listedRemoved && had && !removedHere && !askedFor

theorem aSourceNeverHadIsFetched (here listedRemoved removedHere askedFor : Bool) :
    sourceStaysAway here listedRemoved false removedHere askedFor = false := by
  simp [sourceStaysAway]

theorem aRemovalMadeHereIsStillTold (here listedRemoved had askedFor : Bool) :
    sourceStaysAway here listedRemoved had true askedFor = false := by
  simp [sourceStaysAway]

theorem aSourceTakenElsewhereStaysAway : sourceStaysAway false true true false false = true := by decide

-- Sent again as one attached again is, so the date goes out in the list.
theorem aSourceSentAgainOutlivesItsTombstone (changed : Bool) (last present written : Option Nat)
    (now r d : Nat) (tombstone : entryIsMember ⟨written, some r, some d, some r⟩ = false) :
    let entry : ManifestEntry := ⟨written, some r, some d, some r⟩
    let file : HeldFile :=
      ⟨changed, last, (sourceAttachment .discovered now ⟨present, some d⟩).presentSince⟩
    filePlanAction .unlisted (some entry) (some file) none (some r) =
        { uploadAction (.ifRevision r) with supersede := some d } ∧
    filePlanAction .unlisted (some entry) (some file) none none =
        { uploadAction .ifAbsent with supersede := some d } := by
  have after : d < max (present.getD 0) (max now (d + 1)) := by omega
  simp [filePlanAction, tombstone, sourceAttachment, deletesRevision, savedAfter, after]

/-! ### The folder of a deleted writing, and one with no row

A folder is frozen while its writing is recorded deleted and nobody uses it.
A pass sends, fetches and deletes nothing there but the server's copy of a
file under a tombstone, and only where this device holds none. A source the
person removed here still goes from the server. A folder with
no row and no such record may be that of a writing still on its way, so a
tombstone takes nothing from it either, but for a source a person removed
(`removalIsNamed`). -/

def workspaceFileLeft (frozen hasRow tombstoned here savedSince putBack removedHere named : Bool) : Bool :=
  if removedHere then false
  else if !tombstoned then frozen
  else if frozen then here || putBack
  else here && !hasRow && !savedSince && !named

-- A tombstone that names no copy can't say that the one listed isn't another's.
-- `removed` is a removal queued here, which a file that is here again cancels.
-- Another's copy in a frozen folder is neither fetched nor adopted.
def workspaceFilePlan (frozen hasRow : Bool) (entry : Option ManifestEntry) (held : Option HeldFile)
    (removed listed deletedRecord : Option Nat) (named : Bool := false) : PlanAction :=
  let tombstoned := entry.any fun e => !entryIsMember e && e.deletedAt.isSome
  let savedSince := match held, entry.bind (·.deletedAt) with
    | some h, some d => savedAfter h d
    | _, _ => false
  let putBack := match entry, listed with
    | some e, some r => !(namesACopy e && deletesRevision e r)
    | _, _ => false
  if workspaceFileLeft frozen hasRow tombstoned held.isSome savedSince putBack removed.isSome named then {}
  else
    let action := filePlanAction .unlisted entry held removed listed (deletedRecord := deletedRecord)
    if frozen then { action with download := false, adopt := none } else action

theorem aFrozenFolderIsOnlyReaped (hasRow named : Bool) (entry : Option ManifestEntry)
    (held : Option HeldFile) (listed deletedRecord : Option Nat) :
    workspaceFilePlan true hasRow entry held none listed deletedRecord named = {} ∨
      (held = none ∧ workspaceFilePlan true hasRow entry held none listed deletedRecord named = { reap := listed }) := by
  cases entry with
  | none => simp [workspaceFilePlan, workspaceFileLeft]
  | some e =>
    cases hd : e.deletedAt with
    | none => simp [workspaceFilePlan, workspaceFileLeft, hd]
    | some d =>
      cases hm : entryIsMember e with
      | true => simp [workspaceFilePlan, workspaceFileLeft, hd, hm]
      | false =>
        cases held with
        | some h => simp [workspaceFilePlan, workspaceFileLeft, hd, hm]
        | none =>
          cases listed with
          | none => simp [workspaceFilePlan, workspaceFileLeft, filePlanAction, hd, hm]
          | some r =>
            cases hr : deletesRevision e r <;> cases hn : namesACopy e <;>
              simp [workspaceFilePlan, workspaceFileLeft, filePlanAction, hd, hm, hr, hn]

theorem anUnnamedDeletionReapsNothingInAFrozenFolder (hasRow named : Bool) (e : ManifestEntry)
    (held : Option HeldFile) (unnamed : namesACopy e = false) (listed deletedRecord : Option Nat) :
    (workspaceFilePlan true hasRow (some e) held none listed deletedRecord named).reap = none := by
  rcases aFrozenFolderIsOnlyReaped hasRow named (some e) held listed deletedRecord with h | ⟨rfl, h⟩
  · rw [h]
  · cases listed with
    | none => rw [h]
    | some r =>
      cases hd : e.deletedAt <;> cases hm : entryIsMember e <;>
        simp [workspaceFilePlan, workspaceFileLeft, hd, hm, unnamed]

-- Once the folder is in the Trash its files are members with no copy here.
theorem aFolderInTheTrashIsNotFetched (hasRow named : Bool) (entry : ManifestEntry)
    (kept : entry.deletedAt = none) (listed deletedRecord : Option Nat) :
    workspaceFilePlan true hasRow (some entry) none none listed deletedRecord named = {} := by
  simp [workspaceFilePlan, workspaceFileLeft, kept]

-- The removal goes out, or a copy written since has settled it. Either way
-- nothing comes down and nothing goes up.
theorem aRemovalLeavesAFrozenFolder (hasRow : Bool) (entry : Option ManifestEntry)
    (listed deletedRecord : Option Nat) (d : Nat) :
    let action := workspaceFilePlan true hasRow entry none (some d) listed deletedRecord
    (action.tombstone = some d ∨ action.settled = true) ∧ action.download = false ∧ action.adopt = none ∧
      action.upload = none ∧ action.merge = none ∧ action.deleteLocally = false := by
  simp only [workspaceFilePlan, workspaceFileLeft, filePlanAction, changeAction, Option.isSome, ite_true]
  repeat' split
  all_goals simp_all

theorem aTombstoneTakesNoFileWithoutARow (frozen : Bool) (entry : Option ManifestEntry)
    (held : Option HeldFile) (listed deletedRecord : Option Nat) :
    (workspaceFilePlan frozen false entry held none listed deletedRecord).deleteLocally = false := by
  cases frozen with
  | true =>
    rcases aFrozenFolderIsOnlyReaped false false entry held listed deletedRecord with h | ⟨_, h⟩ <;> rw [h]
  | false =>
    have keeps := (changeActionNeverDeletes .unlisted held listed).1
    cases entry with
    | none =>
      cases listed <;> cases held <;>
        simp_all [workspaceFilePlan, workspaceFileLeft, filePlanAction, uploadAction]
    | some e =>
      cases hd : e.deletedAt with
      | none =>
        cases hm : entryIsMember e <;> cases listed <;> cases held <;>
          simp_all [workspaceFilePlan, workspaceFileLeft, filePlanAction, uploadAction]
      | some d =>
        cases hm : entryIsMember e with
        | true => simp [workspaceFilePlan, workspaceFileLeft, filePlanAction, hd, hm, keeps]
        | false =>
          cases held with
          | none =>
            cases listed with
            | none => simp [workspaceFilePlan, workspaceFileLeft, filePlanAction, hd, hm]
            | some r =>
              cases hr : deletesRevision e r <;>
                simp_all [workspaceFilePlan, workspaceFileLeft, filePlanAction]
          | some h =>
            cases hs : savedAfter h d with
            | false => simp [workspaceFilePlan, workspaceFileLeft, hd, hm, hs]
            | true =>
              cases listed with
              | none => simp [workspaceFilePlan, workspaceFileLeft, filePlanAction, uploadAction, hd, hm, hs]
              | some r =>
                cases hr : deletesRevision e r <;>
                  simp_all [workspaceFilePlan, workspaceFileLeft, filePlanAction, uploadAction]

theorem aSourceAPersonRemovedGoesWithoutARow (written r listed : Option Nat) (d : Nat) (h : HeldFile)
    (tombstone : entryIsMember ⟨written, r, some d, r⟩ = false) (before : savedAfter h d = false)
    (covered : listed.all (deletesRevision ⟨written, r, some d, r⟩) = true) :
    (workspaceFilePlan false false (some ⟨written, r, some d, r⟩) (some h) none listed none true).deleteLocally = true := by
  cases listed with
  | none => simp [workspaceFilePlan, workspaceFileLeft, filePlanAction, tombstone, before]
  | some l => simp_all [workspaceFilePlan, workspaceFileLeft, filePlanAction]

/-! ### A document saved after its writing was deleted elsewhere

A person's save of a file beside a writing says the writing was still
wanted. A device that holds the row takes the save into its ledger entry as
a merge would. One whose row has gone can only keep the files and wait. A
deletion made on the device itself is never undone by a save there. -/

inductive DocumentSaveFate where
  | kept | before | awaiting | deletedHere
  deriving DecidableEq

-- `goneHere` is none where no row is known to have gone, else whether it was
-- deleted here. A row that went with its module can be in no ledger.
def documentSaveFate (held : Bool) (goneHere : Option Bool) (saved : Nat)
    (deleted : Option Nat) : DocumentSaveFate :=
  if held then .kept
  else match goneHere, deleted with
    | some true, _ => .deletedHere
    | none, none => .kept
    | some false, none => .awaiting
    | _, some d => if d < saved then .awaiting else .before

-- `m` is the second the row is stored as. A row with no record of its own
-- save is read as present to the end of that second. Any earlier time would
-- be read as exact, so that end is recorded in its place.
def presenceOfRow (m : Nat) (p : Option Nat) : Nat :=
  match p with
  | some p => if m * 1000 ≤ p then p else (m + 1) * 1000
  | none => (m + 1) * 1000

def joinDocumentSave (saved m : Nat) (t : Tombstone) : Tombstone :=
  ⟨some (max saved (presenceOfRow m t.presentSince)), t.deletedAt⟩

theorem aRowsPresenceIsInItsSecond (m : Nat) (p : Option Nat) : m * 1000 ≤ presenceOfRow m p := by
  cases p with
  | none => simp only [presenceOfRow]; omega
  | some p => simp only [presenceOfRow]; split <;> omega

theorem anExactPresenceIsItself (m x : Nat) (h : m * 1000 ≤ x) : presenceOfRow m (some x) = x := by
  simp only [presenceOfRow, h, ite_true]

theorem aRowIsJudgedByItsPresence (m d : Nat) (p : Option Nat) :
    tombstoneDeletesSecondsCopy ⟨p, some d⟩ (some m) = Decidable.decide (presenceOfRow m p ≤ d) := by
  cases p with
  | none => rfl
  | some p =>
    by_cases h : m * 1000 ≤ p
    · simp only [tombstoneDeletesSecondsCopy, presenceOfRow, h, ite_true, tombstoneDeletes, later, Option.getD]
      rfl
    · simp only [tombstoneDeletesSecondsCopy, presenceOfRow, h, ite_false, tombstoneDeletes, later, Option.getD]
      exact decide_eq_decide.mpr (by omega)

-- Everything a save does for a writing held here: it is deleted only where it
-- already was, and by a deletion no earlier than the save. So a recorded save
-- never deletes a held writing, and never undoes a deletion made after it.
theorem aDocumentSaveOnlyEverKeepsAHeldWriting (s m d : Nat) (p : Option Nat) :
    tombstoneDeletesSecondsCopy (joinDocumentSave s m ⟨p, some d⟩) (some m) =
      (tombstoneDeletesSecondsCopy ⟨p, some d⟩ (some m) && Decidable.decide (s ≤ d)) := by
  have h := aRowsPresenceIsInItsSecond m p
  simp only [joinDocumentSave]
  rw [aRowIsJudgedByItsPresence, aRowIsJudgedByItsPresence, anExactPresenceIsItself _ _ (by omega), ← Bool.decide_and]
  exact decide_eq_decide.mpr (by omega)

theorem aDocumentSavedAfterADeletionKeepsItsWriting (s m d : Nat) (p : Option Nat) (after : d < s) :
    tombstoneDeletesSecondsCopy (joinDocumentSave s m ⟨p, some d⟩) (some m) = false := by
  rw [aDocumentSaveOnlyEverKeepsAHeldWriting, decide_eq_false (by omega : ¬ s ≤ d), Bool.and_false]

-- Taken in late, or by a device whose clock runs behind, it changes nothing.
theorem aDocumentSavedBeforeADeletionChangesNothing (s m d : Nat) (p : Option Nat) (before : s ≤ d) :
    tombstoneDeletesSecondsCopy (joinDocumentSave s m ⟨p, some d⟩) (some m) =
      tombstoneDeletesSecondsCopy ⟨p, some d⟩ (some m) := by
  rw [aDocumentSaveOnlyEverKeepsAHeldWriting, decide_eq_true before, Bool.and_true]

theorem documentSavesCommute (a b m : Nat) (t : Tombstone) :
    joinDocumentSave a m (joinDocumentSave b m t) = joinDocumentSave b m (joinDocumentSave a m t) := by
  have h := aRowsPresenceIsInItsSecond m t.presentSince
  simp only [joinDocumentSave]
  rw [anExactPresenceIsItself _ _ (by omega), anExactPresenceIsItself _ _ (by omega), Nat.max_left_comm]

theorem aRepeatedDocumentSaveAddsNothing (a m : Nat) (t : Tombstone) :
    joinDocumentSave a m (joinDocumentSave a m t) = joinDocumentSave a m t := by
  have h := aRowsPresenceIsInItsSecond m t.presentSince
  simp only [joinDocumentSave]
  rw [anExactPresenceIsItself _ _ (by omega), ← Nat.max_assoc, Nat.max_self]

theorem aMergedPresenceIsNoLater (m : Nat) (p q : Option Nat) :
    presenceOfRow m (later p q) ≤ max (presenceOfRow m p) (q.getD 0) := by
  cases q with
  | none => cases p <;> exact Nat.le_max_left _ _
  | some q =>
    cases p with
    | none => simp only [later, presenceOfRow, Option.getD_some]; split <;> omega
    | some p =>
      show (if m * 1000 ≤ max p q then max p q else (m + 1) * 1000) ≤ max (if m * 1000 ≤ p then p else (m + 1) * 1000) q
      by_cases h : m * 1000 ≤ p
      · rw [ite_eq_left (by omega), ite_eq_left h]
        exact Nat.le_refl _
      · rw [ite_eq_right h]
        split
        · exact Nat.max_le.mpr ⟨by omega, Nat.le_max_right _ _⟩
        · exact Nat.le_max_left _ _

-- Another device's entry can arrive on either side of the save. Taken in
-- after it, no writing goes that would have stayed.
theorem aLedgerMergedAfterADocumentSaveKeepsNoLess (s m d : Nat) (p q : Option Nat)
    (gone : tombstoneDeletesSecondsCopy (mergeTombstone (joinDocumentSave s m ⟨p, some d⟩) ⟨q, none⟩) (some m) = true) :
    tombstoneDeletesSecondsCopy (joinDocumentSave s m (mergeTombstone ⟨p, some d⟩ ⟨q, none⟩)) (some m) = true := by
  have own := aMergedPresenceIsNoLater m p q
  have h := aRowsPresenceIsInItsSecond m p
  have joined : later (some (max s (presenceOfRow m p))) q = some (max (max s (presenceOfRow m p)) (q.getD 0)) := by
    cases q <;> simp only [later, Option.getD, Nat.max_zero]
  simp only [joinDocumentSave, mergeTombstone, joined] at gone ⊢
  simp only [later] at gone ⊢
  rw [aRowIsJudgedByItsPresence, decide_eq_true_iff, anExactPresenceIsItself _ _ (by omega)] at gone
  have k := aRowsPresenceIsInItsSecond m (later p q)
  simp only [later] at k own
  rw [aRowIsJudgedByItsPresence, decide_eq_true_iff, anExactPresenceIsItself _ _ (by omega)]
  omega

theorem aWritingDeletedHereWaitsForNothing (s : Nat) (d : Option Nat) :
    documentSaveFate false (some true) s d = .deletedHere := by
  cases d <;> rfl

theorem onlyASaveAfterTheDeletionWaits (held : Bool) (here : Option Bool) (s : Nat) (d : Option Nat)
    (waits : documentSaveFate held here s d = .awaiting) :
    held = false ∧ here ≠ some true ∧ ∀ t, d = some t → t < s := by
  rcases here with _ | _ | _ <;> cases held <;> cases d <;> simp_all [documentSaveFate]

-- The sweep's tombstone removes the write it was dated after, whatever the
-- clock here said.
theorem aSweepRemovesTheWriteItIsDatedAfter (m now : Nat) (r : Option Nat) :
    entryIsMember (removeFile ⟨some m, r, none, none⟩ (documentDeletionStamp (some m) now) r) = false := by
  have later : laterStamp (none, none) (some (documentDeletionStamp (some m) now), r)
      = (some (documentDeletionStamp (some m) now), r) := by
    cases r <;> simp [laterStamp, stampLE, optKey]
  simp only [removeFile, ManifestEntry.written, ManifestEntry.deleted, later]
  simp [entryIsMember, ManifestEntry.withStamps, documentDeletionStamp]
  omega

/-! ### A document, marks or module deleted while a pass sent it

A writing document or a notes or writing module can be deleted after
gathering, and a rescue can move a writing's marks away. If this client no longer holds the path and its record identifies
the manifest write, date the deletion past that write. A different listed
revision can be a later upload elsewhere. Leave the deletion at its original
time in that case. Other kinds can retain a deletion across re-creation.
A dated installed archive picked again has left the pass's removal queue
before this is asked. -/

inductive QueuedPath where
  | document | marks | notes | writing | other
  deriving DecidableEq, Repr

def queuedDeletionStamp (kind : QueuedPath) (held : Bool) (deletedAt : Nat)
    (memberWrite : Option (Nat × Nat)) (recorded listed : Option Nat) : Nat :=
  match memberWrite with
  | some (written, rev) =>
    if kind != .other && !held && recorded == some rev && (listed.isNone || listed == some rev) then
      documentDeletionStamp (some written) deletedAt
    else deletedAt
  | none => deletedAt

-- Never earlier than the deletion was made.
theorem aQueuedDeletionIsNeverDatedEarlier (kind : QueuedPath) (held : Bool) (d : Nat)
    (m : Option (Nat × Nat)) (recorded listed : Option Nat) :
    d ≤ queuedDeletionStamp kind held d m recorded listed := by
  unfold queuedDeletionStamp
  split
  · split
    · simp only [documentDeletionStamp]; omega
    · exact Nat.le_refl d
  · exact Nat.le_refl d

-- Deleted while its own upload was in flight, dated before that upload's
-- write: dated past it, so the deletion is what the manifest keeps.
theorem anUploadDeletedInFlightStaysDeleted (kind : QueuedPath) (eligible : kind ≠ .other)
    (d written r : Nat) (listed : Option Nat)
    (shown : listed = none ∨ listed = some r) :
    written < queuedDeletionStamp kind false d (some (written, r)) (some r) listed := by
  rcases shown with h | h <;> subst h <;> (simp [queuedDeletionStamp, documentDeletionStamp, eligible]; omega)

-- And planned so: tombstoned past the write, and that copy reaped.
theorem anUploadDeletedInFlightIsReaped :
    filePlanAction .unlisted (some ⟨some 4, some 3, none, none⟩) none
        (some (queuedDeletionStamp .document false 2 (some (4, 3)) (some 3) (some 3))) (some 3)
      = { tombstone := some 5, reap := some 3 } := by decide

theorem aModuleDeletedInFlightIsReaped (kind : QueuedPath) (modulePath : kind = .notes ∨ kind = .writing) :
    filePlanAction .listed (some ⟨some 4, some 3, none, none⟩) none
        (some (queuedDeletionStamp kind false 2 (some (4, 3)) (some 3) (some 3))) (some 3)
      = { tombstone := some 5, reap := some 3 } := by
  rcases modulePath with h | h <;> subst h <;> decide

-- Marks a rescue took to a new ID, in the pass that first sent them.
theorem marksMovedInFlightAreReaped :
    filePlanAction .listed (some ⟨some 4, some 3, none, none⟩) none
        (some (queuedDeletionStamp .marks false 2 (some (4, 3)) (some 3) (some 3))) (some 3)
      = { tombstone := some 5, reap := some 3 } := by decide

-- Unstamped, the same deletion lost to the write and the document came back.
theorem anUnstampedDeletionLosesToTheUpload :
    filePlanAction .unlisted (some ⟨some 4, some 3, none, none⟩) none (some 2) (some 3)
      = { tombstone := some 2, download := true, settled := true } := by decide

-- A copy on the server other than the recorded one, uploaded elsewhere since
-- and not yet recorded, is never dated past: it would be reaped, unseen.
theorem anUnrecordedUploadElsewhereIsNotDatedPast (kind : QueuedPath) (d written r r' : Nat) (recorded : Option Nat)
    (other : r' ≠ r) :
    queuedDeletionStamp kind false d (some (written, r)) recorded (some r') = d := by
  simp [queuedDeletionStamp, other]

-- A copy put back by hand after an old tombstone, while this client, which
-- never saw it, deleted the copy it had: put back, whenever the deletion here
-- was made.
theorem aCopyPutBackAfterAnOlderTombstoneIsKept :
    filePlanAction .unlisted (some ⟨some 1, some 1, some 2, some 1⟩) none (some 5) (some 3) true (some 1)
      = { changeAction .unlisted none (some 3) with adopt := some 3, settled := true } := by decide

-- A copy of this client's own the manifest's later tombstone does not cover:
-- reaped on the strength of the queue alone, so not settled, and the deletion
-- waits for the reap to be done.
theorem aReapTheTombstoneDoesNotCoverWaitsForTheReap :
    filePlanAction .unlisted (some ⟨some 1, some 1, some 7, some 1⟩) none (some 5) (some 3) true (some 3)
      = { tombstone := some 5, reap := some 3 } := by decide

-- Unasked, an old deletion's copy is not known: the copy this client deleted
-- is reaped, and the deletion settled on the manifest's word, not left queued
-- for good waiting on a copy nobody will ask about.
theorem anUnaskedDeletionReapsItsCopyAndSettles :
    filePlanAction .unlisted (some ⟨some 1, some 1, some 7, some 1⟩) none (some 5) none true (some 3)
      = { tombstone := some 5, reap := some 3, settled := true } := by decide

-- Asked and unanswered, the deletion is left out of the pass, queued, and
-- planned on the next answer (`LampSyncBundlePass.defersDeletion`): where the
-- ask failed, or came back with no revision while the copy this client
-- deleted is one the manifest's deletion does not cover, since a server can
-- answer with no ETag for a file it holds.
def defersDeletion (asked threw hasRevision recordCovered : Bool) : Bool :=
  asked && (threw || (!hasRevision && !recordCovered))

theorem anUnansweredAskDefersTheDeletion (hasRevision recordCovered : Bool) :
    defersDeletion true true hasRevision recordCovered = true := by simp [defersDeletion]

theorem aBlankAnswerForAnUncoveredCopyDefersTheDeletion :
    defersDeletion true false false false = true := rfl

-- A blank answer where the manifest's deletion covers the copy this client
-- had is the file gone, and the deletion is planned.
theorem aBlankAnswerForACoveredCopyIsPlanned : defersDeletion true false false true = false := rfl

theorem anUnaskedDeletionIsPlanned (threw hasRevision recordCovered : Bool) :
    defersDeletion false threw hasRevision recordCovered = false := by simp [defersDeletion]

theorem anAnsweredAskIsPlanned (recordCovered : Bool) :
    defersDeletion true false true recordCovered = false := by simp [defersDeletion]

-- But the copy this client had, and deleted, is its own deletion's: the
-- deletion recorded and that copy reaped, though an older tombstone stands.
theorem theCopyThisClientDeletedIsReaped :
    filePlanAction .unlisted (some ⟨some 1, some 1, some 2, some 1⟩) none (some 5) (some 3) true (some 3)
      = { tombstone := some 5, reap := some 3 } := by decide

-- A save made elsewhere, which this client has no record of, outlives it;
theorem aSaveElsewhereOutlivesAQueuedDeletion (kind : QueuedPath) (d written r : Nat) (recorded listed : Option Nat)
    (other : recorded ≠ some r) :
    queuedDeletionStamp kind false d (some (written, r)) recorded listed = d := by
  simp [queuedDeletionStamp, other]

-- a copy held here is never deleted past its write;
theorem aHeldPathIsNeverDatedPast (kind : QueuedPath) (d : Nat) (m : Option (Nat × Nat)) (recorded listed : Option Nat) :
    queuedDeletionStamp kind true d m recorded listed = d := by
  unfold queuedDeletionStamp; split <;> simp

-- Neither is a deletion of any other kind.
theorem otherDeletionsKeepTheirTime (held : Bool) (d : Nat) (m : Option (Nat × Nat)) (recorded listed : Option Nat) :
    queuedDeletionStamp .other held d m recorded listed = d := by
  unfold queuedDeletionStamp; split <;> simp

/-! ### When a merge is recorded

`LampSyncBundlePass.recordsMergedInstall`: a path both sides changed is
downloaded and handed to the library to merge, and its install recorded only
once the merge is in, and, for a file of a tree taken in together, once the
tree is. Recorded before, a merge that failed left the record naming the
server's copy over a copy here that never took it, and the next pass sent
this copy over the other device's edit as a change of its own. -/

def mergedRecord (takenTogether reconciled treeIn : Bool) : Bool :=
  reconciled && (!takenTogether || treeIn)

theorem aFailedMergeRecordsNothing (takenTogether treeIn : Bool) :
    mergedRecord takenTogether false treeIn = false := by
  simp [mergedRecord]

theorem aMergedTreeFileWaitsForItsTree : mergedRecord true true false = false := rfl

-- Unrecorded, the next pass finds both sides changed again and merges again:
theorem anUnrecordedMergeIsMergedAgain (cls : FileClass) (old r : Nat) (s : Option Nat)
    (notMedia : cls ≠ .media) (moved : old ≠ r) :
    filePlanAction cls (some ⟨some 1, some r, none, none⟩) (some ⟨true, some old, s⟩) none (some r)
      = { merge := some r } := by
  have differs : (some old != some r) = true := by simp [moved]
  cases cls
  · exact absurd rfl notMedia
  all_goals simp [filePlanAction, entryIsMember, changeAction, differs]

-- whereas a record naming the server's revision would send this copy over it.
theorem aRecordOfTheirsWouldSendThisCopyOverIt (cls : FileClass) (r : Nat) (s : Option Nat)
    (notMedia : cls ≠ .media) :
    filePlanAction cls (some ⟨some 1, some r, none, none⟩) (some ⟨true, some r, s⟩) none (some r)
      = uploadAction (.ifRevision r) := by
  cases cls
  · exact absurd rfl notMedia
  all_goals simp [filePlanAction, entryIsMember, changeAction]

/-! ### Revisions a pass asks for itself

`LampSyncBundlePass.asksForRevision`: listings reach the listed kinds, and the
caller asks for the manifest's own unlisted members. The pass asks, besides,
for an unlisted, non-media path held here that the manifest does not name,
which may be an upload the server had not shown back, which nothing records;
and for a deletion's file while the deletion is young (`young`), which a reap
that failed leaves, by whichever client: the one that deleted it may keep no
record of the path once the deletion is queued, so any client asks, and
whichever finds the file reaps it. Young, so a file already reaped is not
asked about for ever, and a stale answer is only a retry. Nothing is
forgotten on an answer.
Not where any other spelling of the path is named or held (`otherSpelling`):
on a server that folds case its file would answer, and the plan would adopt
a deleted file or reap a live one. Two deleted spellings leave their file to
the tombstones' pruning: a file left over, nothing brought back.
Never for a kind the client does not sync (`planned`): it would be neither
planned nor reaped there, and asking a folder provider opens the file. -/

inductive ProbeEntry where
  | none | member | deletion
  deriving DecidableEq, Repr

def asksRevision (planned listedKind media inListing : Bool) (entry : ProbeEntry)
    (held otherSpelling young : Bool) : Bool :=
  if !planned || listedKind || media || inListing then false else
  match entry with
  | .none => held && !otherSpelling
  | .member => false
  | .deletion => young && !otherSpelling

theorem anUnconfirmedUploadIsAskedAbout (young : Bool) :
    asksRevision true false false false .none true false young = true := rfl

theorem anotherSpellingIsNeverAskedAbout (entry : ProbeEntry) (held young : Bool) :
    asksRevision true false false false entry held true young = false := by
  cases entry <;> simp [asksRevision]

-- A deletion is asked about only while young: one request a pass, for a
-- bounded time, whatever the server answers.
-- A kind the client does not sync is never asked about, whatever else holds.
theorem aKindNotSyncedIsNeverAskedAbout (listedKind media inListing : Bool) (entry : ProbeEntry)
    (held otherSpelling young : Bool) :
    asksRevision false listedKind media inListing entry held otherSpelling young = false := by
  simp [asksRevision]

theorem anOldDeletionIsNotAskedAbout (held otherSpelling : Bool) :
    asksRevision true false false false .deletion held otherSpelling false = false := by
  simp [asksRevision]

/-! A folder probe, between passes, starts one when the listing holds work it
has not acted on. A path is work where the listing says something other than
the record — a revision moved, a file with no record, a recorded file gone —
or where the client asks for it to be looked at again (a marked file).
What is remembered is the work, as each path with what the listing says of
it: not the whole listing. A recorded file the server no longer holds is
marked, never deleted, so it stays work after every pass; and this client's
own uploads move the listing without being work. Remembering the listing,
those two together started a pass after every burst of writing. -/

-- A path's place in the work: the listing's revision against the record,
-- none for no file or no record.
def probeWorkHolds (listed recorded : Option Nat) (lookAgain : Bool) : Bool :=
  lookAgain || listed != recorded

-- Work acted on that the pass did not settle is tried again once it has
-- waited long enough: neither lost for good nor chased on every probe.
def probeStartsAPass (workEmpty sameAsActedOn actedLongAgo : Bool) : Bool :=
  !workEmpty && (!sameAsActedOn || actedLongAgo)

-- This client's own upload, listed at the revision it recorded, is no work.
theorem anOwnUploadIsNoWork (r : Nat) : probeWorkHolds (some r) (some r) false = false := by
  simp [probeWorkHolds]

-- A recorded file the listing no longer holds is work, whatever else.
theorem aRecordedFileGoneIsWork (r : Nat) (lookAgain : Bool) :
    probeWorkHolds none (some r) lookAgain = true := by
  cases lookAgain <;> simp [probeWorkHolds]

-- Work not yet acted on always starts a pass;
theorem unactedWorkStartsAPass (longAgo : Bool) : probeStartsAPass false false longAgo = true := by
  cases longAgo <;> rfl

-- the work last acted on, unchanged and recent, never does, nor does no work;
theorem actedOnWorkStartsNoPass (workEmpty : Bool) : probeStartsAPass workEmpty true false = false := by
  cases workEmpty <;> rfl

theorem noWorkStartsNoPass (same longAgo : Bool) : probeStartsAPass true same longAgo = false := by
  cases same <;> cases longAgo <;> rfl

-- and work left unsettled is tried again once it has waited.
theorem unsettledWorkIsTriedAgain : probeStartsAPass false true true = true := rfl

-- Unasked, an upload not shown back is sent "if absent" on every pass, and
-- refused, since it is there;
theorem anUnaskedUploadIsSentIfAbsent (s : Option Nat) :
    filePlanAction .unlisted none (some ⟨true, none, s⟩) none none = uploadAction .ifAbsent := by
  simp [filePlanAction]

-- asked, it is adopted and compared, which `fetchedForMerge` settles.
theorem anAskedUploadIsAdoptedAndCompared (r : Nat) (s : Option Nat) :
    filePlanAction .unlisted none (some ⟨true, none, s⟩) none (some r)
      = { merge := some r, adopt := some r } := by
  have differs : ((none : Option Nat) != some r) = true := by simp
  simp [filePlanAction, changeAction, differs]

-- By any client, whether or not it keeps a record of the path.
theorem aFailedReapIsAskedAgain (held : Bool) : asksRevision true false false false .deletion held false true = true := rfl

-- And reaped, once its revision is in hand.
theorem aFailedReapIsReapedOnceAsked (r : Nat) :
    filePlanAction .unlisted (some ⟨some 1, some r, some 2, some r⟩) none none (some r)
      = { reap := some r } := by
  simp [filePlanAction, entryIsMember, deletesRevision]

-- A deletion queued here, already tombstoned at r1 by a pass that stopped
-- before the queue was cleared, while another client wrote the path again as
-- r2 and has not recorded it: r2 is put back, never reaped, and is not recorded
-- as the deletion's revision. Whether the revision came from a listing or the
-- pass's own ask.
theorem aQueuedDeletionPutsBackACopyWrittenSince (cls : FileClass) :
    filePlanAction cls (some ⟨some 1, some 1, some 2, some 1⟩) none (some 2) (some 3)
      = { changeAction cls none (some 3) with adopt := some 3, settled := true } := by
  cases cls <;> decide

-- The copy it deleted is still reaped, and the deletion, carried already, is
-- settled.
theorem aQueuedDeletionReapsTheCopyItDeleted (cls : FileClass) :
    filePlanAction cls (some ⟨some 1, some 1, some 2, some 1⟩) none (some 2) (some 1)
      = { tombstone := some 2, reap := some 1, settled := true } := by
  cases cls <;> decide

/-! ### Deleting a copy here

`LampSyncLocalDeletion.target`: what deleting a path from a device's library
removes, decided alike on both sides — whether a removal here may be recorded
as a deletion, and whether one recorded elsewhere is carried out. The notes
and writing collections are one file each holding every note or writing, so
deleting the file would delete them all; their items are deleted through the
ledger instead. Any other notes or writing module is a module, and so is a
highlight set: one file per set, so deleting a set deletes it everywhere. -/

inductive LocalKind where
  | module | collection | deck | deckAsset | writingMedia | noteMedia | media | workspaceFile | writingReview | writingDocument
  | contextFile | skillFile | workspaceRecord | outside
  deriving DecidableEq, Repr

inductive LocalDeletion where
  | module (id : Nat) | deck | deckAsset | writingMedia | noteMedia | writingReview | writingDocument | contextFile
  | skillFile | workspaceRecord | collection | unsupported
  deriving DecidableEq, Repr

def deleteTarget : LocalKind → Option Nat → LocalDeletion
  | .collection, _ => .collection
  | .module, some id => .module id
  | .module, none => .unsupported
  | .deck, _ => .deck
  | .deckAsset, _ => .deckAsset
  | .writingMedia, _ => .writingMedia
  | .noteMedia, _ => .noteMedia
  | .writingReview, _ => .writingReview
  | .writingDocument, _ => .writingDocument
  | .contextFile, _ => .contextFile
  | .skillFile, _ => .skillFile
  | .workspaceRecord, _ => .workspaceRecord
  | .media, _ | .workspaceFile, _ | .outside, _ => .unsupported

def deleteAllowed : LocalDeletion → Bool
  | .module _ | .deck | .deckAsset | .writingMedia | .noteMedia | .writingReview | .writingDocument
  | .contextFile | .skillFile | .workspaceRecord => true
  | .collection | .unsupported => false

-- What Lamp keeps of its own beside a writing goes from the server alone.
def deletionCarriedOutHere : LocalDeletion → Bool
  | .workspaceRecord => false
  | target => deleteAllowed target

-- An unlisted member supplies the revision to reap even on a device
-- that has no local copy or file record.
theorem aWritingsPicturesAreDeletedEverywhere (id : Option Nat) (w r t : Nat) :
    let allowed := deleteAllowed (deleteTarget .writingMedia id)
    let d := documentDeletionStamp (some w) t
    let plan := filePlanAction .media (some ⟨some w, some r, none, none⟩) none (some d) none allowed
    allowed = true ∧ plan.tombstone = some d ∧ plan.reap = some r := by
  have bound : ¬ max t (w + 1) < w := by omega
  simp [deleteAllowed, deleteTarget, documentDeletionStamp, filePlanAction, entryIsMember,
    removeFile, ManifestEntry.withStamps, ManifestEntry.written, ManifestEntry.deleted,
    laterStamp, stampLE, optKey, bound]

theorem aNotesPicturesAreDeletedEverywhere (id : Option Nat) (w r t : Nat) :
    let allowed := deleteAllowed (deleteTarget .noteMedia id)
    let d := documentDeletionStamp (some w) t
    let plan := filePlanAction .media (some ⟨some w, some r, none, none⟩) none (some d) none allowed
    allowed = true ∧ plan.tombstone = some d ∧ plan.reap = some r :=
  aWritingsPicturesAreDeletedEverywhere id w r t

theorem aNotesModulesPictureIsNotDeletedAsAFile (id : Option Nat) :
    deleteAllowed (deleteTarget .media id) = false := rfl

-- A later save reuses the verse's ledger key even before the row arrives.
theorem aRewrittenVerseStopsTheSweep (now : Nat) (entry : Tombstone) (held isOpen : Bool) :
    writingFilesSwept (tombstoneDeletesSecondsCopy (stampSet now entry) none) held isOpen false = false := by
  have saved : tombstoneDeletesSecondsCopy (stampSet now entry) none = false := by
    rcases entry with ⟨p, d⟩
    cases d with
    | none => cases p <;> rfl
    | some d =>
      cases p with
      | none => exact anExactSaveStillCounts (max now (d + 1)) d (by omega)
      | some p => exact anExactSaveStillCounts (max p (max now (d + 1))) d (by omega)
  simp [writingFilesSwept, saved]

-- Pictures have no independent deletions. A name is enough to date the
-- held bytes past the tombstone, even without an owner deletion here.
theorem aNamedPictureOutlivesItsTombstone (kind : LocalKind)
    (picture : kind = .writingMedia ∨ kind = .noteMedia) (changed : Bool) (last written rev removed : Option Nat)
    (d saved : Nat) (tombstone : entryIsMember ⟨written, rev, some d, removed⟩ = false) :
    let file : HeldFile := ⟨changed, last, some (documentDeletionStamp (some d) saved)⟩
    filePlanAction .media (some ⟨written, rev, some d, removed⟩) (some file) none none
        (deleteAllowed (deleteTarget kind none)) =
      { uploadAction .ifAbsent with supersede := some d } := by
  have after : d < max saved (d + 1) := by omega
  rcases picture with rfl | rfl <;>
    simp [filePlanAction, deleteAllowed, deleteTarget, tombstone, savedAfter, documentDeletionStamp, after]

theorem anUnnamedPictureIsNotFetchedUnderATombstone (kind : LocalKind)
    (picture : kind = .writingMedia ∨ kind = .noteMedia) (written rev removed : Option Nat) (d : Nat)
    (tombstone : entryIsMember ⟨written, rev, some d, removed⟩ = false) :
    filePlanAction .media (some ⟨written, rev, some d, removed⟩) none none none
        (deleteAllowed (deleteTarget kind none)) = {} := by
  rcases picture with rfl | rfl <;>
    simp [filePlanAction, deleteAllowed, deleteTarget, tombstone]

-- A writing's review marks go with the writing, everywhere: a file removed
-- here and not recorded would come back from the server's copy.
theorem aWritingsReviewIsDeletedEverywhere (id : Option Nat) :
    deleteAllowed (deleteTarget .writingReview id) = true := rfl

-- So does one of a writing's documents, its outline or notes: either app
-- may delete one, and a removal not recorded would come back from the
-- other device's copy.
theorem aWritingsDocumentIsDeletedEverywhere (id : Option Nat) :
    deleteAllowed (deleteTarget .writingDocument id) = true := rfl

/-- And so does one of a writing's **sources**.

Its sources are most of what a library publishes — 355 MB against 8.9 MB of
revision history on the one measured — and nothing could remove one from the
server: a workspace file was never deleted as a file, so a reader who removed
an 86 MB PDF still paid for it for ever.

Only safe alongside the rule that an absent source is *not* a deletion
(`decisions/0018`). A workspace runs agents in it, and while the ledger
inferred a deletion from absence, making a source deletable would have let any
tidy-up remove a reader's sources everywhere. -/
theorem areadersSourceIsDeletedEverywhere (id : Option Nat) :
    deleteAllowed (deleteTarget .contextFile id) = true := rfl

/-- And so does a file of one of the reader's own skills.

A skill is a folder of files under `Workspaces/Skills/<name>`, published one
file at a time. Removing one deleted it on this Mac only, and the next pass
fetched it back from the server's copy, so a skill could never be removed.
Each of its files is now recorded as a deletion when the reader removes the
skill, and only then: as with a source, a skill merely missing — deleted in
the Finder, say — is not a deletion (`decisions/0049`). -/
theorem areadersSkillIsDeletedEverywhere (id : Option Nat) :
    deleteAllowed (deleteTarget .skillFile id) = true := rfl

/-- A chat, a saved version, the choice of skills and the list of removed
sources are taken off the server by a deletion and never off a device that
holds one. Each device clears its own folder. -/
theorem aWorkspaceRecordIsDeletedFromTheServerAlone (id : Option Nat) :
    deleteAllowed (deleteTarget .workspaceRecord id) = true ∧
      deletionCarriedOutHere (deleteTarget .workspaceRecord id) = false := ⟨rfl, rfl⟩

theorem aServerOnlyDeletionTakesNothingHere (cls : FileClass) (entry : Option ManifestEntry)
    (held : Option HeldFile) (deletedHere listed deletedRecord : Option Nat) (deletable apart : Bool) :
    (filePlanAction cls entry held deletedHere listed deletable deletedRecord false apart).deleteLocally = false := by
  have keeps := (changeActionNeverDeletes cls held listed).1
  have kept : ∀ d, (refusedTombstoneAction cls held listed d).deleteLocally = false := by
    intro d
    unfold refusedTombstoneAction
    cases held <;> cases listed <;> simp only [] <;> split <;> simp_all [uploadAction]
  unfold filePlanAction
  repeat' split
  all_goals try simp_all [uploadAction]
  all_goals repeat' split
  all_goals first | rfl | exact keeps

theorem aWorkspaceRecordSentAgainSupersedesItsTombstone (h : HeldFile) (written r : Option Nat)
    (d : Nat) (tombstone : entryIsMember ⟨written, r, some d, r⟩ = false) (dated : h.savedAt = some (d + 1)) :
    filePlanAction .unlisted (some ⟨written, r, some d, r⟩) (some h) none none true none false =
      { uploadAction .ifAbsent with supersede := some d } := by
  simp [filePlanAction, tombstone, savedAfter, dated]

/-! A device's record of one path at one server: the revision it installed,
the digest it sent or took, and the revision of an upload no bundle has named
yet. -/
structure FileRecord where
  installed : Option Nat
  digest : Option Nat
  pending : Option Nat
  deriving DecidableEq, Repr

-- Whether the file passed between the two. A digest alone counts: a download
-- can be answered with no revision. An upload no bundle named doesn't.
def recordIsShared : Option FileRecord → Bool
  | none => false
  | some r => r.installed.isSome || (r.digest.isSome && r.pending.isNone)

theorem noRecordIsNotShared : recordIsShared none = false := rfl

theorem aDigestAloneIsShared (digest : Nat) : recordIsShared (some ⟨none, some digest, none⟩) = true := rfl

theorem anUploadNothingNamedIsNotShared (digest pending : Nat) :
    recordIsShared (some ⟨none, some digest, some pending⟩) = false := rfl

-- A later upload under way takes nothing from what was shared before it.
theorem anUploadOverASharedFileLeavesItShared (installed : Nat) (digest pending : Option Nat) :
    recordIsShared (some ⟨some installed, digest, pending⟩) = true := rfl

-- What a bundle read back does to the record of a file it counts at `member`:
-- an upload still pending at that revision is named. Not where the record is
-- another account's at the same address (`speaks` false), whose revisions are
-- of other files.
def confirmNamed (speaks : Bool) (member : Option Nat) (r : FileRecord) : FileRecord :=
  if speaks && r.pending.isSome && r.pending == member then
    { r with installed := r.pending, pending := none } else r

theorem aNamedUploadIsShared (installed digest : Option Nat) (pending : Nat) :
    recordIsShared (some (confirmNamed true (some pending) ⟨installed, digest, some pending⟩)) = true := by
  simp [confirmNamed, recordIsShared]

theorem anotherAccountsManifestNamesNothing (member : Option Nat) (r : FileRecord) :
    confirmNamed false member r = r := rfl

theorem anUploadNotNamedStaysPending (r : FileRecord) (member : Option Nat) (other : r.pending ≠ member) :
    confirmNamed true member r = r := by
  simp [confirmNamed, other]

/-- A server's deletion never takes a file it had no part in, whatever the
file's save time says. -/
theorem aFileApartIsNeverDeletedHere (cls : FileClass) (entry : Option ManifestEntry)
    (held : Option HeldFile) (deletedHere listed deletedRecord : Option Nat) (deletable here : Bool) :
    (filePlanAction cls entry held deletedHere listed deletable deletedRecord here true).deleteLocally = false := by
  cases here with
  | false => exact aServerOnlyDeletionTakesNothingHere cls entry held deletedHere listed deletedRecord deletable true
  | true =>
    have keeps := (changeActionNeverDeletes cls held listed).1
    have kept : ∀ d, (refusedTombstoneAction cls held listed d).deleteLocally = false := by
      intro d
      unfold refusedTombstoneAction
      cases held <;> cases listed <;> simp only [] <;> split <;> simp_all [uploadAction]
    unfold filePlanAction
    repeat' split
    all_goals try simp_all [uploadAction]
    all_goals repeat' split
    all_goals first | rfl | exact keeps

/-- Being apart changes a plan only where the file would have been deleted
here, or the deletion can't say which copy it was of: every other file is
planned as it was. -/
theorem apartChangesOnlyADeletionHere (cls : FileClass) (entry : Option ManifestEntry)
    (held : Option HeldFile) (deletedHere listed deletedRecord : Option Nat) (deletable here : Bool)
    (named : ∀ e, entry = some e → namesACopy e = true)
    (h : (filePlanAction cls entry held deletedHere listed deletable deletedRecord here).deleteLocally = false) :
    filePlanAction cls entry held deletedHere listed deletable deletedRecord here true =
      filePlanAction cls entry held deletedHere listed deletable deletedRecord here := by
  cases here with
  | false => simp [filePlanAction]
  | true =>
    revert h
    unfold filePlanAction
    repeat' split
    all_goals simp_all [uploadAction]

/-- A kept file goes up, recorded after the deletion, over the deleted copy
where the server still lists it. -/
theorem aFileApartGoesUpPastTheDeletion (cls : FileClass) (h : HeldFile) (r d : Nat) (written : Option Nat)
    (tombstone : entryIsMember ⟨written, some r, some d, some r⟩ = false) :
    filePlanAction cls (some ⟨written, some r, some d, some r⟩) (some h) none (some r) true none true true =
        { uploadAction (if cls == .media then .ifAbsent else .ifRevision r) with supersede := some d } ∧
      filePlanAction cls (some ⟨written, some r, some d, some r⟩) (some h) none none true none true true =
        { uploadAction .ifAbsent with supersede := some d } := by
  simp [filePlanAction, tombstone, deletesRevision, namesACopy]

/-- A deletion that names no copy can't tell the deleted one from one written
since, so the file here never goes over what the server has: they are compared,
and what comes of it is recorded after the deletion. -/
theorem aCopyTheDeletionDoesNotNameIsCompared (cls : FileClass) (h : HeldFile) (r d : Nat) (written : Option Nat)
    (kind : cls ≠ .media) (tombstone : entryIsMember ⟨written, none, some d, none⟩ = false) :
    filePlanAction cls (some ⟨written, none, some d, none⟩) (some h) none (some r) true none true true =
      { merge := some r, supersede := some d } := by
  simp [filePlanAction, tombstone, deletesRevision, namesACopy, kind]

/-- And so the path is a member again, whatever the clock that sent it says. -/
theorem aFileApartIsAMemberOnceSent (e : ManifestEntry) (d now : Nat) (deleted : e.deletedAt = some d)
    (rev : Option Nat) : entryIsMember (recordWrite e rev e.revision (max now (d + 1))) = true := by
  simp [recordWrite, entryIsMember, deleted]
  try omega

/-- Every *other* file in a Mac workspace still travels with its tree and is
never deleted as a file. -/
theorem anyOtherWorkspaceFileIsNotDeletedAsAFile (id : Option Nat) :
    deleteAllowed (deleteTarget .workspaceFile id) = false := rfl

/-! ### A writing's review marks

`LampWritingReview.merged(with:)`: what of a writing the assistant changed
and its writer has not yet cleared, kept in its own small file. Two devices
can each clear passages, or one clear while the Mac marks a turn, and the
file merges rather than one copy replacing the other. Modelled per mark id,
as the Swift keeps them:
- a mark keeps its id for as long as it lasts, and carrying it to new words
  raises its version; two copies of a mark merge to the higher version,
- clearing a whole mark retires its id, and a retired id is never shown,
- clearing part of a mark records a clearance, which is taken out of the
  mark wherever it is drawn; carried through edits as a mark is, it too has
  a version, and it is kept until its mark is retired,
- what stood where a mark stands is kept beside the marks, one to a mark, so
  that the writer can have the assistant's change put back; it is made once
  and never changed, and merges by union,
- putting one back retires its mark and records a restoration, which the
  assistant is told of and which therefore outlives the mark,
- a retirement past its lifetime is let go: by a device writing a change,
  and by a device taking in a copy that has already let it go, so long as
  neither copy still holds the mark. A retired id is never shown again
  while its retirement is kept.
A version of 0 is no mark, or no clearance. How a mark is found in the text, and what its
pieces are, is outside the model: which copy's pieces are drawn is decided
by the version, and a tie between two copies of one version by their bytes,
the same on both sides. The words a wording holds are outside it too; that
it is held, and whose mark it belongs to, is what a merge decides. -/

structure Review where
  version : Nat → Nat
  retired : Nat → Bool
  cleared : Nat → Nat
  /-- Whether what stood where this mark stands is held, to put back. -/
  wording : Nat → Bool
  /-- Whether this mark was put back, which the assistant is to be told. -/
  restored : Nat → Bool

def mergeReview (a b : Review) : Review :=
  { version := fun i => max (a.version i) (b.version i),
    retired := fun i => a.retired i || b.retired i,
    cleared := fun c => max (a.cleared c) (b.cleared c),
    wording := fun i => a.wording i || b.wording i,
    restored := fun i => a.restored i || b.restored i }

/-- A write's prune (`LampWritingReviewStore.update`): the retirements past
their lifetime let go. Which those are is `old`, the age being outside the
model as `pruneTombstone`'s clock is. Restorations are pruned too, and held
by Swift tests: whether one is held changes nothing the merge shows. -/
def leadReview (old : Nat → Bool) (a : Review) : Review :=
  { a with retired := fun i => a.retired i && !old i }

/-- Taking a copy in (`merged(with:lettingGoOfRetiredBefore:)`): the merge,
less a retirement past its lifetime that the incoming copy has let go of,
where neither copy holds the mark.

The merge alone is a union, so a copy pruned on one device was handed back
by every other, and pruned and sent again, each pass. Following moves this
copy only toward the one it was sent, so the two settle. A retirement the
incoming copy still holds is kept, and so is one whose mark that copy still
shows: a clear made long ago and never sent is what takes the mark away
there.

What is kept holds no mark that is retired, as the record a store saves
holds none: the merge drops a retired mark's copies. So a retirement let go
later, by a write, cannot show again a mark that this taking-in hid. -/
def followReview (old : Nat → Bool) (a b : Review) : Review :=
  let m := mergeReview a b
  let retired := fun i => m.retired i && !(old i && !b.retired i && m.version i == 0)
  { m with retired := retired, version := fun i => if retired i then 0 else m.version i }

/-- Which writing, and which of its documents, a record's marks are in.
A document of 0 is the writing's own prose, whose record is the only kind
there was before marks reached the documents beside it.

The merge below compares nothing about identity: two records of different
documents would merge, and each document's marks are anchored in its own
words, so the marks of one would be taken for the other's. What keeps
them apart is not the merge but the taking in — a record is merged only
into the record of the place it arrived. -/
structure ReviewTarget where
  writing : Nat
  document : Nat
  deriving DecidableEq

/-- Taking in a copy a pass downloaded: merged and followed where it is a
record of this very document, and refused where it is not. -/
def takeInReview (here there : ReviewTarget) (old : Nat → Bool) (a b : Review) : Option Review :=
  if here = there then some (followReview old a b) else none

/-- A record of another document, or of another writing, is refused. The
file's name says where it belongs and the record says so itself; where
those disagree, one of them is wrong and neither can say which. -/
theorem arecordOfAnotherPlaceIsNeverMerged
    (here there : ReviewTarget) (old : Nat → Bool) (a b : Review) (h : here ≠ there) :
    takeInReview here there old a b = none := by
  simp [takeInReview, h]

/-- And a record of this place is followed: the document a record is for
changes nothing about how two copies of it are brought together. -/
theorem arecordOfThisPlaceMergesAsBefore (here : ReviewTarget) (old : Nat → Bool) (a b : Review) :
    takeInReview here here old a b = some (followReview old a b) := by
  simp [takeInReview]

/-- Where nothing is past its lifetime, following retires exactly what the
merge retires. -/
theorem withNothingOldFollowingRetiresAsTheMergeDoes (a b : Review) (i : Nat) :
    (followReview (fun _ => false) a b).retired i = (mergeReview a b).retired i := by
  simp [followReview]

/-- A mark taken away on taking a copy in stays away when its retirement is
let go later by a write. -/
theorem aMarkTakenAwayStaysAwayWhenItsRetirementGoes (old later : Nat → Bool) (a b : Review) (i : Nat)
    (h : (followReview old a b).retired i = true) :
    (leadReview later (followReview old a b)).version i = 0 := by
  simp [leadReview, followReview] at *
  simp [h]

/-- Following changes a retirement only where the result is then what the
incoming copy holds: it can only move this copy toward the bytes it was
sent, so a pass that follows finds nothing new to send. -/
theorem followingOnlyMovesTowardTheIncomingCopy (old : Nat → Bool) (a b : Review) (i : Nat)
    (h : (followReview old a b).retired i ≠ (mergeReview a b).retired i) :
    (followReview old a b).retired i = b.retired i := by
  simp [followReview, mergeReview] at *
  grind

/-- A retirement is kept while the incoming copy still shows its mark: an
old clear never sent still takes the mark away there. -/
theorem aRetirementIsKeptWhileTheIncomingCopyHoldsItsMark (old : Nat → Bool) (a b : Review) (i : Nat)
    (h : 0 < b.version i) :
    (followReview old a b).retired i = (mergeReview a b).retired i := by
  simp [followReview, mergeReview]
  grind

/-- A retirement inside its lifetime is never let go, whatever the other
copy holds. -/
theorem aYoungRetirementIsNeverLetGo (old : Nat → Bool) (a b : Review) (i : Nat) (h : old i = false) :
    (followReview old a b).retired i = (mergeReview a b).retired i := by
  simp [followReview, h]

/-- A copy whose retired marks it no longer holds, as every copy a store
writes is. -/
def Review.clean (r : Review) : Prop := ∀ i, r.retired i = true → r.version i = 0

/-- A device that has not pruned, taking in the copy a device that has
pruned sent, settles on it. -/
theorem anUnprunedCopyFollowsAPrunedOne (old : Nat → Bool) (u : Review) (hu : u.clean) (i : Nat) :
    (followReview old u (leadReview old u)).retired i = (leadReview old u).retired i := by
  have := hu i
  simp [followReview, leadReview, mergeReview]
  cases hr : u.retired i <;> cases ho : old i <;> simp_all

/-- And the device that pruned, handed back an unpruned copy by a build that
does not prune, takes the entries back and then has nothing to send. -/
theorem aPrunedCopyTakesBackWhatAnOlderBuildHolds (old : Nat → Bool) (u : Review) (i : Nat) :
    (followReview old (leadReview old u) u).retired i = u.retired i := by
  simp [followReview, leadReview, mergeReview]
  cases hr : u.retired i <;> cases ho : old i <;> simp


/-- What a pass does with a document's review record.

A record belongs to its document and goes when the document goes.
Knowing when that has happened is the difficulty: a device that has no
document may never have had one, may have deleted it, or may simply not
have fetched it yet, and the library naming no document means both
"deleted" and "not published yet". Absence is never taken for deletion.

Three ways of getting this wrong each cost a live document every mark on
it: a deletion dated now beat another device's later save; a deletion
dated from the document's own deletion still beat a record older than
both, since the two files are dated apart; and sweeping a record whose
document was merely absent swept the records of documents whose upload
had failed while their record's upload had not. -/
inductive ReviewFate where
  | deleted (at_ : Nat)
  | cancelled
  | none
  deriving DecidableEq

/-- `documentWritten` dates the library's last write of the document,
because a later save can keep the document even if its marks never
changed. `asked` dates the queued deletion of the marks. `deletedHere`
dates this device's deletion of the document and `deletedRevisionStands`
says whether the library still holds the revision it deleted.
A queued request concerns the old document's marks when the name
was made again and no marks remain here. -/
structure ReviewPlace where
  held : Bool
  madeAgain : Bool
  marksHeld : Bool
  deletedHere : Option Nat
  deletedRevisionStands : Bool
  documentNamed : Bool
  documentIsMember : Bool
  /-- Compare the manifest with this device's pending or installed
  revision because the two devices' clocks can disagree. Only a missing
  agreement leaves the date to decide. -/
  documentRevisionChanged : Option Bool
  /-- When the library last saw **the document**, never the record.
  Whether a deletion still stands is a question about the document:
  another device saving it since overtakes the deletion, and the record
  may not have been touched for months. Named for the record, this
  model said the same wrong thing as the code and its table agreed. -/
  documentWritten : Option Nat
  asked : Option Nat

def reviewFate (p : ReviewPlace) (now : Nat) : ReviewFate :=
  if p.held then
    match p.asked with
    | none => .none
    | some a =>
      let changed := p.documentRevisionChanged.getD (p.documentWritten.any (· > a))
      let keepsName := p.documentNamed && p.documentIsMember && changed
      if p.madeAgain && !p.marksHeld && !keepsName then .deleted a else .cancelled
  else match p.deletedHere with
    | some at_ =>
      let stands :=
        if p.documentNamed && p.documentIsMember then
          p.deletedRevisionStands || (match p.documentWritten with | some w => w ≤ at_ | none => true)
        else true
      if stands then .deleted (max (p.asked.getD at_) at_)
      else (if p.asked.isSome then .cancelled else .none)
    | none =>
      if !p.documentNamed then
        (match p.asked with | some a => .deleted a | none => .none)
      else if p.documentIsMember then
        (if p.asked.isSome then .cancelled else .none)
      else .deleted (max (p.asked.getD now) now)

/-- Even an interrupted move can leave a queued deletion alongside
the document and its marks. Those marks still belong to it. -/
theorem adocumentThatIsHereNeverLosesItsMarks (p : ReviewPlace) (now : Nat)
    (held : p.held = true) (own : p.madeAgain = false ∨ p.marksHeld = true) :
    reviewFate p now = .cancelled ∨ reviewFate p now = .none := by
  rcases own with h | h <;> cases ha : p.asked <;> simp [reviewFate, held, h, ha]

theorem aNewDocumentDoesNotReclaimDeletedMarks (p : ReviewPlace) (now a : Nat)
    (held : p.held = true) (made : p.madeAgain = true) (gone : p.marksHeld = false)
    (asked : p.asked = some a)
    (same : p.documentRevisionChanged = some false ∨
      (p.documentRevisionChanged = none ∧ p.documentWritten.any (· > a) = false)) :
    reviewFate p now = .deleted a := by
  rcases same with h | ⟨h, date⟩ <;> simp_all [reviewFate]

theorem aLaterDocumentWriteKeepsItsMarks (p : ReviewPlace) (now a : Nat)
    (held : p.held = true) (asked : p.asked = some a)
    (named : p.documentNamed = true) (member : p.documentIsMember = true)
    (changed : p.documentRevisionChanged = some true ∨
      (p.documentRevisionChanged = none ∧ p.documentWritten.any (· > a) = true)) :
    reviewFate p now = .cancelled := by
  rcases changed with h | ⟨h, date⟩ <;> simp_all [reviewFate]

/-- A document the library holds never loses its marks either, whatever
deletion of them was asked for before: another device making it again
after a deletion this one acknowledged brings its marks with it, and
the tombstone would delete them as the same pass fetches the document. -/
theorem adocumentTheLibraryHoldsTakesBackTheDeletionOfItsMarks
    (p : ReviewPlace) (now : Nat)
    (held : p.held = false) (mine : p.deletedHere = Option.none)
    (named : p.documentNamed = true) (member : p.documentIsMember = true) :
    reviewFate p now = .cancelled ∨ reviewFate p now = .none := by
  simp [reviewFate, held, mine, named, member]
  by_cases hasked : p.asked = Option.none
  · exact Or.inr hasked
  · exact Or.inl hasked

/-- A record is never deleted merely because nothing names its document:
that is also what "not published yet" looks like. Only a deletion
already asked for goes up, and something asked for it. -/
theorem absenceAloneNeverDeletesARecord (p : ReviewPlace) (now : Nat)
    (held : p.held = false) (mine : p.deletedHere = Option.none)
    (named : p.documentNamed = false) (asked : p.asked = Option.none) :
    reviewFate p now = .none := by
  simp [reviewFate, held, mine, named, asked]

/-! ## Where review markers may be put

Marks cross to a surface as markers written into a copy of the writing's
Markdown. A marker is a letter to a Markdown parser, so where it falls
decides whether the copy still reads as the writing: inside a link's
address it is part of the address, between the stars of a run it stops
the run being one.

`LampWritingReviewMarkdown` moves each marker to the nearest place that
leaves the parse alone. What must hold of every such move, whatever the
rule that made it, is modelled here: the writing itself is untouched,
and no passage loses the thing the writer reaches for. The rules
themselves are not modelled — they are about a Markdown parser neither
app owns, and a model of them would be the same guess written twice. -/

/-- What a save proves of one passage of a restore: it stands in the
text that was saved, it stands in the writer's text, or it is in
neither. -/
inductive Standing where
  | stands
  | unknown
  | gone
  deriving DecidableEq, Repr

/-- What becomes of a passage once a save has been proved against it.
`dormant` is still owed: out of the queue, taken up by a later save. -/
inductive Settled where
  | recorded
  | waiting
  | dormant
  deriving DecidableEq, Repr

/-- `LampWritingReview.RestorePlan.settlement`, for one passage. -/
def settlement (saved current : Standing) : Settled :=
  if saved = .stands then .recorded
  else if saved = .unknown ∨ current ≠ .gone then .waiting
  else .dormant

/-- No passage is ever dropped.

The fault this answers: a passage in neither text was treated as undone
and let go. But Redo puts the restored wording back without the surface
asking anything — it only reports that its marks are stale — so a
passage let go is owed by nobody, and the save that then holds it
records nothing: no restoration reaches the assistant, and the words it
put back that nobody has read carry no mark.

Every passage therefore lands in exactly one of the three, and none of
the three is "forgotten". Found by the iOS session. -/
theorem nopassageOfARestoreIsEverDropped (saved current : Standing) :
    settlement saved current = .recorded
      ∨ settlement saved current = .waiting
      ∨ settlement saved current = .dormant := by
  unfold settlement
  split
  · exact Or.inl rfl
  · split
    · exact Or.inr (Or.inl rfl)
    · exact Or.inr (Or.inr rfl)

/-- A passage still standing in the writer's text always waits, so a
save that cannot answer for it never finishes its obligation. -/
theorem apassageTheWriterStillHoldsWaits (saved : Standing) (h : saved ≠ .stands) :
    settlement saved .stands = .waiting := by
  unfold settlement
  simp [h]

/-- Only a passage gone from both texts is dormant: the writer undid it,
and nothing of this save speaks for it. -/
theorem onlyApassageGoneFromBothIsDormant (saved current : Standing)
    (h : settlement saved current = .dormant) :
    saved = .gone ∧ current = .gone := by
  unfold settlement at h
  split at h
  · exact absurd h (by decide)
  · split at h
    · exact absurd h (by decide)
    · rename_i hs hw
      refine ⟨?_, ?_⟩
      · cases saved <;> simp_all
      · cases current <;> simp_all


/-- A piece of a marked copy: a character of the writing, or a marker.
A start opens a passage, an end closes one, a point is a passage with
no words left to show. -/
inductive Marked where
  | letter (c : Nat)
  | start
  | «end»
  | point
  deriving DecidableEq

/-- The writing itself, with the markers taken out. What a surface draws
once it has found the marks, and what it must still equal. -/
def writing : List Marked → List Marked
  | [] => []
  | .letter c :: rest => .letter c :: writing rest
  | _ :: rest => writing rest

/-- How many passages the writer can reach: one for each start, and one
for each point. -/
def reachable : List Marked → Nat
  | [] => 0
  | .start :: rest => reachable rest + 1
  | .point :: rest => reachable rest + 1
  | _ :: rest => reachable rest

/-- Moving a marker: the same pieces, reordered, with the writing's own
letters in the order they were. Every rule in the Swift is one of these,
whatever it matched on. -/
inductive Moves : List Marked → List Marked → Prop where
  | refl : Moves xs xs
  | step (before after : List Marked) (m : Marked) (hm : writing [m] = [])
      (rest : List Marked) :
      Moves (before ++ m :: after ++ rest) (before ++ after ++ m :: rest)
  | trans : Moves xs ys → Moves ys zs → Moves xs zs

theorem writing_append (xs ys : List Marked) :
    writing (xs ++ ys) = writing xs ++ writing ys := by
  induction xs with
  | nil => simp [writing]
  | cons x xs ih => cases x <;> simp [writing, ih]

/-- A marker moved leaves the writing exactly as it was. This is the
whole contract with a surface: it may draw the marks where the markers
fell, and what it has drawn them on is still the writing. -/
theorem movingAMarkerLeavesTheWritingAlone (xs ys : List Marked) (h : Moves xs ys) :
    writing xs = writing ys := by
  induction h with
  | refl => rfl
  | step before after m hm rest =>
      have marker : ∀ xs : List Marked, writing (m :: xs) = writing xs := by
        intro xs
        cases m with
        | letter c => simp [writing] at hm
        | start => simp [writing]
        | «end» => simp [writing]
        | point => simp [writing]
      simp [writing_append, marker]
  | trans _ _ ih₁ ih₂ => exact ih₁.trans ih₂

/-- And no passage loses what the writer reaches for: a marker moved is
still a marker, so the count of passages is what it was. A rule that
dropped one would leave a change with nothing to tap. -/
theorem movingAMarkerLosesNoPassage (xs ys : List Marked) (h : Moves xs ys) :
    reachable xs = reachable ys := by
  have append : ∀ as bs : List Marked, reachable (as ++ bs) = reachable as + reachable bs := by
    intro as bs
    induction as with
    | nil => simp [reachable]
    | cons a as ih => cases a <;> simp [reachable, ih] <;> omega
  induction h with
  | refl => rfl
  | step before after m hm rest =>
      cases m <;> simp [append, reachable] <;> omega
  | trans _ _ ih₁ ih₂ => exact ih₁.trans ih₂

def Review.shows (r : Review) (i : Nat) : Bool := Decidable.decide (0 < r.version i) && !r.retired i

/-- Whether the writer can be offered the assistant's wording back: only
while the mark still stands, and only where what stood there is held. -/
def Review.offers (r : Review) (i : Nat) : Bool := r.shows i && r.wording i

/-- Following shows exactly what the merge shows: it lets go only of
retirements whose mark neither copy holds, so nothing comes back on the
device that follows. -/
theorem followingShowsWhatTheMergeShows (old : Nat → Bool) (a b : Review) (i : Nat) :
    (followReview old a b).shows i = (mergeReview a b).shows i := by
  simp [Review.shows, followReview, mergeReview]
  grind

/-- The cost accepted with the lifetime: a device away for longer still
holds the mark, and once the others have let its retirement go, merging
with it shows the mark again. -/
theorem retirementLifetimeCost :
    let retiredLongAgo : Review :=
      { version := fun _ => 0, retired := fun i => i == 1, cleared := fun _ => 0,
        wording := fun _ => false, restored := fun _ => false }
    let away : Review :=
      { version := fun i => if i == 1 then 1 else 0, retired := fun _ => false, cleared := fun _ => 0,
        wording := fun _ => false, restored := fun _ => false }
    (mergeReview (leadReview (fun _ => true) retiredLongAgo) away).shows 1 = true := by
  decide

-- A clear on any device holds, whatever the other copy still shows.
theorem aRetiredMarkNeverReturns (a b : Review) (i : Nat) (h : a.retired i = true ∨ b.retired i = true) :
    (mergeReview a b).shows i = false := by
  simp [Review.shows, mergeReview]
  grind

-- A mark neither side cleared is kept, at the later of its two versions: a
-- turn that only moved a mark's context cannot undo a clear of it, because
-- the mark kept its id.
theorem theLatestOfAMarkNeitherRetiredSurvives (a b : Review) (i : Nat)
    (h : a.shows i = true) (hb : b.retired i = false) :
    (mergeReview a b).shows i = true ∧ (mergeReview a b).version i = max (a.version i) (b.version i) := by
  simp [Review.shows, mergeReview] at *
  grind

-- And part of a mark cleared on one device stays cleared, so two devices
-- clearing different parts leave only what neither cleared.
theorem aClearanceIsNeverLost (a b : Review) (c : Nat) :
    a.cleared c ≤ (mergeReview a b).cleared c :=
  Nat.le_max_left _ _

-- A wording is never lost to a copy that does not have it. This is why what
-- stood where a mark stands is kept beside the marks and merged by union,
-- rather than as a field of the mark: a mark's own fields are settled by
-- taking the greater encoding at an equal version, and with sorted keys the
-- copy carrying one more key is always the smaller of the two — so a device
-- running a core that knew nothing of wordings would strip it and win every
-- tie, both ways round.
theorem aWordingIsNeverLostToACopyThatHasNone (a b : Review) (i : Nat)
    (h : a.wording i = true) : (mergeReview a b).wording i = true := by
  simp [mergeReview, h]

-- And it is offered only while its mark stands, so a passage cleared on any
-- device is never offered back on another.
theorem aMarkThatIsNotShownIsNeverOfferedBack (a b : Review) (i : Nat)
    (h : a.retired i = true ∨ b.retired i = true) :
    (mergeReview a b).offers i = false := by
  simp [Review.offers, aRetiredMarkNeverReturns a b i h]

-- Putting a wording back retires the mark, so what the assistant has to be
-- told of must outlive it: a restoration is kept though its mark is gone.
theorem aRestorationOutlivesTheMarkItRetired (a b : Review) (i : Nat)
    (h : a.restored i = true) (hr : a.retired i = true) :
    (mergeReview a b).restored i = true ∧ (mergeReview a b).shows i = false := by
  refine ⟨by simp [mergeReview, h], aRetiredMarkNeverReturns a b i (Or.inl hr)⟩

-- The same whichever side merges, in whatever grouping, and merging a copy
-- with itself changes nothing, so devices agree however their passes
-- interleave.
theorem mergeReview_comm (a b : Review) : mergeReview a b = mergeReview b a := by
  simp only [mergeReview, Review.mk.injEq]
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> funext i
  · exact Nat.max_comm _ _
  · exact Bool.or_comm _ _
  · exact Nat.max_comm _ _
  · exact Bool.or_comm _ _
  · exact Bool.or_comm _ _

theorem mergeReview_assoc (a b c : Review) :
    mergeReview (mergeReview a b) c = mergeReview a (mergeReview b c) := by
  simp only [mergeReview, Review.mk.injEq]
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> funext i
  · exact Nat.max_assoc _ _ _
  · exact Bool.or_assoc _ _ _
  · exact Nat.max_assoc _ _ _
  · exact Bool.or_assoc _ _ _
  · exact Bool.or_assoc _ _ _

theorem mergeReview_idem (a : Review) : mergeReview a a = a := by
  cases a
  simp only [mergeReview, Review.mk.injEq]
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> funext i <;> simp

/-! ### A writing's documents

`LampWritingDocumentMerge.decide`: what a device does with a document a pass
downloaded, given the copy it holds and the bytes it last agreed with the
server on, sent or taken (none for never). A document is whole text, merged
as a file. No clocks are compared, a downloaded file's date being when it
arrived; nor is the plan's word that both sides changed taken, since a save
can land between the plan and the install. The server's copy keeps the
document's name, since other devices may already hold it, and edits held
here that the server has not seen are kept beside it under a name of their
own. Bodies are numbers here; a copy's name is outside the model and held
by a test (`keptCopyName`). -/

inductive DocumentDecision where
  | keep | take | takeKeepingHeld
  deriving DecidableEq, Repr

def documentMerge (held : Option Nat) (incoming : Nat) (agreed : Option Nat) : DocumentDecision :=
  match held with
  | none => .take
  | some h => if h == incoming then .keep else if agreed == some h then .take else .takeKeepingHeld

-- What the device holds after: the document under its name, and a kept copy.
def documentAfter (held : Option Nat) (incoming : Nat) (agreed : Option Nat) : Option Nat × Option Nat :=
  match documentMerge held incoming agreed with
  | .keep => (held, none)
  | .take => (some incoming, none)
  | .takeKeepingHeld => (some incoming, held)

-- The same body either side changes nothing and makes no copy.
theorem anIdenticalBodyMakesNoCopy (b : Nat) (agreed : Option Nat) :
    documentAfter (some b) b agreed = (some b, none) := by
  simp [documentAfter, documentMerge]

-- Held as last agreed, only the server moved: its copy is taken, nothing kept.
theorem onlyTheServerMovedTakesItsCopy (h incoming : Nat) :
    documentAfter (some h) incoming (some h) = (some incoming, none) := by
  by_cases e : h = incoming
  · subst e; simp [documentAfter, documentMerge]
  · simp [documentAfter, documentMerge, e]

-- An edit held here that the server has not seen is never lost, however the
-- pass found it: both bodies survive, the server's under the name.
theorem anEditHeldHereIsNeverLost (h incoming : Nat) (agreed : Option Nat)
    (edited : agreed ≠ some h) (differs : h ≠ incoming) :
    documentAfter (some h) incoming agreed = (some incoming, some h) := by
  simp [documentAfter, documentMerge, differs, edited]

-- Whatever is decided, the document ends holding the server's body.
theorem theServersCopyKeepsTheName (held : Option Nat) (incoming : Nat) (agreed : Option Nat) :
    (documentAfter held incoming agreed).1 = some incoming := by
  cases held with
  | none => simp [documentAfter, documentMerge]
  | some h =>
    by_cases e : h = incoming
    · subst e; simp [documentAfter, documentMerge]
    · by_cases a : agreed = some h <;> simp [documentAfter, documentMerge, e, a]

-- A deletion made on another device, carried out here: the copy held is
-- kept, under a copy's name, where this device edited it since it last
-- agreed with the server. The plan asks for the removal whenever the copy
-- was not saved after the deletion (`filePlanAction`), and a slow clock can
-- date a later edit before it; this is what keeps such an edit. Returns the
-- body kept.
def documentDeletionKeeps (held agreed : Option Nat) : Option Nat :=
  match held with
  | none => none
  | some h => if agreed == some h then none else some h

-- A deletion never takes an edit the deleting device did not see.
theorem aDeletionNeverLosesAnEditMadeHere (h : Nat) (agreed : Option Nat) (edited : agreed ≠ some h) :
    documentDeletionKeeps (some h) agreed = some h := by
  simp [documentDeletionKeeps, edited]

theorem aDocumentMadeAgainIsNeverTakenForTheCopyThatWent (h incoming : Nat)
    (agreed : Option Nat) (differs : h ≠ incoming) :
    documentAfter (some h) incoming (documentAgreement agreed true) = (some incoming, some h) :=
  anEditHeldHereIsNeverLost h incoming _ (by simp [documentAgreement]) differs

theorem aDocumentMadeAgainIsKeptOnDeletion (h : Nat) (agreed : Option Nat) :
    documentDeletionKeeps (some h) (documentAgreement agreed true) = some h :=
  aDeletionNeverLosesAnEditMadeHere h _ (by simp [documentAgreement])

-- And a copy unedited since it last agreed is simply deleted.
theorem anUneditedDocumentIsDeleted (h : Nat) : documentDeletionKeeps (some h) (some h) = none := by
  simp [documentDeletionKeeps]

-- The editor compares decoded text identities. A failed observation cannot
-- authorize even an intentional restoration. A save reports its preimage.
inductive OpenedFile where
  | unreadable | missing | text (body : Nat)
  deriving DecidableEq, Repr

inductive SaveExpectation where
  | text (body : Nat) | absent | force
  deriving DecidableEq, Repr

inductive OpenedSave where
  | failed | alreadyCurrent | removed | changed (body : Nat) | saved (previous : Option Nat)
  deriving DecidableEq, Repr

def openedDocumentSave (held : OpenedFile) (expected : SaveExpectation) (submitted : Nat) : OpenedSave :=
  match held with
  | .unreadable => .failed
  | .missing => if expected = .absent ∨ expected = .force then .saved none else .removed
  | .text body =>
    if body = submitted then .alreadyCurrent
    else if expected = .text body ∨ expected = .force then .saved (some body) else .changed body

theorem unreadableNeverSaves (e : SaveExpectation) (s : Nat) :
    openedDocumentSave .unreadable e s = .failed := rfl

theorem identicalTextNeverRewrites (b : Nat) (e : SaveExpectation) :
    openedDocumentSave (.text b) e b = .alreadyCurrent := by
  simp [openedDocumentSave]

theorem onlyForceBypassesExpectation (held : OpenedFile) (e : SaveExpectation) (s : Nat) (p : Option Nat)
    (saved : openedDocumentSave held e s = .saved p) :
    e = .force ∨ (held = .missing ∧ e = .absent) ∨ (∃ b, held = .text b ∧ e = .text b) := by
  cases held <;> simp [openedDocumentSave] at saved ⊢ <;> grind

theorem mismatchedTextNeverWrites (held : OpenedFile) (b s : Nat) (p : Option Nat)
    (different : held ≠ .text b) : openedDocumentSave held (.text b) s ≠ .saved p := by
  intro saved
  have := onlyForceBypassesExpectation held (.text b) s p saved
  simp [different] at this

theorem expectingAbsenceProtectsExistingText (b s : Nat) (different : b ≠ s) :
    openedDocumentSave (.text b) .absent s = .changed b := by
  simp [openedDocumentSave, different]

-- A removal here is recorded as a deletion only where the library would carry
-- one out, or where the deletion is only ever of the server's copy: the same
-- rule on both sides, so no client records a tombstone another refuses.
def mayRecordRemoval (kind : LocalKind) (id : Option Nat) : Bool :=
  deleteAllowed (deleteTarget kind id)

theorem everyRecordedRemovalIsCarriedOut (kind : LocalKind) (id : Option Nat)
    (recorded : mayRecordRemoval kind id = true) :
    deletionCarriedOutHere (deleteTarget kind id) = true ∨ kind = .workspaceRecord := by
  cases kind <;> cases id <;>
    simp_all [mayRecordRemoval, deleteTarget, deleteAllowed, deletionCarriedOutHere]

theorem aCollectionIsNeverDeletedWhole (id : Option Nat) :
    deleteAllowed (deleteTarget .collection id) = false := rfl

theorem aModuleRemovalNamesItsPathsID (id : Nat) :
    deleteTarget .module (some id) = .module id := rfl

/-! ### Whose file a deck's name is

`LampPresentationDeckFileChange.action`: what a change may do to the one file
a deck's name gives. The name is made from the ID with characters replaced
and the rest cut off, so two IDs can share one, and only the ID inside says
which deck a file holds. A path deleted elsewhere names no deck, so the
ledger has to. -/

inductive DeckFileHeld where
  -- `unstated` is a file that states no ID.
  | nothing | own | another | unstated
  deriving DecidableEq, Repr

inductive DeckFileChange where
  | save | install (ownName : Bool) | delete | pathDeletion (ledgerNames : Bool)
  deriving DecidableEq, Repr

inductive DeckFileAction where
  -- `setAside` keeps what is there under another name, then places.
  | nothing | place | replace | remove | refuse | setAside
  deriving DecidableEq, Repr

def deckFileAction : DeckFileChange → DeckFileHeld → DeckFileAction
  | .install false, _ => .refuse
  | _, .another => .refuse
  | .save, .nothing | .install true, .nothing => .place
  | .delete, .nothing | .pathDeletion _, .nothing => .nothing
  | .save, .unstated => .replace
  | .install true, .unstated => .setAside
  | _, .unstated => .refuse
  | .save, .own | .install true, .own => .replace
  | .delete, .own | .pathDeletion true, .own => .remove
  | .pathDeletion false, .own => .refuse

theorem anotherDecksFileIsNeverTouched (change : DeckFileChange) :
    deckFileAction change .another = .refuse := by
  rcases change with _ | (_ | _) | _ | _ <;> rfl

theorem aPathsDeletionNeverTakesADeckTheLedgerLacks (ledger : List Nat) (id : Nat) (held : DeckFileHeld)
    (lacks : id ∉ ledger) :
    deckFileAction (.pathDeletion (ledger.contains id)) held ≠ .remove := by
  have named : ledger.contains id = false := by simpa using lacks
  rw [named]
  cases held <;> simp [deckFileAction]

-- Only a save, which has the deck in hand, goes over a file nobody can read.
theorem onlyASaveReplacesAFileThatStatesNoID (change : DeckFileChange)
    (replaced : deckFileAction change .unstated = .replace) : change = .save := by
  rcases change with _ | (_ | _) | _ | _ <;> simp_all [deckFileAction]

-- A damaged deck heals from the server, and what was there is kept. No
-- deletion takes it, since nothing says whose it was.
theorem aDownloadKeepsAFileThatStatesNoID :
    deckFileAction (.install true) .unstated = .setAside := rfl

theorem noDeletionTakesAFileThatStatesNoID (ledgerNames : Bool) :
    deckFileAction .delete .unstated = .refuse
      ∧ deckFileAction (.pathDeletion ledgerNames) .unstated = .refuse := by
  cases ledgerNames <;> exact ⟨rfl, rfl⟩

/-! ### A deck both sides changed

`LampPresentationDeckConflict`: the later save wins, and the version that
loses is kept beside the deck here. Slides can't be merged, so one of the two
has to give way, and a clock can be wrong about which. `sayTheSame` is of what
the files say, however each is written. -/

inductive DeckConflict where
  -- `none` takes the server's copy, which says what the one here does.
  | none | sendsOurs | takesTheirs
  deriving DecidableEq, Repr

def deckConflict (sayTheSame savedLaterHere : Bool) : DeckConflict :=
  if sayTheSame then .none else if savedLaterHere then .sendsOurs else .takesTheirs

-- What each side holds, a version by what it says, and those kept here.
structure DeckSides where
  here : Nat
  server : Nat
  kept : List Nat
  deriving DecidableEq, Repr

def keepVersion (version : Nat) (kept : List Nat) : List Nat :=
  if version ∈ kept then kept else version :: kept

def settleDeck (s : DeckSides) (savedLaterHere : Bool) : DeckSides :=
  match deckConflict (s.here == s.server) savedLaterHere with
  | .none => ⟨s.server, s.server, s.kept⟩
  | .sendsOurs => ⟨s.here, s.here, keepVersion s.server s.kept⟩
  | .takesTheirs => ⟨s.server, s.server, keepVersion s.here s.kept⟩

theorem aVersionIsKept (version : Nat) (kept : List Nat) : version ∈ keepVersion version kept := by
  unfold keepVersion; split <;> simp_all

theorem noKeptVersionGoes (v version : Nat) (kept : List Nat) (h : v ∈ kept) : v ∈ keepVersion version kept := by
  unfold keepVersion; split <;> simp_all

-- Whatever the clocks say, both versions are still here, and any kept before.
theorem aDeckConflictDropsNoVersion (s : DeckSides) (savedLaterHere : Bool) :
    ∀ v, v = s.here ∨ v = s.server ∨ v ∈ s.kept →
      v = (settleDeck s savedLaterHere).here ∨ v ∈ (settleDeck s savedLaterHere).kept := by
  intro v holds
  by_cases same : s.here = s.server <;> cases savedLaterHere <;>
    rcases holds with rfl | rfl | held <;>
    simp_all [settleDeck, deckConflict, aVersionIsKept, noKeptVersionGoes]

-- Both sides then hold one version, so no pass has anything to send or keep.
theorem aSettledDeckStaysSettled (s : DeckSides) (first second : Bool) :
    (settleDeck s first).here = (settleDeck s first).server
      ∧ settleDeck (settleDeck s first) second = settleDeck s first := by
  by_cases same : s.here = s.server <;> cases first <;> simp [settleDeck, deckConflict, same]

-- A conflict keeps one version at most, and none twice.
theorem aConflictKeepsOneVersionOnce (s : DeckSides) (savedLaterHere : Bool) (once : s.kept.Nodup) :
    (settleDeck s savedLaterHere).kept.Nodup
      ∧ (settleDeck s savedLaterHere).kept.length ≤ s.kept.length + 1 := by
  have kept (version : Nat) :
      (keepVersion version s.kept).Nodup ∧ (keepVersion version s.kept).length ≤ s.kept.length + 1 := by
    unfold keepVersion; split <;> simp_all
  by_cases same : s.here = s.server <;> cases savedLaterHere <;>
    simp [settleDeck, deckConflict, same, once, kept]

/-! ### Saving a deck over a file another writer may have changed

`LampPresentationDeckStore.save(_:madeFrom:)`: an editor saves the deck it
made from `base`, the version it last read or wrote. Sync, or another window,
can have put another version in the file since, which no other device need
hold by then. -/

inductive DeckSave where
  | saves | keepsThenSaves | leaves
  deriving DecidableEq, Repr

-- `held` is what the file says now, nothing where there is no file. `room` is
-- whether another version can be kept beside it.
def deckSave (held base : Option Nat) (mine : Nat) (room : Bool) : DeckSave :=
  match held with
  | none => .saves
  | some h => if base = some h ∨ h = mine then .saves else if room then .keepsThenSaves else .leaves

structure DeckFile where
  held : Option Nat
  kept : List Nat
  deriving DecidableEq, Repr

def saveDeck (f : DeckFile) (base : Option Nat) (mine : Nat) (room : Bool) : DeckFile :=
  match f.held, deckSave f.held base mine room with
  | some h, .keepsThenSaves => ⟨some mine, keepVersion h f.kept⟩
  | _, .leaves => f
  | _, _ => ⟨some mine, f.kept⟩

-- What the file said is still in it or beside it, unless the writer had read
-- it and saved over it knowingly.
theorem aSaveDropsNoVersionItsWriterHadNotSeen (f : DeckFile) (base : Option Nat) (mine h : Nat) (room : Bool)
    (held : f.held = some h) (unseen : base ≠ some h) :
    (saveDeck f base mine room).held = some h ∨ h ∈ (saveDeck f base mine room).kept := by
  by_cases same : h = mine <;> cases room <;>
    simp [saveDeck, deckSave, held, unseen, same, aVersionIsKept]

-- With nowhere to keep it, nothing is changed.
theorem aVersionWithNoRoomIsNotSavedOver (f : DeckFile) (base : Option Nat) (mine h : Nat)
    (held : f.held = some h) (unseen : base ≠ some h) (other : h ≠ mine) :
    saveDeck f base mine false = f := by
  simp [saveDeck, deckSave, held, unseen, other]

-- A writer whose own save is still there keeps nothing.
theorem anUndisturbedSaveKeepsNothing (f : DeckFile) (mine next : Nat) (room : Bool) :
    (saveDeck ⟨some mine, f.kept⟩ (some mine) next room).kept = f.kept := by
  simp [saveDeck, deckSave]

-- A copy no library deletes survives any tombstone and goes back up, which
-- supersedes the tombstone; the plan never asks for a deletion the library
-- refuses, which would be refused again on every pass.
theorem aRefusedDeletionGoesBackUp (r d : Nat) (saved : Option Nat) :
    filePlanAction .listed (some ⟨some 0, some r, some d, some r⟩)
      (some ⟨true, some r, saved⟩) none (some r) false =
        { uploadAction (.ifRevision r) with supersede := some d } := by
  simp [filePlanAction, entryIsMember, refusedTombstoneAction, changeAction, uploadAction]

-- A device holding none of it takes the server's copy, and one the server
-- has lost is sent back: the tombstone neither hides the path nor keeps it
-- off the server.
theorem aRefusedTombstoneHidesNothing (r d : Nat) (held : HeldFile) :
    filePlanAction .listed (some ⟨some 0, some r, some d, some r⟩) none none (some r) false =
        { download := true } ∧
      filePlanAction .listed (some ⟨some 0, some r, some d, some r⟩) (some held) none none false =
        { uploadAction .ifAbsent with supersede := some d } := by
  simp [filePlanAction, entryIsMember, refusedTombstoneAction, changeAction, uploadAction]

theorem refusedTombstoneActionNeverDeletes (cls : FileClass) (held : Option HeldFile)
    (listed : Option Nat) (d : Nat) :
    (refusedTombstoneAction cls held listed d).deleteLocally = false ∧
      (refusedTombstoneAction cls held listed d).reap = none ∧
      (refusedTombstoneAction cls held listed d).tombstone = none := by
  unfold refusedTombstoneAction
  rcases held with _ | h <;> rcases listed with _ | r <;>
    simp only [] <;> split <;>
    simp [changeActionNeverDeletes, changeActionNeverReaps, uploadAction]

-- One tactic covers every case, each needing a different one of its lemmas.
set_option linter.unusedSimpArgs false in
theorem thePlanNeverAsksForARefusedDeletion (cls : FileClass) (entry : Option ManifestEntry)
    (held : Option HeldFile) (deletedHere listed : Option Nat) :
    (filePlanAction cls entry held deletedHere listed false).deleteLocally = false ∧
      (filePlanAction cls entry held deletedHere listed false).reap = none ∧
      (filePlanAction cls entry held deletedHere listed false).tombstone = none := by
  unfold filePlanAction
  rcases entry with _ | e <;> simp only [Bool.false_eq_true, ↓reduceIte]
  · rcases listed with _ | r <;> rcases held with _ | h <;>
      simp [changeActionNeverDeletes, changeActionNeverReaps, uploadAction]
  · by_cases hm : entryIsMember e
    · simp [hm, changeActionNeverDeletes, changeActionNeverReaps]
    · simp only [hm, Bool.false_eq_true, ↓reduceIte]
      rcases e.deletedAt with _ | d <;> rcases listed with _ | r <;> rcases held with _ | h <;>
        simp [changeActionNeverDeletes, changeActionNeverReaps, uploadAction,
          refusedTombstoneActionNeverDeletes]
      all_goals (split <;> simp [changeActionNeverDeletes, changeActionNeverReaps, uploadAction,
        refusedTombstoneActionNeverDeletes])

/-! ### Listing revisions

`LampSyncFilePlan.listing` takes a listing's revision when it has one
(WebDAV's ETags), a member's recorded revision when it doesn't (the folder
provider), and asks the store only for a file the manifest doesn't record
as a member. -/

-- The revision used, and whether the store was asked.
def listedRevision (item recordedForMember stored : Option Nat) : Option Nat × Bool :=
  match item, recordedForMember with
  | some r, _ => (some r, false)
  | none, some r => (some r, false)
  | none, none => (stored, true)

-- So an evicted iCloud file the manifest records is never read just to be
-- compared.
theorem aRecordedMemberIsNeverRead (item stored : Option Nat) (r : Nat) :
    (listedRevision item (some r) stored).2 = false := by
  cases item <;> rfl

-- A pass sends a file, and then says so in the bundle. One that ended in
-- between left a folder's bundle naming the copy replaced. The device that
-- sent it names it at its next pass: `sent` is its write that no bundle has
-- named, `replaced` what it wrote over, `found` what the folder has now. In a
-- folder a revision is the digest of the bytes, so one alike is that write.
def ownWriteIsUnnamed (sent replaced found : Option Nat) (named : Nat) (deletedHere : Bool) : Bool :=
  !deletedHere && sent.isSome && replaced == some named && sent != replaced && found == sent

theorem anotherCopyIsNeverNamed (sent replaced found : Option Nat) (named : Nat) (deletedHere : Bool)
    (other : found ≠ sent) : ownWriteIsUnnamed sent replaced found named deletedHere = false := by
  simp [ownWriteIsUnnamed, other]

-- Named as the successor of the copy replaced, and only while the manifest
-- still names that as a member's.
def nameOwnWrite (e : ManifestEntry) (sent replaced time : Nat) : ManifestEntry :=
  if entryIsMember e && e.revision == some replaced then recordWrite e (some sent) (some replaced) time else e

-- A deletion another device recorded meanwhile stands.
theorem namingNeverUndoesADeletion (e : ManifestEntry) (sent replaced time : Nat)
    (hm : entryIsMember e = false) : nameOwnWrite e sent replaced time = e := by
  simp [nameOwnWrite, hm]

-- Named, the file is fetched by a device that holds the copy replaced.
theorem aNamedOverwriteIsFetched (e : ManifestEntry) (sent replaced time : Nat) (saved stored : Option Nat)
    (hm : entryIsMember e = true) (hr : e.revision = some replaced) (moved : sent ≠ replaced) :
    (changeAction .listed (some ⟨false, some replaced, saved⟩)
      (listedRevision none (nameOwnWrite e sent replaced time).revision stored).1).download = true := by
  have named : (nameOwnWrite e sent replaced time).revision = some sent := by
    simp [nameOwnWrite, recordWrite, hm, hr]
  rw [named]
  have differs : (some replaced != some sent) = true := by simpa using Ne.symm moved
  simp [changeAction, listedRevision, differs]

/-! ### A copy the folder hasn't got yet

iCloud fills a folder file by file, so the bundle can come before a file it
names. What is there then is older. A device with something to send over it
waits for the copy named, since its send would be named in that copy's place
and no other device would look for it again. No answer from the folder tells a
copy that is late from one that is lost, so the wait ends by this device's own
clock, whatever the folder or the other device does.

The day can pass with no pass made, as on a phone opened once a day, and the
file come only once one is. So the first send after the day is held as well, and
one `grace` later is not. That time is noted once.

`kept` is what the last pass kept: the revision, and of its wait when it began
and when it was noted overdue, none for a copy not to be waited for. `over` is
the revision a send goes over, and `had` whether this device took or sent the
named copy before. The answer is what is kept now, and a send is withheld while
there is a wait.

The theorems on how a wait ends speak of one name that stays, of a device that
keeps its record of the wait, and of passes that are made and have something to
send. Another name is waited for afresh. -/

abbrev NamedWait := Option (Nat × Option Nat)

def isWithin (wait time now : Nat) : Bool := Nat.blt (now - time + (time - now)) wait

def namedCopyWait (kept : Option (Nat × NamedWait)) (named : Nat) (over : Option Nat) (had : Bool)
    (now wait grace : Nat) : NamedWait :=
  if had || over == some named then none
  else match kept with
    | none => some (now, none)
    | some (revision, state) =>
      if revision == named then
        match state with
        | none => none
        | some (s, some noted) => if isWithin grace noted now then some (s, some noted) else none
        | some (s, none) => if isWithin wait s now then some (s, none) else some (s, some now)
      else some (now, none)

theorem aSendOverTheNamedCopyIsNeverWithheld (kept : Option (Nat × NamedWait)) (named now wait grace : Nat)
    (had : Bool) : namedCopyWait kept named (some named) had now wait grace = none := by simp [namedCopyWait]

theorem aCopyHadIsNeverWaitedFor (kept : Option (Nat × NamedWait)) (named now wait grace : Nat) (over : Option Nat) :
    namedCopyWait kept named over true now wait grace = none := by simp [namedCopyWait]

-- So no first pass sends over an older copy.
theorem aLateCopyIsWaitedFor (named now wait grace : Nat) (over : Option Nat) (older : over ≠ some named) :
    namedCopyWait none named over false now wait grace = some (now, none) := by simp [namedCopyWait, older]

theorem anotherCopyNamedIsWaitedForAfresh (r named now wait grace : Nat) (state : NamedWait) (over : Option Nat)
    (older : over ≠ some named) (moved : r ≠ named) :
    namedCopyWait (some (r, state)) named over false now wait grace = some (now, none) := by
  simp [namedCopyWait, older, moved]

-- However long it was since the last pass, and whichever way the clock was set,
-- a wait never ends at the first pass to find it overdue.
theorem anOverdueCopyIsLookedForOnceMore (named s now wait grace : Nat) (over : Option Nat)
    (older : over ≠ some named) (gone : isWithin wait s now = false) :
    namedCopyWait (some (named, some (s, none))) named over false now wait grace = some (s, some now) := by
  simp [namedCopyWait, older, gone]

-- A wait never begins again for the same copy, and what is noted stays.
theorem aWaitOverStaysOver (named now wait grace : Nat) (over : Option Nat) (had : Bool) :
    namedCopyWait (some (named, none)) named over had now wait grace = none := by
  simp [namedCopyWait]

theorem aNotedWaitStaysOrEnds (named s noted now wait grace : Nat) (over : Option Nat) (had : Bool) :
    namedCopyWait (some (named, some (s, some noted))) named over had now wait grace = some (s, some noted)
      ∨ namedCopyWait (some (named, some (s, some noted))) named over had now wait grace = none := by
  cases over? : (had || over == some named) with
  | true => right; simp only [namedCopyWait, over?, ite_true]
  | false =>
    cases within : isWithin grace noted now with
    | true => left; simp only [namedCopyWait, over?, within, beq_self_eq_true, ite_true, Bool.false_eq_true, ite_false]
    | false => right; simp only [namedCopyWait, over?, within, beq_self_eq_true, ite_true, Bool.false_eq_true, ite_false]

theorem aWaitStaysEndsOrIsNoted (named s now wait grace : Nat) (over : Option Nat) (had : Bool) :
    namedCopyWait (some (named, some (s, none))) named over had now wait grace = some (s, none)
      ∨ namedCopyWait (some (named, some (s, none))) named over had now wait grace = none
      ∨ namedCopyWait (some (named, some (s, none))) named over had now wait grace = some (s, some now) := by
  cases over? : (had || over == some named) with
  | true => right; left; simp only [namedCopyWait, over?, ite_true]
  | false =>
    cases within : isWithin wait s now with
    | true => left; simp only [namedCopyWait, over?, within, beq_self_eq_true, ite_true, Bool.false_eq_true, ite_false]
    | false =>
      right; right; simp only [namedCopyWait, over?, within, beq_self_eq_true, ite_true, Bool.false_eq_true, ite_false]

-- The passes a device makes while the manifest names one copy, each at a time
-- by its clock, with what its send would go over.
def waitOverPasses (named wait grace : Nat) (state : NamedWait) (passes : List (Nat × Option Nat)) : NamedWait :=
  passes.foldl (fun state (now, over) => namedCopyWait (some (named, state)) named over false now wait grace) state

theorem aWaitOverIsOverForGood (named wait grace : Nat) (passes : List (Nat × Option Nat)) :
    waitOverPasses named wait grace none passes = none := by
  induction passes with
  | nil => rfl
  | cons pass rest ih => simpa [waitOverPasses, aWaitOverStaysOver] using ih

theorem aNoteNeverMoves (named wait grace s noted : Nat) (passes : List (Nat × Option Nat)) :
    waitOverPasses named wait grace (some (s, some noted)) passes = some (s, some noted)
      ∨ waitOverPasses named wait grace (some (s, some noted)) passes = none := by
  induction passes with
  | nil => exact Or.inl rfl
  | cons pass rest ih =>
    simp only [waitOverPasses, List.foldl_cons]
    rcases aNotedWaitStaysOrEnds named s noted pass.1 wait grace pass.2 false with h | h <;> rw [h]
    · exact ih
    · exact Or.inr (aWaitOverIsOverForGood named wait grace rest)

-- It keeps its start, and is noted at a time a pass was made.
theorem aWaitKeepsItsStart (named wait grace s last : Nat) (passes : List (Nat × Option Nat))
    (made : ∀ pass ∈ passes, pass.1 ≤ last) :
    waitOverPasses named wait grace (some (s, none)) passes = some (s, none)
      ∨ waitOverPasses named wait grace (some (s, none)) passes = none
      ∨ ∃ noted, noted ≤ last ∧ waitOverPasses named wait grace (some (s, none)) passes = some (s, some noted) := by
  induction passes with
  | nil => exact Or.inl rfl
  | cons pass rest ih =>
    have before := made pass (List.mem_cons_self ..)
    have after := fun p hp => made p (List.mem_cons_of_mem _ hp)
    simp only [waitOverPasses, List.foldl_cons]
    rcases aWaitStaysEndsOrIsNoted named s pass.1 wait grace pass.2 false with h | h | h <;> rw [h]
    · exact ih after
    · exact Or.inr (Or.inl (aWaitOverIsOverForGood named wait grace rest))
    · rcases aNoteNeverMoves named wait grace s pass.1 rest with n | n
      · exact Or.inr (Or.inr ⟨pass.1, before, n⟩)
      · exact Or.inr (Or.inl n)

theorem isWithinEnds (wait time now : Nat) (past : time + wait ≤ now) : isWithin wait time now = false := by
  rw [isWithin, ← Bool.not_eq_true, Nat.blt_eq]; omega

-- Every wait ends, whatever other devices do: so two devices that each wait for
-- the other's copy both go on. It takes one pass with the day gone, and another
-- a `grace` after every pass before it, whatever passes come between.
theorem aCopyThatNeverComesHoldsNothingForGood (named wait grace s overdue last now : Nat)
    (older over : Option Nat) (passes more : List (Nat × Option Nat))
    (before : ∀ pass ∈ passes, pass.1 ≤ last) (gone : s + wait ≤ overdue) (made : overdue ≤ last)
    (past : last + grace ≤ now) :
    namedCopyWait (some (named, waitOverPasses named wait grace (some (s, none)) (passes ++ (overdue, older) :: more)))
      named over false now wait grace = none := by
  have ended : ∀ noted, noted ≤ last →
      namedCopyWait (some (named, some (s, some noted))) named over false now wait grace = none := by
    intro noted h
    simp [namedCopyWait, isWithinEnds grace noted now (by omega)]
  have noted : ∀ n, n ≤ last → namedCopyWait
      (some (named, waitOverPasses named wait grace (some (s, some n)) more)) named over false now wait grace = none := by
    intro n h
    rcases aNoteNeverMoves named wait grace s n more with e | e <;> rw [e]
    · exact ended n h
    · exact aWaitOverStaysOver ..
  have split : ∀ state, waitOverPasses named wait grace state (passes ++ (overdue, older) :: more)
      = waitOverPasses named wait grace (namedCopyWait (some (named, waitOverPasses named wait grace state passes))
          named older false overdue wait grace) more := by
    intro state; simp [waitOverPasses, List.foldl_append]
  rw [split]
  rcases aWaitKeepsItsStart named wait grace s last passes before with h | h | ⟨n, hn, h⟩ <;> rw [h]
  · by_cases same : older = some named
    · subst same
      rw [aSendOverTheNamedCopyIsNeverWithheld, aWaitOverIsOverForGood]; exact aWaitOverStaysOver ..
    · rw [anOverdueCopyIsLookedForOnceMore named s overdue wait grace older same (isWithinEnds wait s overdue gone)]
      exact noted overdue made
  · rw [aWaitOverStaysOver, aWaitOverIsOverForGood]; exact aWaitOverStaysOver ..
  · rcases aNotedWaitStaysOrEnds named s n overdue wait grace older false with e | e <;> rw [e]
    · exact noted n hn
    · rw [aWaitOverIsOverForGood]; exact aWaitOverStaysOver ..

-- What a pass with something to send leaves the manifest saying, where the
-- folder has `folder`: nothing new while it waits.
def entryAfterSend (e : ManifestEntry) (kept : Option (Nat × NamedWait)) (named folder sent : Nat) (had : Bool)
    (now wait grace : Nat) : ManifestEntry :=
  match namedCopyWait kept named (some folder) had now wait grace with
  | some _ => e
  | none => recordWrite e (some sent) (some folder) now

theorem aWaitingPassLeavesTheNameAlone (e : ManifestEntry) (named folder sent now wait grace : Nat)
    (older : folder ≠ named) : entryAfterSend e none named folder sent false now wait grace = e := by
  simp [entryAfterSend, namedCopyWait, older]

-- Without the wait, a copy made from the older file is named in place of the
-- newer one (2), which nobody merged.
theorem sendingOverALateCopyTakesItsName :
    (recordWrite ⟨some 10, some 2, none, none⟩ (some 3) (some 1) 20).revision = some 3 := by decide

-- What a write the store confirms is noted as: the copy sent, and the one it was
-- conditional on. A settle's notes only the copy sent. What the settle took in
-- is noted already, and it can write over a deleted copy it didn't.
def notedOfAWrite (sent : Nat) (over : Option Nat) (settles : Bool) : List Nat :=
  sent :: if settles then [] else over.toList

theorem aCreationNotesOnlyItself (sent : Nat) (settles : Bool) :
    notedOfAWrite sent none settles = [sent] := by cases settles <;> rfl

theorem aSettleNotesNothingItOnlyWroteOver (sent over : Nat) (other : over ≠ sent) :
    over ∉ notedOfAWrite sent (some over) true := by simp [notedOfAWrite, other]

-- Which copies of a file this device had is kept apart. They are the ones kept
-- before, those noted of its writes, and those taken in to settle the file.
-- Nothing else says so: not a wait that ran out, nor an ordinary download, which
-- can leave a row out. Once the record has the copy named, only that one is
-- kept, but not in a pass that settled the file or after a send, where the
-- bundle hasn't named the result yet.
def copiesHad (past noted read : List Nat) (named : Nat) (recordHasNamed sentUnnamed : Bool) : List Nat :=
  let had := past ++ noted ++ read
  if recordHasNamed && read.isEmpty && !sentUnnamed then had.filter (· == named) else had

-- So a copy had stays had while another is named, whichever that is, until the
-- record has the one named and nothing sent is unnamed.
theorem aCopyHadStaysHad (past noted read : List Nat) (copy named : Nat) (recordHasNamed sentUnnamed : Bool)
    (had : copy ∈ past ∨ copy ∈ noted) (open_ : recordHasNamed = false ∨ sentUnnamed = true) :
    copy ∈ copiesHad past noted read named recordHasNamed sentUnnamed := by
  rcases open_ with o | o <;> rcases had with h | h <;> simp [copiesHad, h, o]

-- And the one named stays had whatever the record has.
theorem theNamedCopyStaysHad (past noted read : List Nat) (named : Nat) (recordHasNamed sentUnnamed : Bool)
    (had : named ∈ past ∨ named ∈ noted) : named ∈ copiesHad past noted read named recordHasNamed sentUnnamed := by
  simp only [copiesHad]
  split <;> rcases had with h | h <;> simp [h]

-- And a device never says it had any other copy, however many passes it makes.
theorem onlyWhatWasNotedWasHad (copy : Nat) (passes : List (List Nat × List Nat × Nat × Bool × Bool))
    (never : ∀ p ∈ passes, copy ∉ p.1 ∧ copy ∉ p.2.1) :
    copy ∉ passes.foldl (fun past p => copiesHad past p.1 p.2.1 p.2.2.1 p.2.2.2.1 p.2.2.2.2) [] := by
  suffices h : ∀ past, copy ∉ past →
      copy ∉ passes.foldl (fun past p => copiesHad past p.1 p.2.1 p.2.2.1 p.2.2.2.1 p.2.2.2.2) past from h [] (by simp)
  induction passes with
  | nil => exact fun _ h => h
  | cons p rest ih =>
    intro past notPast
    have here := never p (by simp)
    refine ih (fun q hq => never q (by simp [hq])) _ ?_
    simp only [copiesHad]
    split <;> simp [notPast, here.1, here.2]

/-! ### The next pass

A pass can end with work it took up and didn't carry, and nothing may show it
later: no revision moves, and no new edit is waiting here. So the pass itself
says that another is owed, from what it lists: failures, deletions put off, sends
held for a named copy, paths that changed or couldn't be read, and files read
that were another copy than the manifest names. The apps make it, each time
after a longer wait. -/

def owesAnotherPass (failed putOff held changed other : Bool) : Bool := failed || putOff || held || changed || other

theorem aPassThatCarriedEverythingOwesNone : owesAnotherPass false false false false false = false := rfl

theorem workLeftOwesAnotherPass (failed putOff held changed other : Bool)
    (left : failed = true ∨ putOff = true ∨ held = true ∨ changed = true ∨ other = true) :
    owesAnotherPass failed putOff held changed other = true := by
  rcases left with h | h | h | h | h <;> simp [owesAnotherPass, h]

/-! ### The settings bundle

`LampSyncSettingsStore.update` reads the bundle, applies a change, and
writes it under the revision read; refused, it reads again, up to its
attempts. -/

-- `refusals` says, attempt by attempt, whether another device wrote first.
-- The answer is the attempt that wrote, counting from one.
def settingsUpdateFrom : Nat → List Bool → Nat → Option Nat
  | 0, _, _ => none
  | n + 1, true :: rest, made => settingsUpdateFrom n rest (made + 1)
  | _ + 1, _, made => some (made + 1)

def settingsUpdate (attempts : Nat) (refusals : List Bool) : Option Nat :=
  settingsUpdateFrom (max attempts 1) refusals 0

theorem settingsUpdateFromBounded (n : Nat) (refusals : List Bool) (made k : Nat)
    (h : settingsUpdateFrom n refusals made = some k) : k ≤ made + n := by
  induction n generalizing refusals made with
  | zero => simp [settingsUpdateFrom] at h
  | succ n ih =>
    cases refusals with
    | nil => simp [settingsUpdateFrom] at h; omega
    | cons b rest =>
      cases b with
      | true => have := ih rest (made + 1) (by simpa [settingsUpdateFrom] using h); omega
      | false => simp [settingsUpdateFrom] at h; omega

-- It never writes more times than it was given attempts.
theorem settingsUpdateIsBounded (attempts : Nat) (refusals : List Bool) (k : Nat)
    (h : settingsUpdate attempts refusals = some k) : k ≤ max attempts 1 := by
  have := settingsUpdateFromBounded _ _ _ _ h; omega

-- What the bundle path holds, from the first bytes of its body, so an
-- archive the size of the library is never unpacked to find out.
inductive BundleHeader where
  | version (n : Nat) | entriesFirst | garbage
  deriving DecidableEq, Repr

inductive BundleContents where
  | bundle | archive | formatThree | newer (n : Nat) | damaged
  deriving DecidableEq, Repr

-- Format 4 is the bundle. Format 3 is the bundle from before writing was
-- renamed, which this client moves to format 4 before reading
-- (`formatFourMoveStep`).
def bundlePathHolds : BundleHeader → BundleContents
  | .version n =>
    if n = 1 ∨ n = 2 then .archive
    else if n = 3 then .formatThree
    else if n = 4 then .bundle
    else if 4 < n then .newer n
    else .damaged
  | .entriesFirst => .archive
  | .garbage => .damaged

-- Archive readers accept formats 1 and 2 only, so an old client refuses the
-- bundle rather than reading a library with no modules as an emptied one.
def archiveReaderAccepts (version : Nat) : Bool := version == 1 || version == 2

theorem oldReadersRefuseTheBundle : archiveReaderAccepts 4 = false := rfl

-- What a format-3 client made of the same header.
def formatThreeClientHolds : BundleHeader → BundleContents
  | .version n =>
    if n = 1 ∨ n = 2 then .archive
    else if n = 3 then .bundle
    else if 3 < n then .newer n
    else .damaged
  | .entriesFirst => .archive
  | .garbage => .damaged

-- A format-3 client finds format 4 newer and stops, rather than reading a
-- manifest whose writing it would look for at paths nobody writes any more.
theorem aFormatThreeClientStopsAtFormatFour :
    formatThreeClientHolds (.version 4) = .newer 4 := by decide

-- And this client never reads format 3 as its own bundle: it moves it.
theorem formatThreeIsNeverReadAsTheBundle :
    bundlePathHolds (.version 3) = .formatThree := by decide

theorem anArchiveIsNeverReadAsTheBundle (n : Nat) (h : archiveReaderAccepts n = true) :
    bundlePathHolds (.version n) = .archive := by
  simp [archiveReaderAccepts] at h
  simp [bundlePathHolds, h]

/-! ### The folder as a store

`LampSyncDirectoryStore` runs the folder provider through the same pass. Its
revision is a file's content digest, and a conditional write or delete
compares it inside a coordinated block. Unresolved iCloud versions stop the
file, and a placeholder that appeared means iCloud is replacing it under us,
so that refuses too, as does a version the bytes were merged from that has
gone. This guards against writers on this device only:
`stableICloudReadDoesNotProtectLaterWrite` is the upload that can still land
afterwards. -/

inductive DirectoryOutcome where
  | proceed | refuse | unresolved | nothingThere
  deriving DecidableEq, Repr

-- `withdrawn` is whether a version the bytes were merged from is no longer
-- there unresolved.
def directoryWrite (c : WriteCondition) (current : Option Nat)
    (placeholder unresolved withdrawn : Bool) : DirectoryOutcome :=
  if unresolved then .unresolved
  else if placeholder || withdrawn then .refuse
  else match c with
    | .unconditional => .proceed
    | .ifAbsent => if current.isNone then .proceed else .refuse
    | .ifRevision r => if current = some r then .proceed else .refuse

def directoryDelete (c : WriteCondition) (current : Option Nat) (placeholder unresolved : Bool) :
    DirectoryOutcome :=
  if unresolved then .unresolved
  else if placeholder then .refuse
  else match current, c with
    | none, _ => .nothingThere
    | some _, .unconditional => .proceed
    | some _, .ifAbsent => .refuse
    | some v, .ifRevision r => if v = r then .proceed else .refuse

-- Versions resolved with nothing written. Each is a copy thrown away, so it
-- goes ahead only over the copy that was read, with every one still there.
def directoryResolve (kept : Nat) (current : Option Nat) (placeholder withdrawn : Bool) :
    DirectoryOutcome :=
  if placeholder || withdrawn then .refuse
  else if current = some kept then .proceed else .refuse

-- It asks what the write that resolves them asks, so neither resolves where
-- the other wouldn't.
theorem aResolveAsksWhatAWriteAsks (kept : Nat) (current : Option Nat) (placeholder withdrawn : Bool) :
    directoryResolve kept current placeholder withdrawn
      = directoryWrite (.ifRevision kept) current placeholder false withdrawn := by
  simp [directoryResolve, directoryWrite]

-- A conditional write goes ahead exactly when the coordinated check the
-- folder publisher already made allows it.
theorem directoryWriteIsTheCoordinatedCheck (expected current : Option Nat) (placeholder : Bool) :
    (directoryWrite (match expected with | none => .ifAbsent | some r => .ifRevision r)
        current placeholder false false = .proceed)
      = coordinatedGenericFileWriteAllowed expected current placeholder := by
  cases expected <;> cases current <;> cases placeholder <;>
    simp [directoryWrite, coordinatedGenericFileWriteAllowed] <;> omega

theorem unresolvedVersionsStopTheFile (c : WriteCondition) (current : Option Nat)
    (placeholder withdrawn : Bool) :
    directoryWrite c current placeholder true withdrawn = .unresolved
      ∧ directoryDelete c current placeholder true = .unresolved := by
  simp [directoryWrite, directoryDelete]

-- Nothing is written from a version somebody took away, however the file
-- itself stands.
theorem aWithdrawnVersionIsNeverWritten (c : WriteCondition) (current : Option Nat)
    (placeholder unresolved : Bool) :
    directoryWrite c current placeholder unresolved true ≠ .proceed := by
  cases unresolved <;> simp [directoryWrite]

-- A reap never removes a copy other than the one it was asked to.
theorem aDeleteNeverRemovesAnotherCopy (r v : Nat) (placeholder unresolved : Bool) (h : v ≠ r) :
    directoryDelete (.ifRevision r) (some v) placeholder unresolved ≠ .proceed := by
  unfold directoryDelete
  split
  · simp
  · split
    · simp
    · simp [h]

/-! ### A content file with other copies

Two devices can write one file at once. iCloud keeps one at its path and the
other as a version of it, or in a new folder renames one to sit beside it. For
notes, writing and the editable modules of either, a pass takes in each other
copy as the download it would have been, and the copy at the path last
(`LampSyncFileCopies`). It then writes only what that copy lacks.

Resolving a version throws it away, so that waits until every copy went in.
What a later save or a deletion answered went in. So did words set aside here
for the person to choose between. -/

inductive SettleStep where
  | send | resolve | leave
  deriving DecidableEq, Repr

-- Of each copy read: whether all of it went in, and after it, whether the
-- library holds more than it has, or says it answers for everything here. With
-- neither, something changed here meanwhile, or couldn't be told.
def settleStep (tookInEverything holdsMore answered : Bool) : SettleStep :=
  if !tookInEverything then .leave
  else if holdsMore then .send
  else if answered then .resolve
  else .leave

theorem aSettleThatLacksNothingWritesNothing (tookInEverything answered : Bool) :
    settleStep tookInEverything false answered ≠ .send := by
  cases tookInEverything <;> cases answered <;> decide

theorem whatACopyLacksIsNeverResolvedAway (tookInEverything answered : Bool) :
    settleStep tookInEverything true answered ≠ .resolve := by
  cases tookInEverything <;> cases answered <;> decide

-- The copy a deletion of this file was of, which would bring back what was
-- deleted. Not where it is the one named as the member, written again with the
-- same bytes since.
def isTheDeletedCopy (revision : Nat) (deleted named : Option Nat) : Bool :=
  deleted == some revision && named != some revision

-- Whether a version is taken in before it is resolved. Not one the copy at the
-- path repeats, nor the deleted copy.
def settleTakes (version current : Nat) (deleted named : Option Nat) : Bool :=
  version != current && !isTheDeletedCopy version deleted named

theorem theNamedCopyIsAlwaysTakenIn (version current : Nat) (deleted : Option Nat) (other : version ≠ current) :
    settleTakes version current deleted (some version) = true := by
  simp [settleTakes, isTheDeletedCopy, other]

-- A copy read: its revision, and what was said of it where it was taken in.
structure CopyRead where
  revision : Nat
  tookInEverything : Bool
  holdsMore : Bool
  answered : Bool

def CopyRead.step (c : CopyRead) : SettleStep := settleStep c.tookInEverything c.holdsMore c.answered

-- The whole settle. Any copy that leaves it stops it, and the last one, at the
-- path, says what is done. Where that is the deleted copy it isn't taken in
-- either. It is only written over, if there is another copy to put there.
def settle (versions : List CopyRead) (current : CopyRead) (deleted named : Option Nat) : SettleStep :=
  if versions.all fun v => !settleTakes v.revision current.revision deleted named || v.step != .leave then
    if isTheDeletedCopy current.revision deleted named then
      if versions.any fun v => settleTakes v.revision current.revision deleted named then .send else .leave
    else current.step
  else .leave

theorem whatIsNotLeftWasTakenIn (c : CopyRead) (h : c.step ≠ .leave) : c.tookInEverything = true := by
  unfold CopyRead.step settleStep at h
  cases took : c.tookInEverything <;> simp_all

-- Written or not, a settle throws away no copy but one taken in whole, one the
-- copy at the path repeats, or the deleted copy where no member is named at it.
theorem nothingIsResolvedUnlessTakenIn (versions : List CopyRead) (current : CopyRead) (deleted named : Option Nat)
    (goesOn : settle versions current deleted named ≠ .leave) :
    (current.tookInEverything = true ∨ isTheDeletedCopy current.revision deleted named = true)
      ∧ ∀ v ∈ versions, v.tookInEverything = true ∨ v.revision = current.revision
        ∨ (deleted = some v.revision ∧ named ≠ some v.revision) := by
  unfold settle at goesOn
  split at goesOn
  · next every =>
    refine ⟨?_, fun v hv => ?_⟩
    · cases gone : isTheDeletedCopy current.revision deleted named with
      | true => exact Or.inr rfl
      | false => exact Or.inl (whatIsNotLeftWasTakenIn _ (by simpa [gone] using goesOn))
    have h := List.all_eq_true.mp every v hv
    cases takes : settleTakes v.revision current.revision deleted named with
    | true => exact Or.inl (whatIsNotLeftWasTakenIn v (by simpa [takes] using h))
    | false =>
      refine Or.inr ?_
      by_cases same : v.revision = current.revision
      · exact Or.inl same
      · exact Or.inr (by simpa [settleTakes, isTheDeletedCopy, same] using takes)
  · exact absurd rfl goesOn

-- So the deleted copy never stays as the file.
theorem theDeletedCopyIsNeverTheAnswer (versions : List CopyRead) (current : CopyRead) (deleted named : Option Nat)
    (gone : isTheDeletedCopy current.revision deleted named = true) :
    settle versions current deleted named ≠ .resolve := by
  simp only [settle, gone, ite_true]
  split
  · split <;> simp
  · simp

-- Whether a file in the member's folder can hold the bytes the manifest names
-- for it. Its name proves nothing. `listed` is the revision in hand for it
-- without a read, and the bytes read have to have it too. One held here under
-- its own name is a file of its own.
def besideMayBeTheNamed (listed : Option Nat) (named : Nat) (namesADigest heldHere : Bool) : Bool :=
  !heldHere && namesADigest && listed == some named

theorem otherBytesAreNeverTheNamed (listed : Option Nat) (named : Nat) (namesADigest heldHere : Bool)
    (other : listed ≠ some named) : besideMayBeTheNamed listed named namesADigest heldHere = false := by
  simp [besideMayBeTheNamed, other]

theorem aFileOfItsOwnIsNeverACopy (listed : Option Nat) (named : Nat) (namesADigest : Bool) :
    besideMayBeTheNamed listed named namesADigest true = false := by simp [besideMayBeTheNamed]

-- What the result takes the place of in the manifest: the copy named, where it
-- was read or this device `had` it before, or else the copy at the path. Either
-- way the library holds what the named copy had, and the result has all the
-- library holds (`theNamePassesToACopyWithAllItHad`).
def settleReplaces (named current : Option Nat) (read : List Nat) (had : Bool) : Option Nat :=
  match named with
  | some n => if had || read.contains n then some n else current
  | none => current

-- So however fast the clock that named it, the result is the later one.
theorem aSettledFileTakesTheNameItKnows (e : ManifestEntry) (n p sent time : Nat) (current : Option Nat)
    (read : List Nat) (had : Bool) (names : e.revision = some n) (since : e.presentSince = some p)
    (known : had = true ∨ n ∈ read) :
    (recordWrite e (some sent) (settleReplaces e.revision current read had) time).revision = some sent
      ∧ ∃ q, (recordWrite e (some sent) (settleReplaces e.revision current read had) time).presentSince = some q
        ∧ p < q := by
  have replaces : settleReplaces e.revision current read had = e.revision := by
    rcases known with h | h <;> simp [settleReplaces, names, h]
  rw [replaces]
  exact ⟨by simp [recordWrite], successorWriteIsStampedLater e (some sent) time p since⟩

-- A device's own write over the named copy counts too. The result then takes the
-- name as it would have if that write had been named first, as its own pass
-- would have done: the same copy is named, and no later.
theorem aSettleOverAnOwnWriteNamesBothAtOnce (e : ManifestEntry) (sent named result p time : Nat)
    (past read : List Nat) (current : Option Nat) (recordHasNamed sentUnnamed : Bool) (member : entryIsMember e = true)
    (since : e.presentSince = some p) (names : e.revision = some named) :
    let had := (copiesHad past (notedOfAWrite sent (some named) false) read named recordHasNamed sentUnnamed).contains named
    let atOnce := recordWrite e (some result) (settleReplaces e.revision current read had) time
    let inTurn := recordWrite (nameOwnWrite e sent named time) (some result) (some sent) time
    atOnce.revision = some result ∧ inTurn.revision = some result
      ∧ ∃ q r, atOnce.presentSince = some q ∧ inTurn.presentSince = some r ∧ p < q ∧ q ≤ r := by
  have had : (copiesHad past (notedOfAWrite sent (some named) false) read named recordHasNamed sentUnnamed).contains named
      = true := List.contains_iff_mem.mpr (theNamedCopyStaysHad _ _ _ _ _ _ (Or.inr (by simp [notedOfAWrite])))
  simp only [had]
  simp [settleReplaces, nameOwnWrite, recordWrite, names, member, since]
  omega

-- One this device never had keeps its name against a settle with an earlier
-- clock.
theorem aNameNotKnownIsNotTaken (e : ManifestEntry) (n p sent time c : Nat) (read : List Nat)
    (names : e.revision = some n) (since : e.presentSince = some p) (unread : n ∉ read) (other : c ≠ n)
    (earlier : time < p) :
    recordWrite e (some sent) (settleReplaces e.revision (some c) read false) time = e := by
  obtain ⟨present, revision, deletedAt, deletedRevision⟩ := e
  subst names since
  have stays : laterStamp (some p, some n) (some time, some sent) = (some p, some n) := by
    have : ¬ stampLE (some p, some n) (some time, some sent) := by simp [stampLE, optKey]; omega
    simp [laterStamp, this]
  simp [settleReplaces, unread, recordWrite, Ne.symm other, ManifestEntry.written, ManifestEntry.deleted,
    ManifestEntry.withStamps, stays]

/-! A settle that sends writes over the path, then the bundle names the result,
and only then are the versions resolved. One with nothing to send leaves out the
first. A pass can be stopped after any of these, and is whenever the bundle has
other copies of its own by then. What was sent can have gone over the very copy
the manifest names, which is then nowhere. -/

structure CopiesLeft where
  path : Nat
  versions : List Nat
  beside : List Nat
  entry : ManifestEntry

def CopiesLeft.read (f : CopiesLeft) : List Nat := f.path :: f.versions ++ f.beside

def nameIsAtThePath (f : CopiesLeft) : Bool := entryIsMember f.entry && f.entry.revision == some f.path

-- Whether a device settles it and can name the result: a member with other
-- copies, whose named copy it reads now or `had` before.
def canBeSettled (f : CopiesLeft) (had : Bool) : Bool :=
  entryIsMember f.entry && match f.entry.revision with
    | some n => (!f.versions.isEmpty || f.beside.contains n) && (had || f.read.contains n)
    | none => false

-- With nothing sent, it is the copy at the path that is named, if it is still
-- there. One that moved is left for the next pass.
def nameSettled (f : CopiesLeft) (had : Bool) (sent : Option Nat) (time : Nat) : ManifestEntry :=
  let replaced := settleReplaces f.entry.revision (some f.path) f.read had
  match sent, replaced with
  | some r, _ => recordWrite f.entry (some r) replaced time
  | none, some r => if r = f.path then f.entry else nameOwnWrite f.entry f.path r time
  | none, none => f.entry

def afterSend (f : CopiesLeft) (sent : Option Nat) : CopiesLeft := { f with path := sent.getD f.path }
def afterNaming (f : CopiesLeft) (had : Bool) (sent : Option Nat) (time : Nat) : CopiesLeft :=
  { afterSend f sent with entry := nameSettled f had sent time }
def afterResolve (f : CopiesLeft) (had : Bool) (sent : Option Nat) (time : Nat) : CopiesLeft :=
  { afterNaming f had sent time with versions := [] }

theorem recordWriteOverTheNamedStaysMember (e : ManifestEntry) (rev : Option Nat) (time : Nat)
    (member : entryIsMember e = true) : entryIsMember (recordWrite e rev e.revision time) = true := by
  obtain ⟨present, revision, deletedAt, deletedRevision⟩ := e
  cases present <;> cases deletedAt <;> simp_all [entryIsMember, recordWrite] <;> omega

theorem aSettleNamesWhatIsAtThePath (f : CopiesLeft) (had : Bool) (sent : Option Nat) (time : Nat)
    (can : canBeSettled f had = true) :
    nameIsAtThePath (afterNaming f had sent time) = true ∧ nameIsAtThePath (afterResolve f had sent time) = true := by
  suffices h : entryIsMember (nameSettled f had sent time) = true
      ∧ (nameSettled f had sent time).revision = some (sent.getD f.path) by
    simp [nameIsAtThePath, afterNaming, afterResolve, afterSend, h.1, h.2]
  simp only [canBeSettled, Bool.and_eq_true] at can
  obtain ⟨member, found⟩ := can
  cases names : f.entry.revision with
  | none => simp [names] at found
  | some n =>
    have replaced : settleReplaces f.entry.revision (some f.path) f.read had = some n := by
      simp only [names, Bool.and_eq_true] at found
      simp only [settleReplaces, names, found.2, ite_true]
    have stays := fun rev => recordWriteOverTheNamedStaysMember f.entry rev time member
    rw [names] at stays
    unfold nameSettled
    rw [replaced]
    cases sent with
    | some r => exact ⟨stays _, by simp [recordWrite, names]⟩
    | none =>
      by_cases same : n = f.path
      · simp [same, member, ← names.trans (congrArg some same)]
      · simpa [same, nameOwnWrite, member, names] using And.intro (stays (some f.path)) (by simp [recordWrite, names])

-- Stopped after the send, it is left to any device that had the copy named. The
-- one that stopped did, as it took it in or had it before, and that is on disk
-- before the send. So did the one that wrote it. Stopped later, the name is at the path.
theorem aStoppedSettleIsNeverStranded (f : CopiesLeft) (had : Bool) (sent : Option Nat) (time : Nat)
    (can : canBeSettled f had = true) :
    canBeSettled (afterSend f sent) true = true ∧ nameIsAtThePath (afterNaming f had sent time) = true
      ∧ nameIsAtThePath (afterResolve f had sent time) = true := by
  refine ⟨?_, aSettleNamesWhatIsAtThePath f had sent time can⟩
  simp only [canBeSettled, Bool.and_eq_true] at can ⊢
  refine ⟨can.1, ?_⟩
  have found := can.2
  cases names : f.entry.revision with
  | none => simp [names] at found
  | some n =>
    simp only [names, Bool.and_eq_true] at found
    simp only [afterSend, names, Bool.true_or, Bool.and_true]
    exact found.1

-- So however often passes stop after a send, and whoever made them, one such
-- device settles the file alone.
def afterStoppedSends (f : CopiesLeft) (sends : List (Option Nat)) : CopiesLeft := sends.foldl afterSend f

theorem aDeviceThatHadTheNamedCopySettlesAlone (f : CopiesLeft) (had : Bool) (sends : List (Option Nat))
    (sent : Option Nat) (time : Nat) (can : canBeSettled f had = true) :
    let done := afterResolve (afterStoppedSends f sends) true sent time
    nameIsAtThePath done = true ∧ done.versions = [] := by
  have still : ∀ f had, canBeSettled f had = true → canBeSettled (afterStoppedSends f sends) true = true := by
    induction sends with
    | nil =>
      intro f had can
      have := (aStoppedSettleIsNeverStranded f had none time can).1
      simpa [afterSend, afterStoppedSends] using this
    | cons s rest ih =>
      intro f had can
      exact ih (afterSend f s) true (aStoppedSettleIsNeverStranded f had s time can).1
  exact ⟨(aSettleNamesWhatIsAtThePath _ true sent time (still f had can)).2, rfl⟩

-- And then every device with another copy fetches the file.
theorem theOthersThenFollow (done : CopiesLeft) (old : Nat) (saved stored : Option Nat)
    (named : nameIsAtThePath done = true) (other : old ≠ done.path) :
    (changeAction .listed (some ⟨false, some old, saved⟩)
      (listedRevision none done.entry.revision stored).1).download = true := by
  simp only [nameIsAtThePath, Bool.and_eq_true, beq_iff_eq] at named
  have differs : (some old != some done.path) = true := by simpa using other
  rw [named.2]
  simp [changeAction, listedRevision, differs]

-- A union at the path, another as its version, and a name that is nowhere: no
-- device can name the result but one that had the copy named.
theorem aNameThatIsNowhereWaitsForADeviceThatHadIt :
    let f : CopiesLeft := ⟨3, [4], [], ⟨some 10, some 2, none, none⟩⟩
    canBeSettled f false = false ∧ canBeSettled f true = true := by decide

-- Resolved with the send, no copies are left to settle and the name is nowhere,
-- so not even such a device can.
theorem resolvingWithTheSendStrandsTheName :
    let f : CopiesLeft := ⟨1, [2], [], ⟨some 10, some 2, none, none⟩⟩
    let stopped := { afterSend f (some 3) with versions := [] }
    canBeSettled f false = true ∧ nameIsAtThePath stopped = false ∧ canBeSettled stopped true = false := by decide

/-! Devices that settle one file at once. Content is, per item, a version, and
the later stays, as where whole passes interleave. In a round every device
takes in all the copies, and then writes or doesn't. Of the files written iCloud
puts one at the path, whichever it likes, and keeps those with other bytes as
versions. Devices encode the same content in bytes of their own, so a file is
its content and who wrote it.

`says` is how a device tells that it holds more than the copy at the path has.
Here every copy goes in whole, and every device sees the same ones. -/

namespace Settling

open Interleaving (Content join Covers)

structure Copy where
  content : Content
  writer : Nat

structure State where
  current : Copy
  others : List Copy
  library : Nat → Content

def State.copies (s : State) : List Copy := s.current :: s.others

def union (contents : List Content) : Content := contents.foldr join fun _ => 0

def takenIn (s : State) (device : Nat) : Content := union (s.library device :: s.copies.map (·.content))

abbrev Says := Nat → Copy → Content → Bool

def writes (says : Says) (devices : List Nat) (s : State) : List Copy :=
  (devices.filter fun d =>
    settleStep true (says d s.current (takenIn s d)) (!says d s.current (takenIn s d)) == .send).map
    fun d => ⟨takenIn s d, d⟩

structure Round (says : Says) (devices : List Nat) (s after : State) : Prop where
  libraries : ∀ d ∈ devices, after.library d = takenIn s d
  quiet : writes says devices s = [] → after.current = s.current ∧ after.others = []
  lands : writes says devices s ≠ [] → ∀ c, c ∈ after.copies ↔ c ∈ writes says devices s

theorem aRoundCanAlwaysBeMade (says : Says) (devices : List Nat) (s : State) : ∃ after, Round says devices s after := by
  cases h : writes says devices s with
  | nil => exact ⟨⟨s.current, [], takenIn s⟩, fun _ _ => rfl, fun _ => ⟨rfl, rfl⟩, fun n => absurd h n⟩
  | cons c rest =>
    exact ⟨⟨c, rest, takenIn s⟩, fun _ _ => rfl, fun n => by simp [h] at n, fun _ x => by simp [State.copies, h]⟩

-- By value, as an install answers: it holds more exactly where the copy
-- doesn't cover it.
def Truthful (says : Says) : Prop := ∀ d copy content, says d copy content = false ↔ Covers copy.content content

theorem covers_antisymm (a b : Content) (ab : Covers a b) (ba : Covers b a) : a = b :=
  funext fun i => Nat.le_antisymm (ba i) (ab i)

theorem union_covers (contents : List Content) (c : Content) (h : c ∈ contents) : Covers (union contents) c := by
  induction contents with
  | nil => cases h
  | cons a rest ih =>
    rcases List.mem_cons.mp h with rfl | h
    · exact Interleaving.join_covers_left _ _
    · exact Interleaving.covers_trans _ _ _ (Interleaving.join_covers_right _ _) (ih h)

theorem union_least (contents : List Content) (big : Content) (h : ∀ c ∈ contents, Covers big c) :
    Covers big (union contents) := by
  induction contents with
  | nil => exact fun _ => Nat.zero_le _
  | cons a rest ih =>
    intro i
    have one := h a (List.mem_cons_self ..) i
    have others := ih (fun c hc => h c (List.mem_cons_of_mem _ hc)) i
    exact Nat.max_le.mpr ⟨one, others⟩

theorem takenIn_covers_library (s : State) (d : Nat) : Covers (takenIn s d) (s.library d) :=
  union_covers _ _ (List.mem_cons_self ..)

theorem takenIn_covers_copy (s : State) (d : Nat) (c : Copy) (h : c ∈ s.copies) : Covers (takenIn s d) c.content :=
  union_covers _ _ (List.mem_cons_of_mem _ (List.mem_map_of_mem h))

theorem takenIn_least (s : State) (d : Nat) (big : Content) (library : Covers big (s.library d))
    (copies : ∀ c ∈ s.copies, Covers big c.content) : Covers big (takenIn s d) := by
  refine union_least _ _ fun c hc => ?_
  rcases List.mem_cons.mp hc with rfl | hc
  · exact library
  · obtain ⟨copy, hm, rfl⟩ := List.mem_map.mp hc
    exact copies copy hm

theorem mem_writes (says : Says) (devices : List Nat) (s : State) (c : Copy) :
    c ∈ writes says devices s ↔ ∃ d ∈ devices, says d s.current (takenIn s d) = true ∧ c = ⟨takenIn s d, d⟩ := by
  simp only [writes, List.mem_map, List.mem_filter]
  constructor
  · rintro ⟨d, ⟨hd, hs⟩, rfl⟩
    refine ⟨d, hd, ?_, rfl⟩
    cases h : says d s.current (takenIn s d) <;> simp_all [settleStep]
  · rintro ⟨d, hd, hs, rfl⟩
    exact ⟨d, ⟨hd, by simp [settleStep, hs]⟩, rfl⟩

-- A round throws nothing away: every copy there was is in each one left.
theorem aRoundLosesNothing (says : Says) (truthful : Truthful says) (devices : List Nat) (s after : State)
    (someone : devices ≠ []) (round : Round says devices s after) :
    ∀ old ∈ s.copies, ∀ new ∈ after.copies, Covers new.content old.content := by
  intro old hold new hnew
  by_cases none : writes says devices s = []
  · obtain ⟨d, hd⟩ := List.exists_mem_of_ne_nil _ someone
    obtain ⟨same, alone⟩ := round.quiet none
    have : new = s.current := by simpa [State.copies, same, alone] using hnew
    subst this
    have answered : says d s.current (takenIn s d) = false := by
      cases h : says d s.current (takenIn s d)
      · rfl
      · have := (mem_writes says devices s _).mpr ⟨d, hd, h, rfl⟩
        simp [none] at this
    exact Interleaving.covers_trans _ _ _ ((truthful _ _ _).mp answered) (takenIn_covers_copy s d old hold)
  · obtain ⟨d, _, _, rfl⟩ := (mem_writes says devices s new).mp ((round.lands none new).mp hnew)
    exact takenIn_covers_copy s d old hold

-- Why a device that had the named copy can give its name to the result: its
-- library holds all that copy had, and the result has all the library holds,
-- sent from here or answering for everything here.
theorem theNamePassesToACopyWithAllItHad (named library result : Content) (had : Covers library named)
    (answers : Covers result library) : Covers result named :=
  Interleaving.covers_trans _ _ _ answers had

-- Every device, and every copy, holds `all`.
structure Settled (devices : List Nat) (s : State) (all : Content) : Prop where
  copies : ∀ c ∈ s.copies, c.content = all
  libraries : ∀ d ∈ devices, s.library d = all

theorem settled_takenIn (devices : List Nat) (s : State) (all : Content) (h : Settled devices s all) (d : Nat)
    (hd : d ∈ devices) : takenIn s d = all := by
  refine covers_antisymm _ _ ?_ ?_
  · exact h.libraries d hd ▸ takenIn_covers_library s d
  · refine takenIn_least s d all (h.libraries d hd ▸ Interleaving.covers_refl _) fun c hc => ?_
    exact h.copies c hc ▸ Interleaving.covers_refl _

-- Then nobody writes, now or later, and no other copy is left.
theorem aSettledFolderStaysQuiet (says : Says) (truthful : Truthful says) (devices : List Nat) (s : State)
    (all : Content) (h : Settled devices s all) :
    writes says devices s = [] ∧ ∀ after, Round says devices s after →
      Settled devices after all ∧ after.current = s.current ∧ after.others = [] := by
  have quiet : writes says devices s = [] := by
    refine List.eq_nil_iff_forall_not_mem.mpr fun c hc => ?_
    obtain ⟨d, hd, more, _⟩ := (mem_writes says devices s c).mp hc
    have : says d s.current (takenIn s d) = false := (truthful _ _ _).mpr (by
      rw [settled_takenIn devices s all h d hd, h.copies s.current (List.mem_cons_self ..)]
      exact Interleaving.covers_refl _)
    simp [this] at more
  refine ⟨quiet, fun after round => ?_⟩
  obtain ⟨same, alone⟩ := round.quiet quiet
  refine ⟨⟨fun c hc => ?_, fun d hd => ?_⟩, same, alone⟩
  · have : c = s.current := by simpa [State.copies, same, alone] using hc
    exact this ▸ h.copies _ (List.mem_cons_self ..)
  · rw [round.libraries d hd, settled_takenIn devices s all h d hd]

-- All that any device or any copy held.
def everything (devices : List Nat) (s : State) : Content :=
  union (devices.map s.library ++ s.copies.map (·.content))

theorem everything_covers_takenIn (devices : List Nat) (s : State) (d : Nat) (hd : d ∈ devices) :
    Covers (everything devices s) (takenIn s d) :=
  takenIn_least s d _ (union_covers _ _ (List.mem_append_left _ (List.mem_map_of_mem hd)))
    fun _ hc => union_covers _ _ (List.mem_append_right _ (List.mem_map_of_mem (f := (·.content)) hc))

-- Where each library already holds everything, a round leaves it settled.
theorem oneMoreRoundSettles (says : Says) (truthful : Truthful says) (devices : List Nat) (someone : devices ≠ [])
    (s after : State) (all : Content) (holds : ∀ d ∈ devices, takenIn s d = all) (round : Round says devices s after) :
    Settled devices after all := by
  refine ⟨fun c hc => ?_, fun d hd => by rw [round.libraries d hd, holds d hd]⟩
  by_cases none : writes says devices s = []
  · obtain ⟨d, hd⟩ := List.exists_mem_of_ne_nil _ someone
    obtain ⟨same, alone⟩ := round.quiet none
    have : c = s.current := by simpa [State.copies, same, alone] using hc
    subst this
    have answered : says d s.current (takenIn s d) = false := by
      cases h : says d s.current (takenIn s d)
      · rfl
      · have := (mem_writes says devices s _).mpr ⟨d, hd, h, rfl⟩
        simp [none] at this
    have covers := (truthful _ _ _).mp answered
    rw [holds d hd] at covers
    exact covers_antisymm _ _ covers (holds d hd ▸ takenIn_covers_copy s d s.current (List.mem_cons_self ..))
  · obtain ⟨d, hd, _, rfl⟩ := (mem_writes says devices s c).mp ((round.lands none c).mp hc)
    exact holds d hd

-- Saves made at once are each in a copy, so one round has them all, and the
-- next writes nothing.
theorem savesMadeAtOnceTakeOneRound (says : Says) (truthful : Truthful says) (devices : List Nat)
    (someone : devices ≠ []) (s after : State) (sent : ∀ d ∈ devices, ∃ c ∈ s.copies, c.content = s.library d)
    (round : Round says devices s after) :
    Settled devices after (everything devices s) ∧ writes says devices after = [] := by
  have settled := oneMoreRoundSettles says truthful devices someone s after (everything devices s) (fun d hd => by
    refine covers_antisymm _ _ (union_least _ _ fun c hc => ?_) (everything_covers_takenIn devices s d hd)
    rcases List.mem_append.mp hc with hc | hc
    · obtain ⟨other, ho, rfl⟩ := List.mem_map.mp hc
      obtain ⟨copy, hm, same⟩ := sent other ho
      exact same ▸ takenIn_covers_copy s d copy hm
    · obtain ⟨copy, hm, rfl⟩ := List.mem_map.mp hc
      exact takenIn_covers_copy s d copy hm) round
  exact ⟨settled, (aSettledFolderStaysQuiet says truthful devices after _ settled).1⟩

-- With more in a library than any copy has, as an edit not yet sent, it takes
-- a second. However many devices settle, and whichever file iCloud puts at the
-- path, they all end with everything, and then stop writing.
theorem settlingAtOnceEnds (says : Says) (truthful : Truthful says) (devices : List Nat) (someone : devices ≠ [])
    (s one two : State) (first : Round says devices s one) (second : Round says devices one two) :
    Settled devices two (everything devices s) ∧ writes says devices two = [] := by
  have settled := oneMoreRoundSettles says truthful devices someone one two (everything devices s) (fun d hd => by
    have mine : Covers (takenIn one d) (takenIn s d) := first.libraries d hd ▸ takenIn_covers_library one d
    have theirs : ∀ e ∈ devices, Covers (takenIn one d) (takenIn s e) := by
      intro e he
      by_cases more : says e s.current (takenIn s e) = true
      · have wrote := (mem_writes says devices s _).mpr ⟨e, he, more, rfl⟩
        have landed := (first.lands (List.ne_nil_of_mem wrote) _).mpr wrote
        exact takenIn_covers_copy one d _ landed
      · have covers := (truthful _ _ _).mp (Bool.eq_false_iff.mpr more)
        exact Interleaving.covers_trans _ _ _ mine (Interleaving.covers_trans _ _ _
          (takenIn_covers_copy s d s.current (List.mem_cons_self ..)) covers)
    refine covers_antisymm _ _ (union_least _ _ fun c hc => ?_)
      (takenIn_least one d _ (first.libraries d hd ▸ everything_covers_takenIn devices s d hd) fun c hc => ?_)
    · rcases List.mem_append.mp hc with hc | hc
      · obtain ⟨e, he, rfl⟩ := List.mem_map.mp hc
        exact Interleaving.covers_trans _ _ _ (theirs e he) (takenIn_covers_library s e)
      · obtain ⟨copy, hm, rfl⟩ := List.mem_map.mp hc
        exact Interleaving.covers_trans _ _ _ mine (takenIn_covers_copy s d copy hm)
    · by_cases none : writes says devices s = []
      · obtain ⟨same, alone⟩ := first.quiet none
        have : c = s.current := by simpa [State.copies, same, alone] using hc
        exact this ▸ union_covers _ _ (List.mem_append_right _
          (List.mem_map_of_mem (f := fun c : Copy => c.content) (List.mem_cons_self ..)))
      · obtain ⟨e, he, _, rfl⟩ := (mem_writes says devices s c).mp ((first.lands none c).mp hc)
        exact everything_covers_takenIn devices s e he) second
  exact ⟨settled, (aSettledFolderStaysQuiet says truthful devices two _ settled).1⟩

theorem twoWritersLeaveAVersion (says : Says) (devices : List Nat) (s after : State) (d e : Nat) (apart : d ≠ e)
    (hd : d ∈ devices) (he : e ∈ devices) (dWrites : says d s.current (takenIn s d) = true)
    (eWrites : says e s.current (takenIn s e) = true) (round : Round says devices s after) : after.others ≠ [] := by
  intro alone
  have wroteD := (mem_writes says devices s _).mpr ⟨d, hd, dWrites, rfl⟩
  have wroteE := (mem_writes says devices s _).mpr ⟨e, he, eWrites, rfl⟩
  have lands := round.lands (List.ne_nil_of_mem wroteD)
  have atD := (lands _).mpr wroteD
  have atE := (lands _).mpr wroteE
  simp only [State.copies, alone, List.mem_singleton] at atD atE
  exact apart (congrArg Copy.writer (atD.trans atE.symm))

-- Resolving by writing the file again, whatever it has: two devices leave each
-- other a version every round, for ever.
theorem resolvingByRewritingNeverEnds (s after : State) (round : Round (fun _ _ _ => true) [0, 1] s after) :
    after.others ≠ [] :=
  twoWritersLeaveAVersion _ _ s after 0 1 (by decide) (by decide) (by decide) rfl rfl round

-- Writing wherever this device's file would have other bytes. Whoever wrote the
-- copy at the path is quiet, and of three devices the other two never are. Two
-- leave no version so, and don't show it (`ofTwoOnlyOneWrites`).
def byBytes : Says := fun device copy _ => copy.writer != device

theorem writingWhereBytesDifferNeverEnds (s after : State) (round : Round byBytes [0, 1, 2] s after) :
    after.others ≠ [] := by
  by_cases zero : s.current.writer = 0
  · exact twoWritersLeaveAVersion _ _ s after 1 2 (by decide) (by decide) (by decide)
      (by simp [byBytes, zero]) (by simp [byBytes, zero]) round
  · by_cases one : s.current.writer = 1
    · exact twoWritersLeaveAVersion _ _ s after 0 2 (by decide) (by decide) (by decide)
        (by simp [byBytes, one]) (by simp [byBytes, one]) round
    · exact twoWritersLeaveAVersion _ _ s after 0 1 (by decide) (by decide) (by decide)
        (by simp [byBytes, zero]) (by simp [byBytes, one]) round

-- Of two, only one writes.
theorem ofTwoOnlyOneWrites (s after : State) (round : Round byBytes [0, 1] s after) (wrote : s.current.writer = 0) :
    ∀ c ∈ after.copies, c.writer = 1 := by
  intro c hc
  have writes1 := (mem_writes byBytes [0, 1] s _).mpr ⟨1, by decide, by simp [byBytes, wrote], rfl⟩
  obtain ⟨d, hd, more, rfl⟩ := (mem_writes byBytes [0, 1] s c).mp ((round.lands (List.ne_nil_of_mem writes1) c).mp hc)
  rcases List.mem_cons.mp hd with rfl | hd
  · simp [byBytes, wrote] at more
  · simpa using hd

end Settling

/-! ### Copies written at once

iCloud keeps a losing write as a conflict version instead of refusing it, so
the settings bundle can come back as a current copy with others beside it.
`LampSyncSettingsStore.update` folds each version in, then writes over the
current copy and resolves exactly the versions it merged, if they are all
still there. -/

-- Nothing at the bundle path: a marker an earlier sync left, or any file in a
-- kind folder, means nobody has migrated this library yet. A folder the Mac
-- keeps holds its files loose with no archive, so absence alone says nothing.
def emptyBundlePath (marker content : Bool) : Bool := marker || content

theorem onlyAnEmptyLibraryIsNew (marker content : Bool) :
    emptyBundlePath marker content = false ↔ marker = false ∧ content = false := by
  cases marker <;> cases content <;> simp [emptyBundlePath]

inductive BundleRead where
  | bundle | fresh | notMigrated
  deriving DecidableEq, Repr

-- What `read` answers: the bundle where there is one, whatever else is there;
-- otherwise new, or an earlier library nobody has migrated.
def bundleRead (bundle marker content : Bool) : BundleRead :=
  if bundle then .bundle
  else if emptyBundlePath marker content then .notMigrated else .fresh

-- A fresh library's pass that wrote its files before the bundle would find
-- its own files at the next read, and call the library an earlier one: it
-- could never finish. So `readOrClaim` writes an empty bundle first.
theorem uploadingFirstLocksAFreshLibraryOut : bundleRead false false true = .notMigrated := rfl

-- Once the path is claimed, no file written after changes what a read finds.
theorem claimingFirstNeverMeetsItsOwnFiles (marker content : Bool) :
    bundleRead true marker content = .bundle := rfl

-- What a pass finds in a sync folder on this device, nil where it stops. The
-- folder can be gone with its disk or with iCloud Drive, and be back later.
-- Only what a missing one is read as is decided here: that no write makes it
-- again afterwards is the folder store's to keep, and tests hold it.
def folderBundleRead (folder synced bundle marker content : Bool) : Option BundleRead :=
  if folder then some (bundleRead bundle marker content)
  else if synced then none else some .fresh

-- Read as new, it would be made again and sent everything, and what waited to
-- be sent would be settled against the copy, not the library that comes back.
theorem aMissingFolderIsNeverANewLibrary (bundle marker content : Bool) :
    folderBundleRead false true bundle marker content = none := rfl

theorem aFirstSyncMayMakeItsFolder (bundle marker content : Bool) :
    folderBundleRead false false bundle marker content = some .fresh := rfl

inductive EarlierLibrary where
  | mac | phone
  deriving DecidableEq, Repr

-- Who kept a library nobody has migrated. The Mac's marks win: its files are
-- a backup's layout, and only its migration can move them. The phone's
-- files are already the per-file layout.
def earlierLibrary (mac phone content : Bool) : Option EarlierLibrary :=
  if mac then some .mac else if phone || content then some .phone else none

-- The same libraries count as earlier as under the empty-path rule.
theorem earlierLibraryIsTheEmptyPathRule (mac phone content : Bool) :
    (earlierLibrary mac phone content).isSome = emptyBundlePath (mac || phone) content := by
  cases mac <;> cases phone <;> cases content <;> rfl

-- Whether a pass may write the first bundle: in a new library always; in one
-- only the phone kept, when migrating it; in one the Mac kept, never.
def mayClaim (migratingPhone : Bool) : Option EarlierLibrary → Bool
  | none => true
  | some .phone => migratingPhone
  | some .mac => false

theorem thePhoneNeverClaimsAMacLibrary (migrating phone content : Bool) :
    mayClaim migrating (earlierLibrary true phone content) = false := by
  simp [earlierLibrary, mayClaim]

-- What an archive's entries can be. The phone's archive holds only settings:
-- its settings database, the legacy manifest beside it, the shared
-- preferences, and the empty portable manifest every new archive starts with.
inductive ArchiveEntry where
  | phoneSettings | legacyManifest | preferences | portableManifest | macSettings | module
  deriving DecidableEq, Repr

def isPhoneEntry : ArchiveEntry → Bool
  | .phoneSettings | .legacyManifest | .preferences | .portableManifest => true
  | .macSettings | .module => false

-- Who wrote an archive: the phone, if it holds nothing but settings.
def archiveKeeper (entries : List ArchiveEntry) : EarlierLibrary :=
  if entries.all isPhoneEntry then .phone else .mac

theorem anArchiveWithAModuleIsTheMacs (entries : List ArchiveEntry) (h : .module ∈ entries) :
    archiveKeeper entries = .mac := by
  have : entries.all isPhoneEntry = false := by
    rw [List.all_eq_false]; exact ⟨.module, h, by simp [isPhoneEntry]⟩
  simp [archiveKeeper, this]

theorem theMacsSettingsMarkItsArchive (entries : List ArchiveEntry) (h : .macSettings ∈ entries) :
    archiveKeeper entries = .mac := by
  have : entries.all isPhoneEntry = false := by
    rw [List.all_eq_false]; exact ⟨.macSettings, h, by simp [isPhoneEntry]⟩
  simp [archiveKeeper, this]

-- Any entry a phone never writes settles an archive as the Mac's, however
-- few of its entries were read: so the start of a library-sized archive is
-- enough to judge it, whatever order its entries' fields came in.
theorem anEntryThePhoneNeverWritesSettlesIt (entries : List ArchiveEntry) (e : ArchiveEntry)
    (he : e ∈ entries) (h : isPhoneEntry e = false) : archiveKeeper entries = .mac := by
  have : entries.all isPhoneEntry = false := by
    rw [List.all_eq_false]; exact ⟨e, he, by simp [h]⟩
  simp [archiveKeeper, this]

-- An ordinary pass never claims an earlier library, so only a migration the
-- person agreed to moves one.
theorem anOrdinaryPassClaimsOnlyANewLibrary (mac phone content : Bool)
    (h : mayClaim false (earlierLibrary mac phone content) = true) :
    emptyBundlePath (mac || phone) content = false := by
  cases mac <;> cases phone <;> cases content <;> simp_all [earlierLibrary, mayClaim, emptyBundlePath]

-- Only a bundle this client reads is merged, a format-3 one read moved to
-- format 4 as the copy beside it was. Anything else stops the update:
-- merging it is impossible, and dropping it loses another device's write.
def versionMerges (c : BundleContents) : Bool := c == .bundle || c == .formatThree

theorem anArchiveVersionIsNeverMerged (n : Nat) (h : archiveReaderAccepts n = true) :
    versionMerges (bundlePathHolds (.version n)) = false := by
  rw [anArchiveIsNeverReadAsTheBundle n h]; decide

theorem aNewerVersionIsNeverMerged (n : Nat) : versionMerges (.newer n) = false := by
  simp [versionMerges]

inductive SettingsWrite where
  | needsMerge | resolve | create | replace | nothing
  deriving DecidableEq, Repr

-- What `update` writes once `change` has run.
def settingsWrite (current versions merges changed : Bool) : SettingsWrite :=
  if versions then (if merges then .resolve else .needsMerge)
  else if !current then .create
  else if changed then .replace else .nothing

-- A version is merged and resolved by the write, or it stops the update. It
-- is never dropped unmerged, and never left behind by a write.
theorem aVersionIsMergedOrStops (current merges changed : Bool) :
    settingsWrite current true merges changed = (if merges then .resolve else .needsMerge) := by
  simp [settingsWrite]

-- Merged versions are written even when the merge changed nothing, or they
-- would stay, and every check after would find them again.
theorem mergedVersionsAreAlwaysResolved (current changed : Bool) :
    settingsWrite current true true changed = .resolve := by
  simp [settingsWrite]

theorem nothingIsWrittenOnlyOverAnUnchangedCopy (current versions merges changed : Bool)
    (h : settingsWrite current versions merges changed = .nothing) :
    current = true ∧ versions = false ∧ changed = false := by
  cases current <;> cases versions <;> cases merges <;> cases changed <;> simp_all [settingsWrite]

/-! The shared preferences join field by field. Each field carries when it was
set, always later than the field it replaced, and its revision, and the
later stamp wins. Without the time, one device's edit and the other's
unchanged value look the same, since there is no base: the device that lost
the write has recorded its own write as one. -/

-- When a field is set: now, but never before the field it replaces.
def preferenceStamp (now : Nat) (replaced : Option Nat) : Nat :=
  match replaced with
  | none => now
  | some t => max now (t + 1)

def preferenceJoin (a b : Stamp) : Stamp := laterStamp a b

-- The later edit survives whichever copy the store kept as current.
theorem aLaterEditSurvivesEitherWay (edit other : Stamp) (h : stampLE other edit) :
    preferenceJoin edit other = edit ∧ preferenceJoin other edit = edit := by
  have h1 : laterStamp other edit = edit := by simp [laterStamp, h]
  exact ⟨by rw [preferenceJoin, laterStamp_comm]; exact h1, h1⟩

-- So a field set on another device's value beats it, even with a clock
-- behind that device's.
theorem aSetFieldBeatsWhatItReplaced (now t r r' : Nat) :
    preferenceJoin (some t, some r) (some (preferenceStamp now (some t)), some r')
      = (some (preferenceStamp now (some t)), some r') :=
  (aLaterEditSurvivesEitherWay _ _ (by unfold stampLE; simp [optKey, preferenceStamp]; omega)).2

-- With decks off, join the versions' deletion stamps per deck, and those a
-- client recorded in its own mirror of the decks. Swift keeps the current
-- ledger's bytes (or its absence) if no deck advances.
theorem deckDeletionAdvances (current incoming : Option Nat) :
    later current incoming ≠ current ↔ optKey current < optKey incoming := by
  cases current <;> cases incoming <;> simp [later, optKey] <;> omega

-- One copy of the bundle, reduced to a path's manifest entry, a preference
-- field, and an app's own settings, which are opaque to core.
structure BundleCopy where
  entry : ManifestEntry
  preference : Stamp
  own : Nat
  deriving DecidableEq, Repr

-- `LampSyncSettingsBundle.merge(version:)`: joins what core can join, and
-- keeps the current copy's own settings for the app to merge.
def mergeVersion (current version : BundleCopy) : BundleCopy :=
  { entry := mergeManifestEntry current.entry version.entry,
    preference := preferenceJoin current.preference version.preference,
    own := current.own }

theorem versionMergeIgnoresWhichCopyIsCurrent (a b : BundleCopy) :
    (mergeVersion a b).entry = (mergeVersion b a).entry
      ∧ (mergeVersion a b).preference = (mergeVersion b a).preference
      ∧ (mergeVersion a b).own = a.own := by
  simp [mergeVersion, preferenceJoin, mergeManifestEntry_comm, laterStamp_comm]

-- Several versions fold to the same joined parts in any order.
theorem versionsFoldInAnyOrder (a b c : BundleCopy) :
    (mergeVersion (mergeVersion a b) c).entry = (mergeVersion (mergeVersion a c) b).entry
      ∧ (mergeVersion (mergeVersion a b) c).preference
          = (mergeVersion (mergeVersion a c) b).preference := by
  simp only [mergeVersion, preferenceJoin]
  constructor
  · rw [mergeManifestEntry_assoc, mergeManifestEntry_comm b.entry, ← mergeManifestEntry_assoc]
  · rw [laterStamp_assoc, laterStamp_comm b.preference, ← laterStamp_assoc]

-- The current copy with each of its versions merged in, in the order the
-- store lists them: what a client prepares its merge from, and what the
-- update changes.
def foldVersions (current : BundleCopy) (versions : List BundleCopy) : BundleCopy :=
  versions.foldl mergeVersion current

-- Whether what a client prepared from is what the update merged. If it isn't,
-- the client prepares again.
def preparationStands (prepared merged : BundleCopy) : Bool := prepared == merged

-- With the same copies there, the first comparison passes.
theorem aPreparationFromTheFoldStands (current : BundleCopy) (versions : List BundleCopy) :
    preparationStands (foldVersions current versions) (foldVersions current versions) = true := by
  simp [preparationStands]

-- Prepared from the current copy alone, a run would never finish beside a
-- version that adds something, however often it prepared.
theorem theCurrentCopyAloneNeverStands (current version : BundleCopy)
    (h : mergeVersion current version ≠ current) :
    preparationStands current (foldVersions current [version]) = false := by
  simpa [preparationStands, foldVersions] using Ne.symm h

inductive CopiesStep where
  | pass | merge | stop
  deriving DecidableEq, Repr

-- What a run does next. Before the pass it merges the versions in a write of
-- their own. In the pass, which read the bundle without them, it ends. A
-- client that began to merge ends too, since its part prepares for one write.
def copiesStep (versions inPass client began : Bool) : CopiesStep :=
  if inPass then (if versions then .stop else .pass)
  else if versions then .merge
  else if client && began then .stop else .pass

-- The library is never synced beside a version.
theorem thePassRunsOnlyFromOneBundle (versions inPass client began : Bool)
    (h : copiesStep versions inPass client began = .pass) : versions = false := by
  cases versions <;> cases inPass <;> cases client <;> cases began <;> simp_all [copiesStep]

theorem aMergeComesOnlyBeforeThePass (versions inPass client began : Bool)
    (h : copiesStep versions inPass client began = .merge) : inPass = false := by
  cases versions <;> cases inPass <;> cases client <;> cases began <;> simp_all [copiesStep]

inductive CopyMerge where
  | merges | unreadable | twoSpellings | needsThePhone
  deriving DecidableEq, Repr

-- Whether a version may be merged and resolved. `unreadableLedger` is one the
-- version has that the merged copy doesn't hold as it is, where either can't
-- be read. `twoSpellings` is a name both hold, equal as text and not by its
-- bytes, other than a path where both record the same deletion
-- (`respellingStops`).
def copyMerge (client settingsDiffer unreadableLedger twoSpellings : Bool) : CopyMerge :=
  if unreadableLedger then .unreadable
  else if twoSpellings then .twoSpellings
  else if settingsDiffer && !client then .needsThePhone else .merges

-- Only a version that raises none of these is merged.
theorem aMergedCopyLosesNothing (client settingsDiffer unreadableLedger twoSpellings : Bool)
    (h : copyMerge client settingsDiffer unreadableLedger twoSpellings = .merges) :
    unreadableLedger = false ∧ twoSpellings = false ∧ (client = true ∨ settingsDiffer = false) := by
  cases client <;> cases settingsDiffer <;> cases unreadableLedger <;> cases twoSpellings <;>
    simp_all [copyMerge]

/-! ### A write the server took

A server can take a write and still answer the next reads with what it held
before, as the user's Synology does after a PUT that names no revision.
`LampSyncConditionalWrite.write` keeps "taken but not yet shown back" apart
from "refused": a loop that retried on the first as on the second would
retry against a server still showing the old revision, and be refused for
real, though its write was there all along. -/

inductive WriteOutcome where
  | written (r : Nat) | writtenUnconfirmed | refused
  deriving DecidableEq, Repr

-- Each read-back is the digest and revision of the body the server showed,
-- or none for nothing there. Only the bytes sent confirm the write.
def confirmReadBacks (sent : Nat) : List (Option (Nat × Nat)) → WriteOutcome
  | [] => .writtenUnconfirmed
  | some (d, r) :: rest => if d = sent then .written r else confirmReadBacks sent rest
  | none :: rest => confirmReadBacks sent rest

def writeOutcome (accepted : Bool) (sent : Nat) (readBacks : List (Option (Nat × Nat))) : WriteOutcome :=
  if accepted then confirmReadBacks sent readBacks else .refused

theorem confirmReadBacksNeverRefuses (sent : Nat) (readBacks : List (Option (Nat × Nat))) :
    confirmReadBacks sent readBacks ≠ .refused := by
  induction readBacks with
  | nil => simp [confirmReadBacks]
  | cons b rest ih =>
    rcases b with _ | ⟨d, r⟩
    · simpa [confirmReadBacks] using ih
    · unfold confirmReadBacks; split
      · simp
      · exact ih

-- A write the server took is never a refusal, however long it lags.
theorem anAcceptedWriteIsNeverRefused (sent : Nat) (readBacks : List (Option (Nat × Nat))) :
    writeOutcome true sent readBacks ≠ .refused := by
  simpa [writeOutcome] using confirmReadBacksNeverRefuses sent readBacks

-- A revision is named only from a read-back of the bytes sent.
theorem aWriteIsNamedOnlyByItsOwnBytes (sent r : Nat) (readBacks : List (Option (Nat × Nat)))
    (h : confirmReadBacks sent readBacks = .written r) : some (sent, r) ∈ readBacks := by
  induction readBacks with
  | nil => simp [confirmReadBacks] at h
  | cons b rest ih =>
    rcases b with _ | ⟨d, r'⟩
    · simp [confirmReadBacks] at h; exact List.mem_cons_of_mem _ (ih h)
    · unfold confirmReadBacks at h; split at h
      · rename_i hd; cases h; subst hd; exact List.mem_cons_self
      · exact List.mem_cons_of_mem _ (ih h)

/-! ### Bundle format 4

Format 4 renames writing in the per-file layout: `Devotionals/` becomes
`Writing/`, `DevotionalMedia/` becomes `WritingMedia/`, and the writing
collection's ID `devotionals` becomes `writing`, in its file name and in its
media's folder. Every other path stays. The first format-4 client to read a
format-3 bundle copies what the manifest holds to the new paths, then writes
the bundle as format 4 with its manifest re-keyed, under the revision it read.
Nothing old is deleted; a format-3 client stops at format 4
(`aFormatThreeClientStopsAtFormatFour`). -/

-- A writing module's ID in format 3: the collection (`devotionals`), a module
-- whose ID is `writing`, which is what format 4 calls the collection, or any
-- other.
inductive FormatThreeID where
  | collection | calledWriting | other (n : Nat)
  deriving DecidableEq, Repr

inductive FormatFourID where
  | writing | other (n : Nat)
  deriving DecidableEq, Repr

-- A path by what it holds: a writing module or a writing's media file, or
-- anything else, which both layouts hold alike.
-- A file in one of the Mac's writing workspaces, `Workspaces/Devotionals/…`
-- in format 3 and `Workspaces/Writing/…` in format 4, moves too.
inductive FormatThreePath where
  | writingModule (id : FormatThreeID)
  | writingMedia (id : FormatThreeID) (file : Nat)
  | writingWorkspace (file : Nat)
  | elsewhere (n : Nat)
  deriving DecidableEq, Repr

inductive FormatFourPath where
  | writingModule (id : FormatFourID)
  | writingMedia (id : FormatFourID) (file : Nat)
  | writingWorkspace (file : Nat)
  | elsewhere (n : Nat)
  deriving DecidableEq, Repr

-- A module whose ID is already `writing` is not carried: its new path is the
-- collection's. It stays at its old path.
def formatFourID : FormatThreeID → Option FormatFourID
  | .collection => some .writing
  | .calledWriting => none
  | .other n => some (.other n)

def formatFourPath : FormatThreePath → Option FormatFourPath
  | .writingModule id => (formatFourID id).map .writingModule
  | .writingMedia id file => (formatFourID id).map (.writingMedia · file)
  | .writingWorkspace file => some (.writingWorkspace file)
  | .elsewhere n => some (.elsewhere n)

-- Only writing moves.
theorem everythingElseStays (n : Nat) : formatFourPath (.elsewhere n) = some (.elsewhere n) := rfl

theorem aModuleCalledWritingIsNotCarried (f : Nat) :
    formatFourPath (.writingModule .calledWriting) = none
      ∧ formatFourPath (.writingMedia .calledWriting f) = none := ⟨rfl, rfl⟩

def isWritingModule3 : FormatThreePath → Bool
  | .writingModule _ => true | _ => false

def isWritingModule4 : FormatFourPath → Bool
  | .writingModule _ => true | _ => false

-- A module moves as a module and media as media, so a pass plans it as the
-- kind it was.
theorem theRenameKeepsTheKind (p : FormatThreePath) (q : FormatFourPath)
    (h : formatFourPath p = some q) : isWritingModule3 p = isWritingModule4 q := by
  cases p with
  | writingModule i => cases i <;> simp [formatFourPath, formatFourID] at h <;> subst h <;> rfl
  | writingMedia i f => cases i <;> simp [formatFourPath, formatFourID] at h <;> subst h <;> rfl
  | writingWorkspace f => simp [formatFourPath] at h; subst h; rfl
  | elsewhere n => simp [formatFourPath] at h; subst h; rfl

-- The path a format-4 path was moved from: the collection's for `writing`.
-- Late arrivals are looked for there.
def formatThreeOf : FormatFourPath → FormatThreePath
  | .writingModule .writing => .writingModule .collection
  | .writingModule (.other n) => .writingModule (.other n)
  | .writingMedia .writing f => .writingMedia .collection f
  | .writingMedia (.other n) f => .writingMedia (.other n) f
  | .writingWorkspace f => .writingWorkspace f
  | .elsewhere n => .elsewhere n

theorem formatThreeOfUndoesTheRename (p : FormatThreePath) (q : FormatFourPath)
    (h : formatFourPath p = some q) : formatThreeOf q = p := by
  cases p with
  | writingModule i => cases i <;> simp [formatFourPath, formatFourID] at h <;> subst h <;> rfl
  | writingMedia i f => cases i <;> simp [formatFourPath, formatFourID] at h <;> subst h <;> rfl
  | writingWorkspace f => simp [formatFourPath] at h; subst h; rfl
  | elsewhere n => simp [formatFourPath] at h; subst h; rfl

-- No two paths land on one, so no entry, and no file, is merged into another.
theorem theRenameIsOneToOne (a b : FormatThreePath) (q : FormatFourPath)
    (ha : formatFourPath a = some q) (hb : formatFourPath b = some q) : a = b := by
  rw [← formatThreeOfUndoesTheRename a q ha, ← formatThreeOfUndoesTheRename b q hb]

-- One manifest entry moved. A renamed entry keeps its times. Its revisions were
-- the old path's: a member takes the revision of the copy the move made, and a
-- tombstone keeps none, so it deletes whatever copy turns up at the new path,
-- one an earlier attempt of the move made among them. A copy put back after
-- the deletion and carried is adopted at `now`, after the deletion.
def formatFourEntry (e : ManifestEntry) (renamed putBack : Bool) (copied : Option Nat) (now : Nat) :
    ManifestEntry :=
  if !renamed then e
  else if entryIsMember e then ⟨e.presentSince, copied, e.deletedAt, none⟩
  else if putBack && copied.isSome then
    ⟨some (max now ((max (e.presentSince.getD 0) (e.deletedAt.getD 0)) + 1)), copied, e.deletedAt, none⟩
  else ⟨e.presentSince, none, e.deletedAt, none⟩

-- What was a member still is, and what was deleted is still deleted, unless
-- a copy was put back after the deletion.
theorem theMoveKeepsMembership (e : ManifestEntry) (renamed : Bool) (copied : Option Nat) (now : Nat) :
    entryIsMember (formatFourEntry e renamed false copied now) = entryIsMember e := by
  unfold formatFourEntry
  cases renamed <;> simp
  split <;> simp_all [entryIsMember]

-- A moved tombstone deletes whatever copy turns up at the new path.
theorem aMovedTombstoneDeletesAnyCopy (e : ManifestEntry) (copied : Option Nat) (now r : Nat)
    (h : entryIsMember e = false) :
    deletesRevision (formatFourEntry e true false copied now) r = true := by
  simp [formatFourEntry, h, deletesRevision]

-- A copy put back after its deletion, and carried, is a member at the new path.
theorem aCopyPutBackIsAdoptedByTheMove (e : ManifestEntry) (c now : Nat) (h : entryIsMember e = false) :
    entryIsMember (formatFourEntry e true true (some c) now) = true := by
  have moved : formatFourEntry e true true (some c) now =
      ⟨some (max now ((max (e.presentSince.getD 0) (e.deletedAt.getD 0)) + 1)), some c, e.deletedAt, none⟩ := by
    simp [formatFourEntry, h]
  rw [moved]
  unfold entryIsMember
  cases hd : e.deletedAt with
  | none => simp
  | some d => simp; omega

-- A path the move leaves alone keeps everything.
theorem anUnmovedEntryIsUntouched (e : ManifestEntry) (putBack : Bool) (copied : Option Nat) (now : Nat) :
    formatFourEntry e false putBack copied now = e := by simp [formatFourEntry]

-- A file both sides were planned to have changed, once the server's copy is
-- fetched: the copy held here, what this client last uploaded, or something
-- else. Only the last is merged.
--
-- `repeatsUnmerged` (`repeatsUnmergedRows`): the copy held here repeats the
-- server's own rows for writings that wait here (`publishedWritingRow`), read
-- from a version never merged. It can then be the server's to the byte while
-- another device's save in it is still unseen, so being the same is no
-- agreement.
inductive FetchedForMerge where
  | inStep | ours | merge
  deriving DecidableEq, Repr

-- `unanswered` is what this client sent since, of which it never heard: only
-- a deck has any. `repeatsUnmerged` says the file held repeats rows it never
-- merged: only one of notes or writings does. A copy equal to the one held is
-- judged first, by that alone, whoever sent it.
def fetchedForMerge (fetched : Option Nat) (held lastUpload : Option Nat) (unanswered : List Nat)
    (repeatsUnmerged : Bool := false) : FetchedForMerge :=
  match fetched with
  | none => .merge
  | some f =>
    if held = some f then (if repeatsUnmerged then .merge else .inStep)
    else if lastUpload = some f ∨ f ∈ unanswered then .ours else .merge

-- The server's copy being what this client last uploaded means nothing changed
-- there, so a change here is never merged with its own past.
theorem aServerCopyThisClientUploadedIsNeverMergedOver (f : Nat) (held : Option Nat)
    (unanswered : List Nat) (h : held ≠ some f) : fetchedForMerge (some f) held (some f) unanswered = .ours := by
  simp [fetchedForMerge, h]

-- Nor does its being one this client sent and never heard was taken.
theorem anUnansweredUploadIsNeverMergedOver (f : Nat) (held lastUpload : Option Nat) (unanswered : List Nat)
    (sent : f ∈ unanswered) (h : held ≠ some f) : fetchedForMerge (some f) held lastUpload unanswered = .ours := by
  simp [fetchedForMerge, h, sent]

-- And a copy changed elsewhere is merged, never written over.
theorem aCopyChangedElsewhereIsMerged (f : Nat) (held lastUpload : Option Nat) (unanswered : List Nat)
    (h1 : held ≠ some f) (h2 : lastUpload ≠ some f) (h3 : f ∉ unanswered) :
    fetchedForMerge (some f) held lastUpload unanswered = .merge := by
  simp [fetchedForMerge, h1, h2, h3]

-- Whether a copy here differs from what the server is known to have been
-- sent. Put back to the last upload it still does where others went since
-- with no answer, as the server may hold one of those.
def changedSinceUpload (held : Nat) (lastUpload : Option Nat) (unanswered : List Nat) : Bool :=
  lastUpload ≠ some held || unanswered.any (· ≠ held)

-- So whatever unanswered upload the server took, the copy here that differs
-- from it is planned as a change and goes up, never replaced by it.
theorem aCopyPutBackGoesUp (held sent : Nat) (lastUpload : Option Nat) (unanswered : List Nat)
    (there : sent ∈ unanswered) (h : sent ≠ held) :
    changedSinceUpload held lastUpload unanswered = true
      ∧ fetchedForMerge (some sent) (some held) lastUpload unanswered = .ours := by
  refine ⟨?_, ?_⟩
  · simp only [changedSinceUpload, Bool.or_eq_true, List.any_eq_true]
    exact .inr ⟨sent, there, by simpa using h⟩
  · simp [fetchedForMerge, there, Ne.symm h]

-- Nor is a version agreed because this client repeated it.
theorem aRepeatedVersionIsMergedNotAgreed (f : Nat) (lastUpload read agreed : Option Nat) (unanswered : List Nat)
    (different : read ≠ agreed) :
    fetchedForMerge (some f) (some f) lastUpload unanswered (repeatsUnmergedRows true read agreed false) = .merge := by
  simp [fetchedForMerge, repeatsUnmergedRows, repeatsServerRows, different]

inductive FormatFourCopy where
  | write | keep | replace
  deriving DecidableEq, Repr

-- At a file's new path: write where nothing is; keep what is there when it is
-- the same; replace it when this move wrote it, or while the format-3 bundle
-- it read still stands on a server with one view of all its files, when no
-- device can have published there yet and what is there is a copy a move cut
-- short left; keep it otherwise. A folder iCloud fills file by file never
-- answers `stillAsRead`: it can hold a newer copy before the bundle.
def formatFourCopy (present same ours stillAsRead : Bool) : FormatFourCopy :=
  if !present then .write else if same || !(ours || stillAsRead) then .keep else .replace

-- Once the bundle has moved, the move never writes over a file it did not
-- write: another device may have published it since, newer than any copy.
theorem theMoveNeverWritesOverAnotherDevicesFile (same : Bool) :
    formatFourCopy true same false false = .keep := by
  cases same <;> rfl

-- And never keeps a copy of what the old path no longer holds, its own or
-- one a move cut short left, while it can tell that is what it is.
theorem theMoveReplacesAStaleCopy (ours stillAsRead : Bool) (h : (ours || stillAsRead) = true) :
    formatFourCopy true false ours stillAsRead = .replace := by
  simp [formatFourCopy, h]

inductive FormatFourMoveStep where
  | moved (r : Nat) | leftForTheUpdate | readAgain | unconfirmed
  deriving DecidableEq, Repr

-- After the copies, from whether iCloud holds versions of the bundle and
-- what became of the write under the revision read. With versions no write
-- lands until they are merged, so the moved bundle goes to the next update.
def formatFourMoveStep (versions : Bool) (outcome : WriteOutcome) : FormatFourMoveStep :=
  if versions then .leftForTheUpdate
  else match outcome with
    | .written r => .moved r
    | .writtenUnconfirmed => .unconfirmed
    | .refused => .readAgain

-- Another device wrote the bundle first: it is read again, and moved again
-- if it is still format 3, so its writes are carried too.
theorem aMoveRefusedIsReadAgain : formatFourMoveStep false .refused = .readAgain := rfl

theorem aMoveBesideVersionsIsLeftForTheUpdate (o : WriteOutcome) :
    formatFourMoveStep true o = .leftForTheUpdate := rfl

-- `update` writes a format-3 copy even when its change left the bundle as it
-- was, so the moved bundle lands.
def updateChanged (differs formatThree : Bool) : Bool := differs || formatThree

theorem aFormatThreeCopyIsAlwaysWritten (versions merges differs : Bool) :
    settingsWrite true versions merges (updateChanged differs true) ≠ .nothing := by
  cases versions <;> cases merges <;> simp [settingsWrite, updateChanged]

/-! ### The Mac's migration

The Mac moves a library it kept by writing the first bundle, carrying only
what lives nowhere else under the per-file layout: its settings, the phone's
settings, the shared preferences and both deletion ledgers. The library's
content it publishes from the library on its next pass, as every pass does;
files already in the per-file layout are adopted there. So it must have just
imported the library it moves, and it writes over that archive only. -/

-- What an entry of the archive or folder tree the Mac imported can be.
inductive ArchivePath where
  | macSettings | phoneSettings | preferences | personalLedger | deckLedger
  | legacyManifest | compatibilityManifest | portableManifest | seal | archiveIndex | hidden
  | retiredAlias | portableModule | study | writingDocument | media | workspaceFile | compatibleModule
  | perFile | unknown
  deriving DecidableEq, Repr

inductive EntryFate where
  | carried | republished | inPlace | dropped | unknown
  deriving DecidableEq, Repr

def entryFate : ArchivePath → EntryFate
  | .macSettings | .phoneSettings | .preferences | .personalLedger | .deckLedger => .carried
  | .legacyManifest | .compatibilityManifest | .portableManifest | .seal | .archiveIndex
  | .hidden | .retiredAlias => .dropped
  | .portableModule | .study | .writingDocument | .media | .workspaceFile
  | .compatibleModule => .republished
  | .perFile => .inPlace
  | .unknown => .unknown

-- Only the old layout's own bookkeeping is dropped, with the copy a retired
-- alias left (`Notes/bible-notes.lamp`, merged into `notes` long ago):
-- nothing a person made that lives nowhere else.
theorem onlyBookkeepingIsDropped (p : ArchivePath) (h : entryFate p = .dropped) :
    p = .legacyManifest ∨ p = .compatibilityManifest ∨ p = .portableManifest ∨ p = .seal
      ∨ p = .archiveIndex ∨ p = .hidden ∨ p = .retiredAlias := by
  cases p <;> simp_all [entryFate]

-- Every setting and ledger goes into the bundle: none is left to a pass that
-- would not know to carry it.
theorem everySettingAndLedgerIsCarried :
    [ArchivePath.macSettings, .phoneSettings, .preferences, .personalLedger, .deckLedger].all
      (entryFate · == .carried) = true := rfl

inductive MigrationStep where
  | alreadyMigrated | write (c : WriteCondition) | importAgain | notTheMacs
  deriving DecidableEq, Repr

-- One step of the migration, from whether a bundle is there, the archive
-- revision the Mac imported (none for a folder tree), the one there now,
-- and who kept the library.
def macMigrationStep (bundle : Bool) (imported current : Option Nat)
    (keeper : Option EarlierLibrary) : MigrationStep :=
  if bundle then .alreadyMigrated
  else match imported, current with
    | some i, some c =>
      if i = c then (if keeper = some .mac then .write (.ifRevision c) else .notTheMacs)
      else .importAgain
    | none, none => if keeper = some .mac then .write .ifAbsent else .notTheMacs
    | _, _ => .importAgain

-- It writes over an archive only at the revision the Mac imported.
theorem theMigrationWritesOnlyOverTheArchiveItImported
    (bundle : Bool) (imported current : Option Nat) (keeper : Option EarlierLibrary) (r : Nat)
    (h : macMigrationStep bundle imported current keeper = .write (.ifRevision r)) :
    imported = some r ∧ current = some r := by
  unfold macMigrationStep at h
  split at h
  · cases h
  · split at h
    · rename_i i c
      split at h
      · split at h
        · cases h; subst_vars; exact ⟨rfl, rfl⟩
        · cases h
      · cases h
    · split at h <;> cases h
    · cases h

-- It never moves a library the Mac did not keep.
theorem theMigrationMovesOnlyTheMacsLibrary
    (bundle : Bool) (imported current : Option Nat) (keeper : Option EarlierLibrary)
    (c : WriteCondition) (h : macMigrationStep bundle imported current keeper = .write c) :
    keeper = some .mac := by
  unfold macMigrationStep at h
  split at h
  · cases h
  · split at h
    · split at h
      · split at h
        · assumption
        · cases h
      · cases h
    · split at h
      · assumption
      · cases h
    · cases h

-- Run again once it has written, it writes nothing.
theorem aMigratedLibraryIsLeftAlone (imported current : Option Nat) (keeper : Option EarlierLibrary) :
    macMigrationStep true imported current keeper = .alreadyMigrated := rfl

/-! ### The pass engine's order

`LampSyncBundlePass` is one pass for both apps, and its substance is an
order: each step is decided elsewhere, but done in the wrong order each loses
data somewhere other than where the mistake is. A pass does a subset of the
steps below, always in this order. -/

inductive PassStep where
  | claim | receive | gather | download | merge | finishInstalling
  | holdBack | uploadMedia | uploadModule | deleteLocally | writeBundle | reap
  deriving DecidableEq, Repr

def PassStep.rank : PassStep → Nat
  | .claim => 0 | .receive => 1 | .gather => 2 | .download => 3 | .merge => 4
  | .finishInstalling => 5 | .holdBack => 6 | .uploadMedia => 7 | .uploadModule => 8
  | .deleteLocally => 9 | .writeBundle => 10 | .reap => 11

def passOrder : List PassStep :=
  [.claim, .receive, .gather, .download, .merge, .finishInstalling,
   .holdBack, .uploadMedia, .uploadModule, .deleteLocally, .writeBundle, .reap]

theorem passOrderIsRanked : passOrder.Pairwise (fun a b => a.rank < b.rank) := by decide

-- The work a plan hands a pass, one flag per kind.
structure PassWork where
  download : Bool
  merge : Bool
  uploadMedia : Bool
  uploadModule : Bool
  deleteLocally : Bool
  reap : Bool
  deriving DecidableEq, Repr

-- Here the merge flag models only merges that publish a module.
-- The bundle is written when something changes what it records: an upload
-- or a tombstone. A download or a local deletion records nothing new.
def PassWork.does (w : PassWork) : PassStep → Bool
  | .claim | .receive | .gather | .finishInstalling => true
  | .download => w.download
  | .merge => w.merge
  | .holdBack => w.merge || w.uploadMedia || w.uploadModule
  | .uploadMedia => w.uploadMedia
  | .uploadModule => w.uploadModule || w.merge
  | .deleteLocally => w.deleteLocally
  | .writeBundle => w.merge || w.uploadMedia || w.uploadModule || w.reap
  | .reap => w.reap

def passTrace (w : PassWork) : List PassStep := passOrder.filter w.does

-- Whatever the work, its steps keep the order: the bundle is claimed first;
-- what the bundle carries is applied before the library is gathered; what
-- came down is taken before anything goes up; media goes before the modules
-- that name it; the bundle is written after every upload and local deletion;
-- and bytes are reaped only after the bundle records their deletion.
theorem aPassKeepsTheOrder (w : PassWork) :
    (passTrace w).Pairwise (fun a b => a.rank < b.rank) :=
  passOrderIsRanked.filter _

theorem aPassStartsByClaimingTheBundle (w : PassWork) : (passTrace w).head? = some .claim := rfl

-- Together with the rank order, every upload follows the one gate.
theorem aPublishPassesTheGate (w : PassWork) :
    (PassStep.uploadMedia ∈ passTrace w ∨ PassStep.uploadModule ∈ passTrace w) →
      PassStep.holdBack ∈ passTrace w := by
  cases w with
  | mk d m um u l x => cases d <;> cases m <;> cases um <;> cases u <;> cases l <;> cases x <;> decide

-- A reap never happens without the bundle write that records it.
theorem aReapComesWithItsBundleWrite (w : PassWork) (h : PassStep.reap ∈ passTrace w) :
    PassStep.writeBundle ∈ passTrace w := by
  cases w with
  | mk d m um u l x => cases d <;> cases m <;> cases um <;> cases u <;> cases l <;> cases x <;>
      simp_all [passTrace, passOrder, PassWork.does, List.filter]

-- Never more than one bundle write in a pass. A Mac's run that first merges
-- versions of the bundle (`copiesStep`) makes two, the merge's and the pass's.
theorem oneBundleWriteAtMost (w : PassWork) : (passTrace w).count .writeBundle ≤ 1 := by
  cases w with
  | mk d m um u l x => cases d <;> cases m <;> cases um <;> cases u <;> cases l <;> cases x <;> decide

/-! ## Devices running the per-file pass

Two devices and the server, one path: the plan and the manifest both decide
path by path, so paths do not interact. A pass reads the bundle's entry and
the listing and plans with `filePlanAction`; it then acts — takes what came
down, merges, uploads conditioned on the revision it planned against,
deletes locally, makes one bundle update recording each write and adoption at
the pass's time and each tombstone at its deletion's time, and reaps
conditioned on the revision listed. Reading and acting are separate steps,
so the other device can act in between, and a write it beats is refused.

Content is a version: a later edit is a larger one, its save time, and a
merge keeps the later. Each device encodes content its own way, so the digest
a device records for a copy it took is its own export's, as the engine
records it: recording the downloaded bytes instead reads as a change on the
next pass, and two devices trade the file for ever
(`recordingTheDownloadedBytesNeverSettles`).

Assumed: an edit made while a deletion waits to be recorded cancels it, as
re-adding a removed module does; tombstones outlive the run, which is far
shorter than 180 days; the bundle update is one step, as its read-merge-retry
makes it.

Checked, not proved: every sequence of up to `bound` steps from an empty
library and from one both devices hold is run, followed by any pass still
under way and two rounds of passes, and each result is checked. Each check
prints a `SYSTEMCHECK` line with the runs made and the runs that failed; the
suite requires runs and no failures. -/

namespace FilePasses

inductive Who where | a | b
  deriving DecidableEq, Repr

def encode (who : Who) (content : Nat) : Nat :=
  2 * content + (if who = .a then 0 else 1)

-- `seen` is every edit the copy incorporates, for the checks only: the plan
-- never reads it.
structure Copy where
  content : Nat
  lastRevision : Option Nat
  recorded : Option Nat
  seen : List Nat
  deriving DecidableEq, Repr

structure Device where
  copy : Option Copy
  deletedHere : Option Nat
  -- A pass under way: what it planned, the revision listed, the copy it saw,
  -- and the manifest entry and queued deletion it read.
  plan : Option (PlanAction × Option Nat × Option Copy × ManifestEntry × Option Nat)
  -- The revision of the copy a queued deletion took, as the record keeps it.
  deletedRecord : Option Nat
  deriving DecidableEq, Repr

structure ServerFile where
  revision : Nat
  content : Nat
  writer : Who
  seen : List Nat
  deriving DecidableEq, Repr

-- `deletable`: whether a library deletes this path (`deleteTarget`). The
-- notes and writing collections are not, and a removal of one is never
-- recorded.
structure World where
  server : Option ServerFile
  entry : ManifestEntry
  a : Device
  b : Device
  clock : Nat
  deletable : Bool
  deriving DecidableEq, Repr

-- What a client reports and records, and whether a write that survives a
-- tombstone is stamped past it. The shipped behaviour is all three.
structure Policy where
  reportsSaves : Bool
  recordsOwnExport : Bool
  stampsPastTombstone : Bool
  deriving DecidableEq, Repr

def shipped : Policy := ⟨true, true, true⟩

def World.device (w : World) : Who → Device
  | .a => w.a
  | .b => w.b

def World.setDevice (w : World) : Who → Device → World
  | .a, d => { w with a := d }
  | .b, d => { w with b := d }

def held (p : Policy) (who : Who) (d : Device) : Option HeldFile :=
  d.copy.map fun c =>
    { changed := c.recorded != some (encode who c.content),
      lastRevision := c.lastRevision,
      savedAt := if p.reportsSaves then some c.content else none }

def entryOf (e : ManifestEntry) : Option ManifestEntry :=
  if e = emptyEntry then none else some e

def conditionHolds (server : Option ServerFile) : WriteCondition → Bool
  | .unconditional => true
  | .ifAbsent => server.isNone
  | .ifRevision r => server.map (·.revision) == some r

inductive Step where
  | edit (who : Who) | delete (who : Who) | read (who : Who) | act (who : Who)
  deriving DecidableEq, Repr

def edit (w : World) (who : Who) : World :=
  let d := w.device who
  let copy := match d.copy with
    | some c => { c with content := w.clock, seen := c.seen ++ [w.clock] }
    | none => ⟨w.clock, none, none, [w.clock]⟩
  let w' := w.setDevice who { d with copy := some copy, deletedHere := none }
  { w' with clock := w.clock + 1 }

def delete (w : World) (who : Who) : World :=
  let d := w.device who
  match d.copy with
  | none => w
  | some c =>
    let w' := w.setDevice who
      { d with copy := none, deletedHere := if w.deletable then some w.clock else none,
               deletedRecord := c.lastRevision }
    { w' with clock := w.clock + 1 }

-- A deletion made here is dated past the write of the copy it took, as the
-- pass dates one of a notes or writing module. A copy kept from a deletion
-- made on a faster clock was recorded after that, so later than this
-- device's own clock may say yet.
def read (p : Policy) (w : World) (who : Who) : World :=
  let d := w.device who
  let listed := w.server.map (·.revision)
  let member := if entryIsMember w.entry then Prod.mk <$> w.entry.presentSince <*> w.entry.revision else none
  let queued := d.deletedHere.map fun t =>
    queuedDeletionStamp .notes d.copy.isSome t member d.deletedRecord listed
  w.setDevice who
    { d with plan := some (filePlanAction .listed (entryOf w.entry) (held p who d) queued listed w.deletable
          (d.deletedHere.bind fun _ => d.deletedRecord) (apart := d.copy.any (·.recorded.isNone)),
        listed, d.copy, w.entry, d.deletedHere) }

-- Sends `content` if the server still satisfies `c`: the new revision, and
-- the revision it replaced, for the bundle update.
def send (w : World) (who : Who) (content : Nat) (seen : List Nat) (c : WriteCondition) :
    World × Option (Nat × Option Nat) :=
  if conditionHolds w.server c then
    let previous := w.server.map (·.revision)
    let d := w.device who
    let w' := w.setDevice who { d with copy := some ⟨content, some w.clock, some (encode who content), seen⟩ }
    ({ w' with server := some ⟨w.clock, content, who, seen⟩, clock := w.clock + 1 }, some (w.clock, previous))
  else (w, none)

def act (p : Policy) (w : World) (who : Who) : World :=
  match (w.device who).plan with
  | none => w
  | some (action, listed, planned, readEntry, readDeletion) =>
    -- A copy is acted on only while it is the one the plan saw. One that
    -- was not there when the pass planned has nothing to compare with, and
    -- one gone now cannot be read: both are acted on as before. Refusing on
    -- an unreadable copy would never install a collection whose exported
    -- snapshot is gone by then.
    let unchanged := planned.isNone || (w.device who).copy.isNone || (w.device who).copy == planned
    -- Take what came down.
    let w := if action.download && unchanged then
        match w.server with
        | some f =>
          let d := w.device who
          let recorded := if p.recordsOwnExport then encode who f.content else encode f.writer f.content
          w.setDevice who { d with copy := some ⟨f.content, some f.revision, some recorded, f.seen⟩ }
        | none => w
      else w
    let wasApart := (w.device who).copy.any (·.recorded.isNone)
    -- Merge, then send the merge over the revision merged with.
    let (w, written) := match action.merge, (w.device who).copy, w.server with
      | some r, some c, some f =>
        if f.revision == r then send w who (max c.content f.content) (c.seen ++ f.seen) (.ifRevision r)
        else (w, none)
      | _, _, _ => (w, none)
    -- Upload.
    let (w, written) := match action.upload, (w.device who).copy, written with
      | some cond, some c, none => send w who c.content c.seen cond
      | _, _, _ => (w, written)
    -- Delete here.
    let w := if action.deleteLocally && unchanged then
        let d := w.device who
        w.setDevice who { d with copy := none }
      else w
    -- One bundle update. A write that survives a tombstone is recorded after it.
    let time := w.clock
    let stamp := match action.supersede with
      | some d => if p.stampsPastTombstone then max time (d + 1) else time
      | none => time
    let entry := match written with
      | some (rev, previous) => recordWrite w.entry (some rev) previous stamp
      | none => match action.adopt with
        | some r => adoptFile w.entry r time
        | none => w.entry
    let entry := match action.tombstone with
      | some d => removeFile entry d listed
      | none => entry
    -- A copy that was apart is the server's once the entry counts what was
    -- sent. One that lost to a later deletion is still apart. A copy shared
    -- before stays shared whatever became of this write.
    let w := match written with
      | some (rev, _) =>
        if !wasApart || (entryIsMember entry && entry.revision == some rev) then w else
          let d := w.device who
          w.setDevice who { d with copy := d.copy.map fun (c : Copy) => { c with recorded := none } }
      | none => w
    let d := w.device who
    -- Dropped as the apps drop it: a deletion the manifest took against the
    -- entry the pass read (`recordsAdeletion`, the pass's `tombstoned`), or
    -- one with nothing left to do (`settled`); and only the one the pass
    -- read, never one made again while it ran.
    let taken := action.tombstone.isSome && recordsAdeletion (some readEntry) (some entry)
    let kept := if (taken || action.settled) && d.deletedHere == readDeletion then none else d.deletedHere
    let w' := w.setDevice who { d with plan := none, deletedHere := kept }
    let w := { w' with entry := entry, clock := w.clock + 1 }
    -- Reap. A queued deletion whose file is gone has nothing left to do, so a
    -- reap done drops the deletion the pass read, as the pass reports it
    -- settled.
    -- Not where the entry is a member by now: another device can have put the
    -- same bytes back, at the revision this one is to clear away. The update
    -- and the reap are one step here. In a pass another device can write
    -- between them, and only the revision the reap names then guards its
    -- file: nothing here shows that one put back in between stays.
    match action.reap with
    | some r =>
      if !entryIsMember w.entry && conditionHolds w.server (.ifRevision r) then
        let d := w.device who
        let w := if d.deletedHere == readDeletion then w.setDevice who { d with deletedHere := none } else w
        { w with server := none }
      else w
    | none => w

def step (p : Policy) (w : World) : Step → World
  | .edit who => edit w who
  | .delete who => delete w who
  | .read who => read p w who
  | .act who => act p w who

def pass (p : Policy) (w : World) (who : Who) : World := act p (read p w who) who

-- Finish any pass under way, then two rounds.
def settle (p : Policy) (w : World) : World :=
  let w := act p (act p w .a) .b
  let w := pass p (pass p w .a) .b
  pass p (pass p w .a) .b

def contentOf (c : Option Copy) : Option Nat := c.map (·.content)

def converged (w : World) : Bool :=
  contentOf w.a.copy == w.server.map (·.content)
    && contentOf w.b.copy == w.server.map (·.content)
    && w.a.deletedHere.isNone && w.b.deletedHere.isNone
    && (w.a.copy.map (·.lastRevision)).all (· == w.server.map (·.revision))
    && (w.b.copy.map (·.lastRevision)).all (· == w.server.map (·.revision))

def withoutClock (w : World) : World := { w with clock := 0 }

def quiet (p : Policy) (w : World) : Bool :=
  withoutClock (pass p (pass p w .a) .b) == withoutClock w

-- What happened, in time order: each edit's version, and each deletion with
-- whether the deleting device's copy incorporated every edit made so far.
-- `duringPass` is each edit that made a copy while its own device's pass,
-- planned when it held none, was under way.
structure History where
  edits : List Nat
  deletions : List (Nat × Bool)
  duringPass : List Nat
  deriving Repr

def record (h : History) (w : World) : Step → History
  | .edit who =>
    let created := match (w.device who).plan with
      | some (_, _, none, _, _) => true
      | _ => false
    let during := if created then h.duringPass ++ [w.clock] else h.duringPass
    { h with edits := h.edits ++ [w.clock], duringPass := during }
  | .delete who => match (w.device who).copy with
    | some c => { h with deletions := h.deletions ++ [(w.clock, h.edits.all c.seen.contains)] }
    | none => h
  | _ => h

-- An edit is lost only to a deletion made after it — on a path no library
-- deletes, only to the person removing their own copy. A copy made while its
-- own device's pass is under way, one the pass planned without, is not held
-- to this: there was nothing to compare it with
-- (`aCopyMadeDuringAPassCanBeOverwritten`).
def noLostEdit (final : World) (h : History) : Bool :=
  h.edits.all fun t =>
    h.duringPass.contains t || final.server.any (·.content ≥ t) || h.deletions.any (·.1 > t)

-- A deletion made by a device whose copy incorporated every edit, with no
-- edit after it, leaves the file gone everywhere.
def deletionSticks (final : World) (h : History) : Bool :=
  !final.deletable || match h.deletions.getLast? with
  | some (d, informed) =>
    if informed && h.edits.all (· < d) then final.server.isNone && final.a.copy.isNone && final.b.copy.isNone
    else true
  | none => true

-- A path a library never deletes is never deleted: whoever held it still does.
def neverDeleted (start final : World) : Bool :=
  final.deletable || start.server.isNone || (final.server.isSome && final.a.copy.isSome && final.b.copy.isSome)

def startEmpty (deletable : Bool) : World :=
  ⟨none, emptyEntry, ⟨none, none, none, none⟩, ⟨none, none, none, none⟩, 1, deletable⟩

def startHeld (deletable : Bool) : World :=
  ⟨some ⟨0, 0, .a, [0]⟩, ⟨some 0, some 0, none, none⟩,
   ⟨some ⟨0, some 0, some (encode .a 0), [0]⟩, none, none, none⟩,
   ⟨some ⟨0, some 0, some (encode .b 0), [0]⟩, none, none, none⟩, 1, deletable⟩

-- Both devices hold the file, and a device whose clock runs far ahead
-- tombstoned it at 100; the others' clocks start at 1.
def startAhead (deletable : Bool) : World :=
  { startHeld deletable with entry := ⟨some 0, some 0, some 100, some 0⟩ }

-- What a start already holds: a tombstone in it is a deletion made by nobody
-- who held every edit — and, on a path no library deletes, no deletion at all.
def startHistory (w : World) : History :=
  ⟨[], if w.deletable then (w.entry.deletedAt.map fun d => [(d, false)]).getD [] else [], []⟩

def steps : List Step :=
  [.edit .a, .edit .b, .delete .a, .delete .b, .read .a, .read .b, .act .a, .act .b]

-- A step that may be taken: a pass reads once, then acts once.
def allowed (w : World) : Step → Bool
  | .read who => (w.device who).plan.isNone
  | .act who => (w.device who).plan.isSome
  | _ => true

-- Every run of exactly `n` steps: the world it reaches and its history.
def runsOf (p : Policy) (start : World) : Nat → List (World × History)
  | 0 => [(start, startHistory start)]
  | n + 1 => (runsOf p start n).flatMap fun (w, h) =>
      (steps.filter (allowed w)).map fun s => (step p w s, record h w s)

-- Every run of up to `n` steps.
def runs (p : Policy) (start : World) (n : Nat) : List (World × History) :=
  (List.range (n + 1)).flatMap (runsOf p start)

-- One run of the given steps.
def runSteps (p : Policy) (start : World) (taken : List Step) : World × History :=
  taken.foldl (fun (w, h) s => (step p w s, record h w s)) (start, startHistory start)

-- B plans to take A's edit, and its person edits before the pass acts. The
-- pass leaves the copy, since it is no longer the one it planned against, and
-- the next pass merges the two.
theorem anEditDuringAPassSurvives :
    let (w, h) := runSteps shipped (startHeld true) [.edit .a, .read .a, .act .a, .read .b, .edit .b, .act .b]
    contentOf w.b.copy = some 4 ∧ noLostEdit (settle shipped w) h = true := by
  decide +kernel

-- B planned to take A's file while holding none, and its person makes one
-- before the pass acts: with no copy planned against there is nothing to
-- compare, and the pass installs over it. A file made at the very path
-- another device's copy is arriving at, during one pass.
theorem aCopyMadeDuringAPassCanBeOverwritten :
    let (w, _) := runSteps shipped (startEmpty true) [.edit .a, .read .a, .act .a, .read .b, .edit .b, .act .b]
    contentOf w.b.copy = some 1 := by
  decide +kernel

-- A deletes; B edits afterwards. Reporting B's save time keeps the edit;
-- without it the tombstone takes it.
theorem anUnreportedSaveLosesAnEditMadeAfterTheDeletion :
    let (w, h) := runSteps shipped (startHeld true) [.delete .a, .read .a, .act .a, .edit .b]
    let (w', h') := runSteps ⟨false, true, true⟩ (startHeld true) [.delete .a, .read .a, .act .a, .edit .b]
    noLostEdit (settle shipped w) h = true ∧ noLostEdit (settle ⟨false, true, true⟩ w') h' = false := by
  decide +kernel

-- Recording the bytes downloaded rather than this device's own export: the
-- next pass reads its own encoding as a change, and the devices never settle.
theorem recordingTheDownloadedBytesNeverSettles :
    let (w, _) := runSteps ⟨true, false, true⟩ (startHeld true) [.edit .a, .read .a, .act .a]
    let (w', _) := runSteps shipped (startHeld true) [.edit .a, .read .a, .act .a]
    quiet ⟨true, false, true⟩ (settle ⟨true, false, true⟩ w) = false ∧ quiet shipped (settle shipped w') = true := by
  decide +kernel

-- A collection edited under a tombstone from a clock far ahead: the edit goes
-- up, recorded after the tombstone, so it supersedes it and the path is a
-- member again. Recorded at the pass's own time, the write lands under the
-- tombstone and leaves it in place. A copy that survives a deletion by its
-- save time is recorded after it the same way, which matters where that save
-- time came from a faster clock than the pass's.
theorem aWriteSupersedesATombstoneFromAFastClock :
    let w := (runSteps shipped (startAhead false) [.edit .a]).1
    let w' := (runSteps ⟨true, true, false⟩ (startAhead false) [.edit .a]).1
    entryIsMember (settle shipped w).entry = true ∧ converged (settle shipped w) = true ∧
      quiet shipped (settle shipped w) = true ∧
      entryIsMember (settle ⟨true, true, false⟩ w').entry = false := by
  decide +kernel

def bound : Nat := 5

-- Every run from each start, for a path a library deletes and one it never
-- does, settled and checked.
#eval show IO Unit from do
  let checks : List (String × (World → World → History → Bool)) := [
    ("converges", fun _ w _ => converged w),
    ("quiet", fun _ w _ => quiet shipped w),
    ("noLostEdit", fun _ w h => noLostEdit w h),
    ("deletionSticks", fun _ w h => deletionSticks w h),
    ("neverDeleted", fun s w _ => neverDeleted s w)]
  let mut made := 0
  let mut failed : List Nat := checks.map fun _ => 0
  for deletable in [true, false] do
    for start in [startEmpty deletable, startHeld deletable, startAhead deletable] do
      for (w, h) in runs shipped start bound do
        made := made + 1
        let final := settle shipped w
        failed := (checks.zip failed).map fun ((_, check), n) => if check start final h then n else n + 1
  for ((name, _), n) in checks.zip failed do
    IO.println s!"SYSTEMCHECK {name} {made} {n}"

end FilePasses

/-! ## Devices making installed modules editable

One listed module with a fixed, undated name and two independent item keys.
A row is its stored second. Equal rows encode alike, including when the
reader picks an export of the original two rows. Passes are atomic here.
Each action gets a new second on a common clock. Other encoders are outside
this world. Refusing a key stands in for an export that cannot match a
download. The move from an older writer below is a hand-built device. -/
namespace ModuleLife

abbrev Items := Option Nat × Option Nat
abbrev Ledger := Tombstone × Tombstone

def original : Items := (some 1, some 2)
def empty : Items := (none, none)

-- Only equality of digests matters. Encode the two optional seconds
-- injectively by pairing them along successive diagonals.
def digest (rows : Items) : Nat :=
  let a := optKey rows.1
  let b := optKey rows.2
  (a + b) * (a + b + 1) / 2 + b

abbrev Offers := List (Nat × (Nat × Option Nat))

structure Device where
  refuses : Bool × Bool := (false, false)
  offered : Offers := []
  editable : Option Items := none
  installed : Option (Items × Nat) := none
  ledger : Ledger
  readable : Bool := true
  record : Option (Nat × Nat) := none  -- revision, digest
  agreed : Option Items := none
  rescued : List (Nat × Nat) := []
  removal : Option Nat := none
  -- Whether the removal was written down as this server's.
  named : Bool := false
  deriving DecidableEq, Repr

structure Server where
  file : Option Items
  manifest : ManifestEntry
  ledger : Ledger
  deriving DecidableEq, Repr

-- History is for the assertions only. Track named deletions separately
-- for each key and the last reader action that could displace a choice.
structure History where
  named : Bool × Bool := (false, false)
  removed : Nat := 0
  erased : Nat := 0
  picked : Nat := 0
  sent : List (Nat × Nat) := []  -- every key and second a server file has held
  lost : List (Nat × Nat) := []  -- went with a remote removal before being sent
  deriving DecidableEq, Repr

structure World where
  a : Device
  b : Device
  server : Server
  history : History := {}
  now : Nat := 4000
  deriving DecidableEq, Repr

def joinLedger (a b : Ledger) : Ledger :=
  (mergeTombstone a.1 b.1, mergeTombstone a.2 b.2)

def takeRow (row : Option Nat) (picked : Option Nat) (t : Tombstone) : Option Nat × Tombstone :=
  match row with
  | none => (none, t)
  | some s => match adoptedItem true picked s t with
    | none => (none, t)
    | some kept => (some s, kept)

def takeRows (rows : Items) (picked : Option Nat) (l : Ledger) : Items × Ledger :=
  let x := takeRow rows.1 picked l.1
  let y := takeRow rows.2 picked l.2
  ((x.1, y.1), (x.2, y.2))

def applyLedger (l : Ledger) (rows : Items) : Items :=
  (if tombstoneDeletesSecondsCopy l.1 rows.1 then none else rows.1,
   if tombstoneDeletesSecondsCopy l.2 rows.2 then none else rows.2)

def prepare (d : Device) (s : Server) (h : History) : Device × History :=
  let l := joinLedger d.ledger s.ledger
  let d := { d with ledger := l, editable := d.editable.map (applyLedger l) }
  match d.installed with
  | none => (d, h)
  | some (rows, modified) =>
    let picked := installedChoice d.removal.isSome d.readable (digest rows)
      (d.record.map fun r => some r.2) modified
    -- The choice dates the whole file, but only accepted rows can record presence.
    let accepted : Items := (if d.refuses.1 then none else rows.1,
                             if d.refuses.2 then none else rows.2)
    let (items, ledger) := takeRows accepted picked l
    -- A pick can undo named deletions that arrived before conversion,
    -- but named deletions for refused keys still have to stick.
    let h := match picked with
      | none => h
      | some p => { h with
          named := (h.named.1 && d.refuses.1, h.named.2 && d.refuses.2)
          picked := max h.picked p }
    let agreed := if arrivalAgreed d.removal.isSome d.readable (digest rows)
        (d.record.map fun r => some r.2) then some items else d.agreed
    ({ d with editable := some items, installed := none, ledger, removal := none, named := false, agreed }, h)

theorem aRefusedKeyIsSkippedOnConversion (d : Device) (s : Server) (h : History)
    (rows : Items) (m : Nat) (hi : d.installed = some (rows, m)) (hr : d.refuses.2 = true) :
    ((prepare d s h).1.editable.map Prod.snd = some none) ∧
      (prepare d s h).1.ledger.2 = (joinLedger d.ledger s.ledger).2 := by
  simp [prepare, hi, hr, takeRows, takeRow]

def savedAt (rows : Items) (l : Ledger) : Option Nat :=
  later (rows.1.bind fun _ => l.1.presentSince) (rows.2.bind fun _ => l.2.presentSince)

def plan (d : Device) (s : Server) : PlanAction :=
  let m := s.manifest
  let listed := s.file.bind fun _ => m.revision
  let last := d.record.map Prod.fst
  let held := d.editable.map fun rows =>
    HeldFile.mk (d.record.map Prod.snd != some (digest rows)) last (savedAt rows d.ledger)
  let member := if entryIsMember m then Prod.mk <$> m.presentSince <*> m.revision else none
  -- Named as it was made, or by the record this pass has. The world has one
  -- server, so one named by neither is dropped.
  let queued := if queuedRemoval (d.named || last.isSome) false true != .acts then none
    else d.removal.map fun t => queuedDeletionStamp .notes held.isSome t member last listed
  filePlanAction .listed (some m) held queued listed true last (apart := d.record.isNone)

def mergeRows (localRows incoming : Items) (l : Ledger) (refuses : Bool × Bool) : Items :=
  let rows := applyLedger l incoming
  (if refuses.1 then localRows.1 else later localRows.1 rows.1,
   if refuses.2 then localRows.2 else later localRows.2 rows.2)

def rowOffer (key : Nat) (row file : Option Nat) (t : Tombstone) : Offers :=
  match row with
  | some second =>
    if optKey row > optKey file then [(key, (second, t.presentSince))] else []
  | none => []

def rememberOffers (remembered offers : Offers) : Offers :=
  offers ++ remembered.filter fun row => (offers.lookup row.1).isNone

def keyedRows (rows : Items) : List (Nat × Nat) :=
  rows.1.toList.map (1, ·) ++ rows.2.toList.map (2, ·)

-- The third result tells the history which rows went with the module.
def upload (d : Device) (s : Server) (rows : Items) (now : Nat) :
    Device × Server × List (Nat × Nat) :=
  let m := recordWrite s.manifest (some now) s.manifest.revision now
  ({ d with editable := some rows, record := some (now, digest rows), agreed := some rows },
   { s with manifest := m, file := some rows }, [])

def publish (heldBack : Bool) (d : Device) (s : Server) (rows : Items) (now : Nat) :
    Device × Server × List (Nat × Nat) :=
  if heldBack then (d, s, []) else upload d s rows now

def act (d : Device) (s : Server) (now : Nat) (heldBack := false) :
    Device × Server × List (Nat × Nat) :=
  let action := plan d s
  let d := { d with readable := true, removal := none, named := false }
  let m := match action.tombstone with
    | none => s.manifest
    | some t => removeFile s.manifest t (s.file.bind fun _ => s.manifest.revision)
  let s := { s with manifest := m, ledger := d.ledger }
  if action.deleteLocally || action.reap.isSome ||
      (action.tombstone.isSome && !entryIsMember m) then
    let (rescued, gone) := if action.deleteLocally then
        let rows := d.editable.getD empty
        let exportAgreed := d.record.map Prod.snd == some (digest rows)
        let agreed := d.agreed.getD empty
        (keyedRows rows).partition fun (key, second) =>
          let listed := if key == 1 then agreed.1 else agreed.2
          removalFate false exportAgreed listed second true == .rescued
      else ([], [])
    ({ d with editable := none, record := none, offered := [], agreed := none,
              rescued := rescued ++ d.rescued }, { s with file := none }, gone)
  else if action.upload.isSome then publish heldBack d s (d.editable.getD empty) now
  else if action.download || action.merge.isSome then
    let file := s.file.getD empty
    let revision := m.revision.getD 0
    match d.editable with
    | none =>
      -- An arriving install waits until the next pass.
      ({ d with installed := some (file, 0), record := some (revision, digest file) }, s, [])
    | some rows =>
      let joined := mergeRows rows file d.ledger d.refuses
      let offers := rowOffer 1 joined.1 file.1 d.ledger.1 ++ rowOffer 2 joined.2 file.2 d.ledger.2
      if action.merge.isSome && file != rows then
        -- If the server still has our last export only our side changed.
        publish heldBack d s (if d.record.map Prod.snd == some (digest file) then rows else joined) now
      else if exportAnswersTheFile true (!offers.isEmpty) ||
          !offersSomethingNew d.offered offers then
        -- An offer seen before ends the pass without a new item agreement.
        let agreed := if offers.isEmpty then some joined else d.agreed
        ({ d with editable := some joined, record := some (revision, digest joined), agreed }, s, [])
      else publish heldBack { d with offered := rememberOffers d.offered offers } s joined now
  else (d, s, [])

def save (row : Option Nat) (t : Tombstone) (now : Nat) : Option Nat × Tombstone :=
  let stamp := saveStamp now row t.deletedAt
  (some (stamp / 1000), stampSet stamp t)

def nameDeletion (row : Option Nat) (t : Tombstone) (now : Nat) : Tombstone :=
  if row.isSome then stampCleared (deletionStamp now t.presentSince row) t else t

inductive Step where
  | saveFirst | saveSecond | deleteNamed | deletePath | pick | pass | loseRecords | erase | eraseKeeping
  | eraseKeepingInPass
  deriving DecidableEq, Repr

def allowed (d : Device) : Step → Bool
  | .saveFirst | .saveSecond | .deleteNamed | .erase | .eraseKeeping | .eraseKeepingInPass => d.editable.isSome
  | .pick => d.editable.isNone
  | .deletePath => d.editable.isSome || d.installed.isSome
  | .loseRecords => d.readable
  | .pass => true

def step (w : World) (onB : Bool) (op : Step) : World :=
  let d := if onB then w.b else w.a
  let rows := d.editable.getD empty
  let l := d.ledger
  let h := w.history
  let t := w.now
  let put := fun (next : Device) (hist : History) (server : Server) =>
    { w with a := if onB then w.a else next, b := if onB then next else w.b,
             history := hist, server, now := t + 1000 }
  match op with
  | .saveFirst =>
    let (r, e) := save rows.1 l.1 t
    put { d with editable := some (r, rows.2), ledger := (e, l.2) }
      { h with named := (false, h.named.2) } w.server
  | .saveSecond =>
    let (r, e) := save rows.2 l.2 t
    put { d with editable := some (rows.1, r), ledger := (l.1, e) }
      { h with named := (h.named.1, false) } w.server
  | .deleteNamed | .deletePath =>
    let named := if op == .deleteNamed then rows else empty
    let deleted := (nameDeletion named.1 l.1 t, nameDeletion named.2 l.2 t)
    put { d with editable := none, installed := none, agreed := none, ledger := deleted, removal := some t,
                 named := d.named || d.record.isSome }
      { h with removed := t, named := (h.named.1 || named.1.isSome, h.named.2 || named.2.isSome) } w.server
  | .pick => put { d with installed := some (original, t) } h w.server
  | .pass | .eraseKeepingInPass =>
    let (ready, hist) := prepare d w.server h
    -- An erase after reading the records can make an empty export look new.
    let erased := op == .eraseKeepingInPass
    let ready := if erased then
        { ready with editable := some empty, agreed := none, rescued := [] }
      else ready
    let (next, server, gone) := act ready w.server t erased
    let sent := match server.file with
      | some rows => (keyedRows rows).foldl (fun seen row => seen.insert row) hist.sent
      | none => hist.sent
    let lost := gone.foldl (fun acc row => if sent.contains row then acc else acc.insert row) hist.lost
    if erased then
      put { next with record := none, offered := [] } { hist with sent, lost, erased := t } server
    else put next { hist with sent, lost } server
  | .loseRecords => put { d with readable := false, record := none, offered := [] } h w.server
  | .erase | .eraseKeeping =>
    -- Erasure keeps the ledger and claims no agreement. Swift queues the
    -- forgetting, and the next pass applies it before reading its records.
    put { d with editable := if op == .erase then none else some empty,
                 record := none, offered := [], agreed := none, rescued := [] } { h with erased := t } w.server

def round (w : World) : World := step (step w false .pass) true .pass

-- After four complete rounds, check another two for any further work.
def settle (w : World) : World := round (round (round (round w)))

def settles (w : World) : Bool :=
  let next := round w
  let last := round next
  w.a.removal.isNone && w.b.removal.isNone && w.a.installed.isNone && w.b.installed.isNone &&
    { next with now := w.now } == w && { last with now := w.now } == w

-- A named item stays gone unless saved or deliberately restored. A path
-- may be back and empty, including after a device lost its records.
def aNamedDeletionSticks (w : World) : Bool :=
  [w.a.editable, w.b.editable, w.server.file].all fun copy =>
    let rows := copy.getD empty
    (!w.history.named.1 || rows.1.isNone) && (!w.history.named.2 || rows.2.isNone)

-- A refusal on either device puts just that key outside the agreement.
def onAcceptedRows (w : World) (first second : Bool) : Bool :=
  (w.a.refuses.1 || w.b.refuses.1 || first) &&
  (w.a.refuses.2 || w.b.refuses.2 || second)

-- After a removal, a dated choice restores each accepted key unless
-- another deletion or erasure intervenes. A later edit may change the row.
def aLaterPickIsKept (w : World) : Bool :=
  let h := w.history
  h.removed == 0 || h.picked ≤ max h.removed h.erased ||
    [w.a.editable, w.b.editable, w.server.file].all fun copy =>
      let rows := copy.getD empty
      onAcceptedRows w rows.1.isSome rows.2.isSome

-- The separate settles check establishes quiet at this same bound.
def quietMeansTheSame (w : World) : Bool :=
  [w.a, w.b].all fun d =>
    d.editable.all fun rows => w.server.file.any fun file =>
      onAcceptedRows w (rows.1 == file.1) (rows.2 == file.2)

-- With no removal in the run, an erasure costs the server no row that
-- both devices accept.
def eraseNeverEmptiesTheServer (w : World) : Bool :=
  w.history.erased == 0 || w.history.removed != 0 ||
    w.server.file.any fun file => onAcceptedRows w file.1.isSome file.2.isSome

def noUnsyncedRowIsLost (w : World) : Bool := w.history.lost.isEmpty

def held : World :=
  let l : Ledger := (⟨some 1000, none⟩, ⟨some 2000, none⟩)
  let d : Device := { editable := some original, ledger := l, record := some (3000, digest original),
                      agreed := some original }
  ⟨d, d, ⟨some original, ⟨some 3000, some 3000, none, none⟩, l⟩, { sent := keyedRows original }, 4000⟩

theorem anEraseDuringAPassPublishesNothing :
    let after := step held false .eraseKeepingInPass
    after.server = held.server ∧ after.a.editable = some empty ∧
      after.a.record = none ∧ after.a.offered = [] := by
  decide +kernel

-- Both recorded their own exports against the same complete file.
def crossed : World :=
  let a : Items := (some 1, none)
  let b : Items := (none, some 2)
  { held with
    a := { held.a with refuses := (false, true), editable := some a, record := some (3000, digest a), agreed := some a }
    b := { held.b with refuses := (true, false), editable := some b, record := some (3000, digest b), agreed := some b } }

-- A has the complete file as an undated install. Its other holding of
-- the second key is represented only by the refusal.
theorem aHeldItemNoLongerBlocksConversion :
    let a := { crossed.a with editable := none, installed := some (original, 0),
                              record := held.a.record, agreed := none }
    let converted := step { crossed with a } false .pass
    let final := settle converted
    converted.a.editable = some (some 1, none) ∧ converted.a.installed = none ∧
      converted.a.ledger.2 = a.ledger.2 ∧
      final.a.editable = some (some 1, none) ∧ final.b.editable = some (none, some 2) ∧
      settles final = true := by
  decide +kernel

theorem aDatedPickSkipsAHeldItem :
    let removed := step crossed false .deletePath
    let picked := step removed false .pick
    let converted := step picked false .pass
    let final := settle converted
    converted.a.editable = some (some 1, none) ∧ converted.a.installed = none ∧
      converted.a.ledger.1.presentSince = some removed.now ∧
      converted.a.ledger.2 = picked.a.ledger.2 ∧
      final.a.editable = some (some 1, none) ∧ final.b.editable = some (none, some 2) ∧
      settles final = true := by
  decide +kernel

-- A edits, B offers its missing row, A offers its own. B now sees the
-- same omission again. Neither side should send a second time.
theorem aRefusedRowIsOfferedOnce :
    let first := round (step crossed false .saveFirst)
    let second := round first
    first.server.file = some (none, some 2) ∧
      second.server.file = some (some 4, none) ∧
      second.server.manifest.revision = some 7000 ∧ settles second = true := by
  decide +kernel

-- A loses the record, names both deletions and publishes the empty
-- module. B re-picks the same bytes before its removal goes out.
def revive (w : World) : World :=
  let removed := step (step w false .loseRecords) false .deleteNamed
  let emptied := step (step removed false .pass) false .pass
  let picked := step (step emptied true .deletePath) true .pick
  step picked true .pass

theorem aSecondRevivalIsSentAgain :
    let first := revive held
    let second := revive (step first false .pass)
    first.server.file = some original ∧ first.server.manifest.revision = some 10000 ∧
      second.server.file = some original ∧ second.server.manifest.revision = some 18000 := by
  decide +kernel

theorem anErasedModuleIsMergedBack :
    let kept := step (step held false .eraseKeeping) false .pass
    let gone := step (step (step held false .erase) false .pass) false .pass
    let both := settle (step (step held false .eraseKeeping) true .eraseKeeping)
    kept.a.editable = some original ∧ kept.server.file = some original ∧
      kept.server.manifest.revision = some 5000 ∧
      gone.a.editable = some original ∧ gone.server.file = some original ∧
      gone.server.manifest.revision = some 3000 ∧
      both.a.editable = some original ∧ both.b.editable = some original ∧
      both.server.file = some original ∧ settles both = true := by
  decide +kernel

-- A removal written down as the server's goes there without the records.
theorem aNamedRemovalOutlivesTheRecords :
    [Step.deletePath, .deleteNamed].all (fun op =>
      let w := step (step (step held false op) false .loseRecords) false .pass
      let final := settle w
      w.server.file.isNone && !entryIsMember w.server.manifest && w.a.removal.isNone &&
        final.a.editable.isNone && final.b.editable.isNone && final.server.file.isNone) = true := by
  decide +kernel

-- Records lost before the removal can undo it. They never cause one, and
-- the copy that returns is undated, so named items stay gone.
theorem lostRecordsUndoARemoval :
    let lost := fun (op : Step) =>
      step (step (step (step held false .loseRecords) false op) false .pass) false .pass
    (lost .deletePath).a.editable = some original ∧ (lost .deletePath).server.file = some original ∧
      (lost .deletePath).server.manifest.revision = some 3000 ∧
      (lost .deleteNamed).a.editable = some empty ∧ (lost .deleteNamed).server.file = some empty ∧
      entryIsMember (lost .deleteNamed).server.manifest = true := by
  decide +kernel

-- B edits offline. A removes the path without naming the rows.
def offline : World := step (step (step held true .saveFirst) false .deletePath) false .pass

-- B rescues on its first pass. A learns B's offline save stamp next round.
theorem anOfflineRowIsRescued :
    let w := round offline
    w.b.editable = none ∧ w.b.installed = none ∧ w.b.rescued = [(1, 4)] ∧
      w.b.ledger = joinLedger offline.b.ledger offline.server.ledger ∧
      w.server.file = none ∧ settles (round w) = true := by
  decide +kernel

-- B publishes its ledger before a third holder sees the deletion.
-- Reuse A's slot for that holder, still at the original agreement.
def thirdHolder (w : World) : World :=
  let published := step w true .pass
  settle { published with a := held.a }

theorem aRescueRecordsNothingUnderTheOldKey :
    let w := thirdHolder (round offline)
    w.a.editable = none ∧ w.a.installed = none ∧ w.server.file = none ∧ settles w = true := by
  decide +kernel

-- Counterexample: record the rescue as a save under the original key.
def rescueKeepingTheKey : World :=
  let before := step offline false .pass
  let w := step before true .pass
  { w with b := { w.b with ledger := (stampSet before.now w.b.ledger.1, w.b.ledger.2) } }

theorem keepingTheKeyBringsTheModuleBack :
    (thirdHolder rescueKeepingTheKey).server.file = some original := by
  decide +kernel

theorem aModuleSyncedBeforeListsRescuesNothing :
    let old := { held with a := { held.a with agreed := none }, b := { held.b with agreed := none } }
    let w := round (step old false .deletePath)
    w.b.editable = none ∧ w.b.rescued = [] ∧ w.server.file = none := by
  decide +kernel

def fetched : World :=
  { held with b := { held.b with refuses := (false, true), editable := none,
                                 installed := some (original, 0), agreed := none } }

theorem aRowTakenFromAnAgreedCopyGoesWithItsModule :
    let w := step (step (step fetched false .deletePath) false .pass) true .pass
    w.b.editable = none ∧ w.b.installed = none ∧ w.b.rescued = [] ∧
      w.server.file = none ∧ w.history.lost = [] := by decide +kernel

def pickedUnsent : World :=
  { held with b := { held.b with editable := none, installed := some ((some 3, some 2), 3500), agreed := none } }

theorem aPickedCopyNoSourceAgreedIsStillRescued :
    let w := step (step (step pickedUnsent false .deletePath) false .pass) true .pass
    w.b.editable = none ∧ w.b.rescued = [(1, 3), (2, 2)] ∧ w.history.lost = [] := by decide +kernel

def oldWriter : Nat := 1000

-- A client moving its own store keeps its record, whose digest no export here
-- matches, and has no list. Rows a source recorded as they are become the list.
def moved (d : Device) : Device :=
  let rows := d.editable.getD empty
  let agreed := if arrivalAgreed d.removal.isSome d.readable (digest rows)
      (d.record.map fun r => some r.2) then some rows else none
  { d with record := d.record.map fun r => (r.1, r.2 + oldWriter), agreed }

theorem anOwnModuleMovedUnchangedGoesWithItsModule :
    let removed := step (step { held with b := moved held.b } false .deletePath) false .pass
    let w := step removed true .pass
    w.b.editable = none ∧ w.b.rescued = [] ∧ w.server.file = none ∧ w.history.lost = [] := by decide +kernel

theorem anEditBeforeTheMoveRescuesEveryRow :
    let w := step { offline with b := moved offline.b } true .pass
    w.b.editable = none ∧ w.b.rescued = [(1, 4), (2, 2)] ∧ w.history.lost = [] := by decide +kernel

def starts : List (String × World) :=
  [("agreed", held), ("crossed", crossed),
   ("tombstone", round (step held false .deletePath)),
   ("returned", step (step (step held false .loseRecords) false .deleteNamed) false .pass),
   ("offline", offline)]

def steps : List Step :=
  [.saveFirst, .saveSecond, .deleteNamed, .deletePath, .pick, .pass, .loseRecords, .erase, .eraseKeeping,
   .eraseKeepingInPass]

abbrev Trace := List (Bool × Step)

def runsOf (start : World) : Nat → List (World × Trace)
  | 0 => [(start, [])]
  | n + 1 => (runsOf start n).flatMap fun (w, trace) =>
    [false, true].flatMap fun onB =>
      (steps.filter (allowed (if onB then w.b else w.a))).map fun op =>
        (step w onB op, (onB, op) :: trace)

def bound : Nat := 4

#eval show IO Unit from do
  let checks : List (String × (World → Bool)) :=
    [("aNamedDeletionSticks", aNamedDeletionSticks), ("aLaterPickIsKept", aLaterPickIsKept),
     ("settles", settles), ("quietMeansTheSame", quietMeansTheSame),
     ("eraseNeverEmptiesTheServer", eraseNeverEmptiesTheServer),
     ("noUnsyncedRowIsLost", noUnsyncedRowIsLost)]
  let mut made := 0
  let mut failed := checks.map fun _ => 0
  for n in List.range (bound + 1) do
    for (name, start) in starts do
      for (w, trace) in runsOf start n do
        let final := settle w
        made := made + 1
        let mut counts := []
        for ((rule, check), count) in checks.zip failed do
          let ok := check final
          if !ok && count == 0 then
            IO.println s!"{rule} failed from {name} (false = A, true = B): {repr trace.reverse}"
            IO.println s!"Before settling: {repr w}\nAfter settling: {repr final}"
          counts := (if ok then count else count + 1) :: counts
        failed := counts.reverse
  for ((rule, _), count) in checks.zip failed do
    IO.println s!"SYSTEMCHECK {rule} {made} {count}"

end ModuleLife


/-! ## Conformance tables

Each line below names a model decision, its inputs and its answer. Swift's
`SyncModelConformanceTests` runs this file, reads every `CONFORMANCE` line, and
asks the shipped Swift decision the same question. A decision changed on one
side and not the other fails the suite, so the model cannot quietly drift from
the code it describes. The Swift tests read these inputs and print nothing
else: an unknown rule name, or a rule with no lines, fails too. -/

def conformanceLine (rule : String) (fields : List String) : String :=
  "CONFORMANCE " ++ rule ++ " " ++ " ".intercalate fields

def optNat : Option Nat → String
  | none => "-"
  | some n => toString n

def digestList (digests : List Nat) : String :=
  if digests.isEmpty then "-" else "+".intercalate (digests.map toString)

def decisionName : Decision → String
  | .local => "local" | .incoming => "incoming" | .conflict => "conflict"

def importOutcomeName : ImportOutcome → String
  | .keepLocal => "keepLocal" | .takeIncoming => "takeIncoming"
  | .setAside => "setAside" | .stop => "stop"

def landingName : Landing → String
  | .wrote => "wrote" | .didNotWrite => "didNotWrite" | .undecidable => "undecidable"

def conditionName : WriteCondition → String
  | .unconditional => "unconditional" | .ifAbsent => "ifAbsent"
  | .ifRevision e => "ifRevision:" ++ toString e

def rowName : Option (Nat × Nat) → String
  | none => "-"
  | some (rev, body) => toString rev ++ ":" ++ toString body

def spelledName : Option SpelledRevision → String
  | none => "-"
  | some r => (if r.weak then "w" else if r.quoted then "q" else "b") ++ toString r.tag

def fieldName (fresh : Nat) : Option PrefField → String
  | none => "-"
  | some f => optNat f.value ++ "@" ++ (if f.revision == fresh then "fresh" else toString f.revision)

#eval show IO Unit from do
  for held in [true, false] do
    for gathered in [none, some 0, some 1] do
      for current in [none, some 0, some 1] do
        let removal := match moduleRemoval held gathered current with
          | .absent => "absent"
          | .changed => "changed"
          | .remove => "remove"
        IO.println <| conformanceLine "moduleRemoval" [toString held, optNat gathered, optNat current, removal]
  for pending in [true, false] do
    for exportAgreed in [true, false] do
      for listed in [none, some 0, some 1] do
        for second in [0, 1] do
          for authored in [true, false] do
            let fate := match removalFate pending exportAgreed listed second authored with
              | .goesWithModule => "goesWithModule"
              | .rescued => "rescued"
            IO.println <| conformanceLine "removalFate"
              [toString pending, toString exportAgreed, optNat listed, toString second, toString authored, fate]
  for here in [true, false] do
    for elsewhere in [true, false] do
      for judged in [true, false] do
        let fate := match queuedRemoval here elsewhere judged with
          | .acts => "acts"
          | .waits => "waits"
          | .dropped => "dropped"
        IO.println <| conformanceLine "queuedRemoval"
          [toString here, toString elsewhere, toString judged, fate]
  let whose : RecordsOf → String
    | .nobodySaid => "nobodySaid"
    | .between => "between"
    | .begun n => "begun" ++ toString n
    | .account n => toString n
  for here in [none, some 1, some 2] do
    for name in [none, some 1, some 2] do
      for several in [true, false] do
        IO.println <| conformanceLine "removalNamesServer"
          [optNat name, optNat here, toString several, toString (removalNamesServer name here several)]
    for before in [RecordsOf.nobodySaid, .between, .begun 1, .begun 2, .account 1, .account 2] do
      for empty in [true, false] do
        IO.println <| conformanceLine "recordsAtStart"
          [whose before, toString empty, optNat here, whose (recordsAtStart before empty here)]
      IO.println <| conformanceLine "recordsAtEnd" [whose before, optNat here, whose (recordsAtEnd before here)]
      for exchanged in [true, false] do
        IO.println <| conformanceLine "recordsAtStop" [whose before, optNat here, toString exchanged,
          whose (recordsAtStop before exchanged (recordsAtStart before false here))]
  for named in [true, false] do
    for digest in [true, false] do
      for revision in [true, false] do
        for unanswered in [true, false] do
          let standing := deckStanding named digest revision unanswered
          let said := match standing with | .agreed => "agreed" | .sent => "sent" | .apart => "apart"
          IO.println <| conformanceLine "deckStanding" [toString named, toString digest, toString revision,
            toString unanswered, said, toString (takesDeckDeletion standing)]
  for (said, standing) in [("agreed", DeckStanding.agreed), ("sent", .sent), ("apart", .apart)] do
    for (found, copy) in [("unknown", SentCopy.unknown), ("anothers", .anothers), ("sentFromHere", .sentFromHere)] do
      let sending := match sendsDeckDeletion standing copy with | .goes => "goes" | .stays => "stays" | .waits => "waits"
      IO.println <| conformanceLine "sendsDeckDeletion" [said, found, sending]
  for flag in [none, some 0, some 1, some 2] do
    IO.println <| conformanceLine "moduleFileReadOnly" [optNat flag, toString (moduleFileReadOnly flag)]
  for adopts in [true, false] do
    for readOnly in [true, false] do
      for repeated in [true, false] do
        for refused in [true, false] do
          IO.println <| conformanceLine "adoptsInstalled"
            [toString adopts, toString readOnly, toString repeated, toString refused,
             toString (adoptsInstalled adopts readOnly repeated refused)]
  for collection in [true, false] do
    for held in [true, false] do
      let route := match arrivalRoute collection held with
        | .mergeCollection => "mergeCollection"
        | .mergeModule => "mergeModule"
        | .install => "install"
      IO.println <| conformanceLine "arrivalRoute" [toString collection, toString held, route]

#eval show IO Unit from do
  for t in [none, some 0, some 2] do
    for now in [0, 2, 5] do
      IO.println <| conformanceLine "moduleRecordStamp"
        [toString now, optNat t, toString (stampRecord now t)]
    for u in [none, some 0, some 2] do
      for a in [:6] do
        for b in [:6] do
          let joined := joinRecord ⟨t, a⟩ ⟨u, b⟩
          IO.println <| conformanceLine "moduleRecord"
            [optNat t, toString a, optNat u, toString b, optNat joined.renamedAt, toString joined.bytes]
          for unchanged in [true, false] do
            IO.println <| conformanceLine "moduleExportAgreed"
              [toString unchanged, optNat t, toString a, optNat u, toString b,
               toString (answersOwnExport unchanged ⟨t, a⟩ ⟨u, b⟩)]

#eval show IO Unit from do
  for outcome in [ImportOutcome.keepLocal, .takeIncoming, .setAside, .stop] do
    for same in [true, false] do
      IO.println <| conformanceLine "fileAnswers"
        [importOutcomeName outcome, toString same, toString (fileAnswers outcome same)]
  for unchanged in [true, false] do
    for beyond in [true, false] do
      IO.println <| conformanceLine "exportAnswersTheFile"
        [toString unchanged, toString beyond, toString (exportAnswersTheFile unchanged beyond)]

#eval show IO Unit from do
  let rows := fun (a b : Option Nat) =>
    (a.map (0, ·)).toList ++ (b.map (1, ·)).toList
  let marks := [none, some 0, some 1]
  for a in marks do
    for b in marks do
      for x in marks do
        for y in marks do
          IO.println <| conformanceLine "offersSomethingNew"
            [optNat a, optNat b, optNat x, optNat y,
             toString (offersSomethingNew (rows a b) (rows x y))]

#eval show IO Unit from do
  for c in [0, 1, 2] do
    for i in [0, 1, 2] do
      for same in [true, false] do
        IO.println <| conformanceLine "decide"
          [toString c, toString i, toString same,
           decisionName (decide (Int.ofNat c) (Int.ofNat i) same)]
        for forSync in [true, false] do
          for neverSent in [true, false] do
            IO.println <| conformanceLine "importOutcome"
              [toString forSync, toString c, toString i, toString same, toString neverSent,
               importOutcomeName (portableImportOutcome forSync (Int.ofNat c) (Int.ofNat i) same neverSent)]

#eval show IO Unit from do
  for same in [true, false] do
    for live in [0, 1, 2] do
      for stashed in [0, 1, 2] do
        for incoming in [0, 1, 2] do
          IO.println <| conformanceLine "staleSetAside"
            [toString same, toString live, toString stashed, toString incoming,
             toString (staleSetAside same live stashed incoming)]

#eval show IO Unit from do
  for c in [WriteCondition.unconditional, .ifAbsent, .ifRevision 1] do
    for s in [none, some 1, some 2] do
      IO.println <| conformanceLine "landing" [conditionName c, optNat s, landingName (landing c s)]

#eval show IO Unit from do
  let attachments : List SourceAttachmentStamp :=
    [none, some (none, none), some (none, some 1), some (some 2, some 1), some (some 2, some 3)]
  let fields := fun (stamp : SourceAttachmentStamp) => match stamp with
    | none => ["missing", "-"]
    | some (p, a) => [optNat p, optNat a]
  for expected in [none, some 1, some 2] do
    for inventoried in [false, true] do
      for gathered in attachments do
        for current in attachments do
          for (name, live) in [("absent", LiveSource.absent), ("unreadable", .unreadable),
                               ("1", .verified 1)] do
            let answer := match sourceRemoval expected gathered current inventoried live with
              | .absent => "absent" | .changed => "changed" | .remove => "remove"
            IO.println <| conformanceLine "sourceRemoval"
              ([optNat expected, toString inventoried, name] ++ fields gathered ++ fields current ++ [answer])
  let stamps := [none, some 900, some 1000, some 1200]
  for (name, arrival) in [("discovered", SourceArrival.discovered),
                          ("first", .first false), ("return", .first true), ("downloaded", .downloaded)] do
    for p in stamps do
      for d in stamps do
        if name != "return" || d.isSome then
          let result := sourceAttachment arrival 1000 ⟨p, d⟩
          IO.println <| conformanceLine "sourceAttachment"
            [name, optNat p, optNat d, optNat result.presentSince, optNat result.deletedAt,
             toString (sourceDeletionTime result 1000)]
  let times := [none, some 0, some 1, some 2]
  for p in times do
    for d in times do
      for c in times do
        IO.println <| conformanceLine "tombstone"
          [optNat p, optNat d, optNat c, toString (tombstoneDeletes ⟨p, d⟩ c)]
  -- The personal ledger's shape: times in milliseconds, the copy's own
  -- modification known only to the second.
  let ms := [none, some 0, some 999, some 1000, some 1999, some 2000]
  let seconds := [none, some 0, some 1]
  for p in ms do
    for d in ms do
      for c in seconds do
        IO.println <| conformanceLine "tombstoneSecondsCopy"
          [optNat p, optNat d, optNat c, toString (tombstoneDeletesSecondsCopy ⟨p, d⟩ c)]
  let few := [none, some 1, some 2]
  for ap in few do
    for ad in few do
      for bp in few do
        for bd in few do
          let m := mergeTombstone ⟨ap, ad⟩ ⟨bp, bd⟩
          IO.println <| conformanceLine "tombstoneMerge"
            [optNat ap, optNat ad, optNat bp, optNat bd, optNat m.presentSince, optNat m.deletedAt]
  -- A save's and a deletion's stamp: now in milliseconds, the stored copy's
  -- second, and the ledger's deletion or presence in milliseconds.
  let nows := [0, 1500, 5000]
  let storedSeconds := [none, some 0, some 1, some 2, some 5]
  let ledgerTimes := [none, some 0, some 999, some 1000, some 2500, some 6000]
  for now in nows do
    for st in storedSeconds do
      for t in ledgerTimes do
        IO.println <| conformanceLine "saveStamp"
          [toString now, optNat st, optNat t, toString (saveStamp now st t)]
        IO.println <| conformanceLine "deletionStamp"
          [toString now, optNat t, optNat st, toString (deletionStamp now t st)]

#eval show IO Unit from do
  for d in [none, some (1, 10), some (2, 20)] do
    for r in [none, some (1, 11), some (2, 21)] do
      IO.println <| conformanceLine "baselessReading"
        [rowName d, rowName r, rowName (baselessReading d r)]

#eval show IO Unit from do
  let spellings : List (Option SpelledRevision) :=
    [none, some ⟨false, true, 1⟩, some ⟨false, false, 1⟩, some ⟨true, true, 1⟩, some ⟨false, true, 2⟩]
  for a in spellings do
    for b in spellings do
      IO.println <| conformanceLine "namesSameRevision"
        [spelledName a, spelledName b, toString (namesSameRevision a b)]
  for isNew in [true, false] do
    for samePath in [true, false] do
      for installed in [none, some 1] do
        for remote in spellings do
          IO.println <| conformanceLine "needsImport"
            [toString isNew, toString samePath, optNat installed, spelledName remote,
             toString (needsImportByToken isNew samePath installed remote)]

#eval show IO Unit from do
  let fresh := 99
  let fields : List (Option PrefField) := [none, some ⟨some 1, 10⟩, some ⟨none, 10⟩]
  let remotes : List (Option PrefField) :=
    [none, some ⟨some 1, 10⟩, some ⟨some 2, 11⟩, some ⟨none, 11⟩]
  for hasBase in [true, false] do
    for previous in (if hasBase then fields else [none]) do
      for remote in remotes do
        for localValue in [none, some 1, some 2, some 3] do
          let o := preferenceMerge hasBase previous remote localValue fresh
          IO.println <| conformanceLine "preferenceMerge"
            [toString hasBase, fieldName fresh previous, fieldName fresh remote, optNat localValue,
             fieldName fresh o.published, toString o.applies, fieldName fresh o.baseline,
             toString o.disputed]

def fileName (v : FileVersion) : String := toString v.tick ++ ":" ++ toString v.bytes

def optFileName : Option FileVersion → String
  | none => "-"
  | some v => fileName v

def choiceName : ThreeWayChoice → String
  | .local => "local" | .remote => "remote" | .conflict => "conflict"

def optList : Option (List Nat) → String
  | none => "-"
  | some l => ",".intercalate (l.map toString)

def readName : Option (Nat × Option Nat) → String
  | none => "-"
  | some (bytes, revision) => toString bytes ++ ":" ++ optNat revision

#eval show IO Unit from do
  for ct in [0, 1, 2] do
    for cb in [0, 1, 2] do
      for it in [0, 1, 2] do
        for ib in [0, 1, 2] do
          let c : FileVersion := ⟨ct, cb⟩
          let i : FileVersion := ⟨it, ib⟩
          IO.println <| conformanceLine "replaceFile"
            [fileName c, fileName i, toString (replaceFile c i)]
  let incomings : List (List FileVersion) := [[], [⟨0, 2⟩], [⟨1, 0⟩], [⟨2, 1⟩], [⟨1, 2⟩, ⟨2, 0⟩]]
  for deletion in [none, some (0 : Int), some 1, some 2] do
    for installed in [none, some (⟨1, 1⟩ : FileVersion)] do
      for incoming in incomings do
        let deleted : FileVersion → Bool := fun v =>
          match deletion with | none => false | some d => Decidable.decide (v.tick ≤ d)
        IO.println <| conformanceLine "deckPull"
          [(match deletion with | none => "-" | some d => toString d), optFileName installed,
           (if incoming.isEmpty then "-" else ",".intercalate (incoming.map fileName)),
           optFileName (deckPull deleted installed incoming)]

#eval show IO Unit from do
  for base in [true, false] do
    for device in [true, false] do
      for remote in [true, false] do
        IO.println <| conformanceLine "mergeMembership"
          [toString base, toString device, toString remote, toString (mergeMembership base device remote)]
  for base in [0, 1, 2] do
    for device in [0, 1, 2] do
      for remote in [0, 1, 2] do
        IO.println <| conformanceLine "chooseWholeValue"
          [toString base, toString device, toString remote, choiceName (chooseWholeValue base device remote)]
  for dt in [0, 1, 2] do
    for rt in [0, 1, 2] do
      for dr in [0, 1] do
        for rr in [0, 1] do
          IO.println <| conformanceLine "chooseReading"
            [toString dt, toString rt, toString dr, toString rr, choiceName (chooseReading dt rt dr rr)]

#eval show IO Unit from do
  for committed in [[1], [2]] do
    for pending in [none, some [2], some [3]] do
      for observed in [[1], [2], [3]] do
        IO.println <| conformanceLine "folderSealAccepts"
          [optList (some committed), optList pending, optList (some observed),
           toString (folderSealAccepts committed pending observed)]

#eval show IO Unit from do
  let reads : List (Option (Nat × Option Nat)) := [none, some (5, some 1), some (4, some 2), some (5, none)]
  for first in reads do
    for second in reads do
      IO.println <| conformanceLine "confirmWrite"
        [readName first, readName second, optNat (confirmWrite 5 [first, second])]

def optBool : Option Bool → String
  | none => "-"
  | some b => toString b

def traceName (trace : List Nat) : String :=
  if trace.isEmpty then "-" else String.join (trace.map toString)

def formatName : ModuleFormat → String
  | .lamp => "lamp" | .json => "json"

def candidateName (c : ModuleCandidate) : String :=
  toString c.identity ++ ":" ++ formatName c.format ++ (if c.superseded then ":s" else "")

def hexBytes (bytes : List Nat) : String :=
  if bytes.isEmpty then "-" else ".".intercalate (bytes.map toString)

#eval show IO Unit from do
  for head in [200, 204, 403, 404, 405, 500] do
    for get in [200, 403, 404, 500] do
      IO.println <| conformanceLine "webDAVPresence"
        [toString head, toString get, optBool (webDAVPresence head get)]
  for mkcol in [201, 405, 409, 500] do
    for propfind in [200, 207, 404, 500] do
      for samePath in [true, false] do
        for isCollection in [true, false] do
          IO.println <| conformanceLine "webDAVDirectoryReady"
            [toString mkcol, toString propfind, toString samePath, toString isCollection,
             toString (webDAVDirectoryReady mkcol propfind samePath isCollection)]
  -- `"abc"`, `W/"abc"`, `"a,b"`, `"a"b"`, `""`, a newline inside, bare `abc`,
  -- two tags joined, and a lone quote.
  let tags : List (List Nat) := [[34, 97, 98, 99, 34], [87, 47, 34, 97, 98, 99, 34], [34, 97, 44, 98, 34],
    [34, 97, 34, 98, 34], [34, 34], [34, 97, 10, 98, 34], [97, 98, 99],
    [34, 97, 34, 44, 32, 34, 98, 34], [34]]
  for tag in tags do
    IO.println <| conformanceLine "guardedETagCondition"
      [hexBytes tag, toString (guardedETagCondition tag).isSome]

#eval show IO Unit from do
  for beforePull in [true, false] do
    for afterPull in [true, false] do
      for afterPublish in [true, false] do
        for pullOK in [true, false] do
          for publishOK in [true, false] do
            IO.println <| conformanceLine "cancellableRunTrace"
              [toString beforePull, toString afterPull, toString afterPublish, toString pullOK,
               toString publishOK,
               traceName (cancellableRunTrace beforePull afterPull afterPublish pullOK publishOK)]
  for pullOK in [true, false] do
    for publishOK in [true, false] do
      for persistOK in [true, false] do
        for wipeRequested in [true, false] do
          for wipeOK in [true, false] do
            IO.println <| conformanceLine "backendTransition"
              [toString pullOK, toString publishOK, toString persistOK, toString wipeRequested,
               toString wipeOK,
               toString (deferredBackendWipe wipeRequested pullOK publishOK persistOK),
               toString (wipeRequested && rollbackAttempted pullOK publishOK persistOK wipeOK),
               toString (backendActivationOccurs pullOK publishOK persistOK wipeRequested wipeOK)]

#eval show IO Unit from do
  let pool : List ModuleCandidate :=
    [⟨1, .lamp, false⟩, ⟨1, .json, false⟩, ⟨1, .lamp, true⟩, ⟨2, .json, false⟩]
  let mut lists : List (List ModuleCandidate) := []
  for a in pool do
    lists := lists ++ [[a]]
    for b in pool do
      lists := lists ++ [[a, b]]
      for c in pool do
        lists := lists ++ [[a, b, c]]
  for files in lists do
    for identity in [1, 2] do
      IO.println <| conformanceLine "selectedCandidateIndex"
        [toString identity, ",".intercalate (files.map candidateName),
         optNat (selectedCandidateIndexForIdentity identity files)]

def bools (values : List Bool) : String :=
  if values.isEmpty then "-" else String.join (values.map fun b => if b then "t" else "f")

def boolLists : Nat → List (List Bool)
  | 0 => [[]]
  | n + 1 => [[]] ++ (boolLists n).flatMap fun rest => [true :: rest, false :: rest]

def folderEntryCode (entry : ModuleFolderEntry) : String :=
  (if entry.isDirectory then "d" else "f") ++ (if entry.supportedFilename then "s" else "u")

def highlightName : MacHighlightExport → String
  | .ready => "ready" | .empty => "empty" | .failed => "failed"

#eval show IO Unit from do
  let kinds : List ModuleFolderEntry := [⟨false, true⟩, ⟨false, false⟩, ⟨true, true⟩, ⟨true, false⟩]
  let mut listings : List (Option (Option (List ModuleFolderEntry))) := [none, some none, some (some [])]
  for a in kinds do
    listings := listings ++ [some (some [a])]
    for b in kinds do
      listings := listings ++ [some (some [a, b])]
  for response in listings do
    let shown := match response with
      | none => "error" | some none => "missing"
      | some (some entries) => if entries.isEmpty then "-" else ",".intercalate (entries.map folderEntryCode)
    IO.println <| conformanceLine "moduleFolderListing"
      [shown, match moduleFolderListing response with
        | none => "error"
        | some kept => if kept.isEmpty then "-" else ",".intercalate (kept.map folderEntryCode)]

#eval show IO Unit from do
  -- Earlier attempts' outcomes, then one more attempt by a caller that may be
  -- cancelled while it waits.
  for earlier in boolLists 2 do
    let completed := earlier.foldl initialSyncCompletedAfterAttempt false
    for succeeded in [true, false] do
      for cancelled in [true, false] do
        let after := initialSyncCompletedAfterAttempt completed succeeded
        IO.println <| conformanceLine "initialSync"
          [bools earlier, toString succeeded, toString cancelled, toString after,
           toString (initialSyncCallerMayContinue after cancelled)]
  for outcomes in boolLists 3 do
    IO.println <| conformanceLine "mediaBatchComplete"
      [bools outcomes, toString (mediaBatchComplete outcomes)]
  let arrivals := [MediaArrival.copied, .notOnServer, .failed]
  for first in arrivals do
    for second in arrivals do
      for third in arrivals do
        let files := [first, second, third]
        IO.println <| conformanceLine "referencedMediaPhaseComplete"
          [String.join (files.map fun
            | .copied => "c" | .notOnServer => "n" | .failed => "f"),
           toString (referencedMediaPhaseComplete files)]
  for outcome in [MacHighlightExport.ready, .empty, .failed] do
    IO.println <| conformanceLine "macHighlightAllowsPublish"
      [highlightName outcome, toString (macHighlightAllowsPublish outcome)]

#eval show IO Unit from do
  for reader in [false, true] do
    for same in [false, true] do
      for personal in [false, true] do
        for (shape, name) in [(PhoneName.automatic, "automatic"), (.missing, "missing"),
            (.suffix, "suffix"), (.mint, "mint"), (.upper, "upper"), (.empty, "empty")] do
          for title in [false, true] do
            IO.println <| conformanceLine "foldsIntoDefault"
              [toString reader, toString same, toString personal, name, toString title,
               toString (foldsIntoDefault reader same personal shape title)]
  for owner in [none, some 1] do
    for ambiguous in [false, true] do
      let answer := match pathDeletion owner ambiguous with
        | .done => "done"
        | .remove id => toString id
        | .ambiguous => "ambiguous"
      IO.println <| conformanceLine "pathDeletion" [optNat owner, toString ambiguous, answer]

#eval show IO Unit from do
  let times := [none, some 1, some 2, some 3]
  for p in times do
    for d in times do
      for q in times do
        for e in times do
          IO.println <| conformanceLine "foldKeeps"
            [optNat p, optNat d, optNat q, optNat e, toString (foldKeeps ⟨p, d⟩ ⟨q, e⟩)]

-- IDs 3 and 4 are reader defaults. Ranks follow the byte order
-- of the strings used by the Swift checker.
#eval show IO Unit from do
  for a in [1, 2, 3, 4] do
    for b in [1, 2, 3, 4] do
      for file in [none, some 1, some 2, some 3, some 4] do
        IO.println <| conformanceLine "foldSurvivor"
          [toString a, toString b, optNat file, toString (foldSurvivor (fun i => i >= 3) a b file)]

-- Three sets, each published as module 7, 8 or none, and the sets that exist
-- in several orders, since the first in the library's order answers.
#eval show IO Unit from do
  let choices : List (Option Nat) := [none, some 7, some 8]
  let orders : List (List Nat) := [[], [1], [2, 1], [1, 2, 3], [3, 2, 1], [2, 3]]
  let shown : Option Nat → String := fun | some n => toString n | none => "-"
  for a in choices do
    for b in choices do
      for c in choices do
        let moduleOf : Nat → Option Nat := fun s => if s = 1 then a else if s = 2 then b else if s = 3 then c else none
        let mapping := ",".intercalate ([1, 2, 3].map fun s => toString s ++ ":" ++ shown (moduleOf s))
        for existing in orders do
          for m in [7, 8] do
            IO.println <| conformanceLine "setForModule"
              [mapping, if existing.isEmpty then "-" else ",".intercalate (existing.map toString),
               toString m, shown (setForModule moduleOf existing m)]

def captureName : ArchiveCaptureChoice → String
  | .include => "include" | .skip => "skip" | .reject => "reject"

def columnName : StoredColumn → String
  | .nothing => "nothing"
  | .json a => "json:" ++ toString a
  | .text a => "text:" ++ toString a

#eval show IO Unit from do
  for isMedia in [true, false] do
    for hidden in [true, false] do
      for symlink in [true, false] do
        IO.println <| conformanceLine "archiveCaptureChoice"
          [toString isMedia, toString hidden, toString symlink,
           captureName (archiveCaptureChoice isMedia hidden symlink)]
  let columns := [StoredColumn.nothing, .json 1, .json 2, .text 1, .text 2]
  for one in columns do
    for other in columns do
      IO.println <| conformanceLine "sameColumn"
        [columnName one, columnName other, toString (sameColumn one other)]

def entryCode (e : ManifestEntry) : String :=
  ":".intercalate [optNat e.presentSince, optNat e.revision, optNat e.deletedAt, optNat e.deletedRevision]

def optEntryCode : Option ManifestEntry → String
  | none => "-"
  | some e => entryCode e

def heldCode : Option HeldFile → String
  | none => "-"
  | some h => ":".intercalate [toString h.changed, optNat h.lastRevision, optNat h.savedAt]

def fileClassName : FileClass → String
  | .media => "media" | .listed => "listed" | .unlisted => "unlisted"

def actionCode (a : PlanAction) : String :=
  let tokens :=
    (if a.download then ["download"] else [])
    ++ (a.merge.map fun r => ["merge:" ++ toString r]).getD []
    ++ (a.upload.map fun c => ["upload:" ++ conditionName c]).getD []
    ++ (if a.deleteLocally then ["deleteLocally"] else [])
    ++ (a.adopt.map fun r => ["adopt:" ++ toString r]).getD []
    ++ (a.tombstone.map fun t => ["tombstone:" ++ toString t]).getD []
    ++ (a.reap.map fun r => ["reap:" ++ toString r]).getD []
    ++ (a.supersede.map fun t => ["supersede:" ++ toString t]).getD []
    ++ (if a.settled then ["settled"] else [])
  if tokens.isEmpty then "-" else ",".intercalate tokens

def headerName : BundleHeader → String
  | .version n => "version:" ++ toString n
  | .entriesFirst => "entriesFirst"
  | .garbage => "garbage"

def contentsName : BundleContents → String
  | .bundle => "bundle" | .archive => "archive" | .formatThree => "formatThree"
  | .newer n => "newer:" ++ toString n
  | .damaged => "damaged"

def formatThreeIDName : FormatThreeID → String
  | .collection => "collection" | .calledWriting => "calledWriting" | .other n => "other" ++ toString n

def formatFourIDName : FormatFourID → String
  | .writing => "writing" | .other n => "other" ++ toString n

def formatThreePathName : FormatThreePath → String
  | .writingModule id => "module:" ++ formatThreeIDName id
  | .writingMedia id f => "media:" ++ formatThreeIDName id ++ ":" ++ toString f
  | .writingWorkspace f => "workspace:" ++ toString f
  | .elsewhere n => "elsewhere:" ++ toString n

def formatFourPathName : FormatFourPath → String
  | .writingModule id => "module:" ++ formatFourIDName id
  | .writingMedia id f => "media:" ++ formatFourIDName id ++ ":" ++ toString f
  | .writingWorkspace f => "workspace:" ++ toString f
  | .elsewhere n => "elsewhere:" ++ toString n

def formatFourCopyName : FormatFourCopy → String
  | .write => "write" | .keep => "keep" | .replace => "replace"

def formatFourMoveStepName : FormatFourMoveStep → String
  | .moved r => "moved:" ++ toString r | .leftForTheUpdate => "leftForTheUpdate"
  | .readAgain => "readAgain" | .unconfirmed => "unconfirmed"

def manifestEntries : List ManifestEntry :=
  [emptyEntry, ⟨some 5, some 1, none, none⟩, ⟨some 5, some 2, none, none⟩,
   ⟨some 7, some 1, some 6, some 3⟩, ⟨none, none, some 5, some 1⟩, ⟨some 5, none, some 5, none⟩]

#eval show IO Unit from do
  for a in manifestEntries do
    for b in manifestEntries do
      let merged := mergeManifestEntry a b
      IO.println <| conformanceLine "manifestMerge"
        [entryCode a, entryCode b, entryCode merged, toString (entryIsMember merged)]
  for e in manifestEntries do
    for previous in [none, some 1, some 2] do
      for time in [3, 9] do
        IO.println <| conformanceLine "recordWrite"
          [entryCode e, optNat previous, toString time, entryCode (recordWrite e (some 4) previous time)]
    for replaced in [1, 2] do
      for time in [3, 9] do
        IO.println <| conformanceLine "nameOwnWrite"
          [entryCode e, toString replaced, toString time, entryCode (nameOwnWrite e 4 replaced time)]
    for rev in [1, 3, 4] do
      for time in [3, 9] do
        IO.println <| conformanceLine "adoptFile"
          [entryCode e, toString rev, toString time, entryCode (adoptFile e rev time)]
  let now := 10 + tombstoneLifetime
  for e in [⟨some 1, some 1, none, none⟩, ⟨some 1, some 1, some 5, some 1⟩,
            ⟨some 1, some 1, some 15, some 1⟩, emptyEntry] do
    for listed in [true, false] do
      for present in [true, false] do
        IO.println <| conformanceLine "pruneTombstone"
          [entryCode e, toString now, toString listed, toString present,
           toString (pruneTombstone e now listed present)]

#eval show IO Unit from do
  for agreed in [none, some 1, some 2] do
    for madeAgain in [false, true] do
      IO.println <| conformanceLine "documentAgreement"
        [optNat agreed, toString madeAgain, optNat (documentAgreement agreed madeAgain)]
      for modified in [0, 1250] do
        IO.println <| conformanceLine "documentSavedAt"
          ["1", optNat agreed, toString modified, toString madeAgain,
           optNat (documentSavedAt 1 agreed modified madeAgain)]
    for document in [none, some 0, some 1250, some 2500] do
      for modified in [none, some 0, some 1250] do
        IO.println <| conformanceLine "documentMarksSavedAt"
          [optNat document, "1", optNat agreed, optNat modified,
           optNat (documentMarksSavedAt document 1 agreed modified)]

#eval show IO Unit from do
  for deletion in [none, some 0, some 5] do
    for written in [none, some 0, some 6] do
      for deletedAt in [none, some 0, some 1, some 5, some 7, some 8] do
        for saved in [none, some 0, some 9] do
          IO.println <| conformanceLine "keptSavedAt"
            [optNat deletion, optNat written, optNat deletedAt, optNat saved,
             optNat (keptSavedAt deletion written deletedAt saved)]

#eval show IO Unit from do
  for record in [none, some none, some (some 1), some (some 2)] do
    for removed in [false, true] do
      for readable in [false, true] do
        IO.println <| conformanceLine "arrivalAgreed"
          [toString removed, toString readable, "1", toString record.isSome,
           optNat record.join, toString (arrivalAgreed removed readable 1 record)]
    for modified in [0, 1250] do
      IO.println <| conformanceLine "installedModuleSavedAt"
        ["1", toString record.isSome, optNat record.join, toString modified,
         optNat (installedModuleSavedAt 1 record modified)]
      for removed in [false, true] do
        for readable in [false, true] do
          IO.println <| conformanceLine "installedChoice"
            [toString removed, toString readable, "1", toString record.isSome,
             optNat record.join, toString modified, optNat (installedChoice removed readable 1 record modified)]
  for first in [false, true] do
    for picked in [none, some 1250, some 2500] do
      for present in [none, some 2000, some 3200] do
        for deleted in [none, some 2000, some 3100] do
          let t : Tombstone := ⟨present, deleted⟩
          let kept := adoptedItem first picked 2 t
          IO.println <| conformanceLine "adoptedItem"
            [toString first, optNat picked, "2", optNat present, optNat deleted,
             toString kept.isSome, optNat (kept.getD t).presentSince]
  let entries : List (Option ManifestEntry) :=
    [none, some ⟨some 5, some 1, none, none⟩, some ⟨some 5, some 1, some 7, some 2⟩,
     some ⟨some 5, some 1, some 7, none⟩, some ⟨none, none, some 7, none⟩,
     some ⟨some 9, some 3, some 7, some 1⟩, some emptyEntry]
  for entry in entries do
    for saved in [none, some 4, some 5, some 6, some 9, some 10] do
      IO.println <| conformanceLine "prefersLocalInstall"
        [optNat saved, optEntryCode entry, toString (prefersLocalInstall saved entry)]
  for installed in [false, true] do
    for liveArchive in [false, true] do
      for installedThisPass in [false, true] do
        IO.println <| conformanceLine "fetchModulePicture"
          [toString installed, toString liveArchive, toString installedThisPass,
           toString (fetchModulePicture installed liveArchive installedThisPass)]
  let helds : List (Option HeldFile) :=
    [none, some ⟨false, some 1, some 6⟩, some ⟨true, some 1, some 8⟩, some ⟨false, some 2, some 6⟩,
     some ⟨true, none, some 8⟩, some ⟨false, none, none⟩]
  -- Unlisted paths are workspace files. No library deletes some of them, and
  -- others go from the server alone.
  for (cls, deletable, here) in [(FileClass.media, true, true), (.media, false, false), (.listed, true, true),
                           (.listed, false, false), (.unlisted, false, false), (.unlisted, true, true),
                           (.unlisted, true, false)] do
    for entry in entries do
      for held in helds do
        for deletedHere in [none, some 6, some 10] do
          for listed in [none, some 1, some 2, some 3] do
            -- The copy this client last had of a path it deleted.
            for deletedRecord in (if deletedHere.isSome then [none, some 1, some 3] else [none]) do
              for apart in (if held.isSome then [false, true] else [false]) do
                IO.println <| conformanceLine "filePlanAction"
                  [fileClassName cls, toString deletable, toString here, optEntryCode entry, heldCode held,
                   optNat deletedHere, optNat listed, optNat deletedRecord, toString apart,
                   actionCode (filePlanAction cls entry held deletedHere listed deletable deletedRecord here apart)]
  for installed in [none, some 1] do
    for digest in [none, some 2] do
      for pending in [none, some 3] do
        IO.println <| conformanceLine "recordIsShared"
          [optNat installed, optNat digest, optNat pending,
           toString (recordIsShared (some ⟨installed, digest, pending⟩))]
        for speaks in [true, false] do
          for member in [none, some 1, some 3] do
            let after := confirmNamed speaks member ⟨installed, digest, pending⟩
            IO.println <| conformanceLine "confirmNamed"
              [toString speaks, optNat member, optNat installed, optNat digest, optNat pending,
               optNat after.installed, optNat after.digest, optNat after.pending]

def localKindName : LocalKind → String
  | .module => "module" | .collection => "collection" | .deck => "deck"
  | .writingMedia => "writingMedia" | .noteMedia => "noteMedia"
  | .deckAsset => "deckAsset" | .media => "media" | .workspaceFile => "workspaceFile"
  | .writingReview => "writingReview" | .writingDocument => "writingDocument"
  | .contextFile => "contextFile" | .skillFile => "skillFile"
  | .workspaceRecord => "workspaceRecord" | .outside => "outside"

-- A module removal is checked to name the path's own ID, 7 here.
def localDeletionName : LocalDeletion → String
  | .module id => if id == 7 then "module:own" else "module:other"
  | .writingMedia => "writingMedia" | .noteMedia => "noteMedia"
  | .deck => "deck" | .deckAsset => "deckAsset" | .writingReview => "writingReview"
  | .writingDocument => "writingDocument" | .contextFile => "contextFile" | .skillFile => "skillFile"
  | .workspaceRecord => "workspaceRecord"
  | .collection => "collection" | .unsupported => "unsupported"

#eval show IO Unit from do
  for kind in [LocalKind.module, .collection, .deck, .deckAsset, .writingMedia, .noteMedia, .media, .workspaceFile,
               .writingReview, .writingDocument, .contextFile, .skillFile, .workspaceRecord, .outside] do
    IO.println <| conformanceLine "deleteTarget"
      [localKindName kind, localDeletionName (deleteTarget kind (some 7)),
       toString (mayRecordRemoval kind (some 7)),
       toString (deletionCarriedOutHere (deleteTarget kind (some 7)))]

#eval show IO Unit from do
  for (change, name) in [(DeckFileChange.save, "save"), (.install true, "install:own"), (.install false, "install:other"),
                         (.delete, "delete"), (.pathDeletion true, "pathDeletion:named"),
                         (.pathDeletion false, "pathDeletion:unnamed")] do
    for (held, holds) in [(DeckFileHeld.nothing, "nothing"), (.own, "own"), (.another, "another"), (.unstated, "unstated")] do
      let action := match deckFileAction change held with
        | .nothing => "nothing" | .place => "place" | .replace => "replace" | .remove => "remove" | .refuse => "refuse"
        | .setAside => "setAside"
      IO.println <| conformanceLine "deckFileAction" [name, holds, action]
  for same in [true, false] do
    for later in [true, false] do
      let settled := match deckConflict same later with
        | .none => "none" | .sendsOurs => "sendsOurs" | .takesTheirs => "takesTheirs"
      IO.println <| conformanceLine "deckConflict" [toString same, toString later, settled]
  for held in [none, some 1, some 2, some 3] do
    for base in [none, some 1] do
      for room in [true, false] do
        let file := saveDeck ⟨held, []⟩ base 2 room
        IO.println <| conformanceLine "deckSave"
          [optNat held, optNat base, toString room, optNat file.held, digestList file.kept]

-- One copy of a review over marks 1 and 2 and a clearance 10 of mark 1, as
-- a copy really is: a retired mark is not held, and neither is a clearance
-- of one. Each mark is coded as its version, 0 for none, or `r` retired;
-- the clearance as its version, 0 for none.
def reviewCopy (one two : String) (clearance : Nat) : Review :=
  let version := fun (code : String) => if code == "1" then 1 else if code == "2" then 2 else 0
  { version := fun i => if i == 1 then version one else if i == 2 then version two else 0,
    retired := fun i => (i == 1 && one == "r") || (i == 2 && two == "r"),
    cleared := fun c => if c == 10 then clearance else 0,
    wording := fun _ => false,
    restored := fun _ => false }

-- One copy as far as mark 1 goes: the mark at its code, with or without the
-- wording that would put it back, and with or without a restoration of it.
def reviewWordingCopy (one : String) (wording restored : Bool) : Review :=
  { reviewCopy one "0" 0 with
    wording := fun i => i == 1 && wording,
    restored := fun i => i == 1 && restored }

def reviewMarkCode (r : Review) (i : Nat) : String :=
  if r.retired i then "r" else if r.shows i then toString (r.version i) else "0"

#eval show IO Unit from do
  -- Every pair of copies: what the merge shows of each mark, and which
  -- version of mark 1's clearance applies (0 for none, or its mark retired).
  let codes := ["0", "1", "2", "r"]
  for a1 in codes do
    for a2 in codes do
      for ac in [0, 1, 2] do
        if ac > 0 && a1 == "r" then continue
        for b1 in codes do
          for b2 in codes do
            for bc in [0, 1, 2] do
              if bc > 0 && b1 == "r" then continue
              let merged := mergeReview (reviewCopy a1 a2 ac) (reviewCopy b1 b2 bc)
              IO.println <| conformanceLine "reviewMerge"
                [a1, a2, toString ac, b1, b2, toString bc,
                 reviewMarkCode merged 1, reviewMarkCode merged 2,
                 toString (if merged.retired 1 then 0 else merged.cleared 10)]

#eval show IO Unit from do
  -- Every pair of copies of one mark, each holding its wording or not and a
  -- restoration of it or not: whether the merge offers the wording back,
  -- and whether it still has the restoration to tell the assistant of.
  for a1 in ["0", "1", "2", "r"] do
    for aw in [false, true] do
      for ar in [false, true] do
        for b1 in ["0", "1", "2", "r"] do
          for bw in [false, true] do
            for br in [false, true] do
              let merged := mergeReview (reviewWordingCopy a1 aw ar) (reviewWordingCopy b1 bw br)
              IO.println <| conformanceLine "reviewWording"
                [a1, toString aw, toString ar, b1, toString bw, toString br,
                 toString (merged.offers 1), toString (merged.restored 1)]

#eval show IO Unit from do
  -- Every pair of places a record can say it is for and arrive at: whether
  -- it is taken in, and whether a mark of it survives when it is.
  let places := [(1, 0), (1, 1), (1, 2), (2, 0), (2, 1)]
  for (hw, hd) in places do
    for (tw, td) in places do
      let here : ReviewTarget := { writing := hw, document := hd }
      let there : ReviewTarget := { writing := tw, document := td }
      let taken := takeInReview here there (fun _ => false) (reviewCopy "0" "0" 0) (reviewCopy "1" "0" 0)
      IO.println <| conformanceLine "reviewRouting"
        [toString hw, toString hd, toString tw, toString td,
         toString taken.isSome,
         toString (match taken with | some r => r.shows 1 | none => false)]

#eval show IO Unit from do
  -- Every pair of copies of mark 1, its retirement past its lifetime or
  -- not: what taking the second in leaves of the mark, and whether its
  -- retirement is then what the incoming copy holds.
  let codes := ["0", "1", "2", "r"]
  for a1 in codes do
    for b1 in codes do
      for old in [false, true] do
        let incoming := reviewCopy b1 "0" 0
        let followed := followReview (fun i => old && i == 1) (reviewCopy a1 "0" 0) incoming
        IO.println <| conformanceLine "reviewFollow"
          [a1, b1, toString old, reviewMarkCode followed 1,
           toString (followed.retired 1 == incoming.retired 1)]

def reviewFateName : ReviewFate → String
  | .deleted at_ => s!"deleted:{at_}"
  | .cancelled => "cancelled"
  | .none => "none"

#eval show IO Unit from do
  -- Every shape a record's place can take: what becomes of it.
  for held in [false, true] do
    for mine in [Option.none, some 200] do
      for stands in [false, true] do
        for named in [false, true] do
          for member in [false, true] do
            for written in [Option.none, some 100, some 200, some 300] do
              for asked in [Option.none, some 200] do
                if !named && member then continue
                for madeAgain in [false, true] do
                  if madeAgain && !held then continue
                  for marksHeld in [false, true] do
                    for changed in [Option.none, some false, some true] do
                      let place : ReviewPlace :=
                        { held := held, madeAgain := madeAgain, marksHeld := marksHeld,
                          deletedHere := mine, deletedRevisionStands := stands,
                          documentNamed := named, documentIsMember := member,
                          documentRevisionChanged := changed, documentWritten := written, asked := asked }
                      IO.println <| conformanceLine "reviewFate"
                        [toString held,
                         (match mine with | some v => toString v | none => "-"),
                         toString stands, toString named, toString member,
                         (match written with | some v => toString v | none => "-"),
                         (match asked with | some v => toString v | none => "-"),
                         toString madeAgain, toString marksHeld,
                         (match changed with | none => "-" | some false => "r1" | some true => "r2"),
                         reviewFateName (reviewFate place 500)]

def documentDecisionName : DocumentDecision → String
  | .keep => "keep" | .take => "take" | .takeKeepingHeld => "takeKeepingHeld"

#eval show IO Unit from do
  for placed in [false, true] do
    for recorded in [false, true] do
      for unchanged in [false, true] do
        for library in [false, true] do
          for waits in [false, true] do
            IO.println <| conformanceLine "takesOldDocument"
              [toString placed, toString recorded, toString unchanged, toString library, toString waits,
               toString (takesOldDocument placed recorded unchanged library waits)]

#eval show IO Unit from do
  -- Submit body 1. Body 3 can differ from both the held and submitted text.
  for held in [OpenedFile.unreadable, .missing, .text 1, .text 2] do
    for expected in [SaveExpectation.absent, .force, .text 1, .text 2, .text 3] do
      let current := match held with
        | .unreadable => "unreadable" | .missing => "-" | .text b => toString b
      let expectation := match expected with
        | .absent => "absent" | .force => "force" | .text b => toString b
      let answer := match openedDocumentSave held expected 1 with
        | .failed => "failed" | .alreadyCurrent => "current" | .removed => "removed"
        | .changed b => "changed:" ++ toString b
        | .saved p => "saved:" ++ optNat p
      IO.println <| conformanceLine "openedDocumentSave" [current, expectation, answer]

#eval show IO Unit from do
  -- A document held or not, as body 1 or 2, against a download of body 1,
  -- and what was last agreed, none for never.
  for held in [none, some 1, some 2] do
    for agreed in [none, some 1, some 2] do
      IO.println <| conformanceLine "documentMerge"
        [held.map toString |>.getD "none", agreed.map toString |>.getD "none",
         documentDecisionName (documentMerge held 1 agreed)]

#eval show IO Unit from do
  for mask in [:8192] do
    let bit := fun n => mask.testBit n
    let p : WorkspaceProof := ⟨bit 0, bit 1, bit 2, bit 3, bit 4, bit 5, bit 6,
                                bit 7, bit 8, bit 9, bit 10, bit 11, bit 12⟩
    for days in [30, 31] do
      IO.println <| conformanceLine "workspaceDue"
        [toString mask, toString days, toString (workspaceDue p days)]
  let whole : WorkspaceProof := ⟨true, true, true, true, true, true, true, true, true, true, true, true, true⟩
  for days in [0, 30, 31, 32] do
    IO.println <| conformanceLine "workspaceServerInUse" [toString days, toString (workspaceServerInUse days)]
    for last in [none, some 0, some 68, some 69, some 99, some 100, some 131, some 132] do
      for ahead in [none, some 68, some 69, some 99, some 100, some 101] do
        let next := workspaceIdleAfter ⟨days, last, ahead⟩ 100
        IO.println <| conformanceLine "workspaceIdleAfter"
          [toString days, optNat last, optNat ahead, "100", toString next.days, optNat next.last, optNat next.ahead]
  for counted in [none, some 1, some 2] do
    for now in [none, some 1, some 2] do
      IO.println <| conformanceLine "workspaceSameFolder"
        [optNat counted, optNat now, toString (workspaceSameFolder counted now)]
  for due in [30, 31] do
    for fresh in [false, true] do
      for others in [[], [31], [30], [0], [31, 31], [31, 12]] do
        IO.println <| conformanceLine "workspaceMayGo"
          [toString (workspaceDue whole due), toString fresh, if others.isEmpty then "none" else "+".intercalate (others.map toString),
           toString (workspaceMayGo whole due fresh (others.map (⟨0, true, ·⟩)))]
  for days in [0, 29, 30, 31] do
    for borneOut in [false, true] do
      IO.println <| conformanceLine "workspaceDaysBorneOut"
        [toString days, toString borneOut, toString (workspaceDaysBorneOut days borneOut)]
  for mask in [:32] do
    IO.println <| conformanceLine "workspaceRemoval"
      [toString mask, match workspaceRemoval (mask.testBit 0) (mask.testBit 1) (mask.testBit 2)
        (mask.testBit 3) (mask.testBit 4) with | .nothing => "nothing" | .move => "move"]
  for tried in [none, some 0, some 39, some 40, some 41, some 71, some 72] do
    for today in [0, 39, 40, 41] do
      IO.println <| conformanceLine "workspaceActsOn"
        [optNat tried, toString today, toString (workspaceActsOn tried today)]
      IO.println <| conformanceLine "workspaceTryKept"
        [optNat tried, toString today, optNat (workspaceTryKept tried today)]
  for mask in [:16] do
    for days in [0, 1, 30, 31, 32] do
      for today in [0, 9, 39, 40, 41, 3650] do
        let next := workspaceStep 40 days today (mask.testBit 0) (mask.testBit 1)
          (mask.testBit 2) (mask.testBit 3)
        IO.println <| conformanceLine "workspaceStep"
          [toString mask, toString days, toString today,
           (next.map fun c => toString c.1).getD "none", (next.map fun c => toString c.2).getD "none"]

#eval show IO Unit from do
  for readable in [false, true] do
    for deleted in [false, true] do
      for held in [false, true] do
        for isOpen in [false, true] do
          for moving in [false, true] do
            let status := workspaceStatus readable deleted held isOpen moving
            let name := match status with
              | .owned => "owned" | .leftover => "leftover"
              | .unrecorded => "unrecorded" | .unknown => "unknown"
            IO.println <| conformanceLine "workspaceStatus"
              [toString readable, toString deleted, toString held, toString isOpen, toString moving, name]

#eval show IO Unit from do
  for deleted in [false, true] do
    for held in [false, true] do
      for isOpen in [false, true] do
        for moving in [false, true] do
          IO.println <| conformanceLine "writingFilesSwept"
            [toString deleted, toString held, toString isOpen, toString moving,
             toString (writingFilesSwept deleted held isOpen moving)]
  for held in [false, true] do
    for recorded in [false, true] do
      for named in [false, true] do
        for latest in [false, true] do
          let name := match sourceUnderTombstone held recorded named latest with
            | .carriedOut => "carriedOut" | .sentAgain => "sentAgain" | .left => "left"
          IO.println <| conformanceLine "sourceUnderTombstone"
            [toString held, toString recorded, toString named, toString latest, name]
  for frozen in [false, true] do
    for hasRow in [false, true] do
      for tombstoned in [false, true] do
        for here in [false, true] do
          for saved in [false, true] do
            for putBack in [false, true] do
              for removed in [false, true] do
                for named in [false, true] do
                  IO.println <| conformanceLine "workspaceFileLeft"
                    [toString frozen, toString hasRow, toString tombstoned, toString here, toString saved,
                     toString putBack, toString removed, toString named,
                     toString (workspaceFileLeft frozen hasRow tombstoned here saved putBack removed named)]
  for held in [false, true] do
    for behind in [false, true] do
      for merged in [false, true] do
        for (deletedAt, now) in [(100, 100), (100, 86400099), (100, 86400100), (86400100, 100), (86400099, 100)] do
          IO.println <| conformanceLine "waitsForItsList"
            [toString held, toString behind, toString merged, toString deletedAt, toString now,
             toString (waitsForItsList held behind merged deletedAt now 86400000)]
  for (revision, since, noted) in
      [(none, none, none), (some 1, none, none), (some 1, some 100, none), (some 1, some 86400100, none),
       (some 1, some 100, some 86400100), (some 2, none, none), (some 2, some 100, some 86400100)] do
    for over in [none, some 1, some 2] do
      for had in [false, true] do
        for now in [100, 86280100, 86280101, 86400099, 86400100, 86520099, 86520100] do
          let next := namedCopyWait (revision.map (·, since.map (·, noted))) 1 over had now 86400000 120000
          IO.println <| conformanceLine "namedCopyWait"
            [optNat revision, optNat since, optNat noted, optNat over, toString had, toString now,
             optNat (next.map (·.1)), optNat (next.bind (·.2))]
  for failed in [false, true] do
    for putOff in [false, true] do
      for held in [false, true] do
        for changed in [false, true] do
          for other in [false, true] do
            IO.println <| conformanceLine "owesAnotherPass"
              [toString failed, toString putOff, toString held, toString changed, toString other,
               toString (owesAnotherPass failed putOff held changed other)]
  for present in [none, some 3, some 5, some 6] do
    for deletedAt in [none, some 5] do
      for written in [none, some 4, some 5, some 6, some 9] do
        IO.println <| conformanceLine "fetchedSourceSince"
          [optNat present, optNat deletedAt, optNat written, optNat (fetchedSourceSince ⟨present, deletedAt⟩ written)]
  for here in [false, true] do
    for listed in [false, true] do
      for had in [false, true] do
        for removed in [false, true] do
          for asked in [false, true] do
            IO.println <| conformanceLine "sourceStaysAway"
              [toString here, toString listed, toString had, toString removed, toString asked,
               toString (sourceStaysAway here listed had removed asked)]
  for listed in [none, some 4, some 5, some 6] do
    for tombstone in [none, some 4, some 5, some 6] do
      for since in [3, 4, 5, 6, 7] do
        IO.println <| conformanceLine "removalIsNamed"
          [optNat listed, optNat tombstone, toString since, toString (removalIsNamed listed tombstone since)]
  for held in [false, true] do
    for here in [none, some false, some true] do
      for deleted in [none, some 4999, some 5000, some 5001] do
        let gone := match here with | none => "-" | some h => toString h
        let name := match documentSaveFate held here 5000 deleted with
          | .kept => "kept" | .before => "before"
          | .awaiting => "awaiting" | .deletedHere => "deletedHere"
        IO.println <| conformanceLine "documentSaveFate"
          [toString held, gone, "5000", optNat deleted, name]
  -- Rows stored as second 3, 5 and 6, about a save at 5200.
  for m in [3, 5, 6] do
    for present in [none, some 3900, some 5100, some 6500] do
      for deleted in [none, some 5199, some 5500, some 7000] do
        let after := joinDocumentSave 5200 m ⟨present, deleted⟩
        let gone := tombstoneDeletesSecondsCopy after (some m)
        IO.println <| conformanceLine "joinDocumentSave"
          ["5200", toString m, optNat present, optNat deleted, optNat after.presentSince,
           optNat after.deletedAt, toString gone]
  for memberWrite in [none, some 4000, some 5000] do
    for now in [4000, 9000] do
      IO.println <| conformanceLine "documentDeletionStamp"
        [memberWrite.map toString |>.getD "none", toString now, toString (documentDeletionStamp memberWrite now)]
  -- A member written at 5000 as revision 7, or none; the record and the
  -- server's copy 7, 8 or none.
  for kind in [QueuedPath.document, .marks, .notes, .writing, .other] do
    let name := match kind with
      | .document => "document"
      | .marks => "marks"
      | .notes => "notes"
      | .writing => "writing"
      | .other => "other"
    for held in [false, true] do
      for deletedAt in [4000, 9000] do
        for memberWrite in [none, some (5000, 7)] do
          for recorded in [none, some 7, some 8] do
            for listed in [none, some 7, some 8] do
              IO.println <| conformanceLine "queuedDeletionStamp"
                [name, toString held, toString deletedAt,
                 (memberWrite.map fun (t, r) => toString t ++ ":" ++ toString r).getD "none",
                 recorded.map toString |>.getD "none", listed.map toString |>.getD "none",
                 toString (queuedDeletionStamp kind held deletedAt memberWrite recorded listed)]

#eval show IO Unit from do
  for asked in [false, true] do
    for threw in [false, true] do
      for hasRevision in [false, true] do
        for recordCovered in [false, true] do
          IO.println <| conformanceLine "defersDeletion"
            [toString asked, toString threw, toString hasRevision, toString recordCovered,
             toString (defersDeletion asked threw hasRevision recordCovered)]

def probeEntryName : ProbeEntry → String
  | .none => "none" | .member => "member" | .deletion => "deletion"

#eval show IO Unit from do
  for takenTogether in [false, true] do
    for reconciled in [false, true] do
      for treeIn in [false, true] do
        IO.println <| conformanceLine "mergedRecord"
          [toString takenTogether, toString reconciled, toString treeIn,
           toString (mergedRecord takenTogether reconciled treeIn)]

#eval show IO Unit from do
  -- The listing's revision and the record's, none for none.
  for listed in [none, some 1, some 2] do
    for recorded in [none, some 1, some 2] do
      for lookAgain in [false, true] do
        IO.println <| conformanceLine "probeWorkHolds"
          [listed.map toString |>.getD "none", recorded.map toString |>.getD "none",
           toString lookAgain, toString (probeWorkHolds listed recorded lookAgain)]
  for workEmpty in [false, true] do
    for same in [false, true] do
      for longAgo in [false, true] do
        IO.println <| conformanceLine "probeStartsAPass"
          [toString workEmpty, toString same, toString longAgo,
           toString (probeStartsAPass workEmpty same longAgo)]

#eval show IO Unit from do
  for planned in [false, true] do
   for listedKind in [false, true] do
    for media in [false, true] do
      for inListing in [false, true] do
        for entry in [ProbeEntry.none, .member, .deletion] do
          for held in [false, true] do
            for otherSpelling in [false, true] do
              for young in [false, true] do
                IO.println <| conformanceLine "asksRevision"
                  [toString planned, toString listedKind, toString media, toString inListing, probeEntryName entry,
                   toString held, toString otherSpelling, toString young,
                   toString (asksRevision planned listedKind media inListing entry held otherSpelling young)]

#eval show IO Unit from do
  -- A copy held or not, against what was last agreed, none for never.
  for held in [none, some 1, some 2] do
    for agreed in [none, some 1, some 2] do
      IO.println <| conformanceLine "documentDeletion"
        [held.map toString |>.getD "none", agreed.map toString |>.getD "none",
         toString (documentDeletionKeeps held agreed).isSome]

#eval show IO Unit from do
  -- A fetch of what this client's records already name: the revision it last
  -- installed against the one on the server, unknown either side included,
  -- for each class — media answers from the record alone.
  for cls in [FileClass.media, .listed, .unlisted] do
    for recorded in [none, some 1, some 2] do
      for listed in [none, some 1, some 2] do
        IO.println <| conformanceLine "fetchedAgain"
          [fileClassName cls, optNat recorded, optNat listed,
           toString (fetchedAgain cls recorded listed)]

#eval show IO Unit from do
  -- Whether the manifest ended a pass holding a deletion it did not hold
  -- before. `before` and `after` are each absent, a member, or a tombstone
  -- at one of two times.
  let states : List (String × Option ManifestEntry) :=
    [("absent", none), ("member", some ⟨some 9, none, some 1, none⟩),
     ("gone:5", some ⟨some 1, none, some 5, none⟩),
     ("gone:9", some ⟨some 1, none, some 9, none⟩)]
  for (beforeName, before) in states do
    for (afterName, after) in states do
      IO.println <| conformanceLine "recordsAdeletion"
        [beforeName, afterName, toString (recordsAdeletion before after)]

#eval show IO Unit from do
  -- A tombstoned path this client's records name and its claims do not.
  -- `member` is the manifest's answer, and a member is never this.
  for member in [false, true] do
    let e : ManifestEntry :=
      if member then ⟨some 2, none, some 1, none⟩ else ⟨some 1, none, some 2, none⟩
    for recorded in [none, some 1] do
      for claimed in [false, true] do
        for deletedHere in [false, true] do
          for deletable in [false, true] do
            IO.println <| conformanceLine "deletionNotCarriedOut"
              [toString member, optNat recorded, toString claimed, toString deletedHere,
               toString deletable,
               toString (deletionNotCarriedOut e recorded claimed deletedHere deletable)]

#eval show IO Unit from do
  -- The manifest's view of a listed file: unknown, a member with or without
  -- a recorded revision, or a tombstone.
  let states : List (String × Option Nat) :=
    [("unknown", none), ("member:2", some 2), ("member:-", none), ("tombstone:2", none)]
  for item in [none, some 1] do
    for (state, recorded) in states do
      for stored in [none, some 3] do
        let (revision, asked) := listedRevision item recorded stored
        IO.println <| conformanceLine "listedRevision"
          [optNat item, state, optNat stored, optNat revision, toString asked]
  for sent in [none, some 1, some 2] do
    for replaced in [none, some 1, some 2] do
      for found in [none, some 1, some 2, some 3] do
        for deletedHere in [false, true] do
          IO.println <| conformanceLine "ownWriteIsUnnamed"
            [optNat sent, optNat replaced, optNat found, toString deletedHere,
             toString (ownWriteIsUnnamed sent replaced found 1 deletedHere)]
  for attempts in [0, 1, 2, 3] do
    for refusals in boolLists 3 do
      IO.println <| conformanceLine "settingsUpdate"
        [toString attempts, bools refusals, optNat (settingsUpdate attempts refusals)]
  for header in [BundleHeader.version 0, .version 1, .version 2, .version 3, .version 4,
                 .version 5, .entriesFirst, .garbage] do
    IO.println <| conformanceLine "bundlePathHolds"
      [headerName header, contentsName (bundlePathHolds header)]

def directoryOutcomeName : DirectoryOutcome → String
  | .proceed => "proceed" | .refuse => "refuse" | .unresolved => "unresolved"
  | .nothingThere => "nothingThere"

def settleStepName : SettleStep → String
  | .send => "send" | .resolve => "resolve" | .leave => "leave"

#eval show IO Unit from do
  for c in [WriteCondition.unconditional, .ifAbsent, .ifRevision 1] do
    for current in [none, some 1, some 2] do
      for placeholder in [true, false] do
        for unresolved in [true, false] do
          for withdrawn in [true, false] do
            IO.println <| conformanceLine "directoryWrite"
              [conditionName c, optNat current, toString placeholder, toString unresolved, toString withdrawn,
               directoryOutcomeName (directoryWrite c current placeholder unresolved withdrawn)]
          IO.println <| conformanceLine "directoryDelete"
            [conditionName c, optNat current, toString placeholder, toString unresolved,
             directoryOutcomeName (directoryDelete c current placeholder unresolved)]
  for kept in [1, 2] do
    for current in [none, some 1, some 2] do
      for placeholder in [true, false] do
        for withdrawn in [true, false] do
          IO.println <| conformanceLine "directoryResolve"
            [toString kept, optNat current, toString placeholder, toString withdrawn,
             directoryOutcomeName (directoryResolve kept current placeholder withdrawn)]
  for tookInEverything in [true, false] do
    for holdsMore in [true, false] do
      for answered in [true, false] do
        IO.println <| conformanceLine "settleStep"
          [toString tookInEverything, toString holdsMore, toString answered,
           settleStepName (settleStep tookInEverything holdsMore answered)]
  for current in [1, 2] do
    for deleted in [none, some 1, some 2] do
      for named in [none, some 1, some 2] do
        IO.println <| conformanceLine "settleTakes"
          [toString 1, toString current, optNat deleted, optNat named, toString (settleTakes 1 current deleted named)]
  for deleted in [none, some 1, some 2] do
    for named in [none, some 1, some 2] do
      IO.println <| conformanceLine "isTheDeletedCopy"
        [toString 1, optNat deleted, optNat named, toString (isTheDeletedCopy 1 deleted named)]
  for listed in [none, some 1, some 2] do
    for namesADigest in [true, false] do
      for heldHere in [true, false] do
        IO.println <| conformanceLine "besideMayBeTheNamed"
          [optNat listed, toString 1, toString namesADigest, toString heldHere,
           toString (besideMayBeTheNamed listed 1 namesADigest heldHere)]
  for named in [none, some 1] do
    for current in [none, some 1, some 2] do
      for read in [[], [1], [2], [1, 2]] do
        for had in [true, false] do
          IO.println <| conformanceLine "settleReplaces"
            [optNat named, optNat current, digestList read, toString had,
             optNat (settleReplaces named current read had)]

def settingsWriteName : SettingsWrite → String
  | .needsMerge => "needsMerge" | .resolve => "resolve" | .create => "create"
  | .replace => "replace" | .nothing => "nothing"

def copiesStepName : CopiesStep → String
  | .pass => "pass" | .merge => "merge" | .stop => "stop"

def copyMergeName : CopyMerge → String
  | .merges => "merges" | .unreadable => "unreadable" | .twoSpellings => "twoSpellings"
  | .needsThePhone => "needsThePhone"

def stampCode (s : Stamp) : String := optNat s.1 ++ ":" ++ optNat s.2

def passStepName (s : PassStep) : String := ((reprStr s).splitOn ".").getLast!

def readBacksCode (rb : List (Option (Nat × Nat))) : String :=
  if rb.isEmpty then "empty"
  else ",".intercalate (rb.map fun | none => "-" | some (d, r) => toString d ++ ":" ++ toString r)

def writeOutcomeName : WriteOutcome → String
  | .written r => "written:" ++ toString r | .writtenUnconfirmed => "writtenUnconfirmed"
  | .refused => "refused"

def archivePathName (p : ArchivePath) : String := ((reprStr p).splitOn ".").getLast!

def entryFateName : EntryFate → String
  | .carried => "carried" | .republished => "republished" | .inPlace => "inPlace"
  | .dropped => "dropped" | .unknown => "unknown"

def migrationStepName : MigrationStep → String
  | .alreadyMigrated => "alreadyMigrated" | .write c => "write:" ++ conditionName c
  | .importAgain => "importAgain" | .notTheMacs => "notTheMacs"

def archiveEntryName : ArchiveEntry → String
  | .phoneSettings => "phoneSettings" | .legacyManifest => "legacyManifest"
  | .preferences => "preferences" | .portableManifest => "portableManifest"
  | .macSettings => "macSettings" | .module => "module"

def earlierLibraryName : Option EarlierLibrary → String
  | none => "-" | some .mac => "mac" | some .phone => "phone"

def bundleReadName : BundleRead → String
  | .bundle => "bundle" | .fresh => "fresh" | .notMigrated => "notMigrated"

def bundleCopies : List BundleCopy :=
  let stamps : List Stamp :=
    [(none, some 1), (none, some 2), (some 5, some 1), (some 5, some 2), (some 7, some 1), (some 3, some 9)]
  (stamps.zip manifestEntries).zipIdx.map fun ((p, e), i) => ⟨e, p, i⟩

#eval show IO Unit from do
  for marker in [true, false] do
    for content in [true, false] do
      IO.println <| conformanceLine "emptyBundlePath"
        [toString marker, toString content, toString (emptyBundlePath marker content)]
  for mac in [true, false] do
    for phone in [true, false] do
      for content in [true, false] do
        IO.println <| conformanceLine "earlierLibrary"
          [toString mac, toString phone, toString content,
           earlierLibraryName (earlierLibrary mac phone content)]
  for mask in List.range 64 do
    let bit := fun (i : Nat) => (mask >>> i) % 2 == 1
    let w : PassWork := ⟨bit 0, bit 1, bit 2, bit 3, bit 4, bit 5⟩
    IO.println <| conformanceLine "passTrace"
      [toString w.download, toString w.merge, toString w.uploadMedia, toString w.uploadModule,
       toString w.deleteLocally, toString w.reap, ",".intercalate ((passTrace w).map passStepName)]
  let readBacks : List (Option (Nat × Nat)) := [none, some (1, 7), some (2, 8)]
  let lists := [[]] ++ readBacks.map ([·]) ++ (readBacks.flatMap fun a => readBacks.map fun b => [a, b])
  for accepted in [true, false] do
    for rb in lists do
      IO.println <| conformanceLine "writeOutcome"
        [toString accepted, readBacksCode rb, writeOutcomeName (writeOutcome accepted 1 rb)]
  for p in [ArchivePath.macSettings, .phoneSettings, .preferences, .personalLedger, .deckLedger,
            .legacyManifest, .compatibilityManifest, .portableManifest, .seal, .archiveIndex, .hidden,
            .retiredAlias, .portableModule, .study, .writingDocument, .media, .workspaceFile, .compatibleModule,
            .perFile, .unknown] do
    IO.println <| conformanceLine "entryFate" [archivePathName p, entryFateName (entryFate p)]
  for bundle in [true, false] do
    for imported in [none, some 1] do
      for current in [none, some 1, some 2] do
        for keeper in [none, some EarlierLibrary.phone, some .mac] do
          IO.println <| conformanceLine "macMigrationStep"
            [toString bundle, optNat imported, optNat current, earlierLibraryName keeper,
             migrationStepName (macMigrationStep bundle imported current keeper)]
  let kinds := [ArchiveEntry.phoneSettings, .legacyManifest, .preferences, .portableManifest,
                .macSettings, .module]
  for mask in List.range 64 do
    let entries := (kinds.zipIdx.filter fun (_, i) => (mask >>> i) % 2 == 1).map (·.1)
    IO.println <| conformanceLine "archiveKeeper"
      [if entries.isEmpty then "-" else ",".intercalate (entries.map archiveEntryName),
       earlierLibraryName (some (archiveKeeper entries))]
  for migrating in [true, false] do
    for earlier in [none, some EarlierLibrary.phone, some .mac] do
      IO.println <| conformanceLine "mayClaim"
        [toString migrating, earlierLibraryName earlier, toString (mayClaim migrating earlier)]
  for bundle in [true, false] do
    for marker in [true, false] do
      for content in [true, false] do
        IO.println <| conformanceLine "bundleRead"
          [toString bundle, toString marker, toString content,
           bundleReadName (bundleRead bundle marker content)]
  for header in [BundleHeader.version 0, .version 1, .version 2, .version 3, .version 4,
                 .version 5, .entriesFirst, .garbage] do
    IO.println <| conformanceLine "versionMerges"
      [headerName header, toString (versionMerges (bundlePathHolds header))]
  for p in [FormatThreePath.writingModule .collection, .writingModule .calledWriting,
            .writingModule (.other 1), .writingMedia .collection 1, .writingMedia .calledWriting 1,
            .writingMedia (.other 1) 2, .writingWorkspace 3, .elsewhere 1, .elsewhere 2] do
    IO.println <| conformanceLine "formatFourPath"
      [formatThreePathName p, ((formatFourPath p).map formatFourPathName).getD "-"]
  for e in manifestEntries do
    for renamed in [true, false] do
      for putBack in [true, false] do
        for copied in [none, some 8] do
          IO.println <| conformanceLine "formatFourEntry"
            [entryCode e, toString renamed, toString putBack, optNat copied,
             entryCode (formatFourEntry e renamed putBack copied 20)]
  for present in [true, false] do
    for same in [true, false] do
      for ours in [true, false] do
        for stillAsRead in [true, false] do
          IO.println <| conformanceLine "formatFourCopy"
            [toString present, toString same, toString ours, toString stillAsRead,
             formatFourCopyName (formatFourCopy present same ours stillAsRead)]
  for fetched in [none, some 1, some 2] do
    for held in [none, some 1, some 3] do
      for lastUpload in [none, some 1, some 2] do
        for unanswered in [[], [1], [3, 1], [3, 4]] do
          for repeatsUnmerged in [true, false] do
            IO.println <| conformanceLine "fetchedForMerge"
              [optNat fetched, optNat held, optNat lastUpload, digestList unanswered, toString repeatsUnmerged,
               match fetchedForMerge fetched held lastUpload unanswered repeatsUnmerged with
               | .inStep => "inStep" | .ours => "ours" | .merge => "merge"]
  for held in [1, 2] do
    for lastUpload in [none, some 1, some 2] do
      for unanswered in [[], [1], [2], [2, 1]] do
        IO.println <| conformanceLine "changedSinceUpload"
          [toString held, optNat lastUpload, digestList unanswered,
           toString (changedSinceUpload held lastUpload unanswered)]
  for versions in [true, false] do
    for outcome in [WriteOutcome.written 4, .writtenUnconfirmed, .refused] do
      IO.println <| conformanceLine "formatFourMoveStep"
        [toString versions, writeOutcomeName outcome, formatFourMoveStepName (formatFourMoveStep versions outcome)]
  for current in [true, false] do
    for versions in [true, false] do
      for merges in [true, false] do
        for changed in [true, false] do
          IO.println <| conformanceLine "settingsWrite"
            [toString current, toString versions, toString merges, toString changed,
             settingsWriteName (settingsWrite current versions merges changed)]
  for a in [true, false] do
    for b in [true, false] do
      for c in [true, false] do
        for d in [true, false] do
          IO.println <| conformanceLine "copyMerge"
            [toString a, toString b, toString c, toString d, copyMergeName (copyMerge a b c d)]
          IO.println <| conformanceLine "copiesStep"
            [toString a, toString b, toString c, toString d, copiesStepName (copiesStep a b c d)]
  for now in [3, 9] do
    for replaced in [none, some 2, some 9] do
      IO.println <| conformanceLine "preferenceStamp"
        [toString now, optNat replaced, toString (preferenceStamp now replaced)]
  for a in bundleCopies do
    for b in bundleCopies do
      let m := mergeVersion a b
      IO.println <| conformanceLine "versionMerge"
        [stampCode a.preference, entryCode a.entry, toString a.own,
         stampCode b.preference, entryCode b.entry, toString b.own,
         stampCode m.preference, entryCode m.entry, toString m.own]


#eval show IO Unit from do
  let times := [none, some 0, some 1, some 2]
  for p in times do
    for d in times do
      IO.println <| conformanceLine "planMark" [optNat p, optNat d, toString (planMarkIsSet ⟨p, d⟩)]
  let few := [none, some 1, some 2]
  for now in [0, 1, 3] do
    for p in few do
      for d in few do
        let set := stampSet now ⟨p, d⟩
        let cleared := stampCleared now ⟨p, d⟩
        IO.println <| conformanceLine "planStamp"
          [toString now, optNat p, optNat d,
           optNat set.presentSince, optNat set.deletedAt,
           optNat cleared.presentSince, optNat cleared.deletedAt]
  for p in few do
    for d in few do
      for held in [none, some 0, some 1, some 2, some 3] do
        let change := match planApply ⟨p, d⟩ held with
          | .leave => "leave" | .hold s => "hold:" ++ toString s | .drop => "drop"
        IO.println <| conformanceLine "planApply" [optNat p, optNat d, optNat held, change]
  let marks : List (Option Tombstone) :=
    [none, some ⟨some 1, none⟩, some ⟨none, some 2⟩, some ⟨some 2, some 1⟩, some ⟨some 1, some 2⟩]
  let code : Option Tombstone → String
    | none => "absent"
    | some m => optNat m.presentSince ++ ":" ++ optNat m.deletedAt
  for a in marks do
    for b in marks do
      IO.println <| conformanceLine "planVersionMerge" [code a, code b, code (mergePlanPart a b)]
      let own := a.getD ⟨none, none⟩
      IO.println <| conformanceLine "planContribution" [code a, code b, code (contributePlan own b)]

#eval show IO Unit from do
  let positionCode : Option ReadingPosition → String
    | none => "-"
    | some p => toString p.time ++ ":" ++ toString p.sectionKey ++ ":" ++ toString p.block
        ++ ":" ++ toString p.anchor
  let positions : List (Option ReadingPosition) :=
    [none, some ⟨1, 1, -1, 0⟩, some ⟨1, 1, 3, 0⟩, some ⟨1, 1, 3, 2⟩, some ⟨1, 2, 0, 1⟩, some ⟨2, 1, 0, 0⟩]
  for a in positions do
    for b in positions do
      IO.println <| conformanceLine "readingPosition"
        [positionCode a, positionCode b, positionCode (joinPosition a b)]
  for now in [0, 3, 9] do
    for current in [none, some ⟨2, 1, 0, 0⟩, some ⟨9, 2, 3, 1⟩] do
      IO.println <| conformanceLine "readingStamp"
        [toString now, positionCode current, positionCode (some (stampPosition now current 1 4 2))]
  let parts : List (Option ReadingPart) :=
    [none, some ⟨none, ⟨some 1, none⟩⟩, some ⟨some ⟨1, 1, 0, 1⟩, ⟨none, some 2⟩⟩,
     some ⟨some ⟨2, 2, -1, 0⟩, ⟨some 2, some 1⟩⟩, some ⟨some ⟨2, 1, 3, 0⟩, ⟨none, none⟩⟩]
  let code : Option ReadingPart → String
    | none => "absent"
    | some r => positionCode r.position ++ "|" ++ optNat r.bookmark.presentSince ++ ":"
        ++ optNat r.bookmark.deletedAt
  for a in parts do
    for b in parts do
      IO.println <| conformanceLine "readingVersionMerge" [code a, code b, code (mergeReadingPart a b)]
      let own := a.getD ⟨none, ⟨none, none⟩⟩
      IO.println <| conformanceLine "readingContribution" [code a, code b, code (contributeReading own b)]

#eval show IO Unit from do
  for server in [none, some 1, some 2, some 3] do
    for lastMet in [none, some 0, some 1, some 2, some 3] do
      IO.println <| conformanceLine "belongsToServer"
        [optNat server, optNat lastMet, toString (belongsToServer server lastMet)]
  for server in [none, some 1, some 2] do
    for (late, own) in [("false", none), ("true", none), ("true", some 3)] do
      IO.println <| conformanceLine "collectionNumber"
        [optNat server, late, optNat own,
         optNat (collectionNumber server (if late == "true" then some own else none))]
  for server in [none, some 1, some 4] do
    for first in [none, some none, some (some 2), some (some 5)] do
      for second in [none, some none, some (some 3)] do
        let code : Option (Option Nat) → String
          | none => "absent"
          | some own => optNat own
        IO.println <| conformanceLine "unknownCollectionNumber"
          [optNat server, code first, code second,
           optNat (unknownCollectionNumber server ([first, second].filterMap id))]
  for highest in [0, 1, 3] do
    for deletedAt in [5, 6] do
      for mark in [none, some ⟨5, none⟩, some ⟨5, some 0⟩, some ⟨5, some 2⟩, some ⟨6, some 1⟩] do
        let code : Option DeletionMark → String
          | none => "absent"
          | some m => toString m.deletedAt ++ ":" ++ optNat m.lastMet
        IO.println <| conformanceLine "markWhenNumbered"
          [toString highest, toString deletedAt, code mark,
           code (some (markWhenNumbered highest deletedAt mark))]
  let bools := [false, true]
  for heard in bools do
    for sameServer in bools do
      for standing in bools do
        for held in bools do
          for belongs in bools do
            let place := match turnedDeletion heard sameServer standing held belongs with
              | .inForce => "inForce" | .aside => "aside" | .forgotten => "forgotten"
            IO.println <| conformanceLine "turnedDeletion"
              ([heard, sameServer, standing, held, belongs].map toString ++ [place])
    for number in [none, some 1] do
      for takenIn in bools do
        IO.println <| conformanceLine "arrivedDeletionKeeps"
          [toString heard, optNat number, toString takenIn, toString (arrivedDeletionKeeps heard number takenIn)]
  for number in [none, some 1] do
    for lastMet in [none, some 0, some 1] do
      for takenIn in bools do
        IO.println <| conformanceLine "ownDeletionBelongs"
          [optNat number, optNat lastMet, toString takenIn, toString (ownDeletionBelongs number lastMet takenIn)]

end LampSyncVerification
